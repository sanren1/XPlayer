import { parseAnitomy } from './AnitomyParser.ts';
import { parseBtQualityTags } from './BtQualityModel.ts';
import type { BtQualityTags } from './BtQualityModel.ts';
import { magnetHash } from './BtRssModel.ts';
import type { BtResourceItem, BtSiteId } from './BtRssModel.ts';
import type { BtJsonAdapterKind, BtJsonMapping } from './BtSubscriptionModel.ts';
import { sanitizeBtTrackerUrl } from './TrackerListModel.ts';

export const MAX_BT_JSON_BYTES: number = 4 * 1024 * 1024;
export const YTS_API_ORIGINS: ReadonlyArray<string> = [
  'https://yts.bz',
  'https://yts.am',
  'https://yts.lt',
  'https://movies-api.accel.li'
];

const YTS_ORIGIN_RE: RegExp = /^https:\/\/(?:yts\.mx|yts\.lt|yts\.bz|yts\.am|movies-api\.accel\.li)(?=\/|\?|$)/i;
const IMDB_ID_RE: RegExp = /^tt\d{5,12}$/i;

function extractHttpsOrigin(url: string): string | undefined {
  const match: RegExpExecArray | null = /^https:\/\/[^/?#]+/i.exec(url.trim());
  if (match === null) return undefined;
  const clean: string = sanitizeBtTrackerUrl(match[0], '');
  return clean.length > 0 ? clean : undefined;
}

/** Builds an EZTV IMDb-exact query URL when a valid `tt...` IMDb ID is provided. */
export function buildEztvImdbUrl(baseUrl: string, imdbId: string): string | undefined {
  const id: string = imdbId.trim().toLowerCase();
  if (!IMDB_ID_RE.test(id)) return undefined;
  const origin: string | undefined = extractHttpsOrigin(baseUrl);
  if (origin === undefined) return undefined;
  const digits: string = id.slice(2);
  return origin + '/api/get-torrents?imdb_id=' + digits + '&limit=100&page=1';
}

/** Builds a YTS IMDb-exact query URL when a valid `tt...` IMDb ID is provided. */
export function buildYtsImdbUrl(baseUrl: string, imdbId: string): string | undefined {
  const id: string = imdbId.trim().toLowerCase();
  if (!IMDB_ID_RE.test(id)) return undefined;
  const origin: string | undefined = extractHttpsOrigin(baseUrl);
  if (origin === undefined) return undefined;
  return origin + '/api/v2/list_movies.json?query_term=' + encodeURIComponent(id) + '&limit=20';
}

/** Maps an XPlayer BT source category to Knaben API numeric category filter IDs. */
export function knabenCategoriesForBtCategory(category?: string): Array<number> | undefined {
  if (category === 'movie') return [3000000];
  if (category === 'tv') return [2000000];
  if (category === 'anime') return [6000000];
  return undefined;
}

/** Rewrites a known YTS mirror URL to another trusted YTS origin. */
export function rewriteYtsOrigin(url: string, targetOrigin: string): string {
  const match: RegExpExecArray | null = YTS_ORIGIN_RE.exec(url);
  if (match === null) return url;
  const normalized: string = targetOrigin.trim().replace(/\/+$/, '').toLowerCase();
  if (!YTS_API_ORIGINS.includes(normalized)) return url;
  return `${normalized}${url.slice(match[0].length)}`;
}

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
const HUMAN_SIZE_RE: RegExp = /^\s*([\d,]+(?:\.\d+)?)\s*(TB|TiB|GB|GiB|MB|MiB|KB|KiB|B)\s*$/i;

function toSafeInt(raw: number | string | undefined, allowZero: boolean): number | undefined {
  if (raw === undefined) return undefined;
  let value: number = Number.NaN;
  if (typeof raw === 'number') {
    value = raw;
  } else {
    const cleaned: string = raw.trim().replace(/,/g, '');
    if (cleaned.length > 0) value = Number(cleaned);
  }
  if (!Number.isSafeInteger(value)) return undefined;
  return allowZero ? (value >= 0 ? value : undefined) : (value > 0 ? value : undefined);
}

/** Parses integer bytes or human-readable size strings such as "1.4 GB" / "850 MB". */
export function parseHumanSizeBytes(raw: number | string | undefined): number | undefined {
  const direct: number | undefined = toSafeInt(raw, false);
  if (direct !== undefined) return direct;
  if (typeof raw !== 'string') return undefined;
  const match: RegExpExecArray | null = HUMAN_SIZE_RE.exec(raw);
  if (match === null) return undefined;
  const numeric: number = Number(match[1].replace(/,/g, ''));
  if (!Number.isFinite(numeric) || numeric <= 0) return undefined;
  const unit: string = match[2].toLowerCase();
  let multiplier: number = 1;
  if (unit === 'tb' || unit === 'tib') multiplier = 1024 * 1024 * 1024 * 1024;
  else if (unit === 'gb' || unit === 'gib') multiplier = 1024 * 1024 * 1024;
  else if (unit === 'mb' || unit === 'mib') multiplier = 1024 * 1024;
  else if (unit === 'kb' || unit === 'kib') multiplier = 1024;
  const bytes: number = Math.round(numeric * multiplier);
  return Number.isSafeInteger(bytes) && bytes > 0 ? bytes : undefined;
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

function parseYts(parsed: YtsResponse, site: BtSiteId, sourceName?: string, exactMatch?: boolean): Array<BtResourceItem> {
  const movies: Array<YtsMovie> | undefined = parsed?.data?.movies;
  if (!Array.isArray(movies)) return [];
  const items: Array<BtResourceItem> = [];
  const seen: Set<string> = new Set();
  const isExact: boolean | undefined = exactMatch === true ? true : undefined;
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
      const seeders: number | undefined = toSafeInt(torrent.seeds, true);
      const qualityTags: BtQualityTags = parseBtQualityTags(title, tagParts.join(' '), seeders);
      items.push({
        id: hash,
        site,
        sourceName,
        infoHash: hash,
        title,
        resolution,
        sizeBytes: toSafeInt(torrent.size_bytes, false),
        seeders,
        pubDateMs: toPubDateMs(torrent.date_uploaded_unix) ?? toPubDateMs(torrent.date_uploaded),
        magnetUrl: buildMagnet(hash, title),
        torrentUrl: cleanHttpsUrl(torrent.url),
        detailUrl,
        exactMatch: isExact,
        qualityTags
      });
    }
  }
  return items;
}

