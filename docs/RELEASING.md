# Releasing Aorta

This is the release runbook for Aorta on **Windows x64** and **Apple silicon macOS**. It ties
together the three release helpers and the existing build scripts:

| Helper | Runs on | What it does |
| --- | --- | --- |
| [`windows/Build-Release.ps1`](../windows/Build-Release.ps1) | Windows, PowerShell 5.1+ | Builds `aorta.app.main` with `--release --opt z`, strips symbols, embeds the icon, writes `Aorta.exe`, the portable ZIP, the Inno Setup installer when `ISCC.exe` is installed, and `dist\SHA256SUMS.txt`. |
| [`mac/build-dmg.sh`](../mac/build-dmg.sh) | Apple silicon Mac, macOS 15+, bash | Builds `aorta.app.main` with pinned Blood, assembles `Aorta.app` (`Info.plist`, icon, icon fonts, notices), signs it (ad-hoc by default, Developer ID + notarized when signing variables are set), creates the drag-to-Applications DMG, verifies image and signature, and writes `SHA256SUMS.txt` + `build-info.txt`. |
| [`tools/Publish-Release.ps1`](../tools/Publish-Release.ps1) | Windows PowerShell 5.1+ or PowerShell 7 (`pwsh`) on macOS | Dry-run by default: gathers `dist\` artifacts, verifies every checksum, prints a Markdown asset table. With `-Publish` it creates or updates the GitHub release through the GitHub CLI (`gh`). |

Nothing in these scripts commits, pushes, tags locally, downloads toolchains, or publishes
without an explicit `-Publish` switch. `dist/` and `.blood/` are gitignored: build outputs are
never committed.

## Current release status: v0.1.2

`v0.1.2` is published from release commit `0a92c93`. Verified runs:

- Both published installers (Windows setup and macOS DMG): `verify-release.yml` run
  [`52309443453`](https://github.com/aarushvan/Aorta/actions/runs/52309443453) passed.
- Scoop: run [`52309542132`](https://github.com/aarushvan/Aorta/actions/runs/52309542132) passed.
- WinGet portable manifest: run [`52309710716`](https://github.com/aarushvan/Aorta/actions/runs/52309710716)
  passed, but the manifest is not yet catalogued in `microsoft/winget-pkgs`. The Inno Setup
  installer path via WinGet remains blocked.
- MSIX packaging: run [`52309542070`](https://github.com/aarushvan/Aorta/actions/runs/52309542070)
  passed (unsigned test packages only).
- Homebrew: isolated `--version` and `--doctor` checks passed against the `v0.1.2` cask. Quarantine
  was removed only from the isolated, checksum-verified test app copy — not system-wide and not
  from the released artifact.
- Nightly: packaging passed, but publication failed with HTTP 403 in run
  [`52309429321`](https://github.com/aarushvan/Aorta/actions/runs/52309429321); no nightly release
  was published.

The version examples below use `0.1.2` / `0.1.2.0`.

For bundle metadata, the PKG recipe and the smoke checks, see
[`mac/PACKAGING.md`](../mac/PACKAGING.md), [`windows/README.md`](../windows/README.md),
[`windows/INSTALLER-NOTES.md`](../windows/INSTALLER-NOTES.md),
[`windows/SMOKE-TESTS.md`](../windows/SMOKE-TESTS.md) and [`AORTA-CHECKS.md`](../AORTA-CHECKS.md).

---

## 1. Artifact naming

Replace `<version>` with the version in [`package.blood`](../package.blood) (currently `0.1.2`).

| Artifact | Built by | Checksum entry | Release asset |
| --- | --- | --- | --- |
| `dist/windows-x64/Aorta.exe` | `windows/Build-Release.ps1` | `dist/SHA256SUMS.txt` → `windows-x64/Aorta.exe` | `Aorta.exe` |
| `dist/Aorta-<version>-windows-x64.zip` | `windows/Build-Release.ps1` | `dist/SHA256SUMS.txt` → `Aorta-<version>-windows-x64.zip` | `Aorta-<version>-windows-x64.zip` |
| `dist/installer/Aorta-Setup-<version>-x64.exe` | `windows/Build-Release.ps1` (needs Inno Setup 6.3+) | `dist/SHA256SUMS.txt` → `installer/Aorta-Setup-<version>-x64.exe` | `Aorta-Setup-<version>-x64.exe` |
| `dist/macos-arm64/Aorta-<version>-macos-arm64.dmg` | `mac/build-dmg.sh` in **public** mode | `dist/macos-arm64/SHA256SUMS.txt` → `Aorta-<version>-macos-arm64.dmg` | `Aorta-<version>-macos-arm64.dmg` |
| `dist/macos-arm64/unsigned/Aorta-<version>-macos-arm64-unsigned.dmg` | `mac/build-dmg.sh` in **ad-hoc** mode | `dist/macos-arm64/unsigned/SHA256SUMS.txt` | Only as an explicitly requested, clearly labeled `-unsigned` preview; excluded by `Publish-Release.ps1` by default |
| `SHA256SUMS.txt` (release-level) | `tools/Publish-Release.ps1` staging | — | `SHA256SUMS.txt` |

`Publish-Release.ps1` also generates a release-level `SHA256SUMS.txt` in
`.blood/release-publish/<tag>/` that lists the SHA-256 of every uploaded asset, and uploads it
with them. The per-build checksum files stay next to the build outputs.

**Do not rename artifacts by hand.** File names are what the checksum files and the publish helper
match on. In particular:

- Ad-hoc (internal) macOS builds always carry `-unsigned` and live under `macos-arm64/unsigned/`.
  They are not notarized, are rejected by Gatekeeper after download quarantine, and are excluded by
  `Publish-Release.ps1` by default. A clearly labeled `-unsigned` ad-hoc preview DMG may be
  published only when explicitly requested; the signed/notarized public DMG remains the default
  release path.
- A DMG is gathered for release by `Publish-Release.ps1` only when `dist/macos-arm64/build-info.txt`
  records `release_kind=public` and `notarized=true` (written by `mac/build-dmg.sh` in public mode).
  Anything else — an internal build copied to the canonical name, or a DMG without
  `build-info.txt` — is excluded by the helper with a warning and not uploaded by it.
- The optional `.pkg` built by the manual recipe in `mac/PACKAGING.md` is not produced by
  `build-dmg.sh` and is not gathered or uploaded by `Publish-Release.ps1`.

---

## 2. Prerequisites

### Windows build machine

- Pinned Blood `0.0.23` (or `AORTA_BLOOD_HOME` pointing at it), llvm-mingw, and the link adapter
  in `.blood\toolchain\link.exe` — see [`windows/toolchain/README.md`](../windows/toolchain/README.md).
- Inno Setup 6.3+ (`ISCC.exe` on `PATH`, in `Program Files\Inno Setup 6`, or via the `ISCC`
  environment variable) to produce the setup executable. Without it the build still succeeds but
  the installer is skipped; a complete Windows release needs the setup.
- Windows PowerShell 5.1 or newer.

### macOS build machine

- Apple silicon Mac running macOS 15 or newer, in a native `arm64` terminal (not Rosetta).
- Xcode Command Line Tools 16.3 or newer (`xcode-select --install`).
- Pinned Blood `0.0.23` on `PATH` as `blood`, or `BLOOD=/path/to/blood`.
- For a **public** DMG: a `Developer ID Application` identity in the login keychain and a
  `notarytool` keychain profile (section 4).

### Publishing machine

- `git`, the GitHub CLI (`gh`, authenticated with `gh auth login` or `GH_TOKEN`), and PowerShell
  5.1+ (Windows) or PowerShell 7 `pwsh` (macOS).
- Network access to GitHub only when `-Publish` is passed. The default dry run is fully offline.

---

## 3. Release checklist

Run the steps in order. Replace `0.1.2` / `0.1.2.0` with the release version and its four-part
numeric form.

After publishing, use the release-level `SHA256SUMS.txt` to fill the digest fields in the
[Homebrew Cask](../mac/homebrew/aorta.rb), [Scoop manifest](../windows/scoop/aorta.json), and the
three-file WinGet manifest set under [`windows/winget/`](../windows/winget/) (the setup hash lives
in `aarushvan.Aorta.installer.yaml`). Use the DMG digest for Homebrew, the portable ZIP digest
for Scoop, and the setup executable digest for the Inno Setup manifests under `windows/winget/`.
Those three files are not the manifest submitted to WinGet: the supported shape is the portable ZIP
manifest, the first version is submitted by hand, and later versions go through
[`winget-release.yml`](../.github/workflows/winget-release.yml). Follow
[`windows/winget/README.md`](../windows/winget/README.md), and confirm the GitHub latest-release
endpoint resolves publicly and each package channel serves the updated manifest before advertising
the corresponding install command. Aorta is not available in WinGet until the checks listed there
pass.

### Step 1 — Prepare the version commit

1. Update `version: "<version>"` in [`package.blood`](../package.blood).
2. Update `CFBundleShortVersionString` to the same value in [`mac/Info.plist`](../mac/Info.plist);
   `build-dmg.sh` refuses to build if the two differ. Bump `CFBundleVersion` (or export
   `AORTA_BUILD_NUMBER`) for a new build number.
3. Confirm the tree is on the intended commit and review `git status` (build outputs in `dist/`
   and `.blood/` are ignored). Commit the version bump. Decide whether you will push a tag
   yourself or let the publish helper create it at the commit you are on.
4. Optional but recommended: check the guard suites on the exact commit before packaging, e.g.
   `powershell -NoProfile -ExecutionPolicy Bypass -File tools\hb.ps1 -Lane app check app` (or the
   lane relevant to your change) and the tests listed in [`AORTA-CHECKS.md`](../AORTA-CHECKS.md).

### Step 2 — Build the Windows artifacts (Windows)

From the repository root:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File windows\Build-Release.ps1 -Version 0.1.2 -NumericVersion 0.1.2.0
```

