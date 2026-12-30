/**
 * Pure TypeScript declarative web-selector (Kazumi-compatible) rule model and HTML extractors.
 * Zero external dependencies; safe for ArkTS and Node.js verification scripts.
 */

import type { HtmlNode } from './HtmlXPathCore.ts';
import {
  normalizeUrlEncoding,
  parseHtmlDocument,
  queryXPathNodes,
  queryXPathString,
  resolveRelativeHttpUrl
} from './HtmlXPathCore.ts';
import { sanitizeVodHeaders } from './VodModel.ts';

export interface WebSelectorRuleConfig {
  readonly baseUrl: string;
  readonly searchUrl: string;
  readonly searchList: string;
  readonly searchName: string;
  readonly searchResult: string;
  readonly chapterRoads: string;
  readonly chapterResult: string;
  readonly userAgent?: string;
  readonly referer?: string;
  readonly usePost?: boolean;
  readonly useLegacyParser?: boolean;
  readonly useWebview?: boolean;
  readonly version?: string;
}

export interface NormalizedKazumiRule extends WebSelectorRuleConfig {
  readonly name: string;
  readonly api?: string;
  readonly type?: string;
}

export interface ParsedWebSearchWork {
  readonly title: string;
  readonly detailUrl: string;
}

export interface ParsedWebEpisode {
  readonly label: string;
  readonly url: string;
  readonly episodeNumber: number;
}

export interface ParsedWebChapterRoad {
  readonly name: string;
  readonly episodes: Array<ParsedWebEpisode>;
}

export interface WebSelectorSearchRequest {
  readonly url: string;
  readonly method: 'GET' | 'POST';
  readonly body?: string;
  readonly headers: Record<string, string>;
  readonly isHttpPlaintext: boolean;
}

