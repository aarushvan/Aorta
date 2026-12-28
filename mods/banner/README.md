# aorta.banner

The workbench banner part under the title bar, ported from VS Code 1.151.0
`workbench/browser/parts/banner/bannerPart.ts` and `media/bannerpart.css`, and RSCode
`workbench/banner.rs` (and its tests in `workbench/banner/tests.rs`).
Header on `banner.blood`: translated and modified from RSCode (Apache-2.0), ported from VS Code (MIT).

## State and `ui.app.Runner`'s `S`

`Banner` is plain data (strings, `Vec`, `Option<u64>`, `bool`); it has no handles, files,
processes, closures or timers, and works inside the app's `std.Storable` `S`. `BannerItem`,
`BannerLink`, `BannerIcon` and `BannerAct` are plain too. No exit call.

## Exact calls

Every frame, directly under the title bar slot and above the rest of the workbench (draw the
node even when empty? no: draw it only while `height() > 0`):

```blood
let look = aorta.banner.BannerLook {}          // Dark 2026 defaults; override from the theme
aorta.banner.banner_part(mut v, "banner", s.banner, width, look, |act| Msg.Banner { act })
```

`banner_part` draws `height()` points (26) while an item is active; the caller reserves
`aorta.banner.BANNER_HEIGHT` only when `Banner.height() > 0.0`, so the editor moves down by 26
while the banner shows and closes up when it hides. `BannerAct` is either `.Link { index }`
(0 = Manage, 1 = Learn More for the Restricted Mode banner) or `.Close`; resolve links through
`Banner.link_href(b, index)` (never run a link from the banner itself).

On input / state changes:

- Show or replace an item: `s.banner.show(item)` (`BannerItem` with the same id updates in place;
  replacing the active item or changing which item is active resets the focused action index like
  upstream `renderActiveItem`, while an already focused part keeps focus; a higher `priority` wins,
  the latest on a tie).
- Hide without remembering: `s.banner.hide(id)`; close (hides and blocks that id this session):
  `s.banner.close(id)`. VS Code's close also runs the item's `onClose`: for the Restricted Mode
  banner (`id == "workbench.banner.restrictedMode"`), call `s.trust.dismiss_banner()` and persist.
- Keyboard: `s.banner.focus()` / `focus_part()` on focus/Escape (both clear the focused action);
  `focus_next()` (Right/Down) and `focus_previous()` (Left/Up) focus the part, move through the
  links and the close button and wrap;
  `activate_focused()` returns the `BannerAct` for Enter/Space. The focused link/close button gets
  a 1-point `focusBorder` outline in `banner_part`. Ids for app focus commands:
  `banner_link_id(at, index)` and `banner_close_id(at)`.
- `s.banner.blur()` when focus leaves.
- Accessibility: `s.banner.aria_label()` is `ariaLabel` when set, else the message;
  `BannerItem.close_text()` is `closeLabel` or `Close Banner`.
- Close bookkeeping: `s.banner.close_count()` and `s.banner.last_closed()` count/name closed items
  (the upstream `onClose` call), and `s.banner.item_count()` is the number of stored items.

`BannerLook` fields and their theme keys (Dark 2026 defaults): `background` (banner.background =
list.activeSelectionBackground `#FFFFFF22` over `#121314` -> `#323334`; drawn opaque), `foreground`
(list.activeSelectionForeground `#ededed`), `icon_foreground` (editorInfo.foreground `#3794FF`),
`focus_border` (focusBorder `#3994BCB3`), `hover_background` (toolbar.hoverBackground),
`neutral_background` (sideBar.background), `neutral_foreground` (foreground `#bfbfbf`),
`neutral_border` (contrastBorder), `border` (the crisp 1-point bottom edge of the normal banner).

Constants in `banner.blood` carry their CSS selector: height 26, font 12, icon container padding
0 6 0 10 and 16-point icon (omitted when the item has no icon, keeping the 10-point inset),
message right padding 8, action container padding 0 10 0 6, link margin-left 12 and padding 3,
close button 22x16 radius 4 with a quiet 12-point close glyph, bottom border 1 point.

## Tests

```
Aorta\tools\hb.ps1 -Lane ds_banner -Mods banner test mods/banner --engine native
```

Icons and links: the shield/warning/close are real codicon glyphs through `aorta.icons` (both
fonts registered beside the exe via `aorta.icons.register_fonts`); banner links carry their
`bannerpart.css` underline (1px line under the label) and a hover fill, with the accessible hit
button on top. Background is opaque `#373839` (Dark 2026 `list.activeSelectionBackground` over
`#18191A`) with a full-width 1-point `#555555` bottom border; `banner_part` borrows the active item
in place and measures links without a per-frame `Vec`.

Upstream test mapping (all 2 tests of VS Code 1.151.0
`src/vs/workbench/test/browser/parts/banner/bannerPart.test.ts`, suite `BannerPart`) is in
`mods/banner/banner_upstream_tests.blood`, one Blood test per upstream test with the same title:
`updates same-id content and actions without accumulating old DOM or losing banner focus` and
`preserves higher-priority notices and restores the latest pending banner after hide or close`.
The original Blood tests in `banner.blood` remain as extras (priority/tie ordering, keyboard wrap,
empty banner, unknown link).

## Known gaps

- The 1px focus outline around the whole banner while the banner part has keyboard focus (seen in
  the reference) is not drawn; individual focused links/close get the 1px focusBorder outline.
- The app installation-folder warning banner (`appRootWarning.banner`) is not part of this module;
  show it as another `BannerItem` with `priority: 0` (later than Restricted Mode wins ties).
- No demo entry of its own; `aorta.trust.demo.main` draws the banner in context.
