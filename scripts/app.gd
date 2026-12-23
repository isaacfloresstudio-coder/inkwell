class_name InkApp
extends Control

## InkWell main window: SHELF -> BOOK -> PAGE with a sidebar of books/pages on book and page
## screens (Ctrl+\\), the New/Edit Book dialog and the Ctrl+K find box.
## Opens on the page you were last writing. Saves automatically (0.4 s after typing stops, and
## whenever you leave a page, the window loses focus or closes).
##
## Shortcuts: Ctrl+N new page (in the open book, else the last book), Ctrl+K find anything,
## Ctrl+J jot in Scratch, Ctrl+R rhyme panel, Ctrl+1..5 section tags, Ctrl+, settings,
## Ctrl+H page history, Ctrl+Shift+F search every book, F11 focus mode, Esc back, Ctrl+S save now.
## Opening an .inkbook file with InkWell imports it.
## Dev args (after --): --ink-root=<dir>  --screen=shelf|book|page|newbook|jump|settings|settings-sync|focus  --shot=<png>
##   --sync-local (sync only on 127.0.0.1, any free port: screenshots)  --sync-user=<dir> (pair files there, not user://)

const SAVE_DELAY := 0.4
const SNAPSHOT_EVERY_MS := 10 * 60 * 1000
const UPDATE_REPO := "inkwell"   # GitHub repo checked by Settings > ABOUT > UPDATES
const DEFAULT_SETTINGS := {"check_updates": false, "font": "sans", "size": 20, "spellcheck": true, "pocketlog": true, "ui_scale": 0.0, "sidebar": true}
## Display sizes offered (0 = AUTO: follow Windows' display scaling, e.g. 200% on a 4K/QHD+ laptop).
const UI_SCALES := [1.0, 1.25, 1.5, 1.75, 2.0, 2.5, 3.0]
const BASE_SIZE := Vector2(1280, 800)   # logical window size at 100%
const MIN_SIZE := Vector2(640, 480)    # small enough to snap InkWell to half a 200% screen
## Tests set this before adding the app so it never touches the real Documents/InkWell.
static var root_override := ""
static var tapedeck_root_override := ""   # tests: a TapeDeck library folder
static var inbox_override := ""           # tests: where the PocketLog pack is written
static var export_dir_override := ""      # tests: where SEND writes the .inkbook

var store: InkStore
var words := InkWords.new()
var screen := "shelf"
var book_id := ""
var page: Dictionary = {}      # the open page (InkStore.load_page) while screen == "page"
var dirty := false
var focus_writing := false
var show_rhymes := true
var delete_armed := ""         # "page" / "book" while a delete waits for its second click
var drag_page := ""
var shelf_book := ""           # the book selected on the shelf (its card shows on the right)
var shelf_card: VBoxContainer  # the shelf's card holder while screen == "shelf"
var last_snapshot_ms := 0
var activity: InkActivity
var typing_seconds := 0.0      # since the last save (gaps over 60 s don't count)
var last_key_ms := 0
var saved_body := ""           # page text as of the last save (activity "before")
var journal_month := ""       # "yyyy-mm" shown in a journal book's calendar

var save_timer := Timer.new()
var root_box: VBoxContainer
var overlay: Control
var editor: InkLyricEdit
var title_edit: LineEdit
var rhyme_box: VBoxContainer
var status_label: Label
var saved_label: Label
var ui_scale := 1.0
var scale_forced := 0.0        # --ui-scale=<f> (screenshots/tests)
var forced_size := BASE_SIZE   # --size=<w>x<h> logical window size with --ui-scale
var shooting := false         # --shot: never go full screen (the window stays off-screen)
var dev_root := false          # a test / sample library (root_override or --ink-root): never the real inbox or library list
var sync: InkSync              # Wi-Fi sync with the phone / the PC (scripts/app_sync.gd)
var _rebuild_pending := false  # a sync changed files while a dialog was open: rebuild once it closes


func _ready() -> void:
	if AppPhone.is_phone():
		get_tree().node_added.connect(func(n: Node): _touch_scroll_through.call_deferred(n))
	InkUI.init_fonts()
	theme = Theme.new()
	theme.default_font = InkUI.body_font
	InkUI.style_menus(theme)
	get_window().title = "InkWell"
	get_tree().set_auto_accept_quit(false)
	var bg := ColorRect.new()
	bg.color = InkUI.WOOD_DARK
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	root_box = InkUI.vbox(0)
	root_box.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(root_box)
	save_timer.one_shot = true
	save_timer.wait_time = SAVE_DELAY
	save_timer.timeout.connect(save_now)
	add_child(save_timer)

	var root_dir := root_override if not root_override.is_empty() else last_library()
	dev_root = not root_override.is_empty()
	var start := ""
	var shot := ""
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--ink-root="):
			root_dir = a.trim_prefix("--ink-root=")
			dev_root = true
		elif a.begins_with("--tapedeck-root="):
			tapedeck_root_override = a.trim_prefix("--tapedeck-root=")
		elif a.begins_with("--screen="):
			start = a.trim_prefix("--screen=")
		elif a.begins_with("--shot="):
			shot = a.trim_prefix("--shot=")
		elif a == "--phone":
			AppPhone.simulate = true
		elif a.begins_with("--ui-scale="):
			scale_forced = a.trim_prefix("--ui-scale=").to_float()
		elif a.begins_with("--size="):
			var wh := a.trim_prefix("--size=").split("x")
			forced_size = Vector2(wh[0].to_float(), wh[1].to_float())
		elif a == "--sync-local":
			InkSync.bind_override = "127.0.0.1"
			InkSync.port_override = 0
			InkSync.discovery_port_override = 48000 + randi() % 900
			InkSync.discovery_targets = ["127.0.0.1"]
		elif a.begins_with("--sync-user="):
			InkSync.user_dir_override = a.trim_prefix("--sync-user=")
	InkUI.style_menus(theme)   # again: --phone (above) makes menu rows taller
	# Phone: Documents/InkWell needs "All files access"; ask once where the library should live.
	if root_override.is_empty() and shot.is_empty() and AppPhone.is_android():
		get_tree().quit_on_go_back = false
		var phone_root := AppPhone.resolve_root(root_dir, "InkWell")
		if phone_root.is_empty():
			get_window().content_scale_factor = AppPhone.phone_scale()
			phone_root = await AppPhone.ask_storage(root_box, root_dir, "InkWell", "InkWell", AppPhone.phone_scale())
		root_dir = phone_root
	store = InkStore.new(root_dir)
	store.load_all()
	if shot.is_empty():
		_remember_library(store.root)   # (skips test and sample libraries)
	if AppPhone.is_phone():
		show_rhymes = false   # phone: the rhyme sheet opens from the key bar
	words.load_file()
	words.load_user_dictionary(store.root.path_join(".inkwell/dictionary.txt"))
	activity = InkActivity.new(store.root)
	sync = InkSync.new()
	sync.name = "Sync"
	add_child(sync)
	sync.setup(self)
	apply_ui_scale(true, shot.is_empty() and root_override.is_empty())

	# Reopen where you left off.
	var last := store.find_book(str(store.state.get("last_book", "")))
	shooting = not shot.is_empty()
	if not last.is_empty() and not store.page_entry(last, str(store.state.get("last_page", ""))).is_empty() and start in ["", "page", "history", "tapedeck", "focus"]:
		open_page(last.id, str(store.state.last_page))
	elif start in ["page", "history", "tapedeck", "focus"] and _open_any_page():
		pass   # screenshots of a fresh sample library: its first lyric page
	elif start == "book" and store.books.size() > 1:
		open_book(store.books[1].id)
	else:
		show_shelf()
	if start == "newbook":
		book_dialog({})
	elif start == "jump":
		jump_dialog()
	elif start == "settings":
		settings_dialog()
	elif start == "settings-sync":   # (screenshots: Settings scrolled to SYNC WITH PHONE)
		settings_dialog()
		var sec: Control = overlay.find_child("SyncSection", true, false)
		get_tree().create_timer(0.2).timeout.connect(func():
			if is_instance_valid(sec):
				(overlay.find_children("*", "ScrollContainer", true, false)[0] as ScrollContainer).ensure_control_visible(sec))
	elif start == "licenses":
		licenses_dialog()
	elif start == "focus":
		toggle_focus()
	for a in OS.get_cmdline_args():
		if a.to_lower().ends_with(".inkbook") and FileAccess.file_exists(a):
			import_pack.call_deferred(a)
	if start == "history" and screen == "page":
		open_history()
	elif start == "search":
		search_dialog()
		for a in OS.get_cmdline_user_args():
			if a.begins_with("--query="):
				var q: LineEdit = find_children("FindQuery", "LineEdit", true, false)[0]
				q.text = a.trim_prefix("--query=")
				q.text_changed.emit(q.text)
	elif start == "tapedeck" and screen == "page":
		tapedeck_dialog()
	elif start == "journal":
		for b in store.books:
			if str(b.kind) == "journal":
				open_book(b.id)
				break
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--press="):   # screenshots: press a named button first (e.g. TopMore)
			var target := a.trim_prefix("--press=")
			get_tree().create_timer(0.3).timeout.connect(func():
				var b := find_child(target, true, false)
				if b is BaseButton:
					b.pressed.emit())
	if not shot.is_empty():
		_shot.call_deferred(shot)
	elif root_override.is_empty() and setting("check_updates") and DisplayServer.get_name() != "headless":
		check_updates.call_deferred(true)


## Opens the first page of the first book that has one (lyric books before Scratch/journals).
func _open_any_page() -> bool:
	var books: Array = store.books.filter(func(b): return not b.pages.is_empty())
	books.sort_custom(func(a, b): return int(lyric_tools_on(a) and a.id != InkStore.SCRAPS_ID) > int(lyric_tools_on(b) and b.id != InkStore.SCRAPS_ID))
	if books.is_empty():
		return false
	open_page(books[0].id, str(books[0].pages[0].id))
	return screen == "page"


func _shot(path: String) -> void:
	if scale_forced <= 0.0:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
	for i in 8:
		await get_tree().process_frame
	await get_tree().create_timer(0.5).timeout
	get_viewport().get_texture().get_image().save_png(path)
	print("SHOT ", path)
	get_tree().quit()


func _process(_delta: float) -> void:
	# Phone: keep everything above the on-screen keyboard.
	if AppPhone.is_phone() and root_box != null:
		var kb := AppPhone.keyboard_height(ui_scale)
		if not is_equal_approx(root_box.offset_bottom, -kb):
			root_box.offset_bottom = -kb


