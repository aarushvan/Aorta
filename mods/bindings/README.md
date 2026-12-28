# aorta.bindings

Reads VS Code `keybindings.json` (JSONC) into Aorta shortcut actions, with multi-step
chords, exact modifier matching and basic `when` clauses. Pure Blood, no UI and no file access
except the path passed to `load_keybindings` / `Engine.load_file`.

Files: `package.blood` (`aorta.bindings`, caps `.Fs`, test caps `.Env, .Fs`),
`binding.blood` (code and tests), `README.md`.

## Public API (namespace `aorta.bindings`)

Types:
- `ChordStep { key: ui.KeyIn, ctrl: bool, shift: bool, alt: bool, meta: bool }` (Copy, Eq)
- `KeyError { reason: str }` (Eq)
- `Issue { line: u64, column: u64, message: str }` (Eq)
- `CompareOp { Eq, Ne }` (Copy, Eq)
- `WhenOp { Const { value }, Ref { name }, Not, And, Or, Compare { name, op, value }, In { name, negate, values } }`
- `WhenExpr { valid: bool, empty: bool, source: str, priv ops }`
- `Context { priv values: Map<str, str> }`
- `Binding { command: str, args_json: Option<str>, keys: Vec<ChordStep>, when_text: str, when: WhenExpr, line: u64 }`
- `Catalog { bindings: Vec<Binding>, issues: Vec<Issue>, loaded: bool }`
- `ShortcutAction { command: str, args_json: Option<str>, binding: u64 }`
- `Outcome { None, Pending { steps: u64 }, Run { action: ShortcutAction }, Cancelled }`
- `Engine { catalog: Catalog, priv pending: Vec<ChordStep> }`
- `const MAX_CHORD_STEPS: u64 = 4`

Functions:
- `parse_chord(text: str) -> Vec<ChordStep> fails { KeyError }`
- `ChordStep.from_input(key: ui.KeyIn, mods: ui.Mods) -> ChordStep`
- `parse_when(text: str) -> WhenExpr` (never fails; `valid == false` on unsupported/malformed text)
- `WhenExpr.eval(w: WhenExpr, ctx: Context) -> bool`
- `Context.new() -> Context`
- `Context.set(mut c: Context, name: str, value: str)`
- `Context.set_bool(mut c: Context, name: str, value: bool)`
- `Context.for_platform(is_mac: bool, is_windows: bool, is_linux: bool) -> Context`
- `Context.raw(c: Context, name: str) -> Option<str>`
- `Context.truthy(c: Context, name: str) -> bool`
- `parse_keybindings(text: str) -> Catalog` (never fails or traps)
- `load_keybindings(path: str) -> Catalog needs { std.sys.Fs }` (never traps)
- `Engine.new(move catalog: Catalog) -> Engine`
- `Engine.load(mut e: Engine, text: str)`
- `Engine.load_file(mut e: Engine, path: str) needs { std.sys.Fs }`
- `Engine.pending(e: Engine) -> u64`
- `Engine.cancel(mut e: Engine)`
- `Engine.key(mut e: Engine, key: ui.KeyIn, mods: ui.Mods, ctx: Context) -> Outcome`
- `Engine.input(mut e: Engine, ev: ui.InputEvent, ctx: Context) -> Outcome`

## What works

- JSONC: `//` and `/* */` comments, trailing commas, UTF-8 BOM, JSON string escapes including
  surrogate pairs. Malformed JSON never traps: `loaded == false`, no bindings, one `Issue` with
  1-based line/column.
- Entry validation: non-object entries, missing/empty/non-string `key` or `command`,
  non-string `when`, bad key names/modifiers and unsupported `when` clauses are skipped and
  reported in `issues`; valid entries around them still load.
- Keys: `ctrl`/`control`, `shift`, `alt`/`option`, `cmd`/`command`/`meta`/`super`/`win`/`windows`;
  named keys enter/return, escape/esc, backspace, delete/del, tab, space, home, end,
  pageup/up/down/left/right (+ `arrow*` and `page_*` spellings), `f1`..`f12`; single characters
  and `plus`/`minus`; `ctrl++` means Ctrl and `+`. Case-insensitive names; lone letters folded
  to lowercase.
- Chords: space-separated steps up to 4, e.g. `"ctrl+k ctrl+s"`; `Ctrl+K Ctrl+S` also works.
- `when`: `&&`, `||` (with `&&` binding tighter), `!`, parentheses, `true`/`false`, bare keys
  (truthy unless missing, empty, `"false"` or `"0"`), `==`/`!=` with quoted or bare values,
  `in [...]` and `not in [...]`. Absent keys are unequal to every value and false in `in`.
  Unknown keys are simply absent. `Context.for_platform` sets `isMac`, `isWindows`, `isLinux`,
  `isWeb`.
