#requires -Version 5.1
<#
AortaUiDriver.ps1 - reusable driver for the native Aorta window (Blood UI host, D3D).

Every input function posts messages to the window handle of the process this driver started:
WM_KEYDOWN/WM_KEYUP (or WM_SYSKEYDOWN/UP), WM_CHAR, WM_MOUSEMOVE, WM_LBUTTONDOWN/UP, WM_MOUSEWHEEL.
It never calls SendInput, never sets foreground/focus and never moves the real mouse. Observation is
UI Automation (read-only Value/Toggle/Invoke patterns + posted clicks), PrintWindow(flag 2) PNGs and
files on disk. Stop-AortaApp only ever touches the Process object it started.

See README.md in this folder for the host message contract and for the Ctrl-shortcut limitation:
the host reads GetKeyState(), which posted messages never change. The -Modifiers switch exists only
to demonstrate that; scenarios use the --script hook for Ctrl chords.

Dot-source this file, then use the exported Aorta* functions. Desktop launches require the
explicit opt-in from Guard-DesktopUiSmoke.ps1 (AORTA_UI_SMOKE_OPT_IN=1); Start-AortaApp
fails with the opt-in instructions otherwise.
#>

. (Join-Path $PSScriptRoot 'Guard-DesktopUiSmoke.ps1')

Add-Type -AssemblyName UIAutomationClient
Add-Type -AssemblyName UIAutomationTypes
Add-Type -AssemblyName System.Drawing

