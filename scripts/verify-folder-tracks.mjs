import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { folderKey, parentFolderKey, pickTrack, choiceOf, externalSubtitlePattern, rememberChoice, decodeFolderTracks, FOLDER_TRACK_LIMIT }
  from '../entry/src/main/ets/data/FolderTrackModel.ts';
import { encodePreferences, decodePreferences, DEFAULT_PREFERENCES, withPreferences }
  from '../entry/src/main/ets/data/PreferencesModel.ts';

const T = (id, lang, label, codec, source = 'embedded') => ({
  id, kind: 'audio', displayLabel: label, language: lang ? { status: 'known', value: lang } : { status: 'unknown' },
  codec: codec ? { status: 'known', value: codec } : { status: 'unknown' }, profile: { status: 'unknown' },
  isDefault: false, isForced: false, isSelected: false, source, capability: 'available'
});
const tracks = [T('a1', 'jpn', 'Japanese', 'aac'), T('a2', 'eng', 'English 5.1', 'ac3'), T('a3', 'eng', 'Commentary', 'aac')];

// folderKey: stable hash, no plaintext, kind/root/path all matter
const k = folderKey('local', 'file://root', 'Show/S1');
assert.match(k, /^[0-9a-f]{16}$/);
assert.equal(k, folderKey('local', 'file://root', 'Show/S1'));
assert.notEqual(k, folderKey('server', 'file://root', 'Show/S1'));
assert.notEqual(k, folderKey('local', 'file://other', 'Show/S1'));
assert.notEqual(k, folderKey('local', 'file://root', 'Show/S2'));

// parent-directory key: folder open, history record and single-file pick agree
const ep1 = 'file://docs/storage/Users/Videos/Show%20S1/Ep%2001.mkv';
const ep1History = 'file://docs/storage/Users/Videos/Show S1/Ep 01.mkv';
const ep2 = 'file://docs/storage/Users/Videos/Show%20S1/Ep%2002.mkv';
assert.ok(parentFolderKey(ep1));
assert.equal(parentFolderKey(ep1), parentFolderKey(ep1History));
assert.equal(parentFolderKey(ep1), parentFolderKey(ep2));
assert.equal(parentFolderKey(ep1), parentFolderKey('file://docs/storage/Users/Videos//Show%20S1/Ep 03.mkv'));
assert.equal(parentFolderKey('content://docs/tree/primary%3AVideos%2FShow/Ep1.mkv'), parentFolderKey('content://docs/tree/primary:Videos/Show/Ep2.mkv'));
assert.notEqual(parentFolderKey(ep1), parentFolderKey('file://docs/storage/Users/Videos/Show%20S2/Ep%2001.mkv'));
assert.equal(parentFolderKey('noslash'), undefined);

// priority 1: per-video wins over folder and global
assert.equal(pickTrack(tracks, 'a3', { lang: 'jpn', title: 'Japanese' }, 'a2'), 'a3');
// per-video id no longer present -> falls through to folder
assert.equal(pickTrack(tracks, 'gone', { lang: 'jpn', title: 'Japanese' }, 'a2'), 'a1');
// priority 2a: lang + title
assert.equal(pickTrack(tracks, undefined, { lang: 'eng', title: 'Commentary' }, 'a1'), 'a3');
// priority 2b: lang only (title changed between episodes), codec breaks ties
assert.equal(pickTrack(tracks, undefined, { lang: 'eng', title: 'Renamed', codec: 'aac' }, 'a1'), 'a3');
assert.equal(pickTrack(tracks, undefined, { lang: 'eng', title: 'Renamed' }, 'a1'), 'a2');
assert.equal(pickTrack(tracks, undefined, { lang: 'JPN' }, undefined), 'a1');
// no folder match -> global pick, never a wrong track
assert.equal(pickTrack(tracks, undefined, { lang: 'fre', title: 'Francais' }, 'a2'), 'a2');
assert.equal(pickTrack(tracks, undefined, { title: 'Nope' }, 'a2'), 'a2');
// nothing at all -> undefined (media default)
assert.equal(pickTrack(tracks, undefined, { lang: 'fre' }, undefined), undefined);
assert.equal(pickTrack(tracks, undefined, undefined, undefined), undefined);
assert.equal(pickTrack([], undefined, { lang: 'eng' }, undefined), undefined);
// subtitles off
assert.equal(pickTrack(tracks, null, { lang: 'eng' }, 'a2'), null);
assert.equal(pickTrack(tracks, undefined, null, 'a2'), null);
// title without language only matches when both lack a language
const noLang = [T('n1', undefined, 'Track X')];
assert.equal(pickTrack(noLang, undefined, { title: 'Track X' }, undefined), 'n1');
assert.equal(pickTrack(tracks, undefined, { title: 'Japanese' }, undefined), undefined);

