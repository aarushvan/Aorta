# aorta.locations

LSP `file:` URI conversion for Aorta: Windows drive and UNC paths, POSIX paths, and
UTF-8 percent encoding. It is a pure, disk-free codec with no UI, no tasks and no state.

## Calls

```blood
let uri = aorta.locations.to_uri(path)        // str, always a canonical file: URI
let path = aorta.locations.from_uri(uri)      // Option<str>; .None when the URI is not usable
let same = aorta.locations.same_path(a, b)    // bool, lexical Windows-aware comparison
```

- **Every frame:** nothing to call. There is no retained state and nothing to poll.
- **On input / server replies:** `to_uri` for a document, root or target path; `from_uri` for
  any `uri` or `targetUri` received from a server; `same_path` when matching a server path
  against an open document or workspace root.
- **On exit:** nothing to call.

## State and `std.Storable`

There is no state. All three calls are free functions over owned `str` values; there are no
linear handles, channels, tasks, files, views or closures. Nothing is added to the app's `S`
type of `ui.app.Runner.next`, and **nothing needs to live outside `S`**.

## What works

### Encoding (`to_uri`)

| Input path | URI |
|---|---|
| `C:\My Code\a#bé.blood` | `file:///C:/My%20Code/a%23b%C3%A9.blood` |
| `C:\` | `file:///C:/` |
| `\\server\share\dir\file.blood` | `file://server/share/dir/file.blood` |
| `\\File Server\Share Name\a b` | `file://File%20Server/Share%20Name/a%20b` |
| `\\?\C:\dir\a b.blood` | `file:///C:/dir/a%20b.blood` |
| `\\?\UNC\server\share\a b` | `file://server/share/a%20b.blood` |
| `/home/a b/x.rs` | `file:///home/a%20b/x.rs` |

- Drive paths are `file:///X:/...`; the drive colon is the only unencoded colon.
- UNC paths (`\\server\share...` or `//server/share...`) are `file://server/share/...`.
- Extended-length `\\?\` and `//?/` prefixes are removed; `\\?\UNC\` becomes a normal UNC URI,
  and `\\?\C:\...` becomes a normal drive URI.
- Forward and mixed Windows separators are accepted and emitted as `/`.
- Bytes outside the RFC 3986 unreserved set (`A-Z a-z 0-9 - . _ ~`) and `/` are encoded from
  their UTF-8 bytes as uppercase `%XX`. That includes space, `%`, `#`, `?`, `:`, `\`, all
  non-ASCII bytes and control bytes. Drive letters, server and share names keep their case.

### Decoding (`from_uri`)

- The scheme is matched ASCII case-insensitively; another scheme is `.None`.
- `file:///C:/dir/name`, `file:/C:/dir/name`, `file://C:/dir/name` and
  `file://localhost/C:/dir/name` all decode to `C:\dir\name`.
- A percent-encoded drive colon works: `file:///c%3A/x/y.rs` gives `c:\x\y.rs`.
- `file://server/share/name` gives `\\server\share\name`; `file:////server/share/name` and
  `file://localhost//server/share/name` do too. A percent-encoded host or share is decoded:
  `file://file%20server/share%20name/x` gives `\\file server\share name\x`.
- `file:///home/a%20b` gives `/home/a b`; POSIX paths keep `/`.
- Both `%xx` cases and raw UTF-8 are accepted. Percent escapes decode to bytes and must form
  valid UTF-8; NUL bytes are refused.
- `?query` and `#fragment` suffixes are ignored (only their raw, unencoded forms); encoded
  `%3F` and `%23` become literal `?` and `#` in the path.
- `.None` is returned for a non-`file:` scheme, an empty path, a short or non-hex escape, a
  NUL, invalid UTF-8 (`%ff`, truncated sequences), or a host containing an encoded `/` or `\`.
- Windows drive and UNC results always use backslashes; canonical backslash drive/UNC paths
  and POSIX paths round-trip exactly: `from_uri(to_uri(p)) == .Some(p)`.

### Comparison (`same_path`)

- Windows spellings (drive paths and UNC paths) compare ignoring ASCII case, slash direction
  and the `\\?\` prefix: `same_path("C:\\X\\y.rs", "c:/x/Y.rs")` is true, and
  `same_path("\\\\SERVER\\Share\\A.blood", "//server/share/a.blood")` is true.
- POSIX spellings compare byte for byte (`/x/y` and `/x/Y` differ).
- Non-ASCII bytes are not case-folded; only ASCII letters are.
- The comparison is lexical: `.`/`..` segments and trailing separators are not normalized.

## Tests

Run from `Aorta`:

```powershell
tools\hb.ps1 -Lane locations check mods/locations
```

```
ok: check
```

```powershell
tools\hb.ps1 -Lane locations test mods/locations --engine native
```

```
ok listed=0 picked=20 executed=20 passed=20 failed=0 skipped=0 refused=0
```

The twenty tests cover drive paths and spellings, UNC paths and alternative authority forms,
extended-length prefixes, UTF-8 and reserved-character percent decoding, a round trip of every
printable ASCII byte in a filename and share name, malformed escapes/NULs/invalid UTF-8/other
schemes, Windows-aware `same_path`, the ported `UriIdentityService`/`ExtUri` suite, and `PathService` (`userHome`, `resolvedUserHome`, `defaultUriScheme`, `fileURI`, `hasValidBasename`, path providers). No files are written and no temporary directories are
needed.

## Known gaps

- Relative paths are not LSP file locations. `to_uri("a/b")` emits `file:///a/b` for
  compatibility with the existing client, but `from_uri` of that is `/a/b`, so relative input
  does not round-trip. Rooted Windows paths without a drive (`\foo`) are likewise not
  canonical.
- `\\.\` device paths, `\\?\Volume{...}` volume GUID paths and legacy `C|/dir` drive URIs are
  not recognized.
- Percent-encoded separators (`%2F`, `%5C`) decode to path separators; a literal encoded slash
  in a filename is not preserved as data (Windows filenames cannot contain either byte).
- Servers are assumed to send canonical file URIs; dot segments, duplicate separators and
  trailing slashes are left as written. Non-ASCII UNC hosts round-trip through this codec's
  percent encoding but are not converted to/from IDNA punycode.
- A `file://host/path` URI is always treated as a UNC path (Windows semantics); there is no
  POSIX remote-host mapping.

## Integration calls

Required in the consuming packages (the integrator, or the app/lsp lane, makes these changes):

- Add `Dep { name: "aorta.locations" }` to `deps` of `mods/lsp/package.blood` (and any app
  package that calls it).
- In `mods/lsp/wire.blood`, replace the local `to_uri`, `from_uri` and `same_path`
  implementations with delegates:

  ```blood
  pub fn to_uri(path: str) -> str { aorta.locations.to_uri(path) }
  pub fn from_uri(uri: str) -> Option<str> { aorta.locations.from_uri(uri) }
  pub fn same_path(a: str, b: str) -> bool { aorta.locations.same_path(a, b) }
  ```

  `mods/lsp/client.blood` then keeps its existing calls unchanged; no call sites in `app/`
  need to move unless they currently carry their own URI code.
- When the app reports a jump target or compares a workspace root with a server path, use
  `aorta.locations.same_path(openPath, serverPath)` instead of raw string equality so
  drive-letter case, slash direction and `\\?\` prefixes do not hide a match.
