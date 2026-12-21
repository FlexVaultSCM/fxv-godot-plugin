@tool
class_name FxvRunner
extends RefCounted

## Executes the fxv CLI and deserializes JSON wire-format payloads.

class FxvResult extends RefCounted:
	var success: bool = false
	var exit_code: int = -1
	var data: Variant = null
	var error_message: String = ""
	var raw_stdout: String = ""
	var raw_stderr: String = ""
	var timed_out: bool = false
	## Payload of a `broker-error` error envelope (`reason`, `broker`, `tenant`, `repo`,
	## `http_status`), or empty when the failure was not a broker error.
	var broker_error: Dictionary = {}

	func broker_reason() -> String:
		return str(broker_error.get("reason", ""))

	## True when the CLI refused the command because the broker session is missing or expired.
	func is_auth_required() -> bool:
		var reason := broker_reason()
		return exit_code == EXIT_AUTH_REQUIRED or reason == "not_authenticated" or reason == "token_expired"

	func is_client_upgrade_required() -> bool:
		return exit_code == EXIT_CLIENT_UPGRADE_REQUIRED or broker_reason() == "client_upgrade_required"


## fxv exit code: a FlexVault broker refused this fxv as too old to serve.
const EXIT_CLIENT_UPGRADE_REQUIRED: int = 94
## fxv exit code: broker sign-in is missing or expired. Recover with a browser sign-in (`fxv login`).
const EXIT_AUTH_REQUIRED: int = 95
## fxv exit code: the repository is in an older format. Recover with `fxv repo upgrade`.
const EXIT_REPOSITORY_UPGRADE_REQUIRED: int = 96
## fxv exit code: the remote URI has no repository. Recover by creating it, then running init again.
const EXIT_REMOTE_REPOSITORY_NOT_FOUND: int = 97
## fxv exit code: a sync was interrupted. Recover with `fxv resume`.
const EXIT_SYNC_INTERRUPTED: int = 98
## fxv exit code: another fxv process holds the workspace lock.
const EXIT_WORKSPACE_LOCKED: int = 99

static var _active_threads: Array[Thread] = []


static func ensure_version_checked(custom_binary_path: String = "") -> bool:
	if FxvVersionGuard.is_compatible() != null:
		return bool(FxvVersionGuard.is_compatible())

	var bin_path := custom_binary_path if not custom_binary_path.is_empty() else FxvSettings.get_effective_binary_path()
	if bin_path.is_empty():
		FxvVersionGuard.set_incompatible("FlexVault CLI executable (fxv) could not be located.")
		return false

	var output: Array = []
	var exit_code := OS.execute(bin_path, ["--version"], output, true)
	if exit_code == 0 and output.size() > 0:
		var stdout_str: String = str(output[0]).strip_edges()
		var parts := stdout_str.split(" ")
		var version_part := parts[1] if parts.size() > 1 else parts[0]
		return FxvVersionGuard.check_and_cache(version_part)

	FxvVersionGuard.set_incompatible("Failed to execute '%s --version' (exit code %d)." % [bin_path, exit_code])
	return false


