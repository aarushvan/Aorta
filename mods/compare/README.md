# aorta.compare

Side-by-side text compare model: aligned left/right rows, intra-line changed byte ranges, and
wrapping next/previous navigation over change hunks. Pure owned data; no files, threads or UI.

## What works

- **Aligned rows**: `compare` / `compare_with` split both texts into lines and align them with a
  Myers line diff after anchoring on lines unique to each side. A replace block pairs as many
  lines as both sides have (`Changed`), then the remaining left lines are `Removed` and remaining
  right lines are `Added`. Every left and right line appears once, in order.
- **Line endings**: `\r\n` and `\n` compare equal, a leading UTF-8 BOM is ignored, and a missing
  final newline is not reported as a change. A trailing newline does not add an empty row.
- **Intra-line ranges**: each `Changed` row carries `left_spans` and `right_spans` of half-open
  byte ranges where that line differs from its partner. Ranges are found by a character-level
  Myers diff and always land on UTF-8 character boundaries, so slicing the line at `start..end`
  is safe. `Added`/`Removed` rows carry a whole-line span on their present side.
- **Hunks**: hunks are maximal runs of changed rows merged across at most `hunk_gap` (default 3)
  unchanged rows. Each `Hunk` gives its row range (`first_row..end_row`), the left/right line
  start and count (an insertion has `left_count == 0`), and drives `next_hunk`/`prev_hunk`.
  Navigation wraps, remembers the selection in `Compare.active`, and starts at the first hunk
  (`next_hunk`) or last hunk (`prev_hunk`) when nothing is selected.
- **Bounded cost**: line diffing is capped per region by `Options.max_edits` (default 600). A
  region exceeding the cap becomes one row-for-row changed block and sets `Compare.budget_hit`
  instead of searching further. Unique-line anchoring splits large mostly-equal files so sparse
  edits stay exact and fast. Intra-line diffing is capped by `Options.max_inline_edits` (default
  160); lines longer than `Options.max_inline_bytes` (default 8192 bytes) skip inline matching
  and report the unmatched middle as changed. Row count is linear in the input lines, and trace
  memory is bounded by the edit caps.

## State and lifetime

`Compare` contains only `Vec`, numbers, enums and `Option` (no channels, views or handles), so it
fits directly in the app state `S` of `ui.app.Runner.next` (`std.Storable`). The app may also keep
the two source texts and any line cache beside it; the model stores line numbers only.

## API

Types:

- `Span { start, end }` with `Span.len()`
- `RowKind { Same, Changed, Added, Removed }`
- `Row { kind, left, right, left_spans, right_spans }` — zero-based line numbers, `.None` when
  absent on that side
- `Hunk { first_row, end_row, left_start, left_count, right_start, right_count }`
- `Options { max_edits, max_inline_edits, max_inline_bytes, hunk_gap }`, `Options.standard()`
- `Compare { rows, hunks, budget_hit, .. }` (selection is private)

Compare and inspect:

- `compare(left, right) -> Compare`
- `compare_with(left, right, options) -> Compare`
- `Compare.row_count(c) -> u64`, `Compare.hunk_count(c) -> u64`
- `Compare.active_hunk(c) -> Option<u64>`
- `Compare.current(c) -> Option<Hunk>`, `Compare.hunk(c, index) -> Option<Hunk>`
- `Compare.focus(mut c, index) -> bool` (false keeps the old selection), `Compare.blur(mut c)`

## Integration calls

- **On open/compare**: call `let mut cmp = compare(left_text, right_text)` once the two texts are
  available (or `compare_with` with app limits). Keep `cmp` in `S`.
- **Each frame**: read `cmp.rows`, `cmp.hunks`, `cmp.budget_hit`, `cmp.active_hunk()` and
  `Compare.current(cmp)` to draw the two line columns, highlight `left_spans`/`right_spans`, and
  scroll to the selected hunk's `first_row`. No per-frame work mutates the model.
- **On next/previous input**: call `let idx = Compare.next_hunk(mut cmp, ..)` or
  `Compare.prev_hunk(mut cmp, ..)`; when it returns `.Some(i)`, use `Compare.hunk(cmp, i)` or
  `Compare.current(cmp)` to scroll to `h.first_row` and show hunk `i` of `cmp.hunks.len()`.
- **On jump/click in a hunk list**: `Compare.focus(mut cmp, i)`; clear with `Compare.blur(mut cmp)`.
- **On exit**: nothing to close or release; `Compare` is plain owned data.

## Test command and output

```
Aorta\tools\hb.ps1 -Lane compare check mods/compare
ok: check

Aorta\tools\hb.ps1 -Lane compare test mods/compare --engine native
ok listed=0 picked=85 executed=85 passed=85 failed=0 skipped=0 refused=0
```

Tests cover identical text, intra-line insertions/replacements, Unicode boundary safety,
added/removed and paired replace blocks, CRLF/BOM/final-newline handling, hunk merging and
insertion hunks, wrapping navigation and focus, large mostly-equal files, very different large
files hitting the bounded fallback, inline caps and long lines, randomized edit alignment, hashed
line interning and byte-level prefix/suffix skipping on long lines.

## Known gaps

- No UI view or app wiring lives here; this module is the model only.
- `Compare` keeps line numbers and spans, not copies of the text; the app renders text from its
  own line arrays.
- A missing final newline is intentionally not shown as a difference.
- When `budget_hit` is true, the oversized region is paired row-for-row rather than aligned
  optimally; callers can surface `budget_hit` if they want to indicate a simplified alignment.
- Intra-line diffing is character-based, not word-based; a replacement highlights the changed
  characters (after trimming the common prefix and suffix), not whole words.
