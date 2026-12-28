# aorta.search

Background file index (Quick Open), workspace text search, replacement preview and safe replacement.

The Search sidebar (`panel.blood`, `search_panel` / `search_toolbar`) is translated from RSCode
v1.151.0.5 `workbench/search_view.rs`, `search_actions.rs` and `search_model.rs` (Apache-2.0, see
`THIRD-PARTY-NOTICES.md`); sizes and colours follow VS Code 1.151.0 `searchview.css` and `searchView.ts`.
Replacement templates (`replace_pattern.blood`) are ported from VS Code 1.151.0
`services/search/common/replace.ts` and `base/common/search.ts` (MIT).

Icons: the app passes real codicon glyphs (`search_icons()` in `app/search.blood`, same code
points as `mods/icons` / @vscode/codicons) through the `Icons` struct; the panel draws them on the
registered codicon face (16). File rows use the codicon `symbol-file` outline for now; the real
Seti per-language file icons still need an app-side hook.

## Sidebar behaviour

- The replace row is visible by default (`showReplace` default true) and collapses from the chevron
  inside the search input's left edge. `Aa`, `ab`, `.*` toggles sit inside the input; the replace
  input carries the preserve-case `AB` toggle and a Replace All button.
- `...` (Toggle Search Details) shows `files to include` / `files to exclude`. Globs follow VS Code
  (`services/search/common/queryBuilder.ts`): `!` exceptions, `search.exclude` defaults
  (`node_modules`, VCS folders, ...) and `.gitignore`.
- Typing debounces searches: `search.searchOnTypeDebouncePeriod` = 300 ms, scaled 1x/5x/10x for
  regexes by the matchiness heuristic. The old engine search is cancelled on the next keystroke
  (`Engine.cancel`) and the new one runs from `Panel.tick(now_ns)`; Enter submits immediately.
- Up/Down in the search input walks its history with a draft (`history.blood` HistorySet); Enter
  records term, replace, include and exclude histories.
- Results group by file with count badges (hidden while a row shows its inline Replace/Dismiss
  actions on hover), `N results in M files - Open in editor`, VS Code's no-results wording, and no
  "Skipped ..." line. View as Tree groups by folder with collapse; Collapse All collapses/expands.
- Replacement preview is in place: the match is struck through on a removed-text chip and the
  replacement follows on an inserted-text chip. Editing the replacement or toggling Preserve Case
  refreshes every hit locally (`preview_finder` / `Finder.with_for`) without rescanning.
- Replace one / Replace All in File / Replace All: `Panel.on(.ReplaceHit)` returns `.ApplyHit`,
  `.ReplaceFile` returns `.ApplyFile`; the app calls `Panel.plan_hit` / `plan_file` (same safety
  checks and dirty-buffer split as `Panel.confirm`), applies open dirty buffers in memory through
  `Panel.replace_open` + `Buffer.become_text` (one undo step), writes clean files through
  `Engine.apply`, and re-runs the search when `Panel.take_refresh()` turns true after `ApplyDone`.
  `ApplyDone` also fills `done_message` ("Replaced N occurrences across M files with 'x'.").
- Dismiss removes a match (`hit = .Some(i)`) or a whole file (`hit = .None`) from the results;
  dismissed files are excluded from every replace plan.
- Result limits: `Query.max_hits = 0` (unlimited) and `Query.max_bytes` defaults to VS Code's 16 GB
  platform ceiling; a non-zero `max_hits` still sets `Counts.full` and the panel shows VS Code's
  "The result set only contains a subset of all matches..." warning and refuses Replace All.
- `Query.smart_case` and `Query.preserve_case` implement `search.smartCase` and Preserve Case;
  literal Whole Word uses VS Code's word separators (`whole_word.blood`).

## Final layout and replace rules

- Inputs column geometry follows `searchview.css`: an 18 px left gutter holds the replace
  chevron (centred over both rows), the Search and Replace inputs start at the same x, the
  `Aa`/`ab`/`.*` toggles sit at the right end of the Search input and `preserve-case` at the
  right end of the Replace input. Empty inputs draw their placeholder in `input.placeholderForeground`
  (`#555555` dark / `#999999` light). The focused input gets `focusBorder`; an invalid regex gets
  the error border. The Replace All button is centred beside its input.
- A result row draws one text run (`before + inside + replacement + after`) with the match and
  replacement chips painted behind it, so spacing matches one string; the removed chip is struck
  through. Chips are flat fills (no border; `editor.findMatchHighlightBorder` is unset in the default
  themes). Count badges sit at the right end of the row (`badge.background`, 19 px circle).
- While the Search view is active, the open editor highlights every match in the active file
  through `App.search_spans_for` / `Panel.match_spans` using the existing find-match fill
  (`editor.findMatchHighlightBackground`) plus overview-ruler and minimap marks
  (`editorOverviewRuler.findMatchForeground` / `minimap.findMatchHighlight`, Dark 2026 `#3a94bc`).
  Dismissed files/hits stop supplying ranges; hiding the side bar or switching views clears them.
