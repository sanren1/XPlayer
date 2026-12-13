import { readSettingsSource } from './settings-source.mjs';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { decodePreferences, encodePreferences, withPreferences, DEFAULT_PREFERENCES,
  POSTER_DETAIL_BACKDROPS } from '../entry/src/main/ets/data/PreferencesModel.ts';

const rd = (p) => readFileSync(new URL('../entry/src/main/ets/' + p, import.meta.url), 'utf8');

// defaults and roundtrip
assert.deepEqual(POSTER_DETAIL_BACKDROPS, ['still', 'poster']);
assert.equal(DEFAULT_PREFERENCES.posterWallEnabled, false);
assert.equal(DEFAULT_PREFERENCES.posterLanguage, 'zh-CN');
assert.equal(DEFAULT_PREFERENCES.posterDetailBackdrop, 'still');
assert.equal(DEFAULT_PREFERENCES.tmdbApiBaseUrl, 'https://api.themoviedb.org');
assert.equal(DEFAULT_PREFERENCES.tmdbImageBaseUrl, 'https://image.tmdb.org');
const base = { schemaVersion: 2, defaultEngine: 'mpv', rememberPlaybackPosition: true };
const old = decodePreferences(JSON.stringify(base));
assert.equal(old.settings.posterWallEnabled, false);
assert.equal(old.settings.posterLanguage, 'zh-CN');
assert.equal(old.settings.posterDetailBackdrop, 'still');
assert.equal(old.settings.tmdbApiBaseUrl, 'https://api.themoviedb.org');
assert.equal(old.settings.tmdbImageBaseUrl, 'https://image.tmdb.org');
const on = decodePreferences(JSON.stringify({
  ...base,
  posterWallEnabled: true,
  posterLanguage: 'en-US',
  posterDetailBackdrop: 'poster',
  tmdbApiBaseUrl: 'https://api.tmdb.org/',
  tmdbImageBaseUrl: 'https://img.example.com:8443/custom'
}));
assert.equal(on.settings.posterWallEnabled, true);
assert.equal(on.settings.posterLanguage, 'en-US');
assert.equal(on.settings.posterDetailBackdrop, 'poster');
assert.equal(on.settings.tmdbApiBaseUrl, 'https://api.tmdb.org');
assert.equal(on.settings.tmdbImageBaseUrl, 'https://img.example.com:8443');
const badUrls = decodePreferences(JSON.stringify({
  ...base,
  posterWallEnabled: 'yes',
  posterLanguage: 'fr',
  posterDetailBackdrop: 'invalid',
  tmdbApiBaseUrl: 'http://api.tmdb.org',
  tmdbImageBaseUrl: 'not-a-url'
}));
assert.equal(badUrls.settings.posterLanguage, 'zh-CN');
assert.equal(badUrls.settings.posterDetailBackdrop, 'still');
assert.equal(badUrls.settings.tmdbApiBaseUrl, 'https://api.themoviedb.org');
assert.equal(badUrls.settings.tmdbImageBaseUrl, 'https://image.tmdb.org');
assert.equal(encodePreferences({ ...base, posterDetailBackdrop: 'invalid' }), undefined);
assert.equal(encodePreferences({ ...base, tmdbApiBaseUrl: 'http://api.tmdb.org' }), undefined);
assert.equal(encodePreferences({ ...base, tmdbImageBaseUrl: 'bad' }), undefined);
assert.equal(decodePreferences(encodePreferences(on.settings)).settings.posterLanguage, 'en-US');
assert.equal(decodePreferences(encodePreferences(on.settings)).settings.posterDetailBackdrop, 'poster');
assert.equal(decodePreferences(encodePreferences(on.settings)).settings.posterWallEnabled, true);
assert.equal(decodePreferences(encodePreferences(on.settings)).settings.tmdbApiBaseUrl, 'https://api.tmdb.org');
assert.equal(decodePreferences(encodePreferences(on.settings)).settings.tmdbImageBaseUrl, 'https://img.example.com:8443');
const patched = withPreferences(old.settings, {
  posterWallEnabled: true,
  posterLanguage: 'en-US',
  posterDetailBackdrop: 'poster',
  tmdbApiBaseUrl: 'https://api.tmdb.org',
  tmdbImageBaseUrl: 'https://img.example.com'
});
assert.equal(patched.posterWallEnabled, true);
assert.equal(patched.posterLanguage, 'en-US');
assert.equal(patched.posterDetailBackdrop, 'poster');
assert.equal(patched.tmdbApiBaseUrl, 'https://api.tmdb.org');
assert.equal(patched.tmdbImageBaseUrl, 'https://img.example.com');
assert.equal(withPreferences(patched, { backgroundPlayback: true }).posterLanguage, 'en-US');
assert.equal(withPreferences(patched, { backgroundPlayback: true }).posterDetailBackdrop, 'poster');
assert.equal(withPreferences(patched, { backgroundPlayback: true }).posterWallEnabled, true);
assert.equal(withPreferences(patched, { backgroundPlayback: true }).tmdbApiBaseUrl, 'https://api.tmdb.org');
assert.equal(withPreferences(patched, { backgroundPlayback: true }).tmdbImageBaseUrl, 'https://img.example.com');