func _notification(what: int) -> void:
	if store == null:
		return
	if what == NOTIFICATION_WM_GO_BACK_REQUEST:
		# Android back gesture: step back; on the shelf, leave the app (saved).
		if screen == "shelf" and overlay == null and not focus_writing:
			notification(NOTIFICATION_WM_CLOSE_REQUEST)
		else:
			back()
		return
	if what == NOTIFICATION_APPLICATION_PAUSED:
		# Phone: the app may be closed at any time once it's in the background.
		save_now()
		if editor != null and not page.is_empty():
			store.remember_caret(str(page.id), editor.get_caret_line(), editor.get_caret_column())
		store.save_state()
		return
	if what == NOTIFICATION_WM_DPI_CHANGE:
		# Dragged onto a monitor with different scaling: follow it (when on AUTO).
		apply_ui_scale.call_deferred()
	elif what == NOTIFICATION_WM_CLOSE_REQUEST:
		_remember_window()
		save_now()
		share_activity()
		if editor != null and not page.is_empty():
			store.remember_caret(str(page.id), editor.get_caret_line(), editor.get_caret_column())
			store.save_state()
			if not current_book().is_empty():
				store.snapshot(current_book(), str(page.id))
		get_tree().quit()
	elif what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		save_now()
	elif what == NOTIFICATION_APPLICATION_FOCUS_IN:
		_reload_if_changed_outside()


# ------------------------------------------------------------------ navigation

func current_book() -> Dictionary:
	return store.find_book(book_id)


func _clear() -> void:
	if editor != null and is_instance_valid(editor) and not page.is_empty():
		store.remember_caret(str(page.id), editor.get_caret_line(), editor.get_caret_column())
		store.save_state()
		var book := current_book()
		if not book.is_empty():
			if str(book.kind) == "journal" and editor.text.strip_edges().is_empty():
				store.discard_if_empty(book, str(page.id))
			else:
				store.snapshot(book, str(page.id))   # this session's text, if it changed
	overlay = null
	shelf_card = null
	for c in root_box.get_children():
		c.queue_free()
	for c in get_children():
		if c.has_meta("overlay"):
			c.queue_free()
	editor = null
	title_edit = null
	rhyme_box = null
	delete_armed = ""


## Writes the PocketLog pack (numbers only) if sharing is on. Returns the path or "".
func share_activity() -> String:
	if not bool(setting("pocketlog")):
		return ""
	var inbox := inbox_override if not inbox_override.is_empty() else InkActivity.default_inbox()
	if inbox_override.is_empty() and dev_root:
		inbox = store.root.path_join(".pocketlog-inbox")   # test / sample libraries never touch the real inbox
	return activity.write_pack(inbox, str(ProjectSettings.get_setting("application/config/version", "1.0")))


func show_shelf() -> void:
	save_now()
	share_activity()
	journal_month = ""
	_clear()
	screen = "shelf"
	page = {}
	InkShelfScreen.build(self, root_box)


# ------------------------------------------------------------------ shelf (like TapeDeck's library)

## The selected book on the shelf: the one picked, else the last one written in, else the first.
func shelf_selection() -> String:
	if store.find_book(shelf_book).is_empty():
		shelf_book = str(store.state.get("last_book", ""))
	if store.find_book(shelf_book).is_empty() and not store.books.is_empty():
		shelf_book = str(store.books[0].id)
	return shelf_book


## Click a book: select it and show its card (a narrow window has no card, so it opens).
func shelf_select(id: String) -> void:
	if shelf_card == null or not is_instance_valid(shelf_card) or not shelf_card.visible:
		shelf_open(id)
		return
	shelf_book = id
	for s in root_box.find_children("Spine_*", "Button", true, false):
		if s is InkSpine:
			s.selected = str(s.book.id) == id
	InkShelfScreen.fill_card(self)


## Double-click / Enter / OPEN: the page you were last on in that book; a journal opens today;
## otherwise its first page (an empty book shows its page list).
func shelf_open(id: String) -> void:
	var book := store.find_book(id)
	if book.is_empty():
		return
	shelf_book = id
	var last := last_page_in(book)
	if not last.is_empty():
		open_page(id, last)
	elif str(book.kind) == "journal":
		open_page(id, store.open_journal_day(book, Time.get_date_string_from_system()).id)
	elif not book.pages.is_empty():
		open_page(id, str(book.pages[0].id))
	else:
		open_book(id)


## The page most recently opened in this book ("" if none is still there).
func last_page_in(book: Dictionary) -> String:
	for r in store.state.get("recent", []):
		if str(r.book) == str(book.id) and not store.page_entry(book, str(r.page)).is_empty():
			return str(r.page)
	return ""


func delete_book_dialog(book: Dictionary) -> void:
	if book.is_empty() or book.id == InkStore.SCRAPS_ID:
		return
	var v := _overlay(480)
	v.add_child(InkUI.px("DELETE BOOK?", 16))
	var msg := InkUI.label("\"%s\" and its %d page%s move to the .trash folder in your library - nothing is erased." \
		% [str(book.title), book.pages.size(), "" if book.pages.size() == 1 else "s"], 16, InkUI.TEXT)
	msg.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(msg)
	var row := InkUI.hbox(10)
	row.add_child(InkUI.spacer())
	var cancel := InkUI.button("CANCEL")
	cancel.pressed.connect(close_overlay)
	row.add_child(cancel)
	var del := InkUI.button("DELETE BOOK", "red")
	del.pressed.connect(func():
		close_overlay()
		store.trash_book(book)
		shelf_book = ""
		show_shelf())
	row.add_child(del)
	v.add_child(row)


func _shelf_key(k: int) -> bool:
	var ids: Array = store.books.map(func(b): return str(b.id))
	var at := ids.find(shelf_selection())
	if k in [KEY_LEFT, KEY_UP, KEY_RIGHT, KEY_DOWN] and not ids.is_empty():
		shelf_select(ids[clampi(at + (1 if k in [KEY_RIGHT, KEY_DOWN] else -1), 0, ids.size() - 1)])
		return true
	if k in [KEY_ENTER, KEY_KP_ENTER]:
		shelf_open(shelf_selection())
		return true
	if k == KEY_F2:
		book_dialog(store.find_book(shelf_selection()))
		return true
	if k == KEY_DELETE:
		delete_book_dialog(store.find_book(shelf_selection()))
		return true
	if k >= KEY_1 and k <= KEY_9:
		var book := store.find_book(shelf_selection())
		if k - KEY_1 < book.pages.size():
			open_page(book.id, str(book.pages[k - KEY_1].id))
		return true
	return false


func open_book(id: String) -> void:
	save_now()
	if store.find_book(id).is_empty():
		show_shelf()
		return
	_clear()
	screen = "book"
	book_id = id
	page = {}
	InkBookScreen.build(self, root_box)
	_attach_sidebar()


func open_page(b_id: String, p_id: String) -> void:
	save_now()
	var book := store.find_book(b_id)
	var loaded := store.load_page(book, p_id) if not book.is_empty() else {}
	if loaded.is_empty():
		show_shelf()
		return
	_clear()
	screen = "page"
	book_id = b_id
	page = loaded
	dirty = false
	store.touch_recent(b_id, p_id)
	store.snapshot(book, p_id)   # the text as it was before this session (skipped if unchanged)
	saved_body = str(loaded.body)
	last_key_ms = 0
	last_snapshot_ms = Time.get_ticks_msec()
	InkPageScreen.build(self, root_box)
	_attach_sidebar()
	var caret := store.caret_of(p_id)
	if caret.x >= 0 and caret.x < editor.get_line_count():
		editor.set_caret_line(caret.x)
		editor.set_caret_column(caret.y)
	elif not editor.text.is_empty():
		editor.set_caret_line(editor.get_line_count() - 1)
		editor.set_caret_column(editor.get_line(editor.get_line_count() - 1).length())
	InkPageScreen._refresh_rhymes(self)


func open_history() -> void:
	if page.is_empty():
		return
	save_now()
	var book := current_book()
	if editor != null:
		store.remember_caret(str(page.id), editor.get_caret_line(), editor.get_caret_column())
	store.snapshot(book, str(page.id))
	var keep := page
	_clear()
	page = keep
	screen = "history"
	InkHistoryScreen.build(self, root_box)


## A short message in the top bar area (bottom-right toast). One at a time: a new one replaces it.
func flash(text: String, seconds: float = 4.0) -> void:
	var old := get_node_or_null("Flash")
	if old != null:
		old.free()
	var l := InkUI.label(text, 14, InkUI.INK)
	l.add_theme_stylebox_override("normal", InkUI.pad_box(InkUI.GOLD_LIGHT, InkUI.INK, 12, 8))
	l.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	l.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	l.grow_vertical = Control.GROW_DIRECTION_BEGIN
	l.offset_right = -24
	l.offset_bottom = -24
	l.name = "Flash"
	if text.length() > 60:   # (a long notice wraps instead of running off a narrow window)
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.custom_minimum_size.x = minf(520.0, get_viewport_rect().size.x - 48.0)
	add_child(l)
	var t := Timer.new()   # (a child of the toast: a replaced toast takes its timer with it)
	t.one_shot = true
	t.wait_time = seconds
	t.autostart = true
	t.timeout.connect(l.queue_free)
	l.add_child(t)
	print("FLASH ", text)


func rebuild() -> void:
	match screen:
		"shelf": show_shelf()
		"book": open_book(book_id)
		"page": open_page(book_id, str(page.id))
		"history": open_history()


func back() -> void:
	if overlay != null:
		close_overlay()
	elif focus_writing:
		toggle_focus()
	elif screen == "history":
		open_page(book_id, str(page.id))
	elif screen == "page":
		open_book(book_id)
	elif screen == "book":
		show_shelf()


## Ctrl+N: a new page in the open book (else the last book, else Scratch), title ready to type.
func new_page() -> void:
	save_now()
	# On the shelf: the selected book (its card's + PAGE). Elsewhere: the open book.
	var book := current_book() if screen != "shelf" else store.find_book(shelf_selection())
	if book.is_empty():
		book = store.find_book(str(store.state.get("last_book", "")))
	if book.is_empty():
		book = store.find_book(InkStore.SCRAPS_ID)
	if str(book.get("id", "")) == InkStore.SCRAPS_ID:   # Scratch is one running page: a fresh line at its end
		jot()
		return
	if str(book.kind) == "journal":
		var today := store.open_journal_day(book, Time.get_date_string_from_system())
		open_page(book.id, today.id)
		return
	var p := store.create_page(book, "Untitled")
	open_page(book.id, p.id)
	if title_edit != null:
		title_edit.grab_focus.call_deferred()
		title_edit.select_all.call_deferred()


## Ctrl+J: Scratch, caret on a fresh line at the end.
func jot() -> void:
	var scraps := store.find_book(InkStore.SCRAPS_ID)
	if scraps.pages.is_empty():
		store.create_page(scraps, InkStore.SCRATCH_TITLE)
	open_page(scraps.id, scraps.pages[0].id)
	if editor != null:
		var last := editor.get_line_count() - 1
		if not editor.get_line(last).strip_edges().is_empty():
			editor.set_caret_line(last)
			editor.set_caret_column(editor.get_line(last).length())
			editor.insert_text_at_caret("\n")
		editor.set_caret_line(editor.get_line_count() - 1)
		editor.grab_focus.call_deferred()


