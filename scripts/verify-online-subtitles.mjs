import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const model = await import('../entry/src/main/ets/media/OnlineSubtitleModel.ts');
const hints = await import('../entry/src/main/ets/media/PlaybackSubtitleHints.ts');

const rd = (rel) => readFileSync(new URL(`../entry/src/main/ets/${rel}`, import.meta.url), 'utf8');

// 1. parseXunleiSubtitles
{
  const payload = JSON.stringify({
    data: [
      {
        scid: 'ok-hans',
        url: 'https://sub.example.com/the-english-patient.ass',
        name: 'The English Patient 简体中文',
        languages: ['简体'],
        duration: 9720000
      },
      {
        scid: 'ok-bilingual-langs',
        url: 'https://sub.example.com/movie-bi.srt',
        name: 'Movie 2024',
        languages: ['简体中文', 'English'],
        duration: 9720000
      },
      {
        scid: 'ok-bilingual-title',
        url: 'https://sub.example.com/show-bi.ass',
        name: '[Group] Show S01E01 简英双语',
        duration: 1440000
      },
      {
        scid: 'bad-empty-url',
        url: '   ',
        name: 'Empty URL',
        ext: 'srt'
      },
      {
        scid: 'bad-scheme',
        url: 'javascript:alert(1)',
        name: 'Invalid Scheme',
        ext: 'ass'
      },
      {
        scid: 'bad-ext',
        url: 'https://sub.example.com/archive.zip',
        name: 'Archive Subtitle',
        ext: 'zip'
      },
      {
        scid: 'bad-url-ext-override',
        url: 'https://sub.example.com/sub.idx',
        name: 'Bitmap Index',
        ext: 'srt'
      },
      {
        scid: 'ok-ext-fallback',
        url: 'https://sub.example.com/download?id=123',
        name: 'Fallback Ext Subtitle',
        ext: 'vtt',
        languages: ['English']
      }
    ]
  });

  const items = model.parseXunleiSubtitles(payload, { durationMs: 9720000 });
  assert.equal(items.length, 4);

  const patient = items.find((i) => i.id === 'xunlei:ok-hans');
  assert.ok(patient, 'The English Patient item should parse');
  assert.equal(patient.langGroup, 'zh-hans', 'English title must not cause false bilingual classification');
  assert.equal(patient.format, 'ass');

  const biLangs = items.find((i) => i.id === 'xunlei:ok-bilingual-langs');
  assert.ok(biLangs);
  assert.equal(biLangs.langGroup, 'zh-bilingual');

  const biTitle = items.find((i) => i.id === 'xunlei:ok-bilingual-title');
  assert.ok(biTitle);
  assert.equal(biTitle.langGroup, 'zh-bilingual');

  const vttFallback = items.find((i) => i.id === 'xunlei:ok-ext-fallback');
  assert.ok(vttFallback);
  assert.equal(vttFallback.format, 'vtt');
  assert.equal(vttFallback.langGroup, 'en');

  assert.deepEqual(model.parseXunleiSubtitles('not-json'), []);
  assert.deepEqual(model.parseXunleiSubtitles('{}'), []);
}

