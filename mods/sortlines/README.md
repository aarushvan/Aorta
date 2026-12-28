# aorta.sortlines

Natural line sorting, dedupe and related line-range edits. Pure text logic over a selected line
range: it returns the new text and the changed range and never touches files, UI or processes.

## What works

- **Line model**: a line is its content plus its terminator (`\n`, `\r\n`, `\r`, or none at end
  of text). Text ending in a terminator has no extra empty line, so `"a\nb\n"` has 2 lines;
  `""` has 0 lines and `"\n"` has 1. A core `LineIndex` reports one more row for text ending in
  a terminator; passing that row count as `end` clamps to the real line count.
- **Natural compare** (`compare`, `natural_cmp`): runs of ASCII digits compare numerically
  without parsing into an integer (significant length, then digits), so any size works.
  Numerically equal runs order by fewer leading zeros first: `file1` < `file01` < `file001` <
  `file2`, `0` < `00`. `numeric: false` compares digit bytes as text.
- **Case**: `Case.Insensitive` (default) folds ASCII `A`..`Z` only; folded ties fall back to raw
  byte order, so `A` precedes `a`. `Case.Sensitive` compares raw bytes. Non-ASCII bytes compare
  raw in both modes. The comparator is a total order, and `Order.Descending` is its exact
  reverse.
- **Sort**: stable bottom-up merge sort of the selected lines, ascending or descending, with
  `reverse` applied afterwards. Lines outside the range are copied byte for byte.
- **Dedupe**: `Dedupe.Global` drops later duplicates in original (trimmed) order, so the first
  occurrence survives, before sorting/shuffling. `Dedupe.Adjacent` runs after sorting/shuffling
  and drops a line equal to the kept line just before it. Equality is byte-exact for
  `Case.Sensitive` and ASCII case-folded for `Case.Insensitive`; digit runs are text here, so
  `v1` and `v01` are distinct. `Apple`/`apple` are duplicates under the default case mode.
- **Trim**: `trim: true` trims leading/trailing whitespace from each selected line before dedupe
  and sorting.
- **Shuffle**: `shuffle: true` replaces sorting with a deterministic Fisher-Yates shuffle driven
  by SplitMix64 seeded with `seed` (same input order and seed give the same output; `order` is
  ignored). `reverse` and `Adjacent` dedupe still apply after it.
- **Line endings**: terminators stay with their slot. The last output line of the range takes
  the terminator of the last originally selected line, so a missing final newline stays missing
  and a present one stays present after reorder and dedupe. CRLF/CR/LF are never converted.
  Mixed endings inside the range keep the first slots' endings and the last slot's ending; text
  outside the range is untouched.
- **Result**: `Outcome.text` is the new text; `start`/`end` is the selected line range in the
  new text (`end` shrinks by the lines dedupe removed); `changed` says whether the bytes differ;
  `span` is the shortest byte range in the new text that differs from the old (insertion point
  with `lo == hi` for a pure deletion, `0..0` when unchanged), kept on UTF-8 boundaries.
- **State**: `Options`, `Outcome`, `Span` and the enums are plain owned/`Copy` data and work as
  fields inside the `S` type of `ui.app.Runner.next` (`std.Storable`, covered by a test). The
  module is stateless; nothing linear exists here, so nothing needs to live outside `S`.

## Test command and output

From `Aorta`:

```
tools\hb.ps1 -Lane sortlines check mods/sortlines
ok: check

tools\hb.ps1 -Lane sortlines test mods/sortlines --engine native
ok listed=0 picked=19 executed=19 passed=19 failed=0 skipped=0 refused=0
```

Tests cover `file2`/`file10`, leading zeros, numbers wider than `u64`, mixed case under both
case modes, global first-preserving dedupe, adjacent dedupe, trim, ascending/descending,
reverse, deterministic shuffle (pinned output and seed change), CRLF with and without final
newline, CR-only, mixed endings inside/outside the range, empty/blank texts, range clamping,
empty/single-line/phantom-row ranges, exact changed spans, `std.Storable` state, and native perf
regressions for large sorts (bounded allocation count and O(bytes) tables) and trim/dedupe.

## Known gaps

- No UI view, keybinding, command palette entry or app wiring; the app must supply a way to
  choose the range and options and replace the buffer text.
- No locale collation and no Unicode case folding: only ASCII `A`..`Z` fold and all non-ASCII
  bytes compare raw. Digits are ASCII `0`..`9` only; signs, decimals and thousands separators are
  ordinary text.
- A natural sort is not the same as a dedupe key for numbers: `file1` and `file01` sort as
  different lines and dedupe keeps both.
- Shuffle uses modulo reduction of SplitMix64 (fine for deterministic line order, not for
  cryptographic use); `order` is ignored when `shuffle` is set.
- Only one dedupe mode per call; combining global and adjacent is not offered (global already
  removes every repeated line).
- Very large selections are handled in memory with line byte ranges into the source text; only
  dedupe keys and the output text are copied, and there is no streaming path.

## API

```blood
namespace aorta.sortlines

pub enum Case { Sensitive, Insensitive }
pub enum Order { Ascending, Descending }
pub enum Dedupe { None, Global, Adjacent }
pub enum Term { Lf, CrLf, Cr, None }

pub struct Options {
    pub order: Order = .Ascending
    pub case: Case = .Insensitive
    pub numeric: bool = true
    pub trim: bool = false
    pub dedupe: Dedupe = .None
    pub reverse: bool = false
    pub shuffle: bool = false
    pub seed: u64 = 0
}

pub struct Span { pub lo: u64, pub hi: u64 }
pub struct Outcome { pub text: str, pub start: u64, pub end: u64, pub changed: bool, pub span: Span }

pub fn compare(a: str, b: str, numeric: bool, case: Case) -> Ordering
pub fn natural_cmp(a: str, b: str) -> Ordering
pub fn same_line(a: str, b: str, case: Case) -> bool
pub fn count(text: str) -> u64
pub fn apply(text: str, start: u64, end: u64, o: Options) -> Outcome
```

### Calls the app makes

- **Startup**: none.
- **Each frame**: none; the module is stateless and runs only on a user action.
- **On input** (one of the sort/dedupe actions): compute the selected line range
  `start` (inclusive) and `end` (exclusive) from the editor selection, build `Options` (keep it
  in `S` if the last-used options should persist), then
  `let r = aorta.sortlines.apply(buffer_text, start, end, o)`. If `r.changed`, replace the
  buffer text with `r.text` (one edit, or the changed slice `r.text[r.span.lo..r.span.hi]`) and
  place the selection on lines `r.start..r.end`. `apply` returns an owned `str`, so the old
  buffer text can be dropped afterwards.
- **On exit**: none.

### Wiring changes needed outside this folder (not made here)

- Add `Dep { name: "aorta.sortlines" }` to `app/package.blood` (the package has no deps or
  caps of its own). `workspace.blood` already includes `mods/*`.
