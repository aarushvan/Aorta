# aorta.preferences

Import the editor preferences Aorta shares with VS Code from a VS Code `settings.json`
file. The package is pure Blood (`mods/preferences/package.blood`, `jsonc.blood`,
`preferences.blood`) and lives in `namespace aorta.preferences`.

## What works

- Reads JSONC: `//` line comments, `/* ... */` block comments, trailing commas before `}` and
  `]`, a UTF-8 BOM, CRLF/LF line endings, and strings that contain `//`, `/*` or commas.
  Comment markers inside strings are left alone; comments are blanked without moving offsets
  or line breaks, so reported line and column numbers point at the original file.
- Empty, whitespace-only and comment-only files are clean and give every default.
- Maps these top-level flat VS Code keys (the form VS Code actually writes):

  | VS Code key | `Preferences` field | Default | Accepted values |
  |---|---|---|---|
  | `editor.tabSize` | `tab_size: u64` | `4` | whole number 1 to 16 |
  | `editor.insertSpaces` | `insert_spaces: bool` | `true` | `true` or `false` |
  | `editor.wordWrap` | `word_wrap: WordWrap` | `.Off` | `"off"`, `"on"`, `"wordWrapColumn"`, `"bounded"` |
  | `editor.wordWrapColumn` | `word_wrap_column: u64` | `80` | whole number 1 to 1000 |
  | `editor.fontSize` | `font_size: f32` | `14.0` | number 6 to 72 |
  | `editor.lineHeight` | `line_height: f32` | `0.0` | number 0 to 150 (0 = automatic) |
  | `editor.fontFamily` | `font_family: str` | `""` | trimmed non-empty font name, up to 256 bytes, not only quotes/spaces |
  | `editor.lineNumbers` | `line_numbers: LineNumbers` | `.On` | `"off"`, `"on"`, `"relative"`, `"interval"` |
  | `editor.renderWhitespace` | `render_whitespace: RenderWhitespace` | `.Selection` | `"none"`, `"boundary"`, `"selection"`, `"trailing"`, `"all"` |
  | `editor.trimAutoWhitespace` | `trim_auto_whitespace: bool` | `false` | `true` or `false` |
  | `files.trimTrailingWhitespace` | `trim_trailing_whitespace: bool` | `false` | `true` or `false` |
  | `files.insertFinalNewline` | `insert_final_newline: bool` | `false` | `true` or `false` |
  | `files.eol` | `eol: Eol` | `.Auto` | `"auto"`, `"\n"`, `"\r\n"` |
  | `terminal.integrated.fontSize` | `terminal_font_size: f32` | `14.0` | number 6 to 100 |
  | `terminal.integrated.mouseWheelZoom` | `terminal_mouse_wheel_zoom: bool` | `false` | `true` or `false` |

  It also parses all `editor.unicodeHighlight.*` settings into `Preferences.unicode`
  (`aorta.unicodehl.RawSettings`, upstream defaults): `nonBasicASCII`, `invisibleCharacters`,
  `ambiguousCharacters`, `includeComments`, `includeStrings`, `allowedCharacters` and
  `allowedLocales`. The three tri-state keys accept `true`, `false` or `"inUntrustedWorkspace"`;
  the two maps keep only keys whose value is `true` (`validateBooleanMap`, false entries ignored,
  duplicate keys last-wins) and replace the previous map atomically (`allowedLocales` defaults to
  `{_os: true, _vscode: true}`).

- Every other top-level key is reported in `Import.unknown`, in file order, without repeats.
  That includes unrelated VS Code families (`workbench.*`, `files.autoSave`, ...),
  language-specific blocks such as `[javascript]` (listed by block name), and object-valued
  settings. Unknown keys never change a preference.
- A known key with the wrong type, an out-of-range number, or an unrecognised enum string is
  reported in `Import.problems` with the dotted key, 1-based line and character column, and a
  message saying what is accepted. That key keeps its default or its last valid value (so a
  later valid duplicate still wins); every other key still applies.
- Whole-file syntax errors (unclosed block comment, missing comma, trailing text, non-object
  root, invalid escape) give default preferences and one problem with an empty `key` and the
  location of the first bad byte. Importing never throws or fails.
- `import_file` reads a file with `std.sys.Fs.read_text`; a missing/unreadable file or invalid
  UTF-8 becomes one problem (empty key, line 1, column 1) and defaults. It never writes,
  creates or changes any file.
- Duplicate keys follow JSON/JSONC habit: the last valid value wins.

## Public API

Namespace `aorta.preferences`:

- Types
  - `Preferences` (fields listed above; `Preferences.new()` gives the defaults).
  - `Import { prefs: Preferences, unknown: Vec<str>, problems: Vec<Problem> }`,
    `Import.is_clean(i) -> bool`.
  - `Problem { line: u64, column: u64, key: str, message: str }`,
    `Problem.format(p) -> str` (for example
    `settings.json:3:21: editor.tabSize must be a whole number from 1 to 16.`).
  - `WordWrap { Off, On, WordWrapColumn, Bounded }`, `LineNumbers { Off, On, Relative, Interval }`,
    `RenderWhitespace { None, Boundary, Selection, Trailing, All }`, `Eol { Auto, Lf, Crlf }`.
  - `Doc`, `Field` for callers that want the cleaned JSONC ranges, plus helpers
    `Doc.parse(text)`, `Doc.entries(d, lo, hi)`, `Doc.is_object(d, lo)`, `Doc.byte_len(d)`,
    `value_text(d, f)`.
