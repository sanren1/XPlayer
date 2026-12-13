/**
 * Session-neutral progress facts. Deliberately excludes MediaItem, URI, title,
 * file name, file path and file descriptors so callers cannot persist them.
 */
export interface ContinueWatchingEntry {
  readonly mediaId: string;
  readonly positionMs: number;
  readonly durationMs?: number;
  readonly lastPlayedAtMs: number;
}

export function isUnfinishedProgress(positionMs: number, durationMs: number, completed: boolean): boolean {
  return !completed && Number.isFinite(positionMs) && positionMs >= 0 && Number.isFinite(durationMs) &&
    durationMs >= 0 && (durationMs === 0 || positionMs < durationMs * 0.95);
}

function isValid(entry: ContinueWatchingEntry): boolean {
  return entry.mediaId.length > 0 && Number.isFinite(entry.positionMs) && entry.positionMs >= 0 &&
    Number.isFinite(entry.lastPlayedAtMs) && entry.lastPlayedAtMs >= 0 &&
    (entry.durationMs === undefined || (Number.isFinite(entry.durationMs) && entry.durationMs >= 0));
}

/** Keep the newest fact for each opaque id, then order newest-first. */
export function deduplicateAndSortContinueWatching(
  entries: ReadonlyArray<ContinueWatchingEntry>
): ContinueWatchingEntry[] {
  const newestById: Map<string, ContinueWatchingEntry> = new Map<string, ContinueWatchingEntry>();
  for (const entry of entries) {
    if (!isValid(entry)) continue;
    const current: ContinueWatchingEntry | undefined = newestById.get(entry.mediaId);
    if (current === undefined || entry.lastPlayedAtMs > current.lastPlayedAtMs ||
      (entry.lastPlayedAtMs === current.lastPlayedAtMs && entry.positionMs > current.positionMs)) {
      newestById.set(entry.mediaId, {
        mediaId: entry.mediaId,
        positionMs: entry.positionMs,
        durationMs: entry.durationMs,
        lastPlayedAtMs: entry.lastPlayedAtMs
      });
    }
  }
  return Array.from(newestById.values()).sort((left: ContinueWatchingEntry, right: ContinueWatchingEntry): number => {
    if (left.lastPlayedAtMs !== right.lastPlayedAtMs) return right.lastPlayedAtMs - left.lastPlayedAtMs;
    return left.mediaId.localeCompare(right.mediaId);
  });
}

/** Replace an existing entry for the same media id and return a fresh sorted list. */
export function updateContinueWatching(
  entries: ReadonlyArray<ContinueWatchingEntry>,
  update: ContinueWatchingEntry
): ContinueWatchingEntry[] {
  if (!isValid(update)) return deduplicateAndSortContinueWatching(entries);
  const remaining: ContinueWatchingEntry[] = entries.filter((entry: ContinueWatchingEntry): boolean =>
    entry.mediaId !== update.mediaId);
  remaining.push(update);
  return deduplicateAndSortContinueWatching(remaining);
}
