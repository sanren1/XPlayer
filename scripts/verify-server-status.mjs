import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import {
  SERVER_PROBE_CONCURRENCY,
  SERVER_PROBE_THROTTLE_MS,
  SERVER_PROBE_TIMEOUT_MS,
  ServerStatusTracker,
  isIpv4Address,
  orderProbeAddresses,
  resolveServerProbePort,
  serverReachabilityLabel
} from '../entry/src/main/ets/media/ServerStatusModel.ts';

function makeServer(overrides = {}) {
  return {
    id: 's1',
    name: 'Server',
    protocol: 'webdav',
    scheme: 'http',
    host: '192.168.1.10',
    path: '/',
    username: '',
    authType: 'basic',
    ...overrides
  };
}

// Defaults & constants
assert.equal(SERVER_PROBE_TIMEOUT_MS, 2500);
assert.equal(SERVER_PROBE_CONCURRENCY, 3);
assert.equal(SERVER_PROBE_THROTTLE_MS, 30000);

// resolveServerProbePort: all 5 protocols + custom port + legacy undefined protocol + invalid port
assert.equal(resolveServerProbePort(makeServer({ protocol: undefined, scheme: 'http' })), 80);
assert.equal(resolveServerProbePort(makeServer({ protocol: 'webdav', scheme: 'https' })), 443);
assert.equal(resolveServerProbePort(makeServer({ protocol: 'ftp', scheme: 'ftp' })), 21);
assert.equal(resolveServerProbePort(makeServer({ protocol: 'smb', scheme: 'smb' })), 445);
assert.equal(resolveServerProbePort(makeServer({ protocol: 'jellyfin', scheme: 'http' })), 8096);
assert.equal(resolveServerProbePort(makeServer({ protocol: 'jellyfin', scheme: 'https' })), 443);
assert.equal(resolveServerProbePort(makeServer({ protocol: 'emby', scheme: 'http' })), 8096);
assert.equal(resolveServerProbePort(makeServer({ protocol: 'emby', scheme: 'https' })), 443);
assert.equal(resolveServerProbePort(makeServer({ protocol: 'webdav', scheme: 'http', port: 5005 })), 5005);
assert.equal(resolveServerProbePort(makeServer({ protocol: 'jellyfin', scheme: 'http', port: 18096 })), 18096);
assert.equal(resolveServerProbePort(makeServer({ protocol: 'smb', scheme: 'smb', port: 1445 })), 1445);
assert.equal(resolveServerProbePort(makeServer({ protocol: 'ftp', scheme: 'ftp', port: 2121 })), 2121);
assert.equal(resolveServerProbePort(makeServer({ protocol: 'emby', scheme: 'http', port: 0 })), 8096);
assert.equal(resolveServerProbePort(makeServer({ protocol: 'webdav', scheme: 'https', port: 70000 })), 443);

// isIpv4Address
for (const valid of ['0.0.0.0', '127.0.0.1', '192.168.1.10', '255.255.255.255', '10.20.30.40']) {
  assert.equal(isIpv4Address(valid), true, `expected valid IPv4: ${valid}`);
}
for (const invalid of ['', '256.0.0.1', '192.168.1.300', '192.168.1', '192.168.1.1.1', '192.168.01.1', 'example.com', '::1', '[::1]', ' 192.168.1.1']) {
  assert.equal(isIpv4Address(invalid), false, `expected invalid IPv4: ${invalid}`);
}

// orderProbeAddresses: IPv4 first, IPv6 second, dedup, invalid ignored
assert.deepEqual(
  orderProbeAddresses([
    { address: '::1', family: 2 },
    { address: '192.168.1.2', family: 1 },
    { address: 'bad', family: 3 },
    { address: '', family: 1 },
    { address: '::1', family: 2 },
    { address: '192.168.1.3', family: 1 },
    { address: '192.168.1.2', family: 1 },
    { address: 'fe80::1', family: 2 }
  ]),
  [
    { address: '192.168.1.2', family: 1 },
    { address: '192.168.1.3', family: 1 },
    { address: '::1', family: 2 },
    { address: 'fe80::1', family: 2 }
  ]
);

// serverReachabilityLabel
assert.equal(serverReachabilityLabel('online'), '在线');
assert.equal(serverReachabilityLabel('offline'), '离线');
assert.equal(serverReachabilityLabel('checking'), '检测中');
assert.equal(serverReachabilityLabel('unknown'), '');
assert.equal(serverReachabilityLabel(undefined), '');

const flush = async () => {
  await Promise.resolve();
  await Promise.resolve();
  await Promise.resolve();
  await Promise.resolve();
};

