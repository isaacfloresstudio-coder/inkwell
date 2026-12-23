class_name SyncClient
extends Node

## The phone side of the suite sync (docs/SYNC.md sections 2-4): finds the paired PC, runs a
## whole three-way sync over HTTPClient (polled: every wait is one process frame, so the app
## and an in-process host keep running) and reports {ok, up, down, deleted, conflicts, error}.
##
## Usage (app):
##   var client := SyncClient.new(); add_child(client)
##   client.setup(store.root, SyncAdapterTrainLog.new(), SyncPairing.new())
##   var hosts := await client.discover()                 # [{ip, name, port, library_id}]
##   var p := await client.pair(ip, port, "123456")       # {ok, peer_id, name, error, message}
##   var r := await client.sync_paired()                  # finds the PC, syncs
##   if r.error == "first_sync": ask, then await client.sync_paired("", r.default_mode / chosen mode)
##   show r.message ("SYNCED: 3 up, 5 down" or the error in plain words) and r.notice (conflicts)
## Result: {ok, up, down, deleted, merged, conflicts, conflict_paths, changed (local paths
## written), error ("" | code), message, notice, default_mode (first_sync only)}.

signal progress(done: int, total: int, path: String)
signal finished(result: Dictionary)

const MAX_ROUNDS := 5
const METHODS := {"GET": HTTPClient.METHOD_GET, "PUT": HTTPClient.METHOD_PUT, "POST": HTTPClient.METHOD_POST, "DELETE": HTTPClient.METHOD_DELETE}
const MESSAGES := {
	"unreachable": "Can't find your PC. Is %s open on it and on the same Wi-Fi?",
	"not_paired": "This phone isn't paired with a PC yet. On the PC open SETTINGS > SYNC WITH PHONE.",
	"auth": "Your PC didn't accept this phone. Pair them again in SETTINGS > SYNC WITH PHONE on the PC.",
	"clock": "The phone's clock and the PC's clock are more than 5 minutes apart. Fix the time on one of them.",
	"wrong_app": "That PC is running a different app, not %s.",
	"wrong_peer": "A different PC answered. Pair with this one first.",
	"different_library": "The PC has a different library open than the one this phone syncs with.",
	"first_sync": "First sync with this PC: choose which library to keep.",
	"interrupted": "The sync stopped halfway (the connection dropped). Nothing is lost: sync again.",
	"busy": "Files kept changing during the sync. Sync again.",
	"busy_already": "A sync is already running.",
	"wrong_code": "That code isn't right. Check the code on the PC.",
	"pairing_closed": "The PC isn't pairing right now. Open SETTINGS > SYNC WITH PHONE on the PC.",
	"bad_host": "That PC didn't prove it knows the code. Try again.",
	"bad_mode": "Unknown first-sync choice.",
	"local_write_lost": "This phone wrote %s but can't see it afterwards (storage permission). Nothing was deleted; the sync stopped.",
	"unreadable": "Can't read %s on this device. Nothing was deleted; the sync stopped.",
	"error": "The sync failed: %s",
}

var root := ""
var adapter = null
var pairing: SyncPairing
var timeout_ms := 15000
var discovery_port := SyncPairing.DISCOVERY_PORT
## Test hook: after this many file transfers the next one fails like a dropped connection.
var abort_after := -1
## Test hook: called with the absolute path after a download lands (deleting the file there
## simulates Android hiding a file the app just wrote).
var after_download_for_test := Callable()

var _host := ""
var _port := 0
var _secret := ""
var _device_id := ""
var _transfers := 0
var _busy := false


func setup(p_root: String, p_adapter, p_pairing: SyncPairing) -> void:
	root = p_root.replace("\\", "/").trim_suffix("/")
	adapter = p_adapter
	pairing = p_pairing


func message_for(code: String, detail: String = "") -> String:
	var m := str(MESSAGES.get(code, MESSAGES.error))
	if not m.contains("%s"):
		return m
	return m % (adapter.APP_TITLE if code in ["unreachable", "wrong_app"] else (detail if not detail.is_empty() else code))


# ---------------------------------------------------------------- discovery and pairing

