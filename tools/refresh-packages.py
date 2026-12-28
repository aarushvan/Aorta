#!/usr/bin/env python3
"""Refresh Homebrew, Scoop, and WinGet package manifests from release assets.

Stdlib-only tool that validates a release directory's SHA256SUMS.txt against
the actual versioned release assets on disk, fails closed on any missing,
corrupt, mismatched, or ambiguous input, and atomically refreshes all five
package manifests together (either in place or into an isolated output tree).
"""

from __future__ import annotations

import argparse
import hashlib
import importlib.util
import json
import os
import re
import sys
import tempfile
from dataclasses import dataclass
from pathlib import Path
from typing import Dict, List, Optional, Sequence, Tuple

DEFAULT_GITHUB_REPO = "aarushvan/Aorta"

HOMEBREW_REL = Path("mac/homebrew/aorta.rb")
SCOOP_REL = Path("windows/scoop/aorta.json")
WINGET_VERSION_REL = Path("windows/winget/aarushvan.Aorta.yaml")
WINGET_LOCALE_REL = Path("windows/winget/aarushvan.Aorta.locale.en-US.yaml")
WINGET_INSTALLER_REL = Path("windows/winget/aarushvan.Aorta.installer.yaml")
WINGET_PORTABLE_DIR_REL = Path("windows/winget-portable")
WINGET_PORTABLE_VERSION_REL = WINGET_PORTABLE_DIR_REL / "aarushvan.Aorta.yaml"
WINGET_PORTABLE_LOCALE_REL = WINGET_PORTABLE_DIR_REL / "aarushvan.Aorta.locale.en-US.yaml"
WINGET_PORTABLE_INSTALLER_REL = WINGET_PORTABLE_DIR_REL / "aarushvan.Aorta.installer.yaml"

ALL_MANIFEST_RELS: Tuple[Path, ...] = (
    HOMEBREW_REL,
    SCOOP_REL,
    WINGET_VERSION_REL,
    WINGET_LOCALE_REL,
    WINGET_INSTALLER_REL,
    WINGET_PORTABLE_VERSION_REL,
    WINGET_PORTABLE_LOCALE_REL,
    WINGET_PORTABLE_INSTALLER_REL,
)

_PORTABLE_GENERATOR_PATH = Path(__file__).resolve().parent.parent / "windows" / "winget-portable" / "generate.py"
_PORTABLE_GENERATOR = None


def _portable_generator():
    global _PORTABLE_GENERATOR
    if _PORTABLE_GENERATOR is None:
        spec = importlib.util.spec_from_file_location("aorta_winget_portable_generate", _PORTABLE_GENERATOR_PATH)
        if spec is None or spec.loader is None:
            raise RefreshError(f"Could not load portable WinGet generator: {_PORTABLE_GENERATOR_PATH}")
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        _PORTABLE_GENERATOR = module
    return _PORTABLE_GENERATOR

VERSION_RE = re.compile(r"^[0-9]+\.[0-9]+\.[0-9]+(?:\.[0-9]+)?(?:-[0-9A-Za-z.\-]+)?$")
SHA256_RE = re.compile(r"^[0-9a-fA-F]{64}$")
REPO_RE = re.compile(r"^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$")
TAG_RE = re.compile(r"^[A-Za-z0-9._+\-]+$")
SUMS_LINE_RE = re.compile(r"^([0-9a-fA-F]{64})[ \t]+(\*?)(.+)$")

# Versioned release asset filename patterns.
MAC_DMG_VER_RE = re.compile(
    r"^Aorta-([0-9]+\.[0-9]+\.[0-9]+(?:\.[0-9]+)?(?:-[0-9A-Za-z.\-]+)?)-macos-arm64(-unsigned)?\.dmg$"
)
WIN_ZIP_VER_RE = re.compile(
    r"^Aorta-([0-9]+\.[0-9]+\.[0-9]+(?:\.[0-9]+)?(?:-[0-9A-Za-z.\-]+)?)-windows-x64\.zip$"
)
WIN_SETUP_VER_RE = re.compile(
    r"^Aorta-Setup-([0-9]+\.[0-9]+\.[0-9]+(?:\.[0-9]+)?(?:-[0-9A-Za-z.\-]+)?)-x64\.exe$"
)
SOURCE_ZIP_VER_RE = re.compile(
    r"^Aorta-([0-9]+\.[0-9]+\.[0-9]+(?:\.[0-9]+)?(?:-[0-9A-Za-z.\-]+)?)-source\.zip$"
)


class RefreshError(RuntimeError):
    """Raised when validation or manifest refresh fails closed."""


@dataclass(frozen=True)
class AssetRecord:
    kind: str
    rel_path: str
    filename: str
    sha256: str  # lowercase 64-hex
    url: str


@dataclass(frozen=True)
class ReleaseBundle:
    version: str
    tag: str
    github_repo: str
    mac_dmg: AssetRecord
    win_zip: AssetRecord
    win_setup: AssetRecord


def _sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        while True:
            chunk = handle.read(1024 * 1024)
            if not chunk:
                break
            digest.update(chunk)
    return digest.hexdigest()


