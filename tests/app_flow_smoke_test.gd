extends SceneTree

## End-to-end with real input (mouse clicks + typed keys pushed into the viewport):
## new book -> Ctrl+N page -> type title + lyrics -> autosave -> status -> back -> Ctrl+K jump ->
## caret restored -> Ctrl+J scratch -> delete page to .trash -> everything still on disk.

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


func click_at(pos: Vector2, button := MOUSE_BUTTON_LEFT) -> void:
	for pressed in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = button
		e.pressed = pressed
		e.position = pos
		e.global_position = pos
		root.push_input(e, true)
		await process_frame
	await frames(2)


func click_node(node_name: String) -> bool:
	var n: Control = app.find_child(node_name, true, false)
	if n == null or not n.is_visible_in_tree():
		fail("no visible %s" % node_name)
		return false
	await click_at(n.get_global_rect().get_center())
	await frames(2)
	return true


func click(text: String) -> bool:
	for b in visible_buttons():
		if b is Button and (b.text == text or b.text.begins_with(text + "   ")):
			await click_at(b.get_global_rect().get_center())
			return true
	fail("no visible button '%s' (have: %s)" % [text, visible_buttons().map(func(b): return b.text if b is Button else b.name)])
	return false



## Opens the page's "..." menu with a real click and picks the item whose text starts with `text`.
func menu_pick(text: String) -> bool:
	if not await click_node("PageMenu"):
		return false
	var menu: PopupMenu = app.find_child("PageMenuPopup", true, false)
	for i in menu.item_count:
		if menu.get_item_text(i).begins_with(text):
			var id := menu.get_item_id(i)
			menu.hide()
			menu.id_pressed.emit(id)
			await frames(3)
			return true
	fail("no '%s' in the page menu" % text)
	return false

func key(code: int, ctrl := false, unicode := 0) -> void:
	for pressed in [true, false]:
		var e := InputEventKey.new()
		e.keycode = code
		e.physical_keycode = code
		e.unicode = unicode if pressed else 0
		e.ctrl_pressed = ctrl
		e.pressed = pressed
		root.push_input(e)
	await process_frame


func type_text(text: String) -> void:
	for ch in text:
		if ch == "\n":
			await key(KEY_ENTER)
		else:
			var code := OS.find_keycode_from_string(ch.to_upper()) if ch != " " else KEY_SPACE
			await key(code, false, ch.unicode_at(0))
	await frames(2)


