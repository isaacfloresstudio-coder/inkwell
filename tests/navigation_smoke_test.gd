extends SceneTree

## Minimal navigation with real input: the sidebar (Scratch pinned, books, the open book's pages;
## click a page -> it opens, Ctrl+\\ hides/shows it, remembered), the Ctrl+K find box (title, words
## inside pages, actions; arrows + Enter), the ... menu (move to another book), and a book with
## lyric tools switched off (no syllables, no rhyme panel).

var app: InkApp
var failed := false


func fail(what: String) -> void:
	failed = true
	push_error("FAIL: " + what)
	print("FAIL: ", what)


func _initialize() -> void:
	run.call_deferred()


func frames(n: int = 3) -> void:
	for i in n:
		await process_frame


func click(name_or_text: String) -> bool:
	for b in app.find_children("*", "BaseButton", true, false):
		if b.is_visible_in_tree() and not b.is_queued_for_deletion() and (b.name == name_or_text or (b is Button and b.text == name_or_text)):
			for pressed in [true, false]:
				var e := InputEventMouseButton.new()
				e.button_index = MOUSE_BUTTON_LEFT
				e.pressed = pressed
				e.position = b.get_global_rect().get_center()
				e.global_position = e.position
				root.push_input(e, true)
				await process_frame
			await frames(3)
			return true
	fail("no visible button '%s'" % name_or_text)
	return false


func key(code: int, ctrl := false) -> void:
	for pressed in [true, false]:
		var e := InputEventKey.new()
		e.keycode = code
		e.physical_keycode = code
		e.ctrl_pressed = ctrl
		e.pressed = pressed
		root.push_input(e)
	await frames(3)


func type_text(text: String) -> void:
	for ch in text:
		var e := InputEventKey.new()
		e.unicode = ch.unicode_at(0)
		e.keycode = ch.to_upper().unicode_at(0) if ch != " " else KEY_SPACE
		e.pressed = true
		root.push_input(e)
		var up := e.duplicate()
		up.pressed = false
		up.unicode = 0
		root.push_input(up)
		await process_frame


func run() -> void:
	var dir := OS.get_user_data_dir().path_join("nav_test_%d" % Time.get_ticks_usec())
	var s := InkStore.new(dir)
	s.load_all()
	var nd := s.create_book("Night Drive", "lyrics", 0)
	var a := s.create_page(nd, "Streetlights")
	a.body = "[Verse 1]\nStreetlights hum like they know my name"
	s.save_page(nd, a)
	var b := s.create_page(nd, "Mile Markers")
	b.body = "Counting down the river miles"
	s.save_page(nd, b)
	var notes := s.create_book("Notes", "lyrics", 2)
	notes["lyric_tools"] = false
	s.save_book(notes)
	var n1 := s.create_page(notes, "Shopping")
	n1.body = "strings, capo"
	s.save_page(notes, n1)
	InkApp.root_override = dir
	app = load("res://scenes/app.tscn").instantiate()
	root.add_child(app)
	root.size = Vector2i(1280, 800)
	await frames(5)

	# --- sidebar: open a page from the shelf, then hop to its sibling without going back
	app.open_page(nd.id, a.id)
	await frames(4)
	var sidebar: Control = app.find_child("Sidebar", true, false)
	if sidebar == null or not sidebar.visible:
		return finish("a page shows the sidebar at 1280x800")
	for n in ["Side_Scratch", "Side_Night Drive", "Side_Notes", "SidePage_Streetlights", "SidePage_Mile Markers"]:
		if app.find_child(n, true, false) == null:
			fail("sidebar lists %s" % n)
	if app.find_child("SidePage_Shopping", true, false) != null:
		fail("only the open book's pages are listed")
	if not await click("SidePage_Mile Markers"): return finish()
	if app.screen != "page" or str(app.page.title) != "Mile Markers":
		return finish("clicking a page in the sidebar opens it (%s)" % app.page.get("title", ""))
	if not await click("Side_Scratch"): return finish()
	if str(app.current_book().id) != InkStore.SCRAPS_ID:
		fail("Scratch in the sidebar opens Scratch")
	if not await click("Side_Notes"): return finish()
	if app.screen != "book" or app.find_child("SidePage_Shopping", true, false) == null:
		fail("clicking a book opens it and folds out its pages")

	# --- Ctrl+\\ hides it (and remembers), again shows it
	await key(KEY_BACKSLASH, true)
	if app.find_child("Sidebar", true, false) != null or bool(app.setting("sidebar")):
		fail("Ctrl+\\ hides the sidebar and remembers it")
	await key(KEY_BACKSLASH, true)
	if app.find_child("Sidebar", true, false) == null:
		fail("Ctrl+\\ shows it again")

	# --- lyric tools off for this book: plain page
	if not await click("SidePage_Shopping"): return finish()
	if app.editor.lyric_tools or app.find_child("RhymeSide", true, false) != null:
		fail("a book with lyric tools off has a plain page (no gutters, no rhyme panel)")

	# --- Ctrl+K: words inside a page -> opens it with the match selected
	await key(KEY_K, true)
	await type_text("river")
	await key(KEY_ENTER)
	if app.screen != "page" or str(app.page.title) != "Mile Markers" or app.editor.get_selected_text() != "river":
		fail("Ctrl+K 'river' Enter opens the line that has it (%s, '%s')" % [app.page.get("title", ""), app.editor.get_selected_text()])
	# title match ranks first; Down moves to the next result
	await key(KEY_K, true)
	await type_text("new page")
	await key(KEY_ENTER)
	if app.screen != "page" or str(app.page.title) != "Untitled":
		fail("Ctrl+K 'new page' runs the New page action (%s)" % app.page.get("title", ""))
	app.title_edit.text = "Fresh"
	app.save_now()
	await key(KEY_K, true)
	await type_text("street")
	await key(KEY_DOWN)
	await key(KEY_ENTER)
	if str(app.page.title) != "Streetlights":
		fail("Down + Enter opens the second result - the line inside Streetlights (%s)" % app.page.get("title", ""))

	# --- ... menu: move the page to another book
	app.open_page(nd.id, b.id)
	await frames(3)
	if not await click("PageMenu"): return finish()
	var menu: PopupMenu = app.find_child("PageMenuPopup", true, false)
	var mv: PopupMenu = null
	var at := -1
	for c in menu.get_children():
		if c is PopupMenu and not c.is_queued_for_deletion():
			for i in c.item_count:
				if c.get_item_text(i) == "Notes":
					mv = c
					at = i
	menu.hide()
	if mv == null:
		return finish("the ... menu has Move to book > Notes")
	mv.id_pressed.emit(mv.get_item_id(at))
	await frames(4)
	if str(app.current_book().title) != "Notes" or not FileAccess.file_exists(str(notes.folder).path_join("Mile Markers.md")):
		fail("Move to book moves the file and opens it there")
	finish()


func finish(why: String = "") -> void:
	if not why.is_empty():
		fail(why)
	print("INK_NAV_FAIL" if failed else "INK_NAV_PASS")
	quit(1 if failed else 0)