const HTTP_URL_RE: RegExp = /^https?:\/\/[^/?#]+/i;
const URL_LIKE_TEXT_RE: RegExp = /^(?:https?:\/\/|\/\/|\/|\?)/i;

function findFirstAnchorHref(node: HtmlNode): string {
  for (const child of node.children) {
    if (child.type !== 'element') continue;
    if (child.tag === 'a') {
      const href: string = (child.attrs['href'] ?? '').trim();
      if (href.length > 0) return href;
      const dataHref: string = (child.attrs['data-href'] ?? '').trim();
      if (dataHref.length > 0) return dataHref;
    }
    const nested: string = findFirstAnchorHref(child);
    if (nested.length > 0) return nested;
  }
  return '';
}

export function extractHrefFromNode(node: HtmlNode): string {
  if (node.type === 'text') {
    const text: string = node.text.trim();
    if (node.tag === '#attr') return text;
    return URL_LIKE_TEXT_RE.test(text) ? text : '';
  }
  if (node.type === 'element') {
    const href: string = (node.attrs['href'] ?? '').trim();
    if (href.length > 0) return href;
    const dataHref: string = (node.attrs['data-href'] ?? '').trim();
    if (dataHref.length > 0) return dataHref;
    const dataUrl: string = (node.attrs['data-url'] ?? '').trim();
    if (dataUrl.length > 0) return dataUrl;
    return findFirstAnchorHref(node);
  }
  return '';
}

export function extractHrefFromXPath(root: HtmlNode, xpath: string): string {
  const nodes: Array<HtmlNode> = queryXPathNodes(root, xpath);
  for (const node of nodes) {
    const href: string = extractHrefFromNode(node);
    if (href.length > 0) return href;
  }
  return '';
}

function pickString(rec: Record<string, Object>, keys: ReadonlyArray<string>): string {
  for (const key of keys) {
    const val: Object | undefined = rec[key];
    if (typeof val === 'string') {
      const trimmed: string = val.trim();
      if (trimmed.length > 0) return trimmed;
    }
  }
  return '';
}

function pickBoolean(rec: Record<string, Object>, keys: ReadonlyArray<string>): boolean | undefined {
  for (const key of keys) {
    const val: Object | undefined = rec[key];
    if (typeof val === 'boolean') return val;
  }
  return undefined;
}

function isValidHttpUrl(url: string): boolean {
  return HTTP_URL_RE.test(url.trim());
}

function normalizeSearchPlaceholder(url: string): string {
  return url.replace(/@keyword/g, '{keyword}');
}

export function normalizeWebSelectorRule(raw: Object | undefined | null): WebSelectorRuleConfig | undefined {
  if (raw === undefined || raw === null || typeof raw !== 'object' || Array.isArray(raw)) {
    return undefined;
  }
  const outer: Record<string, Object> = raw as Record<string, Object>;
  const nested: Object | undefined = outer['webRule'];
  const rec: Record<string, Object> = (nested !== undefined && nested !== null && typeof nested === 'object' && !Array.isArray(nested))
    ? (nested as Record<string, Object>)
    : outer;

  const baseUrl: string = pickString(rec, ['baseUrl', 'baseURL']);
  const rawSearchUrl: string = pickString(rec, ['searchUrl', 'searchURL']);
  const searchList: string = pickString(rec, ['searchList']);
  const searchName: string = pickString(rec, ['searchName']);
  const searchResult: string = pickString(rec, ['searchResult']);
  const chapterRoads: string = pickString(rec, ['chapterRoads']);
  const chapterResult: string = pickString(rec, ['chapterResult']);

  if (!isValidHttpUrl(baseUrl)) return undefined;
  const searchMode: string = pickString(rec, ['searchMode']);
  const chapterMode: string = pickString(rec, ['chapterMode']);
  if (searchMode.length > 0 && searchMode.toLowerCase() !== 'xpath') return undefined;
  if (chapterMode.length > 0 && chapterMode.toLowerCase() !== 'xpath') return undefined;
  let searchUrl: string = '';
  if (rawSearchUrl.length > 0) {
    const placeholderNormalized: string = normalizeSearchPlaceholder(rawSearchUrl);
    searchUrl = isValidHttpUrl(placeholderNormalized)
      ? normalizeUrlEncoding(placeholderNormalized)
      : resolveRelativeHttpUrl(baseUrl, placeholderNormalized);
    if (!isValidHttpUrl(searchUrl)) return undefined;
  }
  if (searchList.length === 0 || searchName.length === 0 || searchResult.length === 0) return undefined;
  if (chapterRoads.length === 0 || chapterResult.length === 0) return undefined;

  const rawUserAgent: string = pickString(rec, ['userAgent']);
  const rawReferer: string = pickString(rec, ['referer']);
  const sanitizedHeaders: Record<string, string> | undefined = sanitizeVodHeaders({
    'User-Agent': rawUserAgent,
    'Referer': rawReferer
  });
  const userAgent: string | undefined = sanitizedHeaders?.['User-Agent'];
  const candidateReferer: string | undefined = sanitizedHeaders?.['Referer'];
  const referer: string | undefined = candidateReferer !== undefined && isValidHttpUrl(candidateReferer)
    ? candidateReferer
    : undefined;
  const version: string = pickString(rec, ['version', 'api']);
  const usePost: boolean | undefined = pickBoolean(rec, ['usePost']);
  const useLegacyParser: boolean | undefined = pickBoolean(rec, ['useLegacyParser']);
  const useWebview: boolean | undefined = pickBoolean(rec, ['useWebview']);

  const result: WebSelectorRuleConfig = {
    baseUrl,
    searchUrl: searchUrl.length > 0 ? searchUrl : baseUrl,
    searchList,
    searchName,
    searchResult,
    chapterRoads,
    chapterResult,
    userAgent,
    referer,
    usePost,
    useLegacyParser,
    useWebview,
    version: version.length > 0 ? version : undefined
  };
  return result;
}

export function serializeWebSelectorRule(rule: WebSelectorRuleConfig): string {
  const payload: Record<string, Object> = {
    'baseURL': rule.baseUrl,
    'searchURL': rule.searchUrl,
    'searchList': rule.searchList,
    'searchName': rule.searchName,
    'searchResult': rule.searchResult,
    'chapterRoads': rule.chapterRoads,
    'chapterResult': rule.chapterResult
  };
  if (rule.userAgent !== undefined) payload['userAgent'] = rule.userAgent;
  if (rule.referer !== undefined) payload['referer'] = rule.referer;
  if (rule.usePost !== undefined) payload['usePost'] = rule.usePost;
  if (rule.useLegacyParser !== undefined) payload['useLegacyParser'] = rule.useLegacyParser;
  if (rule.useWebview !== undefined) payload['useWebview'] = rule.useWebview;
  if (rule.version !== undefined) payload['version'] = rule.version;
  return JSON.stringify(payload, null, 2);
}

export function buildWebSelectorSearchRequest(
  rule: WebSelectorRuleConfig,
  keyword: string
): WebSelectorSearchRequest | undefined {
  const trimmedKeyword: string = keyword.trim();
  const template: string = rule.searchUrl.trim();
  if (!isValidHttpUrl(template)) return undefined;
  const normalizedTemplate: string = normalizeSearchPlaceholder(template);
  const encoded: string = encodeURIComponent(trimmedKeyword);

  const rawHeaders: Record<string, string> = {};
  if (rule.userAgent !== undefined && rule.userAgent.trim().length > 0) {
    rawHeaders['User-Agent'] = rule.userAgent.trim();
  }
  if (rule.referer !== undefined && rule.referer.trim().length > 0) {
    rawHeaders['Referer'] = rule.referer.trim();
  }
  const headers: Record<string, string> = sanitizeVodHeaders(rawHeaders) ?? {};

  if (rule.usePost === true) {
    const hashIdx: number = normalizedTemplate.indexOf('#');
    const withoutHash: string = hashIdx >= 0 ? normalizedTemplate.slice(0, hashIdx) : normalizedTemplate;
    const qIdx: number = withoutHash.indexOf('?');
    if (qIdx >= 0) {
      const endpoint: string = normalizeUrlEncoding(withoutHash.slice(0, qIdx).replace(/\{keyword\}/g, encoded));
      if (!isValidHttpUrl(endpoint)) return undefined;
      const bodyTemplate: string = withoutHash.slice(qIdx + 1);
      const body: string = bodyTemplate.replace(/\{keyword\}/g, encoded);
      headers['Content-Type'] = 'application/x-www-form-urlencoded; charset=UTF-8';
      return {
        url: endpoint,
        method: 'POST',
        body,
        headers,
        isHttpPlaintext: endpoint.toLowerCase().startsWith('http://')
      };
    }
    const endpoint: string = normalizeUrlEncoding(withoutHash.replace(/\{keyword\}/g, encoded));
    if (!isValidHttpUrl(endpoint)) return undefined;
    headers['Content-Type'] = 'application/x-www-form-urlencoded; charset=UTF-8';
    return {
      url: endpoint,
      method: 'POST',
      body: `wd=${encoded}`,
      headers,
      isHttpPlaintext: endpoint.toLowerCase().startsWith('http://')
    };
  }

  const finalUrl: string = normalizeUrlEncoding(normalizedTemplate.replace(/\{keyword\}/g, encoded));
  if (!isValidHttpUrl(finalUrl)) return undefined;
  return {
    url: finalUrl,
    method: 'GET',
    headers,
    isHttpPlaintext: finalUrl.toLowerCase().startsWith('http://')
  };
}

export function parseWebSearchHtml(html: string, rule: WebSelectorRuleConfig): Array<ParsedWebSearchWork> {
  if (html.trim().length === 0) return [];
  const doc: HtmlNode = parseHtmlDocument(html);
  const items: Array<HtmlNode> = queryXPathNodes(doc, rule.searchList);
  const results: Array<ParsedWebSearchWork> = [];
  const seenUrls: Set<string> = new Set<string>();

  for (const item of items) {
    const title: string = queryXPathString(item, rule.searchName);
    const rawHref: string = extractHrefFromXPath(item, rule.searchResult);
    const detailUrl: string = resolveRelativeHttpUrl(rule.baseUrl, rawHref);
    if (title.length === 0 || detailUrl.length === 0) continue;
    const dedupeKey: string = detailUrl.toLowerCase();
    if (seenUrls.has(dedupeKey)) continue;
    seenUrls.add(dedupeKey);
    results.push({ title, detailUrl });
  }
  return results;
}

function inferEpisodeNumber(label: string, fallbackIndex: number): number {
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

function extractEpisodeLabel(node: HtmlNode): string {
  const fromTitle: string = node.attrs['title'] !== undefined ? node.attrs['title'].trim() : '';
  const fromText: string = queryXPathString(node, 'normalize-space(.)');
  if (fromText.length > 0) return fromText;
  return fromTitle;
}

export function parseWebDetailHtml(
  html: string,
  detailUrl: string,
  rule: WebSelectorRuleConfig
): Array<ParsedWebChapterRoad> {
  if (html.trim().length === 0) return [];
  const doc: HtmlNode = parseHtmlDocument(html);
  const roadNodes: Array<HtmlNode> = queryXPathNodes(doc, rule.chapterRoads);
  const roads: Array<ParsedWebChapterRoad> = [];
  const baseForResolve: string = isValidHttpUrl(detailUrl) ? detailUrl : rule.baseUrl;

  for (let i: number = 0; i < roadNodes.length; i++) {
    const roadNode: HtmlNode = roadNodes[i];
    const epNodes: Array<HtmlNode> = queryXPathNodes(roadNode, rule.chapterResult);
    const episodes: Array<ParsedWebEpisode> = [];
    const seenUrls: Set<string> = new Set<string>();

    for (let j: number = 0; j < epNodes.length; j++) {
      const epNode: HtmlNode = epNodes[j];
      const rawHref: string = extractHrefFromNode(epNode);
      const url: string = resolveRelativeHttpUrl(baseForResolve, rawHref);
      if (url.length === 0) continue;
      const key: string = url.toLowerCase();
      if (seenUrls.has(key)) continue;
      seenUrls.add(key);
      const labelNode: HtmlNode = epNode.type === 'text' && epNode.parent !== undefined ? epNode.parent : epNode;
      const rawLabel: string = extractEpisodeLabel(labelNode);
      const label: string = rawLabel.length > 0 ? rawLabel : `第${episodes.length + 1}集`;
      const episodeNumber: number = inferEpisodeNumber(label, episodes.length + 1);
      episodes.push({ label, url, episodeNumber });
    }

    if (episodes.length > 0) {
      roads.push({
        name: `线路 ${roads.length + 1}`,
        episodes
      });
    }
  }
  return roads;
}

function normalizeTitleForMatch(text: string): string {
  return text
    .toLowerCase()
    .replace(/[\s\u3000·:：!！?？,，.。'’"“”()（）\[\]【】_\-/]/g, '');
}

const CN_SEASON_MAP: Record<string, number> = {
  '一': 1, '二': 2, '三': 3, '四': 4, '五': 5,
  '六': 6, '七': 7, '八': 8, '九': 9, '十': 10
};

function detectSeasonNumber(title: string): number {
  const cnMatch: RegExpExecArray | null = /第\s*([一二三四五六七八九十\d]+)\s*季/.exec(title);
  if (cnMatch !== null) {
    const raw: string = cnMatch[1];
    if (/^\d+$/.test(raw)) return parseInt(raw, 10);
    if (CN_SEASON_MAP[raw] !== undefined) return CN_SEASON_MAP[raw];
  }
  const enMatch: RegExpExecArray | null = /\b(?:season|s)\s*0*(\d{1,2})\b/i.exec(title);
  if (enMatch !== null) return parseInt(enMatch[1], 10);
  if (/\bII\b/.test(title)) return 2;
  if (/\bIII\b/.test(title)) return 3;
  return 0;
}

function isSpecialEdition(title: string): boolean {
  return /ova|oad|剧场版|劇場版|特别篇|特別篇|sp\b|movie/i.test(title);
}

export function scoreWorkTitleMatch(
  candidateTitle: string,
  expectedTitles: ReadonlyArray<string>,
  seasonHint?: number
): number {
  const normCandidate: string = normalizeTitleForMatch(candidateTitle);
  if (normCandidate.length === 0) return 0;

  let bestScore: number = 0;
  for (const expected of expectedTitles) {
    const normExpected: string = normalizeTitleForMatch(expected);
    if (normExpected.length === 0) continue;
    let score: number = 0;
    if (normCandidate === normExpected) {
      score = 100;
    } else if (normCandidate.includes(normExpected)) {
      const lengthDelta: number = Math.max(0, normCandidate.length - normExpected.length);
      score = Math.max(60, 90 - lengthDelta * 2);
    } else if (normExpected.includes(normCandidate)) {
      const ratio: number = normCandidate.length / normExpected.length;
      score = Math.round(45 + ratio * 35);
    } else {
      let overlap: number = 0;
      const expectedChars: Set<string> = new Set<string>(normExpected.split(''));
      const candidateChars: Set<string> = new Set<string>(normCandidate.split(''));
      for (const ch of candidateChars) {
        if (expectedChars.has(ch)) overlap++;
      }
      score = Math.round((overlap / Math.max(normCandidate.length, normExpected.length)) * 50);
    }
    if (score > bestScore) bestScore = score;
  }

  const candidateSeason: number = detectSeasonNumber(candidateTitle);
  const candidateSpecial: boolean = isSpecialEdition(candidateTitle);
  const expectedSpecial: boolean = expectedTitles.some((t: string): boolean => isSpecialEdition(t));
  if (candidateSpecial && !expectedSpecial) {
    bestScore -= 30;
  }

  if (seasonHint !== undefined && seasonHint > 0) {
    if (candidateSeason === seasonHint) {
      bestScore += 20;
    } else if (candidateSeason > 0 && candidateSeason !== seasonHint) {
      bestScore -= 35;
    } else if (seasonHint >= 2 && candidateSeason === 0) {
      bestScore -= 15;
    }
  } else if (candidateSeason >= 2) {
    const expectsSameSeason: boolean = expectedTitles.some((t: string): boolean => detectSeasonNumber(t) === candidateSeason);
    if (!expectsSameSeason) bestScore -= 25;
  }

  return bestScore;
}
