#!/usr/bin/env python3
"""Generate WinGet portable ZIP manifests from repo Scoop/WinGet metadata.

Stdlib-only generator matching the schema validated by the
.github/workflows/winget-portable.yml smoke test (WinGet manifest 1.10.0).
"""

from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path
from typing import Dict, Optional, Sequence

MANIFEST_SCHEMA_VERSION = "1.10.0"
DEFAULT_LOCALE = "en-US"
MINIMUM_OS_VERSION = "10.0.0.0"

SCOOP_REL = Path("windows/scoop/aorta.json")
WINGET_VERSION_REL = Path("windows/winget/aarushvan.Aorta.yaml")
WINGET_LOCALE_REL = Path("windows/winget/aarushvan.Aorta.locale.en-US.yaml")
WINGET_PORTABLE_DIR_REL = Path("windows/winget-portable")


class PortableManifestError(RuntimeError):
    """Raised when inputs cannot produce a valid portable manifest set."""


def _read_scalar(text: str, key: str, label: str) -> str:
    pattern = re.compile(rf"(?m)^{re.escape(key)}:[ \t]*(\S+)[ \t]*$")
    matches = list(pattern.finditer(text))
    if len(matches) != 1:
        raise PortableManifestError(f"Expected exactly 1 match for {label}, found {len(matches)}")
    return matches[0].group(1)


def _replace_scalar(text: str, key: str, value: str, label: str) -> str:
    pattern = re.compile(rf"(?m)^({re.escape(key)}:[ \t]*)(\S+)[ \t]*$")
    matches = list(pattern.finditer(text))
    if len(matches) != 1:
        raise PortableManifestError(f"Expected exactly 1 match for {label}, found {len(matches)}")
    match = matches[0]
    return text[: match.start()] + f"{match.group(1)}{value}" + text[match.end() :]


def _portable_targets(scoop_text: str, version_text: str, locale_text: str) -> Dict[str, object]:
    try:
        scoop = json.loads(scoop_text)
    except json.JSONDecodeError as exc:
        raise PortableManifestError(f"Invalid Scoop JSON manifest: {exc}") from exc
    if not isinstance(scoop, dict):
        raise PortableManifestError("Scoop manifest root must be a JSON object")

    version = scoop.get("version")
    if not isinstance(version, str) or not version:
        raise PortableManifestError("Scoop manifest missing string 'version'")

    arch = scoop.get("architecture")
    if not isinstance(arch, dict) or not isinstance(arch.get("64bit"), dict):
        raise PortableManifestError("Scoop manifest missing 'architecture.64bit' object")
    arch64 = arch["64bit"]
    url = arch64.get("url")
    sha = arch64.get("hash")
    if not isinstance(url, str) or not url.startswith("https://"):
        raise PortableManifestError("Scoop manifest 'architecture.64bit.url' must be an HTTPS URL")
    if not isinstance(sha, str) or not re.fullmatch(r"[0-9a-fA-F]{64}", sha):
        raise PortableManifestError("Scoop manifest 'architecture.64bit.hash' must be a SHA-256 hex digest")
    extract_dir = arch64.get("extract_dir")
    if not isinstance(extract_dir, str) or not extract_dir:
        raise PortableManifestError("Scoop manifest missing string 'architecture.64bit.extract_dir'")
    extract_parts = extract_dir.replace("\\", "/").split("/")
    if extract_dir.startswith("/") or any(p in ("", ".", "..") for p in extract_parts):
        raise PortableManifestError(f"Scoop manifest has unsafe extract_dir: {extract_dir!r}")

    bins = scoop.get("bin")
    if not isinstance(bins, list) or len(bins) != 1:
        raise PortableManifestError("Scoop manifest must declare exactly one 'bin' entry")
    bin_entry = bins[0]
    if isinstance(bin_entry, str):
        exe_name = bin_entry
        alias = Path(bin_entry).stem.lower()
    elif (
        isinstance(bin_entry, list)
        and len(bin_entry) == 2
        and isinstance(bin_entry[0], str)
        and isinstance(bin_entry[1], str)
    ):
        exe_name, alias = bin_entry
    else:
        raise PortableManifestError("Scoop manifest 'bin' entry must be a string or [exe, alias] pair")
    if not exe_name or "/" in exe_name or "\\" in exe_name or exe_name in (".", ".."):
        raise PortableManifestError(f"Scoop manifest has unsupported bin executable: {exe_name!r}")
    if not alias or not re.fullmatch(r"[A-Za-z0-9._-]+", alias):
        raise PortableManifestError(f"Scoop manifest has unsupported bin alias: {alias!r}")

    pkg_id = _read_scalar(version_text, "PackageIdentifier", "version PackageIdentifier")
    loc_pkg_id = _read_scalar(locale_text, "PackageIdentifier", "locale PackageIdentifier")
    if pkg_id != loc_pkg_id:
        raise PortableManifestError(
            f"PackageIdentifier mismatch between version and locale manifests ({pkg_id!r} != {loc_pkg_id!r})"
        )
    manifest_type = _read_scalar(version_text, "ManifestType", "version ManifestType")
    if manifest_type != "version":
        raise PortableManifestError(f"Expected version ManifestType 'version', got {manifest_type!r}")
    loc_manifest_type = _read_scalar(locale_text, "ManifestType", "locale ManifestType")
    if loc_manifest_type != "defaultLocale":
        raise PortableManifestError(f"Expected locale ManifestType 'defaultLocale', got {loc_manifest_type!r}")
    manifest_ver = _read_scalar(version_text, "ManifestVersion", "version ManifestVersion")
    loc_manifest_ver = _read_scalar(locale_text, "ManifestVersion", "locale ManifestVersion")
    if manifest_ver != loc_manifest_ver:
        raise PortableManifestError(
            f"ManifestVersion mismatch between version and locale manifests ({manifest_ver!r} != {loc_manifest_ver!r})"
        )
    if manifest_ver != MANIFEST_SCHEMA_VERSION:
        raise PortableManifestError(
            f"Portable manifests require ManifestVersion {MANIFEST_SCHEMA_VERSION}, got {manifest_ver!r}"
        )
    version_yaml_ver = _read_scalar(version_text, "PackageVersion", "version PackageVersion")
    locale_ver = _read_scalar(locale_text, "PackageVersion", "locale PackageVersion")
    if not (version == version_yaml_ver == locale_ver):
        raise PortableManifestError(
            "PackageVersion mismatch between Scoop, version, and locale manifests "
            f"({version!r}, {version_yaml_ver!r}, {locale_ver!r})"
        )

    relative_exe = "\\".join((*extract_parts, exe_name))
    return {
        "package_id": pkg_id,
        "version": version,
        "manifest_version": manifest_ver,
        "url": url,
        "sha256": sha.upper(),
        "relative_exe": relative_exe,
        "alias": alias,
    }