if (-not ('AortaUiNative' -as [type])) {
    Add-Type @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;

public static class AortaUiNative
{
    public delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);

    [StructLayout(LayoutKind.Sequential)]
    public struct RECT { public int Left, Top, Right, Bottom; }

    [StructLayout(LayoutKind.Sequential)]
    public struct POINT { public int X, Y; }

    [DllImport("user32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    public static extern bool PostMessageW(IntPtr hWnd, uint msg, IntPtr wParam, IntPtr lParam);

    [DllImport("user32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    private static extern IntPtr SendMessageTimeoutW(IntPtr hWnd, uint msg, IntPtr wParam, IntPtr lParam, uint flags, uint timeout, out IntPtr result);

    [DllImport("user32.dll")]
    private static extern bool EnumWindows(EnumWindowsProc cb, IntPtr lParam);

    [DllImport("user32.dll")]
    public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint pid);

    [DllImport("user32.dll")]
    public static extern bool IsWindowVisible(IntPtr hWnd);

    [DllImport("user32.dll")]
    public static extern bool IsWindow(IntPtr hWnd);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern int GetClassNameW(IntPtr hWnd, StringBuilder sb, int max);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern int GetWindowTextW(IntPtr hWnd, StringBuilder sb, int max);

    [DllImport("user32.dll")]
    public static extern bool GetWindowRect(IntPtr hWnd, out RECT rect);

    [DllImport("user32.dll")]
    public static extern bool GetClientRect(IntPtr hWnd, out RECT rect);

    [DllImport("user32.dll")]
    public static extern bool ClientToScreen(IntPtr hWnd, ref POINT pt);

    [DllImport("user32.dll")]
    public static extern bool ScreenToClient(IntPtr hWnd, ref POINT pt);

    [DllImport("user32.dll")]
    public static extern uint MapVirtualKeyW(uint code, uint mapType);

    [DllImport("user32.dll")]
    public static extern short GetAsyncKeyState(int vk);

    [DllImport("user32.dll")]
    public static extern uint GetDpiForWindow(IntPtr hWnd);

    [DllImport("user32.dll")]
    public static extern bool PrintWindow(IntPtr hWnd, IntPtr hdc, uint flags);

    [DllImport("user32.dll")]
    public static extern IntPtr GetForegroundWindow();

    [DllImport("kernel32.dll")]
    public static extern uint GetCurrentThreadId();

    [DllImport("user32.dll", SetLastError = true)]
    public static extern bool AttachThreadInput(uint idAttach, uint idAttachTo, bool fAttach);

    [DllImport("user32.dll", SetLastError = true)]
    public static extern bool GetKeyboardState(byte[] state);

    [DllImport("user32.dll", SetLastError = true)]
    public static extern bool SetKeyboardState(byte[] state);

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct STARTUPINFO
    {
        public int cb;
        public string lpReserved;
        public string lpDesktop;
        public string lpTitle;
        public int dwX, dwY, dwXSize, dwYSize, dwXCountChars, dwYCountChars, dwFillAttribute, dwFlags;
        public short wShowWindow;
        public short cbReserved2;
        public IntPtr lpReserved2;
        public IntPtr hStdInput, hStdOutput, hStdError;
    }

    [StructLayout(LayoutKind.Sequential)]
    public struct PROCESS_INFORMATION
    {
        public IntPtr hProcess, hThread;
        public uint dwProcessId, dwThreadId;
    }

    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    private static extern bool CreateProcessW(string app, StringBuilder cmd, IntPtr pa, IntPtr ta, bool inherit, uint flags, IntPtr env, string cwd, ref STARTUPINFO si, out PROCESS_INFORMATION pi);

    [DllImport("kernel32.dll")]
    private static extern bool CloseHandle(IntPtr h);

    // Creates the process with STARTF_USESHOWWINDOW + SW_SHOWNOACTIVATE so the host's first
    // ShowWindow(SW_SHOW) does not activate the window or take foreground focus from the user.
    public static int StartNoActivate(string exe, string args, string cwd, IntPtr env)
    {
        STARTUPINFO si = new STARTUPINFO();
        si.cb = Marshal.SizeOf(typeof(STARTUPINFO));
        si.dwFlags = 1;            // STARTF_USESHOWWINDOW
        si.wShowWindow = 4;        // SW_SHOWNOACTIVATE
        PROCESS_INFORMATION pi;
        StringBuilder cmd = new StringBuilder();
        cmd.Append('"').Append(exe).Append('"');
        if (!string.IsNullOrEmpty(args)) cmd.Append(' ').Append(args);
        if (!CreateProcessW(exe, cmd, IntPtr.Zero, IntPtr.Zero, false, 0x400 /* CREATE_UNICODE_ENVIRONMENT */, env, cwd, ref si, out pi))
            return -Marshal.GetLastWin32Error();
        int pid = (int)pi.dwProcessId;
        CloseHandle(pi.hThread);
        CloseHandle(pi.hProcess);
        return pid;
    }

    public static string ClassName(IntPtr h)
    {
        StringBuilder sb = new StringBuilder(256);
        GetClassNameW(h, sb, sb.Capacity);
        return sb.ToString();
    }

    public static string WindowText(IntPtr h)
    {
        StringBuilder sb = new StringBuilder(1024);
        GetWindowTextW(h, sb, sb.Capacity);
        return sb.ToString();
    }

    // Top-level windows owned by pid, largest first. className "" accepts any class.
    public static IntPtr[] WindowsOfProcess(uint pid, string className, bool visibleOnly)
    {
        List<IntPtr> found = new List<IntPtr>();
        EnumWindows(delegate(IntPtr h, IntPtr l)
        {
            uint wpid;
            GetWindowThreadProcessId(h, out wpid);
            if (wpid != pid) return true;
            if (visibleOnly && !IsWindowVisible(h)) return true;
            if (!string.IsNullOrEmpty(className) && ClassName(h) != className) return true;
            found.Add(h);
            return true;
        }, IntPtr.Zero);
        found.Sort(delegate(IntPtr a, IntPtr b)
        {
            RECT ra = new RECT();
            RECT rb = new RECT();
            GetWindowRect(a, out ra);
            GetWindowRect(b, out rb);
            long aa = (long)(ra.Right - ra.Left) * (long)(ra.Bottom - ra.Top);
            long ab = (long)(rb.Right - rb.Left) * (long)(rb.Bottom - rb.Top);
            return ab.CompareTo(aa);
        });
        return found.ToArray();
    }

    // Round-trip barrier: a sent (not posted) WM_NULL is handled by the target UI thread after the
    // messages posted before it have been drained from its queue. Returns false on timeout.
    public static bool Flush(IntPtr hWnd)
    {
        IntPtr result;
        IntPtr ok = SendMessageTimeoutW(hWnd, 0u, IntPtr.Zero, IntPtr.Zero, 2u, 2000u, out result);
        return ok != IntPtr.Zero;
    }
}

// Machine-wide run lock: one named mutex held by a dedicated owning thread for the whole time an
// editor session started by a UI test is alive. A second UI run waits for it instead of starting a
// second window that could fight over keyboard focus. The OS releases a mutex whose owning thread
// dies, so a crashed or killed test run never leaves the lock stuck: the next waiter gets
// AbandonedMutexException, treats the lock as acquired and reports "recovered-after-crash".
public static class AortaUiRunLock
{
    private static readonly object Gate = new object();
    private static readonly ManualResetEventSlim AcquireRequest = new ManualResetEventSlim(false);
    private static readonly ManualResetEventSlim ReleaseRequest = new ManualResetEventSlim(false);
    private static readonly ManualResetEventSlim AcquireDone = new ManualResetEventSlim(false);
    private static readonly ManualResetEventSlim ReleaseDone = new ManualResetEventSlim(false);
    private static Thread _owner;
    private static string _name;
    private static int _timeoutMs;
    private static bool _acqOk;
    private static bool _abandoned;
    private static string _acqError = "";

    private static void OwnerLoop()
    {
        while (true)
        {
            AcquireRequest.Wait();
            AcquireRequest.Reset();
            _acqOk = false;
            _abandoned = false;
            _acqError = "";
            Mutex m = null;
            try
            {
                m = new Mutex(false, _name);
                bool ok;
                try
                {
                    ok = m.WaitOne(_timeoutMs);
                }
                catch (AbandonedMutexException)
                {
                    // The previous owner died without releasing (crash, kill, logoff): we now own it.
                    ok = true;
                    _abandoned = true;
                }
                if (ok)
                {
                    _acqOk = true;
                }
                else
                {
                    _acqError = "timed out after " + _timeoutMs + " ms waiting for " + _name;
                    m.Dispose();
                    m = null;
                }
            }
            catch (Exception ex)
            {
                _acqError = ex.GetType().Name + ": " + ex.Message;
                if (m != null) { try { m.Dispose(); } catch { } }
                m = null;
            }
            AcquireDone.Set();
            if (!_acqOk) continue;
            // Keep this thread alive and owning the mutex until release is requested. If the process
            // crashes here, Windows marks the mutex abandoned and the next waiter takes it over.
            ReleaseRequest.Wait();
            ReleaseRequest.Reset();
            try { m.ReleaseMutex(); } catch { }
            try { m.Dispose(); } catch { }
            ReleaseDone.Set();
        }
    }

    public static string Acquire(string name, int timeoutMs)
    {
        lock (Gate)
        {
            if (_owner == null)
            {
                _owner = new Thread(OwnerLoop);
                _owner.IsBackground = true;
                _owner.Name = "AortaUiRunLock";
                _owner.Start();
            }
            _name = name;
            _timeoutMs = timeoutMs;
            AcquireDone.Reset();
            AcquireRequest.Set();
            AcquireDone.Wait();
            if (!_acqOk) throw new TimeoutException("UI run lock not acquired: " + _acqError);
            return _abandoned ? "recovered-after-crash" : "acquired";
        }
    }

    public static void Release()
    {
        lock (Gate)
        {
            if (_owner == null) return;
            ReleaseDone.Reset();
            ReleaseRequest.Set();
            ReleaseDone.Wait();
        }
    }
}
'@
}

# ---------------------------------------------------------------------------------------------
# Small utilities
# ---------------------------------------------------------------------------------------------

function Join-UiArguments {
    param([string[]]$Arguments = @())
    $parts = New-Object System.Collections.Generic.List[string]
    foreach ($arg in $Arguments) {
        if ($null -eq $arg) { continue }
        if ($arg.Length -gt 0 -and $arg -notmatch '[\s"]') { [void]$parts.Add($arg); continue }
        $sb = New-Object System.Text.StringBuilder
        [void]$sb.Append('"')
        $bs = 0
        foreach ($ch in $arg.ToCharArray()) {
            if ($ch -eq '\') { $bs++; continue }
            if ($ch -eq '"') {
                [void]$sb.Append('\', ($bs * 2 + 1))
                [void]$sb.Append('"')
                $bs = 0
                continue
            }
            if ($bs -gt 0) { [void]$sb.Append('\', $bs); $bs = 0 }
            [void]$sb.Append($ch)
        }
        if ($bs -gt 0) { [void]$sb.Append('\', ($bs * 2)) }
        [void]$sb.Append('"')
        [void]$parts.Add($sb.ToString())
    }
    return ($parts -join ' ')
}

function Post-UiMessage {
    param($Session, [uint32]$Message, [long]$WParam = 0, [long]$LParam = 0, [string]$What = '')
    if ($null -eq $Session.Hwnd -or $Session.Hwnd -eq [IntPtr]::Zero) { throw 'Session has no window handle.' }
    if ($Session.Process.HasExited) { throw "Cannot post $What (0x$('{0:X4}' -f $Message)): process $($Session.Pid) has exited." }
    $ok = [AortaUiNative]::PostMessageW($Session.Hwnd, $Message, [IntPtr]$WParam, [IntPtr]$LParam)
    if (-not $ok) {
        $err = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
        throw "PostMessage(0x$('{0:X4}' -f $Message), $What) failed for hwnd $($Session.Hwnd): Win32 error $err"
    }
}

function Get-UiKeyInfo {
    param([Parameter(Mandatory)][string]$Key)
    $table = @{
        'enter' = @(0x0D, $false); 'return' = @(0x0D, $false)
        'tab' = @(0x09, $false); 'escape' = @(0x1B, $false); 'esc' = @(0x1B, $false)
        'backspace' = @(0x08, $false); 'bs' = @(0x08, $false)
        'delete' = @(0x2E, $true); 'del' = @(0x2E, $true); 'insert' = @(0x2D, $true); 'ins' = @(0x2D, $true)
        'up' = @(0x26, $true); 'down' = @(0x28, $true); 'left' = @(0x25, $true); 'right' = @(0x27, $true)
        'home' = @(0x24, $true); 'end' = @(0x23, $true)
        'pageup' = @(0x21, $true); 'pgup' = @(0x21, $true); 'prior' = @(0x21, $true)
        'pagedown' = @(0x22, $true); 'pgdn' = @(0x22, $true); 'next' = @(0x22, $true)
        'space' = @(0x20, $false)
        'f1' = @(0x70, $false); 'f2' = @(0x71, $false); 'f3' = @(0x72, $false); 'f4' = @(0x73, $false)
        'f5' = @(0x74, $false); 'f6' = @(0x75, $false); 'f7' = @(0x76, $false); 'f8' = @(0x77, $false)
        'f9' = @(0x78, $false); 'f10' = @(0x79, $false); 'f11' = @(0x7A, $false); 'f12' = @(0x7B, $false)
    }
    $k = $Key.Trim()
    $lk = $k.ToLowerInvariant()
    if ($table.ContainsKey($lk)) {
        $e = $table[$lk]
        return [pscustomobject]@{ Vk = [int]$e[0]; Extended = [bool]$e[1]; Name = $k }
    }
    if ($lk -match '^0x([0-9a-f]{1,4})$') {
        return [pscustomobject]@{ Vk = [Convert]::ToInt32($Matches[1], 16); Extended = $false; Name = $k }
    }
    if ($k.Length -eq 1) {
        $c = [int][char]($k.ToUpperInvariant()[0])
        if (($c -ge 0x30 -and $c -le 0x39) -or ($c -ge 0x41 -and $c -le 0x5A)) {
            return [pscustomobject]@{ Vk = $c; Extended = $false; Name = $k.ToUpperInvariant() }
        }
    }
    throw "Unknown key name '$Key'. Use Enter, Tab, Escape, Backspace, Delete, Insert, arrows, Home, End, PageUp, PageDown, Space, F1..F12, A..Z, 0..9 or 0xNN."
}

function Get-UiModifierInfo {
    param([Parameter(Mandatory)][string]$Modifier)
    switch ($Modifier.Trim().ToLowerInvariant()) {
        'ctrl'    { return [pscustomobject]@{ Vk = 0xA2; Name = 'Ctrl' } }
        'control' { return [pscustomobject]@{ Vk = 0xA2; Name = 'Ctrl' } }
        'shift'   { return [pscustomobject]@{ Vk = 0xA0; Name = 'Shift' } }
        'alt'     { return [pscustomobject]@{ Vk = 0xA4; Name = 'Alt' } }
        'win'     { return [pscustomobject]@{ Vk = 0x5B; Name = 'Win' } }
    }
    throw "Unknown modifier '$Modifier'. Use Ctrl, Shift, Alt or Win."
}

function Get-UiKeyLParam {
    param([int]$Vk, [bool]$Extended = $false, [bool]$Repeat = $false, [bool]$KeyUp = $false, [bool]$AltContext = $false)
    $scan = [int]([AortaUiNative]::MapVirtualKeyW([uint32]$Vk, 0) -band 0xFF)
    [long]$lp = 1 -bor ($scan -shl 16)
    if ($Extended) { $lp = $lp -bor (1L -shl 24) }
    if ($AltContext) { $lp = $lp -bor (1L -shl 29) }
    if ($Repeat -or $KeyUp) { $lp = $lp -bor (1L -shl 30) }
    if ($KeyUp) { $lp = $lp -bor (1L -shl 31) }
    return $lp
}

# ---------------------------------------------------------------------------------------------
# Process and window lifecycle
# ---------------------------------------------------------------------------------------------

# Machine-wide named run lock. Only one UI run may have an editor session alive at a time, so two
# suites (or two agents, or two users on this PC) never fight over keyboard focus. The lock is a
# Global\ named mutex owned by a dedicated thread inside AortaUiRunLock; Start-AortaApp takes it
# before launching the app and Stop-AortaApp releases it once the app has exited. It is never held
# between cases. If a run crashes or is killed, Windows abandons the mutex and the next waiter takes
# it over (AortaUiRunLock reports "recovered-after-crash"), so the lock can never stay stuck.
$script:AortaUiRunLockName = 'Global\AortaUiSmokeRunLock.v1'
$script:AortaUiRunLockDepth = 0
$script:AortaUiRunLockDefaultWaitMs = 600000

function Enter-AortaUiRunLock {
    <#
    Takes the machine-wide UI run lock, waiting up to $TimeoutMs (default 10 minutes, or
    $env:AORTA_UI_LOCK_TIMEOUT_MS). Nested calls in one run just raise a depth counter.
    Returns 'acquired', 'already-held' or 'recovered-after-crash'.
    #>
    param([int]$TimeoutMs = 0, [string]$Name = '')
    if ($TimeoutMs -le 0) {
        $TimeoutMs = $script:AortaUiRunLockDefaultWaitMs
        if ($env:AORTA_UI_LOCK_TIMEOUT_MS) {
            $parsed = 0
            if ([int]::TryParse([string]$env:AORTA_UI_LOCK_TIMEOUT_MS, [ref]$parsed) -and $parsed -gt 0) { $TimeoutMs = $parsed }
        }
    }
    if (-not $Name) { $Name = $script:AortaUiRunLockName }
    if ($script:AortaUiRunLockDepth -gt 0) {
        $script:AortaUiRunLockDepth++
        return 'already-held'
    }
    $waitSw = [System.Diagnostics.Stopwatch]::StartNew()
    $state = [AortaUiRunLock]::Acquire($Name, $TimeoutMs)
    $waitSw.Stop()
    $script:AortaUiRunLockDepth = 1
    if ($state -eq 'recovered-after-crash') {
        Write-Verbose ("UI run lock '{0}' was abandoned by a crashed run; took it over after {1} ms." -f $Name, $waitSw.ElapsedMilliseconds)
    } elseif ($waitSw.ElapsedMilliseconds -ge 250) {
        Write-Verbose ("UI run lock '{0}' acquired after waiting {1} ms for another UI run." -f $Name, $waitSw.ElapsedMilliseconds)
    }
    return $state
}

function Exit-AortaUiRunLock {
    <# Releases one level of the machine-wide UI run lock; the mutex is freed when the depth reaches 0. #>
    if ($script:AortaUiRunLockDepth -le 0) { return $false }
    $script:AortaUiRunLockDepth--
    if ($script:AortaUiRunLockDepth -eq 0) { [AortaUiRunLock]::Release() }
    return $true
}

function Get-AortaUiRunLockDepth {
    <# Number of live editor sessions this run holds the machine-wide UI run lock for (0 = not held). #>
    return $script:AortaUiRunLockDepth
}

function Start-AortaApp {
    <#
    Starts $Exe with $Arguments (quoted by Join-UiArguments, no shell), waits for a visible top-level
    window of $WindowClass owned by that process and returns a session object. If the process exits
    or no window appears within $TimeoutMs, the started process is killed before throwing.
    #>
    param(
        [Parameter(Mandatory)][string]$Exe,
        [string[]]$Arguments = @(),
        [string]$WorkingDirectory,
        [int]$TimeoutMs = 15000,
        [string]$WindowClass = 'BloodUiWindowClass',
        [hashtable]$Environment,
        [int]$ReadyTimeoutMs = 2500,
        [switch]$NoReadyWait,
        [switch]$NoActivate
    )
    # Never open an editor window by accident: every launch through this driver needs the opt-in.
    Assert-AortaUiSmokeOptIn
    if (-not (Test-Path -LiteralPath $Exe -PathType Leaf)) { throw "Executable not found: $Exe" }
    $exePath = (Resolve-Path -LiteralPath $Exe).Path
    if (-not $WorkingDirectory) { $WorkingDirectory = Split-Path -Parent $exePath }
    if (-not (Test-Path -LiteralPath $WorkingDirectory -PathType Container)) { throw "Working directory not found: $WorkingDirectory" }
    $workDirPath = (Resolve-Path -LiteralPath $WorkingDirectory).Path

    # Every launch gets its own data folder, so tests never see each other's session or touch the
    # user's real one. Pass AORTA_DATA_DIR in $Environment to keep a session between launches.
    $dataDir = $null
    $Environment = if ($Environment) { $Environment.Clone() } else { @{} }
    if (-not $Environment.ContainsKey('AORTA_DATA_DIR')) {
        $dataDir = Join-Path ([IO.Path]::GetTempPath()) ("aorta-uitest-data-" + [guid]::NewGuid().ToString('N'))
        [void](New-Item -ItemType Directory -Path $dataDir)
        $Environment['AORTA_DATA_DIR'] = $dataDir
    }

    # Wait for any other UI run to finish before this one launches an editor window. Held until
    # Stop-AortaApp sees this session's process exit (or this process dies, which releases it).
    [void](Enter-AortaUiRunLock)
    $proc = $null
    try {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $exePath
    $psi.Arguments = Join-UiArguments -Arguments $Arguments
    $psi.WorkingDirectory = $workDirPath
    $psi.UseShellExecute = $false

    if ($NoActivate) {
        # Launch with SW_SHOWNOACTIVATE: the host's first ShowWindow(SW_SHOW) uses this value
        # instead, so the window appears without being activated and the user's foreground stays.
        $envPtr = [IntPtr]::Zero
        try {
            if ($Environment) {
                $vars = @{}
                foreach ($entry in [Environment]::GetEnvironmentVariables().GetEnumerator()) { $vars[[string]$entry.Key] = [string]$entry.Value }
                foreach ($key in $Environment.Keys) { $vars[[string]$key] = [string]$Environment[$key] }
                $sb = New-Object System.Text.StringBuilder
                foreach ($name in ($vars.Keys | Sort-Object -CaseSensitive)) {
                    $sb.Append($name).Append('=').Append($vars[$name]).Append([char]0) | Out-Null
                }
                $sb.Append([char]0) | Out-Null
                $envPtr = [Runtime.InteropServices.Marshal]::StringToHGlobalUni($sb.ToString())
            }
            $pidValue = [AortaUiNative]::StartNoActivate($exePath, $psi.Arguments, $workDirPath, $envPtr)
        } finally {
            if ($envPtr -ne [IntPtr]::Zero) { [Runtime.InteropServices.Marshal]::FreeHGlobal($envPtr) }
        }
        if ($pidValue -lt 0) { throw "CreateProcessW failed for $exePath : Win32 error $(-$pidValue)" }
        $proc = [System.Diagnostics.Process]::GetProcessById($pidValue)
    } else {
        if ($Environment) {
            foreach ($key in $Environment.Keys) { $psi.EnvironmentVariables[[string]$key] = [string]$Environment[$key] }
        }
        $proc = [System.Diagnostics.Process]::Start($psi)
        if ($null -eq $proc) { throw "Could not start $exePath" }
    }
    } catch {
        if ($null -ne $proc) { try { if (-not $proc.HasExited) { $proc.Kill(); [void]$proc.WaitForExit(3000) } } catch { } }
        [void](Exit-AortaUiRunLock)
        if ($dataDir) { Remove-Item -LiteralPath $dataDir -Recurse -Force -ErrorAction SilentlyContinue }
        throw
    }

    $session = [pscustomobject]@{
        Process   = $proc
        Pid       = $proc.Id
        Hwnd      = [IntPtr]::Zero
        Exe       = $exePath
        Arguments = @($Arguments)
        WorkDir   = $workDirPath
        DataDir   = $dataDir
        Title     = ''
        Class     = ''
        StartedAt = (Get-Date)
        LockHeld  = $true
    }

    try {
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        while ($sw.ElapsedMilliseconds -lt $TimeoutMs) {
            if ($proc.HasExited) {
                $code = $null
                try { $code = $proc.ExitCode } catch { }
                throw "Process exited (code $code) before a visible window of class '$WindowClass' appeared. Arguments: $($psi.Arguments)"
            }
            $wins = [AortaUiNative]::WindowsOfProcess([uint32]$proc.Id, $WindowClass, $true)
            if ($wins.Length -gt 0) {
                $session.Hwnd = $wins[0]
                $session.Title = [AortaUiNative]::WindowText($session.Hwnd)
                $session.Class = [AortaUiNative]::ClassName($session.Hwnd)
                break
            }
            Start-Sleep -Milliseconds 40
        }
        if ($session.Hwnd -eq [IntPtr]::Zero) {
            throw "Timed out after $TimeoutMs ms waiting for a visible window of class '$WindowClass' (pid $($proc.Id))."
        }
        if (-not $NoReadyWait) {
            # Best effort: wait until the first accessibility frame exists so UIA reads are not empty.
            $ready = [System.Diagnostics.Stopwatch]::StartNew()
            while ($ready.ElapsedMilliseconds -lt $ReadyTimeoutMs) {
                try {
                    $root = [System.Windows.Automation.AutomationElement]::FromHandle($session.Hwnd)
                    $child = [System.Windows.Automation.TreeWalker]::RawViewWalker.GetFirstChild($root)
                    if ($null -ne $child) { break }
                } catch { }
                if ($proc.HasExited) { break }
                Start-Sleep -Milliseconds 40
            }
            Start-Sleep -Milliseconds 60
        }
    } catch {
        try { if (-not $proc.HasExited) { $proc.Kill(); [void]$proc.WaitForExit(3000) } } catch { }
        $session.LockHeld = $false
        [void](Exit-AortaUiRunLock)
        if ($dataDir) { Remove-Item -LiteralPath $dataDir -Recurse -Force -ErrorAction SilentlyContinue }
        throw
    }
    return $session
}

function Get-AortaWindowInfo {
    param([Parameter(Mandatory)]$Session)
    $p = $Session.Process
    $p.Refresh()
    $alive = -not $p.HasExited
    $info = [ordered]@{
        Pid          = $Session.Pid
        Exited       = (-not $alive)
        ExitCode     = $null
        Hwnd         = $Session.Hwnd
        WindowExists = $false
        Title        = ''
        Class        = ''
        Left = 0; Top = 0; Width = 0; Height = 0
        ClientWidth  = 0
        ClientHeight = 0
        Dpi          = 0
    }
    if (-not $alive) {
        try { $info.ExitCode = $p.ExitCode } catch { }
        return [pscustomobject]$info
    }
    $h = $Session.Hwnd
    if ($h -ne [IntPtr]::Zero -and [AortaUiNative]::IsWindow($h)) {
        $info.WindowExists = $true
        $info.Title = [AortaUiNative]::WindowText($h)
        $info.Class = [AortaUiNative]::ClassName($h)
        $Session.Title = $info.Title
        $wr = New-Object AortaUiNative+RECT
        if ([AortaUiNative]::GetWindowRect($h, [ref]$wr)) {
            $info.Left = $wr.Left; $info.Top = $wr.Top
            $info.Width = $wr.Right - $wr.Left; $info.Height = $wr.Bottom - $wr.Top
        }
        $cr = New-Object AortaUiNative+RECT
        if ([AortaUiNative]::GetClientRect($h, [ref]$cr)) {
            $info.ClientWidth = $cr.Right - $cr.Left; $info.ClientHeight = $cr.Bottom - $cr.Top
        }
        $info.Dpi = [int][AortaUiNative]::GetDpiForWindow($h)
    }
    return [pscustomobject]$info
}

function Sync-AortaWindow {
    <#
    Round-trip barrier after posted messages: Flush() (sent WM_NULL handled on the UI thread) plus
    $SettleMs so the app consumes the posted events it queued and renders the resulting frame.
    #>
    param([Parameter(Mandatory)]$Session, [int]$SettleMs = 70)
    if ($Session.Process.HasExited) { return }
    if ($Session.Hwnd -eq [IntPtr]::Zero) { return }
    [void][AortaUiNative]::Flush($Session.Hwnd)
    if ($SettleMs -gt 0) { Start-Sleep -Milliseconds $SettleMs }
}

function Stop-AortaApp {
    <#
    Ends only the process recorded in $Session.Process. Default: posts WM_CLOSE to the session window,
    waits up to $GraceMs, then kills that same Process object if it is still alive. -NoClose skips the
    graceful attempt; -Force also skips it. Safe to call on an already-exited or already-stopped session.
    #>
    param([Parameter(Mandatory)]$Session, [int]$GraceMs = 1500, [switch]$NoClose, [switch]$Force)
    try {
    $p = $Session.Process
    if ($null -eq $p) { return [pscustomobject]@{ WasRunning = $false; Forced = $false; Stopped = $true; ExitCode = $null; ClosedGracefully = $false } }
    $p.Refresh()
    if ($p.HasExited) {
        $code = $null
        try { $code = $p.ExitCode } catch { }
        return [pscustomobject]@{ WasRunning = $false; Forced = $false; Stopped = $true; ExitCode = $code; ClosedGracefully = $false }
    }
    if (-not $Force -and -not $NoClose -and $Session.Hwnd -ne [IntPtr]::Zero -and [AortaUiNative]::IsWindow($Session.Hwnd)) {
        try { [void][AortaUiNative]::PostMessageW($Session.Hwnd, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero) } catch { }
        if ($p.WaitForExit($GraceMs)) {
            $code = $null
            try { $code = $p.ExitCode } catch { }
            return [pscustomobject]@{ WasRunning = $true; Forced = $false; Stopped = $true; ExitCode = $code; ClosedGracefully = $true }
        }
    }
    $forced = $false
    if (-not $p.HasExited) {
        $forced = $true
        try { $p.Kill() } catch {
            if (-not $p.HasExited) { throw "Failed to stop process $($Session.Pid): $_" }
        }
        [void]$p.WaitForExit(3000)
    }
    $code = $null
    try { $code = $p.ExitCode } catch { }
    return [pscustomobject]@{ WasRunning = $true; Forced = $forced; Stopped = $p.HasExited; ExitCode = $code; ClosedGracefully = $false }
    } finally {
        # Only the folder Start-AortaApp made for this launch, and only once the app has let go of it.
        if ($Session.DataDir -and $null -ne $Session.Process -and $Session.Process.HasExited) {
            Remove-Item -LiteralPath $Session.DataDir -Recurse -Force -ErrorAction SilentlyContinue
        }
        # Let the next UI run in as soon as this session's editor process is really gone.
        if ($Session.PSObject.Properties['LockHeld'] -and $Session.LockHeld -and $null -ne $Session.Process -and $Session.Process.HasExited) {
            $Session.LockHeld = $false
            [void](Exit-AortaUiRunLock)
        }
    }
}

# ---------------------------------------------------------------------------------------------
# Posted input: keys, text, mouse
# ---------------------------------------------------------------------------------------------

function Send-AortaKey {
    <#
    Posts one key press to the session window: WM_KEYDOWN (+ repeat keydowns with lParam bit 30) and
    WM_KEYUP. Named keys produce EV_KEY in the host; a plain letter/digit keydown produces no text
    here (the target's TranslateMessage would add a WM_CHAR) - use Send-AortaText for text.
    -Modifiers posts modifier keydowns around the key, but the host reads GetKeyState(), which posted
    messages do not change; see README.md. Do not rely on -Modifiers for Ctrl chords.
    #>
    param(
        [Parameter(Mandatory)]$Session,
        [Parameter(Mandatory)][string]$Key,
        [int]$Repeat = 1,
        [string[]]$Modifiers = @(),
        [switch]$NoSync,
        [int]$SettleMs = 70
    )
    if ($Repeat -lt 1) { throw 'Repeat must be at least 1.' }
    $info = Get-UiKeyInfo -Key $Key
    $mods = @()
    foreach ($m in $Modifiers) { $mods += (Get-UiModifierInfo -Modifier $m) }
    $hasAlt = @($mods | Where-Object { $_.Name -eq 'Alt' }).Count -gt 0

    foreach ($m in $mods) {
        $lp = Get-UiKeyLParam -Vk $m.Vk
        Post-UiMessage $Session 0x0100 $m.Vk $lp "modifier $($m.Name) down"
    }
    for ($i = 0; $i -lt $Repeat; $i++) {
        $lp = Get-UiKeyLParam -Vk $info.Vk -Extended $info.Extended -Repeat ($i -gt 0) -AltContext $hasAlt
        $msg = if ($hasAlt) { 0x0104 } else { 0x0100 }
        Post-UiMessage $Session $msg $info.Vk $lp "key $($info.Name) down"
    }
    $upLp = Get-UiKeyLParam -Vk $info.Vk -Extended $info.Extended -KeyUp $true -AltContext $hasAlt
    $upMsg = if ($hasAlt) { 0x0105 } else { 0x0101 }
    Post-UiMessage $Session $upMsg $info.Vk $upLp "key $($info.Name) up"
    for ($i = $mods.Count - 1; $i -ge 0; $i--) {
        $m = $mods[$i]
        $lp = Get-UiKeyLParam -Vk $m.Vk -KeyUp $true
        Post-UiMessage $Session 0x0101 $m.Vk $lp "modifier $($m.Name) up"
    }
    if (-not $NoSync) { Sync-AortaWindow -Session $Session -SettleMs $SettleMs }
}

function Send-AortaChord {
    <#
    Posts a modifier chord (for example Ctrl+S, Ctrl+Z, Ctrl+F, Ctrl+Shift+Tab) to the session
    window so the host's GetKeyState()-based modifier check sees the modifiers.

    The host reads GetKeyState(), which posted key messages never change. This function briefly
    attaches the calling thread's input queue to the UI thread of the session's own window (and
    only that window - its handle must belong to $Session.Pid), sets the modifier bits in the
    shared thread keyboard state with SetKeyboardState, posts the key down/up, waits for the UI
    thread to process them (Flush), then restores the previous keyboard state and detaches.
    It never calls SendInput, never touches the foreground window's queue and never moves focus.
    #>
    param(
        [Parameter(Mandatory)]$Session,
        [Parameter(Mandatory)][string]$Key,
        [string[]]$Modifiers = @('ctrl'),
        [switch]$NoSync,
        [int]$SettleMs = 90
    )
    if ($Session.Hwnd -eq [IntPtr]::Zero -or -not [AortaUiNative]::IsWindow($Session.Hwnd)) { throw 'Session has no window.' }
    if ($Session.Process.HasExited) { throw "Cannot send chord: process $($Session.Pid) has exited." }
    $info = Get-UiKeyInfo -Key $Key
    $mods = @()
    foreach ($m in $Modifiers) { $mods += (Get-UiModifierInfo -Modifier $m) }
    $hasAlt = @($mods | Where-Object { $_.Name -eq 'Alt' }).Count -gt 0

    $ownerPid = [uint32]0
    $tid = [AortaUiNative]::GetWindowThreadProcessId($Session.Hwnd, [ref]$ownerPid)
    if ($ownerPid -ne [uint32]$Session.Pid) {
        throw "Refusing to send chord: hwnd $($Session.Hwnd) belongs to pid $ownerPid, not session pid $($Session.Pid)."
    }
    $me = [AortaUiNative]::GetCurrentThreadId()
    if ($tid -eq 0 -or $tid -eq $me) { throw 'Could not determine the UI thread for the session window.' }

    $attached = [AortaUiNative]::AttachThreadInput($me, $tid, $true)
    if (-not $attached) { throw "AttachThreadInput failed: Win32 error $([Runtime.InteropServices.Marshal]::GetLastWin32Error())" }
    $old = New-Object byte[] 256
    try {
        if (-not [AortaUiNative]::GetKeyboardState($old)) { throw "GetKeyboardState failed: Win32 error $([Runtime.InteropServices.Marshal]::GetLastWin32Error())" }
        $state = New-Object byte[] 256
        [Array]::Copy($old, $state, 256)
        foreach ($m in $mods) {
            switch ($m.Name) {
                'Ctrl'  { $state[0x11] = 0x80; $state[0xA2] = 0x80 }
                'Shift' { $state[0x10] = 0x80; $state[0xA0] = 0x80 }
                'Alt'   { $state[0x12] = 0x80; $state[0xA4] = 0x80 }
                'Win'   { $state[0x5B] = 0x80; $state[0x5C] = 0x80 }
            }
        }
        if (-not [AortaUiNative]::SetKeyboardState($state)) { throw "SetKeyboardState failed: Win32 error $([Runtime.InteropServices.Marshal]::GetLastWin32Error())" }
        $downLp = Get-UiKeyLParam -Vk $info.Vk -Extended $info.Extended -AltContext $hasAlt
        $upLp = Get-UiKeyLParam -Vk $info.Vk -Extended $info.Extended -KeyUp $true -AltContext $hasAlt
        $downMsg = if ($hasAlt) { 0x0104 } else { 0x0100 }
        $upMsg = if ($hasAlt) { 0x0105 } else { 0x0101 }
        Post-UiMessage $Session $downMsg $info.Vk $downLp "chord $($Modifiers -join '+')+$($info.Name) down"
        Post-UiMessage $Session $upMsg $info.Vk $upLp "chord $($Modifiers -join '+')+$($info.Name) up"
        if (-not $NoSync) { Sync-AortaWindow -Session $Session -SettleMs $SettleMs }
    } finally {
        # Restore before detaching so the target queue never keeps synthetic modifier state.
        [void][AortaUiNative]::SetKeyboardState($old)
        [void][AortaUiNative]::AttachThreadInput($me, $tid, $false)
    }
}

function Send-AortaText {
    <#
    Posts one WM_CHAR per UTF-16 code unit. Non-BMP scalars travel as their natural surrogate pair;
    the host assembles them (shell_win.c ui_win_decode_wm_char). Printable text only: newlines and
    tabs are not WM_CHAR text for the host (control chars are dropped), so this throws on them -
    use Send-AortaKey Enter / Tab instead.
    #>
    param(
        [Parameter(Mandatory)]$Session,
        [Parameter(Mandatory)][AllowEmptyString()][string]$Text,
        [switch]$NoSync,
        [int]$SettleMs = 70
    )
    foreach ($ch in $Text.ToCharArray()) {
        $code = [int]$ch
        if ($code -lt 0x20 -or $code -eq 0x7F) {
            throw ("Send-AortaText got control character U+{0:X4}; post keys with Send-AortaKey (Enter, Tab) instead." -f $code)
        }
        Post-UiMessage $Session 0x0102 $code 1 'WM_CHAR'
    }
    if (-not $NoSync) { Sync-AortaWindow -Session $Session -SettleMs $SettleMs }
}

function Get-AortaClientPoint {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][int]$X, [Parameter(Mandatory)][int]$Y)
    $pt = New-Object AortaUiNative+POINT
    $pt.X = $X; $pt.Y = $Y
    if (-not [AortaUiNative]::ClientToScreen($Session.Hwnd, [ref]$pt)) { throw 'ClientToScreen failed.' }
    return [pscustomobject]@{ X = $pt.X; Y = $pt.Y }
}

function Get-AortaNodeClientPoint {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)]$Node, [int]$OffsetX = 0, [int]$OffsetY = 0)
    $n = $Node
    $rect = $n.Rect
    if ($null -eq $rect -or $rect.Width -le 0 -or $rect.Height -le 0) { throw "UIA node '$($n.Name)' has an empty bounding rectangle." }
    if ($n.IsOffscreen) { throw "UIA node '$($n.Name)' is offscreen." }
    $pt = New-Object AortaUiNative+POINT
    $pt.X = [int][Math]::Round($rect.X + $rect.Width / 2.0) + $OffsetX
    $pt.Y = [int][Math]::Round($rect.Y + $rect.Height / 2.0) + $OffsetY
    if (-not [AortaUiNative]::ScreenToClient($Session.Hwnd, [ref]$pt)) { throw 'ScreenToClient failed.' }
    return [pscustomobject]@{ X = $pt.X; Y = $pt.Y }
}

function New-UiMouseLParam {
    param([int]$X, [int]$Y)
    [long]$lp = (([long]$Y -band 0xFFFF) -shl 16) -bor ([long]$X -band 0xFFFF)
    return $lp
}

function Send-AortaMouseMove {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][int]$X, [Parameter(Mandatory)][int]$Y, [switch]$NoSync, [int]$SettleMs = 70)
    Post-UiMessage $Session 0x0200 0 (New-UiMouseLParam -X $X -Y $Y) 'WM_MOUSEMOVE'
    if (-not $NoSync) { Sync-AortaWindow -Session $Session -SettleMs $SettleMs }
}

function Send-AortaClick {
    <#
    Left click by posted messages: WM_MOUSEMOVE, WM_LBUTTONDOWN (MK_LBUTTON), WM_LBUTTONUP.
    Target is client pixel (X,Y) or the center of a UIA node (-Node, -NodeName) plus offset.
    #>
    param(
        [Parameter(Mandatory)]$Session,
        [int]$X, [int]$Y,
        $Node, [string]$NodeName, [int]$OffsetX = 0, [int]$OffsetY = 0,
        [switch]$DoubleClick,
        [switch]$NoSync, [int]$SettleMs = 70
    )
    if ($null -ne $Node -or $NodeName) {
        if ($null -eq $Node) { $Node = Find-AortaNode -Session $Session -Name $NodeName }
        $pt = Get-AortaNodeClientPoint -Session $Session -Node $Node -OffsetX $OffsetX -OffsetY $OffsetY
        $X = $pt.X; $Y = $pt.Y
    } elseif (-not ($PSBoundParameters.ContainsKey('X') -and $PSBoundParameters.ContainsKey('Y'))) {
        throw 'Send-AortaClick needs -X and -Y, or -Node / -NodeName.'
    }
    $lp = New-UiMouseLParam -X $X -Y $Y
    $clicks = 1
    if ($DoubleClick) { $clicks = 2 }
    for ($i = 0; $i -lt $clicks; $i++) {
        Post-UiMessage $Session 0x0200 0 $lp 'WM_MOUSEMOVE'
        Post-UiMessage $Session 0x0201 1 $lp 'WM_LBUTTONDOWN'
        Post-UiMessage $Session 0x0202 0 $lp 'WM_LBUTTONUP'
        if ($i -lt ($clicks - 1)) { Start-Sleep -Milliseconds 45 }
    }
    if (-not $NoSync) { Sync-AortaWindow -Session $Session -SettleMs $SettleMs }
}

function Send-AortaDrag {
    <#
    Left drag by posted messages between two client pixel points: move, down, intermediate moves
    with MK_LBUTTON held, up.
    #>
    param(
        [Parameter(Mandatory)]$Session,
        [Parameter(Mandatory)][int]$FromX, [Parameter(Mandatory)][int]$FromY,
        [Parameter(Mandatory)][int]$ToX, [Parameter(Mandatory)][int]$ToY,
        [int]$Steps = 8, [int]$StepDelayMs = 15,
        [switch]$NoSync, [int]$SettleMs = 70
    )
    if ($Steps -lt 1) { throw 'Steps must be at least 1.' }
    Post-UiMessage $Session 0x0200 0 (New-UiMouseLParam -X $FromX -Y $FromY) 'WM_MOUSEMOVE (drag start)'
    Post-UiMessage $Session 0x0201 1 (New-UiMouseLParam -X $FromX -Y $FromY) 'WM_LBUTTONDOWN (drag)'
    for ($i = 1; $i -le $Steps; $i++) {
        $t = $i / [double]$Steps
        $x = [int][Math]::Round($FromX + ($ToX - $FromX) * $t)
        $y = [int][Math]::Round($FromY + ($ToY - $FromY) * $t)
        Post-UiMessage $Session 0x0200 1 (New-UiMouseLParam -X $x -Y $y) 'WM_MOUSEMOVE (drag)'
        if ($StepDelayMs -gt 0) { Start-Sleep -Milliseconds $StepDelayMs }
    }
    Post-UiMessage $Session 0x0202 0 (New-UiMouseLParam -X $ToX -Y $ToY) 'WM_LBUTTONUP (drag end)'
    if (-not $NoSync) { Sync-AortaWindow -Session $Session -SettleMs $SettleMs }
}

function Send-AortaWheel {
    <#
    Posts WM_MOUSEWHEEL. $Delta is in wheel units (120 = one notch up / away from the user, -120 =
    one notch down). wParam carries the signed delta in its high word; lParam carries screen
    coordinates of the client point (X,Y) (default: client center), as Win32 expects.
    #>
    param(
        [Parameter(Mandatory)]$Session,
        [int]$Delta,
        [int]$Notches,
        [int]$X, [int]$Y,
        [switch]$NoSync, [int]$SettleMs = 70
    )
    if ($PSBoundParameters.ContainsKey('Notches')) {
        if ($PSBoundParameters.ContainsKey('Delta')) { throw 'Give -Delta or -Notches, not both.' }
        $Delta = 120 * $Notches
    }
    if (-not $PSBoundParameters.ContainsKey('Delta')) { throw 'Send-AortaWheel needs -Delta or -Notches.' }
    if (-not ($PSBoundParameters.ContainsKey('X') -and $PSBoundParameters.ContainsKey('Y'))) {
        $cr = New-Object AortaUiNative+RECT
        [void][AortaUiNative]::GetClientRect($Session.Hwnd, [ref]$cr)
        $X = [int](($cr.Right - $cr.Left) / 2); $Y = [int](($cr.Bottom - $cr.Top) / 2)
    }
    $screen = Get-AortaClientPoint -Session $Session -X $X -Y $Y
    [long]$wp = ([long]($Delta -band 0xFFFF)) -shl 16
    $lp = New-UiMouseLParam -X $screen.X -Y $screen.Y
    Post-UiMessage $Session 0x020A $wp $lp 'WM_MOUSEWHEEL'
    if (-not $NoSync) { Sync-AortaWindow -Session $Session -SettleMs $SettleMs }
}

function Get-AortaPhysicalModifiers {
    <# Physical (hardware) modifier state, only to warn when a real key is held during a test. #>
    $out = @()
    if (([AortaUiNative]::GetAsyncKeyState(0x11) -band 0x8000) -ne 0) { $out += 'Ctrl' }
    if (([AortaUiNative]::GetAsyncKeyState(0x10) -band 0x8000) -ne 0) { $out += 'Shift' }
    if (([AortaUiNative]::GetAsyncKeyState(0x12) -band 0x8000) -ne 0) { $out += 'Alt' }
    return $out
}

# ---------------------------------------------------------------------------------------------
# UI Automation
# ---------------------------------------------------------------------------------------------

function Get-UiNodeFromElement {
    param([Parameter(Mandatory)]$Element, [int]$Index = -1, [int]$Depth = 0)
    $c = $Element.Current
    $type = $c.ControlType.ProgrammaticName -replace '^ControlType\.', ''
    $rect = $c.BoundingRectangle
    $x = 0.0; $y = 0.0; $w = 0.0; $h = 0.0
    if (-not $rect.IsEmpty) { $x = $rect.X; $y = $rect.Y; $w = $rect.Width; $h = $rect.Height }
    $patterns = New-Object System.Collections.Generic.List[string]
    $toggle = $null
    $value = $null
    $invoke = $null
    try { $invoke = $Element.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern); if ($null -ne $invoke) { [void]$patterns.Add('Invoke') } } catch { }
    try {
        $tp = $Element.GetCurrentPattern([System.Windows.Automation.TogglePattern]::Pattern)
        if ($null -ne $tp) {
            [void]$patterns.Add('Toggle')
            $toggle = [string]$tp.Current.ToggleState
        }
    } catch { }
    try {
        $vp = $Element.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern)
        if ($null -ne $vp) {
            [void]$patterns.Add('Value')
            $value = [string]$vp.Current.Value
        }
    } catch { }
    return [pscustomobject]@{
        Index            = $Index
        Depth            = $Depth
        ControlType      = $type
        Name             = [string]$c.Name
        AutomationId     = [string]$c.AutomationId
        ClassName        = [string]$c.ClassName
        IsEnabled        = [bool]$c.IsEnabled
        IsOffscreen      = [bool]$c.IsOffscreen
        HasKeyboardFocus = [bool]$c.HasKeyboardFocus
        Rect             = [pscustomobject]@{ X = $x; Y = $y; Width = $w; Height = $h }
        Patterns         = $patterns.ToArray()
        ToggleState      = $toggle
        Value            = $value
        HelpText         = [string]$c.HelpText
        Element          = $Element
    }
}

