/** Shared read-only contract. No player, persistence, URI, or logging types belong here. */

export type ReadOnlyNetworkScheme = 'http' | 'https' | 'ftp' | 'smb';

export interface ReadOnlyNetworkEndpoint {
  readonly scheme: ReadOnlyNetworkScheme;
  readonly host: string;
  readonly port?: number;
  /** Remote path only; credentials and query strings are never accepted. */
  readonly path: string;
}

export interface ReadOnlyNetworkEntry {
  readonly path: string;
  readonly name: string;
  readonly isDirectory: boolean;
  readonly size?: number;
  readonly modifiedTimeMs?: number;
}

export interface ReadOnlyNetworkStat {
  readonly isDirectory: boolean;
  readonly size?: number;
  readonly modifiedTimeMs?: number;
}

export interface ReadOnlyNetworkSessionHandle {
  readonly kind: 'session';
  readonly id: string;
}

export interface ReadOnlyNetworkFileHandle {
  readonly kind: 'file';
  readonly id: string;
  readonly sessionId: string;
  readonly size: number;
}

export interface ReadOnlyNetworkRange {
  readonly offset: number;
  readonly length: number;
}

export interface NetworkDownloadOptions {
  readonly onProgress?: (deltaBytes: number) => void;
  readonly isCancelled?: () => boolean;
  readonly expectedSize?: number;
  readonly completedChunks?: ReadonlySet<number>;
  readonly onChunkCompleted?: (chunkIndex: number, chunkBytes: number) => void;
  readonly onRangeFallbackReset?: () => void;
  readonly resumeOffset?: number;
  readonly sequentialOnly?: boolean;
}

/** Credentials are intentionally session-only and have no serialization method. */
export class NetworkCredentialSession {
  private username: string | undefined;
  private password: string | undefined;

  constructor(username: string, password: string) {
    const anonymous: boolean = username.length === 0 && password.length === 0;
    if ((!anonymous && (username.length === 0 || password.length === 0)) ||
      /[\u0000-\u001f\u007f]/.test(username + password)) {
      throw new Error('NETWORK_INVALID_CREDENTIALS');
    }
    this.username = username;
    this.password = password;
  }

  isCleared(): boolean {
    return this.username === undefined && this.password === undefined;
  }

  hasValue(): boolean {
    return !this.isCleared();
  }

  /** The adapter may use this only while the session is open; callers cannot read the fields directly. */
  use<T>(consumer: (username: string, password: string) => T): T {
    if (this.username === undefined || this.password === undefined) throw new Error('NETWORK_CREDENTIALS_CLEARED');
    return consumer(this.username, this.password);
  }

  clear(): void {
    this.username = undefined;
    this.password = undefined;
  }
}

export class ReadOnlyNetworkSession {
  private open: boolean = true;
  readonly handle: ReadOnlyNetworkSessionHandle;
  readonly endpoint: ReadOnlyNetworkEndpoint;
  private readonly credentials: NetworkCredentialSession;

  constructor(
    handle: ReadOnlyNetworkSessionHandle,
    endpoint: ReadOnlyNetworkEndpoint,
    credentials: NetworkCredentialSession
  ) {
    this.handle = handle;
    this.endpoint = endpoint;
    this.credentials = credentials;
  }

  isOpen(): boolean {
    return this.open;
  }

  useCredentials<T>(consumer: (username: string, password: string) => T): T {
    if (!this.open) throw new Error('NETWORK_SESSION_CLOSED');
    return this.credentials.use(consumer);
  }

  close(): void {
    if (!this.open) return;
    this.open = false;
    this.credentials.clear();
  }
}

export interface ReadOnlyNetworkSource {
  openSession(endpoint: ReadOnlyNetworkEndpoint, credentials: NetworkCredentialSession): Promise<ReadOnlyNetworkSession>;
  list(session: ReadOnlyNetworkSession, path: string): Promise<ReadonlyArray<ReadOnlyNetworkEntry>>;
  deleteEntry?(session: ReadOnlyNetworkSession, path: string, isDirectory: boolean): Promise<void>;
  stat(session: ReadOnlyNetworkSession, path: string): Promise<ReadOnlyNetworkStat>;
  open(session: ReadOnlyNetworkSession, path: string): Promise<ReadOnlyNetworkFileHandle>;
  readAt(file: ReadOnlyNetworkFileHandle, range: ReadOnlyNetworkRange): Promise<ArrayBuffer>;
  /** Optional protocol-native streaming download directly to an open local fd; undefined falls back to readAt. */
  downloadToFd?(session: ReadOnlyNetworkSession, path: string, fd: number, options?: NetworkDownloadOptions): Promise<number | undefined>;
  close(resource: ReadOnlyNetworkFileHandle | ReadOnlyNetworkSession): Promise<void>;
}

export async function networkDeletePlan(source: ReadOnlyNetworkSource, session: ReadOnlyNetworkSession, path: string,
  isDirectory: boolean): Promise<ReadonlyArray<ReadOnlyNetworkEntry>> {
  const plan: Array<ReadOnlyNetworkEntry> = [];
  await collectDeleteEntries(source, session, { path, name: '', isDirectory }, 0, plan);
  return plan;
}

async function collectDeleteEntries(source: ReadOnlyNetworkSource, session: ReadOnlyNetworkSession,
  entry: ReadOnlyNetworkEntry, depth: number, plan: Array<ReadOnlyNetworkEntry>): Promise<void> {
  if (depth > 16 || plan.length >= 2000) throw new ReadOnlyNetworkError('UNSUPPORTED_RESPONSE', 'delete');
  if (entry.isDirectory) {
    const prefix: string = entry.path + '/';
    for (const child of await source.list(session, entry.path)) {
      if (child.path === entry.path || child.path === prefix) continue;
      const segment: string = child.path.startsWith(prefix) ? decodeURIComponent(child.path.slice(prefix.length)) : '';
      if (!segment || segment === '.' || segment === '..' || /[\/\\\x00-\x1f\x7f]/.test(segment)) {
        throw new ReadOnlyNetworkError('INVALID_ENDPOINT', 'delete');
      }
      await collectDeleteEntries(source, session, child, depth + 1, plan);
    }
  }
  if (plan.length >= 2000) throw new ReadOnlyNetworkError('UNSUPPORTED_RESPONSE', 'delete');
  plan.push(entry);
}

export type ReadOnlyNetworkErrorCode =
  | 'INVALID_ENDPOINT'
  | 'INVALID_CREDENTIALS'
  | 'SESSION_CLOSED'
  | 'UNSUPPORTED_RESPONSE'
  | 'RANGE_MISMATCH'
  | 'PROTOCOL_ERROR'
  | 'NOT_FOUND'
  | 'SHARE_NOT_FOUND'
  | 'UNREACHABLE';

/** Stable, printable error surface; it never includes endpoint, path, or credential text. */
export class ReadOnlyNetworkError extends Error {
  readonly code: ReadOnlyNetworkErrorCode;
  readonly operation: string;
  /** Numeric native status only (NT status or errno); never text. */
  readonly platformCode?: number;

  constructor(code: ReadOnlyNetworkErrorCode, operation: string, platformCode?: number) {
    super(`NETWORK_${code}`);
    this.code = code;
    this.operation = operation;
    this.platformCode = platformCode;
  }
}
