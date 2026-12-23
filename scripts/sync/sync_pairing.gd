class_name SyncPairing
extends RefCounted

## Identity, pairing and request signing for the suite sync (docs/SYNC.md section 2).
##  - This install's device: {device_id, device_name} in `device_path` (user://sync_device.json),
##    never in the library, so a copied library folder doesn't clone a device.
##  - The library's identity: <library>/.sync/library.json {library_id, device_id, device_name}.
##  - Paired peers: `pairs_path` (user://sync_pairs.json) = {peer_device_id: {secret, name, app,
##    library_id, last_ip, port, paired_at, last_sync}}. Both paths are injectable (tests).
##  - Pairing handshake (host side here; the HTTP calls are in SyncHost / SyncClient):
##      phone -> POST /pair/start  {app, device_id, device_name, phone_nonce, public_key}
##      PC    <- {app, device_id, device_name, library_id, pc_nonce}
##      phone -> POST /pair/finish {device_id, proof = HMAC(code, phone_nonce|pc_nonce|sha256(public_key))}
##      PC    <- {secret_enc = RSA(public_key, pair_secret) base64, proof = HMAC(code, "pc"|pc_nonce|phone_nonce|sha256(public_key))}
##    5 wrong codes and the PC makes a new code.
##  - Every later request: X-Sync-Device, X-Sync-Ts, X-Sync-Nonce, X-Sync-Auth = HMAC(secret, method|target|body_sha256|ts|nonce);
##    every response: X-Sync-Auth = HMAC(secret, "resp"|status|request_auth|body_sha256).
##  - Discovery: UDP broadcast "SUITE-SYNC?<app>" to port 47810; the host answers
##    "SUITE-SYNC!<app>|<name>|<tcp port>|<library_id>" (Responder / Probe below).

signal code_changed(code: String)
signal paired(peer_id: String, name: String)

const DISCOVERY_PORT := 47810
const CODE_ATTEMPTS := 5
const MAX_SKEW_S := 300
const RSA_BITS := 2048

var pairs_path: String
var device_path: String
var device_name_default: String

var code := ""
var attempts_left := 0
var _pending := {}   # phone device_id -> {phone_nonce, pc_nonce, public_key, name, app}


func _init(p_pairs_path: String = "user://sync_pairs.json", p_device_path: String = "user://sync_device.json", p_name: String = "") -> void:
	pairs_path = p_pairs_path
	device_path = p_device_path
	device_name_default = p_name if not p_name.is_empty() else ("Phone" if OS.has_feature("mobile") else "PC")


# ---------------------------------------------------------------- identity

## This install's {device_id, device_name}; created on first use.
func device() -> Dictionary:
	var d = _read_json(device_path)
	if d is Dictionary and not str(d.get("device_id", "")).is_empty():
		return d
	d = {"device_id": new_uuid(), "device_name": device_name_default}
	_write_json(device_path, d)
	return d


func set_device_name(name: String) -> void:
	var d := device()
	d["device_name"] = name
	_write_json(device_path, d)


## <library>/.sync/library.json, created on first use (library_id = a new uuid).
func library_info(root: String) -> Dictionary:
	var path := root.path_join(".sync/library.json")
	var dev := device()
	var d = _read_json(path)
	if not d is Dictionary or str(d.get("library_id", "")).is_empty():
		d = {"library_id": new_uuid()}
	if str(d.get("device_id", "")) != str(dev.device_id) or str(d.get("device_name", "")) != str(dev.device_name):
		d["device_id"] = dev.device_id
		d["device_name"] = dev.device_name
		_write_json(path, d)
	elif not FileAccess.file_exists(path):
		_write_json(path, d)
	return d


func set_library_id(root: String, library_id: String) -> void:
	var d := library_info(root)
	if str(d.library_id) != library_id:
		d["library_id"] = library_id
		_write_json(root.path_join(".sync/library.json"), d)


# ---------------------------------------------------------------- paired peers

func pairs() -> Dictionary:
	var d = _read_json(pairs_path)
	return d if d is Dictionary else {}


func get_pair(peer_id: String) -> Dictionary:
	var p = pairs().get(peer_id)
	return p if p is Dictionary else {}


func save_pair(peer_id: String, info: Dictionary) -> void:
	var all := pairs()
	var cur: Dictionary = all.get(peer_id, {}) if all.get(peer_id) is Dictionary else {}
	cur.merge(info, true)
	all[peer_id] = cur
	_write_json(pairs_path, all)


func forget(peer_id: String) -> void:
	var all := pairs()
	if all.erase(peer_id):
		_write_json(pairs_path, all)


# ---------------------------------------------------------------- pairing code (host)

func open_pairing() -> String:
	code = new_code()
	attempts_left = CODE_ATTEMPTS
	_pending.clear()
	code_changed.emit(code)
	return code


