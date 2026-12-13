import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import {
  canAutoHideControls,
  ControlsAutoHideMachine,
  shouldRevealControlsForError
} from '../entry/src/main/ets/player/PlayerControlsModel.ts';

const read = (relative) => readFileSync(new URL(`../${relative}`, import.meta.url), 'utf8');
const page = read('entry/src/main/ets/pages/PlayerPage.ets');
const overlay = read('entry/src/main/ets/components/player/PlayerOverlay.ets');
const home = read('entry/src/main/ets/pages/HomePage.ets');
const windowControls = read('entry/src/main/ets/player/WindowSystemControls.ets');
const model = read('entry/src/main/ets/diagnostics/DiagnosticLogModel.ts');

const playing = {
  playing: true, seeking: false, menuOpen: false, error: false,
  accessibilityFocused: false, locked: false
};
const blockers = (key) => ({
  ...playing,
  ...(key === 'seeking' ? { seeking: true } : {}),
  ...(key === 'menu' ? { menuOpen: true } : {}),
  ...(key === 'error' ? { error: true } : {}),
  ...(key === 'accessibility' ? { accessibilityFocused: true } : {}),
  ...(key === 'locked' ? { locked: true } : {})
});

const pending = new Map();
let nextHandle = 1;
let scheduleCount = 0;
let lastDelay = 0;
const driver = {
  schedule(callback, delayMs) {
    const handle = nextHandle++;
    pending.set(handle, callback);
    scheduleCount += 1;
    lastDelay = delayMs;
    return handle;
  },
  cancel(handle) {
    pending.delete(handle);
  },
  fire(handle) {
    const callback = pending.get(handle);
    pending.delete(handle);
    if (callback !== undefined) callback();
  }
};

let hideCount = 0;
const machine = new ControlsAutoHideMachine(driver, () => { hideCount += 1; });
machine.showAndSchedule(playing, 7000);
assert.equal(lastDelay, 7000, 'playing controls hide after about seven seconds');
assert.equal(pending.size, 1);
const scheduledHandle = [...pending.keys()][0];
driver.fire(scheduledHandle);
assert.equal(hideCount, 1);

for (const key of ['seeking', 'menu', 'error', 'accessibility', 'locked']) {
  const before = scheduleCount;
  assert.equal(canAutoHideControls(blockers(key)), false, `${key} blocks auto-hide`);
  machine.showAndSchedule(blockers(key), 7000);
  assert.equal(scheduleCount, before, `${key} does not create a timer`);
}

machine.showAndSchedule(blockers('menu'), 7000);
machine.showAndSchedule(playing, 7000);
assert.equal(pending.size, 1, 'unblocking resumes one owned timer');
const resumedHandle = [...pending.keys()][0];
driver.fire(resumedHandle);
assert.equal(hideCount, 2);

let lastKey = '';
const refresh = (state, force = false) => {
  const key = `${state.playing}|${state.seeking}|${state.menuOpen}|${state.error}|` +
    `${state.accessibilityFocused}|${state.locked}`;
  if (!force && key === lastKey) return;
  lastKey = key;
  machine.showAndSchedule(state, 7000);
};
const beforePositionTick = scheduleCount;
refresh(playing);
refresh(playing);
assert.equal(scheduleCount, beforePositionTick + 1);

assert.equal(shouldRevealControlsForError('paused', false), false);
assert.equal(shouldRevealControlsForError('ready', false), false);
assert.equal(shouldRevealControlsForError('error', false), true);
assert.equal(shouldRevealControlsForError('error', true), false);

