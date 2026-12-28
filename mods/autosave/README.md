# aorta.autosave

Pure autosave scheduling for Aorta buffers: after a typing delay, on focus loss and on a window
change, with guards against stale writes, untitled buffers, read-only buffers and retry storms.
The package only decides *which snapshot to write and when*; the app performs the actual save and
reports the result. No files, timers, tasks or handles are held.

## Files

- `package.blood` — package `aorta.autosave`, no capabilities (`caps: []`).
- `autosave.blood` — the whole public API and its native tests, namespace `aorta.autosave`.
- `autosave_focus_loss_tests.blood`, `autosave_rapid_edits_tests.blood`,
  `autosave_stale_revisions_tests.blood` — focused regression suites.
- `autosave_perf_tests.blood` — idle-frame and deadline-tracking native perf/regression tests.

## Modes

`Mode { Off, AfterDelay, OnFocusLoss }` matches the three words of the app's `"autosave"` setting:

- `.Off` — never writes. Clears pending schedules; an in-flight write may still finish.
- `.AfterDelay` — an edit at `now_ms` schedules that buffer for `now_ms + delay_ms`; each newer edit
  restarts its timer. Focus loss and window changes make dirty buffers due immediately.
- `.OnFocusLoss` — edits wait. Dirty buffers become due when focus is lost or the window changes.

Only the focused-to-blurred transition triggers on `focus_lost`, so repeated blur events do not
keep pulling edits forward. `focus_gained` keeps any already-requested due time. `window_changed`
only triggers when the window id actually differs from the previous one (initial id is `0`).

## What works

- **Delay, focus loss, window change** — all three trigger paths are implemented. Writes carry the
  trigger: `.Delay`, `.FocusLost`, `.WindowChanged` or `.Retry`.
- **No untitled writes** — a buffer opened with `path: .None`, a blank path, or a path cleared with
  `set_path(..., .None, ...)` is never scheduled. Giving a dirty untitled buffer a path schedules
  it for the current mode.
- **No read-only writes** — `read_only: true` at `open`, a later `set_read_only(..., true, ...)`,
  or a `.ReadOnly` failure keeps a buffer out of `ready`. Clearing read-only resets failure state
  and reschedules a still-dirty buffer.
- **No duplicate or stale writes** — issuing a write marks that buffer in flight, so further frames
  produce nothing for it until the app calls `complete` or `write_failed`. Revisions are
  monotonic: `edit` ignores revisions at or below the current one; completions and failures are
  accepted only for the exact in-flight revision. A completion for an older revision while a newer
  edit exists advances only the saved revision, leaving the newer revision dirty for a follow-up.
  `still_current` lets the app check a `Write` immediately before touching the file.
- **No retry storms** — a non-read-only failure retries after `1, 2, 4, 8, 16, 30, 30, ...`
  seconds (`RETRY_BASE_MS`, `RETRY_MAX_MS`). New edits, focus loss and window changes cannot bypass
  the backoff because `ready` checks both the due time and `retry_at`. A `.ReadOnly` failure stops
  retries indefinitely rather than backing off. Success clears the failure and resets the count.
- **Manual saves** — `mark_saved` advances the saved revision, clears failure/backoff, cancels a
  pending or in-flight autosave that is no longer newer, and reschedules newer edits. A report at
  or below the already-saved revision is stale and leaves failure/backoff state untouched.
- **Deterministic time** — every time-dependent call takes `now_ms: u64`; there is no clock read
  inside the package, so tests use a fake clock simply by passing chosen integers. Due and retry
  additions saturate at `u64` max instead of wrapping.
- **No overflow or unbounded memory** — one small record per open buffer, removed by `close`.
  Issuing writes is in buffer registration order, so the output is deterministic.

## State and `std.Storable`

`Autosave`, `Write`, `Stats`, `Mode`, `Trigger` and `Failure` are plain owned data (numbers, enums,
`Option`, `str`, `Vec` of plain records). `Autosave` fits inside the `S` type of
`ui.app.Runner.next` (`std.Storable`); the test `new state is off, empty and satisfies std.Storable`
checks the bound at compile time. Nothing needs to live outside `S`: there are no linear handles,
views, closures, files, processes or timers.

## API (`namespace aorta.autosave`)