def render_portable_manifests(
    scoop_text: str,
    version_text: str,
    locale_text: str,
) -> Dict[str, str]:
    """Render the three portable manifest files keyed by filename."""
    data = _portable_targets(scoop_text, version_text, locale_text)
    pkg_id = str(data["package_id"])
    version = str(data["version"])
    manifest_ver = str(data["manifest_version"])
    relative_exe = str(data["relative_exe"])
    alias = str(data["alias"])
    url = str(data["url"])
    sha256 = str(data["sha256"])

    version_manifest = "\n".join(
        [
            f"# yaml-language-server: $schema=https://aka.ms/winget-manifest.version.{manifest_ver}.schema.json",
            f"PackageIdentifier: {pkg_id}",
            f"PackageVersion: {version}",
            f"DefaultLocale: {DEFAULT_LOCALE}",
            "ManifestType: version",
            f"ManifestVersion: {manifest_ver}",
            "",
        ]
    )

    installer_manifest = "\n".join(
        [
            f"# yaml-language-server: $schema=https://aka.ms/winget-manifest.installer.{manifest_ver}.schema.json",
            f"PackageIdentifier: {pkg_id}",
            f"PackageVersion: {version}",
            "InstallerType: zip",
            "NestedInstallerType: portable",
            "NestedInstallerFiles:",
            f"  - RelativeFilePath: {relative_exe}",
            f"    PortableCommandAlias: {alias}",
            f"MinimumOSVersion: {MINIMUM_OS_VERSION}",
            "UnsupportedOSArchitectures:",
            "  - arm64",
            "Installers:",
            "  - Architecture: x64",
            f"    InstallerUrl: {url}",
            f"    InstallerSha256: {sha256}",
            "ManifestType: installer",
            f"ManifestVersion: {manifest_ver}",
            "",
        ]
    )

    locale_manifest = _replace_scalar(
        locale_text, "PackageVersion", version, "locale PackageVersion"
    )
    if not locale_manifest.endswith("\n"):
        locale_manifest += "\n"

    return {
        f"{pkg_id}.yaml": version_manifest,
        f"{pkg_id}.installer.yaml": installer_manifest,
        f"{pkg_id}.locale.{DEFAULT_LOCALE}.yaml": locale_manifest,
    }


def _atomic_write_text(path: Path, content: str) -> None:
    tmp = path.with_name(f".{path.name}.tmp")
    tmp.write_text(content, encoding="utf-8", newline="\n")
    tmp.replace(path)


def parse_args(argv: Optional[Sequence[str]] = None) -> argparse.Namespace:
    repo_root = Path(__file__).resolve().parent.parent.parent
    parser = argparse.ArgumentParser(
        description="Generate WinGet portable ZIP manifests from Scoop and WinGet metadata."
    )
    parser.add_argument("--repo-root", type=Path, default=repo_root)
    parser.add_argument(
        "--output-dir",
        type=Path,
        default=None,
        help="Output directory (default: <repo-root>/windows/winget-portable).",
    )
    parser.add_argument(
        "--check",
        action="store_true",
        help="Check that output files already match without writing.",
    )
    return parser.parse_args(argv)


def main(argv: Optional[Sequence[str]] = None) -> int:
    args = parse_args(argv)
    repo_root = args.repo_root.resolve()
    output_dir = (args.output_dir.resolve() if args.output_dir is not None else repo_root / WINGET_PORTABLE_DIR_REL)
    try:
        texts = {}
        for rel in (SCOOP_REL, WINGET_VERSION_REL, WINGET_LOCALE_REL):
            path = repo_root / rel
            if not path.is_file():
                raise PortableManifestError(f"Missing input manifest: {path}")
            texts[rel] = path.read_text(encoding="utf-8")
        rendered = render_portable_manifests(
            texts[SCOOP_REL], texts[WINGET_VERSION_REL], texts[WINGET_LOCALE_REL]
        )
        if args.check:
            problems = []
            for name, content in sorted(rendered.items()):
                dest = output_dir / name
                if not dest.exists():
                    problems.append(f"missing: {dest}")
                elif dest.read_text(encoding="utf-8") != content:
                    problems.append(f"out of date: {dest}")
            if problems:
                raise PortableManifestError("; ".join(problems))
            print(f"OK: {len(rendered)} portable manifests in {output_dir} are current")
            return 0
        output_dir.mkdir(parents=True, exist_ok=True)
        for name, content in sorted(rendered.items()):
            dest = output_dir / name
            _atomic_write_text(dest, content)
            print(f"wrote: {dest}")
        return 0
    except PortableManifestError as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
