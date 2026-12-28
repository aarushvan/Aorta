# aorta.roots

Multi-root VS Code `.code-workspace` loading for Aorta: local folder roots, aliases, duplicate
root removal and workspace exclusion rules. It is read-only data loading: `tasks`, `launch`,
`extensions` and every other top-level section except `folders` and `settings` are reported in
`Workspace.ignored` and never executed, evaluated, resolved or downloaded. No process, task or
extension host is started by anything in this package.

All code is in `namespace aorta.roots` (`mods/roots/roots.blood`, `mods/roots/jsonc.blood`,
`mods/roots/roots_tests.blood`). `jsonc.blood` is a self-contained JSONC reader with the same
rules as the profile importer: BOM, `//` and `/* */` comments, trailing commas, escaped strings
and surrogate pairs, duplicate keys with the last one winning, depth limit 64, and 1-based
line/byte-column errors.

## What works

- **Workspace loading**: `load_workspace(path)` reads one `.code-workspace` file and resolves
  each local `folders[].path` relative to the directory containing the workspace file. It never
  fails and never writes. A missing/unreadable/invalid file or invalid UTF-8 gives an empty
  workspace with one problem. `parse_workspace(text, workspace_file)` does the same parsing
  without touching the filesystem (handy for tests or already-read text).
- **Folders and aliases**: each valid entry gives a `Folder` with an absolute, `/`-separated
  normalized `path`, the original `raw_path`, `name` (trimmed `"name"` alias when non-empty, else
  the folder basename), `alias: bool` saying whether `name` was explicit, and a unique `label`.
  When names collide (two aliases, two equal basenames, or an alias equal to another folder's
  basename), `label` gets ` (2)`, ` (3)`, ... while `name` stays as written. Order follows the
  workspace file.
