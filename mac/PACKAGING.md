# Aorta on macOS (Apple Silicon)

This directory owns the macOS bundle metadata and the packaging recipe for Aorta. The recipe
builds one native arm64 executable and wraps it in `Aorta.app`. [`build-dmg.sh`](build-dmg.sh)
creates the drag-install DMG used by the [release runbook](../docs/RELEASING.md). The manual
recipe below also covers a guided-install PKG.

- **Supported here:** macOS 15.0 or newer on Apple silicon (`arm64`).
- **Not produced here:** Intel (`x86_64`) or Universal 2 builds. Do not thin, merge slices with
  `lipo`, or pass an x86-64 target to `blood` to make this recipe pass.
- **Committed here:** [`Info.plist`](Info.plist), the app and installer artwork under [`assets/`](assets/)
  (with [`render-dmg-bg.mjs`](render-dmg-bg.mjs) to regenerate the branded DMG background), and this
  document. The recipe runs on a Mac; nothing is built, signed, or notarized in the repository.

## Bundle contract

`Aorta.app/Contents/Info.plist` is copied from [`Info.plist`](Info.plist). The packaging step
checks or fills the version fields and lints the result with `plutil`.

| Key | Value | Why |
| --- | --- | --- |
| `CFBundleExecutable` | `aorta` | The Blood desktop entry point is `aorta.app.main` (not `aorta.main`, the small CLI probe); the bundle executable is `Contents/MacOS/aorta`. |
| `CFBundleIdentifier` | `com.aorta.editor` | Stable identifier used by Launch Services, preferences, permissions, and notifications. Do not add a `-dev` suffix to a shipped build; changing it creates a different app identity. |
| `CFBundleShortVersionString` | `0.1.0` | Must match `version` in [`../package.blood`](../package.blood). Update both together. |
| `CFBundleVersion` | `1` | Build number, independent of the marketing version. Override per build with `AORTA_BUILD_NUMBER`. |
| `LSMinimumSystemVersion` | `15.0` | Matches the recipe's `MACOSX_DEPLOYMENT_TARGET=15.0` and Blood's default macOS minimum. |
| `CFBundlePackageType` | `APPL` | Application bundle. |
| `CFBundleIconFile` | `AppIcon` | The recipe uses a prebuilt `AppIcon.icns`, compiles `mac/assets/AppIcon.icon`, or falls back to `mac/assets/AppIcon.png`. |
| `CFBundleDocumentTypes` | Alternate | Finder can open text and source documents for editing, supported images for preview, and project folders. Verify each on cold launch and with an existing window. |
| `LSApplicationCategoryType` | `public.app-category.developer-tools` | App category. |
| `NSHighResolutionCapable`, `NSSupportsAutomaticGraphicsSwitching` | `true` | Retina rendering and dual-GPU Macs. |
| `NSPrincipalClass` | `NSApplication` | Standard Cocoa application entry point. |

Architecture is not a trustworthy plist property: there is no `Info.plist` key that makes an app
Apple-silicon-only. The recipe enforces it on the Mach-O executable before bundling, with
`lipo -archs` returning exactly `arm64` and `vtool -show-build` reporting `minos 15.0`. The plist
deliberately has no `LSArchitecturePriority` claim, no Intel slices, and no signing or team data.

Not in the metadata, on purpose:

- **Signing identities, Team IDs, notary credentials.** Those come from the build machine's
  environment and keychain and never live in this repository.
- **Entitlements.** The app currently needs none, so no entitlements file is declared. Add one only
  for a specific API that requires it; never add blanket `allow-unsigned-executable-memory`,
  `disable-library-validation`, or `get-task-allow` entitlements to a public build.
- **A custom document type or default handler.** Aorta edits Blood source and ordinary text; it
  does not define a new file format.

## Requirements

- A Mac with Apple silicon running macOS 15 or newer, in a native arm64 terminal (not Rosetta).
- Xcode Command Line Tools 16.3 or newer, including `clang`, `actool`, `sips`, `iconutil`,
  `codesign`, `pkgbuild`, `productbuild`, `hdiutil`, `pkgutil`, `notarytool`, `stapler`, and
  `SetFile`; `tiffutil` (bundled with macOS) combines the 1x/2x DMG background into one Retina TIFF.
