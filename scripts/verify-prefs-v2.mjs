import assert from 'node:assert/strict';
import { DEFAULT_BT_LISTEN_PORT, decodePreferences, encodePreferences, normalizeBtListenPort, withPreferences } from '../entry/src/main/ets/data/PreferencesModel.ts';
import { readFileSync } from 'node:fs';
import * as serverModel from '../entry/src/main/ets/data/ServerModel.ts';
const { credentialAlias, isValidSavedServer } = serverModel;

// v1_upgrade_keeps_folders
const v1 = decodePreferences('{"schemaVersion":1,"defaultEngine":"mpv","rememberPlaybackPosition":false,"homeLayout":"grid","sortField":"name","sortAscending":true,"localFolders":[{"uri":"file://docs/storage/Users/currentUser/Movies","title":"Movies","status":"ready"}]}');
assert.equal(v1.status, 'valid');
assert.equal(v1.settings.interpolationMode, 'off');
const legacy = { schemaVersion: 2, defaultEngine: 'mpv', rememberPlaybackPosition: true };
for (const [fields, mode] of [
  [{ interpolationEnabled: true }, 'on'],
  [{ interpolationMode: 'x2' }, 'on'],
  [{ interpolationMode: 'x4' }, 'on'],
  [{ interpolationMode: 'unlimited' }, 'on'],
  [{ interpolationMode: 'on' }, 'on'],
  [{ interpolationEnabled: false }, 'off'],
  [{ interpolationEnabled: true, interpolationMode: 'off' }, 'off'],
  [{ interpolationMode: 'invalid' }, 'off']
]) {
  const decoded = decodePreferences(JSON.stringify({ ...legacy, ...fields }));
  assert.equal(decoded.status, 'valid');
  assert.equal(decoded.settings.interpolationMode, mode);
  assert.ok(!encodePreferences(decoded.settings).includes('interpolationEnabled'));
}
assert.equal(v1.settings.schemaVersion, 2);
assert.equal(v1.settings.defaultEngine, 'mpv');
assert.equal(v1.settings.rememberPlaybackPosition, false);
assert.equal(v1.settings.homeLayout, 'grid');
assert.deepEqual(v1.settings.localFolders,
  [{ uri: 'file://docs/storage/Users/currentUser/Movies', title: 'Movies', status: 'ready' }]);
assert.equal(v1.settings.gesturesEnabled, true);
assert.equal(v1.settings.seekStepSeconds, 10);
assert.equal(v1.settings.autoPlayNext, false);
assert.equal(v1.settings.defaultSpeed, 1);
assert.equal(v1.settings.subtitleScalePercent, 100);
assert.equal(v1.settings.subtitleDelayMs, 0);
// an upgraded record re-encodes as schema 2 and keeps the folders
const reenc = JSON.parse(encodePreferences(v1.settings));
assert.equal(reenc.schemaVersion, 2);
assert.equal(reenc.localFolders.length, 1);

// v2_roundtrip
const server = { id: 's1', name: 'NAS', scheme: 'https', host: 'nas.local', port: 5006, path: '/dav', username: 'me', authType: 'digest' };
const v2 = {
  schemaVersion: 2, defaultEngine: 'avplayer', rememberPlaybackPosition: true,
  lastBrowse: { kind: 'local', rootId: 'file://docs/x', path: 'S1' }, servers: [server],
  autoPlayNext: true, defaultSpeed: 1.25, seekStepSeconds: 30, subtitleScalePercent: 150,
  subtitleDelayMs: -500, gesturesEnabled: false
};
const encoded = encodePreferences(v2);
assert.ok(encoded);
assert.equal(JSON.parse(encoded).schemaVersion, 2);
const back = decodePreferences(encoded);
assert.equal(back.status, 'valid');
assert.deepEqual(back.settings.lastBrowse, v2.lastBrowse);
assert.deepEqual(JSON.parse(JSON.stringify(back.settings.servers)), [{ ...server, protocol: 'webdav' }]);
for (const k of ['autoPlayNext', 'defaultSpeed', 'seekStepSeconds', 'subtitleScalePercent', 'subtitleDelayMs', 'gesturesEnabled']) {
  assert.equal(back.settings[k], v2[k], k);
}

