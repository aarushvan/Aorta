# aorta.fileindex

Incremental, cancellable Quick Open file index. It replaces the blocking walk in
`app/palette.blood` (`App.sync_files` / `walk_files(..., 20_000)`) with a small state machine: every
call does a bounded amount of directory walking, and the app decides how often to advance it.

## What works

- **Incremental first scan.** `Index.start(root)` opens a `pkg/walk` walk; `Index.step(budget)`
  consumes at most `budget` walk entries. Each regular file is appended to `paths` immediately, so
  Quick Open can show the growing list while scanning. `budget == 0` uses `DEFAULT_STEP` (256).
- **Refresh without a half list.** Calling `start` again with the same root keeps the current
  `paths` visible and fills a private pending list. When the pass finishes, the pending list is
  swapped in whole and `rev` rises once. If the refresh is cancelled, the old list stays untouched.
- **Cancellation.** `Index.cancel()` abandons a pass. Partial results of a first scan remain
  visible and usable; a cancelled refresh leaves the previous list intact. `step` then does no work
  until the next `start`. `Index.reset()` cancels and clears everything to `.Idle`.
- **Root switching.** `start` with a different root clears `paths` at once (`rev` rises) and begins
  a first scan. `start("")` resets to `.Idle` with an empty list.
- **Same ignore policy as the search index, plus heavy build/cache folders.** `pkg/walk` with
  `GitIgnorePolicy.Always` and `hidden = true`: `.gitignore`, `.ignore`, `.rgignore` and
  `.git/info/exclude` apply, hidden entries such as `.github/ci.yml` and `.gitignore` are indexed,
  and `.git` is skipped. Directories named `.blood`, `target`, `dist`, `.venv` and `__pycache__`
  are always excluded at any depth (files with those names are still indexed). Those five names
  are one brace glob (`{.blood,target,dist,.venv,__pycache__}/`) rather than five separate exclude
  rules, so the walker does one match and one rule copy per visited entry instead of five; on a
  warm 21,000-file test workspace this cut a full walk from ~23 ms to ~20 ms, and a tree with
  nested `.gitignore` files from ~26 ms to ~23 ms (macOS arm64, native engine). Paths are
  workspace-relative with `/` separators.
- **Pre-sized lists.** `start` reserves room for the pending/visible list it is about to grow
  (from the previous list on refresh, or a modest initial batch on a first scan) and the walker
  reuses its root string instead of cloning it twice, which cuts reallocations and peak RAM on
  100,000+ file trees.
- **Bounded and honest.** `max_files` (default `100_000`, enough for a 100,000-file monorepo;
  `0` = unlimited, set with `set_max_files`) caps files per pass. When the cap is hit the pass ends
  `.Ready` with `full = true`.
- **Frame-budgeted stepping.** `Index.step_for(budget_ns)` walks in slices of `SLICE_ENTRIES`
  (32) between clock reads and returns after about `budget_ns` nanoseconds (at least one slice),
  so a frame never waits for a whole directory or tree. `Index.step(budget)` still counts entries.
  Unreadable roots/directories are counted in `errors`; the walk continues past unreadable
  subdirectories. A missing root ends `.Ready`, empty, with `errors > 0`.
- **Plain data, `std.Storable`.** `Index` owns the walk and all lists itself. No thread, process,
  channel, window or linear handle is created, so nothing has to live outside the app's `S`.

## Public API (`namespace aorta.fileindex`)

```blood
pub const DEFAULT_MAX: u64 = 100_000
pub const DEFAULT_STEP: u64 = 256
pub const SLICE_ENTRIES: u64 = 32

@derive(Copy, Eq, Show) pub enum State { Idle, Scanning, Ready, Cancelled }
@derive(Copy, Eq, Show) pub struct Step { visited: u64, added: u64, finished: bool, state: State }

pub struct Index {
    pub root: str
    pub paths: Vec<str>          // relative, '/' separators, visible at all times
    pub state: State
    pub scanned: u64             // files collected by the current pass
    pub errors: u64              // unreadable entries recorded by the current pass
    pub full: bool               // stopped at max_files
    pub rev: u64                 // rises whenever visible paths change
    pub max_files: u64
    // private: pending refresh list, refresh flag, walker
}

pub fn Index.new() -> Index
pub fn Index.set_max_files(mut idx: Index, max_files: u64)
pub fn Index.start(mut idx: Index, root: str)
pub fn Index.step(mut idx: Index, budget: u64) -> Step needs { std.sys.Fs }
pub fn Index.step_for(mut idx: Index, budget_ns: u64) -> Step needs { std.sys.Fs }
pub fn Index.cancel(mut idx: Index)
pub fn Index.reset(mut idx: Index)
pub fn Index.is_scanning(idx: Index) -> bool
pub fn Index.is_ready(idx: Index) -> bool
pub fn Index.is_idle(idx: Index) -> bool
pub fn Index.is_cancelled(idx: Index) -> bool
pub fn Index.len(idx: Index) -> u64
```

