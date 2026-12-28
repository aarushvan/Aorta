# Aorta Windows installer smoke tests

These checks cover `Aorta.iss` (product name Aorta) and the portable ZIP produced by
`Build-Release.ps1`. They have **not** been run here: `ISCC.exe` was not installed, nothing was
downloaded or installed, and the setup was not executed on the build PC. Record the setup version,
test account, Windows build and pass/fail evidence for each run on a disposable standard
(non-administrator) Windows x64 test account or VM.

## Preparation

Run from `Aorta\windows` after `Build-Release.ps1` and (on a machine with Inno Setup 6.3+)
`iscc` have produced the installer:

```powershell
$setup = "..\dist\installer\Aorta-Setup-0.1.0-x64.exe"
$root = Join-Path $env:LOCALAPPDATA "Programs\Aorta"
$programs = [Environment]::GetFolderPath('Programs')
$desktop = [Environment]::GetFolderPath('Desktop')

# Before installing: record user PATH, defaults and existing uninstall entries.
$pathBefore = [Environment]::GetEnvironmentVariable('Path', 'User')
Get-ItemProperty HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\* -ErrorAction SilentlyContinue |
  Where-Object DisplayName -like 'Aorta*' | Select-Object DisplayName, DisplayVersion, InstallLocation

# Sentinels outside the install directory prove user data survives upgrade and uninstall.
$dataSentinel = Join-Path $env:LOCALAPPDATA "Aorta\installer-smoke-sentinel.txt"
New-Item -ItemType Directory -Force (Split-Path $dataSentinel) | Out-Null
Set-Content $dataSentinel "preserve across upgrade and uninstall"
$projectSentinel = Join-Path $env:TEMP "aorta-smoke-project\main.blood"
New-Item -ItemType Directory -Force (Split-Path $projectSentinel) | Out-Null
Set-Content $projectSentinel "// preserve across upgrade and uninstall"
```

## Checks

