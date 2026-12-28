# Interrupted-save regression harness

Opt-in, headless regression harness for Aorta's real disk save layer in `core/disk.blood`
(`aorta.disk_save_existing`, `aorta.disk_save_encoded` and `aorta.disk_save_matching`). It does not open the editor window,
a clipboard, a profile, settings, or any unrelated process.

## Files

| File | Purpose |
| --- | --- |
| `helper.blood` | Console helper that writes reference payloads and saves a target through the real `core/disk.blood` functions (`existing`, `encoded`, and `matching` for dirty-file size + xxh64 saves). |
| `recovery.blood` | App-facing API: `find_leftovers(target)`, `cleanup_leftovers(target)` and `staging_prefix(target)` detect and remove `.<leaf>.blood-tmp-*` staging residue beside one exact target. |
| `package.blood` | Console package `aorta.interruptsave`; the app depends on it only for the recovery helpers. |
| `Invoke-InterruptedSave.ps1` | Opt-in runner: builds the helper, creates disposable temp fixtures, starts and kills only its own helper processes, and verifies whole-file outcomes. |

## App integration

`app/integrity.blood` calls the recovery helpers when a file is opened, saved or recovered in a
session, so crash residue is removed automatically and reported to the user instead of staying
hidden beside the target. The helper itself still never runs as part of the app or normal tests.

## Run

The harness is off by default and creates/builds nothing without explicit opt-in:

```powershell
$env:AORTA_INTERRUPTED_SAVE_OPT_IN = '1'
powershell -NoProfile -ExecutionPolicy Bypass -File Aorta\mods\interruptsave\Invoke-InterruptedSave.ps1
Remove-Item Env:\AORTA_INTERRUPTED_SAVE_OPT_IN
```

Useful options: `-Trials 24`, `-PayloadBytes 4194304`, `-Iterations 3` (required: all three paths), `-Seed 20261224`,
`-NoBuild`, `-Keep`, `-List`. `-List` prints the coverage case names without opt-in or launching
anything. The helper is built only into `.blood\interruptsave\helper.exe` via the dedicated
`interruptsave` lane in `tools\hb.ps1` (`check mods\interruptsave` and `build
aorta.interruptsave.main`).

Exit code `2` means the opt-in variable was missing; exit code `1` means a check failed; exit code
`0` means every selected check passed. The default build and the full app test suite never invoke
this harness.

## Coverage

- **Opt-in guard:** refuses before building or creating fixtures unless `AORTA_INTERRUPTED_SAVE_OPT_IN=1`.
- **Build/check hygiene:** compiles the dedicated console helper in its own lane; no GUI target.
- **Clean saves:** `disk_save_existing` (old -> new), `disk_save_encoded` (new -> old), and `disk_save_matching` (old -> new) leave the
  whole expected file, no staging leftovers, and provide the timing baseline for the kill grid.
- **Interrupted saves:** each trial starts a fresh helper on a restored old fixture, waits for the
  helper's `BEGIN` line for a chosen save, then kills only that spawned process after a delay drawn
  from fractions of the measured save time. Trials rotate across the save entry points so all three
  `disk_save_existing`, `disk_save_encoded`, and `disk_save_matching` are interrupted.
- **Atomic replacement assertion:** after every kill the target length and SHA-256 must equal the
  complete old or complete new reference. Partial, truncated, mixed or missing targets fail.
- **Crash leftovers:** any `.target.txt.blood-tmp-*` staging file left by a killed helper is
  inventoried (the documented crash residue), must use the expected temp name, and is removed
  before the next trial. The whole disposable directory is removed at the end unless `-Keep`.
- **Isolation sentinel:** an unrelated sentinel file in the disposable root is re-hashed and must
  remain unchanged; no path outside the disposable temp directory is written by the harness.
