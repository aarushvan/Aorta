#requires -Version 5.1
<#
Smoke-Find.ps1 - repeatable in-file Find and Replace UI smoke tests for disposable Aorta (Blood) editor instances.

Run from anywhere:
    powershell -NoProfile -ExecutionPolicy Bypass -File Aorta\windows\uitest\Smoke-Find.ps1

What it does:
  * Creates a fresh directory under the current user's TEMP folder for every run and writes
    every fixture inside it. The editor is only ever pointed at files in that directory; a
    sibling sentinel file that is never opened is checked to be byte-identical afterwards.
  * Launches aorta-app.exe with SW_SHOWNOACTIVATE and asserts the instance never becomes the
    foreground window. All input is posted to the started instance's own window handle (or sent
    through that instance's own UI Automation provider); nothing is sent with SendInput.
  * Covers: Ctrl+F query + Enter forward / wrap / Shift+Enter backward navigation; no-match
    status message and clearing on Escape; Ctrl+H Replace and Replace all producing exact UTF-8
    bytes after Ctrl+S; Escape closing the bar and returning focus to document editing.
  * Stops only the process it started and removes its disposable directory (unless -Keep).

Options:
  -Exe <path>     Editor executable. Default: ..\..\.blood\aorta-app.exe relative to this file.
  -Test <names>   Run only the named cases (find-nav, find-no-match, find-replace-bytes). Default: all.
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

$script:AllCases = @('find-nav', 'find-no-match', 'find-replace-bytes')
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
$script:Root = Join-Path ([IO.Path]::GetTempPath()) "aorta-uitest-find-$stamp"
[void](New-Item -ItemType Directory -Force -Path $script:Root)
$script:SentinelPath = Join-Path $script:Root 'sentinel-not-opened.txt'
$script:SentinelText = "belongs to the user; must never be opened or rewritten`n"
[IO.File]::WriteAllText($script:SentinelPath, $script:SentinelText, $script:Utf8)

$script:NavInitial     = "alpha needle`nbeta needle`ngamma needle`nend`n"
$script:NoMatchInitial = "one two three`nfour five six`n"
$script:ReplaceInitial = "cat one`nbeta cat`ngamma cat`n"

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
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$FileName, [Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][AllowEmptyString()][string]$ExpectedText)
    [void](Wait-StatusText -Session $Session -Text "Saved $FileName")
    [void](Wait-AortaFileText -Path $Path -ExpectedText $ExpectedText -TimeoutMs 4000 -What "saved bytes of $FileName")
}

function Wait-FieldValue {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)][AllowEmptyString()][string]$Expected, [int]$TimeoutMs = 5000)
    [void](Wait-UiUntil -TimeoutMs $TimeoutMs -What "field [$Name] value [$Expected]" -Condition {
        $f = Find-AortaNode -Session $Session -Name $Name -ControlType 'Edit' -AllowMissing
        if ($null -ne $f -and [string]$f.Value -ceq $Expected) { return $f }
        return $false
    })
}

function Invoke-Button {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$Name)
    $node = Wait-Node -Session $Session -Name $Name -ControlType Button
    [void](Invoke-AortaNode -Session $Session -Node $node)
}

# ---------------------------------------------------------------------------------------------
# Cases
# ---------------------------------------------------------------------------------------------

