import { common } from '@kit.AbilityKit';
import { relationalStore } from '@kit.ArkData';
import { fileIo as fs } from '@kit.CoreFileKit';
import { FolderView, MAX_POSTER_SCAN_DEPTH } from '../media/FolderBrowseModel';
import { MediaServerItem, MediaServerLibrary } from '../media/MediaServerCore';
import {
  CachedDirRecord,
  CachedMediaServerList,
  EncodedFolderViewEntries,
  LIBRARY_DB_NAME,
  LIBRARY_DDL_STATEMENTS,
  LIBRARY_SCHEMA_VERSION,
  LruMap,
  decodeFolderViewEntries,
  dirScopeHash,
  encodeFolderViewEntries,
  folderViewFingerprint,
  hasRecognizedPosterGroups,
  isDegradedLayoutOverwrite,
  normalizeDirPath,
  parentDirPath,
  relativeDirDepth
} from './MediaLibraryIndexModel';
import { PosterCache } from './PosterCache';
import {
  POSTER_LAYOUT_CACHE_VERSION,
  PosterLayoutSnapshot,
  decodePosterLayoutSnapshotObject,
  posterLayoutScopeHash
} from './PosterLayoutCacheModel';

function escapeSqlLike(value: string): string {
  return value.replace(/\\/g, '\\\\').replace(/%/g, '\\%').replace(/_/g, '\\_');
}

const POSTER_LAYOUT_SAVE_DEBOUNCE_MS: number = 400;
const MAX_POSTER_LAYOUTS_L1: number = 40;
const MAX_DIR_ENTRIES_L1: number = 120;
const MAX_DESCENDANT_TREES_L1: number = 30;
const MAX_RESOLVED_ROOTS_L1: number = 40;
const MAX_MEDIA_SERVER_LISTS_L1: number = 40;
const MAX_MEDIA_SERVER_VIEW_STATES_L1: number = 12;

export interface MediaServerViewStackItem {
  readonly kind: 'library' | 'container';
  readonly id: string;
  readonly title: string;
  readonly collectionType?: string;
}

export interface MediaServerViewState {
  readonly stack: Array<MediaServerViewStackItem>;
  readonly sortOption: 'name' | 'dateAdded' | 'premiereDate' | 'rating';
  readonly ascending: boolean;
  readonly query: string;
  readonly libraries: Array<MediaServerLibrary>;
  readonly items: Array<MediaServerItem>;
  readonly totalCount: number;
  readonly scrollOffset: number;
}

export interface DescendantDirsResult {
  readonly children: Map<string, FolderView>;
  readonly updatedAt: number;
}

export interface IndexedPosterLayoutSummary {
  readonly sourceKind: 'local' | 'server';
  readonly rootId: string;
  readonly dirPath: string;
  readonly groupsJson: string;
  readonly titlesJson: string;
}

export interface IndexedDirEntrySummary {
  readonly sourceKind: 'local' | 'server';
  readonly rootId: string;
  readonly dirPath: string;
  readonly videosJson: string;
}

export interface IndexedMediaServerListSummary {
  readonly serverId: string;
  readonly kind: string;
  readonly itemsJson: string;
}

interface PendingDirRow {
  readonly scopeHash: string;
  readonly dirPath: string;
  readonly parentPath: string;
  readonly foldersJson: string;
  readonly videosJson: string;
  readonly fingerprint: string;
}

/**
 * Unified local SQLite media library index (`xplayer_library.db`, relationalStore S1)
 * fronted by synchronous L1 memory LRU caches for 0ms UI-thread peeks.
 * Never stores passwords, tokens, or API keys; falls back to L1-only if SQLite fails to open.
 */
export class MediaLibraryIndex {
  private static instance: MediaLibraryIndex | undefined = undefined;

  private store: relationalStore.RdbStore | undefined = undefined;
  private initialized: boolean = false;
  private initPromise: Promise<void> | undefined = undefined;
  private cacheDir: string = '';
  private legacyCleaned: boolean = false;

  private readonly posterLayouts: LruMap<string, PosterLayoutSnapshot> =
    new LruMap<string, PosterLayoutSnapshot>(MAX_POSTER_LAYOUTS_L1);
  private readonly dirEntries: LruMap<string, CachedDirRecord> =
    new LruMap<string, CachedDirRecord>(MAX_DIR_ENTRIES_L1);
  private readonly descendantTrees: LruMap<string, DescendantDirsResult> =
    new LruMap<string, DescendantDirsResult>(MAX_DESCENDANT_TREES_L1);
  private readonly resolvedRoots: LruMap<string, string> =
    new LruMap<string, string>(MAX_RESOLVED_ROOTS_L1);
  private readonly mediaServerLists: LruMap<string, CachedMediaServerList> =
    new LruMap<string, CachedMediaServerList>(MAX_MEDIA_SERVER_LISTS_L1);
  private readonly mediaServerViewStates: LruMap<string, MediaServerViewState> =
    new LruMap<string, MediaServerViewState>(MAX_MEDIA_SERVER_VIEW_STATES_L1);