func run() -> void:
	root_dir = OS.get_user_data_dir().path_join("app_flow_%d" % Time.get_ticks_usec())
	InkApp.root_override = root_dir
	app = load("res://scenes/app.tscn").instantiate()
	root.add_child(app)
	await frames(4)
	if app.screen != "shelf":
		return finish("fresh library opens on the shelf (got %s)" % app.screen)

	# New book through the dialog
	if not await click_node("AddBook"): return finish()   # the dashed + after the last book
	await type_text("Night Drive")
	await key(KEY_ENTER)
	await frames(3)
	var book := app.current_book()
	if app.screen != "book" or str(book.get("title", "")) != "Night Drive":
		return finish("+ BOOK -> typed title -> Enter opens the new book (screen %s)" % app.screen)

	# Ctrl+N -> page with the title selected; type it, Enter -> editor
	await key(KEY_N, true)
	await frames(3)
	if app.screen != "page" or not app.title_edit.has_focus():
		return finish("Ctrl+N opens a new page with the title focused")
	await type_text("Streetlights")
	await key(KEY_ENTER)
	await frames(3)
	if not app.editor.has_focus():
		fail("Enter in the title moves to the page")
	if not FileAccess.file_exists(str(book.folder).path_join("Streetlights.md")):
		fail("title rename saved the file as Streetlights.md: %s" % DirAccess.get_files_at(str(book.folder)))

	await type_text("[Verse]\nhello name\nevery flame")
	if app.editor.get_line_gutter_text(1, InkLyricEdit.GUTTER_SYL) != "3":
		fail("syllable gutter 'hello name' = 3, got '%s'" % app.editor.get_line_gutter_text(1, 0))
	if app.editor.get_line_gutter_text(2, InkLyricEdit.GUTTER_SYL) != "3-4":
		fail("'every flame' sung short = 3-4, got '%s'" % app.editor.get_line_gutter_text(2, 0))
	if app.editor.get_line_gutter_text(1, 1) != "A" or app.editor.get_line_gutter_text(2, 1) != "A":
		fail("name / flame both rhyme A")
	var rhyme_words: Array = app.rhyme_box.find_children("*", "Button", true, false).map(func(b): return b.text)
	if not "blame" in rhyme_words:
		fail("rhyme panel shows rhymes for 'flame' (got %s)" % rhyme_words.slice(0, 8))
	await create_timer(0.7).timeout
	var text := InkStore.read_text(str(book.folder).path_join("Streetlights.md"))
	if not text.contains("[Verse]\nhello name\nevery flame"):
		fail("autosave wrote the lyrics: %s" % text.right(60))
	if app.saved_label.text != "SAVED":
		fail("status shows SAVED")

	# Insert a rhyme by clicking it
	await key(KEY_ENTER)
	await frames(2)
	for b in visible_buttons():
		if b is Button and b.text == "blame" and not root.get_visible_rect().encloses(b.get_global_rect()):
			fail("rhyme buttons fit inside a %s window: %s" % [root.size, b.get_global_rect()])
	if not await click("blame"): return finish()
	if not app.editor.text.ends_with("\nblame"):
		fail("clicking a rhyme inserts it at the caret: %s" % JSON.stringify(app.editor.text.right(40)))

	# Status dot IDEA -> DRAFT (click), then DONE from the ... menu
	if not await click_node("StatusDot"): return finish()
	await frames(2)
	if not InkStore.read_text(str(book.folder).path_join("Streetlights.md")).contains("status: draft"):
		fail("status dot saves 'draft'")
	if not await menu_pick("Status: Done"): return finish()
	if not InkStore.read_text(str(book.folder).path_join("Streetlights.md")).contains("status: done"):
		fail("... > Status: Done saves 'done'")
	await click_node("StatusDot")   # done -> idea
	await click_node("StatusDot")   # idea -> draft (as before)

	# --- Phase 2: sections, repeats, spelling, settings -------------------------------
	app.editor.set_caret_line(app.editor.get_line_count() - 1)
	app.editor.set_caret_column(app.editor.get_line(app.editor.get_line_count() - 1).length())
	await key(KEY_3, true)
	await frames(2)
	if not app.editor.text.ends_with("blame\n\n[Chorus]\n"):
		fail("Ctrl+3 puts [Chorus] on its own line after a blank line: %s" % JSON.stringify(app.editor.text.right(30)))
	await type_text("helo there")
	await frames(2)
	var chorus_line := app.editor.get_caret_line()
	if not app.editor.misspelled.has(chorus_line):
		fail("'helo' is marked misspelled")
	await key(KEY_ENTER)
	await key(KEY_3, true)
	await frames(3)
	var tag2 := app.editor.get_caret_line() - 1
	if app.editor.get_line(tag2) != "[Chorus]" or not app.editor.repeats.has(tag2) or app.editor.repeats[tag2] != PackedStringArray(["helo there"]):
		fail("an empty second [Chorus] repeats the first: %s" % app.editor.repeats)
	# right-click the typo -> suggestions -> pick 'hello'
	var r := app.editor.get_rect_at_line_column(chorus_line, 1)
	await click_at(app.editor.get_global_rect().position + Vector2(r.position) + Vector2(4, r.size.y / 2.0), MOUSE_BUTTON_RIGHT)
	await frames(2)
	var menu := app.editor.get_menu()
	var items: Array = []
	for i in menu.item_count:
		items.append(menu.get_item_text(i))
	if not menu.visible or not "hello" in items or not items.any(func(t): return t.begins_with("Add \"helo\"")):
		fail("right-click a red word shows suggestions + Add to dictionary: %s" % [items])
	else:
		menu.id_pressed.emit(menu.get_item_id(items.find("hello")))
		menu.hide()
		await frames(2)
		if app.editor.get_line(chorus_line) != "hello there" or app.editor.misspelled.has(chorus_line):
			fail("picking a suggestion fixes the word: %s" % app.editor.get_line(chorus_line))
		if app.editor.repeats.get(tag2, PackedStringArray()) != PackedStringArray(["hello there"]):
			fail("the repeat follows the edited chorus")
	# Ctrl+1 numbers verses
	app.editor.set_caret_line(app.editor.get_line_count() - 1)
	await key(KEY_1, true)
	await frames(2)
	if not app.editor.text.contains("\n[Verse 2]\n"):
		fail("Ctrl+1 after [Verse] gives [Verse 2]: %s" % JSON.stringify(app.editor.text.right(40)))
	# Settings: typewriter font applies now and persists
	await key(KEY_COMMA, true)
	await frames(2)
	if not await click("TYPEWRITER"): return finish()
	await key(KEY_ESCAPE)
	await frames(2)
	if app.editor.get_theme_font("font").resource_path != InkUI.WRITE_FONTS.typewriter[1]:
		fail("typewriter font applied to the page")
	if not InkStore.read_text(root_dir.path_join(".inkwell/state.json")).contains("\"font\": \"typewriter\""):
		fail("font setting saved")
	await create_timer(0.6).timeout

	# Esc -> book (row visible) -> shelf
	await key(KEY_ESCAPE)
	await frames(3)
	if app.screen != "book" or app.find_children("Page_Streetlights", "", true, false).is_empty():
		fail("Esc returns to the book listing the page")
	await key(KEY_ESCAPE)
	await frames(3)
	if app.screen != "shelf":
		fail("Esc again returns to the shelf")

	# Ctrl+K jump, caret restored at the end of the text
	await key(KEY_K, true)
	await frames(2)
	await type_text("street")
	await key(KEY_ENTER)
	await frames(4)
	if app.screen != "page" or str(app.page.title) != "Streetlights":
		return finish("Ctrl+K 'street' Enter opens Streetlights")
	if app.editor.get_caret_line() != app.editor.get_line_count() - 1:
		fail("caret restored to where you left it (last line): %d" % app.editor.get_caret_line())
	if app.editor.get_theme_font("font").resource_path != InkUI.WRITE_FONTS.typewriter[1]:
		fail("font setting survives reopening the page")

	if app.rhyme_box.get_meta("word", "x") != "":
		fail("under a fresh [Verse 2] tag the rhyme panel has nothing to rhyme yet")
	var there := Array(app.editor.text.split("\n")).find("hello there")
	app.editor.set_caret_line(there)
	app.editor.set_caret_column(11)
	await frames(2)
	if app.rhyme_box.get_meta("word", "") != "there":
		fail("rhyme panel follows the caret (shows '%s')" % app.rhyme_box.get_meta("word", ""))

	# Ctrl+J -> Scratch
	await key(KEY_J, true)
	await frames(3)
	if str(app.current_book().get("id", "")) != InkStore.SCRAPS_ID:
		fail("Ctrl+J opens Scratch")
	await type_text("a hook")
	await key(KEY_S, true)
	if not InkStore.read_text(str(app.current_book().folder).path_join("Scratch.md")).contains("a hook"):
		fail("Ctrl+S saves Scratch")

	# Delete a page: two clicks, file moves to .trash
	app.open_page(book.id, book.pages[0].id)
	await frames(3)
	if not await menu_pick("Delete page"): return finish()
	if not await click("DELETE PAGE"): return finish()
	await frames(3)
	if app.screen != "book" or not book.pages.is_empty():
		fail("delete returns to the (now empty) book")
	if DirAccess.get_files_at(root_dir.path_join(".trash/Night Drive")).size() != 1:
		fail("deleted page is in .trash")

	# Reload from disk: books + Scratch text survive
	var again := InkStore.new(root_dir)
	again.load_all()
	if again.books.map(func(b): return b.title) != ["Scratch", "Night Drive"]:
		fail("shelf on disk: %s" % again.books.map(func(b): return b.title))
	finish()


func finish(why: String = "") -> void:
	if not why.is_empty():
		fail(why)
	print("INK_APP_FLOW_FAIL" if failed else "INK_APP_FLOW_PASS")
	quit(1 if failed else 0)
