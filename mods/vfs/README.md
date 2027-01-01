# `aorta.vfs` — Virtual Workspaces & Filesystem Provider Engine

Native Blood 0.0.23 module (`namespace aorta.vfs`, `std.Storable`, `caps: []`) providing a
virtual URI codec, in-memory filesystem backend, workspace mount registry, change-event
queue, and JSON workspace snapshot persistence. No GUI, OS filesystem, or network access.

## Files

- `package.blood` — package `aorta.vfs` (`caps: []`, `test_caps: []`).
- `vfs.blood` — all types and operations.
- `vfs_tests.blood` — 23 native tests covering URI parsing/formatting/normalization,
  path-escape guards, mount routing, readonly enforcement, CRUD, recursive delete/rename/copy,
  event emission, and JSON snapshot persistence.
- `README.md` — this document.

## Exported API

### Virtual URI codec (`VfsUri`)

- `VfsUri { scheme, authority, path, query, fragment }`
- `VfsUri.parse(raw) -> VfsUri fails VfsError`
- `u.format() -> str`, `u.to_string() -> str`, `u.normalized() -> VfsUri`
- `u.join(relative) -> VfsUri`, `u.is_virtual() -> bool`, `u.equals(other) -> bool`
- `normalize_path(raw) -> str` (collapses `.` / `..`, clamps escapes above `/` to `/`)
- `join_path(base, rel) -> str`, `dirname(path) -> str`, `basename(path) -> str`
- `normalize_scheme(raw) -> str`, `is_virtual_scheme(s) -> bool`, `is_virtual_uri(uri) -> bool`
- Built-in schemes: `mem`, `aorta-vfs`, `vscode-vfs`, `github`, `untitled`, `file`.
- Percent-encoding round-trips path/query/fragment; malformed schemes/escapes are rejected.

### Metadata & capabilities

- `ProviderCaps { readonly, case_sensitive, supports_watch }`
- `EntryKind { File, Dir, Symlink }`
- `VfsStat { kind, size, mtime_ms, readonly }`
- `DirEntry { name, kind }`
- `VfsErrorKind` + `VfsError { kind, message }` with `.format()`

### In-memory backend (`MemFs`)

- `MemFs.new()`, `stat`, `exists`, `is_dir`, `is_file`
- `read_file`, `write_file(path, content, create = true, overwrite = true)`
- `mkdir(path, recursive = true)`, `read_dir(path)` (sorted), `delete(path, recursive = false)`
- `rename(from, to, overwrite = false)`, `copy_entry(from, to, overwrite = false)`
- Readonly guards: filesystem-wide `readonly`, per-node `readonly`, and provider caps.

> Note: `copy`/`clone` are reserved Blood method names, so the copy operation is exported as
> `copy_entry` on `MemFs` and `copy_path` on `VfsRegistry`.

### Provider registry & mounts (`VfsRegistry`)

- `VfsRegistry.new()`, `VfsRegistry.with_builtins()`
- `register_scheme(scheme, caps)`, `scheme_caps(scheme)`, `set_scheme_readonly(scheme, ro)`
- `mount_workspace(uri, name = "", readonly = false) -> VfsMount`
- `unmount_workspace(uri) -> bool`, `list_mounts() -> Vec<VfsMount>`, `mount_count()`
- URI-based CRUD: `stat`, `read_file`, `write_file`, `mkdir`, `read_dir`, `delete`,
  `rename`, `copy_path`, `exists`
- Mounts isolate workspace trees and scope access to their mounted root path; unknown
  schemes fail with `.UnsupportedScheme`.

### Change events (`VfsChangeEvent`)

- `VfsChangeEvent { uri, kind: Created | Changed | Deleted, mtime_ms }`
- Mutations queue events; subscribers call `drain_events()` to consume and clear them,
  or `pending_event_count()` to poll.

### Workspace snapshot JSON

- `VfsRegistry.to_json() -> str` serializes schemes, capabilities, mounts, names, roots,
  readonly flags, and full virtual file trees as pretty JSON.
- `VfsRegistry.from_json(text) -> VfsRegistry fails VfsError` validates version, scheme
  declarations, mount metadata, node paths/kinds, and restores a fresh registry.
