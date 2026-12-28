# Port Audit — `mods/**/*_full.blood`

**Scope:** read-only audit of the recently completed headless ports (67 `*_full.blood` modules and matching test files). Focus: header claims vs. implementation, stubs/placeholders, constant forcing, dead or unreachable branches, wrong comparisons, ownership/robustness smells, tautological tests, and constants inconsistent with upstream VS Code 1.151.0 where the module claims an upstream mapping.

**Method:** sampled all 67 modules with automated scans for short/constant-return functions, empty bodies, ignored arguments, `let _ =` escapes, dead boolean expressions, duplicate assertions, and regex/parser helpers; then manually verified suspicious sites against the module docs/tests and `<path-to-vscode-checkout>`. No code was changed.

Intentional headless simplifications documented in a module header (e.g. in-memory files, deterministic clocks, no DOM) are not flagged merely for being simplified. Findings below are places where the implementation is internally inconsistent, contradicts its own docs/tests, silently loses data, or diverges from explicit upstream behavior it claims to port.

---

## Top 10 — Prioritized

### 1. [HIGH] Markdown HTML sanitizer allows `javascript:` URLs hidden behind leading whitespace/control characters
- **Location:** `mods/store/markdown_media_contrib_full.blood:586-630` (`mmc_uri_scheme`, `mmc_url_allowed`); default `allow_relative_link_paths = true` at `:48`.
- **Why it is wrong:** `mmc_uri_scheme` rejects any byte before `:` that is not alphanumeric/`+`/`-`/`.` and returns `.None` for a leading space, tab, newline, or other C0 control. `mmc_url_allowed` treats `.None` as a relative path and, for links, returns `allow_relative_link_paths` — which defaults to `true`. Therefore `<a href=" javascript:alert(1)">x</a>` or `href="java&#9;script:..."` (raw tab) survives `mmc_sanitize_markdown_html` unchanged. Real URL parsers strip leading ASCII whitespace/control bytes and ignore tabs/newlines inside the scheme, so the browser/Electron will execute it. This is a security regression versus the upstream DOMPurify-based sanitizer, which strips those bytes before protocol checks.
- **Suggested fix:** Normalize the attribute value before scheme extraction: strip leading C0/space bytes and remove `\t`, `\n`, `\r` before testing the scheme (or reject values containing them); mirror DOMPurify's URI whitespace handling. Add tests for `" javascript:alert(1)"`, `"java\tscript:alert(1)"`, and `"\u0000javascript:..."`.
- **Confidence:** High.

### 2. [HIGH] Custom JSON parser corrupts numbers and `\uXXXX` escapes
- **Location:** `mods/notices/workbench_user_data_profile_full.blood:146-174` (string `\u` branch), `:230-249` (number parser).
- **Why it is wrong:** For numbers, every digit is accumulated as `val = val * 10 + digit` while `.`, `e`, `E`, `+`, `-` are merely skipped. Thus `1.5` parses to `15`, `1e3` parses to `13`, `1.25e2` parses to `1252`, and malformed tokens like `1.2.3` or `1e` are accepted. For strings, `\uXXXX` is copied out literally as backslash-`u`+hex instead of being decoded; `wup_json_stringify` then escapes that backslash again, producing `"\\uXXXX"` on round-trip. These parsers feed profile template import, settings merge, snippets, global state, and profiles-editor JSON (`wup_json_parse` at `:251`, used at `:945`, `:1029`, `:1107`, `:1141`, `:2098`), so profile data is silently altered.
- **Suggested fix:** Parse JSON numbers with sign, integer digits, optional fraction, and optional exponent separately (or use `std.json` instead of the hand-written parser). Decode `\uXXXX` (including surrogate pairs) to scalar values and reject invalid escapes; reject invalid number syntax. Add round-trip tests for `1.5`, `-2.25e-2`, and `"\u00e9"`.
- **Confidence:** High.

