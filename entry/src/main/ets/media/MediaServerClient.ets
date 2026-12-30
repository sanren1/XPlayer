import http from '@ohos.net.http';
import { fileIo as fs } from '@kit.CoreFileKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { SavedServer, getServerProtocol } from '../data/ServerModel';
import { recordDiagnostic } from '../diagnostics/DiagnosticLog';
import type { DiagnosticProtocol } from '../diagnostics/DiagnosticLogModel';
import { HTTP_PARALLEL_MIN_BYTES, downloadHttpParallelToFd } from './HttpParallelDownload';
import {
  MediaServerAuthResult,
  MediaServerError,
  MediaServerItem,
  MediaServerItemsPage,
  MediaServerLibrary,
  MediaServerPlaybackInfo,
  MediaServerProgressPayload,
  MediaServerPublicInfo,
  MediaServerQuality,
  buildMediaServerAuthHeader,
  buildMediaServerBaseUrl,
  buildPlaybackInfoRequestBody,
  buildProgressRequestBody,
  normalizeApiPrefix,
  parseAuthResult,
  parseItem,
  parseItemsPage,
  parseLibraries,
  parsePlaybackInfo,
  parsePublicInfo
} from './MediaServerCore';

const METADATA_TIMEOUT_MS: number = 10000;
const RANGE_TIMEOUT_MS: number = 15000;
const PROGRESS_TIMEOUT_MS: number = 5000;
const DEFAULT_APP_VERSION: string = '1.0.1';
const DEFAULT_RESUME_LIMIT: number = 12;
const MAX_REDIRECTS: number = 5;
const WRITE_BUFFER_BYTES: number = 1024 * 1024;

const ITEM_FIELDS: string = 'Overview,OriginalTitle,ProviderIds,Genres,MediaSources,ProductionYear,CommunityRating,RunTimeTicks,UserData';
const RESUME_FIELDS: string = 'Overview,MediaSources,RunTimeTicks,UserData';
const SEASON_FIELDS: string = 'Overview,UserData';
const EPISODE_FIELDS: string = 'Overview,MediaSources,RunTimeTicks,UserData';

export interface MediaServerItemsQuery {
  readonly parentId?: string;
  readonly recursive?: boolean;
  readonly includeItemTypes?: string;
  readonly searchTerm?: string;
  readonly sortBy?: string;
  readonly sortOrder?: 'Ascending' | 'Descending';
  readonly startIndex?: number;
  readonly limit?: number;
  readonly timeoutMs?: number;
}

export interface MediaServerProbeResult {
  readonly info: MediaServerPublicInfo;
  readonly apiPrefix: string;
}

export interface MediaServerLoginResult {
  readonly auth: MediaServerAuthResult;
  readonly apiPrefix: string;
  readonly serverName: string;
}

export interface MediaServerUpstreamResponse {
  readonly status: number;
  readonly contentType: string;
  readonly body: ArrayBuffer;
}

interface AuthenticateRequestBody {
  readonly Username: string;
  readonly Pw: string;
}

interface RawHttpResult {
  readonly status: number;
  readonly headers: Record<string, string>;
  readonly text?: string;
  readonly bytes?: ArrayBuffer;
}

interface HttpSendParams {
  readonly protocol: DiagnosticProtocol;
  readonly operation: string;
  readonly url: string;
  readonly method: http.RequestMethod;
  readonly headers: Record<string, string>;
  readonly expectDataType: http.HttpDataType;
  readonly timeoutMs: number;
  readonly body?: string;
}

function diagnosticProtocol(server: SavedServer): DiagnosticProtocol {
  return getServerProtocol(server) === 'emby' ? 'emby' : 'jellyfin';
}

function resolveDeviceId(server: SavedServer): string {
  const id: string | undefined = server.serverDeviceId;
  return id !== undefined && id.trim().length > 0 ? id.trim() : server.id;
}

function normalizeHeaders(value: Object | undefined): Record<string, string> {
  const headers: Record<string, string> = {};
  if (value === undefined || value === null || typeof value !== 'object') {
    return headers;
  }
  const source: Record<string, Object> = value as Record<string, Object>;
  const keys: Array<string> = Object.keys(source);
  for (let i: number = 0; i < keys.length; i++) {
    const key: string = keys[i];
    const item: Object = source[key];
    if (typeof item === 'string') {
      headers[key.toLowerCase()] = item;
    } else if (typeof item === 'number') {
      headers[key.toLowerCase()] = String(item);
    }
  }
  return headers;
}

function parseJsonObject(raw: string): Object | undefined {
  try {
    const parsed: Object = JSON.parse(raw) as Object;
    if (parsed === null || parsed === undefined || typeof parsed !== 'object' || Array.isArray(parsed)) {
      return undefined;
    }
    return parsed;
  } catch (_) {
    return undefined;
  }
}

/** Platform HTTP client for Jellyfin and Emby servers. Never logs hosts, URLs, credentials, or tokens. */
export class MediaServerClient {
  private readonly appVersion: string;

