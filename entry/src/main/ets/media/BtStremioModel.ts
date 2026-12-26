import { parseAnitomy } from './AnitomyParser.ts';
import { parseBtQualityTags } from './BtQualityModel.ts';
import type { BtQualityTags } from './BtQualityModel.ts';
import { magnetHash } from './BtRssModel.ts';
import type { BtResourceItem, BtSiteId } from './BtRssModel.ts';
import { sanitizeBtTrackerUrl } from './TrackerListModel.ts';

export const MAX_STREMIO_JSON_BYTES: number = 4 * 1024 * 1024;

const IMDB_ID_RE: RegExp = /^tt\d{5,12}$/i;
const HEX_HASH_RE: RegExp = /^[a-f0-9]{40}$/i;
const ZERO_INFO_HASH: string = '0'.repeat(40);
const SEEDERS_RE: RegExp = /👤\s*(\d[\d,]*)/;
const SIZE_RE: RegExp = /💾\s*([\d.,]+)\s*(TB|TiB|GB|GiB|MB|MiB|KB|KiB|B)\b/i;
const ORIGIN_RE: RegExp = /⚙️\s*([^\r\n]+)/;

interface StremioBehaviorHints {
  readonly filename?: string;
}

interface StremioStreamEntry {
  readonly name?: string;
  readonly title?: string;
  readonly description?: string;
  readonly infoHash?: string;
  readonly fileIdx?: number;
  readonly url?: string;
  readonly sources?: Array<string>;
  readonly behaviorHints?: StremioBehaviorHints;
}

interface StremioStreamsResponse {
  readonly streams?: Array<StremioStreamEntry>;
}

