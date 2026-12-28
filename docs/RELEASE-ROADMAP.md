# Aorta release roadmap — last-mile distribution

Engineering roadmap for distribution work that cannot be finished in one turn because it needs an
external account, a new app build, or a new packaging pipeline. Nothing in this document was
executed against an external account: no Microsoft Store, Partner Center, Apple Developer, winget,
Homebrew, Scoop, or code-signing action has been performed.

Snapshot: released `v0.1.0` is tag `6171736`; `main` only adds docs/site/CI changes on top. The
experimental last-mile app work (channel-aware data dirs, `--doctor`, macOS app-menu actions,
hardened `install.sh` / `install.ps1`, PE version resources, installer upgrades) is parked on
branch `wip/v0.1.1-native-integration` (commit `a53544c`) and is **not part of the 0.1.0
release**. Line references in sections 4–8 refer to that branch unless noted; re-check with
`rg -n '<symbol>'` before using them.

## Status at a glance

| Item | Status | What is left / blocker |
| --- | --- | --- |
| Windows Inno installer, portable ZIP, per-user install, optional classic "Open with Aorta" / PATH tasks | **Shipped in 0.1.0** (unsigned) | Authenticode needs a certificate; optional all-users mode, Default Apps entries and uninstall data-removal prompt are parked on the 0.1.1 branch. |
| `install.ps1`, Scoop bucket, Homebrew tap, `install.sh` | **Shipped in 0.1.0** | `--uninstall`/`--force` hardening is parked on the 0.1.1 branch. WinGet manifest files are ready with the real 0.1.0 hash; upstream `winget-pkgs` PR is pending review. |
| macOS unsigned DMG preview, Finder open-file / folder handling | **Shipped in 0.1.0** (ad-hoc, `-unsigned` DMG) | Gatekeeper blocks on clean Macs until Developer ID + notarization; Move-to-Applications guard and app-menu CLI action are parked on the 0.1.1 branch. |
| Microsoft Store (MSIX) listing | **Blocked on external account** + needs packaging | Partner Center account, identity verification, name reservation, review; no MSIX/`Package.appxmanifest` exists yet. |
| Windows 11 modern context menu (sparse MSIX + `IExplorerCommand` COM) | **Blocked on external account** + new native code | Needs trusted code-signing cert (or Store identity) and a signed x64 COM DLL, which the Blood/llvm-mingw toolchain does not build today. |
| macOS move-to-Applications guard, "Install Command-Line Tool…", "Copy Diagnostics", "Check for Updates…" | **Parked on `wip/v0.1.1-native-integration`** | Not in 0.1.0; needs cross-platform tests, rebuild + DMG re-sign; Homebrew cask must not edit a signed bundle. |
| `aorta --doctor` | **Parked on `wip/v0.1.1-native-integration`** | Basic output exists on the branch; missing arch, OS version, PATH, renderer backend, binary SHA-256; artifacts would need rebuilding. |
| Install-method-aware update banner | **Parked on `wip/v0.1.1-native-integration`** | Windows banner + macOS check exist on the branch; Linux, package-manager actions, opt-out, skip-version persistence, and `SECURITY.md` network-call wording still need work. |
| Stable vs Nightly channels | **Requires design + rebuild** | Only groundwork exists on the 0.1.1 branch (nightly markers in `app/release.blood`, `com.aorta.editor.nightly` in `app/mac_integration.m`); no nightly artifacts, identity keys, or channels exist. |
| `install.sh` / `install.ps1` `--uninstall`, `--force` and hardening | **Parked on `wip/v0.1.1-native-integration`** | Not in 0.1.0; must be tested through real one-line flows before merging. |
| Sparkle auto-update | **Optional, after Developer ID** | Not present; adds signed XPC helpers, an appcast feed, and EdDSA keys in CI. The lightweight GitHub Releases check is the recommended path for 0.1.x. |

---

## 1. Microsoft Store (MSIX) publishing

### External prerequisites (all blocked on the user's accounts)

- A Microsoft account and **Partner Center** enrollment for individual developers. Individual
  registration is free; company enrollment and any paid products have separate requirements —
  confirm the current fee and tax/payout setup at enrollment time. Individual registration
  requires identity verification (legal name, address, and possibly government ID/selfie), which
  takes hours to days.
- A reserved product name (`Aorta` — availability is unknown until the account exists) and a
  complete Store listing: category, description, screenshots, support URL, privacy policy URL
  (required even with zero telemetry — state "no telemetry, no auto-update"), age-rating
  questionnaire, markets, and price (free).
- Store policy review. The 10.x policies require that the app not download and install updates
  outside the Store; the update banner in item 6 must be disabled or point to the Store listing
  for Store builds. `runFullTrust` is a restricted capability and needs a short justification.

### Packaging Aorta as MSIX (when the account exists)

No MSIX or AppX files exist in the repository today (`rg -ni 'msix|appx'` matches only signing
docs). Steps:

1. Add `windows/msix/Package.appxmanifest` plus `windows/msix/Assets/` PNG tiles
   (`Square44x44Logo`, `Square150x150Logo`, `Wide310x150Logo`, `Square310x310Logo`, `StoreLogo`,
   `SplashScreen`; generate from `mac/assets/AppIcon.png` or `brand/aorta.ico`).
   - `Identity Name="AarushVan.Aorta"`, `Publisher="CN=<exact Partner Center publisher DN>"`,
     `Version` = four-part numeric version matching `-NumericVersion`.
   - `Dependencies`: `TargetDeviceFamily Name="Windows.Desktop" MinVersion="10.0.19041.0"`.
   - `Applications/Application Id="Aorta" Executable="Aorta.exe"
     EntryPoint="Windows.FullTrustApplication"` with `uap:VisualElements`.
   - `Capabilities`: `<rescap:Capability Name="runFullTrust" />`.
   - Optional `uap:Extension Category="windows.fileTypeAssociation"` for the text/code types, and
     the Windows 11 menu extensions from item 2.
2. Add a packaging script (`windows/Build-Msix.ps1`, or a `-Msix` switch in
   `windows/Build-Release.ps1`) that stages `Aorta.exe`, the manifest, tiles and notices and runs
   the Windows SDK `MakeAppx.exe pack /d <stage> /p dist\Aorta-<version>-x64.msix /o`. Validate with
   the Windows App Certification Kit before uploading.
3. Extend the release plumbing: `tools/Publish-Release.ps1` asset gathering/checksum verification
   (it currently requires the setup, portable ZIP and `Aorta.exe`; use the `-AllowPartial` pattern
   for the new optional asset), the artifact table in `docs/RELEASING.md:23-53`, and
   `tools/Set-Version.ps1` if the manifest version is bumped there. `preview.yml` can build the
   `.msix` on `windows-2025` (the SDK tools are preinstalled) without needing a certificate if the
   Store is the distributor.
4. Upload the `.msix` under **Packages** in Partner Center. The Store re-signs Store-distributed
   MSIX with its own certificate; do not upload a package signed for sideloading.

