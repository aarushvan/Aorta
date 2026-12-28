#requires -Version 5.1
<#
audit-imports.ps1 - Windows runtime self-containment audit for Aorta.exe.

Parses the PE32/PE32+ import and delay-import tables directly from the file bytes. It does not
need dumpbin, the Windows SDK, llvm-readobj, or any external module, so it runs in stock
Windows PowerShell 5.1 and PowerShell 7 on any machine.

Every imported DLL is listed and classified:
  * PASS - a Windows API set (api-ms-win-*.dll, ext-ms-win-*.dll; this includes the Universal
           CRT api-ms-win-crt-* sets, which resolve to ucrtbase.dll on Windows 10/11), or
  * PASS - an inbox Windows OS DLL on Windows 10/11 (kernel32.dll, user32.dll, ucrtbase.dll,
           d3d12.dll, dxgi.dll, ... see $script:SystemDlls), or
  * FAIL - anything else: VCRUNTIME140*.dll, MSVCP140*.dll, msvcr*.dll, libgcc_s_*.dll,
           libstdc++-6.dll, libwinpthread-1.dll, unknown DLLs, or path-qualified DLL names.

The script exits non-zero when any import is not a Windows system DLL, when no import table is
found, or when another DLL file sits beside Aorta.exe (app-local DLLs are not part of the
audited, self-contained layout).

Usage:
  powershell -NoProfile -ExecutionPolicy Bypass -File windows\audit-imports.ps1
  powershell -NoProfile -ExecutionPolicy Bypass -File windows\audit-imports.ps1 -Path dist\Aorta-0.1.0-windows-x64.zip
  powershell -NoProfile -ExecutionPolicy Bypass -File windows\audit-imports.ps1 -Path C:\path\Aorta.exe -Details

-Path accepts Aorta.exe, a folder containing Aorta.exe (or Aorta\Aorta.exe), or the portable
Aorta-*-windows-x64.zip. With no -Path the script uses dist\windows-x64\Aorta.exe, then the
newest dist\Aorta-*-windows-x64.zip. A ZIP is extracted to a temporary folder that is removed
afterwards; use -ExtractTo DIR to choose the folder and -KeepExtracted to keep it.

Exit codes: 0 = pass, 1 = audit failure, 2 = usage or PE parse error.
#>
[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [string]$Path = '',
    [string]$ExtractTo = '',
    [switch]$Details,
    [switch]$KeepExtracted
)

$ErrorActionPreference = 'Stop'

# Inbox Windows 10/11 system DLLs (System32 / System32\downlevel). Deliberately does NOT include
# VCRUNTIME140*.dll, MSVCP140*.dll, msvcr*.dll, concrt*.dll or other redistributable DLLs.
$script:SystemDlls = @(
    'advapi32.dll', 'bcrypt.dll', 'bcryptprimitives.dll', 'cabinet.dll', 'cfgmgr32.dll',
    'combase.dll', 'comctl32.dll', 'comdlg32.dll', 'crypt32.dll', 'd2d1.dll', 'd3d11.dll',
    'd3d12.dll', 'd3d9.dll', 'dcomp.dll', 'dnsapi.dll', 'dwmapi.dll', 'dwrite.dll', 'dxgi.dll',
    'gdi32.dll', 'gdi32full.dll', 'imm32.dll', 'iphlpapi.dll', 'kernel32.dll', 'kernelbase.dll',
    'mpr.dll', 'msvcrt.dll', 'netapi32.dll', 'ncrypt.dll', 'ntdll.dll', 'ole32.dll', 'oleacc.dll',
    'oleaut32.dll', 'opengl32.dll', 'powrprof.dll', 'propsys.dll', 'psapi.dll', 'rpcrt4.dll',
    'secur32.dll', 'sechost.dll', 'setupapi.dll', 'shcore.dll', 'shell32.dll', 'shlwapi.dll',
    'sspicli.dll', 'ucrtbase.dll', 'uiautomationcore.dll', 'user32.dll', 'userenv.dll',
    'usp10.dll', 'uxtheme.dll', 'version.dll', 'winhttp.dll', 'wininet.dll', 'winmm.dll',
    'winspool.drv', 'wintrust.dll', 'wldap32.dll', 'ws2_32.dll', 'wsock32.dll', 'wtsapi32.dll'
)