### 3. [HIGH] Multi-line `outdent()` discards every edit except the last
- **Location:** `mods/snippet/editor_browser_controller_full.blood:1028-1118` (bug loop at `:1096-1103`).
- **Why it is wrong:** `let out = old_text` is never updated. The loop over descending edits rebuilds `n` from `old_text` on every iteration and assigns `c.doc = EbDoc.from_text(n)`. The final iteration is the lowest-offset edit, so for two or more touched lines only the first line's indentation change survives; the rest are reverted. The existing tests (`mods/snippet/editor_browser_controller_full_tests.blood:640-660`) only outdent single-line documents.
- **Suggested fix:** Accumulate into `out` (or apply each edit to `c.doc` / rebuild once using all edits), then remap selections. Add a test with a multi-line selection / multiple cursors verifying all touched lines lose indentation.
- **Confidence:** High.

### 4. [HIGH] Multi-line `tab()` collapses selections to carets and does not shift endpoints
- **Location:** `mods/snippet/editor_browser_controller_full.blood:933-1000`; helper `eb_shift_for_indent` at `:1021-1026` returns the input unchanged.
- **Why it is wrong:** In the multi-line / multi-cursor path, `carets` is pushed with only `a` (selection start); `want_anchor`, `want_active`, and `b` are explicitly discarded (`:973-976`). `new_sels` is built as an empty vector (`:979`), the loop computing `na`/`np` does nothing (`:980-987`), and after `apply_edits` the function returns (`:988-992`). Every selection therefore becomes a collapsed caret at the old start position, and carets are not shifted for the indentation columns. The comment at `:990-991` states the recomputation that was never implemented.
- **Suggested fix:** Use `eb_shift_for_indent` (implement the `add` accounting instead of discarding it) to build new selections from `anchor`/`active`, apply edits, then set `c.sels = new_sels` and update `primary`; or have `apply_edits` preserve shifted selections. Add assertions for selection endpoints after multi-line tab.
- **Confidence:** High.

### 5. [HIGH] `wse_compute_enablement_state` is a stub that always reports `EnabledGlobally`
- **Location:** `mods/findbox/workbench_services_extensions_full.blood:1897-1905`.
- **Why it is wrong:** The public function is documented as "`_computeEnablementState` in upstream order", but after computing `user_state` it discards it (`let _ = user_state`) and unconditionally returns `.EnabledGlobally`. Any caller using this public entry point ignores malicious/allowlist/workspace/trust/environment/dependency disablement. Existing tests exercise `wse_service_state`, not this function, so the stub is untested.
- **Suggested fix:** Delegate to the same logic as `wse_service_state_inner` using the supplied config/extension lists, or remove the public stub and require a service instance. Add at least one test for workspace-disabled or blocked extensions through this API.
- **Confidence:** High.

