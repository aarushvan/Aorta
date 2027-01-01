# Aorta packaging and signing

This page is the single map of every Aorta release target: which script or workflow builds it,
what the artifact is called, and what is required to enable code signing and notarization.
The current version is read from [`package.blood`](../package.blood) (currently `0.1.7`); every
script below takes `--version`/reads that file, and package formats add their own revision suffix.

Related runbooks: [`RELEASING.md`](RELEASING.md) (release checklist), [`LINUX-PACKAGING.md`](LINUX-PACKAGING.md)
(original Linux recipe notes), [`mac/PACKAGING.md`](../mac/PACKAGING.md) and [`mac/SIGNING.md`](../mac/SIGNING.md),
[`windows/SIGNING.md`](../windows/SIGNING.md), and [`RELEASE-ROADMAP.md`](RELEASE-ROADMAP.md).

---

## 1. Release target matrix

Replace `<version>` with the `package.blood` version (`0.1.7`). Paths are relative to the
repository root unless shown otherwise.

### Windows x64

| Format | Artifact | Built by | Signing status |
| --- | --- | --- | --- |
| Portable app | `dist/windows-x64/Aorta.exe` | [`windows/Build-Release.ps1`](../windows/Build-Release.ps1) | Unsigned by default |
| Portable ZIP | `dist/Aorta-<version>-windows-x64.zip` | [`windows/Build-Release.ps1`](../windows/Build-Release.ps1) | Unsigned by default; optional SignPath signing |
| Inno Setup installer | `dist/installer/Aorta-Setup-<version>-x64.exe` | [`windows/Build-Release.ps1`](../windows/Build-Release.ps1) (needs Inno Setup 6.3+) | Unsigned by default; optional SignPath signing (generated uninstaller stays unsigned) |

- **Signing workflow:** [`.github/workflows/signpath.yml`](../.github/workflows/signpath.yml) —
  *Sign Windows release with SignPath (manual approval)*. `workflow_dispatch` only, default branch
  (`main`) only, published release tag input, runs on `windows-2025`.
- **What it produces:** a workflow artifact `aorta-windows-signed-<tag>` (14-day retention) with the
  signed portable ZIP, signed setup, `PROVENANCE.txt`, `build-info.txt`, and `SHA256SUMS.txt`.
  It never creates, edits, or publishes a GitHub Release. See [`windows/SIGNING.md`](../windows/SIGNING.md).

### macOS

| Target | Format | Artifact | Built by | Signing / notarization status |
| --- | --- | --- | --- | --- |
| macOS 15+ arm64 (Apple silicon) | DMG, public | `dist/macos-arm64/Aorta-<version>-macos-arm64.dmg` | [`mac/build-dmg.sh`](../mac/build-dmg.sh) with `AORTA_SIGN_APP` + `AORTA_NOTARY_PROFILE` | Developer ID signed, notarized, stapled |
| macOS 15+ arm64 (Apple silicon) | DMG, ad-hoc preview | `dist/macos-arm64/unsigned/Aorta-<version>-macos-arm64-unsigned.dmg` | [`mac/build-dmg.sh`](../mac/build-dmg.sh) with no signing variables | Ad-hoc signed only; not notarized; excluded from the default public release |
| macOS 15+ arm64 + Intel x86_64 (Universal 2) | DMG, public | `dist/macos-universal/Aorta-<version>-macos-universal.dmg` | `AORTA_DMG_UNIVERSAL=1 bash mac/build-dmg.sh` with signing variables | Same Developer ID + notarize + staple path inside `build-dmg.sh`; not yet wired into `notarize.yml` |
| macOS 15+ arm64 + Intel x86_64 (Universal 2) | DMG, ad-hoc preview | `dist/macos-universal/unsigned/Aorta-<version>-macos-universal-unsigned.dmg` | `AORTA_DMG_UNIVERSAL=1 bash mac/build-dmg.sh` (no signing variables) | Ad-hoc signed only; verified on `macos-15` and `macos-15-intel` by [`intel-test.yml`](../.github/workflows/intel-test.yml) |

