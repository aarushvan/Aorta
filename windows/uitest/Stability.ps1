#requires -Version 5.1
<#
Stability.ps1 - Windows robustness checks taken from complaints about other editors.

Every launch uses a temporary AORTA_DATA_DIR, APPDATA and LOCALAPPDATA. Only processes this
script started (and their descendants) are inspected or stopped, and only its own window is captured.

    powershell -NoProfile -ExecutionPolicy Bypass -File Stability.ps1 [-Test starts,folders] [-Out dir]

Opt-in: opens real editor windows, so it needs AORTA_UI_SMOKE_OPT_IN=1 (see SMOKE-TESTS.md).
Exit code 0 only when every selected check passes.
#>
[CmdletBinding()]
param(
    [string]$Exe,
    [string[]]$Test = @('console','starts','folders','damaged','cpu','repaint','pointer','minsize','fullscreen','children','memory'),
    [string]$Out,
    [int]$Starts = 30,
    [int]$MemoryMinutes = 10
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Guard-DesktopUiSmoke.ps1')
Assert-AortaUiSmokeOptIn
if (-not $Exe) { $Exe = Join-Path $PSScriptRoot '..\..\.blood\aorta-app.exe' }
$Exe = (Resolve-Path -LiteralPath $Exe).Path
$Test = @($Test | ForEach-Object { $_ -split ',' })
. (Join-Path $PSScriptRoot 'AortaUiDriver.ps1')
# Held for the whole run, so no other window suite starts while this one measures.
[void](Enter-AortaUiRunLock)

Add-Type @'
using System;
using System.Diagnostics;
using System.Runtime.InteropServices;
public static class StabilityNative {
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int cmd);
    [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int cx, int cy, uint flags);
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
    [DllImport("user32.dll")] public static extern IntPtr GetWindowLongPtrW(IntPtr h, int i);
    [DllImport("user32.dll")] public static extern IntPtr GetWindowDpiAwarenessContext(IntPtr h);
    [DllImport("user32.dll")] public static extern bool AreDpiAwarenessContextsEqual(IntPtr a, IntPtr b);
    [DllImport("user32.dll")] static extern IntPtr SendMessageTimeoutW(IntPtr h, uint m, IntPtr w, IntPtr l, uint f, uint t, out IntPtr r);
    // Milliseconds the UI thread took to answer WM_NULL; 10000 means hung.
    public static double Ping(IntPtr h) {
        Stopwatch s = Stopwatch.StartNew(); IntPtr r;
        IntPtr ok = SendMessageTimeoutW(h, 0, IntPtr.Zero, IntPtr.Zero, 0, 10000, out r);
        return ok == IntPtr.Zero ? 10000.0 : s.Elapsed.TotalMilliseconds;
    }
}
'@
Add-Type -AssemblyName System.Windows.Forms

$work = Join-Path ([IO.Path]::GetTempPath()) ('aorta-stab-' + [guid]::NewGuid().ToString('N').Substring(0,8))
[void](New-Item -ItemType Directory -Path $work)
if (-not $Out) { $Out = Join-Path ([IO.Path]::GetTempPath()) 'aorta-stability-out' }
[void](New-Item -ItemType Directory -Force -Path $Out)
$results = New-Object System.Collections.Generic.List[object]
$cores = [Environment]::ProcessorCount
$launched = New-Object System.Collections.Generic.List[object]

function Add-Result($Check, $Measured, [bool]$Pass) {
    $r = [pscustomobject]@{ Check = $Check; Measured = $Measured; Result = $(if ($Pass) { 'PASS' } else { 'FAIL' }) }
    $results.Add($r)
    Write-Host ("{0}  {1}: {2}" -f $r.Result, $Check, $Measured)
}

# One UI run at a time: wait while somebody else's test window is open.
function Wait-Turn {
    $deadline = (Get-Date).AddMinutes(10)
    while ((Get-Date) -lt $deadline) {
        $other = @(Get-Process -Name aorta-app, aorta-app -ErrorAction SilentlyContinue |
            Where-Object { $_.MainWindowHandle -ne [IntPtr]::Zero })
        if ($other.Count -eq 0) { return }
        Start-Sleep -Seconds 5
    }
    Write-Warning 'Another Aorta window stayed open for 10 minutes; continuing beside it.'
}

function New-Profile {
    $p = Join-Path $work ('p-' + [guid]::NewGuid().ToString('N').Substring(0,8))
    foreach ($d in 'data','appdata','local') { [void](New-Item -ItemType Directory -Force -Path (Join-Path $p $d)) }
    return $p
}

