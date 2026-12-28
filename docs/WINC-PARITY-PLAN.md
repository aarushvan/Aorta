# Winc Parity Plan

Status: research report, no code changes beyond the benchmark harness
([`bench/winc-compare-mac.sh`](../bench/winc-compare-mac.sh)).

## Licensing and clean-room rule

- **Aorta** is distributed under MIT / Apache-2.0 (see `LICENSE-MIT`, `LICENSE-APACHE`).
- **Winc** is GPL-3.0-or-later. No Winc source, binaries, resources, strings, icons, or
  translated code may be copied into Aorta. Every item below is a **black-box feature parity
  target** derived from Winc's public feature descriptions and observable behaviour.
- Implementation must be written from Aorta's own architecture and existing MIT/Apache-2.0
  modules. Where a module already notes a port (for example `aorta.mediapreview` and parts of
  `aorta.git/scm_graph` derive from Apache-2.0 RSCode), that provenance stays unchanged and is
  not Winc-derived.
- Benchmarking Winc with `bench/winc-compare-mac.sh` only executes a user-supplied binary as a
  black box; the script embeds no Winc code.

## Scope inspected (read-only)

`mods/preview/`, `mods/mediapreview/`, `mods/git/`, `mods/blame/`, `mods/ssh/`,
`mods/formatters/`, and their wiring in `app/package.blood`, `app/main.blood`,
`app/git.blood`, `app/scm_more.blood`, `app/workspace_pro.blood`, `app/mdpreview.blood`,
`app/mediapreview.blood`, `app/files.blood`, `app/format_actions.blood`, and
`app/extra_modules_wiring.blood`.

"Wired" below means the package is a dependency in `app/package.blood`, is called from
non-test app code, and has a user-visible entry point.

---

## 1. Already implemented and wired in Aorta

| Capability | Module | Evidence of wiring | Notes / limits |
|---|---|---|---|
| Markdown preview pane (native, side-by-side) | `aorta.preview` (`mods/preview/markdown.blood`, `view.blood`) | `Dep` in `app/package.blood:114`; toggle/message handling in `app/main.blood:353-354`; state sync in `app/mdpreview.blood` | Headings, emphasis, inline/fenced/indented code, links, lists, blockquotes, rules. No tables, task checkboxes, footnotes, reference links, strikethrough, or code syntax highlighting. |
| Image preview (PNG/JPG/JPEG/JPE/BMP/GIF/ICO/WebP) | `aorta.mediapreview` (`preview.blood`, `wic_mac.c`) | `Dep` in `app/package.blood:24`; `app/mediapreview.blood`; file dispatch in `app/files.blood:56` | Decoded off-thread, single texture, zoom levels/wheel, fit-to-window, status bar dimensions/size. 64 MiB decode cap. No SVG, PDF, video, audio, or vector zoom. |
| Line blame (current-line annotation) | `aorta.blame` | `Dep` in `app/package.blood:100`; worker start/sync/receive in `app/main.blood:823-866, 1160-1185, 1434`; helpers in `app/workspace_pro.blood` | Read-only git (`rev-parse`, `blame --line-porcelain`), cached per path/rev/HEAD/stamp, worker off UI thread, stays off in untrusted folders. No `--follow`, no arbitrary-revision blame, no inline per-line blame column/gutter, no size cap or cancellation. |
| Source control panel (status, stage/unstage, hunk staging, commit, branches, discard, gutter marks, diffs) | `aorta.git` | `Dep` in `app/package.blood:66`; `app/git.blood`; panel drawn in `app/view.blood:291-292` | Full sidebar panel with confirmations and keyboard selection. No merge/rebase conflict resolver; hunk staging refuses non-UTF-8 files. |
| SCM commit graph / history view | `aorta.git` (`scm_graph.blood`) + `app/scm_more.blood` | Graph requests, paging, refresh, menus and swimlane drawing in `app/scm_more.blood:229-231, 555-586, 1095-1323, 1871+` | Graph paging and commit actions are wired. |
| Local Git service (clone/pull/fetch/checkout/rev-parse/remote URL) | `aorta.git` (`local_git_service.blood`) | `app/clone.blood` uses `aorta.git.locate()` and `Git.program`; `app/diffmerge.blood` uses `Repo.base` | Auth-header redaction and cancellation are in-module. |
| OpenSSH config parsing, host listing, explicit connect launch request | `aorta.ssh` | `Dep` in `app/package.blood:148`; `app/extra_modules_wiring.blood:10-121` (`ssh_list_hosts`, `ssh_build_connect_request`, `ssh_connect_selected`, palette handler) | Parses `Host` blocks/wildcards, resolves first-value semantics, builds argv with no shell; `Include`/`Match` refused; no token expansion, known_hosts UI, or config editing; sessions launched only by explicit user action. |
| Format document / format selection / format-on-save orchestration | `aorta.formatters` (+ `aorta.lsp`) | `Dep` in `app/package.blood:75`; `app/format_actions.blood:229-320` | Revision checking, deadlines, all-or-nothing edits, cursor mapping, fallback saves. Range formatting is not yet advertised by `aorta.lsp` (mock-only path); no auto-retry. |

