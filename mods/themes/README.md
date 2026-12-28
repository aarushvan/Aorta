# aorta.themes

Editor palettes: the legacy 20 built-in `Palette`s and conversion kept for the old API, plus the
full VS Code 1.151.0 theme port:

- `vscode_defaults.blood` - the generated default colour table for every registered VS Code colour id
  (dark, light, hcDark, hcLight), generated from the upstream TypeScript by the committed script.
- `vscode_themes.blood` - merged copies (includes resolved) of VS Code's default themes and the
  built-in `extensions/theme-*` JSON themes.
- `full.blood` - full `Theme`s with typed colours for every UI part, code tokens by scope including
  bold/italic/underline/strikethrough, system light/dark selection, picker state (live preview and
  cancel), contrast checks and automatic contrast adjustment.
- `themes.blood` / `themes_tests.blood` - the original palette API and its tests, updated so the
  22-name list starts with VS Code 1.151's defaults Dark 2026 and Light 2026 after Aorta Blood.

Upstream source: VS Code 1.151.0, MIT License, Copyright (c) Microsoft Corporation. The covered
files and licence text are in `THIRD-PARTY-NOTICES.md` at the repository root. The generated files
say they are generated; do not edit them by hand.

## Regenerating the colour table

```
node mods/themes/tools/gen_theme_defaults.mjs <path-to-upstream-vscode> [--check]
```

The script reads (read only):

- `src/vs/platform/theme/common/**/*.ts` - every `registerColor` default (all colour files)
- `src/vs/workbench/common/theme.ts` - workbench `registerColor` defaults
- `extensions/theme-defaults/themes/*.json` - 2026 Dark/Light, Dark Modern, Light Modern, Dark+,
  Light+, Visual Studio Dark/Light, Dark High Contrast, Light High Contrast
- `extensions/theme-*/themes/*.json` - Monokai, Monokai Dimmed, Solarized Dark/Light, Abyss,
  Kimbie Dark, Quiet Light, Red, Tomorrow Night Blue

It evaluates the colour expressions (literals, references to other ids, `transparent`, `lighten`,
`darken`, `opaque`, `mix`, `withOpacity`, `oneOf`, `lessProminent`, `ifDefinedThenElse`, transform
objects and `Color.fromHex(...).transparent(...)`), resolves theme `include` chains and writes both
generated Blood files. `--check` exits 1 when they are out of date. Current output: 462 registered
colour ids, 0 unresolved expressions, 19 embedded themes.

## Ported full themes (`namespace aorta.themes`, `full.blood`)

### Types

- `ThemeKind`: `Dark`, `Light`, `HighContrastDark`, `HighContrastLight`; helpers `is_dark()`,
  `is_light()`, `is_high_contrast()`, `theme_kind_from_str(text, fallback)`.
- `Rgba { r, g, b, a }`: opaque/translucent colour as VS Code defaults store it; `opaque()`,
  `hex()`, `over(base)`.
- `ColorDefault { key, dark, light, hcd, hcl }`: one row of the default table (`Option<Rgba>`).
  `default_colors() -> Vec<ColorDefault>`, `default_color(key, kind) -> Option<Rgba>`.
- `ColorTable`: resolved colours of one theme (`get`, `set`, `len`, `over`); `ColorTable.from_kind(kind)`.
- `TokenId`: 28 code token classes - `Plain`, `Comment`, `Keyword`, `KeywordControl`, `Operator`,
  `Storage`, `StringLit`, `Regexp`, `Escape`, `Number`, `Constant`, `Type`, `Function`, `Tag`,
  `Attribute`, `Property`, `Parameter`, `Variable`, `Punctuation`, `Addition`, `Deletion`, `Changed`,
  `Heading`, `Bold`, `Italic`, `Underline`, `Strikethrough`, `Invalid`. `TOKEN_COUNT == 28`;
  `TokenId.index()`, `TokenId.scope()`, `token_scopes(id)`, `token_at(i)`.