  private readonly layoutSaveTimers: Map<string, number> = new Map<string, number>();
  private readonly pendingLayoutSaves: Map<string, PosterLayoutSnapshot> = new Map<string, PosterLayoutSnapshot>();

  private constructor() {}

  static shared(): MediaLibraryIndex {
    if (MediaLibraryIndex.instance === undefined) {
      MediaLibraryIndex.instance = new MediaLibraryIndex();
    }
    return MediaLibraryIndex.instance;
  }

  async init(context: common.Context, cacheDir: string): Promise<void> {
    if (cacheDir.length > 0) {
      this.cacheDir = cacheDir;
    }
    if (this.initialized) {
      return;
    }
    if (this.initPromise !== undefined) {
      await this.initPromise;
      return;
    }
    this.initPromise = this.openStore(context, cacheDir);
    try {
      await this.initPromise;
    } finally {
      this.initPromise = undefined;
    }
  }

  private async openStore(context: common.Context, cacheDir: string): Promise<void> {
    try {
      const config: relationalStore.StoreConfig = {
        name: LIBRARY_DB_NAME,
        securityLevel: relationalStore.SecurityLevel.S1
      };
      const store: relationalStore.RdbStore = await relationalStore.getRdbStore(context, config);
      for (const ddl of LIBRARY_DDL_STATEMENTS) {
        await store.executeSql(ddl);
      }
      const metaArgs: Array<relationalStore.ValueType> = ['schema_version', String(LIBRARY_SCHEMA_VERSION)];
      await store.executeSql('INSERT OR REPLACE INTO schema_meta (key, value) VALUES (?, ?)', metaArgs);
      this.store = store;
      this.initialized = true;
      void this.cleanupLegacyCacheDirs(cacheDir);
    } catch (_) {
      // Graceful fallback: continue operating on L1 memory LRU without throwing
      this.store = undefined;
      this.initialized = true;
    }
  }

  private async cleanupLegacyCacheDirs(cacheDir: string): Promise<void> {
    if (this.legacyCleaned || cacheDir.length === 0) {
      return;
    }
    this.legacyCleaned = true;
    const legacyDirs: Array<string> = [`${cacheDir}/poster-layouts`, `${cacheDir}/scan`];
    for (const dir of legacyDirs) {
      try {
        if (await fs.access(dir)) {
          await fs.rmdir(dir);
        }
      } catch (_) {
        // best effort cleanup
      }
    }
  }

  private resolvedRootKey(kind: 'local' | 'server', rootId: string): string {
    return `${kind}|${rootId}`;
  }

  private descendantKey(kind: 'local' | 'server', rootId: string, ancestorPath: string): string {
    const norm: string = normalizeDirPath(kind, ancestorPath);
    return `${kind}|${rootId}|${norm}`;
  }

  // ---- Synchronous L1 Peeks (0ms UI-thread reads) ----

  peekPosterLayout(kind: 'local' | 'server', rootId: string, path: string): PosterLayoutSnapshot | undefined {
    const hash: string = posterLayoutScopeHash(kind, rootId, path);
    const pending: PosterLayoutSnapshot | undefined = this.pendingLayoutSaves.get(hash);
    if (pending !== undefined) {
      return pending;
    }
    return this.posterLayouts.get(hash);
  }

  peekResolvedRootPath(kind: 'local' | 'server', rootId: string): string | undefined {
    return this.resolvedRoots.get(this.resolvedRootKey(kind, rootId));
  }

  peekDirectory(kind: 'local' | 'server', rootId: string, dirPath: string): CachedDirRecord | undefined {
    const hash: string = dirScopeHash(kind, rootId, dirPath);
    return this.dirEntries.get(hash);
  }

  peekDescendantDirectories(
    kind: 'local' | 'server',
    rootId: string,
    ancestorPath: string
  ): DescendantDirsResult | undefined {
    return this.descendantTrees.get(this.descendantKey(kind, rootId, ancestorPath));
  }

  peekMediaServerList(cacheKey: string): CachedMediaServerList | undefined {
    return this.mediaServerLists.get(cacheKey);
  }

  getMediaServerViewState(serverId: string): MediaServerViewState | undefined {
    return this.mediaServerViewStates.get(serverId);
  }

