@tool
class_name FxvSetupPanel
extends ScrollContainer

## Shown in the FlexVault dock when the Godot project is not inside an fxv workspace. Walks the
## user through one step at a time: sign in to the FlexVault broker, pick an organization and a
## repository (or create one), then `fxv init` the project folder. A local-only workspace is
## always available as a secondary option.

## Emitted after `fxv init` creates the workspace, so the dock can switch to its normal view.
signal workspace_created()

const CONTENT_WIDTH := 560
const LABEL_WIDTH := 110

enum Step { CHECKING, CLI_UNSUPPORTED, SIGNED_OUT, SIGNED_IN }

var _step: Step = Step.CHECKING

# Layout
var _subtitle: Label
var _cli_page: VBoxContainer
var _cli_label: Label
var _signed_out_page: VBoxContainer
var _signed_in_page: VBoxContainer
var _local_link: LinkButton

# Signed out
var _sign_in_btn: Button

# Signed in
var _account_label: Label
var _tenant_value: Label
var _tenant_option: OptionButton
var _repo_option: OptionButton
var _repo_empty_label: Label
var _connect_btn: Button
var _create_link: LinkButton
var _create_box: VBoxContainer
var _new_repo_edit: LineEdit
var _uri_preview: Label
var _name_error: Label
var _advanced_link: LinkButton
var _advanced_box: HBoxContainer
var _admin_user_edit: LineEdit
var _create_btn: Button

# Busy and error rows
var _busy_row: HBoxContainer
var _busy_label: Label
var _cancel_btn: Button
var _error_row: HBoxContainer
var _error_label: Label
var _retry_btn: Button

var _file_dialog: EditorFileDialog
var _dots_timer: Timer
var _dots: int = 0
var _busy_text: String = ""

var _broker_url: String = ""
var _email: String = ""
var _tenants: Array = []
var _repos: Array = []
var _busy: bool = false
## Bumped for every operation; a callback whose id no longer matches was cancelled.
var _op_id: int = 0
var _retry_action: Callable


func _ready() -> void:
	_build_ui()
	_show_step(Step.CHECKING)


## Called by the dock each time the panel becomes visible.
func activate() -> void:
	if _busy:
		return
	_clear_error()
	var ok := FxvRunner.ensure_version_checked()
	if not ok:
		_show_cli_problem(_cli_missing_text())
		return
	_check_auth()


# ---------------------------------------------------------------- UI construction

func _build_ui() -> void:
	horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED

	var outer := MarginContainer.new()
	outer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for side in ["left", "right", "top", "bottom"]:
		outer.add_theme_constant_override("margin_" + side, 12)
	add_child(outer)

	var center := HBoxContainer.new()
	center.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	center.alignment = BoxContainer.ALIGNMENT_CENTER
	outer.add_child(center)

	var content := VBoxContainer.new()
	content.custom_minimum_size = Vector2(CONTENT_WIDTH, 0)
	content.add_theme_constant_override("separation", 10)
	center.add_child(content)

	var title := Label.new()
	title.text = "Connect this project to FlexVault"
	title.add_theme_font_size_override("font_size", 18)
	content.add_child(title)

	_subtitle = Label.new()
	_subtitle.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_subtitle.modulate = Color(1, 1, 1, 0.65)
	content.add_child(_subtitle)

	_build_cli_page(content)
	_build_signed_out_page(content)
	_build_signed_in_page(content)
	_build_status_rows(content)

	content.add_child(HSeparator.new())
	_local_link = LinkButton.new()
	_local_link.text = "Keep this project local-only (no server)"
	_local_link.tooltip_text = "Track changes on this computer only. No sign-in needed. You can connect it to a server later."
	_local_link.underline = LinkButton.UNDERLINE_MODE_ON_HOVER
	_local_link.pressed.connect(_on_local_pressed)
	content.add_child(_local_link)

	_file_dialog = EditorFileDialog.new()
	_file_dialog.file_mode = EditorFileDialog.FILE_MODE_OPEN_FILE
	_file_dialog.access = EditorFileDialog.ACCESS_FILESYSTEM
	_file_dialog.title = "Choose the fxv executable"
	_file_dialog.file_selected.connect(_on_binary_chosen)
	add_child(_file_dialog)

	_dots_timer = Timer.new()
	_dots_timer.wait_time = 0.4
	_dots_timer.timeout.connect(_on_dots_tick)
	add_child(_dots_timer)