Runtime changes the packaged build will need: under MSIX, `%LOCALAPPDATA%` is redirected to
`%LOCALAPPDATA%\Packages\<PackageFamilyName>\LocalCache\Local`, and `unins000.exe` does not exist.
`release_profile()` (`app/release.blood:14-36`) will therefore report `Install type: standalone`
unless it learns an `msix`/`store` kind (for example via the `PACKAGE_FAMILY_NAME` / package
identity environment) and the update check treats that kind as Store-managed.

### Signing and update implications

- **Store installs:** Microsoft signs the package and delivers updates through the Store. No
  code-signing certificate is needed for the Store package itself, and no in-app updater is
  needed.
- **Sideloaded MSIX outside the Store:** requires a trusted code-signing certificate (OV or EV;
  since June 2023 its private key must live in FIPS 140-2 / Common Criteria certified hardware or
  an HSM). MSIX on Windows 11 installs when signed by a trusted cert; Developer Mode allows
  unsigned packages for testing. The existing Authenticode signing path
  (`AORTA_SIGN_THUMBPRINT`, `docs/RELEASING.md:443-468`) cannot sign an MSIX; `signtool` with the
  same cert and a `Publisher` that matches the certificate subject can.
- **Auto-update outside the Store:** either an `.appinstaller` file hosted over HTTPS (App
  Installer `OnLaunch` / `HoursBetweenUpdateChecks`) pointing at the `.msix`, or updates stay with
  `winget upgrade`. Free-form self-update remains out of scope by policy
  (`docs/PORT-LEDGER.md:168`, `:415`, `:520`).
- **Migration:** an existing Inno install cannot upgrade in place to an MSIX package (different
  identity). Plan a side-by-side or "uninstall Inno build first" note; user data in
  `%LOCALAPPDATA%\Aorta` is not automatically carried into the package's virtualized store unless
  copied on first run.

## 2. Windows Explorer integration

### What `windows/Aorta.iss` already registers

Gated on the optional `openwith` task (`windows/Aorta.iss:119`, unchecked by default); everything
is per-user (`HKA` = HKCU or HKLM depending on install mode), and defaults are never changed:

| Lines | Registry | Effect |
| --- | --- | --- |
| `:135-137` | `Software\Classes\*\shell\Aorta` + `command` = `"{app}\Aorta.exe" "%1"` | Classic "Open with Aorta" on any file. |
| `:138-140` | `Software\Classes\Directory\shell\Aorta` + `command` | Classic "Open with Aorta" on a folder. |
| `:141-144` | `Software\Classes\Applications\Aorta.exe` (+ `FriendlyAppName`, `DefaultIcon`, `shell\open\command`) | Open With entry for the executable. |
| `:146-153` | `OpenWithProgids` for `.txt .md .json .log .xml` → `Aorta.Text`, plus ProgID `Software\Classes\Aorta.Text` | "Open with" choice and defaults UI for five text types. |
| `:154-162` | `Software\Aorta\Capabilities` (`ApplicationName`, `ApplicationDescription`, `ApplicationIcon`, `FileAssociations`) and `Software\RegisteredApplications\Aorta` | Registers Aorta in **Settings → Default apps**; the user still picks it there. |

Also relevant: `ChangesAssociations=yes` / `ChangesEnvironment=yes` (`:99-100`), stable `AppId`
`{4C0D7A52-6E1B-4A95-9B2E-2F7C1D8E6A30}` (`:53`), `PrivilegesRequired=lowest` (`:71`), per-user
default `{autopf}\Aorta` (`:73`), `uninsdeletekey`/`uninsdeletevalue` on each opt-in key so
uninstall cleans up. `windows/INSTALLER-NOTES.md:38` still says `ChangesAssociations=no`; the
definition now uses `yes` — fix that note when touching installer docs.

Limits: this is the **classic** menu only (on Windows 11 it sits under "Show more options"), has no
multi-select handling beyond repeated `%1` launches, no Windows 11 top-level verb, and no shell
extension DLL.

### What a Windows 11 modern menu would require

A Windows 11 top-level context-menu entry cannot be added through `HKCU\Software\Classes` alone.
It requires package identity plus an `IExplorerCommand` COM server:

1. **Sparse MSIX package** (recommended: keeps the existing Inno install and `Aorta.exe` in
   `%LOCALAPPDATA%\Programs\Aorta`): add `windows/sparse/Package.appxmanifest` with its own
   `Identity` (`Name`, `Publisher` matching the signing certificate), `Properties`,
   `Dependencies`, and an `Application` marked as a packaged classic app
   (`uap10:RuntimeBehavior="packagedClassicApp"`, `uap10:TrustLevel="mediumIL"`), a
   `desktop4:Extension Category="windows.fileExplorerContextMenus"` block with
   `desktop5:ItemType Type="*"` and `desktop5:Verb Id="OpenWithAorta" Clsid="{…}"`, and a
   `com:Extension Category="windows.comServer"` → `com:SurrogateServer` → `com:Class` pointing at
   the DLL, plus `runFullTrust`. Follow Microsoft's sparse-package sample for the exact schema.
   A full MSIX (item 1) can use the same manifest extensions without the sparse registration.
2. **COM DLL** (`AortaContextMenu.dll`, x64, `IExplorerCommand`: `GetTitle`, `GetIcon`, `GetState`,
   `GetFlags`, `Invoke`, `EnumSubCommands` → `E_NOTIMPL`): `Invoke` launches
   `Aorta.exe "<selected paths>"`. This repository has no C++/MSVC build (Windows binaries come
   from Blood + llvm-mingw, `windows/Build-Release.ps1`), so adding a COM DLL means adding an MSVC
   or clang-cl COM build step. The DLL and the sparse package must be signed together with a
   certificate the machine trusts.
3. **Register/unregister at install time:** Inno `[Run]`/`[Code]` step running
   `Add-AppxPackage -Register "<install>\AppxManifest.xml" -ExternalLocation "<install>"` (per-user;
   requires a trusted signed package or Developer Mode) and `Remove-AppxPackage <PackageFullName>`
   on uninstall. If registration fails (no cert trust, policy), keep the classic menu and continue.
   Inno uninstall must also remove the classic keys as it does now.
4. **Default apps:** package `fileTypeAssociation` declarations add Aorta to the "Open with"
   list; Windows 11 does not allow an installer to force a default handler.

Blocker: code-signing certificate plus either Partner Center identity (Store) or user-trusted
cert (sideload), and a new COM build toolchain. Keep the classic menu as the default path until
both exist; document "Show more options" in `docs/USER-GUIDE.md` meanwhile.

## 3. macOS Finder / Dock integration

### Current state (present in `v0.1.0`)

- `mac/Info.plist:9-57` already declares `CFBundleDocumentTypes`:
  - **Text Document** — role Editor, `LSHandlerRank=Alternate`, types `public.plain-text`,
    `public.source-code`, `public.json`, `public.xml`, `public.html`, `public.yaml`.
  - **Image Preview** — role Viewer, Alternate, `public.png`, `public.jpeg`,
    `com.microsoft.bmp`, `com.compuserve.gif`, `com.microsoft.ico`, `org.webmproject.webp`.
  - **Project Folder** — role Viewer, Alternate, `public.folder`.
  - No `CFBundleURLTypes`, no exported UTIs, and no `NSDocumentClass` (Aorta has its own
    non-`NSDocument` UI; AppKit routing does not need one).