The defaults in the script are `0.1.2` / `0.1.2.0`; always pass `-Version` and `-NumericVersion`
explicitly for a release so the names cannot drift from step 1. Record the output: it prints
the unstripped and stripped sizes, each artifact path, and each SHA-256.

Expected files:

- `dist\windows-x64\Aorta.exe`
- `dist\Aorta-0.1.2-windows-x64.zip`
- `dist\installer\Aorta-Setup-0.1.2-x64.exe`
- `dist\SHA256SUMS.txt`

Verify on Windows:

```powershell
Get-Content dist\SHA256SUMS.txt
Get-FileHash dist\windows-x64\Aorta.exe, dist\Aorta-0.1.2-windows-x64.zip, dist\installer\Aorta-Setup-0.1.2-x64.exe -Algorithm SHA256
```

If the script reports that Inno Setup (`ISCC.exe`) is not installed, the setup was skipped. Install
Inno Setup 6.3+ and re-run, because a complete release includes `Aorta-Setup-<version>-x64.exe`.

Windows builds are **unsigned** unless you sign them yourself (section 4.2). Do not describe an
unsigned build as signed.

### Step 3 — Build the macOS DMG (Apple silicon Mac)

Pick exactly one mode.

**A. Public, signed and notarized release DMG** (the default release DMG):

