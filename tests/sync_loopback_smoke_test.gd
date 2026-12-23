extends SceneTree

## Sync over real sockets: SyncHost (the PC) and SyncClient (the phone) in one process on
## 127.0.0.1, two temp InkWell libraries under %LOCALAPPDATA%\Temp, pair files in the temp dir.
## Covers discovery, pairing (wrong code, right code), the first sync (USE THE PC'S LIBRARY),
## edits both ways, delete propagation, a lyric edited on both sides merging line by line, a
## journal day started on both devices (no duplicate day), an overlapping edit -> conflict copy,
## an interrupted sync that resumes, bad auth / replay / clock / path rejections, COMBINE BOTH
## (journals matched, the same day kept once + a labelled copy), USE THIS PHONE'S LIBRARY, and a
## byte-for-byte comparison of both libraries after every sync.

const TIME_LIMIT_S := 100.0
const SONG := "[Verse 1]\nStreetlights hum like they know my name\nI drive the long way home again\n\n[Chorus]\nNight drive, night drive\nHold the wheel and stay alive\n"

var failed := false
var checks := 0
var elapsed := 0.0
var tmp := ""
var pc_root := ""
var phone_root := ""
var host: SyncHost
var client: SyncClient
var pc_pairing: SyncPairing
var phone_pairing: SyncPairing
var ad := SyncAdapterInkWell.new()
var synced_events: Array = []


func check(cond: bool, what: String) -> void:
	checks += 1
	if not cond:
		failed = true
		push_error("FAIL: " + what)
		print("FAIL: ", what)


func _initialize() -> void:
	tmp = OS.get_environment("LOCALAPPDATA").replace("\\", "/").path_join("Temp/inkwell-sync-tests/loop-%d" % Time.get_ticks_usec())
	pc_root = tmp.path_join("pc/InkWell")
	phone_root = tmp.path_join("phone/InkWell")
	DirAccess.make_dir_recursive_absolute(pc_root)
	DirAccess.make_dir_recursive_absolute(phone_root)
	_run()


func _process(delta: float) -> bool:
	elapsed += delta
	if elapsed > TIME_LIMIT_S:
		print("FAIL: loopback test timed out")
		quit(1)
	return false


func _finish() -> void:
	if host != null:
		host.stop()
	if not failed:
		_rm_rf(tmp)
	else:
		print("libraries kept for a look: ", tmp)
	print("sync loopback: %d checks, %s" % [checks, "FAILED" if failed else "all passed"])
	quit(1 if failed else 0)


func _store(root_dir: String) -> InkStore:
	var s := InkStore.new(root_dir)
	s.load_all()
	return s


func _book(s: InkStore, title: String) -> Dictionary:
	for b in s.books:
		if str(b.title) == title:
			return b
	return {}


