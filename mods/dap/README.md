# aorta.dap

Debug Adapter Protocol (DAP) session client for Aorta: a background task owns the debug adapter
process over stdin/stdout, and a plain-data `Client` that the app keeps in its state and polls
each frame drives the handshake, commands and snapshot. Framing, request sequence tracking and
response/event dispatch come from `aorta.debugwire`; this module does not re-implement them.
No UI is drawn here, and nothing is started until the app calls `Client.start` from an explicit
user action.

## Files

- `client.blood` - `Client` (the plain-data state and snapshot) and the DAP session logic.
- `link.blood` - `Adapter`, `Link`, `Cmd`, `Note`, the `serve` task and the code that spawns,
  talks to and kills the adapter process.
- `lldb_demo.blood`, `lldb_hello.c` - the real lldb-dap demo program (not a unit test).
- `dap_tests.blood` - native tests against a scripted Node fake adapter.

## State placement

- **Inside the app's `S` type (`std.Storable`)**: `Client`, created with `Client.new()`. It holds
  only owned data: the `debugwire.Wire`, session `State`, capabilities, threads, frames, scopes,
  variables, breakpoint verification, wanted breakpoints and exception filters, output lines,
  evaluations, pending request metadata and queued commands. `Snapshot` (returned by
  `Client.snapshot`) is also plain owned data. Both are checked against `std.Storable` in the
  tests. `S { dap: aorta.dap.Client, .. }` passes `ui.app.Runner.next` unchanged.
- **Outside `S`**: `Link` (linear channels, atomics and wait flag). Keep it beside the runner
  state in the window/application object, not inside `S`. The `serve` task borrows `Link` while
  it runs; `Link.release` is called only after that task has ended.

## Line numbers: 0-based vs 1-based

- **Breakpoints are 0-based at the API**: `SourceBreakpoint.line`,
  `BreakpointInfo.requested_line` and `BreakpointInfo.actual_line` are 0-based, matching
  `aorta.breakpoints` and buffer rows. The client sends `line + 1` in `setBreakpoints` and
  converts an adapter's `line` back with `max(line, 1) - 1`.
- **Frames are 1-based**: `Frame.line` and `Frame.column` are the DAP values passed through.
- **DAP is 1-based**: `initialize` announces `linesStartAt1: true`, `columnsStartAt1: true` and
  `pathFormat: "path"`.

## What works

- **Adapter process**: started only by `Client.start`, from an explicit program + argv array +
  cwd + env overrides, never through a shell. `env` entries (`KEY=VALUE`) are layered over the
  inherited host environment on the UI thread; an invalid entry is refused before spawn. A
  missing executable fails readably as `.Failed { message }`, never a trap.
- **Handshake**: `initialize` (capabilities parsed) -> `launch` or `attach` with the caller's raw
  JSON object as `arguments` -> `initialized` event -> `setBreakpoints` for every file with wanted
  breakpoints -> `setExceptionBreakpoints` when the adapter advertised `exceptionBreakpointFilters`
  -> `configurationDone` when `supportsConfigurationDoneRequest`. The launch/attach answer is not
  awaited before configuring and may arrive after `configurationDone`.
- **States**: `.Idle`, `.Starting`, `.Configuring`, `.Running`, `.Stopped { thread, reason }`,
  `.Ended { exit_code }`, `.Failed { message }`. `start` -> Starting; `initialized` -> Configuring
  (or Running immediately when `configurationDone` is unsupported); configurationDone response ->
  Running; `stopped` event -> Stopped; `continued` event or a resume command -> Running;
  `exited`/`terminated` or `stop`/`terminate` -> Ended; handshake timeout, refused launch,
  crash, broken output or malformed message -> Failed.
- **Automatic stop load**: on a `stopped` event the client requests `threads`, then `stackTrace`
  of the stopped thread (or the first thread when the event had no `threadId`), then `scopes` of
  the top frame. `resume`/`next`/`stepIn`/`stepOut` bump a stop epoch and clear frames, scopes and
  variables, so late answers for the previous stop are dropped. A `continued` event does the same.
