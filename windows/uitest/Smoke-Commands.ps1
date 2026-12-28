#requires -Version 5.1
<#
Smoke-Commands.ps1 - non-activating UI smoke tests for editor commands via Ctrl+Shift+P palette.

Run from anywhere:
    powershell -NoProfile -ExecutionPolicy Bypass -File Aorta\windows\uitest\Smoke-Commands.ps1

What it does:
  * Creates a fresh directory under the current user's TEMP folder for every run and writes
    every fixture inside it. A sibling sentinel file that is never opened is verified to be
    byte-identical after every case.
  * Launches aorta-app.exe with SW_SHOWNOACTIVATE and asserts the instance never becomes the
    foreground window. All input is posted to the started instance's own window handle (or sent
    through that instance's own UI Automation provider); nothing is sent with SendInput.
  * Covers:
      - transform-uppercase: Ctrl+A select all, Transform to Uppercase via palette, dirty before
        save, Ctrl+S writes exact uppercase bytes, Ctrl+Z undo + save restores original.
      - join-lines: Join Lines via palette at caret on line 1, dirty before save, Ctrl+S writes
        exact joined bytes, Ctrl+Z undo + save restores original.
      - trim-trailing: Trim Trailing Whitespace via palette across mixed LF/CRLF lines, checks
        "Trimmed 2 lines" status, dirty before save, Ctrl+S writes exact trimmed bytes.
      - delete-duplicates: Delete Duplicate Lines via palette, dirty before save, Ctrl+S writes
        exact deduplicated bytes preserving first-occurrence order, Ctrl+Z undo + save restores.
      - transpose-letters: Move caret right twice, Transpose Letters via palette, dirty before
        save, Ctrl+S writes exact transposed bytes, Ctrl+Z undo + save restores original.
      - sort-lines-ascending: Sort Lines Ascending via palette on natural-order lines, dirty
        before save, Ctrl+S writes exact sorted bytes.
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
    'transform-uppercase',
    'join-lines',
    'trim-trailing',
    'delete-duplicates',
    'transpose-letters',
    'sort-lines-ascending'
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
$script:Root = Join-Path ([IO.Path]::GetTempPath()) "aorta-uitest-commands-$stamp"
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

function Open-CommandPalette {
    param([Parameter(Mandatory)]$Session)
    Send-AortaChord -Session $Session -Key 'p' -Modifiers @('ctrl', 'shift')
    $field = Wait-Node -Session $Session -Name 'Find' -ControlType 'Edit'
    Assert-UiEqual ([string]$field.Value) '>' 'command palette opens with > prefix'
    Assert-NoForeground -Session $Session
}

function Invoke-PaletteCommand {
    param(
        [Parameter(Mandatory)]$Session,
        [Parameter(Mandatory)][string]$Filter,
        [Parameter(Mandatory)][string]$Title
    )
    Open-CommandPalette -Session $Session
    Send-AortaText -Session $Session -Text $Filter
    $expectedQuery = ">$Filter"
    [void](Wait-UiUntil -TimeoutMs 5000 -What "palette query [$expectedQuery]" -Condition {
        $f = Find-AortaNode -Session $Session -Name 'Find' -ControlType 'Edit' -AllowMissing
        if ($null -ne $f -and [string]$f.Value -ceq $expectedQuery) { return $f }
        return $false
    })
    $row = Wait-UiUntil -TimeoutMs 5000 -What "palette row [$Title]" -Condition {
        $tree = @(Get-AortaTree -Session $Session)
        foreach ($n in $tree) {
            # Rows with a shortcut expose "<Title>, <shortcut>" as their accessible name.
            if ($n.ControlType -eq 'Button' -and ($n.Name -ceq $Title -or $n.Name.StartsWith("$Title, ", [System.StringComparison]::Ordinal))) { return $n }
        }
        return $false
    }
    [void](Invoke-AortaNode -Session $Session -Node $row)
    Wait-NodeGone -Session $Session -Name 'Find' -ControlType 'Edit'
    Assert-NoForeground -Session $Session
}

