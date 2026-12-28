# `aorta.git` Worker & Panel Integration Guide

Concise reference for wiring [worker.blood](worker.blood) and [view.blood](view.blood) into `app/main.blood`.
`Panel` and `Effect` are plain owned values (safe inside `App` / `std.Storable`); the `Job`/`Reply`
channels and forked worker `Task` are linear and must live outside `App` (in `run()`'s local scope,
like `aorta.term.Link` and `shells`).

---

## 1. Exact Types

### Worker protocol (`worker.blood`)

```blood
pub enum Ask {
    Open { folder: str, trusted: bool }
    Refresh
    Stage { files: Vec<FileItem> }
    Unstage { files: Vec<FileItem> }
    Discard { file: FileItem, group: Group, confirmed: bool }
    MoveHunk { file: FileItem, group: Group, hunk: Hunk }
    Commit { message: str }
    Switch { name: str }
    Create { name: str }
    Diff { file: FileItem, group: Group }
    Marks { path: str, orig: Option<str>, rev: u64, text: str }
}

pub struct Job { gen: u64, ask: Ask }
pub struct State { status: Status, branches: Vec<Branch> }
pub struct MarkSet { path: str, rev: u64, marks: Vec<LineMark> }

@derive(Copy, Eq, Show)
pub enum Did { Open, Refresh, Index, Discard, Commit, Move, Create, Diff, Marks }

pub struct Reply {
    gen: u64
    did: Did
    problem: Option<Problem> = .None
    repo: Option<Repo> = .None
    state: Option<State> = .None
    diff: Option<FileDiff> = .None
    marks: Option<MarkSet> = .None
}
```

### Panel state, actions, and effects (`worker.blood`)

```blood
pub struct Pick { file: FileItem, group: Group }

pub struct Panel {
    gen: u64 = 0
    repo: Option<Repo> = .None
    status: Option<Status> = .None
    branches: Vec<Branch> = []
    message: str = ""
    new_branch: str = ""
    show_branches: bool = false
    pick: Option<Pick> = .None
    diff: Option<FileDiff> = .None
    confirm: Option<Pick> = .None
    problem: Option<Problem> = .None
    waiting: u64 = 0
    acting: bool = false
    refreshing: bool = false
    sent: str = ""
    discarding: str = ""
    cursor: Option<u64> = .None
    top: f32 = 0.0
}

pub enum Act {
    Refresh
    Pick { file: FileItem, group: Group }
    Open { path: str }
    Stage { files: Vec<FileItem> }
    Unstage { files: Vec<FileItem> }
    MoveHunk { file: FileItem, group: Group, hunk: Hunk }
    AskDiscard { file: FileItem, group: Group }
    KeepFile
    Discard
    Message { text: str }
    Commit
    ToggleBranches
    BranchName { text: str }
    Create
    Switch { name: str }
    Dismiss
    Step { down: bool, view: f32 }
    Scroll { dy: f32 }
}

/// Struct (not an enum): multiple fields may be populated by a single call.
pub struct Effect {
    jobs: Vec<Job> = []
    open: Option<str> = .None
    reload: Vec<str> = []
    reload_all: bool = false
    marks: Option<MarkSet> = .None
}
```

### Supporting types used by the Panel API

