# aorta.todos

TODO/FIXME/HACK/BUG/NOTE/XXX comment index for Blood source text: scan one file's `//` and `///`
comments, store findings for many files, filter by tag or text, navigate with wrap-around from
either the active selection or a caret position, and turn findings into polished panel view
models (semantic pills, file-group headers and truncated preview rows). Pure owned logic and
state; no files, tasks, drawing or UI handles are touched.

## What works

- **Literal-aware scanning (`scan(file, text)`, `scan_text(text)`)** — returns one `Todo` for the
  first `TODO`, `FIXME`, `HACK`, `BUG`, `NOTE` or `XXX` in each comment. A tag must be exact
  uppercase ASCII on a word boundary: `TODO: x`, `(TODO) x`, `FIXME! x`, `TODO-fix` match;
  `todo`, `TODOs`, `myTODO`, `TODO_ITEM` and `FIXME2` do not. The message is the text after the tag with blanks,
  one optional `:` and directly attached closing punctuation (`)`, `]`, `}`, `!`, `-`, `,`,
  `.`, `;`, `?`) removed and trailing blanks trimmed. Later tags in the same comment stay in the
  message and are not separate entries.
- **Strings never produce entries.** The scanner skips ordinary `"..."` strings with escapes and
  continued lines, block `"""..."""` strings (closer at the first non-blank position of a later
  line), raw strings `r"..."`, `r#"..."#`, `r##"..."##` and longer, byte strings `b"..."`, C
  strings `c"..."`, character literals `'x'`, `'\''`, `'"'`, and `${...}` interpolation holes
  including nested strings, characters, raw strings and braces inside them. A `//` or tag inside
  any of those is invisible to the index. `$$` is a literal dollar, so a `{` right after it
  (`"$${...`) does not open a hole.
- **Positions** — `line` is zero-based; `col` is the zero-based **byte** column of the tag start,
  `comment_col` the byte column of the first `/`, and `end_col` the exclusive byte end of the
  comment text before its line break. LF, CRLF and lone CR line endings and a last line without a
  newline are handled; UTF-8 bytes count one column per byte.
- **Index (`Index`)** — files are kept in the order they first received a non-empty scan; entries
  within a file stay in source order. `set_file` scans and replaces one file, preserving its
  group position, omitting files whose new scan is empty, and assigning fresh ids from 1. Other
  files and the active id are untouched; replacing the active file makes that id stale.
  `remove_file`, `clear`, `files`, `file_len`, `for_file`, `all`, `len`, `is_empty` are provided.
- **Filters (`Filter`)** — `todo` and `fixme` toggles plus a case-insensitive query. The query is
  split on spaces; every non-empty term must occur in the tag label (`TODO`/`FIXME`), file path or
  message. `filtered`, `count`, `counts`, `current` all apply the filter.
- **Navigation** — `next` / `prev` step from the active entry and wrap; with no active entry, or
  a hidden/stale one, they start at the first/last filtered entry. `next_from` / `prev_from` jump
  from a caret position `(file, line, col)` in navigation order (file group order, then line and
  column), wrap, and update the active entry. `next_from` chooses the first entry **strictly
  after** the position, so a caret on a tag's `col` skips that tag; `prev_from` is strictly
  before. Unknown files behave like before-all / after-all. Empty filter results clear the
  active id and return `.None`. `focus`, `blur` and `active` support panel clicks.
- **Panel view models (`todos_ui`)** — six distinct semantic `TagPill` styles with text + ARIA
  labels for TODO/FIXME/HACK/BUG/NOTE/XXX, `FileGroup` headers with right-aligned count pills
  and per-tag totals, and `PreviewRow` single-line previews that normalize whitespace and
  truncate on UTF-8 character boundaries with an ellipsis.
- **`std.Storable`** — `Index`, `Todo`, `Filter`, `Counts` and `Tag` are plain owned values (no
  handles, views, closures or linear resources), so they work inside the `S` type of
  `ui.app.Runner.next`; a test checks the bound at compile time.

## State and `std.Storable`

Keep `todos: aorta.todos.Index` and the current `filter: aorta.todos.Filter` (including its
query text) inside `S`. **Nothing has to live outside `S`.** The `Vec<Todo>` values returned by
`filtered`/`all`/`for_file` are snapshots for the frame that draws them; do not store them in `S`
if you want to avoid per-frame allocation. Scanning is not incremental: `set_file` scans the whole
file text the app passes, so call it when a file is opened, saved or changes revision.

