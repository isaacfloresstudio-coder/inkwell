class_name InkStore
extends RefCounted

## InkWell's library on disk. Plain folders and Markdown so the writing outlives the app:
##   <root>/<Book title>/book.json   {"id","title","kind","colour","note","pages":[{"id","file"}],"created","modified"}
##   <root>/<Book title>/<Page title>.md   front matter (id, status, created, updated) + "# Title" + text
##   <root>/.inkwell/state.json      last book/page, recent pages
##   <root>/.trash/                  deleted books/pages (moved, never erased)
##   <root>/<Book>/.history/<page id>/<yyyy-mm-dd hhmmss>.md   snapshots (last 30 per page)
##   <root>/.backups/                 a book's previous state before an .inkbook import updated it
## Every write goes to "<file>.tmp" first and is then renamed over the old file, so a crash can't
## leave half a lyric. Page/book files are named after their titles; ids keep identity.

const KINDS := ["lyrics", "poems", "journal"]
const STATUSES := ["idea", "draft", "done"]
const SCRAPS_ID := "scraps"         # id kept from when it was called Scraps (on disk in book.json)
const SCRATCH_TITLE := "Scratch"    # the scratch-paper notebook: loose lines, hooks, ideas
const SCRATCH_NOTE := "Scratch paper - loose lines, hooks and ideas"
const HISTORY_KEEP := 30
const PACK_FORMAT := "inkwell.book/1"

var root: String
var books: Array = []        # Array[Dictionary] in shelf order (Scraps first)
var state := {"last_book": "", "last_page": "", "recent": []}


func _init(root_dir: String) -> void:
	root = root_dir.replace("\\", "/").trim_suffix("/")


static func default_root() -> String:
	return OS.get_system_dir(OS.SYSTEM_DIR_DOCUMENTS).path_join("InkWell")


static func new_id() -> String:
	var b := Crypto.new().generate_random_bytes(16)
	b[6] = (b[6] & 0x0f) | 0x40
	b[8] = (b[8] & 0x3f) | 0x80
	var h := b.hex_encode()
	return "%s-%s-%s-%s-%s" % [h.substr(0, 8), h.substr(8, 4), h.substr(12, 4), h.substr(16, 4), h.substr(20, 12)]


static func now_iso() -> String:
	return Time.get_datetime_string_from_system(false, false)


## A title as a Windows-safe file/folder name.
static func safe_name(title: String) -> String:
	var out := ""
	for ch in title.strip_edges():
		out += "-" if '<>:"/\\|?*'.contains(ch) or ch.unicode_at(0) < 32 else ch
	out = out.strip_edges().trim_suffix(".").strip_edges()
	if out.is_empty():
		out = "Untitled"
	if out.to_upper() in ["CON", "PRN", "AUX", "NUL", "COM1", "LPT1"]:
		out += "_"
	return out.left(80)


# ---------------------------------------------------------------- atomic file helpers

static func write_atomic(path: String, text: String) -> bool:
	var tmp := path + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		push_error("InkStore: can't write %s (%s)" % [tmp, error_string(FileAccess.get_open_error())])
		return false
	f.store_string(text)
	f.close()
	if FileAccess.file_exists(path):
		var err := DirAccess.rename_absolute(tmp, path)
		if err != OK:
			# Windows can refuse to rename over an existing file: swap via a .bak instead.
			var bak := path + ".bak"
			DirAccess.remove_absolute(bak)
			if DirAccess.rename_absolute(path, bak) != OK or DirAccess.rename_absolute(tmp, path) != OK:
				push_error("InkStore: can't replace %s" % path)
				return false
			DirAccess.remove_absolute(bak)
		return true
	return DirAccess.rename_absolute(tmp, path) == OK


static func read_text(path: String) -> String:
	var f := FileAccess.open(path, FileAccess.READ)
	return f.get_as_text() if f != null else ""


# ---------------------------------------------------------------- loading

