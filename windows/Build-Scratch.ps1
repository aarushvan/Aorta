# Build the standalone Windows scratch editor without changing the portable CLI.
[CmdletBinding()]
param([string]$Blood = 'blood.exe')
$ErrorActionPreference='Stop'
$root = Split-Path $PSScriptRoot
$stage = Join-Path $root '.blood/scratch-window'
$null = New-Item -ItemType Directory -Force "$stage/core"
Copy-Item "$root/core/wide.blood","$root/core/controltext.blood","$root/core/save.blood","$root/core/disk.blood","$PSScriptRoot/dialog.blood","$PSScriptRoot/desktop.blood" "$stage/core"
$symbols = Select-String -Path "$stage/core/desktop.blood","$stage/core/dialog.blood" -Pattern '= "([A-Za-z0-9_]+)";' | ForEach-Object { '"' + $_.Matches[0].Groups[1].Value + '"' }
@"
Package {
    name: "aorta"
    version: "0.1.0"
    src: "core"
    ffi: Ffi { symbols: [$(($symbols | Sort-Object -Unique) -join ', ')] }
    entry: "aorta.main"
}
"@ | Set-Content "$stage/package.blood" -Encoding ascii
$compiler = (Get-Command $Blood).Source
Push-Location $stage
try {
    & $compiler build aorta.main --db "$stage/store" --dev -o "$root/.blood/Aorta-Scratch.exe"
    if ($LASTEXITCODE) { throw "Window build failed ($LASTEXITCODE)" }
} finally { Pop-Location }
