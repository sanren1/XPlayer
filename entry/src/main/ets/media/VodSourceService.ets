import { BtSourceCategory, BtSourceRule } from './BtSubscriptionModel';
import { BtSubscriptionService } from './BtSubscriptionService';
import { MacCmsClient } from './MacCmsClient';
import { ParsedMacCmsWork, parseMacCmsPlayRoutes } from './MacCmsModel';
import {
  VodEpisodeEntry,
  VodPlayRoute,
  VodStreamCandidate,
  VodWorkCandidate,
  isPrivateOrLoopbackHost,
  sanitizeVodHeaders
} from './VodModel';
import { WebSelectorClient } from './WebSelectorClient';
import {
  ParsedWebChapterRoad,
  ParsedWebEpisode,
  ParsedWebSearchWork,
  WebSelectorRuleConfig,
  WebSelectorSearchRequest,
  buildWebSelectorSearchRequest,
  parseWebDetailHtml,
  parseWebSearchHtml,
  scoreWorkTitleMatch
} from './WebSelectorModel';

export interface VodWebSourceMatchGroup {
  readonly rule: BtSourceRule;
  readonly candidates: Array<VodWorkCandidate>;
}

export interface VodWebSearchResult {
  readonly groups: Array<VodWebSourceMatchGroup>;
  readonly failedSites: Array<string>;
  readonly pendingHttpRules: Array<BtSourceRule>;
  readonly succeededCount: number;
}

interface ExpirableCacheEntry {
  readonly expiresMs: number;
}

interface SearchCacheEntry extends ExpirableCacheEntry {
  readonly works: Array<ParsedWebSearchWork>;
}

interface RoutesCacheEntry extends ExpirableCacheEntry {
  readonly routes: Array<VodPlayRoute>;
}

const WEB_SOURCE_CACHE_TTL_MS: number = 5 * 60 * 1000;
const WEB_SOURCE_CONCURRENCY: number = 8;
const MAX_CACHE_ENTRIES: number = 64;
const MAX_ROUTES_CACHE_ENTRIES: number = 256;
const MAX_MACCMS_PREWARM_PER_SITE: number = 5;

export function isWebRuleHttpPlaintext(rule: BtSourceRule): boolean {
  if (rule.searchUrl.trim().toLowerCase().startsWith('http://')) return true;
  const webRule: WebSelectorRuleConfig | undefined = rule.webRule;
  if (webRule === undefined) return false;
  if (webRule.baseUrl.trim().toLowerCase().startsWith('http://')) return true;
  if (webRule.searchUrl.trim().toLowerCase().startsWith('http://')) return true;
  return false;
}

export function isOnlineRuleHttpPlaintext(rule: BtSourceRule): boolean {
  return isWebRuleHttpPlaintext(rule);
}

export function withDefaultReferer(
  headers: Record<string, string> | undefined,
  baseUrl: string
): Record<string, string> | undefined {
  const merged: Record<string, string> = {};
  let hasReferer: boolean = false;
  if (headers !== undefined) {
    const keys: Array<string> = Object.keys(headers);
    for (let i: number = 0; i < keys.length; i++) {
      const k: string = keys[i];
      merged[k] = headers[k];
      if (k.toLowerCase() === 'referer' && headers[k].trim().length > 0) {
        hasReferer = true;
      }
    }
  }
  if (!hasReferer) {
    const normalizedBase: string = baseUrl.trim().replace(/\/+$/, '');
    if (normalizedBase.length > 0) {
      merged['Referer'] = `${normalizedBase}/`;
    }
  }
  return sanitizeVodHeaders(merged);
}