function parseEztv(parsed: EztvResponse, site: BtSiteId, sourceName?: string, exactMatch?: boolean): Array<BtResourceItem> {
  const torrents: Array<EztvTorrent> | undefined = parsed?.torrents;
  if (!Array.isArray(torrents)) return [];
  const items: Array<BtResourceItem> = [];
  const seen: Set<string> = new Set();
  const isExact: boolean | undefined = exactMatch === true ? true : undefined;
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
    const resolution: string | undefined = parsedTitle.resolution?.toLowerCase();
    const seeders: number | undefined = toSafeInt(entry.seeds, true);
    const qualityTags: BtQualityTags = parseBtQualityTags(title, resolution, seeders);
    items.push({
      id,
      site,
      sourceName,
      infoHash,
      title,
      subgroup: parsedTitle.releaseGroup ?? qualityTags.releaseGroup,
      resolution,
      episodeLabel: episodeLabelFrom(parsedTitle.episode, parsedTitle.episodeEnd),
      sizeBytes: toSafeInt(entry.size_bytes, false),
      seeders,
      pubDateMs: toPubDateMs(entry.date_released_unix),
      magnetUrl: magnetUrl ?? (infoHash !== undefined ? buildMagnet(infoHash, title) : undefined),
      torrentUrl,
      detailUrl: cleanHttpsUrl(entry.episode_url),
      exactMatch: isExact,
      qualityTags
    });
  }
  return items;
}

