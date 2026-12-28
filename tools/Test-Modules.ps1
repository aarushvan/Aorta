<#
.SYNOPSIS
Incremental, isolated native test runner for Aorta mods.

.DESCRIPTION
Runs `tools\hb.ps1 -Lane <lane> -Mods <mods> test mods\<module> --engine native`
once per selected module. Each module gets its own lane view and compiler
database, so parallel invocations for different modules cannot overwrite each
other's workspace. Results are written atomically to `.blood\results\<lane>.json`.

A module is skipped when its previous result passed and the current source
fingerprint matches the recorded one. Any source change makes the old result
stale and triggers a rerun. `-Force` always reruns. `-CheckStale` only refreshes
the stale flag on existing result files.

.EXAMPLE
tools\Test-Modules.ps1 rope
tools\Test-Modules.ps1 -Modules rope,files -Lane ci
tools\Test-Modules.ps1 -CheckStale
#>
param(
    [Parameter(Position = 0)]
    [string[]]$Modules = @(),
    [string]$Lane = 'test',
    [switch]$Force,
    [switch]$CheckStale,
    [int]$LockTimeoutSec = 900
)

$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$resultsDir = Join-Path $root '.blood\results'
$schemaVersion = 1

if ($Lane -notmatch '^\w[\w-]*$') { throw 'Lane must match ^\w[\w-]*$.' }
if ($LockTimeoutSec -lt 1) { throw 'LockTimeoutSec must be positive.' }

function Get-FileSha256([string]$Path) {
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        $stream = [IO.File]::Open($Path, 'Open', 'Read', 'ReadWrite')
        try { return ([BitConverter]::ToString($sha.ComputeHash($stream)) -replace '-', '').ToLowerInvariant() }
        finally { $stream.Dispose() }
    } finally { $sha.Dispose() }
}

function Get-ModuleFiles([string]$Module) {
    if ($Module -eq 'app') { return @('app') }
    $seen = New-Object 'System.Collections.Generic.HashSet[string]'
    $queue = New-Object 'System.Collections.Generic.Queue[string]'
    [void]$queue.Enqueue($Module)
    while ($queue.Count -gt 0) {
        $m = $queue.Dequeue()
        if ($m -notmatch '^\w+$' -or !$seen.Add($m)) { continue }
        $pkg = Join-Path $root "mods\$m\package.blood"
        if (!(Test-Path $pkg)) { continue }
        foreach ($hit in [regex]::Matches((Get-Content -Raw $pkg), 'name\s*:\s*"aorta\.(\w+)"')) {
            $dep = $hit.Groups[1].Value
            if ($dep -ne $m -and (Test-Path (Join-Path $root "mods\$dep\package.blood"))) { [void]$queue.Enqueue($dep) }
        }
    }
    return @($seen | Sort-Object)
}

