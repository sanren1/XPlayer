import { isUnfinishedProgress } from './ContinueWatchingModel.ts';
import { worthRemembering } from './HomePageModel.ts';
import type { PlaybackHistoryRecord } from './PlaybackHistoryModel.ts';
import type { NetworkProgressRecord } from './NetworkProgressModel.ts';
import type { ServerProtocol } from './ServerModel.ts';

export type ContinueSourceKind = 'local' | ServerProtocol | 'bt';

export interface NetworkProgressEntry extends NetworkProgressRecord {
  readonly sourceKind: ServerProtocol;
  readonly serverId: string;
  readonly title: string;
}

export interface BtProgressEntry {
  readonly infoHash: string;
  readonly fileIndex: number;
  readonly title: string;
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
  readonly btInfoHash?: string;
  readonly btFileIndex?: number;
  readonly mediaServerItemId?: string;
  readonly mediaServerSubtitle?: string;
  readonly thumbPath?: string;
}

interface Candidate {
  readonly item: UnifiedContinueItem;
  readonly completed: boolean;
}

export function btContinueMagnet(infoHash: string): string | undefined {
  if (/^[0-9a-f]{40}$/.test(infoHash)) return `magnet:?xt=urn:btih:${infoHash}`;
  if (/^[0-9a-f]{64}$/.test(infoHash)) return `magnet:?xt=urn:btmh:1220${infoHash}`;
  return undefined;
}

function fraction(positionMs: number, durationMs: number): number {
  return durationMs > 0 ? positionMs / durationMs : 0;
}

export function mergeContinueWatching(local: ReadonlyArray<PlaybackHistoryRecord>, network: ReadonlyArray<NetworkProgressEntry>,
  bt: ReadonlyArray<BtProgressEntry>, limit?: number, mediaServer?: ReadonlyArray<MediaServerContinueEntry>): Array<UnifiedContinueItem> {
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
    add({ id: `bt:${row.infoHash}:${row.fileIndex}`, sourceKind: 'bt', title: row.title, positionMs: row.positionMs,
      durationMs: row.durationMs, progress: fraction(row.positionMs, row.durationMs), updatedAtMs: row.updatedAtMs,
      btInfoHash: row.infoHash, btFileIndex: row.fileIndex }, false);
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
  const active: Array<UnifiedContinueItem> = Array.from(latest.values()).filter((candidate: Candidate): boolean =>
    worthRemembering(candidate.item.positionMs, false) &&
    isUnfinishedProgress(candidate.item.positionMs, candidate.item.durationMs, candidate.completed))
    .map((candidate: Candidate): UnifiedContinueItem => candidate.item);
  active.sort((a: UnifiedContinueItem, b: UnifiedContinueItem): number => b.updatedAtMs - a.updatedAtMs || a.id.localeCompare(b.id));
  return limit === undefined ? active : active.slice(0, Math.max(0, limit));
}
