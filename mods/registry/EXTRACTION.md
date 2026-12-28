# Extraction report

Source: VS Code 1.151.0 (`<path-to-vscode-checkout>`), read as text only by `mods/registry/tools/extract.mjs`.

| Registry | Extracted |
|---|---|
| Settings | 1467 |
| Default-setting overrides | 32 |
| Commands | 2176 |
| Keybindings (Windows + macOS rows) | 1847 |
| Menu items | 2389 |
| Menu groups | 2 |
| Context keys | 769 |
| Left out (see LEFT-OUT.md) | 1006 |

Keybinding rows: Windows 894, macOS 953.

Items that could not be resolved statically (dynamic ids, loop variables, helper wrappers):

| Kind | Count |
|---|---|
| action2 | 1 |
| action2-id | 31 |
| action2-menu | 6 |
| action2-menu-when | 76 |
| action2-precondition | 12 |
| command | 59 |
| command-and-keybinding | 3 |
| command-and-keybinding-id | 4 |
| contextkey | 12 |
| editor-command-id | 1 |
| keybinding-when | 6 |
| menu | 59 |
| menu-when | 46 |
| setting | 1 |
| setting-default | 19 |

Samples per kind (up to 12, first occurrences):

**setting-default**

- terminal.integrated.profiles.windows at platform/terminal/common/terminalPlatformConfiguration.ts
- terminal.integrated.profiles.osx at platform/terminal/common/terminalPlatformConfiguration.ts
- terminal.integrated.profiles.linux at platform/terminal/common/terminalPlatformConfiguration.ts
- workbench.settings.alwaysShowAdvancedSettings at workbench/browser/workbench.contribution.ts
- window.title at workbench/browser/workbench.contribution.ts
- workbench.browser.enableRemoteProxy at workbench/contrib/browserView/electron-browser/features/browserRemoteFeatures.ts
- workbench.browser.userAgent at workbench/contrib/browserView/electron-browser/features/browserTabManagementFeatures.ts
- terminal.external.windowsExec at workbench/contrib/externalTerminal/electron-browser/externalTerminal.contribution.ts
- terminal.external.osxExec at workbench/contrib/externalTerminal/electron-browser/externalTerminal.contribution.ts
- terminal.external.linuxExec at workbench/contrib/externalTerminal/electron-browser/externalTerminal.contribution.ts
- issueReporter.experimental.webReporter at workbench/contrib/issue/browser/issue.contribution.ts
- notebook.diff.experimental.toggleInline at workbench/contrib/notebook/browser/diff/notebookDiffActions.ts

**setting**

- configuration node at workbench/contrib/onboarding/browser/onboarding.contribution.ts:109

**menu-when**

- DiffEditorHunkToolbar:diffEditor.revert at editor/browser/widget/diffEditor/diffEditor.contribution.ts
- DiffEditorSelectionToolbar:diffEditor.revert at editor/browser/widget/diffEditor/diffEditor.contribution.ts
- EditorContext:editor.action.refactor at editor/contrib/codeAction/browser/codeActionContributions.ts
- EditorContext:editor.action.refactor at editor/contrib/codeAction/browser/codeActionContributions.ts
- EditorContext:editor.action.sourceAction at editor/contrib/codeAction/browser/codeActionContributions.ts
- EditorContext:editor.action.sourceAction at editor/contrib/codeAction/browser/codeActionContributions.ts
- ViewContainerTitleContext:workbench.action.toggleSidebarPosition at workbench/browser/actions/layoutActions.ts
- ViewContainerTitleContext:workbench.action.toggleSidebarPosition at workbench/browser/actions/layoutActions.ts
- ViewContainerTitleContext:workbench.action.toggleSidebarPosition at workbench/browser/actions/layoutActions.ts
- ViewContainerTitleContext:workbench.action.toggleSidebarPosition at workbench/browser/actions/layoutActions.ts
- ViewContainerTitleContext:workbench.action.toggleSidebarVisibility at workbench/browser/actions/layoutActions.ts
- ViewContainerTitleContext:ActivityBarPositionMenu at workbench/browser/parts/activitybar/activitybarPart.ts

**editor-command-id**

- FoldLevelAction at editor/contrib/folding/browser/folding.ts

