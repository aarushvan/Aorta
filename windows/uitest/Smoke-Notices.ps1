#requires -Version 5.1
<#
Smoke-Notices.ps1 - repeatable UI smoke tests for notifications, the notification center,
modal questions and hover tooltips in disposable Aorta (Blood) editor instances.

Run from anywhere:
    powershell -NoProfile -ExecutionPolicy Bypass -File Aorta\windows\uitest\Smoke-Notices.ps1

Covers: a save toast with its hover toolbar Clear button; the status bar bell opening the
notification center and Do Not Disturb; the unsaved-changes dialog driven by the keyboard
(Escape cancels, Enter saves); and delayed hover tooltips on the activity bar and the bell.

Options:
  -Exe <path>     Editor executable. Default: ..\..\.blood\aorta-app.exe relative to this file.
  -Test <names>   Run only the named cases (toast, bell, unsaved-keyboard, tooltip). Default: all.
  -List           Print case names and exit.
  -Keep           Keep the disposable directory and print its path.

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

$script:AllCases = @('toast', 'bell', 'unsaved-keyboard', 'tooltip')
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
$stamp = [Guid]::NewGuid().ToString('N').Substring(0, 12)
$script:Root = Join-Path ([IO.Path]::GetTempPath()) "aorta-uitest-notices-$stamp"
[void](New-Item -ItemType Directory -Force -Path $script:Root)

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

function Start-Editor {
    param([Parameter(Mandatory)][string]$Dir, [Parameter(Mandatory)][string[]]$Files)
    $session = Start-AortaApp -Exe $script:Exe -Arguments $Files -WorkingDirectory $Dir -TimeoutMs 20000 -ReadyTimeoutMs 5000 -NoActivate
    try {
        $expected = (Split-Path -Leaf $Files[$Files.Count - 1]) + ' - Aorta'
        Wait-Title -Session $session -Expected $expected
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
    $fg = [AortaUiNative]::GetForegroundWindow()
    if ($fg -eq $Session.Hwnd) { throw "Focus check failed: the editor window (pid $($Session.Pid)) became the foreground window." }
}

function Get-Title { param([Parameter(Mandatory)]$Session) return [string](Get-AortaWindowInfo -Session $Session).Title }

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

function Invoke-Button {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$Name)
    $node = Wait-Node -Session $Session -Name $Name -ControlType Button
    [void](Invoke-AortaNode -Session $Session -Node $node)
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

function Wait-DiskText {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][AllowEmptyString()][string]$Expected, [int]$TimeoutMs = 4000)
    [void](Wait-AortaFileText -Path $Path -ExpectedText $Expected -TimeoutMs $TimeoutMs -What "disk bytes of $Path")
}

function Hover-Node {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)]$Node)
    $pt = Get-AortaNodeClientPoint -Session $Session -Node $Node
    Send-AortaMouseMove -Session $Session -X $pt.X -Y $pt.Y
}

# ---------------------------------------------------------------------------------------------
# Cases
# ---------------------------------------------------------------------------------------------

