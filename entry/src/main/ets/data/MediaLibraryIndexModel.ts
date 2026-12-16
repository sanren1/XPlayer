/** Pure schema, hashing, fingerprinting, path-depth filtering, guards, and LRU cache for MediaLibraryIndex. */

import type { FolderEntry, FolderView, VideoEntry } from '../media/FolderBrowseModel.ts';
import type { PosterGroup } from '../media/PosterAggregateModel.ts';

export const LIBRARY_DB_NAME: string = 'xplayer_library.db';
export const LIBRARY_SCHEMA_VERSION: number = 1;
export const SERVER_DIR_FRESH_TTL_MS: number = 10 * 60 * 1000;
export const MEDIA_SERVER_LIST_FRESH_TTL_MS: number = 5 * 60 * 1000;

export const LIBRARY_DDL_STATEMENTS: ReadonlyArray<string> = [
  `CREATE TABLE IF NOT EXISTS schema_meta (
    key TEXT PRIMARY KEY,
    value TEXT NOT NULL
  )`,
  `CREATE TABLE IF NOT EXISTS library_roots (
    source_kind TEXT NOT NULL,
    root_id TEXT NOT NULL,
    resolved_root_path TEXT NOT NULL,
    last_synced_at INTEGER NOT NULL,
    extra_json TEXT NOT NULL DEFAULT '{}',
    PRIMARY KEY (source_kind, root_id)
  )`,
  `CREATE TABLE IF NOT EXISTS dir_entries (
    scope_hash TEXT PRIMARY KEY,
    source_kind TEXT NOT NULL,
    root_id TEXT NOT NULL,
    dir_path TEXT NOT NULL,
    parent_path TEXT NOT NULL,
    folders_json TEXT NOT NULL,
    videos_json TEXT NOT NULL,
    fingerprint TEXT NOT NULL,
    updated_at INTEGER NOT NULL
  )`,
  `CREATE TABLE IF NOT EXISTS poster_layouts (
    scope_hash TEXT PRIMARY KEY,
    source_kind TEXT NOT NULL,
    root_id TEXT NOT NULL,
    dir_path TEXT NOT NULL,
    groups_json TEXT NOT NULL,
    posters_json TEXT NOT NULL,
    titles_json TEXT NOT NULL,
    provider TEXT NOT NULL DEFAULT 'tmdb',
    item_count INTEGER NOT NULL DEFAULT 0,
    has_recognized_posters INTEGER NOT NULL DEFAULT 0,
    updated_at INTEGER NOT NULL
  )`,
  `CREATE TABLE IF NOT EXISTS media_server_lists (
    cache_key TEXT PRIMARY KEY,
    server_id TEXT NOT NULL,
    kind TEXT NOT NULL,
    parent_id TEXT NOT NULL,
    sort_key TEXT NOT NULL,
    query_key TEXT NOT NULL,
    items_json TEXT NOT NULL,
    total_count INTEGER NOT NULL,
    updated_at INTEGER NOT NULL
  )`,
  'CREATE INDEX IF NOT EXISTS idx_dir_parent ON dir_entries (source_kind, root_id, parent_path)',
  'CREATE INDEX IF NOT EXISTS idx_dir_root_path ON dir_entries (source_kind, root_id, dir_path)',
  'CREATE INDEX IF NOT EXISTS idx_dir_root ON dir_entries (root_id)',
  'CREATE INDEX IF NOT EXISTS idx_layout_root ON poster_layouts (root_id)',
  'CREATE INDEX IF NOT EXISTS idx_ms_server ON media_server_lists (server_id)'
];

export type LibrarySourceKind = 'local' | 'server' | 'media-server';

export interface CachedDirRecord {
  readonly scopeHash: string;
  readonly sourceKind: LibrarySourceKind;
  readonly rootId: string;
  readonly dirPath: string;
  readonly parentPath: string;
  readonly view: FolderView;
  readonly fingerprint: string;
  readonly updatedAt: number;
}