  constructor(appVersion: string = DEFAULT_APP_VERSION) {
    this.appVersion = appVersion;
  }

  private authHeaders(server: SavedServer, token?: string, contentType?: string, deviceIdOverride?: string): Record<string, string> {
    const headers: Record<string, string> = {};
    const deviceId: string = deviceIdOverride !== undefined ? deviceIdOverride : resolveDeviceId(server);
    headers['Authorization'] = buildMediaServerAuthHeader(deviceId, this.appVersion, token);
    if (token !== undefined && token.length > 0) {
      headers['X-Emby-Token'] = token;
    }
    headers['Accept'] = 'application/json';
    if (contentType !== undefined) {
      headers['Content-Type'] = contentType;
    }
    return headers;
  }

  private requireUserId(server: SavedServer, operation: string): string {
    const userId: string | undefined = server.serverUserId;
    if (userId === undefined || userId.trim().length === 0) {
      throw new MediaServerError('INVALID_CREDENTIALS', operation);
    }
    return encodeURIComponent(userId.trim());
  }

  private async send(params: HttpSendParams): Promise<RawHttpResult> {
    recordDiagnostic({
      level: 'debug',
      category: 'network',
      eventCode: 'NETWORK_REQUEST',
      protocol: params.protocol,
      state: 'pending'
    });
    const task: http.HttpRequest = http.createHttp();
    try {
      const options: http.HttpRequestOptions = {
        method: params.method,
        header: params.headers as Object,
        expectDataType: params.expectDataType,
        usingCache: false,
        connectTimeout: params.timeoutMs,
        readTimeout: params.timeoutMs,
        maxRedirects: MAX_REDIRECTS
      };
      if (params.body !== undefined) {
        options.extraData = params.body;
      }
      const response: http.HttpResponse = await task.request(params.url, options);
      const status: number = Number(response.responseCode);
      recordDiagnostic({
        level: 'debug',
        category: 'network',
        eventCode: 'NETWORK_RESULT',
        protocol: params.protocol,
        state: 'success',
        platformCode: status
      });
      const headers: Record<string, string> = normalizeHeaders(response.header);
      if (params.expectDataType === http.HttpDataType.ARRAY_BUFFER) {
        const bytes: ArrayBuffer | undefined = response.result instanceof ArrayBuffer ? response.result : undefined;
        return { status: status, headers: headers, bytes: bytes };
      }
      const text: string | undefined = typeof response.result === 'string' ? response.result : undefined;
      return { status: status, headers: headers, text: text };
    } catch (error) {
      if (error instanceof MediaServerError) {
        throw error;
      }
      const code: number = Number((error as BusinessError).code);
      recordDiagnostic({
        level: 'warn',
        category: 'network',
        eventCode: 'NETWORK_ERROR',
        protocol: params.protocol,
        state: 'error',
        platformCode: Number.isFinite(code) ? code : -1
      });
      throw new MediaServerError('UNREACHABLE', params.operation);
    } finally {
      try {
        task.destroy();
        recordDiagnostic({
          level: 'debug',
          category: 'network',
          eventCode: 'NETWORK_CLOSE',
          protocol: params.protocol
        });
      } catch (_) {
        // Request already completed; never mask the original result or error.
      }
    }
  }

  private assertOkStatus(status: number, operation: string, treatForbiddenAsAuth: boolean = false): void {
    if (status === 401 || (treatForbiddenAsAuth && status === 403)) {
      throw new MediaServerError('INVALID_CREDENTIALS', operation, status);
    }
    if (status === 404) {
      throw new MediaServerError('NOT_FOUND', operation, status);
    }
    if (status < 200 || status >= 300) {
      throw new MediaServerError('BAD_RESPONSE', operation, status);
    }
  }

  async probe(server: SavedServer): Promise<MediaServerProbeResult> {
    const protocol: DiagnosticProtocol = diagnosticProtocol(server);
    const currentPrefix: string = normalizeApiPrefix(server.apiPrefix);
    const firstUrl: string = `${buildMediaServerBaseUrl(server)}/System/Info/Public`;
    const headers: Record<string, string> = {};
    headers['Accept'] = 'application/json';

    const firstRes: RawHttpResult = await this.send({
      protocol: protocol,
      operation: 'probe',
      url: firstUrl,
      method: http.RequestMethod.GET,
      headers: headers,
      expectDataType: http.HttpDataType.STRING,
      timeoutMs: METADATA_TIMEOUT_MS
    });

    if (firstRes.status >= 200 && firstRes.status < 300 && firstRes.text !== undefined) {
      const info: MediaServerPublicInfo | undefined = parsePublicInfo(firstRes.text);
      if (info !== undefined) {
        return { info: info, apiPrefix: currentPrefix };
      }
      throw new MediaServerError('NOT_MEDIA_SERVER', 'probe', firstRes.status);
    }

    const basePath: string = normalizeApiPrefix(server.path).toLowerCase();
    const shouldRetryEmby: boolean =
      firstRes.status === 404 &&
      getServerProtocol(server) === 'emby' &&
      currentPrefix.toLowerCase() !== '/emby' &&
      !basePath.endsWith('/emby');

    if (shouldRetryEmby) {
      const retryUrl: string = `${buildMediaServerBaseUrl(server, '/emby')}/System/Info/Public`;
      const retryRes: RawHttpResult = await this.send({
        protocol: protocol,
        operation: 'probe',
        url: retryUrl,
        method: http.RequestMethod.GET,
        headers: headers,
        expectDataType: http.HttpDataType.STRING,
        timeoutMs: METADATA_TIMEOUT_MS
      });
      if (retryRes.status >= 200 && retryRes.status < 300 && retryRes.text !== undefined) {
        const info: MediaServerPublicInfo | undefined = parsePublicInfo(retryRes.text);
        if (info !== undefined) {
          return { info: info, apiPrefix: '/emby' };
        }
      }
      throw new MediaServerError('NOT_MEDIA_SERVER', 'probe', retryRes.status);
    }

    throw new MediaServerError('NOT_MEDIA_SERVER', 'probe', firstRes.status);
  }

