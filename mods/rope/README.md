# `aorta.rope`

Chunked UTF-8 text rope for large files in Aorta. Chunks target 8 KiB and never exceed 16 KiB,
so a splice copies only the chunks touching the edit (plus the inserted/deleted bytes) and never
flattens the file. Root byte and newline counts are cached; line lookup binary-searches the chunk
prefix sums and range reads copy only the bytes requested.

`package.blood` keeps `deps: [Dep { name: "ui.doc" }]`. `replace_clusters` calls
`ui.doc.boundary`; the rope's `Delta` mirrors `ui.doc.EditDelta` because that struct's fields are
private to `ui.doc`.

## State and placement

All state lives in one `Rope` value (`chunks`, cached `bytes`/`newlines`, `rev`, `saved_rev`, undo/redo
stacks, group pending changes). It has no linear handles, FFI, tasks, sockets or file descriptors and
no hidden globals, so the app can keep it directly inside the `S` type of `ui.app.Runner.next`
(`std.Storable`) or in a per-buffer record. It never touches the filesystem; the app decides when to
load/save. A `Snapshot` is an owned independent copy at one revision (copying a snapshot costs
O(bytes); it is not a shared/persistent view). History entries retain copies of inserted and removed
text bounded by `Limits.bytes`.

## Calls

Construction and edits (all edits are byte-exact on UTF-8 scalar boundaries; invalid/reversed/
out-of-bounds offsets, offsets inside a code point, and byte-identical no-ops return `.None` without
changing revision or history):

```blood
let rope = Rope.new(move file_text)          // caches byte/newline counts, rev 0, clean
let rope = Rope.empty()
let d = rope.replace(at, end, text)          // Option<Delta>
let d = rope.insert(at, text)                // Option<Delta>
let d = rope.delete(at, end)                 // Option<Delta>
let d = rope.apply(base_rev, at, end, text)  // Option<Delta>, refuses stale base_rev
let d = rope.replace_clusters(at, end, text) // snaps with ui.doc.boundary (flattens once; not hot path)
```

`Delta { at, deleted_len, inserted_len, rev }`; `rev` increments once per applied splice.

Reads (no whole-file copy):

```blood
rope.len() -> u64
rope.line_count() -> u64                 // cached newlines + 1
rope.newline_count() -> u64
rope.byte_at(at) -> Option<u8>
rope.is_boundary(at) -> bool
rope.slice(start, end) -> Option<str>    // invalid range or non-boundary -> None
rope.push_range(start, end, mut out) -> bool
rope.line_of(offset) -> u64
rope.line_start(line) -> Option<u64>
rope.line_span(line) -> Option<LineSpan>      // content, strips \n and preceding \r of CRLF
rope.line_full_span(line) -> Option<LineSpan> // includes terminator
rope.line_text(line) -> Option<str>
rope.to_str() -> str                     // O(bytes) flatten
rope.push_text(mut out)                  // append flatten to a str builder
```

History, groups, dirty/saved tracking, snapshots:

```blood
rope.begin_group()                       // group following splices into one undo entry
rope.end_group() -> bool                 // true if a non-empty group closed
rope.undo() -> Option<Delta>             // one splice or whole group (returns last step delta)
rope.redo() -> Option<Delta>
rope.undo_len(); rope.redo_len(); rope.clear_history(); rope.grouping()
rope.set_limits(Limits { edits: 128, bytes: 4_194_304 }) // default Limits
rope.rev(); rope.saved_rev(); rope.is_dirty(); rope.mark_saved()
let snap = rope.snapshot()               // Snapshot { rev, bytes, newlines, text }
let d = rope.restore(snap)               // Option<Delta>, undoable whole-document splice
rope.last_delta() -> Option<Delta>
rope.chunk_count() -> u64
```

## App integration (per frame / input / exit)

- Load: read file as `str`, `Rope.new(move text)`, then `ui.doc.Document.new(rope.to_str(), limit)`
  if the app also drives `ui.doc`.
- Input: snap caret/selection offsets with `ui.doc.boundary` (or call `replace_clusters` for rare
  edits), then `rope.replace(at, end, typed_text)`; mirror the same splice into `ui.doc.Document`
  through its own `apply`. There is no per-frame work required by the rope: the app calls only
  `rope.len()`, `rope.line_span(line)` / `rope.slice(...)` for visible lines, and `rope.is_dirty()`
  for the tab marker when state changes.
- Undo/redo: map the editor's command to `rope.undo()` / `rope.redo()`; use `begin_group` /
  `end_group` around multi-caret or multi-line operations.
- Save: write `rope.to_str()` (or chunk stream) and call `rope.mark_saved()` on success.
  Revisions are monotonic, so undoing back to the saved revision still reports dirty until the
  saved content is written and `mark_saved()` is called again.
- Exit: drop `Rope`; no close call or background process exists. Snapshots are plain values.

## Tests and measured behaviour

`tools\hb.ps1 -Lane rope check mods/rope` and
`tools\hb.ps1 -Lane rope test mods/rope --engine native`.

The suite covers seeded differential edits against a reference `str` model (240 steps x 8 seeds,
LF/CRLF/Unicode/graphemes, empty edits, whole-document replacements, >8 KiB insertions), CRLF and
UTF-8 boundary rejection, line spans vs a reference scan, grouped/nested undo/redo, history count
and byte caps, snapshots/restore, `ui.doc.boundary` cluster snapping, a 1 MiB+ single line, and a
1 MiB+ 8192-line file with 80 random edits and 200 undo/redo checks. The performance-report test
prints native debug-build timings for a 1,064,960-byte / 16,385-line rope on the build machine:
construction < 1 ms, 2,000 random 1-2 byte splices ~4 ms, 5,000 random `line_span` lookups ~10 ms
(binary search + one chunk scan), snapshot < 1 ms, undoing all 2,000 splices ~2 ms. Re-run with
`-k "performance report" --show-output` to measure locally; these are observations, not assertions.
