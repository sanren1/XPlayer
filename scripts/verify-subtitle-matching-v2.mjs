import { readSettingsSource } from './settings-source.mjs';
// S2 three-level language priority + S3 sibling subtitle matching v2 (pure logic, no ArkTS compiler).
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { pickPreferredAudioTrack, pickPreferredSubtitleTrack } from '../entry/src/main/ets/player/TrackSubtitleModel.ts';
import { decodePreferences, encodePreferences, withPreferences, DEFAULT_PREFERENCES } from '../entry/src/main/ets/data/PreferencesModel.ts';
import {
  preferredSidecar, extractEpisodeKey, findMatchingSubtitleNames, isSubtitleFileName, pairedSubName,
  seasonFromFolderName, subtitleFolderNames, subtitleLanguages
} from '../entry/src/main/ets/media/LocalSubtitleDiscovery.ts';

const read = (path) => readFileSync(new URL(path, import.meta.url), 'utf8');
const unknown = { status: 'unknown' };
const t = (kind, id, language, displayLabel = '', source = 'embedded', isDefault = false) => ({
  id, kind, displayLabel, language: language ? { status: 'known', value: language } : unknown, codec: unknown, profile: unknown,
  isDefault, isForced: false, isSelected: false, source, capability: 'available'
});

// ---- S2: track picking -------------------------------------------------------------------------
const audio = [t('audio', 'a-en', 'eng'), t('audio', 'a-ja', 'jpn'), t('audio', 'a-zh', 'zho')];
assert.equal(pickPreferredAudioTrack(audio, undefined), undefined);
assert.equal(pickPreferredAudioTrack(audio, []), undefined);
assert.equal(pickPreferredAudioTrack(audio, ['default', 'default', 'default']), undefined);
assert.equal(pickPreferredAudioTrack(audio, ['ja', 'en']), 'a-ja');
assert.equal(pickPreferredAudioTrack(audio, ['default', 'en']), 'a-en', 'empty first slot is skipped');
assert.equal(pickPreferredAudioTrack([audio[0]], ['ja', 'zh', 'en']), 'a-en', 'falls through to the third level');
assert.equal(pickPreferredAudioTrack([audio[0]], ['ja', 'zh']), undefined, 'nothing matches');
assert.equal(pickPreferredAudioTrack(audio, ['en', 'ja', 'en']), 'a-en', 'repeat counts once, first rank wins');
assert.equal(pickPreferredAudioTrack([t('subtitle', 's', 'jpn')], ['ja']), undefined, 'subtitle tracks are never audio');

const subs = [t('subtitle', 's-en', 'eng'), t('subtitle', 's-ja', 'jpn'), t('subtitle', 's-hans', '', '简体中文'),
  t('subtitle', 's-ext', 'jpn', '', 'external')];
assert.equal(pickPreferredSubtitleTrack(subs, undefined), undefined);
assert.equal(pickPreferredSubtitleTrack(subs, []), undefined);
assert.equal(pickPreferredSubtitleTrack(subs, ['default']), undefined);
assert.equal(pickPreferredSubtitleTrack(subs, ['off']), null);
assert.equal(pickPreferredSubtitleTrack(subs, ['off', 'ja']), null, 'off stops the search');
assert.equal(pickPreferredSubtitleTrack(subs, ['ja', 'off']), 's-ja');
assert.equal(pickPreferredSubtitleTrack([subs[0]], ['ja', 'off']), null, 'off after unmatched levels turns subtitles off');
assert.equal(pickPreferredSubtitleTrack([subs[0]], ['ja', 'zh-hans', 'off']), null);
assert.equal(pickPreferredSubtitleTrack([subs[0]], ['ja', 'zh-hans']), undefined);
assert.equal(pickPreferredSubtitleTrack(subs, ['zh-hant', 'ja']), 's-ja', 'second level');
assert.equal(pickPreferredSubtitleTrack(subs, ['zh-hans', 'ja']), 's-hans');
assert.equal(pickPreferredSubtitleTrack(subs, ['default', 'default', 'en']), 's-en');
assert.equal(pickPreferredSubtitleTrack(subs, ['en', 'en', 'ja']), 's-en');
assert.equal(pickPreferredSubtitleTrack([subs[3]], ['ja']), undefined, 'external tracks are not picked here');
assert.equal(pickPreferredSubtitleTrack([t('subtitle', 'x', 'fra')], ['ja', 'en', 'zh-hans']), undefined, 'all unmatched');

