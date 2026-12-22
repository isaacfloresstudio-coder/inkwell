extends SceneTree

## The UX-audit fixes with real input: SEND on the shelf (one file per book, a second SEND
## replaces it, also from the right-click menu), EDIT BOOK (no DELETE / EXPORT), CHANGE FOLDER and
## the recent libraries in Settings, the first-run hint, Scratch without + PAGE, the book title
## sized to its text, shortcut hints in tooltips, one ghost hint at a time on a [tag] line and the
## slim rhyme panel when there's no word.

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


func click_at(p: Vector2, button := MOUSE_BUTTON_LEFT) -> void:
	for pressed in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = button
		e.pressed = pressed
		e.position = p
		e.global_position = p
		root.push_input(e, true)
		await process_frame


func find_button(name_or_text: String) -> BaseButton:
	for b in app.find_children("*", "BaseButton", true, false):
		if b.is_visible_in_tree() and not b.is_queued_for_deletion() and (b.name == name_or_text or (b is Button and b.text == name_or_text)):
			return b
	return null


func click(name_or_text: String, button := MOUSE_BUTTON_LEFT) -> bool:
	var b := find_button(name_or_text)
	if b == null:
		fail("no visible button '%s'" % name_or_text)
		return false
	# inside a scrolling dialog: bring it into view first, like a user would
	var p := b.get_parent()
	while p != null and not p is ScrollContainer:
		p = p.get_parent()
	if p is ScrollContainer:
		(p as ScrollContainer).ensure_control_visible(b)
		await frames(3)
	await click_at(b.get_global_rect().get_center(), button)
	await frames(3)
	return true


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
	await frames(2)


func no_key_hints_in_buttons(where: String) -> void:
	for b in app.find_children("*", "Button", true, false):
		if b.is_visible_in_tree() and (b.text.contains("CTRL") or b.text.contains("ESC")):
			fail("%s: shortcut hints go in tooltips, not '%s'" % [where, b.text])


func inkbooks(dir: String) -> Array:
	return Array(DirAccess.get_files_at(dir))


func pack_pages(path: String) -> int:
	var z := ZIPReader.new()
	if z.open(path) != OK:
		return -1
	var n := Array(z.get_files()).filter(func(f): return f.begins_with("pages/") and f.ends_with(".md")).size()
	print("PACK ", z.get_files())
	z.close()
	return n


func clean(path: String) -> void:
	if DirAccess.dir_exists_absolute(path):
		OS.move_to_trash(path)


