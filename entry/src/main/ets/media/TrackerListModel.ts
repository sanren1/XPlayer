export const DEFAULT_TRACKER_LIST_URL: string = 'https://cf.trackerslist.com/all.txt';
export const DEFAULT_TRACKER_SOURCE_ID: string = 'xiu2-default';
export const DEFAULT_TRACKER_SOURCE_NAME: string = 'XIU2 TrackersListCollection（默认）';
export const TRACKER_SOURCE_REPO_URL: string = 'https://github.com/XIU2/TrackersListCollection';
export const TRACKER_LIST_MIRRORS: ReadonlyArray<string> = [
  'https://trackerslist.com/all.txt',
  'https://fastly.jsdelivr.net/gh/XIU2/TrackersListCollection@master/all.txt',
  'https://gcore.jsdelivr.net/gh/XIU2/TrackersListCollection@master/all.txt'
];
export const DEFAULT_MIKAN_BASE_URL: string = 'https://mikanani.me';
export const DEFAULT_DMHY_BASE_URL: string = 'https://share.dmhy.org';
export const TRACKER_CACHE_TTL_MS: number = 24 * 60 * 60 * 1000;

// Public HTTP/HTTPS/UDP endpoints (IPv4 + IPv6, anime- and China-accessible).
export const FALLBACK_TRACKERS: ReadonlyArray<string> = [
  'udp://tracker.opentrackr.org:1337/announce',
  'http://open.acgtracker.com:1096/announce',
  'https://tr.bangumi.moe:9696/announce',
  'http://tr.bangumi.moe:6969/announce',
  'udp://tr.bangumi.moe:6969/announce',
  'https://tracker.tamersunion.org:443/announce',
  'https://tracker.yemekyedim.com:443/announce',
  'http://t.nyaatracker.com/announce',
  'http://tracker.acgnx.se/announce',
  'udp://tracker.moeking.me:6969/announce',
  'udp://tracker.bittor.pw:1337/announce',
  'http://tracker.gbitt.info/announce',
  'udp://open.demonii.com:1337/announce',
  'udp://open.stealth.si:80/announce',
  'udp://tracker.torrent.eu.org:451/announce',
  'udp://exodus.desync.com:6969/announce',
  'udp://explodie.org:6969/announce',
  'udp://tracker.dler.org:6969/announce',
  'udp://opentracker.lain.moscow:6969/announce',
  'http://bt1.archive.org:6969/announce',
  'http://tracker.mywaifu.best:6969/announce',
  'udp://open.tracker.cl:1337/announce',
  'udp://tracker.openbittorrent.com:6969/announce',
  'udp://tracker.tiny-vps.com:6969/announce',
  'udp://tracker.cyberia.is:6969/announce',
  'udp://opentracker.io:6969/announce',
  'udp://tracker.bitsearch.to:1337/announce',
  'https://tracker.gbitt.info:443/announce',
  'http://tracker.opentrackr.org:1337/announce',
  'udp://p4p.arenabg.com:1337/announce',
  'udp://tracker.leechers-paradise.org:6969/announce',
  'udp://retracker01-msk-virt.corbina.net:80/announce',
  'udp://tracker.qu.ax:6969/announce',
  'https://tracker.opentrackr.org:443/announce',
  'udp://tracker.srv00.com:6969/announce',
  'udp://tracker.fnix.net:6969/announce'
];