function Add-UiTreeChild {
    param($List, $Element, [int]$Depth, [int]$MaxDepth)
    try {
        $info = Get-UiNodeFromElement -Element $Element -Index $List.Count -Depth $Depth
    } catch { return }
    [void]$List.Add($info)
    if ($Depth -ge $MaxDepth) { return }
    $walker = [System.Windows.Automation.TreeWalker]::RawViewWalker
    $child = $null
    try { $child = $walker.GetFirstChild($Element) } catch { return }
    while ($null -ne $child) {
        Add-UiTreeChild -List $List -Element $child -Depth ($Depth + 1) -MaxDepth $MaxDepth
        try { $child = $walker.GetNextSibling($child) } catch { break }
    }
}

function Get-AortaTree {
    <# Returns the current UIA raw-view tree of the session window as a flat array (Depth first). #>
    param([Parameter(Mandatory)]$Session, [int]$MaxDepth = 40)
    if ($Session.Hwnd -eq [IntPtr]::Zero) { throw 'Session has no window handle.' }
    $root = [System.Windows.Automation.AutomationElement]::FromHandle($Session.Hwnd)
    $list = New-Object System.Collections.ArrayList
    Add-UiTreeChild -List $list -Element $root -Depth 0 -MaxDepth $MaxDepth
    return @($list.ToArray())
}