// external subtitle: suffix pattern only
assert.equal(externalSubtitlePattern('Show 01.mkv', 'Show 01.chs.ass'), '.chs.ass');
assert.equal(externalSubtitlePattern('Show 01.mkv', 'Other.chs.ass'), undefined);
assert.equal(externalSubtitlePattern('Show 01.mkv', 'Show 011.ass'), undefined);
const ext = [T('e1', undefined, 'Show 02.CHS.ass', undefined, 'external'), T('e2', undefined, 'Show 02.cht.ass', undefined, 'external')];
const ec = choiceOf(T('x', undefined, 'Show 01.chs.ass', undefined, 'external'), 'Show 01.mkv');
assert.deepEqual(ec, { externalPattern: '.chs.ass' });
assert.equal(pickTrack(ext, undefined, ec, undefined), 'e1');
assert.equal(pickTrack(ext, undefined, { externalPattern: '.eng.srt' }, 'e2'), 'e2');

// storage: read-modify-write, bounded, tolerant decode, no plaintext keys
let list = rememberChoice(undefined, 'k1', 'audio', { lang: 'jpn', title: 'Japanese', codec: 'aac' });
list = rememberChoice(list, 'k1', 'subtitle', null);
assert.deepEqual(list.length, 1);
assert.equal(list[0].audio.lang, 'jpn');
assert.equal(list[0].subtitle, null);
list = rememberChoice(list, 'k2', 'audio', { lang: 'eng' });
list = rememberChoice(list, 'k1', 'audio', { lang: 'eng' });
assert.deepEqual(list.map((e) => e.key), ['k2', 'k1']);
let many = [];
for (let i = 0; i < FOLDER_TRACK_LIMIT + 5; i++) many = rememberChoice(many, `k${i}`, 'audio', { lang: 'eng' });
assert.equal(many.length, FOLDER_TRACK_LIMIT);
assert.equal(many[0].key, 'k5');

const prefs = withPreferences(DEFAULT_PREFERENCES, { folderTracks: list });
const round = decodePreferences(encodePreferences(prefs));
assert.equal(round.status, 'valid');
assert.deepEqual(round.settings.folderTracks.map((e) => e.key), ['k2', 'k1']);
assert.equal(round.settings.folderTracks[1].subtitle, null);
// unrelated patch keeps the list; absent field stays absent
assert.equal(withPreferences(prefs, { defaultSpeed: 1.5 }).folderTracks.length, 2);
assert.equal(decodePreferences(encodePreferences(DEFAULT_PREFERENCES)).settings.folderTracks, undefined);
assert.deepEqual(decodeFolderTracks([{ key: 'ok', audio: { lang: 'x' } }, { key: '', audio: {} }, { key: 'bad', audio: { path: '/x' } }, 5]).map((e) => e.key), ['ok']);

// wiring
const page = readFileSync(new URL('../entry/src/main/ets/pages/PlayerPage.ets', import.meta.url), 'utf8');
const home = readFileSync(new URL('../entry/src/main/ets/pages/HomePage.ets', import.meta.url), 'utf8');
const homePlayback = readFileSync(new URL('../entry/src/main/ets/components/home/HomePlayback.ets', import.meta.url), 'utf8');
const saver = readFileSync(new URL('../entry/src/main/ets/data/FolderTracks.ets', import.meta.url), 'utf8');
const store = readFileSync(new URL('../entry/src/main/ets/data/Preferences.ets', import.meta.url), 'utf8');
assert.match(page, /pickTrack\(tracks\.audio, saved\?\.audioTrackId, folder\?\.audio/);
assert.match(page, /pickTrack\(tracks\.subtitles, subtitle, folder\?\.subtitle/);
assert.match(page, /rememberFolderChoice\(patch\)/);
assert.match(home, /await pushNetworkPlaylist\(/);
assert.equal((homePlayback.match(/route\.folderKey = folderKey\(location\.kind, location\.rootId, location\.path\)/g) ?? []).length, 1); // shared network path
assert.match(store, /requireAvailable && decoded\.status !== 'valid'\) return undefined/);
assert.match(saver, /store\.update\([^\n]+withPreferences\(current,/);
assert.match(page, /WebDavPlaybackLeaseRegistry\.progressIdentity\(route\.media\.uri\)[\s\S]*?route\.folderKey \?\?[\s\S]*?parentFolderKey/);
console.log('folder-track checks passed');
