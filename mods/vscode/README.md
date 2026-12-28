# aorta.vscode

Data-only VS Code import: a JSONC parser for profile files and a color theme importer for
`.json`/`.jsonc` themes, including chains, installed-extension discovery, `colors`, `tokenColors`,
scope matching and simple scope resolution. Nothing from an extension is executed.

The real-theme tests use copies of VS Code 1.151.0's MIT-licensed default and built-in theme JSON
in `fixtures/vscode/` (`2026-dark.json`, `2026-light.json`, `dark_modern.json`, `dark_plus.json`,
`dark_vs.json`, `light_modern.json`, `light_plus.json`, `light_vs.json`, `hc_black.json`,
`hc_light.json`, `monokai-color-theme.json`, `solarized-dark-color-theme.json`); see
`THIRD-PARTY-NOTICES.md` at the repository root. `Dark 2026`/`Light 2026` include the Modern,
Plus and Visual Studio files, so loading them exercises real include chains.

## What works

- **JSONC**: BOM, `//` and `/* */` comments, trailing commas in objects and lists, escaped strings
  with UTF-16 surrogate pairs, duplicate keys with the last one winning, and line/byte-column
  errors. Deep nesting is refused at depth 64.
- **Color themes**: parses `name`, `type`/`uiTheme`, `include`, `colors` and `tokenColors` rules.
  Colors accept `#RGB`, `#RGBA`, `#RRGGBB` and `#RRGGBBAA`. Token rules accept `name`,
  `scope` as one comma-separated string or an array of strings, and `settings` with
  `foreground`, `background` and `fontStyle`.
- **Include inheritance**: `load_theme` follows `include` relative to the file naming it, supports
  chains, detects cycles, refuses chains deeper than 32 files, and reports the failing path.
  The included theme supplies the base colors and token rules; each including file overrides
  matching color keys, appends its token rules (later rules win), and overrides a non-empty name
  or type. Invalid colors, invalid token entries and unsupported `.tmTheme` references become
  entries in `Theme.warnings` prefixed with the file path.
- **Installed discovery**: `discover_themes(root)` scans immediate subfolders of a VS Code
  extensions folder (for example `<home>/.vscode/extensions`), reads each `package.json` with the
  JSONC parser, and returns every `contributes.themes` entry whose theme file exists. Hidden
  folders, `node_modules`, malformed manifests and other packages are skipped.
- **Scope matching**: selectors may list comma-separated scopes, use dotted prefixes (`comment`
  matches `comment.line.double-slash`), descendant words (`source.blood string.quoted`), `*`, and
  `-name` exclusions. `resolve_token` applies matching rules in order; a rule replaces only the
  fields it sets, and `fontStyle: ""` clears bold/italic/underline/strikethrough.
- **State**: there is no UI, no per-frame work, no input handling and no linear resource. A loaded
  `Theme`, the `Vec<InstalledTheme>` list and an optional error are plain owned data, so the app
  may keep them in the `S` type of `ui.app.Runner.next` (`std.Storable`) without handles outside it.
  Paths are passed to `needs { std.sys.Fs }` calls only when the user imports or discovers themes.

## API

All public items are in `namespace aorta.vscode` (`mods/vscode/jsonc.blood` and
`mods/vscode/theme.blood`).

### JSONC

- `parse_jsonc(text: str) -> Json fails { JsonError }`
- `Json.member(j: Json, key: str) -> Option<Json>` — last duplicate wins.
- `Json.kind(j: Json) -> str`
- `line_column(text: str, offset: u64) -> (u64, u64)`
- Types: `Json`, `JsonMember`, `JsonError { reason, line, column }`

### Theme types

