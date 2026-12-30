import smb from 'libxplayer_smb.so';
import type { SmbEntry, SmbFile, SmbStat } from 'libxplayer_smb.so';
import { recordDiagnostic } from '../diagnostics/DiagnosticLogModel';
import type { DiagnosticReason } from '../diagnostics/DiagnosticLogModel';
import { networkDeletePlan, NetworkCredentialSession, ReadOnlyNetworkError, ReadOnlyNetworkSession } from './ReadOnlyNetworkSource';
import type {
  NetworkDownloadOptions, ReadOnlyNetworkEndpoint, ReadOnlyNetworkEntry, ReadOnlyNetworkFileHandle, ReadOnlyNetworkRange,
  ReadOnlyNetworkSessionHandle, ReadOnlyNetworkSource, ReadOnlyNetworkStat
} from './ReadOnlyNetworkSource';

const MAX_SMB_READ_BYTES: number = 4 * 1024 * 1024;
const SMB_PARALLEL_MIN_BYTES: number = 16 * 1024 * 1024;
const SMB_PARALLEL_CONNECTIONS: number = 4;

interface SmbDownloadHandle {
  readonly connectionId: number;
  readonly fileId: number;
}

interface PausableNetworkDownloadOptions extends NetworkDownloadOptions {
  readonly isPaused?: () => boolean;
}

function isPausedOnly(options?: NetworkDownloadOptions): boolean {
  return (options as PausableNetworkDownloadOptions | undefined)?.isPaused?.() === true;
}

function isCancelledOnly(options?: NetworkDownloadOptions): boolean {
  return !isPausedOnly(options) && options?.isCancelled?.() === true;
}

interface SmbLocation {
  readonly encodedPath: string;
  readonly share?: string;
  readonly nativePath: string;
}

interface PooledSmbShare {
  connectionId?: number;
  tail: Promise<void>;
}

interface SmbSessionState {
  readonly pending: Set<Promise<void>>;
  readonly sharePool: Map<string, PooledSmbShare>;
  closing?: Promise<void>;
}

interface SmbOpenFile {
  readonly handle: ReadOnlyNetworkFileHandle;
  readonly session: ReadOnlyNetworkSession;
  readonly connectionId: number;
  readonly fileId: number;
  readonly reads: Set<Promise<void>>;
  tail: Promise<void>;
  closing?: Promise<void>;
}

function safeSmbName(name: string): boolean {
  const trimmed: string = name.trimEnd();
  return trimmed.length > 0 && trimmed !== '.' && trimmed !== '..' && !/[/\\\u0000-\u001f\u007f]/.test(name);
}