```bash
export AORTA_SIGN_APP="Developer ID Application: Your Name (TEAMID)"
export AORTA_NOTARY_PROFILE="aorta-notary"
bash mac/build-dmg.sh
```

**B. Ad-hoc DMG** (unsigned preview for testing the bundle; excluded by `Publish-Release.ps1` by default, and published only as a clearly labeled `-unsigned` preview when explicitly requested):

```bash
unset AORTA_SIGN_APP AORTA_NOTARY_PROFILE AORTA_SIGN_INSTALLER
bash mac/build-dmg.sh
```

Useful overrides: `BLOOD=/path/to/blood`, `AORTA_BUILD_NUMBER=42`, `AORTA_DIST_ROOT=<dir>`,
`AORTA_ENTRY=<entry>` (default `aorta.app.main`, the desktop app; `aorta.main` is the small
CLI probe and not the editor). `bash mac/build-dmg.sh --help` lists them all.

What the script does:

1. Refuses non-macOS hosts, Intel/Rosetta shells, macOS older than 15, missing tools, Blood other
   than the pinned `0.0.23`, `Info.plist`/`package.blood` version drift, missing icon sources, and
   missing icon fonts — before compiling.
2. Builds `aorta.app.main` with `--release --opt z`, then checks `lipo -archs` is exactly
   `arm64` and `vtool -show-build` reports `minos 15.0`.
3. Assembles `Aorta.app` under `.blood/macos-arm64/stage/` with `Contents/Info.plist`,
   `Contents/MacOS/aorta`, `Contents/Resources/AppIcon.icns` (from `mac/assets/AppIcon.icon` /
   `AppIcon.png`, or a checked-in `AppIcon.icns`), `codicon.ttf`, `seti.ttf` (the macOS runtime
   loads both from `Contents/Resources`), the font licence texts and `THIRD-PARTY-NOTICES.md`.
4. Ad-hoc signs the app (`codesign --force --sign -`) in internal mode, or Developer ID signs with
   hardened runtime and timestamp, notarizes and staples the app, signs the DMG, notarizes and
   staples the DMG, and runs `spctl` in public mode.
