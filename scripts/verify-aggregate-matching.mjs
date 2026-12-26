import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import {
  BANGUMI_API_ORIGINS,
  BANGUMI_IMAGE_ORIGINS,
  parseBangumiCalendar,
  parseBangumiEpisodes,
  parseBangumiSearchSubjects,
  parseBangumiSubjectDetail,
  rewriteBangumiHost
} from '../entry/src/main/ets/media/BangumiModel.ts';
import {
  discoveryNowPlayingUrl,
  discoveryOnTheAirUrl,
  discoveryTrendingUrl,
  parseTmdbDiscoveryList,
  sanitizeExternalPosterUrl
} from '../entry/src/main/ets/media/TmdbModel.ts';
import {
  MIKAN_ALT_ORIGIN,
  MIKAN_ORIGIN,
  parseMikanCalendarHtml,
  parseMikanSearchHtml
} from '../entry/src/main/ets/media/MikanCalendarModel.ts';
import {
  bangumiEntryToWorkItem,
  buildBtSearchKeywords,
  buildEpisodeCards,
  computeOwnedBadge,
  extractEpisodeNumberFromText,
  groupBtItemsByMode,
  matchWorkAgainstCandidate,
  normalizeAggregateTitle,
  tmdbItemToWorkItem
} from '../entry/src/main/ets/media/AggregateDiscoveryModel.ts';

// 1. parseBangumiCalendar
{
  const rawCalendar = JSON.stringify([
    {
      weekday: { id: 5, en: 'Fri', cn: '星期五' },
      items: [
        {
          id: 400602,
          name: '葬送のフリーレン',
          name_cn: '葬送的芙莉莲',
          air_date: '2023-09-29',
          rating: { score: 8.64 },
          images: { large: 'https://lain.bgm.tv/pic/cover/l/ab/cd.jpg' }
        },
        {
          id: 0,
          name: 'Invalid Zero ID',
          name_cn: ''
        },
        {
          id: 999,
          name: 'Blocked Host Poster',
          name_cn: '测试拦截封面',
          air_date: '2025-01-10',
          images: { large: 'https://evil.example/cover.jpg' }
        }
      ]
    },
    {
      weekday: { id: 1, en: 'Mon', cn: '星期一' },
      items: [
        {
          id: 123456,
          name: 'Dungeon Meshi',
          name_cn: '迷宫饭',
          air_date: '2024-01-04',
          rating: { score: 7.9 },
          images: { common: 'https://lain.bgm.tv/pic/cover/c/ef/12.jpg' }
        }
      ]
    }
  ]);

  const days = parseBangumiCalendar(rawCalendar);
  assert.equal(days.length, 2);
  assert.equal(days[0].weekday, 1, 'days should be sorted by weekday ascending');
  assert.equal(days[0].items.length, 1);
  assert.equal(days[0].items[0].nameCn, '迷宫饭');
  assert.equal(days[0].items[0].rating, 7.9);
  assert.equal(days[0].items[0].posterUrl, 'https://lain.bgm.tv/pic/cover/c/ef/12.jpg');

  assert.equal(days[1].weekday, 5);
  assert.equal(days[1].items.length, 2, 'zero-id item must be dropped');
  assert.equal(days[1].items[0].id, 400602);
  assert.equal(days[1].items[0].rating, 8.6);
  assert.equal(days[1].items[1].posterUrl, undefined, 'non-whitelisted poster host must be stripped');
  assert.deepEqual(parseBangumiCalendar('not-json'), []);
}

