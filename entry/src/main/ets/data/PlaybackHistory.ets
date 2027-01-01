import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { removeContinueFrames } from '../media/MediaInfoProbe';
import {
  decodePlaybackHistoryRecords,
  decodePlaybackHistoryRecord,
  encodePlaybackHistoryRecords,
  encodePlaybackHistoryRecord,
  PlaybackHistoryListDecodeResult,
  PlaybackHistoryDecodeResult,
  PlaybackHistoryRecord,
  removePlaybackHistoryRecord,
  upsertPlaybackHistory
} from './PlaybackHistoryModel';

const PREFERENCES_NAME: string = 'xplayer-playback-history';
const HISTORY_KEY: string = 'latest';
const HISTORY_LIST_KEY: string = 'records';

export interface PlaybackHistoryLoadResult {
  readonly status: 'available' | 'error';
  readonly records?: ReadonlyArray<PlaybackHistoryRecord>;
  readonly errorCode?: string;
}

export interface PlaybackHistorySaveResult {
  readonly status: 'saved' | 'error';
  readonly errorCode?: string;
}

export const PLAYBACK_HISTORY_REVISION_KEY: string = 'playbackHistoryRevision';

export function currentPlaybackHistoryRevision(): number {
  return AppStorage.get<number>(PLAYBACK_HISTORY_REVISION_KEY) ?? 0;
}

export function notifyPlaybackHistoryChanged(): void {
  AppStorage.setOrCreate(PLAYBACK_HISTORY_REVISION_KEY, currentPlaybackHistoryRevision() + 1);
}

// ponytail: one module queue is enough for this small, bounded local store.
let writeTail: Promise<void> = Promise.resolve();

export class PlaybackHistoryStore {
  private readonly context: common.UIAbilityContext;

  constructor(context: common.UIAbilityContext) {
    this.context = context;
  }

  async load(): Promise<PlaybackHistoryLoadResult> {
    try {
      await writeTail;
      const store: preferences.Preferences = await preferences.getPreferences(this.context, PREFERENCES_NAME);
      const listRaw: preferences.ValueType = await store.get(HISTORY_LIST_KEY, '');
      const listDecoded: PlaybackHistoryListDecodeResult = decodePlaybackHistoryRecords(listRaw as string);
      if (listDecoded.status === 'valid' && listDecoded.records !== undefined) {
        return { status: 'available', records: listDecoded.records };
      }
      if (listDecoded.status === 'invalid') return { status: 'error', errorCode: listDecoded.errorCode };

      // Keep the old key intact. Persisting the migrated list first makes a later
      // empty history authoritative, so a deleted legacy item cannot reappear.
      const legacyRaw: preferences.ValueType = await store.get(HISTORY_KEY, '');
      const legacy: PlaybackHistoryDecodeResult = decodePlaybackHistoryRecord(legacyRaw as string);
      if (legacy.status === 'empty') return { status: 'available', records: [] };
      if (legacy.status !== 'valid' || legacy.record === undefined) {
        return { status: 'error', errorCode: legacy.errorCode ?? 'INVALID_RECORD' };
      }
      const migrated: string | undefined = encodePlaybackHistoryRecords([legacy.record]);
      if (migrated === undefined) return { status: 'error', errorCode: 'INVALID_RECORD' };
      await store.put(HISTORY_LIST_KEY, migrated);
      await store.flush();
      return { status: 'available', records: [legacy.record] };
    } catch (_) {
      return { status: 'error', errorCode: 'HISTORY_READ_FAILED' };
    }
  }

  save(record: PlaybackHistoryRecord): Promise<PlaybackHistorySaveResult> {
    if (encodePlaybackHistoryRecord(record) === undefined) {
      return Promise.resolve<PlaybackHistorySaveResult>({ status: 'error', errorCode: 'INVALID_RECORD' });
    }
    const operation: Promise<PlaybackHistorySaveResult> = writeTail.then(async (): Promise<PlaybackHistorySaveResult> => {
      try {
        const store: preferences.Preferences = await preferences.getPreferences(this.context, PREFERENCES_NAME);
        const current: PlaybackHistoryLoadResult = await this.loadWithoutWaiting(store);
        if (current.status !== 'available' || current.records === undefined) {
          return { status: 'error', errorCode: current.errorCode ?? 'HISTORY_READ_FAILED' };
        }
        const encoded: string | undefined = encodePlaybackHistoryRecords(upsertPlaybackHistory(current.records, record));
        if (encoded === undefined) return { status: 'error', errorCode: 'INVALID_RECORD' };
        await store.put(HISTORY_LIST_KEY, encoded);
        await store.flush();
        return { status: 'saved' };
      } catch (_) {
        return { status: 'error', errorCode: 'HISTORY_WRITE_FAILED' };
      }
    }, async (): Promise<PlaybackHistorySaveResult> => {
      return { status: 'error', errorCode: 'HISTORY_WRITE_FAILED' };
    });
    writeTail = operation.then((): void => {}, (): void => {});
    return operation;
  }

