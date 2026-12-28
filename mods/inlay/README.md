# aorta.inlay

Language-server inlay hints for Aorta: decoding `textDocument/inlayHint` replies, converting
protocol positions in UTF-8/UTF-16/UTF-32 to UTF-8 byte anchors, laying labels out in the
editor's display-cell grid, hit testing their screen rectangles, and painting the labels.

## Files

- `inlay.blood` - `Encoding`, `Spot`, position/column conversion, `Hint`/`LabelPart` and LSP
  decoding, `Inlays` (hints with their document revision), `Enabled`/`Settings`/`LayoutInfo`
  (editor settings and controller visibility), `HintCache` (LRU cache), `Frame`, `Placed`,
  `PlacedPart`, `RowInfo`, `Layout`, hit/part testing and `shift_before`.
- `view.blood` - `Look`, `draw_row` and `draw_row_parts`, which paint visible hint labels/parts
  with `ui.View.paint_text` without creating retained nodes.
- `inlay_tests.blood` - unit tests and two headless `ui.Scene` drawing tests.

## What works

- **Unicode positions**: `to_byte` and `to_spot` convert between zero-based lines/columns counted
  in `.Utf8` bytes, `.Utf16` code units or `.Utf32` scalars and UTF-8 byte offsets. Astral
  scalars, combining marks, wide CJK characters, tabs, CRLF and empty text are covered. A column
  inside a character or grapheme cluster snaps back to the start of the cluster, so an anchor
  never splits a user-perceived character. Columns past a row means that row's end; a row past
  the last means the end of the text.
- **Display cells**: `col_of`, `at_col`, `label_cells` and `clean_label` follow the editor's cell
  model (`Buffer.col_of` / `Buffer.at_col` / `cell_cols` in `app/buffer.blood`): tabs advance to
  the next 4-cell stop, wide and emoji clusters take 2 cells, combining clusters take 1, a lone
  zero-width cluster takes 1, and CR/LF/tabs in labels are cleaned to one printable line.
- **Layout**: `layout(text, hints, frame)` places each non-empty label at its grapheme-snapped
  display column plus the width of every earlier hint in that row. Hints are ordered by row,
  byte anchor and then input order; hints at one anchor sit one after another, and `Placed.x` is
  the padded box while `Placed.label_x` is the label start. `pad_left`/`pad_right` add one cell
  each. `Placed.col` keeps the anchor's cell in the original text; `Placed.x` is the shifted
  screen position. Each `RowInfo` stores the row's item range and total added cells.
- **Virtual space for the app's text**: `shift_before(row, col)` returns the cells a row's hints
  insert at or before text column `col`. Text at `col` belongs at `col + shift_before(row, col)`
  cells, so code flows after hint labels. Hints on different rows never affect each other.
- **Hit testing**: `Layout.hit(x, y)` returns the input index of the visible hint whose padded box
  contains the view point. Boxes are half-open (`[x, x+w)`, `[y, y+h)`), include padding, follow
  `Frame.top`/`Frame.left`, and ignore hints scrolled outside the frame, the gutter strip left
  of `Frame.x`, and the area outside the frame. `Layout.hit` returns `.None` for an empty, hidden
  or stale layout.
- **Revision state**: `Inlays.accept(rev, hints)` stores hints for a buffer revision, refuses an
  older revision (`false`, state untouched), replaces on the same revision and accepts empty
  lists on a newer one. `Inlays.layout(text, rev, frame)` (also `layout_inlays`) returns an
  empty layout when hints are hidden or `rev` is not current, so stale hints disappear after an
  edit until the server answers for the new revision.
- **LSP decoding**: `decode(text, jsonValue, enc)` and `parse_hints(text, jsonText, enc)` accept
  the `result` array of `InlayHint` objects. They read `position`, string or label-part-array
  `label` (part values are joined verbatim), `kind` 1/2 (`.Type`/`.Parameter`, anything else
  `.None`), `paddingLeft`, `paddingRight`, and `tooltip` (string or MarkupContent `value`).
  Entries with a bad or missing position or label are skipped; positions clamp through
  `to_byte`; labels are cleaned through `clean_label`. Malformed JSON or a non-array root gives
  `.None` from `parse_hints`. Label-part arrays also decode each part's `tooltip` (string or
  MarkupContent `value`), `command` (`id`/`title`) and `location` (`uri` or LocationLink
  `targetUri` + `targetSelectionRange`/`targetRange`) into `Hint.parts`; `textEdits` presence
  sets `Hint.has_edits`.
