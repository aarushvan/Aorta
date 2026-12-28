#!/usr/bin/env bash
# One-line installer for Aorta on macOS 15+ (Apple silicon) and Linux (x86_64/aarch64).
# Usage:
#   curl -fsSL https://aarush.tech/Aorta/install.sh | bash
#   curl -fsSL https://aarush.tech/Aorta/install.sh | bash -s -- --prefer-brew
# Options:
#   --prefer-brew           Install via Homebrew Cask when brew is available; otherwise
#                           fall back to the direct SHA-256-verified DMG install.
# Optional env vars:
#   AORTA_VERSION=v0.1.0   Install a specific release tag
#   AORTA_APP_DIR=...      Override the platform's destination
#   AORTA_NO_CLI=1         Skip symlinking the `aorta` CLI command
set -euo pipefail

REPO="aarushvan/Aorta"
API_BASE="https://api.github.com/repos/$REPO/releases"

die() { printf 'aorta-install: %s\n' "$*" >&2; exit 1; }
info() { printf '==> %s\n' "$*"; }

download() {
  curl -q --proto '=https' --proto-redir '=https' -H 'User-Agent: aorta-installer' "$@"
}

expected_sha256() {
  local name="$1" sums="$2"
  awk -v name="$name" '{
    sub(/\r$/, "");
    hash=$1;
    if (length(hash) == 64 && hash !~ /[^0-9a-fA-F]/ && NF > 1) {
      file=$0;
      sub(/^[[:space:]]*[0-9a-fA-F]+[[:space:]]+\*?/, "", file);
      sub(/^.*\//, "", file);
      if (file == name) { print tolower(hash); exit }
    }
  }' "$sums"
}

usage() {
  cat <<'EOF'
Usage: install.sh [--prefer-brew]

Installs Aorta on macOS 15+ (Apple silicon, arm64) or Linux (x86_64/aarch64).
Downloads the release DMG on macOS, or the AppImage (preferred) or portable
tarball on Linux, and verifies its SHA-256 against SHA256SUMS.txt.

Options:
  --prefer-brew   Try `brew install --cask aarushvan/tap/aorta` when Homebrew
                  is available, then fall back to the direct DMG install.
  -h, --help      Show this help.

Environment:
  AORTA_VERSION=v0.1.0   Install a specific release tag
  AORTA_APP_DIR=...      Override destination. macOS defaults to /Applications
                         or ~/Applications. Linux defaults to
                         ${XDG_DATA_HOME:-$HOME/.local/share}/aorta.
  AORTA_NO_CLI=1         Skip symlinking the `aorta` CLI command
EOF
}

PREFER_BREW=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --prefer-brew)
      PREFER_BREW=1
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      usage >&2
      die "unknown option: $1"
      ;;
  esac
  shift
done

if [[ -n "${AORTA_VERSION:-}" ]]; then
  TAG="${AORTA_VERSION#v}"
  META_URL="$API_BASE/tags/v$TAG"
else
  META_URL="$API_BASE/latest"
fi

install_linux() (
  local arch tag asset_name asset_url sums_url parsed expected actual app_dir version_dir staging
  arch="$(uname -m)"
  case "$arch" in
    x86_64|aarch64) ;;
    *) die "Aorta Linux packages support x86_64 and aarch64 (detected: $arch)." ;;
  esac

  command -v python3 >/dev/null || die "the Linux installer requires python3."
  command -v sha256sum >/dev/null || die "the Linux installer requires sha256sum."
  tmp_dir="$(mktemp -d "${TMPDIR:-/tmp}/aorta-install.XXXXXX")"
  staging=""
  trap 'rm -rf -- "$tmp_dir"; if [[ -n "$staging" ]]; then rm -rf -- "$staging"; fi' EXIT

  info "Fetching release metadata from $REPO..."
  download -fsSL "$META_URL" -o "$tmp_dir/release.json" ||
    die "could not fetch release metadata from $META_URL."
  parsed="$(python3 - "$tmp_dir/release.json" "$arch" <<'PY'