`Index.step` is the only call that needs `std.sys.Fs`; `start` only builds the lazy walker.

## App integration (`app/` is not changed by this module)

Add to `app/package.blood`:

```blood
Dep { name: "aorta.fileindex" }
```

Keep the index inside `S` (`std.Storable`), next to the palette:

```blood
pub index: aorta.fileindex.Index = aorta.fileindex.Index.new()
```

Required calls:

- **On folder open / "Open Folder":** `s.index.start(s.root.clone())` (an empty root resets).
- **On "Go to File" / palette open:** if `s.index.root != s.root || s.index.state is .Idle` call
  `s.index.start(s.root.clone())`. To force a fresh listing call `start` with the same root; that is
  the refresh path and keeps the old list usable until the swap.
- **Each frame (inside `App.update` or `draw`, not only while the palette is open):**
  `let step = s.index.step(256)` (or `step(0)` for `DEFAULT_STEP`). Do it once per frame; never
  loop `step` until done on the UI thread. Then, if the palette is open and
  `step.added > 0 || step.finished || step.visited > 0`, publish a snapshot:
  `s.palette.set_files(s.index.paths.clone(), listing)` where `listing` is `.NoFolder` for `.Idle`,
  `.Loading` for `.Scanning` with no visible paths yet, and `.Ready` once paths exist or the pass
  is `.Ready`/`.Cancelled`. Using `rev` (`last_rev != s.index.rev || last_state != s.index.state`)
  avoids rebuilding the palette when nothing visible changed.
- **On Escape / palette close (optional):** `s.index.cancel()` stops a scan that is no longer
  wanted. Partial or previous paths remain. The app may also let the scan finish in the background.
- **On exit / folder close:** `s.index.reset()` (or `s.index.start("")`). No other teardown exists.

Replace `App.sync_files` (the `walk_files(s.root, "", mut files, 20_000)` call) with the frame
step above so Ctrl+P no longer walks the folder synchronously.

## State and `S` in `ui.app.Runner.next`

`Index` is entirely owned plain data (`str`, `Vec`, numbers, enums, `Option<walk.Walk>`); the test
`new index is idle, storable and empty` checks `std.Storable` at compile time. There are no linear
handles, views, closures, files, processes or timers, so nothing has to live outside `S`. The only
resource is the in-progress walker value, dropped by `finish`, `cancel`, `reset`, a new `start`, or
dropping the state.

## Tests

From `Aorta`:

```powershell
tools\hb.ps1 -Lane fileindex check mods/fileindex
tools\hb.ps1 -Lane fileindex test mods/fileindex --engine native
```

Real output on 2026-12-28 (macOS arm64, native engine):

```
ok: check
ok listed=0 picked=12 executed=12 passed=12 failed=0 skipped=0 refused=0
```

`fileindex_tests.blood` uses real temporary directories (`std.r#test.TempDir`) for: defaults and
the `Storable` bound; one-entry steps growing a first scan and ignore rules for `.gitignore`,
`.git`, hidden files and nested folders; exact heavy-folder exclusion (pruned directories versus
similarly named folders that must stay indexed); cancellation of a first scan keeping partial
paths; refresh seeing added and removed files without exposing a half list (including cancel during
refresh); `max_files` capping and `full`; empty root, missing root with errors; switching roots and
resetting mid-scan.

## Known gaps

- No filesystem watcher or per-file events: "incremental" means the initial walk is sliced into
  bounded steps and refreshes are explicit rescans. `pkg/watch` can later drive targeted updates.
- Cancellation is checked between walk entries. One `walk.Walk.next()` call can list a whole
  directory, so a single enormous directory is the smallest unit of delay; `budget` counts walk
  entries, not milliseconds. For a strict frame-time cap the app should call `step` with a small
  budget (for example 64) once per frame.
- `paths` arrives in walk order, not sorted; the palette already ranks with `core/fuzzy`.
- A pass that ends because the file count equals `max_files` reports `full = true` even if the walk
  happened to have no more files.
- No persisted cache between runs, and no integration with `aorta.search`'s own `Files`/`serve_index`
  path is included here.