func toggle_focus() -> void:
	if screen != "page":
		return
	focus_writing = not focus_writing
	if not shooting:
		get_window().mode = Window.MODE_FULLSCREEN if focus_writing else Window.MODE_WINDOWED
	_save_caret_then(func(): open_page(book_id, str(page.id)))


## Book/page screens: the sidebar goes to the left of everything below the top bar.
func _attach_sidebar() -> void:
	# (The previous screen's nodes are still children until they're freed at the end of the frame.)
	var live: Array = root_box.get_children().filter(func(c): return not c.is_queued_for_deletion())
	if focus_writing or live.size() < 2 or not bool(setting("sidebar")):
		return
	var body: Array = live.slice(1)
	var row := InkUI.hbox(0)
	row.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var side := InkSidebar.build(self)
	row.add_child(side)
	var inner := InkUI.vbox(0)
	inner.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	inner.size_flags_vertical = Control.SIZE_EXPAND_FILL
	row.add_child(inner)
	for c in body:
		root_box.remove_child(c)
		inner.add_child(c)
	root_box.add_child(row)
	side.visible = sidebar_visible()
	InkUI.on_width(side, func(_w): side.visible = sidebar_visible())


func sidebar_visible() -> bool:
	if not bool(setting("sidebar")) or focus_writing or not screen in ["page", "book"]:
		return false
	# On a lyric page with rhymes on, the rhyme panel wins over the sidebar when there isn't room
	# for paper + rhymes + sidebar side by side.
	var need := InkSidebar.MIN_WINDOW
	if screen == "page" and show_rhymes and editor != null and editor.lyric_tools:
		need = 480.0 + 300.0 + 16.0 + InkSidebar.WIDTH + 32.0
	return get_viewport_rect().size.x >= need


## Room for the page (window minus margins and the sidebar when it shows).
func content_width() -> float:
	return get_viewport_rect().size.x - 32.0 - (InkSidebar.WIDTH if sidebar_visible() else 0.0)


## Ctrl+\: show/hide the sidebar (remembered).
func toggle_sidebar() -> void:
	set_setting("sidebar", not bool(setting("sidebar")))
	if bool(setting("sidebar")) and get_viewport_rect().size.x < InkSidebar.MIN_WINDOW:
		flash("The window is too narrow for the sidebar - make it wider")
	if screen == "page":
		_save_caret_then(func(): open_page(book_id, str(page.id)))
	elif screen == "book":
		open_book(book_id)


## Lyrics/poems books show syllables, rhyme letters and rhymes unless switched off for the book;
## journals never do.
static func lyric_tools_on(book: Dictionary) -> bool:
	return str(book.get("kind", "lyrics")) != "journal" and bool(book.get("lyric_tools", true))


func set_page_status(status: String) -> void:
	if page.is_empty():
		return
	page.status = status
	mark_dirty()
	save_now()


func move_page_to(target: Dictionary) -> void:
	save_now()
	var from := current_book()
	var id := str(page.id)
	if store.move_page_to_book(from, id, target):
		flash("Moved to " + str(target.title))
		open_page(target.id, id)


func delete_page_dialog() -> void:
	if page.is_empty():
		return
	var v := _overlay(480)
	v.add_child(InkUI.px("DELETE PAGE?", 16))
	var msg := InkUI.label("\"%s\" moves to the .trash folder in your library - nothing is erased." % str(page.title), 16, InkUI.TEXT)
	msg.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(msg)
	var row := InkUI.hbox(10)
	row.add_child(InkUI.spacer())
	var cancel := InkUI.button("CANCEL")
	cancel.pressed.connect(close_overlay)
	row.add_child(cancel)
	var del := InkUI.button("DELETE PAGE", "red")
	del.pressed.connect(func():
		var book := current_book()
		dirty = false
		close_overlay()
		store.trash_page(book, str(page.id))
		open_book(book.id))
	row.add_child(del)
	v.add_child(row)


func toggle_rhymes() -> void:
	if screen != "page":
		return
	show_rhymes = not show_rhymes
	_save_caret_then(func(): open_page(book_id, str(page.id)))


func _save_caret_then(rebuild_fn: Callable) -> void:
	var line := editor.get_caret_line() if editor != null else 0
	var col := editor.get_caret_column() if editor != null else 0
	rebuild_fn.call()
	if editor != null:
		editor.set_caret_line(line)
		editor.set_caret_column(col)
		editor.grab_focus.call_deferred()


# ------------------------------------------------------------------ saving

func mark_dirty() -> void:
	dirty = true
	var now := Time.get_ticks_msec()
	if last_key_ms > 0 and now - last_key_ms < InkActivity.IDLE_GAP * 1000.0:
		typing_seconds += (now - last_key_ms) / 1000.0
	last_key_ms = now
	if saved_label != null:
		saved_label.text = "..."
	save_timer.start()


func save_now() -> void:
	save_timer.stop()
	if not dirty or page.is_empty():
		return
	var book := current_book()
	if book.is_empty():
		return
	if editor != null:
		page.body = editor.text
	if title_edit != null:
		page.title = title_edit.text
	var ok := store.save_page(book, page)
	dirty = not ok
	if ok:
		activity.record(Time.get_date_string_from_system(), str(book.kind), str(book.id), str(page.id), saved_body, str(page.body), typing_seconds)
		saved_body = str(page.body)
		typing_seconds = 0.0
	if ok and Time.get_ticks_msec() - last_snapshot_ms > SNAPSHOT_EVERY_MS:
		store.snapshot(book, str(page.id))
		last_snapshot_ms = Time.get_ticks_msec()
	if saved_label != null and is_instance_valid(saved_label):
		saved_label.text = "SAVED" if ok else "NOT SAVED - CHECK DISK"
		saved_label.add_theme_color_override("font_color", InkUI.LEAF if ok else InkUI.REC)


## The file changed on disk (edited in Obsidian/Notepad) while InkWell was in the background.
func _reload_if_changed_outside() -> void:
	if screen != "page" or page.is_empty() or dirty:
		return
	var book := current_book()
	var entry := store.page_entry(book, str(page.id))
	if entry.is_empty():
		return
	if FileAccess.get_modified_time(store.page_path(book, entry)) != int(page.mtime):
		_save_caret_then(func(): open_page(book_id, str(page.id)))


# ------------------------------------------------------------------ after a sync

## The open page as a library-relative path ("Songs/Night Drive.md"), "" if no page is open.
func open_page_rel() -> String:
	if not screen in ["page", "history"] or page.is_empty() or store == null:
		return ""
	var book := current_book()
	var e := store.page_entry(book, str(page.get("id", "")))
	if e.is_empty():
		return ""
	return str(book.folder).get_file() + "/" + str(e.file)


## A sync wrote `changed` (library-relative paths): books, settings and the personal dictionary
## come back from disk. The open page reopens if it changed and has no unsaved edits (unsaved
## edits are saved before the PC answers a sync, so this is the normal case); other screens are
## rebuilt - after the open dialog closes, if there is one (rebuilding frees dialogs).
func reload_from_disk(changed: Array) -> void:
	var rel := open_page_rel()
	store = InkStore.new(store.root)
	store.load_all()
	if SyncAdapterInkWell.DICTIONARY_PATH in changed:
		words.user_words.clear()
		words.load_user_dictionary(store.root.path_join(".inkwell/dictionary.txt"))
	if screen == "page" and not rel.is_empty() and not rel in changed and not store.page_entry(current_book(), str(page.id)).is_empty():
		_refresh_lists_after_sync()
		return   # (the page you're on didn't change: leave it, caret and all)
	if screen == "history":
		return
	if overlay != null and is_instance_valid(overlay):
		_rebuild_pending = true
		return
	_rebuild_after_sync()


## The open page didn't change but its book's list may have (a new page, a conflict copy): the
## sidebar is rebuilt in place, the editor is left alone.
func _refresh_lists_after_sync() -> void:
	var side := root_box.find_child("Sidebar", true, false)
	if side == null or side.is_queued_for_deletion():
		return
	var fresh := InkSidebar.build(self)
	var parent := side.get_parent()
	var at := side.get_index()
	parent.remove_child(side)
	side.queue_free()
	parent.add_child(fresh)
	parent.move_child(fresh, at)
	fresh.visible = sidebar_visible()


func _rebuild_after_sync() -> void:
	if screen == "page" or screen == "history":
		if store.page_entry(current_book(), str(page.get("id", ""))).is_empty():
			dirty = false
			page = {}
			editor = null
			if current_book().is_empty():
				show_shelf()
			else:
				open_book(book_id)
		elif not dirty:
			var pid := str(page.id)
			_save_caret_then(func(): open_page(book_id, pid))
		return
	rebuild()


## state.json arrived from the phone: take its settings now, so a later save can't write the old
## ones back (this device's own keys - last page, window, text size - were kept by the sync).
func reload_state_from_disk() -> void:
	var s = JSON.parse_string(InkStore.read_text(store.root.path_join(SyncAdapterInkWell.STATE_PATH)))
	if s is Dictionary:
		store.state = {"last_book": "", "last_page": "", "recent": []}.merged(s, true)


## A sync conflict copy's banner. keep_copy: its text goes into the original page (the text it
## replaces stays in that page's history); else the copy moves to .trash.
func resolve_conflict(keep_copy: bool) -> void:
	var book := current_book()
	var cf := InkStore.conflict_of(str(page.get("file", "")))
	if book.is_empty() or cf.is_empty():
		return
	save_now()
	var copy_id := str(page.id)
	var orig := {}
	for e in book.pages:
		if str(e.file) == str(cf.original):
			orig = e
	var mine := store.load_page(book, copy_id)
	dirty = false
	page = {}
	editor = null
	title_edit = null
	if keep_copy and orig.is_empty():
		# the other version is gone: this copy simply becomes the page
		var entry := store.page_entry(book, copy_id)
		if DirAccess.rename_absolute(store.page_path(book, entry), str(book.folder).path_join(str(cf.original))) == OK:
			entry.file = str(cf.original)
			store.save_book(book)
		open_page(book.id, copy_id)
		flash("Kept this version")
		return
	if keep_copy:
		var op := store.load_page(book, str(orig.id))
		store.snapshot(book, str(orig.id))   # (the version you didn't keep: in its history)
		op.body = mine.body
		for k in ["status", "tapedeck", "tapedeck_song"]:
			if mine.has(k):
				op[k] = mine[k]
			elif k != "status":
				op.erase(k)
		store.save_page(book, op)
	store.trash_page(book, copy_id)
	if orig.is_empty():
		open_book(book.id)
	else:
		open_page(book.id, str(orig.id))
	flash("Kept this version. The other one is in this page's history." if keep_copy else "Deleted that version. This one stays.")


# ------------------------------------------------------------------ keys

func _unhandled_key_input(event: InputEvent) -> void:
	_handle_key(event)