func load_all() -> void:
	DirAccess.make_dir_recursive_absolute(root.path_join(".inkwell"))
	books.clear()
	var dir := DirAccess.open(root)
	if dir != null:
		for name in dir.get_directories():
			if name.begins_with("."):
				continue
			var book := _read_book(root.path_join(name))
			if not book.is_empty():
				books.append(book)
	var state_text := read_text(root.path_join(".inkwell/state.json"))
	var s = JSON.parse_string(state_text) if not state_text.is_empty() else null
	if s is Dictionary:
		state.merge(s, true)
	if find_book(SCRAPS_ID).is_empty():
		_create_scraps()
	else:
		_migrate_scratch()
	_sort_books()


func _read_book(folder: String) -> Dictionary:
	var text := read_text(folder.path_join("book.json"))
	var data = JSON.parse_string(text) if not text.is_empty() else null
	if not data is Dictionary or not data.has("id"):
		return {}
	data["folder"] = folder
	data["pages"] = data.get("pages", [])
	# Pages the user dropped into the folder by hand (or whose entry was lost) join the end.
	var known := {}
	var ids := {}
	for p in data.pages:
		known[str(p.file)] = true
		ids[str(p.id)] = true
	var dir := DirAccess.open(folder)
	var changed := false
	if dir != null:
		for f in dir.get_files():
			if f.ends_with(".md") and not known.has(f):
				var page := _parse_page(read_text(folder.path_join(f)))
				# (an id already listed - a page renamed on one device and edited on the other comes
				# back from a sync as a second file - gets its own, or both would open the same page)
				var pid := str(page.get("id", ""))
				if pid.is_empty() or ids.has(pid):
					pid = new_id()
				ids[pid] = true
				data.pages.append({"id": pid, "file": f})
				changed = true
	# ... and entries whose file is gone are dropped.
	var kept: Array = []
	for p in data.pages:
		if FileAccess.file_exists(folder.path_join(str(p.file))):
			kept.append(p)
		else:
			changed = true
	data.pages = kept
	if changed:
		save_book(data)
	return data


func _sort_books() -> void:
	var order: Array = state.get("shelf_order", [])
	books.sort_custom(func(a, b):
		if a.id == SCRAPS_ID or b.id == SCRAPS_ID:
			return a.id == SCRAPS_ID
		var ia := order.find(a.id)
		var ib := order.find(b.id)
		if ia != ib and ia >= 0 and ib >= 0:
			return ia < ib
		if (ia >= 0) != (ib >= 0):
			return ia >= 0
		return str(a.created) < str(b.created))


func save_state() -> void:
	state["shelf_order"] = books.map(func(b): return b.id)
	write_atomic(root.path_join(".inkwell/state.json"), JSON.stringify(state, "\t"))


func save_book(book: Dictionary) -> bool:
	var data := book.duplicate(true)
	data.erase("folder")
	return write_atomic(str(book.folder).path_join("book.json"), JSON.stringify(data, "\t"))


# ---------------------------------------------------------------- books

func find_book(id: String) -> Dictionary:
	for b in books:
		if b.id == id:
			return b
	return {}


func _unique_folder(title: String, except: String = "") -> String:
	var base := safe_name(title)
	var path := root.path_join(base)
	var n := 2
	while DirAccess.dir_exists_absolute(path) and path != except:
		path = root.path_join("%s (%d)" % [base, n])
		n += 1
	return path


func create_book(title: String, kind: String = "lyrics", colour: int = 0, note: String = "") -> Dictionary:
	var folder := _unique_folder(title)
	DirAccess.make_dir_recursive_absolute(folder)
	var book := {"id": new_id(), "title": title.strip_edges() if not title.strip_edges().is_empty() else "Untitled",
		"kind": kind if kind in KINDS else "lyrics", "colour": colour, "note": note, "pages": [],
		"created": now_iso(), "modified": now_iso(), "folder": folder}
	save_book(book)
	books.append(book)
	save_state()
	return book