func close_pairing() -> void:
	code = ""
	attempts_left = 0
	_pending.clear()


func is_pairing_open() -> bool:
	return not code.is_empty()


## Returns [http_status, response_dict].
func host_pair_start(body: Dictionary, app: String, library_id: String) -> Array:
	if not is_pairing_open():
		return [403, {"error": "pairing_closed"}]
	if str(body.get("app", "")) != app:
		return [409, {"error": "wrong_app", "app": app}]
	var peer := str(body.get("device_id", ""))
	var pub := str(body.get("public_key", ""))
	if peer.is_empty() or pub.is_empty() or str(body.get("phone_nonce", "")).length() < 16:
		return [400, {"error": "bad_request"}]
	var pc_nonce := random_hex(16)
	_pending[peer] = {"phone_nonce": str(body.phone_nonce), "pc_nonce": pc_nonce, "public_key": pub,
		"name": str(body.get("device_name", "Phone"))}
	var me := device()
	return [200, {"app": app, "device_id": me.device_id, "device_name": me.device_name, "library_id": library_id, "pc_nonce": pc_nonce}]


func host_pair_finish(body: Dictionary, app: String, library_id: String, peer_ip: String = "") -> Array:
	if not is_pairing_open():
		return [403, {"error": "pairing_closed"}]
	var peer := str(body.get("device_id", ""))
	var p = _pending.get(peer)
	if not p is Dictionary:
		return [400, {"error": "no_start"}]
	var expect := proof(code, "%s|%s|%s" % [p.phone_nonce, p.pc_nonce, sha256_text(p.public_key)])
	if not const_eq(expect, str(body.get("proof", ""))):
		attempts_left -= 1
		_pending.erase(peer)
		if attempts_left <= 0:
			open_pairing()   # 5 wrong codes: a new code
			return [403, {"error": "wrong_code", "attempts_left": 0, "new_code": true}]
		return [403, {"error": "wrong_code", "attempts_left": attempts_left}]
	var key := CryptoKey.new()
	if key.load_from_string(str(p.public_key), true) != OK:
		return [400, {"error": "bad_key"}]
	var secret := Crypto.new().generate_random_bytes(32)
	var enc := Crypto.new().encrypt(key, secret)
	if enc.is_empty():
		return [500, {"error": "encrypt_failed"}]
	save_pair(peer, {"secret": secret.hex_encode(), "name": p.name, "app": app, "role": "client",
		"last_ip": peer_ip, "paired_at": Time.get_datetime_string_from_system()})
	var reply := proof(code, "pc|%s|%s|%s" % [p.pc_nonce, p.phone_nonce, sha256_text(p.public_key)])
	var me := device()
	close_pairing()
	paired.emit(peer, str(p.name))
	return [200, {"secret_enc": Marshalls.raw_to_base64(enc), "proof": reply, "device_id": me.device_id,
		"device_name": me.device_name, "library_id": library_id}]


## Phone side, step 1: {phone_nonce, key (CryptoKey), public_key (PEM)}.
static func client_begin() -> Dictionary:
	var key := Crypto.new().generate_rsa(RSA_BITS)
	return {"phone_nonce": random_hex(16), "key": key, "public_key": key.save_to_string(true)}


static func client_proof(code_text: String, begin: Dictionary, pc_nonce: String) -> String:
	return proof(code_text, "%s|%s|%s" % [begin.phone_nonce, pc_nonce, sha256_text(begin.public_key)])


static func client_check_reply(code_text: String, begin: Dictionary, pc_nonce: String, reply_proof: String) -> bool:
	return const_eq(proof(code_text, "pc|%s|%s|%s" % [pc_nonce, begin.phone_nonce, sha256_text(begin.public_key)]), reply_proof)


static func client_secret(begin: Dictionary, secret_enc_b64: String) -> String:
	var raw := Crypto.new().decrypt(begin.key, Marshalls.base64_to_raw(secret_enc_b64))
	return raw.hex_encode() if raw.size() == 32 else ""


# ---------------------------------------------------------------- signing

static func hmac_hex(key: PackedByteArray, msg: String) -> String:
	var h := HMACContext.new()
	h.start(HashingContext.HASH_SHA256, key)
	h.update(msg.to_utf8_buffer())
	return h.finish().hex_encode()


static func proof(code_text: String, msg: String) -> String:
	return hmac_hex(code_text.to_utf8_buffer(), msg)


## nonce (X-Sync-Nonce, may be empty) makes two identical requests in the same second differ,
## so the host can refuse replays.
static func request_auth(secret_hex: String, method: String, target: String, body_sha: String, ts: String, nonce: String = "") -> String:
	var msg := "%s|%s|%s|%s" % [method, target, body_sha, ts]
	if not nonce.is_empty():
		msg += "|" + nonce
	return hmac_hex(secret_hex.hex_decode(), msg)