// 2. parseBangumiSearchSubjects & parseBangumiSubjectDetail
{
  const rawSearch = JSON.stringify({
    data: [
      { id: 400602, name: '葬送のフリーレン', name_cn: '葬送的芙莉莲', date: '2023-09-29', rating: { score: 8.6 } },
      { id: 400602, name: '葬送のフリーレン', name_cn: '葬送的芙莉莲', date: '2023-09-29', rating: { score: 8.6 } }
    ]
  });
  const list = parseBangumiSearchSubjects(rawSearch);
  assert.equal(list.length, 1, 'duplicate subject IDs must be deduplicated');
  assert.equal(list[0].weekday, 0);
  assert.equal(list[0].airDate, '2023-09-29');

  const rawDetail = JSON.stringify({
    id: 400602,
    name: '葬送のフリーレン',
    name_cn: '葬送的芙莉莲',
    summary: '勇者一行打倒魔王之后的故事。',
    date: '2023-09-29',
    rating: { score: 8.64 },
    images: { large: 'https://lain.bgm.tv/pic/cover/l/ab/cd.jpg' },
    infobox: [
      { key: '话数', value: '28' },
      {
        key: '别名',
        value: [
          { v: 'Frieren: Beyond Journey\'s End' },
          { v: 'Sousou no Frieren' },
          { v: '葬送的芙莉莲' },
          { v: 'sousou no frieren' }
        ]
      }
    ]
  });
  const detail = parseBangumiSubjectDetail(rawDetail);
  assert.ok(detail !== undefined);
  assert.equal(detail.id, 400602);
  assert.equal(detail.summary, '勇者一行打倒魔王之后的故事。');
  assert.equal(detail.rating, 8.6);
  assert.deepEqual(detail.aliases, ["Frieren: Beyond Journey's End", 'Sousou no Frieren']);
  assert.equal(parseBangumiSubjectDetail('{}'), undefined);
}

// 3. parseTmdbDiscoveryList & discovery URL builders
{
  const rawTv = JSON.stringify({
    results: [
      {
        id: 1396,
        name: '绝命毒师',
        original_name: 'Breaking Bad',
        first_air_date: '2008-01-20',
        poster_path: '/ggFHVNu6YYI5L9pCfOacjizRGt.jpg',
        vote_average: 8.92,
        overview: '化学老师转行制毒。'
      },
      {
        id: 1396,
        name: '绝命毒师',
        original_name: 'Breaking Bad'
      },
      {
        id: 42,
        name: 'Bad Poster',
        original_name: 'Bad Poster',
        poster_path: 'http://evil.com/x.jpg'
      }
    ]
  });
  const tvItems = parseTmdbDiscoveryList('tv', rawTv);
  assert.equal(tvItems.length, 2);
  assert.equal(tvItems[0].id, 1396);
  assert.equal(tvItems[0].title, '绝命毒师');
  assert.equal(tvItems[0].originalTitle, 'Breaking Bad');
  assert.equal(tvItems[0].year, 2008);
  assert.equal(tvItems[0].rating, 8.9);
  assert.equal(tvItems[0].posterPath, '/ggFHVNu6YYI5L9pCfOacjizRGt.jpg');
  assert.equal(tvItems[1].posterPath, undefined, 'invalid poster_path must be dropped');

  const rawMovie = JSON.stringify({
    results: [
      {
        id: 603,
        title: '黑客帝国',
        original_title: 'The Matrix',
        release_date: '1999-03-30',
        poster_path: '/f89U3ADr1oiB1s9GkdPOEpXUk5H.jpg',
        vote_average: 8.21
      }
    ]
  });
  const movieItems = parseTmdbDiscoveryList('movie', rawMovie);
  assert.equal(movieItems.length, 1);
  assert.equal(movieItems[0].year, 1999);

  assert.equal(
    discoveryTrendingUrl('tv', 'zh-CN', 'k1'),
    'https://api.themoviedb.org/3/trending/tv/week?language=zh-CN&api_key=k1'
  );
  assert.equal(
    discoveryOnTheAirUrl('zh-CN', 'k1'),
    'https://api.themoviedb.org/3/tv/on_the_air?language=zh-CN&api_key=k1'
  );
  assert.equal(
    discoveryNowPlayingUrl('zh-CN', 'k1'),
    'https://api.themoviedb.org/3/movie/now_playing?language=zh-CN&api_key=k1'
  );
  assert.match(discoveryTrendingUrl('tv', 'zh-CN', 'k1', undefined, 2), /&page=2$/);
  assert.match(discoveryOnTheAirUrl('zh-CN', 'k1', undefined, 3), /&page=3$/);
  assert.match(discoveryNowPlayingUrl('zh-CN', 'k1', undefined, 2), /&page=2$/);
  const btBrowseSrc = readFileSync(new URL('../entry/src/main/ets/components/bt/BtBrowseContent.ets', import.meta.url), 'utf8');
  assert.ok(btBrowseSrc.includes('isPagedDiscoveryBoard'), 'BtBrowseContent must contain isPagedDiscoveryBoard');
  assert.match(btBrowseSrc, /client\.trending\([^)]*nextPage\)/);
  assert.match(btBrowseSrc, /client\.onTheAir\([^)]*nextPage\)/);
  assert.match(btBrowseSrc, /client\.nowPlaying\([^)]*nextPage\)/);

  const workFromTmdb = tmdbItemToWorkItem(movieItems[0]);
  assert.equal(workFromTmdb.key, 'tmdb:movie:603');
  assert.equal(workFromTmdb.tmdbId, 603);
  assert.equal(workFromTmdb.originalTitle, 'The Matrix');

  const workFromBgm = bangumiEntryToWorkItem({
    id: 400602,
    name: '葬送のフリーレン',
    nameCn: '葬送的芙莉莲',
    airDate: '2023-09-29',
    weekday: 5,
    posterUrl: 'https://lain.bgm.tv/pic/cover/l/ab/cd.jpg',
    rating: 8.6
  });
  assert.equal(workFromBgm.key, 'bgm:400602');
  assert.equal(workFromBgm.category, 'anime');
  assert.equal(workFromBgm.year, 2023);
  assert.equal(workFromBgm.weekday, 5);
}

