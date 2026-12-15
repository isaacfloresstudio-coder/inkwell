extends SceneTree

## The shelf laid out like TapeDeck's library, and Tab finishing [Section] tags - real input.
## Shelf: click a book = select it (card shows its pages, screen stays SHELF); arrows move the
## selection; Enter / double-click / OPEN open it where you left off; a card row opens that page;
## the dashed + opens NEW BOOK; DELETE asks, then moves the book to .trash.
## Tab: "[ch" -> "[Chorus]", "[" after a verse -> "[Chorus]", "[v" -> "[Verse 2]", "[verse 3" ->
## "[Verse 3]", caret lands on the line below; Tab anywhere else still types a tab.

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


func click_at(p: Vector2, double := false, button := MOUSE_BUTTON_LEFT) -> void:
	for pressed in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = button
		e.pressed = pressed
		e.double_click = double and pressed
		e.position = p
		e.global_position = p
		root.push_input(e, true)
		await process_frame


func click(name_or_text: String, double := false) -> bool:
	for b in app.find_children("*", "BaseButton", true, false):
		if b.is_visible_in_tree() and not b.is_queued_for_deletion() and (b.name == name_or_text or (b is Button and b.text == name_or_text)):
			var p: Vector2 = b.get_global_rect().get_center()
			await click_at(p)
			if double:
				await click_at(p, true)
			await frames(3)
			return true
	fail("no visible button '%s'" % name_or_text)
	return false


func key(code: int) -> void:
	for pressed in [true, false]:
		var e := InputEventKey.new()
		e.keycode = code
		e.physical_keycode = code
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


func card_title() -> String:
	var t: Label = app.find_child("CardTitle", true, false)
	return t.text if t != null else ""


