class_name InkSidebar
extends RefCounted

## The left sidebar on book and page screens: Scratch pinned on top, every book, and the open
## book's pages folded out under it - click any of them to go straight there without going back
## to the shelf. Ctrl+\ shows/hides it; it steps aside on narrow windows and in focus mode.

const WIDTH := 250.0
const MIN_WINDOW := 900.0   # logical window width below which the sidebar hides itself
const BG := Color("2f2124")
const MUTED_ON_DARK := Color("b99b7c")


static func build(app: InkApp) -> Control:
	var panel := PanelContainer.new()
	panel.name = "Sidebar"
	panel.custom_minimum_size.x = WIDTH
	var ps := InkUI.box(BG, InkUI.INK, 0)
	ps.border_width_right = 2
	panel.add_theme_stylebox_override("panel", ps)
	var col := InkUI.vbox(0)
	panel.add_child(col)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	col.add_child(scroll)
	var list := InkUI.vbox(2)
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(InkUI.margin(list, 10, 12, 10, 12))
	list.get_parent().size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var current_page := str(app.page.get("id", "")) if app.screen == "page" else ""
	var scratch := app.store.find_book(InkStore.SCRAPS_ID)
	if not scratch.is_empty():
		var sb := _book_row(scratch, app.book_id == scratch.id, false)
		sb.name = "Side_Scratch"
		sb.tooltip_text = "Scratch paper - loose lines and hooks (Ctrl+J)"
		sb.pressed.connect(app.jot)
		list.add_child(sb)

	var head := InkUI.px("BOOKS", 8, MUTED_ON_DARK)
	list.add_child(InkUI.margin(head, 8, 12, 8, 4))
	for b in app.store.books:
		if b.id == InkStore.SCRAPS_ID:
			continue
		var open: bool = b.id == app.book_id
		var row := _book_row(b, open, true)
		row.name = "Side_" + str(b.title)
		var id: String = b.id
		row.pressed.connect(func(): app.open_book(id))
		list.add_child(row)
		if open:
			var entries: Array = b.pages.duplicate()
			var journal := str(b.kind) == "journal"
			if journal:   # newest day first
				entries.sort_custom(func(x, y): return str(x.file) > str(y.file))
			for e in entries:
				list.add_child(_page_row(app, b, e, e.id == current_page, journal))
			if entries.is_empty():
				list.add_child(InkUI.margin(InkUI.label("no pages yet", 14, MUTED_ON_DARK), 38, 2, 8, 4))

	var foot := InkUI.hbox(6)
	var add_page := _foot_button("+ PAGE", "New page in this book - in a journal, today's page (Ctrl+N)")
	add_page.name = "SideNewPage"
	add_page.pressed.connect(app.new_page)
	add_page.visible = app.book_id != InkStore.SCRAPS_ID   # Scratch is one running page
	foot.add_child(add_page)
	var add_book := _foot_button("+ BOOK", "New book")
	add_book.pressed.connect(func(): app.book_dialog({}))
	foot.add_child(add_book)
	var fs := PanelContainer.new()
	var fst := InkUI.box(Color(0, 0, 0, 0.15), Color(0, 0, 0, 0), 0)
	fst.border_width_top = 2
	fst.border_color = Color(0, 0, 0, 0.4)
	fst.content_margin_left = 10
	fst.content_margin_right = 10
	fst.content_margin_top = 8
	fst.content_margin_bottom = 8
	fs.add_theme_stylebox_override("panel", fst)
	fs.add_child(foot)
	col.add_child(fs)
	return panel


