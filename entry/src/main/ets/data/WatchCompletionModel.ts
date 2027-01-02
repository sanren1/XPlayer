/** Pure watch-completion judgment (fixed 90% ratio / outro chapter / manual outro) and aggregate sync decision helpers. Zero kit imports. */

export const DEFAULT_WATCHED_RATIO: number = 0.90;

const OUTRO_MIN_RATIO: number = 0.65;
const OUTRO_MAX_REMAINING_RATIO: number = 0.35;
const LONG_VIDEO_THRESHOLD_MS: number = 45 * 60 * 1000;
const LONG_VIDEO_MAX_OUTRO_MS: number = 15 * 60 * 1000;

const PLACEHOLDER_CHAPTER_PATTERN: RegExp =
  /^(?:第\s*\d+\s*[章话集]|chapter\s*\d+|part\s*\d+|\d+)$/i;

const CREDIT_SCENE_PATTERN: RegExp =
  /(?:^|[\s\-_—–:|【\[\(（/·])(?:post|mid|after)[\s\-_]*credits?(?:\s*scene)?(?:$|[\s\-_—–:|】\]\)）/·])/i;

const OUTRO_CHAPTER_PATTERN: RegExp =
  /(?:^|[\s\-_—–:|【\[\(（/·])(ed\d*|ending(?:\s*(?:theme|song|credits?))?|outro|end\s*credits?|credits?|closing|preview|next\s*episode(?:\s*preview)?|epilogue)(?:$|[\s\-_—–:|】\]\)）/·\d])|片尾(?:曲|字幕|彩蛋)?|演职(?:员|人员)?表?|字幕表|下[一]?集预告|下回预告|尾声/i;

export interface WatchChapterLike {
  readonly index: number;
  readonly title: string;
  readonly timeMs: number;
}

export interface WatchMatchLike {
  readonly id: number;
  readonly kind: 'movie' | 'tv';
  readonly source?: 'tmdb' | 'bangumi' | 'anilist';
}

export interface WatchMarkIdentity {
  readonly key: string;
  readonly category: 'anime' | 'tv' | 'movie';
  readonly tmdbId?: number;
  readonly bangumiId?: number;
}

export interface ExistingWatchMarkLike {
  readonly key: string;
  readonly status: 'want' | 'watched';
  readonly tmdbId?: number;
  readonly bangumiId?: number;
}

export interface WatchMarkSyncDecision {
  readonly action: 'skip' | 'set';
  readonly targetKey: string;
}

export function isOutroChapterTitle(title: string): boolean {
  const trimmed: string = title.trim();
  if (trimmed.length === 0) return false;
  if (PLACEHOLDER_CHAPTER_PATTERN.test(trimmed)) return false;
  if (CREDIT_SCENE_PATTERN.test(trimmed)) return false;
  return OUTRO_CHAPTER_PATTERN.test(trimmed);
}

function isValidOutroChapter(chapter: WatchChapterLike, durationMs: number): boolean {
  if (chapter.index === 0) return false;
  if (!Number.isFinite(chapter.timeMs) || chapter.timeMs <= 0 || chapter.timeMs >= durationMs) return false;
  if (!isOutroChapterTitle(chapter.title)) return false;
  if (chapter.timeMs < durationMs * OUTRO_MIN_RATIO) return false;
  const remainingMs: number = durationMs - chapter.timeMs;
  if (remainingMs > durationMs * OUTRO_MAX_REMAINING_RATIO) return false;
  if (durationMs >= LONG_VIDEO_THRESHOLD_MS && remainingMs > LONG_VIDEO_MAX_OUTRO_MS) return false;
  return true;
}

/** Finds the earliest start timestamp of the trailing outro chapter zone, or undefined if none pass guardrails. */
export function findOutroChapterStartMs(
  chapters: ReadonlyArray<WatchChapterLike> | undefined,
  durationMs: number
): number | undefined {
  if (!Number.isFinite(durationMs) || durationMs <= 0 || chapters === undefined || chapters.length < 2) {
    return undefined;
  }
  const sorted: Array<WatchChapterLike> = chapters.slice().sort((a: WatchChapterLike, b: WatchChapterLike): number => {
    if (a.timeMs !== b.timeMs) return a.timeMs - b.timeMs;
    return a.index - b.index;
  });

  let lastOutroIdx: number = -1;
  for (let i: number = sorted.length - 1; i >= 1; i--) {
    if (isValidOutroChapter(sorted[i], durationMs)) {
      lastOutroIdx = i;
      break;
    }
  }
  if (lastOutroIdx < 0) return undefined;

  let earliestIdx: number = lastOutroIdx;
  for (let i: number = lastOutroIdx - 1; i >= 1; i--) {
    if (isValidOutroChapter(sorted[i], durationMs)) {
      earliestIdx = i;
    } else {
      break;
    }
  }
  return sorted[earliestIdx].timeMs;
}

