# Linux readiness audit

Read-only audit of the Aorta checkout on 2026-12-28 (snapshot while other edits were in flight).
Goal: list every remaining Linux build/runtime blocker with exact locations, then give the
`ubuntu-24.04` package list and a zero-dual-boot CI plan.

## Verdict

The app cannot be built or launched on Linux yet. Three hard blockers remain:

1. the vendored `pkg/ui` Linux native host is missing from this checkout;
2. `aorta.files` has no Linux FFI link/shim;
3. `aorta.app` and `ui.MacOpenFiles` are still wired as if only macOS/Windows exist.

Everything else that has a `macos:`/`windows:` FFI section either already has a Linux section
(`pkg/pty`, `pkg/ui/terminal`, `pkg/ui/desktop`) or now has a safe Linux stub
(`aorta.mediapreview`).

## Blockers

### B1. `pkg/ui/linux/` is missing (hard build blocker)

- `pkg/ui/package.blood:29-46` declares the Linux link:
  `c_sources: ["linux/shell_linux.c", "linux/wgpu_linux.c", "linux/text_linux.c",
  "linux/a11y_linux.c", "linux/protocols_linux.c"]`, include dirs `linux`, `linux/third_party`,
  `mac`, and the optional libs list (`wayland-client`, `xkbcommon`, `xcb`, `xcb-randr`,
  `wgpu_native`, `harfbuzz`, `fontconfig`, `freetype`, `dbus-1`).
- `pkg/ui/linux/` does not exist in this checkout; neither do the five `.c` files or
  `linux/third_party/`. `pkg/ui/README.md:3,15` and `pkg/ui/AGENTS.md:21` already describe the
  directory as present.
- Every package that depends on `ui`/`ui.app`/`ui.terminal` inherits this failure, including
  `aorta.app` (`app/package.blood:34-36`), all mods, and terminal previews.
- This also removes the Linux implementations of `ui.WindowHost` clipboard
  (`pkg/ui/host/abi.blood:466-467`, `blood_ui_clipboard_read/write`), windowing, and input, so it
  is both a build and a runtime blocker.

**Required sync/ABI check (exact):**

1. Bring in the upstream `anomalyco/blood` `pkg/ui/linux/` tree for the pinned compiler line
   (Blood 0.0.23 / upstream `f3fc22cb` or the matching vendored fork revision). Do not hand-write
   these five sources.
2. Verify the filenames match `pkg/ui/package.blood:30` exactly. If upstream renamed or added a
   source, update the `linux: Link.c_sources` list in the same change.
3. Verify every `blood_linux_*` and `blood_ui_*` symbol implemented by upstream `linux/*.c`
   matches the declarations in `pkg/ui/host/abi.blood` and the headers:
   `pkg/ui/ui_host_abi.h`, `pkg/ui/ui_host_abi_gen.h`, `pkg/ui/ui_clips.h`, `pkg/ui/ui_ime.h`,
   `pkg/ui/ui_inbox.h`, `pkg/ui/ui_shell_core.h`. Diff upstream's copies of those headers against
   this checkout; a mismatch is an ABI break, not just a compile error.
4. Confirm `include_dirs` (`linux`, `linux/third_party`, `mac`) and `common` include dirs resolve:
   Linux C includes headers from `pkg/ui/mac/` and `pkg/ui/`.
5. Run `blood build ui.smoke.main -o /tmp/ui-smoke` (cross-platform showcase in
   `pkg/ui/examples/smoke.blood`, per `pkg/ui/AGENTS.md:21`) on Linux before building the app.
   Upstream's Linux path is Wayland/X11 + wgpu/Vulkan + HarfBuzz/FreeType; headless CI needs
   `xvfb-run` or a Wayland headless compositor for the runtime smoke.

### B2. `aorta.files` has no Linux link section (hard build/link blocker)

- `mods/files/package.blood:8-12` declares `windows: Link { libs: ["shell32"] }` and
  `macos: Link { c_sources: ["files_mac.c"] }`, but **no `linux: Link`**.
- `mods/files/files.blood:39-48` exposes `FilesShell` over Win32-named symbols
  (`SHFileOperationW`, `SHQueryRecycleBinW`, `MoveFileExW`, `CopyFileExW`,
  `GetFullPathNameW`, `GetLastError`, `lstrcpyW`), and `mods/files/files_mac.c:240-413` implements
  those symbols on POSIX. Without a Linux link the symbols are undefined, and
  `app/main.blood:638` provides `aorta.files.FilesShell` for the whole app.
- `app/main.blood:28,45,684,734` and many tests also provide `FilesShell`.

