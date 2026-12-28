# aorta.breakpoints

Per-file breakpoints for Aorta: add, remove, toggle, enable/disable, an optional condition
expression per breakpoint, ordered listing per file, line adjustment after edits with
deterministic collision merging, clamping and clear. Pure state and functions; the app draws
markers, evaluates conditions and talks to the debug adapter.

## What works

- **Store shape**: one flat table sorted by `(file, line)`. `file` is a stable per-buffer number
  (for example `Buffer.id`), `line` is a 0-based line number like `Buffer.row_of`. A breakpoint
  has `line`, `enabled: bool` and `condition: Option<str>` (`.None` = unconditional).
- **Add / remove / toggle**: `add(b, file, line)` adds an enabled, unconditional breakpoint and
  returns `false` if one already exists there (leaving the existing one untouched). `remove`
  returns whether one existed. `toggle` adds when absent (returns `true`) and removes when present
  whatever its state (returns `false`).
- **Enabled flag**: `set_enabled(b, file, line, on)` returns whether the breakpoint existed;
  `toggle_enabled` flips it and returns `.Some(new_state)` or `.None` when absent; `is_enabled`
  is false for absent and disabled breakpoints. Disabled breakpoints still exist, list and count.
- **Conditions**: `set_condition(b, file, line, Option<str>)` returns whether the breakpoint
  existed. `.None` clears the condition; `.Some("")` also clears it; non-empty text is stored
  verbatim (surrounding spaces preserved). `condition_at` reads it; `clear_condition` returns true
  only when a conditioned breakpoint was made unconditional. Conditions are opaque text here: the
  debug adapter evaluates them, this module only stores them.
- **Queries**: `list(b, file)` (ascending `Breakpoint`s), `breakpoint_at`, `exists`,
  `condition_at`, `file_len`, `len`, `files` (file ids with breakpoints, ascending).
- **Edits**: `remap(b, file, Edit { first_line, removed, added })` after `removed` lines at
  `first_line` were replaced by `added` lines:
  - breakpoints before `first_line` stay;
  - breakpoints inside `[first_line, first_line + removed)` collapse to `first_line` (first
    line of the replacement, or the deletion point when `added == 0`);
  - breakpoints at or after `first_line + removed` shift by `added - removed`.
  Collisions (several breakpoints landing on one line, including a shifted breakpoint from
  `first_line + removed` landing on `first_line` when `added == 0`) keep the breakpoint whose
  **original line was smallest** — its enabled flag and condition win — and every merged
  breakpoint is counted in the return value. Because the table is sorted, the result is
  deterministic and independent of insertion order. `insert_lines(at_line, count)` (breakpoints
  at or after `at_line` move down; no collisions possible) and `delete_lines(first_line, count)`
  are conveniences over `remap`.
- **Clamp / frame**: `clamp_lines(b, file, line_count)` drops breakpoints at or past
  `line_count` (`0` clears the file) and returns how many; `frame` is the per-frame form.
- **Clear**: `clear_file` removes one file's breakpoints (returns whether any existed);
  `clear_all` removes everything.
- **Input hook**: `on_input(b, file, key, line)` handles `.Toggle`, `.ToggleEnabled`, `.Remove`
  and `.ClearCondition` at the caret line and returns `Outcome { handled, changed }`.
- **Visual state / badges**: `state_of(bp, verified)` and `badge_of(bp, verified)` classify
  disabled, logpoint, hit-count, conditional, verified and unverified breakpoints (disabled wins).
  `badge_for(state)` returns a `Badge { state, label, glyph, color }` with a distinct crisp
  label, glyph and packed sRGB accent colour.
- **Row presentation**: `row_of(bp, path, verified)` splits a path into `filename` and muted
  `directory`, formats the right-aligned `:line` pill, badge and condition/hit/log subtitle
  (`subtitle_of(bp)` joins `if ...`, `hits ...`, `log: ...` with ` · `). `split_path(path)`
  exposes the filename/directory split.