$script:OwnedTemp = $null

function Remove-OwnedTemp {
    if ($script:OwnedTemp -and (Test-Path -LiteralPath $script:OwnedTemp)) {
        Remove-Item -LiteralPath $script:OwnedTemp -Recurse -Force -ErrorAction SilentlyContinue
    }
    $script:OwnedTemp = $null
}

function Stop-WithUsageError {
    param([string]$Message)
    [Console]::Error.WriteLine("audit-imports: error: $Message")
    exit 2
}

function Write-Line {
    param([string]$Text = '')
    Write-Output $Text
}

# ---------------------------------------------------------------------------------------------
# Pure PowerShell PE import-table parser
# ---------------------------------------------------------------------------------------------

function Read-U16 {
    param([byte[]]$Bytes, [int]$Offset)
    if ($Offset -lt 0 -or ($Offset + 2) -gt $Bytes.Length) {
        throw ("PE read out of range at 0x{0:X}" -f $Offset)
    }
    return [BitConverter]::ToUInt16($Bytes, $Offset)
}

function Read-U32 {
    param([byte[]]$Bytes, [int]$Offset)
    if ($Offset -lt 0 -or ($Offset + 4) -gt $Bytes.Length) {
        throw ("PE read out of range at 0x{0:X}" -f $Offset)
    }
    return [long][BitConverter]::ToUInt32($Bytes, $Offset)
}

function Read-AsciiZ {
    param([byte[]]$Bytes, [int]$Offset)
    if ($Offset -lt 0 -or $Offset -ge $Bytes.Length) {
        throw ("PE string offset 0x{0:X} is outside the file" -f $Offset)
    }
    $end = $Offset
    while ($end -lt $Bytes.Length -and $Bytes[$end] -ne 0) {
        $end++
        if (($end - $Offset) -gt 512) { throw 'unterminated PE import string' }
    }
    return [Text.Encoding]::ASCII.GetString($Bytes, $Offset, $end - $Offset)
}

