# `aorta.exthost` — Executable Extensions Host Protocol & Registry

Pure owned-data Blood module (`std.Storable`, `caps: [.Env, .Fs]`) for planning and supervising
executable JavaScript/TypeScript extension hosts. Nothing here spawns a process, opens a socket,
or writes a file; `build_host_argv` only produces a validated argv vector that the app's process
launcher may run once an executable extension actually activates.

## Files

- `package.blood` — package `aorta.exthost` (`caps: [.Env, .Fs]`, `test_caps: [.Env, .Fs]`).
- `exthost.blood` — activation events, lazy launch planning, JSON-RPC 2.0 codec/framing,
  contribution registry, RPC dispatch, and crash backoff (`namespace aorta.exthost`).
- `exthost_tests.blood` — 20 native tests covering activation matching/glob, runtime config,
  argv safety/injection rejection, JSON-RPC codec/framing, registry lifecycle, command/provider/
  status-bar/LSP/DAP dispatch, outgoing requests, crash backoff, shutdown/reset, and `std.Storable`.
- `README.md` — this document.

## Features

### 1. Lazy activation & runtime planning

- `HostRuntimeKind` — `.Node`, `.Bun`, `.Deno`, `.NativeSubprocess`; `HostRuntimeKind.name`.
- `HostState` — `.Stopped`, `.Starting`, `.Ready`, `.Crashed`, `.Disabled`;
  `HostState.name`, `HostState.is_running`.
- `ActivationEvent` — `.Language { id }`, `.Command { id }`, `.View { id }`,
  `.WorkspaceContains { glob }`, `.Uri`, `.StartupFinished`, `.Wildcard`.
  - `parse_activation_event(text)` / `ActivationEvent.to_text(event)` round-trip the VS Code
    grammar (`onLanguage:<id>`, `onCommand:<id>`, `onView:<id>`, `workspaceContains:<glob>`,
    `onUri`, `onStartupFinished`, `*`) and reject malformed text with `HostError`.
  - `matches_activation(event, trigger)` matches language/command/view ids case-insensitively,
    matches `workspaceContains` globs with `glob_match`, and lets `*` match any trigger.
  - `glob_match(pattern, text)` supports `**`, `**/`, `*`, `?`, and `[...]` character classes.
- `HostRuntimeConfig` — `default_for(kind)` supplies program and restart/backoff/frame defaults.
- `ExtHostPlan.from_config(cfg, extension_id, extension_path, activation)` — per-activation plan.
- `build_host_argv(plan)` — safe argv (including `argv[0]`) for the host shim over stdio:
  - Node/Bun: `<program> <shim> --stdio --aorta-exthost --extension-path … --extension-id … --activation-event …`
  - Deno: adds `run --quiet --no-prompt --allow-read=<extension_path>` and rejects comma/list injection.
  - NativeSubprocess: launches the configured program directly with the same flags.
  - Extra args are appended after a `--` terminator and validated.
  - Rejects control characters, shell metacharacters, leading `-` paths, malformed ids, and
    Deno comma injection with `HostError.InjectionRejected` / validation errors.

### 2. JSON-RPC 2.0 framing & codec

- `RpcMessage` — `.Request`, `.Response`, `.ErrorResponse`, `.Notification`, with constructors
  `RpcMessage.request/notification/response/error` and accessors `id`, `method`, `is_notification`.
- `encode_rpc_message` / `decode_rpc_message` — strict `jsonrpc: "2.0"` envelopes.
- `frame_rpc_message` — `Content-Length: N\r\n\r\n<body>` framing.
- `parse_rpc_frame` — case-insensitive headers, unknown headers skipped after validation,
  rejects missing/duplicate/malformed/oversized `Content-Length`, truncated or trailing data,
  malformed headers, and invalid JSON envelopes without trapping.

### 3. Executable contribution registry (`ExtHostRegistry`, `std.Storable`)

- Extensions: `register_extension`, `extension`, `host_state`, `is_activated`, `extension_count`,
  `should_activate`, `activate_extension` (`.Stopped` → `.Starting`), `mark_ready`
  (`.Starting` → `.Ready`).
- Commands: `register_command` / `unregister_command` / `command` / `command_owner`.
- Providers: `ProviderKind` (`.Completion`, `.Hover`, `.Definition`, `.CodeAction`),
  `parse_provider_kind`, `register_provider`, `unregister_provider`, `provider`, `find_provider`,
  `provider_count`.
- Status bar items: `register_status_bar_item`, `unregister_status_bar_item`, `status_item`.
- Language servers: `LanguageServerDescriptor`, `register_language_server`,
  `unregister_language_server`, `language_server`.
- Debug adapters: `DebugAdapterDescriptor` (`.Executable`, `.Server`, `.Inline`),
  `register_debug_adapter`, `unregister_debug_adapter`, `debug_adapter`.
- Incoming host RPC: `ExtHostRegistry.dispatch_rpc(extension_id, msg)` applies notifications and
  requests for `$registerCommand`/`$unregisterCommand`, `$registerProvider` (object or positional
  params) and `$registerCompletionSupport`/`$registerHoverProvider`/`$registerDefinitionProvider`/
  `$registerCodeActionProvider` aliases, `$unregisterProvider`, `$registerStatusBarItem`/
  `$unregisterStatusBarItem`/`$disposeStatusBarItem`, `$registerLanguageServer`/
  `$unregisterLanguageServer`, `$registerDebugAdapter`/`$unregisterDebugAdapter`, and `$log`.
  Results are `RpcDispatch.Applied`, `.Ignored`, or `.Rejected` with typed JSON-RPC replies
  (`-32601` unknown method, `-32602` invalid params/state); host responses are `Ignored`.
- Outgoing requests: `build_execute_command` / `build_activate_by_event` and
  `ExtHostRegistry.execute_command_request` / `activate_by_event_request` /
  `next_request_id` allocate monotonic ids.

### 4. Crash recovery

- `report_crash(extension_id, now_ms, reason)` returns a `RestartPlan` with deterministic
  exponential backoff `min(backoff_base_ms * 2^(attempt-1), backoff_max_ms)` and marks the host
  `.Crashed`.
- `begin_restart(extension_id, now_ms)` consumes one restart attempt only after the backoff
  deadline; once `max_restarts` is exhausted the plan is `allowed: false, exhausted: true`.
- `disable_extension` cancels restarts and removes the extension's contributions;
  `enable_extension` returns it to `.Stopped` with a fresh restart budget.
- `shutdown()` clears live contributions, stops non-disabled hosts, and resets counters;
  `reset()` clears extensions/contributions and restores default backoff/frame limits.

## Integration notes

Add `Dep { name: "aorta.exthost" }` to `app/package.blood` and keep an
`aorta.exthost.ExtHostRegistry` directly in `ui.app.Runner`'s state (`std.Storable`).
Register executable extension descriptors at load time (no process starts), call
`should_activate`/`activate_extension` when a trigger occurs, build argv with
`build_host_argv` only for `.Starting` extensions, feed incoming host frames through
`parse_rpc_frame` + `dispatch_rpc`, and call `report_crash` / `begin_restart` on process exit.

## Tests

```sh
blood check mods/exthost --db ../../db/w19-exthost
blood test mods/exthost --engine native --db ../../db/w19-exthost
```