- **Geometry helpers**: `row_geometry(width, line_text, has_dir, has_subtitle)` returns
  `RowGeometry` columns (badge, filename, directory, right-aligned line pill, subtitle) and
  `row_height`, `line_pill_width`; `visible_start`, `max_scroll`, `row_index_at` provide list
  scroll/pointer geometry.
- **Storable**: `Breakpoints` is one `Vec` of plain records (numbers, bools, owned strings).
  `Breakpoint`, `Edit` and `Outcome` are plain owned values (`Breakpoint` is not `Copy` because of
  its condition text; clone it to keep it). `Breakpoints` works inside the `S` type of
  `ui.app.Runner.next` (`std.Storable`); tests verify the bound at compile time. Nothing is linear
  and nothing needs to live outside `S` (no handles, views, closures, OS resources or files are
  held). All functions are deterministic; no files, network, clock or globals.

## Test command and output

```
Aorta\tools\hb.ps1 -Lane breakpoints test mods/breakpoints --engine native
ok listed=0 picked=21 executed=21 passed=21 failed=0 skipped=0 refused=0
```

`Aorta\tools\hb.ps1 -Lane breakpoints check mods/breakpoints` prints `ok: check`.

Tests cover: visual state/badge priority, subtitles, row path splitting and pill formatting, row and list geometry helpers; `std.Storable` bound; add/duplicate add; remove and toggle including conditional
state; file independence, ordering and same line number in two files; enabled flag and toggle;
optional conditions, None/empty clearing and verbatim text; insertion; deletion including
collapse and collision merge; deterministic earliest-original-line collision winner (run twice on
identical state); range replacement growing and shrinking; no-op and other-file edits; clamp and
frame; clear one/all; every `on_input` key; and a toggle/condition/edit/frame sequence.

## API (`namespace aorta.breakpoints`)

Types:

- `@derive(Eq) pub struct Breakpoint { pub line: u64, pub enabled: bool, pub condition: Option<str> }`
- `pub struct Breakpoints` — flat table sorted by file then line; fields private. Create with
  `Breakpoints.new()`.
- `@derive(Copy, Eq) pub struct Edit { pub first_line: u64, pub removed: u64, pub added: u64 }`
- `@derive(Copy, Eq) pub enum Key { Toggle, ToggleEnabled, Remove, ClearCondition }`
- `@derive(Copy, Eq) pub struct Outcome { pub handled: bool, pub changed: bool }`

| Call | Returns | Meaning |
|---|---|---|
| `Breakpoints.new()` | `Breakpoints` | Empty store. |
| `add(mut b, file, line)` | `bool` | Add enabled unconditional breakpoint; false if already present. |
| `remove(mut b, file, line)` | `bool` | Remove it; true if one existed. |
| `toggle(mut b, file, line)` | `bool` | Add if absent (true), remove if present (false). |
| `set_enabled(mut b, file, line, on)` | `bool` | Set enabled flag; false if no breakpoint there. |
| `toggle_enabled(mut b, file, line)` | `Option<bool>` | Flip flag; new state, or `.None` if absent. |
| `set_condition(mut b, file, line, Option<str>)` | `bool` | Set/clear condition; false if no breakpoint there. |
| `clear_condition(mut b, file, line)` | `bool` | Make unconditional; true if a condition was cleared. |
| `exists(b, file, line)` | `bool` | Whether any breakpoint (enabled or not) is on the line. |
| `is_enabled(b, file, line)` | `bool` | Whether an enabled breakpoint is on the line. |
| `breakpoint_at(b, file, line)` | `Option<Breakpoint>` | The breakpoint there, if any. |
| `condition_at(b, file, line)` | `Option<str>` | Condition there; `.None` if unconditional/absent. |
| `list(b, file)` | `Vec<Breakpoint>` | All breakpoints of `file`, ascending by line. |
| `file_len(b, file)` | `u64` | Breakpoints in one file. |
| `len(b)` | `u64` | Breakpoints in all files. |
| `files(b)` | `Vec<u64>` | File ids with at least one breakpoint, ascending. |
| `remap(mut b, file, e: Edit)` | `u64` | Apply a line edit; returns how many were lost to merging. |
| `insert_lines(mut b, file, at_line, count)` | `u64` | `remap` for `count` lines inserted before `at_line` (0 lost). |
| `delete_lines(mut b, file, first_line, count)` | `u64` | `remap` for `count` lines deleted at `first_line`; returns lost count. |
| `clamp_lines(mut b, file, line_count)` | `u64` | Drop breakpoints with `line >= line_count`; returns dropped count. |
| `clear_file(mut b, file)` | `bool` | Remove one file's breakpoints; true if any existed. |
| `clear_all(mut b)` | `()` | Remove every breakpoint. |
| `frame(mut b, file, line_count)` | `u64` | Per-frame clamp of `file`; returns dropped count. |
| `on_input(mut b, file, key, line)` | `Outcome` | Handle one breakpoint key at the caret line. |

