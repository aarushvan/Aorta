# `aorta.history`

Local per-file snapshot timelines kept in a caller-provided storage directory. Everything is
plain Blood + `std.sys.Fs`; there is no network, process or UI dependency.

## What works

- **Storage**: under `<root>/timelines/<sha256(normalized path)>/` each snapshot has a small text
  record in `meta/<id>.meta` and exact content bytes in `data/<id>.data`. Both are published with
  `std.sys.Fs.write_atomic`. Ids start at 1 per tracked path, and the key is the host-normalized
  path so equivalent spellings share a timeline.
- **Record**: `record` / `record_text` save content; identical consecutive content reuses the
  newest snapshot instead of creating a duplicate (only when that snapshot's data is still
  readable). Labels and paths are hex-encoded, so newlines, Unicode and binary content all
  round-trip.
- **List/get/read**: `list` returns valid records newest first (skipping damaged meta files),
  `get` returns one record, `read` returns verified bytes (size and SHA-256 checked; `.None` when
  the record is missing or the data is missing/corrupt).
- **Diff/summary**: `diff_summary(old, new)` gives line add/remove/kept counts with an LCS table
  (over the 1,000,000-cell budget it falls back to common prefix/suffix counts). NUL-containing
  or non-UTF-8 content is reported as `binary`. `Store.summary(path, older, newer)` does the same
  between two snapshots.
- **Safe restore**: `Store.restore` never silently discards newer target bytes. If the target
  already equals the snapshot it is `Unchanged` and nothing is written. If the target exists with
  different bytes, those bytes are preserved first as `backup`: either the newest snapshot with
  identical bytes is reused, or a new snapshot `before restore #<id>` is recorded at the caller's
  `at` timestamp. Only then is the target atomically replaced. With `expect: .Some(hash)` a
  changed or missing target returns `Conflict` and writes nothing. Missing/corrupt snapshots return
  `Missing`/`Corrupt` and never touch the target.
- **Prune**: `Store.prune(path, keep)` keeps the newest `keep` snapshots and removes older meta
  and data files, reporting removed/kept counts and freed bytes. `keep = 0` clears the timeline;
  later records continue after the highest remaining id. `record_bounded` records then prunes to
  the newest `keep` snapshots (at least the new snapshot is kept), and `list_bounded` returns only
  the newest `limit` records without opening older metadata.

## Public API (namespace `aorta.history`)

Types: `Store`, `Snapshot`, `DiffSummary`, `RestoreStatus`, `RestoreResult`, `PruneResult`.

Functions:

- `content_hash(bytes: [u8]) -> str`
- `Store.open(root: str) -> Store` (`needs { std.sys.Fs }`, `fails { std.sys.IoError }`)
- `Store.root(s: Store) -> str`
- `Store.record(s: Store, path: str, bytes: [u8], at: u64, label: str) -> Snapshot`
- `Store.record_text(s: Store, path: str, text: str, at: u64, label: str) -> Snapshot`
- `Store.list(s: Store, path: str) -> Vec<Snapshot>`
- `Store.list_bounded(s: Store, path: str, limit: u64) -> Vec<Snapshot>`
- `Store.record_bounded(s: Store, path: str, bytes: [u8], at: u64, label: str, keep: u64) -> Snapshot`
- `Store.get(s: Store, path: str, id: u64) -> Option<Snapshot>`
- `Store.read(s: Store, path: str, id: u64) -> Option<Vec<u8>>`
- `Store.restore(s: Store, path: str, id: u64, expect: Option<str>, at: u64) -> RestoreResult`
- `Store.prune(s: Store, path: str, keep: u64) -> PruneResult`
- `diff_summary(old: str, new: str) -> DiffSummary` (pure)
- `Store.summary(s: Store, path: str, older: u64, newer: u64) -> Option<DiffSummary>`

`Snapshot` fields: `id`, `at`, `size`, `hash`, `label`, `path`.
`DiffSummary` fields: `added`, `removed`, `kept`, `old_lines`, `new_lines`, `same`, `binary`.
`RestoreResult` fields: `status`, `path`, `snapshot`, `backup`, `bytes`, `current_hash`.
`RestoreStatus` variants: `Restored`, `Unchanged`, `Conflict`, `Missing`, `Corrupt`.
`PruneResult` fields: `removed`, `kept`, `freed`.

## App state and integration

