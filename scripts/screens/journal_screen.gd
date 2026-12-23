class_name InkJournal
extends RefCounted

## A journal book: a month calendar (days you wrote are gold, today outlined) beside the entries,
## newest first. Click any day up to today to write in it; Ctrl+N / TODAY opens today's page.

const MONTHS := ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
const DAYS := ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]


## "2026-12-05" -> "Saturday, December 5, 2026"
static func long_date(date: String) -> String:
	if date.length() != 10 or date[4] != "-":
		return date
	var d := Time.get_datetime_dict_from_datetime_string(date + "T12:00:00", true)
	var wd := (int(d.weekday) + 6) % 7   # Time: 0 = Sunday
	return "%s, %s %d, %d" % [DAYS[wd], MONTHS[int(d.month) - 1], int(d.day), int(d.year)]


## "2026-12-01" -> "Tue, Dec 1" (lists, where the long form doesn't fit)
static func short_date(date: String) -> String:
	var long := long_date(date)
	if long == date:
		return date
	var parts := long.split(", ")
	return "%s, %s" % [parts[0].left(3), parts[1].left(3) + parts[1].substr(parts[1].find(" "))]


static func days_in_month(month: String) -> int:
	var y := int(month.left(4))
	var m := int(month.substr(5, 2))
	if m == 2:
		return 29 if (y % 4 == 0 and y % 100 != 0) or y % 400 == 0 else 28
	return 30 if m in [4, 6, 9, 11] else 31


static func shift_month(month: String, by: int) -> String:
	var y := int(month.left(4))
	var m := int(month.substr(5, 2)) - 1 + by
	y += floori(m / 12.0)
	m = posmod(m, 12)
	return "%04d-%02d" % [y, m + 1]


