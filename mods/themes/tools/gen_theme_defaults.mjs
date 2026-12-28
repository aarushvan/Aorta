// Generates mods/themes/vscode_defaults.blood and mods/themes/vscode_themes.blood from the
// VS Code 1.151.0 source tree (MIT License, Copyright (c) Microsoft Corporation).
//
//   node mods/themes/tools/gen_theme_defaults.mjs <path-to-upstream-vscode> [--check]
//
// Sources read (read only, never modified or committed):
//   src/vs/platform/theme/common/**/*.ts        every registerColor default (dark, light, hcDark, hcLight)
//   src/vs/workbench/common/theme.ts            workbench registerColor defaults
//   extensions/theme-defaults/themes/*.json     built-in default colour themes
//   extensions/theme-*/themes/*.json            other built-in colour themes
//
// The generated files carry the full default colour table and merged copies of the upstream
// themes (includes resolved) as JSON text, so the Blood runtime never reads upstream at run time.

import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
const outDir = path.resolve(here, '..');
const args = process.argv.slice(2);
const check = args.includes('--check');
const up = args.find(a => !a.startsWith('--'));
if (!up) {
  console.error('usage: node gen_theme_defaults.mjs <path-to-upstream-vscode> [--check]');
  process.exit(2);
}
const root = path.resolve(up);

// ---------------------------------------------------------------------------------------------
// 1. TypeScript extraction: registerColor calls, const aliases and colour expressions
// ---------------------------------------------------------------------------------------------

function stripComments(src) {
  let out = '';
  let i = 0;
  while (i < src.length) {
    const c = src[i], n = src[i + 1];
    if (c === '/' && n === '/') {
      while (i < src.length && src[i] !== '\n') i++;
      continue;
    }
    if (c === '/' && n === '*') {
      i += 2;
      while (i < src.length && !(src[i] === '*' && src[i + 1] === '/')) {
        if (src[i] === '\n') out += '\n';
        i++;
      }
      i += 2;
      continue;
    }
    if (c === '"' || c === "'" || c === '`') {
      const q = c;
      out += c; i++;
      while (i < src.length) {
        const ch = src[i];
        out += ch; i++;
        if (ch === '\\' && i < src.length) { out += src[i]; i++; continue; }
        if (ch === q) break;
      }
      continue;
    }
    out += c; i++;
  }
  return out;
}

function skipString(src, i) {
  const q = src[i];
  i++;
  while (i < src.length) {
    if (src[i] === '\\') { i += 2; continue; }
    if (src[i] === q) return i + 1;
    i++;
  }
  return i;
}

function matchBalanced(src, openIdx) {
  const open = src[openIdx];
  const close = open === '(' ? ')' : open === '{' ? '}' : ']';
  let depth = 0;
  let i = openIdx;
  while (i < src.length) {
    const c = src[i];
    if (c === '"' || c === "'" || c === '`') { i = skipString(src, i); continue; }
    if (c === '(' || c === '{' || c === '[') depth++;
    else if (c === ')' || c === '}' || c === ']') {
      depth--;
      if (depth === 0) {
        if (c !== close) throw new Error(`mismatched ${c} at ${i}`);
        return i;
      }
    }
    i++;
  }
  throw new Error('unbalanced');
}

function splitTopLevel(src, sep = ',') {
  const parts = [];
  let depth = 0, start = 0, i = 0;
  while (i < src.length) {
    const c = src[i];
    if (c === '"' || c === "'" || c === '`') { i = skipString(src, i); continue; }
    if (c === '(' || c === '{' || c === '[') depth++;
    else if (c === ')' || c === '}' || c === ']') depth--;
    else if (c === sep && depth === 0) {
      parts.push(src.slice(start, i));
      start = i + 1;
    }
    i++;
  }
  parts.push(src.slice(start));
  return parts.map(p => p.trim()).filter(p => p.length > 0);
}

