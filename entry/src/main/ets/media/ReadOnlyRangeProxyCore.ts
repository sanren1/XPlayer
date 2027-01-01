import type { ReadOnlyNetworkRange } from './ReadOnlyNetworkSource';

export const MAX_RANGE_PROXY_REQUEST_BYTES: number = 16384;
export const MAX_RANGE_PROXY_READ_BYTES: number = 1048576;
export const MAX_RANGE_PROXY_CONNECTIONS: number = 8;
const TAIL_PROBE_MAX_BYTES: number = 2 * 1024 * 1024;
const BT_RETRY_BACKOFF_MS: number = 120;
const SINGLE_VALUE_HEADERS: Set<string> = new Set<string>(['host', 'content-length', 'transfer-encoding', 'range']);

export function inferVideoContentType(filePath?: string): string {
  if (filePath === undefined || filePath.length === 0) return 'application/octet-stream';
  const slash: number = Math.max(filePath.lastIndexOf('/'), filePath.lastIndexOf('\\'));
  const name: string = slash >= 0 ? filePath.slice(slash + 1) : filePath;
  const dot: number = name.lastIndexOf('.');
  if (dot <= 0 || dot === name.length - 1) return 'application/octet-stream';
  const ext: string = name.slice(dot + 1).toLowerCase();
  switch (ext) {
    case 'mkv':
      return 'video/x-matroska';
    case 'mp4':
    case 'm4v':
      return 'video/mp4';
    case 'webm':
      return 'video/webm';
    case 'ts':
    case 'm2ts':
      return 'video/mp2t';
    case 'mov':
      return 'video/quicktime';
    case 'avi':
      return 'video/x-msvideo';
    default:
      return 'application/octet-stream';
  }
}

export interface ReadOnlyRangeProxyFile {
  readonly size: number;
  readAt(range: ReadOnlyNetworkRange): Promise<ArrayBuffer>;
  close(): Promise<void>;
}

export interface ReadOnlyRangeProxyOptions {
  readonly bufferBytes?: number;
  readonly chunkBytes?: number;
  readonly btStream?: boolean;
  readonly contentType?: string;
}

interface ProxyReply {
  readonly status: number;
  readonly head: Uint8Array;
  readonly range?: ReadOnlyNetworkRange;
}

function raceAbort<T>(work: Promise<T>, aborted: () => boolean, abortSignal?: Promise<void>): Promise<T | undefined> {
  if (aborted()) {
    work.catch((): void => undefined);
    return Promise.resolve(undefined);
  }
  if (abortSignal === undefined) {
    return work;
  }
  work.catch((): void => undefined);
  let flag: boolean = false;
  const cancelled: Promise<undefined> = abortSignal.then((): undefined => {
    flag = true;
    return undefined;
  });
  return Promise.race([work, cancelled]).then((value: T | undefined): T | undefined => flag || aborted() ? undefined : value);
}

function delayAbortable(ms: number, aborted: () => boolean, abortSignal?: Promise<void>): Promise<boolean> {
  if (aborted() || ms <= 0) return Promise.resolve(!aborted());
  return new Promise<boolean>((resolve: (ok: boolean) => void): void => {
    let settled: boolean = false;
    const timer: number = setTimeout((): void => {
      if (!settled) {
        settled = true;
        resolve(!aborted());
      }
    }, ms);
    if (abortSignal !== undefined) {
      abortSignal.then((): void => {
        if (!settled) {
          settled = true;
          clearTimeout(timer);
          resolve(false);
        }
      });
    }
  });
}

function errorReply(status: number, reason: string, contentRange?: string): ProxyReply {
  return { status, head: response(status, reason, 0, contentRange, true) };
}

export class ReadOnlyRangeProxyCore {
  private readonly file: ReadOnlyRangeProxyFile;
  private readonly capability: string;
  private readonly btStream: boolean;
  private readonly contentType: string;
  private readonly chunkBytes: number;
  private readonly cacheEnabled: boolean;
  private readonly maxChunks: number;
  private readonly totalChunks: number;
  private readonly chunkCache: Map<number, Promise<Uint8Array>> = new Map<number, Promise<Uint8Array>>();
  private prefetchEpoch: number = 0;
  private prefetching: boolean = false;
  private prefetchAnchor: number = -1;
  private open: boolean = true;
  private activeReads: number = 0;
  private lastDemandOffset: number = 0;
  private rejectCode: number = 0;