function Get-PeImports {
    param([Parameter(Mandatory = $true)][string]$ExePath)

    $bytes = [IO.File]::ReadAllBytes($ExePath)
    if ($bytes.Length -lt 0x40) { throw 'file is too small to be a PE executable' }
    if ([BitConverter]::ToUInt16($bytes, 0) -ne 0x5A4D) { throw 'missing MZ signature' }
    $peOffset = [int][BitConverter]::ToInt32($bytes, 0x3C)
    if ($peOffset -lt 0x40 -or ($peOffset + 24) -gt $bytes.Length) {
        throw ("invalid PE header offset 0x{0:X}" -f $peOffset)
    }
    if ([BitConverter]::ToUInt32($bytes, $peOffset) -ne 0x00004550) { throw 'missing PE signature' }

    $machine = Read-U16 $bytes ($peOffset + 4)
    $numberOfSections = Read-U16 $bytes ($peOffset + 6)
    $sizeOfOptionalHeader = Read-U16 $bytes ($peOffset + 20)
    $optionalOffset = $peOffset + 24
    $magic = Read-U16 $bytes $optionalOffset

    $pe32Plus = $false
    $dataDirOffset = 0
    $thunkSize = 4
    $ordinalFlag = [UInt64]0
    if ($magic -eq 0x20B) {
        $pe32Plus = $true
        $dataDirOffset = $optionalOffset + 112
        $thunkSize = 8
        $ordinalFlag = ([UInt64]1 -shl 63)
    } elseif ($magic -eq 0x10B) {
        $pe32Plus = $false
        $dataDirOffset = $optionalOffset + 96
        $thunkSize = 4
        $ordinalFlag = ([UInt64]1 -shl 31)
    } else {
        throw ("unsupported PE optional-header magic 0x{0:X}" -f $magic)
    }
    if (($dataDirOffset + 16 * 8) -gt $bytes.Length) { throw 'truncated PE optional header' }

    $subsystem = Read-U16 $bytes ($optionalOffset + 68)
    $importEntry = $dataDirOffset + 1 * 8
    $importRva = Read-U32 $bytes $importEntry
    $importSize = Read-U32 $bytes ($importEntry + 4)
    $delayEntry = $dataDirOffset + 13 * 8
    $delayRva = Read-U32 $bytes $delayEntry
    $delaySize = Read-U32 $bytes ($delayEntry + 4)

    $sectionTable = $optionalOffset + $sizeOfOptionalHeader
    if ($numberOfSections -le 0 -or ($sectionTable + $numberOfSections * 40) -gt $bytes.Length) {
        throw 'invalid or truncated PE section table'
    }
    $sections = @()
    for ($i = 0; $i -lt $numberOfSections; $i++) {
        $o = $sectionTable + $i * 40
        $nameBytes = New-Object 'byte[]' 8
        [Array]::Copy($bytes, $o, $nameBytes, 0, 8)
        $name = [Text.Encoding]::ASCII.GetString($nameBytes).TrimEnd([char]0)
        $sections += [pscustomobject]@{
            Name           = $name
            VirtualAddress = [long](Read-U32 $bytes ($o + 12))
            VirtualSize    = [long](Read-U32 $bytes ($o + 8))
            RawPointer     = [long](Read-U32 $bytes ($o + 20))
            RawSize        = [long](Read-U32 $bytes ($o + 16))
        }
    }

    function Convert-RvaToOffset {
        param([long]$Rva)
        foreach ($s in $sections) {
            $span = [Math]::Max($s.VirtualSize, $s.RawSize)
            if ($Rva -ge $s.VirtualAddress -and $Rva -lt ($s.VirtualAddress + $span)) {
                $off = $s.RawPointer + ($Rva - $s.VirtualAddress)
                if ($off -lt 0 -or $off -ge $bytes.Length) {
                    throw ("RVA 0x{0:X} maps outside the file" -f $Rva)
                }
                return [int]$off
            }
        }
        throw ("RVA 0x{0:X} is not inside any section" -f $Rva)
    }

    function Read-ImportThunks {
        param([long]$LookupRva, [string]$DllName)
        $names = New-Object System.Collections.Generic.List[string]
        if ($LookupRva -eq 0) { return $names.ToArray() }
        $tableOffset = Convert-RvaToOffset $LookupRva
        $index = 0
        while ($true) {
            if ($index -ge 65536) { throw "import thunk table for $DllName is unreasonably long" }
            $at = $tableOffset + $index * $thunkSize
            if (($at + $thunkSize) -gt $bytes.Length) {
                throw "import thunk table for $DllName runs past the end of the file"
            }
            [UInt64]$value = 0
            if ($pe32Plus) {
                $value = [BitConverter]::ToUInt64($bytes, $at)
            } else {
                $value = [UInt64][BitConverter]::ToUInt32($bytes, $at)
            }
            if ($value -eq 0) { break }
            if (($value -band $ordinalFlag) -ne 0) {
                $names.Add('#' + ($value -band [UInt64]0xFFFF).ToString())
            } else {
                [long]$nameRva = [long]($value -band [UInt64]0x7FFFFFFF)
                $nameOffset = Convert-RvaToOffset $nameRva
                if (($nameOffset + 2) -gt $bytes.Length) { throw 'import-by-name record is truncated' }
                $names.Add((Read-AsciiZ $bytes ($nameOffset + 2)))
            }
            $index++
        }
        return $names.ToArray()
    }

    $imports = New-Object System.Collections.Generic.List[object]

    if ($importRva -ne 0) {
        $descOffset = Convert-RvaToOffset $importRva
        for ($i = 0; $i -lt 4096; $i++) {
            $o = $descOffset + $i * 20
            if (($o + 20) -gt $bytes.Length) { throw 'truncated PE import directory' }
            $iltRva = Read-U32 $bytes $o
            $timeStamp = Read-U32 $bytes ($o + 4)
            $forwarderChain = Read-U32 $bytes ($o + 8)
            $nameRva = Read-U32 $bytes ($o + 12)
            $iatRva = Read-U32 $bytes ($o + 16)
            if ($iltRva -eq 0 -and $timeStamp -eq 0 -and $forwarderChain -eq 0 -and $nameRva -eq 0 -and $iatRva -eq 0) {
                break
            }
            if ($nameRva -eq 0) { throw "import descriptor $i has no DLL name" }
            $dll = Read-AsciiZ $bytes (Convert-RvaToOffset $nameRva)
            $lookupRva = $iltRva
            if ($lookupRva -eq 0) { $lookupRva = $iatRva }
            $symbols = @(Read-ImportThunks $lookupRva $dll)
            $imports.Add([pscustomobject]@{ Kind = 'Import'; Dll = $dll; Symbols = $symbols })
        }
    }

    if ($delayRva -ne 0) {
        $delayOffset = Convert-RvaToOffset $delayRva
        for ($i = 0; $i -lt 4096; $i++) {
            $o = $delayOffset + $i * 32
            if (($o + 32) -gt $bytes.Length) { throw 'truncated PE delay-import directory' }
            $attributes = Read-U32 $bytes $o
            $nameRva = Read-U32 $bytes ($o + 4)
            $iatRva = Read-U32 $bytes ($o + 12)
            $intRva = Read-U32 $bytes ($o + 16)
            if ($nameRva -eq 0) { break }
            # Bit 0 (dlattrRva) means the address fields are RVAs. Legacy VA-based descriptors
            # (pre-VC7) are not produced by modern toolchains and are skipped.
            if (($attributes -band 1) -eq 0) { continue }
            $dll = Read-AsciiZ $bytes (Convert-RvaToOffset ([long]$nameRva))
            $lookupRva = $intRva
            if ($lookupRva -eq 0) { $lookupRva = $iatRva }
            $symbols = @()
            if ($lookupRva -ne 0) { $symbols = @(Read-ImportThunks $lookupRva $dll) }
            $imports.Add([pscustomobject]@{ Kind = 'DelayImport'; Dll = $dll; Symbols = $symbols })
        }
    }

    return [pscustomobject]@{
        Machine       = $machine
        Pe32Plus      = $pe32Plus
        Subsystem     = $subsystem
        ImportRva     = $importRva
        ImportSize    = $importSize
        DelayRva      = $delayRva
        DelaySize     = $delaySize
        Imports       = $imports.ToArray()
    }
}

