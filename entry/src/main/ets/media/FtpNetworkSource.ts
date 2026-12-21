import { networkDeletePlan, NetworkCredentialSession, ReadOnlyNetworkError, ReadOnlyNetworkSession } from './ReadOnlyNetworkSource.ts';
import type {
  NetworkDownloadOptions, ReadOnlyNetworkEndpoint, ReadOnlyNetworkEntry, ReadOnlyNetworkFileHandle, ReadOnlyNetworkRange,
  ReadOnlyNetworkSessionHandle, ReadOnlyNetworkSource, ReadOnlyNetworkStat
} from './ReadOnlyNetworkSource.ts';
import {
  FtpReplyReader, MAX_FTP_REPLY_BYTES, normalizeFtpPath, parseEpsvPort, parseFtpListing, parseFtpSize,
  parsePasvPort, validateFtpArgument
} from './FtpCore.ts';
import type { FtpReply } from './FtpCore.ts';

export const FTP_TIMEOUT_MS: number = 10000;
const MAX_FTP_LIST_BYTES: number = 4 * 1024 * 1024;
const MAX_FTP_READ_BYTES: number = 1024 * 1024;
const WRITE_BUFFER_BYTES: number = 1024 * 1024;

export interface FtpAddress {
  readonly address: string;
  readonly family: number;
}

export interface FtpSocket {
  connect(peer: FtpAddress, port: number): Promise<void>;
  send(command: string): Promise<void>;
  read(): Promise<Uint8Array | undefined>;
  close(): Promise<void>;
}

export interface FtpSocketTransport {
  resolve(host: string): Promise<FtpAddress>;
  createSocket(receiveLimit: number): FtpSocket;
  createStreamSocket?(): FtpSocket;
  writeFd?(fd: number, bytes: Uint8Array): Promise<void>;
  decodeUtf8(bytes: Uint8Array): string;
}

interface FtpFile {
  readonly handle: ReadOnlyNetworkFileHandle;
  readonly session: ReadOnlyNetworkSession;
  readonly path: string;
}

export async function ftpDeadline<T>(work: Promise<T>, timeout: number = FTP_TIMEOUT_MS): Promise<T> {
  let timer: number = 0;
  const deadline: Promise<T> = new Promise<T>((_resolve, reject): void => {
    timer = setTimeout((): void => reject(new ReadOnlyNetworkError('PROTOCOL_ERROR', 'timeout')), Math.max(0, timeout));
  });
  try {
    return await Promise.race([work, deadline]);
  } finally {
    clearTimeout(timer);
  }
}

async function closeSocket(socket: FtpSocket | undefined): Promise<void> {
  if (socket === undefined) return;
  try { await ftpDeadline(socket.close()); } catch (_) { /* cleanup cannot expose native details */ }
}

function isUnsupported(code: number): boolean {
  return code === 500 || code === 501 || code === 502 || code === 504;
}

/** An FTP control stream belongs to exactly one operation, including one passive data stream at a time. */
class FtpOperation {
  readonly session: ReadOnlyNetworkSession;
  readonly file: ReadOnlyNetworkFileHandle | undefined;
  private readonly transport: FtpSocketTransport;
  private readonly reader: FtpReplyReader = new FtpReplyReader();
  private readonly control: FtpSocket;
  private data: FtpSocket | undefined;
  private closing: Promise<void> | undefined;

  constructor(transport: FtpSocketTransport, session: ReadOnlyNetworkSession, file?: ReadOnlyNetworkFileHandle) {
    this.transport = transport;
    this.session = session;
    this.file = file;
    this.control = transport.createSocket(MAX_FTP_REPLY_BYTES);
  }

  async connect(peer: FtpAddress, port: number): Promise<void> {
    this.ensureOpen();
    await ftpDeadline(this.control.connect(peer, port));
    let greeting: FtpReply = await this.reply();
    if (greeting.code === 120) greeting = await this.reply();
    if (greeting.code !== 220) throw new ReadOnlyNetworkError('PROTOCOL_ERROR', 'greeting');
    let login: FtpReply = await this.session.useCredentials((username: string, _password: string): Promise<FtpReply> =>
      this.command('USER', username.length === 0 ? 'anonymous' : username));
    if (login.code === 331) {
      login = await this.session.useCredentials((username: string, password: string): Promise<FtpReply> =>
        this.command('PASS', username.length === 0 ? 'anonymous@' : password));
    }
    if (login.code === 530 || login.code === 532 || login.code === 332) {
      throw new ReadOnlyNetworkError('INVALID_CREDENTIALS', 'login');
    }
    if (login.code !== 230) throw new ReadOnlyNetworkError('PROTOCOL_ERROR', 'login');
    await this.command('OPTS', 'UTF8 ON');
    if ((await this.command('TYPE', 'I')).code !== 200) throw new ReadOnlyNetworkError('PROTOCOL_ERROR', 'TYPE');
  }

