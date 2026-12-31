#!/usr/bin/env python3
"""Unit tests for tools/refresh-packages.py (stdlib unittest)."""

from __future__ import annotations

import hashlib
import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
SCRIPT = REPO_ROOT / "tools" / "refresh-packages.py"
PORTABLE_GENERATOR = REPO_ROOT / "windows" / "winget-portable" / "generate.py"
VERIFIED_011 = REPO_ROOT / "dist" / "verified-011"


def _sha256(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def _write_release(
    release_dir: Path,
    version: str = "0.2.0",
    *,
    unsigned_mac: bool = False,
    include_both_mac: bool = False,
    omit_asset: str | None = None,
    extra_entries: list[tuple[str, bytes]] | None = None,
    sums_lines_override: list[str] | None = None,
) -> dict[str, str]:
    release_dir.mkdir(parents=True, exist_ok=True)
    mac_name = (
        f"Aorta-{version}-macos-arm64-unsigned.dmg"
        if unsigned_mac
        else f"Aorta-{version}-macos-arm64.dmg"
    )
    assets: list[tuple[str, bytes]] = [
        (mac_name, f"mac-{version}".encode()),
        (f"Aorta-{version}-windows-x64.zip", f"zip-{version}".encode()),
        (f"Aorta-Setup-{version}-x64.exe", f"exe-{version}".encode()),
    ]
    if include_both_mac:
        other = (
            f"Aorta-{version}-macos-arm64.dmg"
            if unsigned_mac
            else f"Aorta-{version}-macos-arm64-unsigned.dmg"
        )
        assets.append((other, f"mac-alt-{version}".encode()))
    if extra_entries:
        assets.extend(extra_entries)

    hashes: dict[str, str] = {}
    lines: list[str] = []
    for name, payload in assets:
        if omit_asset == name:
            continue
        (release_dir / name).write_bytes(payload)
        digest = _sha256(payload)
        hashes[name] = digest
        lines.append(f"{digest}  {name}")

    sums_text = "\n".join(sums_lines_override if sums_lines_override is not None else lines) + "\n"
    (release_dir / "SHA256SUMS.txt").write_text(sums_text, encoding="utf-8")
    return hashes


def _run(*args: str) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        [sys.executable, str(SCRIPT), *args],
        capture_output=True,
        text=True,
        check=False,
    )