# Starts the app and times it. Environment is inherited, so set and restore around the launch.
function Start-App {
    param([string]$Profile, [string[]]$Arguments = @(), [hashtable]$Env = @{}, [switch]$NoUia)
    $all = @{ AORTA_DATA_DIR = "$Profile\data"; APPDATA = "$Profile\appdata"; LOCALAPPDATA = "$Profile\local" }
    foreach ($k in $Env.Keys) { $all[$k] = $Env[$k] }
    $old = @{}
    foreach ($k in $all.Keys) { $old[$k] = [Environment]::GetEnvironmentVariable($k); [Environment]::SetEnvironmentVariable($k, $all[$k]) }
    $fg = [AortaUiNative]::GetForegroundWindow()
    try {
        $sw = [Diagnostics.Stopwatch]::StartNew()
        $id = [AortaUiNative]::StartNoActivate($Exe, (Join-UiArguments $Arguments), $work, [IntPtr]::Zero)
    } finally {
        foreach ($k in $old.Keys) { [Environment]::SetEnvironmentVariable($k, $old[$k]) }
    }
    if ($id -lt 0) { throw "CreateProcess failed: $(-$id)" }
    $proc = [Diagnostics.Process]::GetProcessById($id)
    $null = $proc.Handle
    $hwnd = [IntPtr]::Zero; $shown = $null; $drawn = $null
    while ($sw.ElapsedMilliseconds -lt 30000 -and -not $proc.HasExited) {
        $w = [AortaUiNative]::WindowsOfProcess([uint32]$id, 'BloodUiWindowClass', $true)
        if ($w.Length -gt 0) { $hwnd = $w[0]; $shown = $sw.Elapsed.TotalMilliseconds; break }
        Start-Sleep -Milliseconds 2
    }
    $session = [pscustomobject]@{ Process = $proc; Pid = $id; Hwnd = $hwnd; DataDir = $null; Shown = $shown; Drawn = $null; StoleFocus = $false; Title = ''; Class = '' }
    $script:launched.Add($proc)
    if ($hwnd -ne [IntPtr]::Zero -and -not $NoUia) {
        while ($sw.ElapsedMilliseconds -lt 30000 -and -not $proc.HasExited) {
            try {
                $root = [System.Windows.Automation.AutomationElement]::FromHandle($hwnd)
                if ($null -ne [System.Windows.Automation.TreeWalker]::RawViewWalker.GetFirstChild($root)) { $session.Drawn = $sw.Elapsed.TotalMilliseconds; break }
            } catch { }
            Start-Sleep -Milliseconds 5
        }
    }
    $session.StoleFocus = ($hwnd -ne [IntPtr]::Zero -and [AortaUiNative]::GetForegroundWindow() -eq $hwnd -and $fg -ne $hwnd)
    return $session
}

# WM_CLOSE, then report whether it exited by itself and with what code.
function Close-App($s, [int]$GraceMs = 8000) {
    if ($s.Process.HasExited) { return [pscustomobject]@{ Clean = $false; Code = $s.Process.ExitCode } }
    [void][AortaUiNative]::PostMessageW($s.Hwnd, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero)
    if ($s.Process.WaitForExit($GraceMs)) { return [pscustomobject]@{ Clean = $true; Code = $s.Process.ExitCode } }
    $s.Process.Kill(); [void]$s.Process.WaitForExit(3000)
    return [pscustomobject]@{ Clean = $false; Code = $null }
}

function Get-Descendants([int]$Root) {
    $all = @(Get-CimInstance Win32_Process -Property ProcessId, ParentProcessId, Name)
    $found = New-Object System.Collections.Generic.List[object]
    $queue = New-Object System.Collections.Generic.Queue[int]
    $queue.Enqueue($Root)
    while ($queue.Count) {
        $p = $queue.Dequeue()
        foreach ($c in $all | Where-Object { $_.ParentProcessId -eq $p -and $_.ProcessId -ne $p }) {
            $found.Add($c); $queue.Enqueue([int]$c.ProcessId)
        }
    }
    return $found.ToArray()
}

function Get-TreeText($s) {
    (Get-AortaTree -Session $s | ForEach-Object { $_.Name }) -join "`n"
}

function Save-Shot($s, $Name) { Save-AortaPng -Session $s -Path (Join-Path $Out "$Name.png") -AllowBlank }

function Get-ShotHash($s, $Name) { (Get-FileHash -LiteralPath (Save-Shot $s $Name).Path).Hash }

function Invoke-PaletteCommand($s, $Title) {
    Send-AortaChord -Session $s -Key 'p' -Modifiers @('ctrl','shift') -SettleMs 200
    Send-AortaText -Session $s -Text $Title
    Start-Sleep -Milliseconds 300
    Send-AortaKey -Session $s -Key Enter -SettleMs 300
}

function New-SmallFolder {
    $d = Join-Path $work 'small'
    if (-not (Test-Path $d)) {
        [void](New-Item -ItemType Directory -Force -Path "$d\src")
        [IO.File]::WriteAllText("$d\readme.txt", (("The quick brown fox jumps over the lazy dog.`n") * 400))
        [IO.File]::WriteAllText("$d\src\main.blood", "namespace demo`nfn main() {}`n")
    }
    return $d
}

