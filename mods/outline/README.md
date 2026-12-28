# aorta.outline

Hierarchical symbol outline for the open buffer: extracts a parent/child symbol tree from source
text, flattens it for a sidebar, filters it, and navigates between symbols with jump targets.
Pure logic and plain owned state; nothing here touches the network, files or a UI toolkit.

## What works

- **Extraction** (`extract(lang, text)`, `extract_path(path, text)`): returns an `Outline` whose
  `symbols` are in pre-order (every parent precedes its children) with 0-based `line`, byte `col`
  of the name, inclusive `end_line`, `end_col` (byte length of `end_line`), tree `depth`,
  `parent`, `kind` and the trimmed source line as `detail`. Empty, whitespace-only, unterminated
  strings/comments, stray braces and dangling declarations never trap; whatever can be recognized
  is returned.
- **Supported syntaxes**:
  - `.Brace` (Blood, Rust, JavaScript/TypeScript, Go, C/C++, Java, C#-style): keywords `fn`,
    `func`, `function`, `def`, `class`, `struct`, `enum`, `trait`, `interface`, `impl`, `type`,
    `namespace`, `mod`, `module`, `package`, `const`, `static`, `let`, `var`, `#define`.
    Handles `pub`/`pub(crate)`/`export`/`async`/`static`/`public`/... modifiers, functions inside
    `impl`/`class`/`struct`/`trait`/`interface` bodies reported as `.Method`, `impl Trait for Type`,
    arrow functions assigned with `const`/`let`/`var` and `=>`, Go receivers
    (`func (r *Repo) Close(...)`), Go `type Name struct|interface`, `type X = ...` as `.Type`,
    C/Java/C# lines of the form `type name(...) {`, JS/TS class methods written as
    `name(...) {` / `static name(...) {` (including `constructor`), braces on the next line,
    multi-line signatures with a `where` clause, one-line bodies, and `#define`. Comments (`//`,
    `/* */`), strings (`"..."`, `` `...` ``, `'...'`) and char literals (`'{'`) are blanked before
    brace counting and keyword matching, so braces in strings or comments do not count and Rust
    lifetimes (`'a`) are not mistaken for strings. Blood `namespace a.b` (no braces) scopes to the
    next namespace or end of file; C++ `namespace x` followed by `{` is brace-scoped.
  - `.Indent` (Python-like): `def`, `async def`, `class`, nested functions/methods from
    indentation, and module-level `ALL_CAPS = ...` / `ALL_CAPS: T = ...` as `.Constant`.
    Tabs count as 4 columns; comments, decorators, blank lines and lines inside triple-quoted
    string literals (`"""..."""` / `'''...'''`) do not close or extend a block and are not
    classified as symbols.
  - `.Markdown`: ATX headings `#`..`######` (space required after the hashes), nested by heading
    level, section `end_line` runs to the line before the next heading of the same or higher level;
    `#` lines inside ``` or ~~~ fenced code blocks and 4-space/tab indented code blocks are ignored.
  - `.Auto`: `detect(text)` picks `.Indent` when a `def ...:`/`class ...:` line appears in the
    first 80 lines, `.Markdown` when the first non-blank line starts with `# `, else `.Brace`.
    `lang_for_path(path)` maps `.md/.markdown/.mdx` to `.Markdown`, `.py/.pyw/.pyi` to `.Indent`,
    common brace-language extensions to `.Brace`, and anything else to `.Auto`.
- **Tree and flattening**: `children(o, parent)`, `has_children(o, i)`, `flatten(o, collapsed)`
  (pre-order `Row`s, descendants of collapsed indices omitted, unknown/duplicate indices ignored).
- **Filtering**: `find(o, query)` returns case-insensitive matching indices (trimmed; blank
  matches all) supporting exact, prefix, substring, and fuzzy subsequence matching, ordered exact,
  prefix, substring, then fuzzy (document order within each tier). `filter_rows(o, query,
  collapsed)` returns matches plus all their ancestors in tree order, expanded regardless of folds,
  with `Row.matched` true only on matching symbols and tree `depth` unchanged.
- **Navigation**: `next(o, line)` / `prev(o, line)` choose the first symbol after / last symbol
  before a document line, with wrap-around (`.None` only when empty). `enclosing(o, line)` returns
  the innermost symbol whose body covers a line. `jump_for(o, i)`, `jump_next(o, line)`,
  `jump_prev(o, line)` return `Jump { line, col, end_line, end_col }`.
- **Panel state and hooks** (`Panel`, `panel_*`): caches the outline, re-extracts only when the
  revision or language changes, keeps a selected symbol index, fold set, query text and scroll
  `top`; selection movement (`Up`/`Down`/`Home`/`End`), fold toggle, fold all/unfold all, filter
  query, next/previous from the caret line, jump, clearing the filter, and viewport scrolling that
  keeps the selection visible and clamps after rows shrink.
- **Storable**: `Panel`, `Outline`, `Symbol`, `Row`, `Jump`, `Kind`, `Lang`, `Act`, `Effect` are
  plain owned values and satisfy `std.Storable` (checked in tests), so `Panel` (and an `Outline`)
  can live in the `S` type of `ui.app.Runner.next`. Nothing in this module is linear; there are
  no channels, tasks, file handles or views to keep outside `S`.

## Test command and output

From `Aorta`:

```
tools\hb.ps1 -Lane outline check mods/outline
ok: check

tools\hb.ps1 -Lane outline test mods/outline --engine native
ok listed=0 picked=20 executed=20 passed=20 failed=0 skipped=0 refused=0
```

## Known gaps

- No sidebar view is included (the module is pure logic + state hooks); the app draws the panel
  from `panel_rows` and `act`/`Effect`.
- Go interface methods (`Area() float64` inside an interface), Java/C# fields, TypeScript class
  property arrows (`foo = () => {}`), and generic C#/Java methods (`T Get<T>()`) are not listed.
- `.Brace` parsing is line-oriented and heuristic: braces and keywords inside multi-line template
  strings are not tracked; a `{` inside a line that looks like a declaration is attributed to that
  declaration; the C/Java/C# rule can list a macro-like `TYPE name(...)` call without a return
  type context as a function and may miss declarations whose name is followed by generics or
  attributes on the same line. CRLF is handled by `std.text.lines`.
- `const X = {` object literals (JS/TS) are listed as constants with a one-line range; their
  braces still affect brace depth but not scope parents.
- `.Indent` relies on indentation only: continuation lines that dedent to column 0 inside an
  expression, or Python 2 `def` forms without parentheses, are not special-cased.
- `.Markdown` supports ATX headings only (no Setext underline headings, no HTML blocks); trailing
  closing hashes are kept as part of the name.
- `detect` is a small heuristic: a shell script starting with `# ` is detected as Markdown when
  `.Auto` is used; callers with a path should use `extract_path`/`lang_for_path`.
- No incremental reparse: a changed revision re-extracts the whole text (`panel_frame`).

## API

Everything is in `namespace aorta.outline` (package `aorta.outline`, files
`outline.blood`, `panel.blood`). Plain functions and structs, no effects or capabilities.

### Types

- `Lang { Auto, Brace, Indent, Markdown }`
- `Kind { Function, Method, Class, Struct, Enum, Trait, Interface, Impl, Namespace, Module, Variable, Constant, Type, Heading }`
- `Symbol { name, detail, kind, line, col, end_line, end_col, depth, parent: Option<u64> }`
- `Outline { pub symbols: Vec<Symbol> }`
- `Jump { line, col, end_line, end_col }`
- `Row { index, depth, kind, line, name, matched }`
- `Panel { outline, lang, rev, loaded, query, selected: Option<u64>, collapsed: Vec<u64>, top }`
- `Act { Next(line), Prev(line), Up, Down, Home, End, Toggle, FoldAll, UnfoldAll, Jump, Query(text), ClearQuery }`
- `Effect { handled, jump: Option<Jump>, changed }`

### Extraction and queries

- `extract(lang, text) -> Outline`
- `extract_path(path, text) -> Outline`
- `lang_for_path(path) -> Lang`, `detect(text) -> Lang`
- `Outline.new() -> Outline`, `Outline.len(o)`, `Outline.is_empty(o)`, `Outline.at(o, i) -> Option<Symbol>`
- `Outline.children(o, parent: Option<u64>) -> Vec<u64>`, `Outline.has_children(o, i) -> bool`
- `flatten(o, collapsed: Vec<u64>) -> Vec<Row>`
- `find(o, query) -> Vec<u64>`
- `filter_rows(o, query, collapsed: Vec<u64>) -> Vec<Row>`
- `next(o, line) -> Option<u64>`, `prev(o, line) -> Option<u64>`, `enclosing(o, line) -> Option<u64>`
- `jump_for(o, i) -> Option<Jump>`, `jump_next(o, line) -> Option<Jump>`, `jump_prev(o, line) -> Option<Jump>`
- `is_ancestor_of(o, idx, node) -> bool`, `kind_name(kind) -> str`

### Panel calls

Keep one `Panel` in the app's `S` (`std.Storable`); nothing linear is needed outside it.

- **On open / language or revision change** (optional, when you already know something changed):
  `panel_set(mut p, lang, rev, text)` re-extracts and selects the first visible row when nothing
  is selected.
- **Each frame**: `let rebuilt = panel_frame(mut p, lang, rev, text)` — pass the buffer's current
  revision counter and text; re-extracts only when `rev` or `lang` changed and returns whether it
  did. Then `let rows = panel_rows(p)` for drawing (`row.index`, `row.depth`, `row.kind`,
  `row.name`, `row.matched`), `panel_selected(p)` and `panel_jump(p)` for the highlighted symbol.
  After layout/scroll input call `panel_scroll(mut p, dy, visible_height)` (use `dy: 0` each frame
  to keep `top` clamped and the selection visible).
- **On input**: forward one `Act` and apply the result:
  - `panel_input(mut p, .Next(caret_line))` / `.Prev(caret_line)`: select and return the jump
    target of the next/previous symbol relative to the caret line (wrap-around; unfiltered,
    unfolded).
  - `.Up` / `.Down` / `.Home` / `.End`: move the selection through the visible rows.
  - `.Toggle`: fold/unfold the selected symbol's children.
  - `.FoldAll` / `.UnfoldAll`: fold every parent / unfold everything.
  - `.Query(text)` / `.ClearQuery`: set/clear the filter text (`Panel.query`), selecting the first
    row when possible.
  - `.Jump`: return `Effect.jump` for the selected symbol (or the first row); `effect.handled`
    tells whether the key was consumed, `effect.changed` whether the panel needs a redraw.
  On a non-`None` `effect.jump`, move the caret to `jump.line`/`jump.col`; `end_line`/`end_col`
  give the symbol's body range for selection or reveal.
- **On exit**: nothing to close or join; the `Panel` is plain data and is dropped with `S`.