- `Color { r, g, b, a: u8 }` (`@derive(Copy, Eq)`)
- `ColorEntry { key: str, color: Color }`
- `FontStyle { bold, italic, underline, strikethrough: bool }`
- `TokenRule { name: str, scopes: Vec<str>, foreground: Option<Color>, background: Option<Color>, font_style: Option<str> }`
- `TokenStyle { foreground: Option<Color>, background: Option<Color>, font_style: Option<str>, font: FontStyle }`
- `Theme { name, theme_type, colors, token_colors, include, warnings, source }`
- `ThemeError { path, reason, line, column }` (`line`/`column` are 0 for file and include errors)
- `InstalledTheme { label, ui_theme, path, extension }`

### Parsing and resolving (no file access)

- `parse_color(text: str) -> Option<Color>`
- `Color.hex(c: Color) -> str` — `#RRGGBB`, or `#RRGGBBAA` when alpha is not 255.
- `parse_font_style(text: str) -> FontStyle`
- `scope_matches(selector: str, scope: str) -> bool`
- `TokenRule.matches(r: TokenRule, scope: str) -> bool` — a rule with no scopes matches everything.
- `Theme.color(t: Theme, key: str) -> Option<Color>`
- `resolve_token(t: Theme, scope: str) -> TokenStyle`
- `parse_theme(text: str) -> Theme fails { ThemeError }` — pure; records `include` but does not follow it.
- `ThemeError.text(e: ThemeError) -> str` — one-line message for the UI.
- `resolve_include(from_file: str, include: str) -> str`
- `slash_path(path: str) -> str`

### Files and discovery (needs `std.sys.Fs`)

- `load_theme(path: str) -> Theme fails { ThemeError }`
- `discover_themes(root: str) -> Vec<InstalledTheme>` — never fails; a missing root yields an empty list.
- `read_extension_themes(extension_dir: str, extension: str) -> Vec<InstalledTheme>`

### Call pattern in the app

- Startup: optionally call `discover_themes(extensions_root)` once, on a worker or after a user
  action, and list the returned labels in the theme picker.
- On theme choice: call `load_theme(entry.path)` (or a path from the user); on failure show
  `ThemeError.text(err)`; on success apply `Theme.color("editor.background")`, etc., and use
  `resolve_token(theme, scope)` per token class. Show `Theme.warnings` as ignored items.
- Each frame: no calls needed; hold the selected `Theme` in `S`.
- On input: none.
- On exit: nothing to close.

## Test command and output

```
Aorta\tools\hb.ps1 -Lane vscode check mods/vscode
ok: check

Aorta\tools\hb.ps1 -Lane vscode test mods/vscode --engine native
ok listed=0 picked=14 executed=14 passed=14 failed=0 skipped=0 refused=0
```

Tests cover JSONC parsing and errors, color formats, scope selectors and exclusions, theme
colors and token rules, warnings, resolution order and font reset, a three-file include chain,
missing include / cycle / malformed file errors, installed theme discovery against throwaway
extension folders, and importing the real VS Code 1.151 theme files in `fixtures/vscode/` with
their include chains (Dark Modern -> Dark+ -> Visual Studio Dark; Dark 2026 / Light 2026 ->
Modern -> Plus -> Visual Studio; high contrast; Monokai; Solarized Dark), including inherited
colours and `fontStyle` bold/italic/underline/strikethrough. Temporary folders are created under
the lane workspace and removed on exit.

To turn a loaded real theme into a full Aorta theme (all workbench colours, typed UI parts and
token styles), use `aorta.themes.from_vscode_full(theme, fallback)`; the raw `Theme` from
`load_theme`/`parse_theme` is unchanged and remains the data-only import API.

## Known gaps

- `tokenColors` may be a path to a TextMate `.tmTheme` XML/plist file in real themes; it is
  refused with a warning, not parsed.
- `semanticTokenColors` is not imported.
- Scope matching is prefix/word-based; `L:`/`B:` selector prefixes, capture groups and the full
  TextMate selector grammar are not interpreted. `resolve_token` is a rule-layer resolver, not a
  complete grammar theme matcher.
- Discovery covers extension `contributes.themes` entries, not VS Code's built-in themes.
- There is no UI panel; drawing the picker and applying colors stays in `app/`.
- `std.sys.IoError` details on a failed `load_theme` read are reported with the path only.
