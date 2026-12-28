# Microsoft Defender false positives

Aorta's Windows v0.1.2 builds are **unsigned**. New, unsigned binaries with little download
reputation are sometimes flagged by Microsoft Defender or SmartScreen even when they are
harmless. This page records the build hygiene we already follow and the steps for getting a
false positive reviewed by Microsoft. The notes below apply to v0.1.2; older v0.1.0/v0.1.1
previews lacked the Aorta-specific version metadata and are not described as having it.

## Build hygiene already in place

- **No UPX or other packer/obfuscator.** `Aorta.exe` is linked by LLD, stripped with
  `llvm-strip --strip-all`, and keeps standard PE sections (`.text`, `.rdata`, `.data`,
  `.pdata`, `.tls`, `.rsrc`, `.reloc`, `.buildid`) with no overlay. The Inno Setup installer is
  not packed either.
- **Embedded PE resources in `Aorta.exe`:** application icon (7 `RT_ICON` entries plus
  `RT_GROUP_ICON`) and a manifest (the code editor runs `asInvoker`, never requests elevation,
  and declares Windows 10+ compatibility plus Per-Monitor-V2 DPI and UTF-8).
  The v0.1.2 artifacts embed Aorta-specific `VERSIONINFO` from `windows/AortaVersion.rc`:
  `CompanyName`/`ProductName` `Aorta`, `FileDescription` `Aorta text and code editor`,
  `InternalName` `Aorta`, `OriginalFilename` `Aorta.exe`, and version `0.1.2` (four-part
  `0.1.2.0`). `Build-Release.ps1` fails the build if `ProductName` or `ProductVersion` does not
  match the release version.
  *Historical note:* the v0.1.0 preview embedded the Blood toolchain's default `VERSIONINFO`
  (`ProductName` `Blood`, version `0.0.23.0`, no `CompanyName`). Report that accurately if
  filing for an old v0.1.0 file.
- **No bundled runtime:** imports are Windows system DLLs only (Win32, DirectWrite/Direct3D,
  shell APIs, and the OS-provided UCRT `api-ms-win-crt-*`), with no `vcruntime`/`msvcp` payload.
- **Quiet installer behavior:** the Inno Setup 6.3+ setup is per-user by default
  (`PrivilegesRequired=lowest`, no UAC), installs no services, drivers, or scheduled tasks, and
  changes no default file associations. Explorer "Open with Aorta" entries and the `PATH`
  entry are optional tasks, both unchecked by default.
- **Optional Authenticode signing:** `Build-Release.ps1` signs `Aorta.exe`, the setup, and the
  generated uninstaller only when `AORTA_SIGN_THUMBPRINT` is configured. Until then the
  preview is unsigned and must never be described as signed.
- **Open source and reproducible from the tag:** source, workflow, installer script, and build
  scripts are all in the repository; `SHA256SUMS.txt` is published with each release.

## Before you report

1. Download the setup or portable ZIP from the GitHub Releases page for the version you are
   installing.
2. Verify its SHA-256 against `SHA256SUMS.txt` from the **same** release:

   ```powershell
   Get-FileHash .\Aorta-Setup-0.1.2-x64.exe -Algorithm SHA256
   # or
   certutil -hashfile .\Aorta-Setup-0.1.2-x64.exe SHA256
   ```

3. If the hash does not match, delete the file and download it again. Do not submit a file whose
   hash does not match `SHA256SUMS.txt`.

## Submit a false positive to Microsoft

1. Open <https://www.microsoft.com/en-us/wdsi/filesubmission> and sign in.
2. Choose the submission type: **Software developer** if you are the Aorta publisher, otherwise
   the appropriate customer option, then select the false-positive / incorrect-detection
   category.
3. Upload the flagged file(s). Usually that is `Aorta.exe` (from the setup's install folder or
   the portable ZIP) or `Aorta-Setup-<version>-x64.exe`. You can add more than one file; include
   the setup as well when Defender flagged it.
4. Fill in the details:
   - Product name and version (`Aorta 0.1.2`), and that this is an unsigned build (or say it is
     signed if you built it with your own signing certificate). Replace the version with the
     actual release you are reporting.
   - The detection name and the Defender security intelligence version, from the Defender
     notification or **Protection history** (`Windows Security` > `Virus & threat protection`).
   - Windows version and architecture (Windows 10/11 x64), and the file's SHA-256.
   - The GitHub Release URL (or direct asset URL) the file came from.
5. In the description, state briefly that Aorta is an open-source text and code editor written
   in Blood, built from the public release tag in GitHub Actions, shipped as an Inno Setup
   installer that installs per-user without administrator rights, uses no UPX or other packer,
   and embeds an application icon, manifest, and Aorta-specific version metadata (`CompanyName`,
   `ProductName`, `FileDescription`, `ProductVersion`). Mention which file was flagged and what
   you were doing when it happened. (For an old v0.1.0 file, state that it embeds the Blood
   toolchain's default `VERSIONINFO` instead.)
6. Submit and keep the submission ID. After Microsoft publishes updated security intelligence,
   update Defender and re-scan the file.

## What to attach or include

- The flagged binary (or both `Aorta.exe` and the setup if both are flagged), or a direct
  download link.
- SHA-256 hash of each flagged file and the matching `SHA256SUMS.txt` entry.
- Detection name, Defender platform version, and security intelligence version.
- Release/tag URL and the date the detection occurred; a screenshot of the detection is helpful.
- A contact email for follow-up and, if relevant, your Authenticode certificate subject when the
  build is signed.

## If a release is still flagged

- Submit each newly flagged version; detection often clears after a version is seen and
  reviewed by Microsoft.
- Sign release binaries with an Authenticode certificate and timestamp when signing becomes
  available. Version metadata is already populated for v0.1.2 (`CompanyName`, `FileDescription`,
  `ProductName`, `ProductVersion`); keep it in step with future release tags.
- Never rename, obfuscate, or pack the binaries to avoid detection; change the build only to
  fix real issues.
- For user-side false positives, add an exclusion only as a last resort after reporting, and
  never recommend disabling Defender globally.

See [windows/INSTALLER-NOTES.md](../windows/INSTALLER-NOTES.md) and
[windows/README.md](../windows/README.md) for the installer and build details.
