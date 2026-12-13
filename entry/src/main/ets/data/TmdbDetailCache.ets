import { fileIo as fs } from '@kit.CoreFileKit';
import { TmdbKind } from '../media/TmdbModel';
import { TmdbDetailInfo, TmdbEpisodeInfo, TmdbSeasonData, isCacheFresh } from '../media/TmdbDetailModel';

const IMAGE_PATH_RE: RegExp = /^\/[A-Za-z0-9_-]+\.(?:jpg|png)$/;

interface CachedDetailEnvelope {
  readonly savedAtMs: number;
  readonly language: string;
  readonly detail: TmdbDetailInfo;
}

interface CachedSeasonEnvelope {
  readonly savedAtMs: number;
  readonly language: string;
  readonly episodes: Array<TmdbEpisodeInfo>;
  readonly images: boolean; // marks envelopes written with season art; older ones are refetched
  readonly posterPath?: string;
  readonly backdropPath?: string;
  readonly voteAverage?: number;
}

function safeSegment(raw: string): string {
  const cleaned: string = raw.trim().replace(/[^A-Za-z0-9_-]/g, '_');
  return cleaned.length > 0 ? cleaned.slice(0, 32) : 'default';
}

function sanitizePath(raw: Object | undefined): string | undefined {
  return typeof raw === 'string' && IMAGE_PATH_RE.test(raw) ? raw : undefined;
}

function parseDetailEnvelope(
  rawJson: string,
  expectedKind: TmdbKind,
  expectedId: number,
  expectedLanguage: string,
  nowMs: number
): TmdbDetailInfo | undefined {
  try {
    const raw: Object = JSON.parse(rawJson) as Object;
    if (raw === null || typeof raw !== 'object' || Array.isArray(raw)) return undefined;
    const env: Record<string, Object> = raw as Record<string, Object>;
    const savedAtMs: Object | undefined = env['savedAtMs'];
    const language: Object | undefined = env['language'];
    const detailObj: Object | undefined = env['detail'];
    if (typeof savedAtMs !== 'number' || !isCacheFresh(savedAtMs, nowMs)) return undefined;
    if (language !== expectedLanguage) return undefined;
    if (detailObj === null || typeof detailObj !== 'object' || Array.isArray(detailObj)) return undefined;

    const d: Record<string, Object> = detailObj as Record<string, Object>;
    const id: Object | undefined = d['id'];
    const kind: Object | undefined = d['kind'];
    const title: Object | undefined = d['title'];
    const overview: Object | undefined = d['overview'];
    const rawGenres: Object | undefined = d['genres'];
    if (id !== expectedId || kind !== expectedKind) return undefined;
    if (typeof title !== 'string' || title.trim().length === 0) return undefined;
    if (!Array.isArray(rawGenres)) return undefined;

    const genres: Array<string> = [];
    for (const g of rawGenres as Array<Object>) {
      if (typeof g === 'string' && g.trim().length > 0) genres.push(g.trim());
    }
    const rawYear: Object | undefined = d['year'];
    const year: number | undefined = typeof rawYear === 'number' && Number.isInteger(rawYear) && rawYear > 0
      ? rawYear
      : undefined;
    const rawVote: Object | undefined = d['voteAverage'];
    const voteAverage: number | undefined = typeof rawVote === 'number' && Number.isFinite(rawVote) && rawVote >= 0
      ? rawVote
      : undefined;
    const rawOriginalTitle: Object | undefined = d['originalTitle'];
    const originalTitle: string | undefined = typeof rawOriginalTitle === 'string' && rawOriginalTitle.trim().length > 0
      ? rawOriginalTitle.trim()
      : undefined;
    const rawImdbId: Object | undefined = d['imdbId'];
    const imdbId: string | undefined = typeof rawImdbId === 'string' && /^tt\d{5,12}$/.test(rawImdbId.trim())
      ? rawImdbId.trim()
      : undefined;
    const originCountries: Array<string> = [];
    if (Array.isArray(d['originCountries'])) {
      for (const c of d['originCountries'] as Array<Object>) {
        if (typeof c === 'string' && c.trim().length > 0) originCountries.push(c.trim().toUpperCase());
      }
    }
    const isAnimation: boolean = d['isAnimation'] === true;
    const hasExternalIds: boolean = d['hasExternalIds'] === true;
    const rawSeasons: Object | undefined = d['numberOfSeasons'];
    const rawEpisodes: Object | undefined = d['numberOfEpisodes'];

    return {
      id: expectedId,
      kind: expectedKind,
      title: title.trim(),
      originalTitle,
      year,
      genres,
      originCountries: originCountries.length > 0 ? originCountries : undefined,
      isAnimation: isAnimation ? true : undefined,
      imdbId,
      hasExternalIds: hasExternalIds ? true : undefined,
      voteAverage,
      numberOfSeasons: typeof rawSeasons === 'number' && Number.isSafeInteger(rawSeasons) ? rawSeasons : undefined,
      numberOfEpisodes: typeof rawEpisodes === 'number' && Number.isSafeInteger(rawEpisodes) ? rawEpisodes : undefined,
      overview: typeof overview === 'string' ? overview : '',
      backdropPath: sanitizePath(d['backdropPath']),
      posterPath: sanitizePath(d['posterPath'])
    };
  } catch (_) {
    return undefined;
  }
}

