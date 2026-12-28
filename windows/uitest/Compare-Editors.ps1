#requires -Version 5.1
<#
Compare-Editors.ps1 - the same measurements for Aorta, VS Code and RSCode, as installed on this PC.

    powershell -NoProfile -ExecutionPolicy Bypass -File windows\Build-Release.ps1
    powershell -NoProfile -ExecutionPolicy Bypass -File windows\uitest\Compare-Editors.ps1 -Trial   # does the script work?
    powershell -NoProfile -ExecutionPolicy Bypass -File windows\uitest\Compare-Editors.ps1          # the real run

The installed editors are never changed: each gets temporary user-data, extension and shared-data
folders and a temporary USERPROFILE / HOME / APPDATA / LOCALAPPDATA / TEMP, updates are off, and only
processes this script started are stopped. Aorta gets AORTA_DATA_DIR in the same temporary tree.

Method, identical for the three:
  - Each editor is primed once (first start of a fresh profile), then every run starts from a copy of
    that primed profile. The order rotates each run. Starts are warm: flushing the file cache needs admin.
  - window: process start to its first visible window. usable: process start to the last visible change
    before the window has been still for 2 s (the window is moved to 1600x1000 as soon as it appears).
  - memory (private working set of the whole process tree) after 30 s idle, then CPU over 60 s.
  - key and wheel latency: real input (SendInput) until the pixels change, read from the screen. One
    screen read takes a few ms (reported as captureMs), which is the resolution of these numbers.
  - 20 MB open: Ctrl+P, type the name, Enter, until the window stops changing.

UNTESTED (2026-12-24): parses, but no part of it has run. The one attempted trial stopped at the idle check
because the PC was in use. Priming, window detection, isolation of the three editors, every measurement and
the summary still need a -Trial run before any number from it is trusted.

It moves the mouse and types with real input, so nobody may use the PC while it runs. It refuses to
start if there was input in the last -MinUserIdleSeconds, and stops if another window takes focus.

