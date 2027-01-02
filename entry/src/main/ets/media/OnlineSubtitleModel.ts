import { parseAnitomy } from './AnitomyParser.ts';
import type { AnitomyElements } from './AnitomyParser.ts';
import { sanitizeBtTrackerUrl } from './TrackerListModel.ts';

export type OnlineSubtitleSource = 'xunlei' | 'opensubtitles';
export type OnlineSubtitleLangGroup = 'zh-hans' | 'zh-hant' | 'zh-bilingual' | 'en' | 'other';
export type OnlineSubtitleLangFilter = 'all' | 'zh' | 'en';
export type OnlineSubtitleFormat = 'ass' | 'ssa' | 'srt' | 'vtt';

export interface OnlineSubtitleItem {
  readonly id: string;
  readonly source: OnlineSubtitleSource;
  readonly sourceName: string;
  readonly title: string;
  readonly languageLabel: string;
  readonly langGroup: OnlineSubtitleLangGroup;
  readonly format: OnlineSubtitleFormat;
  readonly downloadUrl: string;
  readonly durationMs?: number;
  readonly releaseGroup?: string;
  readonly score: number;
}

export interface OnlineSubtitleSearchContext {
  readonly videoTitle?: string;
  readonly durationMs?: number;
  readonly imdbId?: string;
  readonly season?: number;
  readonly episode?: number;
  readonly preferredLanguages?: ReadonlyArray<string>;
  readonly releaseGroup?: string;
}

export const MAX_ONLINE_SUBTITLE_BYTES: number = 5 * 1024 * 1024;
export const MAX_ONLINE_SUBTITLE_JSON_BYTES: number = 4 * 1024 * 1024;

const XUNLEI_API_URL: string = 'https://api-shoulei-ssl.xunlei.com/oracle/subtitle';
const OPENSUBTITLES_V3_BASE: string = 'https://opensubtitles-v3.strem.io/subtitles';
const IMDB_ID_RE: RegExp = /^tt\d{5,12}$/i;
const SUPPORTED_EXT_RE: RegExp = /\.(ass|ssa|srt|vtt)$/i;
const ANY_EXT_RE: RegExp = /\.([a-z0-9]{2,5})$/i;
const VIDEO_EXT_RE: RegExp = /\.(mkv|mp4|avi|mov|wmv|flv|webm|ts|m2ts|mts|mpg|mpeg|m4v|rmvb|rm|iso)$/i;

interface DetectedLanguage {
  readonly group: OnlineSubtitleLangGroup;
  readonly label: string;
}

interface XunleiRawItem {
  readonly scid?: string;
  readonly cid?: string;
  readonly url?: string;
  readonly ext?: string;
  readonly name?: string;
  readonly sname?: string;
  readonly simple_name?: string;
  readonly duration?: number | string;
  readonly languages?: Array<string>;
}

interface XunleiRawResponse {
  readonly data?: Array<XunleiRawItem>;
}

interface OpenSubtitlesRawItem {
  readonly id?: string;
  readonly url?: string;
  readonly lang?: string;
  readonly subtitleFileName?: string;
  readonly movieReleaseName?: string;
  readonly name?: string;
  readonly title?: string;
  readonly releaseGroup?: string;
}

interface OpenSubtitlesRawResponse {
  readonly subtitles?: Array<OpenSubtitlesRawItem>;
}

function asTrimmedString(value: string | undefined): string {
  return typeof value === 'string' ? value.trim() : '';
}

function asPositiveNumber(value: number | string | undefined): number | undefined {
  const num: number = typeof value === 'number' ? value : (typeof value === 'string' ? Number(value.trim()) : NaN);
  return Number.isFinite(num) && num > 0 ? num : undefined;
}

function urlPathWithoutQuery(url: string): string {
  const stripped: string = url.split('?')[0].split('#')[0];
  try {
    return decodeURIComponent(stripped);
  } catch (_) {
    return stripped;
  }
}

