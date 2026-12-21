import type { NetworkProgressRecord } from '../data/NetworkProgressModel';
import { subtitleFolderNames } from './LocalSubtitleDiscovery.ts';

export interface FolderEntry {
  readonly name: string;
  readonly path: string;
  readonly folderCount?: number;
  readonly videoCount: number; // -1 = unknown (network listings)
}

export interface VideoEntry {
  readonly name: string;
  readonly relativePath: string;
  readonly size?: number; // network listings only
  readonly subtitlePaths?: ReadonlyArray<string>;
  readonly networkProgress?: NetworkProgressRecord;
}

export interface FolderView {
  readonly folders: ReadonlyArray<FolderEntry>;
  readonly videos: ReadonlyArray<VideoEntry>;
  readonly exists: boolean;
}

export function naturalCompare(a: string, b: string): number {
  return a.localeCompare(b, 'zh-Hans-CN', { numeric: true, sensitivity: 'base' });
}

function prefixOf(path: string): string {
  return path.endsWith('/') ? path : `${path}/`;
}

function normalized(path: string): string {
  return path === '/' ? '' : path.endsWith('/') ? path.slice(0, -1) : path;
}

export function directVideoCount(relativeVideoPaths: ReadonlyArray<string>, path: string): number {
  const prefix: string = `${normalized(path)}/`;
  let count: number = 0;
  for (const p of relativeVideoPaths) {
    if (p.startsWith(prefix) && p.indexOf('/', prefix.length) < 0) count += 1;
  }
  return count;
}

export function directFolderCount(relativeVideoPaths: ReadonlyArray<string>, path: string): number {
  const prefix: string = prefixOf(normalized(path));
  const folders: Set<string> = new Set<string>();
  for (const videoPath of relativeVideoPaths) {
    if (!videoPath.startsWith(prefix)) continue;
    const slash: number = videoPath.indexOf('/', prefix.length);
    if (slash > prefix.length) folders.add(videoPath.slice(prefix.length, slash));
  }
  return folders.size;
}

export function buildFolderView(relativeVideoPaths: ReadonlyArray<string>, path: string): FolderView {
  const base: string = normalized(path);
  const prefix: string = prefixOf(base);
  const folderNames: Array<string> = [];
  const videos: Array<VideoEntry> = [];
  let exists: boolean = base === '';
  for (const p of relativeVideoPaths) {
    if (!p.startsWith(prefix)) continue;
    exists = true;
    const rest: string = p.slice(prefix.length);
    const slash: number = rest.indexOf('/');
    if (slash < 0) {
      videos.push({ name: rest, relativePath: p });
    } else {
      const name: string = rest.slice(0, slash);
      if (name.length > 0 && folderNames.indexOf(name) < 0) folderNames.push(name);
    }
  }
  folderNames.sort(naturalCompare);
  const folders: Array<FolderEntry> = folderNames.map((name: string): FolderEntry => {
    const childPath: string = `${prefix}${name}`;
    return { name, path: childPath, videoCount: directVideoCount(relativeVideoPaths, childPath),
      folderCount: directFolderCount(relativeVideoPaths, childPath) };
  });
  videos.sort((a: VideoEntry, b: VideoEntry): number => naturalCompare(a.name, b.name));
  return { folders, videos, exists };
}

export const MAX_POSTER_SCAN_DEPTH: number = 3;
export const MAX_POSTER_SCAN_LISTS: number = 180;
export const MAX_POSTER_SCAN_ENTRIES: number = 500;
export const MAX_SCAN_LISTS_PER_SECOND: number = 16;

/** Spaces list requests evenly so a background scan never exceeds `perSecond`. */
export class ListRateGate {
  private nextFree: number = 0;
  private readonly interval: number;

  constructor(perSecond: number) {
    this.interval = 1000 / perSecond;
  }

  /** Milliseconds the caller must wait before issuing its request. */
  reserve(now: number): number {
    const start: number = Math.max(now, this.nextFree);
    this.nextFree = start + this.interval;
    return start - now;
  }

