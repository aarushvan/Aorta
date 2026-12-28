#requires -Version 5.1
<#
Invoke-InterruptedSave.ps1 - opt-in headless interrupted-save regression harness.

It builds and runs a small console helper (mods\interruptsave\helper.blood) that saves through
Aorta's real disk save layer (core\disk.blood: aorta.disk_save_existing and
aorta.disk_save_encoded). The harness kills only the helper process it started, at varied points
while a save is running, and checks that the saved file is always one complete old or new file.

Safety:
- Off unless AORTA_INTERRUPTED_SAVE_OPT_IN=1 is set for this process.
- Uses only a fresh directory under %TEMP%\aorta-interrupted-save-<id>.
- Never opens a window, clipboard, profile, settings store or any unrelated process; it only
  calls Kill() on its own child Process object.
- New files only under mods\interruptsave; the helper build goes to .blood\interruptsave.

Usage:
    $env:AORTA_INTERRUPTED_SAVE_OPT_IN = '1'
    powershell -NoProfile -ExecutionPolicy Bypass -File Aorta\mods\interruptsave\Invoke-InterruptedSave.ps1
    Remove-Item Env:\AORTA_INTERRUPTED_SAVE_OPT_IN

Options:
    -Trials <n>          Number of kill trials (default 24)
    -PayloadBytes <n>    Fixture file size; old/new differ in every block (default 4 MiB)
    -Iterations <n>      Saves per trial (must be 3 to cover all three save paths)
    -Seed <n>            Deterministic jitter seed (default 20261224)
    -NoBuild             Use the existing helper executable
    -Keep                Keep the disposable temp directory and print its path
    -List                Print coverage case names and exit 0 (no opt-in needed)
#>
[CmdletBinding()]
param(
    [int]$Trials = 24,
    [int]$PayloadBytes = 4194304,
    [int]$Iterations = 3,
    [int]$Seed = 20261224,
    [string]$Helper = '',
    [switch]$NoBuild,
    [switch]$Keep,
    [switch]$List
)

$ErrorActionPreference = 'Stop'
$optInVariable = 'AORTA_INTERRUPTED_SAVE_OPT_IN'
$caseNames = @(
    'opt-in-guard',
    'compile-console-helper',
    'clean-save-existing-and-encoded',
    'clean-save-matching',
    'interrupted-save-kill-grid',
    'matching-save-interrupted-coverage',
    'whole-old-or-new-file-assertion',
    'temp-leftover-inventory-and-cleanup'
)

if ($List) {
    $caseNames | ForEach-Object { Write-Output $_ }
    exit 0
}

if ($env:AORTA_INTERRUPTED_SAVE_OPT_IN -cne '1') {
    Write-Host "Interrupted-save harness is disabled by default. To opt in for this shell:"
    Write-Host "    `$env:$optInVariable = '1'"
    Write-Host "Then rerun this script. (-List works without the opt-in and does not build or run anything.)"
    exit 2
}
if ($Trials -lt 1) { throw '-Trials must be at least 1.' }
if ($PayloadBytes -lt 1024) { throw '-PayloadBytes must be at least 1024.' }
if ($Iterations -ne 3) { throw '-Iterations must be 3 to cover all three save paths.' }

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$repo = Split-Path (Split-Path $here -Parent) -Parent
$hb = Join-Path $repo 'tools\hb.ps1'
if (-not $Helper) { $Helper = Join-Path $repo '.blood\interruptsave\helper.exe' }

function Write-Step([string]$name, [string]$detail) {
    Write-Host ("[{0}] {1}" -f $name, $detail)
}

function Get-Sha256([string]$path) {
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $stream = [System.IO.File]::Open($path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
        try {
            return ([System.BitConverter]::ToString($sha.ComputeHash($stream))).Replace('-', '')
        } finally { $stream.Dispose() }
    } finally { $sha.Dispose() }
}

function Quote-Arg([string]$value) {
    if ($value -notmatch '[\s"]') { return $value }
    return '"' + ($value -replace '"', '\"') + '"'
}