# --- console --------------------------------------------------------------------------------------
function Test-Console {
    $b = [IO.File]::ReadAllBytes($Exe)
    $pe = [BitConverter]::ToInt32($b, 0x3c)
    $sub = [BitConverter]::ToInt16($b, $pe + 24 + 68)
    Add-Result 'no console window (PE subsystem 2 = GUI)' "subsystem $sub" ($sub -eq 2)
}

# --- starts ---------------------------------------------------------------------------------------
function Test-Starts {
    $profile = New-Profile
    $shown = @(); $drawn = @(); $bad = 0; $focus = 0
    for ($i = 1; $i -le $Starts; $i++) {
        Wait-Turn
        $s = Start-App -Profile $profile -Arguments @((New-SmallFolder))
        if ($null -eq $s.Shown -or $null -eq $s.Drawn) { $bad++ } else { $shown += $s.Shown; $drawn += $s.Drawn }
        if ($s.StoleFocus) { $focus++ }
        Start-Sleep -Milliseconds 150
        $c = Close-App $s
        if (-not $c.Clean -or $c.Code -ne 0) { $bad++; Write-Host "start $i : clean=$($c.Clean) code=$($c.Code)" }
    }
    $a = @($shown | Sort-Object); $b = @($drawn | Sort-Object)
    Add-Result "$Starts starts in a row, window and clean exit" "$bad failures" ($bad -eq 0)
    Add-Result 'time to window (median / max)' ('{0:N0} / {1:N0} ms' -f $a[[int]($a.Count/2)], $a[-1]) ($a[-1] -lt 2000)
    Add-Result 'time to first UI content (median / max)' ('{0:N0} / {1:N0} ms' -f $b[[int]($b.Count/2)], $b[-1]) ($b[-1] -lt 3000)
    Add-Result 'no stolen focus when started without activation' "$focus of $Starts" ($focus -eq 0)
}

# --- folders --------------------------------------------------------------------------------------
function Test-OneFolder($Label, $Path, [int]$Seconds = 20) {
    Wait-Turn
    $s = Start-App -Profile (New-Profile) -Arguments @($Path) -NoUia
    try {
        $max = 0.0; $sw = [Diagnostics.Stopwatch]::StartNew()
        while ($sw.Elapsed.TotalSeconds -lt $Seconds -and -not $s.Process.HasExited) {
            $p = [StabilityNative]::Ping($s.Hwnd); if ($p -gt $max) { $max = $p }
            Start-Sleep -Milliseconds 50
        }
        # The first answered ping after the window appears is when it starts taking input.
        $alive = -not $s.Process.HasExited
        $null = Save-Shot $s "folder-$Label"
        $s.Process.Refresh()
        $mem = if ($alive) { $s.Process.PrivateMemorySize64 / 1MB } else { 0 }
        $text = Get-TreeText $s
        $text | Set-Content -Encoding utf8 (Join-Path $Out "folder-$Label.txt")
        $c = Close-App $s
        Add-Result "open $Label folder" ('window {0:N0} ms, longest UI stall from then on {1:N0} ms, {2:N0} MB, exit {3}' -f $s.Shown, $max, $mem, $c.Code) ($alive -and $max -lt 1000 -and $c.Clean -and $c.Code -eq 0)
        return $text
    } finally { if (-not $s.Process.HasExited) { $s.Process.Kill() } }
}

function Test-Folders {
    $null = Test-OneFolder 'small' (New-SmallFolder) 5
    $flat = Join-Path $work 'large-flat'
    $nested = Join-Path $work 'large-nested'
    [void](New-Item -ItemType Directory -Path $flat, $nested)
    for ($i = 0; $i -lt 100000; $i++) { [IO.File]::Create("$flat\f$i.txt").Dispose() }
    for ($d = 0; $d -lt 200; $d++) {
        $sub = "$nested\dir$d\inner"; [void][IO.Directory]::CreateDirectory($sub)
        for ($i = 0; $i -lt 500; $i++) { [IO.File]::Create("$sub\f$i.txt").Dispose() }
    }
    $null = Test-OneFolder 'large-nested-100k' $nested 30
    $null = Test-OneFolder 'large-flat-100k' $flat 30
    $locked = Join-Path $work 'unreadable'
    [void](New-Item -ItemType Directory -Path $locked)
    [IO.File]::WriteAllText("$locked\x.txt", 'x')
    $me = [Security.Principal.WindowsIdentity]::GetCurrent().Name
    & icacls.exe $locked /deny "${me}:(RD)" | Out-Null
    try {
        $text = Test-OneFolder 'unreadable' $locked 5
        Add-Result 'unreadable folder is reported to the user' $(if ($text -match 'Could not (read|open)') { 'message shown' } else { 'no message' }) ($text -match 'Could not (read|open)')
    } finally { & icacls.exe $locked /remove:d $me | Out-Null }
}

