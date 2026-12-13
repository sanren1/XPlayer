import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import {
  AppPreferences,
  decodePreferences,
  encodePreferences,
  PreferencesDecodeResult,
  withPreferences
} from './PreferencesModel';

const PREFERENCES_NAME: string = 'xplayer-settings';
const SETTINGS_KEY: string = 'settings';
const BACKUP_KEY: string = 'preferences_backup_v1';

export interface PreferencesLoadResult {
  readonly settings: AppPreferences;
  readonly status: 'default' | 'available' | 'error';
}

export interface PreferencesSaveResult {
  readonly status: 'saved' | 'error';
}

// ponytail: one module queue is enough for this two-field store; use keyed queues only if settings split.
let writeTail: Promise<void> = Promise.resolve();

export class PreferencesStore {
  private readonly context: common.UIAbilityContext;

  constructor(context: common.UIAbilityContext) {
    this.context = context;
  }

  async load(): Promise<PreferencesLoadResult> {
    try {
      await writeTail;
      const store: preferences.Preferences = await preferences.getPreferences(this.context, PREFERENCES_NAME);
      const decoded: PreferencesDecodeResult = await this.read(store);
      return { settings: decoded.settings, status: decoded.status === 'valid' ? 'available' : 'default' };
    } catch (_) {
      return { settings: decodePreferences('').settings, status: 'error' };
    }
  }

  /** Saves page settings. Folder preferences are owned by queued update() calls. */
  async save(settings: AppPreferences): Promise<PreferencesSaveResult> {
    const saved: AppPreferences | undefined = await this.update((current: AppPreferences): AppPreferences =>
      withPreferences(settings, {
        folderTracks: current.folderTracks ?? (settings.folderTracks === undefined ? undefined : []),
        introOutros: current.introOutros ?? (settings.introOutros === undefined ? undefined : [])
      }), false);
    return { status: saved === undefined ? 'error' : 'saved' };
  }

  /** Reads and flushes under the same queue so the change sees the previous writer's result. */
  update(change: (current: AppPreferences) => AppPreferences, requireAvailable: boolean = true): Promise<AppPreferences | undefined> {
    return this.queueUpdate((decoded: PreferencesDecodeResult): AppPreferences | undefined => {
      if (requireAvailable && decoded.status !== 'valid') return undefined;
      return change(decoded.settings);
    });
  }

  clearFolderMemory(): Promise<AppPreferences | undefined> {
    return this.queueUpdate((decoded: PreferencesDecodeResult): AppPreferences | undefined => {
      if (decoded.status === 'invalid') return undefined;
      const current: AppPreferences = decoded.settings;
      if ((current.folderTracks?.length ?? 0) === 0 && (current.introOutros?.length ?? 0) === 0) return current;
      return withPreferences(current, { folderTracks: [], introOutros: [] });
    }, true);
  }

  private queueUpdate(change: (decoded: PreferencesDecodeResult) => AppPreferences | undefined,
    skipUnchanged: boolean = false): Promise<AppPreferences | undefined> {
    const operation: Promise<AppPreferences | undefined> = writeTail.then(async (): Promise<AppPreferences | undefined> => {
      try {
        const store: preferences.Preferences = await preferences.getPreferences(this.context, PREFERENCES_NAME);
        const decoded: PreferencesDecodeResult = await this.read(store);
        const next: AppPreferences | undefined = change(decoded);
        if (next === undefined || (skipUnchanged && next === decoded.settings)) return next;
        const encoded: string | undefined = encodePreferences(next);
        if (encoded === undefined) return undefined;
        await store.put(SETTINGS_KEY, encoded);
        await store.flush();
        return next;
      } catch (_) {
        return undefined;
      }
    });
    writeTail = operation.then((): void => {}, (): void => {});
    return operation;
  }

  private async read(store: preferences.Preferences): Promise<PreferencesDecodeResult> {
    const raw: preferences.ValueType = await store.get(SETTINGS_KEY, '');
    const decoded: PreferencesDecodeResult = decodePreferences(raw as string);
    if (decoded.status === 'invalid') {
      // Keep the only copy of unreadable settings so a later save cannot destroy it (never logged).
      await store.put(BACKUP_KEY, raw as string);
      await store.flush();
    }
    return decoded;
  }
}
