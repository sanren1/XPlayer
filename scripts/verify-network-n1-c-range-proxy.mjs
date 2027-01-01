import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { MAX_RANGE_PROXY_CONNECTIONS, ReadOnlyRangeProxyCore } from '../entry/src/main/ets/media/ReadOnlyRangeProxyCore.ts';

const root = new URL('../', import.meta.url);
const read = (path) => readFileSync(new URL(path, root), 'utf8');
const adapter = read('entry/src/main/ets/media/LoopbackWebDavRangeProxy.ets');
const capability = '0123456789abcdef'.repeat(4);
const bytes = new Uint8Array([0, 1, 2, 3, 4, 5, 6, 7]);
const reads = [];
let closes = 0;
const core = new ReadOnlyRangeProxyCore({
  size: bytes.length,
  readAt: async (range) => {
    reads.push(range);
    return bytes.slice(range.offset, range.offset + range.length).buffer;
  },
  close: async () => { closes += 1; }
}, capability);

const decode = (response) => new TextDecoder().decode(response);
const head = decode(await core.handleRequest(`HEAD /${capability} HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n`));
assert.match(head, /^HTTP\/1\.1 200 OK/);
assert.match(head, /Content-Length: 8\r\n/);
assert.equal(reads.length, 0);

const response = new Uint8Array(await core.handleRequest(
  `GET /${capability} HTTP/1.1\r\nHost: 127.0.0.1\r\nRange: bytes=2-5\r\n\r\n`));
const split = response.findIndex((value, index) => index > 0 && response[index - 1] === 13 && value === 10 &&
  response[index - 3] === 13 && response[index - 2] === 10);
assert.ok(split >= 0);
assert.match(new TextDecoder().decode(response.slice(0, split + 1)), /^HTTP\/1\.1 206 Partial Content/);
assert.match(new TextDecoder().decode(response.slice(0, split + 1)), /Content-Range: bytes 2-5\/8\r\n/);
assert.deepEqual(Array.from(response.slice(split + 1)), [2, 3, 4, 5]);
assert.deepEqual(reads[0], { offset: 2, length: 4 });

for (const request of [
  `GET /${capability} HTTP/1.1\r\nHost: 127.0.0.1\r\nRange: bytes=0-1,4-5\r\n\r\n`,
  `GET /${capability} HTTP/1.1\r\nHost: 127.0.0.1\r\nTransfer-Encoding: chunked\r\nRange: bytes=0-1\r\n\r\n`,
  `GET /${capability} HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Length: 1\r\nRange: bytes=0-1\r\n\r\n`,
  `POST /${capability} HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n`,
  `GET /${capability}?x=1 HTTP/1.1\r\nHost: 127.0.0.1\r\nRange: bytes=0-1\r\n\r\n`
]) {
  assert.match(decode(await core.handleRequest(request)), /^HTTP\/1\.1 (400|416) /);
}
assert.match(decode(await core.handleRequest(
  `GET /${'f'.repeat(64)} HTTP/1.1\r\nHost: 127.0.0.1\r\nRange: bytes=0-1\r\n\r\n`)), /^HTTP\/1\.1 404 /);
assert.match(decode(await core.handleRequest(
  `GET /${capability} HTTP/1.1\r\nHost: 127.0.0.1\r\nRange: bytes=0-1\r\n\r\nX`)), /^HTTP\/1\.1 400 /);
assert.equal(core.lastRejectCode(), 2);

