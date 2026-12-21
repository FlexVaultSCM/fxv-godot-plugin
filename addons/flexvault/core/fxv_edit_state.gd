@tool
class_name FxvEditState
extends RefCounted

## Which files other workspaces are editing, from `fxv edits`, and the warnings the plugin shows
## for them. fxv publishes a workspace's edits when it snapshots, publishes or syncs; edits that
## are only on disk are not visible to others. Advisory only: nothing here blocks editing.

signal edits_changed()

static var _instance: FxvEditState = null


static func get_instance() -> FxvEditState:
	if _instance == null:
		_instance = FxvEditState.new()
	return _instance


## Extensions whose files merge cleanly as text. Everything else (scenes, resources, images,
## audio, models, fonts, ...) is treated as hard to merge. .tscn and .tres are text, but they
## reference sub-resources by generated IDs, so two people editing one usually conflict.
const MERGEABLE_EXTENSIONS: Array[String] = [
	"gd", "gdshader", "gdshaderinc", "cs", "cpp", "h", "hpp", "c", "py", "lua",
	"json", "cfg", "ini", "txt", "md", "csv", "xml", "yml", "yaml", "toml",
	"import", "uid", "gitignore", "fxvignore", "glsl", "shader",
]

var _shared: bool = false
## Normalized path key -> {"path": repo path as reported, "entries": Array[FxvDto.EditEntry]}
## for edits at that exact path.
var _by_path: Dictionary = {}
## Same shape, for folders another workspace changed as one unit (change "subtree"). They cover
## every file inside.
var _subtrees: Dictionary = {}
## Paths already warned about, keyed by path + editor workspaces, so a new editor warns again.
var _warned: Dictionary = {}
var _refreshing: bool = false


static func is_hard_to_merge(path: String) -> bool:
	var ext := path.get_extension().to_lower()
	if ext.is_empty():
		ext = path.get_file().trim_prefix(".").to_lower()
	return not MERGEABLE_EXTENSIONS.has(ext)


## Whether `path` gets a warning under `mode` (FxvSettings.EDIT_WARNINGS_*).
static func should_warn_for(path: String, mode: int) -> bool:
	match mode:
		FxvSettings.EDIT_WARNINGS_ALL:
			return true
		FxvSettings.EDIT_WARNINGS_HARD_TO_MERGE:
			return is_hard_to_merge(path)
		_:
			return false


static func describe_editors(entries: Array) -> String:
	var names: Array = []
	for e in entries:
		var d: String = e.describe()
		if not names.has(d):
			names.append(d)
	return ", ".join(names)


func is_shared() -> bool:
	return _shared


func clear() -> void:
	_shared = false
	var had_data := not _by_path.is_empty() or not _subtrees.is_empty()
	_by_path.clear()
	_subtrees.clear()
	_warned.clear()
	if had_data:
		edits_changed.emit()


## Edits by other workspaces at `repo_path` or at a folder containing it, ignoring the setting.
func get_editors(repo_path: String) -> Array:
	var key := _key(repo_path)
	var out: Array = []
	if _by_path.has(key):
		out.append_array(_by_path[key].entries)
	for dir in _subtrees:
		if key == dir or key.begins_with(dir + "/"):
			out.append_array(_subtrees[dir].entries)
	return out


## Like get_editors, but empty when the Edit Warnings setting (or `mode`, if given) doesn't
## cover `repo_path`.
func get_flagged_editors(repo_path: String, mode: int = -1) -> Array:
	if mode < 0:
		mode = FxvSettings.get_edit_warnings_mode()
	if not should_warn_for(repo_path, mode):
		return []
	return get_editors(repo_path)


## Paths others are editing that the setting covers, sorted. Folders changed as one unit end
## with "/" and are listed under every mode but Off, since they can hold any kind of file.
func get_edited_paths(mode: int = -1) -> Array:
	if mode < 0:
		mode = FxvSettings.get_edit_warnings_mode()
	var out: Array = []
	for k in _by_path:
		var p: String = _by_path[k].path
		if should_warn_for(p, mode):
			out.append(p)
	if mode != FxvSettings.EDIT_WARNINGS_OFF:
		for k in _subtrees:
			out.append(_subtrees[k].path + "/")
	out.sort()
	return out


func apply_payload(payload: FxvDto.EditsPayload) -> void:
	_shared = payload.shared
	_by_path.clear()
	_subtrees.clear()
	for e in payload.entries:
		if e.kind != "at" or e.path.is_empty():
			continue
		var target := _subtrees if e.change == "subtree" else _by_path
		var key := _key(e.path)
		if not target.has(key):
			target[key] = {"path": _norm(e.path), "entries": []}
		target[key].entries.append(e)
	edits_changed.emit()


## Re-reads the edit state stored by the last fetch. No network, so it is cheap to call after
## each fetch or status refresh.
func refresh() -> void:
	if FxvSettings.get_edit_warnings_mode() == FxvSettings.EDIT_WARNINGS_OFF:
		clear()
		return
	if _refreshing:
		return
	if not FxvSettings.is_in_flexvault_repository():
		return
	_refreshing = true
	FxvRunner.edits_async([], true, func(res: FxvRunner.FxvResult) -> void:
		_refreshing = false
		if res.success and res.data is FxvDto.EditsPayload:
			apply_payload(res.data)
		# Failures are not worth a warning: edit state is advisory and the next fetch retries.
	)


## Shows a one-time warning if another workspace is editing `repo_path` and the setting asks
## for one. Returns true when a warning was shown.
func warn_if_edited(repo_path: String) -> bool:
	var editors := get_flagged_editors(repo_path)
	if editors.is_empty():
		return false
	var ids: Array = []
	for e in editors:
		ids.append(e.workspace_id)
	ids.sort()
	var key := _key(repo_path) + "|" + ",".join(ids)
	if _warned.has(key):
		return false
	_warned[key] = true
	push_warning("[FlexVault] %s is also being edited by %s. Coordinate before changing it, since it may not merge cleanly." % [
		repo_path, describe_editors(editors)])
	return true


static func _norm(p: String) -> String:
	return p.replace("\\", "/").trim_prefix("/").trim_suffix("/")


## Lookup key. Windows file systems ignore case, so match the state cache and ignore it there too.
static func _key(p: String) -> String:
	var n := _norm(p)
	return n.to_lower() if OS.get_name() == "Windows" else n
