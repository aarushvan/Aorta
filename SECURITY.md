# Security Policy

## Supported versions

Aorta is pre-1.0. Security fixes target the latest published preview release and the `main` branch.

## Reporting a vulnerability

If you find a security issue in Aorta (path traversal in VSIX unpacking or file operations, command injection, unsafe save handling, etc.), please report it privately via [GitHub Security Advisories](https://github.com/aarushvan/Aorta/security/advisories/new) rather than opening a public issue.

Include the Aorta version or commit SHA, your OS, and minimal reproduction steps.

## Verifying downloads (SHA-256)

The [0.1.0 preview release](https://github.com/aarushvan/Aorta/releases/tag/v0.1.0) ships four payload assets — `Aorta-Setup-0.1.0-x64.exe`, `Aorta-0.1.0-windows-x64.zip`, `Aorta-0.1.0-macos-arm64-unsigned.dmg`, and `Aorta-0.1.0-source.zip` — plus a `SHA256SUMS.txt` covering all four. The one-line installers ([`install.ps1`](install.ps1) and [`install.sh`](install.sh)) verify direct downloads against that file and abort on mismatch. Always download `SHA256SUMS.txt` from the same release as the artifact, and review the installer script before piping it to a shell if you prefer a manual install.

To verify a manual download (replace `<version>` with the release version; signed macOS releases use `Aorta-<version>-macos-arm64.dmg` without the `-unsigned` suffix):

**Windows (PowerShell):**

```powershell
Get-FileHash .\Aorta-Setup-<version>-x64.exe -Algorithm SHA256
# Compare with the matching line in SHA256SUMS.txt from the same release.
```

**macOS (Terminal):**

```bash
shasum -a 256 Aorta-0.1.0-macos-arm64-unsigned.dmg
# 0.1.0 expected: 04d39e3648fbf567f63ff5fa066dc568092f00bfe2f89185d6388acf3ff31600
# Or compare with the matching line in SHA256SUMS.txt from the same release.
```

## Signing status

- **Windows** uses Authenticode when configured. The 0.1.0 Windows preview is **unsigned** and may trigger SmartScreen (click **More info → Run anyway** if Windows protects your PC). Compare its checksum with `SHA256SUMS.txt` from the same release before running it.
- **macOS** uses Developer ID signing and notarization for signed releases. The 0.1.0 macOS preview is **ad-hoc signed, not notarized**: it is published as `Aorta-0.1.0-macos-arm64-unsigned.dmg`, clearly labeled `-unsigned`, and Gatekeeper will warn or block it on first launch. Open Aorta once, then allow it under **System Settings → Privacy & Security → Open Anyway**, or run `xattr -dr com.apple.quarantine /Applications/Aorta.app`. Developer ID signing and notarization are still pending. Compare its checksum with `SHA256SUMS.txt` from the same release before opening it.

## Built-in security boundaries

- **No extension code execution.** Aorta has no JavaScript extension host. VSIX packages are unpacked with path-traversal and size limits, and only data-driven contributions (themes, grammars, snippets, languages, icon themes) are read.
- **Workspace Trust (Restricted Mode).** Untrusted folders restrict automatic execution of workspace tasks, debug adapters, and language servers.
- **Network activity.** Aorta 0.1.0 has no automatic update checks. The 0.1.1 preview checks the latest release on GitHub at Windows startup or up to once a day on installed Macs. Set `AORTA_NO_UPDATE_CHECK=1` before launching to disable automatic checks. The check sends no workspace contents and installs nothing. Git, extensions, and language servers may contact their own services.
- **Safe saves & integrity checks.** Saves verify original bytes before publishing and preserve file metadata (`ReplaceFileW` on Windows for ACLs, ADS, and creation time; `fcopyfile` on macOS for extended attributes and ACLs), followed by post-save read-back verification (`fileintegrity`) and leftover recovery cleanup (`interruptsave`). Because neither Windows nor POSIX provides an atomic compare-and-replace syscall, a concurrent external write landing during the final replacement interval can still be overwritten. See [`core/disk.blood`](core/disk.blood).