# --- damaged settings and session -----------------------------------------------------------------
function Test-Damaged {
    $folder = New-SmallFolder
    $seed = New-Profile
    Wait-Turn
    $s = Start-App -Profile $seed -Arguments @($folder, "$folder\readme.txt")
    Start-Sleep -Milliseconds 800
    Invoke-PaletteCommand $s 'Zoom In'
    Invoke-PaletteCommand $s 'Zoom Reset'
    $null = Close-App $s
    $names = @(Get-ChildItem -LiteralPath "$seed\data" -Recurse -File | ForEach-Object { $_.FullName.Substring("$seed\data".Length + 1) })
    Write-Host "data files after a normal run: $($names -join ', ')"
    $targets = @($names | Where-Object { $_ -match '\.json$' }) + @('settings.json', 'session.json', 'recent.json', 'keybindings.json') | Select-Object -Unique
    $variants = [ordered]@{
        empty = [byte[]]@()
        zeros = (New-Object byte[] 4096)
        garbage = [byte[]](0xff, 0xfe, 0x00, 0x7b, 0x81, 0x90, 0x22, 0x5c)
        truncated = [Text.Encoding]::UTF8.GetBytes('{"folder":"C:\\x","files":[{"pa')
        wrongtype = [Text.Encoding]::UTF8.GetBytes('[1,2,3]')
        nulls = [Text.Encoding]::UTF8.GetBytes('{"folder":null,"files":null,"active":-1,"editor.fontSize":1e999}')
        deep = [Text.Encoding]::UTF8.GetBytes(('[' * 200000))
    }
    $bad = @(); $runs = 0
    foreach ($v in $variants.Keys) {
        $profile = New-Profile
        Copy-Item -Path "$seed\data\*" -Destination "$profile\data" -Recurse -Force
        foreach ($t in $targets) {
            $file = if ($t -eq 'keybindings.json') { "$profile\appdata\Code\User\keybindings.json" } else { "$profile\data\$t" }
            [void](New-Item -ItemType Directory -Force -Path (Split-Path $file))
            [IO.File]::WriteAllBytes($file, [byte[]]$variants[$v])
        }
        Wait-Turn
        $runs++
        $s = Start-App -Profile $profile
        Start-Sleep -Milliseconds 1200
        $alive = -not $s.Process.HasExited -and $s.Drawn
        if ($alive) { $null = Save-Shot $s "damaged-$v" }
        $c = Close-App $s
        if (-not $alive -or -not $c.Clean -or $c.Code -ne 0) { $bad += "$v(exit $($c.Code))" }
    }
    # Missing: the whole data folder does not exist.
    $profile = New-Profile
    Remove-Item -LiteralPath "$profile\data" -Recurse -Force
    $s = Start-App -Profile $profile; Start-Sleep -Milliseconds 800; $c = Close-App $s; $runs++
    if (-not $s.Drawn -or $c.Code -ne 0) { $bad += 'missing' }
    Add-Result "missing/damaged settings and session ($($targets -join ', '))" "$($bad.Count) of $runs starts failed $($bad -join ' ')" ($bad.Count -eq 0)
}

# --- CPU ------------------------------------------------------------------------------------------
function Measure-Cpu($s, [int]$Seconds, [scriptblock]$While) {
    $s.Process.Refresh(); $t0 = $s.Process.TotalProcessorTime.TotalMilliseconds
    $sw = [Diagnostics.Stopwatch]::StartNew()
    if ($While) { while ($sw.Elapsed.TotalSeconds -lt $Seconds) { & $While } } else { Start-Sleep -Seconds $Seconds }
    $wall = $sw.Elapsed.TotalMilliseconds
    $s.Process.Refresh()
    return 100.0 * ($s.Process.TotalProcessorTime.TotalMilliseconds - $t0) / $wall
}

function Test-Cpu {
    Wait-Turn
    $folder = New-SmallFolder
    $s = Start-App -Profile (New-Profile) -Arguments @($folder, "$folder\readme.txt")
    try {
        Start-Sleep -Seconds 5
        $idle = Measure-Cpu $s 60
        Add-Result 'idle CPU over 60 s (% of one core)' ('{0:N2} % ({1:N3} % of {2} threads)' -f $idle, ($idle/$cores), $cores) ($idle -lt 1.0)
        $info = Get-AortaWindowInfo -Session $s
        $script:mi = 0
        $move = {
            $script:mi++
            $x = 20 + ($script:mi * 17) % ($info.ClientWidth - 40)
            $y = 20 + ($script:mi * 11) % ($info.ClientHeight - 40)
            [void][AortaUiNative]::PostMessageW($s.Hwnd, 0x0200, [IntPtr]::Zero, [IntPtr](($y -shl 16) -bor $x))
            Start-Sleep -Milliseconds 8
        }
        $moving = Measure-Cpu $s 30 $move
        $rate = $script:mi / 30
        Add-Result 'CPU while the mouse moves (% of one core)' ('{0:N1} % ({1:N2} % of machine) at {2:N0} moves/s' -f $moving, ($moving/$cores), $rate) ($moving -lt 15.0)
        $after = Measure-Cpu $s 10
        Add-Result 'CPU settles after the mouse stops' ('{0:N2} % of one core' -f $after) ($after -lt 1.0)
    } finally { $null = Close-App $s }
}

