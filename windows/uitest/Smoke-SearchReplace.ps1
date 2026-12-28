#requires -Version 5.1
<#
Smoke-SearchReplace.ps1 - repeatable smoke tests for workspace Replace across files in Aorta.

Run from anywhere:
    powershell -NoProfile -ExecutionPolicy Bypass -File Aorta\windows\uitest\Smoke-SearchReplace.ps1

What it does:
  * Creates a fresh directory under the current user's TEMP folder for every run and writes
    every fixture inside it. A sibling sentinel file that is never opened is checked to be
    byte-identical afterwards.
  * Launches aorta-app.exe with SW_SHOWNOACTIVATE and asserts the instance never becomes the
    foreground window. All input is posted to the started instance's own window handle (or sent
    through that instance's own UI Automation provider); nothing is sent with SendInput.
  * Covers:
      replace-two-files  - Ctrl+Shift+H, type Search + Replace; preview updates in place
                           as you type; Replace All asks "Replace N occurrences across M files
                           with 'x'?"; confirming updates both files on disk with exact UTF-8
                           bytes and leaves unrelated text / non-matching file untouched.
      cancel-and-skip    - Hovering a file row shows its inline actions; Dismiss removes that file
                           and updates the count in Replace All's confirmation text; Cancel
                           leaves the preview and all files untouched.
      dirty-open-file    - An unsaved-edited open file is updated in memory without overwriting
                           disk during Replace N, while the clean file is updated on disk; Ctrl+S
                           later persists both the unsaved edit and the replacement.
  * Stops only the process it started and removes its disposable directory (unless -Keep).

Options:
  -Exe <path>     Editor executable. Default: ..\..\.blood\aorta-app.exe relative to this file.
  -Test <names>   Run only the named cases (replace-two-files, cancel-and-skip, dirty-open-file).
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

$script:AllCases = @('replace-two-files', 'cancel-and-skip', 'dirty-open-file')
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

$script:Cross     = [string][char]0x00D7   # clean tab close button (U+00D7 MULTIPLICATION SIGN)
$script:Dot       = [string][char]0x25CF   # dirty tab close button (U+25CF BLACK CIRCLE)
$script:Utf8      = New-Object System.Text.UTF8Encoding($false)
$script:AlphaText = "first line keep`nhas needle and needle here`nthird line keep`n"
$script:BetaText  = "another file keep`nalso needle again`n"
$script:GammaText = "nothing to match here`n"

# ---------------------------------------------------------------------------------------------
# Disposable fixtures
# ---------------------------------------------------------------------------------------------

$stamp = [Guid]::NewGuid().ToString('N').Substring(0, 12)
$script:Root = Join-Path ([IO.Path]::GetTempPath()) "aorta-uitest-search-replace-$stamp"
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