- A pinned Blood compiler. The plan's baseline is Blood 0.0.23; the recipe defaults to
  `AORTA_EXPECTED_BLOOD_VERSION=0.0.23` and refuses any other version unless you explicitly
  override it as a reviewed compiler upgrade.
- An app icon source at `mac/assets/AppIcon.icon` (Xcode icon bundle, preferred) or
  `mac/assets/AppIcon.png`. The recipe stops if neither exists, so a release cannot silently ship
  the generic Finder icon. The bundled PNG uses the [Precision Arterial Arch](../brand/README.md).
- For a public signed release only: a `Developer ID Application` identity, a
  `Developer ID Installer` identity, and a notarytool keychain profile, all already installed by
  the release operator.

No administrator rights are needed to build. Installing the finished PKG or dragging the app to
`/Applications` uses the normal macOS authorization, and a per-user `~/Applications` copy needs
none.

## Reproducible build recipe

Run the blocks in order in one `/bin/bash` (or newer bash) session from the Aorta checkout. All
staging and artifacts go under the gitignored `.blood/` directory; nothing is written to tracked
files.

### 1. Inputs, guards, and version checks

```bash
set -euo pipefail
die() { printf 'aorta-macos: %s\n' "$*" >&2; exit 1; }
cd "$(git rev-parse --show-toplevel)"
REPO_ROOT="$PWD"
MAC_DIR="$REPO_ROOT/mac"

[[ "$(uname -s)" == "Darwin" ]] || die "run this on macOS"
[[ "$(uname -m)" == "arm64" ]] || die "run in a native Apple silicon shell (uname -m is $(uname -m))"
[[ "$(sysctl -n hw.optional.arm64 2>/dev/null || echo 0)" == "1" ]] || die "this is not an Apple silicon Mac"
[[ "$(sysctl -n sysctl.proc_translated 2>/dev/null || echo 0)" == "0" ]] || die "this shell is running under Rosetta; open a native arm64 terminal"

BLOOD="${BLOOD:-blood}"
EXPECTED_BLOOD_VERSION="${AORTA_EXPECTED_BLOOD_VERSION:-0.0.23}"
ACTUAL_BLOOD_VERSION="$("$BLOOD" --version | awk '{print $2}')"
[[ "$ACTUAL_BLOOD_VERSION" == "$EXPECTED_BLOOD_VERSION" ]] || \
  die "Blood is $ACTUAL_BLOOD_VERSION, expected $EXPECTED_BLOOD_VERSION; set AORTA_EXPECTED_BLOOD_VERSION only for a reviewed compiler upgrade"

PLIST_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$MAC_DIR/Info.plist")"
PACKAGE_VERSION="$(sed -nE 's/^[[:space:]]*version:[[:space:]]*"([^"]+)".*/\1/p' "$REPO_ROOT/package.blood")"
[[ -n "$PACKAGE_VERSION" && "$PLIST_VERSION" == "$PACKAGE_VERSION" ]] || \
  die "mac/Info.plist version '$PLIST_VERSION' does not match package.blood version '$PACKAGE_VERSION'"
AORTA_VERSION="$PLIST_VERSION"
AORTA_BUILD_NUMBER="${AORTA_BUILD_NUMBER:-$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$MAC_DIR/Info.plist")}"
[[ "$AORTA_BUILD_NUMBER" =~ ^[0-9]+(\.[0-9]+)*$ ]] || die "AORTA_BUILD_NUMBER must be numeric"
BUNDLE_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$MAC_DIR/Info.plist")"
[[ "$BUNDLE_ID" =~ ^[A-Za-z0-9.-]+$ ]] || die "invalid CFBundleIdentifier: $BUNDLE_ID"

UPSTREAM_DIR="$REPO_ROOT/.blood/macos-arm64"
DIST_DIR="$REPO_ROOT/.blood/dist/macos-arm64"
STAGE="$UPSTREAM_DIR/stage"
APP="$STAGE/Aorta.app"
BIN="$UPSTREAM_DIR/aorta"
mkdir -p "$UPSTREAM_DIR/store" "$DIST_DIR"
rm -rf "$STAGE"
mkdir -p "$STAGE"
```

### 2. Build the native executable

The build uses the host's default Apple silicon target. Blood already selects `apple-m1` and macOS
15.0 on this host; setting `MACOSX_DEPLOYMENT_TARGET=15.0` states the minimum explicitly.
`BLOOD_STD_STORE=0` uses the compiler's own sealed standard library rather than an unrelated
ambient store. The release build explicitly selects `--release --opt z`.