  async wait(): Promise<void> {
    const ms: number = this.reserve(Date.now());
    if (ms > 0) await new Promise<void>((resolve: () => void): void => { setTimeout(resolve, ms); });
  }
}

const SYSTEM_FOLDERS: ReadonlyArray<string> = ['@eadir', '#recycle', '#snapshot', '$recycle.bin', 'system volume information',
  'lost+found', '.@__thumb'];

/** Server folders that never hold user videos: dot, NAS/OS system folders and subtitle-only folders. */
export function isHiddenServerFolder(name: string): boolean {
  return name.startsWith('.') || SYSTEM_FOLDERS.includes(name.toLowerCase()) || subtitleFolderNames('', [name]).length > 0;
}

export function buildChildFolderViews(
  relativeVideoPaths: ReadonlyArray<string>,
  folders: ReadonlyArray<FolderEntry>
): Map<string, FolderView> {
  const result: Map<string, FolderView> = new Map<string, FolderView>();
  let frontier: ReadonlyArray<FolderEntry> = folders;
  let listed: number = 0;
  for (let depth: number = 1; depth <= MAX_POSTER_SCAN_DEPTH && frontier.length > 0; depth++) {
    const next: Array<FolderEntry> = [];
    for (const folder of frontier) {
      if (listed >= MAX_POSTER_SCAN_LISTS) return result; // shortcut: unscanned subtrees stay folder cards.
      listed++;
      const view: FolderView = buildFolderView(relativeVideoPaths, folder.path);
      if (view.folders.length + view.videos.length > MAX_POSTER_SCAN_ENTRIES) continue;
      result.set(folder.path, view);
      next.push(...view.folders);
    }
    frontier = next;
  }
  return result;
}

export const MAX_SERVER_AUTO_DESCEND_DEPTH: number = 3;

export function autoDescendTarget(view: FolderView, depth: number): string | undefined {
  if (!view.exists || depth >= MAX_SERVER_AUTO_DESCEND_DEPTH || view.videos.length > 0) return undefined;
  const folders: ReadonlyArray<FolderEntry> = view.folders.filter((f: FolderEntry): boolean => !isHiddenServerFolder(f.name));
  return folders.length === 1 ? folders[0].path : undefined;
}

export interface ServerDescendResult {
  readonly path: string;
  readonly view: FolderView;
}

export async function descendServerView(path: string, view: FolderView, enabled: boolean,
  list: (path: string) => Promise<FolderView>, isCurrent: () => boolean): Promise<ServerDescendResult> {
  for (let depth: number = 0; enabled && isCurrent(); depth++) {
    const target: string | undefined = autoDescendTarget(view, depth);
    if (target === undefined) break;
    try {
      const next: FolderView = await list(target);
      if (!next.exists || !isCurrent()) break;
      path = target;
      view = next;
    } catch (_) {
      break;
    }
  }
  return { path, view };
}

/** Name starts A-Z; recent and release year start newest first (descending). */
export function defaultAscending(field: 'name' | 'recent' | 'year'): boolean {
  return field === 'name';
}

export function sortVideos(
  videos: ReadonlyArray<VideoEntry>,
  field: 'name' | 'recent',
  ascending: boolean,
  lastPlayedAt: (relativePath: string) => number | undefined
): Array<VideoEntry> {
  const sign: number = ascending ? 1 : -1;
  const copy: Array<VideoEntry> = videos.slice();
  copy.sort((a: VideoEntry, b: VideoEntry): number => {
    if (field === 'recent') {
      const ta: number | undefined = lastPlayedAt(a.relativePath);
      const tb: number | undefined = lastPlayedAt(b.relativePath);
      if (ta !== undefined && tb === undefined) return -1; // unplayed always last
      if (ta === undefined && tb !== undefined) return 1;
      if (ta !== undefined && tb !== undefined && ta !== tb) return sign * (ta - tb);
    }
    return field === 'name' ? sign * naturalCompare(a.name, b.name) : naturalCompare(a.name, b.name);
  });
  return copy;
}
