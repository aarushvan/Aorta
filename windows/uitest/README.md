# Aorta Windows UI driver and editor smoke tests

This folder contains the repeatable UI smoke tests for disposable **Aorta editor** instances
(`Aorta\.blood\aorta-app.exe`, the Blood UI host) and the driver they use.

| File | Purpose |
| --- | --- |
| `AortaUiDriver.ps1` | Reusable driver: launch, posted input, UIA reads/actions, screenshots, file assertions. |
| `Guard-DesktopUiSmoke.ps1` | Explicit opt-in check (`Assert-AortaUiSmokeOptIn`) shared by every desktop smoke entry point. |
| `Smoke-Editor.ps1` | Core editor cases: `signature`, `multi`, `utf16`, `typing-save`, `undo-redo`, `tab-switch`, `find`, `close-tabs`, `close-window` (9 cases). |
| `Smoke-QuickOpen.ps1` | Quick Open and Go to Line (`Ctrl+G`): `quickopen-no-folder`, `quickopen-open-file`, `quickopen-navigate-escape`, `goto-line` (4 cases). |
| `Smoke-Replace.ps1` | Replace bar (`Ctrl+H`) and undo regression tests: `replace-one`, `replace-all-undo` (2 cases). |
| `Smoke-Sort.ps1` | Palette Sort Lines Ascending / Descending: `sort-ascending`, `sort-descending`, `sort-already-sorted` (3 cases). |
| `Smoke-Explorer.ps1` | Explorer sidebar tree: `open-folder`, `expand-folder`, `open-file`, `toggle-ignored` (4 cases). |
| `Smoke-Commands.ps1` | Editor commands via `Ctrl+Shift+P` palette: `transform-uppercase`, `join-lines`, `trim-trailing`, `delete-duplicates`, `transpose-letters`, `sort-lines-ascending` (6 cases). |
| `Smoke-Theme.ps1` | Color theme switching via `Ctrl+Shift+P`: `theme-cycle-render`, `theme-cycle-all-20`, `theme-edit-save-after-switch` (3 cases). |
| `Smoke-Extensions.ps1` | Local Extensions view with a tiny VSIX: `extensions-open`, `search-details`, `enable-disable-uninstall`, `unsupported-honest` (4 cases). |
| `Smoke-Search.ps1` | Search sidebar (`Ctrl+Shift+F` / `Ctrl+Shift+H`): `search-results`, `open-hit`, `no-match`, `replace-field` (4 cases). |
| `Smoke-Terminal.ps1` | Integrated terminal (`Ctrl+`\`): `open-prompt`, `echo-output`, `toggle-keeps-session`, `close-tab-hides`, `clean-close` (5 cases). |
| `Smoke-Settings.ps1` | Settings modal (`mods/settingsui` in the app, disposable `AORTA_DATA_DIR`): `settings-open-search-change-close` — Ctrl+, opens it, search "font size", change it to 20, check `User/settings.json` and the redrawn editor, Escape closes and returns focus (1 case). |
| `_probe_*.ps1`, `_probe_*.png` | Earlier one-off probes; not part of the smoke suite and not invoked by it. |

`Aorta-Scratch.exe` (the old `windows\desktop.blood` native `EDIT` host) and the CLI preview
(`Test-Preview.ps1`) are different programs and are not exercised here.

## Desktop opt-in (off by default)

These scripts open real editor windows on the current desktop, so they refuse to run unless the
environment variable `AORTA_UI_SMOKE_OPT_IN` is exactly `1`. Every `Smoke-*.ps1`, `Run-AllSmoke.ps1`,
`Stability.ps1`, `Compare-Editors.ps1`, `windows\Test-Desktop.ps1`,
`windows\Build-App.ps1 -Smoke`, and `Start-AortaApp` checks the shared guard in
`Guard-DesktopUiSmoke.ps1` before launching anything. Without the opt-in the command exits
non-zero with instructions and no window opens. `-List` works without the opt-in, and default
builds, headless tests, and the CLI preview tests never need it.

```powershell
$env:AORTA_UI_SMOKE_OPT_IN = '1'
powershell -NoProfile -ExecutionPolicy Bypass -File Aorta\windows\uitest\Smoke-Editor.ps1
Remove-Item Env:\AORTA_UI_SMOKE_OPT_IN   # drop it when done
```

Child processes inherit the variable, so setting it once also covers `Run-AllSmoke.ps1` and the
`Smoke-*.ps1` processes it starts. Keep it scoped to the shell that should run the desktop tests.

## Shared options

Every `Smoke-*.ps1` script uses `[CmdletBinding()]` and supports the same parameters:

| Option | Purpose |
| --- | --- |
| `-Exe <path>` | Editor executable. Default: `..\..\.blood\aorta-app.exe` relative to `windows\uitest\`. |
| `-Test <names>` | Run only the named cases (comma-separated). Default: all cases in the script. |
| `-List` | Print the script's case names (one per line) and exit `0`. |
| `-Keep` | Keep the disposable `%TEMP%` fixture directory and print its path. |
| `-Verbose` | Print case progress (provided by `[CmdletBinding()]`). |

## Run

```powershell
# opt in once for this shell (required for every desktop run below)
$env:AORTA_UI_SMOKE_OPT_IN = '1'

# run one script (example)
powershell -NoProfile -ExecutionPolicy Bypass -File Aorta\windows\uitest\Smoke-Editor.ps1

# run one or more cases
powershell -NoProfile -ExecutionPolicy Bypass -File Aorta\windows\uitest\Smoke-Editor.ps1 -Test find,close-window

# run against another build
powershell -NoProfile -ExecutionPolicy Bypass -File Aorta\windows\uitest\Smoke-Editor.ps1 -Exe path\to\aorta-app.exe

# list case names / keep fixtures for inspection
powershell -NoProfile -ExecutionPolicy Bypass -File Aorta\windows\uitest\Smoke-Editor.ps1 -List   # no opt-in needed
powershell -NoProfile -ExecutionPolicy Bypass -File Aorta\windows\uitest\Smoke-Editor.ps1 -Test typing-save -Keep

# run all smoke scripts in sequence via the master runner (timeout, exit codes, summary table)
powershell -NoProfile -ExecutionPolicy Bypass -File Aorta\windows\uitest\Run-AllSmoke.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File Aorta\windows\uitest\Run-AllSmoke.ps1 -Filter Smoke-Editor.ps1 -Exe path\to\aorta-app.exe -TimeoutSeconds 600
```

`Run-AllSmoke.ps1` accepts `-Exe`, `-Test`, `-Filter`, `-TimeoutSeconds` (default 300),
`-StopOnFailure`, `-Keep`, and `-List`; see `windows\SMOKE-TESTS.md` for the full table.

Exit code is `0` only when every selected case passes (`1` otherwise); each case is independent
(own process, own fixture directory) so one failure does not leave state for the next.

## Safety contract

- **Opt-in only.** Desktop smoke runs start only when `AORTA_UI_SMOKE_OPT_IN=1` is set
  explicitly (see "Desktop opt-in" above); otherwise every entry point and `Start-AortaApp`
  refuses before creating a fixture or launching `aorta-app.exe`.
- **Disposable inputs only.** Every run creates `%TEMP%\aorta-uitest-<id>\` and writes fixtures
  inside it. The editor is only passed those paths. A sibling `sentinel-not-opened.txt` is never
  opened and is re-checked after every case; the whole directory is removed at the end unless
  `-Keep` is given. No user project, profile, or settings location is read or written by the tests.
- **No focus stealing.** Instances are started with `Start-AortaApp -NoActivate`
  (`STARTF_USESHOWWINDOW` + `SW_SHOWNOACTIVATE`), so the host's first `ShowWindow(SW_SHOW)` does not
  activate the window. `Start-Editor` and `Wait-Title` assert the editor is never
  `GetForegroundWindow()`.
- **No unrelated-window input.** Keys, text, mouse messages, `WM_CLOSE` and chords are posted only
  to the `BloodUiWindowClass` handle found for the process this run started. UIA patterns are
  invoked on nodes from that window's own tree. `SendInput` is never called, the real mouse and
  keyboard are never touched, and the foreground window's input queue is never attached.
- **Only the started process is stopped.** `Stop-AortaApp` acts on the `Process` object recorded
  in the session (post `WM_CLOSE`, bounded wait, then kill that same process). Failure cleanup uses
  `-Force` on that object only.
- **One UI run at a time, machine-wide.** `Start-AortaApp` waits for and takes a machine-wide
  named mutex, `Global\AortaUiSmokeRunLock.v1`, before launching the editor; `Stop-AortaApp`
  releases it as soon as that editor process has exited, so it is never held between cases. A
  second run (another suite, another worktree, another user on the same PC) waits at
  `Start-AortaApp` instead of opening a second editor window that could compete for keyboard
  focus. The default wait is 10 minutes (`-TimeoutMs` on `Enter-AortaUiRunLock`, or
  `AORTA_UI_LOCK_TIMEOUT_MS`); a timeout fails that case with a clear message. The mutex is owned
  by a dedicated thread, so if a run crashes, is killed or times out, Windows abandons the mutex
  and the next waiter takes it over (`recovered-after-crash`) — it can never stay stuck.
  `Enter-AortaUiRunLock`, `Exit-AortaUiRunLock` and `Get-AortaUiRunLockDepth` are exported
  for scripts that need to hold it around a launch made outside `Start-AortaApp`.
- **Desktop only.** The tests need the current interactive desktop. They do not run over a locked
  screen or a different session.

## What the cases cover

| Case | Steps and checks |
| --- | --- |
| `typing-save` | Open two fixtures; `two.txt` is active. Post `WM_CHAR` `XYZ`: caret status moves 1 â†’ 4, the tab's dirty dot appears, both files on disk stay unchanged. `Ctrl+S`: status `Saved two.txt`, file bytes become `XYZâ€¦`, dirty dot clears, inactive `one.txt` is untouched. |
| `undo-redo` | Type `abc` as one undoable run (caret 1 â†’ 4, dirty). `Ctrl+Z` returns caret to 1 and clears dirty without writing. `Ctrl+Y` redoes (caret 4, dirty). `Ctrl+Z` again. |
| `tab-switch` | Click tab `one.txt` through UIA Invoke, type `ONE`; switch to `two.txt`, type `TWO`; `Ctrl+S` writes only `two.txt` while `one.txt` remains dirty and unchanged on disk. Switch back: `one.txt` still has its edit at column 4; `Ctrl+S` writes it. |
| `find` | `Ctrl+F` opens the in-window find bar (`Edit [Find]`, `Next`, `Close`). Typing `zzz` into the focused query shows `No match for zzz` and no dirty state. Clear with Backspace, type `second`: `6 selected`, caret `Line 2, column 7`. `Next` â†’ `Line 3, column 13` (match end); Shift+Enter â†’ previous match; `Next`; plain Enter wraps to the first match. `Close` removes the bar; files unchanged. |
| `close-tabs` | Make `two.txt` dirty, click its `â—` close button: in-window bar `Save changes to two.txt?` with `Save`, `Don't save`, `Cancel`; process stays alive and file unwritten. `Cancel` keeps the dirty tab and closes the bar. Close again â†’ `Don't save`: tab disappears, `one.txt` becomes active, `two.txt` on disk unchanged. Close clean `one.txt` (`Ã—`): no prompt, title `Aorta`, empty-state `Open file` shown. With nothing dirty, `WM_CLOSE` exits with code `0`. |
| `close-window` | With dirty `one.txt`, `WM_CLOSE` shows the same in-window closing bar instead of exiting or dropping data. `Save` writes `ZZâ€¦` to disk and then exits with code `0`. |

Observation details that matter when maintaining the tests:

- The editor canvas (document text and caret position) is not exposed through UIA. Tests verify
  document state through the status-bar `Text` nodes (`Line L, column C`, `N selected`,
  `No match for â€¦`, `Saved <name>`, `Saved`/error notices) plus exact UTF-8 file bytes on disk.
- UIA exposes only the tab buttons (`Button` named after the file), the tab close buttons
  (`Ã—` U+00D7 when clean, `â—` U+25CF when dirty), the find bar (`Edit [Find]`, `Next`, `Close`),
  the closing bar (`Save changes to <name>?`, `Save`, `Don't save`, `Cancel`), the empty-state
  buttons, and the status texts. `Send-AortaWheel`, drag and raw mouse clicks are available in the
  driver but are not needed by, and not covered in, these six cases.
- Tab switching and button actions use the editor's own UI Automation `Invoke` pattern, not
  simulated clicks.
- Typed text is posted as `WM_CHAR` code units; the host assembles surrogate pairs itself, so keep
  fixtures ASCII when assertions use column numbers.
- In the editor a run of non-space typed characters is one undo step; space breaks the run. The
  undo case types `abc` without spaces for that reason.

### Keyboard chords (`Ctrl+â€¦`)

The host computes modifiers with `GetKeyState()`, which posted key messages do not change, so
`Send-AortaKey -Modifiers @('ctrl')` does **not** trigger Ctrl+s, Ctrl+z, Ctrl+f etc. (verified:
posted Ctrl+S leaves the file unwritten).

`Send-AortaChord -Session $s -Key 's' -Modifiers @('ctrl')` handles this without global input:

1. It checks that `$Session.Hwnd` belongs to `$Session.Pid` (never another process).
2. It calls `AttachThreadInput` between the current PowerShell thread and that window's UI thread
   only, saves the current keyboard state with `GetKeyboardState`, sets the requested modifier
   bits (Ctrl, Shift, Alt, Win) with `SetKeyboardState`, posts the key down/up to the session
   window, and flushes the UI thread so the key is consumed while the modifiers are visible.
3. In `finally` it restores the saved keyboard state and detaches. It does not call `SendInput`,
   `SetForegroundWindow` or `SetFocus`, and does not touch the foreground window's queue.

Ctrl chords (`Ctrl+S`, `Ctrl+Z`, `Ctrl+Y`, `Ctrl+F`, `Ctrl+Tab`, `Ctrl+Shift+Tab`) were verified
through this path. Plain `Send-AortaKey -Modifiers @('shift')` was verified for Shift+Enter in the
find bar; keyboard shortcuts that rely on Ctrl should always use `Send-AortaChord`.

## Tested vs pending

Tested on 2026-12-23 (Windows 11 x64, `Microsoft Windows NT 10.0.26300.0`, Windows PowerShell
5.1.26100.10248), against `Aorta\.blood\aorta-app.exe`
SHA-256 `1659794027E91FC03D79D20D267EED53D89DC8C14178265C8A3D6BE032CD4657`:

- `typing-save`, `undo-redo`, `tab-switch`, `find`, `close-tabs`, `close-window` â€” **Pass**, in two
  consecutive full runs (6/6 each, ~33â€“34 s per run) and isolated `-Test find`, `-Test typing-save`
  runs. No `aorta-app` process was left behind and the disposable fixture directories were
  removed. `-List` and `-Keep` were also exercised.
- These results describe that build and OS only. They are smoke checks, not the full
  `AORTA-CHECKS.md` matrix.

Pending / not covered here:

- `Ctrl+W` / `Ctrl+Shift+P` palette, Replace, Save As / Open dialogs, folder tree, sidebar, tab
  overflow, drag-reorder, mouse selection, wheel scrolling, and screenshot checks.
- Unsaved-tab `Save` button in the closing bar (the window-close `Save` path is covered; the tab
  `Cancel` and `Don't save` paths are covered).
- Save failure, external-change conflict, read-only/disk-full paths, crash recovery, large files.
- Non-ASCII / emoji / combining-mark typing, CRLF and mixed line endings, tabs, indentation,
  auto-pair behavior, IME composition, keyboard layouts other than the test machine's, high-DPI /
  multi-monitor scaling, minimized/restored and occlusion behavior, and non-interactive desktops.
- Editing behavior with more than two tabs or repeated runs against the same instance (each case
  uses a fresh process by design).
- The legacy `Aorta-Scratch.exe` host, the CLI preview, and installer checks in
  `windows\SMOKE-TESTS.md`.
