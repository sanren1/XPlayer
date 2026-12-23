import type { SavedServer } from '../data/ServerModel.ts';

export type MediaServerKind = 'jellyfin' | 'emby';

export type MediaServerQuality = 'original' | '1080p' | '720p' | '480p';

export interface MediaServerQualityPreset {
  readonly id: MediaServerQuality;
  readonly label: string;
  readonly shortLabel: string;
  readonly maxBitrate?: number;
  readonly maxHeight?: number;
}

export const MEDIA_SERVER_QUALITY_PRESETS: ReadonlyArray<MediaServerQualityPreset> = [
  { id: 'original', label: '原画（直链）', shortLabel: '原画' },
  { id: '1080p', label: '1080p · 8 Mbps', shortLabel: '1080p', maxBitrate: 8000000, maxHeight: 1080 },
  { id: '720p', label: '720p · 4 Mbps', shortLabel: '720p', maxBitrate: 4000000, maxHeight: 720 },
  { id: '480p', label: '480p · 2 Mbps', shortLabel: '480p', maxBitrate: 2000000, maxHeight: 480 }
];

export function getMediaServerQualityPreset(quality: MediaServerQuality): MediaServerQualityPreset {
  for (let i: number = 0; i < MEDIA_SERVER_QUALITY_PRESETS.length; i++) {
    if (MEDIA_SERVER_QUALITY_PRESETS[i].id === quality) {
      return MEDIA_SERVER_QUALITY_PRESETS[i];
    }
  }
  return MEDIA_SERVER_QUALITY_PRESETS[0];
}

export type MediaServerErrorCode =
  'INVALID_CREDENTIALS' | 'NOT_MEDIA_SERVER' | 'NOT_FOUND' | 'UNREACHABLE' | 'BAD_RESPONSE';

export class MediaServerError extends Error {
  readonly code: MediaServerErrorCode;
  readonly operation: string;
  readonly httpStatus?: number;

  constructor(code: MediaServerErrorCode, operation: string, httpStatus?: number) {
    super(`MEDIA_SERVER_${code}`);
    this.name = 'MediaServerError';
    this.code = code;
    this.operation = operation;
    this.httpStatus = httpStatus;
  }
}

export interface MediaServerPublicInfo {
  readonly id: string;
  readonly serverName: string;
  readonly version: string;
  readonly productName?: string;
}

export interface MediaServerAuthResult {
  readonly accessToken: string;
  readonly userId: string;
  readonly serverId: string;
}

export interface MediaServerLibrary {
  readonly id: string;
  readonly name: string;
  readonly collectionType: string;
  readonly primaryImageTag?: string;
}

export interface MediaServerSubtitleStream {
  readonly index: number;
  readonly codec: string;
  readonly format: string;
  readonly language?: string;
  readonly displayTitle?: string;
  readonly title?: string;
  readonly isDefault: boolean;
  readonly isForced: boolean;
  readonly isExternal: boolean;
}

export interface MediaServerAudioStream {
  readonly index: number;
  readonly codec?: string;
  readonly language?: string;
  readonly displayTitle?: string;
  readonly channels?: number;
}

export interface MediaServerVideoStream {
  readonly codec?: string;
  readonly width?: number;
  readonly height?: number;
  readonly videoRange?: string;
  readonly bitDepth?: number;
}

export interface MediaServerMediaSource {
  readonly id: string;
  readonly container?: string;
  readonly size: number;
  readonly runTimeMs: number;
  readonly supportsDirectPlay: boolean;
  readonly supportsTranscoding: boolean;
  readonly transcodingUrl?: string;
  readonly transcodingSubProtocol?: string;
  readonly name?: string;
  readonly path?: string;
  readonly video?: MediaServerVideoStream;
  readonly audioStreams: ReadonlyArray<MediaServerAudioStream>;
  readonly subtitleStreams: ReadonlyArray<MediaServerSubtitleStream>;
}

export interface MediaServerUserData {
  readonly playbackPositionMs: number;
  readonly played: boolean;
  readonly unplayedItemCount?: number;
  readonly lastPlayedAtMs?: number;
}

export type MediaServerItemType =
  'Movie' | 'Series' | 'Season' | 'Episode' | 'BoxSet' | 'Folder' | 'Video' | 'Other';

export interface MediaServerItem {
  readonly id: string;
  readonly name: string;
  readonly originalTitle?: string;
  readonly tmdbId?: number;
  readonly type: MediaServerItemType;
  readonly overview?: string;
  readonly productionYear?: number;
  readonly communityRating?: number;
  readonly runTimeMs: number;
  readonly genres: ReadonlyArray<string>;
  readonly primaryImageTag?: string;
  readonly backdropImageTag?: string;
  readonly seriesId?: string;
  readonly seriesName?: string;
  readonly seasonId?: string;
  readonly parentIndexNumber?: number;
  readonly indexNumber?: number;
  readonly userData: MediaServerUserData;
  readonly mediaSources: ReadonlyArray<MediaServerMediaSource>;
}

export interface MediaServerItemsPage {
  readonly items: ReadonlyArray<MediaServerItem>;
  readonly totalCount: number;
}

export interface MediaServerPlaybackInfo {
  readonly playSessionId: string;
  readonly mediaSources: ReadonlyArray<MediaServerMediaSource>;
}

export interface MediaServerProgressPayload {
  readonly itemId: string;
  readonly mediaSourceId: string;
  readonly playSessionId: string;
  readonly playMethod?: 'DirectPlay' | 'Transcode';
  readonly positionMs: number;
  readonly isPaused: boolean;
  readonly canSeek?: boolean;
}

interface MutableSubtitleStream {
  index: number;
  codec: string;
  format: string;
  language?: string;
  displayTitle?: string;
  title?: string;
  isDefault: boolean;
  isForced: boolean;
  isExternal: boolean;
}

interface MutableAudioStream {
  index: number;
  codec?: string;
  language?: string;
  displayTitle?: string;
  channels?: number;
}

interface MutableVideoStream {
  codec?: string;
  width?: number;
  height?: number;
  videoRange?: string;
  bitDepth?: number;
}

interface MutableMediaSource {
  id: string;
  container?: string;
  size: number;
  runTimeMs: number;
  supportsDirectPlay: boolean;
  supportsTranscoding: boolean;
  transcodingUrl?: string;
  transcodingSubProtocol?: string;
  name?: string;
  path?: string;
  video?: MediaServerVideoStream;
  audioStreams: ReadonlyArray<MediaServerAudioStream>;
  subtitleStreams: ReadonlyArray<MediaServerSubtitleStream>;
}

interface MutableUserData {
  playbackPositionMs: number;
  played: boolean;
  unplayedItemCount?: number;
  lastPlayedAtMs?: number;
}

