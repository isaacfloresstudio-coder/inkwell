class_name InkLyricEdit
extends TextEdit

## The page: ruled paper with a red margin line, [Section] tags coloured, and two margin gutters -
## syllables per line ("9-11" when the line can be sung shorter) and the rhyme-scheme letter of
## the line's last word (A, B, ... restarting at every [tag]).

const SCHEME_COLOURS := [Color("8a5a2b"), Color("637947"), Color("3d5a80"), Color("8c3b5e"), Color("b5651d"), Color("4f6d7a")]
const GUTTER_SYL := 0
const GUTTER_RHYME := 1

## Ctrl+1..5
const SECTIONS := ["Verse", "Pre-Chorus", "Chorus", "Bridge", "Outro"]
## Tab completes these after "[" (plus any other tag already used on the page).
const TAG_NAMES := ["Verse", "Chorus", "Pre-Chorus", "Bridge", "Intro", "Outro", "Hook", "Post-Chorus", "Refrain", "Interlude", "Breakdown"]
const MENU_SUGGEST := 1000
const MENU_ADD_WORD := 1100
const MENU_WRITE_OUT := 1200

var words: InkWords
var spellcheck := true:
	set(v):
		spellcheck = v
		_refresh_spelling()
var misspelled := {}     # line -> [[from, to], ...]
var repeats := {}        # tag line -> PackedStringArray of the section it repeats
var _menu_word := []     # [line, from, to] of the right-clicked misspelling
var lyric_tools := true:
	set(v):
		lyric_tools = v
		if is_inside_tree():
			set_gutter_draw(GUTTER_SYL, v)
			set_gutter_draw(GUTTER_RHYME, v)
			refresh_gutters()


class SectionHighlighter extends SyntaxHighlighter:
	func _get_line_syntax_highlighting(line: int) -> Dictionary:
		if get_text_edit().get_line(line).strip_edges().begins_with("["):
			return {0: {"color": InkUI.PLUM}}
		return {}


func _init(word_data: InkWords = null) -> void:
	words = word_data


func _ready() -> void:
	if AppPhone.is_phone():
		_drag.attach(self)
	wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	add_theme_constant_override("line_spacing", 12)
	add_theme_color_override("font_color", InkUI.TEXT)
	add_theme_color_override("font_readonly_color", InkUI.MUTED)
	add_theme_color_override("caret_color", InkUI.INK)
	add_theme_color_override("selection_color", Color(InkUI.GOLD, 0.45))
	add_theme_color_override("current_line_color", Color(InkUI.GOLD_LIGHT, 0.35))
	add_theme_color_override("background_color", Color(0, 0, 0, 0))
	highlight_current_line = true
	caret_blink = true
	var clear := InkUI.box(Color(0, 0, 0, 0), Color(0, 0, 0, 0), 0, 0)
	clear.content_margin_left = 4
	clear.content_margin_top = 6
	clear.content_margin_right = 12
	add_theme_stylebox_override("normal", clear)
	add_theme_stylebox_override("focus", clear)
	add_theme_stylebox_override("read_only", clear)
	syntax_highlighter = SectionHighlighter.new()
	add_gutter(GUTTER_SYL)
	set_gutter_type(GUTTER_SYL, TextEdit.GUTTER_TYPE_STRING)
	set_gutter_width(GUTTER_SYL, 56)
	add_gutter(GUTTER_RHYME)
	set_gutter_type(GUTTER_RHYME, TextEdit.GUTTER_TYPE_STRING)
	set_gutter_width(GUTTER_RHYME, 24)
	set_gutter_draw(GUTTER_SYL, lyric_tools)
	set_gutter_draw(GUTTER_RHYME, lyric_tools)
	text_changed.connect(refresh_gutters)
	text_changed.connect(_refresh_spelling)
	text_changed.connect(_refresh_repeats)
	caret_changed.connect(queue_redraw)
	focus_entered.connect(queue_redraw)
	focus_exited.connect(queue_redraw)
	var menu := get_menu()
	menu.about_to_popup.connect(_build_context_menu)
	menu.id_pressed.connect(_on_menu)
	_refresh_spelling()
	_refresh_repeats()


