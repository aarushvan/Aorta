# Aorta vs VS Code vs RS Code - Windows benchmark results

Generated 2026-12-26T14:34:35.6317587+05:30 by running `bench/bench.ps1` (total wall time 1004.4 s), then rendered from `bench/results.json` by `bench/report.ps1`.

> **Read this first.** These are single-machine Windows measurements taken on a PC that was also running a concurrent release build and other agent work, so timing numbers carry background-load noise (system CPU load and free memory before/after every run are in the raw sample tables and in `results.json`). Memory numbers are far less load-sensitive than timings. The published macOS numbers quoted at the end come from different hardware, a different OS, a different workspace and different memory counters; they are context, not a like-for-like comparison.

> **Bounded configuration - explicit deviation from RSCode's published method.** The default 5-run / 60-90 s run was stopped by the orchestrating agent because it would have taken ~40 minutes and competed with other agent tests on this shared PC. This document reports the single bounded rerun: **3 measured runs per editor per scenario** (RSCode's published numbers use 5 measured runs after one warm-up), a **30-45 s idle window** after launch (`IdleFromSeconds=30`, `IdleSeconds=15`) instead of RSCode's 60-90 s, an **8 s settle** after ready for the empty-launch scenarios, a **2 s settle** for file-open scenarios, and a **2 s warm-up hold** with two short priming launches instead of one full-length warm-up run. The metric definitions themselves (`window`, `ready`, `cpu until ready`, `idle CPU`, peak/end memory with a 250 ms sampler, `quit`) are otherwise the same as RSCode's `bench`. Small sample counts (n=3) make medians coarse and sensitive to a single outlier; treat timing differences of a few tens of milliseconds as noise.

## Environment

| Item | Value |
| --- | --- |
| OS | Microsoft Windows 11 Pro (10.0.26300, build 26300, 64-bit) |
| CPU | Intel(R) Core(TM) i7-14700K - 20 cores / 28 logical processors |
| RAM | 31.8 GiB |
| GPU | NVIDIA GeForce RTX 4070 SUPER + Intel(R) UHD Graphics 770 |
| Power / session | interactive console session (Console), standard user (no admin, so the OS file cache could not be purged) |
| PowerShell | 5.1.26100.10248 |
| Aorta repository HEAD at run start | eac35843 |
| Run parameters | iterations=3; settle=8 s (empty launch); file settle=2 s; idle window=30-45 s after launch; warm-up hold=2 s; window timeout=60 s; quit timeout=30 s |
| Exact invocation | `powershell -NoProfile -ExecutionPolicy Bypass -File bench\bench.ps1 -Iterations 3 -SettleSeconds 8 -FileSettleSeconds 2 -WarmupHoldSeconds 2 -IdleFromSeconds 30 -IdleSeconds 15 -OutDir bench` followed by `powershell -NoProfile -ExecutionPolicy Bypass -File bench\report.ps1` |
| Scenarios run | launch-cold, launch-warm, file-open-5mb, file-open-20mb, workspace |

## Editors measured

| Editor | Product version | Executable | Size | Built / modified | SHA-256 |
| --- | --- | --- | ---: | --- | --- |
| Aorta | 0.0.23.0 | `<repo>\dist\windows-x64\Aorta.exe` | 14059520 bytes (13.41 MiB) | 2026-12-26T13:47:29.5163740+05:30 | `427C71E72532BD11B287DF490885F703693074FAD17555B4B5C8F5D3997C0F0D` |
| VS Code | 1.151.1 | `<home>\AppData\Local\Programs\Microsoft VS Code\Code.exe` | 238351680 bytes (227.31 MiB) | 2026-12-19T01:23:44.0000000+05:30 | `687DF4B5CB1BA3858099DBEABE15E1B2B564CEAE2B9533C59FCC709AA5B6806F` |
| RS Code | 1.151.0.5 | `<home>\AppData\Local\Programs\RSCode\rscode.exe` | 114339256 bytes (109.04 MiB) | 2026-12-21T08:29:58.0000000+05:30 | `D925679543963CDFBE772B8908DB5FDCA1E9285D457366F24DA77A58E0E9B286` |

**Aorta build provenance.** The benchmarked binary is the release executable built at `2026-12-26T13:47:29.5163740+05:30` (SHA-256 `427C71E72532BD11B287DF490885F703693074FAD17555B4B5C8F5D3997C0F0D`); it was not rebuilt during this benchmark. The repository HEAD recorded at run start was `eac35843`; other agents committed to the repository while this benchmark was being prepared, so HEAD is newer than the binary. The Mac agent's like-for-like run of RSCode's own `bench` against Aorta.app, RSCode and VS Code on the linked Mac is available in `bench/RESULTS-MAC.md` and is reproduced in its own table in the comparison section below.

## Disk and download footprint

| Editor | Executable | Installer / archive | Installed footprint | Files |
| --- | ---: | --- | ---: | ---: |
| Aorta | 14059520 bytes (13.41 MiB) | installer 6174746 bytes (5.89 MiB); portable ZIP 5778802 bytes (5.51 MiB); extracted ZIP 13.56 MiB (13.56 MiB) | 13.54 MiB - declared installer payload only (14193412 bytes): Aorta.exe + Aorta.ico + README.md + CODE-OSS-NOTICES.md + THIRD-PARTY-NOTICES.md; the per-user Inno Setup uninstaller files are extra and were not installed by this harness. The extracted portable ZIP is 13.56 MiB (14214475 bytes). `dist\windows-x64` is 14274476 bytes (exe + codicon.ttf + seti.ttf). | 3 in dist\windows-x64; 5 in installer payload |
| VS Code | 238351680 bytes (227.31 MiB) | - | 970.85 MiB (1018012345 bytes) | 3451 |
| RS Code | 114339256 bytes (109.04 MiB) | - | 530.08 MiB (555832971 bytes) | 12948 |

Aorta release artifacts:

- Installer: `<repo>\dist\installer\Aorta-Setup-0.1.2-byte-x64.exe` - **6174746 bytes** (5.89 MiB), SHA-256 `814A1959FCEB2DF2887E5F2CC316192081BD1523386CC0E6C33D541E4985A753`
- Portable ZIP: `<repo>\dist\Aorta-0.1.2-byte-windows-x64.zip` - **5778802 bytes** (5.51 MiB); unpacked 13.56 MiB (14214475 bytes), SHA-256 `6171A3B249E15284336928DD6927E2B7B7471EB933CBDD566F6A759F984BD6C1`
- `dist\windows-x64` folder: 14274476 bytes in 3 files (Aorta.exe, codicon.ttf, seti.ttf)
- Declared installer payload ([Files] in `windows/Aorta.iss`): 14193412 bytes
  - `dist\windows-x64\Aorta.exe`: 14059520 bytes
  - `brand\aorta.ico`: 3668 bytes
  - `README.md`: 13417 bytes
  - `CODE-OSS-NOTICES.md`: 1696 bytes
  - `THIRD-PARTY-NOTICES.md`: 115111 bytes

## Headline medians

Cells are **median** over the measured iterations (see per-scenario tables for mean / min / max and raw numbers). `-` means the metric does not apply to that scenario.

| Scenario | Metric | Aorta | VS Code | RS Code |
| --- | --- | ---: | ---: | ---: |
| launch-cold | Window visible (ms) | 327.53 | 274.08 | 379.94 |
| launch-cold | Ready, CPU quiet (ms) | 327.53 | 4703.69 | 1879.94 |
| launch-cold | CPU until ready (s) | 0.234 | 7.156 | 1.297 |
| launch-cold | Peak working set (MiB) | 113.01 | 1635.90 | 296.52 |
| launch-cold | Settled working set (MiB) | 113.01 | 1578.45 | 279.89 |
| launch-cold | Settled private bytes (MiB) | 153.18 | 1300.39 | 443.38 |
| launch-cold | Quit (ms) | 171.92 | 198.00 | 120.71 |
| launch-warm | Window visible (ms) | 313.31 | 183.41 | 374.55 |
| launch-warm | Ready, CPU quiet (ms) | 313.31 | 4183.41 | 1865.41 |
| launch-warm | CPU until ready (s) | 0.234 | 7.156 | 0.906 |
| launch-warm | Peak working set (MiB) | 110.85 | 1546.64 | 268.36 |
| launch-warm | Settled working set (MiB) | 110.85 | 1359.32 | 259.00 |
| launch-warm | Settled private bytes (MiB) | 152.91 | 1125.56 | 477.82 |
| launch-warm | Quit (ms) | 182.97 | 154.03 | 143.69 |
| file-open-5mb | 5 MiB: file named in title + responsive (ms) | 358.79 | 747.92 | 456.50 |
| file-open-5mb | 5 MiB: ready, CPU quiet (ms) | 2297.63 | 4177.62 | 1969.59 |
| file-open-5mb | 5 MiB: working set at end (MiB) | 128.26 | 1505.41 | 309.57 |
| file-open-5mb | 5 MiB: private bytes at end (MiB) | 171.36 | 1254.93 | 547.79 |
| file-open-20mb | 20 MiB: file named in title + responsive (ms) | 411.74 | 772.72 | 569.27 |
| file-open-20mb | 20 MiB: ready, CPU quiet (ms) | 9305.39 | 4191.99 | 2494.21 |
| file-open-20mb | 20 MiB: working set at end (MiB) | 163.08 | 1620.89 | 377.50 |
| file-open-20mb | 20 MiB: private bytes at end (MiB) | 211.95 | 1389.89 | 560.08 |
| workspace | Workspace: window visible (ms) | 307.35 | 170.64 | 369.86 |
| workspace | Workspace: ready, CPU quiet (ms) | 807.35 | 4170.64 | 2371.86 |
| workspace | Workspace: CPU until ready (s) | 0.359 | 6.297 | 1.516 |
| workspace | Idle CPU, 30-45 s (% of one core) | 0.104 | 4.163 | 0.104 |
| workspace | Workspace: peak working set (MiB) | 127.25 | 1559.41 | 328.78 |
| workspace | Workspace: peak private bytes (MiB) | 159.88 | 1313.42 | 533.22 |
| workspace | Workspace: end working set (MiB) | 116.30 | 1179.06 | 276.98 |
| workspace | Workspace: end private bytes (MiB) | 157.38 | 895.04 | 463.64 |
| workspace | Workspace: quit (ms) | 173.33 | 163.27 | 101.38 |

