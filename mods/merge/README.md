# `aorta.merge`

Interactive merge-conflict model for a buffer that contains Git conflict markers
(`<<<<<<<`, optional `|||||||`, `=======`, `>>>>>>>`). Pure Blood in `namespace aorta.merge`;
no UI, no IO, no processes. The package depends only on `aorta` for the disk-change decision in
`core/conflicts.blood`.

## What works

- **Parsing**: `parse(text)` reads two-way and diff3 blocks. Labels after the seven marker
  characters are kept (`current_label`, `base_label`, `incoming_label`), the three payloads are
  owned copies with their original line endings, and each conflict records its byte range
  (`start`/`end`) and one-based source line in the original text. Plain text with no markers is
  valid and yields a model with zero conflicts. Unresolved rendering is byte-for-byte the input.
- **Line endings**: lines end in LF, CRLF or lone CR. Markers may use any of them, payloads keep
  theirs, and resolving a conflict replaces only the marker block, so CRLF blocks stay CRLF and
  untouched LF/CR/mixed lines are not converted.
- **Malformed input**: any bad marker layout rejects the whole parse (`ok == false`,
  `problems` lists every fault, `merge` is empty). Faults: nested start, stray base/separator/end,
  missing separator before end, unclosed at EOF, duplicate base, base after separator, duplicate
  separator. Each `Problem` carries a one-based line and a `Fault.message()`.
- **Resolve**: `accept` / `accept_current` / `accept_incoming` / `accept_both` set a conflict's
  choice. `Both` writes current then incoming with nothing inserted between them. Resolving never
  changes bytes outside that conflict. `accept` on the same choice again is a no-op; changing an
  already resolved conflict is allowed and recorded.
- **Undo**: every acceptance or change pushes `{ id, previous }`; `undo` restores the previous
  choice, including back to unresolved with markers restored, and puts the cursor on that
  conflict. Undo is unlimited for the lifetime of the model.
- **Navigation**: `next` and `prev` select and return the next/previous unresolved conflict with
  wrap-around, skipping resolved ones. `next` returns `.None` and leaves the cursor alone when
  everything is resolved. `focus` moves the cursor to any valid id.
- **Disk guard**: `disk_action(dirty)` and `Merge.reload_decision(dirty)` call
  `aorta.conflict_decide(.Changed, dirty)` from `core/conflicts.blood`. A clean buffer gets
  `.Reload` (reads disk, no prompt); a dirty buffer gets `.Compare` (`keeps_buffer`, `needs_prompt`,
  no disk write). The package itself never reads or writes the file.

## State and lifetime

`Merge`, `Conflict`, `Choice`, `Fault`, `Problem`, `Rendered`, `Span` and `Parsed` contain only
`str`, `u64`, `bool`, `Option`, `Vec` and plain enums, so `Merge` (and the cursor, undo stack and
conflicts inside it) fits directly in the `S` type of `ui.app.Runner.next` (`std.Storable`).
There are no handles, tasks or linear values; nothing has to live outside `S` and nothing needs
closing on exit.

## API (exact calls)

Types:

- `Choice { Current, Incoming, Both }`
- `Fault { NestedStart, StrayBase, StraySeparator, StrayEnd, MissingSeparator, Unclosed, DuplicateBase, BaseAfterSeparator, DuplicateSeparator }`
- `Problem { line: u64, fault: Fault }`, `Fault.message(f) -> str`
- `Conflict { id, start, end, line, current, base: Option<str>, incoming, current_label, base_label, incoming_label, choice: Option<Choice> }`
- `Span { start, end }`, `Rendered { text: str, spans: Vec<Span> }`
- `Merge { cursor: Option<u64>, .. }` (source, conflicts and undo stack are private)
- `Parsed { ok: bool, merge: Merge, problems: Vec<Problem> }`

Functions:

- `parse(text: str) -> Parsed`
- `Merge.total(m) -> u64`, `Merge.resolved(m) -> u64`, `Merge.unresolved(m) -> u64`, `Merge.is_clean(m) -> bool`
- `Merge.can_undo(m) -> bool`, `Merge.undo_depth(m) -> u64`
- `Merge.conflict(m, id: u64) -> Option<Conflict>` (cloned record), `Merge.focused(m) -> Option<Conflict>`
- `Merge.render(m) -> Rendered`, `Merge.text(m) -> str`, `Merge.span(m, id: u64) -> Option<Span>`
- `Merge.accept(mut m, id: u64, choice: Choice) -> bool`
- `Merge.accept_current(mut m, id: u64) -> bool`
- `Merge.accept_incoming(mut m, id: u64) -> bool`
- `Merge.accept_both(mut m, id: u64) -> bool`
- `Merge.accept_focused(mut m, choice: Choice) -> bool`
- `Merge.undo(mut m) -> bool`
- `Merge.next(mut m) -> Option<u64>`, `Merge.prev(mut m) -> Option<u64>`
- `Merge.focus(mut m, id: u64) -> bool`
- `disk_action(dirty: bool) -> aorta.ConflictDecision`, `Merge.reload_decision(dirty: bool) -> aorta.ConflictDecision`

