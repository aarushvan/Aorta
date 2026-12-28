# aorta.workspaceedit

Preview of an LSP workspace edit for symbol rename. It groups server edits by file, validates
their UTF-16 ranges against current text, skips stale revisions, refuses overlaps atomically and
returns the resulting text per file. It draws no UI, reads no files and writes nothing; the app
owns the preview panel and applies the accepted texts through its normal edit path.

## Files

- `workspaceedit.blood` - types and `preview`, `line_starts`, `position_to_byte`,
  `range_to_bytes`, `valid_position`, `Problem.text`.
- `workspaceedit_tests.blood` - in-memory tests for grouping, UTF-16, line endings, stale
  revisions, atomic rejection and overlaps.

## State placement

Everything here is plain owned data with no linear handles, so a `Ready`, `Outcome`, or the list
of `FilePreview`s can be kept in the app's `S` type of `ui.app.Runner.next` (`std.Storable`)
without changes. The module itself keeps no state. Nothing has to live outside `S`.

## Calls the app makes

### On input: when a rename reply arrives

Convert each `aorta.lsp.FileEdit` into one `FileChange`. `aorta.lsp.Spot` has fields `line`
and `col`; for each `t` in `file.edits` with `t.span.start` as `s` and `t.span.end` as `e`:

```blood
FileChange {
    path: file.path
    rev: file.rev                    // Option<u64>; pass the open document revision
    edits: [TextEdit {
        range: Range {
            start: Position { line: s.line, character: s.col }
            end: Position { line: e.line, character: e.col }
        }
        new_text: t.text
    }]
}
```

This assumes the server's negotiated encoding is UTF-16.

Collect the current text of every file the edit names (open buffer text and revision; the app may
also supply disk text with any revision number for closed files) into `Vec<Document>`, then:

```blood
let outcome = aorta.workspaceedit.preview(docs, changes)
match outcome {
    .Preview(ready) => {
        // ready.files: one FilePreview per file, in first-seen path order
        //   .path, .rev, .edits (UTF-8 byte Edit { lo, hi, new_text }), .text, .changed
        // ready.skipped: Vec<Skipped { path, rev }>, one per skipped stale FileChange
    }
    .Rejected(problem) => {
        // Nothing is applied or previewed. Problem.text(problem) gives a status line.
    }
}
```

`preview` never fails and never blocks. The caller may recompute it when the rename popup text
changes or a document revision changes; a new reply simply replaces the held `Outcome`.

### Every frame

No module call is required. Draw the held `Ready` files/edit counts and `skipped` count from
app state, and show `Problem.text(p)` for a `Rejected` outcome. On accept, apply each
`FilePreview.text` as a whole-buffer replacement (or apply its byte `edits`), all files or none.

### On exit

Nothing to close, release or join.

## Behaviour

- **Grouping:** repeated `FileChange` entries for the same exact path are merged into one file,
  in first-seen path order. All edits of a file are sorted by byte start before applying.
- **Stale revisions:** a `FileChange` with `rev = Some(n)` is skipped as a whole when the
  document's `rev` is not `n` or when no document is supplied for that path; it is listed in
  `Ready.skipped`. If the same path also has a current change, only the current change applies.
  `rev = None` is checked against the supplied text as current (and refused as `UnknownFile` if
  no document is supplied). If every change is stale, `.Preview` succeeds with no files.
- **UTF-16 validation:** lines end at LF, CRLF or lone CR (LSP rules). A line past the last line,
  a character past the line's content (including columns inside CR/LF), a column inside a
  surrogate pair (the middle of a 4-byte UTF-8 character) and a reversed range are invalid.
  Valid positions become UTF-8 byte offsets; byte 0 is line 0, character 0.
- **Overlaps:** after sorting, two edits conflict when they strictly overlap
  (`next.lo < prev.hi`) or when both are zero-length inserts at the same point. Touching ranges
  and an insert at the start or end of a replaced range are allowed and ordered naturally.
- **Atomic refusal:** any non-stale edit with an invalid range or overlap, or any path without a
  revision and no `Document`, returns `.Rejected` and no preview; valid files from the same
  workspace edit are not returned. `Problem` is `UnknownFile { path }`, `BadRange { path, edit }`
  (input edit index within the file's merged edits, or original order for a single change) or
  `Overlap { path, first, second }` (merged input indices within the file, ordered by
  `(lo, hi, ix)` text order).
- **No-ops:** edits are kept in `FilePreview.edits`; `changed` is true only when the resulting
  text differs from the current text.

## Tests

```powershell
tools\hb.ps1 -Lane workspaceedit test mods/workspaceedit --engine native
```

Real output:

```text
ok listed=0 picked=8 executed=8 passed=8 failed=0 skipped=0 refused=0
```

Covered: repeated per-file changes grouped and sorted; UTF-16 surrogate pairs, BMP non-ASCII,
emoji rename and rejection inside a pair; LF/CRLF/lone CR and trailing empty line; stale whole
changes skipped while current files apply, stale and current entries for one path, all-stale;
invalid line/character/reversed ranges and atomic refusal across files; strict/nested overlaps,
same-point inserts, insert inside a replacement, touching ranges and inserts at replacement
edges, overlap hidden by input order; unknown file; no-op edit.

## Known gaps

- No file I/O, save, undo history, version bumping or UI. The app must supply current documents
  and apply the returned texts; applying several files is the app's responsibility (all or none).
- Only UTF-16 positions are accepted. UTF-8/UTF-32 servers need conversion before calling.
- Stale is only detected from the revision number carried by the change. A `rev = None` change
  against text that moved is caught only if its range falls out of bounds; otherwise it applies
  to whatever is at those offsets.
- Overlap is checked within one file only; paths are matched byte-exact, so differently spelled
  paths to the same file are treated as different files.
- No JSON decoding of `WorkspaceEdit`; the app or `aorta.lsp` supplies `FileChange` values.
