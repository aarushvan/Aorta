# aorta.sync — local settings profiles

Local export and import of Aorta editor preference profiles. No network, no cloud, no secrets
and no changes to `settings.json`. Profiles are plain versioned JSON files in a folder the app
chooses, and every write is either an exclusive create or an atomic replace.

## Files

- `package.blood` — package `aorta.sync`, caps `[.Fs]`, test caps `[.Env, .Fs]`.
- `sync.blood` — the whole public API and its native tests, namespace `aorta.sync`.

## What works

- **Profile model** `Profile { name, font_size, tab_size, insert_spaces, trim_trailing_whitespace, autosave, theme }`,
  with `Autosave { Off, OnFocusLoss, AfterDelay }` (wire words `"off"`, `"focus"`, `"delay"`).
  `shell` and `compiler_path` are deliberately **not** part of a profile: they name programs on
  the local machine and should not travel to another machine or person.
- **Serialize** `to_json(p)` → readable pretty JSON ending in a newline, with `"kind": "aorta.profile"` and `"version": 1`.
- **Parse / validate** `parse_profile(text)`:
  - strict JSON with `deny_unknown_fields` (so a full `settings.json`, including `shell`, is refused),
  - accepts a UTF-8 byte order mark, limited to `MAX_PROFILE_BYTES` (65,536 bytes),
  - requires `kind` and `version`; missing preference keys take their defaults,
  - checks `font_size` in 6..72, `tab_size` in 1..16, `theme` 1..64 bytes of non-control text,
    `name` 1..48 bytes, no leading/trailing whitespace and no control characters,
  - reports a `Problem { kind, field, message }` naming the field; `Problem.format()` is one sentence.
- **File names** `file_name(name)` / `profile_path(dir, name)`: `profile-<lowercase hex of UTF-8 name>.json`.
  A name can never contain a path separator, so it cannot escape the profile folder, and names are
  case-sensitive and collision-free even on Windows.
- **Store / list** `save_profile(dir, p, overwrite)`, `list_profiles(dir)`, `find_profile(dir, name)`, `must_find(dir, name)`.
  - The folder is created lazily. A missing folder lists as empty.
  - A new profile is written with `OpenHow.CreateNew` (exclusive); replacing requires `overwrite: true`
    and uses `std.sys.Fs.write_atomic`. Without it the call fails with `ProblemKind.Conflict` and
    the existing file is untouched byte for byte.
  - Listing only reads `profile-*.json` regular files and checks that each file's name matches the
    name inside. Broken, oversized, wrong-version, duplicated or misplaced files are reported in
    `Catalog.skipped` and never changed or deleted. Unrelated files are ignored.
- **Export** `export_to_file(path, p, overwrite)` to any user-chosen path. Refuses an existing file
  with `ProblemKind.Conflict` unless `overwrite: true`; never creates parent folders.
- **Conflict handling** `prepare_import(incoming, existing)` / `prepare_import_in(dir, incoming)` and
  `import_profile(dir, incoming, resolution, confirm_overwrite)`:
  - a free name is always saved;
  - `Resolution.KeepExisting` leaves the stored profile and saves nothing;
  - `Resolution.Replace` changes the stored profile only when `confirm_overwrite` is true (an
    unconfirmed Replace saves nothing and keeps the original);
  - `Resolution.Rename` saves the incoming profile under a free numbered name (`"Work (2)"`,
    `"Work (3)"`, …), shortened on a character boundary to stay within 48 bytes, with `name`
    updated to the new name.
  - `Pending { incoming, conflict, existing, suggested }` describes the choice before anything is written.
- **State for the app**: `State` (dir, profiles, skipped, pending, message, ok, problem) with
  `State.open(dir)`, `State.reload`, `State.begin_text`, `State.begin_file`, `State.resolve`,
  `State.cancel`, `State.export_file`. None of these can fail or trap; each leaves a sentence in
  `message`, a flag in `ok`, and (on failure) a `ProblemKind` in `problem`, so a `.Conflict` tells the
  app to ask for overwrite confirmation.
