import http from '@ohos.net.http';
import { BusinessError } from '@kit.BasicServicesKit';
import { recordDiagnostic } from '../diagnostics/DiagnosticLog';
import { TmdbErrorCategory, classifyTmdbFailure } from './TmdbModel';
import { ANILIST_GRAPHQL_URL, AniListMatchResult, buildAniListSearchBody, pickAniListMatch } from './AniListModel';

const ANILIST_TIMEOUT_MS: number = 7000;
const ANILIST_USER_AGENT: string = 'XPlayer/1.0.0 (HarmonyOS)';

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

async function queryAniListRaw(keyword: string): Promise<string | undefined> {
  const cleaned: string = keyword.trim();
  if (cleaned.length < 2) return undefined;
  const task: http.HttpRequest = http.createHttp();
  try {
    const headers: Record<string, string> = {
      'Content-Type': 'application/json',
      'Accept': 'application/json',
      'User-Agent': ANILIST_USER_AGENT
    };
    const response: http.HttpResponse = await task.request(ANILIST_GRAPHQL_URL, {
      method: http.RequestMethod.POST,
      expectDataType: http.HttpDataType.STRING,
      header: headers as Object,
      extraData: buildAniListSearchBody(cleaned),
      usingCache: false,
      connectTimeout: ANILIST_TIMEOUT_MS,
      readTimeout: ANILIST_TIMEOUT_MS,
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

/** Searches AniList anime by candidate titles (at most 2 queries) for alias bridging, fallback cover, or series rating. */
export async function searchAniList(
  titles: ReadonlyArray<string>,
  year?: number,
  strict: boolean = false
): Promise<AniListMatchResult | undefined> {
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
  for (const q of queries) {
    const body: string | undefined = await queryAniListRaw(q);
    if (body === undefined) continue;
    const hit: AniListMatchResult | undefined = pickAniListMatch(body, titles, year, strict);
    if (hit !== undefined) return hit;
  }
  return undefined;
}
