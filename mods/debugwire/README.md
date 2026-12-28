# aorta.debugwire

Debug Adapter Protocol wire framing, outgoing request sequence tracking, and response/event
dispatch. Pure owned data and functions: no I/O, no process control, and no command named in a
message is ever executed or answered automatically.

Package: `aorta.debugwire` (namespace `aorta.debugwire`). Add
`Dep { name: "aorta.debugwire" }` to `app/package.blood` when wiring the debugger.

## What it does

- `encode_frame(payload: str) -> str` wraps one JSON payload as
  `Content-Length: <UTF-8 bytes>\r\n\r\n<payload>`. `frame_bytes(payload) -> Vec<u8>` is the same
  ready to write.
- `Framer` incrementally decodes a byte stream: headers and payloads may arrive split at any byte,
  and several frames may arrive in one buffer. It validates CRLF-only headers, RFC 7230 field
  names, printable-ASCII values, exactly one decimal `Content-Length` (no sign, spaces, or
  overflow), optional `Content-Type` charset (UTF-8 only), payload/header caps (16 MiB / 8 KiB by
  default), and UTF-8 of the complete payload. It fails with `FrameError`; on failure it clears
  its buffer, so the stream should be treated as dead.
- `Tracker` allocates outgoing request sequence numbers starting at 1 and records the command
  awaiting each one. `resolve` removes one pending request and returns its command.
- `parse_message(payload) -> Incoming` parses one JSON payload into `.Request`, `.Response`,
  `.Event`, or `.Malformed { why }`. It never traps or fails on bad JSON or bad fields.
- `Tracker.accept(mut t, payload) -> Dispatch` parses and, for a response, matches `request_seq`
  against pending requests. `Dispatch.Response.request` is `.Some(command)` only when a pending
  request matched; a response is removed once, so duplicates, late answers after cancellation, and
  unknown `request_seq` values give `.None`. Events, reverse requests, and malformed messages never
  change the pending table.
- `Wire` combines a `Framer` and a `Tracker` for the common app path.

## App state and `std.Storable`

`Framer`, `Tracker`, `Pending`, `Wire`, `Incoming`, `Dispatch`, and `FrameError` are plain owned
values and satisfy `std.Storable` (checked by a test). A `Wire` (or a `Framer` + `Tracker` pair)
can live directly in the `S` type of `ui.app.Runner.next`. Nothing here is linear or needs to live
outside `S`; the transport's pipe/process handles belong to whatever layer owns the debug adapter
process, not to this module.

## Exact integration calls

### Session start

```blood
// In the app state S:
let w = aorta.debugwire.Wire.new()
// or: aorta.debugwire.Wire.with_limits(max_payload, max_header)
```

### Sending a request

Reserve the sequence number first, then put that `seq` in the request JSON and frame it:

```blood
let seq = aorta.debugwire.Wire.begin(mut w, "setBreakpoints")
let json = "{\"seq\":${seq},\"type\":\"request\",\"command\":\"setBreakpoints\",\"arguments\":{\"source\":{\"path\":\"a.blood\"},\"breakpoints\":[{\"line\":3}]}}"
let bytes = aorta.debugwire.frame_bytes(json)
// write bytes to the debug adapter's stdin; the response matches request_seq == seq
```

`begin` only records the pending command; nothing is sent for you.

### On input (each chunk read from the adapter's stdout)

```blood
let got: Vec<aorta.debugwire.Dispatch> = try {
    aorta.debugwire.Wire.feed(mut w, chunk)?
} catch {
    err => {
        // err: aorta.debugwire.FrameError. The stream is malformed; stop the session.
        // Buffered bytes are already cleared; call Wire.reset(mut w) to clear pending/seq too.
        return
    }
}
for d in move got {
    match d {
        .Response { seq, request_seq, success, command, message, body, has_body, request } => {
            // request == .Some(the command passed to Wire.begin(mut w, ...)) when matched,
            // .None for duplicate / cancelled / unsolicited responses.
            // success == false: message is the adapter's error text; body may still be present.
        }
        .Event { seq, event, body, has_body } => {
            // e.g. event == "initialized", "stopped", "output", "terminated"
        }
        .Request { seq, command, arguments, has_arguments } => {
            // Reverse request from the adapter (e.g. runInTerminal). It is surfaced only;
            // answer it explicitly with your own framed response, or ignore it. Nothing is run.
        }
        .Malformed { why } => {
            // Well-framed payload that is not a valid DAP message; pending requests untouched.
        }
    }
}
```

If a payload is already separated from its `Content-Length` header, call
`aorta.debugwire.Wire.take(mut w, payload)` instead; it returns one `Dispatch`.

Lower-level equivalents, if the app wants them separately:
`Framer.new()`, `Framer.push(mut f, chunk)` -> `Vec<str>` payloads,
`Tracker.begin(mut t, command)`, `Tracker.resolve(mut t, seq)`, `Tracker.accept(mut t, payload)`.

### On exit / debug session teardown

```blood
let abandoned = aorta.debugwire.Wire.waiting(w) // .seq and .command for each pending request
// fail any UI waiting on those commands, then:
aorta.debugwire.Wire.reset(mut w)              // clears buffer, pending, and seq back to 1
```

`Wire.reset` (or `Framer.reset` / `Tracker.reset` individually) is the only way sequence numbers
return to 1; without a reset the counter keeps increasing so a late response to an abandoned
request cannot match a future one.

## Limits and notes

- `Wire.feed` returns frames completed by the chunk. If a later frame in the same chunk has a
  framing error, the whole call fails and the earlier payloads from that chunk are not returned;
  treat framing errors as fatal to the connection.
- `Framer.pending` / `Wire.buffered` report bytes still held in the decoder buffer (partial header
  or partial payload), not the full declared frame length.
- Message fields: `seq` must be an unsigned JSON integer; `response` requires integer
  `request_seq` and boolean `success`; `event` requires a non-empty string `event`; `request`
  requires a non-empty string `command`. Missing `body`/`arguments` read as `.Null` with
  `has_body`/`has_arguments == false`. Response `command` is `""` when the adapter omits it; use
  `request` for the command you sent.
