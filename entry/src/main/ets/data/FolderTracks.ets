import { common } from '@kit.AbilityKit';
import { PreferencesStore } from './Preferences';
import { AppPreferences, withPreferences } from './PreferencesModel';
import { TrackChoice, rememberChoice } from './FolderTrackModel';

/** Read-modify-write on freshly loaded preferences; skipped unless the stored settings loaded cleanly. */
export async function saveFolderChoice(ctx: common.UIAbilityContext, key: string, kind: 'audio' | 'subtitle',
  choice: TrackChoice | null): Promise<AppPreferences | undefined> {
  const store: PreferencesStore = new PreferencesStore(ctx);
  return store.update((current: AppPreferences): AppPreferences => withPreferences(current,
    { folderTracks: rememberChoice(current.folderTracks, key, kind, choice) }));
}