# --- repaint --------------------------------------------------------------------------------------
function Test-Repaint {
    Wait-Turn
    $folder = New-SmallFolder
    $copy = Join-Path $work 'repaint.txt'; Copy-Item "$folder\readme.txt" $copy
    $s = Start-App -Profile (New-Profile) -Arguments @($copy)
    try {
        Start-Sleep -Seconds 1
        $script:n = 0
        $check = {
            param($label)
            Start-Sleep -Milliseconds 500
            $script:n++
            $a = Get-ShotHash $s "repaint-$label-a"
            Send-AortaText -Session $s -Text "Z$($script:n)ZZZZ "
            Start-Sleep -Milliseconds 400
            $shot = Save-Shot $s "repaint-$label"
            $b = (Get-FileHash $shot.Path).Hash
            $r = New-Object StabilityNative+RECT; [void][StabilityNative]::GetWindowRect($s.Hwnd, [ref]$r)
            Add-Result "repaints after $label" ("{0}x{1}, {2} colours, changed={3}" -f $shot.Width, $shot.Height, $shot.DistinctColors, ($a -ne $b)) (($a -ne $b) -and -not $shot.IsBlank -and $shot.DistinctColors -gt 8)
        }
        & $check 'start'
        [void][StabilityNative]::ShowWindow($s.Hwnd, 7); Start-Sleep -Seconds 1
        Send-AortaText -Session $s -Text 'while minimised '
        [void][StabilityNative]::ShowWindow($s.Hwnd, 4)
        & $check 'minimise-restore'
        [void][StabilityNative]::ShowWindow($s.Hwnd, 3); & $check 'maximise'
        [void][StabilityNative]::ShowWindow($s.Hwnd, 4); & $check 'unmaximise'
        foreach ($i in 0..20) { [void][StabilityNative]::SetWindowPos($s.Hwnd, [IntPtr]::Zero, 80, 80, 700 + $i*30, 450 + $i*15, 0x14); Start-Sleep -Milliseconds 10 }
        & $check 'resize'
        $screens = [System.Windows.Forms.Screen]::AllScreens
        if ($screens.Count -ge 2) {
            foreach ($scr in @($screens | Where-Object { -not $_.Primary }) + @($screens | Where-Object Primary)) {
                [void][StabilityNative]::SetWindowPos($s.Hwnd, [IntPtr]::Zero, $scr.Bounds.X + 100, $scr.Bounds.Y + 100, 1100, 700, 0x14)
                & $check ('move-to-' + $(if ($scr.Primary) { 'primary' } else { 'second' }) + '-display')
            }
        }
        $dpi = [AortaUiNative]::GetDpiForWindow($s.Hwnd)
        $v2 = [StabilityNative]::AreDpiAwarenessContextsEqual([StabilityNative]::GetWindowDpiAwarenessContext($s.Hwnd), [IntPtr](-4))
        Add-Result 'per-monitor-v2 DPI aware' "dpi $dpi, v2=$v2" $v2
        foreach ($i in 1..4) { Invoke-PaletteCommand $s 'View: Zoom In' }
        $null = Save-Shot $s 'zoom-in'; & $check 'zoom-in'
        Invoke-PaletteCommand $s 'View: Reset Zoom'
    } finally { if (-not $s.Process.HasExited) { $s.Process.Kill(); [void]$s.Process.WaitForExit(3000) } }
}

# --- pointer --------------------------------------------------------------------------------------
# Moving the mouse with no button held must not select text; dragging must.
function Test-Pointer {
    Wait-Turn
    $folder = New-SmallFolder
    $s = Start-App -Profile (New-Profile) -Arguments @("$folder\readme.txt")
    try {
        Start-Sleep -Seconds 1
        $post = { param($msg, $x, $y, $w = 0) [void][AortaUiNative]::PostMessageW($s.Hwnd, $msg, [IntPtr]$w, [IntPtr](($y -shl 16) -bor $x)); Start-Sleep -Milliseconds 30 }
        $selected = { if ((Get-TreeText $s) -match '(\d+) selected') { [int]$Matches[1] } else { 0 } }
        foreach ($i in 1..10) { & $post 0x200 (500 + $i*5) (200 + $i*10) }
        Start-Sleep -Milliseconds 300
        $n = & $selected
        Add-Result 'moving the mouse over text selects nothing' "$n characters selected" ($n -eq 0)
        & $post 0x201 500 200 1; foreach ($i in 1..10) { & $post 0x200 (500 + $i*5) (200 + $i*10) 1 }; & $post 0x202 550 300
        Start-Sleep -Milliseconds 300
        $n = & $selected
        foreach ($i in 1..10) { & $post 0x200 (550 + $i*5) (300 + $i*20) }
        Start-Sleep -Milliseconds 300
        $after = & $selected
        Add-Result 'dragging selects, and the selection stays after release' "$n selected, then $after after more movement" ($n -gt 0 -and $after -eq $n)
    } finally { $null = Close-App $s }
}

