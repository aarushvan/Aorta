# aorta.files

Safe Windows file-explorer operations for Aorta: create, rename, move, duplicate and recycle.
Blood only; the Win32 calls (`SHFileOperationW`, `SHQueryRecycleBinW`, `MoveFileExW`,
`CopyFileExW`, `GetFullPathNameW`, `GetLastError`, `lstrcpyW`) sit behind the `FilesShell` extern
service declared in `files.blood` and are linked against `shell32` by `package.blood`.

## What it guarantees

- A user-typed name is only ever a single path component: `valid_name` rejects empty names, `.`/`..`,
  `/` and `\`, `:`, `* ? < > | "`, control characters, trailing spaces or dots, reserved DOS device
  names (`CON`, `PRN`, `AUX`, `NUL`, `CONIN$`, `CONOUT$`, `COM1`..`COM9`, `LPT1`..`LPT9`, plus
  the superscript-digit forms `COM¹`/`COM²`/`COM³` and `LPT¹`/`LPT²`/`LPT³`, with or without an
  extension and ignoring spaces before the first dot, so `CON .txt` is refused too) and names over
  255 UTF-16 units. `create_file`, `create_dir` and `rename` take a parent/item path plus a
  validated name, so typed text can never traverse out of the folder.
- Creates, renames and moves never replace an existing entry. Collisions fail with `Exists` and
  leave both entries alone. `duplicate` picks the first free `name - Copy`, `name - Copy (2)`, ...
  sibling itself and copies with `COPY_FILE_FAIL_IF_EXISTS`.
- Renaming or moving only changes letter case is treated as the same entry, not a collision.
- A folder cannot be moved into itself or a descendant (`IntoItself`).
- `recycle` uses `SHFileOperationW` with `FOF_ALLOWUNDO | FOF_SILENT | FOF_NOCONFIRMATION |
  FOF_NOERRORUI`, so no shell dialog can appear. Drive roots, UNC share roots, `$Recycle.Bin` and
  `System Volume Information` entries are refused with `Protected`.
- Every public operation returns the resulting absolute path (or fails with `FilesError`);
  `error_text` turns an error into a short sentence for the status line.

## Public API

```blood
namespace aorta.files;

@derive(Eq, Show)
pub enum FilesError {
    EmptyName,
    InvalidName { name: str },
    InvalidPath { path: str },
    NotFound { path: str },
    Exists { path: str },
    NotDirectory { path: str },
    CrossVolume { path: str },
    IntoItself { path: str },
    Protected { path: str },
    Unsupported { path: str },
    Denied { path: str },
    Io { path: str, code: i32 },
}

// Pure helpers (no services, no filesystem).
pub fn valid_name(name: str) -> bool
pub fn check_name(name: str) fails { FilesError }
pub fn trim_path(path: str) -> str
pub fn leaf_name(path: str) -> str
pub fn parent_dir(path: str) -> str
pub fn split_name(name: str) -> (str, str)
pub fn copy_name(stem: str, ext: str, n: u64) -> str
pub fn is_root(path: str) -> bool
pub fn join_path(dir: str, name: str) -> str
pub fn same_path(a: str, b: str) -> bool
pub fn error_text(error: FilesError) -> str

// Operations. All need std.sys.Fs and aorta.files.FilesShell.
pub fn create_file(parent: str, name: str) -> str needs { std.sys.Fs, FilesShell } fails { FilesError }
pub fn create_dir(parent: str, name: str) -> str needs { std.sys.Fs, FilesShell } fails { FilesError }
pub fn rename(path: str, new_name: str) -> str needs { std.sys.Fs, FilesShell } fails { FilesError }
pub fn move_into(path: str, dest_dir: str) -> str needs { std.sys.Fs, FilesShell } fails { FilesError }
pub fn duplicate(path: str) -> str needs { std.sys.Fs, FilesShell } fails { FilesError }
pub fn recycle(path: str) needs { std.sys.Fs, FilesShell } fails { FilesError }
pub fn copy_dest(dir: str, name: str) -> str needs { std.sys.Fs } fails { FilesError }
pub fn recycle_info(root: str) -> Option<(i64, i64)> needs { FilesShell }
```

