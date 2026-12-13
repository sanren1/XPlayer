import { fileIo as fs } from '@kit.CoreFileKit';
import { http } from '@kit.NetworkKit';
import {
  DEFAULT_TRACKER_LIST_URL, FALLBACK_TRACKERS, TRACKER_CACHE_TTL_MS, TRACKER_LIST_MIRRORS,
  parseTrackerList, sanitizeBtTrackerUrl
} from './TrackerListModel';

const TRACKER_TIMEOUT_MS: number = 10000;
const TRACKER_USER_AGENT: string = 'XPlayer/1.0.1 (HarmonyOS)';

interface CachedTrackers {
  readonly url: string;
  readonly updatedMs: number;
  readonly trackers: Array<string>;
}

export interface TrackerRefreshResult {
  readonly trackers: Array<string>;
  readonly fromNetwork: boolean;
}

export class TrackerListService {
  private static services: Map<string, TrackerListService> = new Map();
  private readonly path: string;
  private pending: Map<string, Promise<TrackerRefreshResult>> = new Map();
  private writeTail: Promise<void> = Promise.resolve();

  constructor(cacheDir: string) {
    this.path = cacheDir + '/bt-trackers.json';
  }

  static forCache(cacheDir: string): TrackerListService {
    const existing: TrackerListService | undefined = TrackerListService.services.get(cacheDir);
    if (existing !== undefined) return existing;
    const service: TrackerListService = new TrackerListService(cacheDir);
    TrackerListService.services.set(cacheDir, service);
    return service;
  }

  async getTrackers(rawUrl: string): Promise<Array<string>> {
    const url: string = sanitizeBtTrackerUrl(rawUrl, DEFAULT_TRACKER_LIST_URL);
    const cache: CachedTrackers | undefined = await this.read();
    if (cache?.url === url && cache.trackers.length > 0) {
      if (Date.now() - cache.updatedMs >= TRACKER_CACHE_TTL_MS) void this.refreshTrackers(url);
      return Array.from(new Set<string>([...FALLBACK_TRACKERS, ...cache.trackers])).slice(0, 150);
    }
    const trackers: Array<string> = await this.refreshTrackers(url);
    return Array.from(new Set<string>([...FALLBACK_TRACKERS, ...trackers])).slice(0, 150);
  }

  async refreshTrackers(rawUrl: string): Promise<Array<string>> {
    const res: TrackerRefreshResult = await this.refreshTrackersWithStatus(rawUrl);
    return res.trackers;
  }

  refreshTrackersWithStatus(rawUrl: string): Promise<TrackerRefreshResult> {
    const url: string = sanitizeBtTrackerUrl(rawUrl, DEFAULT_TRACKER_LIST_URL);
    const existing: Promise<TrackerRefreshResult> | undefined = this.pending.get(url);
    if (existing !== undefined) return existing;
    const next: Promise<TrackerRefreshResult> = this.writeTail.then((): Promise<TrackerRefreshResult> => this.fetchWithMirrors(url));
    this.pending.set(url, next);
    this.writeTail = next.then((): void => { this.pending.delete(url); }, (): void => { this.pending.delete(url); });
    return next;
  }

  async cachedCount(): Promise<number> {
    return (await this.read())?.trackers.length ?? 0;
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

  private async fetchWithMirrors(url: string): Promise<TrackerRefreshResult> {
    const candidates: Array<string> = [url];
    if (url === DEFAULT_TRACKER_LIST_URL) {
      for (const mirror of TRACKER_LIST_MIRRORS) {
        if (candidates.indexOf(mirror) < 0) candidates.push(mirror);
      }
    }
    for (const candidate of candidates) {
      const trackers: Array<string> = await this.fetchSingle(candidate);
      if (trackers.length > 0) {
        await this.write({ url, updatedMs: Date.now(), trackers });
        return { trackers, fromNetwork: true };
      }
    }
    const cached: CachedTrackers | undefined = await this.read();
    return { trackers: cached?.trackers ?? Array.from(FALLBACK_TRACKERS), fromNetwork: false };
  }

  private async read(): Promise<CachedTrackers | undefined> {
    try {
      const cache: CachedTrackers = JSON.parse(await fs.readText(this.path)) as CachedTrackers;
      if (typeof cache.url !== 'string' || !Number.isFinite(cache.updatedMs) || !Array.isArray(cache.trackers)) {
        return undefined;
      }
      const trackers: Array<string> = parseTrackerList(cache.trackers.join('\n'));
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
