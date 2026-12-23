class_name InkSync
extends Node

## Wi-Fi sync in the app (docs/SYNC.md section 5 and 3.5) on top of the engine in scripts/sync/
## (the same engine as TrainLog's; InkWell's rules are in sync_adapter_inkwell.gd).
## One node under InkApp; its role is fixed when it starts:
##  - PC ("host"): SETTINGS > SYNC WITH PHONE shows this PC's name, PAIR A PHONE (the 6-digit code
##    and this PC's addresses while pairing is open), the paired phones with FORGET, and "Keep
##    sync on while InkWell is open". The SyncHost listens while a phone is paired and that is on,
##    or while pairing is open. Before every signed request the open page is saved
##    (request_started); after a sync (synced, or 2 s after the last file landed if a sync was cut
##    off) books, state and the open page are reloaded. If the open page still has unsaved edits
##    when a new version of it lands, the edits stay on the page and the incoming version becomes
##    a conflict copy (3.5).
##  - Phone ("client"): SYNC on the shelf. Not paired yet: the pairing screen (PCs found on the
##    Wi-Fi, or the PC's address typed in) and the code; the first sync asks which library to
##    keep. Afterwards one tap syncs, with a progress line and a result toast / dialog.
## Device-only, never synced: the pair and device files (user://sync_pairs.json,
## user://sync_device.json) and the PC's "keep sync on" choice (user://sync_prefs.json).

## Tests and screenshot runs: never the real user:// files, never the real network.
static var user_dir_override := ""            # pair/device/prefs files live here
static var bind_override := ""                # host address ("127.0.0.1" in tests)
static var port_override := -1                # host TCP port (0 = any free port)
static var discovery_port_override := -1      # UDP discovery port
static var discovery_targets: Array = ["255.255.255.255"]

const PREFS_FILE := "sync_prefs.json"
const RELOAD_DELAY := 2.0

var app: InkApp
var role := "host"                 # "host" (PC) | "client" (phone)
var pairing: SyncPairing
var adapter := SyncAdapterInkWell.new()
var host: SyncHost
var client: SyncClient
var pairing_open := false          # PC: the code is showing
var busy := false                  # phone: a sync is running
var host_error := ""
var _user_dir := "user://"
var _changed := {}                 # PC: paths written by the phone since the last reload
var _reload_timer := Timer.new()


func setup(p_app: InkApp) -> void:
	app = p_app
	role = "client" if AppPhone.is_phone() else "host"
	_user_dir = user_dir_override if not user_dir_override.is_empty() else "user://"
	pairing = SyncPairing.new(_user_dir.path_join("sync_pairs.json"), _user_dir.path_join("sync_device.json"), "Phone" if role == "client" else "PC")
	_reload_timer.one_shot = true
	_reload_timer.timeout.connect(_reload_now)
	add_child(_reload_timer)
	if role == "client":
		client = SyncClient.new()
		client.name = "SyncClient"
		if discovery_port_override >= 0:
			client.discovery_port = discovery_port_override
		add_child(client)
		client.setup(app.store.root, adapter, pairing)
	else:
		host = SyncHost.new()
		host.name = "SyncHost"
		if discovery_port_override >= 0:
			host.discovery_port = discovery_port_override
		add_child(host)
		host.setup(app.store.root, adapter, pairing)
		host.request_started.connect(_on_request_started)
		host.files_changed.connect(_on_files_changed)
		host.synced.connect(_on_synced)
		host.paired.connect(_on_paired)
		host.pairing_code_changed.connect(func(_c): refresh_section())
		update_host()


## CHANGE FOLDER / a recent library: sync follows the open library.
func library_changed() -> void:
	if role == "client":
		client.setup(app.store.root, adapter, pairing)
		return
	var was_pairing := pairing_open
	var was_running := host.is_running()
	host.stop()
	host.setup(app.store.root, adapter, pairing)
	pairing_open = false
	if was_running or was_pairing:
		update_host()
	if was_pairing:
		open_pairing()


# ---------------------------------------------------------------- pairs and prefs