## Synchronous execution. Runs the fxv CLI and blocks the calling thread until it exits.
## Safe to call from a background Thread (see run_command_async); avoid calling this
## directly from the main/editor thread for any operation that may take noticeable time.
static func run_command(
	args: Array,
	custom_binary_path: String = "",
	custom_working_dir: String = "",
	unattended: bool = true
) -> FxvResult:
	var result := FxvResult.new()

	if FxvVersionGuard.is_compatible() == false:
		result.success = false
		result.error_message = FxvVersionGuard.get_last_error_message()
		if result.error_message.is_empty():
			result.error_message = "Incompatible FlexVault CLI version."
		return result

	var bin_path := custom_binary_path if not custom_binary_path.is_empty() else FxvSettings.get_effective_binary_path()
	var working_dir := custom_working_dir if not custom_working_dir.is_empty() else FxvSettings.get_repository_root()

	if bin_path.is_empty():
		result.success = false
		result.error_message = "FlexVault CLI executable (fxv) could not be located."
		return result

	var full_args: Array = []
	for a in args:
		full_args.append(str(a))

	var primary_cmd: String = full_args[0].to_lower() if full_args.size() > 0 else ""
	var is_json_cmd := (primary_cmd != "snapshot" and primary_cmd != "publish")

	if is_json_cmd and not full_args.has("--format"):
		full_args.append("--format")
		full_args.append("json")

	if unattended and not full_args.has("--unattended"):
		full_args.append("--unattended")

	if not full_args.has("--no-color"):
		full_args.append("--no-color")

	# Execute CLI
	var output: Array = []
	var exit_code: int = -1

	# In Godot 4, OS.execute(path, args, output, read_stderr, open_console)
	exit_code = OS.execute(bin_path, full_args, output, true)

	result.exit_code = exit_code
	result.raw_stdout = str(output[0]) if output.size() > 0 else ""
	parse_cli_output(result)
	apply_client_upgrade_required(result)
	apply_exit_code_guidance(result)
	return result


## Fills success/data/error_message on `result` from its exit_code and raw_stdout.
static func parse_cli_output(result: FxvResult) -> void:
	if not result.raw_stdout.is_empty():
		var trimmed := result.raw_stdout.strip_edges()
		var first_brace := trimmed.find("{")
		var last_brace := trimmed.rfind("}")
		if first_brace >= 0 and last_brace > first_brace:
			var json_str := trimmed.substr(first_brace, last_brace - first_brace + 1)
			var json_obj = JSON.parse_string(json_str)
			if json_obj is Dictionary:
				var envelope: Dictionary = json_obj
				var program_dict: Dictionary = envelope.get("program", {})
				if program_dict.has("version") and not str(program_dict["version"]).is_empty():
					var v_str: String = str(program_dict["version"])
					if not FxvVersionGuard.check_and_cache(v_str):
						result.success = false
						result.error_message = FxvVersionGuard.get_last_error_message()
						return

				var msg_dict: Dictionary = envelope.get("message", {})
				if not msg_dict.is_empty():
					var kind: String = msg_dict.get("kind", "")
					if kind == "error":
						var payload: Dictionary = msg_dict.get("payload", {})
						var error_data = payload.get("error_data", null)
						if error_data is Dictionary and str(error_data.get("kind", "")) == "broker-error" and error_data.get("payload", null) is Dictionary:
							result.broker_error = error_data["payload"]
						result.success = false
						result.error_message = payload.get("message", "FlexVault CLI returned an error.")
						return

					result.success = (result.exit_code == 0)
					result.data = msg_dict.get("payload", null)
					return

	result.success = (result.exit_code == 0)
	if not result.success:
		result.error_message = result.raw_stdout if not result.raw_stdout.is_empty() else "Command failed with exit code %d" % result.exit_code


## When the CLI exits with EXIT_CLIENT_UPGRADE_REQUIRED, rewrites the error into a single
## install-a-newer-fxv message and marks the CLI incompatible, so later run_command calls
## fail fast with the same message instead of re-contacting the broker.
static func apply_client_upgrade_required(result: FxvResult) -> void:
	if not result.is_client_upgrade_required():
		return
	var detail := result.error_message.strip_edges()
	if detail.is_empty() or detail.begins_with("{") or detail.begins_with("Command failed with exit code"):
		detail = "The FlexVault server no longer supports this version of fxv."
	if not detail.ends_with("."):
		detail += "."
	result.success = false
	result.error_message = "%s Install a newer release of fxv, then restart the Godot editor." % detail
	var already_flagged: bool = FxvVersionGuard.is_compatible() == false
	FxvVersionGuard.set_incompatible(result.error_message)
	if not already_flagged:
		push_error("[FlexVault] " + result.error_message)