```bash
export MACOSX_DEPLOYMENT_TARGET=15.0
export BLOOD_STD_STORE=0
(cd "$REPO_ROOT" && "$BLOOD" --db "$UPSTREAM_DIR/store" load --stage-only .)
# Build the desktop GUI entry point (app/package.blood). `aorta.main` is the small CLI file-replacement tool.
(cd "$REPO_ROOT" && "$BLOOD" --db "$UPSTREAM_DIR/store" build aorta.app.main --release --opt z -o "$BIN")
chmod 0755 "$BIN"
```

Refuse anything that is not a single-slice arm64 executable with a macOS 15.0 minimum:

```bash
BIN_ARCHS="$(lipo -archs "$BIN" | tr -d '\n')"
[[ "$BIN_ARCHS" == "arm64" ]] || die "executable architecture is '$BIN_ARCHS', expected exactly 'arm64' (no x86_64 or universal binary)"
BIN_MINOS="$(vtool -show-build "$BIN" | awk '$1 == "minos" { print $2; exit }')"
[[ "$BIN_MINOS" == "15.0" ]] || die "executable minimum macOS is '$BIN_MINOS', expected '15.0'"
```

If either check fails, fix the compiler target or deployment target. Do not strip an `x86_64`
slice or relabel the app; an Intel or mixed binary is a different, unqualified deliverable.

### 3. Assemble Aorta.app

```bash
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
install -m 0755 "$BIN" "$APP/Contents/MacOS/aorta"
cp "$MAC_DIR/Info.plist" "$APP/Contents/Info.plist"
# Icon fonts are loaded from Contents/Resources on macOS (mods/icons/fonts.blood).
cp "$REPO_ROOT/mods/icons/assets/codicon.ttf" "$APP/Contents/Resources/codicon.ttf"
cp "$REPO_ROOT/mods/icons/assets/seti.ttf" "$APP/Contents/Resources/seti.ttf"
plutil -replace CFBundleShortVersionString -string "$AORTA_VERSION" "$APP/Contents/Info.plist"
plutil -replace CFBundleVersion -string "$AORTA_BUILD_NUMBER" "$APP/Contents/Info.plist"
plutil -replace CFBundleIdentifier -string "$BUNDLE_ID" "$APP/Contents/Info.plist"
plutil -lint "$APP/Contents/Info.plist"
```

Compile the icon. `actool` produces `Assets.car` and/or `AppIcon.icns` for `AppIcon.icon`; the
`sips` + `iconutil` path is the fallback for a single `AppIcon.png`. Missing icon source is a hard
failure.

```bash
ICON_BUNDLE="$MAC_DIR/assets/AppIcon.icon"
ICON_PNG="$MAC_DIR/assets/AppIcon.png"
ICON_OUT="$STAGE/icon"
mkdir -p "$ICON_OUT"
ICON_OK=0
if [[ -d "$ICON_BUNDLE" ]] && xcrun --find actool >/dev/null 2>&1; then
  if xcrun actool "$ICON_BUNDLE" \
      --compile "$ICON_OUT" \
      --app-icon AppIcon \
      --enable-on-demand-resources NO \
      --development-region en \
      --target-device mac \
      --minimum-deployment-target "$MACOSX_DEPLOYMENT_TARGET" \
      --platform macosx \
      --output-partial-info-plist "$ICON_OUT/partial.plist" \
      --include-all-app-icons >"$ICON_OUT/actool.log" 2>&1; then
    if [[ -f "$ICON_OUT/Assets.car" ]]; then
      cp -f "$ICON_OUT/Assets.car" "$APP/Contents/Resources/Assets.car"
      ICON_OK=1
    fi
    if [[ -f "$ICON_OUT/AppIcon.icns" ]]; then
      cp -f "$ICON_OUT/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
      ICON_OK=1
    fi
  else
    cat "$ICON_OUT/actool.log" >&2
  fi
fi
if [[ "$ICON_OK" != "1" && -f "$ICON_PNG" ]]; then
  ICONSET="$ICON_OUT/AppIcon.iconset"
  mkdir -p "$ICONSET"
  for sz in 16 32 128 256 512; do
    sips -z "$sz" "$sz" "$ICON_PNG" --out "$ICONSET/icon_${sz}x${sz}.png" >/dev/null
    sips -z "$((sz * 2))" "$((sz * 2))" "$ICON_PNG" --out "$ICONSET/icon_${sz}x${sz}@2x.png" >/dev/null
  done
  iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
  ICON_OK=1
fi
[[ "$ICON_OK" == "1" ]] || die "no app icon: add mac/assets/AppIcon.icon or mac/assets/AppIcon.png"
```

