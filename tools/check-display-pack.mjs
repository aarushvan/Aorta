#!/usr/bin/env node
// Translator-side checker for Aorta display language packs (Welcome page and menus).
// Reads only the pack files passed on the command line; no dependencies,
// no network, no editor/runtime I/O.
//
// Contract source: docs/DISPLAY-LANGUAGE.md and app/display_language.blood
// (DISPLAY_PACK_KEYS / display_pack_labels / read_display_pack). Keep LABELS
// below as the single key list for this checker, in the same order as
// DISPLAY_PACK_KEYS, and update both plus the docs when adding or renaming keys.

import fs from "node:fs";

const PACK_LIMIT_BYTES = 16_384;
const LABEL_LIMIT_BYTES = 240;

// Keep in sync with DISPLAY_PACK_KEYS in app/display_language.blood, the English
// defaults in mods/welcome/views.blood and mods/welcome/model.blood, the top-level
// menu captions in app/look_adapter.blood, and the frame/context menu captions in
// app/frame.blood.
const LABELS = [
  // Welcome page (mods/welcome).
  ["subtitle", "A fast, small code editor"],
  ["start", "Start"],
  ["newFile", "New File..."],
  ["openFile", "Open File..."],
  ["openFolder", "Open Folder..."],
  ["gitClone", "Clone Git Repository..."],
  ["recent", "Recent"],
  ["walkthroughs", "Walkthroughs"],
  ["showOnStartup", "Show welcome page on startup"],
  // Top-level title bar menus (app/look_adapter.blood).
  ["menu.file", "File"],
  ["menu.edit", "Edit"],
  ["menu.selection", "Selection"],
  ["menu.view", "View"],
  ["menu.go", "Go"],
  ["menu.run", "Run"],
  ["menu.terminal", "Terminal"],
  ["menu.help", "Help"],
  // Frame, context, layout and activity menus (app/frame.blood).
  ["menu.startDebugging", "Start Debugging"],
  ["menu.openConfigurations", "Open Configurations"],
  ["menu.addConfiguration", "Add Configuration..."],
  ["menu.removeAllBreakpoints", "Remove All Breakpoints"],
  ["menu.cut", "Cut"],
  ["menu.copy", "Copy"],
  ["menu.paste", "Paste"],
  ["menu.selectAll", "Select All"],
  ["menu.find", "Find"],
  ["menu.replace", "Replace"],
  ["menu.commandPalette", "Command Palette..."],
  ["menu.closeEditor", "Close Editor"],
  ["menu.selectForCompare", "Select for Compare"],
  ["menu.compareWithSelected", "Compare with Selected"],
  ["menu.compareWithSaved", "Compare with Saved"],
  ["menu.primarySideBar", "Primary Side Bar"],
  ["menu.panel", "Panel"],
  ["menu.fullScreen", "Full Screen"],
  ["menu.settings", "Settings"],
  ["menu.keyboardShortcuts", "Keyboard Shortcuts"],
  ["menu.colorTheme", "Color Theme"],
];
const FALLBACKS = new Map(LABELS);

function parseJsonError(text, message) {
  // Node versions report either "at position N" (with "line L column C" on newer
  // releases) or a trailing "line L column C" in the JSON.parse message.
  const lineColumn = message.match(/line (\d+) column (\d+)/);
  if (lineColumn) return `line ${lineColumn[1]}, column ${lineColumn[2]}`;
  const position = message.match(/at position (\d+)/);
  if (position) {
    const offset = Math.min(Number(position[1]), text.length);
    let line = 1;
    let lineStart = 0;
    for (let i = 0; i < offset; i++) {
      if (text.charCodeAt(i) === 10) {
        line++;
        lineStart = i + 1;
      }
    }
    return `line ${line}, column ${offset - lineStart + 1}`;
  }
  return "";
}

