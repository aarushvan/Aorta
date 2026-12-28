# Aorta development dashboard

A local-only status page served at <http://127.0.0.1:47136/> by `server.mjs` (Node 22+,
no dependencies). It keeps running as a hidden `node server.mjs` process; `Open.ps1`
starts it if it is not already up and opens the page.

## Files

| File | What it is |
| --- | --- |
| `server.mjs` | Serves `/`, `/status`, the brand files under `/brand/…` and `/favicon.ico`. `node server.mjs --test` / `--native` still run the engine tests and write `tests.json` / `native.json`. |
| `index.html` | The dashboard page. No external requests; fonts are system fonts (Bahnschrift, Segoe UI, Consolas fallbacks). |
| `progress.json` | The reviewed estimate: areas and weights, now/next/blocked, workstreams, and recorded facts that git cannot provide (the Mac run, the last green app test). |
| `smoke.json` | The latest Windows UI smoke result. |
| `modules.mjs` | Called by `tools/hb.ps1` after each native test run to record the result. Do not change its command-line interface. |
| `tests.json`, `native.json` | Engine test snapshots written by `server.mjs --test` / `--native`. |

## Updating the estimate (`progress.json`)

- **overall percent**: computed by the server from `docs/port-ledger.json`, not from hand-set
  scores: `round(100 * (ported + alike + 0.5 * partial) / (total - left_out))`. Ported and alike
  parts count fully, partial parts count half, missing count zero, deliberately left-out parts are
  excluded. The dashboard percent and the `portLedger` line therefore always match the ledger.
  `estimate` / `portLedger` in `progress.json` are only fallbacks if the ledger file is missing.
- **areas**: each has `name`, `weight`, `done` (0–100), `state` and `note`.
  `state` is one of `in` (In the app), `part` (Partly in the app), `out` (Not in the app yet),
  `none` (Not started). Weights must add up to 100. Area bars are reviewed completeness per area
  for breakdown only; the headline comes from the ledger. Only count work that is in the app on main.
- **workstreams**: `{name, state, place, note}` with `state` = `active`, `landed` or `waiting`.
- **nextSteps**, **blockers**: plain sentences shown under "Being worked on".
- **focus**, **focusNote**: the one headline task shown next to the big number.
- **changeNote**: one short sentence under the number explaining a change since the last review;
  set it to `""` to hide it.
- **appTest**: `{passed, total, commit, at (ms), note}` — fallback shown only when the live
  `app` module record is missing or failing.
- **macInfo**: `{passed, total, at (ms or null), label, note}` — shown in the Mac app vital.
- **lookPoints**: `{confirmed, total, note}` — look gap points confirmed by a screenshot from main,
  shown under the focus ("Looks like VS Code: N of M points confirmed").
- **portLedger**: computed live from `docs/port-ledger.json` (and mirrored in `progress.json` as a
  fallback): `{passing, total, alike, partial, missing, leftOut, base, asOf, note}`, shown under
  the focus ("VS Code port ledger: N of M parts ported with upstream tests passing (… behave
  alike, … partial, … missing, … left out)").
- **updatedAt**: ISO date/time of the review, printed in the footer.

## Recording a UI smoke run (`smoke.json`)

After `windows/uitest/Run-AllSmoke.ps1` finishes (it needs `$env:AORTA_UI_SMOKE_OPT_IN = '1'` in the
calling shell; see `windows/SMOKE-TESTS.md`), write:

```json
{
  "at": 1798061000000,
  "passed": 13,
  "total": 13,
  "label": "in the latest full run",
  "note": "",
  "fixing": false
}
```

`at` is the run time in milliseconds (`Date.now()`). If it is `null`, the page uses the
file's write time and says "recorded … ago" instead. Results older than 45 minutes are
tagged **Old** automatically, and a run with `passed < total` while `fixing` is true
shows **Being fixed**.

## What is live and what is reviewed

Live from git and test records every 10 seconds: recent commits, branch / push state,
uncommitted app files, piece test status (Passed / Source changed / Failed), engine test
snapshots, the release checklist (`AORTA-CHECKS.md`), and the `app` test record written
by `tools/hb.ps1`.

Reviewed by hand in `progress.json`: area names, weights, scores and notes, the focus,
workstreams, next steps and blockers.

## Restarting

Stop only the process listening on port 47136 and start it the same way `Open.ps1` does
(run from the `Aorta` folder):

```powershell
$conn = Get-NetTCPConnection -LocalPort 47136 -State Listen -ErrorAction SilentlyContinue | Select-Object -First 1
if ($conn) { $p = Get-CimInstance Win32_Process -Filter "ProcessId=$($conn.OwningProcess)"; if ($p.CommandLine -match 'server\.mjs') { Stop-Process -Id $p.ProcessId -Force } }
Start-Process -WindowStyle Hidden -FilePath (Get-Command node.exe).Source -ArgumentList 'server.mjs' -WorkingDirectory "$PWD\dashboard"
```
