import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import * as m from '../entry/src/main/ets/data/ServerModel.ts';

const read = (p) => readFileSync(new URL(`../entry/src/main/ets/${p}`, import.meta.url), 'utf8');

// ports
assert.deepEqual(['http', 'https', 'ftp', 'smb'].map(m.defaultServerPort), [80, 443, 21, 445]);
assert.equal(m.parseServerPortInput(''), undefined);
assert.equal(m.parseServerPortInput(' 8080 '), 8080);
for (const bad of ['0', '65536', '12a', '-1', '1.5', '123456']) assert.equal(m.parseServerPortInput(bad), null, bad);
assert.equal(m.parseServerPortInput('65535'), 65535);

// host
assert.equal(m.cleanServerHost('  nas.local '), 'nas.local');
for (const bad of ['', 'a b', 'a/b', 'http://x', 'u@h']) assert.equal(m.cleanServerHost(bad), undefined, bad);

// pasted url
assert.deepEqual(m.parsePastedServerUrl('https://example.com:5006/dav/v', 'webdav'),
  { scheme: 'https', host: 'example.com', port: '5006', path: '/dav/v', share: '' });
assert.deepEqual(m.parsePastedServerUrl('http://nas/', 'webdav'),
  { scheme: 'http', host: 'nas', port: '', path: '', share: '' });
assert.deepEqual(m.parsePastedServerUrl('smb://nas:1445/Share%20A/x/y', 'smb'),
  { scheme: 'smb', host: 'nas', port: '1445', path: '/x/y', share: 'Share A' });
assert.deepEqual(m.parsePastedServerUrl('smb://nas/Share', 'smb'),
  { scheme: 'smb', host: 'nas', port: '', path: '', share: 'Share' });
assert.deepEqual(m.parsePastedServerUrl('ftp://h:21/video', 'ftp'),
  { scheme: 'ftp', host: 'h', port: '21', path: '/video', share: '' });
assert.equal(m.parsePastedServerUrl('nas.local', 'ftp'), undefined);
assert.equal(m.parsePastedServerUrl('ftp://u:p@h/x', 'ftp'), undefined);

// plaintext confirmation
const k = { scheme: 'http', host: 'a', port: '' };
assert.ok(m.plainConfirmKept(k, { ...k }));
for (const n of [{ scheme: 'https' }, { host: 'b' }, { port: '81' }]) assert.ok(!m.plainConfirmKept(k, { ...k, ...n }));
const saved = (scheme) => ({ id: 'x', name: 'n', scheme, host: 'h', path: '/', username: '', authType: 'basic' });
assert.ok(m.initialPlainConfirmed(saved('http')) && m.initialPlainConfirmed(saved('ftp')));
assert.ok(!m.initialPlainConfirmed(saved('https')) && !m.initialPlainConfirmed(saved('smb')) && !m.initialPlainConfirmed(undefined));

// protocol switch clears
const cleared = m.clearedServerForm();
assert.equal(cleared.plainConfirmed, false);
for (const [key, v] of Object.entries(cleared)) if (key !== 'plainConfirmed') assert.equal(v, '', key);
assert.ok(!('name' in cleared));

// sheet source
const sheet = read('components/home/ServerSheet.ets');
const disc = read('media/SmbDiscovery.ets');
assert.match(sheet, /from '\.\.\/\.\.\/media\/SmbDiscovery'/);
assert.match(sheet, /this\.mode === 'edit'\) \{\s*Row\(\) \{[\s\S]{0,200}this\.protocolLabel\(\)/, 'protocol is locked while editing');
for (const t of ['clearedServerForm()', 'plainConfirmKept(', 'initialPlainConfirmed(', 'parsePastedServerUrl(', 'parseServerPortInput(',
  'aboutToDisappear', '附近的设备', '未发现设备，请手动填写'])
  assert.ok(sheet.includes(t), `ServerSheet must contain ${t}`);
assert.match(sheet, /aboutToDisappear\(\): void \{[^}]*discovery\.stop\(\)/);
assert.ok(!/this\.address\b/.test(sheet), 'single address box is gone');
for (const t of ["createDiscoveryService(context, '_smb._tcp')", 'startSearchingMDNS', 'stopSearchingMDNS', "'serviceFound'", "'serviceLost'",
  'resolveLocalService', 'setTimeout', 'clearTimeout', 'DISCOVERY_MS = 15000'])
  assert.ok(disc.includes(t), `SmbDiscovery must contain ${t}`);
assert.ok(!/console\.|hilog/.test(disc), 'discovery must not log');
assert.ok(!/console\.|hilog|recordDiagnostic\([^)]*(host|device)/i.test(sheet), 'sheet must not log discovered hosts');
// inputs: @Prop-fed FormField, never a builder value parameter
assert.ok(!/@Builder\s+private field\(/.test(sheet) && !/this\.field\(/.test(sheet), 'no builder-based field');
assert.match(sheet, /struct FormField \{[\s\S]*?@Prop value: string[\s\S]*?TextInput\(\{ placeholder: this\.hint, text: this\.value \}\)/);
for (const m of sheet.matchAll(/TextInput\(\{[^}]*text: ([^}\s]+)/g)) assert.ok(m[1].startsWith('this.'), 'TextInput text must come from component state');
assert.equal((sheet.match(/FormField\(\{/g) || []).length, 7, 'every field goes through FormField');
// discovery feedback
for (const t of ["discoveryState: DiscoveryState = 'idle'", "'正在搜索…'", '重新搜索', 'LoadingProgress().width(18)'])
  assert.ok(sheet.includes(t), `ServerSheet must contain ${t}`);
// smb diagnostics
const smbSrc = read('media/SmbNetworkSource.ets');
assert.match(smbSrc, /protocol: 'smb'/);
for (const t of ['NETWORK_REQUEST', 'NETWORK_RESULT', 'NETWORK_ERROR', 'traced(1', 'traced(2']) assert.ok(smbSrc.includes(t), t);
assert.ok(!/hilog|console\./.test(smbSrc));
assert.ok(!sheet.includes('共享名') && !/this\.share/.test(sheet), 'no share field: shares are listed at the SMB root');
assert.match(sheet, /'share-not-found' \? '找不到共享'/);
console.log('verify-server-form OK');
