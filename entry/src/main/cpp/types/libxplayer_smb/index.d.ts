export interface SmbStat {
  isDir: boolean;
  size: number;
  mtimeMs: number;
}

export interface SmbEntry extends SmbStat {
  name: string;
}

export interface SmbFile {
  fileId: number;
  size: number;
}

export function connect(host: string, port: number, share: string, username: string, password: string,
  domain: string): Promise<number>;
export function listShares(host: string, port: number, username: string, password: string,
  domain: string): Promise<Array<string>>;
export function list(connId: number, path: string): Promise<Array<SmbEntry>>;
export function unlink(connectionId: number, path: string): Promise<void>;
export function rmdir(connectionId: number, path: string): Promise<void>;
export function stat(connId: number, path: string): Promise<SmbStat>;
export function openFile(connId: number, path: string): Promise<SmbFile>;
export function readAt(connId: number, fileId: number, offset: number, length: number): Promise<ArrayBuffer>;
export function downloadToFd(connId: number, fileId: number, fd: number, size: number,
  onProgress?: (deltaBytes: number) => void): Promise<number>;
export function downloadToFdMulti(connectionIds: number[], fileIds: number[], fd: number, fileSize: number,
  onProgress?: (deltaBytes: number) => void): Promise<number>;
export function cancelDownload(connId: number): Promise<void>;
export function closeFile(connId: number, fileId: number): Promise<void>;
export function disconnect(connId: number): Promise<void>;
