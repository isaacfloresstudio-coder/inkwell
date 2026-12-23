class_name SyncHost
extends Node

## The PC side of the suite sync (docs/SYNC.md sections 2-3): a small HTTP/1.1 server on a
## TCPServer, polled from _process (or call poll() yourself), one request per connection
## (Connection: close). Also answers UDP discovery broadcasts while it runs.
##
##   GET    /hello                  {app, device_id, device_name, library_id, pairing}   (no auth)
##   POST   /pair/start, /pair/finish                      pairing handshake (only while open)
##   GET    /manifest               {app, library_id, device_id, device_name, files: {path: {sha256, size, mtime}}}
##   GET    /file?p=<path>          bytes, X-Sha256
##   PUT    /file?p=<path>          bytes, X-Sha256 (required), X-If-Sha256 (optional: what the
##                                  client expects here now, "-" = nothing; 409 otherwise)
##   DELETE /file?p=<path>          X-If-Sha256 as above; the file goes to .backups/sync-deleted
##   POST   /commit                 {base: {path: sha256}, library_id} -> .sync/base-<peer>.json
##   POST   /backup                 copies the library to .backups/before-first-sync <time>/
## Every request except /hello and /pair/* carries X-Sync-Device, X-Sync-Ts, X-Sync-Nonce and X-Sync-Auth
## (SyncPairing.request_auth); responses to them carry X-Sync-Auth (SyncPairing.response_auth).
## Writes land in a scratch file ("a.sync-tmp.md") and are renamed over the target.
##
## Usage (app):
##   var host := SyncHost.new(); add_child(host)
##   host.setup(store.root, SyncAdapterTrainLog.new(), SyncPairing.new())
##   host.start()                     # listens on 47811 (or any free port); discovery on 47810
##   host.open_pairing() -> "123456"  # show it; pairing_code_changed fires on a new code
##   host.synced.connect(func(peer, info): reload books in info.changed)
##   host.stop()

signal files_changed(paths: Array)                  # after each PUT / DELETE
signal synced(peer_id: String, info: Dictionary)    # after a commit: {changed: [paths], peer_name}
signal paired(peer_id: String, name: String)
signal pairing_code_changed(code: String)
signal request_done(method: String, target: String, status: int)
## Before an authenticated request is handled (connected handlers run first, synchronously):
## the app saves unsaved edits here, so the host never serves or overwrites a stale file.
signal request_started(method: String, path: String)

const DEFAULT_PORT := 47811
const HEAD_MAX := 16384
const JSON_BODY_MAX := 64 << 20
const IDLE_TIMEOUT_MS := 30000
const DRAIN_MS := 3000
const SEND_CHUNK := 256 * 1024
const AUTH_ROUTES := ["GET /manifest", "GET /file", "PUT /file", "DELETE /file", "POST /commit", "POST /backup"]
const OPEN_ROUTES := ["GET /hello", "POST /pair/start", "POST /pair/finish"]
const STATUS_TEXT := {200: "OK", 400: "Bad Request", 401: "Unauthorized", 403: "Forbidden", 404: "Not Found",
	409: "Conflict", 411: "Length Required", 413: "Payload Too Large", 431: "Request Header Fields Too Large", 500: "Internal Server Error"}

var root := ""
var adapter = null
var pairing: SyncPairing
var discovery_port := SyncPairing.DISCOVERY_PORT   # < 0 = don't answer broadcasts
var port := 0

var _server := TCPServer.new()
var _conns: Array = []
var _responder = null
var _seen_auth := {}        # request auth -> expiry msec (replay guard)
var _changed := {}          # peer -> {path: true} since its last commit


class Conn:
	var peer: StreamPeerTCP
	var ip := ""
	var state := 0          # 0 head, 1 body, 2 send, 3 drain
	var buf := PackedByteArray()
	var method := ""
	var target := ""
	var path := ""
	var query := {}
	var headers := {}
	var length := 0
	var received := 0
	var body := PackedByteArray()
	var body_file: FileAccess
	var tmp_path := ""
	var ctx: HashingContext
	var out := PackedByteArray()
	var out_file: FileAccess
	var last_ms := 0
	var peer_id := ""
	var secret := ""        # set once the request is authenticated
	var auth := ""


