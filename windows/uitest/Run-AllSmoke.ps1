#requires -Version 5.1
<#
Run-AllSmoke.ps1 - run every Smoke-*.ps1 UI smoke test sequentially with per-script timeout,
exit-code capture, timing, and a summary table.

Run from anywhere:
    powershell -NoProfile -ExecutionPolicy Bypass -File Aorta\windows\uitest\Run-AllSmoke.ps1

What it does:
  * Discovers windows\uitest\Smoke-*.ps1 (sorted by name) next to this script.
  * Runs each script in its own Windows PowerShell process, sequentially, capturing stdout and
    stderr, the exit code, and elapsed wall-clock time.
  * Enforces a per-script timeout (default 300 seconds). A script that exceeds it is terminated
    together with its child processes and recorded as Failed with exit code "TIMEOUT".
  * Prints a summary table of Passed / Failed / Skipped scripts, total duration, and exits 0
    only when every discovered script passed.

Options:
  -Exe <path>          Editor executable passed through to each Smoke-*.ps1.
  -Test <names>        Case names passed through to each Smoke-*.ps1 (comma-separated).
  -Filter <pattern>    Only run scripts whose file name matches the wildcard pattern, e.g. 'Smoke-Editor.ps1'
                       or '*Theme*'. Default: Smoke-*.ps1 (all).
  -TimeoutSeconds <n>  Per-script timeout in seconds. Default: 300.
  -StopOnFailure       Do not run remaining scripts after the first failure or timeout (they are
                       reported as Skipped).
  -Keep                Passed through to each Smoke-*.ps1 to keep its disposable fixture directory.
  -List                Print discovered script names and exit 0 without needing the opt-in.

Opt-in: the runner launches real editor windows, so it needs AORTA_UI_SMOKE_OPT_IN=1 in the
environment (see Guard-DesktopUiSmoke.ps1 and windows\SMOKE-TESTS.md). -List never needs it.

