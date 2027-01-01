// Safety and lifecycle invariants of the rebuilt home (UI rebuild plan 1, Task 12).
// These used to be asserted against the old HomePage/Index structure; they are
// carried over here against the files that own them now.
import assert from 'node:assert/strict';
import { readdirSync, readFileSync } from 'node:fs';

const read = (path) => readFileSync(new URL(`../${path}`, import.meta.url), 'utf8');
const ets = 'entry/src/main/ets/';
const dirFiles = (dir) => readdirSync(new URL(`../${ets}${dir}`, import.meta.url), { recursive: true })
  .filter((name) => /\.(?:ets|ts)$/.test(name)).map((name) => `${ets}${dir}/${name}`);
const uiFiles = [`${ets}pages/HomePage.ets`, `${ets}media/ServerBrowser.ets`, `${ets}data/HomePageModel.ts`,
  ...dirFiles('components/home'), ...dirFiles('components/settings')];
const ui = uiFiles.map(read).join('\n');
const home = read(`${ets}pages/HomePage.ets`);
const playback = read(`${ets}components/home/HomePlayback.ets`);
const browser = read(`${ets}media/ServerBrowser.ets`);
const sheet = read(`${ets}components/home/ServerSheet.ets`);
const ability = read(`${ets}entryability/EntryAbility.ets`);
const routes = JSON.parse(read('entry/src/main/resources/base/profile/main_pages.json'));
const moduleProfile = JSON.parse(read('entry/src/main/module.json5'));
const block = (source, start, end) => {
  const from = source.indexOf(start);
  const to = source.indexOf(end, from + start.length);
  assert.ok(from >= 0 && to > from, `missing block ${start}`);
  return source.slice(from, to);
};

// Permissions: only network and persistent folder grants; no media-library or extra permissions.
assert.deepEqual(moduleProfile.module.requestPermissions.map((item) => item.name),
  ['ohos.permission.INTERNET', 'ohos.permission.GET_NETWORK_INFO', 'ohos.permission.FILE_ACCESS_PERSIST', 'ohos.permission.KEEP_BACKGROUND_RUNNING', 'ohos.permission.VIBRATE']);
assert.doesNotMatch(ui, /READ_IMAGEVIDEO|ACCESS_USER_FULL_DISK|PhotoAccessHelper|requestPermissionsFromUser/);

