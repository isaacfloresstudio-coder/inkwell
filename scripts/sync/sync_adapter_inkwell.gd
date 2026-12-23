class_name SyncAdapterInkWell
extends RefCounted

## Everything InkWell-specific about sync (docs/SYNC.md sections 1, 2 and 4). The generic engine
## (sync_manifest / sync_plan / sync_merge / sync_host / sync_client / sync_pairing, byte-identical
## to TrainLog's) only talks to an adapter through these hooks:
##   APP, APP_TITLE, excludes()
##   has_view(rel), view(rel, bytes)                 bytes that are compared/hashed for a file
##   apply_incoming(rel, incoming, current)          what to write when a file arrives
##   is_mergeable(rel), merge(rel, base, local, remote, ctx) -> {ok, bytes, how}
##   conflict_copy_bytes(rel, bytes), register_conflict_copy(root, copy_rel, orig_rel)
##   is_starter_library(root), combine_probe_paths(remote_manifest), prepare_combine(root, books)
##   conflict_notice(n)
## InkWell's rules:
##  - every page (lyrics, poems, journal days, Scratch) changed on both sides: front matter merged per
##    key, then the text line by line (diff3); a clean merge is applied silently, overlapping edits
##    keep both (the other side's version as a conflict copy, registered as a page of its book);
##  - book.json: pages = union by id; .inkwell/state.json: per key, device-only keys never travel;
##    .inkwell/dictionary.txt (your own words): a three-way union of its lines;
##  - COMBINE BOTH: Scratch (id "scraps") is matched on every device, a journal book is matched by
##    title (or as the only journal on each side), any book by id, so the same day's entry from
##    both devices meets at one path and is merged, not listed twice.

const APP := "inkwell"
const APP_TITLE := "InkWell"

## InkWell's extra excludes (added to SyncManifest.BASE_EXCLUDE, which already has .history/,
## .backups/, .sync/ and .pocketlog-inbox/). Per device: .trash (what THIS device deleted - a sync
## delete goes to .backups/sync-deleted instead) and the PocketLog writing-activity log (it carries
## this install's device id; each device sends its own days to PocketLog).
const SYNC_EXCLUDE := [".trash/", ".inkwell/activity.json"]

const STATE_PATH := ".inkwell/state.json"
const DICTIONARY_PATH := ".inkwell/dictionary.txt"
## state.json keys that belong to this device and never travel ("settings/x" = a key inside
## "settings"). Everything else (shelf order, spellcheck) is the person's and is merged per key.
const DEVICE_KEYS := ["last_book", "last_page", "recent", "carets", "window"]
const DEVICE_SETTINGS := ["ui_scale", "font", "size", "sidebar", "check_updates", "pocketlog"]


func excludes() -> Array:
	return SYNC_EXCLUDE


# ---------------------------------------------------------------- views (device-only keys)

func has_view(rel: String) -> bool:
	return rel == STATE_PATH


## state.json without its device-only keys, keys sorted: two devices whose shared settings agree
## hash the same even though their last page / window / text size differ.
func view(rel: String, bytes: PackedByteArray) -> PackedByteArray:
	if rel != STATE_PATH:
		return bytes
	var d = SyncMerge.parse_json(bytes)
	if not d is Dictionary:
		return bytes
	return JSON.stringify(_shared_state(d), "", true).to_utf8_buffer()


func _shared_state(d: Dictionary) -> Dictionary:
	var out := d.duplicate(true)
	for k in DEVICE_KEYS:
		out.erase(k)
	if out.get("settings") is Dictionary:
		for k in DEVICE_SETTINGS:
			out.settings.erase(k)
	return out


func _device_state(d: Dictionary) -> Dictionary:
	var out := {}
	for k in DEVICE_KEYS:
		if d.has(k):
			out[k] = d[k]
	if d.get("settings") is Dictionary:
		var s := {}
		for k in DEVICE_SETTINGS:
			if d.settings.has(k):
				s[k] = d.settings[k]
		if not s.is_empty():
			out["settings"] = s
	return out


func _with_device(shared: Dictionary, device: Dictionary) -> Dictionary:
	var out := shared.duplicate(true)
	for k in device:
		if k == "settings":
			if not out.get("settings") is Dictionary:
				out["settings"] = {}
			for sk in device.settings:
				out.settings[sk] = device.settings[sk]
		else:
			out[k] = device[k]
	return out


