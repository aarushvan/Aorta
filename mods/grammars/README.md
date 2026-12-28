# aorta.grammars

Real syntax highlighting for the common VS Code languages: incremental, line-based, resumable at
any row, with a small `Copy` lexer state and tones that map straight onto the VS Code theme scopes
`aorta.themes` / `aorta.vscode` already import.

**Approach: built-in lexers, not a TextMate engine.** No `.tmLanguage.json` files are loaded or
copied, so no third-party grammar licences apply (everything in this folder is original Blood code;
the only shared dependency is the repository's vendored `pkg/syntax`). Languages already handled
well by `pkg/syntax` (Blood, JavaScript, TypeScript, JSX/TSX, JSON, Python, C, Rust, shell, SQL,
diff) delegate to that zero-allocation lexer and post-process its spans (JSX tag/attribute tones,
declaration names, Python builtin/class names). JSONC, HTML with embedded script/style, CSS,
Markdown, C++, Go, Java, C#, PowerShell, YAML and TOML have hand-written bounded line scanners in
this package. TextMate's begin/end/while/captures/includes machinery was not reproduced because
Blood's regex support cannot run arbitrary VS Code grammars reliably; built-in lexers give exact
multi-line state, bounded work on malformed input, and deterministic tests.

Code is split across `lexer.blood` (public API, delegation, JS/TS/JSX normalisation), `util.blood`
(byte helpers), `kinds.blood` (tone → VS Code scope table), `highlight.blood` (row-cached
incremental highlighter), `clike.blood` (C++/Go/Java/C#), `css.blood`, `html.blood`,
`markdown.blood`, `json.blood`, `data.blood` (TOML/YAML), `ps.blood` (PowerShell), and
`grammars_tests.blood`.

## What works

| Language (names / aliases) | Lexer | Multi-line constructs and notable tones |
|---|---|---|
| Blood (`blood`) | `pkg/syntax` | Identical tones to `syntax.start("blood")` (tested span-for-span): keywords, types, functions, numbers incl. suffixes/radix, strings/escapes, `//`/`///` comments. Blood has no block comments. |
| JavaScript (`javascript`, `js`) | `pkg/syntax` + normalise | Strings, template literals across rows, regex literals, comments, functions/methods, numbers, operators; `function`/`class`/`interface`/`type`/`enum`/`namespace` declaration names promoted to Function/Type. |
| TypeScript (`typescript`, `ts`) | `pkg/syntax` + normalise | All JS plus decorators (`@Component` → Function), types, interfaces, generics, `get`/`set` methods after `.` → Function. |
| JSX / TSX (`jsx`, `tsx`, `mjs`, `cjs`, `mts`, `cts`) | `pkg/syntax` + JSX pass | Lowercase tag names → Keyword, capitalised components → Type, attribute names (incl. `data-*`, boolean attrs) → Property; expressions inside `{...}` keep JS tones; tag context survives row breaks. |
| JSON (`json`) | own | Object keys → Property, strings → StringLit, numbers (incl. exponent), `true`/`false`/`null` → Constant, punctuation; strict JSON does not treat comments specially. |
| JSONC (`jsonc`, `json5`) | own | JSON plus `//` and multi-line `/* ... */` comments; trailing commas are punctuation; unterminated strings recover at end of row. |
| HTML (`html`, `htm`, `xhtml`, `xml`) | own + embedded | Doctype/declarations, comments across rows (incl. `-->` split across rows), CDATA, entities (`&amp;` → Constant), tag names → Keyword, attributes → Property, quoted and unquoted values → StringLit, `=` → Operator, tags/attributes/quotes spanning rows. `<script>` bodies use the JavaScript lexer and `<style>` bodies use the CSS lexer, ending at case-insensitive `</script` / `</style` (including on the same line). |
| CSS (`css`, `scss`, `less`) | own | At-rules (`@media`, `@supports`, `@layer`, `@keyframes`, `@font-face`, …), selectors (tag → Keyword, `.class`/`#id`/`:pseudo` → Function, attribute selectors), property names → Property, values (identifiers/hex colours → Constant, numbers+units → Number, functions → Function, `url(...)`, `!important` → Keyword), `/* ... */` comments across rows, strings spliced with a trailing `\` across rows, nested `&:focus { ... }` rules, per-brace context stack. |
| Markdown (`markdown`, `md`, `mdx`) | own | ATX headings (text Keyword, inline spans parsed inside), setext underlines, fenced code blocks across rows (fence+info, body StringLit), blockquotes, horizontal rules, list/task markers, table delimiter rows and leading-`|` rows, inline code spans across rows (StringLit), emphasis/strong (Type), strikethrough (Deletion), links/images destinations (StringLit), autolinks, escapes/entities, HTML comments across rows. |
| Python (`python`, `py`, `py3`) | `pkg/syntax` + normalise | Keywords, `def`/`class` names, decorators → Function, triple-quoted strings across rows, f-string tokens, comments, numbers; builtin types (`int`, `str`, `list`, …) and class names → Type, `self`/`cls` → Parameter. |
| C (`c`, `h`, `m`) | `pkg/syntax` | Preprocessor directives, types, function names, strings with line splicing, `//` and multi-line `/* */` comments, numbers, operators. |
| C++ (`cpp`, `cxx`, `c++`, `cc`, `hpp`, `hxx`, `hh`, `mm`) | own | Full C++ keyword/type tables, `<...>` operators/declarations, members after `.`/`->`/`::` → Property (capitalised after `->`/`::` → Type), destructors → Function, `#include <...>` path → StringLit, raw strings `R"delim( ... )delim"` incl. optional `u8`/`u`/`U`/`L` prefix across rows, backslash-spliced strings and `//` comments across rows, multi-line block comments. |
| Rust (`rust`, `rs`) | `pkg/syntax` | Keywords, functions, parameters, types, raw strings `r#"..."#`, strings across rows, nested `/* /* */ */` comments, numbers. |
| Go (`go`, `golang`) | own | Keywords, predeclared types, `func` names and methods with a `(recv *Type)` receiver across the same row, raw backtick strings across rows, rune/string literals, calls/members, `true`/`false`/`nil`/`iota`, numbers. |
| Java (`java`) | own | Keywords, primitive types, class/type names, annotations (`@Override` → Function), text blocks `"""..."""` across rows, chars/strings with escapes, `//` and multi-line `/* */` comments, numbers. |
| C# (`csharp`, `cs`, `c#`) | own | Keywords/contextual keywords, builtin types, attributes, `#region`/`#endregion`/`#pragma`/`#error`/`#warning`/`#line` directives (rest of line Comment), `@"..."` verbatim strings across rows with `""` escapes, raw `"""..."""` strings across rows, `$"..."`/`$@"..."`/`@$"..."` as StringLit, comments, numbers. |
| Shell (`shell`, `sh`, `bash`, `zsh`, `ksh`, `fish`, `dash`, `console`) | `pkg/syntax` | Keywords/builtins, variables, single/double/ANSI-C strings, comments, heredocs `<<EOF`/`<<-EOF`/`<<'EOF'`/`<<"EOF"` across rows and deferred heredocs after line continuations. |
| PowerShell (`powershell`, `ps1`, `psm1`, `ps`, `pwsh`) | own | Keywords, cmdlets (`Verb-Noun`) and command-position words → Function, `-Parameter` → Parameter, dash operators (`-eq`, `-gt`, `-notlike`, …) → Operator, variables (`$x`, `${x}`, `$(...)`, `$env:Path`, `$_`, `$?`) → Parameter, type literals `[string]`/`[Namespace.Type]` → Type, single/double-quoted strings across rows, here-strings `@' ... '@` / `@" ... "@` across rows, `$var` interpolation inside double-quoted strings, `#` and `<# ... #>` comments across rows, numbers with suffixes. |
| YAML (`yaml`, `yml`) | own | `---`/`...` document markers, `%` directives, list/task markers, mapping keys (plain and quoted) → Property, flow `{}`/`[]`/`,`, anchors/aliases/tags → Type, single/double-quoted strings across rows, block scalars `|`/`>` with indentation-based body across rows (StringLit) and dedent exit, numbers, booleans/null, comments. |
| TOML (`toml`) | own | `[table]`/`[[array]]` headers with dotted keys, key/value pairs, inline-table keys, basic/literal strings, multi-line `"""`/`'''` strings across rows, numbers/dates/times, `true`/`false`/`inf`/`nan`, comments. |
| SQL (`sql`, `mysql`, `postgres`, `sqlite`, `plsql`, `tsql`) | `pkg/syntax` | Keywords, types, function names, strings, numbers, `--` and multi-line `/* */` comments. |
| Diff (`diff`, `patch`, `udiff`) | `pkg/syntax` | Additions → `.Addition`, deletions → `.Deletion`, hunk headers (`@@ ... @@`) tracked across rows. |
| Plain (`plaintext`, `txt`, …) | — | No spans; every row is Plain. |

Unknown names map to `.Plain`; names and aliases are case-insensitive and trimmed.

## Token kinds → VS Code theme scopes

Spans carry `syntax.Tone` (the same enum `pkg/syntax`, `app/view.blood` and `app/theme.blood`
already use). `aorta.themes.tone_id` maps each tone to one of the 14 `Palette` slots, and
`aorta.themes.from_vscode` fills those slots from an imported VS Code theme's `tokenColors` by
resolving scopes. `grammars.scope(tone)` returns the primary scope for each tone:

| Tone (kind) | Primary VS Code scope | `themes.ToneId` | Where this package uses it |
|---|---|---|---|
| `.Keyword` | `keyword.control` | `Keyword` | Keywords, preprocessor directives, decorators/annotations, CSS at-rules and tag selectors, HTML tag names, Markdown heading text/task boxes/setext underline, YAML doc markers and block-scalar indicators. |
| `.StringLit` | `string.quoted.double` | `StringLit` | Strings, template literals, heredocs, raw/verbatim/text-block strings, HTML attribute values, YAML/TOML strings and block-scalar bodies, Markdown code spans/fences/link destinations, info strings. |
| `.Comment` | `comment.line.double-slash` | `Comment` | Line/block/HTML/CSS/PS/YAML/TOML comments, Markdown HTML comments and blockquote markers. |
| `.Number` | `constant.numeric` | `Number` | Numbers, CSS numbers with units, TOML dates/times. |
| `.Constant` | `constant.language` | `Constant` | `true`/`false`/`null`/`nil`/`iota`, Python `True`/`False`/`None`, YAML booleans, CSS bare value words and hex colours, HTML entities, Markdown escapes/entities. |
| `.Type` | `entity.name.type` | `Type` | Type names, capitalised C-like identifiers, Python builtin/class names, JSX component tags. |
| `.Function` | `entity.name.function` | `Function` | Function/method declarations and calls, Python decorators, Java/C# annotations, PowerShell cmdlets, CSS class/id/pseudo names and value functions. |
| `.Property` | `variable.other.property` | `Property` | JSON/TOML/YAML keys, HTML attributes, CSS property names, JSX attributes, C-like member fields, PowerShell members. |
| `.Parameter` | `variable.parameter` | `Parameter` | Rust parameters, Python `self`/`cls`, PowerShell variables/parameters. |
| `.Variable` | `variable.other` | `Plain` (via `themes.tone_id`) | Variables emitted by `pkg/syntax` (JS/TS/JSX, Python, shell, …). |
| `.Operator` | `keyword.operator` | `Operator` | Operators, HTML/TOML `=`, CSS combinators. |
| `.Punctuation` | `punctuation.separator` | `Punctuation` | Brackets, commas, colons, semicolons, HTML `< > </ />`, Markdown fences/brackets/list markers. |
| `.Addition` / `.Deletion` | `markup.inserted` / `markup.deleted` | `Addition` / `Deletion` | Diff `+`/`-`; Markdown strikethrough uses Deletion. |
| `.Info` | `comment` | `Plain` | Not emitted by the built-in lexers (available to callers). |
| `.Space` / `.Plain` | `text` | `Plain` | Plain text and whitespace; delegated `pkg/syntax` lines include them, the hand-written scanners omit plain/whitespace spans. |

`grammars.is_visible(tone)` is false only for `.Plain`/`.Space`. `themes.from_vscode` also matches
the sibling scopes listed in `mods/themes/README.md` (for example Property also tries
`support.type.property-name`, `meta.object-literal.key` and `entity.name.tag`; Constant also tries
`constant.other`). No theme code was changed.

## State and ownership

- `Lexer` is `Copy + Eq` and holds only `language: Lang` plus a `State` enum whose largest variant
  is the embedded `pkg/syntax` `Lexer` (64 bytes) / HTML script state; the whole value is ~88 bytes.
  Copy the whole `Lexer` to checkpoint or resume at any row; `Lexer.reset(mut l)` returns it to the
  fresh state for its language. No heap allocation, handle, thread or OS resource is held.
- `Highlight` is plain owned data (`Lang`, `str`, `Vec<Row>` with `u64`, `Lexer`,
  `Vec<syntax.Span>`), so it satisfies `std.Storable` (tested) and can live directly inside the `S`
  type of `ui.app.Runner.next`. Dropping it on tab close is the whole cleanup; there is no exit
  call. Nothing needs to live outside `S`.
- `Span` is `syntax.Span` (`start`, `end`, `tone`); `Lang` is `Copy + Eq + Show`; `Lang`,
  `lang_from_name`, `lang_name`, `scope`, `is_visible` are the other plain value helpers.

## Exact API calls

All public items are in `namespace aorta.grammars`.

### Resumable line lexer (drop-in for `syntax.Lexer`)

```blood
// on open / whenever the language changes (lang is the buffer's kind_id string, e.g. "typescript")
let lexer = aorta.grammars.start(lang)          // or: Lexer.start_lang(aorta.grammars.lang_from_name(lang))
aorta.grammars.Lexer.reset(mut lexer)           // fresh state for the same language

// per row (mut lexer is a local Copy value; out: Vec<syntax.Span> is cleared and filled with
// row-relative, ordered, non-overlapping spans)
aorta.grammars.lex_line(mut lexer, line, mut out)

// inspect the resolved language or map names/ids
let l = aorta.grammars.lang_from_name("TS")     // -> .TypeScript
let name = aorta.grammars.lang_name(l)          // -> "typescript"

// theme scope for a tone
let scope = aorta.grammars.scope(.Property)     // -> "variable.other.property"
```

| Call | Returns | Meaning |
|---|---|---|
| `start(language: str)` | `Lexer` | Fresh resumable lexer for a name/alias (unknown → `.Plain`). |
| `Lexer.start_lang(lang: Lang)` | `Lexer` | Same for a resolved `Lang`. |
| `Lexer.reset(mut lexer)` | `()` | Reset cross-line state, keeping the language. |
| `lex_line(mut lexer, line: str, mut out: Vec<syntax.Span>)` | `()` | Clear `out`, append spans with offsets relative to `line`. Consumes the end-of-line state into `lexer`. |
| `lang_from_name(name: str)` / `lang_name(lang: Lang)` | `Lang` / `str` | Name/alias lookup and stable id. |
| `scope(t: syntax.Tone)` / `is_visible(t: syntax.Tone)` | `str` / `bool` | VS Code scope table and visible-kind predicate. |

### Row-cached incremental highlighter

```blood
// on open (the highlighter takes ownership of its own copy of the text)
let hl = aorta.grammars.Highlight.new(b.lang.clone(), b.doc.text.clone())
// or: Highlight.for_lang(aorta.grammars.lang_from_name(b.lang), b.doc.text.clone())

// after any edit replacing document bytes [lo, hi) with `inserted` (same splice as the document):
// false when nothing changed; relexes from the edited row until state reconverges
let changed = hl.replace(lo, hi, inserted.clone())

// whole-text reset if the buffer was replaced by undo/redo/reload without a matching splice
hl = aorta.grammars.Highlight.new(b.lang.clone(), b.doc.text.clone())

// per frame: absolute spans for visible rows [first, stop) into one reused vector...
let spans: Vec<syntax.Span> = []
let count = hl.viewport(first, stop, mut spans)

// ...or cached row-relative spans for one row (identical offsets to lex_line), handy for a
// row-at-a-time renderer such as app/view.blood's draw_row:
let row_spans: Vec<syntax.Span> = []
let n = hl.row_spans(row, mut row_spans)

// resume at any row without the cache: state_at(row) is the exact Lexer entering that row
let at = hl.state_at(row)
aorta.grammars.lex_line(mut at, line, mut out)
```

| Call | Returns | Meaning |
|---|---|---|
| `Highlight.new(language: str, move text: str)` | `Highlight` | Index rows and lex the whole text once. |
| `Highlight.for_lang(lang: Lang, move text: str)` | `Highlight` | Same for a resolved `Lang`. |
| `Highlight.replace(mut h, lo, hi, inserted)` | `bool` | Incremental splice; `false` for an empty no-op; reversed/clamped ranges accepted. |
| `Highlight.viewport(h, first, last, mut out: Vec<syntax.Span>)` | `u64` | Clear `out`, append absolute spans for clamped rows, return count. |
| `Highlight.row_spans(h, row, mut out: Vec<syntax.Span>)` | `u64` | Clear `out`, append that row's cached row-relative spans (0 past the end). |
| `Highlight.state_at(h, row)` | `Lexer` | Lexer state entering `row` (fresh state past the end). |
| `Highlight.row_span(h, row)` | `(u64, u64)` | Byte range of the row without `\n`/`\r\n`. |
| `Highlight.len(h)` / `Highlight.rows(h)` / `Highlight.lang(h)` | `u64` / `u64` / `Lang` | Text bytes / row count / language. |
| `Highlight.text(h)` | `str` | Copy of the highlighted text. |
| `Highlight.lexed(h)` | `u64` | Total row lexes so far (initial pass + edits), for diagnostics/tests. |

## App integration

`app/`, `tools/`, `dashboard/` and other modules were **not** edited. To wire this in, add
`Dep { name: "aorta.grammars" }` to `app/package.blood` (the package has no caps and no
dependencies of its own).

### Option A — minimal drop-in through `Buffer.marks` (matches today's `syntax.Lexer` usage)

1. `app/buffer.blood`:
   - `marks: Vec<syntax.Lexer> = []` → `marks: Vec<aorta.grammars.Lexer> = []`.
   - `Buffer.reindex`: `b.marks.push(syntax.start(b.lang))` →
     `b.marks.push(aorta.grammars.start(b.lang))`.
   - `Buffer.mark_to` and `Buffer.lexer_at`: change the return type of `lexer_at` to
     `aorta.grammars.Lexer`, keep `let lexer = b.marks[...].clone()` (works on `Copy`), and call
     `aorta.grammars.lex_line(mut lexer, b.doc.text[lo..hi], mut scratch)` everywhere
     `syntax.lex_line` was called for document rows.
2. `app/view.blood` `draw_code`: keep `let spans: Vec<syntax.Span> = []` and `draw_row` unchanged;
   change only `syntax.lex_line(mut lexer, text[a..z], mut spans)` to
   `aorta.grammars.lex_line(mut lexer, text[a..z], mut spans)`. `tone_in(pal, tone)` and
   `draw_row` keep working because spans still carry `syntax.Tone`.
3. `app/files.blood` / `app/fileops.blood`: the existing `s.bufs[i].marks.clear()` calls keep
   working; `Buffer.reindex` rebuilds marks from the edited row as today.

This alone gives every buffer real highlighting for the languages above, with marks every 64 rows
as today (resume-from-row is exact). It re-lexes at most 63 rows before the viewport each frame,
not the whole document.

### Option B — finer row cache with `Highlight`

Keep one `hl: aorta.grammars.Highlight` beside each buffer (in `S`, which is `Storable`), built
with `Highlight.new(b.lang.clone(), b.doc.text.clone())` on open. After each `Buffer.replace(lo, hi,
text)` succeeds call `hl.replace(lo, hi, text.clone())`; after undo/redo/reload or any path that
does not expose the splice, reset with `hl = Highlight.new(b.lang.clone(), b.doc.text.clone())`.
In `draw_code`, for each visible row replace the per-row `syntax.lex_line` call with
`let _ = hl.row_spans(row, mut spans)` (spans are row-relative, same offsets `draw_row` expects),
or fill a whole-viewport `Vec<syntax.Span>` once with `hl.viewport(first, stop, mut out)` and
rebase each span by subtracting the row start if you prefer absolute offsets. `hl.state_at(row)`
is available if you want to re-lex a row directly. Drop `hl` on tab close; there is no exit call.

`Buffer.reindex` is also the place to decide whether the 64-row `marks` cache stays; if Option B
is used exclusively, `marks`, `mark_to` and `lexer_at` can be removed or left unused.

### Theme wiring

No change is required in `app/theme.blood` or `mods/themes`: `draw_row` calls
`tone_in(pal, sp.tone)` and `aorta.themes.tone_id` maps the tones above into the active palette,
including palettes produced by `aorta.themes.from_vscode`. If you add a cache of
`ui.Color` per tone, key it by `syntax.Tone`/`aorta.themes.ToneId` as today.

## Tests

Command run in `Aorta/` (with `AORTA_BLOOD_HOME` set and `.blood\toolchain` present):

```
powershell -NoProfile -ExecutionPolicy Bypass -File tools\hb.ps1 -Lane grammars check mods\grammars
ok: check

powershell -NoProfile -ExecutionPolicy Bypass -File tools\hb.ps1 -Lane grammars test mods\grammars --engine native
ok listed=0 picked=29 executed=29 passed=29 failed=0 skipped=0 refused=0
```

The 29 native tests cover: language names/aliases/kind ids and `Lexer` copy/reset; `Storable` for
`Lexer` and `Highlight`; the tone → VS Code scope table; per-language realistic samples with
expected token kinds for JavaScript, TypeScript, JSX/TSX, JSON/JSONC, HTML (embedded script and
style, comments, attributes, entities, one-line and multi-line scripts), CSS (at-rules, selectors,
declarations, values, comments, spliced strings), Markdown (headings, inline spans, fences, links,
blockquotes, multi-line code spans/comments), Python, C, C++, Rust, Go, Java, C#, shell,
PowerShell, YAML, TOML, SQL, Blood (span-for-span equality with `pkg/syntax`) and diff; resume from
every row equals the uninterrupted highlight for multi-line documents in all languages; row-cache
viewport/row_spans/state/clamping/no-op/empty/reversed/clamped edits and fresh equivalence;
incremental edits inside multi-line constructs (JS template literal with newline insert/delete and
whole-line replacement, HTML `<script>` comment opened inside script, shell heredoc delimiter,
Python triple-quoted string, YAML block scalar dedent/re-indent, Markdown fenced code,
C++ raw-string delimiter, JSONC block comment, PowerShell here-string, TOML multi-line string,
CRLF CSS comment edits) with exact `lexed()` deltas proving only affected rows are re-lexed;
50,000-line file; 1 MB single lines for normal and malformed input; malformed input for every
language, deep nesting, and non-ASCII text.

### Measured speed (native, this PC, `std.time.Timer` inside the test)

| Case | Size | Time | Notes |
|---|---|---|---|
| 50,000-line JS file, `Highlight.new` (full highlight) | 2,177,780 bytes, 50,001 rows | **241 ms** (241,827,700 ns) | includes row index + per-row span cache |
| 100 viewports over the 50k file | 40 rows each | **< 1 ms** (reported 0 ms) | cached spans copied into one reused vector |
| One-row edit near the end of the 50k file (`fn`→`gn` on row 49,990) | 50,001 rows | **1 ms** | exactly 1 row re-lexed; tail cache untouched |
| 1 MB single JS line (`a+b*c; ` repeated) via `Highlight.new` | 1,048,579 bytes | **274 ms** (274,424,100 ns) | 1,048,579 spans; delegated `pkg/syntax` |
| 1 MB single CSS line (`color:red;` repeated) | 1,048,580 bytes | **20 ms** (20,248,500 ns) | own scanner |
| 1 MB single HTML line (`<p class="x">text</p>` repeated) | 1,048,593 bytes | **18 ms** (18,447,400 ns) | own scanner + embedded tag contexts |
| 1 MB single C++ line (`int x = 1; ` repeated) | 1,048,575 bytes | **38 ms** (38,518,500 ns) | own scanner |
| 1 MB malformed Markdown line (`**a ` repeated, no closers) | 1,048,576 bytes | **135 ms** (135,087,900 ns) | bounded emphasis lookahead |
| 1 MB malformed PowerShell line (`[a` repeated) | 1,000,000 bytes | **472 ms** (472,604,200 ns) | bounded 128-byte type-literal scan |
| 1 MB of `"` in JSONC + YAML + TOML (three lexes) | 3 × 1,000,000 bytes | **31 ms** total | unterminated strings recover at EOL |

(Run-to-run numbers vary a few percent; the test prints current values with `--show-output`.)

## Known gaps

- **No TextMate engine.** `.tmLanguage.json` files, custom grammars and injections are not loaded.
  Token kinds are the 14 palette buckets `aorta.themes` supports, not arbitrary TextMate scopes;
  a theme color defined only under an unusual scope that `themes.from_vscode` does not try keeps
  the fallback tone. No font styles (bold/italic/underline) are carried.
- **Markdown:** fenced code bodies are one `StringLit` (the info-string language is not
  sub-highlighted); indented code blocks are plain; a setext underline is coloured Keyword but the
  heading line above it stays plain; emphasis/strong/strikethrough closers are only searched within
  128 bytes on the same line (longer spans stay plain); link destination searches are bounded to
  512 bytes; tables only colour delimiter rows and `|` on rows starting with `|`; reference link
  definitions, front matter and math are not special.
- **HTML:** only `script` and `style` have raw-content handling; `textarea`/`title` are parsed as
  normal markup. Script raw text ends at the first case-insensitive `</script` even inside a JS
  string or comment (matching HTML raw-text parsing, not JS-aware). Embedded scripts always use
  the JavaScript lexer (no TypeScript or JSON script-type switching). Doctype/PI/CDATA are
  simple single-tone scans and a `>` inside a PI/doctype ends them.
- **CSS:** a nested selector inside a declaration block whose first line has no `{` is lexed as a
  declaration until the line with `{`; a declaration value continues across rows until `;`/`}` as
  CSS requires, so a missing semicolon swallows following lines; SCSS/LESS are highlighted with the
  CSS rules only (variables/mixins not special); CSS value identifiers are all Constant rather
  than a per-property grammar; escapes/unicode-range are approximate.
- **YAML:** flow mappings spanning lines reset the key-position at each row (plain keys still
  become Property when a colon follows on the same row); explicit block-scalar indentation digits
  are not applied (indentation compared to the indicator line); directives are a single Keyword;
  anchors/tags are simple token scans; plain-scalar edge cases (multi-line plain scalars, complex
  keys, tags on collections) are approximate; aliases/keys inside flow sequences are heuristic.
- **TOML:** only exactly-three-quote multi-line delimiters; nested inline-table expectation uses
  one brace context per row (multi-line inline tables reset key expectation); dates/times are all
  Number; no validation (invalid TOML still highlights predictably).
- **PowerShell:** only simple `$var`/`${...}` interpolation inside double-quoted single-line
  strings is split out; `$(...)` subexpressions and here-string bodies are StringLit; type-literal
  scans are bounded to 128 bytes (longer types fall back to punctuation); hyphenated bare words
  are treated as cmdlets; member calls after `.` are Property rather than Function; `@name`
  splatting is Parameter.
- **C#:** interpolated strings (`$"..."`, `$@"..."`, `$"""..."""`) are whole `StringLit` (holes are
  not split); PascalCase method declarations followed by `(` may be coloured Type instead of
  Function (constructors/types win); attributes are not deeply parsed; only the directive names
  listed above get the trailing-comment treatment.
- **C++:** raw-string delimiters are compared byte-for-byte up to 16 bytes; `#include` angle
  paths are a simple scan; template angle brackets are coloured as operators; no preprocessor
  macro expansion; line-comment splicing only when the last byte of the row is `\`.
- **Go/Java:** declaration/type/call tones come from capitalisation, previous-token and
  next-`(` heuristics (e.g. Go exported non-call names are Type; Java generics are operators;
  annotations are Function); Unicode identifiers are scanned as identifier bytes but not
  normalised.
- **JS/TS/JSX:** variables stay `.Variable` (which `themes.tone_id` maps to Plain, as the app does
  today); TS primitive types are `.Keyword` as produced by `pkg/syntax`; JSX tag/attribute
  detection is a stateful post-pass that requires the `<`/`</` and name to be contiguous, so some
  generic-arrow constructs (`<T,>(x)`) can briefly look like a tag; JSX text content has no
  dedicated tone; template literal `${...}` interiors are one StringLit (from `pkg/syntax`).
- **Python:** f-string prefix letters/interiors follow `pkg/syntax` (prefix Variable + StringLit);
  only builtin type names, `self`/`cls`, decorators and class names are post-processed.
- **JSON/JSONC:** a string ends at end of row (unterminated strings do not poison later rows);
  JSON5 extra literals/unquoted keys are tolerated but not a full JSON5 grammar.
- **Blood:** delegated unchanged to `pkg/syntax`; Blood has no block-comment syntax, so `/* */`
  is not highlighted as a comment.
- **Highlight:** `new` lexes the whole document once; `replace` is row-local until state
  reconverges but shifts the row `Vec` (linear in row count, not file bytes) and stores its own
  copy of the text; `viewport` copies cached spans; no semantic highlighting, bracket matching or
  unused/deprecated marking. `Buffer.reindex` + `marks` (Option A) still re-lexes up to 63 rows
  per viewport; use Option B for finer caching.
