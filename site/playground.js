// <aorta-playground> — an interactive Aorta editor sample for the marketing page.
// Self-contained vanilla web component: shadow DOM, all styles, no dependencies.
// The code is editable in the browser; nothing is compiled or sent anywhere.
// The Aorta mark below is the exact geometry from brand/aorta-mark-mono.svg.
(() => {
  'use strict';

  if (customElements.get('aorta-playground')) return;

  const MARK_PATHS = [
    'M24 224 116 40Q126 20 136 40L154 76 80 224Z',
    'M164 96 228 224H172L152 184Q144 168 130 180L116 192Z',
  ];

  const markSvg = (cls) =>
    `<svg class="${cls}" viewBox="0 0 256 256" aria-hidden="true" focusable="false"><path d="${MARK_PATHS[0]}" fill="currentColor"/><path d="${MARK_PATHS[1]}" fill="currentColor"/></svg>`;

  // Real excerpts from core/find.blood, core/autopair.blood and core/stats.blood.
  const FIND_CODE = "/// Literal in-document find over UTF-8 byte offsets.\n///\n/// Matching is byte-for-byte and case-sensitive; no normalization or case folding is\n/// applied. All positions are UTF-8 byte offsets into the text, half-open `[start, end)`.\n/// An empty query never matches, so callers cannot loop forever on a zero-width hit.\nnamespace aorta;\n\n/// One literal match: the half-open UTF-8 byte span `[start, end)` in the searched text.\n@derive(Copy, Eq)\npub struct FindMatch {\n    pub start: u64,\n    pub end: u64,\n}\n\n/// Byte length of the match (`0` only for an empty span, which find never returns).\n@inline\npub fn FindMatch.len(m: FindMatch) -> u64 {\n    m.end - m.start\n}\n\n/// Whether `query` occurs byte-for-byte in `text` at byte offset `at`.\n@budget(max_heap_allocs: 0)\npriv fn find_at(text: str, query: str, at: u64) -> bool {\n    let qlen = query.len()\n    // Reject repeated prefixes with a different final byte before scanning the interior.\n    if text.byte(at) != query.byte(0) || text.byte(at + qlen - 1) != query.byte(qlen - 1) { return false }\n    let i: u64 = 1\n    while i < qlen - 1 {\n        if text.byte(at + i) != query.byte(i) {\n            return false\n        }\n        i += 1\n    }\n    true\n}\n\n/// Finds the next literal occurrence of `query` at or after byte offset `from`.\n///\n/// Returns the leftmost match whose start is at least `from`. Offsets beyond the text\n/// find nothing unless `wrap` is true. Overlapping candidates are considered (for\n/// example `\"aa\"` in `\"aaaa\"` at offsets 0 and 1). When no match starts at or after\n/// `from` and `wrap` is true, the earliest match in the whole text is returned. An empty\n/// query or an empty text returns `.None`.\n@budget(max_heap_allocs: 0)\npub fn find_next(text: str, query: str, from: u64, wrap: bool) -> Option<FindMatch> {\n    let tlen = text.len()\n    let qlen = query.len()\n    if qlen == 0 || qlen > tlen {\n        return .None\n    }\n    let last_start = tlen - qlen\n    if from <= last_start {\n        let at = from\n        while at <= last_start {\n            if find_at(text, query, at) {\n                return .Some(FindMatch { start: at, end: at + qlen })\n            }\n            at += 1\n        }\n    }\n    if !wrap || from == 0 {\n        return .None\n    }\n    let limit = if from <= last_start { from } else { last_start + 1 }\n    let at: u64 = 0\n    while at < limit {\n        if find_at(text, query, at) {\n            return .Some(FindMatch { start: at, end: at + qlen })\n        }\n        at += 1\n    }\n    .None\n}";
  const AUTOPAIR_CODE = "/// Typed auto-close decisions for brackets and quotes over UTF-8 byte selections.\n///\n/// Pairing is purely lexical and does not parse the language around the caret.\n/// Brackets pair as `()`, `[]` and `{}`; quotes pair as `\"\"`, `''` and `` `` ``.\n/// A selection is the half-open byte range `[start, end)`, clamped to the text\n/// and normalized when reversed. Every result is a complete edit: the text after\n/// accepting the typed byte, plus the selection (or caret) after the edit.\nnamespace aorta;\n\n/// One auto-close pair, expressed as its ASCII opening and closing bytes.\n@derive(Eq, Copy)\npub struct AutoPair {\n    pub open: u8,\n    pub close: u8,\n}\n\n/// The kind of handling chosen for one typed byte.\n@derive(Eq, Copy)\npub enum AutoPairDecision {\n    /// Typed an opener with no selection: insert opener and closer, caret between.\n    InsertPair,\n    /// Typed an opener with a non-empty selection: wrap the selection in the pair.\n    WrapSelection,\n    /// Typed a closer directly before the same closer: move past it without editing.\n    SkipCloser,\n    /// No auto-close rule applies: type normally, replacing any selection.\n    InsertPlain,\n}\n\n/// Result of feeding one typed byte to the auto-pair policy.\n@derive(Eq)\npub struct AutoPairResult {\n    pub decision: AutoPairDecision,\n    /// Full document text after applying the decision.\n    pub text: str,\n    /// Start of the resulting selection or caret, in UTF-8 bytes.\n    pub selection_start: u64,\n    /// End of the resulting selection or caret, in UTF-8 bytes.\n    pub selection_end: u64,\n}\n\n/// Whether `b` opens an auto-close pair.\n@budget(max_heap_allocs: 0)\npub fn autopair_is_opener(b: u8) -> bool {\n    b == 40 || b == 91 || b == 123 || b == 34 || b == 39 || b == 96\n}\n\n/// Whether `b` closes an auto-close pair.\n@budget(max_heap_allocs: 0)\npub fn autopair_is_closer(b: u8) -> bool {\n    b == 41 || b == 93 || b == 125 || b == 34 || b == 39 || b == 96\n}\n\n/// Pair opened by `open`, or `.None` when `open` is not an auto-close opener.\n@budget(max_heap_allocs: 0)\npub fn autopair_for_open(open: u8) -> Option<AutoPair> {\n    if open == 40 { return .Some(AutoPair { open: 40, close: 41 }) }\n    if open == 91 { return .Some(AutoPair { open: 91, close: 93 }) }\n    if open == 123 { return .Some(AutoPair { open: 123, close: 125 }) }\n    if open == 34 || open == 39 || open == 96 {\n        return .Some(AutoPair { open: open, close: open })\n    }\n    .None\n}\n\n/// Closing byte paired with `open`, or `.None` when `open` is not an opener.\n@budget(max_heap_allocs: 0)\npub fn autopair_closer(open: u8) -> Option<u8> {\n    match autopair_for_open(open) {\n        .Some(pair) => .Some(pair.close)\n        .None => .None,\n    }\n}";
  const STATS_CODE = "/// Status-bar statistics for UTF-8 documents and selections.\n///\n/// Offsets are UTF-8 byte offsets. A selection is the range between two offsets and\n/// is independent of their order; reversed offsets describe the same selection.\n/// Out-of-range offsets clamp to the end of the text, and an endpoint that falls\n/// inside a multibyte scalar snaps outward to the nearest scalar edge for a\n/// non-empty selection, so the statistics always describe complete UTF-8 scalars.\n/// An empty selection has zero rows, bytes and scalars.\n///\n/// Rows use the same line breaks as the editor: LF, CRLF and lone CR each end one\n/// row. A selection counts every row it touches, but a selection that ends right\n/// after a line break does not also count the following empty row. Document\n/// statistics always count at least one row, including for empty text and the\n/// trailing empty row after a final line break.\nnamespace aorta;\n\n/// Status-bar counts for a range of UTF-8 text.\n@derive(Eq, Copy)\npub struct SelectionStats {\n    /// Rows touched by the selection, or all rows of the document.\n    pub rows: u64,\n    /// UTF-8 bytes in the selection; every byte of a multibyte scalar counts.\n    pub bytes: u64,\n    /// Unicode scalar values in the selection; an emoji is one scalar, not two\n    /// UTF-16 code units or four bytes, and combining marks count separately.\n    pub scalars: u64,\n}\n\n/// First scalar boundary at or after `at`, clamped to the end of `text`.\npriv fn stats_ceil_boundary(text: str, at: u64) -> u64 {\n    let n = text.len()\n    if at >= n { return n }\n    let i = at\n    while i < n && !text.is_char_boundary(i) { i += 1 }\n    i\n}\n\n/// Counts UTF-8 scalar starts in the complete-scalar range `[start, end)`.\npriv fn stats_count_scalars(text: str, start: u64, end: u64) -> u64 {\n    let count: u64 = 0\n    let i = start\n    while i < end {\n        // Continuation bytes are 10xxxxxx; every other byte starts one scalar.\n        if (text.byte(i) & 192u8) != 128u8 { count += 1 }\n        i += 1\n    }\n    count\n}\n\n/// Counts rows touched by a non-empty range whose ends are scalar boundaries.\npriv fn stats_count_range_rows(text: str, start: u64, end: u64) -> u64 {\n    if end <= start { return 0 }\n    let rows: u64 = 1\n    let i = start\n    while i < end {\n        let b = text.byte(i)\n        if b == 10 {\n            // A row starts after LF only when the selection reaches past it.\n            if i + 1 < end { rows += 1 }\n            i += 1\n        } else if b == 13 {\n            let width: u64 = if i + 1 < text.len() && text.byte(i + 1) == 10 { 2 } else { 1 }\n            if i + width < end { rows += 1 }\n            i += width\n        } else {\n            i += 1\n        }\n    }\n    rows\n}";

  const SAMPLES = [
    {
      id: 'find',
      name: 'find.blood',
      path: 'core / find.blood',
      description: 'Literal find over UTF-8 bytes',
      code: FIND_CODE,
    },
    {
      id: 'autopair',
      name: 'autopair.blood',
      path: 'core / autopair.blood',
      description: 'Auto-close brackets and quotes',
      code: AUTOPAIR_CODE,
    },
    {
      id: 'stats',
      name: 'stats.blood',
      path: 'core / stats.blood',
      description: 'Count rows, bytes and scalars',
      code: STATS_CODE,
    },
  ];
  const SAMPLE_BY_ID = Object.fromEntries(SAMPLES.map((sample) => [sample.id, sample]));

  const STYLES = `
    :host {
      --ground: #0b0b0b;
      --panel: #0e0e0d;
      --raised: #161412;
      --ink: #f2ecdf;
      --soft: #c6beb0;
      --muted: #9b9488;
      --faint: #756f65;
      --rule: #272421;
      --rule-strong: #3a342e;
      --accent: #ff4538;
      --accent-soft: rgba(255, 69, 56, .14);
      --mono: "Berkeley Mono", "Commit Mono", "JetBrains Mono", ui-monospace, "SFMono-Regular", Menlo, Consolas, monospace;
      --code-size: 13px;
      --code-lh: 22px;
      --gutter: 54px;
      --pad-x: 18px;
      --pad-y: 15px;
      display: block;
      min-width: 0;
      color-scheme: dark;
      font-family: var(--mono);
      -webkit-font-smoothing: antialiased;
      text-rendering: optimizeLegibility;
    }
    :host([hidden]) { display: none; }
    *, *::before, *::after { box-sizing: border-box; }
    [hidden] { display: none !important; }
    button, input, textarea { font: inherit; color: inherit; }
    button { cursor: pointer; }
    svg { display: block; }
    button, input { -webkit-tap-highlight-color: transparent; }
    :focus-visible { outline: 2px solid var(--ink); outline-offset: -2px; }

    .frame {
      position: relative;
      isolation: isolate;
      display: flex;
      flex-direction: column;
      min-width: 0;
      overflow: hidden;
      border: 1px solid var(--rule-strong);
      border-radius: 14px;
      background: var(--ground);
      box-shadow: 0 34px 80px -32px rgba(0, 0, 0, .92), 0 8px 24px -12px rgba(0, 0, 0, .55);
      color: var(--ink);
      font-size: 12.5px;
    }

    /* Window chrome */
    .topbar {
      display: flex;
      align-items: center;
      justify-content: space-between;
      gap: 16px;
      min-height: 48px;
      padding: 0 18px;
      border-bottom: 1px solid var(--rule);
      background: linear-gradient(180deg, #131211, #0d0d0c);
    }
    .window-id { display: flex; align-items: center; gap: 9px; min-width: 0; font-size: 12.5px; line-height: 1; }
    .mark { width: 19px; height: 19px; flex: none; color: var(--accent); filter: drop-shadow(0 0 10px rgba(255, 69, 56, .16)); }
    .brand { color: var(--ink); font-weight: 700; letter-spacing: .015em; }
    .crumb { color: #514c45; }
    .path-current { min-width: 0; overflow: hidden; color: var(--muted); text-overflow: ellipsis; white-space: nowrap; }
    .sample-note { display: flex; align-items: center; gap: 8px; flex: none; color: #a9a194; font-size: 11px; line-height: 1; white-space: nowrap; }
    .sample-dot { width: 5px; height: 5px; flex: none; border-radius: 50%; background: var(--accent); box-shadow: 0 0 0 3px rgba(255, 69, 56, .12); }

    .workspace { display: grid; grid-template-columns: minmax(178px, 216px) minmax(0, 1fr); flex: 1; min-height: 0; }

    /* Sample explorer */
    .explorer {
      position: relative;
      display: flex;
      flex-direction: column;
      min-width: 0;
      overflow: hidden;
      padding: 16px 10px 12px;
      border-right: 1px solid var(--rule);
      background: linear-gradient(180deg, #0e0e0d, #0b0b0b);
    }
    .explorer-head { display: flex; align-items: baseline; justify-content: space-between; gap: 8px; padding: 0 8px 13px; color: #827b70; font-size: 10.5px; letter-spacing: .13em; line-height: 1.2; text-transform: uppercase; }
    .explorer-count { color: #625d55; font-size: 10.5px; letter-spacing: 0; text-transform: none; }
    .folder { display: flex; align-items: center; gap: 7px; padding: 0 8px 8px; color: #b3ab9d; font-size: 11.5px; line-height: 1.4; }
    .folder svg { width: 11px; height: 11px; flex: none; color: #756e63; }
    .files { display: flex; flex-direction: column; gap: 2px; min-width: 0; }
    .file-btn {
      position: relative;
      display: flex;
      align-items: center;
      gap: 9px;
      width: 100%;
      min-height: 38px;
      padding: 0 10px 0 12px;
      border: 0;
      border-radius: 6px;
      background: transparent;
      color: #a8a093;
      font-size: 12px;
      line-height: 1.2;
      text-align: left;
      transition: background-color .14s ease, color .14s ease;
    }
    .file-btn:hover { background: #151413; color: var(--ink); }
    .file-btn[aria-current="true"] { background: #1b1715; color: var(--ink); }
    .file-btn[aria-current="true"]::before { position: absolute; top: 9px; bottom: 9px; left: 0; width: 2px; border-radius: 2px; background: var(--accent); content: ""; }
    .file-icon { width: 13px; height: 13px; flex: none; color: #6f685e; transition: color .14s ease; }
    .file-btn:hover .file-icon { color: #a9a194; }
    .file-btn[aria-current="true"] .file-icon { color: var(--accent); }
    .file-name { min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
    .file-edited { display: none; width: 5px; height: 5px; flex: none; margin-left: auto; border-radius: 50%; background: var(--accent); }
    .file-btn.is-edited .file-edited { display: block; }
    .explorer-foot { position: relative; display: flex; align-items: flex-end; min-height: 122px; margin-top: auto; padding: 0 8px 2px; color: #6f685f; font-size: 10.5px; line-height: 1.3; z-index: 1; }
    .watermark { position: absolute; bottom: 22px; left: 6px; width: 102px; height: 102px; color: #181615; pointer-events: none; }

    /* Editor toolbar */
    .editor { display: flex; flex-direction: column; min-width: 0; min-height: 0; }
    .toolbar { display: flex; align-items: center; justify-content: space-between; gap: 10px; min-height: 44px; padding: 0 10px 0 17px; border-bottom: 1px solid var(--rule); background: #0d0d0c; }
    .tab-meta { display: flex; align-items: baseline; gap: 10px; min-width: 0; overflow: hidden; padding-left: 10px; border-left: 2px solid var(--accent); }
    .tab-name { flex: 0 1 auto; min-width: 0; overflow: hidden; color: var(--ink); font-size: 12px; font-weight: 600; line-height: 1.3; text-overflow: ellipsis; white-space: nowrap; }
    .tab-desc { min-width: 0; overflow: hidden; color: #7b7469; font-size: 11px; line-height: 1.3; text-overflow: ellipsis; white-space: nowrap; }
    .tools { display: flex; align-items: center; gap: 3px; flex: none; }
    .tool-btn {
      display: inline-flex;
      align-items: center;
      gap: 6px;
      height: 30px;
      padding: 0 8px;
      border: 1px solid transparent;
      border-radius: 6px;
      background: transparent;
      color: #b6ae9f;
      font-size: 11px;
      line-height: 1;
      white-space: nowrap;
      transition: background-color .14s ease, border-color .14s ease, color .14s ease, transform .1s ease;
    }
    .tool-btn svg { width: 13px; height: 13px; flex: none; }
    .tool-btn kbd { margin-left: 1px; padding: 3px 4px; border: 1px solid #302c27; border-radius: 4px; background: #121110; color: #817a6e; font: 9.5px/1 var(--mono); }
    .tool-btn:hover { border-color: #302c27; background: #1a1715; color: var(--ink); }
    .tool-btn:hover kbd { color: #b7af9f; }
    .tool-btn:active { transform: translateY(1px); }
    .tool-btn[aria-expanded="true"] { border-color: #4a302c; background: #1d1614; color: var(--ink); }
    .tool-divider { width: 1px; height: 16px; flex: none; margin: 0 3px; background: var(--rule); }
    .short-label { display: none; }

    /* Code surface */
    .stage { position: relative; height: 492px; min-width: 0; overflow: hidden; background: var(--ground); }
    .stage::after { position: absolute; inset: 0; z-index: 4; box-shadow: inset 0 0 0 1px rgba(255, 69, 56, .42); content: ""; opacity: 0; pointer-events: none; transition: opacity .12s ease; }
    .stage:has(.input:focus-visible)::after { opacity: 1; }
    .code-view { position: absolute; inset: 0; overflow: hidden; }
    .gutter { position: absolute; inset: 0 auto 0 0; z-index: 1; width: var(--gutter); overflow: hidden; border-right: 1px solid #1b1917; background: #0c0c0b; }
    .gutter-inner { padding: var(--pad-y) 0 40px; will-change: transform; }
    .ln { display: block; height: var(--code-lh); padding-right: 12px; color: #5d5851; font-size: calc(var(--code-size) - 1px); font-variant-numeric: tabular-nums; line-height: var(--code-lh); text-align: right; white-space: nowrap; transition: color .1s ease; }
    .ln.is-current { background: linear-gradient(90deg, transparent, rgba(255, 69, 56, .07)); color: #ff9188; }
    .highlight { position: absolute; inset: 0; margin: 0; overflow: hidden; color: var(--soft); font: var(--code-size)/var(--code-lh) var(--mono); font-variant-ligatures: none; pointer-events: none; tab-size: 4; }
    .highlight code { display: block; width: max-content; min-width: 100%; padding: var(--pad-y) 28px 40px calc(var(--gutter) + var(--pad-x)); will-change: transform; }
    .code-line { display: block; width: max-content; min-width: 100%; height: var(--code-lh); padding-right: 28px; white-space: pre; }
    .code-line.is-current { background: linear-gradient(90deg, rgba(255, 69, 56, .085), rgba(255, 255, 255, .032) 22%, rgba(255, 255, 255, .018)); box-shadow: inset 2px 0 0 rgba(255, 69, 56, .7); }
    .code-line.jump-flash { animation: line-flash .55s ease-out both; }
    @keyframes line-flash { from { background-color: rgba(255, 69, 56, .26); } }

    .tok-kw { color: #ff6257; }
    .tok-type { color: #e6bf87; }
    .tok-fn { color: #fff0d3; }
    .tok-str { color: #b9c7a0; }
    .tok-num { color: #e39a72; }
    .tok-attr { color: #ff8d82; }
    .tok-comment { color: #837c71; font-style: italic; }
    .tok-punct { color: #9b9387; }
    .tok-plain { color: #d8d1c4; }
    .hit { border-radius: 2px; background: rgba(255, 69, 56, .24); box-shadow: inset 0 -1px 0 rgba(255, 69, 56, .65); color: inherit; }
    .hit.is-current { background: var(--accent); box-shadow: 0 0 0 1px #ff8178, 0 0 16px rgba(255, 69, 56, .28); color: #0d0c0b !important; }

    .input {
      position: absolute;
      inset: 0 0 0 var(--gutter);
      z-index: 2;
      width: calc(100% - var(--gutter));
      height: 100%;
      margin: 0;
      padding: var(--pad-y) var(--pad-x) 40px;
      overflow: auto;
      border: 0;
      border-radius: 0;
      outline: 0;
      background: transparent;
      color: transparent;
      caret-color: #fff4e2;
      font: var(--code-size)/var(--code-lh) var(--mono);
      font-variant-ligatures: none;
      resize: none;
      tab-size: 4;
      white-space: pre;
      overflow-wrap: normal;
      word-wrap: normal;
      -webkit-text-fill-color: transparent;
      scrollbar-color: #322d28 transparent;
      scrollbar-width: thin;
      appearance: none;
    }
    .input::selection { background: rgba(255, 69, 56, .26); -webkit-text-fill-color: transparent; }
    .input::-webkit-scrollbar { width: 10px; height: 10px; }
    .input::-webkit-scrollbar-track { background: transparent; }
    .input::-webkit-scrollbar-thumb { border: 3px solid var(--ground); border-radius: 99px; background: #2b2723; }
    .input:hover::-webkit-scrollbar-thumb { background: #413b34; }

    /* Find bar */
    .find-bar {
      position: absolute;
      top: 9px;
      right: 16px;
      z-index: 10;
      display: flex;
      align-items: center;
      gap: 2px;
      width: min(416px, calc(100% - 32px));
      padding: 5px 5px 5px 10px;
      border: 1px solid var(--rule-strong);
      border-radius: 9px;
      background: var(--raised);
      box-shadow: 0 14px 34px rgba(0, 0, 0, .62), inset 0 1px 0 rgba(255, 255, 255, .04);
    }
    .find-bar:focus-within { border-color: #534940; }
    .find-icon { width: 13px; height: 13px; flex: none; margin-right: 3px; color: #837b70; }
    .find-bar input { flex: 1 1 80px; min-width: 0; height: 28px; padding: 0 4px 0 0; border: 0; outline: 0; background: transparent; color: var(--ink); caret-color: var(--accent); font-size: 12px; line-height: 28px; }
    .find-bar input::placeholder { color: #7e776c; }
    .find-count { flex: none; min-width: 38px; padding: 0 5px; color: #918a7e; font-size: 10.5px; font-variant-numeric: tabular-nums; line-height: 1; text-align: right; white-space: nowrap; }
    .find-count.is-empty { color: #ff8d82; }
    .find-btn { display: inline-flex; align-items: center; justify-content: center; flex: none; width: 28px; height: 28px; padding: 0; border: 1px solid transparent; border-radius: 5px; background: transparent; color: #aaa294; font-size: 11px; line-height: 1; transition: background-color .12s ease, border-color .12s ease, color .12s ease, transform .1s ease; }
    .find-btn svg { width: 13px; height: 13px; }
    .find-btn:hover:not(:disabled) { border-color: #3a342e; background: #26221f; color: var(--ink); }
    .find-btn:active:not(:disabled) { transform: translateY(1px); }
    .find-btn:disabled { cursor: default; opacity: .32; }
    .find-case { font-size: 11px; font-weight: 700; letter-spacing: -.02em; }
    .find-case[aria-pressed="true"] { border-color: var(--accent); background: var(--accent); color: #0d0c0b; }
    .find-bar :focus-visible { outline-offset: -1px; }

    /* Go to Symbol palette */
    .palette {
      position: absolute;
      top: 10px;
      left: 50%;
      z-index: 12;
      width: min(454px, calc(100% - 24px));
      overflow: hidden;
      border: 1px solid #433c35;
      border-radius: 12px;
      background: #141312;
      box-shadow: 0 28px 66px rgba(0, 0, 0, .74), inset 0 1px 0 rgba(255, 255, 255, .05);
      transform: translateX(-50%);
    }
    .palette-field { display: flex; align-items: center; gap: 9px; height: 46px; padding: 0 12px; border-bottom: 1px solid #292521; }
    .palette-field > svg { width: 14px; height: 14px; flex: none; color: var(--accent); }
    .palette-input { flex: 1; min-width: 0; height: 100%; padding: 0; border: 0; outline: 0; background: transparent; color: var(--ink); caret-color: var(--accent); font: 12.5px/1 var(--mono); }
    .palette-input::placeholder { color: #7e776c; }
    .palette-field kbd { flex: none; padding: 4px 5px; border: 1px solid #322d28; border-radius: 4px; background: #100f0e; color: #8a8276; font: 9.5px/1 var(--mono); }
    .symbol-list { position: relative; max-height: 262px; margin: 0; padding: 6px; overflow-y: auto; list-style: none; overscroll-behavior: contain; scrollbar-color: #3a342e transparent; scrollbar-width: thin; }
    .symbol-option { display: grid; grid-template-columns: 26px minmax(0, 1fr) auto; align-items: center; gap: 10px; min-height: 43px; padding: 5px 10px 5px 8px; border-radius: 7px; color: #c9c1b3; cursor: pointer; }
    .symbol-option:hover { background: #1a1816; }
    .symbol-option[aria-selected="true"] { background: #211c19; box-shadow: inset 2px 0 0 var(--accent); color: var(--ink); }
    .sym-glyph { display: inline-flex; align-items: center; justify-content: center; width: 24px; height: 24px; border: 1px solid #38322c; border-radius: 5px; background: #10100f; color: #a59c8e; font: 700 11px/1 var(--mono); }
    .symbol-option[aria-selected="true"] .sym-glyph { border-color: #5b342e; background: #1c1312; color: var(--accent); }
    .sym-main { display: flex; flex-direction: column; gap: 3px; min-width: 0; }
    .sym-name { overflow: hidden; font-size: 12.5px; line-height: 1.25; text-overflow: ellipsis; white-space: nowrap; }
    .sym-kind { overflow: hidden; color: #837c70; font-size: 10.5px; line-height: 1.25; text-overflow: ellipsis; white-space: nowrap; }
    .sym-line { color: #90887b; font-size: 10.5px; font-variant-numeric: tabular-nums; white-space: nowrap; }
    .symbol-empty { padding: 24px 12px 26px; color: #8f877b; font-size: 12px; line-height: 1.5; text-align: center; }
    .palette-foot { display: flex; align-items: center; justify-content: space-between; gap: 10px; padding: 8px 13px; border-top: 1px solid #26221f; background: #11100f; color: #7e776c; font-size: 10.5px; line-height: 1.3; }
    .palette-foot span:last-child { flex: none; color: #9a9285; font-variant-numeric: tabular-nums; }

    /* Status bar */
    .statusbar { display: flex; align-items: center; justify-content: space-between; gap: 12px; min-height: 30px; padding: 0 14px; overflow: hidden; border-top: 1px solid var(--rule); background: #0d0d0c; color: #9a9387; font-size: 10.5px; line-height: 1; white-space: nowrap; user-select: none; }
    .status-left, .status-right { display: flex; align-items: center; gap: 8px; min-width: 0; }
    .status-branch { width: 12px; height: 12px; flex: none; color: var(--accent); }
    .status-branch-label { color: #c9c1b4; }
    .status-sep { width: 3px; height: 3px; flex: none; border-radius: 50%; background: #514b43; }
    .status-kind { color: #d6cec0; }
    .status-edited { display: inline-flex; align-items: center; gap: 5px; color: #ff8c82; }
    .status-edited::before { width: 4px; height: 4px; border-radius: 50%; background: currentColor; content: ""; }
    .status-selection { color: #9a9387; font-variant-numeric: tabular-nums; }
    .status-pos { color: #e5ded1; font-variant-numeric: tabular-nums; }

    .sr-only { position: absolute; width: 1px; height: 1px; padding: 0; margin: -1px; overflow: hidden; clip-path: inset(50%); white-space: nowrap; border: 0; }

    @media (max-width: 900px) {
      .tab-desc { display: none; }
      .workspace { grid-template-columns: minmax(166px, 186px) minmax(0, 1fr); }
      .explorer { padding-inline: 8px; }
      .sample-note { font-size: 10.5px; }
      .tool-btn { padding-inline: 7px; }
    }

    @media (max-width: 720px) {
      :host { --code-size: 12.5px; --code-lh: 21px; --gutter: 43px; --pad-x: 13px; --pad-y: 13px; }
      .frame { border-radius: 11px; }
      .topbar { min-height: 44px; padding: 0 13px; }
      .window-id { gap: 8px; font-size: 12px; }
      .mark { width: 17px; height: 17px; }
      .crumb, .path-current, .sample-note { display: none; }
      .workspace { display: block; }
      .explorer { flex-direction: row; align-items: center; gap: 6px; overflow-x: auto; padding: 7px 8px; border-right: 0; border-bottom: 1px solid var(--rule); scrollbar-width: none; }
      .explorer::-webkit-scrollbar { display: none; }
      .explorer-head, .folder, .explorer-foot, .watermark { display: none; }
      .files { flex: 1 1 auto; flex-direction: row; gap: 4px; min-width: 0; }
      .file-btn { width: auto; min-height: 36px; flex: 1 1 0; justify-content: center; gap: 7px; min-width: 0; padding: 0 6px; font-size: 11.5px; white-space: nowrap; }
      .file-btn[aria-current="true"]::before { top: auto; right: 10px; bottom: 0; left: 10px; width: auto; height: 2px; }
      .file-btn.is-edited .file-edited { margin-left: 0; }
      .toolbar { min-height: 44px; padding: 0 8px 0 12px; }
      .tab-meta { padding-left: 8px; }
      .tab-name { font-size: 11.5px; }
      .tool-btn { height: 34px; padding: 0 8px; font-size: 11px; }
      .tool-btn kbd { display: none; }
      .long-label { display: none; }
      .short-label { display: inline; }
      .tool-divider { margin-inline: 2px; }
      .stage { height: 378px; }
      .ln { padding-right: 9px; }
      .find-bar { top: 7px; right: 8px; width: calc(100% - 16px); padding-left: 8px; }
      .find-icon { display: none; }
      .find-bar input { height: 32px; font-size: 12px; line-height: 32px; }
      .find-btn { width: 32px; height: 32px; }
      .find-count { min-width: 34px; padding-inline: 3px; }
      .palette { top: 7px; width: calc(100% - 16px); }
      .palette-field { height: 46px; }
      .palette-input { font-size: 13px; }
      .symbol-list { max-height: 204px; }
      .symbol-option { min-height: 45px; }
      .statusbar { padding: 0 11px; font-size: 10px; }
      .status-extra { display: none; }
    }

    @media (max-width: 480px) {
      .file-icon { display: none; }
    }

    @media (max-width: 380px) {
      .tab-meta { display: none; }
      .toolbar { justify-content: flex-end; }
    }

    @media (max-width: 400px) {
      .stage { height: 360px; }
      .tool-btn { gap: 5px; padding-inline: 6px; }
      .tool-divider { margin-inline: 1px; }
      .sym-kind { display: none; }
    }

    @media (hover: none) {
      .file-btn:hover { background: transparent; color: #a8a093; }
      .file-btn[aria-current="true"]:hover { background: #1b1715; color: var(--ink); }
      .tool-btn:hover { border-color: transparent; background: transparent; color: #b6ae9f; }
    }

    @media (prefers-reduced-motion: reduce) {
      *, *::before, *::after { animation: none !important; transition: none !important; scroll-behavior: auto !important; }
    }

    @media (forced-colors: active) {
      .frame, .find-bar, .palette { border-color: CanvasText; }
      .file-btn[aria-current="true"], .symbol-option[aria-selected="true"] { outline: 1px solid Highlight; }
      .code-view { display: none; }
      .input { color: CanvasText; caret-color: CanvasText; background: Canvas; -webkit-text-fill-color: CanvasText; }
      .hit.is-current { background: Highlight; color: HighlightText !important; }
    }
  `;

  const TEMPLATE = `
    <section class="frame" part="frame" aria-label="Interactive Aorta editor sample">
      <header class="topbar">
        <div class="window-id">
          ${markSvg('mark')}
          <span class="brand">Aorta</span>
          <span class="crumb" aria-hidden="true">/</span>
          <span class="path-current" id="path-current">core / find.blood</span>
        </div>
        <div class="sample-note"><span class="sample-dot" aria-hidden="true"></span>Interactive sample</div>
      </header>

      <div class="workspace">
        <aside class="explorer" aria-label="Sample explorer">
          <div class="explorer-head"><span>Explorer</span><span class="explorer-count">3 files</span></div>
          <div class="folder">
            <svg viewBox="0 0 12 12" aria-hidden="true"><path d="M2 3.5h2.4l1 1.2H10v4.8H2z" fill="none" stroke="currentColor" stroke-width="1.1" stroke-linejoin="round"/></svg>
            <span>core</span>
          </div>
          <div class="files" id="files" role="group" aria-label="Sample files"></div>
          <div class="explorer-foot" aria-hidden="true">
            ${markSvg('watermark')}
            <span>Blood · 0.0.23</span>
          </div>
        </aside>

        <section class="editor" aria-label="Editor">
          <div class="toolbar">
            <div class="tab-meta">
              <span class="tab-name" id="tab-name">find.blood</span>
              <span class="tab-desc" id="tab-desc">Literal find over UTF-8 bytes</span>
            </div>
            <div class="tools">
              <button class="tool-btn" id="find-btn" type="button" aria-label="Find in file" aria-haspopup="search" aria-expanded="false" aria-keyshortcuts="Meta+F Control+F">
                <svg viewBox="0 0 16 16" aria-hidden="true"><circle cx="7" cy="7" r="4.2" fill="none" stroke="currentColor" stroke-width="1.4"/><path d="m10.2 10.2 3.1 3.1" fill="none" stroke="currentColor" stroke-width="1.4" stroke-linecap="round"/></svg>
                <span>Find</span><kbd id="find-key">⌘F</kbd>
              </button>
              <button class="tool-btn" id="symbol-btn" type="button" aria-label="Go to symbol" aria-haspopup="dialog" aria-expanded="false" aria-keyshortcuts="Meta+Shift+O Control+Shift+O">
                <svg viewBox="0 0 16 16" aria-hidden="true"><path d="M5.6 4.3 2.5 8l3.1 3.7M10.4 4.3 13.5 8l-3.1 3.7M9 3.2 7 12.8" fill="none" stroke="currentColor" stroke-width="1.35" stroke-linecap="round" stroke-linejoin="round"/></svg>
                <span class="long-label">Go to symbol</span><span class="short-label">Symbols</span><kbd id="symbol-key">⌘⇧O</kbd>
              </button>
              <span class="tool-divider" aria-hidden="true"></span>
              <button class="tool-btn" id="reset-btn" type="button" aria-label="Reset this sample to its original code">
                <svg viewBox="0 0 16 16" aria-hidden="true"><path d="M3.2 8a4.8 4.8 0 1 0 1.5-3.5M3.2 3.6v2.8h2.8" fill="none" stroke="currentColor" stroke-width="1.4" stroke-linecap="round" stroke-linejoin="round"/></svg>
                <span>Reset</span>
              </button>
            </div>
          </div>

          <div class="stage">
            <div class="code-view" aria-hidden="true">
              <div class="gutter"><div class="gutter-inner" id="gutter-inner"></div></div>
              <pre class="highlight"><code id="highlight"></code></pre>
            </div>
            <textarea class="input" id="editor" aria-label="Blood code editor" aria-describedby="editor-help" spellcheck="false" autocapitalize="off" autocomplete="off" autocorrect="off" wrap="off"></textarea>

            <div class="find-bar" id="find-bar" role="search" aria-label="Find in file" hidden>
              <svg class="find-icon" viewBox="0 0 16 16" aria-hidden="true"><circle cx="7" cy="7" r="4.2" fill="none" stroke="currentColor" stroke-width="1.4"/><path d="m10.2 10.2 3.1 3.1" fill="none" stroke="currentColor" stroke-width="1.4" stroke-linecap="round"/></svg>
              <input id="find-input" type="text" placeholder="Find in file" aria-label="Find text" autocomplete="off" autocapitalize="off" spellcheck="false" enterkeyhint="next">
              <span class="find-count" id="find-count">0/0</span>
              <button class="find-btn" id="find-prev" type="button" aria-label="Previous match" title="Previous match (Shift+Enter)" disabled>
                <svg viewBox="0 0 16 16" aria-hidden="true"><path d="m4.5 9.5 3.5-3.5 3.5 3.5" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"/></svg>
              </button>
              <button class="find-btn" id="find-next" type="button" aria-label="Next match" title="Next match (Enter)" disabled>
                <svg viewBox="0 0 16 16" aria-hidden="true"><path d="m4.5 6.5 3.5 3.5 3.5-3.5" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"/></svg>
              </button>
              <button class="find-btn find-case" id="find-case" type="button" aria-label="Match case" aria-pressed="false" title="Match case">Aa</button>
              <button class="find-btn" id="find-close" type="button" aria-label="Close find" title="Close (Esc)">
                <svg viewBox="0 0 16 16" aria-hidden="true"><path d="m4.5 4.5 7 7m0-7-7 7" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round"/></svg>
              </button>
            </div>

            <div class="palette" id="palette" role="dialog" aria-modal="true" aria-label="Go to symbol" hidden>
              <div class="palette-field">
                <svg viewBox="0 0 16 16" aria-hidden="true"><path d="M5.6 4.3 2.5 8l3.1 3.7M10.4 4.3 13.5 8l-3.1 3.7M9 3.2 7 12.8" fill="none" stroke="currentColor" stroke-width="1.35" stroke-linecap="round" stroke-linejoin="round"/></svg>
                <input class="palette-input" id="palette-input" type="text" role="combobox" aria-label="Filter symbols" aria-expanded="true" aria-controls="symbol-list" aria-autocomplete="list" aria-activedescendant="" placeholder="Jump to a symbol" autocomplete="off" autocapitalize="off" spellcheck="false" enterkeyhint="go">
                <kbd>Esc</kbd>
              </div>
              <ul class="symbol-list" id="symbol-list" role="listbox" aria-label="Symbols"></ul>
              <div class="palette-foot"><span>↑↓ move · Enter jump · Esc close</span><span id="palette-count"></span></div>
            </div>
          </div>
        </section>
      </div>

      <footer class="statusbar" aria-label="Editor status">
        <div class="status-left">
          <svg class="status-branch" viewBox="0 0 16 16" aria-hidden="true"><circle cx="4" cy="3.2" r="1.8" fill="none" stroke="currentColor" stroke-width="1.35"/><circle cx="4" cy="12.8" r="1.8" fill="none" stroke="currentColor" stroke-width="1.35"/><circle cx="12" cy="4.5" r="1.8" fill="none" stroke="currentColor" stroke-width="1.35"/><path d="M4 5v6m0-2.2c0-3.6 8-.8 8-4.3" fill="none" stroke="currentColor" stroke-width="1.35" stroke-linecap="round"/></svg>
          <span class="status-branch-label">main</span>
          <span class="status-sep" aria-hidden="true"></span>
          <span class="status-kind">Blood</span>
          <span class="status-edited" id="status-edited" hidden>Edited</span>
          <span class="status-sep status-extra" aria-hidden="true"></span>
          <span class="status-extra">Spaces: 4</span>
          <span class="status-sep status-extra" aria-hidden="true"></span>
          <span class="status-extra">UTF-8</span>
          <span class="status-sep status-extra" aria-hidden="true"></span>
          <span class="status-extra">LF</span>
        </div>
        <div class="status-right">
          <span class="status-selection" id="status-selection" hidden></span>
          <span class="status-pos" id="status-pos">Ln 1, Col 1</span>
        </div>
      </footer>

      <p class="sr-only" id="editor-help">Editable Blood code sample. Press Command or Control plus F to find, or Command or Control plus Shift plus O to go to a symbol. Tab moves focus out of the editor.</p>
      <p class="sr-only" id="live-status" role="status" aria-live="polite" aria-atomic="true"></p>
    </section>
  `;

  const KEYWORDS = new Set([
    'as', 'break', 'const', 'continue', 'else', 'enum', 'extern', 'false', 'fn', 'for', 'if', 'impl',
    'in', 'let', 'loop', 'match', 'mod', 'move', 'mut', 'namespace', 'priv', 'pub', 'ref', 'return',
    'self', 'Self', 'static', 'struct', 'trait', 'true', 'type', 'unsafe', 'use', 'where', 'while',
  ]);
  const BUILTIN_TYPES = new Set([
    'bool', 'char', 'f32', 'f64', 'i8', 'i16', 'i32', 'i64', 'isize', 'str', 'u8', 'u16', 'u32', 'u64',
    'usize', 'void',
  ]);
  const TOKEN_RE = /(\/\/.*$)|(@[A-Za-z_][A-Za-z0-9_]*)|\b(\d[\d_]*(?:u8|u16|u32|u64|i8|i16|i32|i64|isize|usize|f32|f64)?)\b|("(?:\\.|[^"\\])*")|('(?:\\.|[^'\\])')|([A-Za-z_][A-Za-z0-9_]*)|(\s+)|([^\sA-Za-z0-9_]+)/g;
  const SYMBOL_PATTERNS = [
    { kind: 'fn', re: /\bfn\s+([A-Za-z_][A-Za-z0-9_]*(?:\.[A-Za-z_][A-Za-z0-9_]*)*)/, glyph: 'ƒ' },
    { kind: 'struct', re: /\bstruct\s+([A-Za-z_][A-Za-z0-9_]*)/, glyph: 'S' },
    { kind: 'enum', re: /\benum\s+([A-Za-z_][A-Za-z0-9_]*)/, glyph: 'E' },
    { kind: 'const', re: /\bconst\s+([A-Za-z_][A-Za-z0-9_]*)/, glyph: 'C' },
    { kind: 'trait', re: /\btrait\s+([A-Za-z_][A-Za-z0-9_]*)/, glyph: 'T' },
  ];
  const FILE_ICON = '<svg class="file-icon" viewBox="0 0 14 14" aria-hidden="true"><path d="M3.2 1.6h4.6l3 3v7.8H3.2z" fill="none" stroke="currentColor" stroke-width="1.2" stroke-linejoin="round"/><path d="M7.7 1.7v3h3" fill="none" stroke="currentColor" stroke-width="1.2" stroke-linejoin="round"/></svg>';
  const CHEVRON_DOWN = '<svg viewBox="0 0 12 12" aria-hidden="true"><path d="m3 4.5 3 3 3-3" fill="none" stroke="currentColor" stroke-width="1.2" stroke-linecap="round" stroke-linejoin="round"/></svg>';

  const escapeHtml = (value) => String(value)
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;');

  const escapeRegExp = (value) => value.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
  const clamp = (value, min, max) => Math.min(max, Math.max(min, value));

  function getLineStarts(code) {
    const starts = [0];
    for (let i = 0; i < code.length; i += 1) {
      if (code.charCodeAt(i) === 10) starts.push(i + 1);
    }
    return starts;
  }

  function findLineIndex(starts, offset) {
    let lo = 0;
    let hi = starts.length - 1;
    while (lo < hi) {
      const mid = (lo + hi + 1) >> 1;
      if (starts[mid] <= offset) lo = mid;
      else hi = mid - 1;
    }
    return lo;
  }

  function tokenizeLine(line) {
    const tokens = [];
    const re = new RegExp(TOKEN_RE.source, 'g');
    let match;
    while ((match = re.exec(line)) !== null) {
      const text = match[0];
      let cls;
      if (match[1] !== undefined) cls = 'comment';
      else if (match[2] !== undefined) cls = 'attr';
      else if (match[3] !== undefined) cls = 'num';
      else if (match[4] !== undefined || match[5] !== undefined) cls = 'str';
      else if (match[6] !== undefined) {
        if (KEYWORDS.has(text)) cls = 'kw';
        else if (BUILTIN_TYPES.has(text) || /^[A-Z]/.test(text)) cls = 'type';
        else if (/^\s*\(/.test(line.slice(re.lastIndex))) cls = 'fn';
        else cls = 'plain';
      } else if (match[7] !== undefined) cls = '';
      else cls = 'punct';

      tokens.push({ start: match.index, end: match.index + text.length, cls });
      if (text.length === 0) re.lastIndex += 1;
    }
    return tokens;
  }

  function computeMatches(code, query, caseSensitive) {
    if (!query) return [];
    const re = new RegExp(escapeRegExp(query), caseSensitive ? 'g' : 'gi');
    const matches = [];
    let match;
    while ((match = re.exec(code)) !== null) {
      matches.push({ start: match.index, end: match.index + match[0].length });
      if (match[0].length === 0) re.lastIndex += 1;
    }
    return matches;
  }

  function extractSymbols(code) {
    const symbols = [];
    code.split('\n').forEach((rawLine, lineIndex) => {
      const line = rawLine.split('//')[0];
      const found = [];
      for (const pattern of SYMBOL_PATTERNS) {
        const match = pattern.re.exec(line);
        if (!match) continue;
        const name = match[1];
        let kind = pattern.kind;
        let kindLabel = pattern.kind;
        if (kind === 'fn') {
          kindLabel = name.includes('.') ? 'method' : 'function';
        } else if (kind === 'const') {
          kindLabel = 'constant';
        }
        found.push({ name, kind, kindLabel, glyph: pattern.glyph, line: lineIndex, col: match.index + match[0].length - name.length });
      }
      found.sort((a, b) => a.col - b.col);
      symbols.push(...found);
    });
    return symbols;
  }

  class AortaPlayground extends HTMLElement {
    constructor() {
      super();
      this.attachShadow({ mode: 'open' });

      const style = document.createElement('style');
      style.textContent = STYLES;
      const template = document.createElement('template');
      template.innerHTML = TEMPLATE;
      this.shadowRoot.append(style, template.content.cloneNode(true));

      this.$ = (selector) => this.shadowRoot.querySelector(selector);
      this.root = this.shadowRoot;
      this.frame = this.$('.frame');
      this.filesEl = this.$('#files');
      this.pathEl = this.$('#path-current');
      this.tabNameEl = this.$('#tab-name');
      this.tabDescEl = this.$('#tab-desc');
      this.findBtn = this.$('#find-btn');
      this.symbolBtn = this.$('#symbol-btn');
      this.resetBtn = this.$('#reset-btn');
      this.findKeyEl = this.$('#find-key');
      this.symbolKeyEl = this.$('#symbol-key');
      this.stageEl = this.$('.stage');
      this.highlightEl = this.$('#highlight');
      this.codeScroller = this.$('.highlight');
      this.gutterEl = this.$('#gutter-inner');
      this.editor = this.$('#editor');
      this.findBar = this.$('#find-bar');
      this.findInput = this.$('#find-input');
      this.findCount = this.$('#find-count');
      this.findPrev = this.$('#find-prev');
      this.findNext = this.$('#find-next');
      this.findCase = this.$('#find-case');
      this.findClose = this.$('#find-close');
      this.paletteEl = this.$('#palette');
      this.paletteInput = this.$('#palette-input');
      this.symbolList = this.$('#symbol-list');
      this.paletteCount = this.$('#palette-count');
      this.statusPos = this.$('#status-pos');
      this.statusSelection = this.$('#status-selection');
      this.statusEdited = this.$('#status-edited');
      this.liveStatus = this.$('#live-status');

      this.isMac = /Mac|iPhone|iPad|iPod/.test((navigator.platform || '') + ' ' + (navigator.userAgent || ''));
      this.state = {
        currentId: 'find',
        docs: Object.fromEntries(SAMPLES.map((sample) => [sample.id, sample.code])),
        views: Object.fromEntries(SAMPLES.map((sample) => [sample.id, { start: 0, end: 0, scrollTop: 0, scrollLeft: 0 }])),
        lineStarts: [0],
        currentLine: 0,
        flashLine: -1,
        flashTimer: 0,
        findAnnounceTimer: 0,
        charWidth: 0,
        charFont: '',
        find: { open: false, query: '', caseSensitive: false, index: -1, matches: [] },
        palette: { open: false, index: 0, filtered: [], returnFocus: null },
      };

      this.announce = (message) => {
        this.liveStatus.textContent = '';
        window.setTimeout(() => { this.liveStatus.textContent = message; }, 20);
      };

      this.onDocSelectionChange = () => {
        if (this.root.activeElement === this.editor) this.refreshCursor();
      };
      this.onDocClick = (event) => {
        if (!this.state.palette.open) return;
        const path = event.composedPath();
        if (!path.includes(this.root.host) || path.includes(this.paletteEl) || path.includes(this.symbolBtn)) return;
        this.closePalette({ restoreFocus: false });
      };
      this.onRootKeydown = (event) => {
        if (event.defaultPrevented) return;
        const mod = event.metaKey || event.ctrlKey;
        const key = (event.key || '').toLowerCase();
        if (mod && !event.altKey && !event.shiftKey && key === 'f') {
          event.preventDefault();
          this.openFind();
          return;
        }
        if (mod && event.shiftKey && !event.altKey && (event.code === 'KeyO' || key === 'o')) {
          event.preventDefault();
          this.openPalette(this.root.activeElement || this.editor);
          return;
        }
        if (event.key === 'Escape') {
          if (this.state.palette.open) {
            event.preventDefault();
            this.closePalette({ restoreFocus: true });
          } else if (this.state.find.open) {
            event.preventDefault();
            this.closeFind();
          }
        }
      };

      this.buildExplorer();
      this.bindEvents();

      const modLabel = this.isMac ? '⌘' : 'Ctrl ';
      const shiftLabel = this.isMac ? '⇧' : 'Shift ';
      this.findKeyEl.textContent = `${modLabel}F`;
      this.symbolKeyEl.textContent = this.isMac ? `${modLabel}${shiftLabel}O` : 'Ctrl Shift O';
      this.findBtn.setAttribute('aria-keyshortcuts', 'Meta+F Control+F');
      this.symbolBtn.setAttribute('aria-keyshortcuts', 'Meta+Shift+O Control+Shift+O');

      this.loadFile('find', { initial: true });
    }

    connectedCallback() {
      document.addEventListener('selectionchange', this.onDocSelectionChange);
      document.addEventListener('click', this.onDocClick);
    }

    disconnectedCallback() {
      document.removeEventListener('selectionchange', this.onDocSelectionChange);
      document.removeEventListener('click', this.onDocClick);
      window.clearTimeout(this.state.flashTimer);
      window.clearTimeout(this.state.findAnnounceTimer);
    }

    get sample() { return SAMPLE_BY_ID[this.state.currentId]; }

    buildExplorer() {
      this.filesEl.innerHTML = SAMPLES.map((sample) => `
        <button class="file-btn" type="button" data-file="${sample.id}" aria-current="false" title="${escapeHtml(sample.description)}">
          ${FILE_ICON}
          <span class="file-name">${escapeHtml(sample.name)}</span>
          <span class="file-edited" aria-hidden="true"></span>
        </button>
      `).join('');
      this.fileButtons = Array.from(this.filesEl.querySelectorAll('.file-btn'));
    }

    bindEvents() {
      this.root.addEventListener('keydown', this.onRootKeydown);

      this.filesEl.addEventListener('click', (event) => {
        const button = event.target.closest('.file-btn');
        if (button) this.loadFile(button.dataset.file);
      });
      this.filesEl.addEventListener('keydown', (event) => {
        if (event.key !== 'ArrowDown' && event.key !== 'ArrowUp' && event.key !== 'Home' && event.key !== 'End') return;
        const index = this.fileButtons.indexOf(this.root.activeElement);
        if (index < 0) return;
        event.preventDefault();
        const last = this.fileButtons.length - 1;
        const nextIndex = event.key === 'Home' ? 0 : event.key === 'End' ? last : clamp(index + (event.key === 'ArrowDown' ? 1 : -1), 0, last);
        this.fileButtons[nextIndex].focus();
        this.loadFile(this.fileButtons[nextIndex].dataset.file);
      });

      this.findBtn.addEventListener('click', () => this.openFind());
      this.symbolBtn.addEventListener('click', () => {
        if (this.state.palette.open) this.closePalette({ restoreFocus: true });
        else this.openPalette(this.symbolBtn);
      });
      this.resetBtn.addEventListener('click', () => this.resetCurrent());

      this.editor.addEventListener('input', () => {
        this.state.docs[this.state.currentId] = this.editor.value;
        this.saveView();
        this.updateEditedUI();
        if (this.state.find.open) this.refreshFind({ selectCurrent: false, resetIndex: false });
        else this.refreshCursor();
        this.syncScroll();
      });
      for (const type of ['keyup', 'mouseup', 'focus', 'select']) {
        this.editor.addEventListener(type, () => this.refreshCursor());
      }
      this.editor.addEventListener('scroll', () => this.syncScroll(), { passive: true });

      this.findInput.addEventListener('input', () => {
        this.state.find.query = this.findInput.value;
        this.state.find.index = 0;
        this.refreshFind({ selectCurrent: true, resetIndex: false });
        this.scheduleFindAnnouncement();
      });
      this.findInput.addEventListener('keydown', (event) => {
        if (event.key === 'Enter') {
          event.preventDefault();
          this.moveFind(event.shiftKey ? -1 : 1);
        } else if (event.key === 'ArrowDown') {
          event.preventDefault();
          this.moveFind(1);
        } else if (event.key === 'ArrowUp') {
          event.preventDefault();
          this.moveFind(-1);
        } else if (event.key === 'Escape') {
          event.preventDefault();
          this.closeFind();
        }
      });
      this.findPrev.addEventListener('click', () => this.moveFind(-1));
      this.findNext.addEventListener('click', () => this.moveFind(1));
      this.findCase.addEventListener('click', () => this.toggleFindCase());
      this.findClose.addEventListener('click', () => this.closeFind());

      this.paletteInput.addEventListener('input', () => {
        this.state.palette.index = 0;
        this.renderPaletteOptions();
      });
      this.paletteInput.addEventListener('keydown', (event) => this.onPaletteKeydown(event));
      this.symbolList.addEventListener('mousedown', (event) => {
        if (event.target.closest('.symbol-option')) event.preventDefault();
      });
      this.symbolList.addEventListener('click', (event) => {
        const option = event.target.closest('.symbol-option');
        if (!option) return;
        const index = Number(option.dataset.index);
        if (Number.isInteger(index)) this.jumpToSymbol(index);
      });
    }

    loadFile(id, { initial = false } = {}) {
      const sample = SAMPLE_BY_ID[id];
      if (!sample) return;
      if (!initial && id === this.state.currentId) return;

      if (!initial) this.saveView();
      if (this.state.palette.open) this.closePalette({ restoreFocus: false });

      this.state.currentId = id;
      const view = this.state.views[id];
      const doc = this.state.docs[id];
      this.editor.value = doc;
      const start = clamp(view.start, 0, doc.length);
      const end = clamp(view.end, start, doc.length);
      this.editor.setSelectionRange(start, end);

      this.pathEl.textContent = sample.path;
      this.tabNameEl.textContent = sample.name;
      this.tabDescEl.textContent = sample.description;
      this.paletteInput.placeholder = `Jump to a symbol in ${sample.name}`;
      this.updateExplorerUI();

      if (this.state.find.open) {
        this.state.find.index = 0;
        this.refreshFind({ selectCurrent: true, resetIndex: true });
        if (!this.state.find.matches.length) {
          this.editor.scrollTop = view.scrollTop;
          this.editor.scrollLeft = view.scrollLeft;
          this.refreshCursor();
          this.syncScroll();
        }
      } else {
        this.editor.scrollTop = view.scrollTop;
        this.editor.scrollLeft = view.scrollLeft;
        this.refreshCursor();
        this.syncScroll();
      }

      if (!initial) this.announce(`Opened ${sample.name}. ${sample.description}. ${this.countSymbolsLabel(doc)}.`);
    }

    countSymbolsLabel(code) {
      const count = extractSymbols(code).length;
      return `${count} ${count === 1 ? 'symbol' : 'symbols'}`;
    }

    saveView() {
      const id = this.state.currentId;
      const doc = this.state.docs[id];
      this.state.docs[id] = this.editor.value;
      this.state.views[id] = {
        start: clamp(this.editor.selectionStart, 0, doc.length),
        end: clamp(this.editor.selectionEnd, 0, doc.length),
        scrollTop: this.editor.scrollTop,
        scrollLeft: this.editor.scrollLeft,
      };
    }

    updateExplorerUI() {
      this.fileButtons.forEach((button) => {
        const id = button.dataset.file;
        const sample = SAMPLE_BY_ID[id];
        const active = id === this.state.currentId;
        const edited = this.state.docs[id] !== sample.code;
        if (active) button.setAttribute('aria-current', 'true');
        else button.removeAttribute('aria-current');
        button.classList.toggle('is-edited', edited);
        button.setAttribute('aria-label', `${sample.name}, ${sample.description}${edited ? ', edited' : ''}`);
      });
    }

    updateEditedUI() {
      const edited = this.state.docs[this.state.currentId] !== this.sample.code;
      this.statusEdited.hidden = !edited;
      this.updateExplorerUI();
    }

    refreshCursor() {
      const code = this.editor.value;
      const starts = getLineStarts(code);
      this.state.lineStarts = starts;
      const pos = clamp(this.editor.selectionStart, 0, code.length);
      const end = clamp(this.editor.selectionEnd, 0, code.length);
      const line = findLineIndex(starts, pos);
      const selected = Math.abs(end - pos);
      this.state.currentLine = line;
      this.statusPos.textContent = `Ln ${line + 1}, Col ${pos - starts[line] + 1}`;
      if (selected > 0) {
        this.statusSelection.hidden = false;
        this.statusSelection.textContent = `${selected} selected`;
      } else {
        this.statusSelection.hidden = true;
      }
      this.renderCode();
      this.syncScroll();
    }

    renderCode() {
      const code = this.editor.value;
      const lineStarts = getLineStarts(code);
      this.state.lineStarts = lineStarts;
      const lines = code.split('\n');
      const { find } = this.state;
      const showHits = find.open && find.query.length > 0 && find.matches.length > 0;
      const hitsByLine = new Map();
      if (showHits) {
        find.matches.forEach((match, matchIndex) => {
          const lineIndex = findLineIndex(lineStarts, match.start);
          const lineStart = lineStarts[lineIndex];
          const list = hitsByLine.get(lineIndex) || [];
          list.push({ s: match.start - lineStart, e: match.end - lineStart, current: matchIndex === find.index });
          hitsByLine.set(lineIndex, list);
        });
      }

      const html = [];
      const numbers = [];
      for (let lineIndex = 0; lineIndex < lines.length; lineIndex += 1) {
        const line = lines[lineIndex];
        const hits = hitsByLine.get(lineIndex) || [];
        const tokens = tokenizeLine(line);
        let lineHtml = '';

        for (const token of tokens) {
          if (token.cls === '') {
            lineHtml += escapeHtml(line.slice(token.start, token.end));
            continue;
          }
          let cursor = token.start;
          for (const hit of hits) {
            if (hit.e <= cursor || hit.s >= token.end) continue;
            if (hit.s > cursor) {
              lineHtml += `<span class="tok-${token.cls}">${escapeHtml(line.slice(cursor, Math.min(hit.s, token.end)))}</span>`;
            }
            const hitStart = Math.max(hit.s, cursor);
            const hitEnd = Math.min(hit.e, token.end);
            if (hitEnd > hitStart) {
              lineHtml += `<span class="tok-${token.cls}"><mark class="hit${hit.current ? ' is-current' : ''}">${escapeHtml(line.slice(hitStart, hitEnd))}</mark></span>`;
              cursor = hitEnd;
            }
          }
          if (cursor < token.end) {
            lineHtml += `<span class="tok-${token.cls}">${escapeHtml(line.slice(cursor, token.end))}</span>`;
          }
        }

        const classes = ['code-line'];
        if (lineIndex === this.state.currentLine) classes.push('is-current');
        if (lineIndex === this.state.flashLine) classes.push('jump-flash');
        html.push(`<span class="${classes.join(' ')}" data-line="${lineIndex}">${lineHtml || ' '}</span>`);
        numbers.push(`<span class="ln${lineIndex === this.state.currentLine ? ' is-current' : ''}">${lineIndex + 1}</span>`);
      }

      this.highlightEl.innerHTML = html.join('');
      this.gutterEl.innerHTML = numbers.join('');
      this.syncScroll();
    }

    syncScroll() {
      this.codeScroller.scrollTop = this.editor.scrollTop;
      this.codeScroller.scrollLeft = this.editor.scrollLeft;
      this.gutterEl.style.transform = `translateY(${-this.editor.scrollTop}px)`;
    }

    getCharWidth() {
      const font = getComputedStyle(this.highlightEl).font;
      if (this.state.charFont === font && this.state.charWidth) return this.state.charWidth;
      const canvas = this._canvas || (this._canvas = document.createElement('canvas'));
      const ctx = canvas.getContext('2d');
      ctx.font = font;
      this.state.charFont = font;
      this.state.charWidth = ctx.measureText('MMMMMMMMMM').width / 10 || 7.8;
      return this.state.charWidth;
    }

    flashLine(line) {
      window.clearTimeout(this.state.flashTimer);
      this.state.flashLine = line;
      this.renderCode();
      this.state.flashTimer = window.setTimeout(() => { this.state.flashLine = -1; }, 600);
    }

    // ---------- Find ----------
    openFind() {
      if (this.state.palette.open) this.closePalette({ restoreFocus: false });
      const { find } = this.state;
      if (find.open) {
        this.findInput.focus({ preventScroll: true });
        this.findInput.select();
        return;
      }
      const selected = this.editor.value.slice(this.editor.selectionStart, this.editor.selectionEnd);
      if (selected && !selected.includes('\n') && selected.length <= 120) find.query = selected;
      window.clearTimeout(this.state.findAnnounceTimer);
      find.open = true;
      find.index = 0;
      this.findBar.hidden = false;
      this.findBtn.setAttribute('aria-expanded', 'true');
      this.findInput.value = find.query;
      this.refreshFind({ selectCurrent: true, resetIndex: true });
      this.findInput.focus({ preventScroll: true });
      this.findInput.select();
      this.announce(find.query
        ? `Find opened for ${find.query}. ${this.findSummary()}.`
        : 'Find opened. Type to search this file.');
    }

    closeFind() {
      const { find } = this.state;
      if (!find.open) return;
      window.clearTimeout(this.state.findAnnounceTimer);
      find.open = false;
      find.matches = [];
      find.index = -1;
      this.findBar.hidden = true;
      this.findBtn.setAttribute('aria-expanded', 'false');
      this.findPrev.disabled = true;
      this.findNext.disabled = true;
      this.findCount.textContent = '0/0';
      this.findCount.classList.remove('is-empty');
      this.renderCode();
      this.editor.focus({ preventScroll: true });
      this.refreshCursor();
      this.announce('Find closed.');
    }

    findSummary() {
      const { find } = this.state;
      if (!find.query) return 'No search text';
      if (!find.matches.length) return `No matches for ${find.query}`;
      const match = find.matches[find.index];
      const line = findLineIndex(this.state.lineStarts, match.start) + 1;
      return `Match ${find.index + 1} of ${find.matches.length} on line ${line}`;
    }

    scheduleFindAnnouncement() {
      window.clearTimeout(this.state.findAnnounceTimer);
      this.state.findAnnounceTimer = window.setTimeout(() => {
        if (this.state.find.open) this.announce(`${this.findSummary()}.`);
      }, 320);
    }

    refreshFind({ selectCurrent = false, resetIndex = false } = {}) {
      const { find } = this.state;
      if (!find.open) return;
      this.state.lineStarts = getLineStarts(this.editor.value);
      find.matches = computeMatches(this.editor.value, find.query, find.caseSensitive);
      if (!find.matches.length) find.index = -1;
      else if (resetIndex || find.index < 0 || find.index >= find.matches.length) find.index = 0;

      const hasMatches = find.index >= 0;
      this.findCount.textContent = hasMatches ? `${find.index + 1}/${find.matches.length}` : '0/0';
      this.findCount.classList.toggle('is-empty', Boolean(find.query) && !hasMatches);
      this.findPrev.disabled = !hasMatches;
      this.findNext.disabled = !hasMatches;

      if (selectCurrent && hasMatches) this.applyCurrentMatch(true);
      else this.refreshCursor();
    }

    applyCurrentMatch(scroll) {
      const { find } = this.state;
      const match = find.matches[find.index];
      if (!match) return;
      this.editor.setSelectionRange(match.start, match.end);
      this.refreshCursor();
      if (scroll) this.scrollMatchIntoView(match);
      this.syncScroll();
    }

    scrollMatchIntoView(match) {
      this.state.lineStarts = getLineStarts(this.editor.value);
      const starts = this.state.lineStarts;
      const line = findLineIndex(starts, match.start);
      const lineHeight = parseFloat(getComputedStyle(this.editor).lineHeight) || 22;
      const padY = parseFloat(getComputedStyle(this.editor).paddingTop) || 15;
      const lineTop = padY + line * lineHeight;
      const viewTop = this.editor.scrollTop;
      const viewHeight = this.editor.clientHeight;
      if (lineTop < viewTop + lineHeight || lineTop + lineHeight > viewTop + viewHeight - lineHeight) {
        this.editor.scrollTop = Math.max(0, Math.floor((lineTop - Math.max(44, viewHeight * 0.34)) / lineHeight) * lineHeight);
      }
      const charWidth = this.getCharWidth();
      const padLeft = parseFloat(getComputedStyle(this.editor).paddingLeft) || 18;
      const startCol = match.start - starts[line];
      const endCol = match.end - starts[line];
      const left = startCol * charWidth;
      const right = endCol * charWidth;
      const visibleLeft = this.editor.scrollLeft;
      const visibleRight = visibleLeft + this.editor.clientWidth - padLeft * 2;
      if (left < visibleLeft + charWidth * 2 || right > visibleRight - charWidth * 2) {
        this.editor.scrollLeft = Math.max(0, left - this.editor.clientWidth * 0.28);
      }
    }

    moveFind(delta) {
      const { find } = this.state;
      if (!find.matches.length) return;
      const total = find.matches.length;
      find.index = (find.index + delta + total) % total;
      this.findCount.textContent = `${find.index + 1}/${total}`;
      this.applyCurrentMatch(true);
      this.announce(this.findSummary());
    }

    toggleFindCase() {
      const { find } = this.state;
      window.clearTimeout(this.state.findAnnounceTimer);
      find.caseSensitive = !find.caseSensitive;
      this.findCase.setAttribute('aria-pressed', String(find.caseSensitive));
      find.index = 0;
      this.refreshFind({ selectCurrent: true, resetIndex: true });
      this.findInput.focus({ preventScroll: true });
      this.findInput.setSelectionRange(this.findInput.value.length, this.findInput.value.length);
      this.announce(`Match case ${find.caseSensitive ? 'on' : 'off'}. ${this.findSummary()}.`);
    }

    // ---------- Go to Symbol ----------
    openPalette(source) {
      const { palette } = this.state;
      if (palette.open) {
        this.paletteInput.focus({ preventScroll: true });
        this.paletteInput.select();
        return;
      }
      if (this.state.find.open) this.closeFindWithoutFocus();
      palette.open = true;
      palette.index = 0;
      palette.returnFocus = source || this.root.activeElement || this.editor;
      this.paletteInput.value = '';
      this.paletteInput.placeholder = `Jump to a symbol in ${this.sample.name}`;
      this.paletteEl.hidden = false;
      this.symbolBtn.setAttribute('aria-expanded', 'true');
      this.renderPaletteOptions();
      this.paletteInput.focus({ preventScroll: true });
      this.announce(`Go to symbol in ${this.sample.name}. ${this.countSymbolsLabel(this.editor.value)}. Type to filter.`);
    }

    closePalette({ restoreFocus = true } = {}) {
      const { palette } = this.state;
      if (!palette.open) return;
      palette.open = false;
      this.paletteEl.hidden = true;
      this.symbolBtn.setAttribute('aria-expanded', 'false');
      this.paletteInput.setAttribute('aria-activedescendant', '');
      this.symbolList.innerHTML = '';
      if (restoreFocus) {
        const target = palette.returnFocus;
        const canFocus = target && target.isConnected && this.root.contains(target) && typeof target.focus === 'function';
        (canFocus ? target : this.editor).focus({ preventScroll: true });
        this.announce('Symbol list closed.');
      }
      palette.returnFocus = null;
    }

    closeFindWithoutFocus() {
      const { find } = this.state;
      if (!find.open) return;
      window.clearTimeout(this.state.findAnnounceTimer);
      find.open = false;
      find.matches = [];
      find.index = -1;
      this.findBar.hidden = true;
      this.findBtn.setAttribute('aria-expanded', 'false');
      this.findPrev.disabled = true;
      this.findNext.disabled = true;
      this.findCount.textContent = '0/0';
      this.findCount.classList.remove('is-empty');
      this.refreshCursor();
    }

    renderPaletteOptions() {
      const { palette } = this.state;
      const query = this.paletteInput.value.trim().toLowerCase();
      const all = extractSymbols(this.editor.value);
      const filtered = query
        ? all.filter((symbol) => `${symbol.name} ${symbol.kindLabel}`.toLowerCase().includes(query))
        : all;
      palette.filtered = filtered;
      palette.index = filtered.length ? clamp(palette.index, 0, filtered.length - 1) : -1;

      if (!filtered.length) {
        this.symbolList.innerHTML = `<li class="symbol-empty" role="presentation">No symbols match “${escapeHtml(this.paletteInput.value.trim())}”</li>`;
        this.paletteInput.setAttribute('aria-activedescendant', '');
      } else {
        this.symbolList.innerHTML = filtered.map((symbol, index) => `
          <li class="symbol-option" id="sym-opt-${index}" role="option" data-index="${index}" aria-selected="${index === palette.index}">
            <span class="sym-glyph" aria-hidden="true">${symbol.glyph}</span>
            <span class="sym-main">
              <span class="sym-name">${escapeHtml(symbol.name)}</span>
              <span class="sym-kind">${escapeHtml(symbol.kindLabel)} · ${escapeHtml(this.sample.name)}</span>
            </span>
            <span class="sym-line">Ln ${symbol.line + 1}</span>
          </li>
        `).join('');
        this.paletteInput.setAttribute('aria-activedescendant', `sym-opt-${palette.index}`);
        const active = this.symbolList.querySelector('[aria-selected="true"]');
        if (active) {
          const top = active.offsetTop;
          const bottom = top + active.offsetHeight;
          if (top < this.symbolList.scrollTop) this.symbolList.scrollTop = top;
          else if (bottom > this.symbolList.scrollTop + this.symbolList.clientHeight) {
            this.symbolList.scrollTop = bottom - this.symbolList.clientHeight;
          }
        }
      }
      this.paletteCount.textContent = query ? `${filtered.length} of ${all.length}` : `${all.length} ${all.length === 1 ? 'symbol' : 'symbols'}`;
    }

    onPaletteKeydown(event) {
      const { palette } = this.state;
      const total = palette.filtered.length;
      if (event.key === 'ArrowDown' || event.key === 'ArrowUp') {
        event.preventDefault();
        if (!total) return;
        palette.index = (palette.index + (event.key === 'ArrowDown' ? 1 : -1) + total) % total;
        this.updatePaletteSelection();
      } else if (event.key === 'Enter') {
        event.preventDefault();
        if (total && palette.index >= 0) this.jumpToSymbol(palette.index);
      } else if (event.key === 'Escape') {
        event.preventDefault();
        this.closePalette({ restoreFocus: true });
      } else if (event.key === 'Tab') {
        event.preventDefault();
      }
    }

    updatePaletteSelection() {
      const { palette } = this.state;
      const options = this.symbolList.querySelectorAll('.symbol-option');
      options.forEach((option, index) => option.setAttribute('aria-selected', String(index === palette.index)));
      const active = options[palette.index];
      if (!active) return;
      this.paletteInput.setAttribute('aria-activedescendant', active.id);
      const top = active.offsetTop;
      const bottom = top + active.offsetHeight;
      if (top < this.symbolList.scrollTop) this.symbolList.scrollTop = top;
      else if (bottom > this.symbolList.scrollTop + this.symbolList.clientHeight) {
        this.symbolList.scrollTop = bottom - this.symbolList.clientHeight;
      }
    }

    jumpToSymbol(index) {
      const { palette } = this.state;
      const symbol = palette.filtered[index];
      if (!symbol) return;
      const starts = getLineStarts(this.editor.value);
      const start = starts[symbol.line] || 0;
      const position = clamp(start + symbol.col, 0, this.editor.value.length);
      this.editor.setSelectionRange(position, position);
      this.closePalette({ restoreFocus: false });
      this.editor.focus({ preventScroll: true });
      const lineHeight = parseFloat(getComputedStyle(this.editor).lineHeight) || 22;
      const targetTop = Math.max(0, Math.floor((symbol.line * lineHeight - Math.max(44, this.editor.clientHeight * 0.3)) / lineHeight) * lineHeight);
      this.editor.scrollTop = targetTop;
      this.editor.scrollLeft = Math.min(this.editor.scrollLeft, Math.max(0, symbol.col * this.getCharWidth() - this.editor.clientWidth * 0.5));
      this.refreshCursor();
      this.flashLine(symbol.line);
      this.syncScroll();
      this.announce(`Jumped to ${symbol.kindLabel} ${symbol.name} on line ${symbol.line + 1}.`);
    }

    // ---------- Reset ----------
    resetCurrent() {
      const sample = this.sample;
      this.state.docs[sample.id] = sample.code;
      this.editor.value = sample.code;
      this.state.views[sample.id] = { start: 0, end: 0, scrollTop: 0, scrollLeft: 0 };
      if (this.state.palette.open) this.closePalette({ restoreFocus: false });
      this.updateEditedUI();
      if (this.state.find.open) {
        this.state.find.index = 0;
        this.refreshFind({ selectCurrent: true, resetIndex: true });
        if (!this.state.find.matches.length) {
          this.editor.setSelectionRange(0, 0);
          this.editor.scrollTop = 0;
          this.editor.scrollLeft = 0;
          this.refreshCursor();
        }
      } else {
        this.editor.setSelectionRange(0, 0);
        this.editor.scrollTop = 0;
        this.editor.scrollLeft = 0;
        this.refreshCursor();
      }
      this.syncScroll();
      this.announce(`${sample.name} reset to its original ${this.editor.value.split('\n').length} lines.`);
    }
  }

  customElements.define('aorta-playground', AortaPlayground);
})();