Exit code: 0 when every discovered script passed, 1 otherwise.
#>
[CmdletBinding()]
param(
    [string]$Exe,
    [string[]]$Test = @(),
    [string]$Filter = 'Smoke-*.ps1',
    [ValidateRange(1, 86400)]
    [int]$TimeoutSeconds = 300,
    [switch]$StopOnFailure,
    [switch]$Keep,
    [switch]$List
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Guard-DesktopUiSmoke.ps1')

$scripts = @(Get-ChildItem -LiteralPath $PSScriptRoot -Filter $Filter -File |
    Where-Object { $_.Name -like 'Smoke-*.ps1' } |
    Sort-Object Name)
if ($List) { $scripts | ForEach-Object { Write-Output $_.Name }; return }

# Refuse before creating any child process; the environment variable is inherited by each child.
Assert-AortaUiSmokeOptIn

if ($scripts.Count -eq 0) {
    Write-Host "No smoke scripts found matching '$Filter' in $PSScriptRoot." -ForegroundColor Yellow
    exit 1
}

$exePath = $null
if (-not [string]::IsNullOrWhiteSpace($Exe)) {
    if (-not (Test-Path -LiteralPath $Exe -PathType Leaf)) {
        throw "Editor executable not found: $Exe"
    }
    $exePath = (Resolve-Path -LiteralPath $Exe).Path
}

$powershellExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
if (-not (Test-Path -LiteralPath $powershellExe -PathType Leaf)) {
    $powershellExe = (Get-Process -Id $PID).Path
}

function Quote-Arg([string]$Value) {
    # Windows command-line quoting for one argument.
    if ($Value -notmatch '[\s"]') { return $Value }
    return '"' + ($Value -replace '(\\*)"', '$1$1\"' -replace '(\\+)$', '$1$1') + '"'
}

$results = New-Object System.Collections.Generic.List[object]
$runStart = Get-Date
$aborted = $false
$index = 0

foreach ($script in $scripts) {
    $index++
    $name = $script.Name
    if ($aborted) {
        $results.Add([pscustomobject]@{
            Script = $name; Status = 'Skipped'; ExitCode = '-'; Duration = '-'; Notes = 'not run (StopOnFailure)'
        })
        continue
    }

    Write-Host ""
    Write-Host ("[{0}/{1}] {2}" -f $index, $scripts.Count, $name) -ForegroundColor Cyan

    $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Quote-Arg $script.FullName))
    if ($null -ne $exePath) { $argList += @('-Exe', (Quote-Arg $exePath)) }
    if ($Test -and $Test.Count -gt 0) { $argList += @('-Test', (Quote-Arg ($Test -join ','))) }
    if ($Keep) { $argList += '-Keep' }
    if ($VerbosePreference -ne 'SilentlyContinue') { $argList += '-Verbose' }

    $id = [guid]::NewGuid().ToString('N')
    $stdoutFile = Join-Path $env:TEMP "aorta-smoke-run-$id.out"
    $stderrFile = Join-Path $env:TEMP "aorta-smoke-run-$id.err"
    $timer = [System.Diagnostics.Stopwatch]::StartNew()
    $exitCode = $null
    $timedOut = $false
    $startFailed = $false
    $proc = $null

    try {
        $proc = Start-Process -FilePath $powershellExe -ArgumentList $argList -PassThru -NoNewWindow `
            -RedirectStandardOutput $stdoutFile -RedirectStandardError $stderrFile
        # Cache the process handle so ExitCode remains readable after the process exits.
        try { $null = $proc.Handle } catch { }
        if (-not $proc.WaitForExit($TimeoutSeconds * 1000)) {
            $timedOut = $true
            try { & taskkill.exe /PID $proc.Id /T /F 2>$null | Out-Null } catch { }
            try { if (-not $proc.HasExited) { $proc.Kill() } } catch { }
            try { $proc.WaitForExit(5000) | Out-Null } catch { }
        } else {
            # WaitForExit(int) can return before the exit code is cached on the Process object.
            try { $proc.WaitForExit() } catch { }
            try { $proc.Refresh() } catch { }
            $exitCode = $proc.ExitCode
            if ($null -eq $exitCode) { $exitCode = -1 }
        }
    } catch {
        $startFailed = $true
        $errText = $_.Exception.Message
    } finally {
        $timer.Stop()
    }

    if (Test-Path -LiteralPath $stdoutFile) {
        $outText = Get-Content -LiteralPath $stdoutFile -Raw -ErrorAction SilentlyContinue
        if ($outText) { Write-Host $outText.TrimEnd() }
        Remove-Item -LiteralPath $stdoutFile -Force -ErrorAction SilentlyContinue
    }
    if (Test-Path -LiteralPath $stderrFile) {
        $errFileText = Get-Content -LiteralPath $stderrFile -Raw -ErrorAction SilentlyContinue
        if ($errFileText) { Write-Host $errFileText.TrimEnd() -ForegroundColor DarkYellow }
        Remove-Item -LiteralPath $stderrFile -Force -ErrorAction SilentlyContinue
    }

    $seconds = [math]::Round($timer.Elapsed.TotalSeconds, 1)
    if ($timedOut) {
        $status = 'Failed'; $codeText = 'TIMEOUT'; $note = "exceeded ${TimeoutSeconds}s"
    } elseif ($startFailed) {
        $status = 'Failed'; $codeText = 'ERROR'; $note = $errText
    } elseif ($exitCode -eq 0) {
        $status = 'Passed'; $codeText = '0'; $note = ''
    } else {
        $status = 'Failed'; $codeText = "$exitCode"; $note = ''
    }

    $results.Add([pscustomobject]@{
        Script = $name; Status = $status; ExitCode = $codeText; Duration = ('{0:N1}s' -f $seconds); Notes = $note
    })

    $color = switch ($status) { 'Passed' { 'Green' } 'Failed' { 'Red' } default { 'Yellow' } }
    Write-Host ("  -> {0} (exit {1}, {2})" -f $status, $codeText, ('{0:N1}s' -f $seconds)) -ForegroundColor $color

    if ($status -eq 'Failed' -and $StopOnFailure) { $aborted = $true }
}

$total = (Get-Date) - $runStart
$passed = @($results | Where-Object Status -eq 'Passed').Count
$failed = @($results | Where-Object Status -eq 'Failed').Count
$skipped = @($results | Where-Object Status -eq 'Skipped').Count

Write-Host ""
Write-Host "===== Smoke test summary =====" -ForegroundColor Cyan
Write-Host ($results | Sort-Object Script | Format-Table Script, Status, ExitCode, Duration, Notes -AutoSize | Out-String).TrimEnd()

$statusColor = if ($failed -eq 0 -and $skipped -eq 0) { 'Green' } else { 'Red' }
Write-Host ("Total: {0}  Passed: {1}  Failed: {2}  Skipped: {3}  Duration: {4:N1}s" -f `
        $results.Count, $passed, $failed, $skipped, $total.TotalSeconds) -ForegroundColor $statusColor

if ($failed -eq 0) { exit 0 } else { exit 1 }
