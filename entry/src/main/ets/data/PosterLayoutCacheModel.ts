/** Pure codec & scope hashing for persistent poster layout snapshots. Node-testable; never logs paths or server names. */

import type { DeletableTarget, PosterEpisode, PosterGroup, PosterGroupKind, PosterSeason } from '../media/PosterAggregateModel.ts';
import type { FolderEntry, VideoEntry } from '../media/FolderBrowseModel.ts';
import type { ParsedTitle } from '../media/TmdbModel.ts';

export const POSTER_LAYOUT_CACHE_VERSION: number = 2;

export interface PosterLayoutSnapshot {
  version: number;
  scopeKey: string;
  kind: 'local' | 'server';
  rootId: string;
  path: string;
  updatedAt: number;
  groups: Array<PosterGroup>;
  posters: Record<string, string>;
  titles: Record<string, string>;
}

const HASH_FILENAME_RE: RegExp = /^[0-9a-f]{16}\.json$/;

/** Deterministic 16-hex FNV-1a hash so snapshot filenames never contain raw paths or server names. */
export function posterLayoutScopeHash(kind: 'local' | 'server', rootId: string, path: string): string {
  const text: string = `plv${POSTER_LAYOUT_CACHE_VERSION}|${kind}|${rootId}|${path}`;
  let out: string = '';
  for (const seed of [0x811c9dc5, 0x2f1b3a47]) {
    let h: number = seed;
    for (let i: number = 0; i < text.length; i++) {
      h ^= text.charCodeAt(i);
      h = Math.imul(h, 0x01000193);
    }
    out += (h >>> 0).toString(16).padStart(8, '0');
  }
  return out;
}

export function encodePosterLayoutSnapshot(snapshot: PosterLayoutSnapshot): string {
  return JSON.stringify({
    version: POSTER_LAYOUT_CACHE_VERSION,
    scopeKey: snapshot.scopeKey,
    kind: snapshot.kind,
    rootId: snapshot.rootId,
    path: snapshot.path,
    updatedAt: snapshot.updatedAt,
    groups: snapshot.groups,
    posters: snapshot.posters,
    titles: snapshot.titles
  });
}

function isPlainRecord(value: Object | null | undefined): boolean {
  return value !== null && value !== undefined && typeof value === 'object' && !Array.isArray(value);
}

function isStringRecord(value: Object | null | undefined): boolean {
  if (!isPlainRecord(value)) return false;
  const rec: Record<string, Object> = value as Record<string, Object>;
  for (const key of Object.keys(rec)) {
    if (typeof rec[key] !== 'string') return false;
  }
  return true;
}

function isValidVideo(value: Object | null | undefined): boolean {
  if (!isPlainRecord(value)) return false;
  const v: Record<string, Object> = value as Record<string, Object>;
  if (typeof v['name'] !== 'string' || typeof v['relativePath'] !== 'string') return false;
  if (v['size'] !== undefined && typeof v['size'] !== 'number') return false;
  return true;
}

function isValidFolder(value: Object | null | undefined): boolean {
  if (!isPlainRecord(value)) return false;
  const f: Record<string, Object> = value as Record<string, Object>;
  if (typeof f['name'] !== 'string' || typeof f['path'] !== 'string' || typeof f['videoCount'] !== 'number') return false;
  if (f['folderCount'] !== undefined && typeof f['folderCount'] !== 'number') return false;
  return true;
}

function isValidDeletable(value: Object | null | undefined): boolean {
  if (!isPlainRecord(value)) return false;
  const d: Record<string, Object> = value as Record<string, Object>;
  return typeof d['path'] === 'string' && typeof d['name'] === 'string' && typeof d['directory'] === 'boolean';
}

function isValidParsed(value: Object | null | undefined): boolean {
  if (!isPlainRecord(value)) return false;
  const p: Record<string, Object> = value as Record<string, Object>;
  if (typeof p['query'] !== 'string' || typeof p['isEpisode'] !== 'boolean') return false;
  if (p['year'] !== undefined && typeof p['year'] !== 'number') return false;
  return true;
}

function isValidEpisode(value: Object | null | undefined): boolean {
  if (!isPlainRecord(value)) return false;
  const ep: Record<string, Object> = value as Record<string, Object>;
  return isValidVideo(ep['video']) &&
    typeof ep['season'] === 'number' &&
    typeof ep['episode'] === 'number' &&
    typeof ep['folderPath'] === 'string';
}

function isValidSeason(value: Object | null | undefined): boolean {
  if (!isPlainRecord(value)) return false;
  const s: Record<string, Object> = value as Record<string, Object>;
  if (typeof s['season'] !== 'number' || !Array.isArray(s['episodes'])) return false;
  for (const ep of s['episodes'] as Array<Object>) {
    if (!isValidEpisode(ep)) return false;
  }
  return true;
}

function isValidKind(value: Object | null | undefined): boolean {
  return value === 'tv' || value === 'movie' || value === 'unrecognized-folder' || value === 'unrecognized-video';
}

