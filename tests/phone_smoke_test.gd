extends SceneTree

## Phone layout (AppPhone.simulate - the same code paths as the Android build, at a phone's
## 400 x 860 logical size): no screen or dialog runs off the right edge, everything tapped is at
## least 44 px, the back gesture steps back, and on the phone OPEN FOLDER, the display-size
## setting, Ctrl wording and desktop-only actions are hidden. Real taps for SEND, the empty-shelf
## IMPORT and the page actions MORE lists directly.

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


## Every visible control ends inside the window (deepest offenders only), and every visible
## button is a big enough tap target.
func fits(where: String) -> void:
	await frames(4)
	var vw: float = root.get_visible_rect().size.x
	var out: Array = []
	_walk(app, vw, out)
	if not out.is_empty():
		fail("%s fits a phone: %s" % [where, ", ".join(out.slice(0, 4))])
	var small: Array = []
	for b in app.find_children("*", "BaseButton", true, false):
		if b.is_visible_in_tree() and not b.is_queued_for_deletion() and (b.size.y < InkUI.TOUCH - 0.5 or b.size.x < InkUI.TOUCH - 0.5):
			small.append("%s %s (%dx%d)" % [b.name, (b as Button).text if b is Button else "", b.size.x, b.size.y])
	if not small.is_empty():
		fail("%s: tap targets are at least 44 px: %s" % [where, ", ".join(small.slice(0, 5))])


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


func node(n: String) -> Control:
	for c in app.find_children(n, "Control", true, false):
		if c.is_visible_in_tree() and not c.is_queued_for_deletion():
			return c
	return null


## Real tap on the top bar's MORE, then the item with this text (popup items aren't nodes, so the
## pick itself goes through id_pressed, like the menu tests on desktop). Returns the item texts.
func more_pick(text: String) -> Array:
	var more := node("TopMore")
	if more == null:
		fail("MORE is on the top bar")
		return []
	await tap(more)
	var menu: PopupMenu = null
	for c in more.get_children():
		if c is PopupMenu:
			menu = c
	var items: Array = []
	for i in menu.item_count:
		items.append(menu.get_item_text(i))
	if not menu.visible:
		fail("tapping MORE opens its menu")
	for i in menu.item_count:
		if menu.get_item_text(i).begins_with(text) and not text.is_empty():
			menu.id_pressed.emit(menu.get_item_id(i))
			menu.hide()
			await frames(4)
			return items
	menu.hide()
	if not text.is_empty():
		fail("MORE lists '%s': %s" % [text, items])
	return items


func dialog_fits(where: String, open: Callable) -> void:
	open.call()
	await fits(where)
	app.close_overlay()
	await frames(2)


