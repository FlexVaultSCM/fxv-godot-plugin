@tool
class_name FxvLoginDialog
extends AcceptDialog

## The one place to log in or switch users. Broker workspaces sign in through the browser;
## local and S3 workspaces pick a repository user, creating it first if the repository has none
## by that name.

signal logged_in()

var _is_broker: bool = false
var _users: Array = []
var _current_user: String = ""
var _op_id: int = 0

var _intro: Label
var _name_row: HBoxContainer
var _name_edit: LineEdit
var _users_label: Label
var _error_label: Label
var _busy_label: Label
var _action_btn: Button

## Width of the dialog's content. Wrapping labels need a fixed width: without one their
## minimum height is computed as if one character fit per line, and the dialog fills the screen.
const CONTENT_WIDTH := 380


func _init() -> void:
	title = "FlexVault Log In"
	get_ok_button().visible = false
	add_cancel_button("Cancel")
	canceled.connect(func() -> void: _op_id += 1)

	var box := VBoxContainer.new()
	box.custom_minimum_size = Vector2(CONTENT_WIDTH, 0)
	box.add_theme_constant_override("separation", 8)
	add_child(box)

	_intro = Label.new()
	_intro.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_intro.custom_minimum_size = Vector2(CONTENT_WIDTH, 0)
	box.add_child(_intro)

	_name_row = HBoxContainer.new()
	var name_label := Label.new()
	name_label.text = "Username"
	name_label.custom_minimum_size = Vector2(80, 0)
	_name_row.add_child(name_label)
	_name_edit = LineEdit.new()
	_name_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_name_edit.text_changed.connect(func(_t: String) -> void: _update_action())
	_name_edit.text_submitted.connect(func(_t: String) -> void: _on_action_pressed())
	_name_row.add_child(_name_edit)
	box.add_child(_name_row)

	_users_label = Label.new()
	_users_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_users_label.custom_minimum_size = Vector2(CONTENT_WIDTH, 0)
	_users_label.modulate = Color(1, 1, 1, 0.6)
	box.add_child(_users_label)

	_error_label = Label.new()
	_error_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_error_label.custom_minimum_size = Vector2(CONTENT_WIDTH, 0)
	_error_label.add_theme_color_override("font_color", Color(1.0, 0.45, 0.4))
	_error_label.visible = false
	box.add_child(_error_label)

	_busy_label = Label.new()
	_busy_label.visible = false
	box.add_child(_busy_label)

	_action_btn = FxvSetupPanel.make_primary_button("Log In")
	_action_btn.pressed.connect(_on_action_pressed)
	box.add_child(_action_btn)


## Opens the dialog for the current workspace. `is_broker` picks browser sign-in;
## `current_user` is shown when switching.
func open(is_broker: bool, current_user: String) -> void:
	_op_id += 1
	_is_broker = is_broker
	_current_user = current_user
	_users = []
	_set_error("")
	_set_busy("")
	if is_broker:
		_intro.text = "Sign in to your FlexVault server in the browser. Come back here when you're done."
		_name_row.visible = false
		_users_label.visible = false
		_action_btn.text = "Sign In with Browser"
		_action_btn.disabled = false
	else:
		_intro.text = ("Logged in as %s. Pick the user to switch to." % current_user) if not current_user.is_empty() \
			else "Choose the name your snapshots and publishes are recorded under."
		_name_row.visible = true
		_users_label.visible = true
		_users_label.text = "Loading users..."
		_name_edit.text = ""
		_update_action()
		var op := _op_id
		FxvRunner.user_list_async(func(res: FxvRunner.FxvResult) -> void:
			if op != _op_id:
				return
			if res.success and res.data is Dictionary:
				_users = res.data.users
			_users_label.text = ("Users in this repository: " + ", ".join(_users)) if not _users.is_empty() \
				else "This repository has no users yet. The first one is created when you log in."
			if _name_edit.text.is_empty():
				_name_edit.text = suggest_username(_users, _current_user, _os_username())
			_update_action()
			_fit()
		)
	reset_size()
	popup_centered()
	if not is_broker:
		_name_edit.grab_focus()


