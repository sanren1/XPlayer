import { http } from '@kit.NetworkKit';
import { sanitizeBtTrackerUrl } from './TrackerListModel';

const BT_TIMEOUT_MS: number = 8000;

export async function fetchBtHttp(url: string, type: http.HttpDataType, maxLimit: number): Promise<string | ArrayBuffer> {
  if (sanitizeBtTrackerUrl(url, '').length === 0) throw new Error('BT_INVALID_URL');
  const request: http.HttpRequest = http.createHttp();
  let timer: number = -1;
  try {
    const timedOut: Promise<http.HttpResponse> = new Promise<http.HttpResponse>(
      (_resolve, reject): void => { timer = setTimeout((): void => reject(new Error('BT_HTTP_TIMEOUT')), BT_TIMEOUT_MS); });
    const response: http.HttpResponse = await Promise.race([request.request(url, {
      method: http.RequestMethod.GET, expectDataType: type, connectTimeout: BT_TIMEOUT_MS,
      readTimeout: BT_TIMEOUT_MS, maxRedirects: 0, maxLimit, usingCache: false, usingProxy: true
    }), timedOut]);
    if (response.responseCode !== 200 || (typeof response.result !== 'string' && !(response.result instanceof ArrayBuffer))) {
      throw new Error('BT_HTTP_FAILED');
    }
    return response.result;
  } finally {
    if (timer >= 0) clearTimeout(timer);
    request.destroy();
  }
}
