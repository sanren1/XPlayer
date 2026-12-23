import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { stripTypeScriptTypes } from 'node:module';
import { readFileSync } from 'node:fs';
import {
  adjustSeekPosition,
  canAutoHideControls,
  ControlsAutoHideMachine,
  mapPlayerStateToControlsStatus,
  PlayerControlCommandGate,
  SeekCommitCoordinator
} from '../entry/src/main/ets/player/PlayerControlsModel.ts';

const read = (path) => readFileSync(new URL(path, import.meta.url), 'utf8');
const sha256 = (text) => createHash('sha256').update(text).digest('hex').toUpperCase();

const page = read('../entry/src/main/ets/pages/PlayerPage.ets');
const presenter = read('../entry/src/main/ets/player/PlayerControlsPresenter.ets');
const adapter = read('../entry/src/main/ets/player/WindowSystemControls.ets');
const route = JSON.parse(read('../entry/src/main/resources/base/profile/main_pages.json'));
const ability = read('../entry/src/main/ets/entryability/EntryAbility.ets');
const moduleProfile = JSON.parse(read('../entry/src/main/module.json5'));
const modulePackage = JSON.parse(read('../entry/oh-package.json5'));
const rootPackage = JSON.parse(read('../oh-package.json5'));
const homePage = read('../entry/src/main/ets/pages/HomePage.ets');
const playback = read('../entry/src/main/ets/components/home/HomePlayback.ets');
const p3Doc = read('../docs/design/p3-player-controls.md');

// Exercise the actual controller presenter without loading HarmonyOS platform APIs.
const controlsModel = new URL('../entry/src/main/ets/player/PlayerControlsModel.ts', import.meta.url).href;
const presenterSource = presenter
  .replace(/^import [^\n]+ from '\.\/Player(?:Controller|State|Engine)';\r?\n/gm, '')
  .replace(/,\s*PlayerStateLike\s*\}/, '\n}')
  .replace("'./PlayerControlsModel'", JSON.stringify(controlsModel));
const { ControllerPlayerPresenter } = await import(
  'data:text/javascript;base64,' + Buffer.from(stripTypeScriptTypes(presenterSource)).toString('base64')
);
const writes = [];
const levelPresenter = new ControllerPlayerPresenter({ subscribe: () => () => {} }, {
  setBrightness: async (value) => { writes.push(['brightness', value]); return { available: true, status: '' }; },
  setVolume: async (value) => { writes.push(['volume', value]); return { available: true, status: '' }; }
});
const seen = [];
levelPresenter.subscribe(({ brightnessPercent, volumePercent }) => seen.push([brightnessPercent, volumePercent]));
assert.deepEqual(seen.at(-1), [undefined, undefined]);
levelPresenter.syncInitialSystemLevels(undefined, 0);
assert.deepEqual(seen.at(-1), [undefined, 0], 'automatic brightness stays unset and mute is preserved');
levelPresenter.syncInitialSystemLevels(42, 30);
assert.deepEqual(seen.at(-1), [42, 0], 'sync updates the snapshot and keeps an existing control level');
assert.deepEqual(writes, []);
levelPresenter.dispose();