  constructor(file: ReadOnlyRangeProxyFile, capability: string, options?: ReadOnlyRangeProxyOptions) {
    if (!Number.isSafeInteger(file.size) || file.size < 0 || !/^[0-9a-f]{64}$/.test(capability)) {
      throw new Error('RANGE_PROXY_INVALID_SOURCE');
    }
    this.file = file;
    this.capability = capability;
    this.btStream = options?.btStream === true;
    const rawType: string | undefined = options?.contentType;
    this.contentType = rawType !== undefined && rawType.length > 0 && /^[\x20-\x7e]+$/.test(rawType)
      ? rawType : 'application/octet-stream';
    const rawChunk: number | undefined = options?.chunkBytes;
    this.chunkBytes = rawChunk !== undefined && Number.isSafeInteger(rawChunk) && rawChunk > 0
      ? rawChunk : MAX_RANGE_PROXY_READ_BYTES;
    const rawBuffer: number | undefined = options?.bufferBytes;
    const bufferBytes: number = rawBuffer !== undefined && Number.isFinite(rawBuffer) && rawBuffer > 0
      ? Math.floor(rawBuffer) : 0;
    this.cacheEnabled = bufferBytes > 0 && file.size > 0;
    this.maxChunks = this.cacheEnabled ? Math.max(2, Math.floor(bufferBytes / this.chunkBytes)) : 0;
    this.totalChunks = file.size > 0 ? Math.ceil(file.size / this.chunkBytes) : 0;
  }

  /** Whole response in memory; for small replies and tests. Production uses serve(). */
  async handleRequest(request: string): Promise<Uint8Array> {
    const chunks: Uint8Array[] = [];
    await this.serve(request, async (chunk: Uint8Array): Promise<void> => { chunks.push(chunk); }, (): boolean => false);
    let total: number = 0;
    for (const chunk of chunks) total += chunk.length;
    const result: Uint8Array = new Uint8Array(total);
    let at: number = 0;
    for (const chunk of chunks) { result.set(chunk, at); at += chunk.length; }
    return result;
  }

  /**
   * Answers one request through send(), awaiting each piece (backpressure) and holding at most one
   * piece of the file in memory when caching is off, or serving from a bounded sliding-window
   * read-ahead cache when bufferBytes > 0. Returns the HTTP status; stops reading as soon as aborted() is true.
   */
  async serve(
    request: string,
    send: (chunk: Uint8Array) => Promise<void>,
    aborted: () => boolean,
    abortSignal?: Promise<void>
  ): Promise<number> {
    const reply: ProxyReply = this.prepare(request);
    const range: ReadOnlyNetworkRange | undefined = reply.range;
    if (range === undefined) {
      await send(reply.head);
      return reply.status;
    }
    this.activeReads += 1;
    try {
      const end: number = range.offset + range.length;
      const isTailProbe: boolean = range.offset > 0 &&
        end >= this.file.size - TAIL_PROBE_MAX_BYTES &&
        range.length <= TAIL_PROBE_MAX_BYTES;
      let offset: number = range.offset;
      if (!isTailProbe) this.lastDemandOffset = offset;
      // Read the first piece before the header so a source failure can still answer 502.
      let piece: Uint8Array;
      try {
        const firstResult: Uint8Array | undefined = await this.readPieceWithRetry(
          offset, end, isTailProbe, aborted, abortSignal
        );
        if (firstResult === undefined) return 410;
        piece = firstResult;
      } catch (_) {
        if (aborted()) return 410;
        const status: number = this.open ? 502 : 410;
        await send(response(status, status === 502 ? 'Bad Gateway' : 'Gone'));
        return status;
      }
      if (!this.open || aborted()) {
        if (!aborted()) await send(response(410, 'Gone'));
        return 410;
      }
      if (this.cacheEnabled && !isTailProbe) this.onChunkAccessed(Math.floor(offset / this.chunkBytes));
      await send(reply.head);
      for (;;) {
        await send(piece);
        offset += piece.length;
        if (offset >= end || !this.open || aborted()) return reply.status;
        if (!isTailProbe) this.lastDemandOffset = offset;
        const nextPiece: Uint8Array | undefined = await this.readPieceWithRetry(
          offset, end, isTailProbe, aborted, abortSignal
        );
        if (nextPiece === undefined || !this.open || aborted()) return reply.status;
        piece = nextPiece;
        if (this.cacheEnabled && !isTailProbe) this.onChunkAccessed(Math.floor(offset / this.chunkBytes));
      }
    } catch (_) {
      return 0; // mid-stream failure: the caller closes the connection and the client sees a short body
    } finally {
      this.activeReads -= 1;
    }
  }