Constants: `DEFAULT_DELAY_MS = 1_000`, `RETRY_BASE_MS = 1_000`, `RETRY_MAX_MS = 30_000`.

Types:

- `@derive(Copy, Eq) pub enum Mode { Off, AfterDelay, OnFocusLoss }`
- `@derive(Copy, Eq) pub enum Trigger { Delay, FocusLost, WindowChanged, Retry }`
- `@derive(Copy, Eq) pub enum Failure { Io, Permission, ReadOnly, Conflict, Other }`
- `@derive(Eq) pub struct Write { pub buffer: u64, pub path: str, pub revision: u64, pub trigger: Trigger }`
- `@derive(Copy, Eq) pub struct Stats { pub issued: u64, pub completed: u64, pub failed: u64, pub stale: u64 }`
- `pub struct Autosave` — private fields; create with `Autosave.new()`.

| Call | Returns | Meaning |
|---|---|---|
| `Autosave.new()` | `Autosave` | Empty state, mode `.Off`, delay 1000 ms, focused, window 0. |
| `open(mut s, id, path, revision, read_only, now_ms)` | `bool` | Register/replace a clean buffer. `path: Option<str>`; `.None` or blank means untitled. |
| `edit(mut s, id, revision, now_ms)` | `bool` | Report an edit. Returns false for unknown buffer or stale revision. Schedules delay when `.AfterDelay`. |
| `configure(mut s, mode, delay_ms, now_ms)` | `()` | Set mode/delay; no-op if unchanged. Reschedules dirty buffers for the new mode. |
| `focus_lost(mut s, now_ms)` | `()` | Blur transition; makes eligible dirty buffers due now in both active modes. |
| `focus_gained(mut s, now_ms)` | `()` | Mark focused; keeps pending due times. |
| `window_changed(mut s, window, now_ms)` | `bool` | Change active window id; makes eligible dirty buffers due now in both active modes. |
| `set_read_only(mut s, id, read_only, now_ms)` | `bool` | Update the flag; clearing it resets backoff and reschedules. |
| `set_path(mut s, id, path, now_ms)` | `bool` | Set/clear path (Save As). Newly titled dirty buffer is rescheduled. |
| `ready(mut s, now_ms)` | `Vec<Write>` | Per frame: writes due now, in buffer registration order. Marks each in flight. |
| `ready_excluding(mut s, now_ms, excluded)` | `Vec<Write>` | Same as `ready`, but skips `excluded: Vec<u64>` buffer ids before issuing; their due, retry and failure state is untouched. |
| `still_current(s, id, revision)` | `bool` | Whether `revision` is still the latest revision for `id`. |
| `complete(mut s, id, revision, now_ms)` | `bool` | Report a successful autosave of the in-flight revision. |
| `write_failed(mut s, id, revision, kind, now_ms)` | `bool` | Report a failed autosave. `.ReadOnly` stops retries; others back off. |
| `mark_saved(mut s, id, revision, now_ms)` | `bool` | Report a manual save; see above. |
| `close(mut s, id)` | `bool` | Remove a closed buffer. Late reports become stale. |
| `retry_delay(failures)` | `u64` | Backoff in ms for a failure count (`0` for zero). |
| `Autosave.mode()`, `.delay_ms()`, `.focused()`, `.window()`, `.len()`, `.stats()` | values | Read state and counters. |
| `Autosave.is_read_only(id)`, `.revision(id)`, `.saved_revision(id)`, `.is_dirty(id)`, `.is_in_flight(id)`, `.due_at(id)`, `.retry_at(id)`, `.failures(id)`, `.last_failure(id)` | values | Per-buffer queries. |

`Stats`: `issued` = writes returned by `ready`; `completed`/`failed` = accepted reports; `stale` =
ignored completions or failures for a missing buffer, with no in-flight write, or with a revision
that does not match the in-flight write. A stale `edit` returns `false` without changing counters.

## App integration calls

Add to `app/package.blood` dependencies:

```blood
Dep { name: "aorta.autosave" }
```

Add the state field to the runner's `S` (`std.Storable`):

```blood
autosave: aorta.autosave.Autosave = aorta.autosave.Autosave.new()
```

The app supplies its own monotonic `now_ms` (for example from its clock) on every call below.

**On settings change / startup:**

```blood
aorta.autosave.configure(mut s.autosave, mode_from_setting, delay_ms, now)
```

