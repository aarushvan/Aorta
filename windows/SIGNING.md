# Optional SignPath signing for Windows releases

[`.github/workflows/signpath.yml`](../.github/workflows/signpath.yml) is an **optional, manual-only**
SignPath approval path for Windows releases. It is not active or configured by being committed: it
requires the protected GitHub Environment, SignPath project and approved secrets below, plus a
successful approved run. Until then, public Windows builds remain unsigned (see
[`RELEASE-ROADMAP.md`](../docs/RELEASE-ROADMAP.md) and [`RELEASING.md`](../docs/RELEASING.md)).

The workflow never publishes, creates or edits a GitHub Release, pushes a commit, or submits to a
store. It uploads only an internal workflow artifact.

## Trust model

- **Manual only.** The only trigger is `workflow_dispatch`; there is no `push`, `pull_request`,
  `release` or schedule trigger.
- **Trusted default branch only.** The job is skipped unless dispatched on `refs/heads/main`, and
  the first step asserts the same context. The workflow and its commands come from
  `github.workflow_sha` on `main`.
- **Verified tag and release.** `tag` must look like `v1.2.3` (pre-release suffixes allowed), be an
  ancestor of `origin/main`, and have a published (non-draft) GitHub Release containing both
  `Aorta-<version>-windows-x64.zip` and `Aorta-Setup-<version>-x64.exe`. The tagged commit's
  `package.blood` version must equal `<version>`. The job checks out that exact commit.
- **Least privilege.** `permissions: contents: read` and `actions: read` only. There is no
  `contents: write`, `id-token: write` or release-upload step.
- **Pinned inputs.** The SignPath action is pinned to
  `SignPath/github-action-submit-signing-request@c92b958760219087e01f8d67a1669ed57afe2627`
  (`v2`, verified with `gh api repos/SignPath/github-action-submit-signing-request/git/ref/tags/v2`).
  Checkout and upload-artifact are also pinned to full SHAs. Blood `0.0.23` and llvm-mingw are
  downloaded from fixed release URLs and checked against their SHA-256 before use.
- **Approved secrets only.** The job runs in the `windows-signing` GitHub Environment. Configure
  required reviewers there so `SIGNPATH_API_TOKEN` and `SIGNPATH_ORGANIZATION_ID` are not exposed
  until a reviewer approves the run. Missing secrets fail before any build or signing request.

## One-time setup

1. Create the GitHub Environment **`windows-signing`** (Settings → Environments). Restrict deployment
   branches to `main` and add **required reviewers** (and optionally a wait timer).
2. Add these **Environment secrets** to `windows-signing` (do not use repository-wide secrets):

   | Secret | Value |
   | --- | --- |
   | `SIGNPATH_API_TOKEN` | SignPath REST API token with submitter permission for the project and policy. |
   | `SIGNPATH_ORGANIZATION_ID` | SignPath organization ID. |

   No certificate, private key, HSM password or code-signing secret is stored in this repository.
   Never commit the API token or print it in a run.

3. In SignPath, use the GitHub.com trusted build system, link it to the project, and create:

   | Setting | Value |
   | --- | --- |
   | Project slug | `aorta` |
   | Signing policy slug | `release-signing` |
   | Artifact configuration slug (first request) | `aorta-app-exe` |
   | Artifact configuration slug (second request) | `aorta-installer` |

   Add manual approval to the `release-signing` policy as appropriate. `aorta-app-exe` signs the
   uploaded `Aorta.exe`; `aorta-installer` signs the uploaded versioned setup. Both submissions are
   uploaded as GitHub workflow artifacts, which SignPath presents as a root ZIP:

   ```xml
   <!-- aorta-app-exe -->
   <artifact-configuration xmlns="http://signpath.io/artifact-configuration/v1">
     <zip-file>
       <pe-file path="Aorta.exe">
         <authenticode-sign />
       </pe-file>
     </zip-file>
   </artifact-configuration>
   ```

   ```xml
   <!-- aorta-installer -->
   <artifact-configuration xmlns="http://signpath.io/artifact-configuration/v1">
     <zip-file>
       <pe-file path="Aorta-Setup-*.exe">
         <authenticode-sign />
       </pe-file>
     </zip-file>
   </artifact-configuration>
   ```

## What a run does

Actions → **Sign Windows release with SignPath (manual approval)** → **Run workflow** → branch
`main` → published tag such as `v0.1.2`.

1. Verifies `main`, the tag, published release assets and version, then checks out the tag commit.
2. Builds the unsigned release with `windows/Build-Release.ps1` using the pinned toolchains and
   records the unsigned input hashes.
3. Submits `Aorta.exe` in the first SignPath request and asserts the returned executable has
   `Valid` Authenticode and the tag's `Aorta` version metadata.
4. Rebuilds the versioned portable ZIP around the signed `Aorta.exe`, then compiles the versioned
   Inno Setup installer with that signed executable as its payload (nested signing: app first,
   installer second).
5. Submits the second-stage installer in the second SignPath request.
6. Asserts both signed results have `Valid` Authenticode with the same signer certificate, version
   metadata matches the tag, the portable ZIP member equals the signed executable, and a silent
   per-user install into a temp directory contains exactly the signed executable (then uninstalls).
7. Uploads only the verified archive as workflow artifact **`aorta-windows-signed-<tag>`**
   (14-day retention): the versioned ZIP, versioned setup, `PROVENANCE.txt`, `build-info.txt` and
   `SHA256SUMS.txt`.

## Verifying and shipping

Download the artifact from the approved run page or:

```sh
gh run download <run-id> --repo aarushvan/Aorta -n aorta-windows-signed-<tag> -D aorta-signed
cd aorta-signed
shasum -a 256 -c SHA256SUMS.txt
```

On Windows:

```powershell
Get-AuthenticodeSignature .\Aorta-Setup-<version>-x64.exe | Format-List Status, StatusMessage, SignerCertificate
Expand-Archive .\Aorta-<version>-windows-x64.zip .\portable
Get-AuthenticodeSignature .\portable\Aorta\Aorta.exe | Format-List Status, StatusMessage, SignerCertificate
```

Both must report `Status : Valid`. To publish, a maintainer uploads the verified files through the
normal reviewed release process after checking `PROVENANCE.txt` and `build-info.txt` against the
tag commit. The workflow itself never does that.

## Limits and claims

- **The generated uninstaller is unsigned.** Inno Setup creates `unins000.exe` at install time and
  `SignedUninstaller=yes` needs a compile-time `SignTool` with certificate access. The SignPath
  GitHub action signs submitted artifacts after the build, so it cannot sign that generated
  uninstaller. The installer and installed `Aorta.exe` are validly signed; do not claim the
  uninstaller is signed.
- **Only the submitted artifacts are signed.** This does not sign existing GitHub Release assets,
  MSIX, Scoop/WinGet packages, nightly builds or macOS artifacts.
- **SmartScreen reputation is not automatic.** A valid new certificate signature may still show a
  warning until reputation accrues. Never describe an unsigned or unrun path as signed, active or
  approved.
- SignPath holds the certificate and timestamping configuration. If the SignPath project, policy,
  approval or certificate is unavailable or expires, the workflow fails closed and uploads nothing.
