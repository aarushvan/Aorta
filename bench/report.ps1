#requires -Version 5.1
<#
report.ps1 - renders bench/RESULTS.md from bench/results.json (written by bench.ps1).
  powershell -NoProfile -ExecutionPolicy Bypass -File bench\report.ps1
  powershell -NoProfile -ExecutionPolicy Bypass -File bench\report.ps1 -Results path\results.json -Out path\RESULTS.md
#>
[CmdletBinding()]
param(
    [string]$Results = '',
    [string]$Out = ''
)
$ErrorActionPreference = 'Stop'
if (-not $Results) { $Results = Join-Path $PSScriptRoot 'results.json' }
if (-not $Out) { $Out = Join-Path $PSScriptRoot 'RESULTS.md' }
$r = Get-Content -LiteralPath $Results -Raw -Encoding UTF8 | ConvertFrom-Json
$inv = [System.Globalization.CultureInfo]::InvariantCulture

function N($v, [string]$fmt = '0.00') {
    if ($null -eq $v) { return '-' }
    return ([double]$v).ToString($fmt, $inv)
}
function Num($v, [string]$fmt = '0.00') {
    if ($null -eq $v) { return '-' }
    return ([double]$v).ToString($fmt, $inv)
}
function Bytes([double]$b) {
    if ($b -ge 1GB) { return (($b / 1GB).ToString('0.00', $inv) + ' GiB') }
    if ($b -ge 1MB) { return (($b / 1MB).ToString('0.00', $inv) + ' MiB') }
    if ($b -ge 1KB) { return (($b / 1KB).ToString('0.0', $inv) + ' KiB') }
    return ($b.ToString('0', $inv) + ' B')
}
function App-Order {
    return @($r.config.apps)
}
function Get-SampleValue($s, [string]$key) {
    $p = $s.PSObject.Properties[$key]
    if ($null -eq $p) { return $null }
    return $p.Value
}
function WorkspaceSeen($s) {
    if ($s.app -eq 'Aorta') { return (Get-SampleValue $s 'uiaSeenMs') }
    return (Get-SampleValue $s 'targetTitleMs')
}
function Med($scenario, $app, $metric) {
    $sc = $r.scenarios.PSObject.Properties[$scenario]
    if ($null -eq $sc) { return $null }
    $ap = $sc.Value.summary.PSObject.Properties[$app]
    if ($null -eq $ap) { return $null }
    $m = $ap.Value.PSObject.Properties[$metric]
    if ($null -eq $m) { return $null }
    return $m.Value
}

$lines = New-Object System.Collections.Generic.List[string]
function L([string]$s = '') { $script:lines.Add($s) }

$apps = App-Order
$appTitles = @{ Aorta = 'Aorta'; VSCode = 'VS Code'; RSCode = 'RS Code' }
$h = $r.host
$cfg = $r.config

L '# Aorta vs VS Code vs RS Code - Windows benchmark results'
L ''
L ("Generated {0} by running ``bench/bench.ps1`` (total wall time {1} s), then rendered from ``bench/results.json`` by ``bench/report.ps1``." -f $r.generatedAt, (N $r.durationSeconds '0.0'))
L ''
L '> **Read this first.** These are single-machine Windows measurements taken on a PC that was also running a concurrent release build and other agent work, so timing numbers carry background-load noise (system CPU load and free memory before/after every run are in the raw sample tables and in `results.json`). Memory numbers are far less load-sensitive than timings. The published macOS numbers quoted at the end come from different hardware, a different OS, a different workspace and different memory counters; they are context, not a like-for-like comparison.'
L ''
$idleStart = $cfg.idleFromSeconds
$idleEnd = $cfg.idleFromSeconds + $cfg.idleSeconds
$idleLen = $cfg.idleSeconds
L ("> **Bounded configuration - explicit deviation from RSCode's published method.** The default 5-run / 60-90 s run was stopped by the orchestrating agent because it would have taken ~40 minutes and competed with other agent tests on this shared PC. This document reports the single bounded rerun: **{0} measured runs per editor per scenario** (RSCode's published numbers use 5 measured runs after one warm-up), a **{1}-{2} s idle window** after launch (``IdleFromSeconds={1}``, ``IdleSeconds={3}``) instead of RSCode's 60-90 s, an **{4} s settle** after ready for the empty-launch scenarios, a **{5} s settle** for file-open scenarios, and a **{6} s warm-up hold** with two short priming launches instead of one full-length warm-up run. The metric definitions themselves (``window``, ``ready``, ``cpu until ready``, ``idle CPU``, peak/end memory with a 250 ms sampler, ``quit``) are otherwise the same as RSCode's ``bench``. Small sample counts (n={0}) make medians coarse and sensitive to a single outlier; treat timing differences of a few tens of milliseconds as noise." -f $cfg.iterations, $idleStart, $idleEnd, $idleLen, $cfg.settleSeconds, $cfg.fileSettleSeconds, $cfg.warmupHoldSeconds)
L ''

L '## Environment'
L ''
L '| Item | Value |'
L '| --- | --- |'
L ("| OS | {0} ({1}, build {2}, {3}) |" -f $h.os, $h.version, $h.build, $h.architecture)
L ("| CPU | {0} - {1} cores / {2} logical processors |" -f $h.cpu, $h.cores, $h.logicalProcessors)
L ("| RAM | {0} GiB |" -f (N $h.ramGiB '0.0'))
L ("| GPU | {0} |" -f (@($h.gpu) -join ' + '))
L ("| Power / session | interactive console session ({0}), standard user (no admin, so the OS file cache could not be purged) |" -f $h.session)
L ("| PowerShell | {0} |" -f $h.powerShell)
L ("| Aorta repository HEAD at run start | {0} |" -f $h.repoGitCommit)
L ("| Run parameters | iterations={0}; settle={1} s (empty launch); file settle={2} s; idle window={3}-{4} s after launch; warm-up hold={5} s; window timeout={6} s; quit timeout={7} s |" -f $cfg.iterations, $cfg.settleSeconds, $cfg.fileSettleSeconds, $cfg.idleFromSeconds, ($cfg.idleFromSeconds + $cfg.idleSeconds), $cfg.warmupHoldSeconds, $cfg.windowTimeoutSeconds, $cfg.quitTimeoutSeconds)
L ("| Exact invocation | ``powershell -NoProfile -ExecutionPolicy Bypass -File bench\bench.ps1 -Iterations {0} -SettleSeconds {1} -FileSettleSeconds {2} -WarmupHoldSeconds {3} -IdleFromSeconds {4} -IdleSeconds {5} -OutDir bench`` followed by ``powershell -NoProfile -ExecutionPolicy Bypass -File bench\report.ps1`` |" -f $cfg.iterations, $cfg.settleSeconds, $cfg.fileSettleSeconds, $cfg.warmupHoldSeconds, $cfg.idleFromSeconds, $cfg.idleSeconds)
L ("| Scenarios run | {0} |" -f (@($cfg.scenarios) -join ', '))
L ''