func setup(p_root: String, p_adapter, p_pairing: SyncPairing) -> void:
	root = p_root.replace("\\", "/").trim_suffix("/")
	adapter = p_adapter
	pairing = p_pairing
	if not pairing.code_changed.is_connected(_on_code):
		pairing.code_changed.connect(_on_code)
		pairing.paired.connect(_on_paired)


func _on_code(c: String) -> void:
	pairing_code_changed.emit(c)


func _on_paired(peer: String, name: String) -> void:
	paired.emit(peer, name)


## Starts listening. Falls back to any free port when `p_port` is taken. Returns an Error.
func start(p_port: int = DEFAULT_PORT, bind: String = "*") -> int:
	stop()
	var err := _server.listen(p_port, bind)
	if err != OK and p_port != 0:
		err = _server.listen(0, bind)
	if err != OK:
		return err
	port = _server.get_local_port()
	var info := pairing.library_info(root)
	if discovery_port >= 0:
		_responder = SyncPairing.Responder.new()
		if _responder.start(adapter.APP, str(info.device_name), port, str(info.library_id), discovery_port, bind) != OK:
			push_warning("SyncHost: discovery port %d is busy" % discovery_port)
			_responder = null
	set_process(true)
	return OK


func stop() -> void:
	for c in _conns:
		_cleanup(c)
		c.peer.disconnect_from_host()
	_conns.clear()
	if _server.is_listening():
		_server.stop()
	if _responder != null:
		_responder.stop()
		_responder = null
	pairing_close_if_open()


func pairing_close_if_open() -> void:
	if pairing != null and pairing.is_pairing_open():
		pairing.close_pairing()


func is_running() -> bool:
	return _server.is_listening()


func open_pairing() -> String:
	return pairing.open_pairing()


func close_pairing() -> void:
	pairing.close_pairing()


func _process(_delta: float) -> void:
	if _server.is_listening():
		poll()


func _exit_tree() -> void:
	stop()


func poll() -> void:
	while _server.is_connection_available():
		var s := _server.take_connection()
		if s == null:
			break
		s.set_no_delay(true)
		var c := Conn.new()
		c.peer = s
		c.ip = s.get_connected_host()
		c.last_ms = Time.get_ticks_msec()
		_conns.append(c)
	if _responder != null:
		_responder.poll()
	for c in _conns.duplicate():
		_step(c)


func _drop(c: Conn) -> void:
	_cleanup(c)
	c.peer.disconnect_from_host()
	_conns.erase(c)


func _cleanup(c: Conn) -> void:
	if c.body_file != null:
		c.body_file.close()
		c.body_file = null
	if not c.tmp_path.is_empty() and FileAccess.file_exists(c.tmp_path):
		DirAccess.remove_absolute(c.tmp_path)
	c.tmp_path = ""
	if c.out_file != null:
		c.out_file.close()
		c.out_file = null


func _step(c: Conn) -> void:
	c.peer.poll()
	var st := c.peer.get_status()
	var now := Time.get_ticks_msec()
	if c.state == 3:
		if st != StreamPeerTCP.STATUS_CONNECTED or now - c.last_ms > DRAIN_MS:
			_drop(c)
		return
	if st != StreamPeerTCP.STATUS_CONNECTED or now - c.last_ms > IDLE_TIMEOUT_MS:
		_drop(c)
		return
	if c.state == 2:
		_send_some(c)
		return
	var n := c.peer.get_available_bytes()
	if n <= 0:
		return
	var r := c.peer.get_partial_data(mini(n, 1 << 20))
	if r[0] != OK:
		_drop(c)
		return
	var bytes: PackedByteArray = r[1]
	c.last_ms = now
	if c.state == 1:
		_feed_body(c, bytes)
		return
	c.buf.append_array(bytes)
	var end := _find_head_end(c.buf)
	if end < 0:
		if c.buf.size() > HEAD_MAX:
			_respond_json(c, 431, {"error": "head_too_large"})
		return
	var rest := c.buf.slice(end + 4)
	if not _parse_head(c, c.buf.slice(0, end).get_string_from_utf8()):
		_respond_json(c, 400, {"error": "bad_request"})
		return
	c.buf = PackedByteArray()
	_begin_body(c, rest)