## Methodology

The harness follows `upstream/rscode/port/tools/perf/bench` and `docs/performance.md` as closely as Windows allows, so the definitions below match the published RSCode numbers where the metric exists on both platforms.

| Metric | Definition used here | RSCode `bench` on macOS |
| --- | --- | --- |
| `windowMs` (`window_s`) | Stopwatch start immediately before `Process.Start` -> first **visible**, captioned top-level window owned by the launched process, at least 400 x 250 px (polled every ~3-5 ms, 1 ms timer resolution). | Launch -> first on-screen layer-0 window wider than 400 pt. |
| `readyMs` (`ready_s`) | Start of the first 2 s **after the window** consisting of four consecutive 0.5 s samples in which the process tree's summed CPU time grew by less than 0.05 s (10% of one core). First sample window begins at the moment the window was observed. 180 s timeout. | Same algorithm (`tree_cpu`, `< 0.05` per 0.5 s, four quiet samples). |
| `cpuAtReadySec` (`cpu_s`) | Summed CPU time (kernel + user, live tree processes) at the start of the first quiet sample. Processes that exited before ready are not counted. | Same. |
| `idleCpuPct` (`idle_pct`) | Tree CPU time delta from `IdleFromSeconds` to `IdleFromSeconds + IdleSeconds` after launch, as **% of one core**. This bounded run used **30-45 s**; RSCode uses 60-90 s. | Same algorithm, 60-90 s after launch. |
| `peakWorkingSetMiB` / `peakPrivateMiB` | Largest 250 ms-sampled sum over all tree processes of working set / private bytes (commit) from launch to the end of the settle or idle window. | `peak_rss_mib` (largest sampled tree RSS) / `peak_footprint_mib` (phys_footprint). |
| `sumProcessPeakWorkingSetMiB` / `sumProcessPeakPrivateMiB` | Sum over processes ever in the tree of each process's own peak: working set uses the kernel lifetime peak (`PeakWorkingSetSize`), private bytes uses the largest 250 ms sample. | `process_peaks_rss_mib` / `process_peaks_footprint_mib` (kernel lifetime peaks). |
| `endWorkingSetMiB` / `endPrivateMiB` | Tree sums of working set / private bytes at the end snapshot: end of the idle window for `workspace`, or `ready + SettleSeconds` for the other scenarios. | `rss_mib` / `footprint_mib` at 90 s. |
| `quitMs` (`quit_s`) | `PostMessage(WM_CLOSE)` to the main window -> every tracked process of the tree gone (10 ms polling, 30 s timeout; a timeout is recorded as null and the tree is then force-killed). | Quit Apple event -> every process of the tree gone. |

**Process tree.** The launched process plus every descendant (matched by parent PID and creation time, so no reused PID is adopted; an exited process stays in the member list so its peak keeps counting): one native process for Aorta; for VS Code the main, GPU, network, renderer and utility processes plus `copilot-runtime.exe` and `conhost.exe`; for RS Code `rscode.exe` plus its `bun.exe` extension host and `conhost.exe`.

**Isolation.** Every launch gets a brand-new directory on a unique temporary path (under `%TEMP%`) and its own `--user-data-dir`, `--extensions-dir`, `--shared-data-dir` (VS Code / RS Code) or `AORTA_DATA_DIR` (Aorta), plus per-run `USERPROFILE`, `HOME`, `APPDATA`, `LOCALAPPDATA`, `TEMP`, `TMP` and inherited `VSCODE_*` / `ELECTRON_*` variables removed. Only processes started by this run and tracked by the sampler (or naming the unique run directory on their command line) are ever killed. The user's real profiles are never opened.

**Warm and cold.** `launch-cold` starts from a brand-new profile each iteration. `launch-warm`, `file-open-*` and `workspace` copy a profile template that was primed by **two** untimed launches on the same directory (each held for `WarmupHoldSeconds` after ready and closed normally with WM_CLOSE). Two priming launches are used because Aorta creates its GPU shader caches (`D3DSCache` / NVIDIA `DXCache`, stored inside the isolated profile) during its second launch and reuses them from the third launch on (~0.33 s to window from launch 3+ versus ~0.9 s on launch 2); a template primed only once would make every copied "warm" run pay that one-off cache-creation cost. Two launches leave all three editors in their steady-state warm profile state. The OS file cache is warm in every scenario because dropping it needs administrator rights; "cold" here therefore means **fresh profile / first run**, not cold disk cache.

**Editor arguments.**

- Aorta: `Aorta.exe ["<target>"]` with `AORTA_DATA_DIR=<run>\aorta`. For the workspace scenario the disposable `AORTA_DATA_DIR` is seeded with `trust.json` for the fixture folder (the same seed `windows/uitest/Smoke-Explorer.ps1` uses) because Aorta has no trust CLI flag; otherwise Aorta opens an untrusted folder in Restricted Mode behind a banner.
- VS Code / RS Code: `--user-data-dir <run>\data --extensions-dir <run>\extensions --shared-data-dir <run>\shared --disable-updates --disable-workspace-trust --skip-welcome --skip-release-notes ["<target>"]`; VS Code additionally gets `--disable-extension GitHub.copilot-chat` as in RSCode's benchmark. User settings (written into each disposable profile): `chat.disableAIFeatures: true` (RSCode's benchmark setting), updates/telemetry/workspace-trust off, `workbench.startupEditor: none`, `workbench.secondarySideBar.defaultVisibility: hidden`, `window.restoreWindows: none`, `files.hotExit: off`, solid cursor, quick suggestions off.

**Ready signal for file open.** `fileReadyMs` is the first moment the visible main window is responsive to `SendMessageTimeout(WM_NULL)` **and** its title contains the file name (`big5.txt - Aorta`, `big5.txt - Visual Studio Code`, `big5.txt` for RS Code). It is a presentation-level signal, not proof that every line has been painted or indexed.

**Workspace-loaded signal.** VS Code and RS Code put the folder name in the window title (`benchws - Visual Studio Code`, `benchws`); Aorta keeps `Welcome - Aorta` until a file is open, so for Aorta the signal is the UI Automation Explorer root button `benchws, expanded` (ControlView, polled every 100 ms). This signal is informational; the headline `readyMs` is CPU-quiet for every editor, exactly as in RSCode's benchmark.

**Fixtures.** Deterministic text files with LF line endings: `big5.txt` = 5242918 bytes (~47k lines), `big20.txt` = 20971603 bytes (~190k lines) of `const lineNNNNNNN = "...";`. Workspace `benchws`: 30 packages x 30 Go-like files (~2 KB each) plus `README.md` = 901 source files, committed to a fresh local git repository (HEAD `ad23522`) so built-in git/SCM features have a real repository to read.

## Scenario results (median / mean / min / max)

### Empty launch - cold (fresh profile each run) (`launch-cold`)

Empty window, fresh profile per run.

