class_name InkPageScreen
extends RefCounted

## PAGE: title + status, the lyric editor on fixed-width paper, the rhyme panel beside it and a
## status bar (words / lines / sections / SAVED). Focus mode (F11) drops the bars and panel.

const PAGE_WIDTH := 800


static func build(app: InkApp, root: VBoxContainer) -> void:
	var phone := AppPhone.is_phone()
	var book := app.current_book()
	var lyric := InkApp.lyric_tools_on(book)
	if not app.focus_writing:
		var find := InkUI.button("FIND", "dark")
		find.name = "FindButton"
		find.tooltip_text = "Find a page, words in any page, or an action (Ctrl+K)"
		find.pressed.connect(app.find_dialog)
		var buttons: Array = [find]
		if lyric and not phone:   # (phone: RHYMES is on the key bar)
			var rhymes := InkUI.button("RHYMES", "dark" if not app.show_rhymes else "gold")
			rhymes.tooltip_text = "Show/hide the rhyme panel (Ctrl+R)"
			rhymes.pressed.connect(app.toggle_rhymes)
			buttons.append(rhymes)
		buttons.append(_page_menu(app, book, lyric))
		root.add_child(app.top_bar([["SHELF", app.show_shelf], [str(book.title).to_upper(), func(): app.open_book(book.id)], [(InkJournal.long_date(str(app.page.title)) if str(book.kind) == "journal" else str(app.page.title)).to_upper()]], buttons))


	var main := InkUI.hbox(16)
	main.size_flags_vertical = Control.SIZE_EXPAND_FILL
	main.alignment = BoxContainer.ALIGNMENT_CENTER
	var mg := 16 if not phone else 6
	root.add_child(InkUI.margin(main, mg, mg, mg, mg))
	main.get_parent().size_flags_vertical = Control.SIZE_EXPAND_FILL

	var paper := InkUI.panel(InkUI.PAPER, 0)
	paper.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	main.add_child(paper)
	# The paper is about 40 characters of the writing size wide (800 px at 20 px text) - a
	# comfortable line - and narrower (down to 480) when the window can't fit it beside the rhyme
	# panel, which itself takes ~a quarter of the width (300-400).
	var with_panel := lyric and app.show_rhymes and not app.focus_writing
	var fit := func():
		if not is_instance_valid(paper) or not is_instance_valid(main):
			return
		# Measured from the window, not `main`: main is at least as wide as the paper it holds, so
		# it would never let the paper shrink again.
		if phone:   # phone: the paper fills the width; rhymes are a sheet under the page
			paper.custom_minimum_size.x = app.get_viewport_rect().size.x - 12.0
			return
		var width := app.content_width()
		# Too narrow for paper + rhymes side by side: the paper wins (Ctrl+R still toggles it).
		var room_for_panel := with_panel and width >= 480.0 + 300.0 + 16.0
		var panel_w := clampf(width * 0.24, 300.0, 400.0) if room_for_panel else 0.0
		var side_node := main.get_node_or_null("RhymeSide")
		if side_node != null:
			side_node.custom_minimum_size.x = panel_w
			side_node.visible = room_for_panel
		var page_w := maxf(PAGE_WIDTH, float(app.setting("size")) * 40.0)
		var avail := width - (panel_w + 16.0 if room_for_panel else 0.0)
		paper.custom_minimum_size.x = clampf(avail, minf(480.0, width), page_w)
	main.resized.connect(fit)
	InkUI.on_width(main, func(_w): fit.call())
	app.set_meta("page_fit", fit)
	fit.call_deferred()
	var col := InkUI.vbox(0)
	paper.add_child(col)

	# Title row: editable title, status chip (click to cycle), delete
	var head := InkUI.hbox(10)
	var title := LineEdit.new()
	title.name = "PageTitle"
	title.text = str(app.page.title)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.add_theme_font_override("font", InkUI.pixel_font)
	title.add_theme_font_size_override("font_size", 16)
	title.add_theme_color_override("font_color", InkUI.HEADING)
	title.add_theme_color_override("caret_color", InkUI.INK)
	title.add_theme_color_override("selection_color", Color(InkUI.GOLD, 0.5))
	title.add_theme_stylebox_override("normal", InkUI.pad_box(Color(0, 0, 0, 0), Color(0, 0, 0, 0), 4, 6))
	title.add_theme_stylebox_override("focus", InkUI.pad_box(Color(InkUI.PAPER_HI, 0.8), InkUI.BORDER, 4, 6))
	title.text_changed.connect(func(_t): app.mark_dirty())
	title.text_submitted.connect(func(_t): app.save_now(); app.editor.grab_focus())
	title.focus_exited.connect(func(): if app.dirty: app.save_now())
	if str(book.kind) == "journal" and str(app.page.title).length() == 10:
		# Journal pages are named by their date; the title isn't editable.
		title.text = InkJournal.long_date(str(app.page.title)).to_upper()
		title.editable = false
		title.focus_mode = Control.FOCUS_NONE
		head.add_child(title)
	else:
		head.add_child(title)
		app.title_edit = title

	# Status: a small coloured square by the title - click cycles IDEA -> DRAFT -> DONE. On a phone
	# the square stays 18 px but sits in a 44 px tap area.
	var dot := Button.new()
	dot.name = "StatusDot"
	dot.custom_minimum_size = Vector2(18, 18) if not phone else Vector2(InkUI.TOUCH, InkUI.TOUCH)
	dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	dot.focus_mode = Control.FOCUS_NONE
	dot.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	var square: Panel = null
	if phone:
		square = Panel.new()
		square.mouse_filter = Control.MOUSE_FILTER_IGNORE
		square.custom_minimum_size = Vector2(18, 18)
		square.set_anchors_preset(Control.PRESET_CENTER)
		square.offset_left = -9
		square.offset_top = -9
		square.offset_right = 9
		square.offset_bottom = 9
		dot.add_child(square)
		for st in ["normal", "hover", "pressed", "focus"]:
			dot.add_theme_stylebox_override(st, StyleBoxEmpty.new())
	var set_dot := func(s: String):
		dot.tooltip_text = "%s  (click: idea -> draft -> done)" % s.to_upper()
		if square != null:
			square.add_theme_stylebox_override("panel", InkUI.box(InkUI.STATUS_FILL.get(s, InkUI.PAPER), InkUI.INK, 2))
			return
		for st in ["normal", "hover", "pressed"]:
			dot.add_theme_stylebox_override(st, InkUI.box(InkUI.STATUS_FILL.get(s, InkUI.PAPER), InkUI.INK if st == "normal" else InkUI.GOLD, 2))
	set_dot.call(str(app.page.get("status", "draft")))
	dot.pressed.connect(func():
		app.set_page_status(InkStore.STATUSES[(InkStore.STATUSES.find(str(app.page.status)) + 1) % InkStore.STATUSES.size()])
		set_dot.call(str(app.page.status)))
	app.set_meta("status_dot", set_dot)
	head.add_child(dot)
	head.move_child(dot, 0)
	col.add_child(InkUI.margin(head, 14 if not phone else 8, 12 if not phone else 6, 14 if not phone else 8, 4))
	var cf := InkStore.conflict_of(str(app.page.get("file", "")))
	if not cf.is_empty():   # a sync conflict copy: whose version, and KEEP THIS ONE / DELETE THIS ONE
		col.add_child(_conflict_bar(app, book, cf))

	var editor := InkLyricEdit.new(app.words)
	editor.name = "Editor"
	editor.size_flags_vertical = Control.SIZE_EXPAND_FILL
	editor.text = str(app.page.body)
	editor.lyric_tools = lyric
	app.style_editor(editor)
	editor.placeholder_text = "[Verse 1]\nStart writing..." if lyric else "Start writing..."
	editor.add_theme_color_override("font_placeholder_color", Color(InkUI.MUTED, 0.6))
	# (TextEdit emits text_changed deferred, also for the text set above - ignore no-op changes.)
	editor.text_changed.connect(func():
		if editor.text != str(app.page.body):
			app.mark_dirty()
		_refresh_status(app))
	col.add_child(editor)
	app.editor = editor
	editor.clear_undo_history()

	var bar := InkUI.hbox(18)
	var bs := PanelContainer.new()
	var bst := InkUI.box(Color(0, 0, 0, 0), InkUI.BORDER, 0)
	bst.border_width_top = 2
	bst.content_margin_left = 16
	bst.content_margin_right = 16
	bst.content_margin_top = 8
	bst.content_margin_bottom = 8
	bs.add_theme_stylebox_override("panel", bst)
	bs.add_child(bar)
	app.status_label = InkUI.label("", 14, InkUI.MUTED)
	app.status_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.add_child(app.status_label)
	app.saved_label = InkUI.px("SAVED", 8, InkUI.LEAF)
	bar.add_child(app.saved_label)
	col.add_child(bs)
	if phone and not app.focus_writing:
		col.add_child(_key_bar(app, lyric))

	if lyric and app.show_rhymes and not app.focus_writing:
		var side := InkUI.panel(InkUI.CARD, 16 if not phone else 10)
		side.name = "RhymeSide"
		if phone:   # a sheet between the page and its word count, about a third of the room left
			col.add_child(side)
			col.move_child(side, bs.get_index())
			side.clip_contents = true
			var fit_sheet := func():
				if is_instance_valid(side):
					side.custom_minimum_size.y = clampf(app.root_box.size.y * 0.3, 90.0, 260.0)
			var sheet_root = app.root_box
			sheet_root.resized.connect(fit_sheet)
			side.tree_exiting.connect(func():
				if is_instance_valid(sheet_root) and sheet_root.resized.is_connected(fit_sheet):
					sheet_root.resized.disconnect(fit_sheet))
			fit_sheet.call()
		else:
			side.custom_minimum_size.x = 320
			main.add_child(side)
		var scroll := ScrollContainer.new()
		scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		side.add_child(scroll)
		app.rhyme_box = InkUI.vbox(10)
		app.rhyme_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		scroll.add_child(app.rhyme_box)
		if not phone:
			# Nothing to rhyme yet: the panel shrinks to a slim hint at the top instead of a whole empty
			# column (its width stays, so the paper doesn't jump as the caret moves).
			var rb := app.rhyme_box
			rb.minimum_size_changed.connect(func():
				if is_instance_valid(scroll) and rb.get_meta("slim", false):
					scroll.custom_minimum_size.y = rb.get_combined_minimum_size().y)
		editor.caret_changed.connect(func(): _refresh_rhymes(app))
		editor.text_changed.connect(func(): _refresh_rhymes(app))

	editor.refresh_gutters()
	_refresh_status(app)
	_refresh_rhymes(app)
	editor.grab_focus.call_deferred()


