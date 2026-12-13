import http from '@ohos.net.http';
import { fileIo as fs } from '@kit.CoreFileKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { util } from '@kit.ArkTS';
import { WebDavCoreError } from './WebDavCore';
import {
  WebDavHttpTransport,
  WebDavTransportOptions,
  WebDavTransportResponse,
  WebDavNetworkSource,
  WebDavAuthenticationType
} from './WebDavNetworkSource';
import { recordDiagnostic } from '../diagnostics/DiagnosticLogModel';

/** Platform transport only. It never logs or exposes the platform error text. */
export class SystemWebDavHttpTransport implements WebDavHttpTransport {
  private buildRequestOptions(options: WebDavTransportOptions): http.HttpRequestOptions {
    // Basic auth goes out preemptively: the platform's 401-challenge retry failed on device (2300999) against OpenList.
    const preemptive: boolean = options.credentials !== undefined &&
      (options.credentials.authenticationType ?? 'basic') === 'basic';
    const headers: Record<string, string> = {};
    const given: Record<string, string> = options.headers as Record<string, string>;
    for (const key of Object.keys(given)) headers[key] = given[key];
    if (preemptive && options.credentials !== undefined) {
      headers['Authorization'] = `Basic ${basicToken(options.credentials.username, options.credentials.password)}`;
    }
    return {
      method: options.request.method === 'DELETE' ? http.RequestMethod.DELETE : http.RequestMethod.GET,
      customMethod: options.request.method === 'PROPFIND' ? 'PROPFIND' : undefined,
      expectDataType: options.expected === 'text' ? http.HttpDataType.STRING : http.HttpDataType.ARRAY_BUFFER,
      header: headers as Object,
      usingCache: false,
      connectTimeout: options.connectTimeoutMs,
      readTimeout: options.readTimeoutMs,
      maxRedirects: options.maxRedirects,
      remoteValidation: options.remoteValidation,
      serverAuthentication: options.credentials === undefined || preemptive ? undefined : {
        credential: {
          username: options.credentials.username,
          password: options.credentials.password
        },
        authenticationType: options.credentials.authenticationType
      }
    };
  }

  async request(url: string, options: WebDavTransportOptions): Promise<WebDavTransportResponse> {
    recordDiagnostic({ level: 'debug', category: 'network', eventCode: 'NETWORK_REQUEST', protocol: 'webdav', state: 'pending' });
    const task: http.HttpRequest = http.createHttp();
    try {
      const requestOptions: http.HttpRequestOptions = this.buildRequestOptions(options);
      const response: http.HttpResponse = await task.request(url, requestOptions);
      recordDiagnostic({ level: 'debug', category: 'network', eventCode: 'NETWORK_RESULT', protocol: 'webdav',
        state: 'success', platformCode: Number(response.responseCode) });
      if (options.request.method === 'DELETE') {
        return { status: Number(response.responseCode), headers: normalizeHeaders(response.header), body: '' };
      }
      if (options.expected === 'text' && typeof response.result === 'string') {
        return { status: Number(response.responseCode), headers: normalizeHeaders(response.header), body: response.result };
      }
      if (options.expected === 'bytes' && response.result instanceof ArrayBuffer) {
        return { status: Number(response.responseCode), headers: normalizeHeaders(response.header), body: response.result };
      }
      throw new WebDavCoreError('TRANSPORT_FAILED', 'response');
    } catch (error) {
      if (error instanceof WebDavCoreError) throw error;
      // Numeric platform code only (e.g. 2300006 resolve failure); never the error text, URL or credentials.
      const code: number = Number((error as BusinessError).code);
      recordDiagnostic({ level: 'warn', category: 'network', eventCode: 'NETWORK_ERROR', protocol: 'webdav', state: 'error',
        platformCode: Number.isFinite(code) ? code : -1 });
      throw new WebDavCoreError('TRANSPORT_FAILED', 'http');
    } finally {
      try {
        task.destroy();
        recordDiagnostic({ level: 'debug', category: 'network', eventCode: 'NETWORK_CLOSE', protocol: 'webdav' });
      } catch (_) {
        // The request has already completed; do not replace the stable error surface.
      }
    }
  }

