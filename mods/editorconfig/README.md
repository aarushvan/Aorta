# aorta.editorconfig

Hierarchical `.editorconfig` support for Aorta: parse EditorConfig INI files, match section
globs against a file path, resolve properties from the root-most file to the nearest one, and
read the common indentation / line-ending / whitespace properties as typed values.

Pure Blood in `mods/editorconfig/` (`package.blood`, `glob.blood`, `editorconfig.blood`), all in
`namespace aorta.editorconfig`. Package capabilities: `caps: [.Fs]`, `test_caps: [.Env, .Fs]`.

## What works

- **Parsing** (`File.parse(text)`): UTF-8 text with optional BOM, LF/CRLF/CR line endings,
  `#` and `;` whole-line comments, `key = value` and `key: value` (first separator wins),
  whitespace trimming, keys and values ASCII-lowercased, duplicate keys in a section take the
  last value, `root = true` recognized for walk termination only before the first section
  (inside a section it is kept as a raw property per EditorConfig convention). Malformed lines, empty
  keys and unclosed `[` headers are ignored; parsing never fails. Section patterns are kept
  as written between `[` and the closing `]`.
- **Glob matching** (`match_path(pattern, path)`), relative to the directory of the
  `.editorconfig`:
  - `*` matches within one path segment, `**` crosses `/`; `**/` matches zero or more whole
    directory segments (`a/**/b` matches `a/b` and `a/x/y/b`).
  - A pattern with no `/` matches the file name at any depth; a leading `/` or any other `/`
    anchors it to the layer directory.
  - `?` matches one character (UTF-8 aware) except `/`.
  - `[seq]`, `[!seq]` (also `[^seq]`) classes with ranges (`a-z`) and escapes; a `]` right
    after `[` / `[!` is a literal member. Classes never match `/`.
  - `{a,b}` brace alternatives, nested (`{a,{b,c}}`), multiple per pattern, and with `/` inside
    (`{src/lib,test}/x.ts`); `{n..m}` integer ranges (ascending, descending, negative, unit
    step). A single-item brace `{single}` and unbalanced braces are literal.
  - `\` escapes the next character. Paths may use `/` or `\` separators; matching is
    case-sensitive.
- **Resolution** (`resolve(layers, path)`): applies layers in root-most to nearest order, each
  layer's matching sections in file order (later sections override earlier ones), each
  section's entries in order (a repeated key keeps its last value). Nearer layers override
  outer ones. `unset` removes the property even if an earlier section or outer layer set it.
  Layers whose directory does not contain the path are skipped. Lookup is case-insensitive
  (`Resolved.get`, `Resolved.has`).
- **Filesystem search** (`resolve_for_path(path)`): walks from the file's directory upward,
  reads each `.editorconfig` that exists, stops after one with `root = true`, resolves
  root-most first. Missing or unreadable files are skipped; nothing is written or created.
- **Typed settings** (`Resolved.settings()` / `Settings.from_resolved(r)`):
  - `indent_style`: `space` -> `.Spaces`, `tab` -> `.Tabs`
  - `indent_size`: positive integer -> `.Columns(n)`, `tab` -> `.Tab`
  - `tab_width`: positive integer; defaults to a numeric `indent_size` when absent or `unset`
    (an explicitly invalid `tab_width` stays `None`, with the raw value available via
    `Resolved.get("tab_width")`)
  - `indent_columns()`: numeric `indent_size`, or `tab_width` when `indent_size = tab`
  - `end_of_line`: `lf` -> `.Lf`, `crlf` -> `.CrLf`, `cr` -> `.Cr`
  - `charset`: `latin1` -> `.Latin1`, `utf-8` -> `.Utf8`, `utf-16be` -> `.Utf16Be`,
    `utf-16le` -> `.Utf16Le`
  - `trim_trailing_whitespace`, `insert_final_newline`: `true` / `false`
  - Invalid or missing values become `None`; the raw lowercased string is still available
    through `resolved.get(key)` (and `resolved.entries`), which is also the fallback for every
    other property (`max_line_length`, custom keys, ...).
- **Path helpers**: `normalize_path`, `dir_of`, `parent_dir`.

## Public API

Namespace `aorta.editorconfig`:

- `Property { key: str, value: str }`
- `Section { pattern: str, entries: Vec<Property> }`
- `File { root: bool, sections: Vec<Section> }` with `File.parse(text) -> File`,
  `File.is_root(f) -> bool`
- `Layer { dir: str, doc: File }`
- `Resolved { entries: Vec<Property> }` with `Resolved.get(r, key) -> Option<str>`,
  `Resolved.has(r, key) -> bool`, `Resolved.settings(r) -> Settings`
- `IndentStyle { Spaces, Tabs }`, `IndentSize { Columns(u64), Tab }`,
  `EndOfLine { Lf, CrLf, Cr }`, `Charset { Latin1, Utf8, Utf16Be, Utf16Le }` (all `Copy, Eq, Show`)
- `Settings` (`Copy, Eq, Show`) with fields `indent_style`, `indent_size`, `tab_width`,
  `end_of_line`, `charset`, `trim_trailing_whitespace`, `insert_final_newline` (all `Option`)
  and `Settings.from_resolved(r)`, `Settings.indent_columns(s)`
- `resolve(layers: Vec<Layer>, path: str) -> Resolved`
- `resolve_for_path(path: str) -> Resolved needs { std.sys.Fs }`
- `match_path(pattern: str, path: str) -> bool`, `expand_braces(pattern: str) -> Vec<str>`,
  `ascii_lower(s: str) -> str`
- `parse_indent_style`, `parse_indent_size`, `parse_tab_width`, `parse_end_of_line`,
  `parse_charset`, `parse_bool` (each `str -> Option<T>`)
- `normalize_path`, `dir_of`, `parent_dir`

## App wiring

Exact calls the app makes:

- **On file open / path change / config reload (not each frame):**
  `let resolved = aorta.editorconfig.resolve_for_path(absolute_file_path)`
  `let settings = resolved.settings()`
  Cache `resolved` and `settings` in the app state (per buffer or per active file). This is the
  only call that touches the filesystem. If the app already has `.editorconfig` text in hand,
  use `File.parse(text)` + `Layer { dir, doc }` + `resolve(layers, path)` instead.
- **Each frame:** no package call is required. Read the cached `settings` fields where the
  editor lays out text or draws indentation (for example `settings.indent_columns()` for tab
  width, or `resolved.get("max_line_length")` for a ruler). The types are plain data; field
  reads are free.
- **On input (Tab / Enter / typing):** use the cached `settings`: when
  `settings.indent_style == .Some(.Spaces)` insert `settings.indent_columns() ?? 4` spaces on
  Tab / auto-indent; when `.Tabs` insert a tab. `trim_trailing_whitespace` can drive trimming
  while typing if desired.
- **On save (Ctrl+S / autosave):** apply the cached `settings.trim_trailing_whitespace`,
  `insert_final_newline`, and `end_of_line` (`.Lf` -> `\n`, `.CrLf` -> `\r\n`, `.Cr` -> `\r`)
  before writing; `charset` is advisory for the encoder. This package never writes files.
- **On exit:** no call. There is no handle to close, no background work, no linear value.

**State and `std.Storable`:** `File`, `Layer`, `Resolved`, `Section`, `Property`, `Settings` and
the enums own all their text (`str` / `Vec`), contain no `view`, slice, closure, bare `fn` or
linear handle, and are therefore structurally `std.Storable`. Everything the app keeps fits in
the `S` type of `ui.app.Runner.next`; nothing needs to live outside `S`. (`resolve_for_path`
itself needs `std.sys.Fs` and does I/O, so call it from a context that has that capability, not
from a pure per-frame render helper.)

## Known gaps

- Glob matching is always case-sensitive, including on Windows paths.
- Only the seven common properties above are typed. Other standard keys such as
  `max_line_length`, `spelling_language` and custom keys are raw `Resolved.get` lookups only.
- `charset` and `end_of_line` are reported, not applied: reading/writing files in UTF-16 or
  Latin-1 and converting line endings is app work. `.editorconfig` files themselves must be
  UTF-8 (BOM tolerated); a non-UTF-8 file is skipped silently by `resolve_for_path`.
- File read errors and invalid UTF-8 are treated as an absent `.editorconfig`; there is no
  diagnostics/problem list.
- Brace expansion is capped at 512 expansions, nesting depth 12 and numeric span 1000; beyond
  that the pattern is treated literally. Numeric ranges have unit step only.
- Character classes compare single bytes, so ranges/classes over non-ASCII characters are not
  supported (literal non-ASCII text and `?` over UTF-8 work).
- There is no caching or file watching: the app decides when to call `resolve_for_path` again.
- There is no writer and no `unset` emission.

## Tests

Command (from `Aorta/`):

```
powershell -NoProfile -ExecutionPolicy Bypass -File tools\hb.ps1 -Lane editorconfig test mods/editorconfig --engine native
```

Real output:

```
query-v2 test scope=local
ok listed=0 picked=15 executed=15 passed=15 failed=0 skipped=0 refused=0
```

The 15 native tests (6 in `glob.blood`, 9 in `editorconfig.blood`; tests live in the same files
as the code) cover:
star/slash rules and anchoring; `**` and `**/` with zero segments; `?` including UTF-8, classes,
negated classes, ranges, literal `]`, unterminated `[`; nested and slash-containing brace
alternatives; numeric ranges ascending, descending and negative, literal single braces and
unbalanced braces; escapes and expansion limits; parsing with BOM, CRLF, comments, `:`/`=`
separators, case folding, inline `;` kept in values, duplicate keys, malformed lines and root
placement; precedence across layers, sections and repeated keys; `unset` removal; typed setting
values for every enum/bool, `tab` indent size, `tab_width` default, invalid values becoming
`None` with raw fallback; path helpers for POSIX, Windows drive and relative paths; glob
resolution relative to each layer; and `resolve_for_path` against a `TempDir` hierarchy with
`root = true` stopping the upward walk, `root = false` continuing, missing files, and
verification that no `.editorconfig` on disk was modified.