5. Creates the DMG with `Aorta.app` and an `Applications -> /Applications` symlink, verifies it
   with `hdiutil verify`, mounts it read-only, checks the symlink target, the app signature, the
   mounted payload against the staged build, and (public mode) the stapled ticket.
6. Writes `SHA256SUMS.txt` (`shasum -a 256 -c` verified) and `build-info.txt` next to the DMG.

Expected outputs:

- Public: `dist/macos-arm64/Aorta-0.1.2-macos-arm64.dmg`, `SHA256SUMS.txt`, `build-info.txt`
  (with `release_kind=public`, `signing=developer-id+notarized`, `notarized=true`).
- Ad-hoc: `dist/macos-arm64/unsigned/Aorta-0.1.2-macos-arm64-unsigned.dmg`, `SHA256SUMS.txt`,
  `build-info.txt` (with `release_kind=internal`, `signing=ad-hoc`, `notarized=false`).

Verify on the Mac:

```bash
shasum -a 256 -c dist/macos-arm64/SHA256SUMS.txt        # public
shasum -a 256 -c dist/macos-arm64/unsigned/SHA256SUMS.txt   # ad-hoc
cat dist/macos-arm64/build-info.txt
```

A public build needs **both** `AORTA_SIGN_APP` and `AORTA_NOTARY_PROFILE`. Setting only one of
them, or setting only `AORTA_SIGN_INSTALLER`, stops with an "incomplete signing configuration"
error. `AORTA_SIGN_INSTALLER` is only used by the PKG recipe in `mac/PACKAGING.md`.

### Step 4 — Copy the Windows and macOS artifacts to the release Mac

Do the publishing on one machine so the asset list and checksums are validated together. The
helper expects this layout under `-DistDir`:

```text
Aorta-release/
  dist/
    installer/
      Aorta-Setup-0.1.2-x64.exe
    windows-x64/
      Aorta.exe
    Aorta-0.1.2-windows-x64.zip
    SHA256SUMS.txt                    # Windows checksums (relative to dist/)
    macos-arm64/
      Aorta-0.1.2-macos-arm64.dmg    # public build only
      SHA256SUMS.txt                  # macOS checksums (relative to macos-arm64/)
      build-info.txt                  # must record release_kind=public, notarized=true
```

**From Windows to the Mac.** Bundle the Windows files (PowerShell, repository root):

```powershell
$ver = '0.1.2'
Compress-Archive -Path dist\installer, dist\windows-x64, "dist\Aorta-$ver-windows-x64.zip", dist\SHA256SUMS.txt `
  -DestinationPath "Aorta-$ver-dist-windows.zip" -Force
scp "Aorta-$ver-dist-windows.zip" you@your-mac.local:~/Aorta-release/
```

Use `scp`, AirDrop, a USB stick or any file share — the archive keeps the relative layout, which
matters because `dist\SHA256SUMS.txt` names files as `installer/...` and `windows-x64/...`.
If the Mac has SSH access to Windows you can instead copy the tree directly with `scp -r`; never
copy the Windows files loose into one flat folder.

**On the release Mac.** Unpack and verify:

```bash
mkdir -p ~/Aorta-release && cd ~/Aorta-release
unzip -o Aorta-0.1.2-dist-windows.zip -d dist
(cd dist && shasum -a 256 -c SHA256SUMS.txt)
```

Then place the macOS output in the same `dist/macos-arm64/` folder:

- Built on this Mac: copy the whole folder, including `build-info.txt`:
  ```bash
  mkdir -p ~/Aorta-release/dist
  cp -R /path/to/Aorta/dist/macos-arm64 ~/Aorta-release/dist/
  ```
- Built on another Mac: transfer the **whole** `dist/macos-arm64` directory (DMG, `SHA256SUMS.txt`,
  `build-info.txt`) the same way (archive + `scp`/AirDrop/USB, or
  `rsync -av /path/to/Aorta/dist/macos-arm64/ you@release-mac:~/Aorta-release/dist/macos-arm64/`).
  A DMG copied without `build-info.txt` cannot be confirmed as a public build and is excluded.

Verify the macOS set on the release Mac:

```bash
(cd ~/Aorta-release/dist/macos-arm64 && shasum -a 256 -c SHA256SUMS.txt)
grep -E '^(release_kind|notarized|artifact)=' ~/Aorta-release/dist/macos-arm64/build-info.txt
# expected: release_kind=public and notarized=true
```

> Publishing from Windows instead works too: copy `dist/macos-arm64` from the Mac into `dist\` on
> Windows and run `tools\Publish-Release.ps1` there.

If you only built an ad-hoc DMG (or none), the release will contain Windows artifacts only.
`Publish-Release.ps1` prints a yellow warning when a DMG is excluded — read it and confirm that
is what you want before publishing.

### Step 5 — Validate and preview the asset list (dry run)

On the release Mac (PowerShell 7) or on Windows:

```bash
pwsh ./tools/Publish-Release.ps1 -DistDir ~/Aorta-release/dist
```

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\Publish-Release.ps1 -DistDir C:\path\to\Aorta-release\dist
```

