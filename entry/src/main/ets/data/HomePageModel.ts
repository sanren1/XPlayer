import { parseAnitomy } from '../media/AnitomyParser.ts';
import type { SavedLocalFolder } from './LocalFolderModel.ts';
import type { SavedServer } from './ServerModel.ts';
import type { PlaybackHistoryRecord } from './PlaybackHistoryModel.ts';
import type { BrowseLocation } from './PreferencesModel.ts';
import { formatDuration, formatSize, resolveColorTag } from './MediaInfoModel.ts';
import type { MediaFacts } from './MediaInfoModel.ts';
import type { FolderEntry, FolderView, VideoEntry } from '../media/FolderBrowseModel.ts';

/** Pure helpers for HomePage, kept here so they are Node-testable and the page stays small. */

export function formatTime(ms: number): string {
  return formatDuration(ms);
}

/** Thumbnail duration badge: "04:34/12:22" with history (including completed), or "12:22" when unwatched. */
export function formatTileDuration(durationMs: number | undefined, positionMs: number | undefined,
  completed: boolean): string | undefined {
  if (durationMs === undefined || !Number.isFinite(durationMs) || durationMs <= 0) return undefined;
  const total: string = formatDuration(durationMs);
  if (completed) return `${total}/${total}`;
  if (positionMs !== undefined && Number.isFinite(positionMs) && positionMs > 0) {
    return `${formatDuration(Math.min(positionMs, durationMs))}/${total}`;
  }
  return total;
}

/** Special dynamic-range badge for thumbnail info row (probed metadata first, then bounded filename tokens). */
export function tileBadge(facts?: MediaFacts, fileName?: string): string {
  const tag: string = resolveColorTag(facts);
  if (tag !== '' && tag !== 'SDR') return tag;
  if (fileName === undefined || fileName.length === 0) return '';
  if (/(^|[^a-z0-9])(dolby[ ._-]?vision|dovi|dvhe|dvh1|dv)(?![a-z0-9])/i.test(fileName)) return 'Dolby Vision';
  if (/(^|[^a-z0-9])hdr[ ._-]?vivid(?![a-z0-9])/i.test(fileName)) return 'HDR Vivid';
  if (/(^|[^a-z0-9])hdr10\+/i.test(fileName)) return 'HDR10+';
  if (/(^|[^a-z0-9])hdr10(?![a-z0-9])/i.test(fileName)) return 'HDR10';
  if (/(^|[^a-z0-9])hlg(?![a-z0-9])/i.test(fileName)) return 'HLG';
  if (/(^|[^a-z0-9])hdr(?![a-z0-9])/i.test(fileName)) return 'HDR';
  return '';
}

/** Audio tag from the file name only (tile heuristic; the player never guesses from names). */
export function tileAudioBadge(fileName?: string): string {
  return fileName !== undefined && /(^|[^a-z0-9])atmos(?![a-z0-9])/i.test(fileName) ? 'Dolby Atmos' : '';
}

/** Concise tile info line without duplicate watch-progress text: "FORMAT · size". */
export function tileMetaCaption(name: string, facts?: MediaFacts): string {
  const dot: number = name.lastIndexOf('.');
  const parts: Array<string> = [];
  if (dot > 0 && dot < name.length - 1) parts.push(name.substring(dot + 1).toUpperCase());
  if (facts !== undefined && facts.sizeBytes !== undefined) parts.push(formatSize(facts.sizeBytes));
  return parts.join(' · ');
}

/** Tile info line: "FORMAT · color tag · size · status", known parts only. */
export function tileCaption(name: string, completed: boolean, positionMs: number | undefined, facts?: MediaFacts): string {
  const dot: number = name.lastIndexOf('.');
  const parts: Array<string> = [];
  if (dot > 0 && dot < name.length - 1) parts.push(name.substring(dot + 1).toUpperCase());
  const colorTag: string = resolveColorTag(facts);
  if (colorTag !== '') parts.push(colorTag);
  if (facts !== undefined && facts.sizeBytes !== undefined) parts.push(formatSize(facts.sizeBytes));
  if (completed) parts.push('已看完');
  else if (positionMs !== undefined && positionMs > 0) parts.push(`看到 ${formatTime(positionMs)}`);
  return parts.join(' · ');
}

