import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const read = (path) => readFileSync(new URL(path, import.meta.url), 'utf8');

const ability = read('../entry/src/main/ets/entryability/EntryAbility.ets');
const home = read('../entry/src/main/ets/pages/HomePage.ets');
const playback = read('../entry/src/main/ets/components/home/HomePlayback.ets');
const page = read('../entry/src/main/ets/pages/PlayerPage.ets');
const presenter = read('../entry/src/main/ets/player/PlayerControlsPresenter.ets');
const mpv = read('../entry/src/main/ets/player/MpvPlayerEngine.ets');
const runtime = read('../entry/src/main/ets/player/PlayerRuntime.ets');
const factory = read('../entry/src/main/ets/player/DefaultPlayerEngineFactory.ets');
const controller = read('../entry/src/main/ets/player/PlayerController.ets');
const manifest = JSON.parse(read('../entry/src/main/resources/base/profile/main_pages.json'));
const moduleProfile = JSON.parse(read('../entry/src/main/module.json5'));
const packageProfile = JSON.parse(read('../entry/oh-package.json5'));

// V4 replaces the old multi-page shell with Home + Player routes.
assert.match(ability, /loadContent\('pages\/HomePage'\)/);
assert.doesNotMatch(ability, /loadContent\('pages\/Index'\)/);
assert.deepEqual(manifest.src, ['pages/HomePage', 'pages/PlayerPage', 'pages/PosterDetailPage', 'pages/AggregateDetailPage']);
// pages/Index.ets (P0 harness, never routed) was deleted in UI rebuild plan 1; its hash pin is retired.

