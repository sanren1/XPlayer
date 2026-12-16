import { readSettingsSource } from './settings-source.mjs';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import {
  DEFAULT_PREFERENCES,
  decodePreferences,
  encodePreferences,
  withPreferences
} from '../entry/src/main/ets/data/PreferencesModel.ts';

const read = (path) => readFileSync(new URL(path, import.meta.url), 'utf8');
const modelSource = read('../entry/src/main/ets/data/PreferencesModel.ts');
const storeSource = read('../entry/src/main/ets/data/Preferences.ets');
const home = read('../entry/src/main/ets/pages/HomePage.ets');
const playback = read('../entry/src/main/ets/components/home/HomePlayback.ets');
const player = read('../entry/src/main/ets/pages/PlayerPage.ets');
const engineFacts = read('../entry/src/main/ets/player/EngineFacts.ets');
const moduleProfile = read('../entry/src/main/module.json5');
const packageProfile = read('../entry/oh-package.json5');
const panel = readSettingsSource();

assert.deepEqual(decodePreferences('').settings, DEFAULT_PREFERENCES);
assert.deepEqual(decodePreferences('{broken').settings, DEFAULT_PREFERENCES);
assert.deepEqual(decodePreferences('{"schemaVersion":1,"defaultEngine":"mpv","rememberPlaybackPosition":false,"extra":true}').settings,
  { ...DEFAULT_PREFERENCES, defaultEngine: 'mpv', rememberPlaybackPosition: false }); // unknown keys are ignored
assert.deepEqual(decodePreferences('{"schemaVersion":1,"defaultEngine":"mpv","rememberPlaybackPosition":false}').settings,
  { ...DEFAULT_PREFERENCES, defaultEngine: 'mpv', rememberPlaybackPosition: false });
assert.equal(encodePreferences({ schemaVersion: 1, defaultEngine: 'invalid', rememberPlaybackPosition: true }), undefined);
const materialPatched = withPreferences(DEFAULT_PREFERENCES, {
  immersiveMaterialEnabled: false,
  immersiveMaterialLevel: 'exquisite'
});
assert.equal(materialPatched.immersiveMaterialEnabled, false);
assert.equal(materialPatched.immersiveMaterialLevel, 'exquisite');
const materialRoundTrip = decodePreferences(encodePreferences(materialPatched)).settings;
assert.equal(materialRoundTrip.immersiveMaterialEnabled, false);
assert.equal(materialRoundTrip.immersiveMaterialLevel, 'exquisite');
const materialPreserved = withPreferences(materialRoundTrip, { defaultEngine: 'mpv' });
assert.equal(materialPreserved.immersiveMaterialEnabled, false);
assert.equal(materialPreserved.immersiveMaterialLevel, 'exquisite');