func _build_cli_page(parent: Control) -> void:
	_cli_page = VBoxContainer.new()
	parent.add_child(_cli_page)
	_cli_label = Label.new()
	_cli_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_cli_label.add_theme_color_override("font_color", _warning_color())
	_cli_page.add_child(_cli_label)
	var row := HBoxContainer.new()
	_cli_page.add_child(row)
	var choose := _primary_button("Choose fxv Executable...")
	choose.pressed.connect(func() -> void: _file_dialog.popup_file_dialog())
	row.add_child(choose)
	var recheck := Button.new()
	recheck.text = "Check Again"
	recheck.flat = true
	recheck.pressed.connect(func() -> void:
		FxvVersionGuard.reset_cached_version()
		activate())
	row.add_child(recheck)


func _build_signed_out_page(parent: Control) -> void:
	_signed_out_page = VBoxContainer.new()
	parent.add_child(_signed_out_page)
	_sign_in_btn = _primary_button("Sign In with Browser")
	_sign_in_btn.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_sign_in_btn.pressed.connect(_on_sign_in_pressed)
	_signed_out_page.add_child(_sign_in_btn)


func _build_signed_in_page(parent: Control) -> void:
	_signed_in_page = VBoxContainer.new()
	_signed_in_page.add_theme_constant_override("separation", 8)
	parent.add_child(_signed_in_page)

	var account_row := HBoxContainer.new()
	_signed_in_page.add_child(account_row)
	_account_label = Label.new()
	_account_label.modulate = Color(1, 1, 1, 0.65)
	account_row.add_child(_account_label)
	var switch_link := LinkButton.new()
	switch_link.text = "Switch account"
	switch_link.underline = LinkButton.UNDERLINE_MODE_ON_HOVER
	switch_link.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	switch_link.pressed.connect(_on_sign_in_pressed)
	account_row.add_child(switch_link)

	var tenant_row := _field_row("Organization")
	_signed_in_page.add_child(tenant_row)
	_tenant_value = Label.new()
	tenant_row.add_child(_tenant_value)
	_tenant_option = OptionButton.new()
	_tenant_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_tenant_option.item_selected.connect(func(_i: int) -> void: _load_repos())
	tenant_row.add_child(_tenant_option)

	var repo_row := _field_row("Repository")
	_signed_in_page.add_child(repo_row)
	_repo_option = OptionButton.new()
	_repo_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_repo_option.item_selected.connect(func(_i: int) -> void: _refresh_controls())
	repo_row.add_child(_repo_option)
	var refresh := Button.new()
	refresh.flat = true
	refresh.text = "Refresh"
	refresh.tooltip_text = "Reload organizations and repositories"
	refresh.pressed.connect(_load_tenants)
	repo_row.add_child(refresh)

	_repo_empty_label = Label.new()
	_repo_empty_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_repo_empty_label.modulate = Color(1, 1, 1, 0.65)
	_signed_in_page.add_child(_indented(_repo_empty_label))

	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 16)
	_signed_in_page.add_child(_indented(actions))
	_connect_btn = _primary_button("Connect")
	_connect_btn.tooltip_text = "Create a workspace in this project folder attached to the selected repository."
	_connect_btn.pressed.connect(_on_connect_pressed)
	actions.add_child(_connect_btn)
	_create_link = LinkButton.new()
	_create_link.text = "Create a new repository"
	_create_link.underline = LinkButton.UNDERLINE_MODE_ON_HOVER
	_create_link.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_create_link.pressed.connect(func() -> void: _set_create_open(true))
	actions.add_child(_create_link)

	_create_box = VBoxContainer.new()
	_create_box.visible = false
	_signed_in_page.add_child(_create_box)

	var name_row := _field_row("New repository")
	_create_box.add_child(name_row)
	_new_repo_edit = LineEdit.new()
	_new_repo_edit.placeholder_text = "my-game"
	_new_repo_edit.max_length = 64
	_new_repo_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_new_repo_edit.text_changed.connect(func(_t: String) -> void: _refresh_controls())
	_new_repo_edit.text_submitted.connect(func(_t: String) -> void:
		if not _create_btn.disabled:
			_on_create_pressed())
	name_row.add_child(_new_repo_edit)

	_uri_preview = Label.new()
	_uri_preview.modulate = Color(1, 1, 1, 0.55)
	_uri_preview.clip_text = true
	_create_box.add_child(_indented(_uri_preview))
	_name_error = Label.new()
	_name_error.add_theme_color_override("font_color", _warning_color())
	_create_box.add_child(_indented(_name_error))

	_advanced_link = LinkButton.new()
	_advanced_link.text = "Advanced"
	_advanced_link.underline = LinkButton.UNDERLINE_MODE_ON_HOVER
	_advanced_link.pressed.connect(func() -> void:
		_advanced_box.visible = not _advanced_box.visible
		_advanced_link.text = "Hide advanced" if _advanced_box.visible else "Advanced")
	_create_box.add_child(_indented(_advanced_link))

	_advanced_box = _field_row("Your username")
	_advanced_box.visible = false
	_create_box.add_child(_advanced_box)
	_admin_user_edit = LineEdit.new()
	_admin_user_edit.tooltip_text = "Your username in the new repository. You become its admin."
	_admin_user_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_admin_user_edit.text_changed.connect(func(_t: String) -> void: _refresh_controls())
	_advanced_box.add_child(_admin_user_edit)

	var create_actions := HBoxContainer.new()
	create_actions.add_theme_constant_override("separation", 16)
	_create_box.add_child(_indented(create_actions))
	_create_btn = _primary_button("Create and Connect")
	_create_btn.pressed.connect(_on_create_pressed)
	create_actions.add_child(_create_btn)
	var cancel_create := LinkButton.new()
	cancel_create.text = "Cancel"
	cancel_create.underline = LinkButton.UNDERLINE_MODE_ON_HOVER
	cancel_create.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	cancel_create.pressed.connect(func() -> void: _set_create_open(false))
	create_actions.add_child(cancel_create)


