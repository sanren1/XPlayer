/** Pure Mikan (mikanime.tv) HTML calendar and search parsing with no I/O. */

import type { BangumiCalendarDay, BangumiCalendarEntry } from './BangumiModel.ts';
import { sanitizeExternalPosterUrl } from './TmdbModel.ts';

export const MIKAN_ORIGIN: string = 'https://mikanime.tv';
export const MIKAN_ALT_ORIGIN: string = 'https://mikanani.me';
export const MIKAN_CALENDAR_URL: string = 'https://mikanime.tv/';
export const MIKAN_SEARCH_URL_BASE: string = 'https://mikanime.tv/Home/Search?searchstr=';

const DAYOFWEEK_ATTR_RE: RegExp = /data-dayofweek\s*=\s*["']([^"']*)["']/gi;
const LI_BLOCK_RE: RegExp = /<li\b[^>]*>([\s\S]*?)<\/li>/gi;
const BANGUMI_ANCHOR_RE: RegExp = /<a\b[^>]*href\s*=\s*["'][^"']*\/Home\/Bangumi\/(\d+)[^"']*["'][^>]*>([\s\S]*?)<\/a>/gi;
const BANGUMI_ID_ATTR_RE: RegExp = /data-bangumiid\s*=\s*["'](\d+)["']/i;
const BANGUMI_HREF_ID_RE: RegExp = /\/Home\/Bangumi\/(\d+)(?=[/?#"'\s]|$)/i;
const DATA_SRC_RE: RegExp = /data-src\s*=\s*["']([^"']+)["']/i;
const AN_TEXT_OPEN_TITLE_RE: RegExp = /<[a-z0-9]+\b[^>]*class\s*=\s*["'][^"']*\ban-text\b[^"']*["'][^>]*\btitle\s*=\s*["']([^"']+)["'][^>]*>/i;
const AN_TEXT_TITLE_FIRST_RE: RegExp = /<[a-z0-9]+\b[^>]*\btitle\s*=\s*["']([^"']+)["'][^>]*class\s*=\s*["'][^"']*\ban-text\b[^"']*["'][^>]*>/i;
const AN_TEXT_BODY_RE: RegExp = /<([a-z0-9]+)\b[^>]*class\s*=\s*["'][^"']*\ban-text\b[^"']*["'][^>]*>([\s\S]*?)<\/\1>/i;
const ANY_TITLE_ATTR_RE: RegExp = /\btitle\s*=\s*["']([^"']+)["']/i;
const HTML_TAG_RE: RegExp = /<[^>]*>/g;
const HTML_ENTITY_RE: RegExp = /&(#x[0-9a-fA-F]+|#[0-9]+|amp|lt|gt|quot|apos);/g;

function decodeCodePoint(codePoint: number, fallback: string): string {
  if (!Number.isInteger(codePoint) || codePoint < 0 || codePoint > 0x10ffff) return fallback;
  return String.fromCodePoint(codePoint);
}

/** Decodes common named and numeric HTML entities in a single pass. */
export function decodeMikanHtmlEntities(raw: string): string {
  if (!raw.includes('&')) return raw;
  return raw.replace(HTML_ENTITY_RE, (full: string, entity: string): string => {
    if (entity === 'amp') return '&';
    if (entity === 'lt') return '<';
    if (entity === 'gt') return '>';
    if (entity === 'quot') return '"';
    if (entity === 'apos') return "'";
    if (entity.startsWith('#x')) {
      return decodeCodePoint(parseInt(entity.slice(2), 16), full);
    }
    if (entity.startsWith('#')) {
      return decodeCodePoint(parseInt(entity.slice(1), 10), full);
    }
    return full;
  });
}

function cleanText(raw: string): string {
  const withoutTags: string = raw.replace(HTML_TAG_RE, ' ');
  return decodeMikanHtmlEntities(withoutTags).replace(/\s+/g, ' ').trim();
}

function extractMikanPosterUrl(fragment: string): string | undefined {
  const match: RegExpExecArray | null = DATA_SRC_RE.exec(fragment);
  if (match === null) return undefined;
  const decoded: string = decodeMikanHtmlEntities(match[1]).trim();
  if (!decoded.startsWith('/images/Bangumi/')) return undefined;
  return sanitizeExternalPosterUrl(`${MIKAN_ORIGIN}${decoded}`);
}

function extractMikanTitle(fragment: string): string {
  const titleMatch: RegExpExecArray | null = AN_TEXT_OPEN_TITLE_RE.exec(fragment)
    ?? AN_TEXT_TITLE_FIRST_RE.exec(fragment);
  if (titleMatch !== null) {
    const t: string = cleanText(titleMatch[1]);
    if (t.length > 0) return t;
  }
  const bodyMatch: RegExpExecArray | null = AN_TEXT_BODY_RE.exec(fragment);
  if (bodyMatch !== null) {
    const t: string = cleanText(bodyMatch[2]);
    if (t.length > 0) return t;
  }
  const fallbackMatch: RegExpExecArray | null = ANY_TITLE_ATTR_RE.exec(fragment);
  if (fallbackMatch !== null) {
    const t: string = cleanText(fallbackMatch[1]);
    if (t.length > 0) return t;
  }
  return '';
}

function parsePositiveInt(raw: string): number {
  const n: number = Number(raw);
  return Number.isSafeInteger(n) && n > 0 ? n : 0;
}

function mapMikanDayOfWeek(raw: string): number {
  const trimmed: string = raw.trim();
  if (!/^[0-6]$/.test(trimmed)) return 0;
  const day: number = Number(trimmed);
  return day === 0 ? 7 : day;
}

interface DaySectionAnchor {
  readonly start: number;
  readonly weekday: number;
}

/** Parses `https://mikanime.tv/` homepage HTML into weekday groups (1=Mon .. 7=Sun), ignoring OVA/movie (7/8). */
export function parseMikanCalendarHtml(html: string): Array<BangumiCalendarDay> {
  if (html.length === 0) return [];
  const anchors: Array<DaySectionAnchor> = [];
  DAYOFWEEK_ATTR_RE.lastIndex = 0;
  let match: RegExpExecArray | null = DAYOFWEEK_ATTR_RE.exec(html);
  while (match !== null) {
    anchors.push({ start: match.index, weekday: mapMikanDayOfWeek(match[1]) });
    match = DAYOFWEEK_ATTR_RE.exec(html);
  }
  if (anchors.length === 0) return [];

  const byWeekday: Map<number, Array<BangumiCalendarEntry>> = new Map<number, Array<BangumiCalendarEntry>>();
  const seenByWeekday: Map<number, Set<number>> = new Map<number, Set<number>>();

  for (let i: number = 0; i < anchors.length; i++) {
    const weekday: number = anchors[i].weekday;
    if (weekday < 1 || weekday > 7) continue;
    const end: number = i + 1 < anchors.length ? anchors[i + 1].start : html.length;
    const section: string = html.slice(anchors[i].start, end);
    const entries: Array<BangumiCalendarEntry> = byWeekday.get(weekday) ?? [];
    const seen: Set<number> = seenByWeekday.get(weekday) ?? new Set<number>();

    LI_BLOCK_RE.lastIndex = 0;
    let liMatch: RegExpExecArray | null = LI_BLOCK_RE.exec(section);
    while (liMatch !== null) {
      const card: string = liMatch[1];
      const idMatch: RegExpExecArray | null = BANGUMI_ID_ATTR_RE.exec(card) ?? BANGUMI_HREF_ID_RE.exec(card);
      if (idMatch !== null) {
        const id: number = parsePositiveInt(idMatch[1]);
        const title: string = extractMikanTitle(card);
        if (id > 0 && title.length > 0 && !seen.has(id)) {
          seen.add(id);
          entries.push({
            id,
            name: title,
            nameCn: title,
            airDate: '',
            weekday,
            posterUrl: extractMikanPosterUrl(card)
          });
        }
      }
      liMatch = LI_BLOCK_RE.exec(section);
    }

    if (entries.length > 0) {
      byWeekday.set(weekday, entries);
      seenByWeekday.set(weekday, seen);
    }
  }

  const weekdays: Array<number> = Array.from(byWeekday.keys()).sort((a: number, b: number): number => a - b);
  const out: Array<BangumiCalendarDay> = [];
  for (let i: number = 0; i < weekdays.length; i++) {
    const wd: number = weekdays[i];
    out.push({ weekday: wd, items: byWeekday.get(wd) ?? [] });
  }
  return out;
}

/** Parses `https://mikanime.tv/Home/Search?searchstr=...` HTML into deduplicated anime subject cards. */
export function parseMikanSearchHtml(html: string): Array<BangumiCalendarEntry> {
  if (html.length === 0) return [];
  const out: Array<BangumiCalendarEntry> = [];
  const seen: Set<number> = new Set<number>();

  LI_BLOCK_RE.lastIndex = 0;
  let liMatch: RegExpExecArray | null = LI_BLOCK_RE.exec(html);
  while (liMatch !== null) {
    const card: string = liMatch[1];
    const idMatch: RegExpExecArray | null = BANGUMI_HREF_ID_RE.exec(card);
    if (idMatch !== null) {
      const id: number = parsePositiveInt(idMatch[1]);
      const title: string = extractMikanTitle(card);
      if (id > 0 && title.length > 0 && !seen.has(id)) {
        seen.add(id);
        out.push({
          id,
          name: title,
          nameCn: title,
          airDate: '',
          weekday: 0,
          posterUrl: extractMikanPosterUrl(card)
        });
      }
    }
    liMatch = LI_BLOCK_RE.exec(html);
  }

  if (out.length > 0) return out;

  BANGUMI_ANCHOR_RE.lastIndex = 0;
  let anchorMatch: RegExpExecArray | null = BANGUMI_ANCHOR_RE.exec(html);
  while (anchorMatch !== null) {
    const id: number = parsePositiveInt(anchorMatch[1]);
    const fullAnchor: string = anchorMatch[0];
    const title: string = extractMikanTitle(fullAnchor);
    if (id > 0 && title.length > 0 && !seen.has(id)) {
      seen.add(id);
      out.push({
        id,
        name: title,
        nameCn: title,
        airDate: '',
        weekday: 0,
        posterUrl: extractMikanPosterUrl(fullAnchor)
      });
    }
    anchorMatch = BANGUMI_ANCHOR_RE.exec(html);
  }

  return out;
}