- The app code that makes those declarations real is also present:
  - `pkg/ui/mac/shell_mac.m:1925` `enqueue_open_paths()` queues absolute paths delivered by AppKit
    during `finishLaunching` (before any window exists), capped at 1024, UTF-8 validated, main
    thread only; `:1942` `blood_mac_take_open_path()` (declared in `pkg/ui/mac/ui_abi.h:15`) hands
    one path per call to Blood.
  - `pkg/ui/mac/shell_mac.m:1958-1966` `UiAppDelegate` implements `application:openFiles:`
    (replies success/failure via `replyToOpenOrPrint:` and wakes the shell).
    `:1976` `applicationShouldHandleReopen:hasVisibleWindows:` handles Dock clicks (reopens or
    deminiaturizes the window). AppKit translates Finder `odoc` Apple Events into these delegate
    calls; there is no separate `odoc` handler to add.
  - `pkg/ui/mac/open_files.blood:5-18` exposes `ui.MacOpenFiles` / `ui.mac_take_open_path()`.
  - `app/main.blood:876-880` drains Finder paths every turn through `s.open_desktop_target(path,
    store)` (`app/main.blood:652`), which opens directories as workspaces and files as documents.
    CLI arguments go through `s.apply_launch(std.os.args(), launch_cwd())` (`app/main.blood:803`,
    `app/cli_launch.blood:44-104`: `open_launch_target`, `open_target`, `apply_launch`).

**Would adding `CFBundleDocumentTypes` alone work?** It would make Launch Services offer Aorta in
"Open With" and as a default-app candidate, but without the `application:openFiles:` delegate the
document would be dropped after launch — and without the app's own `--help`/argv handling,
`open -a Aorta folder` would do nothing. Here both halves exist, so the plist block must stay
paired with those functions. A future change must not bypass `enqueue_open_paths` (it is the single
validation choke point).

### Exact files/functions to change for follow-up work

- `mac/Info.plist` — add types/extensions (e.g. `CFBundleTypeExtensions` fallback for extensions
  with no declared UTI); keep `LSHandlerRank=Alternate` so Aorta never seizes defaults.
- `pkg/ui/mac/shell_mac.m` — `enqueue_open_paths`, `blood_mac_take_open_path`, `UiAppDelegate`
  `application:openFiles:` / `applicationShouldHandleReopen:hasVisibleWindows:`.
- `pkg/ui/mac/open_files.blood`, `pkg/ui/mac/ui_abi.h` — ABI plumbing if batching or URL replies
  change.
- `app/main.blood` (drain loop `:874-885`, `open_desktop_target`), `app/cli_launch.blood` — target
  semantics for folders vs files.
- Verification still to run on a rebuilt app: cold launch via double-click with Aorta not running,
  drag file onto Dock icon, drag a folder onto the Dock icon (workspace), second document while a
  window is open, `open -a Aorta.app <folder>`.

## 4. macOS move-to-Applications guard and "Install aorta command in PATH"

Code is in the **working tree only** (`app/mac_integration.m`, `app/mac_integration.blood`,
`app/package.blood` macOS FFI `c_sources: ["mac_integration.m"]`, frameworks `AppKit`; active
only on `@target(os: "macos")`). It compiles into the single `aorta` binary — no helper Mach-O is
added, so `mac/build-dmg.sh`'s inside-out signing loop and notarization apply unchanged.

- **Move-to-Applications guard:** `app/mac_integration.m:100` `offer_applications_install()`,
  called from `aorta_mac_prepare()` on the main queue after
  `NSApplicationDidFinishLaunchingNotification`. It runs only for packaged bundle IDs
  (`com.aorta.editor`, `com.aorta.editor.nightly`), returns early if `in_applications()` sees the
  bundle under `/Applications` or `~/Applications` or `brew_managed()` is true, offers **Copy to
  Applications** (`copyItemAtURL` to `/Applications/Aorta.app` or `Aorta Nightly.app`, then reveals
  it in Finder) or **Continue Here**. If the destination already exists it offers **Show Installed
  Copy** instead of overwriting. Copy failure (non-admin user, `/Applications` not writable) shows
  an `NSAlert` with the error.
- **App menu:** `aorta_mac_prepare()` inserts a separator plus `Check for Updates…`,
  `Install Command-Line Tool…`, `Copy Diagnostics` at indexes 1..4 of the first main-menu submenu
  (`app/mac_integration.m:273-283`). Handlers: `installCLI:` (`:157`), `copyDiagnostics:` (`:187`),
  `checkForUpdates:` (`:193`).
- **Install CLI:** `installCLI:` symlinks `~/.local/bin/aorta` (or `aorta-nightly`) to
  `Contents/MacOS/aorta`. It refuses when Homebrew-managed (tells the user to run
  `brew upgrade --cask aorta`) and when the app is not in Applications (tells the user to open the
  installed copy first). It never writes shell profiles, matching the opt-in recipe in
  `mac/PACKAGING.md:511-541`.
- **Already-existing CLI paths that this complements:** `install.sh` links the CLI itself
  (`ensure_mac_cli_link()` at `install.sh:914`: `/usr/local/bin/aorta` if writable, else
  `~/.local/bin/aorta`; skipped with `AORTA_NO_CLI=1`; only replaces links that point at Aorta),
  and the Homebrew cask exposes `aorta` via `binary "#{appdir}/Aorta.app/Contents/MacOS/aorta"`
  (`mac/homebrew/aorta.rb:15`).

Remaining gaps for the rebuilt release:

1. No **Uninstall Command-Line Tool** menu item. `mac/PACKAGING.md:539-541` asks for the matching
   unlink, showing the resolved target path; add `uninstallCLI:` next to `installCLI:` that only
   removes `~/.local/bin/{aorta,aorta-nightly}` when it resolves to this bundle, and is disabled or
   explained for Homebrew installs.
2. `AortaInstallMethod` is read by `brew_managed()` (`app/mac_integration.m:39-50`) but nothing
   sets it at build time — and it must not be injected by editing `Info.plist` after signing,
   because that breaks the code signature and the notarization seal. Keep the Caskroom +
   `bin/aorta` symlink heuristic, or bake the key into a separately built, separately signed cask
   DMG; do not post-process the signed bundle.
3. The success alert prints `~/.local/bin/<name>` rather than the resolved target; include both
   for transparency.
4. Rebuild the DMG (`mac/build-dmg.sh`) and re-run step 4's launch checks on a copy opened from
   `/Applications` and from a mounted DMG (guard prompt, Continue Here, Copy to Applications).

## 5. `aorta --doctor` diagnostics

### What exists now (working tree, uncommitted)

- CLI parsing: `mods/cli/cli.blood:88` (`doctor: bool`), `:118` help entry, `:515-516` sets it on
  `--doctor`. The doc comment at `:76-81` still mentions only help/version.