  async downloadToFd(url: string, options: WebDavTransportOptions, fd: number,
    onProgress?: (deltaBytes: number) => void, isCancelled?: () => boolean): Promise<number> {
    if (isCancelled?.() === true) throw new Error('NETWORK_CANCELLED');
    recordDiagnostic({ level: 'debug', category: 'network', eventCode: 'NETWORK_REQUEST', protocol: 'webdav', state: 'pending' });
    const task: http.HttpRequest = http.createHttp();
    let writtenTotal: number = 0;
    let writeQueue: Promise<void> = Promise.resolve();
    let writeError: Error | undefined;
    let cancelled: boolean = false;
    const onDataReceive = (chunk: ArrayBuffer): void => {
      if (cancelled || writeError !== undefined) return;
      if (isCancelled?.() === true) {
        cancelled = true;
        try { task.destroy(); } catch (_) {}
        return;
      }
      if (chunk.byteLength === 0) return;
      writeQueue = writeQueue.then(async (): Promise<void> => {
        if (cancelled || writeError !== undefined) return;
        if (isCancelled?.() === true) {
          cancelled = true;
          try { task.destroy(); } catch (_) {}
          return;
        }
        const length: number = chunk.byteLength;
        for (let offset: number = 0; offset < length;) {
          const slice: ArrayBuffer = offset === 0 ? chunk : chunk.slice(offset);
          const n: number = await fs.write(fd, slice);
          if (n <= 0) throw new Error('NETWORK_WRITE_FAILED');
          offset += n;
        }
        writtenTotal += length;
        if (onProgress !== undefined) onProgress(length);
      }).catch((err: Object): void => {
        if (writeError === undefined) {
          writeError = err instanceof Error ? err : new Error('NETWORK_WRITE_FAILED');
        }
        try { task.destroy(); } catch (_) {}
      });
    };
    try {
      const requestOptions: http.HttpRequestOptions = this.buildRequestOptions(options);
      requestOptions.readTimeout = 0;
      task.on('dataReceive', onDataReceive);
      const responseCode: number = await task.requestInStream(url, requestOptions);
      await writeQueue;
      if (cancelled || isCancelled?.() === true) throw new Error('NETWORK_CANCELLED');
      if (writeError !== undefined) throw writeError;
      recordDiagnostic({ level: 'debug', category: 'network', eventCode: 'NETWORK_RESULT', protocol: 'webdav',
        state: 'success', platformCode: Number(responseCode) });
      if (responseCode === 401 || responseCode === 403) {
        throw new WebDavCoreError('INVALID_CREDENTIALS', 'GET');
      }
      if (responseCode < 200 || responseCode >= 300) {
        throw new WebDavCoreError('PROTOCOL_ERROR', 'GET');
      }
      return writtenTotal;
    } catch (error) {
      await writeQueue.catch((): void => {});
      if (cancelled || isCancelled?.() === true ||
        (error instanceof Error && error.message === 'NETWORK_CANCELLED')) {
        throw new Error('NETWORK_CANCELLED');
      }
      if (writeError !== undefined) throw writeError;
      if (error instanceof WebDavCoreError) throw error;
      const code: number = Number((error as BusinessError).code);
      recordDiagnostic({ level: 'warn', category: 'network', eventCode: 'NETWORK_ERROR', protocol: 'webdav', state: 'error',
        platformCode: Number.isFinite(code) ? code : -1 });
      throw new WebDavCoreError('TRANSPORT_FAILED', 'http');
    } finally {
      try { task.off('dataReceive', onDataReceive); } catch (_) {}
      try {
        task.destroy();
        recordDiagnostic({ level: 'debug', category: 'network', eventCode: 'NETWORK_CLOSE', protocol: 'webdav' });
      } catch (_) {
        // The request has already completed; do not replace the stable error surface.
      }
    }
  }
}

export function createSystemWebDavSource(authenticationType?: WebDavAuthenticationType): WebDavNetworkSource {
  return new WebDavNetworkSource(new SystemWebDavHttpTransport(), authenticationType);
}

/** RFC 7617 credentials: base64 of UTF-8 "user:pass". Never logged. */
function basicToken(username: string, password: string): string {
  const bytes: Uint8Array = new util.TextEncoder().encodeInto(`${username}:${password}`);
  return new util.Base64Helper().encodeToStringSync(bytes);
}

function normalizeHeaders(value: Object): Readonly<Record<string, string>> {
  const source: Record<string, Object> = value as Record<string, Object>;
  const headers: Record<string, string> = {};
  for (const key of Object.keys(source)) {
    const item: Object = source[key];
    if (typeof item === 'string') headers[key] = item as string;
  }
  return headers;
}
