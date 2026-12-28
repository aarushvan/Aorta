# aorta.highlight

Incremental Blood syntax highlighting: a row-cached lexer with multi-line state, plus reusable token
runs for the visible viewport.

## What works

- **Tokens**: Blood keywords, type names (built-in `u8`/`u64`/`str`/`bool`/... and capitalized names),
  numbers (decimal, `_` separators, radix `0x`/`0b`/`0o`, floats and exponents, numeric suffixes),
  strings with backslash escapes, character literals with escapes, `//` line comments, nested
  `/* ... */` block comments, and operator/punctuation runs. Plain identifiers and whitespace emit no
  span; the caller's default text color is the `Plain` tone.
- **Multi-line state**: `State { block, string }` carries nested block-comment depth and an open
  double-quoted string from one row to the next. Quotes, comment markers and keywords inside comments
  or strings are inert. An unterminated string continues on the following row.
- **Incremental edits**: `Highlight.replace` splices the text and row starts, then re-lexes from the
  edited row. It stops as soon as the state entering a surviving later row matches the state cached
  for that row; that row and every row after it keep their cached runs. `lexed()` reports the total
  row lexes (initial pass plus edits) so tests can assert reuse.
- **Viewport runs**: `viewport(h, first, last, mut out)` clears one caller-owned `Vec<Span>` and fills
  it with the runs of rows `[first, last)`, clamped to the document. Offsets are absolute document
  bytes (a row's cached runs are stored relative to its start and rebased on copy). No allocation is
  needed once `out` has grown to the largest viewport seen.
- **Edits and line endings**: spans of CRLF rows exclude both `\r` and `\n`; row starts are bytes after
  `\n`. Reversed or out-of-range offsets are clamped/swapped, an empty edit returns `false`, and
  inserting/deleting newlines or replacing across rows keeps rows, states and runs aligned.

## State and ownership

`Highlight` is plain owned data (`str`, `Vec` of rows containing `u64`, `State`, `Vec<Span>`), so it
satisfies `std.Storable` and can live directly inside the `S` type of `ui.app.Runner.next`. No linear
handle, thread, file or OS resource is held and nothing has to live outside `S`. Dropping the value on
tab close is the whole cleanup; there is no exit call. `Span`, `State` and `Tone` are `Copy` values.

## Exact calls

```blood
// on open (the constructor takes ownership of the string it highlights)
let hl = aorta.highlight.Highlight.new(text.clone())

// after any text change that replaced document bytes [lo, hi) with `inserted`
// (for example the splice from an editor undo/change); no-op edits return false
let changed = aorta.highlight.Highlight.replace(hl, lo, hi, inserted)

// each frame, for visible rows [first, stop) with `runs` declared once beside the state
let runs: Vec<aorta.highlight.Span> = []
let count = hl.viewport(first, stop, mut runs)
for sp in runs {
    // sp.start..sp.end is an absolute byte range in hl.text(); sp.tone picks the color
}

// on exit / tab close: drop `hl`; call nothing
```

A caller that already knows the whole new text can reset instead of splicing:
`hl = aorta.highlight.Highlight.new(next_text.clone())`.

Other calls used by the app or tests:

| Call | Returns | Meaning |
|---|---|---|
| `Highlight.new(move text: str)` | `Highlight` | Index rows and lex the whole text once. |
| `Highlight.replace(mut h, lo, hi, inserted)` | `bool` | Incremental splice; `false` when empty and unchanged. |
| `Highlight.viewport(h, first, last, mut out)` | `u64` | Clear `out`, append absolute spans for clamped rows `[first,last)`, return count. |
| `Highlight.row_spans(h, row, mut out)` | `u64` | Clear `out`, append one row's cached row-relative spans without re-lexing. |
| `Highlight.len(h)` / `Highlight.rows(h)` | `u64` | Text bytes / row count (empty text has one empty row). |
| `Highlight.text(h)` | `str` | Copy of the highlighted text. |
| `Highlight.row_span(h, row)` | `(u64, u64)` | Byte range of the row without its line ending. |
| `Highlight.state_at(h, row)` | `State` | Lexer state at the row start (default past the end). |
| `Highlight.lexed(h)` | `u64` | Total rows lexed so far. |

Integration outside this folder (not edited here): add `Dep { name: "aorta.highlight" }` to
`app/package.blood`, create a `Highlight` beside each buffer, call `replace` with the same splice
applied to the document, and replace the `syntax.lex_line` loop in `draw_code` with one `viewport`
call per frame. `Span.tone` maps to theme colors in `app/theme.blood`; no theme change is required for
the core tones, though `Tone` is this package's own enum, not `syntax.Tone`.

## Tests

Command run in `Aorta/`:

```
tools\hb.ps1 -Lane highlight test mods/highlight --engine native
```

Actual output:

```
ok listed=0 picked=14 executed=14 passed=14 failed=0 skipped=0 refused=0
```

Covered: keyword/type/number/operator spans and exact offsets; all number forms and suffixes; escaped
strings and character literals; strings spanning rows; line comments hiding quotes/keywords; nested
multiline block comments and state on every row; block markers inside strings; viewport rebasing,
reuse, clamping and clearing; incremental edit reuse with exact `lexed()` counts for same-row edits,
opening/closing block comments and edits inside multiline strings; inserting/deleting newlines;
whole-line replacement ending in a newline; cross-row edits, boundary edits, CRLF, end/zero inserts,
reversed and out-of-range ranges; and empty-text edits. Every incremental test also compares the
result against a fresh `Highlight.new` for rows, row spans, states and full-run equality, and checks
`Highlight` is `std.Storable`.

## Known gaps

- The keyword/type tables are a curated Blood set; contextual declaration names (function names,
  parameters) are intentionally plain rather than separately typed, and future Blood keywords need
  adding to `is_keyword`/`is_type_word`.
- Raw/backtick strings, byte-string prefixes and Unicode identifiers are not special-cased; non-ASCII
  bytes outside strings/comments are skipped as plain text.
- Initial `Highlight.new` lexes the entire document once (not lazily per viewport). Incremental
  `replace` is row-local until state reconverges, but still shifts the `Vec` of rows after an edit,
  which is linear in row count, not in file bytes.
- `text(h)` copies the text; the app normally passes its own owned string to `new` and keeps the
  authoritative buffer outside, so the text is stored twice while highlighting is enabled.
- No semantic highlight (locals vs properties, unused/deprecated, bracket matching) and no theme
  colors here; the app maps `Tone` to its palette.
