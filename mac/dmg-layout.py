#!/usr/bin/env python3
"""Headless Finder .DS_Store writer and verifier for Aorta's drag-to-Applications DMG.

Uses ds_store and mac_alias (the same pure-Python libraries behind dmgbuild) so CI and
SSH shells never need Finder, an Aqua GUI session, or Automation permissions.
"""

from __future__ import annotations

import argparse
import os
import sys
from typing import Tuple

from ds_store import DSStore
from mac_alias import Alias

HIDDEN_ITEMS_DEFAULT = (
    ".background",
    ".VolumeIcon.icns",
    ".DS_Store",
    ".fseventsd",
    ".Trashes",
)

CHROME_FALSE_KEYS = (
    "ShowStatusBar",
    "ShowToolbar",
    "ShowTabView",
    "ShowPathbar",
    "ShowSidebar",
    "ContainerShowSidebar",
    "PreviewPaneVisibility",
)


def parse_xy(raw: str) -> Tuple[int, int]:
    parts = [p.strip() for p in raw.split(",")]
    if len(parts) != 2:
        raise argparse.ArgumentTypeError(f"expected 'x,y', got {raw!r}")
    try:
        return int(parts[0]), int(parts[1])
    except ValueError as exc:
        raise argparse.ArgumentTypeError(f"expected integer 'x,y', got {raw!r}") from exc


def parse_hex_color(raw: str) -> Tuple[float, float, float]:
    value = raw.strip().lstrip("#")
    if len(value) != 6:
        raise argparse.ArgumentTypeError(f"expected #RRGGBB color, got {raw!r}")
    try:
        r = int(value[0:2], 16) / 255.0
        g = int(value[2:4], 16) / 255.0
        b = int(value[4:6], 16) / 255.0
    except ValueError as exc:
        raise argparse.ArgumentTypeError(f"expected #RRGGBB color, got {raw!r}") from exc
    return r, g, b


def _as_str(val: object) -> str:
    if isinstance(val, (bytes, bytearray)):
        return val.decode("utf-8", errors="replace")
    return str(val)


def normalize_rel_bg(raw: str) -> str:
    rel = raw.replace("\\", "/").lstrip("/")
    if not rel or ".." in rel.split("/"):
        raise ValueError(f"invalid relative background path: {raw!r}")
    return rel


def build_background_alias(mount_real: str, rel_bg: str, volume_name: str) -> bytes:
    bg_path = os.path.realpath(os.path.join(mount_real, rel_bg))
    if not os.path.isfile(bg_path) or os.path.getsize(bg_path) <= 0:
        raise FileNotFoundError(f"background image missing or empty: {bg_path}")
    if os.path.commonpath([mount_real, bg_path]) != mount_real:
        raise ValueError(f"background path escapes mount point: {bg_path}")

    # Resolve symlinks (e.g. /var -> /private/var) before Alias.for_file() so
    # mac_alias computes a clean volume-relative POSIX path without leading "..".
    alias = Alias.for_file(bg_path)
    expected_posix = "/" + rel_bg
    actual_posix = _as_str(alias.target.posix_path)
    if actual_posix != expected_posix:
        raise ValueError(
            f"alias target POSIX path mismatch: got {actual_posix!r}, "
            f"expected {expected_posix!r}"
        )

    # Point the fallback volume POSIX path at the standard /Volumes/<name> mount
    # location rather than the temporary build mount directory.
    alias.volume.posix_path = ("/Volumes/" + volume_name).encode("utf-8")
    return alias.to_bytes()