static func _find_head_end(b: PackedByteArray) -> int:
	for i in range(0, b.size() - 3):
		if b[i] == 13 and b[i + 1] == 10 and b[i + 2] == 13 and b[i + 3] == 10:
			return i
	return -1


func _parse_head(c: Conn, head: String) -> bool:
	var lines := head.split("\r\n")
	var first := lines[0].split(" ")
	if first.size() < 3:
		return false
	c.method = first[0].to_upper()
	c.target = first[1]
	var q := c.target.find("?")
	c.path = c.target if q < 0 else c.target.left(q)
	if q >= 0:
		for kv in c.target.substr(q + 1).split("&"):
			var parts := kv.split("=", true, 1)
			c.query[parts[0].uri_decode()] = parts[1].uri_decode() if parts.size() == 2 else ""
	for i in range(1, lines.size()):
		var hv := lines[i].split(":", true, 1)
		if hv.size() == 2:
			c.headers[hv[0].strip_edges().to_lower()] = hv[1].strip_edges()
	return true


func _route(c: Conn) -> String:
	return c.method + " " + c.path


func _begin_body(c: Conn, rest: PackedByteArray) -> void:
	var route := _route(c)
	if c.headers.has("transfer-encoding"):
		_respond_json(c, 411, {"error": "length_required"})
		return
	c.length = int(c.headers.get("content-length", "0"))
	if not route in AUTH_ROUTES and not route in OPEN_ROUTES:
		_respond_json(c, 404, {"error": "not_found"})
		return
	if route in AUTH_ROUTES:
		var why := _precheck(c)
		if not why.is_empty():
			_respond_json(c, 401, {"error": why})
			return
	if route.ends_with(" /file"):
		var rel := str(c.query.get("p", ""))
		if not SyncManifest.is_safe_rel(rel, adapter.excludes()):
			_respond_json(c, 400, {"error": "bad_path"})
			return
	if route == "PUT /file":
		var abs_path := root.path_join(str(c.query.p))
		DirAccess.make_dir_recursive_absolute(abs_path.get_base_dir())
		c.tmp_path = SyncManifest.scratch_for(abs_path)
		c.body_file = FileAccess.open(c.tmp_path, FileAccess.WRITE)
		if c.body_file == null:
			c.tmp_path = ""
			_respond_json(c, 500, {"error": "cant_write"})
			return
	elif c.length > JSON_BODY_MAX:
		_respond_json(c, 413, {"error": "too_large"})
		return
	c.ctx = HashingContext.new()
	c.ctx.start(HashingContext.HASH_SHA256)
	c.state = 1
	_feed_body(c, rest)


func _precheck(c: Conn) -> String:
	var peer := str(c.headers.get("x-sync-device", ""))
	if peer.is_empty() or not _safe_id(peer) or pairing.get_pair(peer).is_empty():
		return "not_paired"
	if not SyncPairing.ts_ok(str(c.headers.get("x-sync-ts", ""))):
		return "clock"
	if str(c.headers.get("x-sync-auth", "")).is_empty():
		return "no_auth"
	c.peer_id = peer
	return ""


static func _safe_id(id: String) -> bool:
	if id.length() > 64:
		return false
	for ch in id:
		if not ("0123456789abcdefABCDEF-".contains(ch)):
			return false
	return true


func _feed_body(c: Conn, bytes: PackedByteArray) -> void:
	var left := c.length - c.received
	if bytes.size() > left:
		bytes = bytes.slice(0, left)
	if not bytes.is_empty():
		c.ctx.update(bytes)
		if c.body_file != null:
			c.body_file.store_buffer(bytes)
		else:
			c.body.append_array(bytes)
		c.received += bytes.size()
	if c.received >= c.length:
		if c.body_file != null:
			c.body_file.close()
			c.body_file = null
		_handle(c, c.ctx.finish().hex_encode())


