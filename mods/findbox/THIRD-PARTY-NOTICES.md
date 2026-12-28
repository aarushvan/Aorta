# Third-party notices for `mods/findbox`

`mods/findbox` is a Blood port of parts of Microsoft Visual Studio Code (Code - OSS) **1.151.0**.
Upstream files translated (read-only source at tag 1.151.0):

- `src/vs/editor/contrib/find/browser/findState.ts` - `find_state.blood`
- `src/vs/editor/contrib/find/browser/replacePattern.ts` - `replace_pattern.blood`
- `src/vs/editor/contrib/find/browser/findDecorations.ts` - `find_decorations.blood`
- `src/vs/editor/contrib/find/browser/findModel.ts`, `replaceAllCommand.ts` - `find_model.blood`
- `src/vs/editor/contrib/find/browser/findController.ts`, `findWidgetSearchHistory.ts`,
  `replaceWidgetHistory.ts` - `findbox.blood`
- `src/vs/editor/contrib/find/browser/findWidget.ts`, `findWidget.css` - `find_widget.blood`
- `src/vs/editor/contrib/find/browser/findOptionsWidget.ts` - `find_widget.blood` (`findbox_options_view`)
- `src/vs/editor/common/model/textModelSearch.ts` (`isMultilineRegexSource`) - `find_multiline.blood`
- `src/vs/base/browser/ui/findinput/findInput.ts`, `findInputToggles.ts`, `replaceInput.ts`,
  `findInput.css`, `../toggle/toggle.css`, `../inputbox/inputBox.css` - `find_widget.blood`
- `src/vs/base/common/search.ts` (`buildReplaceStringWithCasePreserved`) - reused through
  `aorta.search.preserve_case` (already in the repository)
- Colours: `extensions/theme-defaults/themes/2026-dark.json` and `2026-light.json` (VS Code
  1.151.0 default themes)
- Icons: `@vscode/codicons` `codicon.ttf` through `aorta.icons` (`aorta.icons.FACE_CODICON`)
- Tests translated from `src/vs/editor/contrib/find/test/browser/replacePattern.test.ts`,
  `findModel.test.ts`, `find.test.ts` - `findbox_tests.blood`

Upstream URLs: https://github.com/microsoft/vscode/tree/1.151.0/

## License

```text
MIT License

Copyright (c) 2015 - present Microsoft Corporation

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```
