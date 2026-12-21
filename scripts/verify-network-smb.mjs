import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';
import { NetworkCredentialSession, ReadOnlyNetworkError, ReadOnlyNetworkSession } from
  '../entry/src/main/ets/media/ReadOnlyNetworkSource.ts';

const calls = [];
let nextConnection = 0;
let failConnect;
let pendingConnect;
let pendingRead;
const fixture = new Uint8Array([10, 20, 30, 40, 50, 60]);
const share = '档案 %2F';
const sharePath = '/%E6%A1%A3%E6%A1%88%20%252F';
const filePath = sharePath + '/%E9%9B%AA%20%252F.mp4';
const bridge = {
  async listShares(...args) {
    calls.push(['shares', ...args]);
    return [share, 'private$', '../path', 'ordinary'];
  },
  async connect(...args) {
    calls.push(['connect', ...args]);
    if (failConnect !== undefined) throw failConnect;
    if (pendingConnect !== undefined) await pendingConnect;
    return ++nextConnection;
  },
  async list(id, path) {
    calls.push(['list', id, path]);
    return [{ name: '雪 %2F.mp4', isDir: false, size: fixture.length, mtimeMs: 3000 },
      { name: 'clips', isDir: true, size: 4096, mtimeMs: 4000 }, { name: '..', isDir: true }];
  },
  async stat(id, path) {
    calls.push(['stat', id, path]);
    return { isDir: false, size: fixture.length, mtimeMs: 3000 };
  },
  async openFile(id, path) {
    calls.push(['openFile', id, path]);
    return { fileId: 1, size: fixture.length };
  },
  async readAt(id, file, offset, length) {
    calls.push(['readAt', id, file, offset, length]);
    if (pendingRead !== undefined) await pendingRead;
    return fixture.slice(offset, offset + length).buffer;
  },
  async closeFile(id, file) { calls.push(['closeFile', id, file]); },
  async disconnect(id) { calls.push(['disconnect', id]); }
};

const implementation = readFileSync(new URL('../entry/src/main/ets/media/SmbNetworkSource.ets', import.meta.url), 'utf8');
const SmbNetworkSource = runInNewContext(stripTypeScriptTypes(implementation
  .replace(/^import\s[^;]+;$/gm, '')
  .replace(/^export (class|function) /gm, '$1 ') +
  '\nSmbNetworkSource;'), { Error, ArrayBuffer, ReadOnlyNetworkError, ReadOnlyNetworkSession, smb: bridge, recordDiagnostic: () => {} });
const knownError = (code) => (error) => error.code === code && error.message === `NETWORK_${code}`;
const credentials = new NetworkCredentialSession('viewer', 'fixture-secret');
const endpoint = { scheme: 'smb', host: 'nas.invalid', path: '/' };
const source = new SmbNetworkSource(undefined, 'WORKGROUP');
const session = await source.openSession(endpoint, credentials);
const shares = await source.list(session, '/');
assert.equal(JSON.stringify(shares.map(({ path, name, isDirectory }) => ({ path, name, isDirectory }))),
  JSON.stringify([{ path: sharePath, name: share, isDirectory: true }, { path: '/ordinary', name: 'ordinary', isDirectory: true }]));
assert.deepEqual(calls[0], ['shares', 'nas.invalid', 445, 'viewer', 'fixture-secret', 'WORKGROUP']);
const entries = await source.list(session, sharePath);
assert.equal(entries[0].path, filePath);
assert.equal(entries[0].name, '雪 %2F.mp4');
assert.equal(entries.length, 2);
assert.deepEqual(calls.slice(1), [
  ['connect', 'nas.invalid', 445, share, 'viewer', 'fixture-secret', 'WORKGROUP'], ['list', 1, '']
]);
assert.equal((await source.stat(session, filePath)).modifiedTimeMs, 3000);
assert.deepEqual(calls.at(-1), ['stat', 1, '雪 %2F.mp4']);
const file = await source.open(session, filePath);
assert.deepEqual(calls.at(-1), ['openFile', 2, '雪 %2F.mp4']);
assert.deepEqual([...new Uint8Array(await source.readAt(file, { offset: 1, length: 2 }))], [20, 30]);
assert.deepEqual(calls.at(-1), ['readAt', 2, 1, 1, 2]);
await assert.rejects(source.readAt(file, { offset: 5, length: 2 }), knownError('RANGE_MISMATCH'));
await assert.rejects(source.list(session, '/ordinary/%2e%2e'), knownError('INVALID_ENDPOINT'));
await assert.rejects(source.list(session, '/ordinary/%2Foutside'), knownError('INVALID_ENDPOINT'));
await assert.rejects(source.list(session, '/ordinary/%5coutside'), knownError('INVALID_ENDPOINT'));
await assert.rejects(source.list(session, '/ordinary/%00outside'), knownError('INVALID_ENDPOINT'));