  async authenticate(
    server: SavedServer,
    username: string,
    password: string,
    deviceId: string
  ): Promise<MediaServerLoginResult> {
    const probed: MediaServerProbeResult = await this.probe(server);
    const baseUrl: string = buildMediaServerBaseUrl(server, probed.apiPrefix);
    const bodyObj: AuthenticateRequestBody = { Username: username, Pw: password };
    const res: RawHttpResult = await this.send({
      protocol: diagnosticProtocol(server),
      operation: 'authenticate',
      url: `${baseUrl}/Users/AuthenticateByName`,
      method: http.RequestMethod.POST,
      headers: this.authHeaders(server, undefined, 'application/json', deviceId),
      expectDataType: http.HttpDataType.STRING,
      timeoutMs: METADATA_TIMEOUT_MS,
      body: JSON.stringify(bodyObj)
    });
    this.assertOkStatus(res.status, 'authenticate', true);
    if (res.text === undefined) {
      throw new MediaServerError('BAD_RESPONSE', 'authenticate', res.status);
    }
    const auth: MediaServerAuthResult | undefined = parseAuthResult(res.text);
    if (auth === undefined) {
      throw new MediaServerError('BAD_RESPONSE', 'authenticate', res.status);
    }
    return {
      auth: auth,
      apiPrefix: probed.apiPrefix,
      serverName: probed.info.serverName
    };
  }

  async listLibraries(server: SavedServer, token: string): Promise<ReadonlyArray<MediaServerLibrary>> {
    const uid: string = this.requireUserId(server, 'listLibraries');
    const baseUrl: string = buildMediaServerBaseUrl(server);
    const res: RawHttpResult = await this.send({
      protocol: diagnosticProtocol(server),
      operation: 'listLibraries',
      url: `${baseUrl}/Users/${uid}/Views`,
      method: http.RequestMethod.GET,
      headers: this.authHeaders(server, token),
      expectDataType: http.HttpDataType.STRING,
      timeoutMs: METADATA_TIMEOUT_MS
    });
    this.assertOkStatus(res.status, 'listLibraries');
    if (res.text === undefined) {
      throw new MediaServerError('BAD_RESPONSE', 'listLibraries', res.status);
    }
    return parseLibraries(res.text);
  }

  async listItems(server: SavedServer, token: string, query: MediaServerItemsQuery): Promise<MediaServerItemsPage> {
    const uid: string = this.requireUserId(server, 'listItems');
    const baseUrl: string = buildMediaServerBaseUrl(server);
    const params: Array<string> = [
      `Fields=${ITEM_FIELDS}`,
      'ImageTypeLimit=1',
      'EnableImageTypes=Primary,Backdrop,Thumb'
    ];
    if (query.parentId !== undefined && query.parentId.length > 0) {
      params.push(`ParentId=${encodeURIComponent(query.parentId)}`);
    }
    if (query.recursive !== undefined) {
      params.push(`Recursive=${query.recursive ? 'true' : 'false'}`);
    }
    if (query.includeItemTypes !== undefined && query.includeItemTypes.length > 0) {
      params.push(`IncludeItemTypes=${encodeURIComponent(query.includeItemTypes)}`);
    }
    if (query.searchTerm !== undefined && query.searchTerm.length > 0) {
      params.push(`SearchTerm=${encodeURIComponent(query.searchTerm)}`);
    }
    if (query.sortBy !== undefined && query.sortBy.length > 0) {
      params.push(`SortBy=${encodeURIComponent(query.sortBy)}`);
    }
    if (query.sortOrder !== undefined) {
      params.push(`SortOrder=${query.sortOrder}`);
    }
    if (query.startIndex !== undefined && Number.isFinite(query.startIndex) && query.startIndex >= 0) {
      params.push(`StartIndex=${Math.floor(query.startIndex)}`);
    }
    if (query.limit !== undefined && Number.isFinite(query.limit) && query.limit > 0) {
      params.push(`Limit=${Math.floor(query.limit)}`);
    }
    const effectiveTimeout: number =
      query.timeoutMs !== undefined && Number.isFinite(query.timeoutMs) && query.timeoutMs > 0
        ? Math.floor(query.timeoutMs)
        : METADATA_TIMEOUT_MS;
    const res: RawHttpResult = await this.send({
      protocol: diagnosticProtocol(server),
      operation: 'listItems',
      url: `${baseUrl}/Users/${uid}/Items?${params.join('&')}`,
      method: http.RequestMethod.GET,
      headers: this.authHeaders(server, token),
      expectDataType: http.HttpDataType.STRING,
      timeoutMs: effectiveTimeout
    });
    this.assertOkStatus(res.status, 'listItems');
    if (res.text === undefined) {
      throw new MediaServerError('BAD_RESPONSE', 'listItems', res.status);
    }
    return parseItemsPage(res.text);
  }