// 4. buildBtSearchKeywords
{
  const kw = buildBtSearchKeywords({
    key: 'tmdb:movie:603',
    category: 'movie',
    title: '黑客帝国',
    originalTitle: 'The Matrix',
    year: 1999,
    aliases: ['The Matrix', 'Matrix', '  matrix  ', '黑客帝国1']
  });
  assert.deepEqual(kw, ['黑客帝国', 'The Matrix', 'The Matrix 1999', 'Matrix', '黑客帝国1']);
}

// 5. matchWorkAgainstCandidate & computeOwnedBadge
{
  const dune2021 = {
    key: 'tmdb:movie:438631',
    category: 'movie',
    title: '沙丘',
    originalTitle: 'Dune',
    year: 2021,
    tmdbId: 438631,
    aliases: ['Dune: Part One']
  };

  // Exact TMDB ID match wins even if title differs
  assert.equal(matchWorkAgainstCandidate(dune2021, { title: 'Totally Different Name', tmdbId: 438631 }), true);
  // Conflicting TMDB IDs reject even if title and year match
  assert.equal(matchWorkAgainstCandidate(dune2021, { title: 'Dune', year: 2021, tmdbId: 841 }), false);
  // Chinese / English title + year within +-1 match when candidate lacks TMDB ID
  assert.equal(matchWorkAgainstCandidate(dune2021, { title: '沙丘', year: 2021 }), true);
  assert.equal(matchWorkAgainstCandidate(dune2021, { title: 'Dune', year: 2022 }), true);
  assert.equal(matchWorkAgainstCandidate(dune2021, { title: 'Dune: Part One', year: 2020 }), true);
  // Cross-year (>1) rejects remake collision
  assert.equal(matchWorkAgainstCandidate(dune2021, { title: 'Dune', year: 1984 }), false);
  assert.equal(matchWorkAgainstCandidate(dune2021, { title: '沙丘', year: 2024 }), false);
  // Missing year allows exact normalized title match
  assert.equal(matchWorkAgainstCandidate(dune2021, { title: 'dune' }), true);
  // Season suffix normalization
  assert.equal(normalizeAggregateTitle('葬送的芙莉莲 第二季'), normalizeAggregateTitle('葬送的芙莉莲'));
  assert.equal(normalizeAggregateTitle('Breaking Bad S02'), 'breakingbad');

  assert.equal(computeOwnedBadge([]), 'none');
  assert.equal(computeOwnedBadge([{ id: '1', sourceKind: 'local', sourceName: '本地', title: 'A', subtitle: '' }]), 'local');
  assert.equal(computeOwnedBadge([{ id: '2', sourceKind: 'jellyfin', sourceName: 'JF', title: 'A', subtitle: '' }]), 'server');
  assert.equal(computeOwnedBadge([
    { id: '1', sourceKind: 'local', sourceName: '本地', title: 'A', subtitle: '' },
    { id: '2', sourceKind: 'smb', sourceName: 'NAS', title: 'A', subtitle: '' }
  ]), 'both');
}