func _draw() -> void:
	var h := get_line_height()
	var x := float(get_total_gutter_width()) + 2.0
	draw_line(Vector2(x - 6, 0), Vector2(x - 6, size.y), Color(InkUI.REC, 0.45), 2.0)
	var y0 := 0.0
	if get_line_count() > 0:
		y0 = float(get_rect_at_line_column(get_first_visible_line(), 0).position.y)
	var y := y0 + h - 4.0
	while y < size.y:
		draw_line(Vector2(x, y), Vector2(size.x - 12, y), Color(0.62, 0.45, 0.30, 0.25), 1.0)
		y += h
	if get_line_count() == 0:
		return
	var first := get_first_visible_line()
	var last := get_last_full_visible_line() + 1
	var font := get_theme_font("font")
	var fsize := get_theme_font_size("font_size")
	# Spelling: red squiggle (not under the word still being typed at the caret).
	for line in range(first, mini(last + 1, get_line_count())):
		for r in misspelled.get(line, []):
			if line == get_caret_line() and get_caret_column() == r[1] and has_focus():
				continue
			var a := get_rect_at_line_column(line, r[0])
			var b := get_rect_at_line_column(line, r[1])
			if a.position.x < 0 or b.position.x < 0:
				continue
			var yy := float(a.end.y) - 3.0
			var x1 := float(b.position.x) if b.position.y == a.position.y else size.x - 14.0
			_squiggle(float(a.position.x), x1, yy)
	# Repeated sections: the tag line shows what it repeats, greyed - unless Tab can finish the tag
	# being typed on that line (its ghost + "Tab" chip win; one hint at a time).
	for line in repeats:
		if line < first or line > last or not shows_repeat_hint(line):
			continue
		var end := get_rect_at_line_column(line, get_line(line).length())
		if end.position.x < 0:
			continue
		var ghost := "   repeats:  " + " / ".join(repeats[line])
		var gx := float(end.position.x) + 4.0
		var room := size.x - gx - 16.0
		while ghost.length() > 12 and font.get_string_size(ghost, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize - 3).x > room:
			ghost = ghost.left(ghost.length() - 4) + "..."
		var baseline := float(end.position.y) + (float(end.size.y) + font.get_ascent(fsize - 3) - font.get_descent(fsize - 3)) / 2.0
		draw_string(font, Vector2(gx, baseline), ghost, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize - 3, Color(InkUI.MUTED, 0.75))


	_draw_tag_ghost(font, fsize)


var _drag := PhoneDragScroll.new()


func _gui_input(event: InputEvent) -> void:
	if AppPhone.is_phone() and _drag.handle(self, event):
		accept_event()
		return
	if event is InputEventKey and event.pressed and event.keycode == KEY_TAB \
			and not (event.shift_pressed or event.ctrl_pressed or event.alt_pressed or event.meta_pressed):
		if accept_tag():
			accept_event()


func _squiggle(x0: float, x1: float, y: float) -> void:
	var pts := PackedVector2Array()
	var x := x0
	var up := true
	while x <= x1:
		pts.append(Vector2(x, y + (0.0 if up else 2.0)))
		x += 2.0
		up = not up
	if pts.size() > 1:
		draw_polyline(pts, InkUI.REC, 1.0)


func _refresh_spelling() -> void:
	misspelled.clear()
	if words != null and spellcheck and is_inside_tree():
		for i in get_line_count():
			var bad := words.misspelled_in(get_line(i))
			if not bad.is_empty():
				misspelled[i] = bad
	queue_redraw()


# ---------------------------------------------------------------- sections

static func section_key(tag_line: String) -> String:
	var t := tag_line.strip_edges().trim_prefix("[").get_slice("]", 0).strip_edges().to_lower()
	var parts := t.split(" ", false)
	while parts.size() > 1 and (parts[-1].is_valid_int() or parts[-1].begins_with("x")):
		parts.remove_at(parts.size() - 1)
	return " ".join(parts)


