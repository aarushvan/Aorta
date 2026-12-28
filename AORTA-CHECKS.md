# Aorta workflow checklist

Every test starts unrun. Record the build ID, OS and architecture, fixture, result and evidence for each run. Use Pass, Fail, Blocked or N/A with a reason. A blank or blocked cell never counts as a pass.

| ID | Action and expected result | Windows x64 | Mac arm64 |
| --- | --- | --- | --- |
| N01 | Build the same revision on clean runners. Launch a native window, resize, paste, switch focus and relaunch. | Unrun | Unrun |
| N02 | Open from Explorer or Finder and the CLI with a path containing spaces and non-ASCII characters. Resolve the same file once. | Unrun | Unrun |
| E01 | Edit Hindi, emoji, combining marks, tabs and mixed line endings. Undo, save and confirm the original bytes. | Unrun | Unrun |
| E02 | Shorten a line in one view, reactivate a second view and type. Caret and folds remain valid, with one shared undo history. | Unrun | Unrun |
| E03 | Delay saving revision 10, type revision 11 and finish the earlier save. The newer revision stays dirty and recoverable. | Unrun | Unrun |
| E04 | Force a write failure, external edit, failed Save As and crash. Recover the unsaved copy without overwriting external edits. | Unrun | Unrun |
| E05 | Open an untrusted workspace. Search and edit without starting project processes. Require approval before executing configured tools. | Unrun | Unrun |
| E06 | Use the native file picker shortcut, open Aorta source and check a deliberate error. Jump to the correct character, fix, save and rerun. Reject stale diagnostics. | Unrun | Unrun |
| E07 | Use keyboard-only commands, cancel a chord, complete IME composition and return from the palette. Verify focus, selection and scroll with Narrator or VoiceOver. | Unrun | Unrun |
| E08 | Import a copied VS Code profile. Report unsupported shortcuts and settings. Undo import and verify the original profile is untouched. | Unrun | Unrun |
| E09 | Resize a terminal, interrupt a command, close it and check for orphan processes. Verify copy and interrupt shortcuts separately. | Unrun | Unrun |
| E10 | Replay 10,000 seeded edits. Measure typing during indexing, delayed saves and compiler startup. Attach raw runs and compare to the plan’s budgets. | Unrun | Unrun |
| P01 | Install offline without development tools. Launch, edit and save. Missing compiler produces a setup message only when language tooling is requested. | Unrun | Unrun |
| P02 | Upgrade with unsaved changes. Cancel once, complete once and simulate a failed upgrade. Verify rollback, settings and recovery. | Unrun | Unrun |
| P03 | Remove Aorta. Verify owned integration cleanup, preserved settings, unchanged file defaults and intact projects. | Unrun | Unrun |
| W01 | Run setup as a standard user. Test each optional shortcut, PATH and Explorer action. Verify the public installer and app signatures. | Unrun | N/A — Windows |
| W02 | Extract the portable ZIP and run from a writable folder. Confirm no installation or registry changes are required. | Unrun | N/A — Windows |
| M01 | Install separately from quarantined DMG and PKG downloads. Confirm signatures, notarization, Gatekeeper acceptance and Finder launch. | N/A — Mac | Unrun |
| M02 | Exercise Cmd+W, Cmd+Q, Dock reopen, app menus, full screen, Retina display changes, trackpad scrolling and Option navigation. | N/A — Mac | Unrun |
| M03 | Test file changes on both APFS case modes, Unicode filenames, symlinks, executable mode preservation and zsh from Finder launch. | N/A — Mac | Unrun |

## Comparison record

For every comparison, record the exact VS Code, RSCode and Aorta versions. Execute the same fixture with isolated profiles. Capture observed behavior separately from timing. Explain intentional differences, including the absence of a JavaScript extension host. Use a separate result sheet per OS and CPU.

| Date | Test ID | OS and CPU | Editor and version | Expected | Observed | Result | Evidence or issue |
| --- | --- | --- | --- | --- | --- | --- |
| | | | | | | | |
