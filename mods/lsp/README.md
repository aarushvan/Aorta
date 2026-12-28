# aorta.lsp

Language server client for Aorta: JSON-RPC framing over stdio, document sync, diagnostics,
and definition, hover, references, symbols, rename, format and completion requests. The module
draws no UI; the app owns every panel, mark and edit application.

## Configuring the server in the desktop app

The app starts a server only on **LSP: Start Server**, and only when the workspace is trusted.
The executable is chosen by a User setting in `<data folder>/User/settings.json`:

```jsonc
{
  // Absolute path, or a program name found on PATH. Aorta starts it with --stdio.
  "aorta.lsp.command": "C:/Tools/clangd.exe"
}
```

- When the setting is absent, the app looks for the default `aorta-lsp` on `PATH`.
- Workspace settings (`.vscode/settings.json`) are never read for this command, trusted or not,
  so opening a folder cannot choose which executable runs.
- If no configured executable is found, **LSP: Start Server** shows a status message naming
  `aorta.lsp.command` and `settings.json` instead of starting a missing program.
- Editing the setting is picked up on the next **LSP: Start Server** (or at startup/settings
  reload) without restarting Aorta.

## Files

- `wire.blood` - positions in UTF-8/UTF-16/UTF-32, file URIs, text edits and JSON field helpers.
- `client.blood` - `Client`, the plain-data state the app keeps and polls. It never blocks.
- `link.blood` - `Link` and the `serve` task that owns the server process and the two queues.
- Framing (`Content-Length`) comes from `core/lspframe.blood` (`aorta.Framer`,
  `aorta.lsp_encode`).

## State placement

- **Inside the app's `S` type (`std.Storable`)**: `Client`. It holds only owned data (`Server`,
  status, capabilities, documents, pending tickets, problems, queued messages and events) and
  no linear handle, so `S { lsp: Client, .. }` passes `ui.app.Runner.next` unchanged.
- **Outside `S`**: `Link` (linear channels, atomics and wait flag). Keep it beside the runner
  state in the window/application object, not inside `S`. The `serve` task borrows `Link`
  while it runs; `Link.release` is called only after that task has ended.

## Calls the app makes

Times (`now`, `at`, `since`) are nanoseconds from one steady clock (for example
`std.perf.now_ns()`); the same clock must be used for every call.

### Once, after the user trusts the project

```blood
let link = Link.new()
let client = Client.new(Server {
    program: "path/to/language-server"   // absolute path, or a name found on PATH
    args: ["--stdio"]                    // optional
    root: projectRoot                    // absolute; the server runs here
    language: "blood"                    // languageId sent with documents
})
// Fork this once next to the UI loop; it blocks only in this task.
fork { serve(link) }
```

A server is never started from an opened project without the app calling `Client.start`.

### Every frame

```blood
let events = client.poll(link, now)      // Vec<Event>; never blocks
for event in events {
    match event {
        .Status => { /* read client.status() to update the status line */ }
        .Problems { path } => { /* read client.problems(path) / all_problems() */ }
        .Reply { reply } => { /* one Reply per ticket; match reply.answer */ }
        .Notice { level, text } => { /* 1 error, 2 warning, 3 information */ }
    }
}
let sleep_ms = client.wait_ms()          // pass to the runner's idle wait
```

`poll` drains up to 64 server notes, runs timers (restart backoff, start/reply deadlines,
batched document uploads) and hands queued messages to the `serve` task.

### On input

```blood
client.start(now)                              // first start, or retry after .Failed
client.open(path, rev, text)                   // buffer opened or reloaded from disk; returns bool
client.change(path, rev, text)                 // every edit; cheap, uploads are batched; returns bool
client.saved(path, now)                        // after writing the buffer to disk
client.close(path)                             // buffer closed: didClose, pending requests dropped
let ticket = client.ask(path, .Hover { at: byteOffset }, now)   // Option<u64>
client.cancel(.Hover)                          // optional: give up on the pending request of a kind
```

`Ask`: `.Completion { at }`, `.Hover { at }`, `.Definition { at }`,
`.References { at, declaration = true }`, `.Symbols`, `.Rename { at, name }`,
`.Format { tab = 4, spaces = true }`. `at` is a UTF-8 byte offset into the text last given to
`open`/`change`; the client converts it to the negotiated column encoding.