- **Notarization workflow:** [`.github/workflows/notarize.yml`](../.github/workflows/notarize.yml) —
  *Sign and notarize macOS release*. `workflow_dispatch` only, default branch (`main`) only,
  published release tag input, runs on `macos-15`, environment `macos-release`.
- **What it produces:** workflow artifact `aorta-macos-signed-<tag>` (14-day retention) containing
  `Aorta-<version>-macos-arm64.dmg`, `SHA256SUMS.txt`, and `build-info.txt`. It re-verifies the
  stapled DMG and the enclosed `Aorta.app`, never publishes, and does not create or edit a GitHub
  Release. See [`mac/SIGNING.md`](../mac/SIGNING.md).
- **Intel x86_64:** Intel support ships as the Universal 2 DMG (`AORTA_DMG_UNIVERSAL=1`), which
  embeds both `arm64` and `x86_64` slices of `Contents/MacOS/aorta`. [`intel-test.yml`](../.github/workflows/intel-test.yml)
  builds that unsigned DMG on `macos-15` and smoke-tests it natively on `macos-15-intel`.
  `notarize.yml` currently signs and verifies only `dist/macos-arm64/Aorta-<version>-macos-arm64.dmg`;
  to notarize the Universal DMG in CI the workflow needs an additional universal/arch input, which
  is a follow-up workflow change. Locally, a signed and notarized Universal DMG can be produced
  with the same credentials using `AORTA_DMG_UNIVERSAL=1 AORTA_SIGN_APP=... AORTA_NOTARY_PROFILE=... bash mac/build-dmg.sh`.

### Linux x86_64

| Format | Artifact (under `dist/linux-x86_64/`) | Built by | Status |
| --- | --- | --- | --- |
| AppImage | `Aorta-<version>-x86_64.AppImage` | [`linux/build-appimage.sh`](../linux/build-appimage.sh) via [`linux.yml`](../.github/workflows/linux.yml) | Unsigned |
| Portable tarball | `Aorta-<version>-linux-x86_64.tar.gz` | [`linux/build-appimage.sh`](../linux/build-appimage.sh), or the `linux.yml` fallback when AppImage tooling is unavailable | Unsigned |
| Debian package | `aorta_<version>_amd64.deb` | [`linux/build-deb.sh`](../linux/build-deb.sh) via [`linux.yml`](../.github/workflows/linux.yml) | Unsigned |
| RPM package | `aorta-<version>-1.x86_64.rpm` | [`linux/rpm/build-rpm.sh`](../linux/rpm/build-rpm.sh) + [`linux/rpm/aorta.spec`](../linux/rpm/aorta.spec) | Unsigned; run manually on Linux (not yet a step in `linux.yml`) |
| Arch Linux package | `aorta-<version>-1-x86_64.pkg.tar.zst` (from `linux/arch/`) | [`linux/arch/PKGBUILD`](../linux/arch/PKGBUILD) | Unsigned; binary repack of the published portable tarball |
| Flatpak | `tech.aarush.Aorta` (built by `flatpak-builder` from `linux/flatpak/`) | [`linux/flatpak/tech.aarush.Aorta.yml`](../linux/flatpak/tech.aarush.Aorta.yml) + [`tech.aarush.Aorta.metainfo.xml`](../linux/flatpak/tech.aarush.Aorta.metainfo.xml) | Unsigned; x86_64 archive source pinned to the published tarball |

[`linux.yml`](../.github/workflows/linux.yml) is manual (`workflow_dispatch`) on `ubuntu-24.04` and
uploads workflow artifact `aorta-linux-x86_64-<version>` containing every file in
`dist/linux-x86_64/`: the packages, per-artifact `.sha256` files, and `SHA256SUMS.txt`.
The AppImage is skipped (with a warning and a tarball fallback) if the pinned Type 2 runtime or
`appimagetool` download is unavailable.

### Linux ARM64 (aarch64)

