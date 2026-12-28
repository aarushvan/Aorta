#requires -Version 5.1
<#
Smoke-Search.ps1 - repeatable smoke tests for the Aorta Search sidebar.

Run from anywhere:
    powershell -NoProfile -ExecutionPolicy Bypass -File Aorta\windows\uitest\Smoke-Search.ps1

What it does:
  * Creates a fresh directory under the current user's TEMP folder for every run and writes
    every fixture inside it. A sibling sentinel file that is never opened is checked to be
    byte-identical afterwards.
  * Launches aorta-app.exe with SW_SHOWNOACTIVATE and asserts the instance never becomes the
    foreground window. All input is posted to the started instance's own window handle (or sent
    through that instance's own UI Automation provider); nothing is sent with SendInput.
  * Covers: Ctrl+Shift+F opening the Search field and listing live workspace results, navigating
    by clicking the one-line match row to open the hit with the matched text selected (Up/Down walk search history), a no-match
    query showing VS Code's no-results message without dead links, Ctrl+Shift+H showing the Replace row,
    switching between Explorer and Search sidebar tabs.
  * Stops only the process it started and removes its disposable directory (unless -Keep).

Options:
  -Exe <path>     Editor executable. Default: ..\..\.blood\aorta-app.exe relative to this file.
  -Test <names>   Run only the named cases (search-results, open-hit, no-match, replace-field).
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

$script:AllCases = @('search-results', 'open-hit', 'no-match', 'replace-field')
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

$script:Utf8      = New-Object System.Text.UTF8Encoding($false)
$script:AlphaText = "first line`nhas needle here`nthird line`n"
$script:BetaText  = "another file`nalso needle again`n"
$script:GammaText = "nothing to match here`n"

# ---------------------------------------------------------------------------------------------
# Disposable fixtures
# ---------------------------------------------------------------------------------------------

$stamp = [Guid]::NewGuid().ToString('N').Substring(0, 12)
$script:Root = Join-Path ([IO.Path]::GetTempPath()) "aorta-uitest-search-$stamp"
[void](New-Item -ItemType Directory -Force -Path $script:Root)
$script:SentinelPath = Join-Path $script:Root 'sentinel-not-opened.txt'
$script:SentinelText = "belongs to the user; must never be opened or rewritten`n"
[IO.File]::WriteAllText($script:SentinelPath, $script:SentinelText, $script:Utf8)

function New-SearchFixture {
    param([Parameter(Mandatory)][string]$Name)
    $dir = Join-Path $script:Root $Name
    $sub = Join-Path $dir 'sub'
    [void](New-Item -ItemType Directory -Force -Path $sub)
    [IO.File]::WriteAllText((Join-Path $dir 'alpha.txt'), $script:AlphaText, $script:Utf8)
    [IO.File]::WriteAllText((Join-Path $sub 'beta.txt'), $script:BetaText, $script:Utf8)
    [IO.File]::WriteAllText((Join-Path $dir 'gamma.txt'), $script:GammaText, $script:Utf8)
    return $dir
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

function Start-EditorOnFolder {
    param([Parameter(Mandatory)][string]$Dir)
    $session = Start-AortaApp -Exe $script:Exe -Arguments @($Dir) -WorkingDirectory $Dir -TimeoutMs 20000 -ReadyTimeoutMs 5000 -NoActivate
    try {
        [void](Wait-Node -Session $session -Name 'Explorer' -ControlType 'Button')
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

function Wait-FieldValue {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)][AllowEmptyString()][string]$Expected, [int]$TimeoutMs = 5000)
    return (Wait-UiUntil -TimeoutMs $TimeoutMs -What "field [$Name] value [$Expected]" -Condition {
        $f = Find-AortaNode -Session $Session -Name $Name -ControlType 'Edit' -AllowMissing
        if ($null -ne $f -and [string]$f.Value -ceq $Expected) { return $f }
        return $false
    })
}

function Invoke-Button {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$Name)
    $node = Wait-Node -Session $Session -Name $Name -ControlType 'Button'
    [void](Invoke-AortaNode -Session $Session -Node $node)
}