  async getItem(server: SavedServer, token: string, itemId: string): Promise<MediaServerItem> {
    const uid: string = this.requireUserId(server, 'getItem');
    const baseUrl: string = buildMediaServerBaseUrl(server);
    const res: RawHttpResult = await this.send({
      protocol: diagnosticProtocol(server),
      operation: 'getItem',
      url: `${baseUrl}/Users/${uid}/Items/${encodeURIComponent(itemId)}`,
      method: http.RequestMethod.GET,
      headers: this.authHeaders(server, token),
      expectDataType: http.HttpDataType.STRING,
      timeoutMs: METADATA_TIMEOUT_MS
    });
    this.assertOkStatus(res.status, 'getItem');
    if (res.text === undefined) {
      throw new MediaServerError('BAD_RESPONSE', 'getItem', res.status);
    }
    const parsed: Object | undefined = parseJsonObject(res.text);
    const item: MediaServerItem | undefined = parsed !== undefined ? parseItem(parsed) : undefined;
    if (item === undefined) {
      throw new MediaServerError('BAD_RESPONSE', 'getItem', res.status);
    }
    return item;
  }

  async listSeasons(server: SavedServer, token: string, seriesId: string): Promise<ReadonlyArray<MediaServerItem>> {
    const uid: string = this.requireUserId(server, 'listSeasons');
    const baseUrl: string = buildMediaServerBaseUrl(server);
    const res: RawHttpResult = await this.send({
      protocol: diagnosticProtocol(server),
      operation: 'listSeasons',
      url: `${baseUrl}/Shows/${encodeURIComponent(seriesId)}/Seasons?UserId=${uid}&Fields=${SEASON_FIELDS}`,
      method: http.RequestMethod.GET,
      headers: this.authHeaders(server, token),
      expectDataType: http.HttpDataType.STRING,
      timeoutMs: METADATA_TIMEOUT_MS
    });
    this.assertOkStatus(res.status, 'listSeasons');
    if (res.text === undefined) {
      throw new MediaServerError('BAD_RESPONSE', 'listSeasons', res.status);
    }
    return parseItemsPage(res.text).items;
  }

  async listEpisodes(
    server: SavedServer,
    token: string,
    seriesId: string,
    seasonId: string
  ): Promise<ReadonlyArray<MediaServerItem>> {
    const uid: string = this.requireUserId(server, 'listEpisodes');
    const baseUrl: string = buildMediaServerBaseUrl(server);
    const url: string =
      `${baseUrl}/Shows/${encodeURIComponent(seriesId)}/Episodes?SeasonId=${encodeURIComponent(seasonId)}&UserId=${uid}&Fields=${EPISODE_FIELDS}`;
    const res: RawHttpResult = await this.send({
      protocol: diagnosticProtocol(server),
      operation: 'listEpisodes',
      url: url,
      method: http.RequestMethod.GET,
      headers: this.authHeaders(server, token),
      expectDataType: http.HttpDataType.STRING,
      timeoutMs: METADATA_TIMEOUT_MS
    });
    this.assertOkStatus(res.status, 'listEpisodes');
    if (res.text === undefined) {
      throw new MediaServerError('BAD_RESPONSE', 'listEpisodes', res.status);
    }
    return parseItemsPage(res.text).items;
  }

