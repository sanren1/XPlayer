/**
 * Pure TypeScript MacCMS (苹果CMS V10) VOD protocol & multi-format subscription parser.
 * Zero external or HarmonyOS dependencies; safe for ArkTS and Node.js verification scripts.
 */

import type { BtSourceCategory, BtSourceRule } from './BtSubscriptionModel.ts';
import type { VodEpisodeEntry, VodPlayRoute, VodStreamCandidate } from './VodModel.ts';
import { classifySniffedMediaUrl, sanitizeVodHeaders } from './VodModel.ts';

export interface MacCmsParsedSubscription {
  readonly name?: string;
  readonly rules: Array<BtSourceRule>;
  readonly notice?: string;
  readonly skippedLives: number;
  readonly skippedSites: number;
}

export interface ParsedMacCmsWork {
  readonly vodId: string;
  readonly title: string;
  readonly pic?: string;
  readonly remarks?: string;
  readonly version?: string;
  readonly year?: string;
  readonly typeName?: string;
  readonly playFrom: string;
  readonly playNote: string;
  readonly playUrl: string;
  readonly detailUrl: string;
}

const CONTROL_CHAR_RE: RegExp = /[\u0000-\u001F\u007F]/;
const WHITESPACE_RE: RegExp = /\s/;
const HTTP_URL_RE: RegExp = /^https?:\/\/[^/?#]+/i;
const MACCMS_PATH_HINT_RE: RegExp = /provide\/vod|inc\/apijson/i;
const MACCMS_XML_URL_RE: RegExp = /(?:\/at\/xml(?:\/|$|\?)|[?&]at=xml(?:&|$)|\.xml(?:$|\?))/i;
const MACCMS_NSFW_RE: RegExp = /nsfw|成人|伦理|福利|里番|里站|18\+|av片|色情|情色|午夜/i;
const DEFAULT_MACCMS_CATEGORIES: Array<BtSourceCategory> = ['anime', 'tv', 'movie'];

function readStringField(rec: Record<string, Object>, keys: ReadonlyArray<string>): string {
  for (let i: number = 0; i < keys.length; i++) {
    const val: Object | undefined = rec[keys[i]];
    if (typeof val === 'string') {
      const trimmed: string = val.trim();
      if (trimmed.length > 0) return trimmed;
    } else if (typeof val === 'number' && Number.isFinite(val)) {
      return String(val);
    }
  }
  return '';
}

function readNumberField(rec: Record<string, Object>, key: string): number | undefined {
  const val: Object | undefined = rec[key];
  if (typeof val === 'number' && Number.isFinite(val)) return val;
  if (typeof val === 'string' && /^-?\d+$/.test(val.trim())) {
    return parseInt(val.trim(), 10);
  }
  return undefined;
}

export function isMacCmsXmlUrl(rawUrl: string): boolean {
  if (typeof rawUrl !== 'string') return false;
  const trimmed: string = rawUrl.trim();
  if (trimmed.length === 0) return false;
  return MACCMS_XML_URL_RE.test(trimmed);
}

export function normalizeMacCmsApiUrl(rawUrl: string): string | undefined {
  if (typeof rawUrl !== 'string') return undefined;
  const trimmed: string = rawUrl.trim();
  if (trimmed.length === 0 || CONTROL_CHAR_RE.test(trimmed) || WHITESPACE_RE.test(trimmed)) {
    return undefined;
  }
  if (!HTTP_URL_RE.test(trimmed)) return undefined;

  const withoutHash: string = trimmed.split('#')[0];
  const queryIdx: number = withoutHash.indexOf('?');
  const basePart: string = queryIdx >= 0 ? withoutHash.slice(0, queryIdx) : withoutHash;

  const schemeIdx: number = basePart.indexOf('://');
  if (schemeIdx <= 0) return undefined;
  const scheme: string = basePart.slice(0, schemeIdx).toLowerCase();
  if (scheme !== 'http' && scheme !== 'https') return undefined;

  const rest: string = basePart.slice(schemeIdx + 3);
  const slashIdx: number = rest.indexOf('/');
  const authority: string = slashIdx >= 0 ? rest.slice(0, slashIdx) : rest;
  if (authority.length === 0 || authority.includes('@')) return undefined;
  const rawPath: string = slashIdx >= 0 ? rest.slice(slashIdx) : '';

  let cleanedPath: string = rawPath
    .replace(/\/from\/[^/?#]+(?=\/|$)/gi, '')
    .replace(/\/at\/json(?=\/|$)/gi, '')
    .replace(/\/{2,}/g, '/')
    .replace(/\/+$/, '');

  if (cleanedPath === '/') cleanedPath = '';
  return `${scheme}://${authority}${cleanedPath}`;
}

export function macCmsCanonicalKey(normalizedApi: string): string {
  const trimmed: string = normalizedApi.trim();
  const schemeIdx: number = trimmed.indexOf('://');
  const rest: string = schemeIdx >= 0 ? trimmed.slice(schemeIdx + 3) : trimmed;
  const slashIdx: number = rest.indexOf('/');
  let authority: string = (slashIdx >= 0 ? rest.slice(0, slashIdx) : rest).toLowerCase();
  if (authority.startsWith('www.')) {
    authority = authority.slice(4);
  }
  const pathPart: string = slashIdx >= 0 ? rest.slice(slashIdx).toLowerCase().replace(/\/+$/, '') : '';
  return authority + pathPart;
}

function extractHostLabel(normalizedApi: string): string {
  const match: RegExpExecArray | null = /^https?:\/\/([^/?#:]+)/i.exec(normalizedApi);
  return match !== null && match[1].length > 0 ? match[1] : '苹果CMS';
}

export function buildMacCmsListUrl(apiUrl: string, page?: number): string | undefined {
  const normalized: string | undefined = normalizeMacCmsApiUrl(apiUrl);
  if (normalized === undefined) return undefined;
  if (page !== undefined && Number.isSafeInteger(page) && page > 1) {
    return `${normalized}?ac=list&pg=${page}`;
  }
  return `${normalized}?ac=list`;
}

export function buildMacCmsSearchUrl(apiUrl: string, keyword: string, page?: number): string | undefined {
  const normalized: string | undefined = normalizeMacCmsApiUrl(apiUrl);
  if (normalized === undefined) return undefined;
  const trimmedKeyword: string = keyword.trim();
  if (trimmedKeyword.length === 0) return undefined;
  const encoded: string = encodeURIComponent(trimmedKeyword);
  if (page !== undefined && Number.isSafeInteger(page) && page > 1) {
    return `${normalized}?ac=videolist&wd=${encoded}&pg=${page}`;
  }
  return `${normalized}?ac=videolist&wd=${encoded}`;
}

export function buildMacCmsDetailUrl(
  apiUrl: string,
  vodId: string,
  mode: 'videolist' | 'detail' = 'videolist'
): string | undefined {
  const normalized: string | undefined = normalizeMacCmsApiUrl(apiUrl);
  if (normalized === undefined) return undefined;
  const trimmedId: string = vodId.trim();
  if (trimmedId.length === 0) return undefined;
  const encoded: string = encodeURIComponent(trimmedId);
  return `${normalized}?ac=${mode}&ids=${encoded}`;
}

function buildMacCmsRule(
  subscriptionId: string,
  rawName: string,
  normalizedApi: string,
  explicitNsfw?: boolean
): BtSourceRule {
  const key: string = macCmsCanonicalKey(normalizedApi);
  const name: string = rawName.trim().length > 0 ? rawName.trim() : extractHostLabel(normalizedApi);
  const nsfw: boolean = explicitNsfw === true || MACCMS_NSFW_RE.test(name + ' ' + normalizedApi);
  return {
    id: `${subscriptionId}:maccms:${key}`,
    subscriptionId,
    name,
    description: '苹果CMS 在线源',
    factoryId: 'maccms',
    searchUrl: normalizedApi,
    latestUrl: normalizedApi,
    tier: 0,
    nsfw,
    supported: true,
    enabled: !nsfw,
    categories: DEFAULT_MACCMS_CATEGORIES.slice()
  };
}

function buildSkipNotice(skippedLives: number, skippedSites: number): string | undefined {
  const parts: Array<string> = [];
  if (skippedLives > 0) parts.push(`${skippedLives} 个直播源`);
  if (skippedSites > 0) parts.push(`${skippedSites} 个不兼容站点`);
  if (parts.length === 0) return undefined;
  return `已忽略 ${parts.join('、')}`;
}

export function parseMacCmsSubscriptionJson(
  parsed: Object,
  subscriptionId: string,
  fallbackName?: string
): MacCmsParsedSubscription {
  if (parsed === null || parsed === undefined || typeof parsed !== 'object' || Array.isArray(parsed)) {
    return { name: fallbackName, rules: [], skippedLives: 0, skippedSites: 0 };
  }
  const rec: Record<string, Object> = parsed as Record<string, Object>;
  const rawName: string = readStringField(rec, ['name', 'title']);
  const name: string | undefined = rawName.length > 0 ? rawName : fallbackName;

  const rules: Array<BtSourceRule> = [];
  const seenKeys: Set<string> = new Set<string>();
  let skippedLives: number = 0;
  let skippedSites: number = 0;

  const appendCandidate = (rawApi: string, siteName: string, explicitNsfw?: boolean): boolean => {
    if (rawApi.length === 0 || isMacCmsXmlUrl(rawApi)) {
      skippedSites += 1;
      return false;
    }
    const normalized: string | undefined = normalizeMacCmsApiUrl(rawApi);
    if (normalized === undefined) {
      skippedSites += 1;
      return false;
    }
    const key: string = macCmsCanonicalKey(normalized);
    if (seenKeys.has(key)) return false;
    seenKeys.add(key);
    rules.push(buildMacCmsRule(subscriptionId, siteName, normalized, explicitNsfw));
    return true;
  };

  // Format 1: TVBox tvbox.json (sites[] + optional lives[])
  const rawSites: Object | undefined = rec['sites'];
  if (Array.isArray(rawSites)) {
    const rawLives: Object | undefined = rec['lives'];
    if (Array.isArray(rawLives)) {
      skippedLives = rawLives.length;
    }
    const sites: Array<Object> = rawSites as Array<Object>;
    for (let i: number = 0; i < sites.length; i++) {
      const entry: Object = sites[i];
      if (entry === null || entry === undefined || typeof entry !== 'object' || Array.isArray(entry)) {
        skippedSites += 1;
        continue;
      }
      const site: Record<string, Object> = entry as Record<string, Object>;
      const siteType: number | undefined = readNumberField(site, 'type');
      const searchable: number | undefined = readNumberField(site, 'searchable');
      const rawApi: string = readStringField(site, ['api', 'url']);
      const siteName: string = readStringField(site, ['name', 'key']);

      if (siteType === 3 || siteType === 4 || siteType === 2 || siteType === 0) {
        skippedSites += 1;
        continue;
      }
      if (searchable === 0) {
        skippedSites += 1;
        continue;
      }
      const isMacCms: boolean = siteType === 1 || MACCMS_PATH_HINT_RE.test(rawApi);
      if (!isMacCms) {
        skippedSites += 1;
        continue;
      }
      const explicitNsfw: boolean = site['adult'] === true || site['nsfw'] === true;
      appendCandidate(rawApi, siteName, explicitNsfw);
    }
    return {
      name: name ?? '苹果CMS 订阅',
      rules,
      notice: buildSkipNotice(skippedLives, skippedSites),
      skippedLives,
      skippedSites
    };
  }

  // Format 2: LibreTV libretv_apis.json (apis[] or apis map)
  const rawApis: Object | undefined = rec['apis'];
  if (rawApis !== undefined && rawApis !== null && typeof rawApis === 'object') {
    const entries: Array<Record<string, Object>> = [];
    if (Array.isArray(rawApis)) {
      const arr: Array<Object> = rawApis as Array<Object>;
      for (let i: number = 0; i < arr.length; i++) {
        const item: Object = arr[i];
        if (item !== null && item !== undefined && typeof item === 'object' && !Array.isArray(item)) {
          entries.push(item as Record<string, Object>);
        }
      }
    } else {
      const mapObj: Record<string, Object> = rawApis as Record<string, Object>;
      const keys: Array<string> = Object.keys(mapObj);
      for (let i: number = 0; i < keys.length; i++) {
        const item: Object = mapObj[keys[i]];
        if (item !== null && item !== undefined && typeof item === 'object' && !Array.isArray(item)) {
          const itemRec: Record<string, Object> = item as Record<string, Object>;
          if (readStringField(itemRec, ['name', 'key']).length === 0) {
            const copy: Record<string, Object> = {};
            const itemKeys: Array<string> = Object.keys(itemRec);
            for (let j: number = 0; j < itemKeys.length; j++) {
              copy[itemKeys[j]] = itemRec[itemKeys[j]];
            }
            copy['name'] = keys[i];
            entries.push(copy);
          } else {
            entries.push(itemRec);
          }
        }
      }
    }
    if (entries.length > 0) {
      for (let i: number = 0; i < entries.length; i++) {
        const item: Record<string, Object> = entries[i];
        const rawApi: string = readStringField(item, ['api', 'url']);
        const siteName: string = readStringField(item, ['name', 'key']);
        const explicitNsfw: boolean = item['adult'] === true || item['nsfw'] === true;
        appendCandidate(rawApi, siteName, explicitNsfw);
      }
      return {
        name: name ?? 'LibreTV 订阅',
        rules,
        notice: buildSkipNotice(skippedLives, skippedSites),
        skippedLives,
        skippedSites
      };
    }
  }

  // Format 3: checked_sources.json (results[] with status === 'ok')
  const rawResults: Object | undefined = rec['results'];
  if (Array.isArray(rawResults)) {
    const rawLiveResults: Object | undefined = rec['liveResults'];
    if (Array.isArray(rawLiveResults)) {
      skippedLives = rawLiveResults.length;
    }
    const list: Array<Object> = rawResults as Array<Object>;
    for (let i: number = 0; i < list.length; i++) {
      const entry: Object = list[i];
      if (entry === null || entry === undefined || typeof entry !== 'object' || Array.isArray(entry)) {
        skippedSites += 1;
        continue;
      }
      const item: Record<string, Object> = entry as Record<string, Object>;
      const status: string = readStringField(item, ['status']).toLowerCase();
      if (status !== 'ok') {
        skippedSites += 1;
        continue;
      }
      const rawApi: string = readStringField(item, ['api', 'url']);
      const siteName: string = readStringField(item, ['name', 'key']);
      const explicitNsfw: boolean = item['adult'] === true || item['nsfw'] === true;
      appendCandidate(rawApi, siteName, explicitNsfw);
    }
    return {
      name: name ?? '苹果CMS 订阅',
      rules,
      notice: buildSkipNotice(skippedLives, skippedSites),
      skippedLives,
      skippedSites
    };
  }

  return { name, rules: [], skippedLives: 0, skippedSites: 0 };
}

function parseMacCmsWorkList(rawText: string, apiUrl: string): Array<ParsedMacCmsWork> {
  if (typeof rawText !== 'string' || rawText.trim().length === 0) return [];
  let parsed: Object | null = null;
  try {
    parsed = JSON.parse(rawText) as Object | null;
  } catch (_) {
    return [];
  }
  if (parsed === null || parsed === undefined || typeof parsed !== 'object' || Array.isArray(parsed)) {
    return [];
  }
  const rec: Record<string, Object> = parsed as Record<string, Object>;
  const rawList: Object | undefined = rec['list'];
  if (!Array.isArray(rawList)) return [];

  const list: Array<Object> = rawList as Array<Object>;
  const works: Array<ParsedMacCmsWork> = [];
  const seenIds: Set<string> = new Set<string>();

  for (let i: number = 0; i < list.length; i++) {
    const entry: Object = list[i];
    if (entry === null || entry === undefined || typeof entry !== 'object' || Array.isArray(entry)) {
      continue;
    }
    const item: Record<string, Object> = entry as Record<string, Object>;
    const vodId: string = readStringField(item, ['vod_id', 'id']);
    const title: string = readStringField(item, ['vod_name', 'name', 'title']);
    if (vodId.length === 0 || title.length === 0) continue;
    if (seenIds.has(vodId)) continue;
    seenIds.add(vodId);

    const pic: string = readStringField(item, ['vod_pic', 'pic']);
    const remarks: string = readStringField(item, ['vod_remarks', 'remarks']);
    const version: string = readStringField(item, ['vod_version', 'version']);
    const year: string = readStringField(item, ['vod_year', 'year']);
    const typeName: string = readStringField(item, ['type_name']);
    const playFrom: string = readStringField(item, ['vod_play_from']);
    const rawNote: string = readStringField(item, ['vod_play_note']);
    const playNote: string = rawNote.length > 0 ? rawNote : '$$$';
    const playUrl: string = readStringField(item, ['vod_play_url']);
    const detailUrl: string = buildMacCmsDetailUrl(apiUrl, vodId, 'videolist') ?? apiUrl;

    works.push({
      vodId,
      title,
      pic: pic.length > 0 ? pic : undefined,
      remarks: remarks.length > 0 ? remarks : undefined,
      version: version.length > 0 ? version : undefined,
      year: year.length > 0 ? year : undefined,
      typeName: typeName.length > 0 ? typeName : undefined,
      playFrom,
      playNote,
      playUrl,
      detailUrl
    });
  }
  return works;
}

export function parseMacCmsSearchResponse(rawText: string, apiUrl: string): Array<ParsedMacCmsWork> {
  return parseMacCmsWorkList(rawText, apiUrl);
}

export function parseMacCmsDetailResponse(rawText: string, apiUrl: string): Array<ParsedMacCmsWork> {
  return parseMacCmsWorkList(rawText, apiUrl);
}

const QUALITY_4K_RE: RegExp = /(?:^|[^a-z0-9])4k(?:[^a-z0-9]|$)|(?:^|[^0-9])2160p(?:[^a-z0-9]|$)/i;
const QUALITY_1080P_RE: RegExp = /(?:^|[^0-9])1080[pi](?:[^a-z0-9]|$)/i;
const QUALITY_720P_RE: RegExp = /(?:^|[^0-9])720p(?:[^a-z0-9]|$)/i;
const QUALITY_BLURAY_RE: RegExp = /蓝光|(?:^|[^a-z0-9])(?:bd|bluray|blu-ray)(?:[^a-z0-9]|$)/i;
const QUALITY_HD_RE: RegExp = /超清|高清|\bHD\b/i;
const QUALITY_CAM_RE: RegExp = /抢先|枪版|\b(?:TC|TS)\b/i;

function matchQualityToken(text: string): string | undefined {
  if (QUALITY_4K_RE.test(text)) return '4K';
  if (QUALITY_1080P_RE.test(text)) return '1080p';
  if (QUALITY_720P_RE.test(text)) return '720p';
  if (QUALITY_BLURAY_RE.test(text)) return '蓝光';
  if (QUALITY_HD_RE.test(text)) return 'HD';
  if (QUALITY_CAM_RE.test(text)) return '抢先版';
  return undefined;
}

export function extractMacCmsQualityTag(
  version?: string,
  remarks?: string,
  episodeLabel?: string,
  routeName?: string
): string | undefined {
  const inputs: ReadonlyArray<string | undefined> = [episodeLabel, version, remarks, routeName];
  for (let i: number = 0; i < inputs.length; i++) {
    const raw: string | undefined = inputs[i];
    if (raw === undefined) continue;
    const trimmed: string = raw.trim();
    if (trimmed.length === 0) continue;
    const matched: string | undefined = matchQualityToken(trimmed);
    if (matched !== undefined) return matched;
  }
  return undefined;
}

function inferMacCmsEpisodeNumber(label: string, fallbackIndex: number): number {
  const cleaned: string = label
    .replace(/(?:19|20)\d{2}\s*版/g, ' ')
    .replace(/\b(?:4k|8k|2160p|1080p|1080i|720p|480p|360p|10bit|8bit|h\.?265|h\.?264|x265|x264|hevc|avc|av1|vp9|aac|flac|ac3)\b/gi, ' ');
  const cnMatch: RegExpExecArray | null = /第\s*(\d{1,4})\s*[集话話回期]/.exec(cleaned);
  if (cnMatch !== null) return parseInt(cnMatch[1], 10);
  const epMatch: RegExpExecArray | null = /\b(?:EP?|E)\s*0*(\d{1,4})\b/i.exec(cleaned);
  if (epMatch !== null) return parseInt(epMatch[1], 10);
  const numMatch: RegExpExecArray | null = /(\d{1,4})/.exec(cleaned);
  if (numMatch !== null) return parseInt(numMatch[1], 10);
  return fallbackIndex;
}

interface ParsedEpisodePair {
  readonly label: string;
  readonly targetUrl: string;
}

function parseMacCmsEpisodeSegment(segment: string, fallbackIndex: number): ParsedEpisodePair | undefined {
  const trimmed: string = segment.trim();
  if (trimmed.length === 0) return undefined;

  let label: string = '';
  let rawUrl: string = '';

  const dollarIdx: number = trimmed.indexOf('$');
  if (dollarIdx < 0) {
    rawUrl = trimmed;
    label = `第${fallbackIndex}集`;
  } else {
    const parts: Array<string> = trimmed.split('$');
    if (parts.length === 2) {
      label = parts[0].trim();
      rawUrl = parts[1].trim();
    } else {
      let urlIdx: number = -1;
      for (let i: number = 1; i < parts.length; i++) {
        const candidate: string = parts[i].trim();
        if (HTTP_URL_RE.test(candidate)) {
          urlIdx = i;
          break;
        }
      }
      if (urlIdx < 0) {
        label = parts[0].trim();
        rawUrl = parts[1].trim();
      } else {
        label = parts[0].trim();
        rawUrl = parts[urlIdx].trim();
      }
    }
  }

  if (rawUrl.length === 0 || CONTROL_CHAR_RE.test(rawUrl) || WHITESPACE_RE.test(rawUrl)) {
    return undefined;
  }
  if (!HTTP_URL_RE.test(rawUrl)) return undefined;
  const finalLabel: string = label.length > 0 ? label : `第${fallbackIndex}集`;
  return { label: finalLabel, targetUrl: rawUrl };
}

interface BuiltMacCmsRoute {
  readonly route: VodPlayRoute;
  readonly hasDirectStream: boolean;
  readonly originalIndex: number;
}

export function parseMacCmsPlayRoutes(
  work: ParsedMacCmsWork,
  ruleId: string,
  ruleName: string,
  apiUrl: string,
  baseHeaders?: Record<string, string>
): Array<VodPlayRoute> {
  if (work.playUrl.trim().length === 0) return [];
  const rawNote: string = work.playNote.trim();
  const delimiter: string = rawNote.length > 0 && work.playUrl.includes(rawNote) ? rawNote : '$$$';
  const fromParts: Array<string> = work.playFrom.trim().length > 0
    ? work.playFrom.split(delimiter)
    : [];
  const urlParts: Array<string> = work.playUrl.split(delimiter);
  const safeHeaders: Record<string, string> | undefined = sanitizeVodHeaders(baseHeaders);
  const detailUrl: string = work.detailUrl.length > 0
    ? work.detailUrl
    : (buildMacCmsDetailUrl(apiUrl, work.vodId, 'videolist') ?? apiUrl);

  const built: Array<BuiltMacCmsRoute> = [];

  for (let r: number = 0; r < urlParts.length; r++) {
    const rawRouteUrls: string = urlParts[r].trim();
    if (rawRouteUrls.length === 0) continue;
    const rawRouteName: string = r < fromParts.length ? fromParts[r].trim() : '';
    const routeName: string = rawRouteName.length > 0 ? rawRouteName : `线路 ${r + 1}`;
    const segments: Array<string> = rawRouteUrls.split('#');
    const episodes: Array<VodEpisodeEntry> = [];
    const seenUrls: Set<string> = new Set<string>();
    let directCount: number = 0;

    for (let s: number = 0; s < segments.length; s++) {
      const parsedEp: ParsedEpisodePair | undefined = parseMacCmsEpisodeSegment(segments[s], episodes.length + 1);
      if (parsedEp === undefined) continue;
      const dedupeKey: string = parsedEp.targetUrl.toLowerCase();
      if (seenUrls.has(dedupeKey)) continue;
      seenUrls.add(dedupeKey);

      const epIdx: number = episodes.length;
      const epNum: number = inferMacCmsEpisodeNumber(parsedEp.label, epIdx + 1);
      const format: 'hls' | 'mp4' | 'other' | undefined = classifySniffedMediaUrl(parsedEp.targetUrl);
      const isDirect: boolean = format !== undefined;
      if (isDirect) directCount += 1;

      const qualityTag: string | undefined = extractMacCmsQualityTag(
        work.version,
        work.remarks,
        parsedEp.label,
        routeName
      );

      const candidate: VodStreamCandidate = {
        id: `${ruleId}:maccms:${work.vodId}:r${r}:e${epIdx}`,
        sourceId: ruleId,
        sourceName: ruleName,
        sourceKind: 'maccms',
        routeLabel: `${ruleName} · ${routeName}`,
        title: parsedEp.label,
        streamUrl: isDirect ? parsedEp.targetUrl : undefined,
        pageUrl: isDirect ? undefined : parsedEp.targetUrl,
        headers: safeHeaders,
        resolution: qualityTag,
        episodeNumber: epNum,
        format
      };

      episodes.push({
        index: epIdx,
        episodeNumber: epNum,
        label: parsedEp.label,
        pageUrl: isDirect ? undefined : parsedEp.targetUrl,
        streams: [candidate]
      });
    }

    if (episodes.length === 0) continue;
    built.push({
      route: {
        id: `${ruleId}:maccms:${work.vodId}:route:${r}`,
        sourceId: ruleId,
        sourceName: ruleName,
        sourceKind: 'maccms',
        routeName,
        workTitle: work.title,
        workDetailUrl: detailUrl,
        episodes
      },
      hasDirectStream: directCount > 0,
      originalIndex: r
    });
  }

  built.sort((a: BuiltMacCmsRoute, b: BuiltMacCmsRoute): number => {
    if (a.hasDirectStream !== b.hasDirectStream) {
      return a.hasDirectStream ? -1 : 1;
    }
    return a.originalIndex - b.originalIndex;
  });

  const result: Array<VodPlayRoute> = [];
  for (let i: number = 0; i < built.length; i++) {
    result.push(built[i].route);
  }
  return result;
}
