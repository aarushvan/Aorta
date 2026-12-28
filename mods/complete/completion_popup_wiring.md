# Wiring `aorta.complete` into `aorta.app`

Audit and exact integration guide for connecting the autocomplete popup and snippet session in
`mods/complete` to `app/package.blood`, `app/state.blood`, `app/main.blood`, and `app/view.blood`.

All signatures below were verified directly against:
- `mods/complete/complete.blood`
- `mods/complete/snippets.blood`
- `mods/complete/popup_tests.blood`
- `mods/complete/commit_chars.blood`
- `mods/complete/snippet_scope.blood`
- `mods/complete/prefix_ranking.blood`
- `mods/complete/placeholder_mirrors.blood`
- `mods/complete/snippet_file_vars.blood`
- `mods/complete/snippet_time_vars.blood`
- `mods/complete/snippet_indent.blood`
- `app/state.blood`, `app/main.blood`, `app/view.blood`, `app/buffer.blood`, `app/theme.blood`, `app/package.blood`

## 1. State Placement (`std.Storable` vs outside)

Everything in `aorta.complete` is plain owned data (`str`, `Vec`, enums, integers, floats).
There are **no** channels, background tasks, processes, windows, or linear handles.

| Value | Type | Lives in `App` (`S: std.Storable`)? | Notes |
| --- | --- | --- | --- |
| Completion engine & popup state | `aorta.complete.Completion` | **Yes** | Contains `open`, `items`, `sel`, `top`, `query`, `start`, `end`, `explicit`, `max_items`, `index`, `snippets`, `scoped`, `language`, `placement`, `commit_policy`, and private `lsp: Vec<LspItem>`. |
| Active snippet session | `aorta.complete.SnippetSession` | **Yes** | Contains `stops: Vec<TabStop>`, `active: u64`, `open: bool`. |
| Buffer binding guard (recommended) | `u64` (e.g. `comp_buffer: u64 = 0`) | **Yes** | Matches `sig_buffer: u64` in `app/state.blood` so tab switches close/re-index cleanly. |
| Outside `App` | — | **None required** | Nothing to stop or release on exit. |

## 2. Exact Public API (`namespace aorta.complete`)

### 2.1 Types

```blood
@derive(Copy, Eq, Show)
pub enum Kind { Keyword, Local, Symbol, Snippet, Lsp }

@derive(Copy, Eq, Show)
pub enum SymbolKind { Function, Type, Constant, Variable, Local }

@derive(Copy, Eq, Show)
pub enum SnippetPlacement { Top, Bottom, Inline, None }

pub struct Word {
    pub text: str
    pub kind: SymbolKind = .Local
    pub declared: bool = false
    pub count: u64 = 1
    pub at: u64 = 0
    pub line: u64 = 0
}

pub struct Index {
    pub words: Vec<Word> = []
    pub text_len: u64 = 0
}

pub struct Snippet {
    pub prefix: str
    pub body: str
    pub description: str = ""
}

pub struct ScopedSnippet {
    pub snippet: Snippet
    pub scope: str = ""
}

pub struct LspItem {
    pub label: str
    pub insert: str = ""
    pub detail: str = ""
    pub sort: i64 = 0
    pub snippet: bool = false
    pub commit_chars: Vec<str> = []
}

pub struct Candidate {
    pub label: str
    pub insert: str = ""
    pub detail: str = ""
    pub kind: Kind = .Symbol
    pub priority: i64 = 0
    pub count: u64 = 1
    pub score: i64 = 0
    pub snippet: bool = false
    pub commit_chars: Vec<str> = []
}

pub struct CommitCharPolicy {
    pub enabled: bool = true
    pub allow_on_snippet: bool = false
    pub default_chars: Vec<str> = []
}

pub struct CommitCharResult {
    pub commit: Commit
    pub trailing: str
}

@derive(Copy, Eq, Show)
pub struct Context { pub start: u64, pub end: u64 }

@derive(Copy, Eq, Show)
pub struct Span { pub start: u64, pub end: u64 }

pub struct TabStop {
    pub number: u64
    pub start: u64
    pub end: u64
    pub mirrors: Vec<Span> = []
    pub choices: Vec<str> = []
    pub choice: u64 = 0
}

pub struct Expansion {
    pub text: str
    pub stops: Vec<TabStop>
}

pub struct MirrorUpdate {
    pub text: str
    pub stops: Vec<TabStop>
}

pub struct Commit {
    pub start: u64
    pub end: u64
    pub text: str
    pub snippet: bool = false
    pub expansion: Option<Expansion> = .None
}

pub enum Msg {
    Move { delta: i64 }
    Page { delta: i64, rows: u64 }
    Wheel { dy: f32, rows: u64 }
    Pick { index: u64 }
    Accept
    Close
}

@derive(Copy)
pub struct Anchor { pub x: f32 = 0.0, pub y: f32 = 0.0, pub line_h: f32 = 20.0 }

@derive(Copy)
pub struct Placement {
    pub x: f32
    pub y: f32
    pub w: f32
    pub h: f32
    pub rows: u64
    pub above: bool
}

@derive(Copy)
pub struct Look {
    pub panel: ui.Color = ui.Color.from_rgb(0x211A18, 1.0)
    pub edge: ui.Color = ui.Color.from_rgb(0x382C28, 1.0)
    pub select: ui.Color = ui.Color.from_rgb(0x5A2622, 1.0)
    pub text: ui.Color = ui.Color.from_rgb(0xE8DFD8, 1.0)
    pub muted: ui.Color = ui.Color.from_rgb(0xA89C95, 1.0)
    pub faint: ui.Color = ui.Color.from_rgb(0x76695F, 1.0)
    pub accent: ui.Color = ui.Color.from_rgb(0xD9584C, 1.0)
}
```

