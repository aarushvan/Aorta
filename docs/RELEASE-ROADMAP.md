# Aorta release and distribution status

Aorta [v0.1.2](https://github.com/aarushvan/Aorta/releases/tag/v0.1.2) is the current release, published from commit `0a92c93` for Windows x64 and Apple silicon macOS. It includes Aorta-specific Windows `VERSIONINFO` metadata (added in `windows/AortaVersion.rc` and validated by `Build-Release.ps1`); public Windows binaries remain unsigned.

## v0.1.2 status

| Area | Status | Details |
| --- | --- | --- |
| `v0.1.2` | **Published** | Tagged from release commit `0a92c93`. Homebrew, Scoop and WinGet manifests in this repository carry the `v0.1.2` hashes. |
| Published installers (`verify-release.yml`) | **Passed** | Run [`52309443453`](https://github.com/aarushvan/Aorta/actions/runs/52309443453) passed both `Windows install smoke` and `macOS DMG smoke`. |
| Scoop | **Passed** | Run [`52309542132`](https://github.com/aarushvan/Aorta/actions/runs/52309542132) passed against the live `v0.1.2` manifest. |
| WinGet (portable manifest) | **Passed; not yet catalogued** | Run [`52309710716`](https://github.com/aarushvan/Aorta/actions/runs/52309710716) passed, but the portable manifest has not yet been submitted/accepted in `microsoft/winget-pkgs`. |
| WinGet (Inno Setup installer) | **Blocked** | The Inno Setup installer path via WinGet is blocked. |
| Homebrew | **Passed (isolated CLI)** | Isolated `--version` and `--doctor` checks passed against the `v0.1.2` cask. Quarantine was removed only from the isolated, verified test app copy; the released artifact and system quarantine settings were not changed. |
| Windows MSIX packaging | **Test workflow passed (unsigned)** | Run [`52309542070`](https://github.com/aarushvan/Aorta/actions/runs/52309542070) passed MakeAppx packaging with test-only identity against `v0.1.2`. Output is unsigned test `.msix` only. |
| Nightly packaging | **Packaged; publication failed** | Packaging succeeded, but publishing failed with HTTP 403 in run [`52309429321`](https://github.com/aarushvan/Aorta/actions/runs/52309429321). No nightly release was published. |
| Code signing & notarization | **Unavailable** | No Windows Authenticode certificate/HSM and no Apple Developer ID account are configured. Windows binaries are unsigned (triggering SmartScreen) and macOS DMGs are ad-hoc signed. |
| Microsoft Store distribution | **Unavailable** | Blocked on a Partner Center account, identity verification, reserved product name, and real `Package/Identity` values (`Name`, `Publisher`, `PublisherDisplayName`) for `windows/store/Build-Msix.ps1`. |

## Historical verification (v0.1.1, superseded)

These runs cover `v0.1.1` from commit `7bcf079`, not `v0.1.2`:

- Published installers: `.github/workflows/verify-release.yml`, run [`52306087087`](https://github.com/aarushvan/Aorta/actions/runs/52306087087) (`edad04a`).
- Windows install scripts (`install.ps1`): `.github/workflows/managers.yml`, run [`52305699958`](https://github.com/aarushvan/Aorta/actions/runs/52305699958) (`ef3f6ab`).
- Scoop: `.github/workflows/scoop.yml`, run [`52307203381`](https://github.com/aarushvan/Aorta/actions/runs/52307203381) (`c0be11a`).
- MSIX test packaging: `.github/workflows/msix.yml`, run [`52307178657`](https://github.com/aarushvan/Aorta/actions/runs/52307178657) (`fcf48a4`).
- Nightly packaging test: `.github/workflows/nightly.yml`, run [`52305117254`](https://github.com/aarushvan/Aorta/actions/runs/52305117254).
- WinGet local install via Inno Setup: timed out and did not complete in run `52305699958`.
- Tagged preview build & draft staging: `.github/workflows/preview.yml`, run [`52304586155`](https://github.com/aarushvan/Aorta/actions/runs/52304586155).

## Remaining external / follow-up items

1. Submit the verified portable WinGet manifest to `microsoft/winget-pkgs`; resolve the blocked Inno Setup installer path.
2. Fix nightly publishing authorization (HTTP 403) before advertising any nightly channel.
3. Provision Windows code signing and Apple Developer ID / notarization to reduce first-launch warnings.
4. Test the actual Windows 11 modern context menu on a signed/registered package, and enroll in Microsoft Partner Center for real Store identity values, WACK validation, and submission.
5. Keep Intel Mac and Windows ARM64 as future work.