- **Editor settings**: `Settings` matches `editor.inlayHints.*` (`enabled`, `font_size`,
  `font_family`, `padding`, `maximum_length` default 43). `Settings.layout_info` resolves font
  size (0, <5 or > editor size falls back to the editor size), font family (empty falls back),
  uniform mode and padding pixels; `layout_with` applies per-line `maximumLength` truncation in
  UTF-16 units (ellipsis, later hints skipped once the line is over the limit, 0 disables) and
  pad boxes. `parse_enabled`, `trigger_modifier` and `Enabled.shows` implement `on`, `off`,
  `onUnlessPressed` and `offUnlessPressed` (Ctrl+Alt without Shift/Meta toggles the latter two).
- **Cache**: `HintCache` is a 50-entry LRU keyed by `(uri, version)` (`get` refreshes recency,
  `set` replaces, `remove`/`clear` drop), matching the editor's `InlayHintsCache` for fast
  restore when switching documents or after undo/redo.
- **Parts, click and tooltip**: `Layout.hit_part(x, y)` returns the `(hint, part)` under a
  point using each part's own text rectangle; `Inlays.part`, `part_tooltip`, `tooltips` (hint
  tooltip then part tooltip) and `tooltip_at` expose click/tooltip data. Commands and locations
  are carried in `LabelPart`; `LabelPart.is_clickable` reports whether a click does anything.

## State placement

Everything is plain owned data (`str`, `Vec`, numbers, enums, `f32`): `Inlays`, `Hint` and
`Layout` contain no channels, processes, windows, linear handles or UI ids, so they fit in the
`S` type of `ui.app.Runner.next` (`std.Storable`). Keep one `Inlays` per open document (or per
buffer record) and the last `Layout` if you want to reuse it for drawing and hit testing in the
same frame. Nothing has to live outside `S`. `Look` is `Copy` and can be built each frame.

## Calls the app makes

`package.blood` depends on `aorta` and `ui` (`allow_ffi: true`). Add
`Dep { name: "aorta.inlay" }` to the app's dependencies. The module does not depend on
`mods/lsp`, so its own lane tests run alone.

### Startup / document switch

```blood
let inlays = aorta.inlay.Inlays.new()   // in App state, shown by default, no hints
```

Keep one `Inlays` for the active document. On switching files call `inlays.clear()`: revisions
restart per document, and `accept` assumes revisions increase within one document.

### When a `textDocument/inlayHint` reply arrives

```blood
// If the app stores the result JSON text:
let parsed = aorta.inlay.parse_hints(text, json_result, enc)   // Option<Vec<Hint>>
if parsed is .Some(hs) { let replaced = s.inlays.accept(rev, move hs) }

// If the app already has the result as std.json.Value from the lsp client:
let hs = aorta.inlay.decode(text, result_value, enc)
let replaced = s.inlays.accept(rev, move hs)
```

`enc` is the negotiated `positionEncoding` (`.Utf8`, `.Utf16` or `.Utf32`); `rev` is the buffer
revision the request was sent at and `text` is that revision's text. `accept` refuses answers
older than the stored revision; with the same or a newer revision it replaces the list, so call
it only with the server's answer for the current request.

### On input

```blood
s.inlays.toggle()                           // or s.inlays.show(on)
s.inlays.clear()                            // document closed or switched
let hover = lay.hit(mouse_x, mouse_y)       // Option<u64>, input index into the hints
let tip = match hover { .Some(i) => s.inlays.tooltip(i), .None => "" }
```

`mouse_x`/`mouse_y` are the same view-space coordinates the code area receives (local to the
`code` column, gutter included at `Frame.x`). The module draws no tooltip popup; the app decides
where to show the returned string. A click on a hint can use the same `hit` result.

### Each frame