## Adds the recovery step to the CLI's message for exit codes the plugin can't fix on its own.
## Exit 95 (sign-in) and 94 (upgrade) are handled separately: 95 by the dock's sign-in prompt,
## 94 by apply_client_upgrade_required.
static func apply_exit_code_guidance(result: FxvResult) -> void:
	if result.success:
		return
	var hint := ""
	match result.exit_code:
		EXIT_REPOSITORY_UPGRADE_REQUIRED:
			if result.error_message.find("fxv repo upgrade") == -1:
				hint = "Run 'fxv repo upgrade' to upgrade the repository format."
		EXIT_SYNC_INTERRUPTED:
			if result.error_message.find("fxv resume") == -1:
				hint = "Run 'fxv resume' to finish the interrupted sync."
		EXIT_WORKSPACE_LOCKED:
			hint = "Another fxv process is using this workspace. Try again when it finishes."
		_:
			return
	if hint.is_empty():
		return
	var detail := result.error_message.strip_edges()
	if detail.is_empty() or detail.begins_with("Command failed with exit code"):
		result.error_message = hint
	else:
		if not detail.ends_with("."):
			detail += "."
		result.error_message = "%s %s" % [detail, hint]


## Non-blocking execution. Runs run_command() on a background Thread and delivers the
## FxvResult back to the caller on the main thread via `callback`, so the editor UI
## thread is never blocked waiting on the fxv process.
##
## If Editor Settings > Version Control > FlexVault > Timeout Seconds is set above zero,
## a watchdog fires `callback` with a timed_out result once that many seconds pass without
## a response. This only stops the editor from waiting on the CLI call; Godot's OS.execute
## has no portable way to kill a process it already started, so the background Thread and
## the underlying fxv process keep running until the call naturally completes, and any
## late result is discarded rather than delivered twice.
static func run_command_async(
	args: Array,
	callback: Callable,
	custom_binary_path: String = "",
	custom_working_dir: String = "",
	unattended: bool = true,
	apply_timeout: bool = true
) -> void:
	var state := {"done": false}
	var thread := Thread.new()
	_active_threads.append(thread)

	var deliver := func(result: FxvResult) -> void:
		if state["done"]:
			return
		state["done"] = true
		if callback.is_valid():
			callback.call(result)

	var thread_body := func() -> void:
		var result := run_command(args, custom_binary_path, custom_working_dir, unattended)
		Callable(FxvRunner, "_finish_async_thread").bind(thread, deliver, result).call_deferred()

	thread.start(thread_body)

	var timeout_sec := FxvSettings.get_command_timeout_seconds()
	if apply_timeout and timeout_sec > 0.0:
		var tree := Engine.get_main_loop() as SceneTree
		if tree != null:
			var timer := tree.create_timer(timeout_sec)
			timer.timeout.connect(func() -> void:
				var timeout_result := FxvResult.new()
				timeout_result.success = false
				timeout_result.timed_out = true
				timeout_result.error_message = "FlexVault operation exceeded the configured timeout of %.0f second(s). It may still be finishing in the background." % timeout_sec
				deliver.call(timeout_result)
			)


static func _finish_async_thread(thread: Thread, callback: Callable, result: FxvResult) -> void:
	thread.wait_to_finish()
	_active_threads.erase(thread)
	if callback.is_valid():
		callback.call(result)


static func get_status(skip_remote_update: bool = false, skip_scan: bool = false) -> FxvResult:
	var res := run_command(_status_args(skip_remote_update, skip_scan))
	if res.success and res.data is Dictionary:
		res.data = FxvDto.StatusPayload.from_dict(res.data)
	return res


static func get_status_async(callback: Callable, skip_remote_update: bool = false, skip_scan: bool = false) -> void:
	run_command_async(_status_args(skip_remote_update, skip_scan), func(res: FxvResult) -> void:
		if res.success and res.data is Dictionary:
			res.data = FxvDto.StatusPayload.from_dict(res.data)
		callback.call(res)
	)