  async command(verb: string, argument?: string): Promise<FtpReply> {
    this.ensureOpen();
    if (argument !== undefined) validateFtpArgument(argument, verb === 'USER' || verb === 'PASS');
    const text: string = argument === undefined ? verb : verb + ' ' + argument;
    await ftpDeadline(this.control.send(text + '\r\n'));
    return this.reply();
  }

  async list(peer: FtpAddress, path: string): Promise<ReadonlyArray<ReadOnlyNetworkEntry>> {
    const listing: Uint8Array | undefined = await this.transfer(peer, 'MLSD', path);
    let bytes: Uint8Array;
    if (listing !== undefined) {
      bytes = listing;
    } else {
      const fallback: Uint8Array | undefined = await this.transfer(peer, 'LIST', path);
      if (fallback === undefined) throw new ReadOnlyNetworkError('UNSUPPORTED_RESPONSE', 'LIST');
      bytes = fallback;
    }
    return parseFtpListing(this.transport.decodeUtf8(bytes), path, listing !== undefined);
  }

  async readAt(peer: FtpAddress, path: string, range: ReadOnlyNetworkRange, size: number): Promise<ArrayBuffer> {
    const bytes: Uint8Array | undefined = await this.transfer(peer, 'RETR', path, range, size);
    if (bytes === undefined) throw new ReadOnlyNetworkError('UNSUPPORTED_RESPONSE', 'RETR');
    return bytes.buffer as ArrayBuffer;
  }

  async downloadToFd(peer: FtpAddress, path: string, fd: number,
    createStreamSocket: () => FtpSocket, writeFd: (targetFd: number, bytes: Uint8Array) => Promise<void>,
    options?: NetworkDownloadOptions): Promise<number> {
    const port: number = await this.openPassivePort(peer);
    this.ensureOpen();
    if (options?.isCancelled?.() === true) throw new Error('NETWORK_COPY_CANCELLED');
    const data: FtpSocket = createStreamSocket();
    this.data = data;
    let total: number = 0;
    const mergeBuffer: Uint8Array = new Uint8Array(WRITE_BUFFER_BYTES);
    let mergeLength: number = 0;
    const flushMerge = async (): Promise<void> => {
      if (mergeLength <= 0) return;
      const bytes: Uint8Array = mergeBuffer.subarray(0, mergeLength);
      const length: number = mergeLength;
      mergeLength = 0;
      await writeFd(fd, bytes);
      total += length;
      options?.onProgress?.(length);
    };
    try {
      await ftpDeadline(data.connect(peer, port));
      const start: FtpReply = await this.command('RETR', decodeURIComponent(path));
      if (start.code !== 125 && start.code !== 150) throw new ReadOnlyNetworkError('PROTOCOL_ERROR', 'RETR');
      let chunk: Uint8Array | undefined = await ftpDeadline(data.read(), FTP_TIMEOUT_MS);
      while (chunk !== undefined) {
        this.ensureOpen();
        if (options?.isCancelled?.() === true) throw new Error('NETWORK_COPY_CANCELLED');
        if (chunk.length > 0) {
          if (mergeLength === 0 && chunk.length >= WRITE_BUFFER_BYTES) {
            await writeFd(fd, chunk);
            total += chunk.length;
            options?.onProgress?.(chunk.length);
          } else {
            let offset: number = 0;
            while (offset < chunk.length) {
              const space: number = WRITE_BUFFER_BYTES - mergeLength;
              const take: number = Math.min(space, chunk.length - offset);
              mergeBuffer.set(chunk.subarray(offset, offset + take), mergeLength);
              mergeLength += take;
              offset += take;
              if (mergeLength === WRITE_BUFFER_BYTES) {
                await flushMerge();
              }
            }
          }
        }
        chunk = await ftpDeadline(data.read(), FTP_TIMEOUT_MS);
      }
      this.ensureOpen();
      if (options?.isCancelled?.() === true) throw new Error('NETWORK_COPY_CANCELLED');
      await flushMerge();
    } finally {
      await closeSocket(data);
      this.data = undefined;
    }
    const end: FtpReply = await this.reply();
    if (end.code !== 226 && end.code !== 250) {
      throw new ReadOnlyNetworkError('PROTOCOL_ERROR', 'RETR');
    }
    return total;
  }

