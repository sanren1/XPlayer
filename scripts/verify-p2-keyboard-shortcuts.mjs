import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import {
  KEYCODE_A, KEYCODE_DPAD_DOWN, KEYCODE_DPAD_LEFT, KEYCODE_DPAD_RIGHT, KEYCODE_DPAD_UP,
  KEYCODE_ESCAPE, KEYCODE_F, KEYCODE_L, KEYCODE_LEFT_BRACKET, KEYCODE_RIGHT_BRACKET,
  KEYCODE_S, KEYCODE_SPACE, resolvePlayerKeyAction
} from '../entry/src/main/ets/player/PlayerKeymapModel.ts';

assert.equal(resolvePlayerKeyAction(KEYCODE_SPACE), 'toggle-play');
assert.equal(resolvePlayerKeyAction(KEYCODE_DPAD_LEFT), 'seek-back');
assert.equal(resolvePlayerKeyAction(KEYCODE_DPAD_RIGHT), 'seek-forward');
assert.equal(resolvePlayerKeyAction(KEYCODE_DPAD_UP), 'volume-up');
assert.equal(resolvePlayerKeyAction(KEYCODE_DPAD_DOWN), 'volume-down');
assert.equal(resolvePlayerKeyAction(KEYCODE_LEFT_BRACKET), 'speed-down');
assert.equal(resolvePlayerKeyAction(KEYCODE_RIGHT_BRACKET), 'speed-up');
assert.equal(resolvePlayerKeyAction(KEYCODE_S), 'screenshot');
assert.equal(resolvePlayerKeyAction(KEYCODE_L), 'cycle-subtitle');
assert.equal(resolvePlayerKeyAction(KEYCODE_A), 'cycle-audio');
assert.equal(resolvePlayerKeyAction(KEYCODE_F), 'cycle-aspect');
assert.equal(resolvePlayerKeyAction(KEYCODE_ESCAPE), 'escape');
assert.equal(resolvePlayerKeyAction(99999), undefined);

const read = (p) => readFileSync(new URL(`../entry/src/main/ets/${p}`, import.meta.url), 'utf8');
const page = read('pages/PlayerPage.ets');
assert.match(page, /resolvePlayerKeyAction\(/);
assert.match(page, /\.onKeyEvent\(/);
const overlay = read('components/player/PlayerOverlay.ets');
assert.match(overlay, /@State private hovered: boolean = false/);
assert.match(overlay, /\.onHover\(/);
assert.doesNotMatch(overlay, /private useNativeInteractive\(/);

console.log('P2-1 keyboard shortcuts & hover states passed.');
