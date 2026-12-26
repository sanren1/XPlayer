import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { test } from 'node:test';
import { isSystemEdgeGuard } from '../entry/src/main/ets/player/PlayerUiModel.ts';

const root = '../entry/src/main/ets/';
const read = (path) => readFileSync(new URL(root + path, import.meta.url), 'utf8');
const page = read('pages/PlayerPage.ets');
const overlay = read('components/player/PlayerOverlay.ets');
const menus = read('components/player/PlayerAnchorMenus.ets');
const gestures = read('components/player/PlayerGestureLayer.ets');
const controlsModel = new URL(root + 'player/PlayerControlsModel.ts', import.meta.url).href;
const presenterSource = read('player/PlayerControlsPresenter.ets')
  .replace(/^import [^\n]+ from '\.\/Player(?:Controller|State|Engine)';\r?\n/gm, '')
  .replace(/,\s*PlayerStateLike\s*\}/, '\n}')
  .replace("'./PlayerControlsModel'", JSON.stringify(controlsModel));
const { ControllerPlayerPresenter } = await import(
  'data:text/javascript;base64,' + Buffer.from(stripTypeScriptTypes(presenterSource)).toString('base64')
);

function presenterHarness(seek) {
  const state = { phase: 'playing', engineId: 'mpv', durationMs: 600_000, playbackRate: 1 };
  let listener;
  const publishPosition = (positionMs, change = {}) => listener({ ...state, positionMs, ...change });
  const presenter = new ControllerPlayerPresenter({
    subscribe: (onState) => {
      listener = onState;
      publishPosition(0);
      return () => {};
    },
    seek
  }, {});
  return { presenter, publishPosition };
}

test('seeking again to the same timestamp after playback progresses issues a fresh command', async () => {
  const positions = [];
  const { presenter, publishPosition } = presenterHarness(async (position) => { positions.push(position); });
  await presenter.commitSeek(30_000);
  publishPosition(300_000);
  await presenter.commitSeek(30_000);
  assert.deepEqual(positions, [30_000, 30_000]);
});

test('a seek finishing early keeps the newer pending target across A-B-A requests', async () => {
  const commands = [];
  const { presenter, publishPosition } = presenterHarness((position) => new Promise((resolve) => {
    commands.push({ position, resolve });
  }));
  const first = presenter.commitSeek(30_000);
  await presenter.commitSeek(30_000);
  const second = presenter.commitSeek(60_000);
  const third = presenter.commitSeek(30_000);
  assert.deepEqual(commands.map(({ position }) => position), [30_000, 60_000, 30_000]);
  commands[0].resolve();
  await first;
  publishPosition(15_000);
  assert.equal(presenter.getSnapshot().positionMs, 30_000);
  commands[1].resolve();
  commands[2].resolve();
  await Promise.all([second, third]);
});

test('a rejected seek reports the controller position instead of the failed target', async () => {
  const { presenter, publishPosition } = presenterHarness(async () => {
    publishPosition(15_000, { phase: 'error', error: { operation: 'seek', message: 'Seek failed' } });
    throw new Error('Seek failed');
  });
  publishPosition(15_000);
  await assert.rejects(presenter.commitSeek(30_000), /Seek failed/);
  assert.equal(presenter.getSnapshot().positionMs, 15_000);
  assert.equal(presenter.getSnapshot().phase, 'error');
});

test('system back shares the lock guard and reveals unlock before changing menus or fullscreen', () => {
  assert.match(page, /onBackPress\(\): boolean \{\s*if \(this\.consumeInPageBack\(\)\) return true;/);
  assert.match(page, /private consumeInPageBack\(\): boolean \{\s*if \(this\.presentation\.locked\) \{\s*this\.showControls\(\);\s*this\.getUIContext\(\)\.getPromptAction\(\)\.showToast\(\{ message: '屏幕已锁定' \}\);\s*return true;/);
});

test('A–B and zoom HUD actions disappear while the player is locked', () => {
  assert.match(overlay, /if \(!this\.isLocked\(\) && this\.abLoopA >= 0\)/);
  assert.match(overlay, /if \(!this\.isLocked\(\) && \(this\.zoomScale !== 1 \|\| Math\.abs\(this\.freeRotateDeg\) >= 0\.5\)/);
});

test('playback errors leave the unlock control reachable', () => {
  assert.match(page, /if \(!this\.presentation\.locked && this\.hasPlaybackError\(\)\) \{\s*PlayerErrorCard\(/);
});

test('retry resumes from the controller position, including zero after a seek failure', () => {
  assert.match(page, /private async retryCurrentPlayback\(\)[\s\S]*?const state: PlayerState = this\.controller\.getState\(\);[\s\S]*?try \{[\s\S]*?if \(state\.error\?\.operation === 'seek'\) \{\s*await this\.controller\.open\(this\.routeMedia, this\.routeEngineId, state\.positionMs\)/);
});

test('retry excludes engine and playlist transitions and other retries', () => {
  assert.match(page, /private async retryCurrentPlayback\(\)[\s\S]*?if \([^)]*this\.engineSwitchPending \|\| this\.playlistBusy \|\| this\.retryInFlight\) return;[\s\S]*?this\.retryInFlight = true;[\s\S]*?finally \{[\s\S]*?this\.retryInFlight = false;/);
});

test('system gesture guard respects asymmetric safe areas with a 24vp minimum', () => {
  assert.equal(isSystemEdgeGuard(30, 300, 1200, 800, 24, 0, 0, 56, 40), true);
  assert.equal(isSystemEdgeGuard(1170, 300, 1200, 800, 24, 0, 0, 56, 40), true);
  assert.equal(isSystemEdgeGuard(61, 300, 1200, 800, 24, 0, 0, 56, 40), false);
  assert.equal(isSystemEdgeGuard(20, 300, 1200, 800, 24, 0, 0, 1, 2), true);
  assert.match(page, /PlayerGestureLayer\(\{[\s\S]*?leftInsetVp: this\.playerLeftInsetVp,\s*rightInsetVp: this\.playerRightInsetVp,/);
  assert.match(gestures, /isSystemEdgeGuard\([\s\S]*?this\.leftInsetVp, this\.rightInsetVp\)/);
});

test('BT streaming hides single-episode repeat in the tools menu', () => {
  assert.match(page, /canRepeatOne: !this\.btStream/);
  assert.match(overlay, /canRepeatOne: this\.canRepeatOne/);
  assert.match(menus, /if \(this\.canRepeatOne\) \{\s*Row\(\) \{\s*Text\('单集循环'\)/);
});

test('double-tap seeks dismiss the ended overlay before issuing the command', () => {
  assert.match(page, /private handleDoubleTap\([\s\S]*?this\.ended = false;\s*void this\.presenter\.skipBy\(delta\);/);
});