static func response_auth(secret_hex: String, status: int, req_auth: String, body_sha: String) -> String:
	return hmac_hex(secret_hex.hex_decode(), "resp|%d|%s|%s" % [status, req_auth, body_sha])


static func ts_ok(ts: String, now: int = -1) -> bool:
	if not ts.is_valid_int():
		return false
	if now < 0:
		now = int(Time.get_unix_time_from_system())
	return absi(int(ts) - now) <= MAX_SKEW_S


static func const_eq(a: String, b: String) -> bool:
	if a.length() != b.length() or a.is_empty():
		return false
	var diff := 0
	for i in a.length():
		diff |= a.unicode_at(i) ^ b.unicode_at(i)
	return diff == 0


static func sha256_text(s: String) -> String:
	return s.sha256_text()


## A peer name that is safe inside a file name ("PC", "Isaac's laptop").
static func safe_label(name: String) -> String:
	var out := ""
	for ch in name.strip_edges():
		out += "-" if '<>:"/\\|?*()'.contains(ch) or ch.unicode_at(0) < 32 else ch
	out = out.strip_edges().left(32)
	return out if not out.is_empty() else "peer"


static func random_hex(n: int) -> String:
	return Crypto.new().generate_random_bytes(n).hex_encode()


static func new_code() -> String:
	var b := Crypto.new().generate_random_bytes(4)
	var v := (b[0] << 24 | b[1] << 16 | b[2] << 8 | b[3]) % 1000000
	return "%06d" % v


static func new_uuid() -> String:
	var b := Crypto.new().generate_random_bytes(16)
	b[6] = (b[6] & 0x0f) | 0x40
	b[8] = (b[8] & 0x3f) | 0x80
	var h := b.hex_encode()
	return "%s-%s-%s-%s-%s" % [h.substr(0, 8), h.substr(8, 4), h.substr(12, 4), h.substr(16, 4), h.substr(20, 12)]


static func _read_json(path: String):
	if not FileAccess.file_exists(path):
		return null
	return JSON.parse_string(FileAccess.get_file_as_string(path))


static func _write_json(path: String, data) -> void:
	# (user:// is turned into a real path: the atomic write renames with absolute paths)
	SyncManifest.write_bytes_atomic(ProjectSettings.globalize_path(path), JSON.stringify(data, "\t").to_utf8_buffer())


# ---------------------------------------------------------------- discovery

## PC side: answers "SUITE-SYNC?<app>" broadcasts. Call poll() every frame while the host runs.
class Responder:
	var udp := PacketPeerUDP.new()
	var app := ""
	var name := ""
	var tcp_port := 0
	var library_id := ""

	func start(p_app: String, p_name: String, p_tcp_port: int, p_library_id: String, port: int = DISCOVERY_PORT, bind: String = "*") -> int:
		app = p_app
		name = p_name
		tcp_port = p_tcp_port
		library_id = p_library_id
		return udp.bind(port, bind)

	func poll() -> void:
		while udp.is_bound() and udp.get_available_packet_count() > 0:
			var pkt := udp.get_packet().get_string_from_utf8()
			var ip := udp.get_packet_ip()
			var port := udp.get_packet_port()
			if pkt == "SUITE-SYNC?" + app and not ip.is_empty():
				udp.set_dest_address(ip, port)
				udp.put_packet(("SUITE-SYNC!%s|%s|%d|%s" % [app, name.replace("|", "/"), tcp_port, library_id]).to_utf8_buffer())

	func stop() -> void:
		udp.close()


## Phone side: send() the question, then poll() for a while; hosts = [{ip, name, port, library_id}].
class Probe:
	var udp := PacketPeerUDP.new()
	var app := ""
	var hosts: Array = []

	func send(p_app: String, targets: Array = ["255.255.255.255"], port: int = DISCOVERY_PORT) -> int:
		app = p_app
		hosts.clear()
		if not udp.is_bound():
			var err := udp.bind(0)
			if err != OK:
				return err
		udp.set_broadcast_enabled(true)
		for t in targets:
			udp.set_dest_address(str(t), port)
			udp.put_packet(("SUITE-SYNC?" + app).to_utf8_buffer())
		return OK

	func poll() -> Array:
		while udp.get_available_packet_count() > 0:
			var pkt := udp.get_packet().get_string_from_utf8()
			var ip := udp.get_packet_ip()
			if not pkt.begins_with("SUITE-SYNC!%s|" % app):
				continue
			var f := pkt.trim_prefix("SUITE-SYNC!").split("|")
			if f.size() < 4 or not f[2].is_valid_int():
				continue
			if hosts.any(func(h): return h.ip == ip and h.port == int(f[2])):
				continue
			hosts.append({"ip": ip, "name": f[1], "port": int(f[2]), "library_id": f[3]})
		return hosts

	func stop() -> void:
		udp.close()