## Broadcasts "SUITE-SYNC?<app>" and collects answers for `timeout_s`.
func discover(timeout_s: float = 1.5, targets: Array = ["255.255.255.255"]) -> Array:
	var probe := SyncPairing.Probe.new()
	if probe.send(adapter.APP, targets, discovery_port) != OK:
		return []
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < int(timeout_s * 1000.0):
		probe.poll()
		await get_tree().process_frame
	var hosts := probe.poll()
	probe.stop()
	return hosts


## Pairs with the PC at host:port using the code it shows. {ok, peer_id, name, error, message}.
func pair(host: String, port: int, code: String) -> Dictionary:
	_host = host
	_port = port
	var begin := SyncPairing.client_begin()
	var me := pairing.device()
	var r: Dictionary = await _req("POST", "/pair/start", _json({"app": adapter.APP, "device_id": me.device_id,
		"device_name": me.device_name, "phone_nonce": begin.phone_nonce, "public_key": begin.public_key}), {}, false)
	if not r.error.is_empty():
		return _pair_fail(r.error)
	var pc = _parse(r.body)
	if r.status != 200 or not pc is Dictionary:
		return _pair_fail(str(pc.get("error", "error")) if pc is Dictionary else "error")
	var pr := SyncPairing.client_proof(code, begin, str(pc.pc_nonce))
	r = await _req("POST", "/pair/finish", _json({"device_id": me.device_id, "proof": pr}), {}, false)
	if not r.error.is_empty():
		return _pair_fail(r.error)
	var fin = _parse(r.body)
	if not fin is Dictionary:
		return _pair_fail("error")
	if r.status != 200:
		var out := _pair_fail(str(fin.get("error", "error")))
		out["attempts_left"] = int(fin.get("attempts_left", 0))
		out["new_code"] = bool(fin.get("new_code", false))
		return out
	if not SyncPairing.client_check_reply(code, begin, str(pc.pc_nonce), str(fin.get("proof", ""))):
		return _pair_fail("bad_host")
	var secret := SyncPairing.client_secret(begin, str(fin.get("secret_enc", "")))
	if secret.is_empty():
		return _pair_fail("bad_host")
	pairing.save_pair(str(pc.device_id), {"secret": secret, "name": str(pc.device_name), "app": adapter.APP, "role": "host",
		"library_id": str(pc.library_id), "last_ip": host, "port": port, "paired_at": Time.get_datetime_string_from_system()})
	return {"ok": true, "peer_id": str(pc.device_id), "name": str(pc.device_name), "error": "", "message": "Paired with %s." % pc.device_name}


func _pair_fail(code: String) -> Dictionary:
	return {"ok": false, "error": code, "message": message_for(code)}


## The one tap: finds the paired PC (broadcast, then its last known address) and syncs.
func sync_paired(peer_id: String = "", first_mode: String = "", targets: Array = ["255.255.255.255"]) -> Dictionary:
	var all := pairing.pairs()
	if peer_id.is_empty():
		for k in all:
			if str(all[k].get("role", "")) == "host" and str(all[k].get("app", adapter.APP)) == adapter.APP:
				peer_id = k
				break
	var pr := pairing.get_pair(peer_id)
	if pr.is_empty():
		return _result_fail({}, "not_paired")
	var candidates: Array = []
	for h in await discover(1.0, targets):
		candidates.append([h.ip, int(h.port)])
	if not str(pr.get("last_ip", "")).is_empty() and int(pr.get("port", 0)) > 0:
		candidates.append([str(pr.last_ip), int(pr.port)])
	for c in candidates:
		_host = c[0]
		_port = c[1]
		var hello: Dictionary = await _req("GET", "/hello", PackedByteArray(), {}, false)
		var h = _parse(hello.body) if hello.error.is_empty() else null
		if h is Dictionary and str(h.get("device_id", "")) == peer_id:
			return await sync(c[0], c[1], peer_id, first_mode)
	return _result_fail({}, "unreachable")


# ---------------------------------------------------------------- the sync

func sync(host: String, port: int, peer_id: String, first_mode: String = "") -> Dictionary:
	if _busy:
		return _result_fail({}, "busy_already")
	_busy = true
	var res: Dictionary = await _sync(host, port, peer_id, first_mode)
	_busy = false
	finished.emit(res)
	return res


