# aorta.wrap

Soft wrap layout for Aorta: logical lines become one or more visual rows, with a hanging
indent on continuation rows, logical/visual cursor mapping, display-cell tabs and extended
grapheme boundaries. Everything is pure Blood over a `str` and plain numbers; the module owns no
files, processes, windows or native handles.

## State

- `Config { width, tab_cols, hanging, word_wrap, enabled }` holds the view's wrap settings.
  Defaults are `width: 80`, `tab_cols: 4`, `hanging: 0`, `word_wrap: true`, `enabled: true`.
  `Layout.new` normalises them: `width` and `tab_cols` of 0 become 1, and `hanging` is clamped to
  `width - 1` so a continuation row always has at least one content cell.
- `Layout` is the built layout: its normalised `Config` plus a `Vec<VisualRow>` and the text
  length. `VisualRow { line, first, start, end, x, cols }` is one half-open byte range
  `[start, end)` of logical line `line`, excluding the LF, CRLF or lone CR terminator. `x` is the
  display column where the row's text begins (0 on a first row, `hanging` on a continuation row)
  and `cols` is its content width in display cells, so the occupied display range is
  `[x, x + cols)`.
- `VisualPos { row, col }` is a visual row index and a display column from the editor's left edge.
  `Move { offset, row, col, goal }` is a vertical-movement result.
- Every type contains only numbers, booleans and plain owned `Vec`/`str`-free data, so `Layout`
  meets `std.Storable` and can live directly inside the `S` type of `ui.app.Runner.next`. No
  handle must be kept outside it.

## Calls the app makes

On open, resize, wrap-setting change or after a text edit (rebuild from the new text):

```blood
let cfg = wrap.Config { width: pane_cells, tab_cols: tab_size, hanging: 2, word_wrap: true, enabled: true }
let layout = wrap.Layout.new(text, cfg)             // aorta.wrap.Layout.new
```

- `layout.len() -> u64` is the number of visual rows (always at least one).
- `layout.get(row) -> Option<VisualRow>` and `layout.rows() -> Vec<VisualRow>` read rows for drawing.
- `layout.config() -> Config` is the normalised configuration the layout was built with.
- `layout.visual_pos(text, offset) -> VisualPos` is the canonical visual position of a logical
  caret offset (clamped, snapped left to a grapheme boundary). At a soft wrap boundary it picks the
  start of the later row. `layout.offset_to_visual(text, offset)` is the same call by another name.
- `layout.visual_pos_on_row(text, offset, row) -> Option<VisualPos>` returns the position of an
  offset on a particular row, including `offset == row.end` on a wrapped row (for End / selection
  ends); `.None` when that row does not contain the snapped offset.
- `layout.logical_at(text, row, col) -> Option<u64>` (alias `layout.visual_to_offset(text, pos)`)
  is mouse hit testing: nearest grapheme boundary to display column `col` on visual row `row`.
  Columns in the hanging indent or before the first cell clamp to the row start; columns past the
  last cell clamp to the row end; an exact midpoint inside a wide, tab or multi-cell cluster picks
  the later boundary.
- `layout.row_of(text, offset) -> u64` is the canonical visual row of a logical offset.

On input:

- Up / Down: `layout.move_up(text, offset, goal) -> Move` and
  `layout.move_down(text, offset, goal) -> Move`, where `goal` is `Option<u64>`. Pass `.None` on
  the first press to use the current caret column, then pass `.Some(previous.goal)` on later
  presses. Assign `move.offset` to the logical caret and keep `move.goal` in view state.
  `layout.move_vertical(text, offset, delta, goal)` is the `i64`-delta form (negative up, positive
  down); movement stops at the first and last visual rows.
- Home / End on a visual row: `layout.move_home(text, offset) -> u64` and
  `layout.move_end(text, offset) -> u64` (they return byte offsets). Logical-line variants are
  `layout.move_line_home` and `layout.move_line_end`. `layout.row_start(row)`,
  `layout.row_end(row)`, `layout.line_start(line)`, `layout.line_end(line)`,
  `layout.line_first_row(line)` and `layout.line_last_row(line)` return `Option<u64>`.