import json
import re
import sys

with open(sys.argv[1], encoding="utf-8") as release:
    data = json.load(release)
arch = sys.argv[2]
tag = data.get("tag_name") or ""
match = re.fullmatch(r"v?([0-9][0-9A-Za-z.+-]*)", tag)
if not match:
    sys.exit("Invalid release tag")
version = match[1]
assets = {asset["name"]: asset["browser_download_url"] for asset in data["assets"]}
print(tag)
for name in (f"Aorta-{version}-{arch}.AppImage", f"Aorta-{version}-linux-{arch}.tar.gz"):
    if assets.get(name):
        print(name)
        print(assets[name])
        break
else:
    print("\n")
print(assets.get("SHA256SUMS.txt", ""))
PY
  )" || die "could not parse release metadata for $REPO."
  {
    IFS= read -r tag
    IFS= read -r asset_name
    IFS= read -r asset_url
    IFS= read -r sums_url || true
  } <<< "$parsed"
  [[ -n "$asset_name" ]] || die "release '$tag' contains no Linux AppImage or portable tarball for $arch."
  [[ -n "$sums_url" ]] || die "release '$tag' does not contain SHA256SUMS.txt; aborting."
  [[ "$asset_url" == https://* ]] || die "refusing non-HTTPS Linux download URL: $asset_url"
  [[ "$sums_url" == https://* ]] || die "refusing non-HTTPS SHA256SUMS.txt URL: $sums_url"

  info "Downloading $asset_name ($tag)..."
  download -fL --progress-bar "$asset_url" -o "$tmp_dir/$asset_name"
  download -fsSL "$sums_url" -o "$tmp_dir/SHA256SUMS.txt"
  expected="$(expected_sha256 "$asset_name" "$tmp_dir/SHA256SUMS.txt")"
  [[ -n "$expected" ]] || die "could not find checksum for $asset_name in SHA256SUMS.txt."
  actual="$(sha256sum < "$tmp_dir/$asset_name" | awk '{print $1}')"
  [[ "$actual" == "$expected" ]] || die "SHA-256 mismatch for $asset_name! Expected $expected, got $actual."
  info "SHA-256 verified: $actual"

  app_dir="${AORTA_APP_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/aorta}"
  mkdir -p -- "$app_dir/releases"
  app_dir="$(cd -- "$app_dir" && pwd)"
  version_dir="$app_dir/releases/$actual"
  staging="$(mktemp -d "$app_dir/.install.XXXXXX")"
  if [[ ! -x "$version_dir/aorta" ]]; then
    mkdir -- "$staging/payload"
    case "$asset_name" in
      *.AppImage)
        install -m 755 -- "$tmp_dir/$asset_name" "$staging/payload/aorta"
        ;;
      *.tar.gz)
        python3 - "$tmp_dir/$asset_name" "$staging/payload" <<'PY'
from pathlib import Path, PurePosixPath
import shutil
import sys
import tarfile

destination = Path(sys.argv[2])
with tarfile.open(sys.argv[1], mode="r:gz") as archive:
    for member in archive:
        name = PurePosixPath(member.name)
        if name.is_absolute() or ".." in name.parts or not (member.isdir() or member.isfile()):
            sys.exit(f"Unsafe portable archive member: {member.name}")
        target = destination / name
        if member.isdir():
            target.mkdir(parents=True, exist_ok=True)
        else:
            target.parent.mkdir(parents=True, exist_ok=True)
            with archive.extractfile(member) as source, target.open("xb") as output:
                shutil.copyfileobj(source, output)
if not (destination / "aorta").is_file():
    sys.exit("Portable archive is missing the top-level aorta executable")
(destination / "aorta").chmod(0o755)
PY
        ;;
    esac
    # A parallel install of the same verified release may already have placed this payload.
    if ! mv -T -- "$staging/payload" "$version_dir"; then
      [[ -x "$version_dir/aorta" ]] || die "could not install $asset_name."
    fi
  fi
  ln -s -- "releases/$actual/aorta" "$staging/aorta"
  mv -fT -- "$staging/aorta" "$app_dir/aorta"

  if [[ "${AORTA_NO_CLI:-0}" != 1 ]]; then
    mkdir -p -- "$HOME/.local/bin"
    ln -sfnT -- "$app_dir/aorta" "$HOME/.local/bin/aorta"
    info "Linked CLI: $HOME/.local/bin/aorta (add ~/.local/bin to PATH if needed)"
  fi
  info "Done! Run: \"$app_dir/aorta\""
)

case "$(uname -s)" in
  Linux) install_linux; exit ;;
  Darwin) ;;
  *) die "this installer is for macOS and Linux (on Windows, use install.ps1)." ;;
