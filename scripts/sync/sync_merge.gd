class_name SyncMerge
extends RefCounted

## Generic three-way merges for the suite sync (docs/SYNC.md section 4). No app knowledge here:
## the app adapter decides WHICH files get which merge.
##   diff3(base, local, remote)      line-level three-way merge -> {clean, text, conflicts}
##   merge_keys(base, local, remote) per-key three-way for JSON objects
##   merge_id_list(...)              union-by-id three-way for JSON arrays of {id: ...} records
## "Absent" is represented by null for the key-wise helpers.

const MAX_LCS_CELLS := 4_000_000   # bigger hunks than ~2000x2000 lines are not merged (conflict)


# ---------------------------------------------------------------- diff3

## Line-level three-way merge. Clean when every changed region was changed on one side only (or
## identically on both). Both sides inserting at the same spot is clean only when one insertion
## is a prefix of the other (it takes the longer); anything else is a conflict (the caller then
## falls back to a conflict copy). Returns {clean: bool, text: String, conflicts: int}.
## Line endings are kept as they are (lines are split on "\n" only).
static func diff3(base: String, local: String, remote: String) -> Dictionary:
	if local == remote:
		return {"clean": true, "text": local, "conflicts": 0}
	if local == base:
		return {"clean": true, "text": remote, "conflicts": 0}
	if remote == base:
		return {"clean": true, "text": local, "conflicts": 0}
	var o := base.split("\n")
	var a := local.split("\n")
	var b := remote.split("\n")
	var ma := _matches(o, a)
	var mb := _matches(o, b)
	if ma.is_empty() and o.size() > 0 or mb.is_empty() and o.size() > 0:
		return {"clean": false, "text": local, "conflicts": 1}   # too big to merge
	var out := PackedStringArray()
	var conflicts := 0
	var i := 0
	var j := 0
	var k := 0
	while i < o.size() or j < a.size() or k < b.size():
		if i < o.size() and ma[i] == j and mb[i] == k:
			out.append(o[i])
			i += 1; j += 1; k += 1
			continue
		# next base line that both sides still have = end of this unstable chunk
		var i2 := i
		while i2 < o.size() and (ma[i2] < 0 or mb[i2] < 0):
			i2 += 1
		var j2 := a.size() if i2 == o.size() else ma[i2]
		var k2 := b.size() if i2 == o.size() else mb[i2]
		var co := o.slice(i, i2)
		var ca := a.slice(j, j2)
		var cb := b.slice(k, k2)
		if ca == co:
			out.append_array(cb)
		elif cb == co:
			out.append_array(ca)
		elif ca == cb:
			out.append_array(ca)
		elif co.is_empty() and _is_prefix(ca, cb):
			out.append_array(cb)
		elif co.is_empty() and _is_prefix(cb, ca):
			out.append_array(ca)
		else:
			conflicts += 1
			out.append_array(ca)
		i = i2; j = j2; k = k2
	if conflicts > 0:
		return {"clean": false, "text": local, "conflicts": conflicts}
	return {"clean": true, "text": "\n".join(out), "conflicts": 0}


static func _is_prefix(short: PackedStringArray, long: PackedStringArray) -> bool:
	return short.size() <= long.size() and long.slice(0, short.size()) == short


## For every line of `o`, the index of the matching line in `x` (longest common subsequence),
## or -1. Empty array when the problem is too big.
static func _matches(o: PackedStringArray, x: PackedStringArray) -> PackedInt32Array:
	var res := PackedInt32Array()
	res.resize(o.size())
	res.fill(-1)
	var n := o.size()
	var m := x.size()
	# common prefix / suffix first: keeps the LCS table small for typical edits
	var p := 0
	while p < n and p < m and o[p] == x[p]:
		res[p] = p
		p += 1
	var s := 0
	while s < n - p and s < m - p and o[n - 1 - s] == x[m - 1 - s]:
		res[n - 1 - s] = m - 1 - s
		s += 1
	var on := n - p - s
	var xm := m - p - s
	if on == 0 or xm == 0:
		return res
	if on * xm > MAX_LCS_CELLS:
		return PackedInt32Array()
	var w := xm + 1
	var t := PackedInt32Array()
	t.resize((on + 1) * w)
	for ii in range(on - 1, -1, -1):
		for jj in range(xm - 1, -1, -1):
			if o[p + ii] == x[p + jj]:
				t[ii * w + jj] = t[(ii + 1) * w + jj + 1] + 1
			else:
				t[ii * w + jj] = maxi(t[(ii + 1) * w + jj], t[ii * w + jj + 1])
	var ii := 0
	var jj := 0
	while ii < on and jj < xm:
		if o[p + ii] == x[p + jj]:
			res[p + ii] = p + jj
			ii += 1; jj += 1
		elif t[(ii + 1) * w + jj] >= t[ii * w + jj + 1]:
			ii += 1
		else:
			jj += 1
	return res