  private async readPieceWithRetry(
    offset: number,
    end: number,
    isTailProbe: boolean,
    aborted: () => boolean,
    abortSignal?: Promise<void>
  ): Promise<Uint8Array | undefined> {
    const maxRetries: number = 5;
    for (let attempt: number = 0; ; attempt += 1) {
      try {
        return await raceAbort(this.readNextPiece(offset, end, isTailProbe), aborted, abortSignal);
      } catch (err) {
        if (aborted()) return undefined;
        const msg: string = err instanceof Error ? err.message : (typeof err === 'string' ? err : '');
        if (this.open && msg.includes('BT_RANGE_SUPERSEDED') && attempt < maxRetries) {
          const ok: boolean = await delayAbortable(BT_RETRY_BACKOFF_MS, aborted, abortSignal);
          if (!ok || !this.open) return undefined;
          continue;
        }
        throw err;
      }
    }
  }

  private async readNextPiece(offset: number, end: number, bypassCache: boolean = false): Promise<Uint8Array> {
    if (!this.cacheEnabled || bypassCache) {
      const remaining: number = end - offset;
      const length: number = bypassCache && remaining <= TAIL_PROBE_MAX_BYTES
        ? remaining
        : Math.min(this.chunkBytes, remaining);
      return this.readPiece(offset, length);
    }
    const chunkIndex: number = Math.floor(offset / this.chunkBytes);
    const chunkStart: number = chunkIndex * this.chunkBytes;
    const chunkEnd: number = Math.min(this.file.size, chunkStart + this.chunkBytes);
    const sliceStart: number = offset - chunkStart;
    const sliceEnd: number = Math.min(end, chunkEnd) - chunkStart;
    const chunk: Uint8Array = await this.getChunk(chunkIndex);
    return sliceStart === 0 && sliceEnd === chunk.length ? chunk : chunk.subarray(sliceStart, sliceEnd);
  }

  private getChunk(chunkIndex: number): Promise<Uint8Array> {
    if (this.prefetchAnchor >= 0 && Math.abs(chunkIndex - this.prefetchAnchor) > this.aheadLimit()) {
      this.prefetchEpoch += 1;
      this.prefetching = false;
    }
    const cached: Promise<Uint8Array> | undefined = this.chunkCache.get(chunkIndex);
    if (cached !== undefined) {
      this.chunkCache.delete(chunkIndex);
      this.chunkCache.set(chunkIndex, cached);
      return cached;
    }
    const chunkStart: number = chunkIndex * this.chunkBytes;
    const expectedLength: number = Math.min(this.chunkBytes, this.file.size - chunkStart);
    const epoch: number = this.prefetchEpoch;
    const promise: Promise<Uint8Array> = this.readPiece(chunkStart, expectedLength).catch((err: Error): Promise<Uint8Array> => {
      if (this.chunkCache.get(chunkIndex) === promise) this.chunkCache.delete(chunkIndex);
      return Promise.reject(err);
    });
    // Prevent unhandled rejection when a prefetched chunk fails before being awaited.
    promise.catch((): void => undefined);
    if (this.open && epoch === this.prefetchEpoch) {
      this.chunkCache.set(chunkIndex, promise);
      this.evictOutsideWindow(this.prefetchAnchor >= 0 ? this.prefetchAnchor : chunkIndex);
    }
    return promise;
  }

  private onChunkAccessed(chunkIndex: number): void {
    if (this.prefetchAnchor >= 0 && Math.abs(chunkIndex - this.prefetchAnchor) > this.aheadLimit()) {
      this.prefetchEpoch += 1;
      this.prefetching = false;
    }
    this.prefetchAnchor = chunkIndex;
    this.evictOutsideWindow(chunkIndex);
    this.schedulePrefetch();
  }

  private aheadLimit(): number {
    return Math.min(Math.max(1, this.maxChunks - 4), 8);
  }

  getLastReadOffset(): number {
    return this.lastDemandOffset;
  }

  lastRejectCode(): number {
    return this.rejectCode;
  }