function Wait-TabModified {
    # Chrome tab strip: a dirty tab's button carries "modified" in its UIA HelpText.
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$TabName, [Parameter(Mandatory)][bool]$Modified, [int]$TimeoutMs = 5000)
    [void](Wait-UiUntil -TimeoutMs $TimeoutMs -What "tab [$TabName] modified=$Modified" -Condition {
        $tree = @(Get-AortaTree -Session $Session)
        foreach ($n in $tree) {
            if ($n.ControlType -eq 'Button' -and $n.Name -ceq $TabName -and ($n.Patterns -contains 'Invoke')) {
                $isModified = ([string]$n.HelpText -match '(^|, )modified(,|$)')
                return ($isModified -eq $Modified)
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

function Wait-FieldValue {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)][AllowEmptyString()][string]$Expected, [int]$TimeoutMs = 5000)
    return (Wait-UiUntil -TimeoutMs $TimeoutMs -What "field [$Name] value [$Expected]" -Condition {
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
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$Name, [int]$Index = 0)
    $node = Wait-UiUntil -TimeoutMs 5000 -What "button [$Name] #$Index" -Condition {
        $n = Find-AortaNode -Session $Session -Name $Name -ControlType 'Button' -Index $Index -AllowMissing
        if ($null -ne $n) { return $n }
        return $false
    }
    [void](Invoke-AortaNode -Session $Session -Node $node)
}

function Focus-And-Type {
    param(
        [Parameter(Mandatory)]$Session,
        [Parameter(Mandatory)][string]$FieldName,
        [Parameter(Mandatory)][string]$Text
    )
    $field = Wait-Node -Session $Session -Name $FieldName -ControlType 'Edit'
    Send-AortaClick -Session $Session -Node $field
    Send-AortaText -Session $Session -Text $Text
    [void](Wait-FieldValue -Session $Session -Name $FieldName -Expected $Text)
}

function Open-SearchReplaceSidebar {
    param([Parameter(Mandatory)]$Session)
    Send-AortaChord -Session $Session -Key 'h' -Modifiers @('ctrl', 'shift')
    [void](Wait-Node -Session $Session -Name 'Search' -ControlType 'Edit')
    [void](Wait-Node -Session $Session -Name 'Replace' -ControlType 'Edit')
    # Replace All is the codicon button beside the Replace input (searchWidget.ts action bar).
    [void](Wait-Node -Session $Session -Name ([string][char]0xEB3C) -ControlType 'Button')
}

function Get-ButtonsNamed {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$Name)
    $tree = @(Get-AortaTree -Session $Session)
    return @($tree | Where-Object { $_.ControlType -eq 'Button' -and $_.Name -ceq $Name })
}

function Wait-ReplaceDialog {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$Body)
    [void](Wait-Node $Session 'Replace All' 'Text')
    [void](Wait-Node $Session $Body 'Text')
    [void](Wait-Node $Session 'Replace' 'Button')
    [void](Wait-Node $Session 'Cancel' 'Button')
}

function Wait-ReplaceDialogGone {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$Body)
    Wait-NodeGone $Session 'Replace All' 'Text'
    Wait-NodeGone $Session $Body 'Text'
    Wait-NodeGone $Session 'Replace' 'Button'
}

function Invoke-ReplaceAllButton {
    param([Parameter(Mandatory)]$Session)
    Invoke-Button -Session $Session -Name ([string][char]0xEB3C)
}

function Hover-Node {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)]$Node)
    $pt = Get-AortaNodeClientPoint -Session $Session -Node $Node
    Send-AortaMouseMove -Session $Session -X $pt.X -Y $pt.Y
}

# ---------------------------------------------------------------------------------------------
# Cases
# ---------------------------------------------------------------------------------------------

