class_name InkWords
extends RefCounted

## Syllables and rhymes from data/words.txt (CMUdict pronunciations, filtered to SCOWL common
## words, sorted most-common first). Columns: word, syllables, perfect key, near key, alt
## syllable counts, SCOWL level (10 = most common .. 70).

var syllables := {}       # word -> int
var min_syllables := {}   # word -> fewest syllables of any pronunciation (sung "ev'ry")
var perfect_key := {}     # word -> "AY ER"
var near_key := {}        # word -> "AY ER|open"
var by_perfect := {}      # key -> PackedStringArray (common first)
var by_near := {}
var level := {}           # word -> SCOWL level (10 = most common)
var spell := {}           # word -> true (spell.txt + the user's own dictionary)
var user_words := {}      # added with "Add to dictionary"
var user_dict_path := ""
var load_ms := 0

const VOICING := {"P": "B", "B": "P", "T": "D", "D": "T", "K": "G", "G": "K", "F": "V", "V": "F", "S": "Z", "Z": "S",
	"SH": "ZH", "ZH": "SH", "CH": "JH", "JH": "CH", "TH": "DH", "DH": "TH"}


func load_file(path: String = "res://data/words.txt") -> bool:
	var t0 := Time.get_ticks_msec()
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return false
	for line in f.get_as_text().replace("\r", "").split("\n", false):
		var c := line.split("\t")
		if c.size() < 4:
			continue
		var w := c[0]
		syllables[w] = int(c[1])
		var fewest := int(c[1])
		if c.size() > 4 and not c[4].is_empty():
			for alt in c[4].split(","):
				fewest = mini(fewest, int(alt))
		if fewest < int(c[1]):
			min_syllables[w] = fewest
		perfect_key[w] = c[2]
		near_key[w] = c[3]   # "OW|stop": stressed vowels + kind of final consonant
		if not by_perfect.has(c[2]):
			by_perfect[c[2]] = PackedStringArray()
		by_perfect[c[2]].append(w)
		if c.size() > 5:
			level[w] = int(c[5])
		var vowels := c[3].get_slice("|", 0)
		if not by_near.has(vowels):
			by_near[vowels] = PackedStringArray()
		by_near[vowels].append(w)
	var sf := FileAccess.open(path.get_base_dir().path_join("spell.txt"), FileAccess.READ)
	if sf != null:
		for w in sf.get_as_text().replace("\r", "").split("\n", false):
			spell[w] = true
	load_ms = Time.get_ticks_msec() - t0
	return true


# ---------------------------------------------------------------- spelling

## The user's own words (names, slang) live next to the library: <root>/.inkwell/dictionary.txt
func load_user_dictionary(path: String) -> void:
	user_dict_path = path
	for w in InkStore.read_text(path).replace("\r", "").split("\n", false):
		var k := w.strip_edges().to_lower()
		if not k.is_empty():
			user_words[k] = true
			spell[k] = true


func add_to_dictionary(word: String) -> void:
	var k := clean(word)
	if k.is_empty() or user_words.has(k):
		return
	user_words[k] = true
	spell[k] = true
	if not user_dict_path.is_empty():
		var keys := user_words.keys()
		keys.sort()
		InkStore.write_atomic(user_dict_path, "\n".join(keys) + "\n")


## Is this word spelled right? Capitalised words (names) and words with digits are never flagged;
## singin' / nothin' are checked as singing / nothing.
func is_known(raw: String) -> bool:
	if spell.is_empty():
		return true
	var w := raw.strip_edges().trim_prefix("'").trim_suffix("'")
	if w.is_empty() or w.length() == 1 or w.unicode_at(0) < 97 or w.unicode_at(0) > 122:
		return true   # starts with a capital, digit or symbol
	for ch in w:
		if ch >= "0" and ch <= "9":
			return true
	var k := w.to_lower()
	if spell.has(k) or spell.has(raw.strip_edges().to_lower()):
		return true
	if raw.ends_with("in'") and spell.has(k + "g"):
		return true
	if k.ends_with("'s") and spell.has(k.trim_suffix("'s")):
		return true
	return false


## Misspelled words in a line: [[start_col, end_col], ...]. [Section] lines are skipped.
func misspelled_in(line: String) -> Array:
	var out: Array = []
	if spell.is_empty() or line.strip_edges().begins_with("["):
		return out
	var start := -1
	var n := line.length()
	for i in n + 1:
		var ch := line[i] if i < n else " "
		var letter := (ch >= "a" and ch <= "z") or (ch >= "A" and ch <= "Z") or (ch >= "0" and ch <= "9")
		var apostrophe := ch == "'" and start >= 0
		if letter or apostrophe:
			if start < 0:
				start = i
		elif start >= 0:
			var word := line.substr(start, i - start)
			if not is_known(word):
				out.append([start, start + word.trim_suffix("'").length() if not word.ends_with("in'") else i])
			start = -1
	return out


## Up to `limit` corrections: one edit away first (most common first), then two edits away.
func suggestions(word: String, limit: int = 5) -> PackedStringArray:
	var w := word.to_lower().trim_suffix("'")
	var by_level := func(a, b): return int(level.get(a, 99)) < int(level.get(b, 99)) or (int(level.get(a, 99)) == int(level.get(b, 99)) and a < b)
	var first := _edits(w)
	var one := {}
	for c in first:
		if spell.has(c) and c != w:
			one[c] = true
	var out: Array = one.keys()
	out.sort_custom(by_level)
	if out.size() < limit:
		var two := {}
		for e in first.slice(0, 2000):
			for c in _edits(e):
				if spell.has(c) and level.has(c) and c != w and not one.has(c):
					two[c] = true
			if two.size() >= limit * 3:
				break
		var more: Array = two.keys()
		more.sort_custom(by_level)
		out.append_array(more)
	return PackedStringArray(out.slice(0, limit))


