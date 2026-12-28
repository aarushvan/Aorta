# aorta.suggest

VS Code 1.151.0's suggestions popup (IntelliSense list), translated to Blood: the fuzzy
scorer, the completion model (filter / score / sort, incremental refilter, snippet order,
locality bonus), suggest memory, the controller/model state machine (typing, trigger
characters, Ctrl+Space, refilter, freeze, reopenOnDelete, keys, commit characters,
acceptance), and the widget (rows, real codicons, highlighted matches, detail text,
documentation box, above/below placement, scrolling, size limits, Dark 2026 / Light 2026
colours).

Upstream files covered: `src/vs/base/common/filters.ts` (the `fuzzyScore` scorer),
`src/vs/editor/contrib/suggest/browser/{completionModel,suggest,suggestModel,
suggestController,suggestCommitCharacters,suggestMemory,suggestWidget,suggestWidgetRenderer,
suggestWidgetDetails,wordDistance}.ts`, `media/suggest.css`, and the drawing of
RSCode v1.151.0.5 `native/crates/app/src/workbench/suggest_widget.rs` (Translated and
modified from RSCode, (c) 2026 Artur Rok, Apache-2.0) for layout, rows and the documentation
box. Copyright (c) Microsoft Corporation. MIT License for the VS Code parts.

## Files

- `filters.blood` - port of `filters.ts` `fuzzyScore`, `fuzzyScoreGracefulAggressive`,
  `anyScore`, `createMatches`, `FuzzyScoreOptions` with reusable `Tables` scratch space.
  Numeric-only `score_num` / `graceful_num` / `model_num` compute the exact same scores
  without allocating match-position lists; `unicode_lower` folds ASCII, Latin-1, Latin
  Extended-A, Greek and Cyrillic while keeping UTF-8 byte lengths. Text is walked as UTF-8
  bytes; match positions are byte offsets.
- `model.blood` - `Item` (server ranges, `extra_edits`, `lazy_docs`, commit/trigger
  characters), `SourceItem`/`TextChange` and `lsp_kind_icon`, validation/range rules of
  `CompletionItem`, `CompletionModel` (raw items kept once; filtered list is an index list
  with compact score/distance/order sort keys; numeric scoring per refilter; positions and
  row texts built only for drawn rows via `prepare_rows`/`row_item`; incremental refilter
  when only typing more; generation counter; provider buckets, incomplete providers, max
  label length, snippet top/bottom/inline comparator, sortText/label/kind provider sort),
  line word helpers (`word_at_position`, `word_until_position`, `is_number_word`;
  scalar-aware so emoji are separators), and `WordDistance`.
- `memory.blood` - `NoMemory` ("first"), `LRUMemory` ("recentlyUsed", 300 entries,
  JavaScript `substr` line-suffix whitespace rule), `PrefixMemory`
  ("recentlyUsedByPrefix", exact prefix then longest stored prefix), the `SuggestMemory`
  strategy switch, and `memory_to_text` / `memory_from_text` persistence used by the app.
- `source_tests.blood` - Unicode/emoji tests, source item ranges/extras/docs/lazy
  resolve/commit/trigger characters, insert vs replace ranges, LSP kind map and memory
  persistence round-trip.
- `controller.blood` - `Session` (the model + controller): `should_auto_trigger`,
  `LineInfo`, `Step` (`on_edit` answers trigger / refilter / cancel / idle),
  `begin_trigger` returns a request id and `complete_request` drops stale ids (late
  answers for an old position), freeze for manual triggers, incomplete provider retrigger,
  trigger characters, commit characters, selection keys (wrap, page, first/last, wheel,
  ensure_visible), details toggle, acceptance with insert/replace range math, and
  `Insertion` with snippet flag, absolute server ranges, extra edits and lazy-resolve ids;
  `complete_source_request`/`source_to_item`, `add_trigger_characters`,
  `apply_resolved_docs`, `take_resolve_request`.
