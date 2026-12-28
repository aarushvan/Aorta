#requires -Version 5.1
<#
Smoke-Settings.ps1 - repeatable Settings modal (mods/settingsui in the app) smoke test for a
disposable Aorta instance.

Run from anywhere:
    powershell -NoProfile -ExecutionPolicy Bypass -File Aorta\windows\uitest\Smoke-Settings.ps1

What it does:
  * Creates a fresh directory under the current user's TEMP folder for every run. The app's
    data folder is redirected there with AORTA_DATA_DIR, so the user's real settings are never
    read or written; a sibling sentinel file that is never opened is checked to be byte-identical
    afterwards.
  * Launches aorta-app.exe with SW_SHOWNOACTIVATE and asserts the instance never becomes the
    foreground window. All input is posted to the started instance's own window handle (or sent
    through that instance's own UI Automation provider); nothing is sent with SendInput.
  * Covers: Ctrl+, opens the Settings modal (search box, header buttons), searching for
    "font size" shows Editor: Font Size at the VS Code default 14, changing the field to 20
    writes User/settings.json keeping its comment and unknown key and redraws the editor at the
    larger font once the modal closes, and Escape closes the modal and returns focus to the
    editor (typing edits the buffer, Ctrl+Z undoes it).
  * Stops only the process it started and removes its disposable directory (unless -Keep).

Options:
  -Exe <path>     Editor executable. Default: ..\..\.blood\aorta-app.exe relative to this file.
  -Test <names>   Run only the named cases (settings-open-search-change-close). Default: all.
  -List           Print case names and exit.
  -Keep           Keep the disposable directory and print its path.
  -Verbose        Print case progress.

Exit code: 0 when every selected case passes, 1 otherwise.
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

$script:AllCases = @('settings-open-search-change-close')
if ($List) { $script:AllCases | ForEach-Object { Write-Output $_ }; return }

Assert-AortaUiSmokeOptIn

if ([string]::IsNullOrWhiteSpace($Exe)) { $Exe = Join-Path $PSScriptRoot '..\..\.blood\aorta-app.exe' }
if (-not (Test-Path -LiteralPath $Exe -PathType Leaf)) {
    throw "Editor executable not found: $Exe. Build aorta-app.exe first or pass -Exe <path>."
}
$script:Exe = (Resolve-Path -LiteralPath $Exe).Path

$selected = if ($Test.Count -gt 0) { $Test } else { $script:AllCases }
foreach ($name in $selected) {
    if ($script:AllCases -notcontains $name) { throw "Unknown test '$name'. Known: $($script:AllCases -join ', ')" }
}

$script:Utf8 = New-Object System.Text.UTF8Encoding($false)

# ---------------------------------------------------------------------------------------------
# Disposable fixtures
# ---------------------------------------------------------------------------------------------

$stamp = [Guid]::NewGuid().ToString('N').Substring(0, 12)
$script:Root = Join-Path ([IO.Path]::GetTempPath()) "aorta-uitest-settings-$stamp"
[void](New-Item -ItemType Directory -Force -Path $script:Root)
$script:SentinelPath = Join-Path $script:Root 'sentinel-not-opened.txt'
$script:SentinelText = "belongs to the user; must never be opened or rewritten`n"
[IO.File]::WriteAllText($script:SentinelPath, $script:SentinelText, $script:Utf8)

$script:SampleCode = "pub fn greet() -> u8 {`n    // settings smoke sample`n    0`n}`n"
$script:VkComma = '0xBC'   # VK_OEM_COMMA (comma on a US layout) for Ctrl+,

function New-CaseDir {
    param([Parameter(Mandatory)][string]$Name)
    $dir = Join-Path $script:Root $Name
    [void](New-Item -ItemType Directory -Force -Path $dir)
    return $dir
}

function Write-Fixture {
    param([Parameter(Mandatory)][string]$Dir, [Parameter(Mandatory)][string]$RelPath, [Parameter(Mandatory)][AllowEmptyString()][string]$Text)
    $path = Join-Path $Dir $RelPath
    $parent = Split-Path -Parent $path
    if (-not (Test-Path -LiteralPath $parent)) { [void](New-Item -ItemType Directory -Force -Path $parent) }
    [IO.File]::WriteAllText($path, $Text, $script:Utf8)
    return $path
}

function Get-DiskText {
    param([Parameter(Mandatory)][string]$Path)
    return [IO.File]::ReadAllText($Path, $script:Utf8)
}

