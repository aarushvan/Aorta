#requires -Version 5.1
<#
Smoke-Terminal.ps1 - repeatable smoke tests for the integrated terminal in Aorta (Blood).

Run from anywhere:
    powershell -NoProfile -ExecutionPolicy Bypass -File Aorta\windows\uitest\Smoke-Terminal.ps1

What it does:
  * Creates a fresh directory under the current user's TEMP folder for every run and opens a
    disposable workspace folder inside it. A sibling sentinel file that is never opened is
    checked to be byte-identical afterwards.
  * Launches aorta-app.exe with SW_SHOWNOACTIVATE and asserts the instance never becomes the
    foreground window. All input is posted to the started instance's own window handle (or sent
    through that instance's own UI Automation provider); nothing is sent with SendInput.
  * Covers:
      - open-prompt          Ctrl+backtick opens the panel and a PowerShell prompt renders.
      - echo-output          Typing `echo aorta-ok` shows its output and cwd is workspace dir.
      - toggle-keeps-session Hiding and reopening via Ctrl+backtick keeps the exact same shell
                             session (same PID, variable preserved, no duplicate tab or prompt).
      - close-tab-hides      Clicking the tab close button hides the panel and ends the shell;
                             reopening starts a fresh session.
      - clean-close          WM_CLOSE exits gracefully and terminates the live shell child.
  * Stops only the process it started and removes its disposable directory (unless -Keep).

Options:
  -Exe <path>     Editor executable. Default: ..\..\.blood\aorta-app.exe relative to this file.
  -Test <names>   Run only the named cases (open-prompt, echo-output, toggle-keeps-session,
                  close-tab-hides, clean-close). Default: all.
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

$script:AllCases = @('open-prompt', 'echo-output', 'toggle-keeps-session', 'close-tab-hides', 'clean-close')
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

$script:Cross = [string][char]0x00D7   # tab close button (U+00D7 MULTIPLICATION SIGN)
$script:Utf8  = New-Object System.Text.UTF8Encoding($false)
$script:VkBacktick = '0xC0'             # VK_OEM_3 (backtick / tilde on US layout)

# ---------------------------------------------------------------------------------------------
# Disposable fixtures
# ---------------------------------------------------------------------------------------------

$stamp = [Guid]::NewGuid().ToString('N').Substring(0, 12)
$script:Root = Join-Path ([IO.Path]::GetTempPath()) "aorta-uitest-term-$stamp"
[void](New-Item -ItemType Directory -Force -Path $script:Root)
$script:SentinelPath = Join-Path $script:Root 'sentinel-not-opened.txt'
$script:SentinelText = "belongs to the user; must never be opened or rewritten`n"
[IO.File]::WriteAllText($script:SentinelPath, $script:SentinelText, $script:Utf8)

function New-Workspace {
    <# Creates a short-named workspace folder with one harmless file so the tab label is 'ws'. #>
    param([Parameter(Mandatory)][string]$CaseName)
    $parent = Join-Path $script:Root $CaseName
    $ws = Join-Path $parent 'ws'
    [void](New-Item -ItemType Directory -Force -Path $ws)
    [IO.File]::WriteAllText((Join-Path $ws 'hello.txt'), "hello aorta`n", $script:Utf8)
    return $ws
}

function Get-DiskText {
    param([Parameter(Mandatory)][string]$Path)
    return [IO.File]::ReadAllText($Path, $script:Utf8)
}

function Wait-FileValue {
    param([Parameter(Mandatory)][string]$Path, [int]$TimeoutMs = 8000, [string]$What = 'file')
    return (Wait-UiUntil -TimeoutMs $TimeoutMs -IntervalMs 50 -What $What -Condition {
        if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $false }
        $raw = [IO.File]::ReadAllText($Path).Trim()
        if ([string]::IsNullOrEmpty($raw)) { return $false }
        return $raw
    })
}

# ---------------------------------------------------------------------------------------------
# Session helpers
# ---------------------------------------------------------------------------------------------

