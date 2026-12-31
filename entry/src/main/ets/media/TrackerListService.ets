import { util } from '@kit.ArkTS';
import { fileIo as fs } from '@kit.CoreFileKit';
import { http } from '@kit.NetworkKit';
import {
  DEFAULT_TRACKER_LIST_URL, DEFAULT_TRACKER_SOURCE_NAME, FALLBACK_TRACKERS, TRACKER_CACHE_TTL_MS,
  TRACKER_LIST_MIRRORS, TrackerListSource, decodeTrackerSources, defaultTrackerSources, encodeTrackerSources,
  normalizeTrackerUrlKey, parseTrackerList, sanitizeBtTrackerUrl
} from './TrackerListModel';

const TRACKER_TIMEOUT_MS: number = 5000;
const TRACKER_USER_AGENT: string = 'XPlayer/1.1.1 (HarmonyOS)';
const MAX_MERGED_NETWORK_TRACKERS: number = 150;

interface CachedTrackers {
  readonly url: string;
  readonly updatedMs: number;
  readonly trackers: Array<string>;
}

export interface TrackerRefreshResult {
  readonly trackers: Array<string>;
  readonly fromNetwork: boolean;
  readonly sourceCount: number;
}

export class TrackerListService {
  private static services: Map<string, TrackerListService> = new Map();
  private readonly path: string;
  private readonly sourcesPath: string;
  private refreshPending: Promise<TrackerRefreshResult> | undefined = undefined;
  private writeTail: Promise<void> = Promise.resolve();
  private sourcesTail: Promise<void> = Promise.resolve();
  private legacyUrl: string | undefined = undefined;

  constructor(cacheDir: string) {
    this.path = cacheDir + '/bt-trackers.json';
    this.sourcesPath = cacheDir + '/bt-tracker-sources.json';
  }

  static forCache(cacheDir: string): TrackerListService {
    const existing: TrackerListService | undefined = TrackerListService.services.get(cacheDir);
    if (existing !== undefined) return existing;
    const service: TrackerListService = new TrackerListService(cacheDir);
    TrackerListService.services.set(cacheDir, service);
    return service;
  }

  async listSources(legacyUrl?: string): Promise<Array<TrackerListSource>> {
    this.rememberLegacyUrl(legacyUrl);
    return await this.readSources(this.legacyUrl);
  }