def write_layout(args: argparse.Namespace) -> None:
    mount_real = os.path.realpath(args.mount)
    if not os.path.isdir(mount_real):
        raise FileNotFoundError(f"mount directory does not exist: {mount_real}")

    rel_bg = normalize_rel_bg(args.background)
    alias_bytes = build_background_alias(mount_real, rel_bg, args.volume_name)
    r, g, b = args.bg_color

    bounds_string = (
        f"{{{{{args.window_x}, {args.window_y}}}, {{{args.window_w}, {args.window_h}}}}}"
    )
    bwsp = {
        "ShowStatusBar": False,
        "ShowToolbar": False,
        "ShowTabView": False,
        "ShowPathbar": False,
        "ShowSidebar": False,
        "ContainerShowSidebar": False,
        "PreviewPaneVisibility": False,
        "SidebarWidth": 180,
        "WindowBounds": bounds_string,
    }
    icvp = {
        "viewOptionsVersion": 1,
        "backgroundType": 2,
        "backgroundImageAlias": alias_bytes,
        "backgroundColorRed": r,
        "backgroundColorGreen": g,
        "backgroundColorBlue": b,
        "gridOffsetX": 0.0,
        "gridOffsetY": 0.0,
        "gridSpacing": 100.0,
        "arrangeBy": "none",
        "showIconPreview": True,
        "showItemInfo": False,
        "labelOnBottom": True,
        "textSize": float(args.text_size),
        "iconSize": float(args.icon_size),
        "scrollPositionX": 0.0,
        "scrollPositionY": 0.0,
    }

    ds_path = os.path.join(mount_real, ".DS_Store")
    if os.path.exists(ds_path):
        os.remove(ds_path)

    park_pos = (args.window_w + 80, 100)
    with DSStore.open(ds_path, "w+") as d:
        d["."]["vSrn"] = ("long", 1)
        d["."]["icvl"] = (b"type", b"icnv")
        d["."]["bwsp"] = bwsp
        d["."]["icvp"] = icvp
        d[args.app_name]["Iloc"] = args.app_pos
        d[args.link_name]["Iloc"] = args.link_pos
        for hidden in args.hide_items:
            d[hidden]["Iloc"] = park_pos

    if not os.path.isfile(ds_path) or os.path.getsize(ds_path) <= 0:
        raise RuntimeError(f"failed to write non-empty .DS_Store at {ds_path}")