## API (`namespace aorta.todos`)

### Types

- `@derive(Copy, Eq, Show) pub enum Tag { Todo, Fixme, Hack, Bug, Note, Xxx }`;
  `Tag.label(tag) -> str` gives the uppercase label and `Tag.all()` lists all six in display order.
- `@derive(Eq) pub struct Todo { id = 0, file = "", tag = .Todo, line = 0, col = 0,
  comment_col = 0, end_col = 0, message = "" }` — `id` is 0 from `scan` and assigned by `Index`.
- `pub struct Filter { todo = true, fixme = true, query = "", hack = true, bug = true, note = true, xxx = true }`; `Filter.all()`,
  `Filter.only(tag)`, `Filter.enable(tag)`, `Filter.disable(tag)`, `Filter.tag_on(tag)`.
- `@derive(Copy, Eq) pub struct Counts { todo, fixme, hack, bug, note, xxx, total: u64 }`.
- `pub struct Index` — flat owned table; create with `Index.new()`.

### Pure scanning

| Call | Returns | Meaning |
|---|---|---|
| `scan(file, text)` | `Vec<Todo>` | Findings in `text`, `file` set, ids 0, in source order. |
| `scan_text(text)` | `Vec<Todo>` | Same with an empty file name. |

### Index calls

| Call | Returns | Meaning |
|---|---|---|
| `Index.new()` | `Index` | Empty index. |
| `idx.set_file(file, text)` | `u64` | Scan and replace one file; returns its new entry count. |
| `idx.remove_file(file)` | `bool` | Remove one file and its group; true if it was indexed. |
| `idx.clear()` | `()` | Remove all files, entries, active id; id counter restarts at 1. |
| `idx.len()` / `idx.is_empty()` | `u64` / `bool` | Total entries before filtering. |
| `idx.files()` | `Vec<str>` | Indexed files in group order. |
| `idx.file_len(file)` | `u64` | Entries of one file before filtering. |
| `idx.all()` / `idx.for_file(file)` | `Vec<Todo>` | All entries / one file's entries. |
| `idx.filtered(f)` | `Vec<Todo>` | Entries passing `f` in navigation order. |
| `idx.count(f)` / `idx.counts(f)` | `u64` / `Counts` | Filtered total / per-tag totals. |
| `idx.active()` | `Option<u64>` | Active id, possibly stale or hidden. |
| `idx.current(f)` | `Option<Todo>` | Active entry if stored and passing `f`. |
| `idx.focus(id)` | `bool` | Make a stored id active; false when unknown. |
| `idx.blur()` | `()` | Clear the active id. |
| `idx.next(f)` / `idx.prev(f)` | `Option<Todo>` | Step from active with wrap and select the result. |
| `idx.next_from(f, file, line, col)` | `Option<Todo>` | Select first passing entry after `(file, line, col)`, wrapping. |
| `idx.prev_from(f, file, line, col)` | `Option<Todo>` | Select last passing entry before `(file, line, col)`, wrapping. |

### Panel view models (`todos_ui.blood`)

| Call | Returns | Meaning |
|---|---|---|
| `tag_pills(counts, filter, dark)` | `Vec<TagPill>` | Six semantic pills with count, enabled state, text, colors and aria label. |
| `tag_pill(tag, count, enabled, dark)` | `TagPill` | One pill; `tag_pill_style(tag, dark)` exposes palette, label and meaning. |
| `file_header(file, root, count)` | `FileHeader` | File name, muted directory, count pill caption and aria label. |
| `grouped_rows(idx, filter, root, dark, max_chars)` | `Vec<FileGroup>` | Filtered file groups in navigation order with count pills, per-tag totals and preview rows. |
| `preview_row(todo, max_chars, dark)` | `PreviewRow` | Compact row with tag style, sanitized message, truncated preview, 1-based location and aria label. |
| `normalize_message(text)` / `preview_message(text, max_chars)` | `str` / `Preview` | Single-line whitespace cleanup and UTF-8-safe ellipsis truncation. |
| `path_basename`, `path_dirname`, `relative_path`, `char_count`, `char_prefix` | helpers | Separator-tolerant paths and Unicode scalar boundaries. |

