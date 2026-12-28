#!/bin/bash
# build-dmg.sh - reproducible Aorta.app + drag-to-Applications DMG for Apple silicon.
#
# Builds the Aorta desktop editor (Blood entry point `aorta.app.main`, the same entry
# windows\Build-Release.ps1 ships) with a pinned Blood compiler, assembles
# Aorta.app/Contents/{Info.plist,MacOS/aorta,Resources/{AppIcon.icns,codicon.ttf,seti.ttf,...}},
# signs it, creates a branded drag-to-Applications DMG (Aorta background artwork + volume icon and
# a Finder window layout written through a mounted read-write UDRW image, then compressed to UDZO
# with maximum zlib compression), verifies the image and the signature, and writes SHA256SUMS.txt
# + build-info.txt.
#
# The installer window layout (.DS_Store) is written headlessly via mac/dmg-layout.py using
# hash-pinned pure-Python ds-store + mac-alias (no Finder GUI, no Automation permission required,
# works on headless CI and SSH). If the headless generator is unavailable, the script falls back
# to Finder (osascript) when run in an Aqua GUI session, or finally to the plain default layout.
#
# Two release kinds, chosen only from the environment (never guessed):
#   - No signing variables set -> internal ad-hoc build. The app is signed ad-hoc, the DMG is
#     NOT notarized and keeps the `-unsigned` name in dist/macos-arm64/unsigned/.
#     It must never be published as a public release.
#   - AORTA_SIGN_APP + AORTA_NOTARY_PROFILE both set -> public release:
#     Developer ID hardened-runtime signature, notarized and stapled app and DMG,
#     dist/macos-arm64/Aorta-<version>-macos-arm64.dmg.
#   - Anything in between (including AORTA_SIGN_INSTALLER on its own) stops with an error.
#
# Environment:
#   BLOOD                          Blood executable (default: `blood` on PATH)
#   AORTA_EXPECTED_BLOOD_VERSION  pinned compiler version (default: 0.0.23)
#   AORTA_ENTRY                   Blood entry point (default: aorta.app.main; the legacy
#                                  `aorta.main` probe from mac/PACKAGING.md is NOT the editor)
#   AORTA_BUILD_NUMBER            CFBundleVersion override (default: mac/Info.plist)
#   AORTA_DIST_ROOT               artifact root (default: <repo>/dist)
#   AORTA_SIGN_APP                Developer ID Application identity or SHA-1 (public only)
#   AORTA_NOTARY_PROFILE          notarytool keychain profile (public only)
#   AORTA_SIGN_INSTALLER          accepted but NOT used here (this script builds no PKG)
#   AORTA_DMG_SKIP_FINDER_LAYOUT  set (non-empty) to skip the Finder (osascript) fallback; the
#                                  headless .DS_Store layout (mac/dmg-layout.py) still runs
#   AORTA_DMG_PLAIN_LAYOUT        set (non-empty) to skip all custom DMG window layout
#   AORTA_DMG_PYTHON              Python interpreter to use for mac/dmg-layout.py (optional)
#   AORTA_DMG_UNIVERSAL           set to 1 to build a Universal 2 (arm64 + x86_64) DMG: the native
#                                  arm64 slice is built as usual, then a second slice is cross-compiled
#                                  with BLOOD_CPU=generic --target x86_64-apple-macosx15.0 --lto full
#                                  --release --opt z and merged with lipo before signing. Default is
#                                  unset (arm64-only). The universal artifact is written under
#                                  dist/macos-universal/ (unsigned/ for ad-hoc builds).
#
# Usage:
#   bash mac/build-dmg.sh            # ad-hoc internal DMG
#   bash mac/build-dmg.sh --help
#   AORTA_SIGN_APP="Developer ID Application: ..." \
#   AORTA_NOTARY_PROFILE="aorta-notary" bash mac/build-dmg.sh
#
# Requires macOS 15+ on Apple silicon (native arm64 shell, not Rosetta), Xcode Command Line
# Tools 16.3+, and Blood 0.0.23. See mac/PACKAGING.md and docs/RELEASING.md.
#
# The script is written for the /bin/bash 3.2 that ships with macOS: no bash 4-only syntax.

set -euo pipefail

SCRIPT_NAME="build-dmg"
die() { printf '%s: error: %s\n' "$SCRIPT_NAME" "$*" >&2; exit 1; }
note() { printf '%s: %s\n' "$SCRIPT_NAME" "$*"; }
step() { printf '\n==> %s\n' "$*"; }

usage() {
    cat <<'EOF'
Usage: bash mac/build-dmg.sh [--help]

Build Aorta.app and a drag-to-Applications DMG on an Apple silicon Mac (macOS 15+).

Without signing variables the app is ad-hoc signed and the DMG is an internal, unnotarized
build written to dist/macos-arm64/unsigned/Aorta-<version>-macos-arm64-unsigned.dmg.

With BOTH AORTA_SIGN_APP and AORTA_NOTARY_PROFILE set, the app and DMG are Developer ID
signed, notarized and stapled, and the public artifact is written to
dist/macos-arm64/Aorta-<version>-macos-arm64.dmg.

Environment overrides:
  BLOOD                          Blood executable (default: blood)
  AORTA_EXPECTED_BLOOD_VERSION  pinned Blood version (default: 0.0.23)
  AORTA_ENTRY                   Blood entry point (default: aorta.app.main)
  AORTA_BUILD_NUMBER            CFBundleVersion (default: mac/Info.plist)
  AORTA_DIST_ROOT               artifact root (default: <repo>/dist)
  AORTA_SIGN_APP                Developer ID Application identity or SHA-1 (public only)
  AORTA_NOTARY_PROFILE          notarytool keychain profile (public only)
  AORTA_DMG_SKIP_FINDER_LAYOUT  set (non-empty) to skip Finder AppleScript fallback
  AORTA_DMG_PLAIN_LAYOUT        set (non-empty) to skip all custom DMG window layout
  AORTA_DMG_PYTHON              Python interpreter for mac/dmg-layout.py (optional)
  AORTA_DMG_UNIVERSAL           set to 1 for a Universal 2 (arm64 + x86_64) DMG
                                (dist/macos-universal/unsigned/, or dist/macos-universal/ when signing)

The script never publishes anything and never commits or modifies tracked files.
EOF
}

case "${1:-}" in
    -h|--help)
        usage
        exit 0
        ;;
    "")
        ;;
    *)
        die "unknown argument '$1' (try: bash mac/build-dmg.sh --help)"
        ;;
esac

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
MAC_DIR="$REPO_ROOT/mac"
cd "$REPO_ROOT"

# ---------------------------------------------------------------------------
# 1. Host, tool, compiler, and version guards
# ---------------------------------------------------------------------------
step "Checking host and prerequisites"

[ "$(uname -s)" = "Darwin" ] || die "run this on macOS (found '$(uname -s)'). The Apple silicon DMG is built on a Mac."
[ "$(uname -m)" = "arm64" ] || die "run in a native Apple silicon shell (uname -m is '$(uname -m)'; x86_64/Intel and Rosetta builds are not supported)"
[ "$(sysctl -n hw.optional.arm64 2>/dev/null || echo 0)" = "1" ] || die "this is not an Apple silicon Mac (hw.optional.arm64 is not 1)"
[ "$(sysctl -n sysctl.proc_translated 2>/dev/null || echo 0)" = "0" ] || die "this shell is running under Rosetta; open a native arm64 terminal"

MISSING_TOOLS=""
for tool in awk sed grep tr wc head find cmp file ditto install lipo vtool otool plutil codesign hdiutil sips iconutil clang xcrun xcode-select sw_vers sysctl date shasum du readlink sync; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        MISSING_TOOLS="$MISSING_TOOLS $tool"
    fi
done
[ -z "$MISSING_TOOLS" ] || die "missing required tool(s):$MISSING_TOOLS. Install Xcode Command Line Tools 16.3 or newer (xcode-select --install) and retry."
xcode-select -p >/dev/null 2>&1 || die "no active developer directory; install Xcode Command Line Tools with: xcode-select --install"
[ -x /usr/libexec/PlistBuddy ] || die "missing /usr/libexec/PlistBuddy (part of macOS); cannot read mac/Info.plist"

MACOS_VERSION="$(sw_vers -productVersion)"
MACOS_MAJOR="${MACOS_VERSION%%.*}"
[[ "$MACOS_MAJOR" =~ ^[0-9]+$ ]] && [ "$MACOS_MAJOR" -ge 15 ] || die "macOS 15 or newer is required (found $MACOS_VERSION)"

