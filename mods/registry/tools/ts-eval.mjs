// Reads VS Code TypeScript source as plain text and evaluates the literal
// expressions used by registry calls (configuration, keybindings, menus,
// commands, context keys). Nothing from upstream is executed or imported:
// this file only tokenizes and interprets object/array/string literals,
// simple constants, enums, `localize(...)` fallbacks and the pure
// `ContextKeyExpr` / `KeyChord` / `RawContextKey` constructors.
//
// Ported from VS Code 1.151.0 (MIT). Copyright (c) Microsoft Corporation.
// MIT License.

import fs from 'node:fs';
import path from 'node:path';

export const UNKNOWN = Object.freeze({ __unknown: true });
export function isUnknown(v) { return v === UNKNOWN || v === undefined; }

const isIdStart = (c) => (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c === 95 || c === 36 || c >= 128;
const isIdPart = (c) => isIdStart(c) || (c >= 48 && c <= 57);

function readString(src, i) {
    const quote = src.charCodeAt(i);
    let out = '';
    let j = i + 1;
    const n = src.length;
    while (j < n) {
        const c = src.charCodeAt(j);
        if (c === quote) return [out, j + 1];
        if (c === 92) {
            const d = src[j + 1];
            j += 2;
            if (d === 'n') out += '\n';
            else if (d === 't') out += '\t';
            else if (d === 'r') out += '\r';
            else if (d === '0') out += '\0';
            else if (d === 'b') out += '\b';
            else if (d === 'f') out += '\f';
            else if (d === 'v') out += '\v';
            else if (d === 'x') { out += String.fromCharCode(parseInt(src.slice(j, j + 2), 16)); j += 2; }
            else if (d === 'u') {
                if (src[j] === '{') { const end = src.indexOf('}', j); out += String.fromCodePoint(parseInt(src.slice(j + 1, end), 16)); j = end + 1; }
                else { out += String.fromCharCode(parseInt(src.slice(j, j + 4), 16)); j += 4; }
            } else if (d === '\n') { /* line continuation */ }
            else if (d === '\r') { if (src[j] === '\n') j++; }
            else out += d;
            continue;
        }
        out += src[j];
        j++;
    }
    return [out, j];
}

function readTemplate(src, i) {
    const n = src.length;
    let j = i + 1;
    let raw = '';
    let braces = 0;
    while (j < n) {
        const c = src.charCodeAt(j);
        if (braces === 0) {
            if (c === 96) return [raw, j + 1];
            if (c === 92) { raw += src[j] + src[j + 1]; j += 2; continue; }
            if (c === 36 && src.charCodeAt(j + 1) === 123) { raw += '${'; braces = 1; j += 2; continue; }
            raw += src[j]; j++; continue;
        }
        // inside ${ ... }
        if (c === 123) braces++;
        else if (c === 125) { braces--; if (braces === 0) { raw += '}'; j++; continue; } }
        else if (c === 39 || c === 34) { const [s, e] = readString(src, j); raw += src.slice(j, e); j = e; continue; }
        else if (c === 96) { const [s, e] = readTemplate(src, j); raw += src.slice(j, e); j = e; continue; }
        raw += src[j]; j++;
    }
    return [raw, j];
}

export function tokenize(src) {
    const toks = [];
    const n = src.length;
    let i = 0;
    if (src.charCodeAt(0) === 0xFEFF) i = 1;
    while (i < n) {
        const c = src.charCodeAt(i);
        if (c === 32 || c === 9 || c === 10 || c === 13 || c === 12 || c === 11) { i++; continue; }
        if (c === 47) {
            const d = src.charCodeAt(i + 1);
            if (d === 47) { i += 2; while (i < n && src.charCodeAt(i) !== 10) i++; continue; }
            if (d === 42) { i += 2; while (i < n && !(src.charCodeAt(i) === 42 && src.charCodeAt(i + 1) === 47)) i++; i += 2; continue; }
        }
        const start = i;
        if (c === 39 || c === 34) { const [v, end] = readString(src, i); toks.push({ t: 'str', v, s: start }); i = end; continue; }
        if (c === 96) { const [v, end] = readTemplate(src, i); toks.push({ t: 'tpl', v, s: start }); i = end; continue; }
        if (isIdStart(c)) { i++; while (i < n && isIdPart(src.charCodeAt(i))) i++; toks.push({ t: 'id', v: src.slice(start, i), s: start }); continue; }
        if (c >= 48 && c <= 57) {
            i++;
            while (i < n && (isIdPart(src.charCodeAt(i)) || src[i] === '.')) i++;
            toks.push({ t: 'num', v: src.slice(start, i), s: start });
            continue;
        }
        const s3 = src.slice(i, i + 3);
        if (s3 === '...' || s3 === '===' || s3 === '!==' || s3 === '>>>' || s3 === '<<=' || s3 === '>>=') { toks.push({ t: 'p', v: s3, s: start }); i += 3; continue; }
        const s2 = src.slice(i, i + 2);
        if (s2 === '=>' || s2 === '==' || s2 === '!=' || s2 === '<=' || s2 === '>=' || s2 === '&&' || s2 === '||' || s2 === '??' || s2 === '?.' || s2 === '++' || s2 === '--' || s2 === '<<' || s2 === '>>' || s2 === '+=' || s2 === '-=' || s2 === '*=' || s2 === '/=') {
            toks.push({ t: 'p', v: s2, s: start }); i += 2; continue;
        }
        toks.push({ t: 'p', v: src[i], s: start });
        i++;
    }
    return toks;
}

class Parser {
    constructor(toks, i) { this.toks = toks; this.i = i; }
    peek(o = 0) { return this.toks[this.i + o] || { t: 'eof', v: '' }; }
    next() { return this.toks[this.i++] || { t: 'eof', v: '' }; }
    isP(v, o = 0) { const t = this.peek(o); return t.t === 'p' && t.v === v; }
    isId(v, o = 0) { const t = this.peek(o); return t.t === 'id' && t.v === v; }
    eatP(v) { if (this.isP(v)) { this.i++; return true; } return false; }
    skipBalanced(open, close) {
        if (!this.eatP(open)) return;
        let d = 1;
        while (d > 0) {
            const t = this.next();
            if (t.t === 'eof') return;
            if (t.t === 'p') { if (t.v === open) d++; else if (t.v === close) d--; }
        }
    }
    skipArrowBody() {
        if (this.isP('{')) { this.skipBalanced('{', '}'); return; }
        this.parseCond();
    }
    looksLikeGenericCall() {
        // at '<': true when the matching '>' is followed by '(' (a generic call like fn<T>(...))
        let d = 0;
        const toks = this.toks;
        for (let j = this.i; j < toks.length && j < this.i + 60; j++) {
            const t = toks[j];
            if (t.t === 'p') {
                if (t.v === '<') d++;
                else if (t.v === '>') { d--; if (d === 0) return !!(toks[j + 1] && toks[j + 1].t === 'p' && (toks[j + 1].v === '(' || toks[j + 1].v === '{')); }
                else if (t.v === '>>') { d -= 2; if (d <= 0) return false; }
                else if (t.v === ';' || t.v === '=' || t.v === '&&' || t.v === '||' || t.v === '?') return false;
            }
        }
        return false;
    }
    skipGenerics() {
        let d = 0;
        for (;;) {
            const x = this.next();
            if (x.t === 'eof') break;
            if (x.t === 'p' && x.v === '<') d++;
            else if (x.t === 'p' && x.v === '>') { d--; if (d <= 0) break; }
            else if (x.t === 'p' && x.v === '>>') { d -= 2; if (d <= 0) break; }
            else if (x.t === 'p' && (x.v === '(' || x.v === '{' || x.v === '[')) { this.i--; this.skipBalanced(x.v, x.v === '(' ? ')' : x.v === '{' ? '}' : ']'); }
        }
    }
    looksLikeArrow() {
        // at '(' : find matching ')' then '=>'
        let j = this.i;
        let d = 0;
        const toks = this.toks;
        for (; j < toks.length; j++) {
            const t = toks[j];
            if (t.t === 'p') {
                if (t.v === '(') d++;
                else if (t.v === ')') { d--; if (d === 0) { const nx = toks[j + 1]; return !!nx && nx.t === 'p' && nx.v === '=>'; } }
                else if (t.v === ';') return false;
            }
        }
        return false;
    }
    skipType() {
        // one type term: A.B<...>[] etc
        const consumeTerm = () => {
            const t = this.peek();
            if (t.t === 'p' && (t.v === '{' || t.v === '(' || t.v === '[')) { this.skipBalanced(t.v, t.v === '{' ? '}' : t.v === '(' ? ')' : ']'); }
            else if (t.t === 'id') {
                this.next();
                while (this.isP('.')) { this.next(); if (this.peek().t === 'id') this.next(); }
                if (this.isP('<')) {
                    let d = 0;
                    do {
                        const x = this.next();
                        if (x.t === 'eof') break;
                        if (x.t === 'p' && x.v === '<') d++;
                        else if (x.t === 'p' && x.v === '>') d--;
                        else if (x.t === 'p' && (x.v === '(' || x.v === '{' || x.v === '[')) { this.i--; this.skipBalanced(x.v, x.v === '(' ? ')' : x.v === '{' ? '}' : ']'); }
                    } while (d > 0);
                }
            } else { return false; }
            while (this.isP('[') && this.peek(1).t === 'p' && this.peek(1).v === ']') { this.next(); this.next(); }
            return true;
        };
        if (!consumeTerm()) return;
        while (this.isP('|') || this.isP('&')) { this.next(); consumeTerm(); }
        if (this.isId('is')) { this.next(); consumeTerm(); }
    }
    parseCond() {
        const c = this.parseBinary(0);
        if (this.eatP('?')) {
            const a = this.parseCond();
            if (this.eatP(':')) { const b = this.parseCond(); return { k: 'cond', c, a, b }; }
            return { k: 'unknown' };
        }
        return c;
    }
    parseBinary(minPrec) {
        let left = this.parseUnary();
        for (;;) {
            const t = this.peek();
            let op = null;
            if (t.t === 'p') op = t.v;
            else if (t.t === 'id' && (t.v === 'in' || t.v === 'instanceof')) op = t.v;
            const prec = BIN_PREC[op];
            if (prec === undefined || prec < minPrec) break;
            this.next();
            const right = this.parseBinary(prec + 1);
            left = { k: 'bin', op, a: left, b: right };
        }
        return left;
    }
    parseUnary() {
        const t = this.peek();
        if (t.t === 'p' && (t.v === '!' || t.v === '-' || t.v === '+' || t.v === '~')) { this.next(); return { k: 'unary', op: t.v, a: this.parseUnary() }; }
        if (t.t === 'id' && (t.v === 'typeof' || t.v === 'void' || t.v === 'await')) { this.next(); return { k: 'unary', op: t.v, a: this.parseUnary() }; }
        if (t.t === 'id' && t.v === 'new') {
            this.next();
            const callee = this.parsePostfix(true);
            if (this.isP('<')) {
                let d = 0;
                for (;;) {
                    const x = this.next();
                    if (x.t === 'eof') break;
                    if (x.t === 'p' && x.v === '<') d++;
                    else if (x.t === 'p' && x.v === '>') { d--; if (d <= 0) break; }
                    else if (x.t === 'p' && x.v === '>>') { d -= 2; if (d <= 0) break; }
                    else if (x.t === 'p' && (x.v === '(' || x.v === '{' || x.v === '[')) { this.i--; this.skipBalanced(x.v, x.v === '(' ? ')' : x.v === '{' ? '}' : ']'); }
                }
            }
            if (this.isP('(')) {
                const args = this.parseArgs();
                return this.parseSuffix({ k: 'new', callee, args });
            }
            return this.parseSuffix({ k: 'new', callee, args: [] });
        }
        return this.parsePostfix(false);
    }
    parsePostfix(isCalleeOnly) {
        let a = this.parsePrimary();
        if (isCalleeOnly) {
            while (this.isP('.')) { this.next(); const p = this.next(); a = { k: 'member', obj: a, prop: { k: 'lit', v: p.v } }; }
            return a;
        }
        return this.parseSuffix(a);
    }
    parseSuffix(a) {
        for (;;) {
            if (this.isP('.') || this.isP('?.')) {
                this.next();
                const p = this.next();
                if (p.t === 'id') a = { k: 'member', obj: a, prop: { k: 'lit', v: p.v } };
                else if (p.t === 'p' && p.v === '[') { const idx = this.parseCond(); this.eatP(']'); a = { k: 'member', obj: a, prop: idx, computed: true }; }
                else { a = { k: 'unknown' }; }
                continue;
            }
            if (this.isP('[')) {
                this.next();
                const idx = this.parseCond();
                this.eatP(']');
                a = { k: 'member', obj: a, prop: idx, computed: true };
                continue;
            }
            if (this.isP('<') && this.looksLikeGenericCall()) { this.skipGenerics(); continue; }
            if (this.isP('(')) { const args = this.parseArgs(); a = { k: 'call', callee: a, args }; continue; }
            if (this.isP('!')) { this.next(); continue; }
            if (this.isP('++') || this.isP('--')) { this.next(); continue; }
            if (this.isId('as') || this.isId('satisfies')) { this.next(); this.skipType(); continue; }
            if (this.peek().t === 'tpl') { this.next(); a = { k: 'unknown' }; continue; }
            break;
        }
        return a;
    }
    parseArgs() {
        const args = [];
        if (!this.eatP('(')) return args;
        while (!this.isP(')') && this.peek().t !== 'eof') {
            if (this.eatP('...')) args.push({ k: 'spread', a: this.parseCond() });
            else args.push(this.parseCond());
            if (!this.eatP(',')) break;
        }
        this.eatP(')');
        return args;
    }
    parsePrimary() {
        const t = this.peek();
        if (t.t === 'eof') return { k: 'unknown' };
        if (t.t === 'str') { this.next(); return { k: 'lit', v: t.v }; }
        if (t.t === 'num') { this.next(); return { k: 'lit', v: parseNumber(t.v) }; }
        if (t.t === 'tpl') { this.next(); return { k: 'tpl', v: t.v }; }
        if (t.t === 'p') {
            if (t.v === '(') {
                if (this.looksLikeArrow()) {
                    this.skipBalanced('(', ')');
                    if (this.eatP('=>')) this.skipArrowBody();
                    return { k: 'unknown' };
                }
                this.next();
                const e = this.parseCond();
                this.eatP(')');
                return e;
            }
            if (t.v === '[') return this.parseArray();
            if (t.v === '{') return this.parseObject();
            return { k: 'unknown' };
        }
        if (t.t === 'id') {
            const name = t.v;
            if (name === 'true' || name === 'false' || name === 'null' || name === 'undefined' || name === 'this' || name === 'super') {
                this.next();
                return { k: 'lit', v: name === 'true' ? true : name === 'false' ? false : name === 'null' ? null : undefined, special: name === 'this' ? 'this' : name === 'super' ? 'super' : undefined };
            }
            if (name === 'new') return this.parseUnary();
            if (name === 'function') { this.next(); if (this.peek().t === 'id') this.next(); if (this.isP('(')) this.skipBalanced('(', ')'); if (this.isP('{')) this.skipBalanced('{', '}'); return { k: 'unknown' }; }
            if (name === 'async') {
                const n1 = this.peek(1);
                if (n1.t === 'id' && n1.v === 'function') { this.next(); return this.parsePrimary(); }
                if (n1.t === 'p' && n1.v === '(') { this.next(); return this.parsePrimary(); }
            }
            if (name === 'class') {
                this.next();
                // skip class expression
                while (this.peek().t !== 'eof' && !this.isP('{')) this.next();
                if (this.isP('{')) this.skipBalanced('{', '}');
                return { k: 'unknown' };
            }
            // single-param arrow: x => ...
            const n1 = this.peek(1);
            if (n1.t === 'p' && n1.v === '=>') { this.next(); this.next(); this.skipArrowBody(); return { k: 'unknown' }; }
            this.next();
            return { k: 'id', name };
        }
        return { k: 'unknown' };
    }
    parseArray() {
        this.next(); // [
        const items = [];
        while (!this.isP(']') && this.peek().t !== 'eof') {
            if (this.eatP('...')) items.push({ spread: true, a: this.parseCond() });
            else if (this.eatP(',')) continue;
            else items.push({ spread: false, a: this.parseCond() });
            if (!this.eatP(',')) break;
        }
        this.eatP(']');
        return { k: 'arr', items };
    }
    parseObject() {
        this.next(); // {
        const props = [];
        while (!this.isP('}') && this.peek().t !== 'eof') {
            if (this.eatP(',')) continue;
            if (this.eatP('...')) { props.push({ spread: true, a: this.parseCond() }); if (!this.eatP(',')) break; continue; }
            const t = this.peek();
            let key = null;
            let computed = false;
            if (t.t === 'p' && t.v === '[') {
                this.next();
                key = this.parseCond();
                this.eatP(']');
                computed = true;
            } else if (t.t === 'id' || t.t === 'str' || t.t === 'num') {
                this.next();
                key = { k: 'lit', v: t.t === 'num' ? parseNumber(t.v) : t.v };
            } else {
                // unexpected: skip to next comma/}
                this.next();
                continue;
            }
            // get/set/async method modifier
            if (!computed && key.k === 'lit' && (key.v === 'get' || key.v === 'set' || key.v === 'async') && this.peek().t === 'id') {
                key = { k: 'lit', v: this.next().v };
            }
            if (this.isP(':')) {
                this.next();
                const value = this.parseCond();
                props.push({ key, value, computed });
            } else if (this.isP('(')) {
                // method shorthand
                this.skipBalanced('(', ')');
                if (this.isP('{')) this.skipBalanced('{', '}');
                props.push({ key, value: { k: 'unknown' }, computed });
            } else if (!computed && key.k === 'lit') {
                props.push({ key, value: { k: 'id', name: String(key.v) }, computed: false, shorthand: true });
            }
            if (!this.eatP(',')) break;
        }
        this.eatP('}');
        return { k: 'obj', props };
    }
}

const BIN_PREC = {
    '??': 1, '||': 2, '&&': 3, '|': 4, '^': 5, '&': 6,
    '==': 7, '!=': 7, '===': 7, '!==': 7,
    '<': 8, '>': 8, '<=': 8, '>=': 8, 'in': 8, 'instanceof': 8,
    '<<': 9, '>>': 9, '>>>': 9,
    '+': 10, '-': 10, '*': 11, '/': 11, '%': 11,
};

function parseNumber(text) {
    const clean = text.replace(/_/g, '').replace(/n$/, '');
    if (/^0[xX]/.test(clean)) return parseInt(clean.slice(2), 16);
    if (/^0[bB]/.test(clean)) return parseInt(clean.slice(2), 2);
    if (/^0[oO]/.test(clean)) return parseInt(clean.slice(2), 8);
    return Number(clean);
}

export function parseExprAt(toks, i) {
    const p = new Parser(toks, i);
    try {
        const node = p.parseCond();
        return { node, next: p.i };
    } catch {
        return { node: { k: 'unknown' }, next: p.i };
    }
}

export function parseSnippet(text) {
    const toks = tokenize(text);
    return parseExprAt(toks, 0).node;
}

export function parseArgsAt(toks, i) {
    const p = new Parser(toks, i);
    return p.parseArgs();
}

// ---------------------------------------------------------------------------
// Values and serialization of symbolic context-key expressions
// ---------------------------------------------------------------------------

function rawKey(name, def, desc, type) { return { __rawKey: { name, default: def, description: desc, type } }; }
function sym(text, prec) { return { __sym: text, prec: prec || 0 }; }
function menuId(name) { return { __menuId: name }; }
function fn(name, extra) { return { __fn: name, extra }; }
function setVal(items) { return { __set: items }; }

function isSymLike(v) { return v && typeof v === 'object' && (v.__sym !== undefined || v.__rawKey !== undefined); }

/** Turns a value into a context-key expression symbol, returning UNKNOWN when it is not one. */
export function toSym(v) {
    if (v === UNKNOWN || v === undefined) return UNKNOWN;
    if (typeof v === 'string') return sym(v.trim(), 3);
    if (v && typeof v === 'object') {
        if (v.__sym !== undefined) return v;
        if (v.__rawKey) return sym(v.__rawKey.name, 3);
        if (v.__booleanExpr !== undefined) return sym(v.__booleanExpr ? 'true' : 'false', 3);
    }
    return UNKNOWN;
}

function symText(v) {
    if (!v || typeof v !== 'object' || v.__sym === undefined) return null;
    return v.__sym;
}

function wrapFor(outerPrec, v) {
    // precedence: || = 1, && = 2, atom = 3
    if (v.prec > 0 && v.prec < outerPrec) return `(${v.__sym})`;
    return v.__sym;
}

function andSym(args) {
    const parts = [];
    for (const a of args) {
        if (a === undefined || a === null) continue;
        const s = toSym(a);
        if (s === UNKNOWN) return UNKNOWN;
        const t = symText(s);
        if (t === 'true') continue;
        if (t === 'false') return sym('false', 3);
        // flatten &&
        if (s.prec === 2) {
            for (const part of s.parts) parts.push(part);
        } else parts.push(s);
    }
    if (parts.length === 0) return { __booleanExpr: true };
    const text = parts.map((p) => wrapFor(2, p)).join(' && ');
    return { __sym: text, prec: 2, parts };
}

function orSym(args) {
    const parts = [];
    for (const a of args) {
        if (a === undefined || a === null) continue;
        const s = toSym(a);
        if (s === UNKNOWN) return UNKNOWN;
        const t = symText(s);
        if (t === 'false') continue;
        if (t === 'true') return sym('true', 3);
        if (s.prec === 1) {
            for (const part of s.parts) parts.push(part);
        } else parts.push(s);
    }
    if (parts.length === 0) return { __booleanExpr: false };
    const text = parts.map((p) => wrapFor(1, p)).join(' || ');
    return { __sym: text, prec: 1, parts };
}

function notSym(a) {
    const s = toSym(a);
    if (s === UNKNOWN) return UNKNOWN;
    const t = symText(s);
    if (t === 'true') return sym('false', 3);
    if (t === 'false') return sym('true', 3);
    if (s.prec === 3 && t && t.startsWith('!')) return sym(t.slice(1), 3);
    return { __sym: `!(${t})`, prec: 3 };
}

function symValueText(v) {
    if (typeof v === 'string') return v;
    if (typeof v === 'boolean' || typeof v === 'number') return String(v);
    if (v && typeof v === 'object') {
        if (v.__rawKey) return v.__rawKey.name;
        if (typeof v.name === 'string' && 'default' in v && !v.__unknown) return v.name;
    }
    return null;
}

function compareSym(key, op, value) {
    const k = symValueText(key);
    if (k === null || value === UNKNOWN) return UNKNOWN;
    const v = symValueText(value);
    if (v === null) return UNKNOWN;
    if (op === '=~' || op === '!~') {
        if (value && typeof value === 'object' && value.__regex) {
            return { __sym: `${k} ${op} /${value.__regex}/${value.flags || ''}`, prec: 3 };
        }
        return UNKNOWN;
    }
    const needsQuote = /\s/.test(v) && !/^'.*'$/.test(v) && !/^\//.test(v);
    const shown = needsQuote ? `'${v}'` : v;
    return { __sym: `${k} ${op} ${shown}`, prec: 3 };
}

// ---------------------------------------------------------------------------
// Workspace: files, constants, enums, namespaces, classes
// ---------------------------------------------------------------------------

const PLATFORMS = {
    win: { isMacintosh: false, isWindows: true, isLinux: false, isWeb: false, isChromeOS: false, isIOS: false, isMobile: false, isMacNative: false, isDesktop: true, isLinuxSnap: false, isFreeBSD: false },
    mac: { isMacintosh: true, isWindows: false, isLinux: false, isWeb: false, isChromeOS: false, isIOS: false, isMobile: false, isMacNative: true, isDesktop: true, isLinuxSnap: false, isFreeBSD: false },
    linux: { isMacintosh: false, isWindows: false, isLinux: true, isWeb: false, isChromeOS: false, isIOS: false, isMobile: false, isMacNative: false, isDesktop: true, isLinuxSnap: false, isFreeBSD: false },
};
export { PLATFORMS };

export class Workspace {
    constructor(srcRoot) {
        this.srcRoot = srcRoot;
        this.files = new Map();
        this.globalEnums = {};
        this.menuIds = new Map();
        this.classesByFile = new Map();
        this.globalConstNodes = new Map();
    }

    rel(abs) { return path.relative(this.srcRoot, abs).replace(/\\/g, '/'); }

    resolveModule(fromAbs, spec) {
        if (!spec.startsWith('.')) return null;
        let p = path.resolve(path.dirname(fromAbs), spec);
        const candidates = [];
        if (p.endsWith('.js')) candidates.push(p.slice(0, -3) + '.ts');
        if (p.endsWith('.ts')) candidates.push(p);
        candidates.push(p + '.ts', path.join(p, 'index.ts'));
        for (const c of candidates) { if (fs.existsSync(c) && fs.statSync(c).isFile()) return c; }
        return null;
    }

    loadFile(abs) {
        let f = this.files.get(abs);
        if (f) return f;
        let text = '';
        try { text = fs.readFileSync(abs, 'utf8'); } catch { /* missing */ }
        const toks = tokenize(text);
        f = { abs, rel: this.rel(abs), text, toks, imports: new Map(), consts: new Map(), enums: new Map(), namespaces: new Map(), classes: new Map(), exports: new Map(), envValues: new Map(), envBusy: new Set() };
        this.files.set(abs, f);
        this.scanFile(f);
        return f;
    }

    scanFile(f) {
        const toks = f.toks;
        const n = toks.length;
        // imports
        for (let i = 0; i < n; i++) {
            const t = toks[i];
            if (t.t !== 'id' || t.v !== 'import') continue;
            let j = i + 1;
            if (toks[j] && toks[j].t === 'id' && toks[j].v === 'type') j++;
            // default import
            if (toks[j] && toks[j].t === 'id' && !(toks[j].v === 'from')) { j++; if (toks[j] && toks[j].t === 'p' && toks[j].v === ',') j++; }
            if (toks[j] && toks[j].t === 'p' && toks[j].v === '*') {
                if (toks[j + 1] && toks[j + 1].v === 'as' && toks[j + 2]) {
                    const nsName = toks[j + 2].v;
                    // find from
                    let k = j + 3;
                    while (k < n && !(toks[k].t === 'id' && toks[k].v === 'from')) k++;
                    if (toks[k + 1] && toks[k + 1].t === 'str') f.imports.set(nsName, { ns: true, spec: toks[k + 1].v });
                }
            } else if (toks[j] && toks[j].t === 'p' && toks[j].v === '{') {
                j++;
                const names = [];
                while (j < n && !(toks[j].t === 'p' && toks[j].v === '}')) {
                    if (toks[j].t === 'id') {
                        const orig = toks[j].v;
                        let local = orig;
                        if (toks[j + 1] && toks[j + 1].t === 'id' && toks[j + 1].v === 'as' && toks[j + 2]) { local = toks[j + 2].v; j += 2; }
                        names.push({ orig, local });
                    }
                    j++;
                }
                let k = j + 1;
                while (k < n && !(toks[k].t === 'id' && toks[k].v === 'from')) k++;
                if (toks[k + 1] && toks[k + 1].t === 'str') {
                    for (const nm of names) f.imports.set(nm.local, { orig: nm.orig, spec: toks[k + 1].v });
                }
                i = j;
            }
        }
        // enums, namespaces, classes, consts
        for (let i = 0; i < n; i++) {
            const t = toks[i];
            if (t.t !== 'id') continue;
            if (t.v === 'enum' && toks[i + 1] && toks[i + 1].t === 'id' && toks[i + 2] && toks[i + 2].t === 'p' && toks[i + 2].v === '{') {
                const name = toks[i + 1].v;
                const obj = this.parseEnumBody(f, i + 3);
                f.enums.set(name, obj);
                f.exports.set(name, { kind: 'enum', name });
                i = obj.__end || i;
                continue;
            }
            if (t.v === 'namespace' && toks[i + 1] && toks[i + 1].t === 'id' && toks[i + 2] && toks[i + 2].t === 'p' && toks[i + 2].v === '{') {
                const name = toks[i + 1].v;
                let j = i + 3;
                let d = 1;
                while (j < n && d > 0) {
                    const x = toks[j];
                    if (x.t === 'p') { if (x.v === '{') d++; else if (x.v === '}') d--; }
                    if (d === 1 && x.t === 'id' && x.v === 'const' && toks[j - 1] && toks[j - 1].v === 'export') {
                        const mname = toks[j + 1] && toks[j + 1].v;
                        let k = j + 2;
                        let dd = 0;
                        while (k < n) {
                            const y = toks[k];
                            if (y.t === 'p') { if (y.v === '<' || y.v === '(' || y.v === '[' || y.v === '{') dd++; else if (y.v === '>' || y.v === ')' || y.v === ']' || y.v === '}') dd--; else if (y.v === '=' && dd <= 0) break; else if (y.v === ';' && dd <= 0) { k = -1; break; } }
                            k++;
                        }
                        if (k > 0 && toks[k] && toks[k].v === '=') {
                            const { node, next } = parseExprAt(toks, k + 1);
                            let ns = f.namespaces.get(name);
                            if (!ns) { ns = new Map(); f.namespaces.set(name, ns); }
                            ns.set(mname, node);
                            j = next - 1;
                        }
                    }
                    j++;
                }
                f.exports.set(name, { kind: 'namespace', name });
                // Do not skip the body: classes and constants declared inside namespaces
                // are still resolved by name in the files that call the registration functions.
                continue;
            }
            if (t.v === 'class' && toks[i + 1] && toks[i + 1].t === 'id') {
                const { info, endTok: k } = this.readClass(f, i);
                f.classes.set(info.name, info);
                f.exports.set(info.name, { kind: 'class', name: info.name });
                i = k;
                continue;
            }
            // const NAME (: type)? = expr  (only when statement-ish)
            if (t.v === 'const' && toks[i + 1] && toks[i + 1].t === 'id') {
                if (toks[i + 1].v === 'enum') continue;
                const prev = toks[i - 1];
                const okPrev = !prev || (prev.t === 'p' && (prev.v === ';' || prev.v === '{' || prev.v === '}' || prev.v === ',')) || (prev.t === 'id' && (prev.v === 'export' || prev.v === 'declare'));
                if (!okPrev) continue;
                const name = toks[i + 1].v;
                let k = i + 2;
                let dd = 0;
                while (k < n) {
                    const y = toks[k];
                    if (y.t === 'p') {
                        if (y.v === '<' || y.v === '(' || y.v === '[' || y.v === '{') dd++;
                        else if (y.v === '>' || y.v === ')' || y.v === ']' || y.v === '}') { if (dd === 0) { k = -1; break; } dd--; }
                        else if (y.v === '=' && dd === 0) break;
                        else if ((y.v === ';' || y.v === ',') && dd === 0) { k = -1; break; }
                    }
                    k++;
                }
                if (k > 0 && toks[k] && toks[k].v === '=') {
                    const { node, next } = parseExprAt(toks, k + 1);
                    if (!f.consts.has(name)) f.consts.set(name, node);
                    f.exports.set(name, { kind: 'const', name });
                    i = next - 1;
                }
            }
        }
    }

    /** Reads a class declaration/expression starting at token index i (the `class` keyword). */
    readClass(f, i) {
        const toks = f.toks;
        const n = toks.length;
        const name = toks[i + 1] && toks[i + 1].t === 'id' ? toks[i + 1].v : `<anon ${i}>`;
        let j = i + 2;
        while (j < n && !(toks[j].t === 'p' && toks[j].v === '{')) j++;
        if (j >= n) return { info: { name, file: f, superArgs: [], statics: new Map() }, endTok: i + 1 };
        const bodyStartTok = j;
        let d = 0;
        let k = j;
        for (; k < n; k++) {
            if (toks[k].t === 'p') { if (toks[k].v === '{') d++; else if (toks[k].v === '}') { d--; if (d === 0) break; } }
        }
        const bodyEndTok = k;
        let baseName = null;
        {
            let b = i + 2;
            if (toks[b] && toks[b].t === 'id' && toks[b].v === 'extends') {
                if (toks[b + 1] && toks[b + 1].t === 'id') baseName = toks[b + 1].v;
            }
        }
        const ctorParams = [];
        {
            let depth = 0;
            for (let q = bodyStartTok; q < bodyEndTok; q++) {
                const x = toks[q];
                if (x.t === 'p') { if (x.v === '{') depth++; else if (x.v === '}') depth--; continue; }
                if (depth === 1 && x.t === 'id' && x.v === 'constructor' && toks[q + 1] && toks[q + 1].v === '(') {
                    let pd = 0;
                    let expectName = true;
                    for (let r = q + 1; r < bodyEndTok; r++) {
                        const y = toks[r];
                        if (y.t === 'p') {
                            if (y.v === '(' || y.v === '<' || y.v === '[' || y.v === '{') pd++;
                            else if (y.v === ')' || y.v === '>' || y.v === ']' || y.v === '}') { pd--; if (pd === 0) break; }
                            else if (y.v === ',' && pd === 1) expectName = true;
                            continue;
                        }
                        if (pd === 1 && expectName && y.t === 'id') {
                            // skip modifiers / destructuring noise
                            if (y.v === 'public' || y.v === 'private' || y.v === 'protected' || y.v === 'readonly') continue;
                            ctorParams.push(y.v);
                            expectName = false;
                        }
                    }
                    break;
                }
            }
        }
        const info = { name, file: f, superArgs: [], statics: new Map(), bodyStartTok, bodyEndTok, baseName, ctorParams };
        // super(...) calls: keep all object arguments (some bases take extra args before the descriptor)
        let depth = 0;
        for (let q = bodyStartTok; q < bodyEndTok; q++) {
            const x = toks[q];
            if (x.t === 'p') { if (x.v === '{') depth++; else if (x.v === '}') depth--; continue; }
            if (depth >= 1 && x.t === 'id' && x.v === 'super' && toks[q + 1] && toks[q + 1].v === '(') {
                try { info.superArgs = parseArgsAt(toks, q + 1); } catch { info.superArgs = []; }
                if (info.superArgs.length) break;
            }
        }
        // static fields at class body depth 1
        depth = 0;
        for (let q = bodyStartTok; q < bodyEndTok; q++) {
            const x = toks[q];
            if (x.t === 'p') { if (x.v === '{') depth++; else if (x.v === '}') depth--; continue; }
            if (depth === 1 && x.t === 'id' && x.v === 'static') {
                let r = q + 1;
                while (r < bodyEndTok && toks[r].t === 'id' && (toks[r].v === 'readonly' || toks[r].v === 'public' || toks[r].v === 'private' || toks[r].v === 'protected' || toks[r].v === 'declare' || toks[r].v === 'override')) r++;
                if (toks[r] && toks[r].t === 'id') {
                    const sname = toks[r].v;
                    r++;
                    // static method / getter: skip it
                    if (toks[r] && toks[r].t === 'p' && (toks[r].v === '(' || toks[r].v === '<')) { continue; }
                    let dd = 0;
                    while (r < bodyEndTok) {
                        const y = toks[r];
                        if (y.t === 'p') {
                            if (y.v === '<' || y.v === '(' || y.v === '[' || y.v === '{') dd++;
                            else if (y.v === '>' || y.v === ')' || y.v === ']' || y.v === '}') dd--;
                            else if (y.v === '=' && dd <= 0) break;
                            else if (y.v === ';' && dd <= 0) { r = -1; break; }
                        }
                        r++;
                    }
                    if (r > 0 && toks[r] && toks[r].v === '=') {
                        const { node, next } = parseExprAt(toks, r + 1);
                        info.statics.set(sname, node);
                        q = next - 1;
                    }
                }
            }
        }
        return { info, endTok: k };
    }

    parseEnumBody(f, i) {
        // i is index after '{'
        const obj = {};
        let next = 0;
        const toks = f.toks;
        let j = i;
        while (j < toks.length && !(toks[j].t === 'p' && toks[j].v === '}')) {
            const t = toks[j];
            if (t.t === 'id' || t.t === 'str') {
                let name = t.v;
                if (toks[j + 1] && toks[j + 1].t === 'p' && toks[j + 1].v === '=') {
                    const { node, next: nn } = parseExprAt(toks, j + 2);
                    const v = this.evalNode(node, { file: f, platform: PLATFORMS.win, ws: this });
                    const val = isUnknown(v) ? UNKNOWN : v;
                    obj[name] = val;
                    if (typeof val === 'number') next = val + 1;
                    j = nn;
                } else {
                    obj[name] = next;
                    next++;
                    j++;
                }
            } else j++;
        }
        obj.__end = j;
        return obj;
    }

    // ----- evaluation -----

    readConst(f, name) {
        const key = f.abs + '#' + name;
        if (f.envValues.has(name)) return f.envValues.get(name);
        if (f.envBusy.has(name)) return UNKNOWN;
        const node = f.consts.get(name);
        if (!node) return UNKNOWN;
        f.envBusy.add(name);
        const v = this.evalNode(node, { file: f, platform: PLATFORMS.win, ws: this });
        f.envBusy.delete(name);
        f.envValues.set(name, v);
        return v;
    }

    getExport(f, name) {
        const item = f.exports.get(name);
        if (!item) {
            // fall back: maybe a const not scanned as export (all consts are exports here)
            if (f.consts.has(name)) return this.readConst(f, name);
            return UNKNOWN;
        }
        if (item.kind === 'const') return this.readConst(f, name);
        if (item.kind === 'enum') return f.enums.get(name);
        if (item.kind === 'namespace') return { __namespace: f.namespaces.get(name) || new Map(), file: f, __nsName: name };
        if (item.kind === 'class') return { __class: f.classes.get(name) };
        return UNKNOWN;
    }

    getIdent(f, name, ctx) {
        if (ctx.locals && ctx.locals.has(name)) return ctx.locals.get(name);
        if (ctx.thisClass && name === 'this') return { __instance: ctx.thisClass };
        // platform flags
        if (PLATFORMS.win[name] !== undefined && ctx.platform[name] !== undefined) return ctx.platform[name];
        if (name === 'OS') return ctx.platform.isMacintosh ? 2 : ctx.platform.isWindows ? 1 : 3;
        if (name === 'isStandalone') return fn(name);
        if (this.globalEnums[name] !== undefined && this.globalEnums[name] !== null) return this.globalEnums[name];
        if (name === 'localize' || name === 'localize2' || name === 'nls') return fn(name);
        if (name === 'KeyChord') return fn('KeyChord');
        if (name === 'getDefaultValue') return fn('getDefaultValue');
        if (name === 'MenuId') return { __menuIdClass: true };
        if (name === 'ContextKeyExpr' || name === 'ContextKeyEqualsExpr' || name === 'ContextKeyNotEqualsExpr' || name === 'ContextKeyDefinedExpr' || name === 'ContextKeyNotExpr' || name === 'ContextKeyInExpr' || name === 'ContextKeyNotInExpr' || name === 'ContextKeyGreaterExpr' || name === 'ContextKeyGreaterEqualsExpr' || name === 'ContextKeySmallerExpr' || name === 'ContextKeySmallerEqualsExpr' || name === 'ContextKeyRegexExpr' || name === 'ContextKeyNotRegexExpr' || name === 'RawContextKey') return { __ckClass: name };
        if (name === 'Object' || name === 'Array' || name === 'String' || name === 'Number' || name === 'Boolean' || name === 'Math' || name === 'JSON' || name === 'RegExp' || name === 'Promise' || name === 'Map' || name === 'Set') return { __global: name };
        if (name === 'undefined') return undefined;
        if (name === 'NaN') return NaN;
        if (name === 'Infinity') return Infinity;
        // namespace-local members (sibling `export const` inside the same namespace block)
        if (ctx.ns && ctx.ns.map && ctx.ns.map.has(name)) return this.evalNode(ctx.ns.map.get(name), ctx);
        // file scope
        if (f.namespaces.has(name)) return { __namespace: f.namespaces.get(name), file: f, __nsName: name };
        if (f.consts.has(name)) return this.readConst(f, name);
        if (f.enums.has(name)) return f.enums.get(name);
        if (f.classes.has(name)) return { __class: f.classes.get(name) };
        const retry = this.getLocal(f, ctx, name);
        if (retry !== NOT_FOUND) return retry;
        const imp = f.imports.get(name);
        if (imp) {
            const target = this.resolveModule(f.abs, imp.spec);
            if (target) {
                const tf = this.loadFile(target);
                if (imp.ns) return { __namespaceModule: tf };
                return this.getExport(tf, imp.orig);
            }
        }
        // previously declared local const / let / function parameter in the same file (regex-lite)
        return UNKNOWN;
    }

    getLocal(f, ctx, name) {
        if (!f.localCache) f.localCache = new Map();
        if (f.localCache.has(name)) return f.localCache.get(name);
        // scan for `const NAME =` / `let NAME =` not handled globally: use token scan
        const toks = f.toks;
        for (let i = 1; i < toks.length; i++) {
            const t = toks[i];
            if (t.t !== 'id' || t.v !== name) continue;
            const prev = toks[i - 1];
            if (!(prev.t === 'id' && (prev.v === 'const' || prev.v === 'let'))) continue;
            // ensure not already a top-level const (handled) - parse anyway
            let k = i + 1;
            let dd = 0;
            while (k < toks.length) {
                const y = toks[k];
                if (y.t === 'p') {
                    if (y.v === '<' || y.v === '(' || y.v === '[' || y.v === '{') dd++;
                    else if (y.v === '>' || y.v === ')' || y.v === ']' || y.v === '}') { if (dd === 0) { k = -1; break; } dd--; }
                    else if (y.v === '=' && dd === 0) break;
                    else if ((y.v === ';' || y.v === ',') && dd === 0) { k = -1; break; }
                }
                k++;
            }
            if (k > 0 && toks[k] && toks[k].v === '=') {
                const { node } = parseExprAt(toks, k + 1);
                const guardKey = f.abs + '::' + name + '::' + i;
                if (f.envBusy.has(guardKey)) return UNKNOWN;
                f.envBusy.add(guardKey);
                const v = this.evalNode(node, ctx);
                f.envBusy.delete(guardKey);
                if (!isUnknown(v)) { f.localCache.set(name, v); return v; }
                // keep looking for another declaration with a resolvable value
            }
        }
        return NOT_FOUND;
    }

    evalNode(node, ctx) {
        if (!node) return UNKNOWN;
        const depth = this._depth || 0;
        if (depth > 48) return UNKNOWN;
        this._depth = depth + 1;
        try {
            return this._evalNode(node, ctx);
        } finally {
            this._depth = depth;
        }
    }

    _evalNode(node, ctx) {
        if (ctx && typeof ctx.platform === 'string') ctx = { ...ctx, platform: PLATFORMS[ctx.platform] || PLATFORMS.win };
        if (node.k === 'lit') {
            if (node.special === 'this') return ctx.thisClass ? { __instance: ctx.thisClass } : UNKNOWN;
            if (node.special === 'super') return UNKNOWN;
            return node.v;
        }
        switch (node.k) {
            case 'tpl': return this.evalTemplate(node.v, ctx);
            case 'id': return this.getIdent(ctx.file, node.name, ctx);
            case 'spread': return this.evalNode(node.a, ctx);
            case 'arr': {
                const out = [];
                for (const it of node.items) {
                    if (it.spread) { const v = this.evalNode(it.a, ctx); if (Array.isArray(v)) out.push(...v); else if (v && v.__set) out.push(...v.__set); else if (v === undefined || v === null) { /* nothing */ } else out.push(UNKNOWN); }
                    else out.push(this.evalNode(it.a, ctx));
                }
                return out;
            }
            case 'obj': {
                const out = {};
                for (const p of node.props) {
                    if (p.spread) {
                        const v = this.evalNode(p.a, ctx);
                        if (v && typeof v === 'object' && !Array.isArray(v) && !v.__sym && !v.__rawKey && !v.__fn && !v.__ckClass && !v.__global && !v.__class && !v.__instance && !v.__namespace && v !== UNKNOWN) {
                            for (const k of Object.keys(v)) out[k] = v[k];
                        } else if (v !== undefined && v !== null) {
                            out.__spreadUnknown = true;
                        }
                        continue;
                    }
                    let key;
                    if (p.computed) {
                        const kv = this.evalNode(p.key, ctx);
                        if (typeof kv === 'string' || typeof kv === 'number') key = String(kv);
                        else if (kv && kv.__rawKey) key = kv.__rawKey.name;
                        else { out.__computedUnknown = true; continue; }
                    } else key = String(p.key.v);
                    out[key] = this.evalNode(p.value, ctx);
                }
                return out;
            }
            case 'unary': {
                const a = this.evalNode(node.a, ctx);
                if (isUnknown(a)) return UNKNOWN;
                switch (node.op) {
                    case '!': return !a;
                    case '-': return -a;
                    case '+': return +a;
                    case '~': return ~a;
                    case 'typeof': return typeof a;
                    case 'void': return undefined;
                    default: return UNKNOWN;
                }
            }
            case 'bin': {
                const op = node.op;
                if (op === '&&') { const a = this.evalNode(node.a, ctx); if (a === false || a === 0 || a === '' || a === null || a === undefined) return a; if (isUnknown(a)) return UNKNOWN; return this.evalNode(node.b, ctx); }
                if (op === '||') { const a = this.evalNode(node.a, ctx); if (a) return a; if (isUnknown(a)) return UNKNOWN; return this.evalNode(node.b, ctx); }
                if (op === '??') { const a = this.evalNode(node.a, ctx); if (a !== null && a !== undefined) return a; return this.evalNode(node.b, ctx); }
                const a = this.evalNode(node.a, ctx);
                const b = this.evalNode(node.b, ctx);
                if (isUnknown(a) || isUnknown(b)) return UNKNOWN;
                try {
                    switch (op) {
                        case '+': if (typeof a === 'string' || typeof b === 'string') return String(a) + String(b); return a + b;
                        case '-': return a - b;
                        case '*': return a * b;
                        case '/': return a / b;
                        case '%': return a % b;
                        case '|': return a | b;
                        case '&': return a & b;
                        case '^': return a ^ b;
                        case '<<': return a << b;
                        case '>>': return a >> b;
                        case '>>>': return a >>> b;
                        case '==': case '===': return a === b;
                        case '!=': case '!==': return a !== b;
                        case '<': return a < b;
                        case '>': return a > b;
                        case '<=': return a <= b;
                        case '>=': return a >= b;
                        case 'in': if (Array.isArray(b)) return b.includes(a); if (b && typeof b === 'object') return a in b; return UNKNOWN;
                        default: return UNKNOWN;
                    }
                } catch { return UNKNOWN; }
            }
            case 'cond': {
                const c = this.evalNode(node.c, ctx);
                if (isUnknown(c)) return UNKNOWN;
                return c ? this.evalNode(node.a, ctx) : this.evalNode(node.b, ctx);
            }
            case 'member': return this.evalMember(this.evalNode(node.obj, ctx), node, ctx);
            case 'call': {
                const callee = this.evalNode(node.callee, ctx);
                const args = [];
                for (const a of node.args) {
                    if (a.k === 'spread') { const v = this.evalNode(a.a, ctx); if (Array.isArray(v)) args.push(...v); else if (v && v.__set) args.push(...v.__set); else args.push(UNKNOWN); }
                    else args.push(this.evalNode(a, ctx));
                }
                return this.evalCall(callee, args, node, ctx);
            }
            case 'new': {
                const callee = this.evalNode(node.callee, ctx);
                return this.evalNew(callee, node.args.map((a) => this.evalNode(a, ctx)), ctx);
            }
            default: return UNKNOWN;
        }
    }

    evalTemplate(raw, ctx) {
        let out = '';
        let i = 0;
        while (i < raw.length) {
            const ch = raw[i];
            if (ch === '\\' && raw[i + 1] === '$' && raw[i + 2] === '{') { out += '${'; i += 3; continue; }
            if (ch === '$' && raw[i + 1] === '{') {
                let j = i + 2;
                let d = 1;
                while (j < raw.length && d > 0) { if (raw[j] === '{') d++; else if (raw[j] === '}') { d--; if (d === 0) break; } j++; }
                const exprText = raw.slice(i + 2, j);
                const node = parseSnippet(exprText);
                const v = this.evalNode(node, ctx);
                if (isUnknown(v)) return UNKNOWN;
                out += String(v);
                i = j + 1;
                continue;
            }
            if (ch === '\\' && raw[i + 1] === '`') { out += '`'; i += 2; continue; }
            if (ch === '\\' && raw[i + 1] === '\\') { out += '\\'; i += 2; continue; }
            out += ch;
            i++;
        }
        return out;
    }

    evalMember(obj, node, ctx) {
        const propName = node.computed ? (() => { const p = this.evalNode(node.prop, ctx); return (typeof p === 'string' || typeof p === 'number') ? String(p) : null; })() : node.prop.v;
        if (obj === UNKNOWN || obj === undefined || obj === null) {
            if (obj === undefined && !node.computed && propName === 'length') return UNKNOWN;
            return UNKNOWN;
        }
        if (typeof obj === 'string') {
            if (propName === 'length') return obj.length;
            if (!node.computed) return UNKNOWN;
            const idx = Number(propName);
            if (Number.isInteger(idx) && idx >= 0 && idx < obj.length) return obj[idx];
            return UNKNOWN;
        }
        if (Array.isArray(obj)) {
            if (propName === 'length') return obj.length;
            if (propName === 'map' || propName === 'filter' || propName === 'join' || propName === 'includes' || propName === 'slice' || propName === 'concat' || propName === 'indexOf' || propName === 'flatMap' || propName === 'forEach' && false) return fn('arr.' + propName, obj);
            if (node.computed) { const idx = Number(propName); if (Number.isInteger(idx) && idx >= 0 && idx < obj.length) return obj[idx]; return UNKNOWN; }
            return UNKNOWN;
        }
        if (obj && typeof obj === 'object') {
            if (obj.__sym !== undefined) {
                if (propName === 'serialize') return fn('sym.serialize', obj);
                if (propName === 'negate') return fn('sym.negate', obj);
                if (propName === 'keys') return fn('sym.keys', obj);
                if (propName === 'evaluate') return fn('sym.evaluate', obj);
                if (propName === 'type') return UNKNOWN;
                return UNKNOWN;
            }
            if (obj.__rawKey) {
                const rk = obj.__rawKey;
                if (propName === 'key') return rk.name;
                if (propName === 'negate' || propName === 'toNegated') return fn('rk.negate', rk);
                if (propName === 'isEqualTo') return fn('rk.isEqualTo', rk);
                if (propName === 'notEqualsTo') return fn('rk.notEqualsTo', rk);
                if (propName === 'in') return fn('rk.in', rk);
                if (propName === 'notIn') return fn('rk.notIn', rk);
                if (propName === 'toValue') return rk.default;
                if (propName === 'serialize') return rk.name;
                return UNKNOWN;
            }
            if (obj.__ckClass) {
                const cls = obj.__ckClass;
                if (cls === 'RawContextKey') return UNKNOWN;
                if (propName === 'create') return fn('ck.create', cls);
                if (cls === 'ContextKeyExpr') {
                    if (['and', 'or', 'not', 'has', 'equals', 'notEquals', 'true', 'false', 'deserialize', 'regex', 'notRegex'].includes(propName)) return fn('ck.' + propName);
                }
                return UNKNOWN;
            }
            if (obj.__global) {
                const g = obj.__global;
                if (['keys', 'values', 'entries', 'freeze', 'assign', 'isArray', 'from', 'of', 'raw', 'is'].includes(propName)) return fn('g.' + g + '.' + propName);
                return UNKNOWN;
            }
            if (obj.__namespace) {
                const ns = obj.__namespace;
                if (ns.has(propName)) return this.evalNode(ns.get(propName), { file: obj.file, platform: ctx.platform, ws: this, locals: ctx.locals, ns: { map: ns, name: obj.__nsName } });
                return UNKNOWN;
            }
            if (obj.__namespaceModule) {
                return this.getExport(obj.__namespaceModule, propName);
            }
            if (obj.__menuIdClass) {
                const id = this.menuIds.get(propName);
                return id !== undefined ? menuId(id) : UNKNOWN;
            }
            if (obj.__class) {
                const ci = obj.__class;
                if (ci.statics.has(propName)) return this.evalNode(ci.statics.get(propName), { file: ci.file, platform: ctx.platform, ws: this, thisClass: ci, locals: ctx.locals });
                const s = this.evalClassSuper(ci, ctx.platform);
                if (!isUnknown(s) && typeof s === 'object' && propName in s) return s[propName];
                return UNKNOWN;
            }
            if (obj.__instance) {
                const ci = obj.__instance;
                const s = this.evalClassSuper(ci, ctx.platform);
                if (propName === 'desc') return s;
                if (s && typeof s === 'object' && propName in s) return s[propName];
                return UNKNOWN;
            }
            if (obj.__fn) {
                if (obj.__fn === 'nls' && (propName === 'localize' || propName === 'localize2')) return fn('nls.' + propName);
                return UNKNOWN;
            }
            if (obj.__menuId !== undefined) {
                if (propName === 'id') return obj.__menuId;
                return UNKNOWN;
            }
            if (Object.prototype.hasOwnProperty.call(obj, propName)) return obj[propName];
            if (propName === 'length' && obj.__set) return obj.__set.length;
            if (obj.__set && node.computed) { const idx = Number(propName); if (Number.isInteger(idx) && idx < obj.__set.length) return obj.__set[idx]; }
            return UNKNOWN;
        }
        if (typeof obj === 'number' || typeof obj === 'boolean') return UNKNOWN;
        return UNKNOWN;
    }

    resolveClassByName(file, name) {
        if (file.classes.has(name)) return file.classes.get(name);
        const imp = file.imports.get(name);
        if (imp) {
            const t = this.resolveModule(file.abs, imp.spec);
            if (t) {
                const tf = this.loadFile(t);
                if (tf.classes.has(imp.orig)) return tf.classes.get(imp.orig);
            }
        }
        return null;
    }

    pickDescriptor(vals) {
        return vals.find((x) => x && typeof x === 'object' && !isUnknown(x) && (typeof x.id === 'string' || x.title !== undefined || x.precondition !== undefined || x.label !== undefined));
    }

    evalClassSuper(ci, platform) {
        return this.evalClassSuperDepth(ci, platform, 0);
    }

    evalClassSuperDepth(ci, platform, depth) {
        const cacheKey = depth === 0 ? platform : null;
        if (cacheKey && ci._superCache && ci._superCache.has(cacheKey)) return ci._superCache.get(cacheKey);
        if (!ci._superCache) ci._superCache = new Map();
        const nodes = ci.superArgs || (ci.superNode ? [ci.superNode] : []);
        const vals = nodes.map((n) => this.evalNode(n, { file: ci.file, platform, ws: this, thisClass: ci }));
        // The descriptor is the object argument carrying id/title/precondition (bases may take options first).
        let v = this.pickDescriptor(vals);
        if (!v && ci.baseName && depth < 4) {
            const base = this.resolveClassByName(ci.file, ci.baseName);
            if (base && base !== ci) {
                const locals = new Map();
                (base.ctorParams || []).forEach((p, idx) => locals.set(p, vals[idx]));
                const bnodes = base.superArgs || [];
                const bvals = bnodes.map((n) => this.evalNode(n, { file: base.file, platform, ws: this, thisClass: base, locals }));
                v = this.pickDescriptor(bvals);
                if (!v && base.baseName) {
                    // hand the evaluated arguments to the next base through a temporary frame
                    const frame = { ...base, superArgs: null, _pendingVals: bvals };
                    v = this.evalBaseVals(base, bvals, platform, depth + 1);
                }
            }
        }
        if (!v) v = vals.find((x) => x && typeof x === 'object' && !isUnknown(x)) || UNKNOWN;
        if (cacheKey) ci._superCache.set(cacheKey, v);
        return v;
    }

    evalBaseVals(base, vals, platform, depth) {
        if (!base.baseName || depth > 4) return UNKNOWN;
        const up = this.resolveClassByName(base.file, base.baseName);
        if (!up) return UNKNOWN;
        const locals = new Map();
        (up.ctorParams || []).forEach((p, idx) => locals.set(p, vals[idx]));
        const bnodes = up.superArgs || [];
        const bvals = bnodes.map((n) => this.evalNode(n, { file: up.file, platform, ws: this, thisClass: up, locals }));
        const v = this.pickDescriptor(bvals);
        if (v) return v;
        return this.evalBaseVals(up, bvals, platform, depth + 1);
    }

    evalCall(callee, args, node, ctx) {
        if (!callee || typeof callee !== 'object' || !callee.__fn) return UNKNOWN;
        const name = callee.__fn;
        const extra = callee.extra;
        switch (name) {
            case 'nls.localize': return args[1] !== undefined && typeof args[1] === 'string' ? args[1] : (typeof args[0] === 'string' ? args[0] : UNKNOWN);
            case 'nls.localize2': {
                const fb = args[1] !== undefined && typeof args[1] === 'string' ? args[1] : (typeof args[0] === 'string' ? args[0] : null);
                return fb === null ? UNKNOWN : { value: fb, original: fb };
            }
            case 'localize': return args[1] !== undefined && typeof args[1] === 'string' ? args[1] : (typeof args[0] === 'string' ? args[0] : UNKNOWN);
            case 'localize2': {
                const fb = args[1] !== undefined && typeof args[1] === 'string' ? args[1] : (typeof args[0] === 'string' ? args[0] : null);
                return fb === null ? UNKNOWN : { value: fb, original: fb };
            }
            case 'nls': {
                // nls.localize / nls.localize2
                if (node.callee.k === 'member' && !node.callee.computed) {
                    const m = node.callee.prop.v;
                    if (m === 'localize') return args[1] !== undefined && typeof args[1] === 'string' ? args[1] : (typeof args[0] === 'string' ? args[0] : UNKNOWN);
                    if (m === 'localize2') {
                        const fb = args[1] !== undefined && typeof args[1] === 'string' ? args[1] : (typeof args[0] === 'string' ? args[0] : null);
                        return fb === null ? UNKNOWN : { value: fb, original: fb };
                    }
                }
                return UNKNOWN;
            }
            case 'KeyChord': if (typeof args[0] === 'number' && typeof args[1] === 'number') return ((args[0] | ((args[1] & 0xFFFF) << 16)) >>> 0); return UNKNOWN;
            case 'isStandalone': return false;
            case 'getDefaultValue': return defaultForType(typeof args[0] === 'string' ? args[0] : Array.isArray(args[0]) ? args[0][0] : undefined);
            case 'sym.serialize': return extra.__sym;
            case 'sym.negate': return notSym(extra);
            case 'rk.negate': return sym('!' + extra.name, 3);
            case 'rk.isEqualTo': return compareSym(extra, '==', args[0]);
            case 'rk.notEqualsTo': return compareSym(extra, '!=', args[0]);
            case 'rk.in': return UNKNOWN;
            case 'ck.create': {
                switch (extra) {
                    case 'ContextKeyEqualsExpr': return compareSym(args[0], '==', args[1]);
                    case 'ContextKeyNotEqualsExpr': return compareSym(args[0], '!=', args[1]);
                    case 'ContextKeyDefinedExpr': { const k = symValueText(args[0]); return k === null ? UNKNOWN : sym(k, 3); }
                    case 'ContextKeyNotExpr': { const k = symValueText(args[0]); return k === null ? UNKNOWN : sym('!' + k, 3); }
                    case 'ContextKeyInExpr': { const k = symValueText(args[0]); const v = symValueText(args[1]); if (k === null || v === null) return UNKNOWN; return sym(`${k} in ${v}`, 3); }
                    case 'ContextKeyNotInExpr': { const k = symValueText(args[0]); const v = symValueText(args[1]); if (k === null || v === null) return UNKNOWN; return sym(`${k} not in ${v}`, 3); }
                    case 'ContextKeyGreaterExpr': return compareSym(args[0], '>', args[1]);
                    case 'ContextKeyGreaterEqualsExpr': return compareSym(args[0], '>=', args[1]);
                    case 'ContextKeySmallerExpr': return compareSym(args[0], '<', args[1]);
                    case 'ContextKeySmallerEqualsExpr': return compareSym(args[0], '<=', args[1]);
                    case 'ContextKeyRegexExpr': { const k = symValueText(args[0]); if (k === null) return UNKNOWN; return { __sym: `${k} =~ ${args[1] && args[1].__regex ? '/' + args[1].__regex + '/' + (args[1].flags || '') : 'UNKNOWN'}`, prec: 3 }; }
                    case 'ContextKeyNotRegexExpr': { const k = symValueText(args[0]); if (k === null) return UNKNOWN; return { __sym: `!(${k} =~ ${args[1] && args[1].__regex ? '/' + args[1].__regex + '/' + (args[1].flags || '') : 'UNKNOWN'})`, prec: 3 }; }
                    default: return UNKNOWN;
                }
            }
            case 'ck.and': return andSym(args);
            case 'ck.or': return orSym(args);
            case 'ck.not': return notSym(args[0]);
            case 'ck.has': { const k = symValueText(args[0]); return k === null ? UNKNOWN : sym(k, 3); }
            case 'ck.equals': return compareSym(args[0], '==', args[1]);
            case 'ck.notEquals': return compareSym(args[0], '!=', args[1]);
            case 'ck.true': return sym('true', 3);
            case 'ck.false': return sym('false', 3);
            case 'ck.deserialize': return typeof args[0] === 'string' ? sym(args[0], 1) : UNKNOWN;
            case 'ck.regex': return UNKNOWN;
            case 'ck.notRegex': return UNKNOWN;
            case 'g.Object.keys': { const a = args[0]; if (Array.isArray(a)) return a.map((_, i) => String(i)); if (a && typeof a === 'object' && !a.__unknown) return Object.keys(a).filter((k) => !k.startsWith('__')); return UNKNOWN; }
            case 'g.Object.values': { const a = args[0]; if (a && typeof a === 'object' && !Array.isArray(a) && !a.__unknown) return Object.keys(a).filter((k) => !k.startsWith('__')).map((k) => a[k]); return UNKNOWN; }
            case 'g.Object.entries': { const a = args[0]; if (a && typeof a === 'object' && !Array.isArray(a) && !a.__unknown) return Object.keys(a).filter((k) => !k.startsWith('__')).map((k) => [k, a[k]]); return UNKNOWN; }
            case 'g.Object.freeze': case 'g.Object.assign': return args[0] === undefined ? UNKNOWN : (name === 'g.Object.freeze' ? args[0] : Object.assign({}, ...args));
            case 'g.Array.isArray': return Array.isArray(args[0]);
            case 'g.Array.from': { if (Array.isArray(args[0])) return args[0].slice(); if (args[0] && args[0].__set) return args[0].__set.slice(); return UNKNOWN; }
            case 'g.String': return args[0] === undefined || isUnknown(args[0]) ? UNKNOWN : String(args[0]);
            case 'g.Number': return typeof args[0] === 'string' || typeof args[0] === 'number' ? Number(args[0]) : UNKNOWN;
            case 'g.Boolean': return !!args[0];
            default: return UNKNOWN;
        }
    }

    evalNew(callee, args, ctx) {
        if (!callee || typeof callee !== 'object') return UNKNOWN;
        if (callee.__ckClass === 'RawContextKey') {
            const name = args[0];
            if (typeof name !== 'string') return UNKNOWN;
            const def = args[1] === undefined ? undefined : args[1];
            const desc = typeof args[2] === 'string' ? args[2] : (args[2] === true ? '' : '');
            return rawKey(name, def, desc, undefined);
        }
        if (callee.__menuIdClass) {
            return typeof args[0] === 'string' ? menuId(args[0]) : UNKNOWN;
        }
        if (callee.__class) {
            return { __instance: callee.__class };
        }
        if (callee.__global === 'Set') {
            const items = Array.isArray(args[0]) ? args[0] : [];
            return setVal(items);
        }
        if (callee.__global === 'Map') return { __map: [] };
        if (callee.__global === 'RegExp') {
            return { __regex: typeof args[0] === 'string' ? args[0] : '', flags: typeof args[1] === 'string' ? args[1] : '' };
        }
        return UNKNOWN;
    }
}

const NOT_FOUND = Symbol('notFound');

export function defaultForType(t) {
    switch (t) {
        case 'boolean': return false;
        case 'integer': case 'number': return 0;
        case 'string': return '';
        case 'array': return [];
        case 'object': return {};
        default: return null;
    }
}
