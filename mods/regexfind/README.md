# aorta.regexfind

Bounded, line-oriented regular-expression find, capture groups and replacement preview for one
text. Pure Blood over the pinned `pkg/regex` APIs (`Matcher.compile`, `find_bytes_at_scratch`,
`captures_at`, `Scratch`, `Captures`, `validate_template`, `expand_template`) and `std.text.Builder`.
It reads no files, starts no processes, draws no UI and holds no linear handles.

## Files

- `package.blood` - `aorta.regexfind`, depends only on `regex`.
- `regexfind.blood` - types and functions; no state outside values.
- `regexfind_tests.blood` - 24 native tests.

## What works

- **Bounded scan steps.** One `Finder.next` call runs the regex only on one line no longer than
  `Query.long_line` (default 262,144 bytes, CR/LF excluded), then stops between match-free lines
  once `Query.window` bytes (default 65,536) of work are spent and returns `.More`; call again
  with the same `Scan` to resume. A `Found` call returns immediately after one line-bounded match.
- **Line model.** Lines end at `\n` or `\r\n`; a trailing newline leaves a final empty line, and
  empty text has one empty line. Line endings are never part of a match. `^`/`$` apply to each
  line slice (so they work without `(?m)`), `.` cannot cross a line, and a pattern containing
  `\n` cannot match across lines. A lone `\r` is ordinary content.
- **Long lines.** A line whose content is longer than `Query.long_line` is not searched; the scan
  skips it and increments `long_lines` (on the `Scan`/`Prev`, and in `Preview`). Locating the
  line's bounds still reads that line's bytes once (same as any line lookup).
- **Options.** `Query.regex = true` (default) compiles `term` as a regex; `false` escapes regex
  metacharacters and searches literally. `match_case = false` (default) prepends `(?i)`;
  `word = true` wraps whole-word boundaries. Compilation uses runtime budgets so real typed
  patterns work; invalid syntax raises `regex.Refused`.
- **Empty matches.** A non-overlapping left-to-right iterator: an empty match immediately after a
  previous non-empty match is suppressed, and an empty match advances one UTF-8 scalar. Empty
  patterns match at every scalar boundary.
- **Capture groups.** A pattern with explicit groups returns `Hit.groups` with group `0` (the
  whole match) followed by each explicit group in open-paren order (`Group { lo, hi, matched }`,
  absolute byte offsets). Unmatched optional groups have `matched = false`, `lo = hi = 0`.
  Patterns without groups return only group 0, avoiding capture work. `Finder.group_names()`
  gives the open-paren names (`""` for unnamed) and `Finder.group_index(name)` gives the 1-based
  index.
- **Replacement templates.** With `Query.regex` and `Query.replace = .Some(template)`,
  `Finder.new` validates the template up front with `regex.validate_template` (refuses an
  unclosed `${`, empty `${}`, out-of-range index or unknown name). `Hit.with` is the expanded
  replacement: `$0`, `$1`, `$name`, `${name}` and `$$` work; unmatched/unknown-at-runtime groups
  expand to empty as `regex.expand_template` specifies. With a literal query (`regex = false`)
  the replacement is used verbatim and `$` is not expanded or validated.
- **Bounded replacement preview.** `Finder.replace_all(text, limit)` replaces matches left to
  right with `Hit.with`. `limit > 0` and `Query.max_hits` cap the replace count; `Query.max_bytes`
  caps produced text bytes; skipped long lines are counted. It stops at the first cap rather than
  running away. `Preview.complete` is true only when the whole text was scanned, no long line
  was skipped and every replacement was made. When only the hit cap stopped it (`limited`), the
  first `count` matches are replaced and the rest is unchanged (usable as a partial preview).
  When the byte cap stopped it (`full`), `text` is only the accumulated prefix; do not apply it.
