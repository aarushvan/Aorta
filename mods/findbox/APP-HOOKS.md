# App hooks for `aorta.findbox`

The widget is wired into the app. All glue lives in `app/findbox_hooks.blood`
(`namespace aorta.app`); the other app files carry only small marked hook lines. The
compiled reference for the same calls is `demo.blood` (`demo_update`, `demo_effects`,
`demo_draw`), exercised headlessly by `view_tests.blood`.

State in `App` (`app/state.blood`, `std.Storable`; nothing lives outside `S`):

```blood
pub findbox: aorta.findbox.FindBox = aorta.findbox.FindBox.new()
pub findbox_buf: u64 = 0      // id of the buffer the widget is bound to
pub findbox_rev: u64 = 0      // last text revision mirrored into the widget
pub findbox_text: str = ""    // cached full text of the active buffer
```

`findbox_text` is refreshed only on open, on an editor revision change while the widget is
visible, after Replace/ReplaceText effects, or when a pump finds the buffer changed — never
per find keystroke or per frame. Buffer text is read only through the `Buffer` accessors
(`full_text`, `len`, `byte`, `slice`, `rev`, `boundary`).

## `app/package.blood`

```blood
Dep { name: "aorta.findbox", caps: [.Env, .Fs] }
```

(`aorta.findbox` uses `aorta.icons` for the codicon font and declares `.Env, .Fs`.)

## `app/state.blood`

- `Msg`: `Findbox { act: aorta.findbox.Act }`, `FindNextSelection { back: bool }`; the old
  `Query`/`Swap`/`ToggleRegex`/`FindHist`/`ReplaceOne`/`ReplaceAll` arms and the old
  `finding`/`replacing`/`query`/`swap`/`find_regex`/`find_hist` fields are gone.
- `App.settle` ends with `s.findbox_sync()` (after `sync_minimap()` / `sync_unicode()`).
- `App.bar_open()` does not include the find widget: the widget floats over the editor and
  does not shrink the code area.

## `app/findbox_hooks.blood` (public helpers)

| Helper | Purpose |
|---|---|
| `App.findbox_look()` | `Look.dark_2026()` when `pal.name == "Dark 2026"`, `Look.light_2026()` when `"Light 2026"`, else the active palette mapped onto the widget surfaces |
| `App.findbox_config()` | VS Code 1.151 `editor.find.*` defaults (`loop_back`, `seed_setting: Always`, `auto_find: Never`, `cursor_move_on_type`) |
| `App.findbox_refresh_text()` | Refresh `findbox_text` when buffer id or revision changed |
| `App.findbox_open(replace, mut cmds)` | Ctrl+F / Ctrl+H and the palette commands: clear multi-cursor, cache text, `open_find`/`open_replace`, apply effects, focus `query_id`/`replace_id` |
| `App.findbox_act(move act, mut cmds)` | `.Findbox { act }`: refresh cache, `s.findbox.act(...)`, apply effects, handle `focus_target` (`Act.Focus`), refocus input or return to editor |
| `App.findbox_apply()` | Drain `Effect`s: `.Reveal` selects; `.Replace` applies edits + `become_text` (one undo step); `.ReplaceText` calls `become_text` (one undo step); `.SelectAll` builds `aorta.cursors` (`cursors_new` + `cursors_add`, first span primary) and `adopt_cursors`; then `settle(true)` |
| `App.findbox_close()` / `App.findbox_escape(mut cmds)` | Hide without/with returning to the editor; Escape keeps the current match selected, clears the status notice and focuses `code_id()` |
| `App.findbox_sync()` | Called from `settle()`: tab switch disposes the model; revision change refreshes text + `editor_changed` + applies effects; selection only change sends `editor_selection` |
| `App.findbox_step(back)` | F3 / Shift+F3: `next_match_action` / `prev_match_action` (closed widget with a stored query starts without moving focus) |
| `App.findbox_next_selection(back)` | Ctrl+F3 / Ctrl+Shift+F3: next/previous literal match of the selection or word under the caret |
| `App.findbox_pump(now_ms)` / `App.findbox_wait_ms(now_ms)` | One bounded search slice per frame while `is_scanning` (4 ms wakes); arms/expires the closed-box options hint (`OPTIONS_HINT_MS` 2 s, hover pauses) |
| `App.findbox_focus(target, mut cmds)` | Maps `aorta.findbox.Target` to the widget id (`query_id`, `replace_id`, `toggle_id`, `button_id`, `twist_id`, `code_id`) |
| `App.findbox_pane()` / `findbox_minimap_w()` | Active pane rect in window points (single pane, preview half, or active split pane from `pane_layout()`), and its minimap width |
| `App.draw_findbox(mut v)` | `findbox_view_in` while revealed, `findbox_options_view` while the closed hint is on |
| `App.findbox_row_spans/cur_index/scope_spans()` + `App.findbox_draw_row(...)` | Editor row highlights from `match_spans`, `current_index` and `search_scope` (uses the look colours) |
| `App.findbox_ruler_marks(b, mut v, edge, height, total)` | Overview-ruler and minimap marks from `aorta.findbox.marks` for both find matches and the current match |

## Small hooks in existing files

- `app/main.blood`: `.Find { replace }` calls `s.findbox_open(replace, mut cmds)`;
  `.Findbox { act }` → `s.findbox_act`; `.FindNextSelection { back }` →
  `s.findbox_next_selection`; `.FindStep` → `s.findbox_step`; `.Escape` calls
  `s.findbox_escape` when the widget is revealed; the run loop calls `findbox_pump` and wakes
  for `findbox_wait_ms`. Old find/replace helpers and arms are removed.
- `app/view.blood`: root keys bind F3/Shift+F3 while the widget is closed (the widget handles
  them while focused), Ctrl+F3 / Ctrl+Shift+F3, and closed-box Alt+C/W/R/L/P. Root stack calls
  `s.draw_findbox(mut v)`. `draw_code_in` calls `s.findbox_draw_row(...)` for each visible row
  after `draw_search_spans`. The old inline `draw_find` and `find_id` are deleted.
- `app/editor_map.blood`: `ruler_marks` calls `s.findbox_ruler_marks(...)` and keeps main's
  search-result marks and selection-occurrence marks; the old find-bar colour helpers are gone.
- `app/palette.blood`: `"edit.find" | "edit.replace"` call `s.findbox_open(id == "edit.replace", mut cmds)`.
- `app/keybindings.blood`: `findInputFocussed` is `s.findbox.state.is_revealed()`.
- `app/fileops.blood`, `app/clone.blood`: close the widget with `s.findbox_close()`.
- `app/editplus.blood`: old inline find/regex/history code deleted; selection expand/shrink and
  surround remain.
- `app/findbox_hooks.blood` also owns the app-level tests for open/type/step/replace/escape,
  Ctrl+F3, Alt+Enter multi-cursor Select All, closed-box options hint, and sliced large-text
  Replace All (36 000 matches) in one undo step.

## Keys

While the widget is focused it owns Enter / Shift+Enter / Alt+Enter, Ctrl+Alt+Enter, Alt+C/W/R/L/P,
F3 / Shift+F3, Escape, Up/Down history, and the custom Tab ring. Globally (root view):
Ctrl+F, Ctrl+H, F3/Shift+F3 (when closed), Ctrl+F3/Ctrl+Shift+F3, and Alt+C/W/R/L/P (when closed,
showing the `FindOptionsWidget` hint).
