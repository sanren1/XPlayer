import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';

const read = (path) => readFileSync(new URL(`../entry/src/main/${path}`, import.meta.url), 'utf8').replaceAll('\r\n', '\n');
const ctl = read('ets/player/PlayerPipController.ets');
const page = read('ets/pages/PlayerPage.ets');

// Plan 1: controller is created ahead of the click; the click goes through autoStart, not startPiP.
assert.match(ctl, /prepare\(context: common\.UIAbilityContext[\s\S]*?await this\.create\(/);
assert.match(page, /this\.pipController\.prepare\(/);
assert.match(page, /this\.preparePip\(state\)/);
assert.doesNotMatch(ctl, /navigationId/, 'router: no navigationId');
const auto = ctl.match(/private async startViaAutoStart\([\s\S]*?\n  \}\n/)[0];
assert.match(auto, /getPiPSettingSwitch\(\)[\s\S]*?setAutoStartEnabled\(true\)[\s\S]*?handlers\.onBackground\(false\)/);
assert.doesNotMatch(auto, /startPiP/, 'autoStart path never calls startPiP');
// autoStart is on only between the click and STARTED/timeout/failure.
assert.match(auto, /finally \{[\s\S]*?setAutoStartEnabled\(false\)/);
assert.equal((ctl.match(/setAutoStartEnabled\(true\)/g) ?? []).length, 1);
assert.match(ctl, /AUTO_START_TIMEOUT_MS: number = 1500/);
assert.match(auto, /setTimeout\([\s\S]*?resolve\(false\), AUTO_START_TIMEOUT_MS\)/);
assert.match(auto, /if \(!\(await controller\.getPiPSettingSwitch\(\)\)\) return false/);
assert.match(auto, /catch \(_\) \{[\s\S]*?return false/);

// Plan 2 fallback: wait a frame, startPiP, and leave the foreground only after STARTED.
assert.match(ctl, /startViaAutoStart\([\s\S]*?await this\.waitForFrame\(\);[\s\S]*?await controller\.startPiP\(\);[\s\S]*?this\.notifyStarted\(\)/);
assert.match(ctl, /FRAME_WAIT_MS: number = 160/);
assert.doesNotMatch(ctl, /ABOUT_TO_START/, 'no backgrounding on ABOUT_TO_START');
assert.match(ctl, /state === PiPWindow\.PiPState\.STARTED[\s\S]*?this\.notifyStarted\(\)/);
assert.match(ctl, /private notifyStarted\(\): void \{[\s\S]*?this\.startedSignal\?\.\(\);[\s\S]*?this\.moveToBackground\(this\.handlers\)/);
assert.match(ctl, /private moveToBackground\([\s\S]*?this\.backgrounded[\s\S]*?handlers\?\.onBackground\(true\)/);
assert.match(ctl, /this\.backgrounded = false/);
assert.match(ctl, /onBackground: \(preferMinimize: boolean\) => Promise<void>;/);
assert.match(page, /onBackground: async \(preferMinimize: boolean\)[\s\S]*?getLastWindow\(host\)\)\.minimize\(\)[\s\S]*?host\.moveAbilityToBackground\(\)/);
assert.match(page, /if \(preferMinimize\)/);
assert.doesNotMatch(page, /no explicit minimize/);

// PiP window ratio: 16:9 fallback for unknown size, surface unscaled while PiP is requested/active.
import { pipContentSize } from '../entry/src/main/ets/player/PlayerUiModel.ts';
assert.deepEqual(pipContentSize('unknown', 'unknown'), { width: 1920, height: 1080 });
assert.deepEqual(pipContentSize(1920, 'unknown'), { width: 1920, height: 1080 });
assert.deepEqual(pipContentSize(1920, 800), { width: 1920, height: 800 });
assert.deepEqual(pipContentSize(720, 1280), { width: 720, height: 1280 });
assert.match(page, /if \(active\) \{\s*(?:this\.freeRotateDeg = 0;\s*)?(?:if \(this\.currentEngineId\(\) === 'mpv'\) this\.trackCommandPort\.setTemporaryViewportReset\(true\);\s*)?this\.preparePip\(this\.controller\.getState\(\)\)/);
assert.match(page, /onRestore: \(\) => \{\s*if \(!this.teardownCompleted\) this.pipActive = false;/);
const source = stripTypeScriptTypes(ctl.replace(/^import .*$/gm, ''));
const { PlayerPipController } = await import('data:text/javascript,' + encodeURIComponent(source));
const pip = new PlayerPipController();
const sizes = [];
const windowStub = { updateContentSize: (...size) => sizes.push(size), off() {} };
for (let i = 0; i < 2; i++) {
  pip.controller = windowStub;
  pip.updateContentSize(1920, 1080);
  pip.notifyStarted();
  pip.updateContentSize(720, 1280);
  pip.updateContentSize(720, 1280);
  pip.updateContentSize(1920, 800);
  pip.detach(windowStub);
}
assert.deepEqual(sizes, [[720, 1280], [1920, 800], [720, 1280], [1920, 800]]);
assert.match(page, /pipContentSize\(state\.mediaPlaybackInfo\.videoWidthPx/);
assert.match(page, /this\.pipRequested = true;\s*this\.pipLayout = true;/);
assert.match(page, /this\.pipLayout = active;/);
assert.equal((page.match(/scale\(\{ x: this\.pipLayout \? 1 : this\.videoScale \* this\.zoomScale \* this\.mirrorScaleX\(\)/g) ?? []).length, 1);
assert.equal((page.match(/scale\(\{ x: this\.pipLayout \? 1 : this\.zoomScale \* this\.mirrorScaleX\(\), y: this\.pipLayout \? 1 : this\.zoomScale \* this\.mirrorScaleY\(\) \}\)/g) ?? []).length, 1);
assert.equal((page.match(/translate\(\{ x: this\.pipLayout \? 0 : this\.panX/g) ?? []).length, 2);