function Test-ReplaceTwoFiles {
    $dir = New-SearchFixture 'replace-two-files'
    $alphaPath = Join-Path $dir 'alpha.txt'
    $betaPath  = Join-Path $dir 'sub\beta.txt'
    $gammaPath = Join-Path $dir 'gamma.txt'
    $alphaExpected = "first line keep`nhas widget and widget here`nthird line keep`n"
    $betaExpected  = "another file keep`nalso widget again`n"
    $s = $null
    try {
        $s = Start-EditorOnFolder -Dir $dir
        Open-SearchReplaceSidebar -Session $s
        [void](Wait-FieldValue $s 'Search' '')
        [void](Wait-FieldValue $s 'Replace' '')

        Send-AortaText -Session $s -Text 'needle'
        [void](Wait-FieldValue $s 'Search' 'needle')
        Wait-StatusText $s '3 results in 2 files'

        # Replace preview is automatic as you type (RSCode updateReplacePreviews): each row's
        # one-line text now carries the replacement in place of the matched word.
        Focus-And-Type -Session $s -FieldName 'Replace' -Text 'widget'
        Wait-StatusPattern $s 'needlewidget'

        # Nothing is written before Replace All is confirmed.
        Assert-DiskText $alphaPath $script:AlphaText 'alpha.txt untouched before confirm'
        Assert-DiskText $betaPath  $script:BetaText  'beta.txt untouched before confirm'

        # Replace All asks first, with VS Code searchView.ts wording.
        Invoke-ReplaceAllButton -Session $s
        Wait-ReplaceDialog $s "Replace 3 occurrences across 2 files with 'widget'?"
        Assert-DiskText $alphaPath $script:AlphaText 'alpha.txt untouched while dialog is open'
        Assert-DiskText $betaPath  $script:BetaText  'beta.txt untouched while dialog is open'
        Invoke-Button -Session $s -Name 'Replace'

        [void](Wait-AortaFileText -Path $alphaPath -ExpectedText $alphaExpected -What 'alpha.txt replaced bytes')
        [void](Wait-AortaFileText -Path $betaPath  -ExpectedText $betaExpected  -What 'beta.txt replaced bytes')
        Assert-DiskText $alphaPath $alphaExpected    'alpha.txt exact bytes after replace'
        Assert-DiskText $betaPath  $betaExpected     'beta.txt exact bytes after replace'
        Assert-DiskText $gammaPath $script:GammaText 'gamma.txt untouched after replace'

        Wait-ReplaceDialogGone $s "Replace 3 occurrences across 2 files with 'widget'?"
        Wait-StatusPattern $s 'Replaced 3 occurrences across 2 files'
        Assert-UiTrue (-not $s.Process.HasExited) 'process stays alive after Replace All'
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}

function Test-CancelAndSkip {
    $dir = New-SearchFixture 'cancel-and-skip'
    $alphaPath = Join-Path $dir 'alpha.txt'
    $betaPath  = Join-Path $dir 'sub\beta.txt'
    $gammaPath = Join-Path $dir 'gamma.txt'
    $s = $null
    try {
        $s = Start-EditorOnFolder -Dir $dir
        Open-SearchReplaceSidebar -Session $s

        Send-AortaText -Session $s -Text 'needle'
        [void](Wait-FieldValue $s 'Search' 'needle')
        Wait-StatusText $s '3 results in 2 files'

        Focus-And-Type -Session $s -FieldName 'Replace' -Text 'widget'
        Wait-StatusPattern $s 'needlewidget'

        # Hovering a file row shows its inline actions (badge hidden): Replace All in File and
        # Dismiss (RSCode searchLabelRow). Dismiss alpha.txt (2 hits), leaving beta.txt's 1 hit.
        $alphaName = Wait-Node $s 'alpha.txt' 'Text'
        Hover-Node -Session $s -Node $alphaName
        [void](Wait-Node $s ([string][char]0xEA76) 'Button')
        Invoke-Button -Session $s -Name ([string][char]0xEA76) -Index 0
        Wait-StatusText $s '1 result in 1 file'
        Wait-NodeGone $s 'alpha.txt' 'Text'
        [void](Wait-Node $s 'beta.txt' 'Text')

        # Replace All now covers only the remaining file (dialog text says 1 occurrence / 1 file).
        Invoke-ReplaceAllButton -Session $s
        Wait-ReplaceDialog $s "Replace 1 occurrence across 1 file with 'widget'?"

        # Cancel leaves the preview/results as they were without writing any file.
        Invoke-Button -Session $s -Name 'Cancel'
        Wait-ReplaceDialogGone $s "Replace 1 occurrence across 1 file with 'widget'?"
        Wait-StatusText $s '1 result in 1 file'
        Wait-StatusPattern $s 'also needlewidget again'

        Assert-DiskText $alphaPath $script:AlphaText 'alpha.txt untouched after Cancel'
        Assert-DiskText $betaPath  $script:BetaText  'beta.txt untouched after Cancel'
        Assert-DiskText $gammaPath $script:GammaText 'gamma.txt untouched after Cancel'
        Assert-UiTrue (-not $s.Process.HasExited) 'process stays alive after Cancel'
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}

function Test-DirtyOpenFile {
    $dir = New-SearchFixture 'dirty-open-file'
    $alphaPath = Join-Path $dir 'alpha.txt'
    $betaPath  = Join-Path $dir 'sub\beta.txt'
    $gammaPath = Join-Path $dir 'gamma.txt'
    $alphaSavedExpected = "DIRTY_first line keep`nhas widget and widget here`nthird line keep`n"
    $betaExpected       = "another file keep`nalso widget again`n"
    $s = $null
    try {
        $s = Start-EditorOnFolder -Dir $dir
        Open-SearchReplaceSidebar -Session $s

        Send-AortaText -Session $s -Text 'needle'
        [void](Wait-FieldValue $s 'Search' 'needle')
        Wait-StatusText $s '3 results in 2 files'

        # Open alpha.txt by clicking its first match row (the row is one text run now).
        $hit = Wait-Node $s 'has needle and needle here' 'Text'
        Send-AortaClick -Session $s -Node $hit
        Wait-Title $s 'alpha.txt - Aorta'
        Wait-StatusPattern $s '\(6 selected\)'

        # Go to the start of the file and insert DIRTY_ so alpha.txt is unsaved-edited.
        Send-AortaChord -Session $s -Key 'Home' -Modifiers @('ctrl')
        Send-AortaText -Session $s -Text 'DIRTY_'
        Wait-TabModified $s 'alpha.txt' $true
        Assert-DiskText $alphaPath $script:AlphaText 'alpha.txt disk untouched after unsaved edit'

        # Re-open Search & Replace; the open dirty buffer is searched and previewed in memory.
        Open-SearchReplaceSidebar -Session $s
        $searchField = Wait-Node -Session $s -Name 'Search' -ControlType 'Edit'
        if ([string]$searchField.Value -cne 'needle') {
            Focus-And-Type -Session $s -FieldName 'Search' -Text 'needle'
        }
        Wait-StatusText $s '3 results in 2 files'

        Focus-And-Type -Session $s -FieldName 'Replace' -Text 'widget'
        Wait-StatusPattern $s 'needlewidget'

        Invoke-ReplaceAllButton -Session $s
        Wait-ReplaceDialog $s "Replace 3 occurrences across 2 files with 'widget'?"
        Invoke-Button -Session $s -Name 'Replace'

        # Clean file beta.txt MUST be written on disk.
        [void](Wait-AortaFileText -Path $betaPath -ExpectedText $betaExpected -What 'beta.txt replaced bytes')
        # Dirty open file alpha.txt MUST NOT be written on disk yet, and stays dirty.
        Assert-DiskText $alphaPath $script:AlphaText 'alpha.txt disk untouched during Replace All while dirty'
        Assert-DiskText $gammaPath $script:GammaText 'gamma.txt untouched after Replace All'
        Wait-TabModified $s 'alpha.txt' $true

        # Focus editor tab for alpha.txt and save with Ctrl+S: disk gets BOTH DIRTY_ and widget.
        Invoke-Button -Session $s -Name 'alpha.txt'
        Wait-Title $s 'alpha.txt - Aorta'
        Send-AortaChord -Session $s -Key 's' -Modifiers @('ctrl')
        [void](Wait-AortaFileText -Path $alphaPath -ExpectedText $alphaSavedExpected -What 'alpha.txt saved with DIRTY_ and replacements')
        Assert-DiskText $alphaPath $alphaSavedExpected 'alpha.txt exact bytes after Ctrl+S'
        Assert-DiskText $betaPath  $betaExpected       'beta.txt remains replaced'
        Assert-DiskText $gammaPath $script:GammaText   'gamma.txt remains untouched'
        Wait-TabModified $s 'alpha.txt' $false
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}

$cases = [ordered]@{
    'replace-two-files' = { Test-ReplaceTwoFiles }
    'cancel-and-skip'   = { Test-CancelAndSkip }
    'dirty-open-file'   = { Test-DirtyOpenFile }
}

$results = New-Object System.Collections.Generic.List[object]
$runSw = [System.Diagnostics.Stopwatch]::StartNew()
Write-Output ("Aorta search-replace UI smoke | exe={0} | pid-host={1}" -f $script:Exe, $PID)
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
            Write-Output ("{0,-18} PASS  {1,5} ms" -f $name, $sw.ElapsedMilliseconds)
        } else {
            Write-Output ("{0,-18} FAIL  {1,5} ms" -f $name, $sw.ElapsedMilliseconds)
            Write-Output ("                     {0}" -f $detail)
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