## Phone: a drag that starts on a button inside a scroll area scrolls it (buttons swallow the
## touch, so the ScrollContainer never sees the drag). Once the finger has moved, the button's
## press is cancelled (a release far off-screen) and the scroll takes over.
var _btn_drag_press: InputEventMouseButton
var _btn_drag_scroll: ScrollContainer
var _btn_drag_active := false
var _btn_drag_replaying := false


func _button_drag_scroll(event: InputEvent) -> void:
	if _btn_drag_replaying:
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			_btn_drag_press = event.duplicate()
			_btn_drag_active = false
			_btn_drag_scroll = null
			var c := get_viewport().gui_get_hovered_control()
			var on_button := false
			while c != null:
				if c is BaseButton:
					on_button = true
				if c is ScrollContainer and on_button and c.get_v_scroll_bar().max_value > c.size.y + 1.0:
					_btn_drag_scroll = c
					break
				c = c.get_parent() as Control
		else:
			if _btn_drag_active:
				get_viewport().set_input_as_handled()
			_btn_drag_press = null
			_btn_drag_scroll = null
			_btn_drag_active = false
	elif event is InputEventMouseMotion and _btn_drag_press != null and is_instance_valid(_btn_drag_scroll):
		if not _btn_drag_active and absf(event.position.y - _btn_drag_press.position.y) > 14.0:
			_btn_drag_active = true
			# Buttons fire on release if the finger is still "inside" - which only a move updates.
			var away := InputEventMouseMotion.new()
			away.button_mask = MOUSE_BUTTON_MASK_LEFT
			away.position = Vector2(-10000, -10000)
			away.global_position = away.position
			var cancel := InputEventMouseButton.new()
			cancel.button_index = MOUSE_BUTTON_LEFT
			cancel.pressed = false
			cancel.position = away.position
			cancel.global_position = away.position
			_btn_drag_replaying = true
			get_viewport().push_input(away, true)
			get_viewport().push_input(cancel, true)
			_btn_drag_replaying = false
		if _btn_drag_active:
			_btn_drag_scroll.scroll_vertical -= int(round(event.relative.y))
			get_viewport().set_input_as_handled()


func _input(event: InputEvent) -> void:
	if AppPhone.is_phone() and (event is InputEventMouseButton or event is InputEventMouseMotion):
		_button_drag_scroll(event)
		if get_viewport().is_input_handled():
			return
	# Shortcuts must work while the editor has focus, so catch Ctrl/F11/Esc here.
	if event is InputEventKey and event.pressed and not event.echo and (event.ctrl_pressed or event.keycode in [KEY_F11, KEY_ESCAPE]):
		if _handle_key(event):
			get_viewport().set_input_as_handled()


func _handle_key(event: InputEvent) -> bool:
	if not (event is InputEventKey and event.pressed and not event.echo):
		return false
	var k: int = event.keycode
	if event.ctrl_pressed and event.shift_pressed and k == KEY_F:
		search_dialog()
		return true
	if event.ctrl_pressed:
		match k:
			KEY_H:
				if screen == "page":
					open_history()
					return true
				return false
			KEY_N: new_page(); return true
			KEY_K: find_dialog(); return true
			KEY_BACKSLASH: toggle_sidebar(); return true
			KEY_J: jot(); return true
			KEY_R: toggle_rhymes(); return true
			KEY_S: save_now(); return true
			KEY_COMMA: settings_dialog(); return true
			KEY_EQUAL, KEY_PLUS, KEY_KP_ADD: step_ui_scale(1); return true
			KEY_MINUS, KEY_KP_SUBTRACT: step_ui_scale(-1); return true
			KEY_0, KEY_KP_0: step_ui_scale(0); return true
			KEY_1, KEY_2, KEY_3, KEY_4, KEY_5:
				if editor != null and screen == "page" and editor.lyric_tools:
					editor.insert_section(k - KEY_1)
					editor.grab_focus()
					return true
		return false
	if k == KEY_F11:
		toggle_focus()
		return true
	if k == KEY_ESCAPE:
		back()
		return true
	if screen == "shelf" and overlay == null and not event.ctrl_pressed and not event.alt_pressed:
		return _shelf_key(k)
	return false


# ------------------------------------------------------------------ display size

## Windows' own display scaling for the screen the window is on (1.0 = 100%, 2.0 = 200%).
func detected_scale() -> float:
	var screen := get_window().current_screen
	var s := maxf(DisplayServer.screen_get_scale(screen), DisplayServer.screen_get_dpi(screen) / 96.0)
	return clampf(snappedf(s, 0.25), 1.0, 3.0)


## Scales the whole UI (text, buttons, paper) so it's the same physical size on any screen.
## first: also size and place the window (restoring last time's size and position if
## remember_window, else a comfortable default for this screen).
func apply_ui_scale(first := false, remember_window := false) -> void:
	var chosen := float(setting("ui_scale"))
	var s := scale_forced if scale_forced > 0.0 else (chosen if chosen > 0.0 else detected_scale())
	if AppPhone.is_phone() and scale_forced > 0.0:
		ui_scale = s
		get_window().content_scale_factor = s
		get_window().min_size = Vector2i(200, 200)
		if first:
			get_window().size = Vector2i(forced_size * s)
		return
	if AppPhone.is_phone() and scale_forced <= 0.0:
		# Phone: always fit a ~400 px-wide layout to the screen (text size is its own setting).
		s = AppPhone.phone_scale()
		ui_scale = s
		get_window().content_scale_factor = s
		return
	var w := get_window()
	var screen_rect := DisplayServer.screen_get_usable_rect(w.current_screen)
	if screen_rect.size.x <= 0:   # headless: no real screen
		screen_rect = Rect2i(0, 0, 100000, 100000)
	# Never so big that the minimum layout can't fit on this screen.
	s = minf(s, maxf(1.0, minf(screen_rect.size.x / MIN_SIZE.x, screen_rect.size.y / MIN_SIZE.y)))
	var changed := not is_equal_approx(s, ui_scale)
	ui_scale = s
	w.content_scale_factor = s
	w.min_size = Vector2i((MIN_SIZE * s).min(Vector2(screen_rect.size)))
	if first and scale_forced > 0.0:
		w.size = Vector2i(forced_size * s)
	elif first and DisplayServer.get_name() == "headless":
		w.size = Vector2i(960, 640)   # tests: a small but not phone-narrow window
	elif first and DisplayServer.get_name() != "headless":
		var saved: Dictionary = store.state.get("window", {}) if remember_window else {}
		var size := Vector2i(Vector2(saved.get("w", 0), saved.get("h", 0)))
		var pos := Vector2i(Vector2(saved.get("x", 0), saved.get("y", 0)))
		if size.x < w.min_size.x or size.y < w.min_size.y or not Rect2i(screen_rect).grow(40).has_point(pos + size / 2):
			# Default: 1280x800 at this scale, but never more than 90% of the screen.
			size = Vector2i((BASE_SIZE * s).min(Vector2(screen_rect.size) * 0.9))
			pos = screen_rect.position + (screen_rect.size - size) / 2
		w.size = size
		w.position = pos
		if bool(saved.get("maximized", false)):
			w.mode = Window.MODE_MAXIMIZED
	elif changed and not first:
		w.size = Vector2i(Vector2(w.size).max(Vector2(w.min_size)))


func _remember_window() -> void:
	var w := get_window()
	if root_override.is_empty() and scale_forced <= 0.0 and DisplayServer.get_name() != "headless":
		var maximized := w.mode == Window.MODE_MAXIMIZED
		store.state["window"] = {"maximized": maximized, "x": w.position.x, "y": w.position.y, "w": w.size.x, "h": w.size.y} if not maximized \
			else store.state.get("window", {}).merged({"maximized": true}, true)
		store.save_state()


## Ctrl+= / Ctrl+- step the display size, Ctrl+0 goes back to AUTO.
func step_ui_scale(direction: int) -> void:
	var next := 0.0
	if direction != 0:
		var i := 0
		for j in UI_SCALES.size():
			if UI_SCALES[j] <= ui_scale + 0.01:
				i = j
		next = UI_SCALES[clampi(i + direction, 0, UI_SCALES.size() - 1)]
	set_setting("ui_scale", next)
	apply_ui_scale()
	flash("Display size %d%%%s" % [roundi(ui_scale * 100.0), "  (auto)" if next == 0.0 else "   Ctrl+0 = auto"])


# ------------------------------------------------------------------ settings

func setting(key: String):
	return store.state.get("settings", {}).get(key, DEFAULT_SETTINGS[key])


func set_setting(key: String, value) -> void:
	if not store.state.has("settings"):
		store.state["settings"] = {}
	store.state.settings[key] = value
	store.save_state()


## Applies the writing font/size/spellcheck to the open editor.
func style_editor(e: InkLyricEdit) -> void:
	e.add_theme_font_override("font", InkUI.write_font(str(setting("font"))))
	e.add_theme_font_size_override("font_size", int(setting("size")))
	e.spellcheck = bool(setting("spellcheck"))


func settings_dialog() -> void:
	var v := _overlay(560)
	v.add_child(InkUI.px("SETTINGS", 16))
	var preview := InkUI.label("Streetlights hum like they know my name", int(setting("size")), InkUI.TEXT)
	preview.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	preview.add_theme_font_override("font", InkUI.write_font(str(setting("font"))))
	var refresh := func():
		preview.add_theme_font_override("font", InkUI.write_font(str(setting("font"))))
		preview.add_theme_font_size_override("font_size", int(setting("size")))
		if editor != null:
			style_editor(editor)
			editor.refresh_gutters()
			if has_meta("page_fit"):
				get_meta("page_fit").call()
	v.add_child(InkUI.px("WRITING FONT", 8, InkUI.MUTED))
	v.add_child(_choice_row(InkUI.WRITE_FONTS.keys(), InkUI.WRITE_FONTS.keys().map(func(k): return InkUI.WRITE_FONTS[k][0]), "font", refresh))
	v.add_child(InkUI.px("TEXT SIZE", 8, InkUI.MUTED))
	v.add_child(_choice_row([18, 20, 22, 24], ["18", "20", "22", "24"], "size", refresh))
	var pv := InkUI.panel(InkUI.PAPER_HI, 12)
	pv.add_child(preview)
	v.add_child(pv)
	if not AppPhone.is_phone():   # (a phone always fits the screen; TEXT SIZE still applies)
		v.add_child(InkUI.px("DISPLAY SIZE", 8, InkUI.MUTED))
		var labels := ["AUTO %d%%" % roundi(detected_scale() * 100.0)]
		for f in [1.0, 1.5, 2.0, 2.5]:
			labels.append("%d%%" % roundi(f * 100.0))
		v.add_child(_choice_row([0.0, 1.0, 1.5, 2.0, 2.5], labels, "ui_scale", func(): apply_ui_scale()))
		var hint := InkUI.label("Everything, menus included. AUTO follows Windows' display scaling. Ctrl+= / Ctrl+- / Ctrl+0 anywhere.", 14, InkUI.MUTED)
		hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		v.add_child(hint)
	v.add_child(InkUI.px("SPELLCHECK", 8, InkUI.MUTED))
	v.add_child(_choice_row([true, false], ["ON", "OFF"], "spellcheck", refresh))
	var n := words.user_words.size()
	var dl := InkUI.label("Your dictionary: %d word%s (%s a red word -> Add to dictionary)" % [n, "" if n == 1 else "s", "long-press" if AppPhone.is_phone() else "right-click"], 14, InkUI.MUTED)
	dl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(dl)
	v.add_child(InkUI.px("POCKETLOG", 8, InkUI.MUTED))
	v.add_child(_choice_row([true, false], ["SHARE WRITING DAYS", "OFF"], "pocketlog", refresh))
	var pl := InkUI.label("Shares days, minutes and word counts with PocketLog (for XP) via Documents/PocketLog Inbox/InkWell.plpack - never your words.", 14, InkUI.MUTED)
	pl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(pl)
	library_section(v)
	sync.settings_section(v)
	about_section(v)
	var done := InkUI.button("DONE", "gold")
	done.name = "SettingsDone"
	done.pressed.connect(close_overlay)
	var end := InkUI.hbox(0)
	end.add_child(InkUI.spacer())
	end.add_child(done)
	v.add_child(end)


