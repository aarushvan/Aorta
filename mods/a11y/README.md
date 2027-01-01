# `aorta.a11y` — Accessibility Depth (Announcements, Accessible View, Focus & Landmark Tree)

Native Blood 0.0.23 module (`aorta.a11y`, `caps: []`, `test_caps: []`) implementing the
data model for screen-reader live announcements, the Alt+F2 Accessible View, and the
accessibility landmark/focus tree with F6 / Shift+F6 cycling and `A11yPrefs`.

Everything is pure owned data (`std.Storable`) with no platform calls, timers, files or
network access. Callers pass timestamps in and hand drained announcements to the
platform live-region bridge.

## Files

- `package.blood` — package `aorta.a11y` (`src: "."`, `caps: []`, `test_caps: []`).
- `a11y.blood` — `Announcer`, `Announcement`, `Politeness`, `AccessibleView`,
  `SourceKind`, `A11yTree`, `A11yNode`, `Role`, `Landmark`, `A11yPrefs`.
- `a11y_tests.blood` — 24 native tests covering ordering, dedupe, bounded eviction,
  helper events, Accessible View navigation/symbols/help, landmark cycling, role queries,
  preferences and `std.Storable`.
- `README.md` — this file.

## 1. Screen-reader live announcement queue

`Announcer` (`std.Storable`) is a bounded priority queue of `Announcement` values:

```blood
@derive(Eq, Show)
pub struct Announcement {
    pub id: u64
    pub message: str
    pub politeness: Politeness   // .Polite | .Assertive
    pub source: str
    pub timestamp_ms: u64
    pub dedupe_key: str
}
```

- `Announcer.new()` — capacity 32, dedupe window 1500 ms.
- `Announcer.with_config(capacity, dedupe_window_ms)` — capacity 0 clamps to 1; a dedupe
  window of 0 disables duplicate suppression.
- `announce(message, politeness, source, timestamp_ms, dedupe_key) -> Option<Announcement>`
  - Empty/whitespace-only messages are ignored.
  - Blank `source` becomes `"app"`; blank `dedupe_key` derives `${source}:${message}`.
  - A key seen within the dedupe window is suppressed, and the repeat refreshes the
    window (debounce) so a burst of identical events stays quiet.
  - Member `announce_polite(message, source, timestamp_ms)` and
    `announce_assertive(message, source, timestamp_ms)` use the derived key.
- Bounded ring buffer:
  - When full, an incoming **Assertive** announcement evicts the oldest **Polite**
    entry first (or the oldest entry if all are Assertive).
  - When full, an incoming **Polite** announcement evicts the oldest **Polite** entry;
    if the queue contains only Assertive entries, the Polite announcement is dropped.
- `drain_announcements() -> Vec<Announcement>` — removes and returns the queue in
  delivery order: **Assertive before Polite**, FIFO within each politeness level (IDs are
  monotonically increasing and continue after a drain). `peek_announcements()` returns
  the same ordered copy without draining; `clear()` empties the queue and
  `reset_dedupe()` clears the dedupe window.
- `pending_len()`, `is_empty()`, `has_assertive()`, `capacity()`, `dedupe_window_ms()`.

Workbench event helpers:

| Helper | Politeness | Source | Dedupe key |
| --- | --- | --- | --- |
| `announce_diagnostic(message, severity, source, timestamp_ms)` | `error` → Assertive, anything else → Polite | `source` or `"diagnostics"` | `diagnostic:${severity}:${source}:${message}` |
| `announce_notification(message, source, timestamp_ms)` | Polite | `source` or `"notifications"` | `notification:${source}:${message}` |
| `announce_cursor_position(line, column, detail, timestamp_ms)` | Polite | `"editor.cursor"` | `cursor:${line}:${column}` |
| `announce_search_matches(query, match_count, current_index, timestamp_ms)` | Polite | `"search"` | `search:${query}:${match_count}:${current_index}` |
| `announce_terminal_command(command, exit_code: Option<i64>, timestamp_ms)` | Running/`0` → Polite, non-zero → Assertive | `"terminal"` | `terminal:${command}:${running|code}` |