- `TokenStyle { fg, bold, italic, underline, strikethrough }`; `plain`, `is_styled`, `font_name`.
- `UiColors`: nested per-part structs, each field an opaque `Rgb`:
  - `common: CommonColors` (focus/contrast/widget borders, widget bg/fg, description/disabled/icon,
    error/warning/info, link, badge, progress, scrollbar)
  - `activity: ActivityColors`, `side: SideColors`, `title: TitleColors`, `tabs: TabColors`
  - `editor: EditorColors` (current line, selection, find, line numbers, indent guides, whitespace,
    cursor, gutter marks, bracket match, breadcrumb, widget/suggest/hover surfaces, overview)
  - `panel: PanelColors`, `status: StatusColors`
  - `lists: ListColors`, `inputs: InputColors`, `controls: ControlColors` (dropdown, button,
    secondary button, checkbox), `menus: MenuColors`, `quick_input: QuickInputColors`
  - `find: FindColors`, `diff: DiffColors`, `git: GitColors`, `debug: DebugColors`
  - `terminal: TerminalColors` (bg/fg/cursor/selection/border/find plus `ansi: [Rgb; 16]` and
    `ansi_color(i)`)
  - `notifications: NotificationColors`
- `Theme { name, kind, palette, ui, tokens, rules, table }`; `dark()`, `high_contrast()`,
  `color(key) -> Option<Rgb>` (Opaque; translucent values composited over the editor background),
  `rgba(key) -> Option<Rgba>`, `token(id)`, `token_color(id)`, `style_for_scope(scope)`.
  `Theme` satisfies `std.Storable`.
- `ui_from_table(table, fallback)`, `palette_from(ui, tokens, name, dark)`,
  `ui_from_palette(palette, kind)`, `tokens_from_palette(palette)`, `default_terminal_ansi(kind)`.

### Built-in full themes

`full_builtin_names() -> Vec<str>` (32 names, picker order):

Aorta Blood, Dark 2026, Light 2026, Dark Modern, Dark+, Light Modern, Light+, Dark High Contrast,
Light High Contrast, Visual Studio Dark, Visual Studio Light, Monokai, Monokai Dimmed, Solarized
Dark, Solarized Light, Abyss, Kimbie Dark, Quiet Light, Red, Tomorrow Night Blue, One Dark Pro,
Dracula, GitHub Dark, Nord, Tokyo Night, Catppuccin Mocha, GitHub Light, Gruvbox Dark, Ayu Mirage,
Night Owl, Material Palenight, Rose Pine.

- `full_builtin(name) -> Option<Theme>` (exact name) and `full_all_builtins() -> Vec<Theme>`.
- VS Code's own themes are built from the embedded merged upstream JSON over the generated default
  table. `Dark 2026` includes Dark Modern -> Dark+ -> Visual Studio Dark; `Light 2026` includes
  Light Modern -> Light+ -> Visual Studio Light. Their token rules keep colour and fontStyle
  (bold, italic, underline, strikethrough) from the upstream `tokenColors`.
- `Dark High Contrast` and `Light High Contrast` are VS Code's hc-black/hc-light pairs.
- `Aorta Blood` keeps the red palette from `app/theme.blood` value for value as `Theme.palette`,
  with every new UI part and token field filled from it (warm terminal ANSI, italic comments, bold
  headings). The remaining non-VS Code built-ins (One Dark Pro .. Rose Pine) keep their legacy
  `Palette` and get sensible full UI/tokens derived from it.
- Every theme with upstream JSON (Dark 2026, Light 2026, Dark Modern, Dark+, Light Modern, Light+,
  Visual Studio Dark/Light, both high contrast themes, Monokai, Monokai Dimmed, Solarized Dark/Light,
  Abyss, Kimbie Dark, Quiet Light, Red, Tomorrow Night Blue) projects `Theme.palette` from the same
  resolved upstream JSON and generated defaults via `palette_from`, so the legacy Palette for the app
  and the full Theme agree.