## A sync conflict copy: whose version this is, and the two ways out (keep this one / delete it).
static func _conflict_bar(app: InkApp, book: Dictionary, cf: Dictionary) -> Control:
	var phone := AppPhone.is_phone()
	var has_other: bool = book.pages.any(func(e): return str(e.file) == str(cf.original))
	var bar := PanelContainer.new()
	bar.name = "ConflictBar"
	bar.add_theme_stylebox_override("panel", InkUI.pad_box(InkUI.GOLD_LIGHT, InkUI.PLUM, 10 if not phone else 8, 8))
	var v := InkUI.vbox(8)
	bar.add_child(v)
	var other := str(cf.original).get_basename()
	if str(book.kind) == "journal":
		other = InkJournal.short_date(other)
	var text := "%s's version, kept by the sync on %s because this page changed on both. The other version is \"%s\": keep the one you want." \
		% [str(cf.peer), InkJournal.short_date(str(cf.date)), other]
	if not has_other:
		text = "%s's version, kept by the sync on %s. The other version was deleted - keep this one to make it the page again." % [str(cf.peer), InkJournal.short_date(str(cf.date))]
	var l := InkUI.label(text, 14 if not phone else 13, InkUI.INK)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.custom_minimum_size.x = 120
	v.add_child(l)
	var row := InkUI.hbox(8)
	var keep := InkUI.button("KEEP THIS ONE", "gold")
	keep.name = "ConflictKeep"
	keep.tooltip_text = ("Puts this text into \"%s\" (its old text stays in that page's history) and removes this copy" % other) if has_other else "Makes this the page"
	keep.pressed.connect(func(): app.resolve_conflict(true))
	row.add_child(keep)
	if has_other:
		var del := InkUI.button("DELETE THIS ONE", "red")
		del.name = "ConflictDelete"
		del.tooltip_text = "Moves this copy to .trash; \"%s\" stays as it is" % other
		del.pressed.connect(func(): app.resolve_conflict(false))
		row.add_child(del)
	row.add_child(InkUI.spacer())
	v.add_child(row)
	return InkUI.margin(bar, 14 if not phone else 8, 6, 14 if not phone else 8, 4)