Message formats: cursor `"Line 3, column 7"` or `"Line 3, column 7, main.blood"`; search
`"No matches for \"q\"."`, `"1 match for \"q\"."`, `"5 matches for \"q\"."`,
`"Match 2 of 5 for \"q\"."`; terminal `"Running command: cmd"`,
`"Command finished: cmd"`, `"Command failed with exit code 101: cmd"`.

### Platform bridge contract (app-side)

Call `drain_announcements()` after any mutation and deliver each entry in returned order:

- **macOS**: post `NSAccessibilityAnnouncementRequestedNotification` with
  `NSAccessibilityAnnouncementKey = message`; map Assertive to `NSAccessibilityPriorityKey`
  high and Polite to medium.
- **Windows UIA**: call `UiaRaiseNotificationEvent` on the workbench provider with
  `NotificationKind` `ActionCompleted`; map Assertive to `NotificationProcessing.ImportantAll`
  / Polite to `ImportantMostRecent`, and pass `message` with `source` as activity id.
- **Linux AT-SPI**: emit an `org.a11y.atspi.LiveRegion` announcement on the workbench
  accessible (`Assertive` / `Polite` live politeness) or the desktop `announce` signal.

## 2. Accessible View (Alt+F2)

`AccessibleView` (`std.Storable`) is a plain-text, keyboard-navigable, read-only buffer
for hover docs, terminal output, notifications, diff hunks, inline diagnostics, search
results and editor content.

- `open(source_kind, title, lines) -> bool` — replaces the buffer, moves the cursor to
  line 0, and records symbol lines. `close()` clears and releases it.
- `is_open()`, `source_kind() -> Option<SourceKind>`, `title`, `line_count()`,
  `line_at(i)`, `all_lines()`, `current_line_text()`, `cursor_line()` (0-based),
  `cursor_line_number()` (1-based, 0 when closed/empty).
- `next_line()` / `prev_line()` — clamp at the ends; return the cursor index or `.None`
  when closed/empty.
- `next_symbol()` / `prev_symbol()` — jump to the next/previous symbol line; return its
  index or `.None` without moving when no such symbol exists.
  `symbol_count()`, `symbol_indices()`, `is_current_line_symbol()`.
- `SourceKind`: `.Hover`, `.Terminal`, `.Notifications`, `.Diff`, `.Diagnostics`,
  `.Search`, `.Editor` with `name()`, `from_name(str)`, and `source_kinds()`.

Symbol lines are recognized by `is_symbol_line(kind, text)`:

- Common markers: trimmed line starts with `#` (Markdown heading), `@@` (diff hunk),
  `> ` or `$ ` (terminal prompt), or `==`.
- `.Diagnostics` additionally recognizes column-0 lines starting with `error`, `warning`,
  `note` or `info` (indented continuations are not symbols).

Accessibility help (Alt+H):

- `verbosity_hint(source_kind) -> str` returns source-specific reading and key hints
  (Down/Up line by line, Alt+Down/Alt+Up symbol/heading jumps, Alt+F4 close, Alt+H help).
- `AccessibleView.verbosity_hint()` uses the open source kind, or returns a closed-view
  hint mentioning Alt+F2.

## 3. Accessibility Landmark & Focus Tree

### Roles

`Role` covers all 15 roles: `.Window`, `.Navigation`, `.Main`, `.Region`, `.Dialog`,
`.Alert`, `.Tree`, `.TreeItem`, `.TabList`, `.Tab`, `.TextBox`, `.Status`, `.Menu`,
`.MenuItem`, `.Button`; `Role.name(r)`, `Role.from_name(str)` (case-insensitive, also
accepts `tree-item` / `text-box` / `menu-item` / `tab-list`) and `all_roles()`.

### Nodes and tree

```blood
@derive(Eq, Show)
pub struct A11yNode {
    pub id: u64
    pub parent: Option<u64> = .None
    pub role: Role
    pub label: str
    pub value: str = ""
    pub landmark: Option<Landmark> = .None
    pub focusable: bool = true
}
```

