import { BtJsonQueryContext, BtJsonSourceClient } from './BtJsonSourceClient';
import { filterBtItemsByRelevance, filterBtQualityBaseline } from './BtQualityModel';
import { BtResourceItem, BtSiteFilter, BtSiteId, filterBtItems } from './BtRssModel';
import { BtStremioClient, StremioQueryBundle } from './BtStremioClient';
import { GenericRssClient } from './GenericRssClient';
import { BtSourceCategory, BtSourceRule } from './BtSubscriptionModel';
import { BtSubscriptionService } from './BtSubscriptionService';
import { VodStreamCandidate } from './VodModel';

export interface BtEndpoints {
  readonly mikanBaseUrl: string;
  readonly dmhyBaseUrl: string;
}

export interface BtSearchContext {
  readonly category?: BtSourceCategory;
  readonly imdbId?: string;
  readonly season?: number;
  readonly episode?: number;
  readonly year?: number;
  readonly expectedTitles?: ReadonlyArray<string>;
}

export interface BtSearchResult {
  readonly items: Array<BtResourceItem>;
  readonly failedSites: Array<BtSiteId>;
  readonly sources: Array<BtSourceRule>;
}

export interface StremioVodQueryResult {
  readonly streams: Array<VodStreamCandidate>;
  readonly failedSites: Array<BtSiteId>;
  readonly sources: Array<BtSourceRule>;
}

interface BtSiteResult {
  readonly site: BtSiteId;
  readonly items: Array<BtResourceItem> | undefined;
}

interface StremioCombinedResult {
  readonly items: Array<BtResourceItem>;
  readonly vodStreams: Array<VodStreamCandidate>;
  readonly failedSites: Array<BtSiteId>;
  readonly sources: Array<BtSourceRule>;
}

interface StremioCombinedCacheEntry {
  readonly expiresMs: number;
  readonly result: StremioCombinedResult;
}

const STREMIO_EPISODE_CACHE_TTL_MS: number = 5 * 60 * 1000;
const MAX_CACHE_ENTRIES: number = 64;

function resolutionRank(resolution: string | undefined): number {
  if (resolution === '2160p') return 4;
  if (resolution === '1080p') return 3;
  if (resolution === '720p') return 2;
  if (resolution === '480p') return 1;
  return 0;
}

function dedupeAndSortVodStreams(raw: ReadonlyArray<VodStreamCandidate>): Array<VodStreamCandidate> {
  const seen: Set<string> = new Set<string>();
  const list: Array<VodStreamCandidate> = [];
  for (let i: number = 0; i < raw.length; i++) {
    const item: VodStreamCandidate = raw[i];
    const key: string = item.streamUrl ?? item.id;
    if (seen.has(key)) continue;
    seen.add(key);
    list.push(item);
  }
  list.sort((a: VodStreamCandidate, b: VodStreamCandidate): number => {
    const diff: number = resolutionRank(b.resolution) - resolutionRank(a.resolution);
    if (diff !== 0) return diff;
    const srcDiff: number = a.sourceName.localeCompare(b.sourceName);
    if (srcDiff !== 0) return srcDiff;
    return a.id.localeCompare(b.id);
  });
  return list;
}

export class BtSourceService {
  private static readonly stremioCache: Map<string, StremioCombinedCacheEntry> =
    new Map<string, StremioCombinedCacheEntry>();
  private static readonly stremioInFlight: Map<string, Promise<StremioCombinedResult>> =
    new Map<string, Promise<StremioCombinedResult>>();

  private static setStremioCacheEntry(key: string, value: StremioCombinedCacheEntry): void {
    const now: number = Date.now();
    const keys: Array<string> = Array.from(BtSourceService.stremioCache.keys());
    for (let i: number = 0; i < keys.length; i++) {
      const k: string = keys[i];
      const existing: StremioCombinedCacheEntry | undefined = BtSourceService.stremioCache.get(k);
      if (existing !== undefined && existing.expiresMs <= now) {
        BtSourceService.stremioCache.delete(k);
      }
    }
    if (BtSourceService.stremioCache.has(key)) {
      BtSourceService.stremioCache.delete(key);
    }
    while (BtSourceService.stremioCache.size >= MAX_CACHE_ENTRIES) {
      const oldest: string | undefined = BtSourceService.stremioCache.keys().next().value;
      if (oldest === undefined) break;
      BtSourceService.stremioCache.delete(oldest);
    }
    BtSourceService.stremioCache.set(key, value);
  }

