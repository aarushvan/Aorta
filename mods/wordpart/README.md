# aorta.wordpart

Subword movement and deletion for Aorta: Ctrl+Left / Ctrl+Right step through camelCase and
snake_case parts, and Ctrl+Backspace / Ctrl+Delete remove one part at a time. Pure Blood over a
UTF-8 `str` and byte offsets; the app applies the returned caret or edit.

## What works

- **Segmentation** (`parts`, `part_count`, `boundaries`): a word run is a maximal run of ASCII
  letters/digits and non-separator non-ASCII scalars. ASCII whitespace, `_`, `-` and punctuation
  are separators; non-ASCII whitespace, general punctuation, arrows/math/technical symbols, CJK
  symbols and emoji are separators too. Separators are not parts.
- **camelCase**: an uppercase ASCII letter after a non-uppercase scalar starts a part:
  `camelCase` -> `camel | Case`, `fooBarBaz` -> `foo | Bar | Baz`, `v2API` -> `v2 | API`.
- **snake_case and kebab-case**: separators split parts and are dropped:
  `snake_case` -> `snake | case`, `SCREAMING_SNAKE_CASE` -> `SCREAMING | SNAKE | CASE`,
  `foo_bar-baz` -> `foo | bar | baz`, `__snake__case__` -> `snake | case`.
- **Acronyms**: inside an uppercase run, the last uppercase before a lowercase run starts a
  part: `HTTPServer` -> `HTTP | Server`, `XMLHttpRequest` -> `XML | Http | Request`,
  `parseHTMLDocument` -> `parse | HTML | Document`, `getURLForID` -> `get | URL | For | ID`,
  `IOError` -> `IO | Error`, `XPath` -> `X | Path`, `iOS` -> `i | OS`, `OAuth2Token` ->
  `O | Auth2 | Token`. A plural suffix `s` or `es` stays on the acronym part: `IDs`, `APIs`,
  `URLs`, `URLsList` -> `URLs | List`, `BOXes`, `BOXesAre` -> `BOXes | Are`; a real following
  word still splits (`HTTPServers` -> `HTTP | Servers`). `HTTPServer` and `HTTP_SERVER` both
  split as `HTTP` then `Server`/`SERVER`.
- **Digits** stay attached to the part they follow and split only before a following uppercase
  ASCII letter: `version2Update` -> `version2 | Update`, `HTML5Parser` -> `HTML5 | Parser`,
  `sha256WithRSA` -> `sha256 | With | RSA`, `base64Decode` -> `base64 | Decode`,
  `html5Parser` -> `html5 | Parser`, `HTTP2Server` -> `HTTP2 | Server`, `foo2Bar` ->
  `foo2 | Bar`, `foo2bar` -> `foo2bar`, `2Fast` -> `2 | Fast`, `A1B` -> `A1 | B`, `v2` ->
  `v2`, `42` -> `42`.
- **Offsets** (`clamp_offset`, `bounds`): all offsets are UTF-8 byte offsets clamped to
  `0..text.len()` and floored to an extended grapheme boundary, so a move or delete never lands
  inside a scalar, a combining sequence or an emoji. `bounds(text, anchor, caret)` returns a
  normalized forward `(lo, hi)` pair. Non-ASCII bytes are never split or altered.
- **Movement** (`left`/`move_left`/`prev`, `right`/`move_right`/`next`): `left(text, caret)`
  returns the start of the last part whose start is strictly before the snapped caret, or `0`.
  `right(text, caret)` returns the end of the first part whose end is strictly after the snapped
  caret, or `text.len()`. From the middle or end of a part, `left` goes to that part's start;
  from the start or middle, `right` goes to that part's end. Separators between parts are
  skipped. Examples on `fooBarBaz` (len 9): right from `0, 3, 6` gives `3, 6, 9`; left from
  `9, 6, 3` gives `6, 3, 0`. On `snake_case` (len 10): right from `0, 5` gives `5, 10`; left
  from `10, 6` gives `6, 0`. Text with no parts moves to the text edge (`right` to `len`,
  `left` to `0`); empty text always returns `0`.
- **Deletion spans** (`backspace_span`, `delete_span`): `backspace_span(text, at)` is
  `[left(text, at), snapped_at)` - one previous part plus separators between it and the caret.
  `delete_span(text, at)` is `[snapped_at, right(text, at))` - one next part plus separators
  between the caret and that part. On `snake_case`: backspace at `10` removes `6..10` (`case`),
  backspace at `6` removes `0..6` (`snake_`); delete at `0` removes `0..5` (`snake`), delete at
  `5` removes `5..10` (`_case`). On `"foo bar"`: backspace at `7` removes `4..7` (`bar`),
  backspace at `4` removes `0..4` (`foo `), delete at `0` removes `0..3` (`foo`), delete at `3`
  removes `3..7` (` bar`). Inside a part, partial parts are removed (backspace at `4` in
  `fooBarBaz` removes `3..4`, delete at `4` removes `4..6`).
