import { NetworkCredentialSession, ReadOnlyNetworkSession } from './ReadOnlyNetworkSource.ts';
import type {
  NetworkDownloadOptions,
  ReadOnlyNetworkEndpoint,
  ReadOnlyNetworkEntry,
  ReadOnlyNetworkFileHandle,
  ReadOnlyNetworkRange,
  ReadOnlyNetworkSessionHandle,
  ReadOnlyNetworkSource,
  ReadOnlyNetworkStat
} from './ReadOnlyNetworkSource.ts';
import { buildWebDavPropFindRequest, buildWebDavRangeRequest, normalizeWebDavPath, parseWebDavMultiStatus,
  validateNetworkCredentials, validateWebDavEndpoint, validateWebDavRangeResponse, WebDavCoreError } from './WebDavCore.ts';
import type {
  WebDavEndpoint,
  WebDavHttpResponse,
  WebDavRequest,
  WebDavXmlResponse
} from './WebDavCore.ts';
import { recordDiagnostic } from '../diagnostics/DiagnosticLogModel.ts';

export type WebDavAuthenticationType = 'basic' | 'digest' | 'ntlm';

export interface WebDavTransportCredentials {
  readonly username: string;
  readonly password: string;
  readonly authenticationType?: WebDavAuthenticationType;
}

export interface WebDavTransportOptions {
  readonly request: WebDavRequest;
  readonly headers: Readonly<Record<string, string>>;
  readonly expected: 'text' | 'bytes';
  readonly connectTimeoutMs: number;
  readonly readTimeoutMs: number;
  readonly maxRedirects: 0;
  readonly usingCache: false;
  readonly remoteValidation: 'system';
  readonly credentials?: WebDavTransportCredentials;
}

export interface WebDavTransportResponse {
  readonly status: number;
  readonly headers: Readonly<Record<string, string>>;
  readonly body: string | ArrayBuffer;
}

export interface WebDavHttpTransport {
  request(url: string, options: WebDavTransportOptions): Promise<WebDavTransportResponse>;
  downloadToFd?(url: string, options: WebDavTransportOptions, fd: number,
    onProgress?: (deltaBytes: number) => void, isCancelled?: () => boolean, expectedSize?: number,
    completedChunks?: ReadonlySet<number>,
    onChunkCompleted?: (chunkIndex: number, chunkBytes: number) => void,
    onRangeFallbackReset?: () => void): Promise<number>;
}

interface WebDavFileRecord {
  readonly handle: ReadOnlyNetworkFileHandle;
  readonly session: ReadOnlyNetworkSession;
  readonly path: string;
}

const CONNECT_TIMEOUT_MS: number = 10000;
const READ_TIMEOUT_MS: number = 30000;

/** Read-only WebDAV source. The actual platform HTTP call is injected. */
export class WebDavNetworkSource implements ReadOnlyNetworkSource {
  private readonly transport: WebDavHttpTransport;
  private readonly authenticationType: WebDavAuthenticationType | undefined;
  private readonly files: WebDavFileRecord[] = [];
  private nextId: number = 1;

  constructor(transport: WebDavHttpTransport, authenticationType?: WebDavAuthenticationType) {
    this.transport = transport;
    this.authenticationType = authenticationType;
  }

  async openSession(endpoint: ReadOnlyNetworkEndpoint, credentials: NetworkCredentialSession): Promise<ReadOnlyNetworkSession> {
    const verified: WebDavEndpoint = validateWebDavEndpoint(endpoint);
    validateNetworkCredentials(credentials);
    const handle: ReadOnlyNetworkSessionHandle = { kind: 'session', id: this.newId('session') };
    recordDiagnostic({ level: 'info', category: 'network', eventCode: 'NETWORK_RESULT', protocol: 'webdav', state: 'success' });
    return new ReadOnlyNetworkSession(handle, verified, credentials);
  }

  async list(session: ReadOnlyNetworkSession, path: string): Promise<ReadonlyArray<ReadOnlyNetworkEntry>> {
    const safePath: string = normalizeWebDavPath(session.endpoint as WebDavEndpoint, path);
    const response: WebDavXmlResponse = await this.requestText(session, buildWebDavPropFindRequest(safePath));
    return parseWebDavMultiStatus(response, session.endpoint as WebDavEndpoint, safePath);
  }

