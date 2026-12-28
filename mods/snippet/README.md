# aorta.snippet

Snippets with tab stops, placeholders, nested placeholders, choices, variables and transforms,
plus JSONC snippet files, scope/prefix selection, a snippet registry/service and the app's
session/picker/choice UI. Ported from VS Code 1.151.0 (MIT):

- `src/vs/editor/contrib/snippet/browser/snippetParser.ts`
- `src/vs/editor/contrib/snippet/browser/snippetSession.ts`
- `src/vs/editor/contrib/snippet/browser/snippetVariables.ts`
- `src/vs/editor/contrib/snippet/browser/snippetSession.css` (colours taken from
  `platform/theme/common/colors/editorColors.ts`)
- `src/vs/workbench/contrib/snippets/browser/snippetsFile.ts`, `snippetsService.ts`,
  `snippetPicker.ts`, `commands/configureSnippets.ts`, `commands/fileTemplateSnippets.ts`

## What works

- **Parser** (`parser.blood`): scanner and full grammar (`$1`, `${1}`, `${1:default}`,
  `${1|a,b|}`, `$foo`, `${foo:default}`, nesting, default and mirror inheritance, conditional
  placeholders), regex transforms with format strings and `upcase`, `downcase`, `capitalize`,
  `pascalcase`, `camelcase`, `kebabcase`, `snakecase` (Unicode-aware), toTextmateString and
  identity round-trip, bogus-variable rewrite, `asInsertText`, `escape`, `guessNeedsClipboard`.
  The upstream parent-pointer marker tree is an arena (`SnippetAst.nodes`) so everything is plain
  owned data that fits `std.Storable`.
- **Variables** (`variables.blood`): file/path (`TM_FILENAME`, `TM_FILENAME_BASE`,
  `TM_DIRECTORY`, `TM_DIRECTORY_BASE`, `TM_FILEPATH`, `RELATIVE_FILEPATH`), selection/line/cursor
  (`SELECTION`, `TM_SELECTED_TEXT` with multiline indentation fix, `TM_CURRENT_LINE`,
  `TM_CURRENT_WORD`, `TM_LINE_INDEX`, `TM_LINE_NUMBER`, `CURSOR_INDEX`, `CURSOR_NUMBER`),
  `CLIPBOARD` with spread lines, comment tokens by language (`LINE_COMMENT`,
  `BLOCK_COMMENT_START/END`), time (`CURRENT_*`, deterministic from a Unix ms timestamp + offset),
  workspace (`WORKSPACE_NAME`, `WORKSPACE_FOLDER`), random (`RANDOM`, `RANDOM_HEX`, `UUID`).
- **Session** (`session.blood`): insertion from one or more selections with overwrite
  before/after, whitespace/indentation adjustment, linked tab stops across mirrors, several
  cursors/snippets, nesting sessions, transforms applied when leaving a stop, indentation of
  transformed lines, tab stops that collapse/skip, final tabstop not growing, nested `merge` with
  index renormalisation and mirror preservation, `isSelectionWithinPlaceholders`,
  `getEnclosingRange`, `activeChoice`, `createEditsAndSnippetsFromEdits` (gaps, per-edit
  variables, cross-edit placeholder backfill).
- **Files/service** (`files.blood`): JSONC snippet files with `//` and `/* */` comments and
  trailing commas, `scope` lists, array/string `prefix` and `body`, descriptions, `isFileTemplate`,
  `include`/`exclude` glob filters (path or filename patterns, `**`, `*`, `?`, `{a,b}`, classes),
  `SnippetFile.select` language and nested language scopes, `SnippetsService` loading from a user
  snippets folder (`<lang>.json` + `*.code-snippets`) and workspace `.vscode`, enablement,
  recency sorting, source/name ordering, file-template and selection filters, picker entries,
  `getNonWhitespacePrefix`, `promoteActiveLanguage`, and the snippet-file template text.

## Public API (`namespace aorta.snippet`)

