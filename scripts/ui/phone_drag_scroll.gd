class_name PhoneDragScroll
extends RefCounted
## Phone page editors: a finger drag scrolls the page instead of selecting text and raising the
## keyboard. The press is held back until the finger lifts: a tap is then replayed to the editor
## (caret, keyboard, double-tap word select as usual); a drag only scrolls. Long-press
## (right-click emulation) is left alone.

const THRESHOLD := 14.0   # canvas px of movement before a touch counts as a scroll

var _press: InputEventMouseButton
var _scrolling := false
var _replaying := false


## The viewport focuses a control on touch-down, before it sees the event - and a focused editor
## raises the keyboard. So the editor only takes focus from a tap (see handle()), and code that
## focuses it on purpose while it's being edited still can.
func attach(edit: TextEdit) -> void:
	edit.focus_mode = Control.FOCUS_NONE
	edit.focus_exited.connect(func(): edit.focus_mode = Control.FOCUS_NONE)


## Returns true when the event was used (the caller accepts it).
func handle(edit: TextEdit, event: InputEvent) -> bool:
	if _replaying:
		return false
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			_press = event.duplicate()
			_scrolling = false
			return true
		if _press == null:
			return false
		var press := _press
		_press = null
		if _scrolling:
			_scrolling = false
			return true
		# A tap: hand the press and this release to the editor as if nothing had intercepted them.
		var down: InputEventMouseButton = press.duplicate()
		down.position = press.global_position
		var up: InputEventMouseButton = event.duplicate()
		up.position = event.global_position
		_replaying = true
		edit.focus_mode = Control.FOCUS_ALL
		edit.get_viewport().push_input(down, true)   # (already in viewport coordinates)
		edit.get_viewport().push_input(up, true)
		_replaying = false
		return true
	if event is InputEventMouseMotion and _press != null:
		if not _scrolling and absf(event.global_position.y - _press.global_position.y) > THRESHOLD:
			_scrolling = true
		if _scrolling:
			edit.scroll_vertical -= event.relative.y / maxf(1.0, float(edit.get_line_height()))
		return true
	return false
