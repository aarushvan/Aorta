# aorta.debugview

State and drawing for VS Code's Run and Debug side bar, floating debug toolbar and debug console.
Plain Blood input data and panel state (`std.Storable`), pure logic, and `ui` drawing. This module
never talks to a debug adapter, starts a process, reads files or performs any other action: every
control sends an `Action` value for the app to carry out. It has no dependency on `aorta.dap` or
`aorta.debugwire`; the app converts DAP data into the plain input structs below.

## What works

- **Input data** (`DebugInput`): session state (`Idle`, `Starting`, `Running`,
  `Stopped { reason }`, `Ended { exit_code }`, `Failed { message }`), `threads`, `frames` (`id`,
  `name`, `path`, 1-based `line`), `scopes`, `variables` (`parent` = owning scope/container
  `variables_reference`, `name`, `value`, `type_name`, `variables_reference`), `breakpoints`
  (stable `file` id, `path`, 0-based `line`, `enabled`, `condition`, `verified`), `console` lines
  with category (`Input`, `Output`, `Stdout`, `Stderr`, `Info`, `Error`), launch configuration
  `configs` names, `selected_config` index and `has_launch_json`.
- **Panel state** (`Panel`): collapsed flags for VARIABLES, WATCH, CALL STACK and BREAKPOINTS;
  `selected_thread` / `selected_frame`; `expanded` stable keys for the lazy variable tree so
  expansion survives a step when DAP references and frame ids change; watch expressions with
  latest value or error plus add/edit/remove draft state; console input text, history entries,
  history cursor and saved draft; config picker open flag; per-area scroll offsets (`vars_top`,
  `watch_top`, `stack_top`, `bp_top`, `console_top`).
- **Variable tree** (`flatten_variables`): pre-order rows with stable keys `scope:<name>` and
  `<parent_key>.<name>`, lazy children matched by `Variable.parent == variables_reference`,
  depth/row guards against cyclic references, and sanitized display text. Expandable rows emit
  `LoadVariables { reference, key }` when folded and `Collapse { key }` when open.
- **Side bar layout**: full-width 22px section headers (uppercase small semibold text, canvas
  chevron arrows, hover colours, rounded count pills that stay visible when collapsed and hide at
  zero) and compact 22px rows. Sections stack tightly at their natural content height; only when
  the total would overflow do they shrink proportionally (each still scrolls independently).
  VARIABLES rows use a clear hierarchy: indented medium-weight names in `Look.name`, muted `=`,
  monospace values in `Look.value`, and right-aligned smaller types in `Look.type_name`, computed
  by the `variable_columns` row helper. CALL STACK frame rows place the frame name on the left and
  `file:line` right-aligned; while stopped, the selected frame carries a 2x12px `Look.accent`
  paused-frame strip. Breakpoint rows use a drawn switch checkbox (box with check mark when
  enabled, `ui.describe_switch`) and a red dot marker next to the location.
- **Watch** (`add_watch`, `edit_watch`, `remove_watch`, `set_watch_result`, `watch_text`,
  `begin_add_watch`, `begin_edit_watch`, `set_watch_draft`, `cancel_watch_edit`): blank
  expressions are refused, editing clears the old result/error, removing an earlier watch fixes
  the editing index, and results/errors are sanitized and capped. Row actions are hover-only
  18x18 icon buttons (pencil "Edit" and cross "Remove"); double-clicking the row text also begins
  editing. The `Add` button stays in the WATCH header and the editor keeps Enter/Escape.
- **Call stack**: selected thread expands to its frames; thread/frame rows send `SelectThread` /
  `SelectFrame`; selected frame defaults to the top frame and falls back to it if the stored frame
  disappears after a step.
- **Breakpoints**: real switch checkbox toggles `enabled` (`ToggleBreakpointEnabled`, accessible
  role `Switch` with checked state and the breakpoint label as its name), the red dot sits beside
  the location, location click emits `OpenLocation { path, line }` with the 0-based line, the
  cross icon removes (`RemoveBreakpoint`), and rows show conditional text and `(unverified)`.
