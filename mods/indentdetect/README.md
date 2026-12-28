# aorta.indentdetect

Detect whether a document indents with spaces or tabs and which tab size it uses, from a
bounded sample of its first non-blank lines. Pure Blood over a `str`; the module reads no
files, starts no processes and owns no handles.

Files: `package.blood` (`aorta.indentdetect`), `indentdetect.blood` (code and unit tests),
`indentdetect_perf_tests.blood` (SIMD-boundary regression and native perf tests), `README.md`. No package capabilities are needed (`caps` is empty).

## How detection works

- **Sampling.** `detect` / `detect_with` scan text from the start until they have sampled
  `max_lines` non-blank lines (default 2000) or reach `max_bytes` leading bytes (default
  262144). Blank and whitespace-only lines are skipped without using the line budget. LF,
  CRLF and lone CR each end one line. A cap that cuts a line short still judges that line by
  the bytes inside the cap. `max_lines: 0` or `max_bytes: 0` samples nothing, so every
  result is a fallback. Only ASCII space and tab are indentation; every other byte, including
  non-ASCII whitespace and UTF-8 content, starts the line body.
- **Style vote.** Each sampled non-blank line with leading whitespace votes once, by its
  first leading whitespace byte: a tab votes `.Tabs`, a space votes `.Spaces`. Mixed
  indentation votes by the byte it starts with; a line with no leading whitespace does not
  vote. If one side has a strict majority and that majority's rounded percentage is at least
  `min_style_confidence` (default 60), it wins. A tie or a smaller majority is a fallback to
  `default_insert_spaces` (default `true`, spaces). Rounded percent is
  `(votes * 100 + total / 2) / total`; 3 of 5 is 60, 2 of 3 is 67.
- **Tab-size vote from line deltas.** Walk the sampled non-blank lines in order. A line is
  *tab-free* when its leading whitespace has no tab (spaces only, including zero spaces). For
  each pair of adjacent sampled non-blank lines that are both tab-free, take the absolute
  difference of their leading space counts. Count it as one vote when it lies in
  `min_tab_size..=max_tab_size` (defaults 1 to 8). Zero deltas and deltas outside the range
  are ignored. A line with a tab in its indentation breaks the chain: the next tab-free line
  starts a new chain, so a space line immediately after a tab line has no predecessor.
- **Tab-size choice.** Votes are counted per candidate size. If one candidate has strictly
  more votes than every other candidate and its rounded share of all counted votes
  (`delta_votes`) is at least `min_tab_size_confidence` (default 60), it becomes `tab_size`.
  A tie for the top count, no counted deltas, or a share below the threshold falls back to
  `default_tab_size` (default 4). Ties fall back regardless of how low the threshold is.
- **Tabs and tab width.** When the final `insert_spaces` is `false`, tab width cannot be read
  from tab indentation, so tab-size detection is skipped: `tab_size_fallback` is `true`,
  `tab_size_confidence` is 0 and `delta_votes` is reported as 0. When style detection falls
  back to `default_insert_spaces: true`, the space-delta vote still runs, so an ambiguous
  style can still report a confident space tab size.

## Types

Namespace `aorta.indentdetect`:

- Constants: `DEFAULT_TAB_SIZE = 4`, `DEFAULT_INSERT_SPACES = true`,
  `DEFAULT_MAX_LINES = 2000`, `DEFAULT_MAX_BYTES = 262144`, `DEFAULT_MIN_CONFIDENCE = 60`,
  `MIN_TAB_SIZE = 1`, `MAX_TAB_SIZE = 16`, `DEFAULT_MAX_DELTA = 8`.
