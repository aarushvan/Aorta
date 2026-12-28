#requires -Version 5.1
<#
Smoke-Replace.ps1 - repeatable replace and undo UI regression tests for disposable Aorta (Blood) editor instances.

Run from anywhere:
    powershell -NoProfile -ExecutionPolicy Bypass -File Aorta\windows\uitest\Smoke-Replace.ps1

What it does:
  * Creates a fresh directory under the current user's TEMP folder for every run and writes
    every fixture inside it. The editor is only ever pointed at files in that directory; a
    sibling sentinel file that is never opened is checked to be byte-identical afterwards.
  * Launches aorta-app.exe with SW_SHOWNOACTIVATE and asserts the instance never becomes the
    foreground window. All input is posted to the started instance's own window handle (or sent
    through that instance's own UI Automation provider); nothing is sent with SendInput.
  * Covers: Ctrl+H replace bar, Replace (single occurrence), Replace all, undo (Ctrl+Z),
    dirty state, and exact UTF-8 bytes on disk after Ctrl+S.
  * Stops only the process it started and removes its disposable directory (unless -Keep).

Options:
  -Exe <path>     Editor executable. Default: ..\..\.blood\aorta-app.exe relative to this file.
  -Test <names>   Run only the named cases (replace-one, replace-all-undo). Default: all.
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

$script:AllCases = @('replace-one', 'replace-all-undo')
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
$script:Root = Join-Path ([IO.Path]::GetTempPath()) "aorta-uitest-replace-$stamp"
[void](New-Item -ItemType Directory -Force -Path $script:Root)
$script:SentinelPath = Join-Path $script:Root 'sentinel-not-opened.txt'
$script:SentinelText = "belongs to the user; must never be opened or rewritten`n"
[IO.File]::WriteAllText($script:SentinelPath, $script:SentinelText, $script:Utf8)

$script:ReplaceOneInitial = "alpha cat`nbeta cat`ngamma cat`n"
$script:ReplaceAllInitial = "foo one`nbar foo`nbaz foo`n"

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

function Invoke-Button {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$Name)
    $node = Wait-Node -Session $Session -Name $Name -ControlType Button
    [void](Invoke-AortaNode -Session $Session -Node $node)
}

function Open-ReplaceBar {
    param(
        [Parameter(Mandatory)]$Session,
        [switch]$AllowExisting
    )
    Send-AortaChord -Session $Session -Key 'h' -Modifiers @('ctrl')
    $findField = Wait-Node $Session 'Find' 'Edit'
    $swapField = Wait-Node $Session 'Replace' 'Edit'
    [void](Wait-Node $Session 'Close (Escape)' 'Button')
    if (-not $AllowExisting) {
        Assert-UiEqual ([string]$findField.Value) '' 'find query starts empty'
        Assert-UiEqual ([string]$swapField.Value) '' 'replace field starts empty'
        # Replace / Replace All are exposed once the typed query has matches.
    }
}

function Set-ReplaceFields {
    param(
        [Parameter(Mandatory)]$Session,
        [Parameter(Mandatory)][string]$Query,
        [Parameter(Mandatory)][string]$Replacement
    )
    Send-AortaText -Session $Session -Text $Query
    Wait-FieldValue $Session 'Find' $Query
    [void](Wait-Node $Session 'Replace (Ctrl+Shift+1)' 'Button')
    [void](Wait-Node $Session 'Replace All (Ctrl+Alt+Enter)' 'Button')

    # With the replace row open, Tab in the Find input moves straight to the Replace input
    # (the VS Code 1.151 find widget custom Tab order).
    Send-AortaKey -Session $Session -Key 'Tab'
    Send-AortaText -Session $Session -Text $Replacement
    Wait-FieldValue $Session 'Replace' $Replacement
}

# ---------------------------------------------------------------------------------------------
# Cases
# ---------------------------------------------------------------------------------------------

