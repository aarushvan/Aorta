# aorta.jobs

Trusted workspace tasks for Aorta: task definitions, an explicit workspace trust book, a
non-blocking process launcher with argument arrays and an explicit working folder, bounded
stdout/stderr capture, cancellation, and results stamped with workspace/document/revision/request
identity.

Nothing project-controlled runs until the workspace key is added to the `TrustBook` by a direct
user action (the "Trust this workspace" command). Every command is built as program + argument
array and launched with `std.sys.spawn_io`; no shell is ever involved. The child's working folder
must be a relative existing folder inside the workspace (`..`, absolute paths and non-folders are
refused). Output is capped per stream while still draining the pipes, so a noisy task never blocks
on a full pipe and never grows memory past the cap.

## State and `ui.app.Runner.next`

- **Inside `S` (`std.Storable`)**: plain owned values only. `TaskDef`, `Catalog`, `TrustBook`,
  `Limits`, `Identity`, `Refusal`, `State`, `Record`, `Update`, `Running` all type-check as
  `std.Storable` (asserted in the tests). The app may keep the trust book, the catalog, the active
  `Identity`, and the latest `Record`/`Running` snapshot in `S`.
- **Outside `S`**: `Jobs` owns linear `std.sys.IoChild` process handles (and its live-job vector),
  so it is linear and must live in the app runtime state beside the window. It is consumed by
  `Jobs.close` on exit.

## Exact calls

### Startup / trust (user actions only)

- `let trust = TrustBook.new()`
- `let key = trust.trust(folder)` — call only from an explicit "Trust workspace" user action;
  returns the normalized workspace key (empty for an empty path).
- `trust.revoke(folder) -> bool`, `trust.is_trusted(folder) -> bool`, `trust.roots() -> Vec<str>`
- `workspace_key(folder) -> str` — normalized key (`/` separators, no trailing slash, ASCII
  case-folded on Windows).
- `let catalog = Catalog.new()`; `catalog.add(def: TaskDef) -> bool`;
  `catalog.find(name) -> Option<TaskDef>`; `catalog.remove(name) -> bool`;
  `catalog.names() -> Vec<str>`; `catalog.len() -> u64`
- `let jobs = Jobs.new()`; `let limits = Limits.standard()` (64 KiB per stream, 5 min timeout) or
  construct `Limits { max_stdout: .., max_stderr: .., timeout_ns: .. }` (`timeout_ns = 0` means no
  deadline).

`TaskDef` fields: `name`, `program`, `args: Vec<str>`, `cwd` (relative to workspace, `""` = root),
`env: Vec<str>` (`KEY=VALUE` overrides merged over the inherited environment), `timeout_ns`
(`0` = use `Limits.timeout_ns`).

### On input (start / cancel)

- `jobs.start(trust, def, workspace, document, revision, request, limits)` ->
  `Result<u64, Refusal> needs { std.sys.Process, std.sys.Fs, std.sys.Env }`.
  Checks trust, working folder and environment before spawning; returns the new job id. Refusals:
  `Untrusted { workspace }`, `EmptyWorkspace`, `EmptyProgram`, `BadCwd { cwd, reason }`,
  `MissingCwd { path }`, `NotDir { path }`, `BadEnv { entry }`, `SpawnFailed { program, message }`.
  `Refusal.text(r)` gives a ready-to-show sentence.
- `jobs.cancel(job) -> Option<Record> needs { std.sys.Process }` — kills the process group, reaps it,
  records `State.Cancelled`, queues a `Finished` update for the next poll, and returns that record
  (`.None` if the job is not running).
- Keep the current `Identity { workspace, document, revision, request }` in `S`. Bump `request` on
  every new run request and `revision` whenever the document changes.

### Each frame (poll, never blocks)

- `let updates = jobs.poll() needs { std.sys.Process }` — call once per UI frame.
- For each `Update`:
  - `.Started { job, identity, pid }` — the run is live.
  - `.Output { job, identity, stdout, stderr, stdout_truncated, stderr_truncated }` — append
    `stdout`/`stderr` to the job's visible output in arrival order. Deltas only contain retained
    bytes (up to the cap) and never split a UTF-8 character; once truncated, no more text arrives
    for that stream.
  - `.Finished { job, record }` — the authoritative result (replaces the accumulated deltas).
    Apply it only if `record.is_current(current_identity)`; `record.is_for(workspace, document,
    revision)` ignores the request id. Discard stale records.
- Read-only queries: `jobs.running() -> Vec<Running> { job, identity, task, pid, stdout_total,
  stderr_total }`, `jobs.is_running(job) -> bool`, `jobs.active_count() -> u64`,
  `jobs.record(job) -> Option<Record>`, `jobs.records() -> Vec<Record>`, `jobs.last() ->
  Option<Record>`.
- `Record` fields: `job`, `identity`, `task`, `state` (`Running` / `Exited` / `Cancelled` /
  `TimedOut` / `Failed`), `exit_code: Option<u8>`, `exit_signal: Option<u8>`, `stdout`, `stderr`,
  `stdout_total`, `stderr_total` (bytes produced before the cap), `stdout_truncated`,
  `stderr_truncated`, `elapsed_ns`, `message`.
- `jobs.poll_at(now_ns)` is the same poll with an explicit clock reading on the
  `std.perf.now_ns()` scale, for deterministic tests.

### On exit

- `jobs.close() needs { std.sys.Process }` — consumes `Jobs`, aborts and reaps every still-running
  job (and its process group), clears live, queued and finished state. Call once when the window
  closes.

## Test command and output

```
Aorta\tools\hb.ps1 -Lane jobs check mods/jobs
ok: check

Aorta\tools\hb.ps1 -Lane jobs test mods/jobs --engine native
ok listed=0 picked=12 executed=12 passed=12 failed=0 skipped=0 refused=0
```

The tests use real short-lived processes in throwaway temp directories (`echo`, `cd`, nonzero exit,
noisy output, PowerShell argument echo, environment override, a cancelled sleeper whose later
marker file must never appear, and a timed-out sleeper) and clean up their temp directories.

## Known gaps

- No UI panel of its own; the app renders the records/updates. No `tasks.json` parser here; the
  app builds `TaskDef`s and a `Catalog`.
- Trust is per exact workspace key only (no inherited trust for subfolders) and is not persisted to
  disk by this module; the app must save/restore its own trust list and call `trust` only from a
  user action.
- Process-group termination on Windows kills the direct child; grandchildren started by `cmd` may
  outlive a cancel unless they inherit the job object (same platform caveat as `std.sys.IoChild`).
- Output beyond the cap is drained and counted in `*_total`, not retained or replayed.
- `poll` expects the caller to keep calling it; there is no background thread inside the module
  (the package claims `.Scheduler` for compatibility, but the API is polled).
