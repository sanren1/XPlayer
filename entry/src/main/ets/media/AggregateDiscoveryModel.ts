/** Pure aggregate discovery models, title matching, keyword generation, and item converters. No I/O. */

import { normalizeMediaTitle } from './BangumiModel.ts';
import type { BangumiCalendarEntry } from './BangumiModel.ts';
import type { TmdbDiscoveryItem } from './TmdbModel.ts';

export type DiscoveryCategory = 'anime' | 'tv' | 'movie';
export type AggregateTab = 'anime' | 'tv' | 'movie' | 'other';
export type OwnedBadgeKind = 'none' | 'local' | 'server' | 'both';
export type OwnedSourceKind = 'local' | 'webdav' | 'smb' | 'ftp' | 'jellyfin' | 'emby';

export interface DiscoveryWorkItem {
  readonly key: string;
  readonly category: DiscoveryCategory;
  readonly title: string;
  readonly originalTitle?: string;
  readonly aliases?: Array<string>;
  readonly year?: number;
  readonly posterUrl?: string;
  readonly tmdbPosterPath?: string;
  readonly rating?: number;
  readonly overview?: string;
  readonly tmdbId?: number;
  readonly imdbId?: string;
  readonly bangumiId?: number;
  readonly weekday?: number;
  readonly genreIds?: ReadonlyArray<number>;
}

export interface OwnedMediaMatch {
  readonly id: string;
  readonly sourceKind: OwnedSourceKind;
  readonly sourceName: string;
  readonly title: string;
  readonly subtitle: string;
  readonly tmdbId?: number;
  readonly rootId?: string;
  readonly dirPath?: string;
  readonly groupId?: string;
  readonly serverId?: string;
  readonly mediaItemId?: string;
  readonly mediaItemType?: string;
  readonly videoPath?: string;
  readonly videoName?: string;
}

export interface AggregateMatchCandidate {
  readonly title: string;
  readonly originalTitle?: string;
  readonly year?: number;
  readonly tmdbId?: number;
}

const MAX_BT_KEYWORDS: number = 10;
const ENGLISH_PUNCT_CLEAN_RE: RegExp = /[:：–—·!?,;]+|\s+-\s+/g;

/** Normalizes a media title for conservative aggregate matching (reusing BangumiModel rules). */
export function normalizeAggregateTitle(raw: string): string {
  return normalizeMediaTitle(raw);
}

/**
 * Conservatively matches a discovery work against a local or media-server candidate.
 * Priority 1: exact positive TMDB ID match (conflicting TMDB IDs reject immediately).
 * Priority 2: exact normalized title match (across title/originalTitle/aliases), with year diff <= 1 when both years exist.
 */
export function matchWorkAgainstCandidate(
  work: DiscoveryWorkItem,
  candidate: AggregateMatchCandidate
): boolean {
  const workTmdb: number | undefined = work.tmdbId !== undefined && Number.isInteger(work.tmdbId) && work.tmdbId > 0
    ? work.tmdbId
    : undefined;
  const candTmdb: number | undefined = candidate.tmdbId !== undefined && Number.isInteger(candidate.tmdbId) && candidate.tmdbId > 0
    ? candidate.tmdbId
    : undefined;
  if (workTmdb !== undefined && candTmdb !== undefined) {
    return workTmdb === candTmdb;
  }

  const workNorms: Set<string> = new Set<string>();
  const addWorkNorm = (raw: string | undefined): void => {
    if (raw === undefined) return;
    const norm: string = normalizeAggregateTitle(raw);
    if (norm.length > 0) workNorms.add(norm);
  };
  addWorkNorm(work.title);
  addWorkNorm(work.originalTitle);
  if (work.aliases !== undefined) {
    for (let i: number = 0; i < work.aliases.length; i++) {
      addWorkNorm(work.aliases[i]);
    }
  }
  if (workNorms.size === 0) return false;

  const candTitleNorm: string = normalizeAggregateTitle(candidate.title);
  const candOrigNorm: string = candidate.originalTitle !== undefined ? normalizeAggregateTitle(candidate.originalTitle) : '';
  const titleMatched: boolean =
    (candTitleNorm.length > 0 && workNorms.has(candTitleNorm)) ||
    (candOrigNorm.length > 0 && workNorms.has(candOrigNorm));
  if (!titleMatched) return false;

  if (work.year !== undefined && candidate.year !== undefined) {
    return Math.abs(work.year - candidate.year) <= 1;
  }
  return true;
}

