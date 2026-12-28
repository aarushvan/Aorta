# Security Policy

## Supported versions

Aorta is pre-1.0. Security fixes target the latest published preview release and the `main` branch.

## Reporting a vulnerability

If you find a security issue in Aorta (path traversal in VSIX unpacking or file operations, command injection, unsafe save handling, etc.), please report it privately via [GitHub Security Advisories](https://github.com/aarushvan/Aorta/security/advisories/new) rather than opening a public issue.

Include the Aorta version or commit SHA, your OS, and minimal reproduction steps.

## Verifying downloads (SHA-256)

The [0.1.0 Windows preview](https://github.com/aarushvan/Aorta/releases/tag/v0.1.0) ships `Aorta-0.1.0-windows-x64.zip`, `Aorta-Setup-0.1.0-x64.exe`, `Aorta-0.1.0-source.zip`, and a `SHA256SUMS.txt` covering all three. The one-line installers ([`install.ps1`](install.ps1) and [`install.sh`](install.sh)) verify direct downloads against that file and abort on mismatch. Always download `SHA256SUMS.txt` from the same release as the artifact, and review the installer script before piping it to a shell if you prefer a manual install.

To verify a manual download (replace `<version>` with the release version):

**Windows (PowerShell):**

```powershell
Get-FileHash .\Aorta-Setup-<version>-x64.exe -Algorithm SHA256
# Compare with the matching line in SHA256SUMS.txt from the same release.
```

**macOS (Terminal):**

```bash
shasum -a 256 Aorta-<version>-macos-arm64.dmg
# Compare with the matching line in SHA256SUMS.txt from the same release.
```

## Signing status

- **Windows** uses Authenticode when configured. The 0.1.0 Windows preview is **unsigned** and may trigger SmartScreen. Compare its checksum with `SHA256SUMS.txt` from the same release before running it.
- **macOS** uses Developer ID signing and notarization for public DMGs. No public macOS binary is published yet; internal DMGs carry the `-unsigned` suffix, have an ad-hoc signature, and are never uploaded to Releases. Until signed and notarized builds ship, macOS users build locally from the source ZIP.

## Built-in security boundaries

- **No extension code execution.** Aorta has no JavaScript extension host. VSIX packages are unpacked with path-traversal and size limits, and only data-driven contributions (themes, grammars, snippets, languages, icon themes) are read.
- **Workspace Trust (Restricted Mode).** Untrusted folders restrict automatic execution of workspace tasks, debug adapters, and language servers.
- **No telemetry or auto-update.** Aorta makes no background network calls except explicit user actions (e.g., installing a VSIX from OpenVSX or running Git commands).
- **Safe saves & integrity checks.** Saves verify original bytes before publishing and preserve file metadata (`ReplaceFileW` on Windows for ACLs, ADS, and creation time; `fcopyfile` on macOS for extended attributes and ACLs), followed by post-save read-back verification (`fileintegrity`) and leftover recovery cleanup (`interruptsave`). Because neither Windows nor POSIX provides an atomic compare-and-replace syscall, a concurrent external write landing during the final replacement interval can still be overwritten. See [`core/disk.blood`](core/disk.blood).
