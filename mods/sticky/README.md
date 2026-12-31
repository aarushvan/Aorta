# aorta.sticky

Sticky scroll scope computation: pure, deterministic, language-agnostic functions that turn
document lines plus a viewport `top` and `height` into the scope headers to pin above the code.

## What works

- **Brace scopes**: `{` ... `}` blocks, with inclusive ranges ending on the matching `}` row.
  Braces inside `"..."`, `'...'`, `` `...` ``, `//` line comments and `/* ... */` block comments
  (including block comments spanning rows) are ignored.
- **Allman braces**: a line holding only `{` (plus optional whitespace or a trailing `//` comment)
  attaches its scope to the previous non-blank line, so `fn f()` is the header rather than `{`.
- **Indentation scopes**: a code-bearing line whose next code-bearing line is indented more opens
  a scope that ends on its last body row. Blank lines and comment-only lines never open, extend or
  close a scope and are excluded from the end row. Tabs advance to the next multiple of
  `TAB_COLS` (4).
- **Merging**: when a brace scope and an indentation scope share a header row, they are emitted
  once with the wider end and kind `.Brace`. In brace languages the enclosing inner scopes are
  otherwise found by indentation as well, so both cues agree.
- **Viewport rules**: `compute(lines, top, height)` returns scopes enclosing row `top` whose
  header row is strictly above `top` (a header that is still on screen is drawn as a normal
  line), outermost first. It returns empty for an empty document, `height == 0`, or `top` past the
  last row. A closing-brace row is still inside its brace scope.
- **Text helper**: `compute_text(text, top, height)` splits with `std.text.lines` and calls
  `compute`; a final newline adds no row and empty text has no rows.

## Public API (`namespace aorta.sticky`)

- `const TAB_COLS: u64 = 4`
- `enum ScopeKind { Brace, Indent }` (`@derive(Copy, Eq)`)
- `struct Scope { pub header: u64, pub end: u64, pub indent: u64, pub kind: ScopeKind }`
  (`@derive(Copy, Eq)`); `header` is the row to draw, `end` the inclusive last row of the scope,
  `indent` the header's indentation columns.
- `indent_of(line: str) -> u64` - indentation columns of a line (tabs expanded).
- `scopes(lines: [str]) -> Vec<Scope>` - every scope in the document, ordered by header row,
  shared headers merged.
- `enclosing(lines: [str], row: u64) -> Vec<Scope>` - scopes containing `row` inclusive,
  outermost first; empty when `row` is past the last line.
- `innermost(lines: [str], row: u64) -> Option<Scope>` - last entry of `enclosing`.
- `compute(lines: [str], top: u64, height: u64) -> Vec<Scope>` - sticky headers for the viewport.
- `compute_text(text: str, top: u64, height: u64) -> Vec<Scope>` - same from a whole string.
- `struct StickyIndex` - reusable scope-stack index for scroll frames: `new`, `rebuild(lines)`,
  `ensure(lines, revision) -> bool`, `all()`, `scope_count()`, `compute(top, height)`,
  `enclosing(row)` and `innermost(row)`. Build/ensure once per document revision, then indexed
  lookups binary-search sorted headers and walk a parent chain in O(log n + depth) with no line
  rescan; `builds` counts full scans and does not change during lookups. Repeated queries after
  `ensure` reuses the stack without allocating a temporary chain: a non-empty `compute` or
  `enclosing` allocates only its returned list, empty results and `innermost` allocate nothing,
  and `all` allocates once for its copy.

A `Vec<str>` argument is accepted wherever `[str]` is declared (auto-borrow).

## Calls the app makes

On open: nothing.

Each frame (drawing, after the document rows and viewport are known):
- Build or reuse `rows: Vec<str>` from the buffer's row spans (strip the line ending, exactly as
  `Buffer.row_span` does), or pass the whole text to `compute_text`.
- `let sticky = aorta.sticky.compute(rows, top_row, visible_rows)` where `top_row` is the first
  visible document row and `visible_rows` is the editor viewport height in rows.
- For `i` in `0..sticky.len()`: draw `rows[sticky[i].header]` as the `i`-th pinned row above the
  document (normally at `y = i * line_height`). `sticky[i].end` can be used to dim or cap stale
  scopes; `sticky[i].indent` is available for optional guide alignment.

On input: no calls of its own. Editing, scrolling or resizing only changes what is passed to
`compute` on the next frame.

On exit: no cleanup call and no process or OS resource is held.

## State

There is no stateful object. `Scope` is `Copy`, and `Vec<Scope>` holds only integers and an enum,
so both fit in the `S` type of `ui.app.Runner.next` (`std.Storable`); the app may cache the last
`(text revision, top_row, visible_rows)` and its `Vec<Scope>` directly in `S`, or keep a
`StickyIndex` and call `ensure` plus `compute` per scroll row. Nothing needs to live outside it. Tests take the packages `aorta.sticky` and (through the test harness) `std.text`.

## Known gaps

- `compute`/`scopes` rescan all lines on every call, O(rows) with a small constant; for very large
  documents keep a `StickyIndex` built once per document revision, which turns scroll-frame lookups
  into O(log n + depth) with zero rescans.
- The brace scan is lexical, not a parser: braces in raw/multiline strings, heredocs, regex
  literals or preprocessor tricks are treated as code. `#if 0` style disabled blocks are not
  understood.
- Indentation scopes are heuristic: multiline expressions such as a wrapped function call or a
  continuation line are treated as scopes. Brace scopes are lexical, so brace-shaped data in
  strings that span rows is not recognised.
- Allman detection only recognises a line that is exactly `{` with optional whitespace or `//`
  comment; `{ /* note */` is attached to its own row.
- Only spaces and tabs count as indentation; other Unicode whitespace is treated as code.
- Sticky headers are chosen from the single row `top`, not from the first non-blank visible row;
  a blank row at the end of an indentation body shows only the outer scopes.
- Scope depth is unbounded; the caller decides how many pinned rows fit in the viewport.

## Test command and output

From `Aorta`:

```
powershell -NoProfile -ExecutionPolicy Bypass -File tools\hb.ps1 -Lane sticky test mods/sticky --engine native
```

Real output:

```
query-v2 test scope=workspace
ok listed=0 picked=29 executed=29 passed=29 failed=0 skipped=0 refused=0
```

`tools\hb.ps1 -Lane sticky check mods/sticky` reports `ok: check`.
