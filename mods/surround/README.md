# aorta.surround

Wrap a selection with quotes, brackets or HTML/XML-style tags, and unwrap or change an existing
surround. Pure text and byte-offset logic; the app applies the returned text and selection.

## What works

- **Pairs**: single quote, double quote, backtick, `()`, `[]`, `{}` and `<>` (`Pair`, `all_pairs()`,
  `wrap_pair`, `change_pair`). Custom open/close strings also work through `wrap`/`change`
  (for example `"/*"`, `"*/"`).
- **Tags**: `Tag.new(name, attrs)` builds `<name attrs>` / `</name>`; `wrap_tag`, `change_tag`.
  Attributes are trimmed and joined after one space; an empty attrs string gives `<name>`.
  Tags with quoted attributes containing `>`, nested same-name tags, and namespaced names
  (`x:tag`) are parsed correctly.
- **Selections**: byte offsets are clamped to `0..text.len()` and floored to UTF-8 character
  boundaries; reversed `anchor`/`caret` inputs are normalized forward. Returned offsets are
  always forward (`anchor <= caret`).
- **Non-empty selection**: the pair goes around the selected text and the returned selection
  covers the original selected text inside the pair (`anchor` at content start, `caret` at
  content end). Multiline selections wrap as-is; nothing is re-indented or aligned.
- **Empty selection**: inserts `open + close` and places the caret between them
  (`anchor == caret == lo + open.len()`). For a tag, the caret sits between `<tag ...>` and
  `</tag>`. An empty `open` and `close` is a no-op (`changed == false`).
- **Unwrap with a non-empty selection**: removes delimiters immediately outside the selection
  (`(hi)` selected as `hi` -> `hi`) or delimiters that delimit the selection itself
  (`(hi)` selected whole -> `hi`); the returned selection covers the content. If delimiters are
  not adjacent to or delimiting the selection, the text is unchanged.
- **Unwrap at a caret (empty selection)**: removes the innermost enclosing pair or tag. Quotes
  and brackets scan outward (brackets are nesting-aware; escaped quotes are skipped), tags are
  matched by name with nesting. The caret stays on the same content offset.
- **Angle brackets**: `<...>` is only treated as a pair at a caret when the inner text does not
  start or end with whitespace, so `a < b c > d` comparisons are not unwrapped while generics
  such as `Vec<u64>` are.
- **Change**: replaces an existing surround (pair or tag) with a new pair or tag while keeping
  the selection or caret on the same content; offsets are remapped through both delimiter
  lengths. With no existing surround it falls back to `wrap`. Changing to identical delimiters
  reports `changed == false`.
- **State**: `State` remembers the last delimiters (`remember`, `remember_pair`,
  `remember_tag`) for `State.repeat`.
- **Storable**: `State`, `Done`, `Tag` and `Pair` are plain owned data and work inside the `S`
  type of `ui.app.Runner.next` (`std.Storable`); the tests check the bounds at compile time.
  Nothing is linear and nothing needs to live outside `S` — there are no handles, views,
  closures, OS resources or files. `State` is optional; the app can also call the stateless
  functions directly. All functions are deterministic; no files, network, clock or globals.

## Test command and output

```
Aorta\tools\hb.ps1 -Lane surround check mods/surround
ok: check

Aorta\tools\hb.ps1 -Lane surround test mods/surround --engine native
ok listed=0 picked=15 executed=15 passed=15 failed=0 skipped=0 refused=0
```

Tests cover: `std.Storable` bounds; every delimiter; empty selection at start, middle, end and
empty text; multiline selection and multiline tags; wrapping inside existing text; reversed and
out-of-range offsets; multi-byte characters and non-boundary offsets; custom delimiters; tag
attributes and default attrs; unwrap by selection outside/inside and unchanged cases; unwrap at
caret for every pair kind, nested brackets, nested and attributed tags, namespaced tags, escaped
quotes and multiline quotes; unmatched tags; angle comparison vs generics; change for pair/tag
both ways and fallback wrap; state remember/repeat and independence of clones; and a
wrap -> change -> unwrap round trip on a multiline selection.

## Known gaps

- No UI view, keybinding, menu or input handler is included; the module is not wired into
  `app/`. The app maps keys to the calls below and applies the returned text.
- "Change" is a two-call flow: the app supplies the new delimiters/tag (for example from a
  palette or prompt). There is no interactive surround picker or cycling of delimiter types.
- Quotes are matched by nearest unescaped quote on each side; apostrophes in prose (for example
  `don't`) can be mistaken for a quote surround at a caret. No language-aware string parsing.