**Fix:** add `linux: Link { c_sources: ["files_mac.c"] }` (or rename it to a shared POSIX file)
to `mods/files/package.blood:11`. The C file is POSIX-only apart from the `RENAME_EXCL` fallback
at `files_mac.c:14-16`; verify it compiles with `-std=c11 -Wall -Wextra` on glibc and that the
recycle-bin emulation (`SHFileOperationW`/`SHQueryRecycleBinW`) returns sane errors on Linux.
No `files.blood` changes should be needed.

### B3. `aorta.app` is macOS-only and provides macOS-only services on Linux

- `app/package.blood:5-12`: only a `macos: Link` exists (`mac_integration.m`, `-fobjc-arc`,
  `AppKit`), with symbols `aorta_mac_*`. There is no `linux: Link` and no Linux shim. (The file
  compiles/runs nothing on Linux today only if `MacIntegration` is pruned — see next point.)
- `app/mac_integration.blood:3-7` declares `@target(os: "macos") pub extern service
  MacIntegration` (`aorta_mac_doctor`, `aorta_mac_prepare`).
- `pkg/ui/mac/open_files.blood:4-5` declares `@target(os: "macos") pub extern service
  MacOpenFiles`. Both references below are **inside** runtime `if std.os.target() is .MacOs`
  blocks and are expected to be folded/pruned, but the service is unavailable on Linux:
  - `app/main.blood:620-625` (`MacIntegration.doctor`),
  - `app/main.blood:635-637` (`MacIntegration.prepare`).