func _build_status_rows(parent: Control) -> void:
	_busy_row = HBoxContainer.new()
	_busy_row.visible = false
	parent.add_child(_busy_row)
	_busy_label = Label.new()
	_busy_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_busy_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_busy_row.add_child(_busy_label)
	_cancel_btn = Button.new()
	_cancel_btn.text = "Cancel"
	_cancel_btn.flat = true
	_cancel_btn.pressed.connect(_on_cancel_pressed)
	_busy_row.add_child(_cancel_btn)

	_error_row = HBoxContainer.new()
	_error_row.visible = false
	parent.add_child(_error_row)
	_error_label = Label.new()
	_error_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_error_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_error_label.add_theme_color_override("font_color", _warning_color())
	_error_row.add_child(_error_label)
	_retry_btn = Button.new()
	_retry_btn.text = "Retry"
	_retry_btn.flat = true
	_retry_btn.pressed.connect(func() -> void:
		var action := _retry_action
		_clear_error()
		if action.is_valid():
			action.call())
	_error_row.add_child(_retry_btn)


func _field_row(label_text: String) -> HBoxContainer:
	var row := HBoxContainer.new()
	var l := Label.new()
	l.text = label_text
	l.custom_minimum_size = Vector2(LABEL_WIDTH, 0)
	row.add_child(l)
	return row


func _indented(control: Control) -> HBoxContainer:
	var row := HBoxContainer.new()
	var spacer := Control.new()
	spacer.custom_minimum_size = Vector2(LABEL_WIDTH, 0)
	row.add_child(spacer)
	control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(control)
	return row


func _primary_button(text: String) -> Button:
	return make_primary_button(text)


## An accent-colored button for the main action of a page or dialog.
static func make_primary_button(text: String) -> Button:
	var b := Button.new()
	b.text = text
	b.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	b.custom_minimum_size = Vector2(0, 30)
	var accent := accent_color()
	for state in ["normal", "hover", "pressed", "disabled"]:
		var sb := StyleBoxFlat.new()
		match state:
			"hover": sb.bg_color = accent.lightened(0.12)
			"pressed": sb.bg_color = accent.darkened(0.15)
			"disabled": sb.bg_color = accent.darkened(0.55)
			_: sb.bg_color = accent
		sb.set_corner_radius_all(4)
		sb.content_margin_left = 14
		sb.content_margin_right = 14
		b.add_theme_stylebox_override(state, sb)
	for color_name in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
		b.add_theme_color_override(color_name, Color.WHITE)
	return b


static func _editor_theme() -> Theme:
	return EditorInterface.get_editor_theme() if Engine.is_editor_hint() else null


static func accent_color() -> Color:
	var t := _editor_theme()
	if t != null and t.has_color("accent_color", "Editor"):
		return t.get_color("accent_color", "Editor")
	return Color(0.27, 0.53, 0.87)