// 6. http://lain.bgm.tv upgrade, rewriteBangumiHost, and parseBangumiEpisodes
{
  const httpCalendar = JSON.stringify([
    {
      weekday: { id: 3, en: 'Wed', cn: '星期三' },
      items: [
        {
          id: 500001,
          name: 'HTTP Cover Test',
          name_cn: 'HTTP 封面测试',
          air_date: '2026-01-01',
          images: { large: 'http://lain.bgm.tv/pic/cover/l/11/22.jpg' }
        },
        {
          id: 500002,
          name: 'HTTP Evil Test',
          name_cn: '非白名单测试',
          images: { large: 'http://evil.example/cover.jpg' }
        }
      ]
    }
  ]);
  const upgraded = parseBangumiCalendar(httpCalendar);
  assert.equal(upgraded[0].items[0].posterUrl, 'https://lain.bgm.tv/pic/cover/l/11/22.jpg', 'http://lain.bgm.tv must upgrade to HTTPS');
  assert.equal(upgraded[0].items[1].posterUrl, undefined, 'non-whitelisted HTTP host must remain blocked');

  assert.equal(
    rewriteBangumiHost('https://api.bgm.tv/calendar', 'https://api.bangumi.lol'),
    'https://api.bangumi.lol/calendar'
  );
  assert.equal(
    rewriteBangumiHost('http://lain.bgm.tv/pic/cover/l/aa/bb.jpg', 'https://lain.bgm.lat'),
    'https://lain.bgm.lat/pic/cover/l/aa/bb.jpg'
  );
  assert.equal(
    rewriteBangumiHost('https://api.bgm.tv/calendar', 'https://evil.example'),
    'https://api.bgm.tv/calendar',
    'untrusted mirrorOrigin must not rewrite'
  );
  assert.equal(
    rewriteBangumiHost('https://evil.example/x', 'https://api.bgm.lat'),
    'https://evil.example/x',
    'non-bangumi url must not rewrite'
  );
  assert.ok(BANGUMI_API_ORIGINS.includes('https://api.bgm.tv'));
  assert.ok(BANGUMI_IMAGE_ORIGINS.includes('https://lain.bgm.tv'));

  const eps = parseBangumiEpisodes(JSON.stringify({
    data: [
      { id: 300, ep: 3, sort: 3, name: 'Ep 3', name_cn: '第三集', airdate: '2026-01-15' },
      { id: 100, ep: 1, sort: 1, name: 'Ep 1', name_cn: '第一集', airdate: '2026-01-01' },
      { id: 300, ep: 3, sort: 3, name: 'Dup 3', name_cn: '重复', airdate: '2026-01-15' },
      { id: 200, ep: 2, sort: 2, name: 'Ep 2', name_cn: '', airdate: '2026-01-08' },
      { id: 0, ep: 4, sort: 4, name: 'Invalid' }
    ]
  }));
  assert.deepEqual(eps.map((e) => e.id), [100, 200, 300]);
  assert.equal(eps[0].nameCn, '第一集');
  assert.deepEqual(parseBangumiEpisodes('bad-json'), []);
}

