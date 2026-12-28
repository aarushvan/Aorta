# aorta.graphemes

Grapheme-aware cursor movement and deletion boundaries for Aorta. Pure Blood functions over a
UTF-8 `str` and byte offsets; no UI, files, processes or views. Extended grapheme clusters follow
UAX #29, so combining marks, emoji ZWJ families, skin-tone and variation-selector sequences,
keycaps, regional-indicator flags and CRLF pairs move and erase as one unit and are never split.

## State

None. `Span { start, end }` (half-open byte range) and `Edit { text, caret, span }` are plain
owned values (`std.Storable`); `Span` is `Copy`. There are no handles, caches, tasks or globals,
so nothing has to live outside the `S` type of `ui.app.Runner.next` (and nothing must live
outside it).

## API

Namespace `aorta.graphemes`, package `aorta.graphemes`. Every function clamps offsets to
`[0, text.len()]`.

Types:

- `Span { start: u64, end: u64 }` (`Copy, Eq, Show`) with `Span.len(s) -> u64` and
  `Span.is_empty(s) -> bool`.
- `Edit { text: str, caret: u64, span: Span }` (`Eq, Show`) returned by the apply helpers.

Boundaries (`@budget(max_heap_allocs: 0)`):

- `snap_left(text, at) -> u64` (alias `snap`, `boundary_before`): largest cluster boundary at or
  before `at`; an interior offset floors to the start of its cluster.
- `snap_right(text, at) -> u64` (alias `boundary_after`): smallest cluster boundary at or after
  `at`; an interior offset rounds up to the end of its cluster.
- `is_boundary(text, at) -> bool` (alias `is_grapheme_boundary`): true only for a grapheme
  boundary in `[0, len]`.
- `count(text) -> u64`: number of extended grapheme clusters.
- `cluster_span(text, at) -> Span`: the whole cluster holding an interior offset or starting at a
  boundary; empty at the end for `at >= len`.

Cursor movement (`@budget(max_heap_allocs: 0)`):

- `cursor_left(text, at) -> u64` (aliases `left`, `prev_boundary`, `prev_grapheme_boundary`):
  greatest boundary strictly before `at`, or `0`. From a cluster end it moves to that cluster's
  start.
- `cursor_right(text, at) -> u64` (aliases `right`, `next_boundary`, `next_grapheme_boundary`):
  smallest boundary strictly after `at`, or `len` at/past the end. From an interior offset it
  moves to the end of the containing cluster.

Deletion (`backspace_span` and `delete_span` are `@budget(max_heap_allocs: 0)`):

- `backspace_span(text, at) -> Span` (aliases `backspace`, `backspace_range`): the range Backspace removes at raw
  caret offset `at`. The caret is snapped left first; at `0` the span is empty `[0, 0)`,
  otherwise it is `[previous boundary, snapped caret)` - exactly one whole preceding cluster.
  An offset inside a cluster deletes the cluster before the caret and leaves the cluster holding
  the raw offset intact.
- `delete_span(text, at) -> Span` (aliases `delete`, `delete_range`): the range Delete removes. At/past the end it
  is empty at `len`; otherwise it is the whole cluster starting at the snapped caret (for an
  interior offset, the cluster containing it).
- `apply_backspace(text, at) -> Edit` and `apply_delete(text, at) -> Edit`: return the new text,
  the collapsed caret (`span.start`) and the removed span. No-ops return an owned copy of `text`
  and an empty span.

## Calls the app makes

- **On open**: nothing. Optionally call `count(text)` or `cluster_span(text, at)` for display.
- **Each frame**: nothing. The module owns no state, draws nothing and needs no polling.
- **On input**:
  - Left / Right with a collapsed caret:
    `caret = aorta.graphemes.cursor_left(text, caret)` or
    `caret = aorta.graphemes.cursor_right(text, caret)`.
    The app handles a non-empty selection itself (collapse to its edge) before calling these.
  - Backspace with a collapsed caret:
    ```blood
    let s = aorta.graphemes.backspace_span(text, caret)
    if !s.is_empty() { let _ = b.replace(s.start, s.end, "") }
    ```
    Or `let e = aorta.graphemes.apply_backspace(text, caret)` and commit `e.text` with
    `e.caret` as one undo step. A non-empty selection is deleted by the app as usual.
  - Delete with a collapsed caret: the same with `delete_span` / `apply_delete`.
  - Mouse hits, diagnostics, LSP offsets or stale positions: floor with
    `aorta.graphemes.snap_left(text, offset)`; to include a character under the cursor use
    `snap_right`.
- **On exit**: nothing to release.

## Behaviour notes

- `prev_boundary`/`cursor_left` and `next_boundary`/`cursor_right` are strict: they always move
  at least one byte for `at > 0` / `at < len`, and never land inside a cluster.
- `snap_left` and `snap_right` are inclusive: an existing boundary is returned unchanged.
- All returned cursor offsets and `Span` ends are grapheme boundaries, so slicing text with them
  never splits a scalar or a cluster.
- Empty text returns `0` from all cursor/snap calls and empty spans from all deletion calls.
- CRLF is one cluster: Backspace after `\r\n` removes both bytes; Right from before it skips
  both. A raw offset between CR and LF snaps left to the CR start.
- ASCII runs use a fast path; the slow path consults `std.text.next_grapheme` /
  `prev_grapheme`, which implement UAX #29 extended clusters including ZWJ, Extended
  Pictographic, regional-indicator pairing, Prepend, SpacingMark, Hangul and CRLF.

## Tests

Commands run in `Aorta/`:

```
tools\hb.ps1 -Lane graphemes check mods/graphemes
ok: check

tools\hb.ps1 -Lane graphemes test mods/graphemes --engine native
ok listed=0 picked=12 executed=12 passed=12 failed=0 skipped=0 refused=0
```

Covered (12 tests): `Span`/`Edit` storable values and helpers; empty text and out-of-range
clamping; combining sequences (`e` + two marks), interior offsets and whole-cluster backspace and
delete; emoji ZWJ family, skin-tone technologist and rainbow-flag sequences; paired
regional-indicator flags; keycap, heart + VS16 variation selector; CRLF as one cluster and lone
CR/LF; forward and backward walks over a mixed fixture; an exhaustive sweep of every raw byte
offset (including past the end) checking snapping, boundaries, cursor monotonicity, backspace and
delete spans and applied text; repeated backspace and delete emptying the fixture one cluster at
a time; and exact cluster byte slices for the mixed fixture.

## Known gaps

- Not wired into `app/`; the app must add the dependency and call the functions above as the
  integrator decides. `app/buffer.blood` currently uses `ui.doc.boundary` for cursor and
  selection edits.
- Selection deletion, multi-cursor editing, word movement, Home/End, vertical movement, undo
  history and visual-line layout are the app's or other modules' responsibility; this module only
  supplies grapheme boundaries and single-caret backspace/delete ranges.
- The module does not measure or render clusters, reorder bidi text or shape glyphs.
- Input is a valid UTF-8 `str`; malformed byte sequences are handled by `std.text`'s byte-level
  helpers, not by this module's cursor API.