| Format | Artifact (under `dist/linux-aarch64/`) | Built by | Status |
| --- | --- | --- | --- |
| Portable tarball | `Aorta-<version>-linux-aarch64.tar.gz` | [`linux-arm64.yml`](../.github/workflows/linux-arm64.yml) using [`linux/package-common.sh`](../linux/package-common.sh) | Unsigned |
| Debian package | `aorta_<version>_arm64.deb` | [`linux-arm64.yml`](../.github/workflows/linux-arm64.yml) using [`linux/build-deb.sh`](../linux/build-deb.sh) | Unsigned |
| RPM package | `aorta-<version>-1.aarch64.rpm` | [`linux-arm64.yml`](../.github/workflows/linux-arm64.yml) using [`linux/rpm/build-rpm.sh`](../linux/rpm/build-rpm.sh) | Unsigned |
| AppImage | not produced on ARM64 | — | Type 2 runtime / `appimagetool` aarch64 assets are not pinned yet |
| Arch Linux package | pending a published `Aorta-<version>-linux-aarch64.tar.gz` | [`linux/arch/PKGBUILD`](../linux/arch/PKGBUILD) (switch `arch`, source URL, and `sha256sums`) | Unsigned |
| Flatpak | pending a published aarch64 tarball | [`linux/flatpak/tech.aarush.Aorta.yml`](../linux/flatpak/tech.aarush.Aorta.yml) (add an `only-arches: [aarch64]` archive source) | Unsigned |

[`linux-arm64.yml`](../.github/workflows/linux-arm64.yml) is manual (`workflow_dispatch`) on the
native `ubuntu-24.04-arm` runner. It mirrors `linux.yml` conventions: same inputs (`ref`, `version`,
`run_gui_smoke`), same pinned compiler/wgpu-native sync and ABI header checks, same bounded
`xvfb-run` GUI smoke test, same bundled-`libwgpu_native.so` verification, and the same `.deb`
install/remove smoke test. It additionally inspects and extracts the generated RPM and smoke-tests
the extracted binary without `LD_LIBRARY_PATH`. It uploads workflow artifact
`aorta-linux-aarch64-<version>` containing the tarball, `.deb`, `.rpm`, per-artifact `.sha256` files,
and `SHA256SUMS.txt`.

Pinned inputs for the ARM64 workflow:

| Component | Source | SHA-256 |
| --- | --- | --- |
| Blood `0.0.23` (`linux-arm64`) | `blood-0.0.23-linux-arm64.tar.gz` from `anomalyco/blood` v0.0.23 (commit `f3fc22cb0beab5bef698feaf274a7d472deb61af`) | `d91624e00ac7560d213b17b6e0e44bd147710971a15a4fbd6985bf6efb506d7e` |
| wgpu-native `v29.0.1.1` (`linux-aarch64`) | `wgpu-linux-aarch64-release.zip` from `gfx-rs/wgpu-native` | `015fcdf1dbae82e614a783cc38017e5399ae0927a889fe9b69c9b664bc61b47a` |

The `version` workflow input must match `^[0-9][0-9A-Za-z.+~]*$` on ARM64 because the same value
becomes the RPM `Version` (RPM versions cannot contain `-`).

### Linux package contents and guarantees

Every Linux format bundles the pinned `libwgpu_native.so` next to `aorta` in `/usr/lib/aorta`
(or `AppDir/usr/lib/aorta`), expects the executable to carry the literal `$ORIGIN`
RPATH/RUNPATH (no `/usr/local/lib`), and ships the same desktop integration:

- `/usr/bin/aorta` → `../lib/aorta/aorta`
- `/usr/lib/aorta/{aorta,libwgpu_native.so,codicon.ttf,seti.ttf,licenses/}`
- `/usr/share/applications/io.github.aarushvan.Aorta.desktop` (from [`linux/aorta.desktop`](../linux/aorta.desktop))
- `/usr/share/metainfo/io.github.aarushvan.Aorta.metainfo.xml` (from [`linux/io.github.aarushvan.Aorta.metainfo.xml`](../linux/io.github.aarushvan.Aorta.metainfo.xml))
- `/usr/share/icons/hicolor/.../aorta.{svg,png}` from [`brand/`](../brand/README.md)

