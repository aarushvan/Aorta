#requires -Version 5.1
<#
.SYNOPSIS
Runtime smoke test for a Windows ARM64 Aorta test executable.

.DESCRIPTION
Checks that the runner and executable are ARM64, that the PE imports are only
Windows system dependencies and exist on the runner, then runs --version and
--doctor with a timeout and checks their output. Prints the import list and
both outputs for the workflow log. Writes captured output under -LogDirectory.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Exe,
    [string]$ExpectedVersion = '0.1.2',
    [string]$LogDirectory = (Join-Path $env:RUNNER_TEMP 'arm64-smoke-logs')
)
$ErrorActionPreference = 'Stop'

function Get-PeReport {
    param([Parameter(Mandatory)][string]$Path)
    $bytes = [IO.File]::ReadAllBytes($Path)
    if ($bytes.Length -lt 0x40 -or $bytes[0] -ne 0x4D -or $bytes[1] -ne 0x5A) {
        throw "Not a PE file (missing MZ header): $Path"
    }
    $pe = [BitConverter]::ToInt32($bytes, 0x3C)
    if ($pe -lt 0 -or $pe + 24 -gt $bytes.Length) { throw 'PE header offset is outside the file.' }
    if ($bytes[$pe] -ne 0x50 -or $bytes[$pe + 1] -ne 0x45 -or $bytes[$pe + 2] -ne 0 -or $bytes[$pe + 3] -ne 0) {
        throw 'Not a PE file (missing PE signature).'
    }
    $machine = [BitConverter]::ToUInt16($bytes, $pe + 4)
    $sections = [BitConverter]::ToUInt16($bytes, $pe + 6)
    $optionalSize = [BitConverter]::ToUInt16($bytes, $pe + 20)
    $optional = $pe + 24
    if ($optional + $optionalSize -gt $bytes.Length -or $optionalSize -lt 128) { throw 'PE optional header is invalid.' }
    $magic = [BitConverter]::ToUInt16($bytes, $optional)
    $sectionTable = $optional + $optionalSize
    if ($sectionTable + 40 * $sections -gt $bytes.Length) { throw 'PE section table is invalid.' }

    function Convert-RvaToOffset([uint32]$Rva) {
        for ($i = 0; $i -lt $sections; $i++) {
            $s = $sectionTable + 40 * $i
            $virtualSize = [BitConverter]::ToUInt32($bytes, $s + 8)
            $virtualAddress = [BitConverter]::ToUInt32($bytes, $s + 12)
            $rawSize = [BitConverter]::ToUInt32($bytes, $s + 16)
            $rawPointer = [BitConverter]::ToUInt32($bytes, $s + 20)
            $span = [Math]::Max($virtualSize, $rawSize)
            if ($Rva -ge $virtualAddress -and $Rva -lt ($virtualAddress + $span)) {
                $offset = [int64]$rawPointer + ([int64]$Rva - [int64]$virtualAddress)
                if ($offset -lt 0 -or $offset -ge $bytes.Length) { throw ("RVA 0x{0:X} maps outside the file." -f $Rva) }
                return [int]$offset
            }
        }
        throw ("RVA 0x{0:X} is not in any PE section." -f $Rva)
    }

    # PE32+ data directories start at optional header offset 112; the import
    # directory is entry 1 (RVA at +120, size at +124).
    if ($magic -ne 0x20B) { throw ("Expected a PE32+ executable, magic 0x{0:X}." -f $magic) }
    $importRva = [BitConverter]::ToUInt32($bytes, $optional + 120)
    $importSize = [BitConverter]::ToUInt32($bytes, $optional + 124)
    $names = New-Object 'System.Collections.Generic.List[string]'
    if ($importRva -ne 0 -and $importSize -ne 0) {
        $importOffset = Convert-RvaToOffset $importRva
        for ($i = 0; $i -lt 4096; $i++) {
            $d = $importOffset + 20 * $i
            if ($d + 20 -gt $bytes.Length) { throw 'PE import directory is truncated.' }
            $originalFirstThunk = [BitConverter]::ToUInt32($bytes, $d)
            $timestamp = [BitConverter]::ToUInt32($bytes, $d + 4)
            $forwarderChain = [BitConverter]::ToUInt32($bytes, $d + 8)
            $nameRva = [BitConverter]::ToUInt32($bytes, $d + 12)
            $firstThunk = [BitConverter]::ToUInt32($bytes, $d + 16)
            if ($originalFirstThunk -eq 0 -and $timestamp -eq 0 -and $forwarderChain -eq 0 -and $nameRva -eq 0 -and $firstThunk -eq 0) { break }
            if ($nameRva -eq 0) { throw 'PE import descriptor has no DLL name.' }
            $nameOffset = Convert-RvaToOffset $nameRva
            $builder = New-Object System.Text.StringBuilder
            for ($j = 0; $nameOffset + $j -lt $bytes.Length; $j++) {
                $b = $bytes[$nameOffset + $j]
                if ($b -eq 0) { break }
                [void]$builder.Append([char]$b)
            }
            if ($builder.Length -eq 0) { throw 'PE import descriptor has an empty DLL name.' }
            [void]$names.Add($builder.ToString())
        }
    }
    return [pscustomobject]@{
        Machine = $machine
        Magic = $magic
        Imports = [string[]]$names.ToArray()
    }
}

