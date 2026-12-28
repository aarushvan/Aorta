# editorcore

The editor's text model, ported from VS Code 1.151.0 (MIT, see `THIRD-PARTY-NOTICES.md`). Each app
buffer holds one (`app/buffer.blood`), with `verbatim: true` so mixed line endings and a BOM are
saved as they were read, and with a bounded undo history.

## Calls

```blood
let m = TextModel.new(move text)                  // strips the BOM, settles one line ending
let done = m.push_edit_operations(cursors, move edits)   // one undo step's edits
m.push_stack_element()                            // end the undo step
m.undo()  m.redo()
m.alternative_version_id() != saved_id            // dirty, with no second copy of the text
m.add_decoration(range, move options, owner)      // moves with later edits
find_matches(m, params, m.full_model_range(), false, 999)
wrap_line(wrap_config(80), line, injected)        // row breaks; .None is one row
OnEnterSupport.new(default_enter_brackets(), move rules).on_enter(.Full, previous, before, after)
let store = LineTokenStore.new(0)  store.accept_changes(result)   // tokens follow edits
let words = WordIndex.new(rows)  words.splice(row, old, new)  words.pump(m.rope, bytes)
let tree = IntervalTree.new()  tree.add(a, b, node)  tree.accept_replace(at, len, new_len, false)
```

`TextModel.apply_edits` changes the text without recording undo.

## Differences from upstream

- Columns and offsets count UTF-8 bytes, not UTF-16 units. ASCII is identical.
- No change events: `apply_edits` returns what changed.
- Decorations live in `intervaltree.blood`, upstream's interval tree, so an edit visits only the marks
  it touches. The app's breakpoints and bookmarks are decorations (`app/marks.blood`).
- `wordindex.blood` (words for word based suggestions) uses the default word definition only and
  skips lines over 100,000 bytes, words over 256 bytes and texts over 50 MB; it keeps at most
  100,000 distinct words per text. The app side is `app/words.blood`.
- No right-to-left or non-ASCII flags.
- Search case folding assumes a needle with non-ASCII letters has case; lookaround and
  back-references fall back to the PCRE engine.
- Enter rules see the raw line; upstream first blanks brackets inside strings and comments.
- `autoindent.blood` sees raw lines (no blanking of brackets in strings) and one language per model.
  The app does not call it yet.
- Only the contiguous token store is ported, not the sparse (semantic) one.

## Test and time

```powershell
tools\hb.ps1 -Lane editorcore -Mods rope test mods/editorcore --engine native
tools\hb.ps1 -Lane editorcore -Mods rope build aorta.editorcore.bench.main -o .blood/ecbench.exe
```