function Save-AndVerify {
    param(
        [Parameter(Mandatory)]$Session,
        [Parameter(Mandatory)][string]$FileName,
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][AllowEmptyString()][string]$ExpectedText,
        [Parameter(Mandatory)][string]$Label
    )
    Send-AortaChord -Session $Session -Key 's' -Modifiers @('ctrl')
    Wait-Saved $Session $FileName $Path $ExpectedText
    Wait-TabState $Session $FileName $false
    Assert-DiskText $Path $ExpectedText $Label
    Assert-NoForeground $Session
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

function Test-TransformUppercase {
    $dir = New-CaseDir 'transform-uppercase'
    $initial = "hello world`nsecond`n"
    $expected = "HELLO WORLD`nSECOND`n"
    $file = Write-Fixture $dir 'upper.txt' $initial
    $s = $null
    try {
        $s = Start-Editor -Dir $dir -Files @($file)
        Assert-UiEqual (Get-Title $s) 'upper.txt - Aorta' 'initial active title'
        Wait-TabState $s 'upper.txt' $false
        Wait-StatusText $s 'Ln 1, Col 1'

        # Select all so the whole file is transformed.
        Send-AortaChord -Session $s -Key 'a' -Modifiers @('ctrl')
        Wait-StatusPattern $s '\(19 selected\)'

        Invoke-PaletteCommand -Session $s -Filter 'uppercase' -Title 'Transform to Uppercase'

        Wait-TabState $s 'upper.txt' $true
        Assert-DiskText $file $initial 'transform must not write the file before save'
        Save-AndVerify $s 'upper.txt' $file $expected 'upper.txt after Transform to Uppercase'

        # Single Ctrl+Z reverts the whole transform.
        Send-AortaChord -Session $s -Key 'z' -Modifiers @('ctrl')
        Wait-TabState $s 'upper.txt' $true
        Assert-DiskText $file $expected 'undo must not write the file before save'
        Save-AndVerify $s 'upper.txt' $file $initial 'upper.txt after undo and save'
    } finally { Stop-Editor $s }
}

function Test-JoinLines {
    $dir = New-CaseDir 'join-lines'
    $initial = "hello`n  world`nnext`n"
    $expected = "hello world`nnext`n"
    $file = Write-Fixture $dir 'join.txt' $initial
    $s = $null
    try {
        $s = Start-Editor -Dir $dir -Files @($file)
        Assert-UiEqual (Get-Title $s) 'join.txt - Aorta' 'initial active title'
        Wait-TabState $s 'join.txt' $false
        Wait-StatusText $s 'Ln 1, Col 1'

        Invoke-PaletteCommand -Session $s -Filter 'join lines' -Title 'Join Lines'

        Wait-TabState $s 'join.txt' $true
        Assert-DiskText $file $initial 'join must not write the file before save'
        Save-AndVerify $s 'join.txt' $file $expected 'join.txt after Join Lines'

        # Single Ctrl+Z reverts the join.
        Send-AortaChord -Session $s -Key 'z' -Modifiers @('ctrl')
        Wait-TabState $s 'join.txt' $true
        Save-AndVerify $s 'join.txt' $file $initial 'join.txt after undo and save'
    } finally { Stop-Editor $s }
}

function Test-TrimTrailing {
    $dir = New-CaseDir 'trim-trailing'
    $initial = "alpha  `t`nbeta`r`ngamma `r`n"
    $expected = "alpha`nbeta`r`ngamma`r`n"
    $file = Write-Fixture $dir 'trim.txt' $initial
    $s = $null
    try {
        $s = Start-Editor -Dir $dir -Files @($file)
        Assert-UiEqual (Get-Title $s) 'trim.txt - Aorta' 'initial active title'
        Wait-TabState $s 'trim.txt' $false
        Wait-StatusText $s 'Ln 1, Col 1'

        Invoke-PaletteCommand -Session $s -Filter 'trim trailing' -Title 'Trim Trailing Whitespace'

        Wait-StatusText $s 'Trimmed 2 lines'
        Wait-TabState $s 'trim.txt' $true
        Assert-DiskText $file $initial 'trim must not write the file before save'
        Save-AndVerify $s 'trim.txt' $file $expected 'trim.txt after Trim Trailing Whitespace (LF/CRLF preserved)'
    } finally { Stop-Editor $s }
}

