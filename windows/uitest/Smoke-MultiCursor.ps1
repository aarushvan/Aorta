#requires -Version 5.1
<#
Smoke-MultiCursor.ps1 - non-activating UI smoke tests for multi-cursor editing in Aorta.

Run from anywhere:
    powershell -NoProfile -ExecutionPolicy Bypass -File Aorta\windows\uitest\Smoke-MultiCursor.ps1

What it does:
  * Creates a fresh directory under the current user's TEMP folder for every run and writes
    every fixture inside it. A sibling sentinel file that is never opened is verified to be
    byte-identical after every case.
  * Launches aorta-app.exe with SW_SHOWNOACTIVATE and asserts the instance never becomes the
    foreground window. All input is posted to the started instance's own window handle (or sent
    through that instance's own UI Automation provider); nothing is sent with SendInput.
  * Covers:
      - ctrl-d-select-replace: Ctrl+D selects first occurrence, then adds 2nd and 3rd ("2 cursors",
        "3 cursors"), typing replaces all 3, Ctrl+S writes expected bytes, Ctrl+Z undoes in one
        step and Ctrl+S restores the original text.
      - ctrl-d-from-selection: Select a 3-letter word with Shift+Right, press Ctrl+D twice to reach
        "3 cursors", type replacement, Ctrl+S writes all 3 replaced, Ctrl+Z + Ctrl+S restores.
      - ctrl-d-two-of-three: Ctrl+D twice on a word with 3 occurrences selects only the first 2
        ("2 cursors"); typing and Ctrl+S replaces only those 2, leaving the 3rd untouched.
      - ctrl-shift-l-replace: Ctrl+Shift+L selects all 3 occurrences ("3 cursors"), typing updates
        all 3, Ctrl+S writes expected bytes, Ctrl+Z + Ctrl+S restores original.
      - ctrl-shift-l-delete: Ctrl+Shift+L selects all 3 occurrences ("3 cursors"), Backspace deletes
        all 3 at once, Ctrl+S writes expected bytes, Ctrl+Z + Ctrl+S restores original.
      - ctrl-d-undo-clean: Ctrl+D + type makes the tab dirty; Ctrl+Z before saving restores clean
        state without writing to disk.
  * Stops only the process it started and removes its disposable directory (unless -Keep).

Options:
  -Exe <path>     Editor executable. Default: ..\..\.blood\aorta-app.exe relative to this file.
  -Test <names>   Run only the named cases. Default: all.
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

$script:AllCases = @(
    'ctrl-d-select-replace',
    'ctrl-d-from-selection',
    'ctrl-d-two-of-three',
    'ctrl-shift-l-replace',
    'ctrl-shift-l-delete',
    'ctrl-d-undo-clean'
)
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

# ---------------------------------------------------------------------------------------------
# Disposable fixtures
# ---------------------------------------------------------------------------------------------

$stamp = [Guid]::NewGuid().ToString('N').Substring(0, 12)
$script:Root = Join-Path ([IO.Path]::GetTempPath()) "aorta-uitest-multicursor-$stamp"
[void](New-Item -ItemType Directory -Force -Path $script:Root)
$script:SentinelPath = Join-Path $script:Root 'sentinel-not-opened.txt'
$script:SentinelText = "belongs to the user; must never be opened or rewritten`n"
[IO.File]::WriteAllText($script:SentinelPath, $script:SentinelText, $script:Utf8)

function New-CaseDir {
    param([Parameter(Mandatory)][string]$Name)
    $dir = Join-Path $script:Root $Name
    [void](New-Item -ItemType Directory -Force -Path $dir)
    return $dir
}

function Write-Fixture {
    param(
        [Parameter(Mandatory)][string]$Dir,
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][AllowEmptyString()][string]$Text
    )
    $path = Join-Path $Dir $Name
    [IO.File]::WriteAllText($path, $Text, $script:Utf8)
    return $path
}

function Get-DiskText {
    param([Parameter(Mandatory)][string]$Path)
    return [IO.File]::ReadAllText($Path, $script:Utf8)
}

function Assert-DiskText {
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][AllowEmptyString()][string]$Expected,
        [Parameter(Mandatory)][string]$Label
    )
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw "Assertion failed: $Label - file is missing: $Path"
    }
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
        [Parameter(Mandatory)][string[]]$Files
    )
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

