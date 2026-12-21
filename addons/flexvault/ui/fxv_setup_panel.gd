@tool
class_name FxvSetupPanel
extends VBoxContainer

## Shown in the FlexVault dock when the Godot project is not inside an fxv workspace. Signs in
## to the FlexVault broker, then connects the project folder to a broker repository (existing or
## new) or makes it a local-only workspace, all through the fxv CLI.

## Emitted after `fxv init` creates the workspace, so the dock can switch to its normal view.
signal workspace_created()

var _intro_label: Label
var _account_label: Label
var _sign_in_btn: Button
var _tenant_option: OptionButton
var _repo_option: OptionButton
var _refresh_btn: Button
var _connect_btn: Button
var _new_repo_edit: LineEdit
var _admin_user_edit: LineEdit
var _create_btn: Button
var _local_btn: Button
var _status_label: Label

var _broker_url: String = ""
var _signed_in: bool = false
var _tenants: Array = []
var _repos: Array = []
var _busy: bool = false


func _ready() -> void:
	_build_ui()
	_update_buttons()


## Called by the dock each time the panel becomes visible.
func activate() -> void:
	if _busy:
		return
	if not FxvRunner.ensure_version_checked():
		_set_status(FxvVersionGuard.get_last_error_message())
		_update_buttons()
		return
	_check_auth()


func _build_ui() -> void:
	_intro_label = Label.new()
	_intro_label.text = "This project is not in a FlexVault workspace. Connect it to a repository on your FlexVault server, or keep it local-only."
	_intro_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(_intro_label)

	var account_row := HBoxContainer.new()
	add_child(account_row)
	_account_label = Label.new()
	_account_label.text = "Account: checking..."
	_account_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	account_row.add_child(_account_label)
	_sign_in_btn = Button.new()
	_sign_in_btn.text = "Sign In with Browser"
	_sign_in_btn.pressed.connect(_on_sign_in_pressed)
	account_row.add_child(_sign_in_btn)

	var grid := GridContainer.new()
	grid.columns = 2
	add_child(grid)

	grid.add_child(_label("Organization"))
	_tenant_option = OptionButton.new()
	_tenant_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_tenant_option.item_selected.connect(func(_i: int) -> void: _load_repos())
	grid.add_child(_tenant_option)

	grid.add_child(_label("Repository"))
	var repo_row := HBoxContainer.new()
	repo_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_child(repo_row)
	_repo_option = OptionButton.new()
	_repo_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	repo_row.add_child(_repo_option)
	_refresh_btn = Button.new()
	_refresh_btn.text = "Refresh"
	_refresh_btn.pressed.connect(_load_tenants)
	repo_row.add_child(_refresh_btn)
	_connect_btn = Button.new()
	_connect_btn.text = "Connect Project"
	_connect_btn.tooltip_text = "Create a workspace for this project folder attached to the selected repository."
	_connect_btn.pressed.connect(_on_connect_pressed)
	repo_row.add_child(_connect_btn)

	grid.add_child(_label("New repository"))
	var new_row := HBoxContainer.new()
	new_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_child(new_row)
	_new_repo_edit = LineEdit.new()
	_new_repo_edit.placeholder_text = "Repository name"
	_new_repo_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_new_repo_edit.text_changed.connect(func(_t: String) -> void: _update_buttons())
	new_row.add_child(_new_repo_edit)
	_admin_user_edit = LineEdit.new()
	_admin_user_edit.placeholder_text = "Your username"
	_admin_user_edit.tooltip_text = "Your username in the new repository. You become its admin."
	_admin_user_edit.custom_minimum_size = Vector2(120, 0)
	_admin_user_edit.text_changed.connect(func(_t: String) -> void: _update_buttons())
	new_row.add_child(_admin_user_edit)
	_create_btn = Button.new()
	_create_btn.text = "Create and Connect"
	_create_btn.tooltip_text = "Create the repository in the selected organization, then create a workspace for this project folder."
	_create_btn.pressed.connect(_on_create_pressed)
	new_row.add_child(_create_btn)

	var local_row := HBoxContainer.new()
	add_child(local_row)
	_local_btn = Button.new()
	_local_btn.text = "Create Local-Only Workspace"
	_local_btn.tooltip_text = "Track this project on this computer only, with no server. No sign-in needed."
	_local_btn.pressed.connect(_on_local_pressed)
	local_row.add_child(_local_btn)

	_status_label = Label.new()
	_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(_status_label)


