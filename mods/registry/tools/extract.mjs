#!/usr/bin/env node
// Extracts VS Code 1.151.0 registry data into Blood source files for
// aorta.registry. It reads the upstream TypeScript and package.json files as
// text only; nothing from upstream is executed or imported.
//
//   node mods/registry/tools/extract.mjs [--upstream <vscode folder>] [--check]
//
// Ported from VS Code 1.151.0 registries. Copyright (c) Microsoft Corporation.
// MIT License.

import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { Workspace, PLATFORMS, UNKNOWN, isUnknown, parseArgsAt, parseExprAt, toSym } from './ts-eval.mjs';

const HERE = path.dirname(fileURLToPath(import.meta.url));
const OUT_DIR = path.resolve(HERE, '..');
const DEFAULT_UPSTREAM = process.env.VSCODE_SOURCE || '<path-to-vscode-checkout>';

const args = process.argv.slice(2);
let upstream = DEFAULT_UPSTREAM;
let checkOnly = false;
for (let i = 0; i < args.length; i++) {
    if (args[i] === '--upstream') upstream = args[++i];
    else if (args[i] === '--check') checkOnly = true;
}
const SRC = path.join(upstream, 'src', 'vs');
const EXT = path.join(upstream, 'extensions');
if (!fs.existsSync(SRC)) { console.error(`VS Code source not found at ${SRC} (pass --upstream)`); process.exit(1); }

// ---------------------------------------------------------------------------
// What is left out: AI, Microsoft account, telemetry and remote parts.
// ---------------------------------------------------------------------------

const EXCLUDE_DIR_RULES = [
    { re: /(^|\/)(chat|chatWindow|inlineChat|inlineCompletions|mcp|agentsVoice|aiToolUsage|aiRelatedInformation|aiEmbeddingVector|aiSettingsSearch|agentHost|agentPlugins|remoteCodingAgents|sessions|copilot|prompt-basics)(\/|$)/, reason: 'AI' },
    { re: /(^|\/)(authentication|accounts|github|github-authentication|defaultAccount|microsoft-authentication)(\/|$)/, reason: 'Microsoft account' },
    { re: /(^|\/)(telemetry|editTelemetry|bracketPairColorizer2Telemetry|otel)(\/|$)/, reason: 'Telemetry' },
    { re: /(^|\/)(remote|remoteTunnel|tunnel|editSessions|vscode-test-resolver|tunnel-forwarding)(\/|$)/, reason: 'Remote' },
];
const EXCLUDE_EXTENSIONS = {
    'copilot': 'AI', 'microsoft-authentication': 'Microsoft account', 'github': 'Microsoft account', 'github-authentication': 'Microsoft account',
    'tunnel-forwarding': 'Remote', 'vscode-test-resolver': 'Remote', 'vscode-api-tests': 'Test extension', 'vscode-colorize-tests': 'Test extension',
    'vscode-colorize-perf-tests': 'Test extension',
};
const EXCLUDE_ID_RULES = [
    { re: /(^|[.\/])(chat|chatAgent|chatSessions|chatParticipants|chatViews|chatProvider|chatEditing|chatSetup|inlineChat|inlineCompletions|copilot|mcp|agentSessions|agentsWindow|agentsVoice)([.\/]|$)/i, reason: 'AI' },
    { re: /^workbench\.action\.(chat|agent|agents|mcp)[.\/]/i, reason: 'AI' },
    { re: /^workbench\.action\.(remote|tunnel|continueEditSession)[.\/]/i, reason: 'Remote' },
    { re: /^(github|microsoft|ms-|login|accounts)[.\/]/i, reason: 'Microsoft account' },
    { re: /^telemetry([.\/]|$)/i, reason: 'Telemetry' },
    { re: /^workbench\.action\.(login|signin|accounts|telemetry|remote|tunnel)/i, reason: 'Account' },
    { re: /^(remote|tunnel)([.\/]|$)/i, reason: 'Remote' },
    { re: /^workbench\.(settings|action\.open).*telemetry/i, reason: 'Telemetry' },
    { re: /^git\.(continueInLocalClone|cloneRecursive|openOnGitHub|openFileOnGitHub|copyGitHub|openRepositoryOnGitHub|github)/i, reason: 'Microsoft account' },
];

function excludePath(relOrExt, isExtension) {
    if (isExtension) {
        const r = EXCLUDE_EXTENSIONS[relOrExt];
        return r || null;
    }
    const p = relOrExt.replace(/\\/g, '/');
    for (const rule of EXCLUDE_DIR_RULES) if (rule.re.test(p)) return rule.reason;
    return null;
}
function excludeId(id) {
    if (!id) return null;
    for (const rule of EXCLUDE_ID_RULES) if (rule.re.test(id)) return rule.reason;
    return null;
}

// ---------------------------------------------------------------------------
// Small helpers
// ---------------------------------------------------------------------------

const leftOut = [];       // { kind, id, reason, source }
const unresolved = [];    // { kind, what, source, line }
function leaveOut(kind, id, reason, source) { leftOut.push({ kind, id: String(id), reason, source }); }
// Generic framework code that registers on behalf of others (never a concrete entry by itself).
const FRAMEWORK_NOISE = /^(platform\/(actions|commands|configuration|keybinding|contextkey)\/common\/[a-zA-Z]+\.ts$|editor\/browser\/editorExtensions\.ts$)/;
function noteUnresolved(kind, what, source) {
    if (FRAMEWORK_NOISE.test(source)) return;
    unresolved.push({ kind, what: String(what), source });
}
function lineOf(f, tokIdx) {
    const pos = f.toks[tokIdx] ? f.toks[tokIdx].s : 0;
    let line = 1;
    for (let i = 0; i < pos && i < f.text.length; i++) if (f.text.charCodeAt(i) === 10) line++;
    return line;
}

function cleanText(s) {
    if (typeof s !== 'string') return '';
    return s.replace(/[\t\r\n\u0000-\u001f]+/g, ' ').replace(/ {2,}/g, ' ').trim();
}

function shorten(s, n) {
    s = cleanText(s);
    return s.length > n ? s.slice(0, n - 3) + '...' : s;
}

/** JSON text for a value; returns { text, unknown } where unknown marks anything not statically resolvable. */
function jsonValue(v) {
    if (v === UNKNOWN || isUnknown(v)) return { text: 'null', unknown: true };
    if (v === undefined) return { text: 'null', unknown: true };
    if (v === null) return { text: 'null', unknown: false };
    if (typeof v === 'string' || typeof v === 'number' || typeof v === 'boolean') {
        if (typeof v === 'number' && !Number.isFinite(v)) return { text: 'null', unknown: true };
        return { text: JSON.stringify(v), unknown: false };
    }
    if (Array.isArray(v)) {
        let unknown = false;
        const parts = v.map((x) => { const r = jsonValue(x); if (r.unknown) unknown = true; return r.text; });
        return { text: '[' + parts.join(',') + ']', unknown };
    }
    if (typeof v === 'object') {
        if (v.__rawKey) return { text: JSON.stringify(v.__rawKey.default === undefined ? null : v.__rawKey.default), unknown: false };
        if (v.__sym !== undefined) return { text: JSON.stringify(v.__sym), unknown: false };
        if (v.__set) return jsonValue(v.__set);
        if (v.__spreadUnknown || v.__computedUnknown || v.__unknown) return { text: 'null', unknown: true };
        let unknown = false;
        const parts = [];
        for (const k of Object.keys(v)) {
            if (k.startsWith('__')) continue;
            const r = jsonValue(v[k]);
            if (r.unknown) unknown = true;
            parts.push(JSON.stringify(k) + ':' + r.text);
        }
        return { text: '{' + parts.join(',') + '}', unknown };
    }
    return { text: 'null', unknown: true };
}

function symExpr(v) {
    if (v === undefined || v === null) return { text: '', ok: true };
    if (typeof v === 'string') return { text: v.trim(), ok: true };
    if (isUnknown(v)) return { text: '', ok: false };
    const s = toSym(v);
    if (s && s.__sym !== undefined) return { text: s.__sym, ok: true };
    if (s && s.__booleanExpr !== undefined) return { text: s.__booleanExpr ? 'true' : 'false', ok: true };
    return { text: '', ok: false };
}

function menuIdOf(v) {
    if (v && typeof v === 'object' && v.__menuId !== undefined) return v.__menuId;
    if (typeof v === 'string') return v;
    return null;
}

const SCOPE_NAMES = { 1: 'application', 2: 'machine', 3: 'application-machine', 4: 'window', 5: 'resource', 6: 'language-overridable', 7: 'machine-overridable' };
function normScope(scope, fallback) {
    let s = scope;
    if (s === undefined || s === null || s === UNKNOWN) s = fallback;
    if (typeof s === 'number') return SCOPE_NAMES[s] || 'window';
    if (typeof s === 'string') {
        const map = { application: 'application', machine: 'machine', 'application-machine': 'application-machine', window: 'window', resource: 'resource', 'language-overridable': 'language-overridable', 'machine-overridable': 'machine-overridable' };
        return map[s.toLowerCase()] || 'window';
    }
    return 'window';
}
function normType(type) {
    if (typeof type === 'string') return type;
    if (Array.isArray(type)) return type.filter((x) => typeof x === 'string').join('|');
    return '';
}
function descriptionOf(p) {
    const d = p.description !== undefined && p.description !== UNKNOWN ? p.description : (p.markdownDescription !== undefined && p.markdownDescription !== UNKNOWN ? p.markdownDescription : '');
    return cleanText(typeof d === 'string' ? d : '');
}

function nlsText(v) {
    if (typeof v === 'string') return v;
    if (v && typeof v === 'object' && typeof v.message === 'string') return v.message;
    return null;
}
function resolveNls(text, nls) {
    if (typeof text !== 'string') return '';
    const m = /^%([^%]+)%$/.exec(text.trim());
    if (m) { const v = nlsText(nls[m[1]]); return v !== null ? v : text; }
    return text;
}