At this point `Contents/` contains only `Info.plist`, `MacOS/aorta`, and the icon resources.
There is no `PkgInfo`, nib, or embedded framework today. If a later change adds a framework, XPC
service, or helper app, it belongs under `Contents/Frameworks` or `Contents/Helpers`, must also be
arm64-only and macOS 15+, and must be signed before the outer app as described below.

## DMG and PKG builders

Both builders are shared by the public and internal flows. Both always copy the same staged
`$APP`; they never rebuild or re-sign the executable. The canonical implementations live in
[`build-dmg.sh`](build-dmg.sh) (`make_dmg`, `apply_dmg_layout`, `set_dmg_volume_icon`); the
condensed recipe below shows the same three passes the script runs.

### Branded DMG window (`make_dmg`)

1. **Stage.** Copy `Aorta.app`, create the `Applications -> /Applications` symlink, and copy the
   checked-in installer artwork into the hidden `.background/` dot-folder:
   [`assets/dmg/background.png`](assets/dmg/background.png) (660x400 px, 72 dpi) and
   [`assets/dmg/background@2x.png`](assets/dmg/background@2x.png) (1320x800 px, 144 dpi).
   `tiffutil -cathidpicheck background.png background@2x.png -out background.tiff` merges them
   into one multi-resolution TIFF (Finder picks the sharp representation on Retina displays); only
   `background.tiff` is kept when `tiffutil` succeeds, otherwise the 1x PNG is used with a warning.
2. **Lay out through Finder.** Create a read-write APFS image (`-format UDRW`), resize it for
   headroom, mount it read-write, copy `AppIcon.icns` to `.VolumeIcon.icns`, and run `osascript`
   to set: icon view; toolbar and status bar hidden; bounds `660x400` at screen position
   `(200, 120)`; icon size `128`; text size `13`; `arrangement` not arranged; background picture
   `.background/background.tiff` (or `background.png`); `Aorta.app` at `{180, 210}` and
   `Applications` at `{480, 210}` (icon centres in window points, matching the dotted drop-zone
   guides and the arrow in the artwork). `SetFile -a C` marks the volume root with the custom-icon
   flag, and `SetFile -c icnC` types the icon file. Finder has to flush the layout to `.DS_Store`;
   a small JXA helper (`patch_dmg_window_flags`) then clears `ShowPathbar`, `ShowSidebar`,
   `ShowToolbar`, `ShowStatusBar` and `ShowTabView` in the window-state (`bwsp`) record, because
   Finder's AppleScript dictionary has no path-bar or sidebar switch. That JXA step is best effort:
   if it fails the build only warns. The script then `sync`s and unmounts.
3. **Compress.** Convert `UDRW -> UDZO` with `-imagekey zlib-level=9`, then `hdiutil verify`.

```bash
make_dmg() {
  local src_app="$1" out="$2"
  local root="$STAGE/dmg-root" rw="$STAGE/dmg-rw.dmg" mount="$STAGE/dmg-build-mount"
  rm -rf "$root" "$rw" "$mount"
  mkdir -p "$root/.background" "$mount"
  ditto "$src_app" "$root/Aorta.app"
  ln -s /Applications "$root/Applications"
  cp "$MAC_DIR/assets/dmg/background.png" "$root/.background/background.png"
  cp "$MAC_DIR/assets/dmg/background@2x.png" "$root/.background/background@2x.png"
  tiffutil -cathidpicheck "$root/.background/background.png" \
    "$root/.background/background@2x.png" -out "$root/.background/background.tiff"
  rm -f "$root/.background/background.png" "$root/.background/background@2x.png"

  hdiutil create -volname "Aorta $AORTA_VERSION" -srcfolder "$root" \
    -ov -format UDRW -fs APFS "$rw"
  hdiutil resize -size "$(( $(du -sm "$root" | awk '{ print $1 }') + 32 ))m" "$rw"
  hdiutil attach "$rw" -readwrite -noverify -noautoopen -nobrowse -mountpoint "$mount"
  cp "$src_app/Contents/Resources/AppIcon.icns" "$mount/.VolumeIcon.icns"
  SetFile -c icnC "$mount/.VolumeIcon.icns"; SetFile -a C "$mount"
  # apply_dmg_layout: Finder icon view, hidden chrome, 660x400 window, 128 pt icons, 13 pt text,
  # not arranged, background .background:background.tiff, Aorta.app {180, 210}, Applications {480, 210}
  osascript "$STAGE/dmg-layout.applescript" "Aorta $AORTA_VERSION" "$mount" ".background:background.tiff"
  sync
  hdiutil detach "$mount"
  rm -f "$out"
  hdiutil convert "$rw" -format UDZO -imagekey zlib-level=9 -o "$out"
  rm -f "$rw"
  hdiutil verify "$out"
}
```