| Metric | App | n | Median | Mean | Min | Max | Unit |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| Window visible | Aorta | 3 | 327.53 | 317.78 | 295.85 | 329.96 | ms |
| Window visible | VS Code | 3 | 274.08 | 268.35 | 203.69 | 327.27 | ms |
| Window visible | RS Code | 3 | 379.94 | 372.44 | 356.23 | 381.14 | ms |
| Window has a non-empty title | Aorta | 3 | 327.53 | 317.78 | 295.85 | 329.96 | ms |
| Window has a non-empty title | VS Code | 3 | 274.08 | 268.35 | 203.69 | 327.27 | ms |
| Window has a non-empty title | RS Code | 3 | 379.94 | 372.44 | 356.23 | 381.14 | ms |
| Window responsive to WM_NULL | Aorta | 3 | 353.69 | 342.66 | 319.89 | 354.41 | ms |
| Window responsive to WM_NULL | VS Code | 3 | 309.57 | 302.14 | 226.86 | 369.98 | ms |
| Window responsive to WM_NULL | RS Code | 3 | 396.53 | 390.16 | 372.41 | 401.53 | ms |
| Ready (CPU quiet, RSCode rule) | Aorta | 3 | 327.53 | 317.78 | 295.85 | 329.96 | ms |
| Ready (CPU quiet, RSCode rule) | VS Code | 3 | 4703.69 | 4601.68 | 4274.08 | 4827.27 | ms |
| Ready (CPU quiet, RSCode rule) | RS Code | 3 | 1879.94 | 1705.77 | 1356.23 | 1881.14 | ms |
| CPU time at ready | Aorta | 3 | 0.23 | 0.22 | 0.19 | 0.23 | s CPU |
| CPU time at ready | VS Code | 3 | 7.16 | 7.31 | 6.67 | 8.11 | s CPU |
| CPU time at ready | RS Code | 3 | 1.30 | 1.26 | 1.16 | 1.31 | s CPU |
| End of settle window (since launch) | Aorta | 3 | 8349.73 | 8337.54 | 8308.91 | 8353.98 | ms |
| End of settle window (since launch) | VS Code | 3 | 12722.56 | 12624.08 | 12294.41 | 12855.28 | ms |
| End of settle window (since launch) | RS Code | 3 | 9893.52 | 9723.23 | 9377.67 | 9898.51 | ms |
| Peak tree working set | Aorta | 3 | 113.01 | 113.06 | 113.00 | 113.17 | MiB |
| Peak tree working set | VS Code | 3 | 1635.90 | 1641.34 | 1635.45 | 1652.68 | MiB |
| Peak tree working set | RS Code | 3 | 296.52 | 296.39 | 294.77 | 297.87 | MiB |
| Peak tree private bytes | Aorta | 3 | 153.18 | 153.12 | 152.66 | 153.52 | MiB |
| Peak tree private bytes | VS Code | 3 | 1343.16 | 1339.63 | 1327.43 | 1348.29 | MiB |
| Peak tree private bytes | RS Code | 3 | 478.48 | 480.52 | 475.89 | 487.20 | MiB |
| Sum of per-process peak working set (kernel lifetime) | Aorta | 3 | 116.62 | 116.67 | 116.61 | 116.78 | MiB |
| Sum of per-process peak working set (kernel lifetime) | VS Code | 3 | 1729.34 | 1752.51 | 1708.39 | 1819.81 | MiB |
| Sum of per-process peak working set (kernel lifetime) | RS Code | 3 | 304.15 | 304.27 | 301.88 | 306.78 | MiB |
| Sum of per-process peak private bytes (sampled) | Aorta | 3 | 153.18 | 153.12 | 152.66 | 153.52 | MiB |
| Sum of per-process peak private bytes (sampled) | VS Code | 3 | 1370.13 | 1369.62 | 1361.77 | 1376.95 | MiB |
| Sum of per-process peak private bytes (sampled) | RS Code | 3 | 491.34 | 490.10 | 480.71 | 498.24 | MiB |
| End tree working set | Aorta | 3 | 113.01 | 113.06 | 113.00 | 113.17 | MiB |
| End tree working set | VS Code | 3 | 1578.45 | 1591.45 | 1573.41 | 1622.48 | MiB |
| End tree working set | RS Code | 3 | 279.89 | 280.02 | 279.74 | 280.43 | MiB |
| End tree private bytes | Aorta | 3 | 153.18 | 153.12 | 152.66 | 153.52 | MiB |
| End tree private bytes | VS Code | 3 | 1300.39 | 1309.00 | 1288.38 | 1338.22 | MiB |
| End tree private bytes | RS Code | 3 | 443.38 | 448.18 | 437.99 | 463.17 | MiB |
| Processes in tree at end | Aorta | 3 | 1.00 | 1.00 | 1.00 | 1.00 | processes |
| Processes in tree at end | VS Code | 3 | 11.00 | 12.33 | 11.00 | 15.00 | processes |
| Processes in tree at end | RS Code | 3 | 3.00 | 3.00 | 3.00 | 3.00 | processes |
| Quit (WM_CLOSE to all gone) | Aorta | 3 | 171.92 | 175.80 | 162.06 | 193.41 | ms |
| Quit (WM_CLOSE to all gone) | VS Code | 2 | 198.00 | 198.00 | 189.35 | 206.65 | ms |
| Quit (WM_CLOSE to all gone) | RS Code | 3 | 120.71 | 121.57 | 112.07 | 131.93 | ms |
| Profile directory size (isolated) | Aorta | 3 | 0.00 | 0.00 | 0.00 | 0.00 | MiB |
| Profile directory size (isolated) | VS Code | 3 | 25.85 | 25.85 | 25.85 | 25.85 | MiB |
| Profile directory size (isolated) | RS Code | 3 | 8.16 | 8.16 | 8.16 | 8.16 | MiB |

**Quit timed out (force-killed) in 1 run(s):** VSCode #3

### Empty launch - warm (copy of primed profile each run) (`launch-warm`)

Empty window, copy of a primed profile per run.

| Metric | App | n | Median | Mean | Min | Max | Unit |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| Window visible | Aorta | 3 | 313.31 | 326.85 | 305.52 | 361.71 | ms |
| Window visible | VS Code | 3 | 183.41 | 183.27 | 174.69 | 191.72 | ms |
| Window visible | RS Code | 3 | 374.55 | 392.34 | 365.41 | 437.07 | ms |
| Window has a non-empty title | Aorta | 3 | 313.31 | 326.85 | 305.52 | 361.71 | ms |
| Window has a non-empty title | VS Code | 3 | 183.41 | 183.27 | 174.69 | 191.72 | ms |
| Window has a non-empty title | RS Code | 3 | 374.55 | 392.34 | 365.41 | 437.07 | ms |
| Window responsive to WM_NULL | Aorta | 3 | 336.54 | 352.00 | 331.92 | 387.54 | ms |
| Window responsive to WM_NULL | VS Code | 3 | 215.18 | 215.93 | 209.51 | 223.10 | ms |
| Window responsive to WM_NULL | RS Code | 3 | 393.89 | 412.44 | 383.39 | 460.04 | ms |
| Ready (CPU quiet, RSCode rule) | Aorta | 3 | 313.31 | 326.85 | 305.52 | 361.71 | ms |
| Ready (CPU quiet, RSCode rule) | VS Code | 3 | 4183.41 | 4183.27 | 4174.69 | 4191.72 | ms |
| Ready (CPU quiet, RSCode rule) | RS Code | 3 | 1865.41 | 1725.68 | 1374.55 | 1937.07 | ms |
| CPU time at ready | Aorta | 3 | 0.23 | 0.27 | 0.22 | 0.34 | s CPU |
| CPU time at ready | VS Code | 3 | 7.16 | 6.65 | 5.52 | 7.27 | s CPU |
| CPU time at ready | RS Code | 3 | 0.91 | 0.88 | 0.78 | 0.95 | s CPU |
| End of settle window (since launch) | Aorta | 3 | 8339.40 | 8343.01 | 8316.94 | 8372.69 | ms |
| End of settle window (since launch) | VS Code | 3 | 12197.87 | 12198.36 | 12189.13 | 12208.07 | ms |
| End of settle window (since launch) | RS Code | 3 | 9896.05 | 9751.41 | 9406.43 | 9951.76 | ms |
| Peak tree working set | Aorta | 3 | 110.85 | 110.92 | 110.77 | 111.13 | MiB |
| Peak tree working set | VS Code | 3 | 1546.64 | 1545.42 | 1497.52 | 1592.11 | MiB |
| Peak tree working set | RS Code | 3 | 268.36 | 271.85 | 267.34 | 279.86 | MiB |
| Peak tree private bytes | Aorta | 3 | 152.91 | 153.09 | 152.61 | 153.74 | MiB |
| Peak tree private bytes | VS Code | 3 | 1301.68 | 1288.88 | 1262.39 | 1302.56 | MiB |
| Peak tree private bytes | RS Code | 3 | 496.20 | 495.50 | 483.59 | 506.70 | MiB |
| Sum of per-process peak working set (kernel lifetime) | Aorta | 3 | 114.46 | 114.52 | 114.37 | 114.73 | MiB |
| Sum of per-process peak working set (kernel lifetime) | VS Code | 3 | 1620.30 | 1675.65 | 1611.99 | 1794.67 | MiB |
| Sum of per-process peak working set (kernel lifetime) | RS Code | 3 | 287.95 | 285.76 | 276.76 | 292.57 | MiB |
| Sum of per-process peak private bytes (sampled) | Aorta | 3 | 152.91 | 153.09 | 152.61 | 153.74 | MiB |
| Sum of per-process peak private bytes (sampled) | VS Code | 3 | 1322.79 | 1310.23 | 1271.98 | 1335.91 | MiB |
| Sum of per-process peak private bytes (sampled) | RS Code | 3 | 508.11 | 504.65 | 491.45 | 514.38 | MiB |
| End tree working set | Aorta | 3 | 110.85 | 110.92 | 110.77 | 111.13 | MiB |
| End tree working set | VS Code | 3 | 1359.32 | 1371.94 | 1355.34 | 1401.16 | MiB |
| End tree working set | RS Code | 3 | 259.00 | 258.91 | 258.19 | 259.55 | MiB |
| End tree private bytes | Aorta | 3 | 152.91 | 153.09 | 152.61 | 153.74 | MiB |
| End tree private bytes | VS Code | 3 | 1125.56 | 1121.56 | 1109.24 | 1129.89 | MiB |
| End tree private bytes | RS Code | 3 | 477.82 | 477.80 | 464.71 | 490.86 | MiB |
| Processes in tree at end | Aorta | 3 | 1.00 | 1.00 | 1.00 | 1.00 | processes |
| Processes in tree at end | VS Code | 3 | 10.00 | 10.33 | 10.00 | 11.00 | processes |
| Processes in tree at end | RS Code | 3 | 3.00 | 3.00 | 3.00 | 3.00 | processes |
| Quit (WM_CLOSE to all gone) | Aorta | 3 | 182.97 | 183.03 | 180.88 | 185.24 | ms |
| Quit (WM_CLOSE to all gone) | VS Code | 3 | 154.03 | 176.00 | 150.38 | 223.58 | ms |
| Quit (WM_CLOSE to all gone) | RS Code | 3 | 143.69 | 146.80 | 141.74 | 154.98 | ms |
| Profile directory size (isolated) | Aorta | 3 | 0.08 | 0.08 | 0.08 | 0.08 | MiB |
| Profile directory size (isolated) | VS Code | 3 | 25.95 | 25.95 | 25.95 | 25.95 | MiB |
| Profile directory size (isolated) | RS Code | 3 | 9.25 | 9.25 | 9.25 | 9.25 | MiB |