function readJsonSafe(file) {
    try { return JSON.parse(fs.readFileSync(file, 'utf8')); } catch { return null; }
}

function listTsFiles(dir, skipTests = true) {
    const out = [];
    const walk = (d) => {
        let entries;
        try { entries = fs.readdirSync(d, { withFileTypes: true }); } catch { return; }
        entries.sort((a, b) => (a.name < b.name ? -1 : a.name > b.name ? 1 : 0));
        for (const e of entries) {
            const p = path.join(d, e.name);
            if (e.isDirectory()) {
                if (skipTests && (e.name === 'test' || e.name === 'tests' || e.name === 'node_modules')) continue;
                walk(p);
            } else if (e.isFile() && e.name.endsWith('.ts') && !e.name.endsWith('.d.ts')) {
                if (skipTests && /(\.|_)(test|tests|spec)\.ts$/.test(e.name)) continue;
                out.push(p);
            }
        }
    };
    walk(dir);
    return out;
}

/** Reads a call's argument nodes for token index `i` pointing at the identifier before '('. */
function argsOf(f, i) {
    try { return parseArgsAt(f.toks, i + 1); } catch { return []; }
}

/** True when a `name(` token looks like a declaration (`registerX(...) {` or `registerX(...): T {`) rather than a call. */
function isDeclaration(f, i) {
    const toks = f.toks;
    // find matching close paren
    let d = 0;
    let j = i + 1;
    for (; j < toks.length; j++) {
        const t = toks[j];
        if (t.t === 'p') { if (t.v === '(') d++; else if (t.v === ')') { d--; if (d === 0) break; } }
    }
    const nx = toks[j + 1];
    if (nx && nx.t === 'p' && (nx.v === '{' || nx.v === ':')) return true;
    const prev = toks[i - 1];
    // `function name(` or method without visibility keyword
    if (prev && prev.t === 'id' && (prev.v === 'function' || prev.v === 'private' || prev.v === 'public' || prev.v === 'protected')) {
        if (nx && nx.t === 'p' && nx.v === '{') return true;
    }
    return false;
}

// ---------------------------------------------------------------------------
// Setup: global enums and MenuId names
// ---------------------------------------------------------------------------

const ws = new Workspace(SRC);
function stripMeta(enumObj) { const o = {}; for (const k of Object.keys(enumObj)) if (!k.startsWith('__')) o[k] = enumObj[k]; return o; }

const keyCodesFile = path.join(SRC, 'base', 'common', 'keyCodes.ts');
const kcF = ws.loadFile(keyCodesFile);
const keyCodeEnum = stripMeta(kcF.enums.get('KeyCode') || {});
const keyModEnum = stripMeta(kcF.enums.get('KeyMod') || {});
const platformF = ws.loadFile(path.join(SRC, 'base', 'common', 'platform.ts'));
const osEnum = stripMeta(platformF.enums.get('OperatingSystem') || { Windows: 1, Macintosh: 2, Linux: 3 });
const actionsF = ws.loadFile(path.join(SRC, 'platform', 'actions', 'common', 'actions.ts'));
const configRegF = ws.loadFile(path.join(SRC, 'platform', 'configuration', 'common', 'configurationRegistry.ts'));
const kbRegF = ws.loadFile(path.join(SRC, 'platform', 'keybinding', 'common', 'keybindingsRegistry.ts'));
const contextKeyF = ws.loadFile(path.join(SRC, 'platform', 'contextkey', 'common', 'contextkey.ts'));

const menuIds = new Map();
{
    const text = actionsF.text;
    const re = /static\s+readonly\s+(\w+)\s*=\s*new\s+MenuId\(\s*'([^']+)'\s*\)/g;
    let m;
    while ((m = re.exec(text))) menuIds.set(m[1], m[2]);
    ws.menuIds = menuIds;
}
ws.globalEnums = {
    KeyCode: keyCodeEnum, KeyMod: keyModEnum, OperatingSystem: osEnum,
    ConfigurationScope: stripMeta(configRegF.enums.get('ConfigurationScope') || {}),
    EditPresentationTypes: stripMeta(configRegF.enums.get('EditPresentationTypes') || {}),
    KeybindingWeight: stripMeta(kbRegF.enums.get('KeybindingWeight') || {}),
    ContextKeyExprType: stripMeta(contextKeyF.enums.get('ContextKeyExprType') || {}),
};
for (const name of ['KeybindingWeight', 'ConfigurationScope']) {
    if (Object.keys(ws.globalEnums[name]).length === 0) console.error(`warning: enum ${name} not found`);
}

// ---------------------------------------------------------------------------
// Key codes -> shortcut text
// ---------------------------------------------------------------------------

const KEYCODE_TO_TOKEN = {};
{
    const special = {
        Backspace: 'backspace', Tab: 'tab', Enter: 'enter', Shift: 'shift', Ctrl: 'ctrl', Alt: 'alt', PauseBreak: 'pausebreak',
        CapsLock: 'capslock', Escape: 'escape', Space: 'space', PageUp: 'pageup', PageDown: 'pagedown', End: 'end', Home: 'home',
        LeftArrow: 'left', UpArrow: 'up', RightArrow: 'right', DownArrow: 'down', Insert: 'insert', Delete: 'delete',
        Meta: 'meta', ContextMenu: 'contextmenu', NumLock: 'numlock', ScrollLock: 'scrolllock',
        Semicolon: ';', Equal: '=', Comma: ',', Minus: '-', Period: '.', Slash: '/', Backquote: '`',
        BracketLeft: '[', Backslash: '\\', BracketRight: ']', Quote: "'", OEM_8: 'oem_8', IntlBackslash: 'intlbackslash',
        NumpadMultiply: 'numpadmultiply', NumpadAdd: 'numpadadd', NumpadSeparator: 'numpadseparator', NumpadSubtract: 'numpadsubtract',
        NumpadDecimal: 'numpaddecimal', NumpadDivide: 'numpaddivide', NumpadEnter: 'numpadenter', Abort: 'abort', Resume: 'resume',
        Suspend: 'suspend', Abort2: 'abort2', Play: 'play', VolUp: 'volup', VolDown: 'voldown', IntlRo: 'intlro', IntlYen: 'intlyen',
        Convert: 'convert', NonConvert: 'nonconvert', Lang1: 'lang1', Lang2: 'lang2', Lang3: 'lang3', Lang4: 'lang4', Lang5: 'lang5',
        Display: 'display', Select: 'select', Print: 'print', Execute: 'execute', Help: 'help', Sleep: 'sleep', WakeUp: 'wakeup',
        NextTrack: 'nexttrack', PrevTrack: 'prevtrack', Stop: 'stop', AudioMute: 'audiomute', AudioVolUp: 'audiovolup', AudioVolDown: 'audiovoldown',
        LaunchMediaPlayer: 'launchmediaplayer', LaunchMail: 'launchmail', LaunchApp1: 'launchapp1', LaunchApp2: 'launchapp2', BrowserSearch: 'browsersearch',
        BrowserHome: 'browserhome', BrowserBack: 'browserback', BrowserForward: 'browserforward', BrowserStop: 'browserstop', BrowserRefresh: 'browserrefresh',
        BrowserStop2: 'browserstop2', BrowserToggleBookmarks: 'browsertogglebookmarks', BrowserFolder: 'browserfolder', BrowserFullscreen: 'browserfullscreen',
    };
    for (const [name, num] of Object.entries(keyCodeEnum)) {
        if (/^Key[A-Z]$/.test(name)) KEYCODE_TO_TOKEN[num] = name.slice(3).toLowerCase();
        else if (/^Digit[0-9]$/.test(name)) KEYCODE_TO_TOKEN[num] = name.slice(5);
        else if (/^F([1-9]|1[0-9]|2[0-4])$/.test(name)) KEYCODE_TO_TOKEN[num] = name.toLowerCase();
        else if (/^Numpad[0-9]$/.test(name)) KEYCODE_TO_TOKEN[num] = name.toLowerCase();
        else if (special[name]) KEYCODE_TO_TOKEN[num] = special[name];
        else KEYCODE_TO_TOKEN[num] = name.toLowerCase();
    }
}

function decodeSimple(num, platform) {
    const CK = keyModEnum.CtrlCmd || 2048, SH = keyModEnum.Shift || 1024, AL = keyModEnum.Alt || 512, WC = keyModEnum.WinCtrl || 256;
    const ctrlCmd = (num & CK) !== 0;
    const winCtrl = (num & WC) !== 0;
    const ctrl = platform === 'mac' ? winCtrl : ctrlCmd;
    const meta = platform === 'mac' ? ctrlCmd : winCtrl;
    const shift = (num & SH) !== 0;
    const alt = (num & AL) !== 0;
    const keyCode = num & 0xFF;
    const key = KEYCODE_TO_TOKEN[keyCode];
    if (key === undefined) return null;
    const mods = [];
    if (platform === 'mac') {
        if (meta) mods.push('cmd');
        if (ctrl) mods.push('ctrl');
    } else {
        if (ctrl) mods.push('ctrl');
        if (meta) mods.push('win');
    }
    if (shift) mods.push('shift');
    if (alt) mods.push('alt');
    if (mods.length === 0 && key === '') return null;
    return mods.concat([key]).join('+');
}

function decodeKeybinding(value, platform) {
    if (value === undefined || value === null || value === UNKNOWN) return null;
    if (typeof value === 'number') {
        if (value === 0) return null;
        const first = (value & 0xFFFF) >>> 0;
        const second = (value >>> 16) & 0xFFFF;
        const a = decodeSimple(first, platform);
        if (a === null) return null;
        if (second !== 0) {
            const b = decodeSimple(second, platform);
            if (b === null) return null;
            return a + ' ' + b;
        }
        return a;
    }
    if (Array.isArray(value)) {
        const parts = [];
        for (const x of value) {
            const s = decodeKeybinding(x, platform);
            if (s === null) return null;
            parts.push(s);
        }
        return parts.join(' ');
    }
    if (typeof value === 'string') return value.trim().toLowerCase() || null;
    return null;
}