  static async query(keyword: string, site: BtSiteFilter, _endpoints: BtEndpoints, cacheDir: string,
    onBatch?: (result: BtSearchResult, completed: number, total: number) => boolean,
    context?: BtSearchContext): Promise<BtSearchResult> {
    const term: string = keyword.trim().replace(/\s+/g, ' ');
    const sources: Array<BtSourceRule> = await BtSubscriptionService.forCache(cacheDir).activeRssRules();
    const selected: Array<BtSourceRule> = sources.filter((rule: BtSourceRule): boolean => site === 'all' || rule.id === site);
    return BtSourceService.runQueries(selected, term, sources, onBatch, context);
  }

  static async queryByCategory(keyword: string, category: BtSourceCategory, site: BtSiteFilter, _endpoints: BtEndpoints,
    cacheDir: string,
    onBatch?: (result: BtSearchResult, completed: number, total: number) => boolean,
    context?: BtSearchContext): Promise<BtSearchResult> {
    const term: string = keyword.trim().replace(/\s+/g, ' ');
    const sources: Array<BtSourceRule> = await BtSubscriptionService.forCache(cacheDir).activeRulesForCategory(category);
    const selected: Array<BtSourceRule> = sources.filter((rule: BtSourceRule): boolean => site === 'all' || rule.id === site);
    const effectiveContext: BtSearchContext = context === undefined
      ? { category }
      : {
          category: context.category ?? category,
          imdbId: context.imdbId,
          season: context.season,
          episode: context.episode,
          year: context.year,
          expectedTitles: context.expectedTitles
        };
    return BtSourceService.runQueries(selected, term, sources, onBatch, effectiveContext);
  }

  static async queryStremioEpisode(
    imdbId: string,
    season: number,
    episode: number,
    cacheDir: string,
    forceRefresh: boolean = false
  ): Promise<BtSearchResult> {
    const combined: StremioCombinedResult = await BtSourceService.queryStremioCombined(
      'series',
      imdbId,
      cacheDir,
      forceRefresh,
      season,
      episode
    );
    return {
      items: combined.items.slice(),
      failedSites: combined.failedSites.slice(),
      sources: combined.sources.slice()
    };
  }

  static async queryStremioMovieStreams(
    imdbId: string,
    cacheDir: string,
    forceRefresh: boolean = false
  ): Promise<StremioVodQueryResult> {
    const combined: StremioCombinedResult = await BtSourceService.queryStremioCombined(
      'movie',
      imdbId,
      cacheDir,
      forceRefresh,
      undefined,
      undefined,
      true
    );
    return {
      streams: combined.vodStreams.slice(),
      failedSites: combined.failedSites.slice(),
      sources: combined.sources.slice()
    };
  }

  static async queryStremioEpisodeStreams(
    imdbId: string,
    season: number,
    episode: number,
    cacheDir: string,
    forceRefresh: boolean = false
  ): Promise<StremioVodQueryResult> {
    const combined: StremioCombinedResult = await BtSourceService.queryStremioCombined(
      'series',
      imdbId,
      cacheDir,
      forceRefresh,
      season,
      episode,
      true
    );
    return {
      streams: combined.vodStreams.slice(),
      failedSites: combined.failedSites.slice(),
      sources: combined.sources.slice()
    };
  }

