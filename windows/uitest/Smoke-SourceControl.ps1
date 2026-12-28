#requires -Version 5.1
<#
Smoke-SourceControl.ps1 - repeatable smoke tests for the Aorta Source Control sidebar.

Run from anywhere:
    powershell -NoProfile -ExecutionPolicy Bypass -File Aorta\windows\uitest\Smoke-SourceControl.ps1 -Exe Aorta\.blood\scm-app.exe

What it does:
  * Creates a fresh directory under the current user's TEMP folder for every run and builds its
    own disposable Git repositories there (no remote, no user config changes, core.autocrlf off).
  * Launches the app with SW_SHOWNOACTIVATE, reports AORTA_DATA_DIR inside that directory, and
    asserts the instance never becomes the foreground window. All input is posted to the started
    instance's own window handle (or sent through that instance's own UI Automation provider);
    nothing is sent with SendInput.
  * Covers: staging all changes from the Changes "..." menu, unstaging all changes, committing a
    message typed into the commit box (Ctrl+Enter or the full-width Commit button), opening a
    changed file in the diff view and then in an editor tab, and cancelling the Recycle Bin
    prompt opened from a file row's right-click menu (the prompt is never confirmed, so the real
    Recycle Bin is never touched).
  * Stops only the process it started and removes its disposable directory (unless -Keep).

Options:
  -Exe <path>     Editor executable. Default: ..\..\.blood\scm-app.exe relative to this file.
  -Test <names>   Run only the named cases (stage, unstage, commit, open-diff, discard-cancel).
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

$script:AllCases = @('stage', 'unstage', 'commit', 'open-diff', 'discard-cancel')
if ($List) { $script:AllCases | ForEach-Object { Write-Output $_ }; return }

Assert-AortaUiSmokeOptIn

if ([string]::IsNullOrWhiteSpace($Exe)) { $Exe = Join-Path $PSScriptRoot '..\..\.blood\scm-app.exe' }
if (-not (Test-Path -LiteralPath $Exe -PathType Leaf)) {
    throw "Editor executable not found: $Exe. Build scm-app.exe first or pass -Exe <path>."
}
$script:Exe = (Resolve-Path -LiteralPath $Exe).Path

$selected = if ($Test.Count -gt 0) { $Test } else { $script:AllCases }
foreach ($name in $selected) {
    if ($script:AllCases -notcontains $name) { throw "Unknown test '$name'. Known: $($script:AllCases -join ', ')" }
}

$script:Utf8 = New-Object System.Text.UTF8Encoding($false)

# ---------------------------------------------------------------------------------------------
# Disposable fixtures
# ---------------------------------------------------------------------------------------------

$stamp = [Guid]::NewGuid().ToString('N').Substring(0, 12)
$script:Root = Join-Path ([IO.Path]::GetTempPath()) "aorta-uitest-scm-$stamp"
[void](New-Item -ItemType Directory -Force -Path $script:Root)
$script:SentinelPath = Join-Path $script:Root 'sentinel-not-opened.txt'
$script:SentinelText = "belongs to the user; must never be opened or rewritten`n"
[IO.File]::WriteAllText($script:SentinelPath, $script:SentinelText, $script:Utf8)

function Invoke-FixtureGit {
    param([Parameter(Mandatory)][string]$Dir, [Parameter(Mandatory)][string[]]$GitArgs)
    $out = & git -C $Dir @GitArgs 2>&1
    if ($LASTEXITCODE -ne 0) { throw "git $($GitArgs -join ' ') failed: $($out -join ' ')" }
    return @($out)
}

# Builds a repository with one commit (a.txt = "one\n") and then either an unstaged modification
# plus an untracked file ("mixed"), or a staged modification ("staged").
function New-GitFixture {
    param([Parameter(Mandatory)][string]$Name, [ValidateSet('mixed', 'staged')][string]$State = 'mixed')
    $dir = Join-Path $script:Root $Name
    [void](New-Item -ItemType Directory -Force -Path $dir)
    [void](Invoke-FixtureGit $dir @('init', '-q', '--initial-branch=main'))
    [void](Invoke-FixtureGit $dir @('config', 'user.email', 'smoke@example.invalid'))
    [void](Invoke-FixtureGit $dir @('config', 'user.name', 'Smoke Tester'))
    [void](Invoke-FixtureGit $dir @('config', 'core.autocrlf', 'false'))
    [IO.File]::WriteAllText((Join-Path $dir 'a.txt'), "one`n", $script:Utf8)
    [void](Invoke-FixtureGit $dir @('add', 'a.txt'))
    [void](Invoke-FixtureGit $dir @('commit', '-q', '-m', 'first'))
    [IO.File]::WriteAllText((Join-Path $dir 'a.txt'), "one`ntwo`n", $script:Utf8)
    if ($State -eq 'mixed') {
        [IO.File]::WriteAllText((Join-Path $dir 'new.txt'), "fresh`n", $script:Utf8)
    } else {
        [void](Invoke-FixtureGit $dir @('add', 'a.txt'))
    }
    return $dir
}