func run() -> void:
	var dir := OS.get_user_data_dir().path_join("phone_test")
	if DirAccess.dir_exists_absolute(dir):
		OS.move_to_trash(dir)
	var sent := OS.get_user_data_dir().path_join("phone_sent")
	if DirAccess.dir_exists_absolute(sent):
		OS.move_to_trash(sent)
	InkApp.root_override = dir
	InkApp.export_dir_override = sent
	InkApp.tapedeck_root_override = dir.path_join("no-tapedeck")   # never the real TapeDeck library
	DirAccess.make_dir_recursive_absolute(InkApp.tapedeck_root_override)
	InkSync.user_dir_override = OS.get_user_data_dir().path_join("phone_test_sync")   # never the real pair files
	InkSync.discovery_port_override = 48000 + randi() % 900   # ... and no broadcast on the real Wi-Fi
	InkSync.discovery_targets = ["127.0.0.1"]
	AppPhone.simulate = true
	root.size = Vector2i(400, 860)
	app = preload("res://scenes/app.tscn").instantiate()
	app.scale_forced = 1.0
	app.forced_size = Vector2(400, 860)
	root.add_child(app)
	await frames(6)
	if root.get_visible_rect().size.x > 420:
		fail("the test window is phone-sized (%s)" % root.get_visible_rect().size)
	var font: Font = app.theme.get_font("font", "PopupMenu") if app.theme.has_font("font", "PopupMenu") else app.theme.default_font
	var row_h: float = font.get_height(app.theme.get_font_size("font_size", "PopupMenu")) + app.theme.get_constant("v_separation", "PopupMenu")
	if row_h < InkUI.TOUCH:
		fail("menu rows are at least 44 px on a phone (%d)" % row_h)

	# --- empty shelf: the first-run hint, phone wording, IMPORT right there
	await fits("the empty shelf")
	var hint: Label = node("FirstRunText")
	if hint == null:
		fail("an empty shelf says how to start")
	elif hint.text.contains("Ctrl"):
		fail("no Ctrl wording on a phone: %s" % hint.text)
	var hint_import := node("HintImport")
	if hint_import == null:
		fail("IMPORT is right under the empty shelf on a phone")
	else:
		await tap(hint_import)
		var picker: FileDialog = app.find_child("FilePicker", true, false)
		if picker == null:
			fail("IMPORT (under the empty shelf) opens the file picker")
		else:
			if not picker.current_dir.replace("\\", "/").to_lower().ends_with(InkApp.import_start_dir().replace("\\", "/").to_lower().trim_suffix("/")):
				fail("IMPORT starts in %s (got %s)" % [InkApp.import_start_dir(), picker.current_dir])
			picker.queue_free()
			await frames(2)
	if app.find_children("*", "Button", true, false).any(func(b): return b.is_visible_in_tree() and str(b.text).begins_with("OPEN FOLDER")):
		fail("no OPEN FOLDER on a phone")

	# --- every dialog fits 400 px
	app.settings_dialog()
	await fits("settings")
	if app.find_children("Setting_ui_scale*", "Button", true, false).any(func(b): return b.is_visible_in_tree()):
		fail("no display-size choice on a phone (it always fits the screen)")
	if node("ChangeFolder") != null:
		fail("no CHANGE FOLDER on a phone (one library, chosen at first start)")
	app.close_overlay()
	await dialog_fits("the new-book dialog", func(): app.book_dialog({}))
	await dialog_fits("licenses", app.licenses_dialog)
	app.find_dialog()
	await fits("the find box")
	for r in app.find_children("*", "RichTextLabel", true, false) + app.find_children("*", "Label", true, false):
		if r.is_visible_in_tree() and ((r is Label and r.text.contains("Ctrl")) or (r is RichTextLabel and r.text.contains("sidebar"))):
			fail("the find box on a phone has no Ctrl hints or sidebar action (%s)" % r.text)
	app.close_overlay()
	# a lyrics book with a long page, its page, history, and the journal
	var book: Dictionary = app.store.create_book("Night Drive", "lyrics", 2, "Album, winter")
	var pg: Dictionary = app.store.create_page(book, "Streetlights on the long road home tonight")
	pg.body = "[Verse 1]\nStreetlights hum like they know my name and every window holds a different flame\nCarry the words"
	app.store.save_page(book, pg)
	app.store.create_book("Summer EP", "lyrics", 4, "")
	await dialog_fits("EDIT BOOK", func(): app.book_dialog(app.store.find_book(book.id)))
	app.book_dialog(app.store.find_book(book.id))
	await frames(3)
	var dlg_labels: Array = app.overlay.find_children("*", "Label", true, false).map(func(l): return l.text)
	var dlg_buttons: Array = app.overlay.find_children("*", "Button", true, false).map(func(b): return b.text)
	if not dlg_labels.has("EDIT BOOK") or dlg_buttons.any(func(t): return t.contains("DELETE") or t.contains("EXPORT")):
		fail("EDIT BOOK: that title, no DELETE / EXPORT (%s, %s)" % [dlg_labels.slice(0, 2), dlg_buttons])
	app.close_overlay()
	await dialog_fits("delete book", func(): app.delete_book_dialog(app.store.find_book(book.id)))

	# --- SEND from the shelf (folded into MORE on a phone): one file in Download, a toast says so
	app.shelf_book = book.id
	app.show_shelf()
	await fits("the shelf")
	if node("FirstRunHint") != null:
		fail("the first-run hint goes once there are books")
	await more_pick("SEND")
	var file := sent.path_join("Night Drive.inkbook")
	var flash: Label = app.find_child("Flash", true, false)
	if not FileAccess.file_exists(file):
		fail("SEND writes Night Drive.inkbook")
	elif flash == null or not flash.text.begins_with("Saved to") or not flash.text.ends_with("Night Drive.inkbook"):
		fail("SEND says where the file went (%s)" % (flash.text if flash != null else "no toast"))

	app.open_book(book.id)
	await fits("a book")
	var bt: Label = node("BookTitle")
	if bt == null or bt.size.x < InkUI.pixel_font.get_string_size("NIGHT DRIVE", HORIZONTAL_ALIGNMENT_LEFT, -1, 16).x:
		fail("the book title isn't clipped on a phone (%s)" % (bt.size.x if bt != null else -1.0))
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
		app.editor.set_caret_column(10)
		await tap(app.find_child("RhymesButton", true, false))
		await frames(4)
		var rs: Control = app.find_child("RhymeSide", true, false)
		if rs == null or not rs.is_visible_in_tree():
			fail("RHYMES opens the rhyme sheet")
		else:
			await fits("the rhyme sheet")
			if app.editor.size.y < 120:
				fail("the page keeps room beside the rhyme sheet (%d)" % app.editor.size.y)
	# the status square: 44 px to tap, a tap still cycles the status
	var before := str(app.page.get("status", ""))
	await tap(node("StatusDot"))
	if str(app.page.get("status", "")) == before:
		fail("tapping the status square cycles the status")
	await dialog_fits("delete page", app.delete_page_dialog)
	await dialog_fits("the TapeDeck link", app.tapedeck_dialog)

	# --- MORE lists the page actions directly (one menu, not MORE > PAGE > ...)
	var items := await more_pick("Status: Done")
	for want in ["FIND", "History", "TapeDeck", "Status: Idea", "Move to book", "Delete page"]:
		if not items.any(func(t): return str(t).begins_with(want)):
			fail("MORE on a phone page lists '%s' directly: %s" % [want, items])
	if items.has("PAGE"):
		fail("no PAGE item that opens a second menu: %s" % [items])
	if items.has("Focus"):
		fail("no desktop-only Focus on a phone")
	if str(app.page.get("status", "")) != "done":
		fail("Status: Done from MORE sets the status (%s)" % app.page.get("status", ""))
	await more_pick("History")
	if app.screen != "history":
		fail("History from MORE opens the page's history (%s)" % app.screen)
	await fits("history")
	app.notification(Node.NOTIFICATION_WM_GO_BACK_REQUEST)
	await frames(3)
	if app.screen != "page":
		fail("back from history goes to the page (%s)" % app.screen)
	await more_pick("Delete page")
	if app.overlay == null or not app.overlay.find_children("*", "Button", true, false).any(func(b): return b.text == "DELETE PAGE"):
		fail("Delete page from MORE asks first")
	app.close_overlay()
	await frames(2)
	app.notification(Node.NOTIFICATION_WM_GO_BACK_REQUEST)
	await frames(3)
	if app.screen != "book":
		fail("back from a page goes to its book (%s)" % app.screen)

	# --- the journal: calendar across the width, the entries below it, TODAY on the bar
	var journal: Dictionary = app.store.create_book("Journal", "journal", 0, "")
	app.open_book(journal.id)
	await fits("the journal calendar")
	var today_btn := node("TodayButton")
	if today_btn == null:
		fail("TODAY is on the journal's top bar on a phone (not only in MORE)")
	var entries := node("JournalEntries")
	if entries == null or entries.size.y < 200:
		fail("the journal's entry list fills the height under the calendar (%s)" % (entries.size if entries != null else "missing"))
	var day := node("Day_" + Time.get_date_string_from_system())
	if day == null or day.size.x * 7.0 < root.get_visible_rect().size.x * 0.75:
		fail("calendar days share the phone's width (%s)" % (day.size if day != null else "missing"))
	if today_btn != null:
		await tap(today_btn)
		if app.screen != "page" or str(app.page.title) != Time.get_date_string_from_system():
			fail("TODAY opens today's entry (%s)" % app.page.get("title", ""))

	# --- Wi-Fi sync: SYNC on the shelf bar, every sync dialog and a conflict copy's banner fit
	app.show_shelf()
	await frames(3)
	var sync_btn := node("ShelfSync")
	if sync_btn == null or not sync_btn.is_visible_in_tree():
		fail("SYNC is on the phone shelf's top bar (not only in MORE)")
	await dialog_fits("the pairing screen", app.sync.pair_dialog)
	await dialog_fits("the code dialog", func(): app.sync.code_dialog({"ip": "192.168.1.20", "port": 47811, "name": "PC"}))
	await dialog_fits("the first-sync choice", func(): app.sync.first_sync_dialog(SyncPlan.MODE_COMBINE))
	await dialog_fits("sync progress", func(): app.sync.progress_overlay())
	await dialog_fits("a sync error", func(): app.sync.result_dialog({"ok": false, "error": "unreachable", "message": app.sync.client.message_for("unreachable")}))
	var songs: Dictionary = app.store.create_book("Songs", "lyrics", 0, "")
	var orig := app.store.create_page(songs, "Night Drive")
	var copy_rel := "Songs/Night Drive (conflict PC 2026-12-22).md"
	var ad := SyncAdapterInkWell.new()
	SyncManifest.write_bytes_atomic(app.store.root.path_join(copy_rel), ad.conflict_copy_bytes(copy_rel, InkStore.read_text(app.store.page_path(songs, orig)).to_utf8_buffer()))
	ad.register_conflict_copy(app.store.root, copy_rel, "Songs/Night Drive.md")
	app.reload_from_disk([copy_rel])
	await frames(2)
	await dialog_fits("the sync result with conflict copies", func(): app.sync.result_dialog({"ok": true, "message": "SYNCED: 1 up, 2 down", "notice": ad.conflict_notice(1), "changed": [copy_rel]}))
	var cs: Dictionary = app.store.find_book(songs.id)
	app.open_page(cs.id, str(cs.pages[1].id))
	await fits("a conflict copy with its banner")
	if node("ConflictBar") == null:
		fail("a conflict copy shows its KEEP / DELETE banner")

	InkApp.export_dir_override = ""
	AppPhone.simulate = false
	print("PHONE_FAIL" if failed else "PHONE_PASS")
	quit(1 if failed else 0)
