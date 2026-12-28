#!/usr/bin/env bash
# One-line installer and uninstaller for Aorta on macOS 15+ and Linux (x86_64/aarch64).
# Usage:
#   curl -fsSL https://aarush.tech/Aorta/install.sh | bash
#   curl -fsSL https://aarush.tech/Aorta/install.sh | bash -s -- --prefer-brew
#   curl -fsSL https://aarush.tech/Aorta/install.sh | bash -s -- --uninstall
# Options:
#   --prefer-brew           Install via Homebrew Cask when brew is available; otherwise
#                           fall back to the direct SHA-256-verified DMG install.
#   --force                 Reinstall even if the target version is already installed.
#   --uninstall             Remove the Aorta app/binary and managed CLI symlink while
#                           preserving all user settings, data, and projects.
# Optional env vars:
#   AORTA_VERSION=v0.1.1   Install a specific release tag
#   AORTA_APP_DIR=...      Override the platform's destination
#   AORTA_NO_CLI=1         Skip symlinking the `aorta` CLI command
set -euo pipefail

REPO="aarushvan/Aorta"
API_BASE="https://api.github.com/repos/$REPO/releases"
MAC_BUNDLE_ID="com.aorta.editor"

die() { printf 'aorta-install: %s\n' "$*" >&2; exit 1; }
info() { printf '==> %s\n' "$*"; }
warn() { printf 'aorta-install: warning: %s\n' "$*" >&2; }

download() {
  curl -q --proto '=https' --proto-redir '=https' \
    --connect-timeout 30 --retry 3 --retry-connrefused \
    -H 'User-Agent: aorta-installer' "$@"
}

is_https_url() {
  case "$1" in
    https://*)
      # Reject embedded whitespace or control characters.
      case "$1" in
        *[[:space:]]*) return 1 ;;
      esac
      return 0
      ;;
    *) return 1 ;;
  esac
}

validate_version() {
  local v="$1"
  [[ "$v" =~ ^v?[0-9][0-9A-Za-z._+-]*$ ]] || return 1
  case "$v" in
    *..*) return 1 ;;
  esac
  return 0
}

normalize_version() {
  printf '%s\n' "${1#v}"
}

expected_sha256() {
  local name="$1" sums="$2"
  awk -v name="$name" '
  {
    sub(/\r$/, "");
    if ($0 ~ /^[[:space:]]*$/ || $0 ~ /^[[:space:]]*#/) next;
    if (match($0, /^[[:space:]]*[0-9a-fA-F]{64}[[:space:]]+\*?/)) {
      prefix = substr($0, RSTART, RLENGTH);
      file = substr($0, RLENGTH + 1);
      sub(/^[[:space:]]+/, "", prefix);
      hash = tolower(substr(prefix, 1, 64));
      sub(/^\.\//, "", file);
      base = file;
      sub(/^.*\//, "", base);
      if (file == name) {
        if (exact_hash != "" && exact_hash != hash) { conflict = 1 }
        exact_hash = hash;
      } else if (base == name) {
        if (base_hash != "" && base_hash != hash) { base_conflict = 1 }
        base_hash = hash;
      }
    }
  }
  END {
    if (exact_hash != "") {
      if (conflict) exit 2;
      print exact_hash;
      exit 0;
    }
    if (base_hash != "") {
      if (base_conflict) exit 2;
      print base_hash;
      exit 0;
    }
    exit 1;
  }' "$sums"
}

is_exec_running() {
  local target="$1"
  command -v ps >/dev/null 2>&1 || return 1
  ps -axo pid=,command= 2>/dev/null | awk -v target="$target" '
  {
    line = $0;
    sub(/^[[:space:]]*[0-9]+[[:space:]]+/, "", line);
    if (line == target || index(line, target " ") == 1) {
      found = 1;
      exit;
    }
  }
  END { exit (found ? 0 : 1) }'
}

safe_resolve_dir() {
  local dir="$1"
  [[ -n "$dir" ]] || return 1
  mkdir -p -- "$dir" || return 1
  (cd -- "$dir" && pwd -P)
}

resolve_existing_path() {
  local p="$1"
  if [[ -d "$p" ]]; then
    (cd -- "$p" && pwd -P)
    return 0
  fi
  local parent base
  parent="$(dirname -- "$p")"
  base="$(basename -- "$p")"
  if [[ -d "$parent" ]]; then
    printf '%s/%s\n' "$(cd -- "$parent" && pwd -P)" "$base"
    return 0
  fi
  printf '%s\n' "$p"
}

read_plist_key() {
  local plist="$1" key="$2"
  [[ -f "$plist" && -x /usr/libexec/PlistBuddy ]] || return 1
  /usr/libexec/PlistBuddy -c "Print :$key" "$plist" 2>/dev/null
}

usage() {
  cat <<'EOF'
Usage: install.sh [--prefer-brew] [--force]
       install.sh --uninstall

Installs, upgrades, or uninstalls Aorta on macOS 15+ (Apple silicon arm64, or
Intel x86_64 only when a release ships an explicitly universal DMG) or Linux
(x86_64/aarch64). Verifies every download's SHA-256 against SHA256SUMS.txt.

On macOS, Gatekeeper and quarantine attributes are left intact (never bypassed).
Uninstall preserves all user settings, editor state, and projects.

Options:
  --prefer-brew   Try `brew install --cask aarushvan/tap/aorta` when Homebrew
                  is available, then fall back to the direct SHA-256-verified DMG install.
  --force         Reinstall even if the target version is already installed.
  --uninstall     Remove Aorta and its managed CLI symlink, preserving user data.
  -h, --help      Show this help.

Environment:
  AORTA_VERSION=v0.1.1   Install a specific release tag
  AORTA_APP_DIR=...      Override destination. macOS defaults to /Applications
                         or ~/Applications. Linux defaults to
                         ${XDG_DATA_HOME:-$HOME/.local/share}/aorta.
  AORTA_NO_CLI=1         Skip symlinking the `aorta` CLI command
EOF
}

PREFER_BREW=0
FORCE=0
UNINSTALL=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --prefer-brew)
      PREFER_BREW=1
      ;;
    --force)
      FORCE=1
      ;;
    --uninstall)
      UNINSTALL=1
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

