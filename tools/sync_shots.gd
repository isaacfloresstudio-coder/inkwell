extends SceneTree

## Screenshots of the Wi-Fi sync screens (docs/SYNC.md section 5), never touching real data:
## a temp library and temp pair files under this run's user dir (run it with APPDATA pointed at a
## temp folder), sync only on 127.0.0.1.
##   PC:    godot --path . -s res://tools/sync_shots.gd -- --which=pc --out=<dir> --ui-scale=1 --size=1280x800
##   phone: godot --path . -s res://tools/sync_shots.gd -- --which=phone --out=<dir> --phone --ui-scale=1 --size=400x860
## Writes <out>/<which>_<screen>[_<scale>x].png.

const SONG := "[Verse 1]\nStreetlights hum like they know my name\nI drive the long way home again\n\n[Chorus]\nNight drive, night drive\nHold the wheel and stay alive\n"

var app: InkApp
var out := ""
var which := "pc"
var tag := ""
var base := ""
var lib := ""


func _initialize() -> void:
	run.call_deferred()


func frames(n: int = 4) -> void:
	for i in n:
		await process_frame


func shot(name: String) -> void:
	await frames(8)
	await create_timer(0.4).timeout
	var path := out.path_join("%s_%s%s.png" % [which, name, tag])
	root.get_texture().get_image().save_png(path)
	print("SHOT ", path)


func scroll_to(n: String) -> void:
	var sec: Control = app.overlay.find_child(n, true, false)
	var sc: ScrollContainer = app.overlay.find_children("*", "ScrollContainer", true, false)[0]
	await frames(4)
	sc.scroll_vertical = int(sec.get_global_rect().position.y - sc.get_global_rect().position.y) + sc.scroll_vertical - 8


func book_named(title: String) -> Dictionary:
	for b in app.store.books:
		if str(b.title) == title:
			return b
	return {}


func seed_library() -> void:
	var s := InkStore.new(lib)
	s.load_all()
	var songs := s.create_book("Songs", "lyrics", 2, "")
	var nd := s.create_page(songs, "Night Drive")
	nd.body = SONG
	s.save_page(songs, nd)
	var gl := s.create_page(songs, "Glass Houses")
	gl.body = "[Verse 1]\nWe throw the first stone\nAnd it comes back home\n"
	s.save_page(songs, gl)
	var jr := s.create_book("Journal", "journal", 5, "")
	var today := Time.get_date_string_from_system()
	var day1 := Time.get_date_string_from_unix_time(int(Time.get_unix_time_from_system()) - 86400)
	for i in 3:
		var d := Time.get_date_string_from_unix_time(int(Time.get_unix_time_from_system()) - 86400 * (1 + 2 * i))
		var p := s.open_journal_day(jr, d)
		p.body = "Wrote the chorus on the bus.\nThe bridge still needs a lift.\n" if i == 0 else "Studio day %d.\n" % i
		s.save_page(jr, p)
	var sc := s.find_book(InkStore.SCRAPS_ID)
	var sp := s.load_page(sc, str(sc.pages[0].id))
	sp.body = "a hook: glass houses\nrhyme 'stone' with 'phone'?\n"
	s.save_page(sc, sp)
	s.state["last_book"] = ""
	s.state["last_page"] = ""
	s.save_state()
	# conflict copies, as a sync leaves them
	var ad := SyncAdapterInkWell.new()
	var peer := "Phone" if which == "pc" else "PC"
	var nrel := "Songs/Night Drive.md"
	var ncopy := InkSync.conflict_name(lib, nrel, peer)
	SyncManifest.write_bytes_atomic(lib.path_join(ncopy), ad.conflict_copy_bytes(nrel, InkStore.read_text(lib.path_join(nrel)).replace("Hold the wheel and stay alive", "Hold the wheel and feel alive").to_utf8_buffer()))
	ad.register_conflict_copy(lib, ncopy, nrel)
	var trel := "Journal/%s.md" % day1
	var tcopy := InkSync.conflict_name(lib, trel, peer)
	SyncManifest.write_bytes_atomic(lib.path_join(tcopy), ad.conflict_copy_bytes(trel, InkStore.read_text(lib.path_join(trel)).replace("The bridge still needs a lift.", "Mixed the demo at night.").to_utf8_buffer()))
	ad.register_conflict_copy(lib, tcopy, trel)
	print("seeded ", lib, " ", today)


func pair_file(role: String, name: String) -> void:
	var p := SyncPairing.new(base.path_join("user/sync_pairs.json"), base.path_join("user/sync_device.json"), "PC" if which == "pc" else "Phone")
	var two_min := Time.get_datetime_string_from_unix_time(int(Time.get_unix_time_from_datetime_string(Time.get_datetime_string_from_system())) - 125)
	p.save_pair(SyncPairing.new_uuid(), {"secret": SyncPairing.random_hex(32), "name": name, "app": "inkwell", "role": role,
		"last_ip": "127.0.0.1", "port": 1, "paired_at": two_min, "last_sync": two_min})