static func _status_args(skip_remote_update: bool, skip_scan: bool) -> Array:
	var args := ["status"]
	if skip_remote_update:
		args.append("--skip-remote-update")
	if skip_scan:
		args.append("--skip-scan")
	return args


static func snapshot(description: String) -> FxvResult:
	return run_command(_snapshot_args(description))


static func snapshot_async(description: String, callback: Callable) -> void:
	run_command_async(_snapshot_args(description), callback)


static func _snapshot_args(description: String) -> Array:
	var args := ["snapshot"]
	if not description.is_empty():
		args.append("-d")
		args.append(description)
	return args


static func publish(description: String) -> FxvResult:
	return run_command(_publish_args(description))


static func publish_async(description: String, callback: Callable) -> void:
	run_command_async(_publish_args(description), callback)


static func _publish_args(description: String) -> Array:
	var args := ["publish"]
	if not description.is_empty():
		args.append("-d")
		args.append(description)
	return args


static func sync_workspace(revision: String = "") -> FxvResult:
	var res := run_command(_sync_args(revision))
	if res.success and res.data is Dictionary:
		res.data = FxvDto.WorkspaceSyncPayload.from_dict(res.data)
	return res


static func sync_workspace_async(callback: Callable, revision: String = "") -> void:
	run_command_async(_sync_args(revision), func(res: FxvResult) -> void:
		if res.success and res.data is Dictionary:
			res.data = FxvDto.WorkspaceSyncPayload.from_dict(res.data)
		callback.call(res)
	)


static func _sync_args(revision: String) -> Array:
	var args := ["sync"]
	if not revision.is_empty():
		args.append(revision)
	return args


static func goto_revision(revision: String) -> FxvResult:
	var res := run_command(["goto", revision])
	if res.success and res.data is Dictionary:
		res.data = FxvDto.WorkspaceSyncPayload.from_dict(res.data)
	return res


static func goto_revision_async(revision: String, callback: Callable) -> void:
	run_command_async(["goto", revision], func(res: FxvResult) -> void:
		if res.success and res.data is Dictionary:
			res.data = FxvDto.WorkspaceSyncPayload.from_dict(res.data)
		callback.call(res)
	)


static func revert(paths: Array) -> FxvResult:
	var res := run_command(_revert_args(paths))
	if res.success and res.data is Dictionary:
		res.data = FxvDto.WorkspaceSyncPayload.from_dict(res.data)
	return res


static func revert_async(paths: Array, callback: Callable) -> void:
	run_command_async(_revert_args(paths), func(res: FxvResult) -> void:
		if res.success and res.data is Dictionary:
			res.data = FxvDto.WorkspaceSyncPayload.from_dict(res.data)
		callback.call(res)
	)


static func _revert_args(paths: Array) -> Array:
	var args := ["revert"]
	for p in paths:
		if not str(p).strip_edges().is_empty():
			args.append(str(p))
	return args


static func resolve(action_mode: String, paths: Array = []) -> FxvResult:
	var res := run_command(_resolve_args(action_mode, paths))
	if res.success and res.data is Dictionary:
		res.data = FxvDto.WorkspaceSyncPayload.from_dict(res.data)
	return res


static func resolve_async(action_mode: String, paths: Array, callback: Callable) -> void:
	run_command_async(_resolve_args(action_mode, paths), func(res: FxvResult) -> void:
		if res.success and res.data is Dictionary:
			res.data = FxvDto.WorkspaceSyncPayload.from_dict(res.data)
		callback.call(res)
	)


static func _resolve_args(action_mode: String, paths: Array) -> Array:
	# action_mode: "mine", "theirs", "undo"
	var args := ["resolve"]
	if action_mode == "mine":
		args.append("--mine")
	elif action_mode == "theirs":
		args.append("--theirs")
	elif action_mode == "undo":
		args.append("--undo")

	if paths.size() > 0:
		for p in paths:
			if not str(p).strip_edges().is_empty():
				args.append(str(p))
	else:
		args.append("--all")
	return args