function isValidGroup(value: Object | null | undefined, depth: number): boolean {
  if (depth > 2 || !isPlainRecord(value)) return false;
  const g: Record<string, Object> = value as Record<string, Object>;
  if (typeof g['id'] !== 'string' || typeof g['matchKey'] !== 'string' || !isValidKind(g['kind']) ||
    typeof g['title'] !== 'string' || !isValidParsed(g['parsed']) || !Array.isArray(g['seasons'])) {
    return false;
  }
  if (g['titleQualifier'] !== undefined && typeof g['titleQualifier'] !== 'string') return false;
  if (g['badge'] !== undefined && typeof g['badge'] !== 'string') return false;
  if (g['video'] !== undefined && !isValidVideo(g['video'])) return false;
  if (g['folder'] !== undefined && !isValidFolder(g['folder'])) return false;
  if (g['deletableTarget'] !== undefined && !isValidDeletable(g['deletableTarget'])) return false;
  for (const s of g['seasons'] as Array<Object>) {
    if (!isValidSeason(s)) return false;
  }
  if (g['movies'] !== undefined) {
    if (!Array.isArray(g['movies'])) return false;
    for (const m of g['movies'] as Array<Object>) {
      if (!isValidGroup(m, depth + 1)) return false;
    }
  }
  return true;
}

function cloneGroup(raw: Record<string, Object>): PosterGroup {
  const seasons: Array<PosterSeason> = (raw['seasons'] as Array<Record<string, Object>>).map((s: Record<string, Object>): PosterSeason => ({
    season: s['season'] as number,
    episodes: (s['episodes'] as Array<Record<string, Object>>).map((ep: Record<string, Object>): PosterEpisode => ({
      video: ep['video'] as VideoEntry,
      season: ep['season'] as number,
      episode: ep['episode'] as number,
      folderPath: ep['folderPath'] as string
    }))
  }));
  const movies: Array<PosterGroup> | undefined = raw['movies'] !== undefined
    ? (raw['movies'] as Array<Record<string, Object>>).map((m: Record<string, Object>): PosterGroup => cloneGroup(m))
    : undefined;
  return {
    id: raw['id'] as string,
    matchKey: raw['matchKey'] as string,
    kind: raw['kind'] as PosterGroupKind,
    title: raw['title'] as string,
    titleQualifier: raw['titleQualifier'] as string | undefined,
    parsed: raw['parsed'] as ParsedTitle,
    badge: raw['badge'] as string | undefined,
    seasons,
    movies,
    video: raw['video'] as VideoEntry | undefined,
    folder: raw['folder'] as FolderEntry | undefined,
    deletableTarget: raw['deletableTarget'] as DeletableTarget | undefined
  };
}

/** Strict validation & cloning for an already-parsed snapshot object; returns undefined on malformed or wrong-version data. */
export function decodePosterLayoutSnapshotObject(raw: Object): PosterLayoutSnapshot | undefined {
  if (!isPlainRecord(raw)) return undefined;
  const obj: Record<string, Object> = raw as Record<string, Object>;
  if (obj['version'] !== POSTER_LAYOUT_CACHE_VERSION) return undefined;
  const scopeKey: Object = obj['scopeKey'];
  const kind: Object = obj['kind'];
  const rootId: Object = obj['rootId'];
  const path: Object = obj['path'];
  const updatedAt: Object = obj['updatedAt'];
  const groupsRaw: Object = obj['groups'];
  const postersRaw: Object = obj['posters'];
  const titlesRaw: Object = obj['titles'];
  if (typeof scopeKey !== 'string' || (kind !== 'local' && kind !== 'server') ||
    typeof rootId !== 'string' || typeof path !== 'string' ||
    typeof updatedAt !== 'number' || !Number.isFinite(updatedAt) || updatedAt < 0 ||
    !Array.isArray(groupsRaw) || !isStringRecord(postersRaw) || !isStringRecord(titlesRaw)) {
    return undefined;
  }
  const groups: Array<PosterGroup> = [];
  for (const item of groupsRaw as Array<Object>) {
    if (!isValidGroup(item, 0)) return undefined;
    groups.push(cloneGroup(item as Record<string, Object>));
  }
  const posters: Record<string, string> = {};
  const postersRec: Record<string, string> = postersRaw as Record<string, string>;
  for (const key of Object.keys(postersRec)) {
    posters[key] = postersRec[key];
  }
  const titles: Record<string, string> = {};
  const titlesRec: Record<string, string> = titlesRaw as Record<string, string>;
  for (const key of Object.keys(titlesRec)) {
    titles[key] = titlesRec[key];
  }
  return {
    version: POSTER_LAYOUT_CACHE_VERSION,
    scopeKey,
    kind: kind === 'local' ? 'local' : 'server',
    rootId,
    path,
    updatedAt,
    groups,
    posters,
    titles
  };
}

/** Strict JSON decoding & validation; returns undefined on corrupt, malformed, or wrong-version data. */
export function decodePosterLayoutSnapshot(raw: string): PosterLayoutSnapshot | undefined {
  try {
    return decodePosterLayoutSnapshotObject(JSON.parse(raw) as Object);
  } catch (_) {
    return undefined;
  }
}

export function encodeRootManifest(manifest: Record<string, Array<string>>): string {
  return JSON.stringify(manifest);
}

/** Decodes `_roots.json` mapping `rootId -> hashed filenames`. Drops corrupt entries safely. */
export function decodeRootManifest(raw: string): Record<string, Array<string>> {
  const out: Record<string, Array<string>> = {};
  try {
    const parsed: Object = JSON.parse(raw) as Object;
    if (!isPlainRecord(parsed)) return out;
    const obj: Record<string, Object> = parsed as Record<string, Object>;
    for (const rootId of Object.keys(obj)) {
      const value: Object = obj[rootId];
      if (!Array.isArray(value)) continue;
      const valid: Array<string> = [];
      for (const item of value as Array<Object>) {
        if (typeof item === 'string' && HASH_FILENAME_RE.test(item) && !valid.includes(item)) {
          valid.push(item);
        }
      }
      if (valid.length > 0) out[rootId] = valid;
    }
  } catch (_) {
    // corrupt manifest: start fresh
  }
  return out;
}
