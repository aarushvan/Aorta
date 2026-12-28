# aorta.palette

Quick pickers: Quick Open, command palette, symbols, go to line, help, the generic picker and
the Color Theme picker. Translated from RSCode v1.151.0.5 (Apache-2.0) `workbench/quick_access.rs`,
`quick_open.rs`, `anything_quick_access.rs`, `quick_input.rs`, `workbench/quick_input_view.rs`,
`workbench/themes.rs` and VS Code 1.151.0 `commandsQuickAccess.ts` / `anythingQuickAccess.ts` /
`fuzzyScorer.ts`; upstream fuzzy-scorer tests are ported in `score_tests.blood`.

Everything is plain owned data (`str`, `Vec`, numbers, enums) except `FastScore` (fixed arrays) —
no handles, threads or windows — so all of it lives inside the app's `S` (`std.Storable`).

## Files

| File | Contents |
| --- | --- |
| `palette.blood` | `Palette` (modes, ranking, hits, selection), `Action`/`Outcome`, `Msg`, `row_spans` |
| `score.blood` | VS Code `scoreFuzzy` / `scoreItemFuzzy` / `compareItemScores` / `prepareQuery` + allocation-free `fast_tier` for 100k file lists |
| `match.blood` | Earlier highlight helper (`match_spans`, `path_spans`, `letter_mask`); kept for existing callers |
| `picker.blood` | Generic `Picker`: title, steps, multi-select, validation severity, busy, separators, filtering |
| `quick_input_view.blood` | `picker_view` drawing (600 px widget, 6 px from top, 35 px title bar, 22 px rows, rounded key caps) |
| `theme_picker.blood` | `ThemePicker`: preview after 200 ms rest, apply on Enter, restore on Escape; `theme_picker_view` |
| `view.blood` | `palette_view`, `shortcuts_view` drawing and `Look` colours (VS Code Dark Modern defaults) |
| `shortcuts.blood` | Keyboard shortcuts overlay (unchanged) |
| `demo.blood` | Window demo and `--bench` (100,000 paths) |

## Quick picker modes (`Palette.show(prefix)`)

| Query | `Mode` | What Enter reports through `Palette.apply` | Through old `Palette.update` |
| --- | --- | --- | --- |
| `""` or text | `.Files` | `OpenFile`, or `OpenFileAt { path, line, column }` for `file:line:col` | `OpenFile { path }` |
| `>text` | `.Commands` | `Run { id }` | `Run { id }` |
| `@text` | `.Symbols` | `GoToSymbol { index, line }` | `GoToSymbol` |
| `@:text`, `#text` | `.WorkspaceSymbols` | `GoToWorkspaceSymbol { index, path, line, column }` | `.None` |
| `:line[:col]` | `.Line` | `GoTo { line, column }` | `GoTo` |
| `?text` | `.Help` | `Help { prefix, command }` | `.Run { id }` when the entry has a command, else `.None` |

- **Ranking (VS Code):** files are ranked by `scoreItemFuzzy` on file name / folder / path: label
  matches above folder-only matches, prefix matches above inner matches, shorter prefix labels
  first, compact matches and camel-case / separator bonuses, ASCII case only. `file:line:col`
  strips the suffix (`file_line_target`) and keeps the target for `OpenFileAt`.
- **Recently used first:** files open their matching recently opened list first (MRU order,
  matched on the label alone unless the query has a `/`), then the other results; the view puts a
  `recently opened` heading above them. Commands list enabled commands by recency (most recent
  first) and disabled commands last. `Palette.used_file`, `used_command`, `forget_file`.
- **Command labels** read `Category: Command` (`command_label`); matched letters come from
  `Palette.row_spans(r)` (also for files and symbols).
- **Highlights** are computed only for visible rows via `row_spans`, so typing over 100,000
  files stays allocation-free (`fast_tier` + letter masks + prefix narrowing).
- **`?` help** lists `default_help()` entries filtered by prefix or description.
- **Old API:** `Msg`, `Outcome`, `Palette.new/show/close/search/set_files/set_commands/set_symbols/update/note/file/file_count`
  and all `Shortcuts` calls keep their signatures and messages. `update` maps new outcomes back
  to the old ones (see table).

## Generic picker (`Picker`)

