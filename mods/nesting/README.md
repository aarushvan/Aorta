# aorta.nesting

Blood Explorer file nesting for Aorta: turn VS Code-style `explorer.fileNesting.patterns`
entries such as `"*.ts": "${capture}.js, ${capture}.d.ts, ${capture}.test.ts"` into root files
with ordered nested children. Pure Blood in `mods/nesting/` (`package.blood`, `nesting.blood`,
`nesting_tests.blood`), namespace `aorta.nesting`, no capabilities or filesystem access.

## What works

- **Syntax**: each rule has one parent pattern and one or more child templates. `*` matches any
  run of characters (including the empty run and `/`); every other byte is literal, so `?`, `[`
  and `{` have no special meaning. A parent pattern without `*` matches exactly and captures
  `""`. Empty patterns never match.
- **Capture**: the first `*` of a parent pattern captures text; later `*` characters in that
  parent pattern still match but are not captured. The first `*` is greedy, so `*.ts` against
  `a.ts.ts` captures `a.ts` and against `.ts` captures `""` (matching VS Code).
- **Substitution**: child templates replace `${capture}`, `${basename}`, `${dirname}` and
  `${extname}`; the `$(...)` spelling is accepted too. `basename`/`extname` come from the concrete
  parent using VS Code's rule (the last dot splits only when it is not the first byte, so
  `.gitignore` has empty extname and `index.test.json` has basename `index.test`). `dirname` is
  the folder name passed to `nest`. Replacement is single-pass, unknown tokens and lone `$` stay
  literal, and replacement text is never expanded again.
- **Config text**: `parse_children` splits a comma-separated child string, trims each part,
  removes embedded U+200B zero-width spaces and drops empty parts. `rule(parent, children)`
  builds a `Rule` from one entry and trims the parent. Blank parents and empty child lists are
  ignored; parsing never fails. Rules are plain data, so the app may build them from its settings
  reader or directly.
- **Case**: matching is case-sensitive by default. `Config.ignore_case` folds ASCII `A`..`Z`
  only; non-ASCII bytes compare exact, and captures/names returned to the caller keep original
  spelling.
- **Cycle prevention**: a file is never placed under itself by name (including duplicate
  spellings). Parent links form a graph from each child to every candidate parent; roots are
  files without a candidate parent. Every root is propagated down parent links, so cycles cannot
  recurse forever. A cycle whose members can also reach a parentless root flattens under that
  root. A cycle with no parentless exit makes each member and anything hanging only from it a
  root; fallback roots are never propagated. A file reachable from several unrelated roots is
  shown under each of them.
- **Flattening and stable order**: a grandchild is placed directly under its root ancestor (for
  example, `a.min.js` under `a.ts` when `a.js` is also under `a.ts`). `Forest.groups` has one
  `Group` per root file in the roots' input order. Each group's `children` are in their input
  order, never grouped by depth or rule order. Rule order and duplicated rules do not change the
  result; the forest is deterministic.
- **Disabled/empty**: `Config.enabled == false`, no rules, blank rules or an empty `files` list
  simply leave every input file at the top level with no children.
- **State**: `Rule`, `Config`, `Group` and `Forest` own all their strings/vectors, contain no
  views, closures or linear handles and satisfy `std.Storable`. They can live directly inside
  the `S` type of `ui.app.Runner.next`; nothing has to live outside `S`.

## Public API

```blood
namespace aorta.nesting;

@derive(Eq, Show) pub struct Rule   { pub parent: str = "", pub children: Vec<str> = [] }
@derive(Eq, Show) pub struct Config { pub enabled: bool = true, pub ignore_case: bool = false, pub rules: Vec<Rule> = [] }
@derive(Eq, Show) pub struct Group  { pub parent: str, pub children: Vec<str> = [] }
@derive(Eq, Show) pub struct Forest { pub groups: Vec<Group> = [] }

pub fn glob_match(pattern: str, text: str, ignore_case: bool) -> bool
pub fn match_parent(pattern: str, name: str, ignore_case: bool) -> Option<str>
pub fn parse_children(text: str) -> Vec<str>
pub fn rule(parent: str, children: str) -> Rule
pub fn Rule.is_valid(r: Rule) -> bool
pub fn filename_attrs(parent: str) -> (str, str)       // (basename, extname)
pub fn substitute(template: str, capture: str, parent: str, dirname: str) -> str
pub fn expand_children(rule: Rule, parent: str, dirname: str, ignore_case: bool) -> Vec<str>
pub fn nest(files: Vec<str>, dirname: str, config: Config) -> Forest
pub fn Forest.children_of(forest: Forest, parent: str) -> Vec<str>
pub fn Forest.is_nested(forest: Forest, name: str) -> bool
pub fn Forest.roots(forest: Forest) -> Vec<str>
```

