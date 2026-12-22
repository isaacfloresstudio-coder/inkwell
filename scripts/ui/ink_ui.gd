class_name InkUI
extends RefCounted

## InkWell's look: PocketLog suite tokens, Press Start 2P for display text at 8/16/24 px,
## 2 px ink outline + hard bevel, gold = selected, no radius or gradients.

const INK := Color("211810")
const TEXT := Color("49382f")
const MUTED := Color("755445")
const HEADING := Color("573527")
const PAPER := Color("f0dfb5")
const PAPER_HI := Color("fff6da")
const CARD := Color("ead7a5")
const BORDER := Color("c49a58")
const WOOD := Color("68452f")
const WOOD_HI := Color("805637")
const WOOD_SHADE := Color("4a3122")
const WOOD_DARK := Color("38272a")
const MENU := Color("2a1d1a")
const GOLD := Color("d2a35e")
const GOLD_LIGHT := Color("f4d58a")
const ON_WOOD := Color("f7e5ae")
const LEAF := Color("637947")
const REC := Color("c8453a")
const PLUM := Color("8c3b5e")
const STATUS_FILL := {"idea": Color("e8d6f0"), "draft": Color("f4d58a"), "done": Color("cfe0a8")}
## Book colours (index stored in book.json; -1 = Scratch paper).
const BOOK_COLOURS := [Color("3d5a80"), Color("8a5a2b"), Color("637947"), Color("8c3b5e"), Color("4f6d7a"), Color("b5651d"), Color("6b4f8a"), Color("2f6f5e")]

## Writing fonts (Settings): all SIL Open Font License, see assets/fonts/*-OFL.txt.
const WRITE_FONTS := {
	"sans": ["SANS", "res://assets/fonts/AtkinsonHyperlegible-Regular.ttf"],
	"typewriter": ["TYPEWRITER", "res://assets/fonts/CourierPrime-Regular.ttf"],
	"serif": ["SERIF", "res://assets/fonts/Lora-Variable.ttf"],
}

const TOUCH := 44.0   # phone: smallest tap target (logical px)

static var pixel_font: Font
static var body_font: Font


static func init_fonts() -> void:
	if pixel_font == null:
		pixel_font = load("res://assets/fonts/PressStart2P-Regular.ttf")
		body_font = load("res://assets/fonts/AtkinsonHyperlegible-Regular.ttf")


static func write_font(key: String) -> Font:
	return load(WRITE_FONTS.get(key, WRITE_FONTS.sans)[1])


static func book_colour(i: int) -> Color:
	return PAPER if i < 0 else BOOK_COLOURS[i % BOOK_COLOURS.size()]


## Flat box with an ink border and a hard bevel (light top-left inset is drawn via border colours).
static func box(fill: Color, border: Color = INK, width: int = 2, pad: int = 0, shadow: int = 0) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = fill
	s.border_color = border
	s.set_border_width_all(width)
	s.set_content_margin_all(pad)
	s.anti_aliasing = false
	if shadow > 0:
		s.shadow_color = Color(0, 0, 0, 0.45)
		s.shadow_size = 0
		s.shadow_offset = Vector2(shadow, shadow)
	return s


static func pad_box(fill: Color, border: Color, h: int, v: int, width: int = 2) -> StyleBoxFlat:
	var s := box(fill, border, width)
	s.content_margin_left = h
	s.content_margin_right = h
	s.content_margin_top = v
	s.content_margin_bottom = v
	return s


static func px(text: String, size: int = 8, colour: Color = HEADING) -> Label:
	init_fonts()
	var l := Label.new()
	l.text = text
	l.add_theme_font_override("font", pixel_font)
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", colour)
	return l


static func label(text: String, size: int = 14, colour: Color = TEXT) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", colour)
	return l


## Popup menus (MORE, + SECTION, right-click) in the paper/ink look instead of Godot's grey.
static func style_menus(t: Theme) -> void:
	init_fonts()
	t.set_stylebox("panel", "PopupMenu", pad_box(PAPER_HI, INK, 6, 6))
	t.set_stylebox("hover", "PopupMenu", pad_box(GOLD_LIGHT, GOLD_LIGHT, 10, 4))
	t.set_stylebox("separator", "PopupMenu", pad_box(Color(BORDER, 0.6), Color(BORDER, 0.6), 0, 0))
	for k in ["font_color", "font_hover_color", "font_accelerator_color"]:
		t.set_color(k, "PopupMenu", INK if k != "font_accelerator_color" else MUTED)
	t.set_color("font_disabled_color", "PopupMenu", Color(MUTED, 0.6))
	# phone: rows at least 44 px tall to tap (desktop keeps its compact menus)
	t.set_font_size("font_size", "PopupMenu", 15 if not AppPhone.is_phone() else 16)
	t.set_constant("v_separation", "PopupMenu", 10 if not AppPhone.is_phone() else 26)
	t.set_constant("item_start_padding", "PopupMenu", 10)
	t.set_constant("item_end_padding", "PopupMenu", 16)
	t.set_stylebox("panel", "TooltipPanel", pad_box(PAPER_HI, INK, 8, 6))
	t.set_color("font_color", "TooltipLabel", INK)
	t.set_font_size("font_size", "TooltipLabel", 14)


