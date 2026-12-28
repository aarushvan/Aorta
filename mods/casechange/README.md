# aorta.casechange

Case conversion commands for identifiers and selections: `camel`, `snake`, `kebab`, `pascal`
and `title` (camelCase, snake_case, kebab-case, PascalCase and Title Case). Pure text and
byte-offset logic; the app applies the returned text and selection.

## What works

- **Commands**: `Style.Camel`, `Style.Snake`, `Style.Kebab`, `Style.Pascal`, `Style.Title`.
  `commands()` lists them in palette order; `Style.command(s)` gives the palette name
  (`"camel"`, `"snake"`, `"kebab"`, `"pascal"`, `"title"`) and `Style.from_command(name)`
  maps a name back (unknown names return `.None`). The five convenience functions `camel`,
  `snake`, `kebab`, `pascal`, `title` and the generic `convert(text, style)` work on any text.
- **Styles**: camel lowercases the first word and capitalizes the rest with no separator;
  snake and kebab lowercase every word and join with `_` or `-`; Pascal capitalizes every
  word with no separator; title capitalizes every word and joins with one space. Every word
  is normalized, so acronyms become `Http` in Pascal/title and are fully lowercased in the
  other styles: `HTTPServer` -> `httpServer`, `http_server`, `http-server`, `HttpServer`,
  `Http Server`.
- **Word splitting** (`words`, `word_count`): ASCII letters and digits and non-ASCII bytes
  form tokens; every other ASCII byte (`_`, `-`, whitespace, punctuation) separates words and
  is dropped. Case boundaries split words, with acronym runs kept together:
  `XMLHttpRequest` -> `XML | Http | Request`, `parseHTMLDocument` -> `parse | HTML |
  Document`, `getURLForID` -> `get | URL | For | ID`, `IOError` -> `IO | Error`,
  `userID` -> `user | ID`. A plural suffix `s` or `es` stays on the acronym word: `IDs`,
  `APIs`, `URLsList` -> `URLs | List`, `BOXes`. Digits stay attached to their word:
  `html5Parser` -> `html5 | Parser`, `sha256WithRSA` -> `sha256 | With | RSA`,
  `version2Update` -> `version2 | Update`. A single leading capital before a mixed-case word
  is its own word: `XPath` -> `X | Path`, `OAuth2Token` -> `O | Auth2 | Token`.
- **Same words, any input spelling**: `HTTPServer`, `http_server`, `http-server`,
  `http server`, `httpServer` and `HttpServer` all convert to the same five outputs.
- **Selection editing** (`apply`): a non-empty selection is converted as a whole; the returned
  selection covers the converted text, so repeated commands chain (`HTTPServer` -> snake ->
  Pascal selects `http_server` then `HttpServer`). An empty selection converts the identifier
  token around the caret (ASCII letters, digits, `_`, `-`, non-ASCII bytes; `word_range`). A
  caret right after a token uses that token, a caret inside whitespace or on a separator uses
  the token it touches, and between two separators it is a no-op. Reversed and out-of-range
  offsets clamp and floor to UTF-8 boundaries via `bounds`/`clamp_offset`; returned offsets
  are always forward (`anchor <= caret`).
- **No-ops**: when the text would not change (already in that style, no words, only
  separators, or no token at an empty caret) `Done.changed` is false, `Done.text` is a clone
  of the input and the normalized input selection is returned unchanged. Text outside the
  converted range is copied byte for byte.
- **Non-ASCII**: only ASCII `A`..`Z` change case. Non-ASCII bytes are never altered, dropped
  or split: `caféBar` -> snake `café_bar`, pascal `CaféBar`; text with no ASCII letters keeps
  its bytes (`naïve` stays `naïve`).
- **State**: the module is stateless and deterministic. `Style`, `Span` and `Done` are plain
  `Copy`/owned data and work inside the `S` type of `ui.app.Runner.next` (`std.Storable`,
  covered by a test). Nothing is linear; nothing needs to live outside `S`. No views,
  handles, files, clock, globals or processes are used.

## Test command and output

From `Aorta`:

```
tools\hb.ps1 -Lane casechange check mods/casechange
ok: check

tools\hb.ps1 -Lane casechange test mods/casechange --engine native
ok listed=0 picked=19 executed=19 passed=19 failed=0 skipped=0 refused=0
```