// Concurrency cap (<= 3) + initial checking + snapshot/revision
{
  const servers = ['a', 'b', 'c', 'd', 'e'].map((id) => makeServer({ id }));
  const deferred = new Map();
  let inFlight = 0;
  let maxInFlight = 0;
  let changes = 0;
  let now = 1000;

  const tracker = new ServerStatusTracker(
    (s) => new Promise((resolve, reject) => {
      inFlight += 1;
      maxInFlight = Math.max(maxInFlight, inFlight);
      deferred.set(s.id, {
        ok: (v) => { inFlight -= 1; resolve(v); },
        fail: (e) => { inFlight -= 1; reject(e); }
      });
    }),
    () => { changes += 1; },
    { concurrency: 3, throttleMs: 30000, nowFn: () => now }
  );

  tracker.refresh(servers);
  assert.equal(inFlight, 3);
  assert.equal(maxInFlight, 3);
  assert.equal(tracker.snapshot().get('a'), 'checking');
  assert.equal(tracker.snapshot().get('e'), 'checking');
  assert.equal(tracker.revision(), 1);
  assert.equal(changes, 1);

  // Snapshot copy cannot mutate internal state
  tracker.snapshot().set('a', 'online');
  assert.equal(tracker.snapshot().get('a'), 'checking');

  // Complete a (online), b (offline), c (reject -> offline)
  deferred.get('a').ok(true);
  deferred.get('b').ok(false);
  deferred.get('c').fail(new Error('network'));
  await flush();
  assert.equal(maxInFlight, 3);
  assert.equal(deferred.has('d'), true);
  assert.equal(deferred.has('e'), true);
  assert.equal(tracker.snapshot().get('a'), 'online');
  assert.equal(tracker.snapshot().get('b'), 'offline');
  assert.equal(tracker.snapshot().get('c'), 'offline');

  deferred.get('d').ok(true);
  deferred.get('e').ok(true);
  await flush();
  assert.equal(inFlight, 0);
  assert.equal(tracker.snapshot().get('d'), 'online');
  assert.equal(tracker.snapshot().get('e'), 'online');

  // Throttle skips within 30s window when not forced
  const countBefore = deferred.size;
  now = 20000;
  tracker.refresh(servers, false);
  assert.equal(deferred.size, countBefore);

  // force=true bypasses throttle and preserves previous results while re-probing
  let probesAfterForce = 0;
  const trackerForce = new ServerStatusTracker(
    (s) => new Promise((resolve) => {
      probesAfterForce += 1;
      deferred.set(`f:${s.id}:${probesAfterForce}`, { ok: resolve });
    }),
    () => {},
    { throttleMs: 30000, nowFn: () => now }
  );
  now = 1000;
  trackerForce.refresh([makeServer({ id: 'x' })]);
  deferred.get('f:x:1').ok(true);
  await flush();
  assert.equal(trackerForce.snapshot().get('x'), 'online');
  now = 5000;
  trackerForce.refresh([makeServer({ id: 'x' })], false);
  assert.equal(probesAfterForce, 1);
  trackerForce.refresh([makeServer({ id: 'x' })], true);
  assert.equal(probesAfterForce, 2);
  assert.equal(trackerForce.snapshot().get('x'), 'online', 'existing online status preserved while re-probing');
  deferred.get('f:x:2').ok(false);
  await flush();
  assert.equal(trackerForce.snapshot().get('x'), 'offline');
}

// probeOne + generation cancel + mark + remove + dispose
{
  const resolvers = new Map();
  let changes = 0;
  let seq = 0;
  let now = 1000;
  const tracker = new ServerStatusTracker(
    (s) => new Promise((resolve) => {
      const k = `${s.id}#${++seq}`;
      resolvers.set(k, resolve);
    }),
    () => { changes += 1; },
    { nowFn: () => now }
  );

  // Start refresh #1 for s1
  tracker.refresh([makeServer({ id: 's1' })]);
  assert.equal(resolvers.has('s1#1'), true);

  // Force refresh #2 supersedes #1
  now = 2000;
  tracker.refresh([makeServer({ id: 's1' })], true);
  assert.equal(resolvers.has('s1#2'), true);

  // Stale #1 returns online, must be ignored
  resolvers.get('s1#1')(true);
  await flush();
  assert.equal(tracker.snapshot().get('s1'), 'checking');

  // Fresh #2 returns offline, accepted
  resolvers.get('s1#2')(false);
  await flush();
  assert.equal(tracker.snapshot().get('s1'), 'offline');

  // probeOne immediately probes s2
  tracker.probeOne(makeServer({ id: 's2' }));
  assert.equal(tracker.snapshot().get('s2'), 'checking');
  resolvers.get('s2#3')(true);
  await flush();
  assert.equal(tracker.snapshot().get('s2'), 'online');

  // mark overrides in-flight probeOne
  tracker.probeOne(makeServer({ id: 's2' }));
  tracker.mark('s2', 'online');
  resolvers.get('s2#4')(false);
  await flush();
  assert.equal(tracker.snapshot().get('s2'), 'online');

  // remove deletes entry and cancels in-flight
  tracker.probeOne(makeServer({ id: 's3' }));
  tracker.remove('s3');
  assert.equal(tracker.snapshot().has('s3'), false);
  resolvers.get('s3#5')(true);
  await flush();
  assert.equal(tracker.snapshot().has('s3'), false);

  // dispose suppresses future updates and callbacks
  tracker.probeOne(makeServer({ id: 's4' }));
  const changesBeforeDispose = changes;
  tracker.dispose();
  resolvers.get('s4#6')(true);
  await flush();
  assert.equal(changes, changesBeforeDispose);
}

