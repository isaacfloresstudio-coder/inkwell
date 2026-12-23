extends SceneTree

## Sync core (no network): every row of the three-way table and the first-sync modes from the
## shared vectors (tests/sync/vectors.json, the same file as TrainLog's), diff3 and JSON merge
## vectors, the manifest (InkWell's excludes, hash cache), and InkWell's adapter: state.json
## device-only keys, book.json merge, a lyric page edited on both sides merging line by line,
## overlapping edits -> conflict copy registered as a page, journal days started on both devices
## (no duplicate day), the personal dictionary, starter-library detection, COMBINE BOTH matching
## (Scratch, journals by title / the only journal, same ids), pairing crypto.

var failed := false
var checks := 0


func check(cond: bool, what: String) -> void:
	checks += 1
	if not cond:
		failed = true
		push_error("FAIL: " + what)
		print("FAIL: ", what)


func _initialize() -> void:
	var tmp := OS.get_environment("LOCALAPPDATA").replace("\\", "/").path_join("Temp/inkwell-sync-tests/core-%d" % Time.get_ticks_usec())
	DirAccess.make_dir_recursive_absolute(tmp)
	var vectors = JSON.parse_string(FileAccess.get_file_as_string("res://tests/sync/vectors.json"))
	check(vectors is Dictionary, "vectors.json parses")
	_plan_vectors(vectors.plan)
	_diff3_vectors(vectors.diff3)
	_json_vectors(vectors.json_merge)
	_manifest(tmp.path_join("manifest"))
	_adapter_state()
	_adapter_book()
	_adapter_pages()
	_adapter_journal(tmp.path_join("journal"))
	_adapter_dictionary()
	_adapter_conflict_copy(tmp.path_join("copy"))
	_adapter_first_sync(tmp.path_join("first"))
	_store_duplicate_ids(tmp.path_join("dupe"))
	_pairing_crypto(tmp.path_join("pairing"))
	_rm_rf(tmp)
	print("sync core: %d checks, %s" % [checks, "FAILED" if failed else "all passed"])
	quit(1 if failed else 0)


func _plan_vectors(cases: Array) -> void:
	for c in cases:
		var r := SyncPlan.plan(c.base, c.local, c.remote, str(c.mode))
		var got: Array = r.actions.map(func(a): return [a.op, a.path])
		check(SyncMerge.same(got, c.actions), "plan %s: %s" % [c.name, got])
		check(SyncMerge.same(r.base, c.base_after), "plan %s: base after %s" % [c.name, r.base])
	check(cases.size() >= 20, "all plan vectors ran (%d)" % cases.size())
	var r2 := SyncPlan.plan({"a": "1"}, {"a": {"sha256": "2", "size": 1, "mtime": 0}}, {"a": {"sha256": "1", "size": 1, "mtime": 0}})
	check(r2.actions.size() == 1 and r2.actions[0].op == "upload", "manifest-shaped inputs")


func _diff3_vectors(cases: Array) -> void:
	for c in cases:
		var m := SyncMerge.diff3(c.base, c.local, c.remote)
		check(m.clean == c.clean, "diff3 %s: clean=%s" % [c.name, m.clean])
		if c.clean and m.clean:
			check(m.text == c.result, "diff3 %s: text %s" % [c.name, JSON.stringify(m.text)])


func _json_vectors(cases: Array) -> void:
	for c in cases:
		var got
		if c.fn == "merge_keys":
			got = SyncMerge.merge_keys(c.base, c.local, c.remote)
		else:
			got = SyncMerge.merge_id_list(c.base, c.local, c.remote, "id", str(c.get("order_from", "local")), "local", str(c.get("dedupe_key", "")))
		check(SyncMerge.same(got, c.result), "json %s: %s" % [c.name, JSON.stringify(got)])


func _write(path: String, text: String) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(text)
	f.close()