### 2.2 Startup / Configuration

```blood
Completion.new() -> Completion                                    // installs builtin_snippets()
Completion.index_text(mut c: Completion, text: str)               // runs analyze(text), O(len)
Completion.set_snippets(mut c: Completion, move snippets: Vec<Snippet>)
Completion.set_scoped_snippets(mut c: Completion, move items: Vec<ScopedSnippet>)
Completion.set_language(mut c: Completion, language: str)
Completion.set_placement(mut c: Completion, placement: SnippetPlacement)
Completion.set_commit_policy(mut c: Completion, policy: CommitCharPolicy)
Completion.set_lsp(mut c: Completion, move items: Vec<LspItem>)
Completion.clear_lsp(mut c: Completion)
```

Helpers:
- `keywords() -> Vec<str>`
- `builtin_snippets() -> Vec<Snippet>`
- `analyze(text: str) -> Index`
- `language_for_path(path: str) -> str`
- `default_commit_chars_for_kind(k: Kind) -> Vec<str>`

### 2.3 On Typing / Explicit Trigger / Each Edit

```blood
Completion.on_type(mut c: Completion, text: str, caret: u64) -> bool      // refresh(..., explicit: false); closes on empty prefix
Completion.trigger(mut c: Completion, text: str, caret: u64) -> bool      // refresh(..., explicit: true); allows empty prefix (Ctrl+Space)
Completion.refresh(mut c: Completion, text: str, caret: u64, explicit: bool) -> bool
Completion.on_commit_char(mut c: Completion, ch: str) -> Option<CommitCharResult>
Completion.close(mut c: Completion)
Completion.is_open(c: Completion) -> bool
Completion.len(c: Completion) -> u64
```

- **Performance note**: `index_text(text)` scans the whole buffer (`O(text.len())`). Call it on buffer switch, open, or on typing/edit debounce — **not** every frame.
- `on_type(text, caret)` automatically closes the popup when the identifier prefix before `caret` is empty, the caret leaves the word, or zero candidates match.
- `on_commit_char(ch)` must be called **before** inserting `ch` into the buffer: if it returns `.Some(CommitCharResult { commit, trailing })`, apply `commit` first and then insert `trailing` at the resulting caret (it closes the popup). If it returns `.None`, insert `ch` normally and call `on_type`.

### 2.4 On Key (`Down` / `Up` / `PageDown` / `PageUp` / `Enter` / `Tab` / `Escape`)

Inside `popup_view`, when `c.open && !c.items.is_empty()` and `p.rows > 0`, the `"panel"` node registers these key bindings via `v.key(...)`:

| Key | Mods | `aorta.complete.Msg` sent via `send` |
| --- | --- | --- |
| `.Down` | `ui.Mods {}` | `Msg.Move { delta: 1 }` |
| `.Up` | `ui.Mods {}` | `Msg.Move { delta: -1 }` |
| `.PageDown` | `ui.Mods {}` | `Msg.Page { delta: 1, rows: p.rows }` |
| `.PageUp` | `ui.Mods {}` | `Msg.Page { delta: -1, rows: p.rows }` |
| `.Enter` | `ui.Mods {}` | `Msg.Accept` |
| `.Tab` | `ui.Mods {}` | `Msg.Accept` |
| `.Escape` | `ui.Mods {}` | `Msg.Close` |

Mouse wheel on `"list"` sends `Msg.Wheel { dy, rows: p.rows }`.
Clicking row `r` sends `Msg.Pick { index: r }`.

Direct state methods (for app-side key maps or tests):
```blood
Completion.select(mut c: Completion, index: u64)
Completion.move_by(mut c: Completion, delta: i64)
Completion.page(mut c: Completion, delta: i64, rows: u64)
Completion.wheel(mut c: Completion, dy: f32, rows: u64)
Completion.apply(mut c: Completion, move m: Msg) -> Option<Commit>
```

### 2.5 Accepting a Completion

```blood
Completion.accept(mut c: Completion) -> Option<Commit>
Completion.commit(mut c: Completion, index: u64) -> Option<Commit>
Commit.session(c: Commit) -> Option<SnippetSession>
```

`Completion.apply` returns `.Some(commit)` for `Msg.Accept` and `Msg.Pick { index }`, and `.None` for navigation/scroll/close.
On `.Some(commit)`:
1. Replace document byte range `[commit.start, commit.end)` with `commit.text` (`b.replace(commit.start, commit.end, commit.text)`).
2. If `commit.snippet` is `true`, start snippet mode with `Commit.session(commit)`:
   - `Commit.session(commit)` shifts every stop and mirror span by `commit.start`.
   - Select `session.current()` (`anchor = span.start`, `caret = span.end`).
3. Otherwise (`commit.snippet == false`), place the caret at `commit.start + commit.text.len()` (which `Buffer.replace` already does).

### 2.6 Snippet Expansion & Tab-Stop Walking (`SnippetSession`)

Free functions in `snippets.blood`:
```blood
expand(snippet: str) -> Expansion
expand_text(snippet: str) -> str
expand_in_context(snippet: str, file: FileVars, time: TimeVars, selected: str, indent: IndentOptions) -> Expansion
remap_span(span: Span, at: u64, removed: u64, inserted: u64) -> Span
```

`SnippetSession` methods:
```blood
SnippetSession.start(move ex: Expansion, at: u64) -> SnippetSession
SnippetSession.is_open(s: SnippetSession) -> bool
SnippetSession.len(s: SnippetSession) -> u64
SnippetSession.index(s: SnippetSession) -> u64
SnippetSession.current(s: SnippetSession) -> Option<Span>
SnippetSession.active_stop(s: SnippetSession) -> Option<TabStop>
SnippetSession.next(mut s: SnippetSession) -> bool           // false & closes after last stop ($0)
SnippetSession.prev(mut s: SnippetSession) -> bool           // false at index 0 or when closed
SnippetSession.finish(mut s: SnippetSession)
SnippetSession.on_edit(mut s: SnippetSession, at: u64, removed: u64, inserted: u64)
SnippetSession.choose(mut s: SnippetSession, index: u64) -> Option<(Span, str)>
SnippetSession.replace_stop(mut s: SnippetSession, text: str, number: u64, replacement: str) -> Option<MirrorUpdate>
SnippetSession.sync_mirrors(mut s: SnippetSession, text: str) -> Option<MirrorUpdate>
SnippetSession.prune_descendants(mut s: SnippetSession) -> u64
```

Context helpers if using `expand_in_context`:
- `file_vars_from_path(filepath: str, workspace_folder: str) -> FileVars`
- `time_vars_from_unix(unix_seconds: i64, tz_offset_minutes: i64) -> TimeVars`
- `IndentOptions { line_indent: str = "", tab_size: u64 = 4, insert_spaces: bool = false, eol: str = "\n" }`

### 2.7 Popup View / Drawing API & `Id` Chain