- Clicking a result opens the file as a preview tab, selects the match and centres its line.
  F4 / Shift+F4 (`SearchStep`) walk visible matches in result order with wrap-around, expanding
  the file/folder and opening the picked match in the preview slot.
- Result-list keyboard navigation: F7 / Shift+F7 move one row, Page Down / Page Up move one
  visible page, and Home / End are available through `Act.StepEdge`. The row index is cached
  on `Panel` (binary-searched by row offset in flat view, full row cache in tree view), so
  jumping through tens of thousands of results does not walk or rebuild the list per keystroke.
  The selected row is kept inside the viewport after stepping, paging, folding, dismissing,
  collapsing, or a sidebar resize.
- File rows use the real Seti icon through the `file_icon: |str, bool| -> FileGlyph` callback
  (`app/search.blood` `search_file_glyph` uses `aorta.icons.file_icon`).
- Replace All asks first through `aorta.chrome.confirm` with VS Code's
  `replace_all_confirmation_message` text; the answer arrives as `.SearchConfirmYes/No`.
- No dead links: the result count has no link until a search editor exists, and "Open Settings"
  is omitted until the settings page is wired; "Search again" / "Search again in all files" work.
- History is saved to `<data folder>/search-history.txt` by `App.search_history_save` (chore
  `.SearchHistorySave` when a submit adds entries) and loaded by `App.search_history_load` at
  startup.

## Timing harness

`perf.blood` is a test that is a no-op unless `AORTA_PERF_ROOT` (a large folder, e.g. 50,000
files) and `AORTA_PERF_OUT` (a file path) are set:
`AORTA_PERF_ROOT=<dir> AORTA_PERF_OUT=<file> tools\hb.ps1 -Lane search test mods/search --engine native`.
It writes index time, search first/final latency, cancel latency, supersede latency and local
preview refresh cost to the output file.

`Engine` is a linear handle holding `std.sync.Shared<Core>`. Keep it beside the app state (outside `S`),
never inside it. `Files` and `Panel` are plain owned data and live in `S`.

## Starting workers (once, on folder open)

```blood
let engine = Engine.new()
let ih = engine.core.share()
let sh = engine.core.share()
let index_task = fork { serve_index(ih.share()) }
let search_task = fork { serve_search(sh.share()) }
// keep index_task, search_task, ih, sh outside S and release/join at exit:
// close channels first, join both tasks, then Engine.unshare(move ih), Engine.unshare(move sh)
```

Shutdown order: `Engine.stop(engine)` (or `defer engine.stop()` before joining) closes both job
channels; join both tasks; release the extra `ih`/`sh` refs with `Engine.unshare`; finally
`Engine.release(move engine)` (or `Engine.close(move engine)`, which stops and releases). A shutdown
that joins before closing deadlocks.

## Each frame

- `Engine.poll(engine, mut files, mut panel) -> bool` — take queued results; true when something changed.
- `needs_poll(files, panel) -> bool` — declare a 16 ms timer while true.
- `search_panel(mut view, panel, look, w, h, send)` — draw the sidebar; `send` maps `Act` to the app's message.
- `Picker.step(mut picker, files, query, limit, slice) -> bool`, `Picker.best(picker) -> Vec<u64>` — slice-by-slice Quick Open ranking over `Files.paths`.

## On input / events (actions from `Panel.on`)

`Panel.on(mut panel, act) -> Want`:

- `.Search` — call `Engine.search(engine, mut panel, root, open_texts)` (open texts are the full-path, current text of dirty buffers).
- `.Stop` — call `Engine.cancel(engine, mut panel)`.
- `.Apply` — `let (disk, open) = panel.confirm(dirty_paths)`; apply `open` to the editor buffers with
  `panel.replace_open(hit_file, current_text)` (returns new text or `.None` and records a refusal);
  then `Engine.apply(engine, mut panel, move disk)`. Only `disk` is written by the engine.
- `.Open { path, lo, hi }` — open the file and select that byte range.
- `.Refresh` / `.LeavePreview` etc. return `.Search`; panel fields `q.term`, `q.match_case`, `q.word`,
  `q.regex`, `q.include`, `q.exclude`, `replacement`, `replacing`, `filters` are app-editable input.
- `Engine.index(engine, mut files, root)` — start/refresh the Quick Open index for the folder.
- `Engine.cancel` keeps what was found and marks `stopped`; a stopped, cut-off or full (`counts.full`)
  preview never becomes applicable (`Panel.can_apply()` is false).

## Replacement guarantees

A preview carries `Stamp { len, digest }` of the exact text it was made from. Confirming excludes
unsaved buffers from disk writes and refuses files edited since the preview. `apply_file` re-checks
identity, size, mode/read-only, timestamp and BLAKE3 digest before staging, re-checks identity and
times after staging, and commits atomically/durably through `std.sys.AtomicFile`; any mismatch aborts
the staged file and reports `.Refused { rel, why }`. `unshare`/`close` semantics above keep the
channels and workers balanced.
