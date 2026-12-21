@tool
extends SceneTree

func _init():
	print("--- Running Godot In-Engine Tests ---")
	test_version_guard()
	test_meta_helper()
	test_dto()
	test_settings()
	test_runner()
	test_ui()
	test_setup_panel_helpers()
	test_edit_awareness()
	print("--- All Godot Tests Passed Successfully! ---")
	quit(0)



func test_version_guard():
	print("Testing FxvVersionGuard...")
	var sem = FxvVersionGuard.parse_semver("0.8.0")
	assert(sem != null, "SemVer parse failed")
	assert(sem.major == 0 and sem.minor == 8 and sem.patch == 0, "SemVer values mismatch")

	var min_str := FxvVersionGuard.get_min_version_string()
	var max_str := FxvVersionGuard.get_max_version_string()

	var res_min = FxvVersionGuard.check_version(min_str)
	assert(res_min["compatible"] == true, "Min version should be compatible")

	var patch_ver := "%d.%d.%d" % [FxvVersionGuard.MIN_MAJOR, FxvVersionGuard.MIN_MINOR, FxvVersionGuard.MIN_PATCH + 1]
	assert(FxvVersionGuard.check_version(patch_ver)["compatible"] == true, "Patch increment should be compatible")

	for m in range(FxvVersionGuard.MIN_MINOR, FxvVersionGuard.MAX_MINOR):
		var mid_ver := "%d.%d.0" % [FxvVersionGuard.MIN_MAJOR, m]
		assert(FxvVersionGuard.check_version(mid_ver)["compatible"] == true, "Version %s should be compatible" % mid_ver)

	var below_min := "%d.%d.1" % [FxvVersionGuard.MIN_MAJOR, max(0, FxvVersionGuard.MIN_MINOR - 1)]
	var res_old = FxvVersionGuard.check_version(below_min)
	assert(res_old["compatible"] == false, "Version below min should be incompatible")

	for ok_ver in ["0.14.0", "0.17.0", "1.0.0", "1.9.9"]:
		assert(FxvVersionGuard.check_version(ok_ver)["compatible"] == true, "Version %s should be compatible" % ok_ver)

	var res_high = FxvVersionGuard.check_version(max_str)
	assert(res_high["compatible"] == false, "Max version should be incompatible")
	assert(res_high["error"].find("update the FlexVault Godot plugin") != -1, "High version error message mismatch: " + res_high["error"])

	var above_max := "%d.%d.%d" % [FxvVersionGuard.MAX_MAJOR, FxvVersionGuard.MAX_MINOR, FxvVersionGuard.MAX_PATCH + 1]
	assert(FxvVersionGuard.check_version(above_max)["compatible"] == false, "Version above max should be incompatible")

	FxvVersionGuard.set_incompatible("custom error")
	assert(FxvVersionGuard.is_compatible() == false, "Should be marked incompatible")
	assert(FxvVersionGuard.get_last_error_message() == "custom error", "Error message mismatch")
	FxvVersionGuard.reset_cached_version()

	var expected_min := "%d.%d.%d" % [FxvVersionGuard.MIN_MAJOR, FxvVersionGuard.MIN_MINOR, FxvVersionGuard.MIN_PATCH]
	var expected_max := "%d.%d.%d" % [FxvVersionGuard.MAX_MAJOR, FxvVersionGuard.MAX_MINOR, FxvVersionGuard.MAX_PATCH]
	assert(min_str == expected_min, "Min version string mismatch")
	assert(max_str == expected_max, "Max version string mismatch")

	# Regression: SemVer's _to_string() override must actually be dispatched to by .to_string(),
	# not fall back to Object's default "<RefCounted#...>" representation.
	var res_low = FxvVersionGuard.check_version("0.0.1")
	assert(res_low["error"].find("RefCounted") == -1, "check_version() error leaked default Object repr: " + res_low["error"])
	assert(res_low["error"].find(min_str) != -1 and res_low["error"].find(max_str) != -1, "check_version() error missing version bounds: " + res_low["error"])

	# Test 'v' prefix parsing
	var sem_v = FxvVersionGuard.parse_semver("v0.8.0")
	assert(sem_v != null and sem_v.major == 0 and sem_v.minor == 8 and sem_v.patch == 0, "SemVer 'v' prefix parse failed")
	var sem_upper_v = FxvVersionGuard.parse_semver("V1.2.3")
	assert(sem_upper_v != null and sem_upper_v.major == 1 and sem_upper_v.minor == 2 and sem_upper_v.patch == 3, "SemVer 'V' prefix parse failed")

	# Test process_remote_manifest with compatible local CLI
	FxvVersionGuard.set_plugin_version_override("0.8.0")
	var manifest_json = '{"name":"godot","plugin_version":"0.9.0","tag":"v0.9.0","cli_compatibility":{"min":"0.11.0","max":"0.13.0"}}'
	var manifest_res = FxvVersionGuard.process_remote_manifest(manifest_json, "0.12.0")
	assert(manifest_res["update_available"] == true, "Expected update to be available")
	assert(manifest_res["cli_compatible"] == true, "Expected CLI to be compatible")
	assert(FxvVersionGuard.get_available_update_version() == "0.9.0", "Available update version mismatch")
	assert(FxvVersionGuard.get_available_update_cli_range() == ">= 0.11.0, < 0.13.0", "CLI range mismatch")

	# Test process_remote_manifest filtering when local CLI is too old
	var manifest_res_old_cli = FxvVersionGuard.process_remote_manifest(manifest_json, "0.10.5")
	assert(manifest_res_old_cli["update_available"] == false, "Update should NOT be suggested when local CLI is too old")
	assert(manifest_res_old_cli["cli_compatible"] == false, "CLI should be marked incompatible")
	assert(FxvVersionGuard.get_available_update_version() == "", "Available update version should be empty when CLI incompatible")

	# Test process_remote_manifest filtering when local CLI is too new (>= max bound)
	var manifest_res_new_cli = FxvVersionGuard.process_remote_manifest(manifest_json, "0.13.0")
	assert(manifest_res_new_cli["update_available"] == false, "Update should NOT be suggested when local CLI is >= max bound")
	assert(manifest_res_new_cli["cli_compatible"] == false, "CLI should be marked incompatible")

	# Test process_remote_manifest when already on same version
	FxvVersionGuard.set_plugin_version_override("0.9.0")
	var manifest_res_same = FxvVersionGuard.process_remote_manifest(manifest_json, "0.12.0")
	assert(manifest_res_same["update_available"] == false, "Update should NOT be available when version is identical")
	assert(FxvVersionGuard.get_available_update_version() == "", "Update version should be empty when up to date")

	# Test process_remote_manifest when installed version is newer than remote
	FxvVersionGuard.set_plugin_version_override("1.0.0")
	var manifest_res_older = FxvVersionGuard.process_remote_manifest(manifest_json, "0.12.0")
	assert(manifest_res_older["update_available"] == false, "Update should NOT be available when installed is newer")

	# Test process_remote_manifest with 'v' prefix in remote manifest
	FxvVersionGuard.set_plugin_version_override("0.8.0")
	var manifest_v_json = '{"name":"godot","plugin_version":"v0.9.0","tag":"v0.9.0","cli_compatibility":{"min":"0.11.0","max":"0.13.0"}}'
	var manifest_res_v = FxvVersionGuard.process_remote_manifest(manifest_v_json, "0.12.0")
	assert(manifest_res_v["update_available"] == true, "Expected update to handle 'v' prefix in plugin_version")

	# Test malformed / empty manifest
	var manifest_res_bad = FxvVersionGuard.process_remote_manifest("{bad json")
	assert(manifest_res_bad["update_available"] == false, "Malformed manifest should not trigger update")

	# Reset override and caches so subsequent tests are not contaminated
	FxvVersionGuard.set_plugin_version_override("")
	FxvVersionGuard.reset_cached_version()

	print("FxvVersionGuard OK.")

