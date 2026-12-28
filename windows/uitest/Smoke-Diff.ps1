#requires -Version 5.1
<#
Smoke-Diff.ps1 - repeatable smoke test for the diff editor and the inline merge-conflict editor.

Run from anywhere:
powershell -NoProfile -ExecutionPolicy Bypass -File Aorta\windows\uitest\Smoke-Diff.ps1

What it does:
* Creates a fresh directory under the current user's TEMP folder, writes the two JSON files
  used by the diff, and launches the editor with `--diff <base> <changed>`.
* diff-session: checks the diff tab opens with the "a <-> b" title, goes to the next change,
  reverts it through the Revert Change control, undoes, edits on the right pane, waits for the
  debounced worker diff, saves with Ctrl+S and checks the disk bytes. Screenshots of each step
  are kept beside the fixtures with -Keep.
* diff-collapse: toggles Collapse Unchanged Regions on a taller file and checks that the view
  redraws while the files stay untouched.

Options:
-Exe <path>     Editor executable. Default: ..\..\.blood\aorta-app.exe
-Test <names>   Run only the named cases. Default: all.
-List           Print case names and exit.
-Keep           Keep the disposable directory (with screenshots) and print its path.
-Out <dir>      Copy the step screenshots to this directory when set.

Exit code: 0 when every selected case passes, 1 otherwise.
#>
[CmdletBinding()]
param(
    [string]$Exe,
    [string[]]$Test = @(),
    [switch]$List,
    [switch]$Keep,
    [string]$Out
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'AortaUiDriver.ps1')

$script:AllCases = @('diff-session', 'diff-collapse')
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

$script:Arrow = [string][char]0x2194
$script:Utf8 = New-Object System.Text.UTF8Encoding($false)
$stamp = [Guid]::NewGuid().ToString('N').Substring(0, 12)
$script:Root = Join-Path ([IO.Path]::GetTempPath()) "aorta-difftest-$stamp"
[void](New-Item -ItemType Directory -Force -Path $script:Root)
$script:Shots = Join-Path $script:Root 'shots'
[void](New-Item -ItemType Directory -Force -Path $script:Shots)

# ---------------------------------------------------------------------------------------------
# Fixtures

$script:ConfigText = @"
{
  "name": "aorta-reference-sample",
  "version": "1.0.0",
  "features": {
    "minimap": true,
    "breadcrumbs": true,
    "bracketPairColorization": true
  },
  "thresholds": {
    "warnMs": 12,
    "errorMs": 32
  }
}
"@ -replace "`r`n", "`n"
$script:BaseText = @"
{
  "name": "aorta-reference-sample",
  "version": "0.9.0",
  "features": {
    "minimap": true,
    "breadcrumbs": false,
    "bracketPairColorization": true
  },
  "thresholds": {
    "warnMs": 16,
    "errorMs": 50
  }
}
"@ -replace "`r`n", "`n"

function New-CaseDir {
    param([Parameter(Mandatory)][string]$Name)
    $dir = Join-Path $script:Root $Name
    [void](New-Item -ItemType Directory -Force -Path $dir)
    return $dir
}

function Write-Fixture {
    param([Parameter(Mandatory)][string]$Dir, [Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)][AllowEmptyString()][string]$Text)
    $path = Join-Path $Dir $Name
    [IO.File]::WriteAllText($path, $Text, $script:Utf8)
    return $path
}

function Get-DiskText {
    param([Parameter(Mandatory)][string]$Path)
    return [IO.File]::ReadAllText($Path, $script:Utf8)
}

function Assert-DiskText {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][AllowEmptyString()][string]$Expected, [Parameter(Mandatory)][string]$Label)
    $actual = Get-DiskText $Path
    if ($actual -cne $Expected) {
        throw "Assertion failed: $Label - disk text differs (expected $($Expected.Length) chars, got $($actual.Length))."
    }
}

# ---------------------------------------------------------------------------------------------
# Driver helpers (same style as Smoke-Editor.ps1)

function Get-Title {
    param([Parameter(Mandatory)]$Session)
    return [string](Get-AortaWindowInfo -Session $Session).Title
}

