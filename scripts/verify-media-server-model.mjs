import assert from 'node:assert/strict';
import * as serverModel from '../entry/src/main/ets/data/ServerModel.ts';
import { decodePreferences, encodePreferences } from '../entry/src/main/ets/data/PreferencesModel.ts';
import { mergeContinueWatching } from '../entry/src/main/ets/data/UnifiedContinueModel.ts';

const {
  SAVED_SERVER_KEYS,
  defaultServerPort,
  isMediaServerProtocol,
  isValidSavedServer,
  parsePastedServerUrl,
  serverProtocolLabel
} = serverModel;

// SAVED_SERVER_KEYS includes media server metadata fields
for (const key of ['serverUserId', 'serverDeviceId', 'apiPrefix']) {
  assert.ok(SAVED_SERVER_KEYS.includes(key), `SAVED_SERVER_KEYS must include ${key}`);
}

// isMediaServerProtocol for all 5 protocols
assert.equal(isMediaServerProtocol('jellyfin'), true);
assert.equal(isMediaServerProtocol('emby'), true);
assert.equal(isMediaServerProtocol('webdav'), false);
assert.equal(isMediaServerProtocol('ftp'), false);
assert.equal(isMediaServerProtocol('smb'), false);

// defaultServerPort
assert.equal(defaultServerPort('http', 'jellyfin'), 8096);
assert.equal(defaultServerPort('https', 'jellyfin'), 443);
assert.equal(defaultServerPort('http', 'emby'), 8096);
assert.equal(defaultServerPort('https', 'emby'), 443);
assert.equal(defaultServerPort('http', 'webdav'), 80);
assert.equal(defaultServerPort('https', 'webdav'), 443);
assert.equal(defaultServerPort('ftp', 'ftp'), 21);
assert.equal(defaultServerPort('smb', 'smb'), 445);
assert.deepEqual(['http', 'https', 'ftp', 'smb'].map(defaultServerPort), [80, 443, 21, 445]);

// serverProtocolLabel
const baseServer = {
  id: 's1', name: 'Media', scheme: 'http', host: '192.168.1.10', port: 8096,
  path: '/', username: 'alice', authType: 'basic'
};
assert.equal(serverProtocolLabel({ ...baseServer, protocol: 'jellyfin' }), 'Jellyfin');
assert.equal(serverProtocolLabel({ ...baseServer, protocol: 'emby' }), 'Emby');
assert.equal(serverProtocolLabel({ ...baseServer, protocol: 'smb', scheme: 'smb' }), 'SMB');
assert.equal(serverProtocolLabel({ ...baseServer, protocol: 'ftp', scheme: 'ftp' }), 'FTP');
assert.equal(serverProtocolLabel({ ...baseServer, protocol: 'webdav' }), 'WebDAV');
assert.equal(serverProtocolLabel({ ...baseServer }), 'WebDAV');

// isValidSavedServer: valid Jellyfin & Emby records
const validJellyfin = {
  id: 'jf-1', name: 'Home Jellyfin', protocol: 'jellyfin', scheme: 'http',
  host: '192.168.1.10', port: 8096, path: '/jellyfin', username: 'alice', authType: 'basic',
  serverUserId: 'user-abc-123', serverDeviceId: 'xplayer-dev-01', apiPrefix: '/jellyfin'
};
const validEmby = {
  id: 'em-1', name: 'Home Emby', protocol: 'emby', scheme: 'https',
  host: 'emby.example.com', path: '/', username: 'bob', authType: 'basic',
  serverUserId: 'u_999', serverDeviceId: 'dev_999', apiPrefix: ''
};
const minimalJellyfin = {
  id: 'jf-2', name: 'Minimal JF', protocol: 'jellyfin', scheme: 'https',
  host: 'jf.local', path: '/', username: '', authType: 'basic'
};
assert.equal(isValidSavedServer(validJellyfin), true);
assert.equal(isValidSavedServer(validEmby), true);
assert.equal(isValidSavedServer(minimalJellyfin), true);

