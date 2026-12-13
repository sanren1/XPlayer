/**
 * SMB-A only: a future read-only source boundary.
 *
 * This file deliberately contains types only. It is not imported by the app,
 * does not hold passwords, and does not describe a network or URI mechanism.
 */

export interface SmbEndpoint {
  readonly server: string;
  readonly share?: string;
}

/** An ephemeral lookup handle; never a password and never persisted. */
export interface SmbCredentialReference {
  readonly kind: 'ephemeral';
  readonly id: string;
}

export interface SmbConnection {
  readonly kind: 'connection';
  readonly id: string;
}

export interface SmbDirectoryEntry {
  readonly path: string;
  readonly isDirectory: boolean;
  readonly size: number;
  readonly modifiedTimeMs: number;
}

export interface SmbStat {
  readonly isDirectory: boolean;
  readonly size: number;
  readonly modifiedTimeMs: number;
}

export interface SmbFileHandle {
  readonly kind: 'file';
  readonly id: string;
  readonly connectionId: string;
  readonly size: number;
}

/**
 * Future read-only SMB adapter contract. The implementation owns connection
 * and file handles; callers must close a file before its connection.
 */
export interface SmbSourcePort {
  connect(endpoint: SmbEndpoint, credential?: SmbCredentialReference): Promise<SmbConnection>;
  list(connection: SmbConnection, path: string): Promise<SmbDirectoryEntry[]>;
  stat(connection: SmbConnection, path: string): Promise<SmbStat>;
  open(connection: SmbConnection, path: string): Promise<SmbFileHandle>;
  readAt(file: SmbFileHandle, offset: number, length: number): Promise<ArrayBuffer>;
  close(resource: SmbFileHandle | SmbConnection): Promise<void>;
}
