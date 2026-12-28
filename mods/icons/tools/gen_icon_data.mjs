// Data conversion: turns the real codicon code-point registry, the real Seti theme JSON and the
// two font files into Blood tables for aorta.icons. No code is copied from upstream; only names,
// code points and theme colours are read. Run from the Aorta repo root:
//   node mods/icons/tools/gen_icon_data.mjs <codicons dist dir> <codiconsLibrary.ts> <codicons.ts> <vs-seti-icon-theme.json> <seti.ttf> <out dir>
import fs from 'node:fs';
import path from 'node:path';

const [distDir, libraryTs, codiconsTs, setiJson, setiTtf, outDir] = process.argv.slice(2);
if (!outDir) { console.error('usage: gen_icon_data.mjs distDir codiconsLibrary.ts codicons.ts vs-seti-icon-theme.json seti.ttf outDir'); process.exit(2); }

// ---------------------------------------------------------------------------------------------
// Minimal TrueType cmap reader (format 4 and 12) so the generator refuses code points the real
// fonts do not contain.
// ---------------------------------------------------------------------------------------------
function cmapCodepoints(file) {
    const b = fs.readFileSync(file);
    const u16 = (o) => b.readUInt16BE(o);
    const u32 = (o) => b.readUInt32BE(o);
    const n = u16(4);
    let cmap = -1;
    for (let i = 0; i < n; i++) {
        const o = 12 + i * 16;
        if (b.toString('ascii', o, o + 4) === 'cmap') cmap = u32(o + 8);
    }
    if (cmap < 0) throw new Error('no cmap in ' + file);
    const nt = u16(cmap + 2);
    const set = new Set();
    for (let i = 0; i < nt; i++) {
        const rec = cmap + 4 + i * 8;
        const off = cmap + u32(rec + 4);
        const fmt = u16(off);
        if (fmt === 4) {
            const segCount = u16(off + 6) / 2;
            const endO = off + 14, startO = endO + segCount * 2 + 2, deltaO = startO + segCount * 2, rangeO = deltaO + segCount * 2;
            for (let s = 0; s < segCount; s++) {
                const end = u16(endO + s * 2), start = u16(startO + s * 2), delta = u16(deltaO + s * 2), ro = u16(rangeO + s * 2);
                if (start === 0xFFFF) continue;
                for (let c = start; c <= end && c !== 0xFFFF; c++) {
                    let g;
                    if (ro === 0) g = (c + delta) & 0xFFFF;
                    else {
                        const gi = rangeO + s * 2 + ro + (c - start) * 2;
                        if (gi + 1 >= b.length) continue;
                        g = u16(gi);
                        if (g !== 0) g = (g + delta) & 0xFFFF;
                    }
                    if (g !== 0) set.add(c);
                }
            }
        } else if (fmt === 12) {
            const groups = u32(off + 12);
            for (let g = 0; g < groups; g++) {
                const go = off + 16 + g * 12;
                const start = u32(go), end = u32(go + 4);
                for (let c = start; c <= end; c++) set.add(c);
            }
        }
    }
    return set;
}

// ---------------------------------------------------------------------------------------------
// Codicons: real code points from src/vs/base/common/codiconsLibrary.ts + codicons.ts.
// ---------------------------------------------------------------------------------------------
function codiconCodePoints() {
    const cps = new Map();
    const re = /register\('([\w-]+)',\s*(?:0x([0-9a-fA-F]+)|'([\w-]+)')\)/g;
    for (const file of [libraryTs, codiconsTs]) {
        const text = fs.readFileSync(file, 'utf8');
        for (const m of text.matchAll(re)) {
            const [, name, hex, alias] = m;
            if (hex !== undefined) cps.set(name, parseInt(hex, 16));
            else if (cps.has(alias)) cps.set(name, cps.get(alias));
        }
    }
    return cps;
}