/** Generates deduplicated candidate BT search keywords (title, originalTitle, originalTitle+year, aliases). */
export function buildBtSearchKeywords(work: DiscoveryWorkItem): Array<string> {
  const out: Array<string> = [];
  const seen: Set<string> = new Set<string>();
  const push = (raw: string | undefined): void => {
    if (raw === undefined || out.length >= MAX_BT_KEYWORDS) return;
    const cleaned: string = raw.trim().replace(/\s+/g, ' ');
    if (cleaned.length === 0) return;
    const lower: string = cleaned.toLowerCase();
    if (seen.has(lower)) return;
    seen.add(lower);
    out.push(cleaned);
  };
  const pushWithVariant = (raw: string | undefined): void => {
    if (raw === undefined) return;
    push(raw);
    const trimmed: string = raw.trim().replace(/\s+/g, ' ');
    if (trimmed.length > 0 && !CJK_TITLE_RE.test(trimmed)) {
      const stripped: string = trimmed.replace(ENGLISH_PUNCT_CLEAN_RE, ' ').trim().replace(/\s+/g, ' ');
      if (stripped.length > 0 && stripped.toLowerCase() !== trimmed.toLowerCase()) {
        push(stripped);
      }
    }
  };

  pushWithVariant(work.title);
  pushWithVariant(work.originalTitle);
  if (work.year !== undefined && Number.isInteger(work.year) && work.year >= 1880 && work.year <= 2200) {
    const yearBase: string = work.originalTitle !== undefined && work.originalTitle.trim().length > 0
      ? work.originalTitle.trim()
      : work.title.trim();
    if (yearBase.length > 0) {
      pushWithVariant(`${yearBase} ${work.year}`);
    }
  }
  if (work.aliases !== undefined) {
    for (let i: number = 0; i < work.aliases.length; i++) {
      pushWithVariant(work.aliases[i]);
    }
  }
  return out;
}

const CJK_TITLE_RE: RegExp = /[\u4e00-\u9fff\u3040-\u30ff\uac00-\ud7af]/;

/**
 * Picks the default BT search keyword for a discovery work.
 * Movies with a non-CJK original title and year default to `${originalTitle} ${year}` for precision.
 */
export function pickDefaultBtSearchKeyword(
  work: DiscoveryWorkItem,
  candidates: ReadonlyArray<string>
): string {
  const orig: string = work.originalTitle !== undefined ? work.originalTitle.trim() : '';
  if (work.category === 'movie') {
    if (orig.length > 0 && !CJK_TITLE_RE.test(orig) &&
      work.year !== undefined && Number.isInteger(work.year) && work.year >= 1880 && work.year <= 2200) {
      return `${orig} ${work.year}`;
    }
    if (orig.length > 0) return orig;
    return candidates.length > 0 ? candidates[0] : work.title;
  }
  if (candidates.length === 0) return work.title;
  if (work.category !== 'anime' && orig.length > 0) {
    return orig;
  }
  return candidates[0];
}

/** Computes the aggregate badge kind from a work's matched owned sources. */
export function computeOwnedBadge(matches: ReadonlyArray<OwnedMediaMatch>): OwnedBadgeKind {
  let hasLocal: boolean = false;
  let hasServer: boolean = false;
  for (let i: number = 0; i < matches.length; i++) {
    if (matches[i].sourceKind === 'local') {
      hasLocal = true;
    } else {
      hasServer = true;
    }
    if (hasLocal && hasServer) return 'both';
  }
  if (hasLocal) return 'local';
  if (hasServer) return 'server';
  return 'none';
}