- **Deletion commands** (`erase_left`/`delete_left`, `erase_right`/`delete_right`): a non-empty
  selection is removed as a whole and the caret collapses at its normalized start, in either
  direction and with out-of-range offsets clamped. If both selection ends floor to the same
  grapheme boundary the result is a no-op at that boundary, not a word deletion. With a
  collapsed caret the command deletes `backspace_span` / `delete_span`. The returned `Edit` has
  `text` (whole new text), `caret` (collapsed position in the new text) and `span` (removed
  half-open byte range in the old text; empty on a no-op). `apply_backspace(text, at)` and
  `apply_delete(text, at)` are the single-caret forms.
- **No-ops**: at the start of the text `erase_left`/`apply_backspace` returns an owned copy of
  the text with caret `0` and an empty span; at or past the end `erase_right`/`apply_delete`
  returns an owned copy with caret `text.len()` and an empty span. Text outside the removed span
  is copied byte for byte.
- **State**: the module is stateless and deterministic. `Span` and `Edit` are plain owned values
  (`std.Storable`); `Span` is `Copy`. There are no handles, caches, tasks, views, files, clocks
  or globals, so nothing has to live outside the `S` type of `ui.app.Runner.next` and nothing
  must live outside it.

## Test command and output

From `Aorta`:

```
tools\hb.ps1 -Lane wordpart check mods/wordpart
ok: check

tools\hb.ps1 -Lane wordpart test mods/wordpart --engine native
ok listed=0 picked=22 executed=22 passed=22 failed=0 skipped=0 refused=0
```

The 22 tests cover: camelCase/snake_case/kebab-case/separator parts; acronym runs; plural
acronym suffixes and following words; digits attached to the preceding part (version, HTML5,
sha256, v2API, foo2Bar, 2Fast, A1B, A1B2C3); non-ASCII letters, combining marks, emoji and
typographic separators; `parts`/`part_count`/`boundaries`/`Span` agreement; movement across
camel, snake, kebab, separators, leading/trailing separators, empty and separator-only text and
aliases; acronym, plural and digit movement; grapheme snapping in movement; backspace/delete
spans for camel, snake, kebab, separators, acronyms, plurals and digits; clamping and snapping
of deletion spans; repeated `erase_left` and `erase_right`/`apply_*` chains; selection deletion
in both directions, out-of-range and multi-byte selections; an exhaustive raw-offset invariant
sweep over eleven fixtures (movement and deletion stay on part edges, spans equal the movement
results, and applied edits agree); `std.Storable` copies; parity between the ASCII byte-index fast path and a `next_grapheme` reference over mixed ASCII/Unicode/CRLF/emoji fixtures; and a 1 MiB ASCII identifier perf check.

## Known gaps

- Not wired into `app/`; see the calls and wiring below. `app/edit.blood` currently still calls
  `aorta.word_left`/`word_right` and `Buffer.erase` for word deletion.
- Only ASCII `A`..`Z`/`a`..`z` case transitions are recognized. Non-ASCII letters are copied
  through as word scalars, but non-ASCII uppercase does not create a case boundary
  (`Éclair` stays one part; `ÉCLAIR` stays one part).
- Digits are not standalone parts: `HTML5Parser` is `HTML5 | Parser`, not `HTML | 5 | Parser`,
  and `sha256` is one part. Digits split from the previous part only when followed by an ASCII
  uppercase letter.
- Non-ASCII separator detection is a fixed subset of scalar ranges (whitespace, general
  punctuation, arrows/math/technical/misc symbols, CJK symbols, emoji); other Unicode
  separators and symbols join the surrounding word. Apostrophes are separators, so `don't`
  splits as `don | t`.
- Acronym handling is rule-based, not dictionary-based: the only protected suffix is `s`/`es`
  (`IDs`, `BOXes`), and single leading capitals before mixed-case words split (`XPath` ->
  `X | Path`, `OAuth2Token` -> `O | Auth2 | Token`). This matches `aorta.casechange.words`.
- Separators are skipped by movement and removed together with the adjacent part by deletion;
  there is no whitespace heuristic (Ctrl+Backspace in a run of spaces may delete the spaces
  plus the preceding part) and no stop on a separator itself.
- Single caret only: no multi-cursor deletion, no selection-extension helper (the app keeps its
  anchor and assigns the returned caret for Shift+Ctrl+arrows), no undo grouping, no rendering
  or keybinding parsing.
