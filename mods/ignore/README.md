# aorta.ignore

Hierarchical `.gitignore` parsing and matching for Aorta: layered files, `!` negation,
`**` globstar, character classes and escapes, trailing-slash directory rules, and directory
pruning that prevents anything below an ignored directory from being re-included.

All code is in `namespace aorta.ignore` (`mods/ignore/ignore.blood`, tests in the same file).
The pure matcher uses only owned plain data (`str`, `Vec`, numbers, booleans), so an `Ignore`
can live in the app's `S` type of `ui.app.Runner.next` (`std.Storable`). Nothing linear or
view-shaped needs to live outside `S`; only the test temp-directory handles are linear and are
closed inside their tests.

## What works

- **Line parsing** (`parse_line`, `parse_rules`): blank lines and `#` comments are skipped;
  `\#` and `\!` are literal; a leading `!` negates (only the first one); unescaped trailing
  spaces are dropped while `\ ` keeps them; trailing `/` makes a rule directory-only; a leading
  `/` or any other `/` (including `\/`) anchors the rule to the `.gitignore`'s directory;
  a pattern with no slash matches the entry name at any depth. LF, CRLF, CR-only lines, a
  missing final newline and a UTF-8 BOM are accepted. `Rule.line` is the 1-based source line.
- **Glob matching** (`**` as a whole path segment):
  - leading `**/foo` matches `foo` and `a/b/foo`;
  - middle `a/**/b` matches `a/b`, `a/x/b` and `a/x/y/b`;
  - trailing `abc/**` matches everything inside `abc` (one or more descendants) but not `abc`
    itself, so `abc` stays traversable and a direct child can still be negated back in;
  - any other stars are ordinary `*` inside one segment: `docs/**.md` does not cross `/`,
    and `foo/***` matches only direct children of `foo`;
  - `*` and `?` work per segment, `[...]` / `[!...]` / `[^...]` classes support ranges and
    escapes, `\` escapes the next character, and an unterminated `[` or lone trailing `\` is
    literal.
- **Case and paths**: matching is ASCII case-insensitive (Windows semantics; non-ASCII bytes
  compare exactly). Caller paths and layer directories accept `/` or `\`, repeated slashes and
  `.` components; paths are relative to the folder whose `.gitignore` files were loaded.
- **Hierarchy**: rules from a `.gitignore` in a deeper directory override rules in shallower
  files; within one file the last matching rule wins. A nested file applies only to entries
  strictly below its directory, never to that directory itself, and its anchored patterns are
  relative to its own directory. A deeper file with no matching rule falls through to its
  parent's layers. Re-adding a layer for the same directory replaces it, regardless of load
  order or directory-name case.
- **Directory pruning**: `is_ignored(ig, path, is_dir)` tests every ancestor as a directory
  first. If one is ignored, the directory and everything below it are ignored, even when a
  later rule or a cached `.gitignore` inside that directory says `!...`. `can_descend` is the
  walker's pruning decision; `allows` is `!is_ignored`. Ignoring only a directory's contents
  (`build/*`) still allows `!build/keep.txt` to re-include a direct child, while an ignored
  subdirectory (`build/sub`) cannot have its children re-included.
- **Filesystem loading**: `load_layer(root, rel_dir)` reads one `.gitignore` without failing;
  `Ignore.load(root)` walks the tree, loads the root and every reachable nested `.gitignore`,
  and prunes ignored directories without reading files under them. `.git` directories and
  symbolic links/junctions are never descended into. Missing/unreadable paths and invalid
  UTF-8 are skipped quietly; nothing is written.

## Public API

Types (all owned data):

- `Rule { pattern, negated, dir_only, anchored, line, .. }`
- `Layer { dir, rules, .. }`
- `Ignore { layers }`

Parsing and layers (pure):

- `parse_line(raw: str, line_no: u64) -> Option<Rule>`
- `parse_rules(text: str) -> Vec<Rule>`
- `Layer.parse(dir: str, text: str) -> Layer`
- `Ignore.empty() -> Ignore`
- `Ignore.set_layer(mut ig: Ignore, dir: str, text: str)` — parse and insert/replace one file
- `Ignore.push_layer(mut ig: Ignore, move layer: Layer)` — insert/replace a prepared layer

Queries (pure, no filesystem access):

- `Ignore.is_ignored(ig: Ignore, rel_path: str, is_dir: bool) -> bool`
- `Ignore.allows(ig: Ignore, rel_path: str, is_dir: bool) -> bool`
- `Ignore.can_descend(ig: Ignore, rel_dir: str) -> bool`

Filesystem loading (`needs { std.sys.Fs }`, never fails, never writes):

- `load_layer(root: str, rel_dir: str) -> Option<Layer>`
- `Ignore.load(root: str) -> Ignore`

## Exact calls in the app

No call in this package is needed each frame or on input, and there is nothing to close on
exit.

- **On opening a folder (once)**: after the folder root is chosen, call
  `let ig = aorta.ignore.Ignore.load(root)` and keep `ig` in the app's `S` state (it is
  `std.Storable`). `load` reads synchronously; for a large repository run it in the existing
  worker/task and store the returned `Ignore` when it arrives. Drop/replace the stored value
  when the folder closes.
- **Per explorer listing**: for each relative path returned/considered under the root, skip it
  when `ig.is_ignored(rel_path, is_dir)` is true (or keep it when `ig.allows(rel_path, is_dir)`
  is true). Before listing a subdirectory, skip the whole subtree when
  `ig.can_descend(rel_dir)` is false; do not list or stat its children. This is the directory
  pruning point.
- **Per search/index walk**: skip files and directories with `ig.is_ignored(rel_path, is_dir)`
  and do not enqueue a directory when `ig.can_descend(rel_dir)` is false. For a directory that
  passes, read its own file with `load_layer(root, rel_dir)` and add it with
  `ig.push_layer(move layer)` before testing its children, then keep the updated `Ignore` for
  subsequent walks.
- **Incremental alternative to `Ignore.load`**: start with `Ignore.empty()`, walk with
  `can_descend` pruning, and at each visited directory call
  `ig.push_layer(move layer)` for a `Some(layer)` from `load_layer(root, rel_dir)`. This avoids
  reading the whole tree up front.
- **When a `.gitignore` is created or edited**: reload with `Ignore.load(root)` for the
  simplest correct result, or call `ig.set_layer(rel_dir, new_text)` for an edited file already
  in memory (`set_layer(rel_dir, "")` clears its rules). Refresh explorer/search results after
  the update.
- **On exit**: nothing; the `Ignore` value is dropped with `S`.

### App lane changes needed (not made here)

- Add `Dep { name: "aorta.ignore" }` to `app/package.blood` and include `mods/ignore` in the
  workspace as usual. The module needs only `std.sys.Fs` for `load`/`load_layer`; all matching
  is pure and needs no capabilities.
- Route `tree_children` in `app/files.blood` and the app's search indexing through
  `is_ignored`/`can_descend`; the module has no UI and does not edit `app/`, `core/`, or
  another module.

## Test command and real output

From `Aorta/`:

```
powershell -NoProfile -ExecutionPolicy Bypass -File tools\hb.ps1 -Lane ignore check mods/ignore
ok: check

powershell -NoProfile -ExecutionPolicy Bypass -File tools\hb.ps1 -Lane ignore test mods/ignore --engine native
ok listed=0 picked=9 executed=9 passed=9 failed=0 skipped=0 refused=0
```

The 9 native tests cover: basic names/anchors/trailing-slash directory rules and path
separators; comments, blanks, negation markers, escaped `#`/`!`, escaped and unescaped trailing
spaces, BOM, CRLF/LF/CR-only lines and line numbers; last-match-wins negation, parent pruning
and `build/*` vs `build/**` re-inclusion; leading/middle/trailing globstar, zero/many segment
matching, ordinary runs of stars, and bare `**`; `?`, character classes, ranges, negation,
unterminated classes, escapes and ASCII case folding; hierarchical overrides, nested anchors,
fallthrough, nested-layer self-exclusion and replacement; hidden layers inside ignored
directories; `Ignore.load` against a real temporary tree with nested/pruned/`.git` folders,
BOM handling, missing folders and untouched files; and `load_layer` for present, missing and
invalid UTF-8 files. Temporary folders are created under the system temp directory and removed
on exit. No test starts a process or touches real user files.

## Known gaps

- Only `.gitignore` files under the given root are loaded. `.git/info/exclude`,
  `core.excludesFile`/global excludes, `.gitattributes`, nested repositories' own ignore rules
  and `.git` implicit ignoring are not part of `is_ignored` (the loader does skip descending
  into `.git` directories).
- Matching is always ASCII case-insensitive. There is no case-sensitive mode for repositories
  that need it, and non-ASCII letters are not Unicode-case-folded.
- `Ignore.load` is a synchronous tree walk with no caching, cancellation, depth/size limit or
  file watcher. Callers must run it off the UI thread for large trees and reload/set layers
  themselves after file changes. A `.gitignore` that is deleted needs a reload (or
  `set_layer(rel_dir, "")`) to drop its old rules.
- Paths are lexical: symlinks, junctions, 8.3 names, `..` traversal and absolute paths are not
  resolved; callers pass root-relative paths. Symbolic links/junctions are not followed during
  loading.
- There is no UI, explorer/search integration, or explanation of which rule matched a path
  (`is_ignored` returns only a bool). No diagnostics are reported for unreadable or invalid
  UTF-8 `.gitignore` files; they are skipped.