function Get-SourceFingerprint([string]$Module) {
    $mods = @(Get-ModuleFiles $Module)
    # Fingerprint only the selected module(s) and their linked mod deps, so edits
    # to unrelated modules do not invalidate this lane's incremental result.
    $dirs = @($mods | ForEach-Object { if ($_ -eq 'app') { 'app' } else { "mods\$_" } })
    foreach ($dir in $dirs) {
        if ($dir -eq 'app' -or (Select-String -LiteralPath (Join-Path $root "$dir\package.blood") -SimpleMatch '"aorta"' -Quiet)) {
            $dirs += 'core'
            break
        }
    }
    $files = New-Object 'System.Collections.Generic.List[object]'
    $hash = [Security.Cryptography.SHA256]::Create()
    try {
        foreach ($rel in @('package.blood') + @($dirs)) {
            $full = Join-Path $root $rel
            if (!(Test-Path $full)) { continue }
            $item = Get-Item $full
            $paths = if ($item.PSIsContainer) {
                @(Get-ChildItem $full -Recurse -File -Filter '*.blood' | Where-Object { $_.FullName -notmatch '[\\/]\.blood[\\/]' } | ForEach-Object { $_.FullName })
            } else { @($full) }
            foreach ($p in ($paths | Sort-Object)) {
                $relPath = $p.Substring($root.Length).TrimStart('\', '/') -replace '\\', '/'
                $bytes = [IO.File]::ReadAllBytes($p)
                $digest = ([BitConverter]::ToString($hash.ComputeHash($bytes)) -replace '-', '').ToLowerInvariant()
                $files.Add([ordered]@{ path = $relPath; sha256 = $digest; size = $bytes.Length })
                $hash.Initialize()
            }
        }
        $manifest = [Text.Encoding]::UTF8.GetBytes((($files | ForEach-Object { "$($_.path):$($_.sha256)" }) -join "`n"))
        $total = ([BitConverter]::ToString($hash.ComputeHash($manifest)) -replace '-', '').ToLowerInvariant()
    } finally { $hash.Dispose() }
    $toolchain = @()
    $hunt = if ($env:AORTA_BLOOD_HOME) { $env:AORTA_BLOOD_HOME } else { Join-Path (Split-Path $root) '.tools' }
    $exe = Join-Path $hunt 'bin\blood.exe'
    if (Test-Path $exe) {
        $fi = Get-Item $exe
        $toolchain += [ordered]@{ path = 'blood.exe'; size = $fi.Length; mtimeUtc = $fi.LastWriteTimeUtc.ToString('o') }
    }
    $hb = Join-Path $PSScriptRoot 'hb.ps1'
    if (Test-Path $hb) {
        $fi = Get-Item $hb
        $toolchain += [ordered]@{ path = 'tools/hb.ps1'; size = $fi.Length; mtimeUtc = $fi.LastWriteTimeUtc.ToString('o'); sha256 = (Get-FileSha256 $hb) }
    }
    return [ordered]@{
        algorithm = 'sha256'
        hash = $total
        module = $Module
        modules = $mods
        files = $files.Count
        inputs = @('package.blood') + @($dirs | ForEach-Object { $_ -replace '\\', '/' })
        moduleSources = @($files | Where-Object { $_.path -like "mods/$Module/*" })
        toolchain = $toolchain
    }
}

function Write-AtomicJson([string]$Path, $Object) {
    [void](New-Item -ItemType Directory -Force (Split-Path $Path))
    $tmp = "$Path.$PID.tmp"
    $json = $Object | ConvertTo-Json -Depth 12
    [IO.File]::WriteAllText($tmp, $json, (New-Object Text.UTF8Encoding $false))
    if (Test-Path $Path) {
        try { [IO.File]::Replace($tmp, $Path, $null) }
        catch { Move-Item -Force $tmp $Path }
    } else { Move-Item $tmp $Path }
}

function Read-Result([string]$Path) {
    if (!(Test-Path $Path)) { return $null }
    try { return Get-Content -Raw $Path | ConvertFrom-Json } catch { return $null }
}

function Test-ResultStale($Result, $Fingerprint) {
    if (!$Result -or !$Result.fingerprint -or !$Result.fingerprint.hash) { return $true }
    if ($Result.fingerprint.hash -ne $Fingerprint.hash) { return $true }
    $a = @($Result.fingerprint.toolchain | ForEach-Object { "$($_.path)|$($_.size)|$($_.mtimeUtc)|$($_.sha256)" })
    $b = @($Fingerprint.toolchain | ForEach-Object { "$($_.path)|$($_.size)|$($_.mtimeUtc)|$($_.sha256)" })
    return (($a -join ';') -ne ($b -join ';'))
}

function Get-ErrorLines([string[]]$Lines) {
    $summary = 'picked=\d+ executed=\d+ passed=\d+ failed=\d+'
    $hits = @()
    foreach ($line in $Lines) {
        $t = "$line".Trim()
        if (!$t) { continue }
        if ($t -match $summary -and $t -notmatch '(?i)\b(error|panic|assert)\b') { continue }
        if ($t -match '(?i)(^|\b)(error|fail|failed|failure|panic|assert(ion)?|exception|refused)(\b|:)') { $hits += $t }
    }
    return @($hits | Select-Object -Unique)
}

$requested = @()
foreach ($m in $Modules) { $requested += @($m -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ }) }
$requested = @($requested | Select-Object -Unique)

