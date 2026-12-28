# Third-party notices for `aorta.icons`

The app's root `THIRD-PARTY-NOTICES.md` should carry the entries below. The full licence texts
are shipped in `mods/icons/assets/licenses/`.

## @vscode/codicons 0.0.46-54 (font version 1.15)

- `mods/icons/assets/codicon.ttf` — redistributed unmodified from
  `upstream/codicons/package/dist/codicon.ttf` (package version 0.0.46-54).
- Icon artwork and font: Copyright (c) Microsoft Corporation and contributors. Licensed under
  the Creative Commons Attribution 4.0 International Public License (CC BY 4.0). Full text:
  `mods/icons/assets/licenses/codicons-LICENSE.txt`.
- Code (the code-point registry read from `src/vs/base/common/codiconsLibrary.ts` and
  `codicons.ts`): MIT License, Copyright (c) Microsoft Corporation. Full text:
  `mods/icons/assets/licenses/codicons-LICENSE-CODE.txt`.
- Changes: none to the font. Only icon ids and code points are stored in
  `mods/icons/catalogue.blood` (no source code was copied).

## vscode-theme-seti and Seti UI (file icons)

- `mods/icons/assets/vs-seti-icon-theme.json` — `extensions/theme-seti/icons/vs-seti-icon-theme.json`
  from VS Code 1.151.0 (`vscode-theme-seti`, MIT License, Copyright (c) Microsoft Corporation).
- `mods/icons/assets/seti.ttf` — format conversion of `seti.woff` (WOFF 1.0 to plain sfnt
  TrueType, checksums fixed up; no glyph outlines changed). The icons come from Seti UI:
  Copyright (c) 2014 Jesse Weed, MIT License. The notice text is
  `mods/icons/assets/licenses/seti-ThirdPartyNotices.txt`.
- Changes: font container format only. The theme JSON is unmodified.

## RSCode v1.151.0.5 (mapping algorithm)

- `mods/icons/seti.blood` and the table generator `mods/icons/tools/gen_icon_data.mjs` translate
  the lookup of `native/crates/app/src/file_icons.rs`:
  "Translated to Blood from RSCode v1.151.0.5 native/crates/app/src/file_icons.rs.
  Copyright (c) 2026 Artur Rok. Apache License 2.0. Modified."
- The same lookup follows VS Code 1.151.0 `src/vs/editor/common/services/getIconClasses.ts` and
  `src/vs/workbench/services/themes/browser/fileIconThemeData.ts`:
  Copyright (c) Microsoft Corporation. MIT License (see the root notices for the MIT text).
- `mods/icons/symbol_icons.blood` and `symbol_data.blood` translate
  `native/crates/app/src/symbol_icons.rs` (Copyright (c) 2026 Artur Rok, Apache License 2.0,
  modified) and VS Code 1.151.0 `symbolIcons.ts` / `symbolIcons.css` / `suggestWidget.ts`
  (Copyright (c) Microsoft Corporation, MIT License).

## No marks

No Visual Studio Code, Microsoft or Copilot logo, product name or branding is included in this
module: the two font files contain icon glyphs only, and the demo and README use the Aorta name
and our own text.
