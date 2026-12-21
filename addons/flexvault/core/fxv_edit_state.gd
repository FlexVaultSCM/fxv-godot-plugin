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
## Repo-relative path -> Array[FxvDto.EditEntry] for edits at that exact path.
var _by_path: Dictionary = {}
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
	_by_path.clear()
	_warned.clear()
	edits_changed.emit()


## Edits by other workspaces at exactly `repo_path`.
func get_editors(repo_path: String) -> Array:
	return _by_path.get(_norm(repo_path), [])


## Repo-relative paths that others are editing, sorted.
func get_edited_paths() -> Array:
	var keys := _by_path.keys()
	keys.sort()
	return keys


func apply_payload(payload: FxvDto.EditsPayload) -> void:
	_shared = payload.shared
	_by_path.clear()
	for e in payload.entries:
		if e.kind != "at" or e.path.is_empty():
			continue
		var key := _norm(e.path)
		if not _by_path.has(key):
			_by_path[key] = []
		_by_path[key].append(e)
	edits_changed.emit()


## Re-reads the edit state stored by the last fetch. No network, so it is cheap to call after
## each fetch or status refresh.
func refresh() -> void:
	if _refreshing or FxvSettings.get_edit_warnings_mode() == FxvSettings.EDIT_WARNINGS_OFF:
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
	if not should_warn_for(repo_path, FxvSettings.get_edit_warnings_mode()):
		return false
	var editors := get_editors(repo_path)
	if editors.is_empty():
		return false
	var ids: Array = []
	for e in editors:
		ids.append(e.workspace_id)
	ids.sort()
	var key := _norm(repo_path) + "|" + ",".join(ids)
	if _warned.has(key):
		return false
	_warned[key] = true
	push_warning("[FlexVault] %s is also being edited by %s. Coordinate before changing it, since it may not merge cleanly." % [
		repo_path, describe_editors(editors)])
	return true


static func _norm(p: String) -> String:
	return p.replace("\\", "/").trim_prefix("/")
