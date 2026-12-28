# aorta.bookmarks

Per-document line bookmarks for Aorta: toggle at a caret position, query a line, list
bookmarks in order, jump to the next/previous bookmark with wrap-around, remap after line edits,
clamp after external changes, and clear one document or all. Pure state and functions; the app
draws gutter markers and moves the caret.

## What works

- **Toggle**: `toggle(b, doc, line, col)` adds a bookmark on `line` at caret column `col`, or
  removes the line's bookmark if it already has one (the new column is ignored on removal).
  Returns `true` when added. Bookmark identity is `(doc, line)`; `col` is only a caret hint.
- **Query**: `is_bookmarked`, `bookmark_at`, `list` (ascending by line), `doc_len`, `len`, `docs`
  (document ids with marks, ascending).
- **Order and independence**: bookmarks are always kept sorted by `(doc, line)`; documents are
  fully independent and a document with no marks leaves no entry behind.
- **Jumps with wrap-around**: `next(b, doc, from_line)` returns the first bookmark with
  `line > from_line`, wrapping to the first; `prev` returns the last with `line < from_line`,
  wrapping to the last. Empty document gives `.None`; one bookmark returns itself. A bookmark on
  the caret line is skipped by `next`/`prev`, so repeated jumps cycle through every bookmark.
- **Edits**: `remap(b, doc, Edit { first_line, removed, added })` after `removed` lines at
  `first_line` were replaced by `added` lines: bookmarks before `first_line` stay; bookmarks on a
  replaced line are dropped (invalidated) and counted in the return value; bookmarks at or after
  `first_line + removed` shift by `added - removed`. `insert_lines(at_line, count)` and
  `delete_lines(first_line, count)` are conveniences over `remap`.
- **Clamp / frame**: `clamp_lines(b, doc, line_count)` drops bookmarks at or past `line_count`
  (`0` clears the document); `frame` is the per-frame form. It catches reloads or edits the app
  did not describe with `remap`.
- **Clear**: `clear_doc` removes one document's bookmarks (returns whether any existed);
  `clear_all` removes everything.
- **Input hook**: `on_input(b, doc, key, caret_line, caret_col)` handles `.Toggle`, `.Next`,
  `.Prev`, `.Clear` and returns an `Outcome`.
- **Storable**: `Bookmarks` is one `Vec` of plain numeric records (doc, line, col). `Bookmark`,
  `Edit` and `Outcome` are `Copy` values. `Bookmarks` works inside the `S` type of
  `ui.app.Runner.next` (`std.Storable`); tests verify the bound at compile time. Nothing is
  linear and nothing needs to live outside `S` (no handles, views, closures, OS resources or
  files are held). All functions are deterministic; no files, network, clock or globals.

## Test command and output

```
Aorta\tools\hb.ps1 -Lane bookmarks test mods/bookmarks --engine native
ok listed=0 picked=14 executed=14 passed=14 failed=0 skipped=0 refused=0
```

`Aorta\tools\hb.ps1 -Lane bookmarks check mods/bookmarks` prints `ok: check`.

Tests cover: `std.Storable` bound; toggling on/off and column handling; document independence and
document ordering; sorted listing regardless of toggle order; next/prev including both
wrap-around directions, gaps, single bookmark and empty document; insert, delete, range replace
and no-op edits; clamp and empty documents; clear one/all; `on_input` for every key; `frame`; and
a toggle/edit/jump sequence.

## API (`namespace aorta.bookmarks`)

Types:

- `@derive(Copy, Eq) pub struct Bookmark { pub line: u64, pub col: u64 }`
- `pub struct Bookmarks` — flat table, ascending by document id then line; fields private.
  Create with `Bookmarks.new()`.
- `@derive(Copy, Eq) pub struct Edit { pub first_line: u64, pub removed: u64, pub added: u64 }`
- `@derive(Copy, Eq) pub enum Key { Toggle, Next, Prev, Clear }`
- `@derive(Copy, Eq) pub struct Outcome { pub handled: bool, pub changed: bool, pub target: Option<Bookmark> }`