function bindToPlatform(rule, platform) {
    if (platform === 'win' && rule.win && typeof rule.win === 'object') return rule.win;
    if (platform === 'mac' && rule.mac && typeof rule.mac === 'object') return rule.mac;
    if (platform === 'linux' && rule.linux && typeof rule.linux === 'object') return rule.linux;
    return rule;
}

// ---------------------------------------------------------------------------
// Data stores
// ---------------------------------------------------------------------------

const settings = new Map();     // id -> { type, scope, def, allowed, desc, unknown }
const overrides = [];           // { key, valueJSON, source }
const commands = new Map();     // id -> { id, title, category, source, alias }
const aliases = [];             // { oldId, target, source }
const keybindings = [];         // { platform, command, chord, when, weight, weight2, args, source }
const kbSeen = new Set();
const menuItems = [];           // { menu, command, submenu, group, order, whenWin, whenMac, preWin, preMac, title, source }
const menuGroups = [];          // { menu, group, title, order, source }
const menusSeen = new Set();
const contextKeys = new Map();  // name -> { type, defaultJSON, desc, source }
const submenuTitles = new Map();// submenu id -> title

function addSetting(id, rec, source) {
    if (settings.has(id)) return;
    settings.set(id, Object.assign({ source }, rec));
}

function mergeCommand(id, title, category, source, aliasTarget) {
    if (!id) return;
    const titleC = cleanText(title || '');
    const catC = cleanText(category || '');
    let c = commands.get(id);
    if (!c) {
        c = { id, title: titleC, category: catC, source, alias: aliasTarget || '' };
        commands.set(id, c);
    } else {
        if (!c.title && titleC) c.title = titleC;
        if (!c.category && catC) c.category = catC;
        if (!c.alias && aliasTarget) c.alias = aliasTarget;
        if (!c.source && source) c.source = source;
    }
}

function addKeybinding(platform, command, chord, when, weight, weight2, argsJSON, source) {
    if (!command || !chord) return;
    const key = [platform, command, chord, when, weight, weight2, argsJSON].join('\u0001');
    if (kbSeen.has(key)) return;
    kbSeen.add(key);
    keybindings.push({ platform, command, chord, when, weight, weight2, args: argsJSON, source });
}

// ---------------------------------------------------------------------------
// Built-in extensions: package.json, package.nls.json
// ---------------------------------------------------------------------------

function loadExtNls(extDir) {
    const p = path.join(extDir, 'package.nls.json');
    return readJsonSafe(p) || {};
}

function extSource(name) { return `ext:${name}`; }

/** Extracts settings, commands, keybindings, menus from one built-in extension manifest. */
function readExtension(extDir) {
    const name = path.basename(extDir);
    const pkg = readJsonSafe(path.join(extDir, 'package.json'));
    if (!pkg) return;
    const contributes = pkg.contributes;
    if (!contributes || typeof contributes !== 'object') return;
    const nls = loadExtNls(extDir);
    const source = extSource(name);
    const excludedDirReason = excludePath(name, true);

    const track = (kind, id) => {
        if (excludedDirReason) { leaveOut(kind, id, excludedDirReason, source); return true; }
        const r = excludeId(id);
        if (r) { leaveOut(kind, id, r, source); return true; }
        return false;
    };

    // settings
    if (contributes.configuration) {
        const nodes = Array.isArray(contributes.configuration) ? contributes.configuration : [contributes.configuration];
        for (const node of nodes) {
            if (!node || typeof node !== 'object') continue;
            const nodeScope = node.scope || 'window';
            const props = node.properties || {};
            for (const id of Object.keys(props)) {
                if (track('setting', id)) continue;
                const p = props[id] || {};
                if (p.included === false) { leaveOut('setting', id, 'hidden (included: false)', source); continue; }
                const def = p.default === undefined ? defaultOfType(normType(p.type)) : p.default;
                const allowed = Array.isArray(p.enum) ? JSON.stringify(p.enum) : '';
                const desc = cleanText(resolveNls(typeof p.description === 'string' ? p.description : (typeof p.markdownDescription === 'string' ? p.markdownDescription : ''), nls));
                addSetting(id, { type: normType(p.type), scope: normScope(p.scope, nodeScope), def: JSON.stringify(def), allowed, desc }, source);
            }
        }
    }
    if (contributes.configurationDefaults && typeof contributes.configurationDefaults === 'object') {
        const ov = contributes.configurationDefaults;
        for (const key of Object.keys(ov)) {
            const r = excludeId(key) || excludedDirReason;
            if (r) { leaveOut('default-override', key, r, source); continue; }
            overrides.push({ key, valueJSON: JSON.stringify(ov[key]), source });
        }
    }
    // submenus
    if (contributes.submenus) {
        const subs = Array.isArray(contributes.submenus) ? contributes.submenus : [contributes.submenus];
        for (const s of subs) {
            if (s && typeof s.id === 'string') {
                if (track('submenu', s.id)) continue;
                submenuTitles.set(s.id, cleanText(resolveNls(String(s.label || s.title || ''), nls)));
            }
        }
    }
    // commands
    if (Array.isArray(contributes.commands)) {
        for (const c of contributes.commands) {
            if (!c || typeof c.command !== 'string') continue;
            if (track('command', c.command)) continue;
            const title = resolveNls(typeof c.title === 'string' ? c.title : '', nls);
            const category = resolveNls(typeof c.category === 'string' ? c.category : '', nls);
            mergeCommand(c.command, title, category, source);
        }
    }
    // keybindings
    if (Array.isArray(contributes.keybindings)) {
        contributes.keybindings.forEach((kb, idx) => {
            if (!kb || typeof kb.command !== 'string') return;
            if (track('keybinding', kb.command)) return;
            const when = typeof kb.when === 'string' ? kb.when.trim() : '';
            const weight = (ws.globalEnums.KeybindingWeight.BuiltinExtension || 300) + idx;
            const wkey = typeof kb.win === 'string' ? kb.win : (typeof kb.key === 'string' ? kb.key : '');
            const mkey = typeof kb.mac === 'string' ? kb.mac : (typeof kb.key === 'string' ? kb.key : '');
            if (wkey) addKeybinding('w', kb.command, wkey.trim().toLowerCase(), when, weight, 0, '', source);
            if (mkey) addKeybinding('m', kb.command, mkey.trim().toLowerCase(), when, weight, 0, '', source);
        });
    }
    // menus
    if (contributes.menus && typeof contributes.menus === 'object') {
        for (const menuKey of Object.keys(contributes.menus)) {
            const entries = contributes.menus[menuKey];
            if (!Array.isArray(entries)) continue;
            const menuId = menuKeyToId.get(menuKey) || menuKey;
            for (const e of entries) {
                if (!e || typeof e !== 'object') continue;
                const idForExclude = typeof e.command === 'string' ? e.command : (typeof e.submenu === 'string' ? e.submenu : menuKey);
                if (excludedDirReason) { leaveOut('menu', `${menuId}:${idForExclude}`, excludedDirReason, source); continue; }
                if (typeof e.command === 'string') {
                    const r = excludeId(e.command);
                    if (r) { leaveOut('menu', `${menuId}:${e.command}`, r, source); continue; }
                } else if (typeof e.submenu === 'string') {
                    const r1 = excludeId(e.submenu);
                    if (r1) { leaveOut('menu', `${menuId}:${e.submenu}`, r1, source); continue; }
                    let skip = false;
                    for (const mm of EXCLUDE_ID_RULES) if (mm.re.test(e.submenu) && mm.reason) { skip = true; break; }
                    // only skip submenus whose own id is clearly excluded
                    if (skip && !/^[a-z0-9_-]+$/i.test(e.submenu)) { leaveOut('menu', `${menuId}:${e.submenu}`, r1 || 'AI', source); continue; }
                }
                const group = typeof e.group === 'string' ? e.group : '';
                let grp = group, order = typeof e.order === 'number' ? e.order : 0;
                menuItems.push({
                    menu: menuId, command: typeof e.command === 'string' ? e.command : '', submenu: typeof e.submenu === 'string' ? e.submenu : '',
                    group: grp, order, whenWin: typeof e.when === 'string' ? e.when.trim() : '', whenMac: '', preWin: '', preMac: '',
                    title: '', alt: '', source,
                });
            }
        }
    }
}

function defaultOfType(type) {
    const t = Array.isArray(type) ? type[0] : type;
    switch (t) {
        case 'boolean': return false;
        case 'integer': case 'number': return 0;
        case 'string': return '';
        case 'array': return [];
        case 'object': return {};
        default: return null;
    }
}

// Extension menu keys -> MenuId names (from menusExtensionPoint.ts apiMenus).
let menuKeyToId = new Map();
function loadMenuKeyMap() {
    const p = path.join(SRC, 'workbench', 'services', 'actions', 'common', 'menusExtensionPoint.ts');
    if (!fs.existsSync(p)) return;
    const f = ws.loadFile(p);
    const node = f.consts.get('apiMenus');
    if (!node) return;
    const list = ws.evalNode(node, { file: f, platform: PLATFORMS.win, ws });
    if (Array.isArray(list)) {
        for (const item of list) {
            if (item && typeof item.key === 'string' && item.id && item.id.__menuId) menuKeyToId.set(item.key, item.id.__menuId);
        }
    }
}

// ---------------------------------------------------------------------------
// src/vs extraction: settings
// ---------------------------------------------------------------------------

const SETTING_CALLS = new Set(['registerConfiguration', 'registerConfigurations']);

