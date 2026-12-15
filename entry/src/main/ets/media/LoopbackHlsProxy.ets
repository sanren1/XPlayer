import socket from '@ohos.net.socket';
import cryptoFramework from '@ohos.security.cryptoFramework';
import { util } from '@kit.ArkTS';
import type { SavedServer } from '../data/ServerModel';
import { recordDiagnostic } from '../diagnostics/DiagnosticLog';
import { MediaServerClient, MediaServerUpstreamResponse } from './MediaServerClient';
import { rewriteHlsPlaylist } from './MediaServerCore';

const SOCKET_TIMEOUT_MS: number = 5000;
const MAX_PROXY_CONNECTIONS: number = 16;
const MAX_REQUEST_BYTES: number = 8192;
const MAX_ROUTE_ENTRIES: number = 8192;
const SEND_CHUNK_BYTES: number = 65536;

interface HlsConnectionState {
  readonly connection: socket.TCPSocketConnection;
  readonly buffer: Uint8Array;
  used: number;
  closed: boolean;
  processing: boolean;
  timeout: number;
  readonly onMessage: (info: socket.SocketMessageInfo) => void;
  readonly onClose: () => void;
  readonly onError: (error: Error) => void;
}

interface ParsedHttpRequest {
  readonly method: string;
  readonly targetPath: string;
  readonly rangeHeader?: string;
}

/** Loopback-only HTTP/1.1 HLS proxy that attaches Jellyfin/Emby auth headers upstream without leaking tokens in URLs. */
export class LoopbackHlsProxy {
  private server: socket.TCPSocketServer | undefined;
  private targetServer: SavedServer | undefined;
  private accessToken: string = '';
  private client: MediaServerClient | undefined;
  private capability: string = '';
  private localPort: number = 0;
  private nextRouteId: number = 1;
  private readonly idToUrl: Map<string, string> = new Map<string, string>();
  private readonly urlToId: Map<string, string> = new Map<string, string>();
  private readonly connections: Map<number, HlsConnectionState> = new Map<number, HlsConnectionState>();
  private closed: boolean = false;

  private readonly onConnect: (connection: socket.TCPSocketConnection) => void =
    (connection: socket.TCPSocketConnection): void => { this.accept(connection); };

  private readonly onServerError: (error: Error) => void = (_error: Error): void => {
    void this.close().catch((): void => undefined);
  };

  async start(
    server: SavedServer,
    token: string,
    masterUpstreamUrl: string,
    client?: MediaServerClient
  ): Promise<string> {
    if (this.server !== undefined || this.closed) {
      throw new Error('HLS_PROXY_ALREADY_STARTED');
    }
    try {
      const random: cryptoFramework.DataBlob = await cryptoFramework.createRandom().generateRandom(32);
      if (this.closed) {
        throw new Error('HLS_PROXY_CLOSED');
      }
      const capability: string = Array.from(random.data)
        .map((byte: number): string => byte.toString(16).padStart(2, '0'))
        .join('');

      const tcpServer: socket.TCPSocketServer = socket.constructTCPSocketServerInstance();
      this.server = tcpServer;
      await tcpServer.listen({ address: '127.0.0.1', port: 0 });
      if (this.closed) {
        await tcpServer.close().catch((): void => {});
        throw new Error('HLS_PROXY_CLOSED');
      }
      const local: socket.NetAddress = await tcpServer.getLocalAddress();
      const port: number | undefined = local.port;
      if (local.address !== '127.0.0.1' || port === undefined || !Number.isInteger(port) || port <= 0 || port > 65535) {
        throw new Error('HLS_PROXY_BIND_FAILED');
      }
      await tcpServer.setExtraOptions({ receiveBufferSize: MAX_REQUEST_BYTES, socketTimeout: SOCKET_TIMEOUT_MS });
      if (this.closed) {
        throw new Error('HLS_PROXY_CLOSED');
      }

      this.targetServer = server;
      this.accessToken = token;
      this.client = client !== undefined ? client : new MediaServerClient();
      this.capability = capability;
      this.localPort = port;

      tcpServer.on('connect', this.onConnect);
      tcpServer.on('error', this.onServerError);
      return this.registerUrl(masterUpstreamUrl);
    } catch (_) {
      await this.close();
      throw new Error('HLS_PROXY_START_FAILED');
    }
  }

