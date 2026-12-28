# aorta.termfind

Find-in-terminal for Aorta: literal search over a pane's scrollback and viewport, soft-wrapped
matches reported as one span per physical row, case toggle, and wrap-around next/previous
navigation that scrolls the pane and refreshes its published snapshot.

## What works

- **Search scope**: searches the active screen of a `ui.terminal.PaneState`. On the primary screen
  that is the scrollback plus viewport; on the alternate screen it is the alternate viewport (which
  has no scrollback). Switching screens and clearing scrollback are picked up by `Find.refresh`.
- **Wrapped lines**: soft-wrapped rows are one logical line. A query can cross a soft wrap; hard
  newlines stop it, so `"foobar"` does not match `foo\r\nbar`. A match that crosses a wrap reports
  its first row/column and last row/column, `is_wrapped()`, `row_count()`, one half-open
  `Span { row, start_col, end_col }` per touched row, and `span_on(cols, row)` for drawing.
  Wide characters use terminal display columns; non-ASCII matching is exact.
- **Case**: `open` and `set_query` default to case-insensitive matching; `toggle_case` switches to
  exact (case-sensitive) matching and back. Case-insensitive folding is ASCII (`A`-`Z`), the same
  folding `vt`'s search uses; other scalars compare exactly. The case preference is kept across
  `close` and `open`.
- **Navigation**: `open` selects the first match and reveals it. `next` and `prev` move with
  wrap-around and reveal the new active match. `set_query` and `toggle_case` keep the match nearest
  at or after the previously active match (wrapping to the first when none is later). A match
  already visible does not scroll; otherwise the viewport places the start or end of the match with
  one third of a viewport as context, keeping both end rows of a wrapped match visible when it
  fits. On the alternate screen reveal is a no-op.
- **Lazy refresh**: `refresh` re-runs the query only when the active screen's generation changed
  (new output, resize/reflow, clear scrollback, screen switch, or a viewport scroll made outside
  this model). It keeps the active match position stable and never moves the viewport.
- **Highlighting helpers**: `spans_on(cols, abs_row)` returns every match span on one absolute row
  in column order; `viewport_top(term)` and `visible_row(term, abs_row)` map absolute rows to
  viewport rows. `counter()` gives `"3/12"` or `"0/0"` and `case_tag()` gives `"[Aa]"` or `"[aa]"`.
- **Snapshot**: when `show_match` / `reveal` / navigation actually scrolls the pane, it sets
  `pane.snap_dirty` and calls `pane.flush_snapshot()`, so `pane.snap` shows the new viewport
  immediately. During a DEC 2026 synchronized-output hold the pane keeps `snap_dirty` set and its
  normal tick publishes the snapshot when the hold ends.

## State and lifetime

`Find` contains only `str`, numbers, booleans and `Vec<Match>`; it has no channels, windows, views
or OS handles and satisfies `std.Storable`, so it lives directly inside the app state `S` of
`ui.app.Runner.next`. `Match` and `Span` are also `std.Storable`. Nothing must live outside `S`.
One `Find` belongs to one terminal pane; keep one per tab beside the tab's pane.

## API

Types:

- `Span { row: u64, start_col: u64, end_col: u64 }` - half-open `[start_col, end_col)` on physical
  row `row`.
- `Match { start_row: u64, start_col: u64, end_row: u64, end_col: u64 }` - start inclusive; end is
  the exclusive position on the last touched row (`end_col` in `1..=cols`, `end_row >= start_row`).
  `Match.is_wrapped(m)`, `Match.row_count(m)`, `Match.span_on(m, cols, row) -> Option<Span>`,
  `Match.spans(m, cols) -> Vec<Span>`.
- `Find` - opaque state; create with `Find.new() -> Find`.

Queries and state:

- `Find.open(mut f, mut pane, query) -> ()` - open the bar with `query`, search from the first
  match, reveal it. Keeps the current case preference. Empty query opens with no matches.
- `Find.set_query(mut f, mut pane, query) -> ()` - replace the query (opens if closed), keep the
  nearest match at or after the old active match, reveal it.