// RFC 7230 compatibility: duplicate non-framing headers, trailing CRLF, HTAB OWS, loopback absolute-form
assert.match(decode(await core.handleRequest(
  `GET /${capability} HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: keep-alive\r\nConnection: close\r\n` +
  `User-Agent: mpv/1\r\nUser-Agent: mpv/2\r\nIcy-MetaData: 1\r\nIcy-MetaData: 1\r\nRange: bytes=0-1\r\n\r\n`)),
/^HTTP\/1\.1 206 /);
assert.equal(core.lastRejectCode(), 0);
assert.match(decode(await core.handleRequest(
  `GET /${capability} HTTP/1.1\r\nHost: 127.0.0.1\r\nRange: bytes=0-1\r\n\r\n\r\n`)),
/^HTTP\/1\.1 206 /);
assert.match(decode(await core.handleRequest(
  `GET /${capability} HTTP/1.1\r\nHost: 127.0.0.1\r\nUser-Agent:\tmpv\t1\r\nRange:\tbytes=0-1\r\n\r\n`)),
/^HTTP\/1\.1 206 /);
assert.match(decode(await core.handleRequest(
  `GET http://127.0.0.1:12345/${capability} HTTP/1.1\r\nHost: 127.0.0.1:12345\r\nRange: bytes=0-1\r\n\r\n`)),
/^HTTP\/1\.1 206 /);
assert.match(decode(await core.handleRequest(
  `GET http://example.com:12345/${capability} HTTP/1.1\r\nHost: example.com:12345\r\nRange: bytes=0-1\r\n\r\n`)),
/^HTTP\/1\.1 400 /);
assert.equal(core.lastRejectCode(), 3);
for (const dup of [
  `GET /${capability} HTTP/1.1\r\nHost: 127.0.0.1\r\nRange: bytes=0-1\r\nRange: bytes=2-3\r\n\r\n`,
  `GET /${capability} HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Length: 0\r\nContent-Length: 0\r\nRange: bytes=0-1\r\n\r\n`,
  `GET /${capability} HTTP/1.1\r\nHost: 127.0.0.1\r\nHost: 127.0.0.1\r\nRange: bytes=0-1\r\n\r\n`,
  `GET /${capability} HTTP/1.1\r\nHost: 127.0.0.1\r\nTransfer-Encoding: chunked\r\nTransfer-Encoding: chunked\r\n\r\n`
]) {
  assert.match(decode(await core.handleRequest(dup)), /^HTTP\/1\.1 400 /);
  assert.equal(core.lastRejectCode(), 5);
}
assert.match(adapter, /byte !== 9/);
assert.match(adapter, /quantity: status === 400 \? core\.lastRejectCode\(\) : -1/);

await core.close();
await core.close();
assert.equal(closes, 1);
assert.match(decode(await core.handleRequest(`HEAD /${capability} HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n`)), /^HTTP\/1\.1 410 /);

assert.match(adapter, /address: '127\.0\.0\.1', port: 0/);
assert.match(adapter, /local\.address !== '127\.0\.0\.1'/);
// NetAddress.port is optional in the API 26 typings, so the adapter must narrow it once
// instead of dereferencing local.port (which fails CompileArkTS as possibly undefined).
assert.match(adapter, /const port: number \| undefined = local\.port/);
// TCPSocketConnection has no setExtraOptions on API 26; the options stay server-level.
assert.doesNotMatch(adapter, /connection\.setExtraOptions/);
assert.match(adapter, /createRandom\(\)\.generateRandom\(32\)/);
assert.match(adapter, /server\.close\(\)/);
assert.match(adapter, /state\.connection\.close\(\)/);
assert.match(adapter, /socketTimeout: SOCKET_TIMEOUT_MS/);
assert.match(adapter, /MAX_RANGE_PROXY_CONNECTIONS/);