function decodeSmbPath(path: string): string[] {
  if (!path.startsWith('/') || /[?#\\\u0000-\u001f\u007f]/.test(path)) {
    throw new ReadOnlyNetworkError('INVALID_ENDPOINT', 'path');
  }
  try {
    return path.split('/').filter((segment: string): boolean => segment.length > 0)
      .map((segment: string): string => {
        const decoded: string = decodeURIComponent(segment);
        if (!safeSmbName(decoded)) throw new ReadOnlyNetworkError('INVALID_ENDPOINT', 'path');
        return decoded;
      });
  } catch (_) {
    throw new ReadOnlyNetworkError('INVALID_ENDPOINT', 'path');
  }
}

function encodeSmbPath(segments: ReadonlyArray<string>): string {
  return '/' + segments.map((segment: string): string => encodeURIComponent(segment)).join('/');
}

interface SmbNativeError extends Error {
  status?: number;
  stage?: number;
}

function sanitizeSmbError(error: Object, operation: string): ReadOnlyNetworkError {
  if (error instanceof ReadOnlyNetworkError) return error;
  if (error instanceof Error) {
    const status: number | undefined = (error as SmbNativeError).status;
    if (error.message === 'INVALID_CREDENTIALS') return new ReadOnlyNetworkError('INVALID_CREDENTIALS', operation, status);
    if (error.message === 'NOT_FOUND') return new ReadOnlyNetworkError('NOT_FOUND', operation, status);
    if (error.message === 'SHARE_NOT_FOUND') return new ReadOnlyNetworkError('SHARE_NOT_FOUND', operation, status);
    return new ReadOnlyNetworkError('UNREACHABLE', operation, status);
  }
  return new ReadOnlyNetworkError('UNREACHABLE', operation);
}

// Connect stage goes out as quantity on failed connects: 1 tcp_connect, 2 negotiate, 3 session_setup, 4 tree_connect, 5 timeout, 6 other.
// Operation ids go out as secondaryQuantity: 1 connect, 2 listShares, 3 list, 4 stat, 5 open. Never hosts, shares or paths.
function smbReason(code: string): DiagnosticReason {
  return code === 'INVALID_CREDENTIALS' ? 'smb-auth-failed' : code === 'UNREACHABLE' ? 'smb-unreachable' :
    code === 'SHARE_NOT_FOUND' ? 'smb-share-not-found' : code === 'NOT_FOUND' ? 'smb-not-found' : 'smb-other';
}

async function traced<T>(operation: number, work: () => Promise<T>): Promise<T> {
  recordDiagnostic({ level: 'debug', category: 'network', eventCode: 'NETWORK_REQUEST', protocol: 'smb', state: 'pending',
    secondaryQuantity: operation });
  try {
    const result: T = await work();
    recordDiagnostic({ level: 'debug', category: 'network', eventCode: 'NETWORK_RESULT', protocol: 'smb', state: 'success',
      secondaryQuantity: operation });
    return result;
  } catch (error) {
    const sanitized: ReadOnlyNetworkError = sanitizeSmbError(error as Object, 'diagnostic');
    recordDiagnostic({ level: 'warn', category: 'network', eventCode: 'NETWORK_ERROR', protocol: 'smb', state: 'error',
      secondaryQuantity: operation, quantity: (error as SmbNativeError).stage, platformCode: sanitized.platformCode,
      reasonCode: smbReason(sanitized.code) });
    throw error as Error;
  }
}

function smbStat(info: SmbStat): ReadOnlyNetworkStat {
  return {
    isDirectory: info.isDir,
    size: info.isDir || !Number.isSafeInteger(info.size) || info.size < 0 ? undefined : info.size,
    modifiedTimeMs: Number.isFinite(info.mtimeMs) ? info.mtimeMs : undefined
  };
}

function done<T>(work: Promise<T>): Promise<void> {
  return work.then((): void => {}, (): void => {});
}

/** Pooled browse connection per share plus one dedicated connection per open file. Credentials live on the logical session. */
export class SmbNetworkSource implements ReadOnlyNetworkSource {
  private readonly share: string | undefined;
  private readonly domain: string;
  private readonly sessions: Map<ReadOnlyNetworkSession, SmbSessionState> = new Map<ReadOnlyNetworkSession, SmbSessionState>();
  private readonly files: Map<string, SmbOpenFile> = new Map<string, SmbOpenFile>();
  private nextId: number = 0;

  constructor(share?: string, domain: string = '') {
    this.share = share;
    this.domain = domain;
  }

  async openSession(endpoint: ReadOnlyNetworkEndpoint, credentials: NetworkCredentialSession): Promise<ReadOnlyNetworkSession> {
    const port: number = endpoint.port ?? 445;
    const path: string = encodeSmbPath(decodeSmbPath(endpoint.path));
    if (endpoint.scheme !== 'smb' || !/^[A-Za-z0-9](?:[A-Za-z0-9.-]*[A-Za-z0-9])?$/.test(endpoint.host) ||
      !Number.isInteger(port) || port < 1 || port > 65535 ||
      (this.share === undefined ? path !== '/' : !safeSmbName(this.share)) ||
      /[\u0000-\u001f\u007f]/.test(this.domain)) {
      throw new ReadOnlyNetworkError('INVALID_ENDPOINT', 'session');
    }
    if (!credentials.hasValue()) throw new ReadOnlyNetworkError('INVALID_CREDENTIALS', 'session');
    const handle: ReadOnlyNetworkSessionHandle = { kind: 'session', id: String(++this.nextId) };
    const validated: ReadOnlyNetworkEndpoint = { scheme: 'smb', host: endpoint.host, port, path };
    const session: ReadOnlyNetworkSession = new ReadOnlyNetworkSession(handle, validated, credentials);
    this.sessions.set(session, { pending: new Set<Promise<void>>(), sharePool: new Map<string, PooledSmbShare>() });
    return session;
  }

  async list(session: ReadOnlyNetworkSession, path: string): Promise<ReadonlyArray<ReadOnlyNetworkEntry>> {
    const location: SmbLocation = this.location(session, path);
    return this.run(session, 'list', async (): Promise<ReadOnlyNetworkEntry[]> => {
      const entries: ReadOnlyNetworkEntry[] = [];
      if (location.share === undefined) {
        const shares: string[] = await session.useCredentials((username: string, password: string): Promise<string[]> =>
          traced(2, (): Promise<string[]> =>
            smb.listShares(session.endpoint.host, session.endpoint.port ?? 445, username, password, this.domain)));
        for (const name of shares) {
          if (safeSmbName(name) && !name.endsWith('$')) entries.push({ path: '/' + encodeURIComponent(name), name, isDirectory: true });
        }
      } else {
        const rows: SmbEntry[] = await this.withPooledShare(session, location.share, (id: number): Promise<SmbEntry[]> =>
          smb.list(id, location.nativePath));
        const prefix: string = location.encodedPath === '/' ? '' : location.encodedPath;
        for (const row of rows) {
          if (!safeSmbName(row.name)) continue;
          const stat: ReadOnlyNetworkStat = smbStat(row);
          entries.push({
            path: prefix + '/' + encodeURIComponent(row.name), name: row.name, isDirectory: stat.isDirectory,
            size: stat.size, modifiedTimeMs: stat.modifiedTimeMs
          });
        }
      }
      return entries;
    });
  }

  async deleteEntry(session: ReadOnlyNetworkSession, path: string, isDirectory: boolean): Promise<void> {
    const root: SmbLocation = this.location(session, path);
    if (root.share === undefined || root.nativePath === '' || root.encodedPath === session.endpoint.path) {
      throw new ReadOnlyNetworkError('INVALID_ENDPOINT', 'delete');
    }
    const plan: ReadonlyArray<ReadOnlyNetworkEntry> = await networkDeletePlan(this, session, root.encodedPath, isDirectory);
    await this.run(session, 'delete', (): Promise<void> =>
      this.withPooledShare(session, root.share!, async (id: number): Promise<void> => {
        for (const item of plan) {
          const child: SmbLocation = this.location(session, item.path);
          if (child.nativePath === '' || child.share !== root.share) throw new ReadOnlyNetworkError('INVALID_ENDPOINT', 'delete');
          if (item.isDirectory) await smb.rmdir(id, child.nativePath);
          else await smb.unlink(id, child.nativePath);
        }
      }));
  }

  async stat(session: ReadOnlyNetworkSession, path: string): Promise<ReadOnlyNetworkStat> {
    const location: SmbLocation = this.location(session, path);
    return this.run(session, 'stat', async (): Promise<ReadOnlyNetworkStat> => {
      if (location.share === undefined) return { isDirectory: true };
      return this.withPooledShare(session, location.share, async (id: number): Promise<ReadOnlyNetworkStat> => {
        if (location.nativePath === '') return { isDirectory: true };
        return smbStat(await smb.stat(id, location.nativePath));
      });
    });
  }

  async open(session: ReadOnlyNetworkSession, path: string): Promise<ReadOnlyNetworkFileHandle> {
    const location: SmbLocation = this.location(session, path);
    return this.run(session, 'open', async (): Promise<ReadOnlyNetworkFileHandle> => {
      const share: string | undefined = location.share;
      if (share === undefined || location.nativePath.length === 0) throw new ReadOnlyNetworkError('NOT_FOUND', 'open');
      const connectionId: number = await this.connect(session, share);
      let retained: boolean = false;
      try {
        this.requireSession(session);
        const file: SmbFile = await smb.openFile(connectionId, location.nativePath);
        this.requireSession(session);
        const handle: ReadOnlyNetworkFileHandle = {
          kind: 'file', id: String(++this.nextId), sessionId: session.handle.id, size: file.size
        };
        this.files.set(handle.id, { handle, session, connectionId, fileId: file.fileId, reads: new Set<Promise<void>>(), tail: Promise.resolve() });
        retained = true;
        return handle;
      } finally {
        if (!retained) await this.disconnect(connectionId);
      }
    });
  }

  async readAt(file: ReadOnlyNetworkFileHandle, range: ReadOnlyNetworkRange): Promise<ArrayBuffer> {
    const record: SmbOpenFile | undefined = this.files.get(file.id);
    if (record === undefined || record.handle !== file || record.closing !== undefined || !record.session.isOpen()) {
      throw new ReadOnlyNetworkError('SESSION_CLOSED', 'readAt');
    }
    if (!Number.isSafeInteger(range.offset) || !Number.isSafeInteger(range.length) || range.offset < 0 ||
      range.length <= 0 || range.length > MAX_SMB_READ_BYTES || range.offset > file.size - range.length) {
      throw new ReadOnlyNetworkError('RANGE_MISMATCH', 'readAt');
    }
    let pending: Promise<void> | undefined;
    try {
      // One native read per file at a time; a failed read only rejects its own caller.
      const work: Promise<ArrayBuffer> = record.tail.then((): Promise<ArrayBuffer> => {
        if (record.closing !== undefined) throw new ReadOnlyNetworkError('SESSION_CLOSED', 'readAt');
        return smb.readAt(record.connectionId, record.fileId, range.offset, range.length);
      });
      pending = done(work);
      record.tail = pending;
      record.reads.add(pending);
      const bytes: ArrayBuffer = await work;
      if (record.closing !== undefined) throw new ReadOnlyNetworkError('SESSION_CLOSED', 'readAt');
      if (bytes.byteLength !== range.length) throw new ReadOnlyNetworkError('RANGE_MISMATCH', 'readAt');
      return bytes;
    } catch (error) {
      throw sanitizeSmbError(error, 'readAt');
    } finally {
      if (pending !== undefined) record.reads.delete(pending);
    }
  }

  async downloadToFd(session: ReadOnlyNetworkSession, path: string, fd: number,
    options?: NetworkDownloadOptions): Promise<number | undefined> {
    const location: SmbLocation = this.location(session, path);
    const share: string | undefined = location.share;
    if (share === undefined || location.nativePath.length === 0) {
      throw new ReadOnlyNetworkError('NOT_FOUND', 'downloadToFd');
    }
    if (isCancelledOnly(options)) {
      throw new Error('NETWORK_COPY_CANCELLED');
    }
    if (isPausedOnly(options)) {
      throw new Error('NETWORK_COPY_PAUSED');
    }
    if (options?.resumeOffset !== undefined && options.resumeOffset > 0) {
      // Native SMB fast-copy starts at offset 0; return undefined so NetworkCopyManager resumes via readAt.
      return undefined;
    }
    const state: SmbSessionState = this.requireSession(session);
    const work: Promise<number> = this.executeDownloadToFd(session, share, location.nativePath, fd, options);
    const pending: Promise<void> = done(work);
    state.pending.add(pending);
    try {
      const bytes: number = await work;
      this.requireSession(session);
      return bytes;
    } catch (error) {
      if (isCancelledOnly(options) || (error instanceof Error && error.message === 'NETWORK_COPY_CANCELLED')) {
        throw new Error('NETWORK_COPY_CANCELLED');
      }
      if (isPausedOnly(options) || (error instanceof Error && error.message === 'NETWORK_COPY_PAUSED')) {
        throw new Error('NETWORK_COPY_PAUSED');
      }
      if (error instanceof Error && error.message === 'CANCELLED') {
        throw new Error(isPausedOnly(options) ? 'NETWORK_COPY_PAUSED' : 'NETWORK_COPY_CANCELLED');
      }
      throw sanitizeSmbError(error as Object, 'downloadToFd');
    } finally {
      state.pending.delete(pending);
    }
  }

  private async openExtraDownloadHandle(session: ReadOnlyNetworkSession, share: string,
    nativePath: string): Promise<SmbDownloadHandle> {
    const connId: number = await this.connect(session, share);
    let openedFileId: number | undefined;
    try {
      this.requireSession(session);
      const file: SmbFile = await smb.openFile(connId, nativePath);
      openedFileId = file.fileId;
      return { connectionId: connId, fileId: file.fileId };
    } catch (error) {
      if (openedFileId !== undefined) {
        try {
          await smb.closeFile(connId, openedFileId);
        } catch (_) {
          // Connection disconnect handles remaining cleanup.
        }
      }
      await this.disconnect(connId);
      throw error as Error;
    }
  }

  private async executeDownloadToFd(session: ReadOnlyNetworkSession, share: string, nativePath: string,
    fd: number, options?: NetworkDownloadOptions): Promise<number> {
    const primaryConnectionId: number = await this.connect(session, share);
    const connectionIds: number[] = [primaryConnectionId];
    const fileIds: number[] = [];
    let timer: number | undefined;
    try {
      this.requireSession(session);
      if (isCancelledOnly(options)) throw new Error('NETWORK_COPY_CANCELLED');
      if (isPausedOnly(options)) throw new Error('NETWORK_COPY_PAUSED');
      const primaryFile: SmbFile = await smb.openFile(primaryConnectionId, nativePath);
      fileIds.push(primaryFile.fileId);
      this.requireSession(session);
      if (isCancelledOnly(options)) throw new Error('NETWORK_COPY_CANCELLED');
      if (isPausedOnly(options)) throw new Error('NETWORK_COPY_PAUSED');

      if (options?.sequentialOnly !== true && primaryFile.size >= SMB_PARALLEL_MIN_BYTES) {
        const extraCount: number = SMB_PARALLEL_CONNECTIONS - 1;
        const extraTasks: Promise<SmbDownloadHandle>[] = [];
        for (let i: number = 0; i < extraCount; i++) {
          extraTasks.push(this.openExtraDownloadHandle(session, share, nativePath));
        }
        const results: PromiseSettledResult<SmbDownloadHandle>[] = await Promise.allSettled(extraTasks);
        for (const result of results) {
          if (result.status === 'fulfilled') {
            connectionIds.push(result.value.connectionId);
            fileIds.push(result.value.fileId);
          }
        }
      }

      this.requireSession(session);
      if (isCancelledOnly(options)) throw new Error('NETWORK_COPY_CANCELLED');
      if (isPausedOnly(options)) throw new Error('NETWORK_COPY_PAUSED');
      if (options?.isCancelled !== undefined || (options as PausableNetworkDownloadOptions | undefined)?.isPaused !== undefined) {
        let cancelSent: boolean = false;
        timer = setInterval((): void => {
          if (!cancelSent && (isCancelledOnly(options) || isPausedOnly(options) || !session.isOpen())) {
            cancelSent = true;
            for (const id of connectionIds) {
              void smb.cancelDownload(id).catch((): void => {});
            }
          }
        }, 120);
      }
      if (options?.sequentialOnly !== true && connectionIds.length > 1) {
        return await smb.downloadToFdMulti(connectionIds, fileIds, fd, primaryFile.size, options?.onProgress);
      }
      return await smb.downloadToFd(primaryConnectionId, primaryFile.fileId, fd, primaryFile.size, options?.onProgress);
    } finally {
      if (timer !== undefined) clearInterval(timer);
      for (let i: number = 0; i < fileIds.length; i++) {
        try {
          await smb.closeFile(connectionIds[i], fileIds[i]);
        } catch (_) {
          // Connection disconnect handles remaining cleanup.
        }
      }
      const disconnects: Promise<void>[] = [];
      for (const id of connectionIds) {
        disconnects.push(this.disconnect(id));
      }
      await Promise.all(disconnects);
    }
  }

  async close(resource: ReadOnlyNetworkFileHandle | ReadOnlyNetworkSession): Promise<void> {
    if (!(resource instanceof ReadOnlyNetworkSession)) {
      const record: SmbOpenFile | undefined = this.files.get(resource.id);
      if (record !== undefined && record.handle === resource) await this.closeFile(record);
      return;
    }
    const state: SmbSessionState | undefined = this.sessions.get(resource);
    if (state === undefined) return;
    if (state.closing === undefined) {
      resource.close();
      const pending: Promise<void>[] = Array.from(state.pending);
      for (const file of this.files.values()) {
        if (file.session === resource) pending.push(this.closeFile(file));
      }
      state.closing = this.releaseSession(resource, state, pending);
    }
    await state.closing;
  }

  private async releaseSession(session: ReadOnlyNetworkSession, state: SmbSessionState, pending: Promise<void>[]): Promise<void> {
    await Promise.all(pending);
    const disconnects: Promise<void>[] = [];
    for (const entry of state.sharePool.values()) {
      const id: number | undefined = entry.connectionId;
      entry.connectionId = undefined;
      if (id !== undefined) disconnects.push(this.disconnect(id));
    }
    state.sharePool.clear();
    await Promise.all(disconnects);
    this.sessions.delete(session);
  }

  private closeFile(record: SmbOpenFile): Promise<void> {
    if (record.closing === undefined) {
      record.closing = this.releaseFile(record);
    }
    return record.closing;
  }

  private async releaseFile(record: SmbOpenFile): Promise<void> {
    await Promise.all(Array.from(record.reads));
    try {
      await smb.closeFile(record.connectionId, record.fileId);
    } catch (_) {
      // The connection still owns cleanup if the explicit remote close fails.
    } finally {
      await this.disconnect(record.connectionId);
      this.files.delete(record.handle.id);
    }
  }

  private async disconnect(connectionId: number): Promise<void> {
    try {
      await smb.disconnect(connectionId);
    } catch (_) {
      // Native disconnect removes the registry entry before remote teardown.
    }
  }

  private location(session: ReadOnlyNetworkSession, path: string): SmbLocation {
    this.requireSession(session);
    const segments: string[] = decodeSmbPath(path);
    const encodedPath: string = encodeSmbPath(segments);
    const root: string = session.endpoint.path;
    if (root !== '/' && encodedPath !== root && !encodedPath.startsWith(root + '/')) {
      throw new ReadOnlyNetworkError('INVALID_ENDPOINT', 'path');
    }
    const share: string | undefined = this.share ?? segments.shift();
    if (this.share === undefined && share !== undefined && share.endsWith('$')) {
      throw new ReadOnlyNetworkError('NOT_FOUND', 'share');
    }
    return { encodedPath, share, nativePath: segments.join('/') };
  }

  private requireSession(session: ReadOnlyNetworkSession): SmbSessionState {
    const state: SmbSessionState | undefined = this.sessions.get(session);
    if (state === undefined || !session.isOpen()) throw new ReadOnlyNetworkError('SESSION_CLOSED', 'session');
    return state;
  }

  private connect(session: ReadOnlyNetworkSession, share: string): Promise<number> {
    return session.useCredentials((username: string, password: string): Promise<number> =>
      traced(1, (): Promise<number> =>
        smb.connect(session.endpoint.host, session.endpoint.port ?? 445, share, username, password, this.domain)));
  }

  private withPooledShare<T>(session: ReadOnlyNetworkSession, share: string, work: (connectionId: number) => Promise<T>): Promise<T> {
    const state: SmbSessionState = this.requireSession(session);
    let entry: PooledSmbShare | undefined = state.sharePool.get(share);
    if (entry === undefined) {
      entry = { tail: Promise.resolve() };
      state.sharePool.set(share, entry);
    }
    const pooled: PooledSmbShare = entry;
    const run: Promise<T> = pooled.tail.then(async (): Promise<T> => {
      for (let attempt: number = 0; attempt < 2; attempt++) {
        this.requireSession(session);
        if (pooled.connectionId === undefined) {
          const id: number = await this.connect(session, share);
          pooled.connectionId = id;
          try {
            this.requireSession(session);
          } catch (error) {
            pooled.connectionId = undefined;
            await this.disconnect(id);
            throw error as Error;
          }
        }
        try {
          return await work(pooled.connectionId);
        } catch (error) {
          const failed: number | undefined = pooled.connectionId;
          pooled.connectionId = undefined;
          if (failed !== undefined) await this.disconnect(failed);
          if (attempt === 1) throw error as Error;
        }
      }
      throw new ReadOnlyNetworkError('UNREACHABLE', 'share');
    });
    pooled.tail = done(run);
    return run;
  }

  private async run<T>(session: ReadOnlyNetworkSession, operation: string, action: () => Promise<T>): Promise<T> {
    const state: SmbSessionState = this.requireSession(session);
    const work: Promise<T> = traced(operation === 'list' ? 3 : operation === 'stat' ? 4 : 5, action);
    const pending: Promise<void> = done(work);
    state.pending.add(pending);
    try {
      const result: T = await work;
      this.requireSession(session);
      return result;
    } catch (error) {
      throw sanitizeSmbError(error, operation);
    } finally {
      state.pending.delete(pending);
    }
  }
}
