import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { sanitizeExternalPosterUrl } from '../media/TmdbModel';
import type { VodProgressRecord } from './UnifiedContinueModel';

const STORE: string = 'xplayer-vod-progress';
const RECORDS: string = 'records';
const LIMIT: number = 200;
const CONTROL_CHAR_RE: RegExp = /[\u0000-\u001F\u007F]/;
const TMDB_POSTER_PATH_RE: RegExp = /^\/[A-Za-z0-9._-]+\.(?:jpg|jpeg|png|webp)$/i;
let writeTail: Promise<void> = Promise.resolve();

function sanitizeThumbPath(raw: string | undefined, cacheDir: string): string | undefined {
  if (typeof raw !== 'string') return undefined;
  const trimmed: string = raw.trim();
  if (trimmed.length === 0 || trimmed.length > 512) return undefined;
  if (CONTROL_CHAR_RE.test(trimmed) || trimmed.includes('..') || trimmed.includes('\\')) return undefined;
  if (!trimmed.startsWith('/')) return undefined;
  const normCache: string = cacheDir.replace(/\/+$/, '');
  if (normCache.length === 0 || !trimmed.startsWith(`${normCache}/`)) return undefined;
  return trimmed;
}

function sanitizeTmdbPosterPath(raw: string | undefined): string | undefined {
  if (typeof raw !== 'string') return undefined;
  const trimmed: string = raw.trim();
  if (trimmed.length === 0 || trimmed.length > 256 || CONTROL_CHAR_RE.test(trimmed)) return undefined;
  return TMDB_POSTER_PATH_RE.test(trimmed) ? trimmed : undefined;
}

function sanitizeRecord(raw: VodProgressRecord, cacheDir: string): VodProgressRecord {
  return {
    workKey: raw.workKey,
    sourceId: raw.sourceId,
    sourceName: raw.sourceName,
    sourceKind: raw.sourceKind,
    title: raw.title,
    episodeLabel: raw.episodeLabel.trim(),
    seasonNumber: raw.seasonNumber,
    episodeNumber: raw.episodeNumber,
    imdbId: raw.imdbId,
    mediaCategory: raw.mediaCategory,
    thumbPath: sanitizeThumbPath(raw.thumbPath, cacheDir),
    posterUrl: sanitizeExternalPosterUrl(raw.posterUrl),
    tmdbPosterPath: sanitizeTmdbPosterPath(raw.tmdbPosterPath),
    positionMs: raw.positionMs,
    durationMs: raw.durationMs,
    updatedAtMs: raw.updatedAtMs
  };
}

function matchesVodProgressKey(
  item: VodProgressRecord,
  workKey: string,
  episodeLabel: string,
  seasonNumber?: number
): boolean {
  return item.workKey === workKey &&
    item.episodeLabel.trim() === episodeLabel.trim() &&
    (item.seasonNumber ?? 0) === (seasonNumber ?? 0);
}

export class VodProgressStore {
  private readonly context: common.UIAbilityContext;

  constructor(context: common.UIAbilityContext) {
    this.context = context;
  }

  async readEntry(workKey: string, episodeLabel: string, seasonNumber?: number): Promise<VodProgressRecord | undefined> {
    await writeTail;
    const storage: preferences.Preferences = await preferences.getPreferences(this.context, STORE);
    return (await this.records(storage)).find((item: VodProgressRecord): boolean =>
      matchesVodProgressKey(item, workKey, episodeLabel, seasonNumber));
  }

  async loadAll(): Promise<Array<VodProgressRecord>> {
    await writeTail;
    const storage: preferences.Preferences = await preferences.getPreferences(this.context, STORE);
    return await this.records(storage);
  }

  write(entry: VodProgressRecord): Promise<void> {
    const clean: VodProgressRecord = sanitizeRecord(entry, this.context.cacheDir);
    return this.update(clean.workKey, clean.episodeLabel, clean.seasonNumber, clean);
  }

  remove(workKey: string, episodeLabel: string, seasonNumber?: number): Promise<void> {
    return this.update(workKey, episodeLabel, seasonNumber);
  }

  clear(): Promise<void> {
    const pending: Promise<void> = writeTail.then(async (): Promise<void> => {
      const storage: preferences.Preferences = await preferences.getPreferences(this.context, STORE);
      await storage.clear();
      await storage.flush();
    });
    writeTail = pending.catch((): void => {});
    return pending;
  }

  private update(workKey: string, episodeLabel: string, seasonNumber?: number, entry?: VodProgressRecord): Promise<void> {
    const pending: Promise<void> = writeTail.then(async (): Promise<void> => {
      const storage: preferences.Preferences = await preferences.getPreferences(this.context, STORE);
      const current: Array<VodProgressRecord> = await this.records(storage);
      const next: Array<VodProgressRecord> = current.filter((item: VodProgressRecord): boolean =>
        !matchesVodProgressKey(item, workKey, episodeLabel, seasonNumber));
      if (entry !== undefined && entry.positionMs > 0) next.unshift(entry);
      await storage.put(RECORDS, JSON.stringify(next.slice(0, LIMIT)));
      await storage.flush();
    });
    writeTail = pending.catch((): void => {});
    return pending;
  }

  private async records(storage: preferences.Preferences): Promise<Array<VodProgressRecord>> {
    try {
      const raw: string = await storage.get(RECORDS, '[]') as string;
      const parsed: Array<VodProgressRecord> = JSON.parse(raw) as Array<VodProgressRecord>;
      return Array.isArray(parsed) ? parsed : [];
    } catch (_) {
      return [];
    }
  }
}
