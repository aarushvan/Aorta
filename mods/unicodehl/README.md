# aorta.unicodehl

VS Code 1.151.0's Unicode highlighter ported to Blood: the ambiguous and invisible character
tables, every `editor.unicodeHighlight.*` setting with upstream defaults (including how Restricted
Mode changes them), the visible-line scanner with a per-buffer/per-revision cache, hover text,
banner text, and the box colours.

Files: `package.blood` (`aorta.unicodehl`, pure Blood, no deps, no capabilities),
`data.blood` (character tables generated from VS Code `base/common/strings.ts`),
`tables.blood` (`AmbiguousCharacters` / `InvisibleCharacters` logic, `isBasicASCII`, word breaks),
`settings.blood` (`RawSettings`, `Tri`, `Options`, `resolve`), `unicodehl.blood` (highlighter,
cache, banner probe, hover, banner and colours), `unicodehl_tests.blood` (tests).

## What works

- **Character tables** exactly as upstream:
  - `AmbiguousCharacters`: `_common` (1574 pairs), `_default` (44 pairs) and the 14 locale tables
    (`cs`, `de`, `es`, `fr`, `it`, `ja`, `ko`, `pl`, `pt-BR`, `qps-ploc`, `ru`, `tr`, `zh-hans`,
    `zh-hant`). `ambiguous_for(locales)` intersects the recognised language tables (confusable only
    when every one lists it, value from the first), merges over `_common`, and falls back to
    `_default` when no allowed locale has a table. Unknown and `_`-prefixed names are ignored.
  - `InvisibleCharacters`: the union of all upstream locale tables (465 code points).
  - `isBasicASCII`: tab, LF, CR and U+0020..U+007E.
  - Default word regexp rules (`USUAL_WORD_SEPARATORS`, JavaScript whitespace) for the
    non-confusable-word rule.
- **Highlighter** (`Highlighter`, `compute_text`, `compute_lines`), a direct translation of
  `UnicodeTextModelHighlighter.computeUnicodeHighlights` / `CodePointHighlighter`:
  - candidates are all non-basic ASCII when `nonBasicASCII` is on, otherwise invisible characters
    (except space, LF, tab) plus ambiguous characters for the allowed locales, minus allowed code
    points;
  - a word mixing ASCII with non-confusable non-basic characters suppresses ambiguous/invisible
    highlighting, as upstream (`getWordAtText` + `DEFAULT_WORD_REGEXP`);
  - invisible is checked before ambiguous; allowed code points win over everything;
  - ranges are 1-based lines and 1-based **UTF-16** columns, one range per whole code point
    (supplementary characters included);
  - `MAX_RESULT_LENGTH = 1000`: the 1001st highlight is counted, sets `hasMore`, and is not added
    to ranges.