  async getPlaybackInfo(
    server: SavedServer,
    token: string,
    itemId: string,
    quality?: MediaServerQuality,
    mediaSourceId?: string
  ): Promise<MediaServerPlaybackInfo> {
    const uid: string = this.requireUserId(server, 'getPlaybackInfo');
    const baseUrl: string = buildMediaServerBaseUrl(server);
    const effectiveQuality: MediaServerQuality = quality !== undefined ? quality : 'original';
    const res: RawHttpResult = await this.send({
      protocol: diagnosticProtocol(server),
      operation: 'getPlaybackInfo',
      url: `${baseUrl}/Items/${encodeURIComponent(itemId)}/PlaybackInfo?UserId=${uid}`,
      method: http.RequestMethod.POST,
      headers: this.authHeaders(server, token, 'application/json'),
      expectDataType: http.HttpDataType.STRING,
      timeoutMs: METADATA_TIMEOUT_MS,
      body: buildPlaybackInfoRequestBody(effectiveQuality, mediaSourceId)
    });
    this.assertOkStatus(res.status, 'getPlaybackInfo');
    if (res.text === undefined) {
      throw new MediaServerError('BAD_RESPONSE', 'getPlaybackInfo', res.status);
    }
    const info: MediaServerPlaybackInfo | undefined = parsePlaybackInfo(res.text);
    if (info === undefined) {
      throw new MediaServerError('BAD_RESPONSE', 'getPlaybackInfo', res.status);
    }
    return info;
  }

  async stopActiveEncoding(server: SavedServer, token: string, playSessionId: string): Promise<void> {
    const trimmedSession: string = playSessionId.trim();
    if (trimmedSession.length === 0) {
      return;
    }
    const baseUrl: string = buildMediaServerBaseUrl(server);
    const deviceId: string = resolveDeviceId(server);
    const url: string =
      `${baseUrl}/Videos/ActiveEncodings?DeviceId=${encodeURIComponent(deviceId)}&PlaySessionId=${encodeURIComponent(trimmedSession)}`;
    try {
      await this.send({
        protocol: diagnosticProtocol(server),
        operation: 'stopActiveEncoding',
        url: url,
        method: http.RequestMethod.DELETE,
        headers: this.authHeaders(server, token),
        expectDataType: http.HttpDataType.STRING,
        timeoutMs: PROGRESS_TIMEOUT_MS
      });
    } catch (_) {
      // Best-effort cleanup of server-side transcoding session; sanitized diagnostics already recorded.
    }
  }

  async fetchUpstream(
    server: SavedServer,
    token: string,
    url: string,
    rangeHeader?: string
  ): Promise<MediaServerUpstreamResponse> {
    const headers: Record<string, string> = {};
    headers['Authorization'] = buildMediaServerAuthHeader(resolveDeviceId(server), this.appVersion, token);
    if (token.length > 0) {
      headers['X-Emby-Token'] = token;
    }
    if (rangeHeader !== undefined && rangeHeader.trim().length > 0) {
      headers['Range'] = rangeHeader.trim();
    }
    const res: RawHttpResult = await this.send({
      protocol: diagnosticProtocol(server),
      operation: 'fetchUpstream',
      url: url,
      method: http.RequestMethod.GET,
      headers: headers,
      expectDataType: http.HttpDataType.ARRAY_BUFFER,
      timeoutMs: RANGE_TIMEOUT_MS
    });
    const contentType: string = res.headers['content-type'] ?? 'application/octet-stream';
    const body: ArrayBuffer = res.bytes !== undefined ? res.bytes : new ArrayBuffer(0);
    return { status: res.status, contentType: contentType, body: body };
  }