esac

if [[ "$(uname -m)" != "arm64" ]]; then
  die "Aorta currently supports Apple silicon (arm64) Macs only (detected: $(uname -m)). On an Apple silicon Mac, run this from a native arm64 terminal (not Rosetta)."
fi

OS_VERSION="$(sw_vers -productVersion 2>/dev/null || true)"
OS_MAJOR="${OS_VERSION%%.*}"
case "$OS_MAJOR" in
  ''|*[!0-9]*)
    die "could not determine the macOS version (sw_vers -productVersion returned '$OS_VERSION')."
    ;;
esac
if [ "$OS_MAJOR" -lt 15 ]; then
  die "Aorta requires macOS 15 (Sequoia) or newer (detected: $OS_VERSION)."
fi

if [[ "$PREFER_BREW" == "1" ]]; then
  BREW_BIN="$(command -v brew 2>/dev/null || true)"
  if [[ -z "$BREW_BIN" && -x /opt/homebrew/bin/brew ]]; then
    BREW_BIN="/opt/homebrew/bin/brew"
  fi
  if [[ -n "$BREW_BIN" ]]; then
    if [[ -n "${AORTA_VERSION:-}" ]]; then
      printf 'aorta-install: warning: --prefer-brew installs the latest cask and cannot pin AORTA_VERSION=%s; continuing with the direct SHA-256-verified DMG install.\n' "$AORTA_VERSION" >&2
    else
      info "Installing Aorta via Homebrew Cask (--prefer-brew)..."
      if NONINTERACTIVE=1 "$BREW_BIN" install --cask aarushvan/tap/aorta; then
        info "Done! Homebrew installed Aorta. Launch it from Applications or run 'aorta'."
        exit 0
      fi
      printf 'aorta-install: warning: Homebrew Cask install failed; falling back to the direct SHA-256-verified DMG install.\n' >&2
    fi
  else
    printf 'aorta-install: warning: --prefer-brew was requested but Homebrew (brew) was not found; continuing with the direct DMG install.\n' >&2
  fi
fi

TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/aorta-install.XXXXXX")"
MOUNT_DIR="$TMP_DIR/mnt"
TMP_APP=""
BACKUP_APP=""
cleanup() {
  if mount | grep -F " on $MOUNT_DIR " >/dev/null; then
    hdiutil detach "$MOUNT_DIR" -quiet 2>/dev/null || hdiutil detach -force "$MOUNT_DIR" -quiet 2>/dev/null || true
  fi
  if [[ -n "$TMP_APP" && -e "$TMP_APP" ]]; then
    rm -rf "$TMP_APP" 2>/dev/null || true
  fi
  rm -rf "$TMP_DIR"
}
trap cleanup EXIT

