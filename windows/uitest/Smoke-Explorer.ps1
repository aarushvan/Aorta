#requires -Version 5.1
<#
Smoke-Explorer.ps1 - repeatable smoke tests for the Aorta Explorer sidebar.

Run from anywhere:
    powershell -NoProfile -ExecutionPolicy Bypass -File Aorta\windows\uitest\Smoke-Explorer.ps1

What it does:
  * Creates a fresh directory under the current user's TEMP folder for every run and writes
    every fixture inside it. A sibling sentinel file that is never opened is checked to be
    byte-identical afterwards. Every launch sets AORTA_TEST_RECYCLE=1 so deletes use the
    test double and never touch the real Recycle Bin.
  * Launches aorta-app.exe with SW_SHOWNOACTIVATE and asserts the instance never becomes the
    foreground window. All input is posted to the started instance's own window handle (or sent
    through that instance's own UI Automation provider); nothing is sent with SendInput.
  * The Explorer rows are painted by the live tree (no per-row UIA buttons): row clicks use the
    client coordinates derived from the folder section header, and results are asserted through
    the window title, status bar, UIA dialogs/action buttons, and the files on disk.
  * Covers: opening a folder with live rows, expanding/collapsing a folder row, opening a file,
    toggling git-ignored files, inline rename + Explorer undo, inline new file + Escape cancel,
    copy/paste name de-duplication ("alpha copy.txt", "alpha copy 2.txt"), multi-select delete
    with the confirmation dialog and test-double recycle, and drag-and-drop move with the
    confirmDragAndDrop question.
  * Stops only the process it started and removes its disposable directory (unless -Keep).

Options:
  -Exe <path>     Editor executable. Default: ..\..\.blood\aorta-app.exe relative to this file.
  -Test <names>   Run only the named cases (see -List). Default: all.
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
    'open-folder', 'expand-folder', 'open-file', 'toggle-ignored',
    'rename-undo', 'new-file-inline', 'copy-paste-names', 'multi-delete', 'drag-confirm'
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

$script:Utf8 = New-Object System.Text.UTF8Encoding($false)
$script:SectionH = 22.0
$script:RowH = 22.0

# ---------------------------------------------------------------------------------------------
# Disposable fixtures
# ---------------------------------------------------------------------------------------------

$stamp = [Guid]::NewGuid().ToString('N').Substring(0, 12)
$script:Root = Join-Path ([IO.Path]::GetTempPath()) "aorta-uitest-explorer-$stamp"
[void](New-Item -ItemType Directory -Force -Path $script:Root)
$script:SentinelPath = Join-Path $script:Root 'sentinel-not-opened.txt'
$script:SentinelText = "belongs to the user; must never be opened or rewritten`n"
[IO.File]::WriteAllText($script:SentinelPath, $script:SentinelText, $script:Utf8)

function New-Fixture {
    param(
        [Parameter(Mandatory)][string]$Name,
        [string[]]$Folders = @(),
        [string[]]$Files = @()
    )
    $dir = Join-Path $script:Root $Name
    [void](New-Item -ItemType Directory -Force -Path $dir)
    foreach ($f in $Folders) {
        [void](New-Item -ItemType Directory -Force -Path (Join-Path $dir $f))
    }
    foreach ($f in $Files) {
        $p = Join-Path $dir $f
        $parent = Split-Path -Parent $p
        if ($parent) { [void](New-Item -ItemType Directory -Force -Path $parent) }
        [IO.File]::WriteAllText($p, "content of $f`n", $script:Utf8)
    }
    return $dir
}

function New-ExplorerFixture {
    param([Parameter(Mandatory)][string]$Name)
    $dir = New-Fixture -Name $Name -Files @('.gitignore', 'keep.txt', 'skip.log', 'src\nested.txt')
    [IO.File]::WriteAllText((Join-Path $dir '.gitignore'), "*.log`n", $script:Utf8)
    return $dir
}

