#requires -Version 5.1
<#
bench.ps1 - reproducible Windows benchmark harness: Aorta vs VS Code vs RS Code.

Measures the same workloads, from outside the processes, with isolated disposable profiles:
  footprint        installer / portable ZIP / executable and installed-folder sizes
  launch-cold      empty window, fresh profile every run: window, CPU-settled ready, peak/settled memory, quit
  launch-warm      empty window, copy of a primed profile every run (same metrics)
  file-open-5mb    launch with a 5 MiB text file: window, title names the file, CPU-settled ready, memory, quit
  file-open-20mb   launch with a 20 MiB text file (same metrics)
  workspace        launch on a generated workspace folder (default: 30 x 30 files in a git repo), RSCode-aligned:
                   window_s, ready_s (CPU quiet), cpu_s until ready, peak/working-set + private bytes every 250 ms,
                   idle CPU from IdleFromSeconds to IdleFromSeconds+IdleSeconds (default 60-90 s), memory at the end of
                   the idle window, and quit time (WM_CLOSE until every process of the tree is gone).

Method (mirrors upstream/rscode/port/tools/perf/bench where Windows allows):
  window   launch -> first visible, captioned top-level window of the launched process, at least 400 x 250 px.
  ready    launch -> start of the first 2 s after the window made of four consecutive 0.5 s samples in which the
           process tree used less than 0.05 s of CPU (10% of one core). CPU until ready is the tree's CPU time at
           the start of that first quiet sample.
  idle CPU tree CPU delta over the idle window, as % of one core.
  memory   the launched process and every descendant (including bun.exe / conhost.exe for RSCode and the built-in
           VS Code helper processes), sampled every 250 ms from launch to the end of the settle/idle window:
           peak of the tree sum of working set and of private bytes, sum of each process's peak working set
           (kernel lifetime peak) and sampled peak private bytes, and the tree sums at the end of the window.
  quit     PostMessage(WM_CLOSE) to the main window -> every process of the tree gone (30 s timeout, then killed).

Every launch gets its own user-data / extensions / shared-data directories, AORTA_DATA_DIR, and temporary
USERPROFILE / HOME / APPDATA / LOCALAPPDATA / TEMP / TMP. Updates, telemetry, welcome and workspace trust prompts
are disabled for the Electron-family editors (same flags/settings as RSCode's benchmark, plus update/telemetry off).
Aorta has no trust CLI flag, so its disposable AORTA_DATA_DIR is seeded with trust.json for the fixture folder,
exactly as windows/uitest/Smoke-Explorer.ps1 does. Only processes this script started are stopped.

Examples:
  powershell -NoProfile -ExecutionPolicy Bypass -File bench\bench.ps1
  powershell -NoProfile -ExecutionPolicy Bypass -File bench\bench.ps1 -Iterations 3 -OutDir $env:TEMP\bench-out
  powershell -NoProfile -ExecutionPolicy Bypass -File bench\bench.ps1 -Aorta path\to\Aorta.exe -Scenarios launch-warm,file-open-20mb
#>
[CmdletBinding()]
param(
    [string[]]$Apps = @('Aorta', 'VSCode', 'RSCode'),
    [string]$Aorta = '',
    [string]$VSCode = '',
    [string]$RSCode = '',
    [int]$Iterations = 5,
    [string[]]$Scenarios = @('launch-cold', 'launch-warm', 'file-open-5mb', 'file-open-20mb', 'workspace'),
    [int]$SettleSeconds = 15,
    [int]$FileSettleSeconds = 3,
    [int]$WarmupHoldSeconds = 4,
    [int]$IdleFromSeconds = 60,
    [int]$IdleSeconds = 30,
    [int]$WorkspacePackages = 30,
    [int]$WorkspaceFiles = 30,
    [switch]$NoWorkspaceGit,
    [int]$WindowTimeoutSeconds = 60,
    [int]$ReadyTimeoutSeconds = 180,
    [int]$QuitTimeoutSeconds = 30,
    [string]$OutDir = '',
    [switch]$KeepWork,
    [switch]$NoRawCsv
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

# powershell.exe -File passes "a,b" as one string, so accept both comma-separated and array arguments.
$Apps = @($Apps | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
$Scenarios = @($Scenarios | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
$knownScenarios = @('launch-cold', 'launch-warm', 'file-open-5mb', 'file-open-20mb', 'workspace')
foreach ($s in $Scenarios) { if ($knownScenarios -notcontains $s) { throw "Unknown scenario '$s'. Known: $($knownScenarios -join ', ')" } }
if ($Scenarios.Count -eq 0) { throw 'No scenarios selected.' }

if (-not $OutDir) { $OutDir = $PSScriptRoot }
$repoRoot = Split-Path -Parent $PSScriptRoot
if (-not $Aorta) { $Aorta = Join-Path $repoRoot 'dist\windows-x64\Aorta.exe' }
if (-not $VSCode) { $VSCode = Join-Path $env:LOCALAPPDATA 'Programs\Microsoft VS Code\Code.exe' }
if (-not $RSCode) { $RSCode = Join-Path $env:LOCALAPPDATA 'Programs\RSCode\rscode.exe' }
$exe = @{ Aorta = $Aorta; VSCode = $VSCode; RSCode = $RSCode }
foreach ($a in $Apps) {
    if (-not $exe.ContainsKey($a)) { throw "Unknown app '$a'. Known: $($exe.Keys -join ', ')" }
    if (-not (Test-Path -LiteralPath $exe[$a] -PathType Leaf)) { throw "$a executable not found: $($exe[$a])" }
}
if ($Iterations -lt 1) { throw '-Iterations must be at least 1.' }
if ($IdleFromSeconds -lt 0 -or $IdleSeconds -lt 1) { throw 'IdleFromSeconds must be >= 0 and IdleSeconds >= 1.' }

# ---------------------------------------------------------------------------------------------------------------------
# Native helpers: window discovery, process tree sampling, process liveness, high-resolution timer.
# ---------------------------------------------------------------------------------------------------------------------
Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;

public static class BenchNative
{
    [StructLayout(LayoutKind.Sequential)]
    public struct RECT { public int Left, Top, Right, Bottom; }

    public delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);

    [DllImport("user32.dll")]
    public static extern bool EnumWindows(EnumWindowsProc cb, IntPtr lParam);
    [DllImport("user32.dll")]
    public static extern bool IsWindowVisible(IntPtr hWnd);
    [DllImport("user32.dll")]
    public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint pid);
    [DllImport("user32.dll")]
    public static extern bool GetWindowRect(IntPtr hWnd, out RECT r);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    public static extern int GetWindowText(IntPtr hWnd, StringBuilder sb, int max);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    public static extern int GetClassName(IntPtr hWnd, StringBuilder sb, int max);
    [DllImport("user32.dll")]
    public static extern int GetWindowLong(IntPtr hWnd, int index);
    [DllImport("user32.dll", SetLastError = true)]
    public static extern IntPtr SendMessageTimeout(IntPtr hWnd, uint msg, IntPtr wParam, IntPtr lParam, uint flags, uint timeout, out IntPtr result);
    [DllImport("user32.dll", SetLastError = true)]
    public static extern bool PostMessage(IntPtr hWnd, uint msg, IntPtr wParam, IntPtr lParam);
    [DllImport("user32.dll")]
    public static extern bool SetProcessDpiAwarenessContext(IntPtr value);
    [DllImport("winmm.dll")]
    public static extern uint timeBeginPeriod(uint ms);
    [DllImport("winmm.dll")]
    public static extern uint timeEndPeriod(uint ms);

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct PROCESSENTRY32W
    {
        public uint dwSize;
        public uint cntUsage;
        public uint th32ProcessID;
        public IntPtr th32DefaultHeapID;
        public uint th32ModuleID;
        public uint cntThreads;
        public uint th32ParentProcessID;
        public int pcPriClassBase;
        public uint dwFlags;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)]
        public string szExeFile;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct PROCESS_MEMORY_COUNTERS_EX
    {
        public uint cb;
        public uint PageFaultCount;
        public UIntPtr PeakWorkingSetSize;
        public UIntPtr WorkingSetSize;
        public UIntPtr QuotaPeakPagedPoolUsage;
        public UIntPtr QuotaPagedPoolUsage;
        public UIntPtr QuotaPeakNonPagedPoolUsage;
        public UIntPtr QuotaNonPagedPoolUsage;
        public UIntPtr PagefileUsage;
        public UIntPtr PeakPagefileUsage;
        public UIntPtr PrivateUsage;
    }

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern IntPtr CreateToolhelp32Snapshot(uint flags, uint pid);
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    private static extern bool Process32FirstW(IntPtr snap, ref PROCESSENTRY32W e);
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    private static extern bool Process32NextW(IntPtr snap, ref PROCESSENTRY32W e);
    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool CloseHandle(IntPtr h);
    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern IntPtr OpenProcess(uint access, bool inherit, uint pid);
    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool GetProcessTimes(IntPtr h, out long creation, out long exit, out long kernel, out long user);
    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool GetExitCodeProcess(IntPtr h, out uint code);
    [DllImport("psapi.dll", SetLastError = true)]
    private static extern bool GetProcessMemoryInfo(IntPtr hProcess, out PROCESS_MEMORY_COUNTERS_EX counters, uint cb);

    private const uint TH32CS_SNAPPROCESS = 0x00000002u;
    private const uint PROCESS_QUERY_LIMITED_INFORMATION = 0x1000u;
    private const uint PROCESS_QUERY_INFORMATION = 0x0400u;
    private const uint PROCESS_VM_READ = 0x0010u;
    private const uint STILL_ACTIVE = 259u;

    public class WinInfo
    {
        public long Hwnd;
        public uint Pid;
        public string Title;
        public string ClassName;
        public int X;
        public int Y;
        public int Width;
        public int Height;
    }

    private static WinInfo Describe(IntPtr h)
    {
        RECT r;
        GetWindowRect(h, out r);
        StringBuilder t = new StringBuilder(1024);
        GetWindowText(h, t, 1024);
        StringBuilder c = new StringBuilder(256);
        GetClassName(h, c, 256);
        WinInfo w = new WinInfo();
        w.Hwnd = h.ToInt64();
        uint pid;
        GetWindowThreadProcessId(h, out pid);
        w.Pid = pid;
        w.Title = t.ToString();
        w.ClassName = c.ToString();
        w.X = r.Left;
        w.Y = r.Top;
        w.Width = r.Right - r.Left;
        w.Height = r.Bottom - r.Top;
        return w;
    }

    public static WinInfo FindVisibleMainWindow(uint pid, int minWidth, int minHeight)
    {
        WinInfo best = null;
        long bestArea = 0;
        EnumWindows(delegate(IntPtr h, IntPtr l)
        {
            uint owner;
            GetWindowThreadProcessId(h, out owner);
            if (owner != pid) return true;
            if (!IsWindowVisible(h)) return true;
            RECT r;
            if (!GetWindowRect(h, out r)) return true;
            int w = r.Right - r.Left;
            int ht = r.Bottom - r.Top;
            if (w < minWidth || ht < minHeight) return true;
            int style = GetWindowLong(h, -16);
            if (((uint)style & 0x00C00000u) != 0x00C00000u) return true;
            long area = (long)w * (long)ht;
            if (area > bestArea)
            {
                bestArea = area;
                best = Describe(h);
            }
            return true;
        }, IntPtr.Zero);
        return best;
    }

    public static WinInfo WaitVisibleMainWindow(int pid, int minWidth, int minHeight, int timeoutMs, Stopwatch clock, BenchTreeSampler sampler, out double elapsedMs)
    {
        elapsedMs = 0;
        long nextSample = 250;
        while (true)
        {
            WinInfo w = FindVisibleMainWindow((uint)pid, minWidth, minHeight);
            if (w != null)
            {
                elapsedMs = clock.Elapsed.TotalMilliseconds;
                if (sampler != null) sampler.Sample();
                return w;
            }
            if (clock.ElapsedMilliseconds >= timeoutMs)
            {
                elapsedMs = clock.Elapsed.TotalMilliseconds;
                return null;
            }
            // Keep sampling the process tree while the window is not yet on screen, every 250 ms like the rest of the run.
            if (sampler != null && clock.ElapsedMilliseconds >= nextSample)
            {
                sampler.Sample();
                nextSample += 250;
            }
            System.Threading.Thread.Sleep(3);
        }
    }

    public static bool IsResponsive(long hwnd, uint timeoutMs)
    {
        IntPtr result;
        return SendMessageTimeout(new IntPtr(hwnd), 0u, IntPtr.Zero, IntPtr.Zero, 0x0002u, timeoutMs, out result) != IntPtr.Zero;
    }

    public static string GetTitle(long hwnd)
    {
        StringBuilder t = new StringBuilder(1024);
        GetWindowText(new IntPtr(hwnd), t, 1024);
        return t.ToString();
    }

    public static bool CloseWindow(long hwnd)
    {
        return PostMessage(new IntPtr(hwnd), 0x0010u, IntPtr.Zero, IntPtr.Zero);
    }

    public static bool IsAlive(int pid)
    {
        IntPtr h = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, false, (uint)pid);
        if (h == IntPtr.Zero) return false;
        try
        {
            uint code;
            if (!GetExitCodeProcess(h, out code)) return false;
            return code == STILL_ACTIVE;
        }
        finally { CloseHandle(h); }
    }

    public static bool AnyAlive(int[] pids)
    {
        for (int i = 0; i < pids.Length; i++) if (IsAlive(pids[i])) return true;
        return false;
    }

    public static void KillPid(int pid)
    {
        try
        {
            Process p = Process.GetProcessById(pid);
            if (!p.HasExited) p.Kill();
        }
        catch { }
    }
}