// 2. parseOpenSubtitlesV3
{
  const payload = JSON.stringify({
    subtitles: [
      {
        id: '101',
        url: 'https://subs-v3.strem.io/download/101',
        lang: 'zhs',
        subtitleFileName: 'Dune.Part.Two.2024.1080p.WEB-DL-GROUPX.ass'
      },
      {
        id: '102',
        url: 'https://subs-v3.strem.io/download/102.srt',
        lang: 'zht',
        movieReleaseName: 'Dune.Part.Two.2024.BluRay'
      },
      {
        id: '103',
        url: 'https://subs-v3.strem.io/download/103',
        lang: 'ze',
        name: 'Dune Dual'
      },
      {
        id: '104',
        url: 'https://subs-v3.strem.io/download/104.vtt',
        lang: 'eng',
        movieReleaseName: 'Dune.Part.Two.2024'
      },
      {
        id: '105',
        url: 'https://subs-v3.strem.io/download/105.sub',
        lang: 'eng',
        subtitleFileName: 'Dune.sub'
      },
      {
        id: '106',
        url: '',
        lang: 'zho'
      }
    ]
  });

  const items = model.parseOpenSubtitlesV3(payload);
  assert.equal(items.length, 4);

  const zhs = items.find((i) => i.id === 'opensubtitles:101');
  assert.ok(zhs);
  assert.equal(zhs.langGroup, 'zh-hans');
  assert.equal(zhs.format, 'ass');

  const zht = items.find((i) => i.id === 'opensubtitles:102');
  assert.ok(zht);
  assert.equal(zht.langGroup, 'zh-hant');
  assert.equal(zht.format, 'srt');

  const ze = items.find((i) => i.id === 'opensubtitles:103');
  assert.ok(ze);
  assert.equal(ze.langGroup, 'zh-bilingual');
  assert.equal(ze.format, 'srt');

  const eng = items.find((i) => i.id === 'opensubtitles:104');
  assert.ok(eng);
  assert.equal(eng.langGroup, 'en');
  assert.equal(eng.format, 'vtt');

  assert.equal(
    model.buildOpenSubtitlesV3Url('tt15239678', 1, 2),
    'https://opensubtitles-v3.strem.io/subtitles/series/tt15239678%3A1%3A2.json'
  );
  assert.equal(
    model.buildOpenSubtitlesV3Url('tt15239678'),
    'https://opensubtitles-v3.strem.io/subtitles/movie/tt15239678.json'
  );
  assert.equal(model.buildOpenSubtitlesV3Url('invalid'), undefined);
}

// 3. rankOnlineSubtitles (duration, preferred language, release group, dedup)
{
  const base = {
    source: 'xunlei',
    sourceName: '迅雷字幕',
    format: 'srt',
    score: 0
  };
  const closeGroupZh = {
    ...base,
    id: 'close-group-zh',
    title: '[Nekomoe] Show 01',
    languageLabel: '简体中文',
    langGroup: 'zh-hans',
    downloadUrl: 'https://sub.example.com/a.srt',
    durationMs: 1445000,
    releaseGroup: 'Nekomoe'
  };
  const closeNoGroupZh = {
    ...base,
    id: 'close-nogroup-zh',
    title: '[Other] Show 01',
    languageLabel: '简体中文',
    langGroup: 'zh-hans',
    downloadUrl: 'https://sub.example.com/b.srt',
    durationMs: 1445000,
    releaseGroup: 'Other'
  };
  const dupLower = {
    ...base,
    id: 'dup-lower',
    title: 'Show 01',
    languageLabel: '英文',
    langGroup: 'en',
    downloadUrl: 'https://sub.example.com/a.srt',
    durationMs: 2500000
  };
  const farDurationZh = {
    ...base,
    id: 'far-zh',
    title: 'Show 01 Wrong Cut',
    languageLabel: '简体中文',
    langGroup: 'zh-hans',
    downloadUrl: 'https://sub.example.com/c.srt',
    durationMs: 2400000
  };
  const closeEn = {
    ...base,
    id: 'close-en',
    title: 'Show 01 EN',
    languageLabel: '英文',
    langGroup: 'en',
    downloadUrl: 'https://sub.example.com/d.srt',
    durationMs: 1442000
  };

  const ranked = model.rankOnlineSubtitles(
    [farDurationZh, closeEn, dupLower, closeNoGroupZh, closeGroupZh],
    { durationMs: 1440000, preferredLanguages: ['zh-hans'], releaseGroup: 'Nekomoe' }
  );
  assert.equal(ranked.length, 4, 'duplicate downloadUrl should be deduplicated');
  assert.equal(ranked[0].id, 'close-group-zh', 'duration match + preferred lang + release group should rank first');
  assert.equal(ranked[1].id, 'close-nogroup-zh', 'release group bonus should break tie');
  assert.ok(ranked[0].score > ranked[1].score);
  assert.ok(ranked[1].score > ranked[2].score);
  assert.equal(ranked[ranked.length - 1].id, 'far-zh', 'large duration mismatch should be penalized below valid close matches');

  const preferEn = model.rankOnlineSubtitles([closeNoGroupZh, closeEn], {
    durationMs: 1440000,
    preferredLanguages: ['en']
  });
  assert.equal(preferEn[0].id, 'close-en', 'preferred language en should outrank zh-hans');
}

