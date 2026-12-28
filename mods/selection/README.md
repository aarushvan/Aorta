# aorta.selection

Syntax-aware expand/shrink selection over document text plus an anchor/head pair. Pure Blood
functions and plain owned state in `mods/selection/selection.blood`; tests in
`mods/selection/selection_tests.blood`.

## What works

- **Offsets**: all offsets are UTF-8 byte offsets. Inputs are clamped to the text length and
  snapped left to extended grapheme cluster boundaries, so results never split a character.
  Empty text always gives `(0, 0)`.
- **Words/identifiers**: letters, digits, `_`, `$` and non-ASCII bytes form identifiers. A caret
  at the start, inside, or at the end of a word selects that word; a partial selection snaps
  outward to the whole word.
- **Brackets**: `( )`, `[ ]`, `{ }` pair by nesting; mismatched and unmatched brackets are
  ignored. Each pair offers its inside range (between the brackets) and its full range
  (including brackets), so `(a + (b * c))` expands `b` → `b * c` → `(b * c)` →
  `a + (b * c)` → `(a + (b * c))`.
- **Call/index ranges**: when an identifier sits directly before an opening bracket, the range
  `word(...)` (or `word[...]`, `word{...}`) is offered outside the brackets, e.g. `foo(bar, [baz])`
  expands `baz` → `[baz]` → `bar, [baz]` → `(bar, [baz])` → `foo(bar, [baz])`. A bracket after
  whitespace (`f (x)`) is not attached to the word.
- **Strings**: `"..."` and `'...'` ending on the same line, and `` `...` `` which may span lines,
  with backslash escapes. Words inside a string expand to the word, then the string content
  without quotes, then the whole literal including quotes, then any enclosing bracket.
- **Brackets in strings**: brackets inside a string literal are never paired, so `f("a ) b")`
  still expands `a` → `a ) b` → `"a ) b"` → `("a ) b")` → `f("a ) b")`. An escaped quote does not
  end the string.
- **Comments**: `//` to end of line and `/* ... */` are inert: quotes, words and brackets inside
  them are not candidates. An unterminated quote (apostrophe in prose, or `'`/`"` with no closer
  before the newline) is treated as an ordinary byte, so later brackets still pair. A backtick
  with no closer runs to end of file and is ignored as an unterminated string.
- **Root**: a selection equal to the whole document never expands. When no candidate encloses
  the selection, `expand` returns the normalised range unchanged.
- **Shrink**: `History` remembers the range before each successful expansion, so `shrink` walks
  back exactly to the original caret or selection range. A remembered entry is used only
  if it is valid for the current text and expanding it once reproduces the current selection;
  otherwise it is dropped. With an empty or fully stale history, `shrink` falls back to the
  largest strict candidate range inside the current selection (e.g. `(b * c)` → `b * c` →
  `b`).
- **Lines** (optional helper): `line_span` gives the line containing a caret without its `\n`
  or `\r\n`; `line_selection` gives the full lines touched by a selection. CRLF, a final newline
  (leaving an empty last row) and out-of-range offsets are handled.

## Test command and output

Run in `Aorta\`:

```
tools\hb.ps1 -Lane selection check mods/selection
ok: check

tools\hb.ps1 -Lane selection test mods/selection --engine native
ok listed=0 picked=18 executed=18 passed=18 failed=0 skipped=0 refused=0
```

Covered (18 tests): `std.Storable` + copy; words from caret/partial/end/boundary/whitespace and
identifier bytes; nested brackets with full history round-trip and root no-op; mixed bracket
types with spaces and curly braces; call/index ranges, whitespace separation; strings
double/single with words → content → literal → bracket and history round-trip; brackets inside
strings not pairing and not hiding the real closer; escaped quotes; multiline backticks and a
lone backtick; line/block comments, prose apostrophe and unterminated single-line quote; pure
`shrink` chain; history fallback, stale-entry discard, `clear`, and post-edit staleness;
clamping, empty text, grapheme snapping, reversed selections; `contains`; line helpers on LF,
CRLF and trailing newline.

## Known gaps

- The scanner is lexical, not a full parser. It knows identifiers, strings, comments, the three
  ASCII bracket pairs and `word(`-style ranges; it has no AST nodes for statements, calls with
  whitespace, argument lists without brackets, operators, `<>` generics, regex literals, raw
  strings, heredocs, character literals/lifetimes (`'a` looks like an unterminated quote and is
  skipped as an ordinary byte) or language-specific syntax. Selection of a keyword like `if`
  stops at the word.
- Block comments do not nest (`/* /* */` ends at the first `*/`). Comment content is inert, so
  expanding a caret on a word inside a comment does nothing.
- Each call rescans the whole text once in a single pass and keeps only the best matching range,
  with no candidate-list allocation. Fine for ordinary buffers; on very large documents it is
  done once per key press. Large-document exactness and native perf regression tests cover this.
