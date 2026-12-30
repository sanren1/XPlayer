import { http } from '@kit.NetworkKit';
import { util } from '@kit.ArkTS';
import { recordDiagnostic } from '../diagnostics/DiagnosticLog';
import { normalizeUrlEncoding, resolveRelativeHttpUrl } from './HtmlXPathCore';
import {
  ParsedMacCmsWork,
  buildMacCmsDetailUrl,
  buildMacCmsSearchUrl,
  parseMacCmsDetailResponse,
  parseMacCmsSearchResponse
} from './MacCmsModel';
import { isPrivateOrLoopbackHost, sanitizeVodHeaders } from './VodModel';
import { DEFAULT_BROWSER_UA } from './WebSelectorClient';

const DEFAULT_ACCEPT: string = 'application/json,text/plain,*/*;q=0.8';
const DEFAULT_ACCEPT_LANGUAGE: string = 'zh-CN,zh;q=0.9,en;q=0.8';
const DEFAULT_TIMEOUT_MS: number = 8000;
const MAX_JSON_BYTES: number = 2 * 1024 * 1024;
const MAX_REDIRECTS: number = 5;
const CONTROL_CHAR_RE: RegExp = /[\u0000-\u001F\u007F]/;

export type MacCmsErrorCode =
  | 'INVALID_URL'
  | 'HTTP_CONFIRM_REQUIRED'
  | 'TIMEOUT'
  | 'CANCELLED'
  | 'HTTP_ERROR'
  | 'NETWORK_ERROR';

export class MacCmsError extends Error {
  readonly code: MacCmsErrorCode;
  readonly httpStatus?: number;

  constructor(code: MacCmsErrorCode, message: string, httpStatus?: number) {
    super(message);
    this.code = code;
    this.httpStatus = httpStatus;
  }
}

export interface MacCmsFetchOptions {
  readonly headers?: Record<string, string>;
  readonly allowHttp?: boolean;
  readonly allowPrivateHost?: boolean;
  readonly timeoutMs?: number;
  readonly shouldCancel?: () => boolean;
  readonly registerCancel?: (cancel: () => void) => () => void;
}

function validateTargetUrl(rawUrl: string, allowHttp: boolean, allowPrivateHost: boolean): string {
  const trimmed: string = rawUrl.trim();
  if (trimmed.length === 0 || CONTROL_CHAR_RE.test(trimmed)) {
    throw new MacCmsError('INVALID_URL', 'VOD_MACCMS_INVALID_URL');
  }
  const lower: string = trimmed.toLowerCase();
  let normalized: string = '';
  if (lower.startsWith('http://')) {
    if (!allowHttp) {
      throw new MacCmsError('HTTP_CONFIRM_REQUIRED', 'VOD_HTTP_CONFIRM_REQUIRED');
    }
    normalized = normalizeUrlEncoding(trimmed);
  } else if (lower.startsWith('https://')) {
    normalized = normalizeUrlEncoding(trimmed);
  } else {
    throw new MacCmsError('INVALID_URL', 'VOD_MACCMS_INVALID_URL');
  }
  if (!allowPrivateHost && isPrivateOrLoopbackHost(normalized)) {
    throw new MacCmsError('INVALID_URL', 'VOD_MACCMS_INVALID_URL');
  }
  return normalized;
}

function isRedirectStatus(statusCode: number): boolean {
  return statusCode === 301 || statusCode === 302 || statusCode === 303 ||
    statusCode === 307 || statusCode === 308;
}

function getHeaderIgnoreCase(rawHeader: Object | undefined, nameLower: string): string | undefined {
  if (rawHeader === undefined || rawHeader === null || typeof rawHeader !== 'object') return undefined;
  const rec: Record<string, Object> = rawHeader as Record<string, Object>;
  const keys: Array<string> = Object.keys(rec);
  for (let i: number = 0; i < keys.length; i++) {
    if (keys[i].toLowerCase() === nameLower) {
      const val: Object = rec[keys[i]];
      if (typeof val === 'string') return val.trim();
      if (Array.isArray(val) && val.length > 0 && typeof val[0] === 'string') {
        return (val[0] as string).trim();
      }
    }
  }
  return undefined;
}

function decodeResponseBody(result: string | Object | ArrayBuffer): string {
  if (typeof result === 'string') {
    return result;
  }
  if (result instanceof ArrayBuffer) {
    const decoder: util.TextDecoder = util.TextDecoder.create('utf-8', { ignoreBOM: true });
    return decoder.decodeToString(new Uint8Array(result));
  }
  return '';
}

function hasHeaderIgnoreCase(headers: Record<string, string>, nameLower: string): boolean {
  const keys: Array<string> = Object.keys(headers);
  for (let i: number = 0; i < keys.length; i++) {
    if (keys[i].toLowerCase() === nameLower) {
      return true;
    }
  }
  return false;
}

