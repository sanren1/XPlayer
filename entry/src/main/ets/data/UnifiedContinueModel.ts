import { isUnfinishedProgress } from './ContinueWatchingModel.ts';
import { worthRemembering } from './HomePageModel.ts';
import type { PlaybackHistoryRecord } from './PlaybackHistoryModel.ts';
import type { NetworkProgressRecord } from './NetworkProgressModel.ts';
import type { ServerProtocol } from './ServerModel.ts';
import type { VodSourceKind } from '../media/VodModel.ts';

export type ContinueSourceKind = 'local' | ServerProtocol | 'bt' | 'vod';

export interface NetworkProgressEntry extends NetworkProgressRecord {
  readonly sourceKind: ServerProtocol;
  readonly serverId: string;
  readonly title: string;
  readonly remotePath?: string;
}

export interface BtProgressEntry {
  readonly infoHash: string;
  readonly fileIndex: number;
  readonly title: string;
  readonly positionMs: number;
  readonly durationMs: number;
  readonly updatedAtMs: number;
  readonly trackers?: ReadonlyArray<string>;
}

export interface VodProgressRecord {
  readonly workKey: string;
  readonly sourceId: string;
  readonly sourceName: string;
  readonly sourceKind: VodSourceKind;
  readonly title: string;
  readonly episodeLabel: string;
  readonly seasonNumber?: number;
  readonly episodeNumber?: number;
  readonly imdbId?: string;
  readonly mediaCategory: 'anime' | 'tv' | 'movie' | 'other';
  readonly thumbPath?: string;
  readonly posterUrl?: string;
  readonly tmdbPosterPath?: string;
  readonly positionMs: number;
  readonly durationMs: number;
  readonly updatedAtMs: number;
}

export interface MediaServerContinueEntry {
  readonly sourceKind: 'jellyfin' | 'emby';
  readonly serverId: string;
  readonly itemId: string;
  readonly title: string;
  readonly subtitle?: string;
  readonly thumbPath?: string;
  readonly positionMs: number;
  readonly durationMs: number;
  readonly updatedAtMs: number;
  readonly completed: boolean;
}

export interface UnifiedContinueItem {
  readonly id: string;
  readonly sourceKind: ContinueSourceKind;
  readonly title: string;
  readonly positionMs: number;
  readonly durationMs: number;
  readonly progress: number;
  readonly updatedAtMs: number;
  readonly localUri?: string;
  readonly serverId?: string;
  readonly networkKey?: string;
  readonly networkPath?: string;
  readonly btInfoHash?: string;
  readonly btFileIndex?: number;
  readonly btTrackers?: ReadonlyArray<string>;
  readonly mediaServerItemId?: string;
  readonly mediaServerSubtitle?: string;
  readonly thumbPath?: string;
  readonly vodWorkKey?: string;
  readonly vodRawTitle?: string;
  readonly vodSourceId?: string;
  readonly vodSourceName?: string;
  readonly vodSourceKind?: VodSourceKind;
  readonly vodEpisodeLabel?: string;
  readonly vodSeasonNumber?: number;
  readonly vodEpisodeNumber?: number;
  readonly vodImdbId?: string;
  readonly vodMediaCategory?: 'anime' | 'tv' | 'movie' | 'other';
  readonly vodPosterUrl?: string;
  readonly vodTmdbPosterPath?: string;
}

interface Candidate {
  readonly item: UnifiedContinueItem;
  readonly completed: boolean;
}

export function btContinueMagnet(infoHash: string, trackers?: ReadonlyArray<string>): string | undefined {
  let base: string | undefined;
  if (/^[0-9a-f]{40}$/.test(infoHash)) base = `magnet:?xt=urn:btih:${infoHash}`;
  else if (/^[0-9a-f]{64}$/.test(infoHash)) base = `magnet:?xt=urn:btmh:1220${infoHash}`;
  if (base === undefined) return undefined;
  if (trackers === undefined || trackers.length === 0) return base;
  const seen: Set<string> = new Set<string>();
  const parts: Array<string> = [base];
  for (const raw of trackers) {
    if (seen.size >= 20) break;
    if (typeof raw !== 'string') continue;
    const value: string = raw.trim();
    if (!/^(?:https?|udp):\/\/[^\s\u0000-\u001f\u007f]+$/.test(value) || seen.has(value)) continue;
    seen.add(value);
    parts.push(`&tr=${encodeURIComponent(value)}`);
  }
  return parts.join('');
}

function fraction(positionMs: number, durationMs: number): number {
  return durationMs > 0 ? positionMs / durationMs : 0;
}

