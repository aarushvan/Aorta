# aorta.ssh

Remote SSH support: parse and validate OpenSSH client configuration, resolve host aliases, and
build a safe, explicitly user-triggered launch request. The package never opens a connection,
never spawns `ssh`, and never reads or writes the user's real `~/.ssh/config` by itself.

## What works

- **Parsing** (`parse(text)`, `load(path)`): `Host` blocks and the global section before the first
  `Host`; case-insensitive directives; `Key value` and `Key=value` syntax; blank lines and `#`
  comments (including comments after values); double-quoted values with `\"`/`\\` escapes and
  single-quoted values; `#` inside quotes is kept. Handles `HostName`, `User`, `Port`,
  `IdentityFile` (accumulates), `HostName`, `User`, `Port` (first obtained value wins), and every
  other `key value` directive as a pass-through option (`ServerAliveInterval`, `ProxyJump`,
  `IdentitiesOnly`, `ForwardAgent`, ...).
- **Host matching**: OpenSSH first-match ordering over `Host` patterns, including `*`, `?`,
  `[...]` classes with ranges and `[!...]`/`[^...]` negation, and leading `!` negated patterns.
  `Host *` and other wildcard blocks apply in order; a negated pattern alone never makes a block
  apply. `aliases(cfg)` returns concrete, usable aliases in order without duplicates.
- **Resolution and validation** (`resolve(cfg, alias)`, `validate(r)`): first value wins across
  matching blocks; `IdentityFile` and pass-through options accumulate. Unknown aliases resolve to
  themselves as direct host names. Validation refuses empty/unsafe aliases (whitespace, control
  characters, non-ASCII, wildcards, leading `-`, `@ / \ = #` and quotes), ports outside
  1..65535 or non-numeric, empty or unsafe host names/users, empty/control-character identity
  paths, and malformed or control-character option keys/values. Every failure carries a
  user-readable `Problem.text()`.
- **Launch construction** (`request(cfg, alias, explicit, program, dry_run)`, `args(r)`,
  `argv(req)`, `preview(req)`, `Request.command_line()`, `shell_quote(s)`): `request` fails
  `.NotRequested` unless `explicit` is true. `args` is the OpenSSH argument vector *after* the
  program name, with every value as its own element (no shell), `-F none` so ssh does not
  re-read config, then `-l`, `-p`, `-i` per identity, `-o key=value` per option, and the resolved
  destination host as the last element. `argv(req)` puts the program first. `command_line()` /
  `preview(req)` produce a shell-quoted **display only** string; `preview(req)` returns `.Some`
  only for `dry_run` requests. A dry-run request is never to be started.
- **Explicit boundary**: there is no `start`/spawn call in this package. The app starts `ssh`
  (or the user's terminal) itself after a real user action, through its existing terminal/host
  boundary, passing `req.program` and `req.args` as separate values.

## App wiring (no app files were changed)

Add `Dep { name: "aorta.ssh" }` to the app's package deps (the app already has `.Env`/`.Fs`
caps; this package needs only those). Then:

- **On startup** (or when the SSH panel opens): load config text without failing startup:
  ```blood
  let cfg: Option<aorta.ssh.Config> = try {
      .Some(aorta.ssh.load(config_path)?)
  } catch { _ => .None }
  ```
  Show `aorta.ssh.Problem.text(p)` on a parse/validation error; `aliases(cfg)` feeds the host
  list. `load` is normally given `$HOME/.ssh/config`; tests use a `TempDir` file.
- **On input — user clicks Connect / presses the connect key**: pass `explicit: true` only from
  that handler. Build the request, then hand it to the terminal/host:
  ```blood
  let req = aorta.ssh.request(cfg, alias, true, "ssh", false)   // catch Problem -> show text
  // Host/terminal boundary (existing terminal or host launcher):
  //   start(req.program, req.args, cwd = project_folder)   // each arg separate; never a shell string
  ```
  For a preview (no start), build `aorta.ssh.request(cfg, alias, true, "ssh", true)` and show
  `aorta.ssh.preview(req)`. If the app uses `mods/term`, this is the same place it starts a
  local terminal with `program = req.program`, `args = req.args`; nothing in `aorta.ssh` spawns.
- **Each frame**: no call. Nothing to poll; the package holds no handles, tasks or channels.
- **On exit**: no call. No state to flush and no processes owned by this package.

If the app wants to keep parsed config/selection in the `S` type of `ui.app.Runner.next`, it can:
`Config`, `Block`, `Setting`, `Resolved` and `Request` are plain owned data (strings, `Vec`,
`Option`) with no linear handles, so they satisfy `std.Storable` as ordinary app state. The
package adds no hidden global state.

## Test command and output

From `Aorta`:

```
powershell -NoProfile -ExecutionPolicy Bypass -File tools\hb.ps1 -Lane ssh check mods/ssh
ok: check

powershell -NoProfile -ExecutionPolicy Bypass -File tools\hb.ps1 -Lane ssh test mods/ssh --engine native
ok listed=0 picked=12 executed=12 passed=12 failed=0 skipped=0 refused=0
```

Tests are pure except one `load` test, which writes a throwaway config inside
`std.r#test.TempDir` and removes it. No test starts `ssh`, opens a socket, or touches real user
settings.

## Known gaps

- `Include` and `Match` are refused with `.Unsupported`, not expanded; included files and
  conditional blocks are not read.
- No `HostName`/`ProxyJump` token expansion (`%h`, `%p`, `%r`, ...); values are passed through
  literally.
- `IdentityFile` paths are passed to ssh unchanged (`~` expansion is left to OpenSSH); the
  package does not check that the file exists or its permissions.
- Direct host names and IP literals work as aliases, but there is no DNS resolution or
  reachability check.
- No UI, host-key prompt, known_hosts editing, or config writing/editing; the app supplies those.
- No in-package process launcher: real sessions are started by the app's terminal/host boundary
  so an SSH connection can never be opened by a frame update, parse, or test.

## Public API (namespace `aorta.ssh`)

Types: `Problem`, `Setting { key, value }`, `Block`, `Config`, `Resolved { alias, hostname, user,
port, identity_files, options }`, `Request { program, args, destination, alias, dry_run }`.

- `parse(text: str) -> Config fails { Problem }`
- `load(path: str) -> Config needs { std.sys.Fs } fails { std.sys.IoError, std.Malformed, Problem }`
- `aliases(cfg: Config) -> Vec<str>`
- `valid_alias(alias: str) -> bool`
- `glob_match(pat: str, text: str) -> bool`
- `resolve(cfg: Config, alias: str) -> Resolved fails { Problem }`
- `validate(r: Resolved) fails { Problem }`
- `args(r: Resolved) -> Vec<str>` — OpenSSH arguments after `program`
- `request(cfg: Config, alias: str, explicit: bool, program: str = "ssh", dry_run: bool = false) -> Request fails { Problem }`
- `argv(req: Request) -> Vec<str>` — `program` followed by `args`
- `Request.command_line(req: Request) -> str`, `shell_quote(s: str) -> str` — display only
- `preview(req: Request) -> Option<str>` — `.Some` only when `dry_run`
- `Problem.text(p: Problem) -> str`