L '## Editors measured'
L ''
L '| Editor | Product version | Executable | Size | Built / modified | SHA-256 |'
L '| --- | --- | --- | ---: | --- | --- |'
foreach ($a in $apps) {
    $e = $r.executables.PSObject.Properties[$a].Value
    L ("| {0} | {1} | ``{2}`` | {3} bytes ({4}) | {5} | ``{6}`` |" -f $appTitles[$a], $e.productVersion, $e.path, $e.bytes, (Bytes ([double]$e.bytes)), $e.lastWriteTime, $e.sha256)
}
L ''
if ($r.footprint.aortaArtifacts -and $r.footprint.aortaArtifacts.installerBytes) {
    $ma = $r.footprint.aortaArtifacts
    L ("**Aorta build provenance.** The benchmarked binary is the release executable built at ``{0}`` (SHA-256 ``{1}``); it was not rebuilt during this benchmark. The repository HEAD recorded at run start was ``{2}``; other agents committed to the repository while this benchmark was being prepared, so HEAD is newer than the binary. The Mac agent's like-for-like run of RSCode's own ``bench`` against Aorta.app, RSCode and VS Code on the linked Mac is available in ``bench/RESULTS-MAC.md`` and is reproduced in its own table in the comparison section below." -f $r.executables.Aorta.lastWriteTime, $r.executables.Aorta.sha256, $h.repoGitCommit)
    L ''
}

L '## Disk and download footprint'
L ''
L '| Editor | Executable | Installer / archive | Installed footprint | Files |'
L '| --- | ---: | --- | ---: | ---: |'
foreach ($a in $apps) {
    $f = $r.footprint.apps.PSObject.Properties[$a].Value
    $arc = '-'
    if ($a -eq 'Aorta') {
        $ma = $r.footprint.aortaArtifacts
        if ($ma.installerBytes) { $arc = ("installer {0} bytes ({1}); portable ZIP {2} bytes ({3}); extracted ZIP {4} ({5})" -f $ma.installerBytes, (Bytes ([double]$ma.installerBytes)), $ma.portableZipBytes, (Bytes ([double]$ma.portableZipBytes)), (Bytes ([double]$ma.portableZipUnpackedBytes)), (Bytes ([double]$ma.portableZipUnpackedBytes))) }
    }
    $inst = ("{0} ({1} bytes)" -f (Bytes ([double]$f.installDirBytes)), $f.installDirBytes)
    if ($a -eq 'Aorta') {
        $ma = $r.footprint.aortaArtifacts
        $inst = ("{0} - declared installer payload only ({1} bytes): Aorta.exe + Aorta.ico + README.md + CODE-OSS-NOTICES.md + THIRD-PARTY-NOTICES.md; the per-user Inno Setup uninstaller files are extra and were not installed by this harness. The extracted portable ZIP is {2} ({3} bytes). ``dist\windows-x64`` is {4} bytes (exe + codicon.ttf + seti.ttf)." -f (Bytes ([double]$ma.installerPayloadBytes)), $ma.installerPayloadBytes, (Bytes ([double]$ma.portableZipUnpackedBytes)), $ma.portableZipUnpackedBytes, $ma.windowsX64DistBytes)
    }
    $fileCell = "$($f.installDirFiles)"
    if ($a -eq 'Aorta') { $fileCell = "3 in dist\windows-x64; 5 in installer payload" }
    L ("| {0} | {1} bytes ({2}) | {3} | {4} | {5} |" -f $appTitles[$a], $f.executableBytes, (Bytes ([double]$f.executableBytes)), $arc, $inst, $fileCell)
}
L ''
if ($r.footprint.aortaArtifacts -and $r.footprint.aortaArtifacts.installerPath) {
    $ma = $r.footprint.aortaArtifacts
    L 'Aorta release artifacts:'
    L ''
    L ("- Installer: ``{0}`` - **{1} bytes** ({2}), SHA-256 ``{3}``" -f $ma.installerPath, $ma.installerBytes, (Bytes ([double]$ma.installerBytes)), $ma.installerSha256)
    L ("- Portable ZIP: ``{0}`` - **{1} bytes** ({2}); unpacked {3} ({4} bytes), SHA-256 ``{5}``" -f $ma.portableZipPath, $ma.portableZipBytes, (Bytes ([double]$ma.portableZipBytes)), (Bytes ([double]$ma.portableZipUnpackedBytes)), $ma.portableZipUnpackedBytes, $ma.portableZipSha256)
    L ("- ``dist\windows-x64`` folder: {0} bytes in {1} files (Aorta.exe, codicon.ttf, seti.ttf)" -f $ma.windowsX64DistBytes, $ma.windowsX64DistFiles)
    L ("- Declared installer payload ([Files] in ``windows/Aorta.iss``): {0} bytes" -f $ma.installerPayloadBytes)
    foreach ($pf in $ma.installerPayloadFiles) { L ("  - ``{0}``: {1} bytes" -f $pf.file, $pf.bytes) }
    L ''
}

