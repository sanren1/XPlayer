/** Pure watch-mark (want / watched) data model, snapshot conversion, sorting, and JSON serialization. No I/O. */

import type { DiscoveryCategory, DiscoveryWorkItem } from './AggregateDiscoveryModel.ts';

export type WatchMarkStatus = 'want' | 'watched';
export const WATCH_MARK_STORAGE_VERSION_KEY: string = 'watchMarkVersion';

export interface WatchMarkRecord {
  readonly key: string;
  readonly status: WatchMarkStatus;
  readonly updatedAtMs: number;
  readonly category: DiscoveryCategory;
  readonly title: string;
  readonly originalTitle?: string;
  readonly year?: number;
  readonly rating?: number;
  readonly posterUrl?: string;
  readonly tmdbPosterPath?: string;
  readonly tmdbId?: number;
  readonly bangumiId?: number;
  readonly imdbId?: string;
  readonly weekday?: number;
  readonly genreIds?: ReadonlyArray<number>;
}

function isDiscoveryCategory(value: Object | undefined): boolean {
  return value === 'anime' || value === 'tv' || value === 'movie';
}

export function isWatchMarkStatus(value: Object | undefined): boolean {
  return value === 'want' || value === 'watched';
}

function sanitizeOptionalText(value: Object | undefined): string | undefined {
  if (typeof value !== 'string') return undefined;
  const trimmed: string = value.trim();
  return trimmed.length > 0 ? trimmed : undefined;
}

function sanitizeYear(value: Object | undefined): number | undefined {
  if (typeof value !== 'number' || !Number.isInteger(value)) return undefined;
  return value >= 1880 && value <= 2200 ? value : undefined;
}

function sanitizePositiveInt(value: Object | undefined): number | undefined {
  if (typeof value !== 'number' || !Number.isInteger(value)) return undefined;
  return value > 0 ? value : undefined;
}

function sanitizeRating(value: Object | undefined): number | undefined {
  if (typeof value !== 'number' || !Number.isFinite(value)) return undefined;
  return value > 0 && value <= 10 ? Math.round(value * 10) / 10 : undefined;
}

function sanitizeWeekday(value: Object | undefined): number | undefined {
  if (typeof value !== 'number' || !Number.isInteger(value)) return undefined;
  return value >= 1 && value <= 7 ? value : undefined;
}

function sanitizeGenreIds(raw: Object | undefined): Array<number> | undefined {
  if (!Array.isArray(raw)) return undefined;
  const list: Array<Object> = raw as Array<Object>;
  const out: Array<number> = [];
  const seen: Set<number> = new Set<number>();
  for (let i: number = 0; i < list.length; i++) {
    const id: number | undefined = sanitizePositiveInt(list[i]);
    if (id !== undefined && !seen.has(id)) {
      seen.add(id);
      out.push(id);
    }
  }
  return out.length > 0 ? out : undefined;
}

/** Converts a discovery work item into a persistable lightweight watch-mark snapshot. */
export function workItemToWatchMarkRecord(
  work: DiscoveryWorkItem,
  status: WatchMarkStatus,
  updatedAtMs: number
): WatchMarkRecord {
  const safeUpdatedAtMs: number = Number.isFinite(updatedAtMs) && updatedAtMs >= 0 ? Math.trunc(updatedAtMs) : 0;
  const genreIds: Array<number> | undefined = sanitizeGenreIds(work.genreIds as Object | undefined);
  return {
    key: work.key,
    status,
    updatedAtMs: safeUpdatedAtMs,
    category: work.category,
    title: work.title,
    originalTitle: sanitizeOptionalText(work.originalTitle),
    year: sanitizeYear(work.year),
    rating: sanitizeRating(work.rating),
    posterUrl: sanitizeOptionalText(work.posterUrl),
    tmdbPosterPath: sanitizeOptionalText(work.tmdbPosterPath),
    tmdbId: sanitizePositiveInt(work.tmdbId),
    bangumiId: sanitizePositiveInt(work.bangumiId),
    imdbId: sanitizeOptionalText(work.imdbId),
    weekday: sanitizeWeekday(work.weekday),
    genreIds
  };
}