# Release kind: both signing variables -> public; none of the three -> internal ad-hoc.
SIGN_APP="${AORTA_SIGN_APP:-}"
NOTARY_PROFILE="${AORTA_NOTARY_PROFILE:-}"
SIGN_INSTALLER="${AORTA_SIGN_INSTALLER:-}"
if [ -n "$SIGN_APP" ] && [ -n "$NOTARY_PROFILE" ]; then
    AORTA_RELEASE_KIND="public"
    if [ -n "$SIGN_INSTALLER" ]; then
        note "AORTA_SIGN_INSTALLER is set but ignored: this script builds a DMG, not a PKG"
    fi
elif [ -z "$SIGN_APP" ] && [ -z "$NOTARY_PROFILE" ] && [ -z "$SIGN_INSTALLER" ]; then
    AORTA_RELEASE_KIND="internal"
else
    die "incomplete signing configuration. Set BOTH AORTA_SIGN_APP and AORTA_NOTARY_PROFILE for a signed, notarized release, or set none of AORTA_SIGN_APP, AORTA_NOTARY_PROFILE and AORTA_SIGN_INSTALLER for an ad-hoc internal build. (This script builds a DMG only and does not use AORTA_SIGN_INSTALLER.)"
fi

if [ "$AORTA_RELEASE_KIND" = "public" ]; then
    for tool in security spctl; do
        command -v "$tool" >/dev/null 2>&1 || die "missing required tool '$tool' for a signed release"
    done
    xcrun --find notarytool >/dev/null 2>&1 || die "xcrun notarytool was not found; install Xcode Command Line Tools 16.3 or newer"
    xcrun --find stapler >/dev/null 2>&1 || die "xcrun stapler was not found; install Xcode Command Line Tools 16.3 or newer"
    if ! security find-identity -v -p codesigning 2>/dev/null | grep -iF -- "$SIGN_APP" >/dev/null; then
        die "signing identity '$SIGN_APP' was not found in the keychain. List valid identities with: security find-identity -v -p codesigning"
    fi
fi

BLOOD="${BLOOD:-blood}"
EXPECTED_BLOOD_VERSION="${AORTA_EXPECTED_BLOOD_VERSION:-0.0.23}"
if ! command -v "$BLOOD" >/dev/null 2>&1; then
    die "Blood compiler '$BLOOD' was not found on PATH. Install pinned Blood $EXPECTED_BLOOD_VERSION, or set BLOOD=/path/to/blood."
fi
BLOOD_PATH="$(command -v "$BLOOD")"
if [ ! -f "$BLOOD_PATH" ] || [ ! -x "$BLOOD_PATH" ]; then
    die "'$BLOOD' resolves to '$BLOOD_PATH', which is not an executable file. Set BLOOD=/path/to/blood."
fi
BLOOD_VERSION_LINE="$("$BLOOD" --version 2>/dev/null | awk 'NR == 1 { print; exit }' || true)"
ACTUAL_BLOOD_VERSION="$(printf '%s\n' "$BLOOD_VERSION_LINE" | awk '{ print $2 }')"
[ -n "$ACTUAL_BLOOD_VERSION" ] || die "could not read a version from '$BLOOD --version' (output: '$BLOOD_VERSION_LINE')"
if [ "$ACTUAL_BLOOD_VERSION" != "$EXPECTED_BLOOD_VERSION" ]; then
    die "Blood is $ACTUAL_BLOOD_VERSION ($BLOOD_PATH), expected pinned $EXPECTED_BLOOD_VERSION. Install Blood $EXPECTED_BLOOD_VERSION, or set AORTA_EXPECTED_BLOOD_VERSION only for a reviewed compiler upgrade."
fi

[ -f "$MAC_DIR/Info.plist" ] || die "missing mac/Info.plist"
[ -f "$REPO_ROOT/package.blood" ] || die "missing package.blood"

PLIST_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$MAC_DIR/Info.plist")"
PACKAGE_VERSION="$(sed -nE 's/^[[:space:]]*version:[[:space:]]*"([^"]+)".*/\1/p' "$REPO_ROOT/package.blood" | head -n 1)"
[ -n "$PACKAGE_VERSION" ] || die "could not read 'version: \"...\"' from package.blood"
[ -n "$PLIST_VERSION" ] || die "could not read CFBundleShortVersionString from mac/Info.plist"
if [ "$PLIST_VERSION" != "$PACKAGE_VERSION" ]; then
    die "mac/Info.plist version '$PLIST_VERSION' does not match package.blood version '$PACKAGE_VERSION'; update both together"
fi
AORTA_VERSION="$PLIST_VERSION"
[[ "$AORTA_VERSION" =~ ^[0-9A-Za-z._+-]+$ ]] || die "version '$AORTA_VERSION' contains characters that are unsafe in artifact names"
DMG_VOLUME_NAME="Aorta $AORTA_VERSION"

AORTA_BUILD_NUMBER="${AORTA_BUILD_NUMBER:-$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$MAC_DIR/Info.plist")}"
[[ "$AORTA_BUILD_NUMBER" =~ ^[0-9]+(\.[0-9]+)*$ ]] || die "AORTA_BUILD_NUMBER must be numeric (got '$AORTA_BUILD_NUMBER')"
BUNDLE_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$MAC_DIR/Info.plist")"
[[ "$BUNDLE_ID" =~ ^[A-Za-z0-9.-]+$ ]] || die "invalid CFBundleIdentifier: '$BUNDLE_ID'"

AORTA_ENTRY="${AORTA_ENTRY:-aorta.app.main}"
[[ "$AORTA_ENTRY" =~ ^[A-Za-z0-9_.]+$ ]] || die "AORTA_ENTRY '$AORTA_ENTRY' is not a valid Blood entry point"

# Universal 2 is opt-in. Anything other than unset/0/1 is a typo, not a silent arm64 build.
AORTA_DMG_UNIVERSAL="${AORTA_DMG_UNIVERSAL:-}"
case "$AORTA_DMG_UNIVERSAL" in
    1) UNIVERSAL=1 ;;
    ""|0) UNIVERSAL=0 ;;
    *) die "AORTA_DMG_UNIVERSAL must be 1 (Universal 2) or unset/0 (arm64 only); got '$AORTA_DMG_UNIVERSAL'" ;;
esac

# Fail early on missing packaging inputs so a release can never silently ship without an icon
# or without the icon fonts the macOS app loads from Contents/Resources.
ICON_BUNDLE="$MAC_DIR/assets/AppIcon.icon"
ICON_PNG="$MAC_DIR/assets/AppIcon.png"
ICON_ICNS_PREBUILT="$MAC_DIR/assets/AppIcon.icns"
if [ ! -d "$ICON_BUNDLE" ] && [ ! -f "$ICON_PNG" ] && [ ! -f "$ICON_ICNS_PREBUILT" ]; then
    die "no app icon source found: expected mac/assets/AppIcon.png (or mac/assets/AppIcon.icon / AppIcon.icns). Refusing to package the generic Finder icon."
fi
FONT_DIR="$REPO_ROOT/mods/icons/assets"
for font in codicon.ttf seti.ttf; do
    [ -s "$FONT_DIR/$font" ] || die "missing icon font '$FONT_DIR/$font' (required at Aorta.app/Contents/Resources/$font)"
done
[ -f "$REPO_ROOT/THIRD-PARTY-NOTICES.md" ] || die "missing THIRD-PARTY-NOTICES.md (bundled in Contents/Resources)"

# Branded DMG window: 660x400 pt Aorta artwork (1x PNG + 2x Retina PNG) with dotted drop-zone guides
# centred on the app icon slot (180, 210) and the Applications slot (480, 210). Regenerate the
# artwork with `node mac/render-dmg-bg.mjs`; keep these numbers in sync with that script.
DMG_BG_DIR="$MAC_DIR/assets/dmg"
DMG_BG_1X="$DMG_BG_DIR/background.png"
DMG_BG_2X="$DMG_BG_DIR/background@2x.png"
DMG_WINDOW_X=200
DMG_WINDOW_Y=120
DMG_WINDOW_W=660
DMG_WINDOW_H=400
DMG_ICON_SIZE=128
DMG_TEXT_SIZE=13
DMG_APP_POS_X=180
DMG_APP_POS_Y=210
DMG_LINK_POS_X=480
DMG_LINK_POS_Y=210
DMG_BG_COLOR="#101114"
DMG_LAYOUT_SCRIPT="$MAC_DIR/dmg-layout.py"
DMG_LAYOUT_REQS="$MAC_DIR/dmg-requirements.txt"
for bg in "$DMG_BG_1X" "$DMG_BG_2X"; do
    [ -s "$bg" ] || die "missing or empty DMG background '$bg'; regenerate the installer artwork with: node mac/render-dmg-bg.mjs"