// ---- S2: preferences ---------------------------------------------------------------------------
const base = { schemaVersion: 2, defaultEngine: 'mpv', rememberPlaybackPosition: true };
const dec = (fields) => decodePreferences(JSON.stringify({ ...base, ...fields }));
assert.deepEqual(DEFAULT_PREFERENCES.audioLanguagePriority, []);
assert.deepEqual(DEFAULT_PREFERENCES.subtitleLanguagePriority, []);
assert.ok(!('preferredAudioLanguage' in DEFAULT_PREFERENCES) && !('preferredSubtitleLanguage' in DEFAULT_PREFERENCES));
let r = dec({ preferredAudioLanguage: 'ja', preferredSubtitleLanguage: 'zh-hant' });
assert.equal(r.status, 'valid');
assert.deepEqual(r.settings.audioLanguagePriority, ['ja']);
assert.deepEqual(r.settings.subtitleLanguagePriority, ['zh-hant']);
assert.ok(!('preferredAudioLanguage' in r.settings));
r = dec({ preferredAudioLanguage: 'default', preferredSubtitleLanguage: 'default' });
assert.deepEqual([r.settings.audioLanguagePriority, r.settings.subtitleLanguagePriority], [[], []]);
r = dec({});
assert.deepEqual([r.settings.audioLanguagePriority, r.settings.subtitleLanguagePriority], [[], []]);
r = dec({ preferredSubtitleLanguage: 'off' });
assert.deepEqual(r.settings.subtitleLanguagePriority, ['off']);
r = dec({ preferredAudioLanguage: 'ja', audioLanguagePriority: ['en', 'default', 'zh'] });
assert.deepEqual(r.settings.audioLanguagePriority, ['en', 'default', 'zh'], 'new field wins over the old one');
r = dec({ subtitleLanguagePriority: ['ja', 'bogus', 'en', 'zh-hans'] });
assert.deepEqual(r.settings.subtitleLanguagePriority, ['ja', 'default', 'en'], 'invalid entries become empty, at most three');
r = dec({ subtitleLanguagePriority: 'ja' });
assert.deepEqual(r.settings.subtitleLanguagePriority, []);
const withLang = withPreferences(r.settings, { audioLanguagePriority: ['ja', 'en'], subtitleLanguagePriority: ['zh-hans', 'ja', 'off'] });
const round = decodePreferences(encodePreferences(withLang));
assert.equal(round.status, 'valid');
assert.deepEqual(round.settings.audioLanguagePriority, ['ja', 'en']);
assert.deepEqual(round.settings.subtitleLanguagePriority, ['zh-hans', 'ja', 'off']);
assert.deepEqual(withPreferences(withLang, {}).audioLanguagePriority, ['ja', 'en'], 'patch without the field keeps it');
assert.equal(encodePreferences({ ...withLang, audioLanguagePriority: ['ja', 'en', 'zh', 'ja'] }), undefined, 'more than three');
assert.equal(encodePreferences({ ...withLang, subtitleLanguagePriority: ['xx'] }), undefined);
assert.equal(encodePreferences({ ...withLang, audioLanguagePriority: ['off'] }), undefined, 'off is subtitle-only');
assert.ok(!encodePreferences(withLang).includes('preferredAudioLanguage'));