- `IndentStyle { Spaces, Tabs }` (`Copy, Eq, Show`).
- `Options` (`Copy, Eq, Show`) with defaults:
  - `default_tab_size: u64 = 4` (0 means 4; above 16 is clamped to 16)
  - `default_insert_spaces: bool = true`
  - `min_style_confidence: u64 = 60` (clamped to 0..100)
  - `min_tab_size_confidence: u64 = 60` (clamped to 0..100)
  - `max_lines: u64 = 2000`
  - `max_bytes: u64 = 262144`
  - `min_tab_size: u64 = 1` (raised to at least 1, capped at 16)
  - `max_tab_size: u64 = 8` (capped at 16; if below `min_tab_size`, raised to `min_tab_size`,
    so an inverted range becomes the single value `min_tab_size`)
- `Detection` (`Copy, Eq, Show`):
  - `insert_spaces: bool` — true apply spaces for one level, false apply a tab.
  - `tab_size: u64` — 1 to 16, width of one level in spaces or the display width of a tab.
  - `style_confidence: u64` — rounded percent of indented lines behind the leading style
    vote (0 when no line voted). This describes the leading vote even when it lost a tie or
    missed the threshold and `insert_spaces` came from the default.
  - `tab_size_confidence: u64` — rounded percent of counted deltas behind the leading
    tab-size vote (0 when none were counted or the result uses tabs).
  - `style_fallback: bool` — true when `insert_spaces` is `default_insert_spaces` because no
    confident style was found.
  - `tab_size_fallback: bool` — true when `tab_size` is `default_tab_size` because no
    confident size was found.
  - `sampled_lines: u64` — non-blank lines sampled.
  - `indented_lines: u64` — sampled lines with leading whitespace (`tab_lines + space_lines`).
  - `tab_lines: u64` — sampled lines whose first leading byte is a tab.
  - `space_lines: u64` — sampled lines whose first leading byte is a space.
  - `delta_votes: u64` — line deltas counted as tab-size candidates; 0 when the result uses
    tabs.

## Public API

- `detect(text: str) -> Detection` — same as `detect_with(text, Options {})`.
- `detect_with(text: str, options: Options) -> Detection` — pure, no allocation, bounded by
  the caps above. Never fails and never modifies text.
- `Detection.style(d: Detection) -> IndentStyle` — `.Spaces` when `insert_spaces`, else `.Tabs`.
- `Detection.indent_unit(d: Detection) -> str` — `"    "`-style unit of `tab_size` spaces when
  `insert_spaces`, otherwise `"\t"` (allocates the repeated string).
- `Detection.is_confident(d: Detection) -> bool` — true only when neither style nor tab size
  fell back (`!style_fallback && !tab_size_fallback`). A tab-indented file is never fully
  confident because its tab width falls back.

## Calls the app makes

Detection is a whole-document lexical pass; do not call it each frame or on every keystroke.

- **On file open, reload, or when a large paste replaces the document (not each frame):**
  ```blood
  let found = aorta.indentdetect.detect(text)
  if !found.style_fallback || !found.tab_size_fallback {
      // apply only the fields that did not fall back, unless the user or
      // .editorconfig / settings already fixed them explicitly
      if !found.style_fallback { view.insert_spaces = found.insert_spaces }
      if !found.tab_size_fallback { view.tab_size = found.tab_size }
  }
  ```
  When explicit user settings exist, they take precedence; call `detect` to supply the
  defaults for a buffer that has no explicit indentation setting. Store the `Detection`
  (plain scalars) in the buffer or view state, e.g. inside `S` of `ui.app.Runner.next`.
  `found.indent_unit()` gives the literal unit for Tab / auto-indent if the editor inserts
  indentation text directly. Use `Options` only to pass a configured fallback tab size or
  style, or to widen `max_tab_size` up to 16.
- **On input (Tab / Enter / typing):** no package call. Read the cached `Detection` fields or
  the applied `view.insert_spaces` / `view.tab_size`: on Tab insert a `"\t"` when
  `!insert_spaces`, otherwise `tab_size` spaces; on Enter repeat the current line's leading
  whitespace and add one `indent_unit`. This module does not edit text.
- **On save:** no call; detection never rewrites indentation.
- **On exit:** no call. There is nothing to close, flush or cancel; no background work.

