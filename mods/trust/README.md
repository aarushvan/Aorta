# aorta.trust

Workspace Trust (Restricted Mode), ported from VS Code 1.151.0
`workbench/services/workspaces/common/workspaceTrust.ts`, `platform/workspace/common/workspaceTrust.ts`,
`workbench/contrib/workspace/browser/workspace.contribution.ts`, `workspaceTrustEditor.ts` +
`media/workspaceTrustEditor.css`, and RSCode `workspace_trust.rs`, `workbench/workspace_trust_view.rs`,
`workbench/workspace_trust_editor.rs` and their tests. Each source file starts with the RSCode
Apache-2.0 notice; VS Code is MIT.

Files:

- `trust.blood` — model, path/URI matching, persisted trusted folders and per-window answers.
- `checks.blood` — the tested "is this allowed in Restricted Mode?" checks.
- `dialogs.blood` — trust questions, banner item, status bar entry, Manage Workspace Trust page model.
- `editor_view.blood` — drawing for the trust page and the prominent Restricted Mode status item.
- `demo.blood` — `aorta.trust.demo.main` window for screenshots (`banner` / `page` modes).
- `trust_tests.blood` — 54 native tests.

## State and `ui.app.Runner`'s `S`

`TrustModel`, `TrustWorkspace`, `TrustUri`, `TrustSettings`, `WindowMemory`, `TrustPage`,
`TrustRow` and `TrustDialog` are plain owned data (`str`, numbers, `bool`, `Vec`, `Option`, enums)
and work inside `std.Storable` `S`. `Banner` (`aorta.banner.Banner`) also fits. There are no
linear handles, files, processes, closures or timers held by the state, so nothing lives outside
`S` and there is no exit call.

## Data folder and saved choices

`data_dir()` returns `AORTA_DATA_DIR` when that environment variable is set and non-empty (tests
point it at a temporary directory), else `<exe_dir>/data` in portable mode when a `portable`
regular file or `data` directory sits beside the executable (matching `aorta.store.locate`),
otherwise `%LOCALAPPDATA%\Aorta` (Windows) or `~/.local/share/Aorta`. `trust.json` in that
folder stores:

- `entries`: every trusted URI (`file` folders, workspace files, other schemes);
- `window_key`: the key of the window whose answers are stored (one window file at a time, like the
  single-window app; opening another window replaces the answers, trusted entries are shared);
- `has_empty_answer` / `empty_answer`: the empty window's remembered trust;
- `banner_dismissed`, `startup_prompt_shown`, `accepts_out_of_workspace_files`.

`save_saved` writes a temporary file and renames it over `trust.json`. A missing, unreadable or
malformed file counts as no trusted folders and fresh answers.

## Exact calls for the app

### On opening a folder / workspace (and at startup)

```blood
let settings = aorta.trust.TrustSettings {
    enabled: /* security.workspace.trust.enabled, default true; only a boolean false disables */
    startup_prompt: aorta.trust.parse_startup_prompt(value)   // default never
    banner: aorta.trust.parse_banner_setting(value)           // default untilDismissed
    untrusted_files: aorta.trust.parse_untrusted_files(value) // default prompt
    empty_window: /* security.workspace.trust.emptyWindow, default true */
}
let root = aorta.trust.data_dir() needs { std.sys.Env, std.sys.Fs }
s.trust = aorta.trust.open_model(settings, aorta.trust.TrustWorkspace.folder(folder), root)
```

`TrustWorkspace.empty()`, `.workspace_file(file, folders)`, `.multi(folders)` and
`.folder_uri(uri)` cover the other window kinds. `open_model` loads `trust.json` and calculates
trust; an empty window's first answer is remembered. If `s.trust.dirty`, call
`aorta.trust.persist(s.trust, root)` and then `s.trust.mark_persisted()`.

After opening a folder, refresh indicators:

