# aorta.minimap

Large-document overview computation for a minimap: downsamples a document's lines into a bounded
list of blocks carrying indent, ink density, extent, token count and dominant line kind, and maps
the editor viewport and minimap pointer positions back to document rows.

Pure computation over a `str` and plain integers. No files, processes, windows, network, `ui`
dependency or linear handles. Code and tests are in `namespace aorta.minimap`; the package is
`aorta.minimap`.

## What works

- `Minimap` holds configuration (`rows`, `cols`) and a cache keyed by a caller-supplied `rev`.
  `sync(text, rev)` rebuilds only when unbuilt, `rev` changed, or `rows`/`cols` changed.
  A rebuild is two linear byte scans (count rows, then measure every line once into its block);
  blocks are appended in order and never rescanned per block. Bucket boundaries advance by one
  `ceil(k * doc_rows / rows)` step per block instead of one wide division per document row, so
  syncing very large documents does not pay a software 128-bit divide on every line.
- Block count is `min(rows, doc_rows)`, so a short document gets one block per line and a long
  document gets exactly `rows` blocks. Document row `r` belongs to map row
  `r * blocks / doc_rows`; every block covers at least one row and blocks are contiguous.
- Per line (bytes, no UTF-8 decoding):
  - Leading spaces count 1 column, tabs advance to the next multiple of `TAB_COLS = 4`.
  - `indent` is the column of the first non-whitespace byte.
  - `ink` counts non-whitespace bytes, each 1 column; `extent` is the column after the last
    non-whitespace byte; `tokens` counts runs of non-whitespace bytes separated by spaces/tabs.
  - A trailing CR before LF is ignored; a final line ending still creates an empty last row
    (`"a\n"` is 2 rows), and empty text is 1 blank row, matching `app/buffer.blood`.
- Per block:
  - `first` = first document row, `lines` = rows covered, `cols` = width used.
  - `indent` = smallest leading indent among non-blank lines, clamped to `cols` (0 if all blank).
  - `extent` = largest per-line extent, clamped to `cols` (0 if all blank).
  - `fill` = `ceil(sum of non-whitespace columns / lines)`, clamped to `cols`; a directly
    drawable bar length (0..=cols).
  - `tokens` = total token runs over all covered lines (unclamped).
  - `kind` = highest-ranked line kind covered, rank `Blank < Comment < String < Code`.
- `kind_of(line)` heuristic from the first non-whitespace bytes:
  - `Blank`: empty or only spaces, tabs, CR.
  - `Comment`: starts with `//`, `/*`, `#`, `--`, `<!--`, `*/`, lone `*`, or `*` followed by
    space, tab or `/`.
  - `String`: starts with `"`, `'` or a backtick.
  - `Code`: everything else (including `*ptr`, `-x`, `/ x`, `<div>`, `;`).
- `rows == 0` or `cols == 0` are treated as `1`.
- Viewport and input helpers:
  - `viewport(top, visible, doc_rows, map_rows)` -> `(start, end)` map-row band, end exclusive,
    covering document rows `top .. top + visible`. Clamps `map_rows` to `doc_rows`, pulls `top`
    past the end back to the last row, gives `(start, start)` for `visible == 0`, otherwise
    always at least one row and clamped to the map.
  - `Minimap.band(top, visible)` uses the last synced document.
  - `hit(map_rows, y, height)` gives the map row under a pointer offset in the minimap.
  - `clamp_top(doc_row, visible, doc_rows)` keeps a viewport inside the document.
  - `Minimap.scroll_to(y, height, visible)` gives the document top row to scroll to when the
    pointer is at `y` in a minimap `height` pixels tall.
  - `Minimap.row_of(doc_row)` and `Minimap.doc_row_at(map_row)` convert between rows.
  - `overlay(top, visible, doc_rows, map_rows, height, min_px)` and
    `Minimap.overlay(top, visible, height, min_px)` return an `Overlay` for drawing a legible
    viewport indicator: a one-row band on a very large document grows symmetrically to at least
    `min_px` pixels tall (clamped to `height`), shifts back inside the track near the ends, snaps
    outward to whole pixels, and exposes `shade_top` / `shade_bottom` scrim spans so content
    outside the viewport can be dimmed. Degenerate maps or `visible == 0` give an empty overlay.