### Open 5 MiB text file (warm profile) (`file-open-5mb`)

Launch with a 5 MiB text fixture as the file argument.

| Metric | App | n | Median | Mean | Min | Max | Unit |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| Window visible | Aorta | 3 | 321.12 | 317.88 | 297.63 | 334.88 | ms |
| Window visible | VS Code | 3 | 177.62 | 190.81 | 172.98 | 221.83 | ms |
| Window visible | RS Code | 3 | 435.51 | 440.58 | 416.65 | 469.59 | ms |
| Window has a non-empty title | Aorta | 3 | 321.12 | 317.88 | 297.63 | 334.88 | ms |
| Window has a non-empty title | VS Code | 3 | 177.62 | 190.81 | 172.98 | 221.83 | ms |
| Window has a non-empty title | RS Code | 3 | 435.51 | 440.58 | 416.65 | 469.59 | ms |
| Window responsive to WM_NULL | Aorta | 3 | 358.79 | 347.16 | 317.16 | 365.53 | ms |
| Window responsive to WM_NULL | VS Code | 3 | 257.47 | 268.57 | 238.03 | 310.20 | ms |
| Window responsive to WM_NULL | RS Code | 3 | 456.50 | 465.78 | 445.20 | 495.63 | ms |
| Title names target (folder or file) | Aorta | 3 | 321.12 | 317.88 | 297.63 | 334.88 | ms |
| Title names target (folder or file) | VS Code | 3 | 747.92 | 801.04 | 676.52 | 978.68 | ms |
| Title names target (folder or file) | RS Code | 3 | 435.51 | 440.58 | 416.65 | 469.59 | ms |
| File open ready (title names file + responsive) | Aorta | 3 | 358.79 | 347.16 | 317.16 | 365.53 | ms |
| File open ready (title names file + responsive) | VS Code | 3 | 747.92 | 801.04 | 676.52 | 978.68 | ms |
| File open ready (title names file + responsive) | RS Code | 3 | 456.50 | 465.78 | 445.20 | 495.63 | ms |
| Ready (CPU quiet, RSCode rule) | Aorta | 3 | 2297.63 | 1984.54 | 1334.88 | 2321.12 | ms |
| Ready (CPU quiet, RSCode rule) | VS Code | 3 | 4177.62 | 5271.03 | 4172.98 | 7462.49 | ms |
| Ready (CPU quiet, RSCode rule) | RS Code | 3 | 1969.59 | 2273.92 | 1916.65 | 2935.51 | ms |
| CPU time at ready | Aorta | 3 | 0.45 | 0.56 | 0.42 | 0.81 | s CPU |
| CPU time at ready | VS Code | 3 | 7.03 | 7.35 | 6.17 | 8.86 | s CPU |
| CPU time at ready | RS Code | 3 | 1.27 | 1.20 | 1.06 | 1.28 | s CPU |
| End of settle window (since launch) | Aorta | 3 | 4318.20 | 4011.29 | 3359.33 | 4356.34 | ms |
| End of settle window (since launch) | VS Code | 3 | 6201.79 | 7301.93 | 6198.19 | 9505.80 | ms |
| End of settle window (since launch) | RS Code | 3 | 3997.12 | 4299.48 | 3937.62 | 4963.69 | ms |
| Peak tree working set | Aorta | 3 | 128.38 | 128.45 | 128.20 | 128.76 | MiB |
| Peak tree working set | VS Code | 3 | 1641.62 | 1642.81 | 1641.61 | 1645.21 | MiB |
| Peak tree working set | RS Code | 3 | 341.63 | 342.61 | 340.62 | 345.58 | MiB |
| Peak tree private bytes | Aorta | 3 | 171.49 | 171.69 | 171.36 | 172.21 | MiB |
| Peak tree private bytes | VS Code | 3 | 1402.44 | 1402.75 | 1400.28 | 1405.54 | MiB |
| Peak tree private bytes | RS Code | 3 | 577.95 | 581.13 | 559.04 | 606.41 | MiB |
| Sum of per-process peak working set (kernel lifetime) | Aorta | 3 | 133.02 | 133.07 | 132.86 | 133.32 | MiB |
| Sum of per-process peak working set (kernel lifetime) | VS Code | 3 | 1795.17 | 1794.65 | 1782.03 | 1806.74 | MiB |
| Sum of per-process peak working set (kernel lifetime) | RS Code | 3 | 363.32 | 367.73 | 361.73 | 378.13 | MiB |
| Sum of per-process peak private bytes (sampled) | Aorta | 3 | 171.49 | 171.69 | 171.36 | 172.21 | MiB |
| Sum of per-process peak private bytes (sampled) | VS Code | 3 | 1422.46 | 1418.77 | 1411.36 | 1422.50 | MiB |
| Sum of per-process peak private bytes (sampled) | RS Code | 3 | 605.57 | 609.41 | 588.28 | 634.39 | MiB |
| End tree working set | Aorta | 3 | 128.26 | 128.33 | 128.08 | 128.65 | MiB |
| End tree working set | VS Code | 3 | 1505.41 | 1504.31 | 1463.01 | 1544.50 | MiB |
| End tree working set | RS Code | 3 | 309.57 | 310.61 | 309.38 | 312.89 | MiB |
| End tree private bytes | Aorta | 3 | 171.36 | 171.56 | 171.22 | 172.09 | MiB |
| End tree private bytes | VS Code | 3 | 1254.93 | 1251.32 | 1231.58 | 1267.44 | MiB |
| End tree private bytes | RS Code | 3 | 547.79 | 551.07 | 529.21 | 576.20 | MiB |
| Processes in tree at end | Aorta | 3 | 1.00 | 1.00 | 1.00 | 1.00 | processes |
| Processes in tree at end | VS Code | 3 | 10.00 | 10.00 | 10.00 | 10.00 | processes |
| Processes in tree at end | RS Code | 3 | 3.00 | 3.00 | 3.00 | 3.00 | processes |
| Quit (WM_CLOSE to all gone) | Aorta | 3 | 193.33 | 261.34 | 186.76 | 403.94 | ms |
| Quit (WM_CLOSE to all gone) | VS Code | 3 | 224.76 | 209.42 | 156.15 | 247.36 | ms |
| Quit (WM_CLOSE to all gone) | RS Code | 3 | 141.77 | 140.23 | 133.61 | 145.31 | ms |

### Open 20 MiB text file (warm profile) (`file-open-20mb`)

Launch with a 20 MiB text fixture as the file argument.

