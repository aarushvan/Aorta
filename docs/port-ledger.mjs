#!/usr/bin/env node
// Recounts docs/port-ledger.json and checks it. No dependencies.
//   node docs/port-ledger.mjs                  print totals per state/category
//   node docs/port-ledger.mjs --check          also fail if stored totals or paths are wrong
//   node docs/port-ledger.mjs --check-md       also fail if docs/PORT-LEDGER.md is out of sync
//   node docs/port-ledger.mjs --upstream <dir> re-measure upstream rows (path to vscode 1.151.0)
//   node docs/port-ledger.mjs --write          rewrite totals in port-ledger.json
//   node docs/port-ledger.mjs --write-md       regenerate docs/PORT-LEDGER.md from port-ledger.json
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
const repo = path.resolve(here, '..');
const args = process.argv.slice(2);
const flag = (n) => args.includes(n);
const opt = (n) => { const i = args.indexOf(n); return i >= 0 ? args[i + 1] : null; };
const ledgerPath = path.join(here, 'port-ledger.json');
const mdPath = path.join(here, 'PORT-LEDGER.md');
const ledger = JSON.parse(fs.readFileSync(ledgerPath, 'utf8'));
const STATES = ['ported', 'alike', 'partial', 'missing', 'left_out'];
const STATE_LABELS = {
  ported: 'Ported, tests passing (`ported`)',
  alike: 'Behaves alike (untested vs upstream) (`alike`)',
  partial: 'Partial (`partial`)',
  missing: 'Missing (`missing`)',
  left_out: 'Left out (`left_out`)',
};
const problems = [];

const fmtInt = (n) => Number(n || 0).toLocaleString('en-US');
const escCell = (s) => String(s || '').replace(/\|/g, '\\|').replace(/\r?\n/g, ' ').trim();