- Parser: `Scanner.text/next/token_text`, `parse`, `parse_default`, `parse_fragment`,
  `ensure_final_tabstop`, `as_insert_text`, `escape`, `guess_needs_clipboard`,
  `SnippetAst.kind/text/index/children/options/transform/placeholders/placeholders_sorted/
  walk_ids/offset/full_len/enclosing_placeholders/replace/to_string/to_textmate_string/
  deep_clone`, `valid_regex_flags`, `compile_js_regex`, `transform_resolve`, `format_resolve`.
- Variables: `VarContext`, `WorkspaceInfo`, `workspace_none/single_folder/from_config`,
  `TimeVars`, `time_vars_from_unix_ms`, `resolve_time_var`, `resolve_variables`,
  `resolve_variable_value`, `comments_for_language`, `is_known_variable`.
- Session: `Sel`, `TextEdit`, `InsertOptions`, `InsertOutcome`, `MoveOutcome`, `MergeOutcome`,
  `ChoiceInfo`, `Session.insert/next/prev/reselect/merge/is_at_first_placeholder/
  is_at_last_placeholder/has_placeholder/has_choice/active_choice/active_ranges/active_placeholder_count/
  is_selection_within_placeholders/get_enclosing_range/on_edit`, `OneSnippet.has_placeholder/
  is_trivial_snippet`, `normalize_indentation`, `adjust_whitespace`, `adjust_selection`,
  `apply_sequential`, `apply_simultaneous`, `create_edits_from_edits` (`SnippetEdit`).
- Files: `Snippet.new/make_full/needs_clipboard/is_file_included`, `SnippetFile.select/
  from_disk/parse_snippet_file`, `SnippetsService.new/add_file/add_text/add_disk/load_folder/
  load_workspace/is_enabled/update_enablement/update_usage_timestamp/get_snippets_sync/
  pick_snippets/surround_snippets`, `Pick`, `GetOptions`, `promote_active_language`,
  `get_non_whitespace_prefix`, `get_non_whitespace_prefix_bytes`, `apply_file_template`,
  `snippet_file_template`.

## State placement

All state is owned `str`/`Vec`/numbers/enums (`std.Storable`). No handles, processes or windows
must live outside the app's `S`. `Session` stores absolute byte ranges and updates them
incrementally through `Session.on_edit(start, old_end, inserted_len)` on every document edit, so
nothing scans the file per keystroke.

## App integration (`app/snippet.blood`)

- State: `App.snip: SnipState` (service, session, active flag, buffer id, picker state, choice
  list). `App.snippet_settle()` runs from `App.settle`; `App.snippet_cancel()` on editor press.
- Input: `App.snippet_key(key, mods)` (Tab / Shift+Tab while a session is active; Tab after a
  snippet prefix when idle; Up/Down/Enter in a choice list), `App.snippet_before_type(text)`
  (typing in linked mirror stops updates every active range), `App.snippet_after_edit(at, removed,
  inserted)` / `App.snippet_after_key(...)` forward document edits to `Session.on_edit`, and
  `App.snippet_escape()` ends a picker, choice list or session.
- Drawing: `App.draw_snippet_row(...)` paints placeholder backgrounds
  (`editor.snippetTabstopHighlightBackground`: dark `rgba(124,124,124,.3)`, light
  `rgba(10,50,100,.2)`) and the final tabstop 1px border (`#525252` dark,
  `rgba(10,50,100,.5)` light); `App.snippet_root_keys(v)` registers picker/choice keys;
  `App.draw_snippets(v)` draws the quick-pick list and the choice list.
- Commands: `editor.action.insertSnippet` (`Insert Snippet`), `editor.action.surroundWithSnippet`
  (`Surround with Snippet...`), `workbench.action.openSnippets` (`Configure Snippets`). User
  snippets are read from `<AORTA_DATA_DIR or data folder>/snippets`; workspace snippets from
  `<root>/.vscode/*.code-snippets`, read as data only.
- Completion popup: `show_complete` loads scoped snippets from the service;
  `App.snippet_accept_commit(commit)` starts the new session for legacy snippet commits (returns
  false to fall back when no template matches). The new suggestions popup's
  `App.suggest_commit_snippet` calls `App.snippet_insert_commit(start, end, template)`, which
  replaces the prefix before `end` (overwriteBefore = end - start) with the template and starts a
  session.