def _normalize_sums_path(raw_path: str, line_no: int) -> str:
    if raw_path != raw_path.strip():
        raise RefreshError(f"SHA256SUMS.txt line {line_no}: unexpected surrounding whitespace in path {raw_path!r}")
    if any(ch in raw_path for ch in ("\x00", "\\")):
        raise RefreshError(f"SHA256SUMS.txt line {line_no}: unsupported path syntax {raw_path!r}")
    if raw_path.startswith("/"):
        raise RefreshError(f"SHA256SUMS.txt line {line_no}: absolute path not allowed: {raw_path!r}")
    cleaned = raw_path
    while cleaned.startswith("./"):
        cleaned = cleaned[2:]
    if not cleaned or cleaned.endswith("/"):
        raise RefreshError(f"SHA256SUMS.txt line {line_no}: invalid asset path {raw_path!r}")
    parts = cleaned.split("/")
    if any(part in ("", ".", "..") for part in parts):
        raise RefreshError(f"SHA256SUMS.txt line {line_no}: unsafe relative path {raw_path!r}")
    return "/".join(parts)


def parse_sha256sums(sums_path: Path) -> Tuple[Dict[str, str], Dict[str, Tuple[str, str]]]:
    """Parse SHA256SUMS.txt strictly.

    Returns:
      - entries_by_path: {normalized_rel_path: lowercase_sha256}
      - entries_by_name: {basename: (normalized_rel_path, lowercase_sha256)}
    """
    if not sums_path.exists():
        raise RefreshError(f"Missing checksum file: {sums_path}")
    if sums_path.is_symlink() or not sums_path.is_file():
        raise RefreshError(f"Checksum file must be a regular non-symlink file: {sums_path}")

    try:
        text = sums_path.read_text(encoding="utf-8")
    except OSError as exc:
        raise RefreshError(f"Could not read checksum file {sums_path}: {exc}") from exc

    entries_by_path: Dict[str, str] = {}
    entries_by_name: Dict[str, Tuple[str, str]] = {}

    for line_no, raw_line in enumerate(text.splitlines(), start=1):
        if not raw_line.strip():
            continue
        if raw_line.startswith("\\"):
            raise RefreshError(
                f"SHA256SUMS.txt line {line_no}: escaped checksum lines are not supported"
            )
        match = SUMS_LINE_RE.match(raw_line)
        if not match:
            raise RefreshError(f"SHA256SUMS.txt line {line_no}: malformed entry: {raw_line!r}")
        digest = match.group(1).lower()
        rel_path = _normalize_sums_path(match.group(3), line_no)
        basename = rel_path.rsplit("/", 1)[-1]

        if rel_path in entries_by_path:
            raise RefreshError(f"SHA256SUMS.txt line {line_no}: duplicate entry for {rel_path}")
        if basename in entries_by_name:
            prev_path, _ = entries_by_name[basename]
            raise RefreshError(
                f"SHA256SUMS.txt line {line_no}: ambiguous basename {basename!r} "
                f"({prev_path} and {rel_path})"
            )

        entries_by_path[rel_path] = digest
        entries_by_name[basename] = (rel_path, digest)

    if not entries_by_path:
        raise RefreshError(f"Checksum file is empty: {sums_path}")

    return entries_by_path, entries_by_name


def _scan_disk_files(release_dir: Path) -> Tuple[Dict[str, Path], Dict[str, List[str]]]:
    """List regular files under release_dir and detect basename collisions."""
    files_by_rel: Dict[str, Path] = {}
    rels_by_name: Dict[str, List[str]] = {}

    for root, dirs, files in os.walk(release_dir, followlinks=False):
        dirs.sort()
        files.sort()
        root_path = Path(root)
        for name in files:
            full = root_path / name
            rel = full.relative_to(release_dir).as_posix()
            files_by_rel[rel] = full
            rels_by_name.setdefault(name, []).append(rel)

    return files_by_rel, rels_by_name


def _extract_asset_version(filename: str) -> Optional[str]:
    for pattern in (MAC_DMG_VER_RE, WIN_ZIP_VER_RE, WIN_SETUP_VER_RE, SOURCE_ZIP_VER_RE):
        match = pattern.match(filename)
        if match:
            return match.group(1)
    return None


def _resolve_version(
    requested_version: Optional[str],
    sums_by_name: Dict[str, Tuple[str, str]],
    disk_rels_by_name: Dict[str, List[str]],
) -> str:
    found_versions: Dict[str, List[str]] = {}
    for name in sorted(set(sums_by_name.keys()) | set(disk_rels_by_name.keys())):
        ver = _extract_asset_version(name)
        if ver is not None:
            found_versions.setdefault(ver, []).append(name)

    if requested_version is not None:
        if not VERSION_RE.match(requested_version):
            raise RefreshError(f"Invalid version format: {requested_version!r}")
        other_versions = sorted(v for v in found_versions if v != requested_version)
        if other_versions:
            details = ", ".join(
                f"{v} ({', '.join(found_versions[v])})" for v in other_versions
            )
            raise RefreshError(
                f"Mixed versioned assets in release directory; expected {requested_version} "
                f"but also found: {details}"
            )
        return requested_version

    if not found_versions:
        raise RefreshError("No versioned Aorta release assets found in SHA256SUMS.txt or release directory")
    if len(found_versions) > 1:
        details = ", ".join(
            f"{v} ({', '.join(found_versions[v])})" for v in sorted(found_versions)
        )
        raise RefreshError(
            f"Ambiguous release version; multiple versions found: {details}. Pass --version explicitly if unintended."
        )
    return next(iter(found_versions))


