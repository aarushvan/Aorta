# Aorta Performance Audit

Ranked, evidence-backed speed enhancements for Aorta (repo `Aorta`, branch `t3/integrate-engine-581`).

- **Snapshot:** working tree at HEAD `87e9ed0b` (2026-12-26 02:51 +0530) plus concurrent uncommitted edits by other agents. Line numbers were verified against that tree; function names are included so each item can be re-located if lines drift.
- **Measured binary:** `dist/windows-x64/Aorta.exe`, 15,272,448 bytes, built 02:35:02 (a release build from just before `87e9ed0b`). Numbers below are a baseline of the running release, not a claim about the exact HEAD commit.
- **Method:** read-only code inspection plus (a) the repository's `AORTA_PERF` in-app timers (`app/perf.blood`) and (b) a hidden-desktop launch harness in `bench/profile/harness.c` that launches the release exe on a private desktop with a fresh `AORTA_DATA_DIR`, sets `AORTA_PERF`, and samples window time, process CPU, working set, and private bytes from outside. No production code was edited. Temporary files live under `bench/profile/` only.
- **Scope covered:** startup (`app/main.blood:run`, session/store/settings, fonts, registry/theme, keymap, explorer scan, extension manifests), rendering/input hot paths (`app/view.blood`, `app/editor_surface.blood`, `mods/chrome`, `app/look_adapter.blood`, `app/editor_map.blood`, text measurement, highlighters, minimap), search/index, findbox, preview, terminal, and the main loop's timers.

---

## 1. The bar: RSCode hot-path rules and budgets we mirror

Source: `upstream/rscode/docs/performance.md` and `upstream/rscode/port/results/project/benchmark.md`.

### 1.1 RSCode hot-path rules (quoted in substance)

A hot path is code that runs per frame, per key, or per scroll event: render functions, key handling, list rows, visible editor lines, tokenization.

1. **No I/O on the main thread in a hot path.** No file read, stat, process start, or lock across I/O. Move it to a worker and bring the result back.
2. **Work in proportion to what is in view, not to what exists.** Lists lay out visible rows; the editor shapes visible lines; minimap/overview ruler read only their viewport.
3. **Compute once where state changes, not each time it is read.** Compile regexes once; keep derived settings until settings change; keep directory listings until they change.
4. **Notify the smallest view.** A change inside one part draws only that part; draw again only after a real change.
5. **No allocation storm per frame.** Do not build a `Vec` or a `String` per row or per token for data that did not change.
6. **Tokenize and parse in slices.** Long work yields, runs in the background, or takes a cheap path.
7. **Measure before and after.** A hot-path change comes with before/after numbers from the same machine and hour.

### 1.2 Budgets and gates to mirror for Aorta

| RSCode metric / gate | Budget | RSCode median | VS Code 1.150/1.151 | Aorta equivalent to add |
|---|---:|---:|---:|---|
| `window_s` (launch to first window) | 0.66 s (30%) | 0.65 s | 1.10 s | harness `window_ms` (already measured below) |
| `ready_s` (CPU settled <10% for 2 s) | 2.89 s (30%) | 1.79 s | 12.57 s | harness CPU series (sample every 0.1 s, require 2 s under 10% core) |
| `cpu_s` (CPU time until ready) | 2.42 s (25%) | 1.41 s | 9.99 s | harness `GetProcessTimes` at `ready_s` |
| `idle_pct` (60 to 90 s after launch) | 0.5% of a core (50%) | 0.7% | 0.3-0.9% | harness CPU delta in a quiet window, e.g. 6-16 s after launch |
| `quit_s` | 0.13 s (50%) | 0.12 s | 0.69-0.98 s | harness WM_CLOSE to process exit |
| `peak_footprint_mib` / `peak_rss_mib` | 228 / 343 MiB (10%) | 264 / 367 MiB | 1221 / 1997 MiB | `PrivateUsage` (footprint analog) / `PeakWorkingSetSize` |
| `footprint_mib` / `rss_mib` at 90 s | 207 / 326 MiB (10%) | 234 / 353 MiB | 741 / 1674 MiB | working set + private bytes at a settled point |
| Typing, 50,000-line TypeScript file: p95 per edit | **< 16 ms** | - | - | `app` release test: `App.code(.Type)` + `draw` loop, or hidden-desktop driver with editor focus; p50/p95/p99 |
| Same, comment/trim whitespace | < 16 ms | - | - | same test |
| Scroll frame (Explorer flat and 80 expanded folders x 150 files, editor plain/decorated/tokenized, Extensions, Settings whole tree, Source Control 750 changes, Problems 3000 markers, etc.) | **median, p95, p99 < 8 ms** | - | - | 600 wheel events + draws per case; p50/p95/p99/max |
| Terminal typing frame | p95 < 16 ms | - | - | same typing test with terminal panel open and a live shell |
| Quick Open: score 100,000 files per keystroke | **< 150 ms** | - | - | `aorta.palette` scoring loop over 100k paths; per-keystroke time |
| Command Palette: filter "toggle word wrap" per keystroke | **< 16 ms** | - | - | `Palette.search` over `app_commands()`; per-keystroke time |
| Render counts: a change in one part draws only that part | no unrelated redraw | - | - | draw instrumentation/counters per part (`titlebar`, `sidebar`, `editor`, `panel`, `statusbar`) |
| Memory soak: window footprint over last 5 rounds | <= 1.3x rounds 3-7 | - | - | same harness over 2-5 minutes of browse/typing |

Reference tooling in Blood: `blood profile ENTRY --lines` (and `--alloc`, `--callers`, `--against`), `blood bench`, `std.perf.now_ns()`, `heap_allocs()`, `heap_bytes()`, `buffer_copies()`, and `@budget`. Aorta's in-app timers (`AORTA_PERF=<file>`, slots in `app/perf.blood`) are the fastest way to attribute time before/after a patch.

---

## 2. Baseline measurements

Harness invocation pattern (hidden desktop; stop only the process it started):

```powershell
# built once with llvm-mingw clang (see bench/profile/harness.c)
bench\profile\harness.exe dist\windows-x64\Aorta.exe dist\windows-x64 `
  bench\profile\data-<name> bench\profile\out-<name> <hold_ms> [folder or file]