interface MutableMediaServerItem {
  id: string;
  name: string;
  originalTitle?: string;
  tmdbId?: number;
  type: MediaServerItemType;
  overview?: string;
  productionYear?: number;
  communityRating?: number;
  runTimeMs: number;
  genres: ReadonlyArray<string>;
  primaryImageTag?: string;
  backdropImageTag?: string;
  seriesId?: string;
  seriesName?: string;
  seasonId?: string;
  parentIndexNumber?: number;
  indexNumber?: number;
  userData: MediaServerUserData;
  mediaSources: ReadonlyArray<MediaServerMediaSource>;
}

interface MediaServerProgressBody {
  readonly ItemId: string;
  readonly MediaSourceId: string;
  readonly PlaySessionId: string;
  readonly PlayMethod: string;
  readonly PositionTicks: number;
  readonly IsPaused: boolean;
  readonly CanSeek: boolean;
}

interface TranscodingProfileBody {
  readonly Container: string;
  readonly Type: string;
  readonly VideoCodec: string;
  readonly AudioCodec: string;
  readonly Protocol: string;
  readonly Context: string;
  readonly MaxAudioChannels: string;
  readonly SegmentLength: number;
  readonly MinSegments: number;
  readonly BreakOnNonKeyFrames: boolean;
}

interface CodecProfileConditionBody {
  readonly Condition: string;
  readonly Property: string;
  readonly Value: string;
  readonly IsRequired: boolean;
}

interface CodecProfileBody {
  readonly Type: string;
  readonly Codec: string;
  readonly Conditions: ReadonlyArray<CodecProfileConditionBody>;
}

interface SubtitleProfileBody {
  readonly Format: string;
  readonly Method: string;
}

interface DeviceProfileBody {
  readonly Name: string;
  readonly MaxStreamingBitrate: number;
  readonly DirectPlayProfiles: ReadonlyArray<Object>;
  readonly TranscodingProfiles: ReadonlyArray<TranscodingProfileBody>;
  readonly CodecProfiles: ReadonlyArray<CodecProfileBody>;
  readonly SubtitleProfiles: ReadonlyArray<SubtitleProfileBody>;
}

interface MutablePlaybackInfoRequestBody {
  MaxStreamingBitrate: number;
  AutoOpenLiveStream: boolean;
  MediaSourceId?: string;
  DeviceProfile: DeviceProfileBody;
}

interface ParsedOriginParts {
  readonly scheme: string;
  readonly authority: string;
  readonly normalizedOrigin: string;
  readonly origin: string;
  readonly path: string;
}

export const MEDIA_SERVER_TICKS_PER_MS: number = 10000;

const VIDEO_LIBRARY_TYPES: ReadonlyArray<string> = [
  '', 'movies', 'tvshows', 'mixed', 'homevideos', 'boxsets', 'folders'
];

const KNOWN_ITEM_TYPES: ReadonlyArray<MediaServerItemType> = [
  'Movie', 'Series', 'Season', 'Episode', 'BoxSet', 'Folder', 'Video'
];

export function ticksToMs(ticks: number | undefined): number {
  if (ticks === undefined || !Number.isFinite(ticks) || ticks <= 0) {
    return 0;
  }
  const ms: number = Math.floor(ticks / MEDIA_SERVER_TICKS_PER_MS);
  if (!Number.isFinite(ms) || ms <= 0) {
    return 0;
  }
  return ms > Number.MAX_SAFE_INTEGER ? Number.MAX_SAFE_INTEGER : ms;
}

export function msToTicks(ms: number): number {
  if (!Number.isFinite(ms) || ms <= 0) {
    return 0;
  }
  const ticks: number = Math.round(ms) * MEDIA_SERVER_TICKS_PER_MS;
  if (!Number.isFinite(ticks) || ticks <= 0) {
    return 0;
  }
  return ticks > Number.MAX_SAFE_INTEGER ? Number.MAX_SAFE_INTEGER : ticks;
}

export function normalizeApiPrefix(prefix: string | undefined): string {
  if (prefix === undefined) {
    return '';
  }
  const trimmed: string = prefix.trim();
  if (trimmed.length === 0) {
    return '';
  }
  const collapsed: string = trimmed.replace(/\/+/g, '/').replace(/\/+$/, '');
  if (collapsed.length === 0) {
    return '';
  }
  return collapsed.startsWith('/') ? collapsed : `/${collapsed}`;
}

export function buildMediaServerBaseUrl(server: SavedServer, apiPrefixOverride?: string): string {
  const portPart: string = server.port !== undefined ? `:${server.port}` : '';
  const origin: string = `${server.scheme}://${server.host}${portPart}`;
  const basePath: string = normalizeApiPrefix(server.path);
  const rawPrefix: string | undefined = apiPrefixOverride !== undefined ? apiPrefixOverride : server.apiPrefix;
  const apiPrefix: string = normalizeApiPrefix(rawPrefix);
  let combinedPath: string = basePath;
  if (apiPrefix.length > 0) {
    if (basePath.length === 0) {
      combinedPath = apiPrefix;
    } else if (!basePath.toLowerCase().endsWith(apiPrefix.toLowerCase())) {
      combinedPath = `${basePath}${apiPrefix}`;
    }
  }
  return `${origin}${combinedPath}`;
}

