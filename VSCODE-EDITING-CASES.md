# VS Code 1.151.0 editing behaviour case ledger

Source: microsoft/vscode tag 1.151.0 (MIT). Every `test(...)` case in the files below is recorded with its status in Aorta's app Buffer model on this branch. Footer `#` entries are table-generated upstream cases (`test(name, ...)` loops) that the regex extractor does not see; they are listed explicitly where ported. Duplicate upstream titles that occur in different suites are grouped by title (the per-command rows are separately ported in the Blood tables). `PASS` = a table-driven Blood row reproduces the same input, action and expected result and passes. `FAIL` = applicable and Aorta still differs (reason given). `FAIL (not covered)` = in scope but no Blood row asserts it yet. `N/A` = needs a layer Aorta does not have in this model (DOM/IME/mouse/view/wrap/Find widget/language configuration service/Intl segmenter) or an internal helper covered end-to-end.

Blood tests: `app/vscode_word_operations_tests.blood`, `app/vscode_word_part_tests.blood`, `app/vscode_line_operations_tests.blood`, `app/vscode_comment_tests.blood`, `app/vscode_cursor_tests.blood`, `app/vscode_step1_tests.blood`, `app/vscode_step1_multi_tests.blood`, `app/vscode_step1_paste_tests.blood` (run with `-k "vscode"` or `-k "lineCommentCommand"`). Language configuration rules are checked in `mods/langconfig/language_tests.blood`; editorcore autoIndent upstream cases in `mods/editorcore/autoindent_tests.blood`; app Enter/paste/typing hooks for Go, TypeScript, Python, Rust, C++, JSON, HTML and Markdown in `app/vscode_language_tests.blood`.

## src/vs/editor/test/browser/controller/cursor.test.ts