// out_of_range_falls_back (folders survive)
const base = { schemaVersion: 2, defaultEngine: 'avplayer', rememberPlaybackPosition: true,
  localFolders: [{ uri: 'file://f', title: 'F', status: 'ready' }] };
const fallbacks = [[{ defaultSpeed: 3 }, 'defaultSpeed', 1], [{ seekStepSeconds: 7 }, 'seekStepSeconds', 10],
  [{ subtitleScalePercent: 300 }, 'subtitleScalePercent', 100], [{ subtitleDelayMs: 60001 }, 'subtitleDelayMs', 0],
  [{ subtitleScalePercent: 99.5 }, 'subtitleScalePercent', 100], [{ gesturesEnabled: 'yes' }, 'gesturesEnabled', true]];
for (const [bad, key, def] of fallbacks) {
  const r = decodePreferences(JSON.stringify({ ...base, ...bad }));
  assert.equal(r.status, 'valid', JSON.stringify(bad));
  assert.equal(r.settings[key], def, key);
  assert.equal(r.settings.localFolders.length, 1);
}
for (const bad of [{ kind: 'ftp', rootId: 'a', path: '' }, { kind: 'local', rootId: '', path: '' }]) {
  const r = decodePreferences(JSON.stringify({ ...base, lastBrowse: bad }));
  assert.equal(r.status, 'valid');
  assert.equal(r.settings.lastBrowse, undefined);
}
// encode stays strict
assert.equal(encodePreferences({ ...base, defaultSpeed: 3 }), undefined);

// bad_server_dropped_folders_kept
const mixed = decodePreferences(JSON.stringify({ ...base,
  localFolders: [{ uri: 'file://ok', title: 'Ok', status: 'ready' }, { uri: '', title: 'bad' }, 'junk'],
  servers: [{ ...server, id: 'bad', password: 'secret-pw' }, server, { ...server, id: 'x', port: 70000 }] }));
assert.equal(mixed.status, 'valid');
assert.equal(mixed.settings.localFolders.length, 1);
assert.deepEqual(JSON.parse(JSON.stringify(mixed.settings.servers)), [{ ...server, protocol: 'webdav' }]);
assert.ok(!JSON.stringify(mixed.settings).includes('secret-pw'));

// Network protocols survive storage with only their own fields and no password.
const ftp = { id: 'f1', name: 'FTP', protocol: 'ftp', scheme: 'ftp', host: 'nas.local', path: '/home', username: '', authType: 'basic' };
const smb = { id: 'm1', name: 'SMB', protocol: 'smb', scheme: 'smb', host: 'nas.local', port: 1445, path: '/example%20folder',
  share: 'Shared Videos', domain: 'WORKGROUP', username: 'me', authType: 'basic' };
const smbRoot = { ...smb, id: 'm2', path: '/', share: undefined, domain: undefined };
assert.deepEqual(serverModel.parseRemoteServerAddress('ftp', 'ftp://nas.local/home'),
  { scheme: 'ftp', host: 'nas.local', port: undefined, path: '/home', share: undefined });
assert.deepEqual(serverModel.parseRemoteServerAddress('smb', 'smb://nas.local:1445/Shared%20Videos/example%20folder'),
  { scheme: 'smb', host: 'nas.local', port: 1445, path: '/example%20folder', share: 'Shared Videos' });
assert.deepEqual(serverModel.parseRemoteServerAddress('smb', 'smb://nas.local'),
  { scheme: 'smb', host: 'nas.local', port: undefined, path: '/', share: undefined });
