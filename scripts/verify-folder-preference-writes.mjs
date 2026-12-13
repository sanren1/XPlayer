import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';
import { DEFAULT_PREFERENCES, decodePreferences, encodePreferences, withPreferences } from '../entry/src/main/ets/data/PreferencesModel.ts';
import { rememberChoice } from '../entry/src/main/ets/data/FolderTrackModel.ts';
import { introOutroValue, updateIntroOutro } from '../entry/src/main/ets/data/IntroOutroModel.ts';

const read = (path) => readFileSync(new URL(`../entry/src/main/ets/${path}`, import.meta.url), 'utf8');
const load = (path, symbol, bindings) => runInNewContext(stripTypeScriptTypes(read(path)
  .replace(/^import\s[^;]+;$/gm, '').replace(/^export (class|async function) /gm, '$1 ') + `\n${symbol};`), bindings);

const homeSnapshot = withPreferences(DEFAULT_PREFERENCES, {
  lastBrowse: { kind: 'server', rootId: 'test', path: '/' },
  localFolders: [{ uri: 'file://docs/storage/Users/currentUser/Movies', title: 'Movies', status: 'ready' }],
  servers: [{ id: 'test', name: 'FTP', protocol: 'ftp', scheme: 'ftp', host: 'nas.local', path: '/', username: '', authType: 'basic' }]
});
let raw = encodePreferences(homeSnapshot);
let backup;
const disk = {
  async get() { return raw; },
  async put(key, value) { if (key === 'settings') raw = value; else backup = value; },
  async flush() {}
};
const PreferencesStore = load('data/Preferences.ets', 'PreferencesStore', {
  preferences: { getPreferences: async () => disk }, encodePreferences, decodePreferences, withPreferences
});
const saveIntroOutro = load('data/IntroOutros.ets', 'saveIntroOutro', {
  PreferencesStore, withPreferences, introOutroValue, updateIntroOutro
});
const saveFolderChoice = load('data/FolderTracks.ets', 'saveFolderChoice', { PreferencesStore, withPreferences, rememberChoice });
const context = {};
const key = 'one-folder';
const store = new PreferencesStore(context);
raw = '';
assert.ok(await store.clearFolderMemory(), 'a fresh install can clear folder memory');
assert.equal(raw, '', 'a fresh install should stay unwritten after clearing');
raw = encodePreferences(homeSnapshot);
const beforeEmptyClear = raw;
assert.ok(await store.clearFolderMemory(), 'already-empty saved settings can clear folder memory');
assert.equal(raw, beforeEmptyClear, 'an empty clear does not rewrite other settings');
await Promise.all([
  saveIntroOutro(context, key, 'intro', false, 6000, 24000),
  saveIntroOutro(context, key, 'outro', false, 21000, 24000),
  saveFolderChoice(context, key, 'audio', { lang: 'en' })
]);
const saved = decodePreferences(raw).settings;
assert.deepEqual(saved.introOutros, [{ key, introEndMs: 6000, outroMs: 3000 }], 'overlapping intro/outro writes preserve both values');
assert.equal(saved.folderTracks[0].audio.lang, 'en', 'an overlapping track choice survives');
await store.save(withPreferences(homeSnapshot, { defaultEngine: 'mpv' }));
assert.deepEqual(decodePreferences(raw).settings.introOutros, saved.introOutros, 'an older page snapshot cannot erase the saved intro');
assert.deepEqual(decodePreferences(raw).settings.folderTracks, saved.folderTracks, 'an older page snapshot cannot erase the track choice');
assert.equal(decodePreferences(raw).settings.defaultEngine, 'mpv');
await Promise.all([
  saveFolderChoice(context, key, 'audio', { lang: 'jpn' }),
  store.clearFolderMemory()
]);
const cleared = decodePreferences(raw).settings;
assert.deepEqual(cleared.folderTracks, [], 'clear observes earlier queued writes');
assert.deepEqual(cleared.introOutros, []);
assert.deepEqual(cleared.lastBrowse, homeSnapshot.lastBrowse);
assert.deepEqual(cleared.localFolders, saved.localFolders);
assert.deepEqual(cleared.servers, saved.servers);
assert.equal(cleared.defaultEngine, 'mpv');
raw = '{broken';
assert.equal(await store.clearFolderMemory(), undefined, 'unreadable preferences cannot be cleared');
assert.equal(raw, '{broken', 'clear does not overwrite unreadable preferences');
assert.equal(await saveIntroOutro(context, key, 'intro', false, 6000, 24000), undefined);
assert.equal(raw, '{broken', 'a folder edit does not replace unreadable settings with defaults');
assert.equal(backup, raw);
assert.match(read('pages/HomePage.ets'), /prefsStore\.update\(/, 'navigating a folder persists the requested patch');
assert.match(read('components/player/PlayerAnchorMenus.ets'), /private introOutroRow\(/, 'the menu builder reads its reactive prop directly');
console.log('Concurrent folder preference writes and stale page snapshots preserve the saved values.');