static func get_history(count: int = 30, branch: String = "") -> FxvResult:
	var res := run_command(_history_args(count, branch))
	if res.success and res.data is Dictionary:
		res.data = FxvDto.HistoryPayload.from_dict(res.data)
	return res


static func get_history_async(callback: Callable, count: int = 30, branch: String = "") -> void:
	run_command_async(_history_args(count, branch), func(res: FxvResult) -> void:
		if res.success and res.data is Dictionary:
			res.data = FxvDto.HistoryPayload.from_dict(res.data)
		callback.call(res)
	)


static func _history_args(count: int, branch: String) -> Array:
	var args := ["history"]
	if count > 0:
		args.append("-n")
		args.append(str(count))
	if not branch.is_empty():
		args.append("-b")
		args.append(branch)
	return args


static func get_change_info(revision: String) -> FxvResult:
	var res := run_command(["changeinfo", revision])
	if res.success and res.data is Dictionary:
		res.data = FxvDto.ChangeInfoPayload.from_dict(res.data)
	return res


static func get_change_info_async(revision: String, callback: Callable) -> void:
	run_command_async(["changeinfo", revision], func(res: FxvResult) -> void:
		if res.success and res.data is Dictionary:
			res.data = FxvDto.ChangeInfoPayload.from_dict(res.data)
		callback.call(res)
	)


## If Version Control > FlexVault > Default Resolve Preference is set to Mine or Theirs,
## automatically resolves the given conflicted paths that way and reports whether it did
## via `on_complete(applied: bool)`. Leaves the paths untouched (and calls back with
## `false`) when the preference is "Ask Each Time" or there is nothing to resolve.
static func apply_default_resolve_preference(conflicted_files: Array, on_complete: Callable) -> void:
	if conflicted_files.is_empty():
		on_complete.call(false)
		return

	var preference := FxvSettings.get_default_resolve_preference()
	if preference == FxvSettings.RESOLVE_PREFERENCE_ASK:
		on_complete.call(false)
		return

	var mode := "mine" if preference == FxvSettings.RESOLVE_PREFERENCE_MINE else "theirs"
	resolve_async(mode, conflicted_files, func(res: FxvResult) -> void:
		if not res.success:
			push_error("[FlexVault] Automatic conflict resolution (%s) failed: %s" % [mode, res.error_message])
		on_complete.call(res.success)
	)


static func login(username: String) -> FxvResult:
	return run_command(["login", username])


static func login_async(username: String, callback: Callable) -> void:
	run_command_async(["login", username], callback)


## `fxv user list`: res.data becomes {"users": active usernames, "current": the user this
## workspace is logged in as, or ""}.
static func user_list_async(callback: Callable) -> void:
	run_command_async(["user", "list"], func(res: FxvResult) -> void:
		if res.success and res.data is Dictionary:
			var names: Array = []
			var current := ""
			for u in res.data.get("users", []):
				if not (u is Dictionary) or u.get("deactivated", false):
					continue
				var name := str(u.get("username", ""))
				names.append(name)
				if u.get("current", false):
					current = name
			res.data = {"users": names, "current": current}
		callback.call(res)
	)


## `fxv user add <username>`: adds a user to a local or S3 repository's user database.
static func user_add_async(username: String, callback: Callable) -> void:
	run_command_async(["user", "add", username], callback)


## Starts the broker browser sign-in (`fxv login` with no username). Runs without
## --unattended, which would refuse the browser flow, and without the command timeout, since
## the user may take minutes to finish in the browser. fxv opens the browser itself.
static func broker_login_async(callback: Callable) -> void:
	run_command_async(["login"], callback, "", "", false, false)