  async deleteEntry(session: ReadOnlyNetworkSession, path: string, isDirectory: boolean): Promise<void> {
    const endpoint: WebDavEndpoint = session.endpoint as WebDavEndpoint;
    const target: string = normalizeWebDavPath(endpoint, path).replace(/\/+$/, '');
    if (target === '' || target === endpoint.path.replace(/\/+$/, '')) {
      throw new WebDavCoreError('INVALID_ENDPOINT', 'delete');
    }
    const response: WebDavXmlResponse = await this.requestText(session,
      { method: 'DELETE', path: isDirectory ? target + '/' : target, headers: {} });
    if (response.status === 401 || response.status === 403) throw new WebDavCoreError('INVALID_CREDENTIALS', 'delete');
    if (response.status < 200 || response.status >= 300 || response.status === 207) {
      throw new WebDavCoreError('PROTOCOL_ERROR', 'delete');
    }
  }

  async stat(session: ReadOnlyNetworkSession, path: string): Promise<ReadOnlyNetworkStat> {
    const safePath: string = normalizeWebDavPath(session.endpoint as WebDavEndpoint, path);
    const entries: ReadonlyArray<ReadOnlyNetworkEntry> = await this.list(session, safePath);
    const target: ReadOnlyNetworkEntry | undefined = entries.find((entry: ReadOnlyNetworkEntry): boolean => entry.path === safePath);
    if (target === undefined) throw new WebDavCoreError('UNSUPPORTED_RESPONSE', 'stat');
    return {
      isDirectory: target.isDirectory,
      size: target.size,
      modifiedTimeMs: target.modifiedTimeMs
    };
  }

  async open(session: ReadOnlyNetworkSession, path: string): Promise<ReadOnlyNetworkFileHandle> {
    this.ensureOpen(session);
    const safePath: string = normalizeWebDavPath(session.endpoint as WebDavEndpoint, path);
    const info: ReadOnlyNetworkStat = await this.stat(session, safePath);
    if (info.isDirectory || info.size === undefined) throw new WebDavCoreError('UNSUPPORTED_RESPONSE', 'open');
    const handle: ReadOnlyNetworkFileHandle = {
      kind: 'file',
      id: this.newId('file'),
      sessionId: session.handle.id,
      size: info.size
    };
    this.files.push({ handle, session, path: safePath });
    return handle;
  }

  async readAt(file: ReadOnlyNetworkFileHandle, range: ReadOnlyNetworkRange): Promise<ArrayBuffer> {
    const record: WebDavFileRecord | undefined = this.files.find((candidate: WebDavFileRecord): boolean =>
      candidate.handle.id === file.id && candidate.handle.sessionId === file.sessionId);
    if (record === undefined) throw new WebDavCoreError('PROTOCOL_ERROR', 'readAt');
    this.ensureOpen(record.session);
    if (range.offset + range.length > record.handle.size) throw new WebDavCoreError('RANGE_MISMATCH', 'readAt');
    const response: WebDavHttpResponse = await this.requestBytes(record.session, buildWebDavRangeRequest(record.path, range));
    return validateWebDavRangeResponse(response, range, record.handle.size);
  }

  async downloadToFd(session: ReadOnlyNetworkSession, path: string, fd: number,
    options?: NetworkDownloadOptions): Promise<number | undefined> {
    if (this.transport.downloadToFd === undefined) return undefined;
    this.ensureOpen(session);
    if (options?.isCancelled?.() === true) throw new Error('NETWORK_CANCELLED');
    const safePath: string = normalizeWebDavPath(session.endpoint as WebDavEndpoint, path);
    const credentials: WebDavTransportCredentials | undefined = session.useCredentials(
      (username: string, password: string): WebDavTransportCredentials | undefined =>
        username.length === 0 && password.length === 0 ? undefined : {
          username,
          password,
          authenticationType: this.authenticationType
        });
    const request: WebDavRequest = { method: 'GET', path: safePath, headers: {} };
    try {
      recordDiagnostic({ level: 'debug', category: 'network', eventCode: 'NETWORK_REQUEST', protocol: 'webdav', state: 'pending' });
      return await this.transport.downloadToFd(buildWebDavUrl(session.endpoint as WebDavEndpoint, safePath), {
        request,
        headers: request.headers,
        expected: 'bytes',
        connectTimeoutMs: CONNECT_TIMEOUT_MS,
        readTimeoutMs: READ_TIMEOUT_MS,
        maxRedirects: 0,
        usingCache: false,
        remoteValidation: 'system',
        credentials
      }, fd, options?.onProgress, options?.isCancelled, options?.expectedSize,
        options?.completedChunks, options?.onChunkCompleted, options?.onRangeFallbackReset);
    } catch (error) {
      if (error instanceof Error && error.message === 'NETWORK_CANCELLED') throw error;
      if (error instanceof WebDavCoreError) throw error;
      recordDiagnostic({ level: 'warn', category: 'network', eventCode: 'NETWORK_ERROR', protocol: 'webdav', state: 'error' });
      throw new WebDavCoreError('TRANSPORT_FAILED', 'GET');
    }
  }