function Format-AortaTree {
    param([Parameter(Mandatory)][AllowEmptyCollection()][object[]]$Tree)
    $sb = New-Object System.Text.StringBuilder
    foreach ($n in $Tree) {
        $indent = '  ' * $n.Depth
        $extra = ''
        if ($n.Patterns.Count -gt 0) { $extra += ' {' + ($n.Patterns -join ',') + '}' }
        if ($null -ne $n.ToggleState) { $extra += " toggle=$($n.ToggleState)" }
        $val = ''
        if ($null -ne $n.Value) {
            $v = $n.Value
            if ($v.Length -gt 60) { $v = $v.Substring(0, 57) + '...' }
            $val = ' value=[' + ($v -replace "`r", '\r' -replace "`n", '\n') + ']'
        }
        $en = ''; if (-not $n.IsEnabled) { $en = ' DISABLED' }
        $off = ''; if ($n.IsOffscreen) { $off = ' OFFSCREEN' }
        [void]$sb.AppendLine(("{0}{1} name=[{2}] rect=({3:0},{4:0} {5:0}x{6:0}){7}{8}{9}{10}" -f $indent, $n.ControlType, $n.Name, $n.Rect.X, $n.Rect.Y, $n.Rect.Width, $n.Rect.Height, $extra, $val, $en, $off))
    }
    return $sb.ToString().TrimEnd()
}