function renderMarkdown(doc, totals) {
  const lines = [];
  const srcVer = doc.source?.version || '1.151.0';
  const srcPath = doc.source?.path || 'upstream/vscode';
  const srcLicense = doc.source?.license || 'MIT';
  const st = totals.by_state;
  const inScope = totals.rows - st.left_out.rows;
  const covered = st.ported.rows + st.alike.rows;
  const score = inScope > 0
    ? Math.round(100 * (st.ported.rows + st.alike.rows + 0.5 * st.partial.rows) / inScope)
    : 100;

  lines.push(`# Port ledger: VS Code ${srcVer} to Blood (Aorta)`);
  lines.push('');
  lines.push('<!-- Auto-generated from docs/port-ledger.json by `node docs/port-ledger.mjs --write-md`. Do not edit by hand. -->');
  lines.push('');
  lines.push(`> **Auto-generated from [port-ledger.json](port-ledger.json)** (\`node docs/port-ledger.mjs --write-md\`): **${st.ported.rows} ported, ${st.alike.rows} alike, ${st.partial.rows} partial, ${st.missing.rows} missing, ${st.left_out.rows} deliberately left out** (${totals.rows} rows total; ${covered}/${inScope} in-scope rows covered).`);
  lines.push('');
  const baseInfo = doc.base_commit && doc.base_commit !== '-' ? ` (base \`${doc.base_commit}\`)` : '';
  lines.push(`As of ${doc.as_of || 'unknown'}${baseInfo}. Machine-readable twin: [port-ledger.json](port-ledger.json). Recount and validate with \`node docs/port-ledger.mjs --check\` (add \`--check-md\` to verify this file is in sync, \`--write-md\` to regenerate it, \`--upstream <path-to-vscode>\` to re-measure upstream rows).`);
  lines.push('');
  lines.push(`Source: \`${srcPath}\` (tag ${srcVer}, ${srcLicense}). Read-only. No product code was changed for this ledger.`);
  lines.push('');

  lines.push('## How to read this');
  lines.push('');
  for (const s of STATES) {
    const desc = doc.states?.[s] || '';
    lines.push(`- **${s}** — ${desc}`);
  }
  lines.push('');

  lines.push('## Totals per state');
  lines.push('');
  lines.push('| State | Rows | Source LOC | Source bytes | Upstream test files |');
  lines.push('| --- | ---: | ---: | ---: | ---: |');
  for (const s of STATES) {
    const x = st[s];
    lines.push(`| ${STATE_LABELS[s]} | ${fmtInt(x.rows)} | ${fmtInt(x.loc)} | ${fmtInt(x.bytes)} | ${fmtInt(x.test_files)} |`);
  }
  lines.push(`| **Total** | **${fmtInt(totals.rows)}** | **${fmtInt(totals.source.loc)}** | **${fmtInt(totals.source.bytes)}** | **${fmtInt(totals.upstream_test_files)}** |`);
  lines.push('');
  lines.push(`Upstream test lines mapped to rows: ${fmtInt(totals.upstream_test_loc)}.`);
  lines.push('');

  lines.push('## Dashboard score');
  lines.push('');
  lines.push('The dashboard\'s overall percentage is calculated from this ledger, not from hand-set area scores: `round(100 * (ported + alike + 0.5 * partial) / (total - left_out))`.');
  lines.push('');
  lines.push(`With ${st.ported.rows} ported, ${st.alike.rows} alike, ${st.partial.rows} partial, ${st.missing.rows} missing and ${st.left_out.rows} left out: \`round(100 * (${st.ported.rows} + ${st.alike.rows} + 0.5 * ${st.partial.rows}) / (${totals.rows} - ${st.left_out.rows})) = ${score}%\`.`);
  lines.push('');

  lines.push('## Totals per category');
  lines.push('');
  lines.push('| Category | Rows | LOC | ported | alike | partial | missing | left out |');
  lines.push('| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |');
  for (const [cat, x] of Object.entries(totals.by_category)) {
    lines.push(`| ${cat} | ${fmtInt(x.rows)} | ${fmtInt(x.loc)} | ${x.states.ported} | ${x.states.alike} | ${x.states.partial} | ${x.states.missing} | ${x.states.left_out} |`);
  }
  lines.push('');

  const gaps = doc.parts
    .filter(p => p.state === 'missing' || p.state === 'partial')
    .sort((a, b) => b.size.loc - a.size.loc)
    .slice(0, 20);
  if (gaps.length > 0) {
    lines.push('## Biggest gaps by size (missing or partial rows, source LOC)');
    lines.push('');
    lines.push('| Part | State | LOC | Upstream test files | Note |');
    lines.push('| --- | --- | ---: | ---: | --- |');
    for (const p of gaps) {
      const noteText = escCell(p.notes || p.note || '');
      const shortNote = noteText.length > 160 ? noteText.slice(0, 157) + '...' : noteText;
      lines.push(`| \`${p.upstream}\` | ${p.state} | ${fmtInt(p.size.loc)} | ${fmtInt(p.upstream_tests.count)} | ${shortNote} |`);
    }
    lines.push('');
  }

  lines.push('## All parts by category');
  lines.push('');
  const partsByCat = new Map();
  for (const p of doc.parts) {
    if (!partsByCat.has(p.category)) partsByCat.set(p.category, []);
    partsByCat.get(p.category).push(p);
  }
  for (const [cat, list] of partsByCat.entries()) {
    lines.push(`### ${cat} (${list.length} rows)`);
    lines.push('');
    lines.push('| Upstream part | State | Size (LOC / files / KB) | Upstream tests | Aorta code in main | Note |');
    lines.push('| --- | --- | --- | --- | --- | --- |');
    for (const p of list) {
      const kb = Math.round((p.size.bytes || 0) / 1024);
      const sizeStr = `${fmtInt(p.size.loc)} / ${fmtInt(p.size.files)} / ${kb}`;
      const testsStr = p.upstream_tests.count > 0
        ? `${fmtInt(p.upstream_tests.count)} files, ${fmtInt(p.upstream_tests.loc)} loc`
        : '0';
      const codeItems = [];
      for (const f of p.aorta.paths || []) codeItems.push(`\`${f}\``);
      if ((p.aorta.tests || []).length > 0) {
        const t = p.aorta.tests.map(f => `\`${f}\``);
        codeItems.push(`tests: ${t[0]}`);
        for (let i = 1; i < t.length; i++) codeItems.push(t[i]);
      }
      const codeStr = codeItems.length > 0 ? codeItems.join('<br>') : '—';
      const noteStr = escCell(p.notes || p.note || '');
      lines.push(`| \`${p.upstream}\` | ${p.state} | ${sizeStr} | ${testsStr} | ${codeStr} | ${noteStr} |`);
    }
    lines.push('');
  }

  lines.push('## Upstream test file list per row');
  lines.push('');
  lines.push('Use `docs/port-ledger.json` for the exact paths (`parts[].upstream_tests.files`). The tables above list counts and the tests ported in main; rows marked `ported` have every upstream test in that folder ported and passing.');
  lines.push('');
  return lines.join('\n');
}

