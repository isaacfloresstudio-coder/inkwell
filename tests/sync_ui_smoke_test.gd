extends SceneTree

## Wi-Fi sync through the UI, with real taps (press/release pushed at a control's centre, checked
## to land on it): a PC InkWell (its SyncHost on 127.0.0.1) and a phone InkWell
## (AppPhone.simulate) in one process, each in its own SubViewport (1280x800 and 400x860), two
## temp libraries and their own pair files (InkSync.user_dir_override), under this run's APPDATA.
##   - PC: SETTINGS > SYNC WITH PHONE > PAIR A PHONE starts the host and shows the code; closing
##     Settings stops it again (nothing paired yet)
##   - phone: SYNC (44 px, never in MORE) -> the PC is found on the Wi-Fi -> a wrong code is
##     refused -> the right code pairs -> the first-sync choice (USE THE PC'S LIBRARY suggested for
##     a new phone) -> synced
##   - a lyric the PC has open with unsaved edits while the phone edits another line: the PC saves
##     first, the song merges line by line, the PC's open page reloads with both
##   - the same line changed on both: the phone's conflict notice, OPEN the copy, its banner,
##     DELETE THIS ONE, and the copy leaves the PC at the next sync
##   - a journal day written on both devices: one day in the calendar, the other entry labelled
##     "PC'S VERSION" on both; KEEP THIS ONE on the phone puts that text in the day
##   - 3.5: a new version landing on a page with unsaved edits becomes a conflict copy
##   - footers ("phone synced ...", "last synced ..."), FORGET on the PC, and the phone's plain
##     words + TRY AGAIN when the PC is gone

const TIME_LIMIT_S := 110.0
const SONG := "[Verse 1]\nStreetlights hum like they know my name\nI drive the long way home again\n\n[Chorus]\nNight drive, night drive\nHold the wheel and stay alive\n"

var pc: InkApp
var phone: InkApp
var failed := false
var checks := 0
var elapsed := 0.0
var base := ""


func check(cond: bool, what: String) -> bool:
	checks += 1
	if not cond:
		failed = true
		push_error("FAIL: " + what)
		print("FAIL: ", what)
	return cond


func _initialize() -> void:
	run.call_deferred()


func _process(delta: float) -> bool:
	elapsed += delta
	if elapsed > TIME_LIMIT_S:
		print("FAIL: sync UI test timed out")
		quit(1)
	return false


func frames(n: int = 3) -> void:
	for i in n:
		await process_frame


func until(cond: Callable, seconds: float = 10.0) -> bool:
	var t0 := Time.get_ticks_msec()
	while not cond.call():
		if Time.get_ticks_msec() - t0 > int(seconds * 1000.0):
			return false
		await process_frame
	return true


## The live node (the previous screen's nodes linger until the frame ends).
func node(app: InkApp, n: String) -> Node:
	for c in app.find_children(n, "", true, false):
		if not c.is_queued_for_deletion() and not _dying(c):
			return c
	return null


func _dying(c: Node) -> bool:
	var p := c.get_parent()
	while p != null:
		if p.is_queued_for_deletion():
			return true
		p = p.get_parent()
	return false


## A real tap: scrolled into view, the pointer moved there (the control under it must be the
## target), then press + release.
func tap(app: InkApp, n: String) -> bool:
	var b: Control = node(app, n)
	if not check(b != null and b.is_visible_in_tree(), "visible %s" % n):
		return false
	var p := b.get_parent()
	while p != null:
		if p is ScrollContainer:
			(p as ScrollContainer).ensure_control_visible(b)
		p = p.get_parent()
	await frames(3)
	var vp := app.get_viewport()
	var at := b.get_global_rect().get_center()
	var m := InputEventMouseMotion.new()
	m.position = at
	m.global_position = at
	vp.push_input(m, true)
	await process_frame
	var hit := vp.gui_get_hovered_control()
	if not check(hit != null and (hit == b or b.is_ancestor_of(hit)), "the tap on %s lands on it (got %s)" % [n, hit]):
		return false
	for pressed in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_LEFT
		e.pressed = pressed
		e.position = at
		e.global_position = at
		vp.push_input(e, true)
		await process_frame
	await frames(3)
	return true


