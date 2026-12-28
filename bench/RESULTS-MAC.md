# RSCode benchmark on Apple Silicon MacBook Pro

Date: December 26, 2026. Raw TSV: [mac-rscode-bench.tsv](mac-rscode-bench.tsv).

Measured with RSCode's own `port/tools/perf/bench` from `github.com/rokartur/rscode` tag `v1.151.0.5` (commit `fe776d60824291f2256f6fed7476b6682165ed00`), using its default methodology: one warm-up run plus five measured runs per app in rotation, warm file cache, `IDLE_FROM=60`, `IDLE_SECONDS=30` (idle and end-of-idle memory measured from 60 s to 90 s after launch), `SETTINGS='{"chat.disableAIFeatures":true}'`, separate `user-data`/`extensions` dirs per app. One-minute load ranged from 1.3 to 2.1; peak memory pressure level was 1; swap stayed 0 MiB.

## Environment

- Hardware: MacBook Pro `Mac17,2`, Apple M5 (10 cores: 4 performance, 6 efficiency), 16 GB RAM
- OS: macOS 27.4, build `26D5036l`
- Folder opened: shallow clone of `microsoft/vscode` tag `1.151.0` at `<scratch>/vscode-1.151.0`, commit `b0a88f1ae0e77a6c2f8c67a67ff4f514ab307a97` (513 MB)
- Aorta: 0.1.0 build 1, arm64, ad-hoc signed/not notarized, built from `anomalyco/blood` commit `38c1c42ecb66ac59507d89f34d9bc277699b62b0` (branch `t3/integrate-engine-581`), app at `.blood/macos-arm64/stage/Aorta.app`; DMG SHA-256 `36a9faf9a7b568b331c49c7ab9c5760d50ae46c714d242b568e0aa23c16bc995`
- RSCode: 1.151.0.5, arm64, commit `fe776d60824291f2256f6fed7476b6682165ed00`, official release zip `RSCode-1.151.0.5-darwin-arm64.zip` (SHA-256 `5ca6c4f791cfd3e8e1f9e1ed0463c2b95e01f5b8c295b16280d05745202a75eb`), Developer ID `Artur Rok (N529W98U62)`, extracted to `<scratch>/mac-bench-apps/RSCode.app`
- VS Code: 1.151.1, arm64, commit `5333c1dd678257d8b3d71cbd683e0923ad2d3d0d` (latest stable arm64 at install time; `/Applications/Visual Studio Code.app`), Developer ID `Microsoft Corporation (UBF8T346G9)`, launched with `--disable-extension GitHub.copilot-chat`

## Commands

```sh
# RSCode source and folder
git clone --depth 1 --branch v1.151.0.5 https://github.com/rokartur/rscode.git <scratch>/rscode-bench-src
git clone --depth 1 --branch 1.151.0 https://github.com/microsoft/vscode.git <scratch>/vscode-1.151.0

# RSCode arm64 release (the pre-existing /Applications/RSCode.app was x86_64)
gh release download v1.151.0.5 --repo rokartur/rscode \
  --pattern 'RSCode-1.151.0.5-darwin-arm64.zip' \
  --dir <scratch>/mac-bench-apps
ditto -x -k RSCode-1.151.0.5-darwin-arm64.zip <scratch>/mac-bench-apps

# Benchmark (from rscode-bench-src; ELECTRON_RUN_AS_NODE unset for a clean GUI env)
cd <scratch>/rscode-bench-src
env -u ELECTRON_RUN_AS_NODE \
  FOLDER=<scratch>/vscode-1.151.0 \
  RUNS=5 \
  SETTINGS='{"chat.disableAIFeatures":true}' \
  APPS='aorta=env AORTA_DATA_DIR=$BENCH_DATA/data "<scratch>/aorta-dmg/.blood/macos-arm64/stage/Aorta.app/Contents/MacOS/aorta" $FOLDER;rscode="<scratch>/mac-bench-apps/RSCode.app/Contents/MacOS/rscode";vscode="/Applications/Visual Studio Code.app/Contents/MacOS/Code" --disable-extension GitHub.copilot-chat' \
  port/tools/perf/bench > run.tsv 2> run.err
```

## Results (medians of five measured runs, warm-up excluded)

| Metric | Aorta 0.1.0 | RSCode 1.151.0.5 | VS Code 1.151.1 |
|---|---:|---:|---:|
| window_s | 0.18 | 0.34 | 0.26 |
| ready_s | 1.87 | 0.89 | 11.29 |
| cpu_s | 0.44 | 0.92 | 5.79 |
| idle_pct | 0.2 | 0.1 | 0.4 |
| exthost_mib | 0 | 77 | 104 |
| quit_s | 0.12 | 0.12 | 1.18 |
| peak_footprint_mib (tree peak) | 165 | 247 | 1253 |
| peak_rss_mib (tree peak) | 110 | 355 | 1900 |
| process_peaks_footprint_mib | 166 | 336 | 1574 |
| process_peaks_rss_mib | 110 | 538 | 2259 |
| footprint_mib (~90 s, end of idle) | 82 | 180 | 700 |
| rss_mib (~90 s, end of idle) | 110 | 306 | 1584 |

Samples for each metric are in [mac-rscode-bench.tsv](mac-rscode-bench.tsv).

Notes:

- Aorta has no extension-host process, so `exthost_mib` is 0.
- VS Code `ready_s` had one 6.83 s sample and four ~11.3 s samples; its median is 11.29 s.
- RSCode `window_s` had one 0.84 s sample (run 1) and 0.28–0.35 s thereafter; its median is 0.34 s.

## Deviations / debugging

- No benchmark-method deviations: `RUNS=5`, `IDLE_FROM=60`, `IDLE_SECONDS=30`, warm cache, default warm-up + five measured runs. No `RUNS`/`IDLE_*` fallback was used.
- Environment fix: this session inherited `ELECTRON_RUN_AS_NODE=1`, which made VS Code's `Contents/MacOS/Code` exit as Node (`bad option: --disable-extension`) and show no window; the first bench attempt aborted at VS Code's warm-up. The full run above unset that variable for all apps (`env -u ELECTRON_RUN_AS_NODE`). Aorta and RSCode warm-ups passed after the fix, and all three apps completed all five measured runs.
- `/Applications/RSCode.app` on this machine was version 1.151.0.5 but an x86_64 build, so the official arm64 release zip was extracted to the workspace and used instead.
- VS Code is 1.151.1 (latest stable arm64 release at run time); the opened folder is the requested VS Code 1.151.0 checkout.
- Aorta was the prebuilt `.blood/macos-arm64/stage/Aorta.app` from the existing checkout; its binary had no quarantine xattr and launched directly with `AORTA_DATA_DIR` and the folder argument. It opened the folder, showed a window, and quit via the Apple event on every run.
