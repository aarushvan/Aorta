#requires -Version 5.1
<#
Smoke-QuickOpen.ps1 - repeatable Quick Open and Go to Line smoke tests for disposable
Aorta (Blood) editor instances.

Run from anywhere:
    powershell -NoProfile -ExecutionPolicy Bypass -File Aorta\windows\uitest\Smoke-QuickOpen.ps1

What it does:
  * Creates a fresh directory under the current user's TEMP folder for every run and writes
    every fixture inside it. The editor is only ever pointed at files or folders in that
    directory; a sibling sentinel file that is never opened is checked to be byte-identical
    afterwards.
  * Launches aorta-app.exe with SW_SHOWNOACTIVATE and asserts the instance never becomes the
    foreground window. All input is posted to the started instance's own window handle (or sent
    through that instance's own UI Automation provider); nothing is sent with SendInput.
  * Covers: Quick Open (no-folder message, workspace listing, filtering, no-match note, Enter
    to open, UIA row invoke, arrow navigation, Escape to dismiss) and Go to Line (Ctrl+G,
    line, line:column, clamp past EOF, invalid line number stays open, Escape restores editor).
  * Stops only the process it started and removes its disposable directory (unless -Keep).

Options:
  -Exe <path>     Editor executable. Default: ..\..\.blood\aorta-app.exe relative to this file.
  -Test <names>   Run only the named cases (quickopen-no-folder, quickopen-open-file,
                  quickopen-navigate-escape, goto-line). Default: all.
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

$script:AllCases = @('quickopen-no-folder', 'quickopen-open-file', 'quickopen-navigate-escape', 'goto-line')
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
$script:Root = Join-Path ([IO.Path]::GetTempPath()) "aorta-uitest-qo-$stamp"
[void](New-Item -ItemType Directory -Force -Path $script:Root)
$script:SentinelPath = Join-Path $script:Root 'sentinel-not-opened.txt'
$script:SentinelText = "belongs to the user; must never be opened or rewritten`n"
[IO.File]::WriteAllText($script:SentinelPath, $script:SentinelText, $script:Utf8)

$script:LinesText = "line one`nline two`nline three`nline four alpha beta`nline five`nline six`n"
$script:NotesText = "notes fixture`n"
$script:MainText  = "pub fn main() -> u8 { 0 }`n"
$script:HelperText = "helper one`nhelper two`n"

function New-CaseDir {
    param([Parameter(Mandatory)][string]$Name)
    $dir = Join-Path $script:Root $Name
    [void](New-Item -ItemType Directory -Force -Path $dir)
    return $dir
}

function Write-Fixture {
    param([Parameter(Mandatory)][string]$Dir, [Parameter(Mandatory)][string]$RelPath, [Parameter(Mandatory)][AllowEmptyString()][string]$Text)
    $path = Join-Path $Dir $RelPath
    $parent = Split-Path -Parent $path
    if (-not (Test-Path -LiteralPath $parent)) { [void](New-Item -ItemType Directory -Force -Path $parent) }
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
    <# Starts a fresh non-activating instance on fixture file(s) or folder and waits for its title. #>
    param(
        [Parameter(Mandatory)][string]$Dir,
        [Parameter(Mandatory)][string[]]$Args,
        [Parameter(Mandatory)][string]$ExpectedTitle
    )
    $session = Start-AortaApp -Exe $script:Exe -Arguments $Args -WorkingDirectory $Dir -TimeoutMs 20000 -ReadyTimeoutMs 5000 -NoActivate
    try {
        Wait-Title -Session $session -Expected $ExpectedTitle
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

function Wait-PaletteValue {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][AllowEmptyString()][string]$Expected, [int]$TimeoutMs = 5000)
    return (Wait-UiUntil -TimeoutMs $TimeoutMs -What "palette query [$Expected]" -Condition {
        $f = Find-AortaNode -Session $Session -Name 'Find' -ControlType 'Edit' -AllowMissing
        if ($null -ne $f -and [string]$f.Value -ceq $Expected) { return $f }
        return $false
    })
}