export interface CachedMediaServerList {
  readonly cacheKey: string;
  readonly serverId: string;
  readonly kind: string;
  readonly parentId: string;
  readonly sortKey: string;
  readonly queryKey: string;
  readonly itemsJson: string;
  readonly totalCount: number;
  readonly updatedAt: number;
}

export interface EncodedFolderViewEntries {
  readonly foldersJson: string;
  readonly videosJson: string;
}

/** Deterministic 16-hex dual-seed FNV-1a digest. */
function fnv1aHex(text: string): string {
  let out: string = '';
  const seeds: ReadonlyArray<number> = [0x811c9dc5, 0x2f1b3a47];
  for (const seed of seeds) {
    let h: number = seed;
    for (let i: number = 0; i < text.length; i++) {
      h ^= text.charCodeAt(i);
      h = Math.imul(h, 0x01000193);
    }
    out += (h >>> 0).toString(16).padStart(8, '0');
  }
  return out;
}

function splitPathSegments(raw: string): Array<string> {
  const slashNorm: string = raw.replace(/\\/g, '/');
  const parts: Array<string> = slashNorm.split('/');
  const out: Array<string> = [];
  for (const part of parts) {
    if (part.length > 0) {
      out.push(part);
    }
  }
  return out;
}

function lexCompare(a: string, b: string): number {
  if (a < b) return -1;
  if (a > b) return 1;
  return 0;
}

export function normalizeDirPath(kind: LibrarySourceKind, raw: string): string {
  const segments: Array<string> = splitPathSegments(raw);
  if (kind === 'server') {
    return segments.length === 0 ? '/' : `/${segments.join('/')}`;
  }
  return segments.join('/');
}

export function parentDirPath(kind: LibrarySourceKind, dirPath: string): string {
  const segments: Array<string> = splitPathSegments(dirPath);
  if (segments.length === 0) {
    return '';
  }
  if (segments.length === 1) {
    return kind === 'server' ? '/' : '';
  }
  const parentSegments: Array<string> = segments.slice(0, segments.length - 1);
  return kind === 'server' ? `/${parentSegments.join('/')}` : parentSegments.join('/');
}

export function dirScopeHash(kind: LibrarySourceKind, rootId: string, dirPath: string): string {
  const normPath: string = normalizeDirPath(kind, dirPath);
  return fnv1aHex(`dir|${kind}|${rootId}|${normPath}`);
}

export function mediaServerListCacheKey(
  serverId: string,
  kind: string,
  parentId: string,
  sortKey: string,
  queryKey: string
): string {
  return fnv1aHex(`ms|${serverId}|${kind}|${parentId}|${sortKey}|${queryKey}`);
}

/**
 * Returns relative depth (1..N) if candidatePath is a strict descendant of ancestorPath,
 * or -1 otherwise. Compares path segments so '/Movie' never matches '/Movies/A'.
 */
export function relativeDirDepth(ancestorPath: string, candidatePath: string): number {
  const ancestorSegments: Array<string> = splitPathSegments(ancestorPath);
  const candidateSegments: Array<string> = splitPathSegments(candidatePath);
  if (candidateSegments.length <= ancestorSegments.length) {
    return -1;
  }
  for (let i: number = 0; i < ancestorSegments.length; i++) {
    if (candidateSegments[i] !== ancestorSegments[i]) {
      return -1;
    }
  }
  return candidateSegments.length - ancestorSegments.length;
}

export function folderViewFingerprint(view: FolderView): string {
  const folderTokens: Array<string> = [];
  for (const f of view.folders) {
    const fc: number = f.folderCount !== undefined ? f.folderCount : -1;
    folderTokens.push(`f|${f.name}|${f.path}|${f.videoCount}|${fc}`);
  }
  folderTokens.sort(lexCompare);

  const videoTokens: Array<string> = [];
  for (const v of view.videos) {
    const size: number = v.size !== undefined ? v.size : -1;
    let subsKey: string = '';
    if (v.subtitlePaths !== undefined && v.subtitlePaths.length > 0) {
      const sortedSubs: Array<string> = v.subtitlePaths.slice().sort(lexCompare);
      subsKey = sortedSubs.join(',');
    }
    videoTokens.push(`v|${v.name}|${v.relativePath}|${size}|${subsKey}`);
  }
  videoTokens.sort(lexCompare);

  const existsFlag: string = view.exists ? '1' : '0';
  return fnv1aHex(`fv|${existsFlag}|F:${folderTokens.join('\u001f')}|V:${videoTokens.join('\u001f')}`);
}