| Case | Status | Notes |
| --- | --- | --- |
| cursor initialized | FAIL (not covered) | applicable editing behaviour not yet ported/asserted in this pass |
| move and then select | FAIL (not covered) | applicable editing behaviour not yet ported/asserted in this pass |
| move left on top left position | PASS | ported table row / Blood test |
| move down | PASS | ported table row / Blood test |
| move down with selection | PASS | ported table row / Blood test |
| move down with tabs | PASS | ported table row / Blood test |
| move up | PASS | ported table row / Blood test |
| move up with selection | PASS | ported table row / Blood test |
| move up and down with tabs | PASS | ported table row / Blood test |
| move up and down with end of lines starting from a long one | PASS | ported table row / Blood test |
| issue #44465: cursor position not correct when move | PASS | ported table row / Blood test |
| issue #144041: Cursor up/down works | FAIL (not covered) | applicable editing behaviour not yet ported/asserted in this pass |
| issue #140195: Cursor up/down makes progress | FAIL (not covered) | applicable editing behaviour not yet ported/asserted in this pass |
| move to beginning of line | PASS | ported table row / Blood test |
| move to end of line | PASS | ported table row / Blood test |
| move to beginning of buffer | PASS | ported table row / Blood test |
| move to end of buffer | PASS | ported table row / Blood test |
| select all | PASS | ported table row / Blood test |
| no move doesn't trigger event | FAIL (not covered) | applicable editing behaviour not yet ported/asserted in this pass |
| move eventing | N/A | editor view / DOM / mouse / IME / word-wrap / multi-editor layer outside the single-buffer app model |
| move in selection mode eventing | N/A | editor view / DOM / mouse / IME / word-wrap / multi-editor layer outside the single-buffer app model |
| saveState & restoreState | N/A | editor view / DOM / mouse / IME / word-wrap / multi-editor layer outside the single-buffer app model |
| Independent model edit 1 | N/A | editor view / DOM / mouse / IME / word-wrap / multi-editor layer outside the single-buffer app model |
| column select 1 | N/A | editor view / DOM / mouse / IME / word-wrap / multi-editor layer outside the single-buffer app model |
| grapheme breaking | PASS | ported table row / Blood test |
| issue #4905 - column select is biased to the right | N/A | editor view / DOM / mouse / IME / word-wrap / multi-editor layer outside the single-buffer app model |
| issue #20087: column select with mouse | N/A | editor view / DOM / mouse / IME / word-wrap / multi-editor layer outside the single-buffer app model |
| issue #20087: column select with keyboard | N/A | editor view / DOM / mouse / IME / word-wrap / multi-editor layer outside the single-buffer app model |
| issue #118062: Column selection cannot select first position of a line | N/A | editor view / DOM / mouse / IME / word-wrap / multi-editor layer outside the single-buffer app model |
| column select with keyboard | N/A | editor view / DOM / mouse / IME / word-wrap / multi-editor layer outside the single-buffer app model |
| setSelection / setPosition with source | N/A | editor view / DOM / mouse / IME / word-wrap / multi-editor layer outside the single-buffer app model |
| issue microsoft/monaco-editor#443: Indentation of a single row deletes selected text in some cases | FAIL (not covered) | applicable editing behaviour not yet ported/asserted in this pass |
| Bug 9121: Auto indent + undo + redo is funky | FAIL | auto-indent trimAutoWhitespace undo/redo grouping not ported |
| issue #23539: Setting model EOL isn't undoable | FAIL (not covered) | applicable editing behaviour not yet ported/asserted in this pass |
| issue #47733: Undo mangles unicode characters | FAIL | surroundingPairs auto-surround not ported |
| issue #46208: Allow empty selections in the undo/redo stack | FAIL | model API editOperations undo with empty selection groups not ported |
| bug #16815:Shift+Tab doesn't go back to tabstop | PASS | ported table row / Blood test |
| Bug #18293:[regression][editor] Can't outdent whitespace line | PASS | ported table row / Blood test |
| issue #95591: Unindenting moves cursor to beginning of line | PASS | ported table row / Blood test |
| Bug #16657: [editor] Tab on empty line of zero indentation moves cursor to position (1,1) | PASS | ported table row / Blood test |
| bug #16740: [editor] Cut line doesn't quite cut the last line | PASS | ported table row / Blood test |
| issue #128602: When cutting multiple lines (ctrl x), the last line will not be erased | FAIL (not covered) | applicable editing behaviour not yet ported/asserted in this pass |
| Bug #11476: Double bracket surrounding + undo is broken | FAIL | surroundingPairs auto-surround not ported |
| issue #206774: SurroundSelectionCommand with empty charAfterSelection should not throw | FAIL | surroundingPairs config not ported |
| issue #1140: Backspace stops prematurely | PASS | ported table row / Blood test |
| issue #10212: Pasting entire line does not replace selection | FAIL (not covered) | applicable editing behaviour not yet ported/asserted in this pass |
| issue #74722: Pasting whole line does not replace selection | FAIL (not covered) | applicable editing behaviour not yet ported/asserted in this pass |
| issue #4996: Multiple cursor paste pastes contents of all cursors | FAIL (not covered) | applicable editing behaviour not yet ported/asserted in this pass |
| issue #256039: paste from multiple cursors with empty selections and multiCursorPaste full | FAIL (not covered) | applicable editing behaviour not yet ported/asserted in this pass |
| issue #3071: Investigate why undo stack gets corrupted | FAIL (not covered) | applicable editing behaviour not yet ported/asserted in this pass |
| issue #12950: Cannot Double Click To Insert Emoji Using OSX Emoji Panel | N/A | editor view / DOM / mouse / IME / word-wrap / multi-editor layer outside the single-buffer app model |
| issue #3463: pressing tab adds spaces, but not as many as for a tab | FAIL | tab-over-spaces behavior differs |
| issue #4312: trying to type a tab character over a sequence of spaces results in unexpected behaviour | FAIL | tab-over-spaces behavior differs |
| issue #832: word right | FAIL | mouse double-click word classifier not ported |
| issue #33788: Wrong cursor position when double click to select a word | FAIL | mouse double-click word classifier not ported |
| issue #12887: Double-click highlighting separating white space | FAIL | mouse double-click word classifier not ported |
| Double-click on punctuation should select the character, not adjacent space | FAIL | mouse double-click punctuation classifier not ported |
| issue #9675: Undo/Redo adds a stop in between CHN Characters | FAIL | EditStack grouping for unicode typing API not ported |
| issue #23983: Calling model.setEOL does not reset cursor position | FAIL | model.setEOL API not ported |
| issue #23983: Calling model.setValue() resets cursor position | FAIL | model.setValue API not ported |
| issue #36740: wordwrap creates an extra step / character at the wrapping point | N/A | editor view / DOM / mouse / IME / word-wrap / multi-editor layer outside the single-buffer app model |
| issue #110376: multiple selections with wordwrap behave differently | N/A | editor view / DOM / mouse / IME / word-wrap / multi-editor layer outside the single-buffer app model |
| issue #98320: Multi-Cursor, Wrap lines and cursorSelectRight ==> cursors out of sync | N/A | editor view / DOM / mouse / IME / word-wrap / multi-editor layer outside the single-buffer app model |
| issue #41573 - delete across multiple lines does not shrink the selection when word wraps | N/A | editor view / DOM / mouse / IME / word-wrap / multi-editor layer outside the single-buffer app model |
| issue #22717: Moving text cursor cause an incorrect position in Chinese | N/A | editor view / DOM / mouse / IME / word-wrap / multi-editor layer outside the single-buffer app model |
| issue #112301: new stickyTabStops feature interferes with word wrap | N/A | editor view / DOM / mouse / IME / word-wrap / multi-editor layer outside the single-buffer app model |
| issue #44805: Should not be able to undo in readonly editor | FAIL | readonly editor option not implemented |
| issue #46314: ViewModel is out of sync with Model! | N/A | editor view / DOM / mouse / IME / word-wrap / multi-editor layer outside the single-buffer app model |
| issue #37967: problem replacing consecutive characters | FAIL | replace over selection cursor state not ported |
| issue #15761: Cursor doesn't move in a redo operation | FAIL | redo cursor restoration differs (Buffer puts caret at end of redo splice) |
| issue #42783: API Calls with Undo Leave Cursor in Wrong Position | FAIL | API editOperations cursor state not ported |
| issue #85712: Paste line moves cursor to start of current line rather than start of next line | FAIL | pasted-line cursor placement differs |
| issue #99629: Emoji modifiers in text treated separately when using backspace | PASS | ported table row / Blood test |
| issue #99629: Emoji modifiers in text treated separately when using backspace (ZWJ sequence) | FAIL | Aorta deletes a whole ZWJ family emoji as one UAX #29 grapheme cluster in one step; VS Code 1.151 expects splitting at ZWJ+emoji segments |
| issue #105730: move left behaves differently for multiple cursors | FAIL | multi-cursor arrow movement not implemented |
| issue #105730: move right should always skip wrap point | FAIL | multi-cursor wrapped-line movement not implemented |
| move right normalizes the cursor to the next wrapped line | N/A | editor view / DOM / mouse / IME / word-wrap / multi-editor layer outside the single-buffer app model |
| issue #123178: sticky tab in consecutive wrapped lines | N/A | editor view / DOM / mouse / IME / word-wrap / multi-editor layer outside the single-buffer app model |
| Cursor honors insertSpaces configuration on new line | FAIL | Buffer.newline keeps previous line tabs/spaces verbatim; VS Code normalizes leading indentation to insertSpaces |
| Cursor honors insertSpaces configuration on tab | FAIL (not covered) | applicable editing behaviour not yet ported/asserted in this pass |
| issue #148256: Pressing Enter creates line with bad indent with insertSpaces: true | FAIL | enter indentation normalization not ported |
| issue #148256: Pressing Enter creates line with bad indent with insertSpaces: false | FAIL | enter indentation normalization not ported |
| removeAutoWhitespace off | FAIL | trimAutoWhitespace option not implemented |
| removeAutoWhitespace on: removes only whitespace the cursor added 1 | FAIL | trimAutoWhitespace not implemented |
| issue #115033: indent and appendText | FAIL | onEnterRules appendText not applied by app Buffer |
| issue #6862: Editor removes auto inserted indentation when formatting on type | FAIL | auto whitespace trimming on format edit not implemented |
| removeAutoWhitespace on: removes only whitespace the cursor added 2 | FAIL | trimAutoWhitespace not implemented |
| removeAutoWhitespace on: test 1 | FAIL | trimAutoWhitespace not implemented |
| issue #15118: remove auto whitespace when pasting entire line | FAIL | paste auto whitespace/indent pipeline not ported |
| issue #40695: maintain cursor position when copying lines using ctrl+c, ctrl+v | FAIL | clipboard paste semantics not ported |
| UseTabStops is off | FAIL | useTabStops option not implemented |
| Backspace removes whitespaces with tab size | FAIL | tab-stop backspace over spaces not implemented |
| PR #5423: Auto indent + undo + redo is funky | FAIL | auto-indent undo/redo grouping not ported |
| issue #90973: Undo brings back model alternative version | FAIL | alternativeVersionId API not ported |
| Enter honors increaseIndentPattern | FAIL | per-language indentation rules not applied by app Buffer |
| Type honors decreaseIndentPattern | FAIL | per-language indentation rules not applied by app Buffer |
| Enter honors unIndentedLinePattern | FAIL | per-language indentation rules not applied by app Buffer |
| Enter honors indentNextLinePattern | FAIL | per-language indentation rules not applied by app Buffer |
| Enter honors indentNextLinePattern 2 | FAIL | per-language indentation rules not applied by app Buffer |
| Enter honors intential indent | FAIL | per-language indentation rules not applied by app Buffer |
| Enter supports selection 1 | FAIL | enter over multi-line selection indentation not ported |
| Enter supports selection 2 | FAIL | enter over multi-line selection indentation not ported |
| Enter honors tabSize and insertSpaces 1 | FAIL | insertSpaces/tabSize enter normalization not ported |
| Enter supports intentional indentation | FAIL | per-language indentation rules not applied by app Buffer |
| Enter should adjust cursor position when press enter in the middle of leading whitespaces 3 | FAIL | enter in leading whitespace normalization not ported |
| Enter should adjust cursor position when press enter in the middle of leading whitespaces 4 | FAIL | enter in leading whitespace normalization not ported |
| Enter should adjust cursor position when press enter in the middle of leading whitespaces 5 | FAIL | enter in leading whitespace normalization not ported |
| onEnter works if there are no indentation rules | FAIL | onEnterRules not applied by app Buffer |
| onEnter works if there are no indentation rules 2 | FAIL | onEnterRules not applied by app Buffer |
| bug #16543: Tab should indent to correct indentation spot immediately | FAIL | indentation rules Tab target column not applied |
| bug #31015: When pressing Tab on lines and Enter rules are avail, indent straight to the right spotTab | FAIL | onEnter/indentation rules Tab target not applied |
| type honors indentation rules: ruby keywords | FAIL | per-language Ruby indentation rules not applied |
| Auto indent on type: increaseIndentPattern has higher priority than decreaseIndent when inheriting | FAIL | indentation rules not applied |
| type honors users indentation adjustment | FAIL | indentation rules not applied |
| bug 29972: if a line is line comment, open bracket should not indent next line | FAIL | tokenization-aware enter not applied |
| issue #38261: TAB key results in bizarre indentation in C++ mode  | FAIL (not covered) | applicable editing behaviour not yet ported/asserted in this pass |
| issue #57197: indent rules regex should be stateless | FAIL | indentation rules not applied |
| typing in json | FAIL | JSON indentation rules + tokenization not applied |
| issue #111128: Multicursor `Enter` issue with indentation | FAIL | multi-cursor language-aware Enter implemented and tested for built-in languages; upstream custom indentRulesLanguageId fixture not ported |
| issue #122714: tabSize=1 prevent typing a string matching decreaseIndentPattern in an empty file | FAIL | indentation rules not applied |
| issue #125261: changing autoIndent updates closing bracket behavior | FAIL | autoIndent option + language rules not applied |
| ElectricCharacter - is no-op if matching bracket is on the same line | FAIL | electricCharacter rules not applied |
| ElectricCharacter - issue #23711: Replacing selected text with )]} fails to delete old text with backwards-dragged selection | FAIL | electricCharacter rules not applied |
| issue #61070: backtick (`) should auto-close after a word character | PASS | ported table row / Blood test |
| issue #132912: quotes should not auto-close if they are closing a string | FAIL | tokenization-aware auto-closing not ported |
| autoClosingPairs - open parens: default | FAIL | depends on JS tokenization and language autoClosingPairs configuration |
| autoClosingPairs - open parens: whitespace | FAIL | depends on tokenization/language configuration |
| autoClosingPairs - open parens disabled/enabled open quotes enabled/disabled | FAIL | autoClosingBrackets/Quotes option strategies not implemented |
| autoClosingPairs - configurable open parens | FAIL | languageDefined autoClosingPairs set not implemented |
| autoClosingPairs - auto-pairing can be disabled | FAIL | autoClosing options not implemented |
| autoClosingPairs - auto wrapping is configurable | FAIL | autoSurround options not implemented |
| autoClosingPairs - quote | FAIL | depends on JS tokenization and quote pair rules |
| autoClosingPairs - multi-character autoclose | FAIL | multi-character pairs (begin/end, /** */) not implemented |
| issue #338693: undo after multi-character autoclose first removes only the auto-closed characters | FAIL | multi-character autoclose undo not implemented |
| issue #338693: multi-character autoclose does not insert an orphan close when a listener reentrantly removes the typed character | FAIL | multi-character autoclose listeners not implemented |
| issue #338693: multi-character autoclose does not use stale selections after a reentrant edit | FAIL | multi-character autoclose reentrant edit not implemented |
| issue #338693: undo after multi-character autoclose with auto-indentation first removes only the auto-closed characters | FAIL | multi-character autoclose + auto-indent undo not implemented |
| autoClosingPairs - beforeText | FAIL | beforeText pair rules not implemented |
| autoClosingPairs - beforeText falls back to a shorter pair | FAIL | beforeText fallback not implemented |
| autoClosingPairs - beforeText falls back to a shorter pair after composition | FAIL | composition + beforeText not implemented |
| autoClosingPairs - doc comments can be turned off | FAIL | doc comment aware autoclose not implemented |
| issue #72177: multi-character autoclose with conflicting patterns | FAIL | multi-character pair resolution not implemented |
| issue #55314: Do not auto-close when ending with open | FAIL | language autoClosingPairs beforeText rule not implemented (app closes every opener) |
| issue #27937: Trying to add an item to the front of a list is cumbersome | FAIL | language enter/autoClosing rules not implemented |
| issue #6841: Auto closing brackets should balance brackets | FAIL | bracket balancing rule not implemented |
| issue #25658 - Do not auto-close single/double quotes after word characters | PASS | ported table row / Blood test |
| issue #37315 - overtypes only those characters that it inserted | PASS | ported table row / Blood test |
| issue #37315 - stops overtyping once cursor leaves area | PASS | ported table row / Blood test |
| issue #37315 - it overtypes only once | PASS | ported table row / Blood test |
| issue #37315 - it can remember multiple auto-closed instances | PASS | ported table row / Blood test |
| issue #205598 - retains auto-closed actions created by a reentrant decorations listener | FAIL (not covered) | applicable editing behaviour not yet ported/asserted in this pass |
| issue #118270 - auto closing deletes only those characters that it inserted | PASS | ported table row / Blood test |
| issue #78527 - does not close quote on odd count | PASS | ported table row / Blood test |
| issue #85983 - editor.autoClosingBrackets: beforeWhitespace is incorrect for Python | FAIL (not covered) | applicable editing behaviour not yet ported/asserted in this pass |
| issue #78975 - Parentheses swallowing does not work when parentheses are inserted by autocomplete | FAIL (not covered) | applicable editing behaviour not yet ported/asserted in this pass |
| issue #315131 - Parentheses inserted by a suggestion are tracked as auto-closed | FAIL (not covered) | applicable editing behaviour not yet ported/asserted in this pass |
| issue #78833 - Add config to use old brackets/quotes overtyping | FAIL (not covered) | applicable editing behaviour not yet ported/asserted in this pass |
| issue #15825: accents on mac US intl keyboard | N/A | editor view / DOM / mouse / IME / word-wrap / multi-editor layer outside the single-buffer app model |
| issue #90016: allow accents on mac US intl keyboard to surround selection | N/A | editor view / DOM / mouse / IME / word-wrap / multi-editor layer outside the single-buffer app model |
| issue #53357: Over typing ignores characters after backslash | FAIL | overline overtype after backslash edge case not ported |
| issue #84998: Overtyping Brackets doesn't work after backslash | FAIL | overline overtype after backslash edge case not ported |
| issue #2773: Accents (´`¨^, others?) are inserted in the wrong position (Mac) | N/A | editor view / DOM / mouse / IME / word-wrap / multi-editor layer outside the single-buffer app model |
| issue #26820: auto close quotes when not used as accents | N/A | editor view / DOM / mouse / IME / word-wrap / multi-editor layer outside the single-buffer app model |
| issue #144690: Quotes do not overtype when using US Intl PC keyboard layout | N/A | editor view / DOM / mouse / IME / word-wrap / multi-editor layer outside the single-buffer app model |
| issue #144693: Typing a quote using US Intl PC keyboard layout always surrounds words | N/A | editor view / DOM / mouse / IME / word-wrap / multi-editor layer outside the single-buffer app model |
| issue #82701: auto close does not execute when IME is canceled via backspace | N/A | editor view / DOM / mouse / IME / word-wrap / multi-editor layer outside the single-buffer app model |
| issue #20891: All cursors should do the same thing | PASS | ported table row / Blood test |
| issue #41825: Special handling of quotes in surrounding pairs | FAIL | surroundingPairs language config not implemented |
| All cursors should do the same thing when deleting left | FAIL | multi-cursor typed-char undo grouping not verified |
| issue #7100: Mouse word selection is strange when non-word character is at the end of line | N/A | editor view / DOM / mouse / IME / word-wrap / multi-editor layer outside the single-buffer app model |
| issue #112039: shift-continuing a double/triple-click and drag selection does not remember its starting mode | N/A | editor view / DOM / mouse / IME / word-wrap / multi-editor layer outside the single-buffer app model |
| issue #158236: Shift click selection does not work on line number indicator | N/A | editor view / DOM / mouse / IME / word-wrap / multi-editor layer outside the single-buffer app model |
| issue #111513: Text gets automatically selected when typing at the same location in another editor | N/A | editor view / DOM / mouse / IME / word-wrap / multi-editor layer outside the single-buffer app model |
| there is an undo stop between deleting left and typing | PASS | ported table row / Blood test |
| there is an undo stop between deleting left and deleting right | PASS | ported table row / Blood test |
| there is an undo stop between deleting right and typing | PASS | ported table row / Blood test |
| there is an undo stop between deleting right and deleting left | PASS | ported table row / Blood test |
| inserts undo stop when typing space | PASS | ported table row / Blood test |
| can undo typing and EOL change in one undo stop | FAIL (not covered) | applicable editing behaviour not yet ported/asserted in this pass |
| issue #93585: Undo multi cursor edit corrupts document | FAIL (not covered) | applicable editing behaviour not yet ported/asserted in this pass |
| there is a single undo stop for consecutive whitespaces | PASS | ported table row / Blood test |
| there is no undo stop after a single whitespace | PASS | ported table row / Blood test |
| simple type | FAIL | overtype InputMode not implemented |
| multi-line selection type | FAIL | overtype InputMode not implemented |
| simple paste | FAIL | overtype paste not implemented |
| multi-line selection paste | FAIL | overtype paste not implemented |
| paste multi-line text | FAIL | overtype paste not implemented |
| composition type | FAIL | IME composition overtype not implemented |
| move left | PASS | ported table row / Blood test |
| move left with surrogate pair | PASS | ported table row / Blood test |
| move left goes to previous row | PASS | ported table row / Blood test |
| move left selection | PASS | ported table row / Blood test |
| move right on bottom right position | PASS | ported table row / Blood test |
| move right | PASS | ported table row / Blood test |
| move right with surrogate pair | PASS | ported table row / Blood test |
| move right goes to next row | PASS | ported table row / Blood test |
| move right selection | PASS | ported table row / Blood test |
| move to beginning of line from within line | PASS | ported table row / Blood test |
| move to beginning of line from whitespace at beginning of line | PASS | ported table row / Blood test |
| move to beginning of line from within line selection | PASS | ported table row / Blood test |
| move to beginning of line with selection multiline forward | PASS | ported table row / Blood test |
| move to beginning of line with selection multiline backward | PASS | ported table row / Blood test |
| move to beginning of line with selection single line forward | PASS | ported table row / Blood test |
| move to beginning of line with selection single line backward | PASS | ported table row / Blood test |
| issue #15401: "End" key is behaving weird when text is selected part 1 | PASS | ported table row / Blood test |
| issue #17011: Shift+home/end now go to the end of the selection start's line, not the selection's end | PASS | ported table row / Blood test |
| move to end of line from within line | PASS | ported table row / Blood test |
| move to end of line from whitespace at end of line | PASS | ported table row / Blood test |
| move to end of line from within line selection | PASS | ported table row / Blood test |
| move to end of line with selection multiline forward | PASS | ported table row / Blood test |
| move to end of line with selection multiline backward | PASS | ported table row / Blood test |
| move to end of line with selection single line forward | PASS | ported table row / Blood test |
| move to end of line with selection single line backward | PASS | ported table row / Blood test |
| issue #15401: "End" key is behaving weird when text is selected part 2 | PASS | ported table row / Blood test |
| move to beginning of buffer from within first line | PASS | ported table row / Blood test |
| move to beginning of buffer from within another line | PASS | ported table row / Blood test |
| move to beginning of buffer from within first line selection | PASS | ported table row / Blood test |
| move to beginning of buffer from within another line selection | PASS | ported table row / Blood test |
| move to end of buffer from within last line | PASS | ported table row / Blood test |
| move to end of buffer from within another line | PASS | ported table row / Blood test |
| move to end of buffer from within last line selection | PASS | ported table row / Blood test |
| move to end of buffer from within another line selection | PASS | ported table row / Blood test |
| issue #38261: TAB key results in bizarre indentation in C++ mode | FAIL | C++ indentation rules not applied |