## The other side's pairs: phones on a PC, the PC on a phone. [{id, name, last_sync, ...}].
func peers() -> Array:
	var want := "client" if role == "host" else "host"
	var out: Array = []
	var all := pairing.pairs()
	for id in all:
		var p = all[id]
		if p is Dictionary and str(p.get("role", "")) == want and str(p.get("app", adapter.APP)) == adapter.APP:
			var d: Dictionary = p.duplicate()
			d["id"] = id
			out.append(d)
	out.sort_custom(func(a, b): return str(a.get("paired_at", "")) < str(b.get("paired_at", "")))
	return out


func forget(peer_id: String) -> void:
	pairing.forget(peer_id)
	if role == "host":
		update_host()
	refresh_section()
	app._rebuild_pending = true   # (the shelf footer behind Settings)
	app.flash("Forgotten. Pair again any time.")


func _prefs() -> Dictionary:
	var path := _user_dir.path_join(PREFS_FILE)
	var d = JSON.parse_string(InkStore.read_text(path)) if FileAccess.file_exists(path) else null
	return d if d is Dictionary else {}


## PC: "Keep sync on while InkWell is open" (on unless turned off; a device choice, not synced).
func keep_on() -> bool:
	return bool(_prefs().get("keep_on", true))


func set_keep_on(on: bool) -> void:
	var d := _prefs()
	d["keep_on"] = on
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_user_dir))
	InkStore.write_atomic(ProjectSettings.globalize_path(_user_dir.path_join(PREFS_FILE)), JSON.stringify(d, "\t"))
	update_host()
	refresh_section()


## "phone synced 2 min ago" (PC) / "last synced 2 min ago" (phone); "" when nothing is paired.
func footer_text() -> String:
	var ps := peers()
	if ps.is_empty():
		return ""
	var newest := ""
	for p in ps:
		if str(p.get("last_sync", "")) > newest:
			newest = str(p.get("last_sync", ""))
	if role == "host":
		return "phone synced " + ago(newest) if not newest.is_empty() else "phone paired, not synced yet"
	return "last synced " + ago(newest) if not newest.is_empty() else "paired, not synced yet"


## "just now" / "2 min ago" / "3 h ago" / "Dec 3" for a local yyyy-mm-ddThh:mm:ss.
static func ago(iso: String, now_iso: String = "") -> String:
	if iso.length() < 19:
		return ""
	var now := Time.get_unix_time_from_datetime_string(now_iso if not now_iso.is_empty() else Time.get_datetime_string_from_system())
	var s := int(now - Time.get_unix_time_from_datetime_string(iso))
	if s < 60:
		return "just now"
	if s < 3600:
		return "%d min ago" % (s / 60)
	if s < 86400 and iso.left(10) == Time.get_date_string_from_system():
		return "%d h ago" % (s / 3600)
	return InkUI.when(iso)


# ---------------------------------------------------------------- PC: the host

## Listens while pairing is open, or while a phone is paired and "keep sync on" is on.
func update_host() -> void:
	if role != "host":
		return
	var want := pairing_open or (keep_on() and not peers().is_empty())
	if want and not host.is_running():
		var err := host.start(port_override if port_override >= 0 else SyncHost.DEFAULT_PORT, bind_override if not bind_override.is_empty() else "*")
		host_error = "" if err == OK else "Couldn't start sync on this PC (error %d). Is another InkWell open?" % err
	elif not want and host.is_running():
		host.stop()
	if not want:
		host_error = ""


func open_pairing() -> String:
	pairing_open = true
	update_host()
	if not host.is_running():
		pairing_open = false
		refresh_section()
		return ""
	var code := host.open_pairing()
	refresh_section()
	return code


func close_pairing() -> void:
	if not pairing_open:
		return
	pairing_open = false
	host.close_pairing()
	update_host()
	refresh_section()


## This PC's addresses on the local network (for typing on the phone when discovery can't see it),
## home Wi-Fi (192.168.*) first.
static func local_addresses() -> Array:
	var out: Array = []
	for a in IP.get_local_addresses():
		var s := str(a)
		if s.count(".") != 3 or s.begins_with("127.") or s.begins_with("169.254."):
			continue
		if s.begins_with("192.168.") or s.begins_with("10.") or (s.begins_with("172.") and int(s.get_slice(".", 1)) >= 16 and int(s.get_slice(".", 1)) <= 31):
			out.append(s)
	out.sort_custom(func(x, y): return (0 if x.begins_with("192.168.") else 1) < (0 if y.begins_with("192.168.") else 1))
	return out


