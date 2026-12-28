# aorta.registry

VS Code 1.151.0 registries ported to Blood: the extracted default data (settings, commands,
default keybindings, menus, context keys), the registry logic, and tests translated from the
upstream unit tests. No `app/` file was changed; the hooks the app needs are described below.

Everything here was ported from VS Code 1.151.0 (MIT, Copyright (c) Microsoft Corporation).
Generated data and logic files say which upstream files they cover. No upstream script was
run: `tools/extract.mjs` reads the source as text only.

## Files

| File | What it is |
|---|---|
| `tools/extract.mjs` | Committed extractor. Reads `upstream/vscode` TypeScript + built-in extension `package.json`/`package.nls.json` as text, writes `data_*.blood`, `EXTRACTION.md`, `LEFT-OUT.md`. `--check` verifies the generated files are current; `--upstream <dir>` overrides the source. |
| `tools/ts-eval.mjs` | The text-only TS literal evaluator the extractor uses (object/array literals, constants, enums, `localize`, `ContextKeyExpr`, `KeyChord`, `RawContextKey`, class `super({...})` descriptors). Nothing is imported or executed from upstream. |
| `tools/gen_implemented.mjs` | Regenerates `implemented.blood` from the command ids Aorta actually dispatches (`App.run_command` and the app keybinding dispatcher in `app/*.blood`). |
| `data_settings.blood`, `data_commands.blood`, `data_keybindings.blood`, `data_menus.blood`, `data_contextkeys.blood`, `data_meta.blood` | Generated compact rows (one record per line, tab-separated fields) in `aorta.registry.data`. |
| `implemented.blood` | Ids of VS Code commands Aorta implements today (`IMPLEMENTED_IDS`, `is_implemented`, `implemented_ids`). |
| `data.blood` | Chunk joining, row splitting, small parsers for generated rows. |
| `json.blood` | `CfgVal` JSON model, parser/writer, merge/remove value tree, `ConfigChange`/`merge_changes`, `affects`. |
| `registry.blood` | Lazy `Registry`: record types and first-lookup indexes for settings, commands, keybindings, menus, context keys, overrides. |
| `config.blood` | Configuration model, parser/filter, layer resolution (`Configuration`), `ConfigRegistry` (property registration, `configurationDefaults` merging/deregistration, override identifiers). |
| `keymap.blood` | `KeybindingResolver` (chords, weights, removals, aliases, `when` implication, resolve) and `KeybindingsRegistry`. |
| `commands.blood` | `CommandsRegistry` (stack per id, disposal, aliases, argument constraints). |
| `platform.blood` | `PlatformRegistry` (platform registry `add`/`knows`/`as_extension`; Blood has no module singleton and `as` is a keyword, so `as_extension` returns `Option<CfgVal>`). |
| `jsonschema.blood` | `JSONContributionRegistry` (`register_schema`, `get_schema_contributions`, `notify_schema_changed`, `register_schema_association`, `get_schema_content`, `has_schema_content`, `get_schema_associations`) and compressed schema content (`get_compressed_content`). |
| `tests_platform.blood`, `tests_jsonschema.blood` | 4 ported upstream `platform.test.ts` tests, 2 extra platform tests, and 17 JSON schema contribution/compression tests. |
| `menus.blood` | Menu ordering/grouping (`MenuInfo.compareMenuItems`, `groupMenuItems`) and in-memory `MenuRegistry`. |
| `context.blood` | Scoped `ContextKeyService` (parent chain, change events, overridden key suppression) and clause implication (`when_is_entirely_included`). |
| `bench.blood` | Tiny timing program for construction and first lookups. |
| `EXTRACTION.md`, `LEFT-OUT.md` | Extraction counts, unresolved dynamic registrations, and every excluded id grouped by reason. |

## Extracted data (VS Code 1.151.0)

