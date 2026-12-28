# aorta.icons

The real icon set for the editor: VS Code's codicon font for the UI chrome and VS Code's real
Seti file-icon theme (font + mapping) for files. The earlier hand-drawn canvas icons are gone.
Every glyph comes from the two fonts in `assets/`, registered as `ui` app faces and drawn as
ordinary text leaves (`ui.View.text_box`) or `ui.PaintText` runs.

## Files

- `fonts.blood` — `FACE_CODICON`, `FACE_SETI`, `icon_fonts(dir)`, `register_fonts(runner, dir)`.
- `icons.blood` — `Icon` (63 legacy-compatible variants mapped to real glyphs), `Group`,
  `COUNT`, `from_index`, `index_of`, `name`, `codicon_name`, `seti_id`, `icon_face`,
  `codepoint`, `glyph`, `dark_rgb`, `group`, `group_title`, `for_folder`, `base_name`,
  `for_path`, `file_type_icon`, `color_for`, `all`.
- `seti.blood` — `FileIcon`, `file_icon(path, language_id, dark)`, `language_icon`,
  `seti_definition`, `FileIcon.tint`, `file_icon_id`, `file_icon_id_of`, lookup helpers.
- `symbol_icons.blood` — `symbol_codepoint(kind)`, `symbol_glyph(kind)`, `symbol_color(kind, dark, fg)`,
  `completion_codepoint(kind)`, `completion_glyph(kind)`, `completion_color(kind, dark, fg)`,
  `class_color`, `draw_symbol`, `draw_completion` (SymbolKind 0..25 and CompletionItemKind 0..28).
- `seti_data.blood`, `catalogue.blood`, `symbol_data.blood` — generated tables (do not edit by hand).
- `draw.blood` — `draw`, `draw_file`, `draw_seti`, `mark`.
- `demo.blood` — `aorta.icons.demo.main`: the sheet and the chrome sample.
- `draw_tests.blood`, `seti_tests.blood`, tests in `icons.blood` — native tests.
- `assets/` — `codicon.ttf`, `seti.ttf`, `vs-seti-icon-theme.json`, `licenses/`.
- `tools/gen_icon_data.mjs`, `tools/woff_to_sfnt.ps1` — data conversion scripts (see below).

## Shipping and registering the two fonts (app steps)

1. On Windows there is nothing to ship: both fonts are compiled into the program from
   `pkg/ui/win/icon_fonts.inc` (regenerate with `node mods/icons/tools/embed_fonts.mjs` after
   changing a font; `--check` fails when it is out of date). On other hosts, ship
   `assets/codicon.ttf` and `assets/seti.ttf` in the folder passed to `register_fonts`.
   `vs-seti-icon-theme.json` is not needed at runtime; it stays in the repo for the tests.
2. Right after creating the runner (before or after opening windows; `set_fonts` applies to live
   windows and is remembered for later ones), call once:

   ```blood
   aorta.icons.register_fonts(mut r, fonts_dir)
   // same as: r.set_fonts(aorta.icons.icon_fonts(fonts_dir))
   ```

   This adds `FACE_CODICON = ui.FACE_USER` (16) -> `embedded:codicon` or `fonts_dir/codicon.ttf` and
   `FACE_SETI = ui.FACE_USER + 1` (17) -> `embedded:seti` or `fonts_dir/seti.ttf` through `ui.app.FontSet` /
   `Runner.set_fonts` (`Window.font` on Windows: a DirectWrite in-memory file loader, so no
   system font install is needed). `demo.blood` does exactly this with `--assets <dir>` (default
   `mods/icons/assets`). Without the faces registered, glyphs fall back to the system UI font's
   boxes, so register before the first frame that draws an icon.
3. Nothing else is needed in `S` (`std.Storable`): the module keeps no state, handles, files,
   processes or exit call. Faces are process-wide per window and live in the runner/window.

## Per-frame draw calls

### Codicons (chrome): `draw`

```blood
aorta.icons.draw(mut v, "close-icon", .Close, 16.0, theme.col(s.pal.muted))
```

```blood
pub fn draw<Msg>(mut v: ui.View<Msg>, key: str, icon: Icon, size: f32, color: ui.Color)
```

Declares one text leaf (`size` x `size` points, `size <= 0` becomes 16) at the current layout
position, centred, at font size `size` in `FACE_CODICON`. Attach `v.on_click(msg)` right after for
an icon button. Codicon variants are real ids: `.Files` = `files` (24 pt in a 24 pt box is the
activity-bar size; 16 pt in tabs, title bar, status bar, notifications), `.RunDebug` = `debug-alt`,
`.Settings` = `gear`, `.Split` = `split-horizontal`, `.More` = `ellipsis`, `.Dirty` =
`circle-filled`, `.Branch` = `git-branch`, `.CurrentLine` = `debug-line-by-line`, `.CheckboxOn` =
`pass-filled`, `.CheckboxOff` = `circle-large-outline`, `.Breakpoint` / `.BreakpointDisabled` =
`debug-breakpoint` (0xEA71, VS Code colours it differently), `.BreakpointConditional` =
`debug-breakpoint-conditional`, `.BreakpointUnverified` = `debug-breakpoint-unverified`.