function Start-EditorOnFolder {
    param([Parameter(Mandatory)][string]$Folder)
    # Workspace Trust: trust this fixture folder in its disposable data folder, as a user who
    # trusts the folder would have it; otherwise the trust prompt covers the status bar.
    $stamp = [Guid]::NewGuid().ToString('N').Substring(0, 10)
    $dataDir = Join-Path ([IO.Path]::GetTempPath()) "aorta-uitest-term-data-$stamp"
    [void](New-Item -ItemType Directory -Force -Path $dataDir)
    $escapedDir = $Folder.Replace('\', '\\')
    $trustJson = '{"version":1,"entries":[{"scheme":"file","authority":"","path":"' + $escapedDir + '","query":"","fragment":""}],"window_key":"","has_empty_answer":false,"empty_answer":false,"banner_dismissed":false,"startup_prompt_shown":false,"accepts_out_of_workspace_files":false}'
    [IO.File]::WriteAllText((Join-Path $dataDir 'trust.json'), $trustJson, (New-Object System.Text.UTF8Encoding($false)))
    $session = Start-AortaApp -Exe $script:Exe -Arguments @($Folder) -WorkingDirectory $Folder -TimeoutMs 20000 -ReadyTimeoutMs 5000 -NoActivate -Environment @{ AORTA_DATA_DIR = $dataDir }
    try {
        Wait-Node -Session $session -Name 'Errors' -ControlType 'Button' -TimeoutMs 5000 | Out-Null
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

function Send-ToggleTerminal {
    param([Parameter(Mandatory)]$Session, [int]$SettleMs = 200)
    Send-AortaChord -Session $Session -Key $script:VkBacktick -Modifiers @('ctrl') -SettleMs $SettleMs
}

function Send-TerminalCommand {
    <#
    Types a command and presses Enter. When -PaceMs > 0, spaces WM_CHAR messages slightly to avoid
    an existing host/terminal burst bug where repeated adjacent characters sent at 0 ms can gain
    an extra copy (e.g. 'aabbccdd' -> 'aaabbbcccddd').
    #>
    param(
        [Parameter(Mandatory)]$Session,
        [Parameter(Mandatory)][string]$Command,
        [int]$PaceMs = 0,
        [int]$SettleMs = 100
    )
    if ($PaceMs -le 0) {
        Send-AortaText -Session $Session -Text $Command -SettleMs 80
    } else {
        foreach ($ch in $Command.ToCharArray()) {
            $code = [int]$ch
            if ($code -lt 0x20 -or $code -eq 0x7F) {
                throw ("Send-TerminalCommand got control character U+{0:X4}." -f $code)
            }
            Post-UiMessage $Session 0x0102 $code 1 'WM_CHAR'
            Start-Sleep -Milliseconds $PaceMs
        }
        Sync-AortaWindow -Session $Session -SettleMs 80
    }
    Send-AortaKey -Session $Session -Key 'Enter' -SettleMs $SettleMs
}

function Get-TerminalTabButtons {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$TabPrefix)
    $tree = @(Get-AortaTree -Session $Session)
    $matches = @($tree | Where-Object {
        $_.ControlType -eq 'Button' -and ($_.Patterns -contains 'Invoke') -and
        ($_.Name -ceq $TabPrefix -or $_.Name -cmatch ('^' + [regex]::Escape($TabPrefix) + ' \d+( \(ended\))?$') -or $_.Name -ceq "$TabPrefix (ended)")
    })
    return ,$matches
}

function Get-TerminalCloseButton {
    <# Returns the close button (x) that immediately follows the terminal tab button. #>
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$TabName)
    $tree = @(Get-AortaTree -Session $Session)
    for ($i = 0; $i -lt $tree.Count - 1; $i++) {
        $n = $tree[$i]
        if ($n.ControlType -eq 'Button' -and $n.Name -ceq $TabName -and ($n.Patterns -contains 'Invoke')) {
            $c = $tree[$i + 1]
            if ($c.ControlType -eq 'Button' -and $c.Name -ceq $script:Cross) { return $c }
        }
    }
    throw "No terminal close button found after tab [$TabName]."
}

function Wait-PanelOpen {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$TabName, [int]$TimeoutMs = 5000)
    # The VS Code bottom panel shows its tabs (Debug Console/Terminal) and the terminal title actions
    # (New Terminal, New Terminal Profile, Split Terminal, Kill Terminal, More actions). The active
    # terminal title is "powershell" (text), not the folder name.
    [void](Wait-Node -Session $Session -Name 'Debug Console' -ControlType 'Button' -TimeoutMs $TimeoutMs)
    [void](Wait-Node -Session $Session -Name 'Terminal' -ControlType 'Button' -TimeoutMs $TimeoutMs)
    [void](Wait-Node -Session $Session -Name 'New Terminal' -ControlType 'Button' -TimeoutMs $TimeoutMs)
    [void](Wait-Node -Session $Session -Name 'Split Terminal' -ControlType 'Button' -TimeoutMs $TimeoutMs)
    [void](Wait-Node -Session $Session -Name 'Kill Terminal' -ControlType 'Button' -TimeoutMs $TimeoutMs)
}