```

`out-<name>` is the `AORTA_PERF` file. `first_paint_us` is measured by `app/perf.blood` from `perf_init` (after runner/fonts/trust setup) to the first `Runner.next` return; `window_ms` is `CreateProcess` to the first visible window. `allocs` / `heap_bytes` / `copies` are cumulative since `perf_init` (allocation churn, not peak memory).

### 2.1 Scenarios (release exe, fresh `AORTA_DATA_DIR` unless noted)

| Scenario | window_ms | first_paint_us | CPU after window | WS / peak WS MiB | Private MiB | allocs / heap_bytes | copies | draw_us median (max) |
|---|---:|---:|---|---:|---:|---|---:|---|
| Empty window, no folder | 355.7 | 348,461 | 46.9 ms at 1 s; flat afterward (62.5 ms total at 4 s) | 129.8 / 129.8 | 163.9 | 406,480 / 41.7 MB | 70,722 | n/a (no file) |
| Aorta folder, 2,886 tracked files, fresh profile | 358.2 | 353,167 | 421.9 ms by 1.0 s; **+31.2 ms over 1 s -> 6 s (~0.6% core)** | 135.5 / 138.1 | 170.2 | 457,485 / 70.6 MB | 71,160 | ~120-335 |
| Aorta folder, warm second launch (same data dir) | 227.5 | 225,360 | 312.5 ms by 1.1 s; +46.9 ms over 1.1 s -> 6.1 s (~0.9% core) | 135.9 / 138.7 | 170.5 | 459,535 / 71.3 MB | 71,205 | ~130-330 |
| Folder fixture: 1,500 files flat in root (no git) | 355.3 | 363,981 | 109.4 ms at 2 s, 140.6 ms at 4 s | 136.6 / 139.6 | 171.0 | 524,454 / 72.4 MB | 70,927 | **1,289 (1,347)** |
| Folder fixture: 1,500 files in 20 folders (root collapsed, ~23 rows) | 355.3 | 352,631 | 93.8 ms at 1 s, 109.4 ms at 2 s | 132.6 / 135.2 | 167.6 | 421,906 / 51.6 MB | 70,927 | 177 (332) |
| Single file `large.ts`: 56,250 lines, 3.22 MB | 378.5 | 371,915 | 109.4 ms at 1 s, 406.2 ms at 2 s, then flat (453.1 ms at 8 s) | 150.3 / 153.4 | 186.1 | 719,518 / 301.9 MB | 89,136 | ~390-1,175 (112 frames in first 1.6 s) |
| Single file `medium.ts`: 7,200 lines, 402 KB | 352.1 | 346,458 | 140.6 ms at 1 s, 156.2 ms at 5 s | 139.5 / 139.5 | 172.6 | 490,041 / 84.1 MB | 89,068 | ~414-943 (42 frames in first 0.5 s) |
| Single file `small.ts`: 90 lines, ~1 KB | 356.5 (approx.) | 343,357 | 140.6 ms at 5 s | 137.5 / 137.5 | 172.2 | 455,773 / 54.5 MB | 88,679 | ~416-900 |

Key readings from `AORTA_PERF` slots on the 6 s Aorta-folder run (`out-aorta`):

| Slot | Total us | Calls | Per call |
|---|---:|---:|---:|
| 3 `PERF_SESSION_SYNC` | 5,076 | 39 | 0.13 ms |
| 4 `PERF_SYNC_LIVE` | **199,238** | 21 | **9.5 ms avg** |
| 13 `PERF_UPLOAD_MAP` | 254 | 38 | 0.007 ms |
| 0 `PERF_UPDATE` | 87 | 2 | 0.04 ms |
| 14 `PERF_UX_TICK` | 38 | 38 | 0.001 ms |
| 15 `PERF_LSP_POLL` | 7 | 38 | 0.0002 ms |

The 2.5 s fresh-folder run showed `PERF_SYNC_LIVE` = 177,490 us over only 9 calls; the flat-1,500-file fixture showed 40,223-42,235 us over 21 calls; the empty window showed 1,451 us over 17 calls. `PERF_SYNC_LIVE` is by far the largest measured slot during the first seconds after opening a folder (see findings 1 and 3).

Per-keystroke latency is not claimed from this harness: posted `WM_CHAR` messages did not reach the editor on the hidden desktop without interactive focus (the observed frames were startup/indexing frames, not edits). Typing gates below are therefore specified as release `app` tests or a hidden-desktop driver that first focuses the editor.

### 2.2 Registry microbenchmark (existing test, measured with hb.ps1)

Command:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\hb.ps1 -Lane registry test mods/registry --engine native -k "benchmark: lazy registry" --show-output
```

Result: one pass, 1 executed, 1 passed. Timings on this machine:

| Operation | Time |
|---|---:|
| `Registry.new()` | 2 us |
| first `setting()` lookup (loads/indexes settings rows) | 1,406 us |
| second `setting()` lookup | 3 us |
| first `command()` lookup (loads/indexes command rows) | 1,337 us |
| second `command()` lookup | 4 us |
| `keybindings_for(Windows)` (933 rows) | **3,185 us** |
| `menu_items("CommandPalette")` | 3,179 us |
| `visible_menu("CommandPalette", ...)` | 3,346 us |
| `context_keys()` (769 keys) | 484 us |
| `overrides()` | 1,420 us |
| all first lookups total | 14,371 us |

---

## 3. Top 5 findings (do these first)

### #1 Opening a folder blocks the UI thread on a watcher snapshot and duplicates full-tree walks

- **Path type:** startup / folder-open (first loop iterations).
- **Evidence:**
  - `App.sync_live` (`app/history_live.blood:685`) runs on the first loop iteration after `s.root` changes, because `last_live = 0` (`app/main.blood:664`) and `now >= last_live + LIVE_MS * 1e6` (`app/main.blood:738-742`); `LIVE_MS = 250` (`app/main.blood:561`). It calls `aorta.live.Live.watch_root(mut live, s.root)` (`app/history_live.blood:692-699`).
  - `Live.watch_root` synchronously calls `scan_dir(rp, mut entries)` (`mods/live/live.blood:845-884`). `scan_dir` (`mods/live/live.blood:267-291`) recursively lists and `stat`s entries, normalizes every path into a `Map<str, TreeEntry>`, and stops at `SNAPSHOT_LIMIT = 5000` (`mods/live/live.blood:262`). The comment at line 261 says stat-ing 100,000 files froze the window for ten seconds; 5,000 entries is still a visible main-thread stall. It does not skip `.git`, `.blood`, `dist`, `node_modules`, or other ignored directories.
  - Measured `PERF_SYNC_LIVE`: **177,490 us / 9 calls** in the first 2.5 s on a 2,886-file folder, **188,445-199,238 us / 21-22 calls** over 6 s; 40-42 ms on a 1,500-file fixture; 1.45 ms on the empty window. `PERF_UPLOAD_MAP` + `PERF_SESSION_SYNC` + all other slots together are ~0.3-5 ms. The first `sync_live` call contains the `watch_root` snapshot.
  - Root directory is listed twice on open: `tree_children` calls `aorta.explorer_list(dir, TREE_LIMIT)` (`app/files.blood:282-301`, `TREE_LIMIT = 5000` at line 5), then `App.open_folder` calls `s.explorer_open(dir)` (`app/files.blood:316`) -> `Explorer.open` -> `load_dir` -> `aorta.explorer_list(..., MAX_ENTRIES)` again (`mods/explorer/explorer.blood:297-322`, `241-258`).
  - Two complete tree walks start on folder open: `open_folder` pushes `.SearchIndex` (`app/files.blood:318`) -> `aorta.search.Engine.index` -> `serve_index`/`run_index` walks the whole tree in the background (`mods/search/engine.blood:181-243`); `open_folder` -> `sync_files` -> `aorta.fileindex.Index.start` (`app/palette.blood:250-263`) starts a second full walk advanced on the UI thread by `advance_index` (`app/palette.blood:265-273`) in `advance_index`: `s.file_index.step(256)` per loop iteration, with `wait_ms` capped to 8 ms while scanning (`app/main.blood:701-703, 876`). On a 50,000-file tree this second walk needs at least 196 iterations x 8 ms = ~1.6 s even if each step is instant; the background search walk usually finishes first, so the duplicate is also wasted CPU.
  - Measured Aorta folder open: 422 ms CPU from first window to 1.0 s (post-window baseline), working set 135.5 MiB; warm launch still 312 ms CPU by 1.1 s.
- **Estimated impact:** High. Directly affects `window_s`, `ready_s`, `cpu_s`, and folder-open responsiveness; the synchronous snapshot alone accounts for a ~40-180 ms UI stall on real folders (capped at 5,000 entries, so up to ~200 ms on large trees). Duplicate walks waste CPU and memory on every folder open.
- **Risk:** Medium (watch/rename snapshot correctness, explorer root rows, Quick Open incremental results).
- **Minimal patch ideas:**
  1. Move the `scan_dir` snapshot off the UI thread (existing worker/task pool, reply via channel or `std.tasks.spawn` + shared result); or seed it from the file index walk instead of listing again. If it must stay synchronous, lower `SNAPSHOT_LIMIT` (e.g. 512), and skip hidden/ignored directories for the rename snapshot.
  2. Reuse the `tree_children` root listing for `Explorer.open` instead of calling `explorer_list` twice.
  3. Feed Quick Open from the existing `aorta.search.Files` background walk (one walker feeding both consumers) and drop the UI-stepped `aorta.fileindex` walk; or at minimum call `Index.step_for(1_000_000)` instead of `step(256)` + 8 ms polls, and defer indexing until the palette/search UI is opened.
  4. Defer `.SearchIndex` until the Search panel or Quick Open is first shown, or run it only after first paint with a yield.
- **Measurable gates:** `window_s <= 0.66 s`, `ready_s <= 2.89 s`, `cpu_s <= 2.42 s`; main-thread `PERF_SYNC_LIVE` p95 < 2 ms and max < 8 ms per tick on a 2,886-file folder; 0 on-UI-thread walk entries before first paint; Quick Open for 2,886 files usable in < 150 ms on first open.

### #2 Per-edit whole-document recompute: fold ranges and bracket pairs

