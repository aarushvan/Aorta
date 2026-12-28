#requires -Version 5.1
<#
Smoke-Folding.ps1 - editor-surface smoke tests for Aorta (Blood): folding, gutter click
mapping, word wrap hit testing, render whitespace and fold memory across restarts.

Run from anywhere:
    powershell -NoProfile -ExecutionPolicy Bypass -File Aorta\windows\uitest\Smoke-Folding.ps1

What it does:
  * Creates a fresh directory under the current user's TEMP folder for every run and writes
    every fixture inside it (a sibling sentinel file is checked to be byte-identical afterwards).
  * Launches aorta-app.exe with SW_SHOWNOACTIVATE and posts mouse and key messages only to the
    started instance's own window; nothing is sent with SendInput or SendKeys.
  * Covers: fold-gutter (hover the gutter, click the fold chevron, clicks map to folded rows,
    click again to unfold), fold-chords (Ctrl+Shift+[ / Ctrl+Shift+], palette Fold All /
    Unfold All), whitespace-toggle (palette render whitespace states, select-all and undo),
    wrap-click (Alt+Z word wrap, clicks on wrapped continuation rows map to the logical line),
    wrap-fold-click (folded + wrapped visual rows, fold/unfold chords), fold-memory (a fold
    made in one session is restored in the next session with the same data folder; folds.txt
    holds the checksummed entry).
  * Stops only the process it started and removes its disposable directory (unless -Keep).

Options:
  -Exe <path>     Editor executable. Default: ..\..\.blood\aorta-app.exe relative to this file.
  -Test <names>   Run only the named cases. Default: all. -List prints the case names.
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

$script:AllCases = @('fold-gutter', 'fold-chords', 'whitespace-toggle', 'wrap-click', 'wrap-fold-click', 'fold-memory')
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

# Default window geometry (100% DPI): client 1200x780, activity bar 48 px, code area top
# 35 (title) + 32 (tabs) + 22 (breadcrumbs) = 89 px, three-digit gutter = 68 px at cell 7.7,
# row height 19 px. Editor-local columns start at ACT + gutter.
$script:CodeTop = 89
$script:RowH = 19
$script:TextX0 = 116
$script:PxPerCol = 7.697

function Get-RowY { param([int]$Row) return ($script:CodeTop + $Row * $script:RowH + 9) }
function Get-ColX { param([int]$Col) return [int][Math]::Round($script:TextX0 + $Col * $script:PxPerCol + 2.0) }
function Get-FoldX { return 99 }   # inside the 18 px fold-control strip at the right of the gutter

$stamp = [Guid]::NewGuid().ToString('N').Substring(0, 12)
$script:Root = Join-Path ([IO.Path]::GetTempPath()) "aorta-uitest-folding-$stamp"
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
    param([Parameter(Mandatory)][string]$Dir, [Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)][AllowEmptyString()][string]$Text)
    $path = Join-Path $Dir $Name
    [IO.File]::WriteAllText($path, $Text, $script:Utf8)
    return $path
}

function Assert-DiskText {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][AllowEmptyString()][string]$Expected, [Parameter(Mandatory)][string]$Label)
    $actual = [IO.File]::ReadAllText($Path, $script:Utf8)
    if ($actual -cne $Expected) { throw "Assertion failed: $Label - disk text changed" }
}

function Assert-NoForeground {
    param([Parameter(Mandatory)]$Session)
    if ([AortaUiNative]::GetForegroundWindow() -eq $Session.Hwnd) { throw 'editor became the foreground window' }
}