- `dark_2026() -> Palette` and `light_2026() -> Palette` return the legacy Palette of the real
  embedded `2026-dark.json` / `2026-light.json` chains; VS Code 1.151 defaults to "Dark 2026" /
  "Light 2026" (`workbenchThemeService.ts`), and the app's `App.pal` starts on Dark 2026.
- The generator asserts that both 2026 chains resolved their includes (`tab.selectedBackground` from
  dark_vs/light_vs, `debugToolBar.background`/`editorGroup.border` from dark_modern/light_modern).

### Importing themes

`from_vscode_full(th: aorta.vscode.Theme, fallback: Theme) -> Theme`:

- kind from `th.theme_type` (hc-black/hc-light/light/dark/vs/vs-dark), else `fallback.kind`.
- starts from the generated default table for that kind, overlays every entry of `th.colors`, and
  composites translucent colours over the surface each typed field is drawn on.
- fills the 28 token styles from `th.token_colors` (first matching scope foreground plus accumulated
  `fontStyle`), keeps the rules in `Theme.rules`, and `style_for_scope(scope)` layers those rules in
  order (a later rule overrides foreground/fontStyle; `fontStyle: ""` clears flags) before falling
  back to the longest token-class scope. The legacy `from_vscode` remains unchanged.

### System light/dark setting

Mirrors `window.autoDetectColorScheme` with `workbench.preferredLightColorTheme` and
`workbench.preferredDarkColorTheme`:

```blood
let setting = aorta.themes.ThemeSetting.default()               // Dark 2026, manual
let sys = aorta.themes.ThemeSetting.system("Light 2026", "Dark 2026")
let name = sys.chosen(system_dark)                                // "Dark 2026" or "Light 2026"
let theme = sys.resolve(system_dark)                              // full Theme; unknown -> default for kind
let fixed = aorta.themes.ThemeSetting.fixed("Aorta Blood")
aorta.themes.resolve_system_theme("Light+", "Dark+", true)      // "Dark+"
```

`ThemeSetting.chosen(system_dark)` returns the name; `resolve` returns the `Theme`.

### Theme picker (live preview and cancel)

`ThemeEntry { name, kind, builtin }`, `theme_entries() -> Vec<ThemeEntry>`.
`ThemePicker { open, entries, active, original, preview }`:

- `ThemePicker.open(current)` / `ThemePicker.open_with(entries, current)`.
- `count()`, `entry(i)`, `shown()`, `previewing()`.
- `highlight(index) -> bool`: live-preview a built-in at `index` (updates `preview`; `original`
  stays); out-of-range or non-builtin returns false and keeps the previous preview.
- `step(delta)`: preview next/previous with wrap-around.
- `filter(query)`: ASCII case-insensitive substring match over entry names.
- `confirm() -> Theme`: close and commit the previewed theme.
- `cancel() -> Theme`: close, discard the preview and return the original theme.

### Contrast checks and automatic adjustment

