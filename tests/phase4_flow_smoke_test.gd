extends SceneTree

## Phase 4 with real input: link a page to a TapeDeck song (from a test TapeDeck library), the
## link is in the page's front matter (what TapeDeck reads); writing activity -> PocketLog pack
## with numbers only (no text), pasted duplicates not counted, sandboxed inbox.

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
		if b.is_visible_in_tree() and not b.is_queued_for_deletion() and (b.name == name_or_text or (b is Button and (b.text == name_or_text or b.text.begins_with(name_or_text + "   ")))):
			for pressed in [true, false]:
				var e := InputEventMouseButton.new()
				e.button_index = MOUSE_BUTTON_LEFT
				e.pressed = pressed
				e.position = b.get_global_rect().get_center()
				e.global_position = e.position
				root.push_input(e, true)
				await process_frame
			await frames(2)
			return true
	fail("no visible button '%s'" % name_or_text)
	return false



## Opens the page's "..." menu with a real click and picks the item whose text starts with `text`.
func menu_pick(text: String) -> bool:
	if not await click("PageMenu"):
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

func key(code: int, unicode := 0) -> void:
	for pressed in [true, false]:
		var e := InputEventKey.new()
		e.keycode = code
		e.physical_keycode = code
		e.unicode = unicode if pressed else 0
		e.pressed = pressed
		root.push_input(e)
	await process_frame


func type_text(text: String, pace := 0.0) -> void:
	for ch in text:
		if pace > 0.0:
			await create_timer(pace).timeout
		if ch == "\n":
			await key(KEY_ENTER)
		else:
			await key(OS.find_keycode_from_string(ch.to_upper()) if ch != " " else KEY_SPACE, ch.unicode_at(0))
	await frames(2)


func run() -> void:
	var base := OS.get_user_data_dir().path_join("phase4_%d" % Time.get_ticks_usec())
	var td := base.path_join("TapeDeck Library")
	DirAccess.make_dir_recursive_absolute(td.path_join("Night Drive"))
	var song_id := InkStore.new_id()
	InkStore.write_atomic(td.path_join("Night Drive/book.json"), JSON.stringify({"format": 1, "id": InkStore.new_id(), "title": "Night Drive",
		"songs": [{"id": song_id, "title": "Streetlights", "folder": "Song 01"}, {"id": InkStore.new_id(), "title": "Static", "folder": "Song 02"}]}))
	var s := InkStore.new(base.path_join("InkWell"))
	s.load_all()
	var nd := s.create_book("Night Drive")
	var pg := s.create_page(nd, "Lights Draft")
	pg.body = "[Verse 1]\nalready here"
	s.save_page(nd, pg)
	s.touch_recent(nd.id, pg.id)

	InkApp.root_override = base.path_join("InkWell")
	InkApp.tapedeck_root_override = td
	app = load("res://scenes/app.tscn").instantiate()
	root.add_child(app)
	await frames(4)

	# --- link to TapeDeck
	if not await menu_pick("TapeDeck"): return finish()
	if not await click("Song_Streetlights"): return finish()
	await frames(3)
	var text := InkStore.read_text(s.page_path(nd, s.page_entry(nd, pg.id)))
	if not text.contains("tapedeck: " + song_id) or not text.contains("tapedeck_song: Night Drive / Streetlights"):
		fail("the link is saved in the page's front matter (what TapeDeck reads): %s" % text.left(220))
	if not InkStore._parse_page(text).body == "[Verse 1]\nalready here":
		fail("linking leaves the lyrics alone")
	if not await menu_pick("TapeDeck - linked"): return finish()
	if not await click("UNLINK"): return finish()
	await frames(2)
	if InkStore.read_text(s.page_path(nd, s.page_entry(nd, pg.id))).contains("tapedeck:"):
		fail("UNLINK removes the link")

	# --- writing activity
	app.editor.set_caret_line(1)
	app.editor.set_caret_column(app.editor.get_line(1).length())
	await type_text("\nfive new words right here", 0.04)   # about 1 s of typing
	app.editor.insert_text_at_caret("\nfive new words right here")   # a pasted duplicate line
	await create_timer(0.6).timeout
	var totals := app.activity.totals()
	var today := Time.get_date_string_from_system()
	var lyr: Dictionary = totals.get(today, {}).get("lyrics", {})
	if int(lyr.get("words_added", -1)) != 5:
		fail("words added = 5 (duplicate line counted once, existing line not counted): %s" % lyr)
	if float(lyr.get("minutes", 0.0)) <= 0.0:
		fail("typing minutes recorded: %s" % lyr)
	# deleting the new line lowers it again
	app.editor.text = "[Verse 1]\nalready here"
	app.mark_dirty()
	app.save_now()
	if int(app.activity.totals()[today].lyrics.words_added) != 0:
		fail("deleting what you wrote lowers the count")
	app.editor.text = "[Verse 1]\nalready here\nkept line of four"
	app.mark_dirty()
	app.save_now()

	# --- pack: written on leaving to the shelf, sandboxed, numbers only
	await key(KEY_ESCAPE)
	await key(KEY_ESCAPE)
	await frames(3)
	var pack_path := base.path_join("InkWell/.pocketlog-inbox/InkWell.plpack")
	var pack = JSON.parse_string(InkStore.read_text(pack_path))
	if not pack is Dictionary:
		return finish("pack written to the sandboxed inbox (test libraries never touch Documents)")
	if pack.format != "pocketlog.activity" or int(pack.version) != 1 or pack.records.size() != 1:
		fail("pack format v1 with one record: %s" % pack)
	else:
		var r: Dictionary = pack.records[0]
		if r.kind != "writing_session" or r.discipline != "lyrics" or r.date != today or int(r.payload.words_added) != 4 or r.id.length() != 36:
			fail("record: %s" % r)
		if JSON.stringify(pack).contains("already here") or JSON.stringify(pack).contains("kept line"):
			fail("the pack never contains the writing itself")
	var first_id: String = pack.records[0].id if pack is Dictionary and pack.records.size() > 0 else ""
	app.share_activity()
	var again = JSON.parse_string(InkStore.read_text(pack_path))
	if again.records[0].id != first_id:
		fail("record ids are stable across exports (PocketLog's import stays idempotent)")
	if DirAccess.dir_exists_absolute(InkActivity.default_inbox().path_join("x")) or FileAccess.file_exists(InkActivity.default_inbox().path_join("InkWell.plpack")) and FileAccess.get_modified_time(InkActivity.default_inbox().path_join("InkWell.plpack")) > Time.get_unix_time_from_system() - 120:
		fail("the real Documents\\PocketLog Inbox was written by a test")
	finish()


func finish(why: String = "") -> void:
	if not why.is_empty():
		fail(why)
	print("INK_PHASE4_FAIL" if failed else "INK_PHASE4_PASS")
	quit(1 if failed else 0)
