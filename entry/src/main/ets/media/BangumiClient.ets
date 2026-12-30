import http from '@ohos.net.http';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { recordDiagnostic } from '../diagnostics/DiagnosticLog';
import { TmdbErrorCategory, classifyTmdbFailure } from './TmdbModel';
import {
  BANGUMI_API_ORIGINS,
  BANGUMI_IMAGE_ORIGINS,
  BangumiCalendarDay,
  BangumiCalendarEntry,
  BangumiEpisodeItem,
  BangumiSubjectDetail,
  BangumiSubjectResult,
  normalizeMediaTitle,
  parseBangumiCalendar,
  parseBangumiEpisodes,
  parseBangumiSearchSubjects,
  parseBangumiSubjectDetail,
  pickBangumiHint,
  pickBangumiStrictRating,
  rewriteBangumiHost
} from './BangumiModel';
import {
  MIKAN_ALT_ORIGIN,
  MIKAN_CALENDAR_URL,
  MIKAN_ORIGIN,
  MIKAN_SEARCH_URL_BASE,
  parseMikanCalendarHtml,
  parseMikanSearchHtml
} from './MikanCalendarModel';

const BANGUMI_SEARCH_URL: string = 'https://api.bgm.tv/v0/search/subjects?limit=5';
const BANGUMI_CALENDAR_URL: string = 'https://api.bgm.tv/calendar';
const BANGUMI_DISCOVERY_SEARCH_URL: string = 'https://api.bgm.tv/v0/search/subjects?limit=20';
const BANGUMI_SUBJECT_DETAIL_BASE_URL: string = 'https://api.bgm.tv/v0/subjects/';
const BANGUMI_EPISODES_BASE_URL: string = 'https://api.bgm.tv/v0/episodes?subject_id=';
const BANGUMI_TIMEOUT_MS: number = 4500;
const BANGUMI_USER_AGENT: string = 'XPlayer/1.0.1 (HarmonyOS)';
const CALENDAR_CACHE_FILE: string = 'aggregate-bgm-calendar.json';
const CALENDAR_CACHE_TTL_MS: number = 6 * 60 * 60 * 1000;
const MAX_POSTER_BYTES: number = 5 * 1024 * 1024;
const MAX_POSTER_CONCURRENCY: number = 3;

let preferredApiIndex: number = 0;
let preferredImageIndex: number = 0;
let preferredMikanImageIndex: number = 0;
let activePosterDownloads: number = 0;
const posterWaitQueue: Array<() => void> = [];
const inFlightPosters: Map<string, Promise<string | undefined>> = new Map<string, Promise<string | undefined>>();

function orderedOriginIndices(count: number, preferred: number): Array<number> {
  const safeStart: number = preferred >= 0 && preferred < count ? preferred : 0;
  const order: Array<number> = [safeStart];
  for (let i: number = 0; i < count; i++) {
    if (i !== safeStart) order.push(i);
  }
  return order;
}

function hashPosterKey(input: string): string {
  let h: number = 0x811c9dc5;
  for (let i: number = 0; i < input.length; i++) {
    h ^= input.charCodeAt(i);
    h = Math.imul(h, 0x01000193);
  }
  return (h >>> 0).toString(16).padStart(8, '0');
}

function acquirePosterSlot(): Promise<void> {
  if (activePosterDownloads < MAX_POSTER_CONCURRENCY) {
    activePosterDownloads += 1;
    return Promise.resolve();
  }
  return new Promise<void>((resolve: () => void): void => {
    posterWaitQueue.push(resolve);
  });
}

function releasePosterSlot(): void {
  const next: (() => void) | undefined = posterWaitQueue.shift();
  if (next !== undefined) {
    next();
  } else if (activePosterDownloads > 0) {
    activePosterDownloads -= 1;
  }
}

interface CachedCalendarEnvelope {
  readonly savedAtMs: number;
  readonly source?: 'bangumi' | 'mikan';
  readonly days?: Array<BangumiCalendarDay>;
  readonly raw?: string;
}