# Headline table
L '## Headline medians'
L ''
L 'Cells are **median** over the measured iterations (see per-scenario tables for mean / min / max and raw numbers). `-` means the metric does not apply to that scenario.'
L ''
L ('| Scenario | Metric | ' + (($apps | ForEach-Object { $appTitles[$_] }) -join ' | ') + ' |')
L ('| --- | --- | ' + (($apps | ForEach-Object { '---:' }) -join ' | ') + ' |')
$headline = @(
    @('launch-cold', 'windowMs', 'Window visible (ms)'),
    @('launch-cold', 'readyMs', 'Ready, CPU quiet (ms)'),
    @('launch-cold', 'cpuAtReadySec', 'CPU until ready (s)'),
    @('launch-cold', 'peakWorkingSetMiB', 'Peak working set (MiB)'),
    @('launch-cold', 'endWorkingSetMiB', 'Settled working set (MiB)'),
    @('launch-cold', 'endPrivateMiB', 'Settled private bytes (MiB)'),
    @('launch-cold', 'quitMs', 'Quit (ms)'),
    @('launch-warm', 'windowMs', 'Window visible (ms)'),
    @('launch-warm', 'readyMs', 'Ready, CPU quiet (ms)'),
    @('launch-warm', 'cpuAtReadySec', 'CPU until ready (s)'),
    @('launch-warm', 'peakWorkingSetMiB', 'Peak working set (MiB)'),
    @('launch-warm', 'endWorkingSetMiB', 'Settled working set (MiB)'),
    @('launch-warm', 'endPrivateMiB', 'Settled private bytes (MiB)'),
    @('launch-warm', 'quitMs', 'Quit (ms)'),
    @('file-open-5mb', 'fileReadyMs', '5 MiB: file named in title + responsive (ms)'),
    @('file-open-5mb', 'readyMs', '5 MiB: ready, CPU quiet (ms)'),
    @('file-open-5mb', 'endWorkingSetMiB', '5 MiB: working set at end (MiB)'),
    @('file-open-5mb', 'endPrivateMiB', '5 MiB: private bytes at end (MiB)'),
    @('file-open-20mb', 'fileReadyMs', '20 MiB: file named in title + responsive (ms)'),
    @('file-open-20mb', 'readyMs', '20 MiB: ready, CPU quiet (ms)'),
    @('file-open-20mb', 'endWorkingSetMiB', '20 MiB: working set at end (MiB)'),
    @('file-open-20mb', 'endPrivateMiB', '20 MiB: private bytes at end (MiB)'),
    @('workspace', 'windowMs', 'Workspace: window visible (ms)'),
    @('workspace', 'readyMs', 'Workspace: ready, CPU quiet (ms)'),
    @('workspace', 'cpuAtReadySec', 'Workspace: CPU until ready (s)'),
    @('workspace', 'idleCpuPct', ('Idle CPU, ' + $cfg.idleFromSeconds + '-' + ($cfg.idleFromSeconds + $cfg.idleSeconds) + ' s (% of one core)')),
    @('workspace', 'peakWorkingSetMiB', 'Workspace: peak working set (MiB)'),
    @('workspace', 'peakPrivateMiB', 'Workspace: peak private bytes (MiB)'),
    @('workspace', 'endWorkingSetMiB', 'Workspace: end working set (MiB)'),
    @('workspace', 'endPrivateMiB', 'Workspace: end private bytes (MiB)'),
    @('workspace', 'quitMs', 'Workspace: quit (ms)')
)
foreach ($row in $headline) {
    $sc = $row[0]; $metric = $row[1]; $label = $row[2]
    if (-not $r.scenarios.PSObject.Properties[$sc]) { continue }
    $fmt = '0.00'
    if ($metric -eq 'processCountEnd' -or $metric -eq 'idleCpuPct') { $fmt = '0.000' }
    if ($metric -eq 'cpuAtReadySec') { $fmt = '0.000' }
    $cells = @()
    $any = $false
    foreach ($a in $apps) {
        $m = Med $sc $a $metric
        if ($null -ne $m) { $cells += (N $m.median $fmt); $any = $true } else { $cells += '-' }
    }
    if ($any) { L ("| {0} | {1} | {2} |" -f $sc, $label, ($cells -join ' | ')) }
}
L ''

L '## Methodology'
L ''
L 'The harness follows `upstream/rscode/port/tools/perf/bench` and `docs/performance.md` as closely as Windows allows, so the definitions below match the published RSCode numbers where the metric exists on both platforms.'
L ''
L '| Metric | Definition used here | RSCode `bench` on macOS |'
L '| --- | --- | --- |'
L '| `windowMs` (`window_s`) | Stopwatch start immediately before `Process.Start` -> first **visible**, captioned top-level window owned by the launched process, at least 400 x 250 px (polled every ~3-5 ms, 1 ms timer resolution). | Launch -> first on-screen layer-0 window wider than 400 pt. |'
L '| `readyMs` (`ready_s`) | Start of the first 2 s **after the window** consisting of four consecutive 0.5 s samples in which the process tree''s summed CPU time grew by less than 0.05 s (10% of one core). First sample window begins at the moment the window was observed. 180 s timeout. | Same algorithm (`tree_cpu`, `< 0.05` per 0.5 s, four quiet samples). |'
L '| `cpuAtReadySec` (`cpu_s`) | Summed CPU time (kernel + user, live tree processes) at the start of the first quiet sample. Processes that exited before ready are not counted. | Same. |'
L ('| `idleCpuPct` (`idle_pct`) | Tree CPU time delta from `IdleFromSeconds` to `IdleFromSeconds + IdleSeconds` after launch, as **% of one core**. This bounded run used **{0}-{1} s**; RSCode uses 60-90 s. | Same algorithm, 60-90 s after launch. |' -f $cfg.idleFromSeconds, ($cfg.idleFromSeconds + $cfg.idleSeconds))
L '| `peakWorkingSetMiB` / `peakPrivateMiB` | Largest 250 ms-sampled sum over all tree processes of working set / private bytes (commit) from launch to the end of the settle or idle window. | `peak_rss_mib` (largest sampled tree RSS) / `peak_footprint_mib` (phys_footprint). |'
L '| `sumProcessPeakWorkingSetMiB` / `sumProcessPeakPrivateMiB` | Sum over processes ever in the tree of each process''s own peak: working set uses the kernel lifetime peak (`PeakWorkingSetSize`), private bytes uses the largest 250 ms sample. | `process_peaks_rss_mib` / `process_peaks_footprint_mib` (kernel lifetime peaks). |'
L '| `endWorkingSetMiB` / `endPrivateMiB` | Tree sums of working set / private bytes at the end snapshot: end of the idle window for `workspace`, or `ready + SettleSeconds` for the other scenarios. | `rss_mib` / `footprint_mib` at 90 s. |'
L '| `quitMs` (`quit_s`) | `PostMessage(WM_CLOSE)` to the main window -> every tracked process of the tree gone (10 ms polling, 30 s timeout; a timeout is recorded as null and the tree is then force-killed). | Quit Apple event -> every process of the tree gone. |'
L ''
L '**Process tree.** The launched process plus every descendant (matched by parent PID and creation time, so no reused PID is adopted; an exited process stays in the member list so its peak keeps counting): one native process for Aorta; for VS Code the main, GPU, network, renderer and utility processes plus `copilot-runtime.exe` and `conhost.exe`; for RS Code `rscode.exe` plus its `bun.exe` extension host and `conhost.exe`.'
L ''
L '**Isolation.** Every launch gets a brand-new directory on a unique temporary path (under `%TEMP%`) and its own `--user-data-dir`, `--extensions-dir`, `--shared-data-dir` (VS Code / RS Code) or `AORTA_DATA_DIR` (Aorta), plus per-run `USERPROFILE`, `HOME`, `APPDATA`, `LOCALAPPDATA`, `TEMP`, `TMP` and inherited `VSCODE_*` / `ELECTRON_*` variables removed. Only processes started by this run and tracked by the sampler (or naming the unique run directory on their command line) are ever killed. The user''s real profiles are never opened.'
L ''
L '**Warm and cold.** `launch-cold` starts from a brand-new profile each iteration. `launch-warm`, `file-open-*` and `workspace` copy a profile template that was primed by **two** untimed launches on the same directory (each held for `WarmupHoldSeconds` after ready and closed normally with WM_CLOSE). Two priming launches are used because Aorta creates its GPU shader caches (`D3DSCache` / NVIDIA `DXCache`, stored inside the isolated profile) during its second launch and reuses them from the third launch on (~0.33 s to window from launch 3+ versus ~0.9 s on launch 2); a template primed only once would make every copied "warm" run pay that one-off cache-creation cost. Two launches leave all three editors in their steady-state warm profile state. The OS file cache is warm in every scenario because dropping it needs administrator rights; "cold" here therefore means **fresh profile / first run**, not cold disk cache.'
L ''
L '**Editor arguments.**'
L ''
L '- Aorta: `Aorta.exe ["<target>"]` with `AORTA_DATA_DIR=<run>\aorta`. For the workspace scenario the disposable `AORTA_DATA_DIR` is seeded with `trust.json` for the fixture folder (the same seed `windows/uitest/Smoke-Explorer.ps1` uses) because Aorta has no trust CLI flag; otherwise Aorta opens an untrusted folder in Restricted Mode behind a banner.'
L '- VS Code / RS Code: `--user-data-dir <run>\data --extensions-dir <run>\extensions --shared-data-dir <run>\shared --disable-updates --disable-workspace-trust --skip-welcome --skip-release-notes ["<target>"]`; VS Code additionally gets `--disable-extension GitHub.copilot-chat` as in RSCode''s benchmark. User settings (written into each disposable profile): `chat.disableAIFeatures: true` (RSCode''s benchmark setting), updates/telemetry/workspace-trust off, `workbench.startupEditor: none`, `workbench.secondarySideBar.defaultVisibility: hidden`, `window.restoreWindows: none`, `files.hotExit: off`, solid cursor, quick suggestions off.'
L ''
L '**Ready signal for file open.** `fileReadyMs` is the first moment the visible main window is responsive to `SendMessageTimeout(WM_NULL)` **and** its title contains the file name (`big5.txt - Aorta`, `big5.txt - Visual Studio Code`, `big5.txt` for RS Code). It is a presentation-level signal, not proof that every line has been painted or indexed.'
L ''
L '**Workspace-loaded signal.** VS Code and RS Code put the folder name in the window title (`benchws - Visual Studio Code`, `benchws`); Aorta keeps `Welcome - Aorta` until a file is open, so for Aorta the signal is the UI Automation Explorer root button `benchws, expanded` (ControlView, polled every 100 ms). This signal is informational; the headline `readyMs` is CPU-quiet for every editor, exactly as in RSCode''s benchmark.'
L ''
L ('**Fixtures.** Deterministic text files with LF line endings: `big5.txt` = ' + (N $r.fixtures.big5Bytes '0') + ' bytes (~47k lines), `big20.txt` = ' + (N $r.fixtures.big20Bytes '0') + ' bytes (~190k lines) of `const lineNNNNNNN = "...";`. Workspace `' + $r.fixtures.workspaceName + '`: ' + $cfg.workspacePackages + ' packages x ' + $cfg.workspaceFiles + ' Go-like files (~2 KB each) plus `README.md` = ' + $r.fixtures.workspaceSourceFiles + ' source files' + $(if ($r.fixtures.workspaceHasGit) { ', committed to a fresh local git repository (HEAD `' + $r.fixtures.workspaceGitCommit + '`) so built-in git/SCM features have a real repository to read.' } else { ' (git fixture not created).' }))
L ''