func _create_scraps() -> void:
	var folder := _unique_folder(SCRATCH_TITLE)
	DirAccess.make_dir_recursive_absolute(folder)
	var book := {"id": SCRAPS_ID, "title": SCRATCH_TITLE, "kind": "lyrics", "colour": -1,
		"note": SCRATCH_NOTE, "pages": [], "created": now_iso(), "modified": now_iso(), "folder": folder}
	save_book(book)
	books.append(book)
	create_page(book, SCRATCH_TITLE)


## Libraries from before the rename: the "Scraps" book (folder, title, its "Scraps" page) becomes
## "Scratch". Only if the user never renamed it themselves. Page ids/history are untouched.
func _migrate_scratch() -> void:
	var book := find_book(SCRAPS_ID)
	if str(book.title) != "Scraps":
		return
	var note := str(book.get("note", ""))
	update_book(book, SCRATCH_TITLE, str(book.kind), int(book.colour), SCRATCH_NOTE if note == "Loose lines, hooks and ideas" else note)
	for entry in book.pages:
		var path := page_path(book, entry)
		var page := _parse_page(read_text(path))
		if str(page.get("title", "")) != "Scraps" and not (str(page.get("title", "")).is_empty() and str(entry.file) == "Scraps.md"):
			continue
		page.title = SCRATCH_TITLE
		var file := _unique_page_file(book, SCRATCH_TITLE, str(entry.file))
		if file != str(entry.file) and DirAccess.rename_absolute(path, str(book.folder).path_join(file)) == OK:
			entry.file = file
		write_atomic(page_path(book, entry), _format_page(page))
	save_book(book)


func update_book(book: Dictionary, title: String, kind: String, colour: int, note: String) -> void:
	book.kind = kind
	book.colour = colour
	book.note = note
	title = title.strip_edges()
	if not title.is_empty() and title != book.title:
		var target := _unique_folder(title, str(book.folder))
		if target != book.folder and DirAccess.rename_absolute(book.folder, target) == OK:
			book.folder = target
		book.title = title
	book.modified = now_iso()
	save_book(book)


func trash_book(book: Dictionary) -> bool:
	if book.id == SCRAPS_ID:
		return false
	var trash := root.path_join(".trash")
	DirAccess.make_dir_recursive_absolute(trash)
	var target := trash.path_join("%s %s" % [str(book.folder).get_file(), Time.get_datetime_string_from_system().replace(":", "")])
	if DirAccess.rename_absolute(book.folder, target) != OK:
		return false
	books.erase(book)
	state.recent = (state.recent as Array).filter(func(r): return r.book != book.id)
	save_state()
	return true


func move_book(book: Dictionary, to_index: int) -> void:
	books.erase(book)
	books.insert(clampi(to_index, 1, books.size()), book)
	save_state()


# ---------------------------------------------------------------- pages

## Parses a page file: front matter + "# Title" + body.
static func _parse_page(text: String) -> Dictionary:
	var page := {"id": "", "status": "draft", "created": "", "updated": "", "title": "", "body": ""}
	var lines := text.replace("\r\n", "\n").split("\n")
	var i := 0
	if lines.size() > 0 and lines[0].strip_edges() == "---":
		i = 1
		while i < lines.size() and lines[i].strip_edges() != "---":
			var kv := lines[i].split(":", true, 1)
			if kv.size() == 2:
				page[kv[0].strip_edges()] = kv[1].strip_edges()
			i += 1
		i += 1
	if i < lines.size() and lines[i].begins_with("# "):
		page.title = lines[i].substr(2).strip_edges()
		i += 1
	page.body = "\n".join(lines.slice(i))
	return page