## A file arriving from the peer (download on the phone, PUT on the PC). state.json keeps this
## device's own keys; everything else is written as it came.
func apply_incoming(rel: String, incoming: PackedByteArray, current: PackedByteArray) -> PackedByteArray:
	if rel != STATE_PATH:
		return incoming
	var inc = SyncMerge.parse_json(incoming)
	if not inc is Dictionary:
		return incoming
	var cur = SyncMerge.parse_json(current)
	var dev := _device_state(cur) if cur is Dictionary else {}
	return JSON.stringify(_with_device(_shared_state(inc), dev), "\t").to_utf8_buffer()


# ---------------------------------------------------------------- merges

## Files whose base content is kept (in .sync/objects) so a later conflict can be merged.
func is_mergeable(rel: String) -> bool:
	return rel == STATE_PATH or rel == DICTIONARY_PATH or rel.get_file() == "book.json" or rel.ends_with(".md")


## Three-way merge of a file changed on both sides. base is empty when unknown (first sync /
## COMBINE BOTH / a page made on both devices since the last sync). Returns {ok: true, bytes, how}
## for a clean merge, {ok: false} for a conflict copy. ctx: {root (local library), base_known}.
func merge(rel: String, base: PackedByteArray, local: PackedByteArray, remote: PackedByteArray, ctx: Dictionary = {}) -> Dictionary:
	if rel == STATE_PATH:
		return _merge_state(base, local, remote)
	if rel == DICTIONARY_PATH:
		return _merge_lines(base, local, remote)
	if rel.get_file() == "book.json":
		return _merge_book(base, local, remote)
	if rel.ends_with(".md"):
		return _merge_page(base, local, remote)
	return {"ok": false}


func _merge_state(base: PackedByteArray, local: PackedByteArray, remote: PackedByteArray) -> Dictionary:
	var l = SyncMerge.parse_json(local)
	var r = SyncMerge.parse_json(remote)
	if not l is Dictionary or not r is Dictionary:
		return {"ok": false}
	var b = SyncMerge.parse_json(base)
	var bs := _shared_state(b) if b is Dictionary else {}
	var ls := _shared_state(l)
	var rs := _shared_state(r)
	var out := SyncMerge.merge_keys(bs, ls, rs, ["settings"])
	if ls.has("settings") or rs.has("settings"):
		out["settings"] = SyncMerge.merge_keys(bs.get("settings", {}), ls.get("settings", {}), rs.get("settings", {}))
	out = _with_device(out, _device_state(l))
	return {"ok": true, "bytes": JSON.stringify(out, "\t").to_utf8_buffer(), "how": "json"}


## The personal dictionary (one word per line): words added on either side are kept, a word
## removed on one side (and in base) is removed. Sorted like InkWords writes it.
func _merge_lines(base: PackedByteArray, local: PackedByteArray, remote: PackedByteArray) -> Dictionary:
	var b := _line_set(base)
	var l := _line_set(local)
	var r := _line_set(remote)
	var out: Array = []
	for w in l.keys() + r.keys():
		if out.has(w):
			continue
		var in_l := l.has(w)
		var in_r := r.has(w)
		if b.has(w) and not (in_l and in_r):
			continue   # deleted on one side
		out.append(w)
	out.sort()
	var text := "\n".join(out) + ("\n" if not out.is_empty() else "")
	return {"ok": true, "bytes": text.to_utf8_buffer(), "how": "lines"}


static func _line_set(bytes: PackedByteArray) -> Dictionary:
	var out := {}
	for line in bytes.get_string_from_utf8().replace("\r", "").split("\n"):
		var w := line.strip_edges()
		if not w.is_empty():
			out[w] = true
	return out