| Registry | Count |
|---|---|
| Default settings | 1467 (3 with per-platform defaults, 16 platform-restricted, 355 with enum values) |
| `configurationDefaults` overrides from built-in extensions | 32 |
| Commands | 2176 (1293 titled, 885 categorized, 16 aliases) |
| Default keybindings (Windows + macOS rows) | 1847 (Windows 894, macOS 953) |
| Menu items | 2389 |
| Menu groups | 2 |
| Context keys (`RawContextKey` / `setConstant`) | 769 |
| Left out (AI, Microsoft account, telemetry, remote, hidden, test extensions) | 1006 |

`EXTRACTION.md` lists the 336 registrations that are not static (loop variables, helper
wrappers, extension-host API proxies, touch bar, dynamically built submenu loops) with samples;
those are not in the data. `LEFT-OUT.md` lists every excluded id.

### What was left out

Removed by source path / extension / id patterns, listed in `LEFT-OUT.md`:

- **AI**: `chat*`, `inlineChat`, `inlineCompletions`, `mcp`, `agents*`, `agentHost`, `sessions`,
  `copilot`, `prompt-basics`, `ai*`, `remoteCodingAgents`; ids like `chat.*`,
  `workbench.action.chat*`, `workbench.action.agent*`, `mcp.*`.
- **Microsoft account**: `authentication`, `accounts`, `github`, `github-authentication`,
  `defaultAccount`, extensions `github`, `github-authentication`, `microsoft-authentication`;
  ids like `github.*`, `login.*`, `workbench.action.login*`.
- **Telemetry**: `telemetry`, `editTelemetry`, `bracketPairColorizer2Telemetry`, `otel`;
  `telemetry.*` ids.
- **Remote**: `remote`, `remoteTunnel`, `tunnel`, `editSessions`, `vscode-test-resolver`,
  extension `tunnel-forwarding`; `remote.*`, `tunnel.*`, remote settings ids.
- **Also skipped**: hidden settings (`included: false`, 12), test extensions
  (`vscode-api-tests`, `vscode-colorize-*`), and settings only registered on another platform
  are kept with a `platforms` field (`w`, `m`, `l`).

## Public API (namespace `aorta.registry`)

Data access, all lazy (each table is joined and indexed on first use, per `Registry` value):

```blood
let r = Registry.new()                       // O(1), reads nothing
r.setting("editor.tabSize")                  // Option<Setting>
r.setting_count(); r.settings()              // u64; Vec<Setting>
Setting.default_for_platform(s, PLATFORM_WINDOWS) // JSON text ("4", "@{"win":...}" resolved)
Setting.on_platform(s, platform)
r.command("editor.action.sortLinesAscending") // Option<CommandInfo> (implemented flag inside)
r.command_available(id)                      // exists and Aorta implements it
r.commands(); r.command_count()
r.keybindings_for(PLATFORM_WINDOWS)          // Vec<KeyBinding> (also PLATFORM_MACOS, PLATFORM_LINUX)
r.keybindings()
r.menu_items(menu)                           // raw rows of one menu id, registration order
r.menu_in_order(menu)                        // sorted, commands not implemented dropped
r.visible_menu(menu, whenexpr.Context, platform) // sorted, when+precondition true, implemented, submenus non-empty
r.menu_group(menu, group)                    // Option<MenuGroup>
r.context_key(name); r.context_keys()
r.overrides()
```

Commands Aorta does not implement yet have `CommandInfo.implemented == false`; every menu
helper that the app should draw (`menu_in_order`, `visible_menu`) drops them, so the app never
shows a dead command. `Registry.command_available(id)` is the check for any other caller.

Mapping between the layers (each reuses the existing module where it already passes):

- `when` clauses: `aorta.whenexpr.parse_when(clause).eval(ctx)` (`clause_true` helper does
  this, with empty/`true` = always, `false` = never). `aorta.whenexpr.Context` is the only
  context type passed to `visible_menu`, `KeybindingResolver.resolve`, `MenuRegistry.enabled_items`.
- Chords: `aorta.bindings.parse_chord` validates text in `canonical_chord(text)`; the
  extractor's canonical chord form is lowercase with modifiers sorted (`cmd+shift+p`,
  `ctrl+k ctrl+s`). `sort_chord` is the normalization both resolver inputs and data use.
