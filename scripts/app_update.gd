class_name AppUpdate
extends Node

## Opt-in update check (Settings > ABOUT > UPDATES). One HTTPS request to GitHub's public API asking
## for the latest release of this app's repository. Nothing about the user or their files is sent.
## Releases are tagged "v<major>.<minor>.<patch>"; the running version is application/config/version.

signal checked(latest: String, url: String, newer: bool, error: String)

const API := "https://api.github.com/repos/isaacfloresstudio-coder/%s/releases/latest"
const RELEASES := "https://github.com/isaacfloresstudio-coder/%s/releases/latest"

var repo := ""
var _http: HTTPRequest


static func current_version() -> String:
	return str(ProjectSettings.get_setting("application/config/version", "0.0.0"))


## "v0.10.2" -> [0, 10, 2]. Anything after a "-" (pre-release) is ignored.
static func parts(v: String) -> Array:
	var out := []
	for p in v.strip_edges().trim_prefix("v").trim_prefix("V").split("-")[0].split("."):
		out.append(int(p) if p.is_valid_int() else 0)
	while out.size() < 3:
		out.append(0)
	return out


## True when version a is newer than version b.
static func is_newer(a: String, b: String) -> bool:
	var pa := parts(a)
	var pb := parts(b)
	for i in 3:
		if pa[i] != pb[i]:
			return pa[i] > pb[i]
	return false


func _init(repository: String) -> void:
	repo = repository
	name = "AppUpdate"


func check() -> void:
	if _http != null:
		return
	if not is_inside_tree():   # an HTTPRequest only works inside the scene tree
		await tree_entered
	_http = HTTPRequest.new()
	_http.timeout = 10.0
	add_child(_http)
	_http.request_completed.connect(_done)
	var headers := ["Accept: application/vnd.github+json", "User-Agent: %s/%s" % [repo, current_version()]]
	if _http.request(API % repo, headers) != OK:
		_finish("", "", "could not start the request")


func _done(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	if result != HTTPRequest.RESULT_SUCCESS:
		_finish("", "", "no connection")
		return
	if code == 404:
		_finish("", "", "no releases yet")
		return
	if code != 200:
		_finish("", "", "GitHub answered %d" % code)
		return
	var data = JSON.parse_string(body.get_string_from_utf8())
	if not data is Dictionary or not data.has("tag_name"):
		_finish("", "", "unexpected answer")
		return
	var url := str(data.get("html_url", RELEASES % repo))
	_finish(str(data.tag_name).trim_prefix("v"), url, "")


func _finish(latest: String, url: String, error: String) -> void:
	if _http != null:
		_http.queue_free()
		_http = null
	checked.emit(latest, url, error.is_empty() and is_newer(latest, current_version()), error)
