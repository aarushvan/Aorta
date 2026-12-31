# Display language packs

Aorta can read a local translation file for the Welcome page and the menu captions it builds in the frame: the top-level title bar menus, the editor context menu, the Run and Debug view menu, the title bar layout toggles, and the activity gear menu. Other interface text (settings, the Command Palette, dialogs and editor messages) currently stays in English. Packs are UTF-8 JSON objects, with one short string per label. Missing or invalid entries use English; unknown keys are ignored by Aorta and reported by the checker so typos do not hide.

```json
{
  "subtitle": "Un editor de código rápido y ligero",
  "start": "Inicio",
  "newFile": "Nuevo archivo…",
  "openFile": "Abrir archivo…",
  "openFolder": "Abrir carpeta…",
  "gitClone": "Clonar repositorio Git…",
  "recent": "Recientes",
  "walkthroughs": "Guías",
  "showOnStartup": "Mostrar la página de bienvenida al iniciar",
  "menu.file": "Archivo",
  "menu.edit": "Editar",
  "menu.help": "Ayuda",
  "menu.commandPalette": "Paleta de comandos…",
  "menu.cut": "Cortar",
  "menu.panel": "Panel lateral",
  "menu.settings": "Configuración"
}
```

## Supported keys

Each key is optional. A pack may contain any subset of these 38 keys; omitted or invalid labels fall back to English individually.

| Group | Keys |
| --- | --- |
| Welcome page (9) | `subtitle`, `start`, `newFile`, `openFile`, `openFolder`, `gitClone`, `recent`, `walkthroughs`, `showOnStartup` |
| Title bar top-level menus (8) | `menu.file`, `menu.edit`, `menu.selection`, `menu.view`, `menu.go`, `menu.run`, `menu.terminal`, `menu.help` |
| Frame and context menus (21) | `menu.startDebugging`, `menu.openConfigurations`, `menu.addConfiguration`, `menu.removeAllBreakpoints`, `menu.cut`, `menu.copy`, `menu.paste`, `menu.selectAll`, `menu.find`, `menu.replace`, `menu.commandPalette`, `menu.closeEditor`, `menu.selectForCompare`, `menu.compareWithSelected`, `menu.compareWithSaved`, `menu.primarySideBar`, `menu.panel`, `menu.fullScreen`, `menu.settings`, `menu.keyboardShortcuts`, `menu.colorTheme` |

## Using a pack

Save the pack outside the workspace and launch Aorta with `AORTA_LANGUAGE_PACK` set to its full path. On macOS or Linux, set it for the process in your shell.

```sh
AORTA_LANGUAGE_PACK="/path/to/es.json" /path/to/aorta
```

In Windows PowerShell, set it before running Aorta.

```powershell
$env:AORTA_LANGUAGE_PACK = 'C:\path\to\es.json'
& 'C:\path\to\Aorta.exe'
```

Remove the environment variable and restart to restore English. When the variable is unset or empty, the default English launch reads no pack file and parses nothing. Aorta reads the selected file once and caps it at 16 KiB; packs contain display text only.

## Checking a pack

`tools/check-display-pack.mjs` validates packs offline against the same 38-key contract and reports English fallbacks and coverage.

```sh
node tools/check-display-pack.mjs es.json
```
