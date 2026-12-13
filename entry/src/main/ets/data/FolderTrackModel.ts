/** Per-folder audio/subtitle memory. Keys are hashes; no path or media title is ever stored. */

import { cacheKey } from './MediaInfoModel.ts';
import type { TrackDescriptor } from '../player/TrackSubtitleModel.ts';

export interface TrackChoice {
  readonly lang?: string;
  readonly title?: string;
  readonly codec?: string;
  /** Filename suffix after the video stem, e.g. `.chs.ass`; never a full name. */
  readonly externalPattern?: string;
}

/** subtitle null = explicitly off. */
export interface FolderTrackEntry {
  readonly key: string;
  readonly audio?: TrackChoice;
  readonly subtitle?: TrackChoice | null;
}

export const FOLDER_TRACK_LIMIT: number = 100;
const TEXT_MAX: number = 64;

/** local: rootId = authorised root URI, folderPath relative to it. server: rootId = server id, folderPath remote. */
export function folderKey(sourceKind: 'local' | 'server', rootId: string, folderPath: string): string {
  return cacheKey(`folder|${sourceKind}|${rootId}|${folderPath}`, 0, 0);
}

/**
 * Key of a local media file's parent directory, so opening from the folder, history or a single-file pick agrees.
 * Percent-decoded before splitting (document URIs may encode '/'); trailing slashes ignored.
 */
export function parentFolderKey(mediaUri: string): string | undefined {
  let path: string = mediaUri.split('?')[0].split('#')[0];
  try { path = decodeURIComponent(path); } catch (_) { /* keep the raw text */ }
  path = path.replace(/([^:])[/]{2,}/g, "$1/").replace(/[/]+$/, "");
  const slash: number = path.lastIndexOf('/');
  return slash > 0 ? folderKey('local', path.slice(0, slash).replace(/[/]+$/, ''), '') : undefined;
}

/** `.chs.ass` for `Show 01.mkv` + `Show 01.chs.ass`; undefined when the subtitle does not extend the video stem. */
export function externalSubtitlePattern(videoName: string, subtitleName: string): string | undefined {
  const dot: number = videoName.lastIndexOf('.');
  const stem: string = (dot > 0 ? videoName.slice(0, dot) : videoName).toLowerCase();
  const sub: string = subtitleName.toLowerCase();
  return sub.length > stem.length + 1 && sub.startsWith(stem) && sub.charAt(stem.length) === '.'
    ? sub.slice(stem.length) : undefined;
}

export function choiceOf(track: TrackDescriptor, videoName?: string): TrackChoice {
  if (track.source === 'external') {
    const pattern: string | undefined = videoName === undefined ? undefined : externalSubtitlePattern(videoName, track.fileName ?? track.displayLabel);
    if (pattern !== undefined) return { externalPattern: pattern.slice(0, TEXT_MAX) };
  }
  return {
    lang: track.language.status === 'known' ? track.language.value.slice(0, TEXT_MAX) : undefined,
    title: track.displayLabel.slice(0, TEXT_MAX),
    codec: track.codec.status === 'known' ? track.codec.value.slice(0, TEXT_MAX) : undefined
  };
}

function same(a: string | undefined, b: string | undefined): boolean {
  return a !== undefined && b !== undefined && a.toLowerCase() === b.toLowerCase();
}

function langOf(track: TrackDescriptor): string | undefined {
  return track.language.status === 'known' ? track.language.value : undefined;
}

function matchChoice(tracks: ReadonlyArray<TrackDescriptor>, choice: TrackChoice): string | undefined {
  if (choice.externalPattern !== undefined) {
    const pattern: string = choice.externalPattern.toLowerCase();
    const hit: TrackDescriptor | undefined = tracks.find((t: TrackDescriptor): boolean =>
      t.source === 'external' && (t.fileName ?? t.displayLabel).toLowerCase().endsWith(pattern));
    return hit?.id;
  }
  const embedded: TrackDescriptor[] = tracks.filter((t: TrackDescriptor): boolean => t.source === 'embedded');
  const withTitle: TrackDescriptor | undefined = embedded.find((t: TrackDescriptor): boolean =>
    same(t.displayLabel, choice.title) && langOf(t) === choice.lang);
  if (withTitle !== undefined) return withTitle.id;
  if (choice.lang === undefined) return undefined;
  const byLang: TrackDescriptor[] = embedded.filter((t: TrackDescriptor): boolean => same(langOf(t), choice.lang));
  const codec: string | undefined = choice.codec;
  return (byLang.find((t: TrackDescriptor): boolean => t.codec.status === 'known' && same(t.codec.value, codec)) ?? byLang[0])?.id;
}