- `relative_luminance(rgb) -> f64`, `contrast_ratio(a, b) -> f64` (WCAG 2.x).
- `contrast_checks(theme) -> Vec<ContrastCheck { pair, fg, bg, ratio, required }>`,
  `contrast_report(theme) -> ContrastReport { checks, passed, failed }` (`ok()`),
  `contrast_ok(theme) -> bool`, `contrast_check_passes(check)`.
  Checked pairs cover editor text, line numbers, side bar, activity bar, title bar, tabs, panel
  title, status bar (text, remote, error, warning), lists, inputs (text, placeholder), buttons,
  dropdown, menus, quick input, breadcrumbs, terminal text, notifications, git decorations, and all
  28 token classes on the editor background. Text pairs require 4.5:1, secondary text/UI accents
  3:1, input placeholder 2:1 and tokens 4:1 (VS Code's default Dark+ `invalid` red is 4.6:1).
  Dark 2026, Light 2026, Dark Modern, Light Modern, Dark+, Light+, both high contrast themes and
  Aorta Blood pass every check.
- `ensure_contrast_color(fg, bg, ratio) -> Rgb`: moves `fg` toward white/black just enough to pass.
- `ensure_contrast(theme, min_ratio) -> Theme`: fixes every checked text/token colour in a copy of
  the theme and keeps `palette.tones` in step. Imported themes are not altered automatically; call
  `contrast_report` after import and `ensure_contrast` if wanted.

## Old API (unchanged shape)

`Palette`, `Rgb`, `ToneId`, `builtin_names()` (22 names: Aorta Blood, Dark 2026, Light 2026,
Dark Modern, then the remaining original 19), `builtin`, `all_builtins`, `blood()`, `dark_2026()`,
`light_2026()`, the individual legacy builders, `from_vscode`, `tone_id`, `blend`, `blend_over`,
`rgb`, `to_u32`, `hex`. `builtin_legacy(name)` returns the original hand-written palettes plus the
two real 2026 wrappers; `builtin(name)` resolves those and then every name in
`full_builtin_names()` via `full_builtin(name).palette`, so every selectable full theme has a
`Palette` for the app. Legacy tests that expected Dark Modern first/cycling were updated for the
22-name order.

## App integration

- `app/package.blood` depends on `aorta.themes` (and transitively `aorta.vscode`).
- `App.pal` in `app/state.blood` is initialised to `aorta.themes.dark_2026()`; Light 2026 is
  `light_2026()` / `builtin("Light 2026")`.
- `workbench.action.selectTheme` opens the shared Color Theme picker (from agent 42ddef37's
  `aorta.palette.ThemePicker`, commit 6b88213) through `App.open_theme_picker` in
  `app/theme.blood`; there is no second picker. `app_theme_choices()` feeds it every entry of
  `theme_entries()` (all 32 full themes) with Light/Dark/HighContrast groups.
  - `Msg.Theme { m }` and `Msg.ThemeTick` route messages; `.Preview` swaps `s.pal` live (the whole
    window redraws from `s.pal`), `.Apply` keeps it and says `Color theme: <name>`, `.Restore`
    (Escape / backdrop) puts back `s.theme_original`, including an imported theme palette.
  - `app/main.blood` drives the 200 ms preview rest with `sh.every("theme-preview", 50 ms, .ThemeTick)`
    while the picker is open and closes/restores it from the global Escape handler.
  - `app/view.blood` draws it with `aorta.palette.theme_picker_view` beside `palette_view`.
- `App.next_theme` cycles the 22-name `builtin_names()` list (Dark 2026 -> Light 2026 -> ...).
- Themes are parsed once and cached in `App.theme_cache` (`LoadedTheme { theme, matcher, imported }`):
  built-ins on first use, imported themes at startup. `syntax_theme` is the active
  `aorta.textmate.ThemeMatcher` (tokenColors trie, semanticTokenColors, default foreground and
  bracket pool). No theme JSON or rule parsing runs per line or frame.
- The chosen theme is saved as VS Code's `workbench.colorTheme` in `<data>/User/settings.json`
  when the picker applies it (comment/unknown-key preserving via `aorta.settingsui.set_json_value`).
  `settings_load_at` applies a saved value at startup, so an existing user choice (including
  "Dark Modern" or "Light 2026") is kept; an absent or unknown value leaves the window's palette
  alone, so fresh installs stay on Dark 2026. `Smoke-Theme.ps1` drives the shared picker through
  all 32 full themes.
- Imported themes are serialized (includes resolved, tokenColors + semanticTokenColors) to
  `<data>/User/themes/<name>.json` and reloaded at startup into the cache and the picker; an
  imported theme stays active across a restart.
- `window.autoDetectColorScheme` with `workbench.preferredDarkColorTheme` /
  `workbench.preferredLightColorTheme` follows the OS mode live (Windows `AppsUseLightTheme`, polled
  at 250 ms only while the app runs; `AORTA_SYSTEM_COLOR_SCHEME=light|dark` overrides for tests).
- `app/look_adapter.blood` maps Dark 2026 and Light 2026 palettes to their chrome colour sets.
- Code syntax colours come from `aorta.textmate`: every theme's own resolved `tokenColors`
  (scope lists, parent selectors, specificity, fontStyle bits) and `semanticTokenColors` through
  the runtime ThemeTrie matcher. The lexer records a scope-chain path per span; on a theme change
  the visible rows and minimap range recolour synchronously from those paths, and the remaining
  cached rows are swept in 64-row background slices by `syntax_poll`. Measured switch to Monokai
  with 56 cached Go rows: about 4.5 ms to first new frame; one loaded Monokai theme ≈ 46 KB
  (matcher ≈ 12.6 KB + parsed rules/table).
- Bracket pair colours come from each theme's `editorBracketHighlight.foreground1..6` (transparent
  entries skipped, level % pool length) and `editorBracketHighlight.unexpectedBracket.foreground`,
  with VS Code's editorColorRegistry defaults (dark gold/orchid/blue, light blue/green/brown,
  HC-dark third `#87CEFA`) when the theme sets none; brackets are skipped in comments/strings and
  the stack persists across lines.