function Get-GitStatus {
    param([Parameter(Mandatory)][string]$Dir)
    $out = & git -C $Dir status --porcelain 2>&1
    if ($LASTEXITCODE -ne 0) { throw "git status failed: $($out -join ' ')" }
    return @($out | Where-Object { $_ })
}

function Get-GitSubject {
    param([Parameter(Mandatory)][string]$Dir)
    $out = & git -C $Dir log -1 --format=%s 2>&1
    if ($LASTEXITCODE -ne 0) { throw "git log failed: $($out -join ' ')" }
    return (($out | Select-Object -First 1) -as [string])
}

# ---------------------------------------------------------------------------------------------
# Session helpers
# ---------------------------------------------------------------------------------------------

function Start-ScmSession {
    param([Parameter(Mandatory)][string]$Dir)
    # Session data lives beside the repositories, never inside one, so git status stays exactly
    # what each case arranged.
    $data = Join-Path $script:Root ("data-" + (Split-Path -Leaf $Dir))
    [void](New-Item -ItemType Directory -Force -Path $data)
    # Workspace Trust: this disposable data folder trusts the disposable repository (as a user who
    # trusts the folder would), so Git actions run instead of stopping at the trust prompt.
    $escapedDir = $Dir.Replace('\', '\\')
    $trustJson = '{"version":1,"entries":[{"scheme":"file","authority":"","path":"' + $escapedDir + '","query":"","fragment":""}],"window_key":"","has_empty_answer":false,"empty_answer":false,"banner_dismissed":false,"startup_prompt_shown":false,"accepts_out_of_workspace_files":false}'
    [IO.File]::WriteAllText((Join-Path $data 'trust.json'), $trustJson, $script:Utf8)
    $session = Start-AortaApp -Exe $script:Exe -Arguments @($Dir) -WorkingDirectory $Dir -TimeoutMs 20000 -ReadyTimeoutMs 5000 -NoActivate -Environment @{ AORTA_DATA_DIR = $data }
    try {
        $sc = Wait-Node -Session $session -Name 'Source Control' -ControlType 'Button'
        [void](Invoke-AortaNode -Session $session -Node $sc -SettleMs 250)
        [void](Wait-Node -Session $session -Name 'Source Control' -ControlType 'Text')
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

function Wait-Node {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$Name, [string]$ControlType = '', [int]$TimeoutMs = 6000)
    $find = @{ Session = $Session; Name = $Name; AllowMissing = $true }
    if ($ControlType) { $find.ControlType = $ControlType }
    return (Wait-UiUntil -TimeoutMs $TimeoutMs -What "UIA node [$Name]" -Condition {
        $n = Find-AortaNode @find
        if ($null -ne $n) { return $n }
        return $false
    })
}

function Wait-PatternNode {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$Pattern, [string]$ControlType = 'Button', [int]$TimeoutMs = 6000)
    return (Wait-UiUntil -TimeoutMs $TimeoutMs -What "UIA node matching /$Pattern/" -Condition {
        $n = Find-AortaNode -Session $Session -Pattern $Pattern -ControlType $ControlType -AllowMissing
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

# Buttons inside the left column (activity bar and Source Control sidebar), excluding the editor
# area and tab strip. The sidebar title ("Source Control" text) anchors the column, so the filter
# is independent of DPI and window position; open menus sit just right of that column and stay in.
function Get-SideButtons {
    param([Parameter(Mandatory)]$Session, [string]$Pattern = '')
    $tree = @(Get-AortaTree -Session $Session)
    $anchor = $null
    foreach ($n in $tree) {
        if ($n.ControlType -eq 'Text' -and $n.Name -ceq 'Source Control') { $anchor = $n; break }
    }
    if ($null -ne $anchor) {
        $lim = [int]$anchor.Rect.X + 380
    } else {
        # An open overlay (context menu) hides the sidebar text from the tree; fall back to the
        # screen-space window bounds then.
        $w = Get-AortaWindowInfo -Session $Session
        $lim = [int]($w.Left + $w.Width * 0.45)
    }
    $out = @()
    foreach ($n in $tree) {
        if ($n.ControlType -ne 'Button' -or -not $n.Name) { continue }
        if ($n.Rect.X -ge $lim) { continue }
        if ($Pattern -and $n.Name -notmatch $Pattern) { continue }
        $out += $n
    }
    return $out
}

function Wait-SideButton {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$Name, [int]$TimeoutMs = 6000)
    return (Wait-UiUntil -TimeoutMs $TimeoutMs -What "sidebar button [$Name]" -Condition {
        foreach ($b in @(Get-SideButtons -Session $Session)) {
            if ($b.Name -ceq $Name) { return $b }
        }
        return $false
    })
}

function Wait-SideButtonGone {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$Name, [int]$TimeoutMs = 5000)
    [void](Wait-UiUntil -TimeoutMs $TimeoutMs -What "sidebar button [$Name] to disappear" -Condition {
        foreach ($b in @(Get-SideButtons -Session $Session)) {
            if ($b.Name -ceq $Name) { return $false }
        }
        return $true
    })
}

# The Changes section's "..." (the header's own "..." is an unnamed glyph button; the Graph section
# has a second "More Actions..." button lower down).
function Open-ChangesMenu {
    param([Parameter(Mandatory)]$Session)
    $more = @(Get-SideButtons -Session $Session -Pattern '^More Actions\.\.\.$' | Sort-Object { $_.Rect.Y })
    if ($more.Count -lt 1) { throw "No More Actions... button in the sidebar." }
    [void](Invoke-AortaNode -Session $Session -Node $more[0] -SettleMs 250)
}

function Invoke-MenuItem {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$Label)
    # While the context menu is open the rest of the window is hidden from the accessibility
    # tree, so the menu entry is the only button carrying this label. Menu rows are wide.
    $item = Wait-UiUntil -TimeoutMs 6000 -What "menu item [$Label]" -Condition {
        foreach ($n in @(Get-AortaTree -Session $Session)) {
            if ($n.ControlType -eq 'Button' -and $n.Name -ceq $Label -and $n.Rect.Width -gt 70) { return $n }
        }
        return $false
    }
    [void](Invoke-AortaNode -Session $Session -Node $item -SettleMs 200)
}

# The full-width primary action button below the commit box (as opposed to the 22px Commit icon).
function Wait-ActionButton {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$Name, [int]$TimeoutMs = 6000)
    return (Wait-UiUntil -TimeoutMs $TimeoutMs -What "action button [$Name]" -Condition {
        foreach ($b in @(Get-SideButtons -Session $Session)) {
            if ($b.Name -ceq $Name -and $b.Rect.Width -gt 100) { return $b }
        }
        return $false
    })
}