const explicit = new SmbNetworkSource('media', '');
const rooted = await explicit.openSession({ ...endpoint, port: 1445, path: '/public' },
  new NetworkCredentialSession('', ''));
await explicit.list(rooted, '/public/clips');
assert.deepEqual(calls.slice(-2), [
  ['connect', 'nas.invalid', 1445, 'media', '', '', ''], ['list', 3, 'public/clips']
]);
await assert.rejects(explicit.list(rooted, '/publicity'), knownError('INVALID_ENDPOINT'));
const failSession = await explicit.openSession({ ...endpoint, port: 1445, path: '/public' },
  new NetworkCredentialSession('', ''));
failConnect = new Error('INVALID_CREDENTIALS');
await assert.rejects(explicit.list(failSession, '/public'), knownError('INVALID_CREDENTIALS'));
failConnect = new Error('some private native error');
await assert.rejects(explicit.list(failSession, '/public'), knownError('UNREACHABLE'));
failConnect = new Error('NOT_FOUND');
await assert.rejects(explicit.list(failSession, '/public'), knownError('NOT_FOUND'));
failConnect = undefined;
await explicit.close(failSession);

let unblock;
pendingRead = new Promise((resolve) => { unblock = resolve; });
const reading = source.readAt(file, { offset: 0, length: 1 });
const rejectedRead = assert.rejects(reading, knownError('SESSION_CLOSED'));
const closing = source.close(session);
assert.equal(credentials.isCleared(), true);
await new Promise((resolve) => setTimeout(resolve, 0));
assert.notEqual(calls.at(-1)[0], 'readAt'); // a read queued behind close is dropped, never sent
await assert.rejects(source.readAt(file, { offset: 0, length: 1 }), knownError('SESSION_CLOSED'));
unblock();
await rejectedRead;
await Promise.all([closing, source.close(session), source.close(file)]);
assert.deepEqual(calls.slice(-3), [['closeFile', 2, 1], ['disconnect', 2], ['disconnect', 1]]);

pendingConnect = new Promise((resolve) => { unblock = resolve; });
const opening = explicit.open(rooted, '/public/movie.mp4');
const rejectedOpen = assert.rejects(opening, knownError('SESSION_CLOSED'));
const closeRoot = explicit.close(rooted);
unblock();
await rejectedOpen;
await closeRoot;
assert.deepEqual(calls.slice(-3), [
  ['connect', 'nas.invalid', 1445, 'media', '', '', ''], ['disconnect', 4], ['disconnect', 3]
]);
// readAt serialisation: queued reads reach the bridge one at a time, a failure does not block the next.
const gate = new SmbNetworkSource('media', '');
const gated = await gate.openSession({ ...endpoint, path: '/' }, new NetworkCredentialSession('', ''));
const gatedFile = await gate.open(gated, '/movie.mp4');
const readsBefore = calls.filter((c) => c[0] === 'readAt').length;
let release;
pendingRead = new Promise((resolve) => { release = resolve; });
const first = gate.readAt(gatedFile, { offset: 0, length: 1 });
const second = gate.readAt(gatedFile, { offset: 1, length: 1 });
await new Promise((resolve) => setTimeout(resolve, 10));
assert.equal(calls.filter((c) => c[0] === 'readAt').length - readsBefore, 1);
pendingRead = undefined;
release();
assert.deepEqual([...new Uint8Array(await first)], [10]);
assert.deepEqual([...new Uint8Array(await second)], [20]);
assert.equal(calls.filter((c) => c[0] === 'readAt').length - readsBefore, 2);
const realRead = bridge.readAt;
bridge.readAt = async () => { throw new Error('private native error'); };
await assert.rejects(gate.readAt(gatedFile, { offset: 0, length: 1 }), knownError('UNREACHABLE'));
bridge.readAt = realRead;
assert.deepEqual([...new Uint8Array(await gate.readAt(gatedFile, { offset: 2, length: 1 }))], [30]);
await gate.close(gated);
// Browsing /<share>/sub connects to that share only and lists the remainder; hidden shares are unreachable.
const before = calls.length;
const browse = await source.openSession(endpoint, new NetworkCredentialSession('viewer', 'fixture-secret'));
await source.list(browse, '/ordinary/clips');
assert.deepEqual(calls.slice(before).map((c) => c[0] === 'connect' ? ['connect', c[3]] : c.slice(0, 1).concat(c.slice(2))),
  [['connect', 'ordinary'], ['list', 'clips']]);