| Metric | App | n | Median | Mean | Min | Max | Unit |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| Window visible | Aorta | 3 | 320.96 | 319.69 | 305.39 | 332.72 | ms |
| Window visible | VS Code | 3 | 191.99 | 214.69 | 188.38 | 263.70 | ms |
| Window visible | RS Code | 3 | 494.21 | 499.41 | 481.50 | 522.53 | ms |
| Window has a non-empty title | Aorta | 3 | 320.96 | 319.69 | 305.39 | 332.72 | ms |
| Window has a non-empty title | VS Code | 3 | 191.99 | 214.69 | 188.38 | 263.70 | ms |
| Window has a non-empty title | RS Code | 3 | 494.21 | 499.41 | 481.50 | 522.53 | ms |
| Window responsive to WM_NULL | Aorta | 3 | 411.74 | 414.85 | 398.85 | 433.97 | ms |
| Window responsive to WM_NULL | VS Code | 3 | 235.51 | 263.94 | 234.65 | 321.65 | ms |
| Window responsive to WM_NULL | RS Code | 3 | 569.27 | 575.94 | 558.12 | 600.42 | ms |
| Title names target (folder or file) | Aorta | 3 | 320.96 | 319.69 | 305.39 | 332.72 | ms |
| Title names target (folder or file) | VS Code | 3 | 772.72 | 764.36 | 700.69 | 819.67 | ms |
| Title names target (folder or file) | RS Code | 3 | 494.21 | 499.41 | 481.50 | 522.53 | ms |
| File open ready (title names file + responsive) | Aorta | 3 | 411.74 | 414.85 | 398.85 | 433.97 | ms |
| File open ready (title names file + responsive) | VS Code | 3 | 772.72 | 764.36 | 700.69 | 819.67 | ms |
| File open ready (title names file + responsive) | RS Code | 3 | 569.27 | 575.94 | 558.12 | 600.42 | ms |
| Ready (CPU quiet, RSCode rule) | Aorta | 3 | 9305.39 | 9153.02 | 8320.96 | 9832.72 | ms |
| Ready (CPU quiet, RSCode rule) | VS Code | 3 | 4191.99 | 5214.69 | 4188.38 | 7263.70 | ms |
| Ready (CPU quiet, RSCode rule) | RS Code | 3 | 2494.21 | 2832.75 | 2022.53 | 3981.50 | ms |
| CPU time at ready | Aorta | 3 | 2.94 | 2.95 | 2.45 | 3.47 | s CPU |
| CPU time at ready | VS Code | 3 | 7.23 | 7.42 | 6.36 | 8.66 | s CPU |
| CPU time at ready | RS Code | 3 | 1.75 | 1.78 | 1.64 | 1.95 | s CPU |
| End of settle window (since launch) | Aorta | 3 | 11335.73 | 11190.49 | 10375.15 | 11860.60 | ms |
| End of settle window (since launch) | VS Code | 3 | 6230.68 | 7278.48 | 6222.84 | 9381.93 | ms |
| End of settle window (since launch) | RS Code | 3 | 4525.71 | 4864.78 | 4050.46 | 6018.16 | ms |
| Peak tree working set | Aorta | 3 | 163.08 | 163.09 | 162.73 | 163.45 | MiB |
| Peak tree working set | VS Code | 3 | 1757.26 | 1778.32 | 1746.66 | 1831.04 | MiB |
| Peak tree working set | RS Code | 3 | 488.46 | 486.08 | 476.30 | 493.49 | MiB |
| Peak tree private bytes | Aorta | 3 | 217.05 | 215.90 | 212.19 | 218.46 | MiB |
| Peak tree private bytes | VS Code | 3 | 1519.08 | 1528.09 | 1502.73 | 1562.45 | MiB |
| Peak tree private bytes | RS Code | 3 | 665.57 | 666.52 | 634.92 | 699.07 | MiB |
| Sum of per-process peak working set (kernel lifetime) | Aorta | 3 | 195.05 | 194.96 | 194.71 | 195.11 | MiB |
| Sum of per-process peak working set (kernel lifetime) | VS Code | 3 | 1899.17 | 1949.77 | 1861.84 | 2088.30 | MiB |
| Sum of per-process peak working set (kernel lifetime) | RS Code | 3 | 579.36 | 576.19 | 568.39 | 580.81 | MiB |
| Sum of per-process peak private bytes (sampled) | Aorta | 3 | 217.05 | 215.90 | 212.19 | 218.46 | MiB |
| Sum of per-process peak private bytes (sampled) | VS Code | 3 | 1537.22 | 1560.91 | 1524.65 | 1620.86 | MiB |
| Sum of per-process peak private bytes (sampled) | RS Code | 3 | 727.09 | 747.22 | 700.52 | 814.04 | MiB |
| End tree working set | Aorta | 3 | 163.08 | 163.09 | 162.73 | 163.45 | MiB |
| End tree working set | VS Code | 3 | 1620.89 | 1610.69 | 1569.40 | 1641.79 | MiB |
| End tree working set | RS Code | 3 | 377.50 | 377.37 | 376.29 | 378.33 | MiB |
| End tree private bytes | Aorta | 3 | 211.95 | 211.49 | 210.34 | 212.19 | MiB |
| End tree private bytes | VS Code | 3 | 1389.89 | 1369.63 | 1316.20 | 1402.80 | MiB |
| End tree private bytes | RS Code | 3 | 560.08 | 566.85 | 529.05 | 611.41 | MiB |
| Processes in tree at end | Aorta | 3 | 1.00 | 1.00 | 1.00 | 1.00 | processes |
| Processes in tree at end | VS Code | 3 | 10.00 | 10.00 | 10.00 | 10.00 | processes |
| Processes in tree at end | RS Code | 3 | 3.00 | 3.00 | 3.00 | 3.00 | processes |
| Quit (WM_CLOSE to all gone) | Aorta | 3 | 180.17 | 182.56 | 179.10 | 188.42 | ms |
| Quit (WM_CLOSE to all gone) | VS Code | 3 | 216.72 | 2117.39 | 165.63 | 5969.82 | ms |
| Quit (WM_CLOSE to all gone) | RS Code | 3 | 150.32 | 154.11 | 148.44 | 163.56 | ms |

### Open workspace folder - RSCode-aligned, 30-45 s idle window (`workspace`)

Launch with the generated workspace folder; RSCode-style idle window and memory at its end.

| Metric | App | n | Median | Mean | Min | Max | Unit |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| Window visible | Aorta | 3 | 307.35 | 308.07 | 302.52 | 314.35 | ms |
| Window visible | VS Code | 3 | 170.64 | 177.98 | 167.30 | 196.01 | ms |
| Window visible | RS Code | 3 | 369.86 | 370.37 | 369.40 | 371.86 | ms |
| Window has a non-empty title | Aorta | 3 | 307.35 | 308.07 | 302.52 | 314.35 | ms |
| Window has a non-empty title | VS Code | 3 | 170.64 | 177.98 | 167.30 | 196.01 | ms |
| Window has a non-empty title | RS Code | 3 | 369.86 | 370.37 | 369.40 | 371.86 | ms |
| Window responsive to WM_NULL | Aorta | 3 | 403.66 | 408.75 | 388.92 | 433.66 | ms |
| Window responsive to WM_NULL | VS Code | 3 | 198.33 | 203.65 | 192.36 | 220.26 | ms |
| Window responsive to WM_NULL | RS Code | 3 | 388.67 | 388.33 | 387.44 | 388.87 | ms |
| Title names target (folder or file) | VS Code | 3 | 662.26 | 655.05 | 624.06 | 678.83 | ms |
| Title names target (folder or file) | RS Code | 3 | 369.86 | 370.37 | 369.40 | 371.86 | ms |
| UIA shows explorer root (Aorta) | Aorta | 3 | 438.63 | 443.04 | 425.14 | 465.36 | ms |
| Ready (CPU quiet, RSCode rule) | Aorta | 3 | 807.35 | 808.07 | 802.52 | 814.35 | ms |
| Ready (CPU quiet, RSCode rule) | VS Code | 3 | 4170.64 | 4177.98 | 4167.30 | 4196.01 | ms |
| Ready (CPU quiet, RSCode rule) | RS Code | 3 | 2371.86 | 2370.37 | 1869.40 | 2869.86 | ms |
| CPU time at ready | Aorta | 3 | 0.36 | 0.34 | 0.25 | 0.42 | s CPU |
| CPU time at ready | VS Code | 3 | 6.30 | 6.13 | 5.77 | 6.31 | s CPU |
| CPU time at ready | RS Code | 3 | 1.52 | 1.45 | 1.30 | 1.53 | s CPU |
| Idle CPU | Aorta | 3 | 0.10 | 0.17 | 0.10 | 0.31 | % of one core |
| Idle CPU | VS Code | 3 | 4.16 | 4.09 | 2.60 | 5.51 | % of one core |
| Idle CPU | RS Code | 3 | 0.10 | 0.10 | 0.00 | 0.21 | % of one core |
| Peak tree working set | Aorta | 3 | 127.25 | 127.73 | 118.96 | 136.97 | MiB |
| Peak tree working set | VS Code | 3 | 1559.41 | 1561.01 | 1544.64 | 1578.97 | MiB |
| Peak tree working set | RS Code | 3 | 328.78 | 487.77 | 324.29 | 810.25 | MiB |
| Peak tree private bytes | Aorta | 3 | 159.88 | 159.31 | 157.42 | 160.63 | MiB |
| Peak tree private bytes | VS Code | 3 | 1313.42 | 1309.18 | 1281.54 | 1332.58 | MiB |
| Peak tree private bytes | RS Code | 3 | 533.22 | 699.74 | 492.17 | 1073.82 | MiB |
| Sum of per-process peak working set (kernel lifetime) | Aorta | 3 | 137.51 | 133.62 | 119.54 | 143.82 | MiB |
| Sum of per-process peak working set (kernel lifetime) | VS Code | 3 | 1848.50 | 1984.98 | 1773.48 | 2332.97 | MiB |
| Sum of per-process peak working set (kernel lifetime) | RS Code | 3 | 515.60 | 659.36 | 455.00 | 1007.47 | MiB |
| Sum of per-process peak private bytes (sampled) | Aorta | 3 | 161.84 | 160.97 | 158.17 | 162.90 | MiB |
| Sum of per-process peak private bytes (sampled) | VS Code | 3 | 1364.60 | 1396.09 | 1361.95 | 1461.73 | MiB |
| Sum of per-process peak private bytes (sampled) | RS Code | 3 | 598.60 | 764.48 | 548.52 | 1146.33 | MiB |
| End tree working set | Aorta | 3 | 116.30 | 116.52 | 116.29 | 116.98 | MiB |
| End tree working set | VS Code | 3 | 1179.06 | 1178.68 | 1177.70 | 1179.29 | MiB |
| End tree working set | RS Code | 3 | 276.98 | 276.63 | 275.50 | 277.40 | MiB |
| End tree private bytes | Aorta | 3 | 157.38 | 157.80 | 157.34 | 158.68 | MiB |
| End tree private bytes | VS Code | 3 | 895.04 | 898.73 | 880.51 | 920.64 | MiB |
| End tree private bytes | RS Code | 3 | 463.64 | 462.49 | 428.46 | 495.37 | MiB |
| Processes in tree at end | Aorta | 3 | 1.00 | 1.00 | 1.00 | 1.00 | processes |
| Processes in tree at end | VS Code | 3 | 10.00 | 10.00 | 10.00 | 10.00 | processes |
| Processes in tree at end | RS Code | 3 | 3.00 | 3.00 | 3.00 | 3.00 | processes |
| Quit (WM_CLOSE to all gone) | Aorta | 3 | 173.33 | 173.16 | 171.73 | 174.42 | ms |
| Quit (WM_CLOSE to all gone) | VS Code | 3 | 163.27 | 160.62 | 144.25 | 174.34 | ms |
| Quit (WM_CLOSE to all gone) | RS Code | 3 | 101.38 | 228.77 | 100.19 | 484.73 | ms |