function extractOrigin(rawUrl: string): string {
  const match: RegExpExecArray | null = /^(https?:\/\/[^/?#]+)/i.exec(rawUrl.trim());
  return match !== null ? match[1] : '';
}

function extractMacCmsVodId(detailUrl: string): string {
  const match: RegExpExecArray | null = /[?&]ids=([^&#]+)/i.exec(detailUrl);
  if (match === null || match[1].length === 0) return '';
  try {
    return decodeURIComponent(match[1]).trim();
  } catch (_) {
    return match[1].trim();
  }
}

function buildRuleBaseHeaders(rule: BtSourceRule): Record<string, string> | undefined {
  if (rule.factoryId === 'maccms') {
    const origin: string = extractOrigin(rule.searchUrl);
    return origin.length > 0 ? withDefaultReferer(undefined, origin) : undefined;
  }
  const webRule: WebSelectorRuleConfig | undefined = rule.webRule;
  if (webRule === undefined) return undefined;
  const raw: Record<string, string> = {};
  if (webRule.userAgent !== undefined && webRule.userAgent.trim().length > 0) {
    raw['User-Agent'] = webRule.userAgent.trim();
  }
  if (webRule.referer !== undefined && webRule.referer.trim().length > 0) {
    raw['Referer'] = webRule.referer.trim();
  }
  return withDefaultReferer(raw, webRule.baseUrl);
}

function simpleHash(input: string): string {
  let h: number = 2166136261;
  for (let i: number = 0; i < input.length; i++) {
    h ^= input.charCodeAt(i);
    h = Math.imul(h, 16777619);
  }
  return (h >>> 0).toString(16);
}

function ruleContentSignature(rule: BtSourceRule): string {
  if (rule.factoryId === 'maccms') {
    return simpleHash(`maccms\0${rule.searchUrl}`);
  }
  const webRule: WebSelectorRuleConfig | undefined = rule.webRule;
  if (webRule === undefined) return '';
  const raw: string = [
    webRule.baseUrl,
    webRule.searchUrl,
    webRule.searchList,
    webRule.searchName,
    webRule.searchResult,
    webRule.chapterRoads,
    webRule.chapterResult,
    webRule.userAgent ?? '',
    webRule.referer ?? '',
    webRule.usePost === true ? '1' : '0',
    webRule.useLegacyParser === true ? '1' : '0'
  ].join('\0');
  return simpleHash(raw);
}

function rankCandidates(
  rule: BtSourceRule,
  works: ReadonlyArray<ParsedWebSearchWork>,
  expectedTitles: ReadonlyArray<string>,
  seasonHint?: number
): Array<VodWorkCandidate> {
  const list: Array<VodWorkCandidate> = [];
  for (let i: number = 0; i < works.length; i++) {
    const work: ParsedWebSearchWork = works[i];
    const matchScore: number = expectedTitles.length > 0
      ? scoreWorkTitleMatch(work.title, expectedTitles, seasonHint)
      : 0;
    list.push({
      sourceId: rule.id,
      sourceName: rule.name,
      detailUrl: work.detailUrl,
      title: work.title,
      matchScore
    });
  }
  if (expectedTitles.length > 0) {
    list.sort((a: VodWorkCandidate, b: VodWorkCandidate): number => b.matchScore - a.matchScore);
  }
  return list;
}

export class VodSourceService {
  private static readonly sessionAllowedHttpRuleIds: Set<string> = new Set<string>();
  private static readonly searchCache: Map<string, SearchCacheEntry> = new Map<string, SearchCacheEntry>();
  private static readonly searchInFlight: Map<string, Promise<Array<ParsedWebSearchWork>>> =
    new Map<string, Promise<Array<ParsedWebSearchWork>>>();
  private static readonly routesCache: Map<string, RoutesCacheEntry> = new Map<string, RoutesCacheEntry>();
  private static readonly routesInFlight: Map<string, Promise<Array<VodPlayRoute>>> =
    new Map<string, Promise<Array<VodPlayRoute>>>();

  static getSessionAllowedHttpRuleIds(): Set<string> {
    return new Set<string>(VodSourceService.sessionAllowedHttpRuleIds);
  }

  static allowSessionHttpRuleIds(ruleIds: ReadonlyArray<string>): void {
    for (let i: number = 0; i < ruleIds.length; i++) {
      const trimmed: string = ruleIds[i].trim();
      if (trimmed.length > 0) {
        VodSourceService.sessionAllowedHttpRuleIds.add(trimmed);
      }
    }
  }

  static allowSessionHttpRuleId(ruleId: string): void {
    const trimmed: string = ruleId.trim();
    if (trimmed.length > 0) {
      VodSourceService.sessionAllowedHttpRuleIds.add(trimmed);
    }
  }

  private static setCacheEntry<V extends ExpirableCacheEntry>(
    cache: Map<string, V>,
    key: string,
    value: V,
    maxEntries: number = MAX_CACHE_ENTRIES
  ): void {
    const now: number = Date.now();
    const keys: Array<string> = Array.from(cache.keys());
    for (let i: number = 0; i < keys.length; i++) {
      const k: string = keys[i];
      const existing: V | undefined = cache.get(k);
      if (existing !== undefined && existing.expiresMs <= now) {
        cache.delete(k);
      }
    }
    if (cache.has(key)) {
      cache.delete(key);
    }
    while (cache.size >= maxEntries) {
      const oldest: string | undefined = cache.keys().next().value;
      if (oldest === undefined) break;
      cache.delete(oldest);
    }
    cache.set(key, value);
  }

  private static fetchMacCmsRuleWorks(
    rule: BtSourceRule,
    keyword: string,
    allowHttp: boolean,
    forceRefresh: boolean,
    shouldCancel?: () => boolean
  ): Promise<Array<ParsedWebSearchWork>> {
    const signature: string = ruleContentSignature(rule);
    const cacheKey: string = `${rule.id}|${rule.searchUrl}|${signature}|${keyword.trim().toLowerCase()}`;
    const inFlightKey: string = `${cacheKey}|h:${allowHttp ? '1' : '0'}`;
    if (!forceRefresh) {
      const cached: SearchCacheEntry | undefined = VodSourceService.searchCache.get(cacheKey);
      if (cached !== undefined && cached.expiresMs > Date.now()) {
        return Promise.resolve(cached.works.slice());
      }
      const pending: Promise<Array<ParsedWebSearchWork>> | undefined = VodSourceService.searchInFlight.get(inFlightKey);
      if (pending !== undefined) {
        return pending;
      }
    }

    const allowPrivateHost: boolean = allowHttp && isPrivateOrLoopbackHost(rule.searchUrl);
    const baseHeaders: Record<string, string> | undefined = buildRuleBaseHeaders(rule);
    const task: Promise<Array<ParsedWebSearchWork>> = (async (): Promise<Array<ParsedWebSearchWork>> => {
      const macWorks: Array<ParsedMacCmsWork> = await MacCmsClient.searchVod(rule.searchUrl, keyword, {
        headers: baseHeaders,
        allowHttp,
        allowPrivateHost,
        shouldCancel
      });
      const works: Array<ParsedWebSearchWork> = [];
      const expiresMs: number = Date.now() + WEB_SOURCE_CACHE_TTL_MS;
      let prewarmedCount: number = 0;
      for (let i: number = 0; i < macWorks.length; i++) {
        const work: ParsedMacCmsWork = macWorks[i];
        works.push({ title: work.title, detailUrl: work.detailUrl });
        if (prewarmedCount < MAX_MACCMS_PREWARM_PER_SITE && work.playUrl.trim().length > 0) {
          const routes: Array<VodPlayRoute> = parseMacCmsPlayRoutes(
            work,
            rule.id,
            rule.name,
            rule.searchUrl,
            baseHeaders
          );
          if (routes.length > 0) {
            const routeCacheKey: string = `${rule.id}|${rule.searchUrl}|${signature}|${work.detailUrl}`;
            VodSourceService.setCacheEntry<RoutesCacheEntry>(
              VodSourceService.routesCache,
              routeCacheKey,
              { expiresMs, routes: routes.slice() },
              MAX_ROUTES_CACHE_ENTRIES
            );
            prewarmedCount += 1;
          }
        }
      }
      const entry: SearchCacheEntry = { expiresMs, works: works.slice() };
      VodSourceService.setCacheEntry<SearchCacheEntry>(VodSourceService.searchCache, cacheKey, entry);
      return works;
    })();

    if (!forceRefresh) {
      VodSourceService.searchInFlight.set(inFlightKey, task);
    }
    return task.finally((): void => {
      if (VodSourceService.searchInFlight.get(inFlightKey) === task) {
        VodSourceService.searchInFlight.delete(inFlightKey);
      }
    });
  }

  private static fetchRuleWorks(
    rule: BtSourceRule,
    keyword: string,
    allowHttp: boolean,
    forceRefresh: boolean,
    shouldCancel?: () => boolean
  ): Promise<Array<ParsedWebSearchWork>> {
    if (rule.factoryId === 'maccms') {
      return VodSourceService.fetchMacCmsRuleWorks(rule, keyword, allowHttp, forceRefresh, shouldCancel);
    }
    const webRule: WebSelectorRuleConfig | undefined = rule.webRule;
    if (webRule === undefined) return Promise.resolve([]);
    const cacheKey: string = `${rule.id}|${rule.searchUrl}|${ruleContentSignature(rule)}|${keyword.trim().toLowerCase()}`;
    const inFlightKey: string = `${cacheKey}|h:${allowHttp ? '1' : '0'}`;
    if (!forceRefresh) {
      const cached: SearchCacheEntry | undefined = VodSourceService.searchCache.get(cacheKey);
      if (cached !== undefined && cached.expiresMs > Date.now()) {
        return Promise.resolve(cached.works.slice());
      }
      const pending: Promise<Array<ParsedWebSearchWork>> | undefined = VodSourceService.searchInFlight.get(inFlightKey);
      if (pending !== undefined) {
        return pending;
      }
    }

    const req: WebSelectorSearchRequest | undefined = buildWebSelectorSearchRequest(webRule, keyword);
    if (req === undefined) {
      return Promise.reject(new Error('VOD_WEB_INVALID_RULE'));
    }
    const allowPrivateHost: boolean = allowHttp && isPrivateOrLoopbackHost(req.url);

    const task: Promise<Array<ParsedWebSearchWork>> = (async (): Promise<Array<ParsedWebSearchWork>> => {
      const html: string = await WebSelectorClient.fetchHtml(req.url, {
        method: req.method,
        body: req.body,
        headers: withDefaultReferer(req.headers, webRule.baseUrl),
        allowHttp: allowHttp,
        allowPrivateHost: allowPrivateHost,
        shouldCancel
      });
      const works: Array<ParsedWebSearchWork> = parseWebSearchHtml(html, webRule);
      const entry: SearchCacheEntry = {
        expiresMs: Date.now() + WEB_SOURCE_CACHE_TTL_MS,
        works: works.slice()
      };
      VodSourceService.setCacheEntry<SearchCacheEntry>(VodSourceService.searchCache, cacheKey, entry);
      return works;
    })();

    if (!forceRefresh) {
      VodSourceService.searchInFlight.set(inFlightKey, task);
    }
    return task.finally((): void => {
      if (VodSourceService.searchInFlight.get(inFlightKey) === task) {
        VodSourceService.searchInFlight.delete(inFlightKey);
      }
    });
  }

  private static async runOnlineWorksSearch(
    runnable: ReadonlyArray<BtSourceRule>,
    pendingHttpRules: Array<BtSourceRule>,
    term: string,
    expectedTitles?: ReadonlyArray<string>,
    seasonHint?: number,
    allowedHttpRuleIds?: ReadonlySet<string>,
    forceRefresh: boolean = false,
    onGroupReady?: (group: VodWebSourceMatchGroup) => void,
    shouldCancel?: () => boolean,
    onProgress?: (completed: number, total: number) => void
  ): Promise<VodWebSearchResult> {
    if (runnable.length === 0) {
      return { groups: [], failedSites: [], pendingHttpRules, succeededCount: 0 };
    }

    if (onProgress !== undefined) {
      onProgress(0, runnable.length);
    }

    const titles: ReadonlyArray<string> = expectedTitles !== undefined && expectedTitles.length > 0
      ? expectedTitles
      : [term];
    const groupsByIndex: Array<VodWebSourceMatchGroup | undefined> = new Array<VodWebSourceMatchGroup | undefined>(runnable.length);
    const failedByIndex: Array<string | undefined> = new Array<string | undefined>(runnable.length);

    let cursor: number = 0;
    let succeededCount: number = 0;
    let completedCount: number = 0;
    const workerCount: number = Math.min(WEB_SOURCE_CONCURRENCY, runnable.length);
    const runWorker = async (): Promise<void> => {
      while (cursor < runnable.length) {
        if (shouldCancel !== undefined && shouldCancel()) return;
        const idx: number = cursor;
        cursor += 1;
        const rule: BtSourceRule = runnable[idx];
        const allowHttp: boolean = allowedHttpRuleIds?.has(rule.id) === true;
        try {
          const works: Array<ParsedWebSearchWork> = await VodSourceService.fetchRuleWorks(
            rule,
            term,
            allowHttp,
            forceRefresh,
            shouldCancel
          );
          if (shouldCancel !== undefined && shouldCancel()) return;
          succeededCount += 1;
          if (works.length > 0) {
            const candidates: Array<VodWorkCandidate> = rankCandidates(rule, works, titles, seasonHint);
            const group: VodWebSourceMatchGroup = { rule, candidates };
            groupsByIndex[idx] = group;
            if (onGroupReady !== undefined) {
              onGroupReady(group);
            }
          }
          completedCount += 1;
          if (onProgress !== undefined) {
            onProgress(completedCount, runnable.length);
          }
        } catch (_) {
          if (shouldCancel !== undefined && shouldCancel()) return;
          failedByIndex[idx] = rule.name;
          completedCount += 1;
          if (onProgress !== undefined) {
            onProgress(completedCount, runnable.length);
          }
        }
      }
    };

    const workers: Array<Promise<void>> = [];
    for (let w: number = 0; w < workerCount; w++) {
      workers.push(runWorker());
    }
    await Promise.all(workers);

    const groups: Array<VodWebSourceMatchGroup> = [];
    const failedSites: Array<string> = [];
    for (let i: number = 0; i < runnable.length; i++) {
      const group: VodWebSourceMatchGroup | undefined = groupsByIndex[i];
      if (group !== undefined) groups.push(group);
      const fail: string | undefined = failedByIndex[i];
      if (fail !== undefined) failedSites.push(fail);
    }

    return { groups, failedSites, pendingHttpRules, succeededCount };
  }

  static async searchSpecificOnlineRules(
    rules: ReadonlyArray<BtSourceRule>,
    keyword: string,
    expectedTitles?: ReadonlyArray<string>,
    seasonHint?: number,
    allowedHttpRuleIds?: ReadonlySet<string>,
    forceRefresh: boolean = false,
    onGroupReady?: (group: VodWebSourceMatchGroup) => void,
    shouldCancel?: () => boolean,
    onProgress?: (completed: number, total: number) => void
  ): Promise<VodWebSearchResult> {
    const term: string = keyword.trim().replace(/\s+/g, ' ');
    if (term.length === 0 || rules.length === 0) {
      return { groups: [], failedSites: [], pendingHttpRules: [], succeededCount: 0 };
    }
    const pendingHttpRules: Array<BtSourceRule> = [];
    const runnable: Array<BtSourceRule> = [];
    for (let i: number = 0; i < rules.length; i++) {
      const rule: BtSourceRule = rules[i];
      if (isWebRuleHttpPlaintext(rule) && !(allowedHttpRuleIds?.has(rule.id) === true)) {
        pendingHttpRules.push(rule);
      } else {
        runnable.push(rule);
      }
    }
    return VodSourceService.runOnlineWorksSearch(
      runnable,
      pendingHttpRules,
      term,
      expectedTitles,
      seasonHint,
      allowedHttpRuleIds,
      forceRefresh,
      onGroupReady,
      shouldCancel,
      onProgress
    );
  }

  static async searchWebWorks(
    keyword: string,
    category: BtSourceCategory,
    cacheDir: string,
    expectedTitles?: ReadonlyArray<string>,
    seasonHint?: number,
    allowedHttpRuleIds?: ReadonlySet<string>,
    forceRefresh: boolean = false,
    onGroupReady?: (group: VodWebSourceMatchGroup) => void,
    shouldCancel?: () => boolean,
    onProgress?: (completed: number, total: number) => void
  ): Promise<VodWebSearchResult> {
    const term: string = keyword.trim().replace(/\s+/g, ' ');
    if (term.length === 0) {
      return { groups: [], failedSites: [], pendingHttpRules: [], succeededCount: 0 };
    }

    const subService: BtSubscriptionService = BtSubscriptionService.forCache(cacheDir);
    const ruleBuckets: Array<Array<BtSourceRule>> = await Promise.all([
      subService.activeMacCmsRules(category),
      subService.activeWebSelectorRules(category)
    ]);
    const allRules: Array<BtSourceRule> = ruleBuckets[0].concat(ruleBuckets[1]);
    const pendingHttpRules: Array<BtSourceRule> = [];
    const runnable: Array<BtSourceRule> = [];
    for (let i: number = 0; i < allRules.length; i++) {
      const rule: BtSourceRule = allRules[i];
      if (isWebRuleHttpPlaintext(rule) && !(allowedHttpRuleIds?.has(rule.id) === true)) {
        pendingHttpRules.push(rule);
      } else {
        runnable.push(rule);
      }
    }

    return VodSourceService.runOnlineWorksSearch(
      runnable,
      pendingHttpRules,
      term,
      expectedTitles,
      seasonHint,
      allowedHttpRuleIds,
      forceRefresh,
      onGroupReady,
      shouldCancel,
      onProgress
    );
  }

  static async loadWebWorkRoutes(
    rule: BtSourceRule,
    candidate: VodWorkCandidate,
    allowHttp: boolean = false,
    forceRefresh: boolean = false
  ): Promise<Array<VodPlayRoute>> {
    const cacheKey: string = `${rule.id}|${rule.searchUrl}|${ruleContentSignature(rule)}|${candidate.detailUrl}`;
    const inFlightKey: string = `${cacheKey}|h:${allowHttp ? '1' : '0'}`;
    if (!forceRefresh) {
      const cached: RoutesCacheEntry | undefined = VodSourceService.routesCache.get(cacheKey);
      if (cached !== undefined && cached.expiresMs > Date.now()) {
        return cached.routes.slice();
      }
      const pending: Promise<Array<VodPlayRoute>> | undefined = VodSourceService.routesInFlight.get(inFlightKey);
      if (pending !== undefined) {
        return pending;
      }
    }

    if (rule.factoryId === 'maccms') {
      const vodId: string = extractMacCmsVodId(candidate.detailUrl);
      if (vodId.length === 0) return [];
      const allowPrivateHost: boolean = allowHttp && isPrivateOrLoopbackHost(rule.searchUrl);
      const baseHeaders: Record<string, string> | undefined = buildRuleBaseHeaders(rule);
      const task: Promise<Array<VodPlayRoute>> = (async (): Promise<Array<VodPlayRoute>> => {
        const work: ParsedMacCmsWork | undefined = await MacCmsClient.fetchVodDetail(rule.searchUrl, vodId, {
          headers: baseHeaders,
          allowHttp,
          allowPrivateHost
        });
        if (work === undefined) return [];
        const routes: Array<VodPlayRoute> = parseMacCmsPlayRoutes(
          work,
          rule.id,
          rule.name,
          rule.searchUrl,
          baseHeaders
        );
        const entry: RoutesCacheEntry = {
          expiresMs: Date.now() + WEB_SOURCE_CACHE_TTL_MS,
          routes: routes.slice()
        };
        VodSourceService.setCacheEntry<RoutesCacheEntry>(
          VodSourceService.routesCache,
          cacheKey,
          entry,
          MAX_ROUTES_CACHE_ENTRIES
        );
        return routes;
      })();
      if (!forceRefresh) {
        VodSourceService.routesInFlight.set(inFlightKey, task);
      }
      try {
        return await task;
      } finally {
        if (VodSourceService.routesInFlight.get(inFlightKey) === task) {
          VodSourceService.routesInFlight.delete(inFlightKey);
        }
      }
    }

    const webRule: WebSelectorRuleConfig | undefined = rule.webRule;
    if (webRule === undefined) return [];
    const allowPrivateHost: boolean = allowHttp && isPrivateOrLoopbackHost(candidate.detailUrl);
    const task: Promise<Array<VodPlayRoute>> = (async (): Promise<Array<VodPlayRoute>> => {
      const baseHeaders: Record<string, string> | undefined = buildRuleBaseHeaders(rule);
      const html: string = await WebSelectorClient.fetchHtml(candidate.detailUrl, {
        method: 'GET',
        headers: baseHeaders,
        allowHttp,
        allowPrivateHost
      });
      const roads: Array<ParsedWebChapterRoad> = parseWebDetailHtml(html, candidate.detailUrl, webRule);
      const routes: Array<VodPlayRoute> = [];
      for (let i: number = 0; i < roads.length; i++) {
        const road: ParsedWebChapterRoad = roads[i];
        const routeId: string = `${rule.id}|${candidate.detailUrl}|r${i}`;
        const routeLabel: string = `${rule.name} · ${road.name}`;
        const episodes: Array<VodEpisodeEntry> = [];
        for (let j: number = 0; j < road.episodes.length; j++) {
          const ep: ParsedWebEpisode = road.episodes[j];
          const streamCandidate: VodStreamCandidate = {
            id: `${routeId}|e${j}`,
            sourceId: rule.id,
            sourceName: rule.name,
            sourceKind: 'web-selector',
            routeLabel,
            title: ep.label,
            pageUrl: ep.url,
            headers: baseHeaders,
            episodeNumber: ep.episodeNumber,
            useLegacyParser: webRule.useLegacyParser
          };
          episodes.push({
            index: j,
            episodeNumber: ep.episodeNumber,
            label: ep.label,
            pageUrl: ep.url,
            streams: [streamCandidate]
          });
        }
        if (episodes.length > 0) {
          routes.push({
            id: routeId,
            sourceId: rule.id,
            sourceName: rule.name,
            sourceKind: 'web-selector',
            routeName: road.name,
            workTitle: candidate.title,
            workDetailUrl: candidate.detailUrl,
            episodes
          });
        }
      }
      const entry: RoutesCacheEntry = {
        expiresMs: Date.now() + WEB_SOURCE_CACHE_TTL_MS,
        routes: routes.slice()
      };
      VodSourceService.setCacheEntry<RoutesCacheEntry>(
        VodSourceService.routesCache,
        cacheKey,
        entry,
        MAX_ROUTES_CACHE_ENTRIES
      );
      return routes;
    })();

    if (!forceRefresh) {
      VodSourceService.routesInFlight.set(inFlightKey, task);
    }
    try {
      return await task;
    } finally {
      if (VodSourceService.routesInFlight.get(inFlightKey) === task) {
        VodSourceService.routesInFlight.delete(inFlightKey);
      }
    }
  }
}