**command**

- registerCommand at editor/contrib/hover/browser/hoverContribution.ts:39
- registerCommand at editor/standalone/browser/standaloneCodeEditor.ts:372
- registerCommand at editor/standalone/browser/standaloneEditor.ts:129
- registerCommand at editor/standalone/browser/standaloneEditor.ts:148
- registerCommand at editor/standalone/browser/standaloneEditor.ts:431
- registerCommand at editor/standalone/browser/standaloneServices.ts:422
- registerCommand at workbench/api/browser/mainThreadCommands.ts:60
- registerCommand at workbench/api/browser/mainThreadTelemetry.ts:88
- registerCommand at workbench/api/common/extHost.api.impl.ts:382
- registerCommand at workbench/api/common/extHost.api.impl.ts:385
- registerCommand at workbench/api/common/extHost.api.impl.ts:405
- registerCommand at workbench/api/common/extHostApiCommands.ts:621

**menu**

- item without command/submenu at editor/standalone/browser/standaloneCodeEditor.ts
- item without command/submenu at editor/standalone/browser/standaloneEditor.ts
- menu id at workbench/browser/actions/layoutActions.ts:822
- item without command/submenu at workbench/browser/parts/editor/editor.contribution.ts
- item without command/submenu at workbench/browser/parts/editor/editor.contribution.ts
- item without command/submenu at workbench/browser/parts/editor/editor.contribution.ts
- item without command/submenu at workbench/browser/parts/panel/panelActions.ts
- item without command/submenu at workbench/browser/parts/panel/panelActions.ts
- menu id at workbench/browser/web.factory.ts:54
- item without command/submenu at workbench/contrib/canvases/browser/editorCanvasActions.ts
- item without command/submenu at workbench/contrib/debug/browser/callStackView.ts
- item without command/submenu at workbench/contrib/debug/browser/debug.contribution.ts

**command-and-keybinding-id**

- platform/quickinput/browser/quickInputActions.ts:18
- platform/quickinput/browser/quickInputActions.ts:28
- workbench/browser/parts/editor/diffEditorCommands.ts:89
- workbench/browser/parts/editor/editorCommands.ts:689

**action2-id**

- extends at workbench/browser/parts/panel/panelActions.ts
- extends at workbench/browser/parts/panel/panelActions.ts
- extends at workbench/browser/parts/views/treeView.ts
- extends at workbench/browser/parts/views/treeView.ts
- extends at workbench/contrib/extensions/browser/extensions.contribution.ts
- extends at workbench/contrib/notebook/browser/diff/notebookDiffActions.ts
- extends at workbench/contrib/notebook/browser/diff/notebookDiffActions.ts
- extends at workbench/contrib/output/browser/output.contribution.ts
- extends at workbench/contrib/output/browser/output.contribution.ts
- extends at workbench/contrib/output/browser/output.contribution.ts
- extends at workbench/contrib/output/browser/outputView.ts
- extends at workbench/contrib/scm/browser/quickDiffDecorator.ts

**action2-precondition**

- workbench.action.browser.openFile at workbench/contrib/browserView/electron-browser/features/browserTabManagementFeatures.ts
- callStack.collapse at workbench/contrib/debug/browser/callStackView.ts
- debug.replPaste at workbench/contrib/debug/browser/repl.ts
- imagePreview.reopenAsText at workbench/contrib/mediaPreview/browser/mediaPreview.contribution.ts
- imagePreview.reopenAsPreview at workbench/contrib/mediaPreview/browser/mediaPreview.contribution.ts
- notebook.cell.execute at workbench/contrib/notebook/browser/controller/executeActions.ts
- notebook.cell.executeCellsAbove at workbench/contrib/notebook/browser/controller/executeActions.ts
- notebook.cell.executeCellAndBelow at workbench/contrib/notebook/browser/controller/executeActions.ts
- notebook.cell.executeAndFocusContainer at workbench/contrib/notebook/browser/controller/executeActions.ts
- notebook.cell.executeAndSelectBelow at workbench/contrib/notebook/browser/controller/executeActions.ts
- notebook.cell.executeAndInsertBelow at workbench/contrib/notebook/browser/controller/executeActions.ts
- editor.action.defineKeybinding at workbench/contrib/preferences/browser/preferences.contribution.ts

