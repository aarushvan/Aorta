#requires -Version 5.1
<#
Smoke-Editor.ps1 - repeatable smoke tests for disposable Aorta (Blood) editor instances.

Run from anywhere:
    powershell -NoProfile -ExecutionPolicy Bypass -File Aorta\windows\uitest\Smoke-Editor.ps1

What it does:
  * Creates a fresh directory under the current user's TEMP folder for every run and writes
    every fixture inside it. The editor is only ever pointed at files in that directory; a
    sibling sentinel file that is never opened is checked to be byte-identical afterwards.
  * Launches aorta-app.exe with SW_SHOWNOACTIVATE and asserts the instance never becomes the
    foreground window. All input is posted to the started instance's own window handle (or sent
    through that instance's own UI Automation provider); nothing is sent with SendInput.
  * Covers: typing, save, undo/redo, tab switch, find (query, next, shift+enter, no match,
    close) and close (dirty tab prompt Cancel / Don't Save, clean tab close, window close with
    dirty prompt and Save).
  * Stops only the process it started and removes its disposable directory (unless -Keep).

Options:
  -Exe <path>     Editor executable. Default: ..\..\.blood\aorta-app.exe relative to this file.
  -Test <names>   Run only the named cases (typing-save, undo-redo, tab-switch, find, close-tabs,
                  close-window, multi, utf16, signature). Default: all.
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

$script:AllCases = @('signature', 'multi', 'utf16', 'typing-save', 'undo-redo', 'tab-switch', 'find', 'close-tabs', 'close-window')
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
$script:Root = Join-Path ([IO.Path]::GetTempPath()) "aorta-uitest-$stamp"
[void](New-Item -ItemType Directory -Force -Path $script:Root)
$script:SentinelPath = Join-Path $script:Root 'sentinel-not-opened.txt'
$script:SentinelText = "belongs to the user; must never be opened or rewritten`n"
[IO.File]::WriteAllText($script:SentinelPath, $script:SentinelText, $script:Utf8)

$script:OneInitial = "alpha one`n"
$script:TwoInitial = "beta two`nsecond line`nthird second`n"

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
    <# Starts a fresh non-activating instance on fixture files and waits for its first title. #>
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
    <# The editor must never be the foreground window; it was launched with SW_SHOWNOACTIVATE. #>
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

