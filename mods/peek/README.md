# aorta.peek

Shift+F12 requests references including the declaration. Alt+F12 requests definitions.
Both use the active language server and display results in an editor view zone.
The left pane previews the selected range. The right pane groups source lines by file.
Up/Down and Shift+F4/F4 cycle through locations, Enter opens one, and Escape restores the origin.

The app resolves protocol positions against open buffers first, with disk fallback for unopened
targets. It sorts paths before grouping, then ranks results by common path prefix and distance
from the request. A ticket and request id prevent superseded replies from changing the view.

Run `tools\hb.ps1 -Lane peek test mods/peek --engine native` for the model and headless scenes.

## Zone widget and peek view model

`zone.blood` ports the VS Code `ZoneWidget` layout model: options and defaults, minimap-aware
width/left, arrow and frame decoration heights, viewport height clamping, view zone insertion and
update, last-line reveal, sash bounds/drag/rounding, styles, CSS class changes and idempotent
dispose. `ZoneWidget.sash_top_style()` is a real `px` value immediately after `create()`
(upstream issue #343610).

`peekview.blood` ports the `PeekViewWidget` layer over it: default colours, title and meta
headings, clickable title opt-in, header action bar with the close action (and a no-close variant),
head/body layout metrics, style application, folded-zone disposal, close-once semantics and the
exclusive-widget replacement rule.

The app still draws the live peek panel through `view.blood`; the new models are plain owned data
and can be held inside the `S` type of `ui.app.Runner.next`.
