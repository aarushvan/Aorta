#requires -Version 5.1
<#
Smoke-Theme.ps1 - repeatable color theme smoke tests for disposable Aorta (Blood) editor
instances.

Run from anywhere:
    powershell -NoProfile -ExecutionPolicy Bypass -File Aorta\windows\uitest\Smoke-Theme.ps1

What it does:
  * Creates a fresh directory under the current user's TEMP folder for every run and writes
    every fixture inside it. The editor is only ever pointed at files in that directory; a
    sibling sentinel file that is never opened is checked to be byte-identical afterwards.
  * Launches aorta-app.exe with SW_SHOWNOACTIVATE and asserts the instance never becomes the
    foreground window. All input is posted to the started instance's own window handle (or sent
    through that instance's own UI Automation provider); nothing is sent with SendInput.
  * Covers: choosing themes via Ctrl+Shift+P -> "Color Theme" (the picker) updates the rendered
    window (PrintWindow pixel diff & luminance shift when non-blank, plus UIA status notice),
    selecting every built-in theme name returns to Dark 2026, and the editor stays usable for
    typing and saving after switching themes.
  * Stops only the process it started and removes its disposable directory (unless -Keep).

Options:
  -Exe <path>     Editor executable. Default: ..\..\.blood\aorta-app.exe relative to this file.
  -Test <names>   Run only the named cases (theme-cycle-render, theme-cycle-all-21,
                  theme-edit-save-after-switch). Default: all.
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

$script:AllCases = @('theme-cycle-render', 'theme-cycle-all-21', 'theme-edit-save-after-switch')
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

$script:Cross = [string][char]0x00D7   # clean tab close button (U+00D7 MULTIPLICATION SIGN)
$script:Dot   = [string][char]0x25CF   # dirty tab close button (U+25CF BLACK CIRCLE)
$script:Utf8  = New-Object System.Text.UTF8Encoding($false)

# Every selectable full theme from mods/themes/full.blood full_builtin_names(); Dark 2026 is the
# fresh-install default and the last entry so a full pass ends back on it.
$script:BuiltinThemes = @(
    'Aorta Blood',
    'Light 2026',
    'Dark Modern',
    'Dark+',
    'Light Modern',
    'Light+',
    'Dark High Contrast',
    'Light High Contrast',
    'Visual Studio Dark',
    'Visual Studio Light',
    'Monokai',
    'Monokai Dimmed',
    'Solarized Dark',
    'Solarized Light',
    'Abyss',
    'Kimbie Dark',
    'Quiet Light',
    'Red',
    'Tomorrow Night Blue',
    'One Dark Pro',
    'Dracula',
    'GitHub Dark',
    'Nord',
    'Tokyo Night',
    'Catppuccin Mocha',
    'GitHub Light',
    'Gruvbox Dark',
    'Ayu Mirage',
    'Night Owl',
    'Material Palenight',
    'Rose Pine',
    'Dark 2026'
)

# ---------------------------------------------------------------------------------------------
# Disposable fixtures
# ---------------------------------------------------------------------------------------------

$stamp = [Guid]::NewGuid().ToString('N').Substring(0, 12)
$script:Root = Join-Path ([IO.Path]::GetTempPath()) "aorta-uitest-theme-$stamp"
[void](New-Item -ItemType Directory -Force -Path $script:Root)
$script:SentinelPath = Join-Path $script:Root 'sentinel-not-opened.txt'
$script:SentinelText = "belongs to the user; must never be opened or rewritten`n"
[IO.File]::WriteAllText($script:SentinelPath, $script:SentinelText, $script:Utf8)

$script:SampleCode = "pub fn greet() -> u8 {`n    // theme smoke sample`n    0`n}`n"
$script:ScratchText = "hello theme`n"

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