function Find-AortaNode {
    <#
    Finds a UIA node by exact Name, regex Pattern and/or ControlType (e.g. 'Text', 'Edit', 'CheckBox').
    Returns the $Index-th match, or $null with -AllowMissing; otherwise throws with available names.
    #>
    param(
        [Parameter(Mandatory)]$Session,
        [string]$Name,
        [string]$Pattern,
        [string]$ControlType,
        [int]$Index = 0,
        [object[]]$Tree,
        [switch]$AllowMissing
    )
    if ($null -eq $Tree) { $Tree = @(Get-AortaTree -Session $Session) }
    $wantType = ''
    if ($ControlType) { $wantType = ($ControlType -replace '^ControlType\.', '') }
    $hits = @()
    foreach ($n in $Tree) {
        if ($wantType -and ($n.ControlType -ne $wantType)) { continue }
        if ($PSBoundParameters.ContainsKey('Name') -and $null -ne $Name -and ($n.Name -cne $Name)) { continue }
        if ($PSBoundParameters.ContainsKey('Pattern') -and $null -ne $Pattern -and ($n.Name -notmatch $Pattern)) { continue }
        $hits += $n
    }
    if ($hits.Count -le $Index) {
        if ($AllowMissing) { return $null }
        $names = @($Tree | ForEach-Object { $_.Name } | Where-Object { $_ } | Select-Object -Unique)
        $desc = @()
        if ($PSBoundParameters.ContainsKey('Name')) { $desc += "name=[$Name]" }
        if ($PSBoundParameters.ContainsKey('Pattern')) { $desc += "pattern=[$Pattern]" }
        if ($wantType) { $desc += "type=[$wantType]" }
        throw ("UIA node not found ({0}, match #{1} of {2}). Named nodes on screen: {3}" -f ($desc -join ' '), $Index, $hits.Count, ($names -join ' | '))
    }
    return $hits[$Index]
}

