# Signing and notarizing a macOS release

[`mac/build-dmg.sh`](build-dmg.sh) already knows how to build, Developer ID sign, notarize and
staple Aorta.app and its DMG. [`.github/workflows/notarize.yml`](../.github/workflows/notarize.yml)
runs that public release path manually on a GitHub-hosted Apple silicon runner, then re-verifies the
stapled DMG and uploads it as a **workflow artifact**. It does not publish, create or edit a GitHub
Release, push a commit, or write to any registry.

The workflow has not been run against Apple's services yet: it needs the signing secrets below.
Until then, public releases keep using the `-unsigned` ad-hoc DMG described in
[`SECURITY.md`](../SECURITY.md) and [`PACKAGING.md`](PACKAGING.md).

## Trust model

- **Manual only.** The only trigger is `workflow_dispatch`. There is no `push`, `pull_request`,
  `release` or schedule trigger.
- **Trusted default branch only.** The job is skipped unless the dispatch runs on
  `refs/heads/main`, and the first step asserts the same context. The workflow file and
  `mac/build-dmg.sh` command come from `github.workflow_sha` on `main`.
- **Verified tag.** `tag` must look like `v1.2.3` (pre-release suffixes allowed), the tag must
  exist on `origin`, its commit must be an ancestor of `origin/main`, and it must have an already
  published (non-draft) GitHub Release. The job then checks out and builds exactly that tag commit.
- **Pinned inputs.** Actions are pinned to full commit SHAs. The Blood `0.0.23` archive is
  downloaded from its fixed release URL and checked against its SHA-256
  (`f211878a…e34355`) before use. No third-party install script is piped to a shell.
- **Least privilege.** `permissions: contents: read` only. There is no `contents: write`,
  `packages: write`, `id-token: write` or release-upload step.
- **Dedicated secrets.** The job runs in the `macos-release` GitHub Environment. It accepts only
  the six `MACOS_*` secrets below; it does not read generic `APPLE_*`, `CSC_*` or repository-wide
  tokens.

## One-time setup

1. Create the GitHub Environment **`macos-release`** (Settings → Environments). Restrict its
   deployment branches to `main` and add required reviewers if you want a second approval before
   a signing run.
2. Add these **Environment secrets** (repository secrets of the same name also work, but are
   visible to every job in the repository):

   | Secret | Value |
   | --- | --- |
   | `MACOS_SIGNING_IDENTITY` | Full identity name, for example `Developer ID Application: Example Corp (ABCDE12345)`. |
   | `MACOS_SIGNING_P12_BASE64` | Base64 of a password-protected `.p12` holding the Developer ID Application certificate, its private key and the Apple WWDR intermediates. |
   | `MACOS_SIGNING_P12_PASSWORD` | Password for that `.p12`. |
   | `MACOS_NOTARY_KEY_ID` | App Store Connect API key ID (the `XXXXXXXXXX` in `AuthKey_XXXXXXXXXX.p8`). |
   | `MACOS_NOTARY_ISSUER_ID` | Issuer ID of the App Store Connect team API key (UUID). |
   | `MACOS_NOTARY_KEY_P8_BASE64` | Base64 of the `AuthKey_XXXXXXXXXX.p8` private key. |

   No Apple ID, app-specific password, Team ID or certificates are stored in the repository.
   The API key needs permission to use the notary service (the Developer team key works).

3. Prepare the values locally on the release Mac:

   ```sh
   # Developer ID Application identity exported from Keychain Access as a .p12, then:
   openssl base64 -A -in DeveloperIDApplication.p12 -out DeveloperIDApplication.p12.b64
   openssl base64 -A -in AuthKey_XXXXXXXXXX.p8 -out AuthKey_XXXXXXXXXX.p8.b64
   security find-identity -v -p codesigning   # copy the exact "Developer ID Application: ..." name
   ```

   Paste the single-line `.b64` contents into the two `*_BASE64` secrets, then delete the local
   `.b64` files (`rm -P`). Never commit a `.p12`, `.p8`, password, or base64 copy.

