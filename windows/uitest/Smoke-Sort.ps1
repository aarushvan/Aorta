#requires -Version 5.1
<#
Smoke-Sort.ps1 - non-activating UI smoke tests for palette Sort Lines Ascending / Descending.

Run from anywhere:
    powershell -NoProfile -ExecutionPolicy Bypass -File Aorta\windows\uitest\Smoke-Sort.ps1

What it does:
  * Creates a fresh directory under the current user's TEMP folder for every run and writes
    every fixture inside it. A sibling sentinel file that is never opened is verified to be
    byte-identical after every case.
  * Launches aorta-app.exe with SW_SHOWNOACTIVATE and asserts the instance never becomes the
    foreground window. All input is posted to the started instance's own window handle (or sent
    through that instance's own UI Automation provider); nothing is sent with SendInput.
  * Covers:
      - sort-ascending: Ctrl+Shift+P palette filter, Sort Lines Ascending on natural-order lines
        (LF), dirty state before save, Ctrl+S writes exact sorted bytes, single-step Ctrl+Z undo.
      - sort-descending: Ctrl+Shift+P palette filter, Sort Lines Descending (CRLF preserved),
        dirty state before save, Ctrl+S writes exact reverse-sorted bytes.
      - sort-already-sorted: Sort Lines Ascending on already-sorted content leaves tab clean
        and file unchanged.
  * Stops only the process it started and removes its disposable directory (unless -Keep).

Options:
  -Exe <path>     Editor executable. Default: ..\..\.blood\aorta-app.exe relative to this file.
  -Test <names>   Run only the named cases (sort-ascending, sort-descending, sort-already-sorted).
                  Default: all.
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

$script:AllCases = @('sort-ascending', 'sort-descending', 'sort-already-sorted')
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
$script:Root = Join-Path ([IO.Path]::GetTempPath()) "aorta-uitest-sort-$stamp"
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

function Invoke-Button {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$Name)
    $node = Wait-Node -Session $Session -Name $Name -ControlType Button
    [void](Invoke-AortaNode -Session $Session -Node $node)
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
    $row = Wait-Node -Session $Session -Name $Title -ControlType 'Button'
    [void](Invoke-AortaNode -Session $Session -Node $row)
    Wait-NodeGone -Session $Session -Name 'Find' -ControlType 'Edit'
    Assert-NoForeground -Session $Session
}

# ---------------------------------------------------------------------------------------------
# Cases
# ---------------------------------------------------------------------------------------------

function Test-SortAscending {
    $dir = New-CaseDir 'sort-ascending'
    $initial = "item10`nitem2`nitem1`n"
    $sorted  = "item1`nitem2`nitem10`n"
    $file = Write-Fixture $dir 'asc.txt' $initial
    $s = $null
    try {
        $s = Start-Editor -Dir $dir -Files @($file)
        Assert-UiEqual (Get-Title $s) 'asc.txt - Aorta' 'initial active title'
        Wait-TabState $s 'asc.txt' $false
        Wait-StatusText $s 'Ln 1, Col 1'

        # Filter to "sort" so both Sort Lines commands are listed, then invoke Ascending.
        Open-CommandPalette -Session $s
        Send-AortaText -Session $s -Text 'sort'
        [void](Wait-UiUntil -TimeoutMs 5000 -What 'palette query [>sort]' -Condition {
            $f = Find-AortaNode -Session $s -Name 'Find' -ControlType 'Edit' -AllowMissing
            if ($null -ne $f -and [string]$f.Value -ceq '>sort') { return $f }
            return $false
        })
        [void](Wait-Node -Session $s -Name 'Sort Lines Descending' -ControlType 'Button')
        $asc = Wait-Node -Session $s -Name 'Sort Lines Ascending' -ControlType 'Button'
        [void](Invoke-AortaNode -Session $s -Node $asc)
        Wait-NodeGone -Session $s -Name 'Find' -ControlType 'Edit'

        Wait-TabState $s 'asc.txt' $true
        Assert-DiskText $file $initial 'sort must not write the file before save'
        Assert-NoForeground $s

        # Save and verify exact natural-order sorted bytes.
        Send-AortaChord -Session $s -Key 's' -Modifiers @('ctrl')
        Wait-Saved $s 'asc.txt' $file $sorted
        Wait-TabState $s 'asc.txt' $false
        Assert-DiskText $file $sorted 'asc.txt after Sort Lines Ascending'

        # Single Ctrl+Z reverts the entire sort.
        Send-AortaChord -Session $s -Key 'z' -Modifiers @('ctrl')
        Wait-TabState $s 'asc.txt' $true
        Assert-DiskText $file $sorted 'undo must not write the file before save'
        Send-AortaChord -Session $s -Key 's' -Modifiers @('ctrl')
        Wait-Saved $s 'asc.txt' $file $initial
        Wait-TabState $s 'asc.txt' $false
        Assert-DiskText $file $initial 'asc.txt after undo and save'
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}

function Test-SortDescending {
    $dir = New-CaseDir 'sort-descending'
    $initial = "item1`r`nitem10`r`nitem2`r`n"
    $sorted  = "item10`r`nitem2`r`nitem1`r`n"
    $file = Write-Fixture $dir 'desc.txt' $initial
    $s = $null
    try {
        $s = Start-Editor -Dir $dir -Files @($file)
        Assert-UiEqual (Get-Title $s) 'desc.txt - Aorta' 'initial active title'
        Wait-TabState $s 'desc.txt' $false
        Wait-StatusText $s 'Ln 1, Col 1'

        Invoke-PaletteCommand -Session $s -Filter 'sort descending' -Title 'Sort Lines Descending'

        Wait-TabState $s 'desc.txt' $true
        Assert-DiskText $file $initial 'sort must not write the file before save'
        Assert-NoForeground $s

        Send-AortaChord -Session $s -Key 's' -Modifiers @('ctrl')
        Wait-Saved $s 'desc.txt' $file $sorted
        Wait-TabState $s 'desc.txt' $false
        Assert-DiskText $file $sorted 'desc.txt after Sort Lines Descending (CRLF preserved)'
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}

function Test-SortAlreadySorted {
    $dir = New-CaseDir 'sort-already-sorted'
    $initial = "item1`nitem2`nitem10`n"
    $file = Write-Fixture $dir 'clean.txt' $initial
    $s = $null
    try {
        $s = Start-Editor -Dir $dir -Files @($file)
        Assert-UiEqual (Get-Title $s) 'clean.txt - Aorta' 'initial active title'
        Wait-TabState $s 'clean.txt' $false
        Wait-StatusText $s 'Ln 1, Col 1'

        Invoke-PaletteCommand -Session $s -Filter 'sort ascending' -Title 'Sort Lines Ascending'

        Wait-TabState $s 'clean.txt' $false
        Assert-DiskText $file $initial 'already-sorted file must stay unchanged'
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}

# ---------------------------------------------------------------------------------------------
# Runner
# ---------------------------------------------------------------------------------------------

$cases = [ordered]@{
    'sort-ascending'      = { Test-SortAscending }
    'sort-descending'     = { Test-SortDescending }
    'sort-already-sorted' = { Test-SortAlreadySorted }
}

$results = New-Object System.Collections.Generic.List[object]
$runSw = [System.Diagnostics.Stopwatch]::StartNew()
Write-Output ("Aorta sort UI smoke | exe={0} | pid-host={1}" -f $script:Exe, $PID)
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