// isValidSavedServer: invalid Jellyfin & Emby records
const invalidCases = [
  ['share set', { ...validJellyfin, share: 'movies' }],
  ['domain set', { ...validJellyfin, domain: 'WORKGROUP' }],
  ['ftp scheme', { ...validJellyfin, scheme: 'ftp' }],
  ['smb scheme', { ...validEmby, scheme: 'smb' }],
  ['digest auth', { ...validJellyfin, authType: 'digest' }],
  ['host with @', { ...validJellyfin, host: 'u@192.168.1.10' }],
  ['host with :', { ...validJellyfin, host: '192.168.1.10:8096' }],
  ['host with /', { ...validJellyfin, host: '192.168.1.10/jf' }],
  ['host with space', { ...validJellyfin, host: '192.168.1.10 ' }],
  ['username with newline', { ...validJellyfin, username: 'alice\n' }],
  ['username with nul', { ...validJellyfin, username: 'alice\0' }],
  ['empty path', { ...validJellyfin, path: '' }],
  ['path without leading slash', { ...validJellyfin, path: 'jellyfin' }],
  ['path with space', { ...validJellyfin, path: '/jelly fin' }],
  ['path with query', { ...validJellyfin, path: '/jf?x=1' }],
  ['path with hash', { ...validJellyfin, path: '/jf#a' }],
  ['path with control char', { ...validJellyfin, path: '/jf\r\n' }],
  ['empty serverUserId', { ...validJellyfin, serverUserId: '' }],
  ['serverUserId with control char', { ...validJellyfin, serverUserId: 'u1\n' }],
  ['serverUserId with slash', { ...validJellyfin, serverUserId: 'u1/u2' }],
  ['serverUserId with query', { ...validJellyfin, serverUserId: 'u1?x' }],
  ['serverUserId with hash', { ...validJellyfin, serverUserId: 'u1#x' }],
  ['serverUserId with space', { ...validJellyfin, serverUserId: 'u 1' }],
  ['empty serverDeviceId', { ...validJellyfin, serverDeviceId: '' }],
  ['serverDeviceId with control char', { ...validJellyfin, serverDeviceId: 'dev\r\n' }],
  ['serverDeviceId with quote', { ...validJellyfin, serverDeviceId: 'dev"1' }],
  ['serverDeviceId with backslash', { ...validJellyfin, serverDeviceId: 'dev\\1' }],
  ['apiPrefix without leading slash', { ...validJellyfin, apiPrefix: 'jellyfin' }],
  ['apiPrefix with space', { ...validJellyfin, apiPrefix: '/jelly fin' }],
  ['apiPrefix with query', { ...validJellyfin, apiPrefix: '/jf?a=1' }],
  ['apiPrefix with hash', { ...validJellyfin, apiPrefix: '/jf#1' }],
  ['apiPrefix with backslash', { ...validJellyfin, apiPrefix: '/jf\\a' }],
  ['apiPrefix with control char', { ...validJellyfin, apiPrefix: '/jf\0' }]
];
for (const [label, candidate] of invalidCases) {
  assert.equal(isValidSavedServer(candidate), false, `should reject ${label}`);
}

// parsePastedServerUrl
assert.deepEqual(
  parsePastedServerUrl('http://192.168.1.10:8096/jellyfin', 'jellyfin'),
  { scheme: 'http', host: '192.168.1.10', port: '8096', path: '/jellyfin', share: '' }
);
assert.deepEqual(
  parsePastedServerUrl('https://emby.example.com/', 'emby'),
  { scheme: 'https', host: 'emby.example.com', port: '', path: '', share: '' }
);

// PreferencesModel roundtrip with Jellyfin/Emby + legacy WebDAV/FTP/SMB compatibility
const legacyWebdav = {
  id: 'w1', name: 'WebDAV', scheme: 'https', host: 'dav.local', port: 5006,
  path: '/dav', username: 'me', authType: 'digest'
};
const legacyFtp = {
  id: 'f1', name: 'FTP', protocol: 'ftp', scheme: 'ftp', host: 'ftp.local',
  path: '/media', username: '', authType: 'basic'
};
const legacySmb = {
  id: 'm1', name: 'SMB', protocol: 'smb', scheme: 'smb', host: 'smb.local',
  path: '/movies', share: 'Media', domain: 'WORKGROUP', username: 'me', authType: 'basic'
};