function Start-Helper([string[]]$arguments) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $Helper
    $psi.Arguments = (($arguments | ForEach-Object { Quote-Arg $_ }) -join ' ')
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.WindowStyle = [System.Diagnostics.ProcessWindowStyle]::Hidden
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $proc = New-Object System.Diagnostics.Process
    $proc.StartInfo = $psi
    [void]$proc.Start()
    return $proc
}

function Read-ProcLine($proc, [int]$timeoutMs) {
    try {
        $task = $proc.StandardOutput.ReadLineAsync()
        if ($task.Wait($timeoutMs)) { return $task.Result }
    } catch { }
    return $null
}

function Stop-OwnHelper($proc) {
    if ($null -eq $proc) { return }
    try {
        if (-not $proc.HasExited) {
            $proc.Kill()
            [void]$proc.WaitForExit(5000)
        }
    } catch { }
}

$failures = New-Object System.Collections.Generic.List[string]
$work = $null
$active = $null
$exitCode = 1
$summary = $null

try {
    if (-not $NoBuild -or -not (Test-Path -LiteralPath $Helper)) {
        Write-Step 'compile-console-helper' 'building aorta.interruptsave.main through tools\hb.ps1'
        & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $hb -Lane interruptsave build aorta.interruptsave.main --dev -o $Helper
        if ($LASTEXITCODE -ne 0) { throw "Helper build failed with exit code $LASTEXITCODE." }
        if (-not (Test-Path -LiteralPath $Helper)) { throw "Helper build did not produce $Helper." }
    }
    Write-Step 'compile-console-helper' "ready: $Helper"

    $tempRoot = [System.IO.Path]::GetTempPath()
    $work = Join-Path $tempRoot ('aorta-interrupted-save-' + [System.Guid]::NewGuid().ToString('N'))
    $refs = Join-Path $work 'refs'
    $targetDir = Join-Path $work 'target'
    $target = Join-Path $targetDir 'target.txt'
    $sentinel = Join-Path $work 'unrelated-sentinel.txt'
    [void](New-Item -ItemType Directory -Path $refs, $targetDir -Force)
    [System.IO.File]::WriteAllText($sentinel, "do not touch`r`n")
    $sentinelHash = Get-Sha256 $sentinel

    # The fixture helper writes the two reference payloads inside this disposable directory only.
    $prepare = Start-Helper @('prepare', $refs, [string]$PayloadBytes)
    $active = $prepare
    if (-not $prepare.WaitForExit(60000)) { Stop-OwnHelper $prepare; throw 'Helper prepare timed out.' }
    $prepOut = $prepare.StandardOutput.ReadToEnd()
    $prepErr = $prepare.StandardError.ReadToEnd()
    if ($prepare.ExitCode -ne 0) { throw "Helper prepare failed ($($prepare.ExitCode)): $prepErr" }
    $active = $null
    $oldRef = Join-Path $refs 'old.txt'
    $newRef = Join-Path $refs 'new.txt'
    $oldHash = Get-Sha256 $oldRef
    $newHash = Get-Sha256 $newRef
    $oldLen = (Get-Item -LiteralPath $oldRef).Length
    $newLen = (Get-Item -LiteralPath $newRef).Length
    if ($oldHash -eq $newHash) { throw 'Fixture old and new payloads are identical.' }
    Write-Host "  fixture: $PayloadBytes requested bytes, old=$oldLen bytes, new=$newLen bytes, hashes differ"

    $rng = New-Object System.Random($Seed)

    function Reset-Target {
        Get-ChildItem -LiteralPath $targetDir -Force | Remove-Item -Force -Recurse
        [System.IO.File]::Copy($oldRef, $target, $true)
    }

    function Get-ExtraNames {
        return @(Get-ChildItem -LiteralPath $targetDir -Force | Where-Object { $_.Name -ne 'target.txt' } | ForEach-Object { $_.Name })
    }

    function Assert-TargetWhole([string]$context) {
        if (-not (Test-Path -LiteralPath $target)) { throw "$context`: target file is missing." }
        $len = (Get-Item -LiteralPath $target).Length
        $hash = Get-Sha256 $target
        if ($len -eq $oldLen -and $hash -eq $oldHash) { return 'old' }
        if ($len -eq $newLen -and $hash -eq $newHash) { return 'new' }
        $extras = @(Get-ChildItem -LiteralPath $targetDir -Force | ForEach-Object { $_.Name }) -join ', '
        throw "$context`: target is neither the whole old nor whole new file (length=$len, sha256=$hash; dir=[$extras])."
    }

    # --- Clean save through disk_save_existing (old -> new) with timing calibration ---
    Reset-Target
    $clean = Start-Helper @('run', $target, $oldRef, $newRef, '1')
    $active = $clean
    $deadline = (Get-Date).AddSeconds(60)
    $began = $false
    $saveMs = 0.0
    $cleanLines = New-Object System.Collections.Generic.List[string]
    while ((Get-Date) -lt $deadline) {
        $line = Read-ProcLine $clean 1000
        if ($null -eq $line) {
            if ($clean.HasExited) { break }
            continue
        }
        $cleanLines.Add($line)
        if ($line -match '^BEGIN 0 ') { $began = $true; $saveSw = [System.Diagnostics.Stopwatch]::StartNew() }
        elseif ($line -match '^END 0 ' -and $began) { $saveSw.Stop(); $saveMs = $saveSw.Elapsed.TotalMilliseconds }
    }
    if (-not $clean.WaitForExit(30000)) { Stop-OwnHelper $clean; throw 'Clean save timed out.' }
    $cleanErr = $clean.StandardError.ReadToEnd()
    $active = $null
    if ($clean.ExitCode -ne 0) { throw "Clean save failed ($($clean.ExitCode)): $cleanErr" }
    $state = Assert-TargetWhole 'clean existing save'
    if ($state -ne 'new') { throw "Clean existing save ended as $state instead of new." }
    $extras = @(Get-ExtraNames)
    if ($extras.Count -ne 0) { throw "Clean existing save left files behind: $($extras -join ', ')" }
    if ($saveMs -le 0) { $saveMs = 1.0 }
    Write-Step 'clean-save-existing-and-encoded' ("disk_save_existing old->new: whole new file, no leftovers, measured save ~{0:N1} ms" -f $saveMs)

    # Clean two-step save starting at old: disk_save_existing old->new, then disk_save_encoded new->old.
    Reset-Target
    $clean2 = Start-Helper @('run', $target, $oldRef, $newRef, '2')
    $active = $clean2
    $deadline = (Get-Date).AddSeconds(60)
    while ((Get-Date) -lt $deadline) {
        $line = Read-ProcLine $clean2 1000
        if ($null -eq $line) { if ($clean2.HasExited) { break } else { continue } }
    }
    if (-not $clean2.WaitForExit(30000)) { Stop-OwnHelper $clean2; throw 'Clean encoded save timed out.' }
    $clean2Err = $clean2.StandardError.ReadToEnd()
    $active = $null
    if ($clean2.ExitCode -ne 0) { throw "Clean encoded save failed ($($clean2.ExitCode)): $clean2Err" }
    $state = Assert-TargetWhole 'clean encoded save'
    if ($state -ne 'old') { throw "Clean encoded save ended as $state instead of old." }
    $extras = @(Get-ExtraNames)
    if ($extras.Count -ne 0) { throw "Clean encoded save left files behind: $($extras -join ', ')" }
    Write-Step 'clean-save-existing-and-encoded' 'disk_save_existing then disk_save_encoded: whole old file, no leftovers'

    # Clean save through disk_save_matching (the dirty-file size + xxh64 path), old -> new.
    Reset-Target
    $clean3 = Start-Helper @('run', $target, $oldRef, $newRef, '1', 'matching')
    $active = $clean3
    $deadline = (Get-Date).AddSeconds(60)
    while ((Get-Date) -lt $deadline) {
        $line = Read-ProcLine $clean3 1000
        if ($null -eq $line) { if ($clean3.HasExited) { break } else { continue } }
    }
    if (-not $clean3.WaitForExit(30000)) { Stop-OwnHelper $clean3; throw 'Clean matching save timed out.' }
    $clean3Err = $clean3.StandardError.ReadToEnd()
    $active = $null
    if ($clean3.ExitCode -ne 0) { throw "Clean matching save failed ($($clean3.ExitCode)): $clean3Err" }
    $state = Assert-TargetWhole 'clean matching save'
    if ($state -ne 'new') { throw "Clean matching save ended as $state instead of new." }
    $extras = @(Get-ExtraNames)
    if ($extras.Count -ne 0) { throw "Clean matching save left files behind: $($extras -join ', ')" }
    Write-Step 'clean-save-matching' 'disk_save_matching old->new: whole new file, no leftovers'

    # --- Kill grid: cycle kill iterations and delay fractions around measured save time ---
    $fractions = @(0.0, 0.05, 0.15, 0.3, 0.5, 0.7, 0.9, 1.1, 1.3)
    $iterCount = [Math]::Min($Iterations, 3)
    $interrupted = 0
    $matchingKills = 0
    $oldOutcomes = 0
    $newOutcomes = 0
    $tempTrials = 0
    $tempNames = New-Object System.Collections.Generic.List[string]
    $existingKills = 0
    $encodedKills = 0
    $finishedBeforeKill = 0

    for ($t = 0; $t -lt $Trials; $t++) {
        Reset-Target
        $killIter = $t % $iterCount
        $fraction = $fractions[[int][Math]::Floor($t / $iterCount) % $fractions.Count]
        $jitter = 0.8 + 0.4 * $rng.NextDouble()
        $delayMs = [int][Math]::Round($saveMs * $fraction * $jitter)
        if ($fraction -eq 0.0) { $delayMs = 0 }

        # A delayed kill must never land in a later save through the other API.
        $proc = Start-Helper @('run', $target, $oldRef, $newRef, [string]($killIter + 1))
        $active = $proc
        $deadline = (Get-Date).AddSeconds(60)
        $matched = $false
        $matchedLine = ''
        $matchedKind = if ($killIter % 3 -eq 0) { 'existing' } elseif ($killIter % 3 -eq 1) { 'encoded' } else { 'matching' }
        while ((Get-Date) -lt $deadline) {
            $line = Read-ProcLine $proc 1000
            if ($null -eq $line) { if ($proc.HasExited) { break } else { continue } }
            if ($line -match '^BEGIN (\d+) ') {
                if ([int]$Matches[1] -ge $killIter) {
                    $matched = $true
                    $matchedLine = $line
                    if ($line -match '^BEGIN \d+ \S+ (\S+)') { $matchedKind = $Matches[1] }
                    break
                }
            }
        }
        if (-not $matched) {
            $errText = ''
            Stop-OwnHelper $proc
            try { $errText = $proc.StandardError.ReadToEnd() } catch { }
            $active = $null
            throw "Trial $($t + 1): helper did not reach BEGIN $killIter. $errText"
        }
        if ($delayMs -gt 0) { Start-Sleep -Milliseconds $delayMs }

        $killed = $false
        if (-not $proc.HasExited) {
            try {
                $proc.Kill()
                [void]$proc.WaitForExit(5000)
                $killed = $true
            } catch { }
        }
        if (-not $proc.HasExited) {
            Stop-OwnHelper $proc
        } else {
            [void]$proc.WaitForExit(1000)
        }
        $stderr = ''
        try { $stderr = $proc.StandardError.ReadToEnd() } catch { }
        $active = $null

        $state = Assert-TargetWhole "kill trial $($t + 1) (iter=$killIter, delay=${delayMs}ms)"
        if ($killed) {
            $interrupted += 1
            if ($matchedKind -eq 'existing') { $existingKills += 1 }
            elseif ($matchedKind -eq 'encoded') { $encodedKills += 1 }
            elseif ($matchedKind -eq 'matching') { $matchingKills += 1 }
            else { throw "Trial $($t + 1) reported unknown save path: $matchedKind" }
        } else {
            if ($proc.ExitCode -ne 0) { throw "Trial $($t + 1) failed: $stderr" }
            $expected = if ($killIter % 2 -eq 0) { 'new' } else { 'old' }
            if ($state -ne $expected) { throw "Completed save left $state instead of $expected." }
            $finishedBeforeKill += 1
        }
        if ($state -eq 'old') { $oldOutcomes += 1 } else { $newOutcomes += 1 }

        $extras = @(Get-ExtraNames)
        if ($extras.Count -gt 0) {
            $tempTrials += 1
            foreach ($name in $extras) {
                if ($name -notmatch '^\.target\.txt\.blood-tmp-') {
                    throw "Kill trial $($t + 1) left an unexpected file name: $name"
                }
                if (-not $tempNames.Contains($name)) { $tempNames.Add($name) }
            }
        }
        Write-Verbose ("trial {0}: iter={1} delay={2}ms killed={3} outcome={4} leftovers={5}" -f ($t + 1), $killIter, $delayMs, $killed, $state, $extras.Count)
    }

    Write-Step 'interrupted-save-kill-grid' ("{0} trials, {1} killed while running ({2} disk_save_existing, {3} disk_save_encoded, {4} disk_save_matching), {5} finished before kill" -f $Trials, $interrupted, $existingKills, $encodedKills, $matchingKills, $finishedBeforeKill)
    Write-Step 'matching-save-interrupted-coverage' ("{0} kill trials interrupted disk_save_matching (dirty-file fingerprint path)" -f $matchingKills)
    Write-Step 'whole-old-or-new-file-assertion' ("observed whole old={0}, whole new={1}; every target matched a full SHA-256 reference" -f $oldOutcomes, $newOutcomes)
    Write-Step 'temp-leftover-inventory-and-cleanup' ("{0} trials left documented .target.txt.blood-tmp-* staging files; {1} distinct names inventoried" -f $tempTrials, $tempNames.Count)

    if ($interrupted -lt 1) { $failures.Add('No trial actually killed the helper while it was running.') }
    if ($oldOutcomes -lt 1 -or $newOutcomes -lt 1) {
        $failures.Add("Coverage gap: expected both whole-old ($oldOutcomes) and whole-new ($newOutcomes) interrupted outcomes.")
    }
    if ($existingKills -lt 1 -or $encodedKills -lt 1 -or $matchingKills -lt 1) {
        $failures.Add("Coverage gap: all three save entry points must be interrupted (existing=$existingKills, encoded=$encodedKills, matching=$matchingKills).")
    }
    if ((Get-Sha256 $sentinel) -ne $sentinelHash) { $failures.Add('Unrelated sentinel file changed.') }

    $summary = [pscustomobject]@{
        Trials = $Trials
        Interrupted = $interrupted
        OldOutcomes = $oldOutcomes
        NewOutcomes = $newOutcomes
        TempLeftoverTrials = $tempTrials
        ExistingKills = $existingKills
        EncodedKills = $encodedKills
        MatchingKills = $matchingKills
        SaveMs = [Math]::Round($saveMs, 1)
        PayloadBytes = $PayloadBytes
    }
    if ($failures.Count -eq 0) {
        $exitCode = 0
    } else {
        foreach ($failure in $failures) { Write-Host "FAIL: $failure" }
        $exitCode = 1
    }
} catch {
    Write-Host "FAIL: $($_.Exception.Message)"
    $exitCode = 1
} finally {
    Stop-OwnHelper $active
    if ($work -and (Test-Path -LiteralPath $work)) {
        if ($Keep) {
            Write-Host "Kept disposable fixture: $work"
        } else {
            try { Remove-Item -LiteralPath $work -Recurse -Force } catch { Write-Warning "Could not remove $work : $_" }
        }
    }
}

if ($summary) {
    Write-Host ("SUMMARY trials={0} interrupted={1} whole-old={2} whole-new={3} leftover-temp-trials={4} existing-kills={5} encoded-kills={6} matching-kills={7} payload={8} bytes save~{9}ms" -f $summary.Trials, $summary.Interrupted, $summary.OldOutcomes, $summary.NewOutcomes, $summary.TempLeftoverTrials, $summary.ExistingKills, $summary.EncodedKills, $summary.MatchingKills, $summary.PayloadBytes, $summary.SaveMs)
}
exit $exitCode