static func _format_page(page: Dictionary) -> String:
	var fm := "---\nid: %s\nstatus: %s\ncreated: %s\nupdated: %s\n" % [page.id, page.status, page.created, page.updated]
	for k in page:
		if not k in ["id", "status", "created", "updated", "title", "body", "file", "book", "mtime"]:
			fm += "%s: %s\n" % [k, page[k]]
	return fm + "---\n# %s\n%s" % [page.title, page.body]


func page_path(book: Dictionary, entry: Dictionary) -> String:
	return str(book.folder).path_join(str(entry.file))


func _unique_page_file(book: Dictionary, title: String, except: String = "") -> String:
	var base := safe_name(title)
	var file := base + ".md"
	var n := 2
	while FileAccess.file_exists(str(book.folder).path_join(file)) and file != except:
		file = "%s (%d).md" % [base, n]
		n += 1
	return file


func create_page(book: Dictionary, title: String = "", at: int = -1) -> Dictionary:
	if title.strip_edges().is_empty():
		title = "Untitled"
	var entry := {"id": new_id(), "file": _unique_page_file(book, title)}
	var page := {"id": entry.id, "status": "idea", "created": now_iso(), "updated": now_iso(), "title": title.strip_edges(), "body": ""}
	write_atomic(page_path(book, entry), _format_page(page))
	if at < 0 or at > book.pages.size():
		book.pages.append(entry)
	else:
		book.pages.insert(at, entry)
	book.modified = now_iso()
	save_book(book)
	return load_page(book, entry.id)


func page_entry(book: Dictionary, page_id: String) -> Dictionary:
	for p in book.pages:
		if p.id == page_id:
			return p
	return {}


func load_page(book: Dictionary, page_id: String) -> Dictionary:
	var entry := page_entry(book, page_id)
	if entry.is_empty():
		return {}
	var path := page_path(book, entry)
	var page := _parse_page(read_text(path))
	page.id = entry.id
	if str(page.title).is_empty():
		page.title = str(entry.file).get_basename()
	page["file"] = entry.file
	page["book"] = book.id
	page["mtime"] = FileAccess.get_modified_time(path)
	return page


## Saves text/status; renames the file if the title changed. Returns false on a write error.
func save_page(book: Dictionary, page: Dictionary) -> bool:
	var entry := page_entry(book, page.id)
	if entry.is_empty():
		return false
	var title := str(page.title).strip_edges()
	page.title = title if not title.is_empty() else "Untitled"
	if safe_name(page.title) + ".md" != entry.file and not str(entry.file).begins_with(safe_name(page.title) + " ("):
		var new_file := _unique_page_file(book, page.title, str(entry.file))
		if DirAccess.rename_absolute(page_path(book, entry), str(book.folder).path_join(new_file)) == OK:
			entry.file = new_file
			page.file = new_file
			save_book(book)
	page.updated = now_iso()
	var ok := write_atomic(page_path(book, entry), _format_page(page))
	page.mtime = FileAccess.get_modified_time(page_path(book, entry))
	book.modified = page.updated
	touch_recent(book.id, page.id)
	return ok


func trash_page(book: Dictionary, page_id: String) -> bool:
	var entry := page_entry(book, page_id)
	if entry.is_empty():
		return false
	var trash := root.path_join(".trash").path_join(safe_name(book.title))
	DirAccess.make_dir_recursive_absolute(trash)
	var target := trash.path_join("%s %s.md" % [str(entry.file).get_basename(), Time.get_datetime_string_from_system().replace(":", "")])
	if DirAccess.rename_absolute(page_path(book, entry), target) != OK:
		return false
	book.pages.erase(entry)
	save_book(book)
	state.recent = (state.recent as Array).filter(func(r): return r.page != page_id)
	save_state()
	return true


func move_page(book: Dictionary, page_id: String, to_index: int) -> void:
	var entry := page_entry(book, page_id)
	if entry.is_empty():
		return
	book.pages.erase(entry)
	book.pages.insert(clampi(to_index, 0, book.pages.size()), entry)
	save_book(book)


