export interface TorrentFileInfo {
  readonly index: number;
  readonly path: string;
  readonly size: number;
  readonly isVideo: boolean;
}

export interface TorrentMetadata {
  readonly infoHash: string;
  readonly name: string;
  readonly totalSize: number;
  readonly files: Array<TorrentFileInfo>;
}

export interface TorrentStatus {
  readonly fileBytes?: Array<number>;
  readonly state: 'checking' | 'metadata' | 'downloading' | 'seeding' | 'paused' | 'error';
  readonly progress: number;
  readonly downloadRate: number;
  readonly uploadRate: number;
  readonly numPeers: number;
  readonly infoHash: string;
  readonly numSeeds: number;
  readonly numTrackers: number;
  readonly workingTrackers: number;
  readonly downloadedBytes: number;
  readonly totalBytes: number;
  readonly listPeers?: number;
  readonly listSeeds?: number;
  readonly connectCandidates?: number;
  readonly listenPort?: number;
  readonly hasIncoming?: boolean;
  readonly playableFileIndices?: Array<number>;
}

export interface TorrentSessionSettings {
  readonly uploadLimitBytes: number;
  readonly downloadLimitBytes: number;
  readonly enableDht: boolean;
  readonly enableLsd: boolean;
  readonly allowSystemProxy: boolean;
  readonly listenPort?: number;
}

export interface AddTorrentOptions {
  readonly magnet?: string;
  readonly torrentBytes?: ArrayBuffer;
  // Private stream root (the engine appends the info hash) or one unique download job directory.
  readonly saveDir: string;
  readonly trackers: Array<string>;
  readonly sequential: boolean;
}

export function initSession(cacheDir: string, listenPort?: number): boolean;
export function updateSettings(settings: TorrentSessionSettings): void;
export function addSource(options: AddTorrentOptions): string;
export function addSourceAsync(options: AddTorrentOptions): Promise<string>;
export function getMetadata(taskId: string, timeoutMs: number): Promise<TorrentMetadata>;
export function selectFiles(taskId: string, fileIndices: Array<number>, sequential: boolean,
  prioritizeHeadTail?: boolean): boolean;
export function selectFilesAsync(taskId: string, fileIndices: Array<number>, sequential: boolean,
  prioritizeHeadTail?: boolean): Promise<boolean>;
export function clearPieceDeadlines(taskId: string): boolean;
export function prioritizeRange(taskId: string, fileIndex: number, offset: number, length: number): void;
export function getContiguousEndOffset(taskId: string, fileIndex: number, fromOffset: number): number;
export function getContiguousEndOffsetAsync(taskId: string, fileIndex: number, fromOffset: number): Promise<number>;
export function prioritizeAhead(taskId: string, fileIndex: number, fromOffset: number): boolean;
export function prioritizeAheadAsync(taskId: string, fileIndex: number, fromOffset: number): Promise<boolean>;
export function readFileRange(taskId: string, fileIndex: number, offset: number, length: number,
  timeoutMs: number): Promise<ArrayBuffer>;
export function getDownloadStatus(taskId: string, includeFileBytes: boolean): Promise<TorrentStatus>;
export function getStatus(taskId: string, includeFileBytes?: boolean): TorrentStatus | undefined;
export function getStatusAsync(taskId: string, includeFileBytes?: boolean): Promise<TorrentStatus | undefined>;
export function pauseTask(taskId: string): void;
export function resumeTask(taskId: string): void;
export function resumeTaskAsync(taskId: string): Promise<void>;
export function refreshPeers(taskId: string): boolean;
export function refreshNetwork(): void;
export function reconnectTask(taskId: string): boolean;
export function removeTask(taskId: string, deleteFiles: boolean): void;
export function removeTaskAsync(taskId: string, deleteFiles?: boolean): Promise<void>;
export function shutdownSession(): void;
export function allocatedFileSize(path: string): number;
export function allocatedFileSizeAsync(path: string): Promise<number>;
export function createDownloadPart(path: string): number;
export function createDownloadPartAsync(path: string): Promise<number>;
export function finishDownloadPart(source: string, target: string): boolean;
export function finishDownloadPartAsync(source: string, target: string): Promise<boolean>;