- **Launch configuration picker**: a green play icon button ("Start", disabled and dimmed when
  `can_start` is false) beside a full-width select-like dropdown showing the configuration name
  with a canvas chevron. Config list rows emit `SelectConfig`; empty states cover no
  `launch.json` (with `CreateLaunchJson`) and a `launch.json` with no configurations.
- **Floating toolbar**: a crisp pill-shaped card (16px radius, 4px inset, 24px icon buttons with
  2px spacing and 1x14px group separators before Restart and Stop) with tooltips and accessible
  names: Continue/Pause, Step Over, Step Into, Step Out, Restart and Stop, each enabled only when
  the session state allows it (`capabilities`, via `toolbar_slot_enabled`). Icons are original
  canvas line/shape drawings and are marked decorative so assistive tools see the named hit
  buttons. Hovering an enabled button
  draws its shortcut tooltip: Continue (F5), Pause (F6), Step Over (F10), Step Into (F11), Step
  Out (Shift+F11), Restart (Ctrl+Shift+F5), Stop (Shift+F5). Hovering a disabled button does not.
- **Debug console**: designed for a bottom-panel slot with the host's own "Debug Console" tab:
  no header or redundant chrome, only the output area above the evaluate field. Category-coloured
  output, evaluate field with Enter, Up/Down history. Only rows intersecting the visible window
  are drawn (`visible_rows`), so 5000 lines produce a small scene. Output body height is
  `console_body_height(h)` = `h - CONSOLE_INPUT_H`.
- **Gutter markers**: `gutter_mark_at` / `gutter_markers` report `breakpoint`, `disabled`,
  `conditional`, `unverified`, `current_line` (top frame while stopped) and
  `selected_frame_line` (selected frame while stopped) per 0-based line of a file.
- **Untrusted text**: `sanitize(text, max_bytes)` replaces C0/DEL/C1 control characters with
  spaces and caps UTF-8 text at a character boundary with an ellipsis. Names cap at
  `MAX_NAME_BYTES`, values at `MAX_VALUE_BYTES`, console lines at `MAX_CONSOLE_BYTES`.
- **Theme colours**: drawing takes `Look` passed in by the app; `Look.aorta()` is only the
  documented hard-coded fallback matching `app/theme.blood` for the demo and tests. `Look` adds
  optional `name` (light blue/teal), `value` (light peach), `type_name` (muted gray) and `green`
  (Start play icon) fields with defaults, so existing 12-field `Look` literals still compile.

## Test command and output

```
Aorta\tools\hb.ps1 -Lane debugview check mods/debugview
ok: check

Aorta\tools\hb.ps1 -Lane debugview test mods/debugview --engine native
ok listed=0 picked=24 executed=24 passed=24 failed=0 skipped=0 refused=0
```

Tests cover: `std.Storable` bound for every app-held type; sanitize for control characters,
C1 characters, UTF-8 boundaries and long text; session labels and capabilities for every state;
start button/config selection rules; key mapping for every state and shortcut; lazy tree
expansion/flattening, stable expansion across a simulated step, sanitization, cycles and depth
limits; watch add/edit/remove/results; console history up/down/draft/cap; visible-row window and
scroll clamping; gutter markers including path/id matching and non-stopped state; panel sections,
selections and console colours; and headless `ui.Scene` draw/a11y tests for sidebar, toolbar
(24x24 icon buttons with accessible names, disabled state, hover shortcut tooltip), hover-only
watch Edit/Remove icons and double-click editing, switch checkboxes and red breakpoint dots with
toggle/open/remove actions, tight 22px section stacking, right-aligned call stack locations,
distinct variable colours and source-compatible `Look` defaults, config play icon + dropdown,
console without a header and with 5000 lines, and all empty states.

## API (`namespace aorta.debugview`)

Types: `SessionState`, `Thread`, `Frame`, `Scope`, `Variable`, `Breakpoint`, `ConsoleCategory`,
`ConsoleLine`, `Watch`, `DebugInput`, `Panel`, `Section`, `ScrollArea`, `Action`,
`Capabilities`, `ToolbarSlot`, `GutterMark`, `VarRow`, `RowWindow`, `Look`.

