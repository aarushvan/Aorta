# aorta.testtree

Test explorer model for Aorta: suites and cases with pass/fail/skip/running status, duration and
message; a filtered hierarchy tree; case selection; rerun plans; and stable-id lookups.

No files, processes, threads or UI views are in this module. It is pure owned data and functions
(`Vec`, `str`, numbers, enums), so the `Explorer`, `Filter` and any `Tree`/`RerunPlan` snapshot
work inside the app's state `S` type of `ui.app.Runner.next` (`std.Storable`). Nothing here is
linear or holds a handle or view, so nothing has to live outside `S`. Keep the process or task
that actually runs tests outside `S` as the app already does for jobs; pass results into
`Explorer.record`/`set_cases` when they arrive.

## What works

- **Cases and suites**: `record` upserts by normalized suite path and trimmed case name, updating
  status, duration and message in place and keeping the id. `set_cases` replaces one suite's cases
  while preserving ids and selection for names that survive, folds repeated names (later entry
  wins), skips blank names, and drops the suite from model order when the list is empty. `add`
  takes a `TestCase` value. `remove_suite`, `remove_subtree` and `clear` remove cases.
- **Normalization**: suite paths turn `\` into `/`, trim each segment, drop empty and `.` segments
  and join with `/`. Suite names are otherwise case-sensitive; case names are trimmed and
  case-sensitive. `""` is the root suite (top-level cases). Case names and messages are searched
  case-insensitively by the filter, but keys are exact after normalization.
- **Lookups**: `find(id)`, `find_named(suite, name)`, `id_of(suite, name)`; ids start at 1, are
  never 0, and are never reused while the explorer lives, including after a case is removed;
  `clear` empties everything and resets the counter so the next id is 1. `cases_in(suite)`
  returns direct cases only.
- **Filter**: status toggles (`passed`, `failed`, `skipped`, `running`) plus a text query.
  `Filter.all()`, `Filter.only(status)`, `Filter.enable`/`disable`/`with_query` mutate in place
  (they return nothing, so bind the filter to a local first). Query terms are split on spaces,
  tabs, CR and LF; every term must occur in the case's suite path, name or message. Empty query
  matches all enabled statuses. `filtered`, `counts` (total/passed/failed/skipped/running and
  duration sum) use it.
- **Selection**: held on each case, so it survives filtering and result updates and disappears
  only when the case is removed. `select(id, on)`, `toggle(id)`, `select_status(status)`,
  `select_failed()`, `select_ids(ids)`, `clear_selection()`, `is_selected(id)`, `selected()`,
  `selected_ids()`, `selected_count()`.
- **Tree**: `tree(filter)` returns `Tree` with `nodes[0]` a hidden root; `nodes[1..]` are rows in
  pre-order (suite, its direct cases, then child suites). Rows carry `depth` (top level 0),
  `parent`, `kind`, `name` (segment for suites, case name for cases), `suite` (full suite path),
  `case_id` (stable explorer id for case rows, 0 for suites), `status` (`Some` for cases), own
  `duration_ms`/`message` for cases, `selected` for cases, and `counts`/`duration_ms` summed over
  the visible subtree for suites. Suites with no visible case are omitted, ancestors of visible
  cases are kept even with no direct case, and ordering is model order within a suite and
  first-seen order among sibling suites. `Tree.rows` skips the hidden root; `Tree.len` counts
  rows; `Tree.node(id)` looks up by node id; `Tree.find_case(case_id)` finds a visible case row
  by its stable id. Node ids are positions for that tree only; `case_id` is the durable key.
- **Rerun**: `Rerun.FailedOnly` (every currently failed case), `.Selected` (every selected case,
  any status), `.All` (every stored case), `.Single(id)` (that case if it still exists).
  `rerun(mode)` ignores the view filter and returns a `RerunPlan { suites, cases }` in model order
  with unique suites in first-chosen order. `rerun_named(suite, name)` is single-by-name.
  `begin(plan)` marks planned cases `Running`, clears duration and message, keeps ids/selection,
  skips ids that no longer exist, and returns how many were marked.
- **Status**: `Status.label()` and `Status.is_terminal()`.
- **Presentation**: `badge_for(status)` / `badge_for_kind` / `queued_badge()` give crisp pass/fail/running/skipped/queued badges (`Badge.fg`/`bg`, `Badge.contrast()` verified >= 4.5); `format_duration(ms)` renders `12 ms` / `1.4 s` and `duration_pill(ms, row_width)` places the right-aligned pill; `summary_bar(counts, x, y, width)` returns contiguous progress segments; `empty_state(explorer, filter)` distinguishes an empty model from a filter hiding every case.

## Test command and output

```
Aorta\tools\hb.ps1 -Lane testtree test mods/testtree --engine native
ok listed=0 picked=15 executed=15 passed=15 failed=0 skipped=0 refused=0
```

```
Aorta\tools\hb.ps1 -Lane testtree check mods/testtree
ok: check
```

Tests are in `testtree.blood` in this folder and cover upserts, replacement and id/selection
preservation, removal and subtree boundaries, selection, filters and counts, tree ordering,
depths, parents, counts and filtered-away suites, all four rerun modes, stale plans, lookups, status badges and contrast, duration formatting/pills, summary bar geometry and empty states.

## Known gaps

- No view or key handling is included; the module is model-only, so no Taste Skill UI rules apply
  here. A panel would draw `Tree.rows()` with paths/theme colors from `app/theme.blood` and call
  `toggle`/`select_failed`/`rerun`/`begin` on input.
- Duplicate case names cannot coexist in one suite: `record` updates the existing one in place and
  `set_cases` keeps the later entry.
- `rerun(.Selected)` and `.FailedOnly` are not restricted to visible rows; the app should pass a
  plan built from `selected_ids` or check status itself if it wants view-only reruns.
- Suites exist only while they hold at least one case. There is no separate discovery state for
  an empty suite, and a case is never created without a name.
- Node ids in a `Tree` are not stable across rebuilds; use `TreeNode.case_id` and
  `Tree.find_case` for durable references.

## Integration calls

The exact calls the app makes, per event:

### Each frame (drawing the explorer from state kept in `S`)

```blood
// e: Explorer, f: Filter and t: Tree are fields of S kept between frames.
let t = e.tree(f)                       // rebuild only when results, selection or filter changed
let rows = t.rows()                     // draw these in order; indent by row.depth
let header = e.counts(f)                // header totals over the whole filtered model
let plan = e.rerun(.FailedOnly)         // e.g. the "Rerun failed (N)" button label / count
let pending = plan.len()
// Row data: row.kind (.Suite/.Case), row.name, row.depth, row.suite, row.case_id,
// row.status, row.duration_ms, row.message, row.selected, row.counts.
// For a click on a row: t.node(row.id) or t.find_case(case_id).
```

### On input (key, click, test-result arrival)

```blood
// Filter edits (Filter is a field of S; mutators return nothing):
f.enable(.Failed)                       // status checkbox on
f.disable(.Passed)                      // status checkbox off
f.with_query(search_text)               // replace the text query
let only_failed = Filter.only(.Failed)  // or build a fresh filter, then e.tree(only_failed)