function Start-Editor {
    param(
        [Parameter(Mandatory)][string]$Dir,
        [Parameter(Mandatory)][string[]]$Args,
        [Parameter(Mandatory)][string]$ExpectedTitle
    )
    $session = Start-AortaApp -Exe $script:Exe -Arguments $Args -WorkingDirectory $Dir -TimeoutMs 20000 -ReadyTimeoutMs 5000 -NoActivate
    try {
        Wait-Title -Session $session -Expected $ExpectedTitle
        Assert-NoForeground -Session $session
        return $session
    } catch {
        try { Stop-AortaApp -Session $session -Force | Out-Null } catch { }
        throw
    }
}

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
    Assert-NoForeground -Session $Session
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

function Get-QuickInputEdit {
    # The shared quick input / theme picker field has no visible label; find the one Edit node.
    param([Parameter(Mandatory)]$Session)
    foreach ($n in @(Get-AortaTree -Session $Session)) { if ($n.ControlType -eq 'Edit') { return $n } }
    return $null
}

function Wait-PaletteValue {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][AllowEmptyString()][string]$Expected, [int]$TimeoutMs = 5000)
    return (Wait-UiUntil -TimeoutMs $TimeoutMs -What "palette query [$Expected]" -Condition {
        $f = Get-QuickInputEdit -Session $Session
        if ($null -ne $f -and [string]$f.Value -ceq $Expected) { return $f }
        return $false
    })
}

function Wait-PaletteGone {
    param([Parameter(Mandatory)]$Session, [int]$TimeoutMs = 5000)
    [void](Wait-UiUntil -TimeoutMs $TimeoutMs -What 'quick input field to disappear' -Condition {
        return ($null -eq (Get-QuickInputEdit -Session $Session))
    })
}

function Get-CloseButton {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$TabName)
    $find = {
        $tree = @(Get-AortaTree -Session $Session)
        # New chrome tab strip: the close button is a named button "Close <tab>".
        foreach ($n in $tree) {
            if ($n.ControlType -eq 'Button' -and $n.Name -ceq "Close $TabName" -and ($n.Patterns -contains 'Invoke')) { return $n }
        }
        # Older painted tabs: cross or dot button directly after the tab button.
        for ($i = 0; $i -lt $tree.Count - 1; $i++) {
            $n = $tree[$i]
            if ($n.ControlType -eq 'Button' -and $n.Name -ceq $TabName -and ($n.Patterns -contains 'Invoke')) {
                $c = $tree[$i + 1]
                if ($c.ControlType -eq 'Button' -and ($c.Name -ceq $script:Cross -or $c.Name -ceq $script:Dot)) { return $c }
            }
        }
        return $null
    }
    $hit = & $find
    if ($null -ne $hit) { return $hit }
    # A dirty tab shows the dot until the pointer is over the tab; hover it so the close button
    # is exposed, then return it if it appears.
    $tree = @(Get-AortaTree -Session $Session)
    $tab = $null
    foreach ($n in $tree) {
        if ($n.ControlType -eq 'Button' -and $n.Name -ceq $TabName -and ($n.Patterns -contains 'Invoke')) { $tab = $n; break }
    }
    if ($null -ne $tab) {
        $pt = Get-AortaNodeClientPoint -Session $Session -Node $tab -OffsetX ([int]($tab.Rect.Width / 2.0 - 14)) -OffsetY 0
        Send-AortaMouseMove -Session $Session -X $pt.X -Y $pt.Y
        Start-Sleep -Milliseconds 120
        $hit = & $find
        if ($null -ne $hit) { return $hit }
    }
    throw "No tab close button found for tab [$TabName]. On screen: $((@($tree | ForEach-Object { $_.Name }) | Where-Object { $_ }) -join ' | ')"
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

