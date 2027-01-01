# aorta.testrunner

Extension-driven test discovery, run profiles, continuous watch invalidation, structured test
result parsing with expected/actual diffs and failure locations, and run history for Aorta.

Everything is pure owned data (`Vec`, `str`, numbers, enums, plain structs), so every exported
type — including `TestRunnerState` — satisfies `std.Storable` and can live directly in the app
state `S` of `ui.app.Runner.next`. No files, processes, threads or UI views are held here; run
processes elsewhere and feed completed output text into `parse_test_output*` and
`TestRunnerState.record_output` / `run_and_record`.

## What works

- **Discovery**: `discover_tests_in_source(source, file)` picks the framework from the extension
  (or sniffs content for unknown extensions) and returns `Vec<TestCase>` with stable
  `file::suite::name` IDs, 1-based lines, suite/parent paths and tags:
  - Blood `test "..." {` with namespace suites and `#[tag("...")]` / `#[ignore]` attributes.
  - Rust/Cargo `#[test] fn ...` with `mod` suites, `#[ignore]`, `#[tag("...")]`.
  - JS/TS Jest/Vitest/Node `describe(...)`, `test(...)`, `it(...)` (including `.skip`/`.only`).
  - Python pytest `def test_...` with class suites and `@pytest.mark.*` tags.
  - Go `func Test...(t *testing.T)` with `package` suite.
  - `discover_tests_with_framework` forces a parser; `framework_for_path` maps extensions.
- **Profiles**: `Framework` (`Blood`, `Rust`, `JavaScript`, `Python`, `Go`), `RunProfileKind`
  (`Run`, `Debug`, `Coverage`), `RunProfile` (`id`, `label`, `kind`, `framework`, `is_default`,
  `supports_continuous`, `tag_filter`, `extra_args`). `default_profile`, `default_profiles` (15
  built-ins), `default_profile_id`, `filter_tests_for_profile`.
  `build_run_argv(profile, test_ids)` emits `blood test`, `cargo test` / `cargo llvm-cov`,
  `npx jest`, `pytest`, and `go test` (test IDs become `-run A|B`), with kind flags and extra
  args. `TestRunnerState.argv_for(profile_id, ids)` looks the profile up first.
- **Continuous watch**: `ContinuousWatch` tracks watched test IDs and file globs (`*`, `?`, `**`).
  `watch_test(s)`, `unwatch_test`, `watch_glob`, `unwatch_glob`, `on_file_saved(path)` returns
  affected test IDs in watch order: tests whose own file was saved, or all watched tests when the
  saved path matches a watched glob. `TestRunnerState.watch_*` and `on_file_saved` delegate.
- **Results**: `parse_test_output(output)` auto-detects the format; explicit parsers are
  `parse_blood_output`, `parse_cargo_output`, `parse_go_output` (verbose and JSON event lines),
  `parse_pytest_output` (short summary and failure sections), `parse_tap_output` (TAP v13 with
  plan/directives/YAML diagnostics), plus `parse_test_output_as` and `parse_test_output_for`.
  `TestOutput` carries per-test `TestResult` values (`name`, `suite`, `status`, `duration_ms`,
  `file`, `line`, `message`, `expected`, `actual`, `diff`) and pass/fail/skip/total/duration
  tallies. `failures()` and `failure_records()` extract failed tests.
- **History**: `TestRunRecord` stores timestamp, profile ID, counts, duration and `TestFailure`
  entries with expected/actual/diff snippets. `TestRunnerState` holds profiles, active profile,
  discovered tests, the continuous watch and run history, with `discover`, `set_tests_in_file`,
  `tests_in_file`, `tests_with_tag`, `remove_file`, `parse` recording via `record_output` /
  `run_and_record`, `last_run`, `last_run_for`, `clear_history`, and profile CRUD.

## Integration calls

- On workspace open or file save: `state.discover(path, text)` or `TestCase` discovery, then
  `state.watch_tests(ids)`.
- On save during a continuous run: `let ids = state.on_file_saved(path)`; if non-empty,
  `state.argv_for(active_id, ids)` and start the run outside `S`.
- When process output arrives: `let rec = state.run_and_record(active_id, output, now_ms)`; feed
  `rec` and parsed results into `aorta.testtree.Explorer.record` / `set_cases`.
- On profile switch: `state.set_active(id)`; on exit: keep `state` in `S`, nothing external to
  release.

## Test command and output

```
compiler/blood check mods/testrunner --db Aorta-public/db/w19-testrunner
compiler/blood test mods/testrunner --engine native --db Aorta-public/db/w19-testrunner
```

20 native tests: `listed=0 picked=20 executed=20 passed=20 failed=0 skipped=0 refused=0`.

## Known gaps

- Discovery is line-oriented (it does not fully parse nested expressions, multi-line strings or
  template interpolation); JS discovery recognises `describe`/`test`/`it` call sites, and Go
  discovery recognises `Test*(t *testing.T)` only.
- Output parsers cover the listed common formats; arbitrary custom reporters and binary/human
  progress animations are not decoded.
- Expected/actual extraction uses common assertion markers (`expected:`, `actual:`, `left:`,
  `right:`, `==`, `!=`, `AssertionError`) rather than per-language assertion libraries.