  async downloadToFd(
    server: SavedServer,
    token: string,
    url: string,
    fd: number,
    onProgress?: (deltaBytes: number) => void,
    isCancelled?: () => boolean,
    expectedSize?: number,
    completedChunks?: ReadonlySet<number>,
    onChunkCompleted?: (chunkIndex: number, chunkBytes: number) => void,
    onRangeFallbackReset?: () => void
  ): Promise<number> {
    if (isCancelled !== undefined && isCancelled()) {
      throw new Error('NETWORK_CANCELLED');
    }
    const protocol: DiagnosticProtocol = diagnosticProtocol(server);
    const buildDownloadOptions = (rangeHeader?: string): http.HttpRequestOptions => {
      const headers: Record<string, string> = {};
      headers['Authorization'] = buildMediaServerAuthHeader(resolveDeviceId(server), this.appVersion, token);
      if (token.length > 0) {
        headers['X-Emby-Token'] = token;
      }
      if (rangeHeader !== undefined && rangeHeader.length > 0) {
        headers['Range'] = rangeHeader;
      }
      return {
        method: http.RequestMethod.GET,
        header: headers as Object,
        expectDataType: http.HttpDataType.ARRAY_BUFFER,
        usingCache: false,
        connectTimeout: RANGE_TIMEOUT_MS,
        readTimeout: 0,
        maxRedirects: MAX_REDIRECTS
      };
    };
    if (expectedSize !== undefined && expectedSize >= HTTP_PARALLEL_MIN_BYTES) {
      recordDiagnostic({
        level: 'debug',
        category: 'network',
        eventCode: 'NETWORK_REQUEST',
        protocol: protocol,
        state: 'pending'
      });
      try {
        return await downloadHttpParallelToFd({
          url: url,
          fd: fd,
          expectedSize: expectedSize,
          createOptions: buildDownloadOptions,
          onProgress: onProgress,
          isCancelled: isCancelled,
          completedChunks: completedChunks,
          onChunkCompleted: onChunkCompleted,
          onRangeFallbackReset: onRangeFallbackReset,
          onStatusError: (status: number): Error => {
            if (status === 401 || status === 403) {
              return new MediaServerError('INVALID_CREDENTIALS', 'downloadToFd', status);
            }
            if (status === 404) {
              return new MediaServerError('NOT_FOUND', 'downloadToFd', status);
            }
            return new MediaServerError('BAD_RESPONSE', 'downloadToFd', status);
          },
          onTransportError: (code: number): Error => {
            recordDiagnostic({
              level: 'warn',
              category: 'network',
              eventCode: 'NETWORK_ERROR',
              protocol: protocol,
              state: 'error',
              platformCode: Number.isFinite(code) ? code : -1
            });
            return new MediaServerError('UNREACHABLE', 'downloadToFd');
          },
          onStatusSuccess: (status: number): void => {
            recordDiagnostic({
              level: 'debug',
              category: 'network',
              eventCode: 'NETWORK_RESULT',
              protocol: protocol,
              state: 'success',
              platformCode: Number(status)
            });
          }
        });
      } finally {
        recordDiagnostic({
          level: 'debug',
          category: 'network',
          eventCode: 'NETWORK_CLOSE',
          protocol: protocol
        });
      }
    }
    recordDiagnostic({
      level: 'debug',
      category: 'network',
      eventCode: 'NETWORK_REQUEST',
      protocol: protocol,
      state: 'pending'
    });
    const task: http.HttpRequest = http.createHttp();
    let writtenTotal: number = 0;
    let writeQueue: Promise<void> = Promise.resolve();
    let writeError: Error | undefined = undefined;
    let cancelled: boolean = false;
    let mergeBuffer: Uint8Array = new Uint8Array(WRITE_BUFFER_BYTES);
    let mergeLength: number = 0;
    const enqueueWrite = (data: ArrayBuffer, length: number): void => {
      if (length <= 0) {
        return;
      }
      writeQueue = writeQueue.then(async (): Promise<void> => {
        if (cancelled || writeError !== undefined) {
          return;
        }
        if (isCancelled !== undefined && isCancelled()) {
          cancelled = true;
          try { task.destroy(); } catch (_) {}
          return;
        }
        for (let offset: number = 0; offset < length;) {
          const slice: ArrayBuffer = offset === 0 ? data : data.slice(offset);
          const n: number = await fs.write(fd, slice);
          if (n <= 0) {
            throw new Error('NETWORK_WRITE_FAILED');
          }
          offset += n;
        }
        writtenTotal += length;
        if (onProgress !== undefined) {
          onProgress(length);
        }
      }).catch((err: Object): void => {
        if (writeError === undefined) {
          writeError = err instanceof Error ? err : new Error('NETWORK_WRITE_FAILED');
        }
        try { task.destroy(); } catch (_) {}
      });
    };
    const flushPending = (): void => {
      if (cancelled || writeError !== undefined || mergeLength <= 0) {
        return;
      }
      const tail: ArrayBuffer = mergeBuffer.buffer.slice(0, mergeLength) as ArrayBuffer;
      const tailLength: number = mergeLength;
      mergeLength = 0;
      enqueueWrite(tail, tailLength);
    };
    const onDataReceive = (chunk: ArrayBuffer): void => {
      if (cancelled || writeError !== undefined) {
        return;
      }
      if (isCancelled !== undefined && isCancelled()) {
        cancelled = true;
        try { task.destroy(); } catch (_) {}
        return;
      }
      if (chunk.byteLength === 0) {
        return;
      }
      if (mergeLength === 0 && chunk.byteLength >= WRITE_BUFFER_BYTES) {
        enqueueWrite(chunk, chunk.byteLength);
        return;
      }
      const src: Uint8Array = new Uint8Array(chunk);
      let srcOffset: number = 0;
      while (srcOffset < src.byteLength) {
        const space: number = WRITE_BUFFER_BYTES - mergeLength;
        const take: number = Math.min(space, src.byteLength - srcOffset);
        mergeBuffer.set(src.subarray(srcOffset, srcOffset + take), mergeLength);
        mergeLength += take;
        srcOffset += take;
        if (mergeLength === WRITE_BUFFER_BYTES) {
          const fullBuffer: ArrayBuffer = mergeBuffer.buffer as ArrayBuffer;
          mergeBuffer = new Uint8Array(WRITE_BUFFER_BYTES);
          mergeLength = 0;
          enqueueWrite(fullBuffer, WRITE_BUFFER_BYTES);
        }
      }
    };
    try {
      const options: http.HttpRequestOptions = buildDownloadOptions();
      task.on('dataReceive', onDataReceive);
      const responseCode: number = await task.requestInStream(url, options);
      flushPending();
      await writeQueue;
      if (cancelled || (isCancelled !== undefined && isCancelled())) {
        throw new Error('NETWORK_CANCELLED');
      }
      if (writeError !== undefined) {
        const pendingWriteError: Error = writeError as Error;
        throw pendingWriteError;
      }
      recordDiagnostic({
        level: 'debug',
        category: 'network',
        eventCode: 'NETWORK_RESULT',
        protocol: protocol,
        state: 'success',
        platformCode: Number(responseCode)
      });
      this.assertOkStatus(Number(responseCode), 'downloadToFd', true);
      return writtenTotal;
    } catch (error) {
      await writeQueue.catch((): void => {});
      if (cancelled || (isCancelled !== undefined && isCancelled()) ||
        (error instanceof Error && error.message === 'NETWORK_CANCELLED')) {
        throw new Error('NETWORK_CANCELLED');
      }
      if (writeError !== undefined) {
        const pendingWriteError: Error = writeError as Error;
        throw pendingWriteError;
      }
      if (error instanceof MediaServerError) {
        throw error;
      }
      const code: number = Number((error as BusinessError).code);
      recordDiagnostic({
        level: 'warn',
        category: 'network',
        eventCode: 'NETWORK_ERROR',
        protocol: protocol,
        state: 'error',
        platformCode: Number.isFinite(code) ? code : -1
      });
      throw new MediaServerError('UNREACHABLE', 'downloadToFd');
    } finally {
      try { task.off('dataReceive', onDataReceive); } catch (_) {}
      try {
        task.destroy();
        recordDiagnostic({
          level: 'debug',
          category: 'network',
          eventCode: 'NETWORK_CLOSE',
          protocol: protocol
        });
      } catch (_) {
        // Request already completed; never mask the original result or error.
      }
    }
  }

