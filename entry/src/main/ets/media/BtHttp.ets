import { http } from '@kit.NetworkKit';
import { sanitizeBtTrackerUrl } from './TrackerListModel';

const BT_TIMEOUT_MS: number = 8000;

export async function fetchBtHttp(
  url: string,
  type: http.HttpDataType,
  maxLimit: number,
  timeoutMs: number = BT_TIMEOUT_MS,
  headers?: Record<string, string>
): Promise<string | ArrayBuffer> {
  if (sanitizeBtTrackerUrl(url, '').length === 0) throw new Error('BT_INVALID_URL');
  const request: http.HttpRequest = http.createHttp();
  let timer: number = -1;
  try {
    const timedOut: Promise<http.HttpResponse> = new Promise<http.HttpResponse>(
      (_resolve, reject): void => { timer = setTimeout((): void => reject(new Error('BT_HTTP_TIMEOUT')), timeoutMs); });
    const options: http.HttpRequestOptions = headers !== undefined && Object.keys(headers).length > 0
      ? {
          method: http.RequestMethod.GET,
          header: headers as Object,
          expectDataType: type,
          connectTimeout: timeoutMs,
          readTimeout: timeoutMs,
          maxRedirects: 0,
          maxLimit,
          usingCache: false,
          usingProxy: true
        }
      : {
          method: http.RequestMethod.GET,
          expectDataType: type,
          connectTimeout: timeoutMs,
          readTimeout: timeoutMs,
          maxRedirects: 0,
          maxLimit,
          usingCache: false,
          usingProxy: true
        };
    const response: http.HttpResponse = await Promise.race([request.request(url, options), timedOut]);
    if (response.responseCode !== 200 || (typeof response.result !== 'string' && !(response.result instanceof ArrayBuffer))) {
      throw new Error('BT_HTTP_FAILED');
    }
    return response.result;
  } finally {
    if (timer >= 0) clearTimeout(timer);
    request.destroy();
  }
}

export async function fetchBtHttpPost(url: string, body: string, maxLimit: number): Promise<string> {
  if (sanitizeBtTrackerUrl(url, '').length === 0) throw new Error('BT_INVALID_URL');
  const request: http.HttpRequest = http.createHttp();
  let timer: number = -1;
  try {
    const timedOut: Promise<http.HttpResponse> = new Promise<http.HttpResponse>(
      (_resolve, reject): void => { timer = setTimeout((): void => reject(new Error('BT_HTTP_TIMEOUT')), BT_TIMEOUT_MS); });
    const headers: Record<string, string> = { 'Content-Type': 'application/json' };
    const response: http.HttpResponse = await Promise.race([request.request(url, {
      method: http.RequestMethod.POST,
      header: headers as Object,
      extraData: body,
      expectDataType: http.HttpDataType.STRING,
      connectTimeout: BT_TIMEOUT_MS,
      readTimeout: BT_TIMEOUT_MS,
      maxRedirects: 0,
      maxLimit,
      usingCache: false,
      usingProxy: true
    }), timedOut]);
    if (response.responseCode !== 200 || typeof response.result !== 'string') {
      throw new Error('BT_HTTP_FAILED');
    }
    return response.result;
  } finally {
    if (timer >= 0) clearTimeout(timer);
    request.destroy();
  }
}