function parseAirYear(airDate: string): number | undefined {
  if (!/^\d{4}/.test(airDate)) return undefined;
  const year: number = Number(airDate.slice(0, 4));
  return Number.isInteger(year) && year >= 1900 && year <= 2100 ? year : undefined;
}

/** Converts a Bangumi calendar or search entry into a unified DiscoveryWorkItem. */
export function bangumiEntryToWorkItem(entry: BangumiCalendarEntry): DiscoveryWorkItem {
  const title: string = entry.nameCn.length > 0 ? entry.nameCn : entry.name;
  const originalTitle: string | undefined = entry.name.length > 0 && entry.name !== title
    ? entry.name
    : undefined;
  return {
    key: `bgm:${entry.id}`,
    category: 'anime',
    title,
    originalTitle,
    year: parseAirYear(entry.airDate),
    posterUrl: entry.posterUrl,
    rating: entry.rating,
    bangumiId: entry.id,
    weekday: entry.weekday >= 1 && entry.weekday <= 7 ? entry.weekday : undefined
  };
}

/** Converts a TMDB discovery or search item into a unified DiscoveryWorkItem. */
export function tmdbItemToWorkItem(item: TmdbDiscoveryItem): DiscoveryWorkItem {
  const originalTitle: string | undefined = item.originalTitle.length > 0 && item.originalTitle !== item.title
    ? item.originalTitle
    : undefined;
  return {
    key: `tmdb:${item.kind}:${item.id}`,
    category: item.kind,
    title: item.title,
    originalTitle,
    year: item.year,
    tmdbPosterPath: item.posterPath,
    rating: item.rating,
    overview: item.overview,
    tmdbId: item.id,
    genreIds: item.genreIds
  };
}

export interface AggregateMetaEpisode {
  readonly episodeNumber: number;
  readonly title: string;
  readonly airDate?: string;
  readonly seasonNumber?: number;
}

export interface OwnedEpisodeFile {
  readonly id: string;
  readonly sourceKind: OwnedSourceKind;
  readonly sourceName: string;
  readonly episodeNumber?: number;
  readonly seasonNumber?: number;
  readonly title: string;
  readonly subtitle: string;
  readonly videoPath?: string;
  readonly videoName?: string;
  readonly rootId?: string;
  readonly dirPath?: string;
  readonly serverId?: string;
  readonly mediaItemId?: string;
  readonly mediaItemType?: string;
}

export type BtGroupMode = 'subgroup' | 'quality' | 'source';

export interface BtGroupedSection<T> {
  readonly key: string;
  readonly label: string;
  readonly items: Array<T>;
}

export interface AggregateEpisodeCardModel<T> {
  readonly key: string;
  readonly episodeNumber?: number;
  readonly isCollection: boolean;
  readonly label: string;
  readonly title: string;
  readonly ownedFiles: Array<OwnedEpisodeFile>;
  readonly btItems: Array<T>;
}

export interface BtSeasonInfo {
  readonly season?: number;
  readonly isMultiSeason: boolean;
}

const EXCLUDED_EPISODE_NUMBERS: ReadonlySet<number> = new Set<number>([
  360, 480, 540, 576, 720, 1080, 1440, 2160, 4320
]);