/** Converts a persisted watch-mark snapshot back into a DiscoveryWorkItem for cards and detail navigation. */
export function watchMarkRecordToWorkItem(record: WatchMarkRecord): DiscoveryWorkItem {
  return {
    key: record.key,
    category: record.category,
    title: record.title,
    originalTitle: record.originalTitle,
    year: record.year,
    posterUrl: record.posterUrl,
    tmdbPosterPath: record.tmdbPosterPath,
    rating: record.rating,
    tmdbId: record.tmdbId,
    imdbId: record.imdbId,
    bangumiId: record.bangumiId,
    weekday: record.weekday,
    genreIds: record.genreIds
  };
}

/** Parses serialized watch-mark JSON strictly, skipping malformed entries and deduplicating by key. */
export function parseWatchMarkStoreJson(raw: string): Array<WatchMarkRecord> {
  let parsed: Object;
  try {
    parsed = JSON.parse(raw) as Object;
  } catch (_) {
    return [];
  }
  if (!Array.isArray(parsed)) return [];
  const rows: Array<Object> = parsed as Array<Object>;
  const byKey: Map<string, WatchMarkRecord> = new Map<string, WatchMarkRecord>();
  for (let i: number = 0; i < rows.length; i++) {
    const row: Object = rows[i];
    if (row === null || typeof row !== 'object' || Array.isArray(row)) continue;
    const rec: Record<string, Object> = row as Record<string, Object>;
    const key: string | undefined = sanitizeOptionalText(rec['key']);
    const statusRaw: Object | undefined = rec['status'];
    const updatedRaw: Object | undefined = rec['updatedAtMs'];
    const categoryRaw: Object | undefined = rec['category'];
    const title: string | undefined = sanitizeOptionalText(rec['title']);
    if (key === undefined || !isWatchMarkStatus(statusRaw) ||
      typeof updatedRaw !== 'number' || !Number.isFinite(updatedRaw) || updatedRaw < 0 ||
      !isDiscoveryCategory(categoryRaw) || title === undefined) {
      continue;
    }
    const updatedAtMs: number = Math.trunc(updatedRaw);
    const existing: WatchMarkRecord | undefined = byKey.get(key);
    if (existing !== undefined && existing.updatedAtMs > updatedAtMs) {
      continue;
    }
    const record: WatchMarkRecord = {
      key,
      status: statusRaw as WatchMarkStatus,
      updatedAtMs,
      category: categoryRaw as DiscoveryCategory,
      title,
      originalTitle: sanitizeOptionalText(rec['originalTitle']),
      year: sanitizeYear(rec['year']),
      rating: sanitizeRating(rec['rating']),
      posterUrl: sanitizeOptionalText(rec['posterUrl']),
      tmdbPosterPath: sanitizeOptionalText(rec['tmdbPosterPath']),
      tmdbId: sanitizePositiveInt(rec['tmdbId']),
      bangumiId: sanitizePositiveInt(rec['bangumiId']),
      imdbId: sanitizeOptionalText(rec['imdbId']),
      weekday: sanitizeWeekday(rec['weekday']),
      genreIds: sanitizeGenreIds(rec['genreIds'])
    };
    byKey.set(key, record);
  }
  return Array.from(byKey.values());
}

/** Serializes watch-mark records deterministically sorted by newest first. */
export function serializeWatchMarkStoreJson(records: ReadonlyArray<WatchMarkRecord>): string {
  return JSON.stringify(sortWatchMarkRecords(records));
}

/** Returns a new array sorted by updatedAtMs descending, breaking ties by key ascending. */
export function sortWatchMarkRecords(records: ReadonlyArray<WatchMarkRecord>): Array<WatchMarkRecord> {
  return records.slice().sort((a: WatchMarkRecord, b: WatchMarkRecord): number => {
    if (b.updatedAtMs !== a.updatedAtMs) {
      return b.updatedAtMs - a.updatedAtMs;
    }
    if (a.key < b.key) return -1;
    if (a.key > b.key) return 1;
    return 0;
  });
}

/** Filters watch-mark records by discovery category and status, sorted newest first. */
export function filterWatchMarksByCategory(
  records: ReadonlyArray<WatchMarkRecord>,
  category: DiscoveryCategory,
  status: WatchMarkStatus
): Array<WatchMarkRecord> {
  const matched: Array<WatchMarkRecord> = [];
  for (let i: number = 0; i < records.length; i++) {
    const record: WatchMarkRecord = records[i];
    if (record.category === category && record.status === status) {
      matched.push(record);
    }
  }
  return sortWatchMarkRecords(matched);
}
