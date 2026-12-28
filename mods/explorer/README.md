# aorta.explorer

Lazy file-explorer tree logic ported from VS Code 1.151.0 and checked against its Explorer sources:
`workbench/contrib/files/common/explorerModel.ts`, `browser/views/explorerViewer.ts` (FileSorter,
ExplorerCompressionDelegate), `browser/views/explorerView.ts`, `browser/views/openEditorsView.ts`,
`workbench/browser/actions/listCommands.ts` (list navigation/selection commands),
`base/browser/ui/list/listWidget.ts` (TypeNavigationController, MouseController),
`base/browser/ui/tree/compressedObjectTreeModel.ts` and
`contrib/files/browser/views/explorerViewer` compact-folder part navigation;
`contrib/files/browser/fileActions` `incrementFileName` (simple and smart) lives in `names.blood`.

Only the root and folders the user opens are read, one level at a time, through `aorta.explorer_list`
(capped at `EXPLORER_MAX_ENTRIES` = 10,000 entries per folder, `truncated`/`total` kept). Visible rows are
flattened once per change into `rows` with an index map (`pos`); keyboard moves, wheel scrolling, pointer
hit tests and drawing only touch the visible rows. `.git` and (when enabled) git-ignored entries are hidden
using `aorta.ignore`. This package only reads directories; all disk changes (create, rename, move,
duplicate, recycle) are done by the app adapter through `aorta.files`.

## State (`std.Storable`, lives in `App.explorer`)

`Explorer` is plain owned data: no handles, files, processes, shims or closures. Everything can live in the
`S` type of `ui.app.Runner.next`. State: `root`, `dirs` (one `DirCache` per loaded folder), `expanded`,
`rows` + `pos`, `selected`/`anchor`/`focus` (row keys: path for files/folders, `@open` for Open Editors,
`@ed:<id>` for an editor, `@input` for an inline edit), `editors` (Open Editors), `open_expanded`,
`compact` (`explorer.compactFolders`, default true), `hide_ignored`, `scroll_top`, `clip`/`clip_cut`,
`edit` (inline rename/new file/new folder), `drag` (pressed/dragging/drop target), `type_query`/`type_active`/
`type_at_ms` (type-to-find), `compact_part` (active folder part of a compact row),
`pending_dirs` (watcher batch), `rev`, `error`.

## API (namespace `aorta.explorer`)

- Open/read: `Explorer.open(root)`, `load_dir(dir)`, `reload()`, `refresh()`, `set_hide_ignored(hide)`,
  `set_compact(on)`, `reveal(path) -> bool`, `root_error()`.
- Flatten (rebuilt by every mutator): `rows` (`Row { kind: Root|Dir|File|OpenHeader|Editor|Input, key, path,
  name, depth, expanded, top, editor, dirty, active, preview, input, parts }`). A compact row's `top` is the
  first folder of the chain, `path`/`key` the deepest, `name` the joined `a/b/c` label and `parts` its
  folder names.
- Selection/navigation (listCommands.ts): `click(key, ctrl, shift)`, `select_only(key)`,
  `clear_selection()`, `in_multi(key)`, `step(down, count, shift, ctrl)`, `page(down, shift, row_h, view_h)`,
  `jump(end, shift, ctrl)`, `toggle_focused()`, `select_all()`, `clear_key()` (Escape), `selected_paths()`,
  `selected_count()`. Plain Up/Down/Home/End/Page move focus and anchor only (selection stays); Shift+Up/Down
  grow/shrink via `expandMultiSelection`; Enter (`activate_focus`) toggles folders/sections and selects, files
  open pinned; Space (`space_focus`) toggles folders or selects and opens a preview; Ctrl+click toggles,
  Shift+click selects the visible range from the anchor; Ctrl+A selects the focused parent's shown subtree
  (and the parent itself when all were already selected).
- Folders: `toggle_key(key)`, `expand(key)` (Right), `collapse(key)` (Left), `collapse_all()`,
  `open_dir(path)`. Opening a folder expands its single-folder chain (`autoExpandCompressedChildren`); a
  collapsed compact row stays compact. On a compact row `Left`/`Right` move the active folder part
  (`part_index`, `collapse`, `expand`): `Left` underlines the previous part, then collapse, then parent;
  `Right` moves to the next part, then expands/applies.
- Type-to-find (listWidget TypeNavigationController): `type_text(text, now_ms)`, `type_backspace(now_ms)`,
  `clear_typeahead()`; 800 ms idle reset, first character starts after the focused row, later characters
  include it, prefix first then a single fuzzy run, focus+anchor move and the row is revealed; selection stays.
- Drag and drop: `drag_press(key, x, y)`, `drag_move(x, y, row_h)`, `drag_release() -> Option<DropReq
  { sources, dest, dest_name }>`, `drag_cancel()`, `is_dragged(key)`, `is_drop_row(key)`. 4 px threshold;
  dropping on a folder targets it, on the root row the root, on a file its parent; same-parent and
  into-itself/descendant drops are removed.