func type_into(app: InkApp, n: String, text: String) -> void:
	if not await tap(app, n):
		return
	var le: LineEdit = node(app, n)
	le.clear()
	for ch in text:
		for pressed in [true, false]:
			var k := InputEventKey.new()
			k.pressed = pressed
			k.unicode = ch.unicode_at(0)
			k.keycode = ch.unicode_at(0) as Key
			app.get_viewport().push_input(k, true)
		await process_frame
	await frames(2)


func flash_text(app: InkApp) -> String:
	var f := app.get_node_or_null("Flash")
	return str(f.text) if f != null else ""


## AppPhone.is_phone() is one switch for the whole process: it is on while the phone is driven
## and off while the PC is (each screen is rebuilt in its own layout first).
func as_pc() -> void:
	AppPhone.simulate = false
	if pc.overlay == null:
		pc.rebuild()
	await frames(4)


func as_phone() -> void:
	AppPhone.simulate = true
	if phone.overlay == null:
		phone.rebuild()
	await frames(4)


func make_app(dir: String, user_dir: String, size: Vector2i, is_phone: bool) -> InkApp:
	AppPhone.simulate = is_phone
	InkSync.user_dir_override = user_dir
	InkApp.root_override = dir
	var vp := SubViewport.new()
	vp.size = size
	vp.gui_embed_subwindows = true
	root.add_child(vp)
	var app: InkApp = load("res://scenes/app.tscn").instantiate()
	vp.add_child(app)
	await frames(8)
	app.close_overlay()
	app.show_shelf()
	await frames(4)
	return app


func book_named(app: InkApp, title: String) -> Dictionary:
	for b in app.store.books:
		if str(b.title) == title:
			return b
	return {}


func copies_in(app: InkApp, title: String) -> Array:
	return book_named(app, title).get("pages", []).filter(func(e): return not InkStore.conflict_of(str(e.file)).is_empty())