- `view.blood` - `Look` (`look_dark_2026`, `look_light_2026`, `look_high_contrast`,
  `look_for`), `focus_highlight_default`, `Metrics`, `place`, `visible_start`,
  `place_details`, and `suggest_view` drawing only visible rows (16px codicon at x=2, label at x=22,
  detail at the right at 85% font size, matched letters in the highlight colour and bold,
  the 2026 theme's own selected/hover/focus alpha colours (blended by the renderer in gamma
  sRGB),
  deprecated opacity 0.66 + strike line, focused row background + 1px focus outline,
  hover overlay, click to accept), message rows (`Loading...`, `No suggestions.`),
  optional status bar, wheel scrolling, and the documentation box (east, else west, else
  below/above).
- `bench.blood` - key-press-to-updated-list timing with 5,000 entries.

## State placement

Everything is plain owned data (`str`, `Vec`, numbers, enums; no channels, windows,
processes or linear handles), so `Session` fits in the app's `S` type of
`ui.app.Runner.next` (`std.Storable`). The app keeps one `Session` (as `s.sug`) and
`CompletionModel` scratch tables live in the model and are reused across refilters.

## App calls (already wired in `app/suggest.blood`)

- Startup: `app/package.blood` has `Dep { name: "aorta.suggest", caps: [.Env, .Fs] }`
  (the module uses `aorta.icons` for real codicons); `app/state.blood` keeps
  `sug: aorta.suggest.Session` and `sug_buffer`. No exit work.
- Keys/typing: `s.suggest_before_type(text)` (commit characters), `s.suggest_after_edit(lo,
  removed, inserted)` (snippet session sync, controller `on_edit`, refilter or request),
  `s.suggest_key(key, mods)` (Up/Down/PageUp/PageDown/Enter/Tab/Escape, snippet Tab/Escape),
  `s.suggest_show()` (Ctrl+Space / Trigger Suggest; toggles the documentation box while
  open), `s.suggest_hide()`, `s.suggest_settle()`.
- Messages: `Msg.Suggest { m }` -> `s.suggest_msg(m, cmds)` (row click, wheel, accept,
  cancel).
- Each frame: `draw_suggest(s, mut v)` last inside the overlay stack (app/view.blood).
- Sources: `suggest_gather` builds `SourceItem`s from the old LSP slot, local words, scoped
  and plain snippets, keywords; every source delivers through the one function
  **`App.suggest_deliver_source(req, base, line, rel, language, items)`** (stale request ids
  are dropped by `complete_request`; trigger characters carried by items are registered for
  the app). `source_items_from_lsp` adapts `mods/lsp.Item` (kind icon, edit range, extra
  edits, docs, filter/sort) to `SourceItem`.
- Local words come from the one replaceable function **`App.suggest_word_items(language)`**.
  Today it scans only the text window around the caret (`suggest_window`: at most 96 rows
  and 32 KiB; never the whole document); it is to be swapped for
  `App.document_words("")` from the editor's incremental word index when that lands in main
  (and re-asked on a later tick while `complete` is false). The old gather's
  `Completion.refresh`/full-document index is no longer called per key.
- Snippet insertion goes through the one replaceable function
  **`App.suggest_commit_snippet(start_off, end_off, body, trailing)`**; replace its body when
  `mods/snippet`'s session API is ready. Plain items with `additionalTextEdits` build one
  new text (`suggest_apply_multi`) and apply it with one `Buffer.become_text` splice, so the
  main edit and extras share one undo step.
- Lazy documentation: `App.suggest_take_resolve()` returns the focused item's resolve id
  once, `App.suggest_resolve_docs(id, docs)` fills the item's documentation and clears
  `lazy_docs`; server commit characters and trigger characters are carried through
  `SourceItem`/`Item`.
- Suggest memory is saved to `suggest-memory.txt` under the session/data folder on accept
  (`memory_to_text`/`memory_from_text`) and reloaded on the first request after restart
  (`App.suggest_load_memory`), restoring LRU and prefix entries and the strategy name.
- `suggest_mirror` copies up to 128 visible rows back to `s.comp` so the older completion
  tests keep reading it. Typing never reads the sources while a list is open: only
  `Step.Trigger` calls `suggest_gather`; every other edit refilters the open model.

## Test command and output

```
Aorta\tools\hb.ps1 -Lane sugdev -Mods suggest,icons check mods/suggest
ok: check

Aorta\tools\hb.ps1 -Lane sugdev -Mods suggest,icons test mods/suggest --engine native
ok listed=0 picked=61 executed=61 passed=61 failed=0 skipped=0 refused=0
```

App:

