# Differences: the Keyboard Shortcuts port in the merged Aorta app

The app uses one resolver (`aorta.registry.KeybindingResolver`) and one table: the VS Code
1.151.0 registry extraction (1847 Windows/macOS rows) plus 75 dynamic core rows unioned in
`mods/registry/extra_keybindings.blood` (runtime total 1922 rows per `data_meta.blood`, including
the close-editor Ctrl/Cmd+W and split-right Ctrl/Cmd+K Ctrl+\ priority rows). `aorta.keyui`'s
former `resolver.blood`, `defaults.blood` and `defaults_data.blood` were deleted; the module now
only owns the row/model/editor (`item.blood`, `model.blood`, `page.blood`, `view.blood`), and the
demo uses a small sample table through `Page.new_data`.

## App commands and shortcuts

- `app_commands()` exposes 117 palette commands (main's palette without the five dead rows, plus
  `Preferences: Open Settings (UI)`, `Git: Clone`, and the editor-surface fold/bracket/view
  commands). Every one maps to a canonical VS Code id through `app_vscode_id` and dispatches back
  through `app_command_for`; old app ids in user `keybindings.json` files are canonicalized before
  they are applied last.
- The Keyboard Shortcuts page is built from the same registry rows filtered to
  `app_supports_vscode`; Browser, Chat and inline-suggestion commands never enter the app page.
- Every shortcut main used to handle by hand (Ctrl+S/O/N/W/T/B, Ctrl+Shift+P/S/T/F/H/E/G/V/M/U/Y,
  Ctrl+J/`, Ctrl+K chords, Ctrl+Tab, Ctrl+F/H/P/G, Ctrl+Space/Shift+Space, F3/F4/F8, Ctrl+Alt+Z,
  Ctrl+, and Ctrl+Alt+Windows+N) is claimed by the resolver. The debugger/editor host keys
  (F5/F6/F9/F10/F11 etc.) and Alt+letter menu mnemonics stay on their host paths.
- While a chord is pending, `Keymap.next_steps` claims the second key even when the user removed
  that key's plain default binding (for example a removed Ctrl+S no longer breaks Ctrl+K Ctrl+S).
  User bindings, `-command` removals and chords override defaults last; matching `when` clauses
  are evaluated against live app state (`editorFocus`, `resourceLangId`, `hasSearchResult`, ...).

## Shared modal frame

Settings (`app/settings_page.blood`) and Keyboard Shortcuts both draw through
`mods/settingsui/view.blood: modal_frame_open` / `modal_rect`: 80% up to 1400x900 (1280x772 at
1600x1000, y=114), 32px header, 16px codicon + 12px medium title on one line, 22px icon buttons
with the same separator and button layout, 16px radius and the same dim scrim. The keyui search
placeholder uses the theme's dim `input.placeholderForeground` (`Look.placeholder`).

## Other changes from the standalone port

- `Open Keyboard Shortcuts (JSON)` creates `keybindings.json` with VS Code's comment header when
  missing, opens it in the editor, and saving it (or a clean watcher reload) applies the text to
  the resolver and modal at once through `keybindings_reload_if_path`.
- `Change When Expression` is no longer in the row context menu.
- `Page.new` and the module's RSCode 1159/1226-row table are gone; the module depends on
  `aorta.settingsui` and `aorta.icons` for the shared frame and real codicons.
- Module-level gaps unchanged: Windows/macOS labels only, scan-code chords, unbound extension
  commands, column drag-resize/border fade, inline When-cell editing and reduced-motion handling.