function Get-MachineName {
    param([int]$Machine)
    switch ($Machine) {
        0x8664 { return 'x64 (AMD64)' }
        0xAA64 { return 'ARM64' }
        0x014C { return 'x86 (32-bit)' }
        default { return ("unknown 0x{0:X4}" -f $Machine) }
    }
}

function Get-SubsystemName {
    param([int]$Subsystem)
    switch ($Subsystem) {
        2 { return 'Windows GUI (2)' }
        3 { return 'Windows console (3)' }
        default { return ("other ({0})" -f $Subsystem) }
    }
}

function Test-SystemDll {
    # Returns a classification string for a Windows system DLL, or $null for anything else.
    param([string]$Name)
    $lower = $Name.Trim().ToLowerInvariant()
    if ($lower -match '^(api-ms-win|ext-ms-win)-[a-z0-9-]+\.dll$') {
        return 'Windows API set / Universal CRT'
    }
    if ($lower -match '[\\/:]') { return $null }
    if ($script:SystemDlls -contains $lower) { return 'Windows inbox DLL' }
    return $null
}

# ---------------------------------------------------------------------------------------------
# Resolve input (EXE, folder, or portable ZIP)
# ---------------------------------------------------------------------------------------------

$repoRoot = Split-Path -Parent $PSScriptRoot
$zipPath = $null
$zipMembers = @()
$sourcePath = $Path

if (-not $sourcePath) {
    $defaultExe = Join-Path $repoRoot 'dist\windows-x64\Aorta.exe'
    if (Test-Path -LiteralPath $defaultExe -PathType Leaf) {
        $sourcePath = $defaultExe
    } else {
        $distDir = Join-Path $repoRoot 'dist'
        $zips = @()
        if (Test-Path -LiteralPath $distDir -PathType Container) {
            $zips = @(Get-ChildItem -LiteralPath $distDir -Filter 'Aorta-*-windows-x64.zip' -File -ErrorAction SilentlyContinue | Sort-Object Name -Descending)
        }
        if ($zips.Count -gt 0) {
            $sourcePath = $zips[0].FullName
        } else {
            Stop-WithUsageError "no dist\windows-x64\Aorta.exe or dist\Aorta-*-windows-x64.zip found under '$repoRoot'; pass -Path <Aorta.exe|folder|zip>"
        }
    }
}

