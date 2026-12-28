# aorta.quickfix

Quick-fix menu model for code actions returned by a language server: kind filtering, preferred
action ordering, disabled actions, keyboard/click selection, and rejection of stale replies. The
module owns plain data and draws no UI; the app sends the `textDocument/codeAction` request,
converts the reply, and draws and applies the chosen action.

## Files

- `quickfix.blood` - `Action`, `Filter`, `Request`, `Menu`, `Reply`, `QuickFix`, and the pure
  `kind_matches`, `Filter.allows`, `arrange` functions.
- `code_actions_on_save.blood` - `editor.codeActionsOnSave` parsing (`Toggle`, `Entry`,
  `Setting`), save reasons, execution plans (`Plan`, `plan_on_save`, `plan_focus_change`),
  subset removal (`create_code_actions_on_save`), exclusions (`excluded_kinds`,
  `excludes_action`, `is_excluded`) and action filtering (`kind_allowed`).
- `menu_ui.blood` - pure presentation model for the code-actions menu: dark/light `MenuLook`
  palette, action-kind icon badges (`ActionKind`, `BadgeGlyph`, `kind_badge_colors`), preferred
  star pill, group section headers (`menu_sections`), keyboard-focus highlight pill
  (`focus_pill_rect`/`focus_pill_for`), row/badge layout helpers and viewport-clamped popover
  placement (`menu_geometry`).
- `menu_ui_tests.blood` - native tests for the menu presentation helpers.
- `quickfix_tests.blood` - in-memory native tests for the quick-fix menu rules below.
- `code_actions_on_save_tests.blood` - in-memory native tests for on-save configuration parsing,
  kind hierarchy, ordering, exclusions and focus-change triggering.

## State placement

Everything the module keeps is owned data (`u64`, `str`, `bool`, `Option`, `Vec`): `QuickFix`,
`Request`, `Menu`, `Action`, `Filter` and `Reply` all satisfy `std.Storable` (checked by a
test). Keep one `qf: aorta.quickfix.QuickFix` inside the `S` type of `ui.app.Runner.next`.
Nothing needs to live outside `S`: there are no linear handles, tasks, files, views or closures.
`actions()`, `menu()`, `pending()`, `selected()` and `step()` return small cloned values; use them
for the frame that draws the menu, or read `actions()` once per frame while a menu is shown.

## Calls the app makes

### Once

```blood
let qf = aorta.quickfix.QuickFix.new()
let filter = aorta.quickfix.Filter.kinds(["quickfix"])   // or Filter.all() for every kind
```

### On a reply: convert LSP code actions to `Action`

For each entry `raw[i]` of the server's `result` array build one `Action`; the app keeps the
original payload (`edit`, `command`, `data`) itself, keyed by `i`:

```blood
let actions: Vec<aorta.quickfix.Action> = []
for (i, raw) in server_results {
    // raw is either a CodeAction { title, kind?, edit?, command?, isPreferred?, disabled?, ... }
    // or a bare Command { title, command, arguments? } (then edit = false, kind = "").
    actions.push(aorta.quickfix.Action {
        title: raw.title
        kind: raw.kind ?? ""                                  // "" when absent
        origin: i                                             // index into server_results
        edit: raw has an edit                                // workspace edit present
        command: raw.command.identifier ?? ""                 // "" when absent
        preferred: raw.isPreferred ?? false
        disabled: raw.disabled is present
        reason: raw.disabled.reason ?? ""                     // "" when absent
    })
}
let reply = qf.reply(ticket, current_rev, actions)   // Reply
match reply {
    .Ready => { /* qf.menu() is now shown; draw it */ }
    .Empty => { /* accepted, but nothing survived filtering: no menu */ }
    .Stale => { /* ignored: superseded, cancelled, edited, moved, closed or wrong revision */ }
}
```

Then complete (or fail with an empty list) the pending request
`qf.pending()` obtained when the request was sent.

### On input

```blood
// User invokes Quick Fix at byte offset `at` in `path` at document revision `rev`.
// Supersedes any pending request (its late reply will be .Stale) and closes any shown menu.
let ticket = qf.request(path, rev, at, filter)      // u64; pass it to the LSP request

// While waiting:
let gone = qf.cancel()                              // abandon pending (Escape); true if one was pending

// While the menu is shown:
qf.step(1)                                          // Down: next enabled row, wraps, skips disabled
qf.step(-1)                                         // Up: previous enabled row, wraps, skips disabled
qf.home()                                           // Home: first enabled row (skips disabled)
qf.end()                                            // End: last enabled row (skips disabled)
qf.page(1, visible_rows)                            // Page Down: move by visible_rows enabled rows, clamped
qf.page(-1, visible_rows)                           // Page Up: move up by visible_rows enabled rows, clamped
qf.select(row_id)                                   // highlight enabled row id (1-based); false if disabled/unknown
let clicked = qf.choose(row_id)                     // click: closes menu, returns action if enabled
let accepted = qf.accept()                          // Enter: closes menu, returns highlighted action
let closed = qf.dismiss()                           // Escape: closes menu, returns true if one was shown

// Keep the model honest as the editor changes:
qf.edited(path, new_rev)                            // after any edit: drops pending/menu for path from older rev
qf.moved(path, new_at)                              // after caret/selection move: drops pending/menu anchored elsewhere
qf.closed(path)                                     // buffer closed: drops pending/menu for path
```

`step`, `select`, `choose` and `accept` refuse disabled actions: disabled rows stay visible (with
their `disabled`/`reason`) but are never highlighted, chosen or accepted; when every action is
disabled `selected_id()` is `.None` and `accept()` returns `.None`.

### Every frame (while `qf.has_menu()`)