export function normalizeTrackerUrlKey(url: string): string {
  const match: RegExpMatchArray | null = /^(https?|udp):\/\/([^/?#]+)(.*)$/i.exec(url);
  if (match === null) return url.toLowerCase();
  return match[1].toLowerCase() + '://' + match[2].toLowerCase() + match[3];
}

export function parseTrackerList(rawText: string, maxCount: number = 150): Array<string> {
  const limit: number = Math.min(150, Math.floor(maxCount));
  const seen: Set<string> = new Set<string>();
  const urls: Array<string> = [];
  for (const line of rawText.split(/\r?\n/)) {
    if (urls.length >= limit) break;
    const value: string = line.trim();
    if (!/^(?:https?|udp):\/\/[^\s\u0000-\u001f\u007f]+$/i.test(value)) continue;
    const key: string = normalizeTrackerUrlKey(value);
    if (seen.has(key)) continue;
    seen.add(key);
    urls.push(value);
  }
  return urls;
}

export function sanitizeBtBaseUrl(raw: string | undefined, fallback: string): string {
  if (typeof raw !== 'string') return fallback;
  const match: RegExpMatchArray | null =
    /^https:\/\/([a-z0-9](?:[a-z0-9-]*[a-z0-9])?(?:\.[a-z0-9](?:[a-z0-9-]*[a-z0-9])?)*)(?::(\d{1,5}))?(\/[^\s?#\\\u0000-\u001f\u007f]*)?$/i
      .exec(raw.trim());
  if (match === null || (match[2] !== undefined && (Number(match[2]) < 1 || Number(match[2]) > 65535))) return fallback;
  const port: string = match[2] === undefined ? '' : ':' + match[2];
  return 'https://' + match[1].toLowerCase() + port + (match[3] ?? '').replace(/\/+$/, '');
}

export function sanitizeBtTrackerUrl(raw: string | undefined, fallback: string): string {
  if (typeof raw !== 'string') return fallback;
  const value: string = raw.trim();
  const split: number = value.indexOf('?');
  if (split < 0) return sanitizeBtBaseUrl(value, fallback);
  const base: string = sanitizeBtBaseUrl(value.slice(0, split), '');
  const query: string = value.slice(split + 1);
  return base.length > 0 && !/[\s#\\\u0000-\u001f\u007f]/.test(query) ? base + '?' + query : fallback;
}

export interface TrackerListSource {
  readonly id: string;
  readonly name: string;
  readonly url: string;
  readonly enabled: boolean;
  readonly builtIn?: boolean;
}

function defaultBuiltInSource(): TrackerListSource {
  return {
    id: DEFAULT_TRACKER_SOURCE_ID,
    name: DEFAULT_TRACKER_SOURCE_NAME,
    url: DEFAULT_TRACKER_LIST_URL,
    enabled: true,
    builtIn: true
  };
}

function trackerHostLabel(url: string): string {
  return /^https:\/\/([^/?#:]+)/i.exec(url)?.[1] ?? '自定义 Tracker';
}

export function defaultTrackerSources(legacyUrl?: string): Array<TrackerListSource> {
  const sources: Array<TrackerListSource> = [defaultBuiltInSource()];
  const cleanLegacy: string = sanitizeBtTrackerUrl(legacyUrl, '');
  if (cleanLegacy.length > 0 && cleanLegacy.toLowerCase() !== DEFAULT_TRACKER_LIST_URL.toLowerCase()) {
    sources.push({
      id: 'legacy-custom',
      name: trackerHostLabel(cleanLegacy),
      url: cleanLegacy,
      enabled: true
    });
  }
  return sources;
}

export function encodeTrackerSources(sources: ReadonlyArray<TrackerListSource>): string {
  return JSON.stringify(sources);
}

export function decodeTrackerSources(raw: string, legacyUrl?: string): Array<TrackerListSource> {
  let parsed: Array<TrackerListSource> | null;
  try {
    parsed = JSON.parse(raw) as Array<TrackerListSource> | null;
  } catch (_) {
    return defaultTrackerSources(legacyUrl);
  }
  if (!Array.isArray(parsed)) return defaultTrackerSources(legacyUrl);
  const result: Array<TrackerListSource> = [];
  const seenIds: Set<string> = new Set<string>();
  const seenUrls: Set<string> = new Set<string>();
  let hasBuiltIn: boolean = false;
  for (const item of parsed) {
    if (typeof item?.id !== 'string' || !item.id.trim() || typeof item.url !== 'string' || typeof item.enabled !== 'boolean') {
      continue;
    }
    const id: string = item.id.trim();
    if (seenIds.has(id)) continue;
    if (id === DEFAULT_TRACKER_SOURCE_ID) {
      hasBuiltIn = true;
      seenIds.add(id);
      seenUrls.add(DEFAULT_TRACKER_LIST_URL.toLowerCase());
      const name: string = typeof item.name === 'string' && item.name.trim().length > 0 ?
        item.name.trim() : DEFAULT_TRACKER_SOURCE_NAME;
      result.push({ id, name, url: DEFAULT_TRACKER_LIST_URL, enabled: item.enabled, builtIn: true });
      continue;
    }
    const cleanUrl: string = sanitizeBtTrackerUrl(item.url, '');
    if (cleanUrl.length === 0) continue;
    const urlKey: string = cleanUrl.toLowerCase();
    if (urlKey === DEFAULT_TRACKER_LIST_URL.toLowerCase() || seenUrls.has(urlKey)) continue;
    seenIds.add(id);
    seenUrls.add(urlKey);
    const name: string = typeof item.name === 'string' && item.name.trim().length > 0 ?
      item.name.trim() : trackerHostLabel(cleanUrl);
    result.push({ id, name, url: cleanUrl, enabled: item.enabled });
  }
  if (!hasBuiltIn) {
    result.unshift(defaultBuiltInSource());
  }
  return result;
}