## App integration

Startup (once):

```blood
let todos = aorta.todos.Index.new()
let todos_filter = aorta.todos.Filter.all()
```

Put both in `S`; nothing is allocated or polled by the module on its own.

**When a file is opened, changes revision, or is saved** (on the UI thread, with the text the
buffer already owns):

```blood
let n = s.todos.set_file(buffer.path, buffer.text)
// n is the new entry count for this file; refresh a panel if it is visible.
```

**When a file closes:** `let _ = s.todos.remove_file(closed_path)`.
**When the workspace closes / on exit:** optionally `s.todos.clear()`; there are no handles,
tasks or files to close.

**On input** (for example F8 / Shift+F8 or a panel button):

```blood
let f = s.todos_filter
// Active-selection navigation (cycles through the filtered list):
if s.todos.next(f) is .Some(t) {
    // Open/focus t.file and move the caret to t.line, t.col.
}
if s.todos.prev(f) is .Some(t) { /* same */ }

// Caret-relative navigation (ignores which entry was active before, then makes it active):
if s.todos.next_from(f, active_path, caret_line, caret_col) is .Some(t) {
    // Move the caret to t.line / t.col (byte column of the tag).
}
if s.todos.prev_from(f, active_path, caret_line, caret_col) is .Some(t) { /* same */ }
```

**Each frame** (panel drawing): no call is required. Use:

```blood
let rows = s.todos.filtered(s.todos_filter)   // Vec<Todo> for this frame
let c = s.todos.counts(s.todos_filter)       // c.todo, c.fixme, c.total
let cur = s.todos.current(s.todos_filter)    // highlight active row, if any
for t in rows {
    // Draw t.message, t.file, t.line + 1, Tag.label(t.tag); a row click calls
    // s.todos.focus(t.id) and jumps to t.line / t.col.
}
```

Filter widgets edit `s.todos_filter` directly (`query`, or `s.todos_filter = s.todos_filter.disable(.Fixme)`).
`idx.filtered` returns owned clones, so keep the returned `Vec` only for the drawing frame.

## Test command and output

From `Aorta`:

```
tools\hb.ps1 -Lane todos check mods/todos
ok: check

tools\hb.ps1 -Lane todos test mods/todos --engine native
ok listed=0 picked=23 executed=23 passed=23 failed=0 skipped=0 refused=0
```

The 23 native tests cover the `std.Storable` bounds and empty index, exact scan positions and
messages, uppercase/word-boundary tag rules, ordinary/escaped/continued/block/raw/byte/C strings
and interpolation holes (including `$$` literal-dollar escapes), CRLF/lone-CR/EOF handling and
UTF-8 byte columns, non-comments and
`/* */` being ignored, per-file replacement and id/group order, filter toggles and multi-term
queries, active wrap-around and stale/hidden recovery, caret-relative jumps across files, and
updates/removals keeping jumps valid; the seven panel tests add distinct semantic pill palettes
and ARIA labels for all six tags, path/header count pills, filtered file grouping, whitespace and
UTF-8 preview truncation, preview-row styling and layout metrics. No files are read or written and
no temporary directories are needed.

## Known gaps

- Blood has only `//` and `///` comments; `/* ... */` is not a Blood comment and is deliberately
  not indexed. TODO/FIXME inside such text is ignored.
- Only exact uppercase `TODO`, `FIXME`, `HACK`, `BUG`, `NOTE` and `XXX` are tags. Custom tags,
  case-insensitive matching and priority ordering are not supported.
- One entry per comment: only the first tag in a comment is indexed, and multi-line comment text
  is not joined.
- The scanner accepts the common Blood literal forms but is a lightweight lexer, not the
  compiler: malformed/unterminated literals may hide the rest of the file, and exotic tagged
  block-string prefixes (for example `r#b"""..."""`) are not specially recognized.
- `set_file` rescans the whole file; there is no incremental edit remapping inside a file.
- Entries are not globally sorted by path: navigation follows file group order, then source
  order. There is no persistence, disk walking, background scan, UI drawing or keybinding here;
  the app supplies file text, calls `set_file`, and performs the caret move.
- `col` and `comment_col` are byte columns, matching Aorta's editor byte offsets, not Unicode
  scalar columns.