function normalizeSupportedFormat(raw: string): OnlineSubtitleFormat | undefined {
  const cleaned: string = raw.trim().replace(/^\./, '').toLowerCase();
  if (cleaned === 'ass' || cleaned === 'ssa' || cleaned === 'srt' || cleaned === 'vtt') {
    return cleaned;
  }
  return undefined;
}

function extractFormatFromPath(pathOrName: string): OnlineSubtitleFormat | undefined {
  const match: RegExpExecArray | null = SUPPORTED_EXT_RE.exec(pathOrName.trim());
  if (match === null) return undefined;
  return normalizeSupportedFormat(match[1]);
}

function hasUnsupportedExtension(pathOrName: string): boolean {
  const match: RegExpExecArray | null = ANY_EXT_RE.exec(pathOrName.trim());
  if (match === null) return false;
  return normalizeSupportedFormat(match[1]) === undefined;
}

function detectLanguage(rawLang: string, title: string): DetectedLanguage {
  const combined: string = `${rawLang} ${title}`.toLowerCase();
  const rawLower: string = rawLang.trim().toLowerCase();
  const rawHasZh: boolean = /简体|簡體|简中|繁体|繁體|繁中|中文|中字|chinese|chs|cht|zhs|zht|zh[-_]hans|zh[-_]hant|zh[-_]cn|zh[-_]tw|zh[-_]hk|zho|chi|\bzh\b|\bsc\b|\btc\b|\bgb\b|\bbig5\b/.test(rawLower);
  const rawHasEn: boolean = /英文|英语|英語|english|eng|\ben\b/.test(rawLower);
  if (
    /双语|雙語|中英|英中|简英|繁英|簡英|中日|日中|bilingual|chs\s*[&+_/-]\s*eng|cht\s*[&+_/-]\s*eng|sc\s*[&+_/-]\s*jp|tc\s*[&+_/-]\s*jp/.test(combined) ||
    rawLower === 'ze' ||
    (rawHasZh && rawHasEn)
  ) {
    return { group: 'zh-bilingual', label: '中英双语' };
  }
  const hasHans: boolean = /简体|簡體|简中|chs|zhs|zh[-_]hans|zh[-_]cn|jpsc|scjp|\bsc\b|\bgb\b/.test(combined);
  const hasHant: boolean = /繁体|繁體|繁中|cht|zht|zh[-_]hant|zh[-_]tw|zh[-_]hk|jptc|tcjp|\btc\b|\bbig5\b/.test(combined);
  if (hasHans && hasHant) {
    return { group: 'zh-hans', label: '简繁中文' };
  }
  if (hasHans) {
    return { group: 'zh-hans', label: '简体中文' };
  }
  if (hasHant) {
    return { group: 'zh-hant', label: '繁体中文' };
  }
  if (/中文|中字|chinese|zho|chi|\bzh\b/.test(combined)) {
    return { group: 'zh-hans', label: '中文' };
  }
  if (/英文|英语|英語|english|eng|\ben\b/.test(combined)) {
    return { group: 'en', label: '英文' };
  }
  return { group: 'other', label: rawLang.trim().length > 0 ? rawLang.trim() : '其他' };
}

function mapOpenSubtitlesLanguage(rawLang: string, title: string): DetectedLanguage {
  const lower: string = rawLang.trim().toLowerCase();
  if (lower === 'ze') return { group: 'zh-bilingual', label: '中英双语' };
  if (lower === 'zht' || lower === 'zh-tw' || lower === 'zh-hk' || lower === 'zh-hant') {
    return { group: 'zh-hant', label: '繁体中文' };
  }
  if (lower === 'zho' || lower === 'chi' || lower === 'zhs' || lower === 'zh-cn' || lower === 'zh-hans') {
    if (/双语|雙語|中英|英中|bilingual/i.test(title)) {
      return { group: 'zh-bilingual', label: '中英双语' };
    }
    if (/繁体|繁體|繁中|\bcht\b|\bzh[-_]hant\b|\bzh[-_]tw\b|\bbig5\b/i.test(title)) {
      return { group: 'zh-hant', label: '繁体中文' };
    }
    return { group: 'zh-hans', label: '简体中文' };
  }
  if (lower === 'eng' || lower === 'en') {
    if (/中英|英中|双语|雙語|bilingual/i.test(title)) {
      return { group: 'zh-bilingual', label: '中英双语' };
    }
    return { group: 'en', label: '英文' };
  }
  return detectLanguage(rawLang, title);
}