  async listResume(
    server: SavedServer,
    token: string,
    limit?: number,
    timeoutMs?: number
  ): Promise<ReadonlyArray<MediaServerItem>> {
    const uid: string = this.requireUserId(server, 'listResume');
    const baseUrl: string = buildMediaServerBaseUrl(server);
    const effectiveLimit: number =
      limit !== undefined && Number.isFinite(limit) && limit > 0 ? Math.floor(limit) : DEFAULT_RESUME_LIMIT;
    const effectiveTimeout: number =
      timeoutMs !== undefined && Number.isFinite(timeoutMs) && timeoutMs > 0
        ? Math.floor(timeoutMs)
        : METADATA_TIMEOUT_MS;
    const url: string =
      `${baseUrl}/Users/${uid}/Items/Resume?Limit=${effectiveLimit}&MediaTypes=Video&Fields=${RESUME_FIELDS}&EnableImageTypes=Primary,Backdrop,Thumb`;
    const res: RawHttpResult = await this.send({
      protocol: diagnosticProtocol(server),
      operation: 'listResume',
      url: url,
      method: http.RequestMethod.GET,
      headers: this.authHeaders(server, token),
      expectDataType: http.HttpDataType.STRING,
      timeoutMs: effectiveTimeout
    });
    this.assertOkStatus(res.status, 'listResume');
    if (res.text === undefined) {
      throw new MediaServerError('BAD_RESPONSE', 'listResume', res.status);
    }
    return parseItemsPage(res.text).items;
  }

  async headContentLength(server: SavedServer, token: string, url: string): Promise<number> {
    const headers: Record<string, string> = {};
    headers['Authorization'] = buildMediaServerAuthHeader(resolveDeviceId(server), this.appVersion, token);
    const res: RawHttpResult = await this.send({
      protocol: diagnosticProtocol(server),
      operation: 'headContentLength',
      url: url,
      method: http.RequestMethod.HEAD,
      headers: headers,
      expectDataType: http.HttpDataType.STRING,
      timeoutMs: METADATA_TIMEOUT_MS
    });
    this.assertOkStatus(res.status, 'headContentLength');
    const rawLength: string | undefined = res.headers['content-length'];
    if (rawLength === undefined || !/^\d+$/.test(rawLength.trim())) {
      throw new MediaServerError('BAD_RESPONSE', 'headContentLength', res.status);
    }
    const parsed: number = Number(rawLength.trim());
    if (!Number.isFinite(parsed) || parsed < 0) {
      throw new MediaServerError('BAD_RESPONSE', 'headContentLength', res.status);
    }
    return parsed;
  }