// Source-level contract checks
const read = (p) => readFileSync(new URL(`../${p}`, import.meta.url), 'utf8');

const probe = read('entry/src/main/ets/media/ServerStatusProbe.ets');
assert.ok(!probe.includes('CredentialVault'), 'ServerStatusProbe must not touch CredentialVault');
assert.doesNotMatch(probe, /\bconsole\.|\bhilog\.|recordDiagnostic/, 'ServerStatusProbe must not log host/port/url');
assert.ok(probe.includes('connection.getAddressesByName('), 'uses connection.getAddressesByName');
assert.ok(probe.includes('socket.constructTCPSocketInstance()'), 'uses socket.constructTCPSocketInstance');
assert.ok(probe.includes("tcp.off('close'") && probe.includes("tcp.off('error'") && probe.includes('tcp.close()'),
  'cleans up listeners and closes TCPSocket');
assert.ok(probe.includes('export function createServerStatusMonitor('), 'exports createServerStatusMonitor');

const sidebar = read('entry/src/main/ets/components/home/FloatingSidebar.ets');
assert.ok(sidebar.includes('${item.id}|${item.title}|${item.detail ?? \'\'}|${item.status ?? \'\'}'),
  'FloatingSidebar server ForEach key must include item.status');
assert.ok(!/\(item: SidebarEntry\) => item\.id\)/.test(sidebar), 'FloatingSidebar must not key by id alone');
assert.equal((sidebar.match(/ResponseType\.LongPress/g) ?? []).length, 3);
assert.equal((sidebar.match(/ResponseType\.RightClick/g) ?? []).length, 3);
assert.equal((sidebar.match(/MenuPreviewMode\.NONE/g) ?? []).length, 3);

const listRow = read('entry/src/main/ets/components/ListRow.ets');
assert.ok(!listRow.includes('.border('), 'ListRow must not use .border(');
assert.ok(listRow.includes('@Prop status?: ServerReachability'), 'ListRow supports optional status prop');
assert.ok(listRow.includes('serverReachabilityLabel(this.status)'), 'ListRow sets accessibilityText');

const folderTile = read('entry/src/main/ets/components/home/FolderTile.ets');
assert.ok(!folderTile.includes('.border('), 'FolderTile must not use .border(');
assert.ok(folderTile.includes('@Prop status?: ServerReachability'), 'FolderTile supports optional status prop');
assert.ok(folderTile.includes('serverReachabilityLabel(this.status)'), 'FolderTile sets accessibilityText');

const narrow = read('entry/src/main/ets/components/home/NarrowHome.ets');
assert.ok(narrow.includes('status: this.current(item).status'), 'NarrowHome passes status to FolderTile');
assert.equal((narrow.match(/immersiveMenuMaterial\(this\.materialEnabled, this\.materialLevel\)/g) ?? []).length, 7);

const entries = read('entry/src/main/ets/components/home/HomeEntries.ets');
assert.match(entries, /detail: serverProtocolLabel\(s\)/);
assert.match(entries, /status: statuses\?\.get\(s\.id\)/);
assert.match(entries, /servers\(saved: ReadonlyArray<SavedServer>, statuses\?: ReadonlyMap<string, ServerReachability>,\s*statusRevision\?: number\)/);
assert.match(entries, /export \{ createServerStatusMonitor \} from '\.\.\/\.\.\/media\/ServerStatusProbe';/);
assert.match(entries, /export \{ ServerStatusTracker \} from '\.\.\/\.\.\/media\/ServerStatusModel';/);

const home = read('entry/src/main/ets/pages/HomePage.ets');
assert.match(home, /@State private serverStatusRev: number = 0;/);
assert.match(home, /private readonly serverMonitor: ServerStatusTracker = createServerStatusMonitor\(/);
assert.match(home, /this\.serverMonitor\.refresh\(this\.savedServers\(\)\)/);
assert.match(home, /this\.serverMonitor\.probeOne\(server\)/);
assert.match(home, /this\.serverMonitor\.remove\(id\)/);
assert.match(home, /this\.serverMonitor\.dispose\(\)/);
assert.equal((home.match(/this\.sidebarCache\.servers\(this\.savedServers\(\), this\.serverMonitor\.snapshot\(\), this\.serverStatusRev\)/g) ?? []).length, 2);

console.log('verify-server-status OK');
