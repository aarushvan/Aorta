# Runs Blood with the pinned toolchain. At most three run at once on this PC,
# because one compile can use about 2 GB of memory. Each running one holds one of three named
# mutexes, which Windows frees when its holder dies, however it dies. A build also waits while less
# than 4 GB of RAM is free, and gives up after 15 minutes. AORTA_GATE is accepted and ignored.
#   tools\hb.ps1 -Lane term check mods/term
#   tools\hb.ps1 -Lane term test mods/term --engine native
#   tools\hb.ps1 -Lane term build aorta.term.demo --dev -o .blood/term.exe
# Each lane gets its own compiler database and its own view of the workspace in .blood\ws\<lane>:
# std, core and pkg plus the module named like the lane, so half-written modules cannot break
# each other. The app lane sees the app and the modules it lists as deps; "all" sees everything.
# Add more modules with -Mods a,b. Look symbols up the same way: -Lane term show std.sys.Fs.read_text.
# Paths are relative to the repository. The view is a copy: edit the real files, not .blood\ws.
# Blood 0.0.23 keeps its default cache in the user profile (%LOCALAPPDATA%\blood\cache); --db keeps
# each lane's compiler database under .blood\db\<lane>.
# Plain $args on purpose: declared parameters would swallow Blood's own flags such as -o.
$Lane = ''; $Mods = @(); $Rest = @()
for ($i = 0; $i -lt $args.Count; $i++) {
    if ($args[$i] -eq '-Lane') { $Lane = "$($args[++$i])" }
    elseif ($args[$i] -eq '-Mods') { $Mods = @($args[++$i]) -split ',' }
    else { $Rest += "$($args[$i])" }
}
if ($Lane -notmatch '^\w[\w-]*$' -or !$Rest) { throw 'Usage: tools\hb.ps1 -Lane <name> [-Mods a,b] check|test|build|show ...' }
$root = Split-Path $PSScriptRoot
$tools = if ($env:AORTA_BLOOD_HOME) { $env:AORTA_BLOOD_HOME } else { Join-Path (Split-Path $root) '.tools' }
$env:BLOOD_CC = Join-Path $root '.blood\toolchain\link.exe'

# The build queue. AORTA_SLOT_PREFIX is for testing the queue without touching the real one.
$prefix = if ($env:AORTA_SLOT_PREFIX) { $env:AORTA_SLOT_PREFIX } else { 'Local\AortaBuildSlot' }
# The semaphores of older copies of this script, which may still be running beside this one.
$oldNames = if ($env:AORTA_SLOT_PREFIX) { @("${prefix}Old") } else { @('Local\AortaBlood', 'Local\AortaBlood2') }
$notes = Join-Path ([IO.Path]::GetTempPath()) ('aorta-slots-' + ($prefix -replace '\W', '-'))

# "lane, pid, since" of whoever wrote the note for a slot, and the old semaphores they took.
function Read-SlotNote($n) {
    try { $f = [IO.File]::ReadAllLines("$notes\slot$n.txt"); @{ Lane = $f[0]; Pid = $f[1]; Since = $f[2]; Old = @($f | Select-Object -Skip 3) } }
    catch { $null }
}

function Show-SlotHolders($why) {
    $who = foreach ($n in 1..3) {
        $note = Read-SlotNote $n
        if ($note -and (Get-Process -Id $note.Pid -ErrorAction SilentlyContinue)) { "slot $n $($note.Lane) pid $($note.Pid) since $($note.Since)" }
        else { "slot $n holder unknown or none" }
    }
    Write-Host "hb.ps1 waiting ($why): $($who -join '; ')"
}