func _manifest(root: String) -> void:
	var ad := SyncAdapterInkWell.new()
	_write(root.path_join("Songs/book.json"), "{}")
	_write(root.path_join("Songs/Night Drive.md"), "lyric")
	_write(root.path_join("Songs/.history/abc/2026-12-20 101010-000.md"), "old")
	_write(root.path_join(".backups/Songs 2026-12-01T101010/book.json"), "{}")
	_write(root.path_join(".trash/Songs/Old.md"), "gone")
	_write(root.path_join(".pocketlog-inbox/InkWell.plpack"), "{}")
	_write(root.path_join(".inkwell/state.json"), JSON.stringify({"last_page": "p1", "shelf_order": ["a"]}))
	_write(root.path_join(".inkwell/activity.json"), JSON.stringify({"device_id": "x"}))
	_write(root.path_join(".inkwell/dictionary.txt"), "Yeezy\n")
	_write(root.path_join("Scratch/Scratch.md.tmp"), "x")
	_write(root.path_join("Scratch/Scratch.md.bak"), "x")
	_write(root.path_join("Scratch/Scratch.md.sync-tmp"), "x")
	_write(root.path_join("Scratch/desktop.ini"), "x")
	_write(root.path_join("Scratch/Scratch.md"), "keep")
	var m := SyncManifest.build(root, ad.excludes(), ad)
	var keys: Array = m.keys()
	keys.sort()
	check(SyncMerge.same(keys, [".inkwell/dictionary.txt", ".inkwell/state.json", "Scratch/Scratch.md", "Songs/Night Drive.md", "Songs/book.json"]),
		"manifest excludes history, trash, backups, the PocketLog inbox and activity log: %s" % [keys])
	check(str(m["Scratch/Scratch.md"].sha256) == "keep".sha256_text() and int(m["Scratch/Scratch.md"].size) == 4, "sha256 + size of a file")
	check(FileAccess.file_exists(root.path_join(".sync/hashcache.json")), "hash cache written in .sync/")
	check(not SyncManifest.is_safe_rel(".inkwell/activity.json", ad.excludes()) and not SyncManifest.is_safe_rel(".trash/a.md", ad.excludes())
		and SyncManifest.is_safe_rel("Songs/Night Drive.md", ad.excludes()), "the host refuses excluded paths")
	# state.json is hashed without its device-only keys
	var other := root.path_join("other")
	_write(other.path_join(".inkwell/state.json"), JSON.stringify({"shelf_order": ["a"], "last_page": "p9", "window": {"w": 1}, "carets": {"p9": [1, 2]}}, "\t"))
	var m2 := SyncManifest.build(other, ad.excludes(), ad)
	check(str(m2[".inkwell/state.json"].sha256) == str(m[".inkwell/state.json"].sha256), "state.json: device-only keys don't change its sync hash")
	OS.delay_msec((SyncManifest.RACY_SECONDS + 1) * 1000 + 100)
	SyncManifest.build(root, ad.excludes(), ad)
	var cache = JSON.parse_string(FileAccess.get_file_as_string(root.path_join(".sync/hashcache.json")))
	cache["Scratch/Scratch.md"]["sha256"] = "planted"
	_write(root.path_join(".sync/hashcache.json"), JSON.stringify(cache))
	check(str(SyncManifest.build(root, ad.excludes(), ad)["Scratch/Scratch.md"].sha256) == "planted", "hash cache hit by size+mtime")
	_write(root.path_join("Scratch/Scratch.md"), "changed!")
	check(str(SyncManifest.build(root, ad.excludes(), ad)["Scratch/Scratch.md"].sha256) == "changed!".sha256_text(), "changed file re-hashed")
	check(SyncManifest.move_to_deleted(root, "Songs/Night Drive.md") and FileAccess.file_exists(root.path_join(".backups/sync-deleted %s/Songs/Night Drive.md" % Time.get_date_string_from_system())),
		"a sync delete lands in .backups/sync-deleted")


func _state(d: Dictionary) -> PackedByteArray:
	return JSON.stringify(d, "\t").to_utf8_buffer()


