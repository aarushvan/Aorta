# aorta.settingsui

The Settings page: VS Code 1.151's modal Settings editor inside Aorta. Built from Visual Studio
Code (MIT) and RSCode (Apache-2.0); source credits are in `THIRD-PARTY-NOTICES.md`.

- Model, search, query parsing, table of contents and JSONC editing are ported from VS Code 1.151.0
  `src/vs/workbench/contrib/preferences/browser/{settingsTreeModels,settingsTree,settingsLayout,tocTree,preferencesSearch}.ts`,
  `common/preferences.ts`, `browser/settingsEditor2.ts` and `src/vs/base/common/filters.ts`
  (`format.blood`, `search.blood`, `tree.blood`, `page.blood`).
- The visible page and modal shell are translated and modified from RSCode v1.151.0.5
  `native/crates/app/src/workbench/settings_editor_view.rs` (`settings_header`, `settings_search`,
  `settings_tabs`, `settings_toc`, `toc_row`, `settings_tree_row`, `setting_item`, `setting_indicators`,
  `bool_control`, `enum_control`, `text_control`, `scope_label`) and the sizes, spacing and colour keys
  of VS Code's `modalEditorPart.ts` / `modalEditorPart.css` and `settingsEditor2.css`
  (`view.blood`, `theme_colors.blood`).