function extractSettingsFromTs(files) {
    for (const abs of files) {
        // cheap pre-filter
        const text = fs.readFileSync(abs, 'utf8');
        if (!text.includes('registerConfiguration')) continue;
        const relPath = path.relative(SRC, abs).replace(/\\/g, '/');
        const pathReason = excludePath(relPath, false);
        if (pathReason) { leaveOut('source-file (settings)', relPath, pathReason, relPath); continue; }
        const f = ws.loadFile(abs);
        const toks = f.toks;
        for (let i = 0; i < toks.length; i++) {
            const t = toks[i];
            if (t.t !== 'id' || !SETTING_CALLS.has(t.v)) continue;
            const nx = toks[i + 1];
            if (!nx || nx.t !== 'p' || nx.v !== '(') continue;
            if (isDeclaration(f, i)) continue;
            const argNodes = argsOf(f, i);
            if (!argNodes.length) continue;
            const single = t.v === 'registerConfiguration';
            // evaluate the node(s) per platform
            const evals = { win: [], mac: [], linux: [] };
            for (const plat of ['win', 'mac', 'linux']) {
                const v = ws.evalNode(argNodes[0], { file: f, platform: PLATFORMS[plat], ws });
                const arr = single ? [v] : (Array.isArray(v) ? v : [v]);
                evals[plat] = arr;
            }
            const n = evals.win.length;
            if (!single && (!Array.isArray(ws.evalNode(argNodes[0], { file: f, platform: PLATFORMS.win, ws })))) {
                noteUnresolved('setting', `registerConfigurations argument at ${f.rel}:${lineOf(f, i)}`, f.rel);
                continue;
            }
            for (let k = 0; k < n; k++) {
                const nodes = { win: evals.win[k], mac: evals.mac[k], linux: evals.linux[k] };
                if (!nodes.win || typeof nodes.win !== 'object' || nodes.win === UNKNOWN) {
                    noteUnresolved('setting', `configuration node at ${f.rel}:${lineOf(f, i)}`, f.rel);
                    continue;
                }
                visitConfigNode(nodes, f.rel, {}, false);
            }
        }
    }
}

function visitConfigNode(nodes, rel, outerFlags, isAllOf) {
    const excludedPathReason = excludePath(rel, false);
    const nodeWin = nodes.win;
    const nodeScope = nodeWin.scope;
    const restrictedList = Array.isArray(nodeWin.restrictedProperties) ? nodeWin.restrictedProperties : [];
    const propsWin = nodeWin.properties;
    if (propsWin && typeof propsWin === 'object' && !Array.isArray(propsWin)) {
        if (propsWin.__spreadUnknown || propsWin.__computedUnknown) noteUnresolved('setting', `properties of node at ${rel}`, rel);
        for (const id of Object.keys(propsWin)) {
            if (id.startsWith('__')) continue;
            if (excludedPathReason) { leaveOut('setting', id, excludedPathReason, rel); continue; }
            const r = excludeId(id);
            if (r) { leaveOut('setting', id, r, rel); continue; }
            const vals = {};
            let ok = true;
            for (const plat of ['win', 'mac', 'linux']) {
                const node = nodes[plat];
                const pw = node && node.properties ? node.properties[id] : undefined;
                if (!pw || typeof pw !== 'object' || pw === UNKNOWN) { ok = false; break; }
                vals[plat] = pw;
            }
            if (!ok) { noteUnresolved('setting', `${id} at ${rel}`, rel); continue; }
            const pWin = vals.win;
            const includedOn = [];
            for (const plat of ['win', 'mac', 'linux']) {
                const p = vals[plat];
                const inc = p.included !== undefined && p.included !== UNKNOWN ? p.included : true;
                if (inc !== false) includedOn.push(plat === 'win' ? 'w' : plat === 'mac' ? 'm' : 'l');
            }
            if (includedOn.length === 0) { leaveOut('setting', id, 'hidden (included: false)', rel); continue; }
            const platformsField = includedOn.length === 3 ? '' : includedOn.join(',');
            const type = normType(pWin.type);
            const scope = normScope(pWin.scope, nodeScope);
            const desc = descriptionOf(pWin);
            const allowed = Array.isArray(pWin.enum) ? jsonValue(pWin.enum).text : '';
            const defs = {};
            let unknownDefault = false;
            for (const plat of ['win', 'mac', 'linux']) {
                const p = vals[plat];
                let d = p.default;
                if (d === undefined) d = defaultOfType(type);
                const j = jsonValue(d);
                if (j.unknown) unknownDefault = true;
                defs[plat] = j.text;
            }
            let defField;
            if (defs.win === defs.mac && defs.mac === defs.linux) defField = defs.win;
            else defField = '@{"win":' + defs.win + ',"mac":' + defs.mac + ',"linux":' + defs.linux + '}';
            if (unknownDefault) noteUnresolved('setting-default', `${id} at ${rel}`, rel);
            addSetting(id, { type, scope, def: defField, allowed, desc, platforms: platformsField }, rel);
        }
    }
    if (Array.isArray(nodeWin.allOf)) {
        const childLists = { win: nodeWin.allOf, mac: nodes.mac && Array.isArray(nodes.mac.allOf) ? nodes.mac.allOf : [], linux: nodes.linux && Array.isArray(nodes.linux.allOf) ? nodes.linux.allOf : [] };
        for (let k = 0; k < childLists.win.length; k++) {
            visitConfigNode({ win: childLists.win[k], mac: childLists.mac[k] || childLists.win[k], linux: childLists.linux[k] || childLists.win[k] }, rel, outerFlags, true);
        }
    }
}

// ---------------------------------------------------------------------------
// src/vs extraction: actions, commands, keybindings, menus
// ---------------------------------------------------------------------------

function addMenuRecord(rec) {
    const key = [rec.menu, rec.command, rec.submenu, rec.group, rec.order, rec.whenWin, rec.whenMac, rec.preWin, rec.preMac, rec.title, rec.alt, rec.source].join('\u0001');
    if (menusSeen.has(key)) return;
    menusSeen.add(key);
    menuItems.push(rec);
}

function pushKbForPlatform(ruleObj, commandId, platform, whenExtra, fallbackWeight, source) {
    const actual = bindToPlatform(ruleObj, platform);
    if (!actual || typeof actual !== 'object') return;
    const when = actual.when;
    let whenRes;
    if (whenExtra) {
        const own = symExpr(when);
        if (!own.ok) { noteUnresolved('keybinding-when', `${commandId} at ${source}`, source); return; }
        whenRes = { text: combineAnd(whenExtra, own.text), ok: true };
    } else {
        whenRes = symExpr(when);
    }
    if (!whenRes.ok) { noteUnresolved('keybinding-when', `${commandId} at ${source}`, source); return; }
    const weight = typeof actual.weight === 'number' ? actual.weight : fallbackWeight;
    const argsJ = actual.args !== undefined ? jsonValue(actual.args) : { text: '', unknown: false };
    const pcode = platform === 'win' ? 'w' : 'm';
    const prim = decodeKeybinding(actual.primary, platform);
    if (prim) addKeybinding(pcode, commandId, prim, whenRes.text, weight, 0, argsJ.text, source);
    if (Array.isArray(actual.secondary)) {
        for (let s = 0; s < actual.secondary.length; s++) {
            const sec = decodeKeybinding(actual.secondary[s], platform);
            if (sec) addKeybinding(pcode, commandId, sec, whenRes.text, weight, -s - 1, argsJ.text, source);
        }
    }
}

function pushKbRules(ruleObj, commandId, whenExtra, fallbackWeight, source, label) {
    // ruleObj evaluated under each platform already
    if (!ruleObj || typeof ruleObj !== 'object' || ruleObj === UNKNOWN) return;
    for (const platform of ['win', 'mac']) pushKbForPlatform(ruleObj, commandId, platform, whenExtra, fallbackWeight, source);
}

/** Handles classes extending EditorCommand / EditorAction (registered via registerEditorCommand / registerEditorAction). */
function handleEditorClass(ci, rel, excludedPathReason) {
    const dWin = actionDesc(ci, 'win');
    const dMac = actionDesc(ci, 'mac');
    handleEditorDesc(dWin, dMac, rel, excludedPathReason, ci.name);
}

function handleEditorDesc(dWin, dMac, rel, excludedPathReason, name) {
    if (!dWin || typeof dWin !== 'object' || dWin === UNKNOWN) { noteUnresolved('editor-command', `${name} at ${rel}`, rel); return; }
    const id = dWin.id;
    if (typeof id !== 'string' || !id) { noteUnresolved('editor-command-id', `${name} at ${rel}`, rel); return; }
    if (excludedPathReason) { leaveOut('command', id, excludedPathReason, rel); return; }
    const rid = excludeId(id); if (rid) { leaveOut('command', id, rid, rel); return; }
    const label = dWin.label !== undefined ? dWin.label : dWin.title;
    const labelText = cleanText(titleOf(label));
    mergeCommand(id, labelText, categoryOf(dWin.category), rel);
    const preW = symExpr(dWin.precondition);
    const preM = dMac ? symExpr(dMac.precondition) : preW;
    const preWinText = preW.ok ? preW.text : '';
    const preMacText = preM.ok ? preM.text : preWinText;
    if (!preW.ok && dWin.precondition !== undefined && dWin.precondition !== UNKNOWN) noteUnresolved('editor-precondition', `${id} at ${rel}`, rel);
    for (const platform of ['win', 'mac']) {
        const d = platform === 'win' ? dWin : dMac;
        if (!d || typeof d !== 'object') continue;
        // keybindings from kbOpts
        const kbs = d.kbOpts;
        const kbList = Array.isArray(kbs) ? kbs : (kbs && typeof kbs === 'object' ? [kbs] : []);
        const preText = platform === 'win' ? preWinText : preMacText;
        for (const kb of kbList) {
            if (!kb || typeof kb !== 'object') continue;
            const kw = symExpr(kb.kbExpr);
            if (!kw.ok) { noteUnresolved('keybinding-when', `${id} at ${rel}`, rel); continue; }
            const whenText = kw.text ? combineAnd(kw.text, preText) : preText;
            const rule = { primary: kb.primary, secondary: kb.secondary, win: kb.win, mac: kb.mac, linux: kb.linux, weight: kb.weight, args: kb.args, when: whenText };
            pushKbForPlatform(rule, id, platform, '', ws.globalEnums.KeybindingWeight.EditorContrib || 100, rel);
        }
        // menus from menuOpts (when = item.when, precondition = command.precondition)
        const mos = d.menuOpts;
        const moList = Array.isArray(mos) ? mos : (mos && typeof mos === 'object' ? [mos] : []);
        for (const it of moList) {
            if (!it || typeof it !== 'object') continue;
            const menu = menuIdOf(it.menuId) || 'EditorContext';
            const w = symExpr(it.when);
            if (!w.ok) noteUnresolved('menu-when', `${menu}:${id} at ${rel}`, rel);
            const title = cleanText(titleOf(it.title) || labelText);
            addMenuRecord({ menu, command: id, submenu: '', group: typeof it.group === 'string' ? it.group : '', order: typeof it.order === 'number' ? it.order : 0, whenWin: w.text, whenMac: '', preWin: platform === 'win' ? preText : '', preMac: '', title, alt: '', source: rel });
        }
        // contextMenuOpts (EditorAction.convertOptions: default menuId EditorContext, default title label, when = and(precondition, item.when))
        const cos = d.contextMenuOpts;
        if (cos !== undefined && d.label !== undefined) {
            const coList = Array.isArray(cos) ? cos : (cos && typeof cos === 'object' ? [cos] : []);
            for (const it of coList) {
                if (!it || typeof it !== 'object') continue;
                const menu = menuIdOf(it.menuId) || 'EditorContext';
                const w = symExpr(it.when);
                if (!w.ok) { noteUnresolved('menu-when', `${menu}:${id} at ${rel}`, rel); continue; }
                const whenText = preText ? combineAnd(preText, w.text) : w.text;
                const title = cleanText(titleOf(it.title) || labelText);
                addMenuRecord({ menu, command: id, submenu: '', group: typeof it.group === 'string' ? it.group : '', order: typeof it.order === 'number' ? it.order : 0, whenWin: whenText, whenMac: '', preWin: '', preMac: '', title, alt: '', source: rel });
            }
        }
    }
}