## A tag with nothing under it repeats the last section of the same name above it (choruses,
## pre-choruses, hooks - not verses, which are always new words).
func _refresh_repeats() -> void:
	repeats.clear()
	var last_body := {}     # key -> lines
	var n := get_line_count()
	var i := 0
	while i < n:
		var t := get_line(i)
		if not t.strip_edges().begins_with("["):
			i += 1
			continue
		var key := section_key(t)
		var body := PackedStringArray()
		var j := i + 1
		while j < n and not get_line(j).strip_edges().begins_with("["):
			if not get_line(j).strip_edges().is_empty():
				body.append(get_line(j).strip_edges())
			j += 1
		if body.is_empty():
			if last_body.has(key) and not key.begins_with("verse"):
				repeats[i] = last_body[key]
		else:
			last_body[key] = body
		i = j
	queue_redraw()


## Ctrl+1..5: puts "[Verse 2]" etc. on its own line (verses number themselves), blank line
## before it, caret on the line below.
func insert_section(index: int) -> void:
	var name: String = SECTIONS[clampi(index, 0, SECTIONS.size() - 1)]
	var line := get_caret_line()
	if name == "Verse":
		var count := 1
		for i in range(0, line + 1):
			if section_key(get_line(i)) == "verse" and get_line(i).strip_edges().begins_with("["):
				count += 1
		name = "Verse %d" % count
	begin_complex_operation()
	if not get_line(line).strip_edges().is_empty():
		set_caret_column(get_line(line).length())
		insert_text_at_caret("\n")
		line += 1
	var prefix := "\n" if line > 0 and not get_line(line - 1).strip_edges().is_empty() else ""
	set_caret_column(0)
	insert_text_at_caret(prefix + "[" + name + "]\n")
	end_complex_operation()
	_refresh_repeats()


# ---------------------------------------------------------------- Tab: finish a [Section] tag

## What Tab would turn the tag being typed into (the name, without brackets), or "".
## "[ch" -> "Chorus", "[pre" -> "Pre-Chorus", "[v" -> "Verse 3" (numbered), "[chorus" -> "Chorus";
## "[" alone -> what usually comes next (Verse -> Chorus, Chorus -> Verse / Bridge...).
func tag_suggestion() -> String:
	if not lyric_tools or has_selection():
		return ""
	var line := get_caret_line()
	var text := get_line(line)
	var col := get_caret_column()
	var rest := text.substr(col).strip_edges()
	if not (rest.is_empty() or rest == "]"):
		return ""
	var before := text.left(col).strip_edges()
	if not before.begins_with("[") or before.contains("]") or before.length() > 24:
		return ""
	var typed := before.substr(1).strip_edges(true, false)
	var low := typed.to_lower()
	var names := _tag_candidates(line, typed.is_empty())
	for n in names:
		var key := section_key("[" + n + "]")
		# Already a whole name (maybe with a number or x2): just close it, keeping what was typed.
		if not low.is_empty() and section_key("[" + typed + "]") == key:
			if rest == "]":
				return ""
			# "[verse" -> "Verse 3"; "[verse 2" / "[chorus x2" keep what was typed.
			return n if low == key else typed[0].to_upper() + typed.substr(1)
		if n.to_lower().begins_with(low) or key.begins_with(low):
			return n
	return ""


func _tag_candidates(line: int, guess_next: bool) -> Array:
	var verses := 1
	var last := ""
	var used := {}
	var custom: Array = []
	for i in get_line_count():
		var t := get_line(i).strip_edges()
		if i == line or not t.begins_with("[") or not t.contains("]"):
			continue
		var key := section_key(t)
		used[key] = true
		if i < line:
			last = key
			if key == "verse":
				verses += 1
		if not TAG_NAMES.any(func(n): return n.to_lower() == key) and not key.is_empty() and not custom.has(key.capitalize()):
			custom.append(key.capitalize())
	var out: Array = []
	if guess_next:
		var next := "Verse"
		match last:
			"verse": next = "Pre-Chorus" if used.has("pre-chorus") else "Chorus"
			"pre-chorus": next = "Chorus"
			"chorus", "post-chorus", "hook", "refrain":
				next = "Outro" if used.has("bridge") else ("Bridge" if verses > 2 else "Verse")
			"bridge", "interlude", "breakdown": next = "Chorus"
		out.append(next)
	for n in TAG_NAMES + custom:
		if not out.has(n):
			out.append(n)
	return out.map(func(n): return "Verse %d" % verses if n == "Verse" else n)