Constants: `MAX_VALUE_BYTES`, `MAX_NAME_BYTES`, `MAX_CONSOLE_BYTES`, `MAX_HISTORY`,
`MAX_TREE_DEPTH`, `MAX_VAR_ROWS`, `LIST_ROW_H`, `CONSOLE_ROW_H`, `CONSOLE_INPUT_H`, `SIDEBAR_W`.

| Call | Returns | Meaning |
|---|---|---|
| `Panel.new()` | `Panel` | Fresh panel state (all sections open, nothing expanded). |
| `sanitize(text, max_bytes)` | `str` | Control-safe, byte-capped display text. |
| `path_name(path)` | `str` | Last path component. |
| `same_file_path(a, b)` | `bool` | Case-insensitive path equality, either slash. |
| `session_label(state)` | `str` | Short human status text for the session state. |
| `capabilities(state)` | `Capabilities` | Allowed toolbar/console commands for the state. |
| `can_start(input)` | `bool` | Start allowed and at least one configuration exists. |
| `key_action(key, mods, state)` | `Option<Action>` | Debug shortcut mapping using config index 0 for F5 start. |
| `key_action_at(key, mods, state, config)` | `Option<Action>` | Same, using the selected config index. |
| `config_selected(input)` / `config_name(input)` | `u64` / `str` | Safe selected index and display name. |
| `scope_key(name)` / `variable_key(parent_key, name)` | `str` | Stable expansion keys. |
| `is_expanded` / `expand` / `collapse` / `toggle_expanded` | `bool` / `()` | Expansion state helpers. |
| `is_collapsed` / `toggle_section` | `bool` / `()` | Section fold helpers. |
| `selected_thread_id(input, panel)` | `Option<u64>` | Chosen thread or first thread. |
| `selected_frame_index(input, panel)` | `Option<u64>` | Chosen frame index or top frame 0. |
| `select_thread(mut p, id)` / `select_frame(mut p, id)` | `()` | Record selection. |
| `flatten_variables(input, panel)` | `Vec<VarRow>` | Visible lazy-tree rows in pre-order. |
| `begin_add_watch` / `begin_edit_watch` / `set_watch_draft` / `cancel_watch_edit` | `()` | Watch editor state. |
| `add_watch(mut p, expr)` / `edit_watch(mut p, i, expr)` | `bool` | Commit a watch; refuses blank/absent. |
| `remove_watch(mut p, i)` | `bool` | Remove a watch and fix editing index. |
| `set_watch_result(mut p, i, value, error)` | `bool` | Store latest result or error (`Option<str>` each). |
| `watch_text(w)` | `str` | Sanitized value/error/placeholder. |
| `set_console_input` / `clear_console_input` / `remember_console` | `()` | Console input and history. |
| `console_history_step(mut p, back)` | `str` | Up/Down history step, returns new input text. |
| `clamp_top(top, total_h, view_h)` / `scrolled(top, dy, total_h, view_h)` | `f32` | Scroll clamping and wheel delta. |
| `visible_rows(total, row_h, view_h, scroll_top)` | `RowWindow` | `first..end` visible rows plus clamped `top`. |
| `console_body_height(h)` | `f32` | Visible output height of the console slot: `h - CONSOLE_INPUT_H` clamped at 0. |
| `breakpoint_conditional(bp)` / `breakpoint_in_file(bp, file_id, path)` | `bool` | Breakpoint predicates. |
| `gutter_mark_at(input, panel, file_id, path, line)` | `GutterMark` | One 0-based line of gutter state. |
| `gutter_markers(input, panel, file_id, path, line_count)` | `Vec<GutterMark>` | Every line `0..line_count`. |
| `console_color(look, category)` | `ui.Color` | Theme colour for a console category. |
| `sidebar(mut v, input, panel, look, w, h, send)` | `()` | Draw the side bar filling `w` by `h`. |
| `toolbar(mut v, input, look, send)` | `()` | Draw the floating toolbar (hugs content). |
| `console(mut v, input, panel, look, w, h, send)` | `()` | Draw the debug console filling `w` by `h`. |
| `Look.aorta()` | `Look` | Fallback palette equal to `app/theme.blood`. |

`send` is `fn(move Action) -> Msg`, turning an `Action` into the app's message type (for example
`|move act| .Debug { act: move act }`).