func _on_request_started(_method: String, _path: String) -> void:
	app.save_now()   # unsaved edits go to disk first, so the phone sees (and never overwrites) them


func _on_files_changed(paths: Array) -> void:
	for p in paths:
		_changed[str(p)] = true
	if SyncAdapterInkWell.STATE_PATH in paths:
		app.reload_state_from_disk()   # (so a later save never writes the old settings back)
	var rel := app.open_page_rel()
	if app.dirty and rel in paths:
		_keep_edits(rel)
	_reload_timer.start(RELOAD_DELAY)


func _on_synced(_peer: String, info: Dictionary) -> void:
	for p in info.get("changed", []):
		_changed[str(p)] = true
	_reload_now()
	var copies := 0
	for p in info.get("changed", []):
		if str(p).ends_with(".md") and not InkStore.conflict_of(str(p).get_file()).is_empty():
			copies += 1
	if copies > 0:
		app.flash(adapter.conflict_notice(copies), 8.0)
	elif not (info.get("changed", []) as Array).is_empty():
		app.flash("Synced with %s" % str(info.get("peer_name", "your phone")))


func _reload_now() -> void:
	_reload_timer.stop()
	var changed: Array = _changed.keys()
	_changed.clear()
	if not changed.is_empty():
		app.reload_from_disk(changed)


## 3.5: the open page has unsaved edits and a new version of it just arrived. The edits stay on the
## page (saved over it); the incoming text is kept next to it as a conflict copy.
func _keep_edits(rel: String) -> void:
	var abs_path := app.store.root.path_join(rel)
	var incoming := FileAccess.get_file_as_bytes(abs_path)
	var copy_rel := conflict_name(app.store.root, rel, "Phone")
	if SyncManifest.write_bytes_atomic(app.store.root.path_join(copy_rel), adapter.conflict_copy_bytes(rel, incoming)):
		adapter.register_conflict_copy(app.store.root, copy_rel, rel)
		_changed[copy_rel] = true
		_changed[rel.get_base_dir() + "/book.json"] = true
	var book := app.current_book()
	var entry := app.store.page_entry(book, str(app.page.id))
	if not entry.is_empty():
		app.save_now()
	app.flash(adapter.conflict_notice(1), 8.0)


## "<name> (conflict <Peer> <yyyy-mm-dd>).<ext>" that is free in the library.
static func conflict_name(root: String, rel: String, peer: String) -> String:
	var ext := rel.get_extension()
	var stem := rel.get_basename()
	var label := "%s (conflict %s %s)" % [stem, SyncPairing.safe_label(peer), Time.get_date_string_from_system()]
	var n := 1
	while true:
		var out := (label if n == 1 else "%s %d" % [label, n]) + ("." + ext if not ext.is_empty() else "")
		if not FileAccess.file_exists(root.path_join(out)):
			return out
		n += 1
	return rel


func _on_paired(_peer: String, name: String) -> void:
	pairing_open = false
	var d := _prefs()
	if not d.has("keep_on"):
		set_keep_on(true)   # on after the first pairing
	update_host()
	refresh_section()
	app._rebuild_pending = app.overlay != null   # (the shelf footer behind Settings)
	app.flash("Paired with %s. Tap SYNC on the phone any time InkWell is open here." % name, 6.0)


# ---------------------------------------------------------------- Settings section

## SETTINGS > SYNC WITH PHONE (PC) / SYNC WITH PC (phone). Rebuilt in place on changes.
func settings_section(v: VBoxContainer) -> void:
	var box := InkUI.vbox(10)
	box.name = "SyncSection"
	v.add_child(box)
	_fill_section(box)
	if role == "host":
		app.overlay.set_meta("on_close", close_pairing)   # the code only lasts while Settings is open


func refresh_section() -> void:
	if app.overlay == null or not is_instance_valid(app.overlay):
		return
	var box: VBoxContainer = app.overlay.find_child("SyncSection", true, false)
	if box != null:
		_fill_section(box)


