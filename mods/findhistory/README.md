# `aorta.findhistory`

Most-recently-used history for the in-file Find/Replace bar, with per-query flags,
deduplication and draft restoration while browsing. Pure Blood state and functions; the module
does not match text, draw UI or touch files, processes or the clock.

## What works

- **Bounded MRU of queries.** `FindHistory` keeps at most `limit` `Entry` values (default
  `DEFAULT_LIMIT = 50`). Each `Entry` stores `term`, `replace` and the three find flags
  `Flags { match_case, word, regex }` that were active when the query was used. Recalling an
  entry restores the term, replacement and all flags together.
- **Ordering.** `entries` is always stored oldest..newest: `all()` returns copies oldest first,
  `recent()` returns copies most recent first (MRU order), and `latest()` returns the most recent
  entry. `prev` (Up) starts at the most recent entry.
- **Empty terms.** An entry with an empty term is never stored: `push` / `record` return `false`
  and leave the history and browsing state untouched. Whitespace is a valid term. An empty
  `replace` is stored and restored normally.
- **Per-query flags in identity.** Query identity is `(term, flags)` (see `same_query`), compared
  exactly: term case matters, and each of `match_case`, `word`, `regex` distinguishes queries.
  The same term with different flags gets its own row; all eight flag combinations are distinct.
  `contains`, `find` and `remove` use the same identity.
- **Deduplication.** Recording an existing `(term, flags)` removes its old row and appends the
  new one at the newest end (without evicting another entry), replacing its `replace` text with
  the new value. The replacement text is payload, not part of the key. Pushing the newest entry
  again updates it in place. At capacity, a new query evicts the oldest row.
- **Zero limit.** A history created with `limit == 0` stores nothing (`push` / `record` return
  `false`), and loading with `from_lines(text, 0)` is empty.
- **Up/Down browsing with draft restoration.** `prev(current)` on a non-empty history saves the
  whole `current` entry (term, replacement and flags) as the draft and returns the most recent
  entry. Further `prev` calls move older, ignoring `current`, and clamp at the oldest entry with
  no wrapping. `next()` moves newer; at the newest entry it returns the saved draft as
  `.Some(draft)` (even when the draft is the default empty entry), ends browsing and clears the
  draft. While not browsing `next()` returns `.None`.
- **Cancel / reset.** `cancel_browse()` ends browsing and returns `.Some(draft)` (for Escape);
  when not browsing it returns `.None` and changes nothing. `reset_browse()` ends browsing
  without restoring, for when the user edits a field while a history entry is shown, so the next
  Up saves the edited text as a fresh draft.
- **Browsing resets.** `push`, `record`, a successful `remove` and `clear` end browsing and clear
  the draft. A `remove` that finds nothing leaves the history and any active browse untouched.
- **Lookup and copies.** `all`, `recent`, `latest`, `find`, `prev`, `next`, `cancel_browse` and
  `saved_draft` return independent copies; editing a returned value never changes stored state.
- **Persistence text.** `to_lines` serializes entries oldest..newest, one escaped line each
  (`v1<TAB><3 flag bits><TAB><term><TAB><replace><LF>`), escaping `\`, LF, CR and TAB in the term
  and replacement, so Unicode, multiline queries and tabs round-trip byte-for-byte.
  `from_lines(text, limit)` restores entries, accepts LF and CRLF and an optional final newline,
  skips blank and malformed lines, deduplicates repeated `(term, flags)` lines (later line wins),
  keeps the newest `limit` entries, and returns a non-browsing history with no draft.

## State and `std.Storable`

`FindHistory`, `Entry` and `Flags` contain only owned `str`, `u64`, `bool`, `Option` and `Vec`
data. They satisfy `std.Storable` (checked in the first test), so a `FindHistory` can live
directly inside the `S` type of `ui.app.Runner.next` / `ui.app.run`. There are no linear
handles, views, closures, tasks or files, so nothing needs to live outside `S` and there is
nothing to close, release or join on exit.

## Calls the app makes

### Startup / opening a profile

```blood
// Empty history with the default 50 entries:
let find_hist = aorta.findhistory.FindHistory.new(aorta.findhistory.DEFAULT_LIMIT)