# Rows in the test fixtures follow VS Code's FileSorter: folders first, then files in natural
# order. Dotfiles such as .gitignore are shown (only .git and git-ignored files are hidden), and
# the Unicode-aware sort puts .gitignore before keep.txt / skip.log.

function Get-DiskText {
    param([Parameter(Mandatory)][string]$Path)
    return [IO.File]::ReadAllText($Path, $script:Utf8)
}

# ---------------------------------------------------------------------------------------------
# Session helpers
# ---------------------------------------------------------------------------------------------

function Start-EditorOnFolder {
    param([Parameter(Mandatory)][string]$Dir)
    # Workspace Trust: trust this fixture folder in its disposable data folder, as a user who
    # trusts the folder would have it; otherwise the trust prompt covers the Explorer.
    $stamp = [Guid]::NewGuid().ToString('N').Substring(0, 10)
    $dataDir = Join-Path ([IO.Path]::GetTempPath()) "aorta-uitest-explorer-data-$stamp"
    [void](New-Item -ItemType Directory -Force -Path $dataDir)
    $escapedDir = $Dir.Replace('\', '\\')
    $trustJson = '{"version":1,"entries":[{"scheme":"file","authority":"","path":"' + $escapedDir + '","query":"","fragment":""}],"window_key":"","has_empty_answer":false,"empty_answer":false,"banner_dismissed":false,"startup_prompt_shown":false,"accepts_out_of_workspace_files":false}'
    [IO.File]::WriteAllText((Join-Path $dataDir 'trust.json'), $trustJson, (New-Object System.Text.UTF8Encoding($false)))
    # The Recycle Bin is always the test double in UI smoke runs; delete never touches the real bin.
    $envVars = @{ AORTA_TEST_RECYCLE = '1'; AORTA_DATA_DIR = $dataDir }
    $session = Start-AortaApp -Exe $script:Exe -Arguments @($Dir) -WorkingDirectory $Dir -TimeoutMs 20000 -ReadyTimeoutMs 5000 -NoActivate -Environment $envVars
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

function Wait-FileExists {
    param([Parameter(Mandatory)][string]$Path, [int]$TimeoutMs = 5000)
    [void](Wait-UiUntil -TimeoutMs $TimeoutMs -What "file [$Path] to exist" -Condition { Test-Path -LiteralPath $Path })
}

function Wait-FileGone {
    param([Parameter(Mandatory)][string]$Path, [int]$TimeoutMs = 5000)
    [void](Wait-UiUntil -TimeoutMs $TimeoutMs -What "file [$Path] to disappear" -Condition { -not (Test-Path -LiteralPath $Path) })
}

function Invoke-Button {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$Name)
    $node = Wait-Node -Session $Session -Name $Name -ControlType Button
    [void](Invoke-AortaNode -Session $Session -Node $node)
}

function Invoke-PaletteCommand {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$Query)
    Send-AortaChord -Session $Session -Key 'p' -Modifiers @('ctrl', 'shift')
    Start-Sleep -Milliseconds 120
    Send-AortaText -Session $Session -Text $Query
    Start-Sleep -Milliseconds 120
    Send-AortaKey -Session $Session -Key 'Enter'
}

# Live rows are painted, not UIA buttons. Row positions come from the folder section header's UIA
# rect: sections and rows are 22 px tall, and the first row centre sits one row below the header
# centre regardless of whether the Restricted Mode banner is showing.
function Get-ExplorerRowPoint {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$RootTitle, [Parameter(Mandatory)][int]$Index)
    $header = Wait-Node -Session $Session -Name "$RootTitle, expanded" -ControlType Button
    $c = Get-AortaNodeClientPoint -Session $Session -Node $header
    # Header centre + half a header + half a row = one full row below the centre for row 0.
    return [pscustomobject]@{
        X = [int]$c.X
        Y = [int][Math]::Round($c.Y + $script:RowH * ($Index + 1))
    }
}

function Click-Row {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$RootTitle, [Parameter(Mandatory)][int]$Index)
    $p = Get-ExplorerRowPoint -Session $Session -RootTitle $RootTitle -Index $Index
    Send-AortaClick -Session $Session -X $p.X -Y $p.Y
}

