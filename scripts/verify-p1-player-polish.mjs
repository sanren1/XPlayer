import assert from 'node:assert/strict';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';
import { readFileSync } from 'node:fs';

const read = (path) => readFileSync(new URL(`../entry/src/main/ets/${path}`, import.meta.url), 'utf8');

const page = read('pages/PlayerPage.ets');
{
  const methods = page.slice(page.indexOf('private syncStatsPolling('), page.indexOf('private seekPreviewText('));
  const timers = new Set();
  const player = runInNewContext(stripTypeScriptTypes(`new class { ${methods} }`), {
    setInterval: fn => { timers.add(fn); return fn; },
    clearInterval: fn => timers.delete(fn)
  });
  let reads = 0;
  Object.assign(player, { showStatsOverlay: true, pageActive: true, pageShown: true,
    presentation: { engineId: 'mpv', phase: 'playing' }, trackCommandPort: { readRenderStats: () => ++reads } });
  player.syncStatsPolling();
  assert.equal(timers.size, 1);
  player.presentation.phase = 'paused';
  player.syncStatsPolling();
  assert.equal(timers.size, 0);
  assert.equal(player.renderStats, 2);
  player.pageShown = false;
  player.presentation.phase = 'playing';
  player.syncStatsPolling();
  assert.equal(reads, 2);
  player.pageShown = true;
  player.presentation.phase = 'opening';
  player.syncStatsPolling();
  assert.equal(player.renderStats, undefined);
  assert.equal(timers.size, 0);
  player.presentation.phase = 'playing';
  player.syncStatsPolling();
  assert.equal(timers.size, 1);
  player.presentation.engineId = 'avplayer';
  player.syncStatsPolling();
  assert.equal(timers.size, 0);
  assert.equal(player.renderStats, undefined);
}
assert.match(page, /CONTROL_HIDE_DELAY_MS:\s*number\s*=\s*3500/);
assert.match(page, /openingBoot:\s*boolean\s*=\s*false/, 'PlayerPage marks cold-start openingBoot before awaiting history/prefs');
assert.match(page, /avSurfaceId === ''[\s\S]*?showTransientOsd\(/, 'AVPlayer surface timeout reports toast instead of silent return');
assert.match(page, /onGestureEnd:[\s\S]*?setTimeout\([\s\S]*?600/, 'brightness/volume OSD lingers 600ms after gesture end');
assert.match(page, /lastDoubleTapZone !== '' && now - this\.lastDoubleTapAt <= 1200/, 'single tap during double-tap seek window extends seek');

const overlay = read('components/player/PlayerOverlay.ets');
assert.match(overlay, /@Prop bufferedMs:\s*number\s*=\s*0/);
assert.match(overlay, /@Prop bufferSpeedText:\s*string\s*=\s*''/);
assert.match(overlay, /@Prop openingBoot:\s*boolean\s*=\s*false/);
assert.match(overlay, /showsLoading\(this\.phase\) \|\| this\.openingBoot/);
assert.match(overlay, /constraintSize\(\{ maxWidth:\s*'38%',\s*maxHeight:\s*this\.hudHeight\(this\.capsuleTop\(\)\)/, 'renderStatsHud caps width at 38% and adapts to content');

const gesture = read('components/player/PlayerGestureLayer.ets');
assert.match(gesture, /fingers:\s*2[\s\S]*?onPan\(/, 'zoom pan uses 2 fingers so 1-finger brightness/volume/seek still work');

const errorCard = read('components/player/PlayerErrorCard.ets');
assert.match(errorCard, /@Prop canRetryWithAvPlayer:\s*boolean\s*=\s*false/);
assert.match(errorCard, /用 AVPlayer 重试/);
assert.match(errorCard, /@Prop technicalDetail:\s*string\s*=\s*''/);
assert.match(errorCard, /技术详情/);

const menus = read('components/player/PlayerAnchorMenus.ets');
assert.match(menus, /EXTENDED_PLAYBACK_SPEEDS/);

const buffer = read('components/bt/BtBufferDialog.ets');
assert.match(buffer, /prebufferTargetBytes/);
assert.match(buffer, /重试/);

console.log('P1-4 player polish: 3.5s hide, 600ms OSD linger, cold-start loading, buffer bar, AVPlayer retry, error detail, 2-finger zoom pan & BT real prebuffer passed.');