function Invoke-CycleTheme {
    <# Opens the Color Theme picker (Ctrl+Shift+P -> "Color Theme"), types the exact theme name to
       filter it, applies it with Enter and waits for the expected notice. #>
    param(
        [Parameter(Mandatory)]$Session,
        [Parameter(Mandatory)][string]$ExpectedTheme
    )
    Send-AortaChord -Session $Session -Key 'p' -Modifiers @('ctrl', 'shift')
    [void](Wait-PaletteValue $Session '>')
    Send-AortaText -Session $Session -Text 'Color Theme'
    [void](Wait-PaletteValue $Session '>Color Theme')
    [void](Wait-Node $Session 'Preferences: Color Theme' 'Button')
    Send-AortaKey -Session $Session -Key 'Enter'
    # The picker lists every theme as a virtualized button list; its first visible row is GitHub
    # Light (the light group is sorted by label). Wait for that row, then type the exact name to
    # bring the wanted theme into view before pressing Enter.
    [void](Wait-Node $Session 'GitHub Light' 'Button' -TimeoutMs 8000)
    Send-AortaText -Session $Session -Text $ExpectedTheme
    [void](Wait-Node $Session $ExpectedTheme 'Button')
    Start-Sleep -Milliseconds 120
    Send-AortaKey -Session $Session -Key 'Enter'
    Wait-NodeGone -Session $Session -Name $ExpectedTheme -ControlType 'Button' -TimeoutMs 5000
    Wait-StatusText $Session "Color theme: $ExpectedTheme"
}

function Measure-PngStats {
    <# Samples the client interior of a saved PrintWindow PNG and returns mean RGB & luminance. #>
    param([Parameter(Mandatory)][string]$Path)
    $bmp = New-Object System.Drawing.Bitmap($Path)
    try {
        # Skip the outer window frame/title bar (top 40 px, sides 16 px, bottom 16 px).
        $x0 = [Math]::Min(16, [int]($bmp.Width / 4))
        $x1 = [Math]::Max($x0 + 1, $bmp.Width - 16)
        $y0 = [Math]::Min(48, [int]($bmp.Height / 4))
        $y1 = [Math]::Max($y0 + 1, $bmp.Height - 16)
        $stepX = [Math]::Max(1, [int][Math]::Floor(($x1 - $x0) / 40.0))
        $stepY = [Math]::Max(1, [int][Math]::Floor(($y1 - $y0) / 30.0))
        $sumR = 0.0; $sumG = 0.0; $sumB = 0.0; $count = 0
        for ($y = $y0; $y -lt $y1; $y += $stepY) {
            for ($x = $x0; $x -lt $x1; $x += $stepX) {
                $px = $bmp.GetPixel($x, $y)
                $sumR += $px.R; $sumG += $px.G; $sumB += $px.B
                $count++
            }
        }
        $avgR = $sumR / $count
        $avgG = $sumG / $count
        $avgB = $sumB / $count
        $lum = 0.2126 * $avgR + 0.7152 * $avgG + 0.0722 * $avgB
        return [pscustomobject]@{
            Samples = $count
            MeanR   = [Math]::Round($avgR, 1)
            MeanG   = [Math]::Round($avgG, 1)
            MeanB   = [Math]::Round($avgB, 1)
            MeanLum = [Math]::Round($lum, 1)
        }
    } finally {
        $bmp.Dispose()
    }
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
        $stepX = [Math]::Max(1, [int][Math]::Floor(($x1 - $x0) / 40.0))
        $stepY = [Math]::Max(1, [int][Math]::Floor(($y1 - $y0) / 30.0))
        $total = 0; $diff = 0
        for ($y = $y0; $y -lt $y1; $y += $stepY) {
            for ($x = $x0; $x -lt $x1; $x += $stepX) {
                $pa = $a.GetPixel($x, $y)
                $pb = $b.GetPixel($x, $y)
                $total++
                if ($pa.R -ne $pb.R -or $pa.G -ne $pb.G -or $pa.B -ne $pb.B) { $diff++ }
            }
        }
        return [pscustomobject]@{
            Total   = $total
            Changed = $diff
            Pct     = [Math]::Round(100.0 * $diff / [Math]::Max(1, $total), 1)
        }
    } finally {
        $a.Dispose()
        $b.Dispose()
    }
}

# ---------------------------------------------------------------------------------------------
# Cases
# ---------------------------------------------------------------------------------------------

