# aorta.cli

Desktop launch-argument parser for Aorta: files and folders, bare `file:line[:column]`,
`--goto file[:line[:column]]`, `--diff left right`, `--new-window` / `-n`, `--wait` / `-w`,
`--version` / `-v`, `--help` / `-h`, `--` and Windows (drive, UNC, extended-length,
root-relative, drive-relative) or POSIX paths. Parsing and path handling are pure and lexical:
nothing here reads the disk, starts a program, changes the working directory or throws. The app
decides whether a positional operand is a file or a folder with its own filesystem call.

All code is in `namespace aorta.cli` (`mods/cli/cli.blood`, tests in `mods/cli/cli_tests.blood`).
`package.blood` declares no capabilities.

## What works

- **Options anywhere**: flags are recognized before, between and after operands, until `--`.
  Everything after `--` is an operand, even `--new-window`, `--diff`, `--goto`, `--wait`,
  `--version`, `--help` or a single `--`.
- **`--new-window`, `-n`**: sets `Cli.new_window`; repeating is harmless. Aorta currently runs
  a single window, so launch targets still open in the current window; `--help` says so. Flags
  are case-sensitive (`--NEW-WINDOW` is an unknown option).
- **`--wait`, `-w`**: sets `Cli.wait`; repeating is harmless. Aorta already keeps its window
  loop running until the window closes, so this is recorded for `GIT_EDITOR`/`EDITOR` use and
  needs no separate mode switch.
- **`--version`, `-v` and `--help`, `-h`**: set `Cli.version` and `Cli.help`. The app's `main`
  prints `version_text()` or `help_text()` to stdout and exits 0 before creating a window. Help
  wins when both are given; arguments after `--` are file names, not flags.
- **Bare positional `file:line` and `file:line:column`**: before `--`, a positional operand with
  a numeric `:line` or `:line:column` suffix becomes a goto action exactly like `--goto`
  (`aorta src/main.blood:42:10`), so the file is not also opened twice. Drive letters
  (`C:\a\b.blood:12:4`), colon-bearing folders (`\data\12:30\report.txt:8`), UNC and extended
  paths keep their path colons; non-numeric suffixes stay ordinary paths. A second positioned
  operand is reported with `Only one file position can be used; this one was ignored.` and is
  skipped. After `--` a colon suffix is literal, and the two `--diff` operands are always
  literal paths.
- **`--goto <target>` and `--goto=<target>`**: one goto action. The target is a path optionally
  followed by `:line` or `:line:column` (1-based). The split is from the right and only on digit
  suffixes, so `C:\a\b.blood:12:4` gives path `C:\a\b.blood` line 12 column 4, while
  `C:\data\12:30\report.txt:8` gives path `C:\data\12:30\report.txt` line 8 and
  `C:\my dir\a:b.txt` is all path with no position (`Goto.position()` then returns `(1, 1)`).
  A target with no numeric suffix is still a valid goto with `line == .None`. A single letter
  before the colon (`C:12`, `C:12:5`, `a:1`) is kept whole as a drive-relative path; write
  `./a:1` for a one-letter file name with a line. Missing value (`--goto` at the end or followed
  by an option such as `--new-window`), empty `--goto=`, and a second `--goto` are problems.
  Position `0` is corrected to `1` with a problem; an overflowing line drops line and column, an
  overflowing column keeps the line and drops the column, each with a problem. A rejected goto
  never drops its file: the goto action is still returned with the best valid position.
- **`--diff`**: the next two positional operands are the left and right files. `--new-window`,
  `-n`, `--goto` and the new flags may appear between them and are still handled as options;
  other operands after the pair open normally. Missing either or both files (no operands, or
  only flags, before the end) is reported once at the `--diff` argument. A second `--diff` is
  reported and the next two positional operands are ignored so its file names do not open by
  accident.
- **Positional operands** (files and folders): every other non-empty argument becomes an
  `Operand` with the exact `raw` argument and a normalized absolute `resolved` path. Order is
  preserved in `Cli.operands` and, together with goto and diff, in `Cli.actions`.
- **Unknown options and empty arguments**: any other argument that starts with `-` and is longer
  than one byte is an "Unknown option" problem and is skipped, not opened. A single `-` is an
  operand. An empty string argument is an "Empty argument" problem. Parsing continues; valid
  arguments before and after are kept.