func _warning_color() -> Color:
	var t := _editor_theme()
	if t != null and t.has_color("warning_color", "Editor"):
		return t.get_color("warning_color", "Editor")
	return Color(1.0, 0.8, 0.4)


# ---------------------------------------------------------------- State and rendering

func _show_step(step: Step) -> void:
	_step = step
	_cli_page.visible = step == Step.CLI_UNSUPPORTED
	_signed_out_page.visible = step == Step.SIGNED_OUT
	_signed_in_page.visible = step == Step.SIGNED_IN
	match step:
		Step.CLI_UNSUPPORTED:
			_subtitle.text = "Setting up this project needs a supported fxv command line tool."
		Step.SIGNED_IN:
			_subtitle.text = "Choose the repository this project belongs to."
		_:
			_subtitle.text = "This project folder is not tracked yet. Sign in to connect it to a repository on your FlexVault server."
	_refresh_controls()


func _show_cli_problem(text: String) -> void:
	_cli_label.text = text
	_show_step(Step.CLI_UNSUPPORTED)


func _cli_missing_text() -> String:
	var err := FxvVersionGuard.get_last_error_message()
	if err.is_empty():
		err = "The fxv command line tool could not be run."
	return err + " Choose the fxv executable, or install fxv and check again."


func _refresh_controls() -> void:
	if _connect_btn == null:
		return
	_local_link.disabled = _busy
	_sign_in_btn.disabled = _busy

	# Organization: plain text when there is only one choice.
	var single_tenant := _tenants.size() == 1
	_tenant_value.visible = single_tenant
	_tenant_option.visible = not single_tenant
	_tenant_option.disabled = _busy or _tenants.is_empty()
	if single_tenant:
		_tenant_value.text = _tenant_display(_tenants[0])

	_repo_option.disabled = _busy or _repos.is_empty()
	_repo_empty_label.get_parent().visible = not _repo_empty_label.text.is_empty()
	_connect_btn.disabled = _busy or _selected_repo_uri() == ""
	_create_link.visible = not _create_box.visible
	_create_link.disabled = _busy or _selected_tenant_slug() == ""

	var name := _new_repo_edit.text.strip_edges()
	var name_problem := repo_name_problem(name) if not name.is_empty() else ""
	_name_error.text = name_problem
	_name_error.get_parent().visible = not name_problem.is_empty()
	var slug := _selected_tenant_slug()
	var preview := ""
	if not _broker_url.is_empty() and not slug.is_empty():
		preview = "Creates %s" % FxvRunner.build_broker_repo_uri(_broker_url, slug, name if not name.is_empty() else "<name>")
	_uri_preview.text = preview
	_create_btn.disabled = _busy or slug.is_empty() or name.is_empty() or not name_problem.is_empty() \
		or _effective_admin_username().is_empty()


func _set_create_open(open: bool) -> void:
	_create_box.visible = open
	if open:
		if _admin_user_edit.text.strip_edges().is_empty():
			_admin_user_edit.text = default_username_from_email(_email)
		# Only show the username field up front when there is no sensible default.
		_advanced_box.visible = _admin_user_edit.text.strip_edges().is_empty()
		_advanced_link.text = "Hide advanced" if _advanced_box.visible else "Advanced"
		_new_repo_edit.call_deferred("grab_focus")
	_refresh_controls()


func _begin(text: String, cancellable: bool = false) -> int:
	_op_id += 1
	_busy = true
	_busy_text = text
	_dots = 0
	_busy_label.text = text
	_busy_row.visible = true
	_cancel_btn.visible = cancellable
	if _dots_timer.is_inside_tree():
		_dots_timer.start()
	_clear_error()
	_refresh_controls()
	return _op_id


## Ends operation `id`. Returns false when the operation was cancelled (or replaced), in which
## case the caller should drop its result.
func _end(id: int) -> bool:
	if id != _op_id or not is_inside_tree():
		return false
	_busy = false
	_busy_row.visible = false
	_dots_timer.stop()
	_refresh_controls()
	return true


func _on_dots_tick() -> void:
	_dots = (_dots + 1) % 4
	_busy_label.text = _busy_text + ".".repeat(_dots)


func _on_cancel_pressed() -> void:
	# The fxv process keeps waiting until the sign-in link expires; its result is ignored.
	_op_id += 1
	_busy = false
	_busy_row.visible = false
	_dots_timer.stop()
	_refresh_controls()