# ------------------------------------------------------------------ libraries

## The library folders used on this device (newest first) live in its app data, not in a library.
const LIBRARIES_FILE := "user://libraries.json"
static var libraries_file_override := ""   # tests: a sandboxed list (remembering then works with root_override too)


static func _libraries_path() -> String:
	return libraries_file_override if not libraries_file_override.is_empty() else LIBRARIES_FILE


static func _libraries() -> Dictionary:
	var p := _libraries_path()
	var d = JSON.parse_string(InkStore.read_text(p)) if FileAccess.file_exists(p) else null
	return d if d is Dictionary and d.get("recent") is Array else {"recent": []}


## The library used last (if its folder is still there), else Documents/InkWell.
static func last_library() -> String:
	for p in _libraries().get("recent", []):
		if DirAccess.dir_exists_absolute(str(p)):
			return str(p)
	return InkStore.default_root()


func _remember_library(path: String) -> void:
	if dev_root and libraries_file_override.is_empty():
		return   # test and sample libraries never go on the real list
	var d := _libraries()
	var recent: Array = (d.get("recent", []) as Array).filter(func(p): return str(p) != path)
	recent.push_front(path)
	d["recent"] = recent.slice(0, 10)
	InkStore.write_atomic(ProjectSettings.globalize_path(_libraries_path()), JSON.stringify(d, "\t"))


## Switches to another library folder (an empty folder becomes a new library with Scratch).
func open_library(path: String) -> void:
	if path.is_empty():
		return
	show_shelf()   # saves and leaves the open page while it still belongs to the old library
	close_overlay()
	store = InkStore.new(path)
	store.load_all()
	words = InkWords.new()   # (the personal dictionary belongs to the library)
	words.load_file()
	words.load_user_dictionary(store.root.path_join(".inkwell/dictionary.txt"))
	activity = InkActivity.new(store.root)
	sync.library_changed()
	_remember_library(store.root)
	shelf_book = ""
	book_id = ""
	show_shelf()
	flash("Opened " + AppPhone.show_path(store.root))


## Settings > LIBRARY FOLDER: where this library lives, CHANGE FOLDER... and the recent ones.
func library_section(v: VBoxContainer) -> void:
	var phone := AppPhone.is_phone()
	v.add_child(InkUI.px("LIBRARY FOLDER", 8, InkUI.MUTED))
	var row := InkUI.hbox(10)
	var path := InkUI.label(AppPhone.show_path(store.root), 14, InkUI.TEXT)
	path.name = "LibraryPath"
	path.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	path.clip_text = true
	path.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	path.tooltip_text = AppPhone.show_path(store.root)
	row.add_child(path)
	v.add_child(row)
	if phone:   # (a phone has one library, chosen at first start; no file manager to open)
		return
	var buttons := InkUI.hbox(10)
	var change := InkUI.button("CHANGE FOLDER...")
	change.name = "ChangeFolder"
	change.tooltip_text = "Open another library folder - an empty folder starts a new library"
	change.pressed.connect(func():
		_file_dialog("Open an InkWell library folder", "", DisplayServer.FILE_DIALOG_MODE_OPEN_DIR, open_library, store.root.get_base_dir()))
	buttons.add_child(change)
	var open := InkUI.button("OPEN FOLDER")
	open.name = "OpenLibraryFolder"
	open.tooltip_text = "Show the files in Explorer"
	open.pressed.connect(func(): OS.shell_open(store.root))
	buttons.add_child(open)
	buttons.add_child(InkUI.spacer())
	v.add_child(buttons)
	var recent: Array = (_libraries().get("recent", []) as Array).filter(func(p): return str(p) != store.root and DirAccess.dir_exists_absolute(str(p)))
	if not recent.is_empty():
		v.add_child(InkUI.px("RECENT LIBRARIES", 8, InkUI.MUTED))
		for i in recent.size():
			var p := str(recent[i])
			var b := InkUI.button(p.get_file().to_upper() + "   ·   " + AppPhone.show_path(p), "paper")
			b.name = "Library%d" % i
			b.clip_text = true
			b.alignment = HORIZONTAL_ALIGNMENT_LEFT
			b.tooltip_text = "Open " + AppPhone.show_path(p)
			b.pressed.connect(func(): open_library(p))
			v.add_child(b)
	var hint := InkUI.label("A library is a plain folder: each book is a folder of Markdown pages. Copy it to back it up.", 14, InkUI.MUTED)
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(hint)


## Bottom of Settings: version, licence, privacy, and the LICENSES viewer.
func about_section(v: VBoxContainer) -> void:
	var rule := ColorRect.new()
	rule.color = InkUI.BORDER
	rule.custom_minimum_size.y = 2
	v.add_child(rule)
	v.add_child(InkUI.px("ABOUT", 8, InkUI.MUTED))
	var version := str(ProjectSettings.get_setting("application/config/version", ""))
	var about := InkUI.label("%s%s  ·  © 2026 Isaac Flores  ·  free and open source (MIT licence). No accounts and no tracking; the only internet use is the optional update check below (SYNC WITH %s stays on your own Wi-Fi, between your own devices)." % ["InkWell", (" " + version) if not version.is_empty() else "", "PC" if AppPhone.is_phone() else "PHONE"], 14, InkUI.TEXT)
	about.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(about)
	if not OS.has_feature("mobile"):   # (updates are Windows downloads)
		v.add_child(InkUI.px("UPDATES", 8, InkUI.MUTED))
		v.add_child(_choice_row([true, false], ["CHECK WHEN INKWELL STARTS", "DON'T CHECK"], "check_updates", func(): pass))
		var uh := InkUI.label("Asks GitHub for the latest version number, and tells you when there's a newer one. Nothing else is sent.", 14, InkUI.MUTED)
		uh.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		v.add_child(uh)
	var row := InkUI.hbox(10)
	var lic := InkUI.button("LICENSES")
	lic.name = "AboutLicenses"
	lic.pressed.connect(licenses_dialog)
	row.add_child(lic)
	if not OS.has_feature("mobile"):
		var now := InkUI.button("CHECK NOW")
		now.name = "AboutCheckUpdates"
		now.pressed.connect(func(): check_updates(false))
		row.add_child(now)
	row.add_child(InkUI.spacer())
	v.add_child(row)


## Ask GitHub for the latest release (Settings > ABOUT > UPDATES). quiet: say nothing unless there
## is a newer version (the check at start); otherwise also report "up to date" or the problem.
func check_updates(quiet: bool) -> void:
	var u: AppUpdate = get_node_or_null("AppUpdate")
	if u == null:
		u = AppUpdate.new(UPDATE_REPO)
		add_child(u)
	if not quiet:
		flash("Checking for updates...")
	u.checked.connect(func(latest: String, url: String, newer: bool, error: String):
		if newer:
			show_update_notice(latest, url)
		elif quiet:
			return
		elif not error.is_empty():
			flash("Couldn't check for updates: %s." % error)
		else:
			flash("InkWell %s is the latest version." % AppUpdate.current_version()), CONNECT_ONE_SHOT)
	u.check()


## Bottom-right card: "<App> 0.2.0 is available" with DOWNLOAD (opens the release page) and LATER.
func show_update_notice(latest: String, url: String) -> void:
	var old := get_node_or_null("UpdateNotice")
	if old != null:
		old.free()
	var card := InkUI.panel(InkUI.GOLD_LIGHT, 12)
	card.name = "UpdateNotice"
	card.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	card.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	card.grow_vertical = Control.GROW_DIRECTION_BEGIN
	card.offset_right = -24
	card.offset_bottom = -24
	var row := InkUI.hbox(12)
	var text := InkUI.label("InkWell %s is available (you have %s)." % [latest, AppUpdate.current_version()], 14, InkUI.INK)
	text.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(text)
	var get_it := InkUI.button("DOWNLOAD", "gold")
	get_it.name = "UpdateDownload"
	get_it.pressed.connect(func():
		OS.shell_open(url)
		card.queue_free())
	row.add_child(get_it)
	var later := InkUI.button("LATER")
	later.pressed.connect(card.queue_free)
	row.add_child(later)
	card.add_child(row)
	add_child(card)


## The app's licence and every third-party notice: LICENSE.txt + THIRD_PARTY_NOTICES.txt, shipped
## inside the export by the *.txt include filter (regenerate the notices with tools/make_notices.gd).
func licenses_dialog() -> void:
	var v := _overlay(760)
	v.add_child(InkUI.px("LICENSES", 16))
	var intro := InkUI.label("InkWell is free software under the MIT licence. It is built with the Godot Engine and includes the fonts, word lists and libraries below, each under its own licence.", 14, InkUI.MUTED)
	intro.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(intro)
	var text := TextEdit.new()
	text.name = "LicenseText"
	text.editable = false
	text.context_menu_enabled = false
	text.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	text.text = legal_text()
	text.custom_minimum_size.y = list_height(300)
	text.add_theme_font_size_override("font_size", 13)
	text.add_theme_color_override("font_readonly_color", InkUI.TEXT)
	var box := InkUI.pad_box(InkUI.PAPER_HI, InkUI.INK, 10, 8)
	for s in ["normal", "read_only", "focus"]:
		text.add_theme_stylebox_override(s, box)
	v.add_child(text)
	var back := InkUI.button("BACK")
	back.pressed.connect(settings_dialog)
	var done := InkUI.button("DONE", "gold")
	done.pressed.connect(close_overlay)
	var end := InkUI.hbox(10)
	end.add_child(back)
	end.add_child(InkUI.spacer())
	end.add_child(done)
	v.add_child(end)