- Functions
  - `import_jsonc(text: str) -> Import`: parse settings text; never fails.
  - `import_file(path: str) -> Import needs { std.sys.Fs }`: read a settings file from disk
    and import it; never fails, never writes.
  - `is_known(key: str) -> bool`: true for the 13 dotted keys in the table.
  - `Problem.format(p)`, `line_column(bytes, at) -> (u64, u64)`, `problem_at(text, at, key, message)`.

Package capabilities: `caps: [.Fs]`, `test_caps: [.Env, .Fs]` (tests use `std.r#test.TempDir`).

## App wiring

Nothing in `app/` calls this package yet; the app lane must add `aorta.preferences` as a
dependency and add `mods/preferences` to the workspace as usual. Exact calls:

- **On startup / load (once, not each frame):**
  `let imp = aorta.preferences.import_file(settings_path)` (or
  `import_jsonc(text)` if the text is already in hand), then keep `imp.prefs` and, if useful,
  `imp.unknown` / `imp.problems` in the app state. Show `Problem.format(p)` for each problem
  and list `unknown` in a diagnostics area or log; nothing needs to block on them.
- **Each frame:** no call into this package. Read fields from the cached `Preferences` where
  the app lays out or draws text, for example `prefs.font_size` in place of the fixed
  `theme.CODE_PT` for code text, `prefs.font_family` to choose the code font face,
  `prefs.line_numbers` / `prefs.render_whitespace` in gutter and whitespace drawing, and
  `prefs.word_wrap` / `prefs.word_wrap_column` for soft-wrap layout.
- **On input (Tab, Enter, typing):** read `prefs.insert_spaces` and `prefs.tab_size` when Tab
  inserts spaces or a tab stop; `prefs.trim_auto_whitespace` when spaces are trimmed while
  typing. The editor currently hardcodes tab columns in `app/buffer.blood` (`TAB_COLS` and
  `cell_cols`); integrating `tab_size` means passing the preferred tab size there.
- **On save (Ctrl+S or autosave):** apply `prefs.trim_trailing_whitespace`,
  `prefs.insert_final_newline`, and `prefs.eol` (`.Auto` keeps the buffer/detected ending,
  `.Lf` uses `\n`, `.Crlf` uses `\r\n`) before writing. This package never writes files.
- **On exit:** no call. There is no handle to close and no background work.

**State and `std.Storable`:** everything the app keeps (`Preferences`, `Import`, including
`Vec<str>`, `Vec<Problem>` and `str` fields) owns all its data and contains no `view`, slice,
closure, bare `fn` or linear handle. It is therefore structurally `std.Storable` and fits the
`S` type of `ui.app.Runner.next`; no linear handle needs to live outside `S`.

## Known gaps

- VS Code language-specific overrides (`"[javascript]": { ... }`) are reported as unknown, not
  applied per language; Aorta currently has no per-language preference model here.
- Only the 13 keys in the table are mapped. Other editor preferences (cursor style, snippets,
  auto-closing brackets, tab completion, font ligatures, minimap, rulers, format-on-save,
  per-language indentation) are reported as unknown.
- `editor.fontFamily` is kept as the raw trimmed CSS-style list (up to 256 bytes, control
  characters and quote/space-only values rejected); choosing or resolving a font fallback is
  the app's job. `word_wrap_column` and `font_size` are not clamped beyond the
  accepted range (out-of-range values are rejected, not clamped).
- `editor.lineNumbers: "interval"` and `renderWhitespace` are mapped to enum values, but
  drawing them is app work; `lineNumbersMinChars` is not imported.
- UTF-8 validation and JSON grammar are delegated to `std.json`; an invalid UTF-8 settings
  file is reported as one generic read problem with line 1, column 1 rather than an exact
  byte location.
- There is no writer: this package cannot save preferences back to `settings.json` or preserve
  comments while editing. The existing store settings writer remains separate.

## Tests

Command (from `Aorta/`):

```
powershell -NoProfile -ExecutionPolicy Bypass -File tools\hb.ps1 -Lane preferences test mods/preferences --engine native
```

Real output:

```
query-v2 test scope=local
ok listed=0 picked=13 executed=13 passed=13 failed=0 skipped=0 refused=0
```

The 13 native tests cover: every mapped key and enum value with comments, trailing commas,
a BOM and CRLF; defaults for empty/comment-only/empty-object files; all `wordWrap`,
`lineNumbers`, `renderWhitespace`, `files.eol` values; unknown keys, nested-looking unknown
objects, `[javascript]` blocks and ordering/deduplication; bad types, out-of-range numbers,
fractional values for integer keys and exact line/column reporting with previous values kept;
duplicate keys and comment markers inside strings; whole-file syntax errors (unclosed block
comment, missing comma, trailing text, array root, empty value) returning defaults; JSONC
cleaning and offset preservation; and `import_file` against a file in a deleted
`TempDir` under the system temp folder, confirming the file is left byte-for-byte unchanged
and a missing file reports one problem. No test touches real user settings, starts programs,
or makes network/SSH connections.