func _show_error(text: String, retry: Callable = Callable()) -> void:
	_error_label.text = text
	_error_row.visible = true
	_retry_action = retry
	_retry_btn.visible = retry.is_valid()


func _clear_error() -> void:
	_error_row.visible = false
	_error_label.text = ""
	_retry_action = Callable()


## Shows a short error in the panel and sends the full CLI output to the Output panel.
func _fail(summary: String, res: FxvRunner.FxvResult, retry: Callable = Callable()) -> void:
	_show_error(summary + " See the Output panel for details.", retry)
	var detail := res.error_message if res != null else ""
	if not detail.is_empty():
		push_warning("[FlexVault] %s\n%s" % [summary, detail])


# ---------------------------------------------------------------- Helpers (static, tested)

## Mirrors fxv's broker repository name rule: 1 to 64 of A-Z a-z 0-9 _ . - and not "." or "..".
static func repo_name_problem(name: String) -> String:
	if name.is_empty():
		return "Enter a name."
	if name.length() > 64:
		return "Use 64 characters or fewer."
	if name == "." or name == "..":
		return "Choose a different name."
	for i in name.length():
		var c := name.unicode_at(i)
		var ok := (c >= 48 and c <= 57) or (c >= 65 and c <= 90) or (c >= 97 and c <= 122) \
			or c == 95 or c == 46 or c == 45
		if not ok:
			return "Use only letters, numbers, '-', '_' and '.'."
	return ""


## Suggests a repository username from a sign-in email: its local part, lowercased, limited to
## letters, numbers, '.', '_' and '-'.
static func default_username_from_email(email: String) -> String:
	if email.is_empty():
		return ""
	var local := email.split("@")[0].to_lower()
	var out := ""
	for ch in local:
		if (ch >= "a" and ch <= "z") or (ch >= "0" and ch <= "9") or ch in [".", "_", "-"]:
			out += ch
	return out


## The host (and port) of a broker URL, for display.
static func broker_host(url: String) -> String:
	var s := url
	var scheme := s.find("://")
	if scheme >= 0:
		s = s.substr(scheme + 3)
	var slash := s.find("/")
	return s.substr(0, slash) if slash >= 0 else s


static func _tenant_display(t: Dictionary) -> String:
	var name := str(t.get("name", ""))
	return name if not name.is_empty() else str(t.get("slug", ""))


func _effective_admin_username() -> String:
	var typed := _admin_user_edit.text.strip_edges()
	return typed if not typed.is_empty() else default_username_from_email(_email)


func _project_dir() -> String:
	return FxvSettings.get_project_root().replace("\\", "/")


func _selected_tenant() -> Dictionary:
	if _tenants.size() == 1:
		return _tenants[0]
	var idx := _tenant_option.selected if _tenant_option != null else -1
	if idx < 0 or idx >= _tenants.size():
		return {}
	return _tenants[idx]


func _selected_tenant_slug() -> String:
	return str(_selected_tenant().get("slug", ""))


func _selected_repo_uri() -> String:
	var idx := _repo_option.selected if _repo_option != null else -1
	if idx < 0 or idx >= _repos.size():
		return ""
	return str(_repos[idx].get("uri", ""))


# ---------------------------------------------------------------- Actions

func _on_binary_chosen(path: String) -> void:
	FxvSettings.set_custom_binary_path(path)
	activate()


func _check_auth() -> void:
	var id := _begin("Checking your FlexVault sign-in")
	FxvRunner.auth_status_async(func(res: FxvRunner.FxvResult) -> void:
		if not _end(id):
			return
		var payload: Dictionary = res.data if res.success and res.data is Dictionary else {}
		_broker_url = str(payload.get("broker", ""))
		if bool(payload.get("authenticated", false)):
			_email = str(payload.get("email", ""))
			var who := _email if not _email.is_empty() else "Signed in"
			var host := broker_host(_broker_url)
			_account_label.text = ("%s  ·  %s" % [who, host]) if not host.is_empty() else who
			_show_step(Step.SIGNED_IN)
			_load_tenants()
		else:
			_email = ""
			_tenants.clear()
			_repos.clear()
			_tenant_option.clear()
			_repo_option.clear()
			_show_step(Step.SIGNED_OUT)
			if not res.success:
				_fail("Could not check your sign-in status.", res, _check_auth)
	, _project_dir())