## App integration calls

State the app keeps in `S` (`ui.app.Runner.next` requires `std.Storable`): `DebugInput`, `Panel`,
and every input type (`Thread`, `Frame`, `Scope`, `Variable`, `Breakpoint`, `ConsoleLine`,
`Watch`, `SessionState`, `Action`, ...) are plain owned data and satisfy `std.Storable` (checked
in the tests). Nothing linear or OS-owned lives in them: the adapter process/transport handles
must stay in the app's own non-`S` runtime fields. There is nothing to release on exit.

Build the `Look` from the active theme each frame (or at startup; it is `Copy`, no allocation):

```blood
aorta.debugview.Look {
    bg: col(s.pal.bg), side: col(s.pal.side), raised: col(s.pal.raised), hover: col(s.pal.hover)
    edge: col(s.pal.edge), row: col(s.pal.row), text: col(s.pal.text), muted: col(s.pal.muted)
    faint: col(s.pal.faint), accent: col(s.pal.accent), select: col(s.pal.select), error: col(s.pal.error)
}
```

The newer fields `name`, `value`, `type_name` and `green` have defaults in `Look` (and are set
explicitly in `Look.aorta()`), so the literal above keeps compiling; fill them with theme token
colours if the app has suitable ones.

### Each frame (draw)

```blood
// Inside the side bar slot (SIDE_W by body height):
aorta.debugview.sidebar(mut v, s.debug, s.debug_panel, look, SIDE_W, side_h, |move act| .Debug { act: move act })

// Floating over the top of the editor (an overlay/row; it hugs its buttons):
aorta.debugview.toolbar(mut v, s.debug, look, |move act| .Debug { act: move act })

// In the bottom panel slot (w by h):
aorta.debugview.console(mut v, s.debug, s.debug_panel, look, w, h, |move act| .Debug { act: move act })
```

For editor gutters call `aorta.debugview.gutter_mark_at(s.debug, s.debug_panel, buffer.id, path, row)`
for each visible row (or `gutter_markers` for a whole file). Draw the markers in app theme colours:
breakpoint (accent, hollow or muted when disabled/unverified), conditional marker, `current_line`
(top frame) and `selected_frame_line` (selected frame).

### On input (handle `Action` from the view or shortcuts)

Map debug keys before editor shortcuts:

```blood
let cfg = aorta.debugview.config_selected(s.debug)
if aorta.debugview.key_action_at(key, mods, s.debug.state, cfg) is .Some(act) {
    // dispatch act like the Debug message below
}
```

Then handle each `Action` (update panel state with the module's pure helpers and carry out the
side effect in the adapter/app):

- `Start { config }` -> start the session for configuration index `config`;
  `panel.config_open = false`.
- `Continue`, `Pause`, `StepOver`, `StepIn`, `StepOut`, `Restart`, `Stop` -> adapter requests.
- `SelectThread { id }` -> `aorta.debugview.select_thread(mut s.debug_panel, id)`, clear
  `selected_frame` when changing threads, request frames.
- `SelectFrame { id }` -> `aorta.debugview.select_frame(mut s.debug_panel, id)`, request scopes
  and variables for the new frame; open the frame file at `frame.line - 1` if you want VS Code's
  click-opens behaviour (or emit `OpenLocation`).
- `OpenLocation { path, line }` -> open `path` and reveal 0-based `line`.
- `LoadVariables { reference, key }` -> `aorta.debugview.expand(mut s.debug_panel, key)`, request
  `variables` for `reference`, and add the reply to `s.debug.variables` with `parent = reference`
  (replace any existing entries for that parent).
- `Collapse { key }` -> `aorta.debugview.collapse(mut s.debug_panel, key)`.
- `Evaluate { text }` -> `aorta.debugview.remember_console(mut s.debug_panel, text)`,
  `aorta.debugview.clear_console_input(mut s.debug_panel)`, append an `Input` console line, send
  the evaluate request, and append the result as `Output` (or `Error`).
- `AddWatch { expression }` / `EditWatch { index, expression }` -> `add_watch` / `edit_watch`,
  then evaluate the expression and store the result with
  `set_watch_result(mut panel, index, .Some(value), .None)` or `.None, .Some(error)`.
