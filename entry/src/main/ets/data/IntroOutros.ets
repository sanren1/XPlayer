import { common } from '@kit.AbilityKit';
import { PreferencesStore } from './Preferences';
import { AppPreferences, withPreferences } from './PreferencesModel';
import { introOutroValue, updateIntroOutro } from './IntroOutroModel';

/** Read-modify-write on freshly loaded preferences; skipped unless the stored settings loaded cleanly. */
export async function saveIntroOutro(ctx: common.UIAbilityContext | undefined, key: string | undefined, kind: 'intro' | 'outro',
  clear: boolean, positionMs: number, durationMs: number | undefined): Promise<AppPreferences | undefined> {
  const value: number | undefined = clear ? undefined : introOutroValue(kind, positionMs, durationMs);
  if (ctx === undefined || key === undefined || (!clear && value === undefined)) return undefined;
  const store: PreferencesStore = new PreferencesStore(ctx);
  return store.update((current: AppPreferences): AppPreferences => withPreferences(current,
    { introOutros: updateIntroOutro(current.introOutros, key, kind, value) }));
}
