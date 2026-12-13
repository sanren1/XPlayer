import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { NetworkCredentialSession } from '../entry/src/main/ets/media/ReadOnlyNetworkSource.ts';
import { WebDavNetworkSource } from '../entry/src/main/ets/media/WebDavNetworkSource.ts';
import { parseWebDavMultiStatus } from '../entry/src/main/ets/media/WebDavCore.ts';

const root = new URL('../', import.meta.url);
const read = (path) => readFileSync(new URL(path, root), 'utf8');
const sourceText = read('entry/src/main/ets/media/WebDavNetworkSource.ts');
const transportText = read('entry/src/main/ets/media/SystemWebDavHttpTransport.ets');
const coreText = read('entry/src/main/ets/media/WebDavCore.ts');
const moduleText = read('entry/src/main/module.json5');

assert.match(transportText, /@ohos\.net\.http/);
assert.match(transportText, /customMethod: options\.request\.method === 'PROPFIND' \? 'PROPFIND'/);
assert.match(transportText, /serverAuthentication:/);
assert.match(transportText, /remoteValidation: options\.remoteValidation/);
assert.match(transportText, /maxRedirects: options\.maxRedirects/);
assert.match(transportText, /usingCache: false/);
assert.match(transportText, /connectTimeout: options\.connectTimeoutMs/);
assert.match(transportText, /readTimeout: options\.readTimeoutMs/);
assert.match(transportText, /finally \{[\s\S]*?task\.destroy\(\)/);
assert.doesNotMatch(transportText, /console\.|hilog\.|JSON\.stringify|remoteValidation:\s*'skip'/);
assert.match(sourceText, /maxRedirects: 0/);
assert.match(sourceText, /usingCache: false/);
assert.match(sourceText, /remoteValidation: 'system'/);
for (const forbidden of ['PUT', 'MOVE', 'COPY', 'MKCOL', 'upload', 'rename', 'createDirectory']) {
  assert.doesNotMatch(`${sourceText}\n${transportText}`, new RegExp(forbidden, 'i'), `write method leaked: ${forbidden}`);
}
assert.doesNotMatch(`${sourceText}\n${transportText}`, /console\.|hilog\.|JSON\.stringify/);
assert.match(moduleText, /ohos\.permission\.INTERNET/);

const xml = '<d:multistatus xmlns:d="DAV:">' +
  '<d:response><d:href>https://example.invalid:443/dav/</d:href>' +
  '<d:propstat><d:status>HTTP/1.1 200 OK</d:status><d:prop>' +
  '<d:displayname>dav</d:displayname><d:resourcetype><d:collection/></d:resourcetype>' +
  '</d:prop></d:propstat></d:response>' +
  '<d:response><d:href>https://example.invalid:443/dav/movie%20one.mp4</d:href>' +
  '<d:propstat><d:status>HTTP/1.1 200 OK</d:status><d:prop>' +
  '<d:displayname>movie one.mp4</d:displayname><d:getcontentlength>4</d:getcontentlength>' +
  '</d:prop></d:propstat></d:response></d:multistatus>';

class FakeTransport {
  calls = [];
  fail = false;

  async request(url, options) {
    this.calls.push({ url, options });
    if (this.fail) throw new Error('secret transport detail');
    if (options.request.method === 'PROPFIND') {
      return { status: 207, headers: {}, body: xml };
    }
    return {
      status: 206,
      headers: { 'Content-Range': 'bytes 0-3/4' },
      body: new Uint8Array([1, 2, 3, 4]).buffer
    };
  }
}

const transport = new FakeTransport();
const source = new WebDavNetworkSource(transport, 'digest');
const credentials = new NetworkCredentialSession('session-user', 'session-password');
const session = await source.openSession({ scheme: 'https', host: 'example.invalid', port: 443, path: '/dav' }, credentials);
const listed = await source.list(session, '/dav/');
assert.equal(listed[1].path, '/dav/movie%20one.mp4');
assert.equal(transport.calls[0].url, 'https://example.invalid:443/dav');
assert.equal(transport.calls[0].options.request.method, 'PROPFIND');
assert.equal(transport.calls[0].options.headers.Depth, '1');
assert.equal(transport.calls[0].options.request.body, undefined);
assert.equal(transport.calls[0].options.credentials.authenticationType, 'digest');
assert.equal(transport.calls[0].options.maxRedirects, 0);
assert.equal(transport.calls[0].options.usingCache, false);
assert.equal(transport.calls[0].options.connectTimeoutMs, 10000);
assert.equal(transport.calls[0].options.readTimeoutMs, 30000);
assert.equal(parseWebDavMultiStatus({ status: 207, body: xml },
  { scheme: 'https', host: 'example.invalid', port: 443, path: '/dav' }, '/dav/').length, 2);
assert.throws(() => parseWebDavMultiStatus({ status: 207, body: xml.replaceAll('example.invalid', 'other.invalid') },
  { scheme: 'https', host: 'example.invalid', port: 443, path: '/dav' }, '/dav/'), /NETWORK_PROTOCOL_ERROR/);
assert.throws(() => parseWebDavMultiStatus({ status: 207, body: xml.replace('https://example.invalid:443/dav/',
  'https://user:secret@example.invalid:443/dav/') },
  { scheme: 'https', host: 'example.invalid', port: 443, path: '/dav' }, '/dav/'), /NETWORK_PROTOCOL_ERROR/);
assert.throws(() => parseWebDavMultiStatus({ status: 207, body: xml.replace('https://example.invalid:443/dav/',
  'https://example.invalid:443/other/') },
  { scheme: 'https', host: 'example.invalid', port: 443, path: '/dav' }, '/dav/'), /NETWORK_PROTOCOL_ERROR/);

const file = await source.open(session, '/dav/movie%20one.mp4');
assert.equal((await source.readAt(file, { offset: 0, length: 4 })).byteLength, 4);
const getCall = transport.calls.find((call) => call.options.request.method === 'GET');
assert.equal(getCall.options.headers.Range, 'bytes=0-3');
assert.equal(getCall.options.expected, 'bytes');
await source.close(file);
await source.close(file);
await source.close(session);
await source.close(session);
assert.equal(credentials.isCleared(), true);
await assert.rejects(() => source.readAt(file, { offset: 0, length: 1 }), /NETWORK_PROTOCOL_ERROR/);

const failureTransport = new FakeTransport();
failureTransport.fail = true;
const failureSource = new WebDavNetworkSource(failureTransport);
const failureCredentials = new NetworkCredentialSession('u', 'p');
const failureSession = await failureSource.openSession({ scheme: 'https', host: 'example.invalid', path: '/dav' }, failureCredentials);
await assert.rejects(() => failureSource.list(failureSession, '/dav/'), (error) => {
  assert.equal(error.message, 'NETWORK_TRANSPORT_FAILED');
  assert.doesNotMatch(error.message, /secret|example\.invalid|session-user|session-password/i);
  return true;
});
await failureSource.close(failureSession);

const anonymousSource = new WebDavNetworkSource(transport);
const anonymousCredentials = new NetworkCredentialSession('', '');
const anonymousSession = await anonymousSource.openSession(
  { scheme: 'https', host: 'example.invalid', path: '/dav' }, anonymousCredentials);
await anonymousSource.list(anonymousSession, '/dav/');
assert.equal(transport.calls.at(-1).options.credentials, undefined);
await anonymousSource.close(anonymousSession);
assert.equal(anonymousCredentials.isCleared(), true);
assert.throws(() => new NetworkCredentialSession('user', ''), /NETWORK_INVALID_CREDENTIALS/);

// Core href boundary: same-origin absolute is accepted; cross-origin, userinfo and escape are rejected.
assert.match(coreText, /sameOrigin/);
assert.match(coreText, /normalizeAndConfinePath/);
assert.match(coreText, /authority\.indexOf\('@'\)/);
assert.doesNotMatch(transportText, /extraData:\s*options\.request\.body/);

// unicode_server_path_matches_encoded_hrefs
{
  const { encodeEndpointPath, normalizeWebDavPath } = await import('../entry/src/main/ets/media/WebDavCore.ts');
  const typed = encodeEndpointPath('/视频/动画');
  assert.equal(typed, '/%E8%A7%86%E9%A2%91/%E5%8A%A8%E7%94%BB');
  assert.equal(encodeEndpointPath('/%E8%A7%86%E9%A2%91/动画'), typed);
  assert.equal(encodeEndpointPath('/dav/'), '/dav/');
  const endpoint = { scheme: 'http', host: 'h', port: undefined, path: typed };
  assert.equal(normalizeWebDavPath(endpoint, `${typed}/a.mp4`), `${typed}/a.mp4`);
}

process.stdout.write('N1-B system HTTP option wiring, fake WebDAV source lifecycle, credential clearing, range and error isolation checks passed.\n');
