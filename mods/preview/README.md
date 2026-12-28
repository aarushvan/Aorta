# aorta.preview

Native Markdown preview for Aorta. Parses untrusted Markdown into a plain block tree and draws
it with `ui.app` / `ui.View` in the app's house style. No HTML is interpreted, no remote resource
is fetched, no process is started and nothing blocks the UI thread: parsing and drawing are plain
synchronous work on the caller's thread, bounded by the size of the source text.

## Files

- `package.blood` — package `aorta.preview` (deps `ui`, `ui.app`).
- `markdown.blood` — `parse`, `Doc`, `Block`, `Run`, `InlineStyle`, `Preview`, `Msg`, `Outcome`,
  `safe_url`, `clamp_scroll`, `Preview.new/load/set_source/apply/scroll_by`, `Doc.title`.
- `view.blood` — `Look`, `preview_view`, `preview_id`, layout constants.
- `preview_tests.blood` — parser, URL-safety, state and headless `ui.Scene` tests.
- `nav_parity_tests.blood` — block/inline fidelity, untrusted-content safety, hostile and Unicode
  input, and headless link-navigation parity tests (`npv_` helpers).

## What the app keeps

Keep one `aorta.preview.Preview` per preview pane (for example as a field of the app state):

- `doc: Doc` — parsed blocks, safe links in document order, first heading.
- `scroll: f32` — vertical scroll offset in points, written only by `Preview.apply` /
  `Preview.scroll_by` / `Preview.load`.
- `source: str` — last loaded Markdown, so `set_source` can skip unchanged reparses.

`Preview` and `Msg` are plain structural data (`str`, `f32`, `Vec`, enums): no linear handles, no
closures, no heap objects outside the GC. They satisfy `std.Storable` and `Msg` is `std.Clone`
(asserted in the test suite), so `Preview` fits directly in the `S` type of
`ui.app.Runner.next` and `Msg` in its `Msg` type. Nothing needs to live outside `S`.
`Preview.scroll` may be larger than the current content when the window grows; the view clamps
it locally and the next message re-clamps it.

## Exact calls

### Setup / when the preview opens

```blood
let mut p = aorta.preview.Preview.new()
aorta.preview.Preview.load(mut p, source_text)        // parse + reset scroll
// or, while the file changes underneath:
let _ = aorta.preview.Preview.set_source(mut p, source_text)  // reparse only if changed; keeps scroll
let title = aorta.preview.Doc.title(p.doc)            // "" when there is no heading
```

### Every frame (inside `draw: |S, mut ui.View<Msg>|`, `S` is the app state)

Call it in place of the editor pane, inside the layout container that should hold the preview.
It fills its parent and paints only pieces intersecting the viewport.

```blood
// App's message enum has a preview variant, e.g. Msg.Preview { m: aorta.preview.Msg }.
let look = aorta.preview.Look {}   // defaults are the app/theme.blood colors
aorta.preview.preview_view(mut v, s.preview, look, |move m| Msg.Preview { m: move m })
```

Pass a `Look` built from `app/theme` when the app wants to stay in lockstep with theme changes:

```blood
let look = aorta.preview.Look {
    bg: c_bg(), raised: c_raised(), hover: c_hover(), edge: c_edge(),
    text: c_text(), muted: c_muted(), faint: c_faint(), accent: c_accent(),
    select: c_select(), error: c_error(),
}
```

### On input (inside the app's `on: |mut S, move Msg, mut ui.Cmds<Msg>|`)

```blood
Msg.Preview { m } => match aorta.preview.Preview.apply(mut s.preview, move m) {
    .None => ()
    .Open { url } => {
        // `url` already passed `safe_url`: http:, https:, mailto: or a relative reference.
        // Resolve relative links against the file's folder if desired, then open externally
        // only after the user's click. Never execute project files automatically.
    }
}
```

The view itself sends:

- `.By { dy, max }` — wheel (46 pt per detent, 1 pt per precise delta), Up/Down (52 pt),
  PageUp/PageDown/Space/Shift+Space (0.85 × pane height). `Preview.apply` clamps to `0..max`.
- `.Scroll { to, max }` — Home (0) and End (`max`).
- `.Open { url }` — left click on a rendered link. `Preview.apply` re-checks `safe_url` and returns
  `.None` for anything unsafe, so a forged message cannot bypass the check.

The view binds Down, Up, PageDown, PageUp, Home, End, Space and Shift+Space with `v.key` on the
preview column (so they work while the pane is shown) and also handles them plus the wheel and
link clicks through `v.on_input`. `preview_id(ui.key("root"))` is the root id when the view is
called directly under `root`; the app may focus it or wrap it as needed.

### On exit / when switching files or closing the pane

Nothing to close: no handles, processes or tasks. Drop the `Preview` or call
`aorta.preview.Preview.load(mut p, next_source)` for another file; `Preview.load` resets
scroll to 0 and reparses.

## Safe handling of untrusted Markdown

- Raw HTML (`<script>`, `<img onerror=...>`, `<b>`) is stored and drawn as literal text; only
  `http:`, `https:`, `mailto:` and relative targets are turned into links. `<script>` never
  becomes markup.
- `safe_url` removes ASCII control bytes (tabs, newlines) and trims, then allows only `http:`,
  `https:`, `mailto:` or scheme-less relative references (not starting with `//`, no `\`).
  `javascript:`, `data:`, `vbscript:`, `file:`, mixed-case and newline-split schemes are
  rejected. Unsafe links are rendered as their readable label with no URL attached.
- Images are never loaded; `![alt](url)` is shown as a safe link labelled `Image: alt`.
  A linked image (`[![alt](img)](target)`) opens the outer `target`, never the image source.
- All text walking (link schemes, inline code, tab expansion, wrapping) steps on grapheme
  boundaries, so non-ASCII paths, labels and code never trap.
- No HTML entities beyond the handful of named ones (`&amp; &lt; &gt; &quot; &apos; &#39;
  &nbsp;`) are decoded, and escaping uses `\`.
- Deep nesting is capped (depth 24 for quotes/lists); all loops advance, and wrapping splits
  overlong words on grapheme boundaries, so hostile input cannot hang or overflow the pane.

## Supported Markdown

ATX headings `#`…`######` (optional closing hashes), setext headings (`Title\n===`, `Sub\n---`),
paragraphs with soft/hard line breaks, `*em*` / `_em_`, `**strong**` / `__strong__`,
`***strong+em***` / `___strong+em___`, `` `inline code` ``, fenced code blocks (``` or ~~~,
optional language, unclosed fence runs to EOF, tabs expanded, long lines wrapped), 4-space (and
leading-tab) indented code blocks, links and images (inline and `<autolink>`, keeping emphasis /
strong / inline code inside link labels), unordered (`-`, `*`, `+`) and ordered (`1.`, `1)`) lists
with nested lists and continuation indentation, blockquotes (`>`, nestable, containing any block),
horizontal rules (`---`, `***`, `___`), backslash escapes and the common entities.

Not implemented (known gaps): reference-style links, tables, footnotes, task-list checkboxes,
strikethrough, syntax highlighting inside code blocks, selection/copy, and keyboard link
navigation. There is no scrollbar drag-to-scroll (wheel, keys and trackpad only).

## Test commands and last output

```
tools\hb.ps1 -Lane preview check mods/preview
ok: check

tools\hb.ps1 -Lane preview test mods/preview --engine native
ok listed=0 picked=43 executed=43 passed=43 failed=0 skipped=0 refused=0
```
