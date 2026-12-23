import { readSettingsSource } from './settings-source.mjs';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { deduplicateAndSortContinueWatching, updateContinueWatching } from '../entry/src/main/ets/data/ContinueWatchingModel.ts';

const read = (path) => readFileSync(new URL(path, import.meta.url), 'utf8');
const ability = read('../entry/src/main/ets/entryability/EntryAbility.ets');
const manifest = JSON.parse(read('../entry/src/main/resources/base/profile/main_pages.json'));
const moduleProfile = JSON.parse(read('../entry/src/main/module.json5'));
const packageProfile = JSON.parse(read('../entry/oh-package.json5'));
const mediaItem = read('../entry/src/main/ets/media/MediaItem.ets');
const repository = read('../entry/src/main/ets/media/HomeMediaRepository.ets');
const picker = read('../entry/src/main/ets/media/DocumentPickerAdapter.ets');
const continueModel = read('../entry/src/main/ets/data/ContinueWatchingModel.ts');
const homePage = read('../entry/src/main/ets/pages/HomePage.ets');
const settingsPanel = readSettingsSource();
// The V4 shell deleted SettingsPage, NetworkPage and FloatingHomeNavigation: they
// are absent from main_pages.json, so they cannot be routed. Their contracts are
// re-pointed at the live surfaces below rather than dropped. The P2 isolation scan
// stays on the media layer, which is what it was actually about -- HomePage itself
// legitimately reaches the player in order to launch playback.
const p2Sources = [repository, picker, continueModel].join('\n');

// pages/Index.ets (P0 harness, never routed) was deleted in UI rebuild plan 1; its hash pin is retired.
assert.match(ability, /loadContent\('pages\/HomePage'\)/, 'T6 HomePage must be the default launch page');
assert.deepEqual(manifest.src, ['pages/HomePage', 'pages/PlayerPage', 'pages/PosterDetailPage', 'pages/AggregateDetailPage']);
assert.equal(manifest.src.filter((page) => page === 'pages/PlayerPage').length, 1,
  'P3 player route must remain registered');
assert.deepEqual(moduleProfile.module.requestPermissions.map((item) => item.name),
  ['ohos.permission.INTERNET', 'ohos.permission.GET_NETWORK_INFO', 'ohos.permission.FILE_ACCESS_PERSIST', 'ohos.permission.KEEP_BACKGROUND_RUNNING', 'ohos.permission.VIBRATE']);
assert.deepEqual(Object.keys(packageProfile.dependencies).sort(), ['@mpv-ohos/mpv-arkts', 'libxplayer_smb.so', 'libxplayer_torrent.so']);

assert.match(mediaItem, /interface MediaItem/);
assert.doesNotMatch(mediaItem, /\bfd\??\s*:/i, 'MediaItem must not contain or persist a file descriptor');
assert.match(continueModel, /interface ContinueWatchingEntry/);
assert.match(continueModel, /mediaId: string/);
assert.doesNotMatch(continueModel.slice(continueModel.indexOf('export interface ContinueWatchingEntry'), continueModel.indexOf('\n}')), /uri|title|path|fileName|fd\??\s*:/i);
assert.match(repository, /class SessionSelectionMediaSource implements MediaSource/);
assert.match(repository, /status: this\.selectedItems\.length > 0 \? 'permission-required' : 'empty'/,
  'a picker URI must not be treated as readable media before device verification');
assert.match(repository, /export interface MediaSource/);
assert.doesNotMatch(repository, /PhotoAccessHelper|READ_IMAGEVIDEO|system-videos/);
assert.doesNotMatch(repository, /PREVIEW_ITEMS|preview:\/\/development|开发预览短片/);
assert.doesNotMatch(homePage, /开发预览/);
assert.match(repository, /permission-required/);
assert.match(homePage, /status === 'error'/);
assert.match(homePage, /status === 'loading'/);
// UI rebuild plan 1: the GridRow shell and openMedia are gone; layout and sort choices persist through
// the read-modify-write preferences update.
assert.match(homePage, /this\.update\(\{ homeLayout: layout \}\)/);
assert.match(homePage, /this\.update\(\{ sortField: field, sortAscending: ascending \}\)/);
assert.match(picker, /new picker\.DocumentViewPicker\(context\)/);
assert.match(picker, /documentPicker\.select\(options\)/);
assert.doesNotMatch(p2Sources, /PlayerController|PlayerEngine|new Player\(|copyFile|copyFileSync|fileIo\.|hilog\.|console\./);
assert.doesNotMatch(repository, /uri\.split|uri\.substring|decodeURIComponent/);
// UI rebuild plan 1: settings live in components/settings/SettingsPanel.ets (播放 with the engine choice, 关于);
// the subtitle section is intentionally absent (verify-home-ui.mjs asserts that).
assert.match(settingsPanel, /播放/);
assert.match(settingsPanel, /MPV/);
assert.match(settingsPanel, /关于/);

const merged = deduplicateAndSortContinueWatching([
  { mediaId: 'b', positionMs: 10, durationMs: 100, lastPlayedAtMs: 200 },
  { mediaId: 'a', positionMs: 20, durationMs: 100, lastPlayedAtMs: 100 },
  { mediaId: 'b', positionMs: 15, durationMs: 100, lastPlayedAtMs: 300 },
  { mediaId: 'invalid', positionMs: -1, durationMs: 100, lastPlayedAtMs: 500 }
]);
assert.deepEqual(merged.map((entry) => entry.mediaId), ['b', 'a'], 'dedupe and order newest-first');
assert.equal(merged[0].positionMs, 15, 'the newest duplicate wins');
const updated = updateContinueWatching(merged, { mediaId: 'a', positionMs: 45, durationMs: 100, lastPlayedAtMs: 400 });
assert.deepEqual(updated.map((entry) => entry.mediaId), ['a', 'b'], 'updates are re-sorted newest-first');
assert.equal(updated[0].positionMs, 45, 'update replaces the previous progress for the same media id');

process.stdout.write('P2 static scope and Continue Watching logic checks passed.\n');


