extends SceneTree

## InkWords: syllables, rhymes (near ranked by ending), spelling, suggestions, user dictionary.

var failed := false


func check(cond: bool, what: String) -> void:
	if not cond:
		failed = true
		push_error("FAIL: " + what)
		print("FAIL: ", what)


func _initialize() -> void:
	var w := InkWords.new()
	var t0 := Time.get_ticks_msec()
	check(w.load_file(), "load data")
	print("load %d ms, %d rhyme words, %d spelling words" % [Time.get_ticks_msec() - t0, w.syllables.size(), w.spell.size()])
	check(w.spell.size() > 100000, "spelling list loaded")

	# Syllables
	check(w.syllables_of("fire") == 2 and w.line_syllables_min("every flame") == 3, "syllables (fire 2, every sung short)")
	check(w.syllables_of("singin'") == 2, "singin' counts like singing")

	# Rhymes
	var slow := w.rhymes("slow")
	check("know" in slow.perfect and "glow" in slow.perfect and not "radio" in slow.perfect, "slow perfect rhymes: %s" % slow.perfect.slice(0, 8))
	var fades := w.rhymes("fades", 30)
	var near: Array = Array(fades.near)
	print("fades near: ", near.slice(0, 10))
	check(near.find("days") >= 0 and near.find("days") < 10, "near: days (same final sound) in the top 10")
	check(not near.has("age") or near.find("age") > near.find("days"), "near: age (only a similar sound) after days")
	check(w.rhyme_level("love", "of") == 2 and w.rhyme_level("night", "light") == 2 and w.rhyme_level("night", "day") == 0, "rhyme_level")

	# Spelling
	check(w.is_known("hello") and w.is_known("gonna") and w.is_known("nothin'") and w.is_known("'cause"), "known words + song slang")
	check(not w.is_known("helo") and not w.is_known("recieve"), "typos flagged")
	check(w.is_known("Zephyrine"), "capitalised words (names) are never flagged")
	var bad := w.misspelled_in("I recieve the helo, singin' 'til mornin' [no]")
	check(bad == [[2, 9], [14, 18]], "misspelled ranges: %s" % [bad])
	check(w.misspelled_in("[Chrous]").is_empty(), "section tag lines aren't spellchecked")
	var sug := w.suggestions("recieve")
	check(sug.size() > 0 and sug[0] == "receive", "suggestion for recieve: %s" % sug)
	check("hello" in w.suggestions("helo"), "suggestion for helo: %s" % w.suggestions("helo"))
	t0 = Time.get_ticks_msec()
	w.suggestions("xqzvbw")
	check(Time.get_ticks_msec() - t0 < 1500, "suggestions for garbage stay fast (%d ms)" % (Time.get_ticks_msec() - t0))

	# User dictionary persists
	var dict := OS.get_user_data_dir().path_join("dict_%d.txt" % Time.get_ticks_usec())
	w.load_user_dictionary(dict)
	check(not w.is_known("brokeheart"), "unknown before adding")
	w.add_to_dictionary("brokeheart")
	var w2 := InkWords.new()
	w2.load_file()
	w2.load_user_dictionary(dict)
	check(w2.is_known("brokeheart"), "added word survives reload")

	print("INK_WORDS_FAIL" if failed else "INK_WORDS_PASS")
	quit(1 if failed else 0)