- **Problems**: `Problem { index, argument, message }`, where `index` is the 1-based argument
  position. `Problem.text(p)` gives `Argument 3 (--foo): Unknown option. ...` or
  `Argument 1: Empty argument ignored.` for empty arguments. `Cli.is_clean()` is true exactly
  when `problems` is empty; `Cli.error_text()` joins all problem lines with `\n`.
- **Windows paths**: `slash_path` replaces `\` with `/` and changes nothing else (spaces and
  non-ASCII preserved). `normalize_path` uppercases the drive letter, collapses `.`, `..`,
  repeated and trailing slashes, and turns `\\server\share\dir`, `\\?\C:\dir` and
  `\\?\UNC\server\share\dir` into `//server/share/dir`, `//?/C:/dir` and
  `//?/UNC/server/share/dir` (server/share case kept). `resolve_path(path, cwd)` joins relative
  paths onto an absolute `cwd`; an absolute path replaces `cwd`; `\Windows` or `/Windows` (one
  leading slash) takes the drive root of a drive `cwd` or the share root of a UNC `cwd`;
  drive-relative `C:notes.txt` resolves inside `cwd` when `cwd` is on drive C and otherwise
  stays `C:notes.txt`. POSIX `/...` paths work the same way when `cwd` is POSIX. Paths are not
  trimmed, so legal leading/trailing spaces in file names survive.
- **State**: `Cli`, `Operand`, `Goto`, `Diff`, `Action` and `Problem` are owned plain data
  (strings, `Vec`, `Option`, enums, numbers, `bool`), with no views, closures, files or handles.
  They satisfy `std.Storable` (compile-checked in the tests), so the app keeps `Cli` inside the
  `S` type of `ui.app.Runner.next`. Nothing needs to live outside `S`.

## Public API (`namespace aorta.cli`)

Types:

- `Problem { index: u64, argument: str, message: str }`
- `Operand { raw: str, resolved: str }`
- `Goto { raw: str, raw_path: str, resolved: str, line: Option<u64>, column: Option<u64> }`
- `Diff { left: Operand, right: Operand }`
- `Action { Open(Operand), Goto(Goto), Diff(Diff) }` — variants are matched as `.Open(o)`,
  `.Goto(g)`, `.Diff(d)`.
- `Cli { new_window: bool, wait: bool, help: bool, version: bool, goto: Option<Goto>,
  diff: Option<Diff>, operands: Vec<Operand>, actions: Vec<Action>, problems: Vec<Problem> }`
  — all fields have defaults (`false`, `.None`, `[]`), so `Cli {}` is the empty result.

Functions, constants and methods:

| Call | Returns | Meaning |
|---|---|---|
| `VERSION` | `str` | Product version (`"0.1.0"`); keep in step with the package and installer version. |
| `version_text()` | `str` | `"Aorta 0.1.0\n"` for `--version`/`-v`. |
| `help_text()` | `str` | Usage page ending in newline for `--help`/`-h`. |
| `parse(args: Vec<str>)` | `Cli` | Parse with no working directory; relative paths stay relative and normalized. |
| `parse_in(args: Vec<str>, cwd: str)` | `Cli` | Parse and resolve relative paths against `cwd` (pass an absolute working directory). |
| `Cli.is_clean(c)` | `bool` | No problems. |
| `Cli.error_text(c)` | `str` | All problems as lines; `""` when clean. |
| `Problem.text(p)` | `str` | One-line message. |
| `Goto.position(g)` | `(u64, u64)` | 1-based `(line, column)`; missing parts are `1`. |
| `slash_path(path)` | `str` | `\` to `/` only. |
| `is_absolute(path)` | `bool` | `/...`, `\...`, `\\server\share...`, `C:/...`, `C:\...`, `\\?\C:\...`. |
| `normalize_path(path)` | `str` | Lexical normalization described above; empty, `.` and `./` give `""`. |
| `resolve_path(path, cwd)` | `str` | Lexical resolve against `cwd`; empty `path` gives normalized `cwd`. |
| `join_path(base, rel)` | `str` | `resolve_path(rel, base)`. |

## Integration calls

`app/package.blood` depends on `aorta.cli`, and `app/cli_launch.blood` implements the
startup integration:

- `launch_info(args: Vec<str>) -> Option<u8>` parses `args` with `aorta.cli.parse`, prints
  `aorta.cli.help_text()` (help wins) or `aorta.cli.version_text()` with
  `std.sys.Stdio.write_out`, and returns `.Some(0u8)` when either flag was given. It returns
  `.None` for a normal launch. `app/main.blood` calls it first, before `provide`/`run` and
  before any window or GUI service exists, and returns that exit code immediately.
- `App.apply_launch(args, cwd)` calls `aorta.cli.parse_in`, stores the result in `s.cli`
  (including `s.cli.wait` from `--wait`/`-w`), and applies `cli.actions` in order: `.Open`
  dispatches folders with `open_folder` or files with `open_path`, `.Goto` opens the file and
  calls `goto_pos(line - 1, column - 1)` when the active buffer is that file, and `.Diff`
  opens a diff editor (`editable: true` on the right side) or falls back to opening both files.
  Parsing problems are shown as one notice and valid arguments are still applied. The normal
  window loop already blocks until the window closes, so `--wait` needs no extra mode switch.

**On input**: no parser call. The app only reads the stored `Cli` (or its actions) at startup and
on user requests such as "Reopen with Arguments"; nothing in this module handles keys.

**Each frame**: no call. Nothing to poll and no state changes.

**On exit**: no call. No files, processes, timers or handles are owned; drop the `S` state.

## Test command and output

From `Aorta`:

```
tools\Test-Modules.ps1 -Force cli
cli: passed 21/21 lane=test-cli errors=0
```

or directly:

```
tools\hb.ps1 -Lane cli -Mods cli check mods/cli
ok: check

tools\hb.ps1 -Lane cli -Mods cli test mods/cli --engine native
ok listed=0 picked=21 executed=21 passed=21 failed=0 skipped=0 refused=0
```

The native tests call `parse`, `parse_in`, `normalize_path`, `resolve_path`, `join_path`,
`is_absolute`, `Problem.text`, `Cli.error_text`, `Goto.position`, `version_text` and
`help_text` with real argument vectors and Windows paths, including drive letters, colon-bearing
folders, UNC and extended paths, spaces and non-ASCII names, and compile-check `std.Storable`.
The app launch tests and early `--help`/`--version` capture are in `app/cli_launch_tests.blood`.
Run the app check and full app suite with:

```
tools\hb.ps1 -Lane app check app
tools\hb.ps1 -Lane app test app --engine native
```

## Known gaps

- The parser does not touch the filesystem, so it cannot label a positional operand as a file or
  a folder, check existence, resolve symlinks, 8.3 names or case-insensitive collisions. The app
  stats and opens as shown above.
- Supported options are `--new-window`/`-n`, `--wait`/`-w`, `--version`/`-v`, `--help`/`-h`,
  `--goto`/`--goto=`, `--diff` and `--`. Other flags such as `--reuse-window`, `--add`,
  `--remove`, `-g`, `--folder-uri`, `--file-uri`, `--locale`, `--user-data-dir`, extension
  flags and URI arguments are not supported and are reported as unknown options (or, for
  non-dash URIs, treated as path operands). Short flags cannot be clustered (`-nw` is unknown).
- At most one `--goto` (or bare positioned file) and one `--diff` are kept. A second `--goto`
  consumes and ignores its target; a second positioned operand is skipped; a second `--diff`
  consumes and ignores the next two operands.
- A value for `--goto` that begins with `-` is rejected as a missing value; use `--goto=<target>`
  (or a `./` prefix). A `--diff` file name beginning with `-` needs `--` before the pair or an
  absolute path. Positional `file:line` syntax only applies before `--`.
- A single-letter name followed by `:digits` is always treated as a drive-relative path
  (`a:1` is drive A), never as line 1 of file `a`.
- Path handling is lexical only: no `~` expansion, environment variables, globs or network
  existence checks. `..` segments in `\\?\` extended-length paths are collapsed lexically even
  though Windows itself may pass them literally. A root-relative `/x` on a Windows drive `cwd`
  resolves to that drive's root; this is deliberate Windows behavior.
- `-` is an ordinary path operand, not stdin.