func test_meta_helper():
	print("Testing FxvMetaHelper...")
	var norm = FxvMetaHelper.normalize_separators("res:\\test\\path\\")
	assert(norm == "res:/test/path", "Normalize failed: " + norm)

	var comp = FxvMetaHelper.get_companion_import_path("icon.svg")
	assert(comp == "icon.svg.import", "Companion import failed")

	var base = FxvMetaHelper.get_logical_asset_path("icon.svg.import")
	assert(base == "icon.svg", "Logical asset failed")

	# Test expand_with_companions filtering non-existent companions
	var repo_root = ProjectSettings.globalize_path("res://")
	var isolated = FxvMetaHelper.expand_with_companions(["scenes/player.tscn"], repo_root)
	assert(isolated == ["scenes/player.tscn"], "Non-existent companions must not be added: " + str(isolated))

	# With known_files containing companion
	var with_comp = FxvMetaHelper.expand_with_companions(["scenes/player.tscn"], repo_root, ["scenes/player.tscn.import"])
	assert(with_comp.has("scenes/player.tscn"), "Original file missing")
	assert(with_comp.has("scenes/player.tscn.import"), "Known companion missing")
	assert(not with_comp.has("scenes/player.tscn.uid"), "Non-existent uid should not be included")

	# resolve_openable_repo_path resolves existing base asset for .uid/.import companions
	var resolved_base = FxvMetaHelper.resolve_openable_repo_path("addons/flexvault/flexvault_plugin.gd.uid", repo_root)
	assert(resolved_base == "addons/flexvault/flexvault_plugin.gd", "Should resolve .uid companion to existing script: " + resolved_base)
	var resolved_import = FxvMetaHelper.resolve_openable_repo_path("addons/flexvault/plugin.cfg.import", repo_root)
	assert(resolved_import == "addons/flexvault/plugin.cfg", "Should resolve .import companion to existing asset: " + resolved_import)
	var resolved_upper = FxvMetaHelper.resolve_openable_repo_path("addons/flexvault/plugin.cfg.IMPORT", repo_root)
	assert(resolved_upper == "addons/flexvault/plugin.cfg", "Should resolve uppercase .IMPORT companion to existing asset: " + resolved_upper)
	var resolved_missing = FxvMetaHelper.resolve_openable_repo_path("missing/file.gd.uid", repo_root)
	assert(resolved_missing == "missing/file.gd.uid", "Should keep companion path when base asset does not exist: " + resolved_missing)
	print("FxvMetaHelper OK.")


