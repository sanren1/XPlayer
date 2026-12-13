import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { parseAnitomy } from '../entry/src/main/ets/media/AnitomyParser.ts';
import { extractEpisodeKey, locateEpisode } from '../entry/src/main/ets/media/LocalSubtitleDiscovery.ts';
import { parseMediaTitle } from '../entry/src/main/ets/media/TmdbModel.ts';

// 1. All-bracketed anime with 1920X1080 resolution (1920 must NOT be parsed as year 1920)
{
  const r = parseAnitomy('[philosophy-raws][Samurai Champloo][01][BDRIP][Hi10P FLAC][1920X1080].mkv');
  assert.equal(r.title, 'Samurai Champloo');
  assert.equal(r.releaseGroup, 'philosophy-raws');
  assert.equal(r.episode, 1);
  assert.equal(r.year, undefined);
  assert.equal(r.resolution, '1920X1080');
  assert.equal(r.isSpecial, false);
  assert.equal(r.isCreditBonus, false);

  assert.deepEqual(extractEpisodeKey('[philosophy-raws][Samurai Champloo][01][BDRIP][Hi10P FLAC][1920X1080].mkv'), { episode: 1 });
  assert.deepEqual(parseMediaTitle('[philosophy-raws][Samurai Champloo][01][BDRIP][Hi10P FLAC][1920X1080].mkv', false), {
    query: 'samurai champloo',
    year: undefined,
    isEpisode: true,
    hints: { year: undefined, country: undefined, variant: undefined, languageHint: undefined, isAnime: true }
  });
}

// 2. Bare episode files with END / Fin / 完 / v2 suffixes
{
  const r1 = parseAnitomy('26END.mkv');
  assert.equal(r1.title, '');
  assert.equal(r1.episode, 26);
  assert.equal(r1.year, undefined);
  assert.equal(r1.isSpecial, false);
  assert.equal(r1.isCreditBonus, false);

  assert.deepEqual(extractEpisodeKey('26END.mkv'), { episode: 26 });
  assert.deepEqual(extractEpisodeKey('[26END].mkv'), { episode: 26 });
  assert.deepEqual(extractEpisodeKey('12Fin.mkv'), { episode: 12 });
  assert.deepEqual(extractEpisodeKey('24完.mkv'), { episode: 24 });
  assert.deepEqual(parseMediaTitle('26END.mkv', false), { query: '', year: undefined, isEpisode: true });

  const r2 = parseAnitomy('12Fin.mkv');
  assert.equal(r2.title, '');
  assert.equal(r2.episode, 12);

  const r3 = parseAnitomy('24完.mkv');
  assert.equal(r3.title, '');
  assert.equal(r3.episode, 24);

  const r4 = parseAnitomy('01v2.mkv');
  assert.equal(r4.title, '');
  assert.equal(r4.episode, 1);
}

// 3. All-bracketed CJK anime
{
  const r = parseAnitomy('[DBD-Raws][大剑][01][1080P][BDRip][HEVC-10bit][FLAC].mkv');
  assert.equal(r.title, '大剑');
  assert.equal(r.releaseGroup, 'DBD-Raws');
  assert.equal(r.episode, 1);
  assert.equal(r.resolution, '1080P');
  assert.equal(r.year, undefined);
  assert.equal(r.isSpecial, false);
  assert.equal(r.isCreditBonus, false);
}

// 4. Episode range [01-26] and CJK range folder
{
  const r = parseAnitomy('[Group][Show][01-26][1080p].mkv');
  assert.equal(r.title, 'Show');
  assert.equal(r.releaseGroup, 'Group');
  assert.equal(r.episode, 1);
  assert.equal(r.episodeEnd, 26);
  assert.equal(r.resolution, '1080p');

  const folder = parseAnitomy('[DBD-Raws][大剑][01-26TV全集+特典映像][1080P][BDRip][HEVC-10bit][FLAC]', true);
  assert.equal(folder.title, '大剑');
  assert.equal(folder.releaseGroup, 'DBD-Raws');
  assert.equal(folder.episode, 1);
  assert.equal(folder.episodeEnd, 26);
  assert.equal(folder.resolution, '1080P');
  assert.equal(folder.isSpecial, true);
  assert.equal(folder.isCreditBonus, true);
}