export function normalizeStremioAddonUrl(rawUrl: string): string | undefined {
  const trimmed: string = rawUrl.trim();
  if (trimmed.length === 0 || !/^https:\/\//i.test(trimmed)) return undefined;
  const stripped: string = trimmed
    .replace(/\/manifest\.json$/i, '')
    .replace(/\/+$/, '');
  const clean: string = sanitizeBtTrackerUrl(stripped, '');
  if (clean.length === 0) return undefined;
  return clean.replace(/\/manifest\.json$/i, '').replace(/\/+$/, '');
}

export function buildStremioStreamUrl(
  baseUrl: string,
  mediaType: 'movie' | 'series',
  imdbId: string,
  season?: number,
  episode?: number
): string | undefined {
  const normalized: string | undefined = normalizeStremioAddonUrl(baseUrl);
  if (normalized === undefined) return undefined;
  const id: string = imdbId.trim().toLowerCase();
  if (!IMDB_ID_RE.test(id)) return undefined;
  if (mediaType === 'movie') {
    return normalized + '/stream/movie/' + id + '.json';
  }
  if (season === undefined || episode === undefined ||
    !Number.isSafeInteger(season) || season <= 0 ||
    !Number.isSafeInteger(episode) || episode <= 0) {
    return undefined;
  }
  return normalized + '/stream/series/' + id + '%3A' + String(season) + '%3A' + String(episode) + '.json';
}

function firstNonEmptyLine(raw: string | undefined): string {
  if (typeof raw !== 'string') return '';
  const lines: Array<string> = raw.split(/\r?\n/);
  for (const line of lines) {
    const trimmed: string = line.trim();
    if (trimmed.length > 0) return trimmed;
  }
  return '';
}

function parseSizeBytes(metaText: string): number | undefined {
  const match: RegExpExecArray | null = SIZE_RE.exec(metaText);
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

function parseSeeders(metaText: string): number | undefined {
  const match: RegExpExecArray | null = SEEDERS_RE.exec(metaText);
  if (match === null) return undefined;
  const value: number = Number(match[1].replace(/,/g, ''));
  return Number.isSafeInteger(value) && value >= 0 ? value : undefined;
}

function parseOriginSite(metaText: string): string {
  const match: RegExpExecArray | null = ORIGIN_RE.exec(metaText);
  if (match === null) return '';
  let origin: string = match[1].trim();
  origin = origin.replace(/\s*(?:[|/·•,]\s*)?\uD83C[\uDDE6-\uDDFF]\uD83C[\uDDE6-\uDDFF][\s\S]*$/, '').trim();
  return origin.replace(/[\s|/·•,\-]+$/, '').trim();
}

function detectResolution(title: string, hint: string): string | undefined {
  const parsedRes: string | undefined = parseAnitomy(title).resolution?.toLowerCase();
  if (parsedRes !== undefined) {
    return parsedRes === '4k' || parsedRes === 'uhd' ? '2160p' : parsedRes;
  }
  const combined: string = title + ' ' + hint;
  if (/(?:^|[^a-z0-9])(?:2160p|4k|uhd)(?:[^a-z0-9]|$)/i.test(combined)) return '2160p';
  if (/(?:^|[^a-z0-9])(?:1080p|1080i|fhd)(?:[^a-z0-9]|$)/i.test(combined)) return '1080p';
  if (/(?:^|[^a-z0-9])720p(?:[^a-z0-9]|$)/i.test(combined)) return '720p';
  if (/(?:^|[^a-z0-9])480p(?:[^a-z0-9]|$)/i.test(combined)) return '480p';
  return undefined;
}

function appendSafeTrackers(baseMagnet: string, sources: Array<string> | undefined): string {
  if (!Array.isArray(sources) || sources.length === 0) return baseMagnet;
  const seen: Set<string> = new Set<string>();
  let magnet: string = baseMagnet;
  for (const source of sources) {
    if (typeof source !== 'string' || !source.startsWith('tracker:')) continue;
    const rawTracker: string = source.slice('tracker:'.length).trim();
    const cleanTracker: string = sanitizeBtTrackerUrl(rawTracker, '');
    if (cleanTracker.length === 0 || seen.has(cleanTracker)) continue;
    seen.add(cleanTracker);
    magnet += '&tr=' + encodeURIComponent(cleanTracker);
  }
  return magnet;
}

export function parseStremioStreams(
  rawText: string,
  site: BtSiteId,
  sourceName?: string
): Array<BtResourceItem> {
  if (rawText.length === 0 || rawText.length > MAX_STREMIO_JSON_BYTES) {
    throw new Error('BT_STREMIO_INVALID_RESPONSE');
  }
  let parsed: StremioStreamsResponse | null;
  try {
    parsed = JSON.parse(rawText) as StremioStreamsResponse | null;
  } catch (_) {
    throw new Error('BT_STREMIO_INVALID_RESPONSE');
  }
  if (parsed === null || typeof parsed !== 'object' || !Array.isArray(parsed.streams)) {
    throw new Error('BT_STREMIO_INVALID_RESPONSE');
  }
  const items: Array<BtResourceItem> = [];
  const seen: Set<string> = new Set<string>();
  for (const entry of parsed.streams) {
    if (entry === null || entry === undefined || typeof entry !== 'object') continue;
    const rawHash: string = typeof entry.infoHash === 'string' ? entry.infoHash.trim() : '';
    let infoHash: string | undefined = HEX_HASH_RE.test(rawHash) ? rawHash.toLowerCase() : undefined;
    let baseMagnet: string | undefined = undefined;
    if (typeof entry.url === 'string' && entry.url.trim().toLowerCase().startsWith('magnet:')) {
      const candidateMagnet: string = entry.url.trim();
      const extractedHash: string | undefined = magnetHash(candidateMagnet);
      if (extractedHash !== undefined) {
        if (infoHash === undefined) infoHash = extractedHash;
        baseMagnet = candidateMagnet;
      }
    }
    // Only consume BT infoHash / btih magnet streams; skip HTTP/HLS url streams silently.
    if (infoHash === undefined || infoHash === ZERO_INFO_HASH || seen.has(infoHash)) continue;
    seen.add(infoHash);

    const filename: string = firstNonEmptyLine(entry.behaviorHints?.filename);
    const titleLine: string = firstNonEmptyLine(entry.title);
    const descLine: string = firstNonEmptyLine(entry.description);
    const nameLine: string = firstNonEmptyLine(entry.name);
    const displayTitle: string = filename || titleLine || descLine || nameLine;
    if (displayTitle.length === 0) continue;

    const metaParts: Array<string> = [];
    if (typeof entry.title === 'string' && entry.title.length > 0) metaParts.push(entry.title);
    if (typeof entry.description === 'string' && entry.description.length > 0) metaParts.push(entry.description);
    if (typeof entry.name === 'string' && entry.name.length > 0) metaParts.push(entry.name);
    const metaText: string = metaParts.join('\n');

    const seeders: number | undefined = parseSeeders(metaText);
    const sizeBytes: number | undefined = parseSizeBytes(metaText);
    const originSite: string = parseOriginSite(metaText);
    const fileIdx: number | undefined = typeof entry.fileIdx === 'number' &&
      Number.isSafeInteger(entry.fileIdx) && entry.fileIdx >= 0 ? entry.fileIdx : undefined;

    const resolvedSourceName: string | undefined = originSite.length > 0
      ? (sourceName !== undefined && sourceName.trim().length > 0 ? sourceName.trim() + ' · ' + originSite : originSite)
      : sourceName;

    const initialMagnet: string = baseMagnet ??
      ('magnet:?xt=urn:btih:' + infoHash + '&dn=' + encodeURIComponent(displayTitle));
    const magnetUrl: string = appendSafeTrackers(initialMagnet, entry.sources);

    const hintParts: Array<string> = [];
    if (typeof entry.name === 'string' && entry.name.trim().length > 0) hintParts.push(entry.name.trim());
    if (typeof entry.title === 'string' && entry.title.trim().length > 0) hintParts.push(entry.title.trim());
    if (typeof entry.description === 'string' && entry.description.trim().length > 0) hintParts.push(entry.description.trim());
    const hint: string = hintParts.join(' ');
    const qualityTags: BtQualityTags = parseBtQualityTags(displayTitle, hint, seeders);
    const parsedTitle = parseAnitomy(displayTitle);
    const episodeLabel: string | undefined = parsedTitle.episode === undefined
      ? undefined
      : (parsedTitle.episodeEnd === undefined ? String(parsedTitle.episode) : parsedTitle.episode + '–' + parsedTitle.episodeEnd);

    items.push({
      id: infoHash,
      site,
      sourceName: resolvedSourceName,
      infoHash,
      title: displayTitle,
      subgroup: qualityTags.releaseGroup ?? parsedTitle.releaseGroup,
      resolution: detectResolution(displayTitle, hint),
      episodeLabel,
      sizeBytes,
      seeders,
      magnetUrl,
      fileIdx,
      exactMatch: true,
      qualityTags
    });
  }
  return items;
}
