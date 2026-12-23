class_name InkShelfScreen
extends RefCounted

## SHELF, laid out like TapeDeck's library so the two apps feel the same: a bookcase (Scratch
## first, every book, then a dashed + for a new one), a paper card for the selected book (its
## pages - click one to open it - and OPEN / + PAGE / EDIT / DELETE) and SAVED IN at the bottom.
## Click a book = select it; double-click, Enter or OPEN = open it where you left off.
## Keys: arrows pick a book, 1-9 open that page, F2 edits the book, Delete deletes (asks first).


static func build(app: InkApp, root: VBoxContainer) -> void:
	var imp := InkUI.button("IMPORT", "dark")
	imp.tooltip_text = "Bring in an .inkbook (a book sent from InkWell on another device)"
	imp.name = "ImportBook"
	imp.pressed.connect(app.import_pack_dialog)
	var send := InkUI.button("SEND", "dark")
	send.name = "SendBook"
	send.tooltip_text = "Pack the selected book into one file (every page and its history) to move it to another device or keep as a backup - saved in %s" % ("Download" if AppPhone.is_phone() else "Documents/InkWell Exports")
	send.pressed.connect(func(): app.send_book(app.store.find_book(app.shelf_selection())))
	var settings := InkUI.button("SETTINGS", "dark")
	settings.name = "ShelfSettings"
	settings.tooltip_text = "Writing font, text size, display size, spellcheck, sync with your phone (Ctrl+,)"
	settings.pressed.connect(app.settings_dialog)
	var buttons: Array = [imp, send, settings]
	if AppPhone.is_phone():   # SYNC with the PC (pairs first if needed); never folded into MORE
		var sy := InkUI.button("SYNC", "dark")
		sy.name = "ShelfSync"
		sy.tooltip_text = "Sync this library with InkWell on your PC, over your Wi-Fi"
		sy.set_meta("pin", true)
		sy.pressed.connect(func(): app.sync.sync_tap())
		buttons.append(sy)
	root.add_child(app.top_bar([["SHELF"]], buttons))

	var main := InkUI.hbox(10)
	main.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(InkUI.margin(main, 10, 10, 10, 10))
	main.get_parent().size_flags_vertical = Control.SIZE_EXPAND_FILL

	var left := InkUI.vbox(6)
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	main.add_child(left)
	var scroll := ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	left.add_child(scroll)
	if app.store.books.size() <= 1:   # only Scratch: say what to do first
		left.add_child(_first_run_hint(app))
	var case := InkBookcase.new()
	case.name = "Bookcase"
	case.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(case)
	scroll.resized.connect(func():
		case.view_h = scroll.size.y
		case.queue_sort())

	var sel := app.shelf_selection()
	for b in app.store.books:
		var spine := InkSpine.new(b, b.id == sel)
		spine.name = "Spine_" + str(b.title)
		var id: String = b.id
		spine.pressed.connect(func(): app.shelf_select(id))
		spine.open_requested.connect(func(): app.shelf_open(id))
		spine.menu_requested.connect(func():
			app.shelf_select(id)
			_book_menu(app, spine, id))
		case.add_child(spine)
	var add := InkBookcase.AddSlot.new()
	add.name = "AddBook"
	add.tooltip_text = "New book - lyrics, poems or a journal"
	add.pressed.connect(func(): app.book_dialog({}))
	case.add_child(add)

	var card := InkUI.vbox(0)
	card.name = "ShelfCard"
	main.add_child(card)
	app.shelf_card = card
	fill_card(app)
	# Same width rule as TapeDeck's card; a narrow window gives the books the room (a click
	# then opens the book straight away).
	InkUI.on_width(main, func(w: float):
		card.custom_minimum_size.x = clampf(w * 0.4, 340.0, 470.0)
		card.visible = w >= 700.0)

	root.add_child(_footer(app))


## Under an empty shelf: how to start (phone: no Ctrl wording, and IMPORT right here since the
## phone's top bar folds it into MORE).
static func _first_run_hint(app: InkApp) -> Control:
	var phone := AppPhone.is_phone()
	var box := InkUI.vbox(10)
	box.name = "FirstRunHint"
	var l := InkUI.label("+ new book  ·  IMPORT a book from another device" if phone else "+ new book  ·  Ctrl+K find anything  ·  IMPORT a book from another device", 15, InkUI.ON_WOOD)
	l.name = "FirstRunText"
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(l)
	if phone:
		var imp := InkUI.button("IMPORT", "dark")
		imp.name = "HintImport"
		imp.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		imp.pressed.connect(app.import_pack_dialog)
		box.add_child(imp)
	return InkUI.margin(box, 12, 4, 12, 10)


