# langconfig

Language configuration rules copied from VS Code 1.151.0
`extensions/*/language-configuration.json` files for the 30 bundled extensions (Go, TypeScript,
Python, Rust, C++, JSON, HTML, Markdown, Dockerfile, INI, Properties, Diff, Clojure, CSS, Dart,
Julia, LaTeX, Less, Lua, Make, Objective-C, Perl, PowerShell, R, Ruby, SCSS, Shell Script, SQL,
XML, XSL and YAML/Docker Compose).

`configs/*.language-configuration.json` are the upstream files (MIT, see
`THIRD-PARTY-NOTICES.md`). `raw.blood` embeds the same data as compact JSON (comments and trailing
commas stripped), and `language.blood` compiles it into:

- line/block comment tokens (including object-form `lineComment` as in Make)
- brackets and electric characters
- auto-closing pairs (`notIn` lists, TypeScript/LaTeX `autoCloseBefore`)
- surrounding pairs
- `indentationRules` (`IndentRulesSupport` for `mods/editorcore/autoindent.blood`)
- `onEnterRules` (`OnEnterSupport`)
- `wordPattern`

`load(lang)` accepts `go`, `typescript`/`tsx`, `python`, `rust`, `cpp`/`c`, `json`/`jsonc`, `html`,
`markdown`, `dockerfile`/`docker`/`containerfile`, `ini`, `properties`, `diff`/`patch`,
`clojure`, `css`, `dart`, `julia`, `latex`/`tex`, `less`, `lua`, `make`/`makefile`,
`objective-c`/`objectivec`/`objc`/`objective-cpp`, `perl`, `powershell`/`ps`/`ps1`/`pwsh`, `r`,
`ruby`/`rb`, `scss`, `shellscript`/`shell`/`sh`/`bash`/`zsh`/`ksh`/`csh`, `sql`, `xml`, `xsl`,
and `yaml`/`yml`/`dockercompose`.

## App integration

`app/edit_vscode_lang.blood` calls editorcore's `autoIndent.ts` port with these rules:

- Enter: `get_enter_action` + `indent_for_enter`, falling back to leading whitespace; supports
  several cursors.
- Paste: `good_indent_for_line` reindents pasted lines.
- Typing: `indent_for_type` outdents a line before typing a closing token, and the configuration's
  auto-closing/surrounding pairs drive pair insertion, overtype and selection wrapping (several
  cursors included).

## Limitations

- No language tokenizer is attached to the app Buffer yet, so `notIn` (string/comment) filters and
  token-aware indentation (for example brackets inside strings/comments) are not applied.
- `trimAutoWhitespace` is not tracked per auto-inserted indentation yet.
- JavaScript/JSX use their own upstream configuration file and are not mapped here.
- TypeScript/TSX share `typescript-basics`; JSONC shares `json`; C shares `cpp`.

## Tests

```powershell
tools\hb.ps1 -Lane langconfig -Mods editorcore,rope test mods/langconfig --engine native
```

App hooks are covered by `app/vscode_language_tests.blood` in the app lane; autoIndent's upstream
cases are in `mods/editorcore/autoindent_tests.blood`.