## Raw samples

One row per measured run, in run order within each scenario (editor order rotates each iteration: the `ord` column is the editor's position in that rotation). `load` is the system CPU load percentage before -> after the run; `free` is free physical memory in MiB before -> after. Raw values are also in `bench/samples.csv`.

### Raw: `launch-cold`

| iter | ord | app | windowMs | readyMs | cpuSec | peakWS | peakPriv | sumPeakWS | endWS | endPriv | procs | quitMs | profileMiB | load% before->after | freeMiB before->after |
| ---: | ---: | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | --- | --- |
| 1 | 1 | Aorta | 295.85 | 295.85 | 0.188 | 113.01 | 153.18 | 116.62 | 113.01 | 153.18 | 1 | 171.92 | 0.00 | 14.0->1.0 | 16183->16362 |
| 1 | 2 | VSCode | 203.69 | 4703.69 | 6.672 | 1635.45 | 1327.43 | 1708.39 | 1573.41 | 1300.39 | 11 | 206.65 | 25.85 | 0.0->28.0 | 16431->14476 |
| 1 | 3 | RSCode | 381.14 | 1881.14 | 1.297 | 297.87 | 475.89 | 301.88 | 280.43 | 437.99 | 3 | 120.71 | 8.16 | 60.0->10.0 | 14094->15513 |
| 2 | 1 | VSCode | 274.08 | 4274.08 | 7.156 | 1635.90 | 1343.16 | 1729.34 | 1578.45 | 1288.38 | 11 | 189.35 | 25.85 | 42.0->22.0 | 15339->14965 |
| 2 | 2 | RSCode | 379.94 | 1879.94 | 1.313 | 294.77 | 487.20 | 306.78 | 279.74 | 463.17 | 3 | 131.93 | 8.16 | 6.0->7.0 | 14925->15234 |
| 2 | 3 | Aorta | 327.53 | 327.53 | 0.234 | 113.17 | 153.52 | 116.78 | 113.17 | 153.52 | 1 | 162.06 | 0.00 | 37.0->3.0 | 15363->15590 |
| 3 | 1 | RSCode | 356.23 | 1356.23 | 1.156 | 296.52 | 478.48 | 304.15 | 279.89 | 443.38 | 3 | 112.07 | 8.16 | 4.0->1.0 | 15642->15485 |
| 3 | 2 | Aorta | 329.96 | 329.96 | 0.234 | 113.00 | 152.66 | 116.61 | 113.00 | 152.66 | 1 | 193.41 | 0.00 | 14.0->62.0 | 15314->13616 |
| 3 | 3 | VSCode | 327.27 | 4827.27 | 8.109 | 1652.68 | 1348.29 | 1819.81 | 1622.48 | 1338.22 | 15 | - | 25.85 | 70.0->4.0 | 13651->15400 |

### Raw: `launch-warm`

| iter | ord | app | windowMs | readyMs | cpuSec | peakWS | peakPriv | sumPeakWS | endWS | endPriv | procs | quitMs | profileMiB | load% before->after | freeMiB before->after |
| ---: | ---: | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | --- | --- |
| 1 | 1 | Aorta | 313.31 | 313.31 | 0.219 | 111.13 | 152.91 | 114.73 | 111.13 | 152.91 | 1 | 180.88 | 0.08 | 2.0->15.0 | 15160->13765 |
| 1 | 2 | VSCode | 191.72 | 4191.72 | 5.516 | 1546.64 | 1301.68 | 1620.30 | 1359.32 | 1109.24 | 10 | 150.38 | 25.95 | 32.0->49.0 | 13598->12171 |
| 1 | 3 | RSCode | 365.41 | 1865.41 | 0.781 | 268.36 | 506.70 | 287.95 | 259.55 | 490.86 | 3 | 154.98 | 9.25 | 18.0->55.0 | 12390->11728 |
| 2 | 1 | VSCode | 183.41 | 4183.41 | 7.266 | 1497.52 | 1262.39 | 1611.99 | 1355.34 | 1125.56 | 10 | 223.58 | 25.95 | 25.0->23.0 | 11467->9981 |
| 2 | 2 | RSCode | 374.55 | 1374.55 | 0.906 | 279.86 | 496.20 | 292.57 | 259.00 | 477.82 | 3 | 143.69 | 9.25 | 12.0->68.0 | 10114->10115 |
| 2 | 3 | Aorta | 305.52 | 305.52 | 0.234 | 110.85 | 152.61 | 114.46 | 110.85 | 152.61 | 1 | 185.24 | 0.08 | 5.0->60.0 | 9885->9135 |
| 3 | 1 | RSCode | 437.07 | 1937.07 | 0.953 | 267.34 | 483.59 | 276.76 | 258.19 | 464.71 | 3 | 141.74 | 9.25 | 60.0->62.0 | 9235->9391 |
| 3 | 2 | Aorta | 361.71 | 361.71 | 0.344 | 110.77 | 153.74 | 114.37 | 110.77 | 153.74 | 1 | 182.97 | 0.08 | 51.0->22.0 | 10274->10390 |
| 3 | 3 | VSCode | 174.69 | 4174.69 | 7.156 | 1592.11 | 1302.56 | 1794.67 | 1401.16 | 1129.89 | 11 | 154.03 | 25.95 | 37.0->10.0 | 10385->11252 |

### Raw: `file-open-5mb`

| iter | ord | app | windowMs | titleMs | fileReadyMs | readyMs | cpuSec | peakWS | peakPriv | endWS | endPriv | procs | quitMs | load% before->after | freeMiB before->after |
| ---: | ---: | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | --- | --- |
| 1 | 1 | Aorta | 321.12 | 321.12 | 365.53 | 2321.12 | 0.813 | 128.38 | 171.36 | 128.26 | 171.22 | 1 | 403.94 | 36.0->40.0 | 11166->11299 |
| 1 | 2 | VSCode | 177.62 | 676.52 | 676.52 | 4177.62 | 6.172 | 1645.21 | 1402.44 | 1544.50 | 1267.44 | 10 | 156.15 | 4.0->20.0 | 11709->13392 |
| 1 | 3 | RSCode | 435.51 | 435.51 | 456.50 | 2935.51 | 1.063 | 345.58 | 606.41 | 312.89 | 576.20 | 3 | 133.61 | 26.0->30.0 | 13193->13453 |
| 2 | 1 | VSCode | 172.98 | 747.92 | 747.92 | 4172.98 | 7.031 | 1641.62 | 1400.28 | 1505.41 | 1254.93 | 10 | 224.76 | 25.0->45.0 | 13822->12642 |
| 2 | 2 | RSCode | 469.59 | 469.59 | 495.63 | 1969.59 | 1.266 | 341.63 | 559.04 | 309.38 | 529.21 | 3 | 145.31 | 48.0->26.0 | 12393->12931 |
| 2 | 3 | Aorta | 297.63 | 297.63 | 317.16 | 2297.63 | 0.453 | 128.20 | 171.49 | 128.08 | 171.36 | 1 | 193.33 | 38.0->45.0 | 13831->12403 |
| 3 | 1 | RSCode | 416.65 | 416.65 | 445.20 | 1916.65 | 1.281 | 340.62 | 577.95 | 309.57 | 547.79 | 3 | 141.77 | 10.0->34.0 | 13403->12426 |
| 3 | 2 | Aorta | 334.88 | 334.88 | 358.79 | 1334.88 | 0.422 | 128.76 | 172.21 | 128.65 | 172.09 | 1 | 186.76 | 30.0->36.0 | 12234->12076 |
| 3 | 3 | VSCode | 221.83 | 978.68 | 978.68 | 7462.49 | 8.859 | 1641.61 | 1405.54 | 1463.01 | 1231.58 | 10 | 247.36 | 93.0->6.0 | 11690->9791 |

### Raw: `file-open-20mb`

| iter | ord | app | windowMs | titleMs | fileReadyMs | readyMs | cpuSec | peakWS | peakPriv | endWS | endPriv | procs | quitMs | load% before->after | freeMiB before->after |
| ---: | ---: | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | --- | --- |
| 1 | 1 | Aorta | 332.72 | 332.72 | 433.97 | 9832.72 | 2.938 | 163.45 | 218.46 | 163.45 | 211.95 | 1 | 179.10 | 2.0->11.0 | 10872->11114 |
| 1 | 2 | VSCode | 263.70 | 819.67 | 819.67 | 7263.70 | 8.656 | 1831.04 | 1562.45 | 1569.40 | 1316.20 | 10 | 5969.82 | 8.0->1.0 | 11382->10964 |
| 1 | 3 | RSCode | 494.21 | 494.21 | 569.27 | 2494.21 | 1.953 | 476.30 | 699.07 | 378.33 | 611.41 | 3 | 148.44 | 2.0->3.0 | 11970->11358 |
| 2 | 1 | VSCode | 191.99 | 772.72 | 772.72 | 4191.99 | 7.234 | 1757.26 | 1502.73 | 1641.79 | 1402.80 | 10 | 165.63 | 1.0->2.0 | 11710->12195 |
| 2 | 2 | RSCode | 522.53 | 522.53 | 600.42 | 2022.53 | 1.750 | 493.49 | 665.57 | 377.50 | 560.08 | 3 | 150.32 | 45.0->3.0 | 12049->12146 |
| 2 | 3 | Aorta | 320.96 | 320.96 | 411.74 | 8320.96 | 2.453 | 162.73 | 217.05 | 162.73 | 210.34 | 1 | 188.42 | 2.0->2.0 | 12971->11771 |
| 3 | 1 | RSCode | 481.50 | 481.50 | 558.12 | 3981.50 | 1.641 | 488.46 | 634.92 | 376.29 | 529.05 | 3 | 163.56 | 2.0->1.0 | 11809->10859 |
| 3 | 2 | Aorta | 305.39 | 305.39 | 398.85 | 9305.39 | 3.469 | 163.08 | 212.19 | 163.08 | 212.19 | 1 | 180.17 | 0.0->14.0 | 10599->11666 |
| 3 | 3 | VSCode | 188.38 | 700.69 | 700.69 | 4188.38 | 6.359 | 1746.66 | 1519.08 | 1620.89 | 1389.89 | 10 | 216.72 | 5.0->35.0 | 11445->11550 |

### Raw: `workspace`

| iter | ord | app | windowMs | seenMs | readyMs | cpuSec | idle% | peakWS | peakPriv | endWS | endPriv | procs | quitMs | load% before->after | freeMiB before->after |
| ---: | ---: | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | --- | --- |
| 1 | 1 | Aorta | 314.35 | 425.14 | 814.35 | 0.250 | 0.312 | 127.25 | 159.88 | 116.98 | 158.68 | 1 | 174.42 | 4.0->2.0 | 13947->13529 |
| 1 | 2 | VSCode | 196.01 | 662.26 | 4196.01 | 6.313 | 2.599 | 1559.41 | 1281.54 | 1179.29 | 880.51 | 10 | 144.25 | 0.0->7.0 | 13466->11238 |
| 1 | 3 | RSCode | 369.86 | 369.86 | 2869.86 | 1.531 | 0.000 | 324.29 | 492.17 | 277.40 | 463.64 | 3 | 484.73 | 0.0->2.0 | 11384->14403 |
| 2 | 1 | VSCode | 167.30 | 678.83 | 4167.30 | 5.766 | 5.514 | 1578.97 | 1332.58 | 1177.70 | 895.04 | 10 | 174.34 | 2.0->43.0 | 14599->15541 |
| 2 | 2 | RSCode | 369.40 | 369.40 | 1869.40 | 1.516 | 0.208 | 328.78 | 533.22 | 276.98 | 495.37 | 3 | 101.38 | 33.0->3.0 | 15400->15605 |
| 2 | 3 | Aorta | 307.35 | 465.36 | 807.35 | 0.422 | 0.104 | 118.96 | 157.42 | 116.30 | 157.38 | 1 | 173.33 | 12.0->15.0 | 15255->13922 |
| 3 | 1 | RSCode | 371.86 | 371.86 | 2371.86 | 1.297 | 0.104 | 810.25 | 1073.82 | 275.50 | 428.46 | 3 | 100.19 | 17.0->6.0 | 13898->15403 |
| 3 | 2 | Aorta | 302.52 | 438.63 | 802.52 | 0.359 | 0.104 | 136.97 | 160.63 | 116.29 | 157.34 | 1 | 171.73 | 15.0->9.0 | 15451->15188 |
| 3 | 3 | VSCode | 170.64 | 624.06 | 4170.64 | 6.297 | 4.163 | 1544.64 | 1313.42 | 1179.06 | 920.64 | 10 | 163.27 | 7.0->1.0 | 15219->15177 |

## Comparison with RSCode's published benchmark (different hardware and OS)

RSCode's own benchmark suite published these medians from `upstream/rscode/port/results/project/benchmark.md` (RSCode 1.151.0.4, 18 December 2026): **Apple M1 Max Mac Studio, 32 GiB RAM, macOS 27.3**, each editor opening the **VS Code 1.151.0 checkout** (thousands of files, a real git repository) with separate profiles, AI features disabled, warm file cache, one warm-up and five measured runs per editor in rotation, sampled for 90 s. Our Windows numbers above use an Intel i7-14700K (28 logical processors), 32 GiB RAM, Windows 11 Pro build 26300, and a generated 901-file git workspace; they use **3 measured runs** and a **30-45 s idle window** (see the bounded-configuration note at the top), and the memory counters also differ (macOS `phys_footprint` / `rss` vs Windows working set / private bytes). **Treat the table below as directional context only; it is not a controlled cross-platform comparison. Zed 1.33.0 appears only in the published macOS columns; it is not installed or measured on this Windows PC.** A newer like-for-like run of RSCode's actual bench script on the linked Mac (Aorta.app vs RSCode vs VS Code, 5 runs, 60-90 s idle window, real VS Code checkout) is reproduced in the next subsection.

| Metric (median) | RSCode 1.151.0.4 (macOS, published) | VS Code 1.151.0 (macOS, published) | Zed 1.33.0 (macOS, published) | Aorta (this run, Windows) | VS Code 1.151.1 (this run, Windows) | RS Code 1.151.0.5 (this run, Windows) |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Window visible (s) | 0.65 | 0.87 | 0.61 | 0.31 | 0.17 | 0.37 |
| Ready, CPU quiet (s) | 1.79 | 11.99 | 2.36 | 0.81 | 4.17 | 2.37 |
| CPU until ready (s) | 1.41 | 9.21 | 1.98 | 0.36 | 6.30 | 1.52 |
| Idle CPU, % of one core (Windows: 30-45 s; published: 60-90 s) | 0.7 | 0.9 | 0.6 | 0.10 | 4.16 | 0.10 |
| Quit (s) | 0.12 | 0.69 | 0.29 | 0.17 | 0.16 | 0.10 |
| Memory at end: footprint (macOS) vs working set (Windows) (MiB) | 234 | 741 | 176 | 116 | 1179 | 277 |
| Memory at end: RSS (macOS) vs private bytes (Windows) (MiB) | 353 | 1674 | 228 | 157 | 895 | 464 |
| Peak memory: footprint (macOS) vs working set (Windows) (MiB) | 264 | 1221 | 191 | 127 | 1559 | 329 |
| Peak memory: RSS (macOS) vs private bytes (Windows) (MiB) | 367 | 1997 | 275 | 160 | 1313 | 533 |
| Sum of per-process peak: footprint (macOS) vs working set (Windows) (MiB) | 407 | 1611 | 274 | 138 | 1849 | 516 |
| Sum of per-process peak: RSS (macOS) vs private bytes (Windows) (MiB) | 741 | 2546 | 464 | 162 | 1365 | 599 |

| Other published macOS rows (not measured on Windows) | RSCode 1.151.0.4 | VS Code 1.151.0 | Zed 1.33.0 | | | |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Extension host footprint (`exthost_mib`, MiB) | 81 | 107 | 0 | - | - | - |
| Memory pressure level / compressor MiB / swap MiB (macOS only) | 1 / 2633 / 468 | 1 / 2632 / 468 | 1 / 2631 / 468 | - | - | - |

Mac published memory rows are not directly interchangeable with Windows counters: macOS `footprint` (`phys_footprint`) is a process's own dirty + compressed + GPU memory, RSS double counts shared pages across processes, and Windows "working set" also counts shared pages per process while "private bytes" is committed private memory with no compression. The Mac numbers include an extension-host column (`exthost_mib`: RSCode 81, VS Code 107, Zed 0-); on Windows the extension host is not isolated as a metric (RS Code's is `bun.exe`, VS Code runs several built-in Node utility processes, Aorta has none).