func _adapter_state() -> void:
	var ad := SyncAdapterInkWell.new()
	var p := SyncAdapterInkWell.STATE_PATH
	var phone := {"last_book": "b", "last_page": "p1", "recent": [{"book": "b", "page": "p1"}], "carets": {"p1": [3, 4]}, "shelf_order": ["scraps", "b"],
		"settings": {"font": "type", "size": 22, "ui_scale": 2.0, "sidebar": false, "pocketlog": false, "spellcheck": true}}
	var pc := {"last_book": "c", "last_page": "p7", "recent": [], "window": {"w": 1}, "shelf_order": ["scraps", "b"],
		"settings": {"font": "sans", "size": 20, "ui_scale": 1.0, "sidebar": true, "check_updates": true, "spellcheck": true}}
	check(ad.view(p, _state(phone)) == ad.view(p, _state(pc)), "state view ignores device keys (last page, carets, window, font, text size, display size, sidebar, PocketLog)")
	var incoming := phone.duplicate(true)
	incoming.settings.spellcheck = false
	var written = JSON.parse_string(ad.apply_incoming(p, _state(incoming), _state(pc)).get_string_from_utf8())
	check(written.last_page == "p7" and written.settings.size == 20 and written.settings.font == "sans" and written.settings.spellcheck == false
		and not written.has("carets") and written.window.w == 1, "incoming state.json keeps this device's own keys: %s" % [written])
	var base := ad.view(p, _state(pc))
	var l := phone.duplicate(true)
	l.shelf_order = ["scraps", "b", "new"]
	var r := pc.duplicate(true)
	r.settings.spellcheck = false
	var m := ad.merge(p, base, _state(l), _state(r))
	var md = JSON.parse_string(m.bytes.get_string_from_utf8())
	check(m.ok and md.shelf_order == ["scraps", "b", "new"] and md.settings.spellcheck == false and md.last_page == "p1" and md.settings.size == 22,
		"state.json merged per key, device keys stay local: %s" % [md])


func _book(pages: Array, extra: Dictionary = {}) -> PackedByteArray:
	var d := {"id": "book1", "title": "Songs", "kind": "lyrics", "colour": 2, "note": "", "pages": pages, "created": "2026-01-01T00:00:00", "modified": "2026-12-01T00:00:00"}
	d.merge(extra, true)
	return JSON.stringify(d, "\t").to_utf8_buffer()


func _adapter_book() -> void:
	var ad := SyncAdapterInkWell.new()
	var p1 := {"id": "1", "file": "Night Drive.md"}
	var p2 := {"id": "2", "file": "Glass.md"}
	var p3 := {"id": "3", "file": "Phone idea.md"}
	var p4 := {"id": "4", "file": "PC idea.md"}
	var m := ad.merge("Songs/book.json", _book([p1, p2]), _book([p1, p2, p3], {"modified": "2026-12-21T10:00:00", "note": "EP"}),
		_book([p2, p4], {"modified": "2026-12-22T10:00:00", "colour": 5, "lyric_tools": false}))
	var d = JSON.parse_string(m.bytes.get_string_from_utf8())
	var ids: Array = d.pages.map(func(x): return x.id)
	check(m.ok and SyncMerge.same(ids, ["2", "4", "3"]), "book.json pages: union by id, a page deleted on the PC stays deleted: %s" % [ids])
	check(d.note == "EP" and int(d.colour) == 5 and d.lyric_tools == false and d.modified == "2026-12-22T10:00:00", "book.json fields: each side's own change kept")
	var differ := ad.merge("Songs/book.json", PackedByteArray(), _book([p1], {"id": "phone-id"}), _book([p1], {"id": "pc-id"}))
	check(JSON.parse_string(differ.bytes.get_string_from_utf8()).id == "pc-id", "book.json: differing ids -> the PC's")
	# a journal keeps its days newest first, each conflict copy right after its day
	var j := {"kind": "journal", "title": "Journal"}
	var jm := ad.merge("Journal/book.json", _book([{"id": "a", "file": "2026-12-18.md"}], j),
		_book([{"id": "b", "file": "2026-12-20.md"}, {"id": "c", "file": "2026-12-20 (conflict PC 2026-12-22).md"}, {"id": "a", "file": "2026-12-18.md"}], j.merged({"modified": "2026-12-22T00:00:00"})),
		_book([{"id": "d", "file": "2026-12-21.md"}, {"id": "a", "file": "2026-12-18.md"}], j.merged({"modified": "2026-12-21T00:00:00"})))
	var files: Array = JSON.parse_string(jm.bytes.get_string_from_utf8()).pages.map(func(x): return x.file)
	check(files == ["2026-12-21.md", "2026-12-20.md", "2026-12-20 (conflict PC 2026-12-22).md", "2026-12-18.md"], "journal days stay newest first: %s" % [files])