function Assert-DiskText {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][AllowEmptyString()][string]$Expected, [Parameter(Mandatory)][string]$Label)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "Assertion failed: $Label - file is missing: $Path" }
    $actual = [IO.File]::ReadAllText($Path, $script:Utf8)
    if ($actual -cne $Expected) {
        $a = $actual.Replace("`r", '\r').Replace("`n", '\n')
        $e = $Expected.Replace("`r", '\r').Replace("`n", '\n')
        throw "Assertion failed: $Label - disk text expected [$e], got [$a]"
    }
}

# ---------------------------------------------------------------------------------------------
# Session helpers
# ---------------------------------------------------------------------------------------------

function Stop-Editor {
    param($Session)
    if ($null -ne $Session) { try { Stop-AortaApp -Session $Session -Force | Out-Null } catch { } }
}

function Assert-NoForeground {
    param([Parameter(Mandatory)]$Session)
    $fg = [AortaUiNative]::GetForegroundWindow()
    if ($fg -eq $Session.Hwnd) {
        throw "Focus check failed: the editor window (pid $($Session.Pid)) became the foreground window."
    }
}

function Get-Title {
    param([Parameter(Mandatory)]$Session)
    return [string](Get-AortaWindowInfo -Session $Session).Title
}

function Wait-Title {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$Expected, [int]$TimeoutMs = 5000)
    [void](Wait-UiUntil -TimeoutMs $TimeoutMs -What "window title [$Expected]" -Condition {
        if ((Get-Title -Session $Session) -ceq $Expected) { return $true }
        return $false
    })
    Assert-NoForeground $Session
}

function Wait-Node {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$Name, [string]$ControlType = '', [int]$TimeoutMs = 5000)
    $find = @{ Session = $Session; Name = $Name; AllowMissing = $true }
    if ($ControlType) { $find.ControlType = $ControlType }
    return (Wait-UiUntil -TimeoutMs $TimeoutMs -What "UIA node [$Name]" -Condition {
        $n = Find-AortaNode @find
        if ($null -ne $n) { return $n }
        return $false
    })
}

function Wait-NodeGone {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$Name, [string]$ControlType = '', [int]$TimeoutMs = 5000)
    $find = @{ Session = $Session; Name = $Name; AllowMissing = $true }
    if ($ControlType) { $find.ControlType = $ControlType }
    [void](Wait-UiUntil -TimeoutMs $TimeoutMs -What "UIA node [$Name] to disappear" -Condition {
        $n = Find-AortaNode @find
        return ($null -eq $n)
    })
}

function Wait-NodeValue {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)][AllowEmptyString()][string]$Value, [string]$ControlType = 'Edit', [int]$TimeoutMs = 5000)
    $find = @{ Session = $Session; Name = $Name; ControlType = $ControlType; AllowMissing = $true }
    return (Wait-UiUntil -TimeoutMs $TimeoutMs -What "UIA node [$Name] value [$Value]" -Condition {
        $n = Find-AortaNode @find
        if ($null -ne $n -and [string]$n.Value -ceq $Value) { return $n }
        return $false
    })
}

function Wait-StatusText {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$Text, [int]$TimeoutMs = 5000)
    [void](Wait-UiUntil -TimeoutMs $TimeoutMs -What "status [$Text]" -Condition {
        $t = Find-AortaNode -Session $Session -Name $Text -ControlType 'Text' -AllowMissing
        if ($null -ne $t) { return $t }
        $b = Find-AortaNode -Session $Session -Name $Text -ControlType 'Button' -AllowMissing
        if ($null -ne $b) { return $b }
        return $false
    })
}

function Wait-TabState {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$TabName, [Parameter(Mandatory)][bool]$Dirty, [int]$TimeoutMs = 5000)
    [void](Wait-UiUntil -TimeoutMs $TimeoutMs -What "tab [$TabName] dirty=$Dirty" -Condition {
        $tree = @(Get-AortaTree -Session $Session)
        foreach ($n in $tree) {
            if ($n.ControlType -eq 'Button' -and $n.Name -ceq $TabName -and ($n.Patterns -contains 'Invoke')) {
                # New chrome tab strip: HelpText carries "modified" while the tab is dirty.
                $isDirty = ([string]$n.HelpText -match '(^|, )modified(,|$)')
                return ($isDirty -eq $Dirty)
            }
        }
        return $false
    })
}