function Get-AortaNamedNodes {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$Pattern, [string]$ControlType, [object[]]$Tree)
    if ($null -eq $Tree) { $Tree = @(Get-AortaTree -Session $Session) }
    $wantType = ''
    if ($ControlType) { $wantType = ($ControlType -replace '^ControlType\.', '') }
    $out = @()
    foreach ($n in $Tree) {
        if ($wantType -and ($n.ControlType -ne $wantType)) { continue }
        if ($n.Name -match $Pattern) { $out += $n }
    }
    return $out
}

function Invoke-AortaNode {
    <#
    Activates a node through its own UIA provider (posted messages are not used here): InvokePattern
    or TogglePattern. This is a real accessibility action handled by the app, not keyboard input.
    #>
    param(
        [Parameter(Mandatory)]$Session,
        $Node,
        [string]$Name,
        [string]$Pattern,
        [string]$ControlType,
        [ValidateSet('Auto', 'Invoke', 'Toggle')][string]$Via = 'Auto',
        [switch]$NoSync, [int]$SettleMs = 70
    )
    if ($null -eq $Node) {
        $find = @{ Session = $Session }
        if ($PSBoundParameters.ContainsKey('Name') -or $Name) { $find.Name = $Name }
        if ($PSBoundParameters.ContainsKey('Pattern') -or $Pattern) { $find.Pattern = $Pattern }
        if ($ControlType) { $find.ControlType = $ControlType }
        $Node = Find-AortaNode @find
    }
    if (-not $Node.IsEnabled) { throw "UIA node '$($Node.Name)' is disabled." }
    $el = $Node.Element
    if ($Via -eq 'Auto') {
        if ($Node.Patterns -contains 'Invoke') { $Via = 'Invoke' }
        elseif ($Node.Patterns -contains 'Toggle') { $Via = 'Toggle' }
        else { throw "UIA node '$($Node.Name)' supports none of Invoke/Toggle (patterns: $($Node.Patterns -join ','))." }
    }
    if ($Via -eq 'Invoke') {
        if (-not ($Node.Patterns -contains 'Invoke')) { throw "UIA node '$($Node.Name)' has no Invoke pattern." }
        $pat = $el.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern)
        $pat.Invoke()
    } else {
        if (-not ($Node.Patterns -contains 'Toggle')) { throw "UIA node '$($Node.Name)' has no Toggle pattern." }
        $pat = $el.GetCurrentPattern([System.Windows.Automation.TogglePattern]::Pattern)
        $pat.Toggle()
    }
    if (-not $NoSync) { Sync-AortaWindow -Session $Session -SettleMs $SettleMs }
    return $Via
}

