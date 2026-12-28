# aorta.store

Everything Aorta keeps outside project files: crash recovery, session restore, recent lists and
hand-edited settings. All writes go through a flushed temporary sibling and rename; shared files
are guarded by `store.lock`; damaged shared files are moved to `aside`, never deleted. Project
files are only read by recovery (`base_state`), never opened for writing here.

## Startup and exit

```blood
let s = store.locate(exe_dir)                 // or store.open_store(root) for a temp/fixture
let setting_file = store.load_settings(s)     // defaults plus problems/note
let recent = store.load_recent(s)             // .value is Recent, .note is Option<str>
let session = store.load_session(s)           // .value is Session, .note is Option<str>
let claim = store.claim(mut s)                // linear; keep outside Runner state; release on exit
// After claim, run store.recover(s) off the UI thread or through worker Job.Recover.
// store.release(s, move claim) on exit; snapshots still present are offered next start.
```

`Store`, `Session`, `Tab`, `Recent`, `Settings`, `SettingsFile`, `Problem`, `Draft`, `Found`,
`Recovered`, `Job` and `Event` are plain data and can live in `Runner.next` state
(`std.Storable`). `Claim` is linear and must stay outside that state. Worker channels (`Job`/`Event`)
and the forked worker task are also outside plain state.

## Per frame / worker

```blood
store.queue(mut jobs, store.Job.Snapshot { draft })
store.queue(mut jobs, store.Job.SaveSession { session })
store.pump(mut jobs, to_worker)               // non-blocking; unsent jobs stay queued
// Drain events each frame; one forked store.serve(s, jobs, events) does jobs in order.
// At exit the app may call store.run_job(s, job) directly for remaining work.
```

Jobs: `Snapshot`, `Saved`, `Discard`, `SaveSession`, `NoteRecent`, `ForgetRecent`, `ChangeSetting`,
`Recover`, `ReadSnapshot`. Events: `Done`, `RecentChanged`, `SettingsChanged`, `RecoveredList`,
`SnapshotText`, `Failed { message }`.

## On input / save / close

- Dirty buffer changed: queue `.Snapshot { draft: Draft { key, path, name, base, revision, text } }`.
  `key` is `buffer_key(id)` for a new buffer or the `Found.key` it was restored from; `base` is
  `fingerprint(bytes)` of the file as last read/written, empty for untitled; cap 32 MiB.
- Revision `r` reached its file: queue `.Saved { key, revision: r }`. It keeps the snapshot when
  it was written by this instance for a newer revision, otherwise deletes it.
- User discards changes: queue `.Discard { key }`.
- Recovery at startup: queue `.Recover`, then on `RecoveredList { found }` present
  `found.items` newest first and `found.notes`; read text with `.ReadSnapshot { key }`.
  Check `base_state(found)` before saving over the original (`Same`, `Changed`, `Missing`,
  `Unreadable`, `Untitled`). Ignored offers stay on disk for the next start.
- Session/recent: queue `.SaveSession { session }`, `.NoteRecent { kind, path }`,
  `.ForgetRecent { kind, path }`; apply returned `RecentChanged`/`SettingsChanged`.
- Settings edited in-app: queue `.ChangeSetting { change }`; it preserves comments, layout and
  unknown keys and refuses invalid files/unacceptable values with `Failed { message }`.
  A direct call is `change_setting(s, change)` (fails `IoError` or `Problem`).

Direct calls used by fixtures and tests: `load_session`, `save_session`, `load_recent`,
`note_recent`, `forget_recent`, `load_settings`, `parse_settings`, `ensure_settings`,
`change_setting`, `claim`, `release`, `write_snapshot`, `saved`, `discard`, `read_snapshot`,
`base_state`, `recover`, `fingerprint`, `buffer_key`, `same_path`.

## Limits and known gaps

- `MAX_TABS` 200, `MAX_RECENT` 20; one running editor keeps at most 128 snapshots / 256 MiB,
  32 MiB per snapshot. Recovered snapshots are never dropped to fit.
- With several windows open, the last session save wins; the recent list is shared under the lock.
- `Store.locate` uses `%LOCALAPPDATA%\Aorta` or `~/Library/Application Support/Aorta`, or
  `data` beside the program when a `portable` file is present.
- The module does not itself wire into `app/`; the app must make the calls above.
- Read-only folders are detected during writes; recovery is off when `claim` cannot create its
  folder and `Store.problem` explains why.

## Test

    tools\hb.ps1 -Lane store check mods/store
    tools\hb.ps1 -Lane store test mods/store --engine native

All tests use temporary directories (`std.r#test.TempDir`) and never touch project files.
