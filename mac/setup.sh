#!/bin/bash
# Local, source-only install. Never changes the system Blood toolchain.
set -euo pipefail
cd "$(dirname "$0")/.."
fail() { printf 'Aorta: %s\n' "$*" >&2; exit 1; }
[[ $(uname -sm) == "Darwin arm64" ]] || fail "Use an Apple silicon Mac in a native Terminal."
[[ $(sw_vers -productVersion | cut -d. -f1) -ge 15 ]] || fail "macOS 15 or later is required."
xcrun --find clang >/dev/null 2>&1 || fail "Run xcode-select --install, then retry."
dest=/Applications
[[ -w "$dest" ]] || dest="$HOME/Applications"
app="$dest/Aorta.app"
cli="$HOME/.local/bin/aorta"
[[ ! -e "$app" && ! -L "$app" ]] || fail "Quit Aorta and move $app aside before reinstalling."
if [[ -e "$cli" || -L "$cli" ]]; then
    [[ -L "$cli" && $(readlink "$cli") == "$app/Contents/MacOS/aorta" ]] || fail "$cli already exists. Move it aside first."
fi
mkdir -p .blood "$dest" "$HOME/.local/bin"
tmp=$(mktemp -d "$PWD/.blood/setup.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
if [[ -z ${BLOOD:-} ]]; then
    for compiler in "$HOME/.blood/toolchains/v0.0.23/blood" "$(command -v blood || true)"; do
        if [[ -x "$compiler" && $("$compiler" --version) == "blood 0.0.23 "* ]]; then
            BLOOD=$compiler
            break
        fi
    done
fi
if [[ -z ${BLOOD:-} ]]; then
    echo 'Downloading Blood 0.0.23 for this build (130 MB)…'
    curl -fsSL --retry 2 https://github.com/anomalyco/blood/releases/download/v0.0.23/blood-0.0.23-macos-arm64.tar.gz -o "$tmp/compiler.tar.gz"
    (cd "$tmp" && echo 'f211878a859e2c230a952092a10b07979783afc18d68ab321f4ea927c3e34355  compiler.tar.gz' | shasum -a 256 -c -)
    tar -xzf "$tmp/compiler.tar.gz" -C "$tmp"
    BLOOD="$tmp/blood"
fi
export BLOOD AORTA_LOCAL_APP_ONLY=1
unset AORTA_SIGN_APP AORTA_SIGN_INSTALLER AORTA_NOTARY_PROFILE
bash mac/build-dmg.sh
stage=$(mktemp -d "$dest/.aorta-install.XXXXXXXX")
trap 'rm -rf "$tmp" "$stage"' EXIT
ditto .blood/macos-arm64/stage/Aorta.app "$stage/Aorta.app"
codesign --verify --deep --strict "$stage/Aorta.app"
"$stage/Aorta.app/Contents/MacOS/aorta" --version
mv -n "$stage/Aorta.app" "$app"
[[ ! -d "$stage/Aorta.app" ]] || fail "Destination changed during installation."
if [[ ! -L "$cli" ]]; then ln -s "$app/Contents/MacOS/aorta" "$cli"; fi
echo "Installed $app. Open it in Finder or run: open \"$app\""
case ":$PATH:" in
    *":$HOME/.local/bin:"*) echo 'Open a project with: aorta .' ;;
    *) echo 'For the aorta command, add this to your shell profile: export PATH="$HOME/.local/bin:$PATH"' ;;
esac