func test_dto():
	print("Testing FxvDto...")
	var file_dict = {
		"path": "scenes/main.tscn",
		"workspace_state": "modified",
		"size": 2048
	}
	var item = FxvDto.FileStatusItem.from_dict(file_dict)
	assert(item.path == "scenes/main.tscn", "Path mismatch")
	assert(item.needs_snapshot == true, "Should need snapshot")
	assert(item.effective_state == "modified", "Effective state mismatch")

	# status schema v2 (fxv >= 0.10.0): a conflict-only entry with no change axis,
	# e.g. the directory side of a file/directory clash.
	var conflict_dict = {
		"path": "assets",
		"conflict_state": {"kind": "type_change"}
	}
	var conflict_item = FxvDto.FileStatusItem.from_dict(conflict_dict)
	assert(conflict_item.is_conflicted == true, "Should be conflicted")
	assert(conflict_item.needs_snapshot == false, "Conflict-only entry has no workspace change")
	assert(conflict_item.conflict_state.kind == "type_change", "Conflict kind mismatch")

	# Branch list DTO test
	var branch_list_dict = {
		"branches": [
			{
				"branch": "main",
				"branch_unique_id": "0123456789abcdef",
				"branch_type": "global",
				"published_head": "main.10",
				"draft_head": "main.10.1",
				"local_only": false,
				"retired": false
			}
		]
	}
	var bl_payload = FxvDto.BranchListPayload.from_dict(branch_list_dict)
	assert(bl_payload.branches.size() == 1, "Branch count mismatch")
	assert(bl_payload.branches[0].branch == "main", "Branch name mismatch")
	assert(bl_payload.branches[0].branch_type == "global", "Branch type mismatch")
	assert(bl_payload.branches[0].published_head == "main.10", "Published head mismatch")

	# Fetch payload DTO test
	var fetch_dict = {
		"bytes_downloaded": 1024,
		"repaired_files": ["corrupt.bin"]
	}
	var fetch_payload = FxvDto.FetchPayload.from_dict(fetch_dict)
	assert(fetch_payload.bytes_downloaded == 1024, "Bytes downloaded mismatch")
	assert(fetch_payload.repaired_files == ["corrupt.bin"], "Repaired files mismatch")
	print("FxvDto OK.")

