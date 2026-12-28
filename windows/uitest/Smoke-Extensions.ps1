#requires -Version 5.1
<#
Smoke-Extensions.ps1 - repeatable smoke tests for the Aorta Extensions view.
Creates a tiny VSIX itself, unpacks it as the installed fixture, and exercises the local
Extensions side bar, search, details/README/Features, enable/disable/uninstall and the honest
"not supported yet" state for a code extension. No network code is involved.

Options: -Exe <path>, -Test <names>, -List, -Keep, -Verbose.
#>
[CmdletBinding()]
param(
    [string]$Exe,
    [string[]]$Test = @(),
    [switch]$List,
    [switch]$Keep
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'AortaUiDriver.ps1')
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

$script:AllCases = @('extensions-open', 'search-details', 'enable-disable-uninstall', 'unsupported-honest')
if ($List) { $script:AllCases | ForEach-Object { Write-Output $_ }; return }

Assert-AortaUiSmokeOptIn
if ([string]::IsNullOrWhiteSpace($Exe)) { $Exe = Join-Path $PSScriptRoot '..\..\.blood\aorta-app.exe' }
if (-not (Test-Path -LiteralPath $Exe -PathType Leaf)) { throw "Editor executable not found: $Exe. Build aorta-app.exe first or pass -Exe <path>." }
$script:Exe = (Resolve-Path -LiteralPath $Exe).Path
$selected = if ($Test.Count -gt 0) { $Test } else { $script:AllCases }
foreach ($name in $selected) {
    if ($script:AllCases -notcontains $name) { throw "Unknown test '$name'. Known: $($script:AllCases -join ', ')" }
}
$script:Utf8 = New-Object System.Text.UTF8Encoding($false)
$stamp = [Guid]::NewGuid().ToString('N').Substring(0, 12)
$script:Root = Join-Path ([IO.Path]::GetTempPath()) "aorta-uitest-extview-$stamp"
[void](New-Item -ItemType Directory -Force -Path $script:Root)
$script:SentinelPath = Join-Path $script:Root 'sentinel-not-opened.txt'
$script:SentinelText = "belongs to the user; must never be opened or rewritten`n"
[IO.File]::WriteAllText($script:SentinelPath, $script:SentinelText, $script:Utf8)

function Get-DiskText {
    param([Parameter(Mandatory)][string]$Path)
    return [IO.File]::ReadAllText($Path, $script:Utf8)
}

function New-TinyVsix {
    param([Parameter(Mandatory)][string]$Path)
    $pkg = '{"name":"tiny-pack","publisher":"me","version":"1.2.3","displayName":"Tiny Pack","description":"A tiny data-only theme and snippet pack.","contributes":{"themes":[{"label":"Tiny Dark","path":"./themes/tiny.json"}],"snippets":[{"language":"go","path":"./snippets/go.json"}]}}'
    $readme = "# Tiny Pack`n`nHello from the tiny VSIX readme.`n`n## Features`n`n- a theme`n- a snippet`n"
    $zip = [System.IO.Compression.ZipFile]::Open($Path, [System.IO.Compression.ZipArchiveMode]::Create)
    try {
        $items = @(
            @('extension/package.json', $pkg),
            @('extension/README.md', $readme),
            @('extension/themes/tiny.json', '{"name":"Tiny Dark","colors":{}}'),
            @('extension/snippets/go.json', '{"go":{"Print":{"prefix":"pri","body":"fmt.Println($1)"}}}'),
            @('extension.vsixmanifest', '<ignored/>')
        )
        foreach ($it in $items) {
            $entry = $zip.CreateEntry($it[0], [System.IO.Compression.CompressionLevel]::Optimal)
            $w = New-Object System.IO.StreamWriter($entry.Open(), $script:Utf8)
            try { $w.Write($it[1]) } finally { $w.Dispose() }
        }
    } finally { $zip.Dispose() }
}

function Expand-TinyVsixTo {
    param([Parameter(Mandatory)][string]$Vsix, [Parameter(Mandatory)][string]$ExtensionsDir, [string]$Folder = 'me.tiny-pack-1.2.3')
    $target = Join-Path $ExtensionsDir $Folder
    [void](New-Item -ItemType Directory -Force -Path $target)
    $zip = [System.IO.Compression.ZipFile]::OpenRead($Vsix)
    try {
        foreach ($entry in $zip.Entries) {
            if (-not $entry.FullName.StartsWith('extension/') -or $entry.FullName.EndsWith('/')) { continue }
            $rel = $entry.FullName.Substring('extension/'.Length)
            $dest = Join-Path $target $rel
            [void](New-Item -ItemType Directory -Force -Path (Split-Path -Parent $dest))
            [System.IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $dest, $true)
        }
    } finally { $zip.Dispose() }
    return $target
}