## book.json: pages = union by id (a page in base but missing on one side = deleted there),
## order from the side whose book.json changed (local if both), two ids for one file keep the
## ordering side's; other fields: the side that changed them, and when both did, the side whose
## book.json was modified last (the book id itself: the PC's, so the host keeps its ids).
func _merge_book(base: PackedByteArray, local: PackedByteArray, remote: PackedByteArray) -> Dictionary:
	var l = SyncMerge.parse_json(local)
	var r = SyncMerge.parse_json(remote)
	if not l is Dictionary or not r is Dictionary:
		return {"ok": false}
	var b = SyncMerge.parse_json(base)
	var bd: Dictionary = b if b is Dictionary else {}
	var order_from := "local" if not SyncMerge.same(l, bd) else "remote"
	var newer := "remote" if str(r.get("modified", "")) > str(l.get("modified", "")) else "local"
	var prefer := func(key): return "remote" if key == "id" else newer
	var out := SyncMerge.merge_keys(bd, l, r, ["pages", "modified"], prefer)
	out["pages"] = SyncMerge.merge_id_list(bd.get("pages", []), l.get("pages", []), r.get("pages", []), "id", order_from, "local", "file")
	if str(out.get("kind", "")) == "journal":
		# a journal lists its days newest first (InkStore.open_journal_day); copies after their day
		var pages: Array = out.pages
		pages.sort_custom(func(x, y): return str(x.get("file", "")) > str(y.get("file", "")) if _day_of(x) != _day_of(y) else _is_copy(y) and not _is_copy(x))
		out["pages"] = pages
	var m := str(l.get("modified", ""))
	if str(r.get("modified", "")) > m:
		m = str(r.get("modified", ""))
	if not m.is_empty():
		out["modified"] = m
	# keep the usual key order (id, title, kind, ...) of the local file
	var ordered := {}
	for k in l.keys():
		if out.has(k):
			ordered[k] = out[k]
	for k in out.keys():
		if not ordered.has(k):
			ordered[k] = out[k]
	return {"ok": true, "bytes": JSON.stringify(ordered, "\t").to_utf8_buffer(), "how": "json"}


static func _day_of(entry) -> String:
	return str(entry.get("file", "")).left(10) if entry is Dictionary else ""


static func _is_copy(entry) -> bool:
	return entry is Dictionary and str(entry.get("file", "")).contains(" (conflict ")


## A page (.md): front matter merged per key ("updated" = the later one), then the text below it
## (the "# Title" line and the writing): taken whole when only one side changed it, else a diff3
## line merge - lyrics, poems and journal days alike. Overlapping edits -> conflict copy.
## With no base (a journal day started on both devices since the last sync, or COMBINE BOTH) an
## entry that only adds lines to the other's text still merges (diff3 takes the longer one).
func _merge_page(base: PackedByteArray, local: PackedByteArray, remote: PackedByteArray) -> Dictionary:
	var bp := split_page(base.get_string_from_utf8())
	var lp := split_page(local.get_string_from_utf8())
	var rp := split_page(remote.get_string_from_utf8())
	var fm := _merge_front(bp.fm, lp.fm, rp.fm)
	var body := ""
	var how := "page"
	var lb: String = lp.body
	var rb: String = rp.body
	var bb: String = bp.body
	if lb == rb or rb == bb:
		body = lb
	elif lb == bb:
		body = rb
	elif bb.strip_edges().is_empty() and (_blank(lb) or _blank(rb)):
		# no base, and one side is an empty page (today's journal day opened on the phone, a new
		# library's Scratch): the written one, not a conflict
		body = rb if _blank(lb) else lb
	else:
		var m := SyncMerge.diff3(bb, lb, rb)
		if not m.clean:
			return {"ok": false}
		body = m.text
		how = "diff3"
	return {"ok": true, "bytes": join_page(fm, lp.has_fm or rp.has_fm, body).to_utf8_buffer(), "how": how}


## A page's text with nothing written under its "# Title" line.
static func _blank(body: String) -> bool:
	var lines := body.split("\n")
	if not lines.is_empty() and lines[0].begins_with("# "):
		lines = lines.slice(1)
	return "\n".join(lines).strip_edges().is_empty()


func _merge_front(b: Array, l: Array, r: Array) -> Array:
	var bd := _pairs_dict(b)
	var ld := _pairs_dict(l)
	var rd := _pairs_dict(r)
	var merged := SyncMerge.merge_keys(bd, ld, rd)
	for k in ["updated", "created"]:
		if ld.has(k) or rd.has(k):
			var lv := str(ld.get(k, ""))
			var rv := str(rd.get(k, ""))
			if k == "updated":   # the later edit
				merged[k] = lv if lv >= rv else rv
			elif not lv.is_empty() and not rv.is_empty():   # the earlier start
				merged[k] = lv if lv <= rv else rv
	var out: Array = []
	for pair in l:
		if merged.has(pair[0]):
			out.append([pair[0], merged[pair[0]]])
	for pair in r:
		if merged.has(pair[0]) and not ld.has(pair[0]):
			out.append([pair[0], merged[pair[0]]])
	return out


static func _pairs_dict(pairs: Array) -> Dictionary:
	var d := {}
	for p in pairs:
		d[p[0]] = p[1]
	return d


