#!/usr/bin/env node
/**
 * Reads a `uitest dumpLayout` JSON dump and prints a readable outline of the
 * nodes that carry information, so a device pass can be reasoned about without
 * opening a 100 kB one-line JSON by hand.
 *
 * Usage:
 *   node scripts/inspect-layout.mjs <dump.json> [--all] [--text <substr>] [--type <type>]
 *
 * Facts about the schema that this tool exists to work around, all established
 * on the MRDI-W10 tablet (2800x1840, 2.125 px/vp):
 *
 *   - `bounds` is the *content box* after every ancestor's clip, so a node that
 *     looks truncated is usually just clipped, not mis-laid-out. `origBounds` is
 *     the real boundary and is the one to measure against.
 *   - `accessibilityText` is NOT exported. A control that only sets
 *     `.accessibilityText()` shows up with an empty `text` and empty
 *     `description`, so it cannot be found by name — find it by geometry or by
 *     `originalText` instead.
 *   - `Slider` publishes its current value in `text` / `originalText`, which is
 *     how a seek position is read back.
 *
 * Device coordinates are px. Divide by 2.125 for vp.
 */

import { readFileSync } from 'node:fs';

const PX_PER_VP = 2.125;

/** Parses "[l,t][r,b]" into numbers. Returns null when the box is empty. */
function parseBounds(value) {
  if (typeof value !== 'string') return null;
  const m = value.match(/^\[(-?\d+),(-?\d+)\]\[(-?\d+),(-?\d+)\]$/);
  if (!m) return null;
  const [left, top, right, bottom] = m.slice(1).map(Number);
  return { left, top, right, bottom, w: right - left, h: bottom - top };
}

const fmt = (n) => Math.round(n * 10) / 10;
const vp = (px) => fmt(px / PX_PER_VP);

function walk(node, depth, out) {
  const a = node.attributes ?? {};
  const bounds = parseBounds(a.origBounds) ?? parseBounds(a.bounds);
  out.push({
    depth,
    type: a.type ?? '',
    text: a.text ?? '',
    originalText: a.originalText ?? '',
    key: a.key ?? '',
    clickable: a.clickable === 'true',
    enabled: a.enabled !== 'false',
    focused: a.focused === 'true',
    visible: a.visible !== 'false',
    background: a.backgroundColor ?? '',
    bounds,
    clipped: parseBounds(a.bounds) && parseBounds(a.origBounds)
      ? JSON.stringify(parseBounds(a.bounds)) !== JSON.stringify(parseBounds(a.origBounds))
      : false,
  });
  for (const child of node.children ?? []) walk(child, depth + 1, out);
}

const args = process.argv.slice(2);
const file = args.find((a) => !a.startsWith('--'));
if (!file) {
  console.error('usage: inspect-layout.mjs <dump.json> [--all] [--text <s>] [--type <t>]');
  process.exit(2);
}
const showAll = args.includes('--all');
const flag = (name) => {
  const i = args.indexOf(name);
  return i >= 0 ? args[i + 1] : undefined;
};
const textFilter = flag('--text');
const typeFilter = flag('--type');

const root = JSON.parse(readFileSync(file, 'utf8'));
const nodes = [];
walk(root, 0, nodes);

// A node is worth printing when it can be seen and either says something or can
// be interacted with. Layout-only wrappers (Columns, Stacks) are noise unless
// --all is passed, because their geometry is already implied by their children.
const interesting = nodes.filter((n) => {
  if (!showAll && !n.text && !n.originalText && !n.clickable && !n.key) return false;
  if (typeFilter && n.type !== typeFilter) return false;
  if (textFilter) {
    const hay = `${n.text} ${n.originalText} ${n.key}`;
    if (!hay.includes(textFilter)) return false;
  }
  return true;
});

console.log(`# ${file}  —  ${nodes.length} nodes, ${interesting.length} shown  (px, /${PX_PER_VP} = vp)\n`);

for (const n of interesting) {
  const b = n.bounds;
  const geo = b
    ? `x ${b.left}..${b.right}  y ${b.top}..${b.bottom}  (${fmt(b.w)}x${fmt(b.h)}px = ${vp(b.w)}x${vp(b.h)}vp)`
    : '(no bounds)';
  const marks = [
    n.clickable ? 'click' : '',
    !n.enabled ? 'DISABLED' : '',
    n.focused ? 'focus' : '',
    !n.visible ? 'HIDDEN' : '',
    n.clipped ? 'clipped' : '',
  ].filter(Boolean).join(' ');

  const label = n.text || n.originalText || n.key || '';
  console.log(`${'  '.repeat(n.depth)}${n.type}  ${marks}${marks ? '  ' : ''}${geo}`);
  if (label) console.log(`${'  '.repeat(n.depth)}  "${label.slice(0, 90)}"`);
  if (n.background && n.background !== '#00000000' && n.background !== 'empty source') {
    console.log(`${'  '.repeat(n.depth)}  bg ${n.background}`);
  }
}