assert.match(modelSource, /PREFERENCES_SCHEMA_VERSION: number = 2/);
assert.match(modelSource, /defaultEngine: DefaultEngine/);
assert.match(modelSource, /rememberPlaybackPosition: boolean/);
assert.match(modelSource, /data\['defaultEngine'\] !== 'avplayer'/);
assert.match(modelSource, /typeof data\['rememberPlaybackPosition'\] !== 'boolean'/);
assert.match(modelSource, /settings: DEFAULT_PREFERENCES/);
assert.match(storeSource, /let writeTail: Promise<void> = Promise\.resolve\(\)/);
assert.match(storeSource, /writeTail = operation\.then/);
assert.match(storeSource, /await store\.flush\(\)/);
assert.doesNotMatch(storeSource, /delete|remove/i);
// UI rebuild plan 1: settings moved into components/settings/SettingsPanel.ets with only working fields
// (默认播放引擎, 保存观看记录, 关于); the old 字幕/目录播放/HDR/硬件解码 copy is retired. The no-fake-control rule
// (no HDR/硬件解码 buttons) moved to verify-home-invariants.mjs; the licence stays asserted here.
assert.match(panel, /SwitchRow\(\{ title: '保存观看记录', on: this\.remember \}\)/);
assert.match(panel, /this\.remember = this\.settings\.rememberPlaybackPosition/);
assert.match(panel, /withPreferences\(this\.settings, \{[\s\S]*?rememberPlaybackPosition: this\.remember/);
assert.match(panel, /关于/);
assert.match(panel, /this\.audioLang0 = levelIndex\(audioPriority, 0, AUDIO_LANGUAGES\)/);
assert.match(panel, /this\.subLang2 = levelIndex\(subtitlePriority, 2, SUBTITLE_LANGUAGES\)/);
assert.match(panel, /withPreferences\(this\.settings, \{[\s\S]*?\baudioLanguagePriority,\s*subtitleLanguagePriority\b/);
assert.match(panel, /GPL-3\.0/);
// Eight categories, grouped per the settings design.
assert.match(panel, /CATEGORY_TITLES: string\[\] = \['外观与通用', '播放与控制', '画质与声音', '字幕', '海报墙', 'BT 与下载', '存储与数据', '关于'\]/);
for (const t of ["SelectRow({ title: '长按倍速'", "SwitchRow({ title: '自动加载外挂字幕'", '清除文件夹记忆', '清除缩略图缓存', '清除播放记录']) assert.ok(panel.includes(t), t);
assert.match(panel, /const longPressSpeed: number = LONG_PRESS_SPEEDS\[this\.longPressIndex\] \?\? 2;/);
assert.match(panel, /longPressSpeed === \(this\.settings\.longPressSpeed \?\? 2\)[\s\S]*?this\.onChange\(withPreferences\(this\.settings, \{[\s\S]*?\blongPressSpeed,/);
assert.match(panel, /autoLoadSubtitles: this\.autoLoadSubtitles/);
assert.match(panel, /folderTracks: \[\], introOutros: \[\]/);
assert.match(panel, /clearThumbnailCache\(/);
assert.match(read('../entry/src/main/ets/media/MediaInfoProbe.ets'), /export async function clearThumbnailCache/);
assert.match(player, /this\.prefs\.longPressSpeed \?\? 2/);
assert.doesNotMatch(player, /2\.0× 倍速播放中/);
assert.doesNotMatch(read('../entry/src/main/ets/components/player/PlayerOverlay.ets'), /2\.0× 倍速播放中/);
assert.match(player, /autoLoadSubtitles === false\) return/);
assert.match(panel, /options: \['AVPlayer', 'MPV'\]/);
// The reported hardware-decode state is read from the engine, not from settings.
assert.match(engineFacts, /hwdec-current/);
// The subtitle scale contract is the player-side 75-150% bound in PlayerAnchorMenus.
const anchorMenus = read('../entry/src/main/ets/components/player/PlayerAnchorMenus.ets');
assert.match(anchorMenus, /SUBTITLE_SCALE_MIN_PERCENT/);
assert.match(anchorMenus, /SUBTITLE_SCALE_MAX_PERCENT/);
assert.match(home, /new PreferencesStore/);
// The route carries the saved remember flag; with it off, nothing resumes and 继续观看 is empty.
assert.match(playback, /rememberPlaybackPosition: remember/);
assert.match(home, /localRoute\(media, engine, historyEntry, this\.settings\.rememberPlaybackPosition/);
assert.match(playback, /!r\.completed && remember\) route\.resumePositionMs/);
assert.match(home, /this\.settings\.rememberPlaybackPosition \? this\.recent : \[\]/);
assert.match(player, /readonly rememberPlaybackPosition: boolean/);
assert.match(player, /rememberPlaybackPosition: boolean/);
assert.match(player, /if \(!this\.rememberPlaybackPosition\) return Promise\.resolve\(\)/);
assert.match(player, /rememberValue !== undefined && typeof rememberValue !== 'boolean'/);
assert.match(player, /rememberValue === undefined \? true/);
assert.doesNotMatch(`${moduleProfile}\n${packageProfile}`, /WRITE_IMAGEVIDEO/);
assert.deepEqual(JSON.parse(moduleProfile).module.requestPermissions.map((item) => item.name),
  ['ohos.permission.INTERNET', 'ohos.permission.GET_NETWORK_INFO', 'ohos.permission.FILE_ACCESS_PERSIST', 'ohos.permission.KEEP_BACKGROUND_RUNNING', 'ohos.permission.VIBRATE']);
assert.match(packageProfile, /"dependencies": \{\s*"@mpv-ohos\/mpv-arkts": "1\.0\.0"/);
// pages/Index.ets (P0 harness) was deleted in UI rebuild plan 1; its hash pin is retired.
// SettingsPage carried a "设置已载入 / 使用默认设置 / 读取失败，使用默认设置" status
// line. The V4 overlay has no equivalent, and plan 8 does not ask for one, so the
// assertion is dropped rather than re-pointed at something that does not exist.
// The About version string is no longer asserted here either: verify-release-identity.mjs
// derives it from the manifest and asserts the panel matches, which is strictly
// stronger than a hardcoded literal and cannot drift.
process.stdout.write('T6 settings model/store, settings panel, explicit engine choice, remember=false gate, and permission/dependency checks passed.\n');
