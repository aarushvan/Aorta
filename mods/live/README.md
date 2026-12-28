# aorta.live

External-change detection for open folders and open files, built on `pkg/watch`. It reports tree
adds/removes/changes and open-file reloads/conflicts, debounces bursts, ignores the editor's own
save echoes by content fingerprint, follows on-disk renames of open files, and classifies every
file conflict through `aorta.conflict_decide` (`core/conflicts.blood`).

## What works

- **Folders**: `Live.watch_root(path)` recursively watches a folder and seeds a metadata snapshot.
  External create, modify, directory add/remove, and delete are reported as `LiveEvent.Tree` with
  net deltas against the snapshot (create+delete inside one debounce window cancels out). Newly
  added directories include their contents.
- **Open files** (inside or outside watched folders): `Live.add_file` tracks base text, dirty
  flag and metadata. Content changes are read only when the stat fingerprint changed or the
  watcher named that exact path; a periodic scan (default 200 ms, configurable) catches files
  outside watched folders. Clean changes produce `.Reload`; dirty changes produce `.Compare`
  (`keeps_buffer`, `needs_prompt`). Deletion produces `.Close` (clean) or `.Recreate` (dirty);
  non-UTF-8/unreadable files produce `.Retry` and are never read or overwritten.
- **Own-save echoes**: `Live.mark_saved(file, path, text)` records the content hash plus stat
  snapshot. For an open file it also makes the buffer clean against that text, so the save's
  watcher echo produces no `FileChanged`; the tree's `Changed` echo for that path is suppressed
  and the snapshot is still advanced. A later real external edit is reported against the saved
  text. (An own save that creates a brand new path still reports `Tree.Added`; a later `Changed`
  for that save is suppressed.)
- **Debounce/coalescing**: `pkg/watch` coalesces inside its `coalesce_ms` window, then the module
  holds touched tree paths until `debounce_ms` of quiet, applying net deltas at flush. Rapid
  writes collapse to one `Tree.Changed`.
- **Rename detection**: when a watched open file disappears, the module waits a rename grace
  window (`set_rename_grace_ms`, default 120 ms). On macOS, a positive grace period allows up
  to four such windows plus the tree debounce for delayed FSEvents. Zero disables the wait.
  A recently added file under an active root must match the baseline content and encoding,
  match the original file identity when available, and have no other open buffer. The watcher
  emits `FileRenamed { file, from, to }` and keeps tracking the file at the new path.
- **Overflow/rescan**: dropped watcher events are detected via `watch.Overflow`; the module
  re-arms, rescans that root, emits the net tree deltas and a `Rescan { root, root_id }`.
  `Live.rescan(root_id)` does the same on demand. `Rescan` is also useful after an explicit
  refresh.
- **Cancellation**: `Live.cancel_pending()` drops debounced-but-unemitted tree events;
  `Live.unwatch_root(root_id)` logically stops a root (its events are ignored); `Live.close()`
  releases the watcher. `Live.forget_file(file)` stops tracking a closed tab.

## Test commands and real output

Run from `Aorta\`:

```
tools\hb.ps1 -Lane live check mods/live
ok: check

