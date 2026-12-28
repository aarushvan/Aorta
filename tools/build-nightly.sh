#!/bin/bash
# build-nightly.sh - Package a side-by-side Aorta Nightly.app (and optional DMG)
# from an already-built stable Aorta.app or DMG WITHOUT modifying the original.
#
# Matches the macOS nightly markers in wip/v0.1.1-native-integration (app/mac_integration.m):
#   - Distinct bundle name:       Aorta Nightly.app
#   - Distinct CFBundleIdentifier: com.aorta.editor.nightly
#   - Distinct display/bundle name: Aorta Nightly
#   - AortaInstallMethod:         nightly
#   - Ad-hoc codesign + strict deep verification
#
# When built from a binary with app/mac_integration.m enabled, launching with bundle ID
# com.aorta.editor.nightly redirects AORTA_DATA_DIR to ~/Library/Application Support/Aorta Nightly
# automatically when AORTA_DATA_DIR is unset.
#
# Usage:
#   tools/build-nightly.sh [--source <Aorta.app|file.dmg>] [--output-dir <dir>]
#                          [--app-name <Name.app>] [--bundle-id <id>]
#                          [--display-name <name>] [--version <ver>]
#                          [--build-number <num>] [--no-dmg] [--force]

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

SOURCE=""
OUTPUT_DIR="$REPO_ROOT/dist/nightly/macos-arm64"
APP_NAME="Aorta Nightly.app"
BUNDLE_ID="com.aorta.editor.nightly"
DISPLAY_NAME=""
VERSION_OVERRIDE=""
BUILD_NUMBER_OVERRIDE=""
CREATE_DMG=1
FORCE=0

STABLE_BUNDLE_ID="com.aorta.editor"
STABLE_APP_NAME="Aorta.app"

die() {
    printf 'error: %s\n' "$*" >&2
    exit 1
}

note() {
    printf '==> %s\n' "$*"
}

usage() {
    cat <<'EOF'
Usage: build-nightly.sh [options]

Package a side-by-side Aorta Nightly macOS bundle from an already-built stable
Aorta.app or .dmg without modifying the original input.

Options:
  --source <path>        Stable Aorta.app bundle or .dmg containing Aorta.app.
                         Defaults to the newest local dist/verified-011 or
                         dist/macos-arm64/unsigned DMG, or /Applications/Aorta.app.
  --output-dir <dir>     Output directory (default: dist/nightly/macos-arm64).
  --app-name <name.app>  Nightly bundle name (default: Aorta Nightly.app).
  --bundle-id <id>       Nightly CFBundleIdentifier (default: com.aorta.editor.nightly).
  --display-name <name>  CFBundleDisplayName/CFBundleName (default: app name without .app).
  --version <ver>        Override CFBundleShortVersionString (default: keep source).
  --build-number <num>   Override CFBundleVersion (default: keep source).
  --no-dmg               Produce only the .app bundle (skip compressed DMG creation).
  --force                Replace an existing nightly .app/DMG in --output-dir.
  -h, --help             Show this help and exit.
EOF
}

while [ "$#" -gt 0 ]; do
    case "$1" in
        --source)
            [ "$#" -ge 2 ] || die "--source requires a path"
            SOURCE="$2"
            shift 2
            ;;
        --output-dir)
            [ "$#" -ge 2 ] || die "--output-dir requires a directory"
            OUTPUT_DIR="$2"
            shift 2
            ;;
        --app-name)
            [ "$#" -ge 2 ] || die "--app-name requires a bundle name"
            APP_NAME="$2"
            shift 2
            ;;
        --bundle-id)
            [ "$#" -ge 2 ] || die "--bundle-id requires an identifier"
            BUNDLE_ID="$2"
            shift 2
            ;;
        --display-name)
            [ "$#" -ge 2 ] || die "--display-name requires a value"
            DISPLAY_NAME="$2"
            shift 2
            ;;
        --version)
            [ "$#" -ge 2 ] || die "--version requires a value"
            VERSION_OVERRIDE="$2"
            shift 2
            ;;
        --build-number)
            [ "$#" -ge 2 ] || die "--build-number requires a value"
            BUILD_NUMBER_OVERRIDE="$2"
            shift 2
            ;;
        --no-dmg)
            CREATE_DMG=0
            shift
            ;;
        --force)
            FORCE=1
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            die "unknown option: $1 (try --help)"
            ;;
    esac
done

for tool in ditto plutil codesign mktemp shasum; do
    command -v "$tool" >/dev/null 2>&1 || die "required macOS tool not found: $tool"
done

case "$APP_NAME" in
    *.app) ;;
    *) die "--app-name must end in .app (got: $APP_NAME)" ;;
