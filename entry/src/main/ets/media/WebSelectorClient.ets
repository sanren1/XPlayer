import { http } from '@kit.NetworkKit';
import { util } from '@kit.ArkTS';
import { recordDiagnostic } from '../diagnostics/DiagnosticLog';
import { normalizeUrlEncoding, resolveRelativeHttpUrl } from './HtmlXPathCore';
import { isPrivateOrLoopbackHost, sanitizeVodHeaders } from './VodModel';

export const DEFAULT_BROWSER_UA: string =
  'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';
const DEFAULT_ACCEPT: string = 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8';
const DEFAULT_ACCEPT_LANGUAGE: string = 'zh-CN,zh;q=0.9,en;q=0.8';
const DEFAULT_TIMEOUT_MS: number = 10000;
const MAX_HTML_BYTES: number = 2 * 1024 * 1024;
const MAX_REDIRECTS: number = 5;
const FORM_CONTENT_TYPE: string = 'application/x-www-form-urlencoded; charset=UTF-8';
const CONTROL_CHAR_RE: RegExp = /[\u0000-\u001F\u007F]/;

export type WebSelectorErrorCode =
  | 'INVALID_URL'
  | 'HTTP_CONFIRM_REQUIRED'
  | 'TIMEOUT'
  | 'CANCELLED'
  | 'HTTP_ERROR'
  | 'NETWORK_ERROR';

export class WebSelectorError extends Error {
  readonly code: WebSelectorErrorCode;
  readonly httpStatus?: number;

  constructor(code: WebSelectorErrorCode, message: string, httpStatus?: number) {
    super(message);
    this.code = code;
    this.httpStatus = httpStatus;
  }
}

