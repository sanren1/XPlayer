import type { BtMergedResourceItem } from './BtRssModel';

export interface BtAnimeGroup {
  readonly key: string;
  readonly animeTitle: string;
  readonly items: Array<BtMergedResourceItem>;
  readonly latestPubDateMs: number;
}

function extractAnimeTitle(raw: string): string {
  const cleaned: string = raw
    .replace(/^(\s*[\[【(（][^\]】)）]+[\]】)）]\s*)+/, '')
    .replace(/\.(mkv|mp4|avi|ts|m2ts|webm)$/i, '')
    .replace(/[\[【(（][^\]】)）]*[\]】)）]/g, ' ')
    .replace(/(?:\s*[-–—]\s*|\s+)(?:EP?|第)?\s*\d{1,3}(?:v\d)?(?:\s*话|\s*集)?\b.*$/i, '')
    .replace(/\s+/g, ' ')
    .trim();
  return cleaned.length > 0 ? cleaned : raw.trim();
}

export function groupBtItemsByAnime(items: ReadonlyArray<BtMergedResourceItem>): Array<BtAnimeGroup> {
  const buckets: Map<string, Array<BtMergedResourceItem>> = new Map<string, Array<BtMergedResourceItem>>();
  const titles: Map<string, string> = new Map<string, string>();
  for (const item of items) {
    const display: string = extractAnimeTitle(item.title);
    const key: string = display.toLowerCase();
    const list: Array<BtMergedResourceItem> = buckets.get(key) ?? [];
    list.push(item);
    buckets.set(key, list);
    if (!titles.has(key)) titles.set(key, display);
  }
  const groups: Array<BtAnimeGroup> = [];
  buckets.forEach((groupItems: Array<BtMergedResourceItem>, key: string): void => {
    let latest: number = 0;
    for (const entry of groupItems) {
      if ((entry.pubDateMs ?? 0) > latest) latest = entry.pubDateMs ?? 0;
    }
    groups.push({ key, animeTitle: titles.get(key) ?? key, items: groupItems, latestPubDateMs: latest });
  });
  return groups.sort((a: BtAnimeGroup, b: BtAnimeGroup): number => b.latestPubDateMs - a.latestPubDateMs);
}