for (const address of ['smb://nas.local/home', 'ftp://me:secret@nas.local/home', 'ftp://nas.local:0/home',
  'ftp://nas.local/%2e%2e/home', 'ftp://nas.local/%0D%0A', 'ftp://nas.local/home?secret']) {
  assert.equal(serverModel.parseRemoteServerAddress('ftp', address), undefined, address);
}
const networkEncoded = encodePreferences({ ...base, servers: [ftp, { ...smb, password: 'secret-pw' }, smbRoot] });
assert.deepEqual(JSON.parse(networkEncoded).servers, JSON.parse(JSON.stringify([ftp, smb, smbRoot])));
assert.deepEqual(JSON.parse(JSON.stringify(decodePreferences(networkEncoded).settings.servers)), JSON.parse(networkEncoded).servers);
for (const invalid of [{ ...ftp, scheme: 'https' }, { ...ftp, protocol: undefined }, { ...ftp, protocol: 'http' },
  { ...ftp, share: 'private' }, { ...ftp, path: '/%0d%0a' }, { ...ftp, path: '/%2e%2e/media' },
  { ...ftp, username: 'bad\r\nuser' }, { ...smb, share: 'sub/share' }, { ...smb, share: undefined }]) {
  assert.equal(isValidSavedServer(invalid), false);
  const restored = decodePreferences(JSON.stringify({ ...base, servers: [invalid, smb] }));
  assert.deepEqual(JSON.parse(JSON.stringify(restored.settings.servers)), [smb]);
}

// unknown_top_level_key_ignored
const extra = decodePreferences(JSON.stringify({ ...base, extra: 1 }));
assert.equal(extra.status, 'valid');
assert.equal(extra.settings.extra, undefined);
assert.equal(extra.settings.localFolders.length, 1);

// garbage_is_invalid
for (const g of ['{not json', '[]', '5', 'null', JSON.stringify({ ...base, schemaVersion: 3 }),
  JSON.stringify({ ...base, defaultEngine: 'x' })]) {
  assert.equal(decodePreferences(g).status, 'invalid', g);
}

// host_with_userinfo_rejected
assert.equal(isValidSavedServer({ ...server, host: 'user:pw@nas' }), false);
for (const h of ['a b', 'nas/x', 'nas:80']) assert.equal(isValidSavedServer({ ...server, host: h }), false, h);
assert.equal(isValidSavedServer(server), true);

