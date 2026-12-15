class_name AppPhone
extends RefCounted

## Phone (Android) support shared by the desktop code: where the library lives, the UI scale for
## a phone screen, the on-screen keyboard and the back gesture. Everything here is a no-op on
## desktop, so tests and the Windows build never take these paths.
##
## Storage: the library lives in Documents/InkWell - visible in the Files app and easy to copy to
## the PC - which needs Android's "All files access". If the user declines, it lives inside the
## app instead (removed if the app is uninstalled); the choice is kept in user://phone.json.

const ALL_FILES := "android.permission.MANAGE_EXTERNAL_STORAGE"
const CHOICE_FILE := "user://phone.json"
const PHONE_WIDTH := 400.0   # logical width of a phone in portrait (text sized like the desktop)

static var simulate := false   # --phone: desktop screenshots/tests of the phone layout


static func is_phone() -> bool:
	return simulate or OS.has_feature("mobile")


static func is_android() -> bool:
	return OS.get_name() == "Android"


static func files_allowed() -> bool:
	return not is_android() or ALL_FILES in OS.get_granted_permissions()


## A folder as people know it: C:\\Users\\... on Windows, Documents/InkWell on a phone.
static func show_path(p: String) -> String:
	if OS.get_name() == "Windows":
		return p.replace("/", "\\")
	if p.begins_with(OS.get_user_data_dir()):
		return "inside the app" + p.trim_prefix(OS.get_user_data_dir())
	return p.trim_prefix("/storage/emulated/0/")


static func app_root(folder: String) -> String:
	return OS.get_user_data_dir().path_join(folder)


static func _choice() -> String:
	if not FileAccess.file_exists(CHOICE_FILE):
		return ""
	var d = JSON.parse_string(FileAccess.get_file_as_string(CHOICE_FILE))
	return str(d.get("storage", "")) if d is Dictionary else ""


static func _save_choice(c: String) -> void:
	var f := FileAccess.open(CHOICE_FILE, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify({"storage": c}))


## The library folder to open on this device: `wanted` on desktop or once files are allowed,
## the in-app folder if the user chose that, or "" if we still have to ask.
static func resolve_root(wanted: String, folder: String) -> String:
	if not is_android() or files_allowed():
		return wanted
	if _choice() == "app":
		return app_root(folder)
	return ""


## UI scale on a phone: the screen's width maps to PHONE_WIDTH logical px (S25: 1080 px -> 2.7).
static func phone_scale() -> float:
	var r := DisplayServer.screen_get_usable_rect(DisplayServer.window_get_current_screen())
	var w := float(mini(r.size.x, r.size.y)) if r.size.x > 0 else 1080.0
	return clampf(snappedf(w / PHONE_WIDTH, 0.05), 1.0, 4.0)


## Height of the on-screen keyboard in logical px (0 when hidden or on desktop).
static func keyboard_height(scale: float) -> float:
	if not is_phone():
		return 0.0
	return float(DisplayServer.virtual_keyboard_get_height()) / maxf(scale, 0.01)


## Shows the "where should your library live?" page inside `host` and returns the chosen folder.
static func ask_storage(host: Control, wanted: String, folder: String, app_name: String, ui_scale: float) -> String:
	var helper := _Ask.new()
	helper.wanted = wanted
	helper.folder = folder
	host.add_child(helper)
	helper.build(app_name, ui_scale)
	var root: String = await helper.done
	helper.queue_free()
	return root


class _Ask extends Control:
	signal done(root: String)
	var wanted := ""
	var folder := ""
	var note: Label

	func build(app_name: String, _s: float) -> void:
		name = "StorageAsk"
		set_anchors_preset(Control.PRESET_FULL_RECT)
		size_flags_vertical = Control.SIZE_EXPAND_FILL
		var page := InkUI.panel(InkUI.PAPER, 0)
		page.set_anchors_preset(Control.PRESET_FULL_RECT)
		add_child(page)
		var v := InkUI.vbox(14)
		page.add_child(InkUI.margin(v, 22, 40, 22, 24))
		v.add_child(InkUI.px(app_name.to_upper(), 16))
		var t := InkUI.label("Where should your library live?", 20, InkUI.HEADING)
		t.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		v.add_child(t)
		var a := InkUI.label("In Documents/%s on this phone. You can see the files in the Files app and copy them to your PC. Android asks you to turn on \"All files access\" for %s - it only uses its own folder." % [folder, app_name], 16, InkUI.TEXT)
		a.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		v.add_child(a)
		var allow := InkUI.button("USE DOCUMENTS/%s" % folder.to_upper(), "gold")
		allow.name = "StorageAllow"
		allow.custom_minimum_size.y = 52
		allow.pressed.connect(_allow)
		v.add_child(allow)
		var b := InkUI.label("Or keep it inside the app. Nothing to allow, but other apps can't see it, and it's deleted if you uninstall %s. You can still move pages with export and import." % app_name, 15, InkUI.MUTED)
		b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		v.add_child(b)
		var keep := InkUI.button("KEEP IT IN THE APP", "paper")
		keep.name = "StorageKeep"
		keep.custom_minimum_size.y = 52
		keep.pressed.connect(_keep)
		v.add_child(keep)
		note = InkUI.label("", 15, InkUI.REC)
		note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		v.add_child(note)

	func _finish(root: String) -> void:
		# deferred: never resume the app's start-up from inside a notification
		if not is_queued_for_deletion():
			set_process_mode(Node.PROCESS_MODE_DISABLED)
			done.emit.call_deferred(root)

	func _allow() -> void:
		if AppPhone.files_allowed():
			_finish(wanted)
			return
		OS.request_permissions()   # opens Android's "All files access" page; we check on return

	func _keep() -> void:
		AppPhone._save_choice("app")
		_finish(AppPhone.app_root(folder))

	func _notification(what: int) -> void:
		if what == NOTIFICATION_APPLICATION_RESUMED or what == NOTIFICATION_APPLICATION_FOCUS_IN:
			if AppPhone.files_allowed() and process_mode != Node.PROCESS_MODE_DISABLED:
				AppPhone._save_choice("documents")
				_finish(wanted)
			elif note != null and is_inside_tree():
				note.text = ""