  saveMediaServerViewState(serverId: string, state: MediaServerViewState): void {
    this.mediaServerViewStates.set(serverId, state);
  }

  clearMediaServerViewState(serverId: string): void {
    this.mediaServerViewStates.delete(serverId);
  }

  // ---- Async L2 SQLite Reads & Writes ----

  async loadPosterLayout(
    kind: 'local' | 'server',
    rootId: string,
    path: string,
    cacheDir?: string
  ): Promise<PosterLayoutSnapshot | undefined> {
    const hash: string = posterLayoutScopeHash(kind, rootId, path);
    const effectiveCacheDir: string = cacheDir !== undefined && cacheDir.length > 0 ? cacheDir : this.cacheDir;
    let snapshot: PosterLayoutSnapshot | undefined = this.pendingLayoutSaves.get(hash) ?? this.posterLayouts.get(hash);

    if (snapshot === undefined && this.store !== undefined) {
      const bindArgs: Array<relationalStore.ValueType> = [hash];
      let resultSet: relationalStore.ResultSet | undefined = undefined;
      let corrupt: boolean = false;
      try {
        resultSet = await this.store.querySql(
          'SELECT source_kind, root_id, dir_path, groups_json, posters_json, titles_json, updated_at FROM poster_layouts WHERE scope_hash = ? LIMIT 1',
          bindArgs
        );
        if (resultSet.goToFirstRow()) {
          const rowKind: string = resultSet.getString(0);
          const rowRootId: string = resultSet.getString(1);
          const rowDirPath: string = resultSet.getString(2);
          const groupsJson: string = resultSet.getString(3);
          const postersJson: string = resultSet.getString(4);
          const titlesJson: string = resultSet.getString(5);
          const updatedAt: number = resultSet.getLong(6);
          snapshot = this.decodeLayoutRow(rowKind, rowRootId, rowDirPath, groupsJson, postersJson, titlesJson, updatedAt);
          if (snapshot === undefined) {
            corrupt = true;
          }
        }
      } catch (_) {
        snapshot = undefined;
      } finally {
        if (resultSet !== undefined) {
          resultSet.close();
        }
      }
      if (corrupt) {
        await this.deleteRowByKey('poster_layouts', 'scope_hash', hash);
        return undefined;
      }
    }

    if (snapshot === undefined) {
      return undefined;
    }

    const validated: PosterLayoutSnapshot = await this.validatePosterFiles(snapshot, effectiveCacheDir);
    this.posterLayouts.set(hash, validated);
    return validated;
  }

  async savePosterLayout(snapshot: PosterLayoutSnapshot, childrenReady: boolean = true): Promise<void> {
    const hash: string = posterLayoutScopeHash(snapshot.kind, snapshot.rootId, snapshot.path);
    const nextHasRecognized: boolean = hasRecognizedPosterGroups(snapshot.groups);
    let existingHasRecognized: boolean = false;
    const existingL1: PosterLayoutSnapshot | undefined =
      this.pendingLayoutSaves.get(hash) ?? this.posterLayouts.get(hash);
    if (existingL1 !== undefined) {
      existingHasRecognized = hasRecognizedPosterGroups(existingL1.groups);
    } else if (!childrenReady && !nextHasRecognized && this.store !== undefined) {
      existingHasRecognized = await this.queryLayoutHasRecognized(hash);
    }

    if (isDegradedLayoutOverwrite(existingHasRecognized, nextHasRecognized, childrenReady)) {
      return;
    }

    this.posterLayouts.set(hash, snapshot);
    this.pendingLayoutSaves.set(hash, snapshot);

    const existingTimer: number | undefined = this.layoutSaveTimers.get(hash);
    if (existingTimer !== undefined) {
      clearTimeout(existingTimer);
    }
    const timer: number = setTimeout((): void => {
      this.layoutSaveTimers.delete(hash);
      const latest: PosterLayoutSnapshot | undefined = this.pendingLayoutSaves.get(hash);
      this.pendingLayoutSaves.delete(hash);
      if (latest !== undefined) {
        void this.writePosterLayoutRow(hash, latest);
      }
    }, POSTER_LAYOUT_SAVE_DEBOUNCE_MS);
    this.layoutSaveTimers.set(hash, timer);
  }