func _on_sign_in_pressed() -> void:
	var id := _begin("Waiting for you to finish signing in in your browser", true)
	FxvRunner.broker_login_async(func(res: FxvRunner.FxvResult) -> void:
		if not _end(id):
			return
		if res.success:
			FxvStateCache.get_instance().clear_broker_sign_in()
			_check_auth()
		else:
			_fail("Sign-in did not finish.", res, _on_sign_in_pressed)
	)


func _load_tenants() -> void:
	var id := _begin("Loading organizations")
	FxvRunner.tenant_list_async(func(res: FxvRunner.FxvResult) -> void:
		if not _end(id):
			return
		_tenants.clear()
		_tenant_option.clear()
		_repos.clear()
		_repo_option.clear()
		_repo_empty_label.text = ""
		if res.success and res.data is Dictionary:
			for t in res.data.get("tenants", []):
				if t is Dictionary:
					_tenants.append(t)
					_tenant_option.add_item(_tenant_display(t))
		elif _handle_auth_failure(res):
			return
		else:
			_fail("Could not load your organizations.", res, _load_tenants)
			_refresh_controls()
			return
		if _tenants.is_empty():
			_repo_empty_label.text = "Your account is not in any organization yet. Create one in the FlexVault web portal, then refresh."
			_refresh_controls()
		else:
			_tenant_option.select(0)
			_load_repos()
	, _project_dir())


func _load_repos() -> void:
	var slug := _selected_tenant_slug()
	if slug.is_empty():
		return
	var id := _begin("Loading repositories")
	FxvRunner.repo_list_async(slug, func(res: FxvRunner.FxvResult) -> void:
		if not _end(id):
			return
		_repos.clear()
		_repo_option.clear()
		_repo_empty_label.text = ""
		if res.success and res.data is Dictionary:
			var payload: Dictionary = res.data
			if not str(payload.get("broker", "")).is_empty():
				_broker_url = str(payload.get("broker", ""))
			for r in payload.get("repos", []):
				if r is Dictionary:
					_repos.append(r)
					_repo_option.add_item(str(r.get("name", r.get("uri", ""))))
			if _repos.is_empty():
				_repo_empty_label.text = "No repositories in %s yet. Create one to get started." % _tenant_display(_selected_tenant())
				_set_create_open(true)
		elif not _handle_auth_failure(res):
			_fail("Could not load repositories.", res, _load_repos)
		_refresh_controls()
	, _project_dir())


func _on_connect_pressed() -> void:
	var uri := _selected_repo_uri()
	if not uri.is_empty():
		_init_workspace(uri)


func _on_create_pressed() -> void:
	var slug := _selected_tenant_slug()
	var name := _new_repo_edit.text.strip_edges()
	var admin := _effective_admin_username()
	if slug.is_empty() or not repo_name_problem(name).is_empty() or admin.is_empty():
		return
	var uri := FxvRunner.build_broker_repo_uri(_broker_url, slug, name)
	var id := _begin("Creating %s" % name)
	FxvRunner.repo_new_async(uri, admin, func(res: FxvRunner.FxvResult) -> void:
		if not _end(id):
			return
		if res.success:
			_init_workspace(uri)
		elif not _handle_auth_failure(res):
			_fail("Could not create the repository.", res, _on_create_pressed)
	, _project_dir())


func _on_local_pressed() -> void:
	_init_workspace("")


func _init_workspace(uri: String) -> void:
	var target := _project_dir()
	var id := _begin("Setting up the workspace")
	FxvRunner.init_workspace_async(uri, target, func(res: FxvRunner.FxvResult) -> void:
		if not _end(id):
			return
		if res.success:
			print("[FlexVault] Created workspace in %s%s." % [target, (" for " + uri) if not uri.is_empty() else " (local-only)"])
			FxvSettings.invalidate_repo_root()
			FxvIgnoreChecker.ensure_default_ignores()
			workspace_created.emit()
		elif res.exit_code == FxvRunner.EXIT_REMOTE_REPOSITORY_NOT_FOUND:
			_fail("That repository no longer exists on the server. Refresh and pick another.", res, _load_tenants)
		elif not _handle_auth_failure(res):
			_fail("Could not set up the workspace.", res, _init_workspace.bind(uri))
	)


## Exit 95 here means the stored session expired since the last check: go back to sign-in.
func _handle_auth_failure(res: FxvRunner.FxvResult) -> bool:
	if not res.is_auth_required():
		return false
	_show_step(Step.SIGNED_OUT)
	_show_error("Your FlexVault session expired. Sign in again.")
	return true