  private static async queryStremioCombined(
    mediaType: 'movie' | 'series',
    imdbId: string,
    cacheDir: string,
    forceRefresh: boolean,
    season?: number,
    episode?: number,
    vodOnly: boolean = false
  ): Promise<StremioCombinedResult> {
    const id: string = imdbId.trim();
    const category: BtSourceCategory = mediaType === 'movie' ? 'movie' : 'tv';
    const subService: BtSubscriptionService = BtSubscriptionService.forCache(cacheDir);
    const sources: Array<BtSourceRule> = vodOnly
      ? await subService.activeVodStremioRules(category)
      : await subService.activeStremioRules(category);
    if (id.length === 0 || sources.length === 0) {
      return { items: [], vodStreams: [], failedSites: [], sources };
    }
    if (mediaType === 'series' && (season === undefined || episode === undefined || season <= 0 || episode <= 0)) {
      return { items: [], vodStreams: [], failedSites: [], sources };
    }
    const sourceSig: string = sources
      .map((s: BtSourceRule): string => `${s.id}@${s.searchUrl}`)
      .sort()
      .join('|');
    const cacheKey: string = mediaType === 'movie'
      ? `movie:${id.toLowerCase()}|${sourceSig}`
      : `series:${id.toLowerCase()}:${season}:${episode}|${sourceSig}`;
    if (!forceRefresh) {
      const cached: StremioCombinedCacheEntry | undefined = BtSourceService.stremioCache.get(cacheKey);
      if (cached !== undefined && cached.expiresMs > Date.now()) {
        return {
          items: cached.result.items.slice(),
          vodStreams: cached.result.vodStreams.slice(),
          failedSites: cached.result.failedSites.slice(),
          sources: cached.result.sources.slice()
        };
      }
      const pending: Promise<StremioCombinedResult> | undefined = BtSourceService.stremioInFlight.get(cacheKey);
      if (pending !== undefined) {
        return pending;
      }
    }
    const task: Promise<StremioCombinedResult> = BtSourceService.fetchStremioCombined(
      mediaType,
      id,
      sources,
      cacheKey,
      forceRefresh,
      season,
      episode
    );
    if (!forceRefresh) {
      BtSourceService.stremioInFlight.set(cacheKey, task);
    }
    try {
      return await task;
    } finally {
      if (BtSourceService.stremioInFlight.get(cacheKey) === task) {
        BtSourceService.stremioInFlight.delete(cacheKey);
      }
    }
  }

  private static async fetchStremioCombined(
    mediaType: 'movie' | 'series',
    id: string,
    sources: Array<BtSourceRule>,
    cacheKey: string,
    forceRefresh: boolean,
    season?: number,
    episode?: number
  ): Promise<StremioCombinedResult> {
    const items: Array<BtResourceItem> = [];
    const vodStreams: Array<VodStreamCandidate> = [];
    const failedSites: Array<BtSiteId> = [];
    let nextIndex: number = 0;
    const workerCount: number = Math.min(4, sources.length);
    const runWorker = async (): Promise<void> => {
      while (true) {
        const idx: number = nextIndex;
        if (idx >= sources.length) break;
        nextIndex += 1;
        const rule: BtSourceRule = sources[idx];
        try {
          const bundle: StremioQueryBundle = mediaType === 'movie'
            ? await BtStremioClient.queryMovieBundle(rule, id, forceRefresh)
            : await BtStremioClient.queryEpisodeBundle(rule, id, season ?? 1, episode ?? 1, forceRefresh);
          items.push(...bundle.btItems);
          vodStreams.push(...bundle.vodStreams);
        } catch (_) {
          failedSites.push(rule.id);
        }
      }
    };
    const workers: Array<Promise<void>> = [];
    for (let i: number = 0; i < workerCount; i++) {
      workers.push(runWorker());
    }
    await Promise.all(workers);
    const result: StremioCombinedResult = {
      items: filterBtItems(items, 'all', '', ''),
      vodStreams: dedupeAndSortVodStreams(vodStreams),
      failedSites,
      sources
    };
    if (failedSites.length === 0 || result.items.length > 0 || result.vodStreams.length > 0) {
      BtSourceService.setStremioCacheEntry(cacheKey, {
        expiresMs: Date.now() + STREMIO_EPISODE_CACHE_TTL_MS,
        result: {
          items: result.items.slice(),
          vodStreams: result.vodStreams.slice(),
          failedSites: result.failedSites.slice(),
          sources: result.sources.slice()
        }
      });
    }
    return result;
  }

