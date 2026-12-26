/**
 * Lightweight in-memory sidecar table mapping playback URIs (e.g. BT streamUrl)
 * to media metadata hints for online subtitle lookup. Never logged or persisted.
 */

export interface PlaybackSubtitleHint {
  readonly imdbId?: string;
  readonly tmdbId?: number;
  readonly season?: number;
  readonly episode?: number;
  readonly year?: number;
  readonly englishTitle?: string;
  readonly title?: string;
}

const MAX_HINTS: number = 64;
const hints: Map<string, PlaybackSubtitleHint> = new Map<string, PlaybackSubtitleHint>();

export function setPlaybackSubtitleHint(uri: string, hint: PlaybackSubtitleHint): void {
  const key: string = uri.trim();
  if (key.length === 0) return;
  if (hints.has(key)) {
    hints.delete(key);
  } else if (hints.size >= MAX_HINTS) {
    const oldestKey: string | undefined = hints.keys().next().value as string | undefined;
    if (oldestKey !== undefined) {
      hints.delete(oldestKey);
    }
  }
  hints.set(key, {
    imdbId: hint.imdbId,
    tmdbId: hint.tmdbId,
    season: hint.season,
    episode: hint.episode,
    year: hint.year,
    englishTitle: hint.englishTitle,
    title: hint.title
  });
}

export function getPlaybackSubtitleHint(uri: string): PlaybackSubtitleHint | undefined {
  const key: string = uri.trim();
  if (key.length === 0) return undefined;
  return hints.get(key);
}

export function clearPlaybackSubtitleHint(uri: string): void {
  const key: string = uri.trim();
  if (key.length === 0) return;
  hints.delete(key);
}