# ---------------------------------------------------------------------------------------------
# Cases
# ---------------------------------------------------------------------------------------------

function Test-OpenFolder {
    $dir = New-Fixture -Name 'open-folder' -Files @('src\nested.txt', 'keep.txt')
    $s = $null
    try {
        $s = Start-EditorOnFolder -Dir $dir
        [void](Wait-Node $s 'open-folder, expanded' 'Button')
        [void](Wait-Node $s 'New File...' 'Button')
        [void](Wait-Node $s 'New Folder...' 'Button')
        [void](Wait-Node $s 'Refresh Explorer' 'Button')
        [void](Wait-Node $s 'Collapse Folders in Explorer' 'Button')
        # Rows: src (0), keep.txt (1).
        Click-Row $s 'open-folder' 1
        Wait-Title $s 'keep.txt - Aorta'
        Wait-StatusText $s 'Ln 1, Col 1'
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}

function Test-ExpandFolder {
    $dir = New-Fixture -Name 'expand-folder' -Files @('src\nested.txt', 'keep.txt')
    $s = $null
    try {
        $s = Start-EditorOnFolder -Dir $dir
        # Rows: src (0), keep.txt (1). Expand src: src, nested.txt, keep.txt.
        Click-Row $s 'expand-folder' 0
        Start-Sleep -Milliseconds 200
        Click-Row $s 'expand-folder' 1
        Wait-Title $s 'nested.txt - Aorta'
        # Collapse src again: row 1 is keep.txt now, so clicking it opens keep.txt (nested.txt is gone).
        Click-Row $s 'expand-folder' 0
        Start-Sleep -Milliseconds 200
        Click-Row $s 'expand-folder' 1
        Wait-Title $s 'keep.txt - Aorta'
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}

function Test-OpenFile {
    $dir = New-Fixture -Name 'open-file' -Files @('src\nested.txt', 'keep.txt')
    $s = $null
    try {
        $s = Start-EditorOnFolder -Dir $dir
        # Rows: src (0), keep.txt (1).
        Click-Row $s 'open-file' 1
        Wait-Title $s 'keep.txt - Aorta'
        Wait-StatusText $s 'Ln 1, Col 1'
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}

function Test-ToggleIgnored {
    $dir = New-ExplorerFixture 'toggle-ignored'
    $s = $null
    try {
        $s = Start-EditorOnFolder -Dir $dir
        # Rows: src (0), .gitignore (1), keep.txt (2), skip.log (3).
        Click-Row $s 'toggle-ignored' 2
        Wait-Title $s 'keep.txt - Aorta'

        Invoke-PaletteCommand $s 'Toggle Git-Ignored'
        Wait-StatusText $s 'Git-ignored files hidden'
        # Row 3 was skip.log; while hidden, clicking its old spot must not open it.
        Click-Row $s 'toggle-ignored' 3
        Start-Sleep -Milliseconds 150
        if ((Get-Title $s) -cne 'keep.txt - Aorta') { throw "Hidden ignored row still activates: title is '$(Get-Title $s)'." }

        Invoke-PaletteCommand $s 'Toggle Git-Ignored'
        Wait-StatusText $s 'Git-ignored files visible'
        Click-Row $s 'toggle-ignored' 3
        Wait-Title $s 'skip.log - Aorta'
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}

function Test-RenameUndo {
    $dir = New-Fixture -Name 'rename-undo' -Files @('alpha.txt', 'src\nested.txt')
    $s = $null
    try {
        $s = Start-EditorOnFolder -Dir $dir
        # Rows: src (0), alpha.txt (1).
        Click-Row $s 'rename-undo' 1
        Wait-Title $s 'alpha.txt - Aorta'
        Send-AortaKey $s -Key 'F2'
        Start-Sleep -Milliseconds 150
        # F2 selects the stem ("alpha"), so typing "beta" yields "beta.txt".
        Send-AortaText $s -Text 'beta'
        Send-AortaKey $s -Key 'Enter'
        Wait-FileExists (Join-Path $dir 'beta.txt')
        Wait-FileGone (Join-Path $dir 'alpha.txt')
        Wait-Title $s 'beta.txt - Aorta'
        # Explorer undo puts the old name back.
        Send-AortaChord $s -Key 'z' -Modifiers @('ctrl')
        Wait-FileExists (Join-Path $dir 'alpha.txt')
        Wait-FileGone (Join-Path $dir 'beta.txt')
        Wait-Title $s 'alpha.txt - Aorta'
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}

function Test-NewFileInline {
    $dir = New-Fixture -Name 'new-file-inline' -Files @('existing.txt')
    $s = $null
    try {
        $s = Start-EditorOnFolder -Dir $dir
        Invoke-Button $s 'New File...'
        Start-Sleep -Milliseconds 200
        Send-AortaText $s -Text 'created.txt'
        Send-AortaKey $s -Key 'Enter'
        Wait-FileExists (Join-Path $dir 'created.txt')
        Wait-Title $s 'created.txt - Aorta'
        # Escape cancels an inline New Folder without creating anything.
        Invoke-Button $s 'New Folder...'
        Start-Sleep -Milliseconds 200
        Send-AortaText $s -Text 'ignored-folder'
        Send-AortaKey $s -Key 'Escape'
        Start-Sleep -Milliseconds 250
        if (Test-Path -LiteralPath (Join-Path $dir 'ignored-folder')) { throw 'Escape did not cancel inline New Folder.' }
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}

function Test-CopyPasteNames {
    $dir = New-Fixture -Name 'copy-paste-names' -Folders @('dest') -Files @('alpha.txt')
    $s = $null
    try {
        $s = Start-EditorOnFolder -Dir $dir
        # Rows: dest (0), alpha.txt (1).
        Click-Row $s 'copy-paste-names' 1
        Wait-Title $s 'alpha.txt - Aorta'
        Send-AortaChord $s -Key 'c' -Modifiers @('ctrl')
        Start-Sleep -Milliseconds 150
        # Click dest (selects + expands it) and paste twice: the copy keeps the original leaf when
        # it is free in the destination, then uses VS Code's incrementFileName simple naming.
        Click-Row $s 'copy-paste-names' 0
        Start-Sleep -Milliseconds 200
        Send-AortaChord $s -Key 'v' -Modifiers @('ctrl')
        Wait-FileExists (Join-Path $dir 'dest\alpha.txt')
        if (-not (Test-Path -LiteralPath (Join-Path $dir 'alpha.txt'))) { throw 'Copy/paste moved the original file.' }
        Send-AortaChord $s -Key 'v' -Modifiers @('ctrl')
        Wait-FileExists (Join-Path $dir 'dest\alpha copy.txt')
        Send-AortaChord $s -Key 'v' -Modifiers @('ctrl')
        Wait-FileExists (Join-Path $dir 'dest\alpha copy 2.txt')
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}

function Test-MultiDelete {
    # Names sort predictably: src (0), a.txt (1), b.txt (2), c.txt (3).
    $dir = New-Fixture -Name 'multi-delete' -Files @('src\nested.txt', 'a.txt', 'b.txt', 'c.txt')
    $s = $null
    try {
        $s = Start-EditorOnFolder -Dir $dir
        Click-Row $s 'multi-delete' 1
        Wait-Title $s 'a.txt - Aorta'
        Start-Sleep -Milliseconds 250
        Send-AortaChord $s -Key 'Down' -Modifiers @('shift')
        Start-Sleep -Milliseconds 250
        Send-AortaKey $s -Key 'Delete'
        $cancel = Wait-Node $s 'Cancel' 'Button'
        [void](Wait-Node $s 'Move to Recycle Bin' 'Button')
        # Two rows selected (a.txt and b.txt): the question names both items, not a single file.
        [void](Wait-Node $s 'Are you sure you want to delete the following 2 items?')
        if (-not (Test-Path -LiteralPath (Join-Path $dir 'a.txt')) -or -not (Test-Path -LiteralPath (Join-Path $dir 'b.txt'))) {
            throw 'Delete removed files before the confirmation dialog was answered.'
        }
        [void](Invoke-AortaNode -Session $s -Node $cancel)
        Wait-NodeGone $s 'Move to Recycle Bin' 'Button'
        Start-Sleep -Milliseconds 200
        if (-not (Test-Path -LiteralPath (Join-Path $dir 'a.txt')) -or -not (Test-Path -LiteralPath (Join-Path $dir 'b.txt'))) {
            throw 'Cancel deleted the selected files.'
        }
        # Confirm: both selected files go through the test-double recycle; unselected files stay.
        Send-AortaKey $s -Key 'Delete'
        $yes = Wait-Node $s 'Move to Recycle Bin' 'Button'
        [void](Invoke-AortaNode -Session $s -Node $yes)
        Wait-FileGone (Join-Path $dir 'a.txt')
        Wait-FileGone (Join-Path $dir 'b.txt')
        if (-not (Test-Path -LiteralPath (Join-Path $dir 'c.txt'))) { throw 'Delete removed an unselected file.' }
        if (-not (Test-Path -LiteralPath (Join-Path $dir 'src\nested.txt'))) { throw 'Delete removed an unrelated folder.' }
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}

function Test-DragConfirm {
    $dir = New-Fixture -Name 'drag-confirm' -Folders @('dest') -Files @('alpha.txt')
    $s = $null
    try {
        $s = Start-EditorOnFolder -Dir $dir
        # Rows: dest (0), alpha.txt (1).
        $from = Get-ExplorerRowPoint -Session $s -RootTitle 'drag-confirm' -Index 1
        $to = Get-ExplorerRowPoint -Session $s -RootTitle 'drag-confirm' -Index 0
        Send-AortaDrag -Session $s -FromX $from.X -FromY $from.Y -ToX $to.X -ToY $to.Y
        $cancel = Wait-Node $s 'Cancel' 'Button'
        [void](Wait-Node $s 'Move' 'Button')
        if (-not (Test-Path -LiteralPath (Join-Path $dir 'alpha.txt')) -or (Test-Path -LiteralPath (Join-Path $dir 'dest\alpha.txt'))) {
            throw 'Drag moved the file before the confirmation dialog was answered.'
        }
        [void](Invoke-AortaNode -Session $s -Node $cancel)
        Wait-NodeGone $s 'Move' 'Button'
        Start-Sleep -Milliseconds 100
        if (-not (Test-Path -LiteralPath (Join-Path $dir 'alpha.txt')) -or (Test-Path -LiteralPath (Join-Path $dir 'dest\alpha.txt'))) {
            throw 'Cancelling the drag question still moved the file.'
        }
        Send-AortaDrag -Session $s -FromX $from.X -FromY $from.Y -ToX $to.X -ToY $to.Y
        $move = Wait-Node $s 'Move' 'Button'
        [void](Invoke-AortaNode -Session $s -Node $move)
        Wait-FileExists (Join-Path $dir 'dest\alpha.txt')
        Wait-FileGone (Join-Path $dir 'alpha.txt')
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}

# ---------------------------------------------------------------------------------------------
# Runner
# ---------------------------------------------------------------------------------------------

$cases = [ordered]@{
    'open-folder'      = { Test-OpenFolder }
    'expand-folder'    = { Test-ExpandFolder }
    'open-file'        = { Test-OpenFile }
    'toggle-ignored'   = { Test-ToggleIgnored }
    'rename-undo'      = { Test-RenameUndo }
    'new-file-inline'  = { Test-NewFileInline }
    'copy-paste-names' = { Test-CopyPasteNames }
    'multi-delete'     = { Test-MultiDelete }
    'drag-confirm'     = { Test-DragConfirm }
}

$results = New-Object System.Collections.Generic.List[object]
$runSw = [System.Diagnostics.Stopwatch]::StartNew()
Write-Output ("Aorta explorer UI smoke | exe={0} | pid-host={1}" -f $script:Exe, $PID)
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