Regenerate the installer artwork with `node mac/render-dmg-bg.mjs` (Node 22+ and Chrome, Edge, or Chromium). It rewrites
`assets/dmg/background.svg`, `background.png` and `background@2x.png` with the Aorta palette
(`#0c0a0e` ink, `#e11d38` crimson, `#ff4757` coral, `#fff1f3` blush) and tags the PNGs with
72/144 dpi `pHYs` chunks so `tiffutil` can pair them. Keep the window, icon and slot constants in
that script and in `build-dmg.sh` (`DMG_WINDOW_*`, `DMG_ICON_SIZE`, `DMG_TEXT_SIZE`,
`DMG_APP_POS_*`, `DMG_LINK_POS_*`) in sync.

**Headless fallback.** Finder is only scriptable from a logged-in `Aqua` GUI session whose calling
terminal has Automation access to Finder. When `launchctl managername` is not `Aqua` (SSH, CI,
headless agent), when `AORTA_DMG_SKIP_FINDER_LAYOUT` is set, or when the AppleScript fails or
leaves no `.DS_Store`, the script prints a clear warning and builds the `UDZO` image
(`-imagekey zlib-level=9`) straight from the staging folder instead. That fallback still contains
`Aorta.app`, the `Applications` symlink and the hidden `.background/` artwork, but it has Finder's
plain default icon layout, no saved window frame and no custom volume icon flag.
`build-info.txt` records `dmg_layout=finder-branded` or `dmg_layout=plain-fallback`.

```bash
make_pkg() {
  local src_app="$1" out="$2" root="$STAGE/pkg-root" component="$STAGE/Aorta-component.pkg"
  rm -rf "$root" "$component"
  mkdir -p "$root"
  ditto "$src_app" "$root/Aorta.app"
  rm -f "$out"
  if [[ -n "${AORTA_SIGN_INSTALLER:-}" ]]; then
    pkgbuild --root "$root" \
      --identifier "$BUNDLE_ID.pkg" \
      --version "$AORTA_VERSION" \
      --install-location "/Applications" \
      --ownership recommended \
      --sign "$AORTA_SIGN_INSTALLER" \
      --timestamp \
      "$component"
    productbuild --package "$component" \
      --identifier "$BUNDLE_ID.installer" \
      --version "$AORTA_VERSION" \
      --sign "$AORTA_SIGN_INSTALLER" \
      --timestamp \
      "$out"
  else
    pkgbuild --root "$root" \
      --identifier "$BUNDLE_ID.pkg" \
      --version "$AORTA_VERSION" \
      --install-location "/Applications" \
      --ownership recommended \
      "$component"
    productbuild --package "$component" \
      --identifier "$BUNDLE_ID.installer" \
      --version "$AORTA_VERSION" \
      "$out"
  fi
}
```

The DMG volume contains `Aorta.app` and an `Applications` symlink back to `/Applications`, so a
drag-install works for an administrator or for a per-user `~/Applications` folder. The PKG installs
`Aorta.app` into `/Applications` without a custom postinstall script; it does not write a CLI
link, preferences, or user data.

## Public signed release

A public DMG release requires `AORTA_SIGN_APP` and `AORTA_NOTARY_PROFILE`; `AORTA_SIGN_INSTALLER`
is optional and used only by the PKG steps below. Nothing in this repository names an identity,
Team ID, Apple ID, or password.

