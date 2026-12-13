/** Pure codec for the persistent sub-folder scan cache. Keys are hashes; values hold names and paths only. Never logged. */

import { cacheKey } from './MediaInfoModel.ts';
import type { FolderEntry, FolderView, VideoEntry } from '../media/FolderBrowseModel.ts';

export const SCAN_CACHE_TTL_MS: number = 10 * 60 * 1000;

/** Hash of the scanned directory; the server id and path never appear in the file name. */
export function scanCacheKey(serverId: string, dirPath: string): string {
  return cacheKey(`scan|${serverId}|${dirPath}`, 0, 0);
}

/** `{t, c: [[folderPath, [[name, path]], [[name, path, size|-1]]]]}`; no subtitle paths, no progress. */
export function encodeScan(views: ReadonlyMap<string, FolderView>, now: number): string {
  const rows: Array<Array<Object>> = [];
  views.forEach((v: FolderView, path: string): void => {
    rows.push([path,
      v.folders.map((f: FolderEntry): Array<string> => [f.name, f.path]),
      v.videos.map((x: VideoEntry): Array<string | number> => [x.name, x.relativePath, x.size ?? -1])]);
  });
  return JSON.stringify({ t: now, c: rows });
}

function strings(row: Object, width: number): boolean {
  return Array.isArray(row) && row.length === width && typeof row[0] === 'string' && typeof row[1] === 'string';
}

/** Undefined when the text is malformed, from the future, or at least ten minutes old. */
export function decodeScan(raw: string, now: number): Map<string, FolderView> | undefined {
  try {
    const parsed: Record<string, Object> = JSON.parse(raw) as Record<string, Object>;
    const saved: Object = parsed['t'];
    const rows: Object = parsed['c'];
    if (typeof saved !== 'number' || saved > now || now - saved >= SCAN_CACHE_TTL_MS || !Array.isArray(rows)) return undefined;
    const views: Map<string, FolderView> = new Map<string, FolderView>();
    for (const row of rows as Array<Array<Object>>) {
      if (!Array.isArray(row) || row.length !== 3 || typeof row[0] !== 'string' || !Array.isArray(row[1]) || !Array.isArray(row[2])) return undefined;
      const folders: Array<FolderEntry> = [];
      for (const f of row[1] as Array<Object>) {
        if (!strings(f, 2)) return undefined;
        const pair: Array<string> = f as Array<string>;
        folders.push({ name: pair[0], path: pair[1], videoCount: -1 });
      }
      const videos: Array<VideoEntry> = [];
      for (const x of row[2] as Array<Object>) {
        if (!strings(x, 3) || typeof (x as Array<Object>)[2] !== 'number') return undefined;
        const triple: Array<string | number> = x as Array<string | number>;
        const size: number = triple[2] as number;
        videos.push(size >= 0 ? { name: triple[0] as string, relativePath: triple[1] as string, size } :
          { name: triple[0] as string, relativePath: triple[1] as string });
      }
      views.set(row[0] as string, { folders, videos, exists: true });
    }
    return views;
  } catch (_) {
    return undefined;
  }
}