- `wrap.snap(text, at) -> u64` floors any byte offset to an extended grapheme boundary, clamped to
  the text length.

Each frame (drawing):

- For each visible visual row `r = layout.get(first_visual_row + i)` draw
  `text[r.start..r.end]` starting at display column `r.x` (in cells, before the font's cell
  width), with width `r.cols`. Paint the hanging margin left of continuation rows as editor
  background. A selection slice is clipped per visual row using `layout.visual_pos_on_row` for
  each selection edge (or `layout.visual_pos` for the canonical caret), so selections never cross
  row gaps. Draw the caret at `layout.visual_pos(text, caret)`.

On exit:

- No cleanup call; drop the `Layout` with the view state. Nothing is held outside `S`.

## Behaviour notes

- Display cells: a printable/simple grapheme takes `std.text.grapheme_width` cells, with a
  zero-width cluster counted as one cell so it still has a cursor position. A tab advances to the
  next multiple of `tab_cols` measured from the left edge of the visual row, so a tab stop on a
  hung continuation row accounts for its `hanging` offset. A wide cluster whose width exceeds the
  whole row takes an oversize row of its own and wrapping still makes progress.
- Wrapping never splits an extended grapheme cluster: combining sequences, CJK characters, emoji
  (including ZWJ and flag sequences) and CRLF remain whole. Offsets inside a cluster snap left.
- `enabled: false` keeps one visual row per logical line regardless of width (the app can use
  `cols` for horizontal scrolling). Empty lines and a trailing line terminator each produce a row.
- `word_wrap: true` breaks after the last space or tab that fits on the row; a single word longer
  than the remaining row is hard-broken. When a space itself would overflow, word wrap may keep
  that one trailing whitespace cluster on the earlier row (so the row's `cols` can be one cell
  over `width`) and start the next row on the word. Spaces that merely fit stay at the end of the
  previous row. `word_wrap: false` always breaks before the cluster that would overflow.
- At a soft wrap boundary the canonical caret (`visual_pos`) is at the start of the next row,
  including its `x` hanging offset; `visual_pos_on_row(text, offset, earlier_row)` gives the end
  of the earlier row. At a logical line end the caret is at the end of that line's last visual
  row, before its terminator.
- `line_first_row`/`line_last_row` scan the visual rows linearly; keep a small row-index binary
  search in the app if it needs constant-time lookup by line. `owning_row` inside the module is
  already a binary search.

## Tests

Command run in `Aorta/`:

```
tools\hb.ps1 -Lane wrap test mods/wrap --engine native
```

Actual output:

```
ok listed=0 picked=32 executed=32 passed=32 failed=0 skipped=0 refused=0
```

Covered: hard wraps with half-open ranges and canonical break mapping; empty lines, LF, CRLF,
lone CR and a trailing terminator; wrapping disabled; word wrap at spaces, fallback hard breaks
inside long words, trailing whitespace on overflow, multiple words; hanging indent, its clamping
and continuation content width; tabs at row starts, mid-row, on hung rows and with zero size;
combining marks, CJK, emoji and a ZWJ family staying whole (including a wide cluster in a
one-cell layout); long mixed Unicode lines through the single-pass cluster fast path; round-trip
cursor mapping and hit testing at every grapheme boundary for tabs and wide clusters; vertical
movement across soft rows, short rows and hanging indents with a kept goal column; visual and
logical Home/End; and `std.Storable` copying.

## Known gaps

- The module does not render text, choose fonts or measure shaped pixels; the app converts display
  cells to pixels and draws the rows.
- No word-break dictionaries or language segmentation: break opportunities are only ASCII space
  and tab. Hyphens, punctuation and complex-script line breaking are not break opportunities.
- No bidi reordering, text shaping, selection-painting helper, horizontal scrolling or incremental
  per-line layout cache. `Layout.new` lays out the whole text each time the app rebuilds it.
- The layout stores only the text length, not the text, so callers must pass the same `text` the
  layout was built from to mapping and movement calls. Rebuild after every edit (or on the first
  frame after a revision change) before reading it.
- The module is not wired into `app/`; the app must make the calls above and add the dependency in
  `app/package.blood` as the integrator decides.