func _wrap(text: String, size: int = 14, colour: Color = InkUI.TEXT) -> Label:
	var l := InkUI.label(text, size, colour)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.custom_minimum_size.x = 120
	return l


## A dialog's bottom row of buttons.
func _foot(v: VBoxContainer) -> HBoxContainer:
	var row := InkUI.hbox(10)
	row.name = "SyncFoot"
	v.add_child(row)
	return row


func _fill_section(box: VBoxContainer) -> void:
	for c in box.get_children():
		box.remove_child(c)
		c.queue_free()
	var rule := ColorRect.new()
	rule.color = InkUI.BORDER
	rule.custom_minimum_size.y = 2
	box.add_child(rule)
	box.add_child(InkUI.px("SYNC WITH PHONE" if role == "host" else "SYNC WITH PC", 8, InkUI.MUTED))
	if role == "client":
		_fill_phone_section(box)
		return
	box.add_child(_wrap("Keep this library the same as InkWell on your phone, over your own Wi-Fi - no cloud, no account. This PC shows up on the phone as \"%s\"." % pairing.device().device_name))
	if pairing_open:
		var p := InkUI.panel(InkUI.PAPER_HI, 14)
		p.name = "SyncCodePanel"
		var pv := InkUI.vbox(8)
		p.add_child(pv)
		pv.add_child(InkUI.px("PAIRING CODE", 8, InkUI.MUTED))
		var code := InkUI.px(pairing.code.left(3) + " " + pairing.code.substr(3), 24, InkUI.INK)
		code.name = "SyncCode"
		code.set_meta("code", pairing.code)
		pv.add_child(code)
		var ips := local_addresses()
		pv.add_child(_wrap("On the phone: tap SYNC on the shelf, pick %s, and type this code.%s It works once, and stops when you close Settings." \
			% [pairing.device().device_name, (" If the phone doesn't list it, type this PC's address: %s." % ", ".join(ips)) if not ips.is_empty() else ""], 14, InkUI.TEXT))
		var row := InkUI.hbox(8)
		row.add_child(InkUI.spacer())
		var cancel := InkUI.button("STOP PAIRING")
		cancel.name = "SyncPairCancel"
		cancel.pressed.connect(close_pairing)
		row.add_child(cancel)
		pv.add_child(row)
		box.add_child(p)
	else:
		var row := InkUI.hbox(8)
		var pair := InkUI.button("PAIR A PHONE", "gold")
		pair.name = "SyncPairPhone"
		pair.tooltip_text = "Shows a 6-digit code to type on the phone"
		pair.pressed.connect(func(): open_pairing())
		row.add_child(pair)
		row.add_child(InkUI.spacer())
		box.add_child(row)
	var ps := peers()
	box.add_child(InkUI.px("PAIRED PHONES", 8, InkUI.MUTED))
	if ps.is_empty():
		box.add_child(_wrap("None yet.", 14, InkUI.MUTED))
	for i in ps.size():
		box.add_child(_peer_row(ps[i], i))
	if not ps.is_empty():
		box.add_child(InkUI.px("KEEP SYNC ON WHILE INKWELL IS OPEN", 8, InkUI.MUTED))
		var tg := InkUI.hbox(8)
		for on in [true, false]:
			var b := InkUI.button("ON" if on else "OFF", "gold" if keep_on() == on else "paper")
			b.name = "SyncKeepOn" if on else "SyncKeepOff"
			b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			var value: bool = on
			b.pressed.connect(func(): set_keep_on(value))
			tg.add_child(b)
		box.add_child(tg)
		box.add_child(_wrap("On: the phone can sync whenever InkWell is open on this PC. Off: only while you're pairing.", 13, InkUI.MUTED))
	var status := _wrap(host_error if not host_error.is_empty() else ("Sync is on: waiting for your phone on this Wi-Fi." if host.is_running() else "Sync is off."),
		13, InkUI.REC if not host_error.is_empty() else InkUI.MUTED)
	status.name = "SyncHostStatus"
	box.add_child(status)
	var fw := _wrap("The first time, Windows may ask to allow InkWell on private networks: allow it, or the phone can't find this PC.", 13, InkUI.MUTED)
	fw.name = "SyncFirewallNote"
	box.add_child(fw)