## Moves a page into another book (file moves folders, keeps its id).
func move_page_to_book(from: Dictionary, page_id: String, to: Dictionary) -> bool:
	var entry := page_entry(from, page_id)
	if entry.is_empty() or from == to:
		return false
	var file := _unique_page_file(to, str(entry.file).get_basename())
	if DirAccess.rename_absolute(page_path(from, entry), str(to.folder).path_join(file)) != OK:
		return false
	var hist := history_dir(from, page_id)
	if DirAccess.dir_exists_absolute(hist):
		DirAccess.make_dir_recursive_absolute(str(to.folder).path_join(".history"))
		DirAccess.rename_absolute(hist, history_dir(to, page_id))
	from.pages.erase(entry)
	to.pages.append({"id": entry.id, "file": file})
	save_book(from)
	save_book(to)
	for r in state.recent:
		if r.page == page_id:
			r.book = to.id
	save_state()
	return true


func touch_recent(book_id: String, page_id: String) -> void:
	var recent: Array = (state.recent as Array).filter(func(r): return r.page != page_id)
	recent.push_front({"book": book_id, "page": page_id})
	state.recent = recent.slice(0, 8)
	state.last_book = book_id
	state.last_page = page_id
	save_state()


static var _conflict_re: RegEx


## A sync conflict copy's file name ("Night Drive (conflict PC 2026-12-22).md", "... 2026-12-22) 2.md"):
## {original: "Night Drive.md", peer: "PC", date: "2026-12-22"}; {} for any other file.
static func conflict_of(file: String) -> Dictionary:
	if _conflict_re == null:
		_conflict_re = RegEx.create_from_string("^(.*) \\(conflict (.+) (\\d{4}-\\d{2}-\\d{2})\\)(?: \\d+)?(\\.[A-Za-z0-9]+)$")
	var m := _conflict_re.search(file)
	if m == null:
		return {}
	return {"original": m.get_string(1) + m.get_string(4), "peer": m.get_string(2), "date": m.get_string(3)}


## Summary for lists: title, first line, word count, status, updated; "conflict" = the peer's name
## when the page is a sync conflict copy ("" otherwise).
func page_summary(book: Dictionary, entry: Dictionary) -> Dictionary:
	var page := _parse_page(read_text(page_path(book, entry)))
	var first := ""
	for line in str(page.body).split("\n"):
		var l := line.strip_edges()
		if not l.is_empty() and not l.begins_with("["):
			first = l
			break
	return {"id": entry.id, "title": page.title if not str(page.title).is_empty() else str(entry.file).get_basename(),
		"first": first, "words": word_count(page.body), "status": page.status, "updated": page.updated,
		"conflict": str(conflict_of(str(entry.file)).get("peer", ""))}


static func word_count(text: String) -> int:
	var n := 0
	for line in text.split("\n"):
		if line.strip_edges().begins_with("["):
			continue
		n += line.split(" ", false).size()
	return n


## Every page on the shelf for Ctrl+K, recently opened first: [{book, page, title, book_title}].
func all_pages() -> Array:
	var out: Array = []
	var seen := {}
	for r in state.get("recent", []):
		var b := find_book(str(r.book))
		var e := page_entry(b, str(r.page)) if not b.is_empty() else {}
		if not e.is_empty():
			out.append({"book": b.id, "page": e.id, "title": str(e.file).get_basename(), "book_title": b.title})
			seen[e.id] = true
	for b in books:
		for e in b.pages:
			if not seen.has(e.id):
				out.append({"book": b.id, "page": e.id, "title": str(e.file).get_basename(), "book_title": b.title})
	return out


## Where the caret was on a page (restored when it reopens).
func caret_of(page_id: String) -> Vector2i:
	var c: Array = state.get("carets", {}).get(page_id, [])
	return Vector2i(int(c[0]), int(c[1])) if c.size() == 2 else Vector2i(-1, -1)


