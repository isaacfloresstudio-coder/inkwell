extends SceneTree

## Phase 3 with real input: history (Ctrl+H, pick a version, RESTORE), search (Ctrl+Shift+F),
## journal (TODAY, calendar day, gold after writing), .inkbook export/import through the app.

var app: InkApp
var failed := false
var root_dir := ""


func fail(what: String) -> void:
	failed = true
	push_error("FAIL: " + what)
	print("FAIL: ", what)


func _initialize() -> void:
	run.call_deferred()


func frames(n: int = 3) -> void:
	for i in n:
		await process_frame


func visible_buttons() -> Array:
	return app.find_children("*", "BaseButton", true, false).filter(func(b): return b.is_visible_in_tree() and not b.is_queued_for_deletion())


func click_at(pos: Vector2) -> void:
	for pressed in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_LEFT
		e.pressed = pressed
		e.position = pos
		e.global_position = pos
		root.push_input(e, true)
		await process_frame
	await frames(2)


func click(text: String) -> bool:
	for b in visible_buttons():
		if (b is Button and (b.text == text or b.text.begins_with(text + "   "))) or b.name == text:
			await click_at(b.get_global_rect().get_center())
			return true
	fail("no visible button '%s'" % text)
	return false


func key(code: int, ctrl := false, unicode := 0, shift := false) -> void:
	for pressed in [true, false]:
		var e := InputEventKey.new()
		e.keycode = code
		e.physical_keycode = code
		e.unicode = unicode if pressed else 0
		e.ctrl_pressed = ctrl
		e.shift_pressed = shift
		e.pressed = pressed
		root.push_input(e)
	await process_frame


func type_text(text: String) -> void:
	for ch in text:
		if ch == "\n":
			await key(KEY_ENTER)
		else:
			await key(OS.find_keycode_from_string(ch.to_upper()) if ch != " " else KEY_SPACE, false, ch.unicode_at(0))
	await frames(2)


func run() -> void:
	root_dir = OS.get_user_data_dir().path_join("phase3_%d" % Time.get_ticks_usec())
	var s := InkStore.new(root_dir)
	s.load_all()
	var nd := s.create_book("Night Drive")
	var pg := s.create_page(nd, "Streetlights")
	pg.body = "[Verse 1]\nStreetlights hum like they know my name"
	s.save_page(nd, pg)
	s.touch_recent(nd.id, pg.id)
	var journal := s.create_book("Journal", "journal")

	InkApp.root_override = root_dir
	app = load("res://scenes/app.tscn").instantiate()
	root.add_child(app)
	await frames(4)
	if app.screen != "page":
		return finish("opens the last page")

	# --- history: edit, Ctrl+H, choose the older version, restore
	app.editor.set_caret_line(1)
	app.editor.set_caret_column(app.editor.get_line(1).length())
	await type_text("\nnew line here")
	await create_timer(0.6).timeout
	await key(KEY_H, true)
	await frames(3)
	if app.screen != "history":
		return finish("Ctrl+H opens history")
	var versions: Array = visible_buttons().filter(func(b): return b is Button and (b.text.begins_with("today ")))
	if versions.size() < 2:
		return finish("history lists the version before this session and the current one (%d)" % versions.size())
	await click_at(versions[versions.size() - 1].get_global_rect().get_center())
	var diff: RichTextLabel = app.find_children("Diff", "RichTextLabel", true, false)[0]
	if not diff.text.contains("[s]new line here[/s]"):
		fail("diff vs the old version strikes the added line: %s" % diff.text)
	if not await click("RESTORE THIS VERSION"): return finish()
	await frames(3)
	if app.screen != "page" or app.editor.text != "[Verse 1]\nStreetlights hum like they know my name":
		fail("restore brings the old text back: %s" % JSON.stringify(app.editor.text))
	if not s.history(nd, pg.id).any(func(h): return InkStore.read_text(h.path).contains("new line here")):
		fail("the replaced text is kept as a version")

	# --- search every book
	await key(KEY_F, true, 0, true)
	await frames(2)
	await type_text("know my")
	await key(KEY_ENTER)
	await frames(3)
	if app.screen != "page" or app.editor.get_selected_text() != "know my":
		fail("search Enter opens the page with the match selected (%s)" % app.editor.get_selected_text())

	# --- journal: TODAY writes today's page, the calendar marks it
	app.open_book(journal.id)
	await frames(3)
	var today := Time.get_date_string_from_system()
	if app.find_children("Day_" + today, "Button", true, false).is_empty():
		return finish("journal book shows the calendar with today")
	if not await click("TODAY"): return finish()
	await frames(3)
	if app.screen != "page" or str(app.page.title) != today:
		return finish("TODAY opens today's entry (%s)" % app.page.get("title", ""))
	if app.title_edit != null:
		fail("journal page titles are dates, not editable")
	await type_text("slept badly, wrote a chorus")
	await key(KEY_ESCAPE)
	await frames(3)
	var day: Button = app.find_children("Day_" + today, "Button", true, false)[0]
	if (day.get_theme_stylebox("normal") as StyleBoxFlat).bg_color != InkUI.GOLD:
		fail("a day you wrote in turns gold")
	if not await click("Day_%s-01" % today.left(7)) and today.right(2) != "01": return finish()
	await frames(3)
	if str(app.page.get("title", "")) != today.left(7) + "-01":
		fail("clicking a calendar day opens that day")
	await key(KEY_ESCAPE)
	await frames(3)
	if today.right(2) != "01" and FileAccess.file_exists(str(journal.folder).path_join(today.left(7) + "-01.md")):
		fail("an untouched journal day leaves no empty file behind")

	# --- .inkbook export + import (the dialogs call these)
	var pack := root_dir.path_join("journal.inkbook")
	if not app.export_pack(app.store.find_book(journal.id), pack) or not FileAccess.file_exists(pack):
		fail("export through the app")
	var r := app.import_pack(pack)
	if not r.ok or r.added != 0:
		fail("re-importing the same pack adds nothing: %s" % r)
	if app.find_children("Flash", "Label", true, false).is_empty():
		fail("import shows a message")
	finish()


func finish(why: String = "") -> void:
	if not why.is_empty():
		fail(why)
	print("INK_PHASE3_FAIL" if failed else "INK_PHASE3_PASS")
	quit(1 if failed else 0)