- `run.blood`: `Git`, `Problem { Missing, NoRepo, TimedOut, Stale, Failed { message: str } }` with `Problem.text()`.
- `repo.blood`: `Repo { git, root, folder, prefix, .. }` (`Repo.rel(file) -> Option<str>`, `Repo.abs(rel) -> str`), `Head { branch, detached, unborn, upstream, ahead, behind, gone }`, `Group { Conflicted, Staged, Changed, Untracked }`, `FileItem { path, orig, code }`, `Status { head, conflicted, staged, changed, untracked }`, `Branch { name, current, upstream }`.
- `diff.blood`: `LineKind { Same, Added, Removed }`, `DiffLine { kind, text, no_eol }`, `Hunk { old_start, old_count, new_start, new_count, heading, lines }`, `FileDiff { path, orig, group, hunks, binary, whole, exact }`.
- `marks.blood`: `MarkKind { Added, Changed, Removed }`, `LineMark { row: u64, kind: MarkKind, below: bool = false }`.
- `view.blood`: `Look`, `git_look() -> Look`, `git_panel<Msg>(mut v: ui.View<Msg>, p: Panel, look: Look, w: f32, h: f32, send: fn(move Act) -> Msg)`.
- Layout constants (`worker.blood`): `PAD = 12.0`, `GAP = 8.0`, `TEXT_H = 16.0`, `FIELD_H = 28.0`, `BUTTON_H = 24.0`, `ROW_H = 22.0`, `GROUP_H = 22.0`, `HUNK_H = 20.0`, `DIFF_H = 18.0`, `NOTE_H = 18.0`.

---

## 2. Panel API Functions

| Function | Signature | Notes |
| --- | --- | --- |
| `serve` | `pub fn serve(tool: Option<Git>, jobs: std.sync.Channel<Job>, replies: std.sync.Channel<Reply>) needs { std.sys.Process }` | Runs on a forked task. Answers jobs in order until `jobs` closes or `replies.send` fails. Refreshes `r.state` (`status` + `branches`) for every `Did` except `.Diff` and `.Marks`, including partial failures. |
| `panel_open` | `pub fn panel_open(mut p: Panel, folder: str, trusted: bool) -> Effect` | Resets `Panel` with `gen + 1`, preserves `message`, sets `refreshing = true`, queues `.Open` (`waiting = 1`). Old-generation replies are dropped without decrementing `waiting`. |
| `panel_refresh` | `pub fn panel_refresh(mut p: Panel) -> Effect` | No-op unless `repo is .Some(_) && !refreshing && !acting`. Sets `refreshing = true`, queues `.Refresh`. |
| `panel_marks` | `pub fn panel_marks(mut p: Panel, file: str, rev: u64, text: str) -> Effect` | Converts full OS path `file` via `r.rel(file)`; no-op if no repo or outside repo. Passes `orig` from `status.old_name(path)` for renames. Queues `.Marks`. |
| `panel_update` | `pub fn panel_update(mut p: Panel, move act: Act) -> Effect` | Handles UI/keyboard actions. Ignores mutating actions while `acting` or `repo is .None`. `.Discard` snapshots `r.abs(file.path)` into `discarding` and requires prior `.AskDiscard`. `.Commit` checks `can_commit()` and snapshots `message` into `sent`. |
| `panel_receive` | `pub fn panel_receive(mut p: Panel, move r: Reply) -> Effect` | Drops reply immediately if `r.gen != p.gen`. Decrements `waiting`. Updates flags, `problem` (suppressed for `.Marks`), `repo`, `diff` (only if matching current `pick`), `status`, `branches`, and clamps `cursor`. **May enqueue a follow-up `.Diff` job** if a picked file is still listed in the new `state`. |
| `Panel.entries` | `pub fn Panel.entries(p: Panel) -> Vec<(Group, FileItem)>` | Flattened display order: `.Conflicted`, `.Staged`, `.Changed`, `.Untracked`. |
| `Panel.selected` | `pub fn Panel.selected(p: Panel) -> Option<Pick>` | File under `cursor`, if in bounds. |
| `Panel.can_commit` | `pub fn Panel.can_commit(p: Panel) -> bool` | `!acting && !message.trim().is_empty() && !staged.is_empty() && conflicted.is_empty()`. |

---

## 3. Handling Every `Effect` Field

`Effect` is a struct, so process **all** fields for every call (`panel_open`, `panel_refresh`, `panel_marks`, `panel_update`, **and** `panel_receive`):