- `app/main.blood:639` **unconditionally** provides `ui.MacOpenFiles` (macOS-only declaration)
  and `ui.SystemMotion`. `app/main.blood:757` also lists both in `run(...)`'s `needs` clause.
  `ui.MacOpenFiles` does not exist on Linux; `ui.SystemMotion` (`pkg/ui/motion/preference.blood:3-6`)
  only declares its `reduced()` method for macOS/Windows, though `system_motion()` itself is
  cross-platform.
  **Fix:** move `ui.MacOpenFiles` out of the Linux path (provide it only under a
  `@target(os: "macos")`/`if MacOs` block, or change `run`'s `needs` to a macOS-only wrapper).
  Keep `ui.SystemMotion` only if an empty-service `provide` is accepted on Linux; otherwise guard
  it the same way and let `system_motion()` return `.Full` on Linux.
- `app/package.blood` needs a decision on a Linux shim. If `MacIntegration` is fully
  target-pruned on Linux, no `linux:` Link is required for compilation, but the `doctor`/`prepare`
  startup behavior is then absent on Linux. If Linux should keep `--doctor` or bundle prep, add a
  `linux: Link { c_sources: ["linux_integration.c"] }` and a Linux declaration of the same
  service, rather than declaring `aorta_mac_*` on all targets.

### B4. `ui.desktop` Linux backend is a stub (runtime blocker, not a build blocker)

- `pkg/ui/desktop/package.blood:19-22` already links `desktop_stub.c` on Linux, so it builds.
- `pkg/ui/desktop/desktop_stub.c:11-110+` returns `BLOOD_DESKTOP_ERR_UNSUPPORTED` for
  open/save file dialogs, `open_url`, `reveal_file`, notifications, and file/PNG clipboard.
- The app calls these directly from `app/main.blood:1278` (`OpenUrl`), `1296-1407` (open/save
  dialogs), plus `ui.desktop.Host.Live` in `app/main.blood:639`. On Linux these actions fail with
  "The link could not be opened." or a catch message; there is no native file picker, no
  `xdg-open`, no notification, no file-manager reveal.
- **Fix (follow-up):** replace `desktop_stub.c` with a real Linux backend (GTK/XDG portal for
  file choosers/notifications, `xdg-open` for URLs, `xdg-open` on parent directory for reveal,
  `wl-copy`/`xclip` or portal for clipboard file/PNG). Until then, document these as known
  degraded features rather than blocking startup.

### B5. `aorta.mediapreview` Linux stub is present but image previews are disabled (runtime)

- `mods/mediapreview/package.blood:8` now has `linux: Link { c_sources: ["linux_stub.c"] }`;
  `mods/mediapreview/linux_stub.c` implements the same `aorta_wic_begin/poll/take` ABI and always
  returns "no image" (begin 0, poll 1, take 0). This unblocks linking.
- Consequence: PNG/JPEG/GIF/WebP/ICO previews in `app/mediapreview.blood` never decode on Linux
  (falls back to the binary-file placeholder). Follow-up: implement Linux decoding via
  ImageIO-equivalent (`libpng`/`libjpeg`/`gdk-pixbuf`/`stb_image`) behind the same ABI, or add
  the needed libraries to the apt list below.

## Packages with FFI sections: Linux status

Scanned every `package.blood` under `app/`, `mods/`, `pkg/` (plus root and `std/`).

| Package | FFI / platform link | Linux status |
| --- | --- | --- |
| `app/package.blood` | `macos: Link` only (`mac_integration.m`), symbols `aorta_mac_*` | **Missing** Linux link/shim; see B3 |
| `mods/files/package.blood` | `windows: libs ["shell32"]`, `macos: c_sources ["files_mac.c"]` | **Missing** `linux: Link`; see B2 |
| `mods/mediapreview/package.blood` | `windows: wic.c`, `macos: wic_mac.c`, `linux: linux_stub.c` | Present (stub, no image decode); see B5 |
| `pkg/ui/package.blood` | `macos`, `linux`, `windows` sections | Linux section declared, **sources absent**; see B1 |
| `pkg/ui/terminal/package.blood` | `macos` + `linux: kitty_transfer.c` (`rt`, `pthread`) | Present |
| `pkg/ui/desktop/package.blood` | `macos`, `linux: desktop_stub.c`, `windows` | Present (stub); see B4 |
| `pkg/pty/package.blood` | `macos` + `linux: pty.c` | Present |
| `pkg/terminal/package.blood` | Ffi symbols incl. Win32 console, no Link section | POSIX path in `std/rt/term_exit/` (`@target(os: "linux", os: "macos")`); Win32 externs are `@target(os: "windows")`; appears ready |
| `pkg/watch/package.blood` | Ffi symbols `symlink`, `chmod`, `renameat2` | Linux uses inotify/epoll in `std/sys/pal/watch.blood`; `renameat2` is Linux-only and guarded; appears ready |
| `pkg/walk/package.blood` | Ffi symbol `getattrlistbulk` (Darwin) | Linux fallback path exists; appears ready |
| `mods/textmate/package.blood` | `common: Link` C sources `scanner.c` + Oniguruma | Platform-neutral C (`-std=gnu11`); needs a glibc compile check only |
| `mods/live/package.blood`, root `package.blood` | Ffi declarations only (`[]`, `editor_probe`) | No platform link needed |
| All other `mods/*/package.blood` | No `ffi:`; consume `ui`/`ui.app` | Inherit B1 until `pkg/ui/linux` lands |

## App code: macOS/Windows assumptions checked

- `app/clipboard.blood`: no platform commands. Copy/Cut/Paste go through `ui.WindowHost`
  (`clipboard_read`/`clipboard_write`) in `app/main.blood:947-950,1225-1258`; blocked only by B1
  (no Linux host implementation). No `pbcopy`/`pbpaste` in app code; only `app/mac_integration.m:371`
  uses `NSPasteboard` for macOS diagnostics.
- `app/cli_launch.blood`: pure argument/path parsing; no `open`/`explorer`/platform process calls.
- `app/session.blood`: only a Windows special case at line 88 (`store_for_session`); otherwise uses
  `aorta.store.locate(resolve_exe_dir())`. No macOS path hardcoding.
- `app/textmate.blood` and `mods/textmate/`: no platform process calls; only the portable Onig
  C sources. Ready except for B1.
- `mods/term/`: profiles handle Linux shells explicitly (`mods/term/profiles.blood:758-816`
  `/bin/zsh`, `/bin/bash`, `/bin/sh` with `SHELL` env); Windows strings are Windows-only branches.
  Clipboard copy/paste goes through `ui.WindowHost`/`ui.terminal` (blocked by B1 only).
- `mods/git/`: `mods/git/run.blood:64-83` finds `git` on `PATH` first; the hardcoded
  Homebrew guesses are only a fallback and harmless on Linux. No blocker.
- `app/debugger.blood:207-208` defaults to `lldb-dap.exe` when configuration is empty; on Linux
  users must configure an adapter path (`aorta.lsp.command`-style settings). Minor UX, not a
  blocker.

## `ubuntu-24.04` apt package list

For the app build (matches `pkg/ui/package.blood`'s Linux link, plus the pinned Blood/C toolchain):

```bash
sudo apt-get update
sudo apt-get install -y --no-install-recommends \
  build-essential clang lld pkg-config ca-certificates curl git python3 nodejs \
  libwayland-dev wayland-protocols libxkbcommon-dev libxkbcommon-x11-dev \
  libxcb1-dev libxcb-randr0-dev libxcb-icccm4-dev libxcb-keysyms1-dev \
  libxcb-xkb-dev libx11-dev libx11-xcb-dev libxrandr-dev \
  libharfbuzz-dev libharfbuzz-subset0 libfreetype-dev libfreetype6 \
  libfontconfig1-dev libdbus-1-dev libasound2-dev libudev-dev \
  libegl1-mesa-dev libgles2-mesa-dev libvulkan-dev mesa-vulkan-drivers \
  libgl1-mesa-dri xvfb xauth \
  appstream desktop-file-utils
```

Notes:

- The `optional=` libs in `pkg/ui/package.blood` are emitted only when headers exist
  (`__has_include`), so the `libwayland-dev`, `libxkbcommon-dev`, `libxcb*`, `libharfbuzz-dev`,
  `libfreetype-dev`, `libfontconfig1-dev`, `libdbus-1-dev` packages above enable the full
  Wayland/X11 + HarfBuzz/FreeType path. Keep `libwayland-dev`/`libxkbcommon-dev` in CI so the
  real Linux backend is exercised, not a headless fallback.
- `wgpu_native`: `pkg/ui/package.blood:39,45` expects `libwgpu_native` under
  `/usr/local/lib` (`-L/usr/local/lib -Wl,-rpath,/usr/local/lib`) and `wgpu.h` under
  `/usr/local/include`. There is no Ubuntu 24.04 apt package for `wgpu-native`; CI must install a
  pinned release tarball into `/usr/local` (headers + `libwgpu_native.so`) and cache it, or use the
  headless path if upstream supports builds without wgpu. Check upstream's `pkg/ui/linux/README`
  or build script at sync time for the exact wgpu-native version and hash.
- `libegl1-mesa-dev`/`libvulkan-dev`/`libgl1-mesa-dri` are needed for wgpu/Vulkan at runtime under
  Xvfb; `xvfb` supplies a display for the smoke test. If the app is exercised headlessly, also
  install `libgtk-3-dev`/`libgtk-4-dev` only if the desktop Linux backend (B4) is implemented with
  GTK; `libportal-dev` is the lighter portal alternative.

## Zero-dual-boot CI plan (GitHub Actions, `ubuntu-24.04`)

No Mac or Windows runner and no dual-boot is needed: `ubuntu-24.04` is a GitHub-hosted runner
image, and the pinned Blood compiler has Linux release assets under
`https://github.com/anomalyco/blood/releases/download/v0.0.23/` (confirm the exact asset name and
SHA-256 from that release before pinning; macOS/Windows workflows pin their own
`blood-0.0.23-*.tar.gz`/`.zip` with checksums in `.github/workflows/preview.yml`).

Proposed workflow (`.github/workflows/linux.yml`) — add once B1–B3 are fixed:

1. **Trigger:** `pull_request` on `main` touching `app/**`, `mods/**`, `pkg/**`, `std/**`,
   `core/**`, `linux/**`, `package.blood`, `.github/workflows/linux.yml`; plus `workflow_dispatch`.
   Use `runs-on: ubuntu-24.04`, `timeout-minutes: 30`, `permissions: contents: read`.
2. **Checkout:** `actions/checkout@v4` with `persist-credentials: false`.
3. **Apt deps:** run the package list above; cache `/var/cache/apt/archives` and the pinned
   `wgpu-native` tarball with `actions/cache@v4` keyed on the apt list + wgpu version.
4. **Install pinned Blood 0.0.23:** download the Linux compiler archive from
   `anomalyco/blood` v0.0.23, verify its SHA-256 with `sha256sum -c`, extract to `$RUNNER_TEMP`,
   add `blood` to `PATH`, print `blood --version`.
5. **Fast gate (no display):**
   - `blood check app` (or the repo's documented check entry point) to catch missing
     platform links/declarations. This is the step that fails today on B1/B2/B3.
   - `blood build ui.smoke.main -o ui-smoke` to compile and link the Linux `pkg/ui/linux` host
     and its optional libs; assert `ldd ui-smoke` resolves `libwayland-client`,
     `libxkbcommon`, `libharfbuzz`, `libfreetype`, `libfontconfig`, `libdbus-1` when installed.
6. **Headless runtime smoke:** `xvfb-run -a -s "-screen 0 1280x800x24" ./ui-smoke` with
   `WGPU_BACKEND=vulkan`/`LIBGL_ALWAYS_SOFTWARE=1` (Lavapipe) if no GPU is present; capture a
   screenshot or assert the smoke process exits 0. If upstream supports a headless test binary,
   run that instead of Xvfb.
7. **Build the app:** `blood build aorta.app.main -o Aorta` (or the build command documented by
   the repo), then run `linux/build-appimage.sh --binary ./Aorta --dry-run` and
   `linux/build-deb.sh --binary ./Aorta --dry-run` to validate packaging against the ELF.
   Upload the ELF and dry-run outputs as workflow artifacts.
8. **Optional test matrix:** run the headless Blood tests that don't need the UI host
   (`blood test ...` for `pkg/pty`, `pkg/terminal`, `pkg/watch`, `pkg/walk`, `mods/files` once B2
   lands) on the same `ubuntu-24.04` runner. Keep the display-dependent job separate so test
   failures and GUI-smoke failures are distinguishable.
9. **Artifacts:** always upload logs on failure (`if: always()`) so missing-symbol and
   missing-header errors are visible without reproducing locally.

Do not add Linux to `preview.yml`/`nightly.yml` release publishing until steps 5–7 pass on a
manual `workflow_dispatch` run; that keeps the release lanes untouched while the Linux build is
stabilized.