`A11yTree` (`std.Storable`) holds `nodes: Vec<A11yNode>`, `prefs: A11yPrefs`, and the
focused node/landmark:

- `A11yTree.new()`, `A11yTree.with_prefs(prefs)`, `A11yTree.workbench()` (Window root
  with Editor, Sidebar, Panel, Status Bar and Notifications landmarks; Editor focused).
- `add_node(parent, role, label, landmark) -> u64`,
  `add_node_with_value(parent, role, label, value, landmark) -> u64` (auto-incrementing
  IDs starting at 1), `clear()` (keeps prefs, resets IDs).
- Queries: `node(id)`, `node_count()`, `nodes_with_role(role)`,
  `node_ids_with_role(role)`, `first_with_role(role)`, `count_role(role)`,
  `nodes_in_landmark(landmark)`, `find_by_label(label)`.
- Focus: `focus_node(id) -> bool` (rejects unknown/non-focusable nodes), `focus_landmark(landmark) -> bool`,
  `focused_id()`, `focused_node()`, `current_focus()`, `focused_landmark()`,
  `set_focusable(id, bool)`, `focus_summary() -> str`, and
  `A11yNode.describe()` (`"Label, Role"`, plus `", Landmark landmark"` and `": value"`).
- F6 / Shift+F6: `cycle_focus(forward: bool) -> Option<Landmark>` cycles only through
  landmarks that currently have a focusable node in canonical order
  `Editor -> Sidebar -> Panel -> Status Bar -> Notifications -> Editor`.
  `Landmark.all()`, `name()`, `from_name()`, `index()`, `next(l, forward)`.

### Preferences

`A11yPrefs` (`std.Storable`) carries three flags, all `false` by default:

- `high_contrast`
- `reduced_motion`
- `screen_reader_optimized`

Builders: `A11yPrefs.new()`, `.high_contrast_mode()`, `.reduced_motion_mode()`,
`.screen_reader_mode()`, `.all_modes()`, `.with_high_contrast(bool)`,
`.with_reduced_motion(bool)`, `.with_screen_reader(bool)`; helpers `enabled_count()`,
`any_enabled()`, `motion_duration_ms(duration)` (returns 0 when reduced motion is on).
`A11yTree` exposes `prefs()`, `set_prefs()`, `set_high_contrast()`,
`set_reduced_motion()`, `set_screen_reader_optimized()`.

## Integration calls (`app/` not modified)

1. Store `announcer: aorta.a11y.Announcer`, `accessible_view: aorta.a11y.AccessibleView`,
   and `a11y_tree: aorta.a11y.A11yTree` directly in the runner state (`std.Storable`).
2. On diagnostics, notifications, cursor moves, search results and terminal command
   lifecycle events call the matching `announce_*` helper, then drain and post through the
   platform bridge (macOS `NSAccessibilityAnnouncementRequestedNotification`, Windows
   `UiaRaiseNotificationEvent`, Linux AT-SPI live region).
3. On Alt+F2 open `AccessibleView.open(kind, title, plain_text_lines)`; route Down/Up and
   Alt+Down/Alt+Up to line/symbol navigation; on Alt+H show `verbosity_hint`; on Alt+F4
   call `close()`.
4. Populate `A11yTree` from the workbench chrome; route F6/Shift+F6 to
   `cycle_focus(true/false)` and announce `focus_summary()`. Read
   `A11yPrefs.high_contrast`, `reduced_motion` and `screen_reader_optimized` in the
   renderer/theme layer.

## Verification

```sh
/Users/apple/.t3/scratch/2026-12-26-we-just-finished-building-marrow-53a6266b/compiler/blood check mods/a11y --db /Users/apple/.t3/scratch/2026-12-26-we-just-finished-building-marrow-53a6266b/Aorta-public/db/w19-a11y
/Users/apple/.t3/scratch/2026-12-26-we-just-finished-building-marrow-53a6266b/compiler/blood test mods/a11y --engine native --db /Users/apple/.t3/scratch/2026-12-26-we-just-finished-building-marrow-53a6266b/Aorta-public/db/w19-a11y
```