def _verify_asset_on_disk(
    release_dir: Path,
    filename: str,
    sums_by_name: Dict[str, Tuple[str, str]],
    disk_files_by_rel: Dict[str, Path],
    disk_rels_by_name: Dict[str, List[str]],
    base_url: str,
    kind: str,
) -> AssetRecord:
    if filename not in sums_by_name:
        raise RefreshError(f"Missing required {kind} entry in SHA256SUMS.txt: {filename}")
    rel_path, expected_sha = sums_by_name[filename]

    disk_matches = disk_rels_by_name.get(filename, [])
    if len(disk_matches) > 1:
        raise RefreshError(
            f"Ambiguous {kind} files on disk for {filename}: {', '.join(disk_matches)}"
        )

    asset_path = disk_files_by_rel.get(rel_path)
    if asset_path is None:
        if disk_matches:
            raise RefreshError(
                f"Path mismatch for {kind}: SHA256SUMS.txt lists {rel_path}, "
                f"but disk has {disk_matches[0]}"
            )
        raise RefreshError(f"Missing required {kind} asset on disk: {release_dir / rel_path}")

    if asset_path.is_symlink() or not asset_path.is_file():
        raise RefreshError(f"Required {kind} asset must be a regular non-symlink file: {asset_path}")

    actual_sha = _sha256_file(asset_path)
    if actual_sha != expected_sha:
        raise RefreshError(
            f"SHA-256 mismatch for {rel_path}: SHA256SUMS.txt says {expected_sha}, "
            f"actual file is {actual_sha}"
        )

    return AssetRecord(
        kind=kind,
        rel_path=rel_path,
        filename=filename,
        sha256=actual_sha,
        url=f"{base_url}/{filename}",
    )


def _check_unversioned_aliases(
    release_dir: Path,
    sums_by_name: Dict[str, Tuple[str, str]],
    disk_files_by_rel: Dict[str, Path],
    mac_is_unsigned: bool,
    mac_dmg: AssetRecord,
    win_zip: AssetRecord,
    win_setup: AssetRecord,
) -> None:
    """Fail closed if unversioned alias entries contradict versioned assets."""
    expected_by_alias = {
        "Aorta-macos-arm64-unsigned.dmg" if mac_is_unsigned else "Aorta-macos-arm64.dmg": mac_dmg,
        "Aorta-windows-x64.zip": win_zip,
        "Aorta-Setup-x64.exe": win_setup,
    }
    forbidden_mac_alias = (
        "Aorta-macos-arm64.dmg" if mac_is_unsigned else "Aorta-macos-arm64-unsigned.dmg"
    )

    if forbidden_mac_alias in sums_by_name:
        raise RefreshError(
            f"Ambiguous macOS alias in SHA256SUMS.txt: found {forbidden_mac_alias} "
            f"alongside versioned {mac_dmg.filename}"
        )
    for rel_path in disk_files_by_rel:
        if rel_path.rsplit("/", 1)[-1] == forbidden_mac_alias:
            raise RefreshError(
                f"Ambiguous macOS alias on disk: found {rel_path} "
                f"alongside versioned {mac_dmg.filename}"
            )

    for alias_name, expected in expected_by_alias.items():
        if alias_name not in sums_by_name:
            continue
        rel_path, alias_sha = sums_by_name[alias_name]
        if alias_sha != expected.sha256:
            raise RefreshError(
                f"Unversioned alias {alias_name} in SHA256SUMS.txt has hash {alias_sha}, "
                f"which disagrees with {expected.filename} ({expected.sha256})"
            )
        alias_path = disk_files_by_rel.get(rel_path)
        if alias_path is not None:
            if alias_path.is_symlink() or not alias_path.is_file():
                raise RefreshError(f"Alias asset must be a regular non-symlink file: {alias_path}")
            actual_alias_sha = _sha256_file(alias_path)
            if actual_alias_sha != expected.sha256:
                raise RefreshError(
                    f"Unversioned alias {rel_path} on disk has hash {actual_alias_sha}, "
                    f"which disagrees with {expected.filename} ({expected.sha256})"
                )