## Public API

```blood
const DEFAULT_ROWS: u64 = 96
const DEFAULT_COLS: u64 = 48
const TAB_COLS: u64 = 4

enum Kind { Blank, Comment, String, Code }          // Copy, Eq, Show
struct Block {                                      // Copy, Eq, Show
    pub first: u64, pub lines: u64, pub cols: u64,
    pub indent: u64, pub extent: u64, pub fill: u64,
    pub tokens: u64, pub kind: Kind
}
struct Minimap {
    pub rows: u64, pub cols: u64,                   // configuration; cache fields are private
}

Minimap.new() -> Minimap
Minimap.with(rows: u64, cols: u64) -> Minimap
Minimap.sync(mut m: Minimap, text: str, rev: u64) -> bool     // true when rebuilt
Minimap.invalidate(mut m: Minimap)
Minimap.blocks(m: Minimap) -> [Block]
Minimap.len(m: Minimap) -> u64
Minimap.map_rows(m: Minimap) -> u64
Minimap.doc_rows(m: Minimap) -> u64
Minimap.is_built(m: Minimap) -> bool
Minimap.at(m: Minimap, map_row: u64) -> Option<Block>
Minimap.row_of(m: Minimap, doc_row: u64) -> u64
Minimap.doc_row_at(m: Minimap, map_row: u64) -> u64
Minimap.band(m: Minimap, top: u64, visible: u64) -> (u64, u64)
Minimap.scroll_to(m: Minimap, y: f32, height: f32, visible: u64) -> u64

kind_of(line: str) -> Kind
viewport(top: u64, visible: u64, doc_rows: u64, map_rows: u64) -> (u64, u64)
hit(map_rows: u64, y: f32, height: f32) -> u64
clamp_top(doc_row: u64, visible: u64, doc_rows: u64) -> u64

struct Overlay {                 // Copy, Eq, Show
    pub y: f32, pub h: f32,
    pub start: u64, pub end: u64,
    pub shade_top: f32, pub shade_bottom: f32
}
overlay(top: u64, visible: u64, doc_rows: u64, map_rows: u64, height: f32, min_px: f32) -> Overlay
Minimap.overlay(m: Minimap, top: u64, visible: u64, height: f32, min_px: f32) -> Overlay
```

## Visual polish helpers (`visuals.blood`)

Pure palette and geometry helpers used by the minimap renderer:

- `slider_fill(state)`, `slider_outline(state)` and `slider_style(state)` for `SliderState`
  `.Resting`, `.Hover`, `.Dragging`: fill alpha rises `0x85 < 0x90 < 0x9C` and outline alpha
  rises `0x1A < 0x33 < 0x4D`, with a crisp 1 px edge and compact corner radius.
- `slider_rect(ov, panel_width, state)` returns the pixel band over an `Overlay`.
- `left_border_color()` and `left_border_rect(panel_height)` describe the subtle 1 px left
  separator.
- `DecorationKind` (`.Error`, `.Warning`, `.SearchHit`, `.GitAdded`, `.GitModified`,
  `.GitDeleted`), `decoration_lane`, `decoration_color` and `decoration_rect` place pixel-snapped
  overview markers: errors/warnings on the right rail, search hits across the width, git marks
  in the left gutter just inside the separator. Markers are at least `MARKER_MIN_PX = 2` px tall
  and clamped inside the panel. `map_row_of` and `line_decoration_rect` address markers by
  document line.
- `section_header_color()` and `section_header_rect(...)` return the subtle 1 px section rule
  aligned to the top of the map row containing the section line.

## State and `std.Storable`

`Minimap` holds only `u64`/`bool` fields and a `Vec<Block>` of plain `u64`/`Kind` fields, so it
meets `std.Storable` and fits directly in the `S` type of `ui.app.Runner.next` / `ui.app.run`.
No handle, task, window, view, closure or other linear value lives outside `S`. The test
`minimap is storable and starts empty` checks this at compile time through
`keep<T: std.Storable>`. There is no exit or flush step; the cache is freed with `App`.

## App integration (not yet wired; app/ is untouched)