---

## 2. Partially implemented / module exists but gaps remain

| Area | Current state | Missing vs Winc-class editor expectations |
|---|---|---|
| **Markdown preview** | Native renderer with safe URL handling, scroll, link clicks, heading fidelity, hostile-input tests. | Tables (GFM), task lists, strikethrough, footnotes/reference links, syntax highlighting in code blocks, scrollbar drag, text selection/copy, in-preview find, keyboard link traversal, image embedding. Rendered to Aorta widgets only; no HTML/WebView path and none should be added casually (security posture is a feature). |
| **Preview host infrastructure** | `mods/preview/` also contains editor-resolver/notebook-document-service/custom-editor metadata logic (`custom_editor.blood`, `notebook_document_service.blood`, `management_modal.blood`), plus VS Code-derived Markdown language features (`markdown_lang_features_ext_full.blood`). | These are data/service models with tests; they are **not** wired into `app/` as user-facing custom-editor or notebook previews. No notebook (`.ipynb`) cell renderer/execution, no "Open With…" preview editor registry in the UI. |
| **Media preview** | Raster image decoding and viewing works on macOS (ImageIO) and Windows (WIC). | SVG (safe rasterization or sanitized vector rendering), PDF (per-page thumbnails + viewer), video/audio playback with controls, animated GIF/WebP playback control, transparent-background checkerboard, metadata/EXIF panel, large-image tiling beyond 64 MiB, reveal-open-in-Finder/Explorer. |
| **Diff / merge** | `aorta.diffview`, `aorta.compare`, `aorta.merge`, `app/diffmerge.blood` exist; git hunk staging is wired. | Conflict-resolution UI (accept current/incoming/both per hunk), 3-way merge editor with base pane, inline git diff view in the editor gutter beyond marks, word-level diff refinement. |
| **Git / SCM** | Status, branches, graph, hunk staging, commit, discard, clone/pull/fetch. | Merge/rebase/continue/abort actions, stash management, tag management, worktree/submodule UI, remote management/push/pull UI in the SCM panel (clone/pull exist as service calls), file history/blame-from-graph, graph search/filter, non-UTF-8 hunk staging. |
| **Blame** | Accurate current-line annotation, cached and off-thread. | Per-line blame column/gutter (all visible lines), inline hover detail, "Open Commit"/copy hash, blame at revision and rename following (`--follow`), cache size cap, in-flight cancellation. |
| **SSH / Remote** | Config parse + safe request construction + palette connect for first/selected host. | Remote Explorer panel (host tree, folders, recent connections), `Include`/`Match` expansion, `%h/%p/%r` token expansion, known_hosts management/host-key prompts, remote file browsing/editing over SSH, port forwarding, terminal profile integration, config editor UI. |
| **Formatters** | Full save/format state machine with cursor preservation and timeout fallback. | LSP range-format provider advertisement in `mods/lsp`, per-language eligibility/settings UI, auto-retry on timeout/refusal, format-on-type/range-on-save, formatter discovery UI, external formatter transport if LSP is unavailable. |
| **Preview security/size limits** | Markdown raw HTML is literal text; images never fetched; deep nesting capped. | No PDF/SVG parser exists yet, so sandboxing/fuzzing/resource caps for those formats are also future work. |

---

## 3. Ranked next steps

Ordered by user-visible parity per unit of effort and risk, with a bias toward Aorta's strengths
(small binary, low idle memory, native rendering, no extension host).

### P0 — Highest impact, low/medium risk