**On buffer open / close:**

```blood
aorta.autosave.open(mut s.autosave, buffer.id, buffer.path, buffer_revision, is_read_only, now)
aorta.autosave.close(mut s.autosave, buffer.id)      // when the buffer closes
```

**On every text edit** (after the buffer's revision advances):

```blood
let accepted = aorta.autosave.edit(mut s.autosave, buffer.id, buffer_revision, now)
```

**On input / window events:**

```blood
aorta.autosave.focus_lost(mut s.autosave, now)         // window deactivated
aorta.autosave.focus_gained(mut s.autosave, now)       // window activated
aorta.autosave.window_changed(mut s.autosave, active_window_id, now)
aorta.autosave.set_read_only(mut s.autosave, buffer.id, is_read_only, now)
aorta.autosave.set_path(mut s.autosave, buffer.id, new_path, now)
```

**Each frame** — collect due writes, save them (inside the action or a worker), and report each
result once:

```blood
let writes = aorta.autosave.ready(mut s.autosave, now)
for w in writes {
    if !aorta.autosave.still_current(s.autosave, w.buffer, w.revision) {
        // An edit arrived after ready; do not write stale text. Report the old in-flight
        // snapshot as completed or failed so the newer revision can become ready.
        continue
    }
    // Save the snapshot `w.revision` of buffer `w.buffer` to `w.path` here.
    // On success:
    let _ = aorta.autosave.complete(mut s.autosave, w.buffer, w.revision, now_after_save)
    // On failure (map the I/O error; a read-only file reports .ReadOnly):
    // let _ = aorta.autosave.write_failed(mut s.autosave, w.buffer, w.revision, .Io, now_after_save)
}
```

A manual Ctrl+S save outside this scheduler should call
`aorta.autosave.mark_saved(mut s.autosave, buffer.id, saved_revision, now)` when it succeeds.
For a skipped stale write, report `complete` with the old revision: it advances only the old
revision and schedules the newer dirty revision according to the mode.

**On exit:** optionally `close` each buffer; nothing needs releasing because the state owns no OS
resources and no work is pending outside `Write` values already handed to the app. A late
completion after exit is simply not reported.

## Known gaps

- The package does not touch the filesystem: the app owns the write, atomic replace, conflict
  detection with external edits, and mapping errors to `Failure`. `.Conflict` is only a label; it
  backs off like `.Io`.
- No on-disk persistence across restarts; dirty state and backoff counters are in-memory only.
- One delay for all buffers; no per-language/per-buffer delay override and no maximum retry count
  (non-read-only failures retry forever at the 30 s cap until the app closes the buffer or reports
  success).
- `complete`, `write_failed` and `still_current` match by `(id, revision)` without a per-open
  generation token. Reopening a closed buffer clears `in_flight` and resets its revision, but if a
  post-reopen buffer later reaches the same revision as an unreported pre-close write, the scheduler
  cannot distinguish the two without a public API change.
- A write already handed to the app is not cancelled by `close`, `configure(.Off)`, or
  `mark_saved`; those only affect what happens when the result is reported.
- Focus loss and window change save in both `.OnFocusLoss` and `.AfterDelay`; there is no separate
  "save on window change only" mode.
- The state uses linear lookup over open buffers; fine for editor tab counts.

## Tests

Exact command, run from `Aorta`:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\hb.ps1 -Lane autosave test mods/autosave --engine native
```

Real output (63 native tests, including 4 perf/regression tests in
`autosave_perf_tests.blood`):

```text
ok listed=0 picked=63 executed=63 passed=63 failed=0 skipped=0 refused=0
```

`powershell -NoProfile -ExecutionPolicy Bypass -File tools\hb.ps1 -Lane autosave check mods/autosave`
prints `ok: check`.

Tests cover: the `std.Storable` bound and defaults; `.Off` ignoring all triggers; delay timing and
restart on every edit; zero delay; focus loss in both active modes and blur transition behaviour;
window change including same-window ignore; untitled and blank paths plus `set_path`; read-only
buffers, `.ReadOnly` failure and re-enabling; stale completions, stale edits and stale failures;
edits during an in-flight save; multiple buffers; exponential backoff, cap and overflow; edits,
focus and window events not bypassing backoff; configuring while in flight; mode/delay changes;
manual saves; close; `still_current`; saturating time arithmetic.