Tests cover: command names and palette lookup; every acronym boundary (`HTTPServer`,
`XMLHttpRequest`, `parseHTMLDocument`, `userID`, `getURLForID`, `IOError`, `HTML5Parser`,
`sha256WithRSA`, `XPath`, `OAuth2Token`, `iOS`); plural acronym suffixes with following words;
separators, digits, empty and separator-only text; every input spelling producing the same
five outputs; all five styles for acronym, plural, digit and mixed identifiers; punctuation
dropping; non-ASCII preservation and UTF-8 boundary clamping; `word_range` at start, middle,
end, whitespace, separator and past the end; selection conversion, chaining, reversed and
out-of-range offsets, empty-caret conversion, no-op selection preservation, multi-byte text,
and `std.Storable` state; plus large-input single-pass conversion parity and native timing regression tests.

## Known gaps

- No UI view, keybinding, palette entry or `app/` wiring is included; the app maps its
  commands and keys to `apply` and replaces the buffer text. See wiring below.
- Only ASCII case is mapped. A non-ASCII uppercase letter followed by an ASCII uppercase
  letter can be split as a boundary (`ÉCLAIR` -> `É | CLAIR`), and non-ASCII separators such
  as an em dash are treated as word bytes, not separators; only ASCII separators split.
- Acronym handling is rule-based, not dictionary-based. A single leading capital before a
  mixed-case word splits (`OAuth` -> `o_auth`, `XPath` -> `x_path`), and `iOS` in camel
  becomes `iOs` because camel lowercases all but the first letter of later words. `IDs` and
  `BOXes` are kept whole only through the `s`/`es` plural rule.
- All separators and punctuation are dropped, so converting prose also removes punctuation
  (`hello, world!` -> title `Hello World`); quotes, apostrophes (`don't` -> `Don T`) and
  decimals are not preserved. Title Case has no small-word or sentence rules; every word is
  capitalized.
- A selection that cuts through a token converts only the selected part of it (the selection
  is the unit for non-empty ranges); an anchor inside a multi-byte character floors to that
  character's start before this is decided.
- No locale collation, no Unicode normalization, no title-case mapping for non-ASCII.
- The whole text plus the converted piece is built as owned `str` on each call; fine for
  editor-sized selections, with no streaming path for very large buffers.
- `apply` returns the whole new text, not a minimal diff span; the app turns it into a
  document edit and groups undo as it sees fit.

## API

```blood
namespace aorta.casechange

@derive(Copy, Eq, Show) pub enum Style { Camel, Snake, Kebab, Pascal, Title }
@derive(Copy, Eq, Show) pub struct Span { pub lo: u64, pub hi: u64 }
@derive(Eq) pub struct Done { pub text: str, pub anchor: u64, pub caret: u64, pub changed: bool }

pub fn commands() -> [Style; 5]
pub fn Style.command(s: Style) -> str
pub fn Style.from_command(name: str) -> Option<Style>

pub fn words(text: str) -> Vec<str>
pub fn word_count(text: str) -> u64

pub fn convert(text: str, style: Style) -> str
pub fn camel(text: str) -> str
pub fn snake(text: str) -> str
pub fn kebab(text: str) -> str
pub fn pascal(text: str) -> str
pub fn title(text: str) -> str

pub fn clamp_offset(text: str, at: u64) -> u64
pub fn bounds(text: str, anchor: u64, caret: u64) -> (u64, u64)
pub fn word_range(text: str, at: u64) -> Span
pub fn apply(text: str, anchor: u64, caret: u64, style: Style) -> Done
```

### Calls the app makes

- **Startup**: none.
- **Each frame**: none; the module is stateless and runs only on a command.
- **On input** (one palette command or keybinding for each of the five styles): take the
  open buffer's text `text` and its selection `(anchor, caret)` in byte offsets. Choose the
  style from the command name, either directly or with lookup:

  ```blood
  let d = aorta.casechange.apply(text, anchor, caret, .Snake)
  // or from a palette command string:
  let style = aorta.casechange.Style.from_command(command_name)
  // with .Some(s): aorta.casechange.apply(text, anchor, caret, s)

  if d.changed {
      // Replace the buffer text with d.text (or the converted slice
      // d.text[span.lo..span.hi]), then set the selection to d.anchor..d.caret.
  }
  ```

  For a palette listing, iterate `aorta.casechange.commands()` and label each entry
  `"Convert to " + Style.command(s)`. No state has to persist between calls; if the app
  wants to remember the last command, a `Style` field fits in `S` (`std.Storable`).
- **On exit**: none.

### Wiring changes needed outside this folder (not made here)

- Add `Dep { name: "aorta.casechange" }` to `app/package.blood` (the package has no deps
  or caps of its own). `workspace.blood` already includes `mods/*`.
- Register the five commands and their labels with the palette/keybinding layer, then apply
  `Done` to the active buffer as above.