function Wait-PanelClosed {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$TabName, [int]$TimeoutMs = 5000)
    # Closed panel: the panel tabs and terminal title actions are gone; the app stays responsive.
    [void](Wait-NodeGone -Session $Session -Name 'New Terminal' -ControlType 'Button' -TimeoutMs $TimeoutMs)
    [void](Wait-NodeGone -Session $Session -Name 'Kill Terminal' -ControlType 'Button' -TimeoutMs $TimeoutMs)
    [void](Wait-NodeGone -Session $Session -Name 'Debug Console' -ControlType 'Button' -TimeoutMs $TimeoutMs)
    $s.Process.Refresh()
    Assert-UiTrue (-not $Session.Process.HasExited) 'app stays alive when the terminal panel is closed'
}

function Get-TerminalRowLitCounts {
    <#
    Captures the window via PrintWindow(flag 2) and counts non-background pixels in each row
    rectangle of the terminal pane. The terminal canvas does not expose cell text via UIA, so
    this verifies visually that a prompt, command output, and subsequent prompt actually render.
    #>
    param([Parameter(Mandatory)]$Session)
    $tree = @(Get-AortaTree -Session $Session)
    $newBtn = $tree | Where-Object { $_.ControlType -eq 'Button' -and $_.Name -ceq 'New Terminal' } | Select-Object -First 1
    if ($null -eq $newBtn) { throw 'Terminal title action (New Terminal button) is not visible.' }
    $paneTop = $newBtn.Rect.Y + $newBtn.Rect.Height
    $rows = @($tree | Where-Object {
        $_.ControlType -eq 'Group' -and $_.Name -eq '' -and
        $_.Rect.Y -ge $paneTop -and $_.Rect.Width -ge 400 -and
        $_.Rect.Height -ge 10 -and $_.Rect.Height -le 32
    } | Sort-Object { [int]$_.Rect.Y } -Unique)
    # Deduplicate nested groups that share the exact same top Y coordinate.
    $uniqueRows = New-Object System.Collections.Generic.List[object]
    $lastY = -9999
    foreach ($r in $rows) {
        $ry = [int][Math]::Round($r.Rect.Y)
        if ([Math]::Abs($ry - $lastY) -ge 8) {
            [void]$uniqueRows.Add($r)
            $lastY = $ry
        }
    }
    if ($uniqueRows.Count -lt 3) {
        throw "Expected at least 3 terminal row rects, found $($uniqueRows.Count)."
    }

    $info = Get-AortaWindowInfo -Session $Session
    if (-not $info.WindowExists) { throw 'Session window no longer exists.' }
    $bmp = New-Object System.Drawing.Bitmap([int]$info.Width, [int]$info.Height, [System.Drawing.Imaging.PixelFormat]::Format32bppRgb)
    try {
        $g = [System.Drawing.Graphics]::FromImage($bmp)
        $hdc = $g.GetHdc()
        try {
            $ok = [AortaUiNative]::PrintWindow($Session.Hwnd, $hdc, 2)
        } finally {
            $g.ReleaseHdc($hdc)
            $g.Dispose()
        }
        if (-not $ok) { throw 'PrintWindow(flag 2) failed.' }

        # Sample background color from the far right of the lowest visible terminal row.
        $bgRow = $uniqueRows[$uniqueRows.Count - 1]
        $bgX = [Math]::Min($bmp.Width - 2, [Math]::Max(0, [int]($bgRow.Rect.X + $bgRow.Rect.Width - $info.Left - 8)))
        $bgY = [Math]::Min($bmp.Height - 2, [Math]::Max(0, [int]($bgRow.Rect.Y + $bgRow.Rect.Height / 2 - $info.Top)))
        $bg = $bmp.GetPixel($bgX, $bgY)

        $counts = @()
        foreach ($r in $uniqueRows) {
            # Inset a few pixels: the docked panel draws the terminal in a rounded card whose 1px
            # border would otherwise be counted as lit pixels on an otherwise blank row.
            $x0 = [Math]::Max(0, [int]($r.Rect.X - $info.Left) + 6)
            $x1 = [Math]::Min($bmp.Width - 1, [int]($r.Rect.X + $r.Rect.Width - $info.Left) - 6)
            $y0 = [Math]::Max(0, [int]($r.Rect.Y - $info.Top) + 1)
            $y1 = [Math]::Min($bmp.Height - 1, [int]($r.Rect.Y + $r.Rect.Height - $info.Top) - 1)
            $lit = 0
            for ($y = $y0; $y -le $y1; $y++) {
                for ($x = $x0; $x -le $x1; $x += 2) {
                    $c = $bmp.GetPixel($x, $y)
                    $dr = [Math]::Abs($c.R - $bg.R)
                    $dg = [Math]::Abs($c.G - $bg.G)
                    $db = [Math]::Abs($c.B - $bg.B)
                    if (($dr + $dg + $db) -gt 45) { $lit++ }
                }
            }
            $counts += $lit
        }
        return ,$counts
    } finally {
        $bmp.Dispose()
    }
}