done
[ -f "$DMG_LAYOUT_SCRIPT" ] || die "missing $DMG_LAYOUT_SCRIPT"
[ -f "$DMG_LAYOUT_REQS" ] || die "missing $DMG_LAYOUT_REQS"

if [ "$UNIVERSAL" = "1" ]; then
    UPSTREAM_DIR="$REPO_ROOT/.blood/macos-universal"
else
    UPSTREAM_DIR="$REPO_ROOT/.blood/macos-arm64"
fi
# A staged Blood head cannot be reused after edits or an interrupted build.
mkdir -p "$UPSTREAM_DIR"
STORE_DIR="$(mktemp -d "$UPSTREAM_DIR/store.XXXXXXXX")"
X86_STORE_DIR=""
trap 'rm -rf "$STORE_DIR"; [ -z "$X86_STORE_DIR" ] || rm -rf "$X86_STORE_DIR"' EXIT
STAGE="$UPSTREAM_DIR/stage"
APP="$STAGE/Aorta.app"
BIN="$UPSTREAM_DIR/aorta"

if [ "$UNIVERSAL" = "1" ]; then
    ARM_BIN="$UPSTREAM_DIR/aorta-arm64"
    X86_BIN="$UPSTREAM_DIR/aorta-x86_64"
else
    ARM_BIN="$BIN"
    X86_BIN=""
fi

