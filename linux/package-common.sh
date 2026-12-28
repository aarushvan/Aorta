#!/usr/bin/env bash
# Shared staging for the Linux package builders. Source from Bash.

LINUX_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "$LINUX_DIR")"
APP_ID=io.github.aarushvan.Aorta

die() { printf '%s: %s\n' "${0##*/}" "$*" >&2; exit 1; }

require_tool() {
    command -v "$1" >/dev/null || die "required tool '$1' was not found"
}

linux_package_defaults() {
    export LC_ALL=C TZ=UTC
    umask 022
    version="$(awk -F '"' '/^[[:space:]]*version:[[:space:]]*"/ {print $2; exit}' "$REPO_ROOT/package.blood")"
    arch="$(uname -m)"
    if [[ "$arch" == arm64 ]]; then arch=aarch64; fi
    dist_dir="${AORTA_DIST_ROOT:-$REPO_ROOT/dist}"
    binary=""
    wgpu_lib="${AORTA_WGPU_LIB:-}"
    export SOURCE_DATE_EPOCH="${SOURCE_DATE_EPOCH:-0}"
}

validate_target() {
    case "$arch" in
        x86_64) deb_arch=amd64; elf_machine='Advanced Micro Devices X86-64' ;;
        aarch64) deb_arch=arm64; elf_machine=AArch64 ;;
        *) die "unsupported target '$arch'; set --arch x86_64 or --arch aarch64" ;;
    esac
    [[ "$version" =~ ^[0-9][0-9A-Za-z.+~-]*$ ]] || die "invalid version '$version'"
    [[ "$SOURCE_DATE_EPOCH" =~ ^[0-9]+$ ]] || die "SOURCE_DATE_EPOCH must be a nonnegative Unix timestamp"
}

check_elf() {
    local file="$1" require_exec="${2:-1}" header type
    if (( require_exec )); then
        [[ -f "$file" && -s "$file" && -x "$file" ]] || die "expected a nonempty executable at '$file'"
    else
        [[ -f "$file" && -s "$file" ]] || die "expected a nonempty file at '$file'"
    fi
    header="$(LC_ALL=C readelf -h -- "$file" 2>/dev/null)" || die "'$file' is not an ELF executable"
    type="$(awk '/^[[:space:]]*Type:/ {print $2; exit}' <<<"$header")"
    [[ "$type" == EXEC || "$type" == DYN ]] || die "'$file' is not an ELF executable (type '$type')"
    [[ "$header" == *'Class:'*'ELF64'* && "$header" == *"Machine:"*"$elf_machine"* ]] ||
        die "'$file' does not match target $arch"
}

resolve_wgpu_lib() {
    local candidate
    if [[ -n "$wgpu_lib" ]]; then
        [[ -f "$wgpu_lib" && -s "$wgpu_lib" ]] ||
            die "AORTA_WGPU_LIB does not point to a nonempty file: '$wgpu_lib'"
        return
    fi
    for candidate in "$(dirname -- "$binary")/libwgpu_native.so" /usr/local/lib/libwgpu_native.so; do
        if [[ -f "$candidate" && -s "$candidate" ]]; then
            wgpu_lib="$candidate"
            return
        fi
    done
    die "libwgpu_native.so not found next to '$binary' or in /usr/local/lib; set AORTA_WGPU_LIB=/path/to/libwgpu_native.so"
}

check_origin_runpath() {
    local file="$1" dynamic runpath
    dynamic="$(LC_ALL=C readelf -d -- "$file" 2>/dev/null)" || die "could not read dynamic section of '$file'"
    runpath="$(awk '/\((RPATH|RUNPATH)\)/ { sub(/^.*\[/, ""); sub(/\].*$/, ""); print; exit }' <<<"$dynamic")"
    [[ "$runpath" == '$ORIGIN' ]] ||
        die "'$file' RPATH/RUNPATH is not literally \$ORIGIN (found: ${runpath:-none}); rebuild with -Wl,-rpath,'$ORIGIN'"
    [[ "$runpath" != *'/usr/local/lib'* ]] ||
        die "'$file' still searches /usr/local/lib via RPATH/RUNPATH: $runpath"
}

write_runtime_tarball() {
    local output="$1" runtime_dir="$2"
    tar --sort=name --format=gnu --mtime="@$SOURCE_DATE_EPOCH" --owner=0 --group=0 --numeric-owner \
        -C "$runtime_dir" -cf - aorta libwgpu_native.so codicon.ttf seti.ttf licenses | gzip -n > "$output"
}

stage_runtime() {
    local dest="$1" font_dir="$REPO_ROOT/mods/icons/assets"
    resolve_wgpu_lib
    check_elf "$wgpu_lib" 0
    install -d -m 755 "$dest" "$dest/licenses"
    install -m 755 "$binary" "$dest/aorta"
    install -m 755 "$wgpu_lib" "$dest/libwgpu_native.so"
    install -m 644 "$font_dir"/{codicon,seti}.ttf "$dest/"
    install -m 644 "$font_dir"/licenses/*.txt "$dest/licenses/"
    install -m 644 "$REPO_ROOT"/{LICENSE-MIT,LICENSE-APACHE,THIRD-PARTY-NOTICES.md,CODE-OSS-NOTICES.md} "$dest/licenses/"
}

stage_desktop() {
    local share="$1" size
    install -d -m 755 "$share/applications" "$share/metainfo" "$share/icons/hicolor/scalable/apps"
    install -m 644 "$LINUX_DIR/aorta.desktop" "$share/applications/$APP_ID.desktop"
    install -m 644 "$LINUX_DIR/$APP_ID.metainfo.xml" "$share/metainfo/"
    install -m 644 "$REPO_ROOT/brand/aorta.svg" "$share/icons/hicolor/scalable/apps/aorta.svg"
    for size in 16 32 48 64 128 256 512 1024; do
        install -d -m 755 "$share/icons/hicolor/${size}x${size}/apps"
        install -m 644 "$REPO_ROOT/brand/aorta-$size.png" "$share/icons/hicolor/${size}x${size}/apps/aorta.png"
    done
}

write_artifact() {
    local name="$1"
    (cd -- "$stage" && sha256sum -- "$name" > "$name.sha256")
    mv -fT -- "$stage/$name" "$out_dir/$name"
    mv -fT -- "$stage/$name.sha256" "$out_dir/$name.sha256"
    cat -- "$out_dir/$name.sha256"
}
