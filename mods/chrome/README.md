# aorta.chrome

Window pieces around the editor: title bar, activity bar, tab strip, breadcrumbs, status bar,
Explorer sidebar, panel header, empty state, context menu, colours and paint helpers. Plain
Blood over `ui` / `ui.app`; sizes and colours come from VS Code 1.151's CSS and the 2026 themes
(see `colors.blood`: status bar 33px, tabs 32px, title bar 35px, activity bar 48px, side bar
300px).

Notifications, modal dialogs and hover tooltips live in **`aorta.notices`** (toasts, center,
bell, unsaved/confirm/input/trust dialogs, delayed hovers). Chrome views only report tooltip
targets through `Tip` acts on their act enums (`ActivityAct`, `TitleAct`, `StatusAct`,
`SideAct`); the app routes them into `aorta.notices.Hovers`.

## Files

- `colors.blood` - `Colors` for Dark Modern, Dark 2026, Light 2026 and generated palettes.
- `look.blood`, `paint.blood`, `icons.blood` - palette mapping, flat paint helpers
  (`fill_box`, `outline_box`, `text_on`, `fit_text`, `overlay_button`, `upper`) and icon slots
  (real codicons through `aorta.icons`).
- `titlebar.blood` - `title_bar_view`, `TitleBar`, `TitleAct` (menus, history arrows, command
  center, layout actions, window controls, tooltip targets).
- `activity.blood` - `activity_bar_view`, `ActivityBar`, `ActivityAct` (Modern card and classic
  column, badges, tooltip targets).
- `tabstrip.blood` - `tab_strip_view`, `TabStrip`, `TabAct` (32px tabs, Seti icons, close on
  hover, overflow arrows).
- `statusbar.blood` - `status_bar_view`, `StatusBar`, `StatusAct` (33px bar, pills, overflow,
  tooltip targets).
- `sidebar.blood` - `sidebar_view` / `side_header_view` / `side_sections_view`, `SideBar`,
  `SideAct`, virtualized trees, section and header action buttons with tooltip targets.
- `panel.blood` - `panel_header_view`, `PanelHeader`, `PanelAct`.
- `breadcrumbs.blood`, `empty.blood`, `menu.blood`, `welcome.blood`, `quick.blood`.
- `layout_demo.blood` - `aorta.chrome.layout_demo.main`: full fake editor window for
  screenshots and pointer/keyboard checks.

## Building and tests

```powershell
tools\hb.ps1 -Lane chrome -Mods icons,themes,vscode test mods/chrome --engine native
tools\hb.ps1 -Lane chrome -Mods icons,themes,vscode build aorta.chrome.layout_demo --dev -o .blood\layout-demo.exe
.\.blood\layout-demo.exe --size 1200x780 --shot out.png --theme dark
```

The layout demo needs `codicon.ttf` and `seti.ttf` beside it.

## Credits

Translated and modified from RSCode, (c) 2026 Artur Rok, Apache-2.0, where a file says so;
colours and metrics follow VS Code (MIT). Real icon fonts: codicons (CC BY 4.0), Seti (MIT).
