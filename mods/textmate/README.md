# aorta.textmate

VS Code's real TextMate grammars and theme token rules for Aorta.

## What works

- `mods/textmate/onig/` is the upstream Oniguruma UTF-8 engine (BSD) compiled into the app.
  `scanner.c` binds a small, bounded scanner: lookahead, lookbehind, numbered and named back
  references, `\G`, capture groups, retry limits and a wall-clock deadline per search.
- `pack.mjs` turns VS Code 1.151.0 grammar JSON (only extensions with a permissive licence in
  their `cgmanifest.json`) into read-only tables in `grammar.h` and `grammar.blood`/`registry.blood`.
  Rules are flattened once; includes, repositories, embedded languages, injections and JSDoc
  injections are resolved at packaging time.
- `grammar.blood` runs a line-state stack: begin/end/while rules, captures (including nested
  begin/end captures), content scopes, end-pattern back references, `\G`/`\A` anchors, injections
  with selector priority, and a time budget per line. A line that exceeds the budget returns its
  starting state unchanged and `stopped = true`.
- `theme.blood` keeps the fast 2026 Dark/Light packed path and adds the runtime `ThemeMatcher`
  (vscode-textmate ThemeTrie): every theme's tokenColors selectors (scope lists, parent/`>` parents,
  specificity, fontStyle bits), semanticTokenColors, bracket pool and scroll-independent recolour
  from per-span scope-chain paths. The app parses each theme once into `ThemeMatcher` and applies
  it to cached rows on theme change (visible rows immediately, rest in background slices).
- Currently bundled grammars: Go, JSON/JSONC, TypeScript/TSX, JavaScript/JSX, Python, Markdown,
  HTML, CSS, C, C++, C#, Java, Rust, shell, PowerShell, YAML, SQL, diff, batch, Clojure, Dart,
  Dockerfile, F#, Groovy, INI, Julia, LaTeX, Less, Lua, Makefile, Objective-C, Perl, PHP, R,
  Ruby, SCSS, Swift and XML.
- `app/textmate.blood` runs the scanner on a worker task. The UI only keeps owned byte spans and
  resumable line states for rows on screen. Edits re-colour from the changed row and stop when a
  row's end state matches the cached one; old hand-written lexers are used only when a language
  has no bundled grammar.

## Verification

- Colours for Go, JSON, TypeScript, JavaScript, Python, Markdown, HTML and CSS are asserted for
  both Dark 2026 and Light 2026 in `colors.blood`, including the parent-scoped theme selectors
  (`markup.heading entity.name`, `string.regexp constant.character.escape`, `source.css variable`).
- The running app with `hessian.go` was captured to `.blood/textmate-hessian.png` (1600x1000) and
  placed beside the VS Code reference in `.blood/textmate-hessian-vs-vscode.png`. Go colours match.
- Bracket pair colouring follows VS Code's `colorizedBracketPairsDecorationProvider`: each code
  bracket is coloured by its nesting level `% 3` from the default pools (`#FFD700`, `#DA70D6`,
  `#179FFF` dark; `#0431FA`, `#319331`, `#7B3814` light), with the stack carried in `State` across
  lines and brackets inside comments/strings skipped. `mods/themes/screenshots/app-hessian-dark-2026.png`
  has the pixel-compared result (gold/orchid/blue brackets match the VS Code reference).

## Completed follow-up (2026-12-24)

- Word-wrapped rows paint TextMate colours from the same row cache; `App.syntax_poll` requests the
  logical rows behind the visible visual rows.
- The minimap rasterises TextMate spans from the worker cache; the old lexer is used only for a
  language without a grammar. The worker fills a bounded 2048-row window around the viewport in
  5 ms slices after visible rows are ready, and the UI thread only reads owned spans.
- `$1` and `${2:/downcase|upcase}` capture references in scope names are substituted
  (`scope_text(row, span)`; CSS units and HTML tag scopes are tested). Theme `fontStyle` is resolved
  into italic/bold/underline/strikethrough bits on `Span.font`; the editor draws bold overdraw,
  underline and strikethrough (the ui toolkit has no italic face).
- Embedded languages tested: Go in a Markdown fence, and CSS and JavaScript in HTML `<style>` /
  `<script>` blocks; all pass with exact Dark/Light colours.
- Memory: empty window working set 119,365,632 B / private 162,349,056 B; with the 1 MB sample file
  open 129,343,488 B / 178,167,808 B (bounded cache window).
- Grammar compression measured: `grammar.h` is 2,595,248 B raw, 585,909 B gzip, but inflating it
  costs 24.7 ms on this PC against a 6.5 ms first coloured frame. Left uncompressed because it
  would make first colour slower.

## Known gaps / next

- Embedded language fences whose language is not in the bundled grammar registry remain plain host
  markdown.
- The ui toolkit has no italic face, so italic is exported in `Span.font` but drawn upright.
- Bracket colours come from each theme's `editorBracketHighlight.foreground1..6` and
  `unexpectedBracket` (through `ThemeMatcher.bracket_pool` / `unexpected`); the editor's separate
  `BracketPaint` walker over the lexer tones supplies bracket positions and levels.
- The app has no LSP semantic-token stream yet: `semanticTokenColors` are parsed, saved with
  imported themes and resolved by `ThemeMatcher.semantic_style`, ready for a future provider.
- `bench_local.blood` is a local timing helper that reads `AORTA_DATA_DIR/hessian.go`.

## How to run the tests

From the `Aorta` folder, with a temporary data directory:

```powershell
$env:AORTA_GATE='2'
$env:AORTA_BLOOD_HOME='<root>\.tools'
$env:AORTA_DATA_DIR="$PWD\.blood\tm-temp"   # copy .blood\hessian.go here for bench_local
tools\hb.ps1 -Lane textmate test mods/textmate --engine native
```

Test files: `scanner.blood` (Onig features), `grammar.blood`/`theme.blood`/`tests.blood`
(while fixtures, timeouts, matcher suite, language samples and colours), `matcher_tests.blood`
(generated from upstream `matcher.test.ts`). Regenerate the generated files with:

```powershell
node mods/textmate/pack.mjs <root>\upstream\vscode
```

## Timings and size (2026-12-24, same PC)

Temporary in-process benchmark (not committed) on generated Go-like 1 MB and 20 MB files;
disk read excluded, 42 visible rows, seven single-character inserts on row 16. Values are
microseconds except sizes.

| | main (dev) | this branch (dev) |
| --- | --- | --- |
| executable size | 22,963,712 B | 26,570,240 B (+3,606,528 B, +15.7%) |
| 1 MB `Buffer.new` | 2,710 | 3,064 |
| 1 MB visible rows ready | 70 (old lexer) | 6,531 (worker, cold regex compile) |
| 1 MB typing median | 318 | 749 |
| 20 MB `Buffer.new` | 52,700 | 56,819 |
| 20 MB visible rows ready | 36 (old lexer) | 4,475 (worker, warm) |
| 20 MB typing median | 5,173 | 6,118 |

Release build (`--release --opt z`): 14,146,560 B; it links Oniguruma (`aorta_tm_find` and
Oniguruma strings are present in the executable) and its screenshot above was captured from it.

## App calls

- `aorta.textmate.grammar(lang)` returns 0 when Aorta should keep the old lexer.
- `aorta.textmate.start(lang)` creates the root line state.
- `aorta.textmate.lex_line(state, line, first, budget_us)` returns `Line { state, spans, stopped }`.
- App integration lives in `app/textmate.blood` (`syntax_poll`, `syntax_worker`, `SyntaxCache`).