```blood
match aorta.trust.restricted_banner(s.trust) {
    .Some(item) => s.banner.show(item)
    .None => s.banner.hide(aorta.trust.BANNER_RESTRICTED_MODE_ID)
}
// status bar: aorta.trust.status_entry(s.trust) is Some(entry) only while untrusted.
```

### Changing folders or settings

- `s.trust.set_workspace(TrustWorkspace.folder(new_root))` when the folder, folders or workspace
  file changes; returns whether trust changed. Refresh banner/status/page then.
- `s.trust.set_settings(new_settings)` when a `security.workspace.trust.*` setting changes.

### Every frame (draw)

Inside `draw: (S, mut ui.View<Msg>)`:

- Banner: see `mods/banner/README.md`; draw `banner_part` directly under the title bar when
  `s.banner.height() > 0.0`, and reserve 26 points (`aorta.banner.BANNER_HEIGHT`).
- Status bar left-most item: when `status_entry(s.trust)` is `.Some(entry)` draw
  `aorta.trust.status_item(mut v, "trust-status", entry, look, Msg.OpenTrustPage)`; it is 22
  points high with the prominent background `#3994BC` and white shield + "Restricted Mode".
  Hide it when trusted (`status_entry` returns `.None`).
- Trust page (editor pane for `workbench.trust.manage`): compute once per state change, not per
  frame, `let page = trust_page(s.trust, restricted_settings_count, limited_extensions_count, product)`
  with `TrustLook` built from the theme, then
  `aorta.trust.trust_page_view(mut v, "trust-page", s.page, width, height, look, |act| Msg.TrustPage { act })`.
  It fills its parent and draws header, both feature boxes, Trust/Don't Trust/Retry button,
  Trusted Folders & Workspaces table and Add Folder.

### On input (messages from the views)

- Banner `BannerAct.Close`: `s.banner.close(id)`, `s.trust.dismiss_banner()`, `persist` if the
  message refers to `BANNER_RESTRICTED_MODE_ID` (only dismiss while untrusted, as VS Code does).
- Banner `BannerAct.Link { index }`: `s.banner.link_href(s.banner, index)`; for
  `command:workbench.trust.manage` open the trust page; for `https://aka.ms/vscode-workspace-trust`
  open the docs URL externally (never inside the window). Status item click opens the trust page.
- Page `PageAct.Trust` / `.Deny`:
  `match s.trust.set_workspace_trust(true|false) { .Ok(_) => persist + refresh, .Err(msg) => s.say(msg, true) }`.
  Empty windows update the remembered answer; folder windows add/remove the exact trusted entry.
- Page `PageAct.RetrySourceCheck`: `s.trust.recalculate()` (or `resolveWorkspaceTrust` equivalent)
  then refresh.
- Page `.ConfigureSettings`: open settings filtered to `@tag:workspaceTrust`; `.LearnMore`: open
  `LEARN_MORE_URL`; `.UnsupportedExtensions`: open the list of extensions needing trust;
  `.FilterUntrusted`: filter settings flagged restricted.