# ---------------------------------------------------------------------------------------------
# Screenshots: PrintWindow flag 2 (PW_RENDERFULLCONTENT)
# ---------------------------------------------------------------------------------------------

function Save-AortaPng {
    <#
    Saves the whole window (frame included) to $Path with PrintWindow(hwnd, hdc, 2). Returns
    Path, Width, Height, DistinctColors (sampled) and IsBlank. Throws if PrintWindow fails.
    #>
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$Path, [switch]$AllowBlank)
    $info = Get-AortaWindowInfo -Session $Session
    if (-not $info.WindowExists) { throw "Window does not exist (pid $($Session.Pid), exited=$($info.Exited))." }
    $w = [int]$info.Width; $h = [int]$info.Height
    if ($w -le 0 -or $h -le 0) { throw "Window has empty bounds: ${w}x${h}" }
    $full = [System.IO.Path]::GetFullPath($Path)
    $dir = Split-Path -Parent $full
    if ($dir -and -not (Test-Path -LiteralPath $dir)) { [void](New-Item -ItemType Directory -Force -Path $dir) }
    $bmp = New-Object System.Drawing.Bitmap($w, $h, [System.Drawing.Imaging.PixelFormat]::Format32bppRgb)
    try {
        $g = [System.Drawing.Graphics]::FromImage($bmp)
        $hdc = $g.GetHdc()
        try { $ok = [AortaUiNative]::PrintWindow($Session.Hwnd, $hdc, 2) }
        finally { $g.ReleaseHdc($hdc); $g.Dispose() }
        if (-not $ok) { throw "PrintWindow(flag 2) returned false for hwnd $($Session.Hwnd)." }
        $colors = New-Object 'System.Collections.Generic.HashSet[int]'
        $step = [Math]::Max(1, [int][Math]::Floor([Math]::Sqrt(($w * $h) / 40000.0)))
        for ($y = 0; $y -lt $h; $y += $step) {
            for ($x = 0; $x -lt $w; $x += $step) {
                [void]$colors.Add($bmp.GetPixel($x, $y).ToArgb())
            }
        }
        $bmp.Save($full, [System.Drawing.Imaging.ImageFormat]::Png)
        $isBlank = $colors.Count -lt 2
        if ($isBlank -and -not $AllowBlank) {
            Write-Warning "PrintWindow(flag 2) captured a single flat color (${w}x${h}); the window may not have rendered yet or the GPU surface is not printable."
        }
        return [pscustomobject]@{
            Path = $full; Width = $w; Height = $h; DistinctColors = $colors.Count; IsBlank = $isBlank
        }
    } finally {
        $bmp.Dispose()
    }
}