func _peer_row(p: Dictionary, i: int) -> Control:
	var row := InkUI.hbox(10)
	var when := str(p.get("last_sync", ""))
	var l := InkUI.label("%s  ·  %s" % [str(p.get("name", "?")), ("synced " + ago(when)) if not when.is_empty() else "not synced yet"], 15, InkUI.HEADING)
	l.name = "SyncPeer%d" % i
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.clip_text = true
	l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(l)
	var f := InkUI.button("FORGET")
	f.name = "SyncForget%d" % i
	f.tooltip_text = "Unpair: %s can't sync with this %s until you pair again (nothing is deleted)" % [str(p.get("name", "")), "PC" if role == "host" else "phone"]
	var id := str(p.id)
	f.pressed.connect(func(): forget(id))
	row.add_child(f)
	return row


func _fill_phone_section(box: VBoxContainer) -> void:
	var ps := peers()
	if ps.is_empty():
		box.add_child(_wrap("Not paired yet. Tap SYNC on the shelf to pair this phone with InkWell on your PC.", 14, InkUI.MUTED))
		return
	for i in ps.size():
		box.add_child(_peer_row(ps[i], i))
	var row := InkUI.hbox(8)
	var now := InkUI.button("SYNC NOW", "gold")
	now.name = "SyncNow"
	now.pressed.connect(func():
		app.close_overlay()
		sync_tap())
	row.add_child(now)
	row.add_child(InkUI.spacer())
	box.add_child(row)


# ---------------------------------------------------------------- phone: SYNC

## The shelf's SYNC: pair first if there's no PC yet, else sync with it.
func sync_tap() -> void:
	if role != "client" or busy:
		return
	if peers().is_empty():
		pair_dialog()
		return
	await run_sync("")


## Pairing, step 1: the PCs found on this Wi-Fi, or the PC's address typed in.
func pair_dialog() -> void:
	var v := app._overlay(520)
	v.name = "SyncPair"
	v.add_child(InkUI.px("SYNC WITH YOUR PC", 16))
	v.add_child(_wrap("On the PC, open InkWell, then SETTINGS > SYNC WITH PHONE > PAIR A PHONE. Keep both on the same Wi-Fi, tap your PC below and type the code it shows.", 15))
	var status := _wrap("Looking for InkWell on this Wi-Fi...", 14, InkUI.MUTED)
	status.name = "SyncPairStatus"
	v.add_child(status)
	var list := InkUI.vbox(8)
	list.name = "SyncHostList"
	v.add_child(list)
	var again := InkUI.button("SEARCH AGAIN")
	again.name = "SyncSearch"
	v.add_child(again)
	v.add_child(InkUI.px("OR TYPE THE PC'S ADDRESS", 8, InkUI.MUTED))
	var row := InkUI.hbox(8)
	var addr := InkUI.line_edit("", 16)
	addr.name = "SyncAddress"
	addr.placeholder_text = "e.g. 192.168.1.20"
	addr.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	addr.custom_minimum_size.y = InkUI.TOUCH if AppPhone.is_phone() else 0.0
	addr.virtual_keyboard_type = LineEdit.KEYBOARD_TYPE_URL
	row.add_child(addr)
	var go := InkUI.button("NEXT", "dark")
	go.name = "SyncAddressGo"
	row.add_child(go)
	v.add_child(row)
	v.add_child(_wrap("The PC shows its address under the code.", 13, InkUI.MUTED))
	var manual := func():
		var t := addr.text.strip_edges()
		if t.is_empty():
			status.text = "Type the address the PC shows, e.g. 192.168.1.20."
			return
		var ip := t.get_slice(":", 0)
		var port := int(t.get_slice(":", 1)) if t.contains(":") else SyncHost.DEFAULT_PORT
		code_dialog({"ip": ip, "port": port, "name": ip})
	go.pressed.connect(manual)
	addr.text_submitted.connect(func(_t): manual.call())
	var cancel := InkUI.button("CANCEL")
	cancel.name = "SyncPairClose"
	cancel.pressed.connect(app.close_overlay)
	var foot := _foot(v)
	foot.add_child(InkUI.spacer())
	foot.add_child(cancel)
	var search := func():
		status.text = "Looking for InkWell on this Wi-Fi..."
		again.disabled = true
		var hosts: Array = await client.discover(1.5, discovery_targets)
		if not is_instance_valid(list):
			return
		again.disabled = false
		for c in list.get_children():
			list.remove_child(c)
			c.queue_free()
		status.text = ("Found %d:" % hosts.size()) if not hosts.is_empty() else "No PC found yet. Is InkWell open on it, with PAIR A PHONE showing a code? Same Wi-Fi?"
		for i in hosts.size():
			var h: Dictionary = hosts[i]
			var b := InkUI.button("%s   ·   %s" % [str(h.name).to_upper(), h.ip], "gold" if i == 0 else "paper")
			b.name = "SyncHost%d" % i
			b.alignment = HORIZONTAL_ALIGNMENT_LEFT
			b.clip_text = true
			b.pressed.connect(func(): code_dialog(h))
			list.add_child(b)
	again.pressed.connect(search)
	search.call()