- **Commands**: `resume` (DAP `continue`; `continue` is a Blood keyword), `pause`, `next`,
  `step_in`, `step_out`, `restart` (only when `supportsRestartRequest`; otherwise returns false
  and records "does not support restart"), `terminate` (DAP `terminate` when
  `supportsTerminateRequest`, else `disconnect`), `stop`/`disconnect`, `threads`, `stack_trace`,
  `request_scopes`, `request_variables` (lazy, keyed by `variablesReference`),
  `evaluate(expression, frame, context)` for hover/watch/repl, and `set_breakpoints` (also while
  running/stopped; stale `setBreakpoints` answers from an older request for the same file are
  ignored by a per-file version).
- **Reverse requests**: every adapter request (`runInTerminal`, `startDebugging`, anything else)
  is answered with `success: false` and a clear message. No command an adapter asks for is ever
  run. Replies use sequence numbers from the same counter as outgoing requests.
- **Output**: `output` events are split into `OutputLine { category, text }`; only the last
  `MAX_OUTPUT_LINES` (5000) lines are kept and `output_dropped` counts the rest.
- **Evaluate**: each call returns a ticket; the matching `Evaluation` starts `pending: true` and
  is filled in place on the response (`result`, `type_name`, `reference`, `ok`, `message`). The
  list is bounded to `MAX_EVALUATIONS` (32).
- **Shutdown**: `stop`/`disconnect` sends `disconnect { restart: false, terminateDebuggee }`
  (`terminateDebuggee` defaults to true for launch, false for attach), gives the adapter
  `grace_ns` (default `LEAVE_GRACE_NS` = 1.5 s), then the task kills its process group / job
  object (adapter and anything it started). `terminate` sends `terminate` and uses the same
  bounded kill. On handshake failure the adapter gets `FAIL_GRACE_NS` (250 ms) and is killed.
  `Link.stop` without `Client.stop` kills a running adapter immediately. Adapter EOF/crash/garbage
  is reaped before `.Failed` is reported.
- **Timeouts and bad input**: the handshake deadline (`handshake_timeout_ns`, default 30 s) is
  checked in `poll` with the injected `now`. A framing error from `debugwire.Framer`, a malformed
  DAP payload, a failed `initialize`/`launch`/`configurationDone`, or the process stopping
  unexpectedly all become `.Failed { message }` with a readable `last_error`; stderr's last
  non-empty line and exit status are included when the process died.

## App integration calls

Times (`now`) are nanoseconds from one steady clock (for example `std.perf.now_ns()`); use the
same clock for `start` and every `poll`.

### Once, when the user starts a debug configuration