- Dispatch: `app/cli_launch.blood:21-35` `launch_info(args, exe_dir)` computes
  `release_profile(exe_dir)` and prints `profile.diagnostics(profile.data_dir.clone())`, exit 0.
  `app/main.blood:632` passes the executable's parent directory (from `Process.self_path()`).
- Cross-platform text (`app/release.blood:38-49`): `Aorta <VERSION>`, `Platform: Windows|macOS|other`,
  `Channel: nightly|stable`, `Install type: portable|installer|standalone`,
  `Data directory: present|missing or inaccessible|invalid path|unavailable`, `User settings: …`.
- macOS override: `app/main.blood:619-625` calls `MacIntegration.doctor()` when `cli.doctor &&
  !help && !version`, printing `app/mac_integration.m:70-85` `diagnostics()`: version (build),
  macOS version string, Bundle ID, install method (`development`/`nightly`/`homebrew`/`direct`),
  `In Applications`, `CLI linked`.
- UI equivalent: Command Palette `help.copyDiagnostics` (`app/palette.blood` `app_commands` /
  `run_command`) → `Chore.CopyDiagnostics` (`app/state.blood`) → clipboard (`app/main.blood:1211`).

### Exact data still to print

| Field | Example | Source / where to add |
| --- | --- | --- |
| OS + version | `Windows 11 26100` / `macOS 15.3 (24D60)` | macOS already prints `NSProcessInfo.operatingSystemVersionString`; Windows: add a helper in `app/release.blood` reading `HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion` (`DisplayVersion`, `CurrentBuildNumber`) via `std.sys` registry/process, or a tiny C helper. |
| Architecture | `x64` / `arm64` | `std.os` exposes target OS but not host arch in the functions checked; add `arch` via `std.sys.Env` (`PROCESSOR_ARCHITECTURE`/`PROCESSOR_ARCHITEW6432` on Windows) or a compile-time/ABI helper; macOS `uname -m` equivalent via `NSProcessInfo` or `sysctl`. Report Rosetta translation (`sysctl.proc_translated`) on Mac. |
| Version / build | `Aorta 0.1.1`, build `1`, source commit | `aorta.cli.VERSION` (`mods/cli/cli.blood:107`), `CFBundleVersion`; inject commit at build time (`mac/build-dmg.sh` already records `source_commit` in `build-info.txt`, `windows/Build-Release.ps1` does not). |
| Channel + install source | `stable`, `installer` / `portable` / `homebrew` / `direct` / `msix` / `development` | Extend `release_profile()` (`app/release.blood:14-36`) and `install_method()` (`app/mac_integration.m:52-57`); include the resolved executable path and install directory. |
| PATH | `aorta on PATH: yes (C:\Users\…\Programs\Aorta\Aorta.exe)` / `shadowed by …` | Search `PATH` entries for `Aorta.exe` / `aorta` (and `aorta-nightly`), compare resolved target with the running executable; Windows also report whether `{exe_dir}` is in user `Path`. Add helper in `app/release.blood` (or macOS `diagnostics()`). |
| Renderer backend | `Metal` / `D3D12 (hardware)` / `D3D12 (WARP)` | macOS: Metal is unconditional (`pkg/ui/mac/metal_mac.m`, `ui_metal_create`), print it directly. Windows: add a read-only getter beside `shared_create_new()` / `s->is_warp` (`pkg/ui/win/d3d12_win.c:289-364`; `BLOOD_UI_FORCE_WARP` at `:308`), e.g. `blood_ui_win_backend_name()` exported through `pkg/ui/host/abi.blood`, and print `"not initialized"` when `--doctor` runs without creating a device. Do not create a window or GPU device in `--doctor`. |
| Binary SHA-256 | 64 lowercase hex | Stream `Process.self_path()` bytes through `std.crypto.Sha256` (`std/crypto/sha256.blood:67,99,165`), chunked, catch I/O errors as `unavailable`. Compare with the published `SHA256SUMS.txt` out-of-band. |
| Data / config directory state | `present` / `missing` + path | Already summarized as state; print the resolved path (or `AORTA_DATA_DIR` override marker) for support. |

### Where to add and rebuild notes

- Shared builder in `app/release.blood` (`ReleaseProfile.diagnostics`), called from
  `app/cli_launch.blood:31-35`; keep the macOS-only fields (`Bundle ID`, `In Applications`,
  `CLI linked`) either by having `MacIntegration.doctor()` append them or by feeding them into the
  shared builder so the two outputs do not drift.
- Windows renderer getter: `pkg/ui/win/d3d12_win.c` + `pkg/ui/host/abi.blood` (or keep backend
  reporting to the static decision once `WindowsRenderer.begin()` has run).
- Tests to extend: `mods/cli/cli_tests.blood` (flag parsing, help text), `app/cli_launch_tests.blood`
  (`launch_info` `--doctor` output on the test matrix), plus a unit test for the version/sha/hex
  formatter in `app/release.blood`.
- **Requires app rebuild:** yes — the `--doctor` flag lives in `aorta.app.main`. After merging,
  rebuild both `dist/macos-arm64/Aorta-<ver>-macos-arm64[-unsigned].dmg` (`mac/build-dmg.sh`) and
  the Windows `Aorta.exe`, portable ZIP and setup (`windows/Build-Release.ps1`); the old 0.1.0
  binaries answer unknown `--doctor` with a parse error and exit code 2.

## 6. Install-method-aware update banner

### Policy and current code

- `docs/PORT-LEDGER.md:17`, `:168`, `:415`, `:520` record VS Code's update services as deliberately
  `left_out` ("no update nagging; updates are deliberate installs"); telemetry rows (`:142`,
  `:162`, `:408`, `:508`) are `left_out` too. A version check is acceptable only if it is
  anonymous, bounded, non-blocking, and does not install anything.
- `SECURITY.md:43` still claims "No telemetry or auto-update. Aorta makes no background network
  calls except explicit user actions". The working tree adds a Windows startup check to
  `releases/latest`, so this sentence must be updated to describe exactly what is contacted and
  how to opt out before shipping.
- Windows: `app/release.blood:51-69` `newer_stable_tag()` (strict `vX.Y.Z`, numeric compare,
  rejects prerelease suffixes and leading zeros, unit-tested at `:89-96`); `:72-87`
  `latest_windows_release(root)` runs `%SystemRoot%\System32\curl.exe` with `--disable --fail
  --silent --max-time 5 --max-filesize 65536`, fixed URL
  `https://api.github.com/repos/aarushvan/Aorta/releases/latest`, 6 s process timeout, 64 KiB cap,
  parses `tag_name`, returns `""` on any failure. Called from `app/main.blood:839-844`
  (`check_release = Windows && !profile.nightly`, forked task → `update_replies` channel); consumed
  at `:1087-1102` with a 250 ms wait cap. The notice text depends on `profile.kind`: portable →
  download the new ZIP and keep the data folder; installer → "Use your package manager or get the
  installer…"; otherwise → release page. There is no clickable link, no "skip this version", and no
  opt-out.