// ---- S3: language labels -----------------------------------------------------------------------
const langs = (name) => subtitleLanguages(name).slice().sort();
assert.deepEqual(langs('Show - 03.简日.ass'), ['ja', 'zh-hans']);
assert.deepEqual(langs('[Grp] Show - 03 [CHS&JPN].ass'), ['ja', 'zh-hans']);
assert.deepEqual(langs('Show - 03.chs_jpn.ass'), ['ja', 'zh-hans']);
assert.deepEqual(langs('Show - 03.JPSC.ass'), ['ja', 'zh-hans']);
assert.deepEqual(langs('Show - 03.JPTC.ass'), ['ja', 'zh-hant']);
assert.deepEqual(langs('Show - 03.繁日双语.ass'), ['ja', 'zh-hant']);
assert.deepEqual(langs('Show - 03.简英.srt'), ['en', 'zh-hans']);
assert.deepEqual(langs('Show - 03.繁英.srt'), ['en', 'zh-hant']);
assert.deepEqual(langs('Show - 03.中英.srt'), ['en', 'zh']);
assert.deepEqual(langs('Show - 03.中日.srt'), ['ja', 'zh']);
assert.deepEqual(langs('Show - 03.日文.srt'), ['ja']);
assert.deepEqual(langs('Show - 03.日语.srt'), ['ja']);
assert.deepEqual(langs('Show - 03.jpn.srt'), ['ja']);
assert.deepEqual(langs('Show - 03.ja.srt'), ['ja']);
assert.deepEqual(langs('Show - 03.jp.srt'), ['ja']);
assert.deepEqual(langs('Show - 03.zh-CN.srt'), ['zh-hans']);
assert.deepEqual(langs('Show - 03.zh_cn.srt'), ['zh-hans']);
assert.deepEqual(langs('Show - 03.GB.srt'), ['zh-hans']);
assert.deepEqual(langs('Show - 03.简体.srt'), ['zh-hans']);
assert.deepEqual(langs('Show - 03.zh-TW.srt'), ['zh-hant']);
assert.deepEqual(langs('Show - 03.zh-HK.srt'), ['zh-hant']);
assert.deepEqual(langs('Show - 03.BIG5.srt'), ['zh-hant']);
assert.deepEqual(langs('Show - 03.繁体.srt'), ['zh-hant']);
assert.deepEqual(langs('Show - 03.中文.srt'), ['zh']);
assert.deepEqual(langs('Show - 03.English.srt'), ['en']);
assert.deepEqual(langs('Show - 03.eng.srt'), ['en']);
assert.deepEqual(langs('Show - 03.srt'), []);
assert.deepEqual(langs('日常 - 03.srt'), [], 'a title containing 日 is not Japanese');
assert.deepEqual(langs('Hero Academia - 03.srt'), [], 'words are not language tags');

// ---- S3: three-level ranking -------------------------------------------------------------------
const V = 'Show - 03.mkv';
const mono = ['Show - 03.en.srt', 'Show - 03.ja.srt', 'Show - 03.chs.ass', 'Show - 03.cht.ass'];
assert.deepEqual(findMatchingSubtitleNames(V, mono, ['ja', 'zh-hans', 'en']),
  ['Show - 03.ja.srt', 'Show - 03.chs.ass', 'Show - 03.en.srt', 'Show - 03.cht.ass']);
assert.deepEqual(findMatchingSubtitleNames(V, mono, ['en', 'zh-hant', 'ja']),
  ['Show - 03.en.srt', 'Show - 03.cht.ass', 'Show - 03.ja.srt', 'Show - 03.chs.ass']);
assert.deepEqual(findMatchingSubtitleNames(V, mono, []),
  ['Show - 03.chs.ass', 'Show - 03.cht.ass', 'Show - 03.en.srt', 'Show - 03.ja.srt'], 'no preference: format then name');
assert.deepEqual(findMatchingSubtitleNames(V, mono, ['default', 'default', 'ja']).slice(0, 1), ['Show - 03.ja.srt'], 'empty slots');
assert.deepEqual(findMatchingSubtitleNames(V, mono, ['en', 'ja', 'en']).slice(0, 2), ['Show - 03.en.srt', 'Show - 03.ja.srt'], 'duplicates');
assert.deepEqual(findMatchingSubtitleNames(V, mono, ['off', 'ja']).slice(0, 1), ['Show - 03.chs.ass'], 'off ends the ranking before ja');
assert.deepEqual(findMatchingSubtitleNames(V, mono, ['ja', 'off', 'en']).slice(0, 2), ['Show - 03.ja.srt', 'Show - 03.chs.ass'], 'en after off is ignored');
assert.deepEqual(findMatchingSubtitleNames(V, ['Show - 03.fr.srt', 'Show - 03.de.ass'], ['ja', 'en']),
  ['Show - 03.de.ass', 'Show - 03.fr.srt'], 'nothing matches the priorities: still loaded');