## `fxv login --status`: payload {authenticated, broker, email?, source?}.
static func auth_status_async(callback: Callable, working_dir: String = "") -> void:
	run_command_async(["login", "--status"], callback, "", working_dir)


## `fxv tenant list`: payload {broker, email?, tenants: [{tenant_id, slug, name, role}]}.
static func tenant_list_async(callback: Callable, working_dir: String = "") -> void:
	run_command_async(["tenant", "list"], callback, "", working_dir)


## `fxv repo list --tenant <slug>`: payload {broker, tenant, repos: [{repo_id, name, role, uri, created_at}]}.
static func repo_list_async(tenant_slug: String, callback: Callable, working_dir: String = "") -> void:
	var args := ["repo", "list"]
	if not tenant_slug.is_empty():
		args.append_array(["--tenant", tenant_slug])
	run_command_async(args, callback, "", working_dir)


## The `fxv://<host>/<tenant>/<repo>` URI for a repository on the broker at `broker_url`, using
## the same host (and port) rules as fxv's own repo list output.
static func build_broker_repo_uri(broker_url: String, tenant_slug: String, repo_name: String) -> String:
	var host := broker_url.strip_edges()
	var scheme_end := host.find("://")
	if scheme_end >= 0:
		host = host.substr(scheme_end + 3)
	var slash := host.find("/")
	if slash >= 0:
		host = host.substr(0, slash)
	if host.is_empty():
		host = "broker.fxv.dev"
	return "fxv://%s/%s/%s" % [host, tenant_slug, repo_name]


## Builds `fxv repo new <uri> --admin-username <name>` for a new brokered repository.
static func build_repo_new_args(repo_uri: String, admin_username: String) -> Array:
	var args := ["repo", "new", repo_uri]
	if not admin_username.is_empty():
		args.append_array(["--admin-username", admin_username])
	return args


static func repo_new_async(repo_uri: String, admin_username: String, callback: Callable, working_dir: String = "") -> void:
	run_command_async(build_repo_new_args(repo_uri, admin_username), callback, "", working_dir)


## Builds `fxv init` for `target_path`: attaches to `repo_uri`, or a local-only workspace when
## `repo_uri` is empty.
static func build_init_args(repo_uri: String, target_path: String) -> Array:
	var args := ["init"]
	if repo_uri.is_empty():
		args.append("--local-only")
	else:
		args.append(repo_uri)
	args.append_array(["--path", target_path])
	return args


static func init_workspace_async(repo_uri: String, target_path: String, callback: Callable) -> void:
	run_command_async(build_init_args(repo_uri, target_path), callback, "", target_path)


static func logout() -> FxvResult:
	return run_command(["logout"])


static func logout_async(callback: Callable) -> void:
	run_command_async(["logout"], callback)


## Builds the CLI args for 'fxv integration register --name godot ...', split out from
## register_integration_async so the args themselves are directly testable.
static func build_integration_register_args(workspace: String, plugin_version: String, min_version: String, max_version: String) -> Array:
	var args := ["integration", "register", "--name", "godot"]
	if not plugin_version.is_empty() and plugin_version.to_lower() != "unknown":
		args.append("--plugin-version")
		args.append(plugin_version)
	if not min_version.is_empty():
		args.append("--min")
		args.append(min_version)
	if not max_version.is_empty():
		args.append("--max-version")
		args.append(max_version)
	args.append("--workspace")
	args.append(workspace)
	return args


## Registers this plugin instance with fxv's integration registry for the current workspace.
## Best-effort and non-blocking: failures are logged and never surfaced to the user.
static func register_integration_async(callback: Callable = Callable()) -> void:
	var workspace := FxvSettings.get_repository_root()
	var args := build_integration_register_args(
		workspace,
		FxvVersionGuard.get_plugin_version(),
		FxvVersionGuard.get_min_version_string(),
		FxvVersionGuard.get_max_version_string()
	)
	run_command_async(args, func(res: FxvResult) -> void:
		if res.success:
			print("[FlexVault] Registered godot integration for workspace %s." % workspace)
		else:
			push_warning("[FlexVault] Integration registration failed (non-fatal): " + res.error_message)
		if callback.is_valid():
			callback.call(res)
	)


