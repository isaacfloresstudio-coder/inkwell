class_name InkBookcase
extends Container

## The shelf, laid out like TapeDeck's library: books stand on planks in rows that wrap to the
## next shelf, with empty shelves down to the bottom so it reads as a bookcase. Children are
## placed in order (spines, then the dashed + slot).

const ROW_H := 192.0
const BOOK_H := 160.0
const PLANK := 12.0
const GAP := 8.0
const PAD := 10.0

var view_h := 0.0
var plank_ys: Array = []


func _notification(what: int) -> void:
	if what == NOTIFICATION_SORT_CHILDREN:
		_layout()


func _layout() -> void:
	var x := PAD
	var y := PAD
	plank_ys.clear()
	for c in get_children():
		var ch := c as Control
		if ch == null or not ch.visible or ch.is_queued_for_deletion():
			continue
		var w := ch.custom_minimum_size.x
		var h := minf(ch.custom_minimum_size.y, BOOK_H)
		if x + w > size.x - PAD and x > PAD:
			plank_ys.append(y + BOOK_H)
			x = PAD
			y += ROW_H
		fit_child_in_rect(ch, Rect2(x, y + BOOK_H - h, w, h))
		x += w + GAP
	plank_ys.append(y + BOOK_H)
	var py := y + BOOK_H + ROW_H
	while py + PLANK < view_h:
		plank_ys.append(py)
		py += ROW_H
	var want := y + BOOK_H + PLANK + PAD
	if absf(custom_minimum_size.y - want) > 0.5:
		custom_minimum_size.y = want
	queue_redraw()


func _draw() -> void:
	for py in plank_ys:
		draw_rect(Rect2(0, py, size.x, PLANK), InkUI.INK)
		draw_rect(Rect2(2, py + 2, size.x - 4, PLANK - 4), InkUI.WOOD)
		draw_rect(Rect2(2, py + 2, size.x - 4, 2), InkUI.WOOD_HI)


## The dashed outline after the last book: click it for a new one (TapeDeck has the same).
class AddSlot extends Button:
	func _init() -> void:
		flat = true
		focus_mode = Control.FOCUS_NONE
		mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		custom_minimum_size = Vector2(InkSpine.WIDTH, InkBookcase.BOOK_H - 8.0)
		mouse_entered.connect(queue_redraw)
		mouse_exited.connect(queue_redraw)

	func _draw() -> void:
		InkUI.init_fonts()
		var hot := is_hovered()
		var r := Rect2(Vector2.ZERO, size)
		draw_rect(r, Color(InkUI.INK, 0.25 if hot else 0.12))
		var col := InkUI.GOLD_LIGHT if hot else Color(InkUI.ON_WOOD, 0.6)
		var i := 0.0
		while i < r.size.x:
			draw_rect(Rect2(i, 0, minf(4, r.size.x - i), 2), col)
			draw_rect(Rect2(i, r.size.y - 2, minf(4, r.size.x - i), 2), col)
			i += 8
		i = 0.0
		while i < r.size.y:
			draw_rect(Rect2(0, i, 2, minf(4, r.size.y - i)), col)
			draw_rect(Rect2(r.size.x - 2, i, 2, minf(4, r.size.y - i)), col)
			i += 8
		var font := InkUI.pixel_font
		var pw := font.get_string_size("+", HORIZONTAL_ALIGNMENT_LEFT, -1, 16).x
		draw_string(font, Vector2((r.size.x - pw) / 2.0, r.size.y / 2.0 + 8), "+", HORIZONTAL_ALIGNMENT_LEFT, -1, 16, col)