if [[ "$UNINSTALL" == "1" && "$PREFER_BREW" == "1" ]]; then
  die "--prefer-brew cannot be combined with --uninstall."
fi
if [[ "$UNINSTALL" == "1" && "$FORCE" == "1" ]]; then
  die "--force cannot be combined with --uninstall."
fi
if [[ "$UNINSTALL" == "1" && -n "${AORTA_VERSION:-}" ]]; then
  die "AORTA_VERSION cannot be combined with --uninstall."
fi

if [[ -n "${AORTA_VERSION:-}" ]]; then
  validate_version "$AORTA_VERSION" || die "invalid AORTA_VERSION: '$AORTA_VERSION' (expected e.g. v0.1.1 or 0.1.1)."
  TAG_ARG="v${AORTA_VERSION#v}"
  META_URL="$API_BASE/tags/$TAG_ARG"
else
  TAG_ARG=""
  META_URL="$API_BASE/latest"
fi

check_expected_sha256() {
  local name="$1" sums="$2" rc=0 out=""
  if out="$(expected_sha256 "$name" "$sums")"; then
    [[ -n "$out" ]] || die "could not find checksum for $name in SHA256SUMS.txt."
    printf '%s\n' "$out"
    return 0
  else
    rc=$?
    if [[ "$rc" -eq 2 ]]; then
      die "conflicting duplicate checksum entries for $name in SHA256SUMS.txt; aborting."
    fi
    die "could not find checksum for $name in SHA256SUMS.txt."
  fi
}