// Samples the launched process and every descendant. Membership is keyed by PID and creation time so a reused PID
// is never adopted; a process stays in the member list after it exits so its peak memory keeps counting.
public class BenchTreeSampler
{
    private readonly int rootPid;
    private readonly Dictionary<int, Slot> slots = new Dictionary<int, Slot>();
    private double peakTreeWs, peakTreePriv;
    private double curTreeWs, curTreePriv, curTreeCpu, sumPeakWs, sumPeakPriv;
    private int curCount;
    private bool closed;

    private class RawProc
    {
        public int Pid;
        public int ParentPid;
        public string Name;
    }

    private class Slot
    {
        public int Pid;
        public int ParentPid;
        public long Create;
        public string Name;
        public bool Alive;
        public double PeakWsBytes;
        public double PeakPrivBytes;
        public double LastWs;
        public double LastPriv;
        public double LastCpu;
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct PROCESSENTRY32W
    {
        public uint dwSize;
        public uint cntUsage;
        public uint th32ProcessID;
        public IntPtr th32DefaultHeapID;
        public uint th32ModuleID;
        public uint cntThreads;
        public uint th32ParentProcessID;
        public int pcPriClassBase;
        public uint dwFlags;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)]
        public string szExeFile;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct PROCESS_MEMORY_COUNTERS_EX
    {
        public uint cb;
        public uint PageFaultCount;
        public UIntPtr PeakWorkingSetSize;
        public UIntPtr WorkingSetSize;
        public UIntPtr QuotaPeakPagedPoolUsage;
        public UIntPtr QuotaPagedPoolUsage;
        public UIntPtr QuotaPeakNonPagedPoolUsage;
        public UIntPtr QuotaNonPagedPoolUsage;
        public UIntPtr PagefileUsage;
        public UIntPtr PeakPagefileUsage;
        public UIntPtr PrivateUsage;
    }

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern IntPtr CreateToolhelp32Snapshot(uint flags, uint pid);
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    private static extern bool Process32FirstW(IntPtr snap, ref PROCESSENTRY32W e);
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    private static extern bool Process32NextW(IntPtr snap, ref PROCESSENTRY32W e);
    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool CloseHandle(IntPtr h);
    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern IntPtr OpenProcess(uint access, bool inherit, uint pid);
    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool GetProcessTimes(IntPtr h, out long creation, out long exit, out long kernel, out long user);
    [DllImport("psapi.dll", SetLastError = true)]
    private static extern bool GetProcessMemoryInfo(IntPtr hProcess, out PROCESS_MEMORY_COUNTERS_EX counters, uint cb);

    private const uint TH32CS_SNAPPROCESS = 0x00000002u;
    private const uint PROCESS_QUERY_LIMITED_INFORMATION = 0x1000u;
    private const uint PROCESS_QUERY_INFORMATION = 0x0400u;
    private const uint PROCESS_VM_READ = 0x0010u;

    private static bool TryReadProc(int pid, out long create, out double wsBytes, out double privBytes, out double peakWsBytes, out double cpuSec)
    {
        create = 0;
        wsBytes = 0;
        privBytes = 0;
        peakWsBytes = 0;
        cpuSec = 0;
        IntPtr h = OpenProcess(PROCESS_QUERY_INFORMATION | PROCESS_QUERY_LIMITED_INFORMATION | PROCESS_VM_READ, false, (uint)pid);
        if (h == IntPtr.Zero) return false;
        try
        {
            long exit, kernel, user;
            if (!GetProcessTimes(h, out create, out exit, out kernel, out user)) return false;
            PROCESS_MEMORY_COUNTERS_EX m = new PROCESS_MEMORY_COUNTERS_EX();
            m.cb = (uint)Marshal.SizeOf(typeof(PROCESS_MEMORY_COUNTERS_EX));
            if (!GetProcessMemoryInfo(h, out m, m.cb)) return false;
            wsBytes = (double)m.WorkingSetSize.ToUInt64();
            privBytes = (double)m.PrivateUsage.ToUInt64();
            peakWsBytes = (double)m.PeakWorkingSetSize.ToUInt64();
            cpuSec = (kernel + user) / 10000000.0;
            return true;
        }
        finally { CloseHandle(h); }
    }

