# Aorta brand mark

The Precision Arterial Arch is Aorta’s primary mark. Its two crimson blades share a silhouette across the standalone mark, Windows tile, and macOS squircle.

| File | Use |
| --- | --- |
| `aorta.svg` | Primary transparent mark and source for both crimson blades. |
| `aorta-small.svg` | Simplified mark with stronger contrast and a wider cut between the blades at small sizes. |
| `aorta-mark-mono.svg`, `aorta-mono.svg` | One-color silhouette for templates and tray contexts. Both inherit `currentColor`. |
| `aorta-square.svg`, `aorta.ico` | Full-bleed Windows and favicon artwork. The ICO includes 16, 24, 32, 48, 64, 128, and 256 px entries. |
| `aorta-*.png` | Transparent mark exports at 16, 24, 32, 48, 64, 128, 256, 512, and 1024 px. |
| `frame_mark_pixels.txt` | The 16 px mark as 16 rows of 64 RGBA bytes, ready to paste into `app/frame_mark.blood`. |
| `aorta-banner.png` | 2000 × 800 banner with the standalone arch and outlined wordmark. |
| [`mac/assets/AppIcon.png`](../mac/assets/AppIcon.png), [`AppIcon.icns`](../mac/assets/AppIcon.icns) | Padded macOS icon and packaged iconset. |

Run `node brand/render.mjs` from the repository root to regenerate the packaged artwork and stage the title-bar pixels. The renderer needs Node 22+ and Chrome, Edge, or Chromium. On macOS it also runs `iconutil` to make the ICNS.

Run `node mac/render-dmg-bg.mjs` after regenerating the compact mark to refresh the installer background at 1× and 2×.