static func legal_text() -> String:
	var parts := PackedStringArray()
	for f in ["res://LICENSE.txt", "res://THIRD_PARTY_NOTICES.txt"]:
		if FileAccess.file_exists(f):
			parts.append(FileAccess.get_file_as_string(f).strip_edges())
	return "\n\n\n".join(parts)


func _choice_row(values: Array, labels: Array, key: String, on_change: Callable) -> Container:
	# phone: the choices wrap onto more lines instead of running off the screen
	var row: Container = InkUI.hbox(8) if not AppPhone.is_phone() else HFlowContainer.new()
	if row is HFlowContainer:
		row.add_theme_constant_override("h_separation", 6)
		row.add_theme_constant_override("v_separation", 6)
	var buttons: Array = []
	for i in values.size():
		var b := InkUI.button(str(labels[i]), "gold" if setting(key) == values[i] else "paper")
		b.name = "Setting_%s_%s" % [key, labels[i]]
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var value = values[i]
		b.pressed.connect(func():
			set_setting(key, value)
			for j in buttons.size():
				buttons[j].add_theme_stylebox_override("normal", InkUI._bevel(InkUI.GOLD if j == i else InkUI.PAPER, 12, 14 if AppPhone.is_phone() else 9))
			on_change.call())
		buttons.append(b)
		row.add_child(b)
	return row


# ------------------------------------------------------------------ overlays

func _overlay(width: int) -> VBoxContainer:
	close_overlay()
	var scrim := ColorRect.new()
	scrim.color = Color(0, 0, 0, 0.55)
	scrim.set_anchors_preset(Control.PRESET_FULL_RECT)
	scrim.set_meta("overlay", true)
	# Only a real click outside closes it. The mouse wheel is a "button" too: once the dialog has
	# scrolled to its end, wheel events fall through to the scrim and used to close it.
	scrim.gui_input.connect(func(e):
		if e is InputEventMouseButton and e.pressed and e.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT]:
			if not scrim.has_meta("sticky"):   # (a running sync's progress stays up)
				close_overlay()
		elif e is InputEventMouseButton:
			scrim.accept_event())
	add_child(scrim)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	scrim.add_child(center)
	var p := InkUI.panel(InkUI.PAPER, 22 if not AppPhone.is_phone() else 12)
	var view := get_viewport_rect().size
	p.custom_minimum_size.x = minf(width, view.x - (64.0 if not AppPhone.is_phone() else 12.0))
	center.add_child(p)
	# Tall dialogs (settings on a small window) scroll instead of running off the screen.
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	p.add_child(scroll)
	var v := InkUI.vbox(16)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(v)
	var fit := func():
		if is_instance_valid(scroll):
			scroll.custom_minimum_size.y = minf(v.get_combined_minimum_size().y, get_viewport_rect().size.y - 96.0)
	v.minimum_size_changed.connect(fit)
	fit.call_deferred()
	overlay = scrim
	return v


## Height for a result list inside a dialog: as much as the window allows.
func list_height(reserved: float) -> float:
	return clampf(get_viewport_rect().size.y - reserved, 180.0, 620.0)


func close_overlay() -> void:
	if overlay != null and is_instance_valid(overlay):
		if overlay.has_meta("on_close"):
			(overlay.get_meta("on_close") as Callable).call()
		overlay.queue_free()
	overlay = null
	if _rebuild_pending:   # a sync changed files while the dialog was open
		_rebuild_pending = false
		(func():
			if overlay == null:
				_rebuild_after_sync()
			else:
				_rebuild_pending = true).call_deferred()
	if editor != null:
		editor.grab_focus.call_deferred()


## A row of choices: one line on desktop; on a phone it wraps instead of running off the screen.
static func _wrap_row(sep: int) -> Container:
	if not AppPhone.is_phone():
		return InkUI.hbox(sep)
	var flow := HFlowContainer.new()
	flow.add_theme_constant_override("h_separation", 6)
	flow.add_theme_constant_override("v_separation", 6)
	return flow


## NEW BOOK (book = {}) or EDIT BOOK. Deleting lives on the shelf card, its right-click menu and
## the Delete key; SEND (one file to move or back up the book) is on the shelf's top bar.
func book_dialog(book: Dictionary) -> void:
	var editing := not book.is_empty()
	var v := _overlay(540)
	v.name = "BookDialog"
	v.add_child(InkUI.px("EDIT BOOK" if editing else "NEW BOOK", 16))
	v.add_child(InkUI.px("TITLE", 8, InkUI.MUTED))
	var title := InkUI.line_edit(str(book.get("title", "")))
	title.placeholder_text = "e.g. Night Drive"
	title.name = "BookTitle"
	v.add_child(title)
	title.grab_focus.call_deferred()
	var kind := [str(book.get("kind", "lyrics"))]
	var colour := [int(book.get("colour", (store.books.size() - 1) % InkUI.BOOK_COLOURS.size()))]
	var tools := [bool(book.get("lyric_tools", true))]
	if book.get("id", "") != InkStore.SCRAPS_ID:
		v.add_child(InkUI.px("KIND", 8, InkUI.MUTED))
		var kinds := _wrap_row(8)
		var hints := {"lyrics": "syllables, rhymes, sections", "poems": "syllables + rhymes", "journal": "plain writing"}
		var kind_buttons: Array = []
		for k in InkStore.KINDS:
			var b := InkUI.button(k.to_upper(), "gold" if k == kind[0] else "paper")
			b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			b.tooltip_text = hints[k]
			b.pressed.connect(func():
				kind[0] = k
				for other in kind_buttons:
					other.add_theme_stylebox_override("normal", InkUI._bevel(InkUI.GOLD if other == b else InkUI.PAPER, 12, 9)))
			kind_buttons.append(b)
			kinds.add_child(b)
		v.add_child(kinds)
		v.add_child(InkUI.px("LYRIC TOOLS (LYRICS + POEMS BOOKS)", 8, InkUI.MUTED))
		var tools_row := _wrap_row(8)
		var tool_buttons: Array = []
		for on in [true, false]:
			var tb := InkUI.button("SYLLABLES + RHYMES" if on else "PLAIN PAGE", "gold" if on == tools[0] else "paper")
			tb.name = "LyricTools_%s" % ("on" if on else "off")
			tb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			tb.tooltip_text = "Syllable counts, rhyme letters and the rhyme panel" if on else "Just lined paper, like the journal"
			tb.pressed.connect(func():
				tools[0] = on
				for other in tool_buttons:
					other.add_theme_stylebox_override("normal", InkUI._bevel(InkUI.GOLD if other == tb else InkUI.PAPER, 12, 9)))
			tool_buttons.append(tb)
			tools_row.add_child(tb)
		v.add_child(tools_row)
		v.add_child(InkUI.px("COLOUR", 8, InkUI.MUTED))
		var cols := _wrap_row(10)
		var swatches: Array = []
		for i in InkUI.BOOK_COLOURS.size():
			var s := Button.new()
			s.name = "Colour%d" % i
			s.custom_minimum_size = Vector2(36, 36) if not AppPhone.is_phone() else Vector2(44, 44)
			s.focus_mode = Control.FOCUS_NONE
			s.add_theme_stylebox_override("normal", InkUI.box(InkUI.BOOK_COLOURS[i], InkUI.GOLD_LIGHT if i == colour[0] else InkUI.INK, 4 if i == colour[0] else 2))
			s.add_theme_stylebox_override("hover", InkUI.box(InkUI.BOOK_COLOURS[i], InkUI.GOLD_LIGHT, 4))
			s.pressed.connect(func():
				colour[0] = i
				for j in swatches.size():
					swatches[j].add_theme_stylebox_override("normal", InkUI.box(InkUI.BOOK_COLOURS[j], InkUI.GOLD_LIGHT if j == i else InkUI.INK, 4 if j == i else 2)))
			swatches.append(s)
			cols.add_child(s)
		v.add_child(cols)
	v.add_child(InkUI.px("NOTE", 8, InkUI.MUTED))
	var note := InkUI.line_edit(str(book.get("note", "")), 16)
	note.placeholder_text = "optional - e.g. EP, summer 2027"
	v.add_child(note)
	var row := InkUI.hbox(10)
	row.add_child(InkUI.spacer())
	var cancel := InkUI.button("CANCEL")
	cancel.pressed.connect(close_overlay)
	row.add_child(cancel)
	var ok := InkUI.button("SAVE" if editing else "CREATE", "gold")
	ok.name = "BookSave"
	var submit := func():
		if editing:
			book["lyric_tools"] = tools[0]
			store.update_book(book, title.text, kind[0], colour[0], note.text)
			close_overlay()
			rebuild()
		else:
			var b := store.create_book(title.text, kind[0], colour[0], note.text)
			if not tools[0]:
				b["lyric_tools"] = false
				store.save_book(b)
			close_overlay()
			open_book(b.id)
	ok.pressed.connect(submit)
	title.text_submitted.connect(func(_t): submit.call())
	row.add_child(ok)
	v.add_child(row)