  async loadResolvedRootPath(kind: 'local' | 'server', rootId: string): Promise<string | undefined> {
    const key: string = this.resolvedRootKey(kind, rootId);
    const cached: string | undefined = this.resolvedRoots.get(key);
    if (cached !== undefined) {
      return cached;
    }
    if (this.store === undefined) {
      return undefined;
    }
    const bindArgs: Array<relationalStore.ValueType> = [kind, rootId];
    let resultSet: relationalStore.ResultSet | undefined = undefined;
    try {
      resultSet = await this.store.querySql(
        'SELECT resolved_root_path FROM library_roots WHERE source_kind = ? AND root_id = ? LIMIT 1',
        bindArgs
      );
      if (resultSet.goToFirstRow()) {
        const resolved: string = resultSet.getString(0);
        if (resolved.length > 0) {
          this.resolvedRoots.set(key, resolved);
          return resolved;
        }
      }
    } catch (_) {
      return undefined;
    } finally {
      if (resultSet !== undefined) {
        resultSet.close();
      }
    }
    return undefined;
  }

  async saveResolvedRootPath(kind: 'local' | 'server', rootId: string, resolvedPath: string): Promise<void> {
    const normalized: string = normalizeDirPath(kind, resolvedPath);
    this.resolvedRoots.set(this.resolvedRootKey(kind, rootId), normalized);
    if (this.store === undefined) {
      return;
    }
    const bindArgs: Array<relationalStore.ValueType> = [kind, rootId, normalized, Date.now(), '{}'];
    try {
      await this.store.executeSql(
        'INSERT OR REPLACE INTO library_roots (source_kind, root_id, resolved_root_path, last_synced_at, extra_json) VALUES (?, ?, ?, ?, ?)',
        bindArgs
      );
    } catch (_) {
      // best effort persistence
    }
  }

  async loadDirectory(kind: 'local' | 'server', rootId: string, dirPath: string): Promise<CachedDirRecord | undefined> {
    const normPath: string = normalizeDirPath(kind, dirPath);
    const hash: string = dirScopeHash(kind, rootId, normPath);
    const cached: CachedDirRecord | undefined = this.dirEntries.get(hash);
    if (cached !== undefined) {
      return cached;
    }
    if (this.store === undefined) {
      return undefined;
    }
    const bindArgs: Array<relationalStore.ValueType> = [hash];
    let resultSet: relationalStore.ResultSet | undefined = undefined;
    let corrupt: boolean = false;
    let record: CachedDirRecord | undefined = undefined;
    try {
      resultSet = await this.store.querySql(
        'SELECT source_kind, root_id, dir_path, parent_path, folders_json, videos_json, fingerprint, updated_at FROM dir_entries WHERE scope_hash = ? LIMIT 1',
        bindArgs
      );
      if (resultSet.goToFirstRow()) {
        const rowDirPath: string = resultSet.getString(2);
        const rowParentPath: string = resultSet.getString(3);
        const foldersJson: string = resultSet.getString(4);
        const videosJson: string = resultSet.getString(5);
        const fingerprint: string = resultSet.getString(6);
        const updatedAt: number = resultSet.getLong(7);
        const decoded: FolderView | undefined = decodeFolderViewEntries(foldersJson, videosJson);
        if (decoded !== undefined) {
          record = {
            scopeHash: hash,
            sourceKind: kind,
            rootId,
            dirPath: rowDirPath,
            parentPath: rowParentPath,
            view: decoded,
            fingerprint,
            updatedAt
          };
        } else {
          corrupt = true;
        }
      }
    } catch (_) {
      record = undefined;
    } finally {
      if (resultSet !== undefined) {
        resultSet.close();
      }
    }
    if (corrupt) {
      await this.deleteRowByKey('dir_entries', 'scope_hash', hash);
      return undefined;
    }
    if (record !== undefined) {
      this.dirEntries.set(hash, record);
    }
    return record;
  }

  async saveDirectory(kind: 'local' | 'server', rootId: string, dirPath: string, view: FolderView): Promise<void> {
    const normPath: string = normalizeDirPath(kind, dirPath);
    const parentPath: string = parentDirPath(kind, normPath);
    const hash: string = dirScopeHash(kind, rootId, normPath);
    const encoded: EncodedFolderViewEntries = encodeFolderViewEntries(view);
    const fingerprint: string = folderViewFingerprint(view);
    const updatedAt: number = Date.now();
    const record: CachedDirRecord = {
      scopeHash: hash,
      sourceKind: kind,
      rootId,
      dirPath: normPath,
      parentPath,
      view,
      fingerprint,
      updatedAt
    };
    this.dirEntries.set(hash, record);
    if (this.store === undefined) {
      return;
    }
    const bindArgs: Array<relationalStore.ValueType> = [
      hash,
      kind,
      rootId,
      normPath,
      parentPath,
      encoded.foldersJson,
      encoded.videosJson,
      fingerprint,
      updatedAt
    ];
    try {
      await this.store.executeSql(
        'INSERT OR REPLACE INTO dir_entries (scope_hash, source_kind, root_id, dir_path, parent_path, folders_json, videos_json, fingerprint, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
        bindArgs
      );
    } catch (_) {
      // best effort persistence
    }
  }

