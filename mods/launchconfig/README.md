# aorta.launchconfig

Reads VS Code `launch.json` for Aorta and describes the launch configurations the app can
offer. Strictly a parser: no function here starts a process, runs a shell, evaluates a
`${command:...}`, reads the disk or looks at the real environment. `${env:NAME}` resolves only
against entries the caller put into `Context.env`.

## What works

- **JSONC reader** (`parse`): JSON with `//` line comments, `/* */` block comments, trailing
  commas in arrays and objects, an optional UTF-8 BOM, strict JSON numbers and string escapes,
  `\uXXXX` including surrogate pairs (lone surrogates become U+FFFD). Rejects raw control
  characters, unknown escapes, bad numbers, missing commas/colons, text after the value,
  unterminated comments/strings, and nesting deeper than 64. Errors carry a message and
  1-based line and column.
- **Launch extraction** (`analyze`): reads the top-level `"configurations"` array. Each entry
  becomes one `LaunchConfig` with `index`, `name`, `kind` (the `"type"` field), `request`,
  `program`, `args`, `cwd`, `env`, `runtime_args` (`runtimeArgs`), `env_file`, `console`,
  `pre_launch_task`, `post_debug_task`, `stop_on_entry`, `source_maps`, `out_files`,
  `just_my_code`. `args`/`runtimeArgs`/`outFiles` strings keep their text; number items keep
  the source spelling; `null` for an optional field means absent. Object keys and array
  order are preserved for `env`. Duplicate keys take the last value, as JSON parsers do.
  Unknown keys (type-specific fields, `${command:...}`-laden extras) are ignored and never
  inspected. Config indices stay aligned with array positions even for invalid entries.
- **Variable substitution** (`substitute`): `${workspaceFolder}`,
  `${workspaceFolderBasename}`, `${file}`, `${fileBasename}`, `${fileBasenameNoExtension}`,
  `${fileDirname}`, `${relativeFile}`, `${relativeFileDirname}` and `${env:NAME}`. Unknown
  variables (`${command:...}`, `${input:...}`, ...), missing env entries, and unterminated
  `${` stay verbatim and are listed in `Resolved.missing`. Substitution is single pass:
  substituted values are not rescanned, so an env value containing `${...}` stays literal.
- **Validation** (`analyze`): every problem is a `Problem { severity, config, field, message }`.
  Errors: file root not an object; `"configurations"` missing or not an array; entry not an
  object; missing/blank/ill-typed `name`; missing/blank/ill-typed `type`; `request` missing or
  not `"launch"`/`"attach"`; `launch` without a non-empty `program`; wrong types for `program`,
  `cwd`, `envFile`, `console`, `preLaunchTask`, `postDebugTask` (must be string), `args`,
  `runtimeArgs`, `outFiles` (must be arrays of strings), `env` (object; string or number
  values), `stopOnEntry`, `sourceMaps`, `justMyCode` (booleans). Warnings (never fail
  `ok`): each unresolved variable, and an empty `"configurations"` array. `Analysis.ok` is
  true exactly when parsing succeeded and there is no error-severity problem.
- **UI rows** (`ui_rows`): plain `Vec<UiRow>` data for the picker and details. Config rows
  (`name  type / request`, invalid or unnamed entries included), detail rows for the selected
  config (`program`, `cwd`, `args[i]`, `runtimeArgs[i]`, `env NAME`, `envFile`, `console`,
  `preLaunchTask`, `postDebugTask`, `outFiles[i]`, and non-default booleans), then every
  problem as `error: <name>: <field>: <message>` or `warning: ...`. A parse failure is one
  `Message` row. A `Config` row has `selected` set when its index equals the `selected`
  argument; `error` marks errors and the parse-failure message. Labels are plain and short;
  the app draws them with its own theme and widgets.

## Integration

State the app keeps in `S` (for `ui.app.Runner.next`, `std.Storable`):
`Analysis`, `LaunchConfig`, `EnvVar`, `Problem`, `Severity`, `ParseError`, `Context`,
`Resolved`, `UiRow`, `RowKind` are all plain owned data and satisfy `std.Storable` (checked at
compile time in the tests). The app can store `Analysis`, `Vec<UiRow>`, `selected: u64`,
`open: bool`, `needs_reload: bool`, and the `Context` directly in `S`. Nothing linear, no
handles, views, closures, files or OS resources are held, so nothing needs to live outside
`S`.

