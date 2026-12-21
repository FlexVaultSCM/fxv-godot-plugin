# FlexVault Godot Plugin (`fxv-godot-plugin`)

Godot Engine 4.x Editor Version Control plugin for [FlexVault](https://fxv.dev). Integrates the `fxv` CLI directly into the Godot Editor.

---

## Requirements

* **Godot**: Godot 4.0, 4.1, 4.2, 4.3+.
* **FlexVault CLI**: `fxv` binary version `0.14.0` to `< 2.0.0` installed and accessible (or configured via Editor Settings).

---

## Installation

### Option 1: Release Archive
1. Download the latest release `.zip` (`fxv-godot-plugin.zip`) from [GitHub Releases](https://github.com/FlexVaultSCM/fxv-godot-plugin/releases).
2. Extract the `addons/flexvault/` folder into your Godot project's root `addons/` directory:
   ```text
   res://
   └── addons/
       └── flexvault/
           ├── plugin.cfg
           ├── flexvault_plugin.gd
           ├── core/
           └── ui/
   ```
3. In the Godot Editor, open **Project -> Project Settings -> Plugins** and check **Enable** for FlexVault.

---

## Configuration

Settings can be customized in **Editor -> Editor Settings -> Version Control -> FlexVault**:
* **CLI Executable Path** (`version_control/flexvault/binary_path`): Custom path to `fxv.exe` (Windows) or `fxv` (Linux/macOS). Leave empty for auto-discovery from standard paths and `PATH`.
* **Diff Tool** (`version_control/flexvault/diff_tool`): Custom visual diff utility. Leave empty to use `FXV_DIFF_TOOL` / `DIFF` environment variables or auto-detection (VS Code, Beyond Compare, KDiff3, etc.).
* **Timeout Seconds** (`version_control/flexvault/timeout_seconds`): Timeout in seconds for read-only CLI commands (`status`, `history`, `cat`). Set to `0` (default) to wait indefinitely without interrupting operations.
* **Default Resolve Preference** (`version_control/flexvault/default_resolve_preference`): Default conflict resolution mode when resolving merge conflicts: `Ask Each Time` (default), `Keep Mine`, or `Take Theirs`.
* **Periodic Snapshot Interval** (`version_control/flexvault/periodic_snapshot_seconds`): Interval in seconds between periodic background auto-snapshots while uncommitted edits exist (defaults to 300 seconds / 5 minutes; set to `0` to disable).
* **Fetch Period** (`version_control/flexvault/fetch_period_seconds`): Interval in seconds between periodic background `fxv fetch` attempts to pull remote metadata (defaults to 120 seconds; set to `0` to disable).
* **Check for Updates** (`version_control/flexvault/check_for_updates`): Automatically check for new plugin releases from GitHub and display update notifications (enabled by default).
* **Edit Warnings** (`version_control/flexvault/edit_warnings`): Which files to flag when another workspace has snapshotted edits to them: `Off`, `Hard-to-Merge Files` (default; scenes, resources and binary assets), or `All Files`.

---

## Features

* **Dockable Bottom Panel ("FlexVault")**:
  * **Changes View**: Displays all modified, added, deleted, and conflicted files with color-coded status badges and file sizes.
  * **Automatic Snapshotting**: Local checkpoints (`fxv snapshot`) are taken automatically on high-entropy editor operations (bulk reimports, large scene edits, file/folder deletions) and periodically while changes are pending, so there's nothing manual to remember.
  * **Publishing**: Publish your local draft changes to the central repository (`fxv publish`); Publish also takes a final snapshot first, so it always captures the current workspace state.
  * **Revert**: Revert selected files and their companion Godot `.import` and `.uid` metadata files back to their published base state.
  * **Diff Support**: Diff modified files against their published or local snapshot base revision in an external visual diff viewer.
  * **Conflict Resolution**: Inline `[Resolve (Mine)]` and `[Resolve (Theirs)]` actions for merge conflict resolution.
  * **Workspace Synchronization**: One-click synchronization (`fxv sync`) to pull latest revisions from remote and rebase local drafts.
  * **Branch Swapping**: View and switch branches directly from the toolbar menu (`fxv branch switch`), with safety pre-checks and filesystem re-scanning.
  * **History & Revision Jumping**: Browse repository commit history (revisions, authors, commit descriptions, commit hashes) and jump to any historical revision (`fxv goto`).
* **Edit Awareness**:
  * Shows how many files other workspaces are editing (from `fxv edits`), marks your changed files that someone else is also editing, and warns once when you open or save one.
  * **Project > Tools > FlexVault: Who Else Is Editing Selection?** asks the server who is editing the selected files.
  * Edit state is advisory and only covers snapshotted edits in workspaces that share it.
* **Companion File Atomicity**:
  * Automatically coordinates Godot engine companion files (`.import` and `.uid`) whenever files are reverted or resolved to prevent broken resource links.
* **Mutation Safety Guards**:
  * Blocks mutating operations when a scene is running in the editor.
  * Automatically saves open scenes before workspace file mutations.

---

## Feedback & Support

Bug reports and feedback are welcome on the [FlexVault Discord](https://fxv.dev/discord).
For documentation, see [docs.fxv.dev/how-to/godot-plugin/](https://docs.fxv.dev/how-to/godot-plugin/).