// The home never drives a player engine directly: no AVPlayer/mpv imports, no controller, no engine switch.
assert.doesNotMatch(ui, /@ohos\.multimedia\.media|@kit\.MediaKit|(?:from\s*|import\s*|import\s*\(\s*)['"]@mpv-ohos\/mpv-arkts['"]|PlayerController|PlayerEngineFactory|new Player\(/);
assert.deepEqual([...ui.matchAll(/from '[^']*\/player\/([^']+)'/g)].map((m) => m[1]), ['PlayerEngine', 'PlayerEngine', 'PlayerUiModel', 'SubtitleFontFiles', 'PlayerUiModel', 'SubtitleFontFiles']); // HomePage, HomePlayback (PlayerEngineId), SettingsContent and SubtitlesSettingsPage (SubtitleFontFiles)
assert.match(home, /import \{ PlayerEngineId \} from '\.\.\/player\/PlayerEngine'/);
assert.doesNotMatch(ui, /switchEngine\(|auto\w*Fallback|autoPlay(?!Next)/i, 'no silent engine fallback from the home');
assert.match(home, /onPlay: \(p: string\) => this\.play\(p, this\.settings\.defaultEngine\)/);
assert.match(home, /onPlayWith: \(p: string, engine: 'avplayer' \| 'mpv'\) => this\.play\(p, engine\)/);

// Routing: the three registered pages only, and the home only ever pushes the player or poster detail route.
assert.deepEqual(routes.src, ['pages/HomePage', 'pages/PlayerPage', 'pages/PosterDetailPage', 'pages/AggregateDetailPage']);
assert.match(ability, /loadContent\('pages\/HomePage'\)/);
const pushes = [...ui.matchAll(/pushUrl\(/g)].length;
assert.equal(pushes, 2, 'two push sites (player and poster detail)');
assert.match(playback, /pushUrl\(\{ url: 'pages\/PlayerPage', params: route \}\)/);
assert.match(read(`${ets}components/home/PosterDetailBridge.ets`), /pushUrl\(\{ url: 'pages\/PosterDetailPage', params \}\)/);
assert.match(playback, /interface PlayerRouteParams \{[\s\S]*?media: MediaItem;[\s\S]*?engineId: PlayerEngineId;[\s\S]*?rememberPlaybackPosition: boolean;/);

// Network playback: one shared lease for the directory, no history; a failed push releases the lease.
const playNetwork = block(home, 'private async playNetwork', 'private openContinue');
const homeEntries = read(`${ets}components/home/HomeEntries.ets`);
assert.match(homeEntries, /const uri: string = WebDavPlaybackLeaseRegistry\.itemUri\(leaseId, index\);\s*return \{ id: uri, uri, title: baseName\(video\.relativePath\) \};/);
assert.match(playNetwork, /this\.beginNetworkOpening\([\s\S]*?await pushNetworkPlaylist\([\s\S]*?finally \{\s*this\.openingVideoKey = ''/);
assert.match(playback, /items: ReadonlyArray<MediaItem> = networkPlaylist\(leaseId, slice\.items\);\s*const route: PlayerRouteParams = networkRoute\(displayTitles === undefined \? items : items\.map\([\s\S]*?id: item\.id, uri: item\.uri, title: item\.title,[^\n]*displayTitle: displayTitles\[index\]\s*\}\)\), slice\.index, engine\)/);
assert.match(playback, /rememberPlaybackPosition: false, historyEntry: false, playlist: items, playlistIndex: index/);
assert.doesNotMatch(playNetwork, /https?:\/\/|resumePositionMs|historyStore|\.host|\.username|\.password/);
assert.match(playback, /\.catch\([\s\S]*?WebDavPlaybackLeaseRegistry\.close\(leaseId\)/);
assert.match(home, /private localRecord\(relativePath: string\)[\s\S]*?this\.location\?\.kind === 'local' \?[\s\S]*?: undefined/);
const toggle = block(home, 'private async toggleWatched', 'private async addFolder');
assert.match(toggle, /this\.location\?\.kind !== 'local'\) return;/);
assert.match(toggle, /watchedRecord\(previous,[^\n]+ : unwatchedRecord\(previous\)/);
assert.match(toggle, /record === undefined \? await this\.historyStore\.remove\(uri\) : await this\.historyStore\.save\(record\)/);
assert.ok(toggle.indexOf("kind !== 'local'") < toggle.indexOf('historyStore.save'), 'history guard precedes the write');
assert.equal([...home.matchAll(/historyStore\.(save|remove)\(/g)].length, 2, 'history is written only by toggleWatched');

// Local resume honours 记住播放位置; finished items never resume.
assert.match(playback, /if \(r !== undefined && resumePositionOf\(r\.positionMs\) !== undefined && !r\.completed && remember\) route\.resumePositionMs = r\.positionMs/);
assert.match(playback, /rememberPlaybackPosition: remember/);
assert.match(home, /localRoute\(media, engine, historyEntry, this\.settings\.rememberPlaybackPosition/);
assert.match(home, /private continueList\(\)[^\n]*return this\.settings\.rememberPlaybackPosition \? this\.recent : \[\]/);

// Stale results are dropped: every await of a listing is followed by the request-token check.
const openLocal = block(home, 'private async openLocal', 'private async openServer');
assert.ok(openLocal.indexOf('await this.folders.listVideoPaths(folder)') < openLocal.indexOf('if (token !== this.token) return;'));
assert.ok(openLocal.indexOf('if (token !== this.token) return;') < openLocal.indexOf('this.localPaths = listing.relativePaths'));
const openServer = block(home, 'private async openServer', 'private showError');
assert.match(openServer, /await this\.browser\.open\(server, toServerAbsolute\(server\.path, loc\.path\)\);\s*if \(token !== this\.token\) return;/);
assert.match(openServer, /await this\.browser\.list\([^\n]*\);\s*if \(token !== this\.token\) return;/);
// Local media ids are the stable file URI, never a list position.
assert.match(playback, /const uri: string = mediaIdFor\(v\.relativePath\);\s*return \{ id: uri, uri: uri, title: v\.name, displayTitle: displayTitles\?\.\[index\] \};/);

// Lifecycle: the browsing session is closed when the page goes away; back is handled.
assert.match(home, /aboutToDisappear\(\): void \{[^}]*void this\.browser\.close\(\);/);
assert.doesNotMatch(openLocal, /this\.browser\.close\(/);
assert.match(home, /onBackPress\(\): boolean/);
assert.match(browser, /async close\(\): Promise<void> \{[\s\S]*?credentials\.clear\(\)[\s\S]*?await source\.close\(session\)/);

// Preferences: read-modify-write only, and never written after a failed load (would erase folders and servers).
assert.match(home, /this\.settings = withPreferences\(this\.settings, patch\)/);
assert.match(home, /if \(this\.prefsStore !== undefined && this\.prefsWritable\) \{\s*void this\.prefsStore\.update\(\(current: AppPreferences\): AppPreferences => withPreferences\(current, patch\), false\)/);
assert.match(home, /private applySettings\(next: AppPreferences\): void \{[^}]*if \(this\.prefsStore !== undefined && this\.prefsWritable\) void this\.prefsStore\.save\(next\)/);
assert.match(home, /this\.prefsWritable = loaded\.status !== 'error'/);

// Credentials: only the sheet and the browser touch the vault; the page never sees a stored password.
assert.doesNotMatch(home, /CredentialVault/);
assert.match(sheet, /InputType\.Password/);
assert.match(browser, /createSystemWebDavSource\(server\.authType\)/);

// Privacy: allow numeric poster metrics and frame batching while checking home transport,
// serialization and logging for sensitive data.
const settingsPanel = read(`${ets}components/settings/SettingsContent.ets`);
const posterView = read(`${ets}components/home/PosterWallView.ets`);
const metrics = /recordDiagnostic\(\{ level: 'debug', category: 'page', eventCode, quantity, secondaryQuantity: secondary \}\);/;
assert.match(read(`${ets}media/PosterMetrics.ets`), metrics, 'poster diagnostics contain two numbers only');
const posterWithoutMetrics = posterView;
const homeUi = uiFiles.filter((f) => !f.endsWith('SettingsContent.ets') && !f.endsWith('PosterWallView.ets')).map(read).join('\n');
assert.doesNotMatch(homeUi + posterWithoutMetrics, /console\.|hilog|recordDiagnostic|DiagnosticLog/);
assert.doesNotMatch(settingsPanel, /console\.|hilog|recordDiagnostic\(/, 'the settings panel does not log diagnostics');
const logImport = settingsPanel.match(/import \{([^}]*)\} from '[^']*DiagnosticLog';/);
assert.ok(logImport, 'settings panel imports only the required diagnostic operations');
assert.deepEqual(logImport[1].split(',').map((n) => n.trim()).sort(),
  ['clearDiagnosticEvents', 'currentDiagnosticCorrelationId']);
assert.doesNotMatch(ui, /fetch\(|\brequest\(/i);
assert.doesNotMatch(ui, /['"](?:@kit\.NetworkKit|@ohos\.net\.[^'"]+|[^'"]*\/(?:FtpCore|FtpNetworkSource)(?:\.[^'"]+)?)['"]/,
  'home and ServerBrowser must use the FTP source factory');
assert.doesNotMatch(uiFiles.filter((f) => !f.endsWith('ServerBrowser.ets')).map(read).join('\n'),
  /['"][^'"]*\/SystemFtpSocketTransport(?:\.[^'"]+)?['"]/, 'home UI must reach FTP through ServerBrowser');
const allowedTimers = new Map([
  ['FolderContent.ets', [
    /this\.scanFrame = setTimeout\(\(\): void => \{[^]*?\}, SCAN_BATCH_THROTTLE_MS\);/,
    /this\.persistSnapshotTimer = setTimeout\(\(\): void => \{[^]*?\}, PERSIST_SNAPSHOT_DEBOUNCE_MS\);/,
    /this\.pulseTimer = setTimeout\(\(\): void => \{[^]*?\}, 0\);/,
    /setTimeout\(\(\): void => \{\s*if \(this\.rematchAlive\(session\)\) this\.rematchDialog\?\.open\(\);\s*\}, 0\);/
  ]],
  ['PosterWallView.ets', [
    /this\.frame = setTimeout\(\(\): void => \{[^]*?\}, 16\);/
  ]],
  ['PosterWall.ets', [
    /const timer: number = setTimeout\(\(\): void => \{[^]*?\}, PRELOAD_DEFER_MS\);/
  ]],
  ['HomePage.ets', [
    /this\.deferredStartupTimer = setTimeout\(\(\): void => \{[^]*?\}, 600\);/
  ]],
  ['MediaServerBrowseContent.ets', [
    /this\.pulseTimer = setTimeout\(\(\): void => \{[^]*?\}, 0\);/
  ]]
]);
for (const f of uiFiles) {
  let stripped = read(f);
  const timers = allowedTimers.get(f.split('/').at(-1)) ?? [];
  for (const timer of timers) {
    assert.match(stripped, timer);
    stripped = stripped.replace(timer, '');
  }
  assert.doesNotMatch(stripped, /JSON\.stringify|copyFile|localStorage|setInterval|setTimeout/);
  assert.doesNotMatch(read(f), /JSON\.stringify|copyFile|localStorage/);
}
assert.match(settingsPanel, /this\.correlationId = currentDiagnosticCorrelationId\(\)/);
assert.match(settingsPanel, /private clearDiagnostics\(\): void \{\s*clearDiagnosticEvents\(\)/);
assert.doesNotMatch(settingsPanel, /recentDiagnosticEvents|DiagnosticEvent\b|event\.(?:category|eventCode|state|uri|path|filename|title|message|stack)\b/, 'the diagnostics view does not read or display event details');
assert.doesNotMatch(ui, /Button\([^\n]*(?:HDR|硬件解码)/, 'no fake controls for read-only engine facts');
for (const m of home.matchAll(/this\.showError\(([^;]*)\);/g)) {
  assert.doesNotMatch(m[1], /server\.|host|username|path/i, `generic error only: ${m[1]}`);
}

// Safe-area insets arrive after the page exists, so they must be AppStorage-bound and reserved as real padding.
assert.match(home, /@StorageLink\('homeTopInsetVp'\) private homeTopInsetVp/);
assert.match(home, /@StorageLink\('homeBottomInsetVp'\) private homeBottomInsetVp/);
assert.doesNotMatch(ui, /@LocalStorage(?:Prop|Link)\('home(?:Top|Bottom)InsetVp'\)/);
assert.match(home, /\.padding\(\{[\s\S]*?top: this\.homeTopInsetVp \+/);
assert.doesNotMatch(ui, /safeAreaPadding\(/);

process.stdout.write('Home invariants: permissions, engine isolation, routing, network/history, freshness, lifecycle, preferences, credentials, privacy and insets checks passed.\n');