func run() -> void:
	var base := OS.get_user_data_dir().path_join("ux_test")
	clean(base)
	var dir := base.path_join("Lib One")
	var dir2 := base.path_join("Lib Two")
	var sent := base.path_join("sent")
	DirAccess.make_dir_recursive_absolute(dir2)
	InkApp.root_override = dir
	InkApp.export_dir_override = sent
	InkApp.libraries_file_override = base.path_join("libraries.json")
	InkApp.tapedeck_root_override = base.path_join("no-tapedeck")
	root.size = Vector2i(1280, 800)
	app = preload("res://scenes/app.tscn").instantiate()
	root.add_child(app)
	await frames(6)

	# --- first run: the empty shelf says how to start
	var hint: Label = app.find_child("FirstRunText", true, false)
	if hint == null or not hint.is_visible_in_tree() or not hint.text.contains("Ctrl+K") or not hint.text.contains("IMPORT"):
		fail("an empty shelf shows '+ new book · Ctrl+K find anything · IMPORT ...' (%s)" % (hint.text if hint != null else "none"))
	no_key_hints_in_buttons("the shelf")

	# --- Scratch is one running page: no + PAGE, Ctrl+N there doesn't make a second page
	var scratch := app.store.find_book(InkStore.SCRAPS_ID)
	var card_new: Control = app.find_child("CardNewPage", true, false)
	if card_new != null and card_new.is_visible_in_tree():
		fail("Scratch's card has no + PAGE")
	await key(KEY_N, true)
	if app.screen != "page" or str(app.current_book().id) != InkStore.SCRAPS_ID or scratch.pages.size() != 1:
		fail("Ctrl+N with Scratch picked goes to its one page (%s, %d pages)" % [app.screen, scratch.pages.size()])
	app.open_book(InkStore.SCRAPS_ID)
	await frames(4)
	if find_button("NewPage") != null or find_button("SideNewPage") != null:
		fail("Scratch's book screen and sidebar have no + PAGE")

	# --- a book with a note and pages
	var nd: Dictionary = app.store.create_book("Night Drive", "lyrics", 0, "Album, winter")
	var p1: Dictionary = app.store.create_page(nd, "Streetlights")
	p1.body = "[Chorus]\nSo sing it low\nLet the river go\n\nhello there"
	app.store.save_page(nd, p1)
	app.store.create_page(nd, "Mile Markers")
	app.shelf_book = nd.id
	app.show_shelf()
	await frames(4)
	if app.find_child("FirstRunHint", true, false) != null:
		fail("the first-run hint goes once there are books")

	# --- EDIT BOOK from the card: that title, no DELETE / EXPORT
	if not await click("CardEdit"): return finish()
	var labels: Array = app.overlay.find_children("*", "Label", true, false).map(func(l): return l.text) if app.overlay != null else []
	var texts: Array = app.overlay.find_children("*", "Button", true, false).map(func(b): return b.text) if app.overlay != null else []
	if not labels.has("EDIT BOOK") or texts.any(func(t): return t.contains("DELETE") or t.contains("EXPORT")) or not texts.has("SAVE"):
		fail("EDIT on the card opens EDIT BOOK with CANCEL / SAVE only (%s / %s)" % [labels.slice(0, 1), texts])
	app.close_overlay()
	await frames(2)

	# --- SEND: one file per book in the exports folder; a second SEND replaces it
	if not await click("SendBook"): return finish()
	var file := sent.path_join("Night Drive.inkbook")
	var flash: Label = app.find_child("Flash", true, false)
	if not FileAccess.file_exists(file) or pack_pages(file) != 2:
		fail("SEND writes Night Drive.inkbook with its 2 pages (%s, %d)" % [inkbooks(sent), pack_pages(file)])
	if flash == null or not flash.text.contains("Night Drive.inkbook"):
		fail("SEND says what it saved (%s)" % (flash.text if flash != null else "no toast"))
	app.store.create_page(app.store.find_book(nd.id), "Static")
	if not await click("SendBook"): return finish()
	if inkbooks(sent) != ["Night Drive.inkbook"] or pack_pages(file) != 3:
		fail("a second SEND replaces the file (now 3 pages): %s, %d" % [inkbooks(sent), pack_pages(file)])
	# right-click a book: Send is in its menu too
	DirAccess.remove_absolute(file)
	if not await click("Spine_Night Drive", MOUSE_BUTTON_RIGHT): return finish()
	var menu: PopupMenu = app.find_child("BookMenu", true, false)
	var send_id := -1
	if menu != null:
		for i in menu.item_count:
			if menu.get_item_text(i).begins_with("Send"):
				send_id = menu.get_item_id(i)
			if menu.get_item_text(i).contains("settings"):
				fail("the book menu says Edit book, not settings")
	if send_id < 0:
		fail("the right-click menu has Send")
	else:
		menu.id_pressed.emit(send_id)
		menu.hide()
		await frames(3)
		if not FileAccess.file_exists(file):
			fail("Send from the right-click menu writes the file")
	if not InkApp.import_start_dir().is_empty() and DirAccess.dir_exists_absolute(OS.get_system_dir(OS.SYSTEM_DIR_DOWNLOADS)) \
			and InkApp.import_start_dir() != OS.get_system_dir(OS.SYSTEM_DIR_DOWNLOADS):
		fail("IMPORT starts in Downloads when there is one (%s)" % InkApp.import_start_dir())

	# --- the book screen: the title takes its text's room; the drag hint shows with a note
	for sz in [Vector2i(1280, 800), Vector2i(640, 480)]:
		root.size = sz
		app.open_book(nd.id)
		await frames(5)
		var title: Label = app.find_child("BookTitle", true, false)
		var need := InkUI.pixel_font.get_string_size("NIGHT DRIVE", HORIZONTAL_ALIGNMENT_LEFT, -1, 16).x
		if title == null or title.size.x < need:
			fail("at %s the book title isn't clipped (%s of %d)" % [sz, title.size.x if title != null else -1.0, need])
		if app.find_child("DragHint", true, false) == null:
			fail("'Drag pages to reorder.' shows even though the book has a note")
		no_key_hints_in_buttons("a book at %s" % sz)
	root.size = Vector2i(1280, 800)

	# --- the page: FIND without CTRL+K text; one ghost hint at a time; slim rhyme panel
	app.open_page(nd.id, str(p1.id))
	await frames(5)
	no_key_hints_in_buttons("a page")
	var fb: Button = app.find_child("FindButton", true, false)
	if fb == null or fb.text != "FIND" or not fb.tooltip_text.contains("Ctrl+K"):
		fail("FIND's shortcut is in its tooltip (%s / %s)" % [fb.text if fb else "", fb.tooltip_text if fb else ""])
	var ed: InkLyricEdit = app.editor
	ed.grab_focus()
	ed.set_caret_line(0)
	ed.set_caret_column(0)
	await frames(3)
	ed.set_caret_line(3)   # the empty line under the chorus: rhymes "go" (line above)
	await frames(3)
	ed.set_caret_line(ed.get_line_count() - 1)
	ed.set_caret_column(ed.get_line(ed.get_line_count() - 1).length())
	await key(KEY_ENTER)
	await key(KEY_ENTER)
	await type_text("[Chorus")
	var tag_line := ed.get_caret_line()
	if not ed.repeats.has(tag_line) or ed.tag_suggestion().is_empty():
		fail("setup: '[Chorus' repeats the chorus and Tab can finish it (%s, '%s')" % [ed.repeats.keys(), ed.tag_suggestion()])
	elif ed.shows_repeat_hint(tag_line):
		fail("while Tab can finish '[Chorus', the 'repeats:' hint stays hidden (one hint at a time)")
	await key(KEY_TAB)
	var done_line := -1
	for i in ed.get_line_count():
		if ed.get_line(i) == "[Chorus]" and i > 0:
			done_line = i
	if done_line < 0 or not ed.shows_repeat_hint(done_line):
		fail("after Tab, the finished [Chorus] shows what it repeats (line %d)" % done_line)
	var side: Control = app.find_child("RhymeSide", true, false)
	ed.set_caret_line(0)
	ed.set_caret_column(0)
	ed.text = "\n\nhello there"
	await frames(2)
	ed.set_caret_line(0)
	ed.set_caret_column(0)
	InkPageScreen._refresh_rhymes(app)
	await frames(5)
	if side == null or not side.is_visible_in_tree():
		fail("the rhyme panel shows at 1280x800")
	elif side.size.y > 200:
		fail("no word at the cursor: the rhyme panel is a slim hint, not a whole column (%d)" % side.size.y)
	else:
		ed.set_caret_line(2)
		ed.set_caret_column(3)
		InkPageScreen._refresh_rhymes(app)
		await frames(5)
		if side.size.y < 400:
			fail("with a word, the rhyme panel fills the column again (%d)" % side.size.y)

	# --- Settings > LIBRARY FOLDER: CHANGE FOLDER... opens another folder; the old one is in RECENT
	app.show_shelf()
	await frames(3)
	app.settings_dialog()
	await frames(4)
	if not await click("ChangeFolder"): return finish()
	var picker: FileDialog = app.find_child("FilePicker", true, false)
	if picker == null or picker.file_mode != FileDialog.FILE_MODE_OPEN_DIR:
		return finish("CHANGE FOLDER opens a folder picker")
	picker.dir_selected.emit(dir2)
	await frames(5)
	if app.store.root != dir2 or app.screen != "shelf" or app.store.find_book(nd.id).size() > 0:
		fail("picking a folder opens that library on the shelf (%s)" % app.store.root)
	var recent: Array = InkApp._libraries().get("recent", [])
	if recent.slice(0, 2) != [dir2, dir]:
		fail("the library list remembers both, newest first: %s" % [recent])
	app.settings_dialog()
	await frames(4)
	var lib0 := find_button("Library0")
	if lib0 == null or not (lib0 as Button).text.contains("LIB ONE"):
		return finish("RECENT LIBRARIES lists the first library (%s)" % ((lib0 as Button).text if lib0 else "none"))
	if not await click("Library0"): return finish()
	if app.store.root != dir or app.store.find_book(nd.id).is_empty():
		fail("a recent library opens again with its books (%s)" % app.store.root)
	finish()


func finish(why: String = "") -> void:
	if not why.is_empty():
		fail(why)
	InkApp.export_dir_override = ""
	InkApp.libraries_file_override = ""
	print("INK_UX_FAIL" if failed else "INK_UX_PASS")
	quit(1 if failed else 0)
