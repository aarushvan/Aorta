# Aorta Windows release packaging (x64)

`Build-Release.ps1` produces the optimised, stripped Windows release of the
editor (Blood package `aorta.app`, product name **Aorta**) and its distributables. It builds
unsigned by default (`signed=false` in `dist\windows-x64\build-info.txt`) and supports optional
Authenticode signing via `AORTA_SIGN_THUMBPRINT` (plus optional `AORTA_TIMESTAMP_URL` and
`AORTA_SIGNTOOL`). [Aorta.iss](Aorta.iss) is the Inno Setup 6.3+ definition with a small
`[Code]` section only for the optional per-user `PATH` entry (`HKCU\Environment\Path`).

See [SMOKE-TESTS.md](SMOKE-TESTS.md) for the manual release checks and the [release runbook](../docs/RELEASING.md#3-release-checklist) for publishing checksums and package manifests.

## Build the release

Prerequisites for the executable are the same as [toolchain/README.md](toolchain/README.md):
Blood 0.0.23, llvm-mingw (clang and `llvm-strip`), and the link adapter from
`windows\toolchain\Bootstrap.ps1` in `.blood\toolchain`. Inno Setup is **not** needed to build
the editor or the portable ZIP.

```powershell
$env:AORTA_BLOOD_HOME = 'C:\tools\blood-0.0.23'   # if not already set
powershell -NoProfile -ExecutionPolicy Bypass -File windows\Build-Release.ps1
```

The script:

1. Runs `tools\hb.ps1 -Lane app build aorta.app.main --release --opt z -o .blood\release\Aorta.exe`.
2. Runs `llvm-strip.exe --strip-all` on that executable (found beside `clang.exe` recorded in
   `.blood\toolchain\clang.path`, or via `AORTA_LLVM_HOME`), removing the COFF symbol table,
   string table and DWARF debug sections.
3. Publishes `dist\windows-x64\Aorta.exe`.
4. Builds the portable archive `dist\Aorta-<version>-windows-x64.zip`.
5. Compiles `dist\installer\Aorta-Setup-<version>-x64.exe` **only if `ISCC.exe` is already
   installed** (on `PATH`, in `Program Files\Inno Setup 6`, or via the `ISCC` environment
   variable). If Inno Setup is absent it prints a notice and continues; it never downloads or
   installs software.
6. Writes `dist\SHA256SUMS.txt` for the artifacts that were produced.

Optional version overrides: `-Version 0.2.0 -NumericVersion 0.2.0.0`.

`Build-Release.ps1` never runs the setup. When `AORTA_SIGN_THUMBPRINT` is not set, no Authenticode
signature or timestamp is applied to `Aorta.exe` or the setup (`signed=false` in
`dist\windows-x64\build-info.txt`). `Publish-Release.ps1` excludes unsigned builds unless
`-AllowUnsignedWindows` is passed; the 0.1.0 Windows preview release is an explicitly labeled
unsigned preview published with SHA-256 checksums. Never describe an unsigned build as signed.
When `AORTA_SIGN_THUMBPRINT` is set, `Aorta.exe`, Setup, and the generated uninstaller are signed
with Authenticode and `build-info.txt` records `signed=true`.

## Portable ZIP

For the smallest ZIP, set `AORTA_7ZIP` to the full path of a local `7z.exe`. The build
also checks `PATH` and `%ProgramFiles%\7-Zip`. It uses 15-pass Deflate during packaging.
Without 7-Zip it tries Windows `tar.exe` at level 9, then .NET Optimal. All three paths
produce a standard ZIP that Windows can extract directly. The build reads each entry
through .NET and checks its SHA-256 against the staged file.

`dist\Aorta-<version>-windows-x64.zip` extracts to a `Aorta\` folder containing:

| File | Purpose |
| --- | --- |
| `Aorta.exe` | The same stripped release executable as the installer payload. |
| `Aorta.cmd` | Portable launcher: sets `AORTA_DATA_DIR` to `data\` beside the executable, then starts `Aorta.exe`. |
| `portable` | Marker note describing portable use. |
| `Aorta.ico`, `README.md`, `CODE-OSS-NOTICES.md`, `THIRD-PARTY-NOTICES.md` | Icon and notices. |

Extract to any writable folder and run `Aorta.cmd` to keep settings, session state and
recovery snapshots in `Aorta\data\`; no install, PATH, registry or shortcut changes are made.
Running `Aorta.exe` directly auto-detects the `portable` marker (or an existing `data\` folder)
beside the executable for session state, recovery, settings, and history (`aorta.store.locate`),
but Workspace Trust (`trust.json`) currently checks only `AORTA_DATA_DIR`. `Aorta.cmd` sets
`AORTA_DATA_DIR` explicitly and remains the reliable full-portable launcher today.

## Installer (`Aorta.iss`)

`Aorta.iss` keeps the repository filename but its defaults are Aorta:

| Define | Default | Purpose |
| --- | --- | --- |
| `AppName` | `Aorta` | Display/product name and shortcut name. |
| `AppPublisher` | `Aorta` | Publisher shown in Installed Apps and version metadata. |
| `AppVersion` | `0.1.0` | Display/file version (may carry a pre-release suffix). |
| `AppNumericVersion` | `0.1.0.0` | Four numeric parts for `VersionInfoVersion`. |
| `SourceExe` | `..\dist\windows-x64\Aorta.exe` | Release executable from `Build-Release.ps1`. |
| `ExeName` | `Aorta.exe` | Installed executable name. |
| `IconSource` | `..\brand\aorta.ico` | App icon installed as `Aorta.ico` and used by shortcuts. |
| `OutputDir` | `..\dist\installer` | Directory for the generated setup. |

Direct compile (with Inno Setup 6.3+ already installed):

```powershell
iscc /DAppVersion=0.1.0 /DAppNumericVersion=0.1.0.0 Aorta.iss
```

Output: `dist\installer\Aorta-Setup-<version>-x64.exe` (unsigned unless signed separately).
Keep the `AppId` GUID unchanged: it is the identity used for upgrades and the single Installed
Apps entry.

### What the installer does

- **Scope:** Windows 10 or later, x64 only; ARM64 and 32-bit are rejected.
- **Privilege:** fixed per-user, `PrivilegesRequired=lowest`. No elevation, UAC prompt or
  all-users mode.
- **Location:** default `%LOCALAPPDATA%\Programs\Aorta`; the directory page is available on a
  first install if the user chooses another writable folder.
- **Start Menu:** always creates `Aorta` under the user's Programs folder, using
  `{app}\Aorta.ico` and `{app}\Aorta.exe` with `{app}` as the working directory.
- **Desktop:** unchecked-by-default `desktopicon` task adds one desktop shortcut.
- **Open with Aorta (optional, off by default):** the `openwith` task writes only under
  `HKCU\Software\Classes`:
  - `*\shell\Aorta` and `Directory\shell\Aorta` right-click verbs (`Open with Aorta`) for
    files and folders;
  - `Applications\Aorta.exe` registration so Aorta appears in the Open With chooser.

  It does **not** change default file associations (`ChangesAssociations=no`), services or tasks.
  The separate optional `addtopath` task edits only the per-user `HKCU\Environment` `Path` value
  (`ChangesEnvironment=yes` broadcasts the update). Each `openwith` top key carries
  `uninsdeletekey`, so uninstall removes the whole tree it created and nothing else.
- **Installed Apps:** one per-user uninstall entry named `Aorta`, using `Aorta.ico`.
- **Finish page:** offers to launch Aorta (`skipifsilent` for silent installs).

### Upgrades, data and uninstall

- A newer setup with the same `AppId` updates the existing install in place and reuses the
  previous directory and optional task choices. `CloseApplications=yes` with
  `CloseApplicationsFilter=Aorta.exe` asks Restart Manager to close a running Aorta;
  `RestartApplications=no` means it is not relaunched automatically. Downgrade prevention is
  not implemented.
- The package installs `Aorta.exe`, `Aorta.ico`, `README.md` and `CODE-OSS-NOTICES.md`. It
  never creates, reads, migrates or deletes editor settings, recovery snapshots or projects.
  There is no `[UninstallDelete]` entry.
- Uninstall removes the installed files, the Start Menu shortcut, the desktop shortcut if
  created, the optional `Open with Aorta` keys if created, and the per-user Installed Apps
  entry. Inno Setup removes the install directory only if it is empty, so user files placed
  there survive. User data under `%LOCALAPPDATA%\Aorta` (outside `{app}`) and all projects
  remain untouched.

## Files

- `Build-Release.ps1` - optimised release build, strip step, portable ZIP and optional installer compile.
- `Aorta.iss` - declarative per-user Inno Setup definition for Aorta.
- `Build-App.ps1` - existing `--dev` build of `.blood\aorta-app.exe` used by the UI smoke suites.
- `README.md` - this document; `INSTALLER-NOTES.md` - change summary; `SMOKE-TESTS.md` - manual checks.
