import { http } from '@kit.NetworkKit';
import { fetchBtHttp } from './BtHttp';
import { BtResourceItem } from './BtRssModel';
import {
  MAX_STREMIO_JSON_BYTES,
  buildStremioStreamUrl,
  parseStremioHttpStreams,
  parseStremioStreams
} from './BtStremioModel';
import { BtSourceRule } from './BtSubscriptionModel';
import { VodStreamCandidate } from './VodModel';

export interface StremioQueryBundle {
  readonly btItems: Array<BtResourceItem>;
  readonly vodStreams: Array<VodStreamCandidate>;
}

interface RawBundleCacheEntry {
  readonly expiresMs: number;
  readonly bundle: StremioQueryBundle;
}

const RULE_BUNDLE_CACHE_TTL_MS: number = 5 * 60 * 1000;
const MAX_CACHE_ENTRIES: number = 64;
const STREMIO_REQUEST_HEADERS: Record<string, string> = {
  'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
  'Accept': 'application/json'
};

export class BtStremioClient {
  private static readonly bundleCache: Map<string, RawBundleCacheEntry> = new Map<string, RawBundleCacheEntry>();
  private static readonly inFlight: Map<string, Promise<StremioQueryBundle>> = new Map<string, Promise<StremioQueryBundle>>();

  private static setBundleCacheEntry(key: string, value: RawBundleCacheEntry): void {
    const now: number = Date.now();
    const keys: Array<string> = Array.from(BtStremioClient.bundleCache.keys());
    for (let i: number = 0; i < keys.length; i++) {
      const k: string = keys[i];
      const existing: RawBundleCacheEntry | undefined = BtStremioClient.bundleCache.get(k);
      if (existing !== undefined && existing.expiresMs <= now) {
        BtStremioClient.bundleCache.delete(k);
      }
    }
    if (BtStremioClient.bundleCache.has(key)) {
      BtStremioClient.bundleCache.delete(key);
    }
    while (BtStremioClient.bundleCache.size >= MAX_CACHE_ENTRIES) {
      const oldest: string | undefined = BtStremioClient.bundleCache.keys().next().value;
      if (oldest === undefined) break;
      BtStremioClient.bundleCache.delete(oldest);
    }
    BtStremioClient.bundleCache.set(key, value);
  }

  static async queryMovieBundle(
    rule: BtSourceRule,
    imdbId: string,
    forceRefresh: boolean = false
  ): Promise<StremioQueryBundle> {
    const url: string | undefined = buildStremioStreamUrl(rule.searchUrl, 'movie', imdbId);
    if (url === undefined) return { btItems: [], vodStreams: [] };
    const cacheKey: string = `${rule.id}|${rule.searchUrl}|movie|${imdbId.trim().toLowerCase()}`;
    return BtStremioClient.fetchBundle(cacheKey, url, rule, undefined, undefined, forceRefresh);
  }

  static async queryEpisodeBundle(
    rule: BtSourceRule,
    imdbId: string,
    season: number,
    episode: number,
    forceRefresh: boolean = false
  ): Promise<StremioQueryBundle> {
    const url: string | undefined = buildStremioStreamUrl(rule.searchUrl, 'series', imdbId, season, episode);
    if (url === undefined) return { btItems: [], vodStreams: [] };
    const cacheKey: string = `${rule.id}|${rule.searchUrl}|series|${imdbId.trim().toLowerCase()}:${season}:${episode}`;
    return BtStremioClient.fetchBundle(cacheKey, url, rule, season, episode, forceRefresh);
  }

  static async queryMovie(rule: BtSourceRule, imdbId: string): Promise<Array<BtResourceItem>> {
    const bundle: StremioQueryBundle = await BtStremioClient.queryMovieBundle(rule, imdbId);
    return bundle.btItems.slice();
  }

  static async queryEpisode(
    rule: BtSourceRule,
    imdbId: string,
    season: number,
    episode: number
  ): Promise<Array<BtResourceItem>> {
    const bundle: StremioQueryBundle = await BtStremioClient.queryEpisodeBundle(rule, imdbId, season, episode);
    return bundle.btItems.slice();
  }

  private static async fetchBundle(
    cacheKey: string,
    url: string,
    rule: BtSourceRule,
    season?: number,
    episode?: number,
    forceRefresh: boolean = false
  ): Promise<StremioQueryBundle> {
    if (!forceRefresh) {
      const cached: RawBundleCacheEntry | undefined = BtStremioClient.bundleCache.get(cacheKey);
      if (cached !== undefined && cached.expiresMs > Date.now()) {
        return {
          btItems: cached.bundle.btItems.slice(),
          vodStreams: cached.bundle.vodStreams.slice()
        };
      }
      const pending: Promise<StremioQueryBundle> | undefined = BtStremioClient.inFlight.get(cacheKey);
      if (pending !== undefined) {
        return pending;
      }
    }
    const task: Promise<StremioQueryBundle> = (async (): Promise<StremioQueryBundle> => {
      const data: string | ArrayBuffer = await fetchBtHttp(
        url,
        http.HttpDataType.STRING,
        MAX_STREMIO_JSON_BYTES,
        12000,
        STREMIO_REQUEST_HEADERS
      );
      if (typeof data !== 'string') throw new Error('BT_STREMIO_FAILED');
      const btItems: Array<BtResourceItem> = parseStremioStreams(data, rule.id, rule.name);
      const vodStreams: Array<VodStreamCandidate> = parseStremioHttpStreams(
        data,
        rule.id,
        rule.name,
        season !== undefined && episode !== undefined ? { seasonNumber: season, episodeNumber: episode } : undefined
      );
      const bundle: StremioQueryBundle = { btItems, vodStreams };
      BtStremioClient.setBundleCacheEntry(cacheKey, {
        expiresMs: Date.now() + RULE_BUNDLE_CACHE_TTL_MS,
        bundle: {
          btItems: btItems.slice(),
          vodStreams: vodStreams.slice()
        }
      });
      return bundle;
    })();
    if (!forceRefresh) {
      BtStremioClient.inFlight.set(cacheKey, task);
    }
    try {
      return await task;
    } finally {
      if (BtStremioClient.inFlight.get(cacheKey) === task) {
        BtStremioClient.inFlight.delete(cacheKey);
      }
    }
  }
}
