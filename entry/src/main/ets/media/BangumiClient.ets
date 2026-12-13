import http from '@ohos.net.http';
import { BusinessError } from '@kit.BasicServicesKit';
import { recordDiagnostic } from '../diagnostics/DiagnosticLog';
import { TmdbErrorCategory, classifyTmdbFailure } from './TmdbModel';
import { BangumiSubjectResult, pickBangumiHint, pickBangumiStrictRating } from './BangumiModel';

const BANGUMI_SEARCH_URL: string = 'https://api.bgm.tv/v0/search/subjects?limit=5';
const BANGUMI_TIMEOUT_MS: number = 8000;
const BANGUMI_USER_AGENT: string = 'XPlayer/1.0.1 (HarmonyOS)';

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

async function queryBangumiRaw(keyword: string, subjectTypes: Array<number>): Promise<string | undefined> {
  const cleaned: string = keyword.trim();
  if (cleaned.length < 2) return undefined;
  const task: http.HttpRequest = http.createHttp();
  try {
    const payload: BangumiSearchBody = { keyword: cleaned, sort: 'rank', filter: { type: subjectTypes } };
    const headers: Record<string, string> = {
      'Content-Type': 'application/json',
      'User-Agent': BANGUMI_USER_AGENT
    };
    const response: http.HttpResponse = await task.request(BANGUMI_SEARCH_URL, {
      method: http.RequestMethod.POST,
      expectDataType: http.HttpDataType.STRING,
      header: headers as Object,
      extraData: JSON.stringify(payload),
      usingCache: false,
      connectTimeout: BANGUMI_TIMEOUT_MS,
      readTimeout: BANGUMI_TIMEOUT_MS,
      maxRedirects: 0
    });
    const rawStatus: number = Number(response.responseCode);
    const status: number = Number.isSafeInteger(rawStatus) && rawStatus > 0 ? rawStatus : 0;
    if (status !== 200 || typeof response.result !== 'string') {
      report(status, classifyTmdbFailure(status));
      return undefined;
    }
    report(status);
    return response.result;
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