/** Display-only decoding of percent-encoded network paths; requests keep the encoded form. */
export function displayText(text: string): string {
  try {
    return decodeURIComponent(text);
  } catch (_) {
    return text;
  }
}

export function baseName(path: string): string {
  const name: string = displayText(path.substring(path.lastIndexOf('/') + 1));
  return name.length > 0 ? name : '未命名视频';
}

/** Containing folder of a relative or server path; '/' for the root. */
export function folderOf(path: string): string {
  const slash: number = path.lastIndexOf('/');
  return slash <= 0 ? '/' : displayText(path.substring(0, slash));
}

function trimPrefix(prefix: string): string {
  return prefix.endsWith('/') ? prefix.slice(0, -1) : prefix; // '/' becomes '' (no prefix)
}

/** Absolute server href → path relative to the configured server.path ('/' = its root); undefined if outside it. */
export function toServerRelative(prefix: string, absolute: string): string | undefined {
  const p: string = trimPrefix(prefix);
  const abs: string = absolute.length > 1 && absolute.endsWith('/') ? absolute.slice(0, -1) : absolute;
  if (abs === p || abs === '') return '/';
  return abs.startsWith(`${p}/`) ? abs.slice(p.length) : undefined;
}

/** Server-relative path → absolute path the browser sends to the server. */
export function toServerAbsolute(prefix: string, relative: string): string {
  const p: string = trimPrefix(prefix);
  if (relative === '/' || relative === '') return p === '' ? '/' : p;
  return `${p}${relative.startsWith('/') ? relative : `/${relative}`}`;
}

export function folderTileSummary(folderCount: number, videoCount: number): string {
  const counts: Array<string> = [];
  if (folderCount > 0) counts.push(`${folderCount} 个文件夹`);
  if (videoCount > 0) counts.push(`${videoCount} 个视频`);
  if (counts.length > 0) return counts.join(' · ');
  return folderCount === 0 && videoCount === 0 ? '空文件夹' : '文件夹';
}

/** Rewrites a listing into server-relative paths, dropping anything outside the configured path. */
export function relativeServerView(prefix: string, view: FolderView): FolderView {
  const folders: Array<FolderEntry> = [];
  const videos: Array<VideoEntry> = [];
  for (const f of view.folders) {
    const path: string | undefined = toServerRelative(prefix, f.path);
    if (path !== undefined && path !== '/') {
      folders.push(f.folderCount === undefined ? { name: f.name, path, videoCount: f.videoCount } :
        { name: f.name, path, videoCount: f.videoCount, folderCount: f.folderCount });
    }
  }
  for (const v of view.videos) {
    const path: string | undefined = toServerRelative(prefix, v.relativePath);
    if (path !== undefined && path !== '/') {
      if (v.subtitlePaths !== undefined) {
        videos.push({ name: v.name, relativePath: path, size: v.size, subtitlePaths: v.subtitlePaths, networkProgress: v.networkProgress });
      } else {
        videos.push(v.size === undefined ? { name: v.name, relativePath: path } : { name: v.name, relativePath: path, size: v.size });
      }
    }
  }
  return { folders: folders, videos: videos, exists: view.exists };
}

/** Adds `entry`, or puts it in place of `replaceUri`; never keeps two entries for one URI. */
export function mergeFolder(folders: ReadonlyArray<SavedLocalFolder>, entry: SavedLocalFolder,
  replaceUri: string | undefined): Array<SavedLocalFolder> {
  const next: Array<SavedLocalFolder> = [];
  let placed: boolean = false;
  for (const f of folders) {
    if (f.uri === replaceUri || f.uri === entry.uri) {
      if (!placed) next.push(entry);
      placed = true;
    } else {
      next.push(f);
    }
  }
  if (!placed) next.push(entry);
  return next;
}

