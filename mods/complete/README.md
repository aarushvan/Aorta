# aorta.complete

Autocomplete without a language server: a buffer word/symbol index, snippets, ranked candidates,
an LSP item slot, commit results for the editor, and a caret-anchored popup view.

## What works

- **Buffer index**: `analyze(text)` scans a buffer once and records every non-keyword identifier
  with a declaration guess (`Function`, `Type`, `Constant`, `Variable`, `Local`), occurrence
  count, byte offset and line. Keywords are offered separately. Non-ASCII scalars count as
  identifier characters. All offsets are UTF-8 byte offsets.
- **Snippets**: `expand`, `expand_text` and `SnippetSession` in `snippets.blood` support `$1`,
  `${1}`, `${1:default}`, `${1|a,b|}`, `$0`, mirrors (including mirrors before the definition),
  escapes, nested placeholders and Unicode text. A session tracks stops and mirrors through
  edits and walks them with Tab / Shift+Tab.
- **Ranking and filtering**: `match_score` / `rank` prefer exact, then prefix, then substring,
  then subsequence matches (ASCII case-insensitive, original label kept). Scores add a small
  kind preference, occurrence frequency, caller/LSP `priority` and a length nudge, with
  deterministic tie-breaks by label, kind and insert text. `match_spans` returns byte spans for
  popup highlighting.
- **Candidates**: `Completion.refresh` merges LSP items, indexed buffer words, snippets and
  keywords, filters by the identifier prefix before the caret, deduplicates labels (LSP wins),
  ranks and caps at `max_items` (default 50). `on_type` opens only for a non-empty prefix;
  `trigger` (Ctrl+Space) allows an empty prefix. No matches closes the popup.
- **Accept / commit**: `accept` / `commit(index)` return a `Commit { start, end, text, snippet,
  expansion }`. Plain candidates insert their `insert` text; snippet candidates (and LSP items
  with `snippet: true`) are expanded with `expand`. `Commit.session(commit)` starts a
  `SnippetSession` at `commit.start`.
- **Popup**: `popup_view` draws at the caret (`Anchor`) in a non-modal overlay layer. It flips
  above near the bottom, clamps horizontally, caps at 8 visible rows and mounts only those rows.
  Keys: Up/Down, PageUp/PageDown, Enter or Tab to accept, Escape to close; clicks pick a row;
  wheel scrolls. The overlay uses `app/theme.blood` colors (default `Look`: panel `0x211A18`,
  edge `0x382C28`, select `0x5A2622`, text `0xE8DFD8`, muted `0xA89C95`, accent `0xD9584C`).

## State placement

Everything the module keeps is plain owned data (`str`, `Vec`, numbers, enums) and fits in the
`S` type of `ui.app.Runner.next` (`std.Storable`): a `Completion` (popup state, ranked items,
query, replace range, index, snippets, LSP slot) and a `SnippetSession` (active snippet stops).
There are no channels, processes, windows or linear handles to keep outside `S`.

## App calls

### Startup

- Add `Dep { name: "aorta.complete" }` (and `Dep { name: "aorta.app" }`/theme access stays in
  `app/`) to the app's dependencies; this module does not depend on `app`.
- Keep `mut comp: aorta.complete.Completion = aorta.complete.Completion.new()` in app state.
  `new()` installs `builtin_snippets()`; pass your own with `comp.set_snippets(move items)`.

### On document change / input

- After the buffer text changes and before refreshing: `comp.index_text(text)` (calls
  `analyze(text)`; O(text bytes), so refresh on the typing/debounce path, not every frame).
- On each typed character while completing (or after moving the caret):
  `comp.on_type(text, caret)`; closes automatically when the prefix is empty, the caret left
  the word, or nothing matches.
- Explicit completion (Ctrl+Space): `comp.trigger(text, caret)`.
- LSP responses: `comp.set_lsp(move items)`; clear with `comp.clear_lsp()`. Items stay in the
  slot and are re-ranked on every refresh.