func remember_caret(page_id: String, line: int, column: int) -> void:
	if not state.has("carets"):
		state["carets"] = {}
	state.carets[page_id] = [line, column]
	if state.carets.size() > 200:
		state.carets.erase(state.carets.keys()[0])


# ---------------------------------------------------------------- history

func history_dir(book: Dictionary, page_id: String) -> String:
	return str(book.folder).path_join(".history").path_join(page_id)


## Snapshot the page file as it is on disk now (skipped if identical to the newest snapshot).
## Returns the snapshot path, or "" if nothing was written.
func snapshot(book: Dictionary, page_id: String) -> String:
	return _snapshot_at(book, page_id, Time.get_unix_time_from_system())


func _snapshot_at(book: Dictionary, page_id: String, now: float) -> String:
	var entry := page_entry(book, page_id)
	if entry.is_empty():
		return ""
	var text := read_text(page_path(book, entry))
	var list := history(book, page_id)
	if not list.is_empty() and _parse_page(read_text(list[0].path)).body == _parse_page(text).body \
			and _parse_page(read_text(list[0].path)).title == _parse_page(text).title:
		return ""
	var dir := history_dir(book, page_id)
	DirAccess.make_dir_recursive_absolute(dir)
	# A burst at millisecond 999 can outlive the retention window.
	# Advance from the newest suffix even when earlier names have been pruned.
	var stamp := Time.get_datetime_string_from_unix_time(int(now)).replace("T", " ").replace(":", "")
	var stem := "%s-%03d" % [stamp, int(fmod(now, 1.0) * 1000.0)]
	var path := dir.path_join(stem + ".md")
	if not list.is_empty():
		var latest := str(list[0].path).get_file().get_basename()
		if latest.begins_with(stamp + "-") and latest >= stem:
			var parts := latest.split("_")
			var sequence := parts[1].to_int() if parts.size() > 1 else 0
			path = dir.path_join("%s_%09d.md" % [parts[0], sequence + 1])
	write_atomic(path, text)
	for old in history(book, page_id).slice(HISTORY_KEEP):
		DirAccess.remove_absolute(old.path)
	return path


## Newest first: [{path, when ("2026-12-05T14:32:10"), title, body}]
func history(book: Dictionary, page_id: String) -> Array:
	var dir := history_dir(book, page_id)
	var out: Array = []
	if not DirAccess.dir_exists_absolute(dir):
		return out
	var files := Array(DirAccess.get_files_at(dir)).filter(func(f): return f.ends_with(".md"))
	files.sort()
	files.reverse()
	for f in files:
		var t: String = f.get_basename().substr(11, 6)   # "2026-12-05 143210-457.md"
		out.append({"path": dir.path_join(f), "when": "%sT%s:%s:%s" % [f.left(10), t.left(2), t.substr(2, 2), t.substr(4, 2)]})
	return out


## Restores a snapshot over the page (snapshotting the current text first, so nothing is lost).
func restore(book: Dictionary, page_id: String, snapshot_path: String) -> Dictionary:
	snapshot(book, page_id)
	var old := _parse_page(read_text(snapshot_path))
	var page := load_page(book, page_id)
	page.body = old.body
	page.title = old.title if not str(old.title).is_empty() else page.title
	save_page(book, page)
	return load_page(book, page_id)


## Line diff for the history view: [[op, text]] with op " " same, "-" only in a, "+" only in b.
static func diff_lines(a: String, b: String) -> Array:
	var x := a.split("\n")
	var y := b.split("\n")
	var n := x.size()
	var m := y.size()
	if n * m > 400000:   # very long pages: show b plainly rather than hang
		return Array(y).map(func(l): return [" ", l])
	var lcs: Array = []
	for i in n + 1:
		var row := PackedInt32Array()
		row.resize(m + 1)
		lcs.append(row)
	for i in range(n - 1, -1, -1):
		for j in range(m - 1, -1, -1):
			lcs[i][j] = lcs[i + 1][j + 1] + 1 if x[i] == y[j] else maxi(lcs[i + 1][j], lcs[i][j + 1])
	var out: Array = []
	var i := 0
	var j := 0
	while i < n and j < m:
		if x[i] == y[j]:
			out.append([" ", x[i]]); i += 1; j += 1
		elif lcs[i + 1][j] >= lcs[i][j + 1]:
			out.append(["-", x[i]]); i += 1
		else:
			out.append(["+", y[j]]); j += 1
	while i < n:
		out.append(["-", x[i]]); i += 1
	while j < m:
		out.append(["+", y[j]]); j += 1
	return out