- **Previous matches.** `Prev.new(from, wrap)` + `Finder.previous(f, mut p, text)` returns the
  rightmost match ending at or before `from` first, then earlier matches in reverse match-start
  order, moving backward line by line. `wrap` performs one restart from the end of the text.
  Empty matches and cut ordering mirror the forward iterator. `.More` yields between lines after
  `Query.window` match-free bytes; one line's regex step is bounded by `Query.long_line`.
- **Splicing.** `splice(text, hits)` applies explicit `Hit` spans and replacements, rejecting
  overlaps, reversed/out-of-range spans and spans that split UTF-8 scalars.

## State and `std.Storable`

`Query`, `Finder`, `Scan`, `Prev`, `Hit`, `Group`, `Step` and `Preview` contain only owned data
(`u64`/`bool`/`str`/`Vec`/`regex.Matcher`/`regex.Scratch` and fixed fields). They all satisfy
`std.Storable` (checked at compile time in the first test), so all of them may live inside the
`S` type of `ui.app.Runner.next` / `ui.app.run`. Nothing needs to live outside `S`; there is no
handle, channel, task, window or file descriptor in this module. A `Scan` or `Prev` is a cursor
for one text at one revision: discard/recreate it when the text changes. A compiled `Finder` is
reusable across texts and scans.

## Calls the app makes

### On opening a buffer or changing the query (input)

```blood
let q = aorta.regexfind.Query {
    term: term, match_case: match_case, word: word, regex: regex
    replace: if replacing { .Some(template) } else { .None }
    // optional: window:, long_line:, max_hits:, max_bytes:
}
match (try aorta.regexfind.Finder.new(q)) {
    .Ok(f) => { /* keep f and q in S; reset scan/prev */ }
    .Err(bad) => { /* show bad.why in the find bar */ }
}
```

Keep the `Finder` and the query fields in `S`; show `regex.Refused.why` (with `from`/`to`) when
compilation or template validation fails.

### Each frame

No module call is mandatory. If a scan/preview is running as a state machine, call `next` (or
`previous`) once or a few times per frame; on `.More`, schedule the next step (for example a
16 ms timer) instead of looping without bound. On `.Found(h)`, select/highlight
`h.lo..h.hi` and optionally use `h.groups` or `h.with`; `.End` means that scan finished. Keep the
`Scan`/`Prev` and any collected hits in `S`.

### On input: next / previous match

```blood
// Find next from the caret (starts on the caret's line, skipping earlier matches).
let mut s = aorta.regexfind.Scan.from(text, caret)
let hit = try { // drive one bounded call per frame or loop until Found/End
    match f.next(mut s, text) {
        .Found(h) => h,
        .More => { /* yield; call again next frame */ return }
        .End => { /* wrap: let s = aorta.regexfind.Scan {}; retry once */ return }
    }
}
// Find previous, with wrap; keep p in S for repeated Shift+Enter.
let mut p = aorta.regexfind.Prev.new(caret, true)
match f.previous(mut p, text) {
    .Found(h) => { /* select h.lo..h.hi */ }
    .More => { /* yield; call again next frame with the same p */ }
    .End => { /* no match */ }
}
```

For repeated Find Next the app owns the wrap policy: after `.End`, start a fresh `Scan {}` (from
byte 0) at most once. `Scan.from(text, offset)` clamps the offset, snaps past a partial UTF-8
scalar and leaves `^` anchored to the loaded line's start (so `^` does not match mid-line).
`Prev.new(from, wrap)` already wraps once when `wrap = true`; pass the original cursor start
only when starting a new previous search.

### On input: replacement preview

```blood
let q = aorta.regexfind.Query { term: term, replace: .Some(template), /* options */ }
let f = aorta.regexfind.Finder.new(q)?
let preview = f.replace_all(text, 0)   // 0 = use Query.max_hits; pass a limit to cap further
if preview.complete {
    // show preview.text and apply it as the edit (e.g. ui.doc / Buffer.become_text)
} else {
    // preview.limited: show first preview.count replacements (text is valid partial preview)
    // preview.full / preview.long_lines > 0: do not apply preview.text
}
```