# ---------------------------------------------------------------------------------------------
# File comparison and polling
# ---------------------------------------------------------------------------------------------

function Get-UiTextPreview {
    param([byte[]]$Bytes, [int]$Start = 0, [int]$Count = 48)
    if ($null -eq $Bytes) { return '<missing>' }
    if ($Start -ge $Bytes.Length) { return '<end>' }
    $len = [Math]::Min($Count, $Bytes.Length - $Start)
    $enc = New-Object System.Text.UTF8Encoding($false, $false)
    $s = $enc.GetString($Bytes, $Start, $len)
    $s = $s -replace "`r", '\r' -replace "`n", '\n' -replace "`t", '\t'
    return $s
}

function Compare-UiBytes {
    <# Returns $null when equal, otherwise a short human-readable difference string. #>
    param([AllowNull()][byte[]]$Actual, [AllowNull()][byte[]]$Expected, [string]$Label = 'bytes')
    if ($null -eq $Actual -and $null -eq $Expected) { return $null }
    if ($null -eq $Actual) { return "${Label}: actual is missing, expected $($Expected.Length) bytes" }
    if ($null -eq $Expected) { return "${Label}: expected is missing, actual has $($Actual.Length) bytes" }
    $n = [Math]::Min($Actual.Length, $Expected.Length)
    $at = -1
    for ($i = 0; $i -lt $n; $i++) { if ($Actual[$i] -ne $Expected[$i]) { $at = $i; break } }
    if ($at -lt 0) {
        if ($Actual.Length -eq $Expected.Length) { return $null }
        $at = $n
    }
    $aByte = if ($at -lt $Actual.Length) { '0x{0:X2}' -f $Actual[$at] } else { '<end>' }
    $eByte = if ($at -lt $Expected.Length) { '0x{0:X2}' -f $Expected[$at] } else { '<end>' }
    $aPrev = Get-UiTextPreview -Bytes $Actual -Start ([Math]::Max(0, $at - 12)) -Count 40
    $ePrev = Get-UiTextPreview -Bytes $Expected -Start ([Math]::Max(0, $at - 12)) -Count 40
    return ("{0} mismatch: expected {1} bytes, actual {2} bytes; first difference at byte {3} (expected {4}, actual {5}). Expected near: [{6}] Actual near: [{7}]" -f $Label, $Expected.Length, $Actual.Length, $at, $eByte, $aByte, $ePrev, $aPrev)
}

function Get-UiUtf8Bytes {
    param([AllowEmptyString()][string]$Text)
    $enc = New-Object System.Text.UTF8Encoding($false)
    return $enc.GetBytes($Text)
}

function Assert-UiFileBytes {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][AllowEmptyCollection()][byte[]]$ExpectedBytes, [string]$Label)
    if (-not $Label) { $Label = $Path }
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "File missing: $Path" }
    $actual = [System.IO.File]::ReadAllBytes($Path)
    $diff = Compare-UiBytes -Actual $actual -Expected $ExpectedBytes -Label $Label
    if ($diff) { throw $diff }
}

function Assert-UiFileText {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][AllowEmptyString()][string]$ExpectedText, [string]$Label)
    Assert-UiFileBytes -Path $Path -ExpectedBytes (Get-UiUtf8Bytes -Text $ExpectedText) -Label $Label
}

function Wait-UiUntil {
    <#
    Polls $Condition until it returns something truthy. Exceptions inside the condition retry.
    On timeout throws with $What plus the last error, if any.
    #>
    param(
        [Parameter(Mandatory)][scriptblock]$Condition,
        [int]$TimeoutMs = 5000,
        [int]$IntervalMs = 40,
        [string]$What = 'condition'
    )
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $lastError = $null
    while ($true) {
        try {
            $r = & $Condition
            if ($r) { return $r }
            $lastError = $null
        } catch { $lastError = $_.Exception.Message }
        if ($sw.ElapsedMilliseconds -ge $TimeoutMs) {
            $msg = "Timed out after $TimeoutMs ms waiting for $What."
            if ($lastError) { $msg += " Last condition error: $lastError" }
            throw $msg
        }
        Start-Sleep -Milliseconds $IntervalMs
    }
}

function Wait-AortaFileText {
    <#
    Waits until $Path exists and its raw bytes equal the UTF-8 (no BOM) bytes of $ExpectedText.
    On timeout throws with the byte-level difference. Returns elapsed milliseconds.
    #>
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][AllowEmptyString()][string]$ExpectedText,
        [int]$TimeoutMs = 4000,
        [int]$IntervalMs = 40,
        [string]$What = 'file content'
    )
    $expected = Get-UiUtf8Bytes -Text $ExpectedText
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $lastDiff = $null
    while ($true) {
        try {
            if (Test-Path -LiteralPath $Path -PathType Leaf) {
                $actual = [System.IO.File]::ReadAllBytes($Path)
                $lastDiff = Compare-UiBytes -Actual $actual -Expected $expected -Label $Path
                if ($null -eq $lastDiff) { return $sw.ElapsedMilliseconds }
            } else {
                $lastDiff = "file does not exist: $Path"
            }
        } catch { $lastDiff = $_.Exception.Message }
        if ($sw.ElapsedMilliseconds -ge $TimeoutMs) {
            throw "Timed out after $TimeoutMs ms waiting for $What. $lastDiff"
        }
        Start-Sleep -Milliseconds $IntervalMs
    }
}

function Assert-UiTrue {
    param([Parameter(Mandatory)][AllowNull()]$Condition, [Parameter(Mandatory)][string]$Message)
    if (-not $Condition) { throw "Assertion failed: $Message" }
}

function Assert-UiEqual {
    param([AllowNull()]$Actual, [AllowNull()]$Expected, [Parameter(Mandatory)][string]$Label)
    if ($Actual -is [string] -or $Expected -is [string]) {
        if ([string]$Actual -cne [string]$Expected) { throw "Assertion failed: $Label expected [$Expected], got [$Actual]" }
    } elseif ($Actual -ne $Expected) {
        throw "Assertion failed: $Label expected [$Expected], got [$Actual]"
    }
}

function Assert-UiMatch {
    param([AllowNull()][string]$Actual, [Parameter(Mandatory)][string]$Pattern, [Parameter(Mandatory)][string]$Label)
    if ($Actual -notmatch $Pattern) { throw "Assertion failed: $Label expected match /$Pattern/, got [$Actual]" }
}