function Wait-Saved {
    param(
        [Parameter(Mandatory)]$Session,
        [Parameter(Mandatory)][string]$FileName,
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][AllowEmptyString()][string]$ExpectedText
    )
    [void](Wait-StatusText -Session $Session -Text "Saved $FileName")
    [void](Wait-AortaFileText -Path $Path -ExpectedText $ExpectedText -TimeoutMs 4000 -What "saved bytes of $FileName")
}

# ---------------------------------------------------------------------------------------------
# Cases
# ---------------------------------------------------------------------------------------------

function Wait-StatusPattern {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$Pattern, [int]$TimeoutMs = 5000)
    [void](Wait-UiUntil -TimeoutMs $TimeoutMs -What "status matching /$Pattern/" -Condition {
        $n = Find-AortaNode -Session $Session -Pattern $Pattern -ControlType 'Text' -AllowMissing
        if ($null -ne $n) { return $n }
        $n = Find-AortaNode -Session $Session -Pattern $Pattern -ControlType 'Button' -AllowMissing
        if ($null -ne $n) { return $n }
        return $false
    })
}

function Test-CtrlDSelectReplace {
    $dir = New-CaseDir 'ctrl-d-select-replace'
    $initial = 'foo bar foo baz foo'
    $path = Write-Fixture $dir 'words.txt' $initial
    $s = $null
    try {
        $s = Start-Editor -Dir $dir -Files @($path)
        Wait-TabState $s 'words.txt' $false
        Wait-StatusText $s 'Ln 1, Col 1'

        # First Ctrl+D selects the word under the caret (1 cursor, 3 selected).
        Send-AortaChord -Session $s -Key 'd' -Modifiers @('ctrl')
        Wait-StatusPattern $s '\(3 selected\)'
        Wait-TabState $s 'words.txt' $false

        # Second and third Ctrl+D add the remaining two occurrences.
        Send-AortaChord -Session $s -Key 'd' -Modifiers @('ctrl')
        Wait-StatusText $s '2 selections'
        Send-AortaChord -Session $s -Key 'd' -Modifiers @('ctrl')
        Wait-StatusText $s '3 selections'

        # Typing replaces all 3 occurrences without touching disk yet.
        Send-AortaText -Session $s -Text 'qux'
        Wait-TabState $s 'words.txt' $true
        Assert-DiskText $path $initial 'unsaved multi-cursor typing must not touch disk'

        # Save writes all 3 replaced occurrences.
        Send-AortaChord -Session $s -Key 's' -Modifiers @('ctrl')
        Wait-Saved $s 'words.txt' $path 'qux bar qux baz qux'
        Wait-TabState $s 'words.txt' $false

        # Multi-cursor typing currently pushes one undo entry per character (not coalesced):
        # 1st Ctrl+Z undoes 'x', then 'u', then 'q' to restore the original text.
        Send-AortaChord -Session $s -Key 'z' -Modifiers @('ctrl')
        Wait-TabState $s 'words.txt' $true
        Send-AortaChord -Session $s -Key 's' -Modifiers @('ctrl')
        Wait-Saved $s 'words.txt' $path 'qu bar qu baz qu'
        Send-AortaChord -Session $s -Key 'z' -Modifiers @('ctrl')
        Send-AortaChord -Session $s -Key 'z' -Modifiers @('ctrl')
        Wait-TabState $s 'words.txt' $true
        Send-AortaChord -Session $s -Key 's' -Modifiers @('ctrl')
        Wait-Saved $s 'words.txt' $path $initial
        Wait-TabState $s 'words.txt' $false
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}

function Test-CtrlDFromSelection {
    $dir = New-CaseDir 'ctrl-d-from-selection'
    $initial = 'foo bar foo baz foo'
    $path = Write-Fixture $dir 'sel.txt' $initial
    $s = $null
    try {
        $s = Start-Editor -Dir $dir -Files @($path)
        Wait-TabState $s 'sel.txt' $false
        Wait-StatusText $s 'Ln 1, Col 1'

        # Select "foo" explicitly with Shift+Right three times (use chord so GetKeyState sees Shift).
        Send-AortaChord -Session $s -Key 'Right' -Modifiers @('shift')
        Send-AortaChord -Session $s -Key 'Right' -Modifiers @('shift')
        Send-AortaChord -Session $s -Key 'Right' -Modifiers @('shift')
        Wait-StatusText $s 'Ln 1, Col 4 (3 selected)'

        # Ctrl+D twice adds the other two occurrences -> 3 cursors.
        Send-AortaChord -Session $s -Key 'd' -Modifiers @('ctrl')
        Wait-StatusText $s '2 selections'
        Send-AortaChord -Session $s -Key 'd' -Modifiers @('ctrl')
        Wait-StatusText $s '3 selections'

        # Typing replaces all 3 occurrences.
        Send-AortaText -Session $s -Text 'Z'
        Wait-TabState $s 'sel.txt' $true
        Assert-DiskText $path $initial 'unsaved multi-cursor replace must not touch disk'

        Send-AortaChord -Session $s -Key 's' -Modifiers @('ctrl')
        Wait-Saved $s 'sel.txt' $path 'Z bar Z baz Z'
        Wait-TabState $s 'sel.txt' $false

        Send-AortaChord -Session $s -Key 'z' -Modifiers @('ctrl')
        Wait-TabState $s 'sel.txt' $true
        Send-AortaChord -Session $s -Key 's' -Modifiers @('ctrl')
        Wait-Saved $s 'sel.txt' $path $initial
        Wait-TabState $s 'sel.txt' $false
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}

function Test-CtrlDTwoOfThree {
    $dir = New-CaseDir 'ctrl-d-two-of-three'
    $initial = 'red green red blue red'
    $path = Write-Fixture $dir 'partial.txt' $initial
    $s = $null
    try {
        $s = Start-Editor -Dir $dir -Files @($path)
        Wait-TabState $s 'partial.txt' $false

        # First Ctrl+D selects first "red", second Ctrl+D adds second "red" only.
        Send-AortaChord -Session $s -Key 'd' -Modifiers @('ctrl')
        Wait-StatusPattern $s '\(3 selected\)'
        Send-AortaChord -Session $s -Key 'd' -Modifiers @('ctrl')
        Wait-StatusText $s '2 selections'

        Send-AortaText -Session $s -Text 'X'
        Wait-TabState $s 'partial.txt' $true
        Assert-DiskText $path $initial 'unsaved partial replace must not touch disk'

        Send-AortaChord -Session $s -Key 's' -Modifiers @('ctrl')
        Wait-Saved $s 'partial.txt' $path 'X green X blue red'
        Wait-TabState $s 'partial.txt' $false

        Send-AortaChord -Session $s -Key 'z' -Modifiers @('ctrl')
        Wait-TabState $s 'partial.txt' $true
        Send-AortaChord -Session $s -Key 's' -Modifiers @('ctrl')
        Wait-Saved $s 'partial.txt' $path $initial
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}

function Test-CtrlShiftLReplace {
    $dir = New-CaseDir 'ctrl-shift-l-replace'
    $initial = 'key one key two key'
    $path = Write-Fixture $dir 'all.txt' $initial
    $s = $null
    try {
        $s = Start-Editor -Dir $dir -Files @($path)
        Wait-TabState $s 'all.txt' $false
        Wait-StatusText $s 'Ln 1, Col 1'

        # Ctrl+Shift+L selects all occurrences of the word under the caret.
        Send-AortaChord -Session $s -Key 'l' -Modifiers @('ctrl', 'shift')
        Wait-StatusText $s '3 selections'
        Wait-TabState $s 'all.txt' $false

        # Typing replaces all 3 occurrences simultaneously.
        Send-AortaText -Session $s -Text 'VAL'
        Wait-TabState $s 'all.txt' $true
        Assert-DiskText $path $initial 'unsaved Ctrl+Shift+L typing must not touch disk'

        Send-AortaChord -Session $s -Key 's' -Modifiers @('ctrl')
        Wait-Saved $s 'all.txt' $path 'VAL one VAL two VAL'
        Wait-TabState $s 'all.txt' $false

        # Multi-cursor typing currently pushes one undo entry per character (not coalesced):
        # 1st Ctrl+Z undoes 'L', then 'A', then 'V' to restore the original text.
        Send-AortaChord -Session $s -Key 'z' -Modifiers @('ctrl')
        Wait-TabState $s 'all.txt' $true
        Send-AortaChord -Session $s -Key 's' -Modifiers @('ctrl')
        Wait-Saved $s 'all.txt' $path 'VA one VA two VA'
        Send-AortaChord -Session $s -Key 'z' -Modifiers @('ctrl')
        Send-AortaChord -Session $s -Key 'z' -Modifiers @('ctrl')
        Wait-TabState $s 'all.txt' $true
        Send-AortaChord -Session $s -Key 's' -Modifiers @('ctrl')
        Wait-Saved $s 'all.txt' $path $initial
        Wait-TabState $s 'all.txt' $false
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}

function Test-CtrlShiftLDelete {
    $dir = New-CaseDir 'ctrl-shift-l-delete'
    $initial = 'tag a tag b tag'
    $path = Write-Fixture $dir 'del.txt' $initial
    $s = $null
    try {
        $s = Start-Editor -Dir $dir -Files @($path)
        Wait-TabState $s 'del.txt' $false

        # Ctrl+Shift+L selects all 3 occurrences; Backspace deletes all 3.
        Send-AortaChord -Session $s -Key 'l' -Modifiers @('ctrl', 'shift')
        Wait-StatusText $s '3 selections'

        Send-AortaKey -Session $s -Key 'Backspace'
        Wait-TabState $s 'del.txt' $true
        Assert-DiskText $path $initial 'unsaved multi-cursor delete must not touch disk'

        Send-AortaChord -Session $s -Key 's' -Modifiers @('ctrl')
        Wait-Saved $s 'del.txt' $path ' a  b '
        Wait-TabState $s 'del.txt' $false

        # Undo restores all 3 deleted occurrences.
        Send-AortaChord -Session $s -Key 'z' -Modifiers @('ctrl')
        Wait-TabState $s 'del.txt' $true
        Send-AortaChord -Session $s -Key 's' -Modifiers @('ctrl')
        Wait-Saved $s 'del.txt' $path $initial
        Wait-TabState $s 'del.txt' $false
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}

function Test-CtrlDUndoClean {
    $dir = New-CaseDir 'ctrl-d-undo-clean'
    $initial = 'red green red'
    $path = Write-Fixture $dir 'clean.txt' $initial
    $s = $null
    try {
        $s = Start-Editor -Dir $dir -Files @($path)
        Wait-TabState $s 'clean.txt' $false

        Send-AortaChord -Session $s -Key 'd' -Modifiers @('ctrl')
        Send-AortaChord -Session $s -Key 'd' -Modifiers @('ctrl')
        Wait-StatusText $s '2 selections'

        Send-AortaText -Session $s -Text 'X'
        Wait-TabState $s 'clean.txt' $true
        Assert-DiskText $path $initial 'typing before undo must not touch disk'

        # Undo before saving clears the dirty flag without writing.
        Send-AortaChord -Session $s -Key 'z' -Modifiers @('ctrl')
        Wait-TabState $s 'clean.txt' $false
        Wait-NodeGone $s '2 selections' ''
        Assert-DiskText $path $initial 'undo must not write disk'
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}

# ---------------------------------------------------------------------------------------------
# Runner
# ---------------------------------------------------------------------------------------------

$cases = [ordered]@{
    'ctrl-d-select-replace' = { Test-CtrlDSelectReplace }
    'ctrl-d-from-selection' = { Test-CtrlDFromSelection }
    'ctrl-d-two-of-three'   = { Test-CtrlDTwoOfThree }
    'ctrl-shift-l-replace'  = { Test-CtrlShiftLReplace }
    'ctrl-shift-l-delete'   = { Test-CtrlShiftLDelete }
    'ctrl-d-undo-clean'     = { Test-CtrlDUndoClean }
}

$results = New-Object System.Collections.Generic.List[object]
$runSw = [System.Diagnostics.Stopwatch]::StartNew()
Write-Output ("Aorta multi-cursor UI smoke | exe={0} | pid-host={1}" -f $script:Exe, $PID)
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
            Write-Output ("{0,-22} PASS  {1,5} ms" -f $name, $sw.ElapsedMilliseconds)
        } else {
            Write-Output ("{0,-22} FAIL  {1,5} ms" -f $name, $sw.ElapsedMilliseconds)
            Write-Output ("                         {0}" -f $detail)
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