assert.match(page, /readCurrentLevels\?\.\(\)\.then\([\s\S]*?this\.pageActive[\s\S]*?syncInitialSystemLevels\(levels\.brightnessPercent, levels\.volumePercent\)/);
const levelReader = adapter.slice(adapter.indexOf('async readCurrentLevels('), adapter.indexOf('  setVolume('));
assert.match(levelReader, /getWindowProperties\(\)\.brightness/);
assert.match(levelReader, /getAppVolumePercentage\(\)[\s\S]*?getVolumeByStream\([\s\S]*?getMaxVolumeByStream\(/);
assert.doesNotMatch(levelReader, /setWindowBrightness|setAppVolumePercentage/);

// Slider drag previews are independent from commands; Click/End duplication commits once.
const seek = new SeekCommitCoordinator();
seek.begin(10000);
assert.equal(seek.preview(25000, 60000, 10000), 25000);
assert.equal(seek.isActive(), true);
const firstCommit = seek.complete(25000, 60000, 10000);
assert.equal(firstCommit, 25000);
assert.equal(seek.isActive(), false);
assert.equal(seek.complete(25000, 60000, 10000), undefined, 'Click followed by End must not seek twice');
assert.equal(seek.complete(10000, 60000, 10000), undefined, 'same-position seeks are suppressed');

// +/- 10-second seeks clip to the timeline boundaries.
assert.equal(adjustSeekPosition(5000, -10000, 60000), 0);
assert.equal(adjustSeekPosition(59000, 10000, 60000), 60000);
assert.equal(adjustSeekPosition(5000, 10000, 60000), 15000);
assert.equal(adjustSeekPosition(5000, -10000, undefined), 0);

// Paused, seeking, menu, error, focus, and locked states keep controls visible.
const playing = { playing: true, seeking: false, menuOpen: false, error: false,
  accessibilityFocused: false, locked: false };
assert.equal(canAutoHideControls(playing), true);
for (const blocker of ['seeking', 'menuOpen', 'error', 'accessibilityFocused', 'locked']) {
  assert.equal(canAutoHideControls({ ...playing, [blocker]: true }), false, `${blocker} blocks auto-hide`);
}
assert.equal(canAutoHideControls({ ...playing, playing: false }), false, 'paused controls stay visible');

// Clearing/rearming and page disposal cancel the owned timer; stale callbacks cannot hide new UI.
class FakeTimeoutDriver {
  tasks = new Map();
  cancelled = [];
  nextId = 1;
  schedule(callback, delayMs) {
    const task = { callback, delayMs };
    const id = this.nextId;
    this.nextId += 1;
    this.tasks.set(id, task);
    return id;
  }
  cancel(handle) { this.cancelled.push(handle); }
}
const timers = new FakeTimeoutDriver();
let hideCount = 0;
const autoHide = new ControlsAutoHideMachine(timers, () => { hideCount += 1; });
autoHide.showAndSchedule(playing, 5000);
const staleTimer = timers.tasks.get(1);
autoHide.showAndSchedule(playing, 5000);
assert.deepEqual(timers.cancelled, [1], 'rearming clears the previous timer');
staleTimer.callback();
assert.equal(hideCount, 0, 'stale timer generation cannot hide controls');
const activeTimer = timers.tasks.get(2);
autoHide.dispose();
assert.deepEqual(timers.cancelled, [1, 2], 'page disposal clears the active timer');
activeTimer.callback();
assert.equal(hideCount, 0, 'disposed timer callback is ignored');

// Presenter command gate blocks playback/system commands while locked but allows unlock/navigation.
const commandGate = new PlayerControlCommandGate();
commandGate.setLocked(true);
assert.equal(commandGate.allows('playback'), false);
assert.equal(commandGate.allows('system-control'), false);
assert.equal(commandGate.allows('unlock'), true);
assert.equal(commandGate.allows('navigation'), true);
commandGate.setLocked(false);
assert.equal(commandGate.allows('playback'), true);

// PlayerState contract maps into UI status without inferring an output capability.
const mappedState = (phase, error) => mapPlayerStateToControlsStatus({
  phase, positionMs: 0, durationMs: 1000, playbackRate: 1, error
});
assert.equal(mappedState('ready').status, 'ready');
assert.equal(mappedState('playing').status, 'playing');
assert.equal(mappedState('paused').status, 'paused');
assert.equal(mappedState('error', { message: 'redacted' }).hasError, true);
assert.equal(mappedState('idle').status, 'idle');

// V4 owns a single application shell and the player route.
assert.deepEqual(route.src, ['pages/HomePage', 'pages/PlayerPage', 'pages/PosterDetailPage', 'pages/AggregateDetailPage']);
assert.match(ability, /loadContent\('pages\/HomePage'\)/);
// The shell's window state lives in AppStorage, which both the ability and the pages
// resolve by name, so there is no storage instance to mismatch.
assert.match(ability, /installWindowSystemControls\(controls\)/);
assert.match(ability, /AppStorage\.setOrCreate\('homeTopInsetVp', 0\)/);
assert.match(ability, /new WindowSystemControls\(windowStage\.getMainWindowSync\(\)\)/);
assert.match(playback, /pages\/PlayerPage/);
// pages/Index.ets (P0 harness) was deleted in UI rebuild plan 1; its hash pin is retired.

// T6 connects the P3 controls through the runtime and injects the main-window adapter.
assert.match(page, /createLocalPlayerController/);
assert.match(page, /new ControllerPlayerPresenter/);
assert.match(page, /XComponentType\.SURFACE/);
// The window adapter is handed to the page through a module-level registry, never
// through a storage. A stored instance is copied: the copy keeps the methods but not
// the live internals, so the first enqueue() from a page threw and every window
// request from the player page failed silently (the bars never followed the controls).
assert.match(page, /systemControlsForPage\(\)/);
assert.doesNotMatch(page, /@StorageProp\('playerSystemControls'\)/);
assert.doesNotMatch(page, /@LocalStorage(?:Prop|Link)\('playerSystemControls'\)/);
assert.match(adapter, /export function installWindowSystemControls\(controls: WindowSystemControls\): void/);
assert.match(adapter, /export function systemControlsForPage\(\): SystemControls/);
assert.doesNotMatch(page, /new PreviewSystemControls/);
assert.match(presenter, /export interface SystemControls/);
assert.match(presenter, /class PreviewSystemControls implements SystemControls/);
assert.match(presenter, /available: false, status: this\.unavailableStatus/);
assert.match(presenter, /restoreSystemControls\(\): Promise<void>/);
assert.match(adapter, /class WindowSystemControls implements SystemControls/);
assert.match(adapter, /setWindowBrightness\(bounded \/ 100\)/);
assert.match(adapter, /setWindowLayoutFullScreen/);
assert.match(adapter, /setWindowSystemBarEnable/);
assert.match(adapter, /setPreferredOrientation/);
assert.match(adapter, /getPreferredOrientation/);
assert.match(adapter, /setAppVolumePercentage/);
assert.doesNotMatch(adapter, /@ohos\.multimedia\.audio|reflect|Reflect/);
assert.match(ability, /getMainWindowSync\(\)/);
assert.match(ability, /loadContent\('pages\/HomePage'\)/);
assert.match(presenter, /class ControllerPlayerPresenter implements PlayerControlsPresenter/);
assert.doesNotMatch(presenter, /PlayerEngineFactory|PlayerSourceResolver|\.create\(/);
assert.doesNotMatch(page, /new PlayerController/);
// UI rebuild plan 3 split controls into components/player/PlayerOverlay.ets and PlayerAnchorMenus.ets
// and retired legacy HomeTheme.ets. Core slider and non-animated control invariants stay asserted.
const overlay = read('../entry/src/main/ets/components/player/PlayerOverlay.ets');
assert.match(overlay, /sys\.symbol\.ellipsis_circle/);
assert.match(overlay, /sys\.symbol\.screen_rotation_2_fill/);
const pipMask = page.slice(page.indexOf('if (this.pipActive) {'), page.indexOf('if (!this.presentation.locked && this.hasPlaybackError())'));
assert.match(pipMask, /正在画中画播放[\s\S]*?\.transition\(TransitionEffect\.OPACITY\.animation\(/);
assert.doesNotMatch(page.replace(pipMask, ''), /\.transition\(|\.animation\(/,
  'control visibility uses no spatial or motion animation');
assert.match(page, /SliderChangeMode\.Moving/);
assert.match(p3Doc, /待真机验收/);

// Permissions, dependencies and P0/P1/P2 behavior files retain their baseline hashes.
assert.deepEqual(moduleProfile.module.requestPermissions.map((item) => item.name),
  ['ohos.permission.INTERNET', 'ohos.permission.GET_NETWORK_INFO', 'ohos.permission.FILE_ACCESS_PERSIST', 'ohos.permission.KEEP_BACKGROUND_RUNNING', 'ohos.permission.VIBRATE']);
assert.deepEqual(Object.keys(modulePackage.dependencies).sort(), ['@mpv-ohos/mpv-arkts', 'libxplayer_smb.so', 'libxplayer_torrent.so']);
assert.deepEqual(modulePackage.devDependencies, {});
assert.deepEqual(rootPackage.dependencies, {});
assert.deepEqual(Object.keys(rootPackage.devDependencies).sort(), ['@ohos/hvigor-ohos-plugin']);
assert.deepEqual(rootPackage.devDependencies['@ohos/hvigor-ohos-plugin'], '6.26.4');
const protectedHashes = new Map([
  ['../entry/src/main/ets/player/PlayerController.ets', '2EC9FDBCE08F926B1E6F490ADDA0E49F273A401F4884D9AF54129E7AFC9BBFB6'],
  ['../entry/src/main/ets/player/PlayerState.ets', '8969BC4599C2C587BBAD06E38FAB3BCBB717A6741C7B143A7B63DA6545314CEE'],
  ['../entry/src/main/ets/player/PlayerEngine.ets', '73CA64DEBDA8CA6D4ACB73862D5852B5E675C527A71904788F5F3A0B79E12C00'],
  ['../entry/src/main/module.json5', '907C1BB1916BA72AC125DD1F4F85C2BED8B97ABF39F5B5D0F8A9FD13319476F0'],
  ['../entry/oh-package.json5', '44124D795F523B1B981B3543C541859F0E4048AB9FE9856229B2232058C6E228'],
  ['../build-profile.example.json5', '00443DE569B172478CF9C5E00678EA221875070AA1E6393446334385C849CF74'],
  ['../entry/src/main/ets/media/HomeMediaRepository.ets', 'AFF7A35FDD9170AAB8CB05582A77657138E4FA08CE16E11B59D04FAB23DE37A5'],
  ['../entry/src/main/ets/media/DocumentPickerAdapter.ets', '03136BA9AB7C54814C57C19002091C209CC33CDF33ECB4E359C7343EB02FEF76'],
  ['../entry/src/main/ets/data/ContinueWatchingModel.ts', '64228CB38037423FD688C4995E649933156163BFD4FA78B74CF2F72D79A8C003']
]);
for (const [path, expected] of protectedHashes) {
  assert.equal(sha256(read(path)), expected, `protected file changed: ${path}`);
}

process.stdout.write('P3 pure logic and isolation checks passed.\n');


