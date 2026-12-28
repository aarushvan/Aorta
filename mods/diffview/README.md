# aorta.diffview

Diff and merge-conflict display for Aorta: VS Code 1.151's default lines diff (ported to Blood and
checked against all 58 upstream diffing fixtures), a diff editor model and views in VS Code's 2026
Dark styling, and the merge-conflict CodeLens view (Accept Current Change / Accept Incoming Change /
Accept Both Changes / Compare Changes). Plain owned data plus views that emit actions; no files or
processes are touched by the model.

## Files

| File | What it is |
|---|---|
| `sequences.blood` | VS Code ranges (`OffsetRange`, `LineRange`, `Range`), `LineSequence`, `LinesSliceCharSequence` (character slices, word lookup, boundary scores). |
| `algorithm.blood` | Myers diff, dynamic-programming diff, heuristics (join/shift, word extension, short matches), range mappings. |
| `computer.blood` | `DefaultLinesDiffComputer`: line alignment, refine, moved-line detection; `compute_diff`, `compute_diff_with_raw`. |
| `model.blood` | Diff editor state (`DiffView`), rows, word spans, unchanged regions, revert one change, actions (`diff_act`), F7/Shift+F7 keys, sash/inline helpers. |
| `conflict.blood` | Conflict view state (`ConflictView`) over `aorta.merge`, display lines, accept/undo/next/prev/compare actions. |
| `view.blood` | `Look.dark2026()`, `diff_view(...)` and `conflict_view(...)` drawing with `ui.View` / `ui.paint_text` / `ui.paint_rect` and toolbar icon buttons. |
| `job.blood` | Background diff worker (`DiffJob`, `DiffReply`, `submit`, `serve`). |
| `demo.blood` | `aorta.diffview.demo.main` window, scenes, `--shot`, `--bench`. |
| `tests.blood` | Ported upstream tests: `defaultLinesDiffComputer.test.ts`, `verify`-style checks, all 58 fixture folders (canonical JSON comparison). |
| `view_tests.blood` | Model, revert, regions, word spans, conflict, worker and headless draw tests. |
| `testdata/diffing/` | 58 upstream fixture folders (`1.*`, `2.*`, `advanced.expected.diff.json`). |
| `THIRD-PARTY-NOTICES.md` | MIT (VS Code) and Apache-2.0 / NOTICE (RSCode) texts. |

## What works

- **Diff algorithm** (VS Code `DefaultLinesDiffComputer`): the exact advanced algorithm with dynamic
  programming for small files/slices, Myers for large ones, the heuristic sequence optimisations,
  word/sub-word extension, moved-line detection, bounded work (a deterministic work budget stands in
  for `DateTimeout`), and range translation. All 58 upstream fixtures match the expected JSON
  semantically (key order and whitespace independent, like upstream's `deepStrictEqual`); non-trimws
  fixtures also pass the reconstruction check (inner changes turn original into modified).
- **Diff model**:
  - aligned rows for side-by-side (same / changed / added / removed / filler), inline rows built from
    the same list (changed row = deleted line then added line);
  - word-level ranges from the algorithm's inner changes (the algorithm extends to whole words),
    empty ranges kept as insertion/deletion markers; tabs expand to 4-column stops; only the
    visible slice of a line is ever laid out for painting (very long lines stay fast);
  - added, deleted and renamed files: `FileInfo.kind`; added shows the empty original, deleted the
    empty modified side, renamed shows `old → new` and a `Renamed` note;
  - CRLF/LF differences alone are no change (lines are split like VS Code's `split('\n')` after
    newline normalisation); a missing final newline is a revertable change and is marked
    `\ No newline at end of file` when only it differs;
  - linked vertical scrolling (one aligned item list both columns share), scroll clamping;
  - hidden unchanged regions: `UnchangedRegion.fromDiffs` (min hidden 3, context 3, reveal 20),
    collapsed 24 px separator bars labelled `Expand N hidden lines`, top/bottom strips reveal 20 more lines, the
    centre unfolds the region, Collapse All / Show All, and the whole-file no-change case shows no bar;
  - overview ruler: two 15 px rulers (removed marks left, added marks right) and the viewport slider
    computed in O(1) per frame, with pure geometry helpers (`overview_mark_span`,
    `overview_slider_span`) and active-change emphasis;
  - visual polish helpers: `word_span_rect` (refined inline highlight rectangles, 3 px empty-span
    markers), `gutter_marker` (`+`/`-` badges with subtle line tints), `hunk_header_label`
    (`@@ -a,b +c,d @@`) and opt-in `DiffView.render_hunk_headers` header strips;
  - next/previous change with VS Code's `goToDiff` rule (first change whose modified start is after
    the cursor line, wrapping; previous is the last before it, wrapping), F7 / Shift+F7;
  - revert one change: `DiffEditorWidget.revert` semantics — the modified lines of the change are
    replaced with the original lines; text outside the change is kept, CRLF files stay CRLF, BOM is
    kept, a missing final newline stays missing unless the reverted change is the final-newline
    change, reverting a whole added/deleted file restores the other side exactly;
  - side-by-side / inline: inline below 900 px (`useInlineViewWhenSpaceIsLimited`, breakpoint 900)
    or when toggled; toolbar buttons in VS Code order (previous/next difference, toggle collapse
    unchanged regions, toggle inline view).
