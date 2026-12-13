import { fileIo as fs } from '@kit.CoreFileKit';
import { isCacheFresh } from '../media/TmdbDetailModel';
import { MediaRatings } from '../media/RatingModel';

interface CachedRatingEnvelope {
  readonly savedAtMs: number;
  readonly ratings: MediaRatings;
}

const IMDB_ID_RE: RegExp = /^tt\d{5,12}$/;

function safeKey(raw: string): string {
  const cleaned: string = raw.trim().replace(/[^A-Za-z0-9_-]/g, '_');
  return cleaned.length > 0 ? cleaned.slice(0, 64) : 'default';
}

function validTen(raw: Object | undefined): number | undefined {
  return typeof raw === 'number' && Number.isFinite(raw) && raw > 0 && raw <= 10 ? raw : undefined;
}

function validHundred(raw: Object | undefined): number | undefined {
  return typeof raw === 'number' && Number.isFinite(raw) && raw > 0 && raw <= 100 ? raw : undefined;
}

function validPositiveInt(raw: Object | undefined): number | undefined {
  return typeof raw === 'number' && Number.isInteger(raw) && raw > 0 ? raw : undefined;
}

function parseEnvelope(rawJson: string, nowMs: number): MediaRatings | undefined {
  try {
    const raw: Object = JSON.parse(rawJson) as Object;
    if (raw === null || typeof raw !== 'object' || Array.isArray(raw)) return undefined;
    const env: Record<string, Object> = raw as Record<string, Object>;
    const savedAtMs: Object | undefined = env['savedAtMs'];
    const rObj: Object | undefined = env['ratings'];
    if (typeof savedAtMs !== 'number' || !isCacheFresh(savedAtMs, nowMs)) return undefined;
    if (rObj === null || typeof rObj !== 'object' || Array.isArray(rObj)) return undefined;
    const r: Record<string, Object> = rObj as Record<string, Object>;

    const rawImdbId: Object | undefined = r['imdbId'];
    const imdbId: string | undefined = typeof rawImdbId === 'string' && IMDB_ID_RE.test(rawImdbId.trim())
      ? rawImdbId.trim()
      : undefined;
    const imdb: number | undefined = validTen(r['imdb']);
    const bangumiId: number | undefined = validPositiveInt(r['bangumiId']);
    const bangumi: number | undefined = validTen(r['bangumi']);
    const anilistId: number | undefined = validPositiveInt(r['anilistId']);
    const anilist: number | undefined = validHundred(r['anilist']);

    let imdbSeasons: Record<string, number> | undefined = undefined;
    const rawSeasons: Object | undefined = r['imdbSeasons'];
    if (rawSeasons !== null && typeof rawSeasons === 'object' && !Array.isArray(rawSeasons)) {
      const seasonsRec: Record<string, number> = {};
      let count: number = 0;
      for (const k of Object.keys(rawSeasons)) {
        if (!/^\d{1,3}$/.test(k)) continue;
        const val: number | undefined = validTen((rawSeasons as Record<string, Object>)[k]);
        if (val !== undefined) {
          seasonsRec[k] = val;
          count += 1;
        }
      }
      if (count > 0) imdbSeasons = seasonsRec;
    }

    return { imdbId, imdb, imdbSeasons, bangumiId, bangumi, anilistId, anilist };
  } catch (_) {
    return undefined;
  }
}

export async function clearRatingsCache(cacheDir: string): Promise<void> {
  const dir: string = `${cacheDir}/ratings`;
  try {
    if (await fs.access(dir)) {
      await fs.rmdir(dir);
    }
  } catch (_) {
    // best effort: already gone
  }
}

/** Disk cache under `${cacheDir}/ratings` storing multi-source ratings with a 7-day TTL. */
export class RatingCache {
  private readonly dir: string;

  constructor(cacheDir: string) {
    this.dir = `${cacheDir}/ratings`;
  }

  private pathFor(key: string): string {
    return `${this.dir}/${safeKey(key)}.json`;
  }

  async get(key: string): Promise<MediaRatings | undefined> {
    const target: string = this.pathFor(key);
    try {
      if (!(await fs.access(target))) return undefined;
      const raw: string = await fs.readText(target);
      return parseEnvelope(raw, Date.now());
    } catch (_) {
      return undefined;
    }
  }

  async put(key: string, ratings: MediaRatings): Promise<void> {
    const envelope: CachedRatingEnvelope = { savedAtMs: Date.now(), ratings };
    await this.writeAtomic(this.pathFor(key), JSON.stringify(envelope));
  }

  async delete(key: string): Promise<void> {
    try {
      const target: string = this.pathFor(key);
      if (await fs.access(target)) {
        await fs.unlink(target);
      }
    } catch (_) {
      // best effort
    }
  }

  private async writeAtomic(target: string, content: string): Promise<void> {
    const part: string = `${target}.part`;
    try {
      try {
        await fs.mkdir(this.dir);
      } catch (_) {
        // already exists
      }
      const file: fs.File = await fs.open(part, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
      try {
        await fs.write(file.fd, content);
      } finally {
        await fs.close(file);
      }
      await fs.rename(part, target);
    } catch (_) {
      try {
        await fs.unlink(part);
      } catch (_) {
        // best-effort cleanup
      }
    }
  }
}