- JSONC settings text: `aorta.preferences.Doc` cleans comments/trailing commas; the app reads
  `Doc.entries` values as JSON text and builds `CfgEntry`s for
  `model_from_jsonc_fields(entries, schema, opts)`. `aorta.preferences.import_file` remains
  the importer for the 12 shared editor preferences.
- Logic: `ConfigRegistry`, `ConfigModel`/`parse_config_model`, `Configuration`,
  `KeybindingsRegistry`/`KeybindingResolver`, `CommandsRegistry`, `MenuRegistry`,
  `ContextKeyService`, `when_is_entirely_included`.

## Upstream logic covered

- `src/vs/platform/configuration/common/configuration.ts`: `merge`, `toValuesTree`,
  `addToValueTree` (`cfg_set_path`), `removeFromValueTree`, `getConfigurationValue`
  (`cfg_get_path`), `getLanguageTagSettingPlainKey` (`language_tag_plain_key`).
- `src/vs/platform/configuration/common/configurationRegistry.ts`: `ConfigurationScope`
  (`scope_name`, `parse_scope`), `overrideIdentifiersFromKey`, `keyFromOverrideIdentifiers`,
  `getDefaultValue` (`default_for_type`), `validateProperty` messages, `registerConfiguration`
  validation/skip, `registerDefaultConfigurations` / `deregisterDefaultConfigurations`
  (object default shallow merge, `[lang]` override merge with identifier-only precedence,
  `disallowConfigurationDefault`, override-before-property, `getConfigurationDefaultsOverrides`),
  `updatePropertyDefaultValue`.
- `src/vs/platform/configuration/common/configurationModels.ts`: `ConfigurationModel`
  (`get`, `override`/`override_for`, `merge`, `setValue`, `removeValue`,
  `getKeysForOverrideIdentifier`, `getAllOverrideIdentifiers`, `isEmpty`),
  `ConfigurationModelParser` + filter (`skipUnregistered`, `scopes`, `skipRestricted`,
  `include`, `exclude`, nested object settings, restricted list, excluded flag),
  `Configuration` layer order (defaults < application < local/remote user < workspace <
  folder < layout < memory, policy on top, language override merged over the resolved layers),
  `compare` / `compareAndUpdate*`, `mergeChanges`, `ConfigurationChangeEvent.affectsConfiguration`
  prefix rule.
- `src/vs/platform/keybinding/common/keybindingResolver.ts`: `handleRemovals`
  (`_isTargetedForRemoval` including when implication, `-command`, user rules never removed),
  `applyAliases`, `whenIsEntirelyIncluded`/`implies` for connectives and atoms, `_addKeyPress`
  conflict shadowing, `lookupKeybindings`, `lookupPrimaryKeybinding`, `resolve`
  (`NoMatchingKb`/`MoreChordsNeeded`/`KbFound`, chords as prefix).
- `src/vs/platform/keybinding/common/keybindingsRegistry.ts`: rule stack with disposal,
  sorter by weight1/command/weight2, extension keybindings replacement, aliases list.
- `src/vs/platform/commands/common/commands.ts`: stack per id (unshift/dispose reveals below),
  `registerCommand` rejects missing id/handler, `getCommands` order, aliases, and
  `validateConstraints` (too many args, type constraints).
- `src/vs/platform/actions/common/actions.ts` + `menuService.ts`: `appendMenuItem`/removal,
  `appendMenuGroup` latest-wins, `addCommand` implicit `CommandPalette` rows without
  duplicates, `MenuInfo.compareMenuItems` (navigation first, empty last, lexical groups,
  order, title), `_compareTitles`, `groupMenuItems`, `getEnabledMenuItems` when+precondition.
- `src/vs/platform/contextkey/common/contextkey.ts` + `browser/contextKeyService.ts`:
  `implies` (or/and/not/tautology/contradiction/atom), deep equality for change detection,
  scoped parent chain, `updateParent` changed-key reporting, suppression of parent events for
  keys overridden by a child, `contextMatchesRules` via whenexpr.

