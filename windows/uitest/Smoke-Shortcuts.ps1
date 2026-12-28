#requires -Version 5.1
<#
Smoke-Shortcuts.ps1 - non-activating UI smoke tests for Keyboard Shortcuts and keyui key resolution.

Run from anywhere:
    powershell -NoProfile -ExecutionPolicy Bypass -File Aorta\windows\uitest\Smoke-Shortcuts.ps1

Covers:
  * chord                 - Ctrl+K waits in the status bar, Ctrl+K Ctrl+S opens the modal, only app
                             commands are listed (no Browser/Chat/inline suggestions).
  * change-restart-reset  - change Save in the modal (double-click row, Ctrl+Alt+S, Enter), the
                             keybindings.json is written in the temp APPDATA, the changed key
                             works at once, still works after a restart, and Reset Keybinding from
                             the row menu restores Ctrl+S.
  * gear-menu             - the activity bar gear menu opens Keyboard Shortcuts.
  * unknown-command       - a VS Code default shortcut for a command the app does not have does
                             nothing and types no character.
  * open-json             - Open Keyboard Shortcuts (JSON) creates keybindings.json with VS
                             Code's comment header, opens it, and an edit on disk applies at once.

All fixtures and APPDATA keybindings files live in one disposable directory under TEMP.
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

$script:AllCases = @('chord', 'change-restart-reset', 'gear-menu', 'unknown-command', 'open-json')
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
$script:Root = Join-Path ([IO.Path]::GetTempPath()) "aorta-uitest-shortcuts-$stamp"
[void](New-Item -ItemType Directory -Force -Path $script:Root)
$script:SentinelPath = Join-Path $script:Root 'sentinel-not-opened.txt'
$script:SentinelText = "belongs to the user; must never be opened or rewritten`n"
[IO.File]::WriteAllText($script:SentinelPath, $script:SentinelText, $script:Utf8)

function New-CaseDir([string]$Name) {
    $dir = Join-Path $script:Root $Name
    [void](New-Item -ItemType Directory -Force -Path $dir)
    return $dir
}

function Write-Fixture([string]$Dir, [string]$Name, [AllowEmptyString()][string]$Text) {
    $path = Join-Path $Dir $Name
    [IO.File]::WriteAllText($path, $Text, $script:Utf8)
    return $path
}

function Get-DiskText([string]$Path) {
    return [IO.File]::ReadAllText($Path, $script:Utf8)
}

function Assert-DiskText([string]$Path, [AllowEmptyString()][string]$Expected, [string]$Label) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "Assertion failed: $Label - file is missing: $Path" }
    $actual = [IO.File]::ReadAllText($Path, $script:Utf8)
    if ($actual -cne $Expected) { throw "Assertion failed: $Label - expected [$Expected], got [$actual]" }
}

function Get-Title($Session) {
    return [string](Get-AortaWindowInfo -Session $Session).Title
}