export interface BangumiSubjectHint {
  readonly name: string;
  readonly nameCn: string;
  readonly year?: number;
}

interface BangumiSearchFilter {
  readonly type: Array<number>;
}

interface BangumiSearchBody {
  readonly keyword: string;
  readonly sort: string;
  readonly filter: BangumiSearchFilter;
}

function report(status: number, errorCategory?: TmdbErrorCategory): void {
  if (errorCategory === undefined) {
    recordDiagnostic({ level: 'debug', category: 'network', eventCode: 'NETWORK_RESULT', state: 'success', platformCode: status });
    return;
  }
  recordDiagnostic({ level: 'debug', category: 'network', eventCode: 'NETWORK_RESULT', state: 'error', platformCode: status, reasonCode: errorCategory });
}

function readErrorCode(error: Object | undefined | null): number | undefined {
  if (error === undefined || error === null || typeof error !== 'object') return undefined;
  const code: number = Number((error as BusinessError).code);
  return Number.isSafeInteger(code) ? code : undefined;
}

function readErrorMessage(error: Object | undefined | null): string | undefined {
  if (error === undefined || error === null || typeof error !== 'object') return undefined;
  if (error instanceof Error) return error.message;
  const raw: Object | undefined = (error as Record<string, Object>)['message'];
  return typeof raw === 'string' ? raw : undefined;
}

async function queryBangumiRaw(
  keyword: string,
  subjectTypes: Array<number>,
  requestUrl: string = BANGUMI_SEARCH_URL,
  minLen: number = 2
): Promise<string | undefined> {
  const cleaned: string = keyword.trim();
  if (cleaned.length < minLen) return undefined;
  const payload: BangumiSearchBody = { keyword: cleaned, sort: 'rank', filter: { type: subjectTypes } };
  const bodyJson: string = JSON.stringify(payload);
  const headers: Record<string, string> = {
    'Content-Type': 'application/json',
    'User-Agent': BANGUMI_USER_AGENT
  };
  const order: Array<number> = orderedOriginIndices(BANGUMI_API_ORIGINS.length, preferredApiIndex);
  for (let i: number = 0; i < order.length; i++) {
    const idx: number = order[i];
    const targetUrl: string = rewriteBangumiHost(requestUrl, BANGUMI_API_ORIGINS[idx]);
    const task: http.HttpRequest = http.createHttp();
    try {
      const response: http.HttpResponse = await task.request(targetUrl, {
        method: http.RequestMethod.POST,
        expectDataType: http.HttpDataType.STRING,
        header: headers as Object,
        extraData: bodyJson,
        usingCache: false,
        usingProxy: true,
        connectTimeout: BANGUMI_TIMEOUT_MS,
        readTimeout: BANGUMI_TIMEOUT_MS,
        maxRedirects: 0
      });
      const rawStatus: number = Number(response.responseCode);
      const status: number = Number.isSafeInteger(rawStatus) && rawStatus > 0 ? rawStatus : 0;
      if (status === 200 && typeof response.result === 'string') {
        preferredApiIndex = idx;
        report(status);
        return response.result;
      }
      report(status, classifyTmdbFailure(status));
    } catch (error) {
      const errObj: Object = error as Object;
      const errCode: number | undefined = readErrorCode(errObj);
      const errMsg: string | undefined = readErrorMessage(errObj);
      report(errCode ?? 0, classifyTmdbFailure(0, errCode, errMsg));
    } finally {
      task.destroy();
    }
  }
  return undefined;
}