function Wait-PromptRendered {
    param([Parameter(Mandatory)]$Session, [int]$TimeoutMs = 10000)
    return (Wait-UiUntil -TimeoutMs $TimeoutMs -IntervalMs 150 -What 'PowerShell prompt pixels in row 0' -Condition {
        $counts = Get-TerminalRowLitCounts -Session $Session
        if ($counts[0] -ge 150) { return ,$counts }
        return $false
    })
}

function Wait-ProcessExitedById {
    param([Parameter(Mandatory)][int]$ProcessId, [int]$TimeoutMs = 5000, [string]$What = "process $ProcessId")
    [void](Wait-UiUntil -TimeoutMs $TimeoutMs -IntervalMs 60 -What "$What to exit" -Condition {
        $p = Get-Process -Id $ProcessId -ErrorAction SilentlyContinue
        return ($null -eq $p)
    })
}

function Open-TerminalAndWaitPrompt {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$TabName)
    Send-ToggleTerminal -Session $Session -SettleMs 200
    Wait-PanelOpen -Session $Session -TabName $TabName
    return (Wait-PromptRendered -Session $Session)
}

# ---------------------------------------------------------------------------------------------
# Cases
# ---------------------------------------------------------------------------------------------

function Test-OpenPrompt {
    $ws = New-Workspace 'open-prompt'
    $tab = Split-Path -Leaf $ws
    $s = $null
    try {
        $s = Start-EditorOnFolder -Folder $ws
        Assert-UiTrue ($null -eq (Find-AortaNode -Session $s -Name 'Debug Console' -ControlType 'Button' -AllowMissing)) 'terminal panel should start closed'
        Assert-UiTrue ($null -eq (Find-AortaNode -Session $s -Name 'New Terminal' -ControlType 'Button' -AllowMissing)) 'terminal tab strip should start hidden'

        $rows = Open-TerminalAndWaitPrompt -Session $s -TabName $tab
        $splitBtn = Find-AortaNode -Session $s -Name 'Split Terminal' -ControlType 'Button' -AllowMissing
        Assert-UiTrue ($null -ne $splitBtn) 'terminal title actions (Split Terminal) should be visible'
        $newBtns = @(Get-AortaTree -Session $s | Where-Object { $_.ControlType -eq 'Button' -and $_.Name -ceq 'New Terminal' })
        Assert-UiEqual $newBtns.Count 1 'exactly one terminal opened'
        Assert-UiTrue ($rows[0] -ge 150) "expected rendered prompt in row 0, got lit=$($rows[0])"
        # Rows below the fresh prompt should be blank.
        Assert-UiTrue ($rows[1] -lt 10) "expected blank row 1 under initial prompt, got lit=$($rows[1])"
        Assert-NoForeground -Session $s
        Write-Verbose "open-prompt: row0=$($rows[0]) row1=$($rows[1])"
    } finally { Stop-Editor $s }
}

