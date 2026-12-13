import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';
import { getServerProtocol } from '../entry/src/main/ets/data/ServerModel.ts';
import { NetworkCredentialSession, ReadOnlyNetworkError } from '../entry/src/main/ets/media/ReadOnlyNetworkSource.ts';
import { parseWebDavAddress, WebDavCoreError } from '../entry/src/main/ets/media/WebDavCore.ts';
import { siblingAudioFiles } from '../entry/src/main/ets/media/LocalSubtitleDiscovery.ts';

const home = await readFile('entry/src/main/ets/pages/HomePage.ets', 'utf8');
const playback = await readFile('entry/src/main/ets/components/home/HomePlayback.ets', 'utf8');
const browser = await readFile('entry/src/main/ets/media/ServerBrowser.ets', 'utf8');
const player = await readFile('entry/src/main/ets/pages/PlayerPage.ets', 'utf8');
const resolver = await readFile('entry/src/main/ets/player/LocalMediaSourceResolver.ets', 'utf8');
const lease = await readFile('entry/src/main/ets/media/WebDavPlaybackLease.ets', 'utf8');

// UI rebuild plan 1: WebDAV browsing moved from HomePage into media/ServerBrowser.ets; the page keeps the
// lease handoff. The no-diagnostics-with-credentials rule is now "the home logs nothing" (verify-home-invariants.mjs).
assert.match(browser, /createSystemWebDavSource\(server\.authType\)/);
assert.match(browser, /source\.openSession\(endpointOf\(server\), credentials\)/);
assert.match(browser, /source\.list\(session, path\)/);
assert.match(browser, /hasSupportedVideoSuffix\(entry\.name\)/);
assert.match(browser, /leaseForPaths\(paths: ReadonlyArray<string>, subtitlePaths/);
assert.match(browser, /WebDavPlaybackLeaseRegistry\.create\(source, session, paths, this\.server\?\.id/);
assert.match(home, /playlistFor\(this\.view\.videos, index\)[\s\S]*?playNetwork\(loc, slice, engine\)/);
assert.match(playback, /playlist: items, playlistIndex: index/);
assert.match(home, /await pushNetworkPlaylist\(/);
assert.match(playback, /networkPlaylist\(leaseId, slice\.items\)[\s\S]*?networkRoute\(displayTitles === undefined \? items : items\.map/);
assert.match(playback, /id: item\.id, uri: item\.uri, title: item\.title,[^\n]*displayTitle: displayTitles\[index\]/);
assert.match(playback, /await browser\.ensureSession\(toServerAbsolute\(serverPrefix, dirPath\)\)/);
assert.match(playback, /if \(!isCurrent\(\)\) \{\s*if \(leaseId !== undefined\) void WebDavPlaybackLeaseRegistry\.close\(leaseId\)/);
assert.match(browser, /if \(this\.ownsServer\(server\.id\)\) return this\.ensureSession\(probePath\)/);
assert.match(browser, /if \(this\.connecting !== undefined\) return this\.connecting/);
assert.match(playback, /rememberPlaybackPosition: false/);
assert.match(playback, /pushUrl[\s\S]*?WebDavPlaybackLeaseRegistry\.close\(leaseId\)/);

assert.match(resolver, /WebDavPlaybackLeaseRegistry\.resolve\(media\)/);
assert.match(resolver, /WebDavPlaybackLeaseRegistry\.releaseSource\(source\)/);
assert.match(lease, /new LoopbackWebDavRangeProxy\(\)/);
assert.match(lease, /await proxy\.start\(this\.source, file,/);
assert.match(lease, /media: \{ id: media\.id, uri: url, title: media\.title \}/);
assert.match(lease, /await this\.source\.close\(this\.session\)/);

assert.match(player, /if \(!this\.rememberPlaybackPosition\) return Promise\.resolve\(\)/);
assert.doesNotMatch(player, /state\.phase === 'error'[^\n]*releaseNetworkLease/);
assert.equal((player.match(/this\.releaseNetworkLease\(\)/g) ?? []).length, 1);
assert.match(player, /this\.controller\.release\(\)[^\n]*finally\([\s\S]*?this\.releaseNetworkLease\(\)/);
assert.match(player, /WebDavPlaybackLeaseRegistry\.leaseIdOf\(media\.uri\)/);
assert.match(player, /WebDavPlaybackLeaseRegistry\.close\(leaseId\)/);
assert.match(player, /WebDavPlaybackLeaseRegistry\.isLeaseUri\(media\.uri\)\) return;[\s\S]*?historyStore\?\.load\(\)/);
assert.match(player, /WebDavPlaybackLeaseRegistry\.isLeaseUri\(state\.media\.uri\)[^\n]*return Promise\.resolve\(\)/);

const resumeCode = playback.slice(playback.indexOf('export async function openRemoteContinue'));
for (const result of ['needs-password', 'not-webdav', 'unreachable', 'ok']) {
  let closed = false;
  let dialog;
  class ResumeBrowser {
    async open() { return result; }
    async list() { return { videos: [] }; }
    async close() { closed = true; }
  }
  const resume = runInNewContext(stripTypeScriptTypes(resumeCode.replace('export ', '')) + '\nopenRemoteContinue', {
    ServerBrowser: ResumeBrowser, getServerProtocol, toServerRelative: (_, path) => path,
    toServerAbsolute: (_, path) => path, relativeServerView: (_, view) => view
  });
  const remove = () => {};
  const retry = () => {};
  const server = { id: 's', protocol: 'webdav', path: '/' };
  await resume({ showAlertDialog: options => { dialog = options; } }, {},
    { sourceKind: 'webdav', serverId: 's', networkKey: 'key' }, { servers: [server] },
    { readLocator: async () => ({ serverId: 's', sourceKind: 'webdav', path: '/private.mkv' }) },
    () => true, assert.fail, remove, retry);
  assert.equal(closed, true);
  assert.match(dialog.message, { 'needs-password': /密码/, 'not-webdav': /WebDAV/, unreachable: /连接/, ok: /未找到/ }[result]);
  assert.doesNotMatch(dialog.message, /private/);
  assert.equal(dialog.buttons.find(button => button.value === '重试').action, retry);
  assert.equal(dialog.buttons.find(button => button.value === '移除播放记录').action, remove);
}

const dialed = [];
let ftpFailure;
const createSource = (protocol) => ({
  async openSession(endpoint, credentials) {
    dialed.push({ protocol, endpoint });
    return { credentials };
  },
  async list() {
    if (protocol === 'ftp' && ftpFailure !== undefined) throw ftpFailure;
  },
  async close({ credentials }) { credentials.clear(); }
});
const [testServer, ServerBrowser] = runInNewContext(stripTypeScriptTypes(browser
  .replace(/^import\s[^;]+;$/gm, '')
  .replace(/^export (async function|class|const) /gm, '$1 ') +
  '\n[testServer, ServerBrowser];'), {
  getServerProtocol, NetworkCredentialSession, ReadOnlyNetworkError, parseWebDavAddress, WebDavCoreError,
  AsyncLimiter: class {}, ListRateGate: class {}, MAX_SCAN_LISTS_PER_SECOND: 16,
  WebDavPlaybackLeaseRegistry: { create: () => 'leased' },
  createSystemWebDavSource: () => createSource('webdav'), createSystemFtpSource: () => createSource('ftp'),
  SmbNetworkSource: function SmbNetworkSource() { return createSource('smb'); }
});
const ftpServer = { protocol: 'ftp', scheme: 'ftp', host: 'ftp.invalid', path: '/media/%252F', username: 'viewer' };
assert.equal(await testServer(ftpServer, 'secret'), 'ok');
assert.equal(dialed.at(-1).protocol, 'ftp');
assert.equal(dialed.at(-1).endpoint.path, '/media/%252F');
ftpFailure = new ReadOnlyNetworkError('INVALID_CREDENTIALS', 'login');
assert.equal(await testServer(ftpServer, 'secret'), 'auth-failed');
assert.equal(await testServer({ scheme: 'https', host: 'dav.invalid', path: '/dav', username: 'viewer' }, 'secret'), 'ok');
assert.equal(dialed.at(-1).protocol, 'webdav');
assert.equal(await testServer({ protocol: 'smb', scheme: 'smb', host: 'smb.invalid', path: '/', username: 'viewer' },
  'secret'), 'ok');
assert.equal(dialed.at(-1).protocol, 'smb');
assert.equal(dialed.at(-1).endpoint.scheme, 'smb');
assert.equal(await testServer({ protocol: 'sftp', scheme: 'ftp', host: 'x.invalid', path: '/', username: 'viewer' },
  'secret'), 'unreachable');

const homeBrowser = new ServerBrowser();
const browseServer = { id: 'saved-a', scheme: 'https', host: 'dav.invalid', path: '/dav', username: '' };
const beforeDial = dialed.length;
const restoring = homeBrowser.open(browseServer, '/dav/sub');
assert.equal(homeBrowser.open(browseServer, '/dav/sub'), restoring, 'returning to a tab adopts its pending connection');
assert.equal(await restoring, 'ok');
assert.equal(await homeBrowser.open(browseServer, '/dav/sub'), 'ok');
assert.equal(dialed.length, beforeDial + 1, 'returning to a tab reuses the established session');
assert.equal(homeBrowser.leaseForPaths(['/dav/sub/video.mkv']), 'leased');
assert.equal(await homeBrowser.ensureSession('/dav/sub'), 'ok');
assert.equal(dialed.length, beforeDial + 2, 'playback handoff can reconnect directly without using the cache');
const superseded = homeBrowser.open({ ...browseServer, id: 'saved-b' });
const winning = homeBrowser.open({ ...browseServer, id: 'saved-c' });
assert.equal(await superseded, 'unreachable');
assert.equal(await winning, 'ok');
assert.equal(homeBrowser.ownsServer('saved-c'), true);
await homeBrowser.close();

const handlesClosed = [];
class ProxyStub {
  async start(source, file) {
    this.closeFile = () => source.close(file);
    return 'http://127.0.0.1:1/opaque-test';
  }
  async close() { await this.closeFile(); }
}
const registry = runInNewContext(stripTypeScriptTypes(lease
  .replace(/^import\s[^;]+;$/gm, '')
  .replace('export class WebDavPlaybackLeaseRegistry', 'class WebDavPlaybackLeaseRegistry') +
  '\nWebDavPlaybackLeaseRegistry;'), { LoopbackWebDavRangeProxy: ProxyStub, NetworkCredentialSession, siblingAudioFiles });
const openedPaths = [];
const session = { id: 'session' };
const source = {
  async open(leaseSession, path) {
    assert.equal(leaseSession, session);
    openedPaths.push(path);
    return { path };
  },
  async close(handle) { handlesClosed.push(handle.path ?? handle.id); }
};
const listId = registry.create(source, session, ['/one.mp4', '/two.mp4']);
const item = (index) => {
  const uri = registry.itemUri(listId, index);
  return { uri, id: uri, title: 'Video' };
};
assert.equal(registry.leaseIdOf(item(1).uri), listId);
const second = await registry.resolve(item(1));
assert.equal(second.media.id, item(1).id);
assert.equal(await registry.releaseSource(second), true, 'an engine failure closes only its proxy');
await registry.resolve(item(1)); // explicit engine retry reopens the same item
const first = await registry.resolve(item(0));
await assert.rejects(registry.resolve(item(2)), /NETWORK_LEASE_INVALID/);
await registry.close(listId);
assert.equal(await registry.releaseSource(first), false, 'closing the lease clears its proxy ownership');
assert.deepEqual(openedPaths, ['/two.mp4', '/two.mp4', '/one.mp4']);
assert.deepEqual(handlesClosed, ['/two.mp4', '/two.mp4', '/one.mp4', 'session']);
await assert.rejects(registry.resolve(item(0)), /NETWORK_LEASE_EXPIRED/);
const singleId = registry.create(source, session, '/single.mp4');
const singleUri = registry.itemUri(singleId);
await registry.resolve({ id: singleUri, uri: singleUri, title: 'Single' });
assert.equal(openedPaths.at(-1), '/single.mp4');
await registry.close(singleId);

const audioHandlesClosed = [];
const audioFilesOpened = [];
const endpoint = { scheme: 'https', host: 'dav.invalid', path: '/' };
const videoCredentials = new NetworkCredentialSession('user', 'password');
const videoSession = { endpoint, useCredentials: (use) => videoCredentials.use(use) };
let audioSession;
const audioSource = {
  async list(session, folder) {
    assert.equal(session, videoSession);
    assert.equal(folder, '/media/');
    return [
      { path: '/media/Movie.en.flac', name: 'Movie.en.flac', isDirectory: false },
      { path: '/media/nested/Movie.aac', name: 'Movie.aac', isDirectory: false },
      { path: '/media/Movie.eac3', name: 'Movie.eac3', isDirectory: true }
    ];
  },
  async openSession(target, credentials) {
    assert.equal(target, endpoint);
    assert.notEqual(credentials, videoCredentials);
    assert.deepEqual(credentials.use((username, password) => [username, password]), ['user', 'password']);
    audioSession = { credentials };
    return audioSession;
  },
  async open(session, path) {
    assert.equal(session, path.endsWith('.mp4') ? videoSession : audioSession);
    audioFilesOpened.push(path);
    return { path };
  },
  async close(handle) {
    audioHandlesClosed.push(handle);
    if (handle === audioSession) handle.credentials.clear();
  }
};
const videoId = registry.create(audioSource, videoSession, '/media/Movie.mp4');
const video = { id: 'movie', uri: registry.itemUri(videoId), title: 'Movie.mp4' };
const candidates = await registry.listAudioSiblings(video);
assert.deepEqual(Array.from(candidates, (entry) => entry.location), ['/media/Movie.en.flac']);
assert.deepEqual(audioFilesOpened, [], 'listing candidates never opens an audio file');
const audioId = await registry.leaseAudio(video.uri, candidates[0].location);
assert.notEqual(audioId, videoId);
await registry.resolve({ id: 'audio', uri: registry.itemUri(audioId), title: candidates[0].name });
await registry.close(audioId);
assert.deepEqual(audioFilesOpened, ['/media/Movie.en.flac']);
assert.deepEqual(audioHandlesClosed, [{ path: '/media/Movie.en.flac' }, audioSession]);
assert.equal(videoCredentials.isCleared(), false);
await registry.resolve(video);
assert.equal(audioFilesOpened.at(-1), '/media/Movie.mp4', 'closing audio leaves the video lease usable');
await registry.close(videoId);

console.log('WebDAV playlist, retry, lease ownership and history exclusion checks passed.');
