# aorta.semantic

LSP semantic tokens for Aorta: legend and capability decoding, full and delta reply decoding,
atomic delta application, strict validation against the document and negotiated position encoding,
and overlay of validated tokens on the Blood lexer (`aorta.highlight`). It draws no UI and owns
no server, process, thread or file.

## What works

- **Legend**: `Legend.parse` reads `{ tokenTypes, tokenModifiers }`; `Legend.from_capabilities`
  reads `semanticTokensProvider.legend` from `initialize` capabilities. `supports_delta` recognizes
  `semanticTokensProvider.full: { delta: true }`; `supports_range` recognizes
  `semanticTokensProvider.range: true`. `type_name`, `modifier_names` and `tone_of` expose names
  and a broad fallback lexer tone; `type_index`, `modifier_index`, `modifier_mask` and
  `has_modifier` map names to indices/bitsets; `decoration_of` gives fallback bold/italic/
  underline/strikethrough decorations (`deprecated` strikes through, `defaultLibrary` underlines,
  `declaration` bolds functions/methods).
- **Request identity**: `State.previous_result_id(can_delta)` returns the cached `resultId` only
  when the server advertises delta support and a full base was accepted; otherwise `None` asks for
  a full result (fresh state, provider change or after a rejected delta).
- **Full replies**: `decode_full` / `decode_reply` parse `{ resultId?, data: [uinteger] }`.
  Missing or null `resultId` becomes `None`; a wrong JSON type, a non-`uinteger` value, a value
  above the LSP limit (`2^31 - 1`), or a reply with both `data` and `edits` is refused.
- **Relative wire decoding**: `decode_tokens` turns five integers per token
  (`deltaLine, deltaStart, length, tokenType, tokenModifiers`) into absolute `Token` values. Data
  length must be a multiple of five, lengths must be positive, every value must fit an LSP
  `uinteger`, and accumulated lines/columns may not overflow it. The first token's line delta and
  column follow the protocol from the implicit `(0, 0)` position.
- **Delta replies**: `decode_delta` / `decode_reply` parse
  `{ resultId?, edits: [{ start, deleteCount, data? }] }`. `apply_edits` splices raw integer data:
  edits must be in ascending, non-overlapping positions in the previous array, may omit `data`
  (pure deletion), may append at `start == previous.len()` with `deleteCount == 0`, and two
  zero-length inserts at the same point keep their order. Empty `edits` keep the data and update
  `resultId`.
- **State**: `State` keeps `result_id`, raw `data`, decoded `tokens` and `has_base`. A delta needs a
  previous accepted full result (`NoBase` otherwise); a full result always replaces the base.
  `State.apply`, `State.receive` and `State.receive_json` are atomic: on any fault the state is
  exactly as before. `State.receive`/`receive_json` also decode and validate before committing and
  return the new `Vec<Placed>`.
- **Range validation**: `validate` checks every token against the legend (type index and modifier
  bits) and the document. Lines end at LF, CRLF or a lone CR, including a final empty line after a
  trailing newline. Columns and lengths are strict in the chosen encoding: UTF-8 bytes, UTF-16
  code units (surrogate pairs count 2), or UTF-32 code points. A start or end past the line
  content, on a line ending, inside a multi-byte character/surrogate pair, or on a missing line is
  refused. Tokens must be sorted, non-overlapping (touching is allowed), and non-empty. Valid
  tokens return UTF-8 byte ranges `Placed { token, start, end }`. `Range { start_line, start_col,
  end_line, end_col }` models a protocol range: `token_in_range`, `validate_range` (strictly
  require every token wholly inside the requested range) and `filter_range` (keep whole tokens
  intersecting a viewport/range refresh). Delta edit `start`/`deleteCount` above the LSP
  `uinteger` bound are rejected during JSON decoding before any array work.
- **Merge with the lexer**: `merge` (whole document) and `merge_rows` (viewport rows, for drawing)
  overlay validated `Placed` tokens on `aorta.highlight.Highlight`. Semantic runs win where they
  overlap lexer runs; a lexer run split by a semantic run yields its uncovered left/right pieces;
  semantic runs in plain gaps between lexer runs are added. Output `Run`s are ordered by byte
  offset and never overlap. Bytes covered by neither stay the caller's plain text color. Runs are
  not coalesced: each semantic token is one run and each clipped lexer piece is one run.