```blood
let mono = ui.Font.sized(CODE_PT, ui.FACE_MONO)
// Reuse the cell width the code area already measured, and its geometry:
let frame = aorta.inlay.Frame {
    x: gut, y: 0.0, w: width, h: height, top: b.top, left: b.left, row_h: ROW_H, cell
}
let lay = s.inlays.layout(text, b.doc.rev(), frame)
for row in first..stop {
    // Draw the row's code text with hints shifted:
    // for each text run/grapheme starting at display column c, draw at
    //   x = frame.x - b.left + (c + lay.shift_before(row, c)) * cell
    // and split runs at the `col` of lay.row_hints(row) so text at a hint's anchor
    // starts after the label.
    aorta.inlay.draw_row(mut v, lay, row, mono, aorta.inlay.Look {}, s.hint_hover)
}
```

`Frame.x` is the gutter width (code text starts there when `left == 0`), `Frame.y` the top of
the code area, `top`/`left` the buffer's scroll offsets, and `w`/`h` its visible size. The module
expects the code area's coordinate space: within the `code` column in `app/view.blood`, use
`x: gut, y: 0.0, w: width, h: height`. `draw_row` paints the visible hint labels for `row` at the
same local coordinates as the row text; call it inside the row loop before the gutter cover so
hints scrolled left disappear under the gutter. `s.hint_hover` is the `Option<u64>` from
`lay.hit`; that hint gets `Look.hover_bg`/`Look.hover_text`. Hint label widths are cell counts,
so draw labels in the code font (or a font with the same advance as `cell`); `Look {}` uses the
theme colors `0x8A7D76` (comment tone), `0xE8DFD8` and `0x2A211E`.

`lay.row_hints(row)` returns copies of that row's placed hints when the app needs to split its
text runs. `lay.row_info(row)` gives the compact range and shift for the same job.
`aorta.inlay.x_of(lay, cells)` and `y_of(lay, row)` give the unshifted screen origin of a cell
column or row. `Layout.shift_before`, `Layout.hit` and `Layout.row_hints` work on the `Layout`
value; `Layout` is cheap to copy the reference to and contains owned strings, so keep one per
frame rather than recomputing it for hover and drawing separately.

### On exit

Nothing to stop or release: `Inlays` and `Layout` own no processes, windows, handles or
callbacks. Drop them with app state.

## Public API (`namespace aorta.inlay`)

- Constants/types: `TAB_COLS`, `Encoding { Utf8, Utf16, Utf32 }`, `Spot { line, col }`,
  `Kind { Type, Parameter }`, `LabelPart`, `Hint { at, label, kind, pad_left, pad_right,
  tooltip, parts, has_edits }`, `Settings`, `LayoutInfo`, `Enabled`, `HintCache`, `CacheEntry`,
  `Frame { x, y, w, h, top, left, row_h, cell }`, `Placed`, `PlacedPart`, `PartHit`, `RowInfo`,
  `Layout`.
- Positions/cells: `line_starts`, `line_end`, `row_of`, `to_byte`, `to_spot`, `cell_cols`,
  `col_of`, `at_col`, `label_cells`, `clean_label`.
- Protocol: `decode(text, std.json.Value, enc) -> Vec<Hint>`,
  `parse_hints(text, json, enc) -> Option<Vec<Hint>>`, `LabelPart.is_clickable`,
  `Hint.parts_list`.
- Settings/visibility: `parse_enabled`, `trigger_modifier`, `Enabled.shows`,
  `Settings.layout_info`, `CacheEntry`, `HintCache.new/with_capacity/get/set/remove/clear/len/capacity`.
- State: `Inlays.new`, `accept`, `clear`, `show`, `toggle`, `is_shown`, `is_current`, `rev`,
  `len`, `is_empty`, `hints`, `tooltip`, `hint_at`, `part`, `part_tooltip`, `tooltips`,
  `tooltip_at`, `layout`, `layout_visible`, `layout_settings`; free `layout_inlays`,
  `layout_inlays_visible`, `layout_inlays_settings`.
- Layout/hit: `empty_layout`, `layout(text, hints, frame)`, `layout_with(text, hints, frame,
  settings, editor_font_size, editor_font_family)`, `x_of`, `y_of`, `Layout.is_empty`,
  `Layout.len`, `Layout.item`, `Layout.row_info`, `Layout.row_hints`, `Layout.shift_before`,
  `Layout.hit`, `Layout.hit_part`.