static func _label(text: String) -> Label:
	var l := Label.new()
	l.text = text
	return l


func _set_status(text: String) -> void:
	_status_label.text = text


func _set_busy(busy: bool) -> void:
	_busy = busy
	_update_buttons()


func _update_buttons() -> void:
	if _sign_in_btn == null:
		return
	var has_tenant := _selected_tenant_slug() != ""
	_sign_in_btn.disabled = _busy
	_sign_in_btn.text = "Switch Account" if _signed_in else "Sign In with Browser"
	_tenant_option.disabled = _busy or not _signed_in or _tenants.is_empty()
	_repo_option.disabled = _busy or not _signed_in or _repos.is_empty()
	_refresh_btn.disabled = _busy or not _signed_in
	_connect_btn.disabled = _busy or not _signed_in or _selected_repo_uri() == ""
	_create_btn.disabled = _busy or not _signed_in or not has_tenant \
		or _new_repo_edit.text.strip_edges().is_empty() or _admin_user_edit.text.strip_edges().is_empty()
	_local_btn.disabled = _busy


func _project_dir() -> String:
	return FxvSettings.get_project_root().replace("\\", "/")


func _selected_tenant_slug() -> String:
	var idx := _tenant_option.selected if _tenant_option != null else -1
	if idx < 0 or idx >= _tenants.size():
		return ""
	return str(_tenants[idx].get("slug", ""))


func _selected_repo_uri() -> String:
	var idx := _repo_option.selected if _repo_option != null else -1
	if idx < 0 or idx >= _repos.size():
		return ""
	return str(_repos[idx].get("uri", ""))


func _check_auth() -> void:
	_set_busy(true)
	_account_label.text = "Account: checking..."
	FxvRunner.auth_status_async(func(res: FxvRunner.FxvResult) -> void:
		_set_busy(false)
		if not is_inside_tree():
			return
		var payload: Dictionary = res.data if res.success and res.data is Dictionary else {}
		_broker_url = str(payload.get("broker", ""))
		_signed_in = bool(payload.get("authenticated", false))
		if _signed_in:
			var who := str(payload.get("email", ""))
			_account_label.text = "Account: %s" % (who if not who.is_empty() else "signed in")
			_load_tenants()
		else:
			_account_label.text = "Account: not signed in"
			_tenants.clear()
			_repos.clear()
			_tenant_option.clear()
			_repo_option.clear()
			if not res.success and not res.error_message.is_empty():
				_set_status(res.error_message)
		_update_buttons()
	, _project_dir())


func _on_sign_in_pressed() -> void:
	_set_busy(true)
	_set_status("Finish signing in in your browser...")
	FxvRunner.broker_login_async(func(res: FxvRunner.FxvResult) -> void:
		_set_busy(false)
		if not is_inside_tree():
			return
		if res.success:
			FxvStateCache.get_instance().clear_broker_sign_in()
			_set_status("Signed in.")
			_check_auth()
		else:
			_set_status("Sign-in failed: %s" % _reason(res))
	)


