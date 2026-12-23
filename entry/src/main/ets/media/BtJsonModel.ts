import { parseAnitomy } from './AnitomyParser.ts';
import { magnetHash } from './BtRssModel.ts';
import type { BtResourceItem, BtSiteId } from './BtRssModel.ts';
import type { BtJsonAdapterKind } from './BtSubscriptionModel.ts';
import { sanitizeBtTrackerUrl } from './TrackerListModel.ts';

export const MAX_BT_JSON_BYTES: number = 4 * 1024 * 1024;

interface YtsTorrent {
  readonly url?: string;
  readonly hash?: string;
  readonly quality?: string;
  readonly type?: string;
  readonly seeds?: number | string;
  readonly size_bytes?: number | string;
  readonly date_uploaded?: string;
  readonly date_uploaded_unix?: number | string;
}

interface YtsMovie {
  readonly title?: string;
  readonly title_long?: string;
  readonly year?: number | string;
  readonly url?: string;
  readonly torrents?: Array<YtsTorrent>;
}

interface YtsData {
  readonly movies?: Array<YtsMovie>;
}

interface YtsResponse {
  readonly data?: YtsData;
}

interface EztvTorrent {
  readonly hash?: string;
  readonly title?: string;
  readonly magnet_url?: string;
  readonly torrent_url?: string;
  readonly episode_url?: string;
  readonly seeds?: number | string;
  readonly size_bytes?: number | string;
  readonly date_released_unix?: number | string;
}

interface EztvResponse {
  readonly torrents?: Array<EztvTorrent>;
}

interface KnabenItem {
  readonly title?: string;
  readonly magnetUrl?: string;
  readonly magnet?: string;
  readonly hash?: string;
  readonly link?: string;
  readonly torrentUrl?: string;
  readonly details?: string;
  readonly bytes?: number | string;
  readonly size?: number | string;
  readonly seeders?: number | string;
  readonly seeds?: number | string;
  readonly date?: number | string;
  readonly pubDate?: number | string;
}

interface KnabenResponse {
  readonly hits?: Array<KnabenItem>;
  readonly results?: Array<KnabenItem>;
}

interface ApibayItem {
  readonly id?: string | number;
  readonly name?: string;
  readonly info_hash?: string;
  readonly seeders?: string | number;
  readonly size?: string | number;
  readonly added?: string | number;
}

const ZERO_INFO_HASH: string = '0'.repeat(40);

function toSafeInt(raw: number | string | undefined, allowZero: boolean): number | undefined {
  if (raw === undefined) return undefined;
  const value: number = typeof raw === 'number' ? raw : raw.trim().length > 0 ? Number(raw) : Number.NaN;
  if (!Number.isSafeInteger(value)) return undefined;
  return allowZero ? (value >= 0 ? value : undefined) : (value > 0 ? value : undefined);
}

function toPubDateMs(raw: number | string | undefined): number | undefined {
  if (raw === undefined) return undefined;
  if (typeof raw === 'number') {
    if (!Number.isFinite(raw) || raw <= 0) return undefined;
    return raw < 10_000_000_000 ? Math.round(raw * 1000) : Math.round(raw);
  }
  const trimmed: string = raw.trim();
  if (trimmed.length === 0) return undefined;
  if (/^\d+$/.test(trimmed)) {
    const num: number = Number(trimmed);
    if (!Number.isFinite(num) || num <= 0) return undefined;
    return num < 10_000_000_000 ? Math.round(num * 1000) : Math.round(num);
  }
  const parsed: number = Date.parse(trimmed);
  return Number.isFinite(parsed) && parsed > 0 ? parsed : undefined;
}

function cleanHexHash(raw: string | undefined): string | undefined {
  if (typeof raw !== 'string') return undefined;
  const lower: string = raw.trim().toLowerCase();
  return /^[a-f0-9]{40}$/.test(lower) ? lower : undefined;
}

function cleanHttpsUrl(raw: string | undefined): string | undefined {
  if (typeof raw !== 'string') return undefined;
  const url: string = sanitizeBtTrackerUrl(raw.trim(), '');
  return url.length > 0 ? url : undefined;
}

function cleanMagnet(raw: string | undefined): string | undefined {
  if (typeof raw !== 'string') return undefined;
  const trimmed: string = raw.trim();
  return magnetHash(trimmed) !== undefined ? trimmed : undefined;
}

function buildMagnet(hash: string, title: string): string {
  return 'magnet:?xt=urn:btih:' + hash + '&dn=' + encodeURIComponent(title);
}

function normalizeResolution(raw: string | undefined): string | undefined {
  if (typeof raw !== 'string') return undefined;
  const lower: string = raw.trim().toLowerCase();
  if (lower === '4k' || lower === 'uhd') return '2160p';
  if (/^(?:2160p|1080p|720p|480p|3d)$/.test(lower)) return lower;
  return undefined;
}