# --- smallest window ------------------------------------------------------------------------------
function Test-MinSize {
    Wait-Turn
    $folder = New-SmallFolder
    $s = Start-App -Profile (New-Profile) -Arguments @($folder, "$folder\readme.txt", "$folder\src\main.blood")
    try {
        Start-Sleep -Seconds 1
        [void][StabilityNative]::SetWindowPos($s.Hwnd, [IntPtr]::Zero, 60, 60, 50, 50, 0x14)
        Start-Sleep -Milliseconds 800
        $i = Get-AortaWindowInfo -Session $s
        $null = Save-Shot $s 'minsize'
        $boxes = @(Get-AortaTree -Session $s | Where-Object { $_.Name -and -not $_.IsOffscreen -and $_.Rect.Width -gt 0 -and $_.ControlType -match '^(Text|Button|Edit|TabItem|MenuItem)$' })
        $boxes | Select-Object ControlType, Name, Rect | ConvertTo-Json -Depth 3 | Set-Content -Encoding utf8 (Join-Path $Out 'minsize-nodes.json')
        # Text drawn over other text: two labels whose boxes intersect without one containing the other.
        $texts = @($boxes | Where-Object ControlType -eq 'Text')
        $over = @()
        for ($x = 0; $x -lt $texts.Count; $x++) {
            for ($y = $x + 1; $y -lt $texts.Count; $y++) {
                $p = $texts[$x].Rect; $q = $texts[$y].Rect
                $ix = [Math]::Min($p.X + $p.Width, $q.X + $q.Width) - [Math]::Max($p.X, $q.X)
                $iy = [Math]::Min($p.Y + $p.Height, $q.Y + $q.Height) - [Math]::Max($p.Y, $q.Y)
                if ($ix -gt 1 -and $iy -gt 1) { $over += "[$($texts[$x].Name)]/[$($texts[$y].Name)]" }
            }
        }
        Add-Result 'smallest window: size clamped, no overlapping text boxes' ("client {0}x{1}, {2} labels, {3} overlaps {4}" -f $i.ClientWidth, $i.ClientHeight, $texts.Count, $over.Count, ($over -join ' ')) ($i.ClientWidth -ge 400 -and $i.ClientHeight -ge 200 -and $over.Count -eq 0)
    } finally { $null = Close-App $s }
}

# --- full screen ----------------------------------------------------------------------------------
function Test-FullScreen {
    Wait-Turn
    $folder = New-SmallFolder
    $s = Start-App -Profile (New-Profile) -Arguments @($folder, "$folder\readme.txt")
    try {
        Start-Sleep -Seconds 1
        $before = New-Object StabilityNative+RECT; [void][StabilityNative]::GetWindowRect($s.Hwnd, [ref]$before)
        Send-AortaKey -Session $s -Key F11 -SettleMs 900
        $r = New-Object StabilityNative+RECT; [void][StabilityNative]::GetWindowRect($s.Hwnd, [ref]$r)
        $m = [System.Windows.Forms.Screen]::FromHandle($s.Hwnd).Bounds
        $caption = ([StabilityNative]::GetWindowLongPtrW($s.Hwnd, -16).ToInt64() -band 0x00C00000) -eq 0x00C00000
        $null = Save-Shot $s 'fullscreen'
        $full = $r.L -eq $m.Left -and $r.T -eq $m.Top -and $r.R -eq $m.Right -and $r.B -eq $m.Bottom
        # The custom title bar draws its own buttons, so the native caption flag is not enough.
        $drawn = @(Get-AortaTree -Session $s | Where-Object { $_.Name -match '^(Minimize|Maximize|Close Window)$' }).Count
        Add-Result 'full screen hides the title bar window buttons' "$drawn buttons shown" ($drawn -eq 0)
        Add-Result 'F11 full screen covers the display, no native caption' ("{0}x{1} on {2}x{3}, caption={4}" -f ($r.R-$r.L), ($r.B-$r.T), $m.Width, $m.Height, $caption) ($full -and -not $caption)
        Send-AortaKey -Session $s -Key F11 -SettleMs 900
        $a = New-Object StabilityNative+RECT; [void][StabilityNative]::GetWindowRect($s.Hwnd, [ref]$a)
        $caption = ([StabilityNative]::GetWindowLongPtrW($s.Hwnd, -16).ToInt64() -band 0x00C00000) -eq 0x00C00000
        Add-Result 'F11 again restores the window' ("{0}x{1}, caption={2}" -f ($a.R-$a.L), ($a.B-$a.T), $caption) ($caption -and ($a.R-$a.L) -eq ($before.R-$before.L) -and ($a.B-$a.T) -eq ($before.B-$before.T))
        $drawn = @(Get-AortaTree -Session $s | Where-Object { $_.Name -match '^(Minimize|Maximize|Close Window)$' }).Count
        Add-Result 'leaving full screen brings the window buttons back' "$drawn buttons shown" ($drawn -eq 3)
        # The terminal takes most keys; F11 must still be the app's.
        Send-AortaChord -Session $s -Key '0xC0' -Modifiers @('ctrl') -SettleMs 2000
        Send-AortaKey -Session $s -Key F11 -SettleMs 900
        [void][StabilityNative]::GetWindowRect($s.Hwnd, [ref]$r)
        Add-Result 'F11 with the terminal focused' ("{0}x{1}" -f ($r.R-$r.L), ($r.B-$r.T)) (($r.R-$r.L) -eq $m.Width -and ($r.B-$r.T) -eq $m.Height)
        Send-AortaKey -Session $s -Key F11 -SettleMs 900
    } finally { $null = Close-App $s }
}