Mutating calls need `mut` at the call site, as shown above.

## Integration calls

The package has no frame loop. The app keeps one `Option<Merge>` (or an empty `Merge`) in `S`
and calls these at these moments:

- **Opening a conflicted file / after reloading it from disk** (user action):
  `let p = aorta.merge.parse(buffer_text)`.
  If `p.ok`, store `p.merge` in `S`; show the conflicts. If not, keep the buffer as it is and
  show each `prob.line` with `prob.fault.message()`; do not edit the text.
- **Each frame while the merge view is open**: draw from `Merge.total(m)`, `Merge.resolved(m)`,
  `Merge.unresolved(m)`, `Merge.focused(m)`, `Merge.conflict(m, id)`, and
  `Merge.render(m)` / `Merge.span(m, id)`. `m.cursor` is the selected conflict id; `spans[id]`
  gives the byte range in the rendered text to scroll to or highlight. No cached state is
  required between frames; `render` is deterministic from `Merge`.
- **Accept buttons / keys** (user input): `Merge.accept_current(mut m, id)` for "Accept current",
  `Merge.accept_incoming(mut m, id)` for "Accept incoming", `Merge.accept_both(mut m, id)` for
  "Accept both" (or `Merge.accept_focused(mut m, .Current | .Incoming | .Both)` when acting on the
  cursor). Each returns false only for an unknown id; ignore that or refresh the list.
  After an accept, replace the buffer text with `aorta.merge.Merge.text(m)` through the normal
  document edit path (so it is dirty and undoable) or refresh the merge preview; the package does
  not write the file.
- **Undo input**: `Merge.undo(mut m)`; if true, refresh text with `Merge.text(m)` and scroll to
  the restored conflict using `m.cursor` (an `Option<u64>`: on `.Some(id)` call
  `Merge.span(m, id)`) or `Merge.focused(m)`. The app's normal buffer undo is separate; use merge
  undo while the merge panel has focus, or push each accepted text as one document edit.
- **Next / previous conflict input**: `Merge.next(mut m)` / `Merge.prev(mut m)`; when the result
  is `.Some(id)`, scroll the editor to `Merge.span(m, id)` and use `Merge.conflict(m, id)` for
  the side contents and labels. At `.None`, show "No conflicts left".
- **Save** (user saves the resolved file): if `Merge.is_clean(m)` and the buffer text equals
  `Merge.text(m)`, write the buffer normally; otherwise warn that unresolved markers remain.
- **File changed on disk while the merge is open**: call `m.reload_decision(buffer_dirty)` (or
  `aorta.merge.disk_action(buffer_dirty)`). On `.Reload` (clean) re-read the file and re-`parse`
  it. On `.Compare` (dirty) keep the buffer and prompt; when the user chooses to take the disk
  version, replace/preserve the buffer through the existing conflict flow, never silently.
- **Exit / closing the merge view**: nothing to close or flush; drop the `Merge` in `S` (or keep
  it if the buffer stays open).

## Known gaps

- No three-way content merge or automatic resolution; the model resolves marker blocks that
  already exist in the text. The diff3 base section is parsed, exposed and kept for display, but
  `Choice` offers only current, incoming and both as requested (no "base" choice).
- No whole-file accept (all current / all incoming); call `accept_*` per conflict or add one in
  the app loop.
- A content line inside a conflict that begins with `<<<<<<<` or `>>>>>>>`, or equals `=======`,
  is treated as a marker (nested start, early end, or separator), the same limitation Git marker
  formats have; such text is reported as malformed rather than silently merged.
- Only the seven-character marker prefixes are recognised; marker lines with other lengths or
  leading whitespace are ordinary text.
- Undo history is not capped and lives in memory with the model; it is not persisted in `S`
  across app restarts.
- No word-level intra-line highlighting of the two sides; the app can use `Conflict.current`,
  `Conflict.incoming` and `Conflict.base` with its compare view for that.

## Tests

Run from `Aorta`:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\hb.ps1 -Lane merge test mods/merge --engine native
```

Real output of this run:

```text
ok listed=0 picked=8 executed=8 passed=8 failed=0 skipped=0 refused=0
```

`tools\hb.ps1 -Lane merge check mods/merge` prints `ok: check`.

Coverage: two-way and diff3 parsing, labels, byte spans, plain and empty text; accept
current/incoming/both, spans after resolution, invalid ids, focused accept; undo of changed and
re-resolved choices back to markers, duplicate accept no-op, empty undo; next/prev wrap-around
skipping resolved conflicts; empty sides and no final newline; CRLF markers and payloads, mixed
LF/CRLF preserved, lone CR, CRLF diff3; malformed layouts (unclosed, missing separator, stray
markers, nested start, duplicate base, base after separator, duplicate separator, malformed second
conflict rejects all, lookalike lines) with line numbers; and clean/dirty disk guard decisions
from `core/conflicts.blood`.