## src/vs/editor/test/browser/controller/cursorMoveCommand.test.ts

| Case | Status | Notes |
| --- | --- | --- |
| move left should move to left character | N/A | drives the cursorMove command with by/to/count and view/foldedLine state; app only handles default arrow/Home/End keys (ported in cursor.test.ts rows) |
| move left should move to left by n characters | N/A | drives the cursorMove command with by/to/count and view/foldedLine state; app only handles default arrow/Home/End keys (ported in cursor.test.ts rows) |
| move left should move to left by half line | N/A | drives the cursorMove command with by/to/count and view/foldedLine state; app only handles default arrow/Home/End keys (ported in cursor.test.ts rows) |
| move left moves to previous line | N/A | drives the cursorMove command with by/to/count and view/foldedLine state; app only handles default arrow/Home/End keys (ported in cursor.test.ts rows) |
| move right should move to right character | N/A | drives the cursorMove command with by/to/count and view/foldedLine state; app only handles default arrow/Home/End keys (ported in cursor.test.ts rows) |
| move right should move to right by n characters | N/A | drives the cursorMove command with by/to/count and view/foldedLine state; app only handles default arrow/Home/End keys (ported in cursor.test.ts rows) |
| move right should move to right by half line | N/A | drives the cursorMove command with by/to/count and view/foldedLine state; app only handles default arrow/Home/End keys (ported in cursor.test.ts rows) |
| move right moves to next line | N/A | drives the cursorMove command with by/to/count and view/foldedLine state; app only handles default arrow/Home/End keys (ported in cursor.test.ts rows) |
| move to first character of line from middle | N/A | drives the cursorMove command with by/to/count and view/foldedLine state; app only handles default arrow/Home/End keys (ported in cursor.test.ts rows) |
| move to first character of line from first non white space character | N/A | drives the cursorMove command with by/to/count and view/foldedLine state; app only handles default arrow/Home/End keys (ported in cursor.test.ts rows) |
| move to first character of line from first character | N/A | drives the cursorMove command with by/to/count and view/foldedLine state; app only handles default arrow/Home/End keys (ported in cursor.test.ts rows) |
| move to first non white space character of line from middle | N/A | drives the cursorMove command with by/to/count and view/foldedLine state; app only handles default arrow/Home/End keys (ported in cursor.test.ts rows) |
| move to first non white space character of line from first non white space character | N/A | drives the cursorMove command with by/to/count and view/foldedLine state; app only handles default arrow/Home/End keys (ported in cursor.test.ts rows) |
| move to first non white space character of line from first character | N/A | drives the cursorMove command with by/to/count and view/foldedLine state; app only handles default arrow/Home/End keys (ported in cursor.test.ts rows) |
| move to end of line from middle | N/A | drives the cursorMove command with by/to/count and view/foldedLine state; app only handles default arrow/Home/End keys (ported in cursor.test.ts rows) |
| move to end of line from last non white space character | N/A | drives the cursorMove command with by/to/count and view/foldedLine state; app only handles default arrow/Home/End keys (ported in cursor.test.ts rows) |
| move to end of line from line end | N/A | drives the cursorMove command with by/to/count and view/foldedLine state; app only handles default arrow/Home/End keys (ported in cursor.test.ts rows) |
| move to last non white space character from middle | N/A | drives the cursorMove command with by/to/count and view/foldedLine state; app only handles default arrow/Home/End keys (ported in cursor.test.ts rows) |
| move to last non white space character from last non white space character | N/A | drives the cursorMove command with by/to/count and view/foldedLine state; app only handles default arrow/Home/End keys (ported in cursor.test.ts rows) |
| move to last non white space character from line end | N/A | drives the cursorMove command with by/to/count and view/foldedLine state; app only handles default arrow/Home/End keys (ported in cursor.test.ts rows) |
| move to center of line not from center | N/A | drives the cursorMove command with by/to/count and view/foldedLine state; app only handles default arrow/Home/End keys (ported in cursor.test.ts rows) |
| move to center of line from center | N/A | drives the cursorMove command with by/to/count and view/foldedLine state; app only handles default arrow/Home/End keys (ported in cursor.test.ts rows) |
| move to center of line from start | N/A | drives the cursorMove command with by/to/count and view/foldedLine state; app only handles default arrow/Home/End keys (ported in cursor.test.ts rows) |
| move to center of line from end | N/A | drives the cursorMove command with by/to/count and view/foldedLine state; app only handles default arrow/Home/End keys (ported in cursor.test.ts rows) |
| move up by cursor move command | N/A | drives the cursorMove command with by/to/count and view/foldedLine state; app only handles default arrow/Home/End keys (ported in cursor.test.ts rows) |
| move up by model line cursor move command | N/A | drives the cursorMove command with by/to/count and view/foldedLine state; app only handles default arrow/Home/End keys (ported in cursor.test.ts rows) |
| move down by model line cursor move command | N/A | drives the cursorMove command with by/to/count and view/foldedLine state; app only handles default arrow/Home/End keys (ported in cursor.test.ts rows) |
| move up with selection by cursor move command | N/A | drives the cursorMove command with by/to/count and view/foldedLine state; app only handles default arrow/Home/End keys (ported in cursor.test.ts rows) |
| move up and down with tabs by cursor move command | N/A | drives the cursorMove command with by/to/count and view/foldedLine state; app only handles default arrow/Home/End keys (ported in cursor.test.ts rows) |
| move up and down with end of lines starting from a long one by cursor move command | N/A | drives the cursorMove command with by/to/count and view/foldedLine state; app only handles default arrow/Home/End keys (ported in cursor.test.ts rows) |
| move to view top line moves to first visible line if it is first line | N/A | drives the cursorMove command with by/to/count and view/foldedLine state; app only handles default arrow/Home/End keys (ported in cursor.test.ts rows) |
| move to view top line moves to top visible line when first line is not visible | N/A | drives the cursorMove command with by/to/count and view/foldedLine state; app only handles default arrow/Home/End keys (ported in cursor.test.ts rows) |
| move to view top line moves to nth line from top | N/A | drives the cursorMove command with by/to/count and view/foldedLine state; app only handles default arrow/Home/End keys (ported in cursor.test.ts rows) |
| move to view top line moves to last line if n is greater than last visible line number | N/A | drives the cursorMove command with by/to/count and view/foldedLine state; app only handles default arrow/Home/End keys (ported in cursor.test.ts rows) |
| move to view center line moves to the center line | N/A | drives the cursorMove command with by/to/count and view/foldedLine state; app only handles default arrow/Home/End keys (ported in cursor.test.ts rows) |
| move to view bottom line moves to last visible line if it is last line | N/A | drives the cursorMove command with by/to/count and view/foldedLine state; app only handles default arrow/Home/End keys (ported in cursor.test.ts rows) |
| move to view bottom line moves to last visible line when last line is not visible | N/A | drives the cursorMove command with by/to/count and view/foldedLine state; app only handles default arrow/Home/End keys (ported in cursor.test.ts rows) |
| move to view bottom line moves to nth line from bottom | N/A | drives the cursorMove command with by/to/count and view/foldedLine state; app only handles default arrow/Home/End keys (ported in cursor.test.ts rows) |
| move to view bottom line moves to first line if n is lesser than first visible line number | N/A | drives the cursorMove command with by/to/count and view/foldedLine state; app only handles default arrow/Home/End keys (ported in cursor.test.ts rows) |
| move down should move to start of next blank line | N/A | drives the cursorMove command with by/to/count and view/foldedLine state; app only handles default arrow/Home/End keys (ported in cursor.test.ts rows) |
| move up should move to start of previous blank line | N/A | drives the cursorMove command with by/to/count and view/foldedLine state; app only handles default arrow/Home/End keys (ported in cursor.test.ts rows) |
| move down should skip over whitespace if already on blank line | N/A | drives the cursorMove command with by/to/count and view/foldedLine state; app only handles default arrow/Home/End keys (ported in cursor.test.ts rows) |
| move up should skip over whitespace if already on blank line | N/A | drives the cursorMove command with by/to/count and view/foldedLine state; app only handles default arrow/Home/End keys (ported in cursor.test.ts rows) |
| move up should go to first column of first line if not empty | N/A | drives the cursorMove command with by/to/count and view/foldedLine state; app only handles default arrow/Home/End keys (ported in cursor.test.ts rows) |
| move down should go to first column of last line if not empty | N/A | drives the cursorMove command with by/to/count and view/foldedLine state; app only handles default arrow/Home/End keys (ported in cursor.test.ts rows) |
| select down should select to start of next blank line | N/A | drives the cursorMove command with by/to/count and view/foldedLine state; app only handles default arrow/Home/End keys (ported in cursor.test.ts rows) |
| select up should select to start of previous blank line | N/A | drives the cursorMove command with by/to/count and view/foldedLine state; app only handles default arrow/Home/End keys (ported in cursor.test.ts rows) |
| move down by foldedLine skips a fold below the cursor | N/A | drives the cursorMove command with by/to/count and view/foldedLine state; app only handles default arrow/Home/End keys (ported in cursor.test.ts rows) |
| move up by foldedLine skips a fold above the cursor | N/A | drives the cursorMove command with by/to/count and view/foldedLine state; app only handles default arrow/Home/End keys (ported in cursor.test.ts rows) |
| move down by foldedLine with count treats each fold as one step | N/A | drives the cursorMove command with by/to/count and view/foldedLine state; app only handles default arrow/Home/End keys (ported in cursor.test.ts rows) |
| move down by foldedLine skips a multi-line fold as one step | N/A | drives the cursorMove command with by/to/count and view/foldedLine state; app only handles default arrow/Home/End keys (ported in cursor.test.ts rows) |
| move down by foldedLine at last line stays at last line | N/A | drives the cursorMove command with by/to/count and view/foldedLine state; app only handles default arrow/Home/End keys (ported in cursor.test.ts rows) |
| move up by foldedLine at first line stays at first line | N/A | drives the cursorMove command with by/to/count and view/foldedLine state; app only handles default arrow/Home/End keys (ported in cursor.test.ts rows) |
| move down by foldedLine with count clamps to last visible line after fold | N/A | drives the cursorMove command with by/to/count and view/foldedLine state; app only handles default arrow/Home/End keys (ported in cursor.test.ts rows) |
| move up by foldedLine with count clamps to first visible line before fold | N/A | drives the cursorMove command with by/to/count and view/foldedLine state; app only handles default arrow/Home/End keys (ported in cursor.test.ts rows) |