func _page(id: String, updated: String, title: String, body: String, extra: String = "") -> String:
	return "---\nid: %s\nstatus: draft\ncreated: 2026-12-20T07:00:00\nupdated: %s\n%s---\n# %s\n%s" % [id, updated, extra, title, body]


const SONG := "[Verse 1]\nStreetlights hum like they know my name\nI drive the long way home again\n\n[Chorus]\nNight drive, night drive\nHold the wheel and stay alive\n"


func _adapter_pages() -> void:
	var ad := SyncAdapterInkWell.new()
	var rel := "Songs/Night Drive.md"
	# A LYRIC EDITED ON BOTH SIDES: the phone rewrites a verse line, the PC adds a chorus line.
	var base := _page("L1", "2026-12-20T08:00:00", "Night Drive", SONG)
	var phone := _page("L1", "2026-12-21T09:00:00", "Night Drive", SONG.replace("I drive the long way home again", "I take the long way home again"))
	var pc := _page("L1", "2026-12-21T10:00:00", "Night Drive", SONG.replace("Hold the wheel and stay alive\n", "Hold the wheel and stay alive\nWindows down, the city's mine\n"))
	var m := ad.merge(rel, base.to_utf8_buffer(), phone.to_utf8_buffer(), pc.to_utf8_buffer(), {"root": ""})
	check(m.ok and m.how == "diff3", "a lyric page edited on both sides merges line by line")
	var text: String = m.bytes.get_string_from_utf8() if m.ok else ""
	var want := _page("L1", "2026-12-21T10:00:00", "Night Drive", SONG.replace("I drive the long way home again", "I take the long way home again")
		.replace("Hold the wheel and stay alive\n", "Hold the wheel and stay alive\nWindows down, the city's mine\n"))
	check(text == want, "merged lyric = both edits once, later 'updated': %s" % JSON.stringify(text))
	var parsed := InkStore._parse_page(text)
	check(parsed.id == "L1" and parsed.title == "Night Drive" and str(parsed.body).count("Night drive, night drive") == 1, "merged page still parses as an InkWell page")
	# the same line rewritten differently on both -> no clean merge (conflict copy)
	var clash := ad.merge(rel, base.to_utf8_buffer(), _page("L1", "x", "Night Drive", SONG.replace("stay alive", "feel alive")).to_utf8_buffer(),
		_page("L1", "y", "Night Drive", SONG.replace("stay alive", "come alive")).to_utf8_buffer(), {"root": ""})
	check(not clash.ok, "overlapping lyric edits -> conflict copy")
	# only the front matter differs (status changed on the phone, text on the PC) -> merges
	var fm := ad.merge(rel, base.to_utf8_buffer(), base.replace("status: draft", "status: done").to_utf8_buffer(),
		_page("L1", "2026-12-22T10:00:00", "Night Drive", SONG + "\n[Bridge]\n").to_utf8_buffer(), {"root": ""})
	check(fm.ok and fm.bytes.get_string_from_utf8() == _page("L1", "2026-12-22T10:00:00", "Night Drive", SONG + "\n[Bridge]\n").replace("status: draft", "status: done"),
		"status from one side, text from the other: %s" % (fm.bytes.get_string_from_utf8() if fm.ok else "no merge"))
	# a TapeDeck link added on one side survives
	var link := ad.merge(rel, base.to_utf8_buffer(), _page("L1", "2026-12-21T09:00:00", "Night Drive", SONG, "tapedeck: song-7\n").to_utf8_buffer(),
		_page("L1", "2026-12-21T10:00:00", "Night Drive", SONG + "x\n").to_utf8_buffer(), {"root": ""})
	check(link.ok and link.bytes.get_string_from_utf8().contains("tapedeck: song-7") and link.bytes.get_string_from_utf8().ends_with(SONG + "x\n"), "front matter keys added on one side are kept")