func _new_result() -> Dictionary:
	return {"ok": false, "up": 0, "down": 0, "deleted": 0, "merged": 0, "conflicts": 0, "conflict_paths": [],
		"changed": [], "error": "", "message": "", "notice": "", "notes": []}


func _result_fail(res: Dictionary, code: String, detail: String = "") -> Dictionary:
	if res.is_empty():
		res = _new_result()
	res.ok = false
	res.error = code
	res.message = message_for(code, detail)
	return res


func _sync(host: String, port: int, peer_id: String, first_mode: String) -> Dictionary:
	var res := _new_result()
	var pr := pairing.get_pair(peer_id)
	if pr.is_empty() or str(pr.get("secret", "")).is_empty():
		return _result_fail(res, "not_paired")
	_host = host
	_port = port
	_secret = str(pr.secret)
	_device_id = str(pairing.device().device_id)
	_transfers = 0
	var peer_name := str(pr.get("name", "PC"))
	var r: Dictionary = await _get_json("/manifest")
	if not r.error.is_empty():
		return _result_fail(res, r.error, str(r.get("detail", "")))
	var remote: Dictionary = r.data
	if str(remote.get("app", "")) != adapter.APP:
		return _result_fail(res, "wrong_app")
	if str(remote.get("device_id", "")) != peer_id:
		return _result_fail(res, "wrong_peer")
	var lib := pairing.library_info(root)
	var base_path := root.path_join(".sync/base-%s.json" % peer_id)
	var stored = JSON.parse_string(FileAccess.get_file_as_string(base_path)) if FileAccess.file_exists(base_path) else null
	var mode := ""
	if not stored is Dictionary:
		if first_mode.is_empty():
			res = _result_fail(res, "first_sync")
			res["default_mode"] = SyncPlan.MODE_TAKE_REMOTE if adapter.is_starter_library(root) else SyncPlan.MODE_COMBINE
			return res
		if not first_mode in SyncPlan.MODES:
			return _result_fail(res, "bad_mode")
		mode = first_mode
		var stamp := Time.get_datetime_string_from_system().replace(":", "").replace("T", " ")
		# the side that is replaced is copied first (COMBINE BOTH: both sides, to be safe)
		if mode in [SyncPlan.MODE_TAKE_REMOTE, SyncPlan.MODE_COMBINE]:
			SyncManifest.backup_library(root, "before-first-sync " + stamp)
		if mode in [SyncPlan.MODE_GIVE_LOCAL, SyncPlan.MODE_COMBINE]:
			var b: Dictionary = await _post_json("/backup", {})
			if not b.error.is_empty():
				return _result_fail(res, b.error, str(b.get("detail", "")))
		if mode == SyncPlan.MODE_COMBINE:
			var books := {}
			for p in adapter.combine_probe_paths(remote.files):
				var g: Dictionary = await _req("GET", _file_target(p))
				if not g.error.is_empty():
					return _result_fail(res, g.error)
				if g.status == 200:
					books[p] = _parse(g.body)
			res.notes = adapter.prepare_combine(root, books)
	elif str(lib.library_id) != str(remote.get("library_id", "")):
		return _result_fail(res, "different_library")
	var working: Dictionary = stored if stored is Dictionary else {}
	var written_here: Array = []   # files this sync wrote locally: a later scan must see them
	var converged := false
	for rnd in MAX_ROUNDS:
		if rnd > 0:
			r = await _get_json("/manifest")
			if not r.error.is_empty():
				return _result_fail(res, r.error, str(r.get("detail", "")))
			remote = r.data
		var unreadable: Array = []
		var local := SyncManifest.build(root, adapter.excludes(), adapter, true, unreadable)
		if not unreadable.is_empty():
			return _result_fail(res, "unreadable", str(unreadable[0]))
		# a file we just wrote that the scan can't see would plan as "deleted here" and be
		# deleted on the PC: stop instead (nothing committed, the old base stays)
		for w in written_here:
			if not local.has(w):
				return _result_fail(res, "local_write_lost", str(w))
		var plan := SyncPlan.plan(working, local, remote.files, mode if rnd == 0 else "")
		if plan.actions.is_empty():
			working = plan.base
			converged = true
			break
		var next: Dictionary = plan.base
		var acts := _ordered(plan.actions)
		var done := 0
		for a in acts:
			progress.emit(done, acts.size(), a.path)
			var out: Dictionary = await _do(a, peer_name, remote.files, res)
			if not out.error.is_empty():
				return _result_fail(res, out.error, str(out.get("detail", "")))
			if str(a.op) == "download" and not out.get("keep_old", false) and not written_here.has(a.path):
				written_here.append(a.path)
			if out.get("keep_old", false):
				if working.has(a.path):
					next[a.path] = working[a.path]
				else:
					next.erase(a.path)
			elif str(out.sha).is_empty():
				next.erase(a.path)
			else:
				next[a.path] = str(out.sha)
			done += 1
		progress.emit(done, acts.size(), "")
		working = next
	if not converged:
		return _result_fail(res, "busy")
	var c: Dictionary = await _post_json("/commit", {"base": working, "library_id": str(remote.get("library_id", ""))})
	if not c.error.is_empty():
		return _result_fail(res, c.error, str(c.get("detail", "")))
	SyncManifest.write_bytes_atomic(base_path, JSON.stringify(working, "\t", true).to_utf8_buffer())
	pairing.set_library_id(root, str(remote.get("library_id", "")))
	_store_objects(working)
	pairing.save_pair(peer_id, {"last_sync": Time.get_datetime_string_from_system(), "last_ip": host, "port": port})
	res.ok = true
	res.message = "SYNCED: %d up, %d down" % [res.up, res.down]
	res.notice = adapter.conflict_notice(int(res.conflicts))
	return res