tools\hb.ps1 -Lane live test mods/live --engine native
ok listed=0 picked=20 executed=20 passed=20 failed=0 skipped=0 refused=0
```

Tests create real throwaway directories through `std.test.TempDir`, write/rename/remove real
files, exercise the real Windows watcher, and clean every directory with `close_quiet`. They
cover pure hashing, tree add/change/dir/remove, burst debounce, clean reload vs dirty conflict,
own-save echo suppression, delete and non-UTF-8 inaccessible handling, rename tracking,
cancellation/unwatch, and rescan deduplication.

## App state and integration

`Live` is a `linear struct` because it owns `watch.Watch` (a kernel handle that must be closed).
**Keep one `Live` outside the app's `S` type of `ui.app.Runner.next`** (for example in the
runner/runtime struct beside the window, not in `S`). Everything the app needs in `S` is plain:
the numeric file ids it assigns and the events it receives. `Live` itself is not `Storable`.

### Startup / folder open

```blood
let live: Live = Live.open(60u64)?                    // needs Fs; fails IoError
Live.set_poll_ms(mut live, 200u64)                   // optional (0 = check open files every poll)
Live.set_rename_grace_ms(mut live, 120u64)           // optional
let root_id: u32 = Live.watch_root(mut live, folder).unwrap_or(0u32)  // needs Fs, Clock
```

Call `watch_root` whenever the user opens/switches a folder. Calling it again for the same
folder returns the existing root id. `Live.open_with(move cfg)` accepts a custom `watch.Config`
(its `coalesce_ms` is the debounce window).

### Registering open files / answering input

```blood
Live.add_file(mut live, file_id, full_path, base_text, dirty) // needs Fs, Clock
Live.set_dirty(mut live, file_id, dirty)                      // after edits
Live.mark_saved(mut live, file_id, full_path, text)           // immediately after the app's own save
Live.accept_disk(mut live, file_id)                           // after reloading a clean buffer from disk
Live.forget_file(mut live, file_id)                           // when the tab closes
```

Pass the on-disk base text (or buffer text for an untracked/new buffer) to `add_file`. After a
`.Compare`/`.Recreate` choice that discards disk and keeps the buffer, do nothing (the module will
not re-report the same disk text); if the app later saves, call `mark_saved`. After accepting
disk, call `accept_disk`.

### Each UI frame

```blood
let events: Vec<LiveEvent> = Live.poll(mut live)   // needs std.os.Libc, Fs, Clock; never blocks
for i in 0..events.len() {
    match events[i] {
        LiveEvent.Tree { path, kind, change } => { /* refresh tree row for path */ },
        LiveEvent.FileChanged { file, path, base, disk, dirty, decision } => {
            // decision.action: Reload (clean), Compare (dirty); disk has new text, base is old
        },
        LiveEvent.FileDeleted { file, path, dirty, decision } => {
            // Close (clean) or Recreate (dirty, prompt)
        },
        LiveEvent.FileRenamed { file, from, to } => { /* update tab path */ },
        LiveEvent.FileInaccessible { file, path, dirty, decision } => { /* Retry, keep buffer */ },
        LiveEvent.Rescan { root, root_id } => { /* optional derived-view refresh */ },
        _ => ()
    }
}
```

`poll` performs one non-blocking `watch.next_batch(..., 0)` pump, applies debounce flushes,
stats/changes open files, and returns only ready events. No kernel wait and no long scan happens
on the UI thread beyond lightweight `stat`/`list` calls; keep the call once per frame.

### Query / utility calls

- `Live.file_base(live, file) -> Option<str>`, `Live.file_path(live, file) -> Option<str>`,
  `Live.is_dirty(live, file) -> bool`, `Live.watch_failed(live) -> bool`
- `Live.rescan(mut live, root_id) -> Vec<LiveEvent>` (on demand; re-arms the watcher)
- `Live.cancel_pending(mut live)`, `Live.clear_echoes(mut live)`,
  `Live.unwatch_root(mut live, root_id) -> bool`
- `text_hash(text) -> u64` (xxh64 of the UTF-8 bytes with seed 0, stable)

### Exit

```blood
Live.close(move live)   // needs Fs; closes the kernel watcher and frees state
```

Call once on app exit, after the last `poll`. Every `Live` must be consumed by `close`.

## Package note

`mods/live/package.blood` declares `ffi: Ffi { symbols: [] }` solely so the package holds the
`.Ffi` capability needed to provide `std.os.Libc` in tests/root for `pkg/watch`'s non-blocking
pump; the module declares no C symbols of its own. Its dependency on `aorta` supplies
`ConflictDecision` / `conflict_decide`.

## Known gaps

- **`pkg/watch` has no per-root detach API.** `Live.unwatch_root` is logical: the kernel handle
  stays attached (and `Watch.count()` includes it) until `Live.close`. Re-watching the same path
  reuses the existing root id and snapshot instead of attaching a second handle.
- **`pkg/watch` events carry no content fingerprint**, only `path` and `Create/Update/Delete`.
  Own-save suppression is therefore module-side: tree echoes are matched by recorded stat stamp
  or content hash (`mark_saved`); a save that never calls `mark_saved` looks external.
- **Rename detection is content-based and root-scoped.** It only pairs an open file's
  disappearance with a newly added file under an active watched root whose text hashes to the
  buffer base. Renames outside watched folders appear as `FileDeleted`; a rename combined with an
  edit appears as delete (or change at the new path is not associated).
- **File reads are UTF-8 only** via `std.sys.Fs.read_text`, matching the editor's text model;
  binary/non-UTF-8 open files report `FileInaccessible` rather than changed bytes.
- **Conflict decisions only classify**; the app owns the compare/prompt UI and the actual
  reload/save actions (the original skeleton comment mentioned a three-way merge, which is not
  implemented here and was not required by the tracked event API).
- **Watcher paths use the attached root's spelling** (backslashes on Windows). The module
  normalizes comparison keys and returns paths in the spelling the watcher/filesystem uses;
  callers should compare with the same host path helpers.
- No UI is drawn by this module; it exposes data and decisions only, so app house style is
  unaffected.
