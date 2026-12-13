import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { introSkipTarget, outroReached, introOutroStep, introOutroValue, updateIntroOutro, decodeIntroOutros, introOutroOf, INTRO_OUTRO_LIMIT }
  from '../entry/src/main/ets/data/IntroOutroModel.ts';
import { encodePreferences, decodePreferences, DEFAULT_PREFERENCES, withPreferences }
  from '../entry/src/main/ets/data/PreferencesModel.ts';

const cfg = { introEndMs: 90000, outroMs: 60000 };

// introSkipTarget: only inside the intro, never on resume
assert.equal(introSkipTarget(0, false, cfg), 90000);
assert.equal(introSkipTarget(89999, false, cfg), 90000);
assert.equal(introSkipTarget(90000, false, cfg), undefined);
assert.equal(introSkipTarget(5000, true, cfg), undefined);
assert.equal(introSkipTarget(0, false, {}), undefined);
assert.equal(introSkipTarget(0, false, undefined), undefined);
assert.equal(introSkipTarget(0, false, { introEndMs: 0 }), undefined);

// outroReached: unknown or zero duration never fires
assert.equal(outroReached(1_050_000, 1_100_000, cfg), true);
assert.equal(outroReached(1_040_000, 1_100_000, cfg), true);
assert.equal(outroReached(1_039_999, 1_100_000, cfg), false);
assert.equal(outroReached(500, undefined, cfg), false);
assert.equal(outroReached(500, 0, cfg), false);
assert.equal(outroReached(500, NaN, cfg), false);
assert.equal(outroReached(500, 30000, cfg), false); // outro longer than the video
assert.equal(outroReached(1_100_000, 1_100_000, {}), false);

// only-once guard: first playing state decides; seeking back into the intro does not skip again
let s = introOutroStep(undefined, 7, false, 0, 1_100_000, false, cfg);
assert.equal(s.handled, undefined); assert.equal(s.seekTo, undefined);          // not playing yet: nothing consumed
s = introOutroStep(s.handled, 7, true, 1000, 1_100_000, false, cfg);
assert.equal(s.seekTo, 90000); assert.equal(s.handled, 7);
s = introOutroStep(s.handled, 7, true, 2000, 1_100_000, false, cfg);            // user dragged back into the intro
assert.equal(s.seekTo, undefined);
s = introOutroStep(undefined, 8, true, 1000, 1_100_000, false, cfg);            // next item re-arms
assert.equal(s.seekTo, 90000);
s = introOutroStep(undefined, 9, true, 1000, 1_100_000, true, cfg);             // resume: consumed without skipping
assert.equal(s.seekTo, undefined); assert.equal(s.handled, 9);
s = introOutroStep(9, 9, true, 1000, 1_100_000, false, cfg);
assert.equal(s.seekTo, undefined);
// outro reported while playing only
assert.equal(introOutroStep(9, 9, true, 1_050_000, 1_100_000, false, cfg).outro, true);
assert.equal(introOutroStep(9, 9, false, 1_050_000, 1_100_000, false, cfg).outro, false);
assert.equal(introOutroStep(9, 9, true, 1_050_000, undefined, false, cfg).outro, false);

// set-to-current-position values
assert.equal(introOutroValue('intro', 85400, 1_100_000), 85400);
assert.equal(introOutroValue('outro', 1_040_000, 1_100_000), 60000);
assert.equal(introOutroValue('intro', 0, 1_100_000), undefined);
assert.equal(introOutroValue('outro', 1000, undefined), undefined);
assert.equal(introOutroValue('outro', 1_100_000, 1_100_000), undefined);

// update: set, keep the other field, clear, drop empty entry, cap
let list = updateIntroOutro(undefined, 'k1', 'intro', 90000);
list = updateIntroOutro(list, 'k1', 'outro', 60000);
assert.deepEqual(introOutroOf(list, 'k1'), { key: 'k1', introEndMs: 90000, outroMs: 60000 });
list = updateIntroOutro(list, 'k1', 'intro', undefined);
assert.equal(introOutroOf(list, 'k1').introEndMs, undefined);
assert.equal(introOutroOf(list, 'k1').outroMs, 60000);
list = updateIntroOutro(list, 'k1', 'outro', undefined);
assert.equal(list.length, 0);
let many = [];
for (let i = 0; i < INTRO_OUTRO_LIMIT + 5; i++) many = updateIntroOutro(many, `k${i}`, 'intro', 1000);
assert.equal(many.length, INTRO_OUTRO_LIMIT);
assert.equal(many[many.length - 1].key, `k${INTRO_OUTRO_LIMIT + 4}`);

// decode drops junk, keeps the rest
assert.deepEqual(decodeIntroOutros([{ key: 'a', introEndMs: 5000 }, { key: '', introEndMs: 5 }, { key: 'b' }, { key: 'c', outroMs: -1 }, 3, null]),
  [{ key: 'a', introEndMs: 5000, outroMs: undefined }]);
assert.equal(decodeIntroOutros(undefined), undefined);

// preferences round trip and read-modify-write patch leaves other lists alone
const withBoth = withPreferences(DEFAULT_PREFERENCES, { introOutros: [{ key: 'a', introEndMs: 5000 }], folderTracks: [{ key: 'z' }] });
const back = decodePreferences(encodePreferences(withBoth));
assert.equal(back.status, 'valid');
assert.deepEqual(back.settings.introOutros.map((e) => [e.key, e.introEndMs]), [['a', 5000]]);
assert.equal(back.settings.folderTracks.length, 1);
assert.equal(withPreferences(withBoth, { introOutros: [] }).folderTracks.length, 1);
assert.equal(decodePreferences(encodePreferences(DEFAULT_PREFERENCES)).settings.introOutros, undefined);

// wiring: page reuses the F3 folder key, menu has the subpage, no plaintext paths stored
const page = readFileSync('entry/src/main/ets/pages/PlayerPage.ets', 'utf8');
const controller = readFileSync('entry/src/main/ets/player/PlayerController.ets', 'utf8');
assert.match(page, /openWithIntro\(media, engineId, resumeMs\)/, 'initial playback supplies the intro before unpausing');
assert.match(page, /openWithIntro\(media, this\.routeEngineId, target\)/, 'playlist playback supplies the same intro before unpausing');
assert.match(page, /introSkipTarget\(0, \(resumeMs \?\? 0\) > 0, this\.introOutro\)/, 'a saved resume position takes priority');
assert.match(page, /controller\.open\(media, engineId, intro \?\? resumeMs\)/);
assert.doesNotMatch(page, /controller\.seek\(step\.seekTo\)/, 'the first playing event may precede native playback startup');
assert.match(controller, /await engine\.open\(source\);[\s\S]*?await engine\.seek\(openedPositionMs\)[\s\S]*?attachEngineSubscription\(engine, generation\)/,
  'the controller submits the starting seek after open and before the stream can publish playing');
assert.match(page, /introOutroStep\(/);
assert.match(page, /this\.routeFolderKey/);
assert.match(page, /this\.handlePlaybackEnded\(state\)/);
assert.match(page, /已跳过片头/);
const menus = readFileSync('entry/src/main/ets/components/player/PlayerAnchorMenus.ets', 'utf8');
assert.match(menus, /more-intro-outro/);
for (const t of ['片头片尾', '设为当前位置', '清除']) assert.ok(menus.includes(t), t);
assert.ok(readFileSync('entry/src/main/ets/player/PlayerUiModel.ts', 'utf8').includes("'more-intro-outro'"));
console.log('verify-intro-outro: ok');