func _run() -> void:
	await process_frame
	# ---- two libraries: the PC's with a song, a journal and Scratch lines; the phone's brand new
	var pc := _store(pc_root)
	var songs := pc.create_book("Songs", "lyrics")
	var nd := pc.create_page(songs, "Night Drive")
	nd.body = SONG
	pc.save_page(songs, nd)
	var jr := pc.create_book("Journal", "journal")
	var d18 := pc.open_journal_day(jr, "2026-12-18")
	d18.body = "Wrote the chorus on the bus.\n"
	pc.save_page(jr, d18)
	var scratch := pc.find_book(InkStore.SCRAPS_ID)
	var sp := pc.load_page(scratch, str(scratch.pages[0].id))
	sp.body = "a hook: glass houses\n"
	pc.save_page(scratch, sp)
	pc.state["settings"] = {"spellcheck": false, "size": 24}
	pc.save_state()
	var phone := _store(phone_root)
	phone.state["settings"] = {"size": 18}
	phone.save_state()

	pc_pairing = SyncPairing.new(tmp.path_join("pc_user/sync_pairs.json"), tmp.path_join("pc_user/sync_device.json"), "PC")
	phone_pairing = SyncPairing.new(tmp.path_join("phone_user/sync_pairs.json"), tmp.path_join("phone_user/sync_device.json"), "Phone")
	var disc_port := 48000 + randi() % 900
	host = SyncHost.new()
	host.discovery_port = disc_port
	root.add_child(host)
	host.setup(pc_root, ad, pc_pairing)
	check(host.start(0, "127.0.0.1") == OK and host.port > 0, "host listens on 127.0.0.1")
	host.synced.connect(func(_peer, info): synced_events.append(info))
	client = SyncClient.new()
	client.discovery_port = disc_port
	client.timeout_ms = 5000
	root.add_child(client)
	client.setup(phone_root, ad, phone_pairing)

	# ---- discovery + pairing
	var hosts: Array = await client.discover(0.5, ["127.0.0.1"])
	check(hosts.size() == 1 and hosts[0].port == host.port and hosts[0].name == "PC", "discovery finds the PC: %s" % [hosts])
	var closed: Dictionary = await client.pair("127.0.0.1", host.port, "123456")
	check(not closed.ok and closed.error == "pairing_closed", "no pairing unless the PC shows a code")
	var code := host.open_pairing()
	var wrong := "000000" if code != "000000" else "111111"
	var bad: Dictionary = await client.pair("127.0.0.1", host.port, wrong)
	check(not bad.ok and bad.error == "wrong_code" and bad.attempts_left == 4, "wrong code rejected (4 tries left): %s" % [bad])
	var paired: Dictionary = await client.pair("127.0.0.1", host.port, code)
	check(paired.ok and paired.peer_id == pc_pairing.device().device_id, "paired: %s" % [paired])
	var phone_id := str(phone_pairing.device().device_id)
	check(pc_pairing.get_pair(phone_id).secret == phone_pairing.get_pair(paired.peer_id).secret, "both sides hold the same pair secret")
	var peer: String = paired.peer_id

	# ---- first sync: the phone is new, so the default is the PC's library
	var r: Dictionary = await client.sync("127.0.0.1", host.port, peer)
	check(not r.ok and r.error == "first_sync" and r.default_mode == SyncPlan.MODE_TAKE_REMOTE, "first sync asks; default = USE THE PC'S LIBRARY: %s" % [r])
	r = await client.sync_paired("", SyncPlan.MODE_TAKE_REMOTE, ["127.0.0.1"])
	check(r.ok and r.down > 0 and r.message.begins_with("SYNCED:"), "first sync (take remote): %s" % [r])
	_same_libraries("after first sync")
	check(_has_dir_prefix(phone_root.path_join(".backups"), "before-first-sync"), "the phone's library was backed up before it was replaced")
	var ps = JSON.parse_string(InkStore.read_text(phone_root.path_join(".inkwell/state.json")))
	check(ps.settings.spellcheck == false and ps.settings.size == 18, "phone got the PC's spellcheck but kept its own text size: %s" % [ps.settings])
	check(synced_events.size() == 1, "host reported the sync")
	phone = _store(phone_root)
	check(phone.load_page(_book(phone, "Songs"), str(nd.id)).body == SONG, "the PC's song opens on the phone")
	pc = _store(pc_root)
	r = await client.sync("127.0.0.1", host.port, peer)
	check(r.ok and r.up == 0 and r.down == 0 and r.deleted == 0, "reloading both apps changes nothing to sync: %s" % [r])

	# ---- edits both ways
	var ps_songs := _book(phone, "Songs")
	var glass := phone.create_page(ps_songs, "Glass Houses")
	glass.body = "[Verse 1]\nWe throw the first stone\n"
	phone.save_page(ps_songs, glass)
	var pcj := _book(pc, "Journal")
	var d19 := pc.open_journal_day(pcj, "2026-12-19")
	d19.body = "Studio day.\n"
	pc.save_page(pcj, d19)
	r = await client.sync("127.0.0.1", host.port, peer)
	check(r.ok and r.up >= 2 and r.down >= 2 and r.conflicts == 0, "edits both ways: %s" % [r])
	_same_libraries("after edits both ways")
	pc = _store(pc_root)
	phone = _store(phone_root)
	check(pc.load_page(_book(pc, "Songs"), str(glass.id)).body == glass.body, "the phone's new song is on the PC")
	check(phone.load_page(_book(phone, "Journal"), str(d19.id)).body == "Studio day.\n", "the PC's journal day is on the phone")

	# ---- a delete on the phone travels to the PC (into .backups/sync-deleted)
	check(phone.trash_page(_book(phone, "Songs"), str(glass.id)), "phone trashes a page")
	r = await client.sync("127.0.0.1", host.port, peer)
	check(r.ok and r.deleted == 1, "delete sync: %s" % [r])
	check(not FileAccess.file_exists(pc_root.path_join("Songs/Glass Houses.md"))
		and FileAccess.file_exists(pc_root.path_join(".backups/sync-deleted %s/Songs/Glass Houses.md" % Time.get_date_string_from_system())), "deleted on the PC too, kept in .backups/sync-deleted")
	_same_libraries("after delete")

	# ---- the same lyric edited on both sides, different lines: merged line by line
	phone = _store(phone_root)
	var pnd := phone.load_page(_book(phone, "Songs"), str(nd.id))
	pnd.body = str(pnd.body).replace("I drive the long way home again", "I take the long way home again")
	phone.save_page(_book(phone, "Songs"), pnd)
	pc = _store(pc_root)
	var cnd := pc.load_page(_book(pc, "Songs"), str(nd.id))
	cnd.body = str(cnd.body) + "\n[Verse 2]\nWindows down, the city's mine\n"
	pc.save_page(_book(pc, "Songs"), cnd)
	r = await client.sync("127.0.0.1", host.port, peer)
	check(r.ok and r.merged >= 1 and r.conflicts == 0, "a lyric edited on both merges cleanly: %s" % [r])
	_same_libraries("after the lyric merge")
	pc = _store(pc_root)
	var merged := str(pc.load_page(_book(pc, "Songs"), str(nd.id)).body)
	check(merged.contains("I take the long way") and merged.contains("[Verse 2]") and merged.count("Night drive, night drive") == 1, "merged lyric: both edits, nothing twice: %s" % JSON.stringify(merged))

	# ---- the same journal day started on both devices since the last sync
	phone = _store(phone_root)
	var p20 := phone.open_journal_day(_book(phone, "Journal"), "2026-12-20")
	p20.body = "Phone: wrote on the train.\n"
	phone.save_page(_book(phone, "Journal"), p20)
	var p21 := phone.open_journal_day(_book(phone, "Journal"), "2026-12-21")   # opened, nothing written yet
	pc = _store(pc_root)
	var c20 := pc.open_journal_day(_book(pc, "Journal"), "2026-12-20")
	c20.body = "PC: mixed the demo.\n"
	pc.save_page(_book(pc, "Journal"), c20)
	var c21 := pc.open_journal_day(_book(pc, "Journal"), "2026-12-21")
	c21.body = "PC: a quiet day.\n"
	pc.save_page(_book(pc, "Journal"), c21)
	r = await client.sync("127.0.0.1", host.port, peer)
	check(r.ok and r.conflicts == 1 and r.conflict_paths == ["Journal/2026-12-20.md"], "a day written on both = one labelled copy; a day empty on the phone just merges: %s" % [r])
	_same_libraries("after the journal days")
	for s in [_store(pc_root), _store(phone_root)]:
		var j: Dictionary = _book(s, "Journal")
		var days: Dictionary = s.journal_days(j)
		check(days.keys().filter(func(d): return d == "2026-12-20").size() == 1 and days.has("2026-12-21"), "the calendar: one Dec 20, one Dec 21")
		var on20: Array = j.pages.filter(func(e): return str(e.file).begins_with("2026-12-20"))
		var copies: Array = on20.filter(func(e): return InkStore.conflict_of(str(e.file)).get("peer", "") == "PC")
		check(on20.size() == 2 and copies.size() == 1, "Dec 20: the entry + the PC's version, labelled: %s" % [on20])
		var bodies: Array = on20.map(func(e): return str(s.load_page(j, str(e.id)).body))
		check(bodies.has("Phone: wrote on the train.\n") and bodies.has("PC: mixed the demo.\n"), "both entries kept, nothing lost")
		check(str(s.load_page(j, str(s.journal_entry(j, "2026-12-21").id)).body) == "PC: a quiet day.\n", "Dec 21: the written entry")
		check(j.pages.filter(func(e): return str(e.file).begins_with("2026-12-21")).size() == 1, "Dec 21 isn't listed twice")
	# p21 (empty) was the phone's; make sure the id travelled cleanly
	check(p21.id != "", "(phone's Dec 21)")

	# ---- an overlapping edit: the same line rewritten on both -> conflict copy
	phone = _store(phone_root)
	pnd = phone.load_page(_book(phone, "Songs"), str(nd.id))
	pnd.body = str(pnd.body).replace("Hold the wheel and stay alive", "Hold the wheel and feel alive")
	phone.save_page(_book(phone, "Songs"), pnd)
	pc = _store(pc_root)
	cnd = pc.load_page(_book(pc, "Songs"), str(nd.id))
	cnd.body = str(cnd.body).replace("Hold the wheel and stay alive", "Hold the wheel and come alive")
	pc.save_page(_book(pc, "Songs"), cnd)
	r = await client.sync("127.0.0.1", host.port, peer)
	check(r.ok and r.conflicts == 1 and r.notice.begins_with("1 page changed on both"), "conflict reported: %s" % [r])
	var copy_rel := "Songs/Night Drive (conflict PC %s).md" % Time.get_date_string_from_system()
	check(FileAccess.file_exists(phone_root.path_join(copy_rel)) and FileAccess.file_exists(pc_root.path_join(copy_rel)), "conflict copy on both sides")
	_same_libraries("after the conflict")
	for s in [_store(pc_root), _store(phone_root)]:
		var sb: Dictionary = _book(s, "Songs")
		var bodies: Array = sb.pages.map(func(e): return str(s.load_page(sb, str(e.id)).body))
		check(bodies.any(func(t): return t.contains("feel alive")) and bodies.any(func(t): return t.contains("come alive")), "both versions are pages of Songs")
		check(str(sb.pages[1].file).begins_with("Night Drive (conflict PC"), "the copy sits right after the song: %s" % [sb.pages])

	# ---- an interrupted sync leaves the old base, the next one finishes it
	pc = _store(pc_root)
	for i in 3:
		var np := pc.create_page(_book(pc, "Songs"), "New %d" % i)
		np.body = "page %d\n" % i
		pc.save_page(_book(pc, "Songs"), np)
	phone = _store(phone_root)
	var sc := phone.find_book(InkStore.SCRAPS_ID)
	var spp := phone.load_page(sc, str(sc.pages[0].id))
	spp.body += "phone line\n"
	phone.save_page(sc, spp)
	var base_before := InkStore.read_text(phone_root.path_join(".sync/base-%s.json" % peer))
	var host_base_before := InkStore.read_text(pc_root.path_join(".sync/base-%s.json" % phone_id))
	client.abort_after = 2
	r = await client.sync("127.0.0.1", host.port, peer)
	client.abort_after = -1
	check(not r.ok and r.error == "interrupted" and r.message.contains("sync again"), "sync interrupted: %s" % [r])
	check(InkStore.read_text(phone_root.path_join(".sync/base-%s.json" % peer)) == base_before
		and InkStore.read_text(pc_root.path_join(".sync/base-%s.json" % phone_id)) == host_base_before, "an interrupted sync keeps the old base on both sides")
	check(_count_files(phone_root, ".sync-tmp") == 0 and _count_files(pc_root, ".sync-tmp") == 0, "no .sync-tmp files left behind")
	r = await client.sync("127.0.0.1", host.port, peer)
	check(r.ok and r.conflicts == 0, "the next sync resumes: %s" % [r])
	_same_libraries("after the resumed sync")

	# ---- bad auth
	var forged := SyncPairing.new(tmp.path_join("forged/sync_pairs.json"), tmp.path_join("phone_user/sync_device.json"), "Phone")
	var fp := phone_pairing.get_pair(peer).duplicate()
	fp.secret = SyncPairing.random_hex(32)
	forged.save_pair(peer, fp)
	var bad_client := SyncClient.new()
	root.add_child(bad_client)
	bad_client.setup(phone_root, ad, forged)
	bad_client.timeout_ms = 5000
	r = await bad_client.sync("127.0.0.1", host.port, peer)
	check(not r.ok and r.error == "auth", "a wrong pair secret is rejected: %s" % [r])
	var secret := str(phone_pairing.get_pair(peer).secret)
	var no_auth: Dictionary = await _raw("GET", "/manifest", {})
	check(no_auth.status == 401, "no auth headers -> 401")
	var ts := str(int(Time.get_unix_time_from_system()))
	var good_h := {"X-Sync-Device": phone_id, "X-Sync-Ts": ts, "X-Sync-Auth": SyncPairing.request_auth(secret, "GET", "/manifest", "".sha256_text(), ts)}
	var once: Dictionary = await _raw("GET", "/manifest", good_h)
	var twice: Dictionary = await _raw("GET", "/manifest", good_h)
	check(once.status == 200 and twice.status == 401, "a replayed request is rejected (%d, %d)" % [once.status, twice.status])
	var old_ts := str(int(Time.get_unix_time_from_system()) - 600)
	var stale: Dictionary = await _raw("GET", "/manifest", {"X-Sync-Device": phone_id, "X-Sync-Ts": old_ts,
		"X-Sync-Auth": SyncPairing.request_auth(secret, "GET", "/manifest", "".sha256_text(), old_ts)})
	check(stale.status == 401 and stale.body.contains("clock"), "a timestamp 10 min off is rejected")
	for evil in ["../outside.md", ".sync/base-x.json", "Songs/../../x.md", ".inkwell/activity.json", ".trash/x.md"]:
		var t: String = "/file?p=" + str(evil).uri_encode()
		var ets := str(int(Time.get_unix_time_from_system()))
		var e: Dictionary = await _raw("GET", t, {"X-Sync-Device": phone_id, "X-Sync-Ts": ets, "X-Sync-Auth": SyncPairing.request_auth(secret, "GET", t, "".sha256_text(), ets)})
		check(e.status == 400, "unsafe / per-device path %s refused (%d)" % [evil, e.status])

	# ---- final: one more sync is a no-op and the libraries match byte for byte
	r = await client.sync("127.0.0.1", host.port, peer)
	check(r.ok and r.up == 0 and r.down == 0 and r.deleted == 0, "final sync has nothing to do: %s" % [r])
	_same_libraries("final")
	await _first_sync_modes(peer)
	host.stop()
	r = await client.sync("127.0.0.1", host.port, peer)
	check(not r.ok and r.error == "unreachable" and r.message == "Can't find your PC. Is InkWell open on it and on the same Wi-Fi?", "PC gone -> plain words: %s" % [r.message])
	_finish()


