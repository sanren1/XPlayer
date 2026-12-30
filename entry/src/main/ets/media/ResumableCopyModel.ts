export type ResumableCopyState = 'queued' | 'copying' | 'paused' | 'error' | 'completed';

export type ResumableCopyProtocol = 'webdav' | 'smb' | 'ftp' | 'jellyfin' | 'emby';

export const RESUMABLE_COPY_CHUNK_BYTES: number = 2 * 1024 * 1024;
const STATE_SCHEMA_VERSION: number = 1;

export interface ResumableCopyFileItem {
  readonly remotePath: string;
  readonly name: string;
  readonly relativeTargetPath: string;
  readonly partFileName: string;
  readonly expectedSize: number;
  readonly completed: boolean;
  readonly completedChunks: ReadonlyArray<number>;
  readonly sequentialBytes: number;
  readonly etag?: string;
  readonly modifiedTimeMs?: number;
}

export interface ResumableCopyJobRecord {
  readonly taskId: string;
  readonly kind: ResumableCopyProtocol;
  readonly serverId: string;
  readonly title: string;
  readonly targetDirUri: string;
  readonly targetFolderName: string;
  readonly ownerKey?: string;
  readonly state: ResumableCopyState;
  readonly bytes: number;
  readonly total: number;
  readonly errorMessage?: string;
  readonly updatedAtMs: number;
  readonly rootPath?: string;
  readonly rootName?: string;
  readonly rootIsDirectory?: boolean;
  readonly rootFolderName?: string;
  readonly planned: boolean;
  readonly directories?: ReadonlyArray<string>;
  readonly files: ReadonlyArray<ResumableCopyFileItem>;
}

export interface ResumableCopyTaskView {
  readonly taskId: string;
  readonly kind: ResumableCopyProtocol;
  readonly title: string;
  readonly targetFolderName: string;
  readonly state: ResumableCopyState;
  readonly progress: number;
  readonly bytes: number;
  readonly total: number;
  readonly fileIndex: number;
  readonly fileCount: number;
  readonly rateText: string;
  readonly etaText: string;
  readonly errorMessage?: string;
  readonly ownerKey?: string;
  readonly cancelling?: boolean;
}

export interface ResumableCopyDecodeResult {
  readonly ok: boolean;
  readonly records: Array<ResumableCopyJobRecord>;
}

const MAX_ETAG_LENGTH: number = 256;

function sanitizeEtag(raw: Object | undefined): string | undefined {
  if (typeof raw !== 'string') {
    return undefined;
  }
  const trimmed: string = raw.trim();
  if (trimmed.length === 0 || trimmed.length > MAX_ETAG_LENGTH || /[\u0000-\u001f\u007f]/.test(trimmed)) {
    return undefined;
  }
  return trimmed;
}

function sanitizeModifiedTimeMs(raw: Object | undefined): number | undefined {
  if (typeof raw !== 'number' || !Number.isFinite(raw) || raw < 0) {
    return undefined;
  }
  return Math.floor(raw);
}

const VALID_PROTOCOLS: ReadonlySet<string> = new Set<string>(['webdav', 'smb', 'ftp', 'jellyfin', 'emby']);
const VALID_STATES: ReadonlySet<string> = new Set<string>(['queued', 'copying', 'paused', 'error', 'completed']);
const SAFE_PART_RE: RegExp = /^\.xp-[a-z0-9]{1,16}-\d+\.part$/;

export function deterministicCopyPartName(taskId: string, fileIndex: number): string {
  const cleaned: string = taskId.replace(/[^A-Za-z0-9]/g, '').toLowerCase().slice(0, 8);
  const safe8: string = cleaned.length > 0 ? cleaned : '00000000';
  const idx: number = Number.isFinite(fileIndex) && fileIndex >= 0 ? Math.floor(fileIndex) : 0;
  return `.xp-${safe8}-${idx}.part`;
}