await assert.rejects(source.list(browse, '/private%24'), knownError('NOT_FOUND'));
await source.close(browse);
assert.equal(calls.at(-1)[0], 'disconnect');
// Pooled share connection: serializes concurrent ops, reconnects once on stale TCP drop, and disconnects on close.
const poolSession = await explicit.openSession({ ...endpoint, path: '/' }, new NetworkCredentialSession('', ''));
const poolBefore = calls.length;
let inFlightLists = 0;
let maxConcurrentLists = 0;
let failOnce = true;
const realList = bridge.list;
bridge.list = async (id, path) => {
  calls.push(['list', id, path]);
  inFlightLists++;
  maxConcurrentLists = Math.max(maxConcurrentLists, inFlightLists);
  await new Promise((resolve) => setTimeout(resolve, 5));
  inFlightLists--;
  if (path === 'stale' && failOnce) {
    failOnce = false;
    throw new Error('UNREACHABLE');
  }
  return [{ name: 'ok.mp4', isDir: false, size: 1, mtimeMs: 1 }];
};
await Promise.all([explicit.list(poolSession, '/a'), explicit.list(poolSession, '/b')]);
assert.equal(maxConcurrentLists, 1);
const poolConnects = calls.slice(poolBefore).filter((c) => c[0] === 'connect');
assert.equal(poolConnects.length, 1);
const staleBefore = calls.length;
const recovered = await explicit.list(poolSession, '/stale');
assert.equal(recovered[0].name, 'ok.mp4');
assert.deepEqual(calls.slice(staleBefore).map((c) => c[0]), ['list', 'disconnect', 'connect', 'list']);
const closeBefore = calls.length;
await explicit.close(poolSession);
assert.deepEqual(calls.slice(closeBefore).map((c) => c[0]), ['disconnect']);
// ':' is legal in SMB names and must stay listed.
bridge.list = async () => [{ name: 'a:b.mp4', isDir: false, size: 1, mtimeMs: 1 }];
const colonSession = await explicit.openSession({ ...endpoint, path: '/' }, new NetworkCredentialSession('', ''));
assert.equal((await explicit.list(colonSession, '/'))[0].name, 'a:b.mp4');
bridge.list = realList;
await explicit.close(colonSession);

console.log('PASS: SMB share/path routing, exact reads, safe failure categories and native handle cleanup.');