/** Unified watch-completion check: ended, manual outroMs (if configured), outro chapter, or ratio threshold (default 90%). */
export function isVideoWatchCompleted(
  positionMs: number,
  durationMs: number | undefined,
  ended: boolean,
  manualOutroMs?: number,
  chapters?: ReadonlyArray<WatchChapterLike>,
  ratioThreshold: number = DEFAULT_WATCHED_RATIO
): boolean {
  if (ended) return true;
  if (!Number.isFinite(positionMs) || positionMs <= 0 ||
    durationMs === undefined || !Number.isFinite(durationMs) || durationMs <= 0) {
    return false;
  }
  const hasManualOutro: boolean = manualOutroMs !== undefined &&
    Number.isFinite(manualOutroMs) && manualOutroMs > 0 && durationMs > manualOutroMs;
  if (hasManualOutro) {
    if (positionMs >= durationMs - (manualOutroMs as number)) return true;
  } else {
    const outroStartMs: number | undefined = findOutroChapterStartMs(chapters, durationMs);
    if (outroStartMs !== undefined && positionMs >= outroStartMs) return true;
  }
  const effectiveRatio: number = Number.isFinite(ratioThreshold) && ratioThreshold > 0 && ratioThreshold <= 1
    ? ratioThreshold
    : DEFAULT_WATCHED_RATIO;
  return positionMs >= durationMs * effectiveRatio;
}

/** Maps an authoritative TMDB / Bangumi poster match to its WatchMarkStore key and category. */
export function resolveWatchMarkKeyFromMatch(
  match: WatchMatchLike | 'none' | undefined
): WatchMarkIdentity | undefined {
  if (match === undefined || match === 'none') return undefined;
  if (!Number.isInteger(match.id) || match.id <= 0) return undefined;
  const source: string = match.source ?? 'tmdb';
  if (source === 'tmdb') {
    if (match.kind === 'movie') {
      return { key: `tmdb:movie:${match.id}`, category: 'movie', tmdbId: match.id };
    }
    return { key: `tmdb:tv:${match.id}`, category: 'tv', tmdbId: match.id };
  }
  if (source === 'bangumi') {
    return { key: `bgm:${match.id}`, category: 'anime', bangumiId: match.id };
  }
  return undefined;
}

/** One-way, non-downgrading sync decision: skips if already watched; upgrades matching want/existing entry to avoid duplicates. */
export function shouldSyncAggregateWatched(
  existingRecords: ReadonlyArray<ExistingWatchMarkLike>,
  desiredKey: string,
  tmdbId?: number,
  bangumiId?: number
): WatchMarkSyncDecision {
  const validTmdbId: number | undefined = tmdbId !== undefined && Number.isInteger(tmdbId) && tmdbId > 0 ? tmdbId : undefined;
  const validBangumiId: number | undefined = bangumiId !== undefined && Number.isInteger(bangumiId) && bangumiId > 0 ? bangumiId : undefined;

  let exactMatch: ExistingWatchMarkLike | undefined = undefined;
  let idMatch: ExistingWatchMarkLike | undefined = undefined;

  for (let i: number = 0; i < existingRecords.length; i++) {
    const rec: ExistingWatchMarkLike = existingRecords[i];
    if (rec.key === desiredKey) {
      if (rec.status === 'watched') return { action: 'skip', targetKey: rec.key };
      exactMatch = rec;
    } else if (
      (validTmdbId !== undefined && rec.tmdbId === validTmdbId) ||
      (validBangumiId !== undefined && rec.bangumiId === validBangumiId)
    ) {
      if (rec.status === 'watched') return { action: 'skip', targetKey: rec.key };
      if (idMatch === undefined) idMatch = rec;
    }
  }

  if (exactMatch !== undefined) return { action: 'set', targetKey: exactMatch.key };
  if (idMatch !== undefined) return { action: 'set', targetKey: idMatch.key };
  return { action: 'set', targetKey: desiredKey };
}

/** Returns true only when there is at least one main episode and every episode key is completed. */
export function areAllEpisodesCompleted(
  episodeKeys: ReadonlyArray<string>,
  completedKeys: ReadonlySet<string>,
  justCompletedKey?: string
): boolean {
  if (episodeKeys.length === 0) return false;
  for (let i: number = 0; i < episodeKeys.length; i++) {
    const key: string = episodeKeys[i];
    if (key !== justCompletedKey && !completedKeys.has(key)) {
      return false;
    }
  }
  return true;
}