func test_settings():
	print("Testing FxvSettings...")
	var proj_root = FxvSettings.get_project_root()
	assert(not proj_root.is_empty(), "Project root should not be empty")
	var repo_root = FxvSettings.get_repository_root()
	assert(not repo_root.is_empty(), "Repository root should not be empty")
	var bin_path = FxvSettings.get_effective_binary_path()
	assert(not bin_path.is_empty(), "Effective binary path should not be empty")
	var fetch_period = FxvSettings.get_fetch_period_seconds()
	assert(fetch_period == 120.0, "Default fetch period should be 120.0: " + str(fetch_period))
	var check_updates = FxvSettings.get_check_for_updates()
	assert(check_updates == true, "Default check for updates should be true: " + str(check_updates))
	assert(FxvSettings.DOCS_URL == "https://docs.fxv.dev/how-to/godot-plugin/", "Docs URL mismatch: " + FxvSettings.DOCS_URL)

	var empty_cands = FxvSettings.build_terminal_launch_candidates("", "Windows")
	assert(empty_cands.is_empty(), "Empty working dir should return no terminal candidates")

	var win_cands = FxvSettings.build_terminal_launch_candidates("C:/Projects/MyGame", "Windows")
	assert(win_cands.size() >= 3, "Windows should have at least 3 terminal candidates")
	assert(win_cands[0]["command"] == "wt.exe", "First Windows candidate should be wt.exe")
	assert(win_cands[0]["args"] == ["-d", "C:\\Projects\\MyGame"], "wt.exe args mismatch: " + str(win_cands[0]["args"]))
	assert(win_cands[1]["command"] == "powershell.exe", "Second Windows candidate should be powershell.exe")

	var win_quote_cands = FxvSettings.build_terminal_launch_candidates("C:/Users/Dev's PC/My Game", "Windows")
	assert(win_quote_cands[1]["args"] == ["-NoExit", "-Command", "Set-Location -LiteralPath 'C:\\Users\\Dev''s PC\\My Game'"], "PowerShell apostrophe escaping mismatch: " + str(win_quote_cands[1]["args"]))
	assert(win_quote_cands[2]["args"] == ["/K", "cd /d \"C:\\Users\\Dev's PC\\My Game\""], "cmd.exe quoting mismatch: " + str(win_quote_cands[2]["args"]))

	var mac_cands = FxvSettings.build_terminal_launch_candidates("/Users/dev/MyGame", "macOS")
	assert(mac_cands.size() == 1 and mac_cands[0]["command"] == "open", "macOS candidate should use open -a Terminal")
	assert(mac_cands[0]["args"] == ["-a", "Terminal", "/Users/dev/MyGame"], "macOS args mismatch")

	var linux_cands = FxvSettings.build_terminal_launch_candidates("/home/dev/MyGame", "Linux")
	assert(linux_cands.size() >= 8, "Linux should have 8 terminal candidates including xterm")
	assert(linux_cands[0]["command"] == "x-terminal-emulator", "First Linux candidate should be x-terminal-emulator")
	assert(linux_cands[linux_cands.size() - 1]["command"] == "xterm", "Last Linux candidate should be xterm")

	var missing_exec = FxvSettings.resolve_executable_in_path("fxv_nonexistent_terminal_binary_xyz")
	assert(missing_exec.is_empty(), "Non-existent binary should resolve to empty string")
	print("FxvSettings OK.")

