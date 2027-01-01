#!/usr/bin/env bash
set -euo pipefail

# shellcheck source=linux/package-common.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/../package-common.sh"

usage() {
    cat <<'EOF'
Usage: linux/rpm/build-rpm.sh --binary PATH [--arch x86_64|aarch64] [--version VERSION]
                             [--dist-dir DIR] [--help]

Package a prebuilt Linux Aorta executable as an RPM package with desktop
integration. The default target is the host architecture and the version comes
from package.blood. Outputs and their .sha256 files go to <dist-dir>/linux-<arch>
(default: dist/).

The staged payload matches linux/build-deb.sh: /usr/lib/aorta (aorta,
libwgpu_native.so, icon fonts, licenses), /usr/bin/aorta symlink, desktop entry,
AppStream metadata, and hicolor icons. rpmbuild is invoked with the repo's
linux/rpm/aorta.spec and dist neutralized, so the artifact is always named
aorta-<version>-1.<arch>.rpm.

Environment:
  AORTA_DIST_ROOT   Override the default dist directory.
  AORTA_WGPU_LIB    Path to libwgpu_native.so to bundle (default: next to
                    --binary, then /usr/local/lib/libwgpu_native.so).
  SOURCE_DATE_EPOCH  Timestamp inside the package, in seconds (default: 0).
EOF
}

linux_package_defaults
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
        -h|--help) usage; exit 0 ;;
        *) die "unknown option '$1'; see --help" ;;
    esac
done

validate_target
[[ "$(uname -s)" == Linux ]] || die "a Linux packaging host is required"
[[ -n "$binary" ]] || die "--binary is required; see --help"
# RPM versions may not contain '-' (Debian revisions do); keep packaging strict.
[[ "$version" =~ ^[0-9][0-9A-Za-z.+~]*$ ]] ||
    die "invalid RPM version '$version'; RPM versions allow letters, digits, '.', '+', and '~'"
for tool in rpmbuild rpm readelf sha256sum tar gzip; do require_tool "$tool"; done
check_elf "$binary"
check_origin_runpath "$binary"

out_dir="$dist_dir/linux-$arch"
mkdir -p -- "$out_dir"
stage="$(mktemp -d "$out_dir/.rpm.XXXXXX")"
trap 'rm -rf -- "${stage:-}"' EXIT
pkgroot="$stage/pkgroot"
top="$stage/rpmbuild"
mkdir -p -- "$top/BUILD" "$top/BUILDROOT" "$top/RPMS" "$top/SOURCES" "$top/SPECS" "$top/SRPMS"

stage_runtime "$pkgroot/usr/lib/aorta"
stage_desktop "$pkgroot/usr/share"
install -d -m 755 "$pkgroot/usr/bin" "$pkgroot/usr/share/doc/aorta"
ln -s ../lib/aorta/aorta "$pkgroot/usr/bin/aorta"
{
    printf 'Aorta is available under either the MIT or Apache-2.0 license.\n'
    printf 'See /usr/lib/aorta/licenses for third-party notices and font licenses.\n\n'
    cat -- "$REPO_ROOT"/{LICENSE-MIT,LICENSE-APACHE}
} > "$pkgroot/usr/share/doc/aorta/copyright"
chmod 644 "$pkgroot/usr/share/doc/aorta/copyright"

# Deterministic payload: fixed ownership, mtimes, and ordering.
find "$pkgroot" -exec touch -h -d "@$SOURCE_DATE_EPOCH" {} +

source_archive="$top/SOURCES/aorta-${version}-${arch}-root.tar.gz"
tar --sort=name --format=gnu --mtime="@$SOURCE_DATE_EPOCH" --owner=0 --group=0 --numeric-owner \
    -C "$pkgroot" -cf - . | gzip -n > "$source_archive"

rpmbuild -bb \
    --define "_topdir $top" \
    --define "aorta_version $version" \
    --define "aorta_rpm_arch $arch" \
    --define "dist %{nil}" \
    --define "_buildhost reproducible" \
    --define "use_source_date_epoch_as_buildtime 1" \
    "$LINUX_DIR/rpm/aorta.spec"

shopt -s nullglob
rpms=("$top"/RPMS/*/*.rpm)
(( ${#rpms[@]} == 1 )) || die "expected exactly one RPM under '$top/RPMS', found ${#rpms[@]}"
rpm_file="${rpms[0]}"
artifact="$(basename -- "$rpm_file")"

rpm_arch="$(rpm -qp --qf '%{ARCH}' "$rpm_file")"
[[ "$rpm_arch" == "$arch" ]] ||
    die "built RPM architecture '$rpm_arch' does not match requested '$arch'"
rpm_version="$(rpm -qp --qf '%{VERSION}' "$rpm_file")"
[[ "$rpm_version" == "$version" ]] ||
    die "built RPM version '$rpm_version' does not match requested '$version'"

mv -f -- "$rpm_file" "$stage/$artifact"
write_artifact "$artifact"