## src/vs/editor/test/browser/controller/columnSelectionPaste.test.ts

| Case | Status | Notes |
| --- | --- | --- |
| inserts successive rows from a single cursor | PASS | ported table row / Blood test |
| replaces a single-line selection with the first row | PASS | ported table row / Blood test |
| uses the start of a reversed selection | PASS | ported table row / Blood test |
| replaces an equal-height continuous selection with the first row | PASS | ported table row / Blood test |
| replaces a reversed equal-height continuous selection | PASS | ported table row / Blood test |
| replaces a full-line selection including its final newline | PASS | ported table row / Blood test |
| preserves the suffix when a reversed selection ends at column one | PASS | ported table row / Blood test |
| replaces a shorter continuous selection with the first row | PASS | ported table row / Blood test |
| replaces a taller continuous selection with the first row | PASS | ported table row / Blood test |
| pads short and empty lines to the block column | PASS | ported table row / Blood test |
| appends missing rows without moving the existing suffix | PASS | ported table row / Blood test |
| appends rows when the cursor is at the end of the file | PASS | ported table row / Blood test |
| pastes into an empty document | PASS | ported table row / Blood test |
| preserves empty and trailing copied rows | PASS | ported table row / Blood test |
| pads short lines for empty and trailing copied rows | PASS | ported table row / Blood test |
| appends empty and trailing copied rows | PASS | ported table row / Blood test |
| aligns using visible columns across tabs and spaces | PASS | ported table row / Blood test |
| pads short lines using the configured tab size | PASS | ported table row / Blood test |
| pads using visible widths of graphemes and full-width characters | PASS | ported table row / Blood test |
| uses grapheme boundaries and full-width character columns | PASS | ported table row / Blood test |
| pads copied rows to the same visible width | PASS | ported table row / Blood test |
| uses successive model lines when word wrap is enabled | N/A | view option / content-change event API outside the single-buffer app model |
| does not create cursors or truncate at the multi-cursor limit | N/A | view option / content-change event API outside the single-buffer app model |
| distributes matching cursors in document order | PASS | ported table row / Blood test |
| distributes matching non-empty selections | FAIL | column paste multi-destination distribution variant not asserted yet |
| repeats the whole text when multiple cursor counts differ | FAIL | column paste multi-destination distribution variant not asserted yet |
| uses normal replacement for multiple destinations including a multiline selection | FAIL | column paste multi-destination distribution variant not asserted yet |
| retains ordinary trailing-newline handling when spreading to multiple cursors | FAIL | column paste multi-destination distribution variant not asserted yet |
| block mode respects multiCursorPaste full for multiple destinations without row metadata | FAIL | column paste multi-destination distribution variant not asserted yet |
| full mode retains single-cursor multiline pasting | FAIL | column paste multi-destination distribution variant not asserted yet |
| full mode retains existing multi-cursor metadata distribution | FAIL | column paste multi-destination distribution variant not asserted yet |
| ordinary multiline copies spread into a rectangle at a single cursor | FAIL | column paste multi-destination distribution variant not asserted yet |
| missing block metadata still spreads multiline text at a single cursor | FAIL | column paste multi-destination distribution variant not asserted yet |
| preserves ordinary spread pasting without metadata | FAIL | column paste multi-destination distribution variant not asserted yet |
| preserves ordinary full pasting without metadata | FAIL | column paste multi-destination distribution variant not asserted yet |
| does not edit a read-only document | N/A | view option / content-change event API outside the single-buffer app model |
| preserves multi-cursor distribution through undo and redo in block mode | FAIL | undo restores text but Buffer.step_history clears multi selections |
| replaces a multiline selection and aligns later rows through undo and redo | FAIL | undo restores text but Buffer.step_history clears multi selections |
| preserves CRLF line endings | FAIL | column paste multi-destination distribution variant not asserted yet |
| leaves the cursor after rectangular padding on an empty trailing pasted row | FAIL | column paste multi-destination distribution variant not asserted yet |
| leaves the cursor after padding on an empty trailing pasted row | FAIL | column paste multi-destination distribution variant not asserted yet |
| leaves the cursor after padding on an appended empty row | FAIL | column paste multi-destination distribution variant not asserted yet |
| undo and redo preserve text and the original single selection | FAIL | undo restores text but Buffer.step_history clears multi selections |
| changes only the row ranges in one content change | N/A | view option / content-change event API outside the single-buffer app model |
| reports pasted ranges for cursors and multiline destination selections | FAIL | column paste multi-destination distribution variant not asserted yet |
| responds to spread, full, and spread configuration transitions | FAIL | column paste multi-destination distribution variant not asserted yet |
| respects overtype and pads short rows | FAIL | column paste multi-destination distribution variant not asserted yet |
| copy retains rectangular identity through clipboard serialization | FAIL | column paste multi-destination distribution variant not asserted yet |
| cut retains rectangular identity through clipboard serialization | FAIL | column paste multi-destination distribution variant not asserted yet |
| copies reversed rectangles in document order | FAIL | column paste multi-destination distribution variant not asserted yet |
| single-row column copies preserve the single-selection clipboard shape | FAIL | column paste multi-destination distribution variant not asserted yet |
| aligned ordinary multi-selections are not rectangular copies | FAIL | column paste multi-destination distribution variant not asserted yet |
| zero-width column selections retain ordinary whole-line copying | FAIL | column paste multi-destination distribution variant not asserted yet |
| changing the selection clears rectangular identity | FAIL | column paste multi-destination distribution variant not asserted yet |
| in-memory clipboard fallback retains rectangular identity only for matching text | FAIL | column paste multi-destination distribution variant not asserted yet |
| pastes a copied rectangle into another editor using serialized metadata | FAIL | column paste multi-destination distribution variant not asserted yet |
| older clipboard metadata without a block flag uses normal paste | FAIL | column paste multi-destination distribution variant not asserted yet |

## src/vs/editor/test/browser/controller/mouseTarget.test.ts