assert.match(page, /const CONTROL_HIDE_DELAY_MS: number = 3500/);
assert.match(page, /@StorageLink\('homeTopInsetVp'\)/);
assert.match(page, /@StorageLink\('homeBottomInsetVp'\)/);
assert.match(page, /systemControlsForPage\(\)/);
assert.doesNotMatch(page, /@LocalStorage(?:Prop|Link)\('home(?:Top|Bottom)InsetVp'\)/);
assert.match(page, /eventCode: 'CONTROLS_AUTO_HIDE'/);
assert.match(page, /if \(!force && key === this\.lastAutoHideBlockerKey\) return;/);
assert.match(page, /shouldRevealControlsForError\(snapshot\.phase, snapshot\.controlsVisible\)/);
assert.doesNotMatch(page, /snapshot\.phase !== 'playing' && !snapshot\.controlsVisible/);
assert.doesNotMatch(page, /\.onFocus\(\(\): void => this\.setAccessibilityFocus/);
assert.doesNotMatch(page, /\.onBlur\(\(\): void => this\.setAccessibilityFocus/);

assert.match(windowControls, /setImmersiveModeEnabledState\(true\)/);
assert.match(windowControls, /setSpecificSystemBars\(visible, visible, visible\)/);
assert.match(windowControls, /setWindowSystemBarEnable\(visible \? \['status', 'navigation'\] : \[\]\)/);
assert.doesNotMatch(windowControls, /setSpecificSystemBars\(false, false, false\)/);
assert.match(windowControls, /setSpecificSystemBars\(true, true, true\)/);
assert.match(windowControls, /setSpecificSystemBarEnabled\('status', status\)/);
assert.match(windowControls, /setSpecificSystemBarEnabled\('navigation', navigation\)/);
assert.match(windowControls, /setSpecificSystemBarEnabled\('navigationIndicator', navigationIndicator\)/);
assert.match(windowControls, /AppStorage\.setOrCreate\('homeTopInsetVp', topInsetVp\)/);
assert.match(windowControls, /AppStorage\.setOrCreate\('homeBottomInsetVp', bottomInsetVp\)/);
assert.doesNotMatch(windowControls, /homeInsetsStorage|new LocalStorage\(\)/);

// UI rebuild plan 3 moved top/bottom gradient bars into PlayerOverlay.ets and retired the old V4.3
// monolithic PlayerPage builders and PlayerPanelShell. Auto-hide, inset padding, system bar colour
// and window-status diagnostics remain verified here; new overlay/menu/gesture checks live in verify-player-ui.mjs.
assert.match(overlay, /\.position\(\{ left: 0, right: 0, top: 0 \}\)/);
assert.match(overlay, /\.position\(\{ left: 0, right: 0, bottom: 0 \}\)/);
assert.match(overlay, /top: Math\.max\(Tokens\.space3, this\.topInsetVp\)/);
assert.match(overlay, /bottom: Math\.max\(Tokens\.space3, this\.bottomInsetVp\)/);
assert.doesNotMatch(page, /safeAreaPadding\(\{[\s\S]*?(?:player|home)TopInsetVp/);
assert.match(page, /injectedSystemControls\.setSystemBarsVisible\(visible\)/);
assert.match(page, /this\.syncSystemBars\(snapshot\.controlsVisible && !snapshot\.locked\)/);
assert.match(windowControls, /eventCode: 'WINDOW_INSETS_UPDATE'/);
assert.match(windowControls, /measurement: 'px'/);
assert.match(windowControls, /measurement: 'vp'/);
assert.match(windowControls, /reasonCode/);

assert.match(home, /@StorageLink\('homeTopInsetVp'\)/);
assert.match(home, /@StorageLink\('homeBottomInsetVp'\)/);
assert.match(home, /\.padding\(\{[\s\S]*?this\.homeTopInsetVp/);

assert.match(windowControls, /PLAYER_SYSTEM_BAR_PROPERTIES/);
assert.match(windowControls, /PLAYER_SYSTEM_BAR_CONTENT_COLOR: string = '#FFE5E5E5'/);
assert.doesNotMatch(windowControls,
  /PLAYER_SYSTEM_BAR_CONTENT_COLOR: string = HOME_SYSTEM_BAR_CONTENT_COLOR/);
assert.match(windowControls, /setWindowSystemBarProperties\(PLAYER_SYSTEM_BAR_PROPERTIES\)/);
assert.match(windowControls, /getWindowStatus\(\)/);
assert.match(windowControls, /eventCode: 'WINDOW_STATUS'/);
assert.match(windowControls, /recordWindowStatus\('player-state'\)/);
assert.match(windowControls, /recordWindowStatus\('home-state'\)/);
assert.match(model, /'WINDOW_STATUS'/);

process.stdout.write('V4.3 auto-hide, system-bar, inset and window-status invariants passed.\n');