## Tab on "[ch": the line becomes "[Chorus]" (a blank line above it, like Ctrl+1..5) and the
## caret goes to the line below, ready for the words. False = nothing to complete.
func accept_tag() -> bool:
	var name := tag_suggestion()
	if name.is_empty():
		return false
	var line := get_caret_line()
	begin_complex_operation()
	select(line, 0, line, get_line(line).length())
	insert_text_at_caret("[" + name + "]")
	if line > 0 and not get_line(line - 1).strip_edges().is_empty():
		set_caret_line(line)
		set_caret_column(0)
		insert_text_at_caret("\n")
		line += 1
	set_caret_line(line)
	set_caret_column(get_line(line).length())
	if line + 1 < get_line_count() and get_line(line + 1).strip_edges().is_empty():
		set_caret_line(line + 1)
		set_caret_column(0)
	else:
		insert_text_at_caret("\n")
	end_complex_operation()
	_refresh_repeats()
	return true


## A tag line's greyed "repeats: ..." shows unless Tab can finish the tag being typed there.
func shows_repeat_hint(line: int) -> bool:
	if not repeats.has(line):
		return false
	return not (line == get_caret_line() and has_focus() and not tag_suggestion().is_empty())


## The rest of the suggested tag, greyed after the caret, with a "Tab" hint.
func _draw_tag_ghost(font: Font, fsize: int) -> void:
	if not has_focus():
		return
	var name := tag_suggestion()
	if name.is_empty():
		return
	var line := get_caret_line()
	var col := get_caret_column()
	var typed := get_line(line).left(col).strip_edges().substr(1).strip_edges(true, false)
	var ghost := name.substr(typed.length()) + ("" if get_line(line).substr(col).strip_edges() == "]" else "]")
	var at := get_rect_at_line_column(line, col)
	if at.position.x < 0:
		return
	# Start exactly at the caret (the column rects lag a character behind at the end of a line).
	at.position.x = int(get_caret_draw_pos().x)
	var baseline := float(at.position.y) + (float(at.size.y) + font.get_ascent(fsize) - font.get_descent(fsize)) / 2.0
	draw_string(font, Vector2(at.position.x + 1, baseline), ghost, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, Color(InkUI.PLUM, 0.45))
	var gx := float(at.position.x) + 1.0 + font.get_string_size(ghost, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize).x + 10.0
	var hint := "Tab"
	var hs := fsize - 6
	var hw := font.get_string_size(hint, HORIZONTAL_ALIGNMENT_LEFT, -1, hs).x
	var box := Rect2(gx, float(at.position.y) + (float(at.size.y) - hs - 8) / 2.0, hw + 10, hs + 8)
	draw_rect(box, Color(InkUI.MUTED, 0.6), false, 1.0)
	draw_string(font, Vector2(gx + 5, box.position.y + 4 + font.get_ascent(hs)), hint, HORIZONTAL_ALIGNMENT_LEFT, -1, hs, Color(InkUI.MUTED, 0.85))


## Replaces a repeat with the actual lines, to change them for this chorus.
func write_out_repeat(tag_line: int) -> void:
	if not repeats.has(tag_line):
		return
	set_caret_line(tag_line)
	set_caret_column(get_line(tag_line).length())
	insert_text_at_caret("\n" + "\n".join(repeats[tag_line]))


# ---------------------------------------------------------------- right-click menu

