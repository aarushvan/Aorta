# aorta.boxselect

Column (rectangular) selection, virtual spaces and rectangular paste with tabs. Pure Blood over
document text; no files, processes, windows or native handles are touched. Tests live in
`mods/boxselect/boxselect_tests.blood`.

## What works

- **Rectangle model**: `BoxSel { anchor, head }` holds two visual `Point { row, col }` values.
  `top`, `bottom`, `left` and `right` normalise direction, so dragging up or left selects the same
  rectangle as dragging down or right. The rectangle covers rows `top..=bottom` and cells
  `[left, right)`. A zero-width rectangle (`left == right`) is a column of carets, one per row.
- **Rows and offsets**: rows come from `aorta.LineIndex` (LF, CRLF and lone CR each end a row; a
  trailing terminator leaves an empty last row). Byte offsets are UTF-8 offsets and always snap
  left to an extended grapheme boundary before a point is taken.
- **Display columns**: `text_width`, `line_width` and `column_of` count cells, not bytes. A tab
  advances to the next multiple of `tab_cols` from the column where it starts (default 4; `0` is
  treated as 1). Wide clusters use their display width, combining clusters count as one cell.
  Tabs in pasted text therefore land on the same stops as tabs typed in the document.
- **Whole-cluster selection**: a non-empty rectangle selects every whole grapheme that intersects
  its column range. A tab or wide cluster that straddles `left` or `right` is selected whole, never
  split. A zero-width rectangle seats a caret at the nearest boundary on each row (ties pick the
  later boundary).
- **Virtual spaces**: columns may exceed a row's width. `offset_at` and `virtual_pad` clamp to the
  row end and report how many spaces are needed to reach a later column. `carets` marks such seats
  `virtual: true` with the requested column and the row's end offset. Typing or pasting into a
  short row pads it with spaces to the rectangle's left column first. A column equal to the row
  width is the end of the line, not virtual space.
- **Extending**: `BoxSel.extend(text, row_delta, col_delta)` moves only the head; rows clamp to the
  text and the head column is kept across rows of different widths, so vertical movement through
  rows in a rectangle stays in the same visual column (and can sit in virtual space). `with_head`
  is the absolute form for mouse drags; `from_offsets` builds a rectangle from normal anchor/caret
  byte offsets; `start(row, col)` makes a collapsed rectangle.
- **Rectangular paste**: `paste(text, sel, clip, cfg)` splits `clip` into rows on CRLF, LF or CR
  (one trailing line terminator is dropped, so `"a\nb\n"` is two rows and `"a\n\n"` is `"a"` plus
  one empty row). Each selected row has its selected bytes replaced by a clipboard row, with
  spaces first when the row is shorter than `left`. Tabs in clipboard rows are kept as tabs and
  measured from the column where the paste row starts.
  - Fewer clipboard rows than selected rows: clipboard rows tile down the rectangle
    (`rows[(row - top) % count]`), so one copied line fills every selected row.
  - More clipboard rows than selected rows: the first rows fill the selected rows; the remaining
    rows become new document rows inserted directly below `bottom` (existing rows below move
    down), each padded with `left` spaces to stay aligned. Bottom's own suffix stays on bottom, and
    new rows use bottom's line ending, or `\n` when bottom has none.
  - Empty clipboard text changes nothing.
  - `insert` is the typing form of `paste`: single-line text goes into every selected row.
  - `Edit.carets` has one collapsed caret after every pasted row, selected rows first and then
    inserted rows, with `row`, `col` and `offset` recomputed on the new text.
- **Copy**: `copy(text, sel, cfg)` joins each row's selected bytes with `"\n"` and appends spaces
  for selected virtual cells, so copied rows keep the rectangle's width. A zero-width rectangle
  copies `""`.
- **Erase**: `erase(text, sel, cfg)` removes the selected bytes on every row and returns one caret
  at each deletion point. Rows shorter than the rectangle are untouched; a zero-width rectangle is
  a no-op. Line endings are never rewritten.
- **State**: `Config`, `Point`, `BoxSel`, `RowSpan`, `Caret` and `Edit` contain only numbers,
  booleans, owned `str` and `Vec` of those; all satisfy `std.Storable` (asserted in the tests) and
  can live directly in the app's `S` type. Nothing here is linear or needs to live outside `S`.

## Test command and output

Run in `Aorta\`:

```
tools\hb.ps1 -Lane boxselect check mods/boxselect
ok: check