func _handle(c: Conn, body_sha: String) -> void:
	var route := _route(c)
	if route in AUTH_ROUTES:
		var pair := pairing.get_pair(c.peer_id)
		var claimed := str(c.headers.get("x-sync-auth", ""))
		var expect := SyncPairing.request_auth(str(pair.get("secret", "")), c.method, c.target, body_sha, str(c.headers.get("x-sync-ts", "")),
			str(c.headers.get("x-sync-nonce", "")))
		var now := Time.get_ticks_msec()
		for k in _seen_auth.keys():
			if int(_seen_auth[k]) < now:
				_seen_auth.erase(k)
		if not SyncPairing.const_eq(expect, claimed):
			_respond_json(c, 401, {"error": "bad_auth"})
			return
		if _seen_auth.has(claimed):
			_respond_json(c, 401, {"error": "replay"})
			return
		_seen_auth[claimed] = now + (SyncPairing.MAX_SKEW_S * 2 + 10) * 1000
		c.secret = str(pair.secret)
		c.auth = claimed
		request_started.emit(c.method, c.path)
	var info := pairing.library_info(root)
	match route:
		"GET /hello":
			_respond_json(c, 200, {"app": adapter.APP, "device_id": info.device_id, "device_name": info.device_name,
				"library_id": info.library_id, "pairing": pairing.is_pairing_open()})
		"POST /pair/start", "POST /pair/finish":
			var body = JSON.parse_string(c.body.get_string_from_utf8())
			if not body is Dictionary:
				_respond_json(c, 400, {"error": "bad_json"})
				return
			var res: Array = pairing.host_pair_start(body, adapter.APP, str(info.library_id)) if route == "POST /pair/start" \
				else pairing.host_pair_finish(body, adapter.APP, str(info.library_id), c.ip)
			_respond_json(c, res[0], res[1])
		"GET /manifest":
			var files := SyncManifest.build(root, adapter.excludes(), adapter)
			_respond_json(c, 200, {"app": adapter.APP, "library_id": info.library_id, "device_id": info.device_id,
				"device_name": info.device_name, "files": files})
		"GET /file":
			_get_file(c)
		"PUT /file":
			_put_file(c, body_sha)
		"DELETE /file":
			_delete_file(c)
		"POST /commit":
			_commit(c)
		"POST /backup":
			var name := "before-first-sync " + Time.get_datetime_string_from_system().replace(":", "").replace("T", " ")
			var dest := SyncManifest.backup_library(root, name)
			_respond_json(c, 200, {"path": dest.trim_prefix(root + "/")})
		_:
			_respond_json(c, 404, {"error": "not_found"})


func _current_sha(rel: String) -> String:
	var abs_path := root.path_join(rel)
	return SyncManifest.hash_file(abs_path, rel, adapter) if FileAccess.file_exists(abs_path) else ""


## X-If-Sha256: what the client thinks is here now ("-" = nothing). Empty header = no check.
func _if_ok(c: Conn, rel: String) -> bool:
	if not c.headers.has("x-if-sha256"):
		return true
	var want := str(c.headers["x-if-sha256"])
	return _current_sha(rel) == ("" if want == "-" else want)


func _get_file(c: Conn) -> void:
	var rel := str(c.query.p)
	var abs_path := root.path_join(rel)
	if not FileAccess.file_exists(abs_path):
		_respond_json(c, 404, {"error": "no_file"})
		return
	var sha := SyncManifest.raw_sha256_file(abs_path)
	var f := FileAccess.open(abs_path, FileAccess.READ)
	if f == null:
		_respond_json(c, 500, {"error": "cant_read"})
		return
	_respond(c, 200, PackedByteArray(), {"Content-Type": "application/octet-stream", "X-Sha256": sha}, f, f.get_length(), sha)


func _put_file(c: Conn, body_sha: String) -> void:
	var rel := str(c.query.p)
	var abs_path := root.path_join(rel)
	if str(c.headers.get("x-sha256", "")) != body_sha:
		_respond_json(c, 400, {"error": "sha_mismatch"})
		return
	if not _if_ok(c, rel):
		_respond_json(c, 409, {"error": "changed", "current": _current_sha(rel)})
		return
	if adapter.has_method("apply_incoming") and adapter.has_method("has_view") and adapter.has_view(rel):
		var incoming := FileAccess.get_file_as_bytes(c.tmp_path)
		var current := FileAccess.get_file_as_bytes(abs_path) if FileAccess.file_exists(abs_path) else PackedByteArray()
		var f := FileAccess.open(c.tmp_path, FileAccess.WRITE)
		f.store_buffer(adapter.apply_incoming(rel, incoming, current))
		f.close()
	if not SyncManifest.replace_with(c.tmp_path, abs_path):
		_respond_json(c, 500, {"error": "cant_replace"})
		return
	c.tmp_path = ""
	_note_changed(c.peer_id, rel)
	_respond_json(c, 200, {"sha256": _current_sha(rel)})


