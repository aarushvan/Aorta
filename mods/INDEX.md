# Aorta modules integration map

> **Historical snapshot.** This list is from an earlier review. The current module map (108 folders in `mods/`: 94 linked directly through `app/package.blood`, 1 transitive, 13 headless ports awaiting UI wiring) is in the [README](../README.md#module-map).

Concise map of all 75 folders in `mods/`, grouped by integration status against `app/package.blood`.
Test counts are taken from `.blood/dashboard/<name>.json` (`passed/picked`, `failed`, `code`).

- **Linked into the app:** 13
- **Tested and ready to wire:** 62
- **Not ready:** 0

## Linked into the app (13)

- `cursors` — Multiple selections and multi-cursor editing as plain Blood values, snapped to extended grapheme cluster boundaries. — tests: 14/14 passed (dashboard) — linked: yes
- `encoding` — Detection, strict decoding and lossless re-encoding of text files (pure functions over bytes and UTF-8 text). — tests: 41/41 passed (dashboard) — linked: yes
- `fileindex` — Incremental, cancellable Quick Open file index replacing the blocking walk in `app/palette.blood`. — tests: 7/7 passed (dashboard) — linked: yes
- `graphemes` — Grapheme-aware cursor movement and deletion boundaries following UAX #29. — tests: 12/12 passed (dashboard) — linked: yes
- `ignore` — Hierarchical `.gitignore` parsing and matching with negation, globstar, character classes and directory pruning. — tests: 9/9 passed (dashboard) — linked: yes
- `palette` — (no `README.md`) — tests: 57/57 passed (dashboard) — linked: yes
- `search` — Background file index (Quick Open), workspace text search, replacement preview and safe replacement. — tests: 176/176 passed (dashboard) — linked: yes
- `signature` — Signature help for Blood source without a language server, with overload matching and caret-anchored popup. — tests: 16/16 passed (dashboard) — linked: yes
- `sortlines` — Natural line sorting, dedupe and related line-range edits. — tests: 16/16 passed (dashboard) — linked: yes
- `term` — Integrated terminal: tabs of shells drawn by `ui.terminal` and run by `pty` in a background task. — tests: 141/141 passed (dashboard) — linked: yes
- `termfind` — Literal find-in-terminal over scrollback and viewport with soft-wrapped spans and wrap-around navigation. — tests: 11/11 passed (dashboard) — linked: yes
- `themes` — Editor palette: 14 built-in themes and conversion of themes imported by `aorta.vscode`. — tests: 17/17 passed (dashboard) — linked: yes
- `vscode` — Data-only VS Code import: JSONC parser and color theme importer with extension discovery and scope matching. — tests: 13/13 passed (dashboard) — linked: yes

## Tested and ready to wire (62)

- `autosave` — Pure autosave scheduling for buffers (typing delay, focus loss, window change) with stale-write and retry guards. — tests: 53/53 passed (dashboard) — linked: no
- `bindings` — Reads VS Code `keybindings.json` (JSONC) into shortcut actions with chords, modifiers and basic `when` clauses. — tests: 13/13 passed (dashboard) — linked: no
- `blame` — Git blame parser (`--line-porcelain`), current-row annotation, per-file cache and read-only background worker. — tests: 6/6 passed (dashboard) — linked: no
- `bookmarks` — Per-document line bookmarks: toggle, query, list, wrap-around jump, remap after edits and clear. — tests: 29/29 passed (dashboard) — linked: no
- `boxselect` — Column (rectangular) selection, virtual spaces and rectangular paste with tabs. — tests: 16/16 passed (dashboard) — linked: no
- `breakpoints` — Per-file breakpoints: add, remove, toggle, enable/disable, conditions, ordered listing and edit adjustment. — tests: 15/15 passed (dashboard) — linked: no
- `buildlog` — Clickable compiler error parser for MSVC, GCC/Clang/MinGW and rustc-style diagnostics. — tests: 20/20 passed (dashboard) — linked: no
- `casechange` — Case conversion commands for identifiers and selections: camel, snake, kebab, pascal and title. — tests: 16/16 passed (dashboard) — linked: no
- `chrome` — Window pieces around the editor: empty state, stopping dialogs, notices and context menu (`ui.app` / `ui.View`). — tests: 29/29 passed (dashboard) — linked: no
- `cli` — Desktop launch-argument parser: files/folders, `--goto`, `--diff`, `--new-window`/`-n` and Windows/POSIX paths. — tests: 16/16 passed (dashboard) — linked: no
- `compare` — Side-by-side text compare model: aligned rows, intra-line changed byte ranges and wrap-around hunk navigation. — tests: 31/31 passed (dashboard) — linked: no
- `complete` — Autocomplete without a language server: buffer word/symbol index, snippets, ranked candidates and popup view. — tests: 154/154 passed (dashboard) — linked: no
- `debugwire` — Debug Adapter Protocol wire framing, outgoing request sequence tracking and response/event dispatch. — tests: 24/24 passed (dashboard) — linked: no
- `editorconfig` — Hierarchical `.editorconfig` INI parsing, section glob matching and property resolution. — tests: 15/15 passed (dashboard) — linked: no
- `extensions` — Data-only local extension manifest discovery (`package.json` summaries; nothing executed). — tests: 6/6 passed (dashboard) — linked: no
- `files` — Safe Windows file-explorer operations: create, rename, move, duplicate and recycle via `shell32`. — tests: 28/28 passed (dashboard) — linked: no
- `findhistory` — Most-recently-used history for the in-file Find/Replace bar with per-query flags and draft restoration. — tests: 18/18 passed (dashboard) — linked: no
- `formatters` — Pure format-on-save and range-formatting orchestration with revision checks and cursor preservation. — tests: 18/18 passed (dashboard) — linked: no
- `git` — Source control over installed Git: discovery, status, staging, commits, branches, diffs, gutter marks and sidebar state. — tests: 25/25 passed (dashboard) — linked: no
- `highlight` — Incremental Blood syntax highlighting: row-cached lexer with multi-line state and viewport token runs. — tests: 21/21 passed (dashboard) — linked: no
- `history` — Local per-file snapshot timelines stored in a caller-provided directory. — tests: 13/13 passed (dashboard) — linked: no
- `indentdetect` — Detect space vs. tab indentation and tab size from a bounded sample of leading non-blank lines. — tests: 13/13 passed (dashboard) — linked: no
- `inlay` — LSP inlay hints decoding, position conversion, display-cell layout, hit testing and painting. — tests: 10/10 passed (dashboard) — linked: no
- `jobs` — Trusted workspace tasks: definitions, trust book, non-blocking process launcher, capture and cancellation. — tests: 12/12 passed (dashboard) — linked: no
- `launchconfig` — Read-only VS Code `launch.json` parser describing launch configurations without executing anything. — tests: 23/23 passed (dashboard) — linked: no
- `linejoin` — Join lines and split at selections with mapped selections and exact undo ranges. — tests: 20/20 passed (dashboard) — linked: no
- `linkededit` — Linked edit (paired tag rename) for HTML, XML and JSX-style markup. — tests: 18/18 passed (dashboard) — linked: no
- `live` — External-change detection for open folders and files on `pkg/watch`, with debouncing and conflict classification. — tests: 9/9 passed (dashboard) — linked: no
- `locations` — LSP `file:` URI conversion for Windows drive/UNC paths, POSIX paths and UTF-8 percent encoding. — tests: 9/9 passed (dashboard) — linked: no
- `lsp` — Language server client: JSON-RPC over stdio, document sync, diagnostics and navigation/edit requests. — tests: 10/10 passed (dashboard) — linked: no
- `merge` — Interactive merge-conflict model for Git conflict markers (`<<<<<<<`, `|||||||`, `=======`, `>>>>>>>`). — tests: 17/17 passed (dashboard) — linked: no
- `minimap` — Large-document overview downsampling into blocks with viewport and pointer-to-row mapping. — tests: 25/25 passed (dashboard) — linked: no
- `nesting` — Blood Explorer file nesting from VS Code-style `explorer.fileNesting.patterns`. — tests: 15/15 passed (dashboard) — linked: no
- `outline` — Hierarchical symbol outline for the open buffer: extract, flatten, filter and navigate. — tests: 31/31 passed (dashboard) — linked: no
- `paste` — Clipboard paste normalization: indentation matching, multi-selection distribution and line-ending preservation. — tests: 18/18 passed (dashboard) — linked: no
- `pathlinks` — Workspace file link detection and safe resolution for Ctrl+click jump targets. — tests: 11/11 passed (dashboard) — linked: no
- `peek` — Peek references modal overlay model grouped by file with keyboard cycling and source context preview. — tests: 13/13 passed (dashboard) — linked: no
- `preferences` — Import shared editor preferences from a VS Code `settings.json` file. — tests: 12/12 passed (dashboard) — linked: no
- `preview` — Native Markdown preview: parses untrusted Markdown into a block tree and draws with `ui.app` / `ui.View`. — tests: 49/49 passed (dashboard) — linked: no
- `problems` — Problems panel model: diagnostics per file, severity/query filtering, grouping and wrap-around navigation. — tests: 20/20 passed (dashboard) — linked: no
- `quickfix` — Quick-fix menu model for LSP code actions: kind filtering, preferred ordering and stale-reply rejection. — tests: 16/16 passed (dashboard) — linked: no
- `regexfind` — Bounded, line-oriented regular-expression find, capture groups and replacement preview over `pkg/regex`. — tests: 18/18 passed (dashboard) — linked: no
- `roots` — Read-only multi-root VS Code `.code-workspace` loading (folders, aliases, dedupe, exclusions). — tests: 27/27 passed (dashboard) — linked: no
- `rope` — Chunked UTF-8 text rope (8–16 KiB chunks) for large files with cached byte and newline counts. — tests: 14/14 passed (dashboard) — linked: no
- `scale` — UI zoom level state and keyboard shortcut handling. — tests: 15/15 passed (dashboard) — linked: no
- `selection` — Syntax-aware expand/shrink selection over document text and anchor/head pair. — tests: 15/15 passed (dashboard) — linked: no
- `semantic` — LSP semantic tokens: legend/capability decoding, full/delta application and Blood lexer overlay. — tests: 18/18 passed (dashboard) — linked: no
- `splits` — Editor group split layout and state: binary tree of groups, active tracking, focus cycling and pane rects. — tests: 28/28 passed (dashboard) — linked: no
- `ssh` — OpenSSH client config parser, alias resolver and safe user-triggered launch request builder. — tests: 12/12 passed (dashboard) — linked: no
- `sticky` — Sticky scroll scope computation mapping document lines and viewport to pinned scope headers. — tests: 25/25 passed (dashboard) — linked: no
- `store` — Crash recovery, session restore, recent lists and hand-edited settings with atomic writes and `store.lock`. — tests: 45/45 passed (dashboard) — linked: no
- `surround` — Wrap, unwrap and change selections with quotes, brackets or HTML/XML-style tags. — tests: 15/15 passed (dashboard) — linked: no
- `sync` — Local export and import of versioned JSON editor preference profiles (no network/cloud). — tests: 11/11 passed (dashboard) — linked: no
- `tabgroups` — Tab strip state: pinned tabs, reusable preview tab, dirty tracking, drag reordering and reopen-closed stack. — tests: 33/33 passed (dashboard) — linked: no
- `tablabels` — Short tab labels disambiguating duplicate file names with shortest unique parent directory suffix. — tests: 18/18 passed (dashboard) — linked: no
- `testtree` — Test explorer model: suites/cases with status, duration, filtered tree, selection and rerun plans. — tests: 11/11 passed (dashboard) — linked: no
- `todos` — TODO/FIXME comment index for Blood `//` and `///` comments with filtering and wrap-around navigation. — tests: 14/14 passed (dashboard) — linked: no
- `undo` — Grouped undo/redo journal over exact UTF-8 byte splices. — tests: 24/24 passed (dashboard) — linked: no
- `whenexpr` — VS Code `when` clause (context key expression) parser and evaluator. — tests: 13/13 passed (dashboard) — linked: no
- `wordpart` — Subword movement and deletion across camelCase and snake_case parts. — tests: 19/19 passed (dashboard) — linked: no
- `workspaceedit` — Preview of an LSP workspace edit for symbol rename with UTF-16 validation and overlap refusal. — tests: 18/18 passed (dashboard) — linked: no
- `wrap` — Soft wrap layout with hanging indent, logical/visual cursor mapping, tabs and grapheme boundaries. — tests: 24/24 passed (dashboard) — linked: no

## Not ready (0)

None. Every module directory in `mods/` has a passing dashboard record (`failed: 0`, `code: 0`).