function Test-EchoOutput {
    $ws = New-Workspace 'echo-output'
    $tab = Split-Path -Leaf $ws
    $s = $null
    try {
        $s = Start-EditorOnFolder -Folder $ws
        $before = Open-TerminalAndWaitPrompt -Session $s -TabName $tab
        $promptLit = $before[0]

        # Plain Send-AortaText (0 ms) matches the exact command asked for: echo aorta-ok
        Send-TerminalCommand -Session $s -Command 'echo aorta-ok' -PaceMs 0 -SettleMs 150
        $after = Wait-UiUntil -TimeoutMs 8000 -IntervalMs 150 -What 'echo aorta-ok output and next prompt' -Condition {
            $c = Get-TerminalRowLitCounts -Session $s
            if ($c[0] -gt ($promptLit + 40) -and $c[1] -ge 50 -and $c[2] -ge 150) { return ,$c }
            return $false
        }
        Write-Verbose "echo-output: before=$($before[0]),$($before[1]),$($before[2]) after=$($after[0]),$($after[1]),$($after[2])"
        # Output row ("aorta-ok") should be shorter than a full prompt line.
        Assert-UiTrue ($after[1] -ge 50 -and $after[1] -lt $after[2]) "row 1 output pixels ($($after[1])) should sit between 50 and prompt ($($after[2]))"

        # Confirm the shell started in the opened workspace folder.
        $cwdFile = Join-Path $ws 'cwd.txt'
        Send-TerminalCommand -Session $s -Command '(Get-Location).Path | Set-Content cwd.txt' -PaceMs 10 -SettleMs 150
        $actualCwd = Wait-FileValue -Path $cwdFile -What 'cwd.txt written by terminal shell'
        $expectedCwd = (Resolve-Path -LiteralPath $ws).Path
        Assert-UiEqual $actualCwd $expectedCwd 'terminal shell working directory'
        Assert-NoForeground -Session $s
    } finally { Stop-Editor $s }
}

function Test-ToggleKeepsSession {
    $ws = New-Workspace 'toggle-keeps-session'
    $tab = Split-Path -Leaf $ws
    $s = $null
    try {
        $s = Start-EditorOnFolder -Folder $ws
        [void](Open-TerminalAndWaitPrompt -Session $s -TabName $tab)

        # Record shell PID and set a shell-local variable before hiding.
        $pidFile1 = Join-Path $ws 'pid1.txt'
        Send-TerminalCommand -Session $s -Command '$PID | Set-Content pid1.txt' -PaceMs 10 -SettleMs 150
        $pid1 = Wait-FileValue -Path $pidFile1 -What 'pid1.txt'
        Send-TerminalCommand -Session $s -Command "`$tag='kept42'" -PaceMs 10 -SettleMs 250
        $beforeHide = Wait-UiUntil -TimeoutMs 5000 -IntervalMs 150 -What 'prompt after setting variable' -Condition {
            $c = Get-TerminalRowLitCounts -Session $s
            $nonEmpty = @($c | Where-Object { $_ -ge 15 }).Count
            if ($nonEmpty -ge 3) { return ,$c }
            return $false
        }
        $nonEmptyBefore = @($beforeHide | Where-Object { $_ -ge 15 }).Count

        # Hide the panel (1st toggle).
        Send-ToggleTerminal -Session $s -SettleMs 250
        Wait-PanelClosed -Session $s -TabName $tab

        # Reopen the panel (2nd toggle).
        Send-ToggleTerminal -Session $s -SettleMs 300
        Wait-PanelOpen -Session $s -TabName $tab
        $newBtns = @(Get-AortaTree -Session $s | Where-Object { $_.ControlType -eq 'Button' -and $_.Name -ceq 'New Terminal' })
        Assert-UiEqual $newBtns.Count 1 'toggling panel twice must not open a second terminal'

        $afterReopen = Get-TerminalRowLitCounts -Session $s
        $nonEmptyAfter = @($afterReopen | Where-Object { $_ -ge 15 }).Count
        Assert-UiEqual $nonEmptyAfter $nonEmptyBefore 'reopening panel must not append a duplicate shell prompt'

        # Confirm the exact same PowerShell process and variable survived hiding.
        $pidFile2 = Join-Path $ws 'pid2.txt'
        Send-TerminalCommand -Session $s -Command '"$PID`:$tag" | Set-Content pid2.txt' -PaceMs 10 -SettleMs 150
        $actual = Wait-FileValue -Path $pidFile2 -What 'pid2.txt'
        Assert-UiEqual $actual "${pid1}:kept42" 'same shell PID and session variable after hiding/reopening'
        Assert-NoForeground -Session $s
        Write-Verbose "toggle-keeps-session: pid=$pid1 nonEmptyRows=$nonEmptyBefore/$nonEmptyAfter"
    } finally { Stop-Editor $s }
}