function Compare-PngPixels {
    <# Counts sampled interior pixels whose RGB differs between two equal-sized PNGs. #>
    param([Parameter(Mandatory)][string]$PathA, [Parameter(Mandatory)][string]$PathB)
    $a = New-Object System.Drawing.Bitmap($PathA)
    $b = New-Object System.Drawing.Bitmap($PathB)
    try {
        Assert-UiEqual $b.Width $a.Width 'screenshot width'
        Assert-UiEqual $b.Height $a.Height 'screenshot height'
        $x0 = [Math]::Min(16, [int]($a.Width / 4))
        $x1 = [Math]::Max($x0 + 1, $a.Width - 16)
        $y0 = [Math]::Min(48, [int]($a.Height / 4))
        $y1 = [Math]::Max($y0 + 1, $a.Height - 16)
        $stepX = [Math]::Max(1, [int][Math]::Floor(($x1 - $x0) / 120.0))
        $stepY = [Math]::Max(1, [int][Math]::Floor(($y1 - $y0) / 90.0))
        $changed = 0; $total = 0
        for ($y = $y0; $y -lt $y1; $y += $stepY) {
            for ($x = $x0; $x -lt $x1; $x += $stepX) {
                $pa = $a.GetPixel($x, $y); $pb = $b.GetPixel($x, $y)
                if ($pa.R -ne $pb.R -or $pa.G -ne $pb.G -or $pa.B -ne $pb.B) { $changed++ }
                $total++
            }
        }
        return [pscustomobject]@{ Changed = $changed; Total = $total }
    } finally {
        $a.Dispose()
        $b.Dispose()
    }
}

# ---------------------------------------------------------------------------------------------
# Cases
# ---------------------------------------------------------------------------------------------

