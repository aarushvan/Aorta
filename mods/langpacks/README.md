# aorta.langpacks

Installable display language packs, an in-app locale selector model, VS Code `nls` import and
validation for Aorta's 38-key display language contract (`docs/DISPLAY-LANGUAGE.md`,
`app/display_language.blood`). All state is plain owned data (`std.Storable`), so a
`LangPackManager` can live directly inside the app state.

## API (`namespace aorta.langpacks`)

- **Types**: `LangPackMeta` (`locale`, `display_name`, `native_name`, `version`, `source_path`,
  `coverage_count`, `is_builtin_en`), `LangPack`, `LangPackManager`, `PackValidation`,
  `PackInstallResult`, `NlsImport`.
- **English fast path**: built-in `"en"` is always first (`builtin_english_pack`), and
  `is_default_english(locale)` recognizes `en`, `en-US`, `en_GB`, ... Selecting English or
  calling `reset_to_english()` clears loaded labels; `tr` returns the fallback without disk I/O
  or JSON parsing.
- **Catalog & selector**: `LangPackManager.new()`, `catalog()`, `active()`,
  `select_locale(locale)`, `reset_to_english()`, `tr(key, fallback)` with per-key English
  fallback, `uninstall_pack(locale)`.
- **Install & discover**: `install_pack_json(...)`, `install_pack_json_simple(locale, json)`,
  `discover_packs_in_dir(dir)` (valid non-English `*.json` files, sorted by name),
  `register_packs_from_dir(dir)`.
- **Validation**: `validate_pack_json(locale, text)` and `validate_pack_bytes(locale, bytes)`
  check locale tags, schema, 16 KiB limit, UTF-8, unknown keys, label type/limits/control
  characters and `{0}`/`{1}` placeholder preservation, returning coverage and missing keys.
- **VS Code `nls` import**: `import_vscode_nls_json(locale, text)` converts
  `{"contents": {"key": "..."}}` (string or `{"message": "..."}` values) into Aorta pack JSON,
  preserving only the 38 display keys and counting skipped keys.

Starter packs live in `packs/es.json`, `packs/fr.json`, `packs/de.json` and `packs/ja.json` and
can be checked with `node tools/check-display-pack.mjs packs/<lang>.json`.
