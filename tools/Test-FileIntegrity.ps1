<#
.SYNOPSIS
Opt-in, headless 20+ MiB load/edit/save/reload integrity check for Aorta.

.DESCRIPTION
Runs the dedicated native test module `mods\fileintegrity` through `tools\hb.ps1` in its own
isolated lane view (`.blood\ws\<Lane>`) and compiler database (`.blood\db\<Lane>`). No window,
clipboard, or app executable is started. Fixtures are generated under the system temp directory
and deleted by each test; production sources are never modified.

Each encoding case builds a deterministic 21+ MiB all-CRLF Unicode fixture (combining marks,
non-BMP emoji, CJK, interior U+FEFF), then drives:
  * current file layer: aorta.encoding decode/encode + aorta.disk_save_encoded reload, edit,
    durable save, stale-baseline Conflict refusal, and temp-file cleanup;
  * future text engine: aorta.rope.Rope and aorta.editorcore.TextModel load, edits, undo/redo,
    flatten, save through the file layer, and reload.
Encodings covered: UTF-8, UTF-8 with BOM, UTF-16 LE, UTF-16 BE.

Nothing else runs this module by default; it is not part of the app suite, Test-Modules (unless
named explicitly), or the Windows UI smoke lists.

.PARAMETER Filter
Optional Blood test name substring (`-k`), e.g. `UTF-16 LE` or `text engine` or `helpers`.

.PARAMETER Lane
Isolated hb.ps1 lane name. Default `fileintegrity`. Change it to keep separate workspace/db copies.

.PARAMETER ShowOutput
Forward `--show-output` to Blood (prints test stdout such as dbg diagnostics).

.EXAMPLE
powershell -NoProfile -ExecutionPolicy Bypass -File tools\Test-FileIntegrity.ps1

.EXAMPLE
powershell -NoProfile -ExecutionPolicy Bypass -File tools\Test-FileIntegrity.ps1 -Filter "helpers"

.EXAMPLE
powershell -NoProfile -ExecutionPolicy Bypass -File tools\Test-FileIntegrity.ps1 -Filter "text engine UTF-16 BE" -ShowOutput
#>
param(
    [string]$Filter = '',
    [string]$Lane = 'fileintegrity',
    [switch]$ShowOutput
)

$ErrorActionPreference = 'Stop'
if ($Lane -notmatch '^\w[\w-]*$') { throw 'Lane must match ^\w[\w-]*$.' }
$hb = Join-Path $PSScriptRoot 'hb.ps1'
if (!(Test-Path -LiteralPath $hb)) { throw "Build helper not found: $hb" }

$forward = @('-Lane', $Lane, 'test', 'mods/fileintegrity', '--engine', 'native')
if ($Filter) { $forward += @('-k', $Filter) }
if ($ShowOutput) { $forward += '--show-output' }

Write-Host ("Aorta file integrity (headless) | lane={0} | filter={1}" -f $Lane, $(if ($Filter) { $Filter } else { '<all>' }))
& powershell -NoProfile -ExecutionPolicy Bypass -File $hb @forward
exit $LASTEXITCODE