```blood
pub const POPUP_W: f32 = 320.0
pub const ROW_H: f32 = 24.0
pub const PAD_X: f32 = 4.0
pub const PAD_Y: f32 = 4.0
pub const MAX_ROWS: u64 = 8
pub const MARGIN: f32 = 8.0
pub const GAP: f32 = 4.0

pub fn place(anchor: Anchor, count: u64, view_w: f32, view_h: f32) -> Placement
pub fn visible_start(top: u64, sel: u64, count: u64, rows: u64) -> u64
pub fn row_id(parent: ui.Id, row: u64) -> ui.Id
pub fn popup_view<M: std.Clone>(
    mut v: ui.View<M>,
    c: Completion,
    anchor: Anchor,
    look: Look,
    send: |move Msg| -> M
)
```

Exact `ui.Id` chain mounted inside `parent` (in `app/view.blood`, `parent` is `ui.key("root")`):

```text
<parent>
  └─ .child("complete")       // stack, overlay: true, blocks_input: false
       └─ .child("center")    // col, fill
            └─ .child("line") // row, height = p.h (preceded by spacer "top")
                 └─ .child("panel")   // col, overlay: true, blocks_input: true, SELECTABLE, keys attached here
                      └─ .child("list")  // col, wheel handler attached here
                           └─ .index(row) // stack_ix for visible rows only (at most MAX_ROWS = 8)
                                └─ .child("pick") // button_box; exact Id from row_id(parent, row)
```

- `aorta.complete.row_id(ui.key("root"), row)` returns the pick button `ui.Id` for visible row `row`.
- There is currently no public `panel_id(parent)` helper in `complete.blood`; if you ever need it explicitly it is `parent.child("complete").child("center").child("line").child("panel")`.
- Because `"complete"` sets `blocks_input: false`, clicks outside `"panel"` still reach the editor behind it (`draw_code`), and the app should call `comp.close()` on editor `.Press`.

## 3. Step-by-Step Wiring Recipe for `app/`

> Note: `mods/complete` does not modify `app/`. Apply these edits when integrating in the `app/` lane.

### Step 1: `app/package.blood`
Add the dependency under `deps:`:
```blood
Dep { name: "aorta.complete" }
```

### Step 2: `app/state.blood`
1. Add messages to `pub enum Msg`:
   ```blood
   ShowComplete
   Complete { m: aorta.complete.Msg }
   ```
2. Add fields to `pub struct App` (all `std.Storable`):
   ```blood
   pub comp: aorta.complete.Completion = aorta.complete.Completion.new()
   pub comp_buffer: u64 = 0
   pub snippet: aorta.complete.SnippetSession = aorta.complete.SnippetSession {}
   ```
3. In `App.settle(mut s: App, reveal: bool)`, close completion when switching tabs, closing files, or opening a bar (matching the `s.sig_help.open` guard):
   ```blood
   if s.comp.is_open() {
       if !s.has_file() || s.bufs[s.active].id != s.comp_buffer || s.bar_open() {
           s.comp.close()
       }
   }
   ```

### Step 3: `app/main.blood`
1. Add small helpers on `App`:
   ```blood
   pub fn App.show_complete(mut s: App) {
       if !s.has_file() || s.bar_open() || s.palette.open { return }
       let b = s.bufs[s.active]
       s.comp_buffer = b.id
       s.comp.set_language(aorta.complete.language_for_path(b.name))
       s.comp.index_text(b.doc.text)
       let _ = s.comp.trigger(b.doc.text, b.caret)
   }

   priv fn App.apply_commit(mut s: App, commit: aorta.complete.Commit) {
       if !s.has_file() { return }
       let i = s.active
       let _ = s.bufs[i].replace(commit.start, commit.end, commit.text)
       if commit.snippet {
           if aorta.complete.Commit.session(commit) is .Some(ses) {
               s.snippet = move ses
               if s.snippet.current() is .Some(span) {
                   s.bufs[i].anchor = span.start
                   s.bufs[i].caret = span.end
               }
           }
       }
       s.settle(true)
   }
   ```