```blood
p.show(title, placeholder, items)          // open, empty value, first pickable row focused
p.set_items(items)                         // keeps focus on the same id when still listed
p.set_step(step, total_steps)              // title_text(): "Title (2/3)", "Title (2)", "2/3"
p.title_text(); p.message(); p.set_validation(text, .Error | .Warning | .Info | .Ignore)
p.prompt = "..."                           // message shown when there is no validation message
p.set_busy(true, now_ms)                   // showing_busy(now) becomes true after 800 ms
p.can_select_many = true; p.match_on_description = true; p.sort_by_label = true
p.update(.Query { text } | .Step { by, rows } | .Page { by, rows } | .Wheel { dy, rows }
         | .Toggle | .ToggleAll | .Pick { row } | .Accept | .Close) -> PickOutcome
   // .None | .Changed | .Invalid (error validation blocks Enter) | .Closed | .Accepted { ids }
p.active_id(); p.checked_ids(); p.visible; p.row_spans(r)
```

`PickItem { id, label, description, detail, picked, pickable, always_show, separator, shortcut, file_path }`.
Separator rows are drawn as headings and skipped by Up/Down. `picker_view(v, p, look, now_ms, send)`
draws it; `picker_field_id(parent)` is the field id to focus after opening.

## Color Theme picker (`ThemePicker`)

```blood
let themes = group_themes(choices, "dark-modern")      // light, dark, high contrast; default pinned
tp.open_on(current_id, themes)                         // remembers `original`
tp.update(.Query { text } | .Step { by, rows } | .Page { by, rows } | .Wheel { dy, rows }
          | .Tick { now_ms } | .Pick { row } | .Accept | .Close) -> ThemeOutcome
   // .None | .Changed | .Preview { id } | .Apply { id } | .Restore { id } | .Closed
theme_picker_view(v, tp, look, now_ms, send); theme_field_id(parent)
```

- Moving the selection (or filtering) makes it *dirty*; the next `Tick` records the time, and a
  later `Tick` at least 200 ms after that returns `.Preview { id }` once. Preview does **not**
  save the theme.
- Enter / `.Pick` returns `.Apply { id }` and closes. Escape / `.Close` returns `.Restore { id }`
  with the theme that was active when the picker opened (if anything else was previewed), so the
  app puts that theme back. `Palette`/`Picker` never touch a document; the picker only exists
  while `open` is true.
- **App wiring needed for the focus bug:** run `workbench.action.selectTheme` through this picker
  instead of cycling the theme: open it, `cmds.focus(theme_field_id(ui.key("root")))`, route key
  input to the picker while `tp.open`, on `.Preview` apply the theme without saving, on `.Apply`
  save it and focus the editor, on `.Restore`/`.Closed` restore and focus the editor. Send
  `.Tick { now_ms }` each frame while open (only then is there a redraw). The test
  `typing in the theme picker never changes the document` (scene, headless window) proves typed
  text never reaches the document.

## Drawing changes in `palette_view` (from `reference/DIFFERENCES.md` 09, 10, 36)

- widget anchored at the top: `PANEL_TOP = 6.0`, width 600 (`quickInput.css`), not below the breadcrumbs;
- command shortcuts drawn as rounded key caps (`put_caps`: 18 px high, radius 3, 11 px text, 5 px side padding, min 24, 2 px gaps), right-aligned;
- command rows read `Category: Command`; the raw count badge is gone (`tally` returns "");
- Quick Open rows: file name left with matched letters, folder right-aligned in muted text, 22 px
  leading gutter for the app's Seti icon (`Look.file_icons`, `FILE_ICON_W`), `recently opened`
  heading above recent rows;
- the stray `Find` label over the placeholder is gone (field label is empty; the placeholder text
  names the control); each mode has VS Code's placeholder wording;
- `Look` defaults now use VS Code Dark Modern colours (quick input #222222, border #313131,
  selection #04395E, highlight #2AAAFF, keybinding #313131 / #CCCCCC, error #F85149, warning #CCA700).

## App integration summary

- Keep `s.palette` and `s.file_index` in `S`. Feed files with `set_files(index.paths.clone(), listing)`.
- Replace `match s.palette.update(m)` with `match s.palette.apply(m)` to get `OpenFileAt`,
  `GoToWorkspaceSymbol` and `Help`; `set_help(default_help())` on start; `set_workspace_symbols`
  from the language servers for `#` / `@:`.
- Route `?` help `Help { prefix, command }`: open `Palette.show(prefix)` (focus field) when the
  prefix is non-empty, else run `command`.
- Theme picker as above; generic picker for file create/rename prompts, etc.

## Tests and timings

```powershell
tools\hb.ps1 -Lane palette check mods/palette
tools\hb.ps1 -Lane palette test mods/palette --engine native
tools\hb.ps1 -Lane fileindex test mods/fileindex --engine native
```

Results and `--bench` numbers are in the final hand-off report (they are re-runnable from the
commands above; `palette.exe --bench` times 100,000 synthetic paths per keystroke).