- Clipboard: `copy_selection(cut) -> u64` (dedupes nested paths), `clear_clip()`, `can_paste()`,
  `paste_target()` (focused folder, else parent of focused file/editor, else root).
- Inline edit: `begin_new(File|Folder) -> target_dir`, `begin_rename(key) -> bool`, `cancel_edit()`,
  `end_edit()`, `created(path)`, `renamed(old, new)`, `moved(old, new)`, `deleted(paths)`, `remap_paths(old, new)`.
  New items appear as an `Input` row at the top of the target folder's children; rename replaces the row in place.
- Open Editors: `EditorItem { id, name, path, dirty, active, preview }`, `set_editors(list) -> changed`,
  `editor_count()`. They are rows under `@open` and are skipped by file operations (`selected_paths`).
- Scrolling: `scroll_by(dy, row_h, view_h)`, `scroll_to(at, row_h, view_h)`, `ensure_visible(at, row_h,
  view_h)`, `scroll_focus(row_h, view_h)`, `row_at(y, row_h)`, `max_scroll(row_h, view_h)`.
- Watcher: `note_tree(path, removed)` marks the parent (and the folder itself) for reload and immediately
  drops caches/expansion/selection inside a removed folder; `flush_changes() -> bool` reloads each marked
  folder that is loaded/expanded once and rebuilds once.
- Names (`names.blood`): `increment_file_name(name, is_folder, smart)` (VS Code simple/smart) and
  `unique_paste_name(dir, name, is_folder)` (original leaf when free, then `a copy.txt`, `a copy 2.txt`, ...).

## Look integration (VS Code 1.151 Explorer under the polished chrome)

`app/look_adapter.blood` turns `s.explorer.tree` into `aorta.chrome.SideBar` sections: optional
`Open Editors` (only while tabs exist), the folder section titled with the root's leaf name with its
four header actions (New File, New Folder, Refresh Explorer, Collapse Folders in Explorer, always shown),
then collapsed `Outline` and `Timeline`. `app/view.blood` draws the persistent header with
`side_header_view`, the tree with the new `mods/chrome/sidebar.blood` `side_sections_live_view`, and the
bottom `Outline`/`Timeline` with `side_sections_view`.

`side_sections_live_view` keeps the polished `tree_row` geometry, colours, Seti icons (no folder icons),
22px rows, selection/focus/drop/cut styling and inline edit field (`input.background` + focusBorder), but
puts raw pointer/wheel/key/text input on the whole `side-body` (`SideAct.PointerDown/PointerMove/
PointerLeave/PointerUp/Scroll/Key/Text/Edit/EditSubmit/EditCancel`) so drag, multi-select, compact part
navigation, type-to-find and inline editing go through `aorta.explorer`. Section headers remain normal
buttons/actions. Hover uses `TreeRow.hover` (tracked from raw pointer moves) because live rows have no
per-row hit buttons. Inline field ids remain `root/body/top/side-frame/side/side-tree/side-body/row.<key>/
editline/fld`. `s.look_side_focus` marks the Explorer list focused (selected row focus outline, unfocused
active tab top border) and is cleared when the editor/tab is used.

## App adapter (`app/explorer_more.blood`)

State `ExplorerUi` (in `S` beside the tree): `tree`, `edit: ui.TextField`, `dialog` (`None|Delete|Move`),
pending click/drag bookkeeping, `last_active`/`last_root` for auto-reveal, wheel accumulator, `hover_key`,
`job`/`outbox` background worker state, `undo` stack, `fake_recycle`. Hooks are marked `explorer
integration` in `app/package.blood`, `app/state.blood`, `app/view.blood`, `app/look_adapter.blood`,
`app/look_side.blood`, `app/main.blood`, `app/files.blood` and `app/history_live.blood`.

- **Draw (virtualized):** `App.draw_explorer(mut v, body_h)` draws the header, the live tree body (only
  visible rows) and the bottom sections; `App.draw_explorer_dialog(mut v)` overlays the modal question
  dialog (Delete / Move with Cancel focused first) or the background job progress dialog (title, status,
  progress bar, "You can keep using the editor while this finishes.").
- **On input:** `App.look_side(act, mut cmds)` marks `look_side_focus` and routes acts into
  `App.explorer_act(move act, mut cmds)`: pointer down/move/leave/up (click vs multi-select vs drag),
  wheel, keys (Up/Down/Page/Home/End/Left/Right/Enter/Space/Escape/Delete/F2/Backspace/Ctrl+A/C/X/V/Z
  and printable chars), type-to-find text, inline field changes and submit/cancel, dialog answers, undo.
  Clicking a file opens a preview on release and focuses the Explorer list; double click opens pinned;
  clicking a folder twistie or row toggles on release; clicking the title row of an Open Editors editor
  activates it and focuses the editor.
- **Settings:** `explorer.confirmDelete` (default true) and `explorer.confirmDragAndDrop` (default true) are
  read from the open folder's `.vscode/settings.json` (JSONC via `aorta.vscode.parse_jsonc`). With the
  defaults, Delete and drag-drop show the question; turned off they act directly.
