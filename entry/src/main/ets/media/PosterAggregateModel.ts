import { seriesIdentityKey, titleHints } from './TitleHintModel.ts';
import type { TitleHints } from './TitleHintModel.ts';
/** Pure poster-wall episode & movie aggregation logic. No I/O, nothing here is ever logged. */

import { MAX_POSTER_SCAN_DEPTH, MAX_POSTER_SCAN_ENTRIES, naturalCompare } from './FolderBrowseModel.ts';
import type { FolderEntry, FolderView, VideoEntry } from './FolderBrowseModel.ts';
import { extractEpisodeKey, locateEpisode, seasonFromFolderName } from './LocalSubtitleDiscovery.ts';
import type { EpisodeKey } from './LocalSubtitleDiscovery.ts';
import { CREDIT_BONUS_TAG, matchKey, matchSource, parseMediaTitle, SPECIAL_EPISODE_TAG } from './TmdbModel.ts';
import type { ParsedTitle, PosterMatch } from './TmdbModel.ts';

export interface PosterEpisode {
  readonly video: VideoEntry;
  readonly season: number;
  readonly episode: number;
  readonly folderPath: string;
  readonly seasonKnown?: boolean;
  readonly episodeKnown?: boolean;
}

export interface PosterSeason {
  readonly season: number;
  readonly episodes: ReadonlyArray<PosterEpisode>;
}

export interface DeletableTarget {
  readonly path: string;
  readonly name: string;
  readonly directory: boolean;
}

export type PosterGroupKind = 'tv' | 'movie' | 'unrecognized-folder' | 'unrecognized-video';

export interface PosterGroup {
  readonly id: string;
  readonly matchKey: string;
  readonly kind: PosterGroupKind;
  title: string;
  titleQualifier?: string;
  readonly parsed: ParsedTitle;
  readonly badge?: string;
  readonly seasons: ReadonlyArray<PosterSeason>;
  readonly movies?: ReadonlyArray<PosterGroup>;
  readonly video?: VideoEntry;
  readonly folder?: FolderEntry;
  readonly deletableTarget?: DeletableTarget;
}

export type ChildFolderMap = ReadonlyMap<string, FolderView>;

interface UnnumberedEpisode {
  readonly video: VideoEntry;
  readonly season: number;
  readonly folderPath: string;
  readonly seasonKnown: boolean;
}

interface TvBucket {
  readonly key: string;
  readonly title: string;
  readonly parsed: ParsedTitle;
  readonly seasons: Map<number, Array<PosterEpisode>>;
  readonly unnumbered: Array<UnnumberedEpisode>;
  readonly movies: Array<PosterGroup>;
  readonly sourceFolders: Array<FolderEntry>;
  readonly sourceVideos: Array<VideoEntry>;
  readonly bonusItems: Array<PosterVideo>;
  readonly years: Map<number, number>;
  votes: number;
  shared: boolean;
  hasNonBonus: boolean;
}

interface DescendantVideo {
  readonly video: VideoEntry;
  readonly folderPath: string;
  readonly ancestors: ReadonlyArray<string>;
}

interface PosterVideo extends DescendantVideo {
  readonly parsed: ParsedTitle;
  readonly episode: EpisodeKey | undefined;
  readonly special: boolean;
  readonly creditBonus: boolean;
}

interface SeriesVote {
  readonly item: PosterVideo;
  count: number;
}

interface WalkNode {
  readonly folder: FolderEntry;
  readonly ancestors: ReadonlyArray<string>;
}

interface FolderIdentity {
  readonly name: string;
  readonly parsed: ParsedTitle;
}

interface PendingMovie {
  readonly video: VideoEntry;
  readonly folderPath: string;
  readonly ancestors: ReadonlyArray<string>;
  readonly title: string;
  readonly parsed: ParsedTitle;
}

