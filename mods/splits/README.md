# aorta.splits

Editor group split layout and state for Aorta: a binary tree of editor groups, active-group
tracking, focus cycling, and deterministic pane rectangles for the editor area.

## What works

- **Groups and splits**: starts with one group (id `1`). `split` / `split_at` cut the active (or
  named) group along `.Horizontal` (groups side by side, left and right) or `.Vertical` (groups
  stacked, top and bottom). The existing group keeps its id and place as the first child; the new
  group gets a fresh id (never reused) as the second child and becomes active.
- **Closing**: `close` / `close_active` collapse the parent split so the sibling takes the freed
  space. Closing the last remaining group is refused and changes nothing. Closing the active group
  moves focus to the next group in visual order (wrapping to the first).
- **Focus**: `active` returns the active id; `focus(id)` activates an open group; `focus_next` /
  `focus_prev` cycle through open groups in visual order (depth-first: left before right, top
  before bottom) and wrap around.
- **Geometry**: `layout` / `layout_into` turn a viewport `w` by `h` into one `Placement` per group
  in visual order. Each split leaves a `GUTTER` (1 px) divider and otherwise divides space evenly,
  except that a child is never given less than the minimum size of its subtree while both
  minimums fit: the short side gets its minimum and the other side the rest. `min_size` is the
  exact viewport size at which every group meets `MIN_GROUP_W` (160) and `MIN_GROUP_H` (120);
  `fits(w, h)` tests it. Layouts always stay inside `[0, w] x [0, h]` (negative sizes count as
  zero); when `fits` is false the panes shrink below the minimums instead of overflowing.
- **Hit testing**: `rect_of` returns one group's pane; `group_at(px, py)` returns the group under a
  point (`.None` on a divider or outside) for click-to-focus.
- **State**: `Splits` is plain owned data (`Vec<Node>` of `u64`/`bool`/`SplitDir`/`Option<u64>`),
  so it fits `std.Storable` and can live inside the `S` type of `ui.app.Runner.next`. No linear
  handles, views, closures or OS resources are held. `Placement` and `Rect` are `Copy` values.
  All functions are deterministic and touch no files, network, clock or globals. Tests cover
  `Splits`, `Placement` and `Rect` satisfying `std.Storable`.

## API (`namespace aorta.splits`)

Constants: `MIN_GROUP_W: f32 = 160.0`, `MIN_GROUP_H: f32 = 120.0`, `GUTTER: f32 = 1.0`.

Types:

- `@derive(Copy, Eq) pub enum SplitDir { Horizontal, Vertical }` — `.Horizontal` = side by side
  (left, right); `.Vertical` = stacked (top, bottom).
- `@derive(Copy) pub struct Rect { pub x: f32, pub y: f32, pub w: f32, pub h: f32 }` with
  `Rect.right(r) -> f32`, `Rect.bottom(r) -> f32`, `Rect.contains(r, px: f32, py: f32) -> bool`.
- `@derive(Copy) pub struct Placement { pub group: u64, pub rect: Rect }`.
- `pub struct Splits` — created with `Splits.new()`; fields are private.

Functions:

| Call | Returns | Meaning |
|---|---|---|
| `Splits.new()` | `Splits` | One group (id 1, active), filling the viewport. |
| `Splits.len(s)` | `u64` | Open group count. |
| `Splits.active(s)` | `u64` | Active group id. |
| `Splits.groups(s)` | `Vec<u64>` | Open ids in visual order. |
| `Splits.split(mut s, dir)` | `Option<u64>` | Split active group; new active id. |
| `Splits.split_at(mut s, group, dir)` | `Option<u64>` | Split `group`; new active id, `.None` if not open. |
| `Splits.close(mut s, group)` | `bool` | Close `group`; false if unknown or last group. |
| `Splits.close_active(mut s)` | `bool` | Close active group. |
| `Splits.focus(mut s, group)` | `bool` | Activate an open group; false if unknown. |
| `Splits.focus_next(mut s)` | `u64` | Activate and return next group, wrapping. |
| `Splits.focus_prev(mut s)` | `u64` | Activate and return previous group, wrapping. |
| `Splits.min_size(s)` | `(f32, f32)` | Smallest `(w, h)` where all groups meet their minimum. |
| `Splits.fits(s, w, h)` | `bool` | Whether `layout(w, h)` keeps every pane at or above the minimums. |
| `Splits.layout_into(s, w, h, mut out)` | `()` | Replace `out` with placements for the viewport (reuses capacity). |
| `Splits.layout(s, w, h)` | `Vec<Placement>` | Owning form of `layout_into`. |
| `Splits.rect_of(s, w, h, group)` | `Option<Rect>` | Pane of `group`, `.None` if not open. |
| `Splits.group_at(s, w, h, px, py)` | `Option<u64>` | Group under a viewport point, `.None` on gutter/outside. |

