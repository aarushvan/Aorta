# aorta.extensions

Local extension manifest discovery. Scans one extensions directory, reads each direct child
folder's `package.json`, and returns typed summaries. Nothing is executed, activated, imported,
downloaded or sent over the network; manifests are only parsed as data.

## What works

- `aorta.extensions.scan(root)` lists direct child folders of `root`, skipping plain files and
  hidden entries (names starting with `.`). For each folder it reads `package.json` (at most
  `MAX_MANIFEST_BYTES`, 1 MiB) and either records a `Discovered` manifest or an `Issue`.
- `aorta.extensions.parse(text)` parses one manifest without touching the filesystem and returns
  `.Ok(Manifest)` or `.Err(Issue)` (with empty `folder` / `manifest_path`; `scan` fills those in).
- Typed fields: `id` (explicit `id`, else `publisher.name`, else `name`), `name`, `version`,
  `display_name` (`displayName`, falling back to `name`), `description`, `publisher`,
  `engines: Vec<Engine>` (string-valued entries of the `engines` object), and
  `contributes: Vec<Contribution>` — one summary per top-level key of `contributes` with the item
  `count` and item labels (`title`, `id`, `name`, `label`, `command`, or a plain string).
- Validation: `name` must be non-empty letters/digits/`-`/`_`; `version` must be a non-empty string
  without whitespace; `id` must be non-empty letters/digits/`-`/`_` with single `.` separators.
  Optional fields of the wrong JSON type are ignored rather than failing the manifest.
- Every failure is reported, never raised: `RootMissing`, `RootUnreadable`, `MissingManifest`,
  `Unreadable`, `TooLarge`, `Malformed`, `NotObject`, `BadName`, `BadId`, `BadVersion`.
  `scan("")`, a missing directory, or a non-directory root sets `root_problem`; a good folder is
  still returned when other folders are broken.
- Helper calls: `ScanResult.find(id)` (first match), `ScanResult.ok_count()`,
  `ScanResult.issue_count()`, `ScanResult.is_clean()`, `Manifest.engine_version(name)`,
  `Manifest.contribution(kind)`, `Issue.format()`.

## Public API (namespace `aorta.extensions`)

Constants: `MAX_MANIFEST_BYTES`, `MANIFEST_FILE`.

Types: `Engine { name, version }`, `Contribution { kind, count, names }`,
`Manifest { id, name, version, display_name, description, publisher, engines, contributes }`,
`IssueKind`, `Issue { folder, manifest_path, kind, detail }`,
`Discovered { folder, manifest_path, manifest }`,
`ScanResult { root, found, issues, root_problem }`.

Functions: `parse(text) -> Result<Manifest, Issue>`, `scan(root) -> ScanResult needs { std.sys.Fs }`,
`Issue.format(i) -> str`, `Manifest.engine_version(m, engine) -> Option<str>`,
`Manifest.contribution(m, kind) -> Option<Contribution>`, `ScanResult.find(r, id) -> Option<Manifest>`,
`ScanResult.ok_count(r) -> u64`, `ScanResult.issue_count(r) -> u64`, `ScanResult.is_clean(r) -> bool`.

## App integration

Add `Dep { name: "aorta.extensions" }` to `app/package.blood`. No UI is drawn by this module.

- On startup / when the user runs "Reload Extensions": call
  `aorta.extensions.scan(extensions_dir)` and store the returned `ScanResult` in app state.
  `extensions_dir` is a plain path chosen by the app (for example under the user's config folder).
  To show what was found, iterate `result.found` (`d.manifest.display_name`, `d.manifest.id`,
  `d.manifest.version`) and `result.issues` (`i.format()`); if `result.root_problem` is `.Some(p)` the
  folder itself could not be listed.
- Each frame: no call. The module keeps no timers, handles or background work.
- On input: no call unless the user asks to rescan, then call `scan` again (local directory read,
  bounded by `MAX_MANIFEST_BYTES` per manifest).
- On exit: no call. Nothing to close and no files are written.
- State: `ScanResult` contains only `str`, `Vec`, `Option`, plain structs and `@derive(Copy, Eq)`
  enums, so it fits `std.Storable` inside the `S` type of `ui.app.Runner.next`. No linear handle or
  external resource must live outside it.

## Known gaps

- Only direct child folders and only `package.json`; no workspace-level scanning, nested extension
  folders, symlink following, or file-watching. Rescanning is the caller's decision.
- Manifests must be strict JSON (no comments or trailing commas); UTF-8 BOM is rejected as
  `Malformed`. A file larger than `MAX_MANIFEST_BYTES` is read and then refused as `TooLarge`.
- Duplicate ids are all kept in `found`; `find` returns the first in listing order.
- `version` is checked only for being non-empty without spaces; engine ranges are not evaluated.
- `main`, `activationEvents`, `extensionDependencies` and other manifest fields are not read, and
  contribution summaries only collect labels, not full command/theme/language data.
- No UI view or panel is included; presentation is left to the app.

## Tests

Run from the Aorta folder:

```
powershell -NoProfile -ExecutionPolicy Bypass -File tools\hb.ps1 -Lane extensions test mods/extensions --engine native
```

Real output:

```
ok listed=0 picked=6 executed=6 passed=6 failed=0 skipped=0 refused=0
```

The six tests cover full parsing, id/optional-field fallbacks, malformed/invalid manifests,
a mixed real directory scan in a temp directory, missing/non-directory/empty roots, and unreadable
binary manifest text. All filesystem tests use `std.r#test.TempDir` and `provide { std.sys.Host }`.
