# aorta.jstooling

Built-in JavaScript / TypeScript / JSX / TSX / MDX project tooling and a Node/V8 inspector
debugger adapter plan for Aorta. Pure Blood, headless, no processes, sockets, or file writes.

## What works

1. **JS/TS/MDX language & project detection**
   - `detect_js_lang(path) -> Option<JsLangKind>`: extension-driven detection for
     `.js/.mjs/.cjs` (`JavaScript`), `.ts/.mts/.cts` (`TypeScript`, including `.d.ts`),
     `.jsx` (`Jsx`), `.tsx` (`Tsx`), `.mdx` (`Mdx`), ASCII case-insensitive. Directories with
     dots in their names are ignored.
   - `parse_tsconfig_jsonc(text) -> Result<TsProjectConfig, JsToolingError>`: JSONC reader
     (UTF-8 BOM, `//`, `/* */`, trailing commas) extracting `compilerOptions` (`target`,
     `module`, `jsx`, `strict`, `baseUrl`, `paths`, `outDir`, `rootDir`), `include` (string or
     array), `exclude`, and `extends`. `paths` entries become `TsPathMapping { alias, targets }`.
     `TsProjectConfig.path_targets(alias)` returns the mapped target list.
   - `parse_package_scripts(text) -> Result<NodeProjectInfo, JsToolingError>`: extracts `name`,
     `type` (`"module"` / `"commonjs"`), `main`, `scripts` (`Vec<PackageScript { name, command }>`)
     and detects TypeScript, Vitest, Jest, Next, Vite, and MDX packages in
     `dependencies` / `devDependencies`. `NodeProjectInfo.script(name)` looks up a script.
   - Structural/JSON errors are `JsToolingError` variants with `JsToolingError.message()`.

2. **Built-in MDX tokenizer & outline**
   - `tokenize_mdx(src) -> Vec<MdxSpan>` classifies top-level spans into `MdxKind`:
     - `Frontmatter`: YAML body between opening/closing `---` (or `...`) fences on line 1.
     - `Import` / `Export`: ESM lines (`import ...`, `import {`, `export ...`, `export {`,
       `export *`). `import.meta...` stays prose.
     - `JsxTag`: lines beginning with a JSX component/HTML tag (`<Widget ... />`, `</Box>`),
       with `name` set to the tag name. Autolinks (`<https://...>`) stay prose.
     - `CodeFence`: fenced blocks opened by ```` ``` ```` or `~~~` with `lang` set to the first
       info-string token and `text` containing the code body; unclosed fences run to EOF.
     - `Heading`: ATX headings `#`..`######` with `level` and trimmed heading text (optional
       closing `##` removed).
     - `Prose`: consecutive non-blank non-block lines joined with `\n`.
     Every span carries 1-based inclusive `line` / `end_line`.
   - `mdx_outline(src) -> MdxOutline`: returns `headings: Vec<MdxHeading { level, text, line }>`
     plus `exports: Vec<MdxExport { name, line }>` extracted from `export const/let/var/function/
     class/interface/type/enum/namespace/default`, `export { A, B as C }` (exported name used),
     deduplicated, ignoring `export * from ...`. Anonymous default exports report `"default"`.

3. **Zero-config JS/TS LSP argv**
   - `build_js_lsp_argv(choice, workspace_root) -> Vec<str>` for `LspServerChoice`:
     - `.Vtsls` -> `vtsls --stdio`
     - `.TypescriptLanguageServer` -> `typescript-language-server --stdio`
     - `.Biome` -> `biome lsp-proxy`
     - `.Eslint` -> `vscode-eslint-language-server --stdio`
   - With a non-empty `workspace_root`, argv[0] resolves to
     `<workspace_root>/node_modules/.bin/<server>`; otherwise the bare PATH command. Every
     argument is a separate argv element (no shell string).

4. **Node/V8 inspector debugger plan & CDP<->DAP translation**
   - `JsDebugConfig { program, args, cwd, runtime_executable = "node", port = 9229,
     source_maps = true, stop_on_entry = false, env: Vec<JsEnvVar { name, value }> }`.
   - `build_node_inspect_argv(cfg) -> Result<Vec<str>, JsToolingError>` validates port,
     runtime executable (no control/whitespace/shell metacharacters or leading `-`), program
     (non-empty, no control characters, not option-like), args/cwd (no control characters),
     and env names (`[A-Za-z_][A-Za-z0-9_]*`). Emits
     `[runtime, "--inspect=<port>" | "--inspect-brk=<port>", "--enable-source-maps"?, program, args...]`.
     `cwd` and `env` are process launch properties, not argv.
   - `parse_inspector_ws_url(stderr) -> Option<str>` extracts the `ws://` / `wss://` URL after
     `"Debugger listening on "` and validates scheme, host, and port `1..65535`.
   - `cdp_paused_to_dap_event(cdp_json) -> Result<str, JsToolingError>` accepts a full CDP
     `Debugger.paused` event (`{method, params}`) or bare params and returns a DAP `stopped`
     event JSON payload (`seq: 0`, `type: "event"`, `event: "stopped"`, `threadId: 1`,
     `allThreadsStopped: true`, `reason`, `text`, and `description` from `data` for exceptions).
     `cdp_reason_to_dap(reason)` exposes the V8->DAP reason map (breakpoint, step, exception,
     pause, instrumentation, other).
   - `dap_set_breakpoint_to_cdp(dap_args_json) -> Result<Vec<str>, JsToolingError>` translates
     DAP `setBreakpoints` arguments (`source.path` + `breakpoints` or `lines` fallback) into
     one CDP `Debugger.setBreakpointByUrl` command JSON per breakpoint, converting 1-based DAP
     line/column to 0-based CDP `lineNumber` / `columnNumber` and carrying optional `condition`.
     Request ids start at 1 per call.
   - `file_url_from_path(path) -> str` converts POSIX/Windows/relative paths to percent-encoded
     `file://` URLs and passes existing `file://` URLs through.

## API summary (`namespace aorta.jstooling`)

- Types: `JsToolingError`, `JsLangKind`, `TsPathMapping`, `TsProjectConfig`, `PackageScript`,
  `NodeProjectInfo`, `MdxKind`, `MdxSpan`, `MdxHeading`, `MdxExport`, `MdxOutline`,
  `LspServerChoice`, `JsEnvVar`, `JsDebugConfig`.
- Functions: `detect_js_lang`, `parse_tsconfig_jsonc`, `parse_package_scripts`,
  `tokenize_mdx`, `mdx_outline`, `build_js_lsp_argv`, `build_node_inspect_argv`,
  `parse_inspector_ws_url`, `cdp_paused_to_dap_event`, `cdp_reason_to_dap`,
  `dap_set_breakpoint_to_cdp`, `file_url_from_path`, plus methods `JsToolingError.message`,
  `TsProjectConfig.path_targets`, `NodeProjectInfo.script`.

All public data types are plain owned values; nothing linear or handle-bearing is exposed.

## Verification

```sh
compiler/blood check mods/jstooling --db <path>/Aorta-public/db/w19-jstooling
compiler/blood test mods/jstooling --engine native --db <path>/Aorta-public/db/w19-jstooling
```

24 native tests cover language detection, JSONC tsconfig parsing/errors, package.json
script/framework detection, MDX frontmatter/ESM/JSX/fence/prose tokenization and outline,
LSP argv planning, Node inspector argv validation, stderr `ws://` extraction, and CDP<->DAP
translation (including file URL encoding and malformed input rejection).