## Runs f(width) now (deferred) and whenever the window is resized, for layouts that adapt to
## it (narrow windows drop side panels, shrink columns). width = the window's content width
## (window minus the usual 16 px margins) - measured from the window, not from a container,
## because a container is never narrower than what it holds and so would never shrink back.
static func on_width(node: Control, f: Callable) -> void:
	var run := func():
		if is_instance_valid(node) and node.is_inside_tree():
			f.call(node.get_viewport_rect().size.x - 32.0)
	var vp := node.get_viewport() if node.is_inside_tree() else null
	if vp == null:
		node.ready.connect(func(): _watch(node, run), CONNECT_ONE_SHOT)
	else:
		_watch(node, run)
	run.call_deferred()


static func _watch(node: Control, run: Callable) -> void:
	var vp := node.get_viewport()
	vp.size_changed.connect(run)
	node.tree_exiting.connect(func(): if vp.size_changed.is_connected(run): vp.size_changed.disconnect(run), CONNECT_ONE_SHOT)


## Pixel button. style: "paper" | "gold" | "dark" | "red" (the one destructive style: DELETE).
static func button(text: String, style: String = "paper", key_hint: String = "") -> Button:
	init_fonts()
	var b := Button.new()
	b.text = text
	if not key_hint.is_empty() and not AppPhone.is_phone():
		b.tooltip_text = key_hint   # shortcut hints live in tooltips, never in the button text
	var pv := 14 if AppPhone.is_phone() else 9   # phone: taller touch targets
	b.focus_mode = Control.FOCUS_NONE
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.add_theme_font_override("font", pixel_font)
	b.add_theme_font_size_override("font_size", 8)
	var fill: Color = {"paper": PAPER, "gold": GOLD, "dark": WOOD_SHADE, "red": REC.darkened(0.2)}[style]
	var fg := ON_WOOD if style in ["dark", "red"] else INK
	for k in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
		b.add_theme_color_override(k, fg)
	b.add_theme_stylebox_override("normal", _bevel(fill, 12, pv))
	b.add_theme_stylebox_override("hover", _bevel({"dark": WOOD_HI, "red": REC}.get(style, GOLD_LIGHT), 12, pv))
	b.add_theme_stylebox_override("pressed", _bevel(GOLD, 12, pv, true))
	b.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	b.add_theme_stylebox_override("disabled", _bevel(fill.darkened(0.15), 12, pv))
	if AppPhone.is_phone():
		b.custom_minimum_size.y = TOUCH   # anything tapped is at least 44 px tall
	return b


static func _bevel(fill: Color, h: int, v: int, pressed: bool = false) -> StyleBoxFlat:
	var s := pad_box(fill, INK, h, v)
	s.shadow_color = INK
	s.shadow_size = 0
	s.shadow_offset = Vector2(0, 0) if pressed else Vector2(2, 2)
	return s


static func chip(status: String) -> Label:
	var l := px(status.to_upper(), 8, INK)
	l.add_theme_stylebox_override("normal", pad_box(STATUS_FILL.get(status, PAPER), INK, 5, 4))
	return l


static func panel(fill: Color = PAPER, pad: int = 0) -> PanelContainer:
	var p := PanelContainer.new()
	var s := box(fill, INK, 2, pad, 4)
	p.add_theme_stylebox_override("panel", s)
	return p


static func line_edit(text: String = "", size: int = 18) -> LineEdit:
	var e := LineEdit.new()
	e.text = text
	e.add_theme_font_size_override("font_size", size)
	e.add_theme_color_override("font_color", INK)
	e.add_theme_color_override("caret_color", INK)
	e.add_theme_color_override("selection_color", Color(GOLD, 0.5))
	e.add_theme_stylebox_override("normal", pad_box(PAPER_HI, INK, 10, 8))
	e.add_theme_stylebox_override("focus", pad_box(Color("fff0c5"), INK, 10, 8))
	return e


static func hbox(sep: int = 8) -> HBoxContainer:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", sep)
	return h


static func vbox(sep: int = 8) -> VBoxContainer:
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", sep)
	return v


static func spacer() -> Control:
	var c := Control.new()
	c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return c


static func margin(child: Control, l: int, t: int, r: int, b: int) -> MarginContainer:
	var m := MarginContainer.new()
	m.add_theme_constant_override("margin_left", l)
	m.add_theme_constant_override("margin_top", t)
	m.add_theme_constant_override("margin_right", r)
	m.add_theme_constant_override("margin_bottom", b)
	m.add_child(child)
	return m


## "today 14:32" / "yesterday" / "Dec 3"
static func when(iso: String) -> String:
	if iso.length() < 10:
		return ""
	var today := Time.get_date_string_from_system()
	var day := iso.left(10)
	if day == today:
		return "today " + iso.substr(11, 5)
	var y := Time.get_date_string_from_unix_time(int(Time.get_unix_time_from_system()) - 86400)
	if day == y:
		return "yesterday"
	var months := ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
	var d := Time.get_datetime_dict_from_datetime_string(iso, false)
	return "%s %d" % [months[int(d.month) - 1], int(d.day)]