Enable commands only when `client.offers(kind)` is true. Completion may open automatically on
characters returned by `client.triggers()` (for example `.`). A newer request of the same
`Kind` replaces the older one; editing, closing or losing the server drops requests with
`.Dropped`.

### Reading answers

- `.Completion { items, incomplete }`: each `Item` has `label`, `kind`, `detail`, `docs`,
  `filter`, `sort`, `edit` (a byte `Change { lo, hi, text }`) and `extra` edits (for example an
  import). Apply `extra` first, then `edit`, adjusting offsets or using them in one batch.
- `.Hover { text, lo, hi }`: markdown/plain text and byte range (`lo == hi == at` when the
  server gave no range).
- `.Places { places }`: definition or references; each `Place` has `path`, protocol `span` and
  the `enc` to decode it. For an open file convert with `span_bytes(text, span, enc)`; open
  files are already named with the app's path spelling.
- `.Symbols { symbols }`: outline entries with byte `lo..hi` (the name) and `from..to` (the
  declaration), `depth`, `kind`, `name`, `detail`.
- `.Edits { files }`: rename or formatting. Each `FileEdit` has `path`, optional `rev` (the
  open-document revision it fits) and `edits`; apply all files or none, using
  `apply_edits(text, edits, enc)`. A stale version or dirty open document yields `.Dropped`;
  file-moving renames yield `.Failed`.
- `.Empty`, `.Failed { why }`, `.Dropped`.

Diagnostics: `client.problems(path)` returns `Option<Problems { path, rev, enc, list }>`.
Each `Problem` has protocol `span`, byte `lo..hi` at `rev` (both 0 when the file was not open),
`severity` (1 error, 2 warning, 3 information, 4 hint), `code`, `source`, `message`. Hide or
shift marks when the buffer's current revision differs from `rev`; the client already ignores
`publishDiagnostics` for older uploads and for dirty text. `Client.all_problems()` lists every
file for a problems panel.

Status: `client.status()` is `.Off`, `.Starting`, `.Ready`, `.Waiting { at, why }` (restarts at
`at`, with exponential backoff; four crashes inside two minutes become `.Failed`) or
`.Failed { why }` (no automatic retry; the app re-enables the command after `start`).

### On exit

```blood
client.stop()              // queue .Stop for the server task
Link.stop(link)            // set quit, close queues; serve asks politely then kills
// join the serve task first, then:
let _ = Link.wait(link, 3_000_000_000)
Link.release(link)         // after the task has ended
```

`Link.ended(link)` reports whether the task has ended; `Link.wait` is for exit only.

## Protocol behaviour

- Frames use `Content-Length` in UTF-8 bytes (via `core/lspframe.blood`); the task is the only
  place that blocks on pipes and it bounds every write and the shutdown goodbye.
- `initialize` advertises UTF-8, UTF-16 and UTF-32 positions and `positionEncoding` from the
  reply selects conversion; `initialized` is sent before documents are uploaded.
- Document sync is full-text `didOpen`/`didChange` (any server sync mode accepts it),
  `didSave` with text when `includeText` is requested, and `didClose`. Documents over
  `MAX_DOC` (4 MiB) are refused.
- Server-to-client requests (`workspace/configuration`, `workspace/workspaceFolders`,
  `workspace/applyEdit`, `window/*`, `client/registerCapability`) are always answered;
  `applyEdit` is refused because Aorta only applies edits the user asked for.
- Requests left unanswered past the reply limit are cancelled and failed; late or wrong
  generation replies are ignored.

## Tests

```powershell
tools\hb.ps1 -Lane lsp check mods/lsp
tools\hb.ps1 -Lane lsp test mods/lsp --engine native
```

Tests cover position encoding and edits, URI round trips, the initialize handshake, hover and
definition conversion, diagnostics version/dirty/close rules, stale and replaced requests,
cancellation, error replies, completion/rename/format/symbol decoding, crash backoff, restart
and stop, server-to-client answers, and the `serve` task reporting a missing program. The task
is not exercised against a live fake language-server process; framing itself is covered by the
core `lspframe` tests and the client is driven with injected notes in the native tests.