# Per-scenario stats tables
$scenarioTitles = @{
    'launch-cold'    = 'Empty launch - cold (fresh profile each run)'
    'launch-warm'    = 'Empty launch - warm (copy of primed profile each run)'
    'file-open-5mb'  = 'Open 5 MiB text file (warm profile)'
    'file-open-20mb' = 'Open 20 MiB text file (warm profile)'
    'workspace'      = 'Open workspace folder - RSCode-aligned, ' + $cfg.idleFromSeconds + '-' + ($cfg.idleFromSeconds + $cfg.idleSeconds) + ' s idle window'
}
$scenarioMetrics = @{
    'launch-cold'    = @('windowMs', 'titledMs', 'responsiveMs', 'readyMs', 'cpuAtReadySec', 'settleAtMs', 'peakWorkingSetMiB', 'peakPrivateMiB', 'sumProcessPeakWorkingSetMiB', 'sumProcessPeakPrivateMiB', 'endWorkingSetMiB', 'endPrivateMiB', 'processCountEnd', 'quitMs', 'profileMiB')
    'launch-warm'    = @('windowMs', 'titledMs', 'responsiveMs', 'readyMs', 'cpuAtReadySec', 'settleAtMs', 'peakWorkingSetMiB', 'peakPrivateMiB', 'sumProcessPeakWorkingSetMiB', 'sumProcessPeakPrivateMiB', 'endWorkingSetMiB', 'endPrivateMiB', 'processCountEnd', 'quitMs', 'profileMiB')
    'file-open-5mb'  = @('windowMs', 'titledMs', 'responsiveMs', 'targetTitleMs', 'fileReadyMs', 'readyMs', 'cpuAtReadySec', 'settleAtMs', 'peakWorkingSetMiB', 'peakPrivateMiB', 'sumProcessPeakWorkingSetMiB', 'sumProcessPeakPrivateMiB', 'endWorkingSetMiB', 'endPrivateMiB', 'processCountEnd', 'quitMs')
    'file-open-20mb' = @('windowMs', 'titledMs', 'responsiveMs', 'targetTitleMs', 'fileReadyMs', 'readyMs', 'cpuAtReadySec', 'settleAtMs', 'peakWorkingSetMiB', 'peakPrivateMiB', 'sumProcessPeakWorkingSetMiB', 'sumProcessPeakPrivateMiB', 'endWorkingSetMiB', 'endPrivateMiB', 'processCountEnd', 'quitMs')
    'workspace'      = @('windowMs', 'titledMs', 'responsiveMs', 'targetTitleMs', 'uiaSeenMs', 'readyMs', 'cpuAtReadySec', 'idleStartActualMs', 'idleEndActualMs', 'idleCpuPct', 'peakWorkingSetMiB', 'peakPrivateMiB', 'sumProcessPeakWorkingSetMiB', 'sumProcessPeakPrivateMiB', 'endWorkingSetMiB', 'endPrivateMiB', 'processCountEnd', 'quitMs')
}
$metricLabels = [ordered]@{
    windowMs                    = 'Window visible'
    titledMs                    = 'Window has a non-empty title'
    responsiveMs                = 'Window responsive to WM_NULL'
    targetTitleMs               = 'Title names target (folder or file)'
    uiaSeenMs                   = 'UIA shows explorer root (Aorta)'
    fileReadyMs                 = 'File open ready (title names file + responsive)'
    readyMs                     = 'Ready (CPU quiet, RSCode rule)'
    cpuAtReadySec               = 'CPU time at ready'
    settleAtMs                  = 'End of settle window (since launch)'
    idleStartActualMs           = 'Idle window start (since launch)'
    idleEndActualMs             = 'Idle window end (since launch)'
    idleCpuPct                  = 'Idle CPU'
    peakWorkingSetMiB           = 'Peak tree working set'
    peakPrivateMiB              = 'Peak tree private bytes'
    sumProcessPeakWorkingSetMiB = 'Sum of per-process peak working set (kernel lifetime)'
    sumProcessPeakPrivateMiB    = 'Sum of per-process peak private bytes (sampled)'
    endWorkingSetMiB            = 'End tree working set'
    endPrivateMiB               = 'End tree private bytes'
    processCountEnd             = 'Processes in tree at end'
    quitMs                      = 'Quit (WM_CLOSE to all gone)'
    profileMiB                  = 'Profile directory size (isolated)'
}

