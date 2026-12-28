# aorta.pathlinks

Workspace file links for the editor: detect a link at a byte position or anywhere on a line,
resolve it safely against a workspace root, and return a plain jump target or no-op result for
Ctrl+click.

Everything is pure owned data and free functions; nothing is drawn and nothing runs in the
background. The parser never touches the disk, so it can be unit-tested and reused for hover
underlines; only `resolve`, `resolve_link`, `open_link` and `open_at` need `std.sys.Fs`.

## What works

- **Detection (`links_in_line`, `links_in`, `link_on_line`, `link_at`)**
  - Bare relative paths (`src/main.blood`, `README.md`, `.env`), `./` and `../` forms, Windows
    backslashes, forward slashes, mixed separators, and absolute drive paths (`C:\repo\a.blood`,
    `C:/repo/a.blood`). A trailing sentence `.`, `,`, `;`, `!` or `)` is not part of the link.
  - Optional `:line` and `:line:column` suffixes, both **1-based** (`main.blood:12` gives line 12
    and no column; `main.blood:12:4` gives line 12, column 4). A zero suffix is not a suffix, so
    `a.blood:0` and `a.blood:12:0` are not links.
  - Quoted paths in `"..."`, `'...'` or backticks; spaces are allowed inside quotes.
  - Parenthesized paths `(docs/my file.md:2)`; spaces are accepted only when the opening words
    look like a path (`docs/my`, `./my`, `C:\my`), so `(see src/a.blood)` still links only
    `src/a.blood`.
  - Markdown destinations `[label](docs/guide.md)`, `[label](<docs/my notes.txt>)`, with `#L10`
    or `#L10-L20` fragments (10 becomes the line) and `:line:column` suffixes.
  - Non-links are rejected: plain words without a separator or file-like extension, numeric
    literals such as `1.2`, URLs (`https://...`), and Windows-illegal characters.
- **Safe resolution**
  - `lexical(root, raw)` is disk-free: normalizes the root and the link, joins relative links,
    allows absolute links only when they stay inside the root, folds `..`, and rejects anything
    that normalizes outside the root or onto the root itself (`OutsideRoot`). Colons other than
    a leading drive marker are rejected (`Bad`), so alternate data streams are refused.
  - `resolve(root, raw)` adds the filesystem checks: the file must exist (`Missing`), must not be
    a folder (`NotFile`), and both the file and the root are canonicalized with
    `std.path.resolve`; if a symbolic link or junction canonicalizes outside the root the result
    is `OutsideRoot`.
  - On Windows, containment is case-insensitive and separator-insensitive, and compares complete
    path components (`C:\work\ws2` is not inside `C:\work\ws`).
- **Ctrl+click result**: `open_at(root, text, at)` hit-tests the byte offset and resolves the
  link into `OpenResult` (`.Open { target }`, `.NoLink`, `.Invalid`, `.Outside`, `.Missing`,
  `.NotFile`). A miss (prose, whitespace, line ending, end of text) is `.NoLink`, never an error.
- **Hover state**: `State` holds the link under the pointer and updates through
  `State.hover_at` / `State.clear`.

## State and `std.Storable`

`State`, `Link`, `Target`, `OpenResult`, `LinkError` and `LinkForm` are plain owned data (`str`,
`u64`, `Option`, `Vec`-free), and a test checks each against `std.Storable`. Keep
`links: aorta.pathlinks.State` inside the app's `S` type of `ui.app.Runner.next`.

**Nothing needs to live outside `S`.** There are no linear handles, channels, tasks, files,
views or closures in this module. `Link` and `Target` are ordinary owned values; the `Vec<Link>`
returned by `links_in`/`links_in_line` is for the frame that draws it and need not be stored.

## Test command and output

Run from `Aorta`:

```
tools\hb.ps1 -Lane pathlinks check mods/pathlinks
ok: check

tools\hb.ps1 -Lane pathlinks test mods/pathlinks --engine native
ok listed=0 picked=11 executed=11 passed=11 failed=0 skipped=0 refused=0
```

The tests cover relative/absolute paths, line and line:column suffixes, spaces in quoted,
parenthesized and Markdown links, prose/URL/number non-links, multi-line spans, position hit
and miss at every span edge, hover state cloning, lexical traversal and `Bad` inputs, and
filesystem resolution, missing files, folders and escaping links against a throwaway
`TempDir` workspace (which also holds a real `secret.txt` outside the root). Temporary
directories are removed with `std.r#test.TempDir.close_quiet`.

## Known gaps

