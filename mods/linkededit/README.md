# aorta.linkededit

Linked edit (paired tag rename) for HTML, XML and JSX-style markup: given text and a cursor
position or an explicit old/new tag name, find the matching partner tag and return minimal,
offset-correct edits plus preview and applied text. Pure logic plus a plain `Session` state for
live "rename both as you type" UI. Not wired into `app/` here.

## What works

- **Scanning**: one byte pass finds real tags only. Comments (`<!-- -->`), CDATA (`<![CDATA[ ]]>`),
  processing instructions (`<? ?>`) and declarations (`<!...>`) are skipped. Quoted attribute
  values (`"..."` or `'...'`) may contain `>`, `<`, `/` or tag-looking text such as `</div>`.
  Tag names accept ASCII letters, digits, `_`, `:`, `-`, `.`, `$`; offsets are byte offsets, so
  multi-byte UTF-8 text before a tag keeps spans correct.
- **Modes**:
  - `Mode.Html`: names match ASCII case-insensitively; the HTML void elements `area base br col
    embed hr img input link meta param source track wbr` are single tags even without `/>`.
  - `Mode.Xml`: names match byte-exact; only `/>` makes a single tag.
- **Pairing**: opening tags scan forward and closing tags scan backward, counting only tags of the
  same name (`Open` +1, `Close` -1, self-closing/void ignored). Nested same-name tags pair with
  their own depth; other names in between are ignored.
- **Self-closing / void**: renaming one edits only its own name (`paired: false`, one edit).
- **Minimal edits**: each edit replaces just the name bytes; attributes, whitespace and the rest
  of the text are byte-identical. An edit whose replacement already equals the existing name
  bytes is omitted, so a rename to the current name returns `edits: []`, `changed: false`.
- **Refusals**: unmatched open/close, malformed text (unterminated tag, quote, comment, CDATA;
  `<` that cannot start markup in XML), cursor not on a name, unknown named occurrence, invalid
  new name and stale spans are all refused with `Outcome.Refused(Problem)`; no edits and the
  original text are returned.
- **Direct calls**: `rename_at(text, pos, new_name, mode)` and
  `rename_named(text, old, new_name, mode, which)` (zero-based opening-tag occurrence).
- **Session for live editing**: `begin_at` / `begin_named` capture the name spans; `set_name`
  updates the draft; `preview(text, s)` and `apply(text, s)` return the current edits and new
  text; `cancel` drops it. Spans are checked against the original name bytes each time, so an
  edited buffer gives `Problem.Stale` instead of corrupting offsets.
- **State**: `Session` (and every result type) is plain owned data and meets `std.Storable`; it
  can live inside the `S` type of `ui.app.Runner.next`. Nothing linear is held, so nothing needs
  to live outside `S`. (`Vec<Edit>` in `Renamed` is owned, cloned by `.clone()`.)

## Test command and output

```
Aorta\tools\hb.ps1 -Lane linkededit test mods/linkededit --engine native
ok listed=0 picked=23 executed=23 passed=23 failed=0 skipped=0 refused=0
```

`Aorta\tools\hb.ps1 -Lane linkededit check mods/linkededit` prints `ok: check`.

Tests are in `linked_tests.blood` (18 cases) and `linked_perf_tests.blood` (5 native perf/regression cases): nested same-name tags (two and three levels),
attributes with `>`, `/` and `</div>` inside quoted values and multi-line tags, self-closing
tags in both modes, HTML void elements versus XML, unmatched open/close, malformed tags and
quotes, comments/doctype/PI/CDATA, cursor on open/close names and at exact name boundaries
(and rejection on `<`, `>`, `/`, attributes, out of range), HTML case-insensitivity and XML
exactness, case-only change, no-op and half-no-op renames, multi-occurrence named renames in
both modes, invalid replacement names list and recovery through `set_name`, session cancel and
stale spans, `apply_edits` validation (sorted, non-overlapping, in bounds), `tag_at` spans/kinds,
multi-byte UTF-8 offsets, problem labels, and `std.Storable` bounds.

## Known gaps

- No UI hook (`ui.View`) is drawn here; the module is pure logic and state only. The app must
  draw the rename prompt/status itself using `Problem.text()`.
- Raw-text elements are not special-cased: inside `<script>` or `<style>` in HTML, tag-looking
  text (for example `"</div>"` in a JS string) is scanned as markup.