| Case | Status | Notes |
| --- | --- | --- |
| a renderer hit test on injected text reports it, like the DOM hit test | N/A | DOM / IME / mouse / clipboard / editor integration layer outside the buffer model |

## src/vs/editor/test/browser/controller/textAreaInput.test.ts

| Case | Status | Notes |
| --- | --- | --- |
| macOS - Chrome - Korean using 2-Set Korean (1) | N/A | DOM / IME / mouse / clipboard / editor integration layer outside the buffer model |
| macOS - Chrome - Korean using 2-Set Korean (2) | N/A | DOM / IME / mouse / clipboard / editor integration layer outside the buffer model |
| macOS - Chrome - Japanese using Hiragana (Google) | N/A | DOM / IME / mouse / clipboard / editor integration layer outside the buffer model |
| macOS - Chrome - Chinese using Pinyin - Traditional | N/A | DOM / IME / mouse / clipboard / editor integration layer outside the buffer model |
| macOS - Chrome - long press with arrow keys | N/A | DOM / IME / mouse / clipboard / editor integration layer outside the buffer model |
| macOS - Chrome - pressing quotes on US Intl | N/A | DOM / IME / mouse / clipboard / editor integration layer outside the buffer model |
| macOS - Chrome - inserting emoji using ctrl+cmd+space | N/A | DOM / IME / mouse / clipboard / editor integration layer outside the buffer model |
| macOS - Firefox - long press with mouse | N/A | DOM / IME / mouse / clipboard / editor integration layer outside the buffer model |
| macOS - Firefox - inserting emojis | N/A | DOM / IME / mouse / clipboard / editor integration layer outside the buffer model |
| macOS - Safari - Chinese - issue #119469 | N/A | DOM / IME / mouse / clipboard / editor integration layer outside the buffer model |
| Windows - Chrome - Japanese using Hiragana | N/A | DOM / IME / mouse / clipboard / editor integration layer outside the buffer model |
| Windows 11 - Chrome - Japanese using Hiragana | N/A | DOM / IME / mouse / clipboard / editor integration layer outside the buffer model |
| Windows - Chrome - Korean (1) | N/A | DOM / IME / mouse / clipboard / editor integration layer outside the buffer model |
| Windows 11 - Chrome - Korean (1) | N/A | DOM / IME / mouse / clipboard / editor integration layer outside the buffer model |
| Windows - Chrome - Korean (2) | N/A | DOM / IME / mouse / clipboard / editor integration layer outside the buffer model |
| Windows 11 - Chrome - Korean (2) | N/A | DOM / IME / mouse / clipboard / editor integration layer outside the buffer model |
| Windows - Chrome - Chinese | N/A | DOM / IME / mouse / clipboard / editor integration layer outside the buffer model |
| Windows 11 - Chrome - Chinese | N/A | DOM / IME / mouse / clipboard / editor integration layer outside the buffer model |
| Linux - Chrome - Korean | N/A | DOM / IME / mouse / clipboard / editor integration layer outside the buffer model |

## src/vs/editor/test/browser/controller/textAreaState.test.ts

| Case | Status | Notes |
| --- | --- | --- |
| fromTextArea | N/A | DOM / IME / mouse / clipboard / editor integration layer outside the buffer model |
| applyToTextArea | N/A | DOM / IME / mouse / clipboard / editor integration layer outside the buffer model |
| extractNewText - no previous state with selection | N/A | DOM / IME / mouse / clipboard / editor integration layer outside the buffer model |
| issue #2586: Replacing selected end-of-line with newline locks up the document | N/A | DOM / IME / mouse / clipboard / editor integration layer outside the buffer model |
| extractNewText - no previous state without selection | N/A | DOM / IME / mouse / clipboard / editor integration layer outside the buffer model |
| extractNewText - typing does not cause a selection | N/A | DOM / IME / mouse / clipboard / editor integration layer outside the buffer model |
| extractNewText - had the textarea empty | N/A | DOM / IME / mouse / clipboard / editor integration layer outside the buffer model |
| extractNewText - had the entire line selected | N/A | DOM / IME / mouse / clipboard / editor integration layer outside the buffer model |
| extractNewText - had previous text 1 | N/A | DOM / IME / mouse / clipboard / editor integration layer outside the buffer model |
| extractNewText - had previous text 2 | N/A | DOM / IME / mouse / clipboard / editor integration layer outside the buffer model |
| extractNewText - had previous text 3 | N/A | DOM / IME / mouse / clipboard / editor integration layer outside the buffer model |
| extractNewText - IME | N/A | DOM / IME / mouse / clipboard / editor integration layer outside the buffer model |
| extractNewText - isInOverwriteMode | N/A | DOM / IME / mouse / clipboard / editor integration layer outside the buffer model |
| extractMacReplacedText - does nothing if there is selection | N/A | DOM / IME / mouse / clipboard / editor integration layer outside the buffer model |
| extractMacReplacedText - does nothing if there is more than one extra char | N/A | DOM / IME / mouse / clipboard / editor integration layer outside the buffer model |
| extractMacReplacedText - does nothing if there is more than one changed char | N/A | DOM / IME / mouse / clipboard / editor integration layer outside the buffer model |
| extractMacReplacedText | N/A | DOM / IME / mouse / clipboard / editor integration layer outside the buffer model |
| issue #25101 - First key press ignored | N/A | DOM / IME / mouse / clipboard / editor integration layer outside the buffer model |
| issue #16520 - Cmd-d of single character followed by typing same character as has no effect | N/A | DOM / IME / mouse / clipboard / editor integration layer outside the buffer model |
| Android composition input 1 | N/A | DOM / IME / mouse / clipboard / editor integration layer outside the buffer model |
| Android composition input 2 | N/A | DOM / IME / mouse / clipboard / editor integration layer outside the buffer model |
| Android composition input 3 | N/A | DOM / IME / mouse / clipboard / editor integration layer outside the buffer model |
| Android backspace | N/A | DOM / IME / mouse / clipboard / editor integration layer outside the buffer model |
| simple | N/A | DOM / IME / mouse / clipboard / editor integration layer outside the buffer model |
| multiline | N/A | DOM / IME / mouse / clipboard / editor integration layer outside the buffer model |
| page | N/A | DOM / IME / mouse / clipboard / editor integration layer outside the buffer model |

## src/vs/editor/test/browser/controller/clipboardUtils.test.ts

| Case | Status | Notes |
| --- | --- | --- |
| pasting files copied in a file manager generates text from their paths, falling back to their names | N/A | DOM / IME / mouse / clipboard / editor integration layer outside the buffer model |

## src/vs/editor/test/browser/controller/nativeEditContextUtils.test.ts

| Case | Status | Notes |
| --- | --- | --- |
| tracks focus in the DOM node owner document | N/A | DOM / IME / mouse / clipboard / editor integration layer outside the buffer model |

## src/vs/editor/test/browser/controller/cursor.integrationTest.ts

| Case | Status | Notes |
| --- | --- | --- |
| issue #23913: Greater than 1000+ multi cursor typing replacement text appears inverted, lines begin to drop off selection | N/A | DOM / IME / mouse / clipboard / editor integration layer outside the buffer model |

## src/vs/editor/contrib/cursorUndo/test/browser/cursorUndo.test.ts

| Case | Status | Notes |
| --- | --- | --- |
| issue #82535: Edge case with cursorUndo | FAIL (not covered) | basic cursorUndo/cursorRedo covered in app/vscode_step1_multi_tests.blood; upstream edge cases not ported |
| issue #82535: Edge case with cursorUndo (reverse) | FAIL (not covered) | basic cursorUndo/cursorRedo covered in app/vscode_step1_multi_tests.blood; upstream edge cases not ported |

## src/vs/editor/contrib/wordOperations/test/browser/wordOperations.test.ts

| Case | Status | Notes |
| --- | --- | --- |
| cursorWordLeft - simple | PASS | ported table row / Blood test |
| cursorWordLeft - with selection | PASS | ported table row / Blood test |
| cursorWordLeft - issue #832 | PASS | ported table row / Blood test |
| cursorWordLeft - issue #48046: Word selection doesn't work as usual | PASS | ported table row / Blood test |
| cursorWordLeft - Recognize words | N/A | requires Intl.Segmenter word segmentation (ja locale) not present in Blood |
| cursorWordLeft - Does not recognize words | PASS | ported table row / Blood test |
| cursorWordLeft - issue #169904: cursors out of sync | FAIL | multi-selection word move implemented; this upstream multi-cursor case not asserted yet |
| cursorWordLeftSelect - issue #74369: cursorWordLeft and cursorWordLeftSelect do not behave consistently | PASS | ported table row / Blood test |
| cursorWordStartLeft | PASS | ported table row / Blood test |
| cursorWordStartLeft - issue #51119: regression makes VS compatibility impossible | PASS | ported table row / Blood test |
| issue #51275 - cursorWordStartLeft does not push undo/redo stack element | PASS | ported table row / Blood test |
| cursorWordEndLeft | PASS | ported table row / Blood test |
| cursorWordRight - simple | PASS | ported table row / Blood test |
| cursorWordRight - selection | PASS | ported table row / Blood test |
| cursorWordRight - issue #832 | PASS | ported table row / Blood test |
| cursorWordRight - issue #41199 | PASS | ported table row / Blood test |
| cursorWordRight - Recognize words | N/A | requires Intl.Segmenter word segmentation (ja locale) not present in Blood |
| cursorWordRight - Does not recognize words | PASS | ported table row / Blood test |
| moveWordEndRight | PASS | ported table row / Blood test |
| moveWordStartRight | PASS | ported table row / Blood test |
| issue #51119: cursorWordStartRight regression makes VS compatibility impossible | PASS | ported table row / Blood test |
| issue #64810: cursorWordStartRight skips first word after newline | PASS | ported table row / Blood test |
| cursorWordAccessibilityLeft | PASS | ported table row / Blood test |
| cursorWordAccessibilityRight | PASS | ported table row / Blood test |
| deleteWordLeft for non-empty selection | PASS | ported table row / Blood test |
| deleteWordLeft for cursor at beginning of document | PASS | ported table row / Blood test |
| deleteWordLeft for cursor at end of whitespace | PASS | ported table row / Blood test |
| deleteWordLeft for cursor just behind a word | PASS | ported table row / Blood test |
| deleteWordLeft for cursor inside of a word | PASS | ported table row / Blood test |
| deleteWordRight for non-empty selection | PASS | ported table row / Blood test |
| deleteWordRight for cursor at end of document | PASS | ported table row / Blood test |
| deleteWordRight for cursor at beggining of whitespace | PASS | ported table row / Blood test |
| deleteWordRight for cursor just before a word | PASS | ported table row / Blood test |
| deleteWordRight for cursor inside of a word | PASS | ported table row / Blood test |
| deleteWordLeft - issue #832 | PASS | ported table row / Blood test |
| deleteWordStartLeft | PASS | ported table row / Blood test |
| deleteWordEndLeft | PASS | ported table row / Blood test |
| deleteWordLeft - issue #24947 | PASS | ported table row / Blood test |
| deleteWordRight - issue #832 | PASS | ported table row / Blood test |
| deleteWordRight - issue #3882 | PASS | ported table row / Blood test |
| deleteWordStartRight - issue #3882 | PASS | ported table row / Blood test |
| deleteWordEndRight - issue #3882 | PASS | ported table row / Blood test |
| deleteWordStartRight | PASS | ported table row / Blood test |
| deleteWordEndRight | PASS | ported table row / Blood test |
| deleteWordRight - issue #3882 (1): Ctrl+Delete removing entire line when used at the end of line | PASS | ported table row / Blood test |
| deleteWordLeft - issue #3882 (2): Ctrl+Delete removing entire line when used at the end of line | PASS | ported table row / Blood test |
| deleteWordLeft - issue #91855: Matching (quote, bracket, paren) doesn't get deleted when hitting Ctrl+Backspace | PASS | ported table row / Blood test |
| deleteInsideWord - empty line | PASS | ported table row / Blood test |
| deleteInsideWord - in whitespace 1 | PASS | ported table row / Blood test |
| deleteInsideWord - in whitespace 2 | PASS | ported table row / Blood test |
| deleteInsideWord - in whitespace 3 | PASS | ported table row / Blood test |
| deleteInsideWord - in non-words | PASS | ported table row / Blood test |
| deleteInsideWord - in words 1 | PASS | ported table row / Blood test |
| deleteInsideWord - in words 2 | PASS | ported table row / Blood test |
| deleteInsideWord - onlyWord: does not delete whitespace before last word | PASS | ported table row / Blood test |
| deleteInsideWord - onlyWord: deletes just the word (leaves double spaces) | PASS | ported table row / Blood test |