- **Conflict view**: `aorta.merge.parse` (unchanged) scans the markers; the view draws a CodeLens
  row above every unresolved conflict with VS Code's titles and ` | ` separators (current green
  block, incoming blue block, optional grey common-ancestor block), plain accepted lines after
  resolving, notices `"Resolved r of n conflicts; u left."` / `"All conflicts resolved (n of n)."`,
  Next/Previous skipping resolved conflicts with the extension's notices, Undo (Ctrl+Z), and
  Compare Changes returning the two virtual documents (`left` = every conflict's current content,
  `right` = incoming) and the title `"{file}: Current Changes ↔ Incoming Changes"`. Malformed
  markers leave the buffer alone and report the first fault with its line.
- **Background diff**: `job.blood` provides the worker the app forks in its scope (same pattern as
  `aorta.git` / `aorta.blame`). The demo's 20,000-line scene sends a `DiffJob` and polls
  `replies`; the window draws a busy screen and stays responsive until `DiffView.adopt` takes the
  result. The 5 s default budget and the worker's timing are real measurements (see below).

## State and lifetime

Keep one `DiffView` and/or one `ConflictView` in the app state `S` of `ui.app.Runner.next`. Both hold
only `str`, numbers, `bool`, `Option`, `Vec` and plain enums (`LinesDiff`, `UnchangedRegion`,
`aorta.merge.Merge`, ...), so they satisfy `std.Storable`; nothing needs closing. `DiffJob` /
`DiffReply` and the `serve` function run in a worker fork; the two `Channel`s are linear and must
live outside `S` (in the runner scope), as the demo shows.

## Exact integration calls

```blood
// On open / when either text changed (small files), or on the worker reply (large files):
let mut st = aorta.diffview.DiffView {}
aorta.diffview.DiffView.load(mut st, info, original_text, modified_text, aorta.diffview.DiffOptions.standard())
// Large files: fork aorta.diffview.serve(jobs, replies) in a scope, then
let _ = aorta.diffview.submit(jobs, gen, original_text, modified_text, options)
// each frame while waiting: if replies.drain(mut batch) > 0 { for r in move batch { if r.gen == gen {
aorta.diffview.DiffView.adopt(mut st, info, original_text, modified_text, options, move r.diff)
// } } }  (and keep a timer alive only while waiting)

// Every frame, inside draw (fills the parent; pointer coordinates are view-local):
aorta.diffview.diff_view(mut v, st, look, |move act| Msg.Diff { act: move act })
// or for a conflicted buffer:
aorta.diffview.conflict_view(mut v, cv, look, |move act| Msg.Conflict { act: move act })

// On input:
let e = aorta.diffview.diff_act(mut st, move act, page_rows)      // page_rows = visible body rows
match e.text { .Some(t) => apply_to_buffer_as_one_edit(t), .None => () }   // revert: new modified text
let e = aorta.diffview.conflict_act(mut cv, move act, page_lines)
match e.compare { .Some(req) => open_diff(req.left, req.right, req.title), .None => () }
// accept / undo: apply e.text to the buffer with the normal document edit path, then show e.notice;
// do NOT reload `cv` from the old buffer text (the view already holds the new state).

// On exit: nothing. Drop the state; close jobs, join the worker, release both channels
// (std.sync.Channel.close(jobs); Task.join_ok(task); Channel.release(move jobs/replies)).
```

`look` is `aorta.diffview.Look`; either use `Look.dark2026()` (VS Code 1.151 default theme
values) or fill it from `app/theme.blood`. `aorta.diffview.key_action(key, mods)` maps F7 /
Shift+F7 to `NextChange` / `PreviousChange` if the app prefer its own key router.

`page_rows` for the diff view is `max(1, floor((h - TOOLBAR_H - HEADER_H) / ROW_H) - 1)`; for the
conflict view `max(1, floor((h - TOOLBAR_H) / ROW_H) - 1)`.

## Timings (`diffview.exe --bench`, native, this PC)

The bench builds a real 20,000-line file (one changed line, one 2-line insertion, one deleted line),
then diffs, loads and draws it:

```
compute_diff(20,000 lines): 47324 us  changes=3  moves=0  hit_timeout=false
DiffView.load (compute + rows + item list): 58715 us  rows=20002  items=20002  changes=3
diff_view first frame (cold): 902 us  nodes=24
diff_view steady frame: 38 us over 60 frames (25781 fps equivalent)
```

So a 20,000-line diff takes about 47 ms of CPU and about 59 ms to load into the view; run it in the
worker so the window never waits (the interactive F9 scene does exactly that and shows the worker's
elapsed ms in its notice), and drawing is about 0.04 ms per frame with 24 scene nodes regardless of
file size (visible rows are painted, not laid out as nodes).

## Tests, demo and screenshots