// 7. extractEpisodeNumberFromText, buildEpisodeCards, and groupBtItemsByMode
{
  assert.equal(extractEpisodeNumberFromText('Andor S01E05 1080p WEB-DL'), 5);
  assert.equal(extractEpisodeNumberFromText('Show.E12.2160p.HEVC'), 12);
  assert.equal(extractEpisodeNumberFromText('某番剧 第03话 1080p'), 3);
  assert.equal(extractEpisodeNumberFromText('某剧 第 7 集 2024'), 7);
  assert.equal(extractEpisodeNumberFromText('Title EP09 [1080p]'), 9);
  assert.equal(extractEpisodeNumberFromText('[Sub] Anime - 04 [1080p][CHS]'), 4);
  assert.equal(extractEpisodeNumberFromText('[Sub] Anime [08][1080p]'), 8);
  assert.equal(extractEpisodeNumberFromText('06'), 6);
  // Filter resolutions, years, and full-season packs
  assert.equal(extractEpisodeNumberFromText('Movie.2024.1080p.BluRay'), undefined);
  assert.equal(extractEpisodeNumberFromText('Movie [2160p] [HEVC]'), undefined);
  assert.equal(extractEpisodeNumberFromText('[Sub] Anime [01-12][1080p]'), undefined);
  assert.equal(extractEpisodeNumberFromText('Show S01 Complete 1080p'), undefined);
  assert.equal(extractEpisodeNumberFromText('Show 全集 1080p'), undefined);

  const metaEps = [
    { episodeNumber: 1, title: '开始' },
    { episodeNumber: 2, title: '旅程' }
  ];
  const ownedFiles = [
    { id: 'f1', sourceKind: 'local', sourceName: '本地', episodeNumber: 1, title: 'ep01.mkv', subtitle: '本地' },
    { id: 'f2', sourceKind: 'jellyfin', sourceName: 'JF', episodeNumber: 3, title: 'ep03.mkv', subtitle: 'JF' }
  ];
  const btItems = [
    { title: '[A组] 番剧 - 01 [1080p]', subgroup: 'A组', resolution: '1080p', offers: [{ sourceName: 'Mikan' }] },
    { title: '[B组] 番剧 - 01 [2160p]', subgroup: 'B组', resolution: '2160p', offers: [{ sourceName: 'DMHY' }, { sourceName: 'Mikan' }] },
    { title: '[A组] 番剧 - 04 [720p]', subgroup: 'A组', resolution: '720p', offers: [{ sourceName: 'Mikan' }] },
    { title: '[A组] 番剧 [01-12] 合集 [1080p]', subgroup: 'A组', resolution: '1080p', offers: [{ sourceName: 'Nyaa' }] }
  ];

  const cards = buildEpisodeCards(metaEps, ownedFiles, btItems);
  assert.deepEqual(cards.map((c) => c.key), ['ep:1', 'ep:2', 'ep:3', 'ep:4', 'collection']);
  assert.equal(cards[0].title, '开始');
  assert.equal(cards[0].ownedFiles.length, 1);
  assert.equal(cards[0].btItems.length, 2);
  assert.equal(cards[2].ownedFiles.length, 1);
  assert.equal(cards[2].btItems.length, 0);
  assert.equal(cards[3].btItems.length, 1);
  assert.equal(cards[4].isCollection, true);
  assert.equal(cards[4].label, '合集 / 全集');
  assert.equal(cards[4].btItems.length, 1);

  const bySub = groupBtItemsByMode(btItems, 'subgroup');
  assert.deepEqual(bySub.map((g) => [g.label, g.items.length]), [['A组', 3], ['B组', 1]]);

  const byQuality = groupBtItemsByMode(btItems, 'quality');
  assert.deepEqual(byQuality.map((g) => [g.label, g.items.length]), [['2160p', 1], ['1080p', 2], ['720p', 1]]);

  const bySource = groupBtItemsByMode(btItems, 'source');
  assert.deepEqual(bySource.map((g) => [g.label, g.items.length]), [['Mikan', 3], ['DMHY', 1], ['Nyaa', 1]]);
}