if ($CheckStale -and $requested.Count -eq 0) {
    if (!(Test-Path $resultsDir)) { return }
    foreach ($file in Get-ChildItem $resultsDir -Filter '*.json') {
        $r = Read-Result $file.FullName
        if (!$r -or !$r.module) { continue }
        $laneName = $r.lane; if (!$laneName) { $laneName = $file.BaseName }
        $mutex = New-Object Threading.Mutex $false, "Local\AortaTest-$laneName"
        $got = $false
        try {
            $got = $mutex.WaitOne([Math]::Min($LockTimeoutSec * 1000, [int]::MaxValue))
            if (!$got) { throw "Timed out waiting for lane '$laneName'." }
            $fp = Get-SourceFingerprint $r.module
            $stale = if ($r.status -in 'passed', 'failed', 'error' -and $r.fingerprint -and $r.fingerprint.hash) { Test-ResultStale $r $fp } else { [bool]$r.stale }
            if ([bool]$r.stale -ne $stale) {
                $r | Add-Member -NotePropertyName stale -NotePropertyValue $stale -Force
                $r | Add-Member -NotePropertyName staleCheckedAt -NotePropertyValue ([DateTime]::UtcNow.ToString('o')) -Force
                Write-AtomicJson $file.FullName $r
            }
            Write-Output ("{0}`t{1}`tstale={2}" -f $laneName, $r.status, $stale)
        } finally {
            if ($got) { try { $mutex.ReleaseMutex() } catch {} }
            $mutex.Dispose()
        }
    }
    return
}

if ($requested.Count -eq 0) { throw 'Usage: tools\Test-Modules.ps1 [-Modules] <name[,name...]> [-Lane prefix] [-Force] [-CheckStale]' }
foreach ($m in $requested) {
    if ($m -notmatch '^\w+$') { throw "Invalid module name '$m'." }
    if ($m -eq 'app') { throw "Use 'tools\hb.ps1 -Lane app test app --engine native' for the app suite; Test-Modules.ps1 covers mods." }
    if (!(Test-Path (Join-Path $root "mods\$m\package.blood"))) { throw "Unknown module '$m'." }
}