  remove(mediaId: string): Promise<PlaybackHistorySaveResult> {
    return this.updateLocation(mediaId);
  }

  relocate(mediaId: string, uri: string, title: string): Promise<PlaybackHistorySaveResult> {
    return this.updateLocation(mediaId, uri, title);
  }

  private updateLocation(mediaId: string, uri?: string, title?: string): Promise<PlaybackHistorySaveResult> {
    const operation: Promise<PlaybackHistorySaveResult> = writeTail.then(async (): Promise<PlaybackHistorySaveResult> => {
      try {
        const store: preferences.Preferences = await preferences.getPreferences(this.context, PREFERENCES_NAME);
        const current: PlaybackHistoryLoadResult = await this.loadWithoutWaiting(store);
        if (current.status !== 'available' || current.records === undefined) {
          return { status: 'error', errorCode: current.errorCode ?? 'HISTORY_READ_FAILED' };
        }
        let records: ReadonlyArray<PlaybackHistoryRecord>;
        if (uri === undefined) {
          records = removePlaybackHistoryRecord(current.records, mediaId);
        } else {
          const source = current.records.find((record: PlaybackHistoryRecord): boolean => record.mediaId === mediaId);
          if (source === undefined) return { status: 'saved' };
          const relocated: PlaybackHistoryRecord = {
            mediaId: uri, uri, title: title ?? source.title, positionMs: source.positionMs, durationMs: source.durationMs,
            completed: source.completed, lastPlayedAtMs: source.lastPlayedAtMs, preferences: source.preferences
          };
          records = removePlaybackHistoryRecord(current.records, uri)
            .map((record: PlaybackHistoryRecord): PlaybackHistoryRecord => record === source ? relocated : record);
        }
        const encoded: string | undefined = encodePlaybackHistoryRecords(records);
        if (encoded === undefined) return { status: 'error', errorCode: 'INVALID_RECORD' };
        await store.put(HISTORY_LIST_KEY, encoded);
        await store.flush();
        void removeContinueFrames(this.context.cacheDir, mediaId);
        return { status: 'saved' };
      } catch (_) {
        return { status: 'error', errorCode: 'HISTORY_WRITE_FAILED' };
      }
    }, async (): Promise<PlaybackHistorySaveResult> => ({ status: 'error', errorCode: 'HISTORY_WRITE_FAILED' }));
    writeTail = operation.then((): void => {}, (): void => {});
    return operation;
  }

  clear(): Promise<PlaybackHistorySaveResult> {
    const operation: Promise<PlaybackHistorySaveResult> = writeTail.then(async (): Promise<PlaybackHistorySaveResult> => {
      try {
        const store: preferences.Preferences = await preferences.getPreferences(this.context, PREFERENCES_NAME);
        const encoded: string | undefined = encodePlaybackHistoryRecords([]);
        if (encoded === undefined) return { status: 'error', errorCode: 'INVALID_RECORD' };
        await store.put(HISTORY_LIST_KEY, encoded);
        await store.flush();
        void removeContinueFrames(this.context.cacheDir);
        return { status: 'saved' };
      } catch (_) {
        return { status: 'error', errorCode: 'HISTORY_WRITE_FAILED' };
      }
    }, async (): Promise<PlaybackHistorySaveResult> => ({ status: 'error', errorCode: 'HISTORY_WRITE_FAILED' }));
    writeTail = operation.then((): void => {}, (): void => {});
    return operation;
  }

  private async loadWithoutWaiting(store: preferences.Preferences): Promise<PlaybackHistoryLoadResult> {
    const listRaw: preferences.ValueType = await store.get(HISTORY_LIST_KEY, '');
    const listDecoded: PlaybackHistoryListDecodeResult = decodePlaybackHistoryRecords(listRaw as string);
    if (listDecoded.status === 'valid' && listDecoded.records !== undefined) {
      return { status: 'available', records: listDecoded.records };
    }
    if (listDecoded.status === 'invalid') return { status: 'error', errorCode: listDecoded.errorCode };
    const legacyRaw: preferences.ValueType = await store.get(HISTORY_KEY, '');
    const legacy: PlaybackHistoryDecodeResult = decodePlaybackHistoryRecord(legacyRaw as string);
    if (legacy.status === 'empty') return { status: 'available', records: [] };
    if (legacy.status !== 'valid' || legacy.record === undefined) {
      return { status: 'error', errorCode: legacy.errorCode ?? 'INVALID_RECORD' };
    }
    return { status: 'available', records: [legacy.record] };
  }
}
