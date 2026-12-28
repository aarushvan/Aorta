# aorta.findbox

VS Code 1.151.0's floating find/replace widget, ported to Blood from the real source:
`findState.ts`, `replacePattern.ts`, `findDecorations.ts`, `findModel.ts`,
`replaceAllCommand.ts`, `findController.ts`, `findWidget.ts`, `findWidget.css`,
`findWidgetSearchHistory.ts`, `replaceWidgetHistory.ts`, the `findinput` widgets
(`findInput.ts`, `findInputToggles.ts`, `replaceInput.ts`, `findInput.css`), the toggle and
input-box CSS, `findOptionsWidget.ts`, `textModelSearch.ts` (`isMultilineRegexSource`), and the
2026 dark/light theme colour keys. Matching reuses `aorta.regexfind` (line-oriented queries),
`pkg/regex` (multi-line queries) and Preserve Case reuses `aorta.search.preserve_case`.
Icons are the real codicon font through `aorta.icons`. Licence: see `THIRD-PARTY-NOTICES.md`
(MIT, Copyright (c) Microsoft Corporation).

The widget is wired into the app: `app/findbox_hooks.blood` holds the glue and
`APP-HOOKS.md` lists every hook line in the other app files.

## Files

| File | Ported from | Contents |
|---|---|---|
| `replace_pattern.blood` | `replacePattern.ts` | `ReplacePiece`, `ReplacePattern`, `parse_replace_string`, `build_replace_string`: `\n \t \\ \u \U \l \L $$ $& $0 $n` (1..99), JavaScript-style substitution, Preserve Case per match |
| `find_state.blood` | `findState.ts` | `Span`, `FindReplaceState`, `Change`, `StateEvent`, `change`, `change_match_info`, `can_navigate_back/forward`, option overrides, `loop_back`, `search_scope` |
| `find_decorations.blood` | `findDecorations.ts` | `FindDecorations` (ordered matches, current match, scopes, start position, match before/after position) and `marks` (overview ruler data, approximate bands above 1000 matches) |
| `find_model.blood` | `findModel.ts`, `replaceAllCommand.ts` | `FindModel`: selection mirror, `research`, `move_to_next/prev/match`, `replace`, `replace_all`, `select_all_matches`, `content_changed`, `cursor_moved`, bounded `advance`/`tick`, `Effect`s (`Reveal`, `Replace`, `ReplaceText`, `SelectAll`), sliced `AllJob` for large Replace All / Select All Matches |
| `find_multiline.blood` | `textModelSearch.ts` | `is_multiline_regex_source`, `query_multiline`, `compile_ml`, `MlState`/`ml_step`/`ml_find_all`/`ml_find_next`: whole-text windowed matcher on `pkg/regex` with `(?m)` for literal LF/literal newline queries and regex `\n`/`\r`/`\W`, CRLF-normalised |
| `findbox.blood` | `findController.ts`, history classes | `FindBox` (the one value in `App`), `open_find`, `open_replace`, `find_with_selection`, `match_action`, toggles, `act(Act)` with `Focus`/`Resize`/`ResizeToggle`/`OptionsHover`, `Target`, resize/options-hint state, history Up/Down, `tick`, `editor_changed`, `editor_selection`, `marks`, `options_visible`, `is_replacing` |
| `find_widget.blood` | `findWidget.ts`, `findWidget.css`, `findOptionsWidget.ts`, findinput widgets + CSS, `2026-dark.json`, `2026-light.json` | `Look` (`dark_2026` = `Look{}`, `light_2026`, `aorta` palette mapping), `metrics`/`metrics_in` (419px width, 34/62px heights, minimap-aware right/top offsets, reduced/narrow/collapsed, user resize), `findbox_view`/`findbox_view_in`, `findbox_options_view`, `count_text`, enable rules, `key_action`, accessible names + hover tooltips with shortcuts, custom Tab order (`Act.Focus`), resize sash drag + double-click, codicon icons on `aorta.icons.FACE_CODICON` |
| `demo.blood` | - | `aorta.findbox.demo.main` and the tested reference app hooks (`demo_update`, `demo_effects`, `demo_draw`); pieces `replace`, `find`, `regex`, `preserve`, `nomatch`, `selection`, `options`, `--size WxH`, `--shot out.png`, `--assets dir` |
| `findbox_tests.blood`, `find_multiline.blood`, `view_tests.blood` | upstream tests (see below) + own | 41 logic/controller/model/multi-line tests + 15 headless `ui.Scene` view/hook tests (56 total) |
| `APP-HOOKS.md` | - | the hooks in `app/` (implemented in `app/findbox_hooks.blood` and small marked lines elsewhere) |

## What works