  close(): Promise<void> {
    if (this.closing === undefined) {
      this.closing = Promise.all([closeSocket(this.data), closeSocket(this.control)]).then((): void => {});
    }
    return this.closing;
  }

  private async reply(): Promise<FtpReply> {
    const deadline: number = Date.now() + FTP_TIMEOUT_MS;
    let reply: FtpReply | undefined = this.reader.take();
    while (reply === undefined) {
      this.ensureOpen();
      const chunk: Uint8Array | undefined = await ftpDeadline(this.control.read(), deadline - Date.now());
      if (chunk === undefined) throw new ReadOnlyNetworkError('PROTOCOL_ERROR', 'reply');
      this.reader.push(chunk);
      reply = this.reader.take();
    }
    this.ensureOpen();
    return reply;
  }

  private async openPassivePort(peer: FtpAddress): Promise<number> {
    const extended: FtpReply = await this.command('EPSV');
    if (extended.code === 229) {
      return parseEpsvPort(extended.text);
    }
    if (peer.family !== 1 || (!isUnsupported(extended.code) && extended.code !== 522)) {
      throw new ReadOnlyNetworkError('UNSUPPORTED_RESPONSE', 'EPSV');
    }
    const passive: FtpReply = await this.command('PASV');
    if (passive.code !== 227) throw new ReadOnlyNetworkError('UNSUPPORTED_RESPONSE', 'PASV');
    return parsePasvPort(passive.text);
  }

  private async transfer(peer: FtpAddress, verb: string, path: string, range?: ReadOnlyNetworkRange,
    size: number = 0): Promise<Uint8Array | undefined> {
    const port: number = await this.openPassivePort(peer);
    this.ensureOpen();
    const limit: number = range === undefined ? MAX_FTP_LIST_BYTES + 1 : range.length;
    const data: FtpSocket = this.transport.createSocket(limit);
    this.data = data;
    let bytes: Uint8Array;
    try {
      await ftpDeadline(data.connect(peer, port));
      if (range !== undefined && (await this.command('REST', String(range.offset))).code !== 350) {
        throw new ReadOnlyNetworkError('UNSUPPORTED_RESPONSE', 'REST');
      }
      const start: FtpReply = await this.command(verb, decodeURIComponent(path));
      if (isUnsupported(start.code)) return undefined;
      if (start.code !== 125 && start.code !== 150) throw new ReadOnlyNetworkError('PROTOCOL_ERROR', verb);
      bytes = range === undefined ? await this.readListing(data) : await this.readRange(data, range.length);
    } finally {
      await closeSocket(data);
      this.data = undefined;
    }
    const end: FtpReply = await this.reply();
    const partial: boolean = range !== undefined && range.offset + range.length < size;
    if (end.code !== 226 && end.code !== 250 && !(partial && end.code === 426)) {
      throw new ReadOnlyNetworkError('PROTOCOL_ERROR', verb);
    }
    return bytes;
  }

  private async readListing(data: FtpSocket): Promise<Uint8Array> {
    const deadline: number = Date.now() + FTP_TIMEOUT_MS;
    const chunks: Uint8Array[] = [];
    let size: number = 0;
    let chunk: Uint8Array | undefined = await ftpDeadline(data.read(), deadline - Date.now());
    while (chunk !== undefined) {
      size += chunk.length;
      if (size > MAX_FTP_LIST_BYTES) throw new ReadOnlyNetworkError('UNSUPPORTED_RESPONSE', 'listing');
      chunks.push(chunk);
      chunk = await ftpDeadline(data.read(), deadline - Date.now());
    }
    const bytes: Uint8Array = new Uint8Array(size);
    let offset: number = 0;
    for (const part of chunks) {
      bytes.set(part, offset);
      offset += part.length;
    }
    return bytes;
  }

  private async readRange(data: FtpSocket, length: number): Promise<Uint8Array> {
    const deadline: number = Date.now() + FTP_TIMEOUT_MS;
    const bytes: Uint8Array = new Uint8Array(length);
    let written: number = 0;
    while (written < length) {
      const chunk: Uint8Array | undefined = await ftpDeadline(data.read(), deadline - Date.now());
      this.ensureOpen();
      if (chunk === undefined) throw new ReadOnlyNetworkError('RANGE_MISMATCH', 'RETR');
      const count: number = Math.min(chunk.length, length - written);
      bytes.set(chunk.subarray(0, count), written);
      written += count;
    }
    return bytes;
  }

