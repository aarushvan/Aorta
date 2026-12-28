# Aorta release and distribution status

Aorta [v0.1.1](https://github.com/aarushvan/Aorta/releases/tag/v0.1.1) ships Windows x64 and Apple silicon builds from commit `7bcf079`. Later commits on `main` add CI coverage and unreleased changes noted below.

## Status summary

| Area | Status | Details |
| --- | --- | --- |
| `v0.1.1` | **Published** | The tagged build (`7bcf079`) includes checksums and provenance attestations. Package manifests (`mac/homebrew/aorta.rb`, `windows/scoop/aorta.json`, `windows/winget/`) point at the verified `v0.1.1` hashes. |
| Published installers (`verify-release.yml`) | **Passed** | Run [`52306087087`](https://github.com/aarushvan/Aorta/actions/runs/52306087087) (`edad04a`) passed both `Windows install smoke` (download, SHA-256 check, silent install, `--version`, silent uninstall) and `macOS DMG smoke` (Apple silicon download, SHA-256 check, mount/copy, signature check, linked-library audit, `--version`, detach/cleanup). |
| Windows install scripts (`install.ps1`) | **Passed** | The `scripts` job in `.github/workflows/managers.yml` (run [`52305699958`](https://github.com/aarushvan/Aorta/actions/runs/52305699958), `ef3f6ab`) passed repeat install and removal checks against `v0.1.1`. |
| Scoop | **Passed** | `.github/workflows/scoop.yml` (run [`52307203381`](https://github.com/aarushvan/Aorta/actions/runs/52307203381), `c0be11a`) passed a double install/launch/uninstall cycle using isolated pinned Scoop against the live bucket, including `scoop-manifest.json` and `scoop-install.json` checks. |
| Homebrew | **Passed (isolated CLI launch)** | Isolated CLI launch passed against the `v0.1.1` cask. |
| WinGet | **Failed (timeout)** | In `.github/workflows/managers.yml` (run [`52305699958`](https://github.com/aarushvan/Aorta/actions/runs/52305699958), `ef3f6ab`), local manifest validation passed, but `Install from local manifests` timed out and uninstall was skipped. |
| Nightly packaging (Windows + macOS) | **Test workflow passed** | `.github/workflows/nightly.yml` (run [`52305117254`](https://github.com/aarushvan/Aorta/actions/runs/52305117254)) passed on `windows-latest` and `macos-15`. Manual `workflow_dispatch` only; no scheduled/published nightly channel exists yet. |
| Windows MSIX packaging | **Test workflow passed (unsigned)** | `.github/workflows/msix.yml` (run [`52307178657`](https://github.com/aarushvan/Aorta/actions/runs/52307178657), `fcf48a4`, using `windows/store/Build-Msix.ps1`) passed MakeAppx validation for both classic and opt-in modern context menu packages against the SHA-256-verified `v0.1.1` Windows x64 ZIP using test-only identity. Unsigned test `.msix` output only. |
| Windows 11 modern context menu | **Packaging passed; menu untested** | Opt-in `IExplorerCommand` COM DLL (`windows/store/ExplorerCommand/`) and modern MSIX packaging passed with test-only identity in run [`52307178657`](https://github.com/aarushvan/Aorta/actions/runs/52307178657). Actual Explorer context menu registration and invocation are untested; shipping requires a trusted signing certificate and real Store/sparse-package identity. |
| Headless DMG layout | **`main` only** | Added in `2c893c9` (`mac/build-dmg.sh`, `mac/dmg-layout.py`, `mac/dmg-requirements.txt`). Not included in `v0.1.1`. |
| Windows diagnostic hash and `PATH` reporting | **`main` only** | Added in `ccd3b7c` (`app/release.blood`, `app/main.blood`, `app/cli_launch.blood`) to report executable integrity and `PATH` precedence. Not included in `v0.1.1`. |
| Code signing & notarization | **Unavailable** | No Windows Authenticode certificate/HSM and no Apple Developer ID account are configured. Windows binaries are unsigned (triggering SmartScreen) and macOS DMGs are ad-hoc signed. |
| Microsoft Store distribution | **Unavailable** | Blocked on a Partner Center account, identity verification, reserved product name, and real `Package/Identity` values (`Name`, `Publisher`, `PublisherDisplayName`) for `windows/store/Build-Msix.ps1`. |

## Verification pointers

- Tagged preview build & draft staging: `.github/workflows/preview.yml` (run [`52304586155`](https://github.com/aarushvan/Aorta/actions/runs/52304586155))
- Published installer verification (`v0.1.1`): `.github/workflows/verify-release.yml` (run [`52306087087`](https://github.com/aarushvan/Aorta/actions/runs/52306087087))
- Scoop double-cycle smoke test: `.github/workflows/scoop.yml` (run [`52307203381`](https://github.com/aarushvan/Aorta/actions/runs/52307203381))
- Windows scripts & WinGet test: `.github/workflows/managers.yml` (run [`52305699958`](https://github.com/aarushvan/Aorta/actions/runs/52305699958))
- Nightly packaging test: `.github/workflows/nightly.yml` (run [`52305117254`](https://github.com/aarushvan/Aorta/actions/runs/52305117254))
- Classic & modern MSIX packaging test: `.github/workflows/msix.yml` (run [`52307178657`](https://github.com/aarushvan/Aorta/actions/runs/52307178657)) and `windows/store/README.md`

## Remaining external / follow-up items

1. Provision Windows code signing and Apple Developer ID / notarization to reduce first-launch warnings (and unblock unattended WinGet installation testing).
2. Verify full WinGet install/uninstall before submitting to the community repository.
3. Test the actual Windows 11 modern context menu on a signed/registered package, and enroll in Microsoft Partner Center for real Store identity values, WACK validation, and submission.
4. Decide whether to add scheduled nightly publishing on top of `.github/workflows/nightly.yml`.
5. Keep Intel Mac and Windows ARM64 as future work.