- Page `.AddFolder`: file dialog (title "Select Folders to Trust", button "Trust Folders",
  multi-select) -> `s.trust.set_uris_trust(paths, true)` (one call trusts all or none, returns
  whether an entry changed; `.Err` when a source is unresolved) -> persist + refresh, select the
  topmost added row. `.Pick { index }` opens the folder dialog (title "Select Folder To Trust",
  button "Trust Folder") and replaces the row with `set_trusted_uris` (put the new path in the
  old one's place); `.Edit { index }` edits the path inline; `.Delete { index }` removes it with
  `set_uris_trust([path], false)`. The model functions are `set_trusted_uris`, `set_uris_trust`,
  `set_parent_folder_trust`, `trusted_entries`.
- Trust question / startup prompt (draw with the app's dialog / chrome): build the
  `TrustDialog` with `startup_dialog(kind, label, parent_name, product)`, `request_dialog(use_workspace_language, message)`,
  `untrusted_files_dialog(workspace_open)` or `resources_dialog(...)`; use `display_text(label)` to
  strip the `&&` mnemonics. Show the startup one only when `should_show_startup_prompt(s.trust)`:
  set `s.trust.startup_prompt_open = true` while it is up, then on answer call
  `s.trust.mark_startup_prompt_shown()`, persist, and apply `set_workspace_trust(true)` /
  `set_parent_folder_trust(true)` (checkbox) / leave untrusted. `ContinueWithoutTrust` and
  `Cancel` keep the window restricted; `Manage` opens the trust page.
- Trust a feature's request: before asking, if trusted return true; if untrusted show
  `request_dialog`; on `ContinueWithTrust` run `set_workspace_trust(true)` then resolve the
  request (`.Err(msg)` cancels and shows `msg`).
- Open untrusted files in a trusted window: `open_files_decision(s.trust, uris)` is `.Open`,
  `.OpenInNewWindow` or `.Prompt`; on a prompt show `untrusted_files_dialog` and apply the answer
  with `apply_open_files_decision(mut s.trust, decision, save_response)` then persist.

## Restricted Mode checks (every place that runs something from the opened folder)

All live in `checks.blood`, take `TrustModel`, allow everything when trusted or trust is disabled,
and carry a user-facing `reason` when refused, plus `limited` for limited functionality.

| Runs from the folder | App place to guard | Call |
| --- | --- | --- |
| Tasks (`blood check`, any future `tasks.json`) | `app/problems.blood` `App.request_blood_check` (before queueing `jobs.start` in `app/main.blood`) and any `aorta.jobs.Jobs.start` caller | `check_tasks(m)`; `check_spawn_from_folder(m)` for generic spawns. Replace the separate `problems_trust` trust book or keep it in sync on grant/revoke. |
| Debugger (.vscode/launch.json, adapter, program) | `app/debugger.blood` `App.debug_start` before `debug_load_launch()` and `debug_client.start(...)`; show `request_dialog(true, "Debugging executes build tasks and program code from your workspace.")` when refused | `check_debugging(m)` |
| Language servers | `app/lsp_features.blood` `App.lsp_request_start` (do not set `start_requested`), and the LSP start block in `app/main.blood` before `s.lsp.client.start(now)`; `App.lsp_configure` marks workspace-configured servers | `check_language_server(m, support, configured_in_workspace)` where `support` is the extension's `UntrustedSupport` (`.No` for a built-in server that needs trust, `.Limited`/`.Yes` for extensions that declare support) |
| Git (runs git in the opened folder) | `app/git.blood` `App.git_open`, `git_push_jobs`, `git_act`, auto refresh/open (`git_open` is called by `git_sync_folder`, `open_git`, stage/unstage/commit); refuse before queueing `aorta.git.Job`/`panel_open` | `check_git(m)` (VS Code's Git extension declares `untrustedWorkspaces.supported: false`) |
| Folder settings (`settings.json`, `.editorconfig`, workspace settings affecting the app) | `app/files.blood` `App.open_folder` flow, `app/buffer.blood` editorconfig `indent_settings`, and any `.vscode/settings.json` / workspace setting reader | `check_folder_setting(m, restricted)`; only apply the setting when `.allowed` (restricted settings are read only from trusted sources) |
| Extensions | `mods/extensions` caller / extension host before activating or running an extension; not yet linked in `app/package.blood` | `check_extension(m, ExtensionInfo { id, version, location, has_main, untrusted_supported, is_under_development }, config)` or `extension_disabled_when_untrusted(m, ext, config)`; `effective_support` for the override |
| Test discovery | future test explorer / resolver caller (`mods/testtree` is not linked in the app yet) | `check_tests_discovery(m)` (plus `check_extension` for test-resolver extensions) |
| Git blame (`git blame`) | `app/workspace_pro.blood` `blame_sync_folder` / `blame_tick`, and the blame outbox drains in `app/main.blood` | `s.workspace_trusted()` (or `check_git(m)`); no job is queued or sent while untrusted |
| Git actions / hooks / config helpers | `app/git.blood` `git_open`, `git_act`, `git_commit`, `git_push_jobs` and the Git outbox drains in `app/main.blood` | `check_git(m)` / `s.workspace_trusted()`; refusing means no git process runs, so repository `core.hooksPath`, `core.fsmonitor`, `diff.external`, filters, pager and credential helpers cannot start |

Trusted entries are also used by the open-files flow (`open_files_decision`), which does not run
anything itself.

## Wiring in the app (done)

The app hooks live in `app/trust.blood` plus small marked `// --- workspace trust` lines:

- `app/package.blood`: depends on `aorta.trust` and `aorta.banner`.
- `app/state.blood`: `App.trust`, `trust_root`, `trust_open`, `trust_page`, `trust_dialog`,
  `trust_prompt_kind`, `trust_checkbox`, `banner`; messages `Banner`, `OpenTrustPage`, `TrustPage`,
  `TrustDialog`; chores `TrustAddFolder`, `TrustPickFolder`.
- `app/files.blood` `open_folder`: calls `s.trust_load_for_folder()` after `s.root` changes.
- `app/main.blood` `run`: sets `trust_root = aorta.trust.data_dir()` and opens the empty-window
  model; update arms route the four messages, Escape cancels the dialog / closes the page; chore
  arms run the folder pickers; the automatic Git open and the `ProblemsCheck` job both check trust.
- `app/view.blood`: banner drawn under the title bar while `s.banner.height() > 0`; trust page drawn
  in the editor area while `s.trust_open`.
- `app/frame.blood`: the trust dialog is the first modal overlay.
- `app/look_adapter.blood`: first left status item `workspaceTrust` ("Restricted Mode", Shield,
  Prominent) while untrusted; clicking it sends `.OpenTrustPage` (indices shifted accordingly).
- Gates: `app/debugger.blood` `debug_start`, `app/lsp_features.blood` `lsp_request_start`,
  `app/git.blood` `git_open`, `app/problems.blood` `request_blood_check` (and `check_tasks` in the
  chore), `app/trust.blood` `trust_open_terminal(from_workspace_profile, cmds)` (the normal terminal
  opens the detected system shell; workspace profiles call it with `true`). Each refused action
  shows `request_dialog`; trusting retries it.
- Shared answer function: `pub fn App.workspace_trusted(s: App) -> bool` in `app/trust.blood`
  (delegates to `TrustModel.is_trusted`). `App.trust.replace_folder`/`trust_add_folders` persist
  through `trust.json` in `AORTA_DATA_DIR` / the user data folder.
- Live `security.workspace.trust.*` settings: read from `<data dir>/settings.json` (the same
  JSONC file the app keeps its settings in) with VS Code's defaults and validation
  (`enabled`, `banner`, `startupPrompt`, `emptyWindow`, `untrustedFiles`; invalid values keep the
  default). Read at startup/open, re-read by `App.trust_reload_settings()`, and polled once a
  second by `App.trust_tick_settings(now_ms)` so an edited file applies while the window is open.
- Trust changes apply without a restart (`App.trust_after_change`): open buffers re-resolve
  `.editorconfig` indentation, Git opens (or resets, dropping queued jobs), line blame restarts
  (or clears), and the blocked feature retries from the trust dialog. An active debug session is
  stopped when trust is lost.
- `app/trust_tests.blood`: tests for the banner, status item, page trust/untrust, dismissal, live
  settings, legacy `trust.json`, all gates, retries after trusting and `workspace_trusted`.

The normal app build (`tools\hb.ps1 -Lane trust_app build aorta.app.main --dev -o .blood/aorta-trust.exe`)
is what produced `.blood/trust-app-restricted.png`, `.blood/trust-app-page.png` and
`.blood/trust-app-dialog.png` (1600x1000, temp `AORTA_DATA_DIR`, sample Go folder).

## Demo, test command and real output

```
Aorta\tools\hb.ps1 -Lane trust -Mods trust,banner,icons test mods/trust --engine native
ok listed=0 picked=54 executed=54 passed=54 failed=0 skipped=0 refused=0

Aorta\tools\hb.ps1 -Lane banner -Mods banner,icons test mods/banner --engine native
ok listed=0 picked=5 executed=5 passed=5 failed=0 skipped=0 refused=0

Aorta\tools\hb.ps1 -Lane trust_app test app --engine native
ok listed=0 picked=212 executed=212 passed=212 failed=0 skipped=0 refused=0

Aorta\tools\hb.ps1 -Lane trust -Mods trust,banner build mods/trust --dev -o .blood/trust-demo.exe
.\.blood\trust-demo.exe banner --size 1000x640 --shot .blood/trust-banner.png
.\.blood\trust-demo.exe page  --size 1000x700 --shot .blood/trust-page.png
```

The persistence tests run under a temporary `AORTA_DATA_DIR` (a `TempDir` from
`std.r#test.TempDir.with_prefix` provided to `std.sys.Env.Test`) and never touch the real user
folder. Ported tests cover: enablement and setting defaults, empty-window answer/memento, folder
and parent trust with longest-prefix matching, `..` traversal, drive case and case sensitivity,
workspace files and untitled workspaces, virtual/network/repository/agent-host schemes, unresolved
virtual sources and resources trust, `set_trusted_uris`, trusted-table sorting, all dialog text,
startup-prompt gating, banner and status texts, page model, and every Restricted Mode check
(tasks, debugging, git, language servers, restricted settings, extension support/overrides).
Banner tests cover priority/latest-on-tie, same-id updates with focus, hide/close and keyboard wrap.

## Known gaps / differences

- Settings come from `<data dir>/settings.json` (AORTA_DATA_DIR in tests); VS Code's own
  `%APPDATA%\Code\User\settings.json` is not watched and the Settings UI is not wired to these keys.
- The trust page opens from the banner Manage link or the status item; it is not yet an editor tab
  or palette command, and Edit Path only points at the file picker.
- Terminal: the app opens the detected system shell (allowed in Restricted Mode). Workspace
  terminal profiles are not loaded from `.vscode/settings.json` yet; `check_terminal_profile` and
  `trust_open_terminal(true, ..)` refuse them while untrusted when they are added.
- No test runner/extension host is linked in the app yet; `check_tests_discovery` and
  `check_extension` are the tested checks for those future callers. Workspace keybindings,
  `.code-workspace` settings and `tasks.json`/`launch.json` parsers beyond `launch.json` config
  reading are not wired; `launch.json` is only read after `check_debugging` allows debug start.
- No canonical URI provider or remote authority resolver (`vscode-vfs` `+` refs are always
  unresolved and therefore restricted; `registerTrustedAuthority` / authority mappings are absent).
- Startup files in an empty window (`filesToOpenOrCreate`) are not consulted; empty windows follow
  the remembered answer or `security.workspace.trust.emptyWindow`, as RSCode did.
- The trust page is a fixed-height drawing limited to the rows that fit; adding many folders shows a
  "more trusted folders are saved" line rather than scrolling. Row action icons are always visible
  instead of only on hover/selection.
- Icons are real codicon glyphs through `aorta.icons` (fonts must sit beside the exe; Build-App
  and Build-Release copy both). Banner links are underlined with a 1px line; italic text is not
  available in `ui` (related rows are bold). The banner's part-focus outline is not drawn.
- One window's answers share one `trust.json` slot; with multiple windows the last opened window's
  banner/startup answers are stored (trusted entries are shared). The format is unchanged from the
  first release, so previously trusted folders stay trusted.