Requires `std.sys.Env` for `Client.start` (the app's normal `provide { std.sys.Host }` covers it):

```blood
// Beside the runner state (outside S):
let link = aorta.dap.Link.new()
fork { aorta.dap.serve(link) }

// In S: dap: aorta.dap.Client, created once with Client.new().
// Build an Adapter from the launch config / adapter registry: explicit argv, cwd, env overrides.
let adapter = aorta.dap.Adapter {
    program: "C:\\path\\to\\lldb-dap.exe"
    args: []
    cwd: workspace_root
    env: []                      // optional "KEY=VALUE" entries added to the inherited environment
}
// Breakpoints are 0-based; they can be set before or after start and are remembered across starts.
let _ = s.dap.set_breakpoints("C:\\proj\\src\\main.c", [
    aorta.dap.SourceBreakpoint { line: 4 },
    aorta.dap.SourceBreakpoint { line: 9, condition: .Some("x > 2") },
])
let _ = s.dap.set_exception_filters(["all"])        // ids from client.capabilities().exception_filters
// Raw JSON object text, passed verbatim as launch/attach arguments:
let cfg = aorta.dap.SessionConfig.for_launch(adapter, "{\"program\":\"C:\\\\proj\\\\a.exe\",\"args\":[],\"cwd\":\"C:\\\\proj\"}")
// or SessionConfig.for_attach(adapter, "{...}").
let ok = s.dap.start(cfg, std.perf.now_ns())        // false if a session is active or cfg is invalid
```

### Every frame

```blood
let events = s.dap.poll(link, std.perf.now_ns())    // Vec<Event>; never blocks
for event in events {
    match event {
        .State => { /* state changed; read snapshot.state */ }
        .Stopped { thread, reason } => { /* stopped on thread/reason */ }
        .Output { category, text } => { /* one new output line, already in snapshot.output */ }
        .Breakpoints => { /* verification changed; read snapshot.breakpoints */ }
        .Evaluation { ticket } => { /* find ticket in snapshot.evaluations */ }
        .Variables { reference } => { /* variables_for(reference) is now available */ }
        .Notice { text } => { /* command/adapter error text; also in snapshot.last_error */ }
    }
}
let snap = s.dap.snapshot()          // plain copy: state, threads, frames, scopes, variables,
                                     // breakpoints, output, output_dropped, last_error,
                                     // evaluations, capabilities, scopes_frame
let sleep_ms = s.dap.wait_ms()       // pass to the runner's idle wait
```

`poll` drains up to 64 adapter notes, runs the handshake timer, and hands queued requests to the
`serve` task. `State` is pushed for every state transition. `snapshot.variables_for(reference)`
(or `s.dap.variables_for(reference)`) looks up a `VariableSet`; `Snapshot.variables_for` does the
same on a copy.

### On input

```blood
let _ = s.dap.resume()                       // DAP continue (only while Stopped)
let _ = s.dap.pause()                        // only while Running; asks threads first if unknown
let _ = s.dap.next()                         // DAP next (step over)
let _ = s.dap.step_in()
let _ = s.dap.step_out()
let _ = s.dap.restart()                      // false + last_error when unsupported
let _ = s.dap.terminate()                    // terminate supported ? DAP terminate : disconnect
let _ = s.dap.stop()                         // disconnect with terminateDebuggee, then bounded kill
let _ = s.dap.disconnect()                   // alias of stop
let _ = s.dap.threads()                      // refresh snapshot.threads
let _ = s.dap.stack_trace(thread_id)         // replace frames + scopes of its top frame
let _ = s.dap.request_scopes(frame_id)       // replace snapshot.scopes
let _ = s.dap.request_variables(reference)   // lazy: scope/variable variablesReference
let ticket = s.dap.evaluate("x", .Some(frame_id), "hover")   // also "watch", "repl"; frame optional
// later: snapshot.evaluations shows ticket with pending/ok/result/type_name/reference/message
// changing breakpoints (while configuring, running or stopped):
let _ = s.dap.set_breakpoints(path, list)    // replaces that file's breakpoints, sends setBreakpoints
let _ = s.dap.set_exception_filters(ids)     // replaces filters, sends setExceptionBreakpoints
```

`resume`, `next`, `step_in` and `step_out` only work while `.Stopped`; `pause` only while
`.Running`; `stack_trace`, `request_scopes` and `request_variables` only while `.Stopped` and
after configuration; `evaluate` while Running or Stopped. Enable commands from the snapshot state
and `snapshot.capabilities` (`restart`, `terminate`, `conditional_breakpoints`,
`configuration_done`, `exception_supported`, `exception_filters`).

### On exit

```blood
let _ = s.dap.stop()                     // queue disconnect { terminateDebuggee } + bounded stop
let _ = s.dap.poll(link, std.perf.now_ns())   // optional: lets the disconnect frame reach the task
aorta.dap.Link.stop(link)              // set quit, close queues; serve ends after the adapter dies
// join the serve task first, then:
let _ = aorta.dap.Link.wait(link, 3_000_000_000)
aorta.dap.Link.release(link)           // after the task has ended
```

`Link.ended(link)` reports whether the task has ended. Calling `Link.stop` while a session is
still active is safe: the task kills the adapter (and its child processes) on its way out. Calling
`stop()` alone kills the adapter after `grace_ns`; `poll` once or twice first so the adapter
receives `disconnect`.

## Protocol behaviour

- `initialize` sends clientID/clientName `Aorta`, `linesStartAt1: true`, `columnsStartAt1: true`,
  `pathFormat: "path"`, `supportsVariableType: true`, `supportsVariablePaging: false`,
  `supportsRunInTerminalRequest: false`, `supportsStartDebuggingRequest: false`.
- `setBreakpoints` sends `source.path` exactly as given (no path normalization or URI decoding),
  `breakpoints: [{ line: line + 1, condition? }]`, and maps the answer array by index to the
  requested breakpoints. Missing answers stay `verified: false`.
- `setExceptionBreakpoints` is sent at `initialized` and on `set_exception_filters` only when the
  initialize response contained an `exceptionBreakpointFilters` array. `configurationDone` is
  sent only when `supportsConfigurationDoneRequest` is true.
- Reverse-request replies are framed responses with `request_seq` = the adapter's request `seq`,
  `command` = the request command, `success: false`, and a message that Aorta does not support
  it and never runs commands requested by an adapter.
- The task reads stdout with `debugwire.Framer` and writes `debugwire.frame_bytes`; stderr is
  drained and its last non-empty line is kept for crash messages. Writes are bounded by the
  watch loop (`WRITE_LIMIT` 10 s), and a task that will not leave within 2.5 s of quit is
  cancelled and its process reaped.

## Tests

```powershell
tools\hb.ps1 -Lane dap -Mods debugwire check mods/dap
tools\hb.ps1 -Lane dap -Mods debugwire test mods/dap --engine native
```

Real output:

```
ok: check
ok listed=0 picked=18 executed=18 passed=18 failed=0 skipped=0 refused=0
```

The native tests write a scripted fake debug adapter (`FAKE_DAP` in `dap_tests.blood`) into a
`std.r#test.TempDir` and run it with `C:\Program Files\nodejs\node.exe` on Windows or `node`
from `PATH` on POSIX. They cover: `std.Storable` for the client and snapshot types; the full
happy path (handshake order, launch arguments, 0-based breakpoint conversion + condition +
verification/moved/unverified answers, exception filters, configurationDone, automatic
threads -> stackTrace -> scopes, lazy variables including nested references and a refused
reference, hover/watch/repl evaluate, next/stepIn/stepOut, exit code and output lines); frames
split at odd byte boundaries; a launch response arriving 120 ms after configurationDone plus
`setBreakpoints` while running; stale stackTrace and variables answers dropped after a resume;
adapter crash (exit code and stderr tail in the message); missing executable, empty program, bad
arguments JSON and invalid env entries; garbage stdout and a malformed DAP payload; handshake
timeout with an injected clock and real process kill; `runInTerminal`/`startDebugging` refused
with no marker file created; `disconnect` carrying `terminateDebuggee:true` for launch and
`false` for attach; stop killing a stubborn adapter and the child process it spawned; app exit
via `Link.stop` killing the adapter; `configurationDone` skipped when unsupported; output bounded
to the last 5000 lines; explicit `threads`/`stackTrace`/`scopes` commands; restart reported
unsupported when missing and working when advertised; `terminate`; and `pause` asking for threads
first.

## Real lldb-dap demo

`lldb_demo.blood` is a console program, not a unit test, so machines without lldb-dap are not
affected. From the Aorta repo root:

```powershell
tools\hb.ps1 -Lane dap -Mods debugwire build aorta.dap.main --dev -o .blood\dap-lldb-demo.exe
.\.blood\dap-lldb-demo.exe
```

It compiles `mods/dap/lldb_hello.c` with llvm-mingw clang (`-g -O0`) into a temp directory, sets
a breakpoint on line 5 (`if (y == 42)`), launches lldb-dap through `aorta.dap` with
`console: "internalConsole"`, waits for the stop, reads local `x` (41) through scopes/variables,
steps over to line 6, evaluates `y` (42), continues to exit and checks exit code 0. Real output on
this machine:

```
BUILT C:\Users\<home>\AppData\Local\Temp\<temp-dir>/lldb_hello.exe
START state=starting
STOP state=stopped threads=2 frames=5 scopes=3
BP path=C:\Users\<home>\AppData\Local\Temp\<temp-dir>/lldb_hello.c requested_0based=4 actual_0based=4 verified=true message=
FRAME id=524288 name=main path=C:\Users\<home>\AppData\Local\Temp\<temp-dir>\lldb_hello.c line_1based=5 column_1based=13
SCOPE name=Locals reference=1 named=0
SCOPE name=Globals reference=2 named=0
SCOPE name=Registers reference=3 named=0
VAR name=x value=41 type=int reference=0
VAR name=y value=66 type=int reference=0
LOCAL x=41
STEPPED line_1based=6 column_1based=11 frame=main
EVAL y ok=true result=42 type=int message=
END state=ended exit_code=0 last_error=
OUTPUT [console] To get started with the debug console try "<variable>", "<lldb-cmd>" or "help [<lldb-cmd>]"
OUTPUT [console] For more information visit https://lldb.llvm.org/use/lldbdap.html#debug-console.
OUTPUT [console] Executable binary set to 'C:\Users\<home>\AppData\Local\Temp\<temp-dir>\lldb_hello.exe' (x86_64-pc-windows-gnu).
OUTPUT [console] Attached to process 4868.
OUTPUT [console] Process 4868 exited with status = 0 (0x00000000) 
OK lldb-dap breakpoint, locals, step over, evaluate and exit all worked
```

(lldb-dap's Locals list briefly showed `y=66` before the step; after stepping over line 5 the
`evaluate "y"` response was 42 and the program exited 0. An earlier breakpoint on line 4 stopped
before clang's debug info had stored `x` and reported garbage, which is why the demo breaks on
line 5.) The demo's `TempDir` removed its temporary directory, and no lldb-dap or debuggee process
remained afterwards.

## API (`namespace aorta.dap`)

Types: `Adapter { program, args, cwd, env }`, `SessionConfig { adapter, attach, arguments,
terminate_debuggee, handshake_timeout_ns, grace_ns }`, `State` (`Idle`, `Starting`, `Configuring`,
`Running`, `Stopped { thread, reason }`, `Ended { exit_code: Option<i64> }`, `Failed { message }`),
`Thread { id, name }`, `Frame { id, name, path, line, column }`, `Scope { name, reference,
expensive, named_variables }`, `Variable { name, value, type_name, reference, named_variables }`,
`VariableSet { reference, variables }`, `SourceBreakpoint { line, condition }`, `BreakpointInfo
{ path, requested_line, actual_line, verified, message }`, `OutputLine { category, text }`,
`Evaluation { ticket, expression, context, result, type_name, reference, ok, pending, message }`,
`ExceptionFilter { filter, label, default }`, `Capabilities { configuration_done, restart,
terminate, conditional_breakpoints, exception_supported, exception_filters }`, `Snapshot`,
`Event`, `Cmd`, `Note`, `Link`.

| Call | Returns | Meaning |
|---|---|---|
| `Client.new()` | `Client` | Empty client in `.Idle`. |
| `start(config, now)` | `bool` | Spawn the adapter and start the handshake; false if active or invalid (`.Failed`). Needs `std.sys.Env`. |
| `poll(link, now)` | `Vec<Event>` | Drain adapter notes, timers, flush commands. Never blocks. |
| `snapshot()` | `Snapshot` | Plain copy of everything the UI shows. |
| `state()` / `state_name()` | `State` / `str` | Current state / lowercase state label. |
| `capabilities()` | `Capabilities` | Parsed `initialize` capabilities. |
| `last_error()` / `output_dropped()` | `str` / `u64` | Last error text / dropped output count. |
| `is_active()` / `wait_ms()` | `bool` / `u64` | Session owns a process / idle sleep hint. |
| `variables_for(reference)` | `Option<VariableSet>` | Loaded variables for a `variablesReference`. |
| `resume()` / `next()` / `step_in()` / `step_out()` | `bool` | DAP `continue` / `next` / `stepIn` / `stepOut` while Stopped. |
| `pause()` | `bool` | DAP `pause` while Running. |
| `restart()` | `bool` | DAP `restart` when `supportsRestartRequest`; else false + `last_error`. |
| `terminate()` / `stop()` / `disconnect()` | `bool` | End the session; terminate uses DAP `terminate` if advertised. |
| `threads()` / `stack_trace(thread)` / `request_scopes(frame)` | `bool` | Explicit thread/stack/scope requests. |
| `request_variables(reference)` | `bool` | Lazy variables request while Stopped. |
| `evaluate(expr, frame: Option<u64>, context)` | `Option<u64>` | DAP `evaluate`; returns the ticket. |
| `set_breakpoints(path, list)` | `bool` | Replace wanted breakpoints (0-based lines) and send while configured. |
| `set_exception_filters(filters)` | `bool` | Replace wanted exception filter ids and send while configured. |
| `SessionConfig.for_launch(adapter, args_json)` / `for_attach(adapter, args_json)` | `SessionConfig` | Build a launch or attach configuration. |
| `Link.new()` / `serve(link)` / `Link.stop(link)` / `Link.ended(link)` / `Link.wait(link, ns)` / `Link.release(link)` | | Task lifecycle; `serve` needs `std.sys.Clock, std.sys.Process, std.tasks.Tasks`. |
| `Snapshot.variables_for(snap, reference)` | `Option<VariableSet>` | Lookup on a snapshot copy. |

`Client` getters that return owned data clone it (`state`, `capabilities`, `snapshot`,
`last_error`, `variables_for`); the app reads the snapshot once per frame instead of calling
getters in a loop when it can.

## Known gaps

- **stdio only.** No TCP (`--connection`, `listen://`, `accept://`), named-pipe, or
  `--launch-target` transport: adapters must speak DAP on the child's stdin/stdout. No
  `runInTerminal`/`startDebugging` support by design (always refused), so adapters that need an
  integrated terminal to launch the debuggee will not work; `console: "internalConsole"` works.
- **One adapter per `Link`, no automatic restart/backoff.** `start` is refused while a session
  is active; after `stop`/`Failed`/`Ended` a new `start` queues behind the old adapter's remaining
  grace period.
- **Only the handshake has a deadline.** After configuration, individual requests (`threads`,
  `stackTrace`, `scopes`, `variables`, `evaluate`, `continue`, `restart`, ...) have no timeout:
  a silent adapter leaves them pending (and `wait_ms` at 16 ms) until `stop` or the process dies.
  Hidden responses are not individually failed or cancelled.
- **Source paths are passed through verbatim** (no `file://` conversion, case folding or
  separator normalization; a frame without `source.path` has `path == ""`). Breakpoints are
  matched by the exact path string sent; adapters that report a different spelling can still hit
  the breakpoint, but verification stays tied to the requested file entry.
- **Adapter events not handled**: `breakpoint` updates after the initial `setBreakpoints` answer,
  `invalidated` (variables are not auto-refreshed), `capabilities`, `module`, `loadedSource`,
  `process`, `memory`, progress and `telemetry` (telemetry output is kept as an output category).
- **Limits**: `MAX_ITEMS` (5000) truncates threads/frames/scopes/variables per response, and
  `MAX_ITEMS` caps the whole breakpoint list; `MAX_EVALUATIONS` (32) drops the oldest evaluation
  (a late answer for a dropped ticket is ignored); no `start`/`count` paging is requested
  (`supportsVariablePaging: false`).
- **Breakpoint details**: conditions are always sent when present regardless of
  `supportsConditionalBreakpoints`; `hitCondition` and `logMessage` are not modeled;
  `SourceBreakpoint` has no disabled flag (the app simply omits disabled ones).
- **Restart** sends the stored launch/attach arguments and relies on the adapter's follow-up
  events (`initialized`, `stopped`, ...); a failed `restart` response is recorded in `last_error`
  and a `Notice`, but the state is not rolled back. `restartFrame`/`stepBack` are not exposed.
- **Output** is split on `\n`; a partial chunk with no newline becomes its own line and is not
  coalesced with the next chunk. Only lines are kept (no ordering/timestamps beyond the array).
- **Exit codes** come from the adapter's `exited` event (`Option<i64>`); `stop`/`terminate` report
  `exit_code: .None`. An adapter that exits with code 0 without `exited`/`terminated` and without
  being stopped is `.Failed`, not `.Ended`; an adapter that sent `exited` and then vanished is
  `.Ended` with that code.
- **Process-tree kill** uses `IoChild`'s own process group on POSIX and Job Object on Windows, so
  it kills descendants the adapter spawned inside that group/job; a descendant that detaches
  itself escapes. Tested on Windows only in this checkout.
- **UTF-8 only**, like `debugwire`: a non-UTF-8 adapter stream fails the session.