```
Aorta\tools\hb.ps1 -Lane suggest_app check app
ok: check

Aorta\tools\hb.ps1 -Lane suggest_app test app --engine native
ok listed=0 picked=284 executed=284 passed=284 failed=0 skipped=0 refused=0
```

Timing with 5,000 entries (`bench.blood`, release build:
`tools\hb.ps1 -Lane sugbench -Mods suggest,icons build aorta.suggest.bench.main --release -o .blood\suggest-bench-release.exe`):
the bench calls `std.perf.now_ns()` around one key press's controller/model work (opening key:
`on_edit` + `begin_trigger` + `complete_request` with 5,000 items prepared before the timer;
next keys: `on_edit` + model refilter + `len()`), 30 presses each. Before the round-2
refactor (release, round-1 bench where the opening key also cloned the 5,000 items inside
the timer):

| 5,000 entries, release | opening mean / p95 | next key mean / p95 | narrowing mean / p95 |
| --- | --- | --- | --- |
| before (round-1 code) | 12,082 / 15,317 us | 11,419 / 13,393 us | 11,368 / 13,556 us |
| after (index model, numeric scoring, lazy rows) | 1,244 / 1,332 us | 831 / 925 us | 828 / 868 us |

The after bench's opening key includes model construction, filter/score/sort of 5,000 keys
and preparing the 12 visible rows; creating/gathering source items is outside this module's
bench. A 1 MB-file gathering measurement (in the app test build) compared the old
full-document `aorta.complete.analyze` scan (median 156,586 us) with the around-caret word
source (`suggest_window` + `suggest_word_items`, median 956 us, p95 1,124 us); the suggest
path no longer scans the whole document.

## Upstream tests

Ported and passing (see `completion_model_tests.blood`, `memory_tests.blood`,
`word_distance_tests.blood`, `suggest_tests.blood`, `controller_tests.blood`,
`widget_tests.blood`):

- `completionModel.test.ts` - all 13 tests. `filtering - cached` checks the model
  generation counter and cached list (Blood values are cloned, so reference equality is
  not observable) and `Completion item sorting broken ... #153026` checks the provider
  comparator order directly.
- `suggestMemory.test.ts` - all 7 tests.
- `wordDistance.test.ts` - the locality bonus test (single test in the file).
- `suggest.test.ts` - the four snippet sort tests, `#97650` range validation, and the
  "only from" provider filtering is represented by the provider-id buckets in
  `CompletionModel` (not a separate UI test).
- `suggestWidgetColors.test.ts` - both tests: high contrast inversion and the focused
  highlight default (`ifDefinedThenElse` rule via `focus_highlight_default`);
  instead of the DOM color registry, the Dark 2026 / Light 2026 colour values are
  asserted directly.
- `suggestModel.test.ts` - `Context - shouldAutoTrigger` (except embedded tokenization),
  `events - cancel/trigger`, `events - suggest/empty`, `trigger - on type`, `#17400`
  keep filtering after space, `#29353 [1/2]` and `[2/2]` manual freeze/cancel,
  `#21484` trigger character forces a new session, `Trigger character is provided in
  suggest context`, `#28400 (1/2)` and `(2/2)`, incomplete retrigger, `#35269`
  replaced-character refilter, `#36491` Backspace does not cancel, and
  `reopenOnDelete` bring-back / no-bring-back after Escape.
- `suggestController.test.ts` - the non-DOM behaviour that applies: Tab/Enter/Escape and
  arrow/page selection, commit characters (`onWillType` before the typed character),
  memory recall on accept, snippet insertion flag, and the acceptance range math.
- `suggestWidget.test.ts` - the DOM auxiliary-window ownership test does not apply to a
  native widget; replaced by headless `ui.Scene` tests for panel/row geometry, real
  codicon drawing, details box placement, scrolling and size limits.

Left out, with reasons:

- `suggestInlineCompletions.test.ts` - AI inline completions (left out by the brief).
- `suggestModel.test.ts`: tests that need multiple registered providers and their registry
  groups (call counting/reuse across providers, `#39893` additionalTextEdits command
  execution, embedded-language tokenization at `a<xx>a<x>`, provider-change events,
  inline-completion waits `offWhenInlineCompletions`, `#167242` cross-scheme provider
  ordering, `#127815` and `#169390` multi-provider counting, suggest filter kinds/deprecated
  settings, telemetry/logging) are not ported: the app keeps one data source
  (`mods/complete`) instead of VS Code's provider registry and tokenization service.