function stableHashSuffix(text: string): string {
  let h1: number = 0x811c9dc5;
  for (let i: number = 0; i < text.length; i++) {
    h1 ^= text.charCodeAt(i);
    h1 = Math.imul(h1, 0x01000193);
  }
  return (h1 >>> 0).toString(16).padStart(8, '0');
}

function effectiveReleaseGroup(ctx?: OnlineSubtitleSearchContext): string {
  const explicit: string = ctx?.releaseGroup?.trim() ?? '';
  if (explicit.length > 0) return explicit.toLowerCase();
  const title: string = ctx?.videoTitle?.trim() ?? '';
  if (title.length === 0) return '';
  return (parseAnitomy(title).releaseGroup ?? '').trim().toLowerCase();
}

function scoreSubtitle(item: OnlineSubtitleItem, ctx?: OnlineSubtitleSearchContext): number {
  let score: number = 0;

  // 1. Preferred language match (highest priority).
  const preferred: ReadonlyArray<string> | undefined = ctx?.preferredLanguages;
  if (preferred !== undefined && preferred.length > 0) {
    const weights: ReadonlyArray<number> = [60, 35, 15];
    let slotIdx: number = 0;
    for (let i: number = 0; i < preferred.length && slotIdx < weights.length; i++) {
      const pref: string = preferred[i].trim().toLowerCase();
      if (pref === 'off') break;
      if (pref.length === 0 || pref === 'default') continue;
      const w: number = weights[slotIdx];
      slotIdx += 1;
      if (pref === 'zh-hans') {
        if (item.langGroup === 'zh-hans') score += w;
        else if (item.langGroup === 'zh-bilingual') score += Math.round(w * 0.8);
      } else if (pref === 'zh-hant') {
        if (item.langGroup === 'zh-hant') score += w;
        else if (item.langGroup === 'zh-bilingual') score += Math.round(w * 0.8);
      } else if (pref === 'zh') {
        if (item.langGroup === 'zh-hans' || item.langGroup === 'zh-hant' || item.langGroup === 'zh-bilingual') {
          score += w;
        }
      } else if (pref === 'en') {
        if (item.langGroup === 'en') score += w;
        else if (item.langGroup === 'zh-bilingual') score += Math.round(w * 0.7);
      }
    }
  }

  // 2. Duration match against active video.
  const targetMs: number | undefined = ctx?.durationMs;
  const itemMs: number | undefined = item.durationMs;
  if (targetMs !== undefined && targetMs > 0 && itemMs !== undefined && itemMs > 0) {
    const diff: number = Math.abs(targetMs - itemMs);
    const ratio: number = diff / targetMs;
    if (diff <= 15000) score += 45;
    else if (diff <= 60000) score += 20;
    else if (ratio > 0.3) score -= 80;
    else if (ratio > 0.15) score -= 25;
  }

  // 3. Release group match.
  const targetGroup: string = effectiveReleaseGroup(ctx);
  if (targetGroup.length > 0) {
    const itemGroup: string = (item.releaseGroup ?? '').trim().toLowerCase();
    const titleLower: string = item.title.toLowerCase();
    if (itemGroup.length > 0 && itemGroup === targetGroup) {
      score += 25;
    } else if (titleLower.includes(targetGroup)) {
      score += 18;
    }
  }

  // 4. Default Chinese priority.
  if (item.langGroup === 'zh-bilingual') score += 18;
  else if (item.langGroup === 'zh-hans') score += 16;
  else if (item.langGroup === 'zh-hant') score += 12;
  else if (item.langGroup === 'en') score += 4;

  // 5. Format preference (styled ASS/SSA > SRT > VTT).
  if (item.format === 'ass') score += 10;
  else if (item.format === 'ssa') score += 8;
  else if (item.format === 'srt') score += 2;
  else score += 1;

  return score;
}