def resolve_release(
    release_dir: Path,
    sums_path: Path,
    requested_version: Optional[str],
    requested_tag: Optional[str],
    github_repo: str,
) -> ReleaseBundle:
    if not REPO_RE.match(github_repo):
        raise RefreshError(f"Invalid --github-repo value (expected owner/repo): {github_repo!r}")
    if not release_dir.exists() or not release_dir.is_dir():
        raise RefreshError(f"Release directory does not exist or is not a directory: {release_dir}")

    _, sums_by_name = parse_sha256sums(sums_path)
    disk_files_by_rel, disk_rels_by_name = _scan_disk_files(release_dir)

    version = _resolve_version(requested_version, sums_by_name, disk_rels_by_name)
    tag = requested_tag if requested_tag is not None else f"v{version}"
    if not TAG_RE.match(tag):
        raise RefreshError(f"Invalid release tag: {tag!r}")

    base_url = f"https://github.com/{github_repo}/releases/download/{tag}"

    signed_mac = f"Aorta-{version}-macos-arm64.dmg"
    unsigned_mac = f"Aorta-{version}-macos-arm64-unsigned.dmg"

    has_signed = signed_mac in sums_by_name or signed_mac in disk_rels_by_name
    has_unsigned = unsigned_mac in sums_by_name or unsigned_mac in disk_rels_by_name
    if has_signed and has_unsigned:
        raise RefreshError(
            f"Ambiguous macOS DMG assets: both {signed_mac} and {unsigned_mac} are present"
        )
    if not has_signed and not has_unsigned:
        raise RefreshError(
            f"Missing required macOS DMG asset: expected one of {signed_mac} or {unsigned_mac}"
        )

    mac_name = unsigned_mac if has_unsigned else signed_mac
    win_zip_name = f"Aorta-{version}-windows-x64.zip"
    win_setup_name = f"Aorta-Setup-{version}-x64.exe"

    mac_dmg = _verify_asset_on_disk(
        release_dir, mac_name, sums_by_name, disk_files_by_rel, disk_rels_by_name, base_url, "macOS DMG"
    )
    win_zip = _verify_asset_on_disk(
        release_dir, win_zip_name, sums_by_name, disk_files_by_rel, disk_rels_by_name, base_url, "Windows portable ZIP"
    )
    win_setup = _verify_asset_on_disk(
        release_dir, win_setup_name, sums_by_name, disk_files_by_rel, disk_rels_by_name, base_url, "Windows installer EXE"
    )

    _check_unversioned_aliases(
        release_dir,
        sums_by_name,
        disk_files_by_rel,
        mac_is_unsigned=has_unsigned,
        mac_dmg=mac_dmg,
        win_zip=win_zip,
        win_setup=win_setup,
    )

    return ReleaseBundle(
        version=version,
        tag=tag,
        github_repo=github_repo,
        mac_dmg=mac_dmg,
        win_zip=win_zip,
        win_setup=win_setup,
    )


def _replace_once(pattern: str, build_repl, src: str, label: str) -> str:
    compiled = re.compile(pattern)
    matches = list(compiled.finditer(src))
    if len(matches) != 1:
        raise RefreshError(f"Expected exactly 1 match for {label}, found {len(matches)}")
    match = matches[0]
    return src[: match.start()] + build_repl(match) + src[match.end() :]


def render_homebrew(text: str, bundle: ReleaseBundle) -> str:
    ver = bundle.version
    sha = bundle.mac_dmg.sha256.lower()
    mac_suffix = bundle.mac_dmg.filename.removeprefix(f"Aorta-{ver}-")
    if bundle.tag == f"v{ver}":
        cask_url = f"https://github.com/{bundle.github_repo}/releases/download/v#{{version}}/Aorta-#{{version}}-{mac_suffix}"
    else:
        cask_url = f"https://github.com/{bundle.github_repo}/releases/download/{bundle.tag}/Aorta-#{{version}}-{mac_suffix}"

    updated = _replace_once(
        r'(?m)^([ \t]*version[ \t]+")[^"]+(")[ \t]*$',
        lambda m: f"{m.group(1)}{ver}{m.group(2)}",
        text,
        "Homebrew cask version",
    )
    updated = _replace_once(
        r'(?m)^([ \t]*sha256[ \t]+")(?:[0-9a-fA-F]{64}|__AORTA_MAC_DMG_SHA256__)(")[ \t]*$',
        lambda m: f"{m.group(1)}{sha}{m.group(2)}",
        updated,
        "Homebrew cask sha256",
    )
    updated = _replace_once(
        r'(?m)^([ \t]*url[ \t]+")https://github\.com/[^/]+/[^/]+/releases/download/[^/]+/Aorta-(?:#\{version\}|[0-9][^/]*)-macos-arm64(?:-unsigned)?\.dmg(")[ \t]*$',
        lambda m: f"{m.group(1)}{cask_url}{m.group(2)}",
        updated,
        "Homebrew cask url",
    )
    return updated