| Variable | What to set it to |
| --- | --- |
| `AORTA_SIGN_APP` | A `Developer ID Application` identity or its SHA-1 fingerprint, as returned by `security find-identity -v -p codesigning` on the release Mac. Used for the app and the DMG. |
| `AORTA_NOTARY_PROFILE` | The keychain profile name created beforehand with `xcrun notarytool store-credentials "$AORTA_NOTARY_PROFILE"`, which prompts for the Apple ID, Team ID, and app-specific password and stores them outside the repository. |
| `AORTA_SIGN_INSTALLER` | Optional. A `Developer ID Installer` identity or its SHA-1 fingerprint, as returned by `security find-identity -v` on the release Mac. Used only for the component package and product archive, not by `build-dmg.sh`. |

The recipe refuses to guess or fall back. If none of the signing variables are set it records an
internal ad-hoc build with `-unsigned` filenames. If only one of `AORTA_SIGN_APP` and
`AORTA_NOTARY_PROFILE` is set (or `AORTA_SIGN_INSTALLER` is set alone) it stops.

```bash
if [[ -n "${AORTA_SIGN_APP:-}" && -n "${AORTA_NOTARY_PROFILE:-}" ]]; then
  AORTA_RELEASE_KIND="public"
elif [[ -z "${AORTA_SIGN_APP:-}" && -z "${AORTA_NOTARY_PROFILE:-}" && -z "${AORTA_SIGN_INSTALLER:-}" ]]; then
  AORTA_RELEASE_KIND="internal"
else
  die "set both AORTA_SIGN_APP and AORTA_NOTARY_PROFILE for a public release, or none of AORTA_SIGN_APP, AORTA_NOTARY_PROFILE and AORTA_SIGN_INSTALLER for an internal build"
fi
printf 'release kind: %s\n' "$AORTA_RELEASE_KIND"
```

### Sign, notarize, staple, package

```bash
if [[ "$AORTA_RELEASE_KIND" == "public" ]]; then
  # Sign inside-out. Today the only Mach-O file is Contents/MacOS/aorta, so this loop is a no-op,
  # but it keeps future helper executables and loose dylibs from being sealed unsigned.
  while IFS= read -r -d '' f; do
    if [[ "$f" == "$APP/Contents/MacOS/aorta" ]]; then
      continue
    fi
    if file -b "$f" | grep -q 'Mach-O'; then
      codesign --force --options runtime --timestamp \
        --sign "$AORTA_SIGN_APP" "$f"
    fi
  done < <(find "$APP/Contents" -type f -print0)

  # Sign the app bundle (this signs Contents/MacOS/aorta and seals Info.plist and Resources).
  codesign --force --options runtime --timestamp \
    --sign "$AORTA_SIGN_APP" \
    --identifier "$BUNDLE_ID" \
    "$APP"
  codesign --verify --deep --strict --verbose=2 "$APP"

  # Notarize and staple the app itself so it still launches offline after being copied out of the
  # DMG or installed by the PKG.
  APP_ZIP="$STAGE/Aorta-$AORTA_VERSION-macos-arm64-app.zip"
  rm -f "$APP_ZIP"
  ditto -c -k --keepParent "$APP" "$APP_ZIP"
  xcrun notarytool submit "$APP_ZIP" --keychain-profile "$AORTA_NOTARY_PROFILE" --wait
  xcrun stapler staple "$APP"
  xcrun stapler validate "$APP"
  codesign --verify --deep --strict --verbose=2 "$APP"

  DMG="$DIST_DIR/Aorta-$AORTA_VERSION-macos-arm64.dmg"
  make_dmg "$APP" "$DMG"
  codesign --force --timestamp --sign "$AORTA_SIGN_APP" "$DMG"
  codesign --verify --verbose=2 "$DMG"
  xcrun notarytool submit "$DMG" --keychain-profile "$AORTA_NOTARY_PROFILE" --wait
  xcrun stapler staple "$DMG"
  xcrun stapler validate "$DMG"
  spctl -a -t open --context context:primary-signature -vv "$DMG"

  PKG="$DIST_DIR/Aorta-$AORTA_VERSION-macos-arm64.pkg"
  make_pkg "$APP" "$PKG"
  pkgutil --check-signature "$PKG"
  xcrun notarytool submit "$PKG" --keychain-profile "$AORTA_NOTARY_PROFILE" --wait
  xcrun stapler staple "$PKG"
  xcrun stapler validate "$PKG"
  spctl -a -t install -vv "$PKG"
fi
```

No `--deep` is used for signing, only for verification. No `--entitlements` flag is passed because
this app declares none. If a future feature needs an entitlement, add a small named entitlements
plist under `mac/`, justify each key, and pass it on the app signing command only.