function withScore(item: OnlineSubtitleItem, score: number): OnlineSubtitleItem {
  return {
    id: item.id,
    source: item.source,
    sourceName: item.sourceName,
    title: item.title,
    languageLabel: item.languageLabel,
    langGroup: item.langGroup,
    format: item.format,
    downloadUrl: item.downloadUrl,
    durationMs: item.durationMs,
    releaseGroup: item.releaseGroup,
    score
  };
}

export function buildXunleiSubtitleUrl(query: string): string | undefined {
  const cleaned: string = query.trim();
  if (cleaned.length === 0) return undefined;
  return `${XUNLEI_API_URL}?name=${encodeURIComponent(cleaned)}`;
}

export function buildOpenSubtitlesV3Url(imdbId: string, season?: number, episode?: number): string | undefined {
  const cleaned: string = imdbId.trim();
  if (!IMDB_ID_RE.test(cleaned)) return undefined;
  const normalizedId: string = cleaned.toLowerCase();
  if (
    season !== undefined &&
    episode !== undefined &&
    Number.isInteger(season) &&
    season > 0 &&
    Number.isInteger(episode) &&
    episode > 0
  ) {
    return `${OPENSUBTITLES_V3_BASE}/series/${normalizedId}%3A${season}%3A${episode}.json`;
  }
  return `${OPENSUBTITLES_V3_BASE}/movie/${normalizedId}.json`;
}

export function parseXunleiSubtitles(rawText: string, ctx?: OnlineSubtitleSearchContext): Array<OnlineSubtitleItem> {
  let parsed: XunleiRawResponse | null = null;
  try {
    parsed = JSON.parse(rawText) as XunleiRawResponse | null;
  } catch (_) {
    return [];
  }
  if (parsed === null || !Array.isArray(parsed.data)) return [];
  const results: Array<OnlineSubtitleItem> = [];
  for (let i: number = 0; i < parsed.data.length; i++) {
    const entry: XunleiRawItem | undefined = parsed.data[i];
    if (entry === undefined || entry === null || typeof entry !== 'object') continue;
    const downloadUrl: string = sanitizeBtTrackerUrl(asTrimmedString(entry.url), '');
    if (downloadUrl.length === 0) continue;
    const urlPath: string = urlPathWithoutQuery(downloadUrl);
    let format: OnlineSubtitleFormat | undefined = extractFormatFromPath(urlPath);
    if (format === undefined) {
      if (hasUnsupportedExtension(urlPath)) continue;
      format = normalizeSupportedFormat(asTrimmedString(entry.ext));
    }
    if (format === undefined) continue;

    const title: string = asTrimmedString(entry.simple_name) || asTrimmedString(entry.sname) ||
      asTrimmedString(entry.name) || urlPath.slice(urlPath.lastIndexOf('/') + 1) || '迅雷字幕';
    const langs: Array<string> = [];
    if (Array.isArray(entry.languages)) {
      for (let j: number = 0; j < entry.languages.length; j++) {
        const l: string = asTrimmedString(entry.languages[j]);
        if (l.length > 0) langs.push(l);
      }
    }
    const langInfo: DetectedLanguage = detectLanguage(langs.join(' '), title);
    const durationMs: number | undefined = asPositiveNumber(entry.duration);
    const releaseGroup: string | undefined = parseAnitomy(title).releaseGroup;
    const rawId: string = asTrimmedString(entry.scid) || asTrimmedString(entry.cid) || stableHashSuffix(downloadUrl);
    const item: OnlineSubtitleItem = {
      id: `xunlei:${rawId}`,
      source: 'xunlei',
      sourceName: '迅雷字幕',
      title,
      languageLabel: langInfo.label,
      langGroup: langInfo.group,
      format,
      downloadUrl,
      durationMs,
      releaseGroup,
      score: 0
    };
    results.push(withScore(item, scoreSubtitle(item, ctx)));
  }
  return results;
}