| Call | Returns | Meaning |
|---|---|---|
| `Bookmarks.new()` | `Bookmarks` | Empty set. |
| `toggle(mut b, doc, line, col)` | `bool` | Add at `(line, col)` -> true; remove line's bookmark -> false. |
| `is_bookmarked(b, doc, line)` | `bool` | Whether the line is bookmarked. |
| `bookmark_at(b, doc, line)` | `Option<Bookmark>` | Bookmark on the line, if any. |
| `list(b, doc)` | `Vec<Bookmark>` | All bookmarks of `doc`, ascending by line. |
| `doc_len(b, doc)` | `u64` | Bookmarks in one document. |
| `len(b)` | `u64` | Bookmarks in all documents. |
| `docs(b)` | `Vec<u64>` | Document ids with at least one bookmark, ascending. |
| `next(b, doc, from_line)` | `Option<Bookmark>` | Next bookmark with wrap-around. |
| `prev(b, doc, from_line)` | `Option<Bookmark>` | Previous bookmark with wrap-around. |
| `remap(mut b, doc, e: Edit)` | `u64` | Apply a line edit; returns how many were dropped. |
| `insert_lines(mut b, doc, at_line, count)` | `u64` | `remap` for `count` lines inserted before `at_line`. |
| `delete_lines(mut b, doc, first_line, count)` | `u64` | `remap` for `count` lines deleted at `first_line`. |
| `clamp_lines(mut b, doc, line_count)` | `u64` | Drop bookmarks with `line >= line_count`; returns dropped count. |
| `clear_doc(mut b, doc)` | `bool` | Remove one document's bookmarks; true if any existed. |
| `clear_all(mut b)` | `()` | Remove every bookmark. |
| `frame(mut b, doc, line_count)` | `u64` | Per-frame clamp of `doc`; returns dropped count. |
| `on_input(mut b, doc, key, caret_line, caret_col)` | `Outcome` | Handle one bookmark key at the caret. |

## App integration calls

Put `bookmarks: aorta.bookmarks.Bookmarks` in the app's `S` (`std.Storable`), created once with
`Bookmarks.new()`. `doc` is any stable per-buffer number, for example `Buffer.id` or the buffer's
index; `line` and `col` are 0-based, matching `Buffer.row_of` and byte offsets. Nothing must live
outside `S`.

- **On input** (after mapping a key/chord, e.g. Ctrl+F2 toggle, F2 next, Shift+F2 prev):
  ```blood
  let out = aorta.bookmarks.on_input(mut s.bookmarks, doc_id, .Toggle, caret_row, caret_col)
  // out.handled: key was consumed. out.changed: redraw gutter marks.
  // For .Next/.Prev, if out.target is .Some(m), move the caret to row m.line (and column
  // m.col clamped to that row's length) and scroll it into view.
  ```
  Invalidate `s.bookmarks` whenever a document closes: `clear_doc(mut s.bookmarks, doc_id)`.
- **Each frame** (or after any change to a buffer's text):
  ```blood
  let dropped = aorta.bookmarks.frame(mut s.bookmarks, doc_id, buffer.rows())
  // dropped > 0 means some marks were removed; redraw gutter marks.
  ```
  After a text edit the app knows precisely, call `remap(mut s.bookmarks, doc_id, Edit {
  first_line, removed, added })` (or `insert_lines` / `delete_lines`) instead of relying on
  `frame`; `frame` with `buffer.rows()` remains a safe backstop.
- **Rendering**: for a visible row `row`, call
  `aorta.bookmarks.is_bookmarked(s.bookmarks, doc_id, row)` and draw the gutter marker. For a
  bookmark list panel, call `aorta.bookmarks.list(s.bookmarks, doc_id)`.
- **On exit**: nothing to release; `Bookmarks` is ordinary owned data. Optionally call
  `clear_all(mut s.bookmarks)`.

## Known gaps

- No persistence across restarts and no named/colored bookmark groups; bookmarks are numbered
  implicitly by line order (`list` order).
- Bookmarks are line-granular: only one per line, and the column is a hint (it is not remapped
  when text changes within a line and not clamped to line length).
- A bookmark on a line touched by a replace is dropped rather than clamped to the replacement;
  multi-line insertions at `first_line` are treated as inserted before the old line
  `first_line`, so a bookmark on that line shifts down.
- No UI view or keybinding is included and the module is not wired into `app/`; the app must add
  a key mapping, a gutter marker draw call and the three integration calls above. If a bookmark
  sidebar or marker view is wanted, it belongs in this module or `app/` and is not implemented
  here.
- `clamp_lines` needs the caller to pass the current line count; the module never reads buffer
  text itself.