`replace_all` is synchronous over the supplied text, capped by `max_hits` (default 10,000
replacements) and `max_bytes` (default 2 MiB produced text). For very large buffers run it in a
worker/task and poll the result, or drive `Finder.next` in bounded steps and call `splice` when
the scan ends; never run an uncapped replacement on the UI thread. If the app needs a different
cap, set it on `Query` before compiling.

### On exit

Nothing to close, release or join. All values are plain owned data and are dropped with `S`.

## API summary

```blood
Query { term, match_case, word, regex, replace, window, long_line, max_hits, max_bytes }
Finder.new(q) -> Finder fails { regex.Refused }
Finder.group_names(f) -> [str]
Finder.group_index(f, name) -> Option<u64>
Finder.next(f, mut s: Scan, text) -> Step
Finder.previous(f, mut p: Prev, text) -> Step
Finder.replace_all(f, text, limit) -> Preview
Scan.from(text, from) -> Scan
Prev.new(from, wrap) -> Prev
splice(text, hits) -> Option<str>
```

`Step` is `.Found(Hit) | .More | .End`. `Hit { lo, hi, groups: Vec<Group>, with }`.
`Group { lo, hi, matched }`. `Preview { text, count, limited, full, long_lines, complete }`.
`Scan.hits`, `Scan.long_lines`, `Prev.hits` and `Prev.long_lines` are readable counters.
Defaults: `DEFAULT_WINDOW = 65_536`, `DEFAULT_LONG_LINE = 262_144`,
`DEFAULT_MAX_HITS = 10_000`, `DEFAULT_MAX_BYTES = 2_097_152`. `Query.window == 0` behaves as 1
(always yields between match-free lines); `max_hits == 0` and `max_bytes == 0` disable those
caps.

## Tests

From `Aorta`:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\hb.ps1 -Lane regexfind check mods/regexfind
powershell -NoProfile -ExecutionPolicy Bypass -File tools\hb.ps1 -Lane regexfind test mods/regexfind --engine native
```

Real output:

```text
ok: check
ok listed=0 picked=24 executed=24 passed=24 failed=0 skipped=0 refused=0
```

Covered: `std.Storable` for all public types; case/whole-word/literal escaping; line anchors,
CRLF/LF and trailing empty line; empty-match suppression and UTF-8 scalar stepping; Unicode
literals, scalar classes and folding; capture groups, optional unmatched groups, named groups,
braced references and dollar escapes; template and syntax refusals; bounded `.More` steps across
several window sizes including 0; long-line skip/count and exact-limit lines; `Scan.from` offset,
partial scalar and anchor behavior; replacement previews, count/byte caps and partial results;
`splice` rejection cases; reverse scans across lines, wrap, empty matches, cut ordering, long
lines and `.More`; ASCII literal and case-insensitive SIMD fast path agreement and zero-allocation
span scanning.

## Known gaps

- Matches are line-local. Patterns that need to match a newline or span lines compile when the
  syntax is otherwise valid but never find a line-crossing match; use a whole-text tool for those.
- Long-line skipping finds line boundaries with `std.bytes.find_byte`/`rfind_byte`, so one lookup
  reads up to that line's bytes. The regex itself is not run on skipped lines, and one regex step
  is bounded by `Query.long_line`.
- `replace_all` is one synchronous call over the passed text (its caps bound matches and output
  bytes, not a total time slice). Use a worker or the bounded `Scan`/`splice` path for very large
  inputs.
- `Hit.with` expands only the template stored in the compiled `Finder`; changing the replacement
  requires a new `Finder.new` (which also re-validates group references).
- No UI, highlight cache, file I/O, undo/history or palette wiring. The app owns applying a
  complete preview and all wrapping/dirty-state choices.
- `group_names()` returns a borrowed slice of the matcher's names; clone it if it must outlive
  the `Finder`.