File-type variants (`.Blood`, `.Js`, ..., `.Default`, `.FolderClosed`, `.FolderOpen`) still exist
in `Icon` for catalogue compatibility: folders are the real `folder` / `folder-opened` codicons;
the others draw their real Seti glyph at 150% em in a `size` wide by `size * 1.5` tall leaf in
`color`. Prefer `draw_file` / `file_icon` for files so the colour and the 16 pt label box are right.

### Seti file icons: `file_icon` and `draw_file`

```blood
let fi = aorta.icons.file_icon(path, language_id, dark_theme)   // language_id "" when unknown
aorta.icons.draw_file(mut v, "file-icon", fi, aorta.icons.LABEL_PT, aorta.icons.LINE_H, theme.col(s.pal.text))
```

`draw_file` mirrors `iconlabel.css` `::before` / the real file icon theme: a 16 pt wide leaf as
tall as the label line (`LABEL_PT = 13`, `LINE_H = 22` by default), glyph em = `label_pt * 1.5`
(theme `fonts[0].size = "150%"`), left aligned, colour = the theme definition colour or the
`fallback` foreground. In a tab, breadcrumb or explorer row place it directly before the file
name (in the tab: icon, gap 6 pt, label, spacer, close button; in the breadcrumb: the icon right
before the last crumb). For a custom size: `draw_seti(mut v, key, codepoint, em_pt, w, h, color)`.

```blood
pub struct FileIcon { pub codepoint: u32, pub rgb: u32, pub def: u16 }   // Copy
pub fn file_icon(path: str, language_id: str, dark: bool) -> FileIcon
pub fn language_icon(language_id: str, dark: bool) -> Option<FileIcon>
pub fn FileIcon.tint(fi: FileIcon, fallback: ui.Color) -> ui.Color       // rgb 0 -> fallback
pub fn file_icon_id(fi: FileIcon) -> str                                 // "_json", "_go2", ...
```

`file_icon` is the port of RSCode's `file_icons.rs` / VS Code's `fileIconThemeData.ts` +
`getIconClasses.ts`: it resolves by CSS-like specificity over the theme JSON's associations:
the default `file` (2), `languageIds` (3, `jsonc` falls back to `json` when the section has no
`jsonc`), `fileExtensions` for every extension after each dot (4 + dots in the extension, +1 for
a `parent/ext` key), and `fileNames` (5 + dots in the name, +1 for a `parent/name` key). Ties go
to the later candidate; the `light` section is added after the base section with +1, so light
wins ties. Paths are matched ASCII case-insensitively on the last component with `/` or `\`
separators. Every file falls back to the theme's default icon (`_default` / `_default_light`).
The mapping allocates nothing per call.

`for_path(path)` is kept as the dark-theme lookup with no language id (same as
`file_icon(path, "", true)`); `for_path("x.go")` is `_default`, while
`file_icon("hessian.go", "go", true)` is `_go2` (the real GO glyph, colour `#519ABA`).
`color_for(icon, fallback)` gives the dark Seti colour for a file-type `Icon` variant and
`fallback` otherwise; for light theme use `file_icon(...).tint(fallback)`.

### Paint marks in an open container: `mark`

```blood
let _ = v.paint_text(aorta.icons.glyph(.Breakpoint), aorta.icons.mark(.Breakpoint, ui.Rect.new(2.0, y + 2.0, 12.0, 12.0), col(s.pal.accent)))
```

`mark(icon, at, color) -> ui.PaintText` is for gutter breakpoint dots, the current-line arrow and
similar marks inside an open row/col/stack (no node, no layout). Codicon glyphs are centred in
`min(w, h)`; Seti glyphs are left aligned at 150% of `min(w, h)`.

### Symbol and completion icons (Outline, breadcrumbs, suggestions)

```blood
aorta.icons.draw_symbol(mut v, "sym", symbol_kind, 16.0, dark, theme.col(s.pal.text))
aorta.icons.draw_completion(mut v, "kind", item_kind, 16.0, dark, theme.col(s.pal.text))
```