L '## Scenario results (median / mean / min / max)'
L ''
foreach ($sc in @($cfg.scenarios)) {
    if (-not $r.scenarios.PSObject.Properties[$sc]) { continue }
    $sd = $r.scenarios.PSObject.Properties[$sc].Value
    L ("### {0} (``{1}``)" -f $scenarioTitles[$sc], $sc)
    L ''
    L $sd.description
    L ''
    L '| Metric | App | n | Median | Mean | Min | Max | Unit |'
    L '| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |'
    $units = @{ windowMs = 'ms'; titledMs = 'ms'; responsiveMs = 'ms'; targetTitleMs = 'ms'; uiaSeenMs = 'ms'; fileReadyMs = 'ms'; readyMs = 'ms'; cpuAtReadySec = 's CPU'; settleAtMs = 'ms'; idleStartActualMs = 'ms'; idleEndActualMs = 'ms'; idleCpuPct = '% of one core'; peakWorkingSetMiB = 'MiB'; peakPrivateMiB = 'MiB'; sumProcessPeakWorkingSetMiB = 'MiB'; sumProcessPeakPrivateMiB = 'MiB'; endWorkingSetMiB = 'MiB'; endPrivateMiB = 'MiB'; processCountEnd = 'processes'; quitMs = 'ms'; profileMiB = 'MiB' }
    foreach ($metric in $scenarioMetrics[$sc]) {
        foreach ($a in $apps) {
            $m = Med $sc $a $metric
            if ($null -eq $m) { continue }
            if ($sc -eq 'workspace' -and $a -ne 'Aorta' -and $metric -eq 'uiaSeenMs') { continue }
            if ($sc -eq 'workspace' -and $a -eq 'Aorta' -and $metric -eq 'targetTitleMs') { continue }
            L ("| {0} | {1} | {2} | {3} | {4} | {5} | {6} | {7} |" -f $metricLabels[$metric], $appTitles[$a], $m.n, (N $m.median '0.00'), (N $m.mean '0.00'), (N $m.min '0.00'), (N $m.max '0.00'), $units[$metric])
        }
    }
    $failed = @($sd.samples | Where-Object { (Get-SampleValue $_ 'quitTimedOut') -eq $true })
    if ($failed.Count -gt 0) {
        L ''
        L ("**Quit timed out (force-killed) in {0} run(s):** {1}" -f $failed.Count, (($failed | ForEach-Object { "$($_.app) #$($_.iteration)" }) -join ', '))
    }
    L ''
}

# Raw samples
L '## Raw samples'
L ''
L 'One row per measured run, in run order within each scenario (editor order rotates each iteration: the `ord` column is the editor''s position in that rotation). `load` is the system CPU load percentage before -> after the run; `free` is free physical memory in MiB before -> after. Raw values are also in `bench/samples.csv`.'
L ''
foreach ($sc in @($cfg.scenarios)) {
    if (-not $r.scenarios.PSObject.Properties[$sc]) { continue }
    $sd = $r.scenarios.PSObject.Properties[$sc].Value
    $scSamples = @($sd.samples)
    if ($scSamples.Count -eq 0) { continue }
    L ("### Raw: ``{0}``" -f $sc)
    L ''
    if ($sc -eq 'workspace') {
        L '| iter | ord | app | windowMs | seenMs | readyMs | cpuSec | idle% | peakWS | peakPriv | endWS | endPriv | procs | quitMs | load% before->after | freeMiB before->after |'
        L '| ---: | ---: | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | --- | --- |'
        foreach ($s in $scSamples) {
            L ("| {0} | {1} | {2} | {3} | {4} | {5} | {6} | {7} | {8} | {9} | {10} | {11} | {12} | {13} | {14}->{15} | {16}->{17} |" -f $s.iteration, (Get-SampleValue $s 'order'), $s.app, (N $s.windowMs), (N (WorkspaceSeen $s)), (N $s.readyMs), (N $s.cpuAtReadySec '0.000'), (N $s.idleCpuPct '0.000'), (N $s.peakWorkingSetMiB), (N $s.peakPrivateMiB), (N $s.endWorkingSetMiB), (N $s.endPrivateMiB), (N $s.processCountEnd '0'), (N $s.quitMs), (N $s.hostCpuLoadPctBefore '0.0'), (N $s.hostCpuLoadPctAfter '0.0'), (N $s.hostFreeMemMBBefore '0'), (N $s.hostFreeMemMBAfter '0'))
        }
    } elseif ($sc -like 'file-open-*') {
        L '| iter | ord | app | windowMs | titleMs | fileReadyMs | readyMs | cpuSec | peakWS | peakPriv | endWS | endPriv | procs | quitMs | load% before->after | freeMiB before->after |'
        L '| ---: | ---: | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | --- | --- |'
        foreach ($s in $scSamples) {
            L ("| {0} | {1} | {2} | {3} | {4} | {5} | {6} | {7} | {8} | {9} | {10} | {11} | {12} | {13} | {14}->{15} | {16}->{17} |" -f $s.iteration, (Get-SampleValue $s 'order'), $s.app, (N $s.windowMs), (N $s.targetTitleMs), (N $s.fileReadyMs), (N $s.readyMs), (N $s.cpuAtReadySec '0.000'), (N $s.peakWorkingSetMiB), (N $s.peakPrivateMiB), (N $s.endWorkingSetMiB), (N $s.endPrivateMiB), (N $s.processCountEnd '0'), (N $s.quitMs), (N $s.hostCpuLoadPctBefore '0.0'), (N $s.hostCpuLoadPctAfter '0.0'), (N $s.hostFreeMemMBBefore '0'), (N $s.hostFreeMemMBAfter '0'))
        }
    } else {
        L '| iter | ord | app | windowMs | readyMs | cpuSec | peakWS | peakPriv | sumPeakWS | endWS | endPriv | procs | quitMs | profileMiB | load% before->after | freeMiB before->after |'
        L '| ---: | ---: | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | --- | --- |'
        foreach ($s in $scSamples) {
            L ("| {0} | {1} | {2} | {3} | {4} | {5} | {6} | {7} | {8} | {9} | {10} | {11} | {12} | {13} | {14}->{15} | {16}->{17} |" -f $s.iteration, (Get-SampleValue $s 'order'), $s.app, (N $s.windowMs), (N $s.readyMs), (N $s.cpuAtReadySec '0.000'), (N $s.peakWorkingSetMiB), (N $s.peakPrivateMiB), (N $s.sumProcessPeakWorkingSetMiB), (N $s.endWorkingSetMiB), (N $s.endPrivateMiB), (N $s.processCountEnd '0'), (N $s.quitMs), (N (Get-SampleValue $s 'profileMiB') '0.00'), (N $s.hostCpuLoadPctBefore '0.0'), (N $s.hostCpuLoadPctAfter '0.0'), (N $s.hostFreeMemMBBefore '0'), (N $s.hostFreeMemMBAfter '0'))
        }
    }
    L ''
}

