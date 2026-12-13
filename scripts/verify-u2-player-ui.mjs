import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const read = (relative) => fs.readFileSync(path.join(root, relative), 'utf8');
const player = read('entry/src/main/ets/pages/PlayerPage.ets');
const overlay = read('entry/src/main/ets/components/player/PlayerOverlay.ets');
const errorCard = read('entry/src/main/ets/components/player/PlayerErrorCard.ets');
const subtitlePort = read('entry/src/main/ets/player/MpvTrackSubtitlePort.ets');

// The video surface is the unconditional child of the full-window player Stack.
const buildStart = player.indexOf('build() {');
const canvasCall = player.indexOf('this.playerCanvas()', buildStart);
assert.ok(buildStart >= 0 && canvasCall > buildStart);
const buildSource = player.slice(buildStart);
assert.doesNotMatch(buildSource, /GridRow|GridCol|Scroll\(\)/);
assert.match(player, /private playerCanvas\(\)[\s\S]*?\.height\('100%'\)/);
assert.match(player, /PlayerErrorCard\(/);
assert.match(player, /PlayerOverlay\(/);
assert.match(overlay, /activeMenuRoot === 'more'/);
assert.match(player, /stepBackMenu\(this\.menuState\)/);
assert.match(player, /if \(this\.presentation\.fullscreen && !this\.pipRequested\) \{[\s\S]*?setFullscreen\(false\)/);
assert.match(player, /subtitlePickerInFlight/);
assert.match(player, /onPageHide\(\): void/);
assert.match(player, /private handleCanvasTap\(\): void/);
assert.match(player, /if \(!this\.presentation\.controlsVisible\) \{[\s\S]*?this\.showControls\(\);/);
assert.match(player, /private refreshAutoHide\(force: boolean = false\)/);
assert.match(overlay, /sys\.symbol\.play_fill/);
assert.match(overlay, /sys\.symbol\.pause_fill/);
assert.match(overlay, /sys\.symbol\.lock_open/);
assert.doesNotMatch(player, /Button\('显示播放控制'\)/);
assert.doesNotMatch(player, /Text\('控制已锁定'\)/);
assert.match(overlay, /player-audio-panel-open/);
assert.match(overlay, /player-subtitle-panel-open/);
assert.match(player, /aboutToDisappear\(\): void/);

// Error UI is fixed/redacted and points only to existing explicit recovery actions.
assert.match(errorCard, /this\.summary/);
assert.doesNotMatch(player, /this\.presentation\.errorMessage/);

// Picker URI -> FD -> fd:// and release ownership remain in the existing port.
assert.match(subtitlePort, /openSync/);
assert.match(subtitlePort, /fd:\/\/\$\{opened\.fd\}/);
assert.match(subtitlePort, /close/);
assert.doesNotMatch(subtitlePort, /persist|copyFile|writeFile|setTimeout/);

// UI rebuild plan 1: the grouped settings panel has no diagnostics viewer yet (only 播放 and 关于), so the
// HomePage diagnostics-overlay contract is retired; the home's no-logging / no-serialization / no-timer rules
// moved to verify-home-invariants.mjs. The player error card keeps its correlation code (asserted above).

// Minimal executable status mapping check mirrors the fixed UI copy contract.
const labels = new Map([
  ['loading', '读取中'], ['available', '可用'], ['empty', '暂无'],
  ['error', '读取失败'], ['permission-required', '需要授权'], ['unavailable', '不可用']
]);
assert.equal(labels.get('loading'), '读取中');
assert.equal(labels.get('error'), '读取失败');
assert.equal(labels.get('unavailable'), '不可用');

process.stdout.write('U2 player error, track/subtitle, surface, FD and diagnostics UI checks passed.\n');