- Colours come from VS Code's 2026 themes (`extensions/theme-defaults/themes/2026-dark.json`,
  `2026-light.json`) resolved the way VS Code applies them, over the modern base each includes
  (`dark_modern.json` / `light_modern.json`): `settings.*` keys such as `settings.headerForeground`
  (#FFFFFF / #1F1F1F), `settings.dropdownBackground` (#313131 / #FFFFFF) and
  `settings.modifiedItemIndicator` (#BB800966) come from that base, while editor/input/list/theme
  keys come from the 2026 file. `Look.dark_2026()` is used for dark themes and `Look.light_2026()`
  for light ones, chosen by `app/settings_page.blood` from the active theme's `pal.dark`.
- Icons are real codicons through `aorta.icons` (the codicon font face registered by that module):
  codepoints `aorta.icons` has no name for (settings EB52, go-to-file EA94, open-in-product EC65,
  screen-full/normal EB4C/EB4D, gear EB51, filter EAF1, clear-all EABF, triangle-down EB6E) are drawn
  from their raw codepoints; catalogue icons (`ChevronDown`, `ChevronRight`, `Close`) use
  `aorta.icons.codepoint(...)`.
- `jsonedit.blood` is our own comment-preserving JSONC splice editor; `catalog.blood` is the
  supported-settings feed.

## What works

- **Modal shell**: a scrim (`rgba(0, 0, 0, 0.5)`) over the dimmed window, then the dialog box —
  width `min(0.8 * w, 1400)`, height `min(0.8 * (h - 35), 900)`, centred below the 35px title bar
  (`titleBarOffset = mainContainerOffset.top`; at 1600x1000: 1280x772 at (160, 114), matching the
  reference picture), radius 16, 1px `editorWidget.border`. Maximized: `w - 16` by `(h - 35) - 35`
  at `(8, 35)`. The 32px title row (`titleBar.activeBackground` / `titleBar.activeForeground`)
  holds the codicon sliders and **Settings**, then the action buttons Open Settings (JSON), Move
  into Editor, Maximize / Restore Modal Editor and Close, with the 1px `titleBar.border` line under
  it. Escape (bound in the modal's own key scope, so it works from a focused field too) or Close
  closes the modal and returns focus to the editor.
- **Header**: search box (`input.background`, 1px border, blue `focusBorder` while active, placeholder
  "Search settings", rounded 4), result count in the box ("No Settings Found", "1 Setting Found",
  "N Settings Found"), Clear Settings Search Input, Filter Settings, and "User" / "Workspace" tabs.
- **Table of contents**: 200px column, 22px rows, real chevron twisties per depth, selected row in
  `settings.headerForeground`, counts ` (N)` in search mode, starts collapsed, groups with no matching
  settings hidden; 38px group rows so descenders ("g", "y") are never clipped.
- **Setting rows**: grey category + label ("Editor: Font Size"; the category is trimmed only inside
  its own TOC group and is always kept in search results), Preview/Experimental/Advanced
  badges, the scope note inline beside the title ("(Modified in User)", "(Also modified in Workspace)"),
  with the label and note ellipsized in narrow rows,
  hover and focused row backgrounds (`list.hoverBackground`, focus border), description with inline
  `code` spans and links (`#editor.wordWrap#` follows the setting), and these controls:
  - checkbox (18px, codicon check) beside the description for booleans;
  - number and text fields (200px / 420px) with draft errors in the `inputValidation.error*` box and
    valid input committed at once;
  - enum select (320px) with an inline option list, current value highlighted and the option
    descriptions pane below it;
  - Reset Setting gear at the row's left edge, shown on hover or while the row is focused, on
    modified rows only.
- **Scrolling**: rows are laid out at their computed heights and only visible rows are drawn; the mouse
  wheel scrolls the list, and an overlay scrollbar thumb (`scrollbarSlider.background`, 6px) appears
  while the list overflows.
- **Narrow layout**: below 700pt wide the TOC and sash are hidden; enum, number, text and validation
  boxes clamp to the row's content width and titles ellipsize instead of overflowing the row.
- **Search**: VS Code `parseQuery` (`@tag:`, `@modified`, `@hasPolicy`, `@stable`, `@ext:`, `@feature:`,
  `@id:`, `@lang:` with quoted values and comma lists), `cleanFilter`, `SettingMatches` (`findMatches`
  match types and key word score, including enum option labels/descriptions, custom display labels
  and current text values), `SearchResultModel` sorting and dedupe, the filter-only model,
  category filtering, `@modified` against the active target, and "No Settings Found" + "Clear Filters".
- **Contents**: `supported_settings()` lists only the settings the app really obeys, with VS Code's
  exact ids, texts and defaults:
  `editor.fontSize` (14), `editor.insertSpaces` (true), `editor.lineNumbers` ("on"),
  `editor.tabSize` (4), `editor.wordWrap` ("off"), `editor.wordWrapColumn` (80),
  `terminal.integrated.fontSize` (14) and `terminal.integrated.mouseWheelZoom` (false).
  The accepted ranges follow `aorta.preferences` (`editor.tabSize` 1..16, `editor.fontSize` 6..72,
  `editor.wordWrapColumn` 1..1000, `terminal.integrated.fontSize` 6..100). "Backup and Sync Settings" and settings the editor does not apply
  (`editor.fontFamily`, `editor.renderWhitespace`, `editor.trimAutoWhitespace`,
  `files.trimTrailingWhitespace`, `files.insertFinalNewline`, `files.eol`) are left out.
- **Edits**: keep every comment, unknown key, ordering, indentation style, trailing-comma style,
  CRLF/LF and BOM byte for byte. Values are re-validated with `aorta.preferences.import_jsonc`; a
  file with a syntax error is shown, blocks edits and is never written. `save` writes atomically
  (sibling temp + rename), creating the parent folder when needed.
- **State**: `Page`, `ScopeData`, `KeyState`, `Draft`, `Write`, `Setting`, `Value`, `Kind`, `Choice`,
  `Look`, `ViewState`, `Row`, `TocRow`, `Action` are plain owned data and satisfy `std.Storable`, so
  the page fits the `S` type of `ui.app.Runner.next`.

## App integration (`app/settings_page.blood`)

- Files: user settings are `<resolve_session_dir>/User/settings.json` (`AORTA_DATA_DIR` in tests);
  workspace settings are `<open folder>/.vscode/settings.json`.
- Entry points: `Ctrl+,`, the gear (Manage) menu's **Settings**, and the command palette's
  **Preferences: Open Settings (UI)** all open the modal with focus in the search box.
- Opening loads both scopes and applies the effective values (Workspace over User over VS Code
  default) to `s.prefs`; startup does the same before the first frame. Every edit is written to the
  active scope's file (comments and unknown keys kept) and applied to the editor at once: font size,
  tab size, insert spaces (buffers with default indentation), line numbers, word wrap and word wrap
  column.
- Workspace trust: while the open folder is untrusted, workspace settings are read-only (same rule as
  the app's other workspace settings); the page shows "Workspace is not trusted. Workspace settings
  cannot be changed until you trust the workspace." and refuses workspace writes until it is trusted.
- Open Settings (JSON) and Move into Editor open the active scope's `settings.json` as an editor tab
  (created if missing) and close the modal.
- `modal_view(mut v, page, look, w, h, |move act| Msg.Settings { act })` draws the modal over the
  window; `aorta.settingsui.apply` + `save` handle actions; `search_field_id(ui.Id.root())` is the
  focus target.

## Demo

```
tools\hb.ps1 -Lane settingsui -Mods preferences,vscode,icons,unicodehl build aorta.settingsui.demo --dev -o .blood/settingsui.exe
.blood\settingsui.exe [--mode 0..4] [--shot out.png]
```

Run from the repository root (the demo registers `codicon.ttf` / `seti.ttf` from `.blood`).

## Tests

```
tools\hb.ps1 -Lane settingsui -Mods preferences,vscode,icons,unicodehl test mods/settingsui --engine native
ok listed=0 picked=44 executed=44 passed=44 failed=0 skipped=0 refused=0
```

- `tests_port.blood`: upstream VS Code tests translated — `settingKeyToDisplayFormat`, `parseQuery`
  (all 23 upstream cases plus the filter-order case), `sanitizeId`, `isSettingsSearchUpToDate`; plus
  comparison tests for `matchesWords`, `cleanFilter`, `keyToLabel`, match types, top-key filtering,
  exact match, description/enum/current-value search, `sortResults`, TOC placement/order,
  `sortSettings`, filters and pattern globs.
- `tests_core.blood`: `jsonedit` — replace, insert (indent, trailing comma, CRLF, single-line, empty,
  comment-only), duplicate keys, remove last/first/only/all, comments on the same line, unknown nested
  values, broken files and invalid values refused.
- `tests_view.blood`: page state (initial category, TOC, counts, search, `@modified`, `@id:`, `@ext:`),
  scope fallback and notes, edits per scope, drafts and validation, broken-file handling,
  `save`/`load_scope` against a temp folder, modal geometry (`modal_rect`), the six supported settings,
  description link/code runs, row heights, per-group row titles, clamped narrow controls, and headless
  `ui.Scene` tests of the modal (wide, maximized, search, narrow rows inside their bounds): header,
  search, tabs, TOC, rows, search field, number field, checkbox, Reset gear on hover/focus, wheel
  scroll + scrollbar, modal buttons and maximize.
- `app/settings_page.blood` tests (run with the app tests): startup defaults, changing font size
  writes the user file keeping comments and unknown keys and applies at once, workspace overrides
  user, untrusted folders refuse workspace writes, reset keeps the file valid, indentation / line
  numbers / wrap column follow the page, Open Settings (JSON) opens the file as a tab.
- `windows/uitest/Smoke-Settings.ps1`: real-app smoke test (`settings-open-search-change-close`) with
  a disposable `AORTA_DATA_DIR` — Ctrl+, opens the modal, search "font size", change the field to
  20, check `User/settings.json` and the redrawn editor, Escape closes and returns focus.
- Not translated (upstream tests that need the workbench test services, config registry, NLS packs or
  AI/remote search): `settingsEditor2.test.ts` workbench suites, `settingsTree.test.ts` renderer
  suites, `settingsTreeModels.test.ts` policy/Agents/layout/ExAi suites, `preferencesSearch.test.ts`
  TF-IDF cache test, RSCode's `settings_editor/tests.rs`, `lists/tests.rs`, `validation/tests.rs`,
  `settings_editor_view/tests.rs`.

## Known gaps / left to do

- `Kind` covers Bool, Int, Float, Text and Enum only; RSCode's list widgets (`lists.rs`) and
  `validation.rs` are not translated. The filter menu / suggestions popup (`search_suggest.rs`) is
  drawn as a plain Filter Settings button.
- Settings the editor does not obey yet (font family, render whitespace, trim auto whitespace/final
  newline, end-of-line) are not listed until the editor applies them; `aorta.registry`'s full
  1,467-setting data (branch `t3/port-vscode-registries`) can replace the hand-typed feed when those
  arrive.
- Extensions TOC group, deprecated-setting hiding, policy indicators, multi-root workspaces and the
  embedded settings.json editor are not implemented.
- Keyboard navigation beyond focused buttons/fields (arrow keys between rows), the gear context menu
  (Reset is the only action) and search history are not implemented.