function Assert-NoForeground($Session) {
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

function Wait-NodeGone {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$Name, [string]$ControlType = '', [int]$TimeoutMs = 5000)
    $find = @{ Session = $Session; Name = $Name; AllowMissing = $true }
    if ($ControlType) { $find.ControlType = $ControlType }
    [void](Wait-UiUntil -TimeoutMs $TimeoutMs -What "UIA node [$Name] to disappear" -Condition {
        $n = Find-AortaNode @find
        return ($null -eq $n)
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

function Start-ShortcutEditor([string]$Dir, [string[]]$Files, [string]$AppData) {
    $session = Start-AortaApp -Exe $script:Exe -Arguments $Files -WorkingDirectory $Dir -TimeoutMs 20000 -ReadyTimeoutMs 5000 -NoActivate -Environment @{ APPDATA = $AppData }
    try {
        Wait-Title -Session $session -Expected ((Split-Path -Leaf $Files[$Files.Count - 1]) + ' - Aorta')
        Assert-NoForeground -Session $session
        return $session
    } catch {
        try { Stop-AortaApp -Session $session -Force | Out-Null } catch { }
        throw
    }
}

function Stop-ShortcutEditor($Session) {
    if ($null -ne $Session) { try { Stop-AortaApp -Session $Session -Force | Out-Null } catch { } }
}

function Send-RightClick($Session, $Node) {
    $pt = Get-AortaNodeClientPoint -Session $Session -Node $Node -OffsetX 80 -OffsetY 2
    $lp = New-UiMouseLParam -X $pt.X -Y $pt.Y
    Post-UiMessage $Session 0x0200 0 $lp 'move'
    Post-UiMessage $Session 0x0204 2 $lp 'right down'
    Post-UiMessage $Session 0x0205 0 $lp 'right up'
    Sync-AortaWindow -Session $Session -SettleMs 250
}

function Open-ShortcutsModal($Session) {
    Send-AortaChord -Session $Session -Key 'k' -Modifiers @('ctrl') -SettleMs 100
    Send-AortaChord -Session $Session -Key 's' -Modifiers @('ctrl') -SettleMs 250
    [void](Wait-Node -Session $Session -Name 'Keyboard Shortcuts' -ControlType 'Text')
    [void](Wait-Node -Session $Session -Name 'Type to search in keybindings' -ControlType 'Edit')
    Assert-NoForeground $Session
}

function Close-ShortcutsModal($Session) {
    Send-AortaKey -Session $Session -Key 'Escape' -SettleMs 250
    Wait-NodeGone -Session $Session -Name 'Keyboard Shortcuts' -ControlType 'Text'
    # Let the deferred focus return to the editor settle before posted text arrives.
    Start-Sleep -Milliseconds 200
}

function Wait-DiskText([string]$Path, [AllowEmptyString()][string]$Expected, [string]$What, [int]$TimeoutMs = 4000) {
    [void](Wait-UiUntil -TimeoutMs $TimeoutMs -What $What -Condition {
        if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $false }
        return ([IO.File]::ReadAllText($Path, $script:Utf8) -ceq $Expected)
    })
}

# ---------------------------------------------------------------------------------------------
# Cases

function Test-Chord {
    $dir = New-CaseDir 'chord'
    $file = Write-Fixture $dir 'alpha.txt' "alpha one`n"
    $appdata = Join-Path $dir 'appdata'
    [void](New-Item -ItemType Directory -Force -Path $appdata)
    $s = $null
    try {
        $s = Start-ShortcutEditor $dir @($file) $appdata
        Send-AortaChord -Session $s -Key 'k' -Modifiers @('ctrl') -SettleMs 150
        [void](Wait-UiUntil -TimeoutMs 3000 -What 'chord waiting status' -Condition {
            $t = Find-AortaNode -Session $s -Name '(Ctrl+K) was pressed. Waiting for second key of chord...' -AllowMissing
            return ($null -ne $t)
        })
        Send-AortaChord -Session $s -Key 's' -Modifiers @('ctrl') -SettleMs 300
        [void](Wait-Node -Session $s -Name 'Keyboard Shortcuts' -ControlType 'Text')
        [void](Wait-Node -Session $s -Name 'Type to search in keybindings' -ControlType 'Edit')
        # Only app commands: Browser/Chat/inline suggestions are not in the list.
        Send-AortaText -Session $s -Text 'Browser:' -SettleMs 300
        $tree = @(Get-AortaTree -Session $s)
        $browserRows = @($tree | Where-Object { $_.ControlType -eq 'Button' -and $_.Name -match '^Browser:' })
        Assert-UiEqual $browserRows.Count 0 'Browser commands must not appear in the app shortcut list'
        $chatRows = @($tree | Where-Object { $_.ControlType -eq 'Button' -and $_.Name -match '^(Chat|Inline Chat|Accept Inline)' })
        Assert-UiEqual $chatRows.Count 0 'Chat and inline suggestion commands must not appear'
        # Clear the query and search Save: the row is present with its command id.
        $clear = Wait-Node -Session $s -Name 'Clear Keybindings Search Input' -ControlType 'Button'
        [void](Invoke-AortaNode -Session $s -Node $clear)
        Send-AortaText -Session $s -Text '@command:workbench.action.files.save' -SettleMs 350
        [void](Wait-Node -Session $s -Name 'Save, workbench.action.files.save' -ControlType 'Button')
        Close-ShortcutsModal $s
        Assert-DiskText $file "alpha one`n" 'opening the modal must not touch the file'
        Assert-NoForeground $s
    } finally { Stop-ShortcutEditor $s }
}

function Test-ChangeRestartReset {
    $dir = New-CaseDir 'change-restart-reset'
    $initial = "alpha one`n"
    $file = Write-Fixture $dir 'alpha.txt' $initial
    $appdata = Join-Path $dir 'appdata'
    $userDir = Join-Path $appdata 'Code\User'
    $kbPath = Join-Path $userDir 'keybindings.json'
    [void](New-Item -ItemType Directory -Force -Path $userDir)
    $s = $null
    try {
        # 1. Change Save from Ctrl+S to Ctrl+Alt+S through the modal.
        $s = Start-ShortcutEditor $dir @($file) $appdata
        Open-ShortcutsModal $s
        Send-AortaText -Session $s -Text '@command:workbench.action.files.save' -SettleMs 350
        $row = Wait-Node -Session $s -Name 'Save, workbench.action.files.save' -ControlType 'Button'
        Send-AortaClick -Session $s -Node $row -DoubleClick -SettleMs 300
        [void](Wait-Node -Session $s -Name 'Press desired key combination and then press ENTER.' -ControlType 'Text')
        Send-AortaChord -Session $s -Key 's' -Modifiers @('ctrl', 'alt') -SettleMs 250
        Send-AortaKey -Session $s -Key 'Enter' -SettleMs 300
        [void](Wait-UiUntil -TimeoutMs 4000 -What 'keybindings.json written' -Condition {
            if (-not (Test-Path -LiteralPath $kbPath -PathType Leaf)) { return $false }
            $t = [IO.File]::ReadAllText($kbPath, $script:Utf8)
            return ($t.Contains('ctrl+alt+s') -and $t.Contains('-workbench.action.files.save'))
        })
        Close-ShortcutsModal $s

        # 2. The changed key works at once; the old default does not save and types no character.
        Send-AortaText -Session $s -Text 'X'
        Send-AortaChord -Session $s -Key 's' -Modifiers @('ctrl') -SettleMs 200
        Assert-DiskText $file $initial 'old Ctrl+S must not save after the override'
        Send-AortaChord -Session $s -Key 's' -Modifiers @('ctrl', 'alt') -SettleMs 250
        Wait-DiskText $kbPath ([IO.File]::ReadAllText($kbPath, $script:Utf8)) 'keybindings still readable'
        $afterChange = "X$initial"
        Wait-DiskText $file $afterChange 'Ctrl+Alt+S saves at once'
        Assert-DiskText $file $afterChange 'X was typed once and Ctrl+Alt+S saved it'
        Stop-ShortcutEditor $s
        $s = $null

        # 3. Restart with the same APPDATA: the changed key still works.
        $s = Start-ShortcutEditor $dir @($file) $appdata
        Send-AortaText -Session $s -Text 'Y'
        Send-AortaChord -Session $s -Key 's' -Modifiers @('ctrl', 'alt') -SettleMs 250
        $afterRestart = "YX$initial"
        Wait-DiskText $file $afterRestart 'Ctrl+Alt+S still saves after restart'
        Assert-NoForeground $s

        # 4. Reset Keybinding from the row context menu at the mouse; Ctrl+S works again.
        Open-ShortcutsModal $s
        Send-AortaText -Session $s -Text '@command:workbench.action.files.save' -SettleMs 350
        $row = Wait-Node -Session $s -Name 'Save, workbench.action.files.save' -ControlType 'Button'
        Send-RightClick $s $row
        $reset = Wait-Node -Session $s -Name 'Reset Keybinding' -ControlType 'Button'
        [void](Invoke-AortaNode -Session $s -Node $reset)
        [void](Wait-UiUntil -TimeoutMs 4000 -What 'keybindings reset' -Condition {
            $t = [IO.File]::ReadAllText($kbPath, $script:Utf8)
            return (-not $t.Contains('ctrl+alt+s') -and -not $t.Contains('-workbench.action.files.save'))
        })
        # Let the app finish applying the reset to its live resolver before closing.
        Start-Sleep -Milliseconds 300
        Close-ShortcutsModal $s
        Send-AortaText -Session $s -Text 'Z'
        Send-AortaChord -Session $s -Key 's' -Modifiers @('ctrl', 'alt') -SettleMs 200
        Assert-DiskText $file $afterRestart 'Ctrl+Alt+S must not save after Reset'
        Send-AortaChord -Session $s -Key 's' -Modifiers @('ctrl') -SettleMs 250
        # The caret stayed after the Y typed in step 3, so Z lands between Y and X.
        $afterReset = "YZX$initial"
        Wait-DiskText $file $afterReset 'Ctrl+S saves again after Reset'
        Assert-NoForeground $s
    } finally { Stop-ShortcutEditor $s }
}

function Test-GearMenu {
    $dir = New-CaseDir 'gear-menu'
    $file = Write-Fixture $dir 'alpha.txt' "alpha one`n"
    $appdata = Join-Path $dir 'appdata'
    [void](New-Item -ItemType Directory -Force -Path $appdata)
    $s = $null
    try {
        $s = Start-ShortcutEditor $dir @($file) $appdata
        [void](Invoke-AortaNode -Session $s -Node (Wait-Node -Session $s -Name 'Manage' -ControlType 'Button'))
        $item = Wait-Node -Session $s -Name 'Keyboard Shortcuts' -ControlType 'Button'
        [void](Invoke-AortaNode -Session $s -Node $item)
        [void](Wait-Node -Session $s -Name 'Keyboard Shortcuts' -ControlType 'Text')
        [void](Wait-Node -Session $s -Name 'Type to search in keybindings' -ControlType 'Edit')
        Close-ShortcutsModal $s
        Assert-NoForeground $s
    } finally { Stop-ShortcutEditor $s }
}

function Test-UnknownCommand {
    $dir = New-CaseDir 'unknown-command'
    $initial = "alpha`n"
    $file = Write-Fixture $dir 'alpha.txt' $initial
    $appdata = Join-Path $dir 'appdata'
    [void](New-Item -ItemType Directory -Force -Path $appdata)
    $s = $null
    try {
        $s = Start-ShortcutEditor $dir @($file) $appdata
        Wait-StatusText $s 'Ln 1, Col 1'
        # Ctrl+Shift+X is Extensions in VS Code; Aorta has no such command, so it does nothing
        # and types no character.
        Send-AortaChord -Session $s -Key 'x' -Modifiers @('ctrl', 'shift') -SettleMs 200
        Wait-StatusText $s 'Ln 1, Col 1'
        Assert-DiskText $file $initial 'unknown command shortcuts type nothing'
        Send-AortaText -Session $s -Text 'Q'
        Wait-StatusText $s 'Ln 1, Col 2'
        Send-AortaChord -Session $s -Key 's' -Modifiers @('ctrl') -SettleMs 250
        $expected = "Q$initial"
        Wait-DiskText $file $expected 'typing still works and Ctrl+S saves'
        Assert-UiEqual ([IO.File]::ReadAllText($file, $script:Utf8)) $expected 'no stray character from unknown shortcuts'
        Assert-NoForeground $s
    } finally { Stop-ShortcutEditor $s }
}

function Test-OpenJson {
    $dir = New-CaseDir 'open-json'
    $initial = "alpha one`n"
    $file = Write-Fixture $dir 'alpha.txt' $initial
    $appdata = Join-Path $dir 'appdata'
    $userDir = Join-Path $appdata 'Code\User'
    $kbPath = Join-Path $userDir 'keybindings.json'
    [void](New-Item -ItemType Directory -Force -Path $appdata)
    $s = $null
    try {
        $s = Start-ShortcutEditor $dir @($file) $appdata
        Open-ShortcutsModal $s
        [void](Invoke-AortaNode -Session $s -Node (Wait-Node -Session $s -Name 'Open Keyboard Shortcuts (JSON)' -ControlType 'Button'))
        Wait-Title -Session $s -Expected 'keybindings.json - Aorta'
        [void](Wait-UiUntil -TimeoutMs 4000 -What 'keybindings.json created with VS Code comment header' -Condition {
            if (-not (Test-Path -LiteralPath $kbPath -PathType Leaf)) { return $false }
            return ([IO.File]::ReadAllText($kbPath, $script:Utf8) -ceq "// Place your key bindings in this file to override the defaults`n[`n]")
        })
        # Let the live watcher register the newly opened file, then edit it on disk: the clean
        # reload applies the binding at once.
        Start-Sleep -Milliseconds 800
        $changed = "// Place your key bindings in this file to override the defaults`n[`n    { `"key`": `"ctrl+alt+s`", `"command`": `"workbench.action.files.save`" }`n]`n"
        [IO.File]::WriteAllText($kbPath, $changed, $script:Utf8)
        [void](Wait-UiUntil -TimeoutMs 5000 -What 'watcher reload of keybindings.json' -Condition {
            $t = Find-AortaNode -Session $s -Name 'Reloaded keybindings.json from disk' -AllowMissing
            return ($null -ne $t)
        })
        Send-AortaChord -Session $s -Key 'w' -Modifiers @('ctrl') -SettleMs 250
        Wait-Title -Session $s -Expected 'alpha.txt - Aorta'
        Send-AortaText -Session $s -Text 'X'
        Send-AortaChord -Session $s -Key 's' -Modifiers @('ctrl', 'alt') -SettleMs 250
        $expected = "X$initial"
        Wait-DiskText $file $expected 'edited keybindings.json applies at once'
        Assert-NoForeground $s
    } finally { Stop-ShortcutEditor $s }
}

# ---------------------------------------------------------------------------------------------
# Runner

$cases = [ordered]@{
    'chord'                 = { Test-Chord }
    'change-restart-reset'  = { Test-ChangeRestartReset }
    'gear-menu'             = { Test-GearMenu }
    'unknown-command'       = { Test-UnknownCommand }
    'open-json'             = { Test-OpenJson }
}

$results = New-Object System.Collections.Generic.List[object]
$runSw = [System.Diagnostics.Stopwatch]::StartNew()
Write-Output ("Aorta shortcuts UI smoke | exe={0} | pid={1}" -f $script:Exe, $PID)
Write-Output ("Disposable fixtures: {0}" -f $script:Root)
try {
    foreach ($name in $selected) {
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $status = 'PASS'
        $detail = ''
        [void](Enter-AortaUiRunLock)
        try {
            & $cases[$name]
            if ((Get-DiskText $script:SentinelPath) -cne $script:SentinelText) { throw 'Sentinel file was modified.' }
        } catch {
            $status = 'FAIL'
            $detail = $_.Exception.Message
            if ($_.InvocationInfo.ScriptLineNumber) { $detail += " (line $($_.InvocationInfo.ScriptLineNumber))" }
        } finally {
            [void](Exit-AortaUiRunLock)
        }
        $sw.Stop()
        $results.Add([pscustomobject]@{ Name = $name; Status = $status; Ms = [int]$sw.ElapsedMilliseconds; Detail = $detail })
        if ($status -eq 'PASS') { Write-Output ("{0,-22} PASS  {1,5} ms" -f $name, $sw.ElapsedMilliseconds) }
        else {
            Write-Output ("{0,-22} FAIL  {1,5} ms" -f $name, $sw.ElapsedMilliseconds)
            Write-Output ("                       {0}" -f $detail)
        }
    }
} finally {
    if (-not $Keep) {
        try { Remove-Item -LiteralPath $script:Root -Recurse -Force -ErrorAction Stop } catch { Write-Warning "Could not remove $($script:Root): $($_.Exception.Message)" }
    } else { Write-Output ("Kept fixtures: {0}" -f $script:Root) }
}
$passed = @($results | Where-Object { $_.Status -eq 'PASS' }).Count
$failed = @($results | Where-Object { $_.Status -eq 'FAIL' }).Count
$runSw.Stop()
Write-Output ("Summary: {0} passed, {1} failed, {2} total in {3} ms" -f $passed, $failed, $results.Count, $runSw.ElapsedMilliseconds)
if ($failed -gt 0) { exit 1 }