/**
 * Order: per-video id, per-folder choice (lang+title, then lang), then `globalPick` (the global language
 * preference, resolved by the caller), else undefined = keep the media default. null = subtitles off.
 */
export function pickTrack(tracks: ReadonlyArray<TrackDescriptor>, perVideo: string | null | undefined,
  perFolder: TrackChoice | null | undefined, globalPick: string | null | undefined): string | null | undefined {
  if (perVideo === null) return null;
  if (perVideo !== undefined && tracks.some((t: TrackDescriptor): boolean => t.id === perVideo && t.source === 'embedded')) {
    return perVideo;
  }
  if (perFolder === null) return null;
  if (perFolder !== undefined) {
    const hit: string | undefined = matchChoice(tracks, perFolder);
    if (hit !== undefined) return hit;
  }
  return globalPick;
}

function cloneChoice(c: TrackChoice): TrackChoice {
  // Defined fields only, so stored and decoded entries compare equal.
  return {
    ...(c.lang !== undefined ? { lang: c.lang } : {}), ...(c.title !== undefined ? { title: c.title } : {}),
    ...(c.codec !== undefined ? { codec: c.codec } : {}),
    ...(c.externalPattern !== undefined ? { externalPattern: c.externalPattern } : {})
  };
}

/** Read-modify-write helper: returns a new list with `key` moved to the end and the oldest dropped past the limit. */
export function rememberChoice(entries: ReadonlyArray<FolderTrackEntry> | undefined, key: string,
  kind: 'audio' | 'subtitle', choice: TrackChoice | null): Array<FolderTrackEntry> {
  const list: ReadonlyArray<FolderTrackEntry> = entries ?? [];
  const old: FolderTrackEntry | undefined = list.find((e: FolderTrackEntry): boolean => e.key === key);
  const next: FolderTrackEntry = kind === 'audio'
    ? { key, audio: choice === null ? undefined : cloneChoice(choice), subtitle: old?.subtitle }
    : { key, audio: old?.audio, subtitle: choice === null ? null : cloneChoice(choice) };
  return list.filter((e: FolderTrackEntry): boolean => e.key !== key).concat([next]).slice(-FOLDER_TRACK_LIMIT);
}

function isChoice(v: Object | undefined): boolean {
  if (v === null || typeof v !== 'object' || Array.isArray(v)) return false;
  const c: Record<string, Object> = v as Record<string, Object>;
  return Object.keys(c).every((k: string): boolean =>
    ['lang', 'title', 'codec', 'externalPattern'].includes(k) && (c[k] === undefined || typeof c[k] === 'string'));
}

/** Tolerant decode: malformed entries are dropped, the rest survive. */
export function decodeFolderTracks(raw: Object | undefined): Array<FolderTrackEntry> | undefined {
  if (!Array.isArray(raw)) return undefined;
  const out: Array<FolderTrackEntry> = [];
  for (const item of raw as Array<Object>) {
    if (item === null || typeof item !== 'object' || Array.isArray(item)) continue;
    const e: Record<string, Object> = item as Record<string, Object>;
    if (typeof e['key'] !== 'string' || (e['key'] as string).length === 0) continue;
    const audio: Object | undefined = e['audio'];
    const subtitle: Object | undefined = e['subtitle'];
    if ((audio !== undefined && !isChoice(audio)) || (subtitle !== undefined && subtitle !== null && !isChoice(subtitle))) continue;
    out.push({
      key: e['key'] as string,
      ...(audio !== undefined ? { audio: cloneChoice(audio as TrackChoice) } : {}),
      ...(subtitle !== undefined ? { subtitle: subtitle === null ? null : cloneChoice(subtitle as TrackChoice) } : {})
    });
  }
  return out.slice(-FOLDER_TRACK_LIMIT);
}
