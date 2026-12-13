import assert from 'node:assert/strict';
import { FtpReplyReader, normalizeFtpPath, parseEpsvPort, parsePasvPort, parseFtpListing } from
  '../entry/src/main/ets/media/FtpCore.ts';
import { FtpNetworkSource } from '../entry/src/main/ets/media/FtpNetworkSource.ts';
import { NetworkCredentialSession } from '../entry/src/main/ets/media/ReadOnlyNetworkSource.ts';

const encoder = new TextEncoder();
const endpoint = { scheme: 'ftp', host: 'server.invalid', path: '/media' };
const chunks = (...texts) => texts.map((text) => encoder.encode(text));
const reason = (code) => (error) => error.code === code && error.message === `NETWORK_${code}`;

const replies = new FtpReplyReader();
replies.push(encoder.encode('220-Welc'));
assert.equal(replies.take(), undefined);
replies.push(encoder.encode('ome 雪\r\n123 other\r\n220 Ready\r\n331 Pass\r\n'));
assert.equal(replies.take().code, 220);
assert.equal(replies.take().code, 331);
assert.equal(replies.take(), undefined);
assert.throws(() => replies.push(new Uint8Array(65537)), reason('UNSUPPORTED_RESPONSE'));
assert.equal(parseEpsvPort('Entering Extended Passive Mode (!!!2453!)'), 2453);
assert.equal(parsePasvPort('Entering Passive Mode (198,51,100,99,9,149)'), 2453);
assert.throws(() => parseEpsvPort('(|||65536|)'), reason('UNSUPPORTED_RESPONSE'));
assert.throws(() => parsePasvPort('(198,51,100,99,0,0)'), reason('UNSUPPORTED_RESPONSE'));

for (const path of ['/media/../secret', '/media/%2e%2e/secret', '/media/%2Fsecret',
  '/media/%5csecret', '/media/file\r\nDELE root', '/media/file%0D%0ADELE', '/media/%00',
  '/media/%', '/media-other/file']) {
  assert.throws(() => normalizeFtpPath('/media', path), reason('INVALID_ENDPOINT'), JSON.stringify(path));
}
assert.equal(normalizeFtpPath('/media', '/media/%252e%252e'), '/media/%252e%252e');
assert.equal(normalizeFtpPath('/media', '/media/雪.mp4'), '/media/%E9%9B%AA.mp4');
assert.equal(normalizeFtpPath('/media//clips/', '/media//clips/clip[1].mp4'), '/media/clips/clip%5B1%5D.mp4');
const listed = parseFtpListing(
  'type=cdir; .\r\ntype=pdir; ..\r\ntype=file;size=9;modify=20261128160000.125; 雪 %2F.mp4\r\n' +
  'type=dir; clips\r\ntype=file;size=9; ../escape\r\ntype=OS.unix=slink; link\r\n',
  '/media', true
);
assert.deepEqual(listed.map(({ path, name, isDirectory, size }) => ({ path, name, isDirectory, size })), [
  { path: '/media/%E9%9B%AA%20%252F.mp4', name: '雪 %2F.mp4', isDirectory: false, size: 9 },
  { path: '/media/clips', name: 'clips', isDirectory: true, size: undefined }
]);
assert.equal(listed[0].modifiedTimeMs, Date.UTC(2026, 10, 28, 16, 0, 0, 125));
const unix = 'total 2\n-rw-r--r-- 1 owner group 9 Nov 28 16:00 movie one.mp4\n' +
  'drwxr-xr-x 2 owner group 4096 Nov 28 2026 clips\n' +
  'lrwxr-xr-x 1 owner group 5 Nov 28 16:00 link -> /else\n';
assert.deepEqual(parseFtpListing(unix, '/media', false).map(({ name, isDirectory, size }) =>
  ({ name, isDirectory, size })), [
  { name: 'movie one.mp4', isDirectory: false, size: 9 },
  { name: 'clips', isDirectory: true, size: undefined }
]);

class FakeTransport {
  controls = [];
  data = [];
  awaitingData = [];
  events = [];
  authenticationFails = false;
  epsv = false;
  mlsd = false;
  shortRead = false;
  stallRead = false;
  completionCode = undefined;

  async resolve(host) {
    assert.equal(host, 'server.invalid');
    return { address: '192.0.2.7', family: 1 };
  }

  decodeUtf8(bytes) { return new TextDecoder('utf-8', { fatal: true }).decode(bytes); }