def render_scoop(text: str, bundle: ReleaseBundle) -> str:
    try:
        data = json.loads(text)
    except json.JSONDecodeError as exc:
        raise RefreshError(f"Invalid Scoop JSON manifest: {exc}") from exc

    if not isinstance(data, dict):
        raise RefreshError("Scoop manifest root must be a JSON object")
    if not isinstance(data.get("version"), str):
        raise RefreshError("Scoop manifest missing string 'version'")

    arch = data.get("architecture")
    if not isinstance(arch, dict) or not isinstance(arch.get("64bit"), dict):
        raise RefreshError("Scoop manifest missing 'architecture.64bit' object")
    arch64 = arch["64bit"]
    if not isinstance(arch64.get("url"), str) or not isinstance(arch64.get("hash"), str):
        raise RefreshError("Scoop manifest 'architecture.64bit' must contain string 'url' and 'hash'")

    autoupdate = data.get("autoupdate")
    if not isinstance(autoupdate, dict):
        raise RefreshError("Scoop manifest missing 'autoupdate' object")
    auto_arch = autoupdate.get("architecture")
    if not isinstance(auto_arch, dict) or not isinstance(auto_arch.get("64bit"), dict):
        raise RefreshError("Scoop manifest missing 'autoupdate.architecture.64bit' object")
    auto64 = auto_arch["64bit"]
    auto_url = auto64.get("url")
    auto_hash = auto64.get("hash")
    if not isinstance(auto_url, str) or "$version" not in auto_url:
        raise RefreshError("Scoop manifest 'autoupdate.architecture.64bit.url' must contain '$version'")
    if not isinstance(auto_hash, dict) or not isinstance(auto_hash.get("url"), str) or "$version" not in auto_hash["url"]:
        raise RefreshError("Scoop manifest 'autoupdate.architecture.64bit.hash.url' must contain '$version'")

    data["version"] = bundle.version
    arch64["url"] = bundle.win_zip.url
    arch64["hash"] = bundle.win_zip.sha256.lower()

    # Keep Scoop autoupdate URLs aligned with the target repository while keeping $version template.
    auto64["url"] = f"https://github.com/{bundle.github_repo}/releases/download/v$version/Aorta-$version-windows-x64.zip"
    auto_hash["url"] = f"https://github.com/{bundle.github_repo}/releases/download/v$version/SHA256SUMS.txt"

    return json.dumps(data, indent=2) + "\n"


def _replace_yaml_scalar(text: str, key: str, value: str, label: str) -> str:
    pattern = re.compile(rf"(?m)^({re.escape(key)}:[ \t]*)(\S+)[ \t]*$")
    matches = list(pattern.finditer(text))
    if len(matches) != 1:
        raise RefreshError(f"Expected exactly 1 match for {label}, found {len(matches)}")
    match = matches[0]
    return text[: match.start()] + f"{match.group(1)}{value}" + text[match.end() :]


def _read_yaml_scalar(text: str, key: str, label: str) -> str:
    pattern = re.compile(rf"(?m)^{re.escape(key)}:[ \t]*(\S+)[ \t]*$")
    matches = list(pattern.finditer(text))
    if len(matches) != 1:
        raise RefreshError(f"Expected exactly 1 match for {label}, found {len(matches)}")
    return matches[0].group(1)


def render_winget_version(text: str, bundle: ReleaseBundle) -> Tuple[str, str, str]:
    pkg_id = _read_yaml_scalar(text, "PackageIdentifier", f"{WINGET_VERSION_REL} PackageIdentifier")
    manifest_type = _read_yaml_scalar(text, "ManifestType", f"{WINGET_VERSION_REL} ManifestType")
    manifest_ver = _read_yaml_scalar(text, "ManifestVersion", f"{WINGET_VERSION_REL} ManifestVersion")
    if manifest_type != "version":
        raise RefreshError(f"{WINGET_VERSION_REL}: expected ManifestType 'version', got {manifest_type!r}")
    updated = _replace_yaml_scalar(text, "PackageVersion", bundle.version, f"{WINGET_VERSION_REL} PackageVersion")
    return updated, pkg_id, manifest_ver


def render_winget_locale(text: str, bundle: ReleaseBundle, expected_id: str, expected_manifest_ver: str) -> str:
    pkg_id = _read_yaml_scalar(text, "PackageIdentifier", f"{WINGET_LOCALE_REL} PackageIdentifier")
    manifest_type = _read_yaml_scalar(text, "ManifestType", f"{WINGET_LOCALE_REL} ManifestType")
    manifest_ver = _read_yaml_scalar(text, "ManifestVersion", f"{WINGET_LOCALE_REL} ManifestVersion")
    if pkg_id != expected_id:
        raise RefreshError(f"{WINGET_LOCALE_REL}: PackageIdentifier mismatch ({pkg_id!r} != {expected_id!r})")
    if manifest_type != "defaultLocale":
        raise RefreshError(f"{WINGET_LOCALE_REL}: expected ManifestType 'defaultLocale', got {manifest_type!r}")
    if manifest_ver != expected_manifest_ver:
        raise RefreshError(
            f"{WINGET_LOCALE_REL}: ManifestVersion mismatch ({manifest_ver!r} != {expected_manifest_ver!r})"
        )
    return _replace_yaml_scalar(text, "PackageVersion", bundle.version, f"{WINGET_LOCALE_REL} PackageVersion")