function parseSeasonEnvelope(
  rawJson: string,
  expectedLanguage: string,
  nowMs: number
): TmdbSeasonData | undefined {
  try {
    const raw: Object = JSON.parse(rawJson) as Object;
    if (raw === null || typeof raw !== 'object' || Array.isArray(raw)) return undefined;
    const env: Record<string, Object> = raw as Record<string, Object>;
    const savedAtMs: Object | undefined = env['savedAtMs'];
    const language: Object | undefined = env['language'];
    const rawEpisodes: Object | undefined = env['episodes'];
    if (typeof savedAtMs !== 'number' || !isCacheFresh(savedAtMs, nowMs)) return undefined;
    if (language !== expectedLanguage || !Array.isArray(rawEpisodes) || env['images'] !== true) return undefined;

    const out: Map<number, TmdbEpisodeInfo> = new Map<number, TmdbEpisodeInfo>();
    for (const item of rawEpisodes as Array<Object>) {
      if (item === null || typeof item !== 'object' || Array.isArray(item)) continue;
      const row: Record<string, Object> = item as Record<string, Object>;
      const epNum: Object | undefined = row['episodeNumber'];
      if (typeof epNum !== 'number' || !Number.isInteger(epNum) || epNum < 0) continue;
      const rawName: Object | undefined = row['name'];
      const name: string = typeof rawName === 'string' ? rawName : '';
      const stillPath: string | undefined = sanitizePath(row['stillPath']);
      out.set(epNum, {
        episodeNumber: epNum,
        name,
        stillPath
      });
    }
    const rawSeasonVote: Object | undefined = env['voteAverage'];
    const voteAverage: number | undefined = typeof rawSeasonVote === 'number' && Number.isFinite(rawSeasonVote) && rawSeasonVote > 0
      ? rawSeasonVote
      : undefined;
    return {
      episodes: out,
      posterPath: sanitizePath(env['posterPath']),
      backdropPath: sanitizePath(env['backdropPath']),
      voteAverage
    };
  } catch (_) {
    return undefined;
  }
}

/** Disk cache under `${cacheDir}/tmdb-detail` storing per-item TMDB details and seasons with a 7-day TTL. */
export class TmdbDetailCache {
  private readonly dir: string;

  constructor(cacheDir: string) {
    this.dir = `${cacheDir}/tmdb-detail`;
  }

  private detailPath(kind: TmdbKind, id: number, language: string): string {
    return `${this.dir}/${kind}_${Math.trunc(id)}_${safeSegment(language)}.json`;
  }

  private seasonPath(tvId: number, seasonNumber: number, language: string): string {
    return `${this.dir}/tv_${Math.trunc(tvId)}_s${Math.trunc(seasonNumber)}_${safeSegment(language)}.json`;
  }

  async getDetail(kind: TmdbKind, id: number, language: string): Promise<TmdbDetailInfo | undefined> {
    if (!Number.isInteger(id) || id <= 0) return undefined;
    const path: string = this.detailPath(kind, id, language);
    try {
      if (!(await fs.access(path))) return undefined;
      const raw: string = await fs.readText(path);
      return parseDetailEnvelope(raw, kind, id, language, Date.now());
    } catch (_) {
      return undefined;
    }
  }

  async putDetail(kind: TmdbKind, id: number, language: string, info: TmdbDetailInfo): Promise<void> {
    if (!Number.isInteger(id) || id <= 0) return;
    const envelope: CachedDetailEnvelope = {
      savedAtMs: Date.now(),
      language,
      detail: info
    };
    await this.writeAtomic(this.detailPath(kind, id, language), JSON.stringify(envelope));
  }

  async getSeason(tvId: number, seasonNumber: number, language: string): Promise<TmdbSeasonData | undefined> {
    if (!Number.isInteger(tvId) || tvId <= 0 || !Number.isInteger(seasonNumber) || seasonNumber < 0) {
      return undefined;
    }
    const path: string = this.seasonPath(tvId, seasonNumber, language);
    try {
      if (!(await fs.access(path))) return undefined;
      const raw: string = await fs.readText(path);
      return parseSeasonEnvelope(raw, language, Date.now());
    } catch (_) {
      return undefined;
    }
  }

  async putSeason(
    tvId: number,
    seasonNumber: number,
    language: string,
    data: TmdbSeasonData
  ): Promise<void> {
    if (!Number.isInteger(tvId) || tvId <= 0 || !Number.isInteger(seasonNumber) || seasonNumber < 0) {
      return;
    }
    const envelope: CachedSeasonEnvelope = {
      savedAtMs: Date.now(),
      language,
      episodes: Array.from(data.episodes.values()),
      images: true,
      posterPath: data.posterPath,
      backdropPath: data.backdropPath,
      voteAverage: data.voteAverage
    };
    await this.writeAtomic(this.seasonPath(tvId, seasonNumber, language), JSON.stringify(envelope));
  }

  async clear(): Promise<void> {
    try {
      if (await fs.access(this.dir)) {
        await fs.rmdir(this.dir);
      }
    } catch (_) {
      // best effort: already gone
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
        // best effort
      }
    }
  }
}