  async close(resource: ReadOnlyNetworkFileHandle | ReadOnlyNetworkSession): Promise<void> {
    // ReadOnlyNetworkSession is a class and the only union member that has no file `kind`
    // (its kind lives on `session.handle`), so a discriminant read cannot narrow this union.
    // instanceof narrows it explicitly and keeps the file branch below unchanged.
    if (!(resource instanceof ReadOnlyNetworkSession)) {
      const index: number = this.files.findIndex((record: WebDavFileRecord): boolean => record.handle.id === resource.id);
      if (index >= 0) this.files.splice(index, 1);
      recordDiagnostic({ level: 'debug', category: 'network', eventCode: 'NETWORK_CLOSE', protocol: 'webdav' });
      return;
    }
    for (let index: number = this.files.length - 1; index >= 0; index -= 1) {
      if (this.files[index].session.handle.id === resource.handle.id) this.files.splice(index, 1);
    }
    resource.close();
    recordDiagnostic({ level: 'debug', category: 'network', eventCode: 'NETWORK_CLOSE', protocol: 'webdav' });
  }

  private async requestText(session: ReadOnlyNetworkSession, request: WebDavRequest): Promise<WebDavXmlResponse> {
    const response: WebDavTransportResponse = await this.send(session, request, 'text');
    if (typeof response.body !== 'string') throw new WebDavCoreError('TRANSPORT_FAILED', 'text');
    return { status: response.status, body: response.body };
  }

  private async requestBytes(session: ReadOnlyNetworkSession, request: WebDavRequest): Promise<WebDavHttpResponse> {
    const response: WebDavTransportResponse = await this.send(session, request, 'bytes');
    if (!(response.body instanceof ArrayBuffer)) throw new WebDavCoreError('TRANSPORT_FAILED', 'bytes');
    return { status: response.status, headers: response.headers, body: response.body };
  }

  private async send(session: ReadOnlyNetworkSession, request: WebDavRequest,
    expected: 'text' | 'bytes'): Promise<WebDavTransportResponse> {
    this.ensureOpen(session);
    const credentials: WebDavTransportCredentials | undefined = session.useCredentials(
      (username: string, password: string): WebDavTransportCredentials | undefined =>
        username.length === 0 && password.length === 0 ? undefined : {
          username,
          password,
          authenticationType: this.authenticationType
        });
    try {
      recordDiagnostic({ level: 'debug', category: 'network', eventCode: 'NETWORK_REQUEST', protocol: 'webdav', state: 'pending' });
      return await this.transport.request(buildWebDavUrl(session.endpoint as WebDavEndpoint, request.path), {
        request,
        headers: request.headers,
        expected,
        connectTimeoutMs: CONNECT_TIMEOUT_MS,
        readTimeoutMs: READ_TIMEOUT_MS,
        maxRedirects: 0,
        usingCache: false,
        remoteValidation: 'system',
        credentials
      });
    } catch (_) {
      recordDiagnostic({ level: 'warn', category: 'network', eventCode: 'NETWORK_ERROR', protocol: 'webdav', state: 'error' });
      throw new WebDavCoreError('TRANSPORT_FAILED', request.method);
    }
  }

  private ensureOpen(session: ReadOnlyNetworkSession): void {
    if (!session.isOpen()) throw new WebDavCoreError('PROTOCOL_ERROR', 'session');
  }

  private newId(kind: string): string {
    const id: string = `${kind}-${this.nextId}`;
    this.nextId += 1;
    return id;
  }
}

export function buildWebDavUrl(endpoint: WebDavEndpoint, path: string): string {
  const safePath: string = normalizeWebDavPath(endpoint, path);
  const port: string = endpoint.port === undefined ? '' : `:${endpoint.port}`;
  return `${endpoint.scheme}://${endpoint.host}${port}${safePath}`;
}