function Wait-TabGone {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$TabName, [int]$TimeoutMs = 5000)
    [void](Wait-UiUntil -TimeoutMs $TimeoutMs -What "tab [$TabName] to close" -Condition {
        $n = Find-AortaNode -Session $Session -Name $TabName -ControlType Button -AllowMissing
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
    <# Posts the standard title-bar close request (WM_CLOSE) to the session window only. #>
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

# ---------------------------------------------------------------------------------------------
# Cases
# ---------------------------------------------------------------------------------------------

function Test-Signature {
    $dir = New-CaseDir 'signature'
    $body = "add(1)`nfn add(x: u64, y: u64) -> u64 { x + y }"
    $path = Write-Fixture $dir 'signature.blood' $body
    $s = $null
    try {
        $s = Start-Editor -Dir $dir -Files @($path)
        Send-AortaKey -Session $s -Key 'End'
        Send-AortaKey -Session $s -Key 'Left'
        Wait-StatusText $s 'Ln 1, Col 6'
        Send-AortaChord -Session $s -Key 'Space' -Modifiers @('ctrl','shift')
        $active = "add $([char]0xB7) argument 1"
        try { Wait-StatusText $s $active } catch {
            Write-Output ((Get-AortaTree -Session $s | ForEach-Object Name) -join ' | ')
            throw
        }
        Send-AortaText -Session $s -Text ','
        $second = "add $([char]0xB7) argument 2"
        Wait-StatusText $s $second
        Send-AortaKey -Session $s -Key 'Escape'
        Wait-NodeGone $s $second
        Assert-DiskText $path $body 'signature help leaves file unchanged'
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}

function Test-Multi {
    $dir = New-CaseDir 'multi'
    $path = Write-Fixture $dir 'multi.txt' 'red green red'
    $s = $null
    try {
        $s = Start-Editor -Dir $dir -Files @($path)
        Send-AortaChord -Session $s -Key 'd' -Modifiers @('ctrl')
        Send-AortaChord -Session $s -Key 'd' -Modifiers @('ctrl')
        Wait-StatusText $s '2 selections'
        Send-AortaText -Session $s -Text 'X'
        Wait-TabState $s 'multi.txt' $true
        Send-AortaChord -Session $s -Key 's' -Modifiers @('ctrl')
        Wait-Saved $s 'multi.txt' $path 'X green X'
        Send-AortaChord -Session $s -Key 'z' -Modifiers @('ctrl')
        Wait-TabState $s 'multi.txt' $true
        Send-AortaChord -Session $s -Key 's' -Modifiers @('ctrl')
        Wait-Saved $s 'multi.txt' $path 'red green red'
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}

function Test-Utf16 {
    $dir = New-CaseDir 'utf16'
    $path = Join-Path $dir 'unicode.txt'
    $enc = [Text.Encoding]::BigEndianUnicode
    $body = "a`r`n" + [char]0x754C
    [IO.File]::WriteAllText($path,$body,$enc)
    $s = $null
    try {
        $s = Start-Editor -Dir $dir -Files @($path)
        Wait-StatusText $s 'UTF-16 BE'
        Send-AortaText -Session $s -Text 'X'
        Wait-TabState $s 'unicode.txt' $true
        Send-AortaChord -Session $s -Key 's' -Modifiers @('ctrl')
        Wait-TabState $s 'unicode.txt' $false
        Assert-UiEqual ([Convert]::ToBase64String([IO.File]::ReadAllBytes($path))) ([Convert]::ToBase64String($enc.GetPreamble() + $enc.GetBytes("X$body"))) 'UTF-16 bytes'
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}

function Test-TypingSave {
    $dir = New-CaseDir 'typing-save'
    $one = Write-Fixture $dir 'one.txt' $script:OneInitial
    $two = Write-Fixture $dir 'two.txt' $script:TwoInitial
    $s = $null
    try {
        $s = Start-Editor -Dir $dir -Files @($one, $two)
        Assert-UiEqual (Get-Title $s) 'two.txt - Aorta' 'initial active title'
        Wait-TabState $s 'one.txt' $false
        Wait-TabState $s 'two.txt' $false
        Wait-StatusText $s 'Ln 1, Col 1'

        # Typing at the caret through posted WM_CHAR.
        Send-AortaText -Session $s -Text 'XYZ'
        Wait-StatusText $s 'Ln 1, Col 4'
        Wait-TabState $s 'two.txt' $true
        Assert-NoForeground $s
        Assert-DiskText $two $script:TwoInitial 'unsaved typing must not touch the file'
        Assert-DiskText $one $script:OneInitial 'inactive file must stay untouched'

        # Ctrl+S through the attached-thread keyboard state; the editor must save active tab only.
        Send-AortaChord -Session $s -Key 's' -Modifiers @('ctrl')
        $expectedTwo = "XYZbeta two`nsecond line`nthird second`n"
        Wait-Saved $s 'two.txt' $two $expectedTwo
        Wait-TabState $s 'two.txt' $false
        Wait-TabState $s 'one.txt' $false
        Assert-DiskText $two $expectedTwo 'two.txt after save'
        Assert-DiskText $one $script:OneInitial 'one.txt after saving two.txt'
        $notices = @(Get-AortaTree -Session $s) | Where-Object { $_.ControlType -eq 'Text' -and $_.Name -match 'not saved|failed|error' } | ForEach-Object { $_.Name }
        Assert-UiTrue ($notices.Count -eq 0) ('save reported an error notice: ' + ($notices -join ' | '))
        Wait-Title $s 'two.txt - Aorta'
    } finally { Stop-Editor $s }
}

function Test-UndoRedo {
    $dir = New-CaseDir 'undo-redo'
    $one = Write-Fixture $dir 'one.txt' $script:OneInitial
    $s = $null
    try {
        $s = Start-Editor -Dir $dir -Files @($one)
        Wait-TabState $s 'one.txt' $false
        Wait-StatusText $s 'Ln 1, Col 1'

        # A run of typed characters is one undo step.
        Send-AortaText -Session $s -Text 'abc'
        Wait-StatusText $s 'Ln 1, Col 4'
        Wait-TabState $s 'one.txt' $true
        Assert-DiskText $one $script:OneInitial 'typing before undo'

        Send-AortaChord -Session $s -Key 'z' -Modifiers @('ctrl')
        Wait-StatusText $s 'Ln 1, Col 1'
        Wait-TabState $s 'one.txt' $false
        Assert-DiskText $one $script:OneInitial 'undo must not write the file'

        Send-AortaChord -Session $s -Key 'y' -Modifiers @('ctrl')
        Wait-StatusText $s 'Ln 1, Col 4'
        Wait-TabState $s 'one.txt' $true
        Assert-DiskText $one $script:OneInitial 'redo must not write the file'

        Send-AortaChord -Session $s -Key 'z' -Modifiers @('ctrl')
        Wait-StatusText $s 'Ln 1, Col 1'
        Wait-TabState $s 'one.txt' $false
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}

function Test-TabSwitch {
    $dir = New-CaseDir 'tab-switch'
    $one = Write-Fixture $dir 'one.txt' $script:OneInitial
    $two = Write-Fixture $dir 'two.txt' $script:TwoInitial
    $s = $null
    try {
        $s = Start-Editor -Dir $dir -Files @($one, $two)
        Assert-UiEqual (Get-Title $s) 'two.txt - Aorta' 'initial active title'

        # Tab buttons are invoked through the editor's own UI Automation provider.
        Invoke-Button $s 'one.txt'
        Wait-Title $s 'one.txt - Aorta'
        Wait-StatusText $s 'Ln 1, Col 1'
        Send-AortaText -Session $s -Text 'ONE'
        Wait-StatusText $s 'Ln 1, Col 4'
        Wait-TabState $s 'one.txt' $true
        Wait-TabState $s 'two.txt' $false

        Invoke-Button $s 'two.txt'
        Wait-Title $s 'two.txt - Aorta'
        Wait-StatusText $s 'Ln 1, Col 1'
        Send-AortaText -Session $s -Text 'TWO'
        Wait-StatusText $s 'Ln 1, Col 4'
        Wait-TabState $s 'two.txt' $true

        # Save while two.txt is active: only two.txt may change on disk.
        Send-AortaChord -Session $s -Key 's' -Modifiers @('ctrl')
        $expectedTwo = "TWObeta two`nsecond line`nthird second`n"
        Wait-Saved $s 'two.txt' $two $expectedTwo
        Wait-TabState $s 'two.txt' $false
        Wait-TabState $s 'one.txt' $true
        Assert-DiskText $two $expectedTwo 'two.txt after save'
        Assert-DiskText $one $script:OneInitial 'one.txt must still hold its unsaved edit on disk'

        # Back to one.txt: its edit and caret are still there; now save it.
        Invoke-Button $s 'one.txt'
        Wait-Title $s 'one.txt - Aorta'
        Wait-StatusText $s 'Ln 1, Col 4'
        Send-AortaChord -Session $s -Key 's' -Modifiers @('ctrl')
        $expectedOne = "ONEalpha one`n"
        Wait-Saved $s 'one.txt' $one $expectedOne
        Wait-TabState $s 'one.txt' $false
        Assert-DiskText $one $expectedOne 'one.txt after save'
        Assert-DiskText $two $expectedTwo 'two.txt after switching back'
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}

function Test-Find {
    $dir = New-CaseDir 'find'
    $one = Write-Fixture $dir 'one.txt' $script:OneInitial
    $two = Write-Fixture $dir 'two.txt' $script:TwoInitial
    $s = $null
    try {
        $s = Start-Editor -Dir $dir -Files @($one, $two)
        Assert-UiEqual (Get-Title $s) 'two.txt - Aorta' 'initial active title'

        # Ctrl+F opens the in-window find bar and focuses its query field. VS Code seeds the
        # query with the word at the caret, so the caret at the start of "beta two" gives "beta".
        Send-AortaChord -Session $s -Key 'f' -Modifiers @('ctrl')
        $field = Wait-Node $s 'Find' 'Edit'
        Assert-UiEqual ([string]$field.Value) 'beta' 'find query starts with the word at the caret'
        [void](Wait-Node $s 'Next Match (F3)' 'Button')
        [void](Wait-Node $s 'Close (Escape)' 'Button')

        # Clear the seeded word (the find field does not auto-select the seed yet, so typing
        # would append), then type in the focused query field: a missing word shows the
        # no-match notice without touching the document.
        foreach ($n in 1..4) { Send-AortaKey -Session $s -Key 'Backspace' }
        [void](Wait-UiUntil -TimeoutMs 5000 -What 'find query cleared after seed' -Condition {
            $f = Find-AortaNode -Session $s -Name 'Find' -ControlType 'Edit' -AllowMissing
            if ($null -ne $f -and [string]$f.Value -eq '') { return $f }
            return $false
        })
        Send-AortaText -Session $s -Text 'zzz'
        [void](Wait-UiUntil -TimeoutMs 5000 -What 'find query zzz' -Condition {
            $f = Find-AortaNode -Session $s -Name 'Find' -ControlType 'Edit' -AllowMissing
            if ($null -ne $f -and [string]$f.Value -ceq 'zzz') { return $f }
            return $false
        })
        [void](Wait-Node $s 'No results' 'Text')
        Wait-TabState $s 'two.txt' $false

        # Clear the query with Backspace (still focused), then search for a word that occurs twice.
        Send-AortaKey -Session $s -Key 'Backspace'
        Send-AortaKey -Session $s -Key 'Backspace'
        Send-AortaKey -Session $s -Key 'Backspace'
        [void](Wait-UiUntil -TimeoutMs 5000 -What 'find query cleared' -Condition {
            $f = Find-AortaNode -Session $s -Name 'Find' -ControlType 'Edit' -AllowMissing
            if ($null -ne $f -and [string]$f.Value -eq '') { return $f }
            return $false
        })
        Send-AortaText -Session $s -Text 'second'
        [void](Wait-UiUntil -TimeoutMs 5000 -What 'find query second' -Condition {
            $f = Find-AortaNode -Session $s -Name 'Find' -ControlType 'Edit' -AllowMissing
            if ($null -ne $f -and [string]$f.Value -ceq 'second') { return $f }
            return $false
        })
        Wait-StatusText $s 'Ln 2, Col 7 (6 selected)'
        Wait-TabState $s 'two.txt' $false

        # Next button -> second match (selection ends at column 13); Shift+Enter -> previous
        # match; Next again; Enter wraps forward to the first match. A find match stays selected,
        # so VS Code's single-range status text (editorStatus.ts nlsSingleSelectionRange) carries
        # the selected-character count after each step.
        Invoke-Button $s 'Next Match (F3)'
        Wait-StatusText $s 'Ln 3, Col 13 (6 selected)'
        Send-AortaKey -Session $s -Key 'Enter' -Modifiers @('shift')
        Wait-StatusText $s 'Ln 2, Col 7 (6 selected)'
        Invoke-Button $s 'Next Match (F3)'
        Wait-StatusText $s 'Ln 3, Col 13 (6 selected)'
        Send-AortaKey -Session $s -Key 'Enter'
        Wait-StatusText $s 'Ln 2, Col 7 (6 selected)'
        # Close the bar with its Close button; the document and disk are untouched.
        Invoke-Button $s 'Close (Escape)'
        Wait-NodeGone $s 'Find' 'Edit'
        Wait-NodeGone $s 'Next Match (F3)' 'Button'
        Wait-TabState $s 'two.txt' $false
        Wait-TabState $s 'one.txt' $false
        Assert-DiskText $two $script:TwoInitial 'two.txt after find'
        Assert-DiskText $one $script:OneInitial 'one.txt after find'
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}

function Test-CloseTabs {
    $dir = New-CaseDir 'close-tabs'
    $one = Write-Fixture $dir 'one.txt' $script:OneInitial
    $two = Write-Fixture $dir 'two.txt' $script:TwoInitial
    $s = $null
    try {
        $s = Start-Editor -Dir $dir -Files @($one, $two)
        Assert-UiEqual (Get-Title $s) 'two.txt - Aorta' 'initial active title'

        # Make two.txt dirty; closing it must ask in-window, not quit or write.
        Send-AortaText -Session $s -Text 'Q'
        Wait-StatusText $s 'Ln 1, Col 2'
        Wait-TabState $s 'two.txt' $true
        [void](Invoke-AortaNode -Session $s -Node (Get-CloseButton -Session $s -TabName 'two.txt'))
        [void](Wait-Node $s 'Do you want to save the changes you made to two.txt?' 'Text')
        [void](Wait-Node $s 'Save' 'Button')
        [void](Wait-Node $s "Don't Save" 'Button')
        [void](Wait-Node $s 'Cancel' 'Button')
        $s.Process.Refresh()
        Assert-UiTrue (-not $s.Process.HasExited) 'dirty close prompt must keep the editor running'
        Assert-DiskText $two $script:TwoInitial 'prompt alone must not write two.txt'

        # Cancel keeps the tab and its dirty state, and closes the bar.
        Invoke-Button $s 'Cancel'
        Wait-NodeGone $s 'Do you want to save the changes you made to two.txt?' 'Text'
        Wait-TabState $s 'two.txt' $true
        Assert-UiEqual (Get-Title $s) 'two.txt - Aorta' 'title after Cancel'

        # Don't Save drops the tab without writing the file; one.txt becomes active.
        [void](Invoke-AortaNode -Session $s -Node (Get-CloseButton -Session $s -TabName 'two.txt'))
        [void](Wait-Node $s 'Do you want to save the changes you made to two.txt?' 'Text')
        Invoke-Button $s "Don't Save"
        Wait-TabGone $s 'two.txt'
        Wait-Title $s 'one.txt - Aorta'
        Assert-DiskText $two $script:TwoInitial "two.txt after Don't Save"
        Assert-DiskText $one $script:OneInitial 'one.txt after dropping two.txt'

        # Closing the clean last tab needs no prompt and leaves the empty editor.
        [void](Invoke-AortaNode -Session $s -Node (Get-CloseButton -Session $s -TabName 'one.txt'))
        Wait-TabGone $s 'one.txt'
        Wait-Title $s 'Aorta'
        [void](Wait-Node $s 'Open File' 'Button')
        $s.Process.Refresh()
        Assert-UiTrue (-not $s.Process.HasExited) 'closing tabs must not quit the editor'

        # With no tabs and nothing dirty, WM_CLOSE ends the process gracefully with code 0.
        Send-CloseWindow $s
        Wait-Exited $s
        Assert-UiEqual ([int]$s.Process.ExitCode) 0 'clean window close exit code'
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}

function Test-CloseWindow {
    $dir = New-CaseDir 'close-window'
    $one = Write-Fixture $dir 'one.txt' $script:OneInitial
    $s = $null
    try {
        $s = Start-Editor -Dir $dir -Files @($one)
        Send-AortaText -Session $s -Text 'ZZ'
        Wait-StatusText $s 'Ln 1, Col 3'
        Wait-TabState $s 'one.txt' $true

        # WM_CLOSE with unsaved work shows the closing bar instead of dropping data.
        Send-CloseWindow $s
        [void](Wait-Node $s 'Do you want to save the changes you made to one.txt?' 'Text')
        [void](Wait-Node $s 'Save' 'Button')
        $s.Process.Refresh()
        Assert-UiTrue (-not $s.Process.HasExited) 'window close with unsaved work must wait in the closing bar'
        Assert-DiskText $one $script:OneInitial 'closing bar alone must not write one.txt'

        # Choosing Save in the bar writes the file and then exits with code 0.
        Invoke-Button $s 'Save'
        Wait-Exited $s
        Assert-UiEqual ([int]$s.Process.ExitCode) 0 'saved window close exit code'
        Assert-DiskText $one "ZZalpha one`n" 'one.txt after Save-then-close'
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}

# ---------------------------------------------------------------------------------------------
# Runner
# ---------------------------------------------------------------------------------------------

$cases = [ordered]@{
    'signature'    = { Test-Signature }
    'multi'        = { Test-Multi }
    'utf16'        = { Test-Utf16 }
    'typing-save'  = { Test-TypingSave }
    'undo-redo'    = { Test-UndoRedo }
    'tab-switch'   = { Test-TabSwitch }
    'find'         = { Test-Find }
    'close-tabs'   = { Test-CloseTabs }
    'close-window' = { Test-CloseWindow }
}

$results = New-Object System.Collections.Generic.List[object]
$runSw = [System.Diagnostics.Stopwatch]::StartNew()
Write-Output ("Aorta editor UI smoke | exe={0} | pid-host={1}" -f $script:Exe, $PID)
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
            Write-Output ("{0,-13} PASS  {1,5} ms" -f $name, $sw.ElapsedMilliseconds)
        } else {
            Write-Output ("{0,-13} FAIL  {1,5} ms" -f $name, $sw.ElapsedMilliseconds)
            Write-Output ("                {0}" -f $detail)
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