## COMBINE BOTH and USE THIS PHONE'S LIBRARY ON THE PC on fresh library pairs (same devices).
func _first_sync_modes(peer: String) -> void:
	var old_phone := phone_root
	# a PC library that isn't the one the phone synced with -> refused
	pc_root = tmp.path_join("pc2/InkWell")
	var pc := _store(pc_root)
	host.setup(pc_root, ad, pc_pairing)
	var r: Dictionary = await client.sync("127.0.0.1", host.port, peer)
	check(not r.ok and r.error == "different_library", "the PC opened another library -> refused: %s" % [r])
	# COMBINE BOTH: both wrote journal entries; the phone calls its journal "Diary"
	var pj := pc.create_book("Journal", "journal")
	for day in ["2026-12-01", "2026-12-18"]:
		var p := pc.open_journal_day(pj, day)
		p.body = "PC %s\n" % day
		pc.save_page(pj, p)
	var pcs := pc.create_book("Songs", "lyrics")
	var shared := pc.create_page(pcs, "Glass")
	shared.body = "[Verse 1]\nWe throw the first stone\n"
	pc.save_page(pcs, shared)
	phone_root = tmp.path_join("phone2/InkWell")
	var phone := _store(phone_root)
	var diary := phone.create_book("Diary", "journal")
	for day in ["2026-12-10", "2026-12-18"]:
		var p := phone.open_journal_day(diary, day)
		p.body = "Phone %s\n" % day
		phone.save_page(diary, p)
	var phs := phone.create_book("Songs", "lyrics")
	var pglass := phone.create_page(phs, "Glass")
	pglass.body = "[Verse 1]\nWe throw the first stone\nAnd it comes back home\n"
	phone.save_page(phs, pglass)
	client.setup(phone_root, ad, phone_pairing)
	r = await client.sync("127.0.0.1", host.port, peer)
	check(r.error == "first_sync" and r.default_mode == SyncPlan.MODE_COMBINE, "a phone with writing defaults to COMBINE BOTH: %s" % [r])
	r = await client.sync("127.0.0.1", host.port, peer, SyncPlan.MODE_COMBINE)
	check(r.ok and r.conflicts == 1 and r.conflict_paths == ["Journal/2026-12-18.md"], "combine: only the day written on both is kept twice: %s" % [r])
	_same_libraries("after combine")
	check(_has_dir_prefix(phone_root.path_join(".backups"), "before-first-sync") and _has_dir_prefix(pc_root.path_join(".backups"), "before-first-sync"), "combine backs up both libraries")
	for s in [_store(pc_root), _store(phone_root)]:
		var journals: Array = s.books.filter(func(b): return str(b.kind) == "journal")
		var t: Dictionary = journals[0] if journals.size() == 1 else {}
		check(journals.size() == 1 and str(t.folder).get_file() == "Journal" and str(t.id) == str(pj.id), "one journal (the PC's name and id): Diary matched Journal")
		var days: Dictionary = s.journal_days(t)
		check(days.size() == 3 and days.has("2026-12-01") and days.has("2026-12-10") and days.has("2026-12-18"), "every day from both libraries, once: %s" % [days.keys()])
		var bodies: Array = t.pages.map(func(e): return str(s.load_page(t, str(e.id)).body))
		check(bodies.has("Phone 2026-12-18\n") and bodies.has("PC 2026-12-18\n"), "both versions of the shared day are pages")
		check(s.find_book(InkStore.SCRAPS_ID).pages.size() == 1, "the two empty Scratch pages became one")
		var sg: Dictionary = _book(s, "Songs")
		check(sg.pages.size() == 1 and str(s.load_page(sg, str(sg.pages[0].id)).body).contains("And it comes back home"), "a song that one side only extended: merged into one page")
		check(s.books.filter(func(b): return str(b.title) == "Songs").size() == 1, "one Songs book")
	r = await client.sync("127.0.0.1", host.port, peer)
	check(r.ok and r.up == 0 and r.down == 0, "after combine nothing left to sync: %s" % [r])
	# USE THIS PHONE'S LIBRARY ON THE PC
	pc_root = tmp.path_join("pc3/InkWell")
	pc = _store(pc_root)
	var pn := pc.find_book(InkStore.SCRAPS_ID)
	var only_pc := pc.create_page(pn, "Only on the PC")
	only_pc.body = "x\n"
	pc.save_page(pn, only_pc)
	host.setup(pc_root, ad, pc_pairing)
	phone_root = old_phone
	client.setup(phone_root, ad, phone_pairing)
	DirAccess.remove_absolute(phone_root.path_join(".sync/base-%s.json" % peer))   # as if never synced
	r = await client.sync("127.0.0.1", host.port, peer, SyncPlan.MODE_GIVE_LOCAL)
	check(r.ok and r.deleted >= 1 and r.down == 0, "give local: %s" % [r])
	_same_libraries("after give local")
	check(not FileAccess.file_exists(pc_root.path_join("Scratch/Only on the PC.md")) and _has_dir_prefix(pc_root.path_join(".backups"), "before-first-sync"),
		"the PC's own page went (backed up first)")