export function parseOpenSubtitlesV3(rawText: string, ctx?: OnlineSubtitleSearchContext): Array<OnlineSubtitleItem> {
  let parsed: OpenSubtitlesRawResponse | null = null;
  try {
    parsed = JSON.parse(rawText) as OpenSubtitlesRawResponse | null;
  } catch (_) {
    return [];
  }
  if (parsed === null || !Array.isArray(parsed.subtitles)) return [];
  const results: Array<OnlineSubtitleItem> = [];
  for (let i: number = 0; i < parsed.subtitles.length; i++) {
    const entry: OpenSubtitlesRawItem | undefined = parsed.subtitles[i];
    if (entry === undefined || entry === null || typeof entry !== 'object') continue;
    const downloadUrl: string = sanitizeBtTrackerUrl(asTrimmedString(entry.url), '');
    if (downloadUrl.length === 0) continue;
    const urlPath: string = urlPathWithoutQuery(downloadUrl);
    const fileName: string = asTrimmedString(entry.subtitleFileName);
    const releaseName: string = asTrimmedString(entry.movieReleaseName);
    const rawLang: string = asTrimmedString(entry.lang);
    const langInfo: DetectedLanguage = mapOpenSubtitlesLanguage(rawLang, `${fileName} ${releaseName}`);
    const title: string = fileName || releaseName || asTrimmedString(entry.name) || asTrimmedString(entry.title) ||
      `OpenSubtitles (${langInfo.label})`;

    let format: OnlineSubtitleFormat | undefined = extractFormatFromPath(fileName) ??
      extractFormatFromPath(urlPath) ??
      extractFormatFromPath(releaseName);
    if (format === undefined) {
      if (hasUnsupportedExtension(fileName) || hasUnsupportedExtension(urlPath)) continue;
      format = 'srt';
    }

    const explicitGroup: string = asTrimmedString(entry.releaseGroup);
    const releaseGroup: string | undefined = explicitGroup.length > 0
      ? explicitGroup
      : (parseAnitomy(fileName || releaseName || title).releaseGroup);
    const rawId: string = asTrimmedString(entry.id) || stableHashSuffix(downloadUrl);
    const item: OnlineSubtitleItem = {
      id: `opensubtitles:${rawId}`,
      source: 'opensubtitles',
      sourceName: 'OpenSubtitles',
      title,
      languageLabel: langInfo.label,
      langGroup: langInfo.group,
      format,
      downloadUrl,
      releaseGroup,
      score: 0
    };
    results.push(withScore(item, scoreSubtitle(item, ctx)));
  }
  return results;
}

export function rankOnlineSubtitles(
  items: ReadonlyArray<OnlineSubtitleItem>,
  ctx?: OnlineSubtitleSearchContext
): Array<OnlineSubtitleItem> {
  const bestByUrl: Map<string, OnlineSubtitleItem> = new Map<string, OnlineSubtitleItem>();
  for (let i: number = 0; i < items.length; i++) {
    const raw: OnlineSubtitleItem = items[i];
    const scored: OnlineSubtitleItem = withScore(raw, scoreSubtitle(raw, ctx));
    const existing: OnlineSubtitleItem | undefined = bestByUrl.get(scored.downloadUrl);
    if (existing === undefined || scored.score > existing.score) {
      bestByUrl.set(scored.downloadUrl, scored);
    }
  }
  const ranked: Array<OnlineSubtitleItem> = Array.from(bestByUrl.values());
  ranked.sort((a: OnlineSubtitleItem, b: OnlineSubtitleItem): number => {
    if (b.score !== a.score) return b.score - a.score;
    return a.id.localeCompare(b.id);
  });
  return ranked;
}

