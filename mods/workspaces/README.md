# aorta.workspaces

Pure Blood ports of VS Code workspace/multi-root and folder-location helpers and their upstream
test suites. No UI, no process launch, no file writes; all state is owned plain data.

## Upstream mapping

| Upstream source | Blood file | Upstream tests ported |
| --- | --- | --- |
| `src/vs/platform/workspace/common/workspace.ts` | `workspaces.blood` | `platform/workspace/test/common/workspace.test.ts`: 18 |
| `src/vs/platform/workspace/common/folderLocations.ts` | `workspaces.blood` | covered by folder-location suites below |
| `src/vs/workbench/contrib/workspaces/browser/workspaces.contribution.ts` | `workspaces.blood` | `test/browser/workspaces.contribution.test.ts`: 1 declaration (2 cases in its `multiple` loop) |
| `src/vs/workbench/contrib/workspaces/browser/folderLocationStatusBar.ts` | `workspaces.blood` | `test/browser/folderLocationStatusBar.test.ts`: 22 |
| `src/vs/workbench/contrib/workspaces/browser/folderLocationTitleBadge.ts` | `workspaces.blood` | `test/browser/folderLocationTitleBadge.test.ts`: 1 |
| `src/vs/workbench/contrib/workspaces/browser/recentRemoteFolderPruner.ts` | `workspaces.blood` | `test/browser/recentRemoteFolderPruner.test.ts`: 1 |
| `src/vs/workbench/contrib/workspaces/browser/folderLocationWorkingSets.ts` | `workspaces.blood` | `test/browser/folderLocationWorkingSets.test.ts`: 29 |
| `src/vs/workbench/contrib/workspaces/electron-browser/folderLocationPersistence.ts` | `persistence.blood` | `test/electron-browser/folderLocationPersistence.test.ts`: 30 |

Totals: 102 upstream `test(...)` declarations, 103 runtime cases after the contribution test's
`multiple: false/true` loop; all 103 are ported as 103 native Blood tests.

Test files: `workspace_tests.blood`, `folder_location_status_bar_tests.blood`,
`folder_location_title_badge_tests.blood`, `recent_remote_folder_pruner_tests.blood`,
`workspaces_contribution_tests.blood`, `folder_location_working_sets_tests.blood`,
`folder_location_persistence_tests.blood`.

## What is ported

- **Workspace core** (`workspace.ts`): folder model, derived `uri`, `update`, case-sensitive or
  case-insensitive longest-prefix `get_folder`, `to_workspace_identifier`, identifier predicates,
  `get_workspace_scope`, folder conversion, `to_workspace_folders` with relative resolution,
  invalid-path skipping, case-insensitive duplicate removal and reindexing, workspace file
  extension and temporary/untitled/saved/standalone checks.
- **Folder locations**: trailing separator identity, dedupe by URI identity, grouping, resolving a
  location through groups, picker items and current-location descriptions, status-bar entry
  properties and introduction observation, action-widget rows (grouped submenus, provider-id
  grouping even with duplicate labels, checked state, icons, aria labels), stale primary guard
  for picks and return-to-primary guard.
- **Finder contribution**: `.code-workspace` filtering, exact single/multiple prompt wording,
  documentation link and action labels, single non-virtual folder eligibility.
- **Title badge**: two file-view badges only for a single-folder workspace at an alternate
  location, with tooltip/aria formatting.
- **Remote folder pruner**: only `vscode-remote` folders on authoritative not-found are removed;
  other schemes, non-folder workbench state, and transient/generic errors are preserved.
- **Working sets**: normalized comparison keys, stored-state validation/orphan cleanup/cap/dedup,
  save ordering and protected-key eviction, closing-input collection including side-by-side
  sides, deferred-switch detection for backups and dirty/saving sides, reconcile early return,
  and the save/apply/empty-fallback owner/partial transition.
- **Persistence**: constructor branches (missing notice, Agents-mode deferral, already confirmed
  location), restore reconciliation, resolve outcomes (deadline, provider readiness, generation
  retry, resolution timeout, cancellation), offer-return guards/withdrawal, and late
  confirmation.

## Test command and result

From `Aorta/`:

```
powershell -NoProfile -ExecutionPolicy Bypass -File tools\hb.ps1 -Lane ds_ws -Mods workspaces test mods/workspaces --engine native
```

```
query-v2 test scope=reaching
ok listed=0 picked=103 executed=103 passed=103 failed=0 skipped=0 refused=0
```
