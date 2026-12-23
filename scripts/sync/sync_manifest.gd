class_name SyncManifest
extends RefCounted

## Walks a library folder and lists every synced file: {rel_path: {sha256, size, mtime}}
## (docs/SYNC.md sections 1 and 3). Paths are relative with "/" separators.
## Hashes are cached by size+mtime in <root>/.sync/hashcache.json, so big files (audio) are only
## re-hashed when they change. A file modified in the last RACY_SECONDS is always re-hashed
## (mtimes have 1-second resolution, so a same-size edit within that second would look unchanged).
##
## The adapter (optional) can give a file a "sync view": the bytes that are compared and hashed
## instead of the raw file (TrainLog's .logbook/state.json minus its device-only keys). The
## manifest sha256 is the sha256 of that view.

## Never synced, for every app. Entries ending in "/" are folder names at any depth; others are
## globs matched against the file name (or against the whole path when they contain a "/").
const BASE_EXCLUDE := [".backups/", ".sync/", ".history/", ".pocketlog-inbox/",
	"*.tmp", "*.bak", "*.sync-tmp", "*.sync-bak", "*.sync-tmp.*", "*.sync-bak.*", "desktop.ini", ".DS_Store", "Thumbs.db"]
const CACHE_FILE := ".sync/hashcache.json"
const RACY_SECONDS := 2
const CHUNK := 1 << 20


## Builds the manifest. `excludes` = the app's SYNC_EXCLUDE (added to BASE_EXCLUDE).
## `adapter` may be null; if it has has_view(rel) / view(rel, bytes) those are used.
## `unreadable` (optional Array) gets every file that exists but couldn't be hashed: callers must
## treat those as errors, never as deleted.
static func build(root: String, excludes: Array = [], adapter = null, use_cache: bool = true, unreadable = null) -> Dictionary:
	root = root.replace("\\", "/").trim_suffix("/")
	var all_ex: Array = BASE_EXCLUDE + excludes
	var files: Array = []
	_walk(root, "", all_ex, files)
	var cache := {}
	var cache_path := root.path_join(CACHE_FILE)
	if use_cache and FileAccess.file_exists(cache_path):
		var c = JSON.parse_string(FileAccess.get_file_as_string(cache_path))
		if c is Dictionary:
			cache = c
	var out := {}
	var new_cache := {}
	var now := int(Time.get_unix_time_from_system())
	for rel in files:
		var abs_path := root.path_join(rel)
		var mtime := int(FileAccess.get_modified_time(abs_path))
		var size := _size_of(abs_path)
		if size < 0:
			continue   # vanished while walking
		var sha := ""
		var hit = cache.get(rel)
		if hit is Dictionary and int(hit.get("size", -1)) == size and int(hit.get("mtime", -1)) == mtime \
				and abs(now - mtime) > RACY_SECONDS:
			sha = str(hit.get("sha256", ""))
		if sha.is_empty():
			sha = hash_file(abs_path, rel, adapter)
			if sha.is_empty():
				if unreadable is Array:
					unreadable.append(rel)
				continue
		out[rel] = {"sha256": sha, "size": size, "mtime": mtime}
		new_cache[rel] = {"sha256": sha, "size": size, "mtime": mtime}
	if use_cache and not SyncManifest.same_dict(cache, new_cache):
		DirAccess.make_dir_recursive_absolute(root.path_join(".sync"))
		write_bytes_atomic(cache_path, JSON.stringify(new_cache, "\t", true).to_utf8_buffer())
	return out


static func same_dict(a: Dictionary, b: Dictionary) -> bool:
	return JSON.stringify(a, "", true) == JSON.stringify(b, "", true)


## True if a relative path is excluded from sync.
static func is_excluded(rel: String, excludes: Array = []) -> bool:
	var all_ex: Array = BASE_EXCLUDE + excludes
	var parts := rel.split("/")
	for i in parts.size():
		var is_dir := i < parts.size() - 1
		if _excluded_name(parts[i], "/".join(parts.slice(0, i + 1)), is_dir, all_ex):
			return true
	return false


