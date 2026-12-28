# Linux packaging

The Linux recipes package a prebuilt Aorta executable for `x86_64` or `aarch64`. The native Linux
UI backend and public Linux assets are still pending.
The checkout currently includes the [Windows](../pkg/ui/win/) and [macOS](../pkg/ui/mac/) UI backends.

| Format | Build entry point | Output |
| --- | --- | --- |
| AppImage and portable tarball | [`linux/build-appimage.sh`](../linux/build-appimage.sh) | `Aorta-<version>-<arch>.AppImage` and `Aorta-<version>-linux-<arch>.tar.gz` |
| Debian package | [`linux/build-deb.sh`](../linux/build-deb.sh) | `aorta_<version>_<deb-arch>.deb`, where `<deb-arch>` is `amd64` or `arm64` |
| Nix binary package | [`flake.nix`](../flake.nix) | `lib.mkAorta { system, binary, runtimeLibs ? [ ] }` |

Run the shell builders on Linux. Both accept `--binary PATH`, `--arch`, `--version`, and
`--dist-dir`. They verify the executable's ELF architecture and emit per-artifact SHA-256 files
under `dist/linux-<arch>/` by default. The AppImage builder requires a local Type 2 runtime
(`APPIMAGE_RUNTIME`) and supports `--dry-run` for previewing output paths.

The AppImage and DEB recipes share the [desktop entry](../linux/aorta.desktop),
[AppStream metadata](../linux/io.github.aarushvan.Aorta.metainfo.xml), and
[Aorta artwork](../brand/README.md). The Linux installer selects an AppImage or portable tarball
from the requested release when a matching asset and release checksum are available.