function Start-Editor {
    param([Parameter(Mandatory)][string]$Dir, [Parameter(Mandatory)][string[]]$Files, [hashtable]$Environment = $null)
    $params = @{ Exe = $script:Exe; Arguments = $Files; WorkingDirectory = $Dir; TimeoutMs = 20000; ReadyTimeoutMs = 5000; NoActivate = $true }
    if ($null -ne $Environment) { $params.Environment = $Environment }
    $session = Start-AortaApp @params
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

function Wait-Title {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$Expected, [int]$TimeoutMs = 5000)
    [void](Wait-UiUntil -TimeoutMs $TimeoutMs -What "window title [$Expected]" -Condition {
        if ([string](Get-AortaWindowInfo -Session $Session).Title -ceq $Expected) { return $true }
        return $false
    })
    Assert-NoForeground $Session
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

function Find-PaletteField {
    <# The palette query field is the unnamed Edit node whose value starts with '>'. #>
    param([Parameter(Mandatory)]$Session)
    $tree = @(Get-AortaTree -Session $Session)
    foreach ($n in $tree) {
        if ($n.ControlType -eq 'Edit' -and ([string]$n.Value).StartsWith('>')) { return $n }
    }
    return $null
}

function Wait-PaletteGone {
    param([Parameter(Mandatory)]$Session, [int]$TimeoutMs = 5000)
    [void](Wait-UiUntil -TimeoutMs $TimeoutMs -What 'command palette to close' -Condition {
        $f = Find-PaletteField -Session $Session
        return ($null -eq $f)
    })
}

function Open-CommandPalette {
    param([Parameter(Mandatory)]$Session)
    Send-AortaChord -Session $Session -Key 'p' -Modifiers @('ctrl', 'shift')
    $field = Wait-UiUntil -TimeoutMs 5000 -What 'command palette field (Edit with > prefix)' -Condition {
        $f = Find-PaletteField -Session $Session
        if ($null -ne $f) { return $f }
        return $false
    }
    Assert-UiEqual ([string]$field.Value) '>' 'command palette opens with > prefix'
    Assert-NoForeground -Session $Session
}

function Invoke-PaletteCommand {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$Filter, [Parameter(Mandatory)][string]$Title)
    Open-CommandPalette -Session $Session
    Send-AortaText -Session $Session -Text $Filter
    $expectedQuery = ">$Filter"
    [void](Wait-UiUntil -TimeoutMs 5000 -What "palette query [$expectedQuery]" -Condition {
        $f = Find-PaletteField -Session $Session
        if ($null -ne $f -and [string]$f.Value -ceq $expectedQuery) { return $f }
        return $false
    })
    $row = Wait-Node -Session $Session -Name $Title -ControlType 'Button'
    [void](Invoke-AortaNode -Session $Session -Node $row)
    Wait-PaletteGone -Session $Session
    Assert-NoForeground -Session $Session
}

function Click-TextCell {
    param([Parameter(Mandatory)]$Session, [int]$Row, [int]$Col = 0)
    Send-AortaClick -Session $Session -X (Get-ColX $Col) -Y (Get-RowY $Row) -SettleMs 120
}

function Click-FoldControl {
    param([Parameter(Mandatory)]$Session, [int]$Row)
    Send-AortaMouseMove -Session $Session -X 60 -Y (Get-RowY $Row)
    Send-AortaClick -Session $Session -X (Get-FoldX) -Y (Get-RowY $Row) -SettleMs 140
}

$script:FoldDoc = "fn main() {`n    setup()`n    work()`n    more()`n}`nfn other() {`n    done()`n}`n"

# ---------------------------------------------------------------------------------------------
# Cases
# ---------------------------------------------------------------------------------------------