def render_winget_installer(text: str, bundle: ReleaseBundle, expected_id: str, expected_manifest_ver: str) -> str:
    pkg_id = _read_yaml_scalar(text, "PackageIdentifier", f"{WINGET_INSTALLER_REL} PackageIdentifier")
    manifest_type = _read_yaml_scalar(text, "ManifestType", f"{WINGET_INSTALLER_REL} ManifestType")
    manifest_ver = _read_yaml_scalar(text, "ManifestVersion", f"{WINGET_INSTALLER_REL} ManifestVersion")
    if pkg_id != expected_id:
        raise RefreshError(f"{WINGET_INSTALLER_REL}: PackageIdentifier mismatch ({pkg_id!r} != {expected_id!r})")
    if manifest_type != "installer":
        raise RefreshError(f"{WINGET_INSTALLER_REL}: expected ManifestType 'installer', got {manifest_type!r}")
    if manifest_ver != expected_manifest_ver:
        raise RefreshError(
            f"{WINGET_INSTALLER_REL}: ManifestVersion mismatch ({manifest_ver!r} != {expected_manifest_ver!r})"
        )

    updated = _replace_yaml_scalar(text, "PackageVersion", bundle.version, f"{WINGET_INSTALLER_REL} PackageVersion")

    lines = updated.splitlines(keepends=True)
    installers_idx: Optional[int] = None
    for idx, line in enumerate(lines):
        if re.match(r"^Installers:[ \t]*\r?\n?$", line):
            if installers_idx is not None:
                raise RefreshError(f"{WINGET_INSTALLER_REL}: duplicate 'Installers:' section")
            installers_idx = idx
    if installers_idx is None:
        raise RefreshError(f"{WINGET_INSTALLER_REL}: missing 'Installers:' section")

    # Identify installer list item ranges inside Installers:.
    item_starts: List[int] = []
    section_end = len(lines)
    for idx in range(installers_idx + 1, len(lines)):
        line = lines[idx]
        if line.strip() == "" or line.lstrip().startswith("#"):
            continue
        if not line[0].isspace():
            section_end = idx
            break
        if re.match(r"^[ \t]+-[ \t]+", line):
            item_starts.append(idx)

    if not item_starts:
        raise RefreshError(f"{WINGET_INSTALLER_REL}: 'Installers:' contains no entries")

    x64_ranges: List[Tuple[int, int]] = []
    for pos, start in enumerate(item_starts):
        end = item_starts[pos + 1] if pos + 1 < len(item_starts) else section_end
        block = "".join(lines[start:end])
        if re.search(r"(?m)^[ \t]*(?:-[ \t]+)?Architecture:[ \t]*x64[ \t]*$", block):
            x64_ranges.append((start, end))

    if len(x64_ranges) != 1:
        raise RefreshError(
            f"{WINGET_INSTALLER_REL}: expected exactly 1 x64 installer entry, found {len(x64_ranges)}"
        )

    start, end = x64_ranges[0]
    block_lines = lines[start:end]
    url_hits: List[int] = []
    sha_hits: List[int] = []
    for rel_i, line in enumerate(block_lines):
        if re.match(r"^[ \t]+InstallerUrl:[ \t]*\S+[ \t]*\r?\n?$", line):
            url_hits.append(rel_i)
        if re.match(r"^[ \t]+InstallerSha256:[ \t]*(?:[0-9a-fA-F]{64}|__AORTA_WIN_SETUP_SHA256__)[ \t]*\r?\n?$", line):
            sha_hits.append(rel_i)

    if len(url_hits) != 1:
        raise RefreshError(
            f"{WINGET_INSTALLER_REL}: expected exactly 1 InstallerUrl in x64 entry, found {len(url_hits)}"
        )
    if len(sha_hits) != 1:
        raise RefreshError(
            f"{WINGET_INSTALLER_REL}: expected exactly 1 InstallerSha256 in x64 entry, found {len(sha_hits)}"
        )

    url_i = url_hits[0]
    url_m = re.match(r"^([ \t]+InstallerUrl:[ \t]*)\S+([ \t]*\r?\n?)$", block_lines[url_i])
    assert url_m is not None
    block_lines[url_i] = f"{url_m.group(1)}{bundle.win_setup.url}{url_m.group(2)}"

    sha_i = sha_hits[0]
    sha_m = re.match(
        r"^([ \t]+InstallerSha256:[ \t]*)(?:[0-9a-fA-F]{64}|__AORTA_WIN_SETUP_SHA256__)([ \t]*\r?\n?)$",
        block_lines[sha_i],
    )
    assert sha_m is not None
    block_lines[sha_i] = f"{sha_m.group(1)}{bundle.win_setup.sha256.upper()}{sha_m.group(2)}"

    lines[start:end] = block_lines
    return "".join(lines)


