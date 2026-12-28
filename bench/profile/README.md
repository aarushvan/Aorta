# Aorta performance probe (temporary, not production code)

Source for the measurements in `docs/PERF-AUDIT.md`.

## Files
- `harness.c` — Windows hidden-desktop launcher + CPU/memory sampler. Build with the pinned clang:
  `clang -O2 bench/profile/harness.c -o bench/profile/harness.exe -lpsapi`
  (run the exe from `bench/profile` or anywhere; it uses `CreateDesktopW` + `STARTUPINFO.lpDesktop`,
  never the visible desktop, and only kills the process it started).
- Usage: `harness.exe <exe> <cwd> <data_dir> <perf_file> <hold_ms> [app args...]`.
  It sets `AORTA_DATA_DIR=<data_dir>` and `AORTA_PERF=<perf_file>`.
  Optional env: `HARNESS_KEYS`, `HARNESS_GAP_MS`, `HARNESS_KEY_DELAY_MS` (posted `WM_CHAR`;
  on a hidden desktop without interactive focus these did not reach the editor, so no typing
  latency numbers are claimed from them).

## Measured summary (release `dist/windows-x64/Aorta.exe` built 2026-12-26 02:35, fresh data dir)

| Scenario | window_ms | first_paint_us | idle CPU after settle | WS / peak WS MiB | Private MiB | allocs / heap_bytes |
|---|---:|---:|---|---:|---:|---|
| Empty window | 355.7 | 348,461 | 46.9 ms at 1 s; flat to 4 s | 129.8 / 129.8 | 163.9 | 406,480 / 41.7 MB |
| Aorta folder, 2,886 files, fresh | 358.2 | 353,167 | +31.2 ms over 1-6 s (~0.6%) | 135.5 / 138.1 | 170.2 | 457,485 / 70.6 MB |
| Aorta folder, warm second launch | 227.5 | 225,360 | +46.9 ms over 1.1-6.1 s (~0.9%) | 135.9 / 138.7 | 170.5 | 459,535 / 71.3 MB |
| Flat folder, 1,500 files (draw_us median 1,289) | 355.3 | 363,981 | 140.6 ms total at 4 s | 136.6 / 139.6 | 171.0 | 524,454 / 72.4 MB |
| Nested folder, 1,500 files, 20 dirs (draw_us median 177) | 355.3 | 352,631 | 109.4 ms total at 2 s | 132.6 / 135.2 | 167.6 | 421,906 / 51.6 MB |
| `large.ts` 56,250 lines / 3.22 MB | 378.5 | 371,915 | 406.2 ms by 2 s, then flat | 150.3 / 153.4 | 186.1 | 719,518 / 301.9 MB |
| `medium.ts` 7,200 lines / 402 KB | 352.1 | 346,458 | 156.2 ms total at 5 s | 139.5 / 139.5 | 172.6 | 490,041 / 84.1 MB |
| `small.ts` 90 lines | ~356 | 343,357 | 140.6 ms total at 5 s | 137.5 / 137.5 | 172.2 | 455,773 / 54.5 MB |

`AORTA_PERF` slots on the 6 s Aorta folder run: `PERF_SYNC_LIVE` (slot 4) 199,238 us / 21 calls;
`PERF_SESSION_SYNC` (slot 3) 5,076 us / 39; `PERF_UPLOAD_MAP` (slot 13) 254 us / 38;
`PERF_UPDATE` (slot 0) 87 us / 2; `PERF_UX_TICK` 38 us / 38; `PERF_LSP_POLL` 7 us / 38.
The 2.5 s fresh run showed slot 4 = 177,490 us / 9 calls; empty window 1,451 us / 17 calls.

Registry benchmark:
`tools\hb.ps1 -Lane registry test mods/registry --engine native -k "benchmark: lazy registry" --show-output`
=> `Registry.new()` 2 us; first setting 1,406 us; first command 1,337 us;
`keybindings_for(Windows)` 3,185 us (933 rows); `menu_items("CommandPalette")` 3,179 us;
`visible_menu("CommandPalette")` 3,346 us; `context_keys()` 484 us; `overrides()` 1,420 us;
all first lookups 14,371 us.

The large fixture files, generated 1,500-file folders, data dirs and raw `out-*` logs were
temporary and were removed after recording these numbers. Recreate fixtures with any large
realistic TypeScript/Markdown file or folder; all other numbers come from the release binary
and the commands above.