```powershell
$env:AORTA_GATE='2'
tools\hb.ps1 -Lane diffview -Mods merge check mods/diffview
tools\hb.ps1 -Lane diffview -Mods merge test mods/diffview --engine native
tools\hb.ps1 -Lane diffview -Mods merge build aorta.diffview.demo --dev -o .blood/diffview.exe
.blood\diffview.exe --bench
.blood\diffview.exe --scene diff --size 1280x760 --shot .blood\diffview-shots\diff.png
```

Real output of the commands above (Blood 0.0.19, native engine):

```
> tools\hb.ps1 -Lane diffview -Mods merge check mods/diffview
ok: check

> tools\hb.ps1 -Lane diffview -Mods merge test mods/diffview --engine native
ok listed=0 picked=21 executed=21 passed=21 failed=0 skipped=0 refused=0
```

The 21 tests are: `tests.blood` — raw-change capture and timeout signal, reconstruction of assorted
edits, the RSCode move-detection regression, Myers on slices, line-range mapping and slice
translation, all 58 upstream fixtures (semantic JSON equality + reconstruction), `verify_lines_diff`
cases, and the every-fixture validity check (only `invalid-diff-bug` and `invalid-diff-trimws` with
`ignoreTrimWhitespace=true` are Invalid, as upstream expects). `view_tests.blood` — row alignment
and `goToDiff` navigation, revert with CRLF/BOM/final-newline cases, added/deleted/renamed files and
30,000-byte lines, word spans and markers, hidden unchanged regions and reveal/collapse/show-all,
layout helpers (inline breakpoint, sash, scroll clamp, tab expansion), conflict actions/undo/
navigation/compare/malformed/CRLF, the background worker, and three headless `ui.Scene` draw tests
(side-by-side, inline below 900 px, hidden regions, 2,000-line file with a constant node count,
conflict states, and clicking the real Next Change toolbar button).

Demo scenes (`--scene` or F1..F9): `diff`, `inline`, `hidden` (collapsed unchanged regions),
`conflict`, `added`, `renamed`, `deleted` (Shift+F7), `large` (F9, 20,000 lines in the background
worker). In the views: F7 next change, Shift+F7 previous, wheel / arrows / PageUp / PageDown /
Home / End scroll, click the arrow to revert one change, click the links above a conflict, Ctrl+Z
undoes the last resolution, click a hidden-region bar to unfold or its top/bottom strips to reveal
20 more lines. `--shot` writes a deterministic screenshot (for `large` the sync path is used so the
picture is complete).

Screenshots taken with `--size 1280x760` (outside git, under `.blood/diffview-shots/`):
`diff.png`, `inline.png`, `hidden.png`, `conflict.png`, `added.png`, `deleted.png`, `renamed.png`,
`large.png`.

## Known gaps

- `mods/compare` is superseded by the ported VS Code algorithm in this package (the task says not
  to edit it; it stays as it was). `mods/merge` is still used for marker scanning.
- The row alignment inside one change block pairs lines from the top (min of both sides, extras as
  added/removed); VS Code's inner-hunk view-zone alignment splits a block at inner change lines
  instead, which can place a moved line differently inside a multi-line replace block.
- Word spans are painted as background rectangles positioned by a fixed monospace character advance
  (12.5 pt × 0.6 em); non-ASCII double-width characters and tab stops inside a highlight may sit a
  pixel or two off. Tabs themselves are expanded to 4 columns for display.
- There is no horizontal scroll: long lines are clipped at the pane edge (painted slice only).
- There is no selection, copy, word wrap, `originalEditable`, line-level editing, moved-blocks
  connector lines, or inline-revert of a selection; revert is per change block as asked.
- The conflict view replaces the marker lines with clean coloured blocks instead of showing the
  `<<<<<<<` / `=======` / `>>>>>>>` lines and the after-text `(Current Change)` of VS Code's inline
  decorator mode; the common-ancestor block is hidden by default (`show_base`), and resolved
  conflicts are removed from navigation using `aorta.merge`'s skip-resolved behaviour.
- Malformed marker layouts are refused whole (aorta.merge), whereas VS Code's merge-conflict
  extension decorates the conflicts it matched before the fault; the first fault and line are shown.
- `aorta.merge` parser semantics (7-character prefixes, `=======` exact) are those of mods/merge.
- Not ported: the 3-way merge editor model (`merge_editor.rs` `MergeModel` smart/dumb combine, view
  zones, alignment, `DocumentRangeMap`), the @vscode/diff "package" backend (`ExternalLinesDiffComputer`
  and `package.expected.json`), the legacy line diff computer, accessible diff viewer, diff editor
  decorations beyond word spans, and RSCode's full editor-pane/tab/sash wiring in
  `diff_editor_view.rs` / `merge_editor_view.rs` (only the model pieces used above were translated;
  the views are drawn from VS Code's sizes and colours).
- Upstream diffing fixtures are compared on the built-in advanced algorithm; RSCode's extra
  `package_hides_only_single_line_trim_edits_on_both_sides` and `package_move_at_eof_*` cases belong to
  the package backend and are not ported.