function combineAnd(a, b) {
    const pa = a.trim(), pb = b.trim();
    if (!pa || pa === 'true') return pb;
    if (!pb || pb === 'true') return pa;
    const wrap = (x) => (hasTopLevelOr(x) ? `(${x})` : x);
    return `${wrap(pa)} && ${wrap(pb)}`;
}
function hasTopLevelOr(s) {
    let d = 0;
    for (let i = 0; i < s.length; i++) {
        const c = s[i];
        if (c === '(') d++;
        else if (c === ')') d--;
        else if (d === 0 && c === '|' && s[i + 1] === '|') return true;
    }
    return false;
}

function titleOf(v) {
    if (typeof v === 'string') return v;
    if (v && typeof v === 'object' && typeof v.value === 'string') return v.value;
    if (v && typeof v === 'object' && typeof v.original === 'string') return v.original;
    return '';
}
function categoryOf(v) {
    if (typeof v === 'string') return v;
    if (v && typeof v === 'object' && typeof v.value === 'string') return v.value;
    return '';
}

/** Evaluates an Action2 descriptor (the object passed to super(...)) for a platform. */
function actionDesc(ci, platform) {
    const d = ws.evalClassSuper(ci, platform);
    if (!d || typeof d !== 'object' || d === UNKNOWN) return null;
    return d;
}

function handleAction2(ci, source, rel) {
    const excludedPathReason = excludePath(rel, false);
    // command (win platform is enough for id/title/category)
    const dWin = actionDesc(ci, 'win');
    const dMac = actionDesc(ci, 'mac');
    if (!dWin) { noteUnresolved('action2', `${ci.name} at ${rel}`, rel); return; }
    const id = dWin.id;
    if (typeof id !== 'string' || !id) { noteUnresolved('action2-id', `${ci.name} at ${rel}`, rel); return; }
    if (excludedPathReason) { leaveOut('command', id, excludedPathReason, rel); return; }
    const rId = excludeId(id);
    if (rId) { leaveOut('command', id, rId, rel); return; }
    const title = titleOf(dWin.title);
    const category = categoryOf(dWin.category);
    mergeCommand(id, title, category, rel);
    const preWin = symExpr(dWin.precondition);
    const preMac = dMac ? symExpr(dMac.precondition) : preWin;
    const preWinText = preWin.ok ? preWin.text : '';
    const preMacText = preMac.ok ? preMac.text : preWinText;
    if (!preWin.ok) noteUnresolved('action2-precondition', `${id} at ${rel}`, rel);

    // command palette (f1)
    if (dWin.f1 === true) {
        addMenuRecord({ menu: 'CommandPalette', command: id, submenu: '', group: '', order: 0, whenWin: preWinText, whenMac: preMacText === preWinText ? '' : preMacText, preWin: '', preMac: '', title: '', alt: '', source: rel });
    }
    // menus
    for (const platform of ['win', 'mac']) {
        const d = platform === 'win' ? dWin : dMac;
        if (!d) continue;
        const menuOpt = d.menu;
        const list = Array.isArray(menuOpt) ? menuOpt : (menuOpt && typeof menuOpt === 'object' ? [menuOpt] : []);
        for (const m of list) {
            if (!m || typeof m !== 'object') continue;
            const menu = menuIdOf(m.id);
            if (!menu) { noteUnresolved('action2-menu', `${id} at ${rel}`, rel); continue; }
            const group = typeof m.group === 'string' ? m.group : '';
            let order = typeof m.order === 'number' ? m.order : 0;
            // group may carry @order suffix
            if (group.includes('@')) { const at = group.indexOf('@'); const num = Number(group.slice(at + 1)); if (!Number.isNaN(num)) order = num; }
            const w = symExpr(m.when);
            if (!w.ok) noteUnresolved('action2-menu-when', `${id} at ${rel}`, rel);
            const itemPre = m.precondition === null ? '' : (preWin.ok ? preWin.text : '');
            addMenuRecord({ menu, command: id, submenu: '', group, order, whenWin: w.text, whenMac: '', preWin: itemPre, preMac: '', title: '', alt: '', source: rel });
        }
    }
    // keybinding
    for (const platform of ['win', 'mac']) {
        const d = platform === 'win' ? dWin : dMac;
        if (!d) continue;
        const kbOpt = d.keybinding;
        const list = Array.isArray(kbOpt) ? kbOpt : (kbOpt && typeof kbOpt === 'object' ? [kbOpt] : []);
        for (const kb of list) {
            if (!kb || typeof kb !== 'object') continue;
            const pre = platform === 'win' ? preWinText : preMacText;
            pushKbRules({ ...kb, when: kb.when }, id, pre, ws.globalEnums.KeybindingWeight.BuiltinExtension || 300, rel, id);
        }
    }
}