func _load_tenants() -> void:
	_set_busy(true)
	FxvRunner.tenant_list_async(func(res: FxvRunner.FxvResult) -> void:
		_set_busy(false)
		if not is_inside_tree():
			return
		_tenants.clear()
		_tenant_option.clear()
		if res.success and res.data is Dictionary:
			for t in res.data.get("tenants", []):
				if t is Dictionary:
					_tenants.append(t)
					var name := str(t.get("name", ""))
					var slug := str(t.get("slug", ""))
					_tenant_option.add_item(name if not name.is_empty() else slug)
		elif _handle_auth_failure(res):
			return
		else:
			_set_status("Could not list organizations: %s" % _reason(res))
		if _tenants.is_empty():
			_repos.clear()
			_repo_option.clear()
			_update_buttons()
		else:
			_tenant_option.select(0)
			_load_repos()
	, _project_dir())


func _load_repos() -> void:
	var slug := _selected_tenant_slug()
	if slug.is_empty():
		return
	_set_busy(true)
	FxvRunner.repo_list_async(slug, func(res: FxvRunner.FxvResult) -> void:
		_set_busy(false)
		if not is_inside_tree():
			return
		_repos.clear()
		_repo_option.clear()
		if res.success and res.data is Dictionary:
			var payload: Dictionary = res.data
			if not str(payload.get("broker", "")).is_empty():
				_broker_url = str(payload.get("broker", ""))
			for r in payload.get("repos", []):
				if r is Dictionary:
					_repos.append(r)
					_repo_option.add_item(str(r.get("name", r.get("uri", ""))))
			if _repos.is_empty():
				_set_status("No repositories in this organization yet. Create one below.")
			else:
				_set_status("")
		elif not _handle_auth_failure(res):
			_set_status("Could not list repositories: %s" % _reason(res))
		_update_buttons()
	, _project_dir())


func _on_connect_pressed() -> void:
	var uri := _selected_repo_uri()
	if uri.is_empty():
		return
	_init_workspace(uri)


func _on_create_pressed() -> void:
	var slug := _selected_tenant_slug()
	var name := _new_repo_edit.text.strip_edges()
	var admin := _admin_user_edit.text.strip_edges()
	if slug.is_empty() or name.is_empty() or admin.is_empty():
		return
	var uri := FxvRunner.build_broker_repo_uri(_broker_url, slug, name)
	_set_busy(true)
	_set_status("Creating %s..." % uri)
	FxvRunner.repo_new_async(uri, admin, func(res: FxvRunner.FxvResult) -> void:
		_set_busy(false)
		if not is_inside_tree():
			return
		if res.success:
			_init_workspace(uri)
		elif not _handle_auth_failure(res):
			_set_status("Could not create the repository: %s" % _reason(res))
	, _project_dir())


func _on_local_pressed() -> void:
	_init_workspace("")


func _init_workspace(uri: String) -> void:
	var target := _project_dir()
	_set_busy(true)
	_set_status("Creating workspace in %s..." % target)
	FxvRunner.init_workspace_async(uri, target, func(res: FxvRunner.FxvResult) -> void:
		_set_busy(false)
		if not is_inside_tree():
			return
		if res.success:
			_set_status("Workspace created.")
			print("[FlexVault] Created workspace in %s%s." % [target, (" for " + uri) if not uri.is_empty() else " (local-only)"])
			FxvSettings.invalidate_repo_root()
			FxvIgnoreChecker.ensure_default_ignores()
			workspace_created.emit()
		elif res.exit_code == FxvRunner.EXIT_REMOTE_REPOSITORY_NOT_FOUND:
			_set_status("No repository exists at %s. Create it first, then connect again." % uri)
		elif not _handle_auth_failure(res):
			_set_status("Could not create the workspace: %s" % _reason(res))
			push_error("[FlexVault] fxv init failed: " + res.error_message)
	)


## Exit 95 here means the stored session expired since the last check: show the sign-in button.
func _handle_auth_failure(res: FxvRunner.FxvResult) -> bool:
	if not res.is_auth_required():
		return false
	_signed_in = false
	_account_label.text = "Account: sign-in expired"
	_set_status("Your FlexVault session expired. Sign in again.")
	_update_buttons()
	return true


static func _reason(res: FxvRunner.FxvResult) -> String:
	return res.error_message if not res.error_message.is_empty() else "unknown error"
