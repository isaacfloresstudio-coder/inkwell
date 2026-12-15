extends SceneTree

## Settings > ABOUT > LICENSES shows the MIT licence, the bundled fonts and the Godot engine's
## notices (the files a release must carry), and BACK returns to Settings.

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


func run() -> void:
	var S = load("res://scripts/app.gd")
	S.root_override = OS.get_user_data_dir().path_join("licenses_test_%d" % Time.get_ticks_usec())
	app = load("res://scenes/app.tscn").instantiate()
	root.add_child(app)
	await frames(5)
	app.settings_dialog()
	await frames()
	var btn = app.find_child("AboutLicenses", true, false)
	if btn == null:
		fail("Settings has no LICENSES button")
		return finish()
	btn.pressed.emit()
	await frames()
	var text = app.find_child("LicenseText", true, false)
	if text == null:
		fail("LICENSES dialog has no text")
		return finish()
	for needle in ["MIT License", "Copyright (c) 2026 Isaac Flores", "Atkinson Hyperlegible", "SIL OPEN FONT LICENSE", "Godot Engine", "FreeType", "Mbed TLS", "Carnegie Mellon University", "Kevin Atkinson"]:
		if needle not in text.text:
			fail("licence text is missing %s" % needle)
	if text.editable:
		fail("licence text is editable")
	var back = app.find_children("*", "Button", true, false).filter(func(b): return b.text == "BACK")
	if back.is_empty():
		fail("no BACK button")
	else:
		back[0].pressed.emit()
		await frames()
		if app.find_child("AboutLicenses", true, false) == null:
			fail("BACK did not return to Settings")
	finish()


func finish() -> void:
	print("LICENSES TEST ", "FAILED" if failed else "PASSED")
	quit(1 if failed else 0)