async function getBangumiRaw(requestUrl: string): Promise<string | undefined> {
  const headers: Record<string, string> = {
    'Accept': 'application/json',
    'User-Agent': BANGUMI_USER_AGENT
  };
  const order: Array<number> = orderedOriginIndices(BANGUMI_API_ORIGINS.length, preferredApiIndex);
  for (let i: number = 0; i < order.length; i++) {
    const idx: number = order[i];
    const targetUrl: string = rewriteBangumiHost(requestUrl, BANGUMI_API_ORIGINS[idx]);
    const task: http.HttpRequest = http.createHttp();
    try {
      const response: http.HttpResponse = await task.request(targetUrl, {
        method: http.RequestMethod.GET,
        expectDataType: http.HttpDataType.STRING,
        header: headers as Object,
        usingCache: false,
        usingProxy: true,
        connectTimeout: BANGUMI_TIMEOUT_MS,
        readTimeout: BANGUMI_TIMEOUT_MS,
        maxRedirects: 0
      });
      const rawStatus: number = Number(response.responseCode);
      const status: number = Number.isSafeInteger(rawStatus) && rawStatus > 0 ? rawStatus : 0;
      if (status === 200 && typeof response.result === 'string') {
        preferredApiIndex = idx;
        report(status);
        return response.result;
      }
      report(status, classifyTmdbFailure(status));
    } catch (error) {
      const errObj: Object = error as Object;
      const errCode: number | undefined = readErrorCode(errObj);
      const errMsg: string | undefined = readErrorMessage(errObj);
      report(errCode ?? 0, classifyTmdbFailure(0, errCode, errMsg));
    } finally {
      task.destroy();
    }
  }
  return undefined;
}

async function getMikanHtml(requestUrl: string): Promise<string | undefined> {
  const headers: Record<string, string> = {
    'Accept': 'text/html,application/xhtml+xml',
    'User-Agent': BANGUMI_USER_AGENT
  };
  const task: http.HttpRequest = http.createHttp();
  try {
    const response: http.HttpResponse = await task.request(requestUrl, {
      method: http.RequestMethod.GET,
      expectDataType: http.HttpDataType.STRING,
      header: headers as Object,
      usingCache: false,
      usingProxy: true,
      connectTimeout: BANGUMI_TIMEOUT_MS,
      readTimeout: BANGUMI_TIMEOUT_MS,
      maxRedirects: 2
    });
    const rawStatus: number = Number(response.responseCode);
    const status: number = Number.isSafeInteger(rawStatus) && rawStatus > 0 ? rawStatus : 0;
    if (status === 200 && typeof response.result === 'string') {
      report(status);
      return response.result;
    }
    report(status, classifyTmdbFailure(status));
    return undefined;
  } catch (error) {
    const errObj: Object = error as Object;
    const errCode: number | undefined = readErrorCode(errObj);
    const errMsg: string | undefined = readErrorMessage(errObj);
    report(errCode ?? 0, classifyTmdbFailure(0, errCode, errMsg));
    return undefined;
  } finally {
    task.destroy();
  }
}

function isValidCachedDays(rawDays: Object | undefined): Array<BangumiCalendarDay> | undefined {
  if (!Array.isArray(rawDays)) return undefined;
  const out: Array<BangumiCalendarDay> = [];
  for (let i: number = 0; i < (rawDays as Array<Object>).length; i++) {
    const dayObj: Object = (rawDays as Array<Object>)[i];
    if (dayObj === null || typeof dayObj !== 'object' || Array.isArray(dayObj)) continue;
    const dayRec: Record<string, Object> = dayObj as Record<string, Object>;
    const wd: Object | undefined = dayRec['weekday'];
    const rawItems: Object | undefined = dayRec['items'];
    if (typeof wd !== 'number' || !Number.isInteger(wd) || wd < 1 || wd > 7 || !Array.isArray(rawItems)) continue;
    const items: Array<BangumiCalendarEntry> = [];
    for (let j: number = 0; j < (rawItems as Array<Object>).length; j++) {
      const itemObj: Object = (rawItems as Array<Object>)[j];
      if (itemObj === null || typeof itemObj !== 'object' || Array.isArray(itemObj)) continue;
      const itemRec: Record<string, Object> = itemObj as Record<string, Object>;
      const id: Object | undefined = itemRec['id'];
      const name: Object | undefined = itemRec['name'];
      const nameCn: Object | undefined = itemRec['nameCn'];
      if (typeof id !== 'number' || !Number.isInteger(id) || id <= 0) continue;
      if (typeof name !== 'string' || typeof nameCn !== 'string') continue;
      if (name.length === 0 && nameCn.length === 0) continue;
      const airDate: string = typeof itemRec['airDate'] === 'string' ? itemRec['airDate'] as string : '';
      const posterUrl: string | undefined = typeof itemRec['posterUrl'] === 'string'
        ? itemRec['posterUrl'] as string
        : undefined;
      const rating: number | undefined = typeof itemRec['rating'] === 'number' && Number.isFinite(itemRec['rating'] as number)
        ? itemRec['rating'] as number
        : undefined;
      items.push({ id, name, nameCn, airDate, weekday: wd, posterUrl, rating });
    }
    if (items.length > 0) {
      out.push({ weekday: wd, items });
    }
  }
  return out.length > 0 ? out : undefined;
}

