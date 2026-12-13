/**
 * Maintenance helper: audits every SHA-256 baseline literal that appears in the
 * verify-*.mjs protection scripts against the files that actually exist now.
 *
 * Protection scripts pin critical files by content hash. Any legitimate refactor
 * invalidates those pins, and because each script pins a different subset it is
 * easy to re-baseline the script that fails loudly while missing a stale pin in
 * another script. This helper reports all of them at once.
 *
 * A hash that matches no file in the tree is reported as stale. Artifact hashes
 * (signed HAP builds, device dumps) legitimately match nothing and can be
 * allow-listed by passing them as arguments.
 *
 * Usage: node scripts/verify-hash-audit.mjs [allow-listed-hash ...]
 */
import { createHash } from 'node:crypto';
import { readFileSync, readdirSync, statSync } from 'node:fs';
import { join, relative, sep } from 'node:path';

const ROOT = process.cwd();
const SCRIPT_DIR = join(ROOT, 'scripts');
const SKIP_DIRS = new Set(['.git', 'build', 'oh_modules', 'node_modules', '.hvigor', '.idea']);

function walk(dir, out) {
  for (const name of readdirSync(dir)) {
    if (SKIP_DIRS.has(name)) continue;
    const full = join(dir, name);
    const info = statSync(full);
    if (info.isDirectory()) walk(full, out);
    else out.push(full);
  }
  return out;
}

const files = walk(ROOT, []);
const hashesByFile = new Map();
for (const file of files) {
  let digest;
  try {
    digest = createHash('sha256').update(readFileSync(file)).digest('hex').toUpperCase();
  } catch {
    continue;
  }
  if (!hashesByFile.has(digest)) hashesByFile.set(digest, []);
  hashesByFile.get(digest).push(relative(ROOT, file).split(sep).join('/'));
}

const allow = new Set(process.argv.slice(2).map((value) => value.toUpperCase()));
const scripts = readdirSync(SCRIPT_DIR).filter((name) => name.endsWith('.mjs'));
let stale = 0;

for (const name of scripts) {
  const text = readFileSync(join(SCRIPT_DIR, name), 'utf8');
  const found = text.match(/\b[0-9A-Fa-f]{64}\b/g) ?? [];
  const unique = [...new Set(found.map((value) => value.toUpperCase()))];
  const unresolved = unique.filter((hash) => !hashesByFile.has(hash) && !allow.has(hash));
  if (unresolved.length === 0) continue;
  stale += unresolved.length;
  console.log(`${name}:`);
  for (const hash of unresolved) {
    console.log(`  STALE ${hash}  (matches no file in the tree)`);
  }
}

console.log(stale === 0
  ? 'HASH AUDIT OK: every baseline resolves to a file in the tree.'
  : `HASH AUDIT FAILED: ${stale} stale baseline(s).`);
process.exit(stale === 0 ? 0 : 1);