L '## Comparison with RSCode''s published benchmark (different hardware and OS)'
L ''
L ('RSCode''s own benchmark suite published these medians from `upstream/rscode/port/results/project/benchmark.md` (RSCode 1.151.0.4, 18 December 2026): **Apple M1 Max Mac Studio, 32 GiB RAM, macOS 27.3**, each editor opening the **VS Code 1.151.0 checkout** (thousands of files, a real git repository) with separate profiles, AI features disabled, warm file cache, one warm-up and five measured runs per editor in rotation, sampled for 90 s. Our Windows numbers above use an Intel i7-14700K (28 logical processors), 32 GiB RAM, Windows 11 Pro build 26300, and a generated ' + $r.fixtures.workspaceSourceFiles + '-file git workspace; they use **{0} measured runs** and a **{1}-{2} s idle window** (see the bounded-configuration note at the top), and the memory counters also differ (macOS `phys_footprint` / `rss` vs Windows working set / private bytes). **Treat the table below as directional context only; it is not a controlled cross-platform comparison. Zed 1.33.0 appears only in the published macOS columns; it is not installed or measured on this Windows PC.** A newer like-for-like run of RSCode''s actual bench script on the linked Mac (Aorta.app vs RSCode vs VS Code, 5 runs, 60-90 s idle window, real VS Code checkout) is reproduced in the next subsection.' -f $cfg.iterations, $cfg.idleFromSeconds, ($cfg.idleFromSeconds + $cfg.idleSeconds))
L ''
L '| Metric (median) | RSCode 1.151.0.4 (macOS, published) | VS Code 1.151.0 (macOS, published) | Zed 1.33.0 (macOS, published) | Aorta (this run, Windows) | VS Code 1.151.1 (this run, Windows) | RS Code 1.151.0.5 (this run, Windows) |'
L '| --- | ---: | ---: | ---: | ---: | ---: | ---: |'
$pub = @(
    @('window_s', 'Window visible (s)', 'windowMs', 1000.0, '0.65', '0.87', '0.61'),
    @('ready_s', 'Ready, CPU quiet (s)', 'readyMs', 1000.0, '1.79', '11.99', '2.36'),
    @('cpu_s', 'CPU until ready (s)', 'cpuAtReadySec', 1.0, '1.41', '9.21', '1.98'),
    @('idle_pct', ('Idle CPU, % of one core (Windows: ' + $cfg.idleFromSeconds + '-' + ($cfg.idleFromSeconds + $cfg.idleSeconds) + ' s; published: 60-90 s)'), 'idleCpuPct', 1.0, '0.7', '0.9', '0.6'),
    @('quit_s', 'Quit (s)', 'quitMs', 1000.0, '0.12', '0.69', '0.29')
)
foreach ($row in $pub) {
    $metric = $row[2]; $div = [double]$row[3]
    $cells = @()
    foreach ($a in @('Aorta', 'VSCode', 'RSCode')) {
        if ($a -eq 'Aorta') { $m = Med 'workspace' 'Aorta' $metric; $winName = 'Aorta' }
        elseif ($a -eq 'VSCode') { $m = Med 'workspace' 'VSCode' $metric }
        else { $m = Med 'workspace' 'RSCode' $metric }
        if ($null -ne $m) { $cells += (([double]$m.median / $div).ToString('0.00', $inv)) } else { $cells += '-' }
    }
    L ("| {0} | {1} | {2} | {3} | {4} | {5} | {6} |" -f $row[1], $row[4], $row[5], $row[6], $cells[0], $cells[1], $cells[2])
}
$memRows = @(
    @('Memory at end: footprint (macOS) vs working set (Windows) (MiB)', 'endWorkingSetMiB', '234', '741', '176'),
    @('Memory at end: RSS (macOS) vs private bytes (Windows) (MiB)', 'endPrivateMiB', '353', '1674', '228'),
    @('Peak memory: footprint (macOS) vs working set (Windows) (MiB)', 'peakWorkingSetMiB', '264', '1221', '191'),
    @('Peak memory: RSS (macOS) vs private bytes (Windows) (MiB)', 'peakPrivateMiB', '367', '1997', '275'),
    @('Sum of per-process peak: footprint (macOS) vs working set (Windows) (MiB)', 'sumProcessPeakWorkingSetMiB', '407', '1611', '274'),
    @('Sum of per-process peak: RSS (macOS) vs private bytes (Windows) (MiB)', 'sumProcessPeakPrivateMiB', '741', '2546', '464')
)
foreach ($row in $memRows) {
    $metric = $row[1]
    $cells = @()
    foreach ($a in @('Aorta', 'VSCode', 'RSCode')) {
        $m = Med 'workspace' $a $metric
        if ($null -ne $m) { $cells += (N $m.median '0') } else { $cells += '-' }
    }
    L ("| {0} | {1} | {2} | {3} | {4} | {5} | {6} |" -f $row[0], $row[2], $row[3], $row[4], $cells[0], $cells[1], $cells[2])
}
L ''
L '| Other published macOS rows (not measured on Windows) | RSCode 1.151.0.4 | VS Code 1.151.0 | Zed 1.33.0 | | | |'
L '| --- | ---: | ---: | ---: | ---: | ---: | ---: |'
L '| Extension host footprint (`exthost_mib`, MiB) | 81 | 107 | 0 | - | - | - |'
L '| Memory pressure level / compressor MiB / swap MiB (macOS only) | 1 / 2633 / 468 | 1 / 2632 / 468 | 1 / 2631 / 468 | - | - | - |'
L ''
L 'Mac published memory rows are not directly interchangeable with Windows counters: macOS `footprint` (`phys_footprint`) is a process''s own dirty + compressed + GPU memory, RSS double counts shared pages across processes, and Windows "working set" also counts shared pages per process while "private bytes" is committed private memory with no compression. The Mac numbers include an extension-host column (`exthost_mib`: RSCode 81, VS Code 107, Zed 0-); on Windows the extension host is not isolated as a metric (RS Code''s is `bun.exe`, VS Code runs several built-in Node utility processes, Aorta has none).'
L ''

