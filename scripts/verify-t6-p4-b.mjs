import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { TrackSubtitlePresenter } from '../entry/src/main/ets/player/TrackSubtitleModel.ts';
import { findMatchingSubtitleNames } from '../entry/src/main/ets/media/LocalSubtitleDiscovery.ts';

const read = (path) => readFileSync(new URL(path, import.meta.url), 'utf8');
const page = read('../entry/src/main/ets/pages/PlayerPage.ets');
const port = read('../entry/src/main/ets/player/MpvTrackSubtitlePort.ets');
const model = read('../entry/src/main/ets/player/TrackSubtitleModel.ts');
const picker = read('../entry/src/main/ets/media/DocumentViewSubtitlePicker.ets');

assert.match(port, /setCommandContext\(context/);
assert.match(port, /context\.engineId === 'mpv'/);
assert.match(port, /commandContext\?\.sessionId === context\.sessionId/);
assert.match(port, /this\.player !== undefined/);
assert.match(port, /fileIo\.openSync\(temporaryUri, fileIo\.OpenMode\.READ_ONLY\)/);
assert.match(port, /loadExternalSubtitleTrack\(fdUri, fileName, subtitleLangCode\(fileName\)\)/);
assert.match(port, /const fdUri: string = `fd:\/\/\$\{opened\.fd\}`/);
assert.match(port, /fileIo\.closeSync\(file\)/);
assert.match(port, /release\(\): void/);
assert.match(page, /this\.trackCommandPort\.release\(\)/);
assert.match(port, /setProperty\('sub-delay', delayMs \/ 1000\)/);
assert.match(port, /setProperty\('sub-scale', scalePercent \/ 100\)/);
assert.doesNotMatch(page, /loadExternalSubtitleTrack|setProperty\(/);
const overlay = read('../entry/src/main/ets/components/player/PlayerOverlay.ets');
const menus = read('../entry/src/main/ets/components/player/PlayerAnchorMenus.ets');
assert.match(page, /DocumentViewSubtitlePicker/);
assert.match(page, /requestAddExternalSubtitle\(this\.subtitlePicker/);
assert.match(menus, /选择外挂字幕文件/);
assert.match(menus, /Button\('-100ms'\)/);
assert.match(menus, /function menuResetAction[\s\S]*?Text\('恢复默认'\)/);
assert.match(menus, /menuResetAction\(\(\) => this\.onAdjustDelay\(0\)/);
assert.match(menus, /Button\('\+100ms'\)/);
assert.match(menus, /Slider\(\{[\s\S]*?value: this\.subtitleFontSize/);
assert.match(menus, /副字幕（双字幕）/);
assert.match(port, /setProperty\('secondary-sid'/);
assert.match(port, /setProperty\('sub-font-size'/);
assert.match(port, /setProperty\('sub-bold'/);
assert.match(port, /setProperty\('sub-color'/);
assert.match(port, /setProperty\('sub-border-size'/);
assert.match(port, /setProperty\('sub-shadow-offset'/);
assert.deepEqual(
  findMatchingSubtitleNames('Movie.2026.mkv', ['Other.ass', 'Movie.2026.en.srt', 'Movie.2026.zh-hans.ass', 'Movie.2026.vtt'], ['zh-hans'], 2),
  ['Movie.2026.zh-hans.ass', 'Movie.2026.en.srt']
);
assert.deepEqual(
  findMatchingSubtitleNames('[SubGroup] Frieren - 03 [1080p HEVC].mkv', ['Frieren_EP04_chs.ass', 'Frieren_EP03_chs.ass', 'Frieren_EP03_eng.srt'], ['zh-hans'], 2),
  ['Frieren_EP03_chs.ass', 'Frieren_EP03_eng.srt']
);
assert.deepEqual(
  findMatchingSubtitleNames('Dune.Part.Two.2024.2160p.HEVC.mkv', ['Avatar.2022.srt', 'Dune Part Two 简中.ass'], ['zh-hans'], 2),
  ['Dune Part Two 简中.ass']
);
assert.match(picker, /fileSuffixFilters/);
assert.match(page, /this\.mpvSubtitleCommandsEnabled\(\)/);
assert.match(menus, /仅 MPV 可用/);
assert.match(page, /private historyOpenPending: boolean = false/);
assert.match(page, /this\.historyOpenPending && snapshot\.phase === 'error'/);
assert.doesNotMatch(page, /this\.historyRouteError = this\.routeHasResume && snapshot\.phase === 'error'/);
assert.match(page, /private subtitlePickerInFlight: boolean = false/);
assert.match(page, /onPageHide\(\): void/);
assert.match(page, /onPageShow\(\): void/);
assert.match(page, /if \(this\.subtitlePickerInFlight\) \{/);
assert.match(page, /private teardownPlayer\(\): void/);
assert.match(page, /this\.subtitlePickerInFlight = true/);
assert.match(page, /\.finally\(\(\): void => \{/);
assert.doesNotMatch(page, /this\.mpvSubtitleCommandsEnabled\(\) \? '命令已接收/);
assert.match(page, /commandStatus !== 'pending'/);
assert.match(page, /build\(\) \{\s*Stack\(\) \{\s*this\.playerCanvas\(\)/);
assert.match(overlay, /\.bindPopup\(!compactBottomBar\(this\.widthVp\) && this\.activeMenuRoot === 'subtitle', \{[\s\S]*?builder: this\.subtitlePopupBuilder/);
assert.match(page, /private consumeInPageBack\(\): boolean/);
assert.match(page, /onBackPress\(\): boolean \{\s*if \(this\.consumeInPageBack\(\)\) return true;/);
assert.match(picker, /await forward\(temporaryUri, fileNameOfUri\(temporaryUri\)\)/);
assert.doesNotMatch(`${page}\n${model}\n${picker}`, /console\.|JSON\.stringify|persistPermission/i);
assert.doesNotMatch(model, /private .*Uri\s*=|readonly .*Uri: string/);

class DeferredPort {
  calls = [];
  resolve = undefined;
  async selectAudioTrack() { return { status: 'applied' }; }
  async setSubtitleTrack() { return { status: 'applied' }; }
  async requestAddExternalSubtitle() { return { status: 'applied' }; }
  async setSubtitleScale() { return { status: 'applied' }; }
  async setSubtitleDelay(_context, value) {
    this.calls.push(value);
    return new Promise((resolve) => { this.resolve = resolve; });
  }
}

const portInstance = new DeferredPort();
const presenter = new TrackSubtitlePresenter(portInstance);
presenter.beginMediaSession('p4-b-session', 'mpv');
const first = presenter.adjustSubtitleDelay(250);
assert.equal(presenter.getSnapshot().commandStatus, 'pending');
const second = presenter.adjustSubtitleDelay(250);
await second;
assert.deepEqual(portInstance.calls, [250], 'pending state prevents a second command');
assert.equal(presenter.getSnapshot().subtitleDelayMs, 0);
portInstance.resolve({ status: 'applied' });
await first;
assert.equal(presenter.getSnapshot().subtitleDelayMs, 250);

presenter.beginMediaSession('p4-b-new-session', 'avplayer');
assert.equal(presenter.getSnapshot().subtitleDelayMs, 0, 'media/engine session resets delay');
assert.equal(presenter.getSnapshot().subtitleScalePercent, 100, 'media/engine session resets scale');

const cancelled = new TrackSubtitlePresenter(new DeferredPort());
cancelled.beginMediaSession('p4-b-cancelled', 'mpv');
await cancelled.requestAddExternalSubtitle({
  async pickAndForward() { return 'cancelled'; }
}, {});
assert.equal(cancelled.getSnapshot().commandStatus, 'idle', 'cancelled picker clears pending state');

const unavailable = new TrackSubtitlePresenter(new DeferredPort());
unavailable.beginMediaSession('p4-b-unavailable', 'mpv');
await unavailable.requestAddExternalSubtitle({
  async pickAndForward() { return 'unavailable'; }
}, {});
assert.equal(unavailable.getSnapshot().commandStatus, 'idle', 'unavailable picker clears pending state');

process.stdout.write('T6 P4-B MPV command port, unit mapping, temporary URI, pending/generation, AV disabled, and PlayerPage surface/back checks passed.\n');