function episodeLabelFrom(episode: number | undefined, episodeEnd: number | undefined): string | undefined {
  if (episode === undefined) return undefined;
  return episodeEnd === undefined ? String(episode) : episode + '–' + episodeEnd;
}

function parseYts(parsed: YtsResponse, site: BtSiteId, sourceName?: string): Array<BtResourceItem> {
  const movies: Array<YtsMovie> | undefined = parsed?.data?.movies;
  if (!Array.isArray(movies)) return [];
  const items: Array<BtResourceItem> = [];
  const seen: Set<string> = new Set();
  for (const movie of movies) {
    const baseTitle: string = typeof movie?.title_long === 'string' && movie.title_long.trim().length > 0
      ? movie.title_long.trim()
      : typeof movie?.title === 'string' ? movie.title.trim() : '';
    if (baseTitle.length === 0 || !Array.isArray(movie.torrents)) continue;
    const yearNum: number | undefined = toSafeInt(movie.year, false);
    const hasYear: boolean = yearNum !== undefined && baseTitle.includes('(' + String(yearNum) + ')');
    const movieTitle: string = yearNum !== undefined && !hasYear ? baseTitle + ' (' + String(yearNum) + ')' : baseTitle;
    const detailUrl: string | undefined = cleanHttpsUrl(movie.url);
    for (const torrent of movie.torrents) {
      const hash: string | undefined = cleanHexHash(torrent?.hash);
      if (hash === undefined || seen.has(hash)) continue;
      seen.add(hash);
      const quality: string = typeof torrent.quality === 'string' ? torrent.quality.trim() : '';
      const releaseType: string = typeof torrent.type === 'string' ? torrent.type.trim() : '';
      const tagParts: Array<string> = [];
      if (quality.length > 0) tagParts.push(quality);
      if (releaseType.length > 0) tagParts.push(releaseType);
      const title: string = tagParts.length > 0 ? movieTitle + ' [' + tagParts.join(' ') + ']' : movieTitle;
      const resolution: string | undefined = normalizeResolution(quality) ??
        parseAnitomy(title).resolution?.toLowerCase();
      items.push({
        id: hash,
        site,
        sourceName,
        infoHash: hash,
        title,
        resolution,
        sizeBytes: toSafeInt(torrent.size_bytes, false),
        seeders: toSafeInt(torrent.seeds, true),
        pubDateMs: toPubDateMs(torrent.date_uploaded_unix) ?? toPubDateMs(torrent.date_uploaded),
        magnetUrl: buildMagnet(hash, title),
        torrentUrl: cleanHttpsUrl(torrent.url),
        detailUrl
      });
    }
  }
  return items;
}

function parseEztv(parsed: EztvResponse, site: BtSiteId, sourceName?: string): Array<BtResourceItem> {
  const torrents: Array<EztvTorrent> | undefined = parsed?.torrents;
  if (!Array.isArray(torrents)) return [];
  const items: Array<BtResourceItem> = [];
  const seen: Set<string> = new Set();
  for (const entry of torrents) {
    const title: string = typeof entry?.title === 'string' ? entry.title.trim() : '';
    if (title.length === 0) continue;
    const magnetUrl: string | undefined = cleanMagnet(entry.magnet_url);
    const infoHash: string | undefined = cleanHexHash(entry.hash) ??
      (magnetUrl !== undefined ? magnetHash(magnetUrl) : undefined);
    const torrentUrl: string | undefined = cleanHttpsUrl(entry.torrent_url);
    const id: string | undefined = infoHash ?? torrentUrl ?? magnetUrl;
    if (id === undefined || seen.has(id)) continue;
    seen.add(id);
    const parsedTitle = parseAnitomy(title);
    items.push({
      id,
      site,
      sourceName,
      infoHash,
      title,
      subgroup: parsedTitle.releaseGroup,
      resolution: parsedTitle.resolution?.toLowerCase(),
      episodeLabel: episodeLabelFrom(parsedTitle.episode, parsedTitle.episodeEnd),
      sizeBytes: toSafeInt(entry.size_bytes, false),
      seeders: toSafeInt(entry.seeds, true),
      pubDateMs: toPubDateMs(entry.date_released_unix),
      magnetUrl: magnetUrl ?? (infoHash !== undefined ? buildMagnet(infoHash, title) : undefined),
      torrentUrl,
      detailUrl: cleanHttpsUrl(entry.episode_url)
    });
  }
  return items;
}

