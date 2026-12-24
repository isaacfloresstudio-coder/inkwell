extends SceneTree

## Opt-in update check: version comparison, the Settings > ABOUT > UPDATES controls (off by default),
## and the "newer version" card with DOWNLOAD / LATER. No network: tests never start a check.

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
	for c in [["0.2.0", "0.1.0", true], ["v0.1.1", "0.1.0", true], ["0.10.0", "0.9.9", true], ["1.0.0", "0.99.99", true],
			["0.1.0", "0.1.0", false], ["v0.1.0", "0.1.0", false], ["0.0.9", "0.1.0", false], ["0.2.0-beta", "0.2.0", false]]:
		if AppUpdate.is_newer(c[0], c[1]) != c[2]:
			fail("is_newer(%s, %s) should be %s" % c)
	if AppUpdate.current_version() != "0.2.0":
		fail("config/version should be 0.2.0, is %s" % AppUpdate.current_version())

	var S = load("res://scripts/app.gd")
	S.root_override = OS.get_user_data_dir().path_join("update_test_%d" % Time.get_ticks_usec())
	app = load("res://scenes/app.tscn").instantiate()
	root.add_child(app)
	root.size = Vector2i(1280, 800)
	await frames(5)
	if app.setting("check_updates") != false:
		fail("update checks must be off until the user turns them on")
	if app.get_node_or_null("AppUpdate") != null:
		fail("an update check started on its own")

	app.settings_dialog()
	await frames()
	if app.find_child("AboutCheckUpdates", true, false) == null:
		fail("Settings has no CHECK NOW button")
	var on: Array = app.find_children("Setting_check_updates_*", "Button", true, false)
	if on.size() != 2:
		fail("Settings should offer the two UPDATES choices, found %d" % on.size())
	else:
		on[0].pressed.emit()
		await frames()
		if app.setting("check_updates") != true:
			fail("choosing CHECK WHEN ... STARTS should turn checks on")
	app.close_overlay()

	app.show_update_notice("0.3.0", "https://example.invalid/release")
	await frames()
	var card = app.get_node_or_null("UpdateNotice")
	if card == null:
		fail("no update notice shown")
	else:
		var texts: Array = card.find_children("*", "Label", true, false).map(func(l): return l.text)
		if not texts.any(func(t): return "0.3.0 is available" in t and "you have 0.2.0" in t):
			fail("notice text: %s" % [texts])
		if card.find_child("UpdateDownload", true, false) == null:
			fail("notice has no DOWNLOAD button")
		var later: Array = card.find_children("*", "Button", true, false).filter(func(b): return b.text == "LATER")
		if later.is_empty():
			fail("notice has no LATER button")
		else:
			later[0].pressed.emit()
			await frames()
			if is_instance_valid(card) and not card.is_queued_for_deletion():
				fail("LATER should close the notice")
	print("UPDATE TEST ", "FAILED" if failed else "PASSED")
	quit(1 if failed else 0)