def render_winget_portable_manifests(
    scoop_text: str,
    version_text: str,
    locale_text: str,
    bundle: ReleaseBundle,
) -> Dict[Path, str]:
    generator = _portable_generator()
    try:
        rendered = generator.render_portable_manifests(scoop_text, version_text, locale_text)
    except generator.PortableManifestError as exc:
        raise RefreshError(f"Portable WinGet manifest generation failed: {exc}") from exc

    expected_by_name = {
        WINGET_PORTABLE_VERSION_REL.name: WINGET_PORTABLE_VERSION_REL,
        WINGET_PORTABLE_LOCALE_REL.name: WINGET_PORTABLE_LOCALE_REL,
        WINGET_PORTABLE_INSTALLER_REL.name: WINGET_PORTABLE_INSTALLER_REL,
    }
    if set(rendered) != set(expected_by_name):
        raise RefreshError(
            f"Portable WinGet manifest set mismatch: expected {sorted(expected_by_name)}, "
            f"got {sorted(rendered)}"
        )
    result = {expected_by_name[name]: content for name, content in rendered.items()}
    inst = result[WINGET_PORTABLE_INSTALLER_REL]
    if f"InstallerUrl: {bundle.win_zip.url}" not in inst:
        raise RefreshError("Post-render check failed: portable WinGet InstallerUrl mismatch")
    if f"InstallerSha256: {bundle.win_zip.sha256.upper()}" not in inst:
        raise RefreshError("Post-render check failed: portable WinGet InstallerSha256 mismatch")
    return result


def _verify_rendered(rendered: Dict[Path, str], bundle: ReleaseBundle) -> None:
    """Self-check every rendered manifest before writing anything to disk."""
    ver = bundle.version

    # 1. Homebrew cask
    rb = rendered[HOMEBREW_REL]
    if f'version "{ver}"' not in rb:
        raise RefreshError("Post-render check failed: Homebrew cask version mismatch")
    if f'sha256 "{bundle.mac_dmg.sha256.lower()}"' not in rb:
        raise RefreshError("Post-render check failed: Homebrew cask sha256 mismatch")
    mac_suffix = bundle.mac_dmg.filename.removeprefix(f"Aorta-{ver}-")
    expected_cask_tag = "v#{version}" if bundle.tag == f"v{ver}" else bundle.tag
    expected_cask_url = f'url "https://github.com/{bundle.github_repo}/releases/download/{expected_cask_tag}/Aorta-#{{version}}-{mac_suffix}"'
    if expected_cask_url not in rb:
        raise RefreshError("Post-render check failed: Homebrew cask url mismatch")

    # 2. Scoop bucket manifest
    scoop = json.loads(rendered[SCOOP_REL])
    if scoop["version"] != ver:
        raise RefreshError("Post-render check failed: Scoop version mismatch")
    if scoop["architecture"]["64bit"]["url"] != bundle.win_zip.url:
        raise RefreshError("Post-render check failed: Scoop url mismatch")
    if scoop["architecture"]["64bit"]["hash"] != bundle.win_zip.sha256.lower():
        raise RefreshError("Post-render check failed: Scoop hash mismatch")

    # 3. WinGet manifests
    for rel in (WINGET_VERSION_REL, WINGET_LOCALE_REL, WINGET_INSTALLER_REL):
        if _read_yaml_scalar(rendered[rel], "PackageVersion", f"{rel} PackageVersion") != ver:
            raise RefreshError(f"Post-render check failed: {rel} PackageVersion mismatch")
    inst = rendered[WINGET_INSTALLER_REL]
    for rel in (WINGET_PORTABLE_VERSION_REL, WINGET_PORTABLE_LOCALE_REL, WINGET_PORTABLE_INSTALLER_REL):
        if _read_yaml_scalar(rendered[rel], "PackageVersion", f"{rel} PackageVersion") != ver:
            raise RefreshError(f"Post-render check failed: {rel} PackageVersion mismatch")
    portable_inst = rendered[WINGET_PORTABLE_INSTALLER_REL]
    if f"InstallerUrl: {bundle.win_zip.url}" not in portable_inst:
        raise RefreshError("Post-render check failed: portable WinGet InstallerUrl mismatch")
    if f"InstallerSha256: {bundle.win_zip.sha256.upper()}" not in portable_inst:
        raise RefreshError("Post-render check failed: portable WinGet InstallerSha256 mismatch")
    if f"InstallerUrl: {bundle.win_setup.url}" not in inst:
        raise RefreshError("Post-render check failed: WinGet InstallerUrl mismatch")
    if f"InstallerSha256: {bundle.win_setup.sha256.upper()}" not in inst:
        raise RefreshError("Post-render check failed: WinGet InstallerSha256 mismatch")


