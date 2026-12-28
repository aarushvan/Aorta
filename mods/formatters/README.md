# aorta.formatters

Pure format-on-save and range-formatting orchestration for Aorta buffers: revision checks,
request deadlines, range validation, all-or-nothing edit checks, fallback saves and cursor
preservation. The package is state and text logic only; the app sends requests to its formatter,
applies returned edits and writes files. No files, processes, clocks, timers or handles are held.

## Files

- `package.blood` — package `aorta.formatters`, no capabilities (`caps: []`).
- `formatters.blood` — the public API and its native tests, namespace `aorta.formatters`.
- `format_actions.blood` — provider selection, on-type/paste and range orchestration.
- `external_formatters.blood` — clean-room catalog of common external formatters (`rustfmt`,
  `prettier`, `black`, `ruff`, `gofmt`) with language/extension lookup helpers.

## What works

- **Format on save** — `save(buffer, revision, formattable, now)` returns one of:
  - `.Save(Save { buffer, revision })`: write now without formatting (format-on-save is off or
    `formattable` is false; unknown buffers and stale revisions return `.Idle` instead).
  - `.Request { request, superseded }`: send a `.Save` request. `superseded` is the id of an
    older live request for the same buffer that the new one replaced.
  - `.Wait { request }`: an active request for the same revision already covers this save; the
    job is marked to save when it finishes.
  - `.Idle`: unknown buffer or a revision that is not current; nothing is requested or saved.
  Format-on-save starts off and is enabled with `configure`. `formattable` is supplied per save
  by the app (for example whether a formatter is available for the buffer's language).
- **No lost saves** — a save request always ends in a save while its buffer stays open:
  - `.Applied`: saving `formatted.new_revision` after applying the result.
  - `.Unchanged`: saving the same revision (no edits, or only no-op edits).
  - `.Stale` from a revision race (an edit arrived, or the reply revision disagrees): the old
    edits are never applied and the buffer's current revision is saved unformatted.
  - `.Refused` (malformed edits), `.Late` (reply at/after the deadline) and a `poll` expiry:
    the current unformatted revision is saved.
  A newer save or explicit format for the buffer supersedes the older request; the superseded
  reply matches no live job and cannot save or apply anything. Closing or reopening the buffer
  drops its jobs, and replies for them do nothing (never save).
- **Revision checks** — `open` and `edit` track the latest revision per buffer. `edit` ignores
  unknown buffers and revisions at or below the current one. `reply` accepts a result only when
  all of these hold: the request id is the active job for that buffer, the reply names the same
  buffer, `reply_revision` equals the job revision, and the buffer is still at that revision.
  `still_current(buffer, revision)` lets the app confirm immediately before writing.
- **Timeout** — each request gets `deadline = now_ms + timeout_ms` with saturating addition.
  A reply at `now_ms >= deadline` is late even if `poll` has not run. `poll(now_ms)` expires
  all due jobs in registration order and returns `TimedOut { request, save }` values; `save` is
  present for a waiting save so the app can write the current revision immediately. Deadlines
  and all other clock inputs are supplied by the app, so tests use a fake clock.
- **Document and range formatting** — `format_document` formats the whole buffer;
  `format_range(buffer, revision, lo, hi, now)` formats bytes `lo..hi`. Reversed bounds are
  normalised, an empty range returns `.Idle`, and either call works regardless of the
  format-on-save setting. Range replies are all-or-nothing: every effective edit must satisfy
  `lo >= range.lo` and `hi <= range.hi` (insertions on either boundary are allowed), otherwise
  the reply is refused with `.OutsideRange`. The requested range is clamped to the snapshot
  length when the reply is checked. A save already waiting for the buffer stays waiting across
  an explicit request and its supersessions.
- **Edit validation and application** — edits are UTF-8 byte `Edit { lo, hi, text }` values
  against the requested snapshot. Empty edits and replacements identical to the old slice are
  dropped first. Remaining edits are sorted by `(lo, hi, original order)`. Invalid bounds or
  split UTF-8 characters, overlapping edits, and edits outside a range refuse the whole reply
  (`OutOfBounds`, `SplitCharacter`, `Overlap`, `OutsideRange`) with nothing applied. Insertions
  at one point are allowed and keep their given order. Accepted edits are returned sorted, the
  new text is built in one pass, and the new revision is `request.revision + 1`.
- **Cursor preservation** — `reply` maps every `Cursor { anchor, caret }` (anchor and caret map
  independently, so selection direction is kept):
  - an endpoint before an edit keeps its offset; after an edit it shifts by the edit's delta;
  - a caret exactly at an insertion moves after the inserted text (several insertions at that
    point all end before it);
  - an endpoint at the start of a replacement stays before the replacement;
  - an endpoint strictly inside a replacement, including at its old end, moves to the end of
    the replacement.
  Input cursors are clamped to the text length and snapped left to a UTF-8 character boundary
  before mapping. Multiple cursors are supported as a list; they are not merged or reordered.
- **Determinism and stats** — no globals, no hidden clock, no I/O. `Stats` counts issued,
  applied, unchanged, refused, late, stale, timeout and superseded outcomes.

## State and `std.Storable`

`Formatters`, `Request`, `Save`, `Action`, `Cursor`, `Edit`, `Formatted`, `Reply`, `TimedOut` and
`Stats` contain only numbers, flags, enums, `Option`, `str` and owned `Vec`s — no `view`, slice,
closure, bare `fn`, handle, channel or process. `Formatters` holds one small record per open
buffer and at most one job per buffer. It fits inside the `S` type of `ui.app.Runner.next`
(`std.Storable`); the first test checks the bounds at compile time. Nothing needs to live outside
`S`: there are no linear values to release. The app's mapping from this package's request ids to
its formatter transport's tickets is plain `u64` data and can also live in `S`.

## API (`namespace aorta.formatters`)

Constants: `DEFAULT_TIMEOUT_MS = 2_000`.

Types:

- `@derive(Copy, Eq, Show) pub enum Kind { Save, Document, Range { lo: u64, hi: u64 } }`
- `@derive(Copy, Eq, Show) pub struct Request { pub id, pub buffer, pub revision: u64, pub kind: Kind, pub deadline: u64, pub save: bool }`
- `@derive(Copy, Eq, Show) pub struct Save { pub buffer: u64, pub revision: u64 }`
- `@derive(Eq) pub enum Action { Idle, Save(Save), Request { request: Request, superseded: Option<u64> }, Wait { request: Request } }`
- `@derive(Copy, Eq, Show) pub struct Cursor { pub anchor: u64, pub caret: u64 }`
- `@derive(Eq) pub struct Edit { pub lo: u64, pub hi: u64, pub text: str }`
- `@derive(Copy, Eq, Show) pub enum Refused { OutOfBounds, SplitCharacter, Overlap, OutsideRange }`
- `@derive(Eq) pub struct Formatted { pub request: Request, pub text: str, pub edits: Vec<Edit>, pub cursors: Vec<Cursor>, pub new_revision: u64 }`
- `@derive(Eq) pub enum Reply { Applied { formatted, save }, Unchanged { request, save }, Refused { request, why, save }, Late { request, save }, Stale { request: Option<Request>, save: Option<Save> } }`
- `@derive(Copy, Eq, Show) pub struct TimedOut { pub request: Request, pub save: Option<Save> }`
- `@derive(Copy, Eq, Show) pub struct Stats { pub issued, applied, unchanged, refused, late, stale, timeouts, superseded: u64 }`
- `pub struct Formatters` — private fields; create with `Formatters.new()`.

| Call | Returns | Meaning |
|---|---|---|
| `Formatters.new()` | `Formatters` | Empty state, format-on-save off, 2000 ms timeout, next request id 1. |
| `configure(mut s, format_on_save, timeout_ms)` | `()` | Set the setting and timeout for new requests; live jobs keep their deadline and waiting save. |
| `open(mut s, buffer, revision)` | `bool` | Register/replace an open buffer; drops its live jobs. |
| `edit(mut s, buffer, revision)` | `bool` | Advance a buffer's revision. False for unknown buffer or `revision <= current`. |
| `close(mut s, buffer)` | `bool` | Remove the buffer and drop its live jobs. |
| `revision(s, buffer)` | `Option<u64>` | Current registered revision. |
| `still_current(s, buffer, revision)` | `bool` | Whether `revision` is the current revision of an open buffer. |
| `pending(s, buffer)` | `Option<Request>` | The active job for the buffer. |
| `Formatters.pending_len()`, `.format_on_save()`, `.timeout_ms()`, `.stats()` | values | State queries. |
| `save(mut s, buffer, revision, formattable, now_ms)` | `Action` | Ask to save; see format-on-save rules above. |
| `format_document(mut s, buffer, revision, now_ms)` | `Action` | Explicit whole-document format; does not save by itself. |
| `format_range(mut s, buffer, revision, lo, hi, now_ms)` | `Action` | Explicit range format; does not save by itself. |
| `poll(mut s, now_ms)` | `Vec<TimedOut>` | Expire due jobs, in registration order. Call every frame. |
| `reply(mut s, buffer, request_id, reply_revision, text, cursors, edits, now_ms)` | `Reply` | Validate and accept/refuse a formatter reply. `text` is the current buffer text (the snapshot when accepted), `edits` use byte offsets into it. |
| `map_cursors(cursors, edits)` | `Vec<Cursor>` | Map cursors through already validated, sorted, non-overlapping edits (custom flows). |

`Reply` details:

- `.Applied { formatted, save }`: apply `formatted.edits` (or replace text with
  `formatted.text`) as one undo step, set cursors to `formatted.cursors`, and assign revision
  `formatted.new_revision`. If `save` is present, write `formatted.new_revision` after the apply.
- `.Unchanged { request, save }`: nothing to apply; `save` (if any) is the same revision.
- `.Refused { request, why, save }`: nothing applied; `save` (if any) is the current unformatted
  revision. `why` is suitable for a status message.
- `.Late { request, save }`: the deadline passed before `poll` saw it; nothing applied; `save`
  (if any) is the current unformatted revision.
- `.Stale { request, save }`: `request` is `.Some` only when a live job was dropped by a revision
  race on this buffer; `request` is `.None` for unknown/superseded/closed ids or a wrong buffer.
  `save` (if any) is the current unformatted revision and only appears for that revision race.

## Calls the app makes

Add `Dep { name: "aorta.formatters" }` to `app/package.blood` and keep the state in `S`:

```blood
formatting: aorta.formatters.Formatters = aorta.formatters.Formatters.new()
```

The app supplies `now_ms` from one monotonic millisecond clock on every call below.

### On settings change

```blood
aorta.formatters.configure(mut s.formatting, format_on_save, timeout_ms)
```

### On buffer open, edit and close

```blood
aorta.formatters.open(mut s.formatting, buffer.id, buffer.revision)

// After every accepted text edit (typing, paste, undo, redo, explicit edit):
let _ = aorta.formatters.edit(mut s.formatting, buffer.id, buffer.revision)

aorta.formatters.close(mut s.formatting, buffer.id)
```

### On save (Ctrl+S / Cmd+S / menu Save)

```blood
let action = aorta.formatters.save(mut s.formatting, b.id, b.revision, formatter_available(b), now_ms)
match action {
    .Idle => { /* stale save request: ignore; the buffer's current revision is unchanged */ }
    .Save(sv) => {
        if aorta.formatters.still_current(s.formatting, sv.buffer, sv.revision) {
            write_buffer(b, sv.revision)       // the app's existing save path; do not write a stale snapshot
        }
    }
    .Wait { request } => { /* a request already in flight will complete the save */ }
    .Request { request, superseded } => {
        if superseded is .Some(old_id) {
            if tickets.remove(old_id) is .Some(ticket) { formatter_cancel(ticket) }
        }
        // Send one transport request for `request.buffer` at `request.revision`:
        //   .Save | .Document -> whole-document format (tab size / spaces from settings)
        //   .Range { lo, hi } -> format only bytes lo..hi of that revision's snapshot
        let ticket = formatter_ask(request.kind, request.buffer, request.revision)
        tickets.insert(request.id, ticket)     // plain u64 -> u64 mapping, may live in S
    }
}
```

### Each frame, before or after input

```blood
for t in aorta.formatters.poll(mut s.formatting, now_ms) {
    if tickets.remove(t.request.id) is .Some(ticket) { formatter_cancel(ticket) }
    if t.save is .Some(sv) {
        if aorta.formatters.still_current(s.formatting, sv.buffer, sv.revision) {
            write_buffer(buffer_for(sv.buffer), sv.revision)   // unformatted fallback; save the current text
        } else {
            // Another edit landed after the timeout; ask to save the newer revision again.
        }
    }
}
```

### On a formatter reply

Match the transport ticket back to this package's request id (`request_id`) and call:

```blood
// `snap_text` is the buffer text for reply.rev. When the reply is accepted this is the current
// buffer text. Convert each provider edit to byte offsets against it:
let edits: Vec<aorta.formatters.Edit> = []
for e in reply_file.edits {
    let (lo, hi) = aorta.lsp.span_bytes(snap_text, e.span, reply_file.enc)
    edits.push(aorta.formatters.Edit { lo: lo, hi: hi, text: e.text })
}
// One Cursor per selection; anchor/caret are the app's byte offsets (primary cursor last is fine).
let cursors: Vec<aorta.formatters.Cursor> = current_cursors(b)

let r = aorta.formatters.reply(
    mut s.formatting, b.id, request_id, reply.rev, snap_text, cursors, edits, now_ms
)
match r {
    .Applied { formatted, save } => {
        apply_formatted_text_as_one_edit(b, formatted.text)   // bumps revision by exactly one
        set_buffer_cursors(b, formatted.cursors)              // primary / all views as the app supports
        let _ = aorta.formatters.edit(mut s.formatting, b.id, formatted.new_revision)
        if save is .Some(sv) {
            if aorta.formatters.still_current(s.formatting, sv.buffer, sv.revision) {
                write_buffer(b, sv.revision)                  // save the formatted text
            }
        }
    }
    .Unchanged { request, save } => {
        if save is .Some(sv) {
            if aorta.formatters.still_current(s.formatting, sv.buffer, sv.revision) {
                write_buffer(b, sv.revision)
            }
        }
    }
    .Refused { request, why, save } => {
        formatter_notice(why)                                 // optional status message
        if save is .Some(sv) { write_if_current(b, sv) }
    }
    .Late { request, save } => {
        if save is .Some(sv) { write_if_current(b, sv) }
    }
    .Stale { request, save } => {
        // `save` is present only for a revision race on this buffer and carries its current revision.
        if save is .Some(sv) { write_if_current(b, sv) }
    }
}
```

`write_if_current(b, sv)` checks `still_current(s.formatting, sv.buffer, sv.revision)` immediately
before writing; if it is false, do not write the old snapshot. Use the existing save code so an
edited buffer becomes clean only when that exact revision is written.

### On explicit Format Document / Format Selection

```blood
let action = aorta.formatters.format_document(mut s.formatting, b.id, b.revision, now_ms)
// or:
let action = aorta.formatters.format_range(mut s.formatting, b.id, b.revision, lo, hi, now_ms)
```

Handle `.Request` / `.Wait` / `.Idle` exactly as for save. A resulting `.Applied` usually has
`save: .None`; it applies text and cursors only. If a save was already waiting for the same
buffer, that save is preserved and reported in `save`.

### On exit

No call is required for this package. Cancel any transport tickets the app still has and drop
the `S` state; there is nothing linear to release and no timer or handle held here.

## Known gaps

- This package does not make formatter requests, spawn processes, read or write files, or draw
  UI. The app owns the transport, ticket mapping, trust/permission checks, provider selection,
  save writes and any error/notice display.
- `aorta.lsp` currently sends whole-document `textDocument/formatting` only; its `Ask` has no
  range-format request and it does not advertise `documentRangeFormattingProvider`. Range
  formatting here is therefore exercised with mock replies; wiring it to LSP needs a matching
  addition in `mods/lsp` (outside this lane) or another range-capable provider.
- One active request per buffer. Newer saves/formats supersede older ones and multiple buffers
  may be active at once; there is no global queue if the transport accepts only one request.
- A save waiting on formatting falls back to unformatted text on stale replies, refusal, late
  replies and timeout. It does not automatically re-request formatting for a revision typed
  during the request; the newest text is saved and the user can save or format again.
- No automatic retry after a timeout or refused reply. File write failures, external changes,
  atomic replaces, retries and dirty-state bookkeeping remain the app's save path.
- Range checks are strict byte bounds with no option to let a formatter expand to whole lines;
  pass the intended full-line byte range to `format_range` if that is desired. No range
  formatting on save.
- Cursor mapping is endpoint-based, not diff-based. A caret strictly inside replaced text moves
  to the replacement end; affinity variants (always-left/always-right) are not exposed. Cursors
  snap to UTF-8 character boundaries, not extended grapheme boundaries, and multiple cursors
  are neither merged nor sorted.
- Revision `u64.MAX` is treated as `TIME_MAX` for clock saturation but is not a valid base for
  an applied format, because the new revision is `request.revision + 1`; ordinary monotonic app
  revisions stay far below it.
- `format_on_save` is one global flag; per-language eligibility is the app's `formattable`
  argument. State is in memory only and lookup is linear over buffers and jobs.

## Tests

Run from `Aorta`:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\hb.ps1 -Lane formatters check mods/formatters
powershell -NoProfile -ExecutionPolicy Bypass -File tools\hb.ps1 -Lane formatters test mods/formatters --engine native
```

Real output:

```text
ok: check
query-v2 test scope=local
ok listed=0 picked=18 executed=18 passed=18 failed=0 skipped=0 refused=0
```

The 18 native mock tests cover: `std.Storable` bounds and defaults; format-on-save off, not
formattable, unknown and stale saves; enabling, request fields, repeated-save coalescing;
applied formatting with edits sorted, text rebuilt and cursors preserved in both directions;
unchanged replies completing a waiting save and no-op edits dropped before range checks; an edit
during formatting dropping the stale result and returning a current-revision fallback save; a
newer save superseding an older job and ignoring its late reply; wrong buffer versus unknown id
versus mismatched reply revision; `poll` expiring only due jobs at the exact deadline and
returning a current-revision save; late replies expiring without `poll`; saturating deadlines;
explicit document formatting with format-on-save off; reversed range bounds, boundary insertions
and outside-range refusal; malformed edits (bounds, backwards, split characters, overlap) refused
as a whole while same-point insertions apply; direct cursor mapping over insertions,
replacements, deletions and multiple edits; cursor clamping/snapping on UTF-8 text; close and
reopen dropping jobs without a late save; and a pending save surviving explicit document/range
supersession and a refusal fallback.