  async loadDescendantDirectories(
    kind: 'local' | 'server',
    rootId: string,
    ancestorPath: string,
    maxDepth: number = MAX_POSTER_SCAN_DEPTH
  ): Promise<DescendantDirsResult | undefined> {
    const normAncestor: string = normalizeDirPath(kind, ancestorPath);
    const treeKey: string = this.descendantKey(kind, rootId, normAncestor);
    const cached: DescendantDirsResult | undefined = this.descendantTrees.get(treeKey);
    if (cached !== undefined) {
      return cached;
    }
    if (this.store === undefined) {
      return undefined;
    }
    const isRootAncestor: boolean = normAncestor === '/' || normAncestor === '';
    const sql: string = isRootAncestor
      ? 'SELECT scope_hash, dir_path, folders_json, videos_json, updated_at FROM dir_entries WHERE source_kind = ? AND root_id = ?'
      : "SELECT scope_hash, dir_path, folders_json, videos_json, updated_at FROM dir_entries WHERE source_kind = ? AND root_id = ? AND (dir_path = ? OR dir_path LIKE ? ESCAPE '\\')";
    const bindArgs: Array<relationalStore.ValueType> = isRootAncestor
      ? [kind, rootId]
      : [kind, rootId, normAncestor, `${escapeSqlLike(normAncestor)}/%`];
    let resultSet: relationalStore.ResultSet | undefined = undefined;
    const children: Map<string, FolderView> = new Map<string, FolderView>();
    const corruptHashes: Array<string> = [];
    let minUpdatedAt: number = 0;
    try {
      resultSet = await this.store.querySql(sql, bindArgs);
      while (resultSet.goToNextRow()) {
        const rowHash: string = resultSet.getString(0);
        const rowDirPath: string = resultSet.getString(1);
        const depth: number = relativeDirDepth(normAncestor, rowDirPath);
        if (depth < 1 || depth > maxDepth) {
          continue;
        }
        const foldersJson: string = resultSet.getString(2);
        const videosJson: string = resultSet.getString(3);
        const rowUpdatedAt: number = resultSet.getLong(4);
        const decoded: FolderView | undefined = decodeFolderViewEntries(foldersJson, videosJson);
        if (decoded === undefined) {
          corruptHashes.push(rowHash);
          continue;
        }
        children.set(rowDirPath, decoded);
        if (minUpdatedAt === 0 || rowUpdatedAt < minUpdatedAt) {
          minUpdatedAt = rowUpdatedAt;
        }
      }
    } catch (_) {
      return undefined;
    } finally {
      if (resultSet !== undefined) {
        resultSet.close();
      }
    }
    for (const badHash of corruptHashes) {
      await this.deleteRowByKey('dir_entries', 'scope_hash', badHash);
    }
    if (children.size === 0) {
      return undefined;
    }
    const result: DescendantDirsResult = { children, updatedAt: minUpdatedAt };
    this.descendantTrees.set(treeKey, result);
    return result;
  }

  async saveDescendantDirectories(
    kind: 'local' | 'server',
    rootId: string,
    ancestorPath: string,
    children: ReadonlyMap<string, FolderView>
  ): Promise<void> {
    const normAncestor: string = normalizeDirPath(kind, ancestorPath);
    const treeKey: string = this.descendantKey(kind, rootId, normAncestor);
    const now: number = Date.now();
    const copy: Map<string, FolderView> = new Map<string, FolderView>();
    const rows: Array<PendingDirRow> = [];

    children.forEach((view: FolderView, rawPath: string): void => {
      const normPath: string = normalizeDirPath(kind, rawPath);
      const parentPath: string = parentDirPath(kind, normPath);
      const scopeHash: string = dirScopeHash(kind, rootId, normPath);
      const encoded: EncodedFolderViewEntries = encodeFolderViewEntries(view);
      const fingerprint: string = folderViewFingerprint(view);
      copy.set(normPath, view);
      this.dirEntries.set(scopeHash, {
        scopeHash,
        sourceKind: kind,
        rootId,
        dirPath: normPath,
        parentPath,
        view,
        fingerprint,
        updatedAt: now
      });
      rows.push({
        scopeHash,
        dirPath: normPath,
        parentPath,
        foldersJson: encoded.foldersJson,
        videosJson: encoded.videosJson,
        fingerprint
      });
    });

    this.descendantTrees.set(treeKey, { children: copy, updatedAt: now });
    if (this.store === undefined || rows.length === 0) {
      return;
    }
    const BATCH_SIZE: number = 50;
    const ROW_PLACEHOLDERS: string = '(?, ?, ?, ?, ?, ?, ?, ?, ?)';
    this.store.beginTransaction();
    try {
      for (let i: number = 0; i < rows.length; i += BATCH_SIZE) {
        const chunk: Array<PendingDirRow> = rows.slice(i, i + BATCH_SIZE);
        const bindArgs: Array<relationalStore.ValueType> = [];
        const placeholders: Array<string> = [];
        for (const row of chunk) {
          placeholders.push(ROW_PLACEHOLDERS);
          bindArgs.push(
            row.scopeHash,
            kind,
            rootId,
            row.dirPath,
            row.parentPath,
            row.foldersJson,
            row.videosJson,
            row.fingerprint,
            now
          );
        }
        await this.store.executeSql(
          `INSERT OR REPLACE INTO dir_entries (scope_hash, source_kind, root_id, dir_path, parent_path, folders_json, videos_json, fingerprint, updated_at) VALUES ${placeholders.join(', ')}`,
          bindArgs
        );
      }
      this.store.commit();
    } catch (_) {
      try {
        this.store.rollBack();
      } catch (_) {
        // best effort rollback
      }
    }
  }