- `expand` returns forward-facing ranges (`anchor = lo`, `head = hi`); it does not preserve a
  reversed direction on a no-op except through `normalized`, which keeps direction.
- Shrink fallback chooses the largest candidate strictly inside the selection; when two words
  tie (e.g. from a multi-word range) it picks the first in document order.
- Line selection is only a helper; it is not part of the `expand` candidate ladder.
- Not integrated into `app/`; see below for the calls the app would make.

## State and `std.Storable`

`Selection`, `History` and the internal `Span`/`Opening` hold only `u64`, `u8`, `Vec` and fixed
records; there are no linear handles, channels, views or closures. `History` (the expansion
stack) can live directly inside the `S` type of `ui.app.Runner.next` (`std.Storable`); tests
assert `needs_storable<History>()` and `needs_storable<Selection>()`. Nothing needs to live
outside `S`. `History` is affine, so when stored in `S` call its methods with `mut h` and do not
expect implicit copying; `h.clone()` works if a snapshot is needed.

## API

Namespace `aorta.selection`, package `aorta.selection`:

### Types

- `Selection { anchor: u64, head: u64 }` (`Copy`, `Eq`)
  - `Selection.new(anchor, head) -> Selection`
  - `Selection.lo(s) -> u64`, `Selection.hi(s) -> u64`, `Selection.len(s) -> u64`,
    `Selection.is_empty(s) -> bool`
- `History` (`Eq`): plain stack of earlier selections.

### Plain functions (stateless)

- `normalized(text, sel) -> Selection` — clamp both ends to the text, snap left to grapheme
  boundaries, keep direction.
- `expand(text, sel) -> Selection` — smallest enclosing candidate range, or the normalised
  forward range unchanged at the root / when nothing encloses it.
- `shrink(text, sel) -> Selection` — largest strict candidate inside `sel`, or the normalised
  forward range unchanged.
- `line_span(text, at) -> Selection` — the line around `at`, without its line ending.
- `line_selection(text, sel) -> Selection` — full lines touched by `sel`, without trailing
  line ending.
- `contains(outer, inner) -> bool` — inclusive containment of ranges.

### History methods (state in `S`)

- `History.new() -> History`
- `History.depth(h) -> u64` — number of remembered steps.
- `History.clear(mut h)` — forget history (call when the selection is changed by another command
  or the text is edited).
- `History.expand(mut h, text, sel) -> Selection` — expand and push the previous range when it
  changed.
- `History.shrink(mut h, text, sel) -> Selection` — pop back to the previous range; falls back
  to `shrink(text, sel)` when the stack is empty or stale.

### Calls the app makes

- **On startup/open buffer**: nothing. Put `sel: aorta.selection.History` (or just
  `aorta.selection.Selection` if no shrink history is wanted) in `S`; `History.new()` is
  already the default (`stack: []`).
- **Each frame**: nothing; no state to poll and no resources to release. For drawing, read the
  buffer's `anchor`/`caret` as usual; if storing `Selection`, normalise with
  `normalized(text, sel)` and read `.lo()`, `.hi()`.
- **On input**:
  - Expand selection (e.g. Shift+Alt+Right / Expand Selection):
    `let next = aorta.selection.History.expand(mut s.sel, text, Selection.new(b.anchor, b.caret)); b.anchor = next.anchor; b.caret = next.head`.
    For stateless use: `let next = aorta.selection.expand(text, Selection.new(b.anchor, b.caret))`.
  - Shrink selection (e.g. Shift+Alt+Left / Shrink Selection):
    `let next = aorta.selection.History.shrink(mut s.sel, text, Selection.new(b.anchor, b.caret)); b.anchor = next.anchor; b.caret = next.head`.
    Stateless fallback: `aorta.selection.shrink(text, Selection.new(b.anchor, b.caret))`.
  - Optional select line: `let ln = aorta.selection.line_span(text, b.caret)` or
    `aorta.selection.line_selection(text, Selection.new(b.anchor, b.caret))`, then assign
    `b.anchor = ln.anchor; b.caret = ln.head`.
  - Any other selection-changing command or a text edit should call
    `aorta.selection.History.clear(mut s.sel)` so the next shrink starts fresh. Until that is
    wired, stale entries are dropped automatically when they no longer reproduce the current
    range.
- **On exit**: nothing. `History` owns no OS resources or linear values; it is dropped with `S`.

### App-side changes needed (not done here)

- Add `aorta.selection` to the app package dependencies (pure package, no capabilities).
- Add `sel: aorta.selection.History = aorta.selection.History.new()` to the app `S` and
  call `clear` when other commands change the selection or after edits.
- Add key bindings/menu commands for expand/shrink (and optionally line selection) that apply
  the returned `anchor`/`head` pair to the active buffer. No changes are needed in `core/`,
  `pkg/`, `std/`, `workspace.blood` or other mods.