// bilingual subtitles hit both languages, so they beat single-language files
const bi = ['Show - 03.简.ass', 'Show - 03.简日.ass', 'Show - 03.日语.srt', 'Show - 03.繁日.ass'];
assert.deepEqual(findMatchingSubtitleNames(V, bi, ['zh-hans', 'ja']).slice(0, 2), ['Show - 03.简日.ass', 'Show - 03.简.ass']);
assert.deepEqual(findMatchingSubtitleNames(V, bi, ['ja', 'zh-hant']).slice(0, 1), ['Show - 03.繁日.ass']);
// a generic "中文" sits below the exact variant but above nothing
assert.deepEqual(findMatchingSubtitleNames(V, ['Show - 03.中文.srt', 'Show - 03.chs.srt', 'Show - 03.cht.srt'], ['zh-hans']),
  ['Show - 03.chs.srt', 'Show - 03.中文.srt', 'Show - 03.cht.srt']);
// at most four, local and network alike
const many = ['a', 'b', 'c', 'd', 'e', 'f'].map((x) => `Show - 03.${x}.srt`);
assert.equal(findMatchingSubtitleNames(V, many, []).length, 4);
assert.equal(findMatchingSubtitleNames(V, many, [], 2).length, 2);
assert.deepEqual(findMatchingSubtitleNames(V, [...many, 'Show - 03.ja.srt'], ['ja'])[0], 'Show - 03.ja.srt', 'priority decides what survives the cap');

// ---- S3: subtitle sub-folders ------------------------------------------------------------------
assert.deepEqual(subtitleFolderNames('Movie.2024.mkv', ['Subs', 'subtitles', 'SUB', '字幕', 'movie.2024', 'MOVIE.2024.EXTRA', 'Extras', 'Subs2']),
  ['Subs', 'subtitles', 'SUB', '字幕', 'movie.2024']);
assert.deepEqual(subtitleFolderNames('Movie.2024.mkv', []), []);
const M = 'Movie.2024.mkv';
assert.deepEqual(findMatchingSubtitleNames(M, ['Subs/Movie.2024.zh.srt', 'Subs/Other.zh.srt']), ['Subs/Movie.2024.zh.srt']);
assert.deepEqual(findMatchingSubtitleNames(M, ['Subs/2_English.srt', 'Subs/3_Chinese.srt']), [], 'unrelated names without the single-video rule');
assert.deepEqual(findMatchingSubtitleNames(M, ['movie.2024/2_English.srt', 'movie.2024/3_Chinese.ass'], ['zh-hans']),
  ['movie.2024/3_Chinese.ass', 'movie.2024/2_English.srt'], 'same-name folder: everything in it belongs to the video');
assert.deepEqual(findMatchingSubtitleNames(M, ['Movie.2024.srt', 'Subs/Movie.2024.srt']).length, 2);

// ---- S3: formats -------------------------------------------------------------------------------
for (const ok of ['a.ass', 'a.SSA', 'a.srt', 'a.vtt', 'a.sup', 'a.IDX']) assert.equal(isSubtitleFileName(ok), true, ok);
for (const no of ['a.sub', 'a.mkv', 'a.txt', 'a']) assert.equal(isSubtitleFileName(no), false, no);
assert.deepEqual(findMatchingSubtitleNames(M, ['Movie.2024.chs.sup', 'Movie.2024.en.srt'], ['zh-hans']), ['Movie.2024.chs.sup', 'Movie.2024.en.srt']);
assert.deepEqual(findMatchingSubtitleNames(M, ['Movie.2024.idx', 'Movie.2024.sub']), ['Movie.2024.idx']);
assert.deepEqual(findMatchingSubtitleNames(M, ['Movie.2024.IDX', 'Movie.2024.SUB']), ['Movie.2024.IDX']);
assert.deepEqual(findMatchingSubtitleNames(M, ['Movie.2024.idx']), [], 'idx without its sub is skipped');
assert.deepEqual(findMatchingSubtitleNames(M, ['Movie.2024.sub']), [], 'sub alone is never loaded');
assert.deepEqual(findMatchingSubtitleNames(M, ['Movie.2024.en.idx', 'Movie.2024.chs.sub']), [], 'pair needs the same stem');
assert.deepEqual(findMatchingSubtitleNames(M, ['Subs/Movie.2024.idx', 'Subs/Movie.2024.sub']), ['Subs/Movie.2024.idx']);
assert.deepEqual(findMatchingSubtitleNames(M, ['Movie.2024.sup', 'Movie.2024.srt', 'Movie.2024.ass']),
  ['Movie.2024.ass', 'Movie.2024.srt', 'Movie.2024.sup'], 'text formats before graphic ones on a tie');