function extractActionsFromTs(files) {
    for (const abs of files) {
        const text = fs.readFileSync(abs, 'utf8');
        const hasAction = text.includes('registerAction2') || text.includes('registerEditorAction') || text.includes('registerEditorCommand') || text.includes('registerInstantiatedEditorAction') || text.includes('registerMultiEditorAction');
        const hasCommand = text.includes('registerCommand') || text.includes('registerCommandAlias') || text.includes('registerCommandAndKeybindingRule');
        const hasMenu = text.includes('MenuRegistry');
        const hasKb = text.includes('registerKeybindingRule') || text.includes('registerCommandAndKeybindingRule');
        if (!hasAction && !hasCommand && !hasMenu && !hasKb) continue;
        const relPath = path.relative(SRC, abs).replace(/\\/g, '/');
        const pathReason = excludePath(relPath, false);
        if (pathReason) { leaveOut('source-file (actions)', relPath, pathReason, relPath); continue; }
        const f = ws.loadFile(abs);
        const toks = f.toks;
        const rel = f.rel;
        const excludedPathReason = excludePath(rel, false);
        // classes: handle every Action2-like class that has a super({...}) descriptor; only when registered via registerAction2
        const registeredClasses = new Set();
        for (let i = 0; i < toks.length; i++) {
            const t = toks[i];
            if (t.t !== 'id') continue;
            if (t.v === 'registerAction2' && toks[i + 1] && toks[i + 1].v === '(' && !isDeclaration(f, i)) {
                const a = toks[i + 2];
                if (!a) continue;
                if (a.t === 'id' && a.v === 'class') {
                    const { info: ci } = ws.readClass(f, i + 2);
                    if (ci.superArgs.length) {
                        f.classes.set(ci.name, ci);
                        handleAction2(ci, rel, rel);
                    } else {
                        noteUnresolved('action2', `inline class at ${rel}:${lineOf(f, i)}`, rel);
                    }
                } else {
                    const { node } = parseExprAt(toks, i + 2);
                    const v = ws.evalNode(node, { file: f, platform: PLATFORMS.win, ws });
                    if (v && v.__class) {
                        const ci = v.__class;
                        if (!registeredClasses.has(ci)) { registeredClasses.add(ci); handleAction2(ci, rel, rel); }
                    } else {
                        noteUnresolved('action2-class', `${shorten(f.text.slice(f.toks[i + 2].s, f.toks[i + 2].s + 60), 60)} at ${rel}:${lineOf(f, i)}`, rel);
                    }
                }
            }
        }
        // CommandsRegistry.registerCommand / registerCommandAndKeybindingRule / registerCommandAlias / KeybindingsRegistry.registerKeybindingRule / MenuRegistry.*
        for (let i = 0; i < toks.length; i++) {
            const t = toks[i];
            if (t.t !== 'id') continue;
            const nx = toks[i + 1];
            if (!nx || nx.t !== 'p' || nx.v !== '(') continue;
            if (isDeclaration(f, i)) continue;
            if (t.v === 'registerCommand') {
                const prev = toks[i - 1];
                // CommandsRegistry.registerCommand(...) or CommandsRegistry.registerCommandAndKeybindingRule? handled below
                const argNodes = argsOf(f, i);
                if (!argNodes.length) continue;
                const a0 = argNodes[0];
                if (a0.k === 'lit' && typeof a0.v === 'string') {
                    const id = a0.v;
                    if (excludedPathReason) { leaveOut('command', id, excludedPathReason, rel); continue; }
                    const r = excludeId(id); if (r) { leaveOut('command', id, r, rel); continue; }
                    mergeCommand(id, '', '', rel);
                } else {
                    const v = ws.evalNode(a0, { file: f, platform: PLATFORMS.win, ws });
                    if (v && typeof v === 'object' && typeof v.id === 'string') {
                        const id = v.id;
                        if (excludedPathReason) { leaveOut('command', id, excludedPathReason, rel); continue; }
                        const r = excludeId(id); if (r) { leaveOut('command', id, r, rel); continue; }
                        let desc = '';
                        if (v.metadata && typeof v.metadata === 'object') desc = titleOf(v.metadata.description);
                        mergeCommand(id, desc, '', rel);
                    } else if (!(v && typeof v === 'object' && v.__instance)) {
                        noteUnresolved('command', `registerCommand at ${rel}:${lineOf(f, i)}`, rel);
                    }
                }
            } else if (t.v === 'registerCommandAlias' && toks[i - 1] && toks[i - 1].v === '.') {
                const argNodes = argsOf(f, i);
                if (argNodes.length >= 2) {
                    const a = ws.evalNode(argNodes[0], { file: f, platform: PLATFORMS.win, ws });
                    const b = ws.evalNode(argNodes[1], { file: f, platform: PLATFORMS.win, ws });
                    if (typeof a === 'string' && typeof b === 'string') {
                        if (excludedPathReason) { leaveOut('command', a, excludedPathReason, rel); continue; }
                        const r = excludeId(a); if (r) { leaveOut('command', a, r, rel); continue; }
                        aliases.push({ oldId: a, target: b, source: rel });
                    } else noteUnresolved('command-alias', `registerCommandAlias at ${rel}:${lineOf(f, i)}`, rel);
                }
            } else if (t.v === 'registerCommandAndKeybindingRule') {
                const argNodes = argsOf(f, i);
                if (!argNodes.length) continue;
                for (const platform of ['win', 'mac']) {
                    const v = ws.evalNode(argNodes[0], { file: f, platform: PLATFORMS[platform], ws });
                    if (!v || typeof v !== 'object' || v === UNKNOWN) { if (platform === 'win') noteUnresolved('command-and-keybinding', `${rel}:${lineOf(f, i)}`, rel); continue; }
                    if (platform === 'win') {
                        const id = v.id;
                        if (typeof id === 'string') {
                            if (excludedPathReason) { leaveOut('command', id, excludedPathReason, rel); continue; }
                            const r = excludeId(id); if (r) { leaveOut('command', id, r, rel); continue; }
                            let desc = '';
                            if (v.metadata && typeof v.metadata === 'object') desc = titleOf(v.metadata.description);
                            mergeCommand(id, desc, '', rel);
                        } else { noteUnresolved('command-and-keybinding-id', `${rel}:${lineOf(f, i)}`, rel); continue; }
                    }
                    if (typeof v.id === 'string' && !excludeId(v.id) && !excludedPathReason) {
                        pushKbRules(v, v.id, '', ws.globalEnums.KeybindingWeight.EditorContrib || 100, rel, v.id);
                    }
                }
            } else if (t.v === 'registerKeybindingRule') {
                const argNodes = argsOf(f, i);
                if (!argNodes.length) continue;
                for (const platform of ['win', 'mac']) {
                    const v = ws.evalNode(argNodes[0], { file: f, platform: PLATFORMS[platform], ws });
                    if (!v || typeof v !== 'object' || v === UNKNOWN) { if (platform === 'win') noteUnresolved('keybinding-rule', `${rel}:${lineOf(f, i)}`, rel); continue; }
                    if (typeof v.id !== 'string') continue;
                    if (excludedPathReason) { leaveOut('keybinding', v.id, excludedPathReason, rel); continue; }
                    const r = excludeId(v.id); if (r) { leaveOut('keybinding', v.id, r, rel); continue; }
                    pushKbRules(v, v.id, '', ws.globalEnums.KeybindingWeight.EditorContrib || 100, rel, v.id);
                }
            } else if (t.v === 'registerEditorAction' || t.v === 'registerMultiEditorAction') {
                const a = toks[i + 2];
                if (!a) continue;
                if (a.t === 'id' && a.v === 'class') {
                    const { info: ci } = ws.readClass(f, i + 2);
                    handleEditorClass(ci, rel, excludedPathReason);
                } else if (a.t === 'id' && a.v === 'new') {
                    // registerMultiEditorAction(new X(...))
                    const c = toks[i + 3];
                    if (c && c.t === 'id' && c.v === 'class') {
                        const { info: ci } = ws.readClass(f, i + 3);
                        handleEditorClass(ci, rel, excludedPathReason);
                    } else {
                        handleNewEditorCommand(f, i + 3, rel, excludedPathReason);
                    }
                } else {
                    const { node } = parseExprAt(toks, i + 2);
                    const v = ws.evalNode(node, { file: f, platform: PLATFORMS.win, ws });
                    if (v && v.__class) handleEditorClass(v.__class, rel, excludedPathReason);
                    else if (v && v.__instance) handleEditorClass(v.__instance, rel, excludedPathReason);
                    else noteUnresolved('editor-command-class', `${shorten(f.text.slice(f.toks[i + 2].s, f.toks[i + 2].s + 50), 50)} at ${rel}:${lineOf(f, i)}`, rel);
                }
            } else if (t.v === 'registerEditorCommand' || t.v === 'registerInstantiatedEditorAction') {
                const a = toks[i + 2];
                if (!a) continue;
                if (a.t === 'id' && a.v === 'new') {
                    handleNewEditorCommand(f, i + 3, rel, excludedPathReason);
                } else {
                    const { node } = parseExprAt(toks, i + 2);
                    const v = ws.evalNode(node, { file: f, platform: PLATFORMS.win, ws });
                    if (v && v.__instance) handleEditorClass(v.__instance, rel, excludedPathReason);
                    else if (v && v.__class) handleEditorClass(v.__class, rel, excludedPathReason);
                    else noteUnresolved('editor-command', `registerEditorCommand at ${rel}:${lineOf(f, i)}`, rel);
                }
            } else if (t.v === 'appendMenuItem' && toks[i - 1] && toks[i - 1].v === '.') {
                const argNodes = argsOf(f, i);
                if (argNodes.length < 2) continue;
                handleMenuItemCall(f, argNodes[0], argNodes[1], rel, excludedPathReason, lineOf(f, i));
            } else if (t.v === 'appendMenuItems' && toks[i - 1] && toks[i - 1].v === '.') {
                const argNodes = argsOf(f, i);
                if (argNodes.length < 1) continue;
                const v = ws.evalNode(argNodes[0], { file: f, platform: PLATFORMS.win, ws });
                if (Array.isArray(v)) {
                    for (const it of v) {
                        if (!it || typeof it !== 'object' || !it.id || !it.item) continue;
                        const menu = menuIdOf(it.id);
                        if (!menu) { noteUnresolved('menu-batch', `${rel}:${lineOf(f, i)}`, rel); continue; }
                        handleMenuItemValue(menu, it.item, rel, excludedPathReason);
                    }
                } else noteUnresolved('menu-batch', `appendMenuItems at ${rel}:${lineOf(f, i)}`, rel);
            } else if (t.v === 'appendMenuGroup' && toks[i - 1] && toks[i - 1].v === '.') {
                const argNodes = argsOf(f, i);
                if (argNodes.length < 2) continue;
                const mv = ws.evalNode(argNodes[0], { file: f, platform: PLATFORMS.win, ws });
                const gv = ws.evalNode(argNodes[1], { file: f, platform: PLATFORMS.win, ws });
                const menu = menuIdOf(mv);
                if (menu && gv && typeof gv === 'object' && typeof gv.group === 'string') {
                    menuGroups.push({ menu, group: gv.group, title: cleanText(titleOf(gv.title)), order: typeof gv.order === 'number' ? gv.order : 0, source: rel });
                } else noteUnresolved('menu-group', `${rel}:${lineOf(f, i)}`, rel);
            } else if (t.v === 'addCommand' && toks[i - 1] && toks[i - 1].v === '.') {
                // MenuRegistry.addCommand(command) -> implicit CommandPalette entry
                const argNodes = argsOf(f, i);
                if (!argNodes.length) continue;
                const v = ws.evalNode(argNodes[0], { file: f, platform: PLATFORMS.win, ws });
                if (v && typeof v === 'object' && typeof v.id === 'string') {
                    if (!excludeId(v.id) && !excludedPathReason) mergeCommand(v.id, titleOf(v.title), categoryOf(v.category), rel);
                }
            }
        }
    }
}

/** registerEditorCommand(new ClassName(args...)) where the class token is `c = toks[cIdx]`. */
function handleNewEditorCommand(f, cIdx, rel, excludedPathReason) {
    const toks = f.toks;
    const c = toks[cIdx];
    if (!c) return;
    if (c.t === 'id' && c.v === 'class') {
        const { info: ci } = ws.readClass(f, cIdx);
        handleEditorClass(ci, rel, excludedPathReason);
        return;
    }
    // find the call's '(' after the callee (skipping generic arguments)
    let p = cIdx + 1;
    while (p < toks.length) {
        const x = toks[p];
        if (x.t === 'p' && x.v === '(') break;
        if (x.t === 'p' && x.v === '<') { let d = 0; for (; p < toks.length; p++) { const y = toks[p]; if (y.t === 'p' && y.v === '<') d++; else if (y.t === 'p' && y.v === '>') { d--; if (d === 0) { p++; break; } } } continue; }
        if (x.t === 'p' && (x.v === ';' || x.v === ')' || x.v === ',')) break;
        p++;
    }
    let argNodes = [];
    if (toks[p] && toks[p].t === 'p' && toks[p].v === '(') { try { argNodes = parseArgsAt(toks, p); } catch { argNodes = []; } }
    if (argNodes.length) {
        const dWin = ws.evalNode(argNodes[0], { file: f, platform: PLATFORMS.win, ws });
        const dMac = ws.evalNode(argNodes[0], { file: f, platform: PLATFORMS.mac, ws });
        handleEditorDesc(dWin, dMac, rel, excludedPathReason, c.v);
        return;
    }
    // no constructor arguments: the class itself carries the descriptor in super(...)
    if (c.t === 'id') {
        const ci = ws.resolveClassByName(f, c.v);
        if (ci) { handleEditorClass(ci, rel, excludedPathReason); return; }
    }
    noteUnresolved('editor-command', `new ${c.v} at ${rel}:${lineOf(f, cIdx)}`, rel);
}