function Test-DeleteDuplicates {
    $dir = New-CaseDir 'delete-duplicates'
    $initial = "b`na`nb`nc`na`n"
    $expected = "b`na`nc`n"
    $file = Write-Fixture $dir 'dedupe.txt' $initial
    $s = $null
    try {
        $s = Start-Editor -Dir $dir -Files @($file)
        Assert-UiEqual (Get-Title $s) 'dedupe.txt - Aorta' 'initial active title'
        Wait-TabState $s 'dedupe.txt' $false
        Wait-StatusText $s 'Ln 1, Col 1'

        Invoke-PaletteCommand -Session $s -Filter 'duplicate' -Title 'Delete Duplicate Lines'

        Wait-TabState $s 'dedupe.txt' $true
        Assert-DiskText $file $initial 'dedupe must not write the file before save'
        Save-AndVerify $s 'dedupe.txt' $file $expected 'dedupe.txt after Delete Duplicate Lines'

        # Single Ctrl+Z reverts the deduplication.
        Send-AortaChord -Session $s -Key 'z' -Modifiers @('ctrl')
        Wait-TabState $s 'dedupe.txt' $true
        Save-AndVerify $s 'dedupe.txt' $file $initial 'dedupe.txt after undo and save'
    } finally { Stop-Editor $s }
}

function Test-TransposeLetters {
    $dir = New-CaseDir 'transpose-letters'
    $initial = "abcd`n"
    $expected = "acbd`n"
    $file = Write-Fixture $dir 'transpose.txt' $initial
    $s = $null
    try {
        $s = Start-Editor -Dir $dir -Files @($file)
        Assert-UiEqual (Get-Title $s) 'transpose.txt - Aorta' 'initial active title'
        Wait-TabState $s 'transpose.txt' $false
        Wait-StatusText $s 'Ln 1, Col 1'

        # Move caret between 'b' and 'c' (Line 1, column 3).
        Send-AortaKey -Session $s -Key 'Right'
        Send-AortaKey -Session $s -Key 'Right'
        Wait-StatusText $s 'Ln 1, Col 3'

        Invoke-PaletteCommand -Session $s -Filter 'transpose' -Title 'Transpose Letters'

        Wait-TabState $s 'transpose.txt' $true
        Assert-DiskText $file $initial 'transpose must not write the file before save'
        Save-AndVerify $s 'transpose.txt' $file $expected 'transpose.txt after Transpose Letters'

        # Single Ctrl+Z reverts the transpose.
        Send-AortaChord -Session $s -Key 'z' -Modifiers @('ctrl')
        Wait-TabState $s 'transpose.txt' $true
        Save-AndVerify $s 'transpose.txt' $file $initial 'transpose.txt after undo and save'
    } finally { Stop-Editor $s }
}

function Test-SortLinesAscending {
    $dir = New-CaseDir 'sort-lines-ascending'
    $initial = "item10`nitem2`nitem1`n"
    $expected = "item1`nitem2`nitem10`n"
    $file = Write-Fixture $dir 'sort.txt' $initial
    $s = $null
    try {
        $s = Start-Editor -Dir $dir -Files @($file)
        Assert-UiEqual (Get-Title $s) 'sort.txt - Aorta' 'initial active title'
        Wait-TabState $s 'sort.txt' $false
        Wait-StatusText $s 'Ln 1, Col 1'

        Invoke-PaletteCommand -Session $s -Filter 'sort ascending' -Title 'Sort Lines Ascending'

        Wait-TabState $s 'sort.txt' $true
        Assert-DiskText $file $initial 'sort must not write the file before save'
        Save-AndVerify $s 'sort.txt' $file $expected 'sort.txt after Sort Lines Ascending'
    } finally { Stop-Editor $s }
}

# ---------------------------------------------------------------------------------------------
# Runner
# ---------------------------------------------------------------------------------------------

$cases = [ordered]@{
    'transform-uppercase'  = { Test-TransformUppercase }
    'join-lines'           = { Test-JoinLines }
    'trim-trailing'        = { Test-TrimTrailing }
    'delete-duplicates'    = { Test-DeleteDuplicates }
    'transpose-letters'    = { Test-TransposeLetters }
    'sort-lines-ascending' = { Test-SortLinesAscending }
}

$results = New-Object System.Collections.Generic.List[object]
$runSw = [System.Diagnostics.Stopwatch]::StartNew()
Write-Output ("Aorta commands UI smoke | exe={0} | pid-host={1}" -f $script:Exe, $PID)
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