static func _excluded_name(name: String, rel: String, is_dir: bool, all_ex: Array) -> bool:
	for pat in all_ex:
		var p := str(pat)
		if p.ends_with("/"):
			if is_dir and (name == p.trim_suffix("/") or rel.match(p.trim_suffix("/"))):
				return true
		elif not is_dir:
			if p.contains("/"):
				if rel.match(p):
					return true
			elif name.match(p):
				return true
	return false


## A relative path that is safe to write under a library root: no "..", no absolute path, no
## backslashes or drive letters, not excluded.
static func is_safe_rel(rel: String, excludes: Array = []) -> bool:
	if rel.is_empty() or rel.begins_with("/") or rel.contains("\\") or rel.contains(":") or rel.length() > 1024:
		return false
	for part in rel.split("/"):
		if part.is_empty() or part == "." or part == "..":
			return false
	return not is_excluded(rel, excludes)


static func _walk(root: String, rel_dir: String, all_ex: Array, out: Array) -> void:
	var abs_dir := root if rel_dir.is_empty() else root.path_join(rel_dir)
	var d := DirAccess.open(abs_dir)
	if d == null:
		return
	d.include_hidden = true
	var names: Array = Array(d.get_files())
	names.sort()
	for f in names:
		var rel: String = f if rel_dir.is_empty() else rel_dir + "/" + f
		if not _excluded_name(f, rel, false, all_ex):
			out.append(rel)
	var dirs: Array = Array(d.get_directories())
	dirs.sort()
	for sub in dirs:
		var rel: String = sub if rel_dir.is_empty() else rel_dir + "/" + sub
		if not _excluded_name(sub, rel, true, all_ex):
			_walk(root, rel, all_ex, out)


static func _size_of(abs_path: String) -> int:
	var f := FileAccess.open(abs_path, FileAccess.READ)
	if f == null:
		return -1
	var n := f.get_length()
	f.close()
	return n


## sha256 (hex) of a file's sync view (streamed for files without a view).
static func hash_file(abs_path: String, rel: String = "", adapter = null) -> String:
	if adapter != null and adapter.has_method("has_view") and adapter.has_view(rel):
		var bytes := FileAccess.get_file_as_bytes(abs_path)
		if bytes.is_empty() and not FileAccess.file_exists(abs_path):
			return ""
		return sha256_hex(adapter.view(rel, bytes))
	return raw_sha256_file(abs_path)


static func raw_sha256_file(abs_path: String) -> String:
	var f := FileAccess.open(abs_path, FileAccess.READ)
	if f == null:
		return ""
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	while f.get_position() < f.get_length():
		ctx.update(f.get_buffer(CHUNK))
	f.close()
	return ctx.finish().hex_encode()


static func sha256_hex(bytes: PackedByteArray) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	if not bytes.is_empty():
		ctx.update(bytes)
	return ctx.finish().hex_encode()


## The view bytes of a file (raw bytes when the adapter has no view for it).
static func view_bytes(rel: String, bytes: PackedByteArray, adapter = null) -> PackedByteArray:
	if adapter != null and adapter.has_method("has_view") and adapter.has_view(rel):
		return adapter.view(rel, bytes)
	return bytes


# ---------------------------------------------------------------- file helpers shared by host/client

## A sibling scratch path that KEEPS the extension: "Notes/a.md" -> "Notes/a.sync-tmp.md".
## Android's scoped storage indexes a file by its MIME type (from the extension); renaming
## "a.md.sync-tmp" to "a.md" can leave the index on the old name, so an app without All files
## access can't see the file it just wrote. Same extension = same type.
static func scratch_for(path: String, tag: String = "sync-tmp") -> String:
	var ext := path.get_file().get_extension()
	if ext.is_empty():
		return path + "." + tag
	return path.get_basename() + "." + tag + "." + ext