export function filterOnlineSubtitlesByLang(
  items: ReadonlyArray<OnlineSubtitleItem>,
  filter: OnlineSubtitleLangFilter
): Array<OnlineSubtitleItem> {
  if (filter === 'all') return items.slice();
  if (filter === 'zh') {
    return items.filter((item: OnlineSubtitleItem): boolean =>
      item.langGroup === 'zh-hans' || item.langGroup === 'zh-hant' || item.langGroup === 'zh-bilingual'
    );
  }
  return items.filter((item: OnlineSubtitleItem): boolean =>
    item.langGroup === 'en' || item.langGroup === 'zh-bilingual'
  );
}

function padTwo(n: number): string {
  return n < 10 ? `0${n}` : `${n}`;
}

function normalizeQuerySpaces(value: string): string {
  return value.replace(/\s+/g, ' ').trim();
}

function appendUniqueSuggestion(target: Array<string>, seen: Set<string>, candidate: string): void {
  if (target.length >= 3) return;
  const cleaned: string = normalizeQuerySpaces(candidate);
  if (cleaned.length === 0) return;
  const key: string = cleaned.toLowerCase();
  if (seen.has(key)) return;
  seen.add(key);
  target.push(cleaned);
}

function appendEpisodeTagIfNeeded(base: string, season?: number, episode?: number): string {
  const cleaned: string = normalizeQuerySpaces(base);
  if (cleaned.length === 0) return '';
  const hasEpisodeTag: boolean = /\bs\d{1,2}\s*e\d{1,3}\b|\be\d{1,3}\b/i.test(cleaned);
  if (!hasEpisodeTag && episode !== undefined && Number.isInteger(episode) && episode > 0) {
    if (season !== undefined && Number.isInteger(season) && season > 0) {
      return `${cleaned} S${padTwo(season)}E${padTwo(episode)}`;
    }
    return `${cleaned} E${padTwo(episode)}`;
  }
  return cleaned;
}

function stripEpisodeAndYear(query: string): string {
  const withoutEpisode: string = query
    .replace(/(?:^|\s)s\d{1,2}\s*e\d{1,3}(?=\s|$)/gi, ' ')
    .replace(/(?:^|\s)e\d{1,3}(?=\s|$)/gi, ' ');
  const withoutYear: string = withoutEpisode.replace(/(?:^|\s)[\(\[]?(?:19|20)\d{2}[\)\]]?(?=\s|$)/g, ' ');
  return normalizeQuerySpaces(withoutYear).replace(/[-–—_]+$/g, '').trim();
}

export function buildDefaultOnlineSubtitleQuery(
  fileTitle: string,
  displayTitle?: string,
  hintTitle?: string
): string {
  const cleanedFile: string = fileTitle.trim();
  const parsedFile: AnitomyElements = parseAnitomy(cleanedFile);
  const cleanedHint: string = (hintTitle ?? '').trim();
  const cleanedDisplay: string = (displayTitle ?? '').trim();
  const parsedDisplay: AnitomyElements = cleanedDisplay.length > 0
    ? parseAnitomy(cleanedDisplay)
    : { title: '', isSpecial: false, isCreditBonus: false };

  let base: string = '';
  if (cleanedHint.length > 0) {
    base = cleanedHint.replace(VIDEO_EXT_RE, '').trim();
  } else if (parsedFile.title.trim().length > 0) {
    base = parsedFile.title.trim();
  } else if (parsedDisplay.title.trim().length > 0) {
    base = parsedDisplay.title.trim();
  } else if (cleanedDisplay.length > 0) {
    base = cleanedDisplay.replace(VIDEO_EXT_RE, '').trim();
  } else {
    base = cleanedFile.replace(VIDEO_EXT_RE, '').trim();
  }

  base = normalizeQuerySpaces(base);
  if (base.length === 0) return '';

  const season: number | undefined = parsedFile.season ?? parsedDisplay.season;
  const episode: number | undefined = parsedFile.episode ?? parsedDisplay.episode;
  return appendEpisodeTagIfNeeded(base, season, episode);
}