export function computeChunkCount(totalBytes: number, chunkBytes: number = RESUMABLE_COPY_CHUNK_BYTES): number {
  if (!Number.isFinite(totalBytes) || totalBytes <= 0 || !Number.isFinite(chunkBytes) || chunkBytes <= 0) {
    return 0;
  }
  return Math.ceil(Math.floor(totalBytes) / Math.floor(chunkBytes));
}

export function computeFileCompletedBytes(
  file: ResumableCopyFileItem,
  chunkBytes: number = RESUMABLE_COPY_CHUNK_BYTES
): number {
  const expected: number = Number.isFinite(file.expectedSize) && file.expectedSize > 0
    ? Math.floor(file.expectedSize)
    : 0;
  if (file.completed) {
    return expected > 0 ? expected : Math.max(0, Math.floor(file.sequentialBytes));
  }
  if (file.completedChunks.length > 0 && expected > 0) {
    const effectiveChunk: number = Number.isFinite(chunkBytes) && chunkBytes > 0
      ? Math.floor(chunkBytes)
      : RESUMABLE_COPY_CHUNK_BYTES;
    const chunkCount: number = computeChunkCount(expected, effectiveChunk);
    const seen: Set<number> = new Set<number>();
    let sum: number = 0;
    for (let i: number = 0; i < file.completedChunks.length; i++) {
      const idx: number = file.completedChunks[i];
      if (!Number.isInteger(idx) || idx < 0 || idx >= chunkCount || seen.has(idx)) {
        continue;
      }
      seen.add(idx);
      const start: number = idx * effectiveChunk;
      const len: number = Math.min(effectiveChunk, expected - start);
      if (len > 0) {
        sum += len;
      }
    }
    return Math.min(expected, sum);
  }
  const seq: number = Number.isFinite(file.sequentialBytes) && file.sequentialBytes > 0
    ? Math.floor(file.sequentialBytes)
    : 0;
  return expected > 0 ? Math.min(expected, seq) : seq;
}

export function markFileChunkCompleted(
  file: ResumableCopyFileItem,
  chunkIndex: number,
  chunkBytes: number = RESUMABLE_COPY_CHUNK_BYTES
): ResumableCopyFileItem {
  if (!Number.isInteger(chunkIndex) || chunkIndex < 0) {
    return file;
  }
  if (file.expectedSize > 0 && chunkIndex >= computeChunkCount(file.expectedSize, chunkBytes)) {
    return file;
  }
  const set: Set<number> = new Set<number>();
  for (let i: number = 0; i < file.completedChunks.length; i++) {
    const existing: number = file.completedChunks[i];
    if (Number.isInteger(existing) && existing >= 0) {
      set.add(existing);
    }
  }
  if (set.has(chunkIndex)) {
    return file;
  }
  set.add(chunkIndex);
  const sorted: Array<number> = Array.from(set).sort((a: number, b: number): number => a - b);
  return {
    remotePath: file.remotePath,
    name: file.name,
    relativeTargetPath: file.relativeTargetPath,
    partFileName: file.partFileName,
    expectedSize: file.expectedSize,
    completed: file.completed,
    completedChunks: sorted,
    sequentialBytes: file.sequentialBytes,
    etag: sanitizeEtag(file.etag),
    modifiedTimeMs: sanitizeModifiedTimeMs(file.modifiedTimeMs)
  };
}

export function computeJobCompletedBytes(
  files: ReadonlyArray<ResumableCopyFileItem>,
  chunkBytes: number = RESUMABLE_COPY_CHUNK_BYTES
): number {
  let sum: number = 0;
  for (let i: number = 0; i < files.length; i++) {
    sum += computeFileCompletedBytes(files[i], chunkBytes);
  }
  return sum;
}

export function isSafeRelativeCopyPath(rel: string): boolean {
  if (rel.length === 0 || rel.startsWith('/') || rel.endsWith('/') || /[\u0000\\]/.test(rel)) {
    return false;
  }
  const parts: Array<string> = rel.split('/');
  for (let i: number = 0; i < parts.length; i++) {
    const part: string = parts[i];
    if (part.length === 0 || part === '.' || part === '..') {
      return false;
    }
  }
  return true;
}