function parseKnaben(
  parsed: KnabenResponse | Array<KnabenItem>,
  site: BtSiteId,
  sourceName?: string,
  exactMatch?: boolean
): Array<BtResourceItem> {
  const rows: Array<KnabenItem> | undefined = Array.isArray(parsed)
    ? parsed
    : Array.isArray(parsed?.hits) ? parsed.hits : Array.isArray(parsed?.results) ? parsed.results : undefined;
  if (rows === undefined) return [];
  const items: Array<BtResourceItem> = [];
  const seen: Set<string> = new Set();
  const isExact: boolean | undefined = exactMatch === true ? true : undefined;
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
    const resolution: string | undefined = parsedTitle.resolution?.toLowerCase();
    const seeders: number | undefined = toSafeInt(entry.seeders, true) ?? toSafeInt(entry.seeds, true);
    const qualityTags: BtQualityTags = parseBtQualityTags(title, resolution, seeders);
    items.push({
      id,
      site,
      sourceName,
      infoHash,
      title,
      subgroup: parsedTitle.releaseGroup ?? qualityTags.releaseGroup,
      resolution,
      episodeLabel: episodeLabelFrom(parsedTitle.episode, parsedTitle.episodeEnd),
      sizeBytes: parseHumanSizeBytes(entry.bytes) ?? parseHumanSizeBytes(entry.size),
      seeders,
      pubDateMs: toPubDateMs(entry.date) ?? toPubDateMs(entry.pubDate),
      magnetUrl: magnetUrl ?? (infoHash !== undefined ? buildMagnet(infoHash, title) : undefined),
      torrentUrl,
      detailUrl,
      exactMatch: isExact,
      qualityTags
    });
  }
  return items;
}

function parseApibay(parsed: Array<ApibayItem>, site: BtSiteId, sourceName?: string, exactMatch?: boolean): Array<BtResourceItem> {
  if (!Array.isArray(parsed)) return [];
  const items: Array<BtResourceItem> = [];
  const seen: Set<string> = new Set();
  const isExact: boolean | undefined = exactMatch === true ? true : undefined;
  for (const entry of parsed) {
    const infoHash: string | undefined = cleanHexHash(entry?.info_hash);
    if (infoHash === undefined || infoHash === ZERO_INFO_HASH || seen.has(infoHash)) continue;
    const title: string = typeof entry?.name === 'string' ? entry.name.trim() : '';
    if (title.length === 0) continue;
    seen.add(infoHash);
    const parsedTitle = parseAnitomy(title);
    const resolution: string | undefined = parsedTitle.resolution?.toLowerCase();
    const seeders: number | undefined = toSafeInt(entry.seeders, true);
    const qualityTags: BtQualityTags = parseBtQualityTags(title, resolution, seeders);
    items.push({
      id: infoHash,
      site,
      sourceName,
      infoHash,
      title,
      subgroup: parsedTitle.releaseGroup ?? qualityTags.releaseGroup,
      resolution,
      episodeLabel: episodeLabelFrom(parsedTitle.episode, parsedTitle.episodeEnd),
      sizeBytes: toSafeInt(entry.size, false),
      seeders,
      pubDateMs: toPubDateMs(entry.added),
      magnetUrl: buildMagnet(infoHash, title),
      exactMatch: isExact,
      qualityTags
    });
  }
  return items;
}

function readDotPath(root: Object, path: string | undefined): Object | undefined {
  if (path === undefined) return root;
  const trimmed: string = path.trim();
  if (trimmed.length === 0) return root;
  const segments: Array<string> = trimmed.split('.');
  let current: Object | undefined = root;
  for (const segment of segments) {
    if (current === undefined || current === null || segment.length === 0) return undefined;
    if (Array.isArray(current)) {
      if (!/^\d+$/.test(segment)) return undefined;
      const idx: number = Number(segment);
      if (!Number.isSafeInteger(idx) || idx < 0 || idx >= current.length) return undefined;
      current = current[idx] as Object | undefined;
    } else if (typeof current === 'object') {
      const rec: Record<string, Object> = current as Record<string, Object>;
      current = rec[segment];
    } else {
      return undefined;
    }
  }
  return current;
}

function asStringField(value: Object | undefined): string | undefined {
  return typeof value === 'string' ? value : undefined;
}