1. **Markdown preview completeness (tables, task lists, strikethrough, reference links,
   footnotes).** Pure `mods/preview/markdown.blood` parser + `view.blood` layout work; no new
   dependencies or capabilities. Keeps the no-HTML, no-network guarantee. Add parser/view tests
   and hostile-input cases alongside existing `preview_tests.blood` / `nav_parity_tests.blood`.
2. **Code-block syntax highlighting in Markdown preview.** Reuse Aorta's existing `syntax`
   highlighter (already a dependency) on fenced code blocks; cache spans per block. Medium
   effort, high visible payoff.
3. **Blame polish: all-visible-lines annotation column + cache cap + cancellation.** The
   worker/cache already exist; extend the model to return rows for a viewport window, bound
   cache entries with LRU/`retain`, and drop stale in-flight work. Follow with `--follow`
   and arbitrary-revision blame.
4. **SVG preview support.** SVG is text and can be rendered from a constrained path
   rasterizer or system rasterizer with script/foreignObject/external-reference rejection.
   Reuse the existing async media pipeline; add fuzz tests for billion-laughs and huge
   viewBox inputs.
5. **PDF preview (first page / page navigation).** Use platform PDF APIs (PDFKit/CoreGraphics
   on macOS, WinRT/PDF on Windows) behind a new FFI boundary like `wic_mac.c`/`wic.c`, keeping
   decode off the UI thread and a strict memory cap. This is the largest "opens the file in
   the editor" parity win after Markdown.

### P1 — Feature breadth

6. **Wire custom-editor / notebook preview infrastructure into the app.** `mods/preview` has
   tested metadata services; add an "Open With" preview editor registry and a read-only
   notebook preview (Markdown + code cells rendered with the preview stack) before attempting
   execution.
7. **Git conflict resolution and stash/rebase flows.** Build a 3-way merge view on
   `aorta.merge` + `aorta.diffview`, then expose stash list/pop and rebase/merge continue/abort
   in the SCM panel.
8. **SSH Remote Explorer.** Turn `aorta.ssh` host list into a sidebar tree with recent
   hosts/folders, `Include` support (bounded, cycle-safe), and token expansion (`%h`, `%p`,
   `%r`). Actual remote filesystem access is a separate larger project; start with terminal
   launch and host management.
9. **LSP range formatting + formatter settings.** Add `textDocument/rangeFormatting` and the
   capability advertisement in `mods/lsp`, then per-language enable/disable and timeout
   settings in the formatters UI. Add one retry on timeout.

### P2 — Long-tail / performance-adjacent

10. **Media viewer upgrades:** video/audio controls, animated image play/pause, EXIF/metadata
    panel, checkerboard transparency, and tiled decoding for images above the 64 MiB cap.
11. **Diff/SCM refinements:** word-level diff, non-UTF-8 hunk staging, tag/worktree/submodule
    management, commit-graph search/filter.
12. **Speed and memory guardrails.** Keep Aorta's measured advantages (no extension host,
    small idle footprint) by:
    - making every new preview decoder lazy, cancellable, and capped (bytes, pixels, pages);
    - never parsing a preview or spawning a helper on the UI thread (follow `aorta.blame` /
      `aorta.mediapreview` worker patterns);
    - adding each new preview format to `bench/winc-compare-mac.sh` phases or a follow-up
      benchmark (cold launch, idle RSS/footprint, large-file open) and tracking regressions in
      `bench/` results files rather than ad-hoc measurements.

---

## 4. Benchmarking parity claims

Use [`bench/winc-compare-mac.sh`](../bench/winc-compare-mac.sh) to produce the comparison table
for any PR that claims speed or memory parity:

```sh
bench/winc-compare-mac.sh \
  --aorta .blood/macos-arm64/stage/Aorta.app/Contents/MacOS/aorta \
  --winc /path/to/Winc.app/Contents/MacOS/<winc-binary> \
  --mb 100 --runs 3 --idle 5
```

The script isolates each app with fresh temporary `AORTA_DATA_DIR`, `HOME`, and XDG
directories, terminates children on exit, removes temp files via `trap`, and reports medians
for binary/bundle size, cold launch to GUI registration, ready/settled time, idle RSS and
physical footprint (`footprint` with `vmmap` fallback), and time/RSS for opening a generated
synthetic large text file.
