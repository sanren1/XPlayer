export type VodSourceKind = 'stremio-http' | 'web-selector' | 'maccms';

export interface VodSubtitleTrack {
  readonly url: string;
  readonly label: string;
  readonly language?: string;
}

export interface VodStreamCandidate {
  readonly id: string;
  readonly sourceId: string;
  readonly sourceName: string;
  readonly sourceKind: VodSourceKind;
  readonly routeLabel: string;
  readonly title: string;
  readonly streamUrl?: string;
  readonly pageUrl?: string;
  readonly headers?: Record<string, string>;
  readonly subtitles?: ReadonlyArray<VodSubtitleTrack>;
  readonly resolution?: string;
  readonly episodeNumber?: number;
  readonly seasonNumber?: number;
  readonly format?: 'hls' | 'mp4' | 'other';
  readonly useLegacyParser?: boolean;
}

export interface VodEpisodeEntry {
  readonly index: number;
  readonly episodeNumber?: number;
  readonly label: string;
  readonly pageUrl?: string;
  readonly streams: ReadonlyArray<VodStreamCandidate>;
}

export interface VodWorkCandidate {
  readonly sourceId: string;
  readonly sourceName: string;
  readonly detailUrl: string;
  readonly title: string;
  readonly matchScore: number;
}

export interface VodPlayRoute {
  readonly id: string;
  readonly sourceId: string;
  readonly sourceName: string;
  readonly sourceKind: VodSourceKind;
  readonly routeName: string;
  readonly workTitle: string;
  readonly workDetailUrl?: string;
  readonly episodes: ReadonlyArray<VodEpisodeEntry>;
}

export interface VodProgressMeta {
  readonly workKey: string;
  readonly sourceId: string;
  readonly sourceName: string;
  readonly sourceKind: VodSourceKind;
  readonly title: string;
  readonly episodeLabel: string;
  readonly seasonNumber?: number;
  readonly episodeNumber?: number;
  readonly imdbId?: string;
  readonly mediaCategory: 'anime' | 'tv' | 'movie' | 'other';
  readonly thumbPath?: string;
  readonly posterUrl?: string;
  readonly tmdbPosterPath?: string;
}

const CONTROL_CHAR_RE: RegExp = /[\u0000-\u001F\u007F]/;
const HEADER_NEWLINE_RE: RegExp = /[\r\n\0]/;
const WHITESPACE_RE: RegExp = /\s/;
const ALLOWED_HEADER_CANONICAL: Record<string, string> = {
  'referer': 'Referer',
  'user-agent': 'User-Agent',
  'origin': 'Origin'
};

const IGNORED_SNIFF_EXTENSIONS: ReadonlyArray<string> = [
  '.ts', '.m4s', '.key', '.js', '.mjs', '.css',
  '.png', '.jpg', '.jpeg', '.webp', '.gif', '.svg', '.ico',
  '.woff', '.woff2', '.ttf', '.otf',
  '.html', '.htm', '.php', '.xml', '.json', '.txt', '.vtt', '.srt', '.ass'
];

export function sanitizeVodHeaders(raw?: Record<string, string>): Record<string, string> | undefined {
  if (raw === undefined || raw === null || typeof raw !== 'object') return undefined;
  const cleaned: Record<string, string> = {};
  let count: number = 0;
  const keys: Array<string> = Object.keys(raw);
  for (let i: number = 0; i < keys.length; i++) {
    const rawKey: string = keys[i];
    if (HEADER_NEWLINE_RE.test(rawKey)) continue;
    const canonical: string | undefined = ALLOWED_HEADER_CANONICAL[rawKey.trim().toLowerCase()];
    if (canonical === undefined) continue;
    const rawVal: string = raw[rawKey];
    if (typeof rawVal !== 'string' || HEADER_NEWLINE_RE.test(rawVal)) continue;
    const trimmedVal: string = rawVal.trim();
    if (trimmedVal.length === 0 || trimmedVal.length > 2048) continue;
    cleaned[canonical] = trimmedVal;
    count += 1;
  }
  return count > 0 ? cleaned : undefined;
}