| Field | Type | What the app should do |
| --- | --- | --- |
| `jobs` | `Vec<Job>` | Send every `Job` to `git_jobs` in order (`jobs.send(move j)`). **Do not skip `panel_receive`'s `e.jobs`**: refreshing a still-picked file emits a follow-up `.Diff` job, and dropping it leaves `panel.waiting > 0`. |
| `open` | `Option<str>` | If `.Some(full_path)`, open that file in the editor (e.g. `s.open_path(full_path)`) and focus the code view. Already converted to a full OS path by `Repo.abs`. |
| `reload` | `Vec<str>` | For each full OS path (emitted after a successful `.Discard`), reload the matching open buffer from disk and re-request marks if open. |
| `reload_all` | `bool` | If `true` (emitted after a successful `.Commit`, `.Switch`, or `.Create`), check every open buffer against disk (reload clean ones that changed) and call `panel_marks` for every open buffer because `HEAD` moved. |
| `marks` | `Option<MarkSet>` | If `.Some(set)`, store `set.marks` on the open buffer matching `set.path` **only if** that buffer's current edit revision still equals `set.rev`. **Path note**: `set.path` is repo-relative with `/` separators (from `Repo.rel`), unlike `open`/`reload` which are full OS paths. Match via `r.rel(buf_path)` or convert via `r.abs(set.path)` when `s.git.repo` is `.Some(r)`. |

---

## 4. Polling Replies (Channel & Thread Model)

- Create two unbounded channels with capacity `0`:
  ```blood
  let git_jobs = std.sync.Channel.new<aorta.git.Job>(0)
  let git_replies = std.sync.Channel.new<aorta.git.Reply>(0)
  ```
  Capacity `0` ensures UI-thread `send` never blocks waiting for buffer space while the worker runs Git.
- Fork the worker inside `scope { ... }` (alongside `shells = fork { link.serve() }`):
  ```blood
  let git_task = fork { aorta.git.serve(git_tool, git_jobs, git_replies) }
  ```
- Each iteration of the `while r.next(...)` loop, poll **without blocking** only while `s.git.waiting > 0`:
  - Option A (single loop): call `git_replies.try_recv()` in a loop until `.Err(.Empty)` or `.Err(.Closed)` (`std.sync.TryRecvError`), feeding each `.Ok(reply)` to `panel_receive(mut s.git, move reply)` and applying the returned `Effect`.
  - Option B (batch): call `git_replies.drain(mut batch)` and process oldest-first.
- Never call `recv()` or `recv_timeout()` on the UI thread.
- While `s.git.waiting > 0`, cap `r.set_idle_wait_ms(...)` to a short wait (e.g. `<= 8` ms, matching `s.file_index.is_scanning()` in `app/main.blood`) so the loop wakes to drain replies without user input.
- Call `r.invalidate(ui.app.MAIN)` whenever at least one reply was processed.
- If `panel_open` is called for a new folder while old jobs are still in flight, old replies are discarded cleanly by `if r.gen != p.gen { return e }` in `panel_receive`.

---

## 5. Minimal Wiring Sequence for `app/main.blood`

### Package & effect prerequisites

- `app/package.blood`: add `Dep { name: "aorta.git", caps: [.Process, .Env, .Fs, .Scheduler], allow_ffi: true }` (`aorta.app` already lists `.Process`, `.Env`, `.Fs`, `.Scheduler` in its own `caps`).
- `app/main.blood`: `main()` currently declares `needs { std.sys.Fs, std.sys.Env }`; `aorta.git.serve` requires `needs { std.sys.Process }`, so ensure `std.sys.Process` is provided/declared in `main()` and `run()`.
- `app/state.blood`:
  - Add `git: aorta.git.Panel = aorta.git.Panel {}` to `App` (plain owned data, `Storable`).
  - Add `git_outbox: Vec<aorta.git.Job> = []` to `App` (mirrors `chores: Vec<Chore>` so `App.update` stays free of linear channel handles).
  - Add `Git { act: aorta.git.Act }` to `Msg`.
  - In `App.update`, handle `.Git { act }` via `let e = aorta.git.panel_update(mut s.git, move act)` and apply `e` (append `e.jobs` to `s.git_outbox`, handle `open`/`reload`/`reload_all`/`marks`).
  - In `draw(...)`, when the git sidebar is active, call:
    ```blood
    aorta.git.git_panel(mut v, s.git, aorta.git.git_look(), SIDE_W, body_h, |move act| Msg.Git { act: move act })
    ```