static func cat_to_file(repo_relative_path: String, revision: String, destination_file_path: String) -> bool:
	if FxvVersionGuard.is_compatible() == false:
		push_error("[FlexVault] cat_to_file blocked: " + FxvVersionGuard.get_last_error_message())
		return false

	var bin_path := FxvSettings.get_effective_binary_path()
	if bin_path.is_empty():
		return false

	var output: Array = []
	var args := ["cat"]
	if not revision.is_empty():
		args.append("-r")
		args.append(revision)
	args.append(repo_relative_path)

	var exit_code := OS.execute(bin_path, args, output, false)

	if exit_code == 0 and output.size() > 0:
		var raw: String = str(output[0])
		var f := FileAccess.open(destination_file_path, FileAccess.WRITE)
		if f != null:
			f.store_string(raw)
			f.close()
			return true
	return false


static func get_branch_list(all_branches: bool = false) -> FxvResult:
	var args := ["branch", "list"]
	if all_branches:
		args.append("--all")
	var res := run_command(args)
	if res.success and res.data is Dictionary:
		res.data = FxvDto.BranchListPayload.from_dict(res.data)
	return res


static func get_branch_list_async(callback: Callable, all_branches: bool = false) -> void:
	var args := ["branch", "list"]
	if all_branches:
		args.append("--all")
	run_command_async(args, func(res: FxvResult) -> void:
		if res.success and res.data is Dictionary:
			res.data = FxvDto.BranchListPayload.from_dict(res.data)
		callback.call(res)
	)


static func branch_switch(branch: String) -> FxvResult:
	var res := run_command(["branch", "switch", branch])
	if res.success and res.data is Dictionary:
		res.data = FxvDto.WorkspaceSyncPayload.from_dict(res.data)
	return res


static func branch_switch_async(branch: String, callback: Callable) -> void:
	run_command_async(["branch", "switch", branch], func(res: FxvResult) -> void:
		if res.success and res.data is Dictionary:
			res.data = FxvDto.WorkspaceSyncPayload.from_dict(res.data)
		callback.call(res)
	)


static func build_fetch_args(repair: bool = false) -> Array:
	var args := ["fetch"]
	if repair:
		args.append("--repair")
	return args


static func fetch(repair: bool = false) -> FxvResult:
	var res := run_command(build_fetch_args(repair))
	if res.success and res.data is Dictionary:
		res.data = FxvDto.FetchPayload.from_dict(res.data)
	return res


## Builds `fxv edits` for repo-relative `paths` (anchored at the workspace root), or everything
## when empty. `skip_remote_update` reads the edit state stored by the last fetch, with no network.
static func build_edits_args(paths: Array, skip_remote_update: bool) -> Array:
	var args := ["edits"]
	if skip_remote_update:
		args.append("--skip-remote-update")
	for p in paths:
		var s := str(p).replace("\\", "/")
		args.append(s if s.begins_with("/") else "/" + s)
	return args


static func edits_async(paths: Array, skip_remote_update: bool, callback: Callable) -> void:
	run_command_async(build_edits_args(paths, skip_remote_update), func(res: FxvResult) -> void:
		if res.success and res.data is Dictionary:
			res.data = FxvDto.EditsPayload.from_dict(res.data)
		if callback.is_valid():
			callback.call(res)
	)


static func fetch_async(callback: Callable, repair: bool = false) -> void:
	run_command_async(build_fetch_args(repair), func(res: FxvResult) -> void:
		if res.success and res.data is Dictionary:
			res.data = FxvDto.FetchPayload.from_dict(res.data)
		if callback.is_valid():
			callback.call(res)
	)