assert.equal(pairedSubName('Subs/Movie.idx', ['Subs/Movie.SUB', 'x.sub']), 'Subs/Movie.SUB');
assert.equal(pairedSubName('Movie.idx', ['Other.sub']), undefined);

// ---- S3: episode numbers -----------------------------------------------------------------------
const ep = (n) => extractEpisodeKey(n);
assert.deepEqual(ep('Show - 01.mkv'), { episode: 1 });
assert.deepEqual(ep('[Grp] Show - 12 [1080p].mkv'), { episode: 12 });
assert.deepEqual(ep('[Grp] Show #05 [1080p].mkv'), { episode: 5 });
assert.deepEqual(ep('Show #5.mkv'), { episode: 5 });
assert.deepEqual(ep('Show.Name.07.1080p.WEB-DL.mkv'), { episode: 7 });
assert.deepEqual(ep('Show.Name.07.mkv'), { episode: 7 });
assert.deepEqual(ep('Show - 01.5.mkv'), { episode: 1.5 });
assert.deepEqual(ep('[Grp] Show [01.5][1080p].mkv'), { episode: 1.5 });
assert.deepEqual(ep('Show EP01v2.mkv'), { episode: 1 });
assert.deepEqual(ep('Show_EP12v3_chs.ass'), { episode: 12 });
assert.deepEqual(ep('Show S02E03v2.mkv'), { season: 2, episode: 3 });
assert.deepEqual(ep('Show - 07v2 [x265].mkv'), { episode: 7 });
assert.deepEqual(ep('Show 第12集.mkv'), { episode: 12 });
assert.equal(ep('Movie.H.264.AAC.mkv'), undefined);
assert.equal(ep('Movie.2024.1080p.BluRay.x265.mkv'), undefined);
assert.equal(ep('Movie.2024.720p.mkv'), undefined);
const VE = '[A] Show - 01.5.mkv';
assert.deepEqual(findMatchingSubtitleNames(VE, ['[B] Show - 01.ass', '[B] Show - 01.5.ass', '[B] Show - 02.ass']), ['[B] Show - 01.5.ass'],
  '01.5 matches only itself');
assert.deepEqual(findMatchingSubtitleNames('[A] Show - 01.mkv', ['[B] Show - 01.5.ass', '[B] Show - 01.ass']), ['[B] Show - 01.ass']);
assert.deepEqual(findMatchingSubtitleNames('Show EP01v2.mkv', ['Show.01.chs.ass', 'Show.02.chs.ass']), ['Show.01.chs.ass']);
assert.deepEqual(findMatchingSubtitleNames('[A] Show #05.mkv', ['[B] Show - 05.ass', '[B] Show - 06.ass']), ['[B] Show - 05.ass']);

// season from the folder name
assert.equal(seasonFromFolderName('Season 2'), 2);
assert.equal(seasonFromFolderName('season 02'), 2);
assert.equal(seasonFromFolderName('Season2'), 2);
assert.equal(seasonFromFolderName('S2'), 2);
assert.equal(seasonFromFolderName('S01'), 1);
assert.equal(seasonFromFolderName('第二季'), 2);
assert.equal(seasonFromFolderName('第2季'), 2);
assert.equal(seasonFromFolderName('第十二季'), 12);
assert.equal(seasonFromFolderName('Show Season 3'), undefined, 'only a bare season folder counts');
assert.equal(seasonFromFolderName('Extras'), undefined);
assert.equal(seasonFromFolderName(''), undefined);
const seasonSubs = ['Show S01E03.ass', 'Show S02E03.ass'];
assert.deepEqual(findMatchingSubtitleNames('Show - 03.mkv', seasonSubs, [], 4, { folderName: 'Season 2' }), ['Show S02E03.ass']);
assert.deepEqual(findMatchingSubtitleNames('Show - 03.mkv', seasonSubs, [], 4, { folderName: '第一季' }), ['Show S01E03.ass']);
assert.deepEqual(findMatchingSubtitleNames('Show - 03.mkv', seasonSubs, [], 4, { folderName: 'Anime' }), ['Show S01E03.ass', 'Show S02E03.ass']);
assert.deepEqual(findMatchingSubtitleNames('Show - 03.mkv', seasonSubs), ['Show S01E03.ass', 'Show S02E03.ass']);