const byState = Object.fromEntries(STATES.map(s => [s, { rows: 0, loc: 0, bytes: 0, test_files: 0 }]));
const byCat = {};
let loc = 0, bytes = 0, testFiles = 0, testLoc = 0;
const seen = new Set();
for (const p of ledger.parts) {
  if (seen.has(p.id)) problems.push(`duplicate row id ${p.id}`);
  seen.add(p.id);
  if (!STATES.includes(p.state)) problems.push(`bad state ${p.id}: ${p.state}`);
  if (p.state === 'left_out' && !p.note) problems.push(`left_out without reason: ${p.id}`);
  const s = byState[p.state]; if (s) { s.rows++; s.loc += p.size.loc; s.bytes += p.size.bytes; s.test_files += p.upstream_tests.count; }
  const c = byCat[p.category] ||= { rows: 0, loc: 0, bytes: 0, test_files: 0, states: Object.fromEntries(STATES.map(x => [x, 0])) };
  c.rows++; c.loc += p.size.loc; c.bytes += p.size.bytes; c.test_files += p.upstream_tests.count; c.states[p.state]++;
  loc += p.size.loc; bytes += p.size.bytes; testFiles += p.upstream_tests.count; testLoc += p.upstream_tests.loc;
  for (const f of [...p.aorta.paths, ...p.aorta.tests]) if (!fs.existsSync(path.join(repo, f))) problems.push(`Aorta path missing for ${p.id}: ${f}`);
  if (p.aorta.paths.length === 0 && !['missing', 'left_out'].includes(p.state)) problems.push(`mapped row without code: ${p.id}`);
}
const recount = { rows: ledger.parts.length, source: { loc, bytes }, upstream_test_files: testFiles, upstream_test_loc: testLoc, by_state: byState, by_category: byCat };

if (flag('--check')) {
  const stored = ledger.totals;
  if (stored.rows !== recount.rows) problems.push(`rows: stored ${stored.rows}, recounted ${recount.rows}`);
  if (stored.source.loc !== loc || stored.source.bytes !== bytes) problems.push(`source totals differ: stored ${JSON.stringify(stored.source)} recounted ${JSON.stringify(recount.source)}`);
  if (stored.upstream_test_files !== testFiles) problems.push(`upstream test files: stored ${stored.upstream_test_files}, recounted ${testFiles}`);
  for (const s of STATES) for (const k of ['rows', 'loc', 'bytes', 'test_files'])
    if ((stored.by_state?.[s]?.[k] || 0) !== byState[s][k]) problems.push(`by_state.${s}.${k}: stored ${stored.by_state?.[s]?.[k]}, recounted ${byState[s][k]}`);
}