- JSX attribute expressions in braces (`prop={a > b}`) are not understood; only quoted values
  can contain `>`. `{/* ... */}` comments are not skipped; use `{/*` only if it contains no tags.
- Other-name nesting is ignored rather than validated, and HTML optional/implied close tags are
  not inferred: `<a><b></a>` pairs `<a>` with `</a>`, and `<p>a<p>b` reports both opens unmatched.
- `<![CDATA[` and `<!--` must be exact ASCII; `<![cdata[` is treated as a declaration.
  Doctype internal subsets containing `>` are not handled.
- Declarations end at the first `>`, so internal subsets that contain `>` are not handled.
- Replacement names are restricted to the ASCII start/continue characters listed above;
  non-ASCII tag names (valid in XML) are refused with `BadName`.
- `begin_named` counts only paired opening tags; to rename a self-closing/void tag use
  `begin_at`/`rename_at` on its name.

## API

### Types

- `Mode { Html, Xml }`, `Kind { Open, Close, SelfClose, Void }`
- `Tag { kind, tag_lo, tag_hi, name_lo, name_hi }` (byte offsets: whole tag and name span)
- `Edit { lo, hi, text }` (replace bytes `lo..hi` with `text`; edits sorted by `lo`, non-overlapping)
- `Problem { NoTag, NotFound, UnmatchedOpen { at }, UnmatchedClose { at }, Malformed { at }, BadName, Stale }`
  with `Problem.text(p) -> str`
- `Renamed { paired, open_lo, open_hi, close_lo, close_hi, edits, text, changed }`
- `Outcome { Renamed(Renamed), Refused(Problem) }`
- `Session { active, mode, paired, open_lo, open_hi, close_lo, close_hi, open_name, close_name, new_name, problem }`

### Pure functions

- `tag_at(text, pos, mode) -> Option<Tag>` — tag whose name span contains/touches byte offset `pos`
  (`name_lo <= pos <= name_hi`).
- `valid_name(name) -> bool`
- `idle() -> Session`
- `begin_at(text, pos, new_name, mode) -> Session`
- `begin_named(text, old, new_name, mode, which) -> Session` — `which` is zero-based in document
  order among opening tags named `old`; `old` is case-insensitive under `Mode.Html`.
- `set_name(mut s, new_name)` — update draft while the user types.
- `cancel(mut s)` — deactivate; later preview/apply return `Refused(NoTag)`.
- `preview(text, s) -> Outcome` / `apply(text, s) -> Outcome` — identical; `apply` is the accept call.
- `rename_at(text, pos, new_name, mode) -> Outcome`
- `rename_named(text, old, new_name, mode, which) -> Outcome`
- `apply_edits(text, edits) -> Option<str>` — validates order/bounds/non-overlap; `.None` if invalid.

### Calls the app makes

- **Per frame / render**: nothing required. Read `s.active`, `s.new_name`, `s.problem` to show the
  rename prompt; call `preview(buffer_text, s)` when showing the live result (or reuse the last
  `Outcome`). `Renamed.edits` gives the exact spans to underline/highlight; `Renamed.text` is the
  preview if the editor can show a ghost buffer.
- **On input (start)**: user invokes rename at the caret: `s = begin_at(text, caret_byte, "", mode)`
  (or `begin_named(text, old, "", mode, which)`). Store `Session` in `S`.
- **On input (each keystroke)**: `set_name(mut s, draft)` then `let o = preview(text, s)`; if
  `o` is `.Renamed(r)` and `r.changed`, replace the buffer with `r.text` on accept or render the
  preview. If `.Refused(p)`, keep the buffer and show `Problem.text(p)`.
- **On input (accept/Enter)**: `let o = apply(text, s)`; on `.Renamed(r)` apply `r.edits` to the
  document (or set text to `r.text`) as one undo step, then `cancel(mut s)`. On `.Refused` show
  the label and keep the session.
- **On input (Escape)**: `cancel(mut s)`.
- **On exit**: nothing to release; `Session` is plain `Storable` data inside `S`.

### App-side wiring not done here

Add `aorta.linkededit` to the app package deps and a `Session` field to the app's `S`; call the
functions above from the key/message handler. No changes to `app/`, `core/`, `pkg/`, `std/` or
other mods are required for the logic to work.