- **Path type:** typing / edit hot path (every settle after an edit), also cursor moves that change selection.
- **Evidence:**
  - `App.settle` -> `App.surface_settle` (`app/editor_surface.blood:2686`) runs `s.bufs[i].surface_sync_folds(sel_lines)` unconditionally (line 2694), then `surface_sync_pairs()` for `b.len() <= SURFACE_PAIRS_SYNC_BYTES` (lines 2697-2699; constant = 524,288 bytes at line 1352).
  - `Buffer.surface_sync_folds` (`app/editor_surface.blood:1693-1704`): when `rev` changes, `let text = b.surface_text()` (line 1696) -> `Buffer.full_text()` -> `b.doc.value()` (`app/buffer.blood:137`), which is an owned `str` heap copy for any document > 23 bytes. Then `fold_compute_ranges_off(text, tab, 5000, ...)` (`app/editor_surface.blood:322+`): `fold_line_spans(text)` scans the entire text into `Vec<(u64,u64)>`, then `fold_indent_level`/`fold_marker_classify` run per line backward with several `Vec` stacks and `fold_to_indent_ranges`. The 5,000-region limit only caps output, not the full-document scan. This repeats on every keystroke/edit.
  - `Buffer.surface_sync_pairs` (`app/editor_surface.blood:1707-1734`): `b.surface_text()` full copy (1709), `aorta.bracket_pairs(text)` full scan (1710), clones `opens`/`closes` and sorts them twice via `surface_sort_pairs` with cloned scratch vectors (1714-1725), builds `maxes` over every pair. So a 400 KB file pays a full copy + bracket scan + two merge sorts on every key; files > 512 KB escape only the pair half (via `surface_pairs_idle_tick`, `app/editor_surface.blood:2307-2340`) but still pay the full fold copy + scan.
  - Allocation evidence: 10 s sessions on fresh profiles: `small.ts` (90 lines) = 455,773 allocs / 54.5 MB `heap_bytes`; `medium.ts` (7,200 lines, 402 KB) = 490,041 / 84.1 MB; `large.ts` (56,250 lines, 3.22 MB) = 719,518 / 301.9 MB. Startup work is comparable across these, so the growth (~+264k allocs and ~+247 MB cumulative heap for `large.ts`) tracks document size and is consistent with repeated full-text copies (>= 3.22 MB each) plus full scans. Also the large-file run spent 322,877 us in `PERF_UPDATE` over 100 loop iterations (3.2 ms avg) and rendered 112 frames in the first 1.6 s vs 42 frames / 0.5 s for `medium.ts`.
- **Estimated impact:** High. This is the main typing-latency gate risk (`p95 < 16 ms` per edit on a 50,000-line TS file) and a per-keystroke allocation storm that scales with file size even for modest 400 KB files.
- **Risk:** Medium (fold model behavior is covered by folding tests; incremental folds must preserve marker regions, `offSide`, collapsed-region state and selection handling).
- **Minimal patch ideas:**
  1. Stop materializing `full_text()` for folds and pairs. Read lines via rope spans / slices (or reuse the already-built line slices from `syntax_cache`/row spans) so no document-sized `str` copy is made.
  2. Make folds incremental or deferred: recompute the full fold model on open/tab switch/folding command, and after edits either (a) update only regions touched by the edited row range (most indent folds below/above the edit are unchanged), or (b) reuse the existing large-file `pairs_idle_tick` pattern: schedule a full fold refresh 250-300 ms after the last edit (and keep the previous fold model until then, adjusting hidden ranges for the edit delta). Do not block typing on it.
  3. For bracket pairs, defer all sizes to idle (raise/remove `SURFACE_PAIRS_SYNC_BYTES`), or skip `surface_sync_pairs` when the edit's inserted/deleted text contains no bracket bytes and no cached pair spans the edited offsets; compute the closing-bracket sorted index lazily only when a closing bracket needs lookup; reuse vectors with `clear()`/`with_capacity` instead of cloning.
- **Measurable gates:**
  - Typing gate: p95 per edit **< 16 ms** on a 50,000-line TypeScript file (mirror `typing_latency_on_a_large_file`), measured in a release `app` test or hidden-desktop driver with editor focus; also report p50/p99/max.
  - Allocation gate: `heap_bytes()` and `heap_allocs()` deltas around one `App.code(.Type)` on the 3.22 MB file are **constant with document size** (target < 64 KB and < ~100 allocations per edit; currently multi-MB) and `surface_sync_folds`/`surface_sync_pairs` p95 < 1 ms per edit.
  - Heap churn in a 10 s large-file session should drop from ~302 MB toward small-file levels (~60-80 MB).

### #3 `sync_live` re-reads and hashes every open file from disk four times per second on the UI thread

- **Path type:** idle/timer hot path (`LIVE_MS = 250`), every frame that wakes.
- **Evidence:**
  - Main loop calls `s.sync_live(mut live)` every 250 ms whenever a folder is open or buffers are watched (`app/main.blood:561, 664, 738-742`).
  - Inside `App.sync_live` (`app/history_live.blood:685-760`), for every open buffer with a path, line 716 unconditionally computes `let still_ours = disk_matches_saved(s.bufs[bi])` **before** deciding whether it is needed. `disk_matches_saved` (`app/history_live.blood:671-679`) does `std.sys.Fs.read(path)` (whole file bytes), then `std.hash.xxh64(bytes, 0)`, then compares length with `b.disk_len`.
  - The result is used only at line 718 (newly seen buffer), line 724/727 (path moved/Save As), and line 733-735 (`!dirty && (base != disk || tracked_encoding != encoding)`). For a tracked, clean, unchanged buffer with matching base hash/encoding, and for dirty buffers in the common path, it is computed and discarded.
  - Measured: `PERF_SYNC_LIVE` = **199,238 us / 21 calls** (9.5 ms avg) over 6 s on the Aorta folder, **177,490 us / 9 calls** at 2.5 s; empty window = 1,451 us / 17 calls. Idle CPU after settle: +31.2 ms over 5 s fresh (~0.6% of a core) and +46.9 ms over 5 s warm (~0.9%), with 15.6 ms Windows timer granularity; RSCode idle budget is 0.5% (50% margin).
  - With a 10 MB file open, this path would read and hash 10 MB every 250 ms (40 MB/s) synchronously on the UI thread, causing periodic hitches proportional to total open-file bytes.
- **Estimated impact:** High for idle CPU and for periodic 250 ms hitches whenever large files or many tabs are open; also unnecessary disk I/O and antivirus/defender load. `PERF_SYNC_LIVE` is the largest measured slot in the folder scenario.
- **Risk:** Low-Medium (must preserve exact change-detection semantics: own-save echoes, Save As paths, external rewrite conflict prompts, encoding changes).
- **Minimal patch ideas:**
  1. Compute `still_ours` lazily only in the branches that use it: first compute `tracked_path`, `base`, `tracked_encoding`; call `disk_matches_saved` only when `!known || tracked_path != path || (!dirty && (base != disk || tracked_encoding != encoding))`.
  2. Track the last verified file stamp (`stat` size+mtime+id) per buffer and skip re-reading while unchanged; rely on `aorta.live.Live.poll` -> `State.check_file` (`mods/live/live.blood:656+`, already stat-based) to report the path when the disk actually changes, and only verify/hash on the event.
  3. For dirty buffers, use `Live.is_dirty` / `set_dirty` directly without a disk read unless the watcher actually reported a change.
- **Measurable gates:** idle CPU (`idle_pct`, e.g. 6-16 s and 60-90 s after launch) **<= 0.5% of a core**; `PERF_SYNC_LIVE` p95 < 1 ms per tick and total < 10 ms over 5 s in the Aorta-folder and flat-1,500-file scenarios; zero whole-file reads per 250 ms tick for clean tracked unchanged buffers (counter/test around `disk_matches_saved`); typing p95 < 16 ms with a 10 MB file open.

### #4 `syntax_poll` deep-clones the active ThemeMatcher on every loop iteration