const prefs = {
  schemaVersion: 2,
  defaultEngine: 'avplayer',
  rememberPlaybackPosition: true,
  servers: [validJellyfin, validEmby, legacyWebdav, legacyFtp, legacySmb]
};
const encoded = encodePreferences(prefs);
assert.ok(encoded, 'encodePreferences must succeed for mixed server list');

const decoded = decodePreferences(encoded);
assert.equal(decoded.status, 'valid');
assert.equal(decoded.settings.servers.length, 5);

const decodedJf = decoded.settings.servers[0];
assert.equal(decodedJf.protocol, 'jellyfin');
assert.equal(decodedJf.serverUserId, 'user-abc-123');
assert.equal(decodedJf.serverDeviceId, 'xplayer-dev-01');
assert.equal(decodedJf.apiPrefix, '/jellyfin');

const decodedEmby = decoded.settings.servers[1];
assert.equal(decodedEmby.protocol, 'emby');
assert.equal(decodedEmby.serverUserId, 'u_999');
assert.equal(decodedEmby.serverDeviceId, 'dev_999');
assert.equal(decodedEmby.apiPrefix, '');

// Legacy servers remain intact without stray media-server fields
const decodedWebdav = decoded.settings.servers[2];
assert.equal(decodedWebdav.protocol, 'webdav');
assert.equal('serverUserId' in decodedWebdav, false);
assert.equal('serverDeviceId' in decodedWebdav, false);
assert.equal('apiPrefix' in decodedWebdav, false);

assert.equal(decoded.settings.servers[3].protocol, 'ftp');
assert.equal(decoded.settings.servers[4].protocol, 'smb');

// Never leaks password/accessToken through preferences
const withSecret = encodePreferences({
  ...prefs,
  servers: [{ ...validJellyfin, password: 'secret-password', accessToken: 'secret-token' }]
});
assert.ok(withSecret);
assert.ok(!withSecret.includes('secret-password'));
assert.ok(!withSecret.includes('secret-token'));

// Unknown keys on decode drop the malformed server entry while keeping valid ones
const droppedUnknown = decodePreferences(JSON.stringify({
  schemaVersion: 2,
  defaultEngine: 'avplayer',
  rememberPlaybackPosition: true,
  servers: [{ ...validJellyfin, accessToken: 'leaked-token' }, validEmby]
}));
assert.equal(droppedUnknown.status, 'valid');
assert.equal(droppedUnknown.settings.servers.length, 1);
assert.equal(droppedUnknown.settings.servers[0].id, 'em-1');

// UnifiedContinueModel: mergeContinueWatching with Jellyfin/Emby media server entries
const localRec = {
  mediaId: 'file:///videos/local.mp4',
  uri: 'file:///videos/local.mp4',
  title: 'Local Movie',
  positionMs: 120000,
  durationMs: 600000,
  completed: false,
  lastPlayedAtMs: 2000
};
const networkRec = {
  key: 'a'.repeat(64),
  sourceKind: 'webdav',
  serverId: 'dav-1',
  title: 'WebDAV Show',
  positionMs: 60000,
  durationMs: 600000,
  completed: false,
  updatedAt: 1500
};
const btRec = {
  infoHash: 'b'.repeat(40),
  fileIndex: 0,
  title: 'BT Video',
  positionMs: 30000,
  durationMs: 600000,
  updatedAtMs: 1000
};
const mediaServerRows = [
  {
    sourceKind: 'jellyfin',
    serverId: 'jf-1',
    itemId: 'ep-101',
    title: 'Andor S01E03',
    subtitle: 'Reckoning',
    thumbPath: '/cache/jf-101.img',
    positionMs: 240000,
    durationMs: 2400000,
    updatedAtMs: 3000,
    completed: false
  },
  // Older duplicate of same serverId + itemId should be superseded
  {
    sourceKind: 'jellyfin',
    serverId: 'jf-1',
    itemId: 'ep-101',
    title: 'Andor S01E03 (old)',
    positionMs: 60000,
    durationMs: 2400000,
    updatedAtMs: 1200,
    completed: false
  },
  {
    sourceKind: 'emby',
    serverId: 'em-1',
    itemId: 'mov-202',
    title: 'Dune',
    positionMs: 500000,
    durationMs: 9000000,
    updatedAtMs: 1800,
    completed: false
  },
  // Completed item should be filtered out
  {
    sourceKind: 'jellyfin',
    serverId: 'jf-1',
    itemId: 'done-1',
    title: 'Finished Film',
    positionMs: 500000,
    durationMs: 600000,
    updatedAtMs: 4000,
    completed: true
  },
  // Under worthRemembering (< 10s) should be filtered out
  {
    sourceKind: 'emby',
    serverId: 'em-1',
    itemId: 'short-1',
    title: 'Too Short',
    positionMs: 5000,
    durationMs: 600000,
    updatedAtMs: 5000,
    completed: false
  },
  // Invalid serverId / empty itemId should be ignored
  {
    sourceKind: 'jellyfin',
    serverId: 'bad id!',
    itemId: 'x1',
    title: 'Bad Server',
    positionMs: 120000,
    durationMs: 600000,
    updatedAtMs: 6000,
    completed: false
  },
  {
    sourceKind: 'emby',
    serverId: 'em-1',
    itemId: '   ',
    title: 'Empty Item',
    positionMs: 120000,
    durationMs: 600000,
    updatedAtMs: 6000,
    completed: false
  }
];

