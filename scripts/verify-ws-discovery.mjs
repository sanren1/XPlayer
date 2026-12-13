import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import * as w from '../entry/src/main/ets/media/WsDiscoveryProtocol.ts';

const read = (p) => readFileSync(new URL(`../entry/src/main/ets/${p}`, import.meta.url), 'utf8');

// probe
const id = w.newMessageId();
assert.match(id, /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/);
assert.notEqual(id, w.newMessageId());
const probe = w.buildProbe(id);
for (const t of ['http://schemas.xmlsoap.org/ws/2005/04/discovery/Probe', `urn:uuid:${id}`,
  '<wsa:To>urn:schemas-xmlsoap-org:ws:2005:04:discovery</wsa:To>', 'http://www.w3.org/2003/05/soap-envelope',
  '<wsd:Types>wsdp:Device</wsd:Types>', 'xmlns:wsdp="http://schemas.xmlsoap.org/ws/2006/02/devprof"'])
  assert.ok(probe.includes(t), t);
assert.equal(w.WSD_GROUP, '239.255.255.250');
assert.equal(w.WSD_PORT, 3702);

// parser: Windows-style ProbeMatches
const sample = `<?xml version="1.0" encoding="utf-8"?><soap:Envelope xmlns:soap="http://www.w3.org/2003/05/soap-envelope" xmlns:wsa="http://schemas.xmlsoap.org/ws/2004/08/addressing" xmlns:wsd="http://schemas.xmlsoap.org/ws/2005/04/discovery" xmlns:wsdp="http://schemas.xmlsoap.org/ws/2006/02/devprof" xmlns:pub="http://schemas.microsoft.com/windows/pub/2005/07"><soap:Header><wsa:To>urn:schemas-xmlsoap-org:ws:2005:04:discovery</wsa:To><wsa:Action>http://schemas.xmlsoap.org/ws/2005/04/discovery/ProbeMatches</wsa:Action><wsa:MessageID>urn:uuid:11111111-2222-4333-8444-555555555555</wsa:MessageID><wsa:RelatesTo>urn:uuid:${id}</wsa:RelatesTo><wsd:AppSequence InstanceId="1" MessageNumber="3"/></soap:Header><soap:Body><wsd:ProbeMatches><wsd:ProbeMatch><wsa:EndpointReference><wsa:Address>urn:uuid:aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee</wsa:Address></wsa:EndpointReference><wsd:Types>wsdp:Device pub:Computer</wsd:Types><wsd:XAddrs>http://192.168.1.23:5357/aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee/</wsd:XAddrs><wsd:MetadataVersion>2</wsd:MetadataVersion></wsd:ProbeMatch></wsd:ProbeMatches></soap:Body></soap:Envelope>`;
assert.equal(w.parseProbeMatches(sample, '192.168.1.23'), '192.168.1.23');
assert.equal(w.parseProbeMatches(sample, 'fe80::1'), '192.168.1.23', 'XAddrs fallback');
assert.equal(w.parseProbeMatches(sample, ''), '192.168.1.23');
assert.equal(w.parseProbeMatches(sample.replace('192.168.1.23', '[fe80::1]'), 'fe80::1'), undefined);
assert.equal(w.parseProbeMatches(sample.replace('192.168.1.23:5357', '999.1.1.1:5357'), 'fe80::1'), undefined);
assert.equal(w.parseProbeMatches(probe, '10.0.0.5'), undefined, 'our own probe is not a match');
assert.equal(w.parseProbeMatches('garbage', '10.0.0.5'), undefined);
assert.equal(w.parseProbeMatches('', '10.0.0.5'), undefined);
assert.equal(w.parseProbeMatches('ProbeMatches ProbeMatch'.repeat(20000), 'x'), undefined, 'oversized junk is bounded');

// merge: mDNS wins, de-dupe by host
const a = [{ name: 'NAS', host: '10.0.0.2', port: 445 }];
const b = [{ name: '10.0.0.2', host: '10.0.0.2', port: 445 }, { name: '10.0.0.3', host: '10.0.0.3', port: 445 }, { name: 'dup', host: '10.0.0.3', port: 445 }];
assert.deepEqual(w.mergeByHost(a, b), [a[0], b[1]]);
assert.deepEqual(w.mergeByHost([], []), []);

// sources
const ws = read('media/WsDiscovery.ets');
const disc = read('media/SmbDiscovery.ets');
for (const [n, s] of [['WsDiscovery', ws], ['WsDiscoveryProtocol', read('media/WsDiscoveryProtocol.ts')], ['SmbDiscovery', disc]])
  assert.ok(!/console\.|hilog/.test(s), `${n} must not log`);