function asNumberOrStringField(value: Object | undefined): number | string | undefined {
  return typeof value === 'number' || typeof value === 'string' ? value : undefined;
}

export function parseBtGenericJsonResponse(
  rawText: string,
  mapping: BtJsonMapping,
  site: BtSiteId,
  sourceName?: string,
  exactMatch?: boolean
): Array<BtResourceItem> {
  if (rawText.length === 0 || rawText.length > MAX_BT_JSON_BYTES) {
    throw new Error('BT_JSON_INVALID_RESPONSE');
  }
  if (mapping.title.trim().length === 0) return [];
  let parsed: Object | null;
  try {
    parsed = JSON.parse(rawText) as Object | null;
  } catch (_) {
    throw new Error('BT_JSON_INVALID_RESPONSE');
  }
  if (parsed === null || typeof parsed !== 'object') {
    throw new Error('BT_JSON_INVALID_RESPONSE');
  }
  const rawRows: Object | undefined = readDotPath(parsed, mapping.itemsPath);
  if (!Array.isArray(rawRows)) return [];
  const items: Array<BtResourceItem> = [];
  const seen: Set<string> = new Set();
  const isExact: boolean | undefined = exactMatch === true ? true : undefined;
  for (const rowObj of rawRows) {
    if (rowObj === null || rowObj === undefined || typeof rowObj !== 'object' || Array.isArray(rowObj)) continue;
    const row: Object = rowObj as Object;
    const rawTitle: string | undefined = asStringField(readDotPath(row, mapping.title));
    const title: string = rawTitle !== undefined ? rawTitle.trim() : '';
    if (title.length === 0) continue;
    const magnetUrl: string | undefined = mapping.magnet !== undefined
      ? cleanMagnet(asStringField(readDotPath(row, mapping.magnet)))
      : undefined;
    const explicitHash: string | undefined = mapping.infoHash !== undefined
      ? cleanHexHash(asStringField(readDotPath(row, mapping.infoHash)))
      : undefined;
    const infoHash: string | undefined = explicitHash ?? (magnetUrl !== undefined ? magnetHash(magnetUrl) : undefined);
    if (infoHash === ZERO_INFO_HASH) continue;
    const torrentUrl: string | undefined = mapping.torrentUrl !== undefined
      ? cleanHttpsUrl(asStringField(readDotPath(row, mapping.torrentUrl)))
      : undefined;
    const detailUrl: string | undefined = mapping.detailUrl !== undefined
      ? cleanHttpsUrl(asStringField(readDotPath(row, mapping.detailUrl)))
      : undefined;
    const id: string | undefined = infoHash ?? torrentUrl ?? magnetUrl;
    if (id === undefined || seen.has(id)) continue;
    seen.add(id);
    const parsedTitle = parseAnitomy(title);
    const resolution: string | undefined = parsedTitle.resolution?.toLowerCase();
    const sizeBytes: number | undefined = mapping.sizeBytes !== undefined
      ? parseHumanSizeBytes(asNumberOrStringField(readDotPath(row, mapping.sizeBytes)))
      : undefined;
    const seeders: number | undefined = mapping.seeders !== undefined
      ? toSafeInt(asNumberOrStringField(readDotPath(row, mapping.seeders)), true)
      : undefined;
    const pubDateMs: number | undefined = mapping.pubDate !== undefined
      ? toPubDateMs(asNumberOrStringField(readDotPath(row, mapping.pubDate)))
      : undefined;
    const qualityTags: BtQualityTags = parseBtQualityTags(title, resolution, seeders);
    items.push({
      id,
      site,
      sourceName,
      infoHash,
      title,
      subgroup: parsedTitle.releaseGroup ?? qualityTags.releaseGroup,
      resolution,
      episodeLabel: episodeLabelFrom(parsedTitle.episode, parsedTitle.episodeEnd),
      sizeBytes,
      seeders,
      pubDateMs,
      magnetUrl: magnetUrl ?? (infoHash !== undefined ? buildMagnet(infoHash, title) : undefined),
      torrentUrl,
      detailUrl,
      exactMatch: isExact,
      qualityTags
    });
  }
  return items;
}