static func _edits(w: String) -> Array:
	var letters := "abcdefghijklmnopqrstuvwxyz"
	var out: Array = []
	for i in w.length() + 1:
		var a := w.left(i)
		var b := w.substr(i)
		if b.length() > 0:
			out.append(a + b.substr(1))                       # delete
		if b.length() > 1:
			out.append(a + b[1] + b[0] + b.substr(2))         # transpose
		for ch in letters:
			if b.length() > 0:
				out.append(a + ch + b.substr(1))              # replace
			out.append(a + ch + b)                            # insert
	return out


static func clean(word: String) -> String:
	var w := word.to_lower().strip_edges()
	var out := ""
	for ch in w:
		if (ch >= "a" and ch <= "z") or ch == "'":
			out += ch
	return out.trim_prefix("'").trim_suffix("'") if not out.ends_with("in'") else out


## Words of a line, without [section] tags.
static func words_of(line: String) -> PackedStringArray:
	var out := PackedStringArray()
	if line.strip_edges().begins_with("["):
		return out
	for raw in line.replace("-", " ").replace("—", " ").split(" ", false):
		var w := clean(raw)
		if not w.is_empty():
			out.append(w)
	return out


func syllables_of(word: String) -> int:
	var w := clean(word)
	if syllables.has(w):
		return syllables[w]
	if w.ends_with("in'") and syllables.has(w.trim_suffix("in'") + "ing"):
		return syllables[w.trim_suffix("in'") + "ing"]
	return guess_syllables(w)


## Vowel-group estimate for words the dictionary doesn't know (slang, names).
static func guess_syllables(w: String) -> int:
	if w.is_empty():
		return 0
	var groups := 0
	var prev := false
	for ch in w:
		var v := "aeiouy".contains(ch)
		if v and not prev:
			groups += 1
		prev = v
	if w.ends_with("e") and not w.ends_with("le") and groups > 1:
		groups -= 1
	return maxi(1, groups)


func line_syllables(line: String) -> int:
	var n := 0
	for w in words_of(line):
		n += syllables_of(w)
	return n


## Fewest syllables the line can be sung in (every -> ev'ry, different -> diff'rent).
func line_syllables_min(line: String) -> int:
	var n := 0
	for w in words_of(line):
		n += int(min_syllables.get(clean(w), syllables_of(w)))
	return n


func rhymes(word: String, limit: int = 40) -> Dictionary:
	var w := clean(word)
	var perfect := PackedStringArray()
	var near := PackedStringArray()
	if perfect_key.has(w):
		for r in by_perfect.get(perfect_key[w], PackedStringArray()):
			if r != w and not r.ends_with("'s") and perfect.size() < limit:
				perfect.append(r)
		# Same stressed vowels, ranked by how close the ending is: identical ending sounds, then the
		# same last consonant (fades / days), its voiced/voiceless twin (fades / face), the same kind
		# of consonant (fades / age), then anything with those vowels. Common words first in each.
		var mine := str(perfect_key[w]).split(" ")
		var my_coda := _coda(mine)
		var my_last: String = mine[mine.size() - 1]
		var scored: Array = []
		var i := 0
		for r in by_near.get(str(near_key[w]).get_slice("|", 0), PackedStringArray()):
			i += 1
			if r == w or r.ends_with("'s") or perfect_key.get(r, "") == perfect_key[w]:
				continue
			var theirs := str(perfect_key[r]).split(" ")
			var last: String = theirs[theirs.size() - 1]
			var score := 4
			if _coda(theirs) == my_coda:
				score = 0
			elif last == my_last:
				score = 1
			elif VOICING.get(last, "") == my_last:
				score = 2
			elif near_key[r] == near_key[w]:
				score = 3
			scored.append([score, i, r])
		scored.sort()
		for e in scored.slice(0, limit):
			near.append(e[2])
	return {"word": w, "known": perfect_key.has(w), "perfect": perfect, "near": near}


## Consonants after the last vowel ("EY D Z" -> "D Z").
func _coda(phones: PackedStringArray) -> String:
	var out := PackedStringArray()
	for i in range(phones.size() - 1, -1, -1):
		if phones[i] in ["AA", "AE", "AH", "AO", "AW", "AY", "EH", "ER", "EY", "IH", "IY", "OW", "OY", "UH", "UW"]:
			break
		out.insert(0, phones[i])
	return " ".join(out)


## Do two line-end words rhyme? 2 = perfect, 1 = near, 0 = no.
func rhyme_level(a: String, b: String) -> int:
	var x := clean(a)
	var y := clean(b)
	if x.is_empty() or y.is_empty() or x == y:
		return 0
	if perfect_key.has(x) and perfect_key.get(x) == perfect_key.get(y, "-"):
		return 2
	if near_key.has(x) and near_key.get(x) == near_key.get(y, "-"):
		return 1   # same vowels + same kind of ending (go / road do not; love / of do)
	# unknown words: same last 3 letters
	if not perfect_key.has(x) or not perfect_key.has(y):
		return 2 if x.length() > 2 and y.length() > 2 and x.right(3) == y.right(3) else 0
	return 0