## Tests ported and passing

Run (from `Aorta/`):

```
powershell -NoProfile -ExecutionPolicy Bypass -File tools\hb.ps1 -Lane registry -Mods bindings,whenexpr,preferences test mods/registry --engine native
```

Real output (60 tests: 59 logic/data tests, most translated from upstream cases with the
extras named in the table, plus 1 timing test):

```
ok listed=0 picked=60 executed=60 passed=60 failed=0 skipped=0 refused=0
```

`check` output: `ok: check`.

| Test file | Tests | Source |
|---|---|---|
| `tests_commands.blood` | 5 | `commands.test.ts` (4) + alias/execute stack coverage |
| `tests_json.blood` | 12 | `configuration.test.ts` (24 upstream cases grouped: 3 merge, 11 removeFromValueTree, toValuesTree, 7 mergeChanges) + JSON value round trip |
| `tests_config.blood` | 11 | `configurationModels.test.ts` parser/model subset, `configurationRegistry.test.ts` / `configurations.test.ts` subset, `configurationService.test.ts` lookup as direct layer precedence |
| `tests_context.blood` | 6 | `contextIsEntirelyIncluded` (all 27 upstream assertions), `browser/contextkey.test.ts` scoped service behaviours |
| `tests_keymap.blood` | 12 | `keybindingResolver.test.ts`: resolve key, args, removals, 3 alias tests, resolve command 1-12 + common prefix; registry sorter |
| `tests_menus.blood` | 7 | `menuService.test.ts`: group sorting, by title, title+order; `MenuRegistry` append/remove/group/implicit palette/enabled filtering; real menu order |
| `tests_registry.blood` | 6 | generated data integrity, platform defaults, implementation marking, visible-menu filtering |
| `bench.blood` | 1 | lazy lookup timing (not an upstream test) |

### Upstream test cases not ported (and why)

- `commands.test.ts`: none left out (all 4 upstream tests ported; closure-handler difference
  described in `commands.blood`).
- `configuration.test.ts`: all 24 ported.
- `keybindingResolver.test.ts`: 39 of 40 ported. Not ported: `issue #338834` (removing chat
  steer/queue Enter keybinding — long generated clauses from chat code; the removal rules it
  exercises are covered by the other removal cases). `abstractKeybindingService.test.ts` (29
  tests) and `keybindingLabels.test.ts` (8) need the keybinding service, events, key codes/US
  layout labels and timers; only `canonical_chord`/sorting chord text is ported.
- `menuService.test.ts`: the ordering and registry tests are ported (group sorting, by title,
  by title and order, enabled filtering, groups, implicit palette rows). Not ported: the 20+
  `createMenu`/`getMenuActions` tests that need event emitters, async microtasks, command
  execution actions, hide/toggle actions and keybinding-service lookups; `special: navigation`,
  `special MenuId palette`, extension submenu error tests.
- `configurationModels.test.ts` (116 tests): parser override identifiers (single, multiple,
  duplicate), exclude/include/scopes/skipUnregistered/skipRestricted/nested objects, model
  setValue/removeValue/override/merge (multiple identifiers), `mergeChanges` (in
  configuration.test.ts) are ported. Not ported: `rawConfiguration`/`inspect` when raw differs
  (our model has no separate raw tree), restricted/nested-restricted property schemas beyond
  the simple restricted leaf, `__proto__` pollution tests (Blood has no prototype), parser
  parse-error offsets, `Configuration.parse`/`toData` round trips.
- `configurationRegistry.test.ts` / `configurations.test.ts`: property validation, default
  computation, duplicate/override-pattern rejection, object default merge, override before
  registration, `[lang]` overrides, deregistration restoring earlier values, disallow override
  are ported. Not ported: policy/policyReference/agentHost sync, schema events and
  `DefaultConfiguration` notification tests (no event emitters), `isConfigurationDefaultSourceEquals`.