## A page file as {has_fm, fm: [[key, value]...] in file order, body: text after the front matter}.
static func split_page(text: String) -> Dictionary:
	var lines := text.split("\n")
	if lines.size() < 2 or lines[0].strip_edges() != "---":
		return {"has_fm": false, "fm": [], "body": text}
	var fm: Array = []
	var i := 1
	while i < lines.size() and lines[i].strip_edges() != "---":
		var kv := lines[i].split(":", true, 1)
		fm.append([kv[0].strip_edges(), kv[1].strip_edges() if kv.size() == 2 else ""])
		i += 1
	if i >= lines.size():
		return {"has_fm": false, "fm": [], "body": text}
	return {"has_fm": true, "fm": fm, "body": "\n".join(lines.slice(i + 1))}


static func join_page(fm: Array, has_fm: bool, body: String) -> String:
	if not has_fm:
		return body
	var s := "---\n"
	for p in fm:
		s += "%s: %s\n" % [p[0], p[1]]
	return s + "---\n" + body


## "Journal/2026-12-20.md" in a journal book (any journal: InkWell can have several).
static func is_journal_day(rel: String, root: String) -> bool:
	var parts := rel.split("/")
	if parts.size() != 2:
		return false
	var f := parts[1]
	if not (f.length() == 13 and f.ends_with(".md") and f[4] == "-" and f[7] == "-" and f.left(4).is_valid_int()):
		return false
	if root.is_empty():
		return true
	var b = JSON.parse_string(InkStore.read_text(root.path_join(parts[0]).path_join("book.json")))
	return b is Dictionary and str(b.get("kind", "")) == "journal"


# ---------------------------------------------------------------- conflict copies

## The peer's version of a page saved next to ours gets its own page id, so both show as pages.
func conflict_copy_bytes(rel: String, bytes: PackedByteArray) -> PackedByteArray:
	if not rel.ends_with(".md"):
		return bytes
	var p := split_page(bytes.get_string_from_utf8())
	if not p.has_fm:
		return bytes
	var fm: Array = p.fm
	var found := false
	for pair in fm:
		if pair[0] == "id":
			pair[1] = InkStore.new_id()
			found = true
	if not found:
		fm.push_front(["id", InkStore.new_id()])
	return join_page(fm, true, p.body).to_utf8_buffer()


## Registers a conflict copy as a page of its book (right after the page it copies).
## Returns the relative paths it changed.
func register_conflict_copy(root: String, copy_rel: String, orig_rel: String) -> Array:
	if not copy_rel.ends_with(".md"):
		return []
	var folder := copy_rel.get_base_dir()
	if folder.is_empty() or folder.contains("/"):
		return []
	var book_path := root.path_join(folder).path_join("book.json")
	var book = JSON.parse_string(InkStore.read_text(book_path))
	if not book is Dictionary:
		return []
	var page := InkStore._parse_page(InkStore.read_text(root.path_join(copy_rel)))
	var id := str(page.get("id", ""))
	if id.is_empty():
		return []
	var pages: Array = book.get("pages", [])
	for e in pages:
		if str(e.get("file", "")) == copy_rel.get_file():
			return []
	var at := pages.size()
	for i in pages.size():
		if str(pages[i].get("file", "")) == orig_rel.get_file():
			at = i + 1
	pages.insert(at, {"id": id, "file": copy_rel.get_file()})
	book["pages"] = pages
	SyncManifest.write_bytes_atomic(book_path, JSON.stringify(book, "\t").to_utf8_buffer())
	return [folder + "/book.json"]


func conflict_notice(n: int) -> String:
	if n <= 0:
		return ""
	if n == 1:
		return "1 page changed on both. Both versions are kept: compare and delete the one you don't want."
	return "%d pages changed on both. Both versions are kept: compare and delete the one you don't want." % n


# ---------------------------------------------------------------- first sync

## True when a library is empty or holds only what a new InkWell makes (Scratch with an empty
## page, books with nothing written): the phone then defaults to USE THE PC'S LIBRARY ON THIS PHONE.
func is_starter_library(root: String) -> bool:
	for b in _books_at(root):
		var d := DirAccess.open(root.path_join(b.folder))
		if d == null:
			continue
		for f in d.get_files():
			if f.ends_with(".md") and not str(InkStore._parse_page(InkStore.read_text(root.path_join(b.folder).path_join(f))).body).strip_edges().is_empty():
				return false
	return true