2. In `App.code(mut s: App, move ev: CodeEv, cell: f32)`:
   - `.Press { .. }`: call `s.comp.close()` and `s.snippet.finish()` (outside click closes the popup).
   - `.Type { text }`:
     - If `s.comp.is_open()` and `s.comp.on_commit_char(text)` is `.Some(res)`:
       apply `res.commit`, then insert `res.trailing` at the caret.
     - Otherwise type normally: `s.bufs[i].type_text(text)`.
     - If `s.snippet.is_open()`: report the edit with `s.snippet.on_edit(at, removed, inserted)` and optionally run `if s.snippet.sync_mirrors(s.bufs[i].doc.text) is .Some(up) { ... }`.
     - Refresh index and popup:
       `s.comp_buffer = s.bufs[i].id`
       `s.comp.index_text(s.bufs[i].doc.text)`
       `let _ = s.comp.on_type(s.bufs[i].doc.text, s.bufs[i].caret)`
       (For very large files, debounce `index_text`.)
   - `.Key { key, mods }`:
     - While `s.snippet.is_open()` (and `!s.comp.is_open()`):
       - Plain `Tab`: call `s.snippet.next()`; if still open, select `s.snippet.current()`.
       - `Shift+Tab`: call `s.snippet.prev()`; if true, select `s.snippet.current()`.
       - `Escape`: call `s.snippet.finish()`.
3. In `App.update(mut s: App, move msg: Msg, mut cmds: ui.Cmds<Msg>)`:
   ```blood
   .ShowComplete => s.show_complete()
   .Complete { m } => {
       if s.comp.apply(move m) is .Some(commit) {
           s.apply_commit(commit)
           cmds.focus(code_id())
       }
   }
   ```
4. In `.Escape`: close `s.comp` if open (matching `s.sig_help.open`) and return focus to `code_id()`:
   ```blood
   if s.comp.is_open() { s.comp.close(); cmds.focus(code_id()); return }
   ```
5. In `.ShowPalette`: call `s.comp.close()` alongside `s.hide_signature()`.
6. **Exit**: nothing to do (`Completion` and `SnippetSession` drop with `App`).

### Step 4: `app/view.blood`
1. Add the Ctrl+Space trigger inside `draw` (on `"body"`, alongside `.ShowSignature`):
   ```blood
   v.key(.Space, ctrl, .ShowComplete)
   ```
2. Draw `popup_view` inside the root `v.stack("root", ...)` **after** `body` (and after `sig_help`), **before** `aorta.palette.palette_view`:
   ```blood
   if s.comp.is_open() && s.has_file() && !s.palette.open && !s.bar_open() {
       let b = s.bufs[s.active]
       let x = s.side_w() + gutter_w(b.rows(), s.cell) + b.col_of(b.caret).to_f32() * s.cell - b.left
       let y = TAB_H + b.row_of(b.caret).to_f32() * ROW_H - b.top
       if y >= TAB_H && y < s.h - STATUS_H {
           let anchor = aorta.complete.Anchor { x, y, line_h: ROW_H }
           let look = aorta.complete.Look {
               panel: col(s.pal.raised)
               edge: col(s.pal.edge)
               select: col(s.pal.select)
               text: col(s.pal.text)
               muted: col(s.pal.muted)
               faint: col(s.pal.faint)
               accent: col(s.pal.accent)
           }
           aorta.complete.popup_view(mut v, s.comp, anchor, look, |move m| .Complete { m: move m })
       }
   }
   ```
   (Using `aorta.complete.Look {}` gives the built-in `app/theme.blood` Blood colors directly.)

## 4. Known Gaps / Gotchas

- `aorta.complete.ROW_H` is `24.0` (popup row height); `aorta.app.ROW_H` is `20.0` (editor line height). Pass `Anchor.line_h: ROW_H` using `aorta.app.ROW_H`.
- `popup_view` does not expose a `panel_id(parent)` helper; only `row_id(parent, row)` is public.
- `Completion.lsp` is private (`lsp: Vec<LspItem> = []`); use `set_lsp` / `clear_lsp`.
- `sync_mirrors` is a method on `SnippetSession`, not on `Completion`.
- `app/main.blood` must keep `s.comp_buffer` in sync and close `s.comp` on tab switch, palette open, and editor click.
- `analyze(text)` is whole-buffer; very large files should debounce `index_text`.
- In `popup_view`, `v.key(.Tab, ...)` accepts the selected completion, so in `app/main.blood` only route `Tab`/`Shift+Tab` to `SnippetSession` when `!s.comp.is_open()`.