`linux/package-common.sh` resolves `libwgpu_native.so` next to `--binary`, then in
`/usr/local/lib` (override with `AORTA_WGPU_LIB=/path/to/libwgpu_native.so`). All Linux packages are
currently **unsigned**; no Linux GPG, RPM, or Flatpak signing key is configured or stored here.

---

## 2. Building the Linux packages

The shell builders run on a Linux host on a prebuilt, architecture-matching executable
(ELF architecture and `$ORIGIN` RUNPATH are validated). Each writes its artifact and a matching
`.sha256` into `<dist-dir>/linux-<arch>/` (default `dist/linux-<arch>/`), and each is reproducible
with `SOURCE_DATE_EPOCH` (defaults to `0`).

```bash
VERSION="$(sed -nE 's/^[[:space:]]*version:[[:space:]]*"([^"]+)".*/\1/p' package.blood | head -1)"
ARCH=aarch64                 # or x86_64
BIN="dist/linux-$ARCH/aorta" # prebuilt for $ARCH

# AppImage + portable tarball (x86_64 today; needs APPIMAGE_RUNTIME and APPIMAGETOOL)
bash linux/build-appimage.sh --binary "$BIN" --arch "$ARCH" --version "$VERSION" --dist-dir dist

# Debian package
bash linux/build-deb.sh --binary "$BIN" --arch "$ARCH" --version "$VERSION" --dist-dir dist

# RPM package
bash linux/rpm/build-rpm.sh --binary "$BIN" --arch "$ARCH" --version "$VERSION" --dist-dir dist

# Extract and smoke-test the AppImage (if present), portable tarball, and .deb
bash linux/verify-packages.sh --version "$VERSION" --arch "$ARCH" --dist-dir dist
```

### RPM (`linux/rpm/`)

[`linux/rpm/build-rpm.sh`](../linux/rpm/build-rpm.sh) mirrors `build-deb.sh`: same `--binary`,
`--arch`, `--version`, `--dist-dir`, `--help` options, same runtime staging plus
`/usr/share/doc/aorta/copyright`, and a deterministic payload built by `rpmbuild`. It requires
`rpmbuild` and `rpm` on a Linux host (Ubuntu: `sudo apt-get install rpm`; Fedora:
`sudo dnf install rpm-build`). The spec ([`linux/rpm/aorta.spec`](../linux/rpm/aorta.spec)):

- Defaults to `Version: 0.1.7` if `aorta_version` is not passed; the script always passes the
  resolved version, architecture, and an empty `dist`, so the output is always named
  `aorta-<version>-1.<arch>.rpm` (`arch` is `x86_64` or `aarch64`).
- Installs the staged tree verbatim under `/usr/lib/aorta`, `/usr/bin/aorta`, `/usr/share/...`,
  and marks the bundled license/notice files with `%license`.
- Declares `Requires: glibc` and `Requires: libgcc` (the RPM equivalents of the `.deb`'s
  `libc6, libgcc-s1`) and `Recommends` for the Wayland/X11, font, D-Bus, and Vulkan runtime
  packages; automatic ELF dependency generation is disabled so the same RPM is not tied to one
  distribution's package names.
- Disables debuginfo and the standard install post-processing so the prebuilt Blood executable is
  packaged unmodified.

The script sanity-checks the built RPM's `%{ARCH}` and `%{VERSION}` before writing it and its
`.sha256`. Verify an RPM with:

```bash
rpm -qip  dist/linux-x86_64/aorta-0.1.7-1.x86_64.rpm
rpm -qlp  dist/linux-x86_64/aorta-0.1.7-1.x86_64.rpm
rpm -qp --requires dist/linux-x86_64/aorta-0.1.7-1.x86_64.rpm
mkdir -p /tmp/aorta-rpm && (cd /tmp/aorta-rpm && rpm2cpio "$PWD/dist/linux-x86_64/aorta-0.1.7-1.x86_64.rpm" | cpio -idmu --quiet)
(cd /tmp/aorta-rpm && env -u LD_LIBRARY_PATH ./usr/lib/aorta/aorta --version && ./usr/lib/aorta/aorta --doctor)
```

The `linux-arm64.yml` workflow runs the same metadata, extraction, `ldd`, `--version`, and
`--doctor` checks automatically for the `aarch64` RPM.