- **On workspace/file change or config reload**: build the allowed environment from the app's
  own environment layer (not the raw process env), then
  ```blood
  let ctx = Context.new(workspace_folder, active_file)       // basenames + relative file derived
  let ctx = Context.with_env(ctx, "PATH", app_env_path)      // repeat per exposed variable; last wins
  state.analysis = analyze(launch_json_text, ctx)            // never fails; check analysis.ok / parse_error
  state.rows = ui_rows(state.analysis, state.selected)       // rebuild rows now, not each frame
  ```
- **On input** (arrow keys / Enter in the launch picker): move `state.selected` within
  `state.analysis.configs.len()` (clamp or wrap in the app) and call
  `state.rows = ui_rows(state.analysis, state.selected)`; only the selected index changes.
  `selected` is a plain number, so it works even when the list is empty or out of range.
  Nothing in this module handles keys itself and nothing is launched until the app's own
  explicit user action; a chosen `LaunchConfig` is just data to hand to whatever runner the
  app already has.
- **Each frame**: no module call is required. Draw `state.rows` with `ui.View` and the app
  theme; scroll by slicing the rows. Call `ui_rows` again only when the text, context or
  selection changed.
- **On exit**: nothing to close, flush or free explicitly; drop the `S` state. There are no
  files, processes, timers or handles.

## API (`namespace aorta.launchconfig`)

| Call | Returns | Meaning |
|---|---|---|
| `parse(source)` | `Result<Value, ParseError>` | Parse JSONC text; nothing executed. |
| `field(value, key)` | `Option<Value>` | Last object member named `key`, cloned. |
| `analyze(source, ctx)` | `Analysis` | Parse, substitute, validate; never fails. |
| `substitute(text, ctx)` | `Resolved` | Replace variables from `ctx`; list unresolved tokens. |
| `Context.new(workspace_folder, file)` | `Context` | Build a context; derives basenames and relative file. |
| `Context.with_env(c, name, value)` | `Context` | Append one `${env:NAME}` entry (later wins). |
| `ui_rows(analysis, selected)` | `Vec<UiRow>` | Picker rows, selected config details, problems. |

Types: `Value` (`Null`, `Bool`, `Number`, `Str`, `Array`, `Object`), `Member`, `ParseError
{ message, line, column }`, `EnvVar { name, value }`, `LaunchConfig`, `Severity` (`Error`,
`Warning`), `Problem { severity, config: Option<u64>, field, message }`, `Analysis { ok,
parse_error: Option<ParseError>, configs, problems }`, `Context`, `Resolved { text, missing
}`, `RowKind` (`Config`, `Field`, `Problem`, `Message`), `UiRow { kind, text, selected,
error }`.

## Test command and output

```
Aorta\tools\hb.ps1 -Lane launchconfig check mods/launchconfig
ok: check

Aorta\tools\hb.ps1 -Lane launchconfig test mods/launchconfig --engine native
ok listed=0 picked=23 executed=23 passed=23 failed=0 skipped=0 refused=0
```

Tests cover: comments, block comments, trailing commas, BOM, escapes, unicode/surrogate
pairs, Windows path backslashes, number grammar, literals, line/column error reporting,
malformed inputs and depth limit; `Context` derivation for both separators and trailing
separators; every built-in variable; missing env, unknown and `command:`/`input:` variables,
single-pass substitution, unterminated braces; a full multi-config launch.json;
minimal attach; every required-field and request rule; wrong types for every typed field;
non-string env values and numeric env values; per-field unresolved warnings; duplicate keys
at config, top-level and member level; file-level errors, empty configurations, non-object
entries; parse failure in `analyze`; UI rows for selection, out-of-range selection, parse
failure, empty list and unnamed configs; `std.Storable` bounds for every app-held type and
clone/determinism.

## Known gaps

- Type-specific launch settings beyond the listed fields (for example `miDebuggerPath`,
  `port`, `url`, `runtimeExecutable`) are ignored, not surfaced in `LaunchConfig`.
- No JSON schema validation against a debugger catalogue; `"type"` accepts any non-empty
  string and `"request"` accepts only `launch` or `attach` (case-sensitive).
- `program` is required for every `launch` request regardless of debugger type; VS Code
  types that launch differently (for example `"request": "launch"` with only
  `runtimeExecutable`) would be flagged and should use the fields this module models.
- `envFile` is carried as a resolved path only; file contents are never read or merged.
- `${config:...}`, `${command:...}`, `${input:...}` and launch-type variables such as
  `${pathSeparator}` are not resolved, only reported as unresolved.
- JSONC accepts nested block comments' delimiters literally (no nesting); a `/*` inside a
  `//` comment is ignored, as VS Code does.