export interface WebSelectorFetchOptions {
  readonly method?: 'GET' | 'POST';
  readonly body?: string;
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
    throw new WebSelectorError('INVALID_URL', 'VOD_WEB_INVALID_URL');
  }
  const lower: string = trimmed.toLowerCase();
  let normalized: string = '';
  if (lower.startsWith('http://')) {
    if (!allowHttp) {
      throw new WebSelectorError('HTTP_CONFIRM_REQUIRED', 'VOD_HTTP_CONFIRM_REQUIRED');
    }
    normalized = normalizeUrlEncoding(trimmed);
  } else if (lower.startsWith('https://')) {
    normalized = normalizeUrlEncoding(trimmed);
  } else {
    throw new WebSelectorError('INVALID_URL', 'VOD_WEB_INVALID_URL');
  }
  if (!allowPrivateHost && isPrivateOrLoopbackHost(normalized)) {
    throw new WebSelectorError('INVALID_URL', 'VOD_WEB_INVALID_URL');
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

function buildRequestHeaders(
  rawHeaders: Record<string, string> | undefined,
  method: 'GET' | 'POST'
): Record<string, string> {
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
  if (method === 'POST') {
    sanitized['Content-Type'] = FORM_CONTENT_TYPE;
  }
  return sanitized;
}

export async function fetchHtml(url: string, options?: WebSelectorFetchOptions): Promise<string> {
  const shouldCancel: (() => boolean) | undefined = options?.shouldCancel;
  const registerCancel: ((cancel: () => void) => () => void) | undefined = options?.registerCancel;
  if (shouldCancel !== undefined && shouldCancel()) {
    throw new WebSelectorError('CANCELLED', 'VOD_WEB_CANCELLED');
  }
  const allowHttp: boolean = options?.allowHttp === true;
  const allowPrivateHost: boolean = options?.allowPrivateHost === true;
  let currentUrl: string = validateTargetUrl(url, allowHttp, allowPrivateHost);
  let method: 'GET' | 'POST' = options?.method === 'POST' ? 'POST' : 'GET';
  let body: string | undefined = method === 'POST' ? options?.body : undefined;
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
        throw new WebSelectorError('CANCELLED', 'VOD_WEB_CANCELLED');
      }
      const remainingMs: number = deadlineMs - Date.now();
      if (remainingMs <= 0) {
        throw new Error('VOD_WEB_TIMEOUT');
      }
      const headers: Record<string, string> = buildRequestHeaders(options?.headers, method);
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
          rejectCancel(new Error('VOD_WEB_CANCELLED'));
        }
      };
      try {
        const timedOut: Promise<http.HttpResponse> = new Promise<http.HttpResponse>(
          (_resolve, reject): void => {
            timer = setTimeout((): void => reject(new Error('VOD_WEB_TIMEOUT')), remainingMs);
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
          method: method === 'POST' ? http.RequestMethod.POST : http.RequestMethod.GET,
          header: headers as Object,
          expectDataType: http.HttpDataType.STRING,
          connectTimeout: remainingMs,
          readTimeout: remainingMs,
          maxRedirects: 0,
          maxLimit: MAX_HTML_BYTES,
          usingCache: false,
          usingProxy: true
        };
        if (method === 'POST' && body !== undefined) {
          reqOptions.extraData = body;
        }
        if (shouldCancel !== undefined && shouldCancel()) {
          throw new WebSelectorError('CANCELLED', 'VOD_WEB_CANCELLED');
        }

        const requestPromise: Promise<http.HttpResponse> = request.request(currentUrl, reqOptions);
        requestPromise.catch((): void => {});
        const response: http.HttpResponse = await Promise.race([
          requestPromise,
          timedOut,
          cancelled
        ]);
        if (shouldCancel !== undefined && shouldCancel()) {
          throw new WebSelectorError('CANCELLED', 'VOD_WEB_CANCELLED');
        }

        const statusCode: number = response.responseCode;
        if (isRedirectStatus(statusCode)) {
          const location: string | undefined = getHeaderIgnoreCase(response.header, 'location');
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
              throw new WebSelectorError('HTTP_ERROR', 'VOD_WEB_HTTP_ERROR', statusCode);
            }
            const resolvedNext: string = resolveRelativeHttpUrl(currentUrl, location);
            if (resolvedNext.length === 0) {
              throw new WebSelectorError('INVALID_URL', 'VOD_WEB_INVALID_URL');
            }
            currentUrl = validateTargetUrl(resolvedNext, allowHttp, allowPrivateHost);
            if (statusCode === 303) {
              method = 'GET';
              body = undefined;
            }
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
          throw new WebSelectorError('HTTP_ERROR', 'VOD_WEB_HTTP_ERROR', statusCode);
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
    throw new WebSelectorError('HTTP_ERROR', 'VOD_WEB_HTTP_ERROR');
  } catch (err) {
    if (err instanceof WebSelectorError) {
      throw err;
    }
    const msg: string = err instanceof Error ? err.message : '';
    if (msg === 'VOD_WEB_CANCELLED') {
      throw new WebSelectorError('CANCELLED', 'VOD_WEB_CANCELLED');
    }
    if (msg === 'VOD_WEB_HTTP_ERROR' || msg === 'VOD_HTTP_CONFIRM_REQUIRED' || msg === 'VOD_WEB_INVALID_URL') {
      const code: WebSelectorErrorCode = msg === 'VOD_HTTP_CONFIRM_REQUIRED'
        ? 'HTTP_CONFIRM_REQUIRED'
        : msg === 'VOD_WEB_INVALID_URL' ? 'INVALID_URL' : 'HTTP_ERROR';
      throw new WebSelectorError(code, msg);
    }
    const isTimeout: boolean = msg === 'VOD_WEB_TIMEOUT';
    recordDiagnostic({
      level: 'warn',
      category: 'network',
      eventCode: 'NETWORK_ERROR',
      state: 'error',
      reasonCode: isTimeout ? 'timeout' : 'http'
    });
    throw isTimeout
      ? new WebSelectorError('TIMEOUT', 'VOD_WEB_TIMEOUT')
      : new WebSelectorError('NETWORK_ERROR', 'VOD_WEB_HTTP_ERROR');
  }
}

export class WebSelectorClient {
  static fetchHtml(url: string, options?: WebSelectorFetchOptions): Promise<string> {
    return fetchHtml(url, options);
  }
}