## Journal days: the same date written on both devices.
func _adapter_journal(root: String) -> void:
	var ad := SyncAdapterInkWell.new()
	var s := InkStore.new(root)
	s.load_all()
	var j := s.create_book("Journal", "journal")
	var rel := "Journal/2026-12-20.md"
	check(SyncAdapterInkWell.is_journal_day(rel, root) and not SyncAdapterInkWell.is_journal_day("Scratch/2026-12-20.md", root)
		and not SyncAdapterInkWell.is_journal_day("Journal/2026-12-20 (conflict PC 2026-12-22).md", root), "journal days = a journal book's yyyy-mm-dd.md")
	var empty := PackedByteArray()
	# 1. the day was edited on both since the last sync, in different paragraphs -> merged
	var base := _page("J1", "2026-12-20T08:00:00", "2026-12-20", "Woke up early.\n\nWrote a verse.\n", "date: 2026-12-20\n")
	var ph := _page("J1", "2026-12-20T21:00:00", "2026-12-20", "Woke up early. Rain all morning.\n\nWrote a verse.\n", "date: 2026-12-20\n")
	var pcv := _page("J1", "2026-12-20T22:00:00", "2026-12-20", "Woke up early.\n\nWrote a verse.\nCalled Mom.\n", "date: 2026-12-20\n")
	var m := ad.merge(rel, base.to_utf8_buffer(), ph.to_utf8_buffer(), pcv.to_utf8_buffer(), {"root": root})
	check(m.ok and m.bytes.get_string_from_utf8().contains("Rain all morning") and m.bytes.get_string_from_utf8().contains("Called Mom"), "a journal day edited on both merges line by line")
	# 2. the day was started separately on each device (no base): the phone's entry is empty
	#    (today opened, nothing written yet) -> the written one, no copy
	var ph_new := _page("PH", "2026-12-20T07:00:00", "2026-12-20", "", "date: 2026-12-20\n")
	var pc_new := _page("PC", "2026-12-20T09:00:00", "2026-12-20", "Morning pages.\n", "date: 2026-12-20\n")
	var e := ad.merge(rel, empty, ph_new.to_utf8_buffer(), pc_new.to_utf8_buffer(), {"root": root})
	check(e.ok and InkStore._parse_page(e.bytes.get_string_from_utf8()).body == "Morning pages.\n", "a day started on both, empty on one: the written entry (%s)" % (e.bytes.get_string_from_utf8() if e.ok else "conflict"))
	# 3. ... one entry is the other plus more lines -> the longer one, once
	var longer := ad.merge(rel, empty, _page("PH", "a", "2026-12-20", "Morning pages.\nThen a walk.\n", "date: 2026-12-20\n").to_utf8_buffer(), pc_new.to_utf8_buffer(), {"root": root})
	check(longer.ok and InkStore._parse_page(longer.bytes.get_string_from_utf8()).body == "Morning pages.\nThen a walk.\n", "a day started on both, one extends the other: merged once")
	# 4. ... both wrote different things -> no silent duplicate: a labelled copy of the day
	var both := ad.merge(rel, empty, _page("PH", "a", "2026-12-20", "Phone thoughts.\n", "date: 2026-12-20\n").to_utf8_buffer(), pc_new.to_utf8_buffer(), {"root": root})
	check(not both.ok, "a day started on both with different text -> both kept (conflict copy)")
	var day := s.open_journal_day(j, "2026-12-20")
	day.body = "Phone thoughts.\n"
	s.save_page(j, day)
	var copy_rel := "Journal/2026-12-20 (conflict PC 2026-12-22).md"
	SyncManifest.write_bytes_atomic(root.path_join(copy_rel), ad.conflict_copy_bytes(rel, pc_new.to_utf8_buffer()))
	ad.register_conflict_copy(root, copy_rel, rel)
	var s2 := InkStore.new(root)
	s2.load_all()
	var j2 := s2.find_book(str(j.id))
	var days := s2.journal_days(j2)
	check(days.size() == 1 and days.has("2026-12-20"), "the calendar still has one Dec 20: %s" % [days])
	check(s2.journal_entry(j2, "2026-12-20").id == day.id, "TODAY / the calendar open the device's own entry")
	var copy_e: Dictionary = j2.pages.filter(func(x): return not InkStore.conflict_of(str(x.file)).is_empty())[0] if j2.pages.size() == 2 else {}
	var sum := s2.page_summary(j2, copy_e) if not copy_e.is_empty() else {}
	check(not copy_e.is_empty() and sum.title == "2026-12-20" and sum.conflict == "PC" and str(s2.load_page(j2, str(copy_e.id)).body) == "Morning pages.\n",
		"the other entry is listed as the PC's version of that day: %s" % [sum])