esac
case "$APP_NAME" in
    */*|*\\*|""|".app"|".."|"./"*) die "--app-name must be a single bundle filename (got: $APP_NAME)" ;;
esac
[ "$APP_NAME" != "$STABLE_APP_NAME" ] || die "--app-name must be distinct from stable '$STABLE_APP_NAME'"

if [ -z "$DISPLAY_NAME" ]; then
    DISPLAY_NAME="${APP_NAME%.app}"
fi
[ -n "$DISPLAY_NAME" ] || die "--display-name cannot be empty"
[ "$DISPLAY_NAME" != "Aorta" ] || die "--display-name must be distinct from stable 'Aorta'"

case "$BUNDLE_ID" in
    ""|*[^A-Za-z0-9.-]*|.*|*.|*..*) die "invalid --bundle-id '$BUNDLE_ID'" ;;
esac
[ "$BUNDLE_ID" != "$STABLE_BUNDLE_ID" ] || die "--bundle-id must be distinct from stable '$STABLE_BUNDLE_ID'"

if [ -z "$SOURCE" ]; then
    for candidate in \
        "$REPO_ROOT"/dist/verified-011/Aorta-*-macos-arm64*.dmg \
        "$REPO_ROOT"/dist/macos-arm64/unsigned/Aorta-*-macos-arm64-unsigned.dmg \
        "/Applications/Aorta.app"
    do
        if [ -e "$candidate" ]; then
            SOURCE="$candidate"
            break
        fi
    done
fi
[ -n "$SOURCE" ] || die "no stable .app or .dmg found; pass --source <path>"
[ -e "$SOURCE" ] || die "source path does not exist: $SOURCE"

SOURCE_DIR="$(cd "$(dirname "$SOURCE")" && pwd -P)"
SOURCE_ABS="$SOURCE_DIR/$(basename "$SOURCE")"

mkdir -p "$OUTPUT_DIR"
OUTPUT_DIR_ABS="$(cd "$OUTPUT_DIR" && pwd -P)"
OUT_APP="$OUTPUT_DIR_ABS/$APP_NAME"

# Never touch or write inside the source path.
case "$OUTPUT_DIR_ABS/" in
    "$SOURCE_ABS/"*) die "--output-dir must not be inside --source ($SOURCE_ABS)" ;;
esac
[ "$OUT_APP" != "$SOURCE_ABS" ] || die "output app path matches --source; refusing to modify original"

case "$OUTPUT_DIR_ABS" in
    /|/Applications|/System|/Library|/usr|/bin|/sbin)
        if [ "$OUTPUT_DIR_ABS" = "/Applications" ]; then
            :
        else
            die "refusing unsafe --output-dir: $OUTPUT_DIR_ABS"
        fi
        ;;
esac

if [ -e "$OUT_APP" ] || [ -L "$OUT_APP" ]; then
    [ ! -L "$OUT_APP" ] && [ -f "$OUT_APP/Contents/Info.plist" ] || die "refusing to replace unrelated output"
    if [ "$FORCE" -ne 1 ]; then
        die "target already exists: $OUT_APP (pass --force to replace)"
    fi
    # Only replace a bundle whose CFBundleIdentifier is not the stable app.
    if [ -f "$OUT_APP/Contents/Info.plist" ]; then
        existing_id="$(plutil -extract CFBundleIdentifier raw "$OUT_APP/Contents/Info.plist" 2>/dev/null || true)"
        if [ "$existing_id" != "$BUNDLE_ID" ]; then
            die "refusing to replace unrelated bundle ($existing_id) at $OUT_APP"
        fi
    fi
fi

WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/aorta-nightly.XXXXXX")"
MOUNT_DIR=""

cleanup() {
    if [ -n "$MOUNT_DIR" ] && [ -d "$MOUNT_DIR" ]; then
        hdiutil detach "$MOUNT_DIR" >/dev/null 2>&1 || hdiutil detach -force "$MOUNT_DIR" >/dev/null 2>&1 || true
    fi
    if [ -n "$WORK_DIR" ] && [ -d "$WORK_DIR" ]; then
        rm -rf "$WORK_DIR"
    fi
}
trap cleanup EXIT INT TERM

SOURCE_APP=""
if [ -d "$SOURCE_ABS" ] && [ -f "$SOURCE_ABS/Contents/Info.plist" ]; then
    SOURCE_APP="$SOURCE_ABS"
    note "Using stable app bundle (read-only): $SOURCE_ABS"
elif [ -f "$SOURCE_ABS" ]; then
    case "$SOURCE_ABS" in
        *.dmg|*.DMG)
            command -v hdiutil >/dev/null 2>&1 || die "hdiutil is required to read .dmg inputs"
            MOUNT_DIR="$WORK_DIR/mnt"
            mkdir -p "$MOUNT_DIR"
            note "Mounting stable DMG read-only: $SOURCE_ABS"
            hdiutil attach -readonly -nobrowse -mountpoint "$MOUNT_DIR" "$SOURCE_ABS" >/dev/null \
                || die "failed to mount DMG: $SOURCE_ABS"
            if [ -d "$MOUNT_DIR/$STABLE_APP_NAME" ]; then
                SOURCE_APP="$MOUNT_DIR/$STABLE_APP_NAME"
            else
                found_count=0
                found_app=""
                for candidate in "$MOUNT_DIR"/*.app; do
                    [ -d "$candidate" ] || continue
                    found_app="$candidate"
                    found_count=$((found_count + 1))
                done
                [ "$found_count" -eq 1 ] || die "expected exactly one .app inside DMG (found $found_count)"
                SOURCE_APP="$found_app"
            fi
            ;;
        *)
            die "unsupported --source file (expected .app bundle or .dmg): $SOURCE_ABS"
            ;;
    esac
else
    die "--source must be an .app bundle directory or a .dmg file: $SOURCE_ABS"
fi

STAGED_APP="$WORK_DIR/$APP_NAME"
note "Copying bundle into staging area: $APP_NAME"
ditto "$SOURCE_APP" "$STAGED_APP" || die "ditto copy failed"

if [ -n "$MOUNT_DIR" ]; then
    hdiutil detach "$MOUNT_DIR" >/dev/null || die "failed to detach DMG mount: $MOUNT_DIR"
    MOUNT_DIR=""
fi

PLIST="$STAGED_APP/Contents/Info.plist"
[ -f "$PLIST" ] || die "missing Contents/Info.plist in staged bundle"

# Rewrite plist metadata for side-by-side nightly identity.
# Preserve CFBundleExecutable so the binary name and launcher contract stay intact.
plutil -replace CFBundleIdentifier -string "$BUNDLE_ID" "$PLIST"
plutil -replace CFBundleName -string "$DISPLAY_NAME" "$PLIST"
plutil -replace CFBundleDisplayName -string "$DISPLAY_NAME" "$PLIST"
plutil -replace AortaInstallMethod -string "nightly" "$PLIST"
if [ -n "$VERSION_OVERRIDE" ]; then
    plutil -replace CFBundleShortVersionString -string "$VERSION_OVERRIDE" "$PLIST"
fi
if [ -n "$BUILD_NUMBER_OVERRIDE" ]; then
    plutil -replace CFBundleVersion -string "$BUILD_NUMBER_OVERRIDE" "$PLIST"
fi
plutil -lint "$PLIST" >/dev/null || die "modified Info.plist failed plutil -lint"

EXEC_NAME="$(plutil -extract CFBundleExecutable raw "$PLIST")"
[ -n "$EXEC_NAME" ] || die "missing CFBundleExecutable in $PLIST"
EXEC_PATH="$STAGED_APP/Contents/MacOS/$EXEC_NAME"
[ -x "$EXEC_PATH" ] || die "executable not found or not executable: $EXEC_PATH"

APP_VERSION="$(plutil -extract CFBundleShortVersionString raw "$PLIST" 2>/dev/null || printf '0.0.0')"
APP_BUILD="$(plutil -extract CFBundleVersion raw "$PLIST" 2>/dev/null || printf '1')"

# Ensure nested Mach-O binaries (if any) are ad-hoc signed before sealing the outer bundle.
if command -v file >/dev/null 2>&1; then
    while IFS= read -r -d '' candidate; do
        [ "$candidate" = "$EXEC_PATH" ] && continue
        case "$(file -b "$candidate" 2>/dev/null || true)" in
            *Mach-O*)
                codesign --force --sign - "$candidate" || die "ad-hoc codesign failed for nested binary: $candidate"
                ;;
        esac
    done < <(find "$STAGED_APP/Contents" -type f -print0)
fi

note "Ad-hoc signing $APP_NAME with identifier $BUNDLE_ID"
codesign --force --sign - --identifier "$BUNDLE_ID" "$STAGED_APP" \
    || die "ad-hoc codesign failed for $STAGED_APP"

note "Verifying ad-hoc code signature"
codesign --verify --deep --strict --verbose=2 "$STAGED_APP" \
    || die "codesign --verify failed for $STAGED_APP"

SIGN_INFO="$(codesign -dvvv "$STAGED_APP" 2>&1)"
grep -qx -- "Identifier=$BUNDLE_ID" <<EOF || die "signed identifier mismatch; expected Identifier=$BUNDLE_ID"
$SIGN_INFO
EOF
grep -qx -- "Signature=adhoc" <<EOF || die "expected ad-hoc signature (Signature=adhoc)"
$SIGN_INFO
EOF

ACTUAL_ID="$(plutil -extract CFBundleIdentifier raw "$PLIST")"
ACTUAL_DISPLAY="$(plutil -extract CFBundleDisplayName raw "$PLIST")"
ACTUAL_NAME="$(plutil -extract CFBundleName raw "$PLIST")"
ACTUAL_METHOD="$(plutil -extract AortaInstallMethod raw "$PLIST")"
[ "$ACTUAL_ID" = "$BUNDLE_ID" ] || die "CFBundleIdentifier mismatch: $ACTUAL_ID != $BUNDLE_ID"
[ "$ACTUAL_DISPLAY" = "$DISPLAY_NAME" ] || die "CFBundleDisplayName mismatch: $ACTUAL_DISPLAY != $DISPLAY_NAME"
[ "$ACTUAL_NAME" = "$DISPLAY_NAME" ] || die "CFBundleName mismatch: $ACTUAL_NAME != $DISPLAY_NAME"
[ "$ACTUAL_METHOD" = "nightly" ] || die "AortaInstallMethod mismatch: $ACTUAL_METHOD != nightly"

# Commit staged app bundle to OUTPUT_DIR only after all verifications succeed.
if [ -e "$OUT_APP" ] || [ -L "$OUT_APP" ]; then
    [ ! -L "$OUT_APP" ] && [ -f "$OUT_APP/Contents/Info.plist" ] || die "refusing to replace unrelated output"
    rm -rf "$OUT_APP"
fi
mv "$STAGED_APP" "$OUT_APP"

note "Packaged app: $OUT_APP"
note "  CFBundleIdentifier:         $ACTUAL_ID"
note "  CFBundleDisplayName:        $ACTUAL_DISPLAY"
note "  CFBundleShortVersionString: $APP_VERSION ($APP_BUILD)"
note "  AortaInstallMethod:         $ACTUAL_METHOD"

if [ "$CREATE_DMG" -eq 1 ]; then
    command -v hdiutil >/dev/null 2>&1 || die "hdiutil is required to build DMG (or pass --no-dmg)"
    SLUG="$(printf '%s' "$DISPLAY_NAME" | tr ' ' '-')"
    OUT_DMG="$OUTPUT_DIR_ABS/$SLUG-$APP_VERSION-macos-arm64-unsigned.dmg"
    [ "$OUT_DMG" != "$SOURCE_ABS" ] || die "output DMG path matches --source; refusing to overwrite original"
    if [ -e "$OUT_DMG" ] && [ "$FORCE" -ne 1 ]; then
        die "target DMG already exists: $OUT_DMG (pass --force to replace)"
    fi

    DMG_STAGE="$WORK_DIR/dmg-stage"
    mkdir -p "$DMG_STAGE"
    ditto "$OUT_APP" "$DMG_STAGE/$APP_NAME"
    ln -s /Applications "$DMG_STAGE/Applications"

    STAGED_DMG="$WORK_DIR/$(basename "$OUT_DMG")"
    note "Creating unsigned DMG: $(basename "$OUT_DMG")"
    hdiutil create -volname "$DISPLAY_NAME" -srcfolder "$DMG_STAGE" -ov -format UDZO -imagekey zlib-level=9 "$STAGED_DMG" >/dev/null \
        || die "hdiutil create failed"
    hdiutil verify "$STAGED_DMG" >/dev/null || die "hdiutil verify failed for $STAGED_DMG"

    # Verify payload and signature inside the compressed DMG read-only.
    MOUNT_DIR="$WORK_DIR/verify-mnt"
    mkdir -p "$MOUNT_DIR"
    hdiutil attach -readonly -nobrowse -mountpoint "$MOUNT_DIR" "$STAGED_DMG" >/dev/null \
        || die "failed to attach staged DMG for verification"
    [ "$(readlink "$MOUNT_DIR/Applications")" = "/Applications" ] \
        || die "DMG Applications symlink is invalid"
    codesign --verify --deep --strict "$MOUNT_DIR/$APP_NAME" \
        || die "app signature inside DMG failed verification"
    cmp -s "$OUT_APP/Contents/Info.plist" "$MOUNT_DIR/$APP_NAME/Contents/Info.plist" \
        || die "Info.plist inside DMG differs from packaged app"
    cmp -s "$OUT_APP/Contents/MacOS/$EXEC_NAME" "$MOUNT_DIR/$APP_NAME/Contents/MacOS/$EXEC_NAME" \
        || die "executable inside DMG differs from packaged app"
    hdiutil detach "$MOUNT_DIR" >/dev/null || die "failed to detach verification DMG mount"
    MOUNT_DIR=""

    mv -f "$STAGED_DMG" "$OUT_DMG"
    note "Packaged DMG: $OUT_DMG"
fi

# Note: originals were never written to.
exit 0
