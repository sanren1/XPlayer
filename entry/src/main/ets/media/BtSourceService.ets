import { BtJsonQueryContext, BtJsonSourceClient } from './BtJsonSourceClient';
import { filterBtItemsByRelevance, filterBtQualityBaseline } from './BtQualityModel';
import { BtResourceItem, BtSiteFilter, BtSiteId, filterBtItems } from './BtRssModel';
import { BtStremioClient } from './BtStremioClient';
import { GenericRssClient } from './GenericRssClient';
import { BtSourceCategory, BtSourceRule } from './BtSubscriptionModel';
import { BtSubscriptionService } from './BtSubscriptionService';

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

interface BtSiteResult {
  readonly site: BtSiteId;
  readonly items: Array<BtResourceItem> | undefined;
}

interface StremioEpisodeCacheEntry {
  readonly expiresMs: number;
  readonly result: BtSearchResult;
}

const STREMIO_EPISODE_CACHE_TTL_MS: number = 5 * 60 * 1000;

export class BtSourceService {
  private static readonly stremioEpisodeCache: Map<string, StremioEpisodeCacheEntry> =
    new Map<string, StremioEpisodeCacheEntry>();
  private static readonly stremioEpisodeInFlight: Map<string, Promise<BtSearchResult>> =
    new Map<string, Promise<BtSearchResult>>();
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
    const id: string = imdbId.trim();
    const sources: Array<BtSourceRule> = await BtSubscriptionService.forCache(cacheDir).activeStremioRules('tv');
    if (id.length === 0 || season <= 0 || episode <= 0 || sources.length === 0) {
      return { items: [], failedSites: [], sources };
    }
    const cacheKey: string = `${id.toLowerCase()}:${season}:${episode}`;
    if (!forceRefresh) {
      const cached: StremioEpisodeCacheEntry | undefined = BtSourceService.stremioEpisodeCache.get(cacheKey);
      if (cached !== undefined && cached.expiresMs > Date.now()) {
        return {
          items: cached.result.items.slice(),
          failedSites: cached.result.failedSites.slice(),
          sources: cached.result.sources.slice()
        };
      }
      const pending: Promise<BtSearchResult> | undefined = BtSourceService.stremioEpisodeInFlight.get(cacheKey);
      if (pending !== undefined) {
        return pending;
      }
    }
    const task: Promise<BtSearchResult> = BtSourceService.fetchStremioEpisode(id, season, episode, sources, cacheKey);
    if (!forceRefresh) {
      BtSourceService.stremioEpisodeInFlight.set(cacheKey, task);
    }
    try {
      return await task;
    } finally {
      if (BtSourceService.stremioEpisodeInFlight.get(cacheKey) === task) {
        BtSourceService.stremioEpisodeInFlight.delete(cacheKey);
      }
    }
  }

  private static async fetchStremioEpisode(
    id: string,
    season: number,
    episode: number,
    sources: Array<BtSourceRule>,
    cacheKey: string
  ): Promise<BtSearchResult> {
    const items: Array<BtResourceItem> = [];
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
          const rows: Array<BtResourceItem> = await BtStremioClient.queryEpisode(rule, id, season, episode);
          items.push(...rows);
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
    const result: BtSearchResult = { items: filterBtItems(items, 'all', '', ''), failedSites, sources };
    if (failedSites.length === 0 || result.items.length > 0) {
      BtSourceService.stremioEpisodeCache.set(cacheKey, {
        expiresMs: Date.now() + STREMIO_EPISODE_CACHE_TTL_MS,
        result: {
          items: result.items.slice(),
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