// Only real items reach the PlayerPage route (the rebuilt home has no preview items at all, and the
// player itself rejects preview:// below); the saved default engine is the click target for each video.
assert.match(playback, /interface PlayerRouteParams[\s\S]*?media: MediaItem[\s\S]*?engineId: PlayerEngineId[\s\S]*?rememberPlaybackPosition: boolean/);
assert.match(playback, /pushUrl\(\{ url: 'pages\/PlayerPage', params: route \}\)/);
assert.doesNotMatch(home, /preview:\/\//);
assert.match(home, /defaultEngine/);
assert.doesNotMatch(home, /uri\.split|uri\.substring|decodeURIComponent|fileName|filePath|console\.|hilog\./i);
// Case-sensitive on purpose: @LocalStorageProp is a legitimate injection binding,
// while the lowercase AppStorage global, file copying and media serialization are not.
assert.doesNotMatch(home, /copyFile|localStorage|JSON\.stringify/);

// PlayerPage accepts only the minimal route payload and rejects preview:// without displaying URI details.
assert.match(page, /router\.getParams\(\)/);
assert.match(page, /interface PlayerRoute/);
assert.match(page, /hasOnlyKeys\(route, \['media', 'engineId', 'resumePositionMs', 'rememberPlaybackPosition',\s*'historyEntry', 'playlist', 'playlistIndex', 'folderKey']\)/);
assert.match(page, /hasOnlyKeys\(media, \['id', 'uri', 'title', 'durationMs', 'displayTitle'\]\)/);
assert.match(page, /displayTitle !== undefined && \(typeof displayTitle !== 'string' \|\| displayTitle\.trim\(\)\.length === 0\)/);
assert.match(page, /typeof id !== 'string'/);
assert.match(page, /typeof uri !== 'string'/);
assert.match(page, /typeof title !== 'string'/);
assert.match(page, /uri\.startsWith\('preview:\/\/'\)/);
assert.match(page, /typeof duration !== 'number'|duration !== undefined/);
assert.match(page, /const normalizedMedia: MediaItem/);
assert.doesNotMatch(page, /uri\.split|decodeURIComponent|filePath|console\.|hilog\./i);
// Network routes resolve internal lease identifiers via the registry.
assert.doesNotMatch(page, /uri\.substring\(/);
assert.match(page, /WebDavPlaybackLeaseRegistry\.leaseIdOf\(media\.uri\)/);
assert.doesNotMatch(page, /JSON\.stringify|localStorage/);

// AVPlayer is opened only after native surface creation provides a non-empty ID.
assert.match(page, /avSurfaceController: XComponentController/);
assert.match(page, /override onSurfaceCreated\(surfaceId: string\)[\s\S]*?this\.onCreated\(surfaceId\)/);
assert.match(page, /new AvSurfaceController\(\s*\(surfaceId: string\): void => this\.onAvSurfaceLoad\(surfaceId\)/);
assert.match(page, /routeEngineId === 'avplayer' && this\.avSurfaceId\.length === 0\) return/);
assert.match(page, /private onAvSurfaceLoad\(surfaceId: string\)[\s\S]*?surfaceId === ''\) return;[\s\S]*?this\.avSurfaceId = surfaceId;[\s\S]*?this\.openWhenReady\(\)/);
assert.match(factory, /new AvPlayerEngine\(surfaceId\)/);
assert.match(runtime, /createLocalPlayerController/);

// MPV is created first, hands its controller to the host, and opens only at ready + native Surface.
assert.match(page, /mpvSurfaceController: Player \| undefined/);
assert.match(page, /mpvSurfaceReady/);
assert.match(page, /createLocalPlayerController\([\s\S]*mpvSurfaceController/);
assert.match(page, /controller: this\.mpvSurfaceController/);
const trackPort = read('../entry/src/main/ets/player/MpvTrackSubtitlePort.ets');
assert.match(trackPort, /private pendingToneMapping: ToneMappingMode = 'auto';/);
assert.match(trackPort, /this\.applyToneMapping\(\);\s*for \(const option of \['hdr-compute-peak', 'audio-spdif'\]\) \{\s*try \{\s*attached\.native\.setProperty\(option, option === 'audio-spdif' \? '' : 'auto'\)/);
assert.doesNotMatch(trackPort, /setProperty\('audio-channels', 'stereo'\)/);
assert.match(mpv, /notifySurfaceController\(this\.player\)/);
assert.match(mpv, /notifySurfaceController\(undefined\)/);
assert.match(mpv, /hasNativeSurfaceAttached\(\)/);
assert.match(mpv, /if \(!this\.mpvReady[\s\S]*const surfaceReady: boolean = this\.player\.hasNativeSurfaceAttached\(\) \|\| this\.backgroundAudioOnly;\s*if \(!surfaceReady\) return;/);
assert.match(mpv, /this\.player\.open\(new Media\(uri\), false\)/);
assert.doesNotMatch(mpv, /setInterval|while\s*\(|sleep\(/);

// Retry is a Presenter command reachable only from an explicit user click; the page never calls switchEngine.
assert.match(presenter, /canRetryWithMpv/);
assert.match(presenter, /async retryWithMpv\(\)/);
assert.match(presenter, /await this\.controller\.switchEngine\('mpv'\)/);
assert.match(page, /this\.presenter\.retryWithMpv\(\)/);
assert.doesNotMatch(page, /\.switchEngine\(/);
assert.match(controller, /Explicit switch only/);
assert.doesNotMatch(controller, /catch\s*\([^)]*\)\s*\{[^}]*switchEngine\(/);

// Page teardown cancels view subscriptions, clears the MPV callback, and releases the controller idempotently.
assert.match(page, /aboutToDisappear\(\): void/);
assert.match(page, /this\.presenter\.dispose\(\)/);
assert.match(page, /this\.controller\.release\(\)/);
assert.match(page, /this\.unsubscribePresenter = undefined/);
assert.match(page, /this\.mpvSurfaceController = undefined/);
assert.match(presenter, /dispose\(\): void/);
assert.match(presenter, /this\.unsubscribeController = undefined/);
assert.match(controller, /Repeated calls return the same completion/);

// Existing scope protections remain active in the migrated T6 check.
assert.deepEqual(moduleProfile.module.requestPermissions.map((item) => item.name),
  ['ohos.permission.INTERNET', 'ohos.permission.GET_NETWORK_INFO', 'ohos.permission.FILE_ACCESS_PERSIST', 'ohos.permission.KEEP_BACKGROUND_RUNNING', 'ohos.permission.VIBRATE']);
assert.deepEqual(Object.keys(packageProfile.dependencies).sort(), ['@mpv-ohos/mpv-arkts', 'libxplayer_smb.so', 'libxplayer_torrent.so']);

process.stdout.write('T6 real Picker-to-dual-engine routing, Surface gates, explicit retry, and release checks passed.\n');