- Popup messages: wrap `aorta.complete.Msg` in an app message, then in `on`:
  `if s.comp.apply(move m) is .Some(commit) { ... }`.
  On an accepted commit, replace document `[commit.start, commit.end)` with `commit.text`; if
  `commit.snippet`, start snippet mode with `aorta.complete.Commit.session(commit)` and select
  the returned session's `current()` span. For plain commits put the caret at `start + text.len()`.
  While a `SnippetSession` is open, route Tab / Shift+Tab to `session.next()` / `session.prev()`,
  report edits with `session.on_edit(at, removed, inserted)`, and select `session.current()`.
- If the editor receives a press while the popup is open, call `comp.close()` (the overlay does
  not block the editor; clicks outside reach it). `apply(.Close)` does the same from the popup.

### Each frame

- `aorta.complete.popup_view(mut v, s.comp, anchor, look, |move m| .Complete { m: move m })`
  last inside the stack that fills the window, after the editor (same placement as the palette
  view). `anchor` is the caret's view-space left/top and line height, computed by the app from
  buffer row/column, cell width and scroll offsets. `look` can be `aorta.complete.Look {}`
  (defaults match `app/theme.blood`) or fields copied from `c_raised()`, `c_edge()`,
  `c_select()`, `c_text()`, `c_muted()`, `c_accent()`.

### On exit

- Nothing to stop or close: `Completion` and `SnippetSession` own no processes, windows or
  handles. Simply drop them with app state.

## Public API (`namespace aorta.complete`)

- Snippets: `expand(snippet) -> Expansion`, `expand_text(snippet) -> str`,
  `expand_in_context(snippet, file, time, selected, indent) -> Expansion`, `SnippetSession`
  (`start`, `is_open`, `len`, `index`, `current`, `active_stop`, `next`, `prev`, `finish`,
  `on_edit`, `choose`, `replace_stop`, `sync_mirrors`, `prune_descendants`), `remap_span`.
- Index/candidates: `analyze(text) -> Index`, `keywords() -> Vec<str>`,
  `builtin_snippets() -> Vec<Snippet>`, `context(text, caret) -> Context`,
  `match_score(query, label) -> i64`, `match_spans(query, label) -> Vec<Span>`,
  `rank(query, items) -> Vec<Candidate>`.
- State: `Completion.new`, `index_text`, `set_snippets`, `set_scoped_snippets`, `set_language`,
  `set_placement`, `set_commit_policy`, `on_commit_char`, `set_lsp`, `clear_lsp`, `refresh`,
  `trigger`, `on_type`, `close`, `is_open`, `len`, `select`, `move_by`, `page`, `wheel`,
  `accept`, `commit`, `apply`; `Commit.session`.
- View: `place(anchor, count, view_w, view_h) -> Placement`, `visible_start`,
  `popup_view`, `row_id(parent, row)`, `docs_id(parent)`, `kind_glyph`, `kind_color`,
  `clean_spans`, `detail_room`, `row_columns`, `active_row_bg`, `hover_row_bg`, `place_docs`,
  `scrollbar_geom`, `wrap_docs`, `candidate_docs`, constants `POPUP_W`, `ROW_H`, `PAD_X`,
  `PAD_Y`, `MAX_ROWS`, `MARGIN`, `GAP`, `BADGE_W`, `BADGE_H`, `DOCS_W`, `DOCS_MIN_W`,
  `DOCS_PAD`, `DOCS_GAP`, `SCROLL_W`.
- Types: `Kind`, `SymbolKind`, `Word`, `Index`, `Snippet`, `LspItem`, `Candidate`, `Context`,
  `Anchor`, `Placement`, `Look`, `Commit`, `Msg`, `Completion`, `Span`, `TabStop`, `Expansion`,
  `RowColumns`, `DocsPanel`, `Scrollbar`.

## What changed

Parity pass wiring the existing helper files into the core expander and `Completion`:

- `expand` keeps a backslash before any character other than `$`, `}` or `\` literally
  (`\a`, `\,`, `\{`, Windows path separators); `\$`, `\}` and `\\` still collapse. `\,` in
  a plain placeholder default is therefore literal (`a\,b`), while choice escapes still
  decode `\,`, `\|`, `\\`, `\}`.
- `${0|a,b|}` and any choice containing an empty option (`${1||}`, `${1|a,,c|}`, `${1|,b|}`,
  `${1|a,|}`, `${1|`) are rejected as snippet syntax and kept as literal text (no tab stop,
  and following `$n` stops still parse). `parse_choice_list` still preserves empty options
  for callers that want them.
- `expand` only appends an implicit `$0` when the snippet has no `$0` stop, including a
  braced `${0}` (regression tests added; explicit `$0` is never duplicated).
- `SnippetSession.replace_stop` and `SnippetSession.sync_mirrors` propagate a stop's text to
  its definition and every mirror through `apply_mirror_sync`, updating the session's stops;
  `sync_mirrors` returns `.None` when nothing needs rewriting. `SnippetSession.prune_descendants`
  drops nested stops inside the active placeholder through `prune_descendants_on_replace`.
- `expand_in_context(snippet, file, time, selected, indent)` substitutes
  `$TM_SELECTED_TEXT`, file variables and time variables before `expand`; selection text is
  escaped so it is inserted literally and never parsed as snippet syntax.
- `Completion`: `set_scoped_snippets` + `set_language` filter and merge `ScopedSnippet`
  entries for the current language (scoped wins over globals and over same-prefix plain
  snippets); `set_placement(SnippetPlacement)` orders or drops snippet candidates (`Inline`
  keeps the original ranking by default); LSP items carry `commit_chars` into candidates and
  `set_commit_policy` + `on_commit_char(ch)` accept on item or policy commit characters.

## Test command and output

```
Aorta\tools\hb.ps1 -Lane complete-parity -Mods complete check mods/complete
ok: check

Aorta\tools\hb.ps1 -Lane complete-parity -Mods complete test mods\complete --engine native
ok listed=0 picked=154 executed=154 passed=154 failed=0 skipped=0 refused=0
```

`complete.blood` tests ranking, matching, indexing, Unicode context, commit/LSP paths, placement
and scrolling; `snippets.blood` tests expansion (including Unicode, mirrors before definitions,
escapes and malformed input) and sessions; `popup_tests.blood` drives the popup through a real
headless `ui.Scene` (visible rows, caret placement, flipping, keys, clicks, outside clicks).

## Known gaps

- The index is word/declaration based, not a parser: it does not resolve scopes, types, members
  after `.` or call signatures. `Completion` only completes the identifier prefix before the
  caret.
- ASCII case-insensitive matching; non-ASCII letters match literally.
- The LSP slot is data only (`LspItem`); this module does not speak LSP. A transport in
  `mods/lsp` must convert its completion items and push them with `set_lsp`.
- Candidate rows draw semantic kind badges/colors ([[kind_glyph]], [[kind_color]]), crisp
  highlight pills from [[clean_spans]], right-aligned muted detail text, deprecated
  strikethrough styling, a bounded scrollbar ([[scrollbar_geom]]) and an anchored docs popover
  ([[place_docs]], [[wrap_docs]], [[docs_id]]) when the selected candidate carries `doc`.
- `analyze` walks the whole buffer on each call; very large buffers may want a debounce or a
  future incremental index (not implemented here).
- `expand` still accepts an unclosed `${1:default` (strips the prefix) and an unclosed
  `${1|only` (keeps the option) as before; `expand_escaped_strict` keeps them literal for
  code that wants full Code OSS fallback.
- `expand_in_context` does not apply `adjust_leading_whitespace` to the final text because
  that changes byte lengths; indentation stays a plain-text post-pass when no live stops are
  needed (multiline `$TM_SELECTED_TEXT` is re-indented through `resolve_selected_text_var`).
- `SnippetSession.sync_mirrors` is opt-in: after typing inside a mirrored stop the app calls
  `session.sync_mirrors(document_text)` and stores the returned text when it is `.Some`.