| ID | Action | Expected result | Result |
| --- | --- | --- | --- |
| B01 | Compile `Aorta.iss` with a valid local x64 `..\dist\windows-x64\Aorta.exe` and `ISCC.exe` 6.3+. | `ISCC` exits 0 and writes `dist\installer\Aorta-Setup-<version>-x64.exe`; the script contains no `[Code]` section. | Not run (ISCC absent) |
| B02 | Inspect the setup EXE's version metadata: `(Get-Item $setup).VersionInfo`. | `FileVersion` / `ProductVersion` are the four-part `AppNumericVersion`; product name is `Aorta`; description is `Aorta Setup`. | Not run |
| B03 | Run `ISCC` with the default `SourceExe` when `dist\windows-x64\Aorta.exe` is missing. | Compilation fails with a missing-source error; no setup EXE is produced. | Not run |
| I01 | As a standard user, run the setup from a local disk. Observe UAC, directory page, tasks page and Finish page. | No UAC/elevation prompt. Default directory is `%LOCALAPPDATA%\Programs\Aorta`. Desktop shortcut and "Open with Aorta" tasks are present and unchecked. Start Menu is not optional. | Not run |
| I02 | Finish setup with default tasks; inspect files and shortcuts. | `{app}` has `Aorta.exe`, `Aorta.ico`, `README.md`, `CODE-OSS-NOTICES.md` (plus Inno's uninstaller files). A `Aorta` shortcut exists under the user's Programs folder pointing to `{app}\Aorta.exe` with the icon. No desktop shortcut, and no `HKCU\Software\Classes\*\shell\Aorta`, `Directory\shell\Aorta` or `Applications\Aorta.exe` key exists. | Not run |
| I03 | Open Settings > Apps and launch the Start Menu shortcut. | One per-user `Aorta` entry with the expected version and icon. Aorta launches; the Finish-page launch option (if used) works. | Not run |
| I04 | Uninstall, then reinstall with the desktop task checked. | A desktop `Aorta` shortcut is created and launches the app. | Not run |
| I05 | Reinstall with "Open with Aorta" checked; right-click a text file and a folder in Explorer. | The context menu offers "Open with Aorta" for files and folders and both open the target in Aorta. Aorta appears in the Open With chooser for files. Default file associations are unchanged. All new keys are under `HKCU\Software\Classes`. User PATH is unchanged. | Not run |
| I06 | Upgrade in place with unsaved changes: run a newer setup with the same `AppId`; cancel once, then complete; test a declined close prompt. | Cancel leaves the old install working. Completing closes Aorta through Restart Manager without relaunching it, replaces files, keeps one `Aorta` Installed Apps entry and preserves task choices. Declining close or a locked executable stops setup without replacing the binary. Unsaved work is handled by the app's own close prompt. | Not run |
| I07 | During an interactive install, cancel before installation begins. | No Aorta files, shortcuts, registry keys or uninstall entry are left behind; sentinels are untouched. | Not run |
| U01 | Uninstall with Open With and desktop tasks previously selected. | No UAC. `Aorta.exe`, `Aorta.ico`, `README.md`, `CODE-OSS-NOTICES.md`, shortcuts, the Installed Apps entry and the `HKCU\Software\Classes` keys listed in I02 are removed. `$dataSentinel`, `$projectSentinel` and unrelated defaults/PATH are unchanged. | Not run |
| U02 | Add a user file inside `{app}` before uninstalling; then remove it and uninstall again. | The directory remains while a user-owned file is present; a fresh install/uninstall without extra files removes the directory. Sentinels remain. | Not run |
| P01 | Extract `dist\Aorta-<version>-windows-x64.zip` to a writable folder and run `Aorta.cmd`; edit and save a file. | No install, registry key, PATH entry or shortcut is created. Settings/session/recovery appear under `Aorta\data\` beside the executable; `%LOCALAPPDATA%\Aorta` is not created by this run. | Not run |
| P02 | Run `Aorta.exe` directly from the extracted folder without `AORTA_DATA_DIR`. | The editor opens, edits and saves; data goes to `%LOCALAPPDATA%\Aorta` until the app passes its executable directory to `aorta.store.locate` (known gap). | Not run |
| R01 | For a public release only: verify the setup and installed `Aorta.exe` with `Get-AuthenticodeSignature` / `signtool verify /pa /all`. | Valid timestamped signatures on both. A local unsigned build reports `NotSigned` and must not be presented as a signed public release. | Not run (unsigned) |

## Useful verification commands

```powershell
Get-ChildItem -Force $root | Select-Object Name, Length, LastWriteTime
Get-ItemProperty HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\* -ErrorAction SilentlyContinue |
  Where-Object DisplayName -like 'Aorta*' | Select-Object DisplayName, DisplayVersion, InstallLocation, UninstallString
Get-ChildItem 'HKCU:\Software\Classes\*\shell\Aorta','HKCU:\Software\Classes\Directory\shell\Aorta','HKCU:\Software\Classes\Applications\Aorta.exe' -ErrorAction SilentlyContinue
Get-ChildItem -Force $programs, $desktop -Filter 'Aorta*.lnk' -ErrorAction SilentlyContinue | Select-Object FullName
Get-AuthenticodeSignature $setup | Select-Object Status, StatusMessage
Get-AuthenticodeSignature '..\dist\windows-x64\Aorta.exe' | Select-Object Status, StatusMessage
```

Exit criteria: every applicable check recorded as Pass with evidence. Any failed preservation
check (sentinels, project, user-owned install-directory file, PATH, existing defaults) blocks
distribution.

## Desktop UI smoke runs: explicit opt-in

Desktop UI smoke runs open real Aorta windows on the current desktop, so they stay **off by
default** on this PC. Every desktop entry point calls `Assert-AortaUiSmokeOptIn` from
`uitest\Guard-DesktopUiSmoke.ps1` and refuses to run unless `AORTA_UI_SMOKE_OPT_IN` is exactly
`1`:

| Entry point | Guard position |
| --- | --- |
| `uitest\Smoke-*.ps1` | After `-List`, before any fixture or process is created. |
| `uitest\Run-AllSmoke.ps1` | After `-List`, before any child PowerShell process is started. |
| `uitest\Stability.ps1`, `uitest\Compare-Editors.ps1` | Before any app is launched or any input is sent. |
| `windows\Test-Desktop.ps1` (legacy `Aorta-Scratch.exe` host) | Before the scratch editor starts. |
| `windows\Build-App.ps1 -Smoke` | Before the build; a plain `Build-App.ps1` build never needs the opt-in. |
| `uitest\AortaUiDriver.ps1` `Start-AortaApp` | Last-line guard for any script launching through the driver. |

Set the variable only in the shell that should run the tests; child processes inherit it. The
guard throws with these instructions and exits non-zero when the opt-in is absent:

```powershell
# PowerShell: opt in for this shell, run one script or the master runner, then drop the opt-in
$env:AORTA_UI_SMOKE_OPT_IN = '1'
powershell -NoProfile -ExecutionPolicy Bypass -File Aorta\windows\uitest\Smoke-Editor.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File Aorta\windows\uitest\Run-AllSmoke.ps1
Remove-Item Env:\AORTA_UI_SMOKE_OPT_IN

# cmd.exe
set AORTA_UI_SMOKE_OPT_IN=1
powershell -NoProfile -ExecutionPolicy Bypass -File Aorta\windows\uitest\Run-AllSmoke.ps1
```

The opt-in is **not** needed for default builds (`Build-App.ps1`, `Build-Release.ps1`,
`Build-Scratch.ps1`, `tools\hb.ps1 ... build`), headless checks/tests (`tools\hb.ps1 ... check`
or `test --engine native`), the CLI preview tests (`Test-Preview.ps1`, `Measure-Preview.ps1`),
or any `-List` switch.

## Automated editor UI smoke tests

Repeatable UI smoke tests for disposable `aorta-app.exe` instances live in [uitest/README.md](uitest/README.md) (using `uitest/AortaUiDriver.ps1`). Each script creates a disposable `%TEMP%` fixture directory with an unopened sibling sentinel file, launches with `SW_SHOWNOACTIVATE` (no focus stealing, no `SendInput`), posts input only to its own window handle or UIA tree, stops only the process it started, and deletes the fixture directory unless `-Keep` is passed.

| Script | Cases (`-List`) | Coverage |
| --- | --- | --- |
| `Smoke-Editor.ps1` | `signature`, `multi`, `utf16`, `typing-save`, `undo-redo`, `tab-switch`, `find`, `close-tabs`, `close-window` | Typing, save, undo/redo, tab switch, find bar, dirty/clean tab and window close prompts. |
| `Smoke-QuickOpen.ps1` | `quickopen-no-folder`, `quickopen-open-file`, `quickopen-navigate-escape`, `goto-line` | Quick Open (no-folder note, listing, filtering, Enter/UIA open, arrow nav, Escape) and `Ctrl+G` Go to Line. |
| `Smoke-Replace.ps1` | `replace-one`, `replace-all-undo` | `Ctrl+H` replace bar, single replace, replace all, `Ctrl+Z` undo, dirty state, exact UTF-8 save. |
| `Smoke-Sort.ps1` | `sort-ascending`, `sort-descending`, `sort-already-sorted` | Palette Sort Lines Ascending (LF, undo) / Descending (CRLF preserved) / already-sorted no-op. |
| `Smoke-Explorer.ps1` | `open-folder`, `expand-folder`, `open-file`, `toggle-ignored` | Explorer sidebar tree rows, expand/collapse, open file on click, toggle git-ignored via palette. |
| `Smoke-Commands.ps1` | `transform-uppercase`, `join-lines`, `trim-trailing`, `delete-duplicates`, `transpose-letters`, `sort-lines-ascending` | Editor commands invoked via `Ctrl+Shift+P` palette with dirty, save, and undo checks. |
| `Smoke-Theme.ps1` | `theme-cycle-render`, `theme-cycle-all-20`, `theme-edit-save-after-switch` | Cycling through all 20 themes via `Ctrl+Shift+P`, pixel diff/status check, edit/save after switch. |
| `Smoke-Search.ps1` | `search-results`, `open-hit`, `no-match`, `replace-field` | `Ctrl+Shift+F` Search sidebar results, open hit, no-match note, `Ctrl+Shift+H` replace field. |
| `Smoke-Terminal.ps1` | `open-prompt`, `echo-output`, `toggle-keeps-session`, `close-tab-hides`, `clean-close` | Integrated terminal (`Ctrl+\``) prompt, command output/cwd, toggle persistence, tab close, clean `WM_CLOSE`. |