    private static List<RawProc> SnapshotProcesses()
    {
        List<RawProc> list = new List<RawProc>();
        IntPtr snap = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
        if (snap == IntPtr.Zero || snap == new IntPtr(-1)) return list;
        try
        {
            PROCESSENTRY32W e = new PROCESSENTRY32W();
            e.dwSize = (uint)Marshal.SizeOf(typeof(PROCESSENTRY32W));
            if (Process32FirstW(snap, ref e))
            {
                do
                {
                    RawProc r = new RawProc();
                    r.Pid = (int)e.th32ProcessID;
                    r.ParentPid = (int)e.th32ParentProcessID;
                    r.Name = e.szExeFile;
                    list.Add(r);
                } while (Process32NextW(snap, ref e));
            }
        }
        finally { CloseHandle(snap); }
        return list;
    }

    public BenchTreeSampler(int rootPid)
    {
        this.rootPid = rootPid;
        long create;
        double ws, priv, peak, cpu;
        for (int attempt = 0; attempt < 60; attempt++)
        {
            if (TryReadProc(rootPid, out create, out ws, out priv, out peak, out cpu))
            {
                Slot s = new Slot();
                s.Pid = rootPid;
                s.ParentPid = 0;
                s.Create = create;
                s.Name = "root";
                slots[rootPid] = s;
                break;
            }
            System.Threading.Thread.Sleep(5);
        }
        Sample();
    }

    public double PeakTreeWorkingSetMiB { get { return peakTreeWs / 1048576.0; } }
    public double PeakTreePrivateMiB { get { return peakTreePriv / 1048576.0; } }
    public double CurrentWorkingSetMiB { get { return curTreeWs / 1048576.0; } }
    public double CurrentPrivateMiB { get { return curTreePriv / 1048576.0; } }
    public double CurrentCpuSec { get { return curTreeCpu; } }
    public int CurrentCount { get { return curCount; } }
    public double SumPeakWorkingSetMiB { get { return sumPeakWs / 1048576.0; } }
    public double SumPeakPrivateMiB { get { return sumPeakPriv / 1048576.0; } }

    public int[] AlivePids()
    {
        List<int> list = new List<int>();
        foreach (Slot s in slots.Values) if (s.Alive) list.Add(s.Pid);
        return list.ToArray();
    }

    public int[] AllPids()
    {
        List<int> list = new List<int>();
        foreach (Slot s in slots.Values) list.Add(s.Pid);
        return list.ToArray();
    }

    public void Sample()
    {
        if (closed) return;
        List<RawProc> all = SnapshotProcesses();
        Dictionary<int, List<RawProc>> byParent = new Dictionary<int, List<RawProc>>();
        for (int i = 0; i < all.Count; i++)
        {
            RawProc r = all[i];
            if (!byParent.ContainsKey(r.ParentPid)) byParent[r.ParentPid] = new List<RawProc>();
            byParent[r.ParentPid].Add(r);
        }
        Queue<Slot> queue = new Queue<Slot>();
        foreach (Slot s in slots.Values) queue.Enqueue(s);
        while (queue.Count > 0)
        {
            Slot parent = queue.Dequeue();
            List<RawProc> kids;
            if (!byParent.TryGetValue(parent.Pid, out kids)) continue;
            for (int i = 0; i < kids.Count; i++)
            {
                RawProc r = kids[i];
                if (slots.ContainsKey(r.Pid)) continue;
                long create;
                double ws, priv, peak, cpu;
                if (!TryReadProc(r.Pid, out create, out ws, out priv, out peak, out cpu)) continue;
                if (create < parent.Create) continue;
                Slot s = new Slot();
                s.Pid = r.Pid;
                s.ParentPid = parent.Pid;
                s.Create = create;
                s.Name = r.Name;
                slots[r.Pid] = s;
                queue.Enqueue(s);
            }
        }
        double wsSum = 0, privSum = 0, cpuSum = 0, spw = 0, spp = 0;
        int count = 0;
        foreach (Slot s in slots.Values)
        {
            long create;
            double ws, priv, peak, cpu;
            bool ok = TryReadProc(s.Pid, out create, out ws, out priv, out peak, out cpu) && create == s.Create;
            if (ok)
            {
                s.Alive = true;
                s.LastWs = ws;
                s.LastPriv = priv;
                s.LastCpu = cpu;
                if (peak > s.PeakWsBytes) s.PeakWsBytes = peak;
                if (priv > s.PeakPrivBytes) s.PeakPrivBytes = priv;
                wsSum += ws;
                privSum += priv;
                cpuSum += cpu;
                count++;
            }
            else
            {
                s.Alive = false;
                s.LastWs = 0;
                s.LastPriv = 0;
                s.LastCpu = 0;
            }
            spw += s.PeakWsBytes;
            spp += s.PeakPrivBytes;
        }
        curTreeWs = wsSum;
        curTreePriv = privSum;
        curTreeCpu = cpuSum;
        curCount = count;
        sumPeakWs = spw;
        sumPeakPriv = spp;
        if (wsSum > peakTreeWs) peakTreeWs = wsSum;
        if (privSum > peakTreePriv) peakTreePriv = privSum;
    }

    public void Close() { closed = true; }
}
'@

[void][BenchNative]::SetProcessDpiAwarenessContext([IntPtr](-4))
[void][BenchNative]::timeBeginPeriod(1)
Add-Type -AssemblyName UIAutomationClient -ErrorAction SilentlyContinue
Add-Type -AssemblyName UIAutomationTypes -ErrorAction SilentlyContinue

$script:Utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$script:UiaReady = $false
try {
    $null = [System.Windows.Automation.AutomationElement]::RootElement
    $script:UiaReady = $true
} catch { $script:UiaReady = $false }

# ---------------------------------------------------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------------------------------------------------
function Round2($v) { if ($null -eq $v) { return $null }; return [math]::Round([double]$v, 2) }
function Round3($v) { if ($null -eq $v) { return $null }; return [math]::Round([double]$v, 3) }
function Round4($v) { if ($null -eq $v) { return $null }; return [math]::Round([double]$v, 4) }

function Get-DirBytes {
    param([string]$Dir)
    if (-not (Test-Path -LiteralPath $Dir)) { return [long]0 }
    $sum = [long]0
    try {
        foreach ($f in @(Get-ChildItem -LiteralPath $Dir -Recurse -File -Force -ErrorAction SilentlyContinue)) { $sum += [long]$f.Length }
    } catch { }
    return $sum
}

function Get-DirFileCount {
    param([string]$Dir)
    if (-not (Test-Path -LiteralPath $Dir)) { return 0 }
    try { return @(Get-ChildItem -LiteralPath $Dir -Recurse -File -Force -ErrorAction SilentlyContinue).Count } catch { return 0 }
}