- `configurationService.test.ts` (18) and `configurationVariables.test.ts` (10): need file
  watching, faked timers, IPC/remote user config or URI/workspace objects; layer precedence
  ("lookup") is instead covered directly on `Configuration`.
- `contextkey.test.ts` common (23) expression algebra (`equals`/`normalize`/`negate`/
  distribution) is not ported because `aorta.whenexpr` already owns the expression model and
  has its own 13 tests; the implication truth table and the pure scoped-service behaviours from
  `browser/contextkey.test.ts` are ported. `parser.test.ts`/`scanner.test.ts` belong to
  `aorta.whenexpr`; its README lists its gaps.

## App wiring (no app files were changed)

State: keep one `aorta.registry.Registry` in the app state passed to `Runner.next`. It owns
only `Vec`, `Map`, `str`, `Option` and scalars (no views, closures or linear handles), so it is
`std.Storable`. Everything else (`Setting`, `CommandInfo`, `KeyBinding`, `MenuItem`,
`CmdValue`, `ConfigModel`, `ResolvedKey`, `whenexpr.Context`, `ContextKeyService`) is plain
owned data too. No linear handle lives outside `S`.

Startup (once): `s.registry = aorta.registry.Registry.new()` — costs nothing (see timing).

Hooks where the app integrates (all optional until wired, none per-frame):

1. **Key presses** — build a `KeybindingResolver` from data for the current platform:
   `r.keybindings_for(PLATFORM_MACOS or PLATFORM_WINDOWS)` converted to `ResolvedKey` with
   `is_default = true` (chords: `chord_steps(k.chord)`, when: `k.when`), then user
   `keybindings.json` via `aorta.bindings`/`KeybindingResolver.handle_removals`; call
   `resolver.resolve(ctx, pending_chords, chord)` with `ctx = s.context.when_context(scope)`
   where `s.context` is `aorta.registry.ContextKeyService` (or `aorta.bindings.Engine` for
   user-only bindings). Check `s.registry.command_available(command)` before running; a command
   that is not implemented must be ignored (never a dead command).
2. **Command palette** — `s.registry.visible_menu("CommandPalette", s.context.when_context(0), platform)`;
   each returned `MenuItem` has `command`, `label()` (`Category: Title`), `title`, `category`,
   `alt_command`. Only implemented commands remain. For the list of VS Code ids Aorta itself
   handles, `implemented_ids()`.
3. **Menus (context menu, menubar, editor title, ...)** — `s.registry.visible_menu(menu_id,
   ctx, platform)` for the same `MenuId` names VS Code uses (`EditorContext`, `EditorTitle`,
   `MenubarFileMenu`, ...). Group order is already applied; use `group_menu_items(items)` to
   draw separators between groups (`MenuGroupActions.group`); `s.registry.menu_group(menu,
   group)` gives a group's title (`MenuGroup.title`). `MenuItem.alt_command` is the alternate
   action.
4. **Settings UI / defaults** — `s.registry.settings()` (once, when settings opens) gives
   `Setting { id, kind, scope, default_for_platform(s, platform), allowed_json, description,
   platforms }`; `s.registry.setting(id)` for one; `s.registry.overrides()` for extension
   `configurationDefaults`. Resolve effective values with `Configuration`/`ConfigRegistry`
   (`ConfigRegistry.register_configuration` from these settings, then user/workspace models
   parsed with `parse_config_model` / `model_from_jsonc_fields`, then `Configuration.get(key,
   language_id)`). `Setting.on_platform` hides settings not registered on this OS.
5. **Context keys** — `s.context` (`ContextKeyService`) seeds from the declared keys
   (`s.registry.context_keys()`); `set_bool`/`set_text` etc. update values and track change
   events, `when_context(scope)` feeds all of the above, `take_changes` reports keys that
   changed for a scope (parent changes bubble unless the child overrides the key). Platform keys
   come from `aorta.whenexpr.Context.for_platform`/`when_context`.
6. **Registered commands by the app** — `CommandsRegistry` is the ported stack/alias/validation
   logic for tests and for app additions; `CommandsRegistry.register_command` stores opaque
   handler tags and canned results (Blood has no closures in registries), so the app keeps its
   own `match` dispatcher; use `CommandsRegistry` for alias/stack semantics if needed.