// 8. Mikan HTML calendar/search fallback parsing & poster host whitelist
{
  const calendarHtml = `
    <div class="sk-bangumi" data-dayofweek="0">
      <ul class="list-inline an-ul">
        <li>
          <span class="b-lazy" data-src="/images/Bangumi/202612/sun.jpg?width=400&amp;height=400" data-bangumiid="1001"></span>
          <div class="an-info"><a href="/Home/Bangumi/1001" class="an-text" title="Tom &amp; Jerry &lt;Special&gt; &#39;A&#39; &#x2605; &#65;">fallback</a></div>
        </li>
        <li>
          <span class="b-lazy" data-src="/images/Bangumi/202612/sun.jpg" data-bangumiid="1001"></span>
          <a href="/Home/Bangumi/1001" class="an-text" title="Duplicate Entry">Duplicate</a>
        </li>
      </ul>
    </div>
    <div class="sk-bangumi" data-dayofweek="2">
      <ul class="list-inline an-ul">
        <li>
          <span class="b-lazy" data-src="/images/Bangumi/202612/tue.jpg" data-bangumiid="2002"></span>
          <div class="an-text">Test &quot;Show&quot; S2</div>
        </li>
        <li>
          <span class="b-lazy" data-src="https://evil.example/bad.jpg" data-bangumiid="2003"></span>
          <div class="an-text" title="No Valid Poster">No Valid Poster</div>
        </li>
        <li>
          <span class="b-lazy" data-src="/images/Bangumi/202612/zero.jpg" data-bangumiid="0"></span>
          <div class="an-text" title="Invalid Zero">Invalid Zero</div>
        </li>
      </ul>
    </div>
    <div class="sk-bangumi" data-dayofweek="7">
      <ul class="list-inline an-ul">
        <li><span data-bangumiid="7001" data-src="/images/Bangumi/202612/ova.jpg"></span><a class="an-text" title="OVA Ignored">OVA</a></li>
      </ul>
    </div>
    <div class="sk-bangumi" data-dayofweek="8">
      <ul class="list-inline an-ul">
        <li><span data-bangumiid="8001" data-src="/images/Bangumi/202612/movie.jpg"></span><a class="an-text" title="Movie Ignored">Movie</a></li>
      </ul>
    </div>
  `;
  const days = parseMikanCalendarHtml(calendarHtml);
  assert.deepEqual(days.map((d) => d.weekday), [2, 7], 'weekday 0 maps to 7, sorted ascending, 7/8 ignored');
  assert.equal(days[0].items.length, 2, 'zero bangumi id must be dropped');
  assert.equal(days[0].items[0].id, 2002);
  assert.equal(days[0].items[0].nameCn, 'Test "Show" S2');
  assert.equal(days[0].items[0].posterUrl, 'https://mikanime.tv/images/Bangumi/202612/tue.jpg');
  assert.equal(days[0].items[1].posterUrl, undefined, 'non-/images/Bangumi/ src must be ignored');
  assert.equal(days[1].items.length, 1, 'duplicate id within same weekday must be deduplicated');
  assert.equal(days[1].items[0].id, 1001);
  assert.equal(days[1].items[0].nameCn, "Tom & Jerry <Special> 'A' ★ A");
  assert.equal(days[1].items[0].posterUrl, 'https://mikanime.tv/images/Bangumi/202612/sun.jpg?width=400&height=400');
  assert.deepEqual(parseMikanCalendarHtml(''), []);

  const searchHtml = `
    <ul class="list-inline an-ul">
      <li>
        <a href="/Home/Bangumi/3891" target="_blank">
          <span class="b-lazy" data-src="/images/Bangumi/202604/frieren.jpg"></span>
          <div class="an-text" title="葬送的芙莉莲 &amp; 第二季">葬送的芙莉莲</div>
        </a>
      </li>
      <li>
        <a href="/Home/Bangumi/3891" target="_blank">
          <span class="b-lazy" data-src="/images/Bangumi/202604/frieren2.jpg"></span>
          <div class="an-text" title="Duplicate">Duplicate</div>
        </a>
      </li>
      <li>
        <a href="/Home/Episode/abcdef123456">Not a subject</a>
      </li>
      <li>
        <a href="/Home/Bangumi/4000" target="_blank">
          <span class="b-lazy" data-src="/images/Bangumi/202604/other.jpg"></span>
          <div class="an-text">迷宫饭</div>
        </a>
      </li>
    </ul>
  `;
  const searchResults = parseMikanSearchHtml(searchHtml);
  assert.deepEqual(searchResults.map((x) => x.id), [3891, 4000]);
  assert.equal(searchResults[0].weekday, 0);
  assert.equal(searchResults[0].nameCn, '葬送的芙莉莲 & 第二季');
  assert.equal(searchResults[0].posterUrl, 'https://mikanime.tv/images/Bangumi/202604/frieren.jpg');
  assert.equal(searchResults[1].nameCn, '迷宫饭');
  assert.deepEqual(parseMikanSearchHtml('<a href="/Home/Episode/123" title="Episode">Ep</a>'), []);

  assert.equal(
    sanitizeExternalPosterUrl(`${MIKAN_ORIGIN}/images/Bangumi/202604/a.jpg`),
    'https://mikanime.tv/images/Bangumi/202604/a.jpg'
  );
  assert.equal(
    sanitizeExternalPosterUrl(`${MIKAN_ALT_ORIGIN}/images/Bangumi/202604/a.jpg`),
    'https://mikanani.me/images/Bangumi/202604/a.jpg'
  );
  assert.equal(sanitizeExternalPosterUrl('http://mikanime.tv/images/Bangumi/a.jpg'), undefined);
  assert.equal(sanitizeExternalPosterUrl('https://evil.mikanime.tv/a.jpg'), undefined);
}

console.log('verify-aggregate-matching: ALL OK');