## Pairing, step 2: the 6-digit code shown on the PC.
func code_dialog(h: Dictionary) -> void:
	var v := app._overlay(480)
	v.name = "SyncCodeDialog"
	v.add_child(InkUI.px("TYPE THE CODE", 16))
	v.add_child(_wrap("The 6-digit code on %s, in SETTINGS > SYNC WITH PHONE." % (str(h.name) if str(h.name) != str(h.ip) else "your PC"), 15))
	var code := InkUI.line_edit("", 24)
	code.name = "SyncCodeEdit"
	code.placeholder_text = "123456"
	code.max_length = 7
	code.virtual_keyboard_type = LineEdit.KEYBOARD_TYPE_NUMBER
	code.custom_minimum_size.y = 52
	v.add_child(code)
	var err := _wrap("", 14, InkUI.REC)
	err.name = "SyncCodeError"
	v.add_child(err)
	var back := InkUI.button("BACK")
	back.name = "SyncCodeBack"
	back.pressed.connect(pair_dialog)
	var go := InkUI.button("PAIR", "gold")
	go.name = "SyncCodeGo"
	var submit := func():
		var c := code.text.replace(" ", "").strip_edges()
		if c.length() != 6 or not c.is_valid_int():
			err.text = "The code has 6 digits."
			return
		go.disabled = true
		err.text = ""
		var r: Dictionary = await client.pair(str(h.ip), int(h.port), c)
		if not is_instance_valid(go):
			return
		go.disabled = false
		if not r.ok:
			err.text = str(r.message) + (" %d tries left." % int(r.attempts_left) if int(r.get("attempts_left", 0)) > 0 else "") \
				+ (" The PC made a new code." if r.get("new_code", false) else "")
			if str(r.error) == "unreachable":
				err.text = client.message_for("unreachable")
			return
		app.close_overlay()
		app.flash(str(r.message))
		await run_sync("")
	go.pressed.connect(submit)
	code.text_submitted.connect(func(_t): submit.call())
	var foot := _foot(v)
	foot.add_child(back)
	foot.add_child(InkUI.spacer())
	foot.add_child(go)
	if not AppPhone.is_phone():
		code.grab_focus.call_deferred()