### Arch Linux (`linux/arch/PKGBUILD`)

[`linux/arch/PKGBUILD`](../linux/arch/PKGBUILD) is a binary package that repacks the published
portable tarball `Aorta-0.1.7-linux-x86_64.tar.gz` (pinned to SHA-256
`e0b23859166509ead69c10dc25182a8d111b684adab427b0964352f019f145d7`) and installs the desktop
entry, AppStream metadata, and icons from this checkout via relative local source paths. Run it
from inside an Aorta checkout on Arch Linux:

```bash
cd linux/arch
makepkg --syncdeps --cleanbuild
sudo pacman -U aorta-0.1.7-1-x86_64.pkg.tar.zst
```

- If [`linux/aorta.desktop`](../linux/aorta.desktop), [`linux/io.github.aarushvan.Aorta.metainfo.xml`](../linux/io.github.aarushvan.Aorta.metainfo.xml),
  or any `brand/aorta*.png` / `brand/aorta.svg` changes, update the matching `sha256sums` entry in
  the PKGBUILD (or run `updpkgsums`).
- For Arch Linux ARM (`aarch64`), switch `arch=('aarch64')` and the tarball source/checksum to
  `Aorta-${pkgver}-linux-aarch64.tar.gz` from a published `linux-arm64.yml` build.
- The repo does not commit a generated `.SRCINFO`; run `makepkg --printsrcinfo > .SRCINFO` before
  submitting to the AUR.

### Flatpak (`linux/flatpak/`)

[`linux/flatpak/tech.aarush.Aorta.yml`](../linux/flatpak/tech.aarush.Aorta.yml) uses
`tech.aarush.Aorta` as the Flatpak app ID (separate from the deb/RPM/AppImage ID
`io.github.aarushvan.Aorta`). It repacks the same published v0.1.7 portable tarball for `x86_64`
(pinned SHA-256) and carries its own AppStream metadata file,
[`tech.aarush.Aorta.metainfo.xml`](../linux/flatpak/tech.aarush.Aorta.metainfo.xml), because the
launchable desktop ID must match the Flatpak app ID. During the build, the desktop entry is renamed
to `tech.aarush.Aorta.desktop` with `Icon=tech.aarush.Aorta`, and the icons are installed under
`tech.aarush.Aorta.{svg,png}`.

```bash
flatpak-builder --user --install --force-clean build-dir linux/flatpak/tech.aarush.Aorta.yml
flatpak run tech.aarush.Aorta
```

- Runtime/SDK: `org.freedesktop.Platform` / `org.freedesktop.Sdk` `25.08`.
- Sandbox permissions: Wayland and fallback X11 sockets, shared IPC, network, DRI device for
  wgpu/Vulkan, and host filesystem access so projects anywhere on the host can be opened.
- Build it from an Aorta checkout: the manifest references `../aorta.desktop` and
  `../../brand/aorta*.{svg,png}` as local file sources.
- **aarch64:** add an `archive` source guarded by `only-arches: [aarch64]` pointing at
  `Aorta-0.1.7-linux-aarch64.tar.gz` and its published SHA-256 once an ARM64 release artifact
  exists; no other manifest change is required.

### Linux ARM64 workflow (`.github/workflows/linux-arm64.yml`)

Actions → **Linux ARM64 build and packages** → **Run workflow** (branch/ref, optional `version`
override, optional `run_gui_smoke`). The job `linux-aarch64` runs on `ubuntu-24.04-arm` and:

1. Verifies the runner is `aarch64` and resolves `PACKAGE_VERSION`/`VERSION` from `package.blood`.
2. Installs Ubuntu 24.04 ARM64 build dependencies (LLVM 19, Wayland/X11/font/Vulkan headers,
   `xvfb`, `dpkg`, `rpm`, `rpm2cpio`, `cpio`, `appstream`, `desktop-file-utils`).
3. Downloads and SHA-256-verifies the pinned Blood `0.0.23` `linux-arm64` archive and
   wgpu-native `v29.0.1.1` `linux-aarch64` archive, syncs the pinned upstream `pkg/ui/linux`
   sources, and refuses to build if the C ABI headers diverge.