# ---------------------------------------------------------------- search

## Case-insensitive search through every page: [{book, page, title, book_title, line, column, text}]
func search(query: String, limit: int = 40) -> Array:
	var q := query.strip_edges().to_lower()
	var out: Array = []
	if q.length() < 2:
		return out
	for b in books:
		for e in b.pages:
			var page := _parse_page(read_text(page_path(b, e)))
			var title := str(page.title) if not str(page.title).is_empty() else str(e.file).get_basename()
			var lines := str(page.body).split("\n")
			var hit_title := title.to_lower().contains(q)
			var found := false
			for li in lines.size():
				var col := lines[li].to_lower().find(q)
				if col >= 0:
					out.append({"book": b.id, "page": e.id, "title": title, "book_title": b.title, "line": li, "column": col, "text": lines[li].strip_edges()})
					found = true
					if out.size() >= limit:
						return out
			if hit_title and not found:
				out.append({"book": b.id, "page": e.id, "title": title, "book_title": b.title, "line": 0, "column": 0, "text": ""})
	return out


# ---------------------------------------------------------------- journal

## Journal books: one page per day, file "<yyyy-mm-dd>.md", with a "date" field.
func journal_entry(book: Dictionary, date: String) -> Dictionary:
	for e in book.pages:
		if str(e.file) == date + ".md":
			return e
	return {}


func open_journal_day(book: Dictionary, date: String) -> Dictionary:
	var e := journal_entry(book, date)
	if not e.is_empty():
		return load_page(book, e.id)
	var page := create_page(book, date)
	page["date"] = date
	page.status = "draft"
	save_page(book, page)
	# Keep journal pages in date order (newest first).
	book.pages.sort_custom(func(a, b): return str(a.file) > str(b.file))
	save_book(book)
	return load_page(book, page.id)


## Removes a journal day page that was opened but never written in (no file clutter).
func discard_if_empty(book: Dictionary, page_id: String) -> void:
	var entry := page_entry(book, page_id)
	if entry.is_empty() or str(book.kind) != "journal":
		return
	if _parse_page(read_text(page_path(book, entry))).body.strip_edges().is_empty():
		DirAccess.remove_absolute(page_path(book, entry))
		book.pages.erase(entry)
		save_book(book)
		state.recent = (state.recent as Array).filter(func(r): return r.page != page_id)
		save_state()


## Dates (yyyy-mm-dd) that have a non-empty journal entry.
func journal_days(book: Dictionary) -> Dictionary:
	var out := {}
	for e in book.pages:
		var f := str(e.file)
		if f.length() == 13 and f[4] == "-" and not _parse_page(read_text(page_path(book, e))).body.strip_edges().is_empty():
			out[f.left(10)] = true
	return out


# ---------------------------------------------------------------- .inkbook packs

## Zip of book.json + every page (+ history). One file to back up or move to another PC.
func export_book(book: Dictionary, path: String) -> bool:
	var zip := ZIPPacker.new()
	if zip.open(path) != OK:
		return false
	var meta := {"format": PACK_FORMAT, "exported": now_iso()}
	zip.start_file("inkbook.json")
	zip.write_file(JSON.stringify(meta, "\t").to_utf8_buffer())
	zip.close_file()
	var data := book.duplicate(true)
	data.erase("folder")
	zip.start_file("book.json")
	zip.write_file(JSON.stringify(data, "\t").to_utf8_buffer())
	zip.close_file()
	for e in book.pages:
		zip.start_file("pages/" + str(e.file))
		zip.write_file(FileAccess.get_file_as_bytes(page_path(book, e)))
		zip.close_file()
		for h in history(book, e.id):
			zip.start_file("history/%s/%s" % [e.id, str(h.path).get_file()])
			zip.write_file(FileAccess.get_file_as_bytes(h.path))
			zip.close_file()
	zip.close()
	return true


