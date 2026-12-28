# aorta.keyui

The Keyboard Shortcuts editor, ported from RSCode v1.151.0.5's native shortcuts code and the
VS Code 1.151.0 files RSCode translates. Plain Blood plus `ui.app` / `ui.View`; state is plain data
and fits `ui.app.Runner`'s `S` (`std.Storable`). The Aorta app embeds the page; the module has no
resolver or default table of its own.

## Files

- `keys.blood` — chords, `parse_chords`, UI/aria/user-settings labels, dispatch strings and
  recorded key presses (`press_chord`). From VS Code `keybindingParser.ts`, `keybindings.ts`,
  `keybindingLabels.ts`, `baseResolvedKeybinding.ts`, `usLayoutResolvedKeybinding.ts`.
- `filters.blood` — `matches_words`, `matches_base_contiguous`, `matches_camel_case`, search
  helpers. From VS Code `base/common/filters.ts`.
- `whenlogic.blood` — `when_implies` for removals/overwrites and `when` clause implication
  (truth table up to 12 atoms, syntactic fallback). From VS Code `keybindingResolver.ts` /
  `contextkey.ts`.
- `item.blood` — `ResolvedItem` row shape (`make`, `default`, `override`, `key_label`) and
  `merge_rules` which applies `-command` removals for the editor model. It is not a key resolver;
  key dispatch lives in `aorta.registry.KeybindingResolver`.
- `document.blood` — `keybindings.json` IO and edits (`apply_keybinding_edit`, `Change`), computed
  on the file text with a JSONC span parser so comments survive. From RSCode
  `keybinding_editing.rs` / `keybindings/keybindingIO` (VS Code `keybindingEditing.ts`,
  `keybindingIO.ts`).
- `model.blood` — `KeybindingsEditorModel` and `fetch` (`@command:`, `+when:`, `@source:`,
  `@ext:`, `@keybinding:`, quoted exact keybinding, word/camelCase/contiguous filters, keybinding
  match flags). From RSCode `keybindings_editor.rs` (VS Code `keybindingsEditorModel.ts`).
- `page.blood` — `Page`, `Msg`, `apply`: search, sort by precedence, Record Keys, Define
  Keybinding widget (`record_chord`, existing-command count, Enter/Escape), row context menu and
  edits, blinking caret tick, scrollbar drag, copied JSON for the host. `Page.new_data` builds a
  page from caller-provided defaults/labels (used by the app and demo); `Page.closed` is the app's
  initial closed page. `Change When Expression` is not offered in the row menu.
- `view.blood` — modal editor drawing through the shared Settings modal frame
  (`aorta.settingsui.modal_frame_open`: 1280x772 at 1600x1000, 32px header, 16px codicon + 12px
  medium title on one line, 22px icon buttons), search box with dim placeholder, toggles and
  Recording Keys badge, 30px table header, 24/40px rows, hover rows, key caps in the UI font with
  a `+` between caps/chords, when/source cells, blinking search/define caret, define widget,
  clickable existing-keybindings count link, row menu at the pointer, draggable scrollbar thumb,
  and real codicon glyphs from `aorta.icons`.
- `demo.blood` — `aorta.keyui.demo.main` window and scenarios with a small sample table
  (`demo_page`); `--assets dir` selects the folder with `codicon.ttf`/`seti.ttf` (defaults to
  `mods/icons/assets`); `screenshots/` holds captures.
- `DIFFERENCES.md` — the app integration compared against the ported table.

## One resolver and one table

The app resolves every shortcut through `aorta.registry.KeybindingResolver` over the
`aorta.registry` table (extracted from VS Code 1.151.0, plus the dynamic core rows unioned in
`mods/registry/extra_keybindings.blood`). `aorta.keyui` has no resolver and no default table:
its earlier `resolver.blood`, `defaults.blood` and `defaults_data.blood` were removed. The
Keyboard Shortcuts page is built once from the same registry rows, filtered to commands the app
implements (`app/shortcuts.blood: keyui_ensure`), so the modal and key dispatch cannot disagree.