- Deletion builds the whole new text as an owned `str` on each call; the removed `span` lets the
  app make a minimal buffer replacement instead if it prefers.
- The backward plural suffix exception is lexical: a mixed-case word that happens to have a
  one-letter `s` or two-letter `es` lowercase run after uppercase letters is treated as an
  acronym (`ONEs` stays whole).

## API

```blood
namespace aorta.wordpart

@derive(Copy, Eq, Show) pub struct Span { pub start: u64, pub end: u64 }
@derive(Eq) pub struct Edit { pub text: str, pub caret: u64, pub span: Span }

pub fn Span.len(s: Span) -> u64
pub fn Span.is_empty(s: Span) -> bool

pub fn parts(text: str) -> Vec<Span>
pub fn part_count(text: str) -> u64
pub fn boundaries(text: str) -> Vec<u64>

pub fn clamp_offset(text: str, at: u64) -> u64
pub fn bounds(text: str, anchor: u64, caret: u64) -> (u64, u64)

pub fn left(text: str, caret: u64) -> u64
pub fn right(text: str, caret: u64) -> u64
pub fn move_left(text: str, caret: u64) -> u64
pub fn move_right(text: str, caret: u64) -> u64
pub fn prev(text: str, caret: u64) -> u64
pub fn next(text: str, caret: u64) -> u64

pub fn backspace_span(text: str, at: u64) -> Span
pub fn delete_span(text: str, at: u64) -> Span

pub fn erase_left(text: str, anchor: u64, caret: u64) -> Edit
pub fn erase_right(text: str, anchor: u64, caret: u64) -> Edit
pub fn delete_left(text: str, anchor: u64, caret: u64) -> Edit
pub fn delete_right(text: str, anchor: u64, caret: u64) -> Edit
pub fn apply_backspace(text: str, at: u64) -> Edit
pub fn apply_delete(text: str, at: u64) -> Edit
```

### Calls the app makes

- **Startup**: none. The module is stateless and exposes only plain functions.
- **Each frame**: none; there is no state to poll or rebuild. `parts(text)` and `boundaries(text)`
  can be called for highlighting or tests when needed.
- **On input**:
  - Ctrl+Left / Ctrl+Right with a collapsed caret:
    ```blood
    let to = aorta.wordpart.left(text, b.caret)   // or right(text, b.caret)
    b.move_to(to, extend)                            // extend keeps the anchor; plain moves collapse
    ```
    The app handles a non-empty selection when `extend` is false (collapse to its edge before
    calling, as `Buffer.sideways` already does for whole-word movement). For Shift+Ctrl+arrows
    pass the same anchor and the new caret to `b.move_to(to, true)`.
  - Ctrl+Backspace / Ctrl+Delete with a collapsed caret, using spans (best for minimal edits):
    ```blood
    let s = aorta.wordpart.backspace_span(text, b.caret)  // or delete_span
    if !s.is_empty() { let _ = b.replace(s.start, s.end, "") }
    ```
    `apply_backspace(text, at)` / `apply_delete(text, at)` return the same deletion as an
    `Edit { text, caret, span }` if the app prefers to commit the whole text.
  - Ctrl+Backspace / Ctrl+Delete when a selection may exist, or as one complete command:
    ```blood
    let e = aorta.wordpart.erase_left(text, b.anchor, b.caret)  // or erase_right/delete_left/delete_right
    if !e.span.is_empty() {
        // Option A: commit e.text as one undo step and set anchor = caret = e.caret.
        // Option B: delete e.span in the current buffer, then set anchor = caret = e.caret.
    }
    ```
    `e.span` is the removed range in the old text; `e.caret` is the collapsed caret in the new
    text; when `e.span.is_empty()`, the command was a no-op and the selection/caret is unchanged
    (clamped and floored to a grapheme boundary).
- **On exit**: none. Nothing is held outside `S`; there is no cleanup call.

### Wiring changes needed outside this folder (not made here)

- Add `Dep { name: "aorta.wordpart" }` to `app/package.blood` (the package is pure and needs
  no capabilities). `workspace.blood` already includes `mods/*`.
- Register the movement/deletion commands and keybindings in the app. In `app/edit.blood`,
  `Buffer.sideways` can call `aorta.wordpart.left`/`right` instead of
  `aorta.word_left`/`word_right` when the subword motion is selected, and `Buffer.erase` can
  use `backspace_span`/`delete_span` (or `erase_left`/`erase_right`) when its `word` flag is the
  subword variant. No other module, `core/`, `pkg/`, `std/` or `workspace.blood` change is
  needed.