DIST_ROOT="${AORTA_DIST_ROOT:-$REPO_ROOT/dist}"
case "$DIST_ROOT" in
    /*) ;;
    *) DIST_ROOT="$REPO_ROOT/$DIST_ROOT" ;;
esac
if [ "$UNIVERSAL" = "1" ]; then
    if [ "$AORTA_RELEASE_KIND" = "public" ]; then
        ARTIFACT_DIR="$DIST_ROOT/macos-universal"
        DMG_NAME="Aorta-$AORTA_VERSION-macos-universal.dmg"
    else
        ARTIFACT_DIR="$DIST_ROOT/macos-universal/unsigned"
        DMG_NAME="Aorta-$AORTA_VERSION-macos-universal-unsigned.dmg"
    fi
else
    if [ "$AORTA_RELEASE_KIND" = "public" ]; then
        ARTIFACT_DIR="$DIST_ROOT/macos-arm64"
        DMG_NAME="Aorta-$AORTA_VERSION-macos-arm64.dmg"
    else
        ARTIFACT_DIR="$DIST_ROOT/macos-arm64/unsigned"
        DMG_NAME="Aorta-$AORTA_VERSION-macos-arm64-unsigned.dmg"
    fi
fi
DMG="$ARTIFACT_DIR/$DMG_NAME"

export MACOSX_DEPLOYMENT_TARGET=15.0
export BLOOD_STD_STORE=0
BLOOD_BUILD_FLAGS="--release --opt z"
X86_TARGET="x86_64-apple-macosx15.0"
X86_BUILD_FLAGS="--release --opt z --lto full --target $X86_TARGET"

note "Repo:          $REPO_ROOT"
note "Entry point:   $AORTA_ENTRY"
note "Version:       $AORTA_VERSION (build $AORTA_BUILD_NUMBER, $BUNDLE_ID)"
note "Release kind:  $AORTA_RELEASE_KIND"
note "Architecture:  $([ "$UNIVERSAL" = "1" ] && printf 'universal (arm64 + x86_64)' || printf 'arm64')"
note "Blood:         $BLOOD_PATH ($ACTUAL_BLOOD_VERSION)"
note "Artifact:      $DMG"

mkdir -p "$STORE_DIR" "$ARTIFACT_DIR"
ARTIFACT_DIR="$(cd "$ARTIFACT_DIR" && pwd -P)"
DMG="$ARTIFACT_DIR/$DMG_NAME"
rm -rf "$STAGE"
mkdir -p "$STAGE"

# ---------------------------------------------------------------------------
# 2. Build the native executable (and, for AORTA_DMG_UNIVERSAL=1, the x86_64 slice)
# ---------------------------------------------------------------------------
step "Building $AORTA_ENTRY with Blood $ACTUAL_BLOOD_VERSION ($BLOOD_BUILD_FLAGS)"
rm -f "$ARM_BIN"
if ! ( cd "$REPO_ROOT" && "$BLOOD" --db "$STORE_DIR" load --stage-only . ); then
    die "Blood failed to load the workspace (load --stage-only .)"
fi
if ! ( cd "$REPO_ROOT" && "$BLOOD" --db "$STORE_DIR" build "$AORTA_ENTRY" --release --opt z -o "$ARM_BIN" ); then
    die "Blood build of '$AORTA_ENTRY' failed"
fi
[ -s "$ARM_BIN" ] || die "Blood reported success but the executable '$ARM_BIN' is missing or empty"
chmod 0755 "$ARM_BIN"

# Refuse anything that is not a single-slice arm64 executable with a macOS 15.0 minimum.
ARM_ARCHS="$(lipo -archs "$ARM_BIN" | tr -d '\n')" || die "lipo -archs failed on '$ARM_BIN'"
[ "$ARM_ARCHS" = "arm64" ] || die "executable architecture is '$ARM_ARCHS', expected exactly 'arm64' (no x86_64 or universal binary)"
ARM_MINOS="$(vtool -show-build "$ARM_BIN" | awk '$1 == "minos" { print $2; exit }')" || die "vtool -show-build failed on '$ARM_BIN'"
[ "$ARM_MINOS" = "15.0" ] || die "executable minimum macOS is '$ARM_MINOS', expected '15.0'"
note "Built arm64 executable: $(wc -c < "$ARM_BIN" | tr -d '[:space:]') bytes, arm64, minos 15.0"

# Verify the dynamic-library dependencies of one slice of a Mach-O against the system locations.
verify_slice_deps() {
    local bin="$1" arch="$2" deps raw ref
    deps="$(otool -arch "$arch" -L "$bin" 2>/dev/null)" || die "otool -arch $arch -L failed on '$bin'"
    while IFS= read -r raw; do
        [ -n "$raw" ] || continue
        case "$raw" in
            [[:space:]]*) ;;
            *) continue ;;
        esac
        ref="$(printf '%s\n' "$raw" | sed -e 's/^[[:space:]]*//' -e 's/ (compatibility version.*$//')"
        case "$ref" in
            /System/Library/*|/usr/lib/*) ;;
            *) die "$arch slice links non-system dependency '$ref' in '$bin'" ;;
        esac
    done <<EOF_DEPS
$deps
EOF_DEPS
}

if [ "$UNIVERSAL" = "1" ]; then
    step "Building x86_64 slice with Blood $ACTUAL_BLOOD_VERSION (BLOOD_CPU=generic, $X86_BUILD_FLAGS)"
    rm -f "$X86_BIN"
    X86_STORE_DIR="$(mktemp -d "$UPSTREAM_DIR/store-x86.XXXXXXXX")"
    if ! ( cd "$REPO_ROOT" && BLOOD_CPU=generic "$BLOOD" --db "$X86_STORE_DIR" load --stage-only . ); then
        die "Blood failed to load the workspace for the x86_64 slice"
    fi
    if ! ( cd "$REPO_ROOT" && BLOOD_CPU=generic "$BLOOD" --db "$X86_STORE_DIR" build "$AORTA_ENTRY" --release --opt z --lto full --target "$X86_TARGET" -o "$X86_BIN" ); then
        die "Blood build of '$AORTA_ENTRY' for $X86_TARGET failed"
    fi
    [ -s "$X86_BIN" ] || die "Blood reported success but the x86_64 executable '$X86_BIN' is missing or empty"
    chmod 0755 "$X86_BIN"
    X86_ARCHS="$(lipo -archs "$X86_BIN" | tr -d '\n')" || die "lipo -archs failed on '$X86_BIN'"
    [ "$X86_ARCHS" = "x86_64" ] || die "x86_64 slice architecture is '$X86_ARCHS', expected exactly 'x86_64'"
    X86_MINOS="$(vtool -show-build "$X86_BIN" | awk '$1 == "minos" { print $2; exit }')" || die "vtool -show-build failed on '$X86_BIN'"
    [ "$X86_MINOS" = "15.0" ] || die "x86_64 slice minimum macOS is '$X86_MINOS', expected '15.0'"
    note "Built x86_64 executable: $(wc -c < "$X86_BIN" | tr -d '[:space:]') bytes, x86_64, minos 15.0"

    # Merge before signing: the universal Mach-O is the single executable codesign seals.
    step "Merging arm64 + x86_64 with lipo -create"
    rm -f "$BIN"
    lipo -create "$ARM_BIN" "$X86_BIN" -output "$BIN" || die "lipo -create failed for '$ARM_BIN' and '$X86_BIN'"
    [ -s "$BIN" ] || die "lipo -create produced no output at '$BIN'"
    chmod 0755 "$BIN"

    BIN_ARCHS="$(lipo -archs "$BIN" | tr -d '\n')" || die "lipo -archs failed on '$BIN'"
    case "$BIN_ARCHS" in
        "arm64 x86_64"|"x86_64 arm64") ;;
        *) die "universal executable architecture is '$BIN_ARCHS', expected exactly 'arm64 x86_64'" ;;
    esac
    for slice_arch in arm64 x86_64; do
        slice_minos="$(vtool -show-build -arch "$slice_arch" "$BIN" | awk '$1 == "minos" { print $2; exit }')" || die "vtool -show-build -arch $slice_arch failed on '$BIN'"
        [ "$slice_minos" = "15.0" ] || die "$slice_arch slice minimum macOS is '$slice_minos', expected '15.0'"
        verify_slice_deps "$BIN" "$slice_arch"
    done
    note "Built universal executable: $(wc -c < "$BIN" | tr -d '[:space:]') bytes, arm64 + x86_64, both minos 15.0, dependencies system-only"
fi

# ---------------------------------------------------------------------------
# 3. Assemble Aorta.app
# ---------------------------------------------------------------------------
step "Assembling Aorta.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
install -m 0755 "$BIN" "$APP/Contents/MacOS/aorta"
cp "$MAC_DIR/Info.plist" "$APP/Contents/Info.plist"
plutil -replace CFBundleShortVersionString -string "$AORTA_VERSION" "$APP/Contents/Info.plist"
plutil -replace CFBundleVersion -string "$AORTA_BUILD_NUMBER" "$APP/Contents/Info.plist"
plutil -replace CFBundleIdentifier -string "$BUNDLE_ID" "$APP/Contents/Info.plist"
plutil -lint "$APP/Contents/Info.plist" >/dev/null || die "Info.plist failed plutil -lint"

ICON_SOURCE_USED=""
build_icon() {
    local out_dir="$APP/Contents/Resources"
    local icon_out="$STAGE/icon"
    local iconset sz
    mkdir -p "$icon_out"

    # 1. A checked-in .icns is used as-is when present.
    if [ -f "$ICON_ICNS_PREBUILT" ]; then
        [ -s "$ICON_ICNS_PREBUILT" ] || die "prebuilt icon '$ICON_ICNS_PREBUILT' is empty"
        cp -f "$ICON_ICNS_PREBUILT" "$out_dir/AppIcon.icns"
        ICON_SOURCE_USED="mac/assets/AppIcon.icns"
        return 0
    fi

    # 2. Xcode icon bundle (AppIcon.icon) through actool, as in mac/PACKAGING.md.
    if [ -d "$ICON_BUNDLE" ]; then
        if xcrun --find actool >/dev/null 2>&1; then
            if xcrun actool "$ICON_BUNDLE" \
                --compile "$icon_out" \
                --app-icon AppIcon \
                --enable-on-demand-resources NO \
                --development-region en \
                --target-device mac \
                --minimum-deployment-target "$MACOSX_DEPLOYMENT_TARGET" \
                --platform macosx \
                --output-partial-info-plist "$icon_out/partial.plist" \
                --include-all-app-icons >"$icon_out/actool.log" 2>&1; then
                if [ -s "$icon_out/AppIcon.icns" ]; then
                    cp -f "$icon_out/AppIcon.icns" "$out_dir/AppIcon.icns"
                fi
                if [ -s "$icon_out/Assets.car" ]; then
                    cp -f "$icon_out/Assets.car" "$out_dir/Assets.car"
                fi
            else
                cat "$icon_out/actool.log" >&2
                note "actool failed on $ICON_BUNDLE; falling back to AppIcon.png"
            fi
        else
            note "xcrun actool is not available (Command Line Tools only); falling back to AppIcon.png"
        fi
        if [ -s "$out_dir/AppIcon.icns" ]; then
            ICON_SOURCE_USED="mac/assets/AppIcon.icon (actool)"
            return 0
        fi
    fi

    # 3. 1024x1024 HIG-padded PNG -> .iconset -> AppIcon.icns (mac/PACKAGING.md fallback).
    if [ -f "$ICON_PNG" ]; then
        [ -s "$ICON_PNG" ] || die "icon source '$ICON_PNG' is empty"
        iconset="$icon_out/AppIcon.iconset"
        rm -rf "$iconset"
        mkdir -p "$iconset"
        for sz in 16 32 128 256 512; do
            sips -z "$sz" "$sz" "$ICON_PNG" --out "$iconset/icon_${sz}x${sz}.png" >/dev/null || die "sips failed to render ${sz}x${sz} from $ICON_PNG"
            sips -z "$((sz * 2))" "$((sz * 2))" "$ICON_PNG" --out "$iconset/icon_${sz}x${sz}@2x.png" >/dev/null || die "sips failed to render $((sz * 2))x$((sz * 2)) from $ICON_PNG"
        done
        iconutil -c icns "$iconset" -o "$out_dir/AppIcon.icns" || die "iconutil failed to build AppIcon.icns from $ICON_PNG"
        ICON_SOURCE_USED="mac/assets/AppIcon.png (sips + iconutil)"
        return 0
    fi

    die "no app icon could be produced: add mac/assets/AppIcon.png (or mac/assets/AppIcon.icon). Refusing to ship the generic Finder icon."
}
build_icon
note "App icon:      $ICON_SOURCE_USED"

# The macOS app loads both icon fonts from Contents/Resources (see mods/icons/fonts.blood).
for font in codicon.ttf seti.ttf; do
    cp -f "$FONT_DIR/$font" "$APP/Contents/Resources/$font"
    [ -s "$APP/Contents/Resources/$font" ] || die "failed to copy icon font '$font' into Contents/Resources"
done
mkdir -p "$APP/Contents/Resources/licenses"
for lic in "$FONT_DIR/licenses/"*.txt; do
    [ -f "$lic" ] || continue
    cp -f "$lic" "$APP/Contents/Resources/licenses/"
done
cp -f "$REPO_ROOT/THIRD-PARTY-NOTICES.md" "$APP/Contents/Resources/THIRD-PARTY-NOTICES.md"

for required in \
    "$APP/Contents/Info.plist" \
    "$APP/Contents/MacOS/aorta" \
    "$APP/Contents/Resources/AppIcon.icns" \
    "$APP/Contents/Resources/codicon.ttf" \
    "$APP/Contents/Resources/seti.ttf" \
    "$APP/Contents/Resources/THIRD-PARTY-NOTICES.md"; do
    [ -s "$required" ] || die "bundle assembly is incomplete: missing or empty $required"
done
note "Bundle:        $APP"

# ---------------------------------------------------------------------------
# 4. Sign (and for public releases, notarize + staple) the app
# ---------------------------------------------------------------------------
step "Signing Aorta.app ($AORTA_RELEASE_KIND)"
if [ "$AORTA_RELEASE_KIND" = "public" ]; then
    # Sign inside-out. Today the only Mach-O in the bundle is Contents/MacOS/aorta, so this
    # loop only matters for future helper executables or loose dylibs.
    while IFS= read -r -d '' f; do
        if [ "$f" = "$APP/Contents/MacOS/aorta" ]; then
            continue
        fi
        if file -b "$f" | grep 'Mach-O' >/dev/null; then
            codesign --force --options runtime --timestamp --sign "$SIGN_APP" "$f" || die "codesign failed for nested Mach-O '$f'"
        fi
    done < <(find "$APP/Contents" -type f -print0)

    # Signs Contents/MacOS/aorta and seals Info.plist and Resources.
    codesign --force --options runtime --timestamp \
        --sign "$SIGN_APP" \
        --identifier "$BUNDLE_ID" \
        "$APP" || die "codesign failed for '$APP' with identity '$SIGN_APP'. Check: security find-identity -v -p codesigning"
    codesign --verify --deep --strict --verbose=2 "$APP" || die "codesign --verify failed for '$APP'"

    # Notarize and staple the app itself so it still launches offline when copied out of the DMG.
    APP_ZIP="$STAGE/Aorta-$AORTA_VERSION-macos-arm64-app.zip"
    rm -f "$APP_ZIP"
    ditto -c -k --keepParent "$APP" "$APP_ZIP" || die "could not create the notarization archive for Aorta.app"
    step "Notarizing Aorta.app (notarytool profile: $NOTARY_PROFILE)"
    xcrun notarytool submit "$APP_ZIP" --keychain-profile "$NOTARY_PROFILE" --wait || die "notarytool submission for Aorta.app failed. Check the keychain profile '$NOTARY_PROFILE' (xcrun notarytool store-credentials) and the network connection."
    xcrun stapler staple "$APP" || die "stapler could not staple Aorta.app"
    xcrun stapler validate "$APP" || die "stapler validate failed for Aorta.app"
    codesign --verify --deep --strict --verbose=2 "$APP" || die "codesign --verify failed for Aorta.app after stapling"
else
    # Ad-hoc only so macOS can verify the bundle's own seal. Not notarized, not for public download.
    codesign --force --sign - --identifier "$BUNDLE_ID" "$APP" || die "ad-hoc codesign failed for '$APP'"
    codesign --verify --deep --strict --verbose=2 "$APP" || die "ad-hoc signature verification failed for '$APP'"
fi
note "App signature verified ($([ "$AORTA_RELEASE_KIND" = "public" ] && printf 'Developer ID + notarized + stapled' || printf 'ad-hoc, not notarized'))"

# ---------------------------------------------------------------------------
# The local installer needs only the verified app bundle.
if [ "${AORTA_LOCAL_APP_ONLY:-}" = 1 ] && [ "$AORTA_RELEASE_KIND" = internal ]; then
    exit 0
fi

# 5. Build, sign, and verify the DMG
# ---------------------------------------------------------------------------
DMG_LAYOUT_APPLIED=0
DMG_LAYOUT_METHOD="plain-fallback"
DMG_LAYOUT_PYTHON=""

# .VolumeIcon.icns alone is not enough: Finder only draws a custom volume icon when the volume root
# carries the kHasCustomIcon flag, which SetFile (Xcode Command Line Tools) sets with `-a C`.
set_dmg_volume_icon() {
    local mount="$1"
    if ! command -v SetFile >/dev/null 2>&1; then
        note "warning: SetFile not found (Xcode Command Line Tools); the custom DMG volume icon will not appear"
        return 0
    fi
    SetFile -c icnC "$mount/.VolumeIcon.icns" >/dev/null 2>&1 || true
    if SetFile -a C "$mount" >/dev/null 2>&1; then
        note "Volume icon:   .VolumeIcon.icns (Aorta app icon)"
    else
        note "warning: SetFile -a C failed on '$mount'; the DMG will show the generic volume icon"
    fi
}

# Locate or bootstrap a Python interpreter with ds_store and mac_alias into a temporary venv under
# $STAGE (never modifies system Python or repository files). Uses hash-pinned wheels from
# mac/dmg-requirements.txt.
ensure_dmg_layout_python() {
    if [ -n "$DMG_LAYOUT_PYTHON" ] && [ -x "$DMG_LAYOUT_PYTHON" ]; then
        return 0
    fi

    local cand="" base_py=""
    for cand in "${AORTA_DMG_PYTHON:-}" "$(command -v python3 2>/dev/null || true)" /usr/bin/python3; do
        [ -n "$cand" ] && [ -x "$cand" ] || continue
        if "$cand" -c "import ds_store, mac_alias" >/dev/null 2>&1; then
            DMG_LAYOUT_PYTHON="$cand"
            return 0
        fi
        if [ -z "$base_py" ]; then
            base_py="$cand"
        fi
    done

    [ -n "$base_py" ] || {
        note "warning: python3 not found; cannot run headless DMG layout"
        return 1
    }

    local venv="$STAGE/dmg-venv" log="$STAGE/dmg-venv.log"
    rm -rf "$venv"
    if command -v uv >/dev/null 2>&1; then
        if uv venv --quiet --python "$base_py" "$venv" >"$log" 2>&1 && \
           uv pip install --quiet --python "$venv/bin/python" --require-hashes --only-binary=:all: --no-deps -r "$DMG_LAYOUT_REQS" >>"$log" 2>&1; then
            DMG_LAYOUT_PYTHON="$venv/bin/python"
            return 0
        fi
        note "warning: uv bootstrap for headless DMG layout failed; trying python3 -m venv + pip"
    fi

    rm -rf "$venv"
    if "$base_py" -m venv "$venv" >"$log" 2>&1 && \
       "$venv/bin/python" -m pip install --quiet --disable-pip-version-check --require-hashes --only-binary=:all: --no-deps -r "$DMG_LAYOUT_REQS" >>"$log" 2>&1; then
        DMG_LAYOUT_PYTHON="$venv/bin/python"
        return 0
    fi

    note "warning: could not install pinned ds-store/mac-alias for headless DMG layout:"
    sed 's/^/    /' "$log" >&2 || true
    return 1
}

# Write the branded drag-to-Applications .DS_Store headlessly without launching Finder.
apply_headless_dmg_layout() {
    local mount="$1" bg_rel="$2"
    ensure_dmg_layout_python || return 1
    "$DMG_LAYOUT_PYTHON" "$DMG_LAYOUT_SCRIPT" write \
        --mount "$mount" \
        --volume-name "$DMG_VOLUME_NAME" \
        --background "$bg_rel" \
        --window-x "$DMG_WINDOW_X" \
        --window-y "$DMG_WINDOW_Y" \
        --window-w "$DMG_WINDOW_W" \
        --window-h "$DMG_WINDOW_H" \
        --icon-size "$DMG_ICON_SIZE" \
        --text-size "$DMG_TEXT_SIZE" \
        --bg-color "$DMG_BG_COLOR" \
        --app-name "Aorta.app" \
        --app-pos "${DMG_APP_POS_X},${DMG_APP_POS_Y}" \
        --link-name "Applications" \
        --link-pos "${DMG_LINK_POS_X},${DMG_LINK_POS_Y}" || return 1
    if command -v SetFile >/dev/null 2>&1; then
        SetFile -a V "$mount/.background" >/dev/null 2>&1 || true
        SetFile -a V "$mount/.VolumeIcon.icns" >/dev/null 2>&1 || true
    fi
    return 0
}

# Finder can only be scripted from a logged-in Aqua GUI session, and only when the calling terminal
# (or the app that launched it) holds Automation access to Finder. Headless/SSH/CI shells skip the
# layout step with a warning instead of failing the build.
finder_layout_supported() {
    [ -z "${AORTA_DMG_SKIP_FINDER_LAYOUT:-}" ] || return 1
    if command -v launchctl >/dev/null 2>&1; then
        [ "$(launchctl managername 2>/dev/null || true)" = "Aqua" ] || return 1
    fi
    return 0
}

# Lay out the mounted read-write volume in Finder so the window state is written into .DS_Store.
# "$mount" is the mount point; "$bg_ref" is the HFS-style background path relative to the volume.
apply_dmg_layout() {
    local mount="$1" bg_ref="$2"
    local script="$STAGE/dmg-layout.applescript" log="$STAGE/dmg-layout.log"
    cat > "$script" <<APPLESCRIPT
-- Generated by mac/build-dmg.sh: lays out the mounted DMG volume in Finder.
-- argv: 1 = volume name, 2 = mount path, 3 = background picture (HFS path on the volume).
on run argv
    set diskName to item 1 of argv
    set mountDir to item 2 of argv
    set bgFile to item 3 of argv
    set windowX to $DMG_WINDOW_X
    set windowY to $DMG_WINDOW_Y
    set windowW to $DMG_WINDOW_W
    set windowH to $DMG_WINDOW_H
    tell application "Finder"
        tell disk (diskName as string)
            open
            tell container window
                set current view to icon view
                set toolbar visible to false
                set statusbar visible to false
                -- Finder's dictionary exposes no path-bar or sidebar switch; patch_dmg_window_flags
                -- clears those (and re-asserts these) in .DS_Store once Finder has flushed it.
                set the bounds to {windowX, windowY, windowX + windowW, windowY + windowH}
                -- Park hidden items (.background, .VolumeIcon.icns, .DS_Store) off-screen so the
                -- window still looks clean when Finder is set to show hidden files.
                set position of every item to {windowW + 80, 100}
            end tell
            set viewOptions to the icon view options of container window
            tell viewOptions
                set arrangement to not arranged
                set icon size to $DMG_ICON_SIZE
                set text size to $DMG_TEXT_SIZE
            end tell
            set background picture of viewOptions to file bgFile
            set position of item "Aorta.app" to {$DMG_APP_POS_X, $DMG_APP_POS_Y}
            set position of item "Applications" to {$DMG_LINK_POS_X, $DMG_LINK_POS_Y}
            update without registering applications
            delay 1
            close
            open
            -- Reopening flushes the icon positions; nudging the bounds twice makes Finder persist the
            -- final window frame (same close/open + bounds trick as create-dmg).
            delay 1
            tell container window
                set statusbar visible to false
                set the bounds to {windowX, windowY, windowX + windowW - 10, windowY + windowH - 10}
            end tell
        end tell
        delay 1
        tell disk (diskName as string)
            tell container window
                set statusbar visible to false
                set the bounds to {windowX, windowY, windowX + windowW, windowY + windowH}
            end tell
        end tell
        -- Give Finder up to 15 seconds to flush the layout to .DS_Store before we unmount.
        set tries to 0
        repeat until tries >= 30
            try
                do shell script "/bin/test -s " & quoted form of (mountDir & "/.DS_Store")
                exit repeat
            on error
                delay 0.5
                set tries to tries + 1
            end try
        end repeat
        tell disk (diskName as string)
            try
                close
            end try
        end tell
        -- Let Finder finish its final .DS_Store flush after the window closes.
        delay 1
    end tell
end run
APPLESCRIPT

    local attempt=1 ok=0
    while [ "$attempt" -le 3 ]; do
        if osascript "$script" "$DMG_VOLUME_NAME" "$mount" "$bg_ref" >"$log" 2>&1; then
            ok=1
            break
        fi
        # -1728 "Can't get disk" is a known transient right after mounting; wait and retry.
        if [ "$attempt" -lt 3 ] && grep -q -- '-1728' "$log" 2>/dev/null; then
            note "note: Finder has not registered the DMG volume yet (-1728); retrying the layout in 2s"
            sleep 2
            attempt=$((attempt + 1))
            continue
        fi
        break
    done
    if [ "$ok" != "1" ]; then
        note "warning: Finder layout AppleScript failed:"
        sed 's/^/    /' "$log" >&2 || true
        return 1
    fi
    if [ ! -s "$mount/.DS_Store" ]; then
        note "warning: Finder did not write .DS_Store for the DMG window layout"
        return 1
    fi
    return 0
}

# Finder's AppleScript dictionary can hide the toolbar and status bar but has no path-bar or
# sidebar visibility property. Once Finder has flushed .DS_Store, clear those window-state flags in
# the binary plist with a small JXA script. Best effort: if JXA is unavailable the branded layout
# still stands and only Finder's own defaults for the path bar / sidebar remain.
patch_dmg_window_flags() {
    local ds="$1/.DS_Store" js="$STAGE/dmg-window-flags.js" result=""
    cat > "$js" <<'JXA'
// Generated by mac/build-dmg.sh. argv[0] is the mounted volume's .DS_Store.
ObjC.import('Foundation')

function run(argv) {
  const data = $.NSData.dataWithContentsOfFile(argv[0])
  if (!data || data.isNil()) return 'no .DS_Store'
  const format = Ref()
  const error = Ref()
  // 2 = NSPropertyListMutableContainersAndLeaves, so nested records can be edited in place.
  const plist = $.NSPropertyListSerialization.propertyListWithDataOptionsFormatError(data, 2, format, error)
  if (!plist || plist.isNil()) return 'not a property list'
  const root = plist.objectForKey('.')
  if (!root || root.isNil()) return 'no root record'
  const bwsp = root.objectForKey('bwsp')
  if (!bwsp || bwsp.isNil()) return 'no window-state record'
  const off = $.NSNumber.numberWithBool(false)
  const keys = ['ShowPathbar', 'ShowSidebar', 'ShowToolbar', 'ShowStatusBar', 'ShowTabView', 'ContainerShowSidebar', 'PreviewPaneVisibility']
  for (let i = 0; i < keys.length; i++) bwsp.setObjectForKey(off, keys[i])
  // 200 = NSPropertyListBinaryFormat_v1_0 (the format .DS_Store uses).
  const out = $.NSPropertyListSerialization.dataWithPropertyListFormatOptionsError(plist, 200, 0, error)
  if (!out || out.isNil()) return 'serialize failed'
  return out.writeToFileAtomically(argv[0], true) ? 'ok' : 'write failed'
}
JXA
    result="$(osascript -l JavaScript "$js" "$ds" 2>/dev/null || true)"
    if [ "$result" = "ok" ]; then
        note "Window chrome: path bar, sidebar and tab bar forced hidden in .DS_Store"
    else
        note "warning: could not force the path-bar/sidebar flags in .DS_Store (${result:-osascript failed}); Finder's own defaults remain"
    fi
}

make_dmg() {
    local src_app="$1" out="$2"
    local root="$STAGE/dmg-root" rw="$STAGE/dmg-rw.dmg"
    local bg_name="background.png" bg_ref="" sized_mb tries=0

    rm -rf "$root" "$rw" "$BUILD_MOUNT_DIR"
    mkdir -p "$root/.background" "$BUILD_MOUNT_DIR"
    DMG_LAYOUT_APPLIED=0
    DMG_LAYOUT_METHOD="plain-fallback"

    # Volume contents for the read-write pass: the signed app, the Applications drop link and the
    # hidden .background artwork (dot-folder, so it never shows as a regular icon in the window).
    ditto "$src_app" "$root/Aorta.app" || die "ditto failed to copy '$src_app' into the DMG staging folder"
    ln -s /Applications "$root/Applications" || die "could not create the /Applications symlink in the DMG staging folder"
    cp "$DMG_BG_1X" "$root/.background/background.png" || die "could not copy the 1x DMG background into the staging folder"
    if command -v tiffutil >/dev/null 2>&1; then
        cp "$DMG_BG_2X" "$root/.background/background@2x.png" || die "could not copy the 2x DMG background into the staging folder"
        if tiffutil -cathidpicheck "$root/.background/background.png" "$root/.background/background@2x.png" \
            -out "$root/.background/background.tiff" >/dev/null 2>&1 && [ -s "$root/.background/background.tiff" ]; then
            bg_name="background.tiff"   # 72 dpi + 144 dpi representations: Finder picks the sharp one on Retina
        else
            note "warning: tiffutil could not combine the 1x/2x backgrounds; using the 1x PNG (no Retina background)"
        fi
    else
        note "warning: tiffutil not found; using the 1x PNG background (no Retina background)"
    fi
    # Keep only the representation Finder will reference so the hidden artwork stays small.
    if [ "$bg_name" = "background.tiff" ]; then
        rm -f "$root/.background/background.png" "$root/.background/background@2x.png"
    else
        rm -f "$root/.background/background.tiff" "$root/.background/background@2x.png"
    fi
    bg_ref=".background:$bg_name"

    # Pass 1: read-write UDRW image, so Finder can write .DS_Store and the volume icon flag.
    hdiutil create -volname "$DMG_VOLUME_NAME" -srcfolder "$root" \
        -ov -format UDRW -fs APFS "$rw" >/dev/null || die "hdiutil create (UDRW) failed for '$rw'"
    # Headroom for .DS_Store, Finder metadata and the custom-icon flag.
    sized_mb=$(( $(du -sm "$root" | awk '{ print $1 }') + 32 ))
    hdiutil resize -size "${sized_mb}m" "$rw" >/dev/null || die "hdiutil resize failed for '$rw'"

    hdiutil attach "$rw" -readwrite -noverify -noautoopen -nobrowse -mountpoint "$BUILD_MOUNT_DIR" >/dev/null \
        || die "could not mount the read-write DMG '$rw' at '$BUILD_MOUNT_DIR'"
    MOUNTED_DIR="$BUILD_MOUNT_DIR"
    [ -d "$MOUNTED_DIR/Aorta.app" ] || die "read-write DMG is missing Aorta.app after mounting"
    [ -L "$MOUNTED_DIR/Applications" ] || die "read-write DMG is missing the Applications symlink after mounting"
    [ -f "$MOUNTED_DIR/.background/$bg_name" ] || die "read-write DMG is missing .background/$bg_name after mounting"

    cp "$src_app/Contents/Resources/AppIcon.icns" "$MOUNTED_DIR/.VolumeIcon.icns" \
        || die "could not copy AppIcon.icns to .VolumeIcon.icns on the read-write DMG"
    set_dmg_volume_icon "$MOUNTED_DIR"

    # Pass 2: Window layout (icon view, hidden chrome, 128 pt icons, 13 pt labels, custom
    # background, Aorta.app at 180,210 and Applications at 480,210, window 660x400).
    # Prefer the headless .DS_Store writer (reliable on CI/SSH with zero GUI or Automation access),
    # and fall back to Finder AppleScript only if the headless writer fails in an Aqua session.
    if [ -n "${AORTA_DMG_PLAIN_LAYOUT:-}" ]; then
        note "warning: AORTA_DMG_PLAIN_LAYOUT is set; the DMG will have the plain default layout"
    elif apply_headless_dmg_layout "$MOUNTED_DIR" ".background/$bg_name"; then
        DMG_LAYOUT_APPLIED=1
        DMG_LAYOUT_METHOD="headless-branded"
        note "Window layout: headless .DS_Store (ds_store + mac_alias), hidden chrome, dark $DMG_BG_COLOR backdrop"
    elif finder_layout_supported; then
        if apply_dmg_layout "$MOUNTED_DIR" "$bg_ref"; then
            DMG_LAYOUT_APPLIED=1
            DMG_LAYOUT_METHOD="finder-branded"
            patch_dmg_window_flags "$MOUNTED_DIR"
        else
            note "warning: both headless and Finder window layouts failed; the DMG will have the plain default layout"
        fi
    else
        note "warning: headless DMG layout failed and Finder fallback is skipped (no Aqua GUI session, or AORTA_DMG_SKIP_FINDER_LAYOUT is set); the DMG will have the plain default layout"
    fi

    # Remove .Trashes if macOS created one while mounted.
    rm -rf "$MOUNTED_DIR/.Trashes" 2>/dev/null || true

    # Flush writes, then unmount before compressing.
    sync
    while ! hdiutil detach "$MOUNTED_DIR" >/dev/null 2>&1; do
        tries=$((tries + 1))
        if [ "$tries" -ge 5 ]; then
            hdiutil detach -force "$MOUNTED_DIR" >/dev/null 2>&1 || die "could not detach the read-write DMG at '$MOUNTED_DIR'"
            break
        fi
        sleep 1
    done
    MOUNTED_DIR=""
    rm -rf "$BUILD_MOUNT_DIR"

    # Pass 3: UDRW -> UDZO with maximum zlib compression. If the Finder layout could not be applied,
    # the read-write image holds nothing extra, so build UDZO straight from the staging folder
    # instead (same app, symlink and hidden background; no saved window state or volume icon flag).
    rm -f "$out"
    mkdir -p "$(dirname "$out")"
    # UDZO (zlib) stays readable and signable/notarizable on every supported macOS; zlib-level=9
    # asks for maximum compression instead of hdiutil's lower default. ULFO/LZFSE is faster but
    # is not used here because older tools and some release-signing flows expect UDZO.
    if [ "$DMG_LAYOUT_APPLIED" = "1" ]; then
        hdiutil convert "$rw" -format UDZO -imagekey zlib-level=9 -o "$out" >/dev/null \
            || die "hdiutil convert (UDRW -> UDZO) failed for '$out'"
    else
        hdiutil create -volname "$DMG_VOLUME_NAME" -srcfolder "$root" \
            -ov -format UDZO -imagekey zlib-level=9 -fs APFS "$out" >/dev/null \
            || die "hdiutil create (UDZO fallback) failed for '$out'"
    fi
    rm -f "$rw"
    hdiutil verify "$out" >/dev/null || die "hdiutil verify failed for '$out' right after creation"
    if [ "$DMG_LAYOUT_APPLIED" = "1" ]; then
        note "DMG window:    branded drag-to-Applications layout ($DMG_LAYOUT_METHOD), hidden .background/$bg_name, custom volume icon"
    else
        note "warning: '$DMG_NAME' has the plain Finder layout (no custom background, icon positions or volume icon)"
    fi
}

MOUNT_DIR="$STAGE/check-dmg"
BUILD_MOUNT_DIR="$STAGE/dmg-build-mount"
MOUNTED_DIR=""
cleanup() {
    if [ -n "$MOUNTED_DIR" ]; then
        hdiutil detach "$MOUNTED_DIR" >/dev/null 2>&1 || hdiutil detach -force "$MOUNTED_DIR" >/dev/null 2>&1 || true
        MOUNTED_DIR=""
    fi
}
trap 'cleanup; rm -rf "$STORE_DIR"; [ -z "$X86_STORE_DIR" ] || rm -rf "$X86_STORE_DIR"' EXIT

verify_dmg() {
    local dmg="$1"
    local target rel
    step "Verifying $DMG_NAME (hdiutil, layout, signature)"
    hdiutil verify "$dmg" >/dev/null || die "hdiutil verify failed for '$dmg'"
    rm -rf "$MOUNT_DIR"
    mkdir -p "$MOUNT_DIR"
    hdiutil attach "$dmg" -nobrowse -readonly -mountpoint "$MOUNT_DIR" >/dev/null || die "could not mount '$dmg' for verification"
    MOUNTED_DIR="$MOUNT_DIR"
    [ -d "$MOUNT_DIR/Aorta.app" ] || die "DMG does not contain Aorta.app"
    if [ -d "$MOUNT_DIR/Applications" ] && [ ! -L "$MOUNT_DIR/Applications" ]; then
        die "Applications in the DMG must be a symlink to /Applications, not a directory"
    fi
    [ -L "$MOUNT_DIR/Applications" ] || die "DMG is missing the Applications symlink"
    target="$(readlink "$MOUNT_DIR/Applications")"
    [ "$target" = "/Applications" ] || die "DMG Applications symlink points to '$target', expected '/Applications'"
    [ -s "$MOUNT_DIR/.background/background.tiff" ] || [ -s "$MOUNT_DIR/.background/background.png" ] \
        || die "DMG is missing the hidden .background installer artwork"
    if [ "$DMG_LAYOUT_APPLIED" = "1" ]; then
        local bg_rel=""
        [ -s "$MOUNT_DIR/.DS_Store" ] || die "DMG is missing the .DS_Store layout written for the branded window"
        [ -s "$MOUNT_DIR/.VolumeIcon.icns" ] || die "DMG is missing .VolumeIcon.icns"
        if [ -s "$MOUNT_DIR/.background/background.tiff" ]; then
            bg_rel=".background/background.tiff"
        else
            bg_rel=".background/background.png"
        fi
        if [ "$DMG_LAYOUT_METHOD" = "headless-branded" ] && [ -n "$DMG_LAYOUT_PYTHON" ] && [ -x "$DMG_LAYOUT_PYTHON" ]; then
            "$DMG_LAYOUT_PYTHON" "$DMG_LAYOUT_SCRIPT" verify \
                --mount "$MOUNT_DIR" \
                --volume-name "$DMG_VOLUME_NAME" \
                --background "$bg_rel" \
                --window-x "$DMG_WINDOW_X" \
                --window-y "$DMG_WINDOW_Y" \
                --window-w "$DMG_WINDOW_W" \
                --window-h "$DMG_WINDOW_H" \
                --icon-size "$DMG_ICON_SIZE" \
                --text-size "$DMG_TEXT_SIZE" \
                --bg-color "$DMG_BG_COLOR" \
                --app-name "Aorta.app" \
                --app-pos "${DMG_APP_POS_X},${DMG_APP_POS_Y}" \
                --link-name "Applications" \
                --link-pos "${DMG_LINK_POS_X},${DMG_LINK_POS_Y}" \
                || die "DMG .DS_Store layout verification failed"
        fi
        if command -v GetFileInfo >/dev/null 2>&1; then
            GetFileInfo -a "$MOUNT_DIR" 2>/dev/null | grep -q 'C' \
                || note "warning: mounted DMG root is missing custom-icon attribute C"
        fi
    fi
    codesign --verify --deep --strict --verbose=2 "$MOUNT_DIR/Aorta.app" || die "the code signature of Aorta.app inside the DMG does not verify"
    cmp -s "$APP/Contents/MacOS/aorta" "$MOUNT_DIR/Aorta.app/Contents/MacOS/aorta" || die "executable inside the DMG differs from the staged build"
    for rel in Info.plist Resources/AppIcon.icns Resources/codicon.ttf Resources/seti.ttf; do
        cmp -s "$APP/Contents/$rel" "$MOUNT_DIR/Aorta.app/Contents/$rel" || die "Aorta.app inside the DMG is missing or differs in Contents/$rel"
    done
    if [ "$AORTA_RELEASE_KIND" = "public" ]; then
        xcrun stapler validate "$MOUNT_DIR/Aorta.app" || die "the stapled notarization ticket is missing from the app inside the DMG"
    fi
    hdiutil detach "$MOUNT_DIR" >/dev/null || die "could not detach '$MOUNT_DIR' after verification"
    MOUNTED_DIR=""
    note "DMG verified: hdiutil OK; Applications -> /Applications; app signature and payload match the staged build"
}

step "Creating $DMG_NAME (drag-to-Applications layout)"
make_dmg "$APP" "$DMG"

if [ "$AORTA_RELEASE_KIND" = "public" ]; then
    step "Signing and notarizing $DMG_NAME"
    codesign --force --timestamp --sign "$SIGN_APP" "$DMG" || die "codesign failed for '$DMG'"
    codesign --verify --verbose=2 "$DMG" || die "codesign --verify failed for '$DMG'"
    xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait || die "notarytool submission for '$DMG' failed"
    xcrun stapler staple "$DMG" || die "stapler could not staple '$DMG'"
    xcrun stapler validate "$DMG" || die "stapler validate failed for '$DMG'"
    spctl -a -t open --context context:primary-signature -vv "$DMG" || die "spctl rejected '$DMG'; Gatekeeper will not accept this DMG"
else
    note "Ad-hoc internal build: Aorta.app is ad-hoc signed; the DMG is NOT notarized and must not be published"
fi
verify_dmg "$DMG"

# ---------------------------------------------------------------------------
# 6. Checksums and build record (written next to the artifact, outside the app)
# ---------------------------------------------------------------------------
step "Writing SHA256SUMS.txt and build-info.txt"
if ! ( cd "$ARTIFACT_DIR" && shasum -a 256 "$DMG_NAME" > SHA256SUMS.txt && shasum -a 256 -c SHA256SUMS.txt ); then
    die "failed to write or verify SHA256SUMS.txt in '$ARTIFACT_DIR'"
fi
DMG_SHA256="$(awk 'NR == 1 { print $1 }' "$ARTIFACT_DIR/SHA256SUMS.txt")"
[ -n "$DMG_SHA256" ] || die "could not read the DMG checksum from '$ARTIFACT_DIR/SHA256SUMS.txt'"

safe_value() {
    local out
    out="$("$@" 2>/dev/null | tr '\n' ' ' || true)"
    printf '%s' "$out" | sed -E 's/[[:space:]]+$//'
}

if git -C "$REPO_ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    SOURCE_COMMIT="$(git -C "$REPO_ROOT" rev-parse HEAD 2>/dev/null || echo unknown)"
    SOURCE_CHANGES="$(git -C "$REPO_ROOT" status --porcelain 2>/dev/null | wc -l | tr -d '[:space:]')"
else
    SOURCE_COMMIT="unknown"
    SOURCE_CHANGES="unknown"
fi
XCODE_VERSION="$(safe_value xcodebuild -version)"
if [ -z "$XCODE_VERSION" ]; then
    XCODE_VERSION="unavailable (Command Line Tools at $(safe_value xcode-select -p))"
fi
BLOOD_SHA256="$(shasum -a 256 "$BLOOD_PATH" | awk '{ print $1 }')" || die "could not hash Blood at '$BLOOD_PATH'"
SDK_VERSION="$(safe_value xcrun --sdk macosx --show-sdk-version)"
SDK_PATH="$(safe_value xcrun --sdk macosx --show-sdk-path)"
if [ "$AORTA_RELEASE_KIND" = "public" ]; then
    SIGNING_RECORD="developer-id+notarized"
    NOTARIZED_RECORD="true"
else
    SIGNING_RECORD="ad-hoc"
    NOTARIZED_RECORD="false"
fi
if [ -n "$SIGN_INSTALLER" ]; then
    SIGNING_RECORD="$SIGNING_RECORD (AORTA_SIGN_INSTALLER ignored: no PKG built)"
fi
DMG_LAYOUT_RECORD="$DMG_LAYOUT_METHOD"

{
    printf 'product=Aorta\n'
    printf 'version=%s\n' "$AORTA_VERSION"
    printf 'build_number=%s\n' "$AORTA_BUILD_NUMBER"
    printf 'bundle_id=%s\n' "$BUNDLE_ID"
    printf 'entry=%s\n' "$AORTA_ENTRY"
    if [ "$UNIVERSAL" = "1" ]; then
        printf 'architecture=universal\n'
        printf 'slices=arm64,x86_64\n'
        printf 'x86_build_flags=%s\n' "$X86_BUILD_FLAGS"
    else
        printf 'architecture=arm64\n'
    fi
    printf 'minimum_macos=%s\n' "$MACOSX_DEPLOYMENT_TARGET"
    printf 'release_kind=%s\n' "$AORTA_RELEASE_KIND"
    printf 'signing=%s\n' "$SIGNING_RECORD"
    printf 'notarized=%s\n' "$NOTARIZED_RECORD"
    printf 'artifact=%s\n' "$DMG_NAME"
    printf 'artifact_sha256=%s\n' "$DMG_SHA256"
    printf 'icon_source=%s\n' "$ICON_SOURCE_USED"
    printf 'dmg_layout=%s\n' "$DMG_LAYOUT_RECORD"
    printf 'fonts=codicon.ttf,seti.ttf\n'
    printf 'blood_version=%s\n' "$ACTUAL_BLOOD_VERSION"
    printf 'blood_path=%s\n' "$BLOOD_PATH"
    printf 'blood_sha256=%s\n' "$BLOOD_SHA256"
    printf 'build_flags=%s\n' "$BLOOD_BUILD_FLAGS"
    printf 'macos=%s\n' "$MACOS_VERSION"
    printf 'macos_build=%s\n' "$(sw_vers -buildVersion)"
    printf 'hardware=%s\n' "$(sysctl -n hw.model)"
    printf 'xcode=%s\n' "$XCODE_VERSION"
    printf 'sdk=%s\n' "$SDK_VERSION"
    printf 'sdk_path=%s\n' "$SDK_PATH"
    printf 'clang=%s\n' "$(clang --version | head -n 1)"
    printf 'source_commit=%s\n' "$SOURCE_COMMIT"
    printf 'source_changes=%s\n' "$SOURCE_CHANGES"
    printf 'built_at_utc=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
} > "$ARTIFACT_DIR/build-info.txt" || die "could not write '$ARTIFACT_DIR/build-info.txt'"
cat "$ARTIFACT_DIR/build-info.txt"

# ---------------------------------------------------------------------------
# 7. Summary
# ---------------------------------------------------------------------------
step "Done ($AORTA_RELEASE_KIND)"
printf 'Artifact:    %s\n' "$DMG"
printf 'SHA-256:     %s\n' "$DMG_SHA256"
printf 'Checksums:   %s\n' "$ARTIFACT_DIR/SHA256SUMS.txt"
printf 'Build info:  %s\n' "$ARTIFACT_DIR/build-info.txt"
if [ "$AORTA_RELEASE_KIND" = "public" ]; then
    printf 'Signed and notarized release DMG. Verify with: shasum -a 256 -c SHA256SUMS.txt\n'
else
    printf 'INTERNAL BUILD: ad-hoc signed, NOT notarized, NOT for public release or upload.\n'
    printf 'Use a signed public build (AORTA_SIGN_APP + AORTA_NOTARY_PROFILE) before publishing.\n'
fi