const upstream = opt('--upstream');
if (upstream) {
  const SKIP = new Set(['node_modules', '.git', 'out', 'dist', 'build', 'coverage']);
  const EXT = new Set(['.ts', '.tsx', '.js', '.mjs', '.cjs', '.css', '.scss', '.html', '.json']);
  const walk = (d, out = []) => { for (const e of fs.readdirSync(d, { withFileTypes: true })) { if (SKIP.has(e.name)) continue; const p = path.join(d, e.name); e.isDirectory() ? walk(p, out) : out.push(p); } return out; };
  for (const p of ledger.parts) {
    const dir = path.join(upstream, p.upstream);
    if (!fs.existsSync(dir)) { problems.push(`upstream folder missing: ${p.upstream}`); continue; }
    let files = 0, lines = 0, nb = 0, tcount = 0, tlines = 0;
    for (const f of walk(dir)) {
      const name = path.basename(f), isTest = /\.test\.(ts|tsx|js|mjs|cjs)$/.test(name);
      if (isTest) { tcount++; try { tlines += fs.readFileSync(f, 'utf8').split('\n').length; } catch {} continue; }
      files++; nb += fs.statSync(f).size;
      if (EXT.has(path.extname(name).toLowerCase())) { try { lines += fs.readFileSync(f, 'utf8').split('\n').length; } catch {} }
    }
    // Central tests live outside the folder, so only folder-internal counts are compared.
    const external = p.upstream_tests.files.some(f => !f.startsWith(p.upstream + '/'));
    if (!external && (files !== p.size.files || lines !== p.size.loc || nb !== p.size.bytes || tcount !== p.upstream_tests.count))
      problems.push(`size mismatch ${p.upstream}: stored ${p.size.files}/${p.size.loc}/${p.size.bytes} tests ${p.upstream_tests.count}, measured ${files}/${lines}/${nb} tests ${tcount}`);
  }
}

if (flag('--write')) {
  ledger.totals = recount;
  fs.writeFileSync(ledgerPath, JSON.stringify(ledger, null, 2) + '\n');
  console.log(`wrote totals to ${path.relative(repo, ledgerPath)}`);
}

if (flag('--write-md')) {
  const rendered = renderMarkdown(ledger, recount);
  fs.writeFileSync(mdPath, rendered, 'utf8');
  console.log(`wrote markdown to ${path.relative(repo, mdPath)}`);
}

if (flag('--check-md')) {
  const expected = renderMarkdown(ledger, recount);
  const actual = fs.existsSync(mdPath) ? fs.readFileSync(mdPath, 'utf8').replace(/\r\n/g, '\n') : '';
  if (actual !== expected) {
    problems.push(`${path.relative(repo, mdPath)} is out of sync with ${path.relative(repo, ledgerPath)} (run: node docs/port-ledger.mjs --write-md)`);
  }
}

console.log(`rows ${recount.rows}  source LOC ${loc.toLocaleString('en-US')}  bytes ${bytes.toLocaleString('en-US')}  upstream test files ${testFiles}  test LOC ${testLoc.toLocaleString('en-US')}`);
console.log('\nState                 Rows   Source LOC   Source bytes   Test files');
for (const s of STATES) { const x = byState[s]; console.log(`${s.padEnd(20)} ${String(x.rows).padStart(5)} ${x.loc.toLocaleString('en-US').padStart(12)} ${x.bytes.toLocaleString('en-US').padStart(14)} ${String(x.test_files).padStart(12)}`); }
console.log('\nCategory                         Rows   LOC        ported alike partial missing left_out');
for (const [c, x] of Object.entries(byCat)) console.log(`${c.padEnd(30)} ${String(x.rows).padStart(5)} ${x.loc.toLocaleString('en-US').padStart(10)} ${STATES.map(s => String(x.states[s]).padStart(6)).join(' ')}`);
if (problems.length) { console.log(`\n${problems.length} problem(s):`); for (const p of problems.slice(0, 40)) console.log(' - ' + p); process.exitCode = 1; }
else console.log('\nOK: totals, row ids, states, left-out reasons and checked Aorta paths are consistent.');