L '### Like-for-like run of RSCode''s own bench on the linked Mac (MacBook Pro M5, macOS 27.4)'
L ''
$macTsv = Join-Path (Split-Path -Parent $Out) 'mac-rscode-bench.tsv'
if (-not (Test-Path -LiteralPath $macTsv)) { $macTsv = Join-Path $PSScriptRoot 'mac-rscode-bench.tsv' }
if (Test-Path -LiteralPath $macTsv) {
    $mac = @{}
    foreach ($line in @(Get-Content -LiteralPath $macTsv -Encoding UTF8)) {
        if (-not $line -or -not $line.Trim()) { continue }
        $parts = $line -split "`t"
        if ($parts.Count -lt 3 -or $parts[0] -eq 'app') { continue }
        if (-not $mac.ContainsKey($parts[0])) { $mac[$parts[0]] = @{} }
        $mac[$parts[0]][$parts[1]] = $parts[2]
    }
    L 'Source: `bench/RESULTS-MAC.md` and `bench/mac-rscode-bench.tsv` (raw TSV written by the Mac agent on 26 December 2026), reproduced here without modification. RSCode''s own `port/tools/perf/bench` (tag `v1.151.0.5`, its default method: one warm-up run plus five measured runs per app in rotation, warm file cache, `IDLE_FROM=60`, `IDLE_SECONDS=30`, `SETTINGS={"chat.disableAIFeatures":true}`, separate user-data/extensions dirs) ran on a 10-core Apple M5 MacBook Pro with 16 GB RAM, opening a 513 MB shallow clone of `microsoft/vscode` 1.151.0. Aorta: 0.1.0 build 1 arm64, built from `38c1c42e`; RSCode: 1.151.0.5 arm64 release; VS Code: 1.151.1 arm64 with `--disable-extension GitHub.copilot-chat`. One-minute load 1.3-2.1, memory pressure level 1, swap 0. The metric definitions are the same as RSCode''s published benchmark, but this is **not the same hardware or workspace as the Windows numbers in this file**: the Mac opens the real VS Code 1.151.0 checkout (thousands of files) with 5 runs and a 60-90 s idle window, while the Windows bounded run opens the generated 901-file git fixture with 3 runs and a 30-45 s idle window. Compare orderings, not exact ratios.'
    L ''
    L '| Metric (median) | Aorta 0.1.0 (macOS, RSCode bench) | RSCode 1.151.0.5 (macOS, RSCode bench) | VS Code 1.151.1 (macOS, RSCode bench) |'
    L '| --- | ---: | ---: | ---: |'
    $macRows = @(
        @('window_s', 'Window visible (s)'),
        @('ready_s', 'Ready, CPU quiet (s)'),
        @('cpu_s', 'CPU until ready (s)'),
        @('idle_pct', 'Idle CPU, 60-90 s (% of one core)'),
        @('quit_s', 'Quit (s)'),
        @('peak_footprint_mib', 'Peak memory, footprint (MiB)'),
        @('peak_rss_mib', 'Peak memory, RSS (MiB)'),
        @('process_peaks_footprint_mib', 'Sum of per-process peak footprint (MiB)'),
        @('process_peaks_rss_mib', 'Sum of per-process peak RSS (MiB)'),
        @('footprint_mib', 'Memory at 90 s, footprint (MiB)'),
        @('rss_mib', 'Memory at 90 s, RSS (MiB)'),
        @('exthost_mib', 'Extension host footprint (MiB)')
    )
    foreach ($row in $macRows) {
        $vals = @()
        foreach ($appKey in @('aorta', 'rscode', 'vscode')) {
            if ($mac.ContainsKey($appKey) -and $mac[$appKey].ContainsKey($row[0])) { $vals += $mac[$appKey][$row[0]] } else { $vals += '-' }
        }
        L ("| {0} | {1} | {2} | {3} |" -f $row[1], $vals[0], $vals[1], $vals[2])
    }
    L ''
    L '**Windows vs macOS side by side on the same metric definitions (workspace scenario, medians).** The Windows columns are this bounded run (3 runs, 30-45 s idle window, generated 901-file workspace, working set / private bytes); the macOS columns are the RSCode-bench run above (5 runs, 60-90 s, VS Code 1.151.0 checkout, footprint / RSS). The memory rows pair different counters, so only the direction of the gap is meaningful.'
    L ''
    L '| Metric | Aorta Windows | Aorta macOS | RS Code Windows | RS Code macOS | VS Code Windows | VS Code macOS |'
    L '| --- | ---: | ---: | ---: | ---: | ---: | ---: |'
    $defs = @(
        @('Window visible (s)', 'windowMs', 1000.0, 'window_s', '0.000'),
        @('Ready, CPU quiet (s)', 'readyMs', 1000.0, 'ready_s', '0.000'),
        @('CPU until ready (s)', 'cpuAtReadySec', 1.0, 'cpu_s', '0.000'),
        @('Idle CPU (% of one core)', 'idleCpuPct', 1.0, 'idle_pct', '0.000'),
        @('Quit (s)', 'quitMs', 1000.0, 'quit_s', '0.000'),
        @('Peak working set / footprint (MiB)', 'peakWorkingSetMiB', 1.0, 'peak_footprint_mib', '0'),
        @('Peak private bytes / RSS (MiB)', 'peakPrivateMiB', 1.0, 'peak_rss_mib', '0'),
        @('End working set / footprint (MiB)', 'endWorkingSetMiB', 1.0, 'footprint_mib', '0'),
        @('End private bytes / RSS (MiB)', 'endPrivateMiB', 1.0, 'rss_mib', '0')
    )
    foreach ($d in $defs) {
        $w = @{}
        foreach ($a in @('Aorta', 'RSCode', 'VSCode')) {
            $m = Med 'workspace' $a $d[1]
            if ($null -ne $m) { $w[$a] = ([double]$m.median / [double]$d[2]).ToString($d[4], $inv) } else { $w[$a] = '-' }
        }
        $mrows = @()
        foreach ($k in @('aorta', 'rscode', 'vscode')) {
            if ($mac.ContainsKey($k) -and $mac[$k].ContainsKey($d[3])) { $mrows += $mac[$k][$d[3]] } else { $mrows += '-' }
        }
        L ("| {0} | {1} | {2} | {3} | {4} | {5} | {6} |" -f $d[0], $w['Aorta'], $mrows[0], $w['RSCode'], $mrows[1], $w['VSCode'], $mrows[2])
    }
    L ''
    L 'Reading the cross-platform pair: on macOS (real VS Code checkout, RSCode''s bench) Aorta has the earliest window (0.18 s vs 0.34 s for RSCode), the lowest memory on every row, and the fastest/tied quit, while RSCode reaches CPU-quiet ready earlier (0.89 s vs 1.87 s) even though Aorta uses less CPU time until ready (0.44 s vs 0.92 s); VS Code is slowest to ready (11.29 s) and heaviest (1253 MiB peak footprint, 700 MiB at 90 s). On Windows (smaller fixture, bounded run) the order on ready flips - Aorta 0.83 s, RSCode 2.28 s, VS Code 4.15 s - and Aorta''s memory advantage is larger, but the Windows workspace is far smaller (901 source files vs the multi-thousand-file VS Code checkout) and the idle window is 30-45 s, so the flip should not be over-interpreted. Where both platforms agree: Aorta is a single native process with no extension host (0 MiB vs 77-104 MiB), uses the least memory on every row, reaches a visible window in the same sub-0.4 s band as the others (fastest on macOS at 0.18 s; on Windows 0.33 s vs 0.15-0.32 s, i.e. within 0.18 s of the fastest), and quits fastest or tied; RSCode is the fastest to settle on the larger real workspace; VS Code is the slowest to settle and by far the heaviest.'
    L ''
} else {
    L 'The Mac agent''s run of RSCode''s own bench (`bench/RESULTS-MAC.md`) was not present when this report was rendered.'
    L ''
}