tools\hb.ps1 -Lane boxselect test mods/boxselect --engine native
ok listed=0 picked=16 executed=16 passed=16 failed=0 skipped=0 refused=0
```

Covered (16 tests): `std.Storable` types and defaults; display widths for tabs (4, 8, 2 and 0
configs), CJK, combining marks and emoji; row widths, `column_of`, `point_at` and grapheme
snapping across CRLF/LF rows; `offset_at` midpoint rounding for tabs and wide cells, row/column
clamping, and `virtual_pad`; zero-width virtual carets, spans and `BoxSel.caret`; rectangle spans
over tabs, short rows and wide cells, reversed endpoints, out-of-range rows and whole-cluster
coverage at tab/wide edges; `from_offsets`, `extend` in all directions with clamping, virtual
columns and the extreme negative delta, and `with_head`; typing into equal, short, empty, tabbed
and wide rows with caret results; rectangular paste with tabs from non-zero start columns, short
rows padded with spaces, cyclic tiling with fewer clipboard rows, zero-width virtual paste, and
overflow rows inserted below the rectangle for LF, CRLF, last-row-without-newline and suffix cases;
empty clipboard, empty document, identical paste, blank clipboard rows and clipboard splitting on
CRLF/CR/LF; erase on selected rows and untouched short rows; copy padding, wide-cluster copy and
copy-to-paste round trip; LF/CRLF/lone-CR/trailing-newline documents; wide-character paste and
erase; and head-seat rounding at interior columns with reversed carets.

## Known gaps

- Not wired into `app/`, `Buffer` or `ui`; see the calls and app-side changes below. There is no
  rendering, mouse hit-testing from pixels, keybinding or clipboard access here.
- The module follows `aorta.LineIndex`, where a lone CR is a row break. The current
  `app/buffer.blood` splits rows only on LF (stripping a trailing CR), so a document containing a
  bare CR away from a line end would disagree between the two until the app aligns its row model.
- Editing a rectangle whose edge falls inside a tab or wide cluster replaces the whole cluster, so
  the replacement text starts at that cluster's start rather than the exact visual column; the
  surrounding columns are not re-padded in that case. Copy keeps the whole cluster too, so such a
  row can be wider than the rectangle.
- Virtual space is padded with spaces only; the module never converts leading spaces to tabs.
- Backspace/Delete on a zero-width rectangle are not implemented: only clearing a non-empty
  rectangle (`erase`) is. The app should fall back to its single-caret delete for zero-width
  boxes.
- Carets returned by `edit` results are plain per-row carets, not a `aorta.cursors.Cursors`
  value; the app decides whether to show a multi-caret column or hand them to another module. A
  zero-width `BoxSel` still represents a uniform caret column.
- Each call rebuilds `aorta.LineIndex` from the text (O(n)); fine for event-time calls, not for
  per-pixel work on very large documents.

## API

Namespace `aorta.boxselect`, package `aorta.boxselect` (depends on `aorta` core):

### Types

- `Config { tab_cols: u64 = 4 }` (`Copy`, `Eq`); `Config.new(tab_cols) -> Config` clamps 0 to 1.
- `Point { row: u64, col: u64 }` (`Copy`, `Eq`).
- `BoxSel { anchor: Point, head: Point }` (`Copy`, `Eq`)
  - `BoxSel.new(anchor, head) -> BoxSel`
  - `BoxSel.top(s) -> u64`, `BoxSel.bottom(s) -> u64`, `BoxSel.left(s) -> u64`,
    `BoxSel.right(s) -> u64`, `BoxSel.rows(s) -> u64`, `BoxSel.cols(s) -> u64`,
    `BoxSel.is_empty(s) -> bool`
  - `BoxSel.caret(s, text, cfg) -> Caret` (head seat)
  - `BoxSel.extend(s, text, row_delta: i64, col_delta: i64) -> BoxSel`
  - `BoxSel.with_head(s, text, row, col) -> BoxSel`
- `RowSpan { row, lo, hi, line_width, virtual_cells: u64 }` (`Copy`, `Eq`)
- `Caret { row, col, offset: u64, virtual: bool }` (`Copy`, `Eq`)
- `Edit { text: str, changed: bool, carets: Vec<Caret> }` (`Eq`)

### Reading and geometry

- `line_width(text, row, cfg) -> u64` — display width of a row without its terminator; 0 past the
  last row.
- `text_width(s, start_col, cfg) -> u64` — display width of single-line text `s` starting at
  screen column `start_col` (tabs relative to that column; stops at a line break).
- `point_at(text, at, cfg) -> Point`, `column_of(text, at, cfg) -> u64` — clamped, grapheme-snapped
  visual position of byte offset `at`.
- `offset_at(text, row, col, cfg) -> u64` — nearest caret-seat byte offset at display column
  `col`; rows clamp to the last row, columns past the row end clamp to its end.
- `virtual_pad(text, row, col, cfg) -> str` — spaces needed at the row's end to reach `col`; `""`
  when already there or when `row` is past the last row.
- `spans(text, sel, cfg) -> Vec<RowSpan>` — per-row byte range and selected virtual cells.
- `carets(text, sel, cfg) -> Vec<Caret>` — one head-column caret per row of the rectangle.
- `from_offsets(text, anchor, caret, cfg) -> BoxSel` — rectangle from two byte offsets.
- `start(row, col) -> BoxSel` — collapsed rectangle (anchor = head).
- `BoxSel.extend(...)`, `BoxSel.with_head(...)` as above.

### Edits and clipboard

- `copy(text, sel, cfg) -> str`
- `paste(text, sel, clip, cfg) -> Edit`
- `insert(text, sel, typed, cfg) -> Edit` — same as `paste` for typed input
- `erase(text, sel, cfg) -> Edit`

## Calls the app makes

### State in `S`

Keep the rectangle beside the buffer, not inside `Buffer` itself:

```blood
box: aorta.boxselect.BoxSel = aorta.boxselect.start(0, 0)
column_mode: bool = false
```

`box` is plain owned data (`std.Storable`), so it fits in the `S` type of `ui.app.Runner.next`
with no handle, channel, view or closure kept outside it. `cfg` is `aorta.boxselect.Config {}`
or `aorta.boxselect.Config { tab_cols: TAB_COLS }` (use the same tab size the view draws with).

### On startup / open buffer

Nothing is allocated or polled. When column selection mode is turned on, or before the first drag,
set `s.box = aorta.boxselect.start(row, col)` from the caret's row and display column.

### Each frame (drawing)

```blood
let spans = aorta.boxselect.spans(text, s.box, cfg)
for sp in spans {
    // paint text[sp.lo..sp.hi] on row sp.row; when sp.virtual_cells > 0 the rectangle also
    // covers sp.virtual_cells cells past the row's text, up to s.box.right()
}
let cs = aorta.boxselect.carets(text, s.box, cfg)   // one caret per row at head col
let head = s.box.caret(text, cfg)                     // head caret to scroll into view
```

`head.offset` is the buffer offset of the head; `head.col` may exceed the row width when
`head.virtual` is true. Nothing needs polling; the module is stateless between calls.

### On input

- Toggle column mode on: `s.column_mode = true; let p = aorta.boxselect.point_at(text, b.caret, cfg); s.box = aorta.boxselect.start(p.row, p.col)`.
- Toggle off / Escape: `let c = s.box.caret(text, cfg); b.anchor = c.offset; b.caret = c.offset; b.goal = c.col; s.box = aorta.boxselect.start(c.row, c.col); s.column_mode = false`.
- Shift+Alt+arrow or column-mode arrow movement:
  ```blood
  s.box = s.box.extend(text, row_delta, col_delta)   // e.g. (-1i64, 0i64), (1i64, 0i64), (0i64, -1i64), (0i64, 1i64)
  let c = s.box.caret(text, cfg)
  b.anchor = c.offset
  b.caret = c.offset
  b.goal = c.col
  ```
- Mouse drag: `s.box = aorta.boxselect.start(row, col)` on press, then
  `s.box = s.box.with_head(text, row, col)` on move.
- Typing: `let e = aorta.boxselect.insert(text, s.box, typed, cfg)`. If `e.changed`, commit
  `e.text` as one undoable splice (for example `b.become_text(e.text, first.offset, last.offset)`,
  or a direct replacement with the delta) and use `e.carets` as the new caret positions.
- Paste: `let e = aorta.boxselect.paste(text, s.box, clipboard_text, cfg)`; same commit.
- Backspace/Delete: `let e = aorta.boxselect.erase(text, s.box, cfg)`. If `e.changed`, commit
  `e.text`; if not (zero-width rectangle), run the normal single-caret erase.
- Copy: `let clip = aorta.boxselect.copy(text, s.box, cfg)`; put `clip` on the clipboard when
  it is non-empty.
- After any paste/erase, set `s.box` from the returned carets when they share a column:
  `s.box = aorta.boxselect.BoxSel.new(aorta.boxselect.Point { row: e.carets[0].row, col: e.carets[0].col }, aorta.boxselect.Point { row: last.row, col: last.col })`,
  or simply `s.box = aorta.boxselect.start(c.row, c.col)` for the head caret. `Edit.carets`
  carries every row when the pasted lines end at different columns.

### On exit

Nothing. Drop `box` with the view state; there are no OS resources, linear values or handles to
release.

### App-side changes needed (not made here)

- Add `Dep { name: "aorta.boxselect" }` to `app/package.blood`.
- Add the `box` field above to the app's `S` (and optionally a `column_mode` flag) and route
  Shift+Alt+arrow, mouse drag, copy, paste, typing and erase through the calls above.
- Use `spans(...).virtual_cells` and `head.virtual` when painting so the box and caret show
  virtual space past short rows.