// Or load text saved by a previous session:
let find_hist = aorta.findhistory.FindHistory.from_lines(saved_text, aorta.findhistory.DEFAULT_LIMIT)
```

Keep `find_hist` in `S`. The module does no file I/O; the app chooses where `saved_text` lives.

### On input: opening the Find/Replace bar

Build the current bar state as an `Entry` (the selected text, if any, can seed `term`):

```blood
let current = aorta.findhistory.Entry { term: s.query, replace: s.swap, flags: s.find_flags }
```

Where `s.find_flags` is a `aorta.findhistory.Flags` the app keeps and edits with its toggle
buttons.

### On input: Up / Down recalls older / newer queries

```blood
// Up (older). current is the entry the fields hold right now.
let current = aorta.findhistory.Entry { term: s.query, replace: s.swap, flags: s.find_flags }
match s.find_hist.prev(current) {
    .Some(e) => {
        s.query = e.term
        s.swap = e.replace
        s.find_flags = e.flags
        // re-run the search with the recalled term and flags
    }
    .None => { /* history empty: leave the fields alone */ }
}

// Down (newer). Past the newest entry this returns the saved draft.
match s.find_hist.next() {
    .Some(e) => {
        s.query = e.term
        s.swap = e.replace
        s.find_flags = e.flags
    }
    .None => { /* not browsing: leave the fields alone */ }
}
```

While the user edits the term, replacement or a flag toggle during browsing, call
`s.find_hist.reset_browse()` so the edited entry becomes the next draft instead of continuing the
old browse. `s.find_hist.is_browsing()`, `s.find_hist.position()` and `s.find_hist.saved_draft()`
are available if the view wants to show browsing state.

### On input: Escape / Cancel while browsing

```blood
if s.find_hist.cancel_browse() is .Some(e) {
    s.query = e.term
    s.swap = e.replace
    s.find_flags = e.flags
}
```

If `cancel_browse()` returns `.None` the bar was not browsing; close it without touching the
fields.

### On input: committing a search or replacement

When the user runs a search, Replace, Replace All or presses Enter to accept the current fields:

```blood
let _ = s.find_hist.record(s.query, s.swap, s.find_flags)
// or, when an Entry is already built:
let _ = s.find_hist.push(entry)
```

`record` / `push` ignore an empty term, move an existing `(term, flags)` query to the newest
position with the new replacement text, evict the oldest entry beyond the limit, and end any
browsing in progress. The app decides whether Replace-only commits should be recorded; recording
the active find/replace pair on Enter or Replace is the expected use.

### Optional history management

```blood
let _ = s.find_hist.remove(term, flags)   // true when that (term, flags) query was stored
s.find_hist.clear()                       // forget all entries, keep the limit
```

### Each frame

No call is mandatory. There is no cursor to advance, timer to poll or handle to check; browsing
state changes only through `prev`, `next`, `cancel_browse`, `reset_browse`, `push`, `record`,
`remove` and `clear`. Total work per call is bounded by the number of stored entries (at most
`limit`, default 50).

### On exit

Nothing to close or release. Optionally persist the history for the next session:

```blood
let text = s.find_hist.to_lines()   // app writes text where it keeps profile state
```

and load it with `FindHistory.from_lines(text, limit)` at startup. If the app does not persist
it, no exit call is needed.

## API summary (namespace `aorta.findhistory`)

Types:

- `Flags { match_case: bool = false, word: bool = false, regex: bool = false }` (`Copy, Eq, Show`).
- `Entry { term: str = "", replace: str = "", flags: Flags = Flags {} }` (`Eq, Show`).
- `FindHistory` - private `Vec<Entry>`, limit, cursor and draft; create with `FindHistory.new`.

Functions:

| Call | Returns | Meaning |
|---|---|---|
| `same_query(a, b)` | `bool` | Equal term and flags; replacement ignored. |
| `FindHistory.new(limit)` | `FindHistory` | Empty history keeping at most `limit` entries. |
| `FindHistory.capacity(h)` | `u64` | Configured limit. |
| `FindHistory.len(h)` | `u64` | Number of stored entries. |
| `FindHistory.is_empty(h)` | `bool` | No stored entries. |
| `FindHistory.all(h)` | `Vec<Entry>` | Copies oldest..newest. |
| `FindHistory.recent(h)` | `Vec<Entry>` | Copies most recent first. |
| `FindHistory.latest(h)` | `Option<Entry>` | Most recent entry copy. |
| `FindHistory.find(h, term, flags)` | `Option<Entry>` | Stored entry for `(term, flags)` with latest replacement. |
| `FindHistory.contains(h, term, flags)` | `bool` | Whether `(term, flags)` is stored. |
| `FindHistory.push(mut h, entry)` | `bool` | Record an entry (dedup, evict, reset browsing); false if empty term or zero limit. |
| `FindHistory.record(mut h, term, replace, flags)` | `bool` | `Entry`-building form of `push`. |
| `FindHistory.prev(mut h, current)` | `Option<Entry>` | Up: start browsing saving `current` as draft, or step older; clamps at oldest. |
| `FindHistory.next(mut h)` | `Option<Entry>` | Down: step newer, or restore draft and end browsing past the newest. |
| `FindHistory.cancel_browse(mut h)` | `Option<Entry>` | End browsing and return `.Some(draft)`, or `.None` when not browsing. |
| `FindHistory.reset_browse(mut h)` | `()` | End browsing without restoring; keeps current fields as the next starting point. |
| `FindHistory.is_browsing(h)` | `bool` | Whether a history entry is being browsed. |
| `FindHistory.position(h)` | `Option<u64>` | Oldest..newest index shown while browsing. |
| `FindHistory.saved_draft(h)` | `Option<Entry>` | Draft copy while browsing, else `.None`. |
| `FindHistory.remove(mut h, term, flags)` | `bool` | Remove matching query; resets browsing only when removed. |
| `FindHistory.clear(mut h)` | `()` | Remove all entries and end browsing; keeps limit. |
| `FindHistory.to_lines(h)` | `str` | Persist entries oldest..newest as escaped lines. |
| `FindHistory.from_lines(text, limit)` | `FindHistory` | Load escaped lines, dedup and keep newest `limit`. |

## Known gaps

- No UI, keybinding handler, matching engine, regex validation or timer is included; the app
  draws the Find/Replace bar, owns the term/replace/flags fields and runs the search after a
  recall.
- One list holds both find and replace together; there are no separate term-only or
  replacement-only histories. Recalling a query always offers its stored replacement.
- Identity includes the flags but not the replacement: two searches of the same `(term, flags)`
  with different replacement texts share one row and the newest replacement wins.
- No timestamps, usage counts, pinned entries, prefix suggestions or search within history.
  Ordering is recency only.
- Persistence is a plain text format returned by `to_lines`; the module never reads or writes
  files, so saving/loading and corruption policy are the app's responsibility. Malformed lines
  are simply skipped.
- `DEFAULT_LIMIT` is 50; the app may pass any limit to `new` / `from_lines`, but there is no
  setter to change the limit of an existing history.

## Tests

Run from `Aorta`:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\hb.ps1 -Lane findhistory check mods/findhistory
powershell -NoProfile -ExecutionPolicy Bypass -File tools\hb.ps1 -Lane findhistory test mods/findhistory --engine native
```

Real output of these runs:

```text
ok: check
ok listed=0 picked=18 executed=18 passed=18 failed=0 skipped=0 refused=0
```

Coverage: `std.Storable` for all public types and defaults; empty-state operations; push/record
ordering, whitespace terms, empty replacements and ignored empty terms; dedup by `(term, flags)`
with replacement update and per-variant independence; all eight flag combinations distinct and
`same_query` truth table; limit eviction, limit 1 and limit 0, and default-limit overflow;
Up/Down browsing with clamping, ignored current input during browsing, full draft restoration
(including empty/default and flags-only drafts), cancel, reset and fresh drafts; push and remove
resetting browsing while absent removal preserves it; clear; returned-copy independence; exact
`to_lines` escaping and round trips with tabs, LF/CRLF, backslashes, Unicode and every flag
combination; `from_lines` CRLF/missing-final-newline handling, malformed/blank line skipping,
verbatim unknown escapes, duplicate collapse and limit truncation; and an integrated
browse/recall/record/reload/evict sequence.