  private evictOutsideWindow(anchor: number): void {
    if (this.chunkCache.size <= this.maxChunks) return;
    const minKeep: number = anchor - 2;
    const maxKeep: number = anchor + this.aheadLimit();
    while (this.chunkCache.size > this.maxChunks) {
      let victim: number = -1;
      let victimOutside: boolean = false;
      let victimDist: number = -1;
      for (const idx of this.chunkCache.keys()) {
        if (idx === anchor) continue;
        const outside: boolean = idx < minKeep || idx > maxKeep;
        const dist: number = Math.abs(idx - anchor);
        if (victim < 0 || (outside && !victimOutside) || (outside === victimOutside && dist > victimDist)) {
          victim = idx;
          victimOutside = outside;
          victimDist = dist;
        }
      }
      if (victim < 0) break;
      this.chunkCache.delete(victim);
    }
  }

  private schedulePrefetch(): void {
    if (!this.cacheEnabled || !this.open || this.prefetching) return;
    this.prefetching = true;
    const epoch: number = this.prefetchEpoch;
    void this.runPrefetch(epoch);
  }

  private async runPrefetch(epoch: number): Promise<void> {
    try {
      while (this.open && epoch === this.prefetchEpoch) {
        const anchor: number = this.prefetchAnchor;
        if (anchor < 0) break;
        const ahead: number = this.btStream && anchor === 0 ? 1 : this.aheadLimit();
        const maxTarget: number = Math.min(this.totalChunks - 1, anchor + ahead);
        let nextIndex: number = -1;
        for (let idx: number = anchor + 1; idx <= maxTarget; idx += 1) {
          if (!this.chunkCache.has(idx)) {
            nextIndex = idx;
            break;
          }
        }
        if (nextIndex < 0) break;
        try {
          await this.getChunk(nextIndex);
        } catch (_) {
          // Stop prefetching on transient error; demand reads will retry.
          break;
        }
      }
    } finally {
      if (epoch === this.prefetchEpoch) this.prefetching = false;
    }
  }

  private async readPiece(offset: number, length: number): Promise<Uint8Array> {
    const body: ArrayBuffer = await this.file.readAt({ offset, length });
    if (body.byteLength !== length) throw new Error('RANGE_PROXY_SHORT_READ');
    return new Uint8Array(body);
  }