function Get-HostLoad {
    $load = $null
    $free = $null
    try { $load = [math]::Round([double]((Get-CimInstance Win32_Processor | Measure-Object -Property LoadPercentage -Average).Average), 1) } catch { }
    try { $free = [math]::Round([double](Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory / 1024.0, 1) } catch { }
    return [ordered]@{ cpuLoadPct = $load; freeMemMB = $free }
}

function Test-UiaNamed {
    param([int]$ProcessId, [string]$Name)
    if (-not $script:UiaReady) { return $false }
    try {
        $rootEl = [System.Windows.Automation.AutomationElement]::RootElement
        $cond = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ProcessIdProperty, $ProcessId)
        $win = $rootEl.FindFirst([System.Windows.Automation.TreeScope]::Children, $cond)
        if ($null -eq $win) { return $false }
        $all = $win.FindAll([System.Windows.Automation.TreeScope]::Descendants, [System.Windows.Automation.Condition]::TrueCondition)
        foreach ($e in $all) {
            $n = $e.Current.Name
            if ($n -and $n.IndexOf($Name, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) { return $true }
        }
        return $false
    } catch { return $false }
}

$script:ElectronSettings = [ordered]@{
    'chat.disableAIFeatures'              = $true
    'update.mode'                         = 'none'
    'extensions.autoUpdate'               = $false
    'extensions.autoCheckUpdates'         = $false
    'telemetry.telemetryLevel'            = 'off'
    'security.workspace.trust.enabled'    = $false
    'workbench.startupEditor'             = 'none'
    'workbench.secondarySideBar.defaultVisibility' = 'hidden'
    'window.restoreWindows'               = 'none'
    'files.hotExit'                       = 'off'
    'editor.cursorBlinking'               = 'solid'
    'editor.quickSuggestions'             = @{ other = 'off'; comments = 'off'; strings = 'off' }
    'editor.wordBasedSuggestions'         = 'off'
}

function New-ProfileDir {
    param([string]$App, [string]$Dir, [string]$TrustPath = '')
    foreach ($d in 'home', 'roaming', 'local', 'temp', 'data\User', 'extensions', 'shared', 'aorta') {
        [void](New-Item -ItemType Directory -Force -Path (Join-Path $Dir $d))
    }
    if ($App -ne 'Aorta') {
        $json = $script:ElectronSettings | ConvertTo-Json -Depth 5
        [IO.File]::WriteAllText((Join-Path $Dir 'data\User\settings.json'), $json, $script:Utf8NoBom)
    }
    if ($App -eq 'Aorta' -and $TrustPath) {
        # Same seed as windows/uitest/Smoke-Explorer.ps1 (Aorta has no --disable-workspace-trust flag).
        $escaped = $TrustPath.Replace('\', '\\')
        $trustJson = '{"version":1,"entries":[{"scheme":"file","authority":"","path":"' + $escaped + '","query":"","fragment":""}],"window_key":"","has_empty_answer":false,"empty_answer":false,"banner_dismissed":false,"startup_prompt_shown":false,"accepts_out_of_workspace_files":false}'
        [IO.File]::WriteAllText((Join-Path $Dir 'aorta\trust.json'), $trustJson, $script:Utf8NoBom)
    }
}

function Get-EditorArguments {
    param([string]$App, [string]$Dir, [string]$Target = '')
    $t = ''
    if ($Target) { $t = '"' + $Target + '"' }
    if ($App -eq 'Aorta') { return $t }
    $parts = @(
        '--user-data-dir', ('"' + (Join-Path $Dir 'data') + '"'),
        '--extensions-dir', ('"' + (Join-Path $Dir 'extensions') + '"'),
        '--shared-data-dir', ('"' + (Join-Path $Dir 'shared') + '"'),
        '--disable-updates', '--disable-workspace-trust', '--skip-welcome', '--skip-release-notes'
    )
    if ($App -eq 'VSCode') { $parts += '--disable-extension'; $parts += 'GitHub.copilot-chat' }
    if ($t) { $parts += $t }
    return ($parts -join ' ')
}

function Start-BenchEditor {
    param([string]$App, [string]$Dir, [string]$Target = '')
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $exe[$App]
    $psi.Arguments = Get-EditorArguments -App $App -Dir $Dir -Target $Target
    $psi.WorkingDirectory = $Dir
    $psi.UseShellExecute = $false
    foreach ($k in @($psi.EnvironmentVariables.Keys)) {
        if ($k -match '^(VSCODE_|ELECTRON_)') { $psi.EnvironmentVariables.Remove($k) }
    }
    $psi.EnvironmentVariables['USERPROFILE'] = (Join-Path $Dir 'home')
    $psi.EnvironmentVariables['HOME'] = (Join-Path $Dir 'home')
    $psi.EnvironmentVariables['APPDATA'] = (Join-Path $Dir 'roaming')
    $psi.EnvironmentVariables['LOCALAPPDATA'] = (Join-Path $Dir 'local')
    $psi.EnvironmentVariables['TEMP'] = (Join-Path $Dir 'temp')
    $psi.EnvironmentVariables['TMP'] = (Join-Path $Dir 'temp')
    $psi.EnvironmentVariables['AORTA_DATA_DIR'] = (Join-Path $Dir 'aorta')
    $clock = [System.Diagnostics.Stopwatch]::StartNew()
    $proc = [System.Diagnostics.Process]::Start($psi)
    return [pscustomobject]@{ Proc = $proc; Clock = $clock }
}

function Stop-RunProcesses {
    param($Proc, $Sampler, [string]$RunDir)
    for ($round = 0; $round -lt 2; $round++) {
        if ($null -ne $Sampler) {
            try { $Sampler.Sample() } catch { }
            try { foreach ($id in @($Sampler.AlivePids())) { [BenchNative]::KillPid([int]$id) } } catch { }
        }
        if ($null -ne $Proc) {
            try { if (-not $Proc.HasExited) { [BenchNative]::KillPid([int]$Proc.Id) } } catch { }
        }
        if ($RunDir) {
            try {
                $left = @(Get-CimInstance Win32_Process -ErrorAction SilentlyContinue | Where-Object {
                    $_.CommandLine -and $_.CommandLine.IndexOf($RunDir, [System.StringComparison]::OrdinalIgnoreCase) -ge 0 -and $_.ProcessId -ne $PID
                })
                foreach ($p in $left) { [BenchNative]::KillPid([int]$p.ProcessId) }
            } catch { }
        }
        if ($round -eq 0) { Start-Sleep -Milliseconds 180 }
    }
    Start-Sleep -Milliseconds 120
}

function Remove-DirQuiet {
    param([string]$Dir)
    for ($i = 0; $i -lt 5; $i++) {
        try {
            if (-not (Test-Path -LiteralPath $Dir)) { return }
            Remove-Item -LiteralPath $Dir -Recurse -Force -ErrorAction Stop
            return
        } catch { Start-Sleep -Milliseconds 250 }
    }
}

# ---------------------------------------------------------------------------------------------------------------------
# One measured launch
# ---------------------------------------------------------------------------------------------------------------------
function Invoke-MeasuredRun {
    param(
        [string]$Scenario,
        [string]$App,
        [int]$Iteration,
        [string]$RunDir,
        [string]$Target = '',
        [ValidateSet('settle', 'file', 'idle')]
        [string]$Mode = 'settle',
        [int]$Settle = 5,
        [string]$ExpectTitle = '',
        [string]$UiaExpect = '',
        [int]$IdleFrom = 60,
        [int]$IdleSeconds = 30,
        [switch]$RemoveRunDir
    )
    $hostBefore = Get-HostLoad
    $started = Start-BenchEditor -App $App -Dir $RunDir -Target $Target
    $proc = $started.Proc
    $clock = $started.Clock
    $sampler = $null
    try {
        $sampler = New-Object BenchTreeSampler -ArgumentList ([int]$proc.Id)
        $windowMs = 0.0
        $win = [BenchNative]::WaitVisibleMainWindow([int]$proc.Id, 400, 250, [int]($WindowTimeoutSeconds * 1000), $clock, $sampler, [ref]$windowMs)
        if ($null -eq $win) {
            $note = ''
            try { if ($proc.HasExited) { $note = " (process exited with code $($proc.ExitCode))" } } catch { }
            throw ("No visible main window within {0} s{1}" -f $WindowTimeoutSeconds, $note)
        }
        $hwnd = [long]$win.Hwnd
        $windowTitle = $win.Title
        $windowClass = $win.ClassName

        $titledMs = $null
        $responsiveMs = $null
        $targetTitleMs = $null
        $uiaSeenMs = $null
        $now = $clock.Elapsed.TotalMilliseconds
        if ($win.Title) { $titledMs = $windowMs }
        if ($ExpectTitle -and $win.Title -and $win.Title.IndexOf($ExpectTitle, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) { $targetTitleMs = $windowMs }

        # CPU-quiet "ready", the same rule as upstream/rscode/port/tools/perf/bench: four consecutive 0.5 s samples
        # after the window, each with tree CPU growth < 0.05 s; ready is the start of the first of the four.
        # Take the CPU baseline at the moment the window was observed so the first sample spans [window, window+0.5 s].
        $sampler.Sample()
        $prevCpu = $sampler.CurrentCpuSec
        $nextCpu = $windowMs + 500.0
        $quietCount = 0
        $quietStart = 0.0
        $quietCpu = 0.0
        $readyMs = $null
        $cpuAtReadySec = $null
        $nextMem = $now + 250.0
        $lastTitlePoll = -1000.0
        $lastRespPoll = -1000.0
        $lastUiaPoll = -1000.0
        $readyDeadline = [double]$ReadyTimeoutSeconds * 1000.0
        while ($null -eq $readyMs) {
            $now = $clock.Elapsed.TotalMilliseconds
            if ($now -ge $readyDeadline) { break }
            if ($now -ge $nextMem) {
                $sampler.Sample()
                $nextMem = $now + 250.0
            }
            if ($null -eq $responsiveMs -and ($now - $lastRespPoll) -ge 20.0) {
                $lastRespPoll = $now
                if ([BenchNative]::IsResponsive($hwnd, 150)) { $responsiveMs = $clock.Elapsed.TotalMilliseconds }
            }
            if (($null -eq $titledMs -or ($ExpectTitle -and $null -eq $targetTitleMs)) -and ($now - $lastTitlePoll) -ge 25.0) {
                $lastTitlePoll = $now
                $t = [BenchNative]::GetTitle($hwnd)
                if ($t) {
                    if ($null -eq $titledMs) { $titledMs = $clock.Elapsed.TotalMilliseconds }
                    if ($ExpectTitle -and $null -eq $targetTitleMs -and $t.IndexOf($ExpectTitle, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
                        $targetTitleMs = $clock.Elapsed.TotalMilliseconds
                    }
                }
            }
            if ($UiaExpect -and $null -eq $uiaSeenMs -and ($now - $lastUiaPoll) -ge 100.0) {
                $lastUiaPoll = $now
                if (Test-UiaNamed -ProcessId ([int]$proc.Id) -Name $UiaExpect) { $uiaSeenMs = $clock.Elapsed.TotalMilliseconds }
            }
            if ($now -ge $nextCpu) {
                $sampler.Sample()
                $cpuNow = $sampler.CurrentCpuSec
                $delta = $cpuNow - $prevCpu
                if ($delta -lt 0.05) {
                    if ($quietCount -eq 0) {
                        $quietStart = $nextCpu - 500.0
                        $quietCpu = $prevCpu
                    }
                    $quietCount++
                    if ($quietCount -ge 4) {
                        $readyMs = $quietStart
                        $cpuAtReadySec = $quietCpu
                    }
                } else {
                    $quietCount = 0
                }
                $prevCpu = $cpuNow
                if (($now - $nextCpu) -gt 400.0) { $nextCpu = $now + 500.0 } else { $nextCpu = $nextCpu + 500.0 }
            }
            if ($null -eq $readyMs) { Start-Sleep -Milliseconds 5 }
        }
        if ($null -eq $readyMs) { throw ("CPU of the process tree did not settle within {0} s" -f $ReadyTimeoutSeconds) }

        # If the title/UIA signal was not observed before CPU settled, allow a short grace period for it.
        $graceEnd = $clock.Elapsed.TotalMilliseconds + 10000.0
        while (($ExpectTitle -and $null -eq $targetTitleMs) -or ($UiaExpect -and $null -eq $uiaSeenMs)) {
            if ($clock.Elapsed.TotalMilliseconds -ge $graceEnd) { break }
            if ($null -eq $responsiveMs -and [BenchNative]::IsResponsive($hwnd, 150)) { $responsiveMs = $clock.Elapsed.TotalMilliseconds }
            $t = [BenchNative]::GetTitle($hwnd)
            if ($t) {
                if ($null -eq $titledMs) { $titledMs = $clock.Elapsed.TotalMilliseconds }
                if ($ExpectTitle -and $null -eq $targetTitleMs -and $t.IndexOf($ExpectTitle, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
                    $targetTitleMs = $clock.Elapsed.TotalMilliseconds
                }
            }
            if ($UiaExpect -and $null -eq $uiaSeenMs -and (Test-UiaNamed -ProcessId ([int]$proc.Id) -Name $UiaExpect)) {
                $uiaSeenMs = $clock.Elapsed.TotalMilliseconds
            }
            if (($ExpectTitle -and $null -eq $targetTitleMs) -or ($UiaExpect -and $null -eq $uiaSeenMs)) { Start-Sleep -Milliseconds 25 }
        }

        # Settle or RSCode-style idle window.
        $idleStartActualMs = $null
        $idleEndActualMs = $null
        $idleCpuPct = $null
        $settleAtMs = $null
        if ($Mode -eq 'idle') {
            $idleStartTarget = [double]$IdleFrom * 1000.0
            $now = $clock.Elapsed.TotalMilliseconds
            if ($now -gt $idleStartTarget) { $idleStartTarget = $now }
            $nextMem = $now + 250.0
            while ($true) {
                $now = $clock.Elapsed.TotalMilliseconds
                if ($now -ge $idleStartTarget) { break }
                if ($now -ge $nextMem) { $sampler.Sample(); $nextMem = $now + 250.0 }
                Start-Sleep -Milliseconds 10
            }
            $sampler.Sample()
            $cpuIdleStart = $sampler.CurrentCpuSec
            $idleStartActualMs = $clock.Elapsed.TotalMilliseconds
            $idleEndTarget = $idleStartActualMs + [double]$IdleSeconds * 1000.0
            $nextMem = $idleStartActualMs + 250.0
            while ($true) {
                $now = $clock.Elapsed.TotalMilliseconds
                if ($now -ge $idleEndTarget) { break }
                if ($now -ge $nextMem) { $sampler.Sample(); $nextMem = $now + 250.0 }
                Start-Sleep -Milliseconds 10
            }
            $sampler.Sample()
            $cpuIdleEnd = $sampler.CurrentCpuSec
            $idleEndActualMs = $clock.Elapsed.TotalMilliseconds
            $idleSec = ($idleEndActualMs - $idleStartActualMs) / 1000.0
            $idleCpuPct = (($cpuIdleEnd - $cpuIdleStart) * 100.0) / $idleSec
        } else {
            $settleEnd = [double]$readyMs + ([double]$Settle * 1000.0)
            $now = $clock.Elapsed.TotalMilliseconds
            $nextMem = $now + 250.0
            while ($true) {
                $now = $clock.Elapsed.TotalMilliseconds
                if ($now -ge $settleEnd) { break }
                if ($now -ge $nextMem) { $sampler.Sample(); $nextMem = $now + 250.0 }
                Start-Sleep -Milliseconds 10
            }
            $sampler.Sample()
            $settleAtMs = $clock.Elapsed.TotalMilliseconds
        }
        $endWs = $sampler.CurrentWorkingSetMiB
        $endPriv = $sampler.CurrentPrivateMiB
        $endCount = $sampler.CurrentCount

        # Quit: WM_CLOSE to the main window, then wait until every process of the tree is gone.
        $pids = @($sampler.AlivePids())
        if ($pids -notcontains [int]$proc.Id) { $pids += [int]$proc.Id }
        $finalTitle = [BenchNative]::GetTitle($hwnd)
        $quitClock = [System.Diagnostics.Stopwatch]::StartNew()
        [void][BenchNative]::CloseWindow($hwnd)
        $quitMs = $null
        $quitTimedOut = $false
        while ($quitClock.ElapsedMilliseconds -lt ($QuitTimeoutSeconds * 1000)) {
            if (-not [BenchNative]::AnyAlive([int[]]$pids)) {
                $quitMs = $quitClock.Elapsed.TotalMilliseconds
                break
            }
            Start-Sleep -Milliseconds 10
        }
        if ($null -eq $quitMs) { $quitTimedOut = $true }
        try { [void]$proc.WaitForExit(1500) } catch { }
        $hostAfter = Get-HostLoad

        $fileReadyMs = $null
        if ($Mode -eq 'file' -and $null -ne $targetTitleMs) {
            $fileReadyMs = $targetTitleMs
            if ($null -ne $responsiveMs -and $responsiveMs -gt $fileReadyMs) { $fileReadyMs = $responsiveMs }
        }
        $profileBytes = Get-DirBytes -Dir $RunDir

        return [ordered]@{
            scenario                       = $Scenario
            app                            = $App
            iteration                      = $Iteration
            target                         = $(if ($Target) { Split-Path -Leaf $Target } else { 'empty' })
            mode                           = $Mode
            windowMs                       = Round2 $windowMs
            titledMs                       = Round2 $titledMs
            responsiveMs                   = Round2 $responsiveMs
            targetTitleMs                  = Round2 $targetTitleMs
            uiaSeenMs                      = Round2 $uiaSeenMs
            fileReadyMs                    = Round2 $fileReadyMs
            readyMs                        = Round2 $readyMs
            cpuAtReadySec                  = Round4 $cpuAtReadySec
            settleAtMs                     = Round2 $settleAtMs
            idleStartActualMs              = Round2 $idleStartActualMs
            idleEndActualMs                = Round2 $idleEndActualMs
            idleCpuPct                     = Round3 $idleCpuPct
            peakWorkingSetMiB              = Round2 $sampler.PeakTreeWorkingSetMiB
            peakPrivateMiB                 = Round2 $sampler.PeakTreePrivateMiB
            sumProcessPeakWorkingSetMiB    = Round2 $sampler.SumPeakWorkingSetMiB
            sumProcessPeakPrivateMiB       = Round2 $sampler.SumPeakPrivateMiB
            endWorkingSetMiB               = Round2 $endWs
            endPrivateMiB                  = Round2 $endPriv
            processCountEnd                = [int]$endCount
            quitMs                         = Round2 $quitMs
            quitTimedOut                   = [bool]$quitTimedOut
            profileMiB                     = Round3 ($profileBytes / 1MB)
            windowTitleAtShow              = $windowTitle
            windowClassAtShow              = $windowClass
            finalTitle                     = $finalTitle
            hostCpuLoadPctBefore           = $hostBefore.cpuLoadPct
            hostCpuLoadPctAfter            = $hostAfter.cpuLoadPct
            hostFreeMemMBBefore            = $hostBefore.freeMemMB
            hostFreeMemMBAfter             = $hostAfter.freeMemMB
        }
    } finally {
        Stop-RunProcesses -Proc $proc -Sampler $sampler -RunDir $RunDir
        if ($RemoveRunDir) { Remove-DirQuiet -Dir $RunDir }
    }
}

# ---------------------------------------------------------------------------------------------------------------------
# Fixtures
# ---------------------------------------------------------------------------------------------------------------------
function New-Fixtures {
    param([string]$Root)
    $fix = Join-Path $Root 'fixtures'
    [void](New-Item -ItemType Directory -Force -Path $fix)
    foreach ($spec in @(@{ Name = 'big5.txt'; Bytes = [long](5MB) }, @{ Name = 'big20.txt'; Bytes = [long](20MB) })) {
        $path = Join-Path $fix $spec.Name
        if (-not (Test-Path -LiteralPath $path) -or ((Get-Item -LiteralPath $path).Length -lt $spec.Bytes)) {
            $sw = New-Object System.IO.StreamWriter($path, $false, $script:Utf8NoBom)
            try {
                $sw.NewLine = "`n"
                $header = '// benchmark fixture: deterministic text, LF line endings'
                $sw.WriteLine($header)
                $pos = [long]$header.Length + 1
                $i = 0
                while ($pos -lt $spec.Bytes) {
                    $i++
                    $line = 'const line{0:D7} = "the quick brown fox jumps over the lazy dog 0123456789 abcdefghijklmnopqrstuvwxyz";' -f $i
                    $sw.WriteLine($line)
                    $pos += [long]$line.Length + 1
                }
            } finally { $sw.Close() }
        }
    }
    $ws = Join-Path $fix 'benchws'
    if (-not (Test-Path -LiteralPath (Join-Path $ws 'pkg01'))) {
        [void](New-Item -ItemType Directory -Force -Path $ws)
        $readme = "# benchws`n`nDeterministic workspace fixture for bench.ps1: $WorkspacePackages packages x $WorkspaceFiles Go-like files.`n"
        [IO.File]::WriteAllText((Join-Path $ws 'README.md'), $readme, $script:Utf8NoBom)
        foreach ($p in 1..$WorkspacePackages) {
            $pkg = 'pkg{0:D2}' -f $p
            $dir = Join-Path $ws $pkg
            [void](New-Item -ItemType Directory -Force -Path $dir)
            foreach ($f in 1..$WorkspaceFiles) {
                $sb = New-Object System.Text.StringBuilder
                [void]$sb.AppendLine("package $pkg")
                [void]$sb.AppendLine('')
                [void]$sb.AppendLine(("// file{0:D3}.go - deterministic fixture for editor startup benchmarks" -f $f))
                [void]$sb.AppendLine('')
                for ($k = 1; $k -le 36; $k++) {
                    $term = 'value'
                    if ((($p + $f + $k) % 17) -eq 0) { $term = 'the quick brown fox jumps over the lazy dog' }
                    [void]$sb.AppendLine(("func Helper{0}_{1}() int {{ return {2} /* {3} */ }}" -f $f, $k, ($k * $p + $f), $term))
                }
                [IO.File]::WriteAllText((Join-Path $dir ("file{0:D3}.go" -f $f)), $sb.ToString(), $script:Utf8NoBom)
            }
        }
    }
    if (-not $NoWorkspaceGit -and -not (Test-Path -LiteralPath (Join-Path $ws '.git'))) {
        $prevEap = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try {
            & git -C $ws init -q 2>&1 | Out-Null
            & git -C $ws config core.autocrlf false 2>&1 | Out-Null
            & git -C $ws config core.safecrlf false 2>&1 | Out-Null
            & git -C $ws add -A 2>&1 | Out-Null
            & git -C $ws -c user.name='Bench Fixture' -c user.email='bench@example.invalid' -c commit.gpgsign=false commit -q -m 'fixture' 2>&1 | Out-Null
        } catch { Write-Warning "git fixture setup failed: $($_.Exception.Message)" }
        $ErrorActionPreference = $prevEap
    }
    return $fix
}

function Get-ExeInfo {
    param([string]$Path)
    $f = Get-Item -LiteralPath $Path
    return [ordered]@{
        path           = $f.FullName
        bytes          = [long]$f.Length
        sha256         = (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
        productName    = $f.VersionInfo.ProductName
        productVersion = $f.VersionInfo.ProductVersion
        fileVersion    = $f.VersionInfo.FileVersion
        lastWriteTime  = $f.LastWriteTime.ToString('o')
    }
}

function Get-ZipUnpackedBytes {
    param([string]$ZipPath)
    try {
        Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction SilentlyContinue
        $zip = [System.IO.Compression.ZipFile]::OpenRead($ZipPath)
        try {
            $sum = [long]0
            foreach ($e in $zip.Entries) { $sum += [long]$e.Length }
            return $sum
        } finally { $zip.Dispose() }
    } catch { return $null }
}

function Get-Footprint {
    $fp = [ordered]@{ apps = [ordered]@{}; aortaArtifacts = [ordered]@{} }
    foreach ($a in $Apps) {
        $info = Get-ExeInfo -Path $exe[$a]
        $dir = Split-Path -Parent $exe[$a]
        $fp.apps[$a] = [ordered]@{
            executableBytes = $info.bytes
            executableSha256 = $info.sha256
            productVersion = $info.productVersion
            fileVersion = $info.fileVersion
            installDir = $dir
            installDirBytes = (Get-DirBytes -Dir $dir)
            installDirFiles = (Get-DirFileCount -Dir $dir)
        }
    }
    if ($Apps -contains 'Aorta') {
        $dist = Join-Path $repoRoot 'dist'
        $zip = @(Get-ChildItem -LiteralPath $dist -Filter 'Aorta-*-windows-x64.zip' -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1)
        $setup = @(Get-ChildItem -LiteralPath (Join-Path $dist 'installer') -Filter 'Aorta-Setup-*.exe' -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1)
        $payload = New-Object System.Collections.Generic.List[object]
        $payloadBytes = [long]0
        foreach ($rel in 'dist\windows-x64\Aorta.exe', 'brand\aorta.ico', 'README.md', 'CODE-OSS-NOTICES.md', 'THIRD-PARTY-NOTICES.md') {
            $p = Join-Path $repoRoot $rel
            if (Test-Path -LiteralPath $p) {
                $len = [long](Get-Item -LiteralPath $p).Length
                $payloadBytes += $len
                $payload.Add([ordered]@{ file = $rel; bytes = $len })
            }
        }
        $winDir = Join-Path $dist 'windows-x64'
        $fp.aortaArtifacts = [ordered]@{
            portableZipPath = $(if ($zip.Count) { $zip[0].FullName } else { $null })
            portableZipBytes = $(if ($zip.Count) { [long]$zip[0].Length } else { $null })
            portableZipSha256 = $(if ($zip.Count) { (Get-FileHash -LiteralPath $zip[0].FullName -Algorithm SHA256).Hash } else { $null })
            portableZipUnpackedBytes = $(if ($zip.Count) { Get-ZipUnpackedBytes -ZipPath $zip[0].FullName } else { $null })
            installerPath = $(if ($setup.Count) { $setup[0].FullName } else { $null })
            installerBytes = $(if ($setup.Count) { [long]$setup[0].Length } else { $null })
            installerSha256 = $(if ($setup.Count) { (Get-FileHash -LiteralPath $setup[0].FullName -Algorithm SHA256).Hash } else { $null })
            installerPayloadBytes = $payloadBytes
            installerPayloadFiles = $payload
            windowsX64DistBytes = (Get-DirBytes -Dir $winDir)
            windowsX64DistFiles = (Get-DirFileCount -Dir $winDir)
        }
    }
    return $fp
}

# ---------------------------------------------------------------------------------------------------------------------
# Priming + scenario runner
# ---------------------------------------------------------------------------------------------------------------------
function New-PrimedTemplate {
    param([string]$App, [string]$Dir, [string]$Target, [string]$UiaExpect)
    if (Test-Path -LiteralPath $Dir) { Remove-DirQuiet -Dir $Dir }
    $trust = ''
    if ($Target -and (Test-Path -LiteralPath $Target -PathType Container)) { $trust = $Target }
    New-ProfileDir -App $App -Dir $Dir -TrustPath $trust
    $expectTitle = ''
    if ($Target -and $App -ne 'Aorta') { $expectTitle = Split-Path -Leaf $Target }
    # Two priming launches on the same profile, both closed normally. Aorta creates its GPU shader caches
    # (D3DSCache / NVIDIA DXCache inside the isolated profile) during its second launch and reuses them from the
    # third launch on; a once-primed template would make every copied "warm" run pay that one-off cache-creation
    # cost. Two launches leave every editor in its steady-state warm profile state.
    $m = $null
    foreach ($pass in 1..2) {
        $m = Invoke-MeasuredRun -Scenario 'warmup' -App $App -Iteration 0 -RunDir $Dir -Target $Target -Mode 'settle' -Settle $WarmupHoldSeconds -ExpectTitle $expectTitle -UiaExpect $UiaExpect -RemoveRunDir:$false
        Write-Host ("  warmup {0} pass {1}/2: window={2} ms ready={3} ms cpu={4} s endWS={5} MiB quit={6} ms" -f $App, $pass, $m.windowMs, $m.readyMs, $m.cpuAtReadySec, $m.endWorkingSetMiB, $m.quitMs)
    }
    return $m
}

function Invoke-Scenario {
    param(
        [string]$Name,
        [ValidateSet('cold', 'warm')][string]$Kind,
        [string]$Target = '',
        [string]$TemplateKey = 'empty',
        [ValidateSet('settle', 'file', 'idle')][string]$Mode = 'settle',
        [int]$Settle = 5,
        [int]$IdleFrom = 0,
        [int]$IdleSeconds = 0,
        [string]$TrustPath = ''
    )
    Write-Host ''
    Write-Host ("=== Scenario {0} (iterations={1}, mode={2}) ===" -f $Name, $Iterations, $Mode)
    for ($iter = 1; $iter -le $Iterations; $iter++) {
        for ($j = 0; $j -lt $Apps.Count; $j++) {
            $app = $Apps[(($j + $iter - 1) % $Apps.Count)]
            $runDir = Join-Path $script:work ("runs\" + $Name + "-" + $app + "-" + $iter)
            if (Test-Path -LiteralPath $runDir) { Remove-DirQuiet -Dir $runDir }
            try {
                if ($Kind -eq 'warm') {
                    $template = $script:templates[$TemplateKey + '-' + $app]
                    if (-not (Test-Path -LiteralPath $template)) { throw "Missing primed profile template: $template" }
                    [void](New-Item -ItemType Directory -Force -Path (Split-Path -Parent $runDir))
                    Copy-Item -LiteralPath $template -Destination $runDir -Recurse -Force -ErrorAction Stop
                } else {
                    New-ProfileDir -App $app -Dir $runDir -TrustPath $TrustPath
                }
                $titleExpect = ''
                $uiaExpect = ''
                if ($Target) {
                    if ($Mode -eq 'idle') {
                        if ($app -eq 'Aorta') { $uiaExpect = (Split-Path -Leaf $Target) + ', expanded' }
                        else { $titleExpect = Split-Path -Leaf $Target }
                    } else {
                        $titleExpect = Split-Path -Leaf $Target
                    }
                }
                $label = 'empty'
                if ($Target) { $label = Split-Path -Leaf $Target }
                Write-Host ("  [{0}] iter {1}/{2} {3} ({4})..." -f $Name, $iter, $Iterations, $app, $label) -NoNewline
                $sw = [System.Diagnostics.Stopwatch]::StartNew()
                $m = Invoke-MeasuredRun -Scenario $Name -App $app -Iteration $iter -RunDir $runDir -Target $Target -Mode $Mode -Settle $Settle -ExpectTitle $titleExpect -UiaExpect $uiaExpect -IdleFrom $IdleFrom -IdleSeconds $IdleSeconds -RemoveRunDir:$true
                $m['order'] = $j + 1
                $script:samples.Add($m)
                # Checkpoint every completed sample so an interrupted run keeps the runs it already finished.
                try { [IO.File]::AppendAllText($script:samplesLog, (($m | ConvertTo-Json -Depth 6 -Compress) + "`n"), $script:Utf8NoBom) } catch { }
                $extra = ''
                if ($Mode -eq 'idle') {
                    $extra = (" seen={0} ms idleCpu={1}% endWS={2} MiB endPriv={3} MiB" -f $m.uiaSeenMs, $m.idleCpuPct, $m.endWorkingSetMiB, $m.endPrivateMiB)
                    if ($app -ne 'Aorta' -and $null -eq $m.uiaSeenMs) { $extra = (" seen={0} ms idleCpu={1}% endWS={2} MiB endPriv={3} MiB" -f $m.targetTitleMs, $m.idleCpuPct, $m.endWorkingSetMiB, $m.endPrivateMiB) }
                } elseif ($Mode -eq 'file') {
                    $extra = (" title={0} ms fileReady={1} ms ready={2} ms endWS={3} MiB" -f $m.targetTitleMs, $m.fileReadyMs, $m.readyMs, $m.endWorkingSetMiB)
                } else {
                    $extra = (" ready={0} ms cpu={1} s endWS={2} MiB" -f $m.readyMs, $m.cpuAtReadySec, $m.endWorkingSetMiB)
                }
                Write-Host (" window={0} ms{1} quit={2} ms ({3:N1} s)" -f $m.windowMs, $extra, $m.quitMs, $sw.Elapsed.TotalSeconds)
            } catch {
                $msg = $_.Exception.Message
                Write-Host (" FAILED: {0}" -f $msg)
                $script:failures.Add([ordered]@{ scenario = $Name; iteration = $iter; app = $app; message = $msg })
                Remove-DirQuiet -Dir $runDir
            }
        }
    }
}

# ---------------------------------------------------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------------------------------------------------
$totalClock = [System.Diagnostics.Stopwatch]::StartNew()
$script:work = Join-Path ([IO.Path]::GetTempPath()) ('aorta-bench-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + [guid]::NewGuid().ToString('N').Substring(0, 6))
[void](New-Item -ItemType Directory -Force -Path $script:work)
$OutDir = [IO.Path]::GetFullPath($OutDir)
[void](New-Item -ItemType Directory -Force -Path $OutDir)
$script:samples = New-Object System.Collections.Generic.List[object]
$script:failures = New-Object System.Collections.Generic.List[object]
$script:templates = @{}
$script:samplesLog = Join-Path $OutDir 'samples.partial.jsonl'
try { if (Test-Path -LiteralPath $script:samplesLog) { Remove-Item -LiteralPath $script:samplesLog -Force } } catch { }

Write-Host ("bench.ps1 work dir: {0}" -f $script:work)
Write-Host ("apps: {0}; iterations: {1}; scenarios: {2}" -f ($Apps -join ', '), $Iterations, ($Scenarios -join ', '))

$cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
$cs = Get-CimInstance Win32_ComputerSystem
$os = Get-CimInstance Win32_OperatingSystem
$gpu = @(Get-CimInstance Win32_VideoController | ForEach-Object { $_.Name })
$gitCommit = $null
try { $gitCommit = (& git -C $repoRoot rev-parse --short HEAD 2>$null | Select-Object -First 1) } catch { }
$hostInfo = [ordered]@{
    os                = $os.Caption
    version           = $os.Version
    build             = $os.BuildNumber
    architecture      = $os.OSArchitecture
    cpu               = ("$($cpu.Name)" -replace '\s+', ' ').Trim()
    cores             = [int]$cpu.NumberOfCores
    logicalProcessors = [int]$cpu.NumberOfLogicalProcessors
    ramGiB            = [math]::Round([double]$cs.TotalPhysicalMemory / 1GB, 1)
    gpu               = $gpu
    powerShell        = $PSVersionTable.PSVersion.ToString()
    session           = $env:SESSIONNAME
    repoGitCommit     = $gitCommit
    timestampLocal    = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss zzz')
}

$exeInfo = [ordered]@{}
foreach ($a in $Apps) { $exeInfo[$a] = Get-ExeInfo -Path $exe[$a] }
$footprint = Get-Footprint

$result = [ordered]@{
    schema        = 1
    generatedAt   = (Get-Date).ToString('o')
    durationSeconds = $null
    host          = $hostInfo
    config        = [ordered]@{
        apps                    = @($Apps)
        scenarios               = @($Scenarios)
        iterations              = $Iterations
        settleSeconds           = $SettleSeconds
        fileSettleSeconds       = $FileSettleSeconds
        warmupHoldSeconds       = $WarmupHoldSeconds
        idleFromSeconds         = $IdleFromSeconds
        idleSeconds             = $IdleSeconds
        workspacePackages       = $WorkspacePackages
        workspaceFiles          = $WorkspaceFiles
        workspaceGit            = (-not $NoWorkspaceGit)
        windowTimeoutSeconds    = $WindowTimeoutSeconds
        readyTimeoutSeconds     = $ReadyTimeoutSeconds
        quitTimeoutSeconds      = $QuitTimeoutSeconds
        electronArguments       = '--user-data-dir <run>\data --extensions-dir <run>\extensions --shared-data-dir <run>\shared --disable-updates --disable-workspace-trust --skip-welcome --skip-release-notes [VSCode only: --disable-extension GitHub.copilot-chat] <target>'
        aortaArguments         = '<target>; AORTA_DATA_DIR=<run>\aorta; trust.json seeded for the workspace fixture'
        electronSettings        = $script:ElectronSettings
    }
    executables   = $exeInfo
    footprint     = $footprint
    scenarios     = [ordered]@{}
    failures      = @()
    notes         = @(
        'Cold = fresh user profile for that run; the OS file cache is warm because purging it needs admin.',
        'Warm = each run starts from a copy of a profile primed by two short untimed launches (each closed normally) on the same profile, so steady-state caches (including Aorta GPU shader caches) exist.',
        'Working set includes shared pages and double counts them across processes; private bytes is committed private memory.',
        'Peak memory comes from a 250 ms sampler of the process tree (PID + creation time); short-lived children between samples can be missed.',
        'Idle CPU is tree CPU time from IdleFromSeconds to IdleFromSeconds+IdleSeconds after launch as a percentage of one core.',
        'Quit sends WM_CLOSE to the main window and waits up to QuitTimeoutSeconds for every tracked process to exit; timeouts are recorded as null.',
        'Aorta shows "Welcome - Aorta" until a file is open, so its workspace-loaded signal is the UIA Explorer root button "<folder>, expanded".'
    )
}

$script:workSucceeded = $false
try {
    $fix = New-Fixtures -Root $script:work
    $big5 = Join-Path $fix 'big5.txt'
    $big20 = Join-Path $fix 'big20.txt'
    $wsDir = Join-Path $fix 'benchws'
    $wsName = Split-Path -Leaf $wsDir
    $fileCount = @(Get-ChildItem -LiteralPath $wsDir -Recurse -File -Force | Where-Object { $_.FullName -notmatch '\\\.git\\' }).Count
    $wsGitCommit = $null
    if (Test-Path -LiteralPath (Join-Path $wsDir '.git')) {
        $prevEap = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try { $wsGitCommit = (& git -C $wsDir rev-parse --short HEAD 2>$null | Select-Object -First 1) } catch { }
        $ErrorActionPreference = $prevEap
    }
    $result['fixtures'] = [ordered]@{
        big5Bytes = (Get-Item -LiteralPath $big5).Length
        big20Bytes = (Get-Item -LiteralPath $big20).Length
        workspacePath = $wsDir
        workspaceName = $wsName
        workspaceSourceFiles = $fileCount
        workspaceHasGit = (Test-Path -LiteralPath (Join-Path $wsDir '.git'))
        workspaceGitCommit = $wsGitCommit
    }
    Write-Host ("fixtures: big5={0} bytes, big20={1} bytes, workspace files={2}, git={3}" -f (Get-Item -LiteralPath $big5).Length, (Get-Item -LiteralPath $big20).Length, $fileCount, (Test-Path -LiteralPath (Join-Path $wsDir '.git')))

    Write-Host ''
    Write-Host '=== Priming profiles (untimed warm-up launches, closed normally) ==='
    foreach ($app in $Apps) {
        $script:templates['empty-' + $app] = Join-Path $script:work ('templates\primed-empty-' + $app)
    }
    foreach ($app in $Apps) {
        [void](New-PrimedTemplate -App $app -Dir $script:templates['empty-' + $app] -Target '' -UiaExpect '')
    }

    $metricUnits = [ordered]@{
        windowMs                    = 'ms'
        titledMs                    = 'ms'
        responsiveMs                = 'ms'
        targetTitleMs               = 'ms'
        uiaSeenMs                   = 'ms'
        fileReadyMs                 = 'ms'
        readyMs                     = 'ms'
        cpuAtReadySec               = 's CPU'
        settleAtMs                  = 'ms'
        idleCpuPct                  = '% of one core'
        peakWorkingSetMiB           = 'MiB'
        peakPrivateMiB              = 'MiB'
        sumProcessPeakWorkingSetMiB = 'MiB'
        sumProcessPeakPrivateMiB    = 'MiB'
        endWorkingSetMiB            = 'MiB'
        endPrivateMiB               = 'MiB'
        processCountEnd             = 'processes'
        quitMs                      = 'ms'
        profileMiB                  = 'MiB'
    }
    $scenarioDescriptions = [ordered]@{
        'launch-cold'    = 'Empty window, fresh profile per run.'
        'launch-warm'    = 'Empty window, copy of a primed profile per run.'
        'file-open-5mb'  = 'Launch with a 5 MiB text fixture as the file argument.'
        'file-open-20mb' = 'Launch with a 20 MiB text fixture as the file argument.'
        'workspace'      = 'Launch with the generated workspace folder; RSCode-style idle window and memory at its end.'
    }

    foreach ($sc in $Scenarios) {
        switch ($sc) {
            'launch-cold' {
                Invoke-Scenario -Name 'launch-cold' -Kind 'cold' -Mode 'settle' -Settle $SettleSeconds
            }
            'launch-warm' {
                Invoke-Scenario -Name 'launch-warm' -Kind 'warm' -TemplateKey 'empty' -Mode 'settle' -Settle $SettleSeconds
            }
            'file-open-5mb' {
                Invoke-Scenario -Name 'file-open-5mb' -Kind 'warm' -TemplateKey 'empty' -Target $big5 -Mode 'file' -Settle $FileSettleSeconds
            }
            'file-open-20mb' {
                Invoke-Scenario -Name 'file-open-20mb' -Kind 'warm' -TemplateKey 'empty' -Target $big20 -Mode 'file' -Settle $FileSettleSeconds
            }
            'workspace' {
                Write-Host ''
                Write-Host '=== Priming workspace profiles (untimed warm-up launches on the workspace, closed normally) ==='
                foreach ($app in $Apps) {
                    $script:templates['ws-' + $app] = Join-Path $script:work ('templates\primed-ws-' + $app)
                    $uia = ''
                    if ($app -eq 'Aorta') { $uia = $wsName + ', expanded' }
                    [void](New-PrimedTemplate -App $app -Dir $script:templates['ws-' + $app] -Target $wsDir -UiaExpect $uia)
                }
                Invoke-Scenario -Name 'workspace' -Kind 'warm' -TemplateKey 'ws' -Target $wsDir -Mode 'idle' -IdleFrom $IdleFromSeconds -IdleSeconds $IdleSeconds -TrustPath $wsDir
            }
        }
    }
    $script:workSucceeded = $true
} finally {
    if (-not $KeepWork) { Remove-DirQuiet -Dir $script:work } else { Write-Host ("work dir kept: {0}" -f $script:work) }
    [void][BenchNative]::timeEndPeriod(1)
}

# ---------------------------------------------------------------------------------------------------------------------
# Summary + output
# ---------------------------------------------------------------------------------------------------------------------
function Get-Stats {
    param([double[]]$Values)
    $sorted = @($Values | Sort-Object)
    $n = $sorted.Count
    if ($n -eq 0) { return $null }
    $median = 0.0
    if (($n % 2) -eq 1) { $median = [double]$sorted[[int](($n - 1) / 2)] }
    else { $median = ([double]$sorted[[int]($n / 2 - 1)] + [double]$sorted[[int]($n / 2)]) / 2.0 }
    $sum = 0.0
    foreach ($v in $sorted) { $sum += [double]$v }
    return [ordered]@{
        n       = $n
        median  = [math]::Round($median, 3)
        mean    = [math]::Round($sum / $n, 3)
        min     = [math]::Round([double]$sorted[0], 3)
        max     = [math]::Round([double]$sorted[$n - 1], 3)
        samples = @($Values | ForEach-Object { [math]::Round([double]$_, 3) })
    }
}

$scenarioOrder = @($Scenarios)
foreach ($sc in $scenarioOrder) {
    $scSamples = @($script:samples | Where-Object { $_.scenario -eq $sc })
    $summary = [ordered]@{}
    foreach ($a in $Apps) {
        $appSamples = @($scSamples | Where-Object { $_.app -eq $a })
        $metrics = [ordered]@{}
        foreach ($key in $metricUnits.Keys) {
            $vals = @()
            foreach ($s in $appSamples) {
                $v = $s[$key]
                if ($null -ne $v) { $vals += [double]$v }
            }
            if ($vals.Count -gt 0) {
                $st = Get-Stats -Values ([double[]]$vals)
                $st['unit'] = $metricUnits[$key]
                $metrics[$key] = $st
            }
        }
        $summary[$a] = $metrics
    }
    $result.scenarios[$sc] = [ordered]@{
        description = $scenarioDescriptions[$sc]
        samples     = @($scSamples)
        summary     = $summary
    }
}
$result.failures = $script:failures.ToArray()
$result['samples'] = $script:samples.ToArray()
$result.durationSeconds = [math]::Round($totalClock.Elapsed.TotalSeconds, 1)

[void](New-Item -ItemType Directory -Force -Path $OutDir)
$jsonPath = Join-Path $OutDir 'results.json'
[IO.File]::WriteAllText($jsonPath, ($result | ConvertTo-Json -Depth 14), $script:Utf8NoBom)
Write-Host ''
Write-Host ("written: {0}" -f $jsonPath)
try { if (Test-Path -LiteralPath $script:samplesLog) { Remove-Item -LiteralPath $script:samplesLog -Force } } catch { }

if (-not $NoRawCsv) {
    $columns = @('scenario', 'app', 'iteration', 'order', 'target', 'mode', 'windowMs', 'titledMs', 'responsiveMs', 'targetTitleMs', 'uiaSeenMs', 'fileReadyMs', 'readyMs', 'cpuAtReadySec', 'settleAtMs', 'idleStartActualMs', 'idleEndActualMs', 'idleCpuPct', 'peakWorkingSetMiB', 'peakPrivateMiB', 'sumProcessPeakWorkingSetMiB', 'sumProcessPeakPrivateMiB', 'endWorkingSetMiB', 'endPrivateMiB', 'processCountEnd', 'quitMs', 'quitTimedOut', 'profileMiB', 'hostCpuLoadPctBefore', 'hostCpuLoadPctAfter', 'hostFreeMemMBBefore', 'hostFreeMemMBAfter', 'windowTitleAtShow', 'finalTitle')
    $rows = @()
    foreach ($s in $script:samples) {
        $o = [ordered]@{}
        foreach ($c in $columns) { $o[$c] = $s[$c] }
        $rows += [pscustomobject]$o
    }
    $csvPath = Join-Path $OutDir 'samples.csv'
    if ($rows.Count -gt 0) { $rows | Export-Csv -NoTypeInformation -Encoding UTF8 -Path $csvPath }
    Write-Host ("written: {0}" -f $csvPath)
}

# Console summary
Write-Host ''
foreach ($sc in $scenarioOrder) {
    Write-Host ("--- {0} (median) ---" -f $sc)
    $keys = @('windowMs', 'fileReadyMs', 'readyMs', 'cpuAtReadySec', 'idleCpuPct', 'peakWorkingSetMiB', 'endWorkingSetMiB', 'endPrivateMiB', 'quitMs')
    $header = '{0,-24}' -f 'metric'
    foreach ($a in $Apps) { $header += ('{0,16}' -f $a) }
    Write-Host $header
    foreach ($k in $keys) {
        $line = '{0,-24}' -f $k
        $any = $false
        foreach ($a in $Apps) {
            $m = $result.scenarios[$sc].summary[$a]
            if ($m -and $m.Contains($k)) { $line += ('{0,16}' -f $m[$k].median); $any = $true } else { $line += ('{0,16}' -f '-') }
        }
        if ($any) { Write-Host $line }
    }
}
Write-Host ''
if ($script:failures.Count -gt 0) {
    Write-Host ("FAILURES: {0}" -f $script:failures.Count)
    foreach ($f in $script:failures) { Write-Host ("  [{0} iter {1} {2}] {3}" -f $f.scenario, $f.iteration, $f.app, $f.message) }
    exit 1
}
Write-Host ("done in {0:N1} s, no failures" -f $totalClock.Elapsed.TotalSeconds)
exit 0