- Other features (suggestions popup, LSP): call
  `App.insert_snippet_range(start, end, template) -> bool` to insert a snippet template replacing
  `[start, end)` and start a session (selection variables see `[start, end)`; for a completion
  prefix use `App.snippet_insert_commit(start, end, template)`).

## Tests

Command: `tools\hb.ps1 -Lane snippet -Mods vscode test mods/snippet --engine native`

- Ported and passing (`snippetParser.test.ts`, 43 tests): Scanner; escaped; text; TM text;
  placeholder; literal code; variables/tabstop; defaults; variable and placeholder transforms;
  forward-slash escapes #36715/#37562; choices; choice escapes #31521; toTextmateString and
  identity; choice marker; backslash in choice #58494; only textmate; real world; transform
  example; default placeholder values (+transform); repeated placeholder #31040; backspace escape
  #16212; colon value #16717; incomplete placeholder; marker#len; parent node;
  enclosingPlaceholders; offset; placeholders; replace 1/2 and 2/2; order #28185; deep nesting
  #28983/#30407; `${0|choice|}` #31599; FormatString resolve; Unicode transforms; `$$` #55627;
  #33147; #37702; #40570; #51769; transform serialization; #53144; #52931; #58736; #65412;
  #78883; #80394; #152553; #180132.
- Ported and passing (`snippetSession.test.ts`, 47 tests): every test in the file including all
  `createEditsAndSnippetsFromEdits` subtests. Adaptations: line/column selections are converted
  to byte offsets with VS Code's column clamping; repeated identical selections are normalised
  like the editor does; the two-session nested test forwards edits to the first session; the
  "decorations missing" test uses `Session.drop_ranges()`.
- Ported and passing (`snippetFile.test.ts` 4, `snippetsRegistry.test.ts` 4,
  `snippetsRewrite.test.ts` 4, `configureSnippets.test.ts` 2, `fileTemplateSnippets.test.ts` 1,
  `snippetsService.test.ts` getSnippetsSync include/exclude/filename group 4): plus 5 additional
  tests for JSONC comments/prefixes/scopes/array bodies, user language files and extension
  scopes, sorting/enablement/recency/file-template filtering, and surround filtering.
- Left out and why:
  - `snippetController2.old.test.ts`: explicitly skipped by the brief.
  - `snippetController2.test.ts`: tests the editor contribution over VS Code's
    `IActiveCodeEditor`, context keys, quick input and suggest widget; those layers do not exist
    in Blood. The behaviour it covers (Tab/Shift+Tab, Escape, linked typing, choices advancing,
    undo, commands) is covered by the app tests in `app/snippet.blood` and
    `Smoke-Snippets.ps1`; the controller's remaining editor-command wiring is left for the app
    integration.
  - `snippetsService.test.ts` completion-provider tests (33 tests: suggestion triggers, replace
    ranges, eager matching, long lines, PHP `<?php`, hyphen de-indent, etc.): they exercise
    `SnippetCompletionProvider` against VS Code's suggest controller/model (`mods/suggest` /
    `mods/complete`), not the snippet engine, file loader or service selection/ordering, which
    are ported here. Only the `getSnippetsSync` include/exclude/filename group applies to the
    snippet layer and is ported.

## Known gaps

- Snippet choices open a simple choice list (Up/Down, Enter/Tab, click) instead of the suggest
  widget provider; typing to filter choices and per-choice sortText are not implemented.
- `Configure Snippets` reads/writes `<data>/snippets` and opens the created/existing file; it
  does not show per-scope language display names beyond `(id)` and does not watch files between
  commands (the service reloads when the folder/root changes or after Configure).
- Enablement/usage timestamps are kept in memory in `SnipState`; they are not written to disk
  across launches (recency and hide-from-IntelliSense still work within a window).
- Transforms resolve their regex on demand (recompiled per resolution) instead of caching the
  compiled regexp; behaviour matches upstream for the supported regex subset.