func _delete_file(c: Conn) -> void:
	var rel := str(c.query.p)
	if not _if_ok(c, rel):
		_respond_json(c, 409, {"error": "changed", "current": _current_sha(rel)})
		return
	if not SyncManifest.move_to_deleted(root, rel):
		_respond_json(c, 500, {"error": "cant_delete"})
		return
	_note_changed(c.peer_id, rel)
	_respond_json(c, 200, {})


func _note_changed(peer: String, rel: String) -> void:
	if not _changed.has(peer):
		_changed[peer] = {}
	_changed[peer][rel] = true
	files_changed.emit([rel])


func _commit(c: Conn) -> void:
	var body = JSON.parse_string(c.body.get_string_from_utf8())
	if not body is Dictionary or not body.get("base") is Dictionary:
		_respond_json(c, 400, {"error": "bad_json"})
		return
	var base_path := root.path_join(".sync/base-%s.json" % c.peer_id)
	if not SyncManifest.write_bytes_atomic(base_path, JSON.stringify(body.base, "\t", true).to_utf8_buffer()):
		_respond_json(c, 500, {"error": "cant_write"})
		return
	if not str(body.get("library_id", "")).is_empty():
		pairing.set_library_id(root, str(body.library_id))
	pairing.save_pair(c.peer_id, {"last_sync": Time.get_datetime_string_from_system(), "last_ip": c.ip})
	var changed: Array = (_changed.get(c.peer_id, {}) as Dictionary).keys()
	changed.sort()
	_changed.erase(c.peer_id)
	_respond_json(c, 200, {"ok": true})
	synced.emit(c.peer_id, {"changed": changed, "peer_name": str(pairing.get_pair(c.peer_id).get("name", ""))})


# ---------------------------------------------------------------- responses

func _respond_json(c: Conn, status: int, data: Dictionary) -> void:
	_respond(c, status, JSON.stringify(data).to_utf8_buffer(), {"Content-Type": "application/json"})


func _respond(c: Conn, status: int, body: PackedByteArray, headers: Dictionary, file: FileAccess = null, file_len: int = 0, file_sha: String = "") -> void:
	if c.body_file != null:
		c.body_file.close()
		c.body_file = null
	if not c.tmp_path.is_empty() and FileAccess.file_exists(c.tmp_path):
		DirAccess.remove_absolute(c.tmp_path)
	c.tmp_path = ""
	var length := file_len if file != null else body.size()
	var sha := file_sha if file != null else SyncManifest.sha256_hex(body)
	var head := "HTTP/1.1 %d %s\r\nContent-Length: %d\r\nConnection: close\r\n" % [status, STATUS_TEXT.get(status, "Error"), length]
	for k in headers:
		head += "%s: %s\r\n" % [k, headers[k]]
	if not c.secret.is_empty():
		head += "X-Sync-Auth: %s\r\n" % SyncPairing.response_auth(c.secret, status, c.auth, sha)
	head += "\r\n"
	c.out = head.to_utf8_buffer()
	c.out.append_array(body)
	c.out_file = file
	c.state = 2
	c.last_ms = Time.get_ticks_msec()
	request_done.emit(c.method, c.target, status)
	_send_some(c)


func _send_some(c: Conn) -> void:
	for i in 64:
		if c.out.is_empty() and c.out_file != null:
			if c.out_file.get_position() < c.out_file.get_length():
				c.out = c.out_file.get_buffer(SEND_CHUNK)
			else:
				c.out_file.close()
				c.out_file = null
		if c.out.is_empty():
			c.state = 3   # sent: wait for the client to close (or DRAIN_MS)
			c.last_ms = Time.get_ticks_msec()
			return
		var r := c.peer.put_partial_data(c.out)
		if r[0] != OK:
			_drop(c)
			return
		var sent: int = r[1]
		if sent <= 0:
			return
		c.last_ms = Time.get_ticks_msec()
		c.out = c.out.slice(sent)
