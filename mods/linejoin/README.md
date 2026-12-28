# aorta.linejoin

Join lines and split at selections for Aorta. Pure Blood text logic: each command returns the
whole next text, the mapped selections and the exact undo ranges; it never touches files, UI,
clocks or processes. The package depends only on `aorta` core (`LineIndex` and `newline_at`)
and has no capabilities.

All offsets are UTF-8 byte offsets. Input selections may be reversed or out of range; endpoints
are clamped to the text and snapped left to extended grapheme cluster boundaries (so a combining
sequence, emoji, lone CR or CRLF pair is never split). One output selection is returned per input
selection, in the same order, so the primary selection stays last.

## What works

- **Commands**: `Command.JoinLines` and `Command.SplitAtSelections`. `commands()` lists both in
  palette order; `Command.title`, `Command.id` and `Command.name` give `"Join Lines"` /
  `"editor.action.joinLines"` / `"join_lines"` and `"Split at Selections"` /
  `"linejoin.splitAtSelections"` / `"split_at_selections"`. `Command.from_command` accepts
  those ids, names and titles. `run(text, selections, command)` dispatches to `join_lines` and
  `split_at_selections`.
- **Join lines** (`join_lines`, `run(..., .JoinLines)`):
  - Rows come from `aorta.LineIndex`: LF, CRLF and lone CR each end a row, and a trailing
    terminator leaves a final empty row.
  - A caret or a selection on one row joins that row with the next row. A selection spanning
    several rows joins every row from its first through its last (including a row whose start
    is the selection end). A caret on the last row, or any selection already on the last row,
    is a no-op.
  - Joining follows Code OSS Join Lines: following rows lose their leading spaces and tabs and
    join with one space; a blank row adds nothing; an empty joined prefix adds nothing before
    the first word; trailing whitespace (including tabs, vertical tab, form feed, NBSP, BOM and
    the common Unicode space bytes Code OSS strips) collapses to one space before the next word.
  - **Line endings**: only the terminators between joined rows are removed. The terminator
    after the last joined row and every byte outside the join are copied exactly, so LF, CRLF,
    lone CR, mixed endings and a missing final newline are preserved. Joining the content row
    with the empty row after a final terminator removes that final break, matching Code OSS;
    a selection ending before the final break keeps it.
  - Caret mapping: a joined caret lands at the seam before the appended word (before the
    inserted space; after any collapsed trailing whitespace). A single-row selection keeps its
    offsets in the joined text. A multi-row selection keeps its first endpoint and ends at the
    same place inside the last selected row, preserving direction.
  - Several selections: disjoint joins become separate changes in document order; joining
    requests whose byte ranges overlap are merged into one join so no row is joined twice and
    no undo ranges overlap. Adjacent row joins stay separate changes and keep the terminator
    between them. Each original selection is mapped through the merged result.
- **Split at selections** (`split_at_selections`, `run(..., .SplitAtSelections)`):
  - An empty caret inserts one line ending at the caret. A non-empty selection is the cut
    delimiter: its bytes are replaced by one line ending (`"a,b,c"` with both commas selected
    becomes `"a\nb\nc"`). Every input selection collapses to just after its inserted break, so
    each result selection is empty.
  - **Line endings**: each inserted break is `aorta.newline_at(text, start)`: the line's own
    ending (`\r\n`, `\r` or `\n`), or the previous ending for an unterminated last line, or
    `\n` when the text has no ending. Mixed endings therefore stay mixed and no existing bytes
    are rewritten. Selecting bytes that already equal the break is a no-op (no change recorded).
  - Several selections are sorted and merged like multi-cursor edits: overlapping selections
    and duplicate or contained empty carets edit once as their union; a caret touching a
    non-empty selection joins that selection; adjacent non-empty selections stay separate and
    produce two consecutive breaks. An empty selection list is a no-op.
- **Undo ranges** (`Outcome.changes`): `Change { at, removed, inserted }` is the exact splice in
  original-text coordinates: replace `text[at..at + removed.len)` with `inserted`. Changes are
  sorted by `at`, never overlap (separate split runs / adjacent joins may touch), never include
  no-op splices, and replaying them right-to-left reproduces `Outcome.text` exactly. They map
  one-to-one to a `Change { at, removed, inserted }` splice inside one app undo group. `changed`
  is true exactly when `changes` is non-empty; a no-op returns a copy of the input text, the
  (snapped) selections and no changes.
- **State**: `Command`, `Selection`, `Change` and `Outcome` contain only numbers, booleans,
  owned `str` and `Vec` of those, so all satisfy `std.Storable`, can live inside the `S` type of
  `ui.app.Runner.next`, and are covered by a compile-time check in the tests. The module is
  stateless between calls; nothing linear exists, so nothing must live outside `S`.

## Test command and output

From `Aorta`:

```
tools\hb.ps1 -Lane linejoin check mods/linejoin
ok: check

tools\hb.ps1 -Lane linejoin test mods/linejoin --engine native
ok listed=0 picked=24 executed=24 passed=24 failed=0 skipped=0 refused=0
```