function Wait-GitStatus {
    param([Parameter(Mandatory)][string]$Dir, [Parameter(Mandatory)][string]$Expected, [int]$TimeoutMs = 8000)
    [void](Wait-UiUntil -TimeoutMs $TimeoutMs -What "git status [$Expected]" -Condition {
        return ((Get-GitStatus $Dir) -contains $Expected)
    })
}

function Wait-GitStatusClean {
    param([Parameter(Mandatory)][string]$Dir, [int]$TimeoutMs = 8000)
    [void](Wait-UiUntil -TimeoutMs $TimeoutMs -What 'git status clean' -Condition {
        return ((Get-GitStatus $Dir).Count -eq 0)
    })
}

# ---------------------------------------------------------------------------------------------
# Cases
# ---------------------------------------------------------------------------------------------

function Test-Stage {
    $dir = New-GitFixture 'stage' 'mixed'
    $s = $null
    try {
        $s = Start-ScmSession -Dir $dir
        [void](Wait-SideButton $s 'a.txt')
        [void](Wait-SideButton $s 'new.txt')
        # Nothing staged yet: the action button offers to publish the branch, not to commit.
        [void](Wait-ActionButton $s 'Publish Branch')
        Open-ChangesMenu $s
        Invoke-MenuItem $s 'Stage All Changes'
        Wait-GitStatus $dir 'M  a.txt'
        Wait-GitStatus $dir 'A  new.txt'
        [void](Wait-SideButton $s 'Staged Changes')
        [void](Wait-ActionButton $s 'Commit')
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}

function Test-Unstage {
    $dir = New-GitFixture 'unstage' 'staged'
    $s = $null
    try {
        $s = Start-ScmSession -Dir $dir
        [void](Wait-SideButton $s 'Staged Changes')
        [void](Wait-SideButton $s 'a.txt')
        [void](Wait-ActionButton $s 'Commit')
        Open-ChangesMenu $s
        Invoke-MenuItem $s 'Unstage All Changes'
        Wait-GitStatus $dir ' M a.txt'
        [void](Wait-SideButton $s 'Changes')
        [void](Wait-ActionButton $s 'Publish Branch')
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}

function Test-Commit {
    $dir = New-GitFixture 'commit' 'staged'
    $s = $null
    try {
        $s = Start-ScmSession -Dir $dir
        [void](Wait-SideButton $s 'Staged Changes')
        [void](Wait-ActionButton $s 'Commit')
        $tree = @(Get-AortaTree -Session $s)
        $edit = @($tree | Where-Object { $_.ControlType -eq 'Edit' } | Sort-Object { $_.Rect.Top }) | Select-Object -First 1
        if ($null -eq $edit) { throw 'No commit message field found in the Source Control sidebar.' }
        $pt = Get-AortaNodeClientPoint -Session $s -Node $edit
        Send-AortaClick -Session $s -X $pt.X -Y $pt.Y -SettleMs 150
        Send-AortaText -Session $s -Text 'smoke commit message'
        [void](Wait-UiUntil -TimeoutMs 4000 -What 'commit message typed' -Condition {
            foreach ($n in @(Get-AortaTree -Session $s)) {
                if ($n.ControlType -eq 'Edit' -and $n.Value -eq 'smoke commit message') { return $true }
            }
            return $false
        })
        $commit = Wait-ActionButton $s 'Commit'
        [void](Invoke-AortaNode -Session $s -Node $commit -SettleMs 200)
        [void](Wait-UiUntil -TimeoutMs 10000 -What 'commit recorded' -Condition {
            return ((Get-GitSubject $dir) -ceq 'smoke commit message')
        })
        Wait-GitStatusClean $dir
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}

function Test-OpenDiff {
    $dir = New-GitFixture 'open-diff' 'mixed'
    $s = $null
    try {
        $s = Start-ScmSession -Dir $dir
        $row = Wait-SideButton $s 'a.txt'
        [void](Invoke-AortaNode -Session $s -Node $row -SettleMs 250)
        # Clicking a changed file opens the app's diff tab against HEAD: tab "a.txt (Working Tree)"
        # with the diff editor's title actions (Open File, Previous/Next Change).
        [void](Wait-PatternNode -Session $s -Pattern '^a\.txt \(Working Tree\)' -ControlType 'Button' -TimeoutMs 10000)
        [void](Wait-Node -Session $s -Name 'Open File' -ControlType 'Button' -TimeoutMs 8000)
        [void](Wait-Node -Session $s -Name 'Next Change' -ControlType 'Button' -TimeoutMs 8000)
        [void](Wait-Node -Session $s -Name 'Previous Change' -ControlType 'Button')
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}

function Send-RightClick {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][int]$X, [Parameter(Mandatory)][int]$Y)
    $lp = New-UiMouseLParam -X $X -Y $Y
    Post-UiMessage $Session 0x0200 0 $lp 'WM_MOUSEMOVE'
    Post-UiMessage $Session 0x0204 2 $lp 'WM_RBUTTONDOWN'
    Post-UiMessage $Session 0x0205 0 $lp 'WM_RBUTTONUP'
    Sync-AortaWindow -Session $Session -SettleMs 120
}

function Test-DiscardCancel {
    $dir = New-GitFixture 'discard-cancel' 'mixed'
    $s = $null
    try {
        $s = Start-ScmSession -Dir $dir
        $row = Wait-SideButton $s 'new.txt'
        $pt = Get-AortaNodeClientPoint -Session $s -Node $row
        Send-RightClick -Session $s -X $pt.X -Y $pt.Y
        Invoke-MenuItem $s 'Discard Changes'
        # The untracked-file prompt explains the Recycle Bin; cancel keeps the file and touches nothing.
        [void](Wait-Node -Session $s -Name 'Delete Untracked File' -ControlType 'Text')
        [void](Wait-Node -Session $s -Name 'Move to Recycle Bin' -ControlType 'Button')
        $cancel = Wait-Node -Session $s -Name 'Cancel' -ControlType 'Button'
        [void](Invoke-AortaNode -Session $s -Node $cancel -SettleMs 250)
        Wait-NodeGone -Session $s -Name 'Move to Recycle Bin' -ControlType 'Button'
        if (-not (Test-Path -LiteralPath (Join-Path $dir 'new.txt') -PathType Leaf)) { throw 'Cancelled discard removed new.txt.' }
        if (-not ((Get-GitStatus $dir) -contains '?? new.txt')) { throw 'Cancelled discard changed git status.' }
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}

# ---------------------------------------------------------------------------------------------
# Runner
# ---------------------------------------------------------------------------------------------

$cases = [ordered]@{
    'stage'          = { Test-Stage }
    'unstage'        = { Test-Unstage }
    'commit'         = { Test-Commit }
    'open-diff'      = { Test-OpenDiff }
    'discard-cancel' = { Test-DiscardCancel }
}

$results = New-Object System.Collections.Generic.List[object]
$runSw = [System.Diagnostics.Stopwatch]::StartNew()
Write-Output ("Aorta Source Control UI smoke | exe={0} | pid-host={1}" -f $script:Exe, $PID)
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
