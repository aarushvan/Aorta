# aorta.notices

VS Code 1.151 notifications, modal questions and hover tooltips for Aorta, translated from
RSCode v1.151.0.5 (`notifications.rs`, `workbench/notifications_view.rs`, `dialog.rs`,
`workbench/dialog_view.rs`, Apache-2.0, (c) 2026 Artur Rok) and VS Code's CSS/TS. The module is
data in, choice out: it owns no timers, runs no commands and has no side effects.

## Pieces

| File | Role |
| --- | --- |
| `theme.blood` | `Look`: colours for toasts, the center, dialogs and hovers; `Look.dark_2026()` and `Look.light_2026()` use the 2026 theme JSON values, `dark_modern` / `aorta` are fallbacks. |
| `icons.blood` | Real codicon glyphs through `aorta.icons` (`draw` for the catalogue, direct glyphs on `aorta.icons.FACE_CODICON` for newer ones). |
| `notify.blood` | `Notification`, `parse_message_opts` (markdown links, legacy links, optional bare URL links), `Notifications`: dedupe, filters, Do Not Disturb, priorities, progress. |
| `notify_ui.blood` | `Notices`: toast queue, center visibility, unread count, bell tooltip, `apply(NoticeAct)`, `sync_toasts(now_ms)`, `wants_timer()`. Sticky toasts use `PurgeTimer.Idle` and never wake the window. Status bar height is 33px. |
| `notify_view.blood` | `toasts`, `center`, `bell`: real codicons, word-wrapped clickable link flow, hover/double-click/middle-click, 33px status bar clearance, accessible ids (`toast_row_id`, `center_row_id`, `row_tool_id`, ...). |
| `dialog.blood` | `CustomDialog`, `Dialogs` queue: platform button order, mnemonics, default focus (`default`), disabled buttons (`enabled`), optional one-line field (`DialogField`), validation hooks, `input_dialog`, `delete_dialog`, `trust_dialog`, `confirm_dialog`, `markdown_tokens`. |
| `dialog_view.blood` | `dialog`: modal scrim + centered panel, real icons, markdown link paragraphs, field + note, checkbox, buttons, close X; sends `DialogAct` (`Button`, `ToggleCheck`, `Close`, `Key`, `Edit`, `Link`). |
| `hover.blood` | `Hovers`: delayed tooltip model (1500ms first, instant within 200ms/group), placement and clamping; `wants_timer()` only while pending/hiding. |
| `hover_view.blood` | `tooltip`: draws the shown hover above the workbench. |
| `progress.blood` | Platform `Progress<T>`, `ProgressLocation`, progress bars, `EditorProgressIndicator`, `ScopedProgressIndicator`, `ProgressScope` and the data-driven `ProgressService` (infinite/discrete/total/worked/done, cancellation, locations Notification/Window/Dialog/Explorer/Scm/Extensions/view/container, delayed notifications, hidden-notification status-bar fallback, telemetry). Timers advance through `ProgressService.advance(now_ms)`. |
| `progress_upstream_tests.blood` | All 13 upstream tests from `progressIndicator.test.ts` (5) and `progressService.test.ts` (8). |
| `demo.blood` | `aorta.notices.demo.main` showcase and headless screenshots. |

## App contract

The app (`aorta.app`) routes `NoticeAct` to `Notices.apply(act, now_ms)`, `DialogAct` to
`Dialogs.button/toggle_check/close/key/edit`, and sends pointer-enter/leave of chrome buttons
through `LookState.tip` into `Hovers.enter/leave`. It calls `sync_toasts(now_ms)` after adding
or changing notifications, advances both `sync_toasts` and `Hovers.tick` from its 250ms
`LookTick`, and schedules that timer only while `notes.wants_timer() || hovers.waiting()`.

Questions in the app go through one function: `App.ask(mut s, move dialog: CustomDialog, tag: str)`.
Built-in tags: `"closing"`, `"fileop"`, `"trust"`, `"reload:<buffer id>"`; unknown tags queue an
`AskAnswered` read with `App.take_answer(mut s)`.

## Build and tests

```powershell
tools\hb.ps1 -Lane notices -Mods icons check mods/notices
tools\hb.ps1 -Lane notices -Mods icons test mods/notices --engine native
tools\hb.ps1 -Lane notices -Mods icons build aorta.notices.demo --dev -o .blood\notices-demo.exe
```

The demo needs `codicon.ttf` and `seti.ttf` beside it (or in `AORTA_FONTS`). Headless
screenshots:

```powershell
.\.blood\notices-demo.exe center --size 1600x1000 --shot mods\notices\screenshots\center-1600x1000.png
```

Pieces: `toasts`, `toasts-info`, `toasts-error`, `progress`, `center`, `dnd`, `unsaved`,
`unsaved-mac`, `input`, `delete`, `trust`, `hover` (plus the CLI-only `hover-status`,
`hover-edge`).

## Safety defaults

- Destructive questions (`delete_dialog`, recycle confirm) put Cancel first: Cancel has the
  first focus and is what Enter picks; Escape also cancels.
- The unsaved-changes question focuses Save first, lists Save / Don't Save / Cancel with
  VS Code's wording, and never disappears without an answer.
- Disabled buttons (blank or invalid file name) are dimmed at 40% opacity and skipped by Tab,
  Enter, access keys and pointer clicks.
- Reload-conflict questions default to keeping the unsaved edits.

## Upstream tests

`simpleFileDialog.test.ts` and `fileDialogService.test.ts` (ledger tasks 1 and 3) are not yet
ported; native Windows open/save dialogs stay native behind the app's file picker chores, and
no data model for `SimpleFileDialog` / `abstractFileDialogService` exists yet.