`symbol_icons.blood` is the port of RSCode's `symbol_icons.rs` / VS Code's `symbolIcons.ts` +
`symbolIcons.css`: each `SymbolKind` (0..25) and `CompletionItemKind` (0..28) maps to a real
codicon in `FACE_CODICON` and a colour class whose dark/light defaults are VS Code's
(`symbol_class` -> orange `#EE9D28`/`#D67E00`, purple `#B180D7`/`#652D90`, blue
`#75BEFF`/`#007ACC`, or the row foreground). Unknown kinds fall back to `symbol-property`.

## Catalogue (`Icon`, 63 variants, same order as before)

- **Activity bar (7):** `Files`, `Search`, `SourceControl`, `RunDebug`, `Extensions`, `Settings`,
  `Account` — 24 pt codicons in 48 pt slots (48 pt activity bar).
- **Debug (13):** `Continue`, `Pause`, `StepOver`, `StepInto`, `StepOut`, `Restart`, `Stop`,
  `Start`, `Breakpoint`, `BreakpointDisabled`, `BreakpointConditional`,
  `BreakpointUnverified`, `CurrentLine`.
- **General (23):** `ChevronUp`, `ChevronDown`, `ChevronLeft`, `ChevronRight`, `Close`, `Add`,
  `Edit`, `Trash`, `Refresh`, `CollapseAll`, `Split`, `More`, `Dirty`, `CheckboxOn`,
  `CheckboxOff`, `Error`, `Warning`, `Info`, `Branch`, `Bell`, `Terminal`, `NewFile`,
  `NewFolder`.
- **File types (20):** `FolderClosed`, `FolderOpen` (codicons `folder`, `folder-opened`), then the
  Seti definitions `Blood` `_default`, `Js` `_javascript`, `Ts` `_typescript`, `Json` `_json`, `Md`
  `_markdown`, `Html` `_html_3`, `Css` `_css`, `Py` `_python`, `C` `_c`, `Cpp` `_cpp`, `Rs` `_rust`,
  `Go` `_go2`, `Toml` `_config`, `Yaml` `_yml`, `Image` `_image`, `Lock` `_default`, `Git` `_git`,
  `Default` `_default`. Use `file_icon(...)` for real files: the theme has 383 definitions and
  `_default` depends on the file's language id.

`name(icon)` returns the real glyph name (`"files"`, `"debug-alt"`, `"gear"`, `"_javascript"`);
`codicon_name(icon)` returns the codicon id or ""; `seti_id(icon)` the Seti definition id or "";
`codepoint(icon)` the glyph code point; `glyph(icon)` a one-scalar UTF-8 string;
`icon_face(icon)` is `FACE_CODICON` or `FACE_SETI`.

## Look target: sizes, weights, spacing (the app's look adapter draws from these)