/** Returns undefined when nothing changes, so the caller can skip a write. */
export function withFolderStatus(folders: ReadonlyArray<SavedLocalFolder>, uri: string,
  status: 'ready' | 'authorization-lost'): Array<SavedLocalFolder> | undefined {
  if (!folders.some((f: SavedLocalFolder): boolean => f.uri === uri && (f.status ?? 'ready') !== status)) return undefined;
  return folders.map((f: SavedLocalFolder): SavedLocalFolder =>
    f.uri === uri ? { uri: f.uri, title: f.title, status: status } : f);
}

export function upsertServer(servers: ReadonlyArray<SavedServer>, server: SavedServer): Array<SavedServer> {
  return servers.some((s: SavedServer): boolean => s.id === server.id)
    ? servers.map((s: SavedServer): SavedServer => s.id === server.id ? server : s)
    : servers.concat([server]);
}

export const MIN_HISTORY_POSITION_MS: number = 10000;

/** Plays shorter than this are not worth a continue-watching entry unless finished. */
export function worthRemembering(positionMs: number, completed: boolean): boolean {
  return completed || positionMs >= MIN_HISTORY_POSITION_MS;
}

/** The first record of a session is written at any position so Recent shows the video at once; later ones need 10 s. */
export function shouldSavePosition(positionMs: number, hasRecord: boolean): boolean {
  return !hasRecord || worthRemembering(positionMs, false);
}

/** Under 10 s a video restarts from the beginning instead of resuming. */
export function resumePositionOf(positionMs: number | undefined): number | undefined {
  return positionMs !== undefined && worthRemembering(positionMs, false) ? positionMs : undefined;
}

/** History is stored newest first; unfinished items that were played long enough. The sidebar trims to three itself. */
export function continueRecords(history: ReadonlyArray<PlaybackHistoryRecord>,
  remember: boolean): Array<PlaybackHistoryRecord> {
  return remember ? history.filter((r: PlaybackHistoryRecord): boolean => !r.completed && worthRemembering(r.positionMs, false)) : [];
}

/** First episode marker in a file name: S01E03, 第12集, or a bare 1-3 digit number between delimiters. */
export function episodeTag(name: string): string | undefined {
  const se: RegExpMatchArray | null = name.match(/(?:^|[^A-Za-z0-9])((?:S\d{1,2})?E\d{1,4})(?![A-Za-z0-9])/i);
  if (se !== null) return se[1].toUpperCase();
  const cn: RegExpMatchArray | null = name.match(/第\s*\d{1,4}\s*[集话話]/);
  if (cn !== null) return cn[0];
  // dots are not delimiters here: scene names use them for technical tokens (DDP5.1, Mile.22)
  const bare: RegExpMatchArray | null = name.match(/(?:^|[\[\s_\-])(\d{1,3})(?=[\]\s_\-]|$)/);
  return bare === null ? undefined : bare[1];
}

/** Drops the extension; a long name is cut but keeps its episode tag at the tail. */
export function shortTitle(name: string, max: number): string {
  const base: string = name.replace(/\.[A-Za-z0-9]{1,5}$/, '');
  if (base.length <= max) return base;
  const tag: string | undefined = episodeTag(base);
  return tag === undefined ? base.slice(0, max - 1) + '…' : base.slice(0, max - tag.length - 2) + '… ' + tag;
}

export interface ContinueCaption {
  title: string;
  detail: string;
}

export function continueCaption(name: string, positionMs: number, durationMs: number): ContinueCaption {
  const parsed = parseAnitomy(name);
  const explicit: boolean = /(?:^|[^a-z0-9])(?:s\d+[-_. ]?)?(?:e|ep|episode)[-_. ]?\d+|第\s*\d+\s*[集话話回期]|#\d+/i.test(name);
  const episode: string = parsed.episode === undefined || !explicit ? '' :
    (parsed.season === undefined ? '' : `第${parsed.season}季`) +
    `第${parsed.episode}${parsed.episodeEnd === undefined ? '' : '–' + parsed.episodeEnd}集 · `;
  const time: string = durationMs > positionMs ? `剩余 ${formatTime(durationMs - positionMs)}` : `已看 ${formatTime(positionMs)}`;
  const title: string = parsed.title && (parsed.episode === undefined || explicit) ? parsed.title : shortTitle(name, 24);
  return { title, detail: episode + time };
}