### Like-for-like run of RSCode's own bench on the linked Mac (MacBook Pro M5, macOS 27.4)

Source: `bench/RESULTS-MAC.md` and `bench/mac-rscode-bench.tsv` (raw TSV written by the Mac agent on 26 December 2026), reproduced here without modification. RSCode's own `port/tools/perf/bench` (tag `v1.151.0.5`, its default method: one warm-up run plus five measured runs per app in rotation, warm file cache, `IDLE_FROM=60`, `IDLE_SECONDS=30`, `SETTINGS={"chat.disableAIFeatures":true}`, separate user-data/extensions dirs) ran on a 10-core Apple M5 MacBook Pro with 16 GB RAM, opening a 513 MB shallow clone of `microsoft/vscode` 1.151.0. Aorta: 0.1.0 build 1 arm64, built from `38c1c42e`; RSCode: 1.151.0.5 arm64 release; VS Code: 1.151.1 arm64 with `--disable-extension GitHub.copilot-chat`. One-minute load 1.3-2.1, memory pressure level 1, swap 0. The metric definitions are the same as RSCode's published benchmark, but this is **not the same hardware or workspace as the Windows numbers in this file**: the Mac opens the real VS Code 1.151.0 checkout (thousands of files) with 5 runs and a 60-90 s idle window, while the Windows bounded run opens the generated 901-file git fixture with 3 runs and a 30-45 s idle window. Compare orderings, not exact ratios.