`-DistDir` defaults to `<repo>/dist`, so you can also place the collected `dist` there and omit
it. The dry run makes **no network calls** and touches no tracked files; it only writes the
gitignored staging folder `.blood/release-publish/<tag>/` (release-level `SHA256SUMS.txt` and
the generated `notes.md`, ready to inspect). It:

1. reads the version from `package.blood` unless `-Version` is given, and checks it against the
   artifact names;
2. requires `Aorta-Setup-<version>-x64.exe`, `Aorta-<version>-windows-x64.zip` and
   `windows-x64/Aorta.exe` (use `-AllowPartial` to publish only what is present), and checks
   that `windows-x64/build-info.txt` records `signed=true` unless `-AllowUnsignedWindows` is
   explicitly passed;
3. verifies each artifact against `dist/SHA256SUMS.txt` / `dist/macos-arm64/SHA256SUMS.txt`, and
   verifies every other entry in each of those checksum files, so a stale checksum file fails;
4. gathers the macOS DMG only if `macos-arm64/build-info.txt` says `release_kind=public` and
   `notarized=true`; an internal/unsigned DMG or a DMG without `build-info.txt` is excluded with a
   warning and not uploaded by the helper (an explicitly requested `-unsigned` preview is attached
   separately, never as the default signed DMG);
5. stages the release-level `SHA256SUMS.txt` (and generated notes) under
   `.blood/release-publish/<tag>/` and prints the Markdown asset table, the planned
   `gh release create` command, and any skipped/excluded items.

A complete release lists five files: the Windows setup, the portable ZIP, `Aorta.exe`, the macOS
DMG and `SHA256SUMS.txt`. Fix any checksum mismatch or missing artifact before continuing; never
edit a checksum file to make it pass — rebuild the artifact.

Optional: `-MarkdownOut assets.md` writes the table to a file for release notes or announcements.

### Step 6 — Publish the GitHub release

Dry run first, then create a **draft** release (the default):

```bash
pwsh ./tools/Publish-Release.ps1 -DistDir ~/Aorta-release/dist -Publish
```

This requires `gh` on `PATH` and authenticated. With no `-Target`, the helper:

- checks whether tag `<Tag>` (default `v<version>`, i.e. `v0.1.2`) already exists on `origin`;
- if it exists, passes `--verify-tag` so the release attaches to that tag;
- if it does not exist, creates the tag at the current `HEAD` commit of the checkout (`--target
  <sha>`). Check out the release commit first, or pass `-Target <commit-or-branch>` explicitly.

The draft gets the title `Aorta <version>` (override with `-Title`), generated notes containing
the asset table and verification commands (override with `-NotesFile <file.md>`), and all five
assets. Review the draft on GitHub: title, notes, tag target, asset list and SHA-256 values.

Then either click **Publish release** in the GitHub UI, or publish from the command line:

```bash
# Publish the existing draft (uploads anything missing first, then flips draft -> published)
pwsh ./tools/Publish-Release.ps1 -DistDir ~/Aorta-release/dist -Publish -NoDraft

# Or create a release published immediately (no draft step) with a custom tag/title/notes
pwsh ./tools/Publish-Release.ps1 -DistDir ~/Aorta-release/dist -Publish -NoDraft \
  -Tag v0.1.2 -Title "Aorta 0.1.2" -NotesFile release-notes.md
```

Rules when the release already exists:

- Assets that are missing are uploaded.
- Assets whose GitHub digest (`sha256:...`) matches the local file are left untouched.
- Assets that exist with a **different** digest are never overwritten by default: the helper stops
  before uploading anything and lists the conflicts. Re-run with `-ReplaceAssets` to delete and
  re-upload exactly those conflicting assets (the helper never passes `gh`'s `--clobber`).
- Release notes/title are only edited when you pass `-NotesFile` / `-Title`; `-Prerelease` and
  `-Latest` are applied when passed. `-Repo owner/name` overrides the repository inferred from the
  checkout's `origin` remote.

Other switches: `-Version <v>` (default from `package.blood`), `-Tag <tag>` (default `v<version>`),
`-AllowPartial` (do not require the Windows artifacts; useful for a macOS-only release built with
`-DistDir` pointing at a folder that only has `macos-arm64/`).

The helper never deletes a release, never pushes commits or local tags, and never publishes a
draft unless `-NoDraft` is passed.

### Step 7 — Verify the published release

1. Open the release page and confirm the asset list, sizes and checksums match the Markdown table
   printed by the helper.
2. Download `SHA256SUMS.txt` and every asset into one empty folder and verify:
   - macOS: `shasum -a 256 -c SHA256SUMS.txt`
   - Windows: compare `Get-FileHash -Algorithm SHA256 <file>` with the matching line.
3. Smoke-test from the downloaded copies, not from the build tree:
   - **Windows:** follow [`windows/SMOKE-TESTS.md`](../windows/SMOKE-TESTS.md). Install with
     `Aorta-Setup-<version>-x64.exe` (per-user, no elevation), launch from the Start Menu, open,
     edit and save a file; extract the portable ZIP and run `Aorta.cmd`; if the release is
     unsigned, confirm SmartScreen's warning is the only block and the notes say unsigned.
   - **macOS (public DMG):** on a clean Apple silicon Mac with macOS 15+, open the downloaded DMG,
     drag `Aorta.app` to Applications, eject, launch from Finder, exercise open/edit/save, quit
     and relaunch from the Dock. Confirm:
     ```bash
     codesign --verify --deep --strict --verbose=2 /Applications/Aorta.app
     spctl -a -vv /Applications/Aorta.app
     xcrun stapler validate /Applications/Aorta.app
     lipo -archs /Applications/Aorta.app/Contents/MacOS/aorta   # arm64
     ```
   - The full macOS smoke list (DMG, optional PKG, architecture, unsigned-build expectations,
     upgrade/removal) is in [`mac/PACKAGING.md`](../mac/PACKAGING.md#release-smoke-checks).
4. If a published asset is wrong, do not silently replace it: prefer a new patch version. If you
   must correct a draft, fix it before publishing; for a published release only use
   `-ReplaceAssets` after telling users, and update the release notes.

---

## 4. Signing and notarization notes

### 4.1 macOS

Nothing about identities, Team IDs or notary credentials lives in the repository; everything
comes from the release Mac's environment and keychain.

| Variable | Needed for | Meaning |
| --- | --- | --- |
| `AORTA_SIGN_APP` | Public DMG | `Developer ID Application` identity name or SHA-1, as listed by `security find-identity -v -p codesigning`. Used for the app bundle and the DMG. |
| `AORTA_NOTARY_PROFILE` | Public DMG | Keychain profile created beforehand with `xcrun notarytool store-credentials "<profile>"`. |
| `AORTA_SIGN_INSTALLER` | Not used by `build-dmg.sh` | `Developer ID Installer` identity used only by the PKG recipe in `mac/PACKAGING.md`. Ignored with a note when the other two are set; on its own it is an error. |

One-time keychain setup on the release Mac:

```bash
security find-identity -v -p codesigning          # copy the Developer ID Application name/SHA-1
xcrun notarytool store-credentials "aorta-notary" # prompts for Apple ID, Team ID, app-specific password
```

Public mode (`AORTA_SIGN_APP` + `AORTA_NOTARY_PROFILE` set):

1. Signs any nested Mach-O helpers inside the bundle first (none today; the only executable is
   `Contents/MacOS/aorta`), then signs `Aorta.app` with `--force --options runtime --timestamp
   --sign "$AORTA_SIGN_APP" --identifier com.aorta.editor`.
2. Zips the app with `ditto -c -k --keepParent`, submits it with
   `xcrun notarytool submit ... --wait`, staples and validates the app, and re-verifies the
   signature.
3. Builds the DMG from the stapled app, signs the DMG with the same identity and a timestamp,
   verifies it, submits it to `notarytool`, staples and validates it, and runs
   `spctl -a -t open --context context:primary-signature`.
4. Mounts the finished DMG read-only and re-checks the layout (`Applications -> /Applications`),
   the app signature, the stapled ticket and that the payload matches the staged build.

No `--entitlements` file is passed: the app declares none. If a future feature needs an
entitlement, add a small named plist under `mac/`, justify each key, and pass it only on the app
signing command — never add blanket `allow-unsigned-executable-memory`,
`disable-library-validation` or `get-task-allow` entitlements to a public build. `--deep` is used
for verification only, never for signing.

Ad-hoc mode (none of the signing variables set):

- `codesign --force --sign - --identifier com.aorta.editor Aorta.app`; the DMG itself is
  unsigned and unnotarized.
- Output is `dist/macos-arm64/unsigned/Aorta-<version>-macos-arm64-unsigned.dmg`.
- Gatekeeper rejects it after download quarantine. It is not the default release path; a clearly
  labeled `-unsigned` preview DMG may be published only when explicitly requested, together with
  first-launch Gatekeeper instructions for users.
- `Publish-Release.ps1` still excludes it by default (and any canonical-named DMG whose
  `build-info.txt` does not say `release_kind=public`, `notarized=true`) with a warning.

Partial signing variables (one set without the other, or `AORTA_SIGN_INSTALLER` alone) stop
before building. `Publish-Release.ps1` validates checksums and checks `build-info.txt` only; it
cannot verify a macOS signature from Windows, so the signature/notarization checks are enforced by
`build-dmg.sh` on the Mac and recorded in `build-info.txt`.

### 4.2 Windows

`windows/Build-Release.ps1` and `windows/Aorta.iss` default to **unsigned** builds, and write
`signed=false` to `dist\windows-x64\build-info.txt`. SmartScreen may warn on a freshly downloaded
unsigned executable, and the release notes must say so. `tools/Publish-Release.ps1` excludes
Windows artifacts by default unless `build-info.txt` records `signed=true` (pass
`-AllowUnsignedWindows` to publish an unsigned preview intentionally).

To produce Authenticode-signed Windows artifacts with `windows/Build-Release.ps1`:

1. Set `AORTA_SIGN_THUMBPRINT` to the SHA-1 thumbprint of your code-signing certificate in
   `CurrentUser\My` (and optionally `AORTA_TIMESTAMP_URL` to an `https://` RFC 3161 timestamp
   server and `AORTA_SIGNTOOL` to an explicit `signtool.exe` path).
2. Run `windows\Build-Release.ps1 -Version <v> -NumericVersion <n>`. The script signs `Aorta.exe`
   before creating the portable ZIP and passes `/DSignUninstaller=yes` and `/Saortasign=...` to
   Inno Setup so Setup and its generated uninstaller are signed too, then records `signed=true` in
   `dist\windows-x64\build-info.txt`.
3. Verify both signed outputs before publishing:
   ```powershell
   Get-AuthenticodeSignature dist\windows-x64\Aorta.exe, dist\installer\Aorta-Setup-0.1.2-x64.exe | Format-Table Status, StatusMessage, Path
   signtool verify /pa /all dist\windows-x64\Aorta.exe
   signtool verify /pa /all dist\installer\Aorta-Setup-0.1.2-x64.exe
   ```
4. Only claim "signed" once the executable and the setup both report `Valid`. `Publish-Release.ps1`
   checks `SHA256SUMS.txt` and `build-info.txt` (`signed=true`); it does not run `signtool verify`
   itself.

---

## 5. Guard rails and troubleshooting

### `mac/build-dmg.sh`

| Message | Cause / fix |
| --- | --- |
| `run this on macOS` / `run in a native Apple silicon shell` / `running under Rosetta` | Run on an Apple silicon Mac in a native `arm64` terminal. Intel and Universal builds are not supported. |
| `macOS 15 or newer is required` | Upgrade the release Mac or run on a macOS 15+ machine. |
| `missing required tool(s): ...` / `no active developer directory` | Install Xcode Command Line Tools 16.3+: `xcode-select --install`. |
| `Blood compiler 'blood' was not found on PATH` | Install pinned Blood `0.0.23` on `PATH` or set `BLOOD=/path/to/blood`. |
| `Blood is X, expected pinned 0.0.23` | Install Blood `0.0.23`. Only set `AORTA_EXPECTED_BLOOD_VERSION` for a reviewed compiler upgrade. |
| `mac/Info.plist version '...' does not match package.blood version '...'` | Update both version fields together (step 1). |
| `AORTA_BUILD_NUMBER must be numeric` | Use digits and dots only, e.g. `42` or `42.1`. |
| `no app icon source found` / `no app icon could be produced` | Ensure `mac/assets/AppIcon.png` (1024×1024), `mac/assets/AppIcon.icon`, or `mac/assets/AppIcon.icns` exists. The recipe refuses to ship the generic Finder icon. |
| `missing icon font ...` | `mods/icons/assets/codicon.ttf` and `seti.ttf` must exist; they are copied to `Contents/Resources`. |
| `executable architecture is '...', expected exactly 'arm64'` | The compiler produced an unexpected slice. Do not strip or lipo it; fix the toolchain/target. |
| `executable minimum macOS is '...', expected '15.0'` | Fix the deployment target; the recipe does not relabel binaries. |
| `incomplete signing configuration` | Set both `AORTA_SIGN_APP` and `AORTA_NOTARY_PROFILE`, or none of the three signing variables. |
| `signing identity '...' was not found in the keychain` | Run `security find-identity -v -p codesigning` and export the exact identity or SHA-1. |
| `notarytool submission ... failed` | Check `AORTA_NOTARY_PROFILE` (`xcrun notarytool store-credentials`), Apple ID/app-specific password and network; `xcrun notarytool history --keychain-profile <profile>` shows the log. |
| `spctl rejected ...` / signature or staple verification failed | The public signing/notarization chain did not complete; do not ship. Re-run on a clean keychain state and inspect the `notarytool` log. |

### `tools/Publish-Release.ps1`

| Message | Cause / fix |
| --- | --- |
| `Dist directory not found` | Build first or pass `-DistDir`. |
| `Required artifact is missing` | Build the missing Windows artifact, copy the complete set, or pass `-AllowPartial` for a deliberately partial release. |
| `Checksum file '...' was not found` / `No checksum entry for ...` | Copy `SHA256SUMS.txt` with the artifacts (and `macos-arm64/SHA256SUMS.txt` with the DMG). Do not hand-edit checksums. |
| `Checksum mismatch for ...` / `Checksum file ... is stale` | An artifact was modified, or the checksum file lists a file that is missing. Rebuild the artifact or recopy the complete set. |
| `WARNING: macOS DMG ... excluded` | The DMG is an ad-hoc/unsigned/internal build or lacks `build-info.txt`. Build with `AORTA_SIGN_APP` + `AORTA_NOTARY_PROFILE` to include macOS; otherwise publish Windows-only deliberately. |
| `GitHub CLI (gh) was not found` / `not authenticated` | Install `gh` and run `gh auth login` (or set `GH_TOKEN`). Dry runs do not need `gh`. |
| `Release ... already has asset(s) that differ` | A remote asset's SHA-256 differs from the local file. Confirm you intend to replace it, then re-run with `-ReplaceAssets`. |
| `gh release view ... failed` | Check `-Tag`, `-Repo`, repository permissions and network; no assets were uploaded. |

### General

- Exit code `1` with `...: error: ...` means nothing was published or uploaded by that run. A
  `gh release create`/`upload` failure may leave a draft release partially populated; re-running
  is safe — matching assets are skipped, missing ones uploaded, differing ones require
  `-ReplaceAssets`.
- Staging for publishing is under `.blood/release-publish/<tag>/` (gitignored) and can be deleted
  at any time.
- Never run `git add`/`commit`/`push` on `dist/` or `.blood/`; never upload `build-info.txt` from an
  internal build or files whose checksum you have not verified. `-unsigned` macOS builds are
  excluded from the default signed release; upload one only when an `-unsigned` preview is
  explicitly requested, and keep the `-unsigned` label.

---

## 6. Quick command card

```powershell
# Windows (repo root)
powershell -NoProfile -ExecutionPolicy Bypass -File windows\Build-Release.ps1 -Version 0.1.2 -NumericVersion 0.1.2.0
powershell -NoProfile -ExecutionPolicy Bypass -File tools\Publish-Release.ps1            # dry run
powershell -NoProfile -ExecutionPolicy Bypass -File tools\Publish-Release.ps1 -Publish   # draft release
```

```bash
# macOS (repo root), public DMG
export AORTA_SIGN_APP="Developer ID Application: Your Name (TEAMID)"
export AORTA_NOTARY_PROFILE="aorta-notary"
bash mac/build-dmg.sh
pwsh ./tools/Publish-Release.ps1 -DistDir ~/Aorta-release/dist              # dry run
pwsh ./tools/Publish-Release.ps1 -DistDir ~/Aorta-release/dist -Publish     # draft release
pwsh ./tools/Publish-Release.ps1 -DistDir ~/Aorta-release/dist -Publish -NoDraft  # publish draft / live
```