### Internal ad-hoc build (`-unsigned` preview, excluded by default)

An internal build is signed ad hoc only so macOS can verify the bundle's own seal. It is not
notarized, is not accepted by Gatekeeper after download quarantine, and must keep the `-unsigned`
suffix in its filenames and distribution folder. Ad-hoc builds are excluded from the default signed
release path (`Publish-Release.ps1` excludes them by default); a clearly labeled `-unsigned`
preview DMG may be published only when explicitly requested.

```bash
if [[ "$AORTA_RELEASE_KIND" == "internal" ]]; then
  codesign --force --sign - --identifier "$BUNDLE_ID" "$APP"
  codesign --verify --deep --strict --verbose=2 "$APP"

  IDIR="$DIST_DIR/unsigned"
  mkdir -p "$IDIR"
  DMG="$IDIR/Aorta-$AORTA_VERSION-macos-arm64-unsigned.dmg"
  PKG="$IDIR/Aorta-$AORTA_VERSION-macos-arm64-unsigned.pkg"
  make_dmg "$APP" "$DMG"
  make_pkg "$APP" "$PKG"
  printf 'INTERNAL BUILD: ad-hoc signed, not notarized, not for public release\n'
fi
```

## Confirm both formats carry the same app

Run after either branch. This mounts the DMG read-only and expands the PKG payload, then checks
that the binary is byte-identical to the staged executable and that each copy's code signature
still verifies.

```bash
DMG_MOUNT="$STAGE/check-dmg"
rm -rf "$DMG_MOUNT"
mkdir -p "$DMG_MOUNT"
hdiutil attach "$DMG" -nobrowse -readonly -mountpoint "$DMG_MOUNT" >/dev/null
if [[ -d "$DMG_MOUNT/Applications" ]]; then
  die "Applications in the DMG must be a symlink, not a directory"
fi
[[ -L "$DMG_MOUNT/Applications" && "$(readlink "$DMG_MOUNT/Applications")" == "/Applications" ]] || \
  die "DMG Applications symlink is missing or points somewhere else"
codesign --verify --deep --strict --verbose=2 "$DMG_MOUNT/Aorta.app"
cmp "$APP/Contents/MacOS/aorta" "$DMG_MOUNT/Aorta.app/Contents/MacOS/aorta"
hdiutil detach "$DMG_MOUNT" >/dev/null

PKG_CHECK="$STAGE/check-pkg"
rm -rf "$PKG_CHECK"
pkgutil --expand-full "$PKG" "$PKG_CHECK"
PKG_APP="$(find "$PKG_CHECK" -type d -name Aorta.app -prune -print -quit)"
[[ -n "$PKG_APP" && -d "$PKG_APP" ]] || die "no Aorta.app found in the expanded PKG payload"
codesign --verify --deep --strict --verbose=2 "$PKG_APP"
cmp "$APP/Contents/MacOS/aorta" "$PKG_APP/Contents/MacOS/aorta"
```

Also compare the non-code bundle contents (`Info.plist`, icon resources) and, for a public build,
confirm `stapler validate` succeeds on the mounted DMG app and on the expanded PKG app. A DMG or
PKG signature is not a substitute for the app signature.

## Checksums and build record

Write these next to the artifacts, in the directory that holds `$DMG` and `$PKG`. The record is the
reproducibility evidence the release gate asks for; keep it with the release, outside the app
bundle.