function Wait-PaletteGone {
    param([Parameter(Mandatory)]$Session, [int]$TimeoutMs = 5000)
    Wait-NodeGone -Session $Session -Name 'Find' -ControlType 'Edit' -TimeoutMs $TimeoutMs
}

function Clear-PaletteChars {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][int]$Count)
    for ($i = 0; $i -lt $Count; $i++) {
        Send-AortaKey -Session $Session -Key 'Backspace'
    }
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

function Invoke-Button {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$Name)
    $node = Wait-Node -Session $Session -Name $Name -ControlType 'Button'
    [void](Invoke-AortaNode -Session $Session -Node $node)
}

# ---------------------------------------------------------------------------------------------
# Cases
# ---------------------------------------------------------------------------------------------

function Test-QuickOpenNoFolder {
    $dir = New-CaseDir 'quickopen-no-folder'
    $file = Write-Fixture $dir 'single.txt' $script:LinesText
    $s = $null
    try {
        $s = Start-Editor -Dir $dir -Args @($file) -ExpectedTitle 'single.txt - Aorta'
        Wait-TabState $s 'single.txt' $false
        Wait-StatusText $s 'Ln 1, Col 1'

        # Ctrl+P without an opened folder shows the no-folder guidance.
        Send-AortaChord -Session $s -Key 'p' -Modifiers @('ctrl')
        [void](Wait-PaletteValue $s '')
        [void](Wait-Node $s 'Open a folder to search its files.' 'Text')

        # Escape closes the palette and leaves the open file untouched.
        Send-AortaKey -Session $s -Key 'Escape'
        Wait-PaletteGone $s
        Wait-Title $s 'single.txt - Aorta'
        Wait-TabState $s 'single.txt' $false
        Wait-StatusText $s 'Ln 1, Col 1'
        Assert-DiskText $file $script:LinesText 'single.txt after Quick Open no-folder'
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}

function Test-QuickOpenOpenFile {
    $dir = New-CaseDir 'quickopen-open-file'
    $notes  = Write-Fixture $dir 'notes.txt' $script:NotesText
    $main   = Write-Fixture $dir 'src\main.blood' $script:MainText
    $helper = Write-Fixture $dir 'src\helper.txt' $script:HelperText
    $s = $null
    try {
        $s = Start-Editor -Dir $dir -Args @($dir) -ExpectedTitle 'Welcome - Aorta'

        # Ctrl+P lists all three workspace files using forward-slash relative paths.
        Send-AortaChord -Session $s -Key 'p' -Modifiers @('ctrl')
        [void](Wait-PaletteValue $s '')
        Wait-StatusText $s '3'
        [void](Wait-Node $s 'src/main.blood' 'Button')
        [void](Wait-Node $s 'src/helper.txt' 'Button')

        # Non-matching query shows the empty-results message and no path rows.
        Send-AortaText -Session $s -Text 'zzz'
        [void](Wait-PaletteValue $s 'zzz')
        Wait-StatusText $s 'No file matches "zzz".'
        Wait-NodeGone $s 'src/main.blood' 'Button'

        # Clear and filter to helper.txt, then press Enter to open it.
        Clear-PaletteChars $s 3
        [void](Wait-PaletteValue $s '')
        Send-AortaText -Session $s -Text 'helper'
        [void](Wait-PaletteValue $s 'helper')
        Wait-StatusText $s '1'
        [void](Wait-Node $s 'src/helper.txt' 'Button')
        Wait-NodeGone $s 'src/main.blood' 'Button'

        Send-AortaKey -Session $s -Key 'Enter'
        Wait-PaletteGone $s
        Wait-Title $s 'helper.txt - Aorta'
        Wait-TabState $s 'helper.txt' $false
        Wait-StatusText $s 'Ln 1, Col 1'

        # Quick Open uses a preview tab: editing helper.txt commits it as a normal tab, and undo
        # makes it clean again (on disk it was never changed) without turning it back into a preview.
        Send-AortaText -Session $s -Text 'X'
        Wait-TabState $s 'helper.txt' $true
        Send-AortaChord -Session $s -Key 'z' -Modifiers @('ctrl')
        Wait-TabState $s 'helper.txt' $false
        Wait-StatusText $s 'Ln 1, Col 1'

        # Open a second file through Quick Open; the committed helper.txt tab stays open.
        Send-AortaChord -Session $s -Key 'p' -Modifiers @('ctrl')
        [void](Wait-PaletteValue $s '')
        Send-AortaText -Session $s -Text 'main'
        [void](Wait-PaletteValue $s 'main')
        [void](Wait-Node $s 'src/main.blood' 'Button')
        Send-AortaKey -Session $s -Key 'Enter'
        Wait-PaletteGone $s
        Wait-Title $s 'main.blood - Aorta'
        Wait-TabState $s 'main.blood' $false
        Wait-TabState $s 'helper.txt' $false

        Assert-DiskText $notes  $script:NotesText  'notes.txt untouched'
        Assert-DiskText $main   $script:MainText   'main.blood untouched'
        Assert-DiskText $helper $script:HelperText 'helper.txt untouched'
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}

function Test-QuickOpenNavigateEscape {
    $dir = New-CaseDir 'quickopen-navigate-escape'
    $notes  = Write-Fixture $dir 'notes.txt' $script:NotesText
    $main   = Write-Fixture $dir 'src\main.blood' $script:MainText
    $helper = Write-Fixture $dir 'src\helper.txt' $script:HelperText
    $s = $null
    try {
        $s = Start-Editor -Dir $dir -Args @($dir) -ExpectedTitle 'Welcome - Aorta'

        # Open Quick Open, step selection with Down/Up, then dismiss with Escape. (The Explorer
        # tree row is also a Button named notes.txt, so palette rows are checked by their
        # relative paths, which the tree does not use.)
        Send-AortaChord -Session $s -Key 'p' -Modifiers @('ctrl')
        [void](Wait-PaletteValue $s '')
        [void](Wait-Node $s 'src/main.blood' 'Button')
        [void](Wait-Node $s 'src/helper.txt' 'Button')
        Send-AortaKey -Session $s -Key 'Down'
        Send-AortaKey -Session $s -Key 'Up'
        Send-AortaKey -Session $s -Key 'Escape'
        Wait-PaletteGone $s
        Wait-Title $s 'Welcome - Aorta'
        Wait-NodeGone $s 'src/main.blood' 'Button'
        Wait-NodeGone $s 'src/helper.txt' 'Button'

        # Open a file by invoking its palette row button via UIA.
        Send-AortaChord -Session $s -Key 'p' -Modifiers @('ctrl')
        [void](Wait-PaletteValue $s '')
        Invoke-Button $s 'src/helper.txt'
        Wait-PaletteGone $s
        Wait-Title $s 'helper.txt - Aorta'
        Wait-TabState $s 'helper.txt' $false
        Wait-StatusText $s 'Ln 1, Col 1'

        Assert-DiskText $notes  $script:NotesText  'notes.txt untouched'
        Assert-DiskText $main   $script:MainText   'main.blood untouched'
        Assert-DiskText $helper $script:HelperText 'helper.txt untouched'
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}

function Test-GoToLine {
    $dir = New-CaseDir 'goto-line'
    $file = Write-Fixture $dir 'lines.txt' $script:LinesText
    $s = $null
    try {
        $s = Start-Editor -Dir $dir -Args @($file) -ExpectedTitle 'lines.txt - Aorta'
        Wait-TabState $s 'lines.txt' $false
        Wait-StatusText $s 'Ln 1, Col 1'

        # Ctrl+G opens the palette in line mode with ":" and shows line count hint.
        Send-AortaChord -Session $s -Key 'g' -Modifiers @('ctrl')
        [void](Wait-PaletteValue $s ':')
        [void](Wait-Node $s 'Type a line, or line:column. This file has 7 lines.' 'Text')

        # Jump to line 3.
        Send-AortaText -Session $s -Text '3'
        [void](Wait-PaletteValue $s ':3')
        [void](Wait-Node $s 'Go to line 3' 'Button')
        Send-AortaKey -Session $s -Key 'Enter'
        Wait-PaletteGone $s
        Wait-StatusText $s 'Ln 3, Col 1'
        Wait-TabState $s 'lines.txt' $false

        # Jump to line 4, column 6.
        Send-AortaChord -Session $s -Key 'g' -Modifiers @('ctrl')
        [void](Wait-PaletteValue $s ':')
        Send-AortaText -Session $s -Text '4:6'
        [void](Wait-PaletteValue $s ':4:6')
        [void](Wait-Node $s 'Go to line 4, column 6' 'Button')
        Send-AortaKey -Session $s -Key 'Enter'
        Wait-PaletteGone $s
        Wait-StatusText $s 'Ln 4, Col 6'
        Wait-TabState $s 'lines.txt' $false

        # Past-end line number clamps to the last line (line 7, column 1).
        Send-AortaChord -Session $s -Key 'g' -Modifiers @('ctrl')
        [void](Wait-PaletteValue $s ':')
        Send-AortaText -Session $s -Text '999'
        [void](Wait-PaletteValue $s ':999')
        [void](Wait-Node $s 'This file has 7 lines. Enter goes to the last one.' 'Button')
        Send-AortaKey -Session $s -Key 'Enter'
        Wait-PaletteGone $s
        Wait-StatusText $s 'Ln 7, Col 1'
        Wait-TabState $s 'lines.txt' $false

        # Non-numeric input shows an error note; Enter leaves the palette open.
        Send-AortaChord -Session $s -Key 'g' -Modifiers @('ctrl')
        [void](Wait-PaletteValue $s ':')
        Send-AortaText -Session $s -Text 'abc'
        [void](Wait-PaletteValue $s ':abc')
        [void](Wait-Node $s '"abc" is not a line number.' 'Text')
        Send-AortaKey -Session $s -Key 'Enter'
        [void](Wait-PaletteValue $s ':abc')
        [void](Wait-Node $s '"abc" is not a line number.' 'Text')

        # Escape closes the palette without moving the caret or dirtying the file.
        Send-AortaKey -Session $s -Key 'Escape'
        Wait-PaletteGone $s
        Wait-StatusText $s 'Ln 7, Col 1'
        Wait-TabState $s 'lines.txt' $false
        Assert-DiskText $file $script:LinesText 'lines.txt after Go to Line'
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}

# ---------------------------------------------------------------------------------------------
# Runner
# ---------------------------------------------------------------------------------------------

$cases = [ordered]@{
    'quickopen-no-folder'       = { Test-QuickOpenNoFolder }
    'quickopen-open-file'       = { Test-QuickOpenOpenFile }
    'quickopen-navigate-escape' = { Test-QuickOpenNavigateEscape }
    'goto-line'                 = { Test-GoToLine }
}

$results = New-Object System.Collections.Generic.List[object]
$runSw = [System.Diagnostics.Stopwatch]::StartNew()
Write-Output ("Aorta Quick Open & Go to Line UI smoke | exe={0} | pid-host={1}" -f $script:Exe, $PID)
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
            Write-Output ("{0,-26} PASS  {1,5} ms" -f $name, $sw.ElapsedMilliseconds)
        } else {
            Write-Output ("{0,-26} FAIL  {1,5} ms" -f $name, $sw.ElapsedMilliseconds)
            Write-Output ("                             {0}" -f $detail)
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