### Startup / pump / exit in `run()`

```blood
// 1. Startup (before scope)
let git_tool = aorta.git.locate()
let git_jobs = std.sync.Channel.new<aorta.git.Job>(0)
let git_replies = std.sync.Channel.new<aorta.git.Reply>(0)

scope {
    let git_task = fork { aorta.git.serve(git_tool, git_jobs, git_replies) }
    // If a folder was passed on argv (or later on OpenFolder):
    // apply_git_effect(mut s, aorta.git.panel_open(mut s.git, folder, trusted))

    // 2. Pump (each iteration of `while r.next(...)`)
    while r.next(mut s, shell, draw_fn, update_fn) {
        // Drain any jobs produced by update() / open_folder / save / buffer edits
        let outbox = std.mem.replace(mut s.git_outbox, [])
        for j in move outbox { let _ = git_jobs.send(move j) }

        // Poll replies without blocking only while waiting > 0
        let got_git = false
        if s.git.waiting > 0 {
            let batch: Vec<aorta.git.Reply> = []
            if git_replies.drain(mut batch) > 0 {
                got_git = true
                for reply in move batch {
                    let e = aorta.git.panel_receive(mut s.git, move reply)
                    // Apply e immediately (push follow-up e.jobs to git_jobs, handle open/reload/reload_all/marks)
                    let aorta.git.Effect { jobs, open, reload, reload_all, marks } = move e
                    for j in move jobs { let _ = git_jobs.send(move j) }
                    if open is .Some(path) { s.open_path(path) }
                    for path in reload { /* reload buffer at full path + re-request marks */ }
                    if reload_all { /* check open buffers vs disk + panel_marks for each */ }
                    if marks is .Some(set) { /* apply if buf matches repo-rel set.path and rev == set.rev */ }
                }
            }
        }
        if got_git { r.invalidate(ui.app.MAIN) }
        // Keep idle wait <= 8 ms while s.git.waiting > 0 (combine with file_index / term turn.wait_ms).
    }

    // 3. Exit (inside scope, after r.close())
    r.close()
    std.sync.Channel.close(git_jobs)
    std.tasks.Task.join_ok(move git_task)
}
std.sync.Channel.release(move git_jobs)
std.sync.Channel.release(move git_replies)
```

### Trigger points

- **Open folder**: `panel_open(mut s.git, folder, trusted)` (only set `trusted: true` after explicit user trust; when `false`, reads pass `-c` guards disabling repo-local filters and `core.fsmonitor`).
- **Save / window focus gain**: `panel_refresh(mut s.git)`.
- **Open buffer loaded or edited**: `panel_marks(mut s.git, full_path, rev, doc_text)` where `rev` changes on every edit.

---

## 6. Audit Notes

- `panel_receive` clears `p.message` only when `p.message == p.sent`, so text typed while a commit is running is kept.
- `p.discarding` is not cleared after `.Discard` finishes (only overwritten on the next `.Discard`), which is safe because only `.Discard` success reads it.
- `panel_update(.Scroll { dy })` only clamps `p.top >= 0.0`; upper clamping happens during rendering in `view.blood`.
- `panel_receive` silently drops `.Marks` errors (`p.problem` stays untouched); all other failures populate `p.problem`.
- After `panel_open`, `p.repo` stays `.None` until the `.Open` reply arrives, so `panel_refresh` / `panel_marks` / mutating actions are safe no-ops in the meantime.