- **Path type:** per-frame / per-tick render/update hot path (runs on every `Runner.next` iteration).
- **Evidence:**
  - `App.syntax_poll` (`app/textmate.blood:273-350`) is called once per loop iteration (`app/main.blood:852`). It unconditionally does `let matcher_r = aorta.textmate.clone_matcher(s.syntax_theme)` at line 332 (and again at line 342 for the diff editor's left side) before `s.syntax_cache.absorb(...)`.
  - `clone_matcher` (`mods/textmate/theme.blood:401-410`) calls `clone_node` for every node of the compiled theme trie and `s.clone()` for every semantic style, cloning `Vec<ParentStyle>` (each holding `Vec<str>`), `Vec<(str, u32)>` children, node names, etc. A real theme such as Dark 2026 parsed from `vscode_themes.blood` has hundreds of token-color rules compiled into this trie; every call allocates hundreds of strings/vectors just to pass the matcher by value.
  - When the reply queue is empty and no theme recolour sweep is pending, `absorb` does no work (`rows` loops over an empty batch, `recolor_all` false), yet the deep clone still happens. This is a per-frame allocation storm (rule 5) and repeated derived work (rule 3).
- **Estimated impact:** High per-frame allocation churn; scales with theme size; contributes to steady-state `heap_allocs`/`heap_bytes` on every timer tick and to scroll/typing frame cost even when the syntax worker is idle. The mechanical fix is small and low risk.
- **Risk:** Low.
- **Minimal patch ideas:**
  1. Change `SyntaxCache.absorb` (and `discard`) to take `m: aorta.textmate.ThemeMatcher` as a read parameter (Blood read params borrow) and pass `s.syntax_theme` directly; remove the per-poll `clone_matcher` calls at lines 332 and 342. `absorb` only reads `m`.
  2. Guard the whole match/absorb path: if `ready.is_empty()` and the relevant cache's `recolor_all` is false and no request is needed, return early. Keep the one-time clone only in `syntax_retheme_visible` (theme change) if needed.
- **Measurable gates:** `syntax_poll` with an empty reply queue performs **0 heap allocations and 0 buffer copies** (assert `heap_allocs()`/`buffer_copies()` deltas over 1,000 calls == 0); PERF `allocs`/`heap_bytes` flat across a 6-10 s idle run; scroll frame p95 < 8 ms; typing p95 < 16 ms.

### #5 Explorer sidebar builds every row and every git decoration on every frame

- **Path type:** per-frame draw hot path (affects editor frames too, because the side bar is in the same view tree).
- **Evidence:**
  - `draw` -> `draw_explorer` (`app/view.blood:273+`): line 291 `let side = explorer_sidebar(s)`, line 301 `let owned = side.sections[k].clone()` for every section (clones all rows again), line 321 `aorta.chrome.side_sections_live_view(...)`. The view itself draws only visible rows (good), but the model handed to it is built for the whole tree first.
  - `explorer_sidebar` (`app/look_adapter.blood:700+`) loops `for i in 0..tree.rows.len()` at line 736 and creates a `chrome.TreeRow` for every row in the tree: allocates `id`, `label`, `parts` strings, computes `icon_language` + `aorta.icons.file_icon` per file, `aorta.files.leaf_name` per compact-folder part, `tree.is_selected`/`is_focused_row` per row, and line 741 calls `explorer_git_mark(s, r.path.clone(), dir)` for every non-input row (even with git idle, it checks state; with git active, see next bullet).
  - `explorer_git_mark` (`app/look_adapter.blood:640-680`): for every directory row it calls `aorta.git.Panel.entries(s.git)` (line 649), which builds a sorted, cloned `Vec<(Group, FileItem)>` over every changed file in all groups (`mods/git/worker.blood:382-405`, sorting each group with `list_rows`), then linearly scans that vector for the folder prefix for EVERY folder row (lines 652-657). For files it calls `st.pick_for(rel)` which linearly scans four groups (`mods/git/repo.blood:249-256`). A 750-change Source Control status with 80 expanded folders therefore does 80 full sorts/scans per frame.
  - `tab_strip` (`app/look_adapter.blood:269-325`) compares every tab against every other tab to find duplicate labels (O(T^2), lines 287-295), and calls `aorta.icons.file_icon` + `explorer_git_mark` per tab each frame (316-318).
  - Measured: flat 1,500-file folder (only ~1,500 visible-capable rows, git off, fresh profile) has `draw_us` median **1,289 us** (max 1,347) vs **177 us** (max 332) for a 1,500-file/20-folder fixture whose root is collapsed (~23 rows), and ~120-335 us on the Aorta folder. That is ~+1.1 ms per frame for 1,500 rows with git idle. Linear extrapolation to RSCode's Explorer scroll case (80 expanded folders x 150 files = 12,000 rows) is ~9 ms/frame before any git work; adding 750 changes makes it worse.
- **Estimated impact:** High for Explorer scroll frame budget (median/p95/p99 < 8 ms) and for large workspaces with source control; also taxes every editor frame.
- **Risk:** Medium (cache invalidation; `aorta.chrome` expects `Vec<SideSection>`).
- **Minimal patch ideas:**
  1. Virtualize model construction: pass the tree rows + edit/focus state directly into a slice-based live view (or build `TreeRow` only for visible indices + a few overscan rows) instead of building all rows; avoid the per-section clone in `draw_explorer` (borrow or move sections).
  2. Cache `explorer_sidebar` output keyed by `(tree revision, git status revision, editors revision, look flags)` and reuse it while scrolling; invalidate on actual explorer/git/tab changes.
  3. Precompute git decorations once per git refresh: one pass over `Panel.entries`/status builds `Map<dir, RowDecoration>` (strongest kind + dot) and `Map<rel, RowDecoration>`; look up per row in O(1) instead of calling `Panel.entries` per folder row.
  4. For `tab_strip`, compute labels once and use a `Map<label, count>` for ambiguity; cache per-tab icon and git mark until tabs or git state change.
- **Measurable gates:** scroll frame median/p95/p99 **< 8 ms** in Explorer (flat and 80 expanded folders x 150 files), Source Control (750 changes), focused Explorer beside Source Control, and editor beside an expanded Explorer; allocation gate: drawing one Explorer frame with 1,500 rows allocates O(visible rows), not O(all rows), and calls `Panel.entries` at most once per git refresh (0 per frame).

---

## 4. Remaining findings, ranked (6-18)

### #6 Status bar copies and scans the whole selection on every frame

- **Path type:** per-frame draw hot path.
- **Evidence:** `status_bar` (`app/look_adapter.blood:434-477`), called from `draw` at `app/view.blood:116`. For any non-empty single selection: `let picked = b.slice(lo, hi)` then `aorta.selection_stats(picked, 0, picked.len()).scalars` (lines 472-473) -> `b.slice` copies the entire selection text and `selection_stats` (`core/stats.blood:115`) scans it, every frame, even though the selection did not change.
- **Impact:** High when a large selection exists (select-all in a multi-MB file = multi-MB copy + scan per frame, easily exceeding the 8 ms frame budget); otherwise small.
- **Risk:** Low.
- **Patch:** cache `(buffer id, rev, lo, hi) -> selected scalar count` in App/status state and recompute only when the tuple changes; or count scalars over the rope range without materializing the whole selection; keep multi-selection path as is.
- **Gate:** scroll frame p95 < 8 ms with select-all in a 3 MB file; heap_allocs/heap_bytes delta for repeated draws with unchanged selection == 0.

### #7 Word-wrap draw copies the entire buffer text on every frame

- **Path type:** per-frame draw hot path when `editor.wordWrap` is on.
- **Evidence:** `App.surface_draw_code_in` (`app/editor_surface.blood:3989+`): when `wrap_mode`, line 4012 does `let text = b.surface_text()` (`full_text()` heap copy) before calling `surface_paint_wrapped(s, b, mut v, text, ...)` on every draw, even when `s.wrap_cache` is valid. `surface_paint_wrapped_layout` also runs `aorta.grammars.lex_line` per painted visual row (line 3638) in addition to the cached TextMate spans.
- **Impact:** Medium-High: with word wrap on, every scroll/keystroke frame on a large file copies the whole document (e.g., 3.2 MB/frame at 60 Hz) before painting ~50 rows.
- **Risk:** Low-Medium (wrapped painter uses per-line absolute offsets on `text`; can pass rope/rows or cached text keyed by id+rev).
- **Patch:** keep the owned `wrap_text` cached in App alongside `wrap_cache` keyed by `(buf id, rev)` and reuse it on pure scroll/selection frames; or change the wrapped painter and `aorta.wrap.Layout` helpers to read line slices from the rope. Skip lexing rows already covered by `syntax_cache` when brackets are off.
- **Gate:** scroll frame median/p95/p99 < 8 ms with word wrap on a 50,000-line file; `heap_bytes` per pure-scroll wrapped frame below one row's worth (no O(document) copy).

### #8 Markdown preview and Find widgets copy the full buffer text on hot paths

- **Path type:** per-update and per-frame hot paths while preview or find widget is open.
- **Evidence:**
  - `App.sync_preview` (`app/mdpreview.blood:29-42`) is called at the end of every update (`app/main.blood:529`) and after every chore (`app/main.blood:1120`). When the preview is on and the buffer did not switch, line 40 calls `aorta.preview.Preview.set_source(mut s.preview, b.full_text())` -> a full text heap copy on every event (scroll, mouse move, timer) even if unchanged; `set_source` (`mods/preview/markdown.blood:89-96`) compares the source and reparses on change.
  - Findbox: `findbox_sync` (`app/findbox_hooks.blood:358-376`) on an edit does `s.findbox_text = b.full_text()` (line 369) and then passes `s.findbox_text.clone()` (line 371) into `aorta.findbox.editor_changed` — two full copies per edit while the widget is open. `findbox_pump` (`app/findbox_hooks.blood:442-465`) calls `aorta.findbox.tick(mut s.findbox, s.findbox_text.clone())` (line 460), copying the whole document on every 4 ms scan slice. `findbox_draw_row` (`app/findbox_hooks.blood:548-577`) loops over every match span in the whole document for every painted row (line 558), calling `b.col_of` for spans outside that row (O(rows x matches)); `findbox_row_spans` also materializes/clones the span list each frame (`app/findbox_hooks.blood:525-529`).
- **Impact:** Medium-High on large files when preview/find is open (typing and scrolling copies per event; Find with a common term makes every frame O(rows x matches)).
- **Risk:** Low-Medium (API borrow issues in Blood if passing `s.findbox_text` while mutating `s.findbox`).
- **Patch:** cache preview source by `(buffer id, rev)` and skip `full_text()` when unchanged; cache `findbox_text` by rev and pass it without cloning (move it out with `std.mem.replace(mut s.findbox_text, "")` around the call and put it back, or change `aorta.findbox.tick`/`editor_changed` to take `str` as a borrowed read param); bucket `/binary-search` match spans by row before the per-row loop and pass a row-range view instead of the whole vector per row.
- **Gate:** typing with Find or Preview open p95 < 16 ms on a 50,000-line file; heap_allocs per event constant; scroll with Find open p95 < 8 ms.

### #9 Startup theme and settings loading: repeated full JSONC parses, eager imported themes, uncached builtin theme/matcher

- **Path type:** startup (pre-first-frame), plus settings changes.
- **Evidence:**
  - `settings_load_at` (`app/settings_page.blood:25-42`) -> `load_page` -> `load_scope` -> `parse_scope` (`mods/settingsui/page.blood:126-168, 217-220`) parses each scope's JSONC twice-ish (`import_jsonc` + `Doc.parse`) and walks `settings x fields` (small for 6 supported settings, but duplicates work).
  - `theme_load_settings` (`app/theme.blood:319-338`): `theme_load_imported(data_dir)` lists `User/themes` and reads + parses every imported theme JSON at startup (`app/theme.blood:273-286`), even if never selected; then `theme_bool_setting(text, ...)` plus three `theme_string_setting(text, ...)` calls each go through `setting_raw` (`app/theme.blood:62-99, 322-325`), and each call does `aorta.preferences.Doc.parse(text)` on the entire user settings text — **four full JSONC parses of the same text**.
  - First theme activation (`theme_use_name("Dark 2026")` -> `aorta.themes.full_builtin` -> `real_theme`, `mods/themes/full.blood:1608-1626, 1672-1677`) calls `aorta.vscode.parse_theme(json)` on the embedded theme JSON and then `ThemeMatcher.from_parts` (`app/theme.blood:114-138, 193-206`; `mods/textmate/theme.blood:359-392`) sorts every token rule and inserts it into the trie. Nothing is cached across launches, so this parse + compile cost is paid on every start before first paint.
  - `settings_sync_prefs` (`app/settings_page.blood:56-61`) clones the entire settings page once into `p`, then clones `p` and each `Setting` again inside the 6-iteration loop (`aorta.settingsui.effective_any(p.clone(), d.clone())`), and `effective_any` clones `page` again per call (`mods/settingsui/page.blood:283-296`).
- **Impact:** Medium for startup (`first_paint_us` measured 225-372 ms, `window_s` 228-379 ms); grows with user settings size and number of imported themes; `full_builtin` + matcher compile is fixed work every launch.
- **Risk:** Low (well-covered settings/theme tests; behavior must stay: last valid value wins, imported themes listed when picker opens).
- **Patch:** parse the user settings JSONC once and read all theme keys from the same `Doc`/entries; lazy-load imported themes when the theme picker opens or when `theme_load_settings` resolves to an imported name (only parse the selected one); cache the compiled builtin theme palette + matcher (precompiled table or content-keyed cache, e.g., parse once and persist or lazily compile rules for builtins); change `effective_any`/`settings_sync_prefs` to borrow the page by index/key instead of cloning it.
- **Gate:** `first_paint_us` and `cpu_s` budgets; add startup phase marks under `AORTA_PERF` (run start, settings loaded, theme ready, session restored, first frame) so the 350 ms pre-first-frame time is attributed; settings/theme load < 20 ms on a 100 KB settings.json + 10 imported themes.

### #10 Keymap rebuild at startup pays avoidable parse/clone/sort/dedup work

- **Path type:** startup (before input starts) and keymap change; view key registration per draw.
- **Evidence:** `load_keybindings_startup` (`app/keybindings.blood:238-248`) -> `keymap_ensure` -> `keymap_rebuild` (`app/keymap.blood:428-520`). `rows = s.registry.keybindings_for(platform)` measured **3,185 us** for 933 Windows rows (§2.2). Then for every row it calls `aorta.registry.chord_steps(k.chord.clone())` (re-normalizes/re-splits chord text; `keybindings_for` already cloned each row), clones command/args/when/source into `ResolvedKey` (lines 447-453), constructs `KeybindingResolver.new(defaults, overrides)` which sorts all items with insertion sort + clones (`mods/registry/keymap.blood:177-198, 264-271, 308+`), and `for item in resolver.get_keybindings()` dedups `first_steps`/`next_steps` using nested linear `seen` loops, O(n^2) (`app/keymap.blood:488-519`). `view.blood:143-149` then registers every chord in `next_steps`/`first_steps` as its own view key handler on every draw (hundreds of `v.key` registrations per frame), and `keymap_claim` (`app/keymap.blood:522-537`) linearly scans `first_steps` for each keydown.
- **Impact:** Medium startup (likely ~10-20 ms including registry parse, sort, dedup; 3.2 ms measured for `keybindings_for` alone) plus per-draw view-handler churn and per-key claim scan; first Command Palette/shortcuts/menu opens also pay the lazy registry lookups (3.2-3.3 ms each, 14.4 ms all first lookups).
- **Risk:** Medium (keybinding precedence and chord semantics must stay exact; resolver tests exist).
- **Patch:** build `defaults` directly from registry rows in one pass (cache parsed `Vec<ResolvedKey>` in App/Registry and rebuild only when user keybindings change), store parsed chord steps on `KeyBinding` or skip re-parsing by using `aorta.registry.chord_steps` once, replace the O(n^2) dedup with a `Set`/`Map` keyed by `(key, mods)` or a small indexed array, avoid cloning `rows` twice (`keybindings_for` could return the resolver-ready items for a platform), and register a single key handler in the view that forwards to `keymap_claim`/`keymap_key` if the UI permits, or cache the registration list.
- **Gate:** startup `first_paint_us`/`cpu_s`; `keymap_average_ns` (existing metric) and a new keymap rebuild benchmark < 5 ms total; time-to-first-filter in Command Palette < 16 ms/keystroke.

### #11 Per-row allocations and duplicate work in the plain editor painter

- **Path type:** per-frame draw hot path (every visible row, every frame).
- **Evidence:** in `surface_paint_plain` (`app/editor_surface.blood:3026+`), inside the per-slot row loop:
  - `bp_path.clone()` is passed to `aorta.debugview.gutter_mark_at` at line 3101 and again per gutter row at line 3257 (each clone heap-copies the path when >23 bytes); `surface_gutter_row` also calls `gutter_mark_at` (line 2998) and `is_bookmarked` per row.
  - `for p in pairs.clone()` per row (line 3145) clones the bracket-pair vector; `box_spans.clone()` / `box_carets.clone()` per row (lines 3126, 3180-ish; see `box_spans.clone()` and `box_carets.clone()` in the loop).
  - `aorta.grammars.lex_line(mut lexer, line, mut spans)` runs for every visible row every frame (line 3174) even when `use_tm && cache.buffer == b.id && cache.rev == b.rev()` and the row is covered by the TextMate cache (`cache.rows[...]` is used in `surface_draw_row`), so rows are lexed twice (TextMate worker + per-frame lexer); the lexer spans are only needed for `bracket_walk_row` and unmatched-bracket tone.
  - `aorta.debugview.gutter_mark_at` (`mods/debugview/state.blood:887-916`) loops all breakpoints and calls `same_file_path` (normalizes/lowercases paths) for each, even when idle and `breakpoints` is empty (the empty loop is cheap, but the call + path clone is per row per frame; with N breakpoints it is O(rows x N)).
  - `row_colors` (`app/colorpicker.blood:32-40`, called per row at line 3089) runs `aorta.colorpicker.scan` on every line of JSON/CSS/HTML files, even lines with no color-like token (scans per row per frame).
  - `v.measure_text("MMMMMMMMMMMMMMMMMMMM", mono) / 20.0` at `app/editor_surface.blood:4000-4001` measures 20 glyphs on every draw to derive cell width although font metrics/cell are already known from startup (`s.cell`/`terms.metrics`).
- **Impact:** Medium: ~50-70 visible rows x (2 path copies + pair vec clone + per-row lex + path compares + color scans) per frame; a meaningful slice of the ~0.4-1.2 ms `draw_us` and allocation churn, and worse with many breakpoints or long bracket-heavy lines.
- **Risk:** Low.
- **Patch:** hoist `bp_path`/debug state decisions out of the loop (skip `gutter_mark_at` entirely when `breakpoints.is_empty()` and debugger is idle; pass path as a read param if Blood allows, else reuse one owned copy), iterate `pairs`/`box_spans` without cloning (borrow views or pre-filter to rows before the loop), skip `lex_line` when the TextMate cache covers the row and bracket colorization is off or derive bracket tone from rich spans, cache cell width in App (`s.cell` updated on metrics/font change), and gate `row_colors` on a cheap `#`/`rgb` byte check before calling the scanner.
- **Gate:** scroll frame p95 < 8 ms; allocation profile (`blood profile --alloc` or `heap_allocs` around one `draw` frame) shows O(visible rows) small/zero large-string clones; typing p95 < 16 ms.

### #12 A live terminal shell forces 8 ms polling even when hidden or silent

- **Path type:** idle / timer hot path.
- **Evidence:** `Link.sync` (`mods/term/link.blood:191-222`): `let live = false; for tab in t.tabs { if tab.life is .Live { live = true } }`, then `let idle = if live && wait > 8 { 8 } else { wait }` (lines 218-221). Any live terminal tab — regardless of whether the bottom panel is visible or output stopped — caps the idle wait at 8 ms. `app/main.blood` passes `turn.wait_ms` into `wait_ms` and `r.set_idle_wait_ms(wait_ms)` (around lines 849, 938), so the whole loop wakes ~125 times/s: `upload_map`, `session_tick`, `sync_live` every 250 ms, theme poll, `terms.resize`, channel polls, etc.
- **Impact:** Medium: idle CPU budget (0.5% of a core over 60-90 s) and battery/laptop wakeups after the user opens a terminal; cost persists after closing the panel until the shell exits.
- **Risk:** Low-Medium (need a worker-to-window wakeup path to keep latency low when output arrives).
- **Patch:** let the terminal worker wake the window when output arrives (the `Link` already has a channel to `Terms`; add an `invalidate`/wake callback or use the host wakeup API), then raise the idle cap to 33-50 ms when the terminal panel is hidden/inactive and back off to 100 ms+ when no output has arrived for N polls; keep 8 ms only while the panel is visible and actively receiving output.
- **Gate:** `idle_pct <= 0.5%` with a live PowerShell terminal 60-90 s after launch (panel open and closed); terminal typing frame p95 < 16 ms; output echo latency unchanged (measure key-to-echo).

### #13 Per-iteration session/fold/preview bookkeeping allocates signature strings and copies state

- **Path type:** per-loop-iteration update path (`update` tail and main loop).
- **Evidence:**
  - `session_tick` (`app/session.blood:255-270`) runs every loop iteration (`app/main.blood:680`) and builds `layout_signature(s)` (line 257; iterates every buffer, clones/concats paths; `app/session.blood:233-250`) and `dirty_signature(s)` (line 263; iterates every buffer, formats ids/revs/paths; `app/session.blood:219-231`), allocating strings each time even when nothing changed. On layout change, `session_sync_session` builds a snapshot and `std.json.encode` of it (`app/session.blood:190-209`). Measured `PERF_SESSION_SYNC` 4.5-5.2 ms / 24-62 calls (small in wall time, but pure per-tick allocation).
  - `App.update` tail (`app/main.blood:511-529`) runs `explorer_sync`, `surface_fold_mem_save`, `sync_binding_context`, `sync_preview`, `sync_frame`, `diff_update_hook` after every message. `surface_fold_mem_save` (`app/editor_surface.blood:1583-1616`) computes `fold_collapsed_sig` over all collapsed regions every update; if a fold changed it rewrites `folds.txt` synchronously with `std.sys.write_text` (line 1612) on the UI thread. `sync_frame` allocates a fresh `LookState` via `std.mem.replace(mut s.look, LookState.new())` each update (`app/frame.blood:45-47`). `sync_binding_context` (`app/keybindings.blood:34-160`) sets ~100 keys in two Maps every update even when context flags did not change (called from update tail and every key resolution).
- **Impact:** Low-Medium: per-tick allocation and Map churn; grows with open tabs; contributes to idle `allocs`/`heap_bytes` and makes `heaps` grow over a session. `folds.txt` write can hitch on fold changes.
- **Risk:** Low.
- **Patch:** set a `session_dirty` flag from mutators (open/close/dirty/caret-independent tab changes) and compute `dirty_signature`/`layout_signature` only when flagged, or store a numeric layout hash/generation instead of strings; gate `fold_mem_save` on a fold-model generation counter bumped only by fold toggles, and write `folds.txt` on a worker/debounced timer; allocate `LookState` once and mutate; make `sync_binding_context` compare a compact hash of flags before writing Maps or update only keys derived from state (keep when-clause correctness tests green).
- **Gate:** idle loop iteration `heap_allocs` delta == 0 (no state change); heap_bytes flat across 6-10 s idle; session_tick p95 < 0.1 ms.

### #14 Chrome models (title/status/activity/tab strip) are rebuilt from scratch every frame

- **Path type:** per-frame draw hot path.
- **Evidence:** `draw` (`app/view.blood:35-118`) calls `title_bar(s)`, `activity_bar(s)`, `status_bar(s)` and `tab_strip(s, 0)` every frame. Each allocates fresh vectors/strings: `title_bar` (`app/look_adapter.blood:343-360`) rebuilds actions, menu name array, title `base_name`; `activity_bar` (`235-255`) loops all buffers and builds items; `status_bar` (`434-477`) builds left/right items and formats `Ln/Col` etc.; `tab_strip` (`269-325`) recomputes labels, preview-italic face, Seti icon and git mark per tab; `title_bar_view` measures 8 menu labels every frame (`mods/chrome/titlebar.blood:185-196`); `live_tree_row` / `side` rows call `v.measure_text` for decorations and labels per visible row each frame (`mods/chrome/sidebar.blood:660-740`). `view.blood:143-149` re-registers every keymap first/next step as view key handlers each frame.
- **Impact:** Low-Medium per frame (tens of allocations, ~8 text measurements plus tab work); meaningful as part of the rule-5 "no allocation storm per frame" budget and scales with tab count and chrome state; with many tabs, `tab_strip` also hits #5.
- **Risk:** Low (pure model builders; cached values must invalidate on state/theme/size changes).
- **Patch:** cache chrome models in `LookState`/App with generation/rev keys (theme name, window size, active tab, dirty counts, git head/status rev, title string, panel/side flags); compute `tab_strip` duplicate labels with a count map; skip `measure_text` for fixed strings by caching widths keyed by `(font, text)` on App/View, or use the known font metrics; if the UI allows a single key handler or cached handler list, avoid re-adding hundreds of `v.key` entries per frame.
- **Gate:** per-frame `heap_allocs` for an idle redraw is bounded (target ~0 for unchanged chrome); scroll frame p95 < 8 ms; render-count test shows a chrome-only change does not re-shape editor rows and vice versa.

### #15 Quick Open list refresh during the initial index scan is O(all files) per index step

- **Path type:** interactive startup hot path while palette is open during scan.
- **Evidence:** `App.advance_index` (`app/palette.blood:265-273`) runs each loop step while `file_index.is_scanning()`; when the palette is open and `file_index.rev` changed, it calls `s.palette.set_files(s.file_index.paths.clone(), .Loading)` (line 271) — cloning the growing path vector every step. `Palette.set_files` (`mods/palette/palette.blood:304-310`) moves the files in, then rebuilds `p.masks` with `letter_mask(f)` for **every** file (`for f in p.files { p.masks.push(letter_mask(f)) }`; iterating the field copies each path string) and calls `p.refresh(key)` which re-scores the list (`Palette.find` -> `files_search`, lines 524-600). On a 100k-file tree that is up to ~100k mask builds + mask copies + rescoring per 8 ms index step while Quick Open is open during the scan. `App.sync_files` similarly clones the full paths vector when the palette is open (`app/palette.blood:259`).
- **Impact:** Medium for Quick Open responsiveness during first-open indexing of large repos; compounds with #1. Also `set_files` costs on every palette open for large lists.
- **Risk:** Low.
- **Patch:** throttle palette refreshes from partial index results (e.g., at most every 100-150 ms, or refresh only when the palette is open and the search term changed), append masks incrementally as `file_index` paths grow, avoid `paths.clone` by having the palette reference/borrow the index list or moving a shared snapshot only at throttle points; keep `Palette.set_files` single-pass (build masks while moving rows if ownership allows).
- **Gate:** Quick Open scoring 100,000 files < 150 ms per keystroke (RSCode gate); typing in Quick Open during initial scan p95 < 16 ms; total mask rebuilds < 2 per second during scan.

### #16 Selection word highlight scans each row with an O(line x query) matcher on every frame

- **Path type:** per-frame draw hot path when selection highlight is on and a short single-line selection exists.
- **Evidence:** `surface_paint_plain` computes `query = selection_query(b)` once (`app/editor_map.blood:374-388`: slices the selection, trims, counts UTF-16 units, up to 800 bytes/200 units), then per painted row calls `draw_occurrences` (`app/editor_map.blood:452-466`) which calls `selected_next` (`app/editor_map.blood:390-410`) in a loop: naive case-insensitive search at every byte offset, then `b.col_of` per match (each `col_of` slices the row and walks graphemes from row start). For normal short lines this is cheap; on long lines (minified files) with a common selected word it is O(line bytes x query bytes) per row per frame, plus `b.col_of` rescans from the row start for each match. Similar per-row loops exist for findbox spans (#8) and search spans (`draw_search_spans`, `app/editor_map.blood:440-450`).
- **Impact:** Low-Medium (pathological on long lines / minified code; normal code small).
- **Risk:** Low.
- **Patch:** bound the scan to the visible column window (`left_col..right_col` bytes) and cap matches per row; precompute a lowercase row buffer once per row for `selected_next` instead of `ascii_lower` per byte; compute columns incrementally while scanning rather than calling `b.col_of` from row start.
- **Gate:** scroll frame p95 < 8 ms on a minified 1 MB single-line file with a word selected; per-row contribution profiled with `AORTA_PERF` frame log / `blood profile --lines`.

### #17 Periodic trust-settings read and OS theme poll

- **Path type:** timer / idle hot path.
- **Evidence:** `trust_tick_settings` (`app/trust.blood:110-118`) runs from the main loop every wakeup (line 735) and at most once per second calls `aorta.trust.settings_text(s.trust_root)` — reads/parses the trust settings file from disk on the UI thread. `theme_os_scheme(system_dark_now())` (`app/main.blood:726-729`) runs every 250 ms when the loop wakes and calls the OS dark-mode helper (`aorta.textmate.system_dark_mode`, a C/registry read) even when `window.autoDetectColorScheme` is off. `sync_live` itself caps idle wakeups at 250 ms whenever a root or buffer is open (`app/main.blood:928-930`), so these checks fire ~4x/s.
- **Impact:** Low: small file/registry reads and wakeups, but relevant to the `idle_pct` 0.5% budget and laptop battery; compounds with #3/#12.
- **Risk:** Low.
- **Patch:** only stat the trust file (compare mtime/size) and read/parse on change; read it on a background timer/thread; only call `system_dark_now()` when `s.theme_setting.follow_system` (or `autoDetectColorScheme` may become true) is on, and poll at 1 s or on window focus/theme-change events; avoid the unconditional 250 ms wake cap when no periodic work is due.
- **Gate:** idle_pct <= 0.5% at 60-90 s; zero file reads per second in steady state when trust/settings files are unchanged (counter); no extra wakeups when nothing is pending.

### #18 Render granularity: every state change invalidates the entire window (structural, higher risk)

- **Path type:** architecture / render hot path (rule 4).
- **Evidence:** `r.invalidate(ui.app.MAIN)` is called for nearly every change (`app/main.blood` lines 686-1109, e.g. cursor blink, tree hover, terminal output, LSP poll, git reply, fold memory, palette), and `draw` (`app/view.blood:35-118`) rebuilds the whole tree: title bar, activity bar, side bar (explorer model, #5), tabs, breadcrumbs, editor model + rows, minimap overlay, panel, status bar, overlays. There is no part-level invalidation or cached subtree in the app layer (unlike RSCode's `notify_editor_view`/part views). `view.blood:144-149` and chrome model builders re-run on every draw. Consequence: any keystroke, hover, caret blink, or terminal output pays chrome + sidebar + editor model construction, which is why #5 and #14 matter even when editing code.
- **Impact:** High architecturally; fixes #5/#6/#14 incrementally, but true win requires per-part caching / invalidation. Risk: High (large cross-cutting change; UI runner API may only expose whole-window invalidation).
- **Risk:** High.
- **Patch (staged):** first add cheap dirty checks inside `draw` (model caches keyed by revision for chrome/sidebar/status; skip rebuilding title/status/activity/tab strip when their inputs did not change); avoid full window invalidate for changes that only affect the editor (e.g., caret blink, scroll, syntax reply, minimap upload) if the UI runner can invalidate/repaint only the editor subtree or an overlay layer; add render counters per part to measure. Longer term, split `draw` into cached part views with explicit invalidation, mirroring RSCode's rule 4 and render-count gate.
- **Gate:** `render_counts` test: a change in one part draws only that part; scroll frame p95 < 8 ms; per-frame allocations for unchanged parts == 0.

---

## 5. Startup and hot-path walkthrough notes (what was checked and looked fine)

- **Entry and first frame** (`app/main.blood:557-700`): `Runner.open`, font registration, `App {}` defaults, trust settings read/parse, `perf_init` (timers start here), terminal look, history dir, `live_open`, keybinding startup, store open/claim, `session_startup`, findbox/search history load, `apply_launch`, settings/theme startup, `welcome_startup`, then ~10 scoped worker tasks (`link.serve`, `lsp.serve`, `dap.serve`, search index/search lanes, git, blame, syntax, diff, explorer). Measured first-frame loop return `first_paint_us` = 225-372 ms; window appears at 228-379 ms. `perf_init` starts after trust setup, so pre-trust work (runner/fonts/trust file read) is outside `first_paint_us` but inside `window_ms`/CPU.
- **Fonts** (`mods/icons/fonts.blood:81-84, 63-68`): on Windows both icon faces are embedded (`embedded:codicon`, `embedded:seti`), so registration is cheap. `welcome_register_italic` (`app/welcome.blood:160-166`, called once on first frame in `app/main.blood:688-694`) does one `Fs.exists` + `sh.font` for `segoeuii.ttf`; acceptable (could be skipped until a preview tab is created, minor).
- **Session/store** (`app/session.blood:424-428, 314-429`): reads `recent` + `session.json` via `aorta.store.load_*`; `session_recover` only costs when crash snapshots exist, but note it reads each snapshot text and re-reads/decodes the full on-disk file to compare body (`read_decoded_file` at `app/session.blood:326-334`, `read_decoded_file` 329-334) — for large dirty files recovered after a crash this is startup O(file size); consider comparing hashes instead. `claim`/store paths are lazy and measured cheap when data dir is empty.
- **Settings/theme and keymap**: findings #9/#10.
- **Registry laziness**: `Registry.new()` is free (2 us); tables load on first lookup (measured §2.2). First Command Palette/menu use pays ~3.2-3.3 ms for keybindings/menus, 1.3-1.4 ms for settings/commands, 1.4 ms for overrides, 0.5 ms for context keys. Acceptable, but prewarming in idle or caching parsed rows avoids a hitch on first palette open.
- **Extension/manifest loading**: lazy. `ext_load` (`app/extview_hook.blood:31-36`) runs `aorta.extview` `reload`/`load_icons` (scan root, parse package.json manifests, decode icons via `mods/extview/model.blood:142-190`) only when the Extensions view is used/refreshed or a VSIX is installed; nothing scans extension manifests at startup. Good.
- **Explorer initial scan**: findings #1/#5. Root listing happens twice; two background/UI tree walks; `explorer_sync` runs after every update (`app/explorer_more.blood:203-233`) but its work is bounded by tab count; `explorer_sidebar` model is the expensive part.
- **Text measurement**: `measure_text` is called each frame for the cell sample (`app/editor_surface.blood:4000-4001`), title bar menus (`mods/chrome/titlebar.blood:191`), and visible sidebar rows (`mods/chrome/sidebar.blood:668-735`). No cache; for fixed strings/fonts this is cacheable (#11/#14). `fit_text` calls `measure_text` then may measure a prefix. The `s.cell` fallback constant in `state.blood:347` (7.697265625) matches the default metrics, but `surface_draw_code_in` re-measures every frame; cache it.
- **Highlight / minimap**: TextMate worker slicing (`app/textmate.blood:syntax_worker`, 5 ms deadline, 64-line/64 KB chunks) is bounded; `syntax_poll` matcher clone is #4. Minimap (`app/editor_map.blood:186-232, 96-184`) caches rows and lexer states; `raster`/`raster_rich` clear `width*8` bytes and walk pixels per changed row; upload coalesced 70 ms (`MAP_UPLOAD_QUIET_MS` line 184). Measured `PERF_UPLOAD_MAP` 0.25-0.33 ms over 27-38 calls, negligible in baseline; keep an eye on `sync_minimap` raster cost for theme switches/scroll on huge visible counts (`count = code_h/2` ~330 rows) — candidate to profile later, not top 18.
- **Terminal**: `Terms.resize`/`set_look`/`set_metrics` are cheap when unchanged (`mods/term/term.blood:513-545`); `Link.sync` slices output (`SYNC_BYTES`/`SLICE_NS`, `mods/term/link.blood:191-212`). Finding #12 covers the idle 8 ms poll; terminal painting (`aorta.term` view) was not observed as a per-frame hotspot in baseline (no terminal open) and should be covered by the proposed terminal typing-frame gate.
- **Search** (`mods/search/engine.blood`): search runs on a worker with producer/consumer workers (`run_search`, `feed_files`, `scan_files`), bounded batches; baseline `search-perf.txt` in `.blood/results/` reports 50,501 files indexed in 78 ms and search of 6,000 hits in 868 ms on that fixture. Startup duplicate walk is #1; no blocking search work on the UI thread found besides `findbox` (#8).

---

## 6. Suggested patch order and verification commands

1. **#4 syntax_poll matcher clone** (mechanical, immediate allocation win) + **#6 status_bar selection cache** + **#3 sync_live lazy hash** (small diffs, high measurable win on idle CPU/scroll).
2. **#2 folds/pairs deferral** (typing gate) and **#1 watch snapshot/duplicate walks** (folder-open/ready/cpu).
3. **#5 explorer model virtualization + git decoration map** (scroll gate).
4. Remaining items as profiling directs; #18 is a longer-term architecture item.

Useful commands:

```powershell
# check / test the lane you edit (slot queue respected)
powershell -NoProfile -ExecutionPolicy Bypass -File tools\hb.ps1 -Lane app check app
powershell -NoProfile -ExecutionPolicy Bypass -File tools\hb.ps1 -Lane app test app --engine native

# registry benchmark used above
powershell -NoProfile -ExecutionPolicy Bypass -File tools\hb.ps1 -Lane registry test mods/registry --engine native -k "benchmark: lazy registry" --show-output

# hidden-desktop startup / idle measurement (fresh data dir per run)
$root = (Get-Location).Path
bench\profile\harness.exe "$root\dist\windows-x64\Aorta.exe" "$root\dist\windows-x64" `
  "$root\bench\profile\data-aorta" "$root\bench\profile\out-aorta" 6000 $root
Get-Content bench\profile\out-aorta | Select-String 'perf |rss|slot'
Get-Content bench\profile\out-aorta.frame | Select-Object -First 20
```

For timing gates, add release-mode `app` tests or a driver script that focuses the editor (`cmds.focus(code_id())` / click the code area) before posting keys, records `std.perf.now_ns()` around each `App.code`/`draw` and around 600 wheel events, and asserts the RSCode-style budgets in §1.2. Allocation gates (`heap_allocs`, `heap_bytes`, `buffer_copies`) and render counters are machine-speed independent and can run in ordinary CI, like RSCode's render-count gate.

---

## 7. Temporary artifacts created for this audit

No production code was edited. Temporary artifacts live under `bench/profile/` only:

- `bench/profile/harness.c` — source of the hidden-desktop launch + CPU/memory sampler (kept).
- `bench/profile/README.md` — clean summary of the commands, measurements, and fixture notes (kept).
- Large/generated fixtures (`large.ts`, `medium.ts`, `small.ts`, 1,500-file folder fixtures), compiled `harness.exe`, per-run data directories, and raw `out-*` `AORTA_PERF` logs were temporary and have been removed after recording their numbers in §2 and `bench/profile/README.md`.

---

## Startup CPU-quiet deferral (macOS `ready_s` gap vs RSCode)

In `bench/RESULTS-MAC.md`, Aorta paints its window faster than RSCode (`window_s` 0.18 s vs 0.34 s) and uses less total CPU (`cpu_s` 0.44 s vs 0.92 s), but RSCode reached CPU-quiet sooner (`ready_s` 0.89 s vs 1.87 s).

**Root causes found in the folder-open startup path:**
1. `App.open_folder` (`app/files.blood`) synchronously kicked off full-tree Quick Open indexing (`sync_files` -> `FileIndex.start`, waking every 8 ms on the main loop), queued `.SearchIndex` for full-tree workspace search indexing, and triggered `git_open()`.
2. `trust_load_for_folder` -> `trust_after_change` and `scm_tick` (`app/scm_more.blood`) also eagerly triggered `git_open()` on the first frame.
3. TextMate (`app/textmate.blood`), blame, and LSP were already on-demand (no eager grammar warmup for unopened languages).

**Implemented fix (`StartupGate` in `app/startup.blood`):**
- Arms on the first painted frame (`app/main.blood`) with an 800 ms post-paint settle window (`STARTUP_SETTLE_MS`), waking precisely at the deadline via `startup_wait_ms`.
- Parks automatic Quick Open indexing, workspace search indexing, and Git status scans on folder open until settle, while keeping the visible Explorer tree, tabs, and editor immediate.
- On-demand user actions (`show_palette("")`, `open_search`, explicit trust/SCM actions) bypass the gate immediately.
- Unit tests in `app/startup.blood` verify both deferred release at settle and immediate on-demand bypass (macOS benchmark numbers will be re-measured on Apple silicon separately).