- Activity bar: 48 pt wide, items 48 x 48 pt, codicons 24 pt (the codicon font's own stroke
  weight is what gives the target's thin outline look), active item foreground, others muted;
  account and gear at the bottom in 48 pt slots (VS Code order: account, then gear).
- Title bar: 35 pt; back/forward `chevron-left` / `chevron-right` 16 pt in 26 pt slots; centred
  420 x 26 pt search box with `search` 14 pt + "Search"; layout buttons 16 pt in 28 pt slots.
- Tabs: 35 pt strip; icon then label on one centre line: real Seti icon in a 16 pt wide, 22 pt
  high box with em = 13 * 1.5 = 19.5 pt, gap 6 pt to a 13 pt label, `close` 16 pt in a 20 pt
  slot after a flex spacer, 10 pt left / 8 pt right padding; tab actions `split-horizontal` then
  `ellipsis` 16 pt in 28 pt slots.
- Breadcrumb: 24 pt row, 12 pt labels, `chevron-right` 14 pt separators with 4 pt gaps, and the
  real Seti file icon (em = 12 * 1.5 = 18 pt, 16 x 22 pt leaf) directly before the last crumb.
- Notification: 12 pt padding, `info` 16 pt (blue foreground), `gear` and `close` 16 pt at the
  top right, 12 pt body text, primary/secondary buttons 26 pt high.
- Status bar: 22 pt; error/warning icons 15 pt before their counts, right side Ln/Col, Tab Size,
  encoding, line ending, language icon + name, `bell` 16 pt; 10 pt gaps.

## Licences and credits

- Codicons (`assets/codicon.ttf`): `@vscode/codicons` 0.0.46-54 (font version 1.15). Icons
  CC BY 4.0, code MIT. Licence texts: `assets/licenses/codicons-LICENSE.txt`,
  `assets/licenses/codicons-LICENSE-CODE.txt`.
- Seti file icons (`assets/seti.ttf` converted from `seti.woff`, `assets/vs-seti-icon-theme.json`):
  `vscode-theme-seti` (MIT) with icons from Seti UI, Copyright (c) 2014 Jesse Weed (MIT).
  Notice: `assets/licenses/seti-ThirdPartyNotices.txt`.
- Mapping algorithm translated from RSCode v1.151.0.5 `native/crates/app/src/file_icons.rs` and
  `symbol_icons.rs` (Copyright (c) 2026 Artur Rok, Apache License 2.0; modified) and VS Code
  1.151.0 `fileIconThemeData.ts` / `getIconClasses.ts` / `symbolIcons.ts` / `symbolIcons.css`
  (Copyright (c) Microsoft Corporation, MIT).
- `mods/icons/THIRD-PARTY-NOTICES.md` holds the exact text to append to the root
  `THIRD-PARTY-NOTICES.md`. No Visual Studio Code, Microsoft or Copilot logos are shipped.

## Data conversion (no new tools installed)

```powershell
# 1. seti.woff (WOFF 1.0) -> seti.ttf (plain sfnt TrueType, checksum fixed up), pure .NET:
powershell -NoProfile -ExecutionPolicy Bypass -File mods/icons/tools/woff_to_sfnt.ps1 `
  -In <root>/upstream/vscode/extensions/theme-seti/icons/seti.woff -Out mods/icons/assets/seti.ttf
# 2. real code points + theme JSON -> catalogue.blood / seti_data.blood (Node, checks the fonts' cmaps):
node mods/icons/tools/gen_icon_data.mjs <root>/upstream/codicons/package/dist `
  <root>/upstream/vscode/src/vs/base/common/codiconsLibrary.ts `
  <root>/upstream/vscode/src/vs/base/common/codicons.ts `
  <root>/upstream/vscode/extensions/theme-seti/icons/vs-seti-icon-theme.json `
  mods/icons/assets/seti.ttf mods/icons
```

`gen_icon_data.mjs` refuses to write tables if a code point is missing from the font's cmap.

## Demo

```powershell
tools\hb.ps1 -Lane icons build aorta.icons.demo --dev -o .blood/icons-demo.exe
.blood\icons-demo.exe --shot .blood\icons-sheet-1x.png                         # all 63 at 16/24, dark + light
.blood\icons-demo.exe --view chrome --shot .blood\icons-chrome-1x.png          # look-target chrome sample
.blood\icons-demo.exe --view chrome --shot .blood\icons-chrome-2x.png --scale 2
.blood\icons-demo.exe                                                          # interactive sheet
```

`--assets <dir>` overrides the font folder (default `mods/icons/assets` relative to the working
directory). `--zoom 1250` / `1500` render at 125% / 150% device scale.

## Tests

```powershell
tools\hb.ps1 -Lane icons check mods/icons
tools\hb.ps1 -Lane icons test mods/icons --engine native
```

Real output: `ok listed=0 picked=21 executed=21 passed=21 failed=0 skipped=0 refused=0`.

What the 21 tests cover:

- catalogue bijection and real names/code points, `for_path`, `file_type_icon`, `color_for`;
- symbol icons: 26 SymbolKind and 29 CompletionItemKind code points and colour classes, dark and
  light defaults;
- font registration (`icon_fonts`, `register_fonts`) from the shipped assets;
- headless GPU frames: all 45 codicon variants at 24 pt draw ink at 100% and 200%; all 383 Seti
  definition glyphs draw ink through `FACE_SETI`; `mark`, `draw_file` (blue GO ink before the
  label); clickable icon leaf; no panics on degenerate rects;
- whole-JSON Seti tests reading `assets/vs-seti-icon-theme.json` with `std.json`: every one of
  the 383 definitions matches glyph, colour and id; generated table sizes and keys equal the JSON
  (base and light); every extension key, file name key and language id in the JSON (base and
  light) resolves to its icon; default file icon, case-insensitivity, `jsonc -> json` fallback,
  reference explorer cases, colours, `_todo` (colourless definition).

## Known gaps

- Seti has no folder associations in `vs-seti-icon-theme.json`; `folder_icon` is not provided and
  `Icon.FolderClosed` / `.FolderOpen` use the real `folder` / `folder-opened` codicons for callers
  that want a folder glyph. `for_folder(open)` still returns those variants.
- `parent/extension` and `parent/name` theme keys are implemented but the shipped JSON contains
  none, so that branch has no data-driven test.
- High-contrast Seti sections are not in the JSON and not modelled; only dark (base) and light.
- `draw_file` draws the glyph at the line's baseline (the host centres the em box in `line_h`);
  it does not reproduce Chromium's device-pixel half-leading floor to the sub-pixel.
- `draw` for the legacy file-type `Icon` variants uses the dark theme definition colour only via
  `color_for`; use `file_icon` + `draw_file`/`tint` for light theme.
- The status bar language item in the look target shows a grey `{}` glyph; the real Seti
  `language_icon("go", true)` is the blue GO mark, which is what the chrome sample draws.