- **Faults**: every refusal is a structured `Fault` (`BadReply`, `BadValue`, `BadWidth`,
  `BadPosition`, `EmptyToken`, `BadLegend`, `UnknownType`, `UnknownModifiers`, `BadLine`,
  `BadRange`, `Unsorted`, `Overlap`, `BadEdit`, `NoBase`). Nothing is partially applied or merged.

## State and ownership

Everything the app keeps is plain owned data and satisfies `std.Storable`: `State`, `Legend`,
`Token`, `Placed`, `Run`, `Style`, `Encoding` and `Fault`. There is no linear handle, channel,
thread, OS resource or file. Keep `State`, the last returned `Vec<Placed>` (and its document
revision), the `Legend`, and one reusable `Vec<Run>` inside the `S` type of `ui.app.Runner.next`.
Closing a tab or restarting the server needs no call: drop the `State` and clear `Placed` (or
replace the state with `State.new()`). Nothing lives outside `S`.

The document text is not stored in `State`; the app owns it and must pass the exact text the
server's reply describes to `receive`/`validate`. The byte ranges in `Placed` are valid only for
that text revision: after a local edit, stop merging old `Placed` values against the new text until
the next reply is applied.

## Exact calls

Times, paths and server I/O belong to the app and `aorta.lsp`; this module is synchronous and
cheap enough to call on the UI thread.

### Once, after `initialize` succeeds

```blood
// caps: the server capabilities object from the initialize result.
// Leave semantic highlighting off when the server has no semanticTokensProvider.
let legend: Option<aorta.semantic.Legend> = match aorta.semantic.Legend.from_capabilities(caps) {
    .Ok(l) => .Some(l)
    .Err(_) => .None
}
let can_delta = aorta.semantic.supports_delta(caps)
```

### Per document, kept in `S`

```blood
let sem = aorta.semantic.State.new()             // raw base, resultId, decoded tokens
let sem_placed: Vec<aorta.semantic.Placed> = []  // validated byte ranges for one text revision
let sem_runs: Vec<aorta.semantic.Run> = []       // drawing output, reused each frame
let sem_enc = aorta.semantic.Encoding.Utf16      // match the negotiated lsp.Encoding
```

### Choosing and applying a reply

```blood
// Ask for a delta only when the server advertised it, the document has a base, and its
// resultId is known; otherwise ask for a full result. Send the request with the document
// revision (or ticket) and drop the reply if the buffer revision changed before it arrived.
// previousResultId = sem.result_id when asking for a delta.

// On a reply for the current text revision (reply_json is the JSON `result` object):
match sem.receive_json(reply_json, text, sem_enc, legend) {
    .Ok(placed) => { sem_placed = placed }
    .Err(_) => {
        // A bad, stale or out-of-range reply: drop the layer and ask for a full result next.
        sem = aorta.semantic.State.new()
        sem_placed = []
    }
}
```

If the server answered with a delta when no full result was accepted, `receive_json` returns an
error with `NoBase`. After an edit, `sem` still holds the server's base (the server sees the same
`didChange`); only `sem_placed` must be treated as stale until the next accepted reply.

### Every frame, for visible lexer rows `[first, stop)`

```blood
let count = aorta.semantic.merge_rows(hl, first, stop, sem_placed, mut sem_runs)
for run in sem_runs {
    match run.style {
        .Lexer { tone } => {
            // paint run.start..run.end with the theme color for the highlight.Tone
        }
        .Semantic { kind, mods } => {
            // paint with the theme color for legend.type_name(kind), considering
            // legend.modifier_names(mods); tone_of(legend, kind) is a broad fallback.
        }
    }
}
// A run with count == 0, or a byte not covered by any run, is the default plain text color.
```

`merge(hl, sem_placed, mut sem_runs)` is the whole-document equivalent (for export, selection
painting or tests). Both clear `sem_runs` first and return its new length.

### On input / exit

- On every text change: keep `sem` (the delta base), invalidate/stop using `sem_placed` until the
  next reply for the new revision. Requesting a new full/delta result is the app's job.
- On tab close or server loss: drop `sem`, `sem_placed`; no call.
- On exit: no call. Nothing linear needs releasing.

## Other calls