- macOS (working tree): `app/mac_integration.m` `checkForUpdates:` (menu, interactive) and
  `checkForUpdatesAutomatically` (`:197-205`: only when `in_applications() && !is_nightly()`,
  throttled to once per 24 h via `LastReleaseCheck` in `NSUserDefaults`);
  `fetchReleaseInteractive:` (`:207-258`) uses an ephemeral `NSURLSession` GET to the same
  `/releases/latest` endpoint (15 s timeout, 1 MiB cap, `User-Agent: Aorta`), silent when
  non-interactive and up to date or on error, de-duplicates the banner per version via
  `LastNotifiedRelease`, and maps Homebrew → "Run brew upgrade --cask aorta" vs direct → "Open
  Release Page". Nightly gets a message that it must be updated from the nightly channel.

### Design to finish

1. Put the decision in one pure Blood function in `app/release.blood`, e.g.
   `update_offer(current_version, channel, latest_tag, install_method) -> Option<UpdateOffer>`
   where `UpdateOffer.action` is one of `.OpenReleasePage`, `.ShowCommand("brew upgrade --cask
   aorta")`, `.ShowCommand("scoop update aorta")`, `.ShowCommand("winget upgrade --id
   aarushvan.Aorta")`, `.DownloadDirect`, `.StoreUpdates`, `.None`. Unit-test version ordering,
   channel filtering and each method mapping. Feed it from a shared `install_method()` rather than
   ad-hoc string checks in `app/main.blood:1087-1100`.
