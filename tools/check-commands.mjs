#!/usr/bin/env node
// Verifies that app palette command entries in app/palette.blood are unique,
// all dispatched in App.run_command, and that no orphan command IDs exist.

import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const here = path.dirname(fileURLToPath(import.meta.url));
const defaultFile = path.resolve(here, "..", "app", "palette.blood");
const targetFile = process.argv[2] ? path.resolve(process.argv[2]) : defaultFile;

function extractFunctionBody(source, fnSignature) {
  const start = source.indexOf(fnSignature);
  if (start === -1) {
    throw new Error(`Could not find ${fnSignature}`);
  }
  // Skip any `needs { ... }` clause in the signature before the function body.
  let openBrace = source.indexOf("{", start);
  const needsMatch = source.slice(start, openBrace).match(/\bneeds\s*$/);
  if (needsMatch) {
    const needsClose = source.indexOf("}", openBrace);
    if (needsClose === -1) {
      throw new Error(`Could not find closing brace for needs clause of ${fnSignature}`);
    }
    openBrace = source.indexOf("{", needsClose + 1);
  }
  if (openBrace === -1) {
    throw new Error(`Could not find opening brace for ${fnSignature}`);
  }
  let depth = 0;
  let inString = false;
  let escaped = false;
  for (let i = openBrace; i < source.length; i++) {
    const ch = source[i];
    if (inString) {
      if (escaped) {
        escaped = false;
      } else if (ch === "\\") {
        escaped = true;
      } else if (ch === "\"") {
        inString = false;
      }
      continue;
    }
    if (ch === "\"") {
      inString = true;
      continue;
    }
    if (ch === "{") depth++;
    else if (ch === "}") {
      depth--;
      if (depth === 0) {
        return source.slice(openBrace + 1, i);
      }
    }
  }
  throw new Error(`Unclosed brace in ${fnSignature}`);
}

function parsePaletteIds(body) {
  const ids = [];
  const re = /Command\s*\{[^}]*\bid\s*:\s*"([^"]+)"/g;
  let m;
  while ((m = re.exec(body)) !== null) {
    ids.push(m[1]);
  }
  return ids;
}

function topLevelMatchArms(matchBody) {
  // Only inspect top-level match arms (depth === 0). Each arm is the list of string
  // literal ids it matches, so aliases can be recognised as extra ids sharing an arm
  // with a palette command.
  const arms = [];
  const lines = matchBody.split(/\r?\n/);
  let armDepth = 0;
  for (const line of lines) {
    if (armDepth === 0) {
      const arrowIdx = line.indexOf("=>");
      if (arrowIdx !== -1) {
        const pattern = line.slice(0, arrowIdx);
        const strRe = /"([^"]+)"/g;
        const ids = [];
        let m;
        while ((m = strRe.exec(pattern)) !== null) {
          ids.push(m[1]);
        }
        if (ids.length > 0) arms.push(ids);
      }
    }
    let lineInStr = false;
    let lineEsc = false;
    for (let i = 0; i < line.length; i++) {
      const ch = line[i];
      if (lineInStr) {
        if (lineEsc) lineEsc = false;
        else if (ch === "\\") lineEsc = true;
        else if (ch === "\"") lineInStr = false;
        continue;
      }
      if (ch === "\"") lineInStr = true;
      else if (ch === "{") armDepth++;
      else if (ch === "}") armDepth--;
    }
  }
  return arms;
}