export function parseBtJsonResponse(
  adapter: BtJsonAdapterKind,
  rawText: string,
  site: BtSiteId,
  sourceName?: string,
  mapping?: BtJsonMapping,
  exactMatch?: boolean
): Array<BtResourceItem> {
  if (adapter === 'generic') {
    if (mapping === undefined) return [];
    return parseBtGenericJsonResponse(rawText, mapping, site, sourceName, exactMatch);
  }
  if (rawText.length === 0 || rawText.length > MAX_BT_JSON_BYTES) return [];
  let parsed: YtsResponse | EztvResponse | KnabenResponse | Array<KnabenItem> | Array<ApibayItem> | null;
  try {
    parsed = JSON.parse(rawText) as YtsResponse | EztvResponse | KnabenResponse | Array<KnabenItem> | Array<ApibayItem> | null;
  } catch (_) {
    return [];
  }
  if (parsed === null || typeof parsed !== 'object') return [];
  if (adapter === 'yts') return parseYts(parsed as YtsResponse, site, sourceName, exactMatch);
  if (adapter === 'eztv') return parseEztv(parsed as EztvResponse, site, sourceName, exactMatch);
  if (adapter === 'knaben') return parseKnaben(parsed as KnabenResponse | Array<KnabenItem>, site, sourceName, exactMatch);
  if (adapter === 'apibay') return parseApibay(parsed as Array<ApibayItem>, site, sourceName, exactMatch);
  return [];
}

function normalizeForKeywordMatch(raw: string): string {
  return raw.toLowerCase().replace(/[^a-z0-9\u4e00-\u9fff\u3040-\u30ff]+/g, ' ').trim();
}

/** Ensures EZTV `/api/get-torrents` query carries at least `minLimit` items for client-side filtering. */
export function ensureEztvMinLimit(url: string, minLimit: number = 100): string {
  const safeMin: number = Number.isInteger(minLimit) && minLimit > 0 ? minLimit : 100;
  const match: RegExpExecArray | null = /([?&]limit=)(\d+)/i.exec(url);
  if (match !== null) {
    const current: number = Number(match[2]);
    if (Number.isInteger(current) && current >= safeMin) return url;
    return url.slice(0, match.index) + match[1] + String(safeMin) + url.slice(match.index + match[0].length);
  }
  return url + (url.includes('?') ? '&' : '?') + 'limit=' + String(safeMin);
}

/** Client-side keyword filter for sources (e.g. EZTV) whose API ignores search keywords. */
export function filterBtItemsByKeyword(items: ReadonlyArray<BtResourceItem>, keyword: string): Array<BtResourceItem> {
  const trimmed: string = keyword.trim();
  if (trimmed.length === 0) return items.slice();
  const normKeyword: string = normalizeForKeywordMatch(trimmed);
  if (normKeyword.length === 0) return items.slice();
  const compactKeyword: string = normKeyword.replace(/\s+/g, '');
  const allTokens: Array<string> = normKeyword.split(' ').filter((t: string): boolean => t.length > 0);
  const longTokens: Array<string> = allTokens.filter((t: string): boolean => t.length >= 2);
  const requiredTokens: Array<string> = longTokens.length > 0 ? longTokens : allTokens;
  const out: Array<BtResourceItem> = [];
  for (let i: number = 0; i < items.length; i++) {
    const item: BtResourceItem = items[i];
    const normTitle: string = normalizeForKeywordMatch(item.title);
    const compactTitle: string = normTitle.replace(/\s+/g, '');
    const exactSub: boolean = normTitle.includes(normKeyword) ||
      (compactKeyword.length >= 2 && compactTitle.includes(compactKeyword));
    if (exactSub) {
      out.push(item);
      continue;
    }
    let allHit: boolean = requiredTokens.length > 0;
    for (let j: number = 0; j < requiredTokens.length; j++) {
      if (!normTitle.includes(requiredTokens[j])) {
        allHit = false;
        break;
      }
    }
    if (allHit) out.push(item);
  }
  return out;
}