// 4. filterOnlineSubtitlesByLang
{
  const items = [
    { id: '1', langGroup: 'zh-hans' },
    { id: '2', langGroup: 'zh-hant' },
    { id: '3', langGroup: 'zh-bilingual' },
    { id: '4', langGroup: 'en' },
    { id: '5', langGroup: 'other' }
  ];
  assert.deepEqual(model.filterOnlineSubtitlesByLang(items, 'all').map((i) => i.id), ['1', '2', '3', '4', '5']);
  assert.deepEqual(model.filterOnlineSubtitlesByLang(items, 'zh').map((i) => i.id), ['1', '2', '3']);
  assert.deepEqual(model.filterOnlineSubtitlesByLang(items, 'en').map((i) => i.id), ['3', '4']);
}

// 5. buildDefaultOnlineSubtitleQuery
{
  const q1 = model.buildDefaultOnlineSubtitleQuery('[Nekomoe] Frieren - 01 [1080p][HEVC][AAC].mkv');
  assert.ok(q1.includes('Frieren'), `expected title in query, got: ${q1}`);
  assert.doesNotMatch(q1, /1080p|HEVC|AAC|Nekomoe|\.mkv/i);

  const q2 = model.buildDefaultOnlineSubtitleQuery('Dune.Part.Two.2024.2160p.WEB-DL.DDP5.1.H265-GRP.mkv');
  assert.ok(q2.includes('Dune'), `expected title in query, got: ${q2}`);
  assert.doesNotMatch(q2, /2160p|WEB-DL|H265|DDP5\.1|GRP|\.mkv/i);

  assert.equal(model.buildDefaultOnlineSubtitleQuery('file.mkv', 'Display', 'Custom Hint.mkv'), 'Custom Hint');
}

// 6. looksLikeHtmlErrorPage
{
  assert.equal(model.looksLikeHtmlErrorPage('<!DOCTYPE html><html><body>404</body></html>'), true);
  assert.equal(model.looksLikeHtmlErrorPage('\uFEFF  <html><head></head></html>'), true);
  assert.equal(model.looksLikeHtmlErrorPage('<!-- proxy -->\n<!doctype html><html></html>'), true);
  assert.equal(
    model.looksLikeHtmlErrorPage('1\n00:00:01,000 --> 00:00:03,000\n<i>Previously on...</i>\n'),
    false,
    'valid SRT with italic HTML tags must not be rejected'
  );
}

// 7. subtitleLangCodeForOnline
{
  assert.equal(model.subtitleLangCodeForOnline('zh-hans'), 'chs');
  assert.equal(model.subtitleLangCodeForOnline('zh-hant'), 'cht');
  assert.equal(model.subtitleLangCodeForOnline('zh-bilingual'), 'chi');
  assert.equal(model.subtitleLangCodeForOnline('en'), 'eng');
  assert.equal(model.subtitleLangCodeForOnline('other'), 'und');
}

console.log('verify-online-subtitles model ok');

// 8. PlaybackSubtitleHints (CRUD + 64-entry FIFO eviction)
{
  const uri = 'bt-hint://test-basic';
  hints.clearPlaybackSubtitleHint(uri);
  assert.equal(hints.getPlaybackSubtitleHint(uri), undefined);
  hints.setPlaybackSubtitleHint(uri, { imdbId: 'tt1234567', season: 1, episode: 3, title: 'Pilot' });
  assert.deepEqual(hints.getPlaybackSubtitleHint(uri), {
    imdbId: 'tt1234567',
    tmdbId: undefined,
    season: 1,
    episode: 3,
    year: undefined,
    englishTitle: undefined,
    title: 'Pilot'
  });
  hints.clearPlaybackSubtitleHint(uri);
  assert.equal(hints.getPlaybackSubtitleHint(uri), undefined);

  for (let i = 1; i <= 65; i++) {
    hints.setPlaybackSubtitleHint(`bt-fifo://item-${i}`, { title: `Item ${i}` });
  }
  assert.equal(hints.getPlaybackSubtitleHint('bt-fifo://item-1'), undefined, 'oldest entry #1 must be evicted at 65 entries');
  for (let i = 2; i <= 65; i++) {
    assert.equal(hints.getPlaybackSubtitleHint(`bt-fifo://item-${i}`)?.title, `Item ${i}`);
  }
  for (let i = 2; i <= 65; i++) {
    hints.clearPlaybackSubtitleHint(`bt-fifo://item-${i}`);
  }
}