# Returns the slot number 1..3 taken, after waiting up to 15 minutes.
function Enter-BuildSlot($mutexes) {
    $deadline = (Get-Date).AddMinutes(15)
    $say = Get-Date
    while ($true) {
        $free = (Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory * 1KB
        if ($free -ge 4GB) {
            try {
                $i = [Threading.WaitHandle]::WaitAny([Threading.WaitHandle[]]$mutexes, 0)
                if ($i -ne [Threading.WaitHandle]::WaitTimeout) { return $i + 1 }
            } catch [Threading.AbandonedMutexException] {
                # The holder was killed: the slot is ours now.
                return $_.Exception.GetBaseException().MutexIndex + 1
            }
        }
        if ((Get-Date) -ge $deadline) { throw 'No build slot was free (or less than 4 GB of RAM) for 15 minutes.' }
        if ((Get-Date) -ge $say) {
            Show-SlotHolders $(if ($free -lt 4GB) { 'only {0:N1} GB of RAM free' -f ($free / 1GB) } else { 'all three build slots are taken' })
            $say = (Get-Date).AddSeconds(60)
        }
        Start-Sleep -Milliseconds 500
    }
}

# Makes blood.exe and its linker die with this PowerShell if it is killed during a build: the
# process joins a job that ends every member when its last handle closes. The limit is lifted again
# after the build, so later programs started from the same shell are not affected.
function Set-KillChildrenWithShell([bool]$On) {
    try {
        if (-not ('AortaBuildJob' -as [type])) {
            Add-Type @"
using System;
using System.Runtime.InteropServices;
public static class AortaBuildJob {
    [DllImport("kernel32.dll")] static extern IntPtr CreateJobObjectW(IntPtr attributes, IntPtr name);
    [DllImport("kernel32.dll")] static extern bool SetInformationJobObject(IntPtr job, int kind, IntPtr info, int size);
    [DllImport("kernel32.dll")] static extern bool AssignProcessToJobObject(IntPtr job, IntPtr process);
    [DllImport("kernel32.dll")] static extern IntPtr GetCurrentProcess();
    static IntPtr job = IntPtr.Zero;
    public static bool Set(bool on) {
        if (job == IntPtr.Zero) {
            IntPtr made = CreateJobObjectW(IntPtr.Zero, IntPtr.Zero);
            if (made == IntPtr.Zero || !AssignProcessToJobObject(made, GetCurrentProcess())) return false;
            job = made;
        }
        // JOBOBJECT_EXTENDED_LIMIT_INFORMATION; LimitFlags is at offset 16.
        int size = IntPtr.Size == 8 ? 144 : 112;
        IntPtr info = Marshal.AllocHGlobal(size);
        for (int i = 0; i < size; i++) Marshal.WriteByte(info, i, 0);
        Marshal.WriteInt32(info, 16, on ? 0x2000 : 0);
        bool ok = SetInformationJobObject(job, 9, info, size);
        Marshal.FreeHGlobal(info);
        return ok;
    }
}
"@
        }
        if (-not [AortaBuildJob]::Set($On) -and $On) { Write-Warning 'If this shell is killed, blood.exe will keep running outside the build queue.' }
    } catch { Write-Warning "Could not tie blood.exe to this shell: $_" }
}
$ws = Join-Path $root ".blood\ws\$Lane"
[void](New-Item -ItemType Directory -Force $ws, "$ws\mods")
$want = @($Mods | Where-Object { $_ })
$app = $Lane -eq 'app' -or $Lane -eq 'all' -or $Lane.EndsWith('_app')
if ($Lane -eq 'all') { $want += (Get-ChildItem "$root\mods" -Directory).Name }
elseif ($app) { $want += Select-String "$root\app\package.blood" -Pattern 'name: "aorta\.(\w+)"' | ForEach-Object { $_.Matches[0].Groups[1].Value } | Where-Object { $_ -and $_ -ne 'app' } }
elseif (Test-Path "$root\mods\$Lane") { $want += $Lane }
$want = @($want | Select-Object -Unique | Where-Object { Test-Path "$root\mods\$_\package.blood" })
# A module's own deps must be in the view too, and theirs.
for ($i = 0; $i -lt $want.Count; $i++) {
    foreach ($m in Select-String "$root\mods\$($want[$i])\package.blood" -Pattern 'name: "aorta\.(\w+)"') {
        $dep = $m.Matches[0].Groups[1].Value
        if ($dep -notin $want -and (Test-Path "$root\mods\$dep\package.blood")) { $want += $dep }
    }
}
# Blood refuses linked folders, so the view is a mirror. std and pkg are pinned for speed, but
# re-copied whenever their files change (the vendored pkg/ui shell is patched with the app).
$dirs = @('core', 'windows') + @(if ($app) { 'app' }) + @($want | ForEach-Object { "mods\$_" })
foreach ($d in 'std', 'pkg') {
    $files = @(Get-ChildItem "$root\$d" -Recurse -File -Force)
    $sum = ($files | Measure-Object Length -Sum).Sum
    $max = ($files | Measure-Object LastWriteTimeUtc -Maximum).Maximum.Ticks
    $stamp = "$($files.Count)|$sum|$max"
    $ready = if (Test-Path "$ws\$d\.ready") { [IO.File]::ReadAllText("$ws\$d\.ready") } else { '' }
    if ($ready -ne $stamp) {
        robocopy "$root\$d" "$ws\$d" /MIR /NFL /NDL /NJH /NJS /NP /R:2 /W:1 | Out-Null
        if ($LASTEXITCODE -lt 8) { [IO.File]::WriteAllText("$ws\$d\.ready", $stamp) } else { throw "Could not copy $d." }
    }
}
foreach ($d in $dirs) {
    robocopy "$root\$d" "$ws\$d" /MIR /NFL /NDL /NJH /NJS /NP /R:2 /W:1 | Out-Null
    if ($LASTEXITCODE -ge 8) { throw "Could not copy $d." }
}
foreach ($old in Get-ChildItem "$ws\mods" -Directory) {
    if ($old.Name -notin $want) { Remove-Item $old.FullName -Recurse -Force }
}
$members = @('"std"', '"."', '"pkg/**"') + @($want | ForEach-Object { "`"mods/$_`"" })
if ($app) { $members += '"app"' }
$text = "Workspace { members: [$($members -join ', ')] }"
$file = "$ws\workspace.blood"
if (!(Test-Path $file) -or [IO.File]::ReadAllText($file) -ne $text) { [IO.File]::WriteAllText($file, $text) }
Copy-Item "$root\package.blood" "$ws\package.blood" -Force

# Output paths stay relative to the repository, not to the lane's view.
$pass = @($Rest | Select-Object -Skip 1)
for ($i = 0; $i -lt $pass.Count - 1; $i++) {
    if ($pass[$i] -in '-o', '--out' -and ![IO.Path]::IsPathRooted($pass[$i + 1])) { $pass[$i + 1] = Join-Path $root $pass[$i + 1] }
}

$slot = 0; $mutexes = @(); $oldHeld = @(); $code = 1
Push-Location $ws
try {
    if ($Rest[0] -notin 'show', 'map', 'guide') {
        $mutexes = @(foreach ($n in 1..3) { New-Object Threading.Mutex($false, "$prefix$n") })
        $slot = Enter-BuildSlot $mutexes
        [void](New-Item -ItemType Directory -Force $notes)
        # A note left behind means the last holder of this slot was killed. Give back the old
        # semaphores it still held, or older copies of this script would lose them for good.
        $left = Read-SlotNote $slot
        if ($left) {
            foreach ($name in $left.Old) {
                $s = $null
                if ($name -and [Threading.Semaphore]::TryOpenExisting($name, [ref]$s)) {
                    try { [void]$s.Release() } catch [Threading.SemaphoreFullException] { }
                    $s.Dispose()
                }
            }
            Remove-Item "$notes\slot$slot.txt" -Force -ErrorAction SilentlyContinue
        }
        # Older copies only know their semaphore. Take a place there too, but not for long.
        $oldBy = (Get-Date).AddSeconds(60)
        foreach ($name in $oldNames) {
            $s = $null
            if ([Threading.Semaphore]::TryOpenExisting($name, [ref]$s)) {
                $ms = [int][Math]::Max(0, ($oldBy - (Get-Date)).TotalMilliseconds)
                if ($s.WaitOne($ms)) { $oldHeld += @{ Name = $name; Semaphore = $s } } else { $s.Dispose() }
            }
        }
        $note = @($Lane, "$PID", (Get-Date -Format 'HH:mm:ss')) + @($oldHeld | ForEach-Object { $_.Name })
        [IO.File]::WriteAllLines("$notes\slot$slot.txt", [string[]]$note)
        Set-KillChildrenWithShell $true
    }
    $compiler = Join-Path $tools 'bin\blood.exe'
    if ($Rest[0] -eq 'test' -and $pass.Count -eq 3 -and $pass[1] -eq '--engine' -and $pass[2] -eq 'native' -and $pass[0] -match '^(app|mods[\\/]\w+)$') {
        $suite = Split-Path $pass[0] -Leaf
        & $compiler test --db "$root\.blood\db\$Lane" @pass | Tee-Object -Variable report
        $code = $LASTEXITCODE
        try {
            $picked = $passed = $failed = 0
            if (($report -join ' ') -match 'picked=(\d+) executed=\d+ passed=(\d+) failed=(\d+)') {
                $picked = $Matches[1]; $passed = $Matches[2]; $failed = $Matches[3]
            }
            & node.exe "$root\dashboard\modules.mjs" $ws $suite $code $picked $passed $failed
        } catch { Write-Warning "Dashboard reporting unavailable: $_" }
    } else {
        & $compiler $Rest[0] --db "$root\.blood\db\$Lane" @pass
        $code = $LASTEXITCODE
        if ($code -eq 0 -and $Rest[0] -eq 'build') {
            for ($i = 0; $i -lt $pass.Count - 1; $i++) {
                if ($pass[$i] -in '-o', '--out') {
                    $outDir = Split-Path -Parent $pass[$i + 1]
                    if ($outDir -and (Test-Path -LiteralPath $outDir)) {
                        foreach ($font in 'codicon.ttf', 'seti.ttf') {
                            $src = Join-Path $root "mods\icons\assets\$font"
                            if (Test-Path -LiteralPath $src) { Copy-Item -LiteralPath $src -Destination (Join-Path $outDir $font) -Force }
                        }
                    }
                    # The app's logo. Release builds are stripped afterwards and get it in Build-Release.ps1.
                    if ($pass -contains 'aorta.app.main' -and $pass -notcontains '--release') {
                        try { & "$PSScriptRoot\Set-ExeIcon.ps1" -Exe $pass[$i + 1] -Icon "$root\brand\aorta.ico" }
                        catch { Write-Warning "The app has no icon: $_" }
                    }
                }
            }
        }
    }
} finally {
    if ($slot) {
        Set-KillChildrenWithShell $false
        # The note goes first: once the mutex is free, the next holder writes its own.
        Remove-Item "$notes\slot$slot.txt" -Force -ErrorAction SilentlyContinue
        foreach ($o in $oldHeld) { [void]$o.Semaphore.Release(); $o.Semaphore.Dispose() }
        $mutexes[$slot - 1].ReleaseMutex()
    }
    foreach ($m in $mutexes) { $m.Dispose() }
    Pop-Location
}
exit $code