static func _row_style(b: Button, current: bool, indent: int) -> void:
	b.focus_mode = Control.FOCUS_NONE
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.clip_text = true
	b.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	var normal := InkUI.pad_box(InkUI.GOLD if current else Color(0, 0, 0, 0), InkUI.INK if current else Color(0, 0, 0, 0), 8, 5)
	normal.content_margin_left = indent
	var hover := InkUI.pad_box(InkUI.GOLD_LIGHT if current else Color(1, 1, 1, 0.07), InkUI.INK if current else Color(0, 0, 0, 0), 8, 5)
	hover.content_margin_left = indent
	for st in ["normal", "focus"]:
		b.add_theme_stylebox_override(st, normal)
	b.add_theme_stylebox_override("hover", hover)
	b.add_theme_stylebox_override("pressed", hover)
	var fg := InkUI.INK if current else InkUI.ON_WOOD
	for k in ["font_color", "font_focus_color", "font_pressed_color"]:
		b.add_theme_color_override(k, fg)
	b.add_theme_color_override("font_hover_color", InkUI.INK if current else InkUI.GOLD_LIGHT)


static func _dot(b: Button, colour: Color, x: float, size: float, striped := false) -> void:
	var d := Panel.new()
	var st := InkUI.box(colour, InkUI.INK, 2)
	d.add_theme_stylebox_override("panel", st)
	d.mouse_filter = Control.MOUSE_FILTER_IGNORE
	d.set_anchors_preset(Control.PRESET_CENTER_LEFT)
	d.offset_left = x
	d.offset_right = x + size
	d.offset_top = -size / 2.0
	d.offset_bottom = size / 2.0
	if striped:
		d.tooltip_text = ""
		st.bg_color = Color("e9d7aa")
	b.add_child(d)


static func _book_row(book: Dictionary, open: bool, show_count: bool) -> Button:
	var b := Button.new()
	b.text = str(book.title)
	b.add_theme_font_size_override("font_size", 15)
	_row_style(b, false, 34)
	if open:
		b.add_theme_color_override("font_color", InkUI.GOLD_LIGHT)
	_dot(b, InkUI.book_colour(int(book.get("colour", 0))), 10, 14, book.id == InkStore.SCRAPS_ID)
	if show_count:
		var n := Label.new()
		n.text = str(book.pages.size())
		n.add_theme_font_override("font", InkUI.pixel_font)
		n.add_theme_font_size_override("font_size", 8)
		n.add_theme_color_override("font_color", MUTED_ON_DARK)
		n.mouse_filter = Control.MOUSE_FILTER_IGNORE
		n.set_anchors_preset(Control.PRESET_CENTER_RIGHT)
		n.offset_left = -30
		n.offset_right = -8
		n.offset_top = -5
		n.offset_bottom = 5
		n.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		b.add_child(n)
		var st: StyleBoxFlat = b.get_theme_stylebox("normal")
		st.content_margin_right = 34
	return b


static func _page_row(app: InkApp, book: Dictionary, entry: Dictionary, current: bool, journal: bool) -> Button:
	var sum := app.store.page_summary(book, entry)
	var b := Button.new()
	var title := str(sum.title)
	b.text = InkJournal.short_date(title) if journal else title
	b.name = "SidePage_" + title
	if not str(sum.conflict).is_empty():   # a sync conflict copy
		b.text += "  ·  %s's" % str(sum.conflict)
		b.name = "SidePage_%s (%s)" % [title, str(sum.conflict)]
	b.tooltip_text = title
	b.add_theme_font_size_override("font_size", 14)
	_row_style(b, current, 50)
	if not journal:
		var status := str(InkStore._parse_page(InkStore.read_text(app.store.page_path(book, entry))).get("status", "draft"))
		_dot(b, InkUI.STATUS_FILL.get(status, InkUI.PAPER), 32, 10)
	var id: String = entry.id
	var bid: String = book.id
	b.pressed.connect(func(): app.open_page(bid, id))
	return b


static func _foot_button(text: String, tip: String) -> Button:
	var b := Button.new()
	b.text = text
	b.tooltip_text = tip
	b.flat = true
	b.focus_mode = Control.FOCUS_NONE
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.add_theme_font_override("font", InkUI.pixel_font)
	b.add_theme_font_size_override("font_size", 8)
	b.add_theme_color_override("font_color", MUTED_ON_DARK)
	b.add_theme_color_override("font_hover_color", InkUI.GOLD_LIGHT)
	return b