func _adapter_dictionary() -> void:
	var ad := SyncAdapterInkWell.new()
	var p := SyncAdapterInkWell.DICTIONARY_PATH
	var m := ad.merge(p, "Yeezy\nbrr\n".to_utf8_buffer(), "Yeezy\nbrr\nskrrt\n".to_utf8_buffer(), "Yeezy\nOutkast\n".to_utf8_buffer())
	check(m.ok and m.bytes.get_string_from_utf8() == "Outkast\nYeezy\nskrrt\n", "dictionary: words added on both kept, one removed on the PC removed: %s" % JSON.stringify(m.bytes.get_string_from_utf8()))


func _adapter_conflict_copy(root: String) -> void:
	var s := InkStore.new(root)
	s.load_all()
	var songs := s.create_book("Songs", "lyrics")
	var page := s.create_page(songs, "Night Drive")
	page.body = "mine"
	s.save_page(songs, page)
	var other := s.create_page(songs, "Glass")
	var ad := SyncAdapterInkWell.new()
	var orig_rel := "Songs/Night Drive.md"
	var copy_rel := "Songs/Night Drive (conflict PC 2026-12-22).md"
	var copy_bytes := ad.conflict_copy_bytes(orig_rel, _page(str(page.id), "z", "Night Drive", "theirs").to_utf8_buffer())
	SyncManifest.write_bytes_atomic(root.path_join(copy_rel), copy_bytes)
	check(ad.register_conflict_copy(root, copy_rel, orig_rel) == ["Songs/book.json"], "registering a conflict copy changes its book.json")
	var copy_id := str(InkStore._parse_page(copy_bytes.get_string_from_utf8()).id)
	check(copy_id != str(page.id) and not copy_id.is_empty(), "the conflict copy gets its own page id")
	var s2 := InkStore.new(root)
	s2.load_all()
	var b := s2.find_book(str(songs.id))
	var files: Array = b.pages.map(func(e): return str(e.file))
	check(files == ["Night Drive.md", "Night Drive (conflict PC 2026-12-22).md", "Glass.md"], "copy listed right after the page: %s" % [files])
	check(s2.load_page(b, copy_id).body == "theirs" and s2.load_page(b, str(page.id)).body == "mine", "both versions open as pages")
	check(InkStore.conflict_of("Night Drive (conflict PC 2026-12-22).md") == {"original": "Night Drive.md", "peer": "PC", "date": "2026-12-22"}
		and InkStore.conflict_of("Night Drive (2).md").is_empty() and InkStore.conflict_of("A (conflict Phone 2026-12-22) 2.md").original == "A.md", "conflict_of parses copy names")
	# saving the copy keeps its name (it isn't renamed back onto the original's title)
	var cp := s2.load_page(b, copy_id)
	cp.body = "theirs, edited"
	s2.save_page(b, cp)
	check(str(s2.page_entry(b, copy_id).file) == "Night Drive (conflict PC 2026-12-22).md", "a saved copy keeps its file name")
	check(ad.conflict_notice(2) == "2 pages changed on both. Both versions are kept: compare and delete the one you don't want.", "notice text")
	check(other.id != "", "(sibling page)")