function Invoke-ActivityButton {
    # The title bar command center is also a Button named "Search"; the activity bar item sits at
    # the far left, so pick the leftmost matching button.
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$Name)
    $node = Wait-UiUntil -TimeoutMs 5000 -What "activity bar button [$Name]" -Condition {
        $tree = @(Get-AortaTree -Session $Session)
        $hits = @($tree | Where-Object { $_.ControlType -eq 'Button' -and $_.Name -ceq $Name -and ($_.Patterns -contains 'Invoke') } | Sort-Object { $_.Rect.X })
        if ($hits.Count -gt 0) { return $hits[0] }
        return $false
    }
    [void](Invoke-AortaNode -Session $Session -Node $node)
}

function Open-SearchSidebar {
    param(
        [Parameter(Mandatory)]$Session,
        [switch]$Replace
    )
    $key = if ($Replace) { 'h' } else { 'f' }
    Send-AortaChord -Session $Session -Key $key -Modifiers @('ctrl', 'shift')
    [void](Wait-Node -Session $Session -Name 'Search' -ControlType 'Edit')
    # VS Code/RSCode: the Replace row is open by default; Replace All is its action beside the input.
    [void](Wait-Node -Session $Session -Name 'Replace' -ControlType 'Edit')
    [void](Wait-Node -Session $Session -Name ([string][char]0xEB3C) -ControlType 'Button')
    if ($Replace) {
        [void](Wait-Node -Session $Session -Name ([string][char]0xEB2E) -ControlType 'CheckBox')
    }
}

# ---------------------------------------------------------------------------------------------
# Cases
# ---------------------------------------------------------------------------------------------