func test_runner():
	print("Testing FxvRunner...")
	var has_checked = FxvRunner.ensure_version_checked()
	print("ensure_version_checked result: ", has_checked)

	var reg_min := FxvVersionGuard.get_min_version_string()
	var reg_max := FxvVersionGuard.get_max_version_string()
	var full_args = FxvRunner.build_integration_register_args("/tmp/ws", "0.6.0", reg_min, reg_max)
	assert(full_args == ["integration", "register", "--name", "godot", "--plugin-version", "0.6.0", "--min", reg_min, "--max-version", reg_max, "--workspace", "/tmp/ws"], "Full integration register args mismatch: " + str(full_args))

	var unknown_plugin_args = FxvRunner.build_integration_register_args("/tmp/ws", "Unknown", reg_min, reg_max)
	assert(not unknown_plugin_args.has("--plugin-version"), "Unknown plugin version should be omitted: " + str(unknown_plugin_args))

	var empty_plugin_args = FxvRunner.build_integration_register_args("/tmp/ws", "", reg_min, reg_max)
	assert(not empty_plugin_args.has("--plugin-version"), "Empty plugin version should be omitted: " + str(empty_plugin_args))

	var fetch_args = FxvRunner.build_fetch_args()
	assert(fetch_args == ["fetch"], "Fetch args mismatch: " + str(fetch_args))
	var fetch_repair_args = FxvRunner.build_fetch_args(true)
	assert(fetch_repair_args == ["fetch", "--repair"], "Fetch repair args mismatch: " + str(fetch_repair_args))

	# Exit 94 (ClientUpgradeRequired): one install-a-newer-fxv message, and later calls fail fast.
	FxvVersionGuard.reset_cached_version()
	var upgrade_res := FxvRunner.FxvResult.new()
	upgrade_res.exit_code = FxvRunner.EXIT_CLIENT_UPGRADE_REQUIRED
	upgrade_res.raw_stdout = JSON.stringify({"message": {"kind": "error", "payload": {
		"exit_code": 94,
		"message": "fxv 0.13.3 is older than 0.14.0, the oldest version this broker serves",
		"error_data": {"kind": "broker-error", "version": "1.0", "payload": {"reason": "client_upgrade_required"}}
	}}})
	FxvRunner.parse_cli_output(upgrade_res)
	FxvRunner.apply_client_upgrade_required(upgrade_res)
	assert(upgrade_res.success == false, "Exit 94 should fail")
	assert(upgrade_res.error_message == "fxv 0.13.3 is older than 0.14.0, the oldest version this broker serves. Install a newer release of fxv, then restart the Godot editor.", "Exit 94 message mismatch: " + upgrade_res.error_message)
	assert(FxvVersionGuard.is_compatible() == false, "Exit 94 should mark the CLI incompatible")
	var blocked_res := FxvRunner.run_command(["status"])
	assert(blocked_res.success == false and blocked_res.error_message == upgrade_res.error_message, "Calls after exit 94 should fail fast with the same message: " + blocked_res.error_message)
	assert(blocked_res.exit_code == -1, "Calls after exit 94 should not run the CLI")

	var bare_upgrade_res := FxvRunner.FxvResult.new()
	bare_upgrade_res.exit_code = FxvRunner.EXIT_CLIENT_UPGRADE_REQUIRED
	FxvRunner.parse_cli_output(bare_upgrade_res)
	FxvRunner.apply_client_upgrade_required(bare_upgrade_res)
	assert(bare_upgrade_res.error_message.begins_with("The FlexVault server no longer supports this version of fxv."), "Exit 94 without JSON should use the fallback text: " + bare_upgrade_res.error_message)
	FxvVersionGuard.reset_cached_version()

	var other_res := FxvRunner.FxvResult.new()
	other_res.exit_code = 1
	other_res.raw_stdout = JSON.stringify({"message": {"kind": "error", "payload": {"message": "boom"}}})
	FxvRunner.parse_cli_output(other_res)
	FxvRunner.apply_client_upgrade_required(other_res)
	assert(other_res.error_message == "boom", "Non-94 errors should pass through unchanged: " + other_res.error_message)
	assert(FxvVersionGuard.is_compatible() == null, "Non-94 errors should not touch the version guard")
	# Exit 95 (AuthRequired) with a broker-error payload: parsed, not treated as an upgrade.
	var auth_res := FxvRunner.FxvResult.new()
	auth_res.exit_code = FxvRunner.EXIT_AUTH_REQUIRED
	auth_res.raw_stdout = "Opening browser...\n" + JSON.stringify({"message": {"kind": "error", "payload": {
		"exit_code": 95, "message": "Your FlexVault session expired",
		"error_data": {"kind": "broker-error", "version": "1.0", "payload": {"reason": "token_expired", "broker": "https://broker.fxv.dev/", "http_status": 401}}
	}}})
	FxvRunner.parse_cli_output(auth_res)
	FxvRunner.apply_client_upgrade_required(auth_res)
	FxvRunner.apply_exit_code_guidance(auth_res)
	assert(auth_res.is_auth_required(), "Exit 95 should be auth-required")
	assert(not auth_res.is_client_upgrade_required(), "Exit 95 is not an upgrade")
	assert(auth_res.broker_reason() == "token_expired", "Broker reason mismatch: " + auth_res.broker_reason())
	assert(auth_res.error_message == "Your FlexVault session expired", "Exit 95 message should pass through: " + auth_res.error_message)
	assert(FxvVersionGuard.is_compatible() == null, "Exit 95 should not touch the version guard")

	var no_token_res := FxvRunner.FxvResult.new()
	no_token_res.exit_code = 1
	no_token_res.broker_error = {"reason": "not_authenticated"}
	assert(no_token_res.is_auth_required(), "not_authenticated reason should be auth-required")

	var cache := FxvStateCache.get_instance()
	cache.clear()
	assert(cache.note_auth_failure(auth_res), "Cache should record exit 95")
	assert(cache.needs_broker_sign_in(), "Cache should need sign-in after exit 95")
	cache.clear_broker_sign_in()
	assert(not cache.needs_broker_sign_in(), "Sign-in flag should clear")
	assert(not cache.note_auth_failure(other_res), "Exit 1 is not an auth failure")

	# Exit codes with a recovery step.
	var repo_up := FxvRunner.FxvResult.new()
	repo_up.exit_code = FxvRunner.EXIT_REPOSITORY_UPGRADE_REQUIRED
	repo_up.error_message = "Repository format 3 is too old"
	FxvRunner.apply_exit_code_guidance(repo_up)
	assert(repo_up.error_message == "Repository format 3 is too old. Run 'fxv repo upgrade' to upgrade the repository format.", "Exit 96 message: " + repo_up.error_message)
	var repo_up2 := FxvRunner.FxvResult.new()
	repo_up2.exit_code = FxvRunner.EXIT_REPOSITORY_UPGRADE_REQUIRED
	repo_up2.error_message = "Run fxv repo upgrade first."
	FxvRunner.apply_exit_code_guidance(repo_up2)
	assert(repo_up2.error_message == "Run fxv repo upgrade first.", "Exit 96 should not repeat the hint: " + repo_up2.error_message)
	var interrupted := FxvRunner.FxvResult.new()
	interrupted.exit_code = FxvRunner.EXIT_SYNC_INTERRUPTED
	interrupted.error_message = "Command failed with exit code 98"
	FxvRunner.apply_exit_code_guidance(interrupted)
	assert(interrupted.error_message == "Run 'fxv resume' to finish the interrupted sync.", "Exit 98 message: " + interrupted.error_message)
	var locked := FxvRunner.FxvResult.new()
	locked.exit_code = FxvRunner.EXIT_WORKSPACE_LOCKED
	locked.error_message = "Workspace is locked"
	FxvRunner.apply_exit_code_guidance(locked)
	assert(locked.error_message.begins_with("Workspace is locked. Another fxv process"), "Exit 99 message: " + locked.error_message)

	# Repository setup args.
	assert(FxvRunner.build_init_args("", "C:/proj") == ["init", "--local-only", "--path", "C:/proj"], "Local init args")
	assert(FxvRunner.build_init_args("fxv://broker.fxv.dev/acme/game", "C:/proj") == ["init", "fxv://broker.fxv.dev/acme/game", "--path", "C:/proj"], "Broker init args")
	assert(FxvRunner.build_repo_new_args("fxv://h/t/r", "ana") == ["repo", "new", "fxv://h/t/r", "--admin-username", "ana"], "repo new args")
	assert(FxvRunner.build_broker_repo_uri("https://broker.fxv.dev/", "acme", "game") == "fxv://broker.fxv.dev/acme/game", "Broker URI")
	assert(FxvRunner.build_broker_repo_uri("http://127.0.0.1:8080", "acme", "game") == "fxv://127.0.0.1:8080/acme/game", "Broker URI with port")

	# Status remote/auth fields.
	var sp := FxvDto.StatusPayload.from_dict({"remote": {"mode": "broker", "broker": "https://broker.fxv.dev/"}, "auth": {"required": true, "state": "expired"}})
	assert(sp.is_broker and sp.needs_broker_login and sp.broker_url == "https://broker.fxv.dev/", "Broker status parse")
	var sp_local := FxvDto.StatusPayload.from_dict({"remote": {"mode": "local"}})
	assert(not sp_local.is_broker and not sp_local.needs_broker_login, "Local status parse")
	print("FxvRunner OK.")

