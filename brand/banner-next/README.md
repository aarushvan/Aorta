# Aorta README banner, next composition

A separate 2000 × 800 README banner. It uses the real `brand/aorta.svg` mark and the outlined Aorta wordmark from `brand/render.mjs`; nothing is edited from the existing banner raster.

## Outputs

| File | Purpose |
| --- | --- |
| `banner-next.jpg` | Finished opaque 2000 × 800 README preview, exported from the rasterized layout with macOS `sips` as a quality-92 JPEG. |
| `banner-next.svg` | Generated vector source; the mark and wordmark are embedded outlines from the brand sources. |
| `render.mjs` | Reproducible generator using the same headless-browser rasterizer as `brand/render.mjs`, then `sips` for the JPEG export. |

The intermediate PNG is written only to a temporary directory and discarded, so the folder keeps a single preview beside its reusable source.

## Rebuild

From the repository root, with Node 22+, Chrome, Edge, or Chromium, and `sips` (built into macOS):

```sh
node brand/banner-next/render.mjs
```

`CHROME_PATH` can point at a non-standard browser executable. Add `--proofs <dir>` to write optional 360 px and 720 px readability proofs outside this folder.

## Composition

- Left: the primary crimson Precision Arterial Arch on a warm radial glow, separated from the copy by a thin gradient hairline.
- Right: the real outlined wordmark, a two-line statement at 102 px, and one large `Linux · Windows · macOS` platform row at 63 px.
- A cropped, 3.5%-opacity arch at the right edge adds depth without sitting behind the platform line.
- Copy: `Native code editor written in Blood` and `Linux · Windows · macOS`.