## Page conflicts first (their copies register in book.json), index files (book.json,
## state.json) last, so a book.json merge sees the registered copies.
func _ordered(actions: Array) -> Array:
	var out := actions.duplicate()
	var rank := func(a):
		var idx: bool = str(a.path).ends_with(".json")
		return (2 if idx else 0) + (0 if a.op == "conflict" else 1)
	out.sort_custom(func(x, y):
		var rx: int = rank.call(x)
		var ry: int = rank.call(y)
		return rx < ry if rx != ry else str(x.path) < str(y.path))
	return out


func _local_sha(rel: String) -> String:
	var abs_path := root.path_join(rel)
	return SyncManifest.hash_file(abs_path, rel, adapter) if FileAccess.file_exists(abs_path) else ""


func _view_sha(rel: String, bytes: PackedByteArray) -> String:
	return SyncManifest.sha256_hex(SyncManifest.view_bytes(rel, bytes, adapter))


## One action. Returns {error, sha (new base value, "" = none), keep_old (re-plan next round)}.
func _do(a: Dictionary, peer_name: String, remote_files: Dictionary, res: Dictionary) -> Dictionary:
	var p: String = a.path
	match str(a.op):
		"record":
			return {"error": "", "sha": a.local}
		"download":
			if _local_sha(p) != str(a.local):
				return {"error": "", "keep_old": true}   # changed here meanwhile: next round decides
			var d: Dictionary = await _download(p)
			if not d.error.is_empty() or d.get("keep_old", false):
				return d
			res.down += 1
			res.changed.append(p)
			return d
		"upload":
			var abs_path := root.path_join(p)
			if not FileAccess.file_exists(abs_path):
				return {"error": "", "keep_old": true}
			var bytes := FileAccess.get_file_as_bytes(abs_path)
			var u: Dictionary = await _upload(p, bytes, str(a.remote))
			if not u.error.is_empty() or u.get("keep_old", false):
				return u
			res.up += 1
			return {"error": "", "sha": _view_sha(p, bytes)}
		"delete_local":
			if _local_sha(p) != str(a.local):
				return {"error": "", "keep_old": true}
			if not SyncManifest.move_to_deleted(root, p):
				return {"error": "error", "detail": "can't move " + p}
			res.deleted += 1
			res.changed.append(p)
			return {"error": "", "sha": ""}
		"delete_remote":
			var r: Dictionary = await _req("DELETE", _file_target(p), PackedByteArray(), {"X-If-Sha256": _if(str(a.remote))})
			if not r.error.is_empty():
				return r
			if r.status == 409 or r.status == 404:
				return {"error": "", "keep_old": true}
			if r.status != 200:
				return _status_error(r)
			res.deleted += 1
			return {"error": "", "sha": ""}
		"conflict":
			return await _conflict(a, peer_name, remote_files, res)
	return {"error": "error", "detail": "unknown action " + str(a.op)}