function parseKnaben(parsed: KnabenResponse | Array<KnabenItem>, site: BtSiteId, sourceName?: string): Array<BtResourceItem> {
  const rows: Array<KnabenItem> | undefined = Array.isArray(parsed)
    ? parsed
    : Array.isArray(parsed?.hits) ? parsed.hits : Array.isArray(parsed?.results) ? parsed.results : undefined;
  if (rows === undefined) return [];
  const items: Array<BtResourceItem> = [];
  const seen: Set<string> = new Set();
  for (const entry of rows) {
    const title: string = typeof entry?.title === 'string' ? entry.title.trim() : '';
    if (title.length === 0) continue;
    const magnetUrl: string | undefined = cleanMagnet(entry.magnetUrl) ?? cleanMagnet(entry.magnet);
    const infoHash: string | undefined = cleanHexHash(entry.hash) ??
      (magnetUrl !== undefined ? magnetHash(magnetUrl) : undefined);
    const rawLink: string | undefined = cleanHttpsUrl(entry.torrentUrl) ?? cleanHttpsUrl(entry.link);
    const torrentUrl: string | undefined = rawLink !== undefined && /\.torrent(?:\?|$)/i.test(rawLink) ? rawLink : undefined;
    const detailUrl: string | undefined = cleanHttpsUrl(entry.details) ??
      (torrentUrl === undefined ? rawLink : undefined);
    const id: string | undefined = infoHash ?? torrentUrl ?? magnetUrl;
    if (id === undefined || seen.has(id)) continue;
    seen.add(id);
    const parsedTitle = parseAnitomy(title);
    items.push({
      id,
      site,
      sourceName,
      infoHash,
      title,
      subgroup: parsedTitle.releaseGroup,
      resolution: parsedTitle.resolution?.toLowerCase(),
      episodeLabel: episodeLabelFrom(parsedTitle.episode, parsedTitle.episodeEnd),
      sizeBytes: toSafeInt(entry.bytes, false) ?? toSafeInt(entry.size, false),
      seeders: toSafeInt(entry.seeders, true) ?? toSafeInt(entry.seeds, true),
      pubDateMs: toPubDateMs(entry.date) ?? toPubDateMs(entry.pubDate),
      magnetUrl: magnetUrl ?? (infoHash !== undefined ? buildMagnet(infoHash, title) : undefined),
      torrentUrl,
      detailUrl
    });
  }
  return items;
}

function parseApibay(parsed: Array<ApibayItem>, site: BtSiteId, sourceName?: string): Array<BtResourceItem> {
  if (!Array.isArray(parsed)) return [];
  const items: Array<BtResourceItem> = [];
  const seen: Set<string> = new Set();
  for (const entry of parsed) {
    const infoHash: string | undefined = cleanHexHash(entry?.info_hash);
    if (infoHash === undefined || infoHash === ZERO_INFO_HASH || seen.has(infoHash)) continue;
    const title: string = typeof entry?.name === 'string' ? entry.name.trim() : '';
    if (title.length === 0) continue;
    seen.add(infoHash);
    const parsedTitle = parseAnitomy(title);
    items.push({
      id: infoHash,
      site,
      sourceName,
      infoHash,
      title,
      subgroup: parsedTitle.releaseGroup,
      resolution: parsedTitle.resolution?.toLowerCase(),
      episodeLabel: episodeLabelFrom(parsedTitle.episode, parsedTitle.episodeEnd),
      sizeBytes: toSafeInt(entry.size, false),
      seeders: toSafeInt(entry.seeders, true),
      pubDateMs: toPubDateMs(entry.added),
      magnetUrl: buildMagnet(infoHash, title)
    });
  }
  return items;
}

export function parseBtJsonResponse(
  adapter: BtJsonAdapterKind,
  rawText: string,
  site: BtSiteId,
  sourceName?: string
): Array<BtResourceItem> {
  if (rawText.length === 0 || rawText.length > MAX_BT_JSON_BYTES) return [];
  let parsed: YtsResponse | EztvResponse | KnabenResponse | Array<KnabenItem> | Array<ApibayItem> | null;
  try {
    parsed = JSON.parse(rawText) as YtsResponse | EztvResponse | KnabenResponse | Array<KnabenItem> | Array<ApibayItem> | null;
  } catch (_) {
    return [];
  }
  if (parsed === null || typeof parsed !== 'object') return [];
  if (adapter === 'yts') return parseYts(parsed as YtsResponse, site, sourceName);
  if (adapter === 'eztv') return parseEztv(parsed as EztvResponse, site, sourceName);
  if (adapter === 'knaben') return parseKnaben(parsed as KnabenResponse | Array<KnabenItem>, site, sourceName);
  if (adapter === 'apibay') return parseApibay(parsed as Array<ApibayItem>, site, sourceName);
  return [];
}