```bash
ARTIFACT_DIR="$(dirname "$DMG")"
(
  cd "$ARTIFACT_DIR"
  shasum -a 256 "$(basename "$DMG")" "$(basename "$PKG")" > SHA256SUMS.txt
  shasum -a 256 -c SHA256SUMS.txt
)
{
  printf 'product=Aorta\n'
  printf 'version=%s\n' "$AORTA_VERSION"
  printf 'build_number=%s\n' "$AORTA_BUILD_NUMBER"
  printf 'bundle_id=%s\n' "$BUNDLE_ID"
  printf 'architecture=arm64\n'
  printf 'minimum_macos=%s\n' "$MACOSX_DEPLOYMENT_TARGET"
  printf 'release_kind=%s\n' "$AORTA_RELEASE_KIND"
  printf 'blood_version=%s\n' "$ACTUAL_BLOOD_VERSION"
  printf 'blood_path=%s\n' "$(command -v "$BLOOD")"
  printf 'blood_sha256=%s\n' "$(shasum -a 256 "$(command -v "$BLOOD")" | awk '{print $1}')"
  printf 'macos=%s\n' "$(sw_vers -productVersion)"
  printf 'macos_build=%s\n' "$(sw_vers -buildVersion)"
  printf 'hardware=%s\n' "$(sysctl -n hw.model)"
  printf 'xcode=%s\n' "$(xcodebuild -version | tr '\n' ' ')"
  printf 'sdk=%s\n' "$(xcrun --sdk macosx --show-sdk-version)"
  printf 'sdk_path=%s\n' "$(xcrun --sdk macosx --show-sdk-path)"
  printf 'clang=%s\n' "$(clang --version | head -n 1)"
  printf 'source_commit=%s\n' "$(git -C "$REPO_ROOT" rev-parse HEAD 2>/dev/null || echo unknown)"
  printf 'source_changes=%s\n' "$(git -C "$REPO_ROOT" status --porcelain | wc -l | tr -d ' ')"
} > "$ARTIFACT_DIR/build-info.txt"
cat "$ARTIFACT_DIR/build-info.txt"
```

A clean `source_changes=0` on the tagged commit, the same pinned compiler version and digest, the
same SDK and command-line tools, and the same icon and plist inputs are what make a rebuild
reproducible. DMG and PKG containers are not promised to be bit-for-bit identical across machines
(timestamps and filesystem metadata can differ); compare the embedded app's binary digest, bundle
contents, and checksums recorded here.

## Explicit CLI installation (opt-in only)

Neither installer adds a command to `PATH`. The app bundle already contains the only executable; a
CLI install is just an explicit symlink to it. On Apple silicon remember that Homebrew's prefix is
`/opt/homebrew/bin` and that zsh reads `PATH` from the user's shell configuration, so a package
installed under `~/.local/bin` is not on `PATH` until that directory is added.

User-local, no administrator rights:

```sh
mkdir -p "$HOME/.local/bin"
ln -sfn /Applications/Aorta.app/Contents/MacOS/aorta "$HOME/.local/bin/aorta"
# Add once to ~/.zprofile if it is not already on PATH:
#   export PATH="$HOME/.local/bin:$PATH"
```

System-wide, if you prefer `/usr/local/bin`:

```sh
sudo mkdir -p /usr/local/bin
sudo ln -sfn /Applications/Aorta.app/Contents/MacOS/aorta /usr/local/bin/aorta
```

Do not write into `/opt/homebrew/bin` or `/usr/bin`; those are owned by Homebrew and macOS
respectively. Removing the CLI is one explicit unlink of the link you created, for example
`rm -f "$HOME/.local/bin/aorta"` or `sudo rm -f /usr/local/bin/aorta`. Never delete the app
bundle, preferences, recovery data, or workspace files as part of CLI cleanup.

If a later app release adds an in-app "Install Command Line Tool" command, it should perform the
same opt-in symlink and offer the matching unlink; it must show the resolved target path and must
not silently modify shell profiles.

## Release smoke checks

On a clean Apple silicon Mac running macOS 15, using copies downloaded through a browser (so they
carry quarantine):

1. **M01 — DMG:** verify `SHA256SUMS.txt`, open the DMG, drag `Aorta.app` to Applications, eject,
   launch from Finder, exercise open/edit/save, quit, and relaunch from the Dock.
2. **M01 — PKG:** install with Installer, confirm the installed app is the same signed version,
   launch from Finder, and check `spctl -a -t install` and `stapler validate` on the original
   artifact.
3. **Architecture:** `lipo -archs /Applications/Aorta.app/Contents/MacOS/aorta` prints only
   `arm64`; `vtool -show-build` reports `minos 15.0`; the app does not offer an Intel build.
4. **Unsigned builds:** `-unsigned` ad-hoc artifacts are expected to fail Gatekeeper after
   quarantine. They are excluded from the default signed release; a clearly labeled `-unsigned`
   preview may be published only when explicitly requested, with the Gatekeeper steps from the
   [user guide](../docs/USER-GUIDE.md#macos-15-apple-silicon-arm64).
5. **Upgrade and removal:** install over an older version with both formats, confirm settings and
   recovery data survive, remove via Finder or the PKG's owned files only, and confirm workspace
   files and any manually created CLI link are left as documented.