function labelProblem(raw) {
  const label = raw.trim();
  if (label.length === 0) return "empty after trimming whitespace";
  const bytes = Buffer.byteLength(label, "utf8");
  if (bytes > LABEL_LIMIT_BYTES) {
    return `${bytes} UTF-8 bytes after trimming; limit is ${LABEL_LIMIT_BYTES}`;
  }
  for (let i = 0; i < label.length; i++) {
    const code = label.charCodeAt(i);
    if (code < 32 || code === 127) {
      return `contains control character U+${code.toString(16).toUpperCase().padStart(4, "0")}`;
    }
  }
  return null;
}

function checkPack(file) {
  const result = { file, errors: [], fallback: [], translated: 0 };

  let bytes;
  try {
    bytes = fs.readFileSync(file);
  } catch (err) {
    result.errors.push(`cannot read file: ${err.message}`);
    return result;
  }

  if (bytes.length > PACK_LIMIT_BYTES) {
    result.errors.push(
      `file is ${bytes.length} bytes; Aorta ignores packs over ${PACK_LIMIT_BYTES} bytes`,
    );
    return result;
  }

  let text;
  try {
    text = new TextDecoder("utf-8", { fatal: true }).decode(bytes);
  } catch {
    result.errors.push(
      "file is not valid UTF-8; Aorta rejects the whole pack (check for Latin-1/Windows-1252 saves)",
    );
    return result;
  }

  let parsed;
  try {
    parsed = JSON.parse(text);
  } catch (err) {
    const where = parseJsonError(text, err.message);
    result.errors.push(`malformed JSON${where ? ` at ${where}` : ""}: ${err.message}`);
    return result;
  }

  if (parsed === null || typeof parsed !== "object" || Array.isArray(parsed)) {
    result.errors.push("top level must be a JSON object");
    return result;
  }

  const usable = new Set();
  for (const [key, value] of Object.entries(parsed)) {
    if (!FALLBACKS.has(key)) {
      result.errors.push(
        `unknown key ${JSON.stringify(key)}; expected one of: ${LABELS.map(([k]) => k).join(", ")}`,
      );
      continue;
    }
    if (typeof value !== "string") {
      result.errors.push(`${JSON.stringify(key)} must be a string, found ${typeof value}`);
      continue;
    }
    const problem = labelProblem(value);
    if (problem !== null) {
      result.errors.push(`${JSON.stringify(key)} is invalid: ${problem}`);
      continue;
    }
    usable.add(key);
  }

  for (const [key, english] of LABELS) {
    if (!usable.has(key)) result.fallback.push(`${key} (${JSON.stringify(english)})`);
  }
  result.translated = usable.size;
  return result;
}

function usage() {
  process.stdout.write(
    [
      "Usage: node tools/check-display-pack.mjs <pack.json> [more packs...]",
      "",
      "Checks display language packs against Aorta's contract:",
      `  - UTF-8 JSON object, at most ${PACK_LIMIT_BYTES} bytes`,
      `  - only the ${LABELS.length} supported Welcome and menu keys; unknown keys are errors`,
      `  - each label is a string, 1..${LABEL_LIMIT_BYTES} UTF-8 bytes after trimming, with no control bytes`,
      "  - missing or invalid labels fall back to English (reported, not an error)",
      "",
      "Exit status: 0 if all packs are usable, 1 if any has errors, 2 on usage error.",
      "",
    ].join("\n"),
  );
}

const args = process.argv.slice(2);
if (args.includes("-h") || args.includes("--help")) {
  usage();
  process.exit(0);
}
const files = args[0] === "--" ? args.slice(1) : args;
if (files.length === 0 || files.some((f) => f.startsWith("--"))) {
  usage();
  process.exit(2);
}

let failed = false;
for (const [index, file] of files.entries()) {
  const r = checkPack(file);
  if (index > 0) process.stdout.write("\n");
  process.stdout.write(`${r.file}: ${r.errors.length === 0 ? "ok" : "FAILED"}\n`);
  for (const error of r.errors) process.stdout.write(`  error: ${error}\n`);
  const fallbackNote = r.fallback.length
    ? `; using English fallback for: ${r.fallback.join(", ")}`
    : "";
  process.stdout.write(`  coverage: ${r.translated}/${LABELS.length} labels translated${fallbackNote}\n`);
  if (r.errors.length > 0) failed = true;
}
process.exit(failed ? 1 : 0);