function New-DataDir {
    param([Parameter(Mandatory)][string]$Name, [switch]$WithUnsupported)
    $dir = Join-Path $script:Root $Name
    $ext = Join-Path $dir 'extensions'
    [void](New-Item -ItemType Directory -Force -Path $ext)
    $vsix = Join-Path $dir 'tiny-pack.vsix'
    New-TinyVsix -Path $vsix
    [void](Expand-TinyVsixTo -Vsix $vsix -ExtensionsDir $ext)
    if ($WithUnsupported) {
        $bad = Join-Path $ext 'me.code-helper-1.0.0'
        [void](New-Item -ItemType Directory -Force -Path $bad)
        [IO.File]::WriteAllText((Join-Path $bad 'package.json'), '{"name":"code-helper","publisher":"me","version":"1.0.0","displayName":"Code Helper","description":"Needs a Node host.","main":"./main.js","contributes":{"commands":[{"command":"me.run","title":"Run"}]}}', $script:Utf8)
        [IO.File]::WriteAllText((Join-Path $bad 'README.md'), "# Code Helper`n`nThis one needs code.", $script:Utf8)
    }
    return $dir
}

function Start-ExtEditor {
    param([Parameter(Mandatory)][string]$DataDir)
    $session = Start-AortaApp -Exe $script:Exe -Arguments @() -WorkingDirectory $DataDir -TimeoutMs 20000 -ReadyTimeoutMs 5000 -NoActivate -Environment @{ AORTA_DATA_DIR = $DataDir }
    try {
        Assert-NoForeground -Session $session
        return $session
    } catch {
        try { Stop-AortaApp -Session $session -Force | Out-Null } catch { }
        throw
    }
}

function Stop-Editor { param($Session) if ($null -ne $Session) { try { Stop-AortaApp -Session $Session -Force | Out-Null } catch { } } }

function Assert-NoForeground {
    param([Parameter(Mandatory)]$Session)
    if ($Session.Process.HasExited) { throw 'Editor exited unexpectedly.' }
    $fg = [AortaUiNative]::GetForegroundWindow()
    if ($fg -eq $Session.Hwnd) { throw 'The editor window became the foreground window.' }
}

function Wait-TreeText {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$Needle, [int]$TimeoutMs = 6000)
    return (Wait-UiUntil -TimeoutMs $TimeoutMs -What "tree text containing [$Needle]" -Condition {
        $tree = @(Get-AortaTree -Session $Session)
        foreach ($n in $tree) { if ([string]$n.Name -like "*$Needle*") { return $n } }
        return $false
    })
}

function Wait-TreeTextGone {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$Needle, [int]$TimeoutMs = 5000)
    [void](Wait-UiUntil -TimeoutMs $TimeoutMs -What "tree text [$Needle] gone" -Condition {
        $tree = @(Get-AortaTree -Session $Session)
        foreach ($n in $tree) { if ([string]$n.Name -like "*$Needle*") { return $false } }
        return $true
    })
}

function Wait-Node {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$Name, [string]$ControlType = '', [int]$TimeoutMs = 6000)
    $find = @{ Session = $Session; Name = $Name; AllowMissing = $true }
    if ($ControlType) { $find.ControlType = $ControlType }
    return (Wait-UiUntil -TimeoutMs $TimeoutMs -What "UIA node [$Name]" -Condition {
        $n = Find-AortaNode @find
        if ($null -ne $n) { return $n }
        return $false
    })
}

function Invoke-Button {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$Name)
    $node = Wait-Node -Session $Session -Name $Name -ControlType Button
    [void](Invoke-AortaNode -Session $Session -Node $node)
}

function Open-Extensions {
    param($Session)
    Invoke-Button $Session 'Extensions'
    [void](Wait-TreeText $Session 'Install from VSIX...')
    [void](Wait-TreeText $Session 'Installed')
}