func _adapter_first_sync(root: String) -> void:
	var ad := SyncAdapterInkWell.new()
	var fresh := root.path_join("fresh")
	InkStore.new(fresh).load_all()
	check(ad.is_starter_library(fresh), "a new library (Scratch, empty page) counts as starter")
	check(ad.is_starter_library(root.path_join("nothing")), "an empty folder counts as empty")
	var used := root.path_join("used")
	var s := InkStore.new(used)
	s.load_all()
	var sb := s.find_book(InkStore.SCRAPS_ID)
	s.update_book(sb, "Scraps and bits", str(sb.kind), int(sb.colour), str(sb.note))   # the phone renamed Scratch
	var diary := s.create_book("Diary", "journal")
	var d := s.open_journal_day(diary, "2026-12-20")
	d.body = "Phone wrote this.\n"
	s.save_page(diary, d)
	var poems := s.create_book("Poems", "poems")
	s.create_page(poems, "Haiku")
	check(not ad.is_starter_library(used), "a library with writing isn't a starter library")
	s.state["last_book"] = str(diary.id)
	s.save_state()
	# the PC: Scratch (default folder), one journal called Journal, a Poems book with another id
	var pc := root.path_join("pc")
	var ps := InkStore.new(pc)
	ps.load_all()
	var pj := ps.create_book("Journal", "journal")
	var pp := ps.create_book("Poems", "poems")
	var books := {}
	for b in ps.books:
		books[str(b.folder).get_file() + "/book.json"] = JSON.parse_string(InkStore.read_text(str(b.folder).path_join("book.json")))
	check(ad.combine_probe_paths(SyncManifest.build(pc, ad.excludes(), ad)).size() == ps.books.size(), "combine probes every book.json")
	var old_diary := str(diary.id)
	var notes := ad.prepare_combine(used, books)
	check(DirAccess.dir_exists_absolute(used.path_join("Scratch")) and not DirAccess.dir_exists_absolute(used.path_join("Scraps and bits")), "Scratch matched by id: the folder takes the PC's name: %s" % [notes])
	check(DirAccess.dir_exists_absolute(used.path_join("Journal")) and not DirAccess.dir_exists_absolute(used.path_join("Diary")), "the only journal on each side: Diary meets Journal")
	var jb = JSON.parse_string(InkStore.read_text(used.path_join("Journal/book.json")))
	check(str(jb.id) == str(pj.id), "the phone's journal takes the PC's id")
	check(not InkStore.read_text(used.path_join(".inkwell/state.json")).contains(old_diary), "state.json follows the new id")
	var pb = JSON.parse_string(InkStore.read_text(used.path_join("Poems/book.json")))
	check(str(pb.id) == str(pp.id) or str(pb.id) == str(poems.id), "a same-named lyrics/poems book stays at its folder (book.json merge decides the id)")
	var s3 := InkStore.new(used)
	s3.load_all()
	check(s3.load_page(s3.find_book(str(pj.id)), str(d.id)).body == "Phone wrote this.\n", "the phone's entry is still there, in the matched journal")
	check(s3.books.filter(func(b): return str(b.kind) == "journal").size() == 1, "still one journal")
	# two journals with matching titles pair by title, not by being alone
	var two := root.path_join("two")
	var ts := InkStore.new(two)
	ts.load_all()
	var tj := ts.create_book("Dreams", "journal")
	ts.create_book("Journal", "journal")
	var pc2 := root.path_join("pc2")
	var p2 := InkStore.new(pc2)
	p2.load_all()
	var pdreams := p2.create_book("Dreams", "journal")
	books = {}
	for b in p2.books:
		books[str(b.folder).get_file() + "/book.json"] = JSON.parse_string(InkStore.read_text(str(b.folder).path_join("book.json")))
	ad.prepare_combine(two, books)
	var dj = JSON.parse_string(InkStore.read_text(two.path_join("Dreams/book.json")))
	var jj = JSON.parse_string(InkStore.read_text(two.path_join("Journal/book.json")))
	check(dj is Dictionary and str(dj.id) == str(pdreams.id) and jj is Dictionary and str(jj.id) != str(pdreams.id), "journals match by title; the other journal stays its own book")
	check(tj.id != "", "(dreams)")


