# aorta.git

Source control over the user's installed Git: repository discovery, status, staging, commits,
branches, per-file diffs with single-hunk staging, gutter marks, and the sidebar panel state.

## What works

- **Discovery and execution**: `locate()` finds Git on `PATH` or the Windows/Homebrew install
  locations. `discover(g, folder, trusted)` finds the work tree above a folder, records the opened
  subfolder `prefix`, and, unless `trusted`, turns off repository-local filter programs and
  `core.fsmonitor` for reads. Child processes get `LC_ALL=C`, no inherited `GIT_*` redirects,
  `--no-pager`, `--no-optional-locks` on reads, and bounded timeouts.
- **Status**: porcelain v1 parsing into `Head` (branch, detached, unborn, upstream/ahead/behind/gone),
  and `Conflicted`, `Staged`, `Changed`, `Untracked` groups; renames keep `orig`.
- **Actions**: stage/unstage whole files with literal pathspecs (argument chunking for long lists),
  confirmed discard that refuses stale state, commit through stdin, branch create/switch, and
  switching/lookup of branches.
- **Diffs**: unified diff parsing driven by hunk line counts, binary/non-UTF-8 reporting, whole-file
  detection, and `move_hunk` to stage or unstage one hunk (re-reads and refuses stale hunks).
- **Marks**: `marks(base, text)` computes per-row added/changed/removed marks with Myers diff,
  CRLF- and BOM-insensitive comparison, and `Base` from the committed blob (`Repo.base`).
- **Worker and panel**: `serve` answers `Ask` jobs in order on a worker fork; `Panel` state and
  `panel_open`/`panel_refresh`/`panel_marks`/`panel_update`/`panel_receive` are plain owned data
  and can live in the app's `S` type of `ui.app.Runner.next` (`std.Storable`). Channels and the
  worker task are linear and must live outside `S`.
- **Sidebar view**: `git_panel` draws branch state and branch switching, commit message and Commit,
  problem and discard confirmation bars, grouped file rows with status letters and explicit
  Stage/Unstage/Discard buttons, and the unfolded file's diff with per-hunk Stage/Unstage buttons
  and Open. Up/Down move a selection through files and load that diff; Enter folds/unfolds the
  selected file. The cursor and scroll offset live in `Panel.cursor`/`Panel.top` and step through
  `panel_update(.Step { down, view })` and `.Scroll { dy }`, so keyboard state survives frames.

## Test command and output

```
Aorta\tools\hb.ps1 -Lane git test mods/git --engine native
ok listed=0 picked=94 executed=94 passed=94 failed=0 skipped=0 refused=0
```

The 31 tests from `src/vs/platform/git/test/node/localGitService.test.ts` are ported in
`local_git_service_tests.blood`; the other 63 cover the repository, diff, marks, panel and
upstream extension cases.

`Aorta\tools\hb.ps1 -Lane git check mods/git` prints `ok: check`. Tests create throwaway
repositories under the system temporary directory and clean them up.

## Known gaps

- No merge/rebase conflict resolution UI; conflicts are only grouped and staged whole.
- `move_hunk` refuses files that are not valid UTF-8; whole-file staging still works.
- `git_panel` is not yet called from `app/`; the app still has no source control sidebar wiring
  (see "Wiring the view" below).
- Keyboard navigation covers selection and folding only; staging, discarding and committing are
  explicit button presses. The panel does not show a confirmation for commit or branch switches
  (the existing panel state has none); discard has its two-step confirm.

## API

### Startup / exit

- `locate() -> Option<Git> needs { std.sys.Env, std.sys.Fs }` — call once at startup.
- `serve(tool: Option<Git>, jobs: std.sync.Channel<Job>, replies: std.sync.Channel<Reply>) needs { std.sys.Process }` — run in a fork/worker; exits when `jobs` closes. Send an `Open` job first. Close `jobs` and join on exit.

### Data types

- `Git`, `Repo { root, folder, prefix, .. }`, `Head`, `Group { Conflicted, Staged, Changed, Untracked }`
- `FileItem { path, orig, code }`, `Status { head, conflicted, staged, changed, untracked }`, `Branch`
- `Problem { Missing, NoRepo, TimedOut, Stale, Failed { message } }` with `Problem.text()`
- `LineKind { Same, Added, Removed }`, `DiffLine`, `Hunk`, `FileDiff`
- `MarkKind { Added, Changed, Removed }`, `LineMark { row, kind, below }`, `Base { Absent, Text { text }, Binary }`
- `Ask`, `Job`, `State`, `MarkSet`, `Did`, `Reply`, `Pick`, `Panel`, `Act`, `Effect`

### Direct repository calls (also run by the worker)