- **Duplicate roots**: roots are compared after lexical normalization and ASCII
  case-insensitive comparison (`path_key`), so `app`, `./app/`, `sub/../app`,
  `C:\WORK\TEAM\APP\` and a matching absolute path are one root. The first entry is kept with
  its alias; every later entry is recorded in `Workspace.duplicates` as
  `Duplicate { index, path, name, first }` (`index` is the zero-based position in the original
  `folders` list, `name` the requested alias or basename, `first` the kept active index) and is
  not added to `folders`.
- **Unsupported/skipped entries** (excluded from active roots, each with a problem): non-object
  folder entries, entries with only a `"uri"` (remote folders are not supported), missing or
  empty `"path"`, non-string `"path"`. A non-string or blank `"name"` falls back to the basename
  and reports a problem only for a non-string; blank strings are treated as no alias. Bad folder
  entries never stop later valid roots.
- **Existence check**: `load_workspace` checks each active root with `std.sys.Fs.exists`. A
  missing root stays in `folders` with `exists == false` and adds a problem; the app decides
  whether to show it disabled or hide it. `parse_workspace` assumes `exists == true`.
- **Exclusion handling**: reads `settings["files.exclude"]` and `settings["search.exclude"]` as
  ordered `Vec<ExcludeRule { pattern, exclude }>`. Values must be `true` (hide) or `false`
  (re-include). Rules apply in file order, the last matching rule decides, and nothing matches
  by default. Conditional objects such as `{ "**/docs": { "when": "..." } }` and non-boolean
  values are ignored with a problem. `files.exclude` only affects file-tree queries;
  `search.exclude` only affects search queries; the two lists are independent.
- **Glob syntax** (`pattern_matches`): `*` and `?` stay inside one path segment, `**` as a
  whole segment spans zero or more segments (`a/**/c` matches `a/c`), `[abc]`, `[a-z]`,
  `[!a]`/`[^a]` classes, `{a,b}` alternation (nested/repeated, capped at 64), backslashes become
  `/`, repeated `/` collapse. A pattern without `/` matches any one path segment anywhere
  (`*.log`, `node_modules`, `cache?`), so it also matches directories and their contents. A
  pattern with `/` is relative to the folder root. A leading `/` or `./` anchors even a
  single-segment pattern. A trailing `/` is dropped. A pattern matching a directory also
  excludes everything below it, whether called for the directory or a descendant file. Matching
  is ASCII case-insensitive (Windows semantics). Empty patterns and empty paths never match.
- **Root ownership**: `Workspace.root_of(abs_path)` returns the active folder containing an
  absolute path, choosing the longest matching root when roots are nested. `path_relative` returns
  the `/`-separated path inside a root (or None). `is_excluded_path` /
  `is_search_excluded_path` look up the owning root and test the relative path; paths outside
  every root are never excluded.
- **Problems**: `Problem { line, column, message }`; `Problem.text(p, file)` formats
  `file:line:column: message` for JSONC syntax errors and `file: message` for semantic problems.
  Semantic problems use line/column 0. `Workspace.is_clean()` is true when `problems` is empty.
- **State**: every value (`Workspace`, `Folder`, `Duplicate`, `ExcludeRule`, `Problem`,
  `Vec<str>`) is owned plain data with no view, slice, closure, bare `fn` or linear handle.
  A loaded `Workspace` therefore fits the `S` type of `ui.app.Runner.next` (`std.Storable`).
  Nothing needs to live outside `S`.

## Public API

Types: `Workspace { file, dir, folders, duplicates, file_excludes, search_excludes, ignored,
problems }`, `Folder { path, name, label, raw_path, alias, exists }`,
`Duplicate { index, path, name, first }`, `ExcludeRule { pattern, exclude }`,
`Problem { line, column, message }`.

Loading and parsing:

- `load_workspace(path: str) -> Workspace needs { std.sys.Fs }` — never fails, never writes.
- `parse_workspace(text: str, workspace_file: str) -> Workspace` — pure.
- `Workspace.is_clean(w) -> bool`
- `Problem.text(p, file) -> str`

Path helpers (pure, no filesystem lookup):

- `slash_path(path) -> str`
- `is_absolute(path) -> bool`
- `normalize_path(path) -> str` — `/` separators, uppercase drive, `.`/`..` collapsed.
- `join_path(base, rel) -> str`
- `parent_dir(path) -> str`, `base_name(path) -> str`
- `path_key(path) -> str` — normalized + ASCII lowercase, used for duplicate detection.
- `path_relative(root, path) -> Option<str>` — case-insensitive containment, original case kept.
- `lower_ascii(s) -> str`

Exclusions and queries (pure):

- `pattern_matches(pattern: str, rel_path: str) -> bool`
- `is_excluded(rules: [ExcludeRule], rel_path: str, _is_dir: bool) -> bool`
- `Workspace.is_file_excluded(w, folder: u64, rel_path: str, is_dir: bool) -> bool`
- `Workspace.is_search_excluded(w, folder: u64, rel_path: str, is_dir: bool) -> bool`
- `Workspace.root_of(w, abs_path: str) -> Option<u64>`
- `Workspace.is_excluded_path(w, abs_path: str, is_dir: bool) -> bool`
- `Workspace.is_search_excluded_path(w, abs_path: str, is_dir: bool) -> bool`

`folder` arguments are active indices into `Workspace.folders`; an out-of-range index is never
excluded.

## Exact calls in the app

No call in this package is needed each frame or on input, and there is nothing to close on exit.

- **On startup / Open Workspace (once, not per frame)**: after the user picks or opens a
  `.code-workspace` file, call `let ws = aorta.roots.load_workspace(path)`. Keep `ws` in the
  app's `S` state (it is `std.Storable`). For each `ws.folders[i]` with `exists == true`, open
  the folder root at `folders[i].path`; use `folders[i].label` for the explorer heading and
  `folders[i].name` where the VS Code alias itself is wanted. Show `Problem.text(p, ws.file)` for
  each `p` in `ws.problems` and optionally mention `ws.duplicates` (later duplicate entries were
  skipped in favour of `first`) and `ws.ignored` (sections deliberately not run).
- **When listing a folder in the explorer**: for each relative path under root `i`, skip it when
  `ws.is_file_excluded(i, rel_path, is_dir)` is true. For an absolute path use
  `ws.is_excluded_path(abs_path, is_dir)`.
- **When indexing or searching the workspace**: for each file under root `i`, skip it when
  `ws.is_search_excluded(i, rel_path, false)` is true; use `ws.is_search_excluded_path` when only
  an absolute path is known. To map any opened absolute file to its root and relative path, call
  `ws.root_of(abs_path)` and `aorta.roots.path_relative(ws.folders[i].path, abs_path)`; use the
  returned root index for the folder label and tooltip.
- **On a workspace folder edit / reload**: call `load_workspace(path)` again and replace the
  stored `Workspace`; nothing else is retained. On a workspace file's `settings` change, reload.
- **On exit**: nothing.
- **App lane changes needed (not made here)**: add `Dep { name: "aorta.roots" }` to the app
  package, add `mods/roots` to the workspace as usual, add a workspace-open action that calls
  `load_workspace`, and route explorer/search filtering through the calls above. `app/` was not
  edited by this module.

## Test command and real output

From `Aorta/`:

```
powershell -NoProfile -ExecutionPolicy Bypass -File tools\hb.ps1 -Lane roots check mods/roots
powershell -NoProfile -ExecutionPolicy Bypass -File tools\hb.ps1 -Lane roots test mods/roots --engine native
```

Output:

```
ok: check
query-v2 test scope=reaching
ok listed=0 picked=15 executed=15 passed=15 failed=0 skipped=0 refused=0
```

The 15 native tests cover: JSONC comments/BOM/trailing commas/escapes/duplicates/depth/errors
(5 tests carried in `jsonc.blood`); a real workspace fixture with aliases, relative and
backslash paths and ignored `tasks`/`launch`/`extensions`; alias trimming and label collision
suffixes; duplicate roots in relative, `./`, `..`, absolute and case variants with the first
root kept; skipped URI/missing/empty/wrong-typed folder entries; missing or misshapen
`folders`/`settings`; malformed syntax line/column reporting; file and search exclusion patterns
including directories, braces, character classes, re-inclusion, conditional/non-boolean
rejection and last-rule-wins; glob edge cases and anchoring; path normalization, parent/base
names, relative paths and longest-root ownership for nested roots; and `load_workspace` against
a temporary directory checking existing roots, missing roots, duplicates, ignored tasks,
untouched file bytes and the unreadable-file error. Temporary folders are created under the
system temp directory and removed on exit. No test starts a process, task, extension or network
connection, and no test touches real user files.

## Known gaps

- `folders[].uri` (remote, virtual or non-file URI folders) is not supported; such entries are
  skipped with a problem. Only local `folders[].path` entries are loaded. `remoteAuthority` and
  other remote workspace fields are ignored like any other unknown top-level section.
- Conditional exclusions (`{ "when": ... }` objects) are not evaluated; they are reported and
  ignored. `files.exclude`/`search.exclude` per-folder `.vscode/settings.json`, `files.watcherExclude`,
  `search.followSymlinks`, `useIgnoreFiles` and default VS Code excludes are not loaded here.
- Path normalization is lexical: `..`, separators, drive letter and ASCII case are handled
  without following symlinks or resolving 8.3 short names/UNC aliases, so two different spellings
  that only the filesystem knows are the same root are not detected as duplicates. Linux
  case-sensitive roots are also compared case-insensitively (this is intended for Windows).
- Alias uniqueness is display-only (`label`); `name` keeps the exact alias. There is no UI, no
  explorer tree and no search integration in this module; drawing and opening roots stays in
  `app/`.
- The JSONC reader decodes strings, numbers and nesting but the workspace loader only consumes
  `folders[].path`, `folders[].name` and `settings["files.exclude"]` /
  `settings["search.exclude"]`. Other `settings` values (editor preferences, terminal, tasks)
  are left untouched for other importers; `aorta.preferences` remains the owner of editor
  settings.
- Exclusion globs are a practical subset of VS Code's matcher: no extglob (`!(...)`, `@(...)`),
  no escaping of literal `*`/`?`/`{`/`[` in patterns, no per-pattern case flag, and brace
  expansion is capped at 64 alternatives. Non-ASCII case folding is not performed.
- Problems for semantic folder/exclusion errors do not carry a line/column because the JSON tree
  does not retain member positions; only JSONC syntax errors have exact positions.
