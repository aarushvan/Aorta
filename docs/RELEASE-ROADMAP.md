# Aorta release and distribution status

Aorta [v0.1.1](https://github.com/aarushvan/Aorta/releases/tag/v0.1.1) ships Windows x64 and Apple silicon builds from commit `7bcf079`.

## Status summary

| Area | Status | Details |
| --- | --- | --- |
| `v0.1.1` | **Published** | The tagged build passed clean Windows and Mac installation tests. The release includes checksums and provenance attestations. Homebrew and Scoop use the verified release hashes. |
| Windows install scripts (`install.ps1`) | **Passed** | The `scripts` job in `.github/workflows/managers.yml` (run `52304633332`) passed repeat install and uninstall checks for both portable ZIP and Inno installer against `0.1.0`. |
| Nightly packaging (Windows + macOS) | **Test workflow passed** | `.github/workflows/nightly.yml` (run `52305117254`, using `tools/Build-Nightly.ps1` and `tools/build-nightly.sh`) passed on `windows-latest` and `macos-15`. Verifies separate `Aorta Nightly` artifacts, Windows `nightly` marker and `data-nightly` preservation across rebuilds, and macOS `--doctor` output for `com.aorta.editor.nightly`. Manual `workflow_dispatch` only; no scheduled/published nightly channel exists yet. |
| Windows MSIX packaging | **Test workflow passed (unsigned)** | `.github/workflows/msix.yml` (run `52304586123` on `v0.1.1`, `52304349995` on `main`, using `windows/store/Build-Msix.ps1`) passed using test identity `Aorta.PackagingTest` / `CN=Aorta MSIX Packaging Test` (`1.0.0.0`). Downloads and SHA-256-verifies the published Windows x64 ZIP (default `v0.1.0`), packs with MakeAppx, and verifies `AppxManifest.xml`, `AppxBlockMap.xml`, and `Aorta.exe` are present while `portable`, `Aorta.cmd`, and `AppxSignature.p7x` are excluded. Produces an unsigned test `.msix` only. |
| WinGet | **Pending** | Local manifest validation passed for 0.1.0. The installer timed out before setup opened with SmartScreen active. Verify the full install and uninstall before submitting to the community repository. |
| Code signing & notarization | **Unavailable** | No Windows Authenticode certificate/HSM and no Apple Developer ID account are configured. Windows binaries are unsigned (triggering SmartScreen) and macOS DMGs are ad-hoc signed (`-unsigned`, blocked by Gatekeeper on clean Macs until quarantine is cleared or notarized). |
| Microsoft Store distribution | **Unavailable** | Blocked on a Partner Center account, identity verification, reserved product name, and real `Package/Identity` values (`Name`, `Publisher`, `PublisherDisplayName`) to pass into `windows/store/Build-Msix.ps1`. Store certification will also review the `runFullTrust` capability. |
| Windows 11 modern context menu | **Blocked** | Requires a sparse MSIX (or Store identity), a trusted signing certificate, and an x64 `IExplorerCommand` COM DLL (not built by the current Blood/llvm-mingw toolchain). Only the optional classic `openwith` context menu task in `windows/Aorta.iss` is available today. |

## Verification pointers

- Tagged preview build & draft staging: `.github/workflows/preview.yml` (run [`52304586155`](https://github.com/aarushvan/Aorta/actions/runs/52304586155))
- Nightly packaging test: `.github/workflows/nightly.yml` (run [`52305117254`](https://github.com/aarushvan/Aorta/actions/runs/52305117254))
- MSIX packaging test: `.github/workflows/msix.yml` (run [`52304586123`](https://github.com/aarushvan/Aorta/actions/runs/52304586123)) and `windows/store/README.md`
- Windows scripts & WinGet test: `.github/workflows/managers.yml` (run [`52304633332`](https://github.com/aarushvan/Aorta/actions/runs/52304633332))

## Remaining external / follow-up items

1. Provision Windows code signing and Apple Developer ID / notarization to reduce first-launch warnings (and unblock unattended WinGet installation testing).
2. Enroll in Microsoft Partner Center, supply real identity values to `windows/store/Build-Msix.ps1`, validate with WACK, and submit the Store listing.
3. Decide whether to add scheduled nightly publishing on top of `.github/workflows/nightly.yml`.
4. Keep Intel Mac, Windows ARM64, and the Windows 11 modern context menu (`IExplorerCommand` COM DLL) as future work.