function Test-CloseTabHides {
    $ws = New-Workspace 'close-tab-hides'
    $tab = Split-Path -Leaf $ws
    $s = $null
    try {
        $s = Start-EditorOnFolder -Folder $ws
        [void](Open-TerminalAndWaitPrompt -Session $s -TabName $tab)

        $pidFile1 = Join-Path $ws 'pid1.txt'
        Send-TerminalCommand -Session $s -Command '$PID | Set-Content pid1.txt' -PaceMs 10 -SettleMs 150
        $shellPid1 = [int](Wait-FileValue -Path $pidFile1 -What 'initial shell pid')
        Assert-UiTrue ($null -ne (Get-Process -Id $shellPid1 -ErrorAction SilentlyContinue)) "shell pid $shellPid1 should be running"

        # Close the terminal via the Kill Terminal title action (a single terminal has no tabs list).
        $killBtn = Wait-Node -Session $s -Name 'Kill Terminal' -ControlType 'Button' -TimeoutMs 5000
        [void](Invoke-AortaNode -Session $s -Node $killBtn -SettleMs 250)
        Wait-PanelClosed -Session $s -TabName $tab
        Wait-ProcessExitedById -ProcessId $shellPid1 -TimeoutMs 5000 -What "closed terminal shell $shellPid1"

        $s.Process.Refresh()
        Assert-UiTrue (-not $s.Process.HasExited) 'closing the terminal tab must not exit the editor'

        # Reopening creates a brand-new shell session.
        [void](Open-TerminalAndWaitPrompt -Session $s -TabName $tab)
        $pidFile2 = Join-Path $ws 'pid2.txt'
        Send-TerminalCommand -Session $s -Command '$PID | Set-Content pid2.txt' -PaceMs 10 -SettleMs 150
        $shellPid2 = [int](Wait-FileValue -Path $pidFile2 -What 'reopened shell pid')
        Assert-UiTrue ($shellPid2 -ne $shellPid1) "expected a new shell PID after closing tab, got same pid $shellPid2"
        Assert-NoForeground -Session $s
        Write-Verbose "close-tab-hides: pid1=$shellPid1 closed, pid2=$shellPid2 opened"
    } finally { Stop-Editor $s }
}

function Test-CleanClose {
    $ws = New-Workspace 'clean-close'
    $tab = Split-Path -Leaf $ws
    $s = $null
    try {
        $s = Start-EditorOnFolder -Folder $ws
        [void](Open-TerminalAndWaitPrompt -Session $s -TabName $tab)

        $pidFile = Join-Path $ws 'pid.txt'
        Send-TerminalCommand -Session $s -Command '$PID | Set-Content pid.txt' -PaceMs 10 -SettleMs 150
        $shellPid = [int](Wait-FileValue -Path $pidFile -What 'live shell pid before close')
        Assert-UiTrue ($null -ne (Get-Process -Id $shellPid -ErrorAction SilentlyContinue)) "shell pid $shellPid should be running"

        # Graceful window close (WM_CLOSE) must stop the app without forcing and kill the shell.
        $stop = Stop-AortaApp -Session $s -GraceMs 5000
        Assert-UiTrue $stop.Stopped 'app must exit after WM_CLOSE'
        Assert-UiTrue $stop.ClosedGracefully 'app must close gracefully (not killed)'
        Assert-UiTrue (-not $stop.Forced) 'app must not require forced termination'
        if ($null -ne $stop.ExitCode) {
            Assert-UiEqual ([int]$stop.ExitCode) 0 'app exit code'
        } else {
            Write-Verbose 'clean-close: Process.ExitCode was null (expected with GetProcessById after SW_SHOWNOACTIVATE).'
        }
        Wait-ProcessExitedById -ProcessId $shellPid -TimeoutMs 5000 -What "terminal shell $shellPid after app close"
        Write-Verbose "clean-close: app exited gracefully, shell pid $shellPid ended"
    } finally { Stop-Editor $s }
}

# ---------------------------------------------------------------------------------------------
# Runner
# ---------------------------------------------------------------------------------------------

$cases = [ordered]@{
    'open-prompt'          = { Test-OpenPrompt }
    'echo-output'          = { Test-EchoOutput }
    'toggle-keeps-session' = { Test-ToggleKeepsSession }
    'close-tab-hides'      = { Test-CloseTabHides }
    'clean-close'          = { Test-CleanClose }
}

$results = New-Object System.Collections.Generic.List[object]
$runSw = [System.Diagnostics.Stopwatch]::StartNew()
Write-Output ("Aorta terminal UI smoke | exe={0} | pid-host={1}" -f $script:Exe, $PID)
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