  async close(): Promise<void> {
    if (this.closed) {
      return;
    }
    this.closed = true;
    const tcpServer: socket.TCPSocketServer | undefined = this.server;
    this.server = undefined;
    this.targetServer = undefined;
    this.accessToken = '';
    this.client = undefined;
    this.capability = '';
    this.localPort = 0;
    this.idToUrl.clear();
    this.urlToId.clear();

    if (tcpServer !== undefined) {
      try { tcpServer.off('connect', this.onConnect); } catch (_) {}
      try { tcpServer.off('error', this.onServerError); } catch (_) {}
    }
    for (const state of this.connections.values()) {
      this.closeConnection(state);
    }
    if (tcpServer !== undefined) {
      try { await tcpServer.close(); } catch (_) {}
    }
  }

  private registerUrl(upstreamUrl: string): string {
    const existingId: string | undefined = this.urlToId.get(upstreamUrl);
    if (existingId !== undefined) {
      // Refresh insertion order for LRU eviction.
      this.idToUrl.delete(existingId);
      this.idToUrl.set(existingId, upstreamUrl);
      return `http://127.0.0.1:${this.localPort}/${this.capability}/r/${existingId}`;
    }

    if (this.idToUrl.size >= MAX_ROUTE_ENTRIES) {
      this.evictOldestRoute();
    }

    const id: string = String(this.nextRouteId);
    this.nextRouteId += 1;
    this.idToUrl.set(id, upstreamUrl);
    this.urlToId.set(upstreamUrl, id);
    return `http://127.0.0.1:${this.localPort}/${this.capability}/r/${id}`;
  }

  private evictOldestRoute(): void {
    for (const key of this.idToUrl.keys()) {
      if (key === '1') {
        continue;
      }
      const evictedUrl: string | undefined = this.idToUrl.get(key);
      this.idToUrl.delete(key);
      if (evictedUrl !== undefined) {
        this.urlToId.delete(evictedUrl);
      }
      return;
    }
  }

  private accept(connection: socket.TCPSocketConnection): void {
    if (this.closed || this.connections.size >= MAX_PROXY_CONNECTIONS) {
      try { void connection.close().catch((): void => undefined); } catch (_) {}
      return;
    }
    const state: HlsConnectionState = {
      connection: connection,
      buffer: new Uint8Array(MAX_REQUEST_BYTES),
      used: 0,
      closed: false,
      processing: false,
      timeout: 0,
      onMessage: (info: socket.SocketMessageInfo): void => { this.receive(state, info.message); },
      onClose: (): void => { this.closeConnection(state); },
      onError: (_error: Error): void => { this.closeConnection(state); }
    };
    state.timeout = setTimeout((): void => this.closeConnection(state), SOCKET_TIMEOUT_MS);
    this.connections.set(connection.clientId, state);
    connection.on('message', state.onMessage);
    connection.on('close', state.onClose);
    connection.on('error', state.onError);
  }

  private receive(state: HlsConnectionState, message: ArrayBuffer): void {
    if (state.closed || state.processing || this.closed) {
      return;
    }
    const bytes: Uint8Array = new Uint8Array(message);
    if (bytes.length === 0 || state.used + bytes.length > MAX_REQUEST_BYTES) {
      this.closeConnection(state);
      return;
    }
    state.buffer.set(bytes, state.used);
    state.used += bytes.length;
    const headerEnd: number = findHeaderEnd(state.buffer, state.used);
    if (headerEnd < 0) {
      return;
    }
    state.processing = true;
    clearTimeout(state.timeout);

    const requestText: string | undefined = decodeAscii(state.buffer.subarray(0, headerEnd));
    if (requestText === undefined) {
      this.closeConnection(state);
      return;
    }
    void this.handleRequest(state, requestText)
      .then((status: number): void => {
        recordDiagnostic({
          level: 'debug',
          category: 'network',
          eventCode: 'NETWORK_PROXY',
          platformCode: status
        });
      })
      .catch((): void => undefined)
      .finally((): void => this.closeConnection(state));
  }