- Unicode-highlight boxes all use the theme's `editorUnicodeHighlight.border` (falling back to
  `editorWarning.foreground`), cached as `App.unicode_box`; verified in the screenshots: dark
  `#CCA700`, light `#BF8803`, Dark High Contrast `#FFD370` for every box.
- To use the typed colours in new drawing code, hold a `Theme` (or `ThemePicker.preview`) in runner
  state and convert `Rgb` with `ui.Color.from_rgb(c.to_u32(), 1.0)`; `Theme` is `std.Storable`.
- Imported theme files: `vscode.load_theme(path)` then `themes.from_vscode_full(move th, fallback)`.
- The data-only `ThemePicker` model in this module remains available for tests; the app uses the
  shared `aorta.palette.ThemePicker` instead.

## Swatch demo

`mods/themes/demo.blood` (`aorta.themes.demo.main`):

```
tools\hb.ps1 -Lane themes -Mods vscode build aorta.themes.demo --dev -o .blood\themes.exe
.blood\themes.exe
```

Screenshots of the demo are in `mods/themes/screenshots/` (`dark-2026.png`, `light-2026.png`,
`aorta-blood.png`). The window opens on Dark 2026 and shows the theme name, kind, editor/sidebar/accent colours, contrast check totals, then
four columns of swatches: chrome parts (activity bar, side bar, title bar, tabs, panel, status bar,
notifications), editor/find/lists/inputs/controls/menus, quick input/diff/git/debug/terminal/
notifications, and all 28 code token classes plus the 16 ANSI colours. Keys: Left/Right/Up/Down
live-preview the previous/next built-in through `ThemePicker` (contrast totals update too), Enter
applies, Esc cancels back to the committed theme.

## Test command and output

From `Aorta\`:

```
powershell -NoProfile -ExecutionPolicy Bypass -File tools\hb.ps1 -Lane themes -Mods vscode check mods\themes
ok: check