function Test-FoldGutter {
    # Hover the gutter, click the fold chevron on line 1: lines 2-4 hide, so the row that showed
    # line 3 now shows line 6. Clicking the chevron again unfolds and the row shows line 3 again.
    $dir = New-CaseDir 'fold-gutter'
    $file = Write-Fixture $dir 'folds.txt' $script:FoldDoc
    $s = $null
    try {
        $s = Start-Editor -Dir $dir -Files @($file)
        Click-TextCell -Session $s -Row 2 -Col 0
        Wait-StatusText $s 'Ln 3, Col 1'
        # Mouse over the gutter exposes the fold chevrons (editor.showFoldingControls: mouseover).
        Send-AortaMouseMove -Session $s -X 62 -Y (Get-RowY 2)
        Click-FoldControl -Session $s -Row 0
        Start-Sleep -Milliseconds 150
        Click-TextCell -Session $s -Row 2 -Col 0
        Wait-StatusText $s 'Ln 6, Col 1'
        Click-FoldControl -Session $s -Row 0
        Start-Sleep -Milliseconds 150
        Click-TextCell -Session $s -Row 2 -Col 0
        Wait-StatusText $s 'Ln 3, Col 1'
        Wait-TabState $s 'folds.txt' $false
        Assert-DiskText $file $script:FoldDoc 'fold-gutter disk text'
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}

function Test-FoldChords {
    # Ctrl+Shift+[ folds the caret line's region, Ctrl+Shift+] unfolds it; palette Fold All and
    # Unfold All work from the command palette. Status bar line numbers prove the visible rows.
    $dir = New-CaseDir 'fold-chords'
    $file = Write-Fixture $dir 'folds.txt' $script:FoldDoc
    $s = $null
    try {
        $s = Start-Editor -Dir $dir -Files @($file)
        Click-TextCell -Session $s -Row 0 -Col 0
        Wait-StatusText $s 'Ln 1, Col 1'
        Send-AortaChord -Session $s -Key '0xDB' -Modifiers @('ctrl', 'shift') -SettleMs 160
        Start-Sleep -Milliseconds 120
        Click-TextCell -Session $s -Row 2 -Col 0
        Wait-StatusText $s 'Ln 6, Col 1'
        Click-TextCell -Session $s -Row 0 -Col 0
        Wait-StatusText $s 'Ln 1, Col 1'
        Send-AortaChord -Session $s -Key '0xDD' -Modifiers @('ctrl', 'shift') -SettleMs 160
        Start-Sleep -Milliseconds 120
        Click-TextCell -Session $s -Row 2 -Col 0
        Wait-StatusText $s 'Ln 3, Col 1'
        Invoke-PaletteCommand -Session $s -Filter 'fold all' -Title 'Editor: Fold All'
        Start-Sleep -Milliseconds 150
        # Folded view: row 0 line 1, row 1 line 5 "}", row 2 line 6 "fn other() {", row 3 line 8 "}".
        Click-TextCell -Session $s -Row 1 -Col 0
        Wait-StatusText $s 'Ln 5, Col 1'
        Invoke-PaletteCommand -Session $s -Filter 'unfold all' -Title 'Editor: Unfold All'
        Start-Sleep -Milliseconds 150
        Click-TextCell -Session $s -Row 2 -Col 0
        Wait-StatusText $s 'Ln 3, Col 1'
        Wait-TabState $s 'folds.txt' $false
        Assert-DiskText $file $script:FoldDoc 'fold-chords disk text'
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}

function Test-WhitespaceToggle {
    # Palette "Toggle Render Whitespace" cycles all -> none -> all; selecting all paints whitespace
    # in the selection; typing replaces the selection and undo restores the document.
    $dir = New-CaseDir 'whitespace-toggle'
    $initial = "a b`n`tc`n"
    $file = Write-Fixture $dir 'ws.txt' $initial
    $s = $null
    try {
        $s = Start-Editor -Dir $dir -Files @($file)
        Invoke-PaletteCommand -Session $s -Filter 'toggle render whitespace' -Title 'View: Toggle Render Whitespace'
        Wait-StatusText $s 'Render whitespace: all'
        Invoke-PaletteCommand -Session $s -Filter 'toggle render whitespace' -Title 'View: Toggle Render Whitespace'
        Wait-StatusText $s 'Render whitespace: none'
        Invoke-PaletteCommand -Session $s -Filter 'toggle render whitespace' -Title 'View: Toggle Render Whitespace'
        Wait-StatusText $s 'Render whitespace: all'
        Send-AortaChord -Session $s -Key 'a' -Modifiers @('ctrl')
        Wait-StatusPattern $s '\(7 selected\)$'
        Send-AortaText -Session $s -Text 'x'
        Wait-StatusText $s 'Ln 1, Col 2'
        Wait-TabState $s 'ws.txt' $true
        Send-AortaChord -Session $s -Key 'z' -Modifiers @('ctrl')
        Wait-TabState $s 'ws.txt' $false
        Assert-DiskText $file $initial 'whitespace-toggle disk text'
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}

function Test-WrapClick {
    # With word wrap off, visual row 2 is line 3. Alt+Z wraps the 400-character first line over
    # several visual rows; clicking row 2 then lands on a continuation row of logical line 1 at
    # a later display column. Alt+Z again restores the unwrapped mapping.
    $dir = New-CaseDir 'wrap-click'
    $longLine = ('word ' * 80).TrimEnd()
    $initial = "${longLine}`nsecond line`nthird line`n"
    $file = Write-Fixture $dir 'wrap.txt' $initial
    $s = $null
    try {
        $s = Start-Editor -Dir $dir -Files @($file)
        Click-TextCell -Session $s -Row 2 -Col 0
        Wait-StatusText $s 'Ln 3, Col 1'
        Send-AortaChord -Session $s -Key 'z' -Modifiers @('alt') -SettleMs 200
        Start-Sleep -Milliseconds 350
        Wait-StatusText $s 'Word wrap on'
        Click-TextCell -Session $s -Row 2 -Col 0
        Wait-StatusPattern $s '^Ln 1, Col [1-9][0-9]+$'
        Send-AortaChord -Session $s -Key 'z' -Modifiers @('alt') -SettleMs 200
        Start-Sleep -Milliseconds 300
        Click-TextCell -Session $s -Row 2 -Col 0
        Wait-StatusText $s 'Ln 3, Col 1'
        Wait-TabState $s 'wrap.txt' $false
        Assert-DiskText $file $initial 'wrap-click disk text'
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}

function Test-WrapFoldClick {
    # Folded + wrapped: the 400-character line 2 wraps over several visual rows, so visual row 2 is
    # a wrapped continuation of line 2 at a later column. Ctrl+Shift+[ on line 2 folds the block
    # (lines 2-3 hidden), so row 1 becomes the closing brace on line 4. Ctrl+Shift+] on the header
    # unfolds, and row 2 maps to a wrapped continuation of line 2 again.
    $dir = New-CaseDir 'wrap-fold-click'
    $longLine = ('word ' * 80).TrimEnd()
    $initial = "func header() {`n    ${longLine}`n    done()`n}`nsecond`nthird`n"
    $file = Write-Fixture $dir 'wrapfold.txt' $initial
    $s = $null
    try {
        $s = Start-Editor -Dir $dir -Files @($file)
        Send-AortaChord -Session $s -Key 'z' -Modifiers @('alt') -SettleMs 200
        Start-Sleep -Milliseconds 350
        Click-TextCell -Session $s -Row 2 -Col 0
        Wait-StatusPattern $s '^Ln 2, Col [1-9][0-9]+$'
        # The caret sits on line 2, inside the line-1 block: Ctrl+Shift+[ folds that region.
        Send-AortaChord -Session $s -Key '0xDB' -Modifiers @('ctrl', 'shift') -SettleMs 160
        Start-Sleep -Milliseconds 200
        Click-TextCell -Session $s -Row 1 -Col 0
        Wait-StatusText $s 'Ln 4, Col 1'
        Click-TextCell -Session $s -Row 0 -Col 0
        Wait-StatusText $s 'Ln 1, Col 1'
        Send-AortaChord -Session $s -Key '0xDD' -Modifiers @('ctrl', 'shift') -SettleMs 160
        Start-Sleep -Milliseconds 200
        Click-TextCell -Session $s -Row 2 -Col 0
        Wait-StatusPattern $s '^Ln 2, Col [1-9][0-9]+$'
        Wait-TabState $s 'wrapfold.txt' $false
        Assert-DiskText $file $initial 'wrap-fold-click disk text'
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}

function Test-FoldMemory {
    # Session 1 folds line 1 through the gutter; folds.txt in the session data folder remembers
    # the checksummed region. Session 2 (same AORTA_DATA_DIR) restores the fold on open, so
    # row 2 is line 6 before any click; clicking the chevron unfolds it again.
    $dir = New-CaseDir 'fold-memory'
    $dataDir = New-CaseDir 'fold-memory-data'
    $file = Write-Fixture $dir 'folds.txt' $script:FoldDoc
    $env = @{ AORTA_DATA_DIR = $dataDir }
    $s = $null
    try {
        $s = Start-Editor -Dir $dir -Files @($file) -Environment $env
        Click-FoldControl -Session $s -Row 0
        Start-Sleep -Milliseconds 250
        Click-TextCell -Session $s -Row 2 -Col 0
        Wait-StatusText $s 'Ln 6, Col 1'
    } finally { Stop-Editor $s }
    $folds = Join-Path $dataDir 'folds.txt'
    if (-not (Test-Path -LiteralPath $folds -PathType Leaf)) { throw "folds.txt was not written to $dataDir" }
    $saved = [IO.File]::ReadAllText($folds, $script:Utf8)
    if ($saved -notmatch '1:4:\d+;') { throw "folds.txt does not hold the region 1:4 with a checksum: $saved" }
    $s = $null
    try {
        $s = Start-Editor -Dir $dir -Files @($file) -Environment $env
        Start-Sleep -Milliseconds 450
        Click-TextCell -Session $s -Row 2 -Col 0
        Wait-StatusText $s 'Ln 6, Col 1'
        Click-FoldControl -Session $s -Row 0
        Start-Sleep -Milliseconds 250
        Click-TextCell -Session $s -Row 2 -Col 0
        Wait-StatusText $s 'Ln 3, Col 1'
        Wait-TabState $s 'folds.txt' $false
        Assert-DiskText $file $script:FoldDoc 'fold-memory disk text'
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}

# ---------------------------------------------------------------------------------------------
# Runner
# ---------------------------------------------------------------------------------------------

$cases = [ordered]@{
    'fold-gutter'       = { Test-FoldGutter }
    'fold-chords'       = { Test-FoldChords }
    'whitespace-toggle' = { Test-WhitespaceToggle }
    'wrap-click'        = { Test-WrapClick }
    'wrap-fold-click'   = { Test-WrapFoldClick }
    'fold-memory'       = { Test-FoldMemory }
}

$results = New-Object System.Collections.Generic.List[object]
$runSw = [System.Diagnostics.Stopwatch]::StartNew()
Write-Output ("Aorta folding UI smoke | exe={0} | pid-host={1}" -f $script:Exe, $PID)
Write-Output ("Disposable fixtures: {0}" -f $script:Root)
try {
    foreach ($name in $selected) {
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $status = 'PASS'
        $detail = ''
        try {
            & $cases[$name]
            if ([IO.File]::ReadAllText($script:SentinelPath, $script:Utf8) -cne $script:SentinelText) { throw 'Sentinel file was modified.' }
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
            Write-Output ("                   {0}" -f $detail)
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