## Every synced file is the same on both sides (state.json: the same apart from device keys).
func _same_libraries(when: String) -> void:
	var a := SyncManifest.build(pc_root, ad.excludes(), null, false)
	var b := SyncManifest.build(phone_root, ad.excludes(), null, false)
	var diffs: Array = []
	var keys: Array = a.keys()
	for k in b:
		if not keys.has(k):
			keys.append(k)
	for k in keys:
		if not a.has(k) or not b.has(k):
			diffs.append(k + (" (PC only)" if a.has(k) else " (phone only)"))
		elif k == SyncAdapterInkWell.STATE_PATH:
			if ad.view(k, FileAccess.get_file_as_bytes(pc_root.path_join(k))) != ad.view(k, FileAccess.get_file_as_bytes(phone_root.path_join(k))):
				diffs.append(k + " (shared keys differ)")
		elif FileAccess.get_file_as_bytes(pc_root.path_join(k)) != FileAccess.get_file_as_bytes(phone_root.path_join(k)):
			diffs.append(k)
	check(diffs.is_empty() and keys.size() > 3, "%s: libraries identical byte for byte (%d files) %s" % [when, keys.size(), diffs])


func _raw(method: String, target: String, headers: Dictionary, body: PackedByteArray = PackedByteArray()) -> Dictionary:
	var http := HTTPClient.new()
	http.connect_to_host("127.0.0.1", host.port)
	while http.get_status() in [HTTPClient.STATUS_RESOLVING, HTTPClient.STATUS_CONNECTING]:
		http.poll()
		await process_frame
	var h := PackedStringArray()
	for k in headers:
		h.append("%s: %s" % [k, headers[k]])
	http.request_raw(SyncClient.METHODS[method], target, h, body)
	while http.get_status() == HTTPClient.STATUS_REQUESTING:
		http.poll()
		await process_frame
	var status := http.get_response_code()
	var out := PackedByteArray()
	while http.get_status() == HTTPClient.STATUS_BODY:
		http.poll()
		var c := http.read_response_body_chunk()
		if c.is_empty():
			await process_frame
		out.append_array(c)
	http.close()
	return {"status": status, "body": out.get_string_from_utf8()}


func _has_dir_prefix(dir: String, prefix: String) -> bool:
	for d in DirAccess.get_directories_at(dir):
		if d.begins_with(prefix):
			return true
	return false


func _count_files(dir: String, suffix: String) -> int:
	var n := 0
	var d := DirAccess.open(dir)
	if d == null:
		return 0
	d.include_hidden = true
	for f in d.get_files():
		if f.contains(suffix):   # old "a.md.sync-tmp" and new "a.sync-tmp.md"
			n += 1
	for sub in d.get_directories():
		n += _count_files(dir.path_join(sub), suffix)
	return n


func _rm_rf(path: String) -> void:
	var d := DirAccess.open(path)
	if d == null:
		return
	d.include_hidden = true
	for f in d.get_files():
		DirAccess.remove_absolute(path.path_join(f))
	for sub in d.get_directories():
		_rm_rf(path.path_join(sub))
	DirAccess.remove_absolute(path)