func test_ui():
	print("Testing FxvBottomDock UI...")
	var dock = FxvBottomDock.new()
	assert(dock != null, "Dock instantiation failed")
	dock._build_ui()
	assert(dock._publish_btn != null, "Publish button should be created")
	assert(dock._terminal_btn != null, "Terminal button should be created")
	assert(dock._terminal_btn.text == "Terminal", "Terminal button text should be 'Terminal'")
	dock._update_publish_button()
	assert(dock._publish_btn.text == "Publish", "Publish button text should default to 'Publish'")
	assert(dock._publish_btn.disabled == false, "Publish button should not be disabled when not busy and not playing")

	dock._busy = true
	dock._update_publish_button()
	assert(dock._publish_btn.disabled == true, "Publish button should be disabled when busy")
	assert(dock._publish_btn.text == "Publish", "Publish button text should remain 'Publish' when busy and not playing")

	dock._busy = false
	dock._update_publish_button()
	assert(dock._publish_btn.disabled == false, "Publish button should be re-enabled when busy clears")

	dock._open_file_in_editor("missing/orphan.gd.uid")
	assert(dock._status_label.text.find("base asset 'missing/orphan.gd' does not exist") != -1, "Orphaned companion should report missing base asset: " + dock._status_label.text)

	dock.free()
	print("FxvBottomDock OK.")