function handleMenuItemCall(f, menuNode, itemNode, rel, excludedPathReason, line) {
    const mv = ws.evalNode(menuNode, { file: f, platform: PLATFORMS.win, ws });
    const menu = menuIdOf(mv);
    if (!menu) { noteUnresolved('menu', `menu id at ${rel}:${line}`, rel); return; }
    const w = ws.evalNode(itemNode, { file: f, platform: PLATFORMS.win, ws });
    let m = null;
    if (w && typeof w === 'object' && !(w === UNKNOWN)) {
        // platform-specific fields are evaluated again below per platform if needed
        const mac = ws.evalNode(itemNode, { file: f, platform: PLATFORMS.mac, ws });
        m = mac && typeof mac === 'object' ? mac : null;
    }
    handleMenuItemValue(menu, w, rel, excludedPathReason, m);
}

function handleMenuItemValue(menu, itemWin, rel, excludedPathReason, itemMac) {
    if (!itemWin || typeof itemWin !== 'object' || itemWin === UNKNOWN) { noteUnresolved('menu', `item at ${rel}`, rel); return; }
    const get = (v, k) => (v && typeof v === 'object') ? v[k] : undefined;
    const cmdWin = get(itemWin, 'command');
    const cmdMac = get(itemMac, 'command');
    let command = '', submenu = '', title = '', preWin = '', preMac = '', alt = '';
    const cmdDescWin = typeof cmdWin === 'string' ? null : (cmdWin && typeof cmdWin === 'object' ? cmdWin : null);
    const cmdDescMac = typeof cmdMac === 'string' ? null : (cmdMac && typeof cmdMac === 'object' ? cmdMac : null);
    if (typeof cmdWin === 'string') command = cmdWin;
    else if (cmdDescWin) {
        if (typeof cmdDescWin.id === 'string') command = cmdDescWin.id;
        if (cmdDescWin.title !== undefined) title = titleOf(cmdDescWin.title);
        const p = symExpr(cmdDescWin.precondition); if (p.ok) preWin = p.text;
        if (cmdDescMac) { const pm = symExpr(cmdDescMac.precondition); if (pm.ok && pm.text !== preWin) preMac = pm.text; }
        if (cmdDescWin.alt && typeof cmdDescWin.alt === 'object' && typeof cmdDescWin.alt.id === 'string') alt = cmdDescWin.alt.id;
    }
    const sub = get(itemWin, 'submenu');
    if (sub !== undefined) { const sid = menuIdOf(sub); if (sid) submenu = sid; }
    if (!command && !submenu) { noteUnresolved('menu', `item without command/submenu at ${rel}`, rel); return; }
    const idForExclude = command || submenu;
    if (excludedPathReason) { leaveOut('menu', `${menu}:${idForExclude}`, excludedPathReason, rel); return; }
    const r = excludeId(idForExclude); if (r) { leaveOut('menu', `${menu}:${idForExclude}`, r, rel); return; }
    if (submenu) {
        const rs = excludeId(submenu); if (rs) { leaveOut('menu', `${menu}:${submenu}`, rs, rel); return; }
    }
    const group = typeof itemWin.group === 'string' ? itemWin.group : '';
    const order = typeof itemWin.order === 'number' ? itemWin.order : 0;
    const wWin = symExpr(itemWin.when);
    if (!wWin.ok) noteUnresolved('menu-when', `${menu}:${idForExclude} at ${rel}`, rel);
    let wMac = '';
    if (itemMac && typeof itemMac === 'object') {
        const wm = symExpr(itemMac.when);
        if (wm.ok && wm.text !== wWin.text) wMac = wm.text;
    }
    if (submenu && !title) title = titleOf(itemWin.title);
    // submenu item may have title as localized string
    addMenuRecord({ menu, command, submenu, group, order, whenWin: wWin.text, whenMac: wMac, preWin, preMac, title: cleanText(title), alt, source: rel });
}

// ---------------------------------------------------------------------------
// src/vs extraction: context keys
// ---------------------------------------------------------------------------

function extractContextKeys(files) {
    for (const abs of files) {
        let text;
        try { text = fs.readFileSync(abs, 'utf8'); } catch { continue; }
        if (!text.includes('new RawContextKey') && !text.includes('setConstant(')) continue;
        const relPre = path.relative(SRC, abs).replace(/\\/g, '/');
        const pathReason = excludePath(relPre, false);
        if (pathReason) { leaveOut('source-file (context keys)', relPre, pathReason, relPre); continue; }
        const f = ws.loadFile(abs);
        const toks = f.toks;
        const rel = f.rel;
        const excludedPathReason = excludePath(rel, false);
        for (let i = 0; i < toks.length; i++) {
            const t = toks[i];
            if (t.t !== 'id' || t.v !== 'RawContextKey') continue;
            if (!(toks[i - 1] && toks[i - 1].v === 'new')) continue;
            // optional generic <...>
            let j = i + 1;
            let type = '';
            if (toks[j] && toks[j].t === 'p' && toks[j].v === '<') {
                let d = 0;
                const parts = [];
                for (; j < toks.length; j++) {
                    const x = toks[j];
                    if (x.t === 'p') { if (x.v === '<') { d++; if (d === 1) continue; } else if (x.v === '>') { d--; if (d === 0) { j++; break; } } }
                    parts.push(x.v);
                }
                type = parts.join('');
            }
            if (!(toks[j] && toks[j].t === 'p' && toks[j].v === '(')) continue;
            let argNodes;
            try { argNodes = parseArgsAt(toks, j); } catch { continue; }
            if (!argNodes.length) continue;
            const nameV = ws.evalNode(argNodes[0], { file: f, platform: PLATFORMS.win, ws });
            if (typeof nameV !== 'string' || !nameV) { noteUnresolved('contextkey', `RawContextKey at ${rel}:${lineOf(f, i)}`, rel); continue; }
            if (excludedPathReason) { leaveOut('contextkey', nameV, excludedPathReason, rel); continue; }
            const r = excludeId(nameV); if (r) { leaveOut('contextkey', nameV, r, rel); continue; }
            if (contextKeys.has(nameV)) {
                const ex = contextKeys.get(nameV);
                if (!ex.desc) { const d = argNodes[2] ? ws.evalNode(argNodes[2], { file: f, platform: PLATFORMS.win, ws }) : ''; if (typeof d === 'string') ex.desc = cleanText(d); }
                continue;
            }
            const defV = argNodes[1] ? ws.evalNode(argNodes[1], { file: f, platform: PLATFORMS.win, ws }) : undefined;
            const descV = argNodes[2] ? ws.evalNode(argNodes[2], { file: f, platform: PLATFORMS.win, ws }) : '';
            const jd = jsonValue(defV === undefined ? null : defV);
            contextKeys.set(nameV, { type, defaultJSON: jd.unknown ? 'null' : jd.text, desc: typeof descV === 'string' ? cleanText(descV) : '', source: rel });
        }
        // setConstant('name', bool)
        for (let i = 0; i < toks.length; i++) {
            const t = toks[i];
            if (t.t !== 'id' || t.v !== 'setConstant') continue;
            if (!(toks[i + 1] && toks[i + 1].v === '(')) continue;
            const argNodes = argsOf(f, i);
            if (argNodes.length < 2) continue;
            const nameV = ws.evalNode(argNodes[0], { file: f, platform: PLATFORMS.win, ws });
            const valV = ws.evalNode(argNodes[1], { file: f, platform: PLATFORMS.win, ws });
            if (typeof nameV === 'string' && typeof valV === 'boolean') {
                if (excludePath(rel, false)) { leaveOut('contextkey', nameV, excludePath(rel, false), rel); continue; }
                if (!contextKeys.has(nameV)) contextKeys.set(nameV, { type: 'boolean', defaultJSON: JSON.stringify(valV), desc: '', source: rel });
            }
        }
    }
}

// ---------------------------------------------------------------------------
// Run extraction
// ---------------------------------------------------------------------------

console.error('reading built-in extensions...');
if (fs.existsSync(EXT)) {
    const extDirs = fs.readdirSync(EXT, { withFileTypes: true }).filter((e) => e.isDirectory()).map((e) => path.join(EXT, e.name)).sort();
    // first pass: menu key map and submenu titles? menuKeyToId needed inside readExtension -> load first
    loadMenuKeyMap();
    // submenus first so menu titles can resolve
    for (const d of extDirs) {
        const pkg = readJsonSafe(path.join(d, 'package.json'));
        if (!pkg || !pkg.contributes || !Array.isArray(pkg.contributes.submenus)) continue;
        const nls = loadExtNls(d);
        for (const s of pkg.contributes.submenus) if (s && typeof s.id === 'string' && !excludePath(path.basename(d), true) && !excludeId(s.id)) submenuTitles.set(s.id, cleanText(resolveNls(String(s.label || s.title || ''), nls)));
    }
    for (const d of extDirs) readExtension(d);
}

console.error('reading src/vs...');
const tsFiles = listTsFiles(SRC);
extractSettingsFromTs(tsFiles);
console.error('  actions, commands, keybindings, menus...');
extractActionsFromTs(tsFiles);
console.error('  context keys...');
extractContextKeys(tsFiles);

// resolve command alias titles and submenu titles
for (const a of aliases) {
    if (excludeId(a.oldId) || excludeId(a.target)) continue;
    mergeCommand(a.oldId, '', '', a.source, a.target);
}
for (const c of commands.values()) {
    if (c.alias) { const t = commands.get(c.alias); if (t) { if (!c.title) c.title = t.title; if (!c.category) c.category = t.category; } }
}
// fill menu titles: command title from commands table; submenu title from submenuTitles
const allCommands = commands;
for (const m of menuItems) {
    if (m.command) {
        const c = allCommands.get(m.command);
        if (c && c.title) m.title = (c.category ? '' : '') + c.title; // title stored without category; app composes category + ': ' + title
        if (c && c.category) m.category = c.category;
    } else if (m.submenu) {
        if (!m.title) m.title = submenuTitles.get(m.submenu) || '';
    }
}

