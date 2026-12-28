# aorta.paste

Clipboard paste normalization for Aorta: indentation matching, multi-selection line
distribution and line-ending preservation. Pure Blood over document text in
`mods/paste/paste.blood`; tests in `mods/paste/paste_tests.blood`. The package depends only on
`aorta` core (`Dep { name: "aorta" }` for `LineIndex` and `indent_unit`) and has no
capabilities: it never touches the clipboard, files, processes, UI or native handles.

All offsets are UTF-8 byte offsets. Selections are clamped to the document, snapped left to
extended grapheme cluster boundaries (so a paste never splits a combining sequence, emoji or
CRLF pair), sorted and merged before editing. `Range` fields are half-open `[start, end)`;
reversed inputs are accepted.

## What works

- **EOL preservation** (`detect_eol`, `eol_text`, `convert_eol`):
  - `detect_eol(text)` returns the first line ending in `text` (`.Lf`, `.CrLf`, `.Cr`), or
    `.None` when there is no line break.
  - `Config.eol` is `.Auto` (document's first ending, else LF), or `.Lf`, `.CrLf`, `.Cr` to
    force one. Every line break added from the clipboard uses that ending, including CRLF, LF,
    lone CR and mixed endings inside the clip. Existing document bytes are never rewritten, so
    mixed endings already in the file stay byte for byte.
  - `convert_eol(text, eol)` rewrites every clipboard CRLF/LF/CR as `eol` and preserves whether
    the text ended with a terminator. `eol_text(eol)` returns the bytes for one ending.
- **Indentation normalization** (`Config.normalize_indent = true`, the default):
  - A clipboard with no line break at all is inserted verbatim (leading and trailing whitespace
    untouched). This is also true for a single line with a trailing newline when there are
    several selections in `.Repeat` mode (see distribution).
  - A clipboard containing a line break is split into lines on CRLF/LF/CR. Its least-indented
    non-blank line sets the base; each non-blank pasted line loses that base, and its remaining
    relative indentation is measured in display columns (tabs advance to the next multiple of
    `tab_cols`, default 4) and rendered in the destination's style:
    - spaces destination: that many spaces;
    - tabs destination: whole tab stops become tabs, the remainder stays spaces.
  - Destination style comes from `Config.indent`: `.Auto` infers tabs vs spaces with
    `aorta.indent_unit(document)`, `.Spaces(n)` forces spaces, `.Tabs(n)` forces tabs with
    unit width `n` (0 is treated as 1).
  - The first pasted line goes in directly at the caret, so its relative depth is rendered but
    no target prefix is added: existing text before the caret (including indentation) stays.
    Every following non-blank line is prefixed with the destination line's leading whitespace
    plus its relative indentation. When the caret sits inside the destination line's leading
    whitespace, only the whitespace before the caret is copied; when it is after the line's
    text, the line's full leading whitespace is copied.
  - Whitespace-only pasted lines become empty (no dangling indentation). A trailing clipboard
    line break stays one line break with no indentation after it. Leading whitespace is the
    only thing changed on non-blank lines: content, internal spacing and trailing spaces are
    preserved.
  - `normalize_indent = false` disables dedent/re-indent and target prefixes entirely; clipboard
    lines keep their own leading whitespace and only line endings are converted.
- **Multi-selection distribution** (`Distribute.Spread`, the default):
  - Overlapping ranges and duplicate or touching empty carets edit once as their union;
    adjacent non-empty selections remain separate. Empty `selections` is treated as one caret
    at offset 0.
  - With one effective selection, the whole clipboard is pasted as above.
  - With two or more selections and a clipboard of two or more *content* lines, lines are
    spread across the selections in document order, each block re-indented for its own
    destination and joined with the destination EOL:
    - same number of lines and selections: one line per selection;
    - fewer lines than selections: lines cycle (`lines[i % count]`);
    - more lines than selections: contiguous near-equal chunks, earlier selections getting the
      extra line (`5` lines over `3` selections gives `2, 2, 1`).
    - In spread mode the clipboard's trailing terminator is only a separator and is not added
      after the last block; a line break is never inserted at a selection boundary.
  - A clipboard with one content line (including `"x\n"`) is not split: the whole clip is
    inserted into every selection, preserving its trailing newline.
  - `Distribute.Repeat` never splits: the whole clipboard is re-indented for each destination
    and pasted into every selection, keeping the trailing newline each time.
- **Outcome**:
  - `Outcome.text` is the whole new document; `Outcome.changed` is `text != old text`.
    Empty clipboard text is a no-op: the text is returned untouched, `changed` is false, and
    `carets` are the collapsed selection ends. Replacing bytes with identical bytes also
    reports `changed = false`.
  - `Outcome.carets` has one collapsed byte offset after each merged selection's replacement.
    The primary selection (the last element of the input `selections`) has its caret last; the
    rest stay in document order.
  - `Outcome.eol` is the resolved line ending used for new line breaks.
- **State**: `Config`, `Range`, `Outcome` and the enums contain only numbers, booleans, `str`,
  `Vec<u64>` and plain enum values; all satisfy `std.Storable` (asserted in the tests) and fit
  directly in the app's `S` type. The module is stateless between calls and owns no linear
  handles, so nothing needs to live outside `S`.

## API

Namespace `aorta.paste`, package `aorta.paste`:

```blood
pub enum LineEnding { Lf, CrLf, Cr }
pub enum EolMode { Auto, Lf, CrLf, Cr }
pub enum IndentMode { Auto, Spaces(u64), Tabs(u64) }
pub enum Distribute { Spread, Repeat }

pub struct Config {
    pub eol: EolMode = .Auto
    pub indent: IndentMode = .Auto
    pub normalize_indent: bool = true
    pub distribute: Distribute = .Spread
    pub tab_cols: u64 = 4
}

pub struct Range { pub start: u64, pub end: u64 } // Range.new(a, b) orders the endpoints

pub struct Outcome {
    pub text: str
    pub changed: bool
    pub carets: Vec<u64>
    pub eol: LineEnding
}

pub fn detect_eol(text: str) -> Option<LineEnding>
pub fn eol_text(eol: LineEnding) -> str
pub fn convert_eol(text: str, eol: LineEnding) -> str
pub fn merge_ranges(text: str, ranges: Vec<Range>) -> Vec<Range>
pub fn paste(text: str, selections: Vec<Range>, clip: str, cfg: Config) -> Outcome
pub fn paste_one(text: str, start: u64, end: u64, clip: str, cfg: Config) -> Outcome
```

## Calls the app makes

- **On startup / open buffer**: nothing. Keep a `Config` in `S` if paste settings are
  user-configurable; `Config {}` is the default. Nothing is allocated or polled by the module.
- **Each frame**: nothing. Pasting is an input-time call; the module does no drawing, polling
  or background work. If the UI shows the document's line ending or indentation style, call
  `aorta.paste.detect_eol(text)` / `aorta.indent_unit(text)` directly (or keep the
  `Outcome.eol` from the last paste).
- **On input (Ctrl+V / paste command)**:
  ```blood
  let cfg = aorta.paste.Config {}   // or the cached settings from S
  let ranges: Vec<aorta.paste.Range> = []   // one per cursor, in cursor order; primary last
  let r = aorta.paste.paste(b.doc.text, ranges, clipboard_text, cfg)
  if r.changed {
      // Commit r.text as one undoable whole-text/splice edit, then set the multi-cursor state
      // from r.carets (primary last), recomputing goal columns from the new text if needed.
  }
  // If !r.changed, leave the document and selection as they are (empty clipboard, or a
  // replacement identical to the selected bytes).
  ```
  For a single selection, `aorta.paste.paste_one(text, start, end, clip, cfg)` is shorthand.
  `aorta.paste.merge_ranges(text, ranges)` gives the effective sorted/merged selections if
  the app wants to draw or count the same ranges before pasting.
- **On exit**: nothing. `Config`, `Range` and `Outcome` are plain owned/`Copy` data with no
  handles, channels or OS resources; drop them with `S`.

### Wiring changes needed outside this folder (not made here)

- Add `Dep { name: "aorta.paste" }` to `app/package.blood` (the package itself depends only
  on `aorta` core and asks for no capabilities).
- Route the paste command through `aorta.paste.paste` / `paste_one` as above, supplying all
  cursors as `Range`s with the primary last, and commit a changed outcome as one undo step.
  `app/edit.blood`'s current direct insert and `aorta.boxselect.paste` for column/rectangular
  selections are separate paths; this module does not replace rectangular (column) paste.

## Tests

Command run in `Aorta/`:

```
tools\hb.ps1 -Lane paste check mods/paste
ok: check

tools\hb.ps1 -Lane paste test mods/paste --engine native
ok listed=0 picked=21 executed=21 passed=21 failed=0 skipped=0 refused=0
```

Covered (21 tests): `std.Storable` types and defaults; EOL detection/spelling/conversion
including mixed endings and trailing terminators; single-line verbatim paste; multi-line
dedent and target alignment (inside leading whitespace, at column 0, after indented text,
whole-line replacement, first line deeper than the base); tabs↔spaces conversion, explicit
`Spaces`/`Tabs` overrides and alignment remainders; blank-line and trailing-newline handling;
CRLF/CR documents with LF/mixed clips, untouched mixed existing endings and forced EOL
overrides; `normalize_indent = false`; spread distribution with equal counts, trailing
separator, unsorted primary, cyclic fewer-lines and uneven contiguous chunks; per-selection
re-indentation in spread mode; repeat mode with and without trailing newline; single line plus
trailing newline repeated rather than spread; overlapping/duplicate/touching/adjacent ranges
and `merge_ranges`; clamping, reversed ranges, emoji/combining/CRLF snapping, empty selection
list, empty clipboard no-op and identical replacement; and a realistic CRLF tab document with
two selections and an LF clipboard.

## Known gaps

- No clipboard read/write, keybindings, UI, undo/history, event loop or app wiring is here;
  the caller supplies the text, ranges and clipboard and commits the returned text itself.
- Only LF, CRLF and lone CR are line breaks. Unicode NEL (U+0085), LS (U+2028), PS (U+2029)
  and form feed are ordinary bytes and stay inside a pasted line.
- Leading indentation is spaces and tabs only; other whitespace is content. Relative columns
  are anchored to the least-indented non-blank pasted line; mixed indentation inside a line
  after content is untouched.
- Auto indentation style is one whole-document `aorta.indent_unit` vote, not per-line or
  per-language. With tabs, relative offsets that are not whole tab stops stay spaces; no
  language formatter or indent-width reflow is applied.
- Distribution is the fixed rule above; there is no column-major/spreadsheet/table-aware
  distribution, no per-selection full duplicate in `.Spread`, and no way to keep a trailing
  clipboard newline in spread mode. Each selection's block is re-dedented on its own.
- `Outcome.carets` are collapsed byte offsets only: no goal column, anchor or selection range
  is returned. Adjacent non-empty selections stay two selections rather than merging.
- Each call rebuilds `aorta.LineIndex` and scans the document for `indent_unit` (O(n) in
  document size, plus O(k·n) snapping for k selections). Fine for an input event, not for
  per-frame or streaming use; there is no paste-size cap or incremental path.
- An empty clipboard returns `changed = false`; callers must not replace the selection with
  the returned untouched text unless they intend to collapse it.