function Test-SearchResults {
    $dir = New-SearchFixture 'search-results'
    $s = $null
    try {
        $s = Start-EditorOnFolder -Dir $dir
        Open-SearchSidebar -Session $s
        [void](Wait-FieldValue $s 'Search' '')

        Send-AortaText -Session $s -Text 'needle'
        [void](Wait-FieldValue $s 'Search' 'needle')
        Wait-StatusText $s '2 results in 2 files'
        [void](Wait-Node $s 'alpha.txt' 'Text')
        [void](Wait-Node $s 'beta.txt' 'Text')
        [void](Wait-Node $s 'sub' 'Text')
        # Each result row is one text run (before + matched + after) with the match chip behind it.
        [void](Wait-Node $s 'has needle here' 'Text')
        [void](Wait-Node $s 'also needle again' 'Text')
        Wait-NodeGone $s 'gamma.txt' 'Text'

        # Switch away to Explorer via the activity bar, then back to Search.
        Invoke-ActivityButton $s 'Explorer'
        Wait-NodeGone $s 'Search' 'Edit'
        Invoke-ActivityButton $s 'Search'
        [void](Wait-FieldValue $s 'Search' 'needle')
        Wait-StatusText $s '2 results in 2 files'

        Assert-DiskText (Join-Path $dir 'alpha.txt') $script:AlphaText 'alpha.txt untouched'
        Assert-DiskText (Join-Path $dir 'sub\beta.txt') $script:BetaText 'beta.txt untouched'
        Assert-DiskText (Join-Path $dir 'gamma.txt') $script:GammaText 'gamma.txt untouched'
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}

function Test-OpenHit {
    $dir = New-SearchFixture 'open-hit'
    $s = $null
    try {
        $s = Start-EditorOnFolder -Dir $dir
        Open-SearchSidebar -Session $s

        Send-AortaText -Session $s -Text 'needle'
        [void](Wait-FieldValue $s 'Search' 'needle')
        Wait-StatusText $s '2 results in 2 files'

        # Up/Down in the search input now walk the search history (RSCode search_actions.rs);
        # a result row is opened by clicking its one-line match text.
        $hitAlpha = Wait-Node $s 'has needle here' 'Text'
        Send-AortaClick -Session $s -Node $hitAlpha
        Wait-Title $s 'alpha.txt - Aorta'
        Wait-StatusText $s 'Ln 2, Col 11 (6 selected)'

        # Re-focus Search (seeded from selection), wait for results, then open the beta hit.
        Send-AortaChord -Session $s -Key 'f' -Modifiers @('ctrl', 'shift')
        [void](Wait-FieldValue $s 'Search' 'needle')
        Wait-StatusText $s '2 results in 2 files'
        $hitBeta = Wait-Node $s 'also needle again' 'Text'
        Send-AortaClick -Session $s -Node $hitBeta

        Wait-Title $s 'beta.txt - Aorta'
        Wait-StatusText $s 'Ln 2, Col 12 (6 selected)'

        # Escape leaves the app responsive and alive without dirtying files.
        Send-AortaKey -Session $s -Key 'Escape'
        Assert-UiTrue (-not $s.Process.HasExited) 'process stays alive after Escape'
        Assert-DiskText (Join-Path $dir 'alpha.txt') $script:AlphaText 'alpha.txt untouched'
        Assert-DiskText (Join-Path $dir 'sub\beta.txt') $script:BetaText 'beta.txt untouched'
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}

function Test-NoMatch {
    $dir = New-SearchFixture 'no-match'
    $s = $null
    try {
        $s = Start-EditorOnFolder -Dir $dir
        Open-SearchSidebar -Session $s

        Send-AortaText -Session $s -Text 'zzznotfound'
        [void](Wait-FieldValue $s 'Search' 'zzznotfound')
        # VS Code wording, wrapped at the sidebar width; no dead "Open Settings" link.
        [void](Wait-Node $s 'No results found. Review your configured' 'Text')
        Wait-NodeGone $s 'Open Settings' 'Button'
        Wait-NodeGone $s 'Open in editor' 'Button'
        Wait-NodeGone $s 'alpha.txt' 'Text'
        Wait-NodeGone $s 'beta.txt' 'Text'
        Assert-UiTrue (-not $s.Process.HasExited) 'process stays alive after no-match search'

        # Escape keeps the process healthy and responsive.
        Send-AortaKey -Session $s -Key 'Escape'
        Assert-UiTrue (-not $s.Process.HasExited) 'process stays alive after Escape'
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}

function Test-ReplaceField {
    $dir = New-SearchFixture 'replace-field'
    $s = $null
    try {
        $s = Start-EditorOnFolder -Dir $dir
        Open-SearchSidebar -Session $s -Replace
        [void](Wait-FieldValue $s 'Search' '')
        [void](Wait-FieldValue $s 'Replace' '')

        # The chevron left of both inputs collapses and shows the Replace row (searchWidget.ts
        # Toggle Replace: chevron-down while shown, chevron-right while hidden).
        [void](Wait-Node $s ([string][char]0xEAB4) 'Button')
        Invoke-Button -Session $s -Name ([string][char]0xEAB4)
        Wait-NodeGone $s 'Replace' 'Edit'
        [void](Wait-Node $s ([string][char]0xEAB6) 'Button')
        # Ctrl+Shift+H shows it again and focuses the Search input.
        Open-SearchSidebar -Session $s -Replace
        [void](Wait-Node $s ([string][char]0xEAB4) 'Button')
        # Preserve Case toggle sits inside the Replace input and flips its switch state.
        $pc = Wait-Node $s ([string][char]0xEB2E) 'CheckBox'
        Assert-UiEqual $pc.ToggleState 'Off' 'Preserve Case starts Off'
        [void](Invoke-AortaNode -Session $s -Node $pc -Via 'Toggle')
        $pc = Wait-Node $s ([string][char]0xEB2E) 'CheckBox'
        Assert-UiEqual $pc.ToggleState 'On' 'Preserve Case is On after toggling'

        Assert-UiTrue (-not $s.Process.HasExited) 'process stays alive with Replace field open'
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}

# ---------------------------------------------------------------------------------------------
# Runner
# ---------------------------------------------------------------------------------------------

$cases = [ordered]@{
    'search-results' = { Test-SearchResults }
    'open-hit'       = { Test-OpenHit }
    'no-match'       = { Test-NoMatch }
    'replace-field'  = { Test-ReplaceField }
}

$results = New-Object System.Collections.Generic.List[object]
$runSw = [System.Diagnostics.Stopwatch]::StartNew()
Write-Output ("Aorta search UI smoke | exe={0} | pid-host={1}" -f $script:Exe, $PID)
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
            Write-Output ("{0,-15} PASS  {1,5} ms" -f $name, $sw.ElapsedMilliseconds)
        } else {
            Write-Output ("{0,-15} FAIL  {1,5} ms" -f $name, $sw.ElapsedMilliseconds)
            Write-Output ("                  {0}" -f $detail)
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