async function readCalendarCacheDays(cacheDir: string, ignoreTtl: boolean): Promise<Array<BangumiCalendarDay> | undefined> {
  if (cacheDir.length === 0) return undefined;
  const target: string = `${cacheDir}/${CALENDAR_CACHE_FILE}`;
  try {
    if (!(await fs.access(target))) return undefined;
    const text: string = await fs.readText(target);
    const parsed: Object = JSON.parse(text) as Object;
    if (parsed === null || typeof parsed !== 'object' || Array.isArray(parsed)) return undefined;
    const env: Record<string, Object> = parsed as Record<string, Object>;
    if (!ignoreTtl) {
      const savedAtMs: Object | undefined = env['savedAtMs'];
      if (typeof savedAtMs !== 'number') return undefined;
      const age: number = Date.now() - savedAtMs;
      if (!Number.isFinite(age) || age < 0 || age >= CALENDAR_CACHE_TTL_MS) return undefined;
    }
    const cachedDays: Array<BangumiCalendarDay> | undefined = isValidCachedDays(env['days']);
    if (cachedDays !== undefined) return cachedDays;
    const raw: Object | undefined = env['raw'];
    if (typeof raw !== 'string') return undefined;
    const days: Array<BangumiCalendarDay> = parseBangumiCalendar(raw);
    return days.length > 0 ? days : undefined;
  } catch (_) {
    return undefined;
  }
}

async function readCalendarCache(cacheDir: string): Promise<Array<BangumiCalendarDay> | undefined> {
  return readCalendarCacheDays(cacheDir, false);
}

function matchesCalendarTitle(entry: BangumiCalendarEntry, wantedNorm: string): boolean {
  if (wantedNorm.length === 0) return false;
  const n1: string = entry.nameCn.length > 0 ? normalizeMediaTitle(entry.nameCn) : '';
  const n2: string = entry.name.length > 0 ? normalizeMediaTitle(entry.name) : '';
  return (n1.length > 0 && n1 === wantedNorm) || (n2.length > 0 && n2 === wantedNorm);
}

/** Reads the local calendar disk cache (ignoring TTL) to recover poster/rating/airDate by bangumiId or normalized title. */
export async function lookupCachedBangumiCalendarEntry(
  cacheDir: string,
  bangumiId?: number,
  title?: string
): Promise<BangumiCalendarEntry | undefined> {
  const days: Array<BangumiCalendarDay> | undefined = await readCalendarCacheDays(cacheDir, true);
  if (days === undefined || days.length === 0) return undefined;
  const validId: number | undefined = bangumiId !== undefined && Number.isInteger(bangumiId) && bangumiId > 0
    ? Math.trunc(bangumiId)
    : undefined;
  const wantedNorm: string = title !== undefined ? normalizeMediaTitle(title) : '';
  let idFallback: BangumiCalendarEntry | undefined = undefined;
  if (validId !== undefined) {
    for (let i: number = 0; i < days.length; i++) {
      const items: Array<BangumiCalendarEntry> = days[i].items;
      for (let j: number = 0; j < items.length; j++) {
        const entry: BangumiCalendarEntry = items[j];
        if (entry.id !== validId) continue;
        if (wantedNorm.length === 0 || matchesCalendarTitle(entry, wantedNorm)) {
          return entry;
        }
        if (idFallback === undefined) {
          idFallback = entry;
        }
      }
    }
  }
  if (wantedNorm.length > 0) {
    for (let i: number = 0; i < days.length; i++) {
      const items: Array<BangumiCalendarEntry> = days[i].items;
      for (let j: number = 0; j < items.length; j++) {
        if (matchesCalendarTitle(items[j], wantedNorm)) {
          return items[j];
        }
      }
    }
  }
  return idFallback;
}

