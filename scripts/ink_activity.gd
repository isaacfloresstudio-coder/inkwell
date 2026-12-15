class_name InkActivity
extends RefCounted

## Writing activity for PocketLog - numbers only, never the words.
##   <root>/.inkwell/activity.json
##     {"device_id", "records": {"<date>|<kind>": {"id", "updated_at"}},
##      "days": {"<date>": {"minutes": {kind: m}, "pages": {page_id: {"kind", "book", "start": [line hashes], "words"}}}}}
## words = words in today's lines that weren't on the page when you first touched it today
## (unique lines, [tags] ignored): pasting a verse twice counts once, deleting lines lowers it.
## minutes = time spent typing (gaps over 60 s between keystrokes don't count).
##
## The pack ("pocketlog.activity" v1, see pocketlog_core/activity_pack.gd) has one record per day
## and book kind: kind "writing_session", discipline lyrics/poems/journal,
## payload {date, minutes, words_added, pages, books}. PocketLog decides the XP.

const FORMAT := "pocketlog.activity"
const VERSION := 1
const KIND := "writing_session"
const IDLE_GAP := 60.0

var path: String
var data := {"device_id": "", "records": {}, "days": {}}


func _init(root: String) -> void:
	path = root.path_join(".inkwell/activity.json")
	var text := InkStore.read_text(path)
	var d = JSON.parse_string(text) if not text.is_empty() else null
	if d is Dictionary:
		data.merge(d, true)
	if str(data.device_id).is_empty():
		data.device_id = InkStore.new_id()


func save() -> void:
	InkStore.write_atomic(path, JSON.stringify(data))


static func _line_set(text: String) -> Dictionary:
	var out := {}
	for l in text.split("\n"):
		var t := l.strip_edges()
		if not t.is_empty() and not t.begins_with("["):
			out[t.to_lower()] = true
	return out


static func _hashes(text: String) -> Array:
	return _line_set(text).keys().map(func(l): return l.hash())


## Called after each save. before = the page text when it was opened/last saved.
func record(date: String, kind: String, book_id: String, page_id: String, before: String, after: String, typing_seconds: float) -> void:
	var days: Dictionary = data.days
	if not days.has(date):
		days[date] = {"minutes": {}, "pages": {}}
	var day: Dictionary = days[date]
	var pages: Dictionary = day.pages
	if not pages.has(page_id):
		pages[page_id] = {"kind": kind, "book": book_id, "start": _hashes(before), "words": 0}
	var p: Dictionary = pages[page_id]
	var start := {}
	for h in p.start:
		start[int(h)] = true
	var words := 0
	for line in _line_set(after):
		if not start.has(line.hash()):
			words += line.split(" ", false).size()
	p.words = words
	if typing_seconds > 0.0:
		day.minutes[kind] = float(day.minutes.get(kind, 0.0)) + typing_seconds / 60.0
	_touch(date, kind)
	save()


func _touch(date: String, kind: String) -> void:
	var key := "%s|%s" % [date, kind]
	if not data.records.has(key):
		data.records[key] = {"id": InkStore.new_id(), "updated_at": 0.0}
	data.records[key].updated_at = Time.get_unix_time_from_system()


## {date: {kind: {minutes, words_added, pages, books}}}
func totals() -> Dictionary:
	var out := {}
	for date in data.days:
		var day: Dictionary = data.days[date]
		var per := {}
		for pid in day.pages:
			var p: Dictionary = day.pages[pid]
			var k := str(p.kind)
			if not per.has(k):
				per[k] = {"minutes": 0.0, "words_added": 0, "pages": 0, "books": {}}
			per[k].words_added += int(p.words)
			per[k].pages += 1
			per[k].books[p.book] = true
		for k in day.minutes:
			if not per.has(k):
				per[k] = {"minutes": 0.0, "words_added": 0, "pages": 0, "books": {}}
			per[k].minutes = snappedf(float(day.minutes[k]), 0.01)
		for k in per:
			per[k].books = per[k].books.size()
		out[date] = per
	return out


func pack(app_version: String) -> Dictionary:
	var records: Array = []
	var t := totals()
	var dates := t.keys()
	dates.sort()
	for date in dates:
		for kind in t[date]:
			var v: Dictionary = t[date][kind]
			if float(v.minutes) <= 0.0 and int(v.words_added) <= 0:
				continue
			var key := "%s|%s" % [date, kind]
			if not data.records.has(key):
				_touch(date, kind)
			records.append({"id": data.records[key].id, "kind": KIND, "discipline": kind, "date": date,
				"updated_at": float(data.records[key].updated_at), "deleted": false,
				"payload": {"date": date, "minutes": v.minutes, "words_added": v.words_added, "pages": v.pages, "books": v.books, "app": "inkwell"}})
	return {"format": FORMAT, "version": VERSION, "app": "inkwell", "app_version": app_version, "device_id": data.device_id,
		"profile_id": "", "exported_at": Time.get_datetime_string_from_system(true) + "Z", "records": records}


static func default_inbox() -> String:
	return OS.get_system_dir(OS.SYSTEM_DIR_DOCUMENTS).path_join("PocketLog Inbox")


## Writes <inbox>/InkWell.plpack (the whole history; PocketLog's import is idempotent).
func write_pack(inbox: String, app_version: String) -> String:
	DirAccess.make_dir_recursive_absolute(inbox)
	var out := inbox.path_join("InkWell.plpack")
	return out if InkStore.write_atomic(out, JSON.stringify(pack(app_version), "\t")) else ""
