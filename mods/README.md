# Working on Aorta modules

Aorta is a native code editor written in Blood. `core/` holds tested text logic, `app/` the
window, and each folder in `mods/` one feature that `app/` calls. `pkg/` and `std/` are vendored
Blood sources at revision 2d107f1. Read them for APIs and never edit them.

## Rules

- Edit only the folder you were given. Never touch another module, `app/`, `core/`, `pkg/`, `std/`,
  `workspace.blood` or the dashboard. If you need a change there, describe it in your report.
- Never run git commands that write (add, commit, checkout, stash, reset, clean). The integrator commits.
- Compile only through `tools\hb.ps1 -Lane <your lane> check|test|build ...`. It limits how many
  compiles run at once on this PC. Wait for it; do not call blood.exe directly.
- Write Blood only, apart from packaging scripts. No JavaScript, Rust, Electron or web views.
- Learn the language with `..\.tools\bin\blood.exe guide <topic>` (list, language, std, ownership,
  effects, traps, ui, concurrency, testing) and `tools\hb.ps1 -Lane <your lane> show <symbol>`. Do not guess syntax.
- `hb.ps1` compiles your module in its own view of the workspace (std, core, pkg and mods/<lane>), so other
  agents' unfinished code cannot break yours. An error about another module means the lane name is wrong.
- `app/buffer.blood` and `app/theme.blood` show the house style. Use `ui.app` and `ui.View` for UI.
- Never block the UI thread: long work runs in a process or task that is polled.
- Never start programs from an opened project without a user action. Never lose or overwrite user data.
- UI work follows Taste Skill (`..\.tools\taste.md`): start inside the task, clear labels, colors from
  `app/theme.blood`, no glow, neon, purple, badges, eyebrow labels or decorative lines.
- Test with real cases, native engine: `tools\hb.ps1 -Lane x test mods/x --engine native`.
- Close every process and window you start. Use temporary directories for test files.

## Module shape

`mods/<name>/package.blood` with `name: "aorta.<name>"`, code in `namespace aorta.<name>`, tests in
the same files. Expose plain functions and structs with a short `README.md` giving the exact calls the
app makes each frame, on input and on exit. State the app keeps must work inside the `S` type of
`ui.app.Runner.next` (`std.Storable`); say so if something, such as a linear handle, must live outside it.

Finish with: what works, the test command and its real output, known gaps, and the integration calls.