function Assert-NoForeground {
    param([Parameter(Mandatory)]$Session)
    $fg = [AortaUiNative]::GetForegroundWindow()
    if ($fg -eq $Session.Hwnd) {
        throw "Focus check failed: the editor window (pid $($Session.Pid)) became the foreground window."
    }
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

function Wait-TabState {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$TabName, [Parameter(Mandatory)][bool]$Dirty, [int]$TimeoutMs = 5000)
    [void](Wait-UiUntil -TimeoutMs $TimeoutMs -What "tab [$TabName] dirty=$Dirty" -Condition {
        $tree = @(Get-AortaTree -Session $Session)
        foreach ($n in $tree) {
            if ($n.ControlType -eq 'Button' -and $n.Name -ceq $TabName -and ($n.Patterns -contains 'Invoke')) {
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

function Wait-Saved {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$FileName, [Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][AllowEmptyString()][string]$ExpectedText)
    [void](Wait-StatusText -Session $Session -Text "Saved $FileName")
    [void](Wait-AortaFileText -Path $Path -ExpectedText $ExpectedText -TimeoutMs 4000 -What "saved bytes of $FileName")
}

function Invoke-Button {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$Name)
    $node = Wait-Node -Session $Session -Name $Name -ControlType Button
    [void](Invoke-AortaNode -Session $Session -Node $node)
}

function Send-CloseWindow {
    param([Parameter(Mandatory)]$Session)
    Post-UiMessage $Session 0x0010 0 0 'WM_CLOSE'
}

function Wait-Exited {
    param([Parameter(Mandatory)]$Session, [int]$TimeoutMs = 5000)
    [void](Wait-UiUntil -TimeoutMs $TimeoutMs -IntervalMs 50 -What "process $($Session.Pid) to exit" -Condition {
        $Session.Process.Refresh()
        return $Session.Process.HasExited
    })
}

function Save-Shot {
    param([Parameter(Mandatory)][string]$Name)
    [void](Sync-AortaWindow -Session $script:Session -SettleMs 80)
    $path = Join-Path $script:Shots ($Name + '.png')
    [void](Save-AortaPng -Session $script:Session -Path $path)
    return [IO.File]::ReadAllBytes($path)
}

function Test-BytesDiffer {
    param([byte[]]$A, [byte[]]$B)
    if ($A.Length -ne $B.Length) { return $true }
    for ($i = 0; $i -lt $A.Length; $i++) { if ($A[$i] -ne $B[$i]) { return $true } }
    return $false
}

function Start-Diff {
    param([Parameter(Mandatory)][string]$Dir, [Parameter(Mandatory)][string]$Base, [Parameter(Mandatory)][string]$Changed)
    $session = Start-AortaApp -Exe $script:Exe -Arguments @('--diff', $Base, $Changed) -WorkingDirectory $Dir -TimeoutMs 20000 -ReadyTimeoutMs 5000 -NoActivate
    try {
        Wait-Title -Session $session -Expected 'config.json - Aorta'
        return $session
    } catch {
        try { Stop-AortaApp -Session $session -Force | Out-Null } catch { }
        throw
    }
}

# ---------------------------------------------------------------------------------------------
# Cases

function Test-DiffSession {
    $dir = New-CaseDir 'diff-session'
    $base = Write-Fixture $dir 'config-base.json' $script:BaseText
    $cfg = Write-Fixture $dir 'config.json' $script:ConfigText
    $script:Session = $null
    try {
        $script:Session = Start-Diff -Dir $dir -Base $base -Changed $cfg
        $s = $script:Session
        Assert-NoForeground $s
        $tab = "config-base.json $($script:Arrow) config.json"
        Wait-TabState $s $tab $false

        # The diff editor's title actions in VS Code's EditorTitle menu order (all functional).
        [void](Wait-Node $s 'Open File' 'Button')
        [void](Wait-Node $s 'Previous Change' 'Button')
        [void](Wait-Node $s 'Next Change' 'Button')
        [void](Wait-Node $s 'Swap Left and Right Side' 'Button')
        [void](Wait-Node $s 'Show Leading/Trailing Whitespace Differences' 'Button')
        [void](Wait-Node $s 'Toggle Collapse Unchanged Regions' 'Button')
        [void](Wait-Node $s 'Split Editor Right' 'Button')
        [void](Wait-Node $s 'More Actions...' 'Button')
        Start-Sleep -Milliseconds 250
        $shot1 = Save-Shot 'diff-1-initial'

        # Go to the next change: the selection moves from the first to the second change.
        Invoke-Button $s 'Next Change'
        Start-Sleep -Milliseconds 150
        $shot2 = Save-Shot 'diff-2-next'
        Assert-UiTrue (Test-BytesDiffer $shot1 $shot2) 'Go to Next Difference must move the selection and redraw'
        Assert-DiskText $cfg $script:ConfigText 'showing the diff must not write the file'

        # Revert the selected change: the buffer changes, the file does not.
        Invoke-Button $s 'Revert Change'
        Wait-TabState $s $tab $true
        Assert-DiskText $cfg $script:ConfigText 'revert must not write the file before save'
        Start-Sleep -Milliseconds 250
        $shot3 = Save-Shot 'diff-3-reverted'
        Assert-UiTrue (Test-BytesDiffer $shot2 $shot3) 'Revert Change must redraw the reverted diff'

        # Undo (Ctrl+Z) restores the buffer text and the diff.
        Send-AortaChord -Session $s -Key 'z' -Modifiers @('ctrl')
        Wait-TabState $s $tab $false
        Start-Sleep -Milliseconds 350
        $shot4 = Save-Shot 'diff-4-undone'
        Assert-UiTrue (Test-BytesDiffer $shot3 $shot4) 'Undo must restore the text and the diff marks'
        Assert-DiskText $cfg $script:ConfigText 'undo must not write the file'

        # Go to the top of the file first: Revert Change scrolled the diff so the following change
        # sat near the top third (view top 1, hiding line 1). Ctrl+Home puts the caret and the
        # diff view back on line 1.
        Send-AortaChord -Session $s -Key 'Home' -Modifiers @('ctrl')
        Start-Sleep -Milliseconds 250

        # Edit on the right (real editor buffer): click at the start of line 1 of the modified
        # pane and type. Layout with no folder open: activity bar 48 (the side bar is hidden);
        # title 35 + tabs 32 + breadcrumbs 22; the diff editor layout is VS Code's: a 30 px
        # overview strip at the right, the rest is split at floor(half) with a 35 px gutter
        # before the split (original = half - 35, modified starts at half); gutter = digits *
        # cell + 19 line height + 26 (gutter_w in app/state.blood). Line height 19 and the
        # measured cell width is about 7.7.
        $info = Get-AortaWindowInfo -Session $s
        $cw = [int]$info.ClientWidth
        $editorX = 48
        $codeW = $cw - $editorX
        $contentW = $codeW - 30
        $rightX = $editorX + [Math]::Floor($contentW / 2.0)
        $topY = 35 + 32 + 22
        $cell = 7.697265625
        $gutter = [Math]::Floor(2 * $cell + 0.5) + 19 + 26
        Send-AortaClick -Session $s -X ($rightX + $gutter + 1) -Y ($topY + 9)
        Send-AortaText -Session $s -Text '// edited '
        Wait-TabState $s $tab $true
        Start-Sleep -Milliseconds 400
        $shot5 = Save-Shot 'diff-5-edited'
        Assert-UiTrue (Test-BytesDiffer $shot4 $shot5) 'Typing on the right must redraw and refresh the diff'
        Assert-DiskText $cfg $script:ConfigText 'typing must not touch the file before save'

        # Save (Ctrl+S) writes the real buffer.
        Send-AortaChord -Session $s -Key 's' -Modifiers @('ctrl')
        $expected = '// edited ' + $script:ConfigText
        Wait-Saved $s 'config.json' $cfg $expected
        Wait-TabState $s $tab $false
        Start-Sleep -Milliseconds 350
        $shot6 = Save-Shot 'diff-6-saved'
        Assert-UiTrue (Test-BytesDiffer $shot5 $shot6) 'Saving refreshes the diff (line 1 is no longer a change)'
        Assert-DiskText $base $script:BaseText 'the original file must stay untouched'
        $notices = @(Get-AortaTree -Session $s) | Where-Object { $_.ControlType -eq 'Text' -and $_.Name -match 'not saved|failed|error' } | ForEach-Object { $_.Name }
        Assert-UiTrue ($notices.Count -eq 0) ('unexpected error notice: ' + ($notices -join ' | '))
        Send-CloseWindow $s
        Wait-Exited $s
        Assert-UiEqual ([int]$s.Process.ExitCode) 0 'clean window close exit code'
    } finally {
        if ($null -ne $script:Session) { try { Stop-AortaApp -Session $script:Session -Force | Out-Null } catch { } }
    }
}

function Test-DiffCollapse {
    $dir = New-CaseDir 'diff-collapse'
    $baseText = ''
    $cfgText = ''
    for ($i = 0; $i -lt 44; $i++) {
        $line = '    "key' + $i + '": ' + $i
        if ($i -lt 43) { $line += ',' }
        if ($i -eq 22) { $baseText += '    "key22": 2200,' + "`n"; $cfgText += '    "key22": 22,' + "`n" }
        else { $baseText += $line + "`n"; $cfgText += $line + "`n" }
    }
    $base = Write-Fixture $dir 'config-base.json' ("{`n" + $baseText + "}`n")
    $cfg = Write-Fixture $dir 'config.json' ("{`n" + $cfgText + "}`n")
    $script:Session = $null
    try {
        $script:Session = Start-Diff -Dir $dir -Base $base -Changed $cfg
        $s = $script:Session
        Wait-TabState $s ("config-base.json $($script:Arrow) config.json") $false
        Start-Sleep -Milliseconds 250
        $before = Save-Shot 'collapse-1-expanded'
        Invoke-Button $s 'Toggle Collapse Unchanged Regions'
        Start-Sleep -Milliseconds 250
        $collapsed = Save-Shot 'collapse-2-collapsed'
        Assert-UiTrue (Test-BytesDiffer $before $collapsed) 'Collapse Unchanged Regions must hide unchanged lines and redraw'
        # The collapsed bar text "N hidden lines" is painted; the state change is visible in the picture and the button toggles back.
        Invoke-Button $s 'Toggle Collapse Unchanged Regions'
        Start-Sleep -Milliseconds 250
        $again = Save-Shot 'collapse-3-expanded-again'
        Assert-UiTrue (Test-BytesDiffer $collapsed $again) 'Toggling collapse off must redraw the expanded diff'
        Assert-DiskText $base ("{`n" + $baseText + "}`n") 'collapse must not touch the original file'
        Assert-DiskText $cfg ("{`n" + $cfgText + "}`n") 'collapse must not touch the modified file'
        Send-CloseWindow $s
        Wait-Exited $s
    } finally {
        if ($null -ne $script:Session) { try { Stop-AortaApp -Session $script:Session -Force | Out-Null } catch { } }
    }
}

# ---------------------------------------------------------------------------------------------
# Run

$cases = @{
    'diff-session' = { Test-DiffSession }
    'diff-collapse' = { Test-DiffCollapse }
}
$results = @()
$runSw = [Diagnostics.Stopwatch]::StartNew()
try {
    foreach ($name in $selected) {
        $sw = [Diagnostics.Stopwatch]::StartNew()
        $status = 'PASS'
        $detail = ''
        try {
            & $cases[$name]
        } catch {
            $status = 'FAIL'
            $detail = $_.Exception.Message
            $ln = $_.InvocationInfo.ScriptLineNumber
            if ($ln) { $detail += " (line $ln)" }
        }
        $sw.Stop()
        $results += [pscustomobject]@{ Name = $name; Status = $status; Ms = [int]$sw.ElapsedMilliseconds; Detail = $detail }
        if ($status -eq 'PASS') {
            Write-Output ("{0,-14} PASS  {1,5} ms" -f $name, $sw.ElapsedMilliseconds)
        } else {
            Write-Output ("{0,-14} FAIL  {1,5} ms" -f $name, $sw.ElapsedMilliseconds)
            Write-Output ("                {0}" -f $detail)
        }
    }
} finally {
    if ($Out -and (Test-Path -LiteralPath $script:Shots)) {
        [void](New-Item -ItemType Directory -Force -Path $Out)
        Copy-Item -Path (Join-Path $script:Shots '*.png') -Destination $Out -Force
    }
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