```blood
let m = qf.menu()                                   // Option<Menu> { ticket, path, rev, at, actions, selected }
for a in m.actions {                                // already filtered, ordered and numbered
    // draw row: a.title; disabled rows use a.reason as the hint and a muted color from app/theme
    // highlight the row whose a.id == m.selected; click -> qf.choose(a.id)
}
```

`m.selected` is the highlighted row id (`Option<u64>`); `a.id` is 1-based in menu order,
`a.origin` is the index in the server's reply array, and `a.preferred`/`a.disabled`/`a.reason`
are the server's flags. Closing the menu happens on `accept`, `choose`, `dismiss`, a new
`request`, or invalidation by `edited`/`moved`/`closed`.

### On exit

Nothing to close, release or join. Drop `QuickFix` with `S`.

## Behaviour

- **Filtering (`arrange`, `Filter.allows`, `kind_matches`):** an action is admitted only when it
  can run (`edit` true or `command` non-empty) and its `kind` passes the request's `Filter`.
  `only` holds LSP kind prefixes; empty means every kind (including actions with no kind). A
  prefix matches itself and dot-separated children: `"refactor"` matches `"refactor.extract"` and
  `"refactor.extract.function"`, not `"refactorx"`, and `"quickfix"` does not match
  `"quickfix.unused"`. Matching is case-sensitive. `Filter.hiding_disabled(f)` drops
  server-disabled actions; otherwise they stay in the menu.
- **Ordering (`arrange`):** enabled preferred actions first, then the remaining enabled actions,
  then disabled actions; each group keeps the server's order. A preferred disabled action stays
  with the disabled group. `arrange` then numbers the admitted actions `1..n` in that order.
- **Disabled actions:** carried with `disabled = true` and `reason`; they are never selected,
  stepped onto, chosen or accepted. The first enabled row is highlighted when the menu opens.
- **Keyboard selection:** `step` moves by enabled rows and wraps around them. `home` and `end`
  jump to the first/last enabled row, and `page(delta, rows)` moves by whole pages of enabled
  rows, clamping at the first/last enabled row (a zero delta or zero rows keeps the selection).
  Every movement skips disabled rows. Navigation changes only the selected row id: it does not
  clone or rebuild the action list on each key press, and `menu()` reflects the live selection.
- **Stale replies:** `reply(ticket, rev, actions)` returns `.Stale` and changes nothing when no
  request is pending, when the pending request has another ticket, or when `rev` differs from the
  revision passed to `request` (that pending request is dropped). Cancelled, superseded, edited,
  moved and closed requests have no pending entry left, so their late replies are `.Stale` without
  touching a newer pending request or shown menu. A second reply for an already answered ticket
  is `.Stale` and leaves the shown menu in place. A request always gets a new ticket (1, 2, ...),
  and starting one closes any shown menu.

## On-save code actions (`code_actions_on_save.blood`)

- **Parsing:** `Toggle.from_text` maps `always`/`explicit`/`never` case-sensitively, treats an
  empty string as `Blank` and any other string as truthy `Other`; `Toggle.from_bool` maps
  `true`/`false`. `Setting.object` preserves key order and `Setting.list` preserves user order.
- **Planning:** `plan_on_save(setting, reason)` returns a `Plan { kinds, excludes }`. `.Auto`
  never runs. Array settings run only on `.Explicit` in user order. Object settings run literal
  `always` (and, for explicit saves, `explicit` and `true`) entries; `never`/`false` entries
  become exclusions; subset removal drops configured children of a parent kind; `source.fixAll`
  kinds are stably ordered first.
- **Focus change:** `plan_focus_change(setting, trigger, auto_save)` mirrors
  `editor.codeActions.triggerOnFocusChange`: requires `trigger == true` and
  `auto_save == "afterDelay"`, then emits object entries that are literally `always` and are
  `source` or `source.*` kinds in configuration order, with exclusions.
- **Filtering:** `kind_allowed(kind, include, excludes)` applies hierarchical include matching and
  `excludes_action`; an exclusion is ignored when it also contains the requested include.

## Tests

From `Aorta`:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\hb.ps1 -Lane quickfix check mods/quickfix
powershell -NoProfile -ExecutionPolicy Bypass -File tools\hb.ps1 -Lane quickfix test mods/quickfix --engine native
```

Real output:

```
ok: check
ok listed=0 picked=151 executed=151 passed=151 failed=0 skipped=0 refused=0
```

Tests cover kind hierarchy and boundary cases, filter unions and `hiding_disabled`, dropping
actions with no edit/command, stable preferred-first and disabled-last ordering, origin and id
numbering, request/reply/empty/duplicate handling, superseded and wrong-ticket replies, revision
mismatch rejection, disabled rows refusing selection/step/choose/accept, all-disabled menus,
wrapping Up/Down plus Home/End/Page Up/Page Down navigation and live `menu()` selection,
`edited`/`closed`/`moved` invalidation (same revision/position and other paths untouched),
`cancel`/`dismiss` independence, `std.Storable`, and copy independence.

## Known gaps

- No `codeAction/resolve`: actions without an edit or command in the reply are dropped; the app
  does not resolve them later.
- No LSP request/response building/parsing: the app converts `CodeAction`/`Command` to `Action`
  and applies the workspace edit or runs the command for the chosen `origin`.
- No user-level disabling by title or kind beyond `Filter.only` and `Filter.hiding_disabled`, no
  text search or ranking beyond preferred-first. `menu_ui.blood` supplies grouping/header and
  popover geometry helpers; the app still owns actual painting.
- One editor-wide menu and one pending request per `QuickFix`; separate split views need separate
  `QuickFix` values.
- `at` is an opaque value compared only for equality; the module does not convert positions.