- A bare unquoted path cannot contain spaces; use quotes, parentheses or a Markdown destination.
  Unquoted parenthesized text is accepted only when the path starts with a separator, `.` or a
  drive, or has a separator/dot before the first space.
- A bare token that merely looks like a path (`foo.bar`, `www.example.com`) is produced by the
  pure parser as a candidate; `resolve`/`open_link` reject it as `Missing` unless such a file
  exists under the root, so Ctrl+click is never wrong, but a hover underline should use
  `open_link`/`resolve` if it must not highlight missing files.
- Markdown destinations containing `(` or `)` stop at the first `)`; escaped quotes inside a
  quoted path are not handled. `#L` fragments are recognized only in Markdown destinations.
- Links never span lines, and a path must be on the same line as its `:line:column` suffix.
- `lexical` uses `std.path.host_flavor()`; it is native-Windows behavior on this host. Only
  hard links/junctions are covered through `std.path.resolve`; reparse-point races between the
  existence check and the open are the app's responsibility once it opens the path.
- No UI view and no app wiring: the app decides how to draw a hover underline (for example,
  underlining `state.hover.start..end` on the hovered row) and what key/mouse gesture counts as
  Ctrl+click. No per-frame drawing call is required from this module.

## API (`namespace aorta.pathlinks`)

### Types

- `@derive(Eq, Copy) enum LinkForm { Bare, Quoted, Markdown }`
- `@derive(Eq) struct Link { start: u64, end: u64, path: str, line: Option<u64>, column: Option<u64>, form: LinkForm }`
  — `start`/`end` are half-open byte offsets into the parsed text or line, covering the path and
  its suffix but not surrounding quotes, brackets or parentheses. `path` is the path as written
  without the suffix. `line`/`column` are 1-based, `.None` when absent.
- `@derive(Eq) struct Target { path: str, line: Option<u64>, column: Option<u64> }` — `path` is
  absolute and normalized; `line`/`column` are 1-based.
- `@derive(Eq, Copy) enum LinkError { Bad, OutsideRoot, Missing, NotFile }`
- `@derive(Eq) enum OpenResult { Open { target: Target }, NoLink, Invalid { raw: str }, Outside { raw: str }, Missing { raw: str }, NotFile { raw: str } }`
- `struct State { hover: Option<Link> = .None }`

### Pure parsing (no capabilities)

| Call | Returns | Meaning |
|---|---|---|
| `links_in_line(line)` | `Vec<Link>` | All links on one line (no line terminator); offsets relative to `line`. |
| `links_in(text)` | `Vec<Link>` | All links in a whole text; offsets into `text`; handles `\n` and `\r\n`. |
| `link_on_line(line, col)` | `Option<Link>` | Link on `line` containing byte offset `col` (half-open span). |
| `link_at(text, at)` | `Option<Link>` | Link on the line containing byte offset `at` of `text`; `.None` at text end, line endings or outside spans. |

### Pure resolution helper (no capabilities)

| Call | Returns | Meaning |
|---|---|---|
| `lexical(root, raw)` | `Result<str, LinkError>` | Normalize `raw` against the absolute root and require it to be strictly inside; returns the normalized absolute path. No disk access. |

### Filesystem calls (need `std.sys.Fs`; tests/root provide `std.sys.Host`)

| Call | Returns | Meaning |
|---|---|---|
| `resolve(root, raw)` | `Result<str, LinkError> needs { std.sys.Fs }` | Lexical checks plus existence, `NotFile`, and canonical containment. |
| `resolve_link(root, link)` | `Result<Target, LinkError> needs { std.sys.Fs }` | Resolve a `Link`, passing its line/column through. |
| `open_link(root, link)` | `OpenResult needs { std.sys.Fs }` | Resolve a detected link into an open action or a no-op reason. |
| `open_at(root, text, at)` | `OpenResult needs { std.sys.Fs }` | Ctrl+click entry point: `link_at` then `open_link`; `.NoLink` on a miss. |

### Result, target and state helpers

- `OpenResult.opened(r) -> bool` — true only for `.Open`.
- `OpenResult.target(r) -> Option<Target>` — owned clone of the target for `.Open`.
- `OpenResult.message(r) -> str` — `"Open"`, `"No link"`, `"Not a file link"`,
  `"Link leaves the workspace"`, `"File not found"`, or `"That is a folder"`.
- `OpenResult.raw(r) -> str` — raw link text for a failure; the absolute path for `.Open`; `""`
  for `.NoLink`.
- `LinkError.text(e) -> str` — same short labels for errors.
- `Target.line_or(t, fallback) -> u64`, `Target.line0(t) -> u64`, `Target.col0(t) -> u64`
  (0-based editor indices; 0 when absent), `Target.label(t) -> str` (`path:line:column` with
  only the present parts).