# --- child processes ------------------------------------------------------------------------------
function New-FakeServer {
    $dir = Join-Path $work 'fake'
    if (Test-Path "$dir\aorta-lsp.exe") { return $dir }
    [void](New-Item -ItemType Directory -Path $dir)
    # A badly behaved server: never reads stdin, never exits, and starts a helper of its own.
    Add-Type -OutputType ConsoleApplication -OutputAssembly "$dir\aorta-lsp.exe" -TypeDefinition @'
using System; using System.Diagnostics; using System.Threading; using System.Reflection;
public static class Fake {
    public static void Main(string[] a) {
        if (a.Length == 0 || a[0] != "--child") {
            ProcessStartInfo p = new ProcessStartInfo(Assembly.GetExecutingAssembly().Location, "--child");
            p.UseShellExecute = false;
            Process.Start(p);
        }
        Thread.Sleep(600000);
    }
}
'@
    Copy-Item "$dir\aorta-lsp.exe" "$dir\fake-dap.exe"
    return $dir
}

function Test-Children {
    $fake = New-FakeServer
    foreach ($how in 'close', 'kill') {
        $ws = Join-Path $work "children-$how"
        [void](New-Item -ItemType Directory -Force -Path "$ws\.vscode")
        [IO.File]::WriteAllText("$ws\a.txt", "hello`n")
        [IO.File]::WriteAllText("$ws\.vscode\launch.json", '{"version":"0.2.0","configurations":[{"name":"Fake","type":"lldb-dap","request":"launch","program":"${workspaceFolder}/a.txt"}]}')
        Wait-Turn
        $s = Start-App -Profile (New-Profile) -Arguments @($ws, "$ws\a.txt") -Env @{ PATH = "$fake;$env:PATH"; AORTA_LLDB_DAP = "$fake\fake-dap.exe" }
        $kids = @()
        try {
            Start-Sleep -Seconds 1
            Send-AortaChord -Session $s -Key '0xC0' -Modifiers @('ctrl') -SettleMs 2500
            Send-AortaText -Session $s -Text 'ping -t 127.0.0.1'
            Send-AortaKey -Session $s -Key Enter -SettleMs 1500
            $null = Save-Shot $s "terminal-$how"
            Send-AortaChord -Session $s -Key '0xC0' -Modifiers @('ctrl') -SettleMs 500
            Invoke-PaletteCommand $s 'LSP: Start Server'
            Start-Sleep -Seconds 1
            Send-AortaKey -Session $s -Key F5 -SettleMs 2500
            $null = Save-Shot $s "children-$how"
            $kids = @(Get-Descendants $s.Pid)
            $names = @($kids | ForEach-Object Name)
            $have = ($names -contains 'aorta-lsp.exe') -and ($names -contains 'fake-dap.exe') -and ($names -match 'ping')
            $hosts = @($kids | Where-Object Name -match 'WindowsTerminal|OpenConsole')
            if ($how -eq 'close') {
                $c = Close-App $s 10000
                $note = "exit $($c.Code), clean=$($c.Clean)"
            } else {
                $s.Process.Kill(); [void]$s.Process.WaitForExit(3000); $note = 'killed'
            }
            Start-Sleep -Seconds 4
            $left = @($kids | Where-Object { $p = Get-Process -Id $_.ProcessId -ErrorAction SilentlyContinue; $p -and ($p.ProcessName + '.exe') -eq $_.Name })
            Add-Result "no child left after $how (terminal, language server, debugger)" ("started {0} [{1}]; left {2} [{3}]; {4}" -f $kids.Count, (($names | Group-Object | ForEach-Object { "$($_.Count) $($_.Name)" }) -join ', '), $left.Count, (($left | ForEach-Object Name) -join ', '), $note) ($have -and $left.Count -eq 0)
            foreach ($l in $left) { Stop-Process -Id $l.ProcessId -Force -ErrorAction SilentlyContinue }
        } finally { if (-not $s.Process.HasExited) { $s.Process.Kill() } }
    }
}