export function mergeContinueWatching(local: ReadonlyArray<PlaybackHistoryRecord>, network: ReadonlyArray<NetworkProgressEntry>,
  bt: ReadonlyArray<BtProgressEntry>, limit?: number, mediaServer?: ReadonlyArray<MediaServerContinueEntry>,
  vod?: ReadonlyArray<VodProgressRecord>): Array<UnifiedContinueItem> {
  const latest: Map<string, Candidate> = new Map<string, Candidate>();
  const add = (item: UnifiedContinueItem, completed: boolean): void => {
    const key: string = `${item.sourceKind === 'local' ? 'local:' : ''}${item.id}`;
    const previous: Candidate | undefined = latest.get(key);
    if (Number.isFinite(item.updatedAtMs) && item.updatedAtMs >= 0 && (previous === undefined ||
      item.updatedAtMs > previous.item.updatedAtMs || (item.updatedAtMs === previous.item.updatedAtMs &&
        (completed || (!previous.completed && item.positionMs > previous.item.positionMs))))) latest.set(key, { item, completed });
  };
  for (const row of local) {
    const durationMs: number = row.durationMs ?? 0;
    add({ id: row.mediaId, sourceKind: 'local', title: row.title, positionMs: row.positionMs, durationMs,
      progress: fraction(row.positionMs, durationMs), updatedAtMs: row.lastPlayedAtMs, localUri: row.uri }, row.completed);
  }
  for (const row of network) {
    if (!/^[0-9a-f]{64}$/.test(row.key) || !/^[A-Za-z0-9_-]+$/.test(row.serverId) ||
      (row.sourceKind !== 'smb' && row.sourceKind !== 'webdav' && row.sourceKind !== 'ftp')) continue;
    add({ id: `network:${row.key}`, sourceKind: row.sourceKind, title: row.title, positionMs: row.positionMs,
      durationMs: row.durationMs, progress: fraction(row.positionMs, row.durationMs), updatedAtMs: row.updatedAt,
      serverId: row.serverId, networkKey: row.key }, row.completed);
  }
  for (const row of bt) {
    if (btContinueMagnet(row.infoHash) === undefined || !Number.isInteger(row.fileIndex) || row.fileIndex < 0) continue;
    const entry: UnifiedContinueItem = row.trackers !== undefined && row.trackers.length > 0
      ? { id: `bt:${row.infoHash}:${row.fileIndex}`, sourceKind: 'bt', title: row.title, positionMs: row.positionMs,
        durationMs: row.durationMs, progress: fraction(row.positionMs, row.durationMs), updatedAtMs: row.updatedAtMs,
        btInfoHash: row.infoHash, btFileIndex: row.fileIndex, btTrackers: row.trackers }
      : { id: `bt:${row.infoHash}:${row.fileIndex}`, sourceKind: 'bt', title: row.title, positionMs: row.positionMs,
        durationMs: row.durationMs, progress: fraction(row.positionMs, row.durationMs), updatedAtMs: row.updatedAtMs,
        btInfoHash: row.infoHash, btFileIndex: row.fileIndex };
    add(entry, false);
  }
  if (mediaServer !== undefined) {
    for (const row of mediaServer) {
      const itemId: string = row.itemId.trim();
      if ((row.sourceKind !== 'jellyfin' && row.sourceKind !== 'emby') ||
        !/^[A-Za-z0-9_-]+$/.test(row.serverId) || itemId.length === 0) continue;
      add({ id: `mediaserver:${row.serverId}:${itemId}`, sourceKind: row.sourceKind, title: row.title,
        positionMs: row.positionMs, durationMs: row.durationMs, progress: fraction(row.positionMs, row.durationMs),
        updatedAtMs: row.updatedAtMs, serverId: row.serverId, mediaServerItemId: itemId,
        mediaServerSubtitle: row.subtitle, thumbPath: row.thumbPath }, row.completed);
    }
  }
  if (vod !== undefined) {
    for (const row of vod) {
      const workKey: string = row.workKey.trim();
      const episodeLabel: string = row.episodeLabel.trim();
      if (workKey.length === 0 || (row.sourceKind !== 'stremio-http' && row.sourceKind !== 'web-selector' && row.sourceKind !== 'maccms')) continue;
      const displayTitle: string = episodeLabel.length > 0 && !row.title.includes(episodeLabel)
        ? `${row.title} · ${episodeLabel}`
        : row.title;
      add({
        id: `vod:${workKey}:s${row.seasonNumber ?? 0}:${episodeLabel}`,
        sourceKind: 'vod',
        title: displayTitle,
        positionMs: row.positionMs,
        durationMs: row.durationMs,
        progress: fraction(row.positionMs, row.durationMs),
        updatedAtMs: row.updatedAtMs,
        vodWorkKey: workKey,
        vodRawTitle: row.title,
        vodSourceId: row.sourceId,
        vodSourceName: row.sourceName,
        vodSourceKind: row.sourceKind,
        vodEpisodeLabel: episodeLabel,
        vodSeasonNumber: row.seasonNumber,
        vodEpisodeNumber: row.episodeNumber,
        vodImdbId: row.imdbId,
        vodMediaCategory: row.mediaCategory,
        thumbPath: row.thumbPath,
        vodPosterUrl: row.posterUrl,
        vodTmdbPosterPath: row.tmdbPosterPath
      }, false);
    }
  }
  const active: Array<UnifiedContinueItem> = Array.from(latest.values()).filter((candidate: Candidate): boolean =>
    worthRemembering(candidate.item.positionMs, false) &&
    isUnfinishedProgress(candidate.item.positionMs, candidate.item.durationMs, candidate.completed))
    .map((candidate: Candidate): UnifiedContinueItem => candidate.item);
  active.sort((a: UnifiedContinueItem, b: UnifiedContinueItem): number => b.updatedAtMs - a.updatedAtMs || a.id.localeCompare(b.id));
  return limit === undefined ? active : active.slice(0, Math.max(0, limit));
}