function Test-ReplaceOne {
    $dir = New-CaseDir 'replace-one'
    $file = Write-Fixture $dir 'doc.txt' $script:ReplaceOneInitial
    $s = $null
    try {
        $s = Start-Editor -Dir $dir -Files @($file)
        Wait-TabState $s 'doc.txt' $false
        Wait-StatusText $s 'Ln 1, Col 1'

        Open-ReplaceBar $s
        Set-ReplaceFields $s 'cat' 'dog'
        Wait-StatusText $s 'Ln 1, Col 10 (3 selected)'
        Wait-TabState $s 'doc.txt' $false

        # Replace first occurrence only; advances selection to the second match.
        Invoke-Button $s 'Replace (Ctrl+Shift+1)'
        Wait-TabState $s 'doc.txt' $true
        Wait-StatusText $s 'Ln 2, Col 9 (3 selected)'
        Assert-DiskText $file $script:ReplaceOneInitial 'unsaved replace must not write the file'

        # Close the bar so Ctrl+Z targets the document, then undo the single replace.
        Invoke-Button $s 'Close (Escape)'
        Wait-NodeGone $s 'Replace' 'Edit'
        Send-AortaChord -Session $s -Key 'z' -Modifiers @('ctrl')
        Wait-TabState $s 'doc.txt' $false
        Assert-DiskText $file $script:ReplaceOneInitial 'undo after replace must not write the file'

        # Re-open the bar, select the next match (beta cat), replace once, and save to verify exact bytes on disk.
        Open-ReplaceBar $s -AllowExisting
        Wait-FieldValue $s 'Find' 'cat'
        Wait-FieldValue $s 'Replace' 'dog'
        Invoke-Button $s 'Next Match (F3)'
        Wait-StatusText $s 'Ln 2, Col 9 (3 selected)'
        Invoke-Button $s 'Replace (Ctrl+Shift+1)'
        Wait-TabState $s 'doc.txt' $true
        Send-AortaChord -Session $s -Key 's' -Modifiers @('ctrl')
        $expected = "alpha cat`nbeta dog`ngamma cat`n"
        Wait-Saved $s 'doc.txt' $file $expected
        Wait-TabState $s 'doc.txt' $false
        Assert-DiskText $file $expected 'doc.txt after single replace and save'

        Invoke-Button $s 'Close (Escape)'
        Wait-NodeGone $s 'Replace' 'Edit'
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}

function Test-ReplaceAllUndo {
    $dir = New-CaseDir 'replace-all-undo'
    $file = Write-Fixture $dir 'doc.txt' $script:ReplaceAllInitial
    $s = $null
    try {
        $s = Start-Editor -Dir $dir -Files @($file)
        Wait-TabState $s 'doc.txt' $false
        Wait-StatusText $s 'Ln 1, Col 1'

        Open-ReplaceBar $s
        Set-ReplaceFields $s 'foo' 'quux'
        Wait-StatusPattern $s '\(3 selected\)'
        Wait-TabState $s 'doc.txt' $false

        # Replace all occurrences; file on disk remains untouched until Ctrl+S.
        Invoke-Button $s 'Replace All (Ctrl+Alt+Enter)'
        Wait-StatusText $s 'Replaced 3'
        Wait-TabState $s 'doc.txt' $true
        Assert-DiskText $file $script:ReplaceAllInitial 'unsaved replace-all must not write the file'

        # Close the bar so Ctrl+Z targets the document, then undo all 3 replacements in one step.
        Invoke-Button $s 'Close (Escape)'
        Wait-NodeGone $s 'Replace' 'Edit'
        Send-AortaChord -Session $s -Key 'z' -Modifiers @('ctrl')
        Wait-TabState $s 'doc.txt' $false
        Assert-DiskText $file $script:ReplaceAllInitial 'undo after replace-all must not write the file'

        # Re-open the bar, replace all again, and save to verify exact bytes on disk.
        Open-ReplaceBar $s -AllowExisting
        Wait-FieldValue $s 'Find' 'foo'
        Wait-FieldValue $s 'Replace' 'quux'
        Invoke-Button $s 'Replace All (Ctrl+Alt+Enter)'
        Wait-StatusText $s 'Replaced 3'
        Wait-TabState $s 'doc.txt' $true
        Send-AortaChord -Session $s -Key 's' -Modifiers @('ctrl')
        $expected = "quux one`nbar quux`nbaz quux`n"
        Wait-Saved $s 'doc.txt' $file $expected
        Wait-TabState $s 'doc.txt' $false
        Assert-DiskText $file $expected 'doc.txt after replace-all and save'

        Invoke-Button $s 'Close (Escape)'
        Wait-NodeGone $s 'Replace' 'Edit'
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}

# ---------------------------------------------------------------------------------------------
# Runner
# ---------------------------------------------------------------------------------------------

$cases = [ordered]@{
    'replace-one'      = { Test-ReplaceOne }
    'replace-all-undo' = { Test-ReplaceAllUndo }
}

$results = New-Object System.Collections.Generic.List[object]
$runSw = [System.Diagnostics.Stopwatch]::StartNew()
Write-Output ("Aorta replace UI smoke | exe={0} | pid-host={1}" -f $script:Exe, $PID)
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
            Write-Output ("{0,-17} PASS  {1,5} ms" -f $name, $sw.ElapsedMilliseconds)
        } else {
            Write-Output ("{0,-17} FAIL  {1,5} ms" -f $name, $sw.ElapsedMilliseconds)
            Write-Output ("                    {0}" -f $detail)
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
