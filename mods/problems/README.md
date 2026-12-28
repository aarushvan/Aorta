# aorta.problems

Problems panel model for Aorta: diagnostics stored per file, filtered by severity and a text
query, grouped by file, and navigated with next/previous that wrap. Pure owned state and
functions; no files, threads, drawing or UI.

## State and `std.Storable`

Everything the module keeps is plain owned data (`Vec<str>`, `Vec<Diagnostic>`, `Option<u64>`,
`u64`, `bool`): `Problems`, `Diagnostic`, `Range`, `Filter`, `Group`, `Counts` and `Severity` all
satisfy `std.Storable` (checked by a test). Keep `problems: Problems` and `filter: Filter` inside
the `S` type of `ui.app.Runner.next`. Nothing needs to live outside `S`: there are no linear
handles, tasks, files, views or closures. `groups`/`filtered` return small allocated `Vec`s, so
keep the returned `Vec<Group>` or `Vec<Diagnostic>` only for the frame that draws it (do not store
it in `S` to avoid allocating; store `Problems` and call `groups` each frame).

## API (`namespace aorta.problems`)

- `@derive(Copy, Eq) pub enum Severity { Error, Warning, Info, Hint }` with
  `Severity.label(s) -> str` ("Error", "Warning", "Info", "Hint").
- `@derive(Copy, Eq) pub struct Range { start_line, start_col, end_line, end_col: u64 }` —
  zero-based lines and character columns, end exclusive. `Range.at(line, col)`,
  `Range.span(sl, sc, el, ec)`, `Range.contains(r, other) -> bool`.
- `pub struct Diagnostic { file, severity, message, range, code = "", source = "", id = 0 }`
  (`code` is searched by the query; `source` is not; `id` is assigned by the model and ignored
  on input).
- `pub struct Filter { errors = true, warnings = true, infos = true, hints = true, query = "" }`
  — `Filter.all()`, `Filter.only(a, b?, c?)` (only the named severities), `f.enable(sev)` /
  `f.disable(sev)` (return a new filter), `f.severity_on(sev) -> bool`. `query` is trimmed,
  lowercased and split on spaces; every term must occur in the message, file or code.
- `pub struct Group { file, items: Vec<Diagnostic> }`, `@derive(Copy, Eq) Counts { errors,
  warnings, infos, hints, total }`.
- `pub struct Row` / `p.hierarchy(f)` — `RowKind { Folder, File, Diagnostic }`, nested folder rows
  built from file paths (depth 0 at the top) with aggregated severity counts and stable keys;
  `p.hierarchy_collapsed(f, collapsed)` omits descendants of listed folder/file keys.
- `pub struct Problems` — files are grouped in the order they first got a diagnostic; within a
  file diagnostics keep the order supplied. Diagnostics live in one bucket per file, so
  `groups`, `filtered`, `page`, `count`, `counts` and navigation scan each stored diagnostic once.

| Call | Returns | Meaning |
|---|---|---|
| `Problems.new()` | `Problems` | Empty store, no active diagnostic, ids from 1. |
| `p.set_file(file, diags)` | `u64` | Replace one file's diagnostics (fresh ids, `file` forced); empty removes the file. Existing files keep their group position; other files and the active id stay. |
| `p.add(d)` | `u64` | Append one diagnostic, returning its new id; new file joins group order at the end. |
| `p.replace_all(diags)` | `u64` | Clear and add all; group order is first seen; active cleared; ids restart at 1. |
| `p.clear_file(file)` | `bool` | Remove one file's diagnostics and its group entry. Active id is left (may become stale). |
| `p.clear()` | `()` | Remove everything, clear active, reset ids. |
| `p.len()` / `p.is_empty()` | `u64` / `bool` | Stored count before filtering. |
| `p.files()` | `Vec<str>` | Files with diagnostics in group order. |
| `p.active()` | `Option<u64>` | Active id, possibly stale or hidden by the filter. |
| `p.current(f)` | `Option<Diagnostic>` | Active diagnostic if stored and passing `f`. |
| `p.focus(id)` | `bool` | Make a stored id active; false if unknown. |
| `p.blur()` | `()` | Clear the active id. |
| `p.groups(f)` | `Vec<Group>` | Filtered diagnostics grouped by file; empty groups omitted. |
| `p.filtered(f)` | `Vec<Diagnostic>` | Flat filtered list in navigation order (group order, then file order). |
| `p.page(f, offset, limit)` | `Vec<Diagnostic>` | One window of the flat filtered view, cloning only the rows in `[offset, offset+limit)` for viewport drawing. |
| `p.hierarchy(f)` / `p.hierarchy_collapsed(f, collapsed)` | `Vec<Row>` | Flattened folder -> file -> diagnostic UI rows with depth, stable keys, per-severity counts and optional collapsed folder/file keys. |
| `p.count(f)` / `p.counts(f)` | `u64` / `Counts` | Filtered total / per-severity totals. |
| `p.next(f)` | `Option<Diagnostic>` | Select and return the next filtered diagnostic, wrapping last -> first. |
| `p.prev(f)` | `Option<Diagnostic>` | Select and return the previous filtered diagnostic, wrapping first -> last. |