const SPECIAL_DIR: RegExp = /^(?:sp|specials?|ova)$/i;
const EXTRA_DIR: RegExp = /^(?:extras?|featurettes|ncop|nced|menu|scans|cds|subs|字幕)$/i;
const DISC_DIR: RegExp = /^(?:disc|cd)[\s._-]*\d+$/i;
const GENERIC_CONTAINER_DIR: RegExp = /^(?:(?:旧|新)?tv(?:\+剧场版)?|新?剧场版|正片|全集|合集|vol\.?\s*\d*)$/i;
const EPISODE_RANGE_DIR: RegExp = /\d{1,3}\s*[-~]\s*\d{1,3}/;
const SAMPLE: RegExp = /(?:^|[\s._\-[(])sample\.[a-z0-9]+$/i;

const TECH_MARKER: RegExp = /(?:^|[.\s_\-[(])(?:2160p|1080p|720p|480p|4k|uhd|bluray|bdrip|brrip|dvdrip|webrip|web-dl|webdl|hdtv|remux|x26[45]|h26[45]|hevc|av1|ma10p|hi10p|hi444pp|complete)(?![a-z0-9])/i;
const SEASON_EP_PATTERNS: ReadonlyArray<RegExp> = [
  /(?<![a-z0-9])s\d{1,2}\s*[-_.]?\s*e\d{1,3}(?:v\d+)?(?![a-z0-9])/gi,
  /(?<![a-z0-9])(?:ep?|episode)\s*[-_.]?\s*\d{1,3}(?:v\d+)?(?![a-z0-9])/gi,
  /第\s*\d{1,3}\s*[集话話回期]/g,
  /(?<![a-z0-9])s\d{1,2}(?![a-z0-9])/gi,
  /(?<![a-z0-9])season[\s._-]*\d{1,2}(?![a-z0-9])/gi,
  /第\s*[一二三四五六七八九十\d]{1,3}\s*季/g
];
const EXPLICIT_EPISODE_OR_SEASON: RegExp = /(?<![a-z0-9])s\d{1,2}\s*[-_.]?\s*e\d{1,3}(?:v\d+)?(?![a-z0-9])|(?<![a-z0-9])(?:ep?|episode)\s*[-_.]?\s*\d{1,3}(?:v\d+)?(?![a-z0-9])|第\s*\d{1,3}\s*[集话話回期]|(?:^|[\s\-_\[(#])\d{2,3}\.5(?!\d)|#\s*\d{1,3}(?:v\d+)?(?!\d)|(?<![a-z0-9])s\d{1,2}(?![a-z0-9])|(?<![a-z0-9])season[\s._-]*\d{1,2}(?![a-z0-9])|第\s*[一二三四五六七八九十\d]{1,3}\s*季/i;

function normalizeDirPath(dirPath: string): string {
  if (dirPath === '' || dirPath === '/') return '';
  return dirPath.endsWith('/') ? dirPath.slice(0, -1) : dirPath;
}

function tvBucketKey(query: string, year: number | undefined): string {
  return year !== undefined ? `${query}|${year}` : query;
}

function seasonFromNamedFolder(name: string): number | undefined {
  const bare: number | undefined = seasonFromFolderName(name);
  if (bare !== undefined) return bare;
  const sMatch: RegExpExecArray | null = /(?<![a-z0-9])s(\d{1,2})(?![a-z0-9])/i.exec(name);
  if (sMatch !== null) return Number(sMatch[1]);
  const seasonMatch: RegExpExecArray | null = /(?<![a-z0-9])season[\s._-]*(\d{1,2})(?![a-z0-9])/i.exec(name);
  if (seasonMatch !== null) return Number(seasonMatch[1]);
  const cjkMatch: RegExpExecArray | null = /第\s*[一二三四五六七八九十\d]{1,3}\s*季/.exec(name);
  if (cjkMatch !== null) return seasonFromFolderName(cjkMatch[0]);
  return undefined;
}

export function cleanDisplayTitle(name: string, isFolder: boolean, isEpisode: boolean, fallbackQuery: string): string {
  const dot: number = name.lastIndexOf('.');
  const stem: string = !isFolder && dot > 0 && name.length - dot <= 5 ? name.slice(0, dot) : name;
  const specialIndex: number = !isFolder && isEpisode ? name.search(SPECIAL_EPISODE_TAG) : -1;
  const episodeIndex: number | undefined = specialIndex >= 0 ? specialIndex :
    !isFolder && isEpisode ? locateEpisode(name)?.index : undefined;
  let cut: string = episodeIndex === undefined ? stem : stem.slice(0, episodeIndex);
  const years: Array<RegExpMatchArray> = Array.from(cut.matchAll(/(?<![0-9a-z])(?:19|20)\d{2}(?![0-9a-z])/gi));
  const lastYear: RegExpMatchArray | undefined = years.filter((m: RegExpMatchArray): boolean => (m.index ?? 0) > 0).pop();
  if (lastYear !== undefined) {
    cut = cut.slice(0, lastYear.index);
  }
  const marker: number = cut.search(TECH_MARKER);
  if (marker >= 0) {
    cut = cut.slice(0, marker);
  }
  let cleaned: string = cut
    .replace(/\[[^\]]*\]/g, ' ')
    .replace(/【[^】]*】/g, ' ')
    .replace(/\([^)]*\)/g, ' ')
    .replace(/[\(\[【][^)\]}]*$/g, ' ');
  let strippedTag: boolean = false;
  for (const pattern of SEASON_EP_PATTERNS) {
    const next: string = cleaned.replace(pattern, ' ');
    if (next !== cleaned) {
      strippedTag = true;
      cleaned = next;
    }
  }
  if (isEpisode) {
    cleaned = cleaned.replace(/(?<![a-z0-9])(?:part|cour)[\s._-]*\d{1,2}(?![a-z0-9])/gi, ' ');
    if (!strippedTag) {
      cleaned = cleaned.replace(/(?:^|[\s._\-]+)#?\s*\d{1,3}(?:\.5)?(?:v\d+)?\s*$/i, ' ');
    }
  }
  cleaned = cleaned
    .replace(/[._]+/g, ' ')
    .replace(/\s+/g, ' ')
    .replace(/^[\s\-–—_|]+|[\s\-–—_|]+$/g, '');
  return cleaned.length > 0 ? cleaned : fallbackQuery;
}

function asTvParsed(parsed: ParsedTitle): ParsedTitle {
  return parsed.isEpisode ? parsed : { query: parsed.query, year: parsed.year, isEpisode: true };
}

function ensureTvBucket(
  buckets: Map<string, TvBucket>,
  key: string,
  title: string,
  parsed: ParsedTitle
): TvBucket {
  const existing: TvBucket | undefined = buckets.get(key);
  if (existing !== undefined) return existing;
  const created: TvBucket = {
    key,
    title,
    parsed: asTvParsed(parsed),
    seasons: new Map<number, Array<PosterEpisode>>(),
    unnumbered: [],
    movies: [],
    sourceFolders: [],
    sourceVideos: [],
    bonusItems: [],
    years: new Map<number, number>(),
    votes: 0,
    shared: false,
    hasNonBonus: false
  };
  buckets.set(key, created);
  return created;
}

function pushSeasonEpisode(bucket: TvBucket, ep: PosterEpisode): void {
  let list: Array<PosterEpisode> | undefined = bucket.seasons.get(ep.season);
  if (list === undefined) {
    list = [];
    bucket.seasons.set(ep.season, list);
  }
  list.push(ep);
}

function mergeTvBucket(target: TvBucket, part: TvBucket, ordinal?: number): void {
  target.sourceFolders.push(...part.sourceFolders);
  target.sourceVideos.push(...part.sourceVideos);
  target.bonusItems.push(...part.bonusItems);
  target.movies.push(...part.movies);
  target.shared = target.shared || part.shared;
  target.hasNonBonus = target.hasNonBonus || part.hasNonBonus;
  target.votes += part.votes;
  part.years.forEach((count: number, year: number): void => {
    target.years.set(year, (target.years.get(year) ?? 0) + count);
  });
  for (const item of part.unnumbered) {
    const season: number = ordinal === undefined || item.season !== 1 ? item.season :
      seasonFromAncestors(item.folderPath.split('/')) ?? ordinal;
    target.unnumbered.push({ video: item.video, folderPath: item.folderPath, season,
      seasonKnown: item.seasonKnown || ordinal !== undefined });
  }
  part.seasons.forEach((episodes: Array<PosterEpisode>): void => {
    for (const ep of episodes) {
      const season: number = ordinal === undefined || ep.season !== 1 ? ep.season :
        extractEpisodeKey(ep.video.name)?.season ?? seasonFromAncestors(ep.folderPath.split('/')) ?? ordinal;
      pushSeasonEpisode(target, { video: ep.video, episode: ep.episode, folderPath: ep.folderPath, season,
        seasonKnown: ep.seasonKnown || ordinal !== undefined, episodeKnown: ep.episodeKnown });
    }
  });
}

const ROMAN_SEASONS: ReadonlyArray<string> = ['i', 'ii', 'iii', 'iv', 'v', 'vi', 'vii', 'viii', 'ix', 'x'];

/** A standalone Roman numeral can belong to the actual title. Siblings corroborate season numbering. */
function mergeRomanSeasons(buckets: Map<string, TvBucket>): void {
  const variants: Map<string, Array<TvBucket>> = new Map<string, Array<TvBucket>>();
  buckets.forEach((part: TvBucket): void => {
    const variant: string | undefined = part.parsed.hints?.variant;
    if (!variant?.startsWith('roman:')) return;
    const key: string = seriesIdentityKey(part.parsed.query, part.parsed.year, { country: part.parsed.hints?.country },
      part.parsed.qualifiedRoot);
    const siblings: Array<TvBucket> = variants.get(key) ?? [];
    siblings.push(part);
    variants.set(key, siblings);
  });

  variants.forEach((siblings: Array<TvBucket>, key: string): void => {
    const first: TvBucket = siblings[0];
    const existing: TvBucket | undefined = buckets.get(key);
    if (existing === undefined && siblings.length < 2) return;
    const query: string = first.parsed.query;
    const hints: TitleHints = { year: first.parsed.year, country: first.parsed.hints?.country,
      isAnime: first.parsed.hints?.isAnime, languageHint: first.parsed.hints?.languageHint };
    const target: TvBucket = existing ?? ensureTvBucket(buckets, key, first.title.replace(/\s+[ivx]+$/i, ''),
      { query, year: first.parsed.year, hints, isEpisode: true, qualifiedRoot: first.parsed.qualifiedRoot });
    for (const part of siblings) {
      const ordinal: number = ROMAN_SEASONS.indexOf(part.parsed.hints?.variant?.slice(6) ?? '') + 1;
      mergeTvBucket(target, part, ordinal);
      buckets.delete(part.key);
    }
  });
}

function addSingleEpisode(
  bucket: TvBucket,
  video: VideoEntry,
  folderPath: string,
  epKey: EpisodeKey | undefined,
  fallbackSeason: number | undefined
): void {
  if (epKey !== undefined) {
    const season: number | undefined = fallbackSeason === 0 ? 0 : epKey.season ?? fallbackSeason;
    pushSeasonEpisode(bucket, { video, season: season ?? 1, episode: epKey.episode, folderPath, seasonKnown: season !== undefined });
  } else {
    const season: number | undefined = fallbackSeason === 0 ? 0 : seasonFromNamedFolder(video.name) ?? fallbackSeason;
    bucket.unnumbered.push({ video, season: season ?? 1, folderPath, seasonKnown: season !== undefined });
  }
}

function seasonFromAncestors(ancestors: ReadonlyArray<string>): number | undefined {
  if (ancestors.some((name: string): boolean => SPECIAL_DIR.test(name))) return 0;
  for (let i: number = ancestors.length - 1; i >= 0; i -= 1) {
    const season: number | undefined = seasonFromNamedFolder(ancestors[i]);
    if (season !== undefined) return season;
  }
  return undefined;
}

function parseFolderName(name: string): ParsedTitle {
  const stripped: string = name.replace(/第\s*[一二三四五六七八九十\d]{1,3}\s*季/g, ' ');
  return parseMediaTitle(stripped, true);
}

function nearestMeaningfulAncestor(ancestors: ReadonlyArray<string>, query: string = ''): FolderIdentity | undefined {
  for (let i: number = ancestors.length - 1; i >= 0; i -= 1) {
    const name: string = ancestors[i];
    if (seasonFromFolderName(name) !== undefined || SPECIAL_DIR.test(name) || DISC_DIR.test(name) ||
      EXTRA_DIR.test(name) || GENERIC_CONTAINER_DIR.test(name.trim())) continue;
    const parsed: ParsedTitle = parseFolderName(name);
    if (parsed.query.length > 0 &&
      (query === '' || parsed.query.replace(/ /g, '') === query.replace(/ /g, ''))) {
      return { name, parsed };
    }
  }
  return undefined;
}

function isDescendantEpisode(
  video: VideoEntry,
  vp: ParsedTitle,
  epKey: EpisodeKey | undefined,
  immediateFolder: string,
  ancestorSeason: number | undefined,
  folderHasMultipleVideos: boolean
): boolean {
  if (EXPLICIT_EPISODE_OR_SEASON.test(video.name)) return true;
  if (epKey === undefined && !vp.isEpisode) return false;
  if (vp.query.length === 0) return true;
  if (ancestorSeason !== undefined) return true;
  const sameNumberInFolder: boolean = !folderHasMultipleVideos &&
    immediateFolder.length > 0 &&
    !EPISODE_RANGE_DIR.test(immediateFolder) &&
    extractEpisodeKey(`${immediateFolder}.`)?.episode === epKey?.episode;
  return vp.year === undefined && !sameNumberInFolder;
}

export function folderHasVideos(folderPath: string, children: ChildFolderMap): boolean | undefined {
  if (!children.has(folderPath)) return undefined;
  const visited: Set<string> = new Set<string>();
  const queue: Array<string> = [folderPath];
  visited.add(folderPath);
  let hasUnscanned: boolean = false;
  let head: number = 0;

  while (head < queue.length) {
    const currentPath: string = queue[head++];
    const view: FolderView | undefined = children.get(currentPath);
    if (view === undefined) {
      hasUnscanned = true;
      continue;
    }
    if (view.videos.length > 0) {
      return true;
    }
    for (const sub of view.folders) {
      if (!visited.has(sub.path)) {
        visited.add(sub.path);
        queue.push(sub.path);
      }
    }
  }
  return hasUnscanned ? undefined : false;
}

function collectDescendantVideos(
  parents: ReadonlyArray<string>,
  topFolder: FolderEntry,
  children: ChildFolderMap
): Array<DescendantVideo> | undefined {
  const collected: Array<DescendantVideo> = [];
  const visited: Set<string> = new Set<string>();
  const baseAncestors: Array<string> = [...parents, topFolder.name];
  const queue: Array<WalkNode> = [{ folder: topFolder, ancestors: baseAncestors }];
  visited.add(topFolder.path);

  let head: number = 0;
  while (head < queue.length) {
    const node: WalkNode = queue[head++];
    const view: FolderView | undefined = children.get(node.folder.path);
    // shortcut: leave incomplete or oversized subtrees as folder cards.
    const depth: number = node.ancestors.length - parents.length;
    if (view === undefined || depth > MAX_POSTER_SCAN_DEPTH ||
      view.videos.length + view.folders.length > MAX_POSTER_SCAN_ENTRIES) return undefined;
    for (const v of view.videos) {
      if (SAMPLE.test(v.name)) continue;
      collected.push({
        video: v,
        folderPath: node.folder.path,
        ancestors: node.ancestors
      });
    }
    for (const sub of view.folders) {
      if (!EXTRA_DIR.test(sub.name) && !visited.has(sub.path)) {
        visited.add(sub.path);
        const nextAncestors: Array<string> = node.ancestors.slice();
        nextAncestors.push(sub.name);
        queue.push({ folder: sub, ancestors: nextAncestors });
      }
    }
  }
  return collected;
}

// A later regular season corroborates the default season of an unmarked first series.
function confirmFirstSeason(episodes: Array<PosterEpisode>): void {
  for (let i = 0; i < episodes.length; i++) {
    const ep: PosterEpisode = episodes[i];
    if (ep.seasonKnown === false) {
      episodes[i] = { video: ep.video, episode: ep.episode, folderPath: ep.folderPath,
        season: 1, seasonKnown: true, episodeKnown: ep.episodeKnown };
    }
  }
}

function finalizeTvBucket(
  sourceKind: 'local' | 'server',
  rootId: string,
  normDir: string,
  bucket: TvBucket
): PosterGroup {
  if (bucket.unnumbered.length > 0) {
    const maxPerSeason: Map<number, number> = new Map<number, number>();
    bucket.seasons.forEach((eps: Array<PosterEpisode>, season: number): void => {
      let maxEp: number = 0;
      for (const ep of eps) {
        if (ep.episode > maxEp) maxEp = ep.episode;
      }
      maxPerSeason.set(season, maxEp);
    });
    const sortedUnnumbered: Array<UnnumberedEpisode> = bucket.unnumbered.slice().sort(
      (a: UnnumberedEpisode, b: UnnumberedEpisode): number => naturalCompare(a.video.name, b.video.name)
    );
    for (const item of sortedUnnumbered) {
      const nextEp: number = (maxPerSeason.get(item.season) ?? 0) + 1;
      maxPerSeason.set(item.season, nextEp);
      pushSeasonEpisode(bucket, {
        video: item.video,
        season: item.season,
        episode: nextEp,
        folderPath: item.folderPath,
        seasonKnown: item.seasonKnown,
        episodeKnown: false
      });
    }
  }

  const seasonNumbers: Array<number> = Array.from(bucket.seasons.keys()).sort((a: number, b: number): number => a - b);
  const seasons: Array<PosterSeason> = [];
  let totalEpisodes: number = 0;
  for (const seasonNumber of seasonNumbers) {
    const eps: Array<PosterEpisode> = (bucket.seasons.get(seasonNumber) ?? []).slice().sort(
      (a: PosterEpisode, b: PosterEpisode): number => {
        if (a.episode !== b.episode) return a.episode - b.episode;
        return naturalCompare(a.video.name, b.video.name);
      }
    ).filter((ep: PosterEpisode, i: number, all: Array<PosterEpisode>): boolean =>
      i === 0 || all[i - 1].episode !== ep.episode);
    if (seasonNumber === 1 && seasonNumbers.some((n: number): boolean => n > 1)) {
      confirmFirstSeason(eps);
    }
    totalEpisodes += eps.length;
    seasons.push({ season: seasonNumber, episodes: eps });
  }

  let deletableTarget: DeletableTarget | undefined = undefined;
  let folder: FolderEntry | undefined = undefined;
  const movies: Array<PosterGroup> | undefined = bucket.movies.length > 0
    ? bucket.movies.slice().sort((a: PosterGroup, b: PosterGroup): number => naturalCompare(a.title, b.title))
    : undefined;
  if (movies === undefined && !bucket.shared && bucket.sourceFolders.length === 1 && bucket.sourceVideos.length === 0) {
    const onlyFolder: FolderEntry = bucket.sourceFolders[0];
    folder = onlyFolder;
    deletableTarget = { path: onlyFolder.path, name: onlyFolder.name, directory: true };
  } else if (movies === undefined && !bucket.shared && bucket.sourceFolders.length === 0 && bucket.sourceVideos.length === 1) {
    const onlyVideo: VideoEntry = bucket.sourceVideos[0];
    deletableTarget = { path: onlyVideo.relativePath, name: onlyVideo.name, directory: false };
  }

  let year: number | undefined = bucket.parsed.year;
  if (year === undefined) {
    bucket.years.forEach((count: number, candidate: number): void => {
      if (count * 2 > bucket.votes) year = candidate;
    });
  }
  const hints: TitleHints = { year, country: bucket.parsed.hints?.country, variant: bucket.parsed.hints?.variant,
    languageHint: bucket.parsed.hints?.languageHint, isAnime: bucket.parsed.hints?.isAnime,
    localSeasons: seasons.filter((s: PosterSeason): boolean => s.season > 0).length, localEpisodes: totalEpisodes - (seasons.find((s: PosterSeason): boolean => s.season === 0)?.episodes.length ?? 0) };
  const identity: string = seriesIdentityKey(bucket.parsed.query, year, hints, bucket.parsed.qualifiedRoot);
  const key: string = matchKey(sourceKind, rootId, `${normDir}|tv|${identity}`);
  return {
    id: folder === undefined ? `tv:${key}` : matchKey(sourceKind, rootId, folder.path),
    matchKey: key,
    kind: 'tv',
    title: bucket.title,
    parsed: { query: bucket.parsed.query, year, isEpisode: true, hints, qualifiedRoot: bucket.parsed.qualifiedRoot, identityKey: `tv|${identity}` },
    badge: `${totalEpisodes} 集`,
    seasons,
    movies,
    folder,
    deletableTarget
  };
}

function makeMovieGroup(
  sourceKind: 'local' | 'server',
  rootId: string,
  entryPath: string,
  title: string,
  parsed: ParsedTitle,
  video: VideoEntry,
  deletableTarget: DeletableTarget,
  folder?: FolderEntry
): PosterGroup {
  const key: string = matchKey(sourceKind, rootId, entryPath);
  return {
    id: key,
    matchKey: key,
    kind: 'movie',
    title,
    parsed,
    seasons: [],
    video,
    folder,
    deletableTarget
  };
}

function makeUnrecognizedFolder(sourceKind: 'local' | 'server', rootId: string, folder: FolderEntry): PosterGroup {
  const key: string = matchKey(sourceKind, rootId, folder.path);
  return {
    id: key,
    matchKey: key,
    kind: 'unrecognized-folder',
    title: folder.name,
    parsed: parseMediaTitle(folder.name, true),
    seasons: [],
    folder,
    deletableTarget: { path: folder.path, name: folder.name, directory: true }
  };
}

function makeUnrecognizedVideo(sourceKind: 'local' | 'server', rootId: string, video: VideoEntry, parsed: ParsedTitle): PosterGroup {
  const key: string = matchKey(sourceKind, rootId, video.relativePath);
  return {
    id: key,
    matchKey: key,
    kind: 'unrecognized-video',
    title: video.name,
    parsed,
    seasons: [],
    video,
    deletableTarget: { path: video.relativePath, name: video.name, directory: false }
  };
}

function groupPriority(kind: PosterGroupKind): number {
  if (kind === 'tv' || kind === 'movie') return 0;
  if (kind === 'unrecognized-folder') return 1;
  return 2;
}

function parsePosterVideo(item: DescendantVideo): PosterVideo {
  const creditBonus: boolean = CREDIT_BONUS_TAG.test(item.video.name);
  const special: boolean = creditBonus || SPECIAL_EPISODE_TAG.test(item.video.name);
  const parsed: ParsedTitle = parseMediaTitle(item.video.name, false);
  return {
    video: item.video, folderPath: item.folderPath, ancestors: item.ancestors, special, creditBonus,
    parsed, episode: special ? undefined : extractEpisodeKey(item.video.name)
  };
}

function majorityByFolder(items: ReadonlyArray<PosterVideo>): Map<string, PosterVideo> {
  const byFolder: Map<string, Map<string, SeriesVote>> = new Map<string, Map<string, SeriesVote>>();
  for (const item of items) {
    const query: string = item.parsed.query;
    if (!item.parsed.isEpisode || item.creditBonus || query.length === 0) continue;
    let votes: Map<string, SeriesVote> | undefined = byFolder.get(item.folderPath);
    if (votes === undefined) {
      votes = new Map<string, SeriesVote>();
      byFolder.set(item.folderPath, votes);
    }
    const vote: SeriesVote | undefined = votes.get(query);
    if (vote === undefined) votes.set(query, { item, count: 1 });
    else vote.count++;
  }
  const result: Map<string, PosterVideo> = new Map<string, PosterVideo>();
  byFolder.forEach((votes: Map<string, SeriesVote>, path: string): void => {
    let total: number = 0;
    votes.forEach((vote: SeriesVote): void => { total += vote.count; });
    votes.forEach((vote: SeriesVote): void => {
      if (vote.count * 2 > total) result.set(path, vote.item);
    });
  });
  return result;
}

function recordEpisode(
  buckets: Map<string, TvBucket>,
  item: PosterVideo,
  parsed: ParsedTitle,
  epKey: EpisodeKey | undefined,
  majority: PosterVideo | undefined
): TvBucket | undefined {
  const query: string = parsed.query || majority?.parsed.query || '';
  const ancestor: FolderIdentity | undefined = nearestMeaningfulAncestor(item.ancestors, query);
  const nearest: FolderIdentity | undefined = ancestor ?? nearestMeaningfulAncestor(item.ancestors);
  const qualifiedRoot: FolderIdentity | undefined = ancestor === undefined && query.length > 0 &&
    nearest?.parsed.query.startsWith(query + ' ') ? nearest : undefined;
  const root: FolderIdentity | undefined = ancestor ?? qualifiedRoot;
  const inherited: TitleHints = titleHints(item.video.name, root === undefined ? [] : [root.name]);
  const identity: ParsedTitle = { query: ancestor?.parsed.query ?? query,
    year: root?.parsed.year ?? parsed.year, hints: inherited, isEpisode: true, qualifiedRoot: qualifiedRoot?.parsed.query };
  if (identity.query.length === 0) return undefined;
  const title: string = root !== undefined
    ? cleanDisplayTitle(root.name, true, true, identity.query)
    : cleanDisplayTitle(parsed.query.length === 0 ? majority?.video.name ?? item.video.name : item.video.name,
      false, true, identity.query);
  const key: string = seriesIdentityKey(identity.query, identity.year, identity.hints, identity.qualifiedRoot);
  const bucket: TvBucket = ensureTvBucket(buckets, key, title, identity);
  if (item.creditBonus) bucket.bonusItems.push(item);
  else bucket.hasNonBonus = true;
  bucket.votes++;
  if (parsed.year !== undefined) bucket.years.set(parsed.year, (bucket.years.get(parsed.year) ?? 0) + 1);
  addSingleEpisode(bucket, item.video, item.folderPath, epKey, item.special ? 0 : seasonFromAncestors(item.ancestors));
  return bucket;
}

function processChildFolder(
  sourceKind: 'local' | 'server',
  rootId: string,
  parents: ReadonlyArray<string>,
  f: FolderEntry,
  children: ChildFolderMap,
  buckets: Map<string, TvBucket>,
  others: Array<PosterGroup>
): void {
  if (sourceKind === 'server' && folderHasVideos(f.path, children) === false) return;
  const collected: Array<DescendantVideo> | undefined = EXTRA_DIR.test(f.name)
    ? undefined : collectDescendantVideos(parents, f, children);
  const series: Map<string, TvBucket> = new Map<string, TvBucket>();
  const movies: Array<PendingMovie> = [];
  const unmatched: Array<PosterVideo> = [];
  const items: Array<PosterVideo> = (collected ?? []).map(parsePosterVideo);
  const majorities: Map<string, PosterVideo> = majorityByFolder(items);
  const folderVideoCounts: Map<string, number> = new Map<string, number>();
  for (const item of items) {
    folderVideoCounts.set(item.folderPath, (folderVideoCounts.get(item.folderPath) ?? 0) + 1);
  }
  for (const item of items) {
    const parsed: ParsedTitle = item.parsed;
    const epKey: EpisodeKey | undefined = item.episode;
    const season: number | undefined = seasonFromAncestors(item.ancestors);
    const folderHasMultipleVideos: boolean = (folderVideoCounts.get(item.folderPath) ?? 0) > 1;
    if (item.special || isDescendantEpisode(item.video, parsed, epKey, item.ancestors[item.ancestors.length - 1], season,
      folderHasMultipleVideos) || (season !== undefined && season === 0)) {
      const identity: ParsedTitle = season === 0 && epKey === undefined
        ? { query: '', isEpisode: true } : parsed;
      if (recordEpisode(series, item, identity, epKey, majorities.get(item.folderPath)) === undefined) unmatched.push(item);
    } else if (parsed.query.length > 0) {
      const year: number | undefined = parsed.year ?? nearestMeaningfulAncestor(item.ancestors, parsed.query)?.parsed.year;
      movies.push({
        video: item.video,
        folderPath: item.folderPath,
        ancestors: item.ancestors,
        title: cleanDisplayTitle(item.video.name, false, false, parsed.query),
        parsed: { query: parsed.query, year, isEpisode: false, hints: parsed.hints }
      });
    } else {
      unmatched.push(item);
    }
  }

  series.forEach((part: TvBucket, key: string): void => {
    if (!part.hasNonBonus) {
      for (const item of part.bonusItems) unmatched.push(item);
      series.delete(key);
    }
  });

  const seriesByQuery: Map<string, TvBucket> = new Map<string, TvBucket>();
  series.forEach((part: TvBucket): void => {
    if (!seriesByQuery.has(part.parsed.query)) seriesByQuery.set(part.parsed.query, part);
  });
  let soleFolderSeries: TvBucket | undefined = undefined;
  if (series.size === 1) {
    const folderQuery: string = parseFolderName(f.name).query;
    series.forEach((part: TvBucket): void => {
      if (folderQuery.length > 0 && part.parsed.query === folderQuery) soleFolderSeries = part;
    });
  }

  const remainingMovies: Array<PendingMovie> = [];
  for (const movie of movies) {
    const isTheatricalName: boolean = THEATRICAL_MOVIE_MARKER.test(movie.video.name);
    const matchedSeries: TvBucket | undefined = seriesByQuery.get(movie.parsed.query);
    if (matchedSeries !== undefined && !isTheatricalName &&
      !(movie.parsed.year === undefined && series.has(seriesIdentityKey(movie.parsed.query, undefined, movie.parsed.hints)))) {
      addSingleEpisode(matchedSeries, movie.video, movie.folderPath, undefined, 0);
      continue;
    }
    const inTheatricalDir: boolean = movie.ancestors.slice(parents.length + 1)
      .some((name: string): boolean => THEATRICAL_MOVIE_DIR.test(name.trim()));
    if (soleFolderSeries !== undefined && (isTheatricalName || inTheatricalDir)) {
      (soleFolderSeries as TvBucket).movies.push(makeMovieGroup(
        sourceKind, rootId, movie.video.relativePath, movie.title, movie.parsed, movie.video,
        { path: movie.video.relativePath, name: movie.video.name, directory: false }
      ));
      continue;
    }
    remainingMovies.push(movie);
  }

  const workCount: number = series.size + remainingMovies.length;
  if (workCount === 0) {
    others.push(makeUnrecognizedFolder(sourceKind, rootId, f));
    return;
  }

  const exclusive: boolean = workCount === 1 && unmatched.length === 0;
  series.forEach((part: TvBucket): void => {
    const bucket: TvBucket = ensureTvBucket(buckets, part.key, part.title, part.parsed);
    if (exclusive) bucket.sourceFolders.push(f);
    else bucket.shared = true;
    mergeTvBucket(bucket, part);
  });
  for (const movie of remainingMovies) {
    // An unnumbered file with the same title as a series in this subtree has no independent film identity.
    if (movie.parsed.year === undefined && series.has(seriesIdentityKey(movie.parsed.query, undefined, movie.parsed.hints))) {
      others.push(makeUnrecognizedVideo(sourceKind, rootId, movie.video, movie.parsed));
      continue;
    }
    const path: string = exclusive ? f.path : movie.video.relativePath;
    const name: string = exclusive ? f.name : movie.video.name;
    others.push(makeMovieGroup(sourceKind, rootId, path, movie.title, movie.parsed, movie.video,
      { path, name, directory: exclusive }, exclusive ? f : undefined));
  }
  for (const item of unmatched) others.push(makeUnrecognizedVideo(sourceKind, rootId, item.video, item.parsed));
}

/**
 * Aggregates a folder listing and its child folder views into TV series, movies, and unrecognized entries.
 */
export function aggregatePosterWall(
  sourceKind: 'local' | 'server',
  rootId: string,
  dirPath: string,
  view: FolderView,
  children: ChildFolderMap
): Array<PosterGroup> {
  const normDir: string = normalizeDirPath(dirPath);
  const parents: Array<string> = normDir.split('/').filter((name: string): boolean => name.length > 0);
  const buckets: Map<string, TvBucket> = new Map<string, TvBucket>();
  const others: Array<PosterGroup> = [];

  const items: Array<PosterVideo> = parents.some((name: string): boolean => EXTRA_DIR.test(name)) ? [] :
    view.videos.filter((v: VideoEntry): boolean => !SAMPLE.test(v.name)).map((v: VideoEntry): PosterVideo =>
      parsePosterVideo({ video: v, folderPath: normDir || '/', ancestors: parents }));
  const majorities: Map<string, PosterVideo> = majorityByFolder(items);
  const specials: boolean = parents.some((name: string): boolean => SPECIAL_DIR.test(name));
  for (const item of items) {
    const v: VideoEntry = item.video;
    const parsed: ParsedTitle = item.parsed;
    if (parsed.isEpisode || specials) {
      const identity: ParsedTitle = specials && item.episode === undefined ? { query: '', isEpisode: true } : parsed;
      const bucket: TvBucket | undefined = recordEpisode(buckets, item, identity, item.episode, majorities.get(item.folderPath));
      if (bucket === undefined) others.push(makeUnrecognizedVideo(sourceKind, rootId, v, parsed));
      else bucket.sourceVideos.push(v);
    } else if (parsed.query.length === 0) {
      others.push(makeUnrecognizedVideo(sourceKind, rootId, v, parsed));
    } else {
      others.push(makeMovieGroup(sourceKind, rootId, v.relativePath,
        cleanDisplayTitle(v.name, false, false, parsed.query), parsed, v,
        { path: v.relativePath, name: v.name, directory: false }));
    }
  }
  for (const f of view.folders) {
    processChildFolder(sourceKind, rootId, parents, f, children, buckets, others);
  }

  // Unmarked episodes join a single compatible year, but never bridge two explicit editions.
  const dated: Map<string, Array<TvBucket>> = new Map<string, Array<TvBucket>>();
  buckets.forEach((bucket: TvBucket): void => {
    if (bucket.parsed.year === undefined) return;
    const key: string = seriesIdentityKey(bucket.parsed.query, undefined, bucket.parsed.hints, bucket.parsed.qualifiedRoot);
    const entries: Array<TvBucket> = dated.get(key) ?? [];
    entries.push(bucket);
    dated.set(key, entries);
  });
  dated.forEach((entries: Array<TvBucket>, key: string): void => {
    const undated: TvBucket | undefined = buckets.get(key);
    if (entries.length === 1 && undated !== undefined) {
      mergeTvBucket(undated, entries[0]);
      buckets.delete(entries[0].key);
    }
  });
  mergeRomanSeasons(buckets);
  buckets.forEach((bucket: TvBucket, key: string): void => {
    if (!bucket.hasNonBonus) {
      for (const item of bucket.bonusItems) {
        others.push(makeUnrecognizedVideo(sourceKind, rootId, item.video, item.parsed));
      }
      buckets.delete(key);
    }
  });
  attachRelatedMovies(buckets, others);

  const out: Array<PosterGroup> = [];
  buckets.forEach((bucket: TvBucket): void => {
    out.push(finalizeTvBucket(sourceKind, rootId, normDir, bucket));
  });
  for (const item of others) {
    out.push(item);
  }

  const titleCounts: Map<string, number> = new Map<string, number>();
  for (const group of out) {
    if (group.kind === 'tv') titleCounts.set(group.parsed.query, (titleCounts.get(group.parsed.query) ?? 0) + 1);
  }
  for (const group of out) {
    if (group.kind !== 'tv' || (titleCounts.get(group.parsed.query) ?? 0) < 2) continue;
    const hint: string | undefined = group.parsed.hints?.variant === 'brotherhood' ? 'FA' :
      group.parsed.hints?.variant ?? group.parsed.hints?.country;
    const label: string = hint === 'US' ? '美版' : hint === 'GB' ? '英版' :
      hint?.startsWith('roman:') ? hint.slice(6).toUpperCase() : hint ?? `${group.parsed.year ?? ''}`;
    if (label !== '') {
      group.titleQualifier = label;
      if (!group.title.toLowerCase().includes(label.toLowerCase())) group.title += `（${label}）`;
    }
  }

  out.sort((a: PosterGroup, b: PosterGroup): number => {
    const prioDiff: number = groupPriority(a.kind) - groupPriority(b.kind);
    if (prioDiff !== 0) return prioDiff;
    const titleDiff: number = naturalCompare(a.title, b.title);
    if (titleDiff !== 0) return titleDiff;
    const kindDiff: number = a.kind.localeCompare(b.kind);
    if (kindDiff !== 0) return kindDiff;
    return a.id.localeCompare(b.id);
  });

  return out;
}

const THEATRICAL_MOVIE_MARKER: RegExp = /(?:^|[\s._\-[(])(?:gekijouban|the[\s._-]+movie|movie|film)(?![a-z0-9])|新?剧场版|电影版/i;
const THEATRICAL_MOVIE_DIR: RegExp = /^(?:新?剧场版|电影版)$/i;
const MOVIE_MARKER: RegExp = /(?:^|\s)(?:gekijouban|the\s+movie|movie|film|ova)(?=\s|$)|新?剧场版|电影版/gi;

function stripMovieMarker(query: string): string | undefined {
  const replaced: string = query.replace(MOVIE_MARKER, ' ').replace(/\s+/g, ' ').trim();
  return replaced !== query && replaced.length > 0 ? replaced : undefined;
}

function attachRelatedMovies(buckets: Map<string, TvBucket>, others: Array<PosterGroup>): void {
  if (buckets.size === 0 || others.length === 0) return;
  let write: number = 0;
  for (let i: number = 0; i < others.length; i++) {
    const item: PosterGroup = others[i];
    const stripped: string | undefined = item.kind === 'movie' ? stripMovieMarker(item.parsed.query) : undefined;
    let best: TvBucket | undefined = undefined;
    if (stripped !== undefined) {
      buckets.forEach((bucket: TvBucket): void => {
        const q: string = bucket.parsed.query;
        if (q.length < 3) return;
        if (stripped !== q && !stripped.startsWith(`${q} `)) return;
        if (best === undefined || q.length > best.parsed.query.length) best = bucket;
      });
    }
    if (best !== undefined) {
      (best as TvBucket).movies.push(item);
    } else {
      others[write++] = item;
    }
  }
  others.length = write;
}

function countGroupEpisodes(group: PosterGroup): number {
  let total: number = 0;
  for (const season of group.seasons) total += season.episodes.length;
  return total;
}

function mergeTvCluster(cluster: ReadonlyArray<PosterGroup>): PosterGroup {
  let primary: PosterGroup = cluster[0];
  let bestCount: number = countGroupEpisodes(primary);
  for (let i: number = 1; i < cluster.length; i++) {
    const count: number = countGroupEpisodes(cluster[i]);
    if (count > bestCount) {
      bestCount = count;
      primary = cluster[i];
    }
  }

  const seasonMap: Map<number, Array<PosterEpisode>> = new Map<number, Array<PosterEpisode>>();
  const movieKeys: Set<string> = new Set<string>();
  const movies: Array<PosterGroup> = [];

  for (const group of cluster) {
    for (const season of group.seasons) {
      let list: Array<PosterEpisode> | undefined = seasonMap.get(season.season);
      if (list === undefined) {
        list = [];
        seasonMap.set(season.season, list);
      }
      for (const ep of season.episodes) list.push(ep);
    }
    if (group.movies !== undefined) {
      for (const movie of group.movies) {
        if (!movieKeys.has(movie.matchKey)) {
          movieKeys.add(movie.matchKey);
          movies.push(movie);
        }
      }
    }
  }

  const seasonNumbers: Array<number> = Array.from(seasonMap.keys()).sort((a: number, b: number): number => a - b);
  const seasons: Array<PosterSeason> = [];
  let totalEpisodes: number = 0;
  for (const seasonNumber of seasonNumbers) {
    const eps: Array<PosterEpisode> = (seasonMap.get(seasonNumber) ?? []).slice().sort(
      (a: PosterEpisode, b: PosterEpisode): number => {
        if (a.episode !== b.episode) return a.episode - b.episode;
        return naturalCompare(a.video.name, b.video.name);
      }
    ).filter((ep: PosterEpisode, i: number, all: Array<PosterEpisode>): boolean =>
      i === 0 || all[i - 1].episode !== ep.episode);
    if (seasonNumber === 1 && seasonNumbers.some((n: number): boolean => n > 1)) {
      confirmFirstSeason(eps);
    }
    totalEpisodes += eps.length;
    seasons.push({ season: seasonNumber, episodes: eps });
  }

  return {
    id: primary.id,
    matchKey: primary.matchKey,
    kind: 'tv',
    title: primary.title,
    parsed: primary.parsed,
    badge: `${totalEpisodes} 集`,
    seasons,
    movies: movies.length > 0 ? movies : undefined,
    folder: undefined,
    deletableTarget: undefined
  };
}

interface TvCluster {
  readonly groups: Array<PosterGroup>;
  merged: PosterGroup;
}

function hasRegularSeasons(group: PosterGroup): boolean {
  for (const season of group.seasons) {
    if (season.season > 0 && season.episodes.length > 0) return true;
  }
  return false;
}

function collectEpisodeKeys(group: PosterGroup, excludeSpecials: boolean): Set<string> {
  const keys: Set<string> = new Set<string>();
  for (const season of group.seasons) {
    if (excludeSpecials && season.season === 0) continue;
    for (const ep of season.episodes) {
      keys.add(`${season.season}:${ep.episode}`);
    }
  }
  return keys;
}

function episodesOverlapHeavily(a: PosterGroup, b: PosterGroup): boolean {
  const excludeSpecials: boolean = hasRegularSeasons(a) && hasRegularSeasons(b);
  const setA: Set<string> = collectEpisodeKeys(a, excludeSpecials);
  const setB: Set<string> = collectEpisodeKeys(b, excludeSpecials);
  const minCount: number = Math.min(setA.size, setB.size);
  if (minCount === 0) return false;
  let overlapCount: number = 0;
  setA.forEach((key: string): void => {
    if (setB.has(key)) overlapCount++;
  });
  return overlapCount * 2 >= minCount;
}

/** Merges complementary TV groups sharing a TMDB TV ID and deduplicates movie groups sharing a TMDB movie ID. */
export function mergeGroupsByTmdbId(
  groups: ReadonlyArray<PosterGroup>,
  matchOf: (key: string) => PosterMatch | undefined
): Array<PosterGroup> {
  const tvClusters: Map<string, Array<TvCluster>> = new Map<string, Array<TvCluster>>();
  const tvClusterByIndex: Array<TvCluster | undefined> = [];
  const movieKeyByIndex: Array<string | undefined> = [];
  for (let i: number = 0; i < groups.length; i++) {
    const group: PosterGroup = groups[i];
    const match: PosterMatch | undefined = group.kind === 'tv' || group.kind === 'movie'
      ? matchOf(group.matchKey) : undefined;
    if (group.kind === 'tv' && match !== undefined && match.kind === 'tv') {
      movieKeyByIndex.push(undefined);
      const idKey: string = `${matchSource(match)}|${match.id}`;
      let clusters: Array<TvCluster> | undefined = tvClusters.get(idKey);
      if (clusters === undefined) {
        clusters = [];
        tvClusters.set(idKey, clusters);
      }
      let target: TvCluster | undefined = undefined;
      for (const cluster of clusters) {
        const previous: ParsedTitle = cluster.merged.parsed;
        const current: ParsedTitle = group.parsed;
        const conflicts: boolean = (previous.query === current.query && previous.qualifiedRoot !== current.qualifiedRoot) ||
          (previous.year !== undefined && current.year !== undefined && previous.year !== current.year) ||
          (previous.hints?.country !== undefined && current.hints?.country !== undefined && previous.hints.country !== current.hints.country) ||
          (previous.hints?.variant !== current.hints?.variant && previous.query === current.query);
        if (!conflicts && !episodesOverlapHeavily(cluster.merged, group)) {
          target = cluster;
          break;
        }
      }
      if (target !== undefined) {
        target.groups.push(group);
        target.merged = mergeTvCluster(target.groups);
      } else {
        target = { groups: [group], merged: group };
        clusters.push(target);
      }
      tvClusterByIndex.push(target);
    } else if (group.kind === 'movie' && match !== undefined && match.kind === 'movie') {
      tvClusterByIndex.push(undefined);
      movieKeyByIndex.push(`${matchSource(match)}|${match.id}`);
    } else {
      tvClusterByIndex.push(undefined);
      movieKeyByIndex.push(undefined);
    }
  }

  const emittedClusters: Set<TvCluster> = new Set<TvCluster>();
  const emittedMovie: Set<string> = new Set<string>();
  const out: Array<PosterGroup> = [];
  for (let i: number = 0; i < groups.length; i++) {
    const movieKey: string | undefined = movieKeyByIndex[i];
    if (movieKey !== undefined) {
      if (emittedMovie.has(movieKey)) continue;
      emittedMovie.add(movieKey);
      out.push(groups[i]);
      continue;
    }
    const cluster: TvCluster | undefined = tvClusterByIndex[i];
    if (cluster === undefined) {
      out.push(groups[i]);
      continue;
    }
    if (emittedClusters.has(cluster)) continue;
    emittedClusters.add(cluster);
    out.push(cluster.merged);
  }
  return out;
}