- Matching: modifiers must match exactly (`ctrl`, `shift`, `alt` = `mods.opt`, `meta` = `mods.cmd`).
  ASCII letter keys match either case; a binding containing `shift` also matches the US-layout
  shifted character (for example `shift+1` matches incoming `!`). A complete match beats a chord
  prefix. Among matching bindings the last one in the file whose `when` is true wins. While a
  chord is pending, a key matching no active extension clears the chord and returns `.Cancelled`
  (the key is consumed, not reprocessed); `Escape` cancels the same way.
- `args` is returned as compact JSON text in `ShortcutAction.args_json` (numbers keep their
  original spelling); no `args` gives `.None`. Duplicate object keys: last wins for
  `key`/`command`/`when`/`args`, as in JSON.
- `load_keybindings` / `Engine.load_file`: missing/unreadable files and invalid UTF-8 return a
  catalog with `loaded == false` and one issue; they never trap.

## App wiring (no app files were changed)

State: add `bindings: aorta.bindings.Engine` and `keys: aorta.bindings.Context` to `App`
(or any other state passed to `Runner.next`). `Engine` and `Context` hold only `str`, `Vec`,
`Map`, `Option` and plain values, with no views, closures, function pointers, linear handles or
FFI, so both meet `std.Storable` and fit the `S` of `ui.app.Runner.next`. No linear handle needs
to live outside it.

Startup (once, after `App` is built):
```blood
s.bindings = aorta.bindings.Engine.new(aorta.bindings.load_keybindings(path))
s.keys = aorta.bindings.Context.for_platform(is_mac, is_windows, is_linux)
```
where `path` is the user's `keybindings.json` path (for example
`%APPDATA%\Code\User\keybindings.json` on Windows or
`~/Library/Application Support/Code/User/keybindings.json` on macOS). Optional refresh when the
file changes: `s.bindings.load_file(path)` or `s.bindings.load(text)`.

Each frame: **no call**. The module draws nothing and keeps no frame state.

On input, before the key reaches the editor (for example wherever `App` turns a raw key press
into `Msg.Key`, or from a root `v.on_input` `.Key` handler):
```blood
let outcome = s.bindings.input(ev, s.keys)          // or s.bindings.key(key, mods, s.keys)
match outcome {
    .Run { action } => { /* dispatch action.command, parse action.args_json if present; consume the key */ }
    .Pending { .. } => { /* consume the key; show chord hint if desired */ }
    .Cancelled => { /* consume the key */ }
    .None => { /* fall through to editor / other shortcuts */ }
}
```
Set the context keys the user's clauses mention before calling, for example
`s.keys.set_bool("editorTextFocus", true)`, `s.keys.set("editorLangId", "rust")`,
`s.keys.set_bool("inQuickOpen", s.palette.open)`.

On exit: **no call**; dropping `App` frees the catalog and any pending chord. No processes or
files are left open.

## Known gaps

- Only user `keybindings.json` is read; there is no built-in default keymap. Removals
  (`"key": "-ctrl+k"`) are reported and skipped.
- Regex `when` operators `=~` / `!~`, the `match` operator, the `in`/`not in` non-list form,
  and numeric/boolean typed comparisons are not supported; such clauses make the entry invalid
  and it is skipped with an issue.
- `when` context keys are not computed or validated by this module; the app supplies them.
- No `insert` key, no `f13`+, no mouse keys, chords longer than 4 steps, or sequences beyond
  two keys are special-cased.
- Shifted-character matching uses the US keyboard layout; other layouts rely on the app's
  `KeyIn.Char` value equalling the unshifted character.
- Key repeat, `when` re-evaluation mid-chord beyond the next key check, and command dispatch
  itself are left to the app. `.Cancelled` does not re-deliver the key as a fresh binding.
- `Context.raw` distinguishes absent (`None`) from empty (`Some("")`).

## Test command and real output

From `Aorta`:

```
powershell -NoProfile -ExecutionPolicy Bypass -File tools\hb.ps1 -Lane bindings test mods/bindings --engine native
```

Real output (13 tests: chords, bad chords, JSONC, malformed JSON, bad entries, when clauses,
platform keys, single-key modifier/shift matching, precedence and when selection, chords and
cancel, exact-vs-chord, load/input wrapper, temporary-file load):

```
ok listed=0 picked=13 executed=13 passed=13 failed=0 skipped=0 refused=0
```

`check` output: `ok: check`.