// 5. Credit-bonus / OP / ED / IV02 vs false positives (Ed Wood, The Menu)
{
  const op = parseAnitomy('[Fussoir] Neon Genesis Evangelion - OP [1080P].mkv');
  assert.equal(op.title, 'Neon Genesis Evangelion');
  assert.equal(op.releaseGroup, 'Fussoir');
  assert.equal(op.resolution, '1080P');
  assert.equal(op.isSpecial, true);
  assert.equal(op.isCreditBonus, true);

  const iv = parseAnitomy('[VCB-Studio] Ueno-san wa Bukiyou [IV02][Ma10p_1080p].mkv');
  assert.equal(iv.title, 'Ueno-san wa Bukiyou');
  assert.equal(iv.releaseGroup, 'VCB-Studio');
  assert.equal(iv.resolution, '1080p');
  assert.equal(iv.isSpecial, true);
  assert.equal(iv.isCreditBonus, true);

  const ova = parseAnitomy('[Group] Show [OVA][1080p].mkv');
  assert.equal(ova.title, 'Show');
  assert.equal(ova.isSpecial, true);
  assert.equal(ova.isCreditBonus, false);

  const edWood = parseAnitomy('Ed Wood (1994).mkv');
  assert.equal(edWood.title, 'Ed Wood');
  assert.equal(edWood.year, 1994);
  assert.equal(edWood.isSpecial, false);
  assert.equal(edWood.isCreditBonus, false);

  const theMenu = parseAnitomy('The Menu (2022).mkv');
  assert.equal(theMenu.title, 'The Menu');
  assert.equal(theMenu.year, 2022);
  assert.equal(theMenu.isSpecial, false);
  assert.equal(theMenu.isCreditBonus, false);
}

// 6. CJK title with numeric unit (500天 is NOT an episode)
{
  const r = parseAnitomy('和莎莫的500天 (2009).mkv');
  assert.equal(r.title, '和莎莫的500天');
  assert.equal(r.year, 2009);
  assert.equal(r.episode, undefined);
  assert.equal(r.isSpecial, false);
  assert.equal(r.isCreditBonus, false);
}

// 7. Standard movie and TV releases
{
  const dune = parseAnitomy('Dune Part Two 2024 2160p WEB-DL.mkv');
  assert.equal(dune.title, 'Dune Part Two');
  assert.equal(dune.year, 2024);
  assert.equal(dune.resolution, '2160p');
  assert.equal(dune.episode, undefined);
  assert.equal(dune.isSpecial, false);
  assert.equal(dune.isCreditBonus, false);

  const bb = parseAnitomy('Breaking.Bad.S02E05.720p.mkv');
  assert.equal(bb.title, 'Breaking Bad');
  assert.equal(bb.season, 2);
  assert.equal(bb.episode, 5);
  assert.equal(bb.resolution, '720p');
  assert.equal(bb.year, undefined);
  assert.equal(bb.isSpecial, false);
  assert.equal(bb.isCreditBonus, false);

  const scene = parseAnitomy('Breaking.Bad.S02E05.720p.HDTV.x264-GRP.mkv');
  assert.equal(scene.title, 'Breaking Bad');
  assert.equal(scene.season, 2);
  assert.equal(scene.episode, 5);
  assert.equal(scene.resolution, '720p');
  assert.equal(scene.releaseGroup, 'GRP');

  const spaceOdyssey = parseAnitomy('2001 A Space Odyssey (1968).mkv');
  assert.equal(spaceOdyssey.title, '2001 A Space Odyssey');
  assert.equal(spaceOdyssey.year, 1968);
  assert.equal(spaceOdyssey.episode, undefined);

  const dim720 = parseAnitomy('[Sub] Anime - 05 [1280x720][HEVC].mkv');
  assert.equal(dim720.title, 'Anime');
  assert.equal(dim720.episode, 5);
  assert.equal(dim720.resolution, '1280x720');
  assert.equal(dim720.year, undefined);
  assert.equal(locateEpisode('[Sub] Anime - 05 [1280x720][HEVC].mkv')?.episode, 5);

  const jpBracket = parseAnitomy('[U2-Rip] 天元突破グレンラガン 第15話「私は明日へ向います」(BDrip 1920x1080 H264 FLACx2 ENG-SUB).mkv');
  assert.equal(jpBracket.title, '天元突破グレンラガン');
  assert.equal(jpBracket.episode, 15);
  assert.equal(jpBracket.resolution, '1920x1080');
  assert.equal(jpBracket.year, undefined);
  assert.equal(parseMediaTitle('[U2-Rip] 天元突破グレンラガン 第15話「私は明日へ向います」(BDrip 1920x1080 H264 FLACx2 ENG-SUB).mkv', false).query, '天元突破');
}

// 8. Source contract: pure TS, zero I/O, zero logging, strict ArkTS typing (no `any`), MPL-2.0 citation
{
  const src = readFileSync(new URL('../entry/src/main/ets/media/AnitomyParser.ts', import.meta.url), 'utf8');
  assert.ok(src.includes('https://github.com/erengy/anitomy'), 'must cite upstream Anitomy repository');
  assert.ok(src.includes('MPL-2.0'), 'must cite MPL-2.0 license');
  assert.ok(!/\bany\b/.test(src), 'AnitomyParser must keep strict ArkTS typing without any');
  assert.ok(!/console\.|hilog|recordDiagnostic|Logger|@kit\.|@ohos\./.test(src), 'AnitomyParser must have zero I/O and zero logging');

  const notices = readFileSync(new URL('../THIRD_PARTY_NOTICES.md', import.meta.url), 'utf8');
  assert.ok(notices.includes('Anitomy') && notices.includes('MPL-2.0') && notices.includes('https://github.com/erengy/anitomy'),
    'THIRD_PARTY_NOTICES.md must register Anitomy (MPL-2.0)');
}

console.log('verify-anitomy-parser OK');