// ---------------------------------------------------------------------------
// Emit Blood data
// ---------------------------------------------------------------------------

function escapeBlood(s) {
    // In Blood strings `$$` is a literal `$` (a single `$` before `{` starts interpolation).
    return s.replace(/\\/g, '\\\\').replace(/"/g, '\\"').replace(/\n/g, '\\n').replace(/\r/g, '\\r').replace(/\t/g, '\\t').replace(/\$/g, '$$$$');
}
function bloodConst(name, lines) {
    // One string literal per chunk of rows keeps each literal small for the compiler;
    // the Blood side joins the chunks only when that registry is first looked up.
    const chunks = [];
    const CH = 400;
    for (let i = 0; i < lines.length; i += CH) chunks.push(lines.slice(i, i + CH).join('\n'));
    if (chunks.length === 0) chunks.push('');
    const parts = chunks.map((c) => `    v.push("${escapeBlood(c)}".clone())`);
    let out = '';
    out += `pub fn ${name}() -> Vec<str> {\n    let v = Vec.new<str>()\n${parts.join('\n')}\n    v\n}\n`;
    return out;
}
function makeDataFile(header, constDefs) {
    let out = header;
    for (const [name, lines] of constDefs) out += '\n' + bloodConst(name, lines) + '';
    return out;
}

const HEADER = '// GENERATED by mods/registry/tools/extract.mjs from VS Code 1.151.0 source. Do not edit by hand.\n// Ported from VS Code 1.151.0 registries. Copyright (c) Microsoft Corporation. MIT License.\n\nnamespace aorta.registry.data\n\n';

const settingRows = [];
for (const [id, s] of settings) settingRows.push([id, s.type, s.scope, s.def, s.allowed, s.desc, s.platforms || ''].join('\t'));
const commandRows = [];
for (const c of commands.values()) {
    const flags = c.alias ? 'a=' + c.alias : '';
    commandRows.push([c.id, c.title, c.category, c.source, flags].join('\t'));
}
const kbRows = [];
for (const k of keybindings) kbRows.push([k.platform, k.command, k.chord, k.when, String(k.weight), String(k.weight2), k.args, k.source].join('\t'));
const menuRows = [];
const menuGroupsRows = [];
const menuGroupSeen = new Set();
for (const m of menuItems) {
    let group = m.group, order = m.order;
    if (group.includes('@')) { const at = group.indexOf('@'); const num = Number(group.slice(at + 1)); if (!Number.isNaN(num)) { order = num; group = group.slice(0, at); } }
    menuRows.push([m.menu, m.command, m.submenu, group, String(order), m.whenWin, m.whenMac, m.preWin, m.preMac, m.title, m.category || '', m.alt || '', m.source].join('\t'));
}
for (const g of menuGroups) {
    const key = [g.menu, g.group, g.title, g.order].join('\u0001');
    if (menuGroupSeen.has(key)) continue;
    menuGroupSeen.add(key);
    menuGroupsRows.push([g.menu, g.group, g.title, String(g.order), g.source].join('\t'));
}
const ctxRows = [];
for (const name of [...contextKeys.keys()].sort()) { const c = contextKeys.get(name); ctxRows.push([name, c.type, c.defaultJSON, c.desc].join('\t')); }
const overrideRows = overrides.map((o) => [o.key, o.valueJSON, o.source].join('\t'));

const meta = `// GENERATED by mods/registry/tools/extract.mjs. Counts of extracted VS Code 1.151.0 registry entries.
namespace aorta.registry.meta

pub const SETTING_COUNT: u64 = ${settings.size}
pub const COMMAND_COUNT: u64 = ${commands.size}
pub const KEYBINDING_COUNT: u64 = ${keybindings.length}
pub const MENU_ITEM_COUNT: u64 = ${menuRows.length}
pub const MENU_GROUP_COUNT: u64 = ${menuGroupsRows.length}
pub const CONTEXT_KEY_COUNT: u64 = ${ctxRows.length}
pub const DEFAULT_OVERRIDE_COUNT: u64 = ${overrideRows.length}
pub const LEFT_OUT_COUNT: u64 = ${leftOut.length}
`;

const filesToWrite = new Map();
filesToWrite.set('data_settings.blood', makeDataFile(HEADER, [['settings_chunks', settingRows], ['overrides_chunks', overrideRows]]));
filesToWrite.set('data_commands.blood', makeDataFile(HEADER, [['commands_chunks', commandRows]]));
filesToWrite.set('data_keybindings.blood', makeDataFile(HEADER, [['keybindings_chunks', kbRows]]));
filesToWrite.set('data_menus.blood', makeDataFile(HEADER, [['menus_chunks', menuRows], ['menu_groups_chunks', menuGroupsRows]]));
filesToWrite.set('data_contextkeys.blood', makeDataFile(HEADER, [['context_keys_chunks', ctxRows]]));
filesToWrite.set('data_meta.blood', meta);

// LEFT-OUT.md: grouped by kind and reason with every id.
const byKind = new Map();
for (const lo of leftOut) {
    const k = `${lo.kind}\u0001${lo.reason}`;
    if (!byKind.has(k)) byKind.set(k, []);
    byKind.get(k).push(lo);
}
let leftOutMd = `# Left out of the extracted VS Code 1.151.0 registry data\n\nGenerated by \`mods/registry/tools/extract.mjs\`. Entries whose source path, extension or id falls in AI, Microsoft account, telemetry or remote areas are not extracted.\n\n`;
leftOutMd += `Total left out: ${leftOut.length}\n\n`;
leftOutMd += `| Kind | Reason | Count |\n|---|---|---|\n`;
for (const [k, list] of [...byKind.entries()].sort()) {
    const [kind, reason] = k.split('\u0001');
    leftOutMd += `| ${kind} | ${reason} | ${list.length} |\n`;
}
leftOutMd += '\n## Ids\n\n';
for (const [k, list] of [...byKind.entries()].sort()) {
    const [kind, reason] = k.split('\u0001');
    leftOutMd += `### ${kind} — ${reason} (${list.length})\n\n`;
    const ids = [...new Set(list.map((l) => l.id))].sort();
    leftOutMd += ids.map((x) => '`' + x.replace(/`/g, "'") + '`').join(', ') + '\n\n';
}
filesToWrite.set('LEFT-OUT.md', leftOutMd);

const unresolvedByKind = new Map();
for (const u of unresolved) unresolvedByKind.set(u.kind, (unresolvedByKind.get(u.kind) || 0) + 1);
let extractionMd = `# Extraction report\n\nSource: VS Code 1.151.0 (\`${upstream.replace(/\\/g, '/')}\`), read as text only by \`mods/registry/tools/extract.mjs\`.\n\n| Registry | Extracted |\n|---|---|\n`;
extractionMd += `| Settings | ${settings.size} |\n| Default-setting overrides | ${overrideRows.length} |\n| Commands | ${commands.size} |\n| Keybindings (Windows + macOS rows) | ${keybindings.length} |\n| Menu items | ${menuRows.length} |\n| Menu groups | ${menuGroupsRows.length} |\n| Context keys | ${ctxRows.length} |\n| Left out (see LEFT-OUT.md) | ${leftOut.length} |\n`;
extractionMd += `\nKeybinding rows: Windows ${keybindings.filter((k) => k.platform === 'w').length}, macOS ${keybindings.filter((k) => k.platform === 'm').length}.\n`;
extractionMd += `\nItems that could not be resolved statically (dynamic ids, loop variables, helper wrappers):\n\n| Kind | Count |\n|---|---|\n`;
for (const [k, n] of [...unresolvedByKind.entries()].sort()) extractionMd += `| ${k} | ${n} |\n`;
if (unresolved.length) {
    extractionMd += `\nSamples per kind (up to 12, first occurrences):\n\n`;
    const byKind = new Map();
    for (const u of unresolved) { if (!byKind.has(u.kind)) byKind.set(u.kind, []); if (byKind.get(u.kind).length < 12) byKind.get(u.kind).push(u); }
    for (const [k, list] of byKind) {
        extractionMd += `**${k}**\n\n`;
        for (const u of list) extractionMd += `- ${u.what}\n`;
        extractionMd += '\n';
    }
}
filesToWrite.set('EXTRACTION.md', extractionMd);

if (checkOnly) {
    let bad = 0;
    for (const [name, content] of filesToWrite) {
        const p = path.join(OUT_DIR, name);
        const cur = fs.existsSync(p) ? fs.readFileSync(p, 'utf8') : null;
        if (cur !== content) { console.error(`out of date: ${name}`); bad++; }
    }
    console.error(bad === 0 ? 'extraction is up to date' : `${bad} file(s) out of date`);
    process.exit(bad === 0 ? 0 : 1);
}

for (const [name, content] of filesToWrite) fs.writeFileSync(path.join(OUT_DIR, name), content, 'utf8');

// Console summary
console.log(JSON.stringify({
    settings: settings.size, overrides: overrideRows.length, commands: commands.size,
    keybindingsWin: keybindings.filter((k) => k.platform === 'w').length, keybindingsMac: keybindings.filter((k) => k.platform === 'm').length,
    menuItems: menuRows.length, menuGroups: menuGroupsRows.length, contextKeys: ctxRows.length,
    leftOut: leftOut.length, unresolved: unresolved.length,
    leftOutByReason: Object.fromEntries([...new Set(leftOut.map((l) => l.reason))].map((r) => [r, leftOut.filter((l) => l.reason === r).length])),
    unresolvedByKind: Object.fromEntries(unresolvedByKind),
    bytes: Object.fromEntries([...filesToWrite.entries()].map(([n, c]) => [n, Buffer.byteLength(c)])),
}, null, 1));
