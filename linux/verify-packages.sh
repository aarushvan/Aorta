#!/usr/bin/env bash
set -euo pipefail

# Verify that Linux packages bundle libwgpu_native.so, link with $ORIGIN, and
# actually load from the bundle. Intended for a Linux host; does not need root.

# shellcheck source=linux/package-common.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/package-common.sh"

usage() {
    cat <<'USAGE'
Usage: linux/verify-packages.sh [--version VERSION] [--arch x86_64|aarch64]
                               [--dist-dir DIR] [--require-appimage] [--help]

Extracts and smoke-tests the AppImage, portable tarball, and .deb produced by
linux/build-appimage.sh and linux/build-deb.sh. Fails unless each bundle
contains libwgpu_native.so next to aorta, aorta has an $ORIGIN RPATH/RUNPATH
(and no /usr/local/lib entry), ldd resolves the bundled library without
missing dependencies, and --version/--doctor succeed without LD_LIBRARY_PATH.
USAGE
}

linux_package_defaults
require_appimage=0
while [[ $# -gt 0 ]]; do
    case "$1" in
        --version|--arch|--dist-dir)
            [[ $# -ge 2 && -n "$2" && "$2" != --* ]] || die "$1 requires a value"
            case "$1" in
                --version) version="$2" ;;
                --arch) arch="$2" ;;
                --dist-dir) dist_dir="$2" ;;
            esac
            shift 2
            ;;
        --require-appimage) require_appimage=1; shift ;;
        -h|--help) usage; exit 0 ;;
        *) die "unknown option '$1'; see --help" ;;
    esac
done

validate_target
[[ "$(uname -s)" == Linux ]] || die "a Linux host is required"
for tool in readelf ldd dpkg-deb tar gzip realpath; do require_tool "$tool"; done

out_dir="$(realpath -- "$dist_dir/linux-$arch")"
appimage="$out_dir/Aorta-$version-$arch.AppImage"
tarball="$out_dir/Aorta-$version-linux-$arch.tar.gz"
deb="$out_dir/aorta_${version}_${deb_arch}.deb"
expected="Aorta $version"
work="$(mktemp -d "${TMPDIR:-/tmp}/aorta-verify.XXXXXX")"
trap 'rm -rf -- "$work"' EXIT

verify_runtime_dir() {
    local label="$1" dir="$2" bin lib dynamic missing resolved
    bin="$dir/aorta"
    lib="$dir/libwgpu_native.so"
    [[ -x "$bin" ]] || die "$label: missing executable at '$bin'"
    [[ -f "$lib" && -s "$lib" ]] || die "$label: libwgpu_native.so is not bundled next to aorta"
    check_elf "$bin"
    check_elf "$lib" 0
    check_origin_runpath "$bin"

    dynamic="$(LC_ALL=C readelf -d -- "$bin")"
    grep -Fq '(NEEDED)' <<<"$dynamic" && grep -Fq '[libwgpu_native.so]' <<<"$dynamic" ||
        die "$label: aorta is not linked against libwgpu_native.so"

    local ldd_out
    ldd_out="$(env -u LD_LIBRARY_PATH LC_ALL=C ldd -- "$bin" 2>&1)" ||
        die "$label: ldd failed: $ldd_out"
    if grep -Fq 'not found' <<<"$ldd_out"; then
        printf '%s\n' "$ldd_out" >&2
        die "$label: ldd reported missing shared libraries"
    fi
    resolved="$(awk '/libwgpu_native[.]so/ { print $3; exit }' <<<"$ldd_out")"
    [[ -n "$resolved" ]] || { printf '%s\n' "$ldd_out" >&2; die "$label: ldd did not resolve libwgpu_native.so"; }
    [[ "$(realpath -- "$resolved")" == "$(realpath -- "$lib")" ]] ||
        die "$label: ldd resolved libwgpu_native.so from '$resolved' instead of the bundled '$lib'"

    local ver doctor="$work/doctor.txt"
    ver="$(env -u LD_LIBRARY_PATH "$bin" --version)"
    [[ "$ver" == "$expected" ]] || die "$label: expected --version '$expected', got '$ver'"
    env -u LD_LIBRARY_PATH "$bin" --doctor > "$doctor"
    grep -Fq "$expected" "$doctor" || die "$label: --doctor output missing '$expected'"
    echo "$label: OK (bundled $(basename -- "$lib"), RUNPATH \$ORIGIN, ldd clean, --doctor passes)"
}

found=0

if [[ -f "$appimage" ]]; then
    found=1
    mkdir -p "$work/appimage"
    (
        cd -- "$work/appimage"
        "$appimage" --appimage-extract >/dev/null
    )
    verify_runtime_dir "AppImage" "$work/appimage/squashfs-root/usr/lib/aorta"
elif (( require_appimage )); then
    die "AppImage was required but '$appimage' was not produced"
else
    echo "AppImage not present; skipping"
fi

if [[ -f "$tarball" ]]; then
    found=1
    mkdir -p "$work/tarball"
    tar -xzf "$tarball" -C "$work/tarball"
    verify_runtime_dir "portable tarball" "$work/tarball"
else
    die "portable tarball not found: '$tarball'"
fi

if [[ -f "$deb" ]]; then
    found=1
    mkdir -p "$work/deb"
    dpkg-deb -x "$deb" "$work/deb"
    [[ -L "$work/deb/usr/bin/aorta" ]] || die "deb: /usr/bin/aorta is not a symlink"
    verify_runtime_dir ".deb" "$work/deb/usr/lib/aorta"
else
    die "deb not found: '$deb'"
fi

(( found )) || die "no packages found under '$out_dir'"
echo "All Linux package bundle checks passed."