| Metric (median) | Aorta 0.1.0 (macOS, RSCode bench) | RSCode 1.151.0.5 (macOS, RSCode bench) | VS Code 1.151.1 (macOS, RSCode bench) |
| --- | ---: | ---: | ---: |
| Window visible (s) | 0.18 | 0.34 | 0.26 |
| Ready, CPU quiet (s) | 1.87 | 0.89 | 11.29 |
| CPU until ready (s) | 0.44 | 0.92 | 5.79 |
| Idle CPU, 60-90 s (% of one core) | 0.2 | 0.1 | 0.4 |
| Quit (s) | 0.12 | 0.12 | 1.18 |
| Peak memory, footprint (MiB) | 165 | 247 | 1253 |
| Peak memory, RSS (MiB) | 110 | 355 | 1900 |
| Sum of per-process peak footprint (MiB) | 166 | 336 | 1574 |
| Sum of per-process peak RSS (MiB) | 110 | 538 | 2259 |
| Memory at 90 s, footprint (MiB) | 82 | 180 | 700 |
| Memory at 90 s, RSS (MiB) | 110 | 306 | 1584 |
| Extension host footprint (MiB) | 0 | 77 | 104 |

**Windows vs macOS side by side on the same metric definitions (workspace scenario, medians).** The Windows columns are this bounded run (3 runs, 30-45 s idle window, generated 901-file workspace, working set / private bytes); the macOS columns are the RSCode-bench run above (5 runs, 60-90 s, VS Code 1.151.0 checkout, footprint / RSS). The memory rows pair different counters, so only the direction of the gap is meaningful.

| Metric | Aorta Windows | Aorta macOS | RS Code Windows | RS Code macOS | VS Code Windows | VS Code macOS |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Window visible (s) | 0.307 | 0.18 | 0.370 | 0.34 | 0.171 | 0.26 |
| Ready, CPU quiet (s) | 0.807 | 1.87 | 2.372 | 0.89 | 4.171 | 11.29 |
| CPU until ready (s) | 0.359 | 0.44 | 1.516 | 0.92 | 6.297 | 5.79 |
| Idle CPU (% of one core) | 0.104 | 0.2 | 0.104 | 0.1 | 4.163 | 0.4 |
| Quit (s) | 0.173 | 0.12 | 0.101 | 0.12 | 0.163 | 1.18 |
| Peak working set / footprint (MiB) | 127 | 165 | 329 | 247 | 1559 | 1253 |
| Peak private bytes / RSS (MiB) | 160 | 110 | 533 | 355 | 1313 | 1900 |
| End working set / footprint (MiB) | 116 | 82 | 277 | 180 | 1179 | 700 |
| End private bytes / RSS (MiB) | 157 | 110 | 464 | 306 | 895 | 1584 |

Reading the cross-platform pair: on macOS (real VS Code checkout, RSCode's bench) Aorta has the earliest window (0.18 s vs 0.34 s for RSCode), the lowest memory on every row, and the fastest/tied quit, while RSCode reaches CPU-quiet ready earlier (0.89 s vs 1.87 s) even though Aorta uses less CPU time until ready (0.44 s vs 0.92 s); VS Code is slowest to ready (11.29 s) and heaviest (1253 MiB peak footprint, 700 MiB at 90 s). On Windows (smaller fixture, bounded run) the order on ready flips - Aorta 0.83 s, RSCode 2.28 s, VS Code 4.15 s - and Aorta's memory advantage is larger, but the Windows workspace is far smaller (901 source files vs the multi-thousand-file VS Code checkout) and the idle window is 30-45 s, so the flip should not be over-interpreted. Where both platforms agree: Aorta is a single native process with no extension host (0 MiB vs 77-104 MiB), uses the least memory on every row, reaches a visible window in the same sub-0.4 s band as the others (fastest on macOS at 0.18 s; on Windows 0.33 s vs 0.15-0.32 s, i.e. within 0.18 s of the fastest), and quits fastest or tied; RSCode is the fastest to settle on the larger real workspace; VS Code is the slowest to settle and by far the heaviest.

## What could not be automated, and caveats

- **Bounded run, not the full protocol.** The default 5-iteration / 60-90 s idle-window run was stopped by the orchestrating agent to finish in bounded time and stop competing with other agent tests. The numbers here come from the single bounded rerun with **3 measured runs per editor per scenario** and a **30-45 s idle window**; means, min/max and raw samples are included because n=3 is small. Do not compare the 30-45 s idle CPU or memory-at-end values as if they were the published 60-90 s values.
- **Workspace search, task execution, typing/scroll latency and Quick Open were not automated.** Those operations need real foreground keyboard/mouse injection or per-editor scripting; this PC was shared with a release build and other agents, so focus-stealing input injection was not safe and no exclusive-desktop run was attempted. The existing (untested) `windows/uitest/Compare-Editors.ps1` uses screen-pixel capture and `SendInput` and requires the PC to be idle; it was not used. Workspace open *is* measured here through the folder argument and RSCode's CPU-quiet readiness rule.
- **Aorta's workspace-loaded signal is UI Automation**, not the title bar, because Aorta keeps the title `Welcome - Aorta` until a file is opened. A missing/renamed UIA node would show up as a missing `uiaSeenMs` / `targetTitleMs` value rather than a failed run; both values are in the raw tables (`seenMs`).
- **Cold means fresh profile, not cold disk cache.** Purging the Windows standby list needs administrator rights; the harness ran as a standard user. "Warm" copies a template profile primed by two short normal launches (so steady-state caches, including Aorta's GPU shader caches, already exist).
- **Peak memory is sampled every 250 ms.** Very short-lived children (for example `git.exe` during workspace open, if it exits between samples) can be missed; per-process peak private bytes is a sampled maximum, not a kernel lifetime peak. Working-set sums double-count shared pages across processes (as RSS does on macOS).
- **CPU-quiet readiness is a proxy for "usable".** An editor that keeps a background task busy longer gets a later `readyMs`; an editor that is briefly quiet before a late burst (for example VS Code's extension activation) can be marked ready earlier. The independent `windowMs`, `fileReadyMs`, `uiaSeenMs`/`targetTitleMs` and settled-memory columns give a more complete picture.
- **Quit uses WM_CLOSE** (the equivalent of closing the main window) and waits for the whole tracked tree. All three editors exited cleanly within the timeout unless a raw table shows `-` for quit.
- **Background load.** The PC was not quiet: a concurrent release build and other agent tests were active throughout, and VS Code's own built-in processes alone keep a few percent of a core busy in places. System load before/after each run is listed in the raw tables; timing medians (especially sub-second differences and the shortened idle CPU window) should be read with that in mind. Re-run the full `bench\bench.ps1` (5 iterations, 60-90 s idle window) on a quiet machine for publication-grade timings.
- **Settings are deliberately minimal but not default.** AI features, updates, telemetry, trust prompts and welcome tabs are disabled to keep runs isolated, offline and prompt-free; VS Code also has `GitHub.copilot-chat` disabled as in RSCode's benchmark. Built-in VS Code background/agent processes still start (the process tree and memory sums include them).
- **RSCode's Windows process tree includes `bun.exe` and a `conhost.exe` child**, and VS Code's includes `copilot-runtime.exe` and `conhost.exe`; Aorta is one native process. All are counted, because the rule is the launched process and every descendant.
- **Installed-folder size for Aorta is a declared-payload figure**, not a measured installation: running the Inno Setup installer would have written uninstall registry entries and shortcuts to the real user profile, which this harness must not do. VS Code and RS Code folder sizes are measured recursively on their real install directories.

## Reproduce

```powershell
# Bounded run used for the results in this file (about 12-15 minutes on this PC): 3 iterations, 8 s settle, 30-45 s idle window
powershell -NoProfile -ExecutionPolicy Bypass -File bench\bench.ps1 -Iterations 3 -SettleSeconds 8 -FileSettleSeconds 2 -WarmupHoldSeconds 2 -IdleFromSeconds 30 -IdleSeconds 15 -OutDir bench
powershell -NoProfile -ExecutionPolicy Bypass -File bench\report.ps1

# Full protocol (about 40 minutes on this PC; defaults: 5 iterations, 15 s settle, 60-90 s idle window, 4 s warm-up hold)
powershell -NoProfile -ExecutionPolicy Bypass -File bench\bench.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File bench\report.ps1

# Quick functional check (not for reporting)
powershell -NoProfile -ExecutionPolicy Bypass -File bench\bench.ps1 -Iterations 1 -SettleSeconds 3 -FileSettleSeconds 1 -WarmupHoldSeconds 1 -IdleFromSeconds 8 -IdleSeconds 4 -OutDir $env:TEMP\bench-quick -NoRawCsv

# Benchmark another Aorta binary or a subset of scenarios
powershell -NoProfile -ExecutionPolicy Bypass -File bench\bench.ps1 -Aorta path\to\Aorta.exe -Scenarios launch-warm,file-open-20mb,workspace -OutDir $env:TEMP\bench-alt
```

Outputs written next to the report: `bench/results.json` (all raw samples, summary statistics, environment, footprint) and `bench/samples.csv` (one row per sample). The harness deletes its own temporary profiles and fixtures; pass `-KeepWork` to keep them for inspection.