function Test-Toast {
    $dir = New-CaseDir 'toast'
    $one = Write-Fixture $dir 'one.txt' "alpha one`n"
    $s = $null
    try {
        $s = Start-Editor -Dir $dir -Files @($one)
        Send-AortaText -Session $s -Text 'X'
        Wait-TabState $s 'one.txt' $true
        Send-AortaChord -Session $s -Key 's' -Modifiers @('ctrl')
        $toast = Wait-Node $s 'Saved one.txt' 'Text'
        Wait-DiskText $one "Xalpha one`n"
        # The collapsed toast shows its toolbar on hover: Clear Notification removes it.
        Hover-Node -Session $s -Node $toast
        [void](Wait-Node $s 'Clear Notification' 'Button')
        Invoke-Button $s 'Clear Notification'
        Wait-NodeGone $s 'Saved one.txt' 'Text'
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}

function Test-Bell {
    $dir = New-CaseDir 'bell'
    $one = Write-Fixture $dir 'one.txt' "alpha one`n"
    $s = $null
    try {
        $s = Start-Editor -Dir $dir -Files @($one)
        Send-AortaText -Session $s -Text 'X'
        Send-AortaChord -Session $s -Key 's' -Modifiers @('ctrl')
        [void](Wait-Node $s 'Saved one.txt' 'Text')
        # The bell opens the notification center above the status bar, listing the toast.
        $bell = Wait-Node $s 'Notifications' 'Button'
        [void](Invoke-AortaNode -Session $s -Node $bell)
        [void](Wait-Node $s 'Hide Notifications' 'Button')
        [void](Wait-Node $s 'Notifications' 'Text')
        [void](Wait-Node $s 'Saved one.txt' 'Text')
        # Do Not Disturb silences new notices and hides the center; the bell announces the mode.
        Invoke-Button $s 'Enable Do Not Disturb Mode'
        [void](Wait-Node $s 'Do Not Disturb' 'Button')
        Wait-NodeGone $s 'Hide Notifications' 'Button'
        $bell2 = Wait-Node $s 'Do Not Disturb' 'Button'
        [void](Invoke-AortaNode -Session $s -Node $bell2)
        [void](Wait-Node $s 'Disable Do Not Disturb Mode' 'Button')
        Invoke-Button $s 'Hide Notifications'
        Wait-NodeGone $s 'Hide Notifications' 'Button'
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}

function Test-UnsavedKeyboard {
    $dir = New-CaseDir 'unsaved-keyboard'
    $one = Write-Fixture $dir 'one.txt' "alpha one`n"
    $s = $null
    try {
        $s = Start-Editor -Dir $dir -Files @($one)
        Send-AortaText -Session $s -Text 'Q'
        Wait-TabState $s 'one.txt' $true
        Send-AortaChord -Session $s -Key 'w' -Modifiers @('ctrl')
        [void](Wait-Node $s 'Do you want to save the changes you made to one.txt?' 'Text')
        [void](Wait-Node $s 'Save' 'Button')
        [void](Wait-Node $s "Don't Save" 'Button')
        [void](Wait-Node $s 'Cancel' 'Button')
        # Escape cancels the dialog: the tab and its edits stay.
        Send-AortaKey -Session $s -Key 'Escape'
        Wait-NodeGone $s 'Do you want to save the changes you made to one.txt?' 'Text'
        Wait-TabState $s 'one.txt' $true
        Wait-Title -Session $s -Expected 'one.txt - Aorta'
        # Enter picks the default (Save): the file is written and the tab closes.
        Send-AortaChord -Session $s -Key 'w' -Modifiers @('ctrl')
        [void](Wait-Node $s 'Do you want to save the changes you made to one.txt?' 'Text')
        Send-AortaKey -Session $s -Key 'Enter'
        Wait-NodeGone $s 'Do you want to save the changes you made to one.txt?' 'Text'
        Wait-DiskText $one "Qalpha one`n"
        Wait-Title -Session $s -Expected 'Aorta'
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}

function Test-Tooltip {
    $dir = New-CaseDir 'tooltip'
    $one = Write-Fixture $dir 'one.txt' "alpha one`n"
    $s = $null
    try {
        $s = Start-Editor -Dir $dir -Files @($one)
        # Hovering an activity bar button shows its delayed tooltip.
        $explorer = Wait-Node $s 'Explorer' 'Button'
        Hover-Node -Session $s -Node $explorer
        [void](Wait-Node $s 'Explorer (Ctrl+Shift+E)' 'Text' -TimeoutMs 8000)
        # The status bar bell shows its own tooltip above the 33px bar (the Explorer tip goes).
        $bell = Wait-Node $s 'Notifications' 'Button'
        Hover-Node -Session $s -Node $bell
        [void](Wait-Node $s 'No Notifications' 'Text' -TimeoutMs 8000)
        # Moving away hides the hover without leaving a wake-up timer behind.
        $away = Get-AortaClientPoint -Session $s -X 420 -Y 320
        Send-AortaMouseMove -Session $s -X $away.X -Y $away.Y
        Wait-NodeGone $s 'No Notifications' 'Text' -TimeoutMs 4000
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}

# ---------------------------------------------------------------------------------------------
# Runner
# ---------------------------------------------------------------------------------------------

$cases = [ordered]@{
    'toast'            = { Test-Toast }
    'bell'             = { Test-Bell }
    'unsaved-keyboard' = { Test-UnsavedKeyboard }
    'tooltip'          = { Test-Tooltip }
}

$failed = 0
$passed = 0
$runSw = [System.Diagnostics.Stopwatch]::StartNew()
Write-Output ("Aorta notices UI smoke | exe={0} | pid-host={1}" -f $script:Exe, $PID)
Write-Output ("Disposable fixtures: {0}" -f $script:Root)
try {
    foreach ($name in $selected) {
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        try {
            & $cases[$name]
            $sw.Stop()
            $passed++
            Write-Output ("{0,-18} PASS  {1} ms" -f $name, [int]$sw.ElapsedMilliseconds)
        } catch {
            $sw.Stop()
            $failed++
            $detail = $_.Exception.Message
            $ln = $_.InvocationInfo.ScriptLineNumber
            if ($ln) { $detail += " (line $ln)" }
            Write-Output ("{0,-18} FAIL  {1} ms  {2}" -f $name, [int]$sw.ElapsedMilliseconds, $detail)
        }
    }
} finally {
    if (-not $Keep) { try { Remove-Item -LiteralPath $script:Root -Recurse -Force -ErrorAction SilentlyContinue } catch { } }
    else { Write-Output "Kept: $script:Root" }
}
$runSw.Stop()
Write-Output ("Summary: $passed passed, $failed failed, $($selected.Count) total in $($runSw.ElapsedMilliseconds) ms")
if ($failed -gt 0) { exit 1 }
exit 0
