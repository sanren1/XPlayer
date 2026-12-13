import { SPECIAL_EPISODE_TAG } from '../../media/TmdbModel.ts';
import { cleanDisplayTitle } from '../../media/PosterAggregateModel.ts';
import { formatEpisodeCode } from '../../media/TmdbDetailModel.ts';
import { extractEpisodeKey, seasonFromFolderName } from '../../media/LocalSubtitleDiscovery.ts';
import type { EpisodeKey } from '../../media/LocalSubtitleDiscovery.ts';

interface BtEpisodeOrder {
  readonly season?: number;
  readonly episode: number;
}

function episodeOrder(path: string): BtEpisodeOrder {
  const parts: Array<string> = path.split(/[\\/]/);
  const name: string = parts.pop() ?? '';
  const key: EpisodeKey | undefined = extractEpisodeKey(name);
  let season: number | undefined = key?.season;
  while (season === undefined && parts.length > 0) {
    season = seasonFromFolderName(parts.pop() ?? '');
  }
  const bare: RegExpExecArray | null = /^(\d{1,3})(?:v\d+)?\.[^./]+$/i.exec(name);
  return { season, episode: key?.episode ?? (bare === null ? Number.MAX_VALUE : Number(bare[1])) };
}

export function compareBtFilePaths(a: string, b: string): number {
  const left: BtEpisodeOrder = episodeOrder(a);
  const right: BtEpisodeOrder = episodeOrder(b);
  return (left.season ?? 1) - (right.season ?? 1) || left.episode - right.episode || a.localeCompare(b, 'zh-CN', { numeric: true });
}

export function btExtra(path: string): boolean {
  const parts = path.split(/[\\/]/);
  const name = parts.pop() ?? '';
  return SPECIAL_EPISODE_TAG.test(name) || /(?:^|[\s._\[-])(?:sp|special|ova|oad)\d*(?![a-z0-9])|特典/i.test(name) ||
    parts.some((part: string): boolean => /^(?:extras?|specials?|ova|sp|特典|特别篇|ncop|nced)$/i.test(part)) ||
    episodeOrder(path).season === 0;
}

export function btPlaybackTitle(path: string): string {
  const name = path.split(/[\\/]/).pop() ?? path;
  if (btExtra(path)) return name;
  const order = episodeOrder(path);
  if (order.episode === Number.MAX_VALUE) return name;
  const code = order.season === undefined ? 'E' + String(order.episode).padStart(2, '0') : formatEpisodeCode(order.season, order.episode);
  const work = cleanDisplayTitle(name, false, true, '');
  return work ? work + ' · ' + code : code;
}