## App integration

The app keeps `splits: aorta.splits.Splits` inside its `S` state, created once at startup with
`aorta.splits.Splits.new()`, and keeps its own editors/buffers keyed by group id. The module does
not draw anything; the app draws each pane, the active-pane indicator, and the 1 px dividers
between rects.

Startup (once):

```blood
let splits = aorta.splits.Splits.new()
// Create the editor/buffer for group aorta.splits.Splits.active(splits) (id 1).
```

On input (only when the editor area has focus, or on menu/command dispatch):

```blood
// Split the active group to the right / below. The returned id is the new active group;
// create an editor/buffer for that id and copy the current buffer reference into it.
let made = splits.split(.Horizontal)          // .Vertical for a split below
if made is .Some(new_id) { /* create editor state for new_id */ }

// Split a specific group (for example a split button on its tab bar); new group becomes active.
let made2 = splits.split_at(target_id, .Vertical)

// Close the active group. Capture the id first so the app can drop that group's editor state.
let closing = splits.active()
if splits.close_active() { /* discard editor state for `closing` */ }
// Or close a named group, e.g. middle-click on its tab:
let target = 3u64
if splits.close(target) { /* discard editor state for `target` */ }

// Focus cycling and direct focus.
let now_active = splits.focus_next()          // Ctrl+K Ctrl+Right style next group
let back = splits.focus_prev()                // previous group
if splits.focus(clicked_id) { /* clicked_id is now active */ }
let hit = splits.group_at(vw, vh, mouse_x, mouse_y)
if hit is .Some(g) { let _ = splits.focus(g) }
```

Each frame, after computing the editor-area viewport `(vw, vh)` (window minus side bar, tab strip,
status bar and any panel):

```blood
let mut panes: Vec<aorta.splits.Placement> = []   // keep as scratch in app state across frames
splits.layout_into(vw, vh, mut panes)
let shown = splits.fits(vw, vh)                      // false: viewport below groups' minimums
for p in panes {
    // p.group is the group id; p.rect is Rect { x, y, w, h } in editor-area coordinates.
    // Draw that group's tabs and editor inside p.rect; compare p.group == splits.active()
    // for the focused pane. The gap between sibling rects is the GUTTER divider.
}
```

On exit: no call is needed. `Splits` owns only memory and is dropped with `S`; there are no
handles, tasks, files or windows to close. If the app keeps per-group editors keyed by id, dropping
`S` drops them. For a minimum window size the app can add `splits.min_size()` to the fixed chrome
size, or fall back to a compact layout when `fits` is false.

Logging/restoring a session is the app's job: persist the group ids and split operations (calls to
`split_at` in a deterministic order), not internal node indices.

## Test command and output

From `Aorta`:

```
powershell -NoProfile -ExecutionPolicy Bypass -File tools\hb.ps1 -Lane splits test mods/splits --engine native
```

Real output:

```
ok listed=0 picked=17 executed=17 passed=17 failed=0 skipped=0 refused=0
```

`powershell -NoProfile -ExecutionPolicy Bypass -File tools\hb.ps1 -Lane splits check mods/splits`
prints `ok: check`. `build` is not applicable to this library package: it declares no `entry:`
(and has no `main`), matching other pure mods; the lane's check and native tests compile it fully.
Tests use no files, network, processes or settings; they exercise pure state and geometry only
(17 tests covering creation, both split directions, nested splits, minimum clamping, close
collapse and focus hand-off, last-group refusal, inactive-close focus retention, wraparound focus
cycling, invalid/closed ids, `split_at`, degenerate and negative viewports, hit testing, id
non-reuse under churn, exact `min_size`, minimums across many viewport sizes, `layout_into`
reuse, and `std.Storable`).

## Known gaps

- No resize ratios: siblings always share space evenly unless a minimum clamps them. Dragging a
  divider to set custom proportions is not supported.
- No maximize/zoom-one-group mode and no "equalize sizes" command (splits are always equal).
- Focus is sequential (next/prev in visual order); there is no directional focus by geometry
  (left/right/up/down neighbour).
- No drag-and-drop of tabs between groups and no persistence/serialization; the app moves tab
  references using `group_at` and stores its own editors by group id.
- `focus_next`/`focus_prev`/`groups`/`layout`/`rect_of`/`group_at` allocate a small `Vec`; use
  `layout_into` in the frame loop to avoid per-frame allocation for placements.
- Drawing dividers, hover/drag cursors on gutters and the active-pane styling are the app's job;
  the module only supplies rectangles and group ids.
