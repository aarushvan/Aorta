#!/usr/bin/env bash
set -euo pipefail

# shellcheck source=linux/package-common.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/package-common.sh"

usage() {
    cat <<'EOF'
Usage: linux/build-appimage.sh --binary PATH [--arch x86_64|aarch64] [--version VERSION]
                              [--dist-dir DIR] [--dry-run] [--help]

Package a prebuilt Linux Aorta executable as an AppImage and a portable .tar.gz.
The default target is the host architecture and the version comes from package.blood.
Outputs and their .sha256 files go to <dist-dir>/linux-<arch> (default: dist/).

Environment:
  APPIMAGETOOL       Maintained AppImage/appimagetool executable (default: appimagetool).
  APPIMAGE_RUNTIME   Required path to a local Type 2 runtime for the target architecture.
  AORTA_DIST_ROOT   Override the default dist directory.
  AORTA_WGPU_LIB    Path to libwgpu_native.so to bundle (default: next to
                    --binary, then /usr/local/lib/libwgpu_native.so).
  SOURCE_DATE_EPOCH  Timestamp inside the artifacts, in seconds (default: 0).

  --dry-run          Show output paths without requiring the binary or packaging tools.
  -h, --help         Show this help.
EOF
}

linux_package_defaults
dry_run=0
while [[ $# -gt 0 ]]; do
    case "$1" in
        --binary|--arch|--version|--dist-dir)
            [[ $# -ge 2 && -n "$2" && "$2" != --* ]] || die "$1 requires a value"
            case "$1" in
                --binary) binary="$2" ;;
                --arch) arch="$2" ;;
                --version) version="$2" ;;
                --dist-dir) dist_dir="$2" ;;
            esac
            shift 2
            ;;
        --dry-run) dry_run=1; shift ;;
        -h|--help) usage; exit 0 ;;
        *) die "unknown option '$1'; see --help" ;;
    esac
done

validate_target
out_dir="$dist_dir/linux-$arch"
appimage="Aorta-$version-$arch.AppImage"
tarball="Aorta-$version-linux-$arch.tar.gz"
if (( dry_run )); then
    printf 'Prebuilt Linux executable: %s\nAppImage: %s/%s\nPortable tarball: %s/%s\n' \
        "${binary:-<set --binary>}" "$out_dir" "$appimage" "$out_dir" "$tarball"
    exit 0
fi

[[ "$(uname -s)" == Linux ]] || die "a Linux packaging host is required"
[[ -n "$binary" ]] || die "--binary is required; see --help"
[[ -n "${APPIMAGE_RUNTIME:-}" ]] || die "set APPIMAGE_RUNTIME to a local Type 2 AppImage runtime for $arch"
appimagetool="${APPIMAGETOOL:-appimagetool}"
for tool in "$appimagetool" appstreamcli desktop-file-validate readelf sha256sum tar gzip; do
    require_tool "$tool"
done
check_elf "$binary"
check_origin_runpath "$binary"
check_elf "$APPIMAGE_RUNTIME" 0
[[ "$(od -An -tx1 -j8 -N3 -- "$APPIMAGE_RUNTIME" | tr -d '[:space:]')" == 414902 ]] ||
    die "APPIMAGE_RUNTIME is not a Type 2 AppImage runtime"
appimagetool="$(realpath -- "$(command -v -- "$appimagetool")")"
runtime="$(realpath -- "$APPIMAGE_RUNTIME")"

mkdir -p -- "$out_dir"
stage="$(mktemp -d "$out_dir/.appimage.XXXXXX")"
trap 'rm -rf -- "${stage:-}"' EXIT
appdir="$stage/Aorta.AppDir"
stage_runtime "$appdir/usr/lib/aorta"
stage_desktop "$appdir/usr/share"
ln -s "usr/share/applications/$APP_ID.desktop" "$appdir/$APP_ID.desktop"
ln -s "usr/share/icons/hicolor/1024x1024/apps/aorta.png" "$appdir/aorta.png"
ln -s aorta.png "$appdir/.DirIcon"
cat > "$appdir/AppRun" <<'EOF'
#!/bin/sh
set -eu
appdir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
exec "$appdir/usr/lib/aorta/aorta" "$@"
EOF
chmod 0755 "$appdir/AppRun"
find "$appdir" -exec touch -h -d "@$SOURCE_DATE_EPOCH" {} +

desktop-file-validate "$appdir/$APP_ID.desktop"
# appimagetool looks for the legacy .appdata.xml suffix. Validate our .metainfo.xml directly,
# using the same validator invocation as CI.
appstreamcli validate --no-net "$appdir/usr/share/metainfo/$APP_ID.metainfo.xml"
(
    cd -- "$stage"
    ARCH="$arch" APPIMAGE_EXTRACT_AND_RUN=1 "$appimagetool" \
        --no-appstream --runtime-file "$runtime" Aorta.AppDir "$appimage"
)
check_elf "$stage/$appimage"
write_runtime_tarball "$stage/$tarball" "$appdir/usr/lib/aorta"

write_artifact "$appimage"
write_artifact "$tarball"
