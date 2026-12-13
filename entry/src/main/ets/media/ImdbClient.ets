import http from '@ohos.net.http';
import { BusinessError } from '@kit.BasicServicesKit';
import { recordDiagnostic } from '../diagnostics/DiagnosticLog';
import { TmdbErrorCategory, TmdbKind, classifyTmdbFailure } from './TmdbModel';
import {
  IMDB_GRAPHQL_URL,
  ImdbRatingsResult,
  buildImdbRatingBody,
  buildImdbSeasonEpisodesBody,
  cinemetaMetaUrl,
  parseCinemetaImdbRatings,
  parseImdbAggregateRating,
  parseImdbSeasonAverage
} from './ImdbModel';

const IMDB_TIMEOUT_MS: number = 7000;
const IMDB_USER_AGENT: string = 'XPlayer/1.0.0 (HarmonyOS)';
const IMDB_ID_RE: RegExp = /^tt\d{5,12}$/;

let imdbCircuitOpen: boolean = false;

export function isImdbCircuitOpen(): boolean {
  return imdbCircuitOpen;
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

async function queryImdbGraphql(body: string): Promise<string | undefined> {
  if (imdbCircuitOpen) return undefined;
  const task: http.HttpRequest = http.createHttp();
  try {
    const headers: Record<string, string> = {
      'Content-Type': 'application/json',
      'Accept': 'application/json',
      'Origin': 'https://www.imdb.com',
      'Referer': 'https://www.imdb.com/',
      'User-Agent': IMDB_USER_AGENT
    };
    const response: http.HttpResponse = await task.request(IMDB_GRAPHQL_URL, {
      method: http.RequestMethod.POST,
      expectDataType: http.HttpDataType.STRING,
      header: headers as Object,
      extraData: body,
      usingCache: false,
      connectTimeout: IMDB_TIMEOUT_MS,
      readTimeout: IMDB_TIMEOUT_MS,
      maxRedirects: 0
    });
    const rawStatus: number = Number(response.responseCode);
    const status: number = Number.isSafeInteger(rawStatus) && rawStatus > 0 ? rawStatus : 0;
    if (status === 403 || status === 429) {
      imdbCircuitOpen = true;
      report(status, 'http');
      return undefined;
    }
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

async function queryCinemetaMeta(kind: TmdbKind, imdbId: string): Promise<string | undefined> {
  const task: http.HttpRequest = http.createHttp();
  try {
    const headers: Record<string, string> = {
      'Accept': 'application/json',
      'User-Agent': IMDB_USER_AGENT
    };
    const response: http.HttpResponse = await task.request(cinemetaMetaUrl(kind, imdbId), {
      method: http.RequestMethod.GET,
      expectDataType: http.HttpDataType.STRING,
      header: headers as Object,
      usingCache: false,
      connectTimeout: IMDB_TIMEOUT_MS,
      readTimeout: IMDB_TIMEOUT_MS,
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

/** Fetches overall IMDb rating plus all season averages via Cinemeta first, falling back to IMDb GraphQL. */
export async function fetchImdbRatings(kind: TmdbKind, imdbId: string): Promise<ImdbRatingsResult | undefined> {
  const cleaned: string = imdbId.trim();
  if (!IMDB_ID_RE.test(cleaned)) return undefined;
  const rawCinemeta: string | undefined = await queryCinemetaMeta(kind, cleaned);
  if (rawCinemeta !== undefined) {
    const parsed: ImdbRatingsResult | undefined = parseCinemetaImdbRatings(rawCinemeta);
    if (parsed !== undefined) return parsed;
  }
  const graphqlRating: number | undefined = await fetchImdbRating(cleaned);
  return graphqlRating !== undefined ? { imdb: graphqlRating } : undefined;
}

/** Fetches overall IMDb aggregate rating (0–10) for a verified IMDb ID. */
export async function fetchImdbRating(imdbId: string): Promise<number | undefined> {
  const cleaned: string = imdbId.trim();
  if (!IMDB_ID_RE.test(cleaned)) return undefined;
  const raw: string | undefined = await queryImdbGraphql(buildImdbRatingBody(cleaned));
  return raw === undefined ? undefined : parseImdbAggregateRating(raw);
}

/** Fetches average IMDb rating across rated episodes in a single season. */
export async function fetchImdbSeasonRating(imdbId: string, seasonNumber: number): Promise<number | undefined> {
  const cleaned: string = imdbId.trim();
  if (!IMDB_ID_RE.test(cleaned) || !Number.isInteger(seasonNumber) || seasonNumber < 0) return undefined;
  const raw: string | undefined = await queryImdbGraphql(buildImdbSeasonEpisodesBody(cleaned, seasonNumber));
  return raw === undefined ? undefined : parseImdbSeasonAverage(raw);
}