**State and `std.Storable`.** `Options`, `Detection` and `IndentStyle` contain only `u64`,
`bool` and enum scalars, with no `str`, `Vec`, `view`, slice, closure, bare `fn` or linear
handle, so they meet `std.Storable` and fit inside the `S` type of `ui.app.Runner.next`.
Nothing needs to live outside `S`. (`Detection.indent_unit` returns a fresh owned `str`; the
result itself owns no text.)

## Known gaps

- The pass is lexical: comments, strings, continuation lines and template literals can add
  indentation votes and deltas. A file whose comments use a different indentation style can
  skew the vote; majority voting only reduces this.
- Only strict majorities are accepted. A 50/50 file never detects either style; it always
  returns the fallback style (and a tab size only if the default style is spaces and the
  space deltas are themselves confident).
- Tab width for a tab-indented file is never inferred. Mixed files that use tabs for levels
  and spaces for alignment are detected as tabs (when tab lines are the majority) and use
  `default_tab_size` as their tab width.
- The tab-size vote only considers deltas up to `max_tab_size` (default 8). A file whose
  smallest step is 12 or 16 needs `max_tab_size` raised; larger jumps are otherwise ignored
  as alignment noise. The vote does not divide larger deltas by their multiple.
- Confidence measures agreement among the sampled votes, not the sample size: one indented
  line under spaces gives 100 percent style confidence.
- The sample is always the start of the text. There is no resampling on edit, no per-region
  detection and no language-specific heuristic.
- The module does not read or write settings, `.editorconfig`, files or the clipboard;
  precedence against those sources is the app's job.

## Integration notes (outside this module, not done here)

`app/package.blood` would need `aorta.indentdetect` among its module dependencies. The
app should call `detect` on open/reload in a place that has the buffer text, apply only
non-fallback fields when no explicit setting exists, and keep the result in its per-buffer
state. No other module, `app/`, `core/`, `pkg/`, `std/`, `workspace.blood` or dashboard
file was changed.

## Tests

Command (from `Aorta/`):

```
powershell -NoProfile -ExecutionPolicy Bypass -File tools\hb.ps1 -Lane indentdetect test mods/indentdetect --engine native
```

Check command:

```
powershell -NoProfile -ExecutionPolicy Bypass -File tools\hb.ps1 -Lane indentdetect check mods/indentdetect
```

Real test output:

```
ok listed=0 picked=16 executed=16 passed=16 failed=0 skipped=0 refused=0
```

Real check output:

```
ok: check
```

The 16 native tests (13 in `indentdetect.blood` and 3 in `indentdetect_perf_tests.blood`) cover: empty, whitespace-only and unindented
text falling back to the defaults and to custom `Options` defaults; a realistic four-space
source file with comments and blank lines; one-, two-, three- and eight-space indentation;
mixed line deltas where the mode wins and rounded confidence (71 percent, 67 percent);
tab-indented files falling back for tab width, including a custom default of 8; style
majorities at the 60 percent threshold, threshold 61 causing fallback, ties falling back to
either default, 67 percent tab majority; tab-size ties, tab-size thresholds at 67 and 68,
and custom default on fallback; tab lines breaking delta adjacency, mixed indentation voting
by first byte; LF, CRLF, lone CR and mixed line endings; line and byte caps including blank
lines not consuming budget, zero caps, tab-heavy text beyond the cap and a cap between CR and
LF; non-ASCII whitespace treated as content; large jumps ignored, `min_tab_size` filtering,
inverted bounds, raising `max_tab_size` to count a 12-column delta, and normalization of
`default_tab_size` and confidence thresholds; and `std.Storable` satisfaction plus a copy
round trip of `Detection`. The extra 3 cover the SIMD/word line-break scan and word space
counter against the byte-at-a-time reference at every SIMD/word boundary and cap, plus bounded
native timings for a 1 MiB indented source and a 1 MiB single-line document.
