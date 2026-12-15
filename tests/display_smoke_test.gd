extends SceneTree

## Display size: Ctrl+= / Ctrl+- step the UI scale (content_scale_factor + the saved setting),
## Ctrl+0 goes back to AUTO; the page layout follows (paper within the window, rhyme panel
## ~a quarter of the width); a larger writing size gives wider paper; dialogs taller than the
## window scroll inside it.

var app: InkApp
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


func key(code: int, ctrl := false) -> void:
	for pressed in [true, false]:
		var e := InputEventKey.new()
		e.keycode = code
		e.physical_keycode = code
		e.ctrl_pressed = ctrl
		e.pressed = pressed
		root.push_input(e)
	await frames(3)


func run() -> void:
	var dir := OS.get_user_data_dir().path_join("display_test")
	if DirAccess.dir_exists_absolute(dir):
		OS.move_to_trash(dir)
	InkApp.root_override = dir
	app = preload("res://scenes/app.tscn").instantiate()
	root.add_child(app)
	await frames(5)
	app.new_page()
	await frames(5)
	if app.screen != "page":
		return finish("a new page opens")

	var base := app.ui_scale
	await key(KEY_EQUAL, true)
	if app.ui_scale <= base or not is_equal_approx(root.content_scale_factor, app.ui_scale):
		fail("Ctrl+= makes everything bigger (%s -> %s, factor %s)" % [base, app.ui_scale, root.content_scale_factor])
	if float(app.setting("ui_scale")) != app.ui_scale:
		fail("the chosen size is saved (%s)" % app.setting("ui_scale"))
	await key(KEY_MINUS, true)
	await key(KEY_MINUS, true)
	if app.ui_scale > base:
		fail("Ctrl+- makes it smaller again (%s)" % app.ui_scale)
	await key(KEY_0, true)
	if float(app.setting("ui_scale")) != 0.0 or not is_equal_approx(app.ui_scale, app.detected_scale()):
		fail("Ctrl+0 = AUTO (%s, %s)" % [app.setting("ui_scale"), app.ui_scale])

	# Page layout: paper + rhyme panel fit inside the window.
	await frames(4)
	var view := app.get_viewport_rect().size
	var side: Control = app.find_child("RhymeSide", true, false)
	var paper: Control = app.editor.get_parent().get_parent() if app.editor != null else null
	if side == null or paper == null:
		return finish("page has paper and rhyme panel")
	if side.get_global_rect().end.x > view.x + 1 or paper.get_global_rect().position.x < 0:
		fail("paper and rhymes fit in the window (%s, %s, view %s)" % [paper.get_global_rect(), side.get_global_rect(), view])
	var narrow := paper.size.x
	app.set_setting("size", 24)
	app.get_meta("page_fit").call()
	await frames(3)
	if app.get_viewport_rect().size.x > 1400 and paper.size.x <= narrow:
		fail("bigger writing size -> wider paper (%s -> %s)" % [narrow, paper.size.x])
	app.set_setting("size", 20)

	# Narrow window (InkWell snapped to half a screen): top-bar buttons move into MORE, the rhyme
	# panel steps aside, the paper fits - and everything comes back when the window widens again.
	root.size = Vector2i(640, 480)
	await frames(6)
	view = app.get_viewport_rect().size
	var sidebar: Control = app.find_child("Sidebar", true, false)
	if sidebar == null or sidebar.visible:
		fail("narrow window hides the sidebar")
	if side.visible:
		fail("narrow window hides the rhyme panel")
	if paper.get_global_rect().end.x > view.x + 1:
		fail("narrow: paper fits (%s, view %s)" % [paper.get_global_rect(), view])
	for b in app.find_children("*", "Button", true, false):
		if b.is_visible_in_tree() and b.get_global_rect().end.x > view.x + 1:
			fail("narrow: '%s' is off the window (%s)" % [b.text, b.get_global_rect()])
	var pm: Button = app.find_child("PageMenu", true, false)
	var more: Button = app.find_child("TopMore", true, false)
	if not pm.is_visible_in_tree() and not (more != null and more.visible):
		fail("narrow: the page menu is still reachable")
	root.size = Vector2i(1280, 800)
	await frames(6)
	if not side.visible or not sidebar.visible or not pm.is_visible_in_tree():
		fail("wide again: sidebar, rhyme panel and buttons come back (%s, %s, %s)" % [sidebar.visible, side.visible, pm.is_visible_in_tree()])
	if paper.size.x < 600:
		fail("wide again: the paper grows back (%s)" % paper.size.x)
	root.size = Vector2i(960, 640)
	await frames(4)

	# Settings is taller than a 640 px window: it must scroll, not overflow.
	app.settings_dialog()
	await frames(5)
	var panel: Control = app.overlay.get_child(0).get_child(0)
	if panel.get_global_rect().end.y > app.get_viewport_rect().size.y + 1 or panel.get_global_rect().position.y < -1:
		fail("settings fits in the window (%s, view %s)" % [panel.get_global_rect(), app.get_viewport_rect().size])
	if app.find_children("Setting_ui_scale_*", "Button", true, false).size() != 5:
		fail("settings offers AUTO + 4 display sizes")
	app.close_overlay()
	finish()


func finish(why: String = "") -> void:
	if not why.is_empty():
		fail(why)
	print("INK_DISPLAY_FAIL" if failed else "INK_DISPLAY_PASS")
	quit(1 if failed else 0)