static func build(app: InkApp, root: VBoxContainer) -> void:
	var book := app.current_book()
	var today := Time.get_date_string_from_system()
	if app.journal_month.is_empty():
		app.journal_month = today.left(7)
	var settings := InkUI.button("EDIT BOOK", "dark")
	settings.name = "EditBook"
	settings.tooltip_text = "Title, kind, colour, lyric tools"
	settings.pressed.connect(func(): app.book_dialog(book))
	var today_btn := InkUI.button("TODAY", "gold")
	today_btn.name = "TodayButton"
	today_btn.tooltip_text = "Today's entry (Ctrl+N)"
	today_btn.set_meta("pin", true)   # never folded into MORE (the phone's main action here)
	today_btn.pressed.connect(app.new_page)
	root.add_child(app.top_bar([["SHELF", app.show_shelf], [str(book.title).to_upper()]], [settings, today_btn]))

	var phone := AppPhone.is_phone()
	var main: BoxContainer = InkUI.hbox(16) if not phone else InkUI.vbox(8)   # phone: calendar above the list
	main.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(InkUI.margin(main, 16 if not phone else 6, 16 if not phone else 6, 16 if not phone else 6, 16 if not phone else 6))
	main.get_parent().size_flags_vertical = Control.SIZE_EXPAND_FILL

	# Calendar
	var cal := InkUI.panel(InkUI.PAPER, 16 if not phone else 8)
	cal.custom_minimum_size.x = clampf(app.content_width() * 0.55, 0.0, 420.0) if not phone else 0.0
	cal.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	main.add_child(cal)
	if not phone:
		InkUI.on_width(main, func(_w: float): cal.custom_minimum_size.x = clampf(app.content_width() * 0.55, 0.0, 420.0))
	var cell := Vector2(48, 44) if not phone else Vector2(36, 44)   # phone: columns share the width, 44 px to tap
	var cv := InkUI.vbox(12)
	cal.add_child(cv)
	var nav := InkUI.hbox(8)
	var prev := InkUI.button("<")
	prev.name = "MonthPrev"
	if phone:
		prev.custom_minimum_size = Vector2(44, 44)
	prev.pressed.connect(func(): app.journal_month = shift_month(app.journal_month, -1); app.open_book(book.id))
	nav.add_child(prev)
	var title := InkUI.px("%s %s" % [MONTHS[int(app.journal_month.substr(5, 2)) - 1].to_upper(), app.journal_month.left(4)], 8)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	nav.add_child(title)
	var next := InkUI.button(">")
	next.name = "MonthNext"
	if phone:
		next.custom_minimum_size = Vector2(44, 44)
	next.disabled = app.journal_month >= today.left(7)
	next.pressed.connect(func(): app.journal_month = shift_month(app.journal_month, 1); app.open_book(book.id))
	nav.add_child(next)
	cv.add_child(nav)
	var grid := GridContainer.new()
	grid.columns = 7
	grid.add_theme_constant_override("h_separation", 6)
	grid.add_theme_constant_override("v_separation", 6)
	for d in ["MO", "TU", "WE", "TH", "FR", "SA", "SU"]:
		var l := InkUI.px(d, 8, InkUI.MUTED)
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		l.custom_minimum_size.x = cell.x
		if phone:
			l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		grid.add_child(l)
	var written := app.store.journal_days(book)
	var first := Time.get_datetime_dict_from_datetime_string(app.journal_month + "-01T12:00:00", true)
	for i in (int(first.weekday) + 6) % 7:
		grid.add_child(Control.new())
	for day in range(1, days_in_month(app.journal_month) + 1):
		var date := "%s-%02d" % [app.journal_month, day]
		var b := Button.new()
		b.name = "Day_" + date
		b.text = str(day)
		b.custom_minimum_size = cell
		if phone:
			b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.focus_mode = Control.FOCUS_NONE
		b.disabled = date > today
		b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		b.tooltip_text = long_date(date)
		var fill := InkUI.GOLD if written.has(date) else InkUI.PAPER_HI
		var border := InkUI.INK if date == today else (InkUI.INK if written.has(date) else InkUI.BORDER)
		var normal := InkUI.box(fill, border, 4 if date == today else 2)
		b.add_theme_stylebox_override("normal", normal)
		b.add_theme_stylebox_override("hover", InkUI.box(InkUI.GOLD_LIGHT, InkUI.INK, 2))
		b.add_theme_stylebox_override("pressed", InkUI.box(InkUI.GOLD, InkUI.INK, 2))
		b.add_theme_stylebox_override("disabled", InkUI.box(Color(InkUI.PAPER, 0.5), Color(InkUI.BORDER, 0.4), 1))
		b.add_theme_color_override("font_color", InkUI.INK)
		b.add_theme_color_override("font_disabled_color", Color(InkUI.MUTED, 0.5))
		b.add_theme_font_size_override("font_size", 15)
		b.pressed.connect(func():
			var p := app.store.open_journal_day(book, date)
			app.open_page(book.id, p.id))
		grid.add_child(b)
	cv.add_child(grid)
	var in_month := written.keys().filter(func(d): return d.begins_with(app.journal_month)).size()
	cv.add_child(InkUI.label("%d day%s written this month - %d in total" % [in_month, "" if in_month == 1 else "s", written.size()], 14, InkUI.MUTED))

	# Entries
	var list_panel := InkUI.panel(InkUI.PAPER, 0)
	list_panel.name = "JournalEntries"
	list_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL   # phone: the rest of the height under the calendar
	main.add_child(list_panel)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	list_panel.add_child(scroll)
	var list := InkUI.vbox(0)
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(InkUI.margin(list, 14, 10, 14, 10))
	list.get_parent().size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var shown := 0
	for e in book.pages:
		var sum := app.store.page_summary(book, e)
		if str(sum.first).is_empty() and str(sum.title) != today:
			continue
		var row := Button.new()
		row.focus_mode = Control.FOCUS_NONE
		row.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		row.custom_minimum_size.y = 60
		var line := InkUI.box(Color(0, 0, 0, 0), Color(0, 0, 0, 0), 0)
		line.border_width_bottom = 1
		line.border_color = Color(InkUI.BORDER, 0.45)
		row.add_theme_stylebox_override("normal", line)
		var hover := line.duplicate()
		hover.bg_color = Color(InkUI.PAPER_HI, 0.7)
		row.add_theme_stylebox_override("hover", hover)
		row.add_theme_stylebox_override("pressed", hover)
		var col := InkUI.vbox(2)
		col.set_anchors_preset(Control.PRESET_FULL_RECT)
		col.offset_left = 8
		col.offset_right = -8
		col.offset_top = 8
		col.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var t := InkUI.label("%s  -  %d words" % [long_date(str(sum.title)), sum.words], 16, InkUI.HEADING)
		if not str(sum.conflict).is_empty():   # a sync conflict copy of that day: say whose version it is
			t.text = "%s  ·  %s'S VERSION" % [long_date(str(sum.title)), str(sum.conflict).to_upper()]
			t.add_theme_color_override("font_color", InkUI.PLUM)
			t.name = "ConflictRow"
			row.name = "ConflictEntry"
		t.clip_text = true
		t.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		t.mouse_filter = Control.MOUSE_FILTER_IGNORE
		col.add_child(t)
		var f := InkUI.label(str(sum.first) if not str(sum.first).is_empty() else "nothing yet today", 14, InkUI.MUTED)
		f.clip_text = true
		f.mouse_filter = Control.MOUSE_FILTER_IGNORE
		col.add_child(f)
		row.add_child(col)
		var id: String = e.id
		row.pressed.connect(func(): app.open_page(book.id, id))
		list.add_child(row)
		shown += 1
	if shown == 0:
		var none := InkUI.label("No entries yet. TODAY starts one - or tap any day in the calendar." if phone else "No entries yet. TODAY (Ctrl+N) starts one - or click any day in the calendar.", 16, InkUI.MUTED)
		none.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		none.custom_minimum_size.x = 120
		list.add_child(InkUI.margin(none, 6, 16, 6, 0))
