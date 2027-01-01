import socket from '@ohos.net.socket';
import { recordDiagnostic } from '../diagnostics/DiagnosticLog';
import cryptoFramework from '@ohos.security.cryptoFramework';
import type { ReadOnlyNetworkFileHandle, ReadOnlyNetworkRange, ReadOnlyNetworkSource } from './ReadOnlyNetworkSource';
import {
  MAX_RANGE_PROXY_CONNECTIONS,
  MAX_RANGE_PROXY_REQUEST_BYTES,
  ReadOnlyRangeProxyCore,
  ReadOnlyRangeProxyFile,
  ReadOnlyRangeProxyOptions
} from './ReadOnlyRangeProxyCore';

const SOCKET_TIMEOUT_MS: number = 120000;
const REQUEST_HEADER_TIMEOUT_MS: number = 5000;
const SEND_SLICE_BYTES: number = 64 * 1024;

interface ProxyConnectionState {
  readonly connection: socket.TCPSocketConnection;
  readonly buffer: Uint8Array;
  used: number;
  closed: boolean;
  processing: boolean;
  timeout: number;
  abortResolve?: () => void;
  abortSignal: Promise<void>;
  readonly onMessage: (info: socket.SocketMessageInfo) => void;
  readonly onClose: () => void;
  readonly onError: (error: Error) => void;
}

/** One-file, loopback-only HTTP Range lease for a read-only network source. */
export class LoopbackWebDavRangeProxy {
  private server: socket.TCPSocketServer | undefined;
  private core: ReadOnlyRangeProxyCore | undefined;
  private readonly connections: Map<number, ProxyConnectionState> = new Map<number, ProxyConnectionState>();
  private closed: boolean = false;
  private readonly onConnect: (connection: socket.TCPSocketConnection) => void =
    (connection: socket.TCPSocketConnection): void => { this.accept(connection); };
  private readonly onServerError: (error: Error) => void = (_error: Error): void => {
    void this.close().catch((): void => undefined);
  };

  start(source: ReadOnlyNetworkSource, file: ReadOnlyNetworkFileHandle, bufferMb: number = 16): Promise<string> {
    const bufferBytes: number = Number.isFinite(bufferMb) && bufferMb > 0 ? Math.floor(bufferMb * 1024 * 1024) : 0;
    return this.startFile({ size: file.size, readAt: (range: ReadOnlyNetworkRange): Promise<ArrayBuffer> => source.readAt(file, range),
      close: (): Promise<void> => source.close(file) }, { bufferBytes });
  }

  async startFile(file: ReadOnlyRangeProxyFile, options: ReadOnlyRangeProxyOptions): Promise<string> {
    if (this.server !== undefined || this.core !== undefined || this.closed) throw new Error('RANGE_PROXY_ALREADY_STARTED');
    let core: ReadOnlyRangeProxyCore | undefined;
    try {
      const random: cryptoFramework.DataBlob = await cryptoFramework.createRandom().generateRandom(32);
      if (this.closed) throw new Error('RANGE_PROXY_CLOSED');
      const capability: string = Array.from(random.data).map((byte: number): string => byte.toString(16).padStart(2, '0')).join('');
      core = new ReadOnlyRangeProxyCore(file, capability, options);
      this.core = core;

      const server: socket.TCPSocketServer = socket.constructTCPSocketServerInstance();
      this.server = server;
      await server.listen({ address: '127.0.0.1', port: 0 });
      if (this.closed) {
        await server.close().catch((): void => {});
        throw new Error('RANGE_PROXY_CLOSED');
      }
      const local: socket.NetAddress = await server.getLocalAddress();
      // NetAddress.port is optional in the API 26 typings, so narrow it once here instead of
      // dereferencing the optional property repeatedly (ArkTS does not narrow `local.port`).
      const port: number | undefined = local.port;
      if (local.address !== '127.0.0.1' || port === undefined || !Number.isInteger(port) || port <= 0 || port > 65535) {
        throw new Error('RANGE_PROXY_BIND_FAILED');
      }
      await server.setExtraOptions({ receiveBufferSize: MAX_RANGE_PROXY_REQUEST_BYTES, socketTimeout: SOCKET_TIMEOUT_MS });
      if (this.closed) throw new Error('RANGE_PROXY_CLOSED');
      server.on('connect', this.onConnect);
      server.on('error', this.onServerError);
      return `http://127.0.0.1:${port}${options.btStream === true ? '/stream/' : '/'}${capability}`;
    } catch (_) {
      await this.close();
      if (core === undefined) await file.close();
      throw new Error('RANGE_PROXY_START_FAILED');
    }
  }

  getLastReadOffset(): number {
    return this.core?.getLastReadOffset() ?? 0;
  }

  resetCache(): void {
    this.core?.resetCache();
  }