func run() -> void:
	var dir := OS.get_user_data_dir().path_join("shelf_test_%d" % Time.get_ticks_usec())
	var s := InkStore.new(dir)
	s.load_all()
	var nd := s.create_book("Night Drive", "lyrics", 0)
	var a := s.create_page(nd, "Streetlights")
	a.body = "[Verse 1]\nStreetlights hum"
	s.save_page(nd, a)
	var b := s.create_page(nd, "Mile Markers")
	b.body = "Counting the miles"
	s.save_page(nd, b)
	var gone := s.create_book("Old Ideas", "poems", 3)
	s.create_page(gone, "Draft")
	s.state.last_book = ""
	InkApp.root_override = dir
	app = load("res://scenes/app.tscn").instantiate()
	root.add_child(app)
	root.size = Vector2i(1280, 800)
	await frames(5)
	app.show_shelf()
	await frames(4)

	# --- shelf: same pieces as TapeDeck's library
	for n in ["Bookcase", "AddBook", "ShelfCard", "SavedIn", "OpenFolder", "Spine_Scratch", "Spine_Night Drive"]:
		if app.find_child(n, true, false) == null:
			fail("shelf has %s" % n)
	if app.find_child("PICK UP WHERE YOU LEFT OFF", true, false) != null:
		fail("old side panels are gone")
	if not await click("Spine_Night Drive"): return finish()
	if app.screen != "shelf" or card_title() != "NIGHT DRIVE":
		return finish("a click selects the book and shows its card (%s, '%s')" % [app.screen, card_title()])
	if app.find_child("CardPage_Streetlights", true, false) == null or app.find_child("CardPage_Mile Markers", true, false) == null:
		fail("the card lists the book's pages")
	await key(KEY_RIGHT)
	if card_title() != "OLD IDEAS":
		fail("Right picks the next book (%s)" % card_title())
	await key(KEY_LEFT)
	if card_title() != "NIGHT DRIVE":
		fail("Left picks the previous book (%s)" % card_title())

	# a card row opens that page; back on the shelf, Enter reopens it (where you left off)
	if not await click("CardPage_Mile Markers"): return finish()
	if app.screen != "page" or str(app.page.title) != "Mile Markers":
		return finish("a card row opens the page (%s)" % app.page.get("title", ""))
	app.show_shelf()
	await frames(4)
	if card_title() != "NIGHT DRIVE":
		fail("the shelf comes back with the same book selected")
	await key(KEY_ENTER)
	if app.screen != "page" or str(app.page.title) != "Mile Markers":
		fail("Enter opens the book where you left off (%s)" % app.page.get("title", ""))
	app.show_shelf()
	await frames(4)
	if not await click("Spine_Night Drive", true): return finish()
	if app.screen != "page" or str(app.page.title) != "Mile Markers":
		fail("double-clicking a book opens it (%s / %s)" % [app.screen, app.page.get("title", "")])
	app.show_shelf()
	await frames(4)
	if not await click("CardOpen"): return finish()
	if app.screen != "page":
		fail("OPEN opens the book")
	app.show_shelf()
	await frames(4)

	# + slot -> NEW BOOK dialog
	if not await click("AddBook"): return finish()
	if app.overlay == null or app.find_child("BookTitle", true, false) == null:
		fail("the dashed + opens NEW BOOK")
	app.close_overlay()
	await frames(2)

	# DELETE asks, then moves to .trash
	if not await click("Spine_Old Ideas"): return finish()
	if not await click("CardDelete"): return finish()
	if not await click("DELETE BOOK"): return finish()
	if not app.store.find_book(gone.id).is_empty() or app.find_child("Spine_Old Ideas", true, false) != null:
		fail("DELETE (confirmed) removes the book from the shelf")

	# --- Tab finishes section tags
	app.open_page(nd.id, a.id)
	await frames(4)
	var ed: InkLyricEdit = app.editor
	ed.grab_focus()
	ed.set_caret_line(ed.get_line_count() - 1)
	ed.set_caret_column(ed.get_line(ed.get_line_count() - 1).length())
	await key(KEY_ENTER)
	await type_text("[ch")
	if ed.tag_suggestion() != "Chorus":
		fail("'[ch' suggests Chorus (%s)" % ed.tag_suggestion())
	await key(KEY_TAB)
	var lines := ed.text.split("\n")
	if not lines.has("[Chorus]") or ed.text.contains("[ch\t") or ed.get_line(ed.get_caret_line()) != "":
		fail("Tab turns '[ch' into [Chorus] and goes to the line below (%s)" % ed.text.c_escape())
	if lines.find("[Chorus]") > 0 and lines[lines.find("[Chorus]") - 1] != "":
		fail("a blank line goes above the new tag")
	await type_text("Hold on")
	await key(KEY_ENTER)
	await type_text("[")
	if ed.tag_suggestion() != "Verse 2":
		fail("'[' after a chorus with one verse suggests Verse 2 (%s)" % ed.tag_suggestion())
	await key(KEY_TAB)
	if not ed.text.contains("[Verse 2]"):
		fail("Tab on '[' writes the suggested [Verse 2] (%s)" % ed.text.c_escape())
	await type_text("Second verse")
	await key(KEY_ENTER)
	await type_text("[")
	if ed.tag_suggestion() != "Chorus":
		fail("'[' after a verse suggests Chorus (%s)" % ed.tag_suggestion())
	await key(KEY_BACKSPACE)
	await type_text("[pre")
	if ed.tag_suggestion() != "Pre-Chorus":
		fail("'[pre' suggests Pre-Chorus (%s)" % ed.tag_suggestion())
	await key(KEY_BACKSPACE)
	await key(KEY_BACKSPACE)
	await key(KEY_BACKSPACE)
	await key(KEY_BACKSPACE)
	await type_text("[chorus x2")
	await key(KEY_TAB)
	if not ed.text.contains("[Chorus x2]"):
		fail("'[chorus x2' + Tab just closes it (%s)" % ed.text.c_escape())
	# Tab in ordinary words is still a tab
	await type_text("word")
	await key(KEY_TAB)
	if not ed.get_line(ed.get_caret_line()).contains("\t"):
		fail("Tab outside a tag still types a tab")
	finish()


func finish(why: String = "") -> void:
	if not why.is_empty():
		fail(why)
	print("INK_SHELF_FAIL" if failed else "INK_SHELF_PASS")
	quit(1 if failed else 0)