## The first sync with a PC: which library to keep (asked once per pair).
func first_sync_dialog(default_mode: String) -> void:
	var pc := str(peers()[0].get("name", "PC")) if not peers().is_empty() else "PC"
	var v := app._overlay(560)
	v.name = "SyncFirst"
	var t := InkUI.px("FIRST SYNC WITH %s" % pc.to_upper(), 16)
	t.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(t)
	v.add_child(_wrap("Choose once how the two libraries start out. After this, SYNC copies only what changed, both ways.", 15))
	var chosen := [default_mode]
	var buttons := {}
	var options := [
		[SyncPlan.MODE_TAKE_REMOTE, "SyncModeTakeRemote", "USE THE PC'S LIBRARY ON THIS PHONE",
			"This phone gets everything from the PC. What's on the phone now is copied to .backups in its library first."],
		[SyncPlan.MODE_GIVE_LOCAL, "SyncModeGiveLocal", "USE THIS PHONE'S LIBRARY ON THE PC",
			"The PC gets everything from this phone. What's on the PC now is copied to .backups in its library first."],
		[SyncPlan.MODE_COMBINE, "SyncModeCombine", "COMBINE BOTH",
			"Keeps everything from both. Scratch and your journal become one; a page or a journal day written on both is merged line by line, or kept twice for you to compare. Both libraries are backed up first."],
	]
	var paint := func():
		for m in buttons:
			var on: bool = m == chosen[0]
			buttons[m].add_theme_stylebox_override("normal", InkUI.box(InkUI.GOLD_LIGHT if on else InkUI.PAPER_HI, InkUI.INK, 4 if on else 2))
	for o in options:
		var b := Button.new()
		b.name = o[1]
		b.focus_mode = Control.FOCUS_NONE
		b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		b.add_theme_stylebox_override("hover", InkUI.box(InkUI.GOLD_LIGHT, InkUI.INK, 2))
		b.add_theme_stylebox_override("pressed", InkUI.box(InkUI.GOLD, InkUI.INK, 2))
		var col := InkUI.vbox(4)
		col.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var head := InkUI.px(o[2] + ("   (SUGGESTED)" if o[0] == default_mode else ""), 8, InkUI.INK)
		head.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		head.custom_minimum_size.x = 120
		head.mouse_filter = Control.MOUSE_FILTER_IGNORE
		col.add_child(head)
		var sub := _wrap(o[3], 13, InkUI.MUTED)
		sub.mouse_filter = Control.MOUSE_FILTER_IGNORE
		col.add_child(sub)
		var m := InkUI.margin(col, 12, 10, 12, 10)
		m.mouse_filter = Control.MOUSE_FILTER_IGNORE
		m.set_anchors_preset(Control.PRESET_FULL_RECT)
		b.add_child(m)
		# a Button doesn't grow with its children: follow the wrapped text's height
		var fit := func(): b.custom_minimum_size.y = maxf(InkUI.TOUCH, m.get_combined_minimum_size().y)
		m.minimum_size_changed.connect(fit)
		fit.call_deferred()
		var mode: String = o[0]
		b.pressed.connect(func():
			chosen[0] = mode
			paint.call())
		buttons[mode] = b
		v.add_child(b)
	paint.call()
	var cancel := InkUI.button("CANCEL")
	cancel.name = "SyncFirstCancel"
	cancel.pressed.connect(app.close_overlay)
	var go := InkUI.button("SYNC NOW", "gold")
	go.name = "SyncFirstGo"
	go.pressed.connect(func():
		app.close_overlay()
		run_sync(chosen[0]))
	var foot := _foot(v)
	foot.add_child(cancel)
	foot.add_child(InkUI.spacer())
	foot.add_child(go)


## One sync with the paired PC, a progress line while it runs, then the result.
func run_sync(first_mode: String) -> Dictionary:
	if busy:
		return {}
	busy = true
	app.save_now()
	app.store.save_state()
	var parts := progress_overlay()
	var line: Label = parts[0]
	var bar: ProgressBar = parts[1]
	var on_progress := func(done: int, total: int, _path: String):
		if is_instance_valid(line):
			line.text = "Copying %d of %d..." % [mini(done + 1, total), total] if done < total else "Finishing..."
			bar.max_value = maxi(total, 1)
			bar.value = done
	client.progress.connect(on_progress)
	client.timeout_ms = 15000
	var r: Dictionary = await client.sync_paired("", first_mode, discovery_targets)
	client.progress.disconnect(on_progress)
	busy = false
	app.close_overlay()
	if not (r.get("changed", []) as Array).is_empty():
		app.reload_from_disk(r.changed)
	elif app.screen == "shelf" and app.overlay == null:
		app.show_shelf()   # (the footer's "last synced")
	if str(r.get("error", "")) == "first_sync":
		first_sync_dialog(str(r.get("default_mode", SyncPlan.MODE_TAKE_REMOTE)))
	elif r.get("ok", false) and str(r.get("notice", "")).is_empty():
		app.flash(str(r.message))
	else:
		result_dialog(r)
	return r