- `RemoveWatch { index }` -> `remove_watch(mut s.debug_panel, index)`.
- `BeginAddWatch`, `BeginEditWatch { index }`, `CancelWatchEdit`, `SetWatchDraft { text }` ->
  `begin_add_watch`, `begin_edit_watch`, `cancel_watch_edit`, `set_watch_draft`.
- `ToggleBreakpointEnabled { file, line }`, `ToggleBreakpoint { file, line }`,
  `RemoveBreakpoint { file, line }` -> update `s.debug.breakpoints` and resend `setBreakpoints`
  for that file. (Your gutter click handler emits `Action.ToggleBreakpoint { file, line }`.)
- `CreateLaunchJson` -> create `.vscode/launch.json` and reload configurations into
  `s.debug.configs` / `has_launch_json`.
- `SelectConfig { index }` -> `s.debug.selected_config = index`; `panel.config_open = false`.
- `ToggleConfigPicker` -> `panel.config_open = !panel.config_open`.
- `ToggleSection { section }` -> `aorta.debugview.toggle_section(mut s.debug_panel, section)`.
- `SetConsoleInput { text }` -> `aorta.debugview.set_console_input(mut s.debug_panel, text)`.
- `ConsoleHistory { back }` -> `let _ = aorta.debugview.console_history_step(mut s.debug_panel, back)`.
- `Scroll { area, dy }` -> update the area's scroll offset with
  `aorta.debugview.scrolled(top, dy, total_h, view_h)` (total height uses `LIST_ROW_H` or
  `CONSOLE_ROW_H`: console body view height is `console_body_height(h)` =
  `h - CONSOLE_INPUT_H`, total height is `console.len() * CONSOLE_ROW_H`).

### On exit

Nothing to close, flush or free: drop the `S` state. The app closes its adapter process and its
own runner.

## Demo

`demo.blood` is `aorta.debugview.demo.main` with sample stopped-session data, configuration
picker, expanded variables, watches, call stack, breakpoints, toolbar and console:

```
tools\hb.ps1 -Lane debugview build aorta.debugview.demo --dev -o .blood/debugview.exe
.blood\debugview.exe                 # live window
.blood\debugview.exe --shot out.png  # headless render of its own window, then exit
```

Controls in the demo update its local sample state (icon toolbar with continue/pause/steps/
restart/stop and hover tooltips, expand and collapse variables, frame/thread selection, watch
add/edit via double-click or the hover pencil and hover cross remove, breakpoint switch checkbox
and cross remove, config play/dropdown, console evaluate and history, scrolling). The demo uses
`Look.aorta()`; the app supplies its own `Look` from `app/theme.blood`.

## Known gaps

- No Debug Adapter Protocol, process, filesystem or evaluation code lives here; the app (and
  `aorta.dap`/`aorta.debugwire`) must convert DAP messages into `DebugInput` and carry out
  every `Action`.
- `input.frames` is the selected thread's frame list; there is no per-thread frame map. Thread
  switching, scopes/variables loading and stale-response checks are app-side.
- Expansion keys are built from raw scope and variable names (`parent.name`), so two variables
  with identical names in one container share expansion and a name containing `.` could collide
  with a nested path. Expansion does not remember scroll positions inside subtrees.
- Breakpoint conditions are displayed only; there is no inline condition editor, logpoint, hit
  count, or per-breakpoint enable/ignore UI beyond the checkbox. The config list shows at most
  the first six configurations.
- Watch rows are single-line and ellipsized; watch results are supplied by the app, not evaluated
  here. Watch actions appear only while the row is hovered (double-click remains available).
  Console lines are single-line (no soft wrap), have no clear/search/copy buttons, and long lines
  are capped/ellipsized. Tooltips appear immediately on hover with no popup layer/delay.
- Sidebar sections stack tightly at natural content height and shrink proportionally when the
  total overflows, each scrolling independently; there is no drag-to-resize section splitter or
  keyboard tree navigation. Variable rows use fixed name/value/type colours rather than
  per-language syntax colouring.
- Gutter markers are data only; the editor/app must paint them and map click/key chords to
  `Action.ToggleBreakpoint { file, line }`.