function extractHost(rawUrl: string): string | undefined {
  const trimmed: string = rawUrl.trim();
  const schemeIdx: number = trimmed.indexOf('://');
  if (schemeIdx <= 0) return undefined;
  let rest: string = trimmed.slice(schemeIdx + 3);
  const slashIdx: number = rest.search(/[/?#]/);
  if (slashIdx >= 0) rest = rest.slice(0, slashIdx);
  const atIdx: number = rest.lastIndexOf('@');
  if (atIdx >= 0) rest = rest.slice(atIdx + 1);
  if (rest.length === 0) return undefined;
  if (rest.startsWith('[')) {
    const closeIdx: number = rest.indexOf(']');
    if (closeIdx <= 1) return undefined;
    return rest.slice(1, closeIdx).toLowerCase();
  }
  const colonIdx: number = rest.indexOf(':');
  const host: string = (colonIdx >= 0 ? rest.slice(0, colonIdx) : rest).toLowerCase();
  return host.length > 0 ? host : undefined;
}

function parseIpv4IntPart(part: string): number | undefined {
  if (/^0[xX][0-9a-fA-F]+$/.test(part)) {
    const val: number = parseInt(part.slice(2), 16);
    return Number.isSafeInteger(val) && val >= 0 ? val : undefined;
  }
  if (/^0[0-7]+$/.test(part)) {
    const val: number = parseInt(part, 8);
    return Number.isSafeInteger(val) && val >= 0 ? val : undefined;
  }
  if (/^(?:0|[1-9][0-9]*)$/.test(part)) {
    const val: number = parseInt(part, 10);
    return Number.isSafeInteger(val) && val >= 0 ? val : undefined;
  }
  return undefined;
}

function parseIpv4Octets(host: string): Array<number> | undefined {
  const parts: Array<string> = host.split('.');
  if (parts.length < 1 || parts.length > 4) return undefined;
  const nums: Array<number> = [];
  for (let i: number = 0; i < parts.length; i++) {
    const n: number | undefined = parseIpv4IntPart(parts[i]);
    if (n === undefined) return undefined;
    nums.push(n);
  }
  const lastIdx: number = nums.length - 1;
  for (let i: number = 0; i < lastIdx; i++) {
    if (nums[i] > 255) return undefined;
  }
  if (nums.length === 1) {
    if (nums[0] > 0xffffffff) return undefined;
    const v: number = nums[0];
    return [(v >>> 24) & 0xff, (v >>> 16) & 0xff, (v >>> 8) & 0xff, v & 0xff];
  }
  if (nums.length === 2) {
    if (nums[1] > 0xffffff) return undefined;
    const v: number = nums[1];
    return [nums[0], (v >>> 16) & 0xff, (v >>> 8) & 0xff, v & 0xff];
  }
  if (nums.length === 3) {
    if (nums[2] > 0xffff) return undefined;
    const v: number = nums[2];
    return [nums[0], nums[1], (v >>> 8) & 0xff, v & 0xff];
  }
  if (nums[3] > 255) return undefined;
  return nums;
}

function isPrivateIpv4Octets(octets: ReadonlyArray<number>): boolean {
  const a: number = octets[0];
  const b: number = octets[1];
  if (a === 127 || a === 10 || a === 0) return true;
  if (a === 192 && b === 168) return true;
  if (a === 172 && b >= 16 && b <= 31) return true;
  if (a === 169 && b === 254) return true;
  if (a === 100 && b >= 64 && b <= 127) return true;
  return false;
}

function isPrivateIpv4(host: string): boolean {
  const octets: Array<number> | undefined = parseIpv4Octets(host);
  return octets !== undefined && isPrivateIpv4Octets(octets);
}

function expandIpv6Words(rawHost: string): Array<number> | undefined {
  if (!rawHost.includes(':')) return undefined;
  const host: string = rawHost.toLowerCase();
  const doubleColonParts: Array<string> = host.split('::');
  if (doubleColonParts.length > 2) return undefined;

  const parseSide = (side: string, allowIpv4Tail: boolean): Array<number> | undefined => {
    if (side.length === 0) return [];
    const tokens: Array<string> = side.split(':');
    const out: Array<number> = [];
    for (let i: number = 0; i < tokens.length; i++) {
      const tok: string = tokens[i];
      if (allowIpv4Tail && i === tokens.length - 1 && tok.includes('.')) {
        const octets: Array<number> | undefined = parseIpv4Octets(tok);
        if (octets === undefined) return undefined;
        out.push((octets[0] << 8) | octets[1]);
        out.push((octets[2] << 8) | octets[3]);
        continue;
      }
      if (!/^[0-9a-f]{1,4}$/.test(tok)) return undefined;
      out.push(parseInt(tok, 16));
    }
    return out;
  };

  if (doubleColonParts.length === 1) {
    const words: Array<number> | undefined = parseSide(doubleColonParts[0], true);
    return words !== undefined && words.length === 8 ? words : undefined;
  }

  const left: Array<number> | undefined = parseSide(doubleColonParts[0], false);
  const right: Array<number> | undefined = parseSide(doubleColonParts[1], true);
  if (left === undefined || right === undefined) return undefined;
  const missing: number = 8 - left.length - right.length;
  if (missing < 1) return undefined;
  const zeros: Array<number> = [];
  for (let i: number = 0; i < missing; i++) zeros.push(0);
  return left.concat(zeros, right);
}

export function isPrivateOrLoopbackHost(rawUrl: string): boolean {
  const host: string | undefined = extractHost(rawUrl);
  if (host === undefined) return false;
  const normalized: string = host.replace(/\.+$/, '');
  if (normalized.length === 0) return true;
  if (normalized === 'localhost' || normalized.endsWith('.localhost')) return true;
  if (isPrivateIpv4(normalized)) return true;
  const words: Array<number> | undefined = expandIpv6Words(normalized);
  if (words !== undefined) {
    let allZero: boolean = true;
    for (let i: number = 0; i < 8; i++) {
      if (words[i] !== 0) {
        allZero = false;
        break;
      }
    }
    if (allZero) return true;
    if (words[0] === 0 && words[1] === 0 && words[2] === 0 && words[3] === 0 &&
      words[4] === 0 && words[5] === 0 && words[6] === 0 && words[7] === 1) {
      return true;
    }
    if (words[0] === 0 && words[1] === 0 && words[2] === 0 && words[3] === 0 &&
      words[4] === 0 && words[5] === 0xffff) {
      const mappedOctets: Array<number> = [
        (words[6] >>> 8) & 0xff,
        words[6] & 0xff,
        (words[7] >>> 8) & 0xff,
        words[7] & 0xff
      ];
      return isPrivateIpv4Octets(mappedOctets);
    }
    if ((words[0] & 0xfe00) === 0xfc00) return true;
    if ((words[0] & 0xffc0) === 0xfe80) return true;
  }
  return false;
}

export function sanitizeVodStreamUrl(
  rawUrl: string,
  allowHttp: boolean = false,
  allowPrivateHost: boolean = false
): string | undefined {
  if (typeof rawUrl !== 'string') return undefined;
  const trimmed: string = rawUrl.trim();
  if (trimmed.length === 0 || CONTROL_CHAR_RE.test(trimmed) || WHITESPACE_RE.test(trimmed)) return undefined;
  const lower: string = trimmed.toLowerCase();
  const isHttps: boolean = lower.startsWith('https://');
  const isHttp: boolean = lower.startsWith('http://');
  if (!isHttps && !(allowHttp && isHttp)) return undefined;
  const host: string | undefined = extractHost(trimmed);
  if (host === undefined) return undefined;
  if (!allowPrivateHost && isPrivateOrLoopbackHost(trimmed)) return undefined;
  return trimmed;
}

export interface OnlineEpisodeSourceOption {
  readonly sourceId: string;
  readonly sourceName: string;
  readonly sourceKind: VodSourceKind;
  readonly workTitle: string;
  readonly candidates: ReadonlyArray<VodStreamCandidate>;
}

export interface OnlineEpisodeCardModel {
  readonly key: string;
  readonly episodeNumber?: number;
  readonly label: string;
  readonly title: string;
  readonly sources: ReadonlyArray<OnlineEpisodeSourceOption>;
}

export interface OnlineMetaEpisodeRef {
  readonly episodeNumber: number;
  readonly title: string;
}

const WRAPPED_MEDIA_PARAM_RE: RegExp = /(?:^|&)(?:url|v|src|play|vid)=https?(?:%253a%252f%252f|%3a%2f%2f|:\/\/)/;
const WRAPPED_MEDIA_PARAM_NAMES: Set<string> = new Set<string>(['url', 'v', 'src', 'play', 'vid']);
const NON_MEDIA_SNIFF_PATH_RE: RegExp =
  /\/(?:api|config|init|meta|info|status|health|auth|token|login|settings|static|assets)(?:\/|$)/;
const SPECIAL_STREAM_PATH_RE: RegExp =
  /\/(?:hls|manifest)\/(?:[a-z0-9_-]*\d[a-z0-9_-]*|master|index|playlist|stream|video|live|main)(?:\/|$)/;

export function classifySniffedMediaUrl(rawUrl: string): 'hls' | 'mp4' | 'other' | undefined {
  if (typeof rawUrl !== 'string') return undefined;
  const trimmed: string = rawUrl.trim();
  if (trimmed.length === 0 || CONTROL_CHAR_RE.test(trimmed)) return undefined;
  const lower: string = trimmed.toLowerCase();
  if (!lower.startsWith('https://') && !lower.startsWith('http://')) return undefined;
  const withoutHash: string = lower.split('#')[0];
  const queryIdx: number = withoutHash.indexOf('?');
  const pathPart: string = queryIdx >= 0 ? withoutHash.slice(0, queryIdx) : withoutHash;
  const queryPart: string = queryIdx >= 0 ? withoutHash.slice(queryIdx + 1) : '';
  if (queryPart.length > 0 && WRAPPED_MEDIA_PARAM_RE.test(queryPart)) return undefined;
  for (let i: number = 0; i < IGNORED_SNIFF_EXTENSIONS.length; i++) {
    if (pathPart.endsWith(IGNORED_SNIFF_EXTENSIONS[i])) return undefined;
  }
  if (pathPart.endsWith('.m3u8')) return 'hls';
  if (pathPart.endsWith('.mp4') || pathPart.endsWith('.m4v')) return 'mp4';
  if (pathPart.endsWith('.mkv') || pathPart.endsWith('.flv') || pathPart.endsWith('.webm')) return 'other';
  if (/(?:^|&)(?:type|format|ext)=m3u8(?:&|$)/.test(queryPart) || /\.m3u8(?:$|[?&/])/.test(queryPart)) return 'hls';
  if (/(?:^|&)(?:type|format|ext)=mp4(?:&|$)/.test(queryPart) || /\.mp4(?:$|[?&/])/.test(queryPart)) return 'mp4';
  if (/(?:^|&)mime=video\//.test(queryPart)) return 'other';
  const afterSchemeIdx: number = pathPart.indexOf('://');
  const firstSlash: number = afterSchemeIdx >= 0 ? pathPart.indexOf('/', afterSchemeIdx + 3) : -1;
  const onlyPath: string = firstSlash >= 0 ? pathPart.slice(firstSlash) : '';
  if (onlyPath.length > 0 && !NON_MEDIA_SNIFF_PATH_RE.test(onlyPath) && SPECIAL_STREAM_PATH_RE.test(onlyPath)) {
    return 'other';
  }
  return undefined;
}

export function extractWrappedMediaUrl(rawUrl: string): string | undefined {
  if (typeof rawUrl !== 'string') return undefined;
  const trimmed: string = rawUrl.trim();
  if (trimmed.length === 0 || CONTROL_CHAR_RE.test(trimmed)) return undefined;
  const lower: string = trimmed.toLowerCase();
  if (!lower.startsWith('https://') && !lower.startsWith('http://')) return undefined;
  const withoutHash: string = trimmed.split('#')[0];
  const queryIdx: number = withoutHash.indexOf('?');
  if (queryIdx < 0) return undefined;
  const queryPart: string = withoutHash.slice(queryIdx + 1);
  if (queryPart.length === 0) return undefined;
  const pairs: Array<string> = queryPart.split('&');
  for (let i: number = 0; i < pairs.length; i++) {
    const pair: string = pairs[i];
    const eqIdx: number = pair.indexOf('=');
    if (eqIdx <= 0) continue;
    const key: string = pair.slice(0, eqIdx).trim().toLowerCase();
    if (!WRAPPED_MEDIA_PARAM_NAMES.has(key)) continue;
    const rawVal: string = pair.slice(eqIdx + 1);
    if (rawVal.length === 0) continue;
    let decoded: string = rawVal;
    for (let pass: number = 0; pass < 2; pass++) {
      if (!decoded.includes('%')) break;
      try {
        const next: string = decodeURIComponent(decoded);
        if (next === decoded) break;
        decoded = next;
      } catch (_) {
        break;
      }
    }
    const candidate: string = decoded.trim();
    if (candidate.length === 0 || CONTROL_CHAR_RE.test(candidate)) continue;
    if (candidate.toLowerCase().startsWith('blob:')) continue;
    const format: 'hls' | 'mp4' | 'other' | undefined = classifySniffedMediaUrl(candidate);
    if (format !== undefined) {
      return candidate;
    }
  }
  return undefined;
}

interface MutableSourceAccumulator {
  readonly sourceId: string;
  readonly sourceName: string;
  readonly sourceKind: VodSourceKind;
  readonly workTitle: string;
  readonly candidates: Array<VodStreamCandidate>;
  readonly seenKeys: Set<string>;
}

interface MutableEpisodeBucket {
  readonly key: string;
  readonly episodeNumber?: number;
  readonly label: string;
  readonly sourcesOrder: Array<string>;
  readonly sourcesById: Map<string, MutableSourceAccumulator>;
}

function appendUniqueCandidates(
  acc: MutableSourceAccumulator,
  streams: ReadonlyArray<VodStreamCandidate>
): void {
  for (let i: number = 0; i < streams.length; i++) {
    const cand: VodStreamCandidate = streams[i];
    const dedupKey: string = (cand.pageUrl !== undefined && cand.pageUrl.trim().length > 0)
      ? cand.pageUrl.trim()
      : (cand.streamUrl !== undefined ? cand.streamUrl.trim() : '');
    const key: string = dedupKey.length > 0 ? dedupKey : `id:${cand.id}`;
    if (acc.seenKeys.has(key)) continue;
    acc.seenKeys.add(key);
    acc.candidates.push(cand);
  }
}

function addRouteToBucket(
  bucket: MutableEpisodeBucket,
  route: VodPlayRoute,
  streams: ReadonlyArray<VodStreamCandidate>
): void {
  if (streams.length === 0) return;
  let acc: MutableSourceAccumulator | undefined = bucket.sourcesById.get(route.sourceId);
  if (acc === undefined) {
    acc = {
      sourceId: route.sourceId,
      sourceName: route.sourceName,
      sourceKind: route.sourceKind,
      workTitle: route.workTitle,
      candidates: [],
      seenKeys: new Set<string>()
    };
    bucket.sourcesById.set(route.sourceId, acc);
    bucket.sourcesOrder.push(route.sourceId);
  }
  appendUniqueCandidates(acc, streams);
}

function finalizeBucketSources(
  bucket: MutableEpisodeBucket | undefined,
  stremioOption?: OnlineEpisodeSourceOption,
  includeStremio: boolean = false
): Array<OnlineEpisodeSourceOption> {
  const out: Array<OnlineEpisodeSourceOption> = [];
  if (bucket !== undefined) {
    for (let i: number = 0; i < bucket.sourcesOrder.length; i++) {
      const acc: MutableSourceAccumulator | undefined = bucket.sourcesById.get(bucket.sourcesOrder[i]);
      if (acc !== undefined && acc.candidates.length > 0) {
        out.push({
          sourceId: acc.sourceId,
          sourceName: acc.sourceName,
          sourceKind: acc.sourceKind,
          workTitle: acc.workTitle,
          candidates: acc.candidates.slice()
        });
      }
    }
  }
  if (includeStremio && stremioOption !== undefined) {
    const exists: boolean = out.some(
      (opt: OnlineEpisodeSourceOption): boolean => opt.sourceId === stremioOption.sourceId
    );
    if (!exists) {
      out.push(stremioOption);
    }
  }
  return out;
}

export function buildOnlineEpisodeCards(
  metaEpisodes: ReadonlyArray<OnlineMetaEpisodeRef>,
  routes: ReadonlyArray<VodPlayRoute>,
  stremioOption?: OnlineEpisodeSourceOption
): Array<OnlineEpisodeCardModel> {
  const numericBuckets: Map<number, MutableEpisodeBucket> = new Map<number, MutableEpisodeBucket>();
  const extraBuckets: Array<MutableEpisodeBucket> = [];
  const extraByLabel: Map<string, MutableEpisodeBucket> = new Map<string, MutableEpisodeBucket>();

  for (let i: number = 0; i < routes.length; i++) {
    const route: VodPlayRoute = routes[i];
    for (let j: number = 0; j < route.episodes.length; j++) {
      const ep: VodEpisodeEntry = route.episodes[j];
      const epNum: number | undefined = ep.episodeNumber;
      if (epNum !== undefined && Number.isInteger(epNum) && epNum > 0) {
        let bucket: MutableEpisodeBucket | undefined = numericBuckets.get(epNum);
        if (bucket === undefined) {
          bucket = {
            key: `ep:${epNum}`,
            episodeNumber: epNum,
            label: ep.label.trim().length > 0 ? ep.label.trim() : `第 ${epNum} 集`,
            sourcesOrder: [],
            sourcesById: new Map<string, MutableSourceAccumulator>()
          };
          numericBuckets.set(epNum, bucket);
        }
        addRouteToBucket(bucket, route, ep.streams);
      } else {
        const cleanLabel: string = ep.label.trim().length > 0 ? ep.label.trim() : `分集 ${j + 1}`;
        const labelKey: string = cleanLabel.toLowerCase();
        let bucket: MutableEpisodeBucket | undefined = extraByLabel.get(labelKey);
        if (bucket === undefined) {
          bucket = {
            key: `extra:${labelKey}`,
            episodeNumber: undefined,
            label: cleanLabel,
            sourcesOrder: [],
            sourcesById: new Map<string, MutableSourceAccumulator>()
          };
          extraByLabel.set(labelKey, bucket);
          extraBuckets.push(bucket);
        }
        addRouteToBucket(bucket, route, ep.streams);
      }
    }
  }

  const cards: Array<OnlineEpisodeCardModel> = [];
  const usedNumbers: Set<number> = new Set<number>();

  if (metaEpisodes.length > 0) {
    for (let i: number = 0; i < metaEpisodes.length; i++) {
      const meta: OnlineMetaEpisodeRef = metaEpisodes[i];
      const epNum: number = meta.episodeNumber;
      const isPositiveInt: boolean = Number.isInteger(epNum) && epNum > 0;
      if (isPositiveInt) {
        if (usedNumbers.has(epNum)) continue;
        usedNumbers.add(epNum);
      }
      const bucket: MutableEpisodeBucket | undefined = isPositiveInt ? numericBuckets.get(epNum) : undefined;
      cards.push({
        key: isPositiveInt ? `ep:${epNum}` : `meta:${i}`,
        episodeNumber: isPositiveInt ? epNum : undefined,
        label: isPositiveInt ? `第 ${epNum} 集` : (meta.title.trim().length > 0 ? meta.title.trim() : `第 ${i + 1} 集`),
        title: meta.title.trim(),
        sources: finalizeBucketSources(bucket, stremioOption, isPositiveInt)
      });
    }
  }

  const remainingNumbers: Array<number> = Array.from(numericBuckets.keys())
    .filter((num: number): boolean => !usedNumbers.has(num))
    .sort((a: number, b: number): number => a - b);

  for (let i: number = 0; i < remainingNumbers.length; i++) {
    const num: number = remainingNumbers[i];
    const bucket: MutableEpisodeBucket = numericBuckets.get(num) as MutableEpisodeBucket;
    cards.push({
      key: bucket.key,
      episodeNumber: num,
      label: bucket.label,
      title: '',
      sources: finalizeBucketSources(bucket, stremioOption, true)
    });
  }

  for (let i: number = 0; i < extraBuckets.length; i++) {
    const bucket: MutableEpisodeBucket = extraBuckets[i];
    cards.push({
      key: bucket.key,
      episodeNumber: undefined,
      label: bucket.label,
      title: '',
      sources: finalizeBucketSources(bucket, undefined, false)
    });
  }

  return cards;
}

export function groupOnlineMovieSources(
  routes: ReadonlyArray<VodPlayRoute>
): Array<OnlineEpisodeSourceOption> {
  const order: Array<string> = [];
  const bySource: Map<string, MutableSourceAccumulator> = new Map<string, MutableSourceAccumulator>();

  for (let i: number = 0; i < routes.length; i++) {
    const route: VodPlayRoute = routes[i];
    let acc: MutableSourceAccumulator | undefined = bySource.get(route.sourceId);
    if (acc === undefined) {
      acc = {
        sourceId: route.sourceId,
        sourceName: route.sourceName,
        sourceKind: route.sourceKind,
        workTitle: route.workTitle,
        candidates: [],
        seenKeys: new Set<string>()
      };
      bySource.set(route.sourceId, acc);
      order.push(route.sourceId);
    }
    for (let j: number = 0; j < route.episodes.length; j++) {
      appendUniqueCandidates(acc, route.episodes[j].streams);
    }
  }

  const out: Array<OnlineEpisodeSourceOption> = [];
  for (let i: number = 0; i < order.length; i++) {
    const acc: MutableSourceAccumulator | undefined = bySource.get(order[i]);
    if (acc !== undefined && acc.candidates.length > 0) {
      out.push({
        sourceId: acc.sourceId,
        sourceName: acc.sourceName,
        sourceKind: acc.sourceKind,
        workTitle: acc.workTitle,
        candidates: acc.candidates.slice()
      });
    }
  }
  return out;
}