## Ctrl+K: type part of a title, Enter opens the first match.
## Ctrl+K (also Ctrl+Shift+F): one box for everything - page titles, words inside any page, and
## actions. Up/Down picks, Enter opens. Empty: recent pages + actions.
func find_dialog() -> void:
	save_now()
	var v := _overlay(760)
	var q := InkUI.line_edit("")
	q.placeholder_text = "find a page, a line you wrote, or an action..."
	q.name = "FindQuery"
	v.add_child(q)
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size.y = list_height(250.0)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	v.add_child(scroll)
	var list := InkUI.vbox(1)
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(list)
	var rows: Array = []
	var sel := [0]
	var all := store.all_pages()
	var highlight := func():
		for i in rows.size():
			var on: bool = i == sel[0]
			rows[i].add_theme_stylebox_override("normal", InkUI.pad_box(InkUI.GOLD_LIGHT if on else Color(0, 0, 0, 0), InkUI.INK if on else Color(0, 0, 0, 0), 12, 7))
		if not rows.is_empty():
			scroll.ensure_control_visible(rows[sel[0]])
	var add_group := func(name: String):
		var l := InkUI.px(name, 8, InkUI.MUTED)
		list.add_child(InkUI.margin(l, 12, 10, 12, 3))
	var add_row := func(left_bb: String, right: String, act: Callable):
		var b := Button.new()
		b.focus_mode = Control.FOCUS_NONE
		b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		b.custom_minimum_size.y = 38 if not AppPhone.is_phone() else InkUI.TOUCH
		b.add_theme_stylebox_override("hover", InkUI.pad_box(InkUI.PAPER_HI, InkUI.BORDER, 12, 7))
		b.add_theme_stylebox_override("pressed", InkUI.pad_box(InkUI.GOLD, InkUI.INK, 12, 7))
		var h := InkUI.hbox(12)
		h.set_anchors_preset(Control.PRESET_FULL_RECT)
		h.offset_left = 12
		h.offset_right = -12
		h.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var t := RichTextLabel.new()
		t.bbcode_enabled = true
		t.fit_content = true
		t.scroll_active = false
		t.autowrap_mode = TextServer.AUTOWRAP_OFF
		t.clip_contents = true
		t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		t.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		t.mouse_filter = Control.MOUSE_FILTER_IGNORE
		t.add_theme_color_override("default_color", InkUI.TEXT)
		t.add_theme_font_size_override("normal_font_size", 16)
		t.text = left_bb
		h.add_child(t)
		var r := InkUI.label(right, 14, InkUI.MUTED)
		r.mouse_filter = Control.MOUSE_FILTER_IGNORE
		r.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		h.add_child(r)
		b.add_child(h)
		b.set_meta("act", act)
		b.pressed.connect(func(): close_overlay(); act.call())
		b.mouse_entered.connect(func(): sel[0] = rows.find(b); highlight.call())
		rows.append(b)
		list.add_child(b)
	var esc := func(s: String) -> String: return InkHistoryScreen._escape(s)
	var mark := func(s: String, needle: String) -> String:
		var at := s.to_lower().find(needle)
		if needle.is_empty() or at < 0:
			return esc.call(s)
		return esc.call(s.left(at)) + "[bgcolor=#f4d58a][color=#211810]" + esc.call(s.substr(at, needle.length())) + "[/color][/bgcolor]" + esc.call(s.substr(at + needle.length()))
	var fill := func(text: String) -> void:
		for c in list.get_children():
			c.queue_free()
		rows.clear()
		sel[0] = 0
		var needle := text.strip_edges().to_lower()
		var pages: Array = []
		if needle.is_empty():
			for r in store.state.get("recent", []):
				for p in all:
					if p.book == str(r.book) and p.page == str(r.page):
						pages.append(p)
		else:
			pages = all.filter(func(p): return str(p.title).to_lower().contains(needle) or InkJournal.long_date(str(p.title)).to_lower().contains(needle))
		if not pages.is_empty():
			add_group.call("RECENT" if needle.is_empty() else "PAGES")
			for p in pages.slice(0, 6):
				var title := InkJournal.short_date(str(p.title))
				var target: Dictionary = p
				add_row.call("[b]" + mark.call(title, needle) + "[/b]", str(p.book_title), func(): open_page(target.book, target.page))
		if needle.length() >= 2:
			var hits: Array = store.search(needle, 12).filter(func(h): return str(h.text) != "")
			if not hits.is_empty():
				add_group.call("IN YOUR WORDS")
				for h in hits.slice(0, 8):
					var hit: Dictionary = h
					var query := needle
					add_row.call(mark.call(str(h.text), needle), "%s - %s" % [InkJournal.short_date(str(h.title)), h.book_title], func(): _open_hit(hit, query))
		var acts: Array = _find_actions().filter(func(a): return needle.is_empty() or str(a[0]).to_lower().contains(needle))
		if not acts.is_empty():
			add_group.call("ACTIONS")
			for a in acts:
				add_row.call(mark.call(str(a[0]), needle), str(a[1]) if not AppPhone.is_phone() else "", a[2])
		if rows.is_empty():
			list.add_child(InkUI.margin(InkUI.label("Nothing matches." if AppPhone.is_phone() else "Nothing matches. Ctrl+N makes a new page.", 14, InkUI.MUTED), 12, 10, 12, 0))
		highlight.call()
	fill.call("")
	q.text_changed.connect(fill)
	q.gui_input.connect(func(e):
		if e is InputEventKey and e.pressed and e.keycode in [KEY_DOWN, KEY_UP] and not rows.is_empty():
			sel[0] = clampi(sel[0] + (1 if e.keycode == KEY_DOWN else -1), 0, rows.size() - 1)
			highlight.call()
			q.accept_event())
	q.text_submitted.connect(func(_t):
		if not rows.is_empty() and sel[0] < rows.size():
			var act: Callable = rows[sel[0]].get_meta("act")
			close_overlay()
			act.call())
	q.grab_focus.call_deferred()


## [name, key hint, action] for the find box.
func _find_actions() -> Array:
	var acts: Array = [
		["New page", "Ctrl+N", new_page],
		["New book", "", func(): book_dialog({})],
		["Open Scratch", "Ctrl+J", jot],
		["Shelf", "", show_shelf],
		["Settings", "Ctrl+,", settings_dialog],
		["Show / hide the sidebar", "Ctrl+\\", toggle_sidebar],
		["Import an .inkbook", "", import_pack_dialog],
	]
	if screen == "page":
		acts.insert(1, ["History of this page", "Ctrl+H", open_history])
		acts.insert(2, ["Focus", "F11", toggle_focus])
		if editor != null and editor.lyric_tools:
			acts.insert(3, ["Rhymes on / off", "Ctrl+R", toggle_rhymes])
	if AppPhone.is_phone():   # desktop-only: no sidebar or full-screen focus on a phone
		acts = acts.filter(func(a): return not str(a[0]) in ["Show / hide the sidebar", "Focus"])
	if screen in ["page", "book"] and book_id != InkStore.SCRAPS_ID:
		acts.append(["Edit book", "", func(): book_dialog(current_book())])
	return acts


## Old entry points (shortcuts, shelf rows, tests) all open the one find box.
func jump_dialog() -> void:
	find_dialog()


func search_dialog() -> void:
	find_dialog()


func _open_hit(hit: Dictionary, query: String) -> void:
	close_overlay()
	open_page(str(hit.book), str(hit.page))
	if editor != null and str(hit.text) != "":
		var line := int(hit.line)
		var col := int(hit.column)
		editor.set_caret_line(line)
		editor.select(line, col, line, col + query.length())
		editor.set_caret_column(col + query.length())
		editor.center_viewport_to_caret()


# ------------------------------------------------------------------ TapeDeck link

## TapeDeck's library folder: the one picked in TapeDeck (its settings), else the default.
static func tapedeck_library() -> String:
	if not tapedeck_root_override.is_empty():
		return tapedeck_root_override
	var settings := OS.get_environment("APPDATA").path_join("TapeDeck").path_join("TapeDeck.settings")
	var xml := InkStore.read_text(settings)
	var at := xml.find("name=\"libraryFolder\"")
	if at >= 0:
		var v := xml.find("val=\"", at)
		if v >= 0:
			var folder := xml.substr(v + 5, xml.find("\"", v + 5) - v - 5).xml_unescape()
			if DirAccess.dir_exists_absolute(folder):
				return folder
	return OS.get_system_dir(OS.SYSTEM_DIR_DOCUMENTS).path_join("TapeDeck Library")


## [{book, song, id}] from TapeDeck's book.json files.
static func tapedeck_songs() -> Array:
	var out: Array = []
	var root := tapedeck_library()
	for d in DirAccess.get_directories_at(root):
		var data = JSON.parse_string(InkStore.read_text(root.path_join(d).path_join("book.json")))
		if data is Dictionary:
			for song in data.get("songs", []):
				out.append({"book": str(data.get("title", d)), "song": str(song.get("title", "")), "id": str(song.get("id", ""))})
	return out


func tapedeck_dialog() -> void:
	if page.is_empty():
		return
	save_now()
	var v := _overlay(640)
	v.add_child(InkUI.px("LINK TO TAPEDECK", 16))
	var linked := str(page.get("tapedeck", ""))
	var info := InkUI.label("", 14, InkUI.MUTED)
	info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(info)
	var songs := tapedeck_songs()
	if linked.is_empty():
		info.text = "Pick the TapeDeck song these lyrics are for. TapeDeck then shows them beside the tracks while you record (View > Lyrics from InkWell). A page with the same title as a song shows up there even without a link."
	else:
		info.text = "Linked to %s. TapeDeck shows this page beside the tracks (View > Lyrics from InkWell)." % page.get("tapedeck_song", "a TapeDeck song")
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size.y = list_height(380.0)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	v.add_child(scroll)
	var list := InkUI.vbox(2)
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(list)
	if songs.is_empty():
		var none := InkUI.label("No TapeDeck songs found in %s." % tapedeck_library().replace("/", "\\"), 14, InkUI.MUTED)
		none.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART   # (a long path must not widen the dialog)
		none.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		list.add_child(none)
	var last_book := ""
	for sg in songs:
		if sg.book != last_book:
			last_book = sg.book
			list.add_child(InkUI.margin(InkUI.px(str(sg.book).to_upper(), 8, InkUI.MUTED), 4, 8, 0, 2))
		var b := Button.new()
		b.name = "Song_" + str(sg.song)
		b.text = str(sg.song) + ("    (linked)" if sg.id == linked else "")
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.focus_mode = Control.FOCUS_NONE
		if AppPhone.is_phone():
			b.custom_minimum_size.y = InkUI.TOUCH
		b.add_theme_font_size_override("font_size", 16)
		b.add_theme_color_override("font_color", InkUI.HEADING)
		b.add_theme_stylebox_override("normal", InkUI.pad_box(InkUI.GOLD_LIGHT if sg.id == linked else Color(0, 0, 0, 0), InkUI.INK if sg.id == linked else Color(0, 0, 0, 0), 10, 6))
		b.add_theme_stylebox_override("hover", InkUI.pad_box(InkUI.PAPER_HI, InkUI.BORDER, 10, 6))
		b.pressed.connect(func():
			page["tapedeck"] = sg.id
			page["tapedeck_song"] = "%s / %s" % [sg.book, sg.song]
			dirty = true
			save_now()
			close_overlay()
			_save_caret_then(func(): open_page(book_id, str(page.id)))
			flash("Linked to %s in TapeDeck" % sg.song))
		list.add_child(b)
	var row := InkUI.hbox(10)
	if not linked.is_empty():
		var un := InkUI.button("UNLINK")
		un.pressed.connect(func():
			page.erase("tapedeck")
			page.erase("tapedeck_song")
			dirty = true
			save_now()
			close_overlay()
			_save_caret_then(func(): open_page(book_id, str(page.id))))
		row.add_child(un)
	row.add_child(InkUI.spacer())
	var close := InkUI.button("CLOSE")
	close.pressed.connect(close_overlay)
	row.add_child(close)
	v.add_child(row)


# ------------------------------------------------------------------ .inkbook

## Where SEND puts a book's file: Documents/InkWell Exports on a PC; Download on a phone (where
## Quick Share, browsers and email put files, so it's easy to pass on).
static func send_dir() -> String:
	if not export_dir_override.is_empty():
		return export_dir_override
	if AppPhone.is_android():
		return "/storage/emulated/0/Download"
	return OS.get_system_dir(OS.SYSTEM_DIR_DOCUMENTS).path_join("InkWell Exports")