function escapeAuthHeaderValue(value: string): string {
  return value.replace(/[\r\n\0]/g, '').replace(/\\/g, '\\\\').replace(/"/g, '\\"');
}

export function buildMediaServerAuthHeader(deviceId: string, appVersion: string, token?: string): string {
  const safeDeviceId: string = escapeAuthHeaderValue(deviceId);
  const safeVersion: string = escapeAuthHeaderValue(appVersion);
  const base: string =
    `MediaBrowser Client="XPlayer", Device="HarmonyOS", DeviceId="${safeDeviceId}", Version="${safeVersion}"`;
  if (token !== undefined && token.length > 0) {
    return `${base}, Token="${escapeAuthHeaderValue(token)}"`;
  }
  return base;
}

function asRecord(value: Object | undefined | null): Record<string, Object> | undefined {
  if (value === undefined || value === null || typeof value !== 'object' || Array.isArray(value)) {
    return undefined;
  }
  return value as Record<string, Object>;
}

function parseJsonObject(json: string): Record<string, Object> | undefined {
  try {
    const parsed: Object = JSON.parse(json) as Object;
    return asRecord(parsed);
  } catch (_) {
    return undefined;
  }
}

function readString(obj: Record<string, Object>, key: string): string | undefined {
  const val: Object | undefined = obj[key];
  return typeof val === 'string' ? val : undefined;
}

function readNonEmptyString(obj: Record<string, Object>, key: string): string | undefined {
  const val: string | undefined = readString(obj, key);
  if (val === undefined) {
    return undefined;
  }
  const trimmed: string = val.trim();
  return trimmed.length > 0 ? trimmed : undefined;
}

function readFiniteNumber(obj: Record<string, Object>, key: string): number | undefined {
  const val: Object | undefined = obj[key];
  if (typeof val !== 'number' || !Number.isFinite(val)) {
    return undefined;
  }
  return val;
}

function readInteger(obj: Record<string, Object>, key: string): number | undefined {
  const val: number | undefined = readFiniteNumber(obj, key);
  return val !== undefined && Number.isInteger(val) ? val : undefined;
}

function readBoolean(obj: Record<string, Object>, key: string): boolean {
  return obj[key] === true;
}

function readArray(obj: Record<string, Object>, key: string): Array<Object> | undefined {
  const val: Object | undefined = obj[key];
  return Array.isArray(val) ? (val as Array<Object>) : undefined;
}

export function parsePublicInfo(json: string): MediaServerPublicInfo | undefined {
  const obj: Record<string, Object> | undefined = parseJsonObject(json);
  if (obj === undefined) {
    return undefined;
  }
  const id: string | undefined = readNonEmptyString(obj, 'Id');
  const serverName: string | undefined = readNonEmptyString(obj, 'ServerName');
  const version: string | undefined = readNonEmptyString(obj, 'Version');
  if (id === undefined || serverName === undefined || version === undefined) {
    return undefined;
  }
  const productName: string | undefined = readNonEmptyString(obj, 'ProductName');
  if (productName !== undefined) {
    return { id: id, serverName: serverName, version: version, productName: productName };
  }
  return { id: id, serverName: serverName, version: version };
}

export function parseAuthResult(json: string): MediaServerAuthResult | undefined {
  const obj: Record<string, Object> | undefined = parseJsonObject(json);
  if (obj === undefined) {
    return undefined;
  }
  const accessToken: string | undefined = readNonEmptyString(obj, 'AccessToken');
  const userObj: Record<string, Object> | undefined = asRecord(obj['User']);
  const sessionObj: Record<string, Object> | undefined = asRecord(obj['SessionInfo']);
  const userId: string | undefined =
    (userObj !== undefined ? readNonEmptyString(userObj, 'Id') : undefined) ??
    (sessionObj !== undefined ? readNonEmptyString(sessionObj, 'UserId') : undefined);
  const serverId: string | undefined =
    readNonEmptyString(obj, 'ServerId') ??
    (userObj !== undefined ? readNonEmptyString(userObj, 'ServerId') : undefined);
  if (accessToken === undefined || userId === undefined || serverId === undefined) {
    return undefined;
  }
  return { accessToken: accessToken, userId: userId, serverId: serverId };
}

export function parseLibraries(json: string): ReadonlyArray<MediaServerLibrary> {
  const obj: Record<string, Object> | undefined = parseJsonObject(json);
  if (obj === undefined) {
    return [];
  }
  const rawItems: Array<Object> | undefined = readArray(obj, 'Items');
  if (rawItems === undefined) {
    return [];
  }
  const result: Array<MediaServerLibrary> = [];
  for (let i: number = 0; i < rawItems.length; i++) {
    const entry: Record<string, Object> | undefined = asRecord(rawItems[i]);
    if (entry === undefined) {
      continue;
    }
    const id: string | undefined = readNonEmptyString(entry, 'Id');
    const name: string | undefined = readNonEmptyString(entry, 'Name');
    if (id === undefined || name === undefined) {
      continue;
    }
    const rawType: string = readString(entry, 'CollectionType') ?? '';
    const collectionType: string = rawType.trim().toLowerCase();
    if (VIDEO_LIBRARY_TYPES.indexOf(collectionType) < 0) {
      continue;
    }
    const imageTags: Record<string, Object> | undefined = asRecord(entry['ImageTags']);
    const primaryImageTag: string | undefined =
      imageTags !== undefined ? readNonEmptyString(imageTags, 'Primary') : undefined;
    if (primaryImageTag !== undefined) {
      result.push({ id: id, name: name, collectionType: collectionType, primaryImageTag: primaryImageTag });
    } else {
      result.push({ id: id, name: name, collectionType: collectionType });
    }
  }
  return result;
}

function normalizeSubtitleFormat(codec: string): string | undefined {
  const lower: string = codec.trim().toLowerCase();
  if (lower === 'subrip' || lower === 'srt') {
    return 'srt';
  }
  if (lower === 'ass') {
    return 'ass';
  }
  if (lower === 'ssa') {
    return 'ssa';
  }
  if (lower === 'webvtt' || lower === 'vtt') {
    return 'vtt';
  }
  if (lower === 'hdmv_pgs_subtitle' || lower === 'pgssub' || lower === 'pgs' || lower === 'sup') {
    return 'sup';
  }
  return undefined;
}

function parseMediaSource(raw: Object): MediaServerMediaSource | undefined {
  const obj: Record<string, Object> | undefined = asRecord(raw);
  if (obj === undefined) {
    return undefined;
  }
  const id: string | undefined = readNonEmptyString(obj, 'Id');
  if (id === undefined) {
    return undefined;
  }
  const container: string | undefined = readNonEmptyString(obj, 'Container');
  const rawSize: number | undefined = readFiniteNumber(obj, 'Size');
  const size: number = rawSize !== undefined && rawSize > 0 ? Math.floor(rawSize) : 0;
  const runTimeMs: number = ticksToMs(readFiniteNumber(obj, 'RunTimeTicks'));
  const supportsDirectPlay: boolean = readBoolean(obj, 'SupportsDirectPlay');
  const supportsTranscoding: boolean = readBoolean(obj, 'SupportsTranscoding');
  const transcodingUrl: string | undefined = readNonEmptyString(obj, 'TranscodingUrl');
  const transcodingSubProtocol: string | undefined = readNonEmptyString(obj, 'TranscodingSubProtocol');
  const sourceName: string | undefined = readNonEmptyString(obj, 'Name');
  const sourcePath: string | undefined = readNonEmptyString(obj, 'Path');

  let video: MediaServerVideoStream | undefined = undefined;
  const audioStreams: Array<MediaServerAudioStream> = [];
  const subtitleStreams: Array<MediaServerSubtitleStream> = [];

  const rawStreams: Array<Object> | undefined = readArray(obj, 'MediaStreams');
  if (rawStreams !== undefined) {
    for (let i: number = 0; i < rawStreams.length; i++) {
      const streamObj: Record<string, Object> | undefined = asRecord(rawStreams[i]);
      if (streamObj === undefined) {
        continue;
      }
      const streamType: string = readString(streamObj, 'Type') ?? '';
      if (streamType === 'Video' && video === undefined) {
        const v: MutableVideoStream = {};
        const codec: string | undefined = readNonEmptyString(streamObj, 'Codec');
        const width: number | undefined = readInteger(streamObj, 'Width');
        const height: number | undefined = readInteger(streamObj, 'Height');
        const videoRange: string | undefined = readNonEmptyString(streamObj, 'VideoRange');
        const bitDepth: number | undefined = readInteger(streamObj, 'BitDepth');
        if (codec !== undefined) v.codec = codec;
        if (width !== undefined && width > 0) v.width = width;
        if (height !== undefined && height > 0) v.height = height;
        if (videoRange !== undefined) v.videoRange = videoRange;
        if (bitDepth !== undefined && bitDepth > 0) v.bitDepth = bitDepth;
        video = v;
      } else if (streamType === 'Audio') {
        const index: number | undefined = readInteger(streamObj, 'Index');
        if (index === undefined || index < 0) {
          continue;
        }
        const a: MutableAudioStream = { index: index };
        const codec: string | undefined = readNonEmptyString(streamObj, 'Codec');
        const language: string | undefined = readNonEmptyString(streamObj, 'Language');
        const displayTitle: string | undefined = readNonEmptyString(streamObj, 'DisplayTitle');
        const channels: number | undefined = readInteger(streamObj, 'Channels');
        if (codec !== undefined) a.codec = codec;
        if (language !== undefined) a.language = language;
        if (displayTitle !== undefined) a.displayTitle = displayTitle;
        if (channels !== undefined && channels > 0) a.channels = channels;
        audioStreams.push(a);
      } else if (streamType === 'Subtitle') {
        const index: number | undefined = readInteger(streamObj, 'Index');
        const rawCodec: string | undefined = readNonEmptyString(streamObj, 'Codec');
        if (index === undefined || index < 0 || rawCodec === undefined) {
          continue;
        }
        const format: string | undefined = normalizeSubtitleFormat(rawCodec);
        if (format === undefined) {
          continue;
        }
        const s: MutableSubtitleStream = {
          index: index,
          codec: rawCodec.toLowerCase(),
          format: format,
          isDefault: readBoolean(streamObj, 'IsDefault'),
          isForced: readBoolean(streamObj, 'IsForced'),
          isExternal: readBoolean(streamObj, 'IsExternal')
        };
        const language: string | undefined = readNonEmptyString(streamObj, 'Language');
        const displayTitle: string | undefined = readNonEmptyString(streamObj, 'DisplayTitle');
        const title: string | undefined = readNonEmptyString(streamObj, 'Title');
        if (language !== undefined) s.language = language;
        if (displayTitle !== undefined) s.displayTitle = displayTitle;
        if (title !== undefined) s.title = title;
        subtitleStreams.push(s);
      }
    }
  }

  const source: MutableMediaSource = {
    id: id,
    size: size,
    runTimeMs: runTimeMs,
    supportsDirectPlay: supportsDirectPlay,
    supportsTranscoding: supportsTranscoding,
    audioStreams: audioStreams,
    subtitleStreams: subtitleStreams
  };
  if (container !== undefined) {
    source.container = container;
  }
  if (transcodingUrl !== undefined) {
    source.transcodingUrl = transcodingUrl;
  }
  if (transcodingSubProtocol !== undefined) {
    source.transcodingSubProtocol = transcodingSubProtocol;
  }
  if (sourceName !== undefined) {
    source.name = sourceName;
  }
  if (sourcePath !== undefined) {
    source.path = sourcePath;
  }
  if (video !== undefined) {
    source.video = video;
  }
  return source;
}

function parseUserData(raw: Object | undefined): MediaServerUserData {
  const obj: Record<string, Object> | undefined = asRecord(raw);
  if (obj === undefined) {
    return { playbackPositionMs: 0, played: false };
  }
  const userData: MutableUserData = {
    playbackPositionMs: ticksToMs(readFiniteNumber(obj, 'PlaybackPositionTicks')),
    played: readBoolean(obj, 'Played')
  };
  const unplayedCount: number | undefined = readInteger(obj, 'UnplayedItemCount');
  if (unplayedCount !== undefined && unplayedCount >= 0) {
    userData.unplayedItemCount = unplayedCount;
  }
  const lastPlayedStr: string | undefined = readNonEmptyString(obj, 'LastPlayedDate');
  if (lastPlayedStr !== undefined) {
    const parsedMs: number = Date.parse(lastPlayedStr);
    if (Number.isFinite(parsedMs)) {
      userData.lastPlayedAtMs = parsedMs;
    }
  }
  return userData;
}

function parseItemType(rawType: string | undefined): MediaServerItemType {
  if (rawType !== undefined) {
    for (let i: number = 0; i < KNOWN_ITEM_TYPES.length; i++) {
      if (KNOWN_ITEM_TYPES[i] === rawType) {
        return KNOWN_ITEM_TYPES[i];
      }
    }
  }
  return 'Other';
}

export function parseItem(raw: Object): MediaServerItem | undefined {
  const obj: Record<string, Object> | undefined = asRecord(raw);
  if (obj === undefined) {
    return undefined;
  }
  const id: string | undefined = readNonEmptyString(obj, 'Id');
  const name: string | undefined = readNonEmptyString(obj, 'Name');
  if (id === undefined || name === undefined) {
    return undefined;
  }

  const genres: Array<string> = [];
  const rawGenres: Array<Object> | undefined = readArray(obj, 'Genres');
  if (rawGenres !== undefined) {
    for (let i: number = 0; i < rawGenres.length; i++) {
      const g: Object = rawGenres[i];
      if (typeof g === 'string' && g.trim().length > 0) {
        genres.push(g.trim());
      }
    }
  }

  const mediaSources: Array<MediaServerMediaSource> = [];
  const rawSources: Array<Object> | undefined = readArray(obj, 'MediaSources');
  if (rawSources !== undefined) {
    for (let i: number = 0; i < rawSources.length; i++) {
      const src: MediaServerMediaSource | undefined = parseMediaSource(rawSources[i]);
      if (src !== undefined) {
        mediaSources.push(src);
      }
    }
  }

  const item: MutableMediaServerItem = {
    id: id,
    name: name,
    type: parseItemType(readString(obj, 'Type')),
    runTimeMs: ticksToMs(readFiniteNumber(obj, 'RunTimeTicks')),
    genres: genres,
    userData: parseUserData(obj['UserData']),
    mediaSources: mediaSources
  };

  const overview: string | undefined = readNonEmptyString(obj, 'Overview');
  if (overview !== undefined) item.overview = overview;

  const originalTitle: string | undefined = readNonEmptyString(obj, 'OriginalTitle');
  if (originalTitle !== undefined) item.originalTitle = originalTitle;

  const providerIds: Record<string, Object> | undefined = asRecord(obj['ProviderIds']);
  if (providerIds !== undefined) {
    const rawTmdb: Object | undefined = providerIds['Tmdb'] ?? providerIds['tmdb'];
    if (typeof rawTmdb === 'string' && /^\d+$/.test(rawTmdb.trim())) {
      const parsedTmdb: number = Number(rawTmdb.trim());
      if (Number.isInteger(parsedTmdb) && parsedTmdb > 0) item.tmdbId = parsedTmdb;
    } else if (typeof rawTmdb === 'number' && Number.isInteger(rawTmdb) && rawTmdb > 0) {
      item.tmdbId = rawTmdb;
    }
  }

  const productionYear: number | undefined = readInteger(obj, 'ProductionYear');
  if (productionYear !== undefined) item.productionYear = productionYear;

  const communityRating: number | undefined = readFiniteNumber(obj, 'CommunityRating');
  if (communityRating !== undefined) item.communityRating = communityRating;

  const imageTags: Record<string, Object> | undefined = asRecord(obj['ImageTags']);
  const primaryImageTag: string | undefined =
    imageTags !== undefined ? readNonEmptyString(imageTags, 'Primary') : undefined;
  if (primaryImageTag !== undefined) item.primaryImageTag = primaryImageTag;

  const backdropTags: Array<Object> | undefined = readArray(obj, 'BackdropImageTags');
  let backdropImageTag: string | undefined = undefined;
  if (backdropTags !== undefined) {
    for (let i: number = 0; i < backdropTags.length; i++) {
      const tag: Object = backdropTags[i];
      if (typeof tag === 'string' && tag.trim().length > 0) {
        backdropImageTag = tag.trim();
        break;
      }
    }
  }
  if (backdropImageTag === undefined && imageTags !== undefined) {
    backdropImageTag = readNonEmptyString(imageTags, 'Backdrop');
  }
  if (backdropImageTag !== undefined) item.backdropImageTag = backdropImageTag;

  const seriesId: string | undefined = readNonEmptyString(obj, 'SeriesId');
  if (seriesId !== undefined) item.seriesId = seriesId;

  const seriesName: string | undefined = readNonEmptyString(obj, 'SeriesName');
  if (seriesName !== undefined) item.seriesName = seriesName;

  const seasonId: string | undefined = readNonEmptyString(obj, 'SeasonId');
  if (seasonId !== undefined) item.seasonId = seasonId;

  const parentIndexNumber: number | undefined = readInteger(obj, 'ParentIndexNumber');
  if (parentIndexNumber !== undefined) item.parentIndexNumber = parentIndexNumber;

  const indexNumber: number | undefined = readInteger(obj, 'IndexNumber');
  if (indexNumber !== undefined) item.indexNumber = indexNumber;

  return item;
}

export function parseItemsPage(json: string): MediaServerItemsPage {
  const obj: Record<string, Object> | undefined = parseJsonObject(json);
  if (obj === undefined) {
    return { items: [], totalCount: 0 };
  }
  const rawItems: Array<Object> | undefined = readArray(obj, 'Items');
  const items: Array<MediaServerItem> = [];
  if (rawItems !== undefined) {
    for (let i: number = 0; i < rawItems.length; i++) {
      const parsed: MediaServerItem | undefined = parseItem(rawItems[i]);
      if (parsed !== undefined) {
        items.push(parsed);
      }
    }
  }
  const rawTotal: number | undefined = readInteger(obj, 'TotalRecordCount');
  const totalCount: number = rawTotal !== undefined && rawTotal >= 0 ? rawTotal : items.length;
  return { items: items, totalCount: totalCount };
}

export function parsePlaybackInfo(json: string): MediaServerPlaybackInfo | undefined {
  const obj: Record<string, Object> | undefined = parseJsonObject(json);
  if (obj === undefined) {
    return undefined;
  }
  const rawSources: Array<Object> | undefined = readArray(obj, 'MediaSources');
  if (rawSources === undefined) {
    return undefined;
  }
  const mediaSources: Array<MediaServerMediaSource> = [];
  for (let i: number = 0; i < rawSources.length; i++) {
    const parsed: MediaServerMediaSource | undefined = parseMediaSource(rawSources[i]);
    if (parsed !== undefined) {
      mediaSources.push(parsed);
    }
  }
  const playSessionId: string = readString(obj, 'PlaySessionId') ?? '';
  return { playSessionId: playSessionId, mediaSources: mediaSources };
}

export function selectDirectPlaySource(
  sources: ReadonlyArray<MediaServerMediaSource>
): MediaServerMediaSource | undefined {
  if (sources.length === 0) {
    return undefined;
  }
  for (let i: number = 0; i < sources.length; i++) {
    if (sources[i].supportsDirectPlay) {
      return sources[i];
    }
  }
  return sources[0];
}

function stripTrailingSlashes(baseUrl: string): string {
  return baseUrl.replace(/\/+$/, '');
}

export function buildDirectStreamUrl(
  baseUrl: string,
  itemId: string,
  mediaSourceId: string,
  container?: string
): string {
  const cleanBase: string = stripTrailingSlashes(baseUrl);
  let url: string =
    `${cleanBase}/Videos/${encodeURIComponent(itemId)}/stream?static=true&MediaSourceId=${encodeURIComponent(mediaSourceId)}`;
  if (container !== undefined) {
    const cleanContainer: string = container.trim();
    if (/^[A-Za-z0-9]+$/.test(cleanContainer)) {
      url = `${url}&container=${cleanContainer.toLowerCase()}`;
    }
  }
  return url;
}

export function buildImageUrl(
  baseUrl: string,
  itemId: string,
  kind: 'Primary' | 'Backdrop' | 'Thumb',
  maxWidth: number,
  tag?: string
): string {
  const cleanBase: string = stripTrailingSlashes(baseUrl);
  const safeWidth: number = Number.isFinite(maxWidth) && maxWidth > 0 ? Math.round(maxWidth) : 400;
  let url: string = `${cleanBase}/Items/${encodeURIComponent(itemId)}/Images/${kind}?maxWidth=${safeWidth}`;
  if (tag !== undefined && tag.trim().length > 0) {
    url = `${url}&tag=${encodeURIComponent(tag.trim())}`;
  }
  return url;
}

export function buildExternalSubtitleUrl(
  baseUrl: string,
  itemId: string,
  mediaSourceId: string,
  stream: MediaServerSubtitleStream
): string {
  const cleanBase: string = stripTrailingSlashes(baseUrl);
  const cleanFormat: string = encodeURIComponent(stream.format.trim().toLowerCase());
  return `${cleanBase}/Videos/${encodeURIComponent(itemId)}/${encodeURIComponent(mediaSourceId)}/Subtitles/${stream.index}/0/Stream.${cleanFormat}`;
}

function formatLanguageLabel(language: string | undefined): string | undefined {
  if (language === undefined) {
    return undefined;
  }
  const normalized: string = language.trim().toLowerCase().replace(/_/g, '-');
  if (normalized.length === 0 || normalized === 'und') {
    return undefined;
  }
  if (normalized === 'zh-hans' || normalized === 'zh-cn' || normalized === 'chs' || normalized === 'sc') {
    return '简体中文';
  }
  if (normalized === 'zh-hant' || normalized === 'zh-tw' || normalized === 'zh-hk' || normalized === 'cht' || normalized === 'tc') {
    return '繁体中文';
  }
  if (normalized === 'chi' || normalized === 'zho' || normalized === 'zh') {
    return '中文';
  }
  if (normalized === 'jpn' || normalized === 'ja') {
    return '日语';
  }
  if (normalized === 'eng' || normalized === 'en') {
    return '英语';
  }
  if (normalized === 'kor' || normalized === 'ko') {
    return '韩语';
  }
  if (normalized === 'fre' || normalized === 'fra' || normalized === 'fr') {
    return '法语';
  }
  if (normalized === 'ger' || normalized === 'deu' || normalized === 'de') {
    return '德语';
  }
  if (normalized === 'spa' || normalized === 'es') {
    return '西班牙语';
  }
  if (normalized === 'rus' || normalized === 'ru') {
    return '俄语';
  }
  return language.trim().toUpperCase();
}

export function formatMediaServerSubtitleName(stream: MediaServerSubtitleStream): string {
  const parts: Array<string> = [];
  const langLabel: string | undefined = formatLanguageLabel(stream.language);
  if (langLabel !== undefined) {
    parts.push(langLabel);
  }
  const rawTitle: string | undefined =
    stream.title !== undefined && stream.title.trim().length > 0
      ? stream.title.trim()
      : stream.displayTitle !== undefined && stream.displayTitle.trim().length > 0
        ? stream.displayTitle.trim()
        : undefined;
  if (rawTitle !== undefined) {
    const sameAsLang: boolean =
      (langLabel !== undefined && rawTitle.toLowerCase() === langLabel.toLowerCase()) ||
      (stream.language !== undefined && rawTitle.toLowerCase() === stream.language.trim().toLowerCase());
    if (!sameAsLang) {
      parts.push(rawTitle);
    }
  }
  const fmt: string = stream.format.trim().toUpperCase();
  if (fmt.length > 0) {
    parts.push(fmt);
  }
  return parts.length > 0 ? parts.join(' · ') : `字幕 ${stream.index}`;
}

export function buildProgressRequestBody(payload: MediaServerProgressPayload): string {
  const body: MediaServerProgressBody = {
    ItemId: payload.itemId,
    MediaSourceId: payload.mediaSourceId,
    PlaySessionId: payload.playSessionId,
    PlayMethod: payload.playMethod === 'Transcode' ? 'Transcode' : 'DirectPlay',
    PositionTicks: msToTicks(payload.positionMs),
    IsPaused: payload.isPaused,
    CanSeek: payload.canSeek === undefined ? true : payload.canSeek
  };
  return JSON.stringify(body);
}

export function buildPlaybackInfoRequestBody(quality: MediaServerQuality, mediaSourceId?: string): string {
  if (quality === 'original') {
    return '{}';
  }
  const preset: MediaServerQualityPreset = getMediaServerQualityPreset(quality);
  const maxBitrate: number = preset.maxBitrate ?? 4000000;
  const maxHeight: number = preset.maxHeight ?? 720;
  const transcodingProfile: TranscodingProfileBody = {
    Container: 'ts',
    Type: 'Video',
    VideoCodec: 'h264',
    AudioCodec: 'aac,mp3',
    Protocol: 'hls',
    Context: 'Streaming',
    MaxAudioChannels: '2',
    SegmentLength: 6,
    MinSegments: 1,
    BreakOnNonKeyFrames: false
  };
  const heightCondition: CodecProfileConditionBody = {
    Condition: 'LessThanEqual',
    Property: 'Height',
    Value: String(maxHeight),
    IsRequired: false
  };
  const h264Profile: CodecProfileBody = {
    Type: 'Video',
    Codec: 'h264',
    Conditions: [heightCondition]
  };
  const subtitleProfiles: ReadonlyArray<SubtitleProfileBody> = [
    { Format: 'srt', Method: 'External' },
    { Format: 'ass', Method: 'External' },
    { Format: 'ssa', Method: 'External' },
    { Format: 'vtt', Method: 'External' }
  ];
  const deviceProfile: DeviceProfileBody = {
    Name: 'XPlayer',
    MaxStreamingBitrate: maxBitrate,
    DirectPlayProfiles: [],
    TranscodingProfiles: [transcodingProfile],
    CodecProfiles: [h264Profile],
    SubtitleProfiles: subtitleProfiles
  };
  const body: MutablePlaybackInfoRequestBody = {
    MaxStreamingBitrate: maxBitrate,
    AutoOpenLiveStream: true,
    DeviceProfile: deviceProfile
  };
  if (mediaSourceId !== undefined && mediaSourceId.trim().length > 0) {
    body.MediaSourceId = mediaSourceId.trim();
  }
  return JSON.stringify(body);
}

export function buildDownloadUrl(baseUrl: string, itemId: string): string {
  const cleanBase: string = stripTrailingSlashes(baseUrl);
  return `${cleanBase}/Items/${encodeURIComponent(itemId)}/Download`;
}

function parseOriginParts(rawUrl: string): ParsedOriginParts | undefined {
  const match: RegExpExecArray | null = /^(https?):\/\/([^/?#]+)(\/[^?#]*)?/i.exec(rawUrl);
  if (match === null) {
    return undefined;
  }
  const scheme: string = match[1].toLowerCase();
  const authority: string = match[2];
  const pathPart: string = match[3] !== undefined ? match[3] : '/';
  const origin: string = `${scheme}://${authority}`;
  const normalizedOrigin: string = `${scheme}://${authority.toLowerCase()}`;
  return {
    scheme: scheme,
    authority: authority,
    normalizedOrigin: normalizedOrigin,
    origin: origin,
    path: pathPart
  };
}

function stripAuthQueryParams(url: string): string {
  const hashIndex: number = url.indexOf('#');
  const noHash: string = hashIndex >= 0 ? url.slice(0, hashIndex) : url;
  const queryIndex: number = noHash.indexOf('?');
  if (queryIndex < 0) {
    return noHash;
  }
  const basePart: string = noHash.slice(0, queryIndex);
  const rawQuery: string = noHash.slice(queryIndex + 1);
  if (rawQuery.length === 0) {
    return basePart;
  }
  const pairs: Array<string> = rawQuery.split('&');
  const kept: Array<string> = [];
  for (let i: number = 0; i < pairs.length; i++) {
    const pair: string = pairs[i];
    if (pair.length === 0) {
      continue;
    }
    const eqIdx: number = pair.indexOf('=');
    const key: string = (eqIdx >= 0 ? pair.slice(0, eqIdx) : pair).trim().toLowerCase();
    if (key === 'api_key' || key === 'x-emby-token') {
      continue;
    }
    kept.push(pair);
  }
  return kept.length > 0 ? `${basePart}?${kept.join('&')}` : basePart;
}

function normalizeDotSegments(pathWithQuery: string): string {
  const queryIndex: number = pathWithQuery.indexOf('?');
  const pathOnly: string = queryIndex >= 0 ? pathWithQuery.slice(0, queryIndex) : pathWithQuery;
  const queryPart: string = queryIndex >= 0 ? pathWithQuery.slice(queryIndex) : '';
  const trailingSlash: boolean = pathOnly.endsWith('/') && pathOnly.length > 1;
  const segments: Array<string> = pathOnly.split('/');
  const stack: Array<string> = [];
  for (let i: number = 0; i < segments.length; i++) {
    const seg: string = segments[i];
    if (seg.length === 0 || seg === '.') {
      continue;
    }
    if (seg === '..') {
      if (stack.length > 0) {
        stack.pop();
      }
      continue;
    }
    stack.push(seg);
  }
  const normalizedPath: string = `/${stack.join('/')}${trailingSlash && stack.length > 0 ? '/' : ''}`;
  return `${normalizedPath}${queryPart}`;
}

export function resolveMediaServerUrl(baseUrl: string, pathOrUrl: string): string | undefined {
  const trimmedBase: string = baseUrl.trim();
  const trimmedTarget: string = pathOrUrl.trim();
  if (trimmedBase.length === 0 || trimmedTarget.length === 0) {
    return undefined;
  }
  if (/[\r\n\0]/.test(trimmedBase) || /[\r\n\0]/.test(trimmedTarget)) {
    return undefined;
  }
  const baseParts: ParsedOriginParts | undefined = parseOriginParts(trimmedBase);
  if (baseParts === undefined) {
    return undefined;
  }
  const basePath: string = stripTrailingSlashes(baseParts.path);

  if (/^https?:\/\//i.test(trimmedTarget)) {
    const targetParts: ParsedOriginParts | undefined = parseOriginParts(trimmedTarget);
    if (targetParts === undefined || targetParts.normalizedOrigin !== baseParts.normalizedOrigin) {
      return undefined;
    }
    const restStart: number = trimmedTarget.indexOf(targetParts.authority) + targetParts.authority.length;
    const rawRest: string = trimmedTarget.slice(restStart);
    const rest: string = rawRest.length === 0 ? '/' : (rawRest.startsWith('/') ? rawRest : `/${rawRest}`);
    return stripAuthQueryParams(`${baseParts.origin}${normalizeDotSegments(rest)}`);
  }

  if (trimmedTarget.startsWith('//')) {
    return resolveMediaServerUrl(trimmedBase, `${baseParts.scheme}:${trimmedTarget}`);
  }

  if (/^[A-Za-z][A-Za-z0-9+.-]*:/.test(trimmedTarget)) {
    return undefined;
  }

  if (trimmedTarget.startsWith('/')) {
    let combinedPath: string = trimmedTarget;
    if (basePath.length > 0) {
      const lowerBase: string = basePath.toLowerCase();
      const lowerTarget: string = trimmedTarget.toLowerCase();
      if (lowerTarget === lowerBase || lowerTarget.startsWith(`${lowerBase}/`) || lowerTarget.startsWith(`${lowerBase}?`)) {
        combinedPath = trimmedTarget;
      } else if (lowerBase.endsWith('/emby') && (lowerTarget.startsWith('/emby/') || lowerTarget === '/emby')) {
        const prefixBeforeEmby: string = basePath.slice(0, basePath.length - '/emby'.length);
        combinedPath = `${prefixBeforeEmby}${trimmedTarget}`;
      } else {
        combinedPath = `${basePath}${trimmedTarget}`;
      }
    }
    return stripAuthQueryParams(`${baseParts.origin}${normalizeDotSegments(combinedPath)}`);
  }

  const relativeCombined: string = `${basePath}/${trimmedTarget}`;
  return stripAuthQueryParams(`${baseParts.origin}${normalizeDotSegments(relativeCombined)}`);
}

function resolveAgainstPlaylistUrl(upstreamPlaylistUrl: string, ref: string): string | undefined {
  const trimmedRef: string = ref.trim();
  if (trimmedRef.length === 0 || /[\r\n\0]/.test(trimmedRef)) {
    return undefined;
  }
  const baseParts: ParsedOriginParts | undefined = parseOriginParts(upstreamPlaylistUrl.trim());
  if (baseParts === undefined) {
    return undefined;
  }

  if (/^https?:\/\//i.test(trimmedRef)) {
    const targetParts: ParsedOriginParts | undefined = parseOriginParts(trimmedRef);
    if (targetParts === undefined || targetParts.normalizedOrigin !== baseParts.normalizedOrigin) {
      return undefined;
    }
    const restStart: number = trimmedRef.indexOf(targetParts.authority) + targetParts.authority.length;
    const rawRest: string = trimmedRef.slice(restStart);
    const rest: string = rawRest.length === 0 ? '/' : (rawRest.startsWith('/') ? rawRest : `/${rawRest}`);
    return stripAuthQueryParams(`${baseParts.origin}${normalizeDotSegments(rest)}`);
  }

  if (trimmedRef.startsWith('//')) {
    return resolveAgainstPlaylistUrl(upstreamPlaylistUrl, `${baseParts.scheme}:${trimmedRef}`);
  }

  if (/^[A-Za-z][A-Za-z0-9+.-]*:/.test(trimmedRef)) {
    return undefined;
  }

  if (trimmedRef.startsWith('/')) {
    return stripAuthQueryParams(`${baseParts.origin}${normalizeDotSegments(trimmedRef)}`);
  }

  const lastSlash: number = baseParts.path.lastIndexOf('/');
  const baseDir: string = lastSlash >= 0 ? baseParts.path.slice(0, lastSlash + 1) : '/';
  return stripAuthQueryParams(`${baseParts.origin}${normalizeDotSegments(`${baseDir}${trimmedRef}`)}`);
}

export function rewriteHlsPlaylist(
  m3u8Text: string,
  upstreamPlaylistUrl: string,
  proxyUrlFor: (upstreamUrl: string) => string
): string {
  const cleanText: string = m3u8Text.startsWith('\uFEFF') ? m3u8Text.slice(1) : m3u8Text;
  const lines: Array<string> = cleanText.split(/\r?\n/);
  const output: Array<string> = [];
  for (let i: number = 0; i < lines.length; i++) {
    const line: string = lines[i];
    const trimmed: string = line.trim();
    if (trimmed.length === 0) {
      output.push(line);
      continue;
    }
    if (trimmed.startsWith('#')) {
      if (
        trimmed.startsWith('#EXT-X-MEDIA:') ||
        trimmed.startsWith('#EXT-X-MAP:') ||
        trimmed.startsWith('#EXT-X-I-FRAME-STREAM-INF:') ||
        trimmed.startsWith('#EXT-X-KEY:')
      ) {
        const rewrittenLine: string = line.replace(/URI="([^"]+)"/g, (fullMatch: string, uriVal: string): string => {
          const resolved: string | undefined = resolveAgainstPlaylistUrl(upstreamPlaylistUrl, uriVal);
          if (resolved === undefined) {
            return fullMatch;
          }
          return `URI="${proxyUrlFor(resolved)}"`;
        });
        output.push(rewrittenLine);
      } else {
        output.push(line);
      }
      continue;
    }
    const resolved: string | undefined = resolveAgainstPlaylistUrl(upstreamPlaylistUrl, trimmed);
    if (resolved !== undefined) {
      output.push(proxyUrlFor(resolved));
    } else {
      output.push(line);
    }
  }
  return output.join('\n');
}