  async loadMediaServerList(cacheKey: string): Promise<CachedMediaServerList | undefined> {
    const cached: CachedMediaServerList | undefined = this.mediaServerLists.get(cacheKey);
    if (cached !== undefined) {
      return cached;
    }
    if (this.store === undefined) {
      return undefined;
    }
    const bindArgs: Array<relationalStore.ValueType> = [cacheKey];
    let resultSet: relationalStore.ResultSet | undefined = undefined;
    let entry: CachedMediaServerList | undefined = undefined;
    try {
      resultSet = await this.store.querySql(
        'SELECT cache_key, server_id, kind, parent_id, sort_key, query_key, items_json, total_count, updated_at FROM media_server_lists WHERE cache_key = ? LIMIT 1',
        bindArgs
      );
      if (resultSet.goToFirstRow()) {
        entry = {
          cacheKey: resultSet.getString(0),
          serverId: resultSet.getString(1),
          kind: resultSet.getString(2),
          parentId: resultSet.getString(3),
          sortKey: resultSet.getString(4),
          queryKey: resultSet.getString(5),
          itemsJson: resultSet.getString(6),
          totalCount: resultSet.getLong(7),
          updatedAt: resultSet.getLong(8)
        };
      }
    } catch (_) {
      entry = undefined;
    } finally {
      if (resultSet !== undefined) {
        resultSet.close();
      }
    }
    if (entry !== undefined) {
      this.mediaServerLists.set(cacheKey, entry);
    }
    return entry;
  }

  async saveMediaServerList(entry: CachedMediaServerList): Promise<void> {
    this.mediaServerLists.set(entry.cacheKey, entry);
    if (this.store === undefined) {
      return;
    }
    const bindArgs: Array<relationalStore.ValueType> = [
      entry.cacheKey,
      entry.serverId,
      entry.kind,
      entry.parentId,
      entry.sortKey,
      entry.queryKey,
      entry.itemsJson,
      entry.totalCount,
      entry.updatedAt
    ];
    try {
      await this.store.executeSql(
        'INSERT OR REPLACE INTO media_server_lists (cache_key, server_id, kind, parent_id, sort_key, query_key, items_json, total_count, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
        bindArgs
      );
    } catch (_) {
      // best effort persistence
    }
  }

  async clearRoot(rootId: string): Promise<void> {
    const cancelHashes: Array<string> = [];
    this.pendingLayoutSaves.forEach((snap: PosterLayoutSnapshot, hash: string): void => {
      if (snap.rootId === rootId) {
        cancelHashes.push(hash);
      }
    });
    for (const hash of cancelHashes) {
      const timer: number | undefined = this.layoutSaveTimers.get(hash);
      if (timer !== undefined) {
        clearTimeout(timer);
      }
      this.layoutSaveTimers.delete(hash);
      this.pendingLayoutSaves.delete(hash);
    }

    this.posterLayouts.deleteWhere((snap: PosterLayoutSnapshot): boolean => snap.rootId === rootId);
    this.dirEntries.deleteWhere((rec: CachedDirRecord): boolean => rec.rootId === rootId);
    const rootSegment: string = `|${rootId}|`;
    const rootSuffix: string = `|${rootId}`;
    this.descendantTrees.deleteWhere((_val: DescendantDirsResult, key: string): boolean => key.includes(rootSegment));
    this.resolvedRoots.deleteWhere((_val: string, key: string): boolean => key.endsWith(rootSuffix));
    this.mediaServerLists.deleteWhere((entry: CachedMediaServerList): boolean => entry.serverId === rootId);
    this.mediaServerViewStates.delete(rootId);

    if (this.store === undefined) {
      return;
    }
    const bindArgs: Array<relationalStore.ValueType> = [rootId];
    try {
      await this.store.executeSql('DELETE FROM library_roots WHERE root_id = ?', bindArgs);
      await this.store.executeSql('DELETE FROM dir_entries WHERE root_id = ?', bindArgs);
      await this.store.executeSql('DELETE FROM poster_layouts WHERE root_id = ?', bindArgs);
      await this.store.executeSql('DELETE FROM media_server_lists WHERE server_id = ?', bindArgs);
    } catch (_) {
      // best effort cleanup
    }
  }