function isSafePartFileName(name: string): boolean {
  return SAFE_PART_RE.test(name);
}

function sanitizeFileItem(file: ResumableCopyFileItem): ResumableCopyFileItem {
  const chunks: Array<number> = [];
  const seen: Set<number> = new Set<number>();
  for (let i: number = 0; i < file.completedChunks.length; i++) {
    const idx: number = file.completedChunks[i];
    if (Number.isInteger(idx) && idx >= 0 && !seen.has(idx)) {
      seen.add(idx);
      chunks.push(idx);
    }
  }
  chunks.sort((a: number, b: number): number => a - b);
  return {
    remotePath: file.remotePath,
    name: file.name,
    relativeTargetPath: file.relativeTargetPath,
    partFileName: file.partFileName,
    expectedSize: Number.isFinite(file.expectedSize) && file.expectedSize > 0 ? Math.floor(file.expectedSize) : 0,
    completed: file.completed === true,
    completedChunks: chunks,
    sequentialBytes: Number.isFinite(file.sequentialBytes) && file.sequentialBytes > 0 ? Math.floor(file.sequentialBytes) : 0,
    etag: sanitizeEtag(file.etag),
    modifiedTimeMs: sanitizeModifiedTimeMs(file.modifiedTimeMs)
  };
}

interface EncodedQueueEnvelope {
  readonly version: number;
  readonly jobs: Array<ResumableCopyJobRecord>;
}

/**
 * Serializes only whitelisted metadata fields; credentials, tokens, hosts, and media URLs are never persisted.
 */
export function encodeResumableCopyQueue(records: ReadonlyArray<ResumableCopyJobRecord>): string {
  const jobs: Array<ResumableCopyJobRecord> = [];
  for (let i: number = 0; i < records.length; i++) {
    const rec: ResumableCopyJobRecord = records[i];
    if (rec.state === 'completed') {
      continue;
    }
    const cleanFiles: Array<ResumableCopyFileItem> = [];
    for (let j: number = 0; j < rec.files.length; j++) {
      cleanFiles.push(sanitizeFileItem(rec.files[j]));
    }
    const cleanRecord: ResumableCopyJobRecord = {
      taskId: rec.taskId,
      kind: rec.kind,
      serverId: rec.serverId,
      title: rec.title,
      targetDirUri: rec.targetDirUri,
      targetFolderName: rec.targetFolderName,
      ownerKey: rec.ownerKey,
      state: rec.state,
      bytes: Number.isFinite(rec.bytes) && rec.bytes >= 0 ? Math.floor(rec.bytes) : 0,
      total: Number.isFinite(rec.total) && rec.total >= 0 ? Math.floor(rec.total) : 0,
      errorMessage: rec.errorMessage,
      updatedAtMs: Number.isFinite(rec.updatedAtMs) && rec.updatedAtMs >= 0 ? Math.floor(rec.updatedAtMs) : 0,
      rootPath: rec.rootPath,
      rootName: rec.rootName,
      rootIsDirectory: rec.rootIsDirectory,
      rootFolderName: rec.rootFolderName,
      planned: rec.planned === true,
      directories: rec.directories !== undefined ? rec.directories.slice() : undefined,
      files: cleanFiles
    };
    jobs.push(cleanRecord);
  }
  const envelope: EncodedQueueEnvelope = { version: STATE_SCHEMA_VERSION, jobs };
  return JSON.stringify(envelope);
}