function Test-ThemeCycleRender {
    $dir = New-CaseDir 'theme-cycle-render'
    $file = Write-Fixture $dir 'sample.blood' $script:SampleCode
    $s = $null
    try {
        $s = Start-Editor -Dir $dir -Args @($file) -ExpectedTitle 'sample.blood - Aorta'
        Wait-TabState $s 'sample.blood' $false
        Wait-StatusText $s 'Ln 1, Col 1'

        # Capture baseline (Dark 2026, the fresh-install default).
        Sync-AortaWindow -Session $s -SettleMs 150
        $pngBlood = Join-Path $dir '00-blood.png'
        $capBlood = Save-AortaPng -Session $s -Path $pngBlood -AllowBlank
        $statBlood = if (-not $capBlood.IsBlank) { Measure-PngStats -Path $pngBlood } else { $null }

        # Cycle 1 -> Aorta Blood. Poll briefly in case PrintWindow lags one frame behind the UIA notice.
        Invoke-CycleTheme -Session $s -ExpectedTheme 'Aorta Blood'
        $pngDarkMod = Join-Path $dir '01-dark-modern.png'
        $capDarkMod = Save-AortaPng -Session $s -Path $pngDarkMod -AllowBlank
        if (-not $capBlood.IsBlank) {
            [void](Wait-UiUntil -TimeoutMs 3000 -IntervalMs 80 -What 'Aorta Blood frame to render' -Condition {
                $script:capTmp = Save-AortaPng -Session $s -Path $pngDarkMod -AllowBlank
                if ($script:capTmp.IsBlank) { return $false }
                $d = Compare-PngPixels -PathA $pngBlood -PathB $pngDarkMod
                return ($d.Changed -gt 0)
            })
            $capDarkMod = $script:capTmp
        }

        # Cycles 2-4 -> Dark Modern, Dark+, Light Modern. Poll until the light frame is presented.
        Invoke-CycleTheme -Session $s -ExpectedTheme 'Dark Modern'
        Invoke-CycleTheme -Session $s -ExpectedTheme 'Dark+'
        Invoke-CycleTheme -Session $s -ExpectedTheme 'Light Modern'
        $pngLight = Join-Path $dir '03-light-modern.png'
        $capLight = Save-AortaPng -Session $s -Path $pngLight -AllowBlank
        if (-not $capBlood.IsBlank) {
            [void](Wait-UiUntil -TimeoutMs 3000 -IntervalMs 80 -What 'Light Modern frame to render' -Condition {
                $script:capTmp = Save-AortaPng -Session $s -Path $pngLight -AllowBlank
                if ($script:capTmp.IsBlank) { return $false }
                $st = Measure-PngStats -Path $pngLight
                return ($st.MeanLum -gt ($statBlood.MeanLum + 40.0))
            })
            $capLight = $script:capTmp
        }

        $allCaptured = (-not $capBlood.IsBlank) -and (-not $capDarkMod.IsBlank) -and (-not $capLight.IsBlank)
        if ($allCaptured) {
            $statDark  = Measure-PngStats -Path $pngDarkMod
            $statLight = Measure-PngStats -Path $pngLight
            $diffDark  = Compare-PngPixels -PathA $pngBlood -PathB $pngDarkMod
            $diffLight = Compare-PngPixels -PathA $pngBlood -PathB $pngLight
            Write-Verbose ("Dark 2026 lum={0} | Aorta Blood lum={1} ({2}% px changed) | Light Modern lum={3} ({4}% px changed)" -f `
                $statBlood.MeanLum, $statDark.MeanLum, $diffDark.Pct, $statLight.MeanLum, $diffLight.Pct)

            Assert-UiTrue ($diffDark.Changed -gt 0) ("Switching Dark 2026 -> Aorta Blood produced no pixel change ({0}/{1} pixels changed)." -f $diffDark.Changed, $diffDark.Total)
            Assert-UiTrue ($diffLight.Changed -gt 0) ("Switching Dark 2026 -> Light Modern produced no pixel change ({0}/{1} pixels changed)." -f $diffLight.Changed, $diffLight.Total)
            Assert-UiTrue ($statLight.MeanLum -gt ($statBlood.MeanLum + 40.0)) ("Light Modern luminance ({0}) was not clearly brighter than Dark 2026 ({1})." -f $statLight.MeanLum, $statBlood.MeanLum)
        } else {
            Write-Warning "PrintWindow captured a flat/blank frame (blood=$($capBlood.DistinctColors), darkModern=$($capDarkMod.DistinctColors), lightModern=$($capLight.DistinctColors) colors); relying on UIA notice checks."
        }

        Assert-DiskText $file $script:SampleCode 'sample.blood untouched after theme render check'
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}

function Test-ThemeCycleAll21 {
    $dir = New-CaseDir 'theme-cycle-all-21'
    $file = Write-Fixture $dir 'sample.blood' $script:SampleCode
    $s = $null
    try {
        $s = Start-Editor -Dir $dir -Args @($file) -ExpectedTitle 'sample.blood - Aorta'
        Wait-TabState $s 'sample.blood' $false
        Wait-StatusText $s 'Ln 1, Col 1'

        $n = $script:BuiltinThemes.Count
        Assert-UiEqual $n 32 'built-in theme count'

        # Pick every selectable theme through the Color Theme picker; the list ends on Dark 2026.
        for ($step = 0; $step -lt $n; $step++) {
            $expected = $script:BuiltinThemes[$step]
            Write-Verbose ("Step {0}/{1}: expecting '{2}'" -f ($step + 1), $n, $expected)
            Invoke-CycleTheme -Session $s -ExpectedTheme $expected
        }

        # After a full cycle we are back on Dark 2026 with the file clean and intact.
        Wait-StatusText $s 'Color theme: Dark 2026'
        Wait-TabState $s 'sample.blood' $false
        Assert-DiskText $file $script:SampleCode 'sample.blood untouched after full cycle'
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}

function Test-ThemeEditSaveAfterSwitch {
    $dir = New-CaseDir 'theme-edit-save-after-switch'
    $file = Write-Fixture $dir 'scratch.txt' $script:ScratchText
    $s = $null
    try {
        $s = Start-Editor -Dir $dir -Args @($file) -ExpectedTitle 'scratch.txt - Aorta'
        Wait-TabState $s 'scratch.txt' $false
        Wait-StatusText $s 'Ln 1, Col 1'

        # Switch to a light theme (Light Modern: 4 cycles from Dark 2026).
        Invoke-CycleTheme -Session $s -ExpectedTheme 'Aorta Blood'
        Invoke-CycleTheme -Session $s -ExpectedTheme 'Dark Modern'
        Invoke-CycleTheme -Session $s -ExpectedTheme 'Dark+'
        Invoke-CycleTheme -Session $s -ExpectedTheme 'Light Modern'

        # Confirm the editor remains usable: typing enters the buffer, marks dirty, and moves caret.
        Send-AortaText -Session $s -Text 'XYZ'
        Wait-StatusText $s 'Ln 1, Col 4'
        Wait-TabState $s 'scratch.txt' $true
        Assert-DiskText $file $script:ScratchText 'scratch.txt not yet saved'

        # Ctrl+S writes the edit to disk and clears the dirty indicator.
        Send-AortaChord -Session $s -Key 's' -Modifiers @('ctrl')
        Wait-StatusText $s 'Saved scratch.txt'
        Wait-TabState $s 'scratch.txt' $false
        Assert-DiskText $file ('XYZ' + $script:ScratchText) 'scratch.txt saved after theme switch'
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}

# ---------------------------------------------------------------------------------------------
# Runner
# ---------------------------------------------------------------------------------------------

$cases = [ordered]@{
    'theme-cycle-render'           = { Test-ThemeCycleRender }
    'theme-cycle-all-21'           = { Test-ThemeCycleAll21 }
    'theme-edit-save-after-switch' = { Test-ThemeEditSaveAfterSwitch }
}

$results = New-Object System.Collections.Generic.List[object]
$runSw = [System.Diagnostics.Stopwatch]::StartNew()
Write-Output ("Aorta Theme UI smoke | exe={0} | pid-host={1}" -f $script:Exe, $PID)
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
            Write-Output ("{0,-30} PASS  {1,5} ms" -f $name, $sw.ElapsedMilliseconds)
        } else {
            Write-Output ("{0,-30} FAIL  {1,5} ms" -f $name, $sw.ElapsedMilliseconds)
            Write-Output ("                                 {0}" -f $detail)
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