if (-not (Test-Path -LiteralPath $sourcePath)) {
    Stop-WithUsageError "path not found: $sourcePath"
}
$sourcePath = (Resolve-Path -LiteralPath $sourcePath).ProviderPath

$exePath = $null
if (Test-Path -LiteralPath $sourcePath -PathType Container) {
    $candidate = Join-Path $sourcePath 'Aorta.exe'
    if (-not (Test-Path -LiteralPath $candidate -PathType Leaf)) {
        $candidate = Join-Path $sourcePath 'Aorta\Aorta.exe'
    }
    if (-not (Test-Path -LiteralPath $candidate -PathType Leaf)) {
        Stop-WithUsageError "no Aorta.exe found in '$sourcePath'"
    }
    $exePath = (Resolve-Path -LiteralPath $candidate).ProviderPath
} elseif ([IO.Path]::GetExtension($sourcePath).ToLowerInvariant() -eq '.zip') {
    $zipPath = $sourcePath
    if ($ExtractTo) {
        $dest = $ExtractTo
        if (-not [IO.Path]::IsPathRooted($dest)) {
            $dest = Join-Path (Get-Location).Path $dest
        }
    } else {
        $dest = Join-Path ([IO.Path]::GetTempPath()) ('aorta-import-audit-' + [Guid]::NewGuid().ToString('N'))
        $script:OwnedTemp = $dest
    }
    New-Item -ItemType Directory -Force -Path $dest | Out-Null
    try {
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $archive = [IO.Compression.ZipFile]::OpenRead($zipPath)
        try {
            $zipMembers = @($archive.Entries | ForEach-Object { $_.FullName })
        } finally {
            $archive.Dispose()
        }
        if (Get-Command Expand-Archive -ErrorAction SilentlyContinue) {
            Expand-Archive -LiteralPath $zipPath -DestinationPath $dest -Force
        } else {
            [IO.Compression.ZipFile]::ExtractToDirectory($zipPath, $dest)
        }
    } catch {
        Remove-OwnedTemp
        Stop-WithUsageError ("could not extract '{0}': {1}" -f $zipPath, $_.Exception.Message)
    }
    $candidate = Join-Path $dest 'Aorta\Aorta.exe'
    if (-not (Test-Path -LiteralPath $candidate -PathType Leaf)) {
        $candidate = Join-Path $dest 'Aorta.exe'
    }
    if (-not (Test-Path -LiteralPath $candidate -PathType Leaf)) {
        Remove-OwnedTemp
        Stop-WithUsageError "the archive '$zipPath' does not contain Aorta\Aorta.exe or Aorta.exe"
    }
    $exePath = (Resolve-Path -LiteralPath $candidate).ProviderPath
} else {
    $exePath = $sourcePath
}

try {
    $pe = Get-PeImports -ExePath $exePath
} catch {
    Remove-OwnedTemp
    Stop-WithUsageError ("could not parse '{0}' as a PE executable: {1}" -f $exePath, $_.Exception.Message)
}

# ---------------------------------------------------------------------------------------------
# Audit and report
# ---------------------------------------------------------------------------------------------

$failures = New-Object System.Collections.Generic.List[string]
$warnings = New-Object System.Collections.Generic.List[string]
$exeItem = Get-Item -LiteralPath $exePath
$exeSha = (Get-FileHash -LiteralPath $exePath -Algorithm SHA256).Hash.ToLowerInvariant()
$imports = @($pe.Imports)