2. **Install-source detection** (extend `release_profile` / add `install_method`):
   - Windows: `portable` (sibling `portable` file or `data\` / `data-nightly\` dir — already in
     `app/release.blood:16-28`), `scoop` (exe under `%USERPROFILE%\scoop\apps\aorta\current` or
     `%SCOOP%\apps\aorta\current`), `installer` (sibling `unins000.exe` + `unins000.dat`, or the
     Inno uninstall key `HKCU\Software\Microsoft\Windows\CurrentVersion\Uninstall\{4C0D7A52-…}_is1`),
     `msix`/`store` (package identity env), `standalone`. Inno cannot tell a winget-installed copy
     from a direct-installer copy, so for `installer` offer the generic "winget upgrade / download
     installer" text unless a Scoop path was found.
   - macOS: `homebrew` (`brew_managed()`), `direct`, `nightly`, `development` — already in
     `app/mac_integration.m:39-57`.
   - Linux: `direct` under `$XDG_DATA_HOME/aorta` (installer layout in `install.sh`
     `install_linux()`), AppImage vs tarball from the asset name; action `.OpenReleasePage`.
3. **Startup behaviour:** run once per launch only after the first frame has painted and the
   settle window has elapsed (`app/startup.blood:9`, `STARTUP_SETTLE_MS = 800`), never before
   `run()` reaches its loop, never block the UI thread (Windows fork + channel, macOS async
   session). Explicitly skip when a CLI action is pending? Not required, but harmless. Skip on
   nightly (or check the nightly tag separately), skip on `msix`/Store builds.
4. **Opt-out and nag control:** honour `AORTA_NO_UPDATE_CHECK=1` (env) and a persisted setting
   (default on, stored beside user settings); persist `updates.skippedVersion`; show at most once
   per version. Both are read at runtime, no rebuild of user data.
5. **Banner actions:** keep it a single status-bar line plus a way to act: Windows notice → open
   release page via `ShellExecute`/`std.sys` (no shell command execution from the GUI for
   brew/scoop/winget; display the command only, as macOS already does for Homebrew).

### Caveats

- GitHub's unauthenticated REST API allows 60 requests/hour/IP; shared NATs can hit 403/429. Treat
  any non-200, rate-limit header, timeout, or parse failure as a silent no-op and do not retry in
  the same session.
- `/releases/latest` excludes drafts and prereleases. That is correct for stable; a nightly
  channel needs a different lookup (`/releases/tags/<nightly-tag>` or a bounded list query) and
  must never offer a stable tag to a nightly build or vice versa.
- Windows `curl.exe` is present on Windows 10 1803+ (`System32\curl.exe`), and `--disable` only
  ignores `.curlrc`; add `--proto =https --max-redirs 0` (or a small cap) to match the HTTPS-only
  posture of `install.sh`. Corporate TLS-inspecting proxies may make the check fail silently.
- macOS app-translocation (running from a quarantined DMG) is already excluded by
  `in_applications()`, so no auto-check runs from the disk image.
- **Requires app rebuild:** yes, both platforms. Update `SECURITY.md:43` and the privacy wording in
  `docs/USER-GUIDE.md` in the same change.

## 7. Stable vs Nightly channels

Goal: a Nightly build can be installed next to Stable without sharing identity, settings, data,
upgrade path, or release assets. Only groundwork exists today: Windows detects
`AORTA_CHANNEL=nightly` or a `nightly` marker file beside the exe and uses `data-nightly` /
`%LOCALAPPDATA%\Aorta Nightly` (`app/release.blood:14-36`; `app/main.blood:769-776` routes
`session_dir` and Windows trust root through the profile), update checks are disabled for nightly
(`app/main.blood:839`), and macOS C code already recognises bundle ID `com.aorta.editor.nightly`
(`app/mac_integration.m:8-23`, `:54`, `:62`, `:103`, `:236`, `:267`).

Every place that needs a separate value:

| Area | File / key | Stable | Nightly |
| --- | --- | --- | --- |
| macOS bundle | `mac/Info.plist` `CFBundleIdentifier` | `com.aorta.editor` | `com.aorta.editor.nightly` (separate Launch Services, prefs, caches, TCC identity) |
| | `mac/Info.plist` `CFBundleName` / `CFBundleDisplayName` | `Aorta` | `Aorta Nightly` |
| | `mac/Info.plist` `CFBundleShortVersionString` / `CFBundleVersion` | `X.Y.Z` / build | e.g. `X.Y.(Z+1)-nightly.<run>` / build; must equal `package.blood` version because `build-dmg.sh:168-174` refuses drift |
| | `mac/build-dmg.sh` | `APP="$STAGE/Aorta.app"` (`:227`), output `Aorta-<ver>-macos-arm64.dmg` | `Aorta Nightly.app` staging and `Aorta-Nightly-<ver>-macos-arm64.dmg`; plutil values come from `mac/Info.plist` (`:288-292`) — parameterise app name and add a `channel=` line to `build-info.txt` |
| | Homebrew tap | `mac/homebrew/aorta.rb` (`aorta` cask) | new `aorta-nightly` cask: `conflicts_with cask: "aorta"`, `app "Aorta Nightly.app"`, `binary "#{appdir}/Aorta Nightly.app/Contents/MacOS/aorta", target: "aorta-nightly"`, `zap` `~/Library/Application Support/Aorta Nightly`, `~/Library/Caches/com.aorta.editor.nightly`, `~/Library/Preferences/com.aorta.editor.nightly.plist` |
| | Data / CLI on macOS | `~/Library/Application Support/Aorta`, `~/.local/bin/aorta` | `~/Library/Application Support/Aorta Nightly` (set as `AORTA_DATA_DIR` by `aorta_mac_prepare`), `~/.local/bin/aorta-nightly`; verify `mods/trust/trust.blood:985-997` `data_dir()` — it honours `AORTA_DATA_DIR` but otherwise falls back to `…/Aorta`; make trust follow the profile on macOS as it already does on Windows |
| Blood package | `package.blood` `name` / `version` | `aorta` / `X.Y.Z` | Keep package name `aorta`; version carries the suffix (e.g. `0.2.0-nightly.20261228`) |
| CLI | `mods/cli/cli.blood:107` `VERSION` | `X.Y.Z` | Same nightly version string; `newer_stable_tag` rejects suffixes, so nightly never matches the stable comparator |
| Windows installer | `windows/Aorta.iss` `AppId` (`:53`) | `{4C0D7A52-6E1B-4A95-9B2E-2F7C1D8E6A30}` | New GUID (side-by-side install, separate uninstall entry) |
| | `windows/Aorta.iss` `AppName` / `DefaultDirName` (`:73`) / `OutputBaseFilename` (`:103`) / shortcut names | `Aorta`, `{autopf}\Aorta`, `Aorta-Setup-<ver>-x64` | `Aorta Nightly`, `{autopf}\Aorta Nightly`, `Aorta-Nightly-Setup-<ver>-x64`; pass via `/DAppName=…` or new defines |
| | `windows/Aorta.iss` version info, `windows/AortaVersion.rc` | `Aorta`, numeric `X.Y.Z.0` | Product/file description `Aorta Nightly`; `AppNumericVersion` must stay four numeric parts (no suffix) |
| | AppUserModelID | None set today; Inno shortcuts use the default exe-path identity | Add explicit AUMID (`AarushVan.Aorta` vs `AarushVan.Aorta.Nightly`) if taskbar grouping/toasts matter, via `SetCurrentProcessExplicitAppUserModelID` in Windows startup and `AppUserModelID` on Inno `[Icons]` / MSIX manifest |
| | `windows/Build-Release.ps1` | `-Version`, `-NumericVersion`, output names `Aorta-<ver>-windows-x64.zip`, `Aorta-Setup-<ver>-x64.exe` | Add `-Channel nightly`: output names `Aorta-Nightly-<ver>-…`, write a `nightly` marker file into the install dir / portable ZIP root (so `release_profile` sets `nightly = true`), `channel=nightly` in `build-info.txt` |
| | `app/release.blood` | default | Already: `AORTA_CHANNEL=nightly` or `nightly` marker → `data-nightly`, `%LOCALAPPDATA%\Aorta Nightly`; extend to a real `channel` field and install-kind aware trust/history paths |
| | Scoop | `windows/scoop/aorta.json` → `aarushvan/scoop-bucket` | Separate `aorta-nightly` manifest (new bucket or bucket PR), `persist: "data-nightly"`, autoupdate regex for nightly asset names |
| | WinGet | `windows/winget/aarushvan.Aorta*.yaml`, `PackageIdentifier: aarushvan.Aorta` | New `aarushvan.Aorta.Nightly` manifests and upstream `winget-pkgs` submission |
| Linux | `linux/aorta.desktop`, `linux/io.github.aarushvan.Aorta.metainfo.xml`, `linux/build-appimage.sh`, `linux/build-deb.sh` | `aorta`, `Exec=aorta %F`, AppImage/tarball names `Aorta-<ver>-<arch>.AppImage`, `Aorta-<ver>-linux-<arch>.tar.gz` | Defer; if added: `aorta-nightly.desktop` (distinct `StartupWMClass`), `aorta-nightly` binary/package name, separate asset names |
| Release assets / publish | `docs/RELEASING.md:23-53` naming table, `tools/Publish-Release.ps1` (`-Prerelease` exists at `:60`), `.github/workflows/preview.yml` | `vX.Y.Z`, `/releases/latest` | Nightly tag (e.g. `v<ver>-nightly.<date>`) or rolling `nightly` tag published with `-Prerelease`; macOS `Publish-Release.ps1` currently gathers only `dist/macos-arm64/build-info.txt` with `release_kind=public` + `notarized=true` (nightly would need its own folder/record or `-AllowPartial`/separate flow) |
| CI | `.github/workflows/preview.yml` | Triggers on every `v*` tag (`:1-7`) and builds `Aorta-0.1.0-windows-x64.zip` hard-coded; artifact `windows-preview` | A nightly tag would currently trigger the stable workflow and fail on the hard-coded name. Add a channel condition/input, derive names from `-Version`, upload artifacts with `actions/upload-artifact` (not a Release) or publish `--prerelease`; schedule via `cron` if automatic nightlies are wanted |
| Installers | `install.sh` / `install.ps1` | `/releases/latest`, DMG regex `^Aorta-.*-macos-arm64\.dmg$`, setup regex `^Aorta-Setup-.*-x64\.exe$`, app `/Applications/Aorta.app`, CLI `aorta` | Add `--channel nightly` / `-Channel Nightly`: query `/releases/tags/<nightly>` (not `/latest`), asset regexes accepting nightly names, destination `Aorta Nightly.app`, CLI link `aorta-nightly`, uninstall scoped to the selected channel; version validators already accept suffixes (`validate_version` in `install.sh`, `Test-ValidVersion` in `install.ps1:65-69`) |
| Site / docs | `site/index.html` (static `v0.1.0` URLs at `:214`, `:219`, `:245`, `:299`, `:331-332`; install commands `:222-229`, `:256-257`), `site/download.js:8` `ASSETS` constant, `README.md`, `docs/USER-GUIDE.md`, `mac/PACKAGING.md`, `windows/INSTALLER-NOTES.md`, `SECURITY.md` | Stable links and commands | Nightly section/tab or separate page, nightly download URLs, explicit "not for daily use / may break settings" copy |
| Version tooling | `tools/Set-Version.ps1` | Updates stable manifests (`:102-150`) | Needs channel-aware targets or a nightly variant; `README.md` links only updated with `-UpdateReadmeLinks` |

## 8. Installer script hardening

The working tree substantially rewrites both installers (uncommitted; `install.sh` is now 1024
lines, `install.ps1` 758). Verified behaviour today:

### `install.sh`

- `set -euo pipefail`; `--help` (`usage()` at `:141`); flags `--prefer-brew`, `--force`,
  `--uninstall` (`:154-157`); `--uninstall` conflicts with `--prefer-brew`, `--force` and
  `AORTA_VERSION` (`:196-202`). Env: `AORTA_VERSION`, `AORTA_APP_DIR`, `AORTA_NO_CLI`.
- Architecture/OS gates: macOS `uname -m == arm64` (rejects Intel/Rosetta), macOS ≥ 15 via
  `sw_vers`; Linux `uname -m` ∈ {`x86_64`, `aarch64`} and requires `python3` + `sha256sum` for the
  Linux path. Windows directs to `install.ps1`.
- Network/checksum: `download()` uses `curl -q --proto '=https' --proto-redir '=https'
  --connect-timeout 30 --retry 3 --retry-connrefused`; asset and checksum URLs must be `https://`
  (`is_https_url`); `expected_sha256()` extracts a strict 64-hex digest for the exact file name
  from `SHA256SUMS.txt`; DMG digest verified with `shasum -a 256` (`:957`), Linux payloads with
  `sha256sum` (`:431`); mismatch aborts before install.
- macOS install: resolves target `/Applications` (if writable) else `~/Applications` or
  `AORTA_APP_DIR`; copies app with `ditto` to a temp name, swaps existing app through a backup
  with rollback on failure; `is_exec_running()` (`:97`) refuses to replace while Aorta runs
  (reinstall of the same version requires `--force`, `:933-935`). Quarantine: verified with
  `codesign --verify --deep --strict` and `spctl --assess --type execute` (`:1015-1018`); if both
  pass, quarantine is left intact; otherwise `xattr -cr` is applied with an explicit note (still
  needed for the 0.1.0 ad-hoc preview).
- Linux install: versioned directory `$XDG_DATA_HOME/aorta/releases/<sha256>` with atomic
  `mv -T` swap (`install_linux()` `:329`); tar extraction rejects absolute paths, `..`, links and
  non-file/dir members; symlink `$app_dir/aorta` and `~/.local/bin/aorta` via `link_cli_safe()`
  (`:247`).
- CLI link management: `link_cli_safe()` / `remove_cli_symlink_if_matches()` (`:229`) only replace
  or remove links that resolve into the Aorta app/install dir; `/usr/local/bin/aorta` when
  writable, else `~/.local/bin/aorta`; `AORTA_NO_CLI=1` skips.
- Uninstall: `mac_uninstall()` (`:494`) and `linux_uninstall()` (`:273`) remove the app/binary,
  managed CLI link, and empty install dirs; refuse unsafe paths (e.g. `/`, resolved path outside
  allowed roots); refuse while the installed executable is running; preserve user data/settings
  (`~/Library/Application Support/Aorta`, `~/.local/share/Aorta`, config dirs on Linux). Because
  `install.sh` has no shellcheck-independent state, a Homebrew-installed cask is not removed by
  `--uninstall` (it only removes `/Applications/Aorta.app` if present and tells the user about
  brew — verify this message in testing).

### `install.ps1`

- `param(...)` (`:38-47`): `-Version`, `-Portable`, `-AddToPath`, `-Quiet`, `-InstallDir`,
  `-PreferPackageManager`, `-Uninstall`, `-Force`. PowerShell 5.1+ compatible syntax (CI parses
  it in `checks.yml:109-132`).
- Architecture: `Get-HostArchitecture` (`:122-134`) + explicit `X64` check (`:495-499`) rejects
  Windows on ARM64 and any non-x64 OS even though `Is64BitOperatingSystem` is true there.
- Network/checksum: TLS 1.2; `Test-HttpsUrl` on asset and sums URLs; `Get-ExpectedSha256` (`:136`)
  parses `SHA256SUMS.txt`, rejects duplicate entries with conflicting digests (`:163`, `:169`);
  `Get-FileHash -Algorithm SHA256` compared case-insensitively; mismatch throws before
  install/expand; temp dir cleaned in `finally`; no `exit` calls (safe under `irm … | iex`, which
  would otherwise terminate the caller's shell).
- Install: default runs the Inno setup silently (`/SILENT` or `/VERYSILENT /SUPPRESSMSGBOXES` with
  `-Quiet`, `/NORESTART`), optional `-AddToPath` → `/MERGETASKS=addtopath`, validated `-InstallDir`
  passed as `/DIR="…"`; portable path extracts the ZIP with `Expand-ZipSafely()` (`:248`, rejects
  traversal) into `%LOCALAPPDATA%\Programs\Aorta-Portable` (or `-InstallDir`) and shows the exe.
  Same-version reinstall needs `-Force`; running-process checks use `Test-AortaRunningInDir`.
- Uninstall: `Invoke-UninstallAorta()` (`:347`) — portable removes only payload files and empty
  dirs (`Remove-PortableFiles`); Inno runs `UninstallString`/`QuietUninstallString` from
  `HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\{4C0D7A52-…}_is1` silently;
  preserves `%LOCALAPPDATA%\Aorta`; refuses while running; `-PreferPackageManager` tries winget
  (`--id aarushvan.Aorta --exact --source winget`) then Scoop (`scoop bucket add aorta …` +
  `scoop install aorta/aorta`) and never prompts.

### Gaps and safe next steps

1. **Merge, publish, and exercise the real one-line flows.** `pages.yml` copies `install.sh` /
   `install.ps1` into the Pages artifact (`:42-43`) and triggers on their changes, so the hosted
   scripts change only after merge to `main`. Test matrix to run in disposable environments:
   `curl -fsSL …/install.sh | bash`; `… | bash -s -- --force`; `… | bash -s -- --uninstall`
   (macOS in a temp `AORTA_APP_DIR` with `AORTA_NO_CLI=1`, Linux in a temp `XDG_DATA_HOME`);
   `irm …/install.ps1 | iex`; `& ([scriptblock]::Create((irm …/install.ps1))) -Uninstall`;
   `-Portable -Uninstall -InstallDir <temp>`; `-PreferPackageManager` when winget/Scoop are absent
   and present; wrong-architecture refusal cannot be tested on real arm64 Windows from CI — keep
   the code path and unit-test the mapping function.
2. **Uninstall safety checks:** confirm `--uninstall` cannot touch a `brew`-managed Caskroom
   install (should print `brew uninstall --cask aarushvan/tap/aorta` and exit non-zero or succeed
   without deleting the cask's app), resolves symlinked target dirs before deleting, and refuses
   any `AORTA_APP_DIR` that is `/`, `$HOME`, or not containing `Aorta.app` / `aorta` payload
   markers. In `install.ps1`, verify `Test-SafeInstallDir` (`:90`) rejects drive roots,
   `%LOCALAPPDATA%` itself, and `%USERPROFILE%`.
3. **Uninstall scoping for channels:** current code targets `/Applications/Aorta.app` /
   `{app}\Aorta.exe` paths only. When Nightly lands, `--uninstall` must accept a channel selector
   (or remove only the channel whose bundle/binary exists at the channel-specific path) and never
   remove the stable install while uninstalling nightly.
4. **Homebrew + flags:** `--prefer-brew` cannot honour `--force`, `AORTA_VERSION` or `AORTA_NO_CLI`
   (it warns and falls back only for version pinning today; make it skip the brew path or forward
   `--no-quarantine`-style needs explicitly). Keep `install.sh` free of any `brew` call for
   `--uninstall`.
5. **Quarantine logic:** once the default artifact is Developer ID-signed and notarized, the
   `xattr -cr` fallback stays as a no-op for passing apps; make sure it never runs when only one
   of `codesign`/`spctl` is missing (e.g. older macOS without `spctl` should still trust
   `codesign` + stapler validation) and print the verification result.
6. **PowerShell edge cases:** `-Uninstall` combined with `-Portable`/`-InstallDir`/`-Quiet` needs
   documented semantics and tests; `-Version` + `-Uninstall` should be rejected like in
   `install.sh`; keep all failures as `throw` (no `exit`) so `iex` callers are not killed.
7. **CI:** keep `bash -n` for both scripts and PowerShell parser checks (`checks.yml:27-38`,
   `:109-132`), and add shellcheck/PSScriptAnalyzer plus a `macos-15` + `windows-latest` script
   test job that runs the installers against synthetic/local release metadata (no network) or a
   temp prefix; do not gate existing one-liners on interactive prompts.

## 9. Sparkle and the notarization path

### What a paid Apple Developer account unlocks (external)

- Apple Developer Program membership (99 USD/year; individual, or organization with D-U-N-S) gives
  a **Developer ID Application** certificate (and **Developer ID Installer** for PKG). Combined
  with notarization this removes the Gatekeeper block on downloaded DMGs, lets the default public
  DMG be `Aorta-<version>-macos-arm64.dmg` instead of `-unsigned`, and makes the Homebrew cask and
  `install.sh` clean on first launch.
- The pipeline is already implemented: `mac/build-dmg.sh` reads `AORTA_SIGN_APP` +
  `AORTA_NOTARY_PROFILE` (`:124-143`), refuses partial configuration, signs nested Mach-Os then
  the app with hardened runtime + timestamp, notarizes/staples the app (`:400-414`), signs, notarizes
  and staples the DMG (`:761-764`), runs `spctl`, and records `release_kind=public`,
  `notarized=true` in `build-info.txt`. `tools/Publish-Release.ps1` includes the DMG only when
  that record is present; `install.sh` leaves quarantine untouched when `codesign` + `spctl` pass.
  `mac/PACKAGING.md:329-406` also documents the optional signed PKG
  (`AORTA_SIGN_INSTALLER` + `make_pkg`).
- Post-notarization follow-ups: update `mac/homebrew/aorta.rb` to the signed DMG URL + digest
  (remove unsigned-preview wording), `site/index.html`, `site/download.js`, `README.md`,
  `docs/USER-GUIDE.md`, `SECURITY.md`; add a macOS build+sign job so releases do not depend on one
  operator's keychain.

### CI secrets for signed/notarized macOS builds

No macOS build or signing workflow exists today (`checks.yml`, Windows-only `preview.yml`,
`pages.yml`). A `macos-15` (arm64) job needs:

| Secret / variable | Use |
| --- | --- |
| `MACOS_CERT_P12` (base64 of the exported Developer ID Application `.p12`), `MACOS_CERT_PASSWORD`, `MACOS_KEYCHAIN_PASSWORD` | Create a temporary keychain, import the cert, expose it to `codesign` (`AORTA_SIGN_APP` = identity name or SHA-1). |
| `APPLE_NOTARY_PROFILE` (e.g. `aorta-notary`) | Value for `AORTA_NOTARY_PROFILE`; register it with `xcrun notarytool store-credentials` on the runner. |
| `APPLE_ID`, `APPLE_TEAM_ID`, `APPLE_APP_SPECIFIC_PASSWORD` — **or** `APP_STORE_CONNECT_KEY_ID`, `APP_STORE_CONNECT_ISSUER_ID`, `APP_STORE_CONNECT_PRIVATE_KEY` (`.p8`) | Credentials used to create the notary profile (app-specific password path or API key path). |
| `MACOS_INSTALLER_CERT_P12` / password (optional) | Only if building/notarizing the PKG (`AORTA_SIGN_INSTALLER`). |
| `GH_TOKEN` or `permissions: contents: write` `GITHUB_TOKEN` | `tools/Publish-Release.ps1 -Publish` uploads assets to the GitHub Release. |

Runner prerequisites: `macos-15` arm64, Xcode CLT 16.3+, pinned Blood `0.0.23` downloaded and
SHA-256-verified as `preview.yml` already does for Windows, and `ditto`, `notarytool`, `stapler`,
`spctl` from the runner image. The same workflow pattern applies to Windows signing:
`AORTA_SIGN_THUMBPRINT` requires importing a `.pfx` into `CurrentUser\My` (new secret
`WIN_CERT_PFX_BASE64` + password, optional `AORTA_TIMESTAMP_URL`) before `Build-Release.ps1`
writes `signed=true`; today only the local-keychain path is documented (`docs/RELEASING.md:443-468`).

### Sparkle (optional, after notarization)

Sparkle is not present in the repository (no `Sparkle.framework`, no `SUFeedURL` / `SUPublicEDKey`
in `mac/Info.plist`; the only update mechanism is the in-flight GitHub Releases check in item 6).
Adopting it means:

- Add Sparkle 2.x (XCFramework or SPM artifact) under `Aorta.app/Contents/Frameworks`, including
  its `Installer.xpc` / `Downloader.xpc` helpers; every helper is a Mach-O that
  `mac/build-dmg.sh` must sign inside-out before the app (it currently assumes `Contents/MacOS/aorta`
  is the only executable, `:400-410`), and all must be notarized with the app.
- Add `SUFeedURL` (HTTPS, e.g. a GitHub Pages `appcast.xml`), `SUPublicEDKey`, and
  `SUEnableAutomaticChecks` / `SUScheduledCheckInterval` to `mac/Info.plist`; starting
  `SPUStandardUpdaterController` from `aorta_mac_prepare` (`app/mac_integration.m:260`) or a small
  ObjC shim, and removing/redirecting the custom `checkForUpdates:` menu items so two updaters do
  not collide.
- Publish an EdDSA-signed `appcast.xml` per channel (stable feed vs nightly feed, each with its own
  `SUFeedURL` and key pair; CI secret `SPARKLE_PRIVATE_KEY` + `generate_appcast`/`sign_update` from
  Sparkle's tools) and update it for every release.
- This conflicts with the ledger stance that auto-update is deliberately left out
  (`docs/PORT-LEDGER.md:168`, `:415`, `:520`); decide explicitly whether to amend that. For
  0.1.x the GitHub check + "Open Release Page" / `brew upgrade --cask aorta` command is the
  recommended path: no embedded framework, no feed signing keys, no new signed helpers.

---

## Suggested order

1. Finish and merge the in-flight app changes (`--doctor`, mac menu guard/CLI link, update checks),
   rebuild both artifacts, fix `SECURITY.md:43` and the stale `windows/INSTALLER-NOTES.md:38`
   note, publish a new tag through `preview.yml` + `Publish-Release.ps1`.
2. Merge the installer hardening and run the one-line install/uninstall test matrix; then refresh
   the published `install.sh` / `install.ps1` and the WinGet manifests (replace
   `__AORTA_WIN_SETUP_SHA256__` with the real digest, submit to `winget-pkgs`).
3. Buy/enroll in the external accounts (Apple Developer first — it unlocks signed macOS for every
   following step; then an OV/EV code-signing certificate for Windows; then Partner Center if the
   Store is still wanted) and add signed macOS + Windows release jobs with the secrets above.
4. Ship the Windows 11 context-menu sparse package and MSIX/Store packaging once a certificate and
   (for Store) Partner Center identity exist.
5. Design the Nightly channel end-to-end (identity keys, asset names, CI, tap/bucket/winget, site)
   as one change; do not publish a nightly artifact before the installers and update check agree
   on its channel.