# ---------------------------------------------------------------- JSON helpers

## Stable text form of any JSON value (sorted keys) for equality tests.
static func canon(v) -> String:
	return JSON.stringify(v, "", true)


static func same(x, y) -> bool:
	return canon(x) == canon(y)


## Three-way for one value (null = absent). `prefer` ("local" | "remote") decides when both sides
## changed it differently. Returns [value, both_changed_differently].
static func merge_value(base, local, remote, prefer: String = "local") -> Array:
	if same(local, remote):
		return [local, false]
	if same(local, base):
		return [remote, false]
	if same(remote, base):
		return [local, false]
	return [local if prefer == "local" else remote, true]


## Per-key three-way merge of two JSON objects. A key missing on a side that had it in base is
## deleted there. `skip` keys are left out of the result (the caller handles them). `prefer` is
## a String ("local"/"remote") or a Callable(key) -> String for keys changed on both sides.
static func merge_keys(base, local, remote, skip: Array = [], prefer = "local") -> Dictionary:
	var b: Dictionary = base if base is Dictionary else {}
	var l: Dictionary = local if local is Dictionary else {}
	var r: Dictionary = remote if remote is Dictionary else {}
	var out := {}
	var keys: Array = l.keys()
	for key in r.keys():
		if not keys.has(key):
			keys.append(key)
	for key in b.keys():
		if not keys.has(key):
			keys.append(key)
	for key in keys:
		if skip.has(key):
			continue
		var p: String = prefer.call(key) if prefer is Callable else str(prefer)
		var v: Array = merge_value(b.get(key), l.get(key), r.get(key), p)
		if v[0] != null:
			out[key] = v[0]
	return out


## Three-way union of arrays of records keyed by `id_key`:
##  - an id in base but missing on one side was deleted there (and stays deleted);
##  - an id on either side and not in base was added there;
##  - a record present on both sides is merged key-wise (merge_keys, `prefer`);
##  - order comes from `order_from` ("local" | "remote"); records only on the other side are
##    inserted after the record that precedes them there.
##  - `dedupe_key` (optional): two different ids with the same value of that key keep only the
##    one from `order_from` (e.g. two page entries pointing at the same file).
static func merge_id_list(base, local, remote, id_key: String = "id", order_from: String = "local",
		prefer = "local", dedupe_key: String = "") -> Array:
	var bl: Array = base if base is Array else []
	var ll: Array = local if local is Array else []
	var rl: Array = remote if remote is Array else []
	var bm := _by_id(bl, id_key)
	var lm := _by_id(ll, id_key)
	var rm := _by_id(rl, id_key)
	var first: Array = ll if order_from == "local" else rl
	var second: Array = rl if order_from == "local" else ll
	var order: Array = []
	for rec in first:
		var id := str(rec.get(id_key, "")) if rec is Dictionary else ""
		if not id.is_empty() and not order.has(id):
			order.append(id)
	var prev := ""
	for rec in second:
		var id := str(rec.get(id_key, "")) if rec is Dictionary else ""
		if id.is_empty():
			continue
		if not order.has(id):
			order.insert(order.find(prev) + 1 if not prev.is_empty() else 0, id)
		prev = id
	var first_ids := _by_id(first, id_key)
	var out: Array = []
	for id in order:
		var in_b := bm.has(id)
		var in_l := lm.has(id)
		var in_r := rm.has(id)
		if in_b and (not in_l or not in_r):
			# deleted on one side. (If it was ALSO edited on the other side the file-level sync
			# keeps the file; the app re-adds an orphaned page file when it loads.)
			continue
		var rec
		if in_l and in_r:
			rec = merge_keys(bm.get(id), lm[id], rm[id], [], prefer)
		else:
			rec = lm[id] if in_l else rm[id]
		out.append(rec)
	if dedupe_key.is_empty():
		return out
	# one record per dedupe value: the ordering side's, else the first one
	var winner := {}
	for rec in out:
		if not rec is Dictionary or not rec.has(dedupe_key):
			continue
		var dv := str(rec[dedupe_key])
		var id := str(rec.get(id_key, ""))
		if not winner.has(dv) or (first_ids.has(id) and not first_ids.has(winner[dv])):
			winner[dv] = id
	return out.filter(func(rec): return not (rec is Dictionary and rec.has(dedupe_key)) or winner[str(rec[dedupe_key])] == str(rec.get(id_key, "")))


static func _by_id(list: Array, id_key: String) -> Dictionary:
	var m := {}
	for rec in list:
		if rec is Dictionary and rec.has(id_key):
			m[str(rec[id_key])] = rec
	return m


## Parses JSON bytes into a value, or null.
static func parse_json(bytes: PackedByteArray):
	if bytes.is_empty():
		return null
	return JSON.parse_string(bytes.get_string_from_utf8())