class RefreshPackagesTests(unittest.TestCase):
    def test_synthetic_signed_release_refreshes_all_manifests(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            rel = tmp_path / "rel"
            out = tmp_path / "out"
            hashes = _write_release(rel, "0.2.0", unsigned_mac=False)

            proc = _run("--release-dir", str(rel), "--output-dir", str(out))
            self.assertEqual(proc.returncode, 0, proc.stderr)

            rb = (out / "mac/homebrew/aorta.rb").read_text(encoding="utf-8")
            self.assertIn('version "0.2.0"', rb)
            self.assertIn(f'sha256 "{hashes["Aorta-0.2.0-macos-arm64.dmg"]}"', rb)
            self.assertIn(
                'url "https://github.com/aarushvan/Aorta/releases/download/v#{version}/Aorta-#{version}-macos-arm64.dmg"',
                rb,
            )

            scoop = json.loads((out / "windows/scoop/aorta.json").read_text(encoding="utf-8"))
            self.assertEqual(scoop["version"], "0.2.0")
            self.assertEqual(
                scoop["architecture"]["64bit"]["url"],
                "https://github.com/aarushvan/Aorta/releases/download/v0.2.0/Aorta-0.2.0-windows-x64.zip",
            )
            self.assertEqual(
                scoop["architecture"]["64bit"]["hash"],
                hashes["Aorta-0.2.0-windows-x64.zip"],
            )
            self.assertIn("$version", scoop["autoupdate"]["architecture"]["64bit"]["url"])

            wg_ver = (out / "windows/winget/aarushvan.Aorta.yaml").read_text(encoding="utf-8")
            wg_loc = (out / "windows/winget/aarushvan.Aorta.locale.en-US.yaml").read_text(encoding="utf-8")
            wg_inst = (out / "windows/winget/aarushvan.Aorta.installer.yaml").read_text(encoding="utf-8")
            self.assertIn("PackageVersion: 0.2.0", wg_ver)
            self.assertIn("PackageVersion: 0.2.0", wg_loc)
            self.assertIn("PackageVersion: 0.2.0", wg_inst)
            self.assertIn(
                "InstallerUrl: https://github.com/aarushvan/Aorta/releases/download/v0.2.0/Aorta-Setup-0.2.0-x64.exe",
                wg_inst,
            )
            self.assertIn(
                f"InstallerSha256: {hashes['Aorta-Setup-0.2.0-x64.exe'].upper()}",
                wg_inst,
            )

            check = _run("--release-dir", str(rel), "--output-dir", str(out), "--check")
            self.assertEqual(check.returncode, 0, check.stderr)

    def test_check_fails_when_manifest_drifts(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            rel = tmp_path / "rel"
            _write_release(rel, "0.2.0")
            check = _run("--release-dir", str(rel), "--output-dir", str(REPO_ROOT), "--check")
            self.assertNotEqual(check.returncode, 0)
            self.assertIn("Manifest check failed", check.stderr)

    def test_fails_closed_on_missing_asset_on_disk(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            rel = tmp_path / "rel"
            out = tmp_path / "out"
            _write_release(rel, "0.2.0")
            (rel / "Aorta-0.2.0-windows-x64.zip").unlink()

            proc = _run("--release-dir", str(rel), "--output-dir", str(out))
            self.assertNotEqual(proc.returncode, 0)
            self.assertIn("Missing required Windows portable ZIP asset on disk", proc.stderr)
            self.assertFalse(out.exists())

    def test_fails_closed_on_missing_sums_entry(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            rel = tmp_path / "rel"
            out = tmp_path / "out"
            _write_release(rel, "0.2.0", omit_asset="Aorta-Setup-0.2.0-x64.exe")
            (rel / "Aorta-Setup-0.2.0-x64.exe").write_bytes(b"exe-0.2.0")

            proc = _run("--release-dir", str(rel), "--output-dir", str(out))
            self.assertNotEqual(proc.returncode, 0)
            self.assertIn("Missing required Windows installer EXE entry", proc.stderr)
            self.assertFalse(out.exists())

    def test_fails_closed_on_checksum_mismatch(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            rel = tmp_path / "rel"
            out = tmp_path / "out"
            _write_release(rel, "0.2.0")
            (rel / "Aorta-0.2.0-macos-arm64.dmg").write_bytes(b"tampered")

            proc = _run("--release-dir", str(rel), "--output-dir", str(out))
            self.assertNotEqual(proc.returncode, 0)
            self.assertIn("SHA-256 mismatch", proc.stderr)
            self.assertFalse(out.exists())

    def test_fails_closed_on_ambiguous_signed_and_unsigned_mac_dmg(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            rel = tmp_path / "rel"
            out = tmp_path / "out"
            _write_release(rel, "0.2.0", unsigned_mac=True, include_both_mac=True)

            proc = _run("--release-dir", str(rel), "--output-dir", str(out))
            self.assertNotEqual(proc.returncode, 0)
            self.assertIn("Ambiguous macOS DMG assets", proc.stderr)
            self.assertFalse(out.exists())

    def test_fails_closed_on_mixed_versions(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            rel = tmp_path / "rel"
            out = tmp_path / "out"
            _write_release(
                rel,
                "0.2.0",
                extra_entries=[("Aorta-0.1.9-windows-x64.zip", b"old")],
            )

            proc = _run("--release-dir", str(rel), "--output-dir", str(out))
            self.assertNotEqual(proc.returncode, 0)
            self.assertIn("Ambiguous release version", proc.stderr)
            self.assertFalse(out.exists())

            proc_pinned = _run(
                "--release-dir", str(rel), "--version", "0.2.0", "--output-dir", str(out)
            )
            self.assertNotEqual(proc_pinned.returncode, 0)
            self.assertIn("Mixed versioned assets", proc_pinned.stderr)
            self.assertFalse(out.exists())

    def test_fails_closed_on_duplicate_sums_entry(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            rel = tmp_path / "rel"
            out = tmp_path / "out"
            hashes = _write_release(rel, "0.2.0")
            sums = rel / "SHA256SUMS.txt"
            dup = f"{hashes['Aorta-0.2.0-windows-x64.zip']}  Aorta-0.2.0-windows-x64.zip\n"
            sums.write_text(sums.read_text(encoding="utf-8") + dup, encoding="utf-8")

            proc = _run("--release-dir", str(rel), "--output-dir", str(out))
            self.assertNotEqual(proc.returncode, 0)
            self.assertIn("duplicate entry", proc.stderr)
            self.assertFalse(out.exists())

    def test_fails_closed_on_conflicting_unversioned_alias(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            rel = tmp_path / "rel"
            out = tmp_path / "out"
            _write_release(
                rel,
                "0.2.0",
                extra_entries=[("Aorta-windows-x64.zip", b"stale-alias")],
            )

            proc = _run("--release-dir", str(rel), "--output-dir", str(out))
            self.assertNotEqual(proc.returncode, 0)
            self.assertIn("Unversioned alias Aorta-windows-x64.zip", proc.stderr)
            self.assertFalse(out.exists())

    def test_fails_closed_on_malformed_sums_line(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            rel = tmp_path / "rel"
            out = tmp_path / "out"
            _write_release(rel, "0.2.0", sums_lines_override=["not-a-valid-checksum-line"])

            proc = _run("--release-dir", str(rel), "--output-dir", str(out))
            self.assertNotEqual(proc.returncode, 0)
            self.assertIn("malformed entry", proc.stderr)
            self.assertFalse(out.exists())

    def test_portable_generator_matches_tested_workflow_schema(self) -> None:
        scoop = json.loads((REPO_ROOT / "windows/scoop/aorta.json").read_text(encoding="utf-8"))
        package_version = scoop["version"]
        zip_metadata = scoop["architecture"]["64bit"]
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp) / "portable"
            proc = subprocess.run(
                [sys.executable, str(PORTABLE_GENERATOR), "--repo-root", str(REPO_ROOT), "--output-dir", str(out)],
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(proc.returncode, 0, proc.stderr)

            version = (out / "aarushvan.Aorta.yaml").read_text(encoding="utf-8")
            installer = (out / "aarushvan.Aorta.installer.yaml").read_text(encoding="utf-8")
            locale = (out / "aarushvan.Aorta.locale.en-US.yaml").read_text(encoding="utf-8")
            self.assertEqual(
                version,
                "\n".join(
                    [
                        "# yaml-language-server: $schema=https://aka.ms/winget-manifest.version.1.10.0.schema.json",
                        "PackageIdentifier: aarushvan.Aorta",
                        f"PackageVersion: {package_version}",
                        "DefaultLocale: en-US",
                        "ManifestType: version",
                        "ManifestVersion: 1.10.0",
                        "",
                    ]
                ),
            )
            self.assertEqual(
                installer,
                "\n".join(
                    [
                        "# yaml-language-server: $schema=https://aka.ms/winget-manifest.installer.1.10.0.schema.json",
                        "PackageIdentifier: aarushvan.Aorta",
                        f"PackageVersion: {package_version}",
                        "InstallerType: zip",
                        "NestedInstallerType: portable",
                        "NestedInstallerFiles:",
                        "  - RelativeFilePath: Aorta\\Aorta.exe",
                        "    PortableCommandAlias: aorta",
                        "MinimumOSVersion: 10.0.0.0",
                        "UnsupportedOSArchitectures:",
                        "  - arm64",
                        "Installers:",
                        "  - Architecture: x64",
                        f"    InstallerUrl: {zip_metadata['url']}",
                        f"    InstallerSha256: {zip_metadata['hash'].upper()}",
                        "ManifestType: installer",
                        "ManifestVersion: 1.10.0",
                        "",
                    ]
                ),
            )
            self.assertIn(f"PackageVersion: {package_version}", locale)
            self.assertIn("ManifestType: defaultLocale", locale)
            self.assertTrue(locale.endswith("\n"))
            for name in (
                "aarushvan.Aorta.yaml",
                "aarushvan.Aorta.installer.yaml",
                "aarushvan.Aorta.locale.en-US.yaml",
            ):
                self.assertEqual((out / name).read_bytes(), (REPO_ROOT / "windows/winget-portable" / name).read_bytes())

            check = subprocess.run(
                [sys.executable, str(PORTABLE_GENERATOR), "--repo-root", str(REPO_ROOT), "--output-dir", str(out), "--check"],
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(check.returncode, 0, check.stderr)

    def test_synthetic_refresh_updates_portable_manifests_from_bundle(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            rel = tmp_path / "rel"
            out = tmp_path / "out"
            hashes = _write_release(rel, "0.2.0")
            proc = _run("--release-dir", str(rel), "--output-dir", str(out))
            self.assertEqual(proc.returncode, 0, proc.stderr)

            base = out / "windows/winget-portable"
            version = (base / "aarushvan.Aorta.yaml").read_text(encoding="utf-8")
            installer = (base / "aarushvan.Aorta.installer.yaml").read_text(encoding="utf-8")
            locale = (base / "aarushvan.Aorta.locale.en-US.yaml").read_text(encoding="utf-8")
            self.assertIn("PackageVersion: 0.2.0", version)
            self.assertIn("PackageVersion: 0.2.0", locale)
            self.assertIn("PackageVersion: 0.2.0", installer)
            self.assertIn(
                "InstallerUrl: https://github.com/aarushvan/Aorta/releases/download/v0.2.0/Aorta-0.2.0-windows-x64.zip",
                installer,
            )
            self.assertIn(
                f"InstallerSha256: {hashes['Aorta-0.2.0-windows-x64.zip'].upper()}",
                installer,
            )
            self.assertIn("InstallerType: zip", installer)
            self.assertIn("NestedInstallerType: portable", installer)
            self.assertIn("RelativeFilePath: Aorta\\Aorta.exe", installer)
            self.assertIn("PortableCommandAlias: aorta", installer)
            check = _run("--release-dir", str(rel), "--output-dir", str(out), "--check")
            self.assertEqual(check.returncode, 0, check.stderr)

    @unittest.skipUnless(VERIFIED_011.is_dir(), "dist/verified-011 not present")
    def test_verified_011_isolated_output(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp) / "manifests"
            proc = _run("--release-dir", str(VERIFIED_011), "--output-dir", str(out))
            self.assertEqual(proc.returncode, 0, proc.stderr)

            rb = (out / "mac/homebrew/aorta.rb").read_text(encoding="utf-8")
            self.assertIn('version "0.1.1"', rb)
            self.assertIn(
                'sha256 "58f4b72edd74824d0ce84ee82ad75773e7c1cec0090b734c6a02d5114f25b308"',
                rb,
            )
            self.assertIn(
                'url "https://github.com/aarushvan/Aorta/releases/download/v#{version}/Aorta-#{version}-macos-arm64-unsigned.dmg"',
                rb,
            )

            scoop = json.loads((out / "windows/scoop/aorta.json").read_text(encoding="utf-8"))
            self.assertEqual(scoop["version"], "0.1.1")
            self.assertEqual(
                scoop["architecture"]["64bit"]["url"],
                "https://github.com/aarushvan/Aorta/releases/download/v0.1.1/Aorta-0.1.1-windows-x64.zip",
            )
            self.assertEqual(
                scoop["architecture"]["64bit"]["hash"],
                "1e4762f100fcbf73acd39165728b817dba43a1fc441fe3a6e89ac8675237e4de",
            )

            wg_ver = (out / "windows/winget/aarushvan.Aorta.yaml").read_text(encoding="utf-8")
            wg_loc = (out / "windows/winget/aarushvan.Aorta.locale.en-US.yaml").read_text(encoding="utf-8")
            wg_inst = (out / "windows/winget/aarushvan.Aorta.installer.yaml").read_text(encoding="utf-8")
            self.assertIn("PackageVersion: 0.1.1", wg_ver)
            self.assertIn("PackageVersion: 0.1.1", wg_loc)
            self.assertIn("PackageVersion: 0.1.1", wg_inst)
            self.assertIn(
                "InstallerUrl: https://github.com/aarushvan/Aorta/releases/download/v0.1.1/Aorta-Setup-0.1.1-x64.exe",
                wg_inst,
            )
            self.assertIn(
                "InstallerSha256: 59CAC56267F6B04D9D98E3DA7E619F852CFA38D881880F47D266067BA7FDD814",
                wg_inst,
            )

            portable_inst = (out / "windows/winget-portable/aarushvan.Aorta.installer.yaml").read_text(encoding="utf-8")
            self.assertIn("PackageVersion: 0.1.1", portable_inst)
            self.assertIn(
                "InstallerUrl: https://github.com/aarushvan/Aorta/releases/download/v0.1.1/Aorta-0.1.1-windows-x64.zip",
                portable_inst,
            )
            self.assertIn(
                "InstallerSha256: 1E4762F100FCBF73ACD39165728B817DBA43A1FC441FE3A6E89AC8675237E4DE",
                portable_inst,
            )

            check = _run("--release-dir", str(VERIFIED_011), "--output-dir", str(out), "--check")
            self.assertEqual(check.returncode, 0, check.stderr)


if __name__ == "__main__":
    unittest.main()