function decodeFileItem(raw: Object): ResumableCopyFileItem | undefined {
  if (raw === null || typeof raw !== 'object' || Array.isArray(raw)) {
    return undefined;
  }
  const obj: Record<string, Object> = raw as Record<string, Object>;
  const remotePath: Object = obj['remotePath'];
  const name: Object = obj['name'];
  const relativeTargetPath: Object = obj['relativeTargetPath'];
  const partFileName: Object = obj['partFileName'];
  if (typeof remotePath !== 'string' || remotePath.length === 0 ||
    typeof name !== 'string' || name.length === 0 ||
    typeof relativeTargetPath !== 'string' || !isSafeRelativeCopyPath(relativeTargetPath) ||
    typeof partFileName !== 'string' || !isSafePartFileName(partFileName)) {
    return undefined;
  }
  const rawExpected: Object = obj['expectedSize'];
  const expectedSize: number = typeof rawExpected === 'number' && Number.isFinite(rawExpected) && rawExpected >= 0
    ? Math.floor(rawExpected)
    : 0;
  const completed: boolean = obj['completed'] === true;
  const rawChunks: Object = obj['completedChunks'];
  const chunkCount: number = computeChunkCount(expectedSize);
  const completedChunks: Array<number> = [];
  if (Array.isArray(rawChunks)) {
    const seen: Set<number> = new Set<number>();
    const list: Array<Object> = rawChunks as Array<Object>;
    for (let i: number = 0; i < list.length; i++) {
      const item: Object = list[i];
      if (typeof item === 'number' && Number.isInteger(item) && item >= 0 &&
        (chunkCount === 0 || item < chunkCount) && !seen.has(item)) {
        seen.add(item);
        completedChunks.push(item);
      }
    }
    completedChunks.sort((a: number, b: number): number => a - b);
  }
  const rawSeq: Object = obj['sequentialBytes'];
  const sequentialBytes: number = typeof rawSeq === 'number' && Number.isFinite(rawSeq) && rawSeq >= 0
    ? Math.floor(rawSeq)
    : 0;
  const etag: string | undefined = sanitizeEtag(obj['etag']);
  const modifiedTimeMs: number | undefined = sanitizeModifiedTimeMs(obj['modifiedTimeMs']);
  return {
    remotePath,
    name,
    relativeTargetPath,
    partFileName,
    expectedSize,
    completed,
    completedChunks,
    sequentialBytes,
    etag,
    modifiedTimeMs
  };
}