  private ensureOpen(): void {
    if (this.closing !== undefined || !this.session.isOpen()) {
      throw new ReadOnlyNetworkError('SESSION_CLOSED', 'session');
    }
  }
}

export class FtpNetworkSource implements ReadOnlyNetworkSource {
  private readonly transport: FtpSocketTransport;
  private readonly sessions: Set<ReadOnlyNetworkSession> = new Set<ReadOnlyNetworkSession>();
  private readonly files: Map<string, FtpFile> = new Map<string, FtpFile>();
  private readonly operations: Set<FtpOperation> = new Set<FtpOperation>();
  private nextId: number = 0;

  constructor(transport: FtpSocketTransport) {
    this.transport = transport;
  }

  async openSession(endpoint: ReadOnlyNetworkEndpoint, credentials: NetworkCredentialSession): Promise<ReadOnlyNetworkSession> {
    const port: number = endpoint.port ?? 21;
    if (endpoint.scheme !== 'ftp' || endpoint.host.length === 0 || /[\s\0/\\@#?]/.test(endpoint.host) ||
      !Number.isInteger(port) || port < 1 || port > 65535) {
      throw new ReadOnlyNetworkError('INVALID_ENDPOINT', 'endpoint');
    }
    if (credentials.isCleared()) throw new ReadOnlyNetworkError('INVALID_CREDENTIALS', 'credentials');
    credentials.use((username: string, password: string): void => {
      validateFtpArgument(username, true);
      validateFtpArgument(password, true);
    });
    const handle: ReadOnlyNetworkSessionHandle = { kind: 'session', id: String(++this.nextId) };
    const verified: ReadOnlyNetworkEndpoint = {
      scheme: 'ftp', host: endpoint.host, port, path: normalizeFtpPath('/', endpoint.path)
    };
    const session: ReadOnlyNetworkSession = new ReadOnlyNetworkSession(handle, verified, credentials);
    this.sessions.add(session);
    return session;
  }

  async list(session: ReadOnlyNetworkSession, path: string): Promise<ReadonlyArray<ReadOnlyNetworkEntry>> {
    const safePath: string = normalizeFtpPath(session.endpoint.path, path);
    return this.run(session, (operation: FtpOperation, peer: FtpAddress): Promise<ReadonlyArray<ReadOnlyNetworkEntry>> =>
      operation.list(peer, safePath));
  }

  async deleteEntry(session: ReadOnlyNetworkSession, path: string, isDirectory: boolean): Promise<void> {
    const target: string = normalizeFtpPath(session.endpoint.path, path);
    if (target === '/' || target === session.endpoint.path) throw new ReadOnlyNetworkError('INVALID_ENDPOINT', 'delete');
    const plan: ReadonlyArray<ReadOnlyNetworkEntry> = await networkDeletePlan(this, session, target, isDirectory);
    await this.run(session, async (operation: FtpOperation): Promise<void> => {
      for (const item of plan) {
        const reply: FtpReply = await operation.command(item.isDirectory ? 'RMD' : 'DELE', decodeURIComponent(item.path));
        if (reply.code !== 250) throw new ReadOnlyNetworkError('PROTOCOL_ERROR', 'delete', reply.code);
      }
    });
  }

  async stat(session: ReadOnlyNetworkSession, path: string): Promise<ReadOnlyNetworkStat> {
    const safePath: string = normalizeFtpPath(session.endpoint.path, path);
    return this.run(session, async (operation: FtpOperation, peer: FtpAddress): Promise<ReadOnlyNetworkStat> => {
      const response: FtpReply = await operation.command('SIZE', decodeURIComponent(safePath));
      if (response.code === 213) {
        const size: number | undefined = parseFtpSize(response.text);
        if (size === undefined) throw new ReadOnlyNetworkError('UNSUPPORTED_RESPONSE', 'SIZE');
        return { isDirectory: false, size };
      }
      if (response.code !== 550 && !isUnsupported(response.code)) throw new ReadOnlyNetworkError('PROTOCOL_ERROR', 'SIZE');
      if (safePath === session.endpoint.path) {
        await operation.list(peer, safePath);
        return { isDirectory: true };
      }
      const separator: number = safePath.lastIndexOf('/');
      const parent: string = separator === 0 ? '/' : safePath.slice(0, separator);
      const entries: ReadonlyArray<ReadOnlyNetworkEntry> = await operation.list(peer, parent);
      const entry: ReadOnlyNetworkEntry | undefined = entries.find((item: ReadOnlyNetworkEntry): boolean => item.path === safePath);
      if (entry === undefined) throw new ReadOnlyNetworkError('UNSUPPORTED_RESPONSE', 'stat');
      return { isDirectory: entry.isDirectory, size: entry.size, modifiedTimeMs: entry.modifiedTimeMs };
    });
  }

  async open(session: ReadOnlyNetworkSession, path: string): Promise<ReadOnlyNetworkFileHandle> {
    const safePath: string = normalizeFtpPath(session.endpoint.path, path);
    const stat: ReadOnlyNetworkStat = await this.stat(session, safePath);
    if (!session.isOpen()) throw new ReadOnlyNetworkError('SESSION_CLOSED', 'open');
    if (stat.isDirectory || stat.size === undefined) throw new ReadOnlyNetworkError('UNSUPPORTED_RESPONSE', 'open');
    const handle: ReadOnlyNetworkFileHandle = { kind: 'file', id: String(++this.nextId), sessionId: session.handle.id, size: stat.size };
    this.files.set(handle.id, { handle, session, path: safePath });
    return handle;
  }

  async readAt(file: ReadOnlyNetworkFileHandle, range: ReadOnlyNetworkRange): Promise<ArrayBuffer> {
    const record: FtpFile | undefined = this.files.get(file.id);
    if (record === undefined || record.handle !== file) throw new ReadOnlyNetworkError('SESSION_CLOSED', 'readAt');
    if (!Number.isSafeInteger(range.offset) || !Number.isSafeInteger(range.length) || range.offset < 0 ||
      range.length <= 0 || range.length > MAX_FTP_READ_BYTES || range.offset > file.size - range.length) {
      throw new ReadOnlyNetworkError('RANGE_MISMATCH', 'readAt');
    }
    return this.run(record.session, (operation: FtpOperation, peer: FtpAddress): Promise<ArrayBuffer> =>
      operation.readAt(peer, record.path, range, file.size), file);
  }

  async downloadToFd(session: ReadOnlyNetworkSession, path: string, fd: number,
    options?: NetworkDownloadOptions): Promise<number | undefined> {
    if (this.transport.createStreamSocket === undefined || this.transport.writeFd === undefined) {
      return undefined;
    }
    if (options?.isCancelled?.() === true) throw new Error('NETWORK_COPY_CANCELLED');
    const safePath: string = normalizeFtpPath(session.endpoint.path, path);
    const createStreamSocket = (): FtpSocket => this.transport.createStreamSocket!();
    const writeFd = (targetFd: number, bytes: Uint8Array): Promise<void> => this.transport.writeFd!(targetFd, bytes);
    return this.run(session, (operation: FtpOperation, peer: FtpAddress): Promise<number> =>
      operation.downloadToFd(peer, safePath, fd, createStreamSocket, writeFd, options));
  }

  async close(resource: ReadOnlyNetworkFileHandle | ReadOnlyNetworkSession): Promise<void> {
    const pending: Promise<void>[] = [];
    if (resource instanceof ReadOnlyNetworkSession) {
      if (!this.sessions.has(resource)) return;
      resource.close();
      this.sessions.delete(resource);
      for (const file of this.files.values()) {
        if (file.session === resource) this.files.delete(file.handle.id);
      }
      for (const operation of this.operations) {
        if (operation.session === resource) pending.push(operation.close());
      }
    } else {
      const file: FtpFile | undefined = this.files.get(resource.id);
      if (file === undefined || file.handle !== resource) return;
      this.files.delete(resource.id);
      for (const operation of this.operations) {
        if (operation.file === resource) pending.push(operation.close());
      }
    }
    await Promise.all(pending);
  }

  private async run<T>(session: ReadOnlyNetworkSession, action: (operation: FtpOperation, peer: FtpAddress) => Promise<T>,
    file?: ReadOnlyNetworkFileHandle): Promise<T> {
    if (!session.isOpen() || !this.sessions.has(session)) throw new ReadOnlyNetworkError('SESSION_CLOSED', 'session');
    let operation: FtpOperation | undefined;
    try {
      operation = new FtpOperation(this.transport, session, file);
      this.operations.add(operation);
      const peer: FtpAddress = await ftpDeadline(this.transport.resolve(session.endpoint.host));
      await operation.connect(peer, session.endpoint.port ?? 21);
      return await action(operation, peer);
    } catch (error) {
      if (error instanceof ReadOnlyNetworkError) throw error;
      if (error instanceof Error && error.message === 'NETWORK_COPY_CANCELLED') throw error;
      throw new ReadOnlyNetworkError('PROTOCOL_ERROR', 'transport');
    } finally {
      if (operation !== undefined) {
        await operation.close();
        this.operations.delete(operation);
      }
    }
  }
}
