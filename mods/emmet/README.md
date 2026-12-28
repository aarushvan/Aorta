# aorta.emmet

Emmet abbreviation expansion plus editor action helpers translated from VS Code Emmet (MIT).

## Calls used by the app

- `aorta.emmet.syntax(path)` / `extract(line, rel, mode)` / `markup(...)` / `stylesheet(...)`:
  existing suggestions and Tab hooks in `app/emmet.blood` (`App.emmet_item`, `App.emmet_tab`).
- `aorta.emmet.language_for(language_id, scope_name)`: workbench `EmmetEditorAction.getLanguage`.
- `aorta.emmet.eval_math_text(text, anchor, caret)`: evaluate selected expression or expression
  ending at caret.
- `aorta.emmet.increment_text(text, anchor, caret, delta)` and `update_number(num, delta)`.
- `aorta.emmet.reflect_css_value(text, at)`: copy a property value to sibling vendor prefixes.
- `aorta.emmet.wrap_content(abbr, content, base_indent)`: wrap block, inline or nested abbreviation.
- `app/emmet.blood`: `Buffer.emmet_command(id)` / `App.emmet_command(id)` dispatch
  `editor.emmet.action.evaluateMathExpression`, six increment/decrement ids and
  `reflectCSSValue`; `Buffer.emmet_wrap(abbr)` wraps selection or current row.

## Verification

`powershell -NoProfile -ExecutionPolicy Bypass -File tools\hb.ps1 -Lane emmet-agent -Mods emmet test mods\emmet --engine native`

## Ported test mapping (`parity_tests.blood`)

- `src/vs/workbench/contrib/emmet/test/browser/emmetAction.test.ts` -> language/parent mode cases.
- `extensions/emmet/src/test/evaluateMathExpression.test.ts` -> all six cases.
- `extensions/emmet/src/test/incrementDecrement.test.ts` -> all six increment/decrement cases.
- `extensions/emmet/src/test/reflectCssValue.test.ts` -> CSS/HTML caret and whole-property cases.
- `extensions/emmet/src/test/wrapWithAbbreviation.test.ts` -> core block, inline, anchor, nested,
  text and comment-filter wraps (editor multi-selection orchestration not yet wired).
- `extensions/emmet/src/test/abbreviationAction.test.ts` -> groups, repeaters, offsets and text nodes.
- `extensions/emmet/src/test/completion.test.ts` -> embedded CSS, JSX array filtering and dialog.

Still unported from extensions/emmet: tagActions, toggleComment, updateImageSize,
editPointSelectItemBalance, partialParsingStylesheet, cssAbbreviationAction full corpus.

## Integration still needed outside owned files

- Register the `editor.emmet.action.*` ids in `app/palette.blood`, `app/keymap.blood`, and route
  them to `App.emmet_command` / `Buffer.emmet_wrap`.
- Wrap needs an abbreviation input prompt from the palette; image size needs image file/fs access;
  tag/comment actions can be dispatched from a future `Buffer.emmet_command` branch.