// Parse a colour expression into a small AST.
function parseExpr(text) {
  const src = text.trim();
  let i = 0;
  function ws() { while (i < src.length && /\s/.test(src[i])) i++; }
  function ident() {
    ws();
    const m = /^[A-Za-z_$][\w$]*/.exec(src.slice(i));
    if (!m) return null;
    i += m[0].length;
    return m[0];
  }
  function str() {
    const q = src[i]; i++;
    let out = '';
    while (i < src.length) {
      const c = src[i];
      if (c === '\\') {
        const n = src[i + 1];
        i += 2;
        if (n === 'n') out += '\n';
        else if (n === 't') out += '\t';
        else if (n === 'r') out += '\r';
        else out += n;
        continue;
      }
      i++;
      if (c === q) break;
      out += c;
    }
    return out;
  }
  function num() {
    ws();
    const m = /^-?(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?/.exec(src.slice(i));
    if (!m) return null;
    i += m[0].length;
    return parseFloat(m[0]);
  }
  function expr() {
    ws();
    let left = postfix();
    ws();
    // Ternary: cond ? a : b (only comparisons are used for simple constants)
    if (src[i] === '?') {
      i++;
      const a = expr();
      ws();
      if (src[i] !== ':') throw new Error('expected :');
      i++;
      const b = expr();
      return { t: 'ternary', cond: left, a, b };
    }
    ws();
    if (src[i] === '+' || src[i] === '-' || src[i] === '*' || src[i] === '/') {
      const op = src[i]; i++;
      const b = expr();
      return { t: 'bin', op, a: left, b };
    }
    return left;
  }
  function args() {
    ws();
    if (src[i] !== '(') throw new Error('expected ( at ' + i + ': ' + src.slice(i, i + 30));
    const end = matchBalanced(src, i);
    const inner = src.slice(i + 1, end);
    i = end + 1;
    return splitTopLevel(inner).map(a => parseExpr(a));
  }
  function postfix() {
    ws();
    let node = primary();
    for (;;) {
      ws();
      if (src[i] === '.') {
        i++;
        const name = ident();
        if (name === null) throw new Error('expected property');
        node = { t: 'member', obj: node, prop: name };
        ws();
        if (src[i] === '(') {
          const a = args();
          node = { t: 'call', callee: node, args: a };
        }
      } else if (src[i] === '(' && node.t === 'ident') {
        const a = args();
        node = { t: 'call', callee: node, args: a };
      } else if (src[i] === '!' || src[i] === '=') {
        // comparison for ternary conditions
        let op = src[i]; i++;
        if (src[i] === '=') { op += '='; i++; }
        const b = postfix();
        node = { t: 'bin', op, a: node, b };
      } else if (src[i] === '<' || src[i] === '>') {
        let op = src[i]; i++;
        if (src[i] === '=') { op += '='; i++; }
        const b = postfix();
        node = { t: 'bin', op, a: node, b };
      } else break;
    }
    return node;
  }
  function primary() {
    ws();
    const c = src[i];
    if (c === undefined) throw new Error('unexpected end');
    if (c === '{') {
      const end = matchBalanced(src, i);
      const inner = src.slice(i + 1, end);
      i = end + 1;
      const fields = {};
      for (const part of splitTopLevel(inner)) {
        const colon = part.indexOf(':');
        if (colon < 0) throw new Error('bad object field ' + part);
        const k = part.slice(0, colon).trim().replace(/^['"]|['"]$/g, '');
        fields[k] = parseExpr(part.slice(colon + 1));
      }
      return { t: 'object', fields };
    }
    if (c === '(') {
      const end = matchBalanced(src, i);
      const inner = src.slice(i + 1, end);
      i = end + 1;
      return parseExpr(inner);
    }
    if (c === '"' || c === "'" || c === '`') return { t: 'str', v: str() };
    if (/[0-9]/.test(c) || c === '.' || (c === '-' && /[0-9.]/.test(src[i + 1] || ''))) return { t: 'num', v: num() };
    if (c === '!' || c === '-') { i++; return { t: 'unary', op: c, a: primary() }; }
    const name = ident();
    if (name === 'null') return { t: 'null' };
    if (name === 'true') return { t: 'bool', v: true };
    if (name === 'false') return { t: 'bool', v: false };
    if (name === 'new') {
      const cls = ident();
      const a = args();
      return { t: 'new', callee: cls, args: a };
    }
    if (name === null) throw new Error('unexpected char ' + c + ' in ' + src);
    return { t: 'ident', name };
  }
  const node = expr();
  ws();
  if (i < src.length) throw new Error('trailing text: ' + src.slice(i, i + 40));
  return node;
}

// Colour representation for the generator: { r, g, b, a } with r/g/b 0..255 and a 0..1 float.
const clamp01 = x => Math.min(1, Math.max(0, x));
const clamp255 = x => Math.min(255, Math.max(0, Math.round(x)));
function parseHex(hex) {
  let h = hex.trim();
  if (h[0] !== '#') return null;
  h = h.slice(1);
  let r, g, b, a = 1;
  if (h.length === 3) { r = parseInt(h[0] + h[0], 16); g = parseInt(h[1] + h[1], 16); b = parseInt(h[2] + h[2], 16); }
  else if (h.length === 4) { r = parseInt(h[0] + h[0], 16); g = parseInt(h[1] + h[1], 16); b = parseInt(h[2] + h[2], 16); a = parseInt(h[3] + h[3], 16) / 255; }
  else if (h.length === 6) { r = parseInt(h.slice(0, 2), 16); g = parseInt(h.slice(2, 4), 16); b = parseInt(h.slice(4, 6), 16); }
  else if (h.length === 8) { r = parseInt(h.slice(0, 2), 16); g = parseInt(h.slice(2, 4), 16); b = parseInt(h.slice(4, 6), 16); a = parseInt(h.slice(6, 8), 16) / 255; }
  else return null;
  if ([r, g, b].some(Number.isNaN)) return null;
  return { r, g, b, a };
}
const C = (r, g, b, a = 1) => ({ r, g, b, a });
function rgbToHsl(c) {
  const r = c.r / 255, g = c.g / 255, b = c.b / 255;
  const max = Math.max(r, g, b), min = Math.min(r, g, b);
  let h = 0, s = 0;
  const l = (min + max) / 2;
  const chroma = max - min;
  if (chroma > 0) {
    s = Math.min(l <= 0.5 ? chroma / (2 * l) : chroma / (2 - (2 * l)), 1);
    if (max === r) h = (g - b) / chroma + (g < b ? 6 : 0);
    else if (max === g) h = (b - r) / chroma + 2;
    else h = (r - g) / chroma + 4;
    h *= 60;
    h = Math.round(h);
  }
  return { h, s, l, a: c.a };
}
function hue2rgb(p, q, t) {
  if (t < 0) t += 1;
  if (t > 1) t -= 1;
  if (t < 1 / 6) return p + (q - p) * 6 * t;
  if (t < 1 / 2) return q;
  if (t < 2 / 3) return p + (q - p) * (2 / 3 - t) * 6;
  return p;
}
function hslToRgb(hsl) {
  const h = hsl.h / 360;
  const { s, l, a } = hsl;
  let r, g, b;
  if (s === 0) { r = g = b = l; }
  else {
    const q = l < 0.5 ? l * (1 + s) : l + s - l * s;
    const p = 2 * l - q;
    r = hue2rgb(p, q, h + 1 / 3);
    g = hue2rgb(p, q, h);
    b = hue2rgb(p, q, h - 1 / 3);
  }
  return C(clamp255(r * 255), clamp255(g * 255), clamp255(b * 255), clamp01(a));
}
function darken(c, f) { if (!c) return null; const h = rgbToHsl(c); return hslToRgb({ ...h, l: h.l - h.l * f }); }
function lighten(c, f) { if (!c) return null; const h = rgbToHsl(c); return hslToRgb({ ...h, l: h.l + h.l * f }); }
function transparent(c, f) { return c ? C(c.r, c.g, c.b, clamp01(c.a * f)) : null; }
function makeOpaque(c, bg) {
  if (!c) return null;
  if (!bg || c.a >= 1 || bg.a !== 1) return c;
  return C(clamp255(bg.r - c.a * (bg.r - c.r)), clamp255(bg.g - c.a * (bg.g - c.g)), clamp255(bg.b - c.a * (bg.b - c.b)), 1);
}
function mix(a, b, f = 0.5) {
  if (!a || !b) return a || b || null;
  const t = Math.min(Math.max(f, 0), 1);
  return C(clamp255(a.r + (b.r - a.r) * t), clamp255(a.g + (b.g - a.g) * t), clamp255(a.b + (b.b - a.b) * t), clamp01(a.a + (b.a - a.a) * t));
}
function lessProminent(from, bg, factor, transparency) {
  // Port of Color.lessProminent / colorUtils LessProminent: blend toward background, then alpha.
  if (!bg) return transparent(from, factor * transparency);
  const opacity = 1 - transparency;
  // VS Code: Color.fromHex? See src/vs/base/common/color.ts lessProminent
  // Implemented as: blend from toward bg by factor, with opacity.
  const mixed = mix(from, bg, factor);
  mixed.a = clamp01(from.a * opacity + bg.a * (1 - opacity));
  return mixed;
}

// Collect sources.
const platformDir = path.join(root, 'src/vs/platform/theme/common');
const tsFiles = [];
function walk(dir) {
  for (const ent of fs.readdirSync(dir, { withFileTypes: true })) {
    const p = path.join(dir, ent.name);
    if (ent.isDirectory()) walk(p);
    else if (ent.name.endsWith('.ts') && !ent.name.endsWith('.test.ts')) tsFiles.push(p);
  }
}
walk(platformDir);
tsFiles.push(path.join(root, 'src/vs/workbench/common/theme.ts'));
tsFiles.push(path.join(root, 'src/vs/editor/common/core/editorColorRegistry.ts'));
tsFiles.push(path.join(root, 'src/vs/editor/contrib/placeholderText/browser/placeholderText.contribution.ts'));

// Registry entries in source order; later duplicate registrations replace earlier ones.
const registry = new Map(); // id -> { id, expr, varName, file }
const varToId = new Map();  // exported const name -> id
const constExprs = new Map(); // const name -> expr text (non registerColor colour expressions)

for (const file of tsFiles) {
  const raw = fs.readFileSync(file, 'utf8');
  const src = stripComments(raw);
  // const NAME = registerColor('id', defaults, ...)
  const regRe = /(?:export\s+)?const\s+([A-Za-z_$][\w$]*)\s*(?::[^=]+)?=\s*registerColor\(/g;
  let m;
  while ((m = regRe.exec(src))) {
    const open = src.indexOf('(', m.index + m[0].length - 1);
    const end = matchBalanced(src, open);
    const inner = src.slice(open + 1, end);
    const parts = splitTopLevel(inner);
    const idStr = parts[0];
    if (!/^['"]/.test(idStr)) { console.error('non-literal registerColor id in', file, idStr.slice(0, 40)); continue; }
    const id = idStr.slice(1, -1);
    const defaults = parts[1];
    registry.set(id, { id, expr: defaults, varName: m[1], file });
    varToId.set(m[1], id);
  }
  // Other registerColor('id', ...) calls (not assigned to a const) e.g. inside functions.
  const anyRe = /(?<![\w$.])registerColor\(/g;
  while ((m = anyRe.exec(src))) {
    // Skip if this call is the one already captured after '=' registerColor(
    const before = src.slice(Math.max(0, m.index - 30), m.index);
    if (/=\s*$/.test(before)) continue;
    const open = m.index + m[0].length - 1;
    const end = matchBalanced(src, open);
    const inner = src.slice(open + 1, end);
    const parts = splitTopLevel(inner);
    const idStr = parts[0];
    if (!/^['"]/.test(idStr)) { continue; }
    const id = idStr.slice(1, -1);
    if (!registry.has(id)) registry.set(id, { id, expr: parts[1], varName: null, file });
  }
  // Simple const aliases of colour expressions: const foo = transparent(...); const foo = '#...' etc.
  // Scan line-wise for const declarations not followed by registerColor.
  const clean = src.replace(/registerColor\(/g, 'registerColor('); // no-op
  const lines = clean.split(/\r?\n/);
  for (let li = 0; li < lines.length; li++) {
    const cm = /^\s*(?:export\s+)?const\s+([A-Za-z_$][\w$]*)\s*(?::[^=]+)?=\s*(.*)$/.exec(lines[li]);
    if (!cm) continue;
    const name = cm[1];
    if (varToId.has(name)) continue;
    if (constExprs.has(name)) continue;
    let expr = cm[2].trim();
    // accumulate until balanced / semicolon at depth 0
    let li2 = li;
    const complete = (s) => {
      let depth = 0, j = 0;
      while (j < s.length) {
        const c = s[j];
        if (c === '"' || c === "'" || c === '`') { j = skipString(s, j); continue; }
        if (c === '(' || c === '{' || c === '[') depth++;
        else if (c === ')' || c === '}' || c === ']') depth--;
        else if (c === ';' && depth === 0) return true;
        j++;
      }
      return false;
    };
    while (!complete(expr) && li2 + 1 < lines.length) { li2++; expr += ' ' + lines[li2].trim(); }
    expr = expr.replace(/;\s*$/, '').trim();
    if (expr.startsWith('registerColor') || expr.length === 0) continue;
    // Only keep expressions that plausibly are colour values.
    if (/^(transparent|darken|lighten|opaque|oneOf|lessProminent|ifDefinedThenElse|mix|withOpacity|themeColor|Color\.|['"#]|new\s+Color|-?[0-9.]|[A-Za-z_$][\w$]*(?:\s*\.|$))/.test(expr)) {
      constExprs.set(name, expr);
    }
  }
}

// Evaluate AST per kind.
const kinds = ['dark', 'light', 'hcDark', 'hcLight'];
const resolvedCache = new Map(); // id|kind -> Color | null
const visiting = new Set();

function evalAst(ast, kind) {
  switch (ast.t) {
    case 'null': return null;
    case 'num': return ast.v;
    case 'bool': return ast.v;
    case 'str': {
      if (ast.v.startsWith('#')) {
        const c = parseHex(ast.v);
        if (!c) throw new Error('bad hex ' + ast.v);
        return c;
      }
      // string colour identifier
      return resolveId(ast.v, kind);
    }
    case 'object': {
      const fields = ast.fields;
      if (fields.op !== undefined) {
        // ColorTransform object literal: { op: ColorTransformType.X, ... }
        let op = fields.op;
        if (op.t === 'member' && op.prop) op = op.prop;
        const ev = n => (n === undefined ? null : evalAst(n, kind));
        switch (op) {
          case 'Mix': return mix(ev(fields.color), ev(fields.with), ev(fields.ratio) ?? 0.5);
          case 'Darken': return darken(ev(fields.value), ev(fields.factor));
          case 'Lighten': return lighten(ev(fields.value), ev(fields.factor));
          case 'Transparent': return transparent(ev(fields.value), ev(fields.factor));
          case 'Opacity': { const v = ev(fields.value); return v ? C(v.r, v.g, v.b, clamp01(ev(fields.opacity))) : null; }
          case 'Opaque': return makeOpaque(ev(fields.value), ev(fields.background));
          case 'OneOf': { const arr = fields.values?.items ?? []; for (const it of arr) { const v = ev(it); if (v) return v; } return null; }
          case 'LessProminent': return lessProminent(ev(fields.value), ev(fields.background), ev(fields.factor), ev(fields.transparency));
          case 'IfDefinedThenElse': {
            const key = fields.if?.t === 'str' ? fields.if.v : fields.if?.t === 'ident' ? fields.if.name : null;
            const rid = key && varToId.has(key) ? varToId.get(key) : key;
            const defined = rid && (registry.has(rid) ? resolveId(rid, kind) !== null : false);
            return ev(defined ? fields.then : fields.else);
          }
          case 'ThemeColor': return ev(fields.color);
          default: return null;
        }
      }
      const pick = kind === 'hcDark' ? (fields.hcDark ?? fields.dark) : kind === 'hcLight' ? (fields.hcLight ?? fields.light) : fields[kind];
      if (pick === undefined) return null;
      return evalAst(pick, kind);
    }
    case 'ident': {
      const name = ast.name;
      if (varToId.has(name)) return resolveId(varToId.get(name), kind);
      if (constExprs.has(name)) return evalConst(name, kind);
      if (name === 'undefined') return null;
      throw new Error('unknown identifier ' + name);
    }
    case 'unary': {
      const v = evalAst(ast.a, kind);
      if (ast.op === '!') return !v;
      if (ast.op === '-') return -v;
      throw new Error('bad unary');
    }
    case 'bin': {
      const a = evalAst(ast.a, kind);
      if (ast.op === '&&') return a ? evalAst(ast.b, kind) : a;
      if (ast.op === '||') return a ? a : evalAst(ast.b, kind);
      const b = evalAst(ast.b, kind);
      switch (ast.op) {
        case '+': return a + b; case '-': return a - b; case '*': return a * b; case '/': return a / b;
        case '===': case '==': return a === b; case '!==': case '!=': return a !== b;
        case '<': return a < b; case '<=': return a <= b; case '>': return a > b; case '>=': return a >= b;
        default: throw new Error('bad bin op ' + ast.op);
      }
    }
    case 'ternary': {
      const c = evalAst(ast.cond, kind);
      return c ? evalAst(ast.a, kind) : evalAst(ast.b, kind);
    }
    case 'member': {
      if (ast.obj.t === 'ident' && ast.obj.name === 'Color') {
        if (ast.prop === 'white') return C(255, 255, 255, 1);
        if (ast.prop === 'black') return C(0, 0, 0, 1);
        if (ast.prop === 'transparent') return C(0, 0, 0, 0);
        if (ast.prop === 'red') return C(255, 0, 0, 1);
        if (ast.prop === 'blue') return C(0, 0, 255, 1);
        if (ast.prop === 'green') return C(0, 255, 0, 1);
        if (ast.prop === 'cyan') return C(0, 255, 255, 1);
        if (ast.prop === 'lightgrey') return C(211, 211, 211, 1);
      }
      throw new Error('unsupported member ' + ast.prop);
    }
    case 'new': {
      // new Color(new RGBA(r, g, b, a)) or new Color(new HSLA(...))
      if (ast.callee === 'Color' && ast.args.length === 1 && ast.args[0].t === 'new' && ast.args[0].callee === 'RGBA') {
        const a = ast.args[0].args.map(x => evalAst(x, kind));
        return C(clamp255(a[0]), clamp255(a[1]), clamp255(a[2]), clamp01(a[3] ?? 1));
      }
      throw new Error('unsupported new ' + ast.callee);
    }
    case 'call': {
      const callee = ast.callee;
      if (callee.t === 'ident') {
        const name = callee.name;
        const vals = ast.args.map(x => evalAst(x, kind));
        switch (name) {
          case 'transparent': return transparent(vals[0], vals[1]);
          case 'withOpacity': return vals[0] ? C(vals[0].r, vals[0].g, vals[0].b, clamp01(vals[1])) : null;
          case 'darken': return vals[0] ? darken(vals[0], vals[1]) : null;
          case 'lighten': return vals[0] ? lighten(vals[0], vals[1]) : null;
          case 'opaque': return vals[0] ? makeOpaque(vals[0], vals[1]) : null;
          case 'mix': return (vals[0] || C(0, 0, 0, 0)) && mix(vals[0] || C(0, 0, 0, 0), vals[1] || C(0, 0, 0, 0), vals[2] ?? 0.5);
          case 'oneOf': for (const v of vals) if (v) return v; return null;
          case 'ifDefinedThenElse': {
            const key = ast.args[0].t === 'str' ? ast.args[0].v : ast.args[0].t === 'ident' ? ast.args[0].name : null;
            const rid = key && varToId.has(key) ? varToId.get(key) : key;
            const defined = rid && (registry.has(rid) ? resolveId(rid, kind) !== null : false);
            return evalAst(defined ? ast.args[1] : ast.args[2], kind);
          }
          case 'lessProminent': return vals[0] ? lessProminent(vals[0], vals[1], vals[2], vals[3]) : null;
          case 'themeColor': throw new Error('themeColor needs theme context');
          default: throw new Error('unknown call ' + name);
        }
      }
      if (callee.t === 'member') {
        // Color.fromHex(...).transparent(...) etc.
        if (callee.obj.t === 'ident' && callee.obj.name === 'Color' && callee.prop === 'fromHex') {
          const hex = ast.args[0];
          if (hex.t === 'str') {
            const c = parseHex(hex.v);
            if (!c) throw new Error('bad hex ' + hex.v);
            return c;
          }
        }
        if (callee.obj.t === 'ident' && callee.obj.name === 'Color' && callee.prop === 'fromRgba') {
          const a = ast.args.map(x => evalAst(x, kind));
          return C(a[0], a[1], a[2], a[3] ?? 1);
        }
        const obj = evalAst(callee.obj, kind);
        const vals = ast.args.map(x => evalAst(x, kind));
        if (!obj) return null;
        switch (callee.prop) {
          case 'transparent': return transparent(obj, vals[0]);
          case 'darken': return darken(obj, vals[0]);
          case 'lighten': return lighten(obj, vals[0]);
          case 'mix': return mix(obj, vals[0], vals[1] ?? 0.5);
          case 'makeOpaque': return makeOpaque(obj, vals[0]);
          default: throw new Error('unknown color method ' + callee.prop);
        }
      }
      throw new Error('unsupported call');
    }
    default: throw new Error('bad ast ' + ast.t);
  }
}

function evalConst(name, kind) {
  return evalAst(parseExpr(constExprs.get(name)), kind);
}

function resolveId(id, kind, stack = []) {
  const key = id + '|' + kind;
  if (resolvedCache.has(key)) return resolvedCache.get(key);
  if (visiting.has(key)) return null; // cyclic default: VS Code resolves to undefined
  const entry = registry.get(id);
  if (!entry) return null;
  visiting.add(key);
  let val = null;
  try {
    const ast = parseExpr(entry.expr);
    val = evalAst(ast, kind);
    if (val && typeof val === 'object' && 'r' in val) {
      // normalise
      val = C(clamp255(val.r), clamp255(val.g), clamp255(val.b), clamp01(val.a));
    } else if (val !== null && val !== undefined) {
      val = null;
    }
  } catch (e) {
    val = null;
    unresolved.push({ id, kind, expr: entry.expr.slice(0, 80), err: e.message });
  }
  visiting.delete(key);
  resolvedCache.set(key, val ?? null);
  return val ?? null;
}

const unresolved = [];
const allIds = [...registry.keys()];
for (const id of allIds) for (const k of kinds) resolveId(id, k);

// `ifDefinedThenElse` defaults need theme context: resolve them for a theme.
function evaluateWithTheme(entry, kind, themeColors) {
  // themeColors: Map id -> Color (already defined by theme)
  const defines = id => themeColors.has(id);
  function ev(ast) {
    switch (ast.t) {
      case 'ident': {
        const name = ast.name;
        if (varToId.has(name)) return resolveWithTheme(varToId.get(name), kind, themeColors);
        if (constExprs.has(name)) return ev(parseExpr(constExprs.get(name)));
        return null;
      }
      case 'object': {
        const f = ast.fields;
        const pick = kind === 'hcDark' ? (f.hcDark ?? f.dark) : kind === 'hcLight' ? (f.hcLight ?? f.light) : f[kind];
        return pick === undefined ? null : ev(pick);
      }
      case 'call': {
        if (ast.callee.t === 'ident' && ast.callee.name === 'ifDefinedThenElse') {
          const key = ast.args[0].t === 'str' ? ast.args[0].v : ast.args[0].t === 'ident' ? ast.args[0].name : null;
          return ev(defines(key) ? ast.args[1] : ast.args[2]);
        }
        if (ast.callee.t === 'ident' && ast.callee.name === 'oneOf') {
          for (const a of ast.args) { const v = ev(a); if (v) return v; }
          return null;
        }
        // fall back to plain evaluation for literal-only calls
        try { return evalAst(ast, kind); } catch { return null; }
      }
      default:
        try { return evalAst(ast, kind); } catch { return null; }
    }
  }
  return ev;
}

function resolveWithTheme(id, kind, themeColors, stack = new Set()) {
  if (themeColors.has(id)) return themeColors.get(id);
  if (stack.has(id)) return null;
  const entry = registry.get(id);
  if (!entry) return null;
  stack.add(id);
  let val = null;
  try {
    val = evaluateWithTheme(entry, kind, themeColors)(parseExpr(entry.expr));
    if (val && typeof val === 'object' && 'r' in val) val = C(clamp255(val.r), clamp255(val.g), clamp255(val.b), clamp01(val.a));
    else val = null;
  } catch { val = null; }
  stack.delete(id);
  return val ?? null;
}

// ---------------------------------------------------------------------------------------------
// 2. Theme JSON: JSONC parse, include merge, colour overlay
// ---------------------------------------------------------------------------------------------

function stripJsonc(text) {
  let out = '';
  let i = 0;
  while (i < text.length) {
    const c = text[i], n = text[i + 1];
    if (c === '"') {
      out += c; i++;
      while (i < text.length) {
        const ch = text[i]; out += ch; i++;
        if (ch === '\\' && i < text.length) { out += text[i]; i++; continue; }
        if (ch === '"') break;
      }
      continue;
    }
    if (c === '/' && n === '/') { while (i < text.length && text[i] !== '\n') i++; continue; }
    if (c === '/' && n === '*') { i += 2; while (i < text.length && !(text[i] === '*' && text[i + 1] === '/')) i++; i += 2; continue; }
    out += c; i++;
  }
  // remove trailing commas
  return out.replace(/,(\s*[}\]])/g, '$1');
}

function loadThemeFile(file, stack = []) {
  const full = path.resolve(file);
  if (stack.includes(full)) throw new Error('include cycle at ' + full);
  const text = fs.readFileSync(full, 'utf8');
  const json = JSON.parse(stripJsonc(text));
  let base = { colors: {}, tokenColors: [], name: '', type: '', semanticHighlighting: undefined };
  if (typeof json.include === 'string' && json.include.trim()) {
    const inc = path.resolve(path.dirname(full), json.include.trim());
    base = loadThemeFile(inc, [...stack, full]);
  }
  const colors = { ...base.colors, ...(json.colors && typeof json.colors === 'object' ? json.colors : {}) };
  let tokenColors = [...base.tokenColors];
  if (Array.isArray(json.tokenColors)) tokenColors = tokenColors.concat(json.tokenColors);
  const name = json.name && String(json.name).length ? String(json.name) : base.name;
  const type = json.type && String(json.type).length ? String(json.type) : (json.uiTheme && String(json.uiTheme).length ? String(json.uiTheme) : base.type);
  const semanticHighlighting = typeof json.semanticHighlighting === 'boolean' ? json.semanticHighlighting : base.semanticHighlighting;
  return { name, type, colors, tokenColors, source: full, semanticTokenColors: json.semanticTokenColors ?? base.semanticTokenColors ?? null, semanticHighlighting };
}

// Real built-in themes to embed. id, extension folder / theme relative path, display name.
const embedded = [
  { id: 'dark_2026', name: 'Dark 2026', kind: 'Dark', file: 'theme-defaults/themes/2026-dark.json' },
  { id: 'light_2026', name: 'Light 2026', kind: 'Light', file: 'theme-defaults/themes/2026-light.json' },
  { id: 'dark_modern', name: 'Dark Modern', kind: 'Dark', file: 'theme-defaults/themes/dark_modern.json' },
  { id: 'light_modern', name: 'Light Modern', kind: 'Light', file: 'theme-defaults/themes/light_modern.json' },
  { id: 'dark_plus', name: 'Dark+', kind: 'Dark', file: 'theme-defaults/themes/dark_plus.json' },
  { id: 'light_plus', name: 'Light+', kind: 'Light', file: 'theme-defaults/themes/light_plus.json' },
  { id: 'dark_vs', name: 'Visual Studio Dark', kind: 'Dark', file: 'theme-defaults/themes/dark_vs.json' },
  { id: 'light_vs', name: 'Visual Studio Light', kind: 'Light', file: 'theme-defaults/themes/light_vs.json' },
  { id: 'hc_black', name: 'Dark High Contrast', kind: 'HighContrastDark', file: 'theme-defaults/themes/hc_black.json' },
  { id: 'hc_light', name: 'Light High Contrast', kind: 'HighContrastLight', file: 'theme-defaults/themes/hc_light.json' },
  { id: 'monokai', name: 'Monokai', kind: 'Dark', file: 'theme-monokai/themes/monokai-color-theme.json' },
  { id: 'monokai_dimmed', name: 'Monokai Dimmed', kind: 'Dark', file: 'theme-monokai-dimmed/themes/dimmed-monokai-color-theme.json' },
  { id: 'solarized_dark', name: 'Solarized Dark', kind: 'Dark', file: 'theme-solarized-dark/themes/solarized-dark-color-theme.json' },
  { id: 'solarized_light', name: 'Solarized Light', kind: 'Light', file: 'theme-solarized-light/themes/solarized-light-color-theme.json' },
  { id: 'abyss', name: 'Abyss', kind: 'Dark', file: 'theme-abyss/themes/abyss-color-theme.json' },
  { id: 'kimbie_dark', name: 'Kimbie Dark', kind: 'Dark', file: 'theme-kimbie-dark/themes/kimbie-dark-color-theme.json' },
  { id: 'quiet_light', name: 'Quiet Light', kind: 'Light', file: 'theme-quietlight/themes/quietlight-color-theme.json' },
  { id: 'red', name: 'Red', kind: 'Dark', file: 'theme-red/themes/Red-color-theme.json' },
  { id: 'tomorrow_night_blue', name: 'Tomorrow Night Blue', kind: 'Dark', file: 'theme-tomorrow-night-blue/themes/tomorrow-night-blue-color-theme.json' },
];
const typeForKind = { Dark: 'dark', Light: 'light', HighContrastDark: 'hc-black', HighContrastLight: 'hc-light' };

const mergedThemes = [];
for (const t of embedded) {
  const loaded = loadThemeFile(path.join(root, 'extensions', t.file));
  // Valid colour values only (#hex strings), as VS Code's theme parser does.
  const colors = {};
  for (const [k, v] of Object.entries(loaded.colors)) {
    if (typeof v === 'string' && parseHex(v)) colors[k] = v;
  }
  const merged = {
    name: loaded.name || t.name,
    type: loaded.type || typeForKind[t.kind],
    colors,
    tokenColors: loaded.tokenColors,
  };
  if (loaded.semanticTokenColors) merged.semanticTokenColors = loaded.semanticTokenColors;
  if (typeof loaded.semanticHighlighting === 'boolean') merged.semanticHighlighting = loaded.semanticHighlighting;
  mergedThemes.push({ ...t, merged, loaded });
}

// Proof that the two 2026 defaults are embedded with their include chains resolved:
// 2026-dark.json includes dark_modern.json -> dark_plus.json -> dark_vs.json, and
// 2026-light.json includes light_modern.json -> light_plus.json -> light_vs.json.
// tab.selectedBackground exists only in dark_vs/light_vs, debugToolBar.background only in
// dark_modern, editorGroup.border only in dark_modern/light_modern.
function requireEmbeddedColor(id, key, expected) {
  const t = mergedThemes.find(x => x.id === id);
  const got = t ? t.merged.colors[key] : undefined;
  if (typeof got !== 'string' || got.toLowerCase() !== expected.toLowerCase()) {
    throw new Error(`embedded theme ${id} must resolve ${key} to ${expected} through its includes (got ${got})`);
  }
}
requireEmbeddedColor('dark_2026', 'tab.selectedBackground', '#37373D');
requireEmbeddedColor('dark_2026', 'debugToolBar.background', '#181818');
requireEmbeddedColor('dark_2026', 'editorGroup.border', '#FFFFFF17');
requireEmbeddedColor('light_2026', 'tab.selectedBackground', '#E4E6F1');
requireEmbeddedColor('light_2026', 'editorGroup.border', '#E5E5E5');

// Resolve a theme's effective colour for an id: explicit theme colour, else default of its kind.
function themeKindOf(t) {
  const ty = (t.merged.type || '').toLowerCase();
  if (ty === 'light' || ty === 'vs' || ty === 'hc-light' || ty === 'hclight') return 'Light';
  if (ty === 'hc-black' || ty === 'hc' || ty === 'hcdark' || ty === 'dark' || ty === 'vs-dark') return ty.includes('hc') ? 'HighContrastDark' : 'Dark';
  return t.kind;
}
function kindKey(k) { return k === 'HighContrastDark' ? 'hcDark' : k === 'HighContrastLight' ? 'hcLight' : k === 'Light' ? 'light' : 'dark'; }

function resolveThemeColor(theme, id) {
  const c = theme.merged.colors[id];
  if (typeof c === 'string') { const p = parseHex(c); if (p) return p; }
  return null;
}

// Default expression ASTs cached per id.
const astCache = new Map();
function defaultAst(id) {
  if (!astCache.has(id)) astCache.set(id, parseExpr(registry.get(id).expr));
  return astCache.get(id);
}
function resolveDefaultInTheme(theme, id, kind, stack = new Set()) {
  if (theme.merged.colors[id] !== undefined) { const p = parseHex(theme.merged.colors[id]); if (p) return p; }
  if (stack.has(id)) return null;
  const entry = registry.get(id);
  if (!entry) return null;
  stack.add(id);
  let val = null;
  try {
    val = evalAstInTheme(defaultAst(id), theme, kind, stack);
    if (val && typeof val === 'object' && 'r' in val) val = C(clamp255(val.r), clamp255(val.g), clamp255(val.b), clamp01(val.a)); else val = null;
  } catch { val = null; }
  stack.delete(id);
  return val ?? null;
}
function evalAstInTheme(ast, theme, kind, stack) {
  switch (ast.t) {
    case 'null': return null;
    case 'num': case 'bool': return ast.v;
    case 'str': return ast.v.startsWith('#') ? parseHex(ast.v) : resolveDefaultInTheme(theme, ast.v, kind, stack);
    case 'object': {
      const f = ast.fields;
      if (f.op !== undefined) {
        let op = f.op;
        if (op.t === 'member' && op.prop) op = op.prop;
        const ev = n => (n === undefined ? null : evalAstInTheme(n, theme, kind, stack));
        switch (op) {
          case 'Mix': return mix(ev(f.color), ev(f.with), ev(f.ratio) ?? 0.5);
          case 'Darken': return darken(ev(f.value), ev(f.factor));
          case 'Lighten': return lighten(ev(f.value), ev(f.factor));
          case 'Transparent': return transparent(ev(f.value), ev(f.factor));
          case 'Opacity': { const v = ev(f.value); return v ? C(v.r, v.g, v.b, clamp01(ev(f.opacity))) : null; }
          case 'Opaque': return makeOpaque(ev(f.value), ev(f.background));
          case 'OneOf': { const arr = f.values?.items ?? []; for (const it of arr) { const v = ev(it); if (v) return v; } return null; }
          case 'LessProminent': return lessProminent(ev(f.value), ev(f.background), ev(f.factor), ev(f.transparency));
          case 'IfDefinedThenElse': {
            const key = f.if?.t === 'str' ? f.if.v : f.if?.t === 'ident' ? f.if.name : null;
            const rid = key && varToId.has(key) ? varToId.get(key) : key;
            const defined = rid && (theme.merged.colors[rid] !== undefined || resolveDefaultInTheme(theme, rid, kind, new Set(stack)) !== null);
            return ev(defined ? f.then : f.else);
          }
          case 'ThemeColor': return ev(f.color);
          default: return null;
        }
      }
      const pick = kind === 'hcDark' ? (f.hcDark ?? f.dark) : kind === 'hcLight' ? (f.hcLight ?? f.light) : f[kind];
      return pick === undefined ? null : evalAstInTheme(pick, theme, kind, stack);
    }
    case 'ident': {
      const name = ast.name;
      if (varToId.has(name)) return resolveDefaultInTheme(theme, varToId.get(name), kind, stack);
      if (constExprs.has(name)) return evalAstInTheme(parseExpr(constExprs.get(name)), theme, kind, stack);
      if (name === 'undefined') return null;
      throw new Error('unknown ident ' + name);
    }
    case 'ternary': return evalAstInTheme(ast.cond, theme, kind, stack) ? evalAstInTheme(ast.a, theme, kind, stack) : evalAstInTheme(ast.b, theme, kind, stack);
    case 'unary': { const v = evalAstInTheme(ast.a, theme, kind, stack); return ast.op === '!' ? !v : -v; }
    case 'bin': {
      const a = evalAstInTheme(ast.a, theme, kind, stack);
      if (ast.op === '&&') return a ? evalAstInTheme(ast.b, theme, kind, stack) : a;
      if (ast.op === '||') return a ? a : evalAstInTheme(ast.b, theme, kind, stack);
      const b = evalAstInTheme(ast.b, theme, kind, stack);
      switch (ast.op) { case '+': return a + b; case '-': return a - b; case '*': return a * b; case '/': return a / b; case '===': case '==': return a === b; case '!==': case '!=': return a !== b; case '<': return a < b; case '<=': return a <= b; case '>': return a > b; case '>=': return a >= b; }
      throw new Error('bin ' + ast.op);
    }
    case 'member': {
      if (ast.obj.t === 'ident' && ast.obj.name === 'Color') {
        if (ast.prop === 'white') return C(255, 255, 255, 1);
        if (ast.prop === 'black') return C(0, 0, 0, 1);
        if (ast.prop === 'transparent') return C(0, 0, 0, 0);
        if (ast.prop === 'red') return C(255, 0, 0, 1);
        if (ast.prop === 'blue') return C(0, 0, 255, 1);
        if (ast.prop === 'green') return C(0, 255, 0, 1);
        if (ast.prop === 'cyan') return C(0, 255, 255, 1);
        if (ast.prop === 'lightgrey') return C(211, 211, 211, 1);
      }
      throw new Error('member');
    }
    case 'new': {
      if (ast.callee === 'Color' && ast.args.length === 1 && ast.args[0].t === 'new' && ast.args[0].callee === 'RGBA') {
        const a = ast.args[0].args.map(x => evalAstInTheme(x, theme, kind, stack));
        return C(clamp255(a[0]), clamp255(a[1]), clamp255(a[2]), clamp01(a[3] ?? 1));
      }
      throw new Error('new');
    }
    case 'call': {
      const callee = ast.callee;
      if (callee.t === 'ident' && callee.name === 'ifDefinedThenElse') {
        const key = ast.args[0].t === 'str' ? ast.args[0].v : ast.args[0].t === 'ident' ? ast.args[0].name : null;
        const rid = key && varToId.has(key) ? varToId.get(key) : key;
        const defined = rid && (theme.merged.colors[rid] !== undefined || resolveDefaultInTheme(theme, rid, kind, new Set(stack)) !== null);
        return evalAstInTheme(defined ? ast.args[1] : ast.args[2], theme, kind, stack);
      }
      if (callee.t === 'ident' && callee.name === 'oneOf') {
        for (const a of ast.args) { const v = evalAstInTheme(a, theme, kind, stack); if (v) return v; }
        return null;
      }
      if (callee.t === 'ident' && callee.name === 'themeColor') {
        const key = ast.args[0].t === 'str' ? ast.args[0].v : ast.args[0].t === 'ident' ? ast.args[0].name : null;
        if (key && theme.merged.colors[key] !== undefined) return parseHex(theme.merged.colors[key]);
        return resolveDefaultInTheme(theme, key, kind, new Set(stack));
      }
      if (callee.t === 'member') {
        if (callee.obj.t === 'ident' && callee.obj.name === 'Color' && callee.prop === 'fromHex') {
          const hex = ast.args[0];
          if (hex.t === 'str') return parseHex(hex.v);
        }
        const obj = evalAstInTheme(callee.obj, theme, kind, stack);
        const vals = ast.args.map(x => evalAstInTheme(x, theme, kind, stack));
        if (!obj) return null;
        switch (callee.prop) {
          case 'transparent': return transparent(obj, vals[0]);
          case 'darken': return darken(obj, vals[0]);
          case 'lighten': return lighten(obj, vals[0]);
          case 'mix': return mix(obj, vals[0], vals[1] ?? 0.5);
          case 'makeOpaque': return makeOpaque(obj, vals[0]);
        }
        throw new Error('method ' + callee.prop);
      }
      if (callee.t === 'ident') {
        const vals = ast.args.map(x => evalAstInTheme(x, theme, kind, stack));
        switch (callee.name) {
          case 'transparent': return transparent(vals[0], vals[1]);
          case 'withOpacity': return vals[0] ? C(vals[0].r, vals[0].g, vals[0].b, clamp01(vals[1])) : null;
          case 'darken': return vals[0] ? darken(vals[0], vals[1]) : null;
          case 'lighten': return vals[0] ? lighten(vals[0], vals[1]) : null;
          case 'opaque': return vals[0] ? makeOpaque(vals[0], vals[1]) : null;
          case 'mix': return mix(vals[0] || C(0, 0, 0, 0), vals[1] || C(0, 0, 0, 0), vals[2] ?? 0.5);
          case 'lessProminent': return vals[0] ? lessProminent(vals[0], vals[1], vals[2], vals[3]) : null;
        }
        throw new Error('call ' + callee.name);
      }
      throw new Error('call');
    }
    default: throw new Error('ast ' + ast.t);
  }
}

// Diagnostics for unresolved defaults so the script fails loudly instead of emitting holes.
if (unresolved.length) {
  const seen = new Set();
  console.error('Unresolved default expressions:');
  for (const u of unresolved) {
    const k = u.id + '|' + u.kind;
    if (seen.has(k)) continue;
    seen.add(k);
    console.error(`  ${u.id} [${u.kind}]: ${u.err} :: ${u.expr}`);
  }
}

// After the first pass, check every key has at least one resolved kind unless all defaults are null.
const missingAll = [];
for (const id of allIds) {
  const any = kinds.some(k => resolvedCache.get(id + '|' + k));
  const entry = registry.get(id);
  if (!any && !/^null$/.test(entry.expr.trim())) missingAll.push(id + ' :: ' + entry.expr.slice(0, 60));
}
if (missingAll.length) {
  console.error('Keys with no resolved colour:');
  for (const m of missingAll.slice(0, 40)) console.error('  ' + m);
}

// ---------------------------------------------------------------------------------------------
// 3. Emit Blood files
// ---------------------------------------------------------------------------------------------

function hexEnc(c) {
  if (!c) return '0u64';
  const a = Math.round(clamp01(c.a) * 255);
  const v = (1n << 32n) | (BigInt(a) << 24n) | (BigInt(c.r) << 16n) | (BigInt(c.g) << 8n) | BigInt(c.b);
  return '0x' + v.toString(16).toUpperCase() + 'u64';
}

function bloodString(text) {
  let out = '"';
  for (const ch of text) {
    const code = ch.codePointAt(0);
    if (ch === '\\') out += '\\\\';
    else if (ch === '"') out += '\\"';
    else if (ch === '\n') out += '\\n';
    else if (ch === '\r') out += '\\r';
    else if (ch === '\t') out += '\\t';
    else if (ch === '$' && text.includes('${')) out += '\\$';
    else if (code < 32) out += '\\u{' + code.toString(16) + '}';
    else out += ch;
  }
  return out + '"';
}

let defaultsBlood = '';
defaultsBlood += '/// Ported from VS Code 1.151.0 src/vs/platform/theme/common and src/vs/workbench/common/theme.ts.\n';
defaultsBlood += '/// Copyright (c) Microsoft Corporation. MIT License (see THIRD-PARTY-NOTICES.md).\n';
defaultsBlood += '/// Do not edit by hand: run mods/themes/tools/gen_theme_defaults.mjs instead.\n';
defaultsBlood += 'namespace aorta.themes\n\n';
defaultsBlood += `/// Number of registered VS Code colour ids in the default table.\n`;
defaultsBlood += `pub const VSCODE_DEFAULT_COUNT: u64 = ${allIds.length}u64\n\n`;
defaultsBlood += '/// One generated default-table row: the colour id and its default for each theme kind,\n';
defaultsBlood += '/// packed as `0x1AARRGGBB` (0 when the kind has no default).\n';
defaultsBlood += 'pub fn vscode_default_rows() -> Vec<(str, u64, u64, u64, u64)> {\n    let out: Vec<(str, u64, u64, u64, u64)> = Vec.with_capacity(VSCODE_DEFAULT_COUNT)\n';
for (const id of allIds) {
  const [d, l, hd, hl] = kinds.map(k => hexEnc(resolvedCache.get(id + '|' + k)));
  defaultsBlood += `    out.push((${bloodString(id)}, ${d}, ${l}, ${hd}, ${hl}))\n`;
}
defaultsBlood += '    out\n}\n';

let themesBlood = '';
themesBlood += '/// Ported from VS Code 1.151.0 extensions/theme-defaults and extensions/theme-*.\n';
themesBlood += '/// Copyright (c) Microsoft Corporation. MIT License (see THIRD-PARTY-NOTICES.md).\n';
themesBlood += '/// Do not edit by hand: run mods/themes/tools/gen_theme_defaults.mjs instead.\n';
themesBlood += 'namespace aorta.themes\n\n';
themesBlood += '/// Merged JSON text of one upstream colour theme (its include chain already resolved).\n';
themesBlood += '/// Returns `.None` for an unknown id.\n';
themesBlood += 'pub fn embedded_vscode_theme(id: str) -> Option<str> {\n';
for (const t of mergedThemes) {
  const json = JSON.stringify(t.merged);
  themesBlood += `    if id == ${bloodString(t.id)} { return .Some(${bloodString(json)}) }\n`;
}
themesBlood += '    .None\n}\n\n';
themesBlood += '/// Display name, kind and id of the embedded upstream themes, in picker order.\n';
themesBlood += 'pub fn embedded_vscode_theme_info() -> Vec<(str, str, str)> {\n    let out: Vec<(str, str, str)> = []\n';
for (const t of embedded) themesBlood += `    out.push((${bloodString(t.id)}, ${bloodString(t.name)}, ${bloodString(t.kind)}))\n`;
themesBlood += '    out\n}\n\n';
themesBlood += '/// Derived colour defaults for one embedded upstream theme resolved against that theme\'s\n';
themesBlood += '/// own colours (only entries that differ from the static default table for its kind).\n';
themesBlood += 'pub fn embedded_vscode_theme_derived(id: str) -> Vec<(str, u64)> {\n    let out: Vec<(str, u64)> = []\n';
for (const t of mergedThemes) {
  const k = kindKey(t.kind);
  const rows = [];
  for (const id of allIds) {
    if (t.merged.colors[id] !== undefined) continue;
    const dyn = resolveDefaultInTheme(t, id, k);
    const stat = resolvedCache.get(id + '|' + k);
    const de = hexEnc(dyn);
    const se = hexEnc(stat);
    if (de !== se && de !== '0u64') rows.push([id, de]);
  }
  if (rows.length === 0) continue;
  themesBlood += `    if id == ${bloodString(t.id)} {\n`;
  for (const [id, enc] of rows) themesBlood += `        out.push((${bloodString(id)}, ${enc}))\n`;
  themesBlood += '        return out\n    }\n';
}
themesBlood += '    out\n}\n';

const defaultsPath = path.join(outDir, 'vscode_defaults.blood');
const themesPath = path.join(outDir, 'vscode_themes.blood');
let changed = false;
for (const [p, text] of [[defaultsPath, defaultsBlood], [themesPath, themesBlood]]) {
  const old = fs.existsSync(p) ? fs.readFileSync(p, 'utf8').replace(/\r\n/g, '\n') : null;
  if (old !== text) changed = true;
  if (!check) fs.writeFileSync(p, text);
}
console.log(`registered colour ids: ${allIds.length}`);
console.log(`unresolved expressions: ${unresolved.length}`);
// Keys whose default is null for all four kinds (12 of them, e.g. selection.background) are expected.
console.log(`keys with null defaults: ${missingAll.length}`);
console.log(`embedded themes: ${mergedThemes.length}`);
console.log(check ? (changed ? 'CHECK: generated files are out of date' : 'CHECK: generated files are up to date') : (changed ? 'wrote generated files' : 'generated files unchanged'));
if (check && changed) process.exit(1);
if (unresolved.length) process.exit(1);