console.log('verify-online-subtitles hints ok');

// 9. Source contract checks
{
  const modelSrc = rd('media/OnlineSubtitleModel.ts');
  assert.ok(modelSrc.includes('https://api-shoulei-ssl.xunlei.com/oracle/subtitle'), 'Xunlei API endpoint defined');
  assert.ok(modelSrc.includes('https://opensubtitles-v3.strem.io/subtitles'), 'OpenSubtitles v3 endpoint defined');
  assert.ok(modelSrc.includes('5 * 1024 * 1024'), '5 MiB single-file limit defined');

  const svcSrc = rd('media/OnlineSubtitleService.ets');
  for (const token of [
    'buildXunleiSubtitleUrl',
    'buildOpenSubtitlesV3Url',
    'MAX_ONLINE_SUBTITLE_BYTES',
    '50 * 1024 * 1024',
    '.part',
    'fs.rename',
    'trimCacheDir',
    'clearCache'
  ]) {
    assert.ok(svcSrc.includes(token), `OnlineSubtitleService must contain ${token}`);
  }

  const mpvPortSrc = rd('player/MpvTrackSubtitlePort.ets');
  assert.ok(mpvPortSrc.includes('addLocalSubtitleFile'), 'MpvTrackSubtitlePort must contain addLocalSubtitleFile');
  assert.ok(mpvPortSrc.includes('externalSubtitleFiles'), 'MpvTrackSubtitlePort must track multiple externalSubtitleFiles');

  const settingsSrc = rd('components/settings/pages/SubtitlesSettingsPage.ets');
  assert.ok(settingsSrc.includes('清除在线字幕缓存'), 'SubtitlesSettingsPage must contain 清除在线字幕缓存');
  assert.ok(settingsSrc.includes('OnlineSubtitleService.clearCache'), 'SubtitlesSettingsPage must call OnlineSubtitleService.clearCache');

  const pageSrc = rd('pages/PlayerPage.ets');
  const searchCalls = pageSrc.match(/OnlineSubtitleService\.search\(/g) ?? [];
  assert.equal(searchCalls.length, 1, 'OnlineSubtitleService.search must only be called once (inside runOnlineSubtitleSearch)');
  const runBodyStart = pageSrc.indexOf('private async runOnlineSubtitleSearch(');
  const runBodyEnd = pageSrc.indexOf('private async applyOnlineSubtitle(');
  assert.ok(runBodyStart >= 0 && runBodyEnd > runBodyStart);
  const runBody = pageSrc.slice(runBodyStart, runBodyEnd);
  assert.ok(runBody.includes('OnlineSubtitleService.search('), 'search must reside inside runOnlineSubtitleSearch');

  const triggerMatches = [...pageSrc.matchAll(/\brunOnlineSubtitleSearch\s*\(/g)];
  assert.equal(triggerMatches.length, 3, 'runOnlineSubtitleSearch: 1 definition + 2 callers (openOnlineSubtitleSearch & onSubmitOnlineSubSearch)');
  const openStart = pageSrc.indexOf('private openOnlineSubtitleSearch(');
  assert.ok(openStart >= 0 && openStart < runBodyStart);
  assert.ok(pageSrc.slice(openStart, runBodyStart).includes('this.runOnlineSubtitleSearch('), 'openOnlineSubtitleSearch triggers search');
  assert.match(pageSrc, /onSubmitOnlineSubSearch:\s*\(\)\s*=>\s*\{\s*void this\.runOnlineSubtitleSearch\(/, 'onSubmitOnlineSubSearch triggers search');
}

console.log('verify-online-subtitles contracts ok');

// 10. Query suggestions, duration close helper, mapMpvTracks external tagging & new source contracts
{
  const mpvModel = await import('../entry/src/main/ets/player/MpvTrackSubtitleModel.ts');

  // buildOnlineSubtitleQuerySuggestions
  const animeSuggestions = model.buildOnlineSubtitleQuerySuggestions(
    '[Nekomoe] Frieren - 01 [1080p][HEVC].mkv',
    '葬送的芙莉莲',
    'Frieren: Beyond Journey\'s End'
  );
  assert.ok(animeSuggestions.length >= 2 && animeSuggestions.length <= 3, `expected 2-3 suggestions, got ${animeSuggestions.length}`);
  assert.equal(animeSuggestions[0], "Frieren: Beyond Journey's End E01");
  assert.ok(animeSuggestions.some((s) => s.includes('葬送的芙莉莲')), 'should include Chinese display title suggestion');

  const movieSuggestions = model.buildOnlineSubtitleQuerySuggestions(
    'Dune.Part.Two.2024.2160p.WEB-DL.mkv',
    'Dune Part Two 2024',
    'Dune Part Two 2024'
  );
  assert.ok(movieSuggestions.length >= 1 && movieSuggestions.length <= 3, 'movie suggestions capped at 3');
  assert.equal(new Set(movieSuggestions.map((s) => s.toLowerCase())).size, movieSuggestions.length, 'suggestions must be deduplicated');
  assert.ok(movieSuggestions.includes('Dune Part Two'), 'should include year-stripped core title');

  const cappedSuggestions = model.buildOnlineSubtitleQuerySuggestions(
    'Show.A.S01E02.1080p.mkv',
    'Show B 2023',
    'Show C S01E02'
  );
  assert.equal(cappedSuggestions.length, 3, 'suggestions must not exceed 3');

  // isOnlineSubtitleDurationClose
  assert.equal(model.isOnlineSubtitleDurationClose(1440000, 1440000), true);
  assert.equal(model.isOnlineSubtitleDurationClose(1440000, 1500000), true, 'exact 60s boundary should match');
  assert.equal(model.isOnlineSubtitleDurationClose(1440000, 1500001), false, 'over 60s should not match');
  assert.equal(model.isOnlineSubtitleDurationClose(undefined, 1440000), false);
  assert.equal(model.isOnlineSubtitleDurationClose(1440000, 0), false);

  // mapMpvTracks with externalRawIds
  const mapped = mpvModel.mapMpvTracks(
    'subtitle',
    [
      { id: '1', lang: 'eng', codec: 'subrip', title: 'English' },
      { id: '2', lang: 'chs', codec: 'ass', title: 'Online Sub' }
    ],
    '2',
    'Demo.mkv',
    new Set(['2'])
  );
  assert.equal(mapped.length, 2);
  assert.equal(mapped[0].descriptor.source, 'embedded');
  assert.equal(mapped[1].descriptor.source, 'external');
  assert.ok(mapped[1].descriptor.displayLabel.includes('外挂'), 'external subtitle label should contain 外挂');

  // Additional source contracts
  const mpvPortSrc = rd('player/MpvTrackSubtitlePort.ets');
  for (const token of [
    'addLocalSubtitleTrack',
    'removeExternalSubtitleTrack',
    'removeAllExternalSubtitleTracks',
    'sub-remove'
  ]) {
    assert.ok(mpvPortSrc.includes(token), `MpvTrackSubtitlePort must contain ${token}`);
  }

  const menusSrc = rd('components/player/PlayerAnchorMenus.ets');
  for (const token of [
    'onClearOnlineSubs',
    'onRemoveExternalSubtitle',
    'popupCardBackgroundEffect'
  ]) {
    assert.ok(menusSrc.includes(token), `PlayerAnchorMenus must contain ${token}`);
  }
}

console.log('verify-online-subtitles step2 ok');