## App wiring

State: `App.keyui: aorta.keyui.Page` starts as `Page.closed()` (`open = false`); the app builds
the page lazily with `Page.new_data(os, defaults, labels)` from registry rows filtered to app
commands. `Page` holds only plain data (`str`, `Vec`, `Option`, `Keybinding`, `ResolvedItem`,
`CommandLabel`, `KeyEntry`, `MenuEntry`, flags), so it is `std.Storable`.

- `app/shortcuts.blood`:
  - `keymap_extra_command` lists non-palette app commands (native editor operations, interface
    commands); `app_supports_vscode` decides which registry rows and command labels enter the page.
  - `App.open_shortcuts` reloads `keybindings.json` from disk, rebuilds the page, focuses the search
    field and starts the caret timer; called from `Ctrl+K Ctrl+S` and the gear menu.
  - `App.keyui_act` applies one `Msg`, pushes every change of `user_text` into the live resolver
    (`keymap_set_user`), copies `Page.copied` to the clipboard, and focuses the capture/search node
    the page asks for.
  - `Open Keyboard Shortcuts (JSON)` creates `%APPDATA%/Code/User/keybindings.json` with VS Code's
    comment header (`// Place your key bindings in this file to override the defaults\n[\n]`) when
    missing, loads it, and opens it in the editor. Saving that file in the editor or a clean
    external reload from the watcher calls `keybindings_reload_if_path`, which applies the new text
    to the resolver and the modal model at once.
  - `keyui_look(pal)` maps the active theme to `keyui.Look`; the modal frame/search colours come
    from `settings_look` (Dark 2026 / Light 2026) so Settings and Keyboard Shortcuts share them.
- Each frame, inside the window root stack (ids assume parent `ui.key("root")`):
  ```blood
  if s.keyui.open {
      aorta.keyui.keyui_view(mut v, s.keyui, keyui_look(s.pal), |move m| .Keyui { m: move m })
  }
  ```
- `capture_id(parent)` is `keyui_id(parent).child("capture")`; it is a 1x1 transparent overlay kept
  mounted so focus can move to it in the same update that turns recording/defining on. While it is
  focused, `.Key` presses go to the page (`Msg.Key`) instead of the editor. `Msg.CloseModal` /
  Escape closes the page and returns focus to the editor.
- `Page` edits write `Page.user_path` (`%APPDATA%\Code\User\keybindings.json`) through
  `apply_keybinding_edit`, preserving comments; `Page.notice` carries a write/parse error.
- `App.keymap` uses `aorta.registry.KeybindingResolver`; the host context (`s.when`) is refreshed
  before every lookup and `keymap_key` records `last_lookup_ns`, `lookups` and `total_lookup_ns`
  (`keymap_average_ns`). All app shortcuts (including the ones main used to bind by hand and the
  debugger/menu host keys kept separate) use the resolver; while a first chord waits, `next_steps`
  ensures the second key is still claimed even when the user removed that key's plain default.
  The status bar shows `(Ctrl+K) was pressed. Waiting for second key of chord...`.
- Icon fonts: `mods/keyui` depends on `aorta.icons` and `aorta.settingsui`; `tools/hb.ps1`
  copies both `codicon.ttf` and `seti.ttf` beside every built exe, and the app registers them with
  `aorta.icons.register_fonts` before drawing.

On exit: no call; dropping `Page` frees the loaded defaults, labels, rows and menu state. No
processes, files or timers are held open.

## Demo