async function writeCalendarCache(
  cacheDir: string,
  days: Array<BangumiCalendarDay>,
  source: 'bangumi' | 'mikan'
): Promise<void> {
  const target: string = `${cacheDir}/${CALENDAR_CACHE_FILE}`;
  const part: string = `${target}.part`;
  const envelope: CachedCalendarEnvelope = { savedAtMs: Date.now(), source, days };
  try {
    try {
      await fs.mkdir(cacheDir);
    } catch (_) {
      // already exists
    }
    const file: fs.File = await fs.open(part, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
    try {
      await fs.write(file.fd, JSON.stringify(envelope));
    } finally {
      await fs.close(file);
    }
    await fs.rename(part, target);
  } catch (_) {
    try {
      await fs.unlink(part);
    } catch (_) {
      // best-effort cleanup
    }
  }
}

/** Sends only the parsed title keyword to Bangumi anime search to resolve romaji/abbreviations into CJK/Japanese titles. */
export async function searchBangumiHint(keyword: string): Promise<BangumiSubjectHint | undefined> {
  const res: BangumiSubjectResult | undefined = await searchBangumiBridge(keyword);
  if (res === undefined) return undefined;
  return { name: res.name, nameCn: res.nameCn, year: res.year };
}

/** Searches Bangumi for title bridging and fallback poster; tries anime (type 2) first, optionally real-life (type 6). */
export async function searchBangumiBridge(
  keyword: string,
  year?: number,
  includeRealLife: boolean = false
): Promise<BangumiSubjectResult | undefined> {
  const animeBody: string | undefined = await queryBangumiRaw(keyword, [2]);
  if (animeBody !== undefined) {
    const hit: BangumiSubjectResult | undefined = pickBangumiHint(animeBody, keyword, year);
    if (hit !== undefined) return hit;
  }
  if (includeRealLife) {
    const realBody: string | undefined = await queryBangumiRaw(keyword, [6]);
    if (realBody !== undefined) {
      return pickBangumiHint(realBody, keyword, year);
    }
  }
  return undefined;
}

/** Conservative series-level Bangumi rating lookup against candidate titles and first-season year. */
export async function fetchBangumiRating(
  titles: ReadonlyArray<string>,
  year?: number,
  includeRealLife: boolean = false
): Promise<BangumiSubjectResult | undefined> {
  const seen: Set<string> = new Set<string>();
  const queries: Array<string> = [];
  for (const t of titles) {
    const trimmed: string = t.trim();
    if (trimmed.length >= 2 && !seen.has(trimmed.toLowerCase())) {
      seen.add(trimmed.toLowerCase());
      queries.push(trimmed);
    }
    if (queries.length >= 2) break;
  }
  if (queries.length === 0) return undefined;
  const types: Array<number> = includeRealLife ? [2, 6] : [2];
  for (const q of queries) {
    const body: string | undefined = await queryBangumiRaw(q, types);
    if (body === undefined) continue;
    const hit: BangumiSubjectResult | undefined = pickBangumiStrictRating(body, titles, year);
    if (hit !== undefined) return hit;
  }
  return undefined;
}

/** Fetches the public weekly anime broadcast calendar (`GET /calendar`) with Mikan fallback and a 6-hour disk cache. */
export async function fetchBangumiCalendar(cacheDir: string): Promise<Array<BangumiCalendarDay>> {
  const cached: Array<BangumiCalendarDay> | undefined = await readCalendarCache(cacheDir);
  if (cached !== undefined) return cached;
  const raw: string | undefined = await getBangumiRaw(BANGUMI_CALENDAR_URL);
  if (raw !== undefined) {
    const days: Array<BangumiCalendarDay> = parseBangumiCalendar(raw);
    if (days.length > 0) {
      if (cacheDir.length > 0) await writeCalendarCache(cacheDir, days, 'bangumi');
      return days;
    }
  }
  const mikanHtml: string | undefined = await getMikanHtml(MIKAN_CALENDAR_URL);
  if (mikanHtml === undefined) return [];
  const fallbackDays: Array<BangumiCalendarDay> = parseMikanCalendarHtml(mikanHtml);
  if (fallbackDays.length > 0 && cacheDir.length > 0) {
    await writeCalendarCache(cacheDir, fallbackDays, 'mikan');
  }
  return fallbackDays;
}

/** Searches Bangumi anime subjects (`type: [2]`, up to 20 items) with Mikan search fallback when all mirrors fail. */
export async function searchBangumiAnime(keyword: string): Promise<Array<BangumiCalendarEntry>> {
  const cleaned: string = keyword.trim();
  if (cleaned.length < 1) return [];
  const raw: string | undefined = await queryBangumiRaw(cleaned, [2], BANGUMI_DISCOVERY_SEARCH_URL, 1);
  if (raw !== undefined) return parseBangumiSearchSubjects(raw);
  const mikanHtml: string | undefined = await getMikanHtml(`${MIKAN_SEARCH_URL_BASE}${encodeURIComponent(cleaned)}`);
  return mikanHtml === undefined ? [] : parseMikanSearchHtml(mikanHtml);
}

/** Fetches Bangumi subject detail (`GET /v0/subjects/{id}`) to enrich summary and aliases. */
export async function fetchBangumiSubjectDetail(id: number): Promise<BangumiSubjectDetail | undefined> {
  if (!Number.isInteger(id) || id <= 0) return undefined;
  const raw: string | undefined = await getBangumiRaw(`${BANGUMI_SUBJECT_DETAIL_BASE_URL}${Math.trunc(id)}`);
  return raw === undefined ? undefined : parseBangumiSubjectDetail(raw);
}

/** Fetches Bangumi main episodes (`GET /v0/episodes?subject_id={id}&type=0&limit=100`). */
export async function fetchBangumiEpisodes(subjectId: number): Promise<Array<BangumiEpisodeItem>> {
  if (!Number.isInteger(subjectId) || subjectId <= 0) return [];
  const raw: string | undefined = await getBangumiRaw(`${BANGUMI_EPISODES_BASE_URL}${Math.trunc(subjectId)}&type=0&limit=100`);
  return raw === undefined ? [] : parseBangumiEpisodes(raw);
}

const MIKAN_IMAGE_ORIGINS: ReadonlyArray<string> = [MIKAN_ORIGIN, MIKAN_ALT_ORIGIN];

function rewriteMikanOrigin(url: string, targetOrigin: string): string {
  const lower: string = url.toLowerCase();
  if (lower.startsWith(`${MIKAN_ORIGIN}/`)) {
    return `${targetOrigin}${url.slice(MIKAN_ORIGIN.length)}`;
  }
  if (lower.startsWith(`${MIKAN_ALT_ORIGIN}/`)) {
    return `${targetOrigin}${url.slice(MIKAN_ALT_ORIGIN.length)}`;
  }
  return url;
}

async function downloadPosterToCache(
  canonicalUrl: string,
  cacheDir: string,
  target: string,
  isMikan: boolean
): Promise<string | undefined> {
  await acquirePosterSlot();
  try {
    try {
      if (await fs.access(target)) return target;
    } catch (_) {
      // not cached yet
    }
    const headers: Record<string, string> = {
      'Accept': 'image/*',
      'User-Agent': BANGUMI_USER_AGENT
    };
    const postersDir: string = `${cacheDir}/posters`;
    const part: string = `${target}.part`;
    const origins: ReadonlyArray<string> = isMikan ? MIKAN_IMAGE_ORIGINS : BANGUMI_IMAGE_ORIGINS;
    const preferred: number = isMikan ? preferredMikanImageIndex : preferredImageIndex;
    const order: Array<number> = orderedOriginIndices(origins.length, preferred);
    for (let i: number = 0; i < order.length; i++) {
      const idx: number = order[i];
      const targetUrl: string = isMikan
        ? rewriteMikanOrigin(canonicalUrl, origins[idx])
        : rewriteBangumiHost(canonicalUrl, origins[idx]);
      const task: http.HttpRequest = http.createHttp();
      try {
        const response: http.HttpResponse = await task.request(targetUrl, {
          method: http.RequestMethod.GET,
          expectDataType: http.HttpDataType.ARRAY_BUFFER,
          header: headers as Object,
          usingCache: false,
          usingProxy: true,
          connectTimeout: BANGUMI_TIMEOUT_MS,
          readTimeout: BANGUMI_TIMEOUT_MS,
          maxRedirects: 2
        });
        const rawStatus: number = Number(response.responseCode);
        const status: number = Number.isSafeInteger(rawStatus) && rawStatus > 0 ? rawStatus : 0;
        if (status !== 200 || !(response.result instanceof ArrayBuffer)) {
          report(status, classifyTmdbFailure(status));
          continue;
        }
        const bytes: ArrayBuffer = response.result as ArrayBuffer;
        if (bytes.byteLength <= 0 || bytes.byteLength > MAX_POSTER_BYTES) {
          continue;
        }
        try {
          await fs.mkdir(postersDir);
        } catch (_) {
          // already exists
        }
        const file: fs.File = await fs.open(part, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
        try {
          await fs.write(file.fd, bytes);
        } finally {
          await fs.close(file);
        }
        await fs.rename(part, target);
        if (isMikan) {
          preferredMikanImageIndex = idx;
        } else {
          preferredImageIndex = idx;
        }
        report(status);
        return target;
      } catch (error) {
        const errObj: Object = error as Object;
        const errCode: number | undefined = readErrorCode(errObj);
        const errMsg: string | undefined = readErrorMessage(errObj);
        report(errCode ?? 0, classifyTmdbFailure(0, errCode, errMsg));
        try {
          await fs.unlink(part);
        } catch (_) {
          // best-effort cleanup
        }
      } finally {
        task.destroy();
      }
    }
    return undefined;
  } finally {
    releasePosterSlot();
  }
}

/** Downloads and caches a Bangumi or Mikan cover poster locally with mirror fallback and bounded concurrency (max 3, max 5 MB). */
export async function fetchBangumiPoster(posterUrl: string, cacheDir: string): Promise<string | undefined> {
  const trimmed: string = posterUrl.trim();
  if (cacheDir.length === 0 || trimmed.length === 0) return undefined;
  const lower: string = trimmed.toLowerCase();
  const isMikan: boolean = lower.startsWith(`${MIKAN_ORIGIN}/`) || lower.startsWith(`${MIKAN_ALT_ORIGIN}/`);
  let canonicalUrl: string;
  if (isMikan) {
    canonicalUrl = rewriteMikanOrigin(trimmed, MIKAN_ORIGIN);
  } else {
    const canonicalOrigin: string = BANGUMI_IMAGE_ORIGINS[0];
    canonicalUrl = rewriteBangumiHost(trimmed, canonicalOrigin);
    if (!canonicalUrl.toLowerCase().startsWith(`${canonicalOrigin}/`)) return undefined;
  }
  const target: string = `${cacheDir}/posters/bgm_${hashPosterKey(canonicalUrl)}.jpg`;
  try {
    if (await fs.access(target)) return target;
  } catch (_) {
    // not cached yet
  }
  const existing: Promise<string | undefined> | undefined = inFlightPosters.get(target);
  if (existing !== undefined) return existing;
  const task: Promise<string | undefined> = downloadPosterToCache(canonicalUrl, cacheDir, target, isMikan).finally((): void => {
    inFlightPosters.delete(target);
  });
  inFlightPosters.set(target, task);
  return task;
}