Tests cover: command names/ids/titles and dispatch; `std.Storable` types and outcome round trip;
caret joins and seam placement; indentation, blank lines, trailing whitespace including NBSP and
BOM; single-row, multi-row, reversed and column-one selections; LF, CRLF, lone CR, mixed endings,
trailing terminators and missing final newlines; last-row and empty-text no-ops; several disjoint
and adjacent selections; overlapping merges (including transitively overlapping requests) with
all selections mapped; duplicate carets and
contained selections; insertion at carets and text boundaries; non-empty delimiter replacement;
large multi-line joins with mixed endings and many disjoint join/split selections; native perf
budgets for a 1 MiB join and many-caret split;
overlapping, duplicate, contained, touching and adjacent split selections; UTF-8, CRLF snapping
and out-of-range clamping; selecting an existing ending as a no-op; and replaying every change
list right-to-left against the original text.

## Known gaps

- No UI, palette registration, keybinding or `app/` wiring is included; see the calls below.
  Nothing outside `mods/linejoin` was changed.
- Split only inserts line endings at selection positions. It does not trim surrounding spaces,
  re-indent the new line, or remove a space that a previous join inserted; it has no bracket or
  language-aware splitting and no option to keep the selected delimiter text.
- Join uses ASCII space and tab for leading indentation and the fixed Code OSS trailing
  whitespace set above; other Unicode spaces are treated as content. It does not consult
  language comments or strings, so joining inside a block comment adds the same space it would
  in code.
- `Outcome.text` is rebuilt as one owned string per call and `Change.removed` duplicates the
  removed slices; there is no streaming or rope path for very large buffers.
- Selections are not stored across undo by this module; after undo the app should restore or
  clamp its own selection as usual. No persistence, merge or cross-buffer operation exists.

## API

```blood
namespace aorta.linejoin

@derive(Copy, Eq, Show) pub enum Command { JoinLines, SplitAtSelections }
@derive(Copy, Eq, Show) pub struct Selection { pub anchor: u64, pub caret: u64 }
@derive(Eq, Show) pub struct Change { pub at: u64, pub removed: str, pub inserted: str }
@derive(Eq) pub struct Outcome {
    pub text: str
    pub changed: bool
    pub selections: Vec<Selection>
    pub changes: Vec<Change>
}

pub fn Selection.new(anchor: u64, caret: u64) -> Selection
pub fn Selection.lo(s: Selection) -> u64
pub fn Selection.hi(s: Selection) -> u64
pub fn Selection.is_empty(s: Selection) -> bool
pub fn Selection.collapsed(at: u64) -> Selection
pub fn Change.end(c: Change) -> u64

pub fn commands() -> [Command; 2]
pub fn Command.title(c: Command) -> str
pub fn Command.id(c: Command) -> str
pub fn Command.name(c: Command) -> str
pub fn Command.from_command(name: str) -> Option<Command>

pub fn run(text: str, selections: Vec<Selection>, command: Command) -> Outcome
pub fn join_lines(text: str, selections: Vec<Selection>) -> Outcome
pub fn split_at_selections(text: str, selections: Vec<Selection>) -> Outcome
```

### Calls the app makes

- **Startup**: none. The module allocates nothing until a command runs.
- **Each frame**: none. There is no view, timer, poll or background work to drive.
- **On input** (a palette command or keybinding for Join Lines / Split at Selections): take the
  active buffer's text and its selections as `Vec<Selection>` (one entry per caret/selection,
  primary last; `Selection { anchor, caret }` matches the buffer's byte-offset fields). Then:

  ```blood
  let o = aorta.linejoin.join_lines(text, selections)
  // or:
  let o = aorta.linejoin.split_at_selections(text, selections)
  // or dispatch from a palette id/name/title:
  let cmd = aorta.linejoin.Command.from_command(command_name)
  // with .Some(c): let o = aorta.linejoin.run(text, selections, c)

  if o.changed {
      // Apply as one whole-text replacement (o.text) via become_text so it is one undo step, or
      // apply o.changes one by one right-to-left inside one app undo group. The ranges use
      // original-text coordinates, so the last change (largest `at`) is applied first; recording
      // right-to-left (descending `at`) keeps every `at` valid against the text at the moment
      // that splice is applied. Then assign o.selections (same order as the input selections) to
      // the buffer's cursors and recompute each goal column from its caret.
  }
  ```

  Do not apply any change when `o.changed` is false.
  `o.changes` is the undo-range plan only: it is not applied to the buffer by this module.
  Ascending forward application would shift later original offsets and is not valid.
- **On exit**: none. Nothing is linear and no handle, view, closure or process exists to close.

### Wiring changes needed outside this folder (not made here)

- Add `Dep { name: "aorta.linejoin" }` to `app/package.blood` (the package has no deps or
  caps of its own). `workspace.blood` already includes `mods/*`.
- Register the two commands (`Command.title` / `Command.id`) in the palette/keybinding layer and
  call `join_lines` or `split_at_selections` from the active buffer, then apply `Outcome.text`,
  record `Outcome.changes` as one grouped undo step, and install `Outcome.selections`.