remove_cli_symlink_if_matches() {
  local link_path="$1" target_prefix="$2"
  [[ -L "$link_path" ]] || return 0
  local link_target
  link_target="$(readlink "$link_path" 2>/dev/null || true)"
  if [[ "$link_target" == "$target_prefix" || "$link_target" == "$target_prefix"/* ]]; then
    if rm -f -- "$link_path" 2>/dev/null; then
      info "Removed CLI symlink: $link_path"
      return 0
    fi
    warn "could not remove CLI symlink: $link_path (check permissions)."
  fi
  return 0
}

link_cli_safe() {
  local bin_src="$1" link_path="$2" match_pattern="$3"
  local link_dir
  link_dir="$(dirname -- "$link_path")"
  if [[ -e "$link_path" && ! -L "$link_path" ]]; then
    warn "skipping CLI symlink $link_path because a non-symlink file already exists there."
    return 1
  fi
  if [[ -L "$link_path" ]]; then
    local existing_target
    existing_target="$(readlink "$link_path" 2>/dev/null || true)"
    if [[ "$existing_target" == "$bin_src" ]]; then
      info "CLI symlink already points to $bin_src: $link_path"
      return 0
    fi
    if [[ "$existing_target" != $match_pattern ]]; then
      warn "skipping CLI symlink $link_path because it points to another location ($existing_target)."
      return 1
    fi
  fi
  mkdir -p -- "$link_dir"
  ln -sfn -- "$bin_src" "$link_path"
  info "Linked CLI: $link_path"
  return 0
}

linux_uninstall() (
  local app_dir removed=0
  app_dir="${AORTA_APP_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/aorta}"
  [[ -n "$app_dir" && "$app_dir" != "/" && "$app_dir" != "$HOME" ]] ||
    die "refusing to uninstall from unsafe AORTA_APP_DIR: '$app_dir'."

  if [[ -d "$app_dir" ]]; then
    app_dir="$(resolve_existing_path "$app_dir")"
    [[ -n "$app_dir" && "$app_dir" != "/" && "$app_dir" != "$HOME" ]] ||
      die "refusing to uninstall from unsafe resolved path: '$app_dir'."
  fi

  if [[ -L "$HOME/.local/bin/aorta" ]]; then
    local lt
    lt="$(readlink "$HOME/.local/bin/aorta" 2>/dev/null || true)"
    if [[ "$lt" == "$app_dir/aorta" || "$lt" == "$app_dir/releases/"*/aorta ]]; then
      rm -f -- "$HOME/.local/bin/aorta"
      info "Removed CLI symlink: $HOME/.local/bin/aorta"
      removed=1
    fi
  fi

  if [[ -d "$app_dir" ]]; then
    local is_managed=0
    if [[ -f "$app_dir/.aorta-install" ]]; then
      is_managed=1
    elif [[ -L "$app_dir/aorta" && "$(readlink "$app_dir/aorta" 2>/dev/null || true)" == releases/*/aorta ]]; then
      is_managed=1
    fi
    if [[ "$is_managed" == "1" ]]; then
      if [[ -e "$app_dir/aorta" ]] && is_exec_running "$(resolve_existing_path "$app_dir/aorta")"; then
        die "Aorta appears to be running from $app_dir; quit Aorta and re-run --uninstall."
      fi
      if [[ -L "$app_dir/aorta" ]]; then
        rm -f -- "$app_dir/aorta"
        removed=1
      fi
      if [[ -d "$app_dir/releases" && ! -L "$app_dir/releases" ]]; then
        rm -rf -- "$app_dir/releases"
        removed=1
      fi
      rm -f -- "$app_dir/.aorta-install" "$app_dir/.installed-version" "$app_dir/.installed-sha256"
      rmdir -- "$app_dir" 2>/dev/null || true
      info "Removed Aorta installation files from $app_dir"
    else
      warn "$app_dir exists but does not look like an installer-managed Aorta directory; leaving it untouched."
    fi
  fi

  if [[ "$removed" == "0" ]]; then
    info "Aorta is not installed at $app_dir; nothing to remove."
  else
    info "Done! User data and settings were preserved (e.g. \${XDG_DATA_HOME:-\$HOME/.local/share}/Aorta and \${XDG_CONFIG_HOME:-\$HOME/.config}/Aorta)."
  fi
)

install_linux() (
  local arch tag version asset_name asset_url sums_url parsed expected actual app_dir version_dir staging installed_ver=""
  arch="$(uname -m)"
  if [[ "$arch" == "arm64" ]]; then arch="aarch64"; fi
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
  parsed="$(python3 - "$tmp_dir/release.json" "$arch" "$TAG_ARG" <<'PY'
import json
import re
import sys

with open(sys.argv[1], encoding="utf-8") as release:
    data = json.load(release)
if not isinstance(data, dict):
    sys.exit("Invalid release JSON object")
arch = sys.argv[2]
expected_tag = sys.argv[3]
tag = data.get("tag_name") or ""
match = re.fullmatch(r"v?([0-9][0-9A-Za-z._+-]*)", tag)
if not match or ".." in tag:
    sys.exit("Invalid release tag")
if expected_tag and ("v" + match[1]) != expected_tag:
    sys.exit(f"Returned release tag '{tag}' does not match requested '{expected_tag}'")
version = match[1]
raw_assets = data.get("assets")
if not isinstance(raw_assets, list):
    sys.exit("Release metadata missing assets list")
assets = {}
for asset in raw_assets:
    if isinstance(asset, dict):
        name = asset.get("name")
        url = asset.get("browser_download_url")
        if isinstance(name, str) and isinstance(url, str):
            assets[name] = url
print(tag)
print(version)
for name in (
    f"Aorta-{version}-{arch}.AppImage",
    f"Aorta-{version}-linux-{arch}.AppImage",
    f"Aorta-{version}-linux-{arch}.tar.gz",
):
    if assets.get(name):
        print(name)
        print(assets[name])
        break
else:
    print("")
    print("")
print(assets.get("SHA256SUMS.txt", ""))
PY
  )" || die "could not parse release metadata for $REPO."
  {
    IFS= read -r tag
    IFS= read -r version
    IFS= read -r asset_name
    IFS= read -r asset_url
    IFS= read -r sums_url || true
  } <<< "$parsed"
  [[ -n "$asset_name" ]] || die "release '$tag' contains no Linux AppImage or portable tarball for $arch."
  [[ -n "$sums_url" ]] || die "release '$tag' does not contain SHA256SUMS.txt; aborting."
  is_https_url "$asset_url" || die "refusing non-HTTPS Linux download URL: $asset_url"
  is_https_url "$sums_url" || die "refusing non-HTTPS SHA256SUMS.txt URL: $sums_url"

  app_dir="${AORTA_APP_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/aorta}"
  [[ -n "$app_dir" && "$app_dir" != "/" && "$app_dir" != "$HOME" ]] ||
    die "refusing unsafe AORTA_APP_DIR: '$app_dir'."
  if [[ -d "$app_dir" ]]; then
    app_dir="$(cd -- "$app_dir" && pwd -P)"
    [[ -n "$app_dir" && "$app_dir" != "/" && "$app_dir" != "$HOME" ]] ||
      die "refusing unsafe resolved AORTA_APP_DIR: '$app_dir'."
  fi

  if [[ -f "$app_dir/.installed-version" ]]; then
    installed_ver="$(normalize_version "$(tr -d '\r\n' < "$app_dir/.installed-version")")"
  fi
  if [[ "$FORCE" != "1" && -n "$installed_ver" && "$installed_ver" == "$version" && -x "$app_dir/aorta" ]]; then
    info "Aorta $version is already installed at $app_dir/aorta."
    if [[ "${AORTA_NO_CLI:-0}" != "1" ]]; then
      link_cli_safe "$app_dir/aorta" "$HOME/.local/bin/aorta" "$app_dir/*" || true
    fi
    return 0
  fi
  if [[ -n "$installed_ver" && "$installed_ver" != "$version" ]]; then
    info "Updating Aorta from $installed_ver to $version (user data will be preserved)..."
  fi

  info "Downloading $asset_name ($tag)..."
  download -fsSL "$sums_url" -o "$tmp_dir/SHA256SUMS.txt"
  expected="$(check_expected_sha256 "$asset_name" "$tmp_dir/SHA256SUMS.txt")"
  download -fL --progress-bar "$asset_url" -o "$tmp_dir/$asset_name"
  actual="$(sha256sum < "$tmp_dir/$asset_name" | awk '{print tolower($1)}')"
  [[ "$actual" == "$expected" ]] || die "SHA-256 mismatch for $asset_name! Expected $expected, got $actual."
  info "SHA-256 verified: $actual"

  app_dir="$(safe_resolve_dir "$app_dir")"
  mkdir -p -- "$app_dir/releases"
  version_dir="$app_dir/releases/$actual"
  staging="$(mktemp -d "$app_dir/.install.XXXXXX")"
  if [[ -L "$version_dir" ]]; then
    die "refusing to overwrite symlink at $version_dir."
  fi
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
      [[ -d "$version_dir" && ! -L "$version_dir" && -x "$version_dir/aorta" ]] || die "could not install $asset_name."
    fi
  fi
  ln -s -- "releases/$actual/aorta" "$staging/aorta"
  mv -fT -- "$staging/aorta" "$app_dir/aorta"
  printf '%s\n' "$version" > "$staging/.installed-version"
  mv -fT -- "$staging/.installed-version" "$app_dir/.installed-version"
  printf '%s\n' "$actual" > "$staging/.installed-sha256"
  mv -fT -- "$staging/.installed-sha256" "$app_dir/.installed-sha256"
  printf 'aorta-installer\n' > "$staging/.aorta-install"
  mv -fT -- "$staging/.aorta-install" "$app_dir/.aorta-install"

  if [[ "${AORTA_NO_CLI:-0}" != "1" ]]; then
    link_cli_safe "$app_dir/aorta" "$HOME/.local/bin/aorta" "$app_dir/*" || true
  fi
  info "Done! Run: \"$app_dir/aorta\""
)

mac_uninstall() {
  local removed=0 candidates=() app_dir app_path bundle_id exec_name exec_path

  if [[ -n "${AORTA_APP_DIR:-}" ]]; then
    app_dir="${AORTA_APP_DIR%/}"
    [[ -n "$app_dir" ]] || app_dir="/"
    [[ "$app_dir" != "/" ]] || die "refusing to uninstall from '/'."
    if [[ -d "$app_dir" ]]; then
      app_dir="$(cd -- "$app_dir" && pwd -P)"
    fi
    candidates=("$app_dir/Aorta.app")
  else
    candidates=("/Applications/Aorta.app" "$HOME/Applications/Aorta.app")
  fi

  for app_path in "${candidates[@]}"; do
    [[ -e "$app_path" || -L "$app_path" ]] || continue
    if [[ -L "$app_path" || ! -d "$app_path" ]]; then
      warn "$app_path is not a regular app bundle directory; leaving it untouched."
      continue
    fi
    bundle_id="$(read_plist_key "$app_path/Contents/Info.plist" "CFBundleIdentifier" || true)"
    if [[ "$bundle_id" != "$MAC_BUNDLE_ID" ]]; then
      warn "$app_path has bundle identifier '${bundle_id:-<missing>}' (expected '$MAC_BUNDLE_ID'); leaving it untouched."
      continue
    fi
    if [[ ! -w "$app_path" && ! -w "$(dirname -- "$app_path")" ]]; then
      warn "no write permission to remove $app_path (remove it manually or run with appropriate permissions)."
      continue
    fi
    exec_name="$(read_plist_key "$app_path/Contents/Info.plist" "CFBundleExecutable" || true)"
    [[ -n "$exec_name" ]] || exec_name="aorta"
    exec_path="$app_path/Contents/MacOS/$exec_name"
    if is_exec_running "$exec_path"; then
      die "Aorta is currently running ($exec_path); quit Aorta and re-run --uninstall."
    fi
    remove_cli_symlink_if_matches "/usr/local/bin/aorta" "$app_path/Contents/MacOS"
    remove_cli_symlink_if_matches "$HOME/.local/bin/aorta" "$app_path/Contents/MacOS"
    rm -rf -- "$app_path"
    info "Removed $app_path"
    removed=1
  done

  if [[ "$removed" == "0" ]]; then
    info "Aorta is not installed; nothing to remove."
  else
    info "Done! User data and settings were preserved (~/Library/Application Support/Aorta and ~/Library/Preferences/$MAC_BUNDLE_ID.plist)."
  fi
}

case "$(uname -s)" in
  Linux)
    if [[ "$UNINSTALL" == "1" ]]; then
      linux_uninstall
    else
      install_linux
    fi
    exit 0
    ;;
  Darwin) ;;
  *) die "this installer is for macOS and Linux (on Windows, use install.ps1)." ;;
esac

if [[ "$UNINSTALL" == "1" ]]; then
  mac_uninstall
  exit 0
fi

HOST_ARCH="$(uname -m)"
if [[ "$HOST_ARCH" == "x86_64" ]]; then
  if [[ "$(sysctl -n hw.optional.arm64 2>/dev/null || echo 0)" == "1" && "$(sysctl -n sysctl.proc_translated 2>/dev/null || echo 0)" == "1" ]]; then
    die "this shell is running under Rosetta on an Apple silicon Mac. Run this installer from a native arm64 terminal."
  fi
elif [[ "$HOST_ARCH" != "arm64" ]]; then
  die "Aorta macOS packages support Apple silicon (arm64) Macs only (detected: $HOST_ARCH)."
fi

OS_VERSION="$(sw_vers -productVersion 2>/dev/null || true)"
OS_MAJOR="${OS_VERSION%%.*}"
case "$OS_MAJOR" in
  ''|*[!0-9]*)
    die "could not determine the macOS version (sw_vers -productVersion returned '$OS_VERSION')."
    ;;
esac
if [[ "$OS_MAJOR" -lt 15 ]]; then
  die "Aorta requires macOS 15 (Sequoia) or newer (detected: $OS_VERSION)."
fi

if [[ "$PREFER_BREW" == "1" ]]; then
  if [[ "$HOST_ARCH" != "arm64" ]]; then
    warn "--prefer-brew requires Apple silicon (arm64); checking release metadata for a universal DMG instead."
  else
    BREW_BIN="$(command -v brew 2>/dev/null || true)"
    if [[ -z "$BREW_BIN" && -x /opt/homebrew/bin/brew ]]; then
      BREW_BIN="/opt/homebrew/bin/brew"
    fi
    if [[ -n "$BREW_BIN" ]]; then
      if [[ -n "${AORTA_VERSION:-}" ]]; then
        warn "--prefer-brew installs the latest cask and cannot pin AORTA_VERSION=$AORTA_VERSION; continuing with the direct SHA-256-verified DMG install."
      elif [[ "$FORCE" == "1" ]]; then
        warn "--prefer-brew does not forward --force; continuing with the direct SHA-256-verified DMG install."
      else
        info "Installing Aorta via Homebrew Cask (--prefer-brew)..."
        if NONINTERACTIVE=1 "$BREW_BIN" install --cask aarushvan/tap/aorta; then
          info "Done! Homebrew installed Aorta. To uninstall later, run: brew uninstall --cask aarushvan/tap/aorta"
          exit 0
        fi
        warn "Homebrew Cask install failed; falling back to the direct SHA-256-verified DMG install."
      fi
    else
      warn "--prefer-brew was requested but Homebrew (brew) was not found; continuing with the direct DMG install."
    fi
  fi
fi

TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/aorta-install.XXXXXX")"
MOUNT_DIR="$TMP_DIR/mnt"
TMP_APP=""
BACKUP_APP=""
DEST_APP=""
SWAP_DIR=""
cleanup() {
  if [[ -n "$MOUNT_DIR" ]] && mount | grep -F " on $MOUNT_DIR " >/dev/null 2>&1; then
    hdiutil detach "$MOUNT_DIR" -quiet 2>/dev/null || hdiutil detach -force "$MOUNT_DIR" -quiet 2>/dev/null || true
  fi
  # If interrupted mid-swap, restore the previous app bundle.
  if [[ -n "$BACKUP_APP" && -e "$BACKUP_APP" && -n "$DEST_APP" && ! -e "$DEST_APP" ]]; then
    mv "$BACKUP_APP" "$DEST_APP" 2>/dev/null || true
  fi
  if [[ -n "$TMP_APP" && -e "$TMP_APP" ]]; then
    rm -rf "$TMP_APP" 2>/dev/null || true
  fi
  if [[ -n "$BACKUP_APP" && -e "$BACKUP_APP" && -n "$DEST_APP" && -e "$DEST_APP" ]]; then
    rm -rf "$BACKUP_APP" 2>/dev/null || true
  fi
  if [[ -n "${SWAP_DIR:-}" ]]; then rmdir "$SWAP_DIR" 2>/dev/null || true; fi
  rm -rf "$TMP_DIR"
}
trap cleanup EXIT

info "Fetching release metadata from $REPO..."
if ! JSON="$(download -fsSL "$META_URL" 2>"$TMP_DIR/meta.err")"; then
  CURL_ERR="$(tr '\n' ' ' < "$TMP_DIR/meta.err" 2>/dev/null || true)"
  if [[ -n "$TAG_ARG" ]]; then
    die "could not fetch release metadata for tag $TAG_ARG from $REPO (check that the tag exists and that you have network access).${CURL_ERR:+ curl: $CURL_ERR}"
  fi
  die "could not find a published latest release for $REPO (or the GitHub API request failed). Specify an explicit tag with AORTA_VERSION=v0.1.1 and re-run.${CURL_ERR:+ curl: $CURL_ERR}"
fi
if [[ -z "$JSON" ]]; then
  if [[ -n "$TAG_ARG" ]]; then
    die "release metadata for tag $TAG_ARG from $REPO was empty."
  fi
  die "latest release metadata for $REPO was empty. Specify an explicit tag with AORTA_VERSION=v0.1.1 and re-run."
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

# Asset preference for macOS:
# - arm64: exact arm64 signed DMG, canonical Aorta-<ver>-macos.dmg, universal signed DMG,
#          then matching -unsigned preview variants in the same order.
# - x86_64: only explicitly universal DMGs (arm64-only builds are rejected on Intel).
parse_release_with_python() {
  "$1" - "$HOST_ARCH" "$TAG_ARG" "$TMP_DIR/release.json" <<'PY'
import json, re, sys

host_arch = sys.argv[1]
expected_tag = sys.argv[2]
try:
    d = json.load(open(sys.argv[3]))
except Exception as exc:
    sys.stderr.write("invalid release JSON: %s\n" % exc)
    sys.exit(1)
if not isinstance(d, dict):
    sys.stderr.write("invalid release JSON object\n")
    sys.exit(1)

tag = d.get("tag_name") or ""
match = re.fullmatch(r"v?([0-9][0-9A-Za-z._+-]*)", tag)
if not match or ".." in tag:
    sys.stderr.write("invalid release tag: %r\n" % (tag,))
    sys.exit(1)
version = match[1]
if expected_tag and ("v" + version) != expected_tag:
    sys.stderr.write("returned tag %r does not match requested %r\n" % (tag, expected_tag))
    sys.exit(1)

assets = {}
for a in (d.get("assets") or []):
    if not isinstance(a, dict):
        continue
    n = a.get("name") or ""
    u = a.get("browser_download_url") or ""
    if isinstance(n, str) and isinstance(u, str) and n and u:
        assets[n] = u

if host_arch == "arm64":
    candidates = [
        f"Aorta-{version}-macos-arm64.dmg",
        f"Aorta-{version}-macos.dmg",
        f"Aorta-{version}-macos-universal.dmg",
        f"Aorta-{version}-macos-arm64-unsigned.dmg",
        f"Aorta-{version}-macos-unsigned.dmg",
        f"Aorta-{version}-macos-universal-unsigned.dmg",
    ]
else:
    candidates = [
        f"Aorta-{version}-macos-universal.dmg",
        f"Aorta-{version}-macos-universal-unsigned.dmg",
    ]

dmg_name = ""
dmg_url = ""
for c in candidates:
    if c in assets:
        dmg_name, dmg_url = c, assets[c]
        break
sums_url = assets.get("SHA256SUMS.txt", "")
sys.stdout.write("%s\n%s\n%s\n%s\n%s\n" % (tag, version, dmg_name, dmg_url, sums_url))
PY
}

parse_release_with_jxa() {
  AORTA_RELEASE_JSON="$JSON" AORTA_HOST_ARCH="$HOST_ARCH" AORTA_EXPECTED_TAG="$TAG_ARG" \
    /usr/bin/osascript -l JavaScript -e '
ObjC.import("Foundation");
function run() {
  var env = $.NSProcessInfo.processInfo.environment;
  var text = env.objectForKey("AORTA_RELEASE_JSON").js;
  var hostArch = env.objectForKey("AORTA_HOST_ARCH").js;
  var expectedTag = env.objectForKey("AORTA_EXPECTED_TAG").js;
  var d = JSON.parse(text);
  if (!d || typeof d !== "object") throw new Error("invalid release JSON");
  var tag = d.tag_name || "";
  var m = /^v?([0-9][0-9A-Za-z._+-]*)$/.exec(tag);
  if (!m || tag.indexOf("..") !== -1) throw new Error("invalid release tag");
  var version = m[1];
  if (expectedTag && ("v" + version) !== expectedTag) throw new Error("tag mismatch");
  var assets = {};
  var list = d.assets || [];
  for (var i = 0; i < list.length; i++) {
    var a = list[i] || {};
    if (typeof a.name === "string" && typeof a.browser_download_url === "string" && a.name && a.browser_download_url) {
      assets[a.name] = a.browser_download_url;
    }
  }
  var candidates = hostArch === "arm64" ? [
    "Aorta-" + version + "-macos-arm64.dmg",
    "Aorta-" + version + "-macos.dmg",
    "Aorta-" + version + "-macos-universal.dmg",
    "Aorta-" + version + "-macos-arm64-unsigned.dmg",
    "Aorta-" + version + "-macos-unsigned.dmg",
    "Aorta-" + version + "-macos-universal-unsigned.dmg"
  ] : [
    "Aorta-" + version + "-macos-universal.dmg",
    "Aorta-" + version + "-macos-universal-unsigned.dmg"
  ];
  var dmgName = "", dmgUrl = "";
  for (var j = 0; j < candidates.length; j++) {
    if (Object.prototype.hasOwnProperty.call(assets, candidates[j])) {
      dmgName = candidates[j];
      dmgUrl = assets[candidates[j]];
      break;
    }
  }
  var sumsUrl = Object.prototype.hasOwnProperty.call(assets, "SHA256SUMS.txt") ? assets["SHA256SUMS.txt"] : "";
  return [tag, version, dmgName, dmgUrl, sumsUrl].join("\n");
}
' 2>/dev/null
}

parse_release_with_awk() {
  awk -v host_arch="$HOST_ARCH" -v expected_tag="$TAG_ARG" '
  { buf = buf $0 "\n" }
  END {
    tag = ""; version = ""; sums = "";
    if (match(buf, /"tag_name"[[:space:]]*:[[:space:]]*"[^"]*"/)) {
      s = substr(buf, RSTART, RLENGTH);
      sub(/^.*:[[:space:]]*"/, "", s);
      sub(/"$/, "", s);
      tag = s;
    }
    if (tag !~ /^v?[0-9][0-9A-Za-z._+-]*$/ || index(tag, "..") > 0) exit 1;
    version = tag;
    sub(/^v/, "", version);
    if (expected_tag != "" && ("v" version) != expected_tag) exit 1;

    if (host_arch == "arm64") {
      c[1] = "Aorta-" version "-macos-arm64.dmg";
      c[2] = "Aorta-" version "-macos.dmg";
      c[3] = "Aorta-" version "-macos-universal.dmg";
      c[4] = "Aorta-" version "-macos-arm64-unsigned.dmg";
      c[5] = "Aorta-" version "-macos-unsigned.dmg";
      c[6] = "Aorta-" version "-macos-universal-unsigned.dmg";
      nc = 6;
    } else {
      c[1] = "Aorta-" version "-macos-universal.dmg";
      c[2] = "Aorta-" version "-macos-universal-unsigned.dmg";
      nc = 2;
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
      } else {
        url_by_name[name] = s;
      }
    }

    dmg = ""; dmg_url = "";
    for (i = 1; i <= nc; i++) {
      if (c[i] in url_by_name) {
        dmg = c[i];
        dmg_url = url_by_name[c[i]];
        break;
      }
    }
    printf "%s\n%s\n%s\n%s\n%s\n", tag, version, dmg, dmg_url, sums;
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

printf "%s" "$JSON" > "$TMP_DIR/release.json"
PARSED="$(parse_release_metadata)" || die "could not parse release metadata for $REPO (requires python3, osascript, or awk)."
TAG="$(printf '%s\n' "$PARSED" | sed -n '1p')"
TARGET_VERSION="$(printf '%s\n' "$PARSED" | sed -n '2p')"
DMG_NAME="$(printf '%s\n' "$PARSED" | sed -n '3p')"
DMG_URL="$(printf '%s\n' "$PARSED" | sed -n '4p')"
SUMS_URL="$(printf '%s\n' "$PARSED" | sed -n '5p')"

[[ -n "$TAG" && -n "$TARGET_VERSION" ]] || die "release metadata for $REPO did not include a valid tag name."
if [[ -z "$DMG_NAME" || -z "$DMG_URL" ]]; then
  if [[ "$HOST_ARCH" == "arm64" ]]; then
    die "release '$TAG' does not contain a compatible macOS DMG (expected Aorta-$TARGET_VERSION-macos-arm64.dmg, Aorta-$TARGET_VERSION-macos.dmg, or a universal DMG)."
  fi
  die "Aorta supports Apple silicon (arm64) Macs only unless a release includes an explicitly universal DMG. Release '$TAG' has no universal DMG for $HOST_ARCH."
fi
[[ -n "$SUMS_URL" ]] || die "release '$TAG' does not contain SHA256SUMS.txt; aborting."
is_https_url "$DMG_URL" || die "refusing non-HTTPS DMG download URL: $DMG_URL"
is_https_url "$SUMS_URL" || die "refusing non-HTTPS SHA256SUMS.txt URL: $SUMS_URL"

if [[ -n "${AORTA_APP_DIR:-}" ]]; then
  APP_DIR="${AORTA_APP_DIR%/}"
  [[ -n "$APP_DIR" ]] || APP_DIR="/"
  [[ "$APP_DIR" != "/" ]] || die "refusing to install directly into '/'."
  APP_DIR="$(safe_resolve_dir "$APP_DIR")"
elif [[ -w /Applications ]]; then
  APP_DIR="/Applications"
else
  APP_DIR="$(safe_resolve_dir "$HOME/Applications")"
fi
DEST_APP="$APP_DIR/Aorta.app"

INSTALLED_VERSION=""
INSTALLED_EXEC_NAME="aorta"
if [[ -e "$DEST_APP" || -L "$DEST_APP" ]]; then
  if [[ -L "$DEST_APP" || ! -d "$DEST_APP" ]]; then
    die "$DEST_APP exists and is not a regular app bundle directory; refusing to overwrite it."
  fi
  EXISTING_BUNDLE_ID="$(read_plist_key "$DEST_APP/Contents/Info.plist" "CFBundleIdentifier" || true)"
  if [[ "$EXISTING_BUNDLE_ID" != "$MAC_BUNDLE_ID" ]]; then
    die "$DEST_APP has bundle identifier '${EXISTING_BUNDLE_ID:-<missing>}' (expected '$MAC_BUNDLE_ID'); refusing to overwrite an unrelated app."
  fi
  INSTALLED_VERSION="$(read_plist_key "$DEST_APP/Contents/Info.plist" "CFBundleShortVersionString" || true)"
  INSTALLED_VERSION="$(normalize_version "$INSTALLED_VERSION")"
  EXISTING_EXEC="$(read_plist_key "$DEST_APP/Contents/Info.plist" "CFBundleExecutable" || true)"
  if [[ -n "$EXISTING_EXEC" && "$EXISTING_EXEC" != */* && "$EXISTING_EXEC" != ".." ]]; then
    INSTALLED_EXEC_NAME="$EXISTING_EXEC"
  fi
fi

ensure_mac_cli_link() {
  local bin_src="$1"
  [[ "${AORTA_NO_CLI:-0}" != "1" && -x "$bin_src" ]] || return 0
  if [[ -w /usr/local/bin ]] || [[ -L /usr/local/bin/aorta && -w /usr/local/bin ]]; then
    link_cli_safe "$bin_src" "/usr/local/bin/aorta" "*/Aorta.app/Contents/MacOS/*" || true
  else
    link_cli_safe "$bin_src" "$HOME/.local/bin/aorta" "*/Aorta.app/Contents/MacOS/*" || true
  fi
}

if [[ "$FORCE" != "1" && -n "$INSTALLED_VERSION" && "$INSTALLED_VERSION" == "$TARGET_VERSION" && -x "$DEST_APP/Contents/MacOS/$INSTALLED_EXEC_NAME" ]]; then
  info "Aorta $TARGET_VERSION is already installed at $DEST_APP."
  ensure_mac_cli_link "$DEST_APP/Contents/MacOS/$INSTALLED_EXEC_NAME"
  info "Done! Launch Aorta from Applications or run: open -a \"$DEST_APP\""
  exit 0
fi

if [[ -n "$INSTALLED_VERSION" && "$INSTALLED_VERSION" != "$TARGET_VERSION" ]]; then
  if is_exec_running "$DEST_APP/Contents/MacOS/$INSTALLED_EXEC_NAME"; then
    die "Aorta $INSTALLED_VERSION is currently running ($DEST_APP); quit Aorta and re-run to upgrade to $TARGET_VERSION."
  fi
  info "Updating Aorta from $INSTALLED_VERSION to $TARGET_VERSION (user data will be preserved)..."
elif [[ "$FORCE" == "1" && -x "$DEST_APP/Contents/MacOS/$INSTALLED_EXEC_NAME" ]]; then
  if is_exec_running "$DEST_APP/Contents/MacOS/$INSTALLED_EXEC_NAME"; then
    die "Aorta is currently running ($DEST_APP); quit Aorta and re-run with --force."
  fi
  info "Reinstalling Aorta $TARGET_VERSION (--force; user data will be preserved)..."
fi

if [[ "$DMG_NAME" == *-unsigned.dmg ]]; then
  info "Note: $DMG_NAME is an unsigned preview (ad-hoc signed, not notarized). macOS Gatekeeper may warn on first launch."
fi

DMG_PATH="$TMP_DIR/$DMG_NAME"
SUMS_PATH="$TMP_DIR/SHA256SUMS.txt"

info "Fetching SHA256SUMS.txt ($TAG)..."
download -fsSL "$SUMS_URL" -o "$SUMS_PATH"
EXPECTED="$(check_expected_sha256 "$DMG_NAME" "$SUMS_PATH")"

info "Downloading $DMG_NAME ($TAG)..."
download -fL --progress-bar "$DMG_URL" -o "$DMG_PATH"

ACTUAL="$(shasum -a 256 "$DMG_PATH" | awk '{print tolower($1)}')"
[[ "$ACTUAL" == "$EXPECTED" ]] || die "SHA-256 mismatch for $DMG_NAME! Expected $EXPECTED, got $ACTUAL."
info "SHA-256 verified: $ACTUAL"

mkdir -p "$MOUNT_DIR"
info "Mounting $DMG_NAME..."
hdiutil attach "$DMG_PATH" -nobrowse -readonly -quiet -mountpoint "$MOUNT_DIR"
[[ -d "$MOUNT_DIR/Aorta.app" && ! -L "$MOUNT_DIR/Aorta.app" ]] || die "Aorta.app was not found (or is not a directory) inside $DMG_NAME."

MOUNT_APP="$MOUNT_DIR/Aorta.app"
MOUNT_BUNDLE_ID="$(read_plist_key "$MOUNT_APP/Contents/Info.plist" "CFBundleIdentifier" || true)"
if [[ "$MOUNT_BUNDLE_ID" != "$MAC_BUNDLE_ID" ]]; then
  die "Aorta.app inside $DMG_NAME has unexpected bundle identifier '${MOUNT_BUNDLE_ID:-<missing>}' (expected '$MAC_BUNDLE_ID')."
fi
EXEC_NAME="$(read_plist_key "$MOUNT_APP/Contents/Info.plist" "CFBundleExecutable" || true)"
[[ -n "$EXEC_NAME" ]] || EXEC_NAME="aorta"
[[ "$EXEC_NAME" != */* && "$EXEC_NAME" != ".." && "$EXEC_NAME" != "." ]] ||
  die "Aorta.app inside $DMG_NAME has unsafe CFBundleExecutable '$EXEC_NAME'."
MOUNT_BIN="$MOUNT_APP/Contents/MacOS/$EXEC_NAME"
[[ -f "$MOUNT_BIN" && ! -L "$MOUNT_BIN" && -x "$MOUNT_BIN" ]] ||
  die "Aorta.app inside $DMG_NAME is missing an executable binary at Contents/MacOS/$EXEC_NAME."

case "$(/usr/bin/file -b "$MOUNT_BIN")" in
  *Mach-O*"$HOST_ARCH"*) ;;
  *) die "Expected a native $HOST_ARCH executable in the disk image." ;;
esac
codesign --verify --deep --strict "$MOUNT_APP" || die "App signature verification failed."
[[ "$(read_plist_key "$MOUNT_APP/Contents/Info.plist" CFBundleShortVersionString)" == "$TARGET_VERSION" ]] || die "Wrong app version."
SWAP_DIR="$(mktemp -d "$APP_DIR/.aorta-swap.XXXXXXXX")"
TMP_APP="$SWAP_DIR/new.app"
BACKUP_APP="$SWAP_DIR/previous.app"
info "Installing Aorta.app to $DEST_APP..."
ditto "$MOUNT_APP" "$TMP_APP"
hdiutil detach "$MOUNT_DIR" -quiet

if [[ -e "$DEST_APP" ]]; then
  mv "$DEST_APP" "$BACKUP_APP"
  if ! mv "$TMP_APP" "$DEST_APP"; then
    mv "$BACKUP_APP" "$DEST_APP" 2>/dev/null || true
    die "failed to install Aorta.app into $DEST_APP (previous copy restored if possible)."
  fi
  rm -rf -- "$BACKUP_APP"
else
  mv "$TMP_APP" "$DEST_APP"
fi
TMP_APP=""
BACKUP_APP=""

# Never bypass Gatekeeper: leave quarantine attributes intact.
SIGNED_OK=0
SPCTL_OK=0
if command -v codesign >/dev/null 2>&1 && codesign --verify --deep --strict "$DEST_APP" >/dev/null 2>&1; then
  SIGNED_OK=1
fi
if command -v spctl >/dev/null 2>&1 && spctl --assess --type execute "$DEST_APP" >/dev/null 2>&1; then
  SPCTL_OK=1
fi
if [[ "$SIGNED_OK" == "1" && "$SPCTL_OK" == "1" ]]; then
  info "Aorta.app passed codesign verification and Gatekeeper assessment."
else
  info "Note: Aorta.app is not notarized or did not pass Gatekeeper assessment (codesign=$SIGNED_OK, spctl=$SPCTL_OK). Quarantine was left intact and Gatekeeper was not bypassed. On first launch, macOS may warn; to allow it after verifying the checksum, open System Settings -> Privacy & Security -> Open Anyway."
fi

ensure_mac_cli_link "$DEST_APP/Contents/MacOS/$EXEC_NAME"

info "Done! Launch Aorta from Applications or run: open -a \"$DEST_APP\""