```
tools\hb.ps1 -Lane keyui -Mods bindings,whenexpr,vscode,icons,settingsui,preferences build aorta.keyui.demo.main --dev -o .blood\keyui.exe
.\.blood\keyui.exe                       # interactive: F1 Windows, F2 macOS, F5 reopen after closing
.\.blood\keyui.exe --scenario search --shot out.png
.\.blood\keyui.exe --assets mods\icons\assets --scenario default --shot out.png
```
Scenarios: `default`, `search`, `define` (records Ctrl+K, Ctrl+S into the define widget and shows
the existing count), `overrides` (a commented keybindings.json with a user binding, a `-command`
removal and Query `file:`), `recording` (Record Keys on with `"ctrl+k ctrl+s"`), `menu` (row context
menu), `mac` (macOS key names/symbols; also `--os mac`). The demo uses `demo_page` with a small
sample command list and registers the real codicon face from `--assets`.

Screenshots: `screenshots/keyui-{default,search,define,overrides,recording,menu,mac}.png`
(1440x900, own window only, compared against `.blood/reference/{vscode,rscode}/13-shortcuts.png`).

## Tests

```
tools\hb.ps1 -Lane keyui -Mods bindings,whenexpr,vscode,icons,settingsui,preferences check mods/keyui
ok: check

tools\hb.ps1 -Lane keyui -Mods bindings,whenexpr,vscode,icons,settingsui,preferences test mods/keyui --engine native
ok listed=0 picked=48 executed=48 passed=48 failed=0 skipped=0 refused=0
```
43 tests: 5 in `tests_keys.blood` (keybindingIO serialization, fuzzy compare, label providers,
when implication), 11 in `tests_editing.blood` (all RSCode keybinding_editing tests), 23 in
`tests_model.blood` (RSCode keybindings_editor model tests), 3 in `tests_page.blood` (record_chord,
conflict_message, copied_entry, row menu flags, column widths, editor
change/remove/reset/add/save/reload lifecycle, search and Record Keys), and 1 headless `ui.Scene`
test in `demo.blood` (draws the modal, activates a row and the Record Keys toggle). The key
resolver tests live in `mods/registry`.

## Upstream sources covered, tests ported, and what is left

RSCode files translated (see headers): `keybindings.rs` (Chord parsing/labels/dispatch/recording,
`whenIsEntirelyIncluded`), `keybindings/keybindingIO` (entry read, user settings labels,
systemWide), `keybindings_editor.rs`, `keybinding_editing.rs`,
`workbench/keybindings_editor_view.rs` (modal layout, search, table, cells, define widget, row
menu, key handling). VS Code files behind them are named in each file header.

RSCode tests translated and passing: `keybindings/tests.rs` logic (labels, when implication),
`keybinding_editing/tests.rs` (all 11 tests), `keybindings_editor/tests.rs` (model, filtering,
exact/chord/modifier matching, extension filter for bound items).
`workbench/keybindings_editor_view/tests.rs` pure cases are in `tests_page.blood` (record third
chord, lone modifier, row menu enablement, copied JSON form).

Not ported / known gaps:
- Linux label/OS variant (`Os` has Windows and macOS only); scan-code chords (`[comma]` returns
  none; upstream `deserialize scan codes` fails), numpad-only serializations, Electron accelerator
  and menu accelerator labels, Korean alternate chars and full Unicode normalization in filters.
- Extension-contributed unbound commands and `@ext:display name` for unbound commands; `@ext:` works
  for bound items carrying `extension_id` / `extension_label`.
- Default `args` and `systemWide` fields are carried from the registry rows where present; args in
  user edits are preserved.
- View interactions not in this module: column drag resize and reset, column border hover fade, When
  column inline editing, reduced-motion handling.
- `Change When Expression` is omitted from the row menu. `Open Keyboard Shortcuts (JSON)` is wired
  by the app. Copy actions fill `Page.copied`; the app puts it on the clipboard.
- Text highlight ranges use simple whole-word search rather than the model's exact match spans.
- When-clause implication is a truth table for up to 12 atoms and a conjunctive fallback above
  that; exotic regex/numeric clauses may be decided conservatively.