export function buildOnlineSubtitleQuerySuggestions(
  fileTitle: string,
  displayTitle?: string,
  hintTitle?: string
): Array<string> {
  const suggestions: Array<string> = [];
  const seen: Set<string> = new Set<string>();

  const defaultQuery: string = buildDefaultOnlineSubtitleQuery(fileTitle, displayTitle, hintTitle);
  appendUniqueSuggestion(suggestions, seen, defaultQuery);

  const cleanedFile: string = fileTitle.trim();
  const parsedFile: AnitomyElements = parseAnitomy(cleanedFile);
  const cleanedDisplay: string = (displayTitle ?? '').trim();
  const parsedDisplay: AnitomyElements = cleanedDisplay.length > 0
    ? parseAnitomy(cleanedDisplay)
    : { title: '', isSpecial: false, isCreditBonus: false };
  const cleanedHint: string = (hintTitle ?? '').trim();

  const season: number | undefined = parsedFile.season ?? parsedDisplay.season;
  const episode: number | undefined = parsedFile.episode ?? parsedDisplay.episode;

  const altBases: Array<string> = [
    parsedDisplay.title,
    cleanedDisplay.replace(VIDEO_EXT_RE, ''),
    parsedFile.title,
    cleanedHint.replace(VIDEO_EXT_RE, '')
  ];
  for (let i: number = 0; i < altBases.length && suggestions.length < 2; i++) {
    const base: string = normalizeQuerySpaces(altBases[i]);
    if (base.length === 0) continue;
    const withEp: string = appendEpisodeTagIfNeeded(base, season, episode);
    if (withEp.length > 0 && !seen.has(withEp.toLowerCase())) {
      appendUniqueSuggestion(suggestions, seen, withEp);
    } else if (!seen.has(base.toLowerCase())) {
      appendUniqueSuggestion(suggestions, seen, base);
    }
  }

  for (let i: number = 0; i < suggestions.length && suggestions.length < 3; i++) {
    const core: string = stripEpisodeAndYear(suggestions[i]);
    if (core.length > 0 && core.toLowerCase() !== suggestions[i].toLowerCase()) {
      appendUniqueSuggestion(suggestions, seen, core);
    }
  }

  if (suggestions.length < 3) {
    for (let i: number = 0; i < altBases.length && suggestions.length < 3; i++) {
      const base: string = normalizeQuerySpaces(altBases[i]);
      if (base.length === 0) continue;
      appendUniqueSuggestion(suggestions, seen, base);
    }
  }

  return suggestions;
}

export function isOnlineSubtitleDurationClose(
  itemDurationMs: number | undefined,
  videoDurationMs: number | undefined
): boolean {
  if (itemDurationMs === undefined || videoDurationMs === undefined) return false;
  if (!Number.isFinite(itemDurationMs) || !Number.isFinite(videoDurationMs)) return false;
  if (itemDurationMs <= 0 || videoDurationMs <= 0) return false;
  return Math.abs(itemDurationMs - videoDurationMs) <= 60000;
}

export function looksLikeHtmlErrorPage(text: string): boolean {
  const head: string = text.replace(/^\uFEFF/, '').trimStart().slice(0, 512).toLowerCase();
  return head.startsWith('<!doctype html') ||
    head.startsWith('<html') ||
    /^<!--[\s\S]*?-->\s*(?:<!doctype html|<html)/.test(head);
}

export function subtitleLangCodeForOnline(group: OnlineSubtitleLangGroup): string {
  switch (group) {
    case 'zh-hans': return 'chs';
    case 'zh-hant': return 'cht';
    case 'zh-bilingual': return 'chi';
    case 'en': return 'eng';
    default: return 'und';
  }
}