def _atomic_write_text(path: Path, content: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp_name = tempfile.mkstemp(prefix=f".{path.name}.", suffix=".tmp", dir=str(path.parent))
    try:
        with os.fdopen(fd, "w", encoding="utf-8", newline="\n") as handle:
            handle.write(content)
            handle.flush()
            os.fsync(handle.fileno())
        os.replace(tmp_name, path)
    except Exception:
        try:
            os.unlink(tmp_name)
        except OSError:
            pass
        raise


def build_manifests(repo_root: Path, bundle: ReleaseBundle) -> Tuple[Dict[Path, str], Dict[Path, str]]:
    originals: Dict[Path, str] = {}
    for rel in ALL_MANIFEST_RELS:
        path = repo_root / rel
        if not path.exists() or not path.is_file():
            raise RefreshError(f"Missing manifest file: {path}")
        originals[rel] = path.read_text(encoding="utf-8")

    wg_version_text, pkg_id, manifest_ver = render_winget_version(originals[WINGET_VERSION_REL], bundle)
    scoop_text = render_scoop(originals[SCOOP_REL], bundle)
    locale_text = render_winget_locale(originals[WINGET_LOCALE_REL], bundle, pkg_id, manifest_ver)
    rendered: Dict[Path, str] = {
        HOMEBREW_REL: render_homebrew(originals[HOMEBREW_REL], bundle),
        SCOOP_REL: scoop_text,
        WINGET_VERSION_REL: wg_version_text,
        WINGET_LOCALE_REL: locale_text,
        WINGET_INSTALLER_REL: render_winget_installer(originals[WINGET_INSTALLER_REL], bundle, pkg_id, manifest_ver),
    }
    rendered.update(render_winget_portable_manifests(scoop_text, wg_version_text, locale_text, bundle))

    _verify_rendered(rendered, bundle)
    return originals, rendered


def parse_args(argv: Optional[Sequence[str]] = None) -> argparse.Namespace:
    default_repo_root = Path(__file__).resolve().parent.parent
    parser = argparse.ArgumentParser(
        description=(
            "Refresh Homebrew cask, Scoop bucket, and WinGet manifests from "
            "SHA256SUMS.txt verified against versioned release assets."
        )
    )
    parser.add_argument(
        "--release-dir",
        type=Path,
        required=True,
        help="Directory containing versioned release assets and SHA256SUMS.txt.",
    )
    parser.add_argument(
        "--sums",
        type=Path,
        default=None,
        help="Optional path to SHA256SUMS.txt (defaults to <release-dir>/SHA256SUMS.txt).",
    )
    parser.add_argument(
        "--version",
        default=None,
        help="Expected release version (inferred from versioned assets when omitted).",
    )
    parser.add_argument(
        "--tag",
        default=None,
        help="Release tag for download URLs (defaults to v<version>).",
    )
    parser.add_argument(
        "--github-repo",
        default=DEFAULT_GITHUB_REPO,
        help=f"GitHub owner/repo for download URLs (default: {DEFAULT_GITHUB_REPO}).",
    )
    parser.add_argument(
        "--repo-root",
        type=Path,
        default=default_repo_root,
        help="Repository root containing source package manifests (default: parent of tools/).",
    )
    parser.add_argument(
        "--output-dir",
        type=Path,
        default=None,
        help="Write refreshed manifests under this directory instead of updating --repo-root in place.",
    )
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument(
        "--dry-run",
        action="store_true",
        help="Validate and report planned updates without writing any files.",
    )
    mode.add_argument(
        "--check",
        action="store_true",
        help="Verify that manifests already match the release assets; exit non-zero on drift.",
    )
    return parser.parse_args(argv)


def main(argv: Optional[Sequence[str]] = None) -> int:
    args = parse_args(argv)
    release_dir = args.release_dir.resolve()
    sums_path = (args.sums if args.sums is not None else release_dir / "SHA256SUMS.txt").resolve()
    repo_root = args.repo_root.resolve()
    output_dir = args.output_dir.resolve() if args.output_dir is not None else None

    try:
        bundle = resolve_release(
            release_dir=release_dir,
            sums_path=sums_path,
            requested_version=args.version,
            requested_tag=args.tag,
            github_repo=args.github_repo,
        )
        originals, rendered = build_manifests(repo_root, bundle)

        target_root = output_dir if output_dir is not None else repo_root
        if args.check:
            missing: List[str] = []
            drifted: List[str] = []
            for rel in ALL_MANIFEST_RELS:
                dest = target_root / rel
                if not dest.exists():
                    missing.append(rel.as_posix())
                elif dest.read_text(encoding="utf-8") != rendered[rel]:
                    drifted.append(rel.as_posix())
            if missing or drifted:
                parts = []
                if missing:
                    parts.append(f"missing: {', '.join(missing)}")
                if drifted:
                    parts.append(f"out of date: {', '.join(drifted)}")
                raise RefreshError(f"Manifest check failed ({'; '.join(parts)})")
            print(f"OK: all {len(ALL_MANIFEST_RELS)} manifests match {bundle.version} ({bundle.tag})")
            return 0

        print(f"Verified release {bundle.version} ({bundle.tag}) from {release_dir}")
        for asset in (bundle.mac_dmg, bundle.win_zip, bundle.win_setup):
            print(f"  {asset.kind}: {asset.filename}  {asset.sha256}")

        if args.dry_run:
            for rel in ALL_MANIFEST_RELS:
                status = "would update" if rendered[rel] != originals[rel] else "unchanged"
                print(f"  {status}: {target_root / rel}")
            return 0

        for rel in ALL_MANIFEST_RELS:
            dest = target_root / rel
            _atomic_write_text(dest, rendered[rel])
            action = "wrote" if output_dir is not None else ("updated" if rendered[rel] != originals[rel] else "unchanged")
            print(f"  {action}: {dest}")
        return 0
    except RefreshError as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