function sanitizeFileSegment(raw: string): string {
  return raw
    .replace(/[<>:"/\\|?*\x00-\x1F]/g, '_')
    .replace(/\s+/g, ' ')
    .replace(/^[\s.]+|[\s.]+$/g, '');
}

function pickContainerExtension(container: string | undefined): string {
  if (container === undefined || container.trim().length === 0) {
    return 'mp4';
  }
  const tokens: Array<string> = container.toLowerCase().split(',');
  let preferredSecondary: string | undefined = undefined;
  let firstValid: string | undefined = undefined;
  for (let i: number = 0; i < tokens.length; i++) {
    const token: string = tokens[i].trim();
    if (token === 'matroska' || token === 'mkv') {
      return 'mkv';
    }
    if (token === 'mp4') {
      return 'mp4';
    }
    if (preferredSecondary === undefined && (token === 'ts' || token === 'webm' || token === 'mov' || token === 'avi')) {
      preferredSecondary = token;
    }
    if (firstValid === undefined && /^[a-z0-9]{1,8}$/.test(token)) {
      firstValid = token;
    }
  }
  if (preferredSecondary !== undefined) {
    return preferredSecondary;
  }
  return firstValid !== undefined ? firstValid : 'mp4';
}

function clampFileNameLength(fileName: string, maxLength: number): string {
  if (fileName.length <= maxLength) {
    return fileName;
  }
  const dotIdx: number = fileName.lastIndexOf('.');
  if (dotIdx > 0 && fileName.length - dotIdx <= 10) {
    const ext: string = fileName.slice(dotIdx);
    const stemMax: number = Math.max(1, maxLength - ext.length);
    return `${fileName.slice(0, stemMax).replace(/[\s.]+$/, '')}${ext}`;
  }
  return fileName.slice(0, maxLength).replace(/[\s.]+$/, '');
}

export function sanitizeDownloadFileName(item: MediaServerItem, source?: MediaServerMediaSource): string {
  const defaultExt: string = pickContainerExtension(source !== undefined ? source.container : undefined);

  if (source !== undefined && source.path !== undefined && source.path.trim().length > 0) {
    const parts: Array<string> = source.path.trim().split(/[/\\]+/);
    let rawBase: string = '';
    for (let i: number = parts.length - 1; i >= 0; i--) {
      if (parts[i].trim().length > 0) {
        rawBase = parts[i].trim();
        break;
      }
    }
    const cleanBase: string = sanitizeFileSegment(rawBase);
    if (cleanBase.length > 0 && cleanBase !== '.' && cleanBase !== '..') {
      const hasExt: boolean = /\.[A-Za-z0-9]{1,8}$/.test(cleanBase);
      const finalName: string = hasExt ? cleanBase : `${cleanBase}.${defaultExt}`;
      return clampFileNameLength(finalName, 180);
    }
  }

  let stem: string = item.name.trim();
  if (item.type === 'Episode') {
    const sPart: string =
      item.parentIndexNumber !== undefined && item.parentIndexNumber >= 0
        ? `S${String(item.parentIndexNumber).padStart(2, '0')}`
        : '';
    const ePart: string =
      item.indexNumber !== undefined && item.indexNumber >= 0
        ? `E${String(item.indexNumber).padStart(2, '0')}`
        : '';
    const epCode: string = `${sPart}${ePart}`;
    const seriesPrefix: string =
      item.seriesName !== undefined && item.seriesName.trim().length > 0 ? item.seriesName.trim() : '';
    const parts: Array<string> = [];
    if (seriesPrefix.length > 0) {
      parts.push(seriesPrefix);
    }
    if (epCode.length > 0 && !stem.toUpperCase().includes(epCode.toUpperCase())) {
      parts.push(epCode);
    }
    if (stem.length > 0) {
      parts.push(stem);
    }
    stem = parts.join(' - ');
  }

  const cleanStem: string = sanitizeFileSegment(stem);
  const safeStem: string = cleanStem.length > 0 ? cleanStem : 'video';
  const hasExt: boolean = /\.[A-Za-z0-9]{1,8}$/.test(safeStem);
  const finalName: string = hasExt ? safeStem : `${safeStem}.${defaultExt}`;
  return clampFileNameLength(finalName, 180);
}

function validPlayedTimestamp(ts: number | undefined): number {
  return ts !== undefined && Number.isFinite(ts) && ts > 0 ? ts : 0;
}

export function pickMediaServerPrimaryEpisodeIndex(episodes: ReadonlyArray<MediaServerItem>): number {
  if (episodes.length === 0) {
    return -1;
  }

  let latestInProgressIdx: number = -1;
  let latestInProgressTime: number = -1;
  let latestCompletedIdx: number = -1;
  let latestCompletedTime: number = -1;
  let furthestCompletedIdx: number = -1;

  for (let i: number = 0; i < episodes.length; i++) {
    const userData: MediaServerUserData = episodes[i].userData;
    const ts: number = validPlayedTimestamp(userData.lastPlayedAtMs);
    if (userData.played) {
      furthestCompletedIdx = i;
      if (latestCompletedIdx < 0 || ts > latestCompletedTime || (ts === latestCompletedTime && i > latestCompletedIdx)) {
        latestCompletedIdx = i;
        latestCompletedTime = ts;
      }
    } else if (userData.playbackPositionMs > 0) {
      if (latestInProgressIdx < 0 || ts > latestInProgressTime || (ts === latestInProgressTime && i > latestInProgressIdx)) {
        latestInProgressIdx = i;
        latestInProgressTime = ts;
      }
    }
  }

  let completedAnchorIdx: number = -1;
  if (latestInProgressIdx >= 0) {
    if (latestCompletedIdx >= 0) {
      if (latestCompletedTime > 0 && latestInProgressTime > 0) {
        if (latestCompletedTime > latestInProgressTime) {
          completedAnchorIdx = latestCompletedIdx;
        } else if (latestCompletedTime === latestInProgressTime && furthestCompletedIdx > latestInProgressIdx) {
          completedAnchorIdx = furthestCompletedIdx;
        }
      } else if (furthestCompletedIdx > latestInProgressIdx) {
        completedAnchorIdx = furthestCompletedIdx;
      }
    }
    if (completedAnchorIdx < 0) {
      return latestInProgressIdx;
    }
  } else if (latestCompletedIdx >= 0) {
    completedAnchorIdx = latestCompletedIdx;
  }

  if (completedAnchorIdx >= 0) {
    for (let i: number = completedAnchorIdx + 1; i < episodes.length; i++) {
      if (!episodes[i].userData.played) {
        return i;
      }
    }
    if (latestInProgressIdx >= 0) {
      return latestInProgressIdx;
    }
    for (let i: number = 0; i < episodes.length; i++) {
      if (!episodes[i].userData.played) {
        return i;
      }
    }
    return 0;
  }

  return 0;
}
