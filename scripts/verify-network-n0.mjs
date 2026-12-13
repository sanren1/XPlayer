import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import {
  buildWebDavPropFindRequest,
  buildWebDavRangeRequest,
  parseWebDavAddress,
  parseWebDavMultiStatus,
  validateWebDavRangeResponse
} from '../entry/src/main/ets/media/WebDavCore.ts';

const root = new URL('../', import.meta.url);
const read = (path) => readFileSync(new URL(path, root), 'utf8');
const source = read('entry/src/main/ets/media/ReadOnlyNetworkSource.ts');
const webdav = read('entry/src/main/ets/media/WebDavCore.ts');
const module = read('entry/src/main/module.json5');
const packageText = read('entry/oh-package.json5');
const controller = read('entry/src/main/ets/player/PlayerController.ets');
const engine = read('entry/src/main/ets/player/PlayerEngine.ets');
const media = read('entry/src/main/ets/media/MediaItem.ets');
const history = read('entry/src/main/ets/data/PlaybackHistory.ets');
const preferences = read('entry/src/main/ets/data/Preferences.ets');

for (const method of ['list', 'stat', 'open', 'readAt', 'close']) assert.match(source, new RegExp(`\\b${method}\\(`));
for (const forbidden of ['upload', 'rename', 'move', 'mkdir', 'createDirectory', 'PUT']) {
  assert.doesNotMatch(source, new RegExp(forbidden, 'i'), `write operation leaked into shared contract: ${forbidden}`);
}
assert.match(source, /class NetworkCredentialSession/);
assert.match(source, /clear\(\): void/);
assert.match(source, /super\(`NETWORK_\$\{code\}`\)/);
assert.match(webdav, /method: 'PROPFIND'/);
assert.match(webdav, /'Depth': '1'/);
assert.match(webdav, /responseCode|status/);
assert.match(webdav, /207/);
assert.match(webdav, /content-range/);
assert.match(webdav, /status !== 206/);
assert.doesNotMatch(webdav, /console\.|hilog\.|JSON\.stringify/);
assert.doesNotMatch(`${controller}\n${engine}`, /WebDav|WebDAV|FTP|Smb|NetworkCredential|Authorization|PROPFIND|readAt/);
assert.doesNotMatch(`${media}\n${history}\n${preferences}`, /username|password|Authorization|PROPFIND|ftp:\/\/|https?:\/\/[^\s'"`]*@/i);
assert.match(module, /ohos\.permission\.INTERNET/);
assert.deepEqual(Object.keys(JSON.parse(packageText).dependencies).sort(), ['@mpv-ohos/mpv-arkts', 'libxplayer_smb.so', 'libxplayer_torrent.so']);

// Mirrors the pure parser/range invariants without importing ArkTS into Node.
const sample = '<d:multistatus xmlns:d="DAV:"><d:response><d:href>/share/A%20B/</d:href>' +
  '<d:propstat><d:status>HTTP/1.1 200 OK</d:status><d:prop><d:displayname>A &amp; B</d:displayname>' +
  '<d:resourcetype><d:collection/></d:resourcetype></d:prop></d:propstat></d:response>' +
  '<d:response><d:href>/share/A%20B/movie.mp4</d:href><d:propstat><d:status>HTTP/1.1 200 OK</d:status>' +
  '<d:prop><d:getcontentlength>42</d:getcontentlength></d:prop></d:propstat></d:response></d:multistatus>';
assert.equal((sample.match(/<d:response\b/g) ?? []).length, 2);
assert.match(webdav, /decodeURIComponent/);
assert.match(webdav, /Number\.isSafeInteger/);
assert.match(webdav, /response\.body\.byteLength !== range\.length/);

const propfind = buildWebDavPropFindRequest('/share/');
assert.equal(propfind.method, 'PROPFIND');
assert.equal(propfind.headers.Depth, '1');
assert.equal(propfind.body, undefined);
const endpoint = { scheme: 'https', host: 'example.invalid', port: 443, path: '/share' };
assert.deepEqual(parseWebDavAddress('https://example.invalid:8443/share%20one'), {
  scheme: 'https', host: 'example.invalid', port: 8443, path: '/share%20one'
});
assert.equal(parseWebDavAddress('http://[2001:db8::1]/dav').host, '[2001:db8::1]');
for (const address of [
  'https://user:password@example.invalid/dav',
  'https://example.invalid/dav?token=secret',
  'https://example.invalid/dav#fragment',
  'https://example.invalid:0/dav',
  'https://example.invalid\\\\evil/dav'
]) assert.throws(() => parseWebDavAddress(address), /NETWORK_INVALID_ENDPOINT/);
assert.throws(() => parseWebDavAddress('https://example.invalid/dav\n'), /NETWORK_INVALID_ENDPOINT/);
const entries = parseWebDavMultiStatus({ status: 207, body: sample }, endpoint, '/share/');
assert.equal(entries.length, 2);
assert.equal(entries[0].name, 'A & B');
assert.equal(entries[0].isDirectory, true);
assert.equal(entries[1].path, '/share/A%20B/movie.mp4');
assert.equal(entries[1].size, 42);
const range = buildWebDavRangeRequest('/share/movie.mp4', { offset: 0, length: 4 });
assert.equal(range.headers.Range, 'bytes=0-3');
assert.equal(validateWebDavRangeResponse({
  status: 206,
  headers: { 'Content-Range': 'bytes 0-3/42' },
  body: new Uint8Array([1, 2, 3, 4]).buffer
}, { offset: 0, length: 4 }, 42).byteLength, 4);
assert.throws(() => validateWebDavRangeResponse({
  status: 200,
  headers: {},
  body: new ArrayBuffer(4)
}, { offset: 0, length: 4 }), /NETWORK_RANGE_MISMATCH/);
assert.throws(() => parseWebDavMultiStatus({
  status: 207,
  body: '<d:multistatus xmlns:d="DAV:"><d:response><d:href>https://user:secret@example.invalid/a</d:href></d:response></d:multistatus>'
}, endpoint, '/share/'), /NETWORK_PROTOCOL_ERROR/);

process.stdout.write('N0/N1-A network contract, credential lifetime, WebDAV request/parser/range and isolation checks passed.\n');
