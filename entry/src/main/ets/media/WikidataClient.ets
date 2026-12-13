import http from '@ohos.net.http';
import { BusinessError } from '@kit.BasicServicesKit';
import { recordDiagnostic } from '../diagnostics/DiagnosticLog';
import { TmdbErrorCategory, TmdbKind, classifyTmdbFailure } from './TmdbModel';
import {
  WikidataExternalIds,
  parseWikidataSearchIds,
  pickWikidataExternalIds,
  wikidataEntitiesUrl,
  wikidataSearchUrl
} from './WikidataModel';

const WIKIDATA_TIMEOUT_MS: number = 7000;
const WIKIDATA_USER_AGENT: string = 'XPlayer/1.0.1 (HarmonyOS)';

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

async function getJson(url: string): Promise<string | undefined> {
  const task: http.HttpRequest = http.createHttp();
  try {
    const headers: Record<string, string> = {
      'Accept': 'application/json',
      'User-Agent': WIKIDATA_USER_AGENT
    };
    const response: http.HttpResponse = await task.request(url, {
      method: http.RequestMethod.GET,
      expectDataType: http.HttpDataType.STRING,
      header: headers as Object,
      usingCache: false,
      connectTimeout: WIKIDATA_TIMEOUT_MS,
      readTimeout: WIKIDATA_TIMEOUT_MS,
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

/** Resolves a media title to stable IMDb / TMDB IDs via Wikidata only when a unique entity matches type, title, and year. */
export async function lookupWikidataExternalIds(
  query: string,
  kind: TmdbKind,
  year?: number
): Promise<WikidataExternalIds | undefined> {
  const cleaned: string = query.trim();
  if (cleaned.length < 2) return undefined;
  const searchBody: string | undefined = await getJson(wikidataSearchUrl(cleaned));
  if (searchBody === undefined) return undefined;
  const qids: Array<string> = parseWikidataSearchIds(searchBody);
  if (qids.length === 0) return undefined;
  const entitiesBody: string | undefined = await getJson(wikidataEntitiesUrl(qids));
  if (entitiesBody === undefined) return undefined;
  return pickWikidataExternalIds(entitiesBody, cleaned, kind, year);
}
