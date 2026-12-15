extends SceneTree

## Writes a sample library for screenshots/review: godot --headless --path . -s res://tools/make_demo.gd -- <dir>

func _initialize() -> void:
	var dir: String = OS.get_cmdline_user_args()[0]
	var s := InkStore.new(dir)
	s.load_all()
	var scraps := s.find_book(InkStore.SCRAPS_ID)
	var sp := s.load_page(scraps, scraps.pages[0].id)
	sp.body = "neon in the puddles like a second sky\nwe were young enough to think the night was ours\nhook? \"home by morning\""
	s.save_page(scraps, sp)
	var nd := s.create_book("Night Drive", "lyrics", 0, "Album, winter 2026")
	var pages := [["Streetlights", "draft", "[Verse 1]\nStreetlights hum like they know my name\nEvery window holds a different flame\nI keep my hands in the pockets of the cold\nCarry the words that I never told\n\n[Chorus]\nSo sing it low, sing it slow\nLet the river take what it needs to know\nSing it low, let it go\nEvery ending is a road\n\n[Verse 2]\nMile by mile the radio fades\nI recieve the static like a lullabye\n\n[Chorus]"],
		["Night Drive", "draft", "[Verse 1]\nHeadlights cut the fog in two\nI was talking, you were driving through"],
		["Mile Markers", "idea", "Counting down the white lines"],
		["Static", "done", "[Verse 1]\nRadio static, your voice in between\nEvery word a little bit unseen"],
		["Gas Station Lights", "draft", "Fluorescent halo, two a.m."]]
	for p in pages:
		var pg := s.create_page(nd, p[0])
		pg.status = p[1]
		pg.body = p[2]
		s.save_page(nd, pg)
	s.create_book("Summer EP", "lyrics", 1)
	s.create_book("Open Mic", "lyrics", 2)
	s.create_book("Poems 2026", "poems", 3)
	var j := s.create_book("Journal", "journal", 4)
	var today := Time.get_date_string_from_system()
	for back in [0, 1, 3, 4, 8, 9, 10, 15]:
		var date := Time.get_date_string_from_unix_time(int(Time.get_unix_time_from_system()) - back * 86400)
		if date.left(7) != today.left(7) and back > 0:
			continue
		var jp := s.open_journal_day(j, date)
		jp.body = ["Couldn't sleep. Wrote half a chorus at 2am.", "Long shift. The drive home gave me the Streetlights idea.", "Played the new verse for friends, they want a song about the cat.", "Rest day. Read, walked, nothing written.", "Finished Static.", "Rings session went well, then an hour on lyrics.", "Tried a new tuning.", "First entry in the new journal."][[0, 1, 3, 4, 8, 9, 10, 15].find(back)]
		s.save_page(j, jp)
	# a history for Streetlights
	var st := s.load_page(nd, nd.pages[0].id)
	var final_body: String = st.body
	st.body = "[Verse 1]\nStreetlights hum like they know my name\nEvery window holds a different flame\n\n[Chorus]\nSo sing it low, sing it slow\nLet the river take whatever it wants\nAnd we'll never let it show"
	s.save_page(nd, st)
	s.snapshot(nd, st.id)
	OS.delay_msec(1100)
	st.body = final_body
	s.save_page(nd, st)
	s.snapshot(nd, st.id)
	s.touch_recent(nd.id, nd.pages[0].id)
	print("DEMO ", dir)
	quit()