function parseDispatchedArms(body) {
  // Inspect every `match id { ... }` block. A block assigned to a local helper
  // (`let handled = match id { ... }`) holds alias ids that are dispatched before the
  // primary `match id { ... }` table; those aliases are valid handlers but are not
  // required to be palette entries. A standalone `match id { ... }` is primary dispatch.
  // Returns { primary, aliases }, each a list of arms (string[] of ids).
  const primary = [];
  const aliases = [];
  const re = /\bmatch\s+id\s*\{/g;
  let m;
  while ((m = re.exec(body)) !== null) {
    const openBrace = body.indexOf("{", m.index);
    if (openBrace === -1) {
      throw new Error("Could not find opening brace for 'match id'");
    }
    let depth = 0;
    let inString = false;
    let escaped = false;
    let matchBody = null;
    let end = -1;
    for (let i = openBrace; i < body.length; i++) {
      const ch = body[i];
      if (inString) {
        if (escaped) {
          escaped = false;
        } else if (ch === "\\") {
          escaped = true;
        } else if (ch === "\"") {
          inString = false;
        }
        continue;
      }
      if (ch === "\"") {
        inString = true;
        continue;
      }
      if (ch === "{") depth++;
      else if (ch === "}") {
        depth--;
        if (depth === 0) {
          matchBody = body.slice(openBrace + 1, i);
          end = i;
          break;
        }
      }
    }
    if (matchBody === null) {
      throw new Error("Unclosed brace in 'match id'");
    }
    const arms = topLevelMatchArms(matchBody);
    const lineStart = body.lastIndexOf("\n", m.index) + 1;
    const prefix = body.slice(lineStart, m.index);
    if (/=\s*$/.test(prefix)) aliases.push(...arms);
    else primary.push(...arms);
    re.lastIndex = end + 1;
  }
  if (primary.length === 0 && aliases.length === 0) {
    throw new Error("Could not find 'match id' in App.run_command");
  }
  return { primary, aliases };
}

const source = fs.readFileSync(targetFile, "utf8");
const commandsBody = extractFunctionBody(source, "pub fn app_commands()");
const runBody = extractFunctionBody(source, "pub fn App.run_command(");

const paletteIds = parsePaletteIds(commandsBody);
const runDispatch = parseDispatchedArms(runBody);
const dispatchedIds = [...runDispatch.primary, ...runDispatch.aliases].flat();

const seenPalette = new Set();
const duplicatePalette = [];
for (const id of paletteIds) {
  if (seenPalette.has(id)) duplicatePalette.push(id);
  seenPalette.add(id);
}

const seenDispatched = new Set();
const duplicateDispatched = [];
for (const id of dispatchedIds) {
  if (seenDispatched.has(id)) duplicateDispatched.push(id);
  seenDispatched.add(id);
}

// run_command first offers every id to Buffer.textops_command (app/textops.blood). Its arms count as
// handlers while that call is there; their extra alias ids are not palette entries, so not orphans.
const handled = new Set(seenDispatched);
if (runBody.includes(".textops_command(id)")) {
  const textops = fs.readFileSync(path.resolve(here, "..", "app", "textops.blood"), "utf8");
  const textopsDispatch = parseDispatchedArms(extractFunctionBody(textops, "pub fn Buffer.textops_command("));
  for (const arm of [...textopsDispatch.primary, ...textopsDispatch.aliases]) {
    for (const id of arm) handled.add(id);
  }
}

// In the primary dispatch table an id that is not a palette entry is an alias only when it
// shares its arm with at least one palette command (e.g. "editor.action.insertSnippet" |
// "editor.action.showSnippets"). An arm made only of unknown ids is an orphan.
const orphanDispatch = [];
for (const arm of runDispatch.primary) {
  if (arm.some((id) => seenPalette.has(id))) continue;
  for (const id of arm) {
    if (!seenPalette.has(id) && !orphanDispatch.includes(id)) orphanDispatch.push(id);
  }
}

const missingDispatch = [...seenPalette].filter((id) => !handled.has(id));

const errors = [];
if (paletteIds.length === 0) {
  errors.push("No palette command entries found in app_commands().");
}
if (duplicatePalette.length > 0) {
  errors.push(`Duplicate palette command IDs: ${duplicatePalette.join(", ")}`);
}
if (duplicateDispatched.length > 0) {
  errors.push(`Duplicate dispatched command IDs: ${duplicateDispatched.join(", ")}`);
}
if (missingDispatch.length > 0) {
  errors.push(`Palette commands not dispatched in App.run_command: ${missingDispatch.join(", ")}`);
}
if (orphanDispatch.length > 0) {
  errors.push(`Orphan command IDs in App.run_command (not in app_commands): ${orphanDispatch.join(", ")}`);
}

if (errors.length > 0) {
  console.error(`Command check failed for ${targetFile}:`);
  for (const err of errors) {
    console.error(`  - ${err}`);
  }
  process.exit(1);
}

console.log(`OK: ${paletteIds.length} palette commands are unique and dispatched with no orphans (${targetFile}).`);
