class_name InkSpine
extends Button

## A book on the shelf, drawn like a TapeDeck library spine so the two apps match: a coloured
## spine in a 2 px ink frame with a hard bevel, gold bands near the top and bottom, and the title
## up the middle. Scratch is a striped scratch-paper notebook.
## Click = select it (the card beside the shelf shows its pages); double-click = open it;
## right-click = its menu.

signal open_requested
signal menu_requested

const WIDTH := 56.0
const HEIGHT := 160.0

var book: Dictionary
var selected := false:
	set(v):
		selected = v
		queue_redraw()


func _init(b: Dictionary, is_selected: bool = false) -> void:
	book = b
	selected = is_selected
	flat = true
	focus_mode = Control.FOCUS_NONE
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	tooltip_text = "%s - %d page%s\nDouble-click to open" % [b.title, b.pages.size(), "" if b.pages.size() == 1 else "s"]
	# A little height variety (stable per book) so the shelf doesn't look like a bar chart.
	custom_minimum_size = Vector2(WIDTH, HEIGHT - float(absi(hash(str(b.id))) % 18))
	mouse_entered.connect(queue_redraw)
	mouse_exited.connect(queue_redraw)


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_LEFT and event.double_click:
			accept_event()
			open_requested.emit()
		elif event.button_index == MOUSE_BUTTON_RIGHT:
			accept_event()
			menu_requested.emit()


func _draw() -> void:
	InkUI.init_fonts()
	var lift := 4.0 if is_hovered() and not selected else 0.0
	var r := Rect2(Vector2(0, -lift), size)
	var scraps: bool = book.id == InkStore.SCRAPS_ID
	if selected:
		draw_rect(Rect2(r.position - Vector2(4, 4), r.size + Vector2(8, 4)), InkUI.GOLD_LIGHT)
	draw_rect(r, InkUI.INK)
	var inner := r.grow(-2)
	draw_rect(inner, InkUI.book_colour(int(book.get("colour", 0))) if not scraps else InkUI.PAPER)
	if scraps:
		var y := inner.position.y + 6
		while y < inner.end.y - 2:
			draw_rect(Rect2(inner.position.x, y, inner.size.x, 2), Color("ddc690"))
			y += 8
	# hard bevel: light top-left, dark bottom-right
	draw_rect(Rect2(inner.position, Vector2(inner.size.x, 2)), Color(1, 1, 1, 0.25))
	draw_rect(Rect2(inner.position, Vector2(2, inner.size.y)), Color(1, 1, 1, 0.25))
	draw_rect(Rect2(Vector2(inner.position.x, inner.end.y - 2), Vector2(inner.size.x, 2)), Color(0, 0, 0, 0.25))
	draw_rect(Rect2(Vector2(inner.end.x - 2, inner.position.y), Vector2(2, inner.size.y)), Color(0, 0, 0, 0.25))
	var band := Color(InkUI.GOLD_LIGHT, 0.9) if not scraps else InkUI.BORDER
	draw_rect(Rect2(inner.position.x, r.position.y + 12, inner.size.x, 4), band)
	draw_rect(Rect2(inner.position.x, r.end.y - 16, inner.size.x, 4), band)
	# title up the spine
	var font := InkUI.pixel_font
	var title := str(book.title).to_upper()
	var avail := r.size.y - 44.0
	while title.length() > 1 and font.get_string_size(title, HORIZONTAL_ALIGNMENT_LEFT, -1, 8).x > avail:
		title = title.left(title.length() - 2) + "."
	var tw := font.get_string_size(title, HORIZONTAL_ALIGNMENT_LEFT, -1, 8).x
	var c := r.get_center()
	draw_set_transform(Vector2(c.x + 4, c.y + tw / 2.0), -PI / 2)
	if not scraps:
		draw_string(font, Vector2(-1, 1), title, HORIZONTAL_ALIGNMENT_LEFT, -1, 8, Color(InkUI.INK, 0.45))
	draw_string(font, Vector2.ZERO, title, HORIZONTAL_ALIGNMENT_LEFT, -1, 8, InkUI.INK if scraps else Color("fff7e0"))
	draw_set_transform(Vector2.ZERO)
