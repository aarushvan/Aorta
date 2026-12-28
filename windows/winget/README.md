# WinGet package `aarushvan.Aorta`

## Status: not available in WinGet

Checked on 2026-12-28: `microsoft/winget-pkgs` has no `manifests/a/aarushvan/Aorta`
directory, no submission has been opened for this package, and `winget install aarushvan.Aorta`
does not work. Nothing changes until the steps under [First submission](#first-submission-manual)
and [Prerequisites for automation](#prerequisites-for-automation) are done, a submission pull
request is merged by the WinGet moderators, and the WinGet source is updated. Until every check in
[Confirming a version is live](#confirming-a-version-is-live) passes, do not describe Aorta as
available in, submitted to, or published to WinGet in release notes, the README, or
[`docs/RELEASE-ROADMAP.md`](../../docs/RELEASE-ROADMAP.md), and do not advertise
`winget install aarushvan.Aorta`.

## Which installer is supported

A stable GitHub release carries two Windows installers. Only one of them is a candidate for the
community repository:

| Release asset | WinGet manifest shape | Evidence | Selected by `winget-release.yml` |
| --- | --- | --- | --- |
| `Aorta-<version>-windows-x64.zip` | `InstallerType: zip` with nested `portable` installer, `Aorta\Aorta.exe` as the installed file, command alias `aorta`, x64 only | [`winget-portable.yml`](../../.github/workflows/winget-portable.yml) run [`52309710716`](https://github.com/aarushvan/Aorta/actions/runs/52309710716) (`ce1900e`) against `v0.1.2`: on a clean runner the generated manifest passed `winget validate`, WinGet installed it, the `--version` smoke check on the installed binary passed, and the WinGet uninstall cleaned up. | Yes. It is the only asset the workflow submits. |
| `Aorta-Setup-<version>-x64.exe` | `InstallerType: inno`, per-user install, x64 only. This is the shape of the three files in this directory. | The files pass `winget validate` in [`managers.yml`](../../.github/workflows/managers.yml) run [`52305699958`](https://github.com/aarushvan/Aorta/actions/runs/52305699958), but the install from those local manifests timed out and the uninstall step was skipped. The Inno Setup executable is still blocked: Windows binaries are unsigned, so SmartScreen stops the unattended install. | No. |

The portable ZIP is the supported shape because it installed and uninstalled through WinGet while
the Inno Setup executable did not. Both results come from unsigned builds on GitHub runners; no
signed build has been tested.

## Files in this directory

| File | Contents |
| --- | --- |
| [`aarushvan.Aorta.yaml`](aarushvan.Aorta.yaml) | Version manifest: identifier, `PackageVersion`, `DefaultLocale: en-US`. |
| [`aarushvan.Aorta.locale.en-US.yaml`](aarushvan.Aorta.locale.en-US.yaml) | Default locale: publisher, name, license, description, tags. |
| [`aarushvan.Aorta.installer.yaml`](aarushvan.Aorta.installer.yaml) | Installer manifest for the Inno Setup executable described above. |

[`tools/Set-Version.ps1`](../../tools/Set-Version.ps1) keeps the version, URL and SHA-256 current
(`-WinSetupSha256`), and [`managers.yml`](../../.github/workflows/managers.yml) validates them.
These files are **not** the manifest to submit: they describe the Inno Setup installer, not the
supported portable ZIP. Use them for the version and locale manifests only, as described below.

## Automated submissions: `winget-release.yml`

[`winget-release.yml`](../../.github/workflows/winget-release.yml) opens a pull request against
`microsoft/winget-pkgs` that adds one new version for review by the WinGet moderators. It runs:

- when a stable release is **published** (drafts, prereleases and the `nightly-<build-id>` prereleases
  from `nightly.yml` never start the job), and
- manually (`workflow_dispatch`) with an optional release tag; an empty tag means the latest
  published release. Nightly and prerelease tags are rejected with an error.

Before anything is submitted, the workflow checks that:

- the tag has the form `vX.Y.Z` and the release is published, not a draft or prerelease;
- the anchored pattern `^Aorta-[0-9]+\.[0-9]+\.[0-9]+-windows-x64\.zip$` selects exactly
  `Aorta-X.Y.Z-windows-x64.zip`, so the unversioned alias `Aorta-windows-x64.zip`, the source
  archive, the Inno Setup executables and `SHA256SUMS.txt` are never submitted;
- the archive contains `Aorta/Aorta.exe`, the file the nested portable manifest installs;
- the SHA-256 computed from the downloaded archive equals the reviewed hash in
  [`windows/scoop/aorta.json`](../scoop/aorta.json) (kept current by `Set-Version.ps1 -WinZipSha256`;
  the portable manifest set under `windows/winget-portable/`, when generated, is derived from that
  same value), the line in the release's `SHA256SUMS.txt`, and the GitHub asset digest when GitHub
  reports one.

It then runs [`vedantmgoyal9/winget-releaser`](https://github.com/vedantmgoyal9/winget-releaser)
pinned to commit `b7370d4d152efdce803a26cc6ca9eee58cb2ad54` (tag `v2`, also `main` on 2026-12-28)
with the configured identifier and `max-versions-to-keep: 0`, and finally confirms that the returned
`pr-url` is an open pull request against `microsoft/winget-pkgs` `master` from the repository
owner's fork. A run is green only then. Its summary says the pull request was opened for review,
never that the package is live.

Facts that matter for this setup:

- There is no `microsoft/winget-releaser` action. `vedantmgoyal9/winget-releaser` is the community
  action maintained for submissions to `microsoft/winget-pkgs`.
- The action updates packages that **already exist** in `microsoft/winget-pkgs`; it stops with an
  error for a package that is absent, so the first version must be submitted by hand.
- The action runs `cargo-bins/cargo-binstall@main` and installs the newest `komac` release at run
  time. The commit pin therefore covers the action's own script only, not those two dependencies.
- Komac carries the nested installer of the previous version's zip entry forward
  (`carry_over_nested_installer` in `src/commands/update_version.rs` of
  [russellbanks/komac](https://github.com/russellbanks/komac)), including the `portable` type and
  the installed file path. This is why every later version can be automated **only if the first
  submission uses the portable ZIP shape**. Komac also recomputes the SHA-256 from the downloaded
  archive; the checks above make sure that value equals the reviewed hash first.
- Komac never prompts on CI runners. If an open pull request already exists for the same version,
  the run fails with Komac's "pull request exists" error instead of opening another one.

The workflow never merges the pull request, deletes older versions, writes to the community
repository directly, or uses the automatic `GITHUB_TOKEN`. It has `contents: read` only.

## Prerequisites for automation

1. **One version accepted in `microsoft/winget-pkgs`**, from the manual step below.
2. **Repository variable `WINGET_PACKAGE_IDENTIFIER`** set to `aarushvan.Aorta`
   (Settings > Secrets and variables > Actions > Variables). The run fails if it is missing or
   differs from `PackageIdentifier` in [`aarushvan.Aorta.yaml`](aarushvan.Aorta.yaml).
3. **Repository secret `WINGET_TOKEN`**: a dedicated *classic* personal access token with the
   `public_repo` and `workflow` scopes, owned by the account that holds the fork below. Fine-grained
   tokens are not supported by the action. The default `GITHUB_TOKEN` cannot open pull requests in
   another repository. The run fails if the secret is missing; the token is never printed.
4. **Fork of `microsoft/winget-pkgs`** in the repository owner's account (`aarushvan/winget-pkgs`).
   The action synchronizes this fork with upstream and opens the pull request from it.
5. **A complete stable release**: tag `vX.Y.Z`, published and not a prerelease, with the assets
   `Aorta-X.Y.Z-windows-x64.zip` and `SHA256SUMS.txt`. The workflow reads `windows/scoop/aorta.json`
   from the revision it runs on, so commit the updated manifests
   (`Set-Version.ps1 -WinZipSha256 <hash>`) **before** tagging. The `v0.1.2` tag predates the commit
   that added its manifests (`09ea91f`); a manual run from a revision that carries them is the way to
   submit such a version.

A missing secret or variable makes the run fail with a message naming it. Nothing is skipped
quietly.

## First submission (manual)

The first version cannot use the workflow. Do this once, for example for `0.1.2`:

1. Fork `https://github.com/microsoft/winget-pkgs` into the `aarushvan` account and sync its
   `master` branch with upstream.
2. In the fork, create `manifests/a/aarushvan/Aorta/<version>/` with three files:
   - `aarushvan.Aorta.yaml` and `aarushvan.Aorta.locale.en-US.yaml`: copy them unchanged from this
     directory at the release commit. They already carry the release version.
   - `aarushvan.Aorta.installer.yaml`: the portable ZIP shape that
     [`winget-portable.yml`](../../.github/workflows/winget-portable.yml) validated:

     ```yaml
     # yaml-language-server: $schema=https://aka.ms/winget-manifest.installer.1.10.0.schema.json
     PackageIdentifier: aarushvan.Aorta
     PackageVersion: <version>
     InstallerType: zip
     NestedInstallerType: portable
     NestedInstallerFiles:
       - RelativeFilePath: Aorta\Aorta.exe
         PortableCommandAlias: aorta
     MinimumOSVersion: 10.0.0.0
     UnsupportedOSArchitectures:
       - arm64
     Installers:
       - Architecture: x64
         InstallerUrl: https://github.com/aarushvan/Aorta/releases/download/v<version>/Aorta-<version>-windows-x64.zip
         InstallerSha256: <SHA256SUMS>
     ManifestType: installer
     ManifestVersion: 1.10.0
     ```

     Replace `<version>` with the release version and `<SHA256SUMS>` with the SHA-256 of
     `Aorta-<version>-windows-x64.zip` from the release's `SHA256SUMS.txt`. It must equal
     `architecture.64bit.hash` in [`windows/scoop/aorta.json`](../scoop/aorta.json). Do not
     substitute the Inno Setup executable or its hash.

     `windows/winget-portable/generate.py`, when that directory is present at the release commit,
     writes this three-file set from the same Scoop metadata. If you copy its output instead,
     confirm `InstallerUrl` and `InstallerSha256` against `SHA256SUMS.txt` first; the layout above
     is the reference.
3. Validate on Windows with WinGet 1.10 or newer; it must pass before you continue:

   ```powershell
   winget validate --manifest manifests\a\aarushvan\Aorta\<version>
   ```

4. Commit, push the branch to the fork and open a pull request against
   `microsoft/winget-pkgs` `master`, filling in that repository's pull request template.
5. Wait for the moderator review and the validation pipeline. Answer change requests there; do not
   open a second pull request for the same version.

From the next version on, `winget-release.yml` does this automatically when a stable release is
published. Every version still needs a moderator to merge its pull request.

## Confirming a version is live

Check all of these before calling the version available in WinGet:

1. The merged manifest exists at
   `https://github.com/microsoft/winget-pkgs/tree/master/manifests/a/aarushvan/Aorta/<version>`.
2. After `winget source update`, `winget show aarushvan.Aorta` lists the version on a machine with
   WinGet 1.10 or newer.
3. `winget install aarushvan.Aorta` succeeds from a clean Windows x64 machine.

Only then update the WinGet row in [`docs/RELEASE-ROADMAP.md`](../../docs/RELEASE-ROADMAP.md) and
any install instructions. A green `winget-release.yml` run means a pull request was opened, not
that these checks passed.