## "SYNCING WITH PC" with a progress line and bar: [line, bar].
func progress_overlay() -> Array:
	var pc := str(peers()[0].get("name", "PC")) if not peers().is_empty() else "PC"
	var v := app._overlay(440)
	v.name = "SyncProgress"
	app.overlay.set_meta("sticky", true)   # (a stray tap doesn't hide a running sync)
	v.add_child(InkUI.px("SYNCING WITH %s" % pc.to_upper(), 16))
	var line := _wrap("Looking for %s on this Wi-Fi..." % pc, 15)
	line.name = "SyncProgressLine"
	v.add_child(line)
	var bar := ProgressBar.new()
	bar.name = "SyncProgressBar"
	bar.show_percentage = false
	bar.custom_minimum_size.y = 10
	bar.add_theme_stylebox_override("background", InkUI.box(InkUI.PAPER_HI, InkUI.INK, 2))
	bar.add_theme_stylebox_override("fill", InkUI.box(InkUI.GOLD, InkUI.INK, 2))
	v.add_child(bar)
	return [line, bar]


## A sync that needs reading: conflicts (with the copies to open) or an error in plain words.
func result_dialog(r: Dictionary) -> void:
	var v := app._overlay(520)
	v.name = "SyncResult"
	var ok: bool = r.get("ok", false)
	v.add_child(InkUI.px(str(r.message) if ok else "COULDN'T SYNC", 16))
	if ok:
		var n := _wrap(str(r.notice), 15, InkUI.PLUM)
		n.name = "SyncNotice"
		v.add_child(n)
		var i := 0
		for rel in r.get("changed", []):
			var cf := InkStore.conflict_of(str(rel).get_file())
			if cf.is_empty() or not str(rel).ends_with(".md"):
				continue
			var hit := _page_at(str(rel))
			if hit.is_empty():
				continue
			var b := InkUI.button("OPEN %s" % _page_label(hit).to_upper(), "paper")
			b.name = "SyncConflict%d" % i
			b.alignment = HORIZONTAL_ALIGNMENT_LEFT
			b.clip_text = true
			b.tooltip_text = "%s: %s" % [str(hit.title), _page_label(hit)]
			var bid := str(hit.book)
			var pid := str(hit.page)
			b.pressed.connect(func():
				app.close_overlay()
				app.open_page(bid, pid))
			v.add_child(b)
			i += 1
	else:
		var m := _wrap(str(r.message), 15)
		m.name = "SyncError"
		v.add_child(m)
	var foot := _foot(v)
	if not ok and not str(r.get("error", "")) in ["not_paired", "auth", "different_library"]:
		var again := InkUI.button("TRY AGAIN")
		again.name = "SyncRetry"
		again.pressed.connect(func():
			app.close_overlay()
			run_sync(""))
		foot.add_child(again)
	elif not ok and str(r.get("error", "")) in ["not_paired", "auth"]:
		var pair := InkUI.button("PAIR AGAIN")
		pair.name = "SyncPairAgain"
		pair.pressed.connect(pair_dialog)
		foot.add_child(pair)
	foot.add_child(InkUI.spacer())
	var done := InkUI.button("OK", "gold")
	done.name = "SyncResultOk"
	done.custom_minimum_size.x = 96   # (a two-letter button is still a thumb-sized target)
	done.pressed.connect(app.close_overlay)
	foot.add_child(done)


## "Songs/Night Drive (conflict PC 2026-12-22).md" -> {book, page, ...} in the open library.
func _page_at(rel: String) -> Dictionary:
	for b in app.store.books:
		if str(b.folder).get_file() == rel.get_base_dir():
			for e in b.pages:
				if str(e.file) == rel.get_file():
					return {"book": str(b.id), "page": str(e.id), "title": str(b.title), "file": str(e.file), "kind": str(b.kind)}
	return {}


func _page_label(hit: Dictionary) -> String:
	var cf := InkStore.conflict_of(str(hit.file))
	var name := str(cf.get("original", hit.file)).get_basename()
	if str(hit.kind) == "journal":
		name = InkJournal.short_date(name)
	return "%s - %s's version" % [name, str(cf.get("peer", "PC"))]