## Phone: the keys a lyric page needs that the phone keyboard hides ([ ] for section tags, Tab
## to finish a tag), and RHYMES. Sits just above the on-screen keyboard; its buttons never take
## focus, so the keyboard stays up.
static func _key_bar(app: InkApp, lyric: bool) -> Control:
	var bar := PanelContainer.new()
	bar.name = "KeyBar"
	var st := InkUI.box(InkUI.WOOD, InkUI.INK, 0)
	st.border_width_top = 2
	for side in ["left", "right", "top", "bottom"]:
		st.set("content_margin_" + side, 4)
	bar.add_theme_stylebox_override("panel", st)
	var row := InkUI.hbox(4)
	bar.add_child(row)
	var keys: Array = [["[", "["], ["]", "]"], ["TAB", "\t"]] if lyric else [["TAB", "\t"]]
	for k in keys:
		var b := InkUI.button(str(k[0]), "paper")
		b.name = "Key_" + {"[": "open", "]": "close", "TAB": "tab"}[k[0]]
		b.custom_minimum_size.x = 52
		var put: String = k[1]
		b.pressed.connect(func(): key_press(app, put))
		row.add_child(b)
	row.add_child(InkUI.spacer())
	if lyric:
		var rh := InkUI.button("RHYMES", "dark" if not app.show_rhymes else "gold")
		rh.name = "RhymesButton"
		rh.pressed.connect(app.toggle_rhymes)
		row.add_child(rh)
	return bar


