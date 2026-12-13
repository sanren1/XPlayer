export const DEFAULT_TRACKER_LIST_URL: string = 'https://cf.trackerslist.com/all.txt';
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
  'http://tracker.mywaifu.best:6969/announce'
];

export function parseTrackerList(rawText: string, maxCount: number = 150): Array<string> {
  const limit: number = Math.min(150, Math.floor(maxCount));
  const urls: Set<string> = new Set<string>();
  for (const line of rawText.split(/\r?\n/)) {
    if (urls.size >= limit) break;
    const value: string = line.trim();
    if (/^(?:https?|udp):\/\/[^\s\u0000-\u001f\u007f]+$/.test(value)) urls.add(value);
  }
  return Array.from(urls);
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