- `Find.append(mut f, mut pane, text) -> ()` - append typed text to the query and search again.
- `Find.backspace(mut f, mut pane) -> ()` - drop the last extended grapheme cluster from the query
  and search again.
- `Find.toggle_case(mut f, mut pane) -> ()` - flip case sensitivity; when open, re-search, keep the
  nearest match at or after the old active match and reveal it. When closed, only flips the
  preference.
- `Find.next(mut f, mut pane) -> Option<Match>` / `Find.prev(mut f, mut pane) -> Option<Match>` -
  advance or rewind with wrap-around, reveal the new active match and return it; `.None` when
  closed or no matches.
- `Find.refresh(mut f, mut pane) -> bool` - re-search if the active screen changed; true when a
  rescan happened.
- `Find.reveal(mut f, mut pane) -> bool` - scroll to the active match; true when the viewport moved.
- `Find.close(mut f) -> ()` - hide the bar, clear the query, matches and active position; keeps the
  case preference.
- `show_match(mut pane, m) -> bool` - stateless scroll-to-match used when jumping to an explicit
  `Match` (for example from a click on a match list).

Read-only accessors:

- `Find.is_open(f) -> bool`, `Find.query(f) -> str`, `Find.case_sensitive(f) -> bool`
- `Find.match_count(f) -> u64`, `Find.current_index(f) -> Option<u64>` (zero-based),
  `Find.current(f) -> Option<Match>`, `Find.match_at(f, index) -> Option<Match>`
- `Find.counter(f) -> str`, `Find.case_tag(f) -> str`
- `Find.status_text(f) -> str` - VS Code 1.151.0 find-widget wording: `"No results"` for a
  non-empty query with no match, `"2 of 5"` (one-based active match) otherwise, `""` when empty.
- `Find.spans_on(f, cols, abs_row) -> Vec<Span>`
- `viewport_top(term) -> u64`, `visible_row(term, abs_row) -> Option<u64>`

## Integration calls

`Find` goes in `S`. Call these with the active tab's `pane` (`s.terms.tabs[at].pane`; it is a
`ui.terminal.PaneState`). None of these calls creates a process or touches the clipboard.

On open (a user command, menu item, or find shortcut):

```blood
// app's find bar becomes visible
s.find.open(mut pane, "")          // or the selected text, if the app has one
cmds.focus(find_query_id())        // the app's own text field
```

On input while the bar is open (or when the app's field changes):

- Text changed: `s.find.set_query(mut pane, text)`; or per keystroke `s.find.append(mut pane, text)`
  and `s.find.backspace(mut pane)`.
- Enter / F3 / down: `let m = s.find.next(mut pane)` (scrolls the pane; use `m` if desired).
- Shift+Enter / Shift+F3 / up: `let m = s.find.prev(mut pane)`.
- Case button or Alt+C: `s.find.toggle_case(mut pane)`.
- Escape / close: `s.find.close()`.

Each frame, before drawing the bar and terminal:

```blood
if s.find.refresh(mut pane) { r.invalidate_all() }   // or redraw the bar on true
```

(`refresh` does not scroll the pane. Navigation and reveal already mark the pane dirty through
`flush_snapshot`.)

Drawing the bar: `s.find.counter()` (e.g. `"3/12"`, `"0/0"`), `s.find.case_tag()` (`"[Aa]"` or
`"[aa]"`), `s.find.query()` for the field text, and `s.find.current()` / `current_index()` for
button state. Draw terminal highlights over each visible viewport row `r`:

```blood
let top = termfind.viewport_top(pane.term)
let cols = pane.term.cols()
for s in s.find.spans_on(cols, top + r) { /* paint display columns s.start_col..s.end_col on row r */ }
```

The active match is `s.find.current()`; compare its `start_row`/`start_col` with the span to paint
it differently. Convert columns to points with the pane's `metrics` (`pad_x + col * cell_w`,
`pad_y + row * cell_h`) and the terminal rect the app already tracks.