On exit: no call; dropping the registry frees everything; no files, processes or handles are
opened by this package.

## Startup measurement

`bench.blood` is a test that times construction and each first lookup with `std.sys.Clock`
(nanoseconds, converted to microseconds) on this machine, dev build, native engine:

```
powershell -NoProfile -ExecutionPolicy Bypass -File tools\hb.ps1 -Lane registry -Mods bindings,whenexpr,preferences test mods/registry -k benchmark --show-output --engine native
```

Real output:

```
mods/registry/bench.blood:28: BENCH Registry.new()                : 6 us
mods/registry/bench.blood:29: BENCH first setting lookup (index)  : 1693 us
mods/registry/bench.blood:30: BENCH second setting lookup         : 4 us
mods/registry/bench.blood:31: BENCH first command lookup (index)  : 1521 us
mods/registry/bench.blood:32: BENCH second command lookup         : 4 us
mods/registry/bench.blood:33: BENCH keybindings_for(Windows)      : 4079 us
mods/registry/bench.blood:34: BENCH menu_items(CommandPalette)    : 3534 us
mods/registry/bench.blood:35: BENCH visible_menu(CommandPalette)  : 4358 us
mods/registry/bench.blood:36: BENCH context_keys()                : 613 us
mods/registry/bench.blood:37: BENCH overrides()                   : 1590 us
mods/registry/bench.blood:38: BENCH all first lookups total       : 17405 us
mods/registry/bench.blood:39: BENCH windows: 894, palette rows: 1011, palette visible: 12, context keys: 769, overrides: 32, ok: true
```

So app start pays ~6 us for `Registry.new()`; a table is joined and indexed only when first
needed (1.5-4 ms each, 4 us afterwards). Nothing is parsed per frame; `KeybindingResolver`
(`canonical_chord`, `resolve`) is independent of the generated tables and only the app's
first key press needs `keybindings_for` (~4 ms once). Numbers are from this PC, dev build;
they will vary with hardware and with other compiles running on the machine.

## Known gaps

- Extraction is static: 336 dynamic registrations listed in `EXTRACTION.md` are missing
  (notably keybindings/menus built in loops or by helper factories, e.g. diff editor per-context
  toolbar items, touch bar, standalone/browser-only commands, extension-host API proxies).
  Commands registered only with a handler id have empty titles (1293 of 2176 have titles);
  menu item titles are filled from the command table when available (2015 of 2389 titled).
- `ConfigurationModelParser` in VS Code parses partial/malformed JSON and records parse error
  offsets; `parse_config_model` returns an empty model on malformed JSON. JSONC needs
  `aorta.preferences.Doc`.
- JSON numbers are `f64`; very large integers lose precision and `to_json` prints through
  `std.text.show` (valid JSON, maybe `1` vs `1.0` for hand-built values; data defaults are kept
  as the original JSON text and are not re-serialized).
- `locale_compare` matches the ASCII behaviour of JS `localeCompare` in the ordering tests, not
  full Unicode collation.
- The resolver matches chords by canonical text, not by decoding key codes/US layout; key events
  must be turned into the same canonical text (`canonical_chord` validates via
  `aorta.bindings.parse_chord`). Chord `repeat`/`systemWide` flags are carried in data but not
  implemented.
- Commands registry executes canned results and constraints, not real closures; aliases cycle
  detection is limited to depth 8.
- `Configuration` has a single folder layer (no per-resource folder map), no URI/workspace
  objects, no layout-below-memory special case beyond merging layout then memory (the net
  precedence is the same).
- Not ported upstream: policy/policyReference/agentHost configuration fields, schema update
  events, `ContextKeyExpr` algebra methods (`equals`/`normalize`/distribution; `whenexpr` owns
  parsing/evaluation), `AbstractKeybindingService` dispatch/repeat/timers, `MenuService` event
  emitters and hide/toggle actions, labels for key codes.