static func key_press(app: InkApp, put: String) -> void:
	var ed := app.editor
	if ed == null:
		return
	if put == "\t":
		if not ed.accept_tag():
			ed.insert_text_at_caret("\t")
	else:
		ed.insert_text_at_caret(put)
	if not ed.has_focus():
		ed.grab_focus()


static func _refresh_status(app: InkApp) -> void:
	if app.editor == null or app.status_label == null:
		return
	var text := app.editor.text
	var lines := 0
	var sections := 0
	for l in text.split("\n"):
		var s := l.strip_edges()
		if s.begins_with("["):
			sections += 1
		elif not s.is_empty():
			lines += 1
	var words := InkStore.word_count(text)
	app.status_label.text = "%d word%s" % [words, "" if words == 1 else "s"]
	app.status_label.tooltip_text = "%d line%s, %d section%s" % [lines, "" if lines == 1 else "s", sections, "" if sections == 1 else "s"]


static func _refresh_rhymes(app: InkApp) -> void:
	var box := app.rhyme_box
	if box == null or app.editor == null:
		return
	var word := app.editor.rhyme_target()
	if box.has_meta("word") and box.get_meta("word") == word:
		return
	box.set_meta("word", word)
	for c in box.get_children():
		c.queue_free()
	var head := InkUI.hbox(6)
	head.add_child(InkUI.px("RHYMES", 8, InkUI.MUTED))
	head.add_child(InkUI.spacer())
	if not AppPhone.is_phone():
		head.add_child(InkUI.label("Ctrl+R hides", 14, InkUI.MUTED))
	box.add_child(head)
	_slim_rhymes(box, word.is_empty())
	if word.is_empty():
		var hint := InkUI.label("Rhymes for the word at the cursor show here.", 14, InkUI.MUTED)
		hint.name = "RhymeHint"
		hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		box.add_child(hint)
		return
	box.add_child(InkUI.px(word.to_upper(), 16))
	var syl := app.words.syllables_of(word)
	var known := app.words.syllables.has(word)
	var on_line := InkLyricEdit.last_word(app.editor.get_line(app.editor.get_caret_line())) != "" or app.editor.get_word_under_caret() != ""
	box.add_child(InkUI.label("%d syllable%s%s%s  -  %s to insert" % [syl, "" if syl == 1 else "s", "" if known else " (estimated)", "" if on_line else "  -  line above", "tap" if AppPhone.is_phone() else "click"], 14, InkUI.MUTED))
	var r := app.words.rhymes(word, 30)
	for group in [["PERFECT", r.perfect], ["NEAR", r.near]]:
		box.add_child(InkUI.px(group[0], 8, InkUI.MUTED))
		var flow := HFlowContainer.new()
		flow.add_theme_constant_override("h_separation", 6)
		flow.add_theme_constant_override("v_separation", 6)
		for w in group[1]:
			var b := Button.new()
			b.text = w
			b.focus_mode = Control.FOCUS_NONE
			b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
			b.add_theme_font_size_override("font_size", 14)
			b.add_theme_color_override("font_color", InkUI.TEXT)
			b.add_theme_color_override("font_hover_color", InkUI.INK)
			b.add_theme_stylebox_override("normal", InkUI.pad_box(InkUI.PAPER, InkUI.BORDER, 7, 3))
			b.add_theme_stylebox_override("hover", InkUI.pad_box(InkUI.GOLD_LIGHT, InkUI.INK, 7, 3))
			b.add_theme_stylebox_override("pressed", InkUI.pad_box(InkUI.GOLD, InkUI.INK, 7, 3))
			if AppPhone.is_phone():
				b.custom_minimum_size = Vector2(InkUI.TOUCH, InkUI.TOUCH)
			b.pressed.connect(func():
				app.editor.insert_text_at_caret(w)
				app.editor.grab_focus())
			flow.add_child(b)
		if (group[1] as PackedStringArray).is_empty():
			flow.add_child(InkUI.label("none found" if r.known else "not in the dictionary", 14, InkUI.MUTED))
		box.add_child(flow)