## The remote files the client fetches before a COMBINE BOTH plan (every book's book.json).
func combine_probe_paths(remote_manifest: Dictionary) -> Array:
	var out: Array = []
	for p in remote_manifest:
		var parts := str(p).split("/")
		if parts.size() == 2 and parts[1] == "book.json":
			out.append(p)
	return out


## COMBINE BOTH: books are matched across the two libraries - the same id, Scratch (id "scraps")
## always, a journal by title (or the only journal on each side) - and this library's book is
## renamed to the PC's folder name (when that name is free here) and takes the PC's id
## (state.json references follow). So the two Scratch pages and the same day's journal entries
## meet at the same paths and are merged (or, when both wrote different things, kept twice with
## a label), instead of showing up as two books or two entries for one day.
## remote_books = {"Folder/book.json": parsed dict}. Returns a list of what changed (for the log).
func prepare_combine(root: String, remote_books: Dictionary) -> Array:
	var notes: Array = []
	var remote: Array = []
	for rel in remote_books:
		if remote_books[rel] is Dictionary:
			remote.append({"folder": str(rel).get_base_dir(), "data": remote_books[rel]})
	var used := {}   # remote folders already matched
	var pairs: Array = []
	var lone: Array = []   # my journals that matched nothing by id or title
	for mine in _books_at(root):
		var theirs := _match(mine, remote, used)
		if not theirs.is_empty():
			used[theirs.folder] = true
			pairs.append([mine, theirs])
		elif str(mine.data.get("kind", "")) == "journal":
			lone.append(mine)
	# Journals that didn't match by title: when each side has exactly one left, they are the same
	# person's journal under two names ("Journal" / "Diary").
	var their_lone: Array = remote.filter(func(x): return not used.has(x.folder) and str(x.data.get("kind", "")) == "journal")
	if lone.size() == 1 and their_lone.size() == 1:
		pairs.append([lone[0], their_lone[0]])
	for pr in pairs:
		var mine: Dictionary = pr[0]
		var theirs: Dictionary = pr[1]
		var folder: String = mine.folder
		if folder != theirs.folder and not DirAccess.dir_exists_absolute(root.path_join(theirs.folder)):
			if DirAccess.rename_absolute(root.path_join(folder), root.path_join(theirs.folder)) == OK:
				notes.append("renamed %s -> %s" % [folder, theirs.folder])
				folder = theirs.folder
		var old_id := str(mine.data.get("id", ""))
		var new_id := str(theirs.data.get("id", ""))
		if old_id != new_id and not new_id.is_empty() and folder == theirs.folder:
			var data: Dictionary = mine.data
			data["id"] = new_id
			SyncManifest.write_bytes_atomic(root.path_join(folder).path_join("book.json"), JSON.stringify(data, "\t").to_utf8_buffer())
			var sp := root.path_join(STATE_PATH)
			if FileAccess.file_exists(sp) and not old_id.is_empty():
				var st := InkStore.read_text(sp)
				if st.contains(old_id):
					SyncManifest.write_bytes_atomic(sp, st.replace(old_id, new_id).to_utf8_buffer())
			notes.append("%s takes id %s" % [folder, new_id])
	return notes


## The PC's book that `mine` stands for in COMBINE BOTH, or {}.
static func _match(mine: Dictionary, remote: Array, used: Dictionary) -> Dictionary:
	var md: Dictionary = mine.data
	var free: Array = remote.filter(func(x): return not used.has(x.folder))
	for x in free:
		if str(x.data.get("id", "")) == str(md.get("id", "")):
			return x   # the same book (Scratch, or one moved by an .inkbook before)
	if str(md.get("kind", "")) != "journal":
		return {}
	var title := str(md.get("title", "")).strip_edges().to_lower()
	var journals: Array = free.filter(func(x): return str(x.data.get("kind", "")) == "journal")
	for x in journals:
		if str(x.data.get("title", "")).strip_edges().to_lower() == title:
			return x
	return {}


## [{folder, data}] for every top-level book folder of a library.
static func _books_at(root: String) -> Array:
	var out: Array = []
	var d := DirAccess.open(root)
	if d == null:
		return out
	for name in d.get_directories():
		if name.begins_with("."):
			continue
		var b = JSON.parse_string(InkStore.read_text(root.path_join(name).path_join("book.json")))
		if b is Dictionary and b.has("id"):
			out.append({"folder": name, "data": b})
	return out