  async close(): Promise<void> {
    if (this.closed) return;
    this.closed = true;
    const server: socket.TCPSocketServer | undefined = this.server;
    const core: ReadOnlyRangeProxyCore | undefined = this.core;
    this.server = undefined;
    this.core = undefined;
    if (server !== undefined) {
      try { server.off('connect', this.onConnect); } catch (_) { }
      try { server.off('error', this.onServerError); } catch (_) { }
    }
    for (const state of this.connections.values()) this.closeConnection(state);
    if (server !== undefined) {
      try { await server.close(); } catch (_) { }
    }
    if (core !== undefined) await core.close();
  }

  private accept(connection: socket.TCPSocketConnection): void {
    if (this.closed || this.core === undefined || this.connections.size >= MAX_RANGE_PROXY_CONNECTIONS) {
      try { void connection.close().catch((): void => undefined); } catch (_) { }
      return;
    }
    let abortResolve: (() => void) | undefined;
    const abortSignal: Promise<void> = new Promise<void>((resolve): void => {
      abortResolve = resolve;
    });
    const state: ProxyConnectionState = {
      connection,
      buffer: new Uint8Array(MAX_RANGE_PROXY_REQUEST_BYTES),
      used: 0,
      closed: false,
      processing: false,
      timeout: 0,
      abortResolve,
      abortSignal,
      onMessage: (info: socket.SocketMessageInfo): void => { this.receive(state, info.message); },
      onClose: (): void => { this.closeConnection(state); },
      onError: (_error: Error): void => { this.closeConnection(state); }
    };
    state.timeout = setTimeout((): void => this.closeConnection(state), REQUEST_HEADER_TIMEOUT_MS);
    this.connections.set(connection.clientId, state);
    connection.on('message', state.onMessage);
    connection.on('close', state.onClose);
    connection.on('error', state.onError);
    // TCPSocketConnection exposes no setExtraOptions on API 26; buffer size and socket timeout
    // are configured once on the server above and inherited by accepted connections.
  }

  private receive(state: ProxyConnectionState, message: ArrayBuffer): void {
    if (state.closed || state.processing || this.closed) return;
    const bytes: Uint8Array = new Uint8Array(message);
    if (bytes.length === 0 || state.used + bytes.length > MAX_RANGE_PROXY_REQUEST_BYTES) {
      this.closeConnection(state);
      return;
    }
    state.buffer.set(bytes, state.used);
    state.used += bytes.length;
    const headerEnd: number = findHeaderEnd(state.buffer, state.used);
    if (headerEnd < 0) return;
    state.processing = true;
    const request: string | undefined = decodeAscii(state.buffer.subarray(0, state.used));
    if (request === undefined) {
      this.closeConnection(state);
      return;
    }
    const core: ReadOnlyRangeProxyCore | undefined = this.core;
    if (core === undefined) {
      this.closeConnection(state);
      return;
    }
    // The request is complete: the header-read timeout no longer applies to a long stream.
    clearTimeout(state.timeout);
    // Each send is awaited (backpressure); a closed connection stops the source reads promptly.
    void core.serve(request,
      async (chunk: Uint8Array): Promise<void> => {
        for (let offset: number = 0; offset < chunk.byteLength; offset += SEND_SLICE_BYTES) {
          if (state.closed || this.closed) throw new Error('RANGE_PROXY_CLIENT_GONE');
          const end: number = Math.min(offset + SEND_SLICE_BYTES, chunk.byteLength);
          await state.connection.send({
            data: chunk.buffer.slice(chunk.byteOffset + offset, chunk.byteOffset + end) as ArrayBuffer
          });
        }
      },
      (): boolean => state.closed || this.closed,
      state.abortSignal
    ).then((status: number): void => {
      // Temporary: numeric HTTP status only, to confirm on device what mpv/AVPlayer was answered.
      recordDiagnostic({
        level: 'debug',
        category: 'network',
        eventCode: 'NETWORK_PROXY',
        platformCode: status,
        quantity: status === 400 ? core.lastRejectCode() : -1
      });
    }).catch((): void => undefined).finally((): void => this.closeConnection(state));
  }

  private closeConnection(state: ProxyConnectionState): void {
    if (state.closed) return;
    state.closed = true;
    state.abortResolve?.();
    state.abortResolve = undefined;
    clearTimeout(state.timeout);
    this.connections.delete(state.connection.clientId);
    try { state.connection.off('message', state.onMessage); } catch (_) { }
    try { state.connection.off('close', state.onClose); } catch (_) { }
    try { state.connection.off('error', state.onError); } catch (_) { }
    try { void state.connection.close().catch((): void => undefined); } catch (_) { }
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
  for (const byte of bytes) {
    if ((byte < 32 && byte !== 9 && byte !== 13 && byte !== 10) || byte > 126) return undefined;
    value += String.fromCharCode(byte);
  }
  return value;
}