# --- memory ---------------------------------------------------------------------------------------
function Test-Memory {
    Wait-Turn
    $ws = Join-Path $work 'memory'
    [void](New-Item -ItemType Directory -Path $ws)
    foreach ($i in 1..30) { [IO.File]::WriteAllText("$ws\file$i.txt", (("line of file $i with some words in it`n") * 3000)) }
    $s = Start-App -Profile (New-Profile) -Arguments @($ws, "$ws\file1.txt")
    try {
        Start-Sleep -Seconds 2
        $samples = New-Object System.Collections.Generic.List[object]
        $sw = [Diagnostics.Stopwatch]::StartNew(); $next = 0; $loop = 0
        while ($sw.Elapsed.TotalMinutes -lt $MemoryMinutes -and -not $s.Process.HasExited) {
            if ($sw.Elapsed.TotalSeconds -ge $next) {
                $s.Process.Refresh()
                $samples.Add([pscustomobject]@{ sec = [int]$sw.Elapsed.TotalSeconds; private = [math]::Round($s.Process.PrivateMemorySize64/1MB,1); ws = [math]::Round($s.Process.WorkingSet64/1MB,1); handles = $s.Process.HandleCount })
                $next += 30
            }
            $loop++
            Send-AortaChord -Session $s -Key 'p' -Modifiers @('ctrl')
            Send-AortaText -Session $s -Text "file$(($loop % 30) + 1).txt"
            Start-Sleep -Milliseconds 200
            Send-AortaKey -Session $s -Key Enter
            Send-AortaText -Session $s -Text 'typed words '
            foreach ($k in 1..5) { Send-AortaKey -Session $s -Key PageDown -SettleMs 20 }
            Send-AortaChord -Session $s -Key 'z' -Modifiers @('ctrl')
            Send-AortaChord -Session $s -Key 'f' -Modifiers @('ctrl')
            Send-AortaText -Session $s -Text 'words'
            Send-AortaKey -Session $s -Key Escape
            if ($loop % 5 -eq 0) {
                Send-AortaChord -Session $s -Key '0xC0' -Modifiers @('ctrl') -SettleMs 300
                Send-AortaText -Session $s -Text 'dir'; Send-AortaKey -Session $s -Key Enter -SettleMs 300
                Send-AortaChord -Session $s -Key '0xC0' -Modifiers @('ctrl') -SettleMs 200
            }
        }
        # An exit during the loop is the finding: say when and with what code, not a later error.
        if ($s.Process.HasExited) { throw ("the app exited after {0:n0} s and {1} rounds, exit code {2}; samples: {3}" -f $sw.Elapsed.TotalSeconds, $loop, $s.Process.ExitCode, ($samples | ConvertTo-Json -Compress)) }
        $s.Process.Refresh()
        $samples.Add([pscustomobject]@{ sec = [int]$sw.Elapsed.TotalSeconds; private = [math]::Round($s.Process.PrivateMemorySize64/1MB,1); ws = [math]::Round($s.Process.WorkingSet64/1MB,1); handles = $s.Process.HandleCount })
        $samples | ConvertTo-Json | Set-Content -Encoding utf8 (Join-Path $Out 'memory.json')
        $null = Save-Shot $s 'memory-end'
        $mid = $samples | Where-Object { $_.sec -ge ($MemoryMinutes * 30) } | Select-Object -First 1
        $end = $samples[$samples.Count - 1]
        Add-Result "memory after $MemoryMinutes min of scripted use ($loop rounds)" ("private {0} -> {1} -> {2} MB, working set {3} MB, handles {4} -> {5}" -f $samples[0].private, $mid.private, $end.private, $end.ws, $samples[0].handles, $end.handles) (-not $s.Process.HasExited -and $end.private -lt 500 -and $end.private -lt ($mid.private * 1.25 + 10))
    } finally { if (-not $s.Process.HasExited) { $s.Process.Kill(); [void]$s.Process.WaitForExit(3000) } }
}

try {
    $map = @{ console='Test-Console'; starts='Test-Starts'; folders='Test-Folders'; damaged='Test-Damaged'; cpu='Test-Cpu'; repaint='Test-Repaint'; pointer='Test-Pointer'; minsize='Test-MinSize'; fullscreen='Test-FullScreen'; children='Test-Children'; memory='Test-Memory' }
    foreach ($t in $Test) {
        Write-Host "== $t"
        try { & $map[$t] } catch { $gone = @($launched | Where-Object { $_.HasExited } | ForEach-Object { "pid $($_.Id) exit $($_.ExitCode)" }) | Select-Object -Last 1; Add-Result "$t (script error)" "$($_.Exception.Message) @ line $($_.InvocationInfo.ScriptLineNumber) [$gone]" $false }
        finally { foreach ($p in $launched) { if (-not $p.HasExited) { $p.Kill(); [void]$p.WaitForExit(3000) } } }
    }
} finally {
    $results | ConvertTo-Json | Set-Content -Encoding utf8 (Join-Path $Out ("results-{0}.json" -f ($Test -join '-')))
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
    [void](Exit-AortaUiRunLock)
}
if (@($results | Where-Object Result -eq 'FAIL').Count) { exit 1 }
exit 0