`Store`, `Snapshot`, `DiffSummary`, `RestoreStatus`, `RestoreResult` and `PruneResult` contain only
`str`, `u64`, `bool`, `Option<u64>` and plain enums, so they fit the `S` type of `ui.app.Runner`
(`std.Storable`) directly. There are no handles to keep outside it; nothing to close on exit.

The package itself has no frame loop or input handling; the app drives it at these moments:

- **Startup / first use**:
  `let hist = aorta.history.Store.open(std.path.join(state_root, "history"))?` (catch
  `std.sys.IoError` and show a status message; keep `hist` in `S`).
- **After a successful buffer save to disk** (user action):
  `let snap = hist.record_text(path, saved_text, now_u64, "save")?` or
  `hist.record(path, file_bytes, now_u64, "save")?`; catch `IoError` and show `e.kind.message()`.
  `now_u64` is any caller timestamp in the same unit everywhere (for example
  `std.time.wall_ns().to_u64()` or milliseconds since the epoch).
- **On history input** (user opens the timeline panel): call `hist.list(path)?` and draw
  `snap.at`, `snap.label` and `snap.size`; selecting two entries calls
  `hist.summary(path, older_id, newer_id)?` and shows `added`/`removed`/`kept` (or "binary");
  selecting one entry calls `hist.read(path, id)?` to preview.
- **On restore input** (user confirms a snapshot): pass `.None` to restore unconditionally with
  backup, or pass `.Some(aorta.history.content_hash(current_disk_bytes))` (or the last known
  snapshot hash) to detect concurrent changes. Inspect `res.status`: on `.Restored` reload the
  buffer from disk and mention `res.backup`; on `.Unchanged` just close the panel; on `.Conflict`
  offer "restore anyway" (call again with `.None`); on `.Missing`/`.Corrupt` report it and leave
  the buffer alone. The `at` argument becomes the backup snapshot's timestamp.
- **On prune input or exit** (optional, user setting): `hist.prune(path, keep)?`; report
  `removed`, `kept`, `freed`. No exit call is required otherwise.

## Known gaps

- No locking between processes; concurrent writers/recorders in two editor processes can race on
  ids or last-writer-wins. Single-process app use is assumed.
- Timestamps are caller-supplied `u64`; the package never reads the clock.
- Restoring into a target whose parent directory does not exist fails `IoError` from
  `write_atomic`; the app should keep the target's parent directory present.
- `list` returns metadata even if a data file later went missing; `read`/`restore` verify data
  size and SHA-256 and report it via `.None` / `.Corrupt`.
- Pruning does not remove empty timeline folders and does not garbage-collect orphan `.data`
  files left by an interrupted record (they are ignored by `list`/`read`).
- The diff is a summary (counts), not a unified patch text; no word-level diff or three-way merge.
- Path identity is lexical host normalization only; symlink aliases and case-only differences on
  case-sensitive filesystems are not folded.

## VS Code platform ports

- `backup.blood`: port of `platform/backup` (`common/backup.ts`, `node/backup.ts`,
  `electron-main/backupMainService.ts`): backup home root layout, workspace/folder/empty-window
  backup tracking, folder hash (md5, lowercased on Windows/macOS), `workspaces.json` metadata
  serialize/deserialize/validate, migration and dirty-workspace detection. `backup_tests.blood`
  ports all 28 upstream cases from `backupMainService.test.ts`.
- `history_widget.blood`: port of `platform/history` (`contextScopedHistoryWidget.ts`,
  `historyWidgetKeybindingHint.ts`): widget registration/focus/blur/dispose, history navigation
  context keys, `history.showPrevious`/`history.showNext` when conditions and keybinding hint.
  `history_widget_tests.blood` covers it with its own tests.

## Tests

Run from `Aorta`:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\hb.ps1 -Lane history test mods/history --engine native
```

Real output of this run:

```text
ok listed=0 picked=220 executed=220 passed=220 failed=0 skipped=0 refused=0
```

Coverage: record/list/get/read (text, labels with newline/Unicode, binary bytes, dedup, independent
files), pure and stored diff summaries (edits, reverse order, binary, missing ids), restore
(backup reuse, new backup of unrecorded newer bytes, conflict, unchanged, missing target, expected
hash on missing target, missing id, corrupt data, safety backup staying readable when the newest
snapshot's data is missing), pruning and id continuation, normalized path spellings sharing a
timeline, malformed/damaged meta records being skipped, and navigation parity cases. All file tests
use `std.r#test.TempDir` temporary directories.