## src/vs/editor/contrib/wordPartOperations/test/browser/wordPartOperations.test.ts

| Case | Status | Notes |
| --- | --- | --- |
| cursorWordPartLeft - basic | PASS | ported table row / Blood test |
| cursorWordPartLeft - issue #53899: whitespace | PASS | ported table row / Blood test |
| cursorWordPartLeft - issue #53899: underscores | PASS | ported table row / Blood test |
| cursorWordPartRight - basic | PASS | ported table row / Blood test |
| cursorWordPartRight - issue #53899: whitespace | PASS | ported table row / Blood test |
| cursorWordPartRight - issue #53899: underscores | PASS | ported table row / Blood test |
| cursorWordPartRight - issue #53899: second case | PASS | ported table row / Blood test |
| issue #93239 - cursorWordPartRight | PASS | ported table row / Blood test |
| issue #93239 - cursorWordPartLeft | PASS | ported table row / Blood test |
| deleteWordPartLeft - basic | PASS | ported table row / Blood test |
| deleteWordPartRight - basic | PASS | ported table row / Blood test |
| issue #158667: cursorWordPartLeft stops at "-" even when "-" is not in word separators | PASS | ported table row / Blood test |
| issue #158667: cursorWordPartRight stops at "-" even when "-" is not in word separators | PASS | ported table row / Blood test |
| issue #158667: deleteWordPartLeft stops at "-" even when "-" is not in word separators | PASS | ported table row / Blood test |
| issue #158667: deleteWordPartRight stops at "-" even when "-" is not in word separators | PASS | ported table row / Blood test |

## src/vs/editor/contrib/linesOperations/test/browser/linesOperations.test.ts

| Case | Status | Notes |
| --- | --- | --- |
| should sort selected lines in ascending order | PASS | ported table row / Blood test |
| should sort lines in ascending order | PASS | ported table row / Blood test |
| should sort multiple selections in ascending order | PASS | ported table row / Blood test |
| applies to whole document when selection is single line | PASS | ported table row / Blood test |
| should sort selected lines in descending order | PASS | ported table row / Blood test |
| should sort multiple selections in descending order | PASS | ported table row / Blood test |
| should remove duplicate lines within selection | PASS | ported table row / Blood test |
| should remove duplicate lines | PASS | ported table row / Blood test |
| should remove duplicate lines in multiple selections | PASS | ported table row / Blood test |
| should delete to the left of the cursor | PASS | ported table row / Blood test |
| should jump to the previous line when on first column | PASS | ported table row / Blood test |
| should keep deleting lines in multi cursor mode | PASS | ported table row / Blood test |
| should work in multi cursor mode | PASS | ported table row / Blood test |
| issue #36234: should push undo stop | FAIL | deleteAllLeft undo stop after typing not asserted in Blood |
| should join lines and insert space if necessary | PASS | ported table row / Blood test |
| #50471 Join lines at the end of document | PASS | ported table row / Blood test |
| should push undo stop | PASS | ported table row / Blood test |
| reverses lines | PASS | ported table row / Blood test |
| excludes empty last line | PASS | ported table row / Blood test |
| updates cursor | PASS | ported table row / Blood test |
| preserves cursor on empty last line | PASS | ported table row / Blood test |
| does not duplicate a line when another cursor is on the empty last line | FAIL | reverseLines duplicate-cursor empty-last-line case not asserted in Blood |
| is a no-op on an empty document | PASS | ported table row / Blood test |
| preserves selected text when selections do not span lines | FAIL | reverseLines non-spanning selection case not asserted in Blood |
| reverses lines within selection | PASS | ported table row / Blood test |
| reverses lines within partial selection | PASS | ported table row / Blood test |
| reverses lines with multiple selections | PASS | ported table row / Blood test |
| updates selection positions after reversal | PASS | ported table row / Blood test |
| excludes end line when selection ends at column 1 | PASS | ported table row / Blood test |
| transpose | PASS | ported table row / Blood test |
| toggle case | FAIL | partial only: full toggle-case table not ported; Unicode/locale casing and camel/pascal/kebab/title parity not verified |
| should be noop on empty | PASS | ported table row / Blood test |
| should delete selected range | PASS | ported table row / Blood test |
| should delete to the right of the cursor | PASS | ported table row / Blood test |
| should join two lines, if at the end of the line | PASS | ported table row / Blood test |
| should work with multiple cursors | PASS | ported table row / Blood test |
| should work with undo/redo | FAIL | deleteAllRight undo/redo not asserted in Blood |
| InsertLineBeforeAction | PASS | ported table row / Blood test |
| InsertLineAfterAction | PASS | ported table row / Blood test |
| Bug 18276:[editor] Indentation broken when selection is empty | PASS | ported table row / Blood test |
| issue #80736: Indenting while the cursor is at the start of a line of text causes the added spaces or tab to be selected | PASS | ported table row / Blood test |
| Indenting on empty line should move cursor | PASS | ported table row / Blood test |
| issue #62112: Delete line does not work properly when multiple cursors are on line | PASS | ported table row / Blood test |
| empty selection in middle of lines | PASS | ported table row / Blood test |
| empty selection at top of lines | PASS | ported table row / Blood test |
| empty selection at end of lines | PASS | ported table row / Blood test |
| with selection in middle of lines | PASS | ported table row / Blood test |
| with selection at top of lines | PASS | ported table row / Blood test |
| with selection at end of lines | PASS | ported table row / Blood test |
| with full line selection in middle of lines | PASS | ported table row / Blood test |
| with full line selection at top of lines | PASS | ported table row / Blood test |
| with full line selection at end of lines | PASS | ported table row / Blood test |
| multicursor 1 | PASS | ported table row / Blood test |

## src/vs/editor/contrib/linesOperations/test/browser/moveLinesCommand.test.ts

| Case | Status | Notes |
| --- | --- | --- |
| move first up / last down disabled | PASS | ported table row / Blood test |
| move first line down | PASS | ported table row / Blood test |
| move 2nd line up | PASS | ported table row / Blood test |
| issue #1322a: move 2nd line up | PASS | ported table row / Blood test |
| issue #1322b: move last line up | PASS | ported table row / Blood test |
| issue #1322c: move last line selected up | PASS | ported table row / Blood test |
| move last line up | PASS | ported table row / Blood test |
| move 4th line down | PASS | ported table row / Blood test |
| move multiple lines down | PASS | ported table row / Blood test |
| invisible selection is ignored | PASS | ported table row / Blood test |
| issue #117255: moving lines preserves a selection ending at the next line | FAIL | requires per-language indentationRules/onEnterRules which app move_lines does not apply |
| moving lines preserves a selection ending within removed indentation | FAIL | requires per-language indentationRules/onEnterRules which app move_lines does not apply |
| first line indentation adjust to 0 | FAIL | requires per-language indentationRules/onEnterRules which app move_lines does not apply |
| move lines across block | FAIL | requires per-language indentationRules/onEnterRules which app move_lines does not apply |
| move line should still work as before if there is no indentation rules | PASS | ported table row / Blood test |
| issue #54829. move block across block | FAIL | requires per-language indentationRules/onEnterRules which app move_lines does not apply |

## src/vs/editor/contrib/linesOperations/test/browser/copyLinesCommand.test.ts

| Case | Status | Notes |
| --- | --- | --- |
| copy first line down | PASS | ported table row / Blood test |
| copy first line up | PASS | ported table row / Blood test |
| copy last line down | PASS | ported table row / Blood test |
| copy last line up | PASS | ported table row / Blood test |
| issue #1322: copy line up | PASS | ported table row / Blood test |
| issue #1322: copy last line up | PASS | ported table row / Blood test |
| copy many lines up | PASS | ported table row / Blood test |
| ignore empty selection | PASS | ported table row / Blood test |
| empty selection | PASS | ported table row / Blood test |
| with selection | PASS | ported table row / Blood test |

## src/vs/editor/contrib/linesOperations/test/browser/sortLinesCommand.test.ts

| Case | Status | Notes |
| --- | --- | --- |
| no op unless at least two lines selected 1 | PASS | ported table row / Blood test |
| no op unless at least two lines selected 2 | PASS | ported table row / Blood test |
| sorting two lines ascending | PASS | ported table row / Blood test |
| sorting first 4 lines ascending | PASS | ported table row / Blood test |
| sorting all lines ascending | PASS | ported table row / Blood test |
| sorting first 4 lines descending | PASS | ported table row / Blood test |
| sorting all lines descending | PASS | ported table row / Blood test |

## src/vs/editor/contrib/comment/test/browser/lineCommentCommand.test.ts