  private async handleRequest(state: HlsConnectionState, rawRequest: string): Promise<number> {
    const parsed: ParsedHttpRequest | undefined = parseHttpRequest(rawRequest);
    if (parsed === undefined) {
      await this.sendError(state, 400, 'Bad Request');
      return 400;
    }
    if (parsed.method !== 'GET' && parsed.method !== 'HEAD') {
      await this.sendError(state, 405, 'Method Not Allowed');
      return 405;
    }
    const routePrefix: string = `/${this.capability}/r/`;
    if (this.capability.length === 0 || !parsed.targetPath.startsWith(routePrefix)) {
      await this.sendError(state, 404, 'Not Found');
      return 404;
    }
    const routeId: string = parsed.targetPath.slice(routePrefix.length);
    const upstreamUrl: string | undefined = this.idToUrl.get(routeId);
    const targetServer: SavedServer | undefined = this.targetServer;
    const client: MediaServerClient | undefined = this.client;
    if (upstreamUrl === undefined || targetServer === undefined || client === undefined || this.closed) {
      await this.sendError(state, 404, 'Not Found');
      return 404;
    }

    let upstream: MediaServerUpstreamResponse;
    try {
      upstream = await client.fetchUpstream(targetServer, this.accessToken, upstreamUrl, parsed.rangeHeader);
    } catch (_) {
      await this.sendError(state, 502, 'Bad Gateway');
      return 502;
    }

    if (state.closed || this.closed) {
      return 499;
    }

    const isHead: boolean = parsed.method === 'HEAD';
    if (upstream.status >= 200 && upstream.status < 300 && isM3u8Response(upstreamUrl, upstream.contentType)) {
      const decoder: util.TextDecoder = util.TextDecoder.create('utf-8', { ignoreBOM: true });
      const rawPlaylist: string = decoder.decodeToString(new Uint8Array(upstream.body));
      const rewritten: string = rewriteHlsPlaylist(
        rawPlaylist,
        upstreamUrl,
        (resolvedUrl: string): string => this.registerUrl(resolvedUrl)
      );
      const encoded: Uint8Array = new util.TextEncoder().encodeInto(rewritten);
      const headerText: string =
        `HTTP/1.1 200 OK\r\n` +
        `Content-Type: application/vnd.apple.mpegurl\r\n` +
        `Content-Length: ${encoded.byteLength}\r\n` +
        `Cache-Control: no-store\r\n` +
        `Connection: close\r\n\r\n`;
      await this.sendAscii(state, headerText);
      if (!isHead && encoded.byteLength > 0) {
        await this.sendBytes(state, encoded);
      }
      return 200;
    }

    const status: number = upstream.status === 206 ? 206 : (upstream.status >= 200 && upstream.status < 600 ? upstream.status : 502);
    const safeContentType: string = sanitizeHeaderValue(upstream.contentType) || 'application/octet-stream';
    const bodyBytes: Uint8Array = new Uint8Array(upstream.body);
    const headerText: string =
      `HTTP/1.1 ${status} ${statusReason(status)}\r\n` +
      `Content-Type: ${safeContentType}\r\n` +
      `Content-Length: ${bodyBytes.byteLength}\r\n` +
      `Accept-Ranges: bytes\r\n` +
      `Cache-Control: no-store\r\n` +
      `Connection: close\r\n\r\n`;
    await this.sendAscii(state, headerText);
    if (!isHead && bodyBytes.byteLength > 0) {
      await this.sendBytes(state, bodyBytes);
    }
    return status;
  }

  private async sendError(state: HlsConnectionState, status: number, reason: string): Promise<void> {
    if (state.closed || this.closed) {
      return;
    }
    const headerText: string =
      `HTTP/1.1 ${status} ${reason}\r\n` +
      `Content-Length: 0\r\n` +
      `Cache-Control: no-store\r\n` +
      `Connection: close\r\n\r\n`;
    await this.sendAscii(state, headerText);
  }

  private async sendAscii(state: HlsConnectionState, text: string): Promise<void> {
    const bytes: Uint8Array = new Uint8Array(text.length);
    for (let i: number = 0; i < text.length; i++) {
      bytes[i] = text.charCodeAt(i) & 0x7F;
    }
    await this.sendBytes(state, bytes);
  }