// Selection of rows:
let _ = e.toggle(case_id)               // flip one case; returns .Some(new_state) or .None
let _ = e.select(case_id, true)         // set one case explicitly
let picked = e.select_failed()          // select every failed case; returns the count
let chosen = e.select_ids(ids)          // select exactly these case ids (e.g. from row clicks)
e.clear_selection()

// Running a rerun from a button or key:
let plan = e.rerun(.FailedOnly)         // or .Selected, .All, .Single(case_id)
let plan = e.rerun_named("core/parser", "parses")
let marked = e.begin(plan)              // marks them Running, clears old duration/message
// Hand plan.suites / plan.cases (suite + name, or id) to the runner task outside S.

// Results arriving from the runner:
let id = e.record(suite, name, .Passed, duration_ms, "")          // upsert one case
let id = e.record(suite, name, .Failed, duration_ms, message)
let n  = e.set_cases(suite, cases)      // replace a whole suite from a report batch
let _  = e.remove_suite(suite)          // drop one suite's cases
let _  = e.remove_subtree("core")       // drop a suite and everything below it
// Lookups: e.find(id), e.find_named(suite, name), e.id_of(suite, name),
//          e.is_selected(id), e.cases_in(suite), e.suites(), e.cases().
```

### On exit

Nothing to close. The module owns no files, processes, tasks, channels or handles. Drop the
`Explorer`, `Filter`, `Tree` and `RerunPlan` values with `S`, or keep them if the app saves state;
`Explorer` and `Filter` are plain owned data. If a runner task is still going, the app closes that
task and its job channel separately; this module has no exit call.