Navigation when nothing passes `f`: clears active and returns `.None`. When there is no active
id, or the active id is hidden by `f` or was removed/replaced by an update, `next` picks the
first filtered diagnostic and `prev` picks the last. `set_file` assigns fresh ids even when
replacing the same file, so an active picked before the update is stale afterwards.

## App integration

State kept by the app inside `S`: `problems: aorta.problems.Problems`,
`filter: aorta.problems.Filter`, and optionally the query input string as part of `filter.query`.
Nothing needs to live outside `S` (no linear handles or tasks).

Startup (once):

```blood
let problems = aorta.problems.Problems.new()
let filter = aorta.problems.Filter.all()
```

On diagnostics arriving (save, build, LSP publish):

```blood
// Replace one file's list with fresh diagnostics (file field is forced to the path).
let n = problems.set_file(path, [
    aorta.problems.Diagnostic {
        file: path, severity: .Error, message: "mismatched types",
        range: aorta.problems.Range.span(8, 4, 8, 12), code: "E0308",
    },
])
// Or append one: let id = problems.add(diag)
// Whole-project refresh: let n = problems.replace_all(all_diags)
// File closed / clean: let _ = problems.clear_file(path)
```

On input (panel commands, clicks, query editing, severity toggles):

```blood
// Severity checkboxes and query box edit the filter (enable/disable return a new filter).
filter = filter.disable(.Warning)          // toggle off warnings
filter = filter.enable(.Warning)           // toggle back on
filter.query = typed_text                  // case-insensitive, space-separated terms

// Next/previous problem (F8 / Shift+F8). Returns the diagnostic to jump to.
if problems.next(filter) is .Some(d) {
    // open d.file and move the cursor/selection to d.range.start_line / d.range.start_col
}
if problems.prev(filter) is .Some(d) { /* same */ }

// Clicking a row in the panel: select that stored id, then read it back.
if problems.focus(clicked_id) {
    if problems.current(filter) is .Some(d) { /* jump to d.range */ }
}
problems.blur()                            // panel loses selection
```

Each frame (panel drawing):

```blood
let groups = problems.groups(filter)       // Vec<Group>, already filtered, grouped by file
for g in groups {
    // draw g.file header, then each g.items[k] (message, range.start_line + 1, severity label)
    // severity label: d.severity.label(); row click -> problems.focus(d.id)
}
let c = problems.counts(filter)            // c.errors, c.warnings, c.infos, c.hints, c.total
let active = problems.current(filter)      // highlight the active row, if any
```

On exit: no call is needed. `Problems` owns only memory and there are no handles, tasks, files or
windows to close; it is dropped with `S`.

## Test command and output

From `Aorta`:

```
powershell -NoProfile -ExecutionPolicy Bypass -File tools\hb.ps1 -Lane problems test mods/problems --engine native
```

Real output:

```
ok listed=0 picked=12 executed=12 passed=12 failed=0 skipped=0 refused=0
```

`... -Lane problems check mods/problems` prints `ok: check`. No files, network, processes or
settings are used. Tests cover the empty store, grouping/order/id assignment, severity filters,
case-insensitive multi-term queries over message/file/code, wrapping next/prev across groups,
hidden/stale active recovery, per-file update preserving other files, add/clear_file/clear/
replace_all, focus/blur, counts, range containment, labels and `std.Storable`.

## Known gaps

- No sorting by severity or position within a file: diagnostics appear in the order supplied.
- No persistence/JSON: the app decides whether to rebuild diagnostics on startup.
- The text query is a case-insensitive substring AND over whole terms; no quotes, regex, glob on
  file, or matching source names.
- The UI drawing, jump-to-location in the editor, and severity/query widget handling are the
  app's job; this module supplies model state and queries only.