  createSocket(limit) {
    const transport = this;
    return {
      queue: [],
      closed: false,
      commands: [],
      async connect(peer, port) {
        assert.equal(peer.address, '192.0.2.7');
        if (port === 21) {
          transport.controls.push(this);
          this.queue.push(...chunks('220 hello\r', '\n'));
        } else {
          assert.equal(port, 2453);
          const control = transport.awaitingData.shift();
          assert.ok(control);
          control.data = this;
          transport.data.push(this);
        }
        this.port = port;
      },
      async send(command) {
        this.commands.push(command);
        const data = this.data;
        const sendReply = (reply) => this.queue.push(...chunks(reply));
        if (command === 'USER tester\r\n') sendReply('331 password\r\n');
        else if (command === 'USER anonymous\r\n') sendReply('230 ok\r\n');
        else if (command === 'PASS example\r\n') sendReply(transport.authenticationFails ? '530 secret\r\n' : '230 ok\r\n');
        else if (command === 'OPTS UTF8 ON\r\n') sendReply('200 UTF8\r\n');
        else if (command === 'TYPE I\r\n') sendReply('200 binary\r\n');
        else if (command === 'EPSV\r\n') {
          if (transport.epsv) transport.awaitingData.push(this);
          sendReply(transport.epsv ? '229 extended (|||2453|)\r\n' : '502 fallback\r\n');
        } else if (command === 'PASV\r\n') {
          transport.awaitingData.push(this);
          sendReply('227 passive (198,51,100,99,9,149)\r\n');
        } else if (command === 'SIZE /media/雪 %2F.mp4\r\n') sendReply('213 9\r\n');
        else if (command === 'SIZE /media/clips\r\n') sendReply('550 unavailable\r\n');
        else if (command === 'MLSD /media\r\n') {
          if (transport.mlsd) {
            const listing = encoder.encode('type=file;size=9; 雪 %2F.mp4\r\n');
            data.queue.push(listing.slice(0, 19), listing.slice(19));
            sendReply('150 data\r\n226 done\r\n');
          } else sendReply('502 use LIST\r\n');
        } else if (command === 'LIST /media\r\n') {
          data.queue.push(...chunks(unix));
          sendReply('150 data\r\n226 done\r\n');
        } else if (/^REST [0-9]+\r\n$/.test(command)) {
          this.offset = Number(command.slice(5));
          sendReply('350 restart accepted\r\n');
        } else if (command === 'RETR /media/雪 %2F.mp4\r\n') {
          assert.equal(this.port, 21);
          const bytes = encoder.encode('123456789').slice(this.offset);
          if (!transport.stallRead) {
            data.queue.push(bytes.slice(0, 1));
            if (!transport.shortRead) data.queue.push(bytes.slice(1));
          }
          sendReply('150 transfer\r\n');
          data.onFinish = () => {
            const code = transport.completionCode ?? (this.offset + data.limit < 9 ? 426 : 226);
            sendReply(`${code} transfer finished\r\n`);
          };
          transport.events.push('retrieve');
        } else assert.fail(`Unexpected command ${command}`);
      },
      async read() {
        if (this.port === 21 && this.queue.length === 0) assert.fail('Control completion read before data socket closed');
        if (transport.stallRead && this.port !== 21) {
          return new Promise((resolve) => { this.finishRead = resolve; });
        }
        return this.queue.shift();
      },
      async close() {
        if (this.closed) return;
        this.closed = true;
        if (this.finishRead) this.finishRead(undefined);
        if (this.onFinish) this.onFinish();
      },
      limit
    };
  }
}

const transport = new FakeTransport();
const source = new FtpNetworkSource(transport);
const credentials = new NetworkCredentialSession('tester', 'example');
const session = await source.openSession(endpoint, credentials);
assert.deepEqual((await source.list(session, '/media')).map((entry) => entry.name), ['movie one.mp4', 'clips']);
assert.equal((await source.stat(session, '/media/clips')).isDirectory, true);
transport.mlsd = true;
transport.epsv = true;
const [remote] = await source.list(session, '/media');
assert.equal(remote.name, '雪 %2F.mp4');
const file = await source.open(session, remote.path);
assert.equal(file.size, 9);
const controlCount = transport.controls.length;
const ranges = await Promise.all([
  source.readAt(file, { offset: 2, length: 3 }),
  source.readAt(file, { offset: 6, length: 3 })
]);
assert.deepEqual(ranges.map((range) => new TextDecoder().decode(range)), ['345', '789']);
assert.equal(transport.controls.length, controlCount + 2);
for (const control of transport.controls.slice(controlCount)) {
  assert.ok(control.closed);
  assert.equal(control.commands.at(-1), 'RETR /media/雪 %2F.mp4\r\n');
  assert.ok(control.data.closed);
}
transport.shortRead = true;
await assert.rejects(source.readAt(file, { offset: 6, length: 3 }), reason('RANGE_MISMATCH'));
transport.shortRead = false;
transport.completionCode = 426;
await assert.rejects(source.readAt(file, { offset: 6, length: 3 }), reason('PROTOCOL_ERROR'));
transport.completionCode = undefined;
const connections = transport.controls.length;
await assert.rejects(source.readAt(file, { offset: 8, length: 2 }), reason('RANGE_MISMATCH'));
await assert.rejects(source.list(session, '/media/%2Fsecret'), reason('INVALID_ENDPOINT'));
assert.equal(transport.controls.length, connections);

transport.authenticationFails = true;
await assert.rejects(source.list(session, '/media'), reason('INVALID_CREDENTIALS'));
assert.ok(transport.controls.at(-1).closed);
transport.authenticationFails = false;
transport.stallRead = true;
const prior = transport.events.length;
const pendingRead = source.readAt(file, { offset: 0, length: 3 });
const canceled = assert.rejects(pendingRead);
while (transport.events.length === prior) await new Promise((resolve) => setImmediate(resolve));
await source.close(session);
await canceled;
assert.equal(credentials.isCleared(), true);
assert.ok(transport.controls.at(-1).closed);
assert.ok(transport.data.at(-1).closed);
console.log('PASS: FTP control, same-peer passive mode, path boundaries, directory listings, parallel exact ranges and close.');
