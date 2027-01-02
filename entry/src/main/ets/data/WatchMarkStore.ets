import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import type { DiscoveryCategory, DiscoveryWorkItem } from '../media/AggregateDiscoveryModel';
import {
  WATCH_MARK_STORAGE_VERSION_KEY,
  WatchMarkRecord,
  WatchMarkStatus,
  filterWatchMarksByCategory,
  parseWatchMarkStoreJson,
  serializeWatchMarkStoreJson,
  watchMarkRecordToWorkItem,
  workItemToWatchMarkRecord
} from '../media/WatchMarkModel';

const STORE_FILE_NAME: string = 'xplayer-watchlist';
const RECORDS_KEY: string = 'records';

const recordsCache: Map<string, WatchMarkRecord> = new Map<string, WatchMarkRecord>();
let loaded: boolean = false;
let loadInFlight: Promise<number> | undefined = undefined;
let writeTail: Promise<void> = Promise.resolve();
let version: number = 0;

function syncVersion(): number {
  version += 1;
  AppStorage.setOrCreate(WATCH_MARK_STORAGE_VERSION_KEY, version);
  return version;
}

function persistSnapshot(context: common.Context): Promise<void> {
  const pending: Promise<void> = writeTail.then(async (): Promise<void> => {
    const payload: string = serializeWatchMarkStoreJson(Array.from(recordsCache.values()));
    try {
      const store: preferences.Preferences = await preferences.getPreferences(context, STORE_FILE_NAME);
      await store.put(RECORDS_KEY, payload);
      await store.flush();
    } catch (_) {
      // best effort persistence; in-memory state stays authoritative for current session
    }
  });
  writeTail = pending.catch((): void => {});
  return pending;
}

/** Loads persisted watch-mark records once into memory and publishes WATCH_MARK_STORAGE_VERSION_KEY. */
export function ensureWatchMarksLoaded(context: common.Context): Promise<number> {
  if (loaded) {
    return Promise.resolve(version);
  }
  if (loadInFlight !== undefined) {
    return loadInFlight;
  }
  const task: Promise<number> = (async (): Promise<number> => {
    try {
      await writeTail;
      const store: preferences.Preferences = await preferences.getPreferences(context, STORE_FILE_NAME);
      const raw: preferences.ValueType = await store.get(RECORDS_KEY, '[]');
      const parsed: Array<WatchMarkRecord> = typeof raw === 'string' ? parseWatchMarkStoreJson(raw) : [];
      recordsCache.clear();
      for (let i: number = 0; i < parsed.length; i++) {
        recordsCache.set(parsed[i].key, parsed[i]);
      }
    } catch (_) {
      recordsCache.clear();
    } finally {
      loaded = true;
      loadInFlight = undefined;
    }
    return syncVersion();
  })();
  loadInFlight = task;
  return task;
}

/** Synchronously reads the current watch-mark status for a work key from memory cache. */
export function peekWatchMark(key: string): WatchMarkStatus | undefined {
  const record: WatchMarkRecord | undefined = recordsCache.get(key);
  return record !== undefined ? record.status : undefined;
}

/** Synchronously reads the full watch-mark snapshot record for a work key from memory cache. */
export function peekWatchMarkRecord(key: string): WatchMarkRecord | undefined {
  return recordsCache.get(key);
}

/** Synchronously returns all cached watch-mark snapshot records. */
export function peekAllWatchMarkRecords(): Array<WatchMarkRecord> {
  return Array.from(recordsCache.values());
}

/** Synchronously returns the current watch-mark store revision number. */
export function peekWatchMarkVersion(): number {
  return version;
}

/** Synchronously returns all watch-marked works for a category and status, sorted newest first. */
export function peekWatchMarksByCategory(
  category: DiscoveryCategory,
  status: WatchMarkStatus
): Array<DiscoveryWorkItem> {
  const filtered: Array<WatchMarkRecord> = filterWatchMarksByCategory(
    Array.from(recordsCache.values()),
    category,
    status
  );
  return filtered.map((record: WatchMarkRecord): DiscoveryWorkItem => watchMarkRecordToWorkItem(record));
}

/** Saves or updates a work's watch-mark status and persists it serially. */
export async function setWatchMark(
  context: common.Context,
  work: DiscoveryWorkItem,
  status: WatchMarkStatus
): Promise<number> {
  await ensureWatchMarksLoaded(context);
  const record: WatchMarkRecord = workItemToWatchMarkRecord(work, status, Date.now());
  recordsCache.set(record.key, record);
  const nextVersion: number = syncVersion();
  await persistSnapshot(context);
  return nextVersion;
}

/** Removes a work's watch-mark record if present and persists the updated store serially. */
export async function clearWatchMark(context: common.Context, key: string): Promise<number> {
  await ensureWatchMarksLoaded(context);
  if (!recordsCache.delete(key)) {
    return version;
  }
  const nextVersion: number = syncVersion();
  await persistSnapshot(context);
  return nextVersion;
}

/** Toggles a work's watch mark: clears it if already equal to target, otherwise switches it to target. */
export async function toggleWatchMark(
  context: common.Context,
  work: DiscoveryWorkItem,
  target: WatchMarkStatus
): Promise<WatchMarkStatus | undefined> {
  await ensureWatchMarksLoaded(context);
  const current: WatchMarkStatus | undefined = peekWatchMark(work.key);
  if (current === target) {
    await clearWatchMark(context, work.key);
    return undefined;
  }
  await setWatchMark(context, work, target);
  return target;
}