// Catalogue order of aorta.icons.Icon (indices 0..62); names are the real codicon ids.
const CODICONS = [
    'files', 'search', 'source-control', 'debug-alt', 'extensions', 'gear', 'account',
    'debug-continue', 'debug-pause', 'debug-step-over', 'debug-step-into', 'debug-step-out', 'debug-restart', 'debug-stop', 'debug-start',
    'debug-breakpoint', 'debug-breakpoint-disabled', 'debug-breakpoint-conditional', 'debug-breakpoint-unverified', 'debug-line-by-line',
    'chevron-up', 'chevron-down', 'chevron-left', 'chevron-right', 'close', 'add', 'edit', 'trash', 'refresh', 'collapse-all',
    'split-horizontal', 'ellipsis', 'circle-filled', 'pass-filled', 'circle-large-outline', 'error', 'warning', 'info', 'git-branch',
    'bell', 'terminal', 'new-file', 'new-folder',
    // legacy folder row icons use the real folder codicons
    'folder', 'folder-opened',
];
const LEGACY_FILE_SAMPLES = [
    ['Blood', 'x.blood', ''], ['Js', 'x.js', 'javascript'], ['Ts', 'x.ts', 'typescript'], ['Json', 'x.json', 'json'],
    ['Md', 'x.md', 'markdown'], ['Html', 'x.html', 'html'], ['Css', 'x.css', 'css'], ['Py', 'x.py', 'python'],
    ['C', 'x.c', 'c'], ['Cpp', 'x.cpp', 'cpp'], ['Rs', 'x.rs', 'rust'], ['Go', 'x.go', 'go'],
    ['Toml', 'x.toml', 'toml'], ['Yaml', 'x.yaml', 'yaml'], ['Image', 'x.png', ''], ['Lock', 'x.lock', ''],
    ['Git', '.gitconfig', ''], ['Default', 'x.unknown', ''],
];
// (43 FolderClosed, 44 FolderOpen are the two folder codicons; 45..62 are the Seti samples above.)