// Static contracts: read-only surface, no logging, SMB1 refusal, read cap, handle release, dispatch.
const text = (path) => readFileSync(new URL(`../${path}`, import.meta.url), 'utf8');
const cpp = text('entry/src/main/cpp/smb_readonly_napi.cpp');
const dts = text('entry/src/main/cpp/types/libxplayer_smb/index.d.ts');
const cmake = text('entry/src/main/cpp/CMakeLists.txt');
const browser = text('entry/src/main/ets/media/ServerBrowser.ets');
const exported = [...dts.matchAll(/export function (\w+)/g)].map((m) => m[1]).sort();
assert.deepEqual(exported, ['cancelDownload', 'closeFile', 'connect', 'disconnect', 'downloadToFd', 'downloadToFdMulti', 'list', 'listShares', 'openFile', 'readAt', 'rmdir', 'stat', 'unlink']);
assert.deepEqual([...cpp.matchAll(/Binding\{"(\w+)"/g)].map((m) => m[1]).sort(), exported);
assert.doesNotMatch(`${dts}\n${cpp}`, /smb2_(write|pwrite|mkdir|rename|truncate|ftruncate|fsync|symlink|set_file_info)|O_(WRONLY|RDWR|CREAT|TRUNC|APPEND)|\bdelete\w*\s*\(|\bmkdir\w*\s*\(/i);
assert.doesNotMatch(cpp, /printf|fprintf|std::cout|std::cerr|hilog|OH_LOG/);
// libsmb2 error text may be read in exactly one place, ConnectStage, which only matches it and returns a stage number.
const stageFn = cpp.match(/uint32_t ConnectStage\([^)]*\)\r?\n\{[\s\S]*?\r?\n\}\r?\n/)?.[0] ?? '';
assert.match(stageFn, /smb2_get_error/);
assert.doesNotMatch(stageFn, /napi_|Text\(|throw/);
assert.doesNotMatch(cpp.replace(stageFn, ''), /smb2_get_error/);
assert.doesNotMatch(cpp, /napi_(throw_error|create_error)\([^;]*(username|password|endpoint|path|share)/);
// SMB1 refusal: libsmb2 speaks 2/3 only, the negotiated dialect is re-checked, nothing may request SMB1.
assert.match(cpp, /smb2_set_version\(smb, SMB2_VERSION_ANY\)/);
assert.match(cpp, /SupportedDialect\(smb2_get_dialect\(smb\)\)/);
assert.doesNotMatch(cpp, /smb1|SMB1|SMB2_VERSION_(0[01]|1)/i);
// Cap, mutex, async work, cleanup.
assert.match(cpp, /MAX_READ = 4 \* 1024 \* 1024/);
assert.match(cpp, /ReadInteger\(env, args\[3\], 1, MAX_READ\)/);
assert.match(cpp, /std::lock_guard lock\(connection->mutex\)/);
assert.match(cpp, /napi_create_async_work/);
assert.match(cpp, /for \(const auto& \[id, file\] : connection\.files\)\s*\{\s*CloseFile/);
assert.match(cpp, /smb2_disconnect_share_async/);
assert.match(cmake, /libsmb2\.a/);
assert.match(cmake, /ace_napi/);
assert.equal(JSON.parse(text('entry/oh-package.json5')).dependencies['libxplayer_smb.so'], 'file:./src/main/cpp/types/libxplayer_smb');

assert.match(cpp, /while \(auto\* entry = smb2_readdir[\s\S]*?if \(smb2_get_nterror\(smb\) != 0\) \{\s*throw UNREACHABLE;/);
assert.match(cpp, /void RejectUnsafePath[\s\S]*?path\.find\('\\\\'\)[\s\S]*?"\.\."[\s\S]*?throw NOT_FOUND/);
assert.match(cpp, /ReadString\(env, args\[1\], req\.path\);\s*RejectUnsafePath\(req\.path\);/);
for (const f of ['libsmb2-LGPL-2.1.txt', 'libsmb2-COPYING.txt']) {
  assert.ok(text(`entry/src/main/resources/rawfile/licenses/${f}`).length > 500);
  assert.match(text('THIRD_PARTY_NOTICES.md'), new RegExp(f.replace(/\./g, '\.')));
}
const ets = implementation;
assert.doesNotMatch(ets, /console\.|hilog|JSON\.stringify|smb\.(write|delete|mkdir|rename)/i);
assert.match(ets, /MAX_SMB_READ_BYTES: number = 4 \* 1024 \* 1024/);
// Every pooled share connection is disconnected on error or session close; every open file is closed then disconnected.
assert.match(ets, /readonly sharePool: Map<string, PooledSmbShare>/);
assert.match(ets, /withPooledShare[\s\S]*?const id: number = await this\.connect[\s\S]*?await this\.disconnect\(failed\)/);
assert.match(ets, /releaseSession[\s\S]*?state\.sharePool\.values\(\)[\s\S]*?this\.disconnect\(id\)[\s\S]*?state\.sharePool\.clear\(\)/);
assert.match(ets, /finally \{\s*if \(!retained\) await this\.disconnect\(connectionId\);/);
assert.match(ets, /releaseFile[\s\S]*?smb\.closeFile\([\s\S]*?finally \{\s*await this\.disconnect\(record\.connectionId\);/);
assert.equal((ets.match(/smb\.connect\(/g) ?? []).length, 1);
assert.equal((ets.match(/this\.connect\(/g) ?? []).length, 4);
assert.match(ets, /session\.useCredentials/);
assert.doesNotMatch(ets, /CredentialVault|Preferences|preferences/);
// Dispatch through ServerBrowser, same lease/proxy path as FTP and WebDAV.
assert.match(browser, /import \{ SmbNetworkSource \} from '\.\/SmbNetworkSource'/);
assert.match(browser, /case 'smb': return new SmbNetworkSource\(server\.share, server\.domain \?\? ''\)/);
assert.match(browser, /protocol === 'ftp' \|\| protocol === 'smb'/);
assert.match(browser, /WebDavPlaybackLeaseRegistry\.create\(source, session, paths, this\.server\?\.id/);
assert.match(browser, /new CredentialVault\(\)\.load\(server\.id\)/);
console.log('PASS: SMB native surface is read-only, SMB1-refusing, capped and handle-safe; ServerBrowser dispatches smb.');