  async readRange(
    server: SavedServer,
    token: string,
    url: string,
    offset: number,
    length: number
  ): Promise<ArrayBuffer> {
    if (!Number.isFinite(offset) || offset < 0 || !Number.isFinite(length) || length <= 0) {
      return new ArrayBuffer(0);
    }
    const start: number = Math.floor(offset);
    const count: number = Math.floor(length);
    const end: number = start + count - 1;
    const headers: Record<string, string> = {};
    headers['Authorization'] = buildMediaServerAuthHeader(resolveDeviceId(server), this.appVersion, token);
    headers['Range'] = `bytes=${start}-${end}`;
    const res: RawHttpResult = await this.send({
      protocol: diagnosticProtocol(server),
      operation: 'readRange',
      url: url,
      method: http.RequestMethod.GET,
      headers: headers,
      expectDataType: http.HttpDataType.ARRAY_BUFFER,
      timeoutMs: RANGE_TIMEOUT_MS
    });
    if (res.status === 401) {
      throw new MediaServerError('INVALID_CREDENTIALS', 'readRange', 401);
    }
    if (res.status === 404) {
      throw new MediaServerError('NOT_FOUND', 'readRange', 404);
    }
    if (res.status !== 206 && res.status !== 200) {
      throw new MediaServerError('BAD_RESPONSE', 'readRange', res.status);
    }
    if (res.bytes === undefined) {
      throw new MediaServerError('BAD_RESPONSE', 'readRange', res.status);
    }
    if (res.status === 200) {
      if (start >= res.bytes.byteLength) {
        return new ArrayBuffer(0);
      }
      if (start > 0 || res.bytes.byteLength > count) {
        return res.bytes.slice(start, Math.min(start + count, res.bytes.byteLength));
      }
      return res.bytes;
    }
    if (res.bytes.byteLength > count) {
      return res.bytes.slice(0, count);
    }
    return res.bytes;
  }

  async downloadBinary(server: SavedServer, token: string, url: string, maxBytes: number): Promise<ArrayBuffer> {
    const headers: Record<string, string> = {};
    headers['Authorization'] = buildMediaServerAuthHeader(resolveDeviceId(server), this.appVersion, token);
    const res: RawHttpResult = await this.send({
      protocol: diagnosticProtocol(server),
      operation: 'downloadBinary',
      url: url,
      method: http.RequestMethod.GET,
      headers: headers,
      expectDataType: http.HttpDataType.ARRAY_BUFFER,
      timeoutMs: RANGE_TIMEOUT_MS
    });
    this.assertOkStatus(res.status, 'downloadBinary');
    if (res.bytes === undefined) {
      throw new MediaServerError('BAD_RESPONSE', 'downloadBinary', res.status);
    }
    if (maxBytes > 0 && res.bytes.byteLength > maxBytes) {
      throw new MediaServerError('BAD_RESPONSE', 'downloadBinary', res.status);
    }
    return res.bytes;
  }

  async reportPlaying(server: SavedServer, token: string, payload: MediaServerProgressPayload): Promise<void> {
    const baseUrl: string = buildMediaServerBaseUrl(server);
    const res: RawHttpResult = await this.send({
      protocol: diagnosticProtocol(server),
      operation: 'reportPlaying',
      url: `${baseUrl}/Sessions/Playing`,
      method: http.RequestMethod.POST,
      headers: this.authHeaders(server, token, 'application/json'),
      expectDataType: http.HttpDataType.STRING,
      timeoutMs: PROGRESS_TIMEOUT_MS,
      body: buildProgressRequestBody(payload)
    });
    this.assertOkStatus(res.status, 'reportPlaying');
  }

  async reportProgress(server: SavedServer, token: string, payload: MediaServerProgressPayload): Promise<void> {
    const baseUrl: string = buildMediaServerBaseUrl(server);
    const res: RawHttpResult = await this.send({
      protocol: diagnosticProtocol(server),
      operation: 'reportProgress',
      url: `${baseUrl}/Sessions/Playing/Progress`,
      method: http.RequestMethod.POST,
      headers: this.authHeaders(server, token, 'application/json'),
      expectDataType: http.HttpDataType.STRING,
      timeoutMs: PROGRESS_TIMEOUT_MS,
      body: buildProgressRequestBody(payload)
    });
    this.assertOkStatus(res.status, 'reportProgress');
  }

  async reportStopped(server: SavedServer, token: string, payload: MediaServerProgressPayload): Promise<void> {
    const baseUrl: string = buildMediaServerBaseUrl(server);
    const res: RawHttpResult = await this.send({
      protocol: diagnosticProtocol(server),
      operation: 'reportStopped',
      url: `${baseUrl}/Sessions/Playing/Stopped`,
      method: http.RequestMethod.POST,
      headers: this.authHeaders(server, token, 'application/json'),
      expectDataType: http.HttpDataType.STRING,
      timeoutMs: PROGRESS_TIMEOUT_MS,
      body: buildProgressRequestBody(payload)
    });
    this.assertOkStatus(res.status, 'reportStopped');
  }

  async setPlayed(server: SavedServer, token: string, itemId: string, played: boolean): Promise<void> {
    const uid: string = this.requireUserId(server, 'setPlayed');
    const baseUrl: string = buildMediaServerBaseUrl(server);
    const res: RawHttpResult = await this.send({
      protocol: diagnosticProtocol(server),
      operation: 'setPlayed',
      url: `${baseUrl}/Users/${uid}/PlayedItems/${encodeURIComponent(itemId)}`,
      method: played ? http.RequestMethod.POST : http.RequestMethod.DELETE,
      headers: this.authHeaders(server, token),
      expectDataType: http.HttpDataType.STRING,
      timeoutMs: PROGRESS_TIMEOUT_MS
    });
    this.assertOkStatus(res.status, 'setPlayed');
  }
}