## App integration calls

Put `breakpoints: aorta.breakpoints.Breakpoints` in the app's `S` (`std.Storable`), created once
with `Breakpoints.new()`. `file` is any stable per-buffer number (for example `Buffer.id` or the
buffer index); `line` is 0-based, matching `Buffer.row_of`. Everything the module keeps lives
inside `S`; nothing (no handle, iterator, view or closure from this module) must live outside it.
The debug adapter connection, task or process handles are app-owned and must of course stay in
their own app-managed fields outside the `S` data if they are linear/OS handles.

- **On input** (after mapping a key/chord to a breakpoint key at the caret row):
  ```blood
  let out = aorta.breakpoints.on_input(mut s.breakpoints, file_id, .Toggle, caret_row)
  // out.handled: key was consumed. out.changed: redraw gutter marks / resync breakpoints.
  // For setting a condition or toggling a specific line programmatically:
  let ok = aorta.breakpoints.set_condition(mut s.breakpoints, file_id, line, .Some(expr))
  let _ = aorta.breakpoints.toggle_enabled(mut s.breakpoints, file_id, line)
  ```
  When a buffer closes, call `clear_file(mut s.breakpoints, file_id)` and tell the adapter.
- **Each frame** (or after any change to a buffer's text):
  ```blood
  let dropped = aorta.breakpoints.frame(mut s.breakpoints, file_id, buffer.rows())
  // dropped > 0 means some breakpoints were removed; redraw gutter marks / resync.
  ```
  After a text edit the app knows precisely, call `remap(mut s.breakpoints, file_id, Edit {
  first_line, removed, added })` (or `insert_lines` / `delete_lines`) *before* sending the new
  line numbers to the debug adapter; `frame` with `buffer.rows()` remains a safe backstop.
  To send breakpoints to the adapter for a file, iterate
  `aorta.breakpoints.list(s.breakpoints, file_id)` and skip entries with `enabled == false`;
  pass `condition` (`.None` sends an unconditional breakpoint, `.Some(text)` sends `text`).
  For a gutter marker on a visible row call `exists(...)` and `is_enabled(...)`.
- **On exit**: nothing to release; `Breakpoints` is ordinary owned data. Optionally call
  `clear_all(mut s.breakpoints)`.

## Known gaps

- Conditions are stored text only; nothing here parses or evaluates them, and there is no debug
  adapter protocol code, persistence across restarts, hit counts, logpoints or per-breakpoint
  ignore counts.
- Collisions merge into the earliest original line and the later breakpoint's condition/enabled
  flag are discarded; there is no undo for a merge. A breakpoint in a deleted range is relocated
  to the deletion point rather than removed, so deleting the last line of a file leaves the
  breakpoint at a line that `frame`/`clamp_lines` then drops (the app must call `frame` or
  `clamp_lines` with the new row count to finish the cleanup).
- `Breakpoint` is not `Copy`; app code should clone values from `list`/`breakpoint_at` if it
  wants to keep them while editing the store.
- No UI view or keybinding is included and the module is not wired into `app/`; the app must add
  the key mapping, gutter drawing and the integration calls above.
