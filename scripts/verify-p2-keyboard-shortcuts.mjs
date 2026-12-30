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

// Exercise the actual ArkTS handler without registering a window-wide shortcut.
const { stripTypeScriptTypes } = await import('node:module');
const folder = read('components/home/FolderContent.ets');
const method = folder.slice(folder.indexOf('  private folderShortcut('), folder.indexOf('  private openSearch('));
const Folder = Function('KeyType', 'KeyCode', 'return ' + stripTypeScriptTypes('class Folder {' + method + '}'))(
  { Down: 1 }, { KEYCODE_A, KEYCODE_F });
const state = Object.assign(new Folder(), {
  navigationOnly: () => false, isCompactTools: () => true, scopePaths: ['a', 'b'],
  openSearch() { this.searchExpanded = true; },
  syncVideoRowStates() {},
  getUIContext() { return { getFocusController: () => ({ requestFocus: id => { this.focus = id; } }) }; }
});
const press = (keyCode, keys = ['Ctrl']) => state.folderShortcut({
  type: 1, keyCode, getModifierKeyState: ([key]) => keys.includes(key)
});
assert.equal(press(KEYCODE_A), false);
assert.equal(press(KEYCODE_F, []), false);
assert.equal(press(KEYCODE_F, ['Ctrl', 'Shift']), false);
assert.equal(press(KEYCODE_F), true);
assert.equal(state.searchExpanded, true);
assert.equal(press(KEYCODE_F), true);
assert.equal(state.focus, 'folder-search');
state.searchFocused = true;
assert.equal(press(KEYCODE_F), false);
assert.equal(press(KEYCODE_A), false);
state.searchFocused = false;
state.selectionMode = true;
assert.equal(press(KEYCODE_F), false);
state.copyTargetOpen = true;
assert.equal(press(KEYCODE_A), false);
state.copyTargetOpen = false;
assert.equal(press(KEYCODE_A), true);
assert.equal(press(KEYCODE_A), true);
assert.deepEqual(state.selectedPaths, ['a', 'b']);

console.log('P2-1 keyboard shortcuts & hover states passed.');