- `discover(g, folder, trusted) -> Repo`
- `Repo.status() -> Status`, `Repo.branches() -> Vec<Branch>`
- `Repo.stage(files)`, `Repo.unstage(files)`, `Repo.discard(file, group, confirmed)`
- `Repo.commit(message)`, `Repo.create_branch(name)`, `Repo.switch_branch(name)`
- `Repo.diff(file, group) -> FileDiff`, `Repo.move_hunk(file, group, hunk)`
- `Repo.base(path, orig) -> Base`, `marks(base, text) -> Vec<LineMark>`
- `Repo.rel(file) -> Option<str>`, `Repo.abs(rel) -> str`
- `Status.count()`, `Status.group(g) -> [FileItem]`, `Status.old_name(path) -> Option<str>`
- `parse_diff(path, group, text)`, `hunk_patch(path, hunk)`, `group_entries(head, entries)`

### Local Git service (`local_git_service.blood`)

Ported from `src/vs/platform/git/{common/gitObjectId,common/localGitService,node/localGitService}.ts`:

- `is_git_object_id(value)` / `isGitObjectId(value)` — 40-hex SHA-1 or 64-hex SHA-256 object ID.
- `LocalGitService.new()`, then `clone_repo`, `pull`, `checkout`, `checkout_commit`,
  `rev_parse`, `get_remote_url`, `fetch`, `rev_list_count`, `cancel`.
- Options: `GitAuth { url, authorization_header }`, `GitNetworkOptions`, `GitPullOptions`;
  failures are `GitExecError { message, stderr, stack, code, cancelled }`.
- `local_git_environment(base, auth)` builds the scoped credential environment;
  `redact_git_error` redacts header credentials; `is_fast_forward_pull_failure` classifies
  the fetch-and-retry case.
- `GitExec` is the injected command layer (`SystemGitExec` default); tests supply `FakeExec`.

### Panel calls

State: keep a `Panel` in the app's `S`; keep `jobs`/`replies` channels and the worker task in the
app's non-`S` runtime state. Poll `replies` each frame only while `panel.waiting > 0`.

- **On open folder**: `let e = panel_open(mut panel, folder, trusted)` then send `e.jobs`.
- **Each frame (after a save or focus gain)**: `e = panel_refresh(mut panel)`; send `e.jobs`.
- **Each frame for open buffers**: `e = panel_marks(mut panel, full_path, rev, text)`; send
  `e.jobs`. `rev` is any number that changes when the text changes; marks come back with that `rev`.
- **On input**: `e = panel_update(mut panel, act)`; send `e.jobs`. Handle `e.open` (open file),
  `e.reload` (reload those paths), `e.reload_all` (recompute marks/reload open files).
- **On worker reply**: `e = panel_receive(mut panel, reply)`; apply `e.open`, `e.reload`,
  `e.reload_all`, and if `e.marks` is `.Some(set)` apply marks for `set.path` at `set.rev`.
  Replies with an old `gen` are ignored. Failed jobs set `panel.problem` (except marks).
- **Rendering**: read `panel.status`, `panel.branches`, `panel.pick`, `panel.diff`, `panel.confirm`,
  `panel.problem`, `panel.show_branches`, `panel.message`, `panel.new_branch`, `panel.acting`,
  `panel.refreshing`, `panel.waiting`. Use `panel.can_commit()` to enable the commit control.
- **On exit**: close `jobs`, join the worker task, release both channels.

## Wiring the view (app-side, not done here)

The view is a plain `ui.View` function, drawn like the search sidebar:

```blood
// In glyph/theme terms, supply colors from app/theme.blood (git_look() is the same palette):
let look = aorta.git.git_look()
aorta.git.git_panel(mut v, s.git, look, SIDE_W, body_h, |move act| Msg.Git { act: move act })
```

- Put `git: aorta.git.Panel` in the app's `S` (`st.Storable`), plus `git_tool: Option<aorta.git.Git>`,
  `git_jobs: std.sync.Channel<aorta.git.Job>`, `git_replies: std.sync.Channel<aorta.git.Reply>`, and
  the worker `Task`; the channels and task are linear and must live outside `S` in the runner's
  runtime state. Add `aorta.git` to the app package deps with caps `[.Process, .Env, .Fs, .Scheduler]`.
- On opening a folder: `locate()` once at startup, fork `serve(tool, jobs, replies)`, then
  `panel_open(mut s.git, folder, trusted)` and send `e.jobs`.
- Each frame (or after a save/focus gain): `panel_refresh(mut s.git)` and send its jobs; for each open
  buffer send `panel_marks(mut s.git, path, rev, text)`. Poll `replies` only while `s.git.waiting > 0`,
  calling `panel_receive(mut s.git, reply)` and applying `e.open`, `e.reload`, `e.reload_all`, `e.marks`.
- Message handler: `Msg.Git { act }` -> `e = panel_update(mut s.git, act)`, send `e.jobs`.
- On exit: close `git_jobs`, join the worker task, release both channels.
- Add a `Msg` variant and sidebar tab/toggle; the view itself never starts processes or blocks the UI
  thread. `git_panel` sends only data actions; the app owns sending jobs to the worker.