  async clearPosterLayouts(): Promise<void> {
    this.layoutSaveTimers.forEach((timer: number): void => {
      clearTimeout(timer);
    });
    this.layoutSaveTimers.clear();
    this.pendingLayoutSaves.clear();
    this.posterLayouts.clear();
    this.mediaServerLists.clear();
    this.mediaServerViewStates.clear();

    if (this.store === undefined) {
      return;
    }
    try {
      await this.store.executeSql('DELETE FROM poster_layouts');
      await this.store.executeSql('DELETE FROM media_server_lists');
    } catch (_) {
      // best effort cleanup
    }
  }

  /** Read-only summary of all cached poster layouts for local aggregate matching. */
  async listAllPosterLayoutSummaries(): Promise<Array<IndexedPosterLayoutSummary>> {
    if (this.store === undefined) {
      return [];
    }
    const out: Array<IndexedPosterLayoutSummary> = [];
    let resultSet: relationalStore.ResultSet | undefined = undefined;
    try {
      resultSet = await this.store.querySql(
        'SELECT source_kind, root_id, dir_path, groups_json, titles_json FROM poster_layouts',
        []
      );
      while (resultSet.goToNextRow()) {
        const rawKind: string = resultSet.getString(0);
        if (rawKind !== 'local' && rawKind !== 'server') {
          continue;
        }
        out.push({
          sourceKind: rawKind,
          rootId: resultSet.getString(1),
          dirPath: resultSet.getString(2),
          groupsJson: resultSet.getString(3),
          titlesJson: resultSet.getString(4)
        });
      }
    } catch (_) {
      return out;
    } finally {
      if (resultSet !== undefined) {
        resultSet.close();
      }
    }
    return out;
  }

  /** Read-only summary of all cached directory video lists for aggregate keyword matching. */
  async listAllDirEntrySummaries(): Promise<Array<IndexedDirEntrySummary>> {
    if (this.store === undefined) {
      return [];
    }
    const out: Array<IndexedDirEntrySummary> = [];
    let resultSet: relationalStore.ResultSet | undefined = undefined;
    try {
      resultSet = await this.store.querySql(
        'SELECT source_kind, root_id, dir_path, videos_json FROM dir_entries',
        []
      );
      while (resultSet.goToNextRow()) {
        const rawKind: string = resultSet.getString(0);
        if (rawKind !== 'local' && rawKind !== 'server') {
          continue;
        }
        out.push({
          sourceKind: rawKind,
          rootId: resultSet.getString(1),
          dirPath: resultSet.getString(2),
          videosJson: resultSet.getString(3)
        });
      }
    } catch (_) {
      return out;
    } finally {
      if (resultSet !== undefined) {
        resultSet.close();
      }
    }
    return out;
  }

  /** Read-only summary of cached Jellyfin/Emby item lists for zero-network badge matching. */
  async listAllMediaServerListSummaries(): Promise<Array<IndexedMediaServerListSummary>> {
    if (this.store === undefined) {
      return [];
    }
    const out: Array<IndexedMediaServerListSummary> = [];
    let resultSet: relationalStore.ResultSet | undefined = undefined;
    try {
      resultSet = await this.store.querySql(
        "SELECT server_id, kind, items_json FROM media_server_lists WHERE kind = 'items'",
        []
      );
      while (resultSet.goToNextRow()) {
        out.push({
          serverId: resultSet.getString(0),
          kind: resultSet.getString(1),
          itemsJson: resultSet.getString(2)
        });
      }
    } catch (_) {
      return out;
    } finally {
      if (resultSet !== undefined) {
        resultSet.close();
      }
    }
    return out;
  }

  // ---- Internal Helpers ----