info "Fetching release metadata from $REPO..."
if ! JSON="$(download -fsSL "$META_URL" 2>"$TMP_DIR/meta.err")"; then
  CURL_ERR="$(tr '\n' ' ' < "$TMP_DIR/meta.err" 2>/dev/null || true)"
  if [[ -n "${AORTA_VERSION:-}" ]]; then
    die "could not fetch release metadata for tag v$TAG from $REPO (check that the tag exists and that you have network access).${CURL_ERR:+ curl: $CURL_ERR}"
  fi
  die "could not find a published latest release for $REPO (or the GitHub API request failed). Specify an explicit tag with AORTA_VERSION=v0.1.0 and re-run.${CURL_ERR:+ curl: $CURL_ERR}"
fi
if [[ -z "$JSON" ]]; then
  if [[ -n "${AORTA_VERSION:-}" ]]; then
    die "release metadata for tag v$TAG from $REPO was empty."
  fi
  die "latest release metadata for $REPO was empty. Specify an explicit tag with AORTA_VERSION=v0.1.0 and re-run."
fi

# /usr/bin/python3 is an xcrun stub until Command Line Tools are installed, so
# never invoke it without CLT. Prefer any usable python3, then fall back to
# stock macOS osascript (JXA) or awk; no Python installation is required.
find_python3() {
  local candidate
  candidate="$(command -v python3 2>/dev/null || true)"
  if [[ -n "$candidate" && -x "$candidate" ]]; then
    if [[ "$candidate" == /usr/bin/python3 ]] && ! /usr/bin/xcode-select -p >/dev/null 2>&1; then
      return 1
    fi
    if "$candidate" -c 'import json' >/dev/null 2>&1; then
      printf '%s\n' "$candidate"
      return 0
    fi
  fi
  return 1
}

parse_release_with_python() {
  "$1" -c '
import json, re, sys

try:
    d = json.loads(sys.stdin.read())
except Exception as exc:
    sys.stderr.write("invalid release JSON: %s\n" % exc)
    sys.exit(1)

tag = d.get("tag_name") or ""
dmg_name = ""
dmg_url = ""
sums_url = ""
for a in (d.get("assets") or []):
    if not isinstance(a, dict):
        continue
    n = a.get("name") or ""
    u = a.get("browser_download_url") or ""
    if n == "SHA256SUMS.txt":
        sums_url = u
    elif re.match(r"^Aorta-.*-macos-arm64\.dmg$", n):
        dmg_name, dmg_url = n, u
    elif not dmg_name and re.match(r"^Aorta-.*-macos-arm64-unsigned\.dmg$", n):
        dmg_name, dmg_url = n, u
sys.stdout.write("%s\n%s\n%s\n%s\n" % (tag, dmg_name, dmg_url, sums_url))
' <<< "$JSON"
}

parse_release_with_jxa() {
  AORTA_RELEASE_JSON="$JSON" /usr/bin/osascript -l JavaScript -e '
ObjC.import("Foundation");
function run() {
  var env = $.NSProcessInfo.processInfo.environment;
  var text = env.objectForKey("AORTA_RELEASE_JSON").js;
  var d = JSON.parse(text);
  var tag = d.tag_name || "";
  var dmgName = "";
  var dmgUrl = "";
  var sumsUrl = "";
  var assets = d.assets || [];
  for (var i = 0; i < assets.length; i++) {
    var a = assets[i] || {};
    var n = a.name || "";
    var u = a.browser_download_url || "";
    if (n === "SHA256SUMS.txt") {
      sumsUrl = u;
    } else if (/^Aorta-.*-macos-arm64\.dmg$/.test(n)) {
      dmgName = n;
      dmgUrl = u;
    } else if (!dmgName && /^Aorta-.*-macos-arm64-unsigned\.dmg$/.test(n)) {
      dmgName = n;
      dmgUrl = u;
    }
  }
  return [tag, dmgName, dmgUrl, sumsUrl].join("\n");
}
' 2>/dev/null
}