func start_app() -> void:
	if app != null:
		app.queue_free()
		await frames(2)
	InkApp.root_override = lib
	app = load("res://scenes/app.tscn").instantiate()
	root.add_child(app)
	await frames(8)
	app.close_overlay()
	app.show_shelf()
	await frames(4)


func open_copy(book_title: String) -> void:
	var b := book_named(book_title)
	for e in b.pages:
		if not InkStore.conflict_of(str(e.file)).is_empty():
			app.open_page(str(b.id), str(e.id))
			return


func run() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.trim_prefix("--out=")
		elif a.begins_with("--which="):
			which = a.trim_prefix("--which=")
		elif a.begins_with("--ui-scale=") and a.trim_prefix("--ui-scale=").to_float() != 1.0:
			tag = "_%sx" % a.trim_prefix("--ui-scale=")
	DirAccess.make_dir_recursive_absolute(out)
	base = OS.get_user_data_dir().path_join("sync_shots_%d" % Time.get_ticks_usec())
	lib = base.path_join("InkWell")
	InkSync.user_dir_override = base.path_join("user")
	InkSync.bind_override = "127.0.0.1"
	InkSync.port_override = 0
	InkSync.discovery_port_override = 48100 + randi() % 800
	InkSync.discovery_targets = ["127.0.0.1"]
	InkApp.inbox_override = base.path_join("inbox")
	seed_library()
	if which == "pc":
		await start_app()
		app.settings_dialog()
		await scroll_to("SyncSection")
		await shot("settings_unpaired")
		app.find_child("SyncPairPhone", true, false).pressed.emit()
		await frames(4)
		await scroll_to("SyncSection")
		await shot("pairing_code")
		app.close_overlay()
		pair_file("client", "Phone")
		await start_app()
		await shot("shelf_footer")
		app.settings_dialog()
		await scroll_to("SyncSection")
		await shot("settings_paired")
		app.close_overlay()
		open_copy("Songs")
		await shot("conflict_page")
		var b := book_named("Songs")
		app.open_book(str(b.id))
		await shot("book_conflict")
		var jr := book_named("Journal")
		app.journal_month = Time.get_date_string_from_system().left(7)
		app.open_book(str(jr.id))
		await shot("journal_conflict")
		app.flash("1 page changed on both. Both versions are kept: compare and delete the one you don't want.", 6.0)
		await shot("toast_conflict")
	else:
		# a PC to find: a bare host on 127.0.0.1
		var pc_lib := base.path_join("pc/InkWell")
		InkStore.new(pc_lib).load_all()
		var host := SyncHost.new()
		host.discovery_port = InkSync.discovery_port_override
		root.add_child(host)
		host.setup(pc_lib, SyncAdapterInkWell.new(), SyncPairing.new(base.path_join("pc_user/p.json"), base.path_join("pc_user/d.json"), "PC"))
		host.start(0, "127.0.0.1")
		await start_app()
		await shot("shelf_unpaired")
		app.sync.pair_dialog()
		await create_timer(2.0).timeout
		await shot("pair_list")
		app.sync.code_dialog({"ip": "192.168.1.20", "port": 47811, "name": "PC"})
		await shot("code")
		(app.find_child("SyncCodeEdit", true, false) as LineEdit).text = "000000"
		(app.find_child("SyncCodeError", true, false) as Label).text = "That code isn't right. Check the code on the PC. 4 tries left."
		await shot("code_wrong")
		pair_file("host", "PC")
		app.sync.first_sync_dialog(SyncPlan.MODE_TAKE_REMOTE)
		await shot("first_sync")
		var parts := app.sync.progress_overlay()
		(parts[0] as Label).text = "Copying 4 of 12..."
		(parts[1] as ProgressBar).max_value = 12
		(parts[1] as ProgressBar).value = 3
		await shot("progress")
		app.close_overlay()
		await start_app()
		app.flash("SYNCED: 3 up, 5 down")
		await shot("shelf_synced")
		var changed: Array = []
		for b in app.store.books:
			for e in b.pages:
				if not InkStore.conflict_of(str(e.file)).is_empty():
					changed.append(str(b.folder).get_file() + "/" + str(e.file))
		app.sync.result_dialog({"ok": true, "message": "SYNCED: 3 up, 5 down", "notice": SyncAdapterInkWell.new().conflict_notice(changed.size()), "changed": changed})
		await shot("result_conflicts")
		app.sync.result_dialog({"ok": false, "error": "unreachable", "message": app.sync.client.message_for("unreachable")})
		await shot("result_error")
		app.close_overlay()
		app.settings_dialog()
		await scroll_to("SyncSection")
		await shot("settings")
		app.close_overlay()
		open_copy("Songs")
		await shot("conflict_page")
		var jr := book_named("Journal")
		app.journal_month = Time.get_date_string_from_system().left(7)
		app.open_book(str(jr.id))
		await shot("journal_conflict")
		host.stop()
	if app.sync.host != null:
		app.sync.host.stop()
	quit()