func _if(sha: String) -> String:
	return "-" if sha.is_empty() else sha


## GET the file into its scratch path, let the adapter shape it, rename it into place.
func _download(p: String) -> Dictionary:
	var abs_path := root.path_join(p)
	var tmp := SyncManifest.scratch_for(abs_path)
	DirAccess.make_dir_recursive_absolute(abs_path.get_base_dir())
	var r: Dictionary = await _req("GET", _file_target(p), PackedByteArray(), {}, true, tmp)
	if not r.error.is_empty():
		DirAccess.remove_absolute(tmp)
		return r
	if r.status == 404:
		DirAccess.remove_absolute(tmp)
		return {"error": "", "keep_old": true}
	if r.status != 200 or str(r.headers.get("x-sha256", "")) != str(r.sha):
		DirAccess.remove_absolute(tmp)
		return _status_error(r) if r.status != 200 else {"error": "interrupted"}
	var incoming := FileAccess.get_file_as_bytes(tmp)
	if adapter.has_view(p):
		var current := FileAccess.get_file_as_bytes(abs_path) if FileAccess.file_exists(abs_path) else PackedByteArray()
		var shaped: PackedByteArray = adapter.apply_incoming(p, incoming, current)
		var f := FileAccess.open(tmp, FileAccess.WRITE)
		f.store_buffer(shaped)
		f.close()
	if not SyncManifest.replace_with(tmp, abs_path):
		DirAccess.remove_absolute(tmp)
		return {"error": "error", "detail": "can't write " + p}
	if after_download_for_test.is_valid():
		after_download_for_test.call(abs_path)
	return {"error": "", "sha": _local_sha(p)}


func _upload(p: String, bytes: PackedByteArray, expect_remote: String) -> Dictionary:
	var r: Dictionary = await _req("PUT", _file_target(p), bytes, {"X-Sha256": SyncManifest.sha256_hex(bytes), "X-If-Sha256": _if(expect_remote),
		"Content-Type": "application/octet-stream"})
	if not r.error.is_empty():
		return r
	if r.status == 409:
		return {"error": "", "keep_old": true}
	if r.status != 200:
		return _status_error(r)
	return {"error": ""}


## Both sides changed it: the adapter's merge when it is clean, else keep ours and save theirs
## next to it as "<name> (conflict <PeerName> <yyyy-mm-dd>).<ext>" (registered in its book).
func _conflict(a: Dictionary, peer_name: String, remote_files: Dictionary, res: Dictionary) -> Dictionary:
	var p: String = a.path
	var abs_path := root.path_join(p)
	if not FileAccess.file_exists(abs_path) or _local_sha(p) != str(a.local):
		return {"error": "", "keep_old": true}
	var g: Dictionary = await _req("GET", _file_target(p))
	if not g.error.is_empty():
		return g
	if g.status == 404:
		return {"error": "", "keep_old": true}
	if g.status != 200 or str(g.headers.get("x-sha256", "")) != str(g.sha):
		return _status_error(g) if g.status != 200 else {"error": "interrupted"}
	var remote_bytes: PackedByteArray = g.body
	var remote_sha := _view_sha(p, remote_bytes)
	var local_bytes := FileAccess.get_file_as_bytes(abs_path)
	var base_bytes := PackedByteArray()
	var obj := root.path_join(".sync/objects").path_join(str(a.base))
	var base_known := not str(a.base).is_empty() and FileAccess.file_exists(obj)
	if base_known:
		base_bytes = FileAccess.get_file_as_bytes(obj)
	var m: Dictionary = adapter.merge(p, base_bytes, local_bytes, remote_bytes, {"root": root, "base_known": base_known}) if adapter.is_mergeable(p) else {"ok": false}
	if m.get("ok", false):
		var merged: PackedByteArray = m.bytes
		if merged != local_bytes:
			if not SyncManifest.write_bytes_atomic(abs_path, merged):
				return {"error": "error", "detail": "can't write " + p}
			res.changed.append(p)
		var msha := _view_sha(p, merged)
		if msha != remote_sha:
			var u: Dictionary = await _upload(p, merged, remote_sha)
			if not u.error.is_empty() or u.get("keep_old", false):
				return u
			res.up += 1
		res.merged += 1
		return {"error": "", "sha": msha}
	# conflict copy
	var copy_rel := _conflict_name(p, peer_name, remote_files)
	if not SyncManifest.write_bytes_atomic(root.path_join(copy_rel), adapter.conflict_copy_bytes(p, remote_bytes)):
		return {"error": "error", "detail": "can't write " + copy_rel}
	res.changed.append(copy_rel)
	for changed in adapter.register_conflict_copy(root, copy_rel, p):
		res.changed.append(changed)
	var up: Dictionary = await _upload(p, local_bytes, remote_sha)
	if not up.error.is_empty() or up.get("keep_old", false):
		return up
	res.up += 1
	res.conflicts += 1
	res.conflict_paths.append(p)
	return {"error": "", "sha": _view_sha(p, local_bytes)}