const COLLECTION_MARKER_RE: RegExp = /\b(?:complete|batch|collection)\b|全集|合集|全\s*\d{1,4}\s*[话話集]/i;
const BRACKET_RANGE_RE: RegExp = /[\[\(【（]\s*(\d{1,4})\s*[-–—~～]\s*(\d{1,4})\s*[\]\)】）]/;
const PLAIN_RANGE_RE: RegExp = /(?:^|[\s._])(\d{1,3})\s*[-–—~～]\s*(\d{1,3})(?:$|[\s._\[\(【（v])/i;
const DOUBLE_EP_RANGE_RE: RegExp = /(?<![a-z0-9])s\d{1,2}[\s._-]*e\d{1,3}\s*[-–—~～]\s*e?\d{1,3}(?![a-z0-9])/i;
const SXXEXX_RE: RegExp = /(?<![a-z0-9])s\d{1,2}[\s._-]*e(\d{1,4})(?:v\d+)?(?![a-z0-9])/i;
const CN_EP_RE: RegExp = /第\s*(\d{1,4})\s*[话話集期]/;
const EP_PREFIX_RE: RegExp = /(?<![a-z0-9])ep\.?\s*[-_]?\s*(\d{1,4})(?:v\d+)?(?![a-z0-9])/i;
const E_PREFIX_RE: RegExp = /(?<![a-z0-9])e(\d{1,4})(?:v\d+)?(?![a-z0-9])/i;
const DASH_EP_RE: RegExp = /\s-\s+(\d{1,4})(?:v\d+)?(?=\s|[\[\(【（.]|$)/;
const BRACKET_EP_RE: RegExp = /[\[\(【（]\s*(\d{1,4})(?:v\d+)?\s*[\]\)】）]/g;

const MULTI_SEASON_RANGE_RE: RegExp = /(?<![a-z0-9])s(\d{1,2})\s*[-–—~～]\s*s?(\d{1,2})(?![a-z0-9])/i;
const MULTI_SEASON_WORD_RE: RegExp = /(?<![a-z0-9])seasons?[\s._-]*(\d{1,2})\s*[-–—~～]\s*(\d{1,2})(?![a-z0-9])/i;
const MULTI_SEASON_COMPLETE_RE: RegExp = /(?<![a-z0-9])complete\s+series(?![a-z0-9])|全\s*[1-9]\d*\s*季/i;
const SINGLE_SXXEXX_SEASON_RE: RegExp = /(?<![a-z0-9])s(\d{1,2})[\s._-]*e\d{1,4}(?:v\d+)?(?![a-z0-9])/i;
const SINGLE_SEASON_WORD_RE: RegExp = /(?<![a-z0-9])season[\s._-]*(\d{1,2})(?![a-z0-9])/i;
const SINGLE_CN_SEASON_RE: RegExp = /第\s*(\d{1,2})\s*季/;
const SINGLE_ORDINAL_SEASON_RE: RegExp = /(?<![a-z0-9])(\d{1,2})(?:st|nd|rd|th)\s+season(?![a-z0-9])/i;
const SINGLE_S_WORD_RE: RegExp = /(?<![a-z0-9])s(\d{1,2})(?![a-z0-9])/i;

function isValidSeasonNumber(num: number): boolean {
  return Number.isInteger(num) && num >= 1 && num <= 50;
}

/** Extracts single-season number or detects cross-season packs from a release title. */
export function extractBtSeasonInfo(text: string): BtSeasonInfo {
  if (text.length === 0) return { isMultiSeason: false };

  const multiRange: RegExpExecArray | null = MULTI_SEASON_RANGE_RE.exec(text);
  if (multiRange !== null) {
    const start: number = Number(multiRange[1]);
    const end: number = Number(multiRange[2]);
    if (isValidSeasonNumber(start) && isValidSeasonNumber(end) && end > start) {
      return { isMultiSeason: true };
    }
  }
  const multiWord: RegExpExecArray | null = MULTI_SEASON_WORD_RE.exec(text);
  if (multiWord !== null) {
    const start: number = Number(multiWord[1]);
    const end: number = Number(multiWord[2]);
    if (isValidSeasonNumber(start) && isValidSeasonNumber(end) && end > start) {
      return { isMultiSeason: true };
    }
  }
  if (MULTI_SEASON_COMPLETE_RE.test(text)) {
    return { isMultiSeason: true };
  }

  const singlePatterns: ReadonlyArray<RegExp> = [
    SINGLE_SXXEXX_SEASON_RE,
    SINGLE_SEASON_WORD_RE,
    SINGLE_CN_SEASON_RE,
    SINGLE_ORDINAL_SEASON_RE,
    SINGLE_S_WORD_RE
  ];
  for (let i: number = 0; i < singlePatterns.length; i++) {
    const match: RegExpExecArray | null = singlePatterns[i].exec(text);
    if (match !== null) {
      const season: number = Number(match[1]);
      if (isValidSeasonNumber(season)) {
        return { season, isMultiSeason: false };
      }
    }
  }
  return { isMultiSeason: false };
}

function isValidEpisodeNumber(num: number, allowYearRange: boolean): boolean {
  if (!Number.isInteger(num) || num <= 0 || num > 2000) return false;
  if (EXCLUDED_EPISODE_NUMBERS.has(num)) return false;
  if (!allowYearRange && num >= 1900 && num <= 2099) return false;
  return true;
}

function hasEpisodeRange(text: string): boolean {
  if (DOUBLE_EP_RANGE_RE.test(text)) return true;
  const bracketMatch: RegExpExecArray | null = BRACKET_RANGE_RE.exec(text);
  if (bracketMatch !== null) {
    const start: number = Number(bracketMatch[1]);
    const end: number = Number(bracketMatch[2]);
    if (Number.isInteger(start) && Number.isInteger(end) && start >= 1 && end > start && end <= 2000) {
      return true;
    }
  }
  const plainMatch: RegExpExecArray | null = PLAIN_RANGE_RE.exec(text);
  if (plainMatch !== null) {
    const start: number = Number(plainMatch[1]);
    const end: number = Number(plainMatch[2]);
    if (Number.isInteger(start) && Number.isInteger(end) && start >= 1 && end > start && end <= 2000 &&
      !(start === 5 && end === 1) && !(start === 7 && end === 1)) {
      return true;
    }
  }
  return false;
}

/**
 * Extracts a single episode number from a BT release title, episode label, or filename.
 * Rejects full-season packs/ranges and filters resolution/year numbers (e.g. 720, 1080, 2160, 2024).
 */
export function extractEpisodeNumberFromText(raw: string | undefined): number | undefined {
  if (raw === undefined) return undefined;
  const text: string = raw.trim();
  if (text.length === 0) return undefined;

  if (/^\d{1,4}(?:v\d+)?$/i.test(text)) {
    const num: number = Number(text.replace(/v\d+$/i, ''));
    return isValidEpisodeNumber(num, false) ? num : undefined;
  }

  if (COLLECTION_MARKER_RE.test(text) || hasEpisodeRange(text)) {
    return undefined;
  }

  const sxx: RegExpExecArray | null = SXXEXX_RE.exec(text);
  if (sxx !== null) {
    const num: number = Number(sxx[1]);
    if (isValidEpisodeNumber(num, true)) return num;
  }

  const cn: RegExpExecArray | null = CN_EP_RE.exec(text);
  if (cn !== null) {
    const num: number = Number(cn[1]);
    if (isValidEpisodeNumber(num, true)) return num;
  }

  const epPrefix: RegExpExecArray | null = EP_PREFIX_RE.exec(text);
  if (epPrefix !== null) {
    const num: number = Number(epPrefix[1]);
    if (isValidEpisodeNumber(num, true)) return num;
  }

  const ePrefix: RegExpExecArray | null = E_PREFIX_RE.exec(text);
  if (ePrefix !== null) {
    const num: number = Number(ePrefix[1]);
    if (isValidEpisodeNumber(num, false)) return num;
  }

  const dashMatch: RegExpExecArray | null = DASH_EP_RE.exec(text);
  if (dashMatch !== null) {
    const num: number = Number(dashMatch[1]);
    if (isValidEpisodeNumber(num, false)) return num;
  }

  BRACKET_EP_RE.lastIndex = 0;
  let bracketMatch: RegExpExecArray | null = BRACKET_EP_RE.exec(text);
  while (bracketMatch !== null) {
    const num: number = Number(bracketMatch[1]);
    if (isValidEpisodeNumber(num, false)) return num;
    bracketMatch = BRACKET_EP_RE.exec(text);
  }
  return undefined;
}

/**
 * Merges metadata episodes, owned playable episode files, and BT search items into sorted episode cards.
 * Unrecognized or full-season BT items (and unnumbered owned files) are collected into a trailing collection card.
 * When activeSeason > 0 is given, BT items whose title explicitly specifies a different single season are excluded.
 */
export function buildEpisodeCards<T extends { readonly title: string; readonly episodeLabel?: string }>(
  metaEpisodes: ReadonlyArray<AggregateMetaEpisode>,
  ownedFiles: ReadonlyArray<OwnedEpisodeFile>,
  btItems: ReadonlyArray<T>,
  activeSeason?: number
): Array<AggregateEpisodeCardModel<T>> {
  const metaMap: Map<number, AggregateMetaEpisode> = new Map<number, AggregateMetaEpisode>();
  const ownedByEp: Map<number, Array<OwnedEpisodeFile>> = new Map<number, Array<OwnedEpisodeFile>>();
  const btByEp: Map<number, Array<T>> = new Map<number, Array<T>>();
  const epSet: Set<number> = new Set<number>();
  const collectionOwned: Array<OwnedEpisodeFile> = [];
  const collectionBt: Array<T> = [];

  for (let i: number = 0; i < metaEpisodes.length; i++) {
    const ep: AggregateMetaEpisode = metaEpisodes[i];
    if (Number.isInteger(ep.episodeNumber) && ep.episodeNumber > 0) {
      epSet.add(ep.episodeNumber);
      if (!metaMap.has(ep.episodeNumber)) {
        metaMap.set(ep.episodeNumber, ep);
      }
    }
  }

  for (let i: number = 0; i < ownedFiles.length; i++) {
    const file: OwnedEpisodeFile = ownedFiles[i];
    const epNum: number | undefined = file.episodeNumber;
    if (epNum !== undefined && Number.isInteger(epNum) && epNum > 0) {
      epSet.add(epNum);
      const list: Array<OwnedEpisodeFile> = ownedByEp.get(epNum) ?? [];
      list.push(file);
      ownedByEp.set(epNum, list);
    } else {
      collectionOwned.push(file);
    }
  }

  for (let i: number = 0; i < btItems.length; i++) {
    const item: T = btItems[i];
    const titleSeason: BtSeasonInfo = extractBtSeasonInfo(item.title);
    const seasonInfo: BtSeasonInfo = (titleSeason.isMultiSeason || titleSeason.season !== undefined)
      ? titleSeason
      : (item.episodeLabel !== undefined ? extractBtSeasonInfo(item.episodeLabel) : titleSeason);
    if (activeSeason !== undefined && activeSeason > 0 &&
      seasonInfo.season !== undefined && !seasonInfo.isMultiSeason &&
      seasonInfo.season !== activeSeason) {
      continue;
    }
    const titleEpNum: number | undefined = extractEpisodeNumberFromText(item.title);
    const isSeasonPackNoEp: boolean = (seasonInfo.isMultiSeason || seasonInfo.season !== undefined) &&
      titleEpNum === undefined;
    const epNum: number | undefined = isSeasonPackNoEp
      ? undefined
      : (titleEpNum ?? extractEpisodeNumberFromText(item.episodeLabel));
    if (epNum !== undefined) {
      epSet.add(epNum);
      const list: Array<T> = btByEp.get(epNum) ?? [];
      list.push(item);
      btByEp.set(epNum, list);
    } else {
      collectionBt.push(item);
    }
  }

  const sortedEps: Array<number> = Array.from(epSet).sort((a: number, b: number): number => a - b);
  const cards: Array<AggregateEpisodeCardModel<T>> = [];
  for (let i: number = 0; i < sortedEps.length; i++) {
    const epNum: number = sortedEps[i];
    const meta: AggregateMetaEpisode | undefined = metaMap.get(epNum);
    cards.push({
      key: `ep:${epNum}`,
      episodeNumber: epNum,
      isCollection: false,
      label: `第 ${epNum} 集`,
      title: meta !== undefined ? meta.title : '',
      ownedFiles: ownedByEp.get(epNum) ?? [],
      btItems: btByEp.get(epNum) ?? []
    });
  }

  if (collectionBt.length > 0 || collectionOwned.length > 0) {
    cards.push({
      key: 'collection',
      episodeNumber: undefined,
      isCollection: true,
      label: '合集 / 全集',
      title: '全季合集或未分集资源',
      ownedFiles: collectionOwned,
      btItems: collectionBt
    });
  }

  return cards;
}

const QUALITY_ORDER: ReadonlyArray<string> = ['2160p', '1080p', '720p', 'other'];

function normalizeQualityBucket(raw: string | undefined): string {
  if (raw === undefined) return 'other';
  const lower: string = raw.trim().toLowerCase();
  if (lower.includes('2160') || lower.includes('4k') || lower.includes('uhd')) return '2160p';
  if (lower.includes('1080')) return '1080p';
  if (lower.includes('720')) return '720p';
  return 'other';
}

function qualityLabel(bucket: string): string {
  if (bucket === 'other') return '其他';
  return bucket;
}

/**
 * Groups BT items by subgroup, quality (fixed order 2160p -> 1080p -> 720p -> 其他), or source.
 * Preserves original item order within each group; subgroup/source sections are ordered by size descending.
 */
export function groupBtItemsByMode<T extends {
  readonly subgroup?: string;
  readonly resolution?: string;
  readonly offers: ReadonlyArray<{ readonly sourceName: string }>;
}>(
  items: ReadonlyArray<T>,
  mode: BtGroupMode
): Array<BtGroupedSection<T>> {
  const buckets: Map<string, BtGroupedSection<T>> = new Map<string, BtGroupedSection<T>>();
  const pushItem = (key: string, label: string, item: T): void => {
    let section: BtGroupedSection<T> | undefined = buckets.get(key);
    if (section === undefined) {
      section = { key, label, items: [] };
      buckets.set(key, section);
    }
    section.items.push(item);
  };

  for (let i: number = 0; i < items.length; i++) {
    const item: T = items[i];
    if (mode === 'subgroup') {
      const name: string = item.subgroup !== undefined && item.subgroup.trim().length > 0
        ? item.subgroup.trim()
        : '未分组';
      pushItem(`sg:${name}`, name, item);
    } else if (mode === 'quality') {
      const q: string = normalizeQualityBucket(item.resolution);
      pushItem(q, qualityLabel(q), item);
    } else {
      const itemSources: Set<string> = new Set<string>();
      for (let j: number = 0; j < item.offers.length; j++) {
        const srcName: string = item.offers[j].sourceName.trim();
        if (srcName.length > 0) itemSources.add(srcName);
      }
      if (itemSources.size === 0) {
        pushItem('src:未知来源', '未知来源', item);
      } else {
        itemSources.forEach((srcName: string): void => {
          pushItem(`src:${srcName}`, srcName, item);
        });
      }
    }
  }

  if (mode === 'quality') {
    const out: Array<BtGroupedSection<T>> = [];
    for (let i: number = 0; i < QUALITY_ORDER.length; i++) {
      const sec: BtGroupedSection<T> | undefined = buckets.get(QUALITY_ORDER[i]);
      if (sec !== undefined && sec.items.length > 0) out.push(sec);
    }
    return out;
  }

  const out: Array<BtGroupedSection<T>> = Array.from(buckets.values());
  out.sort((a: BtGroupedSection<T>, b: BtGroupedSection<T>): number => {
    if (b.items.length !== a.items.length) return b.items.length - a.items.length;
    return a.label.localeCompare(b.label);
  });
  return out;
}