- **Disk actions (all through `aorta.files`):** New File/Folder use `create_file`/`create_dir`; F2 uses
  `rename`; Delete asks "Are you sure you want to delete...?" and on yes uses `recycle`; drag drop asks
  "Are you sure you want to move ... into ...?" and on yes uses `move_into`; Ctrl+X/V uses `move_into`;
  Ctrl+C/V uses `duplicate` then `move_into`/rename with `unique_paste_name` (copying into another folder
  keeps the original leaf if free, otherwise increments simple `a copy.txt`, `a copy 2.txt`). Open buffers
  are remapped by path on rename/move and closed on delete; errors go to the status line.
- **Background jobs:** folders (any folder, or more than 8 paths) are deleted/moved on the worker task in
  `app/main.blood` (channels + `ExplorerJob`/`ExplorerJobReply` messages): per-path progress is posted back
  and drawn in the progress dialog while the rest of the editor stays usable. `AORTA_TEST_RECYCLE=1` or
  `ExplorerUi.fake_recycle` makes job deletes use `Fs.remove_tree` instead of touching the real Recycle Bin.
- **Undo:** Ctrl+Z while the Explorer list has focus undoes the last Rename, Move (drag/cut-paste) or Copy
  (recycle/delete the copies), up to 50 entries. Preflight checks that the disk still matches what the
  operation left; if not it refuses without changing anything. Delete itself is not undoable because
  `aorta.files` has no restore-from-bin API.
- **Each update:** `App.explorer_sync()` refreshes Open Editors from `s.tabs.tabs()` and reveals/selects the
  active file when it changes (or Open Editors changed). `App.explorer_open(dir)` runs from `open_folder`.
- **Watcher:** `App.sync_live` forwards `LiveEvent.Tree`/`Rescan` to `explorer_note_tree` and calls
  `explorer_flush_tree()` once after the batch.
- **On exit:** nothing; `ExplorerUi` is plain data owned by `App`.

## Tests

```
tools\hb.ps1 -Lane explorer -Mods ignore test mods/explorer --engine native
ok listed=0 picked=21 executed=21 passed=21 failed=0 skipped=0 refused=0
```

`explorer_tests.blood` names the VS Code test or source rule for each case: explorerModel View Model
(properties, listing order, Rename/Move path remapping, Find case-insensitive on visible rows), explorerView
multi-selection and compact rows, listCommands focus/selection rules, list.selectAll scope, selectElement,
TypeNavigationController (first char after focus, refine, wrap, 800 ms reset, backspace), MouseController
click selection, drag/drop rules, clipboard/paste target, inline edit rows, Open Editors, watcher batching and
lazy reads, scrolling/page focus, compact row Left/Right part navigation, and a 50,000-entry fake directory
showing the 10,000 cap, one loaded folder, no rebuilds on navigation and a small visible slice. `names.blood`
ports fileActions.test.ts Increment file name simple and smart plus paste-name collision cases.

App-level tests live in `app/explorer_more.blood` (open/reveal/inline new/F2 rename/Ctrl+Z undo, copy/paste
naming + undo, confirmDelete/confirmDragAndDrop settings and dialogs, background folder delete with progress
and test double) and in `app/look_adapter.blood` (Explorer look model, git decorations, focus, keys).
Run `tools\hb.ps1 -Lane app test app --engine native` for the whole app suite. The real-window smoke test is
`powershell -NoProfile -ExecutionPolicy Bypass -File windows\uitest\Smoke-Explorer.ps1` (9 cases, fake recycle
in every run); set `$env:AORTA_UI_SMOKE_OPT_IN = '1'` for that shell first because desktop UI smoke tests
are opt-in (see `windows\SMOKE-TESTS.md`).

## Known gaps and remaining differences

- Only one workspace root (the app's single `s.root`); multi-root workspaces are not shown as separate roots.
- File nesting (`explorer.fileNesting`) and the Explorer find/filter widget are not drawn by this tree.
- Open Editors rows have no hover close (X) button; the Close button only works as an accessibility action
  on the section's rows. Outline/Timeline stay collapsed headers.
- The app runs untrusted temp folders in Restricted Mode, whose 26px banner shifts the side bar down; trusted
  folders show the Explorer at the reference position.
- `explorer.confirmDelete` / `explorer.confirmDragAndDrop` are the only Explorer settings read; other
  `explorer.*` settings (sort order, autoReveal toggles, file nesting) are fixed at VS Code defaults.
- Folder deletes/moves of very large trees run on a worker with a progress dialog and are not cancellable.
  Deletes cannot be undone (no restore-from-bin API); delete confirmation uses the test double only in tests.
- Upstream tests ported are the named cases listed above; the DOM/find-widget/multi-root/decoration tests of
  `explorerView.test.ts`, `explorerService.test.ts`, `openEditorsView.test.ts` and `fileActions.test.ts`
  (editor drop/paste and remaining DOM cases) are not applicable or not ported.