export function childViewsFingerprint(children: ReadonlyMap<string, FolderView>): string {
  const keys: Array<string> = Array.from(children.keys());
  keys.sort(lexCompare);
  const parts: Array<string> = [];
  for (const key of keys) {
    const child: FolderView | undefined = children.get(key);
    if (child !== undefined) {
      parts.push(`${key}=${folderViewFingerprint(child)}`);
    }
  }
  return fnv1aHex(`cv|${parts.join('\u001e')}`);
}

export function encodeFolderViewEntries(view: FolderView): EncodedFolderViewEntries {
  const folders: Array<FolderEntry> = [];
  for (const f of view.folders) {
    if (f.folderCount !== undefined) {
      folders.push({
        name: f.name,
        path: f.path,
        videoCount: f.videoCount,
        folderCount: f.folderCount
      });
    } else {
      folders.push({
        name: f.name,
        path: f.path,
        videoCount: f.videoCount
      });
    }
  }

  const videos: Array<VideoEntry> = [];
  for (const v of view.videos) {
    const hasSize: boolean = v.size !== undefined;
    const hasSubs: boolean = v.subtitlePaths !== undefined;
    if (hasSize && hasSubs) {
      videos.push({
        name: v.name,
        relativePath: v.relativePath,
        size: v.size,
        subtitlePaths: v.subtitlePaths ? v.subtitlePaths.slice() : undefined
      });
    } else if (hasSize) {
      videos.push({
        name: v.name,
        relativePath: v.relativePath,
        size: v.size
      });
    } else if (hasSubs) {
      videos.push({
        name: v.name,
        relativePath: v.relativePath,
        subtitlePaths: v.subtitlePaths ? v.subtitlePaths.slice() : undefined
      });
    } else {
      videos.push({
        name: v.name,
        relativePath: v.relativePath
      });
    }
  }

  return {
    foldersJson: JSON.stringify(folders),
    videosJson: JSON.stringify(videos)
  };
}

function isPlainRecord(value: Object | null | undefined): boolean {
  return value !== null && value !== undefined && typeof value === 'object' && !Array.isArray(value);
}

function decodeFolderEntry(raw: Object | null | undefined): FolderEntry | undefined {
  if (!isPlainRecord(raw)) return undefined;
  const obj: Record<string, Object> = raw as Record<string, Object>;
  const name: Object = obj['name'];
  const path: Object = obj['path'];
  const videoCount: Object = obj['videoCount'];
  const folderCount: Object = obj['folderCount'];
  if (typeof name !== 'string' || typeof path !== 'string' || typeof videoCount !== 'number' || !Number.isFinite(videoCount)) {
    return undefined;
  }
  if (folderCount !== undefined) {
    if (typeof folderCount !== 'number' || !Number.isFinite(folderCount)) {
      return undefined;
    }
    return { name, path, videoCount, folderCount };
  }
  return { name, path, videoCount };
}

function decodeVideoEntry(raw: Object | null | undefined): VideoEntry | undefined {
  if (!isPlainRecord(raw)) return undefined;
  const obj: Record<string, Object> = raw as Record<string, Object>;
  const name: Object = obj['name'];
  const relativePath: Object = obj['relativePath'];
  const size: Object = obj['size'];
  const subsRaw: Object = obj['subtitlePaths'];
  if (typeof name !== 'string' || typeof relativePath !== 'string') {
    return undefined;
  }
  let validSize: number | undefined = undefined;
  if (size !== undefined) {
    if (typeof size !== 'number' || !Number.isFinite(size)) {
      return undefined;
    }
    validSize = size;
  }
  let validSubs: Array<string> | undefined = undefined;
  if (subsRaw !== undefined) {
    if (!Array.isArray(subsRaw)) {
      return undefined;
    }
    validSubs = [];
    for (const item of subsRaw as Array<Object>) {
      if (typeof item !== 'string') {
        return undefined;
      }
      validSubs.push(item);
    }
  }
  if (validSize !== undefined && validSubs !== undefined) {
    return { name, relativePath, size: validSize, subtitlePaths: validSubs };
  }
  if (validSize !== undefined) {
    return { name, relativePath, size: validSize };
  }
  if (validSubs !== undefined) {
    return { name, relativePath, subtitlePaths: validSubs };
  }
  return { name, relativePath };
}