## The selected book's card: colour strip, title, what it is, its pages, and the actions.
static func fill_card(app: InkApp) -> void:
	var holder: VBoxContainer = app.shelf_card
	if holder == null or not is_instance_valid(holder):
		return
	for c in holder.get_children():
		holder.remove_child(c)
		c.queue_free()
	var book := app.store.find_book(app.shelf_selection())
	if book.is_empty():
		return
	var scratch: bool = book.id == InkStore.SCRAPS_ID
	var journal := str(book.kind) == "journal"
	var panel := PanelContainer.new()
	panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	panel.add_theme_stylebox_override("panel", InkUI.box(InkUI.PAPER, InkUI.INK, 2, 0, 4))
	holder.add_child(panel)
	var col := InkUI.vbox(0)
	panel.add_child(col)
	var strip := ColorRect.new()
	strip.color = InkUI.BORDER if scratch else InkUI.book_colour(int(book.colour))
	strip.custom_minimum_size.y = 6
	col.add_child(strip)
	var inner := InkUI.vbox(10)
	inner.size_flags_vertical = Control.SIZE_EXPAND_FILL
	col.add_child(InkUI.margin(inner, 12, 12, 12, 12))
	inner.get_parent().size_flags_vertical = Control.SIZE_EXPAND_FILL

	var title := InkUI.px(str(book.title).to_upper(), 16)
	title.name = "CardTitle"
	title.clip_text = true
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	inner.add_child(title)

	var summaries: Array = []
	var newest := ""
	var words := 0
	for e in book.pages:
		var sum := app.store.page_summary(book, e)
		summaries.append(sum)
		words += int(sum.words)
		if str(sum.updated) > newest:
			newest = str(sum.updated)
	var meta := InkUI.hbox(8)
	var note := str(book.get("note", ""))
	var sub_text := note if not note.is_empty() else ("%d words" % words) + ("  -  edited " + InkUI.when(newest) if not newest.is_empty() else "")
	var sub := InkUI.label(sub_text, 13, InkUI.MUTED)
	sub.clip_text = true
	sub.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	meta.add_child(sub)
	var n: int = book.pages.size()
	var badge := InkUI.px("%s  -  %d %s" % ["SCRATCH" if scratch else str(book.kind).to_upper(), n, "PAGE" if n == 1 else "PAGES"], 8, InkUI.INK)
	badge.add_theme_stylebox_override("normal", InkUI.pad_box(InkUI.GOLD_LIGHT, InkUI.INK, 6, 4))
	meta.add_child(badge)
	inner.add_child(meta)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	inner.add_child(scroll)
	var list := InkUI.vbox(6)
	list.name = "CardPages"
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(list)
	var last := app.last_page_in(book)
	for i in summaries.size():
		list.add_child(_page_row(app, book, summaries[i], i, str(summaries[i].id) == last, journal))
	if summaries.is_empty():
		var none := InkUI.label("No pages yet. %s starts one." % ("TODAY" if journal else "+ PAGE"), 14, InkUI.MUTED)
		none.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		list.add_child(InkUI.margin(none, 4, 6, 4, 0))

	# OPEN | + PAGE | EDIT   ...   DELETE (set apart, so it isn't hit by accident)
	var row := InkUI.hbox(6)
	var open := InkUI.button("OPEN", "gold")
	open.name = "CardOpen"
	open.tooltip_text = "Where you left off in this book (Enter, or double-click the book)"
	var id: String = book.id
	open.pressed.connect(func(): app.shelf_open(id))
	var add := InkUI.button("TODAY" if journal else "+ PAGE", "dark")
	add.name = "CardNewPage"
	add.tooltip_text = "Today's entry (Ctrl+N)" if journal else "New page in this book (Ctrl+N)"
	add.pressed.connect(func():
		app.shelf_book = id
		app.new_page())
	var edit := InkUI.button("EDIT", "dark")
	edit.name = "CardEdit"
	edit.tooltip_text = "Title, kind, colour, lyric tools (F2)"
	edit.pressed.connect(func(): app.book_dialog(book))
	add.visible = not scratch   # Scratch is one running page
	for b in [open, add, edit]:
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.custom_minimum_size.y = 40   # same height as TapeDeck's card buttons
		row.add_child(b)
	if not scratch:
		var gap := Control.new()
		gap.custom_minimum_size.x = 12
		row.add_child(gap)
		var del := InkUI.button("DELETE", "red")
		del.name = "CardDelete"
		del.tooltip_text = "Move this book to .trash in your library (Delete)"
		del.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		del.custom_minimum_size.y = 40
		del.pressed.connect(func(): app.delete_book_dialog(book))
		row.add_child(del)
	inner.add_child(row)


