@tool
class_name FxvContextMenu
extends RefCounted

## FlexVault actions that operate on the current selection in Godot's FileSystem dock.
##
## Godot's FileSystemDock has no supported API for adding entries to its native
## right-click menu prior to Godot 4.3's EditorContextMenuPlugin, so these are exposed
## under Project > Tools instead and act on FileSystemDock.get_selected_paths() at the
## moment they're invoked. This still removes the need to find the selected file again in
## the bottom dock's flat Changes list.

const MENU_REVERT: String = "FlexVault: Revert Selection"
const MENU_DIFF: String = "FlexVault: Diff Selection Against Base"
const MENU_RESOLVE_MINE: String = "FlexVault: Resolve Selection (Mine)"
const MENU_RESOLVE_THEIRS: String = "FlexVault: Resolve Selection (Theirs)"
const MENU_IGNORE: String = "FlexVault: Ignore Selection (.fxvignore)"
const MENU_WHO_EDITS: String = "FlexVault: Who Else Is Editing Selection?"

static var _confirm_dialog: ConfirmationDialog = null


static func register_actions(plugin: EditorPlugin) -> void:
	plugin.add_tool_menu_item(MENU_REVERT, Callable(FxvContextMenu, "_on_revert"))
	plugin.add_tool_menu_item(MENU_DIFF, Callable(FxvContextMenu, "_on_diff"))
	plugin.add_tool_menu_item(MENU_RESOLVE_MINE, Callable(FxvContextMenu, "_on_resolve").bind("mine"))
	plugin.add_tool_menu_item(MENU_RESOLVE_THEIRS, Callable(FxvContextMenu, "_on_resolve").bind("theirs"))
	plugin.add_tool_menu_item(MENU_IGNORE, Callable(FxvContextMenu, "_on_ignore"))
	plugin.add_tool_menu_item(MENU_WHO_EDITS, Callable(FxvContextMenu, "_on_who_edits"))


static func unregister_actions(plugin: EditorPlugin) -> void:
	plugin.remove_tool_menu_item(MENU_REVERT)
	plugin.remove_tool_menu_item(MENU_DIFF)
	plugin.remove_tool_menu_item(MENU_RESOLVE_MINE)
	plugin.remove_tool_menu_item(MENU_RESOLVE_THEIRS)
	plugin.remove_tool_menu_item(MENU_IGNORE)
	plugin.remove_tool_menu_item(MENU_WHO_EDITS)
	if _confirm_dialog != null:
		_confirm_dialog.queue_free()
		_confirm_dialog = null
	if _info_dialog != null and is_instance_valid(_info_dialog):
		_info_dialog.queue_free()
	_info_dialog = null


static func _get_selected_repo_paths() -> Array:
	var dock := EditorInterface.get_file_system_dock()
	if dock == null:
		return []
	var repo_root := FxvSettings.get_repository_root()
	var project_root := FxvSettings.get_project_root()
	var out: Array = []
	for p in dock.get_selected_paths():
		var rel := FxvMetaHelper.to_repo_relative_path(str(p), repo_root, project_root)
		if not rel.is_empty():
			out.append(rel)
	return out


static func _expand_selection(paths: Array) -> Array:
	var repo_root := FxvSettings.get_repository_root()
	var known: Array = []
	for item in FxvStateCache.get_instance().get_changed_files():
		known.append(item.path)
	return FxvMetaHelper.expand_with_companions(paths, repo_root, known)


static func _on_revert() -> void:
	if not FxvSettings.is_in_flexvault_repository():
		return
	var paths := _get_selected_repo_paths()
	if paths.is_empty():
		push_warning("[FlexVault] Select one or more files in the FileSystem dock first.")
		return

	var expanded := _expand_selection(paths)
	_confirm(
		"Revert %d selected item(s) to their published base? Uncommitted changes will be lost." % expanded.size(),
		func() -> void:
			if not FxvSafetyGuards.ensure_safe_to_mutate("Revert"):
				return
			FxvRunner.revert_async(expanded, func(res: FxvRunner.FxvResult) -> void:
				if res.success:
					FxvStateCache.get_instance().refresh()
					EditorInterface.get_resource_filesystem().scan()
				else:
					push_error("[FlexVault] Revert failed: " + res.error_message)
			)
	)


static func _on_diff() -> void:
	if not FxvSettings.is_in_flexvault_repository():
		return
	var paths := _get_selected_repo_paths()
	if paths.is_empty():
		push_warning("[FlexVault] Select a single file in the FileSystem dock first.")
		return
	if FxvDiffHelper.diff_file_against_base(paths[0]) == FxvDiffHelper.DiffResult.UNCHANGED:
		push_warning("[FlexVault] '%s' has no differences against its base revision." % paths[0])


static func _on_resolve(mode: String) -> void:
	if not FxvSettings.is_in_flexvault_repository():
		return
	var paths := _get_selected_repo_paths()
	if paths.is_empty():
		push_warning("[FlexVault] Select one or more conflicted files in the FileSystem dock first.")
		return

	var expanded := _expand_selection(paths)
	var action_name := "Keep Mine" if mode == "mine" else "Take Theirs"
	_confirm(
		"Resolve %d selected file(s) with action: %s? This clears their conflict state." % [expanded.size(), action_name],
		func() -> void:
			if not FxvSafetyGuards.ensure_safe_to_mutate("Resolve"):
				return
			FxvRunner.resolve_async(mode, expanded, func(res: FxvRunner.FxvResult) -> void:
				if res.success:
					FxvStateCache.get_instance().refresh()
					EditorInterface.get_resource_filesystem().scan()
				else:
					push_error("[FlexVault] Resolve failed: " + res.error_message)
			)
	)