// Streaming: open-ended / missing Range / >1MiB explicit ranges are 206 streams in <=1MiB pieces.
const NL = String.fromCharCode(13, 10);
const MIB = 1048576;
const SIZE = 2 * MIB + 10;
const req = (range) => 'GET /' + capability + ' HTTP/1.1' + NL + 'Host: 127.0.0.1' + NL + range + NL;
const streamReads = [];
let streamClosed = 0;
const streamCore = new ReadOnlyRangeProxyCore({
  size: SIZE,
  readAt: async (r) => { streamReads.push(r); return new ArrayBuffer(r.length); },
  close: async () => { streamClosed += 1; }
}, capability);
for (const range of ['Range: bytes=0-' + NL, '', 'Range: bytes=0-' + (SIZE - 1) + NL]) {
  streamReads.length = 0;
  const sent = [];
  const status = await streamCore.serve(req(range), async (c) => { sent.push(c); }, () => false);
  assert.equal(status, 206);
  assert.match(new TextDecoder().decode(sent[0]), /^HTTP.1.1 206 /);
  assert.match(new TextDecoder().decode(sent[0]), new RegExp('Content-Range: bytes 0-' + (SIZE - 1) + '/' + SIZE));
  assert.match(new TextDecoder().decode(sent[0]), new RegExp('Content-Length: ' + SIZE));
  assert.deepEqual(streamReads.map((r) => r.length), [MIB, MIB, 10]);
  assert.equal(sent.slice(1).reduce((n, c) => n + c.length, 0), SIZE);
}
// Open-ended from the middle, and a suffix range.
streamReads.length = 0;
const mid = [];
await streamCore.serve(req('Range: bytes=' + MIB + '-' + NL), async (c) => { mid.push(c); }, () => false);
assert.match(new TextDecoder().decode(mid[0]), new RegExp('Content-Length: ' + (SIZE - MIB)));
assert.equal(streamReads[0].offset, MIB);
// Client close mid-stream: no further reads after the abort, slot released.
streamReads.length = 0;
let gone = false;
await streamCore.serve(req('Range: bytes=0-'+ NL), async (c) => { if (c.length === MIB) gone = true; }, () => gone);
assert.equal(streamReads.length, 1);
// A failing send (socket error) stops the loop and does not leak the read slot.
streamReads.length = 0;
await streamCore.serve(req('Range: bytes=0-' + NL), async (c) => { if (c.length === MIB) throw new Error('x'); }, () => false);
assert.equal(streamReads.length, 1);
// HEAD: headers only, no reads.
streamReads.length = 0;
const headOnly = decode(await streamCore.handleRequest('HEAD /' + capability + ' HTTP/1.1' + NL + 'Host: 127.0.0.1' + NL + NL));
assert.match(headOnly, /^HTTP.1.1 200 OK/);
assert.match(headOnly, /Accept-Ranges: bytes/);
assert.equal(streamReads.length, 0);
// Unsatisfiable stays 416.
assert.match(decode(await streamCore.handleRequest(req('Range: bytes=' + SIZE + '-' + NL))), /^HTTP.1.1 416 /);
// Slot release: after aborted streams, four more requests are not 503.
for (let k = 0; k < 5; k += 1) assert.match(decode(await streamCore.handleRequest(req('Range: bytes=0-1' + NL))), /^HTTP.1.1 206 /);
await streamCore.close();
assert.equal(streamClosed, 1);
assert.ok(adapter.includes('core.serve('));
assert.ok(adapter.includes('await state.connection.send'));

const wrongLengthCore = new ReadOnlyRangeProxyCore({
  size: 8,
  readAt: async () => new ArrayBuffer(1),
  close: async () => undefined
}, capability);
assert.match(decode(await wrongLengthCore.handleRequest(
  `GET /${capability} HTTP/1.1\r\nHost: 127.0.0.1\r\nRange: bytes=0-3\r\n\r\n`)), /^HTTP\/1\.1 502 /);
await wrongLengthCore.close();

const finishReads = [];
const blockedCore = new ReadOnlyRangeProxyCore({
  size: 8,
  readAt: async () => new Promise((resolve) => { finishReads.push(resolve); }),
  close: async () => undefined
}, capability);
const pending = Array.from({ length: MAX_RANGE_PROXY_CONNECTIONS }, () => blockedCore.handleRequest(
  `GET /${capability} HTTP/1.1\r\nHost: 127.0.0.1\r\nRange: bytes=0-0\r\n\r\n`));
await Promise.resolve();
assert.match(decode(await blockedCore.handleRequest(
  `GET /${capability} HTTP/1.1\r\nHost: 127.0.0.1\r\nRange: bytes=0-0\r\n\r\n`)), /^HTTP\/1\.1 503 /);
await blockedCore.close();
for (const finishRead of finishReads) finishRead(new ArrayBuffer(1));
for (const result of await Promise.all(pending)) assert.match(decode(result), /^HTTP\/1\.1 410 /);

process.stdout.write('N1-C fake source request, single-range, response-size, capability, revocation and cleanup checks passed.\n');