- **Settings** (`RawSettings`, `resolve`, `resolve_with_locales`) with upstream schema defaults:
  - `nonBasicASCII = "inUntrustedWorkspace"`, `invisibleCharacters = true`,
    `ambiguousCharacters = true`, `includeComments = "inUntrustedWorkspace"`,
    `includeStrings = true`, `allowedCharacters = {}`, `allowedLocales = { _os: true, _vscode: true }`.
  - Trusted defaults: ambiguous + invisible only, not in comments, yes in strings.
  - **Restricted Mode (untrusted)**: `inUntrustedWorkspace` resolves to `true`, so all non-basic
    ASCII is highlighted, in comments and in strings (the picture's lines 1 and 17).
  - `_os` and `_vscode` are replaced by the supplied OS / display locales (default "en-US", "en").
    Allowed characters keep only the first Unicode scalar of each key (`codePointAt(0)` semantics).
  - `Options.enabled()` is false when all three kinds are off; `Options.visible_in(in_comment,
    in_string)` applies `hideInCommentTokens` / `hideInStringTokens` (decoration visibility).
- **Visible-line cache** (`Cache`): plain owned data (`std.Storable`), one per open buffer.
  - `begin(revision, options)` clears per-line results on a new revision or option set (rebuilds the
    plan only on option changes).
  - `line(row1, text, mut out)` scans and caches a row only once per revision; scrolling reuses old
    rows and computes only the newly visible ones; redrawing the same viewport scans 0 rows.
  - `visible(revision, options, first_line, lines, mut out)` and `result()` wrap the frame calls.
  - Cap handling across visible rows matches the document scan (including the triggering count).
- **Whole-document banner probe** (`Probe`, cached per revision): scans with the same engine,
  stops at the 1001st highlight, returns `BannerStats`. Run it after the upstream 250 ms idle delay
  (or on open), not per keystroke.
- **Hover** (`compute_reason_info`, `hover_reason`, `hover_reason_text`, `hover_text`,
  `format_code_point_markdown`, `code_point_hex`, `show_exclude_args_json`, `encode_uri_component`):
  same wording, `U+XXXX` lowercase hex padded to 4, visible character shown in backticks (backtick
  code point uses `` `` ` `` ``), invisible characters omit the visible form, ASCII vs other
  confusable wording, `Adjust settings` link (`command:editor.action.unicodeHighlight.showExcludeOptions?...`)
  with title "Configure Unicode Highlight Options" and `&nbsp;` separator.
- **Banner** (`banner_for`, `banner_for_stats`): past the cap names the biggest count (ties prefer
  non-basic ASCII, then ambiguous, then invisible), with upstream messages, short labels, command
  ids, setting key and `command:` href; `closed` hides it for that model; height 26 px (CSS 12 px
  font, warning icon, `unicodeHighlightBanner`).
- **Box colours** (`box_colors`, `box_colors_over`): `.unicode-highlight` has `border: 1px solid
  var(--vscode-editorUnicodeHighlight-border)` and `background-color:
  var(--vscode-editorUnicodeHighlight-background)`, `box-sizing: border-box`.
  `editorUnicodeHighlight.border` defaults to `editorWarning.foreground`:
  dark `#CCA700`, light `#BF8803`, hcDark `#FFD370`, hcLight `#895503`.
  `editorUnicodeHighlight.background` defaults to `editorWarning.background`, which is null
  (transparent by default, no fill). `box_colors_over` takes theme overrides in registry order.
- **UTF-16 helpers** for wiring: `Range.byte_span(line)`, `utf16_column_to_byte(line, column)`,
  `char_at_utf16(line, column)`.

## State and placement

`Cache`, `Probe`, `Options`, `RawSettings`, `Highlights`, `Visible`, `BannerStats` and all smaller
value types are plain owned data with no views, closures, linear handles, files, tasks or OS
resources. They fit directly in the `S` type of `ui.app.Runner.next` / per-buffer records. Dropping
them is the whole cleanup; no exit call.

## App wiring (done in this branch)

The app is wired through `app/unicodehl.blood` plus marked hook lines (no changes to
`app/buffer.blood`):

- `app/package.blood`: `Dep { name: "aorta.unicodehl" }`.
- `app/state.blood`: `App.unicode: UnicodeState = UnicodeState.new()` and `s.sync_unicode()` at the
  end of `App.settle`, after scroll/wrap/minimap updates.
- `mods/preferences`: the existing `settings.json` import now parses all
  `editor.unicodeHighlight.*` keys into `Preferences.unicode: aorta.unicodehl.RawSettings`
  (`nonBasicASCII`, `invisibleCharacters`, `ambiguousCharacters`, `includeComments`,
  `includeStrings`, `allowedCharacters`, `allowedLocales`). Map settings keep only `true` values
  (last duplicate wins); invalid values are reported in `Import.problems` and keep the previous
  value. `allowedLocales` defaults to `{_os: true, _vscode: true}`.
- `App.unicode_options()` resolves `s.prefs.unicode` with `App.unicode_trusted()`. That one
  function is the workspace-trust hook and returns `true` (trusted) today; the workspace-trust
  agent replaces its body with the real trust check for `s.root`. Restricted Mode is
  `!trusted`, which turns `inUntrustedWorkspace` defaults on for non-basic ASCII and comments.
- `App.sync_unicode()` keeps `App.unicode.cache` keyed by **buffer id and `b.rev()`**
  (`Cache.begin_for`), scans only the rows visible under the current scroll (or the logical lines
  of visible soft-wrapped visual rows), and stores their ranges in `App.unicode.ranges`. Lines
  whose ranges exist are filtered with `Options.visible_in` against the grammar's
  `Comment` / `StringLit` tones unless both are included, so `includeComments`/`includeStrings`
  work without lexing ordinary lines. Buffer text/revision go only through `Buffer` accessors
  (`rev`, `slice`, `full_text`, `row_span`, `rows`, `col_of`, `lexer_at`, `left`).
- `app/view.blood` draws `App.draw_unicode_boxes` after `draw_row` for every visible unwrapped
  row. `x0 = gutter - b.left` gives horizontal scroll; `b.col_of` gives tab/wide-character cells;
  box width is the character span in cells, height is `row_h`.
- `app/viewport_extras.blood` draws `App.draw_unicode_boxes_wrapped` in `draw_wrapped_layout`:
  ranges are converted to logical byte spans, clipped to each visual row (`row.start..row.end`),
  and mapped with `aorta.wrap.Layout.visual_pos_on_row` (handles hanging indent, tabs, wide
  graphemes and horizontal scroll).
- Box colours: `App.unicode_box_colors()` returns the active dark/light defaults
  (`#CCA700` / `#BF8803`; HC via `box_colors`). 1 px border drawn inside the box; background only
  when `BoxColors.background` is `Some` (transparent by default).
- Hidden rows from folding: the current `main` has no folding model; `sync_unicode` iterates the
  visible logical/visual rows returned by the editor, so a future fold layout only needs to pass
  its visible rows instead of `first..stop` (the cache itself is row-number based and unaffected).
- Banner and hover: the app has no editor banner or hover host yet. `App.unicode_banner()`
  (whole-document `Probe`, cached per revision; run after the 250 ms idle delay) and
  `App.unicode_hover(line, byte_offset, in_comment, in_string)` are ready behind marked
  `// >>> unicodehl banner hook` / `// >>> unicodehl hover hook` comments in `app/view.blood` and
  `app/viewport_extras.blood`. When the host lands, draw the 26 px banner from
  `aorta.unicodehl.Banner` and hide boxes while `has_more`, and show `HoverText.reason` plus the
  `Adjust settings` command link.

```blood
// Existing app calls (implemented in app/unicodehl.blood):
s.sync_unicode()                                      // in settle, per revision/viewport
s.draw_unicode_boxes(b, row, a, line, x0, y, row_h, cell, mut v)
s.draw_unicode_boxes_wrapped(b, layout, text, r, row, y, row_h, cell, gut, mut v)
s.unicode_options() -> aorta.unicodehl.Options
s.unicode_trusted() -> bool                           // workspace-trust hook, true today
s.unicode_banner() -> Option<aorta.unicodehl.Banner> // when a banner host exists
s.unicode_hover(line, at, in_comment, in_string) -> Option<aorta.unicodehl.HoverText>
```

### Still for the manager / other owners

- Workspace trust: connect `App.unicode_trusted()` to `mods/trust`.
- Editor banner/hover hosts: use the marked hooks and the helper functions above.
- Folding: no fold state exists on `main` yet; pass the visible rows when it lands.
- Theme overrides: `Palette` does not carry `editorUnicodeHighlight.*` / `editorWarning.*` colours
  yet; `box_colors_over` is ready for them and the current dark/light defaults match VS Code's
  default themes.
- `ShowExcludeOptions` quick-pick entries and settings writes are not built; labels, commands,
  setting keys and the argument JSON are provided.

## Tests

```
$env:AORTA_GATE='2'
$env:AORTA_BLOOD_HOME='<repo>\.tools'
tools\hb.ps1 -Lane unicodehl check mods/unicodehl
tools\hb.ps1 -Lane unicodehl test mods/unicodehl --engine native
```

Tests translated from `editor/test/common/services/unicodeTextModelHighlighter.test.ts`:
`computeUnicodeHighlights (#168068)`, `matches whole code points when highlighting non-basic ASCII
(#269591)` (the lone-surrogate sixth line is U+FFFD in Blood, same UTF-16 columns and counts),
`matches supplementary ambiguous characters once in the candidate scan`. From
`base/test/common/strings.test.ts`: `isBasicASCII`, `containsAmbiguousCharacter`,
`containsInvisibleCharacter`. Additional tests cover the tables (counts, locales, intersection,
`notAmbiguousInLocales`), word/locale rules, ASCII controls, the 1000 cap, line splitting, all
settings and Restricted Mode, decoration visibility, hover text/markdown/command URI, banner
messages/labels/action, box colours and overrides, UTF-16 helpers, the visible-line cache, and a
~10 MB performance test.

Measured in the native **debug** test build on this machine (10,000,012 bytes, 147,059 lines,
native test `native`: `--dev` default, not release):

| Operation | Time |
|---|---|
| Visible update after a revision change (50 rows, typing simulation) | ~21–23 µs per revision |
| Scrolling one row at the same revision (50-row viewport) | ~6–7 µs per frame |
| Redrawing the same viewport at the same revision (0 line scans) | ~6–7 µs per frame |
| Whole-document banner probe of 10 MB ASCII, first time | ~67–83 ms (once per revision, debounced) |
| Same probe, same revision (cached) | ~1 µs |

The visible path never scans the file: a frame touches only the ~50 visible rows (~3 KB), and
each row is scanned at most once per revision. The banner probe is the only full-file pass; it
stops at the 1001st highlight and is cached per revision, so the app should call it after the
250 ms idle delay (not while typing or scrolling).

## Known gaps / differences

- Workspace trust is not connected yet: `App.unicode_trusted()` returns `true` today, so the
  committed app is in the trusted state and shows no boxes on the reference hessian lines. The
  Restricted Mode screenshot was taken from a temporary build with that one hook returning `false`;
  the workspace-trust agent replaces the hook body later.
- No editor banner or hover host exists in `app/` yet; the helper functions and marked hooks are in
  place (see above). The Restricted Mode banner itself and the status-bar item belong to the
  workspace-trust/chrome owners.
- Folding does not exist on `main` yet; there is no hidden-area state to respect. The box code
  works from the visible rows the editor gives it, so a fold layout can skip folded rows without
  changes to the cache.
- Theme colour overrides for `editorUnicodeHighlight.*` / `editorWarning.*` are not carried in
  `aorta.themes.Palette` yet; `box_colors_over` accepts them and the defaults match VS Code's
  built-in dark/light themes.
- The hover's `ShowExcludeOptions` quick-pick options (allow locale, exclude character, disable in
  comments/strings, disable kind) are not built into a ready-made option list; the command URI JSON
  and all label/command/setting constants are provided. Any option list would need the settings
  writer from the app.
- `getWordAtText`'s 150 ms time-budget bailout on pathological lines is not reproduced; the word
  context is the exact maximal separator-free run around the character. Lines are split on CRLF,
  LF and CR like the text model; lone UTF-16 surrogates cannot exist in a Blood `str`.
- The upstream `ViewportUnicodeHighlighter` count-accumulation bug (`total += total`, which zeroes
  visible counts) is not copied; this port counts visible lines correctly. Counts are 64-bit.
- `Probe` scans the whole document once per revision. A 10 MB ASCII file costs ~70–80 ms in the
  debug build; it is meant to run after the 250 ms idle delay, never per keystroke or frame.
- Decoration stickiness/remapping during the module's 250 ms decoration debounce is not needed by
  this app wiring because ranges are recomputed in `settle` on the revision that draws.
- Image/overview-ruler and minimap marks for Unicode highlights are not drawn (upstream sets
  `overviewRuler: null` and `minimap: null` for this decoration anyway).