for (const t of ['constructMulticastSocketInstance()', 'addMembership(', "sock.off('message')", 'sock.close()', 'clearTimeout(t)', 'this.generation++'])
  assert.ok(ws.includes(t), `WsDiscovery must contain ${t}`);
assert.match(ws, /stop\(\): void \{[\s\S]*sock\.close\(\)/);
// membership failure is non-fatal: it is recorded, then the probes are still sent (and the fatal path is bind only)
assert.match(ws, /addMembership\(group\)[\s\S]*?\.catch\([^]*?recordDiscovery\('disc-ws-member', false/);
assert.ok(!/stage/.test(ws), 'no stage variable: only bind failure stops the probe');
assert.ok(ws.indexOf("recordDiscovery('disc-ws-member', false") < ws.indexOf('PROBE_COUNT; i++'), 'send loop follows the swallowed membership failure');
assert.ok(!/http|fetch/i.test(ws), 'no HTTP metadata fetch');
// SmbDiscovery: public interface unchanged, WS stopped with mDNS (stop() runs on timeout and failure too)
assert.match(disc, /export interface SmbDevice \{\s*name: string;\s*host: string;\s*port: number;\s*\}/);
assert.match(disc, /start\(context: common\.Context, onFound: \(device: SmbDevice\) => void, onLost: \(name: string\) => void,\s*onDone: \(\) => void\): void/);
assert.match(disc, /stop\(\): void \{[\s\S]*this\.ws\.stop\(\)/);
assert.match(disc, /setTimeout\(\(\): void => \{\s*this\.stop\(\);\s*onDone\(\);/);
assert.ok(disc.includes('this.ws.start('));
// NetBIOS: packet builder + parser (realistic node-status reply for a Windows PC named DESKTOP-ABC)
import * as nb from '../entry/src/main/ets/media/NbnsProtocol.ts';
const req = nb.buildNodeStatusRequest(0x5851);
assert.equal(req.length, 50);
assert.deepEqual([...req.subarray(0, 12)], [0x58, 0x51, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0]);
assert.equal(Buffer.from(req.subarray(13, 45)).toString('latin1'), 'CK' + 'A'.repeat(30));
assert.deepEqual([...req.subarray(12, 13), ...req.subarray(45)], [0x20, 0, 0, 0x21, 0, 1]);
assert.equal(nb.NBNS_PORT, 137);
const nbName = (s, suffix, flags) => [...Buffer.from(s.padEnd(15, ' '), 'latin1'), suffix, flags >> 8, flags & 255];
const reply = (entries, mid = []) => Uint8Array.from([0x58, 0x51, 0x84, 0, 0, 0, 0, 1, 0, 0, 0, 0,
  0x20, ...Buffer.from('CKAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA', 'latin1'), 0, 0, 0x21, 0, 1, 0, 0, 0, 0, 0, entries.length * 18 + 1,
  entries.length, ...entries.flat(), ...mid]);
const winReply = reply([nbName('DESKTOP-ABC', 0x00, 0x0400), nbName('WORKGROUP', 0x00, 0x8400), nbName('DESKTOP-ABC', 0x20, 0x0400)], new Array(46).fill(0));
assert.deepEqual(nb.parseNodeStatusReply(winReply), { name: 'DESKTOP-ABC' });
assert.deepEqual(nb.parseNodeStatusReply(reply([nbName('WORKGROUP', 0x00, 0x8400), nbName('NAS', 0x20, 0x0400)])), { name: 'NAS' }, 'group skipped');
assert.deepEqual(nb.parseNodeStatusReply(reply([nbName('PC', 0x03, 0x0400)])), {}, 'no workstation/server name');
assert.deepEqual(nb.parseNodeStatusReply(reply([nbName('\u00e9PC', 0x00, 0x0400)])), {}, 'non-ASCII name falls back to IP');
assert.equal(nb.parseNodeStatusReply(req), undefined, 'a request is not a reply');
assert.equal(nb.parseNodeStatusReply(winReply.subarray(0, 30)), undefined, 'truncated');
assert.equal(nb.parseNodeStatusReply(winReply.subarray(0, 70)).name, undefined, 'entry cut short is ignored');
assert.equal(nb.parseNodeStatusReply(new Uint8Array(0)), undefined);
assert.equal(nb.parseNodeStatusReply(new Uint8Array(5000).fill(0xff)), undefined);
// merge priority: mDNS name > NetBIOS name > WS bare IP
assert.equal(nb.weakEntryAction(undefined, '10.0.0.4', '10.0.0.4'), 'add');
assert.equal(nb.weakEntryAction('10.0.0.4', '10.0.0.4', 'DESKTOP-ABC'), 'upgrade');
assert.equal(nb.weakEntryAction('DESKTOP-ABC', '10.0.0.4', '10.0.0.4'), 'skip');
assert.equal(nb.weakEntryAction('A', '10.0.0.4', 'B'), 'skip');
const mdnsHit = { name: 'NAS', host: '10.0.0.2', port: 445 };
const nbHit = { name: 'DESKTOP-ABC', host: '10.0.0.2', port: 445 };
const wsHit = { name: '10.0.0.2', host: '10.0.0.2', port: 445 };
assert.deepEqual(w.mergeByHost([mdnsHit], [nbHit, wsHit]), [mdnsHit]);
assert.deepEqual(w.mergeByHost([], [nbHit, wsHit]), [nbHit]);
assert.deepEqual(w.mergeByHost([], [wsHit]), [wsHit]);

// source: sockets closed, no logging of content, no swallowed catch
const nbs = read('media/NbnsDiscovery.ets');
const diag = read('media/DiscoveryDiag.ets');
const model0 = read('diagnostics/DiagnosticLogModel.ts');
// lookup only for hosts still named by their bare IP
assert.equal(nb.needsNameLookup('10.0.0.4', '10.0.0.4'), true);
assert.equal(nb.needsNameLookup('DESKTOP-ABC', '10.0.0.4'), false);
assert.equal(nb.needsNameLookup(undefined, '10.0.0.4'), false, 'mDNS hosts are not weak entries');
assert.ok(!/sweepTargets|NBNS_ADDRESS|getLocalAddress|broadcast|disc-nb-local/.test(nbs + read('media/NbnsProtocol.ts') + model0), 'no broadcast/sweep');
for (const t of ['constructUDPSocketInstance()', 'lookup(', 'RETRY_MS = 500', "sock.off('message')", 'sock.close()', 'clearTimeout(t)', 'this.generation++'])
  assert.ok(nbs.includes(t), `NbnsDiscovery must contain ${t}`);
assert.match(nbs, /stop\(\): void \{[\s\S]*sock\.close\(\)/);
assert.ok(disc.includes('this.nb.start(') && /stop\(\): void \{[\s\S]*this\.nb\.stop\(\)/.test(disc), 'SmbDiscovery runs and stops NetBIOS');
assert.ok(/this\.nb\.lookup\(/.test(disc), 'WS hosts trigger a lookup');
for (const [n, s] of [['NbnsDiscovery', nbs], ['NbnsProtocol', read('media/NbnsProtocol.ts')], ['DiscoveryDiag', diag]])
  assert.ok(!/console\.|hilog/.test(s), `${n} must not log`);
for (const [n, s] of [['WsDiscovery', ws], ['NbnsDiscovery', nbs], ['SmbDiscovery', disc]]) {
  for (const m of s.matchAll(/catch\s*(?:\(([^)]*)\))?\s*(?:\{([^]*?)\}\s*\)?[;\n])/g)) {
    assert.ok(/recordDiscovery\(/.test(m[2]), `${n}: catch must record a diagnostic: ${m[0].slice(0, 60)}`);
  }
  assert.ok(!/recordDiscovery\([^)]*(address|host\b|name\b|message|remoteInfo)/.test(s.replace(/\(host: string[^)]*\)/g, '')), `${n}: diagnostics carry no addresses or names`);
}
for (const t of ["'smb'", 'platformCode', 'quantity']) assert.ok(diag.includes(t), t);
const reasons = [...(nbs + ws + disc).matchAll(/recordDiscovery\('([a-z-]+)'/g)].map((m) => m[1]);
const model = read('diagnostics/DiagnosticLogModel.ts');
for (const r of new Set(reasons)) assert.ok(model.includes(`'${r}'`), `reason ${r} whitelisted`);

// no new permission
const mod = readFileSync(new URL('../entry/src/main/module.json5', import.meta.url), 'utf8');
assert.deepEqual([...mod.matchAll(/"ohos\.permission\.[A-Z_]+"/g)].map((m) => m[0]).sort(), ['"ohos.permission.FILE_ACCESS_PERSIST"', '"ohos.permission.GET_NETWORK_INFO"', '"ohos.permission.INTERNET"', '"ohos.permission.KEEP_BACKGROUND_RUNNING"', '"ohos.permission.VIBRATE"']);
console.log('ws-discovery ok');