| Case | Status | Notes |
| --- | --- | --- |
| comment single line | PASS | ported table row / Blood test |
| case insensitive | PASS | ported table row / Blood test |
| comment with token column fixed | PASS | ported table row / Blood test |
| _analyzeLines | N/A | internal static helper; behaviour asserted end-to-end by toggle/indentation rows |
| _normalizeInsertionPoint | N/A | internal static helper; behaviour asserted end-to-end by toggle/indentation rows |
| detects indentation | PASS | ported table row / Blood test |
| detects mixed indentation | PASS | ported table row / Blood test |
| ignores whitespace lines | PASS | ported table row / Blood test |
| removes its own | PASS | ported table row / Blood test |
| works in only whitespace | PASS | ported table row / Blood test |
| bug 9697 - whitespace before comment token | PASS | ported table row / Blood test |
| bug 10162 - line comment before caret | PASS | ported table row / Blood test |
| comment single line - leading whitespace | PASS | ported table row / Blood test |
| ignores invisible selection | PASS | ported table row / Blood test |
| multiple lines | PASS | ported table row / Blood test |
| multiple modes on multiple lines | PASS | ported table row / Blood test |
| toggle single line | PASS | ported table row / Blood test |
| toggle multiple lines | PASS | ported table row / Blood test |
| issue #5964: Ctrl+/ to create comment when cursor is at the beginning of the line puts the cursor in a strange position | PASS | ported table row / Blood test |
| issue #35673: Comment hotkeys throws the cursor before the comment | PASS | ported table row / Blood test |
| issue #2837 "Add Line Comment" fault when blank lines involved | PASS | ported table row / Blood test |
| issue #47004: Toggle comments shouldn't move cursor | PASS | ported table row / Blood test |
| insertSpace false | PASS | ported table row / Blood test |
| insertSpace false does not remove space | PASS | ported table row / Blood test |
| #352537: comment token ending with a space does not get a second space | PASS | ported table row / Blood test |
| does not ignore whitespace lines | PASS | ported table row / Blood test |
| comments single line | PASS | ported table row / Blood test |
| fall back to block comment command | FAIL | block comment tokens/command not implemented in app |
| fall back to block comment command - toggle | FAIL | block comment tokens/command not implemented in app |
| bug 9513 - expand single line to uncomment auto block | FAIL | block comment tokens/command not implemented in app |
| bug 9691 - always expand selection to line boundaries | FAIL | block comment tokens/command not implemented in app |
| no selection => uses indentation | FAIL | block comment tokens/command not implemented in app |
| can remove | FAIL | block comment tokens/command not implemented in app |
| issue #993: Remove comment does not work consistently in HTML | FAIL | block comment tokens/command not implemented in app |
| issue #24047 (part 1): Commenting code in JSX files | FAIL | block comment tokens/command not implemented in app |
| issue #24047 (part 2): Commenting code in JSX files | FAIL | block comment tokens/command not implemented in app |
| issue #36173: Commenting code in JSX tag body | FAIL | block comment tokens/command not implemented in app |

## src/vs/editor/contrib/comment/test/browser/blockCommentCommand.test.ts

| Case | Status | Notes |
| --- | --- | --- |
| empty selection wraps itself | PASS | ported table row / Blood test |
| invisible selection ignored | PASS | ported table row / Blood test |
| bug9511 | PASS | ported table row / Blood test |
| one line selection | PASS | ported table row / Blood test |
| one line selection toggle | PASS | ported table row / Blood test |
| multi line selection | PASS | ported table row / Blood test |
| multi line selection toggle | PASS | ported table row / Blood test |
| fuzzy removes | PASS | ported table row / Blood test |
| bug #30358 | PASS | ported table row / Blood test |
| issue #34618 | PASS | ported table row / Blood test |
| insertSpace false | PASS | ported table row / Blood test |
| insertSpace false does not remove space | PASS | ported table row / Blood test |

## src/vs/editor/contrib/indentation/test/browser/indentation.test.ts

| Case | Status | Notes |
| --- | --- | --- |
| single tabs only at start of line | PASS | ported table row / Blood test |
| multiple tabs at start of line | PASS | ported table row / Blood test |
| multiple tabs | PASS | ported table row / Blood test |
| empty lines | PASS | ported table row / Blood test |
| spaces only at start of line | PASS | ported table row / Blood test |
| multiple spaces at start of line | PASS | ported table row / Blood test |
| multiple spaces | PASS | ported table row / Blood test |
| issue #45996 | PASS | ported table row / Blood test |
| issue #119225: Do not add extra leading space when pasting JSDoc | N/A | requires per-language indentationRules/onEnterRules/tokenization or autoIndentOnPaste pipeline; app Buffer.newline only applies generic brace indentation (language rules owned by the aorta.editorcore port) |
| issue #167299: Blank line removes indent | N/A | requires per-language indentationRules/onEnterRules/tokenization or autoIndentOnPaste pipeline; app Buffer.newline only applies generic brace indentation (language rules owned by the aorta.editorcore port) |
| issue #29803: do not indent when pasting text with only one line | N/A | requires per-language indentationRules/onEnterRules/tokenization or autoIndentOnPaste pipeline; app Buffer.newline only applies generic brace indentation (language rules owned by the aorta.editorcore port) |
| issue #29753: incorrect indentation after comment | N/A | requires per-language indentationRules/onEnterRules/tokenization or autoIndentOnPaste pipeline; app Buffer.newline only applies generic brace indentation (language rules owned by the aorta.editorcore port) |
| issue #29753: incorrect indentation of header comment | N/A | requires per-language indentationRules/onEnterRules/tokenization or autoIndentOnPaste pipeline; app Buffer.newline only applies generic brace indentation (language rules owned by the aorta.editorcore port) |
| issue #209859: do not do change indentation when pasted inside of a string | N/A | requires per-language indentationRules/onEnterRules/tokenization or autoIndentOnPaste pipeline; app Buffer.newline only applies generic brace indentation (language rules owned by the aorta.editorcore port) |
| issue #208215: indent after arrow function | PASS | ported table row / Blood test |
| issue #208215: indent after arrow function 2 | PASS | ported table row / Blood test |
| issue #116843: indent after arrow function | PASS | ported table row / Blood test |
| issue #29755: do not add indentation on enter if indentation is already valid | PASS | ported table row / Blood test |
| issue #36090 | PASS | ported table row / Blood test |
| issue #115304: indent block comment onEnter | N/A | requires per-language indentationRules/onEnterRules/tokenization or autoIndentOnPaste pipeline; app Buffer.newline only applies generic brace indentation (language rules owned by the aorta.editorcore port) |
| issue #43244: indent when lambda arrow function is detected, outdent when end is reached | N/A | requires per-language indentationRules/onEnterRules/tokenization or autoIndentOnPaste pipeline; app Buffer.newline only applies generic brace indentation (language rules owned by the aorta.editorcore port) |
| issue #43244: incorrect indentation after if/for/while without braces | PASS | ported table row / Blood test |
| issue #208232: incorrect indentation inside of comments | N/A | requires per-language indentationRules/onEnterRules/tokenization or autoIndentOnPaste pipeline; app Buffer.newline only applies generic brace indentation (language rules owned by the aorta.editorcore port) |
| issue #209802: allman style braces in JavaScript | PASS | ported table row / Blood test |
| issue #225916: surrounding with brackets works after arrow function | N/A | requires per-language indentationRules/onEnterRules/tokenization or autoIndentOnPaste pipeline; app Buffer.newline only applies generic brace indentation (language rules owned by the aorta.editorcore port) |
| closing brace after braceless if followed by another statement keeps block indentation | PASS | ported table row / Blood test |
| issue #198350: in or when incorrectly match non keywords for Ruby | N/A | requires per-language indentationRules/onEnterRules/tokenization or autoIndentOnPaste pipeline; app Buffer.newline only applies generic brace indentation (language rules owned by the aorta.editorcore port) |
| issue #199050: should not indent after { detected in a string | N/A | requires per-language indentationRules/onEnterRules/tokenization or autoIndentOnPaste pipeline; app Buffer.newline only applies generic brace indentation (language rules owned by the aorta.editorcore port) |
| issue #118932: no indentation in visual basic files | N/A | requires per-language indentationRules/onEnterRules/tokenization or autoIndentOnPaste pipeline; app Buffer.newline only applies generic brace indentation (language rules owned by the aorta.editorcore port) |
| issue #118932: indent after Module declaration | N/A | requires per-language indentationRules/onEnterRules/tokenization or autoIndentOnPaste pipeline; app Buffer.newline only applies generic brace indentation (language rules owned by the aorta.editorcore port) |
| issue #118932: indent after Sub declaration | N/A | requires per-language indentationRules/onEnterRules/tokenization or autoIndentOnPaste pipeline; app Buffer.newline only applies generic brace indentation (language rules owned by the aorta.editorcore port) |
| issue #118932: dedent on End Sub | PASS | ported table row / Blood test |
| issue #118932: dedent on End Module | N/A | requires per-language indentationRules/onEnterRules/tokenization or autoIndentOnPaste pipeline; app Buffer.newline only applies generic brace indentation (language rules owned by the aorta.editorcore port) |
| issue #118932: indent after Function declaration | N/A | requires per-language indentationRules/onEnterRules/tokenization or autoIndentOnPaste pipeline; app Buffer.newline only applies generic brace indentation (language rules owned by the aorta.editorcore port) |
| issue #118932: dedent on End Function | N/A | requires per-language indentationRules/onEnterRules/tokenization or autoIndentOnPaste pipeline; app Buffer.newline only applies generic brace indentation (language rules owned by the aorta.editorcore port) |
| issue #118932: indent after If Then | N/A | requires per-language indentationRules/onEnterRules/tokenization or autoIndentOnPaste pipeline; app Buffer.newline only applies generic brace indentation (language rules owned by the aorta.editorcore port) |
| issue #118932: indent after ElseIf Then | N/A | requires per-language indentationRules/onEnterRules/tokenization or autoIndentOnPaste pipeline; app Buffer.newline only applies generic brace indentation (language rules owned by the aorta.editorcore port) |
| issue #118932: dedent and indent on Else | N/A | requires per-language indentationRules/onEnterRules/tokenization or autoIndentOnPaste pipeline; app Buffer.newline only applies generic brace indentation (language rules owned by the aorta.editorcore port) |
| issue #118932: indent after While | N/A | requires per-language indentationRules/onEnterRules/tokenization or autoIndentOnPaste pipeline; app Buffer.newline only applies generic brace indentation (language rules owned by the aorta.editorcore port) |
| issue #118932: dedent on End While | N/A | requires per-language indentationRules/onEnterRules/tokenization or autoIndentOnPaste pipeline; app Buffer.newline only applies generic brace indentation (language rules owned by the aorta.editorcore port) |
| issue #118932: indent after For | N/A | requires per-language indentationRules/onEnterRules/tokenization or autoIndentOnPaste pipeline; app Buffer.newline only applies generic brace indentation (language rules owned by the aorta.editorcore port) |
| issue #118932: dedent on Next | N/A | requires per-language indentationRules/onEnterRules/tokenization or autoIndentOnPaste pipeline; app Buffer.newline only applies generic brace indentation (language rules owned by the aorta.editorcore port) |
| issue #118932: indent after Do | N/A | requires per-language indentationRules/onEnterRules/tokenization or autoIndentOnPaste pipeline; app Buffer.newline only applies generic brace indentation (language rules owned by the aorta.editorcore port) |
| issue #118932: dedent on Loop | N/A | requires per-language indentationRules/onEnterRules/tokenization or autoIndentOnPaste pipeline; app Buffer.newline only applies generic brace indentation (language rules owned by the aorta.editorcore port) |
| issue #118932: indent after Select Case | N/A | requires per-language indentationRules/onEnterRules/tokenization or autoIndentOnPaste pipeline; app Buffer.newline only applies generic brace indentation (language rules owned by the aorta.editorcore port) |
| issue #118932: dedent on End Select | N/A | requires per-language indentationRules/onEnterRules/tokenization or autoIndentOnPaste pipeline; app Buffer.newline only applies generic brace indentation (language rules owned by the aorta.editorcore port) |
| issue #118932: indent after Try | N/A | requires per-language indentationRules/onEnterRules/tokenization or autoIndentOnPaste pipeline; app Buffer.newline only applies generic brace indentation (language rules owned by the aorta.editorcore port) |
| issue #118932: dedent and indent on Catch | N/A | requires per-language indentationRules/onEnterRules/tokenization or autoIndentOnPaste pipeline; app Buffer.newline only applies generic brace indentation (language rules owned by the aorta.editorcore port) |
| issue #118932: dedent and indent on Finally | N/A | requires per-language indentationRules/onEnterRules/tokenization or autoIndentOnPaste pipeline; app Buffer.newline only applies generic brace indentation (language rules owned by the aorta.editorcore port) |
| issue #118932: dedent on End Try | N/A | requires per-language indentationRules/onEnterRules/tokenization or autoIndentOnPaste pipeline; app Buffer.newline only applies generic brace indentation (language rules owned by the aorta.editorcore port) |
| issue #118932: indent after Class | N/A | requires per-language indentationRules/onEnterRules/tokenization or autoIndentOnPaste pipeline; app Buffer.newline only applies generic brace indentation (language rules owned by the aorta.editorcore port) |
| issue #118932: dedent on End Class | N/A | requires per-language indentationRules/onEnterRules/tokenization or autoIndentOnPaste pipeline; app Buffer.newline only applies generic brace indentation (language rules owned by the aorta.editorcore port) |
| issue #118932: full program indentation flow | N/A | requires per-language indentationRules/onEnterRules/tokenization or autoIndentOnPaste pipeline; app Buffer.newline only applies generic brace indentation (language rules owned by the aorta.editorcore port) |