1. State (`app/state.blood`), add to `App` (one cache per open buffer if tabs should keep their
   minimaps, or a single active-buffer cache):
   ```blood
   pub minimap: aorta.minimap.Minimap = aorta.minimap.Minimap.new()
   ```
   No `Msg` variant is needed; the module handles no keys or commands.
2. Each frame, before drawing the code/minimap area, configure and sync with the active buffer:
   ```blood
   s.minimap.rows = map_cells            // e.g. (minimap_h / cell_h).to_u64(), at least 1
   s.minimap.cols = map_cols             // minimap_w / cell_w, at least 1
   let _ = s.minimap.sync(s.bufs[s.active].doc.text, s.bufs[s.active].doc.rev())
   ```
   `sync` is cheap when `rev`, `rows` and `cols` are unchanged (it returns `false`). If the same
   `Minimap` is reused for another buffer whose `doc.rev()` could equal the previous buffer's
   revision, call `s.minimap.invalidate()` on the tab switch. After editing, the document's new
   `rev()` triggers the rebuild on the next frame; nothing else is needed.
3. Each frame drawing the minimap, inside the minimap panel (use a canvas or rects from
   `ui.View`; colors only from `app/theme.blood`):
   ```blood
   let n = s.minimap.len()
   if n > 0 {
       let bh = area_h / n.to_f32()
       let cw = area_w / s.minimap.cols.to_f32()
       let visible = (code_area_h / ROW_H).to_u64()
       let (v0, v1) = s.minimap.band(s.buf.top.to_u64(), visible)
       // Viewport band: fill rect from y = v0 * bh to y = v1 * bh with c_hover or c_select.
       let bs = s.minimap.blocks()
       for i in 0..n {
           let b = bs[i]
           if b.kind != .Blank {
               let x = b.indent.to_f32() * cw
               let y = i.to_f32() * bh
               let w = b.fill.to_f32() * cw
               // Bar: x..x+w, y..y+max(bh, 1.0).
               // .Code => c_muted, .Comment => c_faint, .String => tone_color(.StringLit),
               // .Blank => nothing.
           }
       }
   }
   ```
   `b.extent` is available for a wider, dimmer second bar or for hit decoration if wanted.
4. On input, when the pointer presses or drags inside the minimap panel (with `y` relative to the
   minimap top):
   ```blood
   let top = s.minimap.scroll_to(y, area_h, visible)
   s.bufs[s.active].top = top.to_f32()
   ```
   Let the code view clamp/scroll as it already does, then settle. Wheel input over the minimap
   can adjust `top` directly; the band follows on the next frame. No key handling is in this
   module. Clicking outside or an unbuilt/empty minimap returns 0 rather than trapping.
5. On exit: no call.

## Known gaps

- The app does not call this module yet, and it draws no minimap itself: bars, viewport band and
  colors above are integration work for `app/`.
- Columns are byte columns, not display cells. UTF-8 continuation bytes count as columns, so
  CJK, emoji and combining marks make `fill`/`extent` approximate; no grapheme or width handling.
- Kind is a first-bytes heuristic, not a lexer: multiline comments/strings, `#include`-style
  preprocessor lines (reported `Comment`), template literals spanning lines and lines that open
  with a quote but continue as code are not distinguished. Search matches, diagnostics, cursor,
  selection and folding markers are not summarized.
- `sync` trusts the caller's `rev`. Editing text without changing `rev` needs `invalidate()` or
  one stale cache persists. One `Minimap` caches one document and configuration.
- Edits rebuild the whole document on the next sync (linear in bytes); there is no incremental
  block update between revisions.
- `rows` only bounds the number of blocks; it does not limit memory for a huge `cols` (no
  per-column allocation is done, so `cols` is just a clamp value).

## Test command

From `Aorta`:

```
powershell -NoProfile -ExecutionPolicy Bypass -File tools\hb.ps1 -Lane minimap test mods/minimap --engine native
```

Real output:

```
query-v2 test scope=reaching
aorta.minimap.randomly shaped small documents keep block invariants (depth 0, Direct) native
  pass cases=8
ok listed=0 picked=186 executed=186 passed=186 failed=0 skipped=0 refused=0
```

`powershell -NoProfile -ExecutionPolicy Bypass -File tools\hb.ps1 -Lane minimap check mods/minimap`
prints `ok: check`.