func _conflict_name(p: String, peer_name: String, remote_files: Dictionary) -> String:
	var dir := p.get_base_dir()
	var file := p.get_file()
	var ext := file.get_extension()
	var stem := file.get_basename() if not ext.is_empty() else file
	var label := "%s (conflict %s %s)" % [stem, SyncPairing.safe_label(peer_name), Time.get_date_string_from_system()]
	var n := 1
	while true:
		var name := label if n == 1 else "%s %d" % [label, n]
		var rel := name + ("." + ext if not ext.is_empty() else "")
		rel = rel if dir.is_empty() else dir + "/" + rel
		if not FileAccess.file_exists(root.path_join(rel)) and not remote_files.has(rel):
			return rel
		n += 1
	return p


## Base content of mergeable files, so a later conflict can be merged three-way:
## .sync/objects/<sha256> (the sync view), pruned to what some base still refers to.
func _store_objects(base: Dictionary) -> void:
	var dir := root.path_join(".sync/objects")
	DirAccess.make_dir_recursive_absolute(dir)
	for p in base:
		if not adapter.is_mergeable(p):
			continue
		var obj := dir.path_join(str(base[p]))
		if FileAccess.file_exists(obj):
			continue
		var abs_path := root.path_join(p)
		if not FileAccess.file_exists(abs_path):
			continue
		var v := SyncManifest.view_bytes(p, FileAccess.get_file_as_bytes(abs_path), adapter)
		if SyncManifest.sha256_hex(v) == str(base[p]):
			SyncManifest.write_bytes_atomic(obj, v)
	var keep := {}
	for f in DirAccess.get_files_at(root.path_join(".sync")):
		if f.begins_with("base-") and f.ends_with(".json"):
			var b = JSON.parse_string(FileAccess.get_file_as_string(root.path_join(".sync").path_join(f)))
			if b is Dictionary:
				for p in b:
					keep[str(b[p])] = true
	for f in DirAccess.get_files_at(dir):
		if not keep.has(f):
			DirAccess.remove_absolute(dir.path_join(f))


# ---------------------------------------------------------------- HTTP

func _file_target(p: String) -> String:
	return "/file?p=" + p.uri_encode()


func _json(d: Dictionary) -> PackedByteArray:
	return JSON.stringify(d).to_utf8_buffer()


func _parse(bytes: PackedByteArray):
	return JSON.parse_string(bytes.get_string_from_utf8()) if not bytes.is_empty() else null


func _status_error(r: Dictionary) -> Dictionary:
	var d = _parse(r.get("body", PackedByteArray()))
	var why := str(d.get("error", "")) if d is Dictionary else ""
	if r.get("status", 0) == 401:
		return {"error": "clock" if why == "clock" else "auth"}
	return {"error": "error", "detail": "%s %s" % [r.get("status", 0), why]}


func _get_json(target: String) -> Dictionary:
	var r: Dictionary = await _req("GET", target)
	if not r.error.is_empty():
		return r
	if r.status != 200:
		return _status_error(r)
	var d = _parse(r.body)
	if not d is Dictionary:
		return {"error": "error", "detail": "bad reply"}
	return {"error": "", "data": d}