function Test-SettingsOpenSearchChangeClose {
    $dir = New-CaseDir 'settings-open-search-change-close'
    # The app's data folder lives inside the disposable directory, never the real one.
    $dataDir = Join-Path $dir 'data'
    $userDir = Join-Path $dataDir 'User'
    [void](New-Item -ItemType Directory -Force -Path $userDir)
    $settingsPath = Join-Path $userDir 'settings.json'
    $initialSettings = "{`n  // my editor`n  `"editor.tabSize`": 2,`n  `"my.unknownKey`": [1, 2]`n}`n"
    [IO.File]::WriteAllText($settingsPath, $initialSettings, $script:Utf8)
    $file = Write-Fixture $dir 'sample.blood' $script:SampleCode

    $s = $null
    try {
        $s = Start-AortaApp -Exe $script:Exe -Arguments @($file) -WorkingDirectory $dir -Environment @{ AORTA_DATA_DIR = $dataDir } -TimeoutMs 20000 -ReadyTimeoutMs 5000 -NoActivate
        Wait-Title -Session $s -Expected 'sample.blood - Aorta'
        Wait-TabState $s 'sample.blood' $false
        Wait-StatusText $s 'Ln 1, Col 1'

        # Baseline: the editor holds a default 14 px font from settings_load at startup.
        $before = Save-AortaPng -Session $s -Path (Join-Path $dir 'editor-before.png')

        # Ctrl+, opens the Settings modal (search box and the header action buttons).
        Send-AortaChord -Session $s -Key $script:VkComma -Modifiers @('ctrl')
        [void](Wait-Node $s -Name 'Search settings' -ControlType 'Edit')
        [void](Wait-Node $s -Name 'Open Settings (JSON)' -ControlType 'Button')
        [void](Wait-Node $s -Name 'Move into Editor' -ControlType 'Button')
        [void](Wait-Node $s -Name 'Maximize Modal Editor' -ControlType 'Button')
        [void](Wait-Node $s -Name 'Close' -ControlType 'Button')
        $openCap = Save-AortaPng -Session $s -Path (Join-Path $dir 'settings-open.png')
        Assert-UiTrue (-not $openCap.IsBlank) 'Settings modal screenshot is blank.'

        # Search for "font size": the row shows VS Code's default 14 in its number field.
        Send-AortaText -Session $s -Text 'font size'
        [void](Wait-NodeValue $s -Name 'Search settings' -Value 'font size' -ControlType 'Edit')
        $field = Wait-NodeValue $s -Name 'Editor: Font Size' -Value '14' -ControlType 'Edit'
        Assert-UiEqual ([string]$field.Value) '14' 'font size default shown in the page'
        # The settings file has not been touched by reading the defaults.
        Assert-DiskText $settingsPath $initialSettings 'settings.json unchanged before an edit'

        # Change Editor: Font Size to 20 by typing into its field (focus via a click, select all).
        Send-AortaClick -Session $s -Node $field
        Send-AortaChord -Session $s -Key 'a' -Modifiers @('ctrl')
        Send-AortaText -Session $s -Text '20'
        [void](Wait-NodeValue $s -Name 'Editor: Font Size' -Value '20' -ControlType 'Edit')
        # The change is written to User/settings.json at once, keeping the comment, the unknown
        # key, the original order and the layout.
        $expectedSettings = "{`n  // my editor`n  `"editor.tabSize`": 2,`n  `"my.unknownKey`": [1, 2],`n  `"editor.fontSize`": 20`n}`n"
        [void](Wait-AortaFileText -Path $settingsPath -ExpectedText $expectedSettings -TimeoutMs 5000 -What 'User/settings.json after the font size change')
        Assert-NoForeground $s

        # Escape closes the modal and returns focus to the editor.
        Send-AortaKey -Session $s -Key 'Escape'
        Wait-NodeGone -Session $s -Name 'Search settings' -ControlType 'Edit'
        Wait-NodeGone -Session $s -Name 'Editor: Font Size' -ControlType 'Edit'
        Wait-NodeGone -Session $s -Name 'Open Settings (JSON)' -ControlType 'Button'
        Wait-Title -Session $s -Expected 'sample.blood - Aorta'

        # Focus is back in the editor: typing edits the buffer, the tab turns dirty and the
        # sample file stays unchanged until saved; Ctrl+Z undoes it.
        Assert-DiskText $file $script:SampleCode 'sample.blood untouched on disk'
        Send-AortaText -Session $s -Text 'X'
        Wait-StatusText $s 'Ln 1, Col 2'
        Wait-TabState $s 'sample.blood' $true
        Assert-DiskText $file $script:SampleCode 'sample.blood still untouched before saving'
        Send-AortaChord -Session $s -Key 'z' -Modifiers @('ctrl')
        Wait-TabState $s 'sample.blood' $false
        Wait-StatusText $s 'Ln 1, Col 1'

        # The editor obeys the new font size at once: the same editor frame renders larger text,
        # so the closed-modal screenshot differs from the baseline taken before opening.
        $after = Save-AortaPng -Session $s -Path (Join-Path $dir 'editor-after.png')
        if (-not $before.IsBlank -and -not $after.IsBlank) {
            $diff = Compare-PngPixels -PathA $before.Path -PathB $after.Path
            Assert-UiTrue ($diff.Changed -gt 0) ("The editor did not redraw after editor.fontSize changed ({0}/{1} pixels changed)." -f $diff.Changed, $diff.Total)
        } else {
            Write-Warning "PrintWindow captured a flat/blank frame (before=$($before.DistinctColors), after=$($after.DistinctColors) colors); relying on the settings file and UIA checks."
        }
        Assert-DiskText $settingsPath $expectedSettings 'User/settings.json keeps the new font size'
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}

# ---------------------------------------------------------------------------------------------
# Runner
# ---------------------------------------------------------------------------------------------

$cases = [ordered]@{
    'settings-open-search-change-close' = { Test-SettingsOpenSearchChangeClose }
}

$results = New-Object System.Collections.Generic.List[object]
$runSw = [System.Diagnostics.Stopwatch]::StartNew()
Write-Output ("Aorta Settings UI smoke | exe={0} | pid-host={1}" -f $script:Exe, $PID)
Write-Output ("Disposable fixtures: {0}" -f $script:Root)
try {
    foreach ($name in $selected) {
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $status = 'PASS'
        $detail = ''
        try {
            & $cases[$name]
            if ((Get-DiskText $script:SentinelPath) -cne $script:SentinelText) { throw 'Sentinel file was modified.' }
        } catch {
            $status = 'FAIL'
            $detail = $_.Exception.Message
            $ln = $_.InvocationInfo.ScriptLineNumber
            if ($ln) { $detail += " (line $ln)" }
        }
        $sw.Stop()
        $results.Add([pscustomobject]@{ Name = $name; Status = $status; Ms = [int]$sw.ElapsedMilliseconds; Detail = $detail })
        if ($status -eq 'PASS') {
            Write-Output ("{0,-36} PASS  {1,5} ms" -f $name, $sw.ElapsedMilliseconds)
        } else {
            Write-Output ("{0,-36} FAIL  {1,5} ms" -f $name, $sw.ElapsedMilliseconds)
            Write-Output ("                                     {0}" -f $detail)
        }
    }
} finally {
    if (-not $Keep) {
        try { Remove-Item -LiteralPath $script:Root -Recurse -Force -ErrorAction Stop } catch { Write-Warning "Could not remove disposable directory $($script:Root): $($_.Exception.Message)" }
    } else {
        Write-Output ("Kept fixtures: {0}" -f $script:Root)
    }
}

$passed = @($results | Where-Object { $_.Status -eq 'PASS' }).Count
$failed = @($results | Where-Object { $_.Status -eq 'FAIL' }).Count
$runSw.Stop()
Write-Output ("Summary: {0} passed, {1} failed, {2} total in {3} ms" -f $passed, $failed, $results.Count, $runSw.ElapsedMilliseconds)
if ($failed -gt 0) { exit 1 }