## Imports a pack. A book already on the shelf (same id) is UPDATED: it is backed up to
## <root>/.backups first, each page in the pack replaces the same page only if the pack's copy is
## newer, pages only on this PC are kept. Returns {ok, book_id, added, updated, kept, message}.
func import_book(path: String) -> Dictionary:
	var zip := ZIPReader.new()
	if zip.open(path) != OK:
		return {"ok": false, "message": "Can't open " + path.get_file()}
	var files := zip.get_files()
	if not files.has("book.json"):
		return {"ok": false, "message": path.get_file() + " isn't an InkWell book"}
	var data = JSON.parse_string(zip.read_file("book.json").get_string_from_utf8())
	if not data is Dictionary or not data.has("id"):
		return {"ok": false, "message": "book.json is damaged"}
	var result := {"ok": true, "book_id": data.id, "added": 0, "updated": 0, "kept": 0}
	var incoming_pages: Array = data.get("pages", []).duplicate(true)
	var book := find_book(str(data.id))
	if book.is_empty():
		var folder := _unique_folder(str(data.title))
		DirAccess.make_dir_recursive_absolute(folder)
		data["folder"] = folder
		data["pages"] = []
		book = data
		books.append(book)
	else:
		var backups := root.path_join(".backups")
		DirAccess.make_dir_recursive_absolute(backups)
		_copy_dir(str(book.folder), backups.path_join("%s %s" % [str(book.folder).get_file(), Time.get_datetime_string_from_system().replace(":", "")]))
		for k in ["title", "kind", "colour", "note"]:
			if data.has(k) and str(data.get("modified", "")) > str(book.get("modified", "")):
				book[k] = data[k]
	for e in incoming_pages:
		var text := zip.read_file("pages/" + str(e.file)).get_string_from_utf8()
		if text.is_empty() and not files.has("pages/" + str(e.file)):
			continue
		var incoming := _parse_page(text)
		var mine := page_entry(book, str(e.id))
		if mine.is_empty():
			var file := _unique_page_file(book, str(e.file).get_basename())
			write_atomic(str(book.folder).path_join(file), text)
			book.pages.append({"id": e.id, "file": file})
			result.added += 1
		elif str(incoming.updated) > str(_parse_page(read_text(page_path(book, mine))).updated):
			snapshot(book, str(e.id))
			write_atomic(page_path(book, mine), text)
			result.updated += 1
		else:
			result.kept += 1
		for f in files:
			if f.begins_with("history/%s/" % e.id):
				var dir := history_dir(book, str(e.id))
				DirAccess.make_dir_recursive_absolute(dir)
				if not FileAccess.file_exists(dir.path_join(f.get_file())):
					var hf := FileAccess.open(dir.path_join(f.get_file()), FileAccess.WRITE)
					if hf != null:
						hf.store_buffer(zip.read_file(f))
						hf.close()
	zip.close()
	book.modified = now_iso()
	save_book(book)
	save_state()
	result.message = "%s: %d new, %d updated, %d unchanged" % [book.title, result.added, result.updated, result.kept]
	return result


static func _copy_dir(from: String, to: String) -> void:
	DirAccess.make_dir_recursive_absolute(to)
	for f in DirAccess.get_files_at(from):
		DirAccess.copy_absolute(from.path_join(f), to.path_join(f))
	for d in DirAccess.get_directories_at(from):
		_copy_dir(from.path_join(d), to.path_join(d))
