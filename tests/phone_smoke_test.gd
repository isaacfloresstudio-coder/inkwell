extends SceneTree

## Phone layout (AppPhone.simulate - the same code paths as the Android build, at a phone's
## 400 x 860 logical size): no screen or dialog runs off the right edge, the back gesture steps
## back, and on the phone OPEN FOLDER and the display-size setting are hidden.
## 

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


## Every visible control ends inside the window (deepest offenders only).
func fits(where: String) -> void:
	await frames(4)
	var vw: float = root.get_visible_rect().size.x
	var out: Array = []
	_walk(app, vw, out)
	if not out.is_empty():
		fail("%s fits a phone: %s" % [where, ", ".join(out.slice(0, 4))])


func _walk(n: Node, vw: float, out: Array) -> void:
	var child_over := false
	for c in n.get_children():
		if c is Control and c.is_visible_in_tree() and c.get_global_rect().end.x > vw + 2.0:
			child_over = true
		_walk(c, vw, out)
	if not child_over and n is Control and n.is_visible_in_tree() and n.get_global_rect().end.x > vw + 2.0:
		out.append("%s (%s, ends at %d)" % [n.name, n.get_class(), n.get_global_rect().end.x])


func tap(node: Control) -> void:
	var at := node.get_global_rect().get_center()
	for pressed in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_LEFT
		e.pressed = pressed
		e.position = at
		e.global_position = at
		root.push_input(e, true)
		await frames(1)
	await frames(2)


func run() -> void:
	var dir := OS.get_user_data_dir().path_join("phone_test")
	if DirAccess.dir_exists_absolute(dir):
		OS.move_to_trash(dir)
	InkApp.root_override = dir
	AppPhone.simulate = true
	root.size = Vector2i(400, 860)
	app = preload("res://scenes/app.tscn").instantiate()
	app.scale_forced = 1.0
	app.forced_size = Vector2(400, 860)
	root.add_child(app)
	await frames(6)
	if root.get_visible_rect().size.x > 420:
		fail("the test window is phone-sized (%s)" % root.get_visible_rect().size)
	await fits("the shelf")
	if app.find_children("*", "Button", true, false).any(func(b): return b.is_visible_in_tree() and str(b.text).begins_with("OPEN FOLDER")):
		fail("no OPEN FOLDER on a phone")
	app.settings_dialog()
	await fits("settings")
	if app.find_children("Setting_ui_scale*", "Button", true, false).any(func(b): return b.is_visible_in_tree()):
		fail("no display-size choice on a phone (it always fits the screen)")
	app.close_overlay()
	app.book_dialog({})
	await fits("the new-book dialog")
	app.close_overlay()
	app.find_dialog()
	await fits("the find box")
	app.close_overlay()
	# a lyrics book with a long page, its page, history, and the journal
	var book: Dictionary = app.store.create_book("Night Drive", "lyrics", 2, "Album, winter")
	var pg: Dictionary = app.store.create_page(book, "Streetlights on the long road home tonight")
	pg.body = "[Verse 1]\nStreetlights hum like they know my name and every window holds a different flame\nCarry the words"
	app.store.save_page(book, pg)
	app.open_book(book.id)
	await fits("a book")
	app.open_page(book.id, str(pg.id))
	await fits("a page")
	if app.editor.wrap_mode != TextEdit.LINE_WRAPPING_BOUNDARY and app.editor.get_line_wrap_count(1) == 0:
		fail("long lines wrap on a phone")
	var kb: Control = app.find_child("KeyBar", true, false)
	if kb == null or not kb.is_visible_in_tree():
		fail("a lyric page has the key bar on a phone")
	elif app.find_child("RhymeSide", true, false) != null:
		fail("rhymes start closed on a phone")
	else:
		app.editor.set_caret_line(app.editor.get_line_count() - 1)
		app.editor.set_caret_column(app.editor.get_line(app.editor.get_line_count() - 1).length())
		app.editor.insert_text_at_caret("\n")
		await tap(app.find_child("Key_open", true, false))
		app.editor.insert_text_at_caret("Chorus")
		await tap(app.find_child("Key_close", true, false))
		if app.editor.get_line(app.editor.get_caret_line()) != "[Chorus]":
			fail("the key bar types [ ] (%s)" % app.editor.get_line(app.editor.get_caret_line()))
		app.editor.set_caret_line(1)
		app.editor.set_caret_column(app.editor.get_line(1).find("name") + 2)
		await tap(app.find_child("RhymesButton", true, false))
		await frames(4)
		var rs: Control = app.find_child("RhymeSide", true, false)
		if rs == null or not rs.is_visible_in_tree():
			fail("RHYMES opens the rhyme sheet")
		else:
			await fits("the rhyme sheet")
			var chips := app.rhyme_box.find_children("*", "Button", true, false)
			if chips.is_empty() or chips.any(func(b): return b.size.x < 50 or b.size.y < 50):
				fail("rhyme chips have a 50 x 50 minimum on phones")
			if app.editor.size.y < 120:
				fail("the page keeps room beside the rhyme sheet (%d)" % app.editor.size.y)
	app.open_history()
	await fits("history")
	app.notification(Node.NOTIFICATION_WM_GO_BACK_REQUEST)
	await frames(3)
	if app.screen != "page":
		fail("back from history goes to the page (%s)" % app.screen)
	app.notification(Node.NOTIFICATION_WM_GO_BACK_REQUEST)
	await frames(3)
	if app.screen != "book":
		fail("back from a page goes to its book (%s)" % app.screen)
	for b in app.store.books:
		if str(b.kind) == "journal":
			app.open_book(b.id)
			await fits("the journal calendar")

	AppPhone.simulate = false
	print("PHONE_FAIL" if failed else "PHONE_PASS")
	quit(1 if failed else 0)
