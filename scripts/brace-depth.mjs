#!/usr/bin/env node
/**
 * Reports the brace depth of an ArkTS/TS source file so a structural break can be
 * located exactly rather than guessed at from the compiler's error list.
 *
 * Why this exists: when a brace goes missing, ArkTS reports the symptom
 * everywhere. Damage to one line of PlayerPage.ets produced 348
 * `arkts-no-standalone-this` errors in one attempt and a 968-error run in
 * another, because the parser re-interprets the whole rest of the file once the
 * struct closes early. The error count and even the error text describe the
 * fallout, not the fault. The depth trace does describe the fault: the first line
 * whose depth is not what the surrounding code implies is the line to look at.
 *
 * This file's indentation is not a reliable guide either — the closing brace of a
 * @Builder method sits at the same indent as the `@Builder` keyword, and chained
 * properties are indented two spaces less than their parent block — so reading
 * the nesting by eye is exactly the move that caused the damage. Compute it.
 *
 * Usage:
 *   node scripts/brace-depth.mjs <file>             summary
 *   node scripts/brace-depth.mjs <file> --trace     full per-line trace
 *   node scripts/brace-depth.mjs <file> --around N  trace 25 lines either side of N
 *
 * `analyzeBraces` is exported so verify-v4-3-controls.mjs can assert that the
 * player page is balanced, which turns a two-hour diagnosis into a failed line.
 *
 * Braces inside string literals, template literals and comments are ignored: this
 * project builds strings like `-${formatPlaybackTime(remainingMs)} / ...` and
 * documents options in block comments, and counting those would report phantom
 * imbalance.
 */

import { readFileSync } from 'node:fs';
import { pathToFileURL } from 'node:url';

/**
 * Strips comments and string contents from one line, carrying the "still inside a
 * block comment / template literal" state across lines.
 */
function strip(line, state) {
  let out = '';
  let i = 0;
  while (i < line.length) {
    const ch = line[i];
    const next = line[i + 1];

    if (state.blockComment) {
      if (ch === '*' && next === '/') {
        state.blockComment = false;
        i += 2;
      } else i += 1;
      continue;
    }
    if (state.template) {
      if (ch === '\\') {
        i += 2;
        continue;
      }
      if (ch === '`') {
        state.template = false;
        i += 1;
        continue;
      }
      // A ${ } hole inside a template can contain real braces; keep those.
      if (ch === '$' && next === '{') {
        state.templateHoles += 1;
        out += '{';
        i += 2;
        continue;
      }
      if (ch === '}' && state.templateHoles > 0) {
        state.templateHoles -= 1;
        out += '}';
        i += 1;
        continue;
      }
      i += 1;
      continue;
    }

    if (ch === '/' && next === '*') {
      state.blockComment = true;
      i += 2;
      continue;
    }
    if (ch === '/' && next === '/') break;
    if (ch === '`') {
      state.template = true;
      i += 1;
      continue;
    }
    if (ch === "'" || ch === '"') {
      const quote = ch;
      i += 1;
      while (i < line.length && line[i] !== quote) {
        if (line[i] === '\\') i += 1;
        i += 1;
      }
      i += 1;
      continue;
    }
    out += ch;
    i += 1;
  }
  return out;
}

/**
 * @returns {{ depths: Array<{line: number, before: number, after: number, text: string}>,
 *             finalDepth: number, firstNegativeLine: number|null }}
 */
export function analyzeBraces(text) {
  const lines = text.split(/\r?\n/);
  const state = { blockComment: false, template: false, templateHoles: 0 };
  const depths = [];
  let depth = 0;
  let firstNegativeLine = null;

  for (let n = 0; n < lines.length; n += 1) {
    const code = strip(lines[n], state);
    const before = depth;
    for (const ch of code) {
      if (ch === '{') depth += 1;
      else if (ch === '}') depth -= 1;
    }
    depths.push({ line: n + 1, before, after: depth, text: lines[n] });
    if (depth < 0 && firstNegativeLine === null) firstNegativeLine = n + 1;
  }

  return { depths, finalDepth: depth, firstNegativeLine };
}

const isMain = process.argv[1] !== undefined && import.meta.url === pathToFileURL(process.argv[1]).href;

if (isMain) {
  const file = process.argv[2];
  if (!file) {
    console.error('usage: node scripts/brace-depth.mjs <file> [--trace | --around N]');
    process.exit(2);
  }
  const argv = process.argv.slice(3);
  const { depths, finalDepth, firstNegativeLine } = analyzeBraces(readFileSync(file, 'utf8'));

  const show = (entry) => {
    const marker = entry.before === entry.after ? '  ' : ' *';
    console.log(`${marker} ${String(entry.line).padStart(5)}  ${entry.before}->${entry.after}  ${entry.text.trimEnd()}`);
  };

  if (argv.includes('--trace')) {
    depths.forEach(show);
  } else {
    const at = argv.indexOf('--around');
    if (at !== -1) {
      const centre = Number(argv[at + 1]);
      depths.slice(Math.max(0, centre - 25), Math.min(depths.length, centre + 25)).forEach(show);
    }
  }

  console.log(`\n${file}`);
  console.log(`lines: ${depths.length}`);
  console.log(`final depth: ${finalDepth}${finalDepth === 0 ? ' (balanced)' : '  <-- UNBALANCED'}`);
  console.log(`first negative depth at line: ${firstNegativeLine === null ? 'none' : firstNegativeLine}`);
  if (firstNegativeLine !== null) {
    console.log('note: a negative dip means a block was closed before it was opened;');
    console.log('      the fault is at or just before that line, not where the parser complained.');
  }

  process.exit(finalDepth === 0 && firstNegativeLine === null ? 0 : 1);
}
