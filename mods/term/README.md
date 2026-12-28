# aorta.term

Aorta's integrated terminal: terminals split side by side inside a group, tabs for groups, a
terminal list with Split and Kill per terminal, a shell picker of detected profiles, a resizable
panel, drawn by `ui.terminal` and run by `pty` in one background task.

## What works

- **Tabs and splits** (VS Code `terminalGroup.ts` / `terminalPanel` rules): `Terms.open(folder)`
  starts the configured shell, `Terms.open_profile(folder, name)` a profile from `t.profiles`,
  `Terms.split(id)` adds a sibling in the same group (same profile, starting in the source
  terminal's current folder), `Terms.unsplit(id)` moves a pane into its own tab, `Terms.kill(id)`
  and `Terms.kill_all()` end terminals. Closing the active pane selects its group sibling (next,
  else previous), else the next tab, else the last (`TerminalGroup._removeInstance`). Split panes
  share the width with a 1 pt separator and refit on resize.
- **Panel integration (VS Code bottom panel)**: the terminal draws only its body (`Terms.view`
  / `Terms.view_themed(look, ...)`): split panes fill the panel height with a 1 pt
  `terminal.border` line; with two or more terminals the terminal list stands as a column at the
  right (`terminal_tabs_list`, RSCode `terminal_view.rs`): 22 pt rows, terminal icon + title
  (`Terms.window_title`: rename, else OSC title, else `powershell`/`cmd`/`bash`), active row
  `list.inactiveSelectionBackground` with a `terminal.tab.activeBorder` bar, split/trash actions
  shown on the hovered row, draggable edge (4 pt sash, snaps 46/80 pt via `tabs_sash.rs` rules,
  default 120 pt, max `body - 120`). There is no own tab strip; the panel title's buttons
  (`terminal_title_actions` in `app/terminal.blood`, mounted by `app/panel.blood`) are codicons
  from aorta.icons: active terminal icon + title, Add, ChevronDown (shell picker), Split, Trash,
  More ("..."). `Terms.rename` sets a custom title; `Terms.title` stays the folder label and
  `terminal_tab_aria_label` gives `Terminal 3 node on devbox, split 1 of 2`.
- **Theme**: `Look` carries Dark 2026 / Light 2026 colours (panel #191A1B, terminal fg #CCCCCC,
  cursor #BFBFBF on #191A1B, selection #3994BC at 20%, list/menu colours) and the 16 ANSI colours
  from VS Code's `terminalColorRegistry` dark/light defaults; `app.terminal_look(s)` builds it from
  `s.pal` and the editor font size, `Terms.set_look` updates every pane's theme and metrics.
- **Links**: `Ask.Follow` is handled by `App.term_follow`: safe `http(s)` URLs go to
  `ui.desktop.open_url`, file targets open in the editor and jump to line/column. Links come only
  from Ctrl+click (`Terms.settle` forwards `OpenLink` only when `by_user`).
- **Shell picker** (`Act.TogglePicker`): profiles come from `Shell.profiles()`, ported from VS Code
  `terminalProfiles.ts`: Windows PowerShell (newest `pwsh` first, then Windows PowerShell), Command
  Prompt, Git Bash (`--login -i`), Cygwin, MSYS2, Cmder, and a `"<distro> (WSL)"` profile per WSL
  distro from `wsl.exe -l -q` (Docker Desktop distros hidden); Unix shells from `/etc/shells` plus
  the user's login shell from `$SHELL`. `Shell.system()` is the cheap default (PowerShell 7,
  Windows PowerShell, Command Prompt on Windows; `$SHELL` with `-l` elsewhere).
- **Resizable panel**: `panel_height_for(t, window_h)` is 36% of the window by default, the user's
  dragged height after `Act.DragPanel`, clamped to `PANEL_MIN_H` (96 pt) and
  `window_h - PANEL_RESERVED_H` (128 pt). `Act.ResetPanel` (double click on the sash) restores 36%.
- **Fast output**: `Link.sync` feeds at most `SYNC_BYTES` (512 KiB) and time-slices to 6 ms per
  call, returning `wait_ms = 0` when more is waiting, so a flood never blocks the window for long.
- **Process tree teardown**: `Order.Close` -> `LocalSession.kill_and_close` (Windows Job Object,
  POSIX session kill), verified by a test that starts a grandchild process and checks it is gone.
- Scrollback, selection, Ctrl+C copy/interrupt, Ctrl+V / Ctrl+Shift+V paste with the multi-line
  `SafePaste` prompt, Ctrl/Cmd+Shift+C/V/F, prompt jump, wheel scrolling, links and IME work as
  before (`ui.terminal`). Ignore `s.term_find`-driven status text in favour of a find widget (left
  for the panel work; `aorta.termfind.Find.status_text()` gives VS Code's "1 of 3" / "No results").

## Files

- `term.blood`: `Terms`, `Tab`, `Shell`, `Act`, `Ask`, `Life`, split groups, panel height, palette.
- `view.blood`: `Terms.view` / `view_themed` (split panes, terminal list column, dropdowns),
  `Terms.input`, `PANE_KEY`, `BODY_KEY`, `measure` / `measure_at`, codicon glyph helpers,
  tabs-list sizing helpers.
- `link.blood`: `Link`, `Order`, `Note`, `Turn`, `Link.serve`, `Link.sync`.
- `profiles.blood`: ported profile detection (`Profiles.detect` pure + `detect_system_profiles`
  real host), `Shell.profiles`, `Shell.system`, `terminal_profile_schema`,
  `terminal_profile_args_match`.
- `strings.blood`: VS Code command/aria wording, `terminal_tab_aria_label`,
  `format_message_for_terminal`.
- `label.blood`: RSCode `terminal/label.rs` translation (tab description template and
  `${task}${separator}...${cwdFolder}`), plus the `tabs_sash.rs` list-width helpers in `view.blood`.
- `demo.blood`: single-terminal window (`aorta.term.demo.main`). `AORTA_TERM_DEMO=split|list|picker|menu`
  opens that state for screenshots. The throughput measurement (`bench.blood`) was removed because
  its `.Stdio` capability could not be granted to the app's dependency; its measured figures stay
  in the commit history (`cb8af26`).

## Integration calls

State kept in the app's `S` (`std.Storable`): `Terms` and `started: bool`. `Terms.profiles` is a
`Vec<Shell>`; the app fills it with `s.terms.set_profiles(aorta.term.Shell.profiles())` when the
picker opens (`Act.TogglePicker`), which needs `std.sys.Env`, `std.sys.Fs` and `std.sys.Process`.
`Link` is linear: keep it in a local of the root loop outside `S`, release it only after
`Link.serve` returned.

Each frame: `s.terms.resize(s.w, panel_body_h)` (the height passed is the panel content height
below the app's panel tab strip; `Terms.view` draws its own terminal strip inside it).
`app/terminal.blood` holds the hooks: `App.panel_height` -> `panel_height_for`, focus node
`terminal_id()` = `root > body > panel > term > term-body > term-pane`, `App.term_event` maps the
new `Act` values (`Open` and `NewWithProfile` start in `s.root`, `SplitWithProfile` splits the
active pane, `TogglePicker` loads profiles lazily, dropdown/drag acts do not steal focus).

The app's `App.update` needs `std.sys.Process` as well (for profile discovery on picker open).

## Test command

    tools\hb.ps1 -Lane term test mods/term --engine native
    tools\hb.ps1 -Lane term build aorta.term.demo.main --dev -o .blood/term.exe

## Known gaps (left)

- Find: `mods/termfind` is still the model only (no drawn find widget, no regex or whole-word);
  the app shows its query in the status bar.
- Terminal find/quick fix/sticky scroll/suggest/history from VS Code were not ported.
- Full RSCode `terminal_view.rs` rendering (real codicon icons, smooth scrolling, per-pane drag
  sash between splits) is not translated; actions use short VS Code labels (+, ▾, Split, Kill, ≡, ⋯).
- Link detection still comes from `ui.terminal.detect_links`, not a port of `terminalLinkParsing.ts`.
- macOS and Linux real shell tests were not run here (only Windows).