func run() -> void:
	base = OS.get_user_data_dir().path_join("sync_ui_%d" % Time.get_ticks_usec())
	var pc_root := base.path_join("pc/InkWell")
	var phone_root := base.path_join("phone/InkWell")
	InkSync.bind_override = "127.0.0.1"
	InkSync.port_override = 0
	InkSync.discovery_port_override = 49000 + randi() % 800
	InkSync.discovery_targets = ["127.0.0.1"]
	InkApp.inbox_override = base.path_join("inbox")
	# the PC's library: a song, a journal day, Scratch lines
	var s := InkStore.new(pc_root)
	s.load_all()
	var songs := s.create_book("Songs", "lyrics")
	var nd := s.create_page(songs, "Night Drive")
	nd.body = SONG
	s.save_page(songs, nd)
	var jr := s.create_book("Journal", "journal")
	var d18 := s.open_journal_day(jr, "2026-12-18")
	d18.body = "Wrote the chorus on the bus.\n"
	s.save_page(jr, d18)
	var sc := s.find_book(InkStore.SCRAPS_ID)
	var scp := s.load_page(sc, str(sc.pages[0].id))
	scp.body = "a hook: glass houses\n"
	s.save_page(sc, scp)
	s.state = {"last_book": "", "last_page": "", "recent": []}
	s.save_state()

	pc = await make_app(pc_root, base.path_join("pc_user"), Vector2i(1280, 800), false)
	check(pc.sync.role == "host" and not pc.sync.host.is_running(), "PC: nothing paired, no host listening")
	check(node(pc, "SyncStatus") == null, "PC shelf footer: nothing about sync before pairing")
	check(node(pc, "ShelfSync") == null, "no SYNC button on the PC shelf (the PC pairs in Settings)")

	# ---- PC: SETTINGS > PAIR A PHONE starts the host; closing Settings stops it again
	if not await tap(pc, "ShelfSettings"): return finish()
	if not await tap(pc, "SyncPairPhone"): return finish()
	check(pc.sync.host.is_running() and pc.sync.host.port > 0, "PAIR A PHONE starts the host")
	var code_l: Label = node(pc, "SyncCode")
	check(code_l != null and str(code_l.get_meta("code", "")).length() == 6, "the 6-digit code shows")
	check(node(pc, "SyncFirewallNote") != null and str(node(pc, "SyncFirewallNote").text).contains("private networks"), "the Windows firewall note")
	if not await tap(pc, "SettingsDone"): return finish()
	check(not pc.sync.host.is_running() and not pc.sync.pairing_open, "closing Settings ends pairing and the host stops")
	if not await tap(pc, "ShelfSettings"): return finish()
	if not await tap(pc, "SyncPairPhone"): return finish()
	var code := str((node(pc, "SyncCode") as Label).get_meta("code"))

	# ---- the phone: brand new library, SYNC -> pairing screen -> the PC is found
	phone = await make_app(phone_root, base.path_join("phone_user"), Vector2i(400, 860), true)
	check(phone.sync.role == "client", "phone: sync client")
	check(node(phone, "SyncStatus") == null, "phone shelf footer: nothing before pairing")
	var sync_btn: Button = node(phone, "ShelfSync")
	check(sync_btn != null and sync_btn.is_visible_in_tree() and sync_btn.size.y >= 44.0, "phone SYNC is a visible 44 px target (not folded into MORE)")
	check(sync_btn != null and sync_btn.get_global_rect().end.x <= 400.0, "SYNC fits the 400 px top bar")
	if not await tap(phone, "ShelfSync"): return finish()
	check(node(phone, "SyncPair") != null, "first SYNC opens the pairing screen")
	check(await until(func(): return node(phone, "SyncHost0") != null, 6.0), "the PC is listed")
	check(node(phone, "SyncAddress") != null, "with a typed-address fallback")
	check(str((node(phone, "SyncHost0") as Button).text).begins_with("PC"), "listed by name")
	if not await tap(phone, "SyncHost0"): return finish()
	check(node(phone, "SyncCodeDialog") != null, "tapping the PC asks for the code")
	var wrong := "000000" if code != "000000" else "111111"
	await type_into(phone, "SyncCodeEdit", wrong)
	if not await tap(phone, "SyncCodeGo"): return finish()
	check(await until(func(): return node(phone, "SyncCodeError") != null and not str(node(phone, "SyncCodeError").text).is_empty(), 15.0), "a wrong code answers")
	var err := str(node(phone, "SyncCodeError").text)
	check(err.contains("isn't right") and err.contains("4 tries left"), "wrong code in plain words: %s" % err)
	await type_into(phone, "SyncCodeEdit", code)
	if not await tap(phone, "SyncCodeGo"): return finish()
	check(await until(func(): return node(phone, "SyncFirst") != null, 20.0), "paired -> the first-sync choice")
	check(phone.sync.peers().size() == 1 and pc.sync.peers().size() == 1, "both sides keep the pair")
	check(pc.sync.host.is_running() and pc.sync.keep_on(), "PC: keep sync on (default after the first pairing)")
	await frames(4)
	var take: Button = node(phone, "SyncModeTakeRemote")
	check(take != null and node(phone, "SyncModeGiveLocal") != null and node(phone, "SyncModeCombine") != null, "three choices")
	var heads: Array = take.find_children("*", "Label", true, false).map(func(l): return str(l.text)) if take != null else []
	check(heads.any(func(t): return t.contains("SUGGESTED")), "a new phone: USE THE PC'S LIBRARY is suggested: %s" % [heads])
	for nm in ["SyncModeTakeRemote", "SyncModeGiveLocal", "SyncModeCombine", "SyncFirstGo"]:
		check((node(phone, nm) as Control).size.y >= 44.0, "%s is a 44 px target (%s)" % [nm, (node(phone, nm) as Control).size])
	if not await tap(phone, "SyncFirstGo"): return finish()
	check(await until(func(): return not phone.sync.busy and flash_text(phone).begins_with("SYNCED:"), 20.0), "first sync done: %s" % flash_text(phone))
	await frames(3)
	var psongs := book_named(phone, "Songs")
	check(not psongs.is_empty() and str(phone.store.load_page(psongs, str(nd.id)).get("body", "")) == SONG, "the PC's song is on the phone")
	check(DirAccess.dir_exists_absolute(phone_root.path_join(".backups")), "the phone's starter library was backed up first")
	check(node(phone, "SyncStatus") != null and str(node(phone, "SyncStatus").text) == "last synced just now", "phone footer: last synced just now")
	check(pc.sync.peers()[0].has("last_sync"), "PC knows when the phone synced")

	# ---- the PC has the song open with unsaved edits; the phone edits another line
	await as_pc()
	if pc.overlay != null:
		if not await tap(pc, "SettingsDone"): return finish()
	pc.open_page(str(book_named(pc, "Songs").id), str(nd.id))
	await frames(4)
	var last_line := pc.editor.get_line_count() - 1
	pc.editor.set_caret_line(last_line)
	pc.editor.set_caret_column(pc.editor.get_line(last_line).length())
	pc.editor.insert_text_at_caret("\n[Verse 2]\nWindows down, the city's mine")
	await frames(2)
	pc.save_timer.stop()   # (still unsaved when the phone syncs: request_started must save it)
	check(pc.dirty, "PC: unsaved edit on the open song")
	await as_phone()
	phone.open_page(str(book_named(phone, "Songs").id), str(nd.id))
	await frames(4)
	phone.editor.set_caret_line(2)
	phone.editor.select(2, 0, 2, phone.editor.get_line(2).length())
	phone.editor.insert_text_at_caret("I take the long way home again")
	await frames(2)
	phone.save_now()
	phone.back()
	phone.back()
	await frames(4)
	check(phone.screen == "shelf", "phone back on the shelf")
	if not await tap(phone, "ShelfSync"): return finish()
	check(await until(func(): return not phone.sync.busy and phone.overlay == null and flash_text(phone).begins_with("SYNCED:"), 20.0), "second sync: %s" % flash_text(phone))
	await frames(4)
	check(not pc.dirty, "PC saved its edit before answering")
	var pc_text := pc.editor.text if pc.editor != null else ""
	check(pc.screen == "page" and pc_text.contains("I take the long way") and pc_text.contains("Windows down"), "the PC's open song reloaded with both edits: %s" % JSON.stringify(pc_text))
	var ph := str(phone.store.load_page(book_named(phone, "Songs"), str(nd.id)).body)
	check(ph.contains("Windows down") and ph.count("Night drive, night drive") == 1, "the phone got the PC's verse, nothing twice")
	await as_pc()
	pc.show_shelf()
	await frames(3)
	check(node(pc, "SyncStatus") != null and str(node(pc, "SyncStatus").text) == "phone synced just now", "PC shelf footer: phone synced just now")

	# ---- the same line changed on both: conflict notice, OPEN the copy, DELETE THIS ONE
	pc.open_page(str(book_named(pc, "Songs").id), str(nd.id))
	await frames(3)
	pc.editor.text = pc.editor.text.replace("stay alive", "come alive")
	await frames(2)
	pc.dirty = true
	pc.save_now()
	await as_phone()
	var pss := book_named(phone, "Songs")
	var pp := phone.store.load_page(pss, str(nd.id))
	pp.body = str(pp.body).replace("stay alive", "feel alive")
	phone.store.save_page(pss, pp)
	if not await tap(phone, "ShelfSync"): return finish()
	check(await until(func(): return not phone.sync.busy and node(phone, "SyncResult") != null, 20.0), "a conflict shows the result")
	var notice := str(node(phone, "SyncNotice").text) if node(phone, "SyncNotice") != null else ""
	check(notice == "1 page changed on both. Both versions are kept: compare and delete the one you don't want.", "conflict notice: %s" % notice)
	check(flash_text(pc).begins_with("1 page changed on both"), "the PC says so too: %s" % flash_text(pc))
	check(str(pc.editor.text).contains("feel alive") and not pc.dirty, "PC's open page reloaded (the original keeps the phone's text)")
	check(copies_in(pc, "Songs").size() == 1, "the copy is a page of the PC's Songs")
	var open_b: Button = node(phone, "SyncConflict0")
	check(open_b != null and open_b.text.contains("NIGHT DRIVE") and open_b.text.contains("PC'S VERSION"), "OPEN names the page and whose version: %s" % (open_b.text if open_b != null else ""))
	if not await tap(phone, "SyncConflict0"): return finish()
	check(phone.screen == "page" and node(phone, "ConflictBar") != null, "OPEN shows the copy with its banner")
	check(str(phone.editor.text).contains("come alive"), "the copy holds the PC's text")
	for nm in ["ConflictKeep", "ConflictDelete"]:
		check(node(phone, nm) != null and (node(phone, nm) as Control).size.y >= 44.0, "%s is a 44 px target" % nm)
	if not await tap(phone, "ConflictDelete"): return finish()
	check(phone.screen == "page" and str(phone.page.id) == str(nd.id) and node(phone, "ConflictBar") == null, "DELETE THIS ONE: back on the original")
	check(copies_in(phone, "Songs").is_empty(), "the phone's copy is gone")
	phone.show_shelf()
	await frames(3)
	if not await tap(phone, "ShelfSync"): return finish()
	check(await until(func(): return not phone.sync.busy and flash_text(phone).begins_with("SYNCED:"), 20.0), "sync after resolving: %s" % flash_text(phone))
	await frames(4)
	check(copies_in(pc, "Songs").is_empty(), "the copy left the PC too")

	# ---- a journal day written on both devices: one day, the other entry labelled
	await as_pc()
	var pj := book_named(pc, "Journal")
	var c20 := pc.store.open_journal_day(pj, "2026-12-20")
	c20.body = "PC: mixed the demo.\n"
	pc.store.save_page(pj, c20)
	await as_phone()
	var phj := book_named(phone, "Journal")
	var p20 := phone.store.open_journal_day(phj, "2026-12-20")
	p20.body = "Phone: wrote on the train.\n"
	phone.store.save_page(phj, p20)
	if not await tap(phone, "ShelfSync"): return finish()
	check(await until(func(): return not phone.sync.busy and node(phone, "SyncResult") != null, 20.0), "a journal day on both: the result dialog")
	var jopen: Button = node(phone, "SyncConflict0")
	check(jopen != null and jopen.text.contains("DEC 20") and jopen.text.contains("PC'S VERSION"), "OPEN the PC's entry for Dec 20: %s" % (jopen.text if jopen != null else ""))
	if node(phone, "SyncResultOk") != null:
		await tap(phone, "SyncResultOk")
	for app in [phone, pc]:
		if app == pc:
			await as_pc()
		var jb := book_named(app, "Journal")
		var days: Dictionary = app.store.journal_days(jb)
		check(days.has("2026-12-20") and jb.pages.filter(func(e): return str(e.file) == "2026-12-20.md").size() == 1, "%s: one Dec 20 in the calendar" % app.sync.role)
		app.journal_month = "2026-12"
		app.open_book(str(jb.id))
		await frames(4)
		var row: Label = node(app, "ConflictRow")
		check(row != null and str(row.text).contains("PC'S VERSION") and str(row.text).contains("December 20"), "%s: the journal lists the other entry as the PC's version: %s" % [app.sync.role, row.text if row != null else "none"])
	# the phone keeps the PC's entry: KEEP THIS ONE puts its text in the day
	await as_phone()
	var copy_e: Dictionary = copies_in(phone, "Journal")[0] if copies_in(phone, "Journal").size() == 1 else {}
	check(not copy_e.is_empty(), "the phone has the copy")
	if copy_e.is_empty(): return finish()
	phone.open_page(str(book_named(phone, "Journal").id), str(copy_e.id))
	await frames(4)
	check(node(phone, "ConflictBar") != null, "the copy opens with its banner")
	if not await tap(phone, "ConflictKeep"): return finish()
	check(phone.screen == "page" and str(phone.page.id) == str(p20.id) and str(phone.editor.text).contains("PC: mixed the demo"), "KEEP THIS ONE: the day now holds the PC's text")
	check(copies_in(phone, "Journal").is_empty(), "and the copy is gone")
	var hist := phone.store.history(book_named(phone, "Journal"), str(p20.id))
	check(hist.any(func(h): return InkStore.read_text(h.path).contains("Phone: wrote on the train")), "the replaced text is in the day's history")
	phone.show_shelf()
	await frames(3)
	if not await tap(phone, "ShelfSync"): return finish()
	check(await until(func(): return not phone.sync.busy and flash_text(phone).begins_with("SYNCED:"), 20.0), "sync after keeping: %s" % flash_text(phone))
	await frames(4)
	check(copies_in(pc, "Journal").is_empty() and str(pc.store.load_page(book_named(pc, "Journal"), str(p20.id)).body).contains("PC: mixed the demo"), "the PC has the kept entry, no copy")

	# ---- 3.5: a new version lands on a page with unsaved edits -> the incoming one is a copy
	await as_pc()
	var scr := pc.store.find_book(InkStore.SCRAPS_ID)
	pc.open_page(InkStore.SCRAPS_ID, str(scr.pages[0].id))
	await frames(3)
	pc.editor.select_all()
	pc.editor.insert_text_at_caret("My unsaved PC words\n")
	await frames(2)
	pc.save_timer.stop()
	check(pc.dirty, "PC: unsaved Scratch edits")
	var rel := pc.open_page_rel()
	var incoming := InkStore.read_text(pc_root.path_join(rel)).replace("a hook: glass houses", "Arrived from the phone")
	InkStore.write_atomic(pc_root.path_join(rel), incoming)
	pc.sync._on_files_changed([rel])
	await frames(2)
	check(not pc.dirty and InkStore.read_text(pc_root.path_join(rel)).contains("My unsaved PC words"), "3.5: the unsaved edits stay on the page")
	var copies: Array = Array(DirAccess.get_files_at(pc_root.path_join("Scratch"))).filter(func(f): return not InkStore.conflict_of(f).is_empty())
	check(copies.any(func(f): return InkStore.read_text(pc_root.path_join("Scratch").path_join(f)).contains("Arrived from the phone")), "3.5: the incoming version is a conflict copy: %s" % [copies])
	check(await until(func(): return pc.store.find_book(InkStore.SCRAPS_ID).pages.size() >= 2, 5.0), "3.5: the copy is listed after the reload")
	check(str(pc.editor.text).contains("My unsaved PC words"), "3.5: the open page still shows the edits")
	check(str(pc.store.find_book(InkStore.SCRAPS_ID).pages[0].file) == "Scratch.md", "Scratch's own page stays first (Ctrl+J still opens it)")

	# ---- FORGET on the PC: the host stops; the phone then says it can't find the PC
	pc.show_shelf()
	await frames(3)
	if not await tap(pc, "ShelfSettings"): return finish()
	check(node(pc, "SyncPeer0") != null and str(node(pc, "SyncPeer0").text).begins_with("Phone"), "PC lists the paired phone")
	check(node(pc, "SyncKeepOn") != null, "with the keep-sync-on toggle")
	if not await tap(pc, "SyncForget0"): return finish()
	check(pc.sync.peers().is_empty() and not pc.sync.host.is_running(), "FORGET: no phones, host stopped")
	check(node(pc, "SyncPeer0") == null, "the list updates")
	if not await tap(pc, "SettingsDone"): return finish()
	await frames(3)
	check(node(pc, "SyncStatus") == null, "PC footer: nothing once nothing is paired")
	await as_phone()
	phone.show_shelf()
	await frames(3)
	if not await tap(phone, "ShelfSync"): return finish()
	check(await until(func(): return not phone.sync.busy and node(phone, "SyncResult") != null, 25.0), "a failed sync shows a result")
	var why := str(node(phone, "SyncError").text) if node(phone, "SyncError") != null else ""
	check(why == "Can't find your PC. Is InkWell open on it and on the same Wi-Fi?", "plain words: %s" % why)
	check(node(phone, "SyncRetry") != null, "TRY AGAIN offered")
	finish()


func finish(why: String = "") -> void:
	if not why.is_empty():
		check(false, why)
	for a in [pc, phone]:
		if a != null and a.sync != null and a.sync.host != null:
			a.sync.host.stop()
	print("sync ui: %d checks, %s" % [checks, "FAILED" if failed else "all passed"])
	if failed:
		print("libraries kept for a look: ", base)
	quit(1 if failed else 0)