function buildRequestHeaders(rawHeaders: Record<string, string> | undefined): Record<string, string> {
  const sanitized: Record<string, string> = sanitizeVodHeaders(rawHeaders) ?? {};
  if (!hasHeaderIgnoreCase(sanitized, 'user-agent')) {
    sanitized['User-Agent'] = DEFAULT_BROWSER_UA;
  }
  if (!hasHeaderIgnoreCase(sanitized, 'accept')) {
    sanitized['Accept'] = DEFAULT_ACCEPT;
  }
  if (!hasHeaderIgnoreCase(sanitized, 'accept-language')) {
    sanitized['Accept-Language'] = DEFAULT_ACCEPT_LANGUAGE;
  }
  return sanitized;
}

export async function fetchMacCmsJson(url: string, options?: MacCmsFetchOptions): Promise<string> {
  const shouldCancel: (() => boolean) | undefined = options?.shouldCancel;
  const registerCancel: ((cancel: () => void) => () => void) | undefined = options?.registerCancel;
  if (shouldCancel !== undefined && shouldCancel()) {
    throw new MacCmsError('CANCELLED', 'VOD_MACCMS_CANCELLED');
  }
  const allowHttp: boolean = options?.allowHttp === true;
  const allowPrivateHost: boolean = options?.allowPrivateHost === true;
  let currentUrl: string = validateTargetUrl(url, allowHttp, allowPrivateHost);
  const timeoutMs: number = options?.timeoutMs !== undefined && options.timeoutMs > 0
    ? Math.floor(options.timeoutMs)
    : DEFAULT_TIMEOUT_MS;
  const deadlineMs: number = Date.now() + timeoutMs;

  recordDiagnostic({
    level: 'info',
    category: 'network',
    eventCode: 'NETWORK_REQUEST',
    state: 'pending',
    reasonCode: 'http'
  });

  try {
    for (let redirectCount: number = 0; redirectCount <= MAX_REDIRECTS; redirectCount++) {
      if (shouldCancel !== undefined && shouldCancel()) {
        throw new MacCmsError('CANCELLED', 'VOD_MACCMS_CANCELLED');
      }
      const remainingMs: number = deadlineMs - Date.now();
      if (remainingMs <= 0) {
        throw new Error('VOD_MACCMS_TIMEOUT');
      }
      const headers: Record<string, string> = buildRequestHeaders(options?.headers);
      const request: http.HttpRequest = http.createHttp();
      let timer: number = -1;
      let destroyed: boolean = false;
      let rejectCancel: ((err: Error) => void) | undefined = undefined;
      let unregisterCancel: (() => void) | undefined = undefined;
      const destroyOnce = (): void => {
        if (destroyed) return;
        destroyed = true;
        request.destroy();
      };
      const cancelRequest = (): void => {
        destroyOnce();
        if (rejectCancel !== undefined) {
          rejectCancel(new Error('VOD_MACCMS_CANCELLED'));
        }
      };
      try {
        const timedOut: Promise<http.HttpResponse> = new Promise<http.HttpResponse>(
          (_resolve, reject): void => {
            timer = setTimeout((): void => reject(new Error('VOD_MACCMS_TIMEOUT')), remainingMs);
          }
        );
        const cancelled: Promise<http.HttpResponse> = new Promise<http.HttpResponse>(
          (_resolve, reject): void => {
            rejectCancel = (err: Error): void => reject(err);
          }
        );
        if (registerCancel !== undefined) {
          unregisterCancel = registerCancel(cancelRequest);
        }
        const reqOptions: http.HttpRequestOptions = {
          method: http.RequestMethod.GET,
          header: headers as Object,
          expectDataType: http.HttpDataType.STRING,
          connectTimeout: remainingMs,
          readTimeout: remainingMs,
          maxRedirects: 0,
          maxLimit: MAX_JSON_BYTES,
          usingCache: false,
          usingProxy: true
        };
        if (shouldCancel !== undefined && shouldCancel()) {
          throw new MacCmsError('CANCELLED', 'VOD_MACCMS_CANCELLED');
        }

        const requestPromise: Promise<http.HttpResponse> = request.request(currentUrl, reqOptions);
        requestPromise.catch((): void => {});
        const response: http.HttpResponse = await Promise.race([
          requestPromise,
          timedOut,
          cancelled
        ]);
        if (shouldCancel !== undefined && shouldCancel()) {
          throw new MacCmsError('CANCELLED', 'VOD_MACCMS_CANCELLED');
        }

        const statusCode: number = response.responseCode;
        if (isRedirectStatus(statusCode)) {
          const location: string | undefined = getHeaderIgnoreCase(response.header as Object | undefined, 'location');
          if (location !== undefined && location.length > 0) {
            if (redirectCount >= MAX_REDIRECTS) {
              recordDiagnostic({
                level: 'warn',
                category: 'network',
                eventCode: 'NETWORK_RESULT',
                platformCode: statusCode,
                state: 'error',
                reasonCode: 'http'
              });
              throw new MacCmsError('HTTP_ERROR', 'VOD_MACCMS_HTTP_ERROR', statusCode);
            }
            const resolvedNext: string = resolveRelativeHttpUrl(currentUrl, location);
            if (resolvedNext.length === 0) {
              throw new MacCmsError('INVALID_URL', 'VOD_MACCMS_INVALID_URL');
            }
            currentUrl = validateTargetUrl(resolvedNext, allowHttp, allowPrivateHost);
            continue;
          }
        }

        const isOk: boolean = statusCode >= 200 && statusCode < 300;
        recordDiagnostic({
          level: isOk ? 'info' : 'warn',
          category: 'network',
          eventCode: 'NETWORK_RESULT',
          platformCode: statusCode,
          state: isOk ? 'success' : 'error',
          reasonCode: 'http'
        });

        if (!isOk) {
          throw new MacCmsError('HTTP_ERROR', 'VOD_MACCMS_HTTP_ERROR', statusCode);
        }
        return decodeResponseBody(response.result);
      } finally {
        if (unregisterCancel !== undefined) {
          unregisterCancel();
        }
        if (timer >= 0) clearTimeout(timer);
        destroyOnce();
      }
    }
    throw new MacCmsError('HTTP_ERROR', 'VOD_MACCMS_HTTP_ERROR');
  } catch (err) {
    if (err instanceof MacCmsError) {
      throw err;
    }
    const msg: string = err instanceof Error ? err.message : '';
    if (msg === 'VOD_MACCMS_CANCELLED') {
      throw new MacCmsError('CANCELLED', 'VOD_MACCMS_CANCELLED');
    }
    if (msg === 'VOD_HTTP_CONFIRM_REQUIRED') {
      throw new MacCmsError('HTTP_CONFIRM_REQUIRED', msg);
    }
    if (msg === 'VOD_MACCMS_INVALID_URL') {
      throw new MacCmsError('INVALID_URL', msg);
    }
    const isTimeout: boolean = msg === 'VOD_MACCMS_TIMEOUT';
    recordDiagnostic({
      level: 'warn',
      category: 'network',
      eventCode: 'NETWORK_ERROR',
      state: 'error',
      reasonCode: isTimeout ? 'timeout' : 'http'
    });
    throw isTimeout
      ? new MacCmsError('TIMEOUT', 'VOD_MACCMS_TIMEOUT')
      : new MacCmsError('NETWORK_ERROR', 'VOD_MACCMS_HTTP_ERROR');
  }
}