- View: `Look { text, hover_text, hover_bg, type_text, parameter_text }`,
  `draw_row(mut v, lay, row, font, look, hover)`,
  `draw_row_parts(mut v, lay, row, font, look, hover, active)`.

`Layout.items` is public and in sorted order (row, anchor column, input index); `Placed.index`
is the input index that `hit` and `Inlays.tooltip` use. `Layout.item(i)` returns the `i`-th
placed hint in sorted order.

## Needed outside this folder (not changed here)

- `mods/lsp` currently has no `Inlay` request kind: its `Ask` enum has `Completion`, `Hover`,
  `Definition`, `References`, `Symbols`, `Rename`, `Format`, and it does not advertise
  `inlayHintProvider` or send `textDocument/inlayHint` with a range. To feed this module, the
  lsp client needs an inlay ask (for example `Inlay { first_line, first_col, last_line,
  last_col }` in the negotiated encoding, returning `Vec<Hint>` with byte anchors like the
  other answers) plus a capability check. The app's visible row range can be turned into spots
  with `to_spot(text, line_starts(text), row_span_byte, enc)`.
- `app/view.blood` must shift the row text using `shift_before` and split runs at hint anchors
  as shown above; with plain `draw_row` only, labels would paint over following code when the
  app does not move that code right. `app/state.blood` needs fields for `Inlays`, the last
  `Layout`/hover and a toggle command/menu entry. These changes were intentionally not made.

## Tests

```powershell
Aorta\tools\hb.ps1 -Lane inlay check mods/inlay
ok: check

Aorta\tools\hb.ps1 -Lane ds_inlay -Mods inlay test mods/inlay --engine native
ok listed=0 picked=17 executed=17 passed=17 failed=0 skipped=0 refused=0
```

`inlay_tests.blood` covers: all three encodings across BMP, astral emoji, combining clusters,
CRLF, lone CR, empty text and partial-character/partial-cluster columns; display columns for
wide text, tabs, combining marks, label cleaning and `at_col`; layout placement, same-anchor
ordering, padding, multi-cell labels, shifted text and row shifts; clamping, dropping empty
labels and input index retention; hit testing with half-open boxes, row boundaries, vertical
and horizontal scrolling, gutter clipping, padding and zero-size frames; `Inlays` revision,
toggle, stale and clearing rules; JSON decoding of labels, label parts, kinds, tooltips,
padding, bad entries and encoding choice; decoded hints laid out after wide/tab/CRLF text; and
`draw_row` inside a headless `ui.Scene` with hover and without retained-node growth.

## Known gaps

- `data`/resolve is ignored; hints are display-only. `textEdits` presence is decoded as
  `Hint.has_edits` (for a double-click hint) but this module never edits the buffer, and has no
  popup/context menu of its own: the app executes `LabelPart.command`/`location` or applies the
  edits itself using `Layout.hit_part` and `Inlays.part`/`tooltips`.
- Layout measures label widths as display cells from `str_width`/`cell_cols`. Proportional
  fonts, shaping, kerning and fallback glyphs can differ; draw labels with the code font (or a
  same-advance font) so `Placed.w`/hit boxes match what is painted.
- Tab stops in labels are expanded relative to the label start at 4 cells; other control
  characters are counted as one cell and painted verbatim.
- Aorta rows split on LF only. A lone CR stays in its row (matching `Buffer.row_span`), while
  the LSP base protocol also treats a lone CR as a line break; on CR-only files, server
  positions can therefore land in a different row. CRLF and LF files are exact.
- `layout` rebuilds `line_starts` and scans each hinted row from its start on every call; there
  is no cache. For very large files, cache `Layout` in app state per `(text revision, frame,
  hints revision)` or skip layout when nothing changed.
- No line wrapping, bidi reordering or RTL layout; `at_col` is provided for the app's own caret
  math around hints but the module does not move the caret.
- The tooltip kind (plain text vs markdown) is not preserved; `tooltip` is the raw value for the
  app to render. This module has no live language-server test; protocol decoding is tested with
  JSON fixtures and the layout/hit/state/view logic with real values.
