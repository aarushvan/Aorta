# aorta.buildlog

Clickable compiler errors for Aorta build logs. Parses MSVC, GCC/Clang/MinGW and rustc-style
diagnostics that carry a Windows drive-letter (or relative) path with a line and optional column,
normalizes the path, and returns plain structured diagnostics with a clickable
`path:line:column` target. Pure owned data and functions: no files, processes, threads or UI.

## State and `std.Storable`

Everything the module defines is plain owned data (`str`, `u64`, enums, `Vec`,
`Option`): `Severity`, `Diagnostic`, `Parser` and `Vec<Diagnostic>` all satisfy
`std.Storable` (asserted in the tests). The app can keep the parsed result and the streaming
parser directly inside the `S` type of `ui.app.Runner.next`:

- `errors: Vec<aorta.buildlog.Diagnostic>` (or the module's `normalize_path` /
  `clickable_target` outputs),
- `parser: aorta.buildlog.Parser` if it parses line by line.

Nothing has to live outside `S`: there are no linear handles, tasks, files, views or closures.
The `Vec<Diagnostic>` returned by `parse`/`parse_in` is a fresh allocation; keep it in `S` when
the log changes and only iterate it (do not re-parse the whole log every frame if the text has not
changed). `Diagnostic.source` and `raw_path` keep copies for display; the normalized `path` and
`target` are ready for opening the file and moving the caret.

## API (`namespace aorta.buildlog`)

- `@derive(Copy, Eq) pub enum Severity { Error, Warning, Note }` with
  `Severity.label(s) -> str` ("Error", "Warning", "Note"). MSVC/GCC `fatal error` maps to
  `.Error`; MSVC/GCC/rustc `note:` maps to `.Note`.