Write-Line '== Aorta PE import self-containment audit =='
Write-Line ("Executable:   {0}" -f $exePath)
Write-Line ("Size / hash:  {0:N0} bytes  sha256={1}" -f $exeItem.Length, $exeSha)
$peKind = 'PE32'
if ($pe.Pe32Plus) { $peKind = 'PE32+' }
Write-Line ("Format:       {0}, {1}, subsystem={2}" -f $peKind, (Get-MachineName $pe.Machine), (Get-SubsystemName $pe.Subsystem))
if ($zipPath) {
    $zipDlls = @($zipMembers | Where-Object { $_ -match '\.dll$' })
    Write-Line ("Source ZIP:   {0} ({1} entries, {2} DLL member(s))" -f $zipPath, $zipMembers.Count, $zipDlls.Count)
    if ($zipDlls.Count -gt 0) {
        Write-Line ("Archive DLLs: {0}" -f ($zipDlls -join ', '))
        $warnings.Add("archive bundles DLL members: $($zipDlls -join ', ')")
    } else {
        Write-Line 'Archive DLLs: none'
    }
}
if ($pe.ImportRva -ne 0) {
    Write-Line ("Import dir:   RVA 0x{0:X} ({1} bytes)" -f $pe.ImportRva, $pe.ImportSize)
} else {
    Write-Line 'Import dir:   none'
}
if ($pe.DelayRva -ne 0) {
    Write-Line ("Delay dir:    RVA 0x{0:X} ({1} bytes)" -f $pe.DelayRva, $pe.DelaySize)
} else {
    Write-Line 'Delay dir:    none'
}

# DLL files sitting beside the executable. A self-contained Aorta.exe needs none; any non-system
# DLL here is reported as an audit failure.
$exeDir = Split-Path -Parent $exePath
$sideDlls = @(Get-ChildItem -LiteralPath $exeDir -Filter '*.dll' -File -ErrorAction SilentlyContinue | Sort-Object Name)
if ($sideDlls.Count -gt 0) {
    Write-Line ("Side DLLs:    {0}" -f (($sideDlls | ForEach-Object { $_.Name }) -join ', '))
    foreach ($dll in $sideDlls) {
        if (-not (Test-SystemDll $dll.Name)) {
            $failures.Add("app-local DLL beside Aorta.exe: $($dll.Name)")
        } else {
            $warnings.Add("system-named DLL beside Aorta.exe: $($dll.Name)")
        }
    }
} else {
    Write-Line 'Side DLLs:    none'
}

Write-Line ''
if ($imports.Count -eq 0) {
    $failures.Add('PE has no imported DLLs (missing or empty import table)')
    Write-Line 'Imports:      none'
} else {
    Write-Line ("Imports ({0} DLL entry/entries):" -f $imports.Count)
    $totalSymbols = 0
    foreach ($imp in $imports) {
        $symbols = @($imp.Symbols)
        $totalSymbols += $symbols.Count
        $reason = Test-SystemDll $imp.Dll
        $prefix = ''
        if ($imp.Kind -eq 'DelayImport') { $prefix = 'delay ' }
        if ($reason) {
            Write-Line ("  PASS  {0}{1} ({2} symbols) - {3}" -f $prefix, $imp.Dll, $symbols.Count, $reason)
        } else {
            Write-Line ("  FAIL  {0}{1} ({2} symbols) - not a Windows system DLL" -f $prefix, $imp.Dll, $symbols.Count)
            $failures.Add("non-Windows-system import: $($imp.Dll)")
        }
        if ($Details) {
            Write-Line ("          {0}" -f ($symbols -join ', '))
        }
    }
    Write-Line ''
    Write-Line ("Symbols:      {0} imported function(s)/ordinal(s) across {1} DLL entry/entries" -f $totalSymbols, $imports.Count)
}

foreach ($w in $warnings) {
    Write-Line ("note: {0}" -f $w)
}

Remove-OwnedTemp

Write-Line ''
if ($failures.Count -gt 0) {
    Write-Line ("Summary: {0} problem(s)" -f $failures.Count)
    foreach ($f in $failures) {
        Write-Line ("  - {0}" -f $f)
    }
    Write-Line 'FAIL: Aorta.exe depends on runtime components outside the Windows system directories.'
    exit 1
}

Write-Line 'Summary: 0 problems'
Write-Line 'PASS: every imported DLL is a Windows system component; no runtime DLLs need to be bundled.'
exit 0