// ---------------------------------------------------------------------------------------------
// Seti: translate the lookup of RSCode v1.151.0.5 native/crates/app/src/file_icons.rs
// (Apache-2.0; itself following VS Code's fileIconThemeData.ts / getIconClasses.ts).
// ---------------------------------------------------------------------------------------------
const raw = JSON.parse(fs.readFileSync(setiJson, 'utf8'));
const defIds = Object.keys(raw.iconDefinitions).sort();
const defIndex = new Map(defIds.map((id, i) => [id, i]));
const defs = defIds.map((id) => {
    const d = raw.iconDefinitions[id];
    const fc = d.fontCharacter;
    let ch;
    if (fc.startsWith('\\')) ch = parseInt(fc.slice(1), 16);
    else ch = fc.codePointAt(0);
    let rgb = 0;
    if (d.fontColor && /^#[0-9a-fA-F]{6}/.test(d.fontColor)) rgb = parseInt(d.fontColor.slice(1, 7), 16);
    return { id, ch, rgb };
});

function readSection(sec) {
    const map = (key) => {
        const out = new Map();
        if (sec && sec[key]) for (const [k, v] of Object.entries(sec[key])) if (typeof v === 'string' && defIndex.has(v)) out.set(k.toLowerCase(), defIndex.get(v));
        return out;
    };
    const lang = new Map();
    if (sec && sec.languageIds) for (const [k, v] of Object.entries(sec.languageIds)) if (typeof v === 'string' && defIndex.has(v)) lang.set(k, defIndex.get(v));
    return {
        file: sec && typeof sec.file === 'string' && defIndex.has(sec.file) ? defIndex.get(sec.file) : -1,
        ext: map('fileExtensions'), names: map('fileNames'), lang,
        folder: -1, folderExpanded: -1, rootFolder: -1, rootFolderExpanded: -1,
        folderNames: new Map(), folderNamesExpanded: new Map(), rootFolderNames: new Map(), rootFolderNamesExpanded: new Map(),
    };
}
const base = readSection(raw);
const light = readSection(raw.light);

function nameAndParent(p) {
    const i = p.lastIndexOf('/');
    if (i < 0) return [p, null];
    const dir = p.slice(0, i);
    const j = dir.lastIndexOf('/');
    const parent = j < 0 ? dir : dir.slice(j + 1);
    return [p.slice(i + 1), parent || null];
}
const countDots = (s) => { let n = 0; for (const ch of s) if (ch === '.') n++; return n; };
function named(map, key, parent) {
    const found = [];
    if (map.has(key)) found.push([0, map.get(key)]);
    if (parent !== null && map.has(parent + '/' + key)) found.push([1, map.get(parent + '/' + key)]);
    return found;
}
function definitionId(pathStr, languageId, dark) {
    const p = pathStr.toLowerCase().replace(/\\/g, '/');
    const [name, parent] = nameAndParent(p);
    const candidates = [];
    const sections = dark ? [[base, 0]] : [[base, 0], [light, 1]];
    for (const [sec, qual] of sections) {
        if (sec.file >= 0) candidates.push([2 + qual, sec.file]);
        const lid = (languageId === 'jsonc' && !sec.lang.has('jsonc')) ? 'json' : languageId;
        if (sec.lang.has(lid)) candidates.push([3 + qual, sec.lang.get(lid)]);
        for (let i = 0; i < name.length; i++) {
            if (name[i] !== '.') continue;
            const ext = name.slice(i + 1);
            for (const [extra, def] of named(sec.ext, ext, parent)) candidates.push([4 + countDots(ext) + extra + qual, def]);
        }
        for (const [extra, def] of named(sec.names, name, parent)) candidates.push([5 + countDots(name) + extra + qual, def]);
    }
    let best = -1, bestSpec = -1;
    for (const [spec, def] of candidates) if (def >= 0 && spec >= bestSpec) { bestSpec = spec; best = def; }
    return best;
}

const codicons = codiconCodePoints();
const codiconCps = cmapCodepoints(path.join(distDir, 'codicon.ttf'));
const setiCps = cmapCodepoints(setiTtf);

// symbol_icons.rs: SymbolKinds.toIcon / CompletionItemKinds.toIcon codicon names, in kind order.
const SYMBOL_NAMES = [
    'symbol-file', 'symbol-module', 'symbol-namespace', 'symbol-package', 'symbol-class', 'symbol-method',
    'symbol-property', 'symbol-field', 'symbol-constructor', 'symbol-enum', 'symbol-interface', 'symbol-function',
    'symbol-variable', 'symbol-constant', 'symbol-string', 'symbol-number', 'symbol-boolean', 'symbol-array',
    'symbol-object', 'symbol-key', 'symbol-null', 'symbol-enum-member', 'symbol-struct', 'symbol-event',
    'symbol-operator', 'symbol-type-parameter',
];
const COMPLETION_NAMES = [
    'symbol-method', 'symbol-function', 'symbol-constructor', 'symbol-field', 'symbol-variable', 'symbol-class',
    'symbol-struct', 'symbol-interface', 'symbol-module', 'symbol-property', 'symbol-event', 'symbol-operator',
    'symbol-unit', 'symbol-value', 'symbol-constant', 'symbol-enum', 'symbol-enum-member', 'symbol-keyword',
    'symbol-text', 'symbol-color', 'symbol-file', 'symbol-reference', 'symbol-customcolor', 'symbol-folder',
    'symbol-type-parameter', 'account', 'issues', 'tools', 'symbol-snippet',
];
// symbolIcons.css colour keys -> class: 0 foreground, 1 orange, 2 purple, 3 blue (symbol_icons.rs color_default).
const ORANGE_KEYS = new Set(['symbolIcon.classForeground', 'symbolIcon.enumeratorForeground', 'symbolIcon.eventForeground']);
const PURPLE_KEYS = new Set(['symbolIcon.constructorForeground', 'symbolIcon.functionForeground', 'symbolIcon.methodForeground']);
const BLUE_KEYS = new Set(['symbolIcon.enumeratorMemberForeground', 'symbolIcon.fieldForeground', 'symbolIcon.interfaceForeground', 'symbolIcon.variableForeground']);
function colorKeyOf(name) {
    const map = {
        'symbol-array': 'symbolIcon.arrayForeground', 'symbol-boolean': 'symbolIcon.booleanForeground',
        'symbol-class': 'symbolIcon.classForeground', 'symbol-method': 'symbolIcon.methodForeground',
        'symbol-color': 'symbolIcon.colorForeground', 'symbol-constant': 'symbolIcon.constantForeground',
        'symbol-constructor': 'symbolIcon.constructorForeground', 'symbol-value': 'symbolIcon.enumeratorForeground',
        'symbol-enum': 'symbolIcon.enumeratorForeground', 'symbol-enum-member': 'symbolIcon.enumeratorMemberForeground',
        'symbol-event': 'symbolIcon.eventForeground', 'symbol-field': 'symbolIcon.fieldForeground',
        'symbol-file': 'symbolIcon.fileForeground', 'symbol-folder': 'symbolIcon.folderForeground',
        'symbol-function': 'symbolIcon.functionForeground', 'symbol-interface': 'symbolIcon.interfaceForeground',
        'symbol-key': 'symbolIcon.keyForeground', 'symbol-keyword': 'symbolIcon.keywordForeground',
        'symbol-module': 'symbolIcon.moduleForeground', 'symbol-namespace': 'symbolIcon.namespaceForeground',
        'symbol-null': 'symbolIcon.nullForeground', 'symbol-number': 'symbolIcon.numberForeground',
        'symbol-object': 'symbolIcon.objectForeground', 'symbol-operator': 'symbolIcon.operatorForeground',
        'symbol-package': 'symbolIcon.packageForeground', 'symbol-property': 'symbolIcon.propertyForeground',
        'symbol-reference': 'symbolIcon.referenceForeground', 'symbol-snippet': 'symbolIcon.snippetForeground',
        'symbol-string': 'symbolIcon.stringForeground', 'symbol-struct': 'symbolIcon.structForeground',
        'symbol-text': 'symbolIcon.textForeground', 'symbol-type-parameter': 'symbolIcon.typeParameterForeground',
        'symbol-unit': 'symbolIcon.unitForeground', 'symbol-variable': 'symbolIcon.variableForeground',
    };
    return map[name];
}
function colorClassOf(name) {
    const key = colorKeyOf(name);
    if (!key) return 0;
    if (ORANGE_KEYS.has(key)) return 1;
    if (PURPLE_KEYS.has(key)) return 2;
    if (BLUE_KEYS.has(key)) return 3;
    return 0;
}

// Verify the codicon code points exist in the shipped font.
for (const name of [...CODICONS, ...SYMBOL_NAMES, ...COMPLETION_NAMES]) {
    if (!codicons.has(name)) throw new Error('codicon not registered upstream: ' + name);
    if (!codiconCps.has(codicons.get(name))) throw new Error('codicon code point missing from codicon.ttf: ' + name);
}
// Verify every Seti definition glyph exists in the converted Seti font, and report its mapping.
const setiMissing = defs.filter((d) => !setiCps.has(d.ch));
if (setiMissing.length) throw new Error('Seti glyphs missing from seti.ttf: ' + setiMissing.map((d) => `${d.id}:0x${d.ch.toString(16)}`).join(', '));

// ---------------------------------------------------------------------------------------------
// Emit catalogue.blood
// ---------------------------------------------------------------------------------------------
const iconName = [], iconFace = [], iconCp = [], iconRgb = [], iconDef = [];
for (let i = 0; i < CODICONS.length; i++) {
    iconName.push(CODICONS[i]); iconFace.push(0); iconCp.push(codicons.get(CODICONS[i])); iconRgb.push(0); iconDef.push(0xFFFF);
}
const legacyReport = [];
for (const [variant, sample, lang] of LEGACY_FILE_SAMPLES) {
    const di = definitionId(sample, lang, true);
    if (di < 0) throw new Error('no Seti icon for legacy sample ' + sample);
    const d = defs[di];
    iconName.push(d.id); iconFace.push(1); iconCp.push(d.ch); iconRgb.push(d.rgb); iconDef.push(di);
    legacyReport.push(`${variant} -> ${sample} -> ${d.id} (0x${d.ch.toString(16)}, #${d.rgb.toString(16).padStart(6, '0')})`);
}
if (iconName.length !== 63 || iconFace.length !== 63) throw new Error('catalogue is not 63 entries: ' + iconName.length);
const q = (s) => '"' + s.replace(/\\/g, '\\\\').replace(/"/g, '\\"') + '"';
const hex = (n) => '0x' + n.toString(16).toUpperCase().padStart(4, '0');
let cat = '';
cat += '// Generated by mods/icons/tools/gen_icon_data.mjs. Do not edit by hand.\n';
cat += '// Code points: @vscode/codicons 0.0.46-54 (icons CC BY 4.0, code MIT); Seti theme: vscode-theme-seti\n';
cat += '// (icons from Seti UI, MIT, Copyright (c) 2014 Jesse Weed).\n';
cat += 'namespace aorta.icons\n\n';
cat += '/// Glyph face of each `Icon` variant, in catalogue order: 0 = codicon font, 1 = Seti font.\n';
cat += `pub const ICON_FACE: [u8; 63] = [${iconFace.map((n) => n + 'u8').join(', ')}]\n\n`;
cat += '/// Glyph code point of each `Icon` variant in its face.\n';
cat += `pub const ICON_CP: [u32; 63] = [${iconCp.map((n) => hex(n) + 'u32').join(', ')}]\n\n`;
cat += '/// Seti definition id (file-type variants) or codicon name (chrome and folder variants).\n';
cat += `pub const ICON_NAME: [str; 63] = [${iconName.map(q).join(', ')}]\n\n`;
cat += '/// Suggested Seti colour (0xRRGGBB, dark theme) for file-type variants; 0 for codicons.\n';
cat += `pub const ICON_RGB: [u32; 63] = [${iconRgb.map((n) => '0x' + n.toString(16).toUpperCase().padStart(6, '0') + 'u32').join(', ')}]\n\n`;
cat += '/// Seti definition index for file-type variants; 0xFFFF for codicons.\n';
cat += `pub const ICON_DEF: [u16; 63] = [${iconDef.map((n) => (n === 0xFFFF ? '0xFFFFu16' : n + 'u16')).join(', ')}]\n`;
fs.writeFileSync(path.join(outDir, 'catalogue.blood'), cat);

// ---------------------------------------------------------------------------------------------
// Emit seti_data.blood
// ---------------------------------------------------------------------------------------------
const cmpKey = (a, b) => Buffer.compare(Buffer.from(a, 'utf8'), Buffer.from(b, 'utf8'));
const entriesOf = (map) => [...map.entries()].sort((a, b) => cmpKey(a[0], b[0]));
const emitEntries = (name, map) => {
    const es = entriesOf(map);
    let s = `pub const ${name}: [SetiEntry; ${es.length}] = [\n`;
    for (let i = 0; i < es.length; i += 4) {
        s += '    ' + es.slice(i, i + 4).map(([k, v]) => `SetiEntry { key: ${q(k)}, def: ${v}u16 }`).join(', ') + ',\n';
    }
    s += ']\n';
    if (es.length === 0) s = `pub const ${name}: [SetiEntry; 0] = []\n`;
    return s;
};
let sd = '';
sd += '// Generated by mods/icons/tools/gen_icon_data.mjs from vs-seti-icon-theme.json. Do not edit by hand.\n';
sd += '// Translated from RSCode v1.151.0.5 native/crates/app/src/file_icons.rs (Copyright (c) 2026 Artur Rok, Apache-2.0)\n';
sd += '// and VS Code 1.151.0 fileIconThemeData.ts / getIconClasses.ts. The icon artwork in seti.ttf is\n';
sd += '// Seti UI (Copyright (c) 2014 Jesse Weed, MIT); the theme JSON is vscode-theme-seti (MIT).\n';
sd += 'namespace aorta.icons\n\n';
sd += '/// One Seti icon definition from the theme JSON: `id`, glyph code point and 0xRRGGBB colour (0 = none).\n';
sd += 'pub struct SetiDef { pub id: str, pub ch: u32, pub rgb: u32 }\n\n';
sd += `pub const SETI_DEFS: [SetiDef; ${defs.length}] = [\n`;
for (let i = 0; i < defs.length; i += 2) {
    sd += '    ' + defs.slice(i, i + 2).map((d) => `SetiDef { id: ${q(d.id)}, ch: ${hex(d.ch)}u32, rgb: 0x${d.rgb.toString(16).toUpperCase().padStart(6, '0')}u32 }`).join(', ') + ',\n';
}
sd += ']\n\n';
sd += '/// One association: lowercased file extension / file name, or language id, to a definition index.\n';
sd += '/// Entries are sorted by key bytes for binary search; a key may be `parent/key`.\n';
sd += 'pub struct SetiEntry { pub key: str, pub def: u16 }\n\n';
sd += emitEntries('SETI_EXT', base.ext) + '\n';
sd += emitEntries('SETI_EXT_LIGHT', light.ext) + '\n';
sd += emitEntries('SETI_NAMES', base.names) + '\n';
sd += emitEntries('SETI_NAMES_LIGHT', light.names) + '\n';
sd += emitEntries('SETI_LANG', base.lang) + '\n';
sd += emitEntries('SETI_LANG_LIGHT', light.lang) + '\n';
sd += `pub const SETI_FILE: u16 = ${base.file >= 0 ? base.file + 'u16' : '0xFFFFu16'}\n`;
sd += `pub const SETI_FILE_LIGHT: u16 = ${light.file >= 0 ? light.file + 'u16' : '0xFFFFu16'}\n`;
sd += `pub const SETI_DEF_COUNT: u64 = ${defs.length}u64\n`;
sd += '/// Definition indices for the go.mod / go.sum rule in seti.blood (0xFFFF when absent).\n';
sd += `pub const SETI_GO_DEF: u16 = ${defIndex.has('_go') ? defIndex.get('_go') + 'u16' : '0xFFFFu16'}\n`;
sd += `pub const SETI_GO_LIGHT_DEF: u16 = ${defIndex.has('_go_light') ? defIndex.get('_go_light') + 'u16' : '0xFFFFu16'}\n`;
fs.writeFileSync(path.join(outDir, 'seti_data.blood'), sd);

// ---------------------------------------------------------------------------------------------
// Emit symbol_data.blood (symbol_icons.rs: SymbolKinds / CompletionItemKinds -> codicon + colour)
// ---------------------------------------------------------------------------------------------
let sy = '';
sy += '// Generated by mods/icons/tools/gen_icon_data.mjs. Do not edit by hand.\n';
sy += '// Translated from RSCode v1.151.0.5 native/crates/app/src/symbol_icons.rs (Copyright (c) 2026 Artur Rok,\n';
sy += '// Apache License 2.0, modified) and VS Code 1.151.0 symbolIcons.ts / symbolIcons.css / suggestWidget.ts.\n';
sy += 'namespace aorta.icons\n\n';
sy += '/// Codicon code point in `FACE_CODICON` for each SymbolKind 0..25 (`SymbolKinds.toIcon`).\n';
sy += `pub const SYMBOL_CP: [u32; ${SYMBOL_NAMES.length}] = [${SYMBOL_NAMES.map((n) => hex(codicons.get(n)) + 'u32').join(', ')}]\n\n`;
sy += '/// Colour class of each SymbolKind when drawn as a symbol icon: 0 foreground, 1 orange, 2 purple, 3 blue.\n';
sy += `pub const SYMBOL_CLASS: [u8; ${SYMBOL_NAMES.length}] = [${SYMBOL_NAMES.map((n) => colorClassOf(n) + 'u8').join(', ')}]\n\n`;
sy += '/// Codicon code point in `FACE_CODICON` for each CompletionItemKind 0..28 (`CompletionItemKinds.toIcon`).\n';
sy += `pub const COMPLETION_CP: [u32; ${COMPLETION_NAMES.length}] = [${COMPLETION_NAMES.map((n) => hex(codicons.get(n)) + 'u32').join(', ')}]\n\n`;
sy += '/// Colour class of each CompletionItemKind (same classes as SYMBOL_CLASS; the colour key comes from CompletionItemKinds.toIcon).\n';
sy += `pub const COMPLETION_CLASS: [u8; ${COMPLETION_NAMES.length}] = [${COMPLETION_NAMES.map((n) => colorClassOf(n) + 'u8').join(', ')}]\n`;
fs.writeFileSync(path.join(outDir, 'symbol_data.blood'), sy);
console.log(`symbols: 26 kinds, completions: 29 kinds (all codicon names in codicon.ttf)`);
console.log(`codicons: ${CODICONS.length} names checked against codicon.ttf (${codiconCps.size} mapped code points)`);
console.log(`seti defs: ${defs.length}, ext ${base.ext.size}/${light.ext.size}, names ${base.names.size}/${light.names.size}, lang ${base.lang.size}/${light.lang.size}, file ${base.file}/${light.file}`);
console.log(`seti.ttf: ${setiCps.size} mapped code points, every definition glyph present`);
console.log('legacy file-type variants:\n  ' + legacyReport.join('\n  '));