const mergedAll = mergeContinueWatching([localRec], [networkRec], [btRec], undefined, mediaServerRows);
assert.deepEqual(
  mergedAll.map((item) => item.id),
  ['mediaserver:jf-1:ep-101', 'file:///videos/local.mp4', 'mediaserver:em-1:mov-202', `network:${'a'.repeat(64)}`, `bt:${'b'.repeat(40)}:0`]
);
assert.equal(mergedAll[0].sourceKind, 'jellyfin');
assert.equal(mergedAll[0].serverId, 'jf-1');
assert.equal(mergedAll[0].mediaServerItemId, 'ep-101');
assert.equal(mergedAll[0].mediaServerSubtitle, 'Reckoning');
assert.equal(mergedAll[0].thumbPath, '/cache/jf-101.img');
assert.equal(mergedAll[0].title, 'Andor S01E03');
assert.equal(mergedAll[0].positionMs, 240000);
assert.equal(mergedAll[0].progress, 0.1);

assert.equal(mergedAll[2].sourceKind, 'emby');
assert.equal(mergedAll[2].serverId, 'em-1');
assert.equal(mergedAll[2].mediaServerItemId, 'mov-202');

// Duplicate where newer record is completed suppresses the older unfinished record
const mergedSuperseded = mergeContinueWatching([], [], [], undefined, [
  {
    sourceKind: 'jellyfin',
    serverId: 'jf-1',
    itemId: 'ep-9',
    title: 'Ep 9',
    positionMs: 120000,
    durationMs: 600000,
    updatedAtMs: 1000,
    completed: false
  },
  {
    sourceKind: 'jellyfin',
    serverId: 'jf-1',
    itemId: 'ep-9',
    title: 'Ep 9',
    positionMs: 600000,
    durationMs: 600000,
    updatedAtMs: 2000,
    completed: true
  }
]);
assert.equal(mergedSuperseded.length, 0);

// Limit with mediaServer parameter
const mergedLimited = mergeContinueWatching([localRec], [networkRec], [btRec], 2, mediaServerRows);
assert.deepEqual(mergedLimited.map((item) => item.id), ['mediaserver:jf-1:ep-101', 'file:///videos/local.mp4']);

// Backward compatibility: 3-arg and 4-arg calls remain unchanged
const legacy3 = mergeContinueWatching([localRec], [networkRec], [btRec]);
assert.equal(legacy3.length, 3);
const legacy4 = mergeContinueWatching([localRec], [networkRec], [btRec], 2);
assert.deepEqual(legacy4.map((item) => item.id), ['file:///videos/local.mp4', `network:${'a'.repeat(64)}`]);

console.log('verify-media-server-model OK');