4. Builds `aorta.app.main` with `--release --opt z`, verifies the ELF is `AArch64` with bundled
   `libwgpu_native.so` and `$ORIGIN` RUNPATH, and removes the host copy of `libwgpu_native.so`.
5. Smoke-tests `--version`, `--doctor`, and (by default) a bounded `xvfb-run` GUI launch.
6. Validates `linux/aorta.desktop` and `linux/io.github.aarushvan.Aorta.metainfo.xml`.
7. Builds the portable tarball, `.deb` (`aorta_<version>_arm64.deb`), and `.rpm`
   (`aorta-<version>-1.aarch64.rpm`).
8. Runs `linux/verify-packages.sh` with the host `libwgpu_native.so` absent and again with a broken
   host copy, inspects/extracts/smoke-tests the RPM, then installs, verifies, and purges the `.deb`.
9. Writes and verifies `SHA256SUMS.txt` and uploads `aorta-linux-aarch64-<version>`.

---

## 3. Code signing and notarization

Nothing in this repository stores a certificate, private key, password, API token, Apple ID, or
Team ID. Signing is opt-in and only works after the GitHub Environments and secrets below exist.
Until those are configured and a signing run succeeds, describe Windows and macOS output as
unsigned/ad-hoc; the published `v0.1.7` assets are unsigned (Windows, Linux) or ad-hoc unsigned
(macOS).

### Exact secrets to enable signing and notarization

| Secret | Workflow | GitHub Environment | Value |
| --- | --- | --- | --- |
| `SIGNPATH_API_TOKEN` | [`signpath.yml`](../.github/workflows/signpath.yml) | `windows-signing` | SignPath REST API token with submitter permission for the `aorta` project and `release-signing` policy |
| `SIGNPATH_ORGANIZATION_ID` | [`signpath.yml`](../.github/workflows/signpath.yml) | `windows-signing` | SignPath organization ID |
| `MACOS_SIGNING_IDENTITY` | [`notarize.yml`](../.github/workflows/notarize.yml) | `macos-release` | Exact `Developer ID Application: ... (TEAMID)` identity name from `security find-identity -v -p codesigning` |
| `MACOS_SIGNING_P12_BASE64` | [`notarize.yml`](../.github/workflows/notarize.yml) | `macos-release` | Base64 of a password-protected `.p12` containing the Developer ID Application certificate, its private key, and the Apple WWDR intermediates |
| `MACOS_SIGNING_P12_PASSWORD` | [`notarize.yml`](../.github/workflows/notarize.yml) | `macos-release` | Password for that `.p12` |
| `MACOS_NOTARY_KEY_ID` | [`notarize.yml`](../.github/workflows/notarize.yml) | `macos-release` | App Store Connect API key ID (the `XXXXXXXXXX` in `AuthKey_XXXXXXXXXX.p8`) |
| `MACOS_NOTARY_ISSUER_ID` | [`notarize.yml`](../.github/workflows/notarize.yml) | `macos-release` | Issuer ID (UUID) of the App Store Connect team API key |
| `MACOS_NOTARY_KEY_P8_BASE64` | [`notarize.yml`](../.github/workflows/notarize.yml) | `macos-release` | Base64 of the `AuthKey_XXXXXXXXXX.p8` private key |

No other signing secrets are read by any workflow. Linux packages are not signed and require no
secrets.

### Enabling Windows SignPath signing

1. Create the GitHub Environment **`windows-signing`** (Settings → Environments). Restrict its
   deployment branches to `main` and add **required reviewers** (and optionally a wait timer) so the
   signing request only runs after approval.
2. Add the **Environment secrets** `SIGNPATH_API_TOKEN` and `SIGNPATH_ORGANIZATION_ID` to
   `windows-signing`.
3. In SignPath, link the GitHub.com trusted build system and configure: project slug `aorta`,
   signing policy slug `release-signing`, artifact configuration `aorta-app-exe` (signs
   `Aorta.exe`) and `aorta-installer` (signs `Aorta-Setup-*.exe`). Ready-to-paste artifact
   configuration XML is in [`windows/SIGNING.md`](../windows/SIGNING.md).