## Desktop rhyme panel: full height with rhymes; just a slim box at the top while there's no word.
static func _slim_rhymes(box: VBoxContainer, slim: bool) -> void:
	var scroll := box.get_parent() as ScrollContainer
	var side := scroll.get_parent() as Control if scroll != null else null
	if side == null or AppPhone.is_phone():
		return
	box.set_meta("slim", slim)
	side.size_flags_vertical = Control.SIZE_SHRINK_BEGIN if slim else Control.SIZE_FILL
	scroll.custom_minimum_size.y = box.get_combined_minimum_size().y if slim else 0.0


## The page's "..." menu: everything that used to be a top-bar button or sat on the paper.
## When the button itself has folded into the top bar's MORE (always on a phone), MORE lists these
## items directly (the "menu_fill" / "menu_act" metas), so a page action is one menu away.
static func _page_menu(app: InkApp, book: Dictionary, lyric: bool) -> Button:
	var more := InkUI.button("..." if not AppPhone.is_phone() else "PAGE", "dark")
	more.name = "PageMenu"
	more.tooltip_text = "Sections, TapeDeck, history, focus, status, move, delete"
	var menu := PopupMenu.new()
	menu.name = "PageMenuPopup"
	more.add_child(menu)
	var fill_into := func(m: PopupMenu): _fill_page_menu(app, book, lyric, m)
	var act := func(id: int): _page_act(app, id)
	more.set_meta("menu_fill", fill_into)
	more.set_meta("menu_act", act)
	menu.id_pressed.connect(act)
	more.pressed.connect(func():
		menu.clear()
		for c in menu.get_children():
			c.queue_free()
		fill_into.call(menu)
		var anchor: Control = more if more.is_visible_in_tree() else app.find_child("TopMore", true, false)
		menu.reset_size()
		var x := minf(anchor.global_position.x, app.get_viewport_rect().size.x - menu.get_contents_minimum_size().x - 8.0)
		menu.position = Vector2i(Vector2(x, anchor.global_position.y + anchor.size.y + 2))
		menu.popup())
	return more