func test_setup_panel_helpers():
	print("Testing setup panel helpers...")
	assert(FxvSetupPanel.repo_name_problem("my-game_1.0") == "", "valid repo name rejected")
	assert(FxvSetupPanel.repo_name_problem("my game") != "", "space accepted")
	assert(FxvSetupPanel.repo_name_problem("..") != "", ".. accepted")
	assert(FxvSetupPanel.repo_name_problem("a".repeat(65)) != "", "65 chars accepted")
	assert(FxvSetupPanel.default_username_from_email("Matt.C+x@fxv.dev") == "matt.cx", "username default")
	assert(FxvSetupPanel.default_username_from_email("") == "", "empty email")
	assert(FxvSetupPanel.broker_host("https://broker.fxv.dev:8443/v1") == "broker.fxv.dev:8443", "broker host")
	print("Setup panel helpers OK")


	print("Testing login dialog helpers...")
	assert(FxvLoginDialog.username_problem("matt.c_1-x") == "", "valid username rejected")
	assert(FxvLoginDialog.username_problem("") != "", "empty accepted")
	assert(FxvLoginDialog.username_problem("-x") != "", "leading dash accepted")
	assert(FxvLoginDialog.username_problem("a b") != "", "space accepted")
	assert(FxvLoginDialog.username_problem("a".repeat(33)) != "", "33 chars accepted")
	assert(FxvLoginDialog.has_user(["Alex"], "alex"), "user match ignores case")
	assert(FxvLoginDialog.suggest_username([], "", "Matt C") == "mattc", "OS username cleaned")
	assert(FxvLoginDialog.suggest_username(["alex", "sam"], "alex", "matt") == "sam", "single other user suggested")
	assert(FxvLoginDialog.suggest_username(["alex", "sam"], "", "matt") == "", "no guess among several users")
	var dlg := FxvLoginDialog.new()
	dlg.free()
	print("Login dialog helpers OK")


