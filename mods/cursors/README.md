# aorta.cursors

Multiple selections and multi-cursor editing as plain Blood values. All offsets are UTF-8 byte offsets into the document text; selection edges and carets are snapped to extended grapheme cluster boundaries, so edits never split a combining sequence, emoji or CRLF pair.

## State

- `Cursors` owns a `Vec<Cursor>`; the last cursor is primary. `Cursor` is `Copy` and holds `anchor`, `caret` and `goal`.
- `goal` is the remembered screen column (tabs are four columns, wide and combining clusters use their display width). It is kept when vertical movement clamps on a short row.
- The state is only `Vec`, `u64` and `bool`, with no linear handles, so it can live directly inside the `S` type of `ui.app.Runner.next` (`std.Storable`). Nothing must live outside it.
- `EditResult { text, cursors }` is the whole new document text plus the collapsed cursors. Commit `text` as one undoable splice/whole-text change and assign `cursors` to the view.

## Calls the app makes

On open:
- `aorta.cursors.cursors_new(text, anchor, caret) -> Cursors` — one cursor, offsets clamped and snapped.
- `aorta.cursors.cursors_add(text, state, anchor, caret) -> Cursors` — add a click/shift-click cursor; overlaps are allowed until read or edited.

On input (Ctrl+D, Ctrl+Shift+L, multi-cursor editing):
- `cursors_select_next(text, state) -> Cursors` — Ctrl+D. An empty primary caret first selects the word under it (or just before it). A non-empty selection adds the next non-overlapping literal, case-sensitive occurrence after the primary end, wrapping at the document end and skipping already covered spans. No candidate returns an unchanged copy.
- `cursors_select_all(text, state) -> Cursors` — Ctrl+Shift+L. Selects every non-overlapping occurrence of the primary selection, or of the word under an empty caret, in document order with the last occurrence primary.
- `cursors_add_above(text, state) -> Cursors` / `cursors_add_below(text, state) -> Cursors` — Ctrl+Alt+Up / Ctrl+Alt+Down. Adds one cursor on the adjacent row for every existing cursor at its remembered column, skipping duplicate empty seats; the original primary stays primary.
- `cursors_move_vertical(text, state, rows, up, extend) -> Cursors` — moves every cursor `rows` rows up or down with its remembered screen column kept sticky across short, tabbed and wide-cluster rows. `extend` keeps each anchor; otherwise a selection collapses to its caret before moving. Up on the first row clamps to offset 0 and clears the goal on a repeated Up at the very start.
- `cursors_insert(text, state, typed) -> EditResult` — typing or paste; replaces every selected range with `typed` and collapses each cursor after the insertion.
- `cursors_backspace(text, state) -> EditResult` — removes each selection, or the grapheme cluster before each empty caret.
- `cursors_delete(text, state) -> EditResult` — removes each selection, or the grapheme cluster after each empty caret.
- `cursors_primary_only(text, state) -> Cursors` — Escape; keeps only the primary cursor.
- `cursors_spans(text, state) -> Vec<FindMatch>` — the sorted, merged half-open byte ranges to draw and edit. Overlapping selections and duplicate or contained empty carets join into one span; adjacent non-empty selections remain separate.

Each frame (drawing):
- `aorta.cursors.cursors_spans(text, state)` returns the merged `aorta.FindMatch { start, end }` ranges to paint; empty ranges are carets.
- `aorta.cursors.cursors_len(state)`, `state.get(i) -> Option<Cursor>`, `state.all() -> Vec<Cursor>` and `state.primary() -> Cursor` give every cursor (primary last); `Cursor.lo(c)`, `Cursor.hi(c)` and `Cursor.is_empty(c)` normalise direction.
- `state.primary()` gives the caret used to scroll the view into sight; `Cursor.goal` is already the screen column.

On exit:
- No cleanup call and no process or OS resource is held. Drop the view state with the document.

## Behaviour notes

- Overlapping selections edit as their union once. For example selections `[0,5)`, `[3,8)` and caret `4` replace `[0,8)` with one insertion rather than duplicating shared bytes.
- Offsets past the end clamp to the text length; offsets inside a grapheme snap left to the cluster start.
- `cursors_select_next` and `cursors_select_all` match literal bytes only; no case folding or regex. `select_all` is non-overlapping left to right, so `aa` in `aaaa` gives `[0,2)` and `[2,4)`.
- The primary cursor stays last through editing: after an edit, the collapsed cursor belonging to the old primary is rotated to the end.
- Latency: seating/adding a cursor walks only the touched row instead of building a `LineIndex` over the document; `cursors_select_next` and `cursors_select_all` avoid whole-document indexing; `cursors_select_all` and every multi-cursor edit compute goal columns for sorted targets in one forward pass; ASCII runs in column scans avoid per-grapheme calls; duplicate checks while adding cursors above/below use a sorted occupied-caret set. `cursors_spans` snapping has an ASCII fast path.

## Tests

Command run in `Aorta/`:

```
tools\hb.ps1 -Lane cursors test mods/cursors --engine native
```

The native lane was refused on this machine because the Clang/link toolchain is absent, so the suite was run on the VM engine:

```
powershell -NoProfile -ExecutionPolicy Bypass -File tools\hb.ps1 -Lane cursors test mods/cursors --engine vm
ok listed=0 picked=19 executed=19 passed=19 failed=0 skipped=0 refused=0
```

`tools\hb.ps1 -Lane cursors check mods/cursors` reports `ok: check`.

Covered: offset clamping and reversed selections; merging overlapping, duplicate, contained and adjacent spans; multi-selection insert/backspace/delete; overlapping union replacement; combining marks, emoji and CRLF deletion and snapping; Ctrl+D word selection, next occurrence, wrap, skipping and case sensitivity; select-all occurrences; adding cursors above/below with clamped short rows, tabs, wide CJK clusters, combining marks, several cursors and no duplicates; sticky-column vertical movement across short and tabbed rows including extend and primary/order preservation; batch seating of 2000 same-line occurrences and CRLF/combining occurrences; 300-cursor add-below duplicate filtering; and a full add-above/insert/backspace/primary-only cycle.

## Known gaps

- No multi-cursor horizontal movement, word movement, line-end movement, clipboard merge or rectangular/column selection; callers move single cursors with the existing buffer commands, move all cursors vertically with `cursors_move_vertical`, or add seats with `cursors_add`.
- Each edit returns the whole next text; the module does not own history. The app should commit it as one undo step and undo back to the pre-edit cursor state itself.
- Ctrl+D on a bare caret selects the word only; it does not also select the next occurrence in the same press.
- `cursors_add_above`/`below` expand every cursor that has a row in that direction; cursors already on the edge row contribute nothing.
- Matching is literal and byte-exact, without Unicode normalisation (precomposed `é` and `e` + combining mark are different query bytes, though both are kept intact as graphemes).