// the key never touches preferences
const model = rd('data/PreferencesModel.ts');
assert.ok(!/api[_-]?key|tmdbKey|bearer/i.test(model));
assert.ok(!/api[_-]?key|tmdbKey|bearer/i.test(encodePreferences(on.settings)));

// key lives in the vault under one fixed id that cannot collide with srv-<time> server ids
const keyFile = rd('data/TmdbKey.ets');
assert.ok(keyFile.includes("'tmdb-api-key'"));
assert.ok(keyFile.includes('CredentialVault'));
assert.match(keyFile, /export async function loadTmdbKey/);
assert.ok(!rd('components/home/ServerSheet.ets').includes('tmdb-api-key'));

// settings page: vault helpers only, secret field, authOf check, no network, cache cleared
const panel = readSettingsSource();
const dialog = rd('components/settings/TmdbKeyDialog.ets');
assert.ok(panel.includes("from '../../data/TmdbKey'"));
assert.ok(panel.includes('TMDB 连接'));
assert.ok(panel.includes('PosterMatchStore'));
assert.ok(panel.includes('/posters'));
assert.ok(panel.includes('已设置') && panel.includes('未设置'));
assert.ok(!/preferences\.|withPreferences\([^)]*[kK]ey/.test(dialog));
assert.ok(dialog.includes('InputType.Password'));
assert.ok(dialog.includes('authOf'));
assert.ok(!/http|fetch|hms\.net/i.test(dialog + keyFile));
assert.ok(!/console\.|hilog|recordDiagnostic/.test(dialog + keyFile));

// Task A3: TMDB API/image URL config, connection test, and TmdbUrlDialog
assert.ok(panel.includes('API 地址'), 'SettingsPanel must have API 地址 row');
assert.ok(panel.includes('图片地址'), 'SettingsPanel must have 图片地址 row');
assert.ok(panel.includes('测试连接'), 'SettingsPanel must have 测试连接 row');
for (const statusText of ['可用', 'Key 无效', '无法连接']) {
  assert.ok(panel.includes(statusText), `SettingsPanel must include test status copy: ${statusText}`);
}
assert.match(panel, /\.testConnection\(\)/);
assert.match(panel, /withPreferences\(this\.settings, \{[\s\S]*?tmdbApiBaseUrl:/);
assert.match(panel, /withPreferences\(this\.settings, \{[\s\S]*?tmdbImageBaseUrl:/);
const urlDialog = rd('components/settings/TmdbUrlDialog.ets');
assert.ok(urlDialog.includes('normalizeHttpsBase'), 'TmdbUrlDialog must validate with normalizeHttpsBase');
assert.ok(urlDialog.includes('https://'), 'TmdbUrlDialog must hint https://');
assert.ok(urlDialog.includes('SheetDialog'), 'TmdbUrlDialog must use SheetDialog');
assert.ok(!/console\.|hilog|recordDiagnostic/.test(urlDialog), 'TmdbUrlDialog must not log');

// Task C2: clearPosters must also clear TmdbDetailCache
assert.ok(panel.includes("from '../../data/TmdbDetailCache'"), 'SettingsPanel must import TmdbDetailCache');
assert.match(panel, /clearPosters\(\)[\s\S]*?new TmdbDetailCache\([^)]*\)\.clear\(\)/,
  'SettingsPanel.clearPosters() must clear TmdbDetailCache');

console.log('verify-tmdb-settings OK');
