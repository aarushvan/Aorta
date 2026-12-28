# Shell integration (`aorta.shellintegration`)

Terminal command lifecycle parsed from `OSC 633` (rich) and `OSC 133` (FinalTerm) sequences, plus
the PowerShell prompt wrapper Aorta injects into the interactive child it starts.

Sources translated: RSCode v1.151.0.5 terminal shell integration and VS Code 1.151.0
`src/vs/platform/terminal/common/xterm/shellIntegrationAddon.ts` /
`src/vs/platform/terminal/common/capabilities/commandDetectionCapability.ts` behaviour and tests.
Do not edit the user's PowerShell profile: `launch` only adds `-NoExit -Command <script>` to a
PowerShell launch that has no arguments other than `-NoLogo` (tasks, scripts and other shells are
returned unchanged).

## Calls

- `aorta.shellintegration.launch(program, args) -> Vec<str>`: `mods/term/term.blood` calls it in
  `Terms.spawn` when building `Order.Open.args`.
- Per output chunk, `mods/term/integration.blood` `Tab.shell_output` feeds bytes one at a time to
  `Integration.scan(byte) -> str`. When the scan completes a `633;A|B|C|D` mark it returns the
  equivalent `OSC 133` mark, which the caller inserts into the VT stream at the same byte boundary
  (the original `633` bytes stay in the stream and are ignored by VT).
- `Integration.handle(data) -> str`, `Integration.decode(s) -> str`, `Integration.clear()` are pure.
- State (`Integration` and its `commands: Vec<Command>`, capped at 500) lives inside
  `aorta.term.Tab`, which is part of the stored app state.

## Upstream tests ported

- `shellIntegrationAddon.test.ts` suite `deserializeMessage`: all 22 cases (`decode`).
- `commandDetectionCapability.test.ts`: no commands without capability events, expected capability
  calls, clear invalidates all commands, cwd set / inherited / initially undefined, duplicate
  command exit-code inheritance with and without interruption.
- `aorta.term` test `633 marks follow output and navigate between prompts in scrollback`:
  mirrored marks reach VT, `Ctrl+Up`/`Ctrl+Down` move the viewport between prompts.

Not ported: `getOutput()` and its 80-column wrap test (no output capture), command line extraction
from terminal cells (PowerShell sends `633;E` instead), and trusted-nonce / env / mark / prompt-type
OSC extensions.

## Known gaps

- Sticky scroll pins one prompt row (single-line commands); upstream can pin prompt + multi-line
  command rows up to a fraction of the panel height.
- The gutter dot is painted by `Tab.decorations` (6 px circle, upstream success/error colours);
  hover tooltips and the overview-ruler marks are not drawn.
- Success/failure needs PowerShell's `PSConsoleHostReadLine` hook to know the typed line; if the
  host does not expose it, marks still work but `633;E`/`633;C` are not emitted.