## SEND: the book - every page and its history - packed into one .inkbook file, to move it to
## another device or keep as a backup. Sending the same book again replaces its old file.
## Desktop opens the folder; a phone says where it went. Returns the file's path ("" = failed).
func send_book(book: Dictionary) -> String:
	if book.is_empty():
		return ""
	save_now()
	var dir := send_dir()
	DirAccess.make_dir_recursive_absolute(dir)
	var file_name := InkStore.safe_name(str(book.title))
	if file_name.is_empty():
		file_name = "Book"
	var path := dir.path_join(file_name + ".inkbook")
	var tmp := path + ".part"
	var ok := store.export_book(book, tmp)
	if ok:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
		ok = DirAccess.rename_absolute(tmp, path) == OK
	if not ok:
		if FileAccess.file_exists(tmp):
			DirAccess.remove_absolute(tmp)
		flash("Couldn't write " + AppPhone.show_path(path))
		return ""
	if AppPhone.is_phone():
		flash("Saved to %s: %s" % ["Download" if export_dir_override.is_empty() else dir.get_file(), path.get_file()])
	else:
		flash("Saved %s in %s" % [path.get_file(), dir.get_file()])
		if export_dir_override.is_empty() and DisplayServer.get_name() != "headless":
			OS.shell_open(dir)
	return path


## IMPORT starts in Downloads when there is one (Quick Share, browsers and email put files
## there), else Documents.
static func import_start_dir() -> String:
	var dl := "/storage/emulated/0/Download" if AppPhone.is_android() else OS.get_system_dir(OS.SYSTEM_DIR_DOWNLOADS)
	if not dl.is_empty() and DirAccess.dir_exists_absolute(dl):
		return dl
	return OS.get_system_dir(OS.SYSTEM_DIR_DOCUMENTS)


func import_pack_dialog() -> void:
	_file_dialog("Import an InkWell book", "", DisplayServer.FILE_DIALOG_MODE_OPEN_FILE, import_pack, import_start_dir())


func export_pack(book: Dictionary, path: String) -> bool:
	save_now()
	var ok := store.export_book(book, path)
	flash(("Exported %s to %s" % [book.title, path.get_file()]) if ok else "Couldn't write " + path)
	return ok


func import_pack(path: String) -> Dictionary:
	save_now()
	var r := store.import_book(path)
	flash(str(r.message))
	if r.ok:
		open_book(str(r.book_id))
	return r


## A file (or, with FILE_DIALOG_MODE_OPEN_DIR, a folder) picker starting in `start`
## (default Documents). Tests find the FileDialog node it adds (named FilePicker) when there's no
## native dialog.
func _file_dialog(title: String, file_name: String, mode: int, done: Callable, start := "") -> void:
	if start.is_empty():
		start = OS.get_system_dir(OS.SYSTEM_DIR_DOCUMENTS)
	var dirs := mode == DisplayServer.FILE_DIALOG_MODE_OPEN_DIR
	var filters := PackedStringArray() if dirs else PackedStringArray(["*.inkbook ; InkWell book"])
	if DisplayServer.has_feature(DisplayServer.FEATURE_NATIVE_DIALOG_FILE) and not AppPhone.is_android():   # (Android's picker hands back content:// links, not files)
		DisplayServer.file_dialog_show(title, start, file_name, false, mode, filters,
			func(ok: bool, paths: PackedStringArray, _filter: int):
				if ok and paths.size() > 0:
					done.call(paths[0]))
		return
	var fd := FileDialog.new()
	fd.name = "FilePicker"
	fd.access = FileDialog.ACCESS_FILESYSTEM
	fd.file_mode = FileDialog.FILE_MODE_SAVE_FILE if mode == DisplayServer.FILE_DIALOG_MODE_SAVE_FILE else \
		(FileDialog.FILE_MODE_OPEN_DIR if dirs else FileDialog.FILE_MODE_OPEN_FILE)
	fd.filters = filters
	fd.dir_selected.connect(func(p): done.call(p); fd.queue_free())
	fd.current_dir = start
	fd.current_file = file_name
	fd.title = title
	fd.file_selected.connect(func(p): done.call(p); fd.queue_free())
	fd.canceled.connect(fd.queue_free)
	add_child(fd)
	fd.popup_centered(Vector2i(800, 560)) if not AppPhone.is_phone() else fd.popup_centered_ratio(0.96)


# ------------------------------------------------------------------ shared bars

const MORE_BUTTON_ID := 900   # MORE menu ids for folded buttons (below: a folded menu's own ids)


## Wooden top bar: INKWELL, breadcrumbs (clickable), then the given buttons.
func top_bar(crumbs: Array, buttons: Array) -> Control:
	var bar := PanelContainer.new()
	var s := InkUI.box(InkUI.WOOD, InkUI.INK, 0)
	s.border_width_bottom = 2
	s.content_margin_left = 16 if not AppPhone.is_phone() else 8
	s.content_margin_right = 16 if not AppPhone.is_phone() else 8
	s.content_margin_top = 10 if not AppPhone.is_phone() else 4   # (phone buttons are 44 px tall)
	s.content_margin_bottom = 10 if not AppPhone.is_phone() else 4
	bar.add_theme_stylebox_override("panel", s)
	var row := InkUI.hbox(14)
	bar.add_child(row)
	# Wordmark art is 160x32 delivered at 4x; drawn at 1x art size (nearest) to fit the bar.
	var logo := TextureRect.new()
	logo.texture = preload("res://assets/icon/logo_wordmark.png")
	logo.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	logo.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT
	logo.custom_minimum_size = Vector2(160, 32)
	logo.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	logo.tooltip_text = "InkWell"
	row.add_child(logo)
	# Phone: the wordmark only on the shelf; elsewhere the crumbs need the room.
	logo.visible = not AppPhone.is_phone() or crumbs.size() <= 1
	var middle: Array = []   # [slash, crumb] pairs that can go when the window is very narrow
	for i in crumbs.size():
		var slash := InkUI.px("/", 8, InkUI.ON_WOOD)
		row.add_child(slash)
		var c: Array = crumbs[i]
		var last := i == crumbs.size() - 1
		if c.size() > 1 and not last:
			var b := Button.new()
			b.text = str(c[0])
			b.flat = true
			b.focus_mode = Control.FOCUS_NONE
			b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
			b.add_theme_font_override("font", InkUI.pixel_font)
			b.add_theme_font_size_override("font_size", 8)
			b.add_theme_color_override("font_color", InkUI.ON_WOOD)
			b.add_theme_color_override("font_hover_color", InkUI.GOLD_LIGHT)
			if AppPhone.is_phone():
				b.custom_minimum_size.y = InkUI.TOUCH
			b.pressed.connect(c[1])
			b.clip_text = i > 0
			if i > 0:
				b.custom_minimum_size.x = mini(int(InkUI.pixel_font.get_string_size(b.text, HORIZONTAL_ALIGNMENT_LEFT, -1, 8).x) + 8, 180)
				middle.append([slash, b])
			row.add_child(b)
		else:
			var l := InkUI.px(str(c[0]), 8, InkUI.GOLD_LIGHT if last else InkUI.ON_WOOD)
			if last:
				# The page/book title gives way (clips) before any button does.
				l.clip_text = true
				l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
				l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				l.custom_minimum_size.x = 40
			row.add_child(l)
	if crumbs.is_empty() or crumbs[crumbs.size() - 1].size() > 1:
		row.add_child(InkUI.spacer())
	for b in buttons:
		row.add_child(b)
	# Narrow window: buttons that don't fit (leftmost first - the main action on the right stays)
	# move into a MORE menu instead of pushing the window wider.
	var more := InkUI.button("MORE", "dark")
	more.name = "TopMore"
	more.tooltip_text = "More actions"
	var menu := PopupMenu.new()
	more.add_child(menu)
	row.add_child(more)
	row.move_child(more, row.get_child_count() - buttons.size() - 1)
	# A folded button that is itself a menu (the page's "..." - "menu_fill"/"menu_act" metas) lists
	# its items here directly instead of one entry that opens a second menu.
	menu.id_pressed.connect(func(id: int):
		if id >= MORE_BUTTON_ID:
			buttons[id - MORE_BUTTON_ID].pressed.emit()
			return
		for b in buttons:
			if not b.visible and b.has_meta("menu_act"):
				b.get_meta("menu_act").call(id)
				return)
	more.pressed.connect(func():
		menu.clear()
		for c in menu.get_children():
			menu.remove_child(c)
			c.queue_free()
		for i in buttons.size():
			if buttons[i].visible:
				continue
			if buttons[i].has_meta("menu_fill"):
				if menu.item_count > 0:
					menu.add_separator()
				buttons[i].get_meta("menu_fill").call(menu)
			else:
				menu.add_item(buttons[i].text.get_slice("   ", 0), MORE_BUTTON_ID + i)
		menu.position = Vector2i(more.global_position + Vector2(0, more.size.y + 2))
		menu.popup())
	InkUI.on_width(bar, func(_width: float):
		# Measure against the window, not the bar: an over-wide bar is exactly what we prevent.
		for pair in middle:
			pair[0].visible = true
			pair[1].visible = true
		var fixed_w := 0.0
		for c in row.get_children():
			if not c in buttons and c != more and c is Control:
				fixed_w += (c as Control).get_combined_minimum_size().x + 14.0
		var room := get_viewport_rect().size.x - 32.0 - fixed_w - 24.0   # a little slack
		var need := 0.0
		for b in buttons:
			need += (b as Control).get_combined_minimum_size().x + 14.0
		var hidden := 0
		var more_w := more.get_combined_minimum_size().x + 14.0
		for b in buttons:
			b.visible = true
		# A button with the "pin" meta (the screen's main action, e.g. TODAY) never folds away.
		var foldable: Array = buttons.filter(func(b): return not b.get_meta("pin", false))
		var keep := 0 if (AppPhone.is_phone() and buttons.size() > 1) or foldable.size() < buttons.size() else 1
		while need > room and hidden < foldable.size() - keep:
			need -= (foldable[hidden] as Control).get_combined_minimum_size().x + 14.0
			foldable[hidden].visible = false
			hidden += 1
			if hidden == 1:
				need += more_w
		more.visible = hidden > 0
		# Still too tight: drop the middle crumbs (book name); Esc / SHELF still go back.
		for pair in middle:
			if need <= room:
				break
			need -= pair[0].get_combined_minimum_size().x + pair[1].get_combined_minimum_size().x + 28.0
			pair[0].visible = false
			pair[1].visible = false)
	return bar

## Phone: a drag that starts on a card (panel, colour block) inside a scroll area scrolls it. Those
## controls stop touches by default, so the ScrollContainer never saw the drag. Anything that
## handles its own taps (gui_input connected), and dialog panels (not inside a scroll), keep STOP.
func _touch_scroll_through(n: Node) -> void:
	if not is_instance_valid(n) or not (n is PanelContainer or n is Panel or n is ColorRect or n is TextureRect):
		return
	var c := n as Control
	if c.mouse_filter != Control.MOUSE_FILTER_STOP or not c.get_signal_connection_list("gui_input").is_empty():
		return
	var p := c.get_parent()
	while p != null:
		if p is ScrollContainer:
			c.mouse_filter = Control.MOUSE_FILTER_PASS
			return
		if p.has_meta("overlay"):
			return
		p = p.get_parent()