parse_release_with_awk() {
  awk '
  { buf = buf $0 "\n" }
  END {
    tag = ""; dmg = ""; dmg_url = ""; sums = "";
    if (match(buf, /"tag_name"[[:space:]]*:[[:space:]]*"[^"]*"/)) {
      s = substr(buf, RSTART, RLENGTH);
      sub(/^.*:[[:space:]]*"/, "", s);
      sub(/"$/, "", s);
      tag = s;
    }
    rest = buf;
    while (match(rest, /"browser_download_url"[[:space:]]*:[[:space:]]*"[^"]*"/)) {
      s = substr(rest, RSTART, RLENGTH);
      rest = substr(rest, RSTART + RLENGTH);
      sub(/^.*:[[:space:]]*"/, "", s);
      sub(/"$/, "", s);
      gsub(/\\\//, "/", s);
      name = s;
      sub(/^.*\//, "", name);
      if (name == "SHA256SUMS.txt") {
        if (sums == "") sums = s;
      } else if (name ~ /^Aorta-.*-macos-arm64\.dmg$/) {
        dmg = name;
        dmg_url = s;
      } else if (dmg == "" && name ~ /^Aorta-.*-macos-arm64-unsigned\.dmg$/) {
        dmg = name;
        dmg_url = s;
      }
    }
    printf "%s\n%s\n%s\n%s\n", tag, dmg, dmg_url, sums;
  }
  ' <<< "$JSON"
}

parse_release_metadata() {
  local python_bin parsed
  if python_bin="$(find_python3)" && parsed="$(parse_release_with_python "$python_bin")"; then
    if [[ -n "$parsed" ]]; then
      printf '%s\n' "$parsed"
      return 0
    fi
  fi
  if [[ -x /usr/bin/osascript ]]; then
    if parsed="$(parse_release_with_jxa)"; then
      if [[ -n "$parsed" ]]; then
        printf '%s\n' "$parsed"
        return 0
      fi
    fi
  fi
  if command -v awk >/dev/null 2>&1; then
    if parsed="$(parse_release_with_awk)"; then
      if [[ -n "$parsed" ]]; then
        printf '%s\n' "$parsed"
        return 0
      fi
    fi
  fi
  return 1
}

PARSED="$(parse_release_metadata)" || die "could not parse release metadata for $REPO (requires python3, osascript, or awk)."
TAG="$(printf '%s\n' "$PARSED" | sed -n '1p')"
DMG_NAME="$(printf '%s\n' "$PARSED" | sed -n '2p')"
DMG_URL="$(printf '%s\n' "$PARSED" | sed -n '3p')"
SUMS_URL="$(printf '%s\n' "$PARSED" | sed -n '4p')"

[[ -n "$TAG" ]] || die "release metadata for $REPO did not include a tag name."
[[ -n "$DMG_NAME" && -n "$DMG_URL" ]] || die "release '$TAG' does not contain a macOS arm64 DMG."
[[ -n "$SUMS_URL" ]] || die "release '$TAG' does not contain SHA256SUMS.txt; aborting."
if [[ "$DMG_NAME" == *-unsigned.dmg ]]; then
  info "Note: $DMG_NAME is an unsigned preview (ad-hoc signed, not notarized); Gatekeeper may warn."
fi
[[ "$DMG_URL" == https://* ]] || die "refusing non-HTTPS DMG download URL: $DMG_URL"
[[ "$SUMS_URL" == https://* ]] || die "refusing non-HTTPS SHA256SUMS.txt URL: $SUMS_URL"

DMG_PATH="$TMP_DIR/$DMG_NAME"
SUMS_PATH="$TMP_DIR/SHA256SUMS.txt"

info "Downloading $DMG_NAME ($TAG)..."
download -fL --progress-bar "$DMG_URL" -o "$DMG_PATH"
download -fsSL "$SUMS_URL" -o "$SUMS_PATH"

EXPECTED="$(expected_sha256 "$DMG_NAME" "$SUMS_PATH")"
[[ -n "$EXPECTED" ]] || die "could not find checksum for $DMG_NAME in SHA256SUMS.txt."

ACTUAL="$(shasum -a 256 "$DMG_PATH" | awk '{print tolower($1)}')"
[[ "$ACTUAL" == "$EXPECTED" ]] || die "SHA-256 mismatch for $DMG_NAME! Expected $EXPECTED, got $ACTUAL."
info "SHA-256 verified: $ACTUAL"

if [[ -n "${AORTA_APP_DIR:-}" ]]; then
  APP_DIR="${AORTA_APP_DIR%/}"
  [[ -n "$APP_DIR" ]] || APP_DIR="/"
  mkdir -p "$APP_DIR"
elif [[ -w /Applications ]]; then
  APP_DIR="/Applications"
else
  APP_DIR="$HOME/Applications"
  mkdir -p "$APP_DIR"
fi

mkdir -p "$MOUNT_DIR"
info "Mounting $DMG_NAME..."
hdiutil attach "$DMG_PATH" -nobrowse -readonly -quiet -mountpoint "$MOUNT_DIR"
[[ -d "$MOUNT_DIR/Aorta.app" ]] || die "Aorta.app was not found inside $DMG_NAME."

DEST_APP="${APP_DIR%/}/Aorta.app"
TMP_APP="${APP_DIR%/}/.Aorta.app.install.$$"
BACKUP_APP="${APP_DIR%/}/.Aorta.app.backup.$$"
info "Installing Aorta.app to $DEST_APP..."
rm -rf "$TMP_APP"
ditto "$MOUNT_DIR/Aorta.app" "$TMP_APP"
hdiutil detach "$MOUNT_DIR" -quiet
if [[ -e "$DEST_APP" ]]; then
  rm -rf "$BACKUP_APP"
  mv "$DEST_APP" "$BACKUP_APP"
  if ! mv "$TMP_APP" "$DEST_APP"; then
    mv "$BACKUP_APP" "$DEST_APP" 2>/dev/null || true
    die "failed to install Aorta.app into $DEST_APP (previous copy restored if possible)."
  fi
  rm -rf "$BACKUP_APP"
else
  mv "$TMP_APP" "$DEST_APP"
fi
TMP_APP=""
BACKUP_APP=""

# Respect Gatekeeper for properly signed/notarized builds. Only clear quarantine
# for preview builds that fail code-signature or Gatekeeper assessment (ad-hoc
# signed or unnotarized), with an explicit note.
SIGNED_OK=0
SPCTL_OK=0
if command -v codesign >/dev/null 2>&1 && codesign --verify --deep --strict "$DEST_APP" >/dev/null 2>&1; then
  SIGNED_OK=1
fi
if command -v spctl >/dev/null 2>&1 && spctl --assess --type execute "$DEST_APP" >/dev/null 2>&1; then
  SPCTL_OK=1
fi
if [[ "$SIGNED_OK" == "1" && "$SPCTL_OK" == "1" ]]; then
  info "Aorta.app passed codesign verification and Gatekeeper assessment; leaving quarantine intact."
else
  info "Note: Aorta.app is unnotarized or ad-hoc signed (codesign=$SIGNED_OK, spctl=$SPCTL_OK); clearing quarantine with xattr -cr so macOS allows first launch. Gatekeeper may still warn."
  xattr -cr "$DEST_APP" 2>/dev/null || true
fi

if [[ "${AORTA_NO_CLI:-0}" != "1" ]]; then
  BIN_SRC="$DEST_APP/Contents/MacOS/aorta"
  if [[ -x "$BIN_SRC" ]]; then
    if [[ -w /usr/local/bin ]]; then
      ln -sfn "$BIN_SRC" /usr/local/bin/aorta
      info "Linked CLI: /usr/local/bin/aorta"
    else
      mkdir -p "$HOME/.local/bin"
      ln -sfn "$BIN_SRC" "$HOME/.local/bin/aorta"
      info "Linked CLI: $HOME/.local/bin/aorta (add ~/.local/bin to PATH if needed)"
    fi
  fi
fi

info "Done! Launch Aorta from Applications or run: open -a \"$DEST_APP\""
