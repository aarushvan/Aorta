# AGENTS.md

Guide for AI coding agents and contributors working in **Aorta**.

## Project Overview

- **Language:** Pure **Blood** (`0.0.23` pinned) compiled ahead of time into a single native executable (`aorta.app.main`). No Electron, webview, or JS runtime.
- **License:** Original Aorta code is dual-licensed **MIT OR Apache-2.0**. Vendored/ported upstream code keeps its upstream license (`THIRD-PARTY-NOTICES.md`, `CODE-OSS-NOTICES.md`).
- **Layout:** See [`ARCHITECTURE.md`](ARCHITECTURE.md). `pkg/` and `std/` are read-only vendored Blood packages.

## Build & Test Rules (Always Use Isolated Lanes)

Never run `blood` directly against the live workspace root — always go through `tools/hb.ps1` (which isolates `.blood/ws/<lane>` and `.blood/db/<lane>` and throttles concurrent compiles):

```powershell
# Desktop app (lane MUST be `app`)
powershell -NoProfile -ExecutionPolicy Bypass -File tools\hb.ps1 -Lane app test app -k "<filter>" --engine native

# Feature module (lane name matches module name)
powershell -NoProfile -ExecutionPolicy Bypass -File tools\hb.ps1 -Lane <mod> check mods\<mod>
powershell -NoProfile -ExecutionPolicy Bypass -File tools\hb.ps1 -Lane <mod> test mods\<mod> --engine native

# Ledger & README link validation (Node only)
node docs/port-ledger.mjs --check --check-md
node docs/check-links.mjs
```

- **Headless by default:** Never open GUI windows or touch the real OS clipboard during automated tests. Desktop UI smoke scripts require explicit `$env:AORTA_UI_SMOKE_OPT_IN = '1'`.
- **Keep `docs/port-ledger.json` and `docs/PORT-LEDGER.md` in sync:** Edit `port-ledger.json`, regenerate with `node docs/port-ledger.mjs --write-md`, and verify with `--check --check-md`.
- **File safety:** Keep all edits focused, preserve UTF-8/CRLF handling, and avoid redundant full-document clones in draw/input/idle paths.
