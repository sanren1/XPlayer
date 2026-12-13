import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const read = (path) => readFileSync(new URL(path, import.meta.url), 'utf8');
const page = read('../entry/src/main/ets/pages/PlayerPage.ets');
const presenter = read('../entry/src/main/ets/player/PlayerControlsPresenter.ets');
const adapter = read('../entry/src/main/ets/player/WindowSystemControls.ets');
const ability = read('../entry/src/main/ets/entryability/EntryAbility.ets');
const moduleJson = read('../entry/src/main/module.json5');
const packageJson = JSON.parse(read('../entry/oh-package.json5'));
const rootPackage = JSON.parse(read('../oh-package.json5'));

const brightness = (percent) => Math.max(0, Math.min(100, percent)) / 100;
assert.equal(brightness(-10), 0);
assert.equal(brightness(0), 0);
assert.equal(brightness(35), 0.35);
assert.equal(brightness(100), 1);
assert.equal(brightness(120), 1);

const orientation = (value) => ({ automatic: 'UNSPECIFIED', landscape: 'LANDSCAPE', portrait: 'PORTRAIT' })[value];
assert.deepEqual(['automatic', 'landscape', 'portrait'].map(orientation),
  ['UNSPECIFIED', 'LANDSCAPE', 'PORTRAIT']);

const isFullscreenCombination = (layoutFullScreen, systemBarsHidden) => layoutFullScreen && systemBarsHidden;
assert.equal(isFullscreenCombination(true, false), false, 'layout-only state is not full screen');
assert.equal(isFullscreenCombination(false, true), false, 'bar-only state is not full screen');
assert.equal(isFullscreenCombination(true, true), true, 'full screen requires both layout and bars');

assert.match(page, /systemControlsForPage\(\)/);
assert.match(page, /new ControllerPlayerPresenter\(/);
assert.match(page, /restoreSystemControls\(\)/);
assert.doesNotMatch(page, /@ohos\.window|@ohos\.multimedia\.audio|new PreviewSystemControls/);
assert.match(presenter, /setVolume\(percent: number\)/);
assert.match(presenter, /restoreSystemControls\(\): Promise<void>/);
assert.match(adapter, /setWindowBrightness\(bounded \/ 100\)/);
assert.match(adapter, /setWindowBrightness\(this\.initialState\.brightness\)/);
assert.match(adapter, /private currentLayoutFullScreen: boolean/);
assert.doesNotMatch(adapter, /currentFullscreen|initialState\.isFullScreen|initialState\.isLayoutFullScreen/);
assert.match(adapter, /applyHomeWindowState\(\): Promise<SystemControlResult>/);
assert.match(adapter, /setWindowLayoutFullScreen\(true\)/);
assert.match(adapter, /setWindowSystemBarEnable\(\[\]\)/);
assert.match(adapter, /setWindowSystemBarEnable\(\['status', 'navigation'\]\)/);
assert.match(adapter, /setWindowSystemBarProperties\(this\.homeDark \? HOME_SYSTEM_BAR_PROPERTIES_DARK : HOME_SYSTEM_BAR_PROPERTIES\)/);
assert.match(adapter, /statusBarColor: HOME_STATUS_BAR_COLOR/);
assert.match(adapter, /navigationBarColor: HOME_NAVIGATION_BAR_COLOR/);
assert.match(adapter, /statusBarContentColor: HOME_SYSTEM_BAR_CONTENT_COLOR/);
assert.match(adapter, /navigationBarContentColor: HOME_SYSTEM_BAR_CONTENT_COLOR/);
assert.doesNotMatch(adapter, /setWindowLayoutFullScreen\(false\)/);
assert.match(adapter, /setPreferredOrientation/);
assert.match(adapter, /setAppVolumePercentage/);
assert.doesNotMatch(adapter, /@ohos\.multimedia\.audio|reflect|Reflect/);
assert.match(ability, /getMainWindowSync\(\)/);
assert.match(ability, /installWindowSystemControls\(controls\)/);
assert.match(ability, /loadContent\('pages\/HomePage'\)/);
assert.match(ability, /applyHomeWindowState\(\)/);
assert.doesNotMatch(moduleJson, /ACCESS_NOTIFICATION_POLICY|ACCESS_NOTIFICATION_POLICY/);
assert.deepEqual(Object.keys(packageJson.dependencies).sort(), ['@mpv-ohos/mpv-arkts', 'libxplayer_smb.so', 'libxplayer_torrent.so']);
assert.deepEqual(rootPackage.dependencies, {});
// pages/Index.ets (P0 harness) was deleted in UI rebuild plan 1; its hash pin is retired.

process.stdout.write('P3-B window controls checks passed.\n');