| Call | Returns | Meaning |
|---|---|---|
| `Legend.parse(v)` | `Result<Legend, Fault>` | Parse a legend object. |
| `Legend.from_capabilities(caps)` | `Result<Legend, Fault>` | Read `semanticTokensProvider.legend`. |
| `supports_delta(caps)` | `bool` | Whether `full` is an object with `delta: true`. |
| `supports_range(caps)` | `bool` | Whether `semanticTokensProvider.range` is `true`. |
| `Legend.type_name(l, kind)` / `Legend.modifier_names(l, mask)` | `str` / `Vec<str>` | Names for styling. |
| `Legend.type_index` / `modifier_index` / `modifier_mask` / `has_modifier` | index / mask / `bool` | Look up legend names and modifier bits. |
| `tone_of(l, kind)` / `decoration_of(l, kind, mods)` | `highlight.Tone` / `Decoration` | Fallback tone and decorations. |
| `State.previous_result_id(s, can_delta)` | `Option<str>` | `previousResultId` to send, or `None` for a full request. |
| `token_in_range` / `validate_range` / `filter_range` | `bool` / `Result<Vec<Placed>, Fault>` / `Vec<Placed>` | Protocol range checks and viewport filtering. |
| `decode_reply(v)` / `decode_full(v)` / `decode_delta(v)` | `Result<..., Fault>` | Parse JSON without touching state. |
| `decode_tokens(data)` | `Result<Vec<Token>, Fault>` | Relative integers to absolute tokens. |
| `apply_edits(previous, edits)` | `Result<Vec<u64>, Fault>` | Splice raw data without decoding. |
| `State.apply(s, reply)` | `Result<(), Fault>` | Commit a parsed full/delta reply. |
| `State.receive(s, reply, text, enc, legend)` | `Result<Vec<Placed>, Fault>` | Apply, decode, validate and commit atomically. |
| `State.receive_json(s, v, text, enc, legend)` | `Result<Vec<Placed>, Fault>` | [[State.receive]] with JSON parsing. |
| `validate(tokens, text, enc, legend)` | `Result<Vec<Placed>, Fault>` | Strict legend, order, overlap and range check. |
| `line_starts(text)` / `position_to_byte(text, starts, line, col, enc)` | `Vec<u64>` / `Option<u64>` | Strict protocol line/column to byte offset (`None` off content or inside a character). |
| `merge(h, placed, mut out)` / `merge_rows(h, first, last, placed, mut out)` | `u64` | Overlay lexer and semantic runs. |
| `merge_scratch(h, placed, mut out, mut lex)` / `merge_rows_scratch(h, first, last, placed, mut out, mut lex)` | `u64` | Same, reusing a caller-owned `Vec<highlight.Span>` scratch across calls. |

## Integration outside this folder (not edited here)

- Add `Dep { name: "aorta.semantic" }` to `app/package.blood` (this module also depends on
  `aorta.highlight`, so lanes building it need `-Mods highlight`).
- `mods/lsp` currently has no semantic-token request kind or capability capture. To use this
  module live, the integrator needs `Ask`/`Kind` entries for `textDocument/semanticTokens/full` and
  `.../full/delta`, to record the provider legend/delta capability and negotiated encoding from
  `initialize`, and to forward the JSON `result` with the document revision. Map
  `aorta.lsp.Encoding` (`.Utf8`, `.Utf16`, `.Utf32`) to `aorta.semantic.Encoding` (same three
  names).
- Keep `State` and `Vec<Placed>` per open document in `S`; only request a delta with
  `previousResultId` equal to `state.result_id` (`Some`) when `state.has_base` and the server
  advertises delta support. Drop stale/other-revision replies before calling `receive_json`.
- In `draw_code`, replace the direct `Highlight.viewport` span loop with `merge_rows` for the same
  visible row range and map `Run.style` to `app/theme.blood` colors. Use `legend.type_name` /
  `legend.modifier_names` for richer styling or `tone_of` for the existing tone palette.

## Tests

Run in `Aorta/` (the `-Mods highlight` is required because the module depends on the lexer
package and a lane otherwise contains only its own module):

```powershell
tools\hb.ps1 -Lane semantic -Mods highlight check mods/semantic
tools\hb.ps1 -Lane semantic -Mods highlight test mods/semantic --engine native
```

Actual output of the test command:

```
ok listed=0 picked=32 executed=32 passed=32 failed=0 skipped=0 refused=0
```

### Upstream mapping

The 3 upstream test files (`../upstream/vscode/src/vs/editor/contrib/semanticTokens/test/browser/`)
contain 13 test cases (1 `getSemanticTokens`, 11 `documentSemanticTokens`, 1
`viewportSemanticTokens`). VS Code's cases drive editor services, providers, themes, timers and
the DOM; that shell is outside `mods/semantic`. Each upstream case is therefore ported as a test
named `upstream <file>: <case>` asserting the data-layer invariant it relies on:

| Upstream case | Aorta test mapping |
|---|---|
| `getSemanticTokens` issue #136540 cancellation rejects | Provider faults are `Err`, never an empty success; only `{data:[]}` is empty Ok. |
| theme listeners do not grow with models | State is a plain value with no global registry; 20 states do not affect a baseline state. |
| theme changes clear tokens and refetch with new styling | A new full result replaces data/resultId atomically; decorations follow the current legend; next request is full with the new id. |
| theme changes do not register disposed models | Dropping/fresh State refuses delta (`NoBase`) and advertises no base id. |
| refresh continues after a provider release error | A failed receive leaves state unchanged; a later valid full reply applies. |
| enabling semantic coloring fetches only attached models | Capability gating: legend/delta/range are enabled only when advertised. |
| empty result is refetched when changes are pending | Empty full result is a real base; valid delta applies; stale-text delta fails atomically. |
| issue #149412 bad token data does not hang | Values above `uinteger` and oversized edit offsets are rejected in decode; state keeps identity. |
| issue #322571 edit cannot delete more than previous data | `apply_edits` bounds rejection; failed state dropped gives `previous_result_id == None` and recovers via full. |
| invalid edits without previous result are not retried | First delta with no base is `NoBase`, leaves no base and asks for a full result. |
| issue #161573 change event refreshes provider | Empty delta updates `resultId`; next delta request carries the new identity. |
| picks provider/result with actual items | `decode_reply` selects the full/delta shape actually present, refuses neither/both; `previous_result_id` requires delta capability and known id. |
| `viewportSemanticTokens` range provider `onDidChange` refresh | `validate_range` rejects out-of-range tokens, `filter_range` keeps intersecting tokens, `merge_rows` refreshes a new visible window. |

Covered: legend parsing and capability shapes, delta capability detection, full/delta JSON
decoding and malformed-member refusals, relative token decoding including overflow, empty data,
first-token-on-later-line columns, LF/CRLF/lone-CR/trailing-newline line starts and strict byte
ranges, legend type/modifier checks, ordering/overlap/touching rules, UTF-8/UTF-16/UTF-32 columns
and surrogate-pair/multi-byte boundaries, delta replace/insert/delete/append/empty edits, atomic
fault handling for bad edits, invalid final data and range-validation failures, the JSON receive
pipeline across an edited document, merge ordering in gaps and over/inside lexer spans (including
comment/string splitting), `merge_rows` viewport filtering/clamping/reuse, an exhaustive per-byte
oracle check of single semantic tokens and all non-overlapping touching pairs on two documents,
and `std.Storable` checks for the state and output types.

## Known gaps

- No live request scheduling here: `mods/lsp` needs the semantic-token request/capability support
  described above; this module only decodes, caches, validates and merges results.
- The relative integer format only. Overlapping tokens, multi-line tokens, and clients that
  request `resultId` matching themselves are not supported: overlapping tokens are refused, tokens
  cannot cross a line, and the app must discard replies for the wrong revision. `State` carries
  `resultId` for `previousResultId` and `previous_result_id` decides when to send it, but cannot
  know which previous id the server answered against; the reply ticket/revision check is the
  app's responsibility. Range requests are supported at the data layer (`Range`,
  `validate_range`, `filter_range`); scheduling the request itself still belongs to the app/lsp.
- `merge` and `merge_rows` allocate a local scratch `Vec<highlight.Span>` each call (and `validate`
  allocates line starts and output vectors). The output `Vec<Run>` is caller-owned and reused; for
  the frame path, keep one `Vec<highlight.Span>` in app state and call `merge_rows_scratch`, which
  walks only the visible rows and allocates no scratch per row. `merge` walks all lexer spans, so
  use `merge_rows`/`merge_rows_scratch` in the frame path.
- No theme colors or bold/italic/underline decisions: `Style.Semantic` keeps the legend indices
  `kind` and `mods`, and `tone_of` is only a broad category fallback. Runs are not coalesced.
- LSP `uinteger` caps positions, lengths, kinds and modifier masks at 31 bits; legend modifiers
  beyond the representable mask cannot be set by a valid server token.
- The text is assumed to be valid UTF-8 from the editor buffer. Malformed bytes are skipped
  defensively by the position scan rather than reported as a separate text-encoding fault.
