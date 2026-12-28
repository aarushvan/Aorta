# aorta.extview

The Extensions side bar and extension details page: local installed extensions only, no marketplace
network code and no extension code execution. Translated from VS Code 1.151.0
`contrib/extensions/browser` (`extensionsViewlet`, `extensionsViews`, `extensionEditor`,
`media/extensions.css`) with the Extensions reference pictures in `.blood/reference/vscode`.

## What works

- `State.reload(root)` scans `root` with `aorta.extensions.scan`, reads each `package.json` and
  builds `Entry` rows: icon letter, display name, publisher, version, description and the
  contributed features (`themes`, `iconThemes`, `grammars`, `snippets`, `languages`).
- Honest support classification: data-only extensions with supported contributions show
  `Works in Aorta`. Any manifest with `main`, `browser`, `activationEvents` or a contribution kind
  that needs code (commands, views, configuration, ...) is marked `NotSupported` and its note says
  `not supported yet: it needs code to run`. The details page repeats that warning.
- Search filters the installed list by display name, publisher, name, description and id.
- `State.open(id)` loads the README (bounded 64 KiB) and Features; the details page shows the icon,
  name, publisher, version, description, Enable/Disable, Uninstall, README and Features.
- Enable/disable is stored in `<root>/.extview-disabled` and survives reload/restart.
- Uninstall removes the extension folder with `std.sys.Fs.remove_tree`.
- `install_vsix` safely unpacks a VSIX:
  - only entries under `extension/` are written; `..`, `.`, empty segments, absolute paths,
    backslashes, `:` and NUL are rejected;
  - encrypted entries, unknown compression methods, entries over 4 MB, more than 2000 entries,
    total expansion over 32 MB and VSIX files over 32 MB are rejected;
  - stored and raw-deflate entries are supported (`std.compress.deflate.inflate_raw`);
  - files are extracted into `.extview-installing`, the manifest is parsed with
    `aorta.extensions.parse`, then the folder is renamed to `<root>/<id>-<version>`;
  - nothing from the VSIX is executed.
- `sidebar(...)` and `details(...)` draw the VS Code-style view with `ui.View`; app wiring lives in
  `app/extview_hook.blood` with small hooks in `app/state.blood`, `app/view.blood` and
  `app/main.blood`.

## Tests

```
powershell -NoProfile -ExecutionPolicy Bypass -File tools\hb.ps1 -Lane extview -Mods extensions test mods/extview --engine native
```

Three tests cover support classification, installed list/filter/README/Features/disable
persistence, and VSIX unpack plus traversal rejection.

## Known gaps

- No marketplace/OpenVSX search, recommendations, ratings, updates, dependencies or extension host.
- Extension icons use a coloured letter tile because manifest icon files are not loaded yet.
- VSIX CRCs are not verified (size/path limits and deflate validity are); symlink entries are
  skipped as non-files by treating them as plain data files, never followed or created as links.
- README markdown is rendered as wrapped plain text with heading emphasis, not full markdown.
