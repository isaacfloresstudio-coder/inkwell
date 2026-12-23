class_name SyncPlan
extends RefCounted

## The three-way table (docs/SYNC.md section 3) and the first-sync modes (section 2), as pure
## functions: manifests in, action list + the base both sides would agree on out.
## A manifest may be {path: sha256} or {path: {sha256, size, mtime}}; base is {path: sha256}.
##
## Actions (sorted by path): {op, path, local, remote, base} where local/remote/base are the
## sha256 at plan time ("" = absent) and op is one of
##   download       take the remote file
##   upload         give the local file
##   delete_local   the remote deleted it
##   delete_remote  this side deleted it
##   conflict       both changed it differently (merge or conflict copy, section 4)
##   record         both already have the same file: just record it in the base
## Paths needing nothing are left out. plan() also returns "base": the new base if every action
## succeeds (conflict paths are left out; the merge decides them).

const MODE_NORMAL := ""
const MODE_TAKE_REMOTE := "take_remote"   # USE THE PC'S LIBRARY ON THIS PHONE
const MODE_GIVE_LOCAL := "give_local"     # USE THIS PHONE'S LIBRARY ON THE PC
const MODE_COMBINE := "combine"           # COMBINE BOTH (three-way with an empty base)
const MODES := [MODE_TAKE_REMOTE, MODE_GIVE_LOCAL, MODE_COMBINE]


static func shas(manifest: Dictionary) -> Dictionary:
	var out := {}
	for p in manifest:
		var v = manifest[p]
		out[p] = str(v.get("sha256", "")) if v is Dictionary else str(v)
	return out


## The action for one path (sha "" = absent).
static func decide(b: String, l: String, r: String) -> String:
	if l == b and r == b:
		return ""
	if l == b:
		return "delete_local" if r.is_empty() else "download"
	if r == b:
		return "delete_remote" if l.is_empty() else "upload"
	# both differ from base
	if l == r:
		return "" if l.is_empty() else "record"
	if l.is_empty():
		return "download"   # an edit beats a delete
	if r.is_empty():
		return "upload"     # an edit beats a delete
	return "conflict"


## First-sync action for one path in the take_remote / give_local modes.
static func decide_first(mode: String, l: String, r: String) -> String:
	if l == r:
		return "" if l.is_empty() else "record"
	if mode == MODE_TAKE_REMOTE:
		return "delete_local" if r.is_empty() else "download"
	return "delete_remote" if l.is_empty() else "upload"


## base: {path: sha} (ignored in the first-sync modes; combine = empty base).
static func plan(base: Dictionary, local: Dictionary, remote: Dictionary, mode: String = MODE_NORMAL) -> Dictionary:
	var L := shas(local)
	var R := shas(remote)
	var B: Dictionary = {} if mode in MODES else shas(base)
	var paths := {}
	for p in L: paths[p] = true
	for p in R: paths[p] = true
	for p in B: paths[p] = true
	var keys: Array = paths.keys()
	keys.sort()
	var actions: Array = []
	var new_base := {}
	for p in keys:
		var l := str(L.get(p, ""))
		var r := str(R.get(p, ""))
		var b := str(B.get(p, ""))
		var op := decide_first(mode, l, r) if mode in [MODE_TAKE_REMOTE, MODE_GIVE_LOCAL] else decide(b, l, r)
		match op:
			"download":
				new_base[p] = r
			"upload", "record":
				new_base[p] = l
			"":
				if not l.is_empty() and l == r:
					new_base[p] = l
		if not op.is_empty():
			actions.append({"op": op, "path": p, "local": l, "remote": r, "base": b})
	return {"actions": actions, "base": new_base}


## Totals for a report: {download: n, upload: n, ...}
static func count(actions: Array) -> Dictionary:
	var c := {}
	for a in actions:
		c[a.op] = int(c.get(a.op, 0)) + 1
	return c
