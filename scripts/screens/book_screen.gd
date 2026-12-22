class_name InkBookScreen
extends RefCounted

## BOOK: the page list (tracklist). Click a row to open it; drag a row to reorder.


static func build(app: InkApp, root: VBoxContainer) -> void:
	var book := app.current_book()
	if str(book.kind) == "journal":
		InkJournal.build(app, root)
		return
	var settings := InkUI.button("EDIT BOOK", "dark")
	settings.name = "EditBook"
	settings.tooltip_text = "Title, kind, colour, lyric tools"
	settings.pressed.connect(func(): app.book_dialog(book))
	var buttons: Array = [settings]
	var scratch: bool = book.id == InkStore.SCRAPS_ID   # one running page: no + PAGE
	if not scratch:
		var new_page := InkUI.button("+ PAGE", "gold")
		new_page.name = "NewPage"
		new_page.tooltip_text = "New page in this book (Ctrl+N)"
		new_page.pressed.connect(app.new_page)
		buttons.append(new_page)
	root.add_child(app.top_bar([["SHELF", app.show_shelf], [str(book.title).to_upper()]], buttons))

	var p := InkUI.panel(InkUI.PAPER, 0)
	p.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var m := 16 if not AppPhone.is_phone() else 8
	root.add_child(InkUI.margin(p, m, m, m, m))
	p.get_parent().size_flags_vertical = Control.SIZE_EXPAND_FILL
	var col := InkUI.vbox(0)
	p.add_child(col)

	var head := InkUI.hbox(14)
	var sw := Panel.new()
	sw.custom_minimum_size = Vector2(28, 28)
	sw.add_theme_stylebox_override("panel", InkUI.box(InkUI.book_colour(int(book.colour)), InkUI.INK, 2))
	head.add_child(sw)
	var title := InkUI.px(str(book.title).to_upper(), 16)
	title.clip_text = true
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	title.custom_minimum_size.x = 60
	if AppPhone.is_phone():
		title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(title)
	var kind := InkUI.px(str(book.kind).to_upper(), 8, InkUI.INK)
	kind.add_theme_stylebox_override("normal", InkUI.pad_box(InkUI.PAPER_HI, InkUI.INK, 5, 4))
	head.add_child(kind)
	var note := InkUI.label(str(book.note) if not str(book.note).is_empty() else "Drag pages to reorder.", 14, InkUI.MUTED)
	note.clip_text = true
	note.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(note)
	note.visible = not AppPhone.is_phone()   # phone: no room beside the title
	head.add_child(InkUI.label("%d page%s" % [book.pages.size(), "" if book.pages.size() == 1 else "s"], 14, InkUI.MUTED))
	col.add_child(InkUI.margin(head, 20 if not AppPhone.is_phone() else 12, 16, 20 if not AppPhone.is_phone() else 12, 14))
	var rule := ColorRect.new()
	rule.color = InkUI.BORDER
	rule.custom_minimum_size.y = 2
	col.add_child(rule)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	col.add_child(scroll)
	var list := InkUI.vbox(0)
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(InkUI.margin(list, 12, 6, 12, 12))
	list.get_parent().size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if book.pages.is_empty():
		list.add_child(InkUI.margin(InkUI.label("No pages yet - Ctrl+N or + PAGE starts one.", 16, InkUI.MUTED), 10, 20, 10, 0))
	for i in book.pages.size():
		list.add_child(_row(app, book, i))


static func _row(app: InkApp, book: Dictionary, i: int) -> Control:
	var entry: Dictionary = book.pages[i]
	var sum := app.store.page_summary(book, entry)
	var b := Button.new()
	b.name = "Page_" + str(sum.title)
	b.focus_mode = Control.FOCUS_NONE
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.custom_minimum_size.y = 62
	var line := InkUI.box(Color(0, 0, 0, 0), Color(0, 0, 0, 0), 0)
	line.border_width_bottom = 1
	line.border_color = Color(InkUI.BORDER, 0.45)
	b.add_theme_stylebox_override("normal", line)
	var hover := line.duplicate()
	hover.bg_color = Color(InkUI.PAPER_HI, 0.7)
	b.add_theme_stylebox_override("hover", hover)
	b.add_theme_stylebox_override("pressed", hover)
	var row := InkUI.hbox(14)
	row.set_anchors_preset(Control.PRESET_FULL_RECT)
	row.offset_left = 10
	row.offset_right = -10
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var no := InkUI.px("%02d" % (i + 1), 8, InkUI.MUTED)
	no.custom_minimum_size.x = 28
	row.add_child(no)
	var texts := InkUI.vbox(2)
	texts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	texts.alignment = BoxContainer.ALIGNMENT_CENTER
	var t := InkUI.label(str(sum.title), 17, InkUI.HEADING)
	t.clip_text = true
	texts.add_child(t)
	var first := InkUI.label(str(sum.first) if not str(sum.first).is_empty() else "empty", 14, InkUI.MUTED)
	first.clip_text = true
	texts.add_child(first)
	row.add_child(texts)
	var chip := InkUI.chip(str(sum.status))
	chip.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(chip)
	var wc := InkUI.label("%d words" % sum.words, 14, InkUI.MUTED)
	wc.custom_minimum_size.x = 80
	wc.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	row.add_child(wc)
	var dt := InkUI.label(InkUI.when(str(sum.updated)), 14, InkUI.MUTED)
	dt.custom_minimum_size.x = 110
	dt.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	row.add_child(dt)
	if AppPhone.is_phone():
		# phone: words and date go under the title instead of in columns
		wc.visible = false
		dt.visible = false
		first.text = "%d words  ·  %s" % [sum.words, dt.text]
	for c in row.get_children():
		c.mouse_filter = Control.MOUSE_FILTER_IGNORE
		for cc in c.get_children():
			cc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(row)
	var page_id: String = entry.id
	b.pressed.connect(func(): app.open_page(book.id, page_id))
	# Drag to reorder: drop on a row = take its place.
	b.set_drag_forwarding(
		func(_pos):
			var preview := InkUI.label(str(sum.title), 17, InkUI.INK)
			preview.add_theme_stylebox_override("normal", InkUI.pad_box(InkUI.GOLD_LIGHT, InkUI.INK, 10, 6))
			b.set_drag_preview(preview)
			return {"ink_page": page_id},
		func(_pos, data): return data is Dictionary and data.has("ink_page") and data.ink_page != page_id,
		func(_pos, data):
			app.store.move_page(book, str(data.ink_page), i)
			app.open_book(book.id))
	return b