  private static finalizeItems(items: ReadonlyArray<BtResourceItem>, term: string, context?: BtSearchContext): Array<BtResourceItem> {
    const sorted: Array<BtResourceItem> = filterBtItems(items, 'all', '', '');
    const needsRelevance: boolean = context !== undefined &&
      (context.year !== undefined || (context.expectedTitles !== undefined && context.expectedTitles.length > 0));
    if (needsRelevance) {
      return filterBtItemsByRelevance(sorted, {
        keyword: term.length > 0 ? term : undefined,
        year: context!.year,
        expectedTitles: context!.expectedTitles,
        category: context!.category
      });
    }
    if (context?.category === 'movie' || context?.category === 'tv') {
      return filterBtQualityBaseline(sorted, context.category);
    }
    return sorted;
  }

  private static async runQueries(selected: Array<BtSourceRule>, term: string, sources: Array<BtSourceRule>,
    onBatch?: (result: BtSearchResult, completed: number, total: number) => boolean,
    context?: BtSearchContext): Promise<BtSearchResult> {
    const items: Array<BtResourceItem> = [];
    const failedSites: Array<BtSiteId> = [];
    const total: number = selected.length;
    if (total === 0) {
      return { items: [], failedSites: [], sources };
    }
    let nextIndex: number = 0;
    let completed: number = 0;
    let stopped: boolean = false;
    const workerCount: number = Math.min(4, total);
    const runWorker = async (): Promise<void> => {
      while (!stopped) {
        const idx: number = nextIndex;
        if (idx >= total) break;
        nextIndex += 1;
        const result: BtSiteResult = await BtSourceService.collect(selected[idx], term, context);
        if (result.items === undefined) failedSites.push(result.site);
        else items.push(...result.items);
        completed += 1;
        if (!stopped && onBatch !== undefined &&
          !onBatch({
            items: BtSourceService.finalizeItems(items, term, context),
            failedSites: failedSites.slice(),
            sources
          }, completed, total)) {
          stopped = true;
        }
      }
    };
    const workers: Array<Promise<void>> = [];
    for (let i: number = 0; i < workerCount; i++) {
      workers.push(runWorker());
    }
    await Promise.all(workers);
    return { items: BtSourceService.finalizeItems(items, term, context), failedSites, sources };
  }

  private static async collect(rule: BtSourceRule, term: string, context?: BtSearchContext): Promise<BtSiteResult> {
    const site: BtSiteId = rule.id;
    try {
      if (rule.factoryId === 'stremio') {
        const imdbId: string = context?.imdbId !== undefined ? context.imdbId.trim() : '';
        if (imdbId.length === 0) return { site, items: [] };
        if (context?.season !== undefined && context?.episode !== undefined &&
          context.season > 0 && context.episode > 0) {
          return { site, items: await BtStremioClient.queryEpisode(rule, imdbId, context.season, context.episode) };
        }
        const isMovieQuery: boolean = context?.category === 'movie' ||
          (context?.category !== 'tv' && context?.season === undefined && context?.episode === undefined);
        if (isMovieQuery) {
          return { site, items: await BtStremioClient.queryMovie(rule, imdbId) };
        }
        return { site, items: [] };
      }
      if (rule.factoryId === 'json') {
        const jsonContext: BtJsonQueryContext | undefined = context !== undefined
          ? { imdbId: context.imdbId, category: context.category }
          : undefined;
        const items: Array<BtResourceItem> = jsonContext !== undefined
          ? await BtJsonSourceClient.query(rule, term, jsonContext)
          : await BtJsonSourceClient.query(rule, term);
        return { site, items };
      }
      const items: Array<BtResourceItem> = await GenericRssClient.query(rule, term);
      return { site, items };
    } catch (_) {
      return { site, items: undefined };
    }
  }
}
