# FXV-137: Godot: Message "History Loaded" says number of commits incorrectly

https://linear.app/flexvault/issue/FXV-137/godot-message-history-loaded-says-number-of-commits-incorrectly

**Problem:** The status label shows "History loaded (N commits)." where N is the number of rows `fxv history -n 50` returns, which includes the draft revisions made by snapshots. A workspace with 1 published revision and 3 drafts shows "4 commits".

**Fix:** In `addons/flexvault/ui/fxv_bottom_dock.gd`, change the completion message to "History loaded." The label still needs a completion message because `_load_history` sets "Loading history..." first.

**Tests:** None. `tests/run_godot_tests.gd` does not test history loading, and CI does not run that suite.