// ---- S3: single video in the folder ------------------------------------------------------------
const only = { onlyVideo: true };
assert.deepEqual(findMatchingSubtitleNames(M, ['random.chs.ass', 'random.en.srt']), []);
assert.deepEqual(findMatchingSubtitleNames(M, ['random.chs.ass', 'random.en.srt'], ['en'], 4, only), ['random.en.srt', 'random.chs.ass']);
assert.deepEqual(findMatchingSubtitleNames(M, ['Subs/2_English.srt', 'Subs/3_Chinese.srt'], ['zh-hans'], 4, only),
  ['Subs/3_Chinese.srt', 'Subs/2_English.srt']);
assert.deepEqual(findMatchingSubtitleNames(M, ['Movie.2024.en.srt', 'zzz.chs.ass'], ['zh-hans'], 4, only),
  ['Movie.2024.en.srt', 'zzz.chs.ass'], 'real matches stay ahead of fallback files');
assert.deepEqual(findMatchingSubtitleNames('Show - 03.mkv', ['Show - 04.ass'], [], 4, only), [], 'a conflicting episode is never loaded');
assert.deepEqual(findMatchingSubtitleNames(M, ['x.idx', 'x.sub'], [], 4, only), ['x.idx']);
assert.deepEqual(findMatchingSubtitleNames(M, ['x.sub'], [], 4, only), []);
assert.deepEqual(findMatchingSubtitleNames(M, ['random.chs.ass', 'random.en.srt'], [], 4, { onlyVideo: false }), []);

// ---- call sites --------------------------------------------------------------------------------
const page = read('../entry/src/main/ets/pages/PlayerPage.ets');
const home = read('../entry/src/main/ets/pages/HomePage.ets');
const panel = readSettingsSource();
assert.match(page, /pickPreferredAudioTrack\(tracks\.audio, this\.prefs\.audioLanguagePriority\)/);
assert.match(page, /pickPreferredSubtitleTrack\(tracks\.subtitles, this\.prefs\.subtitleLanguagePriority\)/);
assert.match(page, /findSiblingSubtitleUris\(media\.uri, this\.prefs\.subtitleLanguagePriority\)/);
assert.match(home, /this\.browser\.subtitleLanguagePriority = this\.settings\.subtitleLanguagePriority/);
assert.doesNotMatch(`${page}${home}${panel}`, /preferredAudioLanguage|preferredSubtitleLanguage/);
for (const title of ['第一优先', '第二优先', '第三优先']) assert.ok(panel.split(title).length === 3, `${title} appears for audio and subtitle`);
assert.match(panel, /\['不自动选', '简中', '繁中', '英语', '日语', '关闭字幕'\]/);
assert.match(panel, /\['不自动选', '中文', '日语', '英语'\]/);
assert.ok(home.split('\n').length < 640, 'HomePage stays under 640 lines');
const sub = read('../entry/src/main/ets/media/LocalSubtitleDiscovery.ts');
assert.doesNotMatch(sub, /console\.|hilog/);

console.log('verify-subtitle-matching-v2 OK');

const sidecars = ['Show.S01E02.en.srt', 'Show.S01E02.chs.ass', 'Show.S01E02.cht.srt'].map(name => ({ name, location: name }));
assert.equal(preferredSidecar(sidecars, ['zh-hans', 'en']), sidecars[1]);
assert.equal(preferredSidecar(sidecars, ['ja', 'zh-hant']), sidecars[2]);
assert.equal(preferredSidecar(sidecars, ['ja', 'off', 'en']), undefined);
assert.equal(preferredSidecar(sidecars, []), undefined);
