import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { PosterMatch, StoredMatch, decodeMatches, decodeMisses, encodeMatches, encodeMisses } from '../media/TmdbModel';

// Own file, apart from AppPreferences, so matches never bloat the settings. Hash keys only; no names or paths.
const FILE_NAME: string = 'xplayer-posters';
const MATCHES_KEY: string = 'matches';
const MISSES_KEY: string = 'misses';
const FLUSH_DEBOUNCE_MS: number = 400;

let writeTail: Promise<void> = Promise.resolve();
let matchesCache: Map<string, StoredMatch> | undefined = undefined;
let missesCache: Map<string, number> | undefined = undefined;
let matchesDirty: boolean = false;
let missesDirty: boolean = false;
let flushTimer: number | undefined = undefined;

export class PosterMatchStore {
  private readonly context: common.UIAbilityContext;

  constructor(context: common.UIAbilityContext) {
    this.context = context;
  }

  private async ensureMatches(): Promise<Map<string, StoredMatch>> {
    if (matchesCache !== undefined) return matchesCache;
    try {
      await writeTail;
      if (matchesCache !== undefined) return matchesCache;
      const store: preferences.Preferences = await preferences.getPreferences(this.context, FILE_NAME);
      matchesCache = decodeMatches(await store.get(MATCHES_KEY, '') as string);
    } catch (_) {
      matchesCache = new Map<string, StoredMatch>();
    }
    return matchesCache;
  }

  private async ensureMisses(): Promise<Map<string, number>> {
    if (missesCache !== undefined) return missesCache;
    try {
      await writeTail;
      if (missesCache !== undefined) return missesCache;
      const store: preferences.Preferences = await preferences.getPreferences(this.context, FILE_NAME);
      missesCache = decodeMisses(await store.get(MISSES_KEY, '') as string, Date.now());
    } catch (_) {
      missesCache = new Map<string, number>();
    }
    return missesCache;
  }

  async load(): Promise<Map<string, StoredMatch>> {
    return new Map<string, StoredMatch>(await this.ensureMatches());
  }

  /** Searches that found nothing in the last 24 hours (key -> time); expired rows are not returned. */
  async loadMisses(): Promise<Map<string, number>> {
    const raw: Map<string, number> = await this.ensureMisses();
    const now: number = Date.now();
    const out: Map<string, number> = new Map<string, number>();
    raw.forEach((at: number, key: string): void => {
      if (now - at < 24 * 60 * 60 * 1000) out.set(key, at);
    });
    return out;
  }

  /** Read-modify-write; the newest entry goes last so the oldest are trimmed first. */
  async set(key: string, value: StoredMatch): Promise<void> {
    const current: Map<string, StoredMatch> = await this.ensureMatches();
    current.delete(key);
    current.set(key, value);
    matchesDirty = true;
    this.scheduleFlush();
  }

  async markAmbiguitySeen(key: string, selected: PosterMatch): Promise<void> {
    const current: Map<string, StoredMatch> = await this.ensureMatches();
    const value: StoredMatch | undefined = current.get(key);
    if (value !== undefined && value !== 'none' && value.id === selected.id && value.kind === selected.kind &&
      value.ambiguous === true) {
      current.set(key, {
        id: value.id, kind: value.kind, posterPath: value.posterPath,
        titleChecked: value.titleChecked, titles: value.titles, year: value.year, ambiguous: true, ambiguitySeen: true
      });
      matchesDirty = true;
      this.scheduleFlush();
    }
  }

  async setMiss(key: string): Promise<void> {
    const current: Map<string, number> = await this.ensureMisses();
    current.delete(key);
    current.set(key, Date.now());
    missesDirty = true;
    this.scheduleFlush();
  }

  async clearMiss(key: string): Promise<void> {
    const current: Map<string, number> = await this.ensureMisses();
    if (current.delete(key)) {
      missesDirty = true;
      this.scheduleFlush();
    }
  }

  async clear(): Promise<void> {
    if (flushTimer !== undefined) {
      clearTimeout(flushTimer);
      flushTimer = undefined;
    }
    matchesCache = new Map<string, StoredMatch>();
    missesCache = new Map<string, number>();
    matchesDirty = true;
    missesDirty = true;
    await this.flushNow();
  }

  private scheduleFlush(): void {
    if (flushTimer !== undefined) clearTimeout(flushTimer);
    flushTimer = setTimeout((): void => {
      flushTimer = undefined;
      void this.flushNow();
    }, FLUSH_DEBOUNCE_MS);
  }

  private flushNow(): Promise<void> {
    const saveMatches: boolean = matchesDirty && matchesCache !== undefined;
    const saveMisses: boolean = missesDirty && missesCache !== undefined;
    if (!saveMatches && !saveMisses) return writeTail;
    const matchesPayload: string | undefined = saveMatches ? encodeMatches(matchesCache!) : undefined;
    const missesPayload: string | undefined = saveMisses ? encodeMisses(missesCache!) : undefined;
    if (saveMatches) matchesDirty = false;
    if (saveMisses) missesDirty = false;
    const operation: Promise<void> = writeTail.then(async (): Promise<void> => {
      try {
        const store: preferences.Preferences = await preferences.getPreferences(this.context, FILE_NAME);
        if (matchesPayload !== undefined) await store.put(MATCHES_KEY, matchesPayload);
        if (missesPayload !== undefined) await store.put(MISSES_KEY, missesPayload);
        await store.flush();
      } catch (_) {
        // best effort: a lost record only costs a new lookup
      }
    });
    writeTail = operation;
    return operation;
  }
}
