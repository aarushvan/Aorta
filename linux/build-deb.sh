#!/usr/bin/env bash
set -euo pipefail

# shellcheck source=linux/package-common.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/package-common.sh"

usage() {
    cat <<'EOF'
Usage: linux/build-deb.sh --binary PATH [--arch x86_64|aarch64] [--version VERSION]
                         [--dist-dir DIR] [--depends RELATIONSHIPS]
                         [--recommends RELATIONSHIPS] [--help]

Package a prebuilt Linux Aorta executable as a Debian package with desktop integration.
The default target is the host architecture and the version comes from package.blood.
Outputs and their .sha256 files go to <dist-dir>/linux-<arch> (default: dist/).

  --depends       Override the hard Depends field (default: libc6, libgcc-s1).
  --recommends    Override the Recommends field (default: desktop, GPU, text and
                  dbus runtime libraries that the editor loads when present).
  -h, --help      Show this help.

Environment:
  AORTA_DIST_ROOT   Override the default dist directory.
  AORTA_WGPU_LIB    Path to libwgpu_native.so to bundle (default: next to
                    --binary, then /usr/local/lib/libwgpu_native.so).
  SOURCE_DATE_EPOCH  Timestamp inside the package, in seconds (default: 0).
EOF
}

linux_package_defaults
depends='libc6, libgcc-s1'
recommends='libwayland-client0, libxkbcommon0, libxcb1, libxcb-randr0, libharfbuzz0b, libfontconfig1, libfreetype6, libdbus-1-3, libvulkan1, mesa-vulkan-drivers, fonts-dejavu-core'
while [[ $# -gt 0 ]]; do
    case "$1" in
        --binary|--arch|--version|--dist-dir|--depends|--recommends)
            [[ $# -ge 2 && -n "$2" && "$2" != --* ]] || die "$1 requires a value"
            case "$1" in
                --binary) binary="$2" ;;
                --arch) arch="$2" ;;
                --version) version="$2" ;;
                --dist-dir) dist_dir="$2" ;;
                --depends) depends="$2" ;;
                --recommends) recommends="$2" ;;
            esac
            shift 2
            ;;
        -h|--help) usage; exit 0 ;;
        *) die "unknown option '$1'; see --help" ;;
    esac
done

validate_target
[[ "$(uname -s)" == Linux ]] || die "a Linux packaging host is required"
[[ -n "$binary" ]] || die "--binary is required; see --help"
[[ "$depends" != *$'\n'* && "$depends" != *$'\r'* && "$depends" != *$'\t'* ]] ||
    die "--depends must be a single line without tabs"
[[ "$recommends" != *$'\n'* && "$recommends" != *$'\r'* && "$recommends" != *$'\t'* ]] ||
    die "--recommends must be a single line without tabs"
for tool in dpkg dpkg-deb readelf sha256sum; do require_tool "$tool"; done
dpkg --validate-version -- "$version" >/dev/null 2>&1 || die "invalid Debian version '$version'"
check_elf "$binary"
check_origin_runpath "$binary"

out_dir="$dist_dir/linux-$arch"
mkdir -p -- "$out_dir"
stage="$(mktemp -d "$out_dir/.deb.XXXXXX")"
trap 'rm -rf -- "${stage:-}"' EXIT
pkgroot="$stage/pkg"
stage_runtime "$pkgroot/usr/lib/aorta"
stage_desktop "$pkgroot/usr/share"
install -d -m 755 "$pkgroot/usr/bin" "$pkgroot/usr/share/doc/aorta" "$pkgroot/DEBIAN"
ln -s ../lib/aorta/aorta "$pkgroot/usr/bin/aorta"
{
    printf 'Aorta is available under either the MIT or Apache-2.0 license.\n'
    printf 'See /usr/lib/aorta/licenses for third-party notices and font licenses.\n\n'
    cat -- "$REPO_ROOT"/{LICENSE-MIT,LICENSE-APACHE}
} > "$pkgroot/usr/share/doc/aorta/copyright"

# Use apparent file sizes so the metadata is independent of the staging filesystem's block size.
installed_bytes="$(find "$pkgroot/usr" -type f -printf '%s\n' | awk '{total += $1} END {print total}')"

cat > "$pkgroot/DEBIAN/postinst" <<'EOF'
#!/bin/sh
set -e
if command -v update-desktop-database >/dev/null 2>&1 && [ -d /usr/share/applications ]; then
    update-desktop-database -q /usr/share/applications || true
fi
if command -v gtk-update-icon-cache >/dev/null 2>&1 && [ -d /usr/share/icons/hicolor ]; then
    gtk-update-icon-cache -q -t /usr/share/icons/hicolor || true
fi
exit 0
EOF
cat > "$pkgroot/DEBIAN/postrm" <<'EOF'
#!/bin/sh
set -e
if command -v update-desktop-database >/dev/null 2>&1 && [ -d /usr/share/applications ]; then
    update-desktop-database -q /usr/share/applications || true
fi
if command -v gtk-update-icon-cache >/dev/null 2>&1 && [ -d /usr/share/icons/hicolor ]; then
    gtk-update-icon-cache -q -t /usr/share/icons/hicolor || true
fi
exit 0
EOF
chmod 755 "$pkgroot/DEBIAN/postinst" "$pkgroot/DEBIAN/postrm"

cat > "$pkgroot/DEBIAN/control" <<EOF
Package: aorta
Version: $version
Architecture: $deb_arch
Section: editors
Priority: optional
Maintainer: Aorta Contributors <aarushvan@users.noreply.github.com>
Installed-Size: $(( (installed_bytes + 1023) / 1024 ))
Depends: $depends
Recommends: $recommends
Homepage: https://github.com/aarushvan/Aorta
Description: Native code editor written in Blood
 Edit source files, browse project folders, and run commands in the
 integrated terminal.
EOF
find "$pkgroot" -exec touch -h -d "@$SOURCE_DATE_EPOCH" {} +

artifact="aorta_${version}_${deb_arch}.deb"
dpkg-deb --root-owner-group -Zxz -z6 --threads-max=1 --build "$pkgroot" "$stage/$artifact"
write_artifact "$artifact"