  private prepare(request: string): ProxyReply {
    this.rejectCode = 0;
    if (!this.open) return errorReply(410, 'Gone');
    if (request.length === 0 || request.length > MAX_RANGE_PROXY_REQUEST_BYTES || /[^\t\x20-\x7e\r\n]/.test(request)) {
      this.rejectCode = 1;
      return errorReply(400, 'Bad Request');
    }
    const split: number = request.indexOf('\r\n\r\n');
    if (split < 0 || /[^\r\n]/.test(request.slice(split + 4))) {
      this.rejectCode = 2;
      return errorReply(400, 'Bad Request');
    }
    const lines: string[] = request.slice(0, split).split('\r\n');
    const requestLine: RegExpMatchArray | null = lines[0].match(/^(GET|HEAD) (\S+) HTTP\/1\.[01]$/);
    if (requestLine === null) {
      this.rejectCode = 3;
      return errorReply(400, 'Bad Request');
    }
    const rawTarget: string = requestLine[2];
    let requestPath: string = rawTarget;
    if (/^http:\/\//i.test(rawTarget)) {
      const absMatch: RegExpMatchArray | null = rawTarget.match(/^http:\/\/127\.0\.0\.1(?::(\d{1,5}))?(\/[^ ?#]*)$/i);
      if (absMatch === null) {
        this.rejectCode = 3;
        return errorReply(400, 'Bad Request');
      }
      const portText: string | undefined = absMatch[1];
      if (portText !== undefined) {
        const port: number = Number(portText);
        if (!Number.isInteger(port) || port <= 0 || port > 65535) {
          this.rejectCode = 3;
          return errorReply(400, 'Bad Request');
        }
      }
      requestPath = absMatch[2];
    } else if (!/^\/[^ ?#]*$/.test(rawTarget)) {
      this.rejectCode = 3;
      return errorReply(400, 'Bad Request');
    }
    const path: string = this.btStream ? `/stream/${this.capability}` : `/${this.capability}`;
    if (requestPath !== path) return this.btStream ? errorReply(403, 'Forbidden') : errorReply(404, 'Not Found');

    const headers: Map<string, string> = new Map<string, string>();
    for (const line of lines.slice(1)) {
      if (line.length === 0) continue;
      const colon: number = line.indexOf(':');
      if (colon <= 0 || !/^[!#$%&'*+.^_`|~0-9A-Za-z-]+$/.test(line.slice(0, colon))) {
        this.rejectCode = 4;
        return errorReply(400, 'Bad Request');
      }
      const name: string = line.slice(0, colon).toLowerCase();
      const value: string = line.slice(colon + 1).trim();
      if (headers.has(name) && SINGLE_VALUE_HEADERS.has(name)) {
        this.rejectCode = 5;
        return errorReply(400, 'Bad Request');
      }
      headers.set(name, value);
    }
    if (headers.get('transfer-encoding') !== undefined ||
      (headers.has('content-length') && headers.get('content-length') !== '0')) {
      this.rejectCode = 6;
      return errorReply(400, 'Bad Request');
    }
    if (this.activeReads >= MAX_RANGE_PROXY_CONNECTIONS) return errorReply(503, 'Busy');

    if (requestLine[1] === 'HEAD') {
      return { status: 200, head: response(200, 'OK', this.file.size, undefined, true, undefined, this.contentType) };
    }
    if (this.btStream && !headers.has('range')) {
      return {
        status: 200, head: response(200, 'OK', this.file.size, undefined, true, undefined, this.contentType),
        range: this.file.size > 0 ? { offset: 0, length: this.file.size } : undefined
      };
    }
    const range: ReadOnlyNetworkRange | undefined = parseRange(headers.get('range') ?? 'bytes=0-', this.file.size);
    if (range === undefined) return errorReply(416, 'Range Not Satisfiable', `bytes */${this.file.size}`);
    return {
      status: 206,
      head: response(206, 'Partial Content', range.length,
        `bytes ${range.offset}-${range.offset + range.length - 1}/${this.file.size}`, true, undefined, this.contentType),
      range
    };
  }

  resetCache(): void {
    this.prefetchEpoch += 1;
    this.prefetching = false;
    this.prefetchAnchor = -1;
    this.chunkCache.clear();
  }

  async close(): Promise<void> {
    if (!this.open) return;
    this.open = false;
    this.prefetchEpoch += 1;
    this.prefetching = false;
    this.prefetchAnchor = -1;
    this.chunkCache.clear();
    await this.file.close();
  }
}

// A GET without Range is treated as `bytes=0-`; the body is streamed in read-sized pieces.
function parseRange(value: string | undefined, size: number): ReadOnlyNetworkRange | undefined {
  if (value === undefined || value.indexOf(',') >= 0) return undefined;
  const match: RegExpMatchArray | null = value.match(/^bytes=(\d*)-(\d*)$/i);
  if (match === null || (match[1].length === 0 && match[2].length === 0) || size === 0) return undefined;
  let offset: number;
  let end: number;
  if (match[1].length === 0) {
    const suffix: number = Number(match[2]);
    if (!Number.isSafeInteger(suffix) || suffix <= 0) return undefined;
    offset = Math.max(0, size - suffix);
    end = size - 1;
  } else {
    offset = Number(match[1]);
    end = match[2].length === 0 ? size - 1 : Number(match[2]);
    if (!Number.isSafeInteger(offset) || !Number.isSafeInteger(end) || offset < 0 || end < offset || offset >= size) {
      return undefined;
    }
    end = Math.min(end, size - 1);
  }
  const length: number = end - offset + 1;
  if (!Number.isSafeInteger(length) || length <= 0) return undefined;
  return { offset, length };
}

function response(status: number, reason: string, contentLength: number = 0,
  contentRange?: string, head: boolean = false, body?: Uint8Array,
  contentType: string = 'application/octet-stream'): Uint8Array {
  const lines: string[] = [
    `HTTP/1.1 ${status} ${reason}`,
    'Connection: close',
    'Accept-Ranges: bytes',
    `Content-Type: ${contentType}`,
    `Content-Length: ${contentLength}`
  ];
  if (contentRange !== undefined) lines.push(`Content-Range: ${contentRange}`);
  lines.push('', '');
  const header: Uint8Array = ascii(lines.join('\r\n'));
  if (head || body === undefined || body.length === 0) return header;
  const result: Uint8Array = new Uint8Array(header.length + body.length);
  result.set(header);
  result.set(body, header.length);
  return result;
}

function ascii(value: string): Uint8Array {
  const result: Uint8Array = new Uint8Array(value.length);
  for (let index: number = 0; index < value.length; index += 1) result[index] = value.charCodeAt(index);
  return result;
}