## Old ("a.md.sync-tmp") and new ("a.sync-tmp.md") scratch names.
static func is_scratch_name(name: String) -> bool:
	return name.ends_with(".sync-tmp") or name.ends_with(".sync-bak") \
		or name.contains(".sync-tmp.") or name.contains(".sync-bak.")


## Writes bytes to scratch_for(path), then renames it over the target (falls back to a swap
## through scratch_for(path, "sync-bak") when Windows refuses to rename over an existing file).
static func write_bytes_atomic(path: String, bytes: PackedByteArray) -> bool:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var tmp := scratch_for(path)
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return false
	f.store_buffer(bytes)
	f.close()
	return replace_with(tmp, path)


## Renames `tmp` over `path` (atomic where the OS allows it).
static func replace_with(tmp: String, path: String) -> bool:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	if not FileAccess.file_exists(path):
		return DirAccess.rename_absolute(tmp, path) == OK
	if DirAccess.rename_absolute(tmp, path) == OK:
		return true
	var bak := scratch_for(path, "sync-bak")
	DirAccess.remove_absolute(bak)
	if DirAccess.rename_absolute(path, bak) != OK:
		return false
	if DirAccess.rename_absolute(tmp, path) != OK:
		DirAccess.rename_absolute(bak, path)
		return false
	DirAccess.remove_absolute(bak)
	return true


## Moves a library file to <root>/.backups/sync-deleted <yyyy-mm-dd>/<rel> (never erased),
## then removes folders the move left empty (up to, not including, the root).
static func move_to_deleted(root: String, rel: String) -> bool:
	var src := root.path_join(rel)
	if not FileAccess.file_exists(src):
		return true
	var day := Time.get_date_string_from_system()
	var dest := root.path_join(".backups").path_join("sync-deleted " + day).path_join(rel)
	if FileAccess.file_exists(dest):
		var ext := rel.get_extension()
		var suffix := "." + ext if not ext.is_empty() else ""
		var stem := dest.trim_suffix(suffix)
		var stamp := Time.get_time_string_from_system().replace(":", "")
		dest = "%s %s%s" % [stem, stamp, suffix]
		var n := 2
		while FileAccess.file_exists(dest):
			dest = "%s %s-%d%s" % [stem, stamp, n, suffix]
			n += 1
	DirAccess.make_dir_recursive_absolute(dest.get_base_dir())
	var ok := DirAccess.rename_absolute(src, dest) == OK
	if not ok:
		ok = DirAccess.copy_absolute(src, dest) == OK and DirAccess.remove_absolute(src) == OK
	if ok:
		remove_empty_parents(root, rel)
	return ok


static func remove_empty_parents(root: String, rel: String) -> void:
	var parts := rel.split("/")
	for n in range(parts.size() - 1, 0, -1):
		var dir := root.path_join("/".join(parts.slice(0, n)))
		var d := DirAccess.open(dir)
		if d == null:
			continue
		d.include_hidden = true
		if d.get_files().size() > 0 or d.get_directories().size() > 0:
			return
		DirAccess.remove_absolute(dir)


## Copies a whole library to <root>/.backups/<name>/ (everything except .backups and .sync).
static func backup_library(root: String, name: String) -> String:
	var dest := root.path_join(".backups").path_join(name)
	_copy_tree(root, dest, true)
	return dest


static func _copy_tree(from: String, to: String, top: bool) -> void:
	DirAccess.make_dir_recursive_absolute(to)
	var d := DirAccess.open(from)
	if d == null:
		return
	d.include_hidden = true
	for f in d.get_files():
		if not is_scratch_name(f):
			DirAccess.copy_absolute(from.path_join(f), to.path_join(f))
	for sub in d.get_directories():
		if top and sub in [".backups", ".sync"]:
			continue
		_copy_tree(from.path_join(sub), to.path_join(sub), false)