function Test-ExtensionsOpen {
    $data = New-DataDir 'open'
    $s = $null
    try {
        $s = Start-ExtEditor -DataDir $data
        Open-Extensions $s
        [void](Wait-TreeText $s 'Tiny Pack')
        [void](Wait-TreeText $s 'A tiny data-only')
        [void](Wait-TreeText $s 'Search Extensions')
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}

function Test-SearchDetails {
    $data = New-DataDir 'details'
    $s = $null
    try {
        $s = Start-ExtEditor -DataDir $data
        Open-Extensions $s
        $row = Wait-TreeText $s 'Tiny Pack'
        Send-AortaClick -Session $s -Node $row
        [void](Wait-TreeText $s 'Hello from the tiny VSIX readme.')
        [void](Wait-TreeText $s 'themes (1)')
        [void](Wait-TreeText $s 'snippets (1)')
        [void](Wait-Node $s 'Disable' 'Button')
        [void](Wait-TreeText $s 'Search Extensions')
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}

function Test-EnableDisableUninstall {
    $data = New-DataDir 'toggle'
    $s = $null
    try {
        $s = Start-ExtEditor -DataDir $data
        Open-Extensions $s
        $row = Wait-TreeText $s 'Tiny Pack'
        Send-AortaClick -Session $s -Node $row
        [void](Wait-Node $s 'Disable' 'Button')
        Invoke-Button $s 'Disable'
        [void](Wait-Node $s 'Enable' 'Button')
        $disabledFile = Join-Path (Join-Path $data 'extensions') '.extview-disabled'
        [void](Wait-UiUntil -TimeoutMs 3000 -What 'disabled marker' -Condition { return (Test-Path -LiteralPath $disabledFile) })
        Invoke-Button $s 'Enable'
        [void](Wait-Node $s 'Disable' 'Button')
        Invoke-Button $s 'Uninstall'
        [void](Wait-TreeText $s 'No extensions installed.')
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}

function Test-UnsupportedHonest {
    $data = New-DataDir 'unsupported' -WithUnsupported
    $s = $null
    try {
        $s = Start-ExtEditor -DataDir $data
        Open-Extensions $s
        [void](Wait-TreeText $s 'Code Helper')
        [void](Wait-TreeText $s 'not supported yet')
        $row = Wait-TreeText $s 'Code Helper'
        Send-AortaClick -Session $s -Node $row
        [void](Wait-TreeText $s 'This extension is not supported yet')
        [void](Wait-Node $s 'Uninstall' 'Button')
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}

$cases = [ordered]@{
    'extensions-open'         = { Test-ExtensionsOpen }
    'search-details'          = { Test-SearchDetails }
    'enable-disable-uninstall' = { Test-EnableDisableUninstall }
    'unsupported-honest'      = { Test-UnsupportedHonest }
}
$results = New-Object System.Collections.Generic.List[object]
$runSw = [System.Diagnostics.Stopwatch]::StartNew()
Write-Output ("Aorta Extensions UI smoke | exe={0} | pid-host={1}" -f $script:Exe, $PID)
Write-Output ("Disposable fixtures: {0}" -f $script:Root)
try {
    foreach ($name in $selected) {
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $status = 'PASS'; $detail = ''
        try {
            & $cases[$name]
            if ((Get-DiskText $script:SentinelPath) -cne $script:SentinelText) { throw 'Sentinel file was modified.' }
        } catch {
            $status = 'FAIL'; $detail = $_.Exception.Message
            $ln = $_.InvocationInfo.ScriptLineNumber
            if ($ln) { $detail += " (line $ln)" }
        }
        $sw.Stop()
        $results.Add([pscustomobject]@{ Name = $name; Status = $status; Ms = [int]$sw.ElapsedMilliseconds; Detail = $detail })
        if ($status -eq 'PASS') { Write-Output ("{0,-30} PASS  {1,5} ms" -f $name, $sw.ElapsedMilliseconds) }
        else { Write-Output ("{0,-30} FAIL  {1,5} ms" -f $name, $sw.ElapsedMilliseconds); Write-Output ("                                 {0}" -f $detail) }
    }
} finally {
    if (-not $Keep) { try { Remove-Item -LiteralPath $script:Root -Recurse -Force -ErrorAction Stop } catch { Write-Warning "Could not remove disposable directory $($script:Root): $($_.Exception.Message)" } }
    else { Write-Output ("Kept fixtures: {0}" -f $script:Root) }
}
$passed = @($results | Where-Object { $_.Status -eq 'PASS' }).Count
$failed = @($results | Where-Object { $_.Status -eq 'FAIL' }).Count
$runSw.Stop()
Write-Output ("Summary: {0} passed, {1} failed, {2} total in {3} ms" -f $passed, $failed, $results.Count, $runSw.ElapsedMilliseconds)
if ($failed -gt 0) { exit 1 }