## A page renamed on one device and edited on the other returns as a second file with the same id:
## the store gives the unlisted file its own id instead of opening the same page twice.
func _store_duplicate_ids(root: String) -> void:
	var s := InkStore.new(root)
	s.load_all()
	var b := s.create_book("Songs", "lyrics")
	var p := s.create_page(b, "Glass")
	p.body = "renamed here"
	p.title = "Glass House"
	s.save_page(b, p)
	_write(root.path_join("Songs/Glass.md"), _page(str(p.id), "x", "Glass", "edited there"))
	var s2 := InkStore.new(root)
	s2.load_all()
	var b2 := s2.find_book(str(b.id))
	var ids: Array = b2.pages.map(func(e): return str(e.id))
	check(ids.size() == 2 and ids[0] != ids[1] and s2.load_page(b2, ids[0]).body != s2.load_page(b2, ids[1]).body, "two files, two pages: %s" % [b2.pages])


func _pairing_crypto(root: String) -> void:
	var host := SyncPairing.new(root.path_join("pc_pairs.json"), root.path_join("pc_device.json"), "PC")
	var phone := SyncPairing.new(root.path_join("phone_pairs.json"), root.path_join("phone_device.json"), "Phone")
	check(host.device().device_id != phone.device().device_id and host.device().device_id == host.device().device_id, "device ids per install, stable")
	var code := host.open_pairing()
	check(code.length() == 6 and code.is_valid_int(), "6-digit code")
	var begin := SyncPairing.client_begin()
	var me := phone.device()
	var start: Array = host.host_pair_start({"app": "inkwell", "device_id": me.device_id, "device_name": "Phone", "phone_nonce": begin.phone_nonce, "public_key": begin.public_key}, SyncAdapterInkWell.APP, "lib")
	check(start[0] == 200, "pair start")
	check(host.host_pair_start({"app": "trainlog", "device_id": me.device_id, "phone_nonce": begin.phone_nonce, "public_key": begin.public_key}, SyncAdapterInkWell.APP, "lib")[0] == 409, "only InkWell pairs with InkWell")
	var fin: Array = host.host_pair_finish({"device_id": me.device_id, "proof": SyncPairing.client_proof(code, begin, start[1].pc_nonce)}, SyncAdapterInkWell.APP, "lib")
	check(fin[0] == 200 and SyncPairing.client_check_reply(code, begin, start[1].pc_nonce, fin[1].proof), "pair finish + PC proves the code")
	var secret := SyncPairing.client_secret(begin, fin[1].secret_enc)
	check(secret.length() == 64 and secret == str(host.get_pair(me.device_id).secret), "pair secret reaches the phone encrypted")
	check(not host.is_pairing_open(), "pairing closes after success")


func _rm_rf(path: String) -> void:
	var d := DirAccess.open(path)
	if d == null:
		return
	d.include_hidden = true
	for f in d.get_files():
		DirAccess.remove_absolute(path.path_join(f))
	for sub in d.get_directories():
		_rm_rf(path.path_join(sub))
	DirAccess.remove_absolute(path)