- `State.new() -> State`, `State.hover_at(mut s, text, at: Option<u64>) -> Option<Link>`
  (updates and returns the hovered link; `.None` clears), `State.clear(mut s)`.

## App integration

Startup (once): `let links = aorta.pathlinks.State.new()`; keep it in `S`.

**Each frame:** no call is required. To highlight on hover, use `links.hover` (its `start`/`end`
are byte offsets into the buffer text) after updating it on pointer movement:

```blood
// Pointer moved over the editor at byte offset `at` in the active buffer text:
let _ = links.hover_at(mut s.links, text, Option.Some(at))
// Pointer left the editor:
let _ = links.hover_at(mut s.links, text, Option.None)
```

**On Ctrl+click** (on the UI thread; `open_at` performs one existence/stat check for the single
clicked link, so it is cheap, but it does read the filesystem):

```blood
let root = workspace_root_absolute_path
let res = aorta.pathlinks.open_at(root, text, clicked_byte_offset)
match res {
    .Open { target } => {
        // Open target.path (opening a tab or focusing an existing one), then jump the caret:
        // line index = aorta.pathlinks.Target.line0(target)
        // column index = aorta.pathlinks.Target.col0(target) (0 when the link had no column)
        let line0 = aorta.pathlinks.Target.line0(target)
        let col0 = aorta.pathlinks.Target.col0(target)
        let _ = (line0, col0)
    }
    _ => {
        // Ignore, or show aorta.pathlinks.OpenResult.message(res) in a faint status line.
    }
}
```

For hover-only resolution without opening, call
`aorta.pathlinks.resolve(workspace_root, link.path)` with `link` from `link_at`, or use
`links.hover` and resolve that link when the pointer settles.

**On exit:** nothing to release. `State` is owned data and is dropped with `S`; there are no
workers, channels, files or tasks.

No changes to `app/`, `core/`, `pkg/`, `std/`, `workspace.blood` or the dashboard are required
by this module; to wire it, add `Dep { name: "aorta.pathlinks" }` to the app package, add the
`State` field to `S`, and translate a Ctrl+click into `open_at` as above.

## Upstream Parity Modules (`opener.blood`, `links.blood`)

In addition to workspace file-link resolution (`pathlinks.blood`), `aorta.pathlinks` includes pure
headless ports matching:

- **`src/vs/platform/opener/common/opener.ts`** (`opener.blood`):
  - Constants: `DEFAULT_EXTERNAL_URI_OPENER_ID`, `OPEN_LINKS_IN_MODAL_ON_MIDDLE_CLICK_SETTING`.
  - Types: `TextEditorSelection`, `ExtractedSelection`, `OpenInternalOptions`,
    `OpenExternalOptions`, `OpenOptions`, `ExternalOpenResult`, `OpenTarget`.
  - Functions: `with_selection`, `parse_fragment_selection`, `extract_selection`,
    `parse_line_col_selection`, `uri_scheme`, `is_safe_external_uri`, `is_supported_link_uri`,
    `open_external` (pure validation only; never spawns GUI or shell), `file_uri_to_path`,
    `classify_open_target`.
  - Tests (`opener_tests.blood`): all **14 / 14** tests ported from
    `src/vs/platform/opener/test/common/opener.test.ts` plus 5 validation/routing/line:col tests.
- **`src/vs/editor/common/languages/linkComputer.ts`** and
  **`src/vs/editor/contrib/links/browser/getLinks.ts`** (`links.blood`):
  - Types: `EditorRange`, `EditorLinkKind`, `EditorLink`, `LinksList`.
  - Functions: `EditorRange.are_intersecting_or_touching`, `EditorRange.compare_using_starts`,
    `LinksList.empty`, `LinksList.union`, `LinksList.merge`, `EditorLink.resolve`,
    `compute_url_links_in_line`, `compute_url_links`, `compute_links`, `get_links`, `editor_link_at`.
  - Supports case-insensitive `http://`, `https://`, `file://`, and `mailto:` links with balanced
    `(...)`/`[...]`/`{...}` depth tracking, IPv6 authority brackets, CJK force-termination parity,
    and `file://` / Markdown `#L10-L20` `TextEditorSelection` extraction.
  - Tests (`links_parity_tests.blood`): all **14 / 14** active tests (including all 27 `Parsing`
    assertions and 12 issue tests) ported from
    `src/vs/editor/test/common/modes/linkComputer.test.ts`, plus `mailto:`/balanced/selection and
    `getLinks.ts` `LinksList.union` / `get_links` / hit-test parity tests.