function decodeJobRecord(raw: Object): ResumableCopyJobRecord | undefined {
  if (raw === null || typeof raw !== 'object' || Array.isArray(raw)) {
    return undefined;
  }
  const obj: Record<string, Object> = raw as Record<string, Object>;
  const taskId: Object = obj['taskId'];
  const kind: Object = obj['kind'];
  const serverId: Object = obj['serverId'];
  const title: Object = obj['title'];
  const targetDirUri: Object = obj['targetDirUri'];
  const targetFolderName: Object = obj['targetFolderName'];
  const rawState: Object = obj['state'];
  if (typeof taskId !== 'string' || taskId.length === 0 ||
    typeof kind !== 'string' || !VALID_PROTOCOLS.has(kind) ||
    typeof serverId !== 'string' || serverId.length === 0 ||
    typeof title !== 'string' || title.length === 0 ||
    typeof targetDirUri !== 'string' || targetDirUri.length === 0 ||
    typeof targetFolderName !== 'string' ||
    typeof rawState !== 'string' || !VALID_STATES.has(rawState)) {
    return undefined;
  }
  if (rawState === 'completed') {
    return undefined;
  }
  // Cold-start recovery: any job that was copying or queued becomes paused until the user resumes.
  const state: ResumableCopyState = rawState === 'copying' || rawState === 'queued'
    ? 'paused'
    : (rawState as ResumableCopyState);

  const rawFiles: Object = obj['files'];
  if (!Array.isArray(rawFiles)) {
    return undefined;
  }
  const files: Array<ResumableCopyFileItem> = [];
  const rawFileList: Array<Object> = rawFiles as Array<Object>;
  for (let i: number = 0; i < rawFileList.length; i++) {
    const file: ResumableCopyFileItem | undefined = decodeFileItem(rawFileList[i]);
    if (file !== undefined) {
      files.push(file);
    }
  }
  const planned: boolean = obj['planned'] === true;
  if (planned && files.length === 0) {
    return undefined;
  }
  const rawDirs: Object = obj['directories'];
  let directories: Array<string> | undefined = undefined;
  if (Array.isArray(rawDirs)) {
    directories = [];
    const dirList: Array<Object> = rawDirs as Array<Object>;
    for (let i: number = 0; i < dirList.length; i++) {
      const dir: Object = dirList[i];
      if (typeof dir === 'string' && isSafeRelativeCopyPath(dir)) {
        directories.push(dir);
      }
    }
  }
  const rawTotal: Object = obj['total'];
  const total: number = typeof rawTotal === 'number' && Number.isFinite(rawTotal) && rawTotal >= 0
    ? Math.floor(rawTotal)
    : 0;
  const rawBytes: Object = obj['bytes'];
  const fileComputedBytes: number = computeJobCompletedBytes(files);
  const bytes: number = fileComputedBytes > 0
    ? fileComputedBytes
    : (typeof rawBytes === 'number' && Number.isFinite(rawBytes) && rawBytes >= 0 ? Math.floor(rawBytes) : 0);
  const rawUpdated: Object = obj['updatedAtMs'];
  const updatedAtMs: number = typeof rawUpdated === 'number' && Number.isFinite(rawUpdated) && rawUpdated >= 0
    ? Math.floor(rawUpdated)
    : 0;
  const ownerKey: string | undefined = typeof obj['ownerKey'] === 'string' && obj['ownerKey'].length > 0
    ? obj['ownerKey']
    : undefined;
  const errorMessage: string | undefined = typeof obj['errorMessage'] === 'string' && obj['errorMessage'].length > 0
    ? obj['errorMessage']
    : undefined;
  const rootPath: string | undefined = typeof obj['rootPath'] === 'string' && obj['rootPath'].length > 0
    ? obj['rootPath']
    : undefined;
  const rootName: string | undefined = typeof obj['rootName'] === 'string' && obj['rootName'].length > 0
    ? obj['rootName']
    : undefined;
  const rootIsDirectory: boolean | undefined = typeof obj['rootIsDirectory'] === 'boolean'
    ? obj['rootIsDirectory']
    : undefined;
  const rootFolderName: string | undefined = typeof obj['rootFolderName'] === 'string' &&
    obj['rootFolderName'].length > 0 && isSafeRelativeCopyPath(obj['rootFolderName'])
    ? obj['rootFolderName']
    : undefined;

  return {
    taskId,
    kind: kind as ResumableCopyProtocol,
    serverId,
    title,
    targetDirUri,
    targetFolderName,
    ownerKey,
    state,
    bytes: total > 0 ? Math.min(total, bytes) : bytes,
    total,
    errorMessage,
    updatedAtMs,
    rootPath,
    rootName,
    rootIsDirectory,
    rootFolderName,
    planned,
    directories,
    files
  };
}

/**
 * Decodes persisted copy queue state with corruption status so callers can back up damaged files.
 */
export function decodeResumableCopyQueueWithStatus(raw: string): ResumableCopyDecodeResult {
  if (raw.trim().length === 0) {
    return { ok: true, records: [] };
  }
  let parsed: Object;
  try {
    parsed = JSON.parse(raw) as Object;
  } catch (_) {
    return { ok: false, records: [] };
  }
  if (parsed === null || typeof parsed !== 'object' || Array.isArray(parsed)) {
    return { ok: false, records: [] };
  }
  const obj: Record<string, Object> = parsed as Record<string, Object>;
  const jobsRaw: Object = obj['jobs'];
  if (!Array.isArray(jobsRaw)) {
    return { ok: false, records: [] };
  }
  const result: Array<ResumableCopyJobRecord> = [];
  const seenIds: Set<string> = new Set<string>();
  const list: Array<Object> = jobsRaw as Array<Object>;
  for (let i: number = 0; i < list.length; i++) {
    const job: ResumableCopyJobRecord | undefined = decodeJobRecord(list[i]);
    if (job !== undefined && !seenIds.has(job.taskId)) {
      seenIds.add(job.taskId);
      result.push(job);
    }
  }
  return { ok: true, records: result };
}

/**
 * Decodes persisted copy queue state. On cold start, copying/queued jobs are downgraded to paused.
 */
export function decodeResumableCopyQueue(raw: string): Array<ResumableCopyJobRecord> {
  return decodeResumableCopyQueueWithStatus(raw).records;
}