L '## What could not be automated, and caveats'
L ''
L ('- **Bounded run, not the full protocol.** The default 5-iteration / 60-90 s idle-window run was stopped by the orchestrating agent to finish in bounded time and stop competing with other agent tests. The numbers here come from the single bounded rerun with **{0} measured runs per editor per scenario** and a **{1}-{2} s idle window**; means, min/max and raw samples are included because n={0} is small. Do not compare the 30-45 s idle CPU or memory-at-end values as if they were the published 60-90 s values.' -f $cfg.iterations, $cfg.idleFromSeconds, ($cfg.idleFromSeconds + $cfg.idleSeconds))
L '- **Workspace search, task execution, typing/scroll latency and Quick Open were not automated.** Those operations need real foreground keyboard/mouse injection or per-editor scripting; this PC was shared with a release build and other agents, so focus-stealing input injection was not safe and no exclusive-desktop run was attempted. The existing (untested) `windows/uitest/Compare-Editors.ps1` uses screen-pixel capture and `SendInput` and requires the PC to be idle; it was not used. Workspace open *is* measured here through the folder argument and RSCode''s CPU-quiet readiness rule.'
L '- **Aorta''s workspace-loaded signal is UI Automation**, not the title bar, because Aorta keeps the title `Welcome - Aorta` until a file is opened. A missing/renamed UIA node would show up as a missing `uiaSeenMs` / `targetTitleMs` value rather than a failed run; both values are in the raw tables (`seenMs`).'
L '- **Cold means fresh profile, not cold disk cache.** Purging the Windows standby list needs administrator rights; the harness ran as a standard user. "Warm" copies a template profile primed by two short normal launches (so steady-state caches, including Aorta''s GPU shader caches, already exist).'
L '- **Peak memory is sampled every 250 ms.** Very short-lived children (for example `git.exe` during workspace open, if it exits between samples) can be missed; per-process peak private bytes is a sampled maximum, not a kernel lifetime peak. Working-set sums double-count shared pages across processes (as RSS does on macOS).'
L '- **CPU-quiet readiness is a proxy for "usable".** An editor that keeps a background task busy longer gets a later `readyMs`; an editor that is briefly quiet before a late burst (for example VS Code''s extension activation) can be marked ready earlier. The independent `windowMs`, `fileReadyMs`, `uiaSeenMs`/`targetTitleMs` and settled-memory columns give a more complete picture.'
L '- **Quit uses WM_CLOSE** (the equivalent of closing the main window) and waits for the whole tracked tree. All three editors exited cleanly within the timeout unless a raw table shows `-` for quit.'
L '- **Background load.** The PC was not quiet: a concurrent release build and other agent tests were active throughout, and VS Code''s own built-in processes alone keep a few percent of a core busy in places. System load before/after each run is listed in the raw tables; timing medians (especially sub-second differences and the shortened idle CPU window) should be read with that in mind. Re-run the full `bench\bench.ps1` (5 iterations, 60-90 s idle window) on a quiet machine for publication-grade timings.'
L '- **Settings are deliberately minimal but not default.** AI features, updates, telemetry, trust prompts and welcome tabs are disabled to keep runs isolated, offline and prompt-free; VS Code also has `GitHub.copilot-chat` disabled as in RSCode''s benchmark. Built-in VS Code background/agent processes still start (the process tree and memory sums include them).'
L '- **RSCode''s Windows process tree includes `bun.exe` and a `conhost.exe` child**, and VS Code''s includes `copilot-runtime.exe` and `conhost.exe`; Aorta is one native process. All are counted, because the rule is the launched process and every descendant.'
L '- **Installed-folder size for Aorta is a declared-payload figure**, not a measured installation: running the Inno Setup installer would have written uninstall registry entries and shortcuts to the real user profile, which this harness must not do. VS Code and RS Code folder sizes are measured recursively on their real install directories.'
L ''

L '## Reproduce'
L ''
L '```powershell'
L ('# Bounded run used for the results in this file (about 12-15 minutes on this PC): {0} iterations, {1} s settle, {2}-{3} s idle window' -f $cfg.iterations, $cfg.settleSeconds, $cfg.idleFromSeconds, ($cfg.idleFromSeconds + $cfg.idleSeconds))
L ('powershell -NoProfile -ExecutionPolicy Bypass -File bench\bench.ps1 -Iterations {0} -SettleSeconds {1} -FileSettleSeconds {2} -WarmupHoldSeconds {3} -IdleFromSeconds {4} -IdleSeconds {5} -OutDir bench' -f $cfg.iterations, $cfg.settleSeconds, $cfg.fileSettleSeconds, $cfg.warmupHoldSeconds, $cfg.idleFromSeconds, $cfg.idleSeconds)
L 'powershell -NoProfile -ExecutionPolicy Bypass -File bench\report.ps1'
L ''
L '# Full protocol (about 40 minutes on this PC; defaults: 5 iterations, 15 s settle, 60-90 s idle window, 4 s warm-up hold)'
L 'powershell -NoProfile -ExecutionPolicy Bypass -File bench\bench.ps1'
L 'powershell -NoProfile -ExecutionPolicy Bypass -File bench\report.ps1'
L ''
L '# Quick functional check (not for reporting)'
L 'powershell -NoProfile -ExecutionPolicy Bypass -File bench\bench.ps1 -Iterations 1 -SettleSeconds 3 -FileSettleSeconds 1 -WarmupHoldSeconds 1 -IdleFromSeconds 8 -IdleSeconds 4 -OutDir $env:TEMP\bench-quick -NoRawCsv'
L ''
L '# Benchmark another Aorta binary or a subset of scenarios'
L 'powershell -NoProfile -ExecutionPolicy Bypass -File bench\bench.ps1 -Aorta path\to\Aorta.exe -Scenarios launch-warm,file-open-20mb,workspace -OutDir $env:TEMP\bench-alt'
L '```'
L ''
L 'Outputs written next to the report: `bench/results.json` (all raw samples, summary statistics, environment, footprint) and `bench/samples.csv` (one row per sample). The harness deletes its own temporary profiles and fixtures; pass `-KeepWork` to keep them for inspection.'
L ''

[IO.File]::WriteAllLines($Out, $lines, (New-Object System.Text.UTF8Encoding($false)))
Write-Host ("written: {0} ({1} lines)" -f $Out, $lines.Count)
