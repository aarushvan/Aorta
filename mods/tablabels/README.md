# aorta.tablabels

Short tab labels for open files. A unique file name stays as just the name (`main.blood`). Files
that share a name get the shortest suffix of whole parent directories that no other open path
shares (`src\main.blood`, then `work\src\main.blood`). Windows paths are handled lexically:
drive-absolute (`C:\`, `C:/`), drive-relative (`C:foo`), UNC (`\\server\share`, also forward
`//server/share`), verbatim (`\\?\C:\`, `\\?\UNC\server\share`), rooted (`\foo`), mixed `/` and
`\`, repeated separators and trailing separators. Roots join a label only when directories alone
cannot separate the paths, so `C:\src\main.blood` and `D:\src\main.blood` keep their drives.

All code is in `namespace aorta.tablabels` (`mods/tablabels/tablabels.blood`,
`mods/tablabels/tablabels_tests.blood`). Pure owned strings only: no filesystem, clock, process,
network, views or handles.

## What works

- **Minimal unique parent suffix**: `labels(paths)` and `label(path, others)` compare whole
  path components, starting at the file name and adding one parent at a time. Unique names are
  untouched; duplicates are disambiguated independently of the other paths in the list.
- **Windows roots**: drive letters (case preserved), UNC server and share, verbatim prefixes,
  rooted paths and drive-relative paths are kept as the final disambiguating component. A path
  whose suffix is shared through every directory becomes its full rooted path.
- **Original spelling preserved**: the chosen suffix keeps the path's own separators, repeated
  inner separators, case, Unicode and spaces. Trailing separators are trimmed.
- **Duplicates and roots**: identical paths keep their full paths (no suffix can separate
  them). Empty path gives `""`; root-only paths give their root text.
- **Explicit flavor**: `labels_in(paths, flavor)` and `label_in(path, others, flavor)` force
  `.Posix` or `.Windows` for callers that already know the syntax (for example a POSIX file name
  containing a literal backslash).
- **Cached strip state**: `TabLabels` stores the last path list and labels, recomputes only when
  the path list changes, and returns whether a redraw is needed. It is plain `Vec<str>`/`u64`/
  `bool` data and satisfies `std.Storable`, so it can live inside the `S` type of
  `ui.app.Runner.next`; nothing needs to live outside `S`.

## API

- `label(path: str, others: [str]) -> str` - label for one path among other open paths.
- `labels(paths: [str]) -> Vec<str>` - labels for every path, in the same order.
- `label_in(path: str, others: [str], flavor: PathFlavor) -> str`,
  `labels_in(paths: [str], flavor: PathFlavor) -> Vec<str>` - explicit syntax.
- `path_flavor(path: str) -> PathFlavor` - `.Windows` for a leading `\`, leading `//`, drive
  letter plus `:`, or any `\`; `.Posix` otherwise (including empty and ordinary `/...` paths).
- `tab_label(path, others)` is an alias for `label`; `tab_labels(paths)` and
  `disambiguate(paths)` are aliases for `labels`.
- `TabLabels`: `TabLabels.new() -> TabLabels`, `update(mut s, paths: [str]) -> bool`,
  `at(s, index) -> str`, `labels(s) -> Vec<str>`, `label_of(s, path) -> Option<str>`, `len(s)`,
  `is_empty(s)`.
- **Splitting for muted detail**: `label_parts(path, others)` / `label_parts_in(...) -> TabLabelParts`
  with `name` (primary file name) and `detail` (minimal parent suffix, empty when unique);
  `TabLabelParts.display`, `display_with`, `detail_suffix`, `detail_suffix_with`; `label_detail`.
- **UTF-8-safe truncation**: `truncate_left`, `truncate_middle` (keeps a trailing file extension
  when it fits), `truncate(..., TruncateMode)`, `truncate_path`, plus helpers `utf8_len`,
  `utf8_offset`, `utf8_tail_offset`, `utf8_next`, `utf8_prev`, `ellipsis`. Lengths count Unicode
  code points including the ellipsis.
- **Accessible spoken names**: `TabA11yState { selected, dirty, pinned, preview }`,
  `accessible_tab_name(label, state)`, `accessible_name(path, others, state)`,
  `accessible_name_in(path, others, flavor, state)` and
  `TabLabels.accessible_name(index, state)`. Spoken names use the full untruncated distinguishing
  label and append state in a stable order (`pinned`, `preview`, `selected`, `unsaved changes`);
  no flags returns the label unchanged and out-of-range cache indices return `""`. These helpers
  allocate only when called, so the default draw path (`at_view`/`label_eq`) is unchanged.
- **Rich tooltips**: `tooltip_parts(path, others)` / `tooltip_parts_in(...) -> TabTooltip`
  (`name`, `detail`, `path`), `TabTooltip.text` (label then full path), `tooltip`, `tooltip_in`,
  `tooltip_path`, `tooltip_path_in`, and `tooltip_with_home` (POSIX `~` abbreviation).

`update` returns `true` on the first call and whenever the stored path list differs; `at` returns
`""` out of range or before the first `update`.

## Exact calls in the app

- **Each frame while drawing tabs**: no recomputation; draw `s.tablabels.at(i)` for open-tab
  index `i` (or iterate `s.tablabels.labels()`). `TabLabels` lives in `S`.
- **When the open tab paths change** (open, close, replace preview, drag does not change labels,
  rename/restore): call `if s.tablabels.update(open_paths) { r.invalidate_all() }`. `open_paths`
  must be in tab display order and have one entry per open tab.
- **If no cache is kept**: call `aorta.tablabels.labels(open_paths)` only when the tab set or a
  path changes, never every frame.
- **On input**: no direct call; interactions reach labels through the tab-set change above.
- **On exit**: nothing to close, join or release; `TabLabels` drops with `S`.
- **App lane changes needed (not made here)**: add `Dep { name: "aorta.tablabels" }` to
  `app/package.blood`, keep a `TabLabels` in app state, and use its labels when drawing tabs.
  No files outside `mods/tablabels` were edited.

## Test command and real output

From `Aorta/`:

```
powershell -NoProfile -ExecutionPolicy Bypass -File tools\hb.ps1 -Lane tablabels check mods/tablabels
ok: check

powershell -NoProfile -ExecutionPolicy Bypass -File tools\hb.ps1 -Lane tablabels test mods/tablabels --engine native
ok listed=0 picked=30 executed=30 passed=30 failed=0 skipped=0 refused=0
```

The 30 tests cover accessible spoken names for selected/dirty/pinned/preview tabs and cached
zero-allocation lookup; unique short names; one-parent and multi-parent collisions; three-way and
mixed duplicate groups; drive roots and drive letter case; UNC servers, shares and forward-slash
UNC; verbatim drive and UNC prefixes; rooted and drive-relative paths; mixed, forward and
repeated separators; trailing separators and root-only/empty paths; identical paths and passing
a path in its own `others`; suffix-of-another paths; exact case and dot-component comparison;
explicit Posix/Windows flavors and `path_flavor`; Unicode names, spaces and parentheses;
independent returned strings; `TabLabels` cache updates on open/close/empty changes; and the
`std.Storable` bound for `TabLabels`.

## Known gaps

- Lexical only: `.` and `..` are ordinary components, case is not folded, Unicode is not
  normalized, and symlinks, 8.3 short names or different spellings of the same file are not
  canonicalized. The app should resolve a file to one open tab before labeling; identical path
  strings keep their full paths.
- Comparison is exact per component, so Windows paths differing only in case or separator style
  are treated as visually different components and receive distinct labels.
- Auto-detection is a heuristic: a POSIX file name containing `\` is read as Windows unless the
  caller uses the `_in` functions with `.Posix`.
- `TabLabels.update` compares the exact path sequence; reordering tabs with the same paths
  recomputes and returns `true`. Uncached `labels` is O(paths² × path depth) and allocates the
  result plus parsing scratch; use `TabLabels` or call on change only.
- No tab drawing, file icons or dirty markers are part of this module; it computes label text,
  label parts, truncation and tooltip data only.