  private decodeLayoutRow(
    rowKind: string,
    rowRootId: string,
    rowDirPath: string,
    groupsJson: string,
    postersJson: string,
    titlesJson: string,
    updatedAt: number
  ): PosterLayoutSnapshot | undefined {
    try {
      const rawObj: Record<string, Object> = {
        'version': POSTER_LAYOUT_CACHE_VERSION,
        'scopeKey': `${rowRootId}|${rowDirPath}`,
        'kind': rowKind,
        'rootId': rowRootId,
        'path': rowDirPath,
        'updatedAt': updatedAt,
        'groups': JSON.parse(groupsJson) as Object,
        'posters': JSON.parse(postersJson) as Object,
        'titles': JSON.parse(titlesJson) as Object
      };
      return decodePosterLayoutSnapshotObject(rawObj);
    } catch (_) {
      return undefined;
    }
  }

  private async validatePosterFiles(
    snapshot: PosterLayoutSnapshot,
    effectiveCacheDir: string
  ): Promise<PosterLayoutSnapshot> {
    const posterKeys: Array<string> = Object.keys(snapshot.posters);
    if (posterKeys.length === 0) {
      return snapshot;
    }
    const validPosters: Record<string, string> = {};
    const defaultPostersDir: string = effectiveCacheDir.length > 0 ? `${effectiveCacheDir}/posters` : '';
    let defaultFileSet: Set<string> | undefined = undefined;
    const otherDirSets: Map<string, Set<string>> = new Map<string, Set<string>>();

    for (const key of posterKeys) {
      const imagePath: string = snapshot.posters[key];
      if (imagePath.length === 0) {
        continue;
      }
      const slash: number = imagePath.lastIndexOf('/');
      if (slash <= 0) {
        continue;
      }
      const parentDir: string = imagePath.slice(0, slash);
      const fileName: string = imagePath.slice(slash + 1);
      if (defaultPostersDir.length > 0 && parentDir === defaultPostersDir) {
        if (defaultFileSet === undefined) {
          defaultFileSet = await PosterCache.of(defaultPostersDir).getCachedFileSet();
        }
        if (defaultFileSet.has(fileName)) {
          validPosters[key] = imagePath;
        }
      } else {
        let dirSet: Set<string> | undefined = otherDirSets.get(parentDir);
        if (dirSet === undefined) {
          dirSet = await PosterCache.of(parentDir).getCachedFileSet();
          otherDirSets.set(parentDir, dirSet);
        }
        if (dirSet.has(fileName)) {
          validPosters[key] = imagePath;
        }
      }
    }

    return {
      version: snapshot.version,
      scopeKey: snapshot.scopeKey,
      kind: snapshot.kind,
      rootId: snapshot.rootId,
      path: snapshot.path,
      updatedAt: snapshot.updatedAt,
      groups: snapshot.groups,
      posters: validPosters,
      titles: snapshot.titles
    };
  }

  private async queryLayoutHasRecognized(scopeHash: string): Promise<boolean> {
    if (this.store === undefined) {
      return false;
    }
    const bindArgs: Array<relationalStore.ValueType> = [scopeHash];
    let resultSet: relationalStore.ResultSet | undefined = undefined;
    try {
      resultSet = await this.store.querySql(
        'SELECT has_recognized_posters FROM poster_layouts WHERE scope_hash = ? LIMIT 1',
        bindArgs
      );
      if (resultSet.goToFirstRow()) {
        return resultSet.getLong(0) === 1;
      }
    } catch (_) {
      return false;
    } finally {
      if (resultSet !== undefined) {
        resultSet.close();
      }
    }
    return false;
  }

  private async writePosterLayoutRow(hash: string, snapshot: PosterLayoutSnapshot): Promise<void> {
    if (this.store === undefined) {
      return;
    }
    const hasRecognized: number = hasRecognizedPosterGroups(snapshot.groups) ? 1 : 0;
    const bindArgs: Array<relationalStore.ValueType> = [
      hash,
      snapshot.kind,
      snapshot.rootId,
      snapshot.path,
      JSON.stringify(snapshot.groups),
      JSON.stringify(snapshot.posters),
      JSON.stringify(snapshot.titles),
      'tmdb',
      snapshot.groups.length,
      hasRecognized,
      snapshot.updatedAt
    ];
    try {
      await this.store.executeSql(
        'INSERT OR REPLACE INTO poster_layouts (scope_hash, source_kind, root_id, dir_path, groups_json, posters_json, titles_json, provider, item_count, has_recognized_posters, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
        bindArgs
      );
    } catch (_) {
      // best effort persistence
    }
  }

  private async deleteRowByKey(table: string, keyColumn: string, keyValue: string): Promise<void> {
    if (this.store === undefined) {
      return;
    }
    const bindArgs: Array<relationalStore.ValueType> = [keyValue];
    try {
      await this.store.executeSql(`DELETE FROM ${table} WHERE ${keyColumn} = ?`, bindArgs);
    } catch (_) {
      // best effort cleanup
    }
  }
}