### 6. [HIGH] `add_raw_matches(..., ai = true)` unhides the wrong heading and never unhides the AI heading
- **Location:** `mods/peek/search_contrib_full.blood:2832-2834`.
- **Why it is wrong:** `hh` is selected as `ai_heading_handle` or `plain_heading_handle`, but the next line unconditionally clears `hidden` on `m.headings[m.plain_heading_handle]`. Adding AI results therefore makes the plain heading visible while leaving the AI heading hidden; adding plain results happens to work only by coincidence. This breaks visibility/rendering state after `batch_remove` hides a heading (`:3333`).
- **Suggested fix:** Change to `m.headings[hh].hidden = false` (or clear both iff intended, but upstream targets the result's heading). Add a test that hides the AI heading, adds AI results, and asserts only the AI heading becomes visible.
- **Confidence:** High.

### 7. [HIGH] Titlebar listens for the wrong layout setting key, so real layout-control changes are ignored
- **Location:** `mods/notices/titlebar_part_full.blood:2052-2077` (specifically `:2062-2063`).
- **Why it is wrong:** Upstream `LayoutSettings.LAYOUT_ACTIONS` is `workbench.layoutControl.enabled` (`src/vs/workbench/services/layout/browser/layoutService.ts:53`). The port checks `"workbench.layoutControls"` and `"workbench.layoutActions"` instead; neither is the real setting key. It also contains a dead clause `|| k == "window.commandCenter" && false` and a duplicate `if k == "workbench.layoutControls"` on the next line. As a result, changing the real layout-control setting triggers no `layout_affected` handling. Tests only flip the model field directly (`titlebar_part_full_tests.blood:1050-1058`), never this event path.
- **Suggested fix:** Use `workbench.layoutControl.enabled`; remove the dead and duplicated clauses. If modern-UI style refresh is in scope, also handle `workbench.experimental.modernUI` as upstream does in `updateStyles()`.
- **Confidence:** High.

### 8. [MEDIUM-HIGH] `kbs_rules_add` contradicts its own replacement contract and permits duplicate key+when rules
- **Location:** `mods/keyui/workbench_services_keybinding_full.blood:479-493` (condition at `:484`).
- **Why it is wrong:** The doc immediately above the function says "a rule with the same key + when replaces the prior rule (remove/overwrite semantics)". The implementation only replaces when key, `when`, **and** command all match. Adding a rule with the same key+when but a different command therefore appends a duplicate instead of replacing the old binding, producing conflicting rules. The existing duplicate test (`keybinding_full_tests.blood:269-275`) reuses the same command, masking the defect.
- **Suggested fix:** Match replacement on `(key, when_clause)` only, replacing/removing all existing entries for that key+when (or one, per upstream remove/add semantics), regardless of command. Add tests where same key+when changes command and where multiple pre-existing duplicates exist.
- **Confidence:** High (doc/implementation contradiction).

### 9. [MEDIUM] `remove_match` always emits `removed: true`, even when the file match remains
- **Location:** `mods/peek/search_contrib_full.blood:3229-3248` (line `:3247`).
- **Why it is wrong:** `removed: removed_file || true` is always `true`; `removed_file` is dead. The event's `elements` list is `[fmh]` (the file handle) even when only one match was removed and the file still exists. A consumer of `ScChangeEvent` therefore sees "file removed" on every single-match removal/replace, which can evict the wrong node from a tree UI. Existing tests only check tree state/counts for single match removal, not the event.
- **Suggested fix:** Emit the correct element handle (match handle when the file remains; file handle when it was removed), set `removed` based on the actual element removal, and remove the always-true expression. Add tests for partial vs. last-match removal events.
- **Confidence:** Medium-High.

### 10. [MEDIUM] `sc_lcut` truncates search previews at the wrong position
- **Location:** `mods/peek/search_contrib_full.blood:281-297`.
- **Why it is wrong:** The comment says it walks backwards to a word boundary within budget, but the code starts at `len - n` and scans forward to the first space, cutting everything earlier. For `sc_lcut("foo bar", 1, "…")` upstream `strings.lcut` returns `"…bar"` (remaining suffix shorter than `n`); the port returns `"…r"` (starts at index 6). For longer prefixes this can drop words or produce a single-character tail, changing every `Match.preview().before` string and dependents. The test only asserts `starts_with(SC_ELLIPSIS)` and an upper bound on length (`search_contrib_full_tests.blood:1115-1119`), not the content.
- **Suggested fix:** Implement upstream `lcut`: trim leading whitespace, if remaining length < `n` return it, otherwise advance word boundaries from the end until the remaining suffix is shorter than `n`, then prepend ellipsis. Add exact expected-string assertions (`"foo bar", n=1 -> "…bar"`, etc.).
- **Confidence:** High.

---

## Additional Findings

### 11. [MEDIUM] Extension URL handler branch ignores `extension_has_handler` and always marks the URL handled
- **Location:** `mods/findbox/workbench_services_extensions_full.blood:1504-1546` (line `:1544`).
- **Why:** `if st.extension_has_handler { out.handled = true } else { out.handled = true }` is a tautology; an installed extension with no handler still reports handled. The comment at `:1540` explicitly says tests only cover override behavior when absent. `let _ = trusted` at `:1534` is also dead.
- **Fix:** Use `st.extension_has_handler` (or override result) to set `handled`, and return unhandled when no handler exists. Add tests for installed-but-handlerless URL opening.
- **Confidence:** High.

### 12. [MEDIUM] Tokenization large-file fallback threshold is wrong and omits the 300k-line trigger
- **Location:** `mods/store/tokenization_contrib_full.blood:25`, `:319`, `:605`.
- **Why:** Upstream `TextModel.LARGE_FILE_SIZE_THRESHOLD` is `20 * 1024 * 1024` = 20,971,520 bytes and `LARGE_FILE_LINE_COUNT_THRESHOLD` is 300,000 lines (`src/vs/editor/common/model/textModel.ts:189-190`). The port uses 20,000,000 bytes and only checks byte total in `new()` and `replace_lines()`, so files between 20,000,000 and 20,971,520 bytes fall back early and files with >300k lines but smaller byte size never fall back.
- **Fix:** Set `TOK_LARGE_FILE_THRESHOLD_BYTES = 20_971_520` (or 20 * 1024 * 1024) and add a line-count threshold check (`lines.len() > 300_000`) to both fallback computations.
- **Confidence:** High.

### 13. [MEDIUM] Titlebar luminance formula is mathematically wrong (~x^2.75 instead of x^2.4)
- **Location:** `mods/notices/titlebar_part_full.blood:657-675`.
- **Why:** `x04 = root * root2 * (0.6 + 0.4 * root)` with `root = x^(1/4)` and `root2 = x^(1/2)` equals `0.6*x^0.75 + 0.4*x`, not `x^0.4`; multiplied by `x^2`, the function approximates `0.6*x^2.75 + 0.4*x^3` instead of `x^2.4`. At `x=0.2` it yields ~0.0104 vs the correct ~0.0211; at `x=0.5` ~0.139 vs ~0.189. Contrast ratios used for titlebar color selection are therefore substantially off. The WCAG threshold here is also `0.03928` instead of `0.04045`, unlike the accurate implementation in `mods/palette/workbench_browser_full.blood:2195-2209`.
- **Fix:** Use `pow(x, 2.4)` if available, reuse the exp/ln series approach from `wbb` (or `std.math`), and use the standard `0.04045` threshold. Add numeric tests against known luminance/contrast values.
- **Confidence:** High.

### 14. [MEDIUM] `wus_workbench_sync_store_type` is a no-op that drops the computed target
- **Location:** `mods/outline/workbench_user_data_sync_full.blood:938-947`.
- **Why:** The function computes `target` (switching between insiders/stable) and immediately discards it (`let _ = target`), then always returns `.None`. The doc says "only web + store switch"; no switch, log, event, or state update occurs. Tests only assert signed-out error and `.None` for an already-current web state (`workbench_user_data_sync_full_tests.blood:272-275`).
- **Fix:** Implement the upstream synchronise-store-type action (update `wb.store_type`, record log/event and perform store switch as modeled) or explicitly mark it unsupported in the header/tests; at minimum don't compute and discard `target`.
- **Confidence:** High.

### 15. [MEDIUM] Fractional `lineDecorationsWidth` `"ch"` values are truncated; test locks wrong result
- **Location:** `mods/git/editor_common_config_full.blood:810-835` (line `:827`), model storage at `:1812-1816`; test at `mods/git/editor_common_config_full_tests.blood:286`.
- **Why:** Upstream `EditorLineDecorationsWidth.validate` returns `-parseFloat(input)`, preserving fractions (`"3.5ch"` -> `-3.5`). The port converts to `i64` (`-(n.to_i64())`), so `"3.5ch"` becomes `-3`, and the test asserts `-3i64`, cementing the wrong behavior. `compute()` then multiplies by font char width using the truncated multiplier, giving wrong padding.
- **Fix:** Store the validated multiplier as `f64` (or a tagged value) and only clamp/round after multiplying by `typical_halfwidth_character_width`; update the test to expect `-3.5` before computation and the corresponding computed width.
- **Confidence:** High.

### 16. [MEDIUM] `ecl_outdent_before` inverts the `i(?!f\b)` condition
- **Location:** `mods/highlight/editor_common_languages_full.blood:566-580`.
- **Why:** The documented regex `^\s+([^{i\s]|i(?!f\b))` must reject `"  if"` (because `f` is followed by a word boundary) and accept an identifier such as `"  ifx"` (because `f` is followed by a word character). The port returns `true` when the character after `f` is end-of-string or a non-word byte (`i + 2 == n || !ecl_is_word_byte(...)`), exactly reversed: `"  if"` -> true, `"  ifx"` -> false.
- **Fix:** Return `false` when the next text after `i` is `f` followed by end-of-string or a non-word byte; return `true` otherwise (subject to the leading-whitespace check).
- **Confidence:** High.

### 17. [MEDIUM] `ecl_else_if_previous` accepts trailing non-whitespace after the closing `)`
- **Location:** `mods/highlight/editor_common_languages_full.blood:582-607`.
- **Why:** The regex `^\s*(((else ?)?if|for|while)\s*\(.*\)\s*|else\s*)$` requires only whitespace between the final `)` and end of line. The port scans for any `)` and returns `true`, so `"if (a) trailing"`, `"for (x) { junk"`, etc. are accepted even though they should not match. This misfires the `OutdentBefore` on-enter rule.
- **Fix:** After finding `)` inside the `core` slice, require that all remaining characters to `core.len()` are whitespace (or require the last non-whitespace character be `)`). Add direct tests for `"if (a)"`, `"if (a) junk"`, and `"if (a)   "`.
- **Confidence:** High.

### 18. [MEDIUM] `wss_is_hex4` accepts every ASCII letter, not just hex digits
- **Location:** `mods/explorer/workbench_services_search_files_full.blood:2973-2982` (used by `wss_unicode_escapes_to_pcre2` at `:2936-2971`).
- **Why:** The predicate uses `(b >= 65 && b <= 90) || (b >= 97 && b <= 122)`, accepting `G`–`Z` and `g`–`z`. Thus `\uZZZZ` is transformed into `\x{ZZZZ}` and `\u{123G}` into `\x{123G}`, producing invalid PCRE2 regexes instead of leaving the original escape untouched. Existing tests cover only non-hex-length and valid hex cases (`:1461-1473`).
- **Fix:** Restrict hex letters to `A-F`/`a-f` (`(b >= 65 && b <= 70) || (b >= 97 && b <= 102)`), and add negative tests such as `\u123G`, `\u{12G4}`.
- **Confidence:** High.

### 19. [MEDIUM] Unterminated quoted strings are accepted by the context-expression parser
- **Location:** `mods/dap/welcome_getting_started_full.blood:477-496` (`read_quoted`).
- **Why:** On end-of-input without a closing quote, `read_quoted` returns `.Some(out)` instead of `.None` (line `:495`). Therefore `wgs_parse_context_expr("foo == \"unclosed")` succeeds and the truncated value becomes a real comparison operand rather than rejecting the malformed `when` clause. The parser's other failure paths return `.None`, and callers treat parse failure as false (`:653-658`), so malformed extension walkthrough conditions can match unexpectedly.
- **Fix:** Return `.None` at end of input if the closing quote was not seen; add tests for unterminated single/double-quoted values.
- **Confidence:** High.

### 20. [MEDIUM] `bc_mnemonic_menu_label` ignores `force_disable`
- **Location:** `mods/palette/base_common_full.blood:3119-3132` (`let _ = force_disable` at `:3120`).
- **Why:** Upstream `mnemonicMenuLabel(label, forceDisableMnemonics)` when disabled (or on macOS) strips `(&&\w)` and `&&`, and escapes single `&` as `&&`; the port always applies the enabled-Windows conversion (`&&` -> `&`, `&` -> `&&`). Callers passing `true` still get active mnemonics in rendered menu labels. Only the `false` path is tested (`base_common_full_tests.blood:879`).
- **Fix:** Implement the disabled branch (strip `(&&\w)|&&`, double remaining `&`); accept a platform parameter if macOS behavior is needed; add tests for `force_disable == true`.
- **Confidence:** High.

### 21. [MEDIUM] Language-icon fallback CSS is an unfinished no-op; `removed_items_count` is a dead stub
- **Location:** `mods/lsp/workbench_services_themes_views_full.blood:1920`, `:1954-1958`; and `:2763-2767`.
- **Why:** In `wstv_file_icon_theme_load_json`, `show_lang` is computed, the `covered` language map is filled inside `if show_lang`, then nothing is emitted (`let _unused: u64 = 0`) and `let _ = show_lang` discards it. Upstream emits fallback language icon rules for registered languages not covered by associations; here those rules never appear. Separately, `wstv_model_remove` calls `if removed_items_count(removed_visible) { }`, where `removed_items_count` is a private helper that ignores its argument and returns `false` — dead code that suggests an unfinished counter/event was dropped.
- **Fix:** Emit the fallback language icon CSS rules (or explicitly document that no language-icon service exists in headless mode and remove the dead computation); replace the `removed_items_count` call with the intended count/update logic or delete it.
- **Confidence:** High for the no-op/stub; Medium for expected exact CSS shape.

### 22. [MEDIUM] Screen-reader paging ignores `trim_long_text` / `limit_chars`
- **Location:** `mods/snippet/editor_browser_controller_full.blood:319-365` (`:361-363`).
- **Why:** `trim_long_text` is discarded with `let _ = trim_long_text`, and the attempted length limit is dead: `if trim_long_text && value.len() > 0u64 { let _ = limit_chars }` does nothing. Upstream trims long screen-reader content around the selection; the port always returns untrimmed text, so very long lines produce huge screen-reader values and wrong selection offsets under trimming.
- **Fix:** Implement the trimming/centering algorithm using `limit_chars`, adjust `ss`/`se` accordingly, or remove the parameter and document the omission. Add a test with a >500-character line and `trim_long_text = true`.
- **Confidence:** High.

### 23. [MEDIUM] Memento test contains a tautological assertion
- **Location:** `mods/locations/workbench_common_full_tests.blood:450`.
- **Why:** `assert wbc_memento_get_entries(mut host, m.clone(), WbcStorageScope.Application) == wbc_memento_get_entries(mut host, m.clone(), WbcStorageScope.Application)` compares two identical calls, so it can never fail regardless of whether the memento stored/returned the array. It replaced a meaningful upstream assertion about the loaded entries.
- **Fix:** Assert the actual expected entry list/value, e.g. one `foo` entry equal to `[1,2,3]` (and check order/count). Also add a repeated-call consistency assertion if desired.
- **Confidence:** High.

### 24. [MEDIUM] `EccCursorCollection.replace` breaks the one-primary-cursor invariant
- **Location:** `mods/registry/editor_common_cursor_full.blood:580-585`.
- **Why:** The struct doc says "an ordered cursor list where exactly one cursor is primary", and `set_primary`/`add` normalize `is_primary` across all entries. `replace` simply assigns `c.cursors[index] = cursor`, leaving `primary_index` unchanged and never fixing `is_primary` flags. Replacing the primary cursor with a cursor carrying `is_primary = false` leaves zero primary flags; replacing a non-primary slot with `is_primary = true` creates two primaries. Tests only assert the boolean return and bounds (`editor_common_cursor_full_tests.blood:277-278`).
- **Fix:** Normalize after replacement: preserve/update `primary_index`, force `is_primary = (i == primary_index)` on all entries. Add tests asserting primary invariants after replacing primary and non-primary slots.
- **Confidence:** High.

### 25. [MEDIUM] Glob matcher only expands one brace group per segment and can blow up exponentially on `**`
- **Location:** `mods/locations/workbench_common_full.blood:1261-1281` and `:1324-1342`.
- **Why:** `wbc_segment_match` expands only the first `{...}` group and forwards the result to `wbc_segment_match_no_brace`, which treats any remaining braces literally. Patterns like `{a,b}{c,d}` or `{a,{b,c}}` fail to match. `wbc_glob_segments` also clones the full pattern/target segment vectors on every `**` branch and backtracks over all `j` positions; a pattern with repeated `**` segments can do exponential work/allocation, which is a robustness concern for user-supplied exclude/include patterns.
- **Fix:** Implement recursive brace expansion with nesting/escaping, and use memoized/iterative DP for `**` matching instead of recursive full-vector clones. Add nested/multiple-brace and pathological-`**` tests.
- **Confidence:** Medium-High.

### 26. [MEDIUM] Markdown preprocessor slices UTF-8 at a byte offset, risking invalid strings
- **Location:** `mods/store/platform_markdown_full.blood:1128-1135` (`:1131`).
- **Why:** `value[0u64..100_000u64]` truncates by byte offset. Upstream `preprocessMarkdownString` uses `value.substr(0, 100_000)`, which counts UTF-16 code units (or at minimum never cuts a code point in a JS string). If the 100,000th byte falls inside a multi-byte UTF-8 character, the port produces invalid UTF-8 / replacement data and the ellipsis length check (`cut.len == 100_003`) only holds for ASCII. The test only uses `"a"` (`platform_markdown_full_tests.blood:338-341`).
- **Fix:** Truncate at the nearest valid UTF-8 character boundary at or before 100,000 bytes (or replicate upstream UTF-16 length semantics if exact parity is required); add a test with multibyte text crossing the boundary.
- **Confidence:** Medium-High.

### 27. [MEDIUM] `preserve_case` is applied to the replacement template before `\U`/`\L`/`\u`/`\l` substitution, corrupting case ops
- **Location:** `mods/peek/search_contrib_full.blood:2253-2282` (`:2263-2270`), template parsing at `:2102-2177`.
- **Why:** When `preserve_case` is true and the replacement has parameters, `get_replace_string` runs `sc_build_replace_with_case_preserved(match, rp.pattern)` on the raw template (e.g. `\U$1`) and then runs `sc_substitute_groups`. If the matched text is lowercase, `sc_to_lower` turns `\U` into `\u`, so `\U$1` uppercases only the first character (`"Foo"`) instead of the whole group (`"FOO"`). Similarly `\L` can become `\l`. Existing tests only cover preserve-case with literal replacements or case ops without preserve-case (`:1090-1107`).
- **Fix:** Apply case-preservation only to literal template text around `${n}`/case-op directives (or apply it to substituted group values only when no explicit case op overrides), never to the backslash directive itself. Add tests combining `preserve_case` with `\U$1`, `\L$1`, `\u$1`, `\l$1`.
- **Confidence:** Medium-High.

### 28. [LOW-MEDIUM] `ToggleFullscreen` message arm is an empty no-op; `GetFullscreen` has dead `&& false`
- **Location:** `mods/store/markdown_media_contrib_full.blood:3505-3512`.
- **Why:** The comment in the `.ToggleFullscreen` arm says the headless model "uses the same fullscreen-expanded notification when a transition is active", but the arm body is empty — no message is pushed and no state changes. `.GetFullscreen` uses `c.fullscreen_expanded || (c.transition_masked && false)`, equivalent to `c.fullscreen_expanded`. Tests do not appear to cover ToggleFullscreen (`markdown_media_contrib_full_tests.blood` covers KaTeX/document sanitizer, not media-player state transitions).
- **Fix:** Implement the documented notification/state transition for `.ToggleFullscreen` (and decide whether transition masking should affect `expanded`), remove the dead `&& false`, and add controller tests.
- **Confidence:** High for dead/empty code; Medium for exact expected behavior.

### 29. [LOW-MEDIUM] Copy/paste documentation error for `letterSpacing` and dead `wus` helpers
- **Location:** `mods/git/editor_common_config_full.blood:787-803`; `mods/outline/workbench_user_data_sync_full.blood:1151-1157`, `:2136-2147`.
- **Why:**
  - The doc on `eccfg_letter_spacing_validate` says "`EditorLineHeight`'s validation function (float(value, 0) then clamp 0..150)", but the code (correctly per upstream `EditorFloatOption.clamp(x, -5, 20)`) clamps to `[-5, 20]`. The comment is wrong and could mislead future maintenance or test updates.
  - `wus_enablement_stub_enabled(status, fallback)` ignores `status` and returns `fallback`; it is called from `wus_workbench_set_status` to update `turning_on`. If status-dependent enablement was intended by the name/signature, this is a hidden placeholder; at minimum it is dead/confusing API.
  - `wus_auto_sync_trigger` ignores `sources` (`let _ = sources`), so triggered source telemetry/records are lost; tests only check `sync_now_calls`/event for immediate calls (`workbench_user_data_sync_full_tests.blood:768-771`).
- **Fix:** Correct the letter-spacing comment; either implement status-aware enablement and record sources in `WusWorkbench` (or remove the unused parameters and document the simplification). Add tests that assert trigger source is recorded.
- **Confidence:** High for doc mismatch/dead params; Medium for behavioral expectations.

### 30. [LOW] Additional dead/tautological conditions indicate unfinished branches
- **Locations:**
  - `mods/explorer/workbench_services_search_files_full.blood:2074`: `ps.len() != 1u64 || ps.len() == 1u64 && false` simplifies to `ps.len() != 1u64`.
  - `mods/notices/titlebar_part_full.blood:2062`: `... || k == "window.commandCenter" && false ...` (covered by finding 7).
  - `mods/palette/base_common_full.blood:1484`: `if k > 0 || (out.is_empty() && false)` dead clause.
  - `mods/store/markdown_media_contrib_full.blood:3506`: `c.transition_masked && false` (covered by finding 28).
- **Why:** These are leftover symbolic edits that obscure the real condition and suggest branches were disabled rather than removed. While the first three are currently behavior-preserving after simplification, they raise maintenance risk and mask intended logic differences.
- **Fix:** Remove the dead subexpressions and replace with the documented upstream condition; add tests for the edge case each was presumably guarding.
- **Confidence:** High.

### 31. [LOW] `ebcfg_js_length` only special-cases a small hand-picked set of non-ASCII probes
- **Location:** `mods/icons/editor_browser_config_full.blood:122-128`.
- **Why:** `ebcfg_js_length` returns `1.0` for six hard-coded non-ASCII characters and otherwise falls back to UTF-8 byte length. Any other one-code-unit character (e.g. `é`, `λ`, `中`) counts as 2–4 instead of 1 UTF-16 unit, and emoji surrogate pairs count as 4 bytes instead of 2 units. Width calculations using `EightPerChar`/`LigatureProbe` therefore diverge for arbitrary test probes. The comment acknowledges "known probes", so this is a test-model limitation rather than production logic, but it can hide width bugs in the port.
- **Fix:** Compute JavaScript `String.length` semantics properly (count UTF-16 code units: ASCII 1, BMP non-ASCII 1, supplementary code points 2), or at least document the exact supported probe set in the test header.
- **Confidence:** High.

### 32. [LOW] `wse_resolve_authority_initial` reports "Method not implemented" for an empty result list
- **Location:** `mods/findbox/workbench_services_extensions_full.blood:1667-1685` (fallback at `:1683`).
- **Why:** If the resolver returns no results (an empty vector), the function returns `attempts: 0, ok: false, error_message: "Method not implemented"` rather than a clear "not available/no resolver" result (`not_available: true`). This is an odd placeholder string that could leak into user-facing errors and is not covered by tests with `results = []`.
- **Fix:** Return a descriptive resolver-unavailable error (and set `not_available` consistently when no resolver exists), or document the sentinel message if upstream requires it. Add an empty-results test.
- **Confidence:** Medium.

---

## Quality / Test Gap Summary

- **Untested public stubs:** `wse_compute_enablement_state` (finding 5), `wus_workbench_sync_store_type` (14), language-icon fallback block (21), `removed_items_count` (21), and the ToggleFullscreen arm (28) are not exercised by tests in a way that would catch the no-op behavior.
- **Tests that lock in wrong behavior:** `mods/git/editor_common_config_full_tests.blood:286` asserts the truncated `-3i64` for `"3.5ch"` instead of upstream `-3.5`. `mods/locations/workbench_common_full_tests.blood:450` is a tautology. Preview truncation test only checks loose bounds (finding 10). Tab/outdent tests are single-line/single-cursor (findings 3–4). `platform_quickinput_full_tests.blood` / titlebar / extension tests use direct fields or only one branch, missing the wrong-key/tautology paths.
- **Unfinished-branch markers:** `let _ =` is used on real parameters 90+ times across the ports; most are harmless headless adaptations, but the ones cited above (`force_disable`, `large_file_optimizations`, `target`, `sources`, `show_lang`, `trim_long_text`, `check_version`, `cached_session`, `previous_version`, etc.) are worth a follow-up pass because several correspond to silently dropped behavior.
- **Constants/claims worth re-checking against upstream:** tokenization large-file thresholds (finding 12), titlebar layout key (7), markdown preprocess truncation (26), and the `git` config validation types (15).

No code changes were made; this report is documentation only.