  addSource(name: string, rawUrl: string): Promise<void> {
    const url: string = sanitizeBtTrackerUrl(rawUrl, '');
    if (url.length === 0) return Promise.reject(new Error('TRACKER_INVALID_URL'));
    return this.updateSources((sources: Array<TrackerListSource>): Array<TrackerListSource> => {
      const key: string = url.toLowerCase();
      if (sources.some((item: TrackerListSource): boolean => item.url.toLowerCase() === key)) {
        throw new Error('TRACKER_EXISTS');
      }
      const host: string = /^https:\/\/([^/?#:]+)/i.exec(url)?.[1] ?? '自定义 Tracker';
      const label: string = name.trim() || host;
      sources.push({
        id: 'tracker:' + util.generateRandomUUID(),
        name: label,
        url,
        enabled: true
      });
      return sources;
    });
  }

  updateSource(id: string, name: string, rawUrl: string): Promise<void> {
    return this.updateSources((sources: Array<TrackerListSource>): Array<TrackerListSource> => {
      const index: number = sources.findIndex((item: TrackerListSource): boolean => item.id === id);
      if (index < 0) return sources;
      const prev: TrackerListSource = sources[index];
      if (prev.builtIn === true) {
        const label: string = name.trim() || DEFAULT_TRACKER_SOURCE_NAME;
        sources[index] = {
          id: prev.id,
          name: label,
          url: DEFAULT_TRACKER_LIST_URL,
          enabled: prev.enabled,
          builtIn: true
        };
        return sources;
      }
      const url: string = sanitizeBtTrackerUrl(rawUrl, '');
      if (url.length === 0) throw new Error('TRACKER_INVALID_URL');
      const key: string = url.toLowerCase();
      if (sources.some((item: TrackerListSource): boolean => item.id !== id && item.url.toLowerCase() === key)) {
        throw new Error('TRACKER_EXISTS');
      }
      const host: string = /^https:\/\/([^/?#:]+)/i.exec(url)?.[1] ?? '自定义 Tracker';
      const label: string = name.trim() || host;
      sources[index] = {
        id: prev.id,
        name: label,
        url,
        enabled: prev.enabled
      };
      return sources;
    });
  }

  setSourceEnabled(id: string, enabled: boolean): Promise<void> {
    return this.updateSources((sources: Array<TrackerListSource>): Array<TrackerListSource> => {
      const index: number = sources.findIndex((item: TrackerListSource): boolean => item.id === id);
      if (index < 0) return sources;
      const prev: TrackerListSource = sources[index];
      if (prev.builtIn === true) {
        sources[index] = {
          id: prev.id,
          name: prev.name,
          url: prev.url,
          enabled,
          builtIn: true
        };
      } else {
        sources[index] = {
          id: prev.id,
          name: prev.name,
          url: prev.url,
          enabled
        };
      }
      return sources;
    });
  }

  removeSource(id: string): Promise<void> {
    return this.updateSources((sources: Array<TrackerListSource>): Array<TrackerListSource> =>
      sources.filter((item: TrackerListSource): boolean => !(item.id === id && item.builtIn !== true))
    );
  }

  async getTrackers(rawUrl?: string): Promise<Array<string>> {
    this.rememberLegacyUrl(rawUrl);
    const enabled: Array<TrackerListSource> = (await this.readSources(this.legacyUrl))
      .filter((item: TrackerListSource): boolean => item.enabled);
    const cacheKey: string = this.sourcesKey(enabled);
    const cache: CachedTrackers | undefined = await this.read();
    if (cache !== undefined && cache.url === cacheKey && cache.trackers.length > 0) {
      if (Date.now() - cache.updatedMs >= TRACKER_CACHE_TTL_MS) void this.refreshAllTrackers(this.legacyUrl);
      return this.mergeWithFallbacks(cache.trackers);
    }
    const res: TrackerRefreshResult = await this.refreshAllTrackers(this.legacyUrl);
    return res.trackers;
  }

  async refreshTrackers(rawUrl?: string): Promise<Array<string>> {
    const res: TrackerRefreshResult = await this.refreshAllTrackers(rawUrl);
    return res.trackers;
  }

  refreshTrackersWithStatus(rawUrl?: string): Promise<TrackerRefreshResult> {
    return this.refreshAllTrackers(rawUrl);
  }

  refreshAllTrackers(legacyUrl?: string): Promise<TrackerRefreshResult> {
    this.rememberLegacyUrl(legacyUrl);
    if (this.refreshPending !== undefined) return this.refreshPending;
    const next: Promise<TrackerRefreshResult> = this.writeTail.then(
      (): Promise<TrackerRefreshResult> => this.fetchAllEnabledSources()
    );
    this.refreshPending = next;
    this.writeTail = next.then(
      (): void => { if (this.refreshPending === next) this.refreshPending = undefined; },
      (): void => { if (this.refreshPending === next) this.refreshPending = undefined; }
    );
    return next;
  }

  async cachedCount(): Promise<number> {
    return (await this.read())?.trackers.length ?? 0;
  }

  private rememberLegacyUrl(rawUrl?: string): void {
    if (typeof rawUrl === 'string' && rawUrl.trim().length > 0) {
      this.legacyUrl = rawUrl;
    }
  }

  private sourcesKey(enabled: ReadonlyArray<TrackerListSource>): string {
    return enabled.map((item: TrackerListSource): string => item.url).join('|');
  }

  private mergeWithFallbacks(networkTrackers: ReadonlyArray<string>): Array<string> {
    const seen: Set<string> = new Set<string>();
    const merged: Array<string> = [];
    for (const tracker of networkTrackers) {
      if (merged.length >= MAX_MERGED_NETWORK_TRACKERS) break;
      const key: string = normalizeTrackerUrlKey(tracker);
      if (seen.has(key)) continue;
      seen.add(key);
      merged.push(tracker);
    }
    for (const fallback of FALLBACK_TRACKERS) {
      const key: string = normalizeTrackerUrlKey(fallback);
      if (seen.has(key)) continue;
      seen.add(key);
      merged.push(fallback);
    }
    return merged;
  }

  private async fetchAllEnabledSources(): Promise<TrackerRefreshResult> {
    const enabled: Array<TrackerListSource> = (await this.readSources(this.legacyUrl))
      .filter((item: TrackerListSource): boolean => item.enabled);
    const cacheKey: string = this.sourcesKey(enabled);
    if (enabled.length === 0) {
      return { trackers: Array.from(FALLBACK_TRACKERS), fromNetwork: false, sourceCount: 0 };
    }
    const lists: Array<Array<string>> = await Promise.all(
      enabled.map((source: TrackerListSource): Promise<Array<string>> => this.fetchSourceWithMirrors(source.url))
    );
    const mergedNetworkSeen: Set<string> = new Set<string>();
    const mergedNetwork: Array<string> = [];
    let sourceCount: number = 0;
    for (const list of lists) {
      if (list.length > 0) sourceCount += 1;
      for (const tracker of list) {
        if (mergedNetwork.length >= MAX_MERGED_NETWORK_TRACKERS) break;
        const key: string = normalizeTrackerUrlKey(tracker);
        if (mergedNetworkSeen.has(key)) continue;
        mergedNetworkSeen.add(key);
        mergedNetwork.push(tracker);
      }
    }
    if (mergedNetwork.length > 0) {
      const trackers: Array<string> = this.mergeWithFallbacks(mergedNetwork);
      await this.write({ url: cacheKey, updatedMs: Date.now(), trackers });
      return { trackers, fromNetwork: true, sourceCount };
    }
    const cached: CachedTrackers | undefined = await this.read();
    const fallbackList: Array<string> = cached !== undefined && cached.trackers.length > 0 ?
      this.mergeWithFallbacks(cached.trackers) : Array.from(FALLBACK_TRACKERS);
    return { trackers: fallbackList, fromNetwork: false, sourceCount: 0 };
  }

  private async fetchSingle(url: string): Promise<Array<string>> {
    const request: http.HttpRequest = http.createHttp();
    try {
      const headers: Record<string, string> = {
        'User-Agent': TRACKER_USER_AGENT,
        'Accept': 'text/plain, */*'
      };
      const response: http.HttpResponse = await request.request(url, {
        method: http.RequestMethod.GET, expectDataType: http.HttpDataType.STRING,
        header: headers as Object,
        connectTimeout: TRACKER_TIMEOUT_MS, readTimeout: TRACKER_TIMEOUT_MS,
        maxLimit: 256 * 1024, maxRedirects: 0, usingCache: false, usingProxy: true
      });
      return response.responseCode === 200 && typeof response.result === 'string'
        ? parseTrackerList(response.result) : [];
    } catch (_) {
      return [];
    } finally {
      request.destroy();
    }
  }

  private async fetchSourceWithMirrors(url: string): Promise<Array<string>> {
    const candidates: Array<string> = [url];
    if (url === DEFAULT_TRACKER_LIST_URL) {
      for (const mirror of TRACKER_LIST_MIRRORS) {
        if (candidates.indexOf(mirror) < 0) candidates.push(mirror);
      }
    }
    for (const candidate of candidates) {
      const trackers: Array<string> = await this.fetchSingle(candidate);
      if (trackers.length > 0) return trackers;
    }
    return [];
  }

  private async readSources(legacyUrl?: string): Promise<Array<TrackerListSource>> {
    try {
      if (!(await fs.access(this.sourcesPath))) return defaultTrackerSources(legacyUrl);
      return decodeTrackerSources(await fs.readText(this.sourcesPath), legacyUrl);
    } catch (_) {
      return defaultTrackerSources(legacyUrl);
    }
  }

  private updateSources(change: (sources: Array<TrackerListSource>) => Array<TrackerListSource>): Promise<void> {
    const next: Promise<void> = this.sourcesTail.then(async (): Promise<void> => {
      const current: Array<TrackerListSource> = await this.readSources(this.legacyUrl);
      const updated: Array<TrackerListSource> = change(current);
      const part: string = this.sourcesPath + '.part';
      try {
        const file: fs.File = await fs.open(part, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
        try {
          await fs.write(file.fd, encodeTrackerSources(updated));
        } finally {
          await fs.close(file);
        }
        await fs.rename(part, this.sourcesPath);
      } catch (error) {
        await fs.unlink(part).catch((): void => {});
        throw error as Error;
      }
    });
    this.sourcesTail = next.catch((): void => {});
    return next;
  }

  private async read(): Promise<CachedTrackers | undefined> {
    try {
      const cache: CachedTrackers = JSON.parse(await fs.readText(this.path)) as CachedTrackers;
      if (typeof cache.url !== 'string' || !Number.isFinite(cache.updatedMs) || !Array.isArray(cache.trackers)) {
        return undefined;
      }
      const trackers: Array<string> = parseTrackerList(cache.trackers.join('\n'), MAX_MERGED_NETWORK_TRACKERS + FALLBACK_TRACKERS.length);
      return trackers.length > 0 ? { url: cache.url, updatedMs: cache.updatedMs, trackers } : undefined;
    } catch (_) {
      return undefined;
    }
  }

  private async write(cache: CachedTrackers): Promise<void> {
    const part: string = this.path + '.part';
    try {
      const file: fs.File = await fs.open(part, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
      try {
        await fs.write(file.fd, JSON.stringify(cache));
      } finally {
        await fs.close(file);
      }
      await fs.rename(part, this.path);
    } catch (_) {
      if (await fs.access(part).catch((): boolean => false)) await fs.unlink(part).catch((): void => {});
    }
  }
}