## Pre-fill for the username field: the only other existing user, else the OS username.
static func suggest_username(users: Array, current_user: String, os_user: String) -> String:
	var others := users.filter(func(u): return str(u).to_lower() != current_user.to_lower())
	if others.size() == 1:
		return str(others[0])
	if not users.is_empty():
		return ""
	var cleaned := ""
	for ch in os_user.to_lower():
		if (ch >= "a" and ch <= "z") or (ch >= "0" and ch <= "9") or ch in ["_", "-", "."]:
			cleaned += ch
	return cleaned.trim_prefix("-").left(32)


## Why `name` can't be a FlexVault username, or "" if it can (1-32 of letters, digits, _ - .,
## not starting with -).
static func username_problem(name: String) -> String:
	if name.is_empty():
		return "Enter a username."
	if name.length() > 32:
		return "Use at most 32 characters."
	if name.begins_with("-"):
		return "Don't start with '-'."
	for ch in name:
		if not ((ch >= "a" and ch <= "z") or (ch >= "A" and ch <= "Z") or (ch >= "0" and ch <= "9") or ch in ["_", "-", "."]):
			return "Use only letters, digits, '_', '-' and '.'."
	return ""


static func has_user(users: Array, name: String) -> bool:
	for u in users:
		if str(u).to_lower() == name.to_lower():
			return true
	return false


func _update_action() -> void:
	if _is_broker:
		return
	var name := _name_edit.text.strip_edges()
	var problem := username_problem(name) if not name.is_empty() else ""
	_set_error(problem)
	var exists := has_user(_users, name)
	_action_btn.text = "Log In" if exists or name.is_empty() else "Create User and Log In"
	_action_btn.disabled = name.is_empty() or not problem.is_empty() or _busy_label.visible \
		or (not _current_user.is_empty() and name.to_lower() == _current_user.to_lower())


func _on_action_pressed() -> void:
	if _action_btn.disabled:
		return
	_set_error("")
	var op := _op_id
	if _is_broker:
		_set_busy("Finish signing in in your browser...")
		FxvRunner.broker_login_async(func(res: FxvRunner.FxvResult) -> void:
			if op != _op_id:
				return
			if res.success:
				FxvStateCache.get_instance().clear_broker_sign_in()
			_finish(res, "Sign-in failed")
		)
		return
	var name := _name_edit.text.strip_edges()
	if has_user(_users, name):
		_login(name, op)
		return
	_set_busy("Creating user '%s'..." % name)
	FxvRunner.user_add_async(name, func(res: FxvRunner.FxvResult) -> void:
		if op != _op_id:
			return
		if not res.success:
			_finish(res, "Could not create user")
			return
		_users.append(name)
		_login(name, op)
	)


func _login(name: String, op: int) -> void:
	_set_busy("Logging in as '%s'..." % name)
	FxvRunner.login_async(name, func(res: FxvRunner.FxvResult) -> void:
		if op != _op_id:
			return
		_finish(res, "Login failed")
	)


func _finish(res: FxvRunner.FxvResult, failure: String) -> void:
	_set_busy("")
	if res.success:
		hide()
		logged_in.emit()
		return
	var reason := res.error_message if not res.error_message.is_empty() else "unknown error"
	_set_error("%s: %s" % [failure, reason])
	push_warning("[FlexVault] %s: %s" % [failure, reason])


func _set_error(text: String) -> void:
	_error_label.text = text
	_error_label.visible = not text.is_empty()
	_fit()


## Shrinks or grows the dialog to its content after a label changes, keeping it centered.
func _fit() -> void:
	if not visible:
		return
	var center := position + size / 2
	reset_size()
	position = center - size / 2


func _set_busy(text: String) -> void:
	_busy_label.text = text
	_busy_label.visible = not text.is_empty()
	_action_btn.disabled = _busy_label.visible
	_name_edit.editable = not _busy_label.visible
	if text.is_empty():
		_update_action()


static func _os_username() -> String:
	var n := OS.get_environment("USERNAME")
	return n if not n.is_empty() else OS.get_environment("USER")
