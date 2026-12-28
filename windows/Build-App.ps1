#requires -Version 5.1
<#
Build-App.ps1 - Reproducible Windows desktop app build for Aorta.

Builds the Aorta desktop app in dev mode to .blood\aorta-app.exe via tools\hb.ps1.
Optionally runs windows\uitest\Smoke-Editor.ps1 after a successful build; -Smoke opens real
editor windows, so it requires AORTA_UI_SMOKE_OPT_IN=1 (see windows\SMOKE-TESTS.md). A plain
build without -Smoke never needs the opt-in.

Usage:
    powershell -NoProfile -ExecutionPolicy Bypass -File Aorta\windows\Build-App.ps1
    powershell -NoProfile -ExecutionPolicy Bypass -File Aorta\windows\Build-App.ps1 -Smoke
#>
[CmdletBinding()]
param(
    [switch]$Smoke
)

$ErrorActionPreference = 'Stop'

if ($Smoke) {
    . (Join-Path $PSScriptRoot 'uitest\Guard-DesktopUiSmoke.ps1')
    Assert-AortaUiSmokeOptIn
}

$root = Split-Path -Parent $PSScriptRoot
$tools = if ($env:AORTA_BLOOD_HOME) {
    $env:AORTA_BLOOD_HOME
} else {
    Join-Path (Split-Path -Parent $root) '.tools'
}
$bloodExe = Join-Path $tools 'bin\blood.exe'
if (-not (Test-Path -LiteralPath $bloodExe -PathType Leaf)) {
    throw "Blood compiler not found at '$bloodExe'. Set AORTA_BLOOD_HOME or install the toolchain at '$tools'."
}

$linkExe = Join-Path $root '.blood\toolchain\link.exe'
if (-not (Test-Path -LiteralPath $linkExe -PathType Leaf)) {
    throw "Blood linker not found at '$linkExe'. Run windows\toolchain\Bootstrap.ps1 first."
}

$hbScript = Join-Path $root 'tools\hb.ps1'
if (-not (Test-Path -LiteralPath $hbScript -PathType Leaf)) {
    throw "Build helper script not found at '$hbScript'."
}

$env:AORTA_BLOOD_HOME = $tools
$env:BLOOD_CC = $linkExe

$outRel = '.blood\aorta-app.exe'
$outExe = Join-Path $root $outRel

Write-Output "Building Aorta desktop app..."
Write-Output "  Repo root: $root"
Write-Output "  Blood:     $bloodExe"
Write-Output "  BLOOD_CC:  $linkExe"
Write-Output "  Output:    $outExe"

$buildOutput = @()
$buildExit = 1
Push-Location -LiteralPath $root
try {
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        & $hbScript -Lane app build aorta.app.main --dev -o $outRel 2>&1 | Tee-Object -Variable buildOutput
        $buildExit = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $prevEap
    }
} finally {
    Pop-Location
}

if ($buildExit -ne 0) {
    $details = ($buildOutput | ForEach-Object { "$_" }) -join [Environment]::NewLine
    if ([string]::IsNullOrWhiteSpace($details)) {
        throw "Aorta app build failed with exit code $buildExit (no compiler output captured)."
    }
    throw "Aorta app build failed with exit code $buildExit.`n$details"
}

if (-not (Test-Path -LiteralPath $outExe -PathType Leaf)) {
    throw "Build reported success, but expected executable was not found at '$outExe'."
}

# The toolchain links a console program, which opens a black window beside the editor when started
# from Explorer or a shortcut. Set the PE header's subsystem to Windows GUI (2). Child processes are
# unaffected: std.sys.Process adds CREATE_NO_WINDOW when the parent has no console.
$stream = [IO.File]::Open($outExe, 'Open', 'ReadWrite')
try {
    $reader = New-Object IO.BinaryReader($stream)
    $stream.Position = 0x3c
    $stream.Position = $reader.ReadInt32() + 24 + 68
    if ($reader.ReadInt16() -eq 3) {
        $stream.Position -= 2
        $stream.Write([byte[]](2, 0), 0, 2)
    }
} finally { $stream.Close() }

$item = Get-Item -LiteralPath $outExe
Write-Output ("Built: {0} ({1} bytes, {2})" -f $item.FullName, $item.Length, $item.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss zzz'))

if ($Smoke) {
    $smokeScript = Join-Path $PSScriptRoot 'uitest\Smoke-Editor.ps1'
    if (-not (Test-Path -LiteralPath $smokeScript -PathType Leaf)) {
        throw "Smoke test script not found at '$smokeScript'."
    }
    Write-Output "Running smoke tests: $smokeScript"
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $smokeScript -Exe $item.FullName
    if ($LASTEXITCODE -ne 0) {
        throw "Smoke tests failed with exit code $LASTEXITCODE."
    }
}