$overall = 0
foreach ($module in $requested) {
    $laneName = "$Lane-$module"
    $resultPath = Join-Path $resultsDir "$laneName.json"
    $mutex = New-Object Threading.Mutex $false, "Local\AortaTest-$laneName"
    $got = $false
    try {
        $got = $mutex.WaitOne([Math]::Min($LockTimeoutSec * 1000, [int]::MaxValue))
        if (!$got) { throw "Timed out waiting for lane '$laneName'." }

        $deps = @(Get-ModuleFiles $module)
        $fingerprint = Get-SourceFingerprint $module
        $previous = Read-Result $resultPath
        $previousStale = if ($previous) { Test-ResultStale $previous $fingerprint } else { $true }
        $now = [DateTime]::UtcNow.ToString('o')

        if (!$Force -and $previous -and !$previousStale -and $previous.status -eq 'passed' -and
            $previous.counts.picked -gt 0 -and $previous.counts.executed -eq $previous.counts.picked -and
            $previous.counts.passed -eq $previous.counts.picked) {
            $previous | Add-Member -NotePropertyName incremental -NotePropertyValue $true -Force
            $previous | Add-Member -NotePropertyName skipped -NotePropertyValue $true -Force
            $previous | Add-Member -NotePropertyName stale -NotePropertyValue $false -Force
            $previous | Add-Member -NotePropertyName staleCheckedAt -NotePropertyValue $now -Force
            $previous | Add-Member -NotePropertyName lastCheckedAt -NotePropertyValue $now -Force
            Write-AtomicJson $resultPath $previous
            Write-Output ("{0}: passed {1}/{2} (incremental, unchanged)" -f $module, $previous.counts.passed, $previous.counts.picked)
            $overall = [Math]::Max($overall, [int]$previous.exitCode)
            continue
        }

        $started = [DateTime]::UtcNow
        $modsArg = ($deps -join ',')
        $lines = New-Object 'System.Collections.Generic.List[string]'
        $exit = 1
        $invokeError = $null
        try {
            # Native stderr records must not become terminating errors under ErrorActionPreference=Stop.
            $ErrorActionPreference = 'Continue'
            $output = & (Join-Path $PSScriptRoot 'hb.ps1') -Lane $laneName -Mods $modsArg test "mods\$module" --engine native 2>&1
            $exit = if ($null -ne $LASTEXITCODE) { [int]$LASTEXITCODE } else { 0 }
            foreach ($o in @($output)) {
                if ($o -is [Management.Automation.ErrorRecord]) { $lines.Add($o.ToString()) } else { $lines.Add("$o") }
            }
        } catch {
            $invokeError = "$_"
            $lines.Add($invokeError)
            $exit = if ($LASTEXITCODE) { [int]$LASTEXITCODE } else { 1 }
        }
        $finished = [DateTime]::UtcNow
        $text = $lines -join "`n"

        $picked = $executed = $passed = $failed = 0
        if ($text -match 'picked=(\d+)\s+executed=(\d+)\s+passed=(\d+)\s+failed=(\d+)') {
            $picked = [int]$Matches[1]; $executed = [int]$Matches[2]; $passed = [int]$Matches[3]; $failed = [int]$Matches[4]
        }
        $errors = @(Get-ErrorLines $lines.ToArray())
        if ($invokeError) { $errors = @($errors + $invokeError) | Select-Object -Unique }
        if ($exit -ne 0 -and $errors.Count -eq 0) { $errors = @("Test runner exited with code $exit.") }
        if ($exit -eq 0 -and $failed -gt 0) { $errors = @($errors + "Reported $failed failing test(s).") | Select-Object -Unique }
        $status = if ($exit -eq 0 -and $failed -eq 0 -and $errors.Count -eq 0) { 'passed' } elseif ($failed -gt 0 -or ($picked -gt 0 -and $exit -eq 0)) { 'failed' } else { 'error' }
        if ($exit -eq 0 -and $failed -eq 0 -and $picked -eq 0) {
            # hb exited cleanly without a counts line; require explicit counts before trusting a pass.
            $status = 'error'
            $errors = @($errors + 'No picked/executed/passed/failed summary was found in runner output.')
        }

        if ($status -eq 'passed' -and ($executed -ne $picked -or $passed -ne $picked)) {
            $status = 'error'
            $errors = @($errors + 'Incomplete native test run.')
        }
        if ($status -eq 'passed' -and (Get-SourceFingerprint $module).hash -ne $fingerprint.hash) {
            $status = 'error'
            $errors = @($errors + 'Inputs changed during testing. Rerun this module.')
        }
        $record = [ordered]@{
            schema = $schemaVersion
            lane = $laneName
            module = $module
            modules = $deps
            command = "tools\hb.ps1 -Lane $laneName -Mods $modsArg test mods\$module --engine native"
            status = $status
            stale = $false
            incremental = $false
            skipped = $false
            exitCode = $exit
            startedAt = $started.ToString('o')
            finishedAt = $finished.ToString('o')
            at = $finished.ToString('o')
            timestamp = ([DateTimeOffset]$finished).ToUnixTimeMilliseconds()
            durationMs = [int]($finished - $started).TotalMilliseconds
            counts = [ordered]@{ picked = $picked; executed = $executed; passed = $passed; failed = $failed }
            errors = @($errors)
            outputTail = @($lines | Select-Object -Last 40)
            fingerprint = $fingerprint
            previous = if ($previous) { [ordered]@{ at = $previous.at; status = $previous.status; hash = $previous.fingerprint.hash; stale = $previousStale } } else { $null }
        }
        Write-AtomicJson $resultPath $record
        Write-Output ("{0}: {1} {2}/{3} lane={4} errors={5}" -f $module, $status, $passed, $picked, $laneName, @($errors).Count)
        if ($status -ne 'passed') { $overall = [Math]::Max($overall, $(if ($exit -ne 0) { $exit } else { 1 })) }
    } finally {
        if ($got) { try { $mutex.ReleaseMutex() } catch {} }
        $mutex.Dispose()
    }
}
exit $overall