def verify_layout(args: argparse.Namespace) -> None:
    mount_real = os.path.realpath(args.mount)
    ds_path = os.path.join(mount_real, ".DS_Store")
    if not os.path.isfile(ds_path) or os.path.getsize(ds_path) <= 0:
        raise AssertionError(f"missing or empty .DS_Store at {ds_path}")

    rel_bg = normalize_rel_bg(args.background)
    bg_path = os.path.join(mount_real, rel_bg)
    if not os.path.isfile(bg_path) or os.path.getsize(bg_path) <= 0:
        raise AssertionError(f"background image missing or empty at {bg_path}")

    expected_bounds = (
        f"{{{{{args.window_x}, {args.window_y}}}, {{{args.window_w}, {args.window_h}}}}}"
    )
    expected_posix = "/" + rel_bg
    expected_vol = args.volume_name

    with DSStore.open(ds_path, "r") as d:
        vsrn = d["."]["vSrn"]
        if vsrn not in (1, ("long", 1), (b"long", 1)):
            raise AssertionError(f"expected vSrn=1, got {vsrn!r}")

        icvl = d["."]["icvl"]
        if icvl not in ((b"type", b"icnv"), ("type", "icnv"), (b"type", "icnv")):
            raise AssertionError(f"expected icvl=(b'type', b'icnv'), got {icvl!r}")

        bwsp = d["."]["bwsp"]
        if bwsp.get("WindowBounds") != expected_bounds:
            raise AssertionError(
                f"expected WindowBounds={expected_bounds!r}, got {bwsp.get('WindowBounds')!r}"
            )
        for key in CHROME_FALSE_KEYS:
            if bwsp.get(key) is not False:
                raise AssertionError(f"expected bwsp[{key!r}]=False, got {bwsp.get(key)!r}")

        icvp = d["."]["icvp"]
        if icvp.get("backgroundType") != 2:
            raise AssertionError(
                f"expected icvp['backgroundType']=2, got {icvp.get('backgroundType')!r}"
            )
        if float(icvp.get("iconSize", -1)) != float(args.icon_size):
            raise AssertionError(
                f"expected icvp['iconSize']={float(args.icon_size)}, got {icvp.get('iconSize')!r}"
            )
        if float(icvp.get("textSize", -1)) != float(args.text_size):
            raise AssertionError(
                f"expected icvp['textSize']={float(args.text_size)}, got {icvp.get('textSize')!r}"
            )
        if icvp.get("arrangeBy") != "none":
            raise AssertionError(f"expected icvp['arrangeBy']='none', got {icvp.get('arrangeBy')!r}")
        if icvp.get("labelOnBottom") is not True:
            raise AssertionError(
                f"expected icvp['labelOnBottom']=True, got {icvp.get('labelOnBottom')!r}"
            )

        alias_raw = icvp.get("backgroundImageAlias")
        if not alias_raw:
            raise AssertionError("missing icvp['backgroundImageAlias']")
        alias = Alias.from_bytes(alias_raw)
        actual_vol = _as_str(alias.volume.name)
        if actual_vol != expected_vol:
            raise AssertionError(
                f"alias volume name mismatch: got {actual_vol!r}, expected {expected_vol!r}"
            )
        actual_posix = _as_str(alias.target.posix_path)
        if actual_posix != expected_posix:
            raise AssertionError(
                f"alias target path mismatch: got {actual_posix!r}, expected {expected_posix!r}"
            )

        app_iloc = d[args.app_name]["Iloc"]
        if tuple(app_iloc) != args.app_pos:
            raise AssertionError(
                f"expected {args.app_name} Iloc={args.app_pos}, got {app_iloc!r}"
            )
        link_iloc = d[args.link_name]["Iloc"]
        if tuple(link_iloc) != args.link_pos:
            raise AssertionError(
                f"expected {args.link_name} Iloc={args.link_pos}, got {link_iloc!r}"
            )

        for hidden in args.hide_items:
            pos = d[hidden]["Iloc"]
            if pos[0] <= args.window_w:
                raise AssertionError(
                    f"expected hidden item {hidden!r} parked off-screen (x > {args.window_w}), got {pos!r}"
                )


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)

    for cmd in ("write", "verify"):
        p = sub.add_parser(cmd)
        p.add_argument("--mount", required=True)
        p.add_argument("--volume-name", required=True)
        p.add_argument("--background", required=True, help="path relative to mount root")
        p.add_argument("--window-x", type=int, default=200)
        p.add_argument("--window-y", type=int, default=120)
        p.add_argument("--window-w", type=int, default=660)
        p.add_argument("--window-h", type=int, default=400)
        p.add_argument("--icon-size", type=int, default=128)
        p.add_argument("--text-size", type=int, default=13)
        p.add_argument("--bg-color", type=parse_hex_color, default=parse_hex_color("#101114"))
        p.add_argument("--app-name", default="Aorta.app")
        p.add_argument("--app-pos", type=parse_xy, default=(180, 210))
        p.add_argument("--link-name", default="Applications")
        p.add_argument("--link-pos", type=parse_xy, default=(480, 210))
        p.add_argument(
            "--hide-items",
            type=lambda s: tuple(x.strip() for x in s.split(",") if x.strip()),
            default=HIDDEN_ITEMS_DEFAULT,
        )
    return parser


def main() -> int:
    args = build_parser().parse_args()
    if args.command == "write":
        write_layout(args)
        print(f"ok: wrote headless .DS_Store layout for '{args.volume_name}' ({args.background})")
    else:
        verify_layout(args)
        print(f"ok: verified .DS_Store layout for '{args.volume_name}' ({args.background})")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except Exception as exc:
        print(f"dmg-layout: error: {exc}", file=sys.stderr)
        raise SystemExit(1)