Shared options for every `Smoke-*.ps1`: `-Exe <path>`, `-Test <names>`, `-List`, `-Keep`, `-Verbose`. Exit code is `0` when all selected cases pass, `1` otherwise.

Run all UI smoke scripts from the repository root with the master runner `uitest/Run-AllSmoke.ps1`. It discovers every `Smoke-*.ps1` next to it (sorted by name), runs them sequentially in separate Windows PowerShell processes, enforces a per-script timeout, captures exit codes and elapsed time, and prints a Passed/Failed/Skipped summary table:

```powershell
# Desktop UI smoke tests need the explicit opt-in first (see above).
$env:AORTA_UI_SMOKE_OPT_IN = '1'
powershell -NoProfile -ExecutionPolicy Bypass -File Aorta\windows\uitest\Run-AllSmoke.ps1
```

`Run-AllSmoke.ps1` options:

| Option | Purpose |
| --- | --- |
| `-Exe <path>` | Editor executable passed through to every `Smoke-*.ps1`. |
| `-Test <names>` | Case names (comma-separated) passed through to every `Smoke-*.ps1`. |
| `-Filter <pattern>` | Run only scripts whose file name matches the wildcard, e.g. `Smoke-Editor.ps1` or `*Theme*`. Default `Smoke-*.ps1`. |
| `-TimeoutSeconds <n>` | Per-script timeout in seconds. Default `300`. A script that exceeds it is killed with its child processes and reported as `Failed` with exit code `TIMEOUT`. |
| `-StopOnFailure` | Stop after the first failure/timeout and report remaining scripts as `Skipped`. |
| `-Keep` | Pass `-Keep` to each script so disposable fixture directories are preserved. |
| `-List` | Print discovered script names and exit `0`. Does not need the desktop opt-in. |

It exits `0` only when every discovered script passed (`1` otherwise). Examples:

```powershell
# desktop runs need the opt-in in this shell first
$env:AORTA_UI_SMOKE_OPT_IN = '1'

# one script, or a subset by wildcard, against another build
powershell -NoProfile -ExecutionPolicy Bypass -File Aorta\windows\uitest\Run-AllSmoke.ps1 -Filter Smoke-Editor.ps1 -Exe path\to\aorta-app.exe
powershell -NoProfile -ExecutionPolicy Bypass -File Aorta\windows\uitest\Run-AllSmoke.ps1 -Filter "*Terminal*" -TimeoutSeconds 600 -StopOnFailure
```

The equivalent manual loop, if you prefer no wrapper:

```powershell
# desktop runs need the opt-in in this shell first
$env:AORTA_UI_SMOKE_OPT_IN = '1'
Get-ChildItem Aorta\windows\uitest\Smoke-*.ps1 | Sort-Object Name | ForEach-Object {
    powershell -NoProfile -ExecutionPolicy Bypass -File $_.FullName
    if ($LASTEXITCODE -ne 0) { throw "$($_.Name) exited with $LASTEXITCODE" }
}
```