/** Marked watched: position at the end when the duration is known. */
export function watchedRecord(old: PlaybackHistoryRecord | undefined, uri: string, title: string,
  now: number): PlaybackHistoryRecord {
  const duration: number | undefined = old === undefined ? undefined : old.durationMs;
  const position: number = duration !== undefined ? duration : (old === undefined ? 0 : old.positionMs);
  const record: PlaybackHistoryRecord = { mediaId: uri, uri: uri, title: title,
    positionMs: position, durationMs: duration, completed: true, lastPlayedAtMs: now };
  return old?.preferences === undefined ? record : { ...record, preferences: old.preferences };
}

/** Reset the watched state, keeping a record only when it contains playback preferences. */
export function unwatchedRecord(previous: PlaybackHistoryRecord | undefined): PlaybackHistoryRecord | undefined {
  return previous?.preferences === undefined ? undefined : { ...previous, positionMs: 0, completed: false };
}

/** Bottom tabs of the narrow home. */
export type NarrowTab = 'continue' | 'local' | 'network' | 'bt' | 'settings';
export type BtHomeSection = 'bt-browse' | 'bt-downloads';

export function tabForLocation(location: BrowseLocation | undefined, hasContinue: boolean): NarrowTab {
  return location === undefined ? (hasContinue ? 'continue' : 'local') : (location.kind === 'local' ? 'local' : 'network');
}

export function sameLocation(a: BrowseLocation | undefined, b: BrowseLocation | undefined): boolean {
  return a !== undefined && b !== undefined && a.kind === b.kind && a.rootId === b.rootId && a.path === b.path;
}

/** Where each narrow tab was last browsing; undefined means that tab shows its list. */
export interface NarrowMemory {
  readonly local: BrowseLocation | undefined;
  readonly server: BrowseLocation | undefined;
}

export const EMPTY_MEMORY: NarrowMemory = { local: undefined, server: undefined };

export function memoryOf(m: NarrowMemory, tab: NarrowTab): BrowseLocation | undefined {
  return tab === 'local' ? m.local : (tab === 'network' ? m.server : undefined);
}

export function remember(m: NarrowMemory, loc: BrowseLocation): NarrowMemory {
  return loc.kind === 'local' ? { local: loc, server: m.server } : { local: m.local, server: loc };
}

export function forget(m: NarrowMemory, tab: NarrowTab): NarrowMemory {
  return { local: tab === 'local' ? undefined : m.local, server: tab === 'network' ? undefined : m.server };
}

/** Drops memory of roots that were removed. */
export function pruneMemory(m: NarrowMemory, folders: ReadonlyArray<SavedLocalFolder>,
  servers: ReadonlyArray<SavedServer>): NarrowMemory {
  const local: BrowseLocation | undefined = m.local;
  const server: BrowseLocation | undefined = m.server;
  return {
    local: local !== undefined && folders.some((f: SavedLocalFolder): boolean => f.uri === local.rootId) ? local : undefined,
    server: server !== undefined && servers.some((x: SavedServer): boolean => x.id === server.rootId) ? server : undefined
  };
}

export function matchesQuery(name: string, query: string): boolean {
  return name.toLowerCase().includes(query.trim().toLowerCase());
}

export function tileA11y(title: string, durationText: string | undefined, progress: number | undefined, completed: boolean): string {
  const dur: string = durationText !== undefined && durationText !== '' ? `，时长 ${durationText}` : '';
  const seen: string = completed ? '，已看完' : (progress !== undefined ? `，已看 ${Math.round(progress * 100)}%` : '');
  return `${title}${dur}${seen}`;
}