// store backs up unreadable settings before anything can overwrite them
assert.match(readFileSync(new URL('../entry/src/main/ets/data/Preferences.ets', import.meta.url), 'utf8'),
  /decoded\.status === 'invalid'[\s\S]*store\.put\(BACKUP_KEY/);

// never_encodes_password
const withPw = encodePreferences({ ...base, servers: [{ ...server, password: 'secret-pw' }] });
assert.ok(withPw === undefined || !withPw.includes('password'));
assert.ok(withPw === undefined || !withPw.includes('secret-pw'));

assert.equal(credentialAlias('s1'), 'xplayer.server.s1');
process.stdout.write('Preferences schema 2 migration, round trip, range and secret checks passed.\n');

// withPreferences keeps every field; add every new AppPreferences field here (and to withPreferences).
{
  const full = {
    schemaVersion: 2, defaultEngine: 'avplayer', decodeMode: 'hw',
    mpvGpuBackend: 'vulkan',
    anime4kPreset: 'fast', interpolationMode: 'on',
    debandMode: 'low', sdrToHdrMode: 'medium', toneMappingMode: 'bt.2390', deinterlaceMode: 'yes',
    enhanceSessionOnly: false, showStatsOverlay: true,
    volumeBoostPercent: 150, nightMode: true,
    audioEffectPreset: 'cinema', audioChannelMode: 'stereo', audioPitchCorrection: false,
    screenshotIncludeSubtitles: true,
    rememberPlaybackPosition: true,
    homeLayout: 'grid', sortField: 'recent', sortAscending: false,
    localFolders: [{ uri: 'file://docs/x', title: 'X', status: 'ready' }],
    lastBrowse: { kind: 'server', rootId: 's1', path: '/a' }, servers: [server],
    folderTracks: [{ key: 'k1', audio: { lang: 'jpn' } }],
    introOutros: [{ key: 'k1', introEndMs: 90000, outroMs: 60000 }],
    autoPlayNext: true, backgroundPlayback: true, posterWallEnabled: true, posterLanguage: 'en-US',
    posterDetailBackdrop: 'poster',
    tmdbApiBaseUrl: 'https://api.tmdb.org', tmdbImageBaseUrl: 'https://img.example.com',
    mikanBaseUrl: 'https://mikan.example.com', dmhyBaseUrl: 'https://dmhy.example.com',
    btTrackerListUrl: 'https://trackers.example.com/best.txt?v=1', btDefaultDownloadDirUri: 'file://docs/Download', btStreamCacheLimitMb: 1024,
    btMaxConcurrentDownloads: 3, btUploadLimitKbps: 0, btDownloadLimitKbps: 10240,
    btEnableDht: false, btEnableLsd: false, btUseSystemProxy: true, btListenPort: 60000, btPrebufferMb: 4,
    defaultSpeed: 1.5, seekStepSeconds: 15, subtitleScalePercent: 120,
    subtitleDelayMs: 100, subtitleFontSize: 56, subtitleBold: true, subtitleAssOverride: true, subtitleColor: '#FFE066',
    subtitleBorderSize: 3, subtitleBorderColor: '#1E293B', subtitleShadowOffset: 2,
    subtitleFontName: 'CustomFont', subtitleCustomFontFile: 'CustomFont.ttf',
    gesturesEnabled: false,
    immersiveMaterialEnabled: false, immersiveMaterialLevel: 'exquisite',
    autoCheckUpdate: false, ignoredUpdateTag: 'v1.2.0',
    audioLanguagePriority: ['ja'], subtitleLanguagePriority: ['zh-hant', 'default', 'off'],
    longPressSpeed: 3, networkBufferMb: 32, autoLoadSubtitles: false, subtitleCodepage: 'gb18030'
  };
  assert.deepEqual(withPreferences(full, {}), full);
  assert.deepEqual(Object.keys(withPreferences(full, {})).sort(), Object.keys(full).sort());
  assert.deepEqual(withPreferences(full, { defaultEngine: 'mpv' }), { ...full, defaultEngine: 'mpv' });
  assert.deepEqual(withPreferences(full, { decodeMode: 'sw' }), { ...full, decodeMode: 'sw' });
  assert.deepEqual(withPreferences(full, { subtitleFontSize: 64, subtitleBold: false, subtitleColor: '#7DD3FC' }),
    { ...full, subtitleFontSize: 64, subtitleBold: false, subtitleColor: '#7DD3FC' });
  assert.deepEqual(withPreferences(full, { rememberPlaybackPosition: false }), { ...full, rememberPlaybackPosition: false });
  assert.deepEqual(withPreferences(full, { immersiveMaterialEnabled: true }), { ...full, immersiveMaterialEnabled: true });
  assert.deepEqual(withPreferences(full, { immersiveMaterialLevel: 'gentle' }), { ...full, immersiveMaterialLevel: 'gentle' });
  const migrated = { ...full, servers: [{ ...server, protocol: 'webdav', share: undefined, domain: undefined }] };
  assert.deepEqual(decodePreferences(encodePreferences(full)).settings, migrated);
  assert.deepEqual(withPreferences(full, { audioLanguagePriority: ['en', 'ja'] }), { ...full, audioLanguagePriority: ['en', 'ja'] });
  assert.deepEqual(withPreferences(full, { subtitleLanguagePriority: ['off'] }), { ...full, subtitleLanguagePriority: ['off'] });
  for (const key of ['audioLanguagePriority', 'subtitleLanguagePriority']) {
    assert.deepEqual(v1.settings[key], []);
    assert.equal(encodePreferences({ ...full, [key]: ['invalid'] }), undefined);
    const repaired = decodePreferences(JSON.stringify({ ...full, [key]: ['invalid'] }));
    assert.equal(repaired.status, 'valid');
    assert.deepEqual(repaired.settings, { ...migrated, [key]: ['default'] });
  }
  assert.deepEqual(withPreferences(full, { longPressSpeed: 1.5 }), { ...full, longPressSpeed: 1.5 });
  assert.deepEqual(withPreferences(full, { autoLoadSubtitles: true }), { ...full, autoLoadSubtitles: true });
  // false must survive a patch that does not mention it
  assert.equal(withPreferences(full, { defaultEngine: 'mpv' }).autoLoadSubtitles, false);
  assert.equal(withPreferences(full, { subtitleAssOverride: false }).subtitleAssOverride, false);
  assert.equal(withPreferences(full, { defaultEngine: 'mpv' }).subtitleAssOverride, true);
  assert.equal(decodePreferences(JSON.stringify({ ...full, subtitleAssOverride: 'yes' })).settings.subtitleAssOverride, false);
  assert.equal(v1.settings.subtitleAssOverride, false);
  assert.equal(encodePreferences({ ...full, longPressSpeed: 2.5 }), undefined);
  assert.equal(decodePreferences(JSON.stringify({ ...full, longPressSpeed: 2.5 })).settings.longPressSpeed, 2);
  assert.equal(decodePreferences(JSON.stringify({ ...full, autoLoadSubtitles: 'x' })).settings.autoLoadSubtitles, true);
  assert.equal(v1.settings.longPressSpeed, 2);
  assert.equal(v1.settings.networkBufferMb, 16);
  assert.equal(v1.settings.autoLoadSubtitles, true);
  assert.deepEqual(withPreferences(full, { networkBufferMb: 0 }), { ...full, networkBufferMb: 0 });
  assert.equal(withPreferences({ ...full, networkBufferMb: 0 }, { defaultEngine: 'mpv' }).networkBufferMb, 0);
  assert.equal(encodePreferences({ ...full, networkBufferMb: 24 }), undefined);
  assert.equal(decodePreferences(JSON.stringify({ ...full, networkBufferMb: 24 })).settings.networkBufferMb, 16);
  // btListenPort defaults, valid values (0, 1024..65535), and invalid fallbacks
  assert.equal(DEFAULT_BT_LISTEN_PORT, 51413);
  assert.equal(v1.settings.btListenPort, 51413);
  assert.equal(normalizeBtListenPort(0), 0);
  assert.equal(normalizeBtListenPort(51413), 51413);
  assert.equal(normalizeBtListenPort(60000), 60000);
  assert.equal(normalizeBtListenPort(1024), 1024);
  assert.equal(normalizeBtListenPort(65535), 65535);
  for (const badPort of [80, 1023, 70000, -1, 51413.5, '51413', null, undefined]) {
    assert.equal(normalizeBtListenPort(badPort), 51413, String(badPort));
  }
  assert.deepEqual(withPreferences(full, { btListenPort: 0 }), { ...full, btListenPort: 0 });
  assert.equal(withPreferences({ ...full, btListenPort: 0 }, { defaultEngine: 'mpv' }).btListenPort, 0);
  assert.equal(decodePreferences(encodePreferences({ ...full, btListenPort: 0 })).settings.btListenPort, 0);
  assert.equal(decodePreferences(encodePreferences({ ...full, btListenPort: 51413 })).settings.btListenPort, 51413);
  assert.equal(decodePreferences(encodePreferences({ ...full, btListenPort: 60000 })).settings.btListenPort, 60000);
  for (const badPort of [80, 70000, -1]) {
    assert.equal(encodePreferences({ ...full, btListenPort: badPort }), undefined, String(badPort));
    assert.equal(decodePreferences(JSON.stringify({ ...full, btListenPort: badPort })).settings.btListenPort, 51413, String(badPort));
  }
  console.log('verify-prefs-v2 withPreferences OK');
}
