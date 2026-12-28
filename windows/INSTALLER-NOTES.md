# Aorta Windows installer and release notes

Summary of the Windows release packaging in this folder.

## Release build (`Build-Release.ps1`)

- Builds `aorta.app.main` through `tools\hb.ps1` with `--release --opt z`. On the earlier Blood
  0.0.19 + llvm-mingw toolchain this produced a 9,307,648-byte executable before stripping, versus
  20,470,272 bytes for the `--dev` build of the same revision.
- Runs `llvm-strip --strip-all` on the output. That removes the COFF symbol table (47,050 entries,
  846,900 bytes) and string table (2,200,374 bytes) plus the DWARF debug sections (289,792 raw
  bytes): 3,337,216 bytes in total. The final executable is 5,970,432 bytes (5.69 MiB), of which
  `.text` is 4,735,414 bytes and `.rdata` 1,130,700 bytes; there are no embedded font files (the
  UI uses system DirectWrite fonts).
- Publishes the stripped executable to `dist\windows-x64\Aorta.exe` and the portable archive to
  `dist\Aorta-<version>-windows-x64.zip`.
- Finds `llvm-strip.exe` beside the `clang.exe` recorded in `.blood\toolchain\clang.path` (written
  by `windows\toolchain\Bootstrap.ps1`), or via `AORTA_LLVM_HOME`.
- Never downloads, installs, runs or signs anything. The build is unsigned.

## Installer (`Aorta.iss`)

- **Product defaults renamed to Aorta:** `AppName`, `AppPublisher`, `ExeName` (`Aorta.exe`),
  `SourceExe` (`..\dist\windows-x64\Aorta.exe`), `OutputBaseFilename`
  (`Aorta-Setup-<version>-x64`), shortcut names and version metadata. The filename `Aorta.iss`
  and the `AppId` GUID `{4C0D7A52-6E1B-4A95-9B2E-2F7C1D8E6A30}` are unchanged so upgrades and the
  Installed Apps identity stay stable.
- **Per-user, no admin:** `PrivilegesRequired=lowest`, default directory
  `%LOCALAPPDATA%\Programs\Aorta`, no all-users mode, no UAC prompt.
- **Payload:** `Aorta.exe`, `Aorta.ico` (from `brand\aorta.ico`), `README.md` and
  `CODE-OSS-NOTICES.md` in `{app}`.
- **Tasks:** `desktopicon` (desktop shortcut, unchecked by default), `openwith` ("Open with
  Aorta" Explorer integration, unchecked by default) and `addtopath` ("Add Aorta to PATH",
  under the `Shell integration:` group, unchecked by default).
- **Open with Aorta:** the optional task adds per-user `HKCU\Software\Classes\*\shell\Aorta`,
  `HKCU\Software\Classes\Directory\shell\Aorta` and
  `HKCU\Software\Classes\Applications\Aorta.exe` entries only. Each top key has
  `uninsdeletekey`. Defaults are never changed (`ChangesAssociations=no`). The optional PATH
  task edits only the per-user `HKCU\Environment\Path` value; nothing is written machine-wide
  and `ChangesEnvironment=yes` lets Inno Setup broadcast the environment change to new
  processes/terminals.
- **Optional PATH entry (`addtopath`, `[Code]`):**
  - On `ssPostInstall`, when `addtopath` was selected, the installer reads
    `HKCU\Environment\Path` (as an expandable string) and appends `{app}` only if no entry
    already matches. Matching is case-insensitive after trimming surrounding whitespace and
    quotes, normalizing `/` to `\` and dropping trailing backslashes, so repeated installs and
    slash/case variations never add a duplicate. The append uses a `;` separator unless Path is
    empty or already ends in `;`.
  - On uninstall (`usUninstall`), the `{app}` entry is removed from `HKCU\Environment\Path`
    while all other entries keep their order. If no entry matches, Path is left untouched; if
    removal leaves Path empty, the Path value is deleted. Uninstall removes the entry even if
    the install task selection is not available.
  - The `[Code]` section contains only these PATH helpers and the `CurStepChanged` /
    `CurUninstallStepChanged` callbacks.
- **Clean uninstall:** no `[UninstallDelete]` entry; Inno removes only installed files, shortcuts,
  the optional Open With keys, the optional per-user PATH entry and the uninstaller, and removes
  `{app}` only when empty. Editor data (`%LOCALAPPDATA%\Aorta`, outside `{app}`)
  and user projects are preserved.
- **Signing:** no `SignTool` or Authenticode signature is configured. Both the executable and the
  setup are unsigned local release candidates.

## Portable ZIP

- Contains `Aorta\Aorta.exe`, `Aorta.cmd`, `portable`, `Aorta.ico`, `README.md` and
  `CODE-OSS-NOTICES.md`.
- `Aorta.cmd` sets `AORTA_DATA_DIR` to `data\` beside the executable before starting
  `Aorta.exe`, so portable settings and recovery snapshots stay in the extracted folder.
- The app's `aorta.store.locate(exe_dir)` supports a `portable` marker, but `app/session.blood`
  currently calls `locate("")`; the marker alone therefore does not divert data yet, and the
  launcher is the reliable portable path. No registry, PATH or shortcut changes are made.

## Verification status in this environment

- `ISCC.exe` from Inno Setup 6.7.4 (installed under
  `%LOCALAPPDATA%\Programs\Inno Setup 6`) compiled `windows\Aorta.iss` successfully with
  `ISCC.exe /DSourceExe=C:\Windows\System32\notepad.exe /DOutputDir=<temp>` (exit 0, produced
  `Aorta-Setup-0.1.0-x64.exe`). The installer was compile-checked only; it was not executed to
  modify this machine's HKCU environment.
- `Build-Release.ps1` ran successfully: stripped `Aorta.exe` 5,970,432 bytes, portable ZIP
  2,902,977 bytes including `Aorta.cmd`.
- The stripped executable was launched from the worktree and from the extracted portable ZIP; it
  opened a file, accepted typed text, saved the file on Ctrl+S and closed cleanly.