func _build_context_menu() -> void:
	var menu := get_menu()
	for i in range(menu.item_count - 1, -1, -1):
		if menu.get_item_id(i) >= MENU_SUGGEST or (menu.is_item_separator(i) and i == menu.item_count - 1):
			menu.remove_item(i)
	_menu_word = []
	var line := get_caret_line()
	var col := get_caret_column()
	var added := false
	for r in misspelled.get(line, []):
		if col >= r[0] and col <= r[1]:
			_menu_word = [line, r[0], r[1]]
			var word := get_line(line).substr(r[0], r[1] - r[0])
			menu.add_separator()
			var sugg := words.suggestions(word, 5)
			for k in sugg.size():
				menu.add_item(sugg[k], MENU_SUGGEST + k)
			if sugg.is_empty():
				menu.add_item("(no suggestions)", MENU_SUGGEST + 99)
				menu.set_item_disabled(menu.item_count - 1, true)
			menu.add_item("Add \"%s\" to dictionary" % word, MENU_ADD_WORD)
			added = true
			break
	if repeats.has(line):
		if not added:
			menu.add_separator()
		menu.add_item("Write out this %s" % section_key(get_line(line)), MENU_WRITE_OUT)


func _on_menu(id: int) -> void:
	if id == MENU_WRITE_OUT:
		write_out_repeat(get_caret_line())
	elif id == MENU_ADD_WORD and _menu_word.size() == 3:
		words.add_to_dictionary(get_line(_menu_word[0]).substr(_menu_word[1], _menu_word[2] - _menu_word[1]))
		_refresh_spelling()
	elif id >= MENU_SUGGEST and id < MENU_SUGGEST + 50 and _menu_word.size() == 3:
		replace_word(_menu_word[0], _menu_word[1], _menu_word[2], get_menu().get_item_text(get_menu().get_item_index(id)))


func replace_word(line: int, from: int, to: int, with: String) -> void:
	var original := get_line(line).substr(from, to - from)
	if original.length() > 0 and original[0] == original[0].to_upper() and original[0] != original[0].to_lower():
		with = with.capitalize()
	begin_complex_operation()
	select(line, from, line, to)
	insert_text_at_caret(with)
	end_complex_operation()


static func last_word(line: String) -> String:
	var ws := InkWords.words_of(line)
	return ws[ws.size() - 1] if ws.size() > 0 else ""


func refresh_gutters() -> void:
	if words == null or not lyric_tools:
		return
	var ends: Array = []
	for i in get_line_count():
		var t := get_line(i)
		set_line_gutter_text(i, GUTTER_RHYME, "")
		set_line_gutter_item_color(i, GUTTER_SYL, InkUI.MUTED)
		var n := words.line_syllables(t)
		var lo := words.line_syllables_min(t)
		set_line_gutter_text(i, GUTTER_SYL, "" if n == 0 else (str(n) if lo == n else "%d-%d" % [lo, n]))
		if t.strip_edges().begins_with("["):
			ends.clear()
			continue
		var w := last_word(t)
		if w.is_empty():
			continue
		var letter := ""
		for e in ends:
			if words.rhyme_level(w, e[0]) > 0:
				letter = e[1]
				break
		if letter.is_empty():
			var used := {}
			for e in ends:
				used[e[1]] = true
			letter = String.chr(65 + used.size())
		ends.append([w, letter])
		set_line_gutter_text(i, GUTTER_RHYME, letter)
		set_line_gutter_item_color(i, GUTTER_RHYME, SCHEME_COLOURS[(letter.unicode_at(0) - 65) % SCHEME_COLOURS.size()])


## The word the rhyme panel should show: the word at the caret; the line's last word when the
## caret is at the end of the line; on an empty line, the last word of the line above (you've just
## pressed Enter and want something that rhymes with it).
func rhyme_target() -> String:
	var n := get_caret_line()
	var line := get_line(n)
	var col := get_caret_column()
	var w := get_word_under_caret()
	if w.is_empty() or col >= line.strip_edges(false, true).length():
		w = last_word(line)
	while w.is_empty() and n > 0 and line.strip_edges().is_empty():
		n -= 1
		line = get_line(n)
		if line.strip_edges().begins_with("["):
			break
		w = last_word(line)
	return InkWords.clean(w)