export function decodeFolderViewEntries(foldersJson: string, videosJson: string): FolderView | undefined {
  try {
    const foldersParsed: Object = JSON.parse(foldersJson) as Object;
    const videosParsed: Object = JSON.parse(videosJson) as Object;
    if (!Array.isArray(foldersParsed) || !Array.isArray(videosParsed)) {
      return undefined;
    }
    const folders: Array<FolderEntry> = [];
    for (const item of foldersParsed as Array<Object>) {
      const entry: FolderEntry | undefined = decodeFolderEntry(item);
      if (entry === undefined) return undefined;
      folders.push(entry);
    }
    const videos: Array<VideoEntry> = [];
    for (const item of videosParsed as Array<Object>) {
      const entry: VideoEntry | undefined = decodeVideoEntry(item);
      if (entry === undefined) return undefined;
      videos.push(entry);
    }
    return { folders, videos, exists: true };
  } catch (_) {
    return undefined;
  }
}

export function hasRecognizedPosterGroups(groups: ReadonlyArray<PosterGroup>): boolean {
  for (const g of groups) {
    if (g.kind === 'tv' || g.kind === 'movie') {
      return true;
    }
  }
  return false;
}

export function isDegradedLayoutOverwrite(
  existingHasRecognized: boolean,
  nextHasRecognized: boolean,
  childrenReady: boolean
): boolean {
  return existingHasRecognized && !nextHasRecognized && !childrenReady;
}

export function isFreshTimestamp(updatedAt: number, ttlMs: number, now?: number): boolean {
  if (!Number.isFinite(updatedAt) || updatedAt <= 0 || !Number.isFinite(ttlMs) || ttlMs <= 0) {
    return false;
  }
  const current: number = now !== undefined ? now : Date.now();
  const age: number = current - updatedAt;
  return age >= 0 && age < ttlMs;
}

export class LruMap<K, V> {
  private readonly maxEntries: number;
  private readonly entries: Map<K, V> = new Map<K, V>();

  constructor(maxEntries: number) {
    this.maxEntries = maxEntries > 0 ? Math.floor(maxEntries) : 1;
  }

  get(key: K): V | undefined {
    const value: V | undefined = this.entries.get(key);
    if (value === undefined && !this.entries.has(key)) {
      return undefined;
    }
    this.entries.delete(key);
    this.entries.set(key, value as V);
    return value;
  }

  set(key: K, value: V): void {
    if (this.entries.has(key)) {
      this.entries.delete(key);
    }
    this.entries.set(key, value);
    while (this.entries.size > this.maxEntries) {
      const oldest: IteratorResult<K> = this.entries.keys().next();
      if (oldest.done) {
        break;
      }
      this.entries.delete(oldest.value);
    }
  }

  has(key: K): boolean {
    return this.entries.has(key);
  }

  delete(key: K): boolean {
    return this.entries.delete(key);
  }

  deleteWhere(predicate: (value: V, key: K) => boolean): number {
    const toDelete: Array<K> = [];
    this.entries.forEach((value: V, key: K): void => {
      if (predicate(value, key)) {
        toDelete.push(key);
      }
    });
    for (const key of toDelete) {
      this.entries.delete(key);
    }
    return toDelete.length;
  }

  clear(): void {
    this.entries.clear();
  }

  get size(): number {
    return this.entries.size;
  }
}