**action2-menu-when**

- workbench.action.browser.openFile at workbench/contrib/browserView/electron-browser/features/browserTabManagementFeatures.ts
- workbench.action.browser.openFile at workbench/contrib/browserView/electron-browser/features/browserTabManagementFeatures.ts
- workbench.action.browser.openFile at workbench/contrib/browserView/electron-browser/features/browserTabManagementFeatures.ts
- workbench.action.browser.openFile at workbench/contrib/browserView/electron-browser/features/browserTabManagementFeatures.ts
- workbench.action.browser.openFile at workbench/contrib/browserView/electron-browser/features/browserTabManagementFeatures.ts
- workbench.action.browser.openFile at workbench/contrib/browserView/electron-browser/features/browserTabManagementFeatures.ts
- debug.addConfiguration at workbench/contrib/debug/browser/debugCommands.ts
- debug.addConfiguration at workbench/contrib/debug/browser/debugCommands.ts
- workbench.extensions.action.debugExtensionHost at workbench/contrib/extensions/electron-browser/extensions.contribution.ts
- workbench.extensions.action.debugExtensionHost at workbench/contrib/extensions/electron-browser/extensions.contribution.ts
- workbench.extensions.action.extensionHostProfile at workbench/contrib/extensions/electron-browser/extensions.contribution.ts
- workbench.extensions.action.extensionHostProfile at workbench/contrib/extensions/electron-browser/extensions.contribution.ts

**command-and-keybinding**

- workbench/contrib/comments/browser/commentsEditorContribution.ts:37
- workbench/contrib/comments/browser/commentsEditorContribution.ts:55
- workbench/contrib/files/browser/fileCommands.ts:699

**keybinding-when**

- workbench.action.debug.run at workbench/contrib/debug/browser/debugCommands.ts
- workbench.action.debug.run at workbench/contrib/debug/browser/debugCommands.ts
- editor.action.defineKeybinding at workbench/contrib/preferences/browser/preferences.contribution.ts
- editor.action.defineKeybinding at workbench/contrib/preferences/browser/preferences.contribution.ts
- editor.action.defineKeybinding at workbench/contrib/preferences/browser/preferences.contribution.ts
- editor.action.defineKeybinding at workbench/contrib/preferences/browser/preferences.contribution.ts

**action2-menu**

- multiDiffEditor.goToNextChange at workbench/contrib/multiDiffEditor/browser/multiDiffEditor.contribution.ts
- multiDiffEditor.goToNextChange at workbench/contrib/multiDiffEditor/browser/multiDiffEditor.contribution.ts
- multiDiffEditor.goToPreviousChange at workbench/contrib/multiDiffEditor/browser/multiDiffEditor.contribution.ts
- multiDiffEditor.goToPreviousChange at workbench/contrib/multiDiffEditor/browser/multiDiffEditor.contribution.ts
- rerunSearchEditorSearch at workbench/contrib/searchEditor/browser/searchEditor.contribution.ts
- rerunSearchEditorSearch at workbench/contrib/searchEditor/browser/searchEditor.contribution.ts

**action2**

- extends at workbench/contrib/scm/browser/scmViewPane.ts

**contextkey**

- RawContextKey at platform/quickinput/browser/quickInputService.ts:135
- RawContextKey at workbench/browser/parts/views/treeView.ts:539
- RawContextKey at workbench/browser/parts/views/treeView.ts:558
- RawContextKey at workbench/browser/parts/views/treeView.ts:1133
- RawContextKey at workbench/browser/parts/views/viewFilter.ts:116
- RawContextKey at workbench/contrib/scm/browser/scmViewPane.ts:1123
- RawContextKey at workbench/services/views/browser/viewDescriptorService.ts:966
- RawContextKey at workbench/services/views/browser/viewDescriptorService.ts:976
- RawContextKey at workbench/services/views/browser/viewDescriptorService.ts:986
- RawContextKey at workbench/services/views/browser/viewDescriptorService.ts:996
- RawContextKey at workbench/services/views/browser/viewDescriptorService.ts:1006
- RawContextKey at workbench/services/views/browser/viewsService.ts:110