func test_edit_awareness():
	print("Testing edit awareness...")
	assert(FxvEditState.is_hard_to_merge("levels/main.tscn"), ".tscn is hard to merge")
	assert(FxvEditState.is_hard_to_merge("art/hero.png"), ".png is hard to merge")
	assert(not FxvEditState.is_hard_to_merge("scripts/player.gd"), ".gd merges")
	assert(not FxvEditState.is_hard_to_merge(".fxvignore"), ".fxvignore merges")
	assert(FxvEditState.should_warn_for("a.tscn", FxvSettings.EDIT_WARNINGS_HARD_TO_MERGE))
	assert(not FxvEditState.should_warn_for("a.gd", FxvSettings.EDIT_WARNINGS_HARD_TO_MERGE))
	assert(FxvEditState.should_warn_for("a.gd", FxvSettings.EDIT_WARNINGS_ALL))
	assert(not FxvEditState.should_warn_for("a.tscn", FxvSettings.EDIT_WARNINGS_OFF))

	assert(FxvRunner.build_edits_args([], true) == ["edits", "--skip-remote-update"], "edits all")
	assert(FxvRunner.build_edits_args(["levels\\main.tscn", "/art"], false) == ["edits", "/levels/main.tscn", "/art"], "edits anchored paths")

	var d := {"shared": true, "patterns": [
		{"pattern": "/levels", "base": "levels", "edits": [
			{"path": "levels/main.tscn", "kind": "at", "change": "modified", "workspace_id": "w1", "workspace_name": "laptop", "user": "alex", "branch": "main", "workspace_stale": false, "user_id": 2, "branch_retired": false, "revision_time_millis_since_epoch_utc": 5, "revision_stale": false, "workspace_last_modified_millis_since_epoch_utc": 5},
			{"path": "levels", "kind": "below", "files": 3, "workspace_id": "w2", "user": null, "user_id": 3, "branch_retired": false, "revision_time_millis_since_epoch_utc": 5, "revision_stale": false, "workspace_last_modified_millis_since_epoch_utc": 5, "workspace_stale": true}]},
		{"pattern": "/levels/main.tscn", "base": "levels/main.tscn", "edits": [
			{"path": "levels/main.tscn", "kind": "at", "change": "modified", "workspace_id": "w1", "user": "alex"}]}]}
	var payload := FxvDto.EditsPayload.from_dict(d)
	assert(payload.shared, "shared parsed")
	assert(payload.entries.size() == 2, "duplicate edit across patterns kept once, got %d" % payload.entries.size())
	assert(payload.entries[0].describe() == "alex (laptop, branch main)", "describe: " + payload.entries[0].describe())
	assert(payload.entries[1].user == "", "null user")

	var state := FxvEditState.new()
	state.apply_payload(payload)
	assert(state.get_editors("levels/main.tscn").size() == 1, "editors at path")
	assert(state.get_editors("/levels/main.tscn").size() == 1, "leading slash normalized")
	assert(state.get_edited_paths(FxvSettings.EDIT_WARNINGS_ALL) == ["levels/main.tscn"], "below entries not listed as files")
	if OS.get_name() == "Windows":
		assert(state.get_editors("Levels/Main.tscn").size() == 1, "case ignored on Windows")

	# A folder added as one unit covers every file inside it.
	var sub := FxvDto.EditsPayload.from_dict({"shared": true, "patterns": [{"pattern": "**", "base": "", "edits": [
		{"path": "art", "kind": "at", "change": "subtree", "files": 4, "workspace_id": "w3", "user": "sam"},
		{"path": "scripts/player.gd", "kind": "at", "change": "modified", "workspace_id": "w3", "user": "sam"}]}]})
	state.apply_payload(sub)
	assert(state.get_editors("art/hero.png").size() == 1, "subtree covers files inside")
	assert(state.get_editors("artwork/x.png").is_empty(), "subtree prefix needs a separator")
	assert(state.get_editors("levels/main.tscn").is_empty(), "old payload replaced")
	var htm := FxvSettings.EDIT_WARNINGS_HARD_TO_MERGE
	assert(state.get_edited_paths(htm) == ["art/"], "hard-to-merge mode hides .gd: %s" % [state.get_edited_paths(htm)])
	assert(state.get_flagged_editors("scripts/player.gd", htm).is_empty(), ".gd not flagged in hard-to-merge mode")
	assert(state.get_flagged_editors("art/hero.png", htm).size() == 1, "file in subtree flagged")
	assert(state.get_edited_paths(FxvSettings.EDIT_WARNINGS_ALL) == ["art/", "scripts/player.gd"], "all mode lists everything")
	assert(state.get_edited_paths(FxvSettings.EDIT_WARNINGS_OFF).is_empty(), "off mode lists nothing")
	state.clear()
	assert(state.get_editors("art/hero.png").is_empty(), "clear empties subtrees")

	var text := FxvContextMenu.format_who_edits(["levels"], payload)
	assert(text.find("3 files changed inside") != -1 and text.find("(stale)") != -1, "who edits text: " + text)
	var unshared := FxvDto.EditsPayload.from_dict({"shared": false, "patterns": []})
	assert(FxvContextMenu.format_who_edits(["a.tscn"], unshared).find("does not share") != -1, "unshared text")
	var empty := FxvDto.EditsPayload.from_dict({"shared": true, "patterns": []})
	assert(FxvContextMenu.format_who_edits(["a.tscn"], empty).begins_with("Nobody else"), "empty text")
	print("Edit awareness OK")