- **Floating widget at the editor's top right** (`findbox_view_in`): 419px wide at `top: 4px`
  and `right: 28px + minimapWidth` from the editor pane, 34px find row / 62px with the replace
  row, 8px radius, `.find-part` starts 26px in, 216px inputs with the three toggles
  `Aa ab .*` / `AB` inside the same bordered box, count `x of N`, previous/next, Find in
  Selection, close, Replace and Replace All. Width classes from `_tryUpdateWidgetWidth`
  (reduced, narrow, collapsed); the sash on the left edge drags to a custom width and
  double-click toggles between the 419px default and filling the editor width.
- **Themes**: exact VS Code 1.151.0 `2026-dark` (`Look {}` / `Look.dark_2026()`) and
  `2026-light` (`Look.light_2026()`: widget `#FAFAFD`, border `#E4E5E6`, input `#FFFFFF`,
  focus `#0069CC`, match `#0069CC1A`, current `#0069CC40`, no shadow). Other palettes map
  their surfaces onto the widget (`App.findbox_look`).
- **Real icons and tooltips**: close, previous/next, Find in Selection, Replace, Replace All,
  toggles and the expand chevron are codicon glyphs (`codicon.ttf`); each control's accessible
  name is the upstream tooltip with shortcut ("Match Case (Alt+C)", "Use Regular Expression
  (Alt+R)", "Find in Selection (Alt+L)", "Replace All (Ctrl+Alt+Enter)", "Close (Escape)", ...)
  and hovering shows that tooltip.
- **Closed-box options hint** (`findbox_options_view`): toggling Alt+C/W/R/P with the widget
  closed shows the three find-input toggles in a small `FindOptionsWidget` at `top: 10px` on the
  editor's top right for `OPTIONS_HINT_MS` (2 s); hovering pauses the timer. The app arms and
  expires the timer in `App.findbox_pump`.
- **State machine**: `FindReplaceState` with change events, option overrides, `search_scope`,
  `matches_position/count`, `current_match`, `loop`; research with scope line expansion,
  current-match selection rules, wrap/no-wrap navigation, `^`/`$` line stops, empty-match
  stuck-position skip, `MATCHES_LIMIT` (19999) cap with `+` count and `?` position, Replace one,
  Replace All, Select All Matches keeping the existing selection primary.
- **Replace patterns**: `parseReplaceString` port with all edge cases (`\t \n \\ \u \U \l \L
  $$ $& $0 $01 $1 $99 $100`, trailing `\`/`$`, unknown escapes verbatim), dynamic vs static
  patterns, case modifiers, JS-style `$nn` fallback, optional groups as empty strings,
  `hasReplacementPatterns`, Preserve Case via `aorta.search.preserve_case`.
- **Multi-line queries**: literal newlines/CRLF and regex sources containing `\n`, `\r` or `\W`
  use the whole-text windowed matcher (`find_multiline.blood`, 64 KiB windows, 8 KiB overlap,
  `(?m)`, LF-normalised literal newlines so `one\ntwo` matches CRLF too). Single-line queries
  stay on the fast `aorta.regexfind` line scanner.
- **Controller**: `open_find` (Ctrl+F) seeds a single-line selection or word under the cursor
  (regex-escaping when regex mode is on), `open_replace` (Ctrl+H) forces the replace row and
  picks focus by the upstream rule, F3 / Shift+F3 / Ctrl+F3 / Ctrl+Shift+F3, Alt+Enter Select
  All Matches (several cursors in the app), Escape closes leaving the match selected.
- **History**: `aorta.findhistory` MRU (limit 100) with Up/Down in either input, draft
  restoration and flag recall; recording follows the upstream `updateHistory` rule.
- **Bounded work on big files**: texts up to `SYNC_SCAN_BYTES` (256 KiB) are researched
  synchronously. Larger texts start a scan job and return immediately; `tick`/`advance` runs at
  most `TICK_NS` (3 ms) plus one regexfind step (or one multi-line window) per call, and the app
  pumps it from the frame loop with a 4 ms wake-up. Retyping restarts the job, so typing in a
  20 MB file never waits for the file. Replace All / Select All Matches above 256 KiB (or past
  `MATCHES_LIMIT`) run as a sliced `AllJob`, emitting one `ReplaceText` (one undo step through
  `Buffer.become_text`) or one `SelectAll` effect when finished, so the window never freezes.
- **Marks**: `aorta.findbox.marks` (port of `FindDecorations.marks`: exact spans up to 1000
  matches, then upstream approximate bands plus the current match) feeds both the overview
  ruler and the minimap in `app/editor_map.blood`'s `ruler_marks` via the
  `App.findbox_ruler_marks` hook.
- **Tabs and focus**: the upstream custom Tab ring — Find input → Replace input → Match Case →
  Whole Word → Regex → Preserve Case → Previous → Next → Selection → Close → Replace →
  Replace All → Toggle Replace → Find (disabled controls skipped, Shift+Tab reverses), Escape
  from a toggle back to its input, Left/Right across the find toggles. `Act.Focus(Target)`
  reports targets; the app focuses the matching widget id.
- **Demo**: `aorta.findbox.demo.main` draws the stand-in editor window and the real widget;
  pieces `replace`, `find`, `regex`, `preserve`, `nomatch`, `selection`, `options` (F7..F13 or
  the positional piece argument), `--size WxH`, `--shot out.png`, `--assets dir`.

## State and `std.Storable`

`FindBox` holds `FindReplaceState`, `FindModel` (decorations, bounded scan/all jobs, selection
mirror, effects), the validation message, selection/position mirror, focus target, resize and
options-hint state, and the `aorta.findhistory.FindHistory`. All of it is plain owned data
and satisfies `std.Storable` (checked in the first test), so it lives directly in `App`. There
are no linear handles, tasks, windows or files: nothing has to live outside `S` and there is
nothing to close or release on exit.

## Calls the app makes (summary; exact glue in `APP-HOOKS.md`)

| When | Call |
|---|---|
| Ctrl+F / Ctrl+H | `App.findbox_open(replace, mut cmds)` → `open_find` / `open_replace` with the cached full text; applies effects; focuses `query_id` / `replace_id` |
| widget message `.Findbox { act }` | `App.findbox_act(move act, mut cmds)` → `s.findbox.act(move act, text)`; drains effects; handles `focus_target`, refocuses or returns focus to the editor |
| drain effects | `.Reveal(span)` → select + reveal; `.Replace { edits, count }` → `apply_edits` + `become_text` (one undo step); `.ReplaceText { text, count }` → `become_text` (one undo step); `.SelectAll(spans)` → `aorta.cursors` multi-selection with the first span primary |
| F3 / Shift+F3 | `App.findbox_step(back)` → `next_match_action` / `prev_match_action` (F3 while closed starts the stored query with no focus change) |
| Ctrl+F3 / Ctrl+Shift+F3 | `App.findbox_next_selection(back)`: next/previous match of the selection or word under the caret without opening the widget |
| every frame while scanning | `App.findbox_pump(now_ms)` → `tick` once + wake in 4 ms; also arms/expires the options hint |
| editor text / cursor changed outside | `App.findbox_sync()` from `settle()` → `editor_changed` / `editor_selection` |
| drawing | overlay: `findbox_view_in` (open) or `findbox_options_view` (closed hint); highlights: `findbox_row_spans`, `findbox_cur_index`, `findbox_scope_spans`, `findbox_draw_row`; ruler/minimap marks: `findbox_ruler_marks` → `aorta.findbox.marks` |
| Escape / Close | `App.findbox_escape` / `Act.Close`: hide, clear scope, keep the current match selected, clear the status notice, focus the editor |

`findbox_view_in` must be called in the root stack after the editor; `query_id(ui.key("root"))`
and `replace_id(ui.key("root"))` name the focused fields (`root.findbox.center.line.panel.
content.find.findfield.query` and `...content.replace.replacefield.swap`).

## Demo, screenshots and tests

```powershell
tools\hb.ps1 -Lane findbox -Mods icons,regexfind,findhistory,search check mods/findbox
tools\hb.ps1 -Lane findbox -Mods icons,regexfind,findhistory,search test mods/findbox --engine native
tools\hb.ps1 -Lane findbox -Mods icons,regexfind,findhistory,search build aorta.findbox.demo --dev -o .blood/findbox.exe
.blood\findbox.exe [piece] [--size 1120x720] [--shot out.png] [--assets mods/icons/assets]
```

`-Mods icons,regexfind,findhistory,search` supplies the four modules `aorta.findbox` reuses
(`aorta.icons` for the codicon font; `aorta.search` for Preserve Case).

Screenshots (committed in `mods/findbox/screenshots/`): `findbox-replace.png`,
`findbox-find.png`, `findbox-regex.png`, `findbox-preserve.png`, `findbox-selection.png`,
`findbox-nomatch.png`. `replace` (Ctrl+H + `step`, replace row, `1 of 12`, current + match
highlights, blue marks beside the scrollbar), `find` (collapsed 34px row seeded from the
selected word), `regex` (`s(tep)` → `$1`, regex toggle active, replace input focused),
`preserve` (`step` → `phase` with Preserve Case), `nomatch` (red `No results`), `selection`
(multi-line selection auto-enables Find in Selection, scope bands, `1 of 7`).

Test output (real; see the final report for the exact run):

```text
ok: check
ok listed=0 picked=56 executed=44 passed=56 failed=0 skipped=0 refused=0 cached=12
```

### Upstream tests ported

- `replacePattern.test.ts` - all 8 tests: parse replace string (28 cases), case modifiers,
  JavaScript semantics, complete-match and sub-string replacements, issue #19740, Preserve
  Case table (both through `buildReplaceString(target, true)` and static values).
- `find.test.ts` - `getSelectionSearchString` at a position, with selections, with a
  multi-line selection; the "large match sets" rule is covered by the `marks` test instead of
  decoration class names.
- `findModel.test.ts` - `incremental find from beginning of file` (first steps and
  matchCase), `removes its decorations`, `updates matchesCount`, `next`/`prev` wrap,
  `next/prev with no matches`, loop on/off (issue #3516), `^`/`$` line stops, single-line
  scope, multi-line scope expansion, multi-selection overlap, `replace hello` (whole-word
  flow), `replaceAll hello`, two spaces → one space and `\t\n`, capture groups + Preserve
  Case, optional group, empty replacement, `selectAllMatches` primary selection,
  issue #288515 (>1000 matches index), `MATCHES_LIMIT` cap and navigation past it.
- `findWidget` / `findOptionsWidget` / `findInput` rules: metrics and width classes, count
  text and enable rules, key mapping, tabs/focus order, tooltips, sash resize, closed-box
  options hint.
- Own tests: bounded 10 MB scan (returns immediately, several slices, all 400 matches, marks),
  retyping cancels the old scan, open/close/reopen while revealed, seeding and focus, regex
  seed escaping, toggle Search Scope, F3 matching, history Up/Down with drafts, marks exact
  and approximate bands, multi-line literal/CRLF/regex match/step/replace, sliced Replace All
  and Select All past 36000 matches (above `MATCHES_LIMIT`), resize/options-hint state, and
  headless `ui.Scene` tests that drive the demo through real typing, keys, Tab ring, button
  activation, sash drag/double-click, options hint and clicks.

### Upstream tests not ported (left)

From `findModel.test.ts`: `find model reacts to position change`, `find model next stays in
scope`, `multi-selection find model next stays in scope` (non-overlapping; overlap is ported),
`find model prev stays in scope`, `find model next/prev respects cursor position`, `find $`,
`find next ^$`, `find .*`, `find next ^.*$`, `find prev ^.*$`, `find prev ^$`, `replace bla`,
`replaceAll bla`, `replaceAll bla with \t\n` (the `\t\n` template is covered inside the two-space
test), `issue #3516 replace all moves page/cursor/focus/scroll`, `listens to model content
changes`, `replace when search string has look ahed regex` (5 tests), `issue #32522 replaceAll
with ^ on more than 1000 matches`. `findController.test.ts` is not ported at all: it needs the
Monaco editor test harness and storage service; the controller rules it covers in pure form
(seeding, focus decision, autoFindInSelection, query persistence is storage only) are covered
by our own `open_*` tests. `find.test.ts`'s large-match-set decoration test is replaced by the
`marks` test.

## Known gaps and differences

- **Matching engine**: single-line queries come from `aorta.regexfind` (line-oriented; lines
  longer than `SCAN_LONG_LINE` (256 KiB) are skipped and counted in `long_lines`). Multi-line
  queries run on `pkg/regex` over 64 KiB windows with 8 KiB overlap, so a match longer than the
  overlap past its start line region is not found; JS regex syntax not supported by `pkg/regex`
  (and some Unicode `u` flag details) is refused as invalid. `wholeWord` uses the regex word
  boundary instead of the configurable `editor.wordSeparators` list.
- **Large files**: research on texts over 256 KiB finishes asynchronously. Until then the
  previous count/matches remain displayed and the new selection waits; there is no internal
  240 ms `RESEARCH_DELAY` timer and no partial count display. Replace All / Select All Matches
  above 256 KiB run in 3 ms slices from the frame loop; Replace All emits the whole new text
  as one splice (`Buffer.become_text`) instead of VS Code's `_largeReplaceAll` whole-string
  regex replace. On huge texts the selection reveal waits for the sliced job to finish.
- **Widget chrome left out**: the `addExtraSpaceOnTop` view zone (the widget overlays the text
  and the code does not shift), the separate validation message box below the input (an invalid
  regex turns the input border to the error colour and sets `FindBox.validation`), Up/Down
  between toggles (Left/Right cycle the find toggles; Escape returns to the input) and
  Ctrl+Down to focus the editor. The sash resizes when the drag is released rather than live
  during the drag.
- **History**: one shared `aorta.findhistory` MRU (term, replace, flags; limit 100) for both
  inputs rather than separate term-only and replacement-only workspace histories. Recalling an
  entry also restores its flags.
- **App integration choices**: find state is not persisted across restarts; the options hint
  timer is driven by the app frame loop (4 ms wake-ups, `OPTIONS_HINT_MS` 2 s, hover pauses);
  `App.findbox_look` uses exact 2026 dark/light only when `pal.name` is `Dark 2026` /
  `Light 2026` and maps every other palette's surfaces onto the widget.