static func _page_row(app: InkApp, book: Dictionary, sum: Dictionary, i: int, last: bool, journal: bool) -> Button:
	var b := Button.new()
	var title := InkJournal.short_date(str(sum.title)) if journal else str(sum.title)
	b.name = "CardPage_" + str(sum.title)
	if not str(sum.conflict).is_empty():   # a sync conflict copy
		title += "  ·  %s's version" % str(sum.conflict)
		b.name = "CardPage_%s (%s)" % [str(sum.title), str(sum.conflict)]
	b.focus_mode = Control.FOCUS_NONE
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.tooltip_text = ("Where you left off - " if last else "") + (str(sum.first) if not str(sum.first).is_empty() else "Open")
	var fill := InkUI.GOLD_LIGHT if last else InkUI.PAPER_HI
	b.add_theme_stylebox_override("normal", InkUI.box(fill, InkUI.INK, 2))
	b.add_theme_stylebox_override("hover", InkUI.box(InkUI.GOLD_LIGHT, InkUI.INK, 2))
	b.add_theme_stylebox_override("pressed", InkUI.box(InkUI.GOLD, InkUI.INK, 2))
	b.custom_minimum_size.y = 40
	var row := InkUI.hbox(10)
	row.set_anchors_preset(Control.PRESET_FULL_RECT)
	row.offset_left = 10
	row.offset_right = -10
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var num := InkUI.px("%d." % (i + 1), 8, InkUI.MUTED)
	num.custom_minimum_size.x = 28
	num.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(num)
	var t := InkUI.label(title, 15, InkUI.HEADING)
	t.clip_text = true
	t.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	t.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(t)
	var w := InkUI.label("%d w" % int(sum.words) if int(sum.words) > 0 else "EMPTY", 13, InkUI.MUTED)
	w.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(w)
	for c in row.get_children():
		c.mouse_filter = Control.MOUSE_FILTER_IGNORE
		c.size_flags_vertical = Control.SIZE_FILL
	b.add_child(row)
	var bid: String = book.id
	var pid: String = sum.id
	b.pressed.connect(func(): app.open_page(bid, pid))
	return b


static func _footer(app: InkApp) -> Control:
	var bar := PanelContainer.new()
	var s := InkUI.box(InkUI.WOOD, InkUI.INK, 0)
	s.border_width_top = 2
	s.content_margin_left = 12
	s.content_margin_right = 10
	s.content_margin_top = 6
	s.content_margin_bottom = 6
	bar.add_theme_stylebox_override("panel", s)
	var row := InkUI.hbox(14)
	bar.add_child(row)
	var label := InkUI.px("SAVED IN", 8, InkUI.GOLD_LIGHT)
	label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(label)
	var path := InkUI.label(AppPhone.show_path(app.store.root), 13, InkUI.ON_WOOD)
	path.name = "SavedIn"
	path.tooltip_text = "Every page is a plain-text Markdown file - open them in any editor"
	path.clip_text = true
	path.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	path.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	path.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(path)
	# "phone synced 2 min ago" (PC) / "last synced ..." (phone); nothing until something is paired.
	var st := app.sync.footer_text() if app.sync != null else ""
	if not st.is_empty():
		var sl := InkUI.label(st, 13, InkUI.GOLD_LIGHT)
		sl.name = "SyncStatus"
		sl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		sl.mouse_filter = Control.MOUSE_FILTER_PASS
		sl.tooltip_text = "Wi-Fi sync with your %s: SETTINGS > SYNC WITH %s" % (["phone", "PHONE"] if not AppPhone.is_phone() else ["PC", "PC"])
		row.add_child(sl)
		var tick := Timer.new()   # ("2 min ago" keeps up while the shelf is open)
		tick.wait_time = 30.0
		tick.autostart = true
		tick.timeout.connect(func(): sl.text = app.sync.footer_text())
		sl.add_child(tick)
		if AppPhone.is_phone():   # (no room for both on a phone: the folder is in SETTINGS)
			label.visible = false
			path.visible = false
			sl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var open := InkUI.button("OPEN FOLDER", "dark")
	open.visible = not AppPhone.is_phone()   # (no file manager to open on a phone)
	open.name = "OpenFolder"
	open.pressed.connect(func(): OS.shell_open(ProjectSettings.globalize_path(app.store.root)))
	row.add_child(open)
	return bar


## Right-click a book: the same actions as the card.
static func _book_menu(app: InkApp, spine: Control, id: String) -> void:
	var book := app.store.find_book(id)
	var menu := PopupMenu.new()
	menu.name = "BookMenu"
	menu.add_item("Open", 1)
	if id != InkStore.SCRAPS_ID:
		menu.add_item("Today's entry" if str(book.kind) == "journal" else "New page", 2)
	menu.add_item("Edit book...", 3)
	menu.add_item("Send (one file)", 5)
	if id != InkStore.SCRAPS_ID:
		menu.add_separator()
		menu.add_item("Delete book...", 4)
	spine.add_child(menu)
	menu.id_pressed.connect(func(item: int):
		if item == 1:
			app.shelf_open(id)
		elif item == 2:
			app.shelf_book = id
			app.new_page()
		elif item == 3:
			app.book_dialog(app.store.find_book(id))
		elif item == 4:
			app.delete_book_dialog(app.store.find_book(id))
		elif item == 5:
			app.send_book(app.store.find_book(id)))
	menu.popup_hide.connect(menu.queue_free)
	menu.reset_size()
	var p := spine.get_global_mouse_position()
	menu.position = Vector2i(Vector2(minf(p.x, app.get_viewport_rect().size.x - menu.get_contents_minimum_size().x - 8.0), p.y + 2))
	menu.popup()