  private async sendBytes(state: HlsConnectionState, bytes: Uint8Array): Promise<void> {
    for (let offset: number = 0; offset < bytes.byteLength; offset += SEND_CHUNK_BYTES) {
      if (state.closed || this.closed) {
        throw new Error('HLS_PROXY_CLIENT_GONE');
      }
      const end: number = Math.min(offset + SEND_CHUNK_BYTES, bytes.byteLength);
      const slice: ArrayBuffer = bytes.buffer.slice(bytes.byteOffset + offset, bytes.byteOffset + end) as ArrayBuffer;
      await state.connection.send({ data: slice });
    }
  }

  private closeConnection(state: HlsConnectionState): void {
    if (state.closed) {
      return;
    }
    state.closed = true;
    clearTimeout(state.timeout);
    this.connections.delete(state.connection.clientId);
    try { state.connection.off('message', state.onMessage); } catch (_) {}
    try { state.connection.off('close', state.onClose); } catch (_) {}
    try { state.connection.off('error', state.onError); } catch (_) {}
    try { void state.connection.close().catch((): void => undefined); } catch (_) {}
  }
}

function findHeaderEnd(buffer: Uint8Array, length: number): number {
  for (let index: number = 3; index < length; index += 1) {
    if (buffer[index - 3] === 13 && buffer[index - 2] === 10 && buffer[index - 1] === 13 && buffer[index] === 10) {
      return index + 1;
    }
  }
  return -1;
}

function decodeAscii(bytes: Uint8Array): string | undefined {
  let value: string = '';
  for (let i: number = 0; i < bytes.length; i++) {
    const byte: number = bytes[i];
    if ((byte < 32 && byte !== 13 && byte !== 10) || byte > 126) {
      return undefined;
    }
    value += String.fromCharCode(byte);
  }
  return value;
}

function parseHttpRequest(raw: string): ParsedHttpRequest | undefined {
  const lines: Array<string> = raw.split('\r\n');
  if (lines.length === 0) {
    return undefined;
  }
  const requestParts: Array<string> = lines[0].split(' ');
  if (requestParts.length < 2) {
    return undefined;
  }
  const method: string = requestParts[0].toUpperCase();
  const rawTarget: string = requestParts[1];
  const queryIdx: number = rawTarget.indexOf('?');
  const targetPath: string = queryIdx >= 0 ? rawTarget.slice(0, queryIdx) : rawTarget;
  let rangeHeader: string | undefined = undefined;
  for (let i: number = 1; i < lines.length; i++) {
    const line: string = lines[i];
    if (line.length === 0) {
      break;
    }
    const colonIdx: number = line.indexOf(':');
    if (colonIdx <= 0) {
      continue;
    }
    const name: string = line.slice(0, colonIdx).trim().toLowerCase();
    if (name === 'range') {
      const value: string = line.slice(colonIdx + 1).trim();
      if (value.length > 0) {
        rangeHeader = value;
      }
    }
  }
  if (rangeHeader !== undefined) {
    return { method: method, targetPath: targetPath, rangeHeader: rangeHeader };
  }
  return { method: method, targetPath: targetPath };
}

function isM3u8Response(upstreamUrl: string, contentType: string): boolean {
  const lowerType: string = contentType.toLowerCase();
  if (lowerType.includes('mpegurl') || lowerType.includes('m3u8')) {
    return true;
  }
  const queryIdx: number = upstreamUrl.indexOf('?');
  const pathPart: string = (queryIdx >= 0 ? upstreamUrl.slice(0, queryIdx) : upstreamUrl).toLowerCase();
  return pathPart.endsWith('.m3u8');
}

function sanitizeHeaderValue(value: string): string {
  return value.replace(/[\r\n\0]/g, '').trim();
}

function statusReason(status: number): string {
  if (status === 200) return 'OK';
  if (status === 206) return 'Partial Content';
  if (status === 400) return 'Bad Request';
  if (status === 401) return 'Unauthorized';
  if (status === 403) return 'Forbidden';
  if (status === 404) return 'Not Found';
  if (status === 405) return 'Method Not Allowed';
  if (status === 416) return 'Range Not Satisfiable';
  if (status === 502) return 'Bad Gateway';
  return 'Status';
}