## Running it

Actions → **Sign and notarize macOS release** → **Run workflow** → choose branch **`main`**, enter a
published release tag such as `v0.1.2`, and run. A dispatch from any other branch or from a tag is
skipped by the job condition. The run takes roughly 10–20 minutes: compiling Aorta, two notary
submissions (app archive and DMG), and stapling.

The workflow then:

1. Creates a random-password temporary keychain under `$RUNNER_TEMP`, imports the `.p12` into it,
   and stores the notary credentials in it with `xcrun notarytool store-credentials --keychain`.
   The identity is only trusted for `codesign`/`security` (plus a partition-list entry), and the
   temporary keychain is prepended to the runner's keychain search list so `build-dmg.sh` can use
   it without changing the script.
2. Runs `mac/build-dmg.sh` with `AORTA_SIGN_APP` and `AORTA_NOTARY_PROFILE` set, producing
   `dist/macos-arm64/Aorta-<version>-macos-arm64.dmg` (not the `-unsigned` name).
3. In an `always()` step, restores the original keychain search list, deletes the temporary
   keychain (and with it the imported identity and notary profile), and removes the temporary
   directory and `.p8`/`.p12` files. The cleanup step runs even if the build fails.
4. Re-checks the DMG outside the secret-bearing steps: `SHA256SUMS.txt`, `build-info.txt` showing
   `release_kind=public`, `signing=developer-id+notarized`, `notarized=true`, the tag's commit and
   a clean source tree; `codesign --verify` on the DMG; `xcrun stapler validate` on the DMG;
   `spctl` assessment; then mounts the DMG read-only and repeats signature, Developer ID authority,
   Team ID, `stapler validate` and `spctl` checks on the enclosed `Aorta.app`.
5. Uploads only the verified DMG, `SHA256SUMS.txt` and `build-info.txt` as the workflow artifact
   `aorta-macos-signed-<tag>` (14-day retention). If any check fails, nothing is uploaded.

Secrets are passed only as step-scoped environment variables to the keychain step and (identity
name only) the build step. Workflow expressions never interpolate secret values into shell source,
and no step echoes them; the artifact-upload step has no secret environment.

## Verifying and shipping the artifact

Download the artifact from the run page or with:

```sh
gh run download <run-id> --repo aarushvan/Aorta -n aorta-macos-signed-<tag> -D aorta-signed
cd aorta-signed
shasum -a 256 -c SHA256SUMS.txt
codesign --verify --verbose=2 Aorta-<version>-macos-arm64.dmg
xcrun stapler validate Aorta-<version>-macos-arm64.dmg
spctl -a -t open --context context:primary-signature -vv Aorta-<version>-macos-arm64.dmg
```

To make it a public release, a maintainer uploads that DMG, `SHA256SUMS.txt` and `build-info.txt`
through the normal reviewed release process after confirming the tag commit in `build-info.txt`
matches the release. The workflow itself never does that.

## If a run fails

- **Missing-secret error:** add the named secret to the `macos-release` environment; values are
  never printed.
- **Identity not found:** `MACOS_SIGNING_IDENTITY` must match the certificate exactly, including
  Team ID; the certificate and key must both be inside the `.p12`.
- **Notary credential or rejection error:** check the API key ID, issuer ID, `.p8` contents and
  that the key is active for the team. `notarytool` logs are available from the run log; they do
  not contain the key material.
- **Verification error after cleanup:** the DMG was not stapled or notarized correctly and is not
  uploaded.

To rotate credentials, replace the affected environment secret; the next run creates a fresh
keychain and profile. Revoke a leaked certificate in the Apple Developer portal and an API key in
App Store Connect, then replace the corresponding secret. Because no credential is stored in the
repository, rotation needs no code change.