- HTML comments, doctypes, processing instructions, CDATA and self-closing tags are not
  surrounds; self-closing tags are skipped, so `<br/>x` has no tag surround.
- Unwrap with a non-empty selection does not search farther outward: delimiters must touch the
  selection or delimit it. Only an empty caret scans enclosing delimiters.
- Wrapping does not re-indent or add newlines for multiline selections, and does not escape
  delimiters already present in the selected text.
- `Done.text` is the whole new text; the app decides how to turn that into a document edit
  (and should preserve undo grouping as it sees fit).

## API (`namespace aorta.surround`)

Types:

- `@derive(Copy, Eq, Show) pub enum Pair { Single, Double, Backtick, Paren, Bracket, Brace, Angle }`
- `@derive(Eq) pub struct Tag { pub name: str, pub attrs: str = "" }`
- `@derive(Eq) pub struct Done { pub text: str, pub anchor: u64, pub caret: u64, pub changed: bool }`
- `pub struct State { pub open: str = "(", pub close: str = ")" }`

Functions:

| Call | Returns | Meaning |
|---|---|---|
| `Pair.open(p)` / `Pair.close(p)` | `str` | Delimiters of `p`. |
| `all_pairs()` | `[Pair; 7]` | Every built-in pair in menu order. |
| `Tag.new(name, attrs)` | `Tag` | Trimmed name and attributes. |
| `Tag.open(t)` / `Tag.close(t)` | `str` | `<name attrs>` / `</name>`. |
| `State.new()` | `State` | Defaults to parentheses. |
| `State.remember(mut s, open, close)` | `()` | Remember custom delimiters. |
| `State.remember_pair(mut s, p)` | `()` | Remember a built-in pair. |
| `State.remember_tag(mut s, t)` | `()` | Remember a tag. |
| `State.repeat(s, text, anchor, caret)` | `Done` | Wrap with remembered delimiters. |
| `clamp_offset(text, at)` | `u64` | Clamp and floor to a UTF-8 boundary. |
| `bounds(text, anchor, caret)` | `(u64, u64)` | Normalized forward selection. |
| `wrap(text, anchor, caret, open, close)` | `Done` | Wrap selection with custom delimiters. |
| `wrap_pair(text, anchor, caret, p)` | `Done` | Wrap with `Pair`. |
| `wrap_tag(text, anchor, caret, t)` | `Done` | Wrap with `Tag`. |
| `unwrap(text, anchor, caret)` | `Done` | Remove surrounding pair/tag if found. |
| `change(text, anchor, caret, open, close)` | `Done` | Change existing surround, or wrap if none. |
| `change_pair(text, anchor, caret, p)` | `Done` | Change to `Pair`. |
| `change_tag(text, anchor, caret, t)` | `Done` | Change to `Tag`. |

## App integration calls

No module state is required for one-shot wrapping. Optionally put
`surround: aorta.surround.State` in the app's `S` (`std.Storable`) with `State.new()`;
everything else is passed in and returned as `Done` (`std.Storable` as well). Nothing linear
must live outside `S`.

- **On input** (for example a "Wrap selection" key or palette command), with the open buffer's
  text `text`, and `(lo, hi) = buf.sel()` (forward byte offsets from `Buffer.sel`):

  ```blood
  // Pick the call for the command; each returns a Done.
  let d = aorta.surround.wrap_pair(text, lo, hi, .Double)      // quotes/brackets
  let e = aorta.surround.wrap_tag(text, lo, hi, aorta.surround.Tag.new("div", "class=\"box\""))
  let f = aorta.surround.change_pair(text, lo, hi, .Brace)    // change, or wrap if none
  let g = aorta.surround.unwrap(text, lo, hi)                 // unwrap; empty selection = caret
  // If using State (s.surround is the app state field):
  s.surround.remember_pair(.Paren)
  let h = aorta.surround.State.repeat(s.surround, text, lo, hi)
  ```

  If `d.changed`, replace the buffer text with `d.text` (through the buffer/document edit path
  so undo and dirty tracking still work), then set `buf.anchor = d.anchor` and
  `buf.caret = d.caret`. Reindex/caches happen through the app's normal edit path. If
  `!d.changed`, leave the buffer untouched (the returned selection is the normalized input).

- **Each frame**: no calls. Rendering and keybinding registration are app-owned; nothing in this
  module needs polling, timers or background work.
- **On exit**: no calls; there is nothing to release. All values are ordinary owned data and are
  dropped with `S`.

App-side changes needed (not done here): add `aorta.surround` to the app package deps, add the
key/palette commands, and route `Done` through the existing buffer edit and selection update
path. No changes to `core/`, `pkg/`, `std/` or other mods are required.
ed.
