@tool
class_name FxvStateCache
extends RefCounted

## Caches workspace status, path-to-status mappings, and emits update signals.

signal state_changed()

static var _instance: FxvStateCache = null

static func get_instance() -> FxvStateCache:
	if _instance == null:
		_instance = FxvStateCache.new()
	return _instance

var _path_to_status: Dictionary = {}
var _changed_files: Array[FxvDto.FileStatusItem] = []
var _workspace_changes: Array[FxvDto.FileStatusItem] = []
var _unpublished_changes: Array[FxvDto.FileStatusItem] = []
var _latest_status: FxvDto.StatusPayload = null
var _is_refreshing: bool = false
var _last_refresh_ok: bool = false
var _last_refresh_time: float = 0.0
## Set when status reports a missing or expired broker sign-in, or any fxv call exits 95.
## Cleared by a successful sign-in or a status that reports a valid session.
var _broker_sign_in_required: bool = false
## Logged once per sign-in-required episode so the periodic fetch and status polls don't
## repeat the same warning every few seconds.
var _sign_in_warning_logged: bool = false

static func _normalize_cache_key(p: String) -> String:
	var norm := FxvMetaHelper.normalize_separators(p)
	if OS.get_name() == "Windows":
		return norm.to_lower()
	return norm

func clear() -> void:
	_latest_status = null
	_broker_sign_in_required = false
	_sign_in_warning_logged = false
	_path_to_status.clear()
	_changed_files.clear()
	_workspace_changes.clear()
	_unpublished_changes.clear()

func is_refreshing() -> bool:
	return _is_refreshing

func needs_broker_sign_in() -> bool:
	return _broker_sign_in_required


## Records a failed fxv call that exited 95 (or reported a not_authenticated/token_expired
## broker error). Returns true if the result was an auth failure.
func note_auth_failure(res: FxvRunner.FxvResult) -> bool:
	if res == null or res.success or not res.is_auth_required():
		return false
	_set_sign_in_required(true, res.error_message)
	return true


## Call after a successful `fxv login` so the prompt goes away before the next status poll.
func clear_broker_sign_in() -> void:
	_set_sign_in_required(false, "")


func _set_sign_in_required(required: bool, detail: String) -> void:
	var changed := required != _broker_sign_in_required
	_broker_sign_in_required = required
	if required and not _sign_in_warning_logged:
		_sign_in_warning_logged = true
		var msg := "Broker sign-in required. Click 'Sign In' in the FlexVault panel."
		if not detail.is_empty():
			msg = "%s (%s)" % [msg, detail]
		push_warning("[FlexVault] " + msg)
	elif not required:
		_sign_in_warning_logged = false
	if changed:
		state_changed.emit()


func get_latest_status() -> FxvDto.StatusPayload:
	return _latest_status

func get_status_by_path(path: String) -> FxvDto.FileStatusItem:
	if path.is_empty():
		return null
	var repo_root := FxvSettings.get_repository_root()
	var proj_root := FxvSettings.get_project_root()
	var rel := _normalize_cache_key(FxvMetaHelper.to_repo_relative_path(path, repo_root, proj_root))
	return _path_to_status.get(rel, null)


func get_changed_files() -> Array[FxvDto.FileStatusItem]:
	return _changed_files.duplicate()

func get_workspace_changes() -> Array[FxvDto.FileStatusItem]:
	return _workspace_changes.duplicate()

func get_unpublished_changes() -> Array[FxvDto.FileStatusItem]:
	return _unpublished_changes.duplicate()

func has_conflicts() -> bool:
	for f in _changed_files:
		if f.is_conflicted:
			return true
	return false

func get_conflicted_files() -> Array[FxvDto.FileStatusItem]:
	var conflicts: Array[FxvDto.FileStatusItem] = []
	for f in _changed_files:
		if f.is_conflicted:
			conflicts.append(f)
	return conflicts

func has_pending_changes(path: String) -> bool:
	var item := get_status_by_path(path)
	if item != null and (item.needs_snapshot or item.is_conflicted):
		return true

	var companion := FxvMetaHelper.get_companion_import_path(path)
	var comp_item := get_status_by_path(companion)
	if comp_item != null and (comp_item.needs_snapshot or comp_item.is_conflicted):
		return true

	return false

func refresh(skip_remote_update: bool = false, skip_scan: bool = false) -> void:
	if not FxvSettings.is_in_flexvault_repository():
		return

	if _is_refreshing:
		return

	_is_refreshing = true

	FxvRunner.get_status_async(_on_refresh_complete, skip_remote_update, skip_scan)


## Whether the most recent status refresh succeeded.
func last_refresh_succeeded() -> bool:
	return _last_refresh_ok


func _on_refresh_complete(res: FxvRunner.FxvResult) -> void:
	_is_refreshing = false
	_last_refresh_ok = res.success
	_last_refresh_time = Time.get_ticks_msec() / 1000.0

	if res.success and res.data is FxvDto.StatusPayload:
		var status_payload: FxvDto.StatusPayload = res.data
		_apply_status(status_payload)
		if status_payload.is_broker:
			if status_payload.needs_broker_login:
				_set_sign_in_required(true, "")
			elif status_payload.auth_state == "authenticated":
				_set_sign_in_required(false, "")
	elif note_auth_failure(res):
		pass
	else:
		if not res.error_message.is_empty():
			push_warning("[FlexVault] Status refresh failed: " + res.error_message)

	state_changed.emit()

func _apply_status(status: FxvDto.StatusPayload) -> void:
	_latest_status = status
	_path_to_status.clear()
	_changed_files.clear()
	_workspace_changes.clear()
	_unpublished_changes.clear()

	for file in status.files:
		if file == null or file.path.is_empty():
			continue

		var norm_path := _normalize_cache_key(file.path)
		_path_to_status[norm_path] = file

		if file.needs_snapshot or file.is_unpublished or file.is_conflicted:
			_changed_files.append(file)

		if file.needs_snapshot or file.is_conflicted:
			_workspace_changes.append(file)

		if file.is_unpublished:
			_unpublished_changes.append(file)
