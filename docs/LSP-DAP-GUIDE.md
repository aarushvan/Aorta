# Connecting LSP & DAP Servers

Aorta ships **no bundled language servers or debug adapters**. Instead, it includes native,
non-blocking stdio clients ([`mods/lsp`](../mods/lsp/README.md) and
[`mods/dap`](../mods/dap/README.md)) that only spawn a server or adapter when you explicitly
start one in a trusted workspace.

## Language Servers (LSP)

- **Default executable:** `aorta-lsp` (resolved from `PATH`) with `--stdio`, `languageId = "blood"`.
- **Trust gate:** Aorta never launches a language server automatically on folder open. Run
  `lsp.start` explicitly from the Command Palette; if the folder is untrusted, Aorta asks for
  Workspace Trust first.
- **Built-in commands** (see [`app/keymap.blood`](../app/keymap.blood)):
  - `lsp.start` — spawn the configured language server for the current folder.
  - `lsp.stop` — stop the running server and clear semantic/hover/inlay caches.
  - `lsp.status` — show current state (`off`, `starting`, `ready`, `restarting`, `failed`).
  - `lsp.convertUri` — convert a selected file path or `file://` URI.
- **Supported protocol surface:** stdio `Content-Length` framing, UTF-8/UTF-16/UTF-32 position
  encoding negotiation, full-text sync (`didOpen`/`didChange`/`didSave`/`didClose`), diagnostics,
  hover, definition, references, document symbols, completion, rename, and formatting. Documents
  larger than 4 MiB are refused; server-initiated `workspace/applyEdit` requests are always
  declined.
- **Configuration:** Set `"aorta.lsp.command"` in your **User** `settings.json` (for example `"C:/Tools/clangd.exe"` or a program name on `PATH`) to override the default `aorta-lsp`. For security, workspace settings are never read for the server executable. Per-language server selection is not yet implemented; inside the app, `App.lsp_configure(program, args, language)` configures it in [`app/lsp_features.blood`](../app/lsp_features.blood).

## Debug Adapters (DAP)

Aorta reads `.vscode/launch.json` from the open workspace root. If none exists, the Run & Debug
panel can create one from its built-in template:

```json
{
  "version": "0.2.0",
  "configurations": [
    {
      "name": "Debug program",
      "type": "lldb-dap",
      "request": "launch",
      "program": "${workspaceFolder}/program.exe",
      "args": [],
      "cwd": "${workspaceFolder}",
      "stopOnEntry": false
    }
  ]
}
```

- **Default adapter binary:** `lldb-dap.exe` on Windows (override with the `AORTA_LLDB_DAP` environment variable; empty falls back to `lldb-dap.exe`). On Windows with `llvm-mingw`, `lldb-dap.exe` lives under `<llvm-mingw>/bin/`.
- **Transport:** stdio only (`stdin`/`stdout`). TCP, named pipes, and adapter reverse requests
  (`runInTerminal`, `startDebugging`) are refused by design — use `"console": "internalConsole"`
  for debug adapters such as `lldb-dap`.
- **Breakpoints:** stored 0-based in Aorta and converted to 1-based for DAP `setBreakpoints`.
- **Verification demo:** See [`mods/dap/README.md`](../mods/dap/README.md#real-lldb-dap-demo) for
  the standalone `lldb-dap` walkthrough (`mods/dap/lldb_demo.blood`).