`nest` expects sibling leaf file names; directories are not matched and should stay in the
caller's separate directory list, as in VS Code.

## Exact calls the app makes

- **On startup / settings change (not each frame):** build the rules from the
  `explorer.fileNesting.patterns` entries in config order, for example
  `rules.push(aorta.nesting.rule(parent_pattern, child_list_text))`, and keep
  `Config { enabled: nesting_enabled, ignore_case: windows_case_rule, rules: rules }` in `S`.
  Also keep the latest `Forest` per listed folder (or recompute it only when that folder's
  entries or the config change).
- **When listing a folder's files:** collect only the file entries in the order the Explorer
  should show them, then call
  `let forest = aorta.nesting.nest(file_names, folder_leaf_name, config)`.
  Draw each `forest.groups[i]` as a root file (`parent`); when `children` is non-empty, show an
  expander and draw those child entries indented beneath it (look up each child's icon/metadata
  by its name). `forest.groups[i].children` is already flattened and ordered; do not call `nest`
  again for a nested child. A file that appears under two roots is drawn in both groups, just as
  `children` lists it twice. A root with no children is an ordinary file row without an
  expander.
- **Each frame:** no module call. Read the cached `Forest`; it is plain data.
- **On input (expand/collapse, open, refresh):** expand/collapse only changes which groups or
  children are drawn; opening a child uses its name and the folder path. On a file-system change
  or config change, call `nest` again for the affected folder and replace its cached `Forest`.
  `children_of`, `roots` and `is_nested` are convenience queries over a `Forest`.
- **On exit:** no call; there is no handle, background task or linear value to close.

### Wiring changes needed outside this folder (not made here)

- Add `Dep { name: "aorta.nesting" }` to `app/package.blood` and include `mods/nesting` in
  the workspace as usual.
- In the Explorer's folder fetch/draw path, separate file entries from directory entries, call
  `nest` on the file names in display order, and draw each `Group` as a parent row with its
  `children` rows. Rebuild/cache the `Forest` on directory reload and on a nesting setting
  change; the module itself does no I/O.

## Tests

From `Aorta/`:

```
powershell -NoProfile -ExecutionPolicy Bypass -File tools\hb.ps1 -Lane nesting check mods/nesting
ok: check

powershell -NoProfile -ExecutionPolicy Bypass -File tools\hb.ps1 -Lane nesting test mods/nesting --engine native
ok listed=0 picked=18 executed=18 passed=18 failed=0 skipped=0 refused=0
```

The 18 native tests cover: basic `*.ts` nesting and accessors; multi-level flattening, stable
root/child order and rule-order independence; every substitution token, single-pass expansion,
literal parents and filename attributes; config trimming/zero-width handling and invalid rules;
greedy parent capture, `*` matching, UTF-8 names and literal `?`/`[`; two-file cycles; self-parent
prevention and duplicate spellings; cycles with and without a parentless exit; shared children
under multiple roots with children appearing before their parents in input; wildcard child
templates; `ignore_case` on/off; disabled/empty/blank configs; non-ASCII end-to-end nesting; and
`std.Storable` app-state types; prefix/suffix fast-path edges; duplicate/`ignore_case`/non-ASCII
literal-index regressions; and a timed 3,000-file native performance regression.

## Known gaps

- No UI, Explorer wiring, JSON/JSONC settings parser or default pattern list: the app supplies
  the already-read setting entries and draws the rows. There is no file watching or caching in
  this package.
- Only file names are nested. Directories are always top-level from this module's point of
  view; directory-onto-file nesting and directory expansion state are app policy.
- The result is one flat level of children per root (descendants are flattened, as VS Code's
  Explorer displays them). There is no recursive child tree for deeper indentation; build one
  from the same rules if a tree view needs every intermediate parent.
- `*` is the only wildcard, intentionally matching VS Code file-nesting syntax. Brace expansion,
  `?` and character classes are not supported, and there is no escaping syntax for a literal `*`.
- Case folding is ASCII-only; Unicode case folding and locale rules are not applied. Windows
  callers that want case-insensitive matching must set `Config.ignore_case`.
- A child that matches several unrelated roots appears under each of them. This mirrors VS
  Code's multi-parent behavior but can duplicate a name during drawing.
- Literal child patterns (the common `${capture}.js` expansion) use a per-folder name index,
  but wildcard child patterns still scan every file per candidate parent (`O(files² × wildcards)`),
  with no trie index or incremental cache. It is meant for ordinary folder listings; the app's
  large-folder guard still decides when to skip nesting.
- Duplicate sibling names are not deduplicated: output preserves each input occurrence, while
  self-parent prevention compares names. Real folders should pass unique leaf names.