function Test-FindNav {
    $dir = New-CaseDir 'find-nav'
    $file = Write-Fixture $dir 'nav.txt' $script:NavInitial
    $s = $null
    try {
        $s = Start-Editor -Dir $dir -Files @($file)
        Wait-TabState $s 'nav.txt' $false
        Wait-StatusText $s 'Ln 1, Col 1'

        # Ctrl+F opens the Find widget; VS Code 1.151 seedSearchStringFromSelection = always
        # seeds the word under the caret (Ln 1, Col 1 is "alpha").
        Send-AortaChord -Session $s -Key 'f' -Modifiers @('ctrl')
        $field = Wait-Node $s 'Find' 'Edit'
        Assert-UiEqual ([string]$field.Value) 'alpha' 'Ctrl+F seeds the word under the caret'
        [void](Wait-Node $s 'Close (Escape)' 'Button')
        Assert-UiTrue ($null -eq (Find-AortaNode -Session $s -Name 'Replace (Ctrl+Shift+1)' -ControlType 'Button' -AllowMissing)) 'Ctrl+F must not show Replace button'
        Assert-UiTrue ($null -eq (Find-AortaNode -Session $s -Name 'Replace All (Ctrl+Alt+Enter)' -ControlType 'Button' -AllowMissing)) 'Ctrl+F must not show Replace All button'

        # Clear the seeded word and type the query: it jumps to and selects the first match.
        Send-AortaChord -Session $s -Key 'a' -Modifiers @('ctrl')
        Send-AortaText -Session $s -Text 'needle'
        Wait-FieldValue $s 'Find' 'needle'
        Wait-StatusText $s 'Ln 1, Col 13 (6 selected)'
        Wait-TabState $s 'nav.txt' $false

        # Enter moves forward through each match and wraps back to the first.
        Send-AortaKey -Session $s -Key 'Enter'
        Wait-StatusText $s 'Ln 2, Col 12 (6 selected)'

        Send-AortaKey -Session $s -Key 'Enter'
        Wait-StatusText $s 'Ln 3, Col 13 (6 selected)'

        Send-AortaKey -Session $s -Key 'Enter'
        Wait-StatusText $s 'Ln 1, Col 13 (6 selected)'

        # Shift+Enter moves backward, wrapping to the last match then stepping to the second.
        # Use Send-AortaChord so the host's GetKeyState()-based Shift check sees the modifier.
        Send-AortaChord -Session $s -Key 'Enter' -Modifiers @('shift')
        Wait-StatusText $s 'Ln 3, Col 13 (6 selected)'

        Send-AortaChord -Session $s -Key 'Enter' -Modifiers @('shift')
        Wait-StatusText $s 'Ln 2, Col 12 (6 selected)'

        # Escape closes the Find bar and returns focus to the document editor.
        Send-AortaKey -Session $s -Key 'Escape'
        Wait-NodeGone $s 'Find' 'Edit'
        Wait-NodeGone $s 'Next Match (F3)' 'Button'
        Assert-DiskText $file $script:NavInitial 'navigation must not modify file on disk'

        # Confirm focus returned to editing: typing replaces the selected match in the buffer
        # (marking the tab dirty) without touching disk.
        Send-AortaText -Session $s -Text 'X'
        Wait-TabState $s 'nav.txt' $true
        Wait-StatusText $s 'Ln 2, Col 7'
        Assert-DiskText $file $script:NavInitial 'unsaved edit after Escape must not write disk'
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}

function Test-FindNoMatch {
    $dir = New-CaseDir 'find-no-match'
    $file = Write-Fixture $dir 'sample.txt' $script:NoMatchInitial
    $s = $null
    try {
        $s = Start-Editor -Dir $dir -Files @($file)
        Wait-TabState $s 'sample.txt' $false
        Wait-StatusText $s 'Ln 1, Col 1'

        Send-AortaChord -Session $s -Key 'f' -Modifiers @('ctrl')
        [void](Wait-Node $s 'Find' 'Edit')
        # Replace the seeded word under the caret with the unmatched query.
        Send-AortaChord -Session $s -Key 'a' -Modifiers @('ctrl')
        Send-AortaText -Session $s -Text 'no_such_token'
        Wait-FieldValue $s 'Find' 'no_such_token'
        # The floating widget reports zero matches in its own match-count label (VS Code
        # FindWidget "No results"), not as a status-bar toast.
        [void](Wait-Node $s 'No results' 'Text')
        Wait-TabState $s 'sample.txt' $false

        # Pressing Enter with no matches keeps the "No results" label and leaves the document clean.
        Send-AortaKey -Session $s -Key 'Enter'
        [void](Wait-Node $s 'No results' 'Text')
        Wait-TabState $s 'sample.txt' $false

        # Escape closes the widget; the no-results label goes with it and focus returns to editing.
        Send-AortaKey -Session $s -Key 'Escape'
        Wait-NodeGone $s 'Find' 'Edit'
        Wait-NodeGone $s 'No results' 'Text'
        Wait-TabState $s 'sample.txt' $false
        Assert-DiskText $file $script:NoMatchInitial 'no-match search must not modify file'
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}

function Test-FindReplaceBytes {
    $dir = New-CaseDir 'find-replace-bytes'
    $file = Write-Fixture $dir 'doc.txt' $script:ReplaceInitial
    $s = $null
    try {
        $s = Start-Editor -Dir $dir -Files @($file)
        Wait-TabState $s 'doc.txt' $false
        Wait-StatusText $s 'Ln 1, Col 1'

        # Ctrl+H opens the Replace bar.
        Send-AortaChord -Session $s -Key 'h' -Modifiers @('ctrl')
        $findField = Wait-Node $s 'Find' 'Edit'
        $swapField = Wait-Node $s 'Replace' 'Edit'
        Assert-UiEqual ([string]$findField.Value) '' 'find query starts empty'
        Assert-UiEqual ([string]$swapField.Value) '' 'replace field starts empty'
        [void](Wait-Node $s 'Close (Escape)' 'Button')

        Send-AortaText -Session $s -Text 'cat'
        Wait-FieldValue $s 'Find' 'cat'
        # Replace / Replace All become enabled (and exposed) once a query has matches.
        [void](Wait-Node $s 'Replace (Ctrl+Shift+1)' 'Button')
        [void](Wait-Node $s 'Replace All (Ctrl+Alt+Enter)' 'Button')
        Wait-StatusText $s 'Ln 1, Col 4 (3 selected)'

        # With the replace row open, Tab in the Find input moves straight to the Replace input
        # (the VS Code 1.151 find widget custom Tab order).
        Send-AortaKey -Session $s -Key 'Tab'
        Send-AortaText -Session $s -Text 'dog'
        Wait-FieldValue $s 'Replace' 'dog'

        # Replace-one changes only the first occurrence; Ctrl+S writes exact expected bytes.
        Invoke-Button $s 'Replace (Ctrl+Shift+1)'
        Wait-TabState $s 'doc.txt' $true
        Assert-DiskText $file $script:ReplaceInitial 'unsaved Replace must not write disk'
        Send-AortaChord -Session $s -Key 's' -Modifiers @('ctrl')
        $afterOne = "dog one`nbeta cat`ngamma cat`n"
        Wait-Saved $s 'doc.txt' $file $afterOne
        Wait-TabState $s 'doc.txt' $false

        # Replace-all changes the remaining two occurrences; Ctrl+S writes exact expected bytes.
        Invoke-Button $s 'Replace All (Ctrl+Alt+Enter)'
        Wait-StatusText $s 'Replaced 2'
        Wait-TabState $s 'doc.txt' $true
        Assert-DiskText $file $afterOne 'unsaved Replace all must not write disk'
        Send-AortaChord -Session $s -Key 's' -Modifiers @('ctrl')
        $afterAll = "dog one`nbeta dog`ngamma dog`n"
        Wait-Saved $s 'doc.txt' $file $afterAll
        Wait-TabState $s 'doc.txt' $false

        # Escape closes the Replace bar and returns focus to editing.
        Send-AortaKey -Session $s -Key 'Escape'
        Wait-NodeGone $s 'Replace' 'Edit'
        Wait-NodeGone $s 'Replace All (Ctrl+Alt+Enter)' 'Button'
        Send-AortaText -Session $s -Text '!'
        Wait-TabState $s 'doc.txt' $true
        Assert-DiskText $file $afterAll 'unsaved typing after Escape must not overwrite saved bytes'
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}

# ---------------------------------------------------------------------------------------------
# Runner
# ---------------------------------------------------------------------------------------------

$cases = [ordered]@{
    'find-nav'           = { Test-FindNav }
    'find-no-match'      = { Test-FindNoMatch }
    'find-replace-bytes' = { Test-FindReplaceBytes }
}

$results = New-Object System.Collections.Generic.List[object]
$runSw = [System.Diagnostics.Stopwatch]::StartNew()
Write-Output ("Aorta find UI smoke | exe={0} | pid-host={1}" -f $script:Exe, $PID)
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
            Write-Output ("{0,-19} PASS  {1,5} ms" -f $name, $sw.ElapsedMilliseconds)
        } else {
            Write-Output ("{0,-19} FAIL  {1,5} ms" -f $name, $sw.ElapsedMilliseconds)
            Write-Output ("                      {0}" -f $detail)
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