powershell -NoProfile -ExecutionPolicy Bypass -File tools\hb.ps1 -Lane themes -Mods vscode test mods\themes --engine native
ok listed=0 picked=28 executed=28 passed=28 failed=0 skipped=0 refused=0
```

The 17 legacy tests now assert the 22-name order (Dark 2026 and Light 2026 defaults after Aorta
Blood, Dark Modern kept as a choice) and real 2026 palettes. The 11 new tests in `full_tests.blood` cover: the generated
default table (462 ids, no duplicates, dark/light/hc values from upstream base colours and list
defaults, null defaults); theme kind helpers and `std.Storable`; Dark 2026 and Light 2026 exact
colours and every typed UI part; Dark Modern / Light Modern / Dark+ / Light+ / high contrast values
and inherited token rules (bold, italic, underline, strikethrough and `style_for_scope`); Aorta
Blood and all legacy/upstream built-ins with filled fields; token colours and styles from upstream
`tokenColors`; `from_vscode_full` on a hand-written theme including alpha compositing and rule
layering; hc-light/hc-black default selection; `ThemeSetting` system/fixed resolution; picker
entries, live preview, wrap stepping, filter, confirm/cancel and custom entries; contrast ratios,
passing core themes, a failing theme and `ensure_contrast`/`ensure_contrast_color`.

`mods/vscode` has a 14th test: "vscode.load_theme imports real VS Code 1.151 theme JSON with include
chains" using copies in `mods/vscode/fixtures/vscode/` (dark_modern -> dark_plus -> dark_vs,
2026-dark/light chains, hc_black, hc_light, monokai, solarized dark).

## Known gaps

- The generated default table covers the assigned upstream files (`src/vs/platform/theme/common`
  and `src/vs/workbench/common/theme.ts`). Defaults registered elsewhere (for example
  `editorLineNumber.*` and `editorGutter.*` in `src/vs/editor/common/core/editorColorRegistry.ts`,
  `gitDecoration.*` in the SCM contribution, `debugIcon.*`/`debugTokenExpression.*` in the debug
  contribution and `terminal.ansi*` in the terminal contribution) are not in the table; they come
  from the real theme JSON when the theme sets them, otherwise from the fallback UI (terminal ANSI
  uses VS Code's `terminalColorRegistry` defaults). Imported themes that omit those keys therefore
  keep the fallback's values rather than VS Code's base defaults.
- `semanticTokenColors` are parsed, saved with imported themes and resolved by the runtime matcher;
  the app has no LSP semantic-token stream yet, so they are exposed through
  `ThemeMatcher.semantic_style` and tested there. `.tmTheme` `tokenColors` strings are still not
  imported.
- `Theme.style_for_scope` layers the imported rules with `scope_matches` (dotted prefixes, descendant
  words, `-` exclusions, `*`); `L:`/`B:` priority prefixes are not interpreted. The TextMate runtime
  matcher handles parent selectors, `>` direct parents, scope lists, specificity and fontStyle.
- Translucent table colours are composited over the editor background in `Theme.color()`. For
  typed UI fields the surface each field belongs to is used; theming exactness for custom themes
  that leave many keys unset depends on the generated defaults above.
- The picker model itself does not save the chosen theme; the app persists picker Apply as
  `workbench.colorTheme` in User settings. Imported themes are stored under `<User>/themes/` and
  reloaded at startup; deleting that file or renaming the theme drops it.
- `full_builtin` still parses embedded JSON on direct calls; the app's `theme_cache` parses each
  built-in/imported theme once per session and reuses its cached `Theme` and matcher.
- Chrome/workbench colours for themes other than Dark 2026 and Light 2026 come from the legacy
  palette/chrome adapter rather than every full `Theme.ui` table entry; code tokens, bracket colours
  and Unicode boxes use the full theme.
- Light/dark following watches Windows `AppsUseLightTheme` live when
  `window.autoDetectColorScheme` is true; the picker's own entry list still groups by the static
  theme kinds, and high-contrast auto-detection (`window.autoDetectHighContrast`) is not wired.
- Screenshots in `mods/themes/screenshots/`: `app-hessian-{dark-2026,light-2026,monokai,solarized-dark,high-contrast}.png`
  (1600x1000, hessian.go). `36-light-theme.png` in the VS Code reference shows Light-Modern-like
  token colours (`#0000FF` keyword, `#795E26` function); ours uses the real `2026-light.json`
  tokenColors (`#CF222E`, `#8250DF`) per the default-theme correction. HC black tokens/brackets
  match the reference (keywords `#569CD6`, functions `#DCDCAA`, variables `#9CDCFE`).