## Asks the server (not the cached state) who else is editing the selected files or folders.
static func _on_who_edits() -> void:
	if not FxvSettings.is_in_flexvault_repository():
		return
	var paths := _get_selected_repo_paths()
	if paths.is_empty():
		push_warning("[FlexVault] Select one or more files or folders in the FileSystem dock first.")
		return
	FxvRunner.edits_async(paths, false, func(res: FxvRunner.FxvResult) -> void:
		if not res.success:
			push_error("[FlexVault] Could not check who is editing: " + res.error_message)
			return
		var payload := res.data as FxvDto.EditsPayload
		_show_info(format_who_edits(paths, payload))
		if payload != null:
			FxvEditState.get_instance().refresh()
	)


## Text for the "Who else is editing" dialog.
static func format_who_edits(paths: Array, payload: FxvDto.EditsPayload) -> String:
	if payload == null or not payload.shared:
		return "This workspace does not share edit state with others (local-only, or the server does not support it yet), so FlexVault cannot tell who else is editing."
	if payload.entries.is_empty():
		return "Nobody else has snapshotted edits to %s." % (paths[0] if paths.size() == 1 else "the %d selected items" % paths.size())
	var lines: Array = []
	for e in payload.entries:
		var target := e.path if not e.path.is_empty() else "(workspace root)"
		var what := e.change if not e.change.is_empty() else "edited"
		if e.kind == "below" and e.files > 0:
			what = "%d file%s changed inside" % [e.files, "" if e.files == 1 else "s"]
		lines.append("%s: %s by %s%s" % [target, what, e.describe(), " (stale)" if e.workspace_stale else ""])
	return "Edits by other workspaces:\n\n" + "\n".join(lines)


static var _info_dialog: AcceptDialog = null


static func _show_info(message: String) -> void:
	if _info_dialog == null or not is_instance_valid(_info_dialog):
		_info_dialog = AcceptDialog.new()
		_info_dialog.title = "FlexVault"
		EditorInterface.get_base_control().add_child(_info_dialog)
	_info_dialog.dialog_text = message
	_info_dialog.popup_centered()


static func _on_ignore() -> void:
	if not FxvSettings.is_in_flexvault_repository():
		return
	var paths := _get_selected_repo_paths()
	if paths.is_empty():
		push_warning("[FlexVault] Select one or more files in the FileSystem dock first.")
		return

	var entries: Array = []
	for p in paths:
		entries.append(p)
		entries.append(FxvMetaHelper.get_companion_import_path(p))
		entries.append(FxvMetaHelper.get_companion_uid_path(p))

	var repo_root := FxvSettings.get_repository_root()
	_confirm(
		"Add %d selected item(s) and their companion .import/.uid files to .fxvignore?" % paths.size(),
		func() -> void:
			var added := _append_unique_lines(repo_root.path_join(".fxvignore"), entries)
			var gitignore_path := repo_root.path_join(".gitignore")
			if FileAccess.file_exists(gitignore_path):
				_append_unique_lines(gitignore_path, entries)
			print("[FlexVault] Appended %d path(s) to .fxvignore" % added)
	)


## Reads file_path and returns its raw content plus a set of its stripped, non-empty lines.
static func _read_lines(file_path: String) -> Dictionary:
	var result := {"content": "", "lines": {}}
	if FileAccess.file_exists(file_path):
		var reader := FileAccess.open(file_path, FileAccess.READ)
		if reader != null:
			var content := reader.get_as_text()
			reader.close()
			result.content = content
			for line in content.split("\n"):
				var trimmed := line.strip_edges()
				if not trimmed.is_empty():
					result.lines[trimmed] = true
	return result


## Appends any lines not already present in the file. Returns how many were added.
static func _append_unique_lines(file_path: String, lines: Array) -> int:
	var file := _read_lines(file_path)
	var existing: Dictionary = file.lines
	var needs_leading_newline: bool = not file.content.is_empty() and not file.content.ends_with("\n")

	var to_add: Array = []
	for line in lines:
		var trimmed := str(line).strip_edges()
		if not trimmed.is_empty() and not existing.has(trimmed):
			to_add.append(trimmed)
			existing[trimmed] = true

	if to_add.is_empty():
		return 0

	var writer := FileAccess.open(file_path, FileAccess.READ_WRITE if FileAccess.file_exists(file_path) else FileAccess.WRITE)
	if writer == null:
		push_error("[FlexVault] Could not open '%s' for writing." % file_path)
		return 0
	writer.seek_end()
	if needs_leading_newline:
		writer.store_line("")
	for line in to_add:
		writer.store_line(line)
	writer.close()
	return to_add.size()


static func _confirm(message: String, on_confirmed: Callable) -> void:
	if _confirm_dialog == null:
		_confirm_dialog = ConfirmationDialog.new()
		_confirm_dialog.title = "FlexVault"
		EditorInterface.get_base_control().add_child(_confirm_dialog)

	for connection in _confirm_dialog.confirmed.get_connections():
		_confirm_dialog.confirmed.disconnect(connection["callable"])
	_confirm_dialog.confirmed.connect(on_confirmed, CONNECT_ONE_SHOT)
	_confirm_dialog.dialog_text = message
	_confirm_dialog.popup_centered()
