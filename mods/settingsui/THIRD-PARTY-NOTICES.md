# aorta.settingsui — source credits (merge into the shipped THIRD-PARTY-NOTICES.md)

This module is built from Visual Studio Code (MIT) and RSCode (Apache-2.0).

- `format.blood`, `search.blood`, `tree.blood`, `page.blood`, `tests_port.blood` are ported from
  Visual Studio Code 1.151.0 `src/vs/workbench/contrib/preferences/...` and `src/vs/base/common/filters.ts`.
  Copyright (c) Microsoft Corporation. Licensed under the MIT License (text in the repository's
  THIRD-PARTY-NOTICES.md).
- `view.blood`, the modal shell and the demo data shape are translated and modified from RSCode v1.151.0.5
  `native/crates/app/src/workbench/settings_editor_view.rs` and
  `native/crates/app/src/workbench/settings_editor_view/{list_widget,search_suggest}.rs` and Visual Studio Code 1.151.0
  `src/vs/workbench/browser/parts/editor/{modalEditorPart.ts,media/modalEditorPart.css}` and
  `src/vs/workbench/contrib/preferences/browser/media/settingsEditor2.css` (sizes and colour keys), plus the 2026
  dark/light theme colour values from `extensions/theme-defaults/themes/2026-{dark,light}.json` (MIT). Portions not yet
  translated). Copyright (c) 2026 Artur Rok. Licensed under the Apache License, Version 2.0; RSCode's NOTICE.txt
  applies (texts in the repository's THIRD-PARTY-NOTICES.md).