4. Actions → **Sign Windows release with SignPath (manual approval)** → run on `main` with a
   published tag such as `v0.1.7`, then approve the request.
5. Download artifact `aorta-windows-signed-<tag>`, check `SHA256SUMS.txt` and `PROVENANCE.txt`, and
   publish through the normal reviewed release process.

Limits: the workflow refuses drafts/missing releases and non-`main` refs, never publishes, and does
not sign the Inno-generated uninstaller (`unins000.exe`), Scoop/WinGet/MSIX/nightly artifacts, or
existing GitHub Release assets.

### Enabling macOS Developer ID signing and notarization

1. Create the GitHub Environment **`macos-release`** (Settings → Environments). Restrict its
   deployment branches to `main`; add required reviewers if you want a second approval.
2. Add the six `MACOS_*` **Environment secrets** from the table above. Prepare values on the
   release Mac:

   ```sh
   openssl base64 -A -in DeveloperIDApplication.p12 -out DeveloperIDApplication.p12.b64
   openssl base64 -A -in AuthKey_XXXXXXXXXX.p8 -out AuthKey_XXXXXXXXXX.p8.b64
   security find-identity -v -p codesigning   # copy the exact "Developer ID Application: ..." name
   ```

   Never commit the `.p12`, `.p8`, passwords, or their base64 copies; delete the local `.b64` files
   after pasting them into the environment secrets.
3. Actions → **Sign and notarize macOS release** → run on `main` with a published tag such as
   `v0.1.7`. The job only runs when dispatched from `refs/heads/main`, verifies the tag is an
   ancestor of `origin/main` with a published release, and builds exactly that tag commit with
   pinned Blood `0.0.23`.
4. Download artifact `aorta-macos-signed-<tag>`, verify with the commands in
   [`mac/SIGNING.md`](../mac/SIGNING.md), and publish through the reviewed release process.

Limits: `notarize.yml` currently builds and verifies the arm64 DMG only (`macos-15` runner,
`dist/macos-arm64/Aorta-<version>-macos-arm64.dmg`). Intel support is the Universal 2 DMG produced
by `AORTA_DMG_UNIVERSAL=1 bash mac/build-dmg.sh`; the unsigned Universal DMG is built and tested by
[`intel-test.yml`](../.github/workflows/intel-test.yml), and a signed/notarized Universal DMG
requires either running `build-dmg.sh` locally with `AORTA_SIGN_APP` + `AORTA_NOTARY_PROFILE` or
extending `notarize.yml` with a universal input. The workflow never publishes or edits a release.

---

## 4. Validation and release checks

Local/CI checks for the packaging files (no Linux host needed except where noted):

```bash
bash -n linux/rpm/build-rpm.sh
bash -n linux/arch/PKGBUILD
python3 -c 'import xml.etree.ElementTree as ET; ET.parse("linux/flatpak/tech.aarush.Aorta.metainfo.xml")'
# YAML parsers (PyYAML, Ruby Psych, etc.) for:
#   .github/workflows/linux-arm64.yml
#   linux/flatpak/tech.aarush.Aorta.yml
```

On Linux (or in the workflows):

```bash
# Desktop entry + AppStream metadata
desktop-file-validate linux/aorta.desktop
appstreamcli validate --no-net linux/io.github.aarushvan.Aorta.metainfo.xml
appstreamcli validate --no-net linux/flatpak/tech.aarush.Aorta.metainfo.xml

# Built package layout and bundled wgpu-native loading
bash linux/verify-packages.sh --version 0.1.7 --arch x86_64 --dist-dir dist
bash linux/verify-packages.sh --version 0.1.7 --arch aarch64 --dist-dir dist

# Checksums for a workflow artifact directory
(cd dist/linux-aarch64 && sha256sum -c SHA256SUMS.txt)
```

Before shipping any release, confirm from the actual run logs and artifact contents whether each
target is unsigned/ad-hoc or signed/notarized, and record that accurately in the release notes.