function pickDetailWork(works: ReadonlyArray<ParsedMacCmsWork>, vodId: string): ParsedMacCmsWork | undefined {
  if (works.length === 0) return undefined;
  const target: string = vodId.trim();
  for (let i: number = 0; i < works.length; i++) {
    if (works[i].vodId === target) return works[i];
  }
  return works[0];
}

export class MacCmsClient {
  static async searchVod(
    apiUrl: string,
    keyword: string,
    options?: MacCmsFetchOptions
  ): Promise<Array<ParsedMacCmsWork>> {
    const searchUrl: string | undefined = buildMacCmsSearchUrl(apiUrl, keyword);
    if (searchUrl === undefined) {
      throw new MacCmsError('INVALID_URL', 'VOD_MACCMS_INVALID_URL');
    }
    const raw: string = await fetchMacCmsJson(searchUrl, options);
    return parseMacCmsSearchResponse(raw, apiUrl);
  }

  static async fetchVodDetail(
    apiUrl: string,
    vodId: string,
    options?: MacCmsFetchOptions
  ): Promise<ParsedMacCmsWork | undefined> {
    const primaryUrl: string | undefined = buildMacCmsDetailUrl(apiUrl, vodId, 'videolist');
    if (primaryUrl === undefined) {
      throw new MacCmsError('INVALID_URL', 'VOD_MACCMS_INVALID_URL');
    }
    let primaryWork: ParsedMacCmsWork | undefined = undefined;
    try {
      const primaryRaw: string = await fetchMacCmsJson(primaryUrl, options);
      primaryWork = pickDetailWork(parseMacCmsDetailResponse(primaryRaw, apiUrl), vodId);
      if (primaryWork !== undefined && primaryWork.playUrl.trim().length > 0) {
        return primaryWork;
      }
    } catch (err) {
      if (err instanceof MacCmsError &&
        (err.code === 'HTTP_CONFIRM_REQUIRED' || err.code === 'CANCELLED' || err.code === 'TIMEOUT')) {
        throw err;
      }
    }

    const fallbackUrl: string | undefined = buildMacCmsDetailUrl(apiUrl, vodId, 'detail');
    if (fallbackUrl === undefined) return primaryWork;
    const fallbackRaw: string = await fetchMacCmsJson(fallbackUrl, options);
    const fallbackWork: ParsedMacCmsWork | undefined = pickDetailWork(parseMacCmsDetailResponse(fallbackRaw, apiUrl), vodId);
    if (fallbackWork !== undefined && fallbackWork.playUrl.trim().length > 0) {
      return fallbackWork;
    }
    return fallbackWork ?? primaryWork;
  }
}
