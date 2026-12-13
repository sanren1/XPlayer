/** Per-folder intro/outro lengths. Keyed by the folderKey() hash shared with FolderTrackModel; no paths stored. */

export interface IntroOutro {
  /** Playback position (ms) where the intro ends. */
  readonly introEndMs?: number;
  /** Length (ms) of the outro counted back from the end. */
  readonly outroMs?: number;
}

export interface IntroOutroEntry extends IntroOutro {
  readonly key: string;
}

export const INTRO_OUTRO_LIMIT: number = 100;
const EMPTY: IntroOutro = {};

export function introOutroOf(entries: ReadonlyArray<IntroOutroEntry> | undefined, key: string): IntroOutroEntry {
  return entries?.find((e: IntroOutroEntry): boolean => e.key === key) ?? { key };
}

/** Where to jump when a non-resumed open starts inside the intro; undefined means leave playback alone. */
export function introSkipTarget(positionMs: number, resumed: boolean, cfg: IntroOutro | undefined): number | undefined {
  const end: number | undefined = (cfg ?? EMPTY).introEndMs;
  return !resumed && end !== undefined && end > 0 && positionMs >= 0 && positionMs < end ? end : undefined;
}

/** A queued notice is shown on the first playing event of the generation it was queued for. */
export function noticeDue(pendingGeneration: number | undefined, generation: number, playing: boolean): boolean {
  return playing && pendingGeneration === generation;
}

/** True once playback is inside the outro; never with an unknown or zero duration. */
export function outroReached(positionMs: number, durationMs: number | undefined, cfg: IntroOutro | undefined): boolean {
  const outro: number | undefined = (cfg ?? EMPTY).outroMs;
  return outro !== undefined && outro > 0 && durationMs !== undefined && Number.isFinite(durationMs) && durationMs > outro &&
    positionMs >= durationMs - outro;
}

export interface IntroOutroStep {
  readonly handled: number | undefined;
  readonly seekTo?: number;
  readonly outro: boolean;
}

/**
 * One playback-state tick. The intro is skipped at most once per opened item (generation): the first playing state
 * decides and later seeks back into the intro are left alone. The outro is reported while playing.
 */
export function introOutroStep(handled: number | undefined, generation: number, playing: boolean, positionMs: number,
  durationMs: number | undefined, resumed: boolean, cfg: IntroOutro | undefined): IntroOutroStep {
  if (!playing) return { handled, outro: false };
  const seekTo: number | undefined = handled === generation ? undefined : introSkipTarget(positionMs, resumed, cfg);
  return { handled: generation, seekTo, outro: seekTo === undefined && outroReached(positionMs, durationMs, cfg) };
}

/** Value for "set to current position"; undefined when it cannot be set (position 0, unknown duration, position past the end). */
export function introOutroValue(kind: 'intro' | 'outro', positionMs: number, durationMs: number | undefined): number | undefined {
  const value: number = kind === 'intro' ? positionMs : (durationMs ?? 0) - positionMs;
  return Number.isFinite(value) && value >= 1000 ? Math.round(value) : undefined;
}

/** value undefined clears that field; an entry with nothing left is dropped. */
export function updateIntroOutro(entries: ReadonlyArray<IntroOutroEntry> | undefined, key: string,
  kind: 'intro' | 'outro', value: number | undefined): Array<IntroOutroEntry> {
  const list: ReadonlyArray<IntroOutroEntry> = entries ?? [];
  const old: IntroOutroEntry = introOutroOf(list, key);
  const introEndMs: number | undefined = kind === 'intro' ? value : old.introEndMs;
  const outroMs: number | undefined = kind === 'outro' ? value : old.outroMs;
  const rest: Array<IntroOutroEntry> = list.filter((e: IntroOutroEntry): boolean => e.key !== key);
  if (introEndMs === undefined && outroMs === undefined) return rest;
  return rest.concat([{ key, introEndMs, outroMs }]).slice(-INTRO_OUTRO_LIMIT);
}

function validMs(v: Object | undefined): boolean {
  return v === undefined || (typeof v === 'number' && Number.isFinite(v) && v > 0 && v < 86400000);
}

/** Tolerant decode: malformed entries are dropped, the rest survive. */
export function decodeIntroOutros(raw: Object | undefined): Array<IntroOutroEntry> | undefined {
  if (!Array.isArray(raw)) return undefined;
  const out: Array<IntroOutroEntry> = [];
  for (const item of raw as Array<Object>) {
    if (item === null || typeof item !== 'object' || Array.isArray(item)) continue;
    const e: Record<string, Object> = item as Record<string, Object>;
    if (typeof e['key'] !== 'string' || (e['key'] as string).length === 0 || !validMs(e['introEndMs']) || !validMs(e['outroMs'])) continue;
    if (e['introEndMs'] === undefined && e['outroMs'] === undefined) continue;
    out.push({ key: e['key'] as string, introEndMs: e['introEndMs'] as number | undefined, outroMs: e['outroMs'] as number | undefined });
  }
  return out.slice(-INTRO_OUTRO_LIMIT);
}