- **Stdout/files** nothing is printed; only the profile folder and the explicit export path are
  written, both inside temporary directories in tests.

## App state and `std.Storable`

`State` (and `Profile`, `Pending`, `Problem`) is made only of owned `str`, numbers, enums, `Vec` and
`Option`; it holds no views, linear values, closures, timers or handles. It **does fit
`std.Storable` for `ui.app.Runner`'s `S`** and may live directly in the app state. The test
`State fits std.Storable for Runner state` checks this at compile time. Nothing needs to live outside `S`.

## Integration calls (nothing in `app/` was changed)

Add to `app/package.blood` dependencies:

```blood
Dep { name: "aorta.sync" }
```

Add the state field to the runner's `S`:

```blood
sync: aorta.sync.State = aorta.sync.State {}
```

The app picks a profiles folder under its own data folder, e.g. `std.path.join(s.store.root, "profiles")`.

**Each frame:** no call into `aorta.sync`. Draw from `s.sync.profiles`, `s.sync.pending`
(`incoming`, `existing`, `suggested`), `s.sync.skipped`, `s.sync.message`, `s.sync.ok`
(`c.theme.c_text()` when true, `c.theme.c_error()` when false). There is no animation or async work.

**On input / messages:**

- Open or refresh the profile screen: `s.sync = aorta.sync.State.open(dir)` (or `s.sync.dir = dir; s.sync.reload()`).
- Export the selected `p := s.sync.profiles[i]` to a user-chosen `path`:
  `if s.sync.export_file(p, path, false) { done } else if s.sync.problem == .Some(.Conflict) { ask }`.
  Only after the user confirms overwrite: `s.sync.export_file(p, path, true)`.
- Import a user-chosen file: `if s.sync.begin_file(path) { ... }`. `s.sync.pending` is then filled.
- Resolve a pending import (for a conflict show Keep existing / Save as `suggested` / Replace):
  - `s.sync.resolve(.KeepExisting, false)`
  - `s.sync.resolve(.Rename, false)`
  - `s.sync.resolve(.Replace, false)` reports `.Conflict` in `s.sync.problem` and keeps `pending`;
    only after the user confirms call `s.sync.resolve(.Replace, true)`.
  - `s.sync.cancel()` clears `pending`.
- Without `State`, call `aorta.sync.parse_profile(text)`, `to_json(p)`, `save_profile(dir, p, false|true)`,
  `export_to_file(path, p, false|true)`, `list_profiles(dir)`, `import_profile(dir, p, .Rename, false)` directly.

**On exit:** no call into `aorta.sync`. Every write happens synchronously inside the action call
and is complete before it returns, so there is no pending buffer, timer, process or window to close.

## Known gaps

- There is no rendered settings/profile screen in this package; the app draws it from `State`.
- Import replaces/renames whole profiles; it does not merge individual fields or auto-apply an
  imported profile to live settings (the app copies the chosen `Profile` fields through its own
  setting-change calls).
- Theme is validated as a non-empty name, not against the app's registered theme list.
- Overwrite protection is a confirmation argument plus exclusive-create / atomic-replace files;
  there is no cross-process lock, so two editors saving the same profile at the same instant end
  with one complete version or the other (never a torn file).
- Profile names are compared case-sensitively and must match exactly.
- `list_profiles` returns profiles in directory order (hex file-name order), not alphabetical order.
- No delete or rename-a-stored-profile API; no encryption or signing (a profile is local plain JSON,
  and should not be used to carry secrets).

## Tests

Exact command, run from `Aorta`:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\hb.ps1 -Lane sync test mods/sync --engine native
```

Real output (11 native tests, all using `std.r#test.TempDir` under the system temp folder and cleaned up):

```text
ok listed=0 picked=11 executed=11 passed=11 failed=0 skipped=0 refused=0
```

`tools\hb.ps1 -Lane sync check mods/sync` also prints `ok: check`.