Returned paths are absolute and use the host separator (`\` on Windows, `/` on macOS; `join_path`
form). Paths coming from `explorer_list` / `std.path.join` may use the other slash; compare them
with `same_path(a, b)` or pass them straight back in (the module canonicalises input with
`GetFullPathNameW`, which does not follow symbolic links or junctions).

### Behaviour notes

- `create_file(parent, name)` creates an empty file with `CreateNew`; it fails `Exists` for an
  existing file or folder and `NotFound`/`NotDirectory` when `parent` is missing or a file.
- `create_dir(parent, name)` creates one folder with mode `0755` (ignored on Windows); fails `Exists`
  when taken.
- `rename(path, new_name)` only renames inside the item's current folder.
- `move_into(path, dest_dir)` keeps the item's leaf name. Files may cross volumes (Windows copies
  and deletes); folders crossing volumes fail `CrossVolume`. Moving into the current folder is a
  no-op.
- `duplicate(path)` copies files with `CopyFileExW` and folders recursively (children, nested
  folders). Symlinks and special files fail `Unsupported`; a failed folder copy removes its partial
  copy. Hidden files and `.git` are copied like any other child. `copy_dest` returns the first free
  `Copy` slot; if another process takes that slot between the probe and the exclusive create/copy
  (`Exists`), `duplicate` picks the next free slot (up to 64 attempts) instead of overwriting or
  failing spuriously.
- `recycle(path)` accepts files, folders and links. `recycle_info("C:\\")` returns
  `(item count, bytes)` or `None`.
- `Io { code }` holds a Win32 error code for file operations, or the raw `SHFileOperationW` return
  code for `recycle`.

## Integration with the app

`app/package.blood` must add the module as an FFI-allowed dependency:

```blood
Dep { name: "aorta.files", allow_ffi: true }
```

Because every operation needs `FilesShell`, the app's root(s) must provide it, alongside
`std.sys.Host` / whatever filesystem layer they already provide:

```blood
// app/main.blood
pub fn main() -> u8 needs { std.sys.Fs, std.sys.Env } {
    provide { ui.WindowHost, ui.desktop.DesktopSys, aorta.files.FilesShell } {
        provide { ui.desktop.Host.Live } { run() }
    }
}
```

Any `App` method that calls these operations adds `aorta.files.FilesShell` to its `needs` row.
App tests wrap their body in `provide { std.sys.Host, aorta.files.FilesShell } { ... }`.

### Calls the app makes

- **Each frame:** none. `aorta.files` has no frame callback, timer or animation; it draws nothing
  itself.
- **On input (context menu / key command / inline rename submit):** every call needs
  `std.sys.Fs, aorta.files.FilesShell` in the calling `App` method's `needs` row. `dir`, `path`,
  `dest_dir` may come straight from `explorer_list` / `std.path.join` (the module canonicalises
  them); `name` / `new_name` must be the raw text the user typed (one component, never a path).

  ```blood
  // Create file / Create folder: one call each, returns the new absolute path.
  let created_file: str = try { aorta.files.create_file(dir, name)? } catch { e => {
      self.status = aorta.files.error_text(e); return
  } }
  let created_dir: str = try { aorta.files.create_dir(dir, name)? } catch { e => {
      self.status = aorta.files.error_text(e); return
  } }
  // While the name field is edited, gate the confirm button on `aorta.files.valid_name(typed)`
  // (`check_name` is the same rule as an error: EmptyName or InvalidName).

  // Rename (inline submit or F2): new_name is only the new leaf, the item stays in its folder.
  let renamed: str = try { aorta.files.rename(path, new_name)? } catch { e => {
      self.status = aorta.files.error_text(e); return
  } }
  // The returned path differs only in letter case when the user changed case; match open buffers
  // and tree rows with `aorta.files.same_path(open_path, renamed)`.

  // Drag/drop move into an existing folder: keeps the leaf name.
  let moved: str = try { aorta.files.move_into(path, dest_dir)? } catch { e => {
      self.status = aorta.files.error_text(e); return
  } }

  // Duplicate: the module itself picks the first free `name - Copy`, `name - Copy (2)`, ...
  // sibling; the app never computes the copy name. Run folder duplicates on a worker (see Threading).
  let copy: str = try { aorta.files.duplicate(path)? } catch { e => {
      self.status = aorta.files.error_text(e); return
  } }

  // Recycle (Delete / context menu): call only after the user confirms the item may go to the
  // Recycle Bin. Returns nothing on success; the item's path is unchanged (pass it to tabs/tree
  // cleanup with `same_path`).
  try { aorta.files.recycle(path)? } catch { e => {
      self.status = aorta.files.error_text(e); return
  } }
  ```

  - On success update tabs/tree using the returned path (`same_path` for matching open buffers/tree
    rows, since tree rows may use `/`); on failure show `aorta.files.error_text(e)` on the status
    line. Nothing changed on failure (except a partial folder copy, already removed).
  - `aorta.files.copy_dest(dir, name)` is available if the app only wants to preview which copy
    name `duplicate` would choose; it only needs `std.sys.Fs`.
  - `aorta.files.recycle_info(root)` returns `Option<(i64, i64)>` (item count, bytes) for a volume
    root such as `"C:\\"`; it is read-only and not needed by normal UI flows.
- **On exit:** none. No window, process, handle or file descriptor is retained.

## State and `S` in `ui.app.Runner.next`

The module is stateless. Every call opens what it needs and closes it before returning (the
`CreateNew` descriptor is closed with `std.sys.close_quiet`; Win32 wide buffers and the shell
operation record are owned locals freed at return; the shell performs the recycle synchronously).
There is nothing to put in the app's `S` (`std.Storable`) type for file operations and no linear
handle to keep outside it. The app should keep any pending confirmation/rename text in its own
existing dialog state.

## Threading

All calls are synchronous. `create_file`, `create_dir`, `rename`, `move_into`, single-file
`duplicate` and a single small `recycle` are short operations, but recursive folder `duplicate`
and recycling a large tree can take a long time. Run those from a worker task and poll its result;
do not call them on the UI thread for folders that may be large.

## Tests

```powershell
tools\hb.ps1 -Lane files check mods/files
tools\hb.ps1 -Lane files test mods/files --engine native
```

The default native run reports `picked=30 executed=30 passed=30 failed=0 skipped=1` (the one
skipped entry is the opt-in Recycle Bin probe below).

- `files_tests.blood` covers name/path rules without touching disk and real temp-dir operations for
  create, rename (including case-only rename), move (file, folder, collisions, into-itself),
  duplicate (file, dotfile, recursive folder copies), and the non-destructive `recycle` refusals
  (drive roots, UNC share roots, `$Recycle.Bin` / `System Volume Information` components, missing
  items, empty paths) with survivors left intact.
- `files_collisions_tests.blood` covers case-insensitive create/rename/move collisions and
  `duplicate` skipping already-occupied `Copy`, `Copy (2)`, ... slots without overwriting.
- `files_rename_case_tests.blood` covers exact-name and case-only renames for files, folders,
  dotfiles and `same_path`.
- `files_reserved_names_tests.blood` covers reserved DOS device names and extensions, near-miss
  valid names, alternate data streams, trailing dots/spaces, control/forbidden characters,
  traversal and the 255 vs 256 UTF-16 unit limit (including surrogate pairs).

Every default test operates only inside fresh `std.r#test.TempDir` folders under `%TEMP%`, deletes
only those disposable folders, and never calls `SHFileOperationW`: the default suite does not write
to, or delete anything from, the real Recycle Bin.

### Opt-in Recycle Bin probe (excluded from the default suite)

`probes/files_recycle_probe.blood` holds one test,
`files.recycle probe sends a temp file and folder to the Recycle Bin`. It is marked
`@skip("writes to the real Recycle Bin; opt-in probe, see README.md")`, so the runner compiles it
but lists it as `skipped` and does not pick or execute it in the default run. It is excluded on
purpose because it sends two tiny fixtures it just created in a fresh temp folder to the REAL
Recycle Bin of the volume holding `%TEMP%`, which makes the result depend on the machine:

- if the Recycle Bin is disabled for that volume (policy "Don't move files to the Recycle Bin"), or
  the volume has none, the shell deletes permanently and the bin counter does not grow;
- `SHQueryRecycleBinW` counters can lag behind `SHFileOperationW` and are shared with every other
  process on the account (including anything emptying the bin), so `after >= before + 2` is racy;
- the recycled fixtures land in the user's real Recycle Bin.

To run it manually, delete the single `@skip(...)` line above the test in
`mods/files/probes/files_recycle_probe.blood`, run

```powershell
tools\hb.ps1 -Lane files test mods/files --engine native -k "probe sends" --show-output
```

and restore the `@skip(...)` line afterwards (the default command above must stay `skipped=1`).
The probe always asserts the file and folder are gone, their parent temp folder still exists and
`recycle` returned without error. It additionally asserts the bin item count grew by at least 2
only when `AORTA_FILES_RECYCLE_STRICT=1` is set in the environment.

## Known gaps

- Windows uses `shell32`/`kernel32` via `FilesShell`; macOS uses the POSIX implementation in
  `files_mac.c` (`renamex_np(RENAME_EXCL)` keeps moves no-replace and `recycle` moves items to
  `~/.Trash`, with `recycle_info` returning `None`). Linux is not built.
- Cross-volume folder moves fail `CrossVolume` (no copy-then-delete for folders).
- `duplicate` refuses symbolic links and special files rather than recreating links.
- `recycle` uses `SHFileOperationW`, which is limited to `MAX_PATH` (260 chars) and blocks while the
  shell works; long paths fail with `Io { code }` and the item stays in place. When the volume's
  Recycle Bin is disabled or the item is larger than the bin's limit, the shell succeeds by
  deleting permanently instead of recycling; the module cannot distinguish that from a normal
  recycle. The live Recycle Bin path is therefore covered only by the opt-in probe (see Tests).
- `rename`/`move_into` pre-check the destination with `std.sys.Fs.exists` and then call
  `MoveFileExW` without `REPLACE_EXISTING`, so a racing third party that creates the destination in
  between still cannot be overwritten; a racing change to the source or parent folders is outside
  this module's control.
- `create_file`/`create_dir`/`rename` use `GetFullPathNameW` lexically; a symlink or junction in a
  parent path is followed by Windows as usual for explorer operations.