func _post_json(target: String, data: Dictionary) -> Dictionary:
	var r: Dictionary = await _req("POST", target, _json(data), {"Content-Type": "application/json"})
	if not r.error.is_empty():
		return r
	if r.status != 200:
		return _status_error(r)
	return {"error": "", "data": _parse(r.body)}


## One request on a fresh connection. Signed requests send X-Sync-Device/-Ts/-Auth and check the
## response's X-Sync-Auth (every 200 must be signed). `to_file` streams the body to that path.
## Returns {error ("" | unreachable | interrupted | auth), status, headers (lower-case), body, sha}.
func _req(method: String, target: String, body: PackedByteArray = PackedByteArray(), headers: Dictionary = {},
		signed: bool = true, to_file: String = "") -> Dictionary:
	if target.begins_with("/file"):
		_transfers += 1
		if abort_after >= 0 and _transfers > abort_after:
			return {"error": "interrupted"}
	var http := HTTPClient.new()
	http.read_chunk_size = 1 << 20
	if http.connect_to_host(_host, _port) != OK:
		return {"error": "unreachable"}
	var t0 := Time.get_ticks_msec()
	while http.get_status() in [HTTPClient.STATUS_RESOLVING, HTTPClient.STATUS_CONNECTING]:
		http.poll()
		if Time.get_ticks_msec() - t0 > timeout_ms:
			http.close()
			return {"error": "unreachable"}
		await get_tree().process_frame
	if http.get_status() != HTTPClient.STATUS_CONNECTED:
		http.close()
		return {"error": "unreachable"}
	var h := PackedStringArray()
	var auth := ""
	if signed:
		var ts := str(int(Time.get_unix_time_from_system()))
		var nonce := SyncPairing.random_hex(8)
		auth = SyncPairing.request_auth(_secret, method, target, SyncManifest.sha256_hex(body), ts, nonce)
		h.append("X-Sync-Device: " + _device_id)
		h.append("X-Sync-Ts: " + ts)
		h.append("X-Sync-Nonce: " + nonce)
		h.append("X-Sync-Auth: " + auth)
	for k in headers:
		h.append("%s: %s" % [k, headers[k]])
	if http.request_raw(METHODS[method], target, h, body) != OK:
		http.close()
		return {"error": "interrupted"}
	t0 = Time.get_ticks_msec()
	while http.get_status() == HTTPClient.STATUS_REQUESTING:
		http.poll()
		if Time.get_ticks_msec() - t0 > timeout_ms:
			http.close()
			return {"error": "interrupted"}
		if http.get_status() == HTTPClient.STATUS_REQUESTING:
			await get_tree().process_frame
	if not http.has_response():
		http.close()
		return {"error": "interrupted"}
	var status := http.get_response_code()
	var rh := {}
	var raw_h := http.get_response_headers_as_dictionary()
	for k in raw_h:
		rh[str(k).to_lower()] = str(raw_h[k])
	var expected_len := http.get_response_body_length()
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	var out := PackedByteArray()
	var f: FileAccess = null
	if not to_file.is_empty() and status == 200:
		f = FileAccess.open(to_file, FileAccess.WRITE)
		if f == null:
			http.close()
			return {"error": "error", "detail": "can't write " + to_file}
	var got := 0
	t0 = Time.get_ticks_msec()
	while http.get_status() == HTTPClient.STATUS_BODY:
		http.poll()
		var chunk := http.read_response_body_chunk()
		if chunk.is_empty():
			if Time.get_ticks_msec() - t0 > timeout_ms:
				break
			await get_tree().process_frame
			continue
		t0 = Time.get_ticks_msec()
		ctx.update(chunk)
		got += chunk.size()
		if f != null:
			f.store_buffer(chunk)
		else:
			out.append_array(chunk)
	http.close()
	if f != null:
		f.close()
	if expected_len >= 0 and got != expected_len:
		return {"error": "interrupted"}
	var sha := ctx.finish().hex_encode()
	if signed:
		var claimed := str(rh.get("x-sync-auth", ""))
		var good := SyncPairing.const_eq(SyncPairing.response_auth(_secret, status, auth, sha), claimed)
		if status == 200 and not good:
			return {"error": "auth"}
		if status != 200 and status != 401 and not good:
			out = PackedByteArray()   # an unsigned error: trust only the status
	return {"error": "", "status": status, "headers": rh, "body": out, "sha": sha}
