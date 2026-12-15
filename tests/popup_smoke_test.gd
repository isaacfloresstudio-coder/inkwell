extends SceneTree

## Dialogs stay open while you scroll the wheel over them - past their end and over the dark
## scrim too - and a real click outside still closes them.

var app
var failed := false


func fail(what: String) -> void:
	failed = true
	push_error("FAIL: " + what)
	print("FAIL: ", what)


func _initialize() -> void:
	run.call_deferred()


func frames(n: int = 3) -> void:
	for i in n:
		await process_frame


func mouse(button: int, at: Vector2) -> void:
	for pressed in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = button
		e.pressed = pressed
		e.position = at
		e.global_position = at
		root.push_input(e, true)
		await process_frame


func run() -> void:
	var S = load("res://scripts/app.gd")
	S.root_override = OS.get_user_data_dir().path_join("popup_test_%d" % Time.get_ticks_usec())
	app = load("res://scenes/app.tscn").instantiate()
	root.add_child(app)
	root.size = Vector2i(900, 560)   # small enough that settings has to scroll
	await frames(5)
	app.settings_dialog()
	await frames(5)
	if app.overlay == null:
		return finish("settings opens")
	var panel: Control = app.overlay.get_child(0).get_child(0)
	var inside := panel.get_global_rect().get_center()
	var outside := Vector2(8, 8)
	for i in 60:   # far past the end of the dialog
		await mouse(MOUSE_BUTTON_WHEEL_DOWN, inside)
	if app.overlay == null or not is_instance_valid(app.overlay):
		return finish("scrolling down past the end of a dialog keeps it open")
	for i in 60:
		await mouse(MOUSE_BUTTON_WHEEL_UP, inside)
	for b in [MOUSE_BUTTON_WHEEL_DOWN, MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_LEFT, MOUSE_BUTTON_WHEEL_RIGHT, MOUSE_BUTTON_MIDDLE]:
		await mouse(b, outside)
	await frames(2)
	if app.overlay == null or not is_instance_valid(app.overlay):
		return finish("the wheel over the dark area keeps it open")
	await mouse(MOUSE_BUTTON_LEFT, outside)
	await frames(2)
	if app.overlay != null and is_instance_valid(app.overlay) and not app.overlay.is_queued_for_deletion():
		fail("a click outside still closes it")
	finish()


func finish(why: String = "") -> void:
	if not why.is_empty():
		fail(why)
	print("POPUP_FAIL" if failed else "POPUP_PASS")
	quit(1 if failed else 0)