Opt-in: likewise needs AORTA_UI_SMOKE_OPT_IN=1 (see SMOKE-TESTS.md) before it touches any app.
#>
[CmdletBinding()]
param(
    [string]$Aorta,
    [string]$VSCode = (Join-Path $env:LOCALAPPDATA 'Programs\Microsoft VS Code\Code.exe'),
    [string]$RSCode = (Join-Path $env:LOCALAPPDATA 'Programs\RSCode\rscode.exe'),
    [string[]]$Apps = @('Aorta', 'VSCode', 'RSCode'),
    [int]$Runs = 10,
    [int]$Keys = 30,
    [int]$Notches = 30,
    [int]$SettleSeconds = 30,
    [int]$CpuSeconds = 60,
    [int]$MinUserIdleSeconds = 120,
    [string]$Out,
    [switch]$Trial
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Guard-DesktopUiSmoke.ps1')
Assert-AortaUiSmokeOptIn
if ($Trial) {
    # One short pass to show that every measurement works. Its numbers are not results.
    $Runs = 1; $Keys = 5; $Notches = 5; $SettleSeconds = 5; $CpuSeconds = 5
} elseif ($Runs -lt 10 -or $Keys -lt 30) { throw 'A real comparison needs at least 10 runs and 30 keys.' }
$root = Split-Path (Split-Path $PSScriptRoot)
if (-not $Aorta) { $Aorta = Join-Path $root 'dist\windows-x64\Aorta.exe' }
if (-not $Out) { $Out = Join-Path $root ('.blood\compare\' + (Get-Date -Format 'yyyyMMdd-HHmmss')) }
$exe = @{ Aorta = $Aorta; VSCode = $VSCode; RSCode = $RSCode }
foreach ($a in $Apps) { if (-not (Test-Path -LiteralPath $exe[$a])) { throw "$a not found at $($exe[$a])" } }

Add-Type -ReferencedAssemblies System.Drawing -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;

public static class Cmp {
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
    [StructLayout(LayoutKind.Sequential)] struct LASTINPUT { public uint Size, Time; }
    [StructLayout(LayoutKind.Sequential)] struct INPUT { public uint Type; public INPUTUNION U; }
    [StructLayout(LayoutKind.Explicit)] struct INPUTUNION { [FieldOffset(0)] public MOUSEINPUT M; [FieldOffset(0)] public KEYBDINPUT K; }
    [StructLayout(LayoutKind.Sequential)] struct MOUSEINPUT { public int X, Y; public int Data; public uint Flags, Time; public IntPtr Extra; }
    [StructLayout(LayoutKind.Sequential)] struct KEYBDINPUT { public ushort Vk, Scan; public uint Flags, Time; public IntPtr Extra; }
    delegate bool EnumProc(IntPtr h, IntPtr p);
    [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc f, IntPtr p);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h, out RECT r);
    [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int w, int height, uint flags);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
    [DllImport("user32.dll")] public static extern bool GetCursorPos(out Point p);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll")] static extern bool GetLastInputInfo(ref LASTINPUT i);
    [DllImport("user32.dll", SetLastError = true)] static extern uint SendInput(uint n, INPUT[] i, int size);
    [DllImport("user32.dll")] static extern bool SetProcessDpiAwarenessContext(IntPtr c);

    public static void DpiAware() { SetProcessDpiAwarenessContext(new IntPtr(-4)); }
    public static double IdleSeconds() {
        var i = new LASTINPUT(); i.Size = (uint)Marshal.SizeOf(typeof(LASTINPUT)); GetLastInputInfo(ref i);
        return unchecked((uint)Environment.TickCount - i.Time) / 1000.0;
    }
    public static string Title(IntPtr h) { var s = new StringBuilder(512); GetWindowText(h, s, 512); return s.ToString(); }

    // The largest visible top-level window owned by one of the processes.
    public static IntPtr MainWindow(int[] pids) {
        var set = new HashSet<uint>(); foreach (var p in pids) set.Add((uint)p);
        IntPtr best = IntPtr.Zero; long area = 200 * 200;
        EnumWindows((h, l) => {
            uint pid; GetWindowThreadProcessId(h, out pid);
            RECT r;
            if (set.Contains(pid) && IsWindowVisible(h) && GetWindowRect(h, out r)) {
                long a = (long)(r.R - r.L) * (r.B - r.T);
                if (a > area) { area = a; best = h; }
            }
            return true;
        }, IntPtr.Zero);
        return best;
    }
    // Topmost while measured, so the screen pixels read back are this window's and nobody else's.
    public static void Place(IntPtr h, int x, int y, int w, int height) { SetWindowPos(h, new IntPtr(-1), x, y, w, height, 0x0040); SetForegroundWindow(h); }
    public static int[] Rect(IntPtr h) { RECT r; GetWindowRect(h, out r); return new[] { r.L, r.T, r.R - r.L, r.B - r.T }; }

    static void Send(INPUT i) {
        if (SendInput(1, new[] { i }, Marshal.SizeOf(typeof(INPUT))) != 1) throw new InvalidOperationException("SendInput failed (locked screen or elevated window?)");
    }
    public static void Key(ushort vk, bool up) {
        var i = new INPUT { Type = 1 }; i.U.K.Vk = vk; i.U.K.Flags = up ? 2u : 0u;
        if (vk >= 0x21 && vk <= 0x2E) i.U.K.Flags |= 1u; // Home, End and arrows are extended keys
        Send(i);
    }
    public static void Char(char c) {
        var i = new INPUT { Type = 1 }; i.U.K.Scan = c; i.U.K.Flags = 4u; Send(i);
        i.U.K.Flags = 6u; Send(i);
    }
    public static void Mouse(uint flags, int data) { var i = new INPUT { Type = 0 }; i.U.M.Flags = flags; i.U.M.Data = data; Send(i); }

    public static int[] Grab(int x, int y, int w, int h) {
        using (var bmp = new Bitmap(w, h, PixelFormat.Format32bppRgb)) {
            using (var g = Graphics.FromImage(bmp)) g.CopyFromScreen(x, y, 0, 0, new Size(w, h));
            var d = bmp.LockBits(new Rectangle(0, 0, w, h), ImageLockMode.ReadOnly, PixelFormat.Format32bppRgb);
            var px = new int[w * h]; Marshal.Copy(d.Scan0, px, 0, px.Length); bmp.UnlockBits(d);
            return px;
        }
    }
    public static int Changed(int[] a, int[] b) { int n = 0; for (int i = 0; i < a.Length; i++) if (a[i] != b[i]) n++; return n; }
    public static int Colours(int[] a) { var s = new HashSet<int>(); for (int i = 0; i < a.Length; i += 7) { s.Add(a[i]); if (s.Count > 64) break; } return s.Count; }
    // Bounding box {x, y, w, h} of the changed pixels inside the given part of a w-wide image.
    public static int[] ChangedBox(int[] a, int[] b, int w, int x0, int y0, int x1, int y1) {
        int l = int.MaxValue, t = int.MaxValue, r = -1, bt = -1;
        for (int y = y0; y < y1; y++) for (int x = x0; x < x1; x++) if (a[y * w + x] != b[y * w + x]) {
            if (x < l) l = x; if (x > r) r = x; if (y < t) t = y; if (y > bt) bt = y;
        }
        return r < 0 ? null : new[] { l, t, r - l + 1, bt - t + 1 };
    }
    // ms from the clock's start to the first change of more than `pixels`, or -1.
    public static double FirstChange(int[] rect, int[] before, int pixels, Stopwatch clock, int timeoutMs) {
        while (clock.ElapsedMilliseconds < timeoutMs)
            if (Changed(before, Grab(rect[0], rect[1], rect[2], rect[3])) > pixels) return clock.Elapsed.TotalMilliseconds;
        return -1;
    }
    // ms from the clock's start to the last change before the area stayed still for quietMs, or -1.
    public static double LastChange(int[] rect, int pixels, Stopwatch clock, int quietMs, int timeoutMs) {
        var prev = Grab(rect[0], rect[1], rect[2], rect[3]);
        double last = clock.Elapsed.TotalMilliseconds;
        while (clock.ElapsedMilliseconds < timeoutMs) {
            Thread.Sleep(15);
            var now = Grab(rect[0], rect[1], rect[2], rect[3]);
            if (Changed(prev, now) > pixels || Colours(now) < 8) { last = clock.Elapsed.TotalMilliseconds; prev = now; }
            else if (clock.Elapsed.TotalMilliseconds - last >= quietMs) return last;
        }
        return -1;
    }
}
'@
[Cmp]::DpiAware()
Add-Type -AssemblyName System.Windows.Forms

$idle = [Cmp]::IdleSeconds()
if ($idle -lt $MinUserIdleSeconds) { throw ("Somebody used the PC {0:n0} s ago. This needs {1} s without input (-MinUserIdleSeconds)." -f $idle, $MinUserIdleSeconds) }

$work = Join-Path ([IO.Path]::GetTempPath()) ('cmp-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Force $work, $Out | Out-Null
$utf8 = New-Object Text.UTF8Encoding($false)

# The files every editor opens. Line 1 is empty: that is where the typing goes.
$sample = Join-Path $work 'sample'
New-Item -ItemType Directory -Force $sample | Out-Null
foreach ($d in 1..8) {
    New-Item -ItemType Directory -Force "$sample\pkg$d" | Out-Null
    foreach ($f in 1..25) { [IO.File]::WriteAllText("$sample\pkg$d\file$f.go", "package pkg$d`n`nfunc F$f() int { return $f }`n", $utf8) }
}
$line = { param($i) "line $i the quick brown fox jumps over the lazy dog and keeps on running" }
[IO.File]::WriteAllText("$sample\small.txt", "`n" + ((1..40 | ForEach-Object { & $line $_ }) -join "`n") + "`n", $utf8)
$big = New-Object IO.StreamWriter("$sample\big20.txt", $false, $utf8)
$big.NewLine = "`n"; $big.WriteLine(); $i = 0; $bytes = 1
while ($bytes -lt 20MB) { $i++; $s = "line $i the quick brown fox jumps over the lazy dog and keeps on running"; $big.WriteLine($s); $bytes += $s.Length + 1 }
$big.Close()

function New-Profile([string]$app, [string]$dir) {
    foreach ($d in 'home', 'roaming', 'local', 'temp', 'data\User', 'extensions', 'shared', 'aorta') { New-Item -ItemType Directory -Force "$dir\$d" | Out-Null }
    if ($app -ne 'Aorta') {
        $settings = @{
            'update.mode' = 'none'; 'extensions.autoUpdate' = $false; 'extensions.autoCheckUpdates' = $false
            'telemetry.telemetryLevel' = 'off'; 'security.workspace.trust.enabled' = $false
            'workbench.startupEditor' = 'none'; 'workbench.secondarySideBar.defaultVisibility' = 'hidden'
            # Aorta's caret does not blink; a blinking one would look like a repaint.
            'editor.cursorBlinking' = 'solid'; 'editor.quickSuggestions' = @{ other = 'off'; comments = 'off'; strings = 'off' }
            'editor.wordBasedSuggestions' = 'off'; 'window.restoreWindows' = 'none'; 'files.hotExit' = 'off'
        }
        [IO.File]::WriteAllText("$dir\data\User\settings.json", ($settings | ConvertTo-Json -Depth 4), $utf8)
    }
}

function Start-Editor([string]$app, [string]$dir) {
    $p = New-Object Diagnostics.ProcessStartInfo
    $p.FileName = $exe[$app]; $p.UseShellExecute = $false; $p.WorkingDirectory = $dir
    $files = '"{0}" "{1}"' -f $sample, "$sample\small.txt"
    if ($app -eq 'Aorta') { $p.Arguments = $files }
    else {
        $p.Arguments = "--user-data-dir `"$dir\data`" --extensions-dir `"$dir\extensions`" --shared-data-dir `"$dir\shared`" --disable-updates --disable-workspace-trust --skip-welcome --skip-release-notes --new-window $files"
    }
    # Variables inherited from an editor or Electron terminal would attach the launch to it.
    foreach ($k in @($p.EnvironmentVariables.Keys)) { if ($k -match '^(VSCODE_|ELECTRON_)') { $p.EnvironmentVariables.Remove($k) } }
    $p.EnvironmentVariables['USERPROFILE'] = "$dir\home"
    $p.EnvironmentVariables['HOME'] = "$dir\home"
    $p.EnvironmentVariables['APPDATA'] = "$dir\roaming"
    $p.EnvironmentVariables['LOCALAPPDATA'] = "$dir\local"
    $p.EnvironmentVariables['TEMP'] = "$dir\temp"
    $p.EnvironmentVariables['TMP'] = "$dir\temp"
    $p.EnvironmentVariables['AORTA_DATA_DIR'] = "$dir\aorta"
    [Diagnostics.Process]::Start($p)
}

# Every process this script's launch created: children by parent id (not older than the parent, as
# Windows reuses ids) plus anything naming the temporary folder on its command line.
function Get-Tree([int]$rootPid, [datetime]$since) {
    $all = @(Get-CimInstance Win32_Process)
    $ids = @{}
    foreach ($p in $all) { if ($p.ProcessId -eq $rootPid -or ($p.CreationDate -ge $since -and "$($p.CommandLine)".Contains($work))) { $ids[[int]$p.ProcessId] = $p } }
    do {
        $more = $false
        foreach ($p in $all) {
            if (-not $ids.ContainsKey([int]$p.ProcessId) -and $ids.ContainsKey([int]$p.ParentProcessId) -and $p.CreationDate -ge $since) { $ids[[int]$p.ProcessId] = $p; $more = $true }
        }
    } while ($more)
    @($ids.Keys | Where-Object { $_ -ne $PID })
}
function Stop-Tree($proc, [datetime]$since) {
    foreach ($round in 1..3) {
        $ids = @(Get-Tree $proc.Id $since)
        foreach ($id in $ids) { Stop-Process -Id $id -Force -ErrorAction SilentlyContinue }
        Start-Sleep -Milliseconds 700
    }
}

function Assert-Ours($s) {
    $owner = [uint32]0
    [void][Cmp]::GetWindowThreadProcessId([Cmp]::GetForegroundWindow(), [ref]$owner)
    if ($s.Pids -notcontains [int]$owner) { throw "Another window has the focus; stopping so no input goes to it." }
}
function Send-Chord($s, [uint16[]]$vks) {
    Assert-Ours $s
    foreach ($v in $vks) { [Cmp]::Key($v, $false) }
    [array]::Reverse($vks)
    foreach ($v in $vks) { [Cmp]::Key($v, $true) }
    Start-Sleep -Milliseconds 120
}
function Get-Window($s) { $r = [Cmp]::Rect($s.Window); , [Cmp]::Grab($r[0], $r[1], $r[2], $r[3]) }

# The band of screen where typed characters appear, found by typing and seeing what changed.
function Find-CaretBand($s) {
    $r = [Cmp]::Rect($s.Window)
    Assert-Ours $s; [Cmp]::Char('m'); Start-Sleep -Milliseconds 800
    $before = Get-Window $s
    Assert-Ours $s; [Cmp]::Char('m'); Start-Sleep -Milliseconds 800
    $box = [Cmp]::ChangedBox($before, (Get-Window $s), $r[2], [int]($r[2] * 0.15), 80, [int]($r[2] * 0.82), $r[3] - 60)
    if (-not $box -or $box[3] -gt 60) { throw "Could not see where typing lands (changed box: $box)." }
    , [int[]]@(($r[0] + $box[0] - 4), ($r[1] + $box[1] - 2), ($Keys * 12 + 80), ($box[3] + 4))
}
function Measure-Keys($s) {
    Send-Chord $s 0x11, 0x24          # Ctrl+Home
    Send-Chord $s 0x23                # End
    $band = Find-CaretBand $s
    $random = New-Object Random 7
    foreach ($k in 1..$Keys) {
        Assert-Ours $s
        $before = [Cmp]::Grab($band[0], $band[1], $band[2], $band[3])
        $clock = [Diagnostics.Stopwatch]::StartNew()
        [Cmp]::Char('m')
        [Cmp]::FirstChange($band, $before, 8, $clock, 3000)
        Start-Sleep -Milliseconds (150 + $random.Next(60))
    }
}

$rows = New-Object System.Collections.Generic.List[object]
function Add-Row($run, $app, $metric, $value, $unit) {
    $rows.Add([pscustomobject]@{ run = $run; app = $app; metric = $metric; value = [math]::Round([double]$value, 2); unit = $unit })
}

function Invoke-Run([int]$run, [string]$app, [string]$template) {
    $dir = Join-Path $work "run-$app-$run"
    Copy-Item -LiteralPath $template -Destination $dir -Recurse
    Add-Row $run $app 'pcCpuBefore' (Get-CimInstance Win32_Processor | Measure-Object LoadPercentage -Average).Average '%'
    Add-Row $run $app 'pcFreeMemory' ((Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory / 1MB) 'GB'
    Add-Row $run $app 'compilersRunning' @(Get-Process blood, clang, lld-link -ErrorAction SilentlyContinue).Count 'processes'
    $since = (Get-Date).AddSeconds(-1)
    $proc = $null
    try {
        $clock = [Diagnostics.Stopwatch]::StartNew()
        $proc = Start-Editor $app $dir
        $s = [pscustomobject]@{ Window = [IntPtr]::Zero; Pids = @($proc.Id) }
        $scan = 0
        while ($clock.ElapsedMilliseconds -lt 60000 -and $s.Window -eq [IntPtr]::Zero) {
            $s.Window = [Cmp]::MainWindow($s.Pids)
            # A launcher may hand over to a child that owns the window; asking WMI is slow, so rarely.
            if ($s.Window -eq [IntPtr]::Zero -and ++$scan % 40 -eq 0) { $s.Pids = @(Get-Tree $proc.Id $since) }
            Start-Sleep -Milliseconds 5
        }
        if ($s.Window -eq [IntPtr]::Zero) { throw 'No window within 60 s.' }
        Add-Row $run $app 'window' $clock.Elapsed.TotalMilliseconds 'ms'
        $screen = [Windows.Forms.Screen]::PrimaryScreen.WorkingArea
        [Cmp]::Place($s.Window, $screen.X + 40, $screen.Y + 20, 1600, 1000)
        $r = [Cmp]::Rect($s.Window)
        Add-Row $run $app 'usable' ([Cmp]::LastChange($r, 400, $clock, 2000, 60000)) 'ms'
        $t = [Diagnostics.Stopwatch]::StartNew(); [void](Get-Window $s); Add-Row $run $app 'captureMs' $t.Elapsed.TotalMilliseconds 'ms'

        Start-Sleep -Seconds $SettleSeconds
        $s.Pids = @(Get-Tree $proc.Id $since)
        $private = (Get-CimInstance Win32_PerfRawData_PerfProc_Process | Where-Object { $s.Pids -contains [int]$_.IDProcess } | Measure-Object WorkingSetPrivate -Sum).Sum
        Add-Row $run $app 'memory' ($private / 1MB) 'MB private working set'
        Add-Row $run $app 'processes' $s.Pids.Count 'processes'
        $cpu = { $sum = 0.0; foreach ($id in $s.Pids) { $p = Get-Process -Id $id -ErrorAction SilentlyContinue; if ($p) { $sum += $p.TotalProcessorTime.TotalMilliseconds } }; $sum }
        $c0 = & $cpu; $t = [Diagnostics.Stopwatch]::StartNew()
        Start-Sleep -Seconds $CpuSeconds
        Add-Row $run $app 'idleCpu' (((& $cpu) - $c0) * 100.0 / $t.Elapsed.TotalMilliseconds) '% of one core'

        # Click into the editor: this also gives our window the keyboard.
        [Cmp]::Place($s.Window, $r[0], $r[1], $r[2], $r[3])
        [void][Cmp]::SetCursorPos($r[0] + [int]($r[2] * 0.6), $r[1] + [int]($r[3] * 0.4))
        [Cmp]::Mouse(2, 0); [Cmp]::Mouse(4, 0); Start-Sleep -Milliseconds 500
        foreach ($ms in Measure-Keys $s) { Add-Row $run $app 'keySmall' $ms 'ms' }

        Send-Chord $s 0x11, 0x50      # Ctrl+P
        Start-Sleep -Milliseconds 600
        foreach ($c in 'big20'.ToCharArray()) { Assert-Ours $s; [Cmp]::Char($c); Start-Sleep -Milliseconds 60 }
        Start-Sleep -Seconds 2
        Assert-Ours $s
        $clock = [Diagnostics.Stopwatch]::StartNew()
        [Cmp]::Key(13, $false); [Cmp]::Key(13, $true)
        $opened = [Cmp]::LastChange($r, 400, $clock, 2000, 90000)
        if ([Cmp]::Title($s.Window) -notmatch 'big20') { throw "The 20 MB file did not open (title: $([Cmp]::Title($s.Window)))." }
        Add-Row $run $app 'open20MB' $opened 'ms'
        foreach ($ms in Measure-Keys $s) { Add-Row $run $app 'keyBig' $ms 'ms' }

        [void][Cmp]::SetCursorPos($r[0] + [int]($r[2] * 0.6), $r[1] + [int]($r[3] * 0.4))
        $area = [int[]]@(($r[0] + [int]($r[2] * 0.25)), ($r[1] + [int]($r[3] * 0.2)), 500, 300)
        Start-Sleep -Seconds 1
        foreach ($n in 1..$Notches) {
            Assert-Ours $s
            $before = [Cmp]::Grab($area[0], $area[1], $area[2], $area[3])
            $clock = [Diagnostics.Stopwatch]::StartNew()
            [Cmp]::Mouse(0x800, -120)
            Add-Row $run $app 'wheel' ([Cmp]::FirstChange($area, $before, 200, $clock, 3000)) 'ms'
            Start-Sleep -Milliseconds 300
        }
    } finally {
        if ($proc) { Stop-Tree $proc $since }
        Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Get-Percentile([double[]]$sorted, [double]$p) { $sorted[[math]::Max(0, [math]::Ceiling($p * $sorted.Count) - 1)] }

. (Join-Path $PSScriptRoot 'AortaUiDriver.ps1')
$cursor = New-Object Drawing.Point
[void][Cmp]::GetCursorPos([ref]$cursor)
$failures = New-Object System.Collections.Generic.List[string]
[void](Enter-AortaUiRunLock)
try {
    foreach ($a in $Apps) {
        $template = Join-Path $work "primed-$a"
        New-Profile $a $template
        Write-Host "priming $a"
        $since = (Get-Date).AddSeconds(-1)
        $proc = Start-Editor $a $template
        try {
            Start-Sleep -Seconds 20
            # Close normally, so the profile is left as after a first use.
            $h = [Cmp]::MainWindow(@(Get-Tree $proc.Id $since))
            if ($h -ne [IntPtr]::Zero) { [void][Cmp]::PostMessage($h, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero); Start-Sleep -Seconds 4 }
        } finally { Stop-Tree $proc $since }
    }
    foreach ($run in 1..$Runs) {
        foreach ($i in 0..($Apps.Count - 1)) {
            $a = $Apps[($i + $run - 1) % $Apps.Count]
            Write-Host "run $run/$Runs $a"
            try { Invoke-Run $run $a (Join-Path $work "primed-$a") }
            catch {
                $failures.Add("run $run $a : $($_.Exception.Message)")
                Write-Warning $failures[$failures.Count - 1]
                if ($_.Exception.Message -match 'Another window has the focus') { throw }
            }
        }
    }
} finally {
    [void](Exit-AortaUiRunLock)
    [void][Cmp]::SetCursorPos($cursor.X, $cursor.Y)
    $rows | Export-Csv -NoTypeInformation -Encoding UTF8 -Path (Join-Path $Out 'samples.csv')

    $md = New-Object System.Collections.Generic.List[string]
    if ($Trial) { $md.Add('# TRIAL RUN: shows that the script works. These are NOT results.') } else { $md.Add('# Editor comparison') }
    $md.Add('')
    $md.Add("$(Get-Date -Format s), warm starts, window 1600x1000, $Runs run(s), $Keys keys, $Notches wheel notches, idle $SettleSeconds s, CPU $CpuSeconds s.")
    $md.Add("$((Get-CimInstance Win32_Processor | Select-Object -First 1).Name), $([math]::Round((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory / 1GB)) GB, $((Get-CimInstance Win32_VideoController | ForEach-Object Name) -join ' + ')")
    $md.Add('')
    $md.Add('| app | version | size on disk |')
    $md.Add('|---|---|---|')
    foreach ($a in $Apps) {
        $files = if ($a -eq 'Aorta') {
            # What the release ships: the program and its two fonts.
            @(Get-Item -LiteralPath $exe[$a]) + @(Get-ChildItem (Split-Path $exe[$a]) -Filter *.ttf)
        } else { Get-ChildItem (Split-Path $exe[$a]) -Recurse -File -Force }
        $md.Add(('| {0} | {1} | {2:n1} MB |' -f $a, (Get-Item -LiteralPath $exe[$a]).VersionInfo.ProductVersion, (($files | Measure-Object Length -Sum).Sum / 1MB)))
    }
    $md.Add('')
    $md.Add('| metric | app | samples | median | p95 | unit |')
    $md.Add('|---|---|---|---|---|---|')
    foreach ($group in $rows | Group-Object metric) {
        foreach ($a in $Apps) {
            $mine = @($group.Group | Where-Object { $_.app -eq $a })
            if (-not $mine) { continue }
            # -1 means the change never showed: counted, never averaged in.
            $values = @($mine | Where-Object { $_.value -ge 0 } | ForEach-Object { [double]$_.value } | Sort-Object)
            $missed = $mine.Count - $values.Count
            $count = if ($missed) { "$($values.Count) ($missed timed out)" } else { "$($values.Count)" }
            if ($values) { $md.Add("| $($group.Name) | $a | $count | $(Get-Percentile $values 0.5) | $(Get-Percentile $values 0.95) | $($mine[0].unit) |") }
            else { $md.Add("| $($group.Name) | $a | $count | - | - | $($mine[0].unit) |") }
        }
    }
    if ($failures.Count) { $md.Add(''); $md.Add('## Failed'); foreach ($f in $failures) { $md.Add("- $f") } }
    [IO.File]::WriteAllLines((Join-Path $Out 'summary.md'), $md, $utf8)
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
    Write-Host "written: $Out"
}
if ($failures.Count) { exit 1 }
