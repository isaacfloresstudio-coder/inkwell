extends SceneTree

## InkStore: books/pages on disk round-trip, renames, reorder, trash, atomic save, hand-added files.

var failed := false


func check(cond: bool, what: String) -> void:
	if not cond:
		failed = true
		push_error("FAIL: " + what)
		print("FAIL: ", what)


func _initialize() -> void:
	var root := OS.get_user_data_dir().path_join("store_test_%d" % Time.get_ticks_usec())
	var s := InkStore.new(root)
	s.load_all()
	check(s.books.size() == 1 and s.books[0].id == InkStore.SCRAPS_ID, "fresh shelf has Scratch")
	check(s.books[0].pages.size() == 1, "Scratch has its page")
	check(str(s.books[0].title) == "Scratch" and str(s.books[0].folder).get_file() == "Scratch"
		and FileAccess.file_exists(str(s.books[0].folder).path_join("Scratch.md")), "new libraries call it Scratch")

	# A library from before the rename: Scraps/ + Scraps.md become Scratch/ + Scratch.md, same
	# page id, text kept. A user-renamed one is left alone.
	var old_root := OS.get_user_data_dir().path_join("store_old_%d" % Time.get_ticks_usec())
	DirAccess.make_dir_recursive_absolute(old_root.path_join("Scraps"))
	InkStore.write_atomic(old_root.path_join("Scraps/book.json"), JSON.stringify({"id": "scraps", "title": "Scraps", "kind": "lyrics",
		"colour": -1, "note": "Loose lines, hooks and ideas", "pages": [{"id": "p-old", "file": "Scraps.md"}], "created": "", "modified": ""}))
	InkStore.write_atomic(old_root.path_join("Scraps/Scraps.md"), "---\nid: p-old\nstatus: idea\n---\n# Scraps\n\nan old hook\n")
	var old := InkStore.new(old_root)
	old.load_all()
	var sc := old.find_book(InkStore.SCRAPS_ID)
	check(old.books.size() == 1 and str(sc.title) == "Scratch" and str(sc.folder).get_file() == "Scratch", "old Scraps book renamed to Scratch: %s" % sc)
	check(not DirAccess.dir_exists_absolute(old_root.path_join("Scraps")), "old Scraps folder is gone (moved)")
	var sp := old.load_page(sc, "p-old")
	check(str(sp.get("title", "")) == "Scratch" and str(sp.get("file", "")) == "Scratch.md" and str(sp.get("body", "")).contains("an old hook"), "its page is Scratch.md with the text kept: %s" % sp)
	var old2 := InkStore.new(old_root)
	old2.load_all()
	check(old2.books.size() == 1 and old2.find_book(InkStore.SCRAPS_ID).pages.size() == 1, "migration runs once, nothing duplicated")
	old2.update_book(old2.find_book(InkStore.SCRAPS_ID), "My Hooks", "lyrics", -1, "")
	var renamed := InkStore.new(old_root)
	renamed.load_all()
	check(str(renamed.find_book(InkStore.SCRAPS_ID).title) == "My Hooks", "a scratch book the user renamed keeps its name")

	var book := s.create_book("Night Drive: Vol 1?", "lyrics", 2, "album")
	check(DirAccess.dir_exists_absolute(root.path_join("Night Drive- Vol 1-")), "book folder name is Windows-safe")
	var page := s.create_page(book, "Streetlights")
	page.body = "[Verse 1]\nStreetlights hum like they know my name\n---\nnot front matter\n# not a title"
	page.status = "draft"
	check(s.save_page(book, page), "save page")
	check(not FileAccess.file_exists(root.path_join("Night Drive- Vol 1-/Streetlights.md.tmp")), "no tmp left after atomic save")
	var again := s.load_page(book, page.id)
	check(again.body == page.body, "body round-trips (with --- and # lines inside)")
	check(again.status == "draft" and again.title == "Streetlights", "status/title round-trip")

	# Second save over an existing file (rename-over path on Windows)
	page.body += "\nEvery window holds a different flame"
	check(s.save_page(book, page), "second save")
	check(s.load_page(book, page.id).body.ends_with("flame"), "second save content")

	# Rename = file rename, id kept
	page.title = "Streetlights Hum"
	s.save_page(book, page)
	check(FileAccess.file_exists(str(book.folder).path_join("Streetlights Hum.md")), "rename moves the file")
	check(not FileAccess.file_exists(str(book.folder).path_join("Streetlights.md")), "old file gone after rename")
	check(s.load_page(book, page.id).title == "Streetlights Hum", "renamed page loads by id")

	# Same title twice -> unique files
	var p2 := s.create_page(book, "Streetlights Hum")
	check(p2.file == "Streetlights Hum (2).md", "duplicate title gets (2): %s" % p2.file)
	var p3 := s.create_page(book, "Static", 0)
	check(book.pages[0].id == p3.id, "insert at index")
	s.move_page(book, p3.id, 2)
	check(book.pages[2].id == p3.id, "move page")

	# Reload from disk: order, kinds, notes survive
	var s2 := InkStore.new(root)
	s2.load_all()
	var b2 := s2.find_book(book.id)
	check(not b2.is_empty() and b2.title == "Night Drive: Vol 1?" and b2.note == "album" and int(b2.colour) == 2, "book survives reload")
	check(b2.pages.map(func(p): return p.id) == book.pages.map(func(p): return p.id), "page order survives reload")
	check(s2.books[0].id == InkStore.SCRAPS_ID, "Scraps stays first")
	check(s2.state.last_page == page.id, "last page remembered")

	# A file dropped into the folder by hand joins the book
	InkStore.write_atomic(str(b2.folder).path_join("From Obsidian.md"), "Just some lines\nno front matter")
	var s3 := InkStore.new(root)
	s3.load_all()
	var b3 := s3.find_book(book.id)
	var hand: Array = b3.pages.filter(func(p): return p.file == "From Obsidian.md")
	check(hand.size() == 1, "hand-added .md joins the book")
	if hand.size() == 1:
		var hp := s3.load_page(b3, hand[0].id)
		check(hp.title == "From Obsidian" and hp.body.begins_with("Just some lines"), "hand-added page title/body")

	# Summary + word count ignore [tags]
	var sum := s3.page_summary(b3, s3.page_entry(b3, page.id))
	check(sum.first == "Streetlights hum like they know my name", "summary first line skips tags: %s" % sum.first)
	check(InkStore.word_count("[Verse]\none two three\nfour") == 4, "word count")

	# Move to another book, trash page, trash book
	var other := s3.create_book("Open Mic")
	check(s3.move_page_to_book(b3, p2.id, other), "move page to another book")
	check(s3.load_page(other, p2.id).title == "Streetlights Hum", "moved page keeps title")
	check(s3.trash_page(other, p2.id), "trash page")
	check(other.pages.is_empty() and DirAccess.get_files_at(root.path_join(".trash/Open Mic")).size() == 1, "trashed page is moved, not erased")
	check(s3.trash_book(other), "trash book")
	check(s3.find_book(other.id).is_empty() and not DirAccess.dir_exists_absolute(root.path_join("Open Mic")), "trashed book leaves the shelf")
	check(not s3.trash_book(s3.find_book(InkStore.SCRAPS_ID)), "Scraps can't be trashed")

	# Book rename renames the folder
	s3.update_book(b3, "Night Drive", "lyrics", 3, "")
	check(str(b3.folder).get_file() == "Night Drive" and FileAccess.file_exists(str(b3.folder).path_join("book.json")), "book rename moves folder")

	# --- Phase 3: history, search, journal, .inkbook --------------------------------
	var hp := s3.create_page(b3, "History Test")
	hp.body = "line one\nline two"
	s3.save_page(b3, hp)
	check(s3.snapshot(b3, hp.id) != "", "first snapshot written")
	check(s3.snapshot(b3, hp.id) == "", "identical snapshot skipped")
	hp.body = "line one\nline 2\nline three"
	s3.save_page(b3, hp)
	OS.delay_msec(20)   # same second: order must still be newest first
	s3.snapshot(b3, hp.id)
	var hist := s3.history(b3, hp.id)
	check(hist.size() == 2 and InkStore._parse_page(InkStore.read_text(hist[0].path)).body.ends_with("line three"), "history newest first, even within one second: %s" % [hist.map(func(h): return str(h.path).get_file())])
	check(InkStore.diff_lines("line one\nline two", "line one\nline 2\nline three") == [[" ", "line one"], ["-", "line two"], ["+", "line 2"], ["+", "line three"]], "line diff")
	var restored := s3.restore(b3, hp.id, hist[1].path)
	check(restored.body == "line one\nline two", "restore brings the old text back")
	check(s3.history(b3, hp.id).size() == 2, "restore snapshots the current text first (already saved = skipped dup)")
	for i in 35:
		hp = s3.load_page(b3, hp.id)
		hp.body = "v%d" % i
		s3.save_page(b3, hp)
		s3._snapshot_at(b3, hp.id, 2000000000.9995)
	var retained := s3.history(b3, hp.id)
	for i in retained.size():
		check(s3._parse_page(s3.read_text(retained[i].path)).body == "v%d" % (34 - i), "burst snapshot order %d" % i)
	check(s3.history(b3, hp.id).size() == InkStore.HISTORY_KEEP, "history keeps the last %d (got %d)" % [InkStore.HISTORY_KEEP, s3.history(b3, hp.id).size()])

	var found := s3.search("HUM like")
	check(found.size() == 1 and found[0].title == "Streetlights Hum" and found[0].line == 1 and found[0].column == 13, "search finds line + column: %s" % [found])
	check(s3.search("x").is_empty(), "search needs 2+ letters")

	var j := s3.create_book("Journal", "journal")
	var day := s3.open_journal_day(j, "2026-12-04")
	check(day.title == "2026-12-04" and str(day.get("date", "")) == "2026-12-04", "journal day page")
	check(s3.open_journal_day(j, "2026-12-04").id == day.id, "same day reopens the same page")
	s3.open_journal_day(j, "2026-12-05")
	check(j.pages[0].file == "2026-12-05.md", "journal pages newest first")
	day.body = "wrote today"
	s3.save_page(j, day)
	check(s3.journal_days(j).keys() == ["2026-12-04"], "journal_days lists days with writing")

	# .inkbook round trip into a second library, then an update
	var pack := root.path_join("nd.inkbook")
	check(s3.export_book(b3, pack), "export .inkbook")
	var other_root := root + "_pc2"
	var pc2 := InkStore.new(other_root)
	pc2.load_all()
	var r1 := pc2.import_book(pack)
	var nb := pc2.find_book(b3.id)
	check(r1.ok and r1.added == b3.pages.size() and not nb.is_empty() and nb.title == "Night Drive", "import onto a new PC: %s" % r1)
	check(pc2.load_page(nb, page.id).body == s3.load_page(b3, page.id).body, "imported page text")
	check(pc2.history(nb, hp.id).size() == InkStore.HISTORY_KEEP, "history travels in the pack")
	var p2edit := pc2.load_page(nb, page.id)
	OS.delay_msec(1100)
	p2edit.body += "\nedited on PC 2"
	pc2.save_page(nb, p2edit)
	var local_only := pc2.create_page(nb, "Only On PC 2")
	var pack2 := other_root.path_join("back.inkbook")
	pc2.export_book(nb, pack2)
	var r2 := s3.import_book(pack2)
	check(r2.ok and r2.updated >= 1 and r2.added == 1, "import back updates newer pages + adds new: %s" % r2)
	check(s3.load_page(b3, page.id).body.ends_with("edited on PC 2"), "newer page from the pack wins")
	check(not s3.page_entry(b3, local_only.id).is_empty(), "page only in the pack is added")
	check(DirAccess.get_directories_at(root.path_join(".backups")).size() == 1, "book backed up before the update")
	check(not s3.import_book(root.path_join("missing.inkbook")).ok, "bad path fails cleanly")

	print("INK_STORE_FAIL" if failed else "INK_STORE_PASS")
	quit(1 if failed else 0)