- `pub struct Diagnostic`:
  - `path: str` — normalized path (forward slashes become `\`, drive letter upper-cased,
    `.`/`..` and duplicate separators folded, relative paths resolved against the base folder
    when one was supplied).
  - `raw_path: str` — path exactly as printed (trimmed).
  - `line: u64` — 1-based line. `column: u64` — 1-based column, or `0` when the compiler
    printed no column.
  - `severity: Severity`, `message: str`, `code: str`, `tool: str` ("msvc", "gcc" for
    GCC/Clang/MinGW, or "rustc").
  - `target: str` — clickable location: `path:line:column`, or `path:line` when there is no
    column.
  - `source: str` — the original log line without its line ending (keeps an MSBuild `1>` prefix
    and rustc indentation).
  - `d.is_error() -> bool` is true for `.Error`.
- `clickable_target(path, line, column) -> str` — builds the canonical target from any location
  (`column == 0` omits the column).
- `is_absolute_path(path) -> bool` — true for `C:\...`, `C:/...`, `\\server\share`, `\foo`,
  `/foo`.
- `normalize_path(path) -> str` — filesystem-free normalization; see `path` above. Empty or
  whitespace-only input returns `""`.
- `parse(text) -> Vec<Diagnostic>` — parse a whole log, relative paths stay relative.
- `parse_in(text, base) -> Vec<Diagnostic>` — same, but relative paths are resolved against
  `base` (normally the workspace/build folder); absolute paths ignore `base`.
- `parse_line(line) -> Option<Diagnostic>` — one line, same-line formats only (MSVC, GCC,
  Clang, MinGW). rustc needs the two-line header + arrow, so use `Parser` or `parse`.
- `pub struct Parser { pub base: str }` — streaming parser:
  - `Parser.new()` — no base folder.
  - `Parser.in_dir(base)` — resolves relative paths against `base`; `p.base` may be changed.
  - `p.line(line) -> Option<Diagnostic>` — feed one line (without its line ending; a trailing
    CR is tolerated). A rustc `error[...]:`/`warning:`/`note:` header is remembered until the next
    line is a `--> path:line:col`; any other non-empty line, a blank line, or `finish` clears it.
    Returns at most one diagnostic per line.
  - `p.finish()` — discard a pending rustc header; call after the last line (optional).

### Recognized line shapes

- MSVC: `path(line,col): error C2065: message`, `path(line): warning C4100: message`,
  `path(line): fatal error C1083: message`, `path(line,col): note: message`; optional MSBuild
  `1>` prefix and optional spaces before `(`. The line suffix is found by requiring digits,
  `)`, `:`, then a severity, so paths containing spaces and parentheses such as
  `C:\Program Files (x86)\App (12)\main.cpp(5,2): error ...` parse correctly.
- GCC / Clang / MinGW: `path:line:col: error: message`,
  `path:line: warning: message`, `fatal error:`, `note:`, with or without a column and with
  forward or back slashes. A trailing `[-W...]` option is copied to `code`; `message` keeps the
  full text.
- rustc: `error[E0308]: message`, `warning: message` or `note: message` immediately followed
  by `--> path:line:col` (path may contain spaces, parentheses and backslashes).

Lines are separated by LF, CRLF or a lone CR; the last line may omit its newline. Everything
else is ignored as informational: compiler banners and copyright lines, `In file included
from ...`, `from ...`, `file: In function '...':`, `Note: including file:`,
`compilation terminated`, `collect2.exe: error: ...`, `cl : Command line ...`, linker errors
without a file location, MSBuild `Build succeeded.`/`0 Warning(s)`, rustc snippet lines
(`|`, `12 | ...`), `= note:`, `= help:`, `help:`, `For more information ...` and rustc
`error: aborting due to ...` headers that never get a `-->`.

## Exact calls the app makes

Startup (once): `parse`/`parse_in` need no setup.

```blood
// In S, alongside problems: aorta.problems.Problems:
let log_diags: Vec<aorta.buildlog.Diagnostic> = []
let log_parser = aorta.buildlog.Parser.in_dir(workspace_folder)
```

On input — build starts / is cancelled / log is cleared:

```blood
log_diags.clear()                       // Vec<Diagnostic> in S
log_parser.finish()                     // drop any half-read rustc header
```

Each frame or on job output — parse only when the log text changed:

```blood
// One-shot: after a job finishes, or when the captured log text changes.
// Use the record's stderr (and stdout if the build tool writes there), e.g.
//   let text = "${record.stderr}\n${record.stdout}"
log_diags = aorta.buildlog.parse_in(text, workspace_folder)

// Streaming alternative: split each arriving output delta into complete lines yourself,
// keep the partial last line in S as a str, and for each complete line:
if log_parser.line(line) is .Some(d) {
    log_diags.push(move d)
}
// At end of output: log_parser.finish()
```

Each frame — draw clickable rows from the stored `log_diags` (no module call is required to
draw; the fields are plain data):

```blood
for d in log_diags {
    // show d.severity.label(), d.target or d.path/d.line/d.column, d.message, d.tool
    // row click:
    //   open d.path (it is already normalized),
    //   ensure_line_visible(d.line), move caret to line d.line - 1 and column
    //   (if d.column > 0 { d.column - 1 } else { 0 })  -- module values are 1-based.
}
```

On exit:

```blood
log_parser.finish()    // optional; no files, tasks, processes or windows are held
// log_diags and log_parser are dropped with S
```

Nothing needs to live outside `S`.

## Test command and output

From `Aorta`:

```
powershell -NoProfile -ExecutionPolicy Bypass -File tools\hb.ps1 -Lane buildlog test mods/buildlog --engine native
```

Real output:

```
ok listed=0 picked=20 executed=20 passed=20 failed=0 skipped=0 refused=0
```

`powershell -NoProfile -ExecutionPolicy Bypass -File tools\hb.ps1 -Lane buildlog check mods/buildlog`
prints `ok: check`. No files, network, processes or settings are used. Tests cover path
normalization (spaces, parentheses, `..`, UNC, roots), MSVC/GCC/Clang/MinGW/rustc errors,
warnings, fatal errors and notes, MSBuild and CRLF handling, lone CR and missing final newline,
paths with `(x86)` and numeric parenthesised folders, relative-path resolution against a base
folder, ignored informational lines, rustc header/arrow pairing and cancellation by blank,
informational or later header lines, streaming `Parser`, `parse_line`, mixed-tool ordering and
`std.Storable`.

## Known gaps

- Linker diagnostics without a file/line (for example `C:\src\a.obj : error LNK2019: ...`),
  MSVC command-line diagnostics (`cl : Command line warning D9002`), and MSVC
  `Note: including file:` lines are ignored, as are diagnostics with no location.
- One diagnostic per log line; continuation lines of a message are not folded into it. GCC
  include-chain lines are ignored, while a located `note:` is returned as `.Note`; the app may
  filter `severity == .Warning || severity == .Error` if it wants errors only.
- rustc headers must be followed immediately by the `-->` line; a rustc error with no `-->`
  (e.g. `error: aborting due to ...`) produces nothing.
- ANSI colour escape sequences are not stripped; a build tool that colours its output must be
  asked for plain output (or the app must strip escapes before feeding lines).
- Ranges are a single point (line plus optional column); no multi-line spans are produced.
  Diagnostics are returned in log order with no deduplication or sorting.
- Path normalization assumes Windows semantics; POSIX-style absolute paths and colon-containing
  directory names are not handled. A drive-relative `C:foo` is treated as `C:\foo`.
- The module parses text only; reading the log, listing/build clearing, drawing rows and
  opening `d.path` at the location are the app's job.