- `suggestController.test.ts`: `postfix completion reports incorrect position #86984`,
  the async `additionalTextEdits` resolve conflict tests (`resolve additionalTextEdits
  async when needed`, `#143888`, `#177591`), `#161883` hidden item selection and `#71795`
  fast typing with async providers need the live LSP resolve pipeline and DOM event queue;
  the app now carries `additionalTextEdits` and applies them synchronously in one undo
  step, and has the lazy-docs resolve hooks (`suggest_take_resolve`/`suggest_resolve_docs`).
- `suggestWidget.test.ts`: `measures suggestions in an auxiliary window` (DOM iframe
  ownership has no native counterpart).
- `suggestWidgetColors.test.ts`: the registry-level introspection parts are replaced by
  direct equality checks of the two 2026 theme looks; the `ifDefinedThenElse` rule itself is
  ported and tested.

## Known gaps / differences

- Columns and match positions are UTF-8 byte based; VS Code uses UTF-16 code units.
  Word boundaries are scalar-aware (emoji and symbols are separators, so an emoji before the
  caret does not become part of the replacement range) and `unicode_lower` folds ASCII,
  Latin-1, Latin Extended-A, Greek and Cyrillic; full Unicode case tables and non-ASCII
  camel-case/word-separator heuristics are not ported. The fuzzy scorer still walks bytes
  (non-ASCII characters count by UTF-8 bytes, not UTF-16 units).
- The provider registry, tokenization-based `quickSuggestions` for comments/strings,
  inline completions, async `additionalTextEdits` resolve conflicts, `suggest.preview`,
  `suggest.selectionMode`, and alternatives (`Shift+Enter` cycling the previous suggestion)
  are not ported.
- LSP support lives in `SourceItem`/`Item` and `App.suggest_deliver_source`; the live
  language-server branch (`t3/finish-language-server-features`) is not merged, so no running
  server calls the delivery function yet. `source_items_from_lsp` adapts today's
  `aorta.lsp.Item` fields (kind icon, edit range, extra edits, docs, filter/sort);
  commit characters, trigger characters and lazy resolve are carried by `SourceItem` for a
  server adapter to fill.
- Snippet expansion goes through `App.suggest_commit_snippet`; its body still uses
  `mods/complete.expand`/`Commit` until `mods/snippet`'s session API replaces that one
  function. Snippet items with `additionalTextEdits` currently ignore the extras (plain
  items apply them in one undo step).
- The local word source (`App.suggest_word_items`) scans a bounded 96-row/32 KiB window
  around the caret as the stand-in for `App.document_words("")`; the incremental editor word
  index is not merged into main yet. Words outside that window are therefore not suggested
  by the local source until the swap.
- `WordDistance` approximates the bracket selection-range provider with `{ [ (` pairs and
  no leading-block ranges; block distance uses the inner/outer bracket ranges.
- `suggest.filterGraceful` permutations and `matchOnWordStartOnly` follow the source
  defaults. `editor.suggestSelection` memory (LRU and prefix entries plus strategy name) is
  saved to `suggest-memory.txt` under the app data/session folder and reloaded on restart;
  the app still configures the strategy from the restored memory instead of a settings UI.
- Base trigger characters are `.` and `:`; trigger characters delivered by server/source
  items are registered in `suggest_server_triggers` and merged into the controller config.
- 2026 Dark/Light selected, hover and focus-outline colours use the theme''s own alpha
  values (`#FFFFFF26` dark selected, `#00000025` light selected, `#FFFFFF14` hover,
  `#3994BCB3` focus outline); the Windows renderer now blends in gamma sRGB, so the
  selected row reads `#414243` (dark) / `#D6D6D8` (light) over the widget backgrounds.
  Focused highlighted letters are `#48A0C7` (dark) / `#0069CC` (light) and selected
  text/icon colours match the themes.
- `Smoke-Suggest.ps1` uses a small test-only hook (`AORTA_SUGGEST_SMOKE_ITEMS`, a TSV of
  source items) to exercise server `additionalTextEdits` and docs through the real UI.