function Invoke-Captured {
    param(
        [Parameter(Mandatory)][string]$FilePath,
        [Parameter(Mandatory)][string]$Arguments,
        [Parameter(Mandatory)][string]$Name,
        [int]$TimeoutSeconds = 30
    )
    $stdoutPath = Join-Path $LogDirectory "$Name.stdout.txt"
    $stderrPath = Join-Path $LogDirectory "$Name.stderr.txt"
    Remove-Item -LiteralPath $stdoutPath, $stderrPath -Force -ErrorAction SilentlyContinue
    $proc = Start-Process -FilePath $FilePath -ArgumentList $Arguments -PassThru -NoNewWindow `
        -RedirectStandardOutput $stdoutPath -RedirectStandardError $stderrPath
    if (!$proc.WaitForExit($TimeoutSeconds * 1000)) {
        try { $proc.Kill() } catch { }
        throw "'$Arguments' did not exit within $TimeoutSeconds seconds."
    }
    $proc.WaitForExit()
    return [pscustomobject]@{
        ExitCode = $proc.ExitCode
        Stdout = if (Test-Path -LiteralPath $stdoutPath) { [IO.File]::ReadAllText($stdoutPath) } else { '' }
        Stderr = if (Test-Path -LiteralPath $stderrPath) { [IO.File]::ReadAllText($stderrPath) } else { '' }
    }
}

$exe = (Resolve-Path -LiteralPath $Exe).ProviderPath
New-Item -ItemType Directory -Force $LogDirectory | Out-Null

$runnerArch = "$env:PROCESSOR_ARCHITECTURE".Trim().ToUpperInvariant()
if ($runnerArch -ne 'ARM64') { throw "Smoke must run on a native ARM64 Windows runner; PROCESSOR_ARCHITECTURE is '$runnerArch'." }
Write-Host "Runner architecture: $runnerArch"

$pe = Get-PeReport $exe
if ($pe.Machine -ne 0xAA64) { throw ("Executable machine is 0x{0:X4}, expected 0xAA64 (ARM64)." -f $pe.Machine) }
if ($pe.Magic -ne 0x20B) { throw ("Executable optional header magic is 0x{0:X}, expected 0x20B (PE32+)." -f $pe.Magic) }
Write-Host 'Executable format: PE32+ / ARM64 (machine 0xAA64)'

$imports = @($pe.Imports | ForEach-Object { $_.ToLowerInvariant() } | Sort-Object -Unique)
if ($imports.Count -eq 0) { throw 'Executable has no PE import table.' }
Write-Host 'Imported DLLs:'
foreach ($dll in $imports) { Write-Host "  $dll" }

# Every non-API-set import must be a known Windows system DLL and be present in
# System32 on this ARM64 runner. Anything else (for example libgcc, libwinpthread
# or a private runtime DLL) would be an unpackaged dependency.
$allowedSystemDlls = @(
    'advapi32.dll', 'bcrypt.dll', 'cfgmgr32.dll', 'combase.dll', 'comctl32.dll', 'comdlg32.dll',
    'crypt32.dll', 'd3d12.dll', 'dcomp.dll', 'dwmapi.dll', 'dwrite.dll', 'dxgi.dll', 'gdi32.dll',
    'gdiplus.dll', 'imm32.dll', 'kernel32.dll', 'kernelbase.dll', 'msimg32.dll', 'msvcrt.dll',
    'ntdll.dll', 'ole32.dll', 'oleaut32.dll', 'propsys.dll', 'rpcrt4.dll', 'sechost.dll',
    'setupapi.dll', 'shell32.dll', 'shcore.dll', 'shlwapi.dll', 'ucrtbase.dll', 'user32.dll',
    'userenv.dll', 'uxtheme.dll', 'version.dll', 'winmm.dll', 'wintrust.dll', 'ws2_32.dll'
)
$requiredImports = @(
    'kernel32.dll', 'user32.dll', 'shell32.dll', 'ole32.dll', 'd3d12.dll', 'dxgi.dll',
    'bcrypt.dll', 'ws2_32.dll', 'api-ms-win-crt-runtime-l1-1-0.dll'
)
foreach ($required in $requiredImports) {
    if ($imports -notcontains $required) { throw "Expected ARM64 Windows runtime import is missing: $required" }
}
$system32 = Join-Path $env:SystemRoot 'System32'
foreach ($dll in $imports) {
    if ($dll.StartsWith('api-ms-win-')) { continue } # Windows API set contracts are resolved by the loader.
    if ($allowedSystemDlls -notcontains $dll) { throw "Unexpected non-system dependency '$dll'." }
    if (!(Test-Path -LiteralPath (Join-Path $system32 $dll) -PathType Leaf)) {
        throw "Imported system DLL is missing from $system32 : $dll"
    }
}
Write-Host "Dependency check passed: $($imports.Count) Windows system DLLs, no private runtime DLLs."

$sha = (Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash.ToLowerInvariant()
$size = (Get-Item -LiteralPath $exe).Length
Write-Host "Executable: $exe"
Write-Host "Size: $size bytes"
Write-Host "SHA-256: $sha"

$version = Invoke-Captured -FilePath $exe -Arguments '--version' -Name 'version' -TimeoutSeconds 30
Write-Host "--- --version (exit $($version.ExitCode)) ---"
Write-Host $version.Stdout.TrimEnd()
if ($version.Stderr.Trim()) { Write-Host "stderr: $($version.Stderr.TrimEnd())" }
if ($version.ExitCode -ne 0) { throw "--version failed with exit code $($version.ExitCode)." }
$versionText = $version.Stdout.Trim()
if ($versionText -ne "Aorta $ExpectedVersion") { throw "--version printed '$versionText', expected 'Aorta $ExpectedVersion'." }

$doctor = Invoke-Captured -FilePath $exe -Arguments '--doctor' -Name 'doctor' -TimeoutSeconds 30
Write-Host "--- --doctor (exit $($doctor.ExitCode)) ---"
Write-Host $doctor.Stdout.TrimEnd()
if ($doctor.Stderr.Trim()) { Write-Host "stderr: $($doctor.Stderr.TrimEnd())" }
if ($doctor.ExitCode -ne 0) { throw "--doctor failed with exit code $($doctor.ExitCode)." }
$doc = $doctor.Stdout
$doctorChecks = @(
    "Aorta $ExpectedVersion",
    'Platform: Windows',
    'Architecture: arm64',
    'Renderer backend: D3D12',
    "Executable SHA-256: $sha",
    'Aorta.exe on PATH:',
    'Channel: stable',
    'Install type: standalone',
    'Data directory:',
    'User settings:'
)
foreach ($needle in $doctorChecks) {
    if (!$doc.Contains($needle)) { throw "--doctor output is missing expected text: $needle" }
}
if (!$doc.StartsWith("Aorta $ExpectedVersion")) { throw "--doctor did not start with 'Aorta $ExpectedVersion'." }

Write-Host "ARM64 runtime smoke passed: Aorta $ExpectedVersion"