## src/vs/editor/contrib/indentation/test/browser/indentationLineProcessor.test.ts

| Case | Status | Notes |
| --- | --- | --- |
| brackets inside of string | N/A | tests processed indentation rule context inside strings/comments/regex requiring language tokenization; not present in app Buffer |
| brackets inside of comment | N/A | tests processed indentation rule context inside strings/comments/regex requiring language tokenization; not present in app Buffer |
| brackets inside of regex | N/A | tests processed indentation rule context inside strings/comments/regex requiring language tokenization; not present in app Buffer |
| should increase | N/A | tests processed indentation rule context inside strings/comments/regex requiring language tokenization; not present in app Buffer |
| should decrease | N/A | tests processed indentation rule context inside strings/comments/regex requiring language tokenization; not present in app Buffer |
| should increase next line | N/A | tests processed indentation rule context inside strings/comments/regex requiring language tokenization; not present in app Buffer |

## src/vs/editor/contrib/multicursor/test/browser/multicursor.test.ts

| Case | Status | Notes |
| --- | --- | --- |
| issue #26393: Multiple cursors + Word wrap | FAIL | word wrap + multi-cursor view layout not supported |
| issue #2205: Multi-cursor pastes in reverse order | FAIL | multi-cursor paste order differs |
| issue #1336: Insert cursor below on last line adds a cursor to the end of the current line | FAIL | add cursor below on last line is a no-op in aorta.cursors |
| issue #8817: Cursor position changes when you cancel multicursor | FAIL | cursor undo/cancel command not implemented |
| issue #5400: "Select All Occurrences of Find Match" does not select all if find uses regex | FAIL | Find-widget regex occurrence mode not implemented in app |
| AddSelectionToNextFindMatchAction can work with multiline | FAIL | Ctrl+D multiline literal selection not ported |
| issue #6661: AddSelectionToNextFindMatchAction can work with touching ranges | FAIL | touching-range Ctrl+D selection not ported |
| issue #23541: Multiline Ctrl+D does not work in CRLF files | FAIL | CRLF multiline Ctrl+D not ported |
| AddSelectionToNextFindMatchAction starting with single collapsed selection | N/A | Find-widget selection occurrence matching / highlighting / focus session state is UI state outside the app Buffer |
| AddSelectionToNextFindMatchAction starting with two selections, one being collapsed 1) | N/A | Find-widget selection occurrence matching / highlighting / focus session state is UI state outside the app Buffer |
| AddSelectionToNextFindMatchAction starting with two selections, one being collapsed 2) | N/A | Find-widget selection occurrence matching / highlighting / focus session state is UI state outside the app Buffer |
| AddSelectionToNextFindMatchAction starting with all collapsed selections | N/A | Find-widget selection occurrence matching / highlighting / focus session state is UI state outside the app Buffer |
| AddSelectionToNextFindMatchAction starting with all collapsed selections on different words | N/A | Find-widget selection occurrence matching / highlighting / focus session state is UI state outside the app Buffer |
| issue #20651: AddSelectionToNextFindMatchAction case insensitive | FAIL | case-insensitive Find occurrence mode not implemented |
| defaults to Find and reports live option changes | N/A | Find-widget selection occurrence matching / highlighting / focus session state is UI state outside the app Buffer |
| default selected-text matching uses Find match case and whole word options | N/A | Find-widget selection occurrence matching / highlighting / focus session state is UI state outside the app Buffer |
| issue #18239: replacing selected prefixes preserves differently cased identifiers | FAIL (not covered) | core multicursor behaviour not ported/asserted here (mods/cursors has separate tests) |
| select all replaces only selected-text occurrences while regex Find is visible | N/A | Find-widget selection occurrence matching / highlighting / focus session state is UI state outside the app Buffer |
| changing Find options ends caret-started sessions before applying the selected-text matching setting | N/A | Find-widget selection occurrence matching / highlighting / focus session state is UI state outside the app Buffer |
| mixed-case initial selections are compared using the selection setting, not Find | N/A | Find-widget selection occurrence matching / highlighting / focus session state is UI state outside the app Buffer |
| Find-focused mixed-case initial selections respect Find match case false | N/A | Find-widget selection occurrence matching / highlighting / focus session state is UI state outside the app Buffer |
| Find-focused mixed-case initial selections respect Find match case true | N/A | Find-widget selection occurrence matching / highlighting / focus session state is UI state outside the app Buffer |
| switching focus transfers matching rules between selection and Find sessions | N/A | Find-widget selection occurrence matching / highlighting / focus session state is UI state outside the app Buffer |
| the default Find session survives returning focus to the editor | N/A | Find-widget selection occurrence matching / highlighting / focus session state is UI state outside the app Buffer |
| a selection session does not survive replacing the editor model | N/A | Find-widget selection occurrence matching / highlighting / focus session state is UI state outside the app Buffer |
| multiline CRLF selections match literal substrings with match case false | N/A | Find-widget selection occurrence matching / highlighting / focus session state is UI state outside the app Buffer |
| multiline CRLF selections match literal substrings with match case true | N/A | Find-widget selection occurrence matching / highlighting / focus session state is UI state outside the app Buffer |
| Find-focused regex select all follows Find options in both independent matching modes | N/A | Find-widget selection occurrence matching / highlighting / focus session state is UI state outside the app Buffer |
| add next occurrence does not highlight unrelated Find options | N/A | Find-widget selection occurrence matching / highlighting / focus session state is UI state outside the app Buffer |
| add previous occurrence does not highlight unrelated Find options | N/A | Find-widget selection occurrence matching / highlighting / focus session state is UI state outside the app Buffer |
| select all occurrences does not highlight unrelated Find options | N/A | Find-widget selection occurrence matching / highlighting / focus session state is UI state outside the app Buffer |
| Find-focused occurrence selection still highlights Find options | N/A | Find-widget selection occurrence matching / highlighting / focus session state is UI state outside the app Buffer |
| selection highlighting uses match case false, editor focused true | N/A | Find-widget selection occurrence matching / highlighting / focus session state is UI state outside the app Buffer |
| only suppress duplicate Find highlights with the same matching rules, match case false | N/A | Find-widget selection occurrence matching / highlighting / focus session state is UI state outside the app Buffer |
| selection highlighting uses match case true, editor focused true | N/A | Find-widget selection occurrence matching / highlighting / focus session state is UI state outside the app Buffer |
| only suppress duplicate Find highlights with the same matching rules, match case true | N/A | Find-widget selection occurrence matching / highlighting / focus session state is UI state outside the app Buffer |
| selection highlighting refreshes on case-only configuration changes without cursor movement | N/A | Find-widget selection occurrence matching / highlighting / focus session state is UI state outside the app Buffer |
| Find regex select-all discards an existing selection-driven session | N/A | Find-widget selection occurrence matching / highlighting / focus session state is UI state outside the app Buffer |
| caret-started sessions temporarily override and restore Find options in every matching mode | N/A | Find-widget selection occurrence matching / highlighting / focus session state is UI state outside the app Buffer |
| changing Find options ends a default caret-started session without reverting user preferences | N/A | Find-widget selection occurrence matching / highlighting / focus session state is UI state outside the app Buffer |
| enters mode | N/A | Find-widget selection occurrence matching / highlighting / focus session state is UI state outside the app Buffer |
| leaves mode when selection changes | N/A | Find-widget selection occurrence matching / highlighting / focus session state is UI state outside the app Buffer |
| Select Highlights respects mode  | N/A | Find-widget selection occurrence matching / highlighting / focus session state is UI state outside the app Buffer |

## Totals

- PASS: 292
- FAIL: 183
- N/A: 219
- Total cases recorded: 694