## Adds the page actions to `menu` (ids: 2 TapeDeck, 3 History, 4 Focus, 10+ status, 20 delete;
## + Section and Move to book are submenus that handle their own picks).
static func _fill_page_menu(app: InkApp, book: Dictionary, lyric: bool, menu: PopupMenu) -> void:
	if lyric:
		var sm := PopupMenu.new()
		for i in InkLyricEdit.SECTIONS.size():
			sm.add_item(InkLyricEdit.SECTIONS[i], 30 + i)
			if not AppPhone.is_phone(): sm.set_item_accelerator(i, KEY_MASK_CTRL | (KEY_1 + i))
		sm.id_pressed.connect(func(id): app.editor.insert_section(id - 30); app.editor.grab_focus())
		menu.add_submenu_node_item("+ Section", sm, 1)
		var linked := str(app.page.get("tapedeck", "")) != ""
		menu.add_item(("TapeDeck - linked to " + str(app.page.get("tapedeck_song", ""))) if linked else "TapeDeck - show while recording", 2)
	menu.add_item("History", 3)
	if not AppPhone.is_phone(): menu.set_item_accelerator(menu.get_item_index(3), KEY_MASK_CTRL | KEY_H)
	if not AppPhone.is_phone():   # (focus = full screen on a PC; a phone page already fills the screen)
		menu.add_item("Focus", 4)
		menu.set_item_accelerator(menu.get_item_index(4), KEY_F11)
	menu.add_separator()
	for i in InkStore.STATUSES.size():
		var s: String = InkStore.STATUSES[i]
		menu.add_radio_check_item("Status: " + s.capitalize(), 10 + i)
		menu.set_item_checked(menu.get_item_index(10 + i), str(app.page.get("status", "")) == s)
	if str(book.kind) != "journal" and app.store.books.size() > 1:
		var mv := PopupMenu.new()
		var targets: Array = app.store.books.filter(func(b): return b.id != book.id and str(b.kind) != "journal")
		for i in targets.size():
			mv.add_item(str(targets[i].title), 100 + i)
		mv.id_pressed.connect(func(id): app.move_page_to(targets[id - 100]))
		if not targets.is_empty():
			menu.add_submenu_node_item("Move to book", mv, 5)
	menu.add_separator()
	menu.add_item("Delete page...", 20)


static func _page_act(app: InkApp, id: int) -> void:
	if id == 2:
		app.tapedeck_dialog()
	elif id == 3:
		app.open_history()
	elif id == 4:
		app.toggle_focus()
	elif id >= 10 and id < 10 + InkStore.STATUSES.size():
		app.set_page_status(InkStore.STATUSES[id - 10])
		if app.has_meta("status_dot"):
			app.get_meta("status_dot").call(str(app.page.status))
	elif id == 20:
		app.delete_page_dialog()
