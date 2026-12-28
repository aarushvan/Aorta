# aorta.scale

UI zoom level state and keyboard shortcut handling. Pure state and pure functions: no files,
no processes, no windows, no allocation other than the one `Vec` in `bindings()` and the label
string.

## What works

- One zoom level held as a whole percentage (`Scale.percent`), default 100.
- Bounds and step: `MIN_PERCENT = 50`, `MAX_PERCENT = 300`, `STEP_PERCENT = 10`,
  `RESET_PERCENT = 100`. All four are also per-instance fields (`min`, `max`, `step`) so a
  caller can choose another range; bounds are clamped in either order, a step at or past the
  remaining range lands on the bound in one press, and a zero step makes zoom a clamp-only no-op.
- `zoom_in`, `zoom_out`, `reset`, `set` clamp and return whether the level changed.
- `label()` returns `"100%"`-style text for the status bar; `level()` is the `f32` multiplier
  (`100 -> 1.0`); `metric(base)` scales a base size (font size, row height, gutter width) by it.
- `at_min()` / `at_max()` report whether the level sits on a bound.
- Shortcuts, read from `ui.KeyIn` + `ui.Mods`:
  - zoom in: `=` or `+` (Cmd or Ctrl; Shift allowed)
  - zoom out: `-` or `_` (Cmd or Ctrl; Shift allowed)
  - reset: `0` (Cmd or Ctrl; Shift allowed)
  - Alt/Option held, no primary modifier, or any other key is ignored.
  - `Scale.key` returns `true` when the press is a zoom shortcut and consumes it even when the
    level is already on its bound (the level just does not change). It returns `false` for
    every other key so the app can pass it on.
- `action(key, mods)` decodes a press without touching state; `Scale.apply(action)` applies one.
- `bindings()` returns the five canonical `Binding { key, mods, action }` rows (Cmd plus `=`,
  Cmd+Shift `+`, Cmd `-`, Cmd+Shift `_`, Cmd `0`) for registering with `v.key` each frame.
- `format_zoom_label(percent)` formats a whole percentage as `"100%"`/`"125%"`; `Scale.label()`
  uses it after clamping to the instance bounds.

## HiDPI helpers

All sizes are logical layout units and `dpr` is the device pixel ratio (`1`, `1.25`, `1.5`, `2`,
`3`). A zero, negative or non-finite DPR is treated as `1.0`.

- `snap_px(v, dpr)` snaps a coordinate or length to the nearest device pixel boundary, rounding
  half units away from zero; the result times `dpr` is a whole number. Non-finite `v` gives `0`.
- `snap_rect(r, dpr)` snaps each edge of a `ui.Rect` independently and recomputes width/height
  from the snapped edges (clamped at zero), so adjacent borders and hairlines never straddle pixels.
- `hairline_px(dpr)` is one physical device pixel in logical units (`1.0 / dpr`: `0.5` at 2x).
- `border_px(width, dpr)` snaps a border width to the device pixel grid and never returns less
  than `hairline_px(dpr)`; zero/non-positive widths stay zero.
- `radius_px(radius, dpr)` snaps a corner radius to the device pixel grid; non-positive radii stay
  zero.

## State and `std.Storable`

`Scale` holds four `u64` fields and nothing else, so it meets `std.Storable` and fits directly
in the `S` type of `ui.app.Runner.next` / `ui.app.run`. No handle, task, window or other linear
value lives outside `S`. The test `scale starts at 100 percent and is storable` checks this at
compile time through a `T: std.Storable` function. There is no exit or flush step; to persist the
level, store `s.scale.percent` through the settings module.

## App integration (not yet wired; app/ is untouched)

1. State (`app/state.blood`): add to `App`
   ```blood
   pub scale: aorta.scale.Scale = aorta.scale.Scale.new()
   ```
   and to `Msg`: `Scale { a: aorta.scale.Action }`.
2. Each frame in `draw` (`app/view.blood`, next to the existing `v.key` rows):
   ```blood
   for b in aorta.scale.bindings() { v.key(b.key, b.mods, .Scale { a: b.action }) }
   ```
   The bindings use `ui.Mods { cmd: true }`, the same modifier the existing Ctrl+N/Ctrl+S rows
   use. `action()` also accepts raw `ctrl`.
3. On input in `App.update` (`app/main.blood`):
   ```blood
   .Scale { a } => { let _ = s.scale.apply(a); s.settle(false) }
   ```
   Alternative raw-input path: in `App.code`'s `.Key { key, mods }` branch call
   `if aorta.scale.key(mut s.scale, key, mods) { ... }` before `Buffer.key`, but the code view
   must then forward Cmd/Ctrl keys to `.Code` (today it returns `.Pass` for them).
4. Each frame where sizes are chosen, replace the fixed values with the scaled ones: text font
   size `s.scale.metric(CODE_PT)`, row height `s.scale.metric(ROW_H)`, tab/tree heights and the
   caret cell width likewise. Draw the label with `s.scale.label()` in `draw_status`.
5. `aorta.palette.app_commands()` (optional, other module): add commands with shortcut text
   `"Ctrl+="`, `"Ctrl+-"` and `"Ctrl+0"` so the shortcut list shows them.

## Known gaps

- The app does not call this module yet. Until steps 2 and 4 are wired, zoom keys and the
  percentage label do nothing visible.
- The module computes the multiplier and label only; it does not lay out the view or measure
  text, and the fixed constants in `app/theme.blood` are not changed.
- Numpad `+`/`-` and Ctrl+wheel / pinch gestures are not shortcuts. `ui.KeyIn` carries them as
  plain characters or wheel events, which this handler does not see.
- Fractional zoom is not supported; the level is a whole percent. Steps are additive from the
  current value, so a level set off-grid (for example 137) stays off-grid after stepping.

## Test command

From `Aorta`:

```
powershell -NoProfile -ExecutionPolicy Bypass -File tools\hb.ps1 -Lane scale test mods/scale --engine native
```

Real output:

```
ok listed=0 picked=22 executed=22 passed=22 failed=0 skipped=0 refused=0
```

`powershell -NoProfile -ExecutionPolicy Bypass -File tools\hb.ps1 -Lane scale check mods/scale`
prints `ok: check`.