Interaction with `ui.terminal`'s own overlay: `Terms.input` currently turns the terminal-find
chord into `PaneInput.OpenFind`, which opens `Overlay.Find` inside `ui.terminal` and captures keys
there. termfind does not read or write `pane.overlay`. To let termfind own the find bar, route the
shortcut/command to the calls above before feeding that event to `Terms.input` (this is an
`app/` / `mods/term` change for the integrator; do not send `PaneInput.OpenFind` for that chord
while termfind is open).

On exit: nothing to close, join or release; `Find` is plain owned data and drops with `S`.

## Test command and output

Run from `Aorta/`:

```
tools\hb.ps1 -Lane termfind check mods/termfind
ok: check

tools\hb.ps1 -Lane termfind test mods/termfind --engine native
ok listed=0 picked=11 executed=11 passed=11 failed=0 skipped=0 refused=0
```

Covered: scrollback, viewport and wrapped matches with reveal margins and snapshot sync; soft-wrap
matches and spans on both rows, matches ending on the last column of a wrapped row, hard newlines
blocking matches; ASCII case-insensitive and exact toggling with position preservation; grapheme
backspace and incremental typing; wide CJK characters across a wrap; lazy refresh after new output
and resize reflow; scrollback across many pages; wrapped matches taller than the viewport and at
the viewport edge; alternate-screen isolation; per-row multi-match spans; and `std.Storable`
copying of `Find`, `Match` and `Span`.

## Addon options and app wiring

- `whole` and `pattern` enable whole-word (addon separator set) and regular-expression searches,
  compiled through `aorta.regexfind`. Regex, case, invalid patterns and empty matches are covered
  in `pattern.blood`; matches are capped at 1000 and the count shows `"1000+"` at the cap.
- `Find.incremental(pane, text)` runs a bottom-up incremental search for the find box: the active
  match starts at the last match, as xterm's search addon does when typing. `Find.next` moves to the
  following match and `Find.prev` to the previous one.
- `decorations` holds the row-level match spans, updated on every rescan and cleared on close, so
  the terminal renderer can paint non-active and active matches with the terminal theme colours.
- The app mounts the find box over the terminal (`app/terminal_find.blood`) with Ctrl+F, F3,
  Shift+F3, Enter (previous), Shift+Enter (next), Escape, and Alt+C / Alt+W / Alt+R. Search changes
  refresh on the app's 50 ms tick when terminal output advances the screen generation.

## Floating overlay polish

`overlay.blood` adds pure layout and colour tokens for the terminal find overlay without changing
existing APIs:

- `overlay_geometry(pane_w, count_text) -> OverlayGeometry` and `Find.overlay_geometry(f, pane_w)` -
  top-right floating bar (`OVERLAY_RIGHT = 18`, `OVERLAY_TOP = 4`), crisp 1 pt border, `BAR_RADIUS =
  6`, input/toggle/capsule positions, and responsive clamping. Narrow panes shrink the input first,
  then drop the count capsule, navigation buttons, and toggle pills, always staying inside the pane.
- `toggle_glyph(key)` - inline pill labels `Aa`, `ab`, `.*`.
- `capsule_width(text)` and `capsule_tone(panel, ink, error, nope)` plus `Find.capsule_tone(...)` -
  match-count capsule sizing and neutral/error tones; `Find.no_results()` reports the error state
  for a non-empty query with zero matches.

## Known gaps

- Case-insensitive matching folds ASCII `A`-`Z` only; non-ASCII scalars compare exactly. This
  matches `vt`'s search engine.
- Searching runs synchronously on the UI thread when the query or option changes and on refresh
  after a content change. A scan of a full scrollback is bounded by a 1000-match cap but is not
  incremental or background. While a shell is streaming output, calling `Find.refresh` every frame
  rescans every frame; the app calls it at most every ~50 ms to bound that cost.
- There is no query history, no scrollbar match markers, no match-text selection and no cross-tab
  search. Each `Find` serves one pane on the active screen.
- `refresh` rescans once after a viewport scroll not made by this model (for example a user wheel
  scroll), because scrolling advances the screen generation. It does not move the viewport.
- The active position is an absolute row; if output evicts old scrollback rows while the bar is
  open, `refresh` picks the nearest remaining match at or after that row rather than tracking row
  identity across eviction.
