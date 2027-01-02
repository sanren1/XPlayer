import { cloneSavedLocalFolders, isSavedLocalFolderStatus } from './LocalFolderModel.ts';
import type { SavedLocalFolder } from './LocalFolderModel.ts';
import { SAVED_SERVER_KEYS, getServerProtocol, isValidSavedServer } from './ServerModel.ts';
import type { SavedServer } from './ServerModel.ts';
import { decodeFolderTracks } from './FolderTrackModel.ts';
import type { FolderTrackEntry } from './FolderTrackModel.ts';
import { decodeIntroOutros } from './IntroOutroModel.ts';
import type { IntroOutroEntry } from './IntroOutroModel.ts';
import { DEFAULT_TMDB_API_BASE, DEFAULT_TMDB_IMAGE_BASE, normalizeHttpsBase } from '../media/TmdbModel.ts';
import {
  DEFAULT_DMHY_BASE_URL, DEFAULT_MIKAN_BASE_URL, DEFAULT_TRACKER_LIST_URL, sanitizeBtBaseUrl, sanitizeBtTrackerUrl
} from '../media/TrackerListModel.ts';

export const PREFERENCES_SCHEMA_VERSION: number = 2;
const DEFAULT_SPEEDS: ReadonlyArray<number> = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0];
const SEEK_STEPS: ReadonlyArray<number> = [5, 10, 15, 30];
export const LONG_PRESS_SPEEDS: ReadonlyArray<number> = [1.5, 2.0, 3.0];

export type DefaultEngine = 'avplayer' | 'mpv';
export type DecodeMode = 'auto' | 'hw' | 'sw';
export const DECODE_MODES: ReadonlyArray<DecodeMode> = ['auto', 'hw', 'sw'];
export type MpvGpuBackend = 'opengl' | 'vulkan';
export const MPV_GPU_BACKENDS: ReadonlyArray<MpvGpuBackend> = ['opengl', 'vulkan'];
export type Anime4kPreset = 'off' | 'fast' | 'quality' | 'soft';
export const ANIME4K_PRESETS: ReadonlyArray<Anime4kPreset> = ['off', 'fast', 'quality', 'soft'];
export type InterpolationMode = 'off' | 'on';
export const INTERPOLATION_MODES: ReadonlyArray<InterpolationMode> = ['off', 'on'];
export type DebandMode = 'off' | 'low' | 'high';
export const DEBAND_MODES: ReadonlyArray<DebandMode> = ['off', 'low', 'high'];
export type SdrToHdrMode = 'off' | 'low' | 'medium' | 'high';
export const SDR_TO_HDR_MODES: ReadonlyArray<SdrToHdrMode> = ['off', 'low', 'medium', 'high'];

export interface SdrToHdrProfile {
  readonly targetPeakNits: number;
  readonly contrastRecovery: number;
  readonly contrastSmoothness: number;
  readonly gammaOffset: number;
  readonly contrastOffset: number;
  readonly saturationOffset: number;
}

export function resolveSdrToHdrProfile(mode: SdrToHdrMode): SdrToHdrProfile | undefined {
  if (mode === 'high') {
    return {
      targetPeakNits: 1100,
      contrastRecovery: 0.55,
      contrastSmoothness: 3.5,
      gammaOffset: 0,
      contrastOffset: 7,
      saturationOffset: 9
    };
  }
  if (mode === 'medium') {
    return {
      targetPeakNits: 800,
      contrastRecovery: 0.4,
      contrastSmoothness: 3.5,
      gammaOffset: 0,
      contrastOffset: 5,
      saturationOffset: 6
    };
  }
  if (mode === 'low') {
    return {
      targetPeakNits: 550,
      contrastRecovery: 0.25,
      contrastSmoothness: 3.5,
      gammaOffset: 0,
      contrastOffset: 3,
      saturationOffset: 3
    };
  }
  return undefined;
}
export type ToneMappingMode = 'auto' | 'spline' | 'bt.2446a' | 'bt.2390' | 'reinhard';
export const TONE_MAPPING_MODES: ReadonlyArray<ToneMappingMode> = ['auto', 'spline', 'bt.2446a', 'bt.2390', 'reinhard'];
export type DeinterlaceMode = 'auto' | 'yes' | 'no';
export const DEINTERLACE_MODES: ReadonlyArray<DeinterlaceMode> = ['auto', 'yes', 'no'];
export type AudioEffectPreset = 'off' | 'vocal' | 'cinema' | 'bass';
export const AUDIO_EFFECT_PRESETS: ReadonlyArray<AudioEffectPreset> = ['off', 'vocal', 'cinema', 'bass'];
export type AudioChannelMode = 'auto' | 'stereo';
export const AUDIO_CHANNEL_MODES: ReadonlyArray<AudioChannelMode> = ['auto', 'stereo'];
export const VOLUME_BOOST_OPTIONS: ReadonlyArray<number> = [100, 125, 150, 175, 200];
export type NetworkBufferOption = 0 | 16 | 32 | 64;
export const NETWORK_BUFFER_OPTIONS: ReadonlyArray<NetworkBufferOption> = [0, 16, 32, 64];
export const NETWORK_BUFFER_DEFAULT_MB: NetworkBufferOption = 16;
export type HomeLayout = 'list' | 'compact' | 'grid' | 'poster';
export type HomeSortField = 'source' | 'name' | 'type' | 'recent' | 'duration' | 'year';
export type AudioLanguagePreference = 'default' | 'zh' | 'ja' | 'en';
/** 'default' is an empty slot. */
export type SubtitleLanguagePreference = 'default' | 'zh-hans' | 'zh-hant' | 'en' | 'ja' | 'off';
export const AUDIO_LANGUAGES: ReadonlyArray<AudioLanguagePreference> = ['default', 'zh', 'ja', 'en'];
export const SUBTITLE_LANGUAGES: ReadonlyArray<SubtitleLanguagePreference> = ['default', 'zh-hans', 'zh-hant', 'en', 'ja', 'off'];
export type SubtitleCodepage = 'auto' | 'utf-8' | 'gb18030' | 'big5' | 'shift_jis';
export const SUBTITLE_CODEPAGES: ReadonlyArray<SubtitleCodepage> = ['auto', 'utf-8', 'gb18030', 'big5', 'shift_jis'];
export const LANGUAGE_PRIORITY_LEVELS: number = 3;
export const SUBTITLE_FONT_SIZE_MIN: number = 24;
export const SUBTITLE_FONT_SIZE_MAX: number = 96;
export const SUBTITLE_FONT_SIZE_STEP: number = 2;
export const SUBTITLE_FONT_SIZE_DEFAULT: number = 48;
export const SUBTITLE_COLORS: ReadonlyArray<string> = ['#FFFFFF', '#FFE066', '#7DD3FC', '#86EFAC', '#FDA4AF'];
export const SUBTITLE_BORDER_COLORS: ReadonlyArray<string> = ['#000000', '#1E293B', '#FFFFFF'];
export const BT_CONCURRENCY_OPTIONS: ReadonlyArray<number> = [1, 2, 3, 4, 5];
export const BT_UPLOAD_LIMIT_OPTIONS: ReadonlyArray<number> = [0, 512, 1024, 2048];
export const BT_DOWNLOAD_LIMIT_OPTIONS: ReadonlyArray<number> = [0, 5120, 10240, 20480];
export const BT_PREBUFFER_OPTIONS: ReadonlyArray<number> = [1, 2, 4];
export const BT_CACHE_LIMIT_OPTIONS: ReadonlyArray<number> = [512, 1024, 2048, 4096];
export const DEFAULT_BT_LISTEN_PORT: number = 51413;

export function isValidBtListenPort(value: Object | undefined): boolean {
  return typeof value === 'number' && Number.isInteger(value) &&
    (value === 0 || (value >= 1024 && value <= 65535));
}

export function normalizeBtListenPort(value: Object | undefined): number {
  return isValidBtListenPort(value) ? value as number : DEFAULT_BT_LISTEN_PORT;
}

export function mpvHwdecValue(mode: DecodeMode | undefined): string {
  if (mode === 'sw') return 'no';
  if (mode === 'hw') return 'yes';
  return 'auto-safe';
}

export function mpvGpuContextValue(backend?: MpvGpuBackend): 'ohos' | 'ohosvk' {
  return backend === 'vulkan' ? 'ohosvk' : 'ohos';
}

export type MaterialLevelOption = 'adaptive' | 'smooth' | 'gentle' | 'exquisite';
const MATERIAL_LEVELS: ReadonlyArray<MaterialLevelOption> = ['adaptive', 'smooth', 'gentle', 'exquisite'];

/** local: rootId is the folder URI, path a relative sub-path ('' = root). server: rootId is the server id, path the remote path. */
export interface BrowseLocation {
  readonly kind: 'local' | 'server';
  readonly rootId: string;
  readonly path: string;
}

export interface AppPreferences {
  readonly schemaVersion: number;
  readonly defaultEngine: DefaultEngine;
  readonly decodeMode?: DecodeMode;
  readonly mpvGpuBackend?: MpvGpuBackend;
  readonly anime4kPreset?: Anime4kPreset;
  readonly interpolationMode?: InterpolationMode;
  readonly debandMode?: DebandMode;
  readonly sdrToHdrMode?: SdrToHdrMode;
  readonly toneMappingMode?: ToneMappingMode;
  readonly deinterlaceMode?: DeinterlaceMode;
  readonly enhanceSessionOnly?: boolean;
  readonly showStatsOverlay?: boolean;
  /** MPV only: slider ceiling in percent (100 = no boost). */
  readonly volumeBoostPercent?: number;
  /** MPV only: dynaudnorm. */
  readonly nightMode?: boolean;
  readonly audioEffectPreset?: AudioEffectPreset;
  readonly audioChannelMode?: AudioChannelMode;
  readonly audioPitchCorrection?: boolean;
  readonly screenshotIncludeSubtitles?: boolean;
  readonly rememberPlaybackPosition: boolean;
  /** Up to three levels, first wins; 'default' entries are empty slots. */
  readonly audioLanguagePriority?: Array<AudioLanguagePreference>;
  readonly subtitleLanguagePriority?: Array<SubtitleLanguagePreference>;
  /** Optional keeps older v1 records readable; encode always writes the current defaults. */
  readonly homeLayout?: HomeLayout;
  readonly sortField?: HomeSortField;
  readonly sortAscending?: boolean;
  readonly localFolders?: Array<SavedLocalFolder>;
  readonly lastBrowse?: BrowseLocation;
  readonly servers?: Array<SavedServer>;
  /** Per-folder track memory keyed by folderKey() hash. */
  readonly folderTracks?: Array<FolderTrackEntry>;
  /** Per-folder intro/outro lengths keyed by folderKey() hash. */
  readonly introOutros?: Array<IntroOutroEntry>;
  readonly autoPlayNext?: boolean;
  readonly backgroundPlayback?: boolean;
  readonly posterWallEnabled?: boolean;
  readonly posterLanguage?: PosterLanguage;
  readonly posterDetailBackdrop?: PosterDetailBackdropMode;
  readonly tmdbApiBaseUrl?: string;
  readonly tmdbImageBaseUrl?: string;
  readonly mikanBaseUrl?: string;
  readonly dmhyBaseUrl?: string;
  readonly btTrackerListUrl?: string;
  readonly btDefaultDownloadDirUri?: string;
  readonly btMaxConcurrentDownloads?: number;
  readonly btUploadLimitKbps?: number;
  readonly btDownloadLimitKbps?: number;
  readonly btEnableDht?: boolean;
  readonly btEnableLsd?: boolean;
  readonly btUseSystemProxy?: boolean;
  readonly btListenPort?: number;
  readonly btPrebufferMb?: number;
  readonly btStreamCacheLimitMb?: number;
  readonly defaultSpeed?: number;
  readonly seekStepSeconds?: number;
  readonly longPressSpeed?: number;
  readonly networkBufferMb?: NetworkBufferOption;
  /** MPV only: attach same-folder subtitle files automatically. */
  readonly autoLoadSubtitles?: boolean;
  readonly subtitleCodepage?: SubtitleCodepage;
  readonly subtitleScalePercent?: number;
  readonly subtitleDelayMs?: number;
  readonly subtitleFontSize?: number;
  readonly subtitleBold?: boolean;
  readonly subtitleAssOverride?: boolean;
  readonly subtitleColor?: string;
  readonly subtitleBorderSize?: number;
  readonly subtitleBorderColor?: string;
  readonly subtitleShadowOffset?: number;
  readonly subtitleFontName?: string;
  readonly subtitleCustomFontFile?: string;
  readonly gesturesEnabled?: boolean;
  readonly immersiveMaterialEnabled?: boolean;
  readonly immersiveMaterialLevel?: MaterialLevelOption;
  readonly autoCheckUpdate?: boolean;
  readonly ignoredUpdateTag?: string;
}

export type PosterLanguage = 'zh-CN' | 'en-US';
export const POSTER_LANGUAGES: ReadonlyArray<PosterLanguage> = ['zh-CN', 'en-US'];
export type PosterDetailBackdropMode = 'still' | 'poster';
export const POSTER_DETAIL_BACKDROPS: ReadonlyArray<PosterDetailBackdropMode> = ['still', 'poster'];

export interface PreferencesDecodeResult {
  readonly status: 'empty' | 'valid' | 'invalid';
  readonly settings: AppPreferences;
}

export const DEFAULT_PREFERENCES: AppPreferences = {
  schemaVersion: PREFERENCES_SCHEMA_VERSION,
  defaultEngine: 'avplayer',
  decodeMode: 'auto',
  mpvGpuBackend: 'opengl',
  anime4kPreset: 'off',
  interpolationMode: 'off',
  debandMode: 'off',
  sdrToHdrMode: 'off',
  toneMappingMode: 'auto',
  deinterlaceMode: 'auto',
  enhanceSessionOnly: true,
  showStatsOverlay: false,
  volumeBoostPercent: 100,
  nightMode: false,
  audioEffectPreset: 'off',
  audioChannelMode: 'auto',
  audioPitchCorrection: true,
  screenshotIncludeSubtitles: false,
  rememberPlaybackPosition: true,
  audioLanguagePriority: [],
  subtitleLanguagePriority: [],
  homeLayout: 'compact',
  sortField: 'name',
  sortAscending: true,
  autoPlayNext: false,
  backgroundPlayback: false,
  posterWallEnabled: false,
  posterLanguage: 'zh-CN',
  posterDetailBackdrop: 'still',
  tmdbApiBaseUrl: DEFAULT_TMDB_API_BASE,
  tmdbImageBaseUrl: DEFAULT_TMDB_IMAGE_BASE,
  mikanBaseUrl: DEFAULT_MIKAN_BASE_URL,
  dmhyBaseUrl: DEFAULT_DMHY_BASE_URL,
  btTrackerListUrl: DEFAULT_TRACKER_LIST_URL,
  btMaxConcurrentDownloads: 2,
  btUploadLimitKbps: 512,
  btDownloadLimitKbps: 0,
  btEnableDht: true,
  btEnableLsd: true,
  btUseSystemProxy: false,
  btListenPort: DEFAULT_BT_LISTEN_PORT,
  btPrebufferMb: 2,
  btStreamCacheLimitMb: 2048,
  defaultSpeed: 1.0,
  seekStepSeconds: 10,
  longPressSpeed: 2.0,
  networkBufferMb: NETWORK_BUFFER_DEFAULT_MB,
  autoLoadSubtitles: true,
  subtitleCodepage: 'auto',
  subtitleScalePercent: 100,
  subtitleDelayMs: 0,
  subtitleFontSize: SUBTITLE_FONT_SIZE_DEFAULT,
  subtitleBold: false,
  subtitleAssOverride: false,
  subtitleColor: '#FFFFFF',
  subtitleBorderSize: 2,
  subtitleBorderColor: '#000000',
  subtitleShadowOffset: 1,
  subtitleFontName: '',
  subtitleCustomFontFile: '',
  gesturesEnabled: true,
  immersiveMaterialEnabled: true,
  immersiveMaterialLevel: 'adaptive',
  autoCheckUpdate: true,
  ignoredUpdateTag: ''
};

function hasOnlyKeys(value: Record<string, Object>, allowed: ReadonlyArray<string>): boolean {
  const keys: Array<string> = Object.keys(value);
  for (const key of keys) {
    if (allowed.indexOf(key) < 0) return false;
  }
  return true;
}

function isLanguagePriority(value: ReadonlyArray<string>, allowed: ReadonlyArray<string>): boolean {
  return Array.isArray(value) && value.length <= LANGUAGE_PRIORITY_LEVELS && value.every((item: string): boolean => allowed.includes(item));
}

/** Invalid entries become empty slots; the old single value migrates to the first level. */
function decodeLanguagePriority<T extends string>(value: Object | undefined, legacy: Object | undefined, allowed: ReadonlyArray<T>): Array<T> {
  if (Array.isArray(value)) {
    return (value as Array<Object>).slice(0, LANGUAGE_PRIORITY_LEVELS)
      .map((item: Object): T => allowed.includes(item as T) ? item as T : 'default' as T);
  }
  return allowed.includes(legacy as T) && legacy !== 'default' ? [legacy as T] : [];
}

export function isValidPreferences(settings: AppPreferences): boolean {
  const browse: BrowseLocation | undefined = settings.lastBrowse;
  const speed: number | undefined = settings.defaultSpeed;
  const step: number | undefined = settings.seekStepSeconds;
  const scale: number | undefined = settings.subtitleScalePercent;
  const delay: number | undefined = settings.subtitleDelayMs;
  // Schema 1 stays acceptable as input (older callers); encode always writes 2.
  return (settings.schemaVersion === 1 || settings.schemaVersion === PREFERENCES_SCHEMA_VERSION) &&
    (settings.defaultEngine === 'avplayer' || settings.defaultEngine === 'mpv') &&
    (settings.decodeMode === undefined || DECODE_MODES.includes(settings.decodeMode)) &&
    (settings.mpvGpuBackend === undefined || MPV_GPU_BACKENDS.includes(settings.mpvGpuBackend)) &&
    (settings.anime4kPreset === undefined || ANIME4K_PRESETS.includes(settings.anime4kPreset)) &&
    (settings.interpolationMode === undefined || INTERPOLATION_MODES.includes(settings.interpolationMode)) &&
    (settings.debandMode === undefined || DEBAND_MODES.includes(settings.debandMode)) &&
    (settings.sdrToHdrMode === undefined || SDR_TO_HDR_MODES.includes(settings.sdrToHdrMode)) &&
    (settings.toneMappingMode === undefined || TONE_MAPPING_MODES.includes(settings.toneMappingMode)) &&
    (settings.deinterlaceMode === undefined || DEINTERLACE_MODES.includes(settings.deinterlaceMode)) &&
    (settings.enhanceSessionOnly === undefined || typeof settings.enhanceSessionOnly === 'boolean') &&
    (settings.showStatsOverlay === undefined || typeof settings.showStatsOverlay === 'boolean') &&
    (settings.volumeBoostPercent === undefined || VOLUME_BOOST_OPTIONS.indexOf(settings.volumeBoostPercent) >= 0) &&
    (settings.nightMode === undefined || typeof settings.nightMode === 'boolean') &&
    (settings.audioEffectPreset === undefined || AUDIO_EFFECT_PRESETS.includes(settings.audioEffectPreset)) &&
    (settings.audioChannelMode === undefined || AUDIO_CHANNEL_MODES.includes(settings.audioChannelMode)) &&
    (settings.audioPitchCorrection === undefined || typeof settings.audioPitchCorrection === 'boolean') &&
    (settings.screenshotIncludeSubtitles === undefined || typeof settings.screenshotIncludeSubtitles === 'boolean') &&
    typeof settings.rememberPlaybackPosition === 'boolean' &&
    (settings.audioLanguagePriority === undefined || isLanguagePriority(settings.audioLanguagePriority, AUDIO_LANGUAGES)) &&
    (settings.subtitleLanguagePriority === undefined || isLanguagePriority(settings.subtitleLanguagePriority, SUBTITLE_LANGUAGES)) &&
    (settings.homeLayout === undefined || settings.homeLayout === 'list' ||
      settings.homeLayout === 'compact' || settings.homeLayout === 'grid' || settings.homeLayout === 'poster') &&
    (settings.sortField === undefined || settings.sortField === 'source' || settings.sortField === 'name' ||
      settings.sortField === 'type' || settings.sortField === 'recent' || settings.sortField === 'duration' ||
      settings.sortField === 'year') &&
    (settings.sortAscending === undefined || typeof settings.sortAscending === 'boolean') &&
    (settings.localFolders === undefined || settings.localFolders.every((folder: SavedLocalFolder): boolean =>
      folder.uri.length > 0 && folder.title.length > 0 && isSavedLocalFolderStatus(folder.status))) &&
    (browse === undefined || ((browse.kind === 'local' || browse.kind === 'server') &&
      typeof browse.rootId === 'string' && browse.rootId.length > 0 && typeof browse.path === 'string')) &&
    (settings.servers === undefined || settings.servers.every(isValidSavedServer)) &&
    (settings.autoPlayNext === undefined || typeof settings.autoPlayNext === 'boolean') &&
    (settings.backgroundPlayback === undefined || typeof settings.backgroundPlayback === 'boolean') &&
    (settings.posterWallEnabled === undefined || typeof settings.posterWallEnabled === 'boolean') &&
    (settings.posterLanguage === undefined || POSTER_LANGUAGES.includes(settings.posterLanguage)) &&
    (settings.posterDetailBackdrop === undefined || POSTER_DETAIL_BACKDROPS.includes(settings.posterDetailBackdrop)) &&
    (settings.tmdbApiBaseUrl === undefined ||
      (typeof settings.tmdbApiBaseUrl === 'string' && normalizeHttpsBase(settings.tmdbApiBaseUrl) !== undefined)) &&
    (settings.tmdbImageBaseUrl === undefined ||
      (typeof settings.tmdbImageBaseUrl === 'string' && normalizeHttpsBase(settings.tmdbImageBaseUrl) !== undefined)) &&
    (settings.mikanBaseUrl === undefined || sanitizeBtBaseUrl(settings.mikanBaseUrl, '') !== '') &&
    (settings.dmhyBaseUrl === undefined || sanitizeBtBaseUrl(settings.dmhyBaseUrl, '') !== '') &&
    (settings.btTrackerListUrl === undefined || sanitizeBtTrackerUrl(settings.btTrackerListUrl, '') !== '') &&
    (settings.btDefaultDownloadDirUri === undefined || typeof settings.btDefaultDownloadDirUri === 'string') &&
    (settings.btMaxConcurrentDownloads === undefined || BT_CONCURRENCY_OPTIONS.includes(settings.btMaxConcurrentDownloads)) &&
    (settings.btUploadLimitKbps === undefined || BT_UPLOAD_LIMIT_OPTIONS.includes(settings.btUploadLimitKbps)) &&
    (settings.btDownloadLimitKbps === undefined || BT_DOWNLOAD_LIMIT_OPTIONS.includes(settings.btDownloadLimitKbps)) &&
    (settings.btEnableDht === undefined || typeof settings.btEnableDht === 'boolean') &&
    (settings.btEnableLsd === undefined || typeof settings.btEnableLsd === 'boolean') &&
    (settings.btUseSystemProxy === undefined || typeof settings.btUseSystemProxy === 'boolean') &&
    (settings.btListenPort === undefined || isValidBtListenPort(settings.btListenPort)) &&
    (settings.btPrebufferMb === undefined || BT_PREBUFFER_OPTIONS.includes(settings.btPrebufferMb)) &&
    (settings.btStreamCacheLimitMb === undefined || BT_CACHE_LIMIT_OPTIONS.includes(settings.btStreamCacheLimitMb)) &&
    (settings.gesturesEnabled === undefined || typeof settings.gesturesEnabled === 'boolean') &&
    (settings.immersiveMaterialEnabled === undefined || typeof settings.immersiveMaterialEnabled === 'boolean') &&
    (settings.immersiveMaterialLevel === undefined || MATERIAL_LEVELS.indexOf(settings.immersiveMaterialLevel) >= 0) &&
    (settings.autoCheckUpdate === undefined || typeof settings.autoCheckUpdate === 'boolean') &&
    (settings.ignoredUpdateTag === undefined || typeof settings.ignoredUpdateTag === 'string') &&
    (speed === undefined || DEFAULT_SPEEDS.indexOf(speed) >= 0) &&
    (step === undefined || SEEK_STEPS.indexOf(step) >= 0) &&
    (settings.longPressSpeed === undefined || LONG_PRESS_SPEEDS.indexOf(settings.longPressSpeed) >= 0) &&
    (settings.networkBufferMb === undefined || NETWORK_BUFFER_OPTIONS.indexOf(settings.networkBufferMb) >= 0) &&
    (settings.autoLoadSubtitles === undefined || typeof settings.autoLoadSubtitles === 'boolean') &&
    (settings.subtitleCodepage === undefined || SUBTITLE_CODEPAGES.includes(settings.subtitleCodepage)) &&
    (scale === undefined || (Number.isInteger(scale) && scale >= 50 && scale <= 200)) &&
    (delay === undefined || (Number.isInteger(delay) && delay >= -60000 && delay <= 60000)) &&
    (settings.subtitleFontSize === undefined || (Number.isInteger(settings.subtitleFontSize) &&
      settings.subtitleFontSize >= SUBTITLE_FONT_SIZE_MIN && settings.subtitleFontSize <= SUBTITLE_FONT_SIZE_MAX)) &&
    (settings.subtitleBold === undefined || typeof settings.subtitleBold === 'boolean') &&
    (settings.subtitleAssOverride === undefined || typeof settings.subtitleAssOverride === 'boolean') &&
    (settings.subtitleColor === undefined || SUBTITLE_COLORS.includes(settings.subtitleColor)) &&
    (settings.subtitleBorderSize === undefined || (Number.isInteger(settings.subtitleBorderSize) &&
      settings.subtitleBorderSize >= 0 && settings.subtitleBorderSize <= 6)) &&
    (settings.subtitleBorderColor === undefined || SUBTITLE_BORDER_COLORS.includes(settings.subtitleBorderColor)) &&
    (settings.subtitleShadowOffset === undefined || (Number.isInteger(settings.subtitleShadowOffset) &&
      settings.subtitleShadowOffset >= 0 && settings.subtitleShadowOffset <= 6)) &&
    (settings.subtitleFontName === undefined || (typeof settings.subtitleFontName === 'string' && settings.subtitleFontName.length <= 128)) &&
    (settings.subtitleCustomFontFile === undefined || (typeof settings.subtitleCustomFontFile === 'string' && settings.subtitleCustomFontFile.length <= 128));
}

function cloneServers(servers: Array<SavedServer>): Array<SavedServer> {
  // Field-by-field copy: anything outside the model (a stray password) is dropped.
  return servers.map((s: SavedServer): SavedServer => ({
    id: s.id, name: s.name, protocol: getServerProtocol(s), scheme: s.scheme, host: s.host, port: s.port,
    path: s.path, username: s.username, authType: s.authType, share: s.share, domain: s.domain,
    ...(s.serverUserId !== undefined ? { serverUserId: s.serverUserId } : {}),
    ...(s.serverDeviceId !== undefined ? { serverDeviceId: s.serverDeviceId } : {}),
    ...(s.apiPrefix !== undefined ? { apiPrefix: s.apiPrefix } : {})
  }));
}

export function encodePreferences(settings: AppPreferences): string | undefined {
  if (!isValidPreferences(settings)) return undefined;
  const encoded: Record<string, Object> = {
    schemaVersion: PREFERENCES_SCHEMA_VERSION,
    defaultEngine: settings.defaultEngine,
    decodeMode: settings.decodeMode ?? 'auto',
    mpvGpuBackend: settings.mpvGpuBackend ?? 'opengl',
    anime4kPreset: settings.anime4kPreset ?? 'off',
    interpolationMode: settings.interpolationMode ?? 'off',
    debandMode: settings.debandMode ?? 'off',
    sdrToHdrMode: settings.sdrToHdrMode ?? 'off',
    toneMappingMode: settings.toneMappingMode ?? 'auto',
    deinterlaceMode: settings.deinterlaceMode ?? 'auto',
    enhanceSessionOnly: settings.enhanceSessionOnly ?? true,
    showStatsOverlay: settings.showStatsOverlay ?? false,
    volumeBoostPercent: settings.volumeBoostPercent ?? 100,
    nightMode: settings.nightMode ?? false,
    audioEffectPreset: settings.audioEffectPreset ?? 'off',
    audioChannelMode: settings.audioChannelMode ?? 'auto',
    audioPitchCorrection: settings.audioPitchCorrection ?? true,
    screenshotIncludeSubtitles: settings.screenshotIncludeSubtitles ?? false,
    rememberPlaybackPosition: settings.rememberPlaybackPosition,
    audioLanguagePriority: settings.audioLanguagePriority ?? [],
    subtitleLanguagePriority: settings.subtitleLanguagePriority ?? [],
    homeLayout: settings.homeLayout ?? DEFAULT_PREFERENCES.homeLayout,
    sortField: settings.sortField ?? DEFAULT_PREFERENCES.sortField,
    sortAscending: settings.sortAscending ?? DEFAULT_PREFERENCES.sortAscending,
    autoPlayNext: settings.autoPlayNext ?? DEFAULT_PREFERENCES.autoPlayNext,
    backgroundPlayback: settings.backgroundPlayback ?? false,
    posterWallEnabled: settings.posterWallEnabled ?? false,
    posterLanguage: settings.posterLanguage ?? 'zh-CN',
    posterDetailBackdrop: settings.posterDetailBackdrop ?? 'still',
    tmdbApiBaseUrl: settings.tmdbApiBaseUrl !== undefined
      ? (normalizeHttpsBase(settings.tmdbApiBaseUrl) ?? DEFAULT_TMDB_API_BASE) : DEFAULT_TMDB_API_BASE,
    tmdbImageBaseUrl: settings.tmdbImageBaseUrl !== undefined
      ? (normalizeHttpsBase(settings.tmdbImageBaseUrl) ?? DEFAULT_TMDB_IMAGE_BASE) : DEFAULT_TMDB_IMAGE_BASE,
    mikanBaseUrl: sanitizeBtBaseUrl(settings.mikanBaseUrl, DEFAULT_MIKAN_BASE_URL),
    dmhyBaseUrl: sanitizeBtBaseUrl(settings.dmhyBaseUrl, DEFAULT_DMHY_BASE_URL),
    btTrackerListUrl: sanitizeBtTrackerUrl(settings.btTrackerListUrl, DEFAULT_TRACKER_LIST_URL),
    btMaxConcurrentDownloads: settings.btMaxConcurrentDownloads ?? 2,
    btUploadLimitKbps: settings.btUploadLimitKbps ?? 512,
    btDownloadLimitKbps: settings.btDownloadLimitKbps ?? 0,
    btEnableDht: settings.btEnableDht ?? true,
    btEnableLsd: settings.btEnableLsd ?? true,
    btUseSystemProxy: settings.btUseSystemProxy ?? false,
    btListenPort: normalizeBtListenPort(settings.btListenPort),
    btPrebufferMb: settings.btPrebufferMb ?? 2,
    btStreamCacheLimitMb: settings.btStreamCacheLimitMb ?? 2048,
    defaultSpeed: settings.defaultSpeed ?? DEFAULT_PREFERENCES.defaultSpeed,
    seekStepSeconds: settings.seekStepSeconds ?? DEFAULT_PREFERENCES.seekStepSeconds,
    longPressSpeed: settings.longPressSpeed ?? DEFAULT_PREFERENCES.longPressSpeed,
    networkBufferMb: settings.networkBufferMb ?? NETWORK_BUFFER_DEFAULT_MB,
    autoLoadSubtitles: settings.autoLoadSubtitles ?? DEFAULT_PREFERENCES.autoLoadSubtitles,
    subtitleCodepage: settings.subtitleCodepage ?? 'auto',
    subtitleScalePercent: settings.subtitleScalePercent ?? DEFAULT_PREFERENCES.subtitleScalePercent,
    subtitleDelayMs: settings.subtitleDelayMs ?? DEFAULT_PREFERENCES.subtitleDelayMs,
    subtitleFontSize: settings.subtitleFontSize ?? DEFAULT_PREFERENCES.subtitleFontSize,
    subtitleBold: settings.subtitleBold ?? DEFAULT_PREFERENCES.subtitleBold,
    subtitleAssOverride: settings.subtitleAssOverride ?? DEFAULT_PREFERENCES.subtitleAssOverride,
    subtitleColor: settings.subtitleColor ?? DEFAULT_PREFERENCES.subtitleColor,
    subtitleBorderSize: settings.subtitleBorderSize ?? DEFAULT_PREFERENCES.subtitleBorderSize,
    subtitleBorderColor: settings.subtitleBorderColor ?? DEFAULT_PREFERENCES.subtitleBorderColor,
    subtitleShadowOffset: settings.subtitleShadowOffset ?? DEFAULT_PREFERENCES.subtitleShadowOffset,
    subtitleFontName: settings.subtitleFontName ?? '',
    subtitleCustomFontFile: settings.subtitleCustomFontFile ?? '',
    gesturesEnabled: settings.gesturesEnabled ?? DEFAULT_PREFERENCES.gesturesEnabled,
    immersiveMaterialEnabled: settings.immersiveMaterialEnabled ?? DEFAULT_PREFERENCES.immersiveMaterialEnabled,
    immersiveMaterialLevel: settings.immersiveMaterialLevel ?? DEFAULT_PREFERENCES.immersiveMaterialLevel,
    autoCheckUpdate: settings.autoCheckUpdate ?? DEFAULT_PREFERENCES.autoCheckUpdate,
    ignoredUpdateTag: settings.ignoredUpdateTag ?? ''
  };
  if (settings.localFolders !== undefined) encoded['localFolders'] = cloneSavedLocalFolders(settings.localFolders);
  if (settings.btDefaultDownloadDirUri !== undefined) encoded['btDefaultDownloadDirUri'] = settings.btDefaultDownloadDirUri;
  if (settings.lastBrowse !== undefined) {
    encoded['lastBrowse'] = { kind: settings.lastBrowse.kind, rootId: settings.lastBrowse.rootId, path: settings.lastBrowse.path };
  }
  if (settings.servers !== undefined) encoded['servers'] = cloneServers(settings.servers);
  if (settings.folderTracks !== undefined) encoded['folderTracks'] = settings.folderTracks;
  if (settings.introOutros !== undefined) encoded['introOutros'] = settings.introOutros;
  return JSON.stringify(encoded);
}

/**
 * Tolerant decode: only unparsable JSON, a non-object, an unknown schemaVersion or invalid required fields
 * are 'invalid'. Malformed optional parts are dropped or defaulted so user data (folders, servers) survives.
 */
export function decodePreferences(raw: string): PreferencesDecodeResult {
  if (raw.length === 0) return { status: 'empty', settings: DEFAULT_PREFERENCES };
  try {
    const value: Object = JSON.parse(raw) as Object;
    if (value === null || typeof value !== 'object' || Array.isArray(value)) {
      return { status: 'invalid', settings: DEFAULT_PREFERENCES };
    }
    const data: Record<string, Object> = value as Record<string, Object>;
    if ((data['schemaVersion'] !== 1 && data['schemaVersion'] !== PREFERENCES_SCHEMA_VERSION) ||
      (data['defaultEngine'] !== 'avplayer' && data['defaultEngine'] !== 'mpv') ||
      typeof data['rememberPlaybackPosition'] !== 'boolean') {
      return { status: 'invalid', settings: DEFAULT_PREFERENCES };
    }
    const layout: Object = data['homeLayout'];
    const field: Object = data['sortField'];
    const decodeMode: DecodeMode = data['decodeMode'] as DecodeMode;
    const mpvGpuBackend: MpvGpuBackend = data['mpvGpuBackend'] as MpvGpuBackend;
    const rawAnime4k: Object = data['anime4kPreset'];
    const anime4kPreset: Anime4kPreset = ANIME4K_PRESETS.includes(rawAnime4k as Anime4kPreset)
      ? rawAnime4k as Anime4kPreset
      : (rawAnime4k === 'artcnn' ? 'soft' : 'off');
    const interpolationMode: string | undefined = data['interpolationMode'] as string | undefined;
    const debandMode: DebandMode = data['debandMode'] as DebandMode;
    const sdrToHdrMode: SdrToHdrMode = data['sdrToHdrMode'] as SdrToHdrMode;
    const toneMappingMode: ToneMappingMode = data['toneMappingMode'] as ToneMappingMode;
    const deinterlaceMode: DeinterlaceMode = data['deinterlaceMode'] as DeinterlaceMode;
    const subtitleCodepage: SubtitleCodepage = data['subtitleCodepage'] as SubtitleCodepage;
    const audioEffectPreset: AudioEffectPreset = data['audioEffectPreset'] as AudioEffectPreset;
    const audioChannelMode: AudioChannelMode = data['audioChannelMode'] as AudioChannelMode;
    const settings: AppPreferences = {
      schemaVersion: PREFERENCES_SCHEMA_VERSION,
      defaultEngine: data['defaultEngine'] as DefaultEngine,
      decodeMode: DECODE_MODES.includes(decodeMode) ? decodeMode : 'auto',
      mpvGpuBackend: MPV_GPU_BACKENDS.includes(mpvGpuBackend) ? mpvGpuBackend : 'opengl',
      anime4kPreset,
      interpolationMode: interpolationMode === undefined ? (data['interpolationEnabled'] === true ? 'on' : 'off') :
        // Old tiers (x2/x4/unlimited) all mean on.
        (['on', 'x2', 'x4', 'unlimited'].includes(interpolationMode) ? 'on' : 'off'),
      debandMode: DEBAND_MODES.includes(debandMode) ? debandMode : 'off',
      sdrToHdrMode: SDR_TO_HDR_MODES.includes(sdrToHdrMode) ? sdrToHdrMode : 'off',
      toneMappingMode: TONE_MAPPING_MODES.includes(toneMappingMode) ? toneMappingMode : 'auto',
      deinterlaceMode: DEINTERLACE_MODES.includes(deinterlaceMode) ? deinterlaceMode : 'auto',
      enhanceSessionOnly: typeof data['enhanceSessionOnly'] === 'boolean' ? data['enhanceSessionOnly'] as boolean : true,
      showStatsOverlay: typeof data['showStatsOverlay'] === 'boolean' ? data['showStatsOverlay'] as boolean : false,
      volumeBoostPercent: pick(data['volumeBoostPercent'], VOLUME_BOOST_OPTIONS, 100),
      nightMode: typeof data['nightMode'] === 'boolean' ? data['nightMode'] as boolean : false,
      audioEffectPreset: AUDIO_EFFECT_PRESETS.includes(audioEffectPreset) ? audioEffectPreset : 'off',
      audioChannelMode: AUDIO_CHANNEL_MODES.includes(audioChannelMode) ? audioChannelMode : 'auto',
      audioPitchCorrection: typeof data['audioPitchCorrection'] === 'boolean' ? data['audioPitchCorrection'] as boolean : true,
      screenshotIncludeSubtitles: typeof data['screenshotIncludeSubtitles'] === 'boolean' ? data['screenshotIncludeSubtitles'] as boolean : false,
      rememberPlaybackPosition: data['rememberPlaybackPosition'] as boolean,
      audioLanguagePriority: decodeLanguagePriority(data['audioLanguagePriority'], data['preferredAudioLanguage'], AUDIO_LANGUAGES),
      subtitleLanguagePriority: decodeLanguagePriority(data['subtitleLanguagePriority'], data['preferredSubtitleLanguage'], SUBTITLE_LANGUAGES),
      homeLayout: layout === 'list' || layout === 'compact' || layout === 'grid' || layout === 'poster' ? layout as HomeLayout : DEFAULT_PREFERENCES.homeLayout,
      sortField: field === 'source' || field === 'name' || field === 'type' || field === 'recent' || field === 'duration' || field === 'year'
        ? field as HomeSortField : DEFAULT_PREFERENCES.sortField,
      sortAscending: typeof data['sortAscending'] === 'boolean' ? data['sortAscending'] as boolean : DEFAULT_PREFERENCES.sortAscending,
      autoPlayNext: typeof data['autoPlayNext'] === 'boolean' ? data['autoPlayNext'] as boolean : DEFAULT_PREFERENCES.autoPlayNext,
      backgroundPlayback: data['backgroundPlayback'] === true,
      posterWallEnabled: data['posterWallEnabled'] === true,
      posterLanguage: data['posterLanguage'] === 'en-US' ? 'en-US' : 'zh-CN',
      posterDetailBackdrop: data['posterDetailBackdrop'] === 'poster' ? 'poster' : 'still',
      tmdbApiBaseUrl: decodeHttpsBase(data['tmdbApiBaseUrl'], DEFAULT_TMDB_API_BASE),
      tmdbImageBaseUrl: decodeHttpsBase(data['tmdbImageBaseUrl'], DEFAULT_TMDB_IMAGE_BASE),
      defaultSpeed: pick(data['defaultSpeed'], DEFAULT_SPEEDS, DEFAULT_PREFERENCES.defaultSpeed),
      mikanBaseUrl: sanitizeBtBaseUrl(data['mikanBaseUrl'] as string | undefined, DEFAULT_MIKAN_BASE_URL),
      dmhyBaseUrl: sanitizeBtBaseUrl(data['dmhyBaseUrl'] as string | undefined, DEFAULT_DMHY_BASE_URL),
      btTrackerListUrl: sanitizeBtTrackerUrl(data['btTrackerListUrl'] as string | undefined, DEFAULT_TRACKER_LIST_URL),
      btMaxConcurrentDownloads: pick(data['btMaxConcurrentDownloads'], BT_CONCURRENCY_OPTIONS, 2),
      btUploadLimitKbps: pick(data['btUploadLimitKbps'], BT_UPLOAD_LIMIT_OPTIONS, 512),
      btDownloadLimitKbps: pick(data['btDownloadLimitKbps'], BT_DOWNLOAD_LIMIT_OPTIONS, 0),
      btEnableDht: typeof data['btEnableDht'] === 'boolean' ? data['btEnableDht'] as boolean : true,
      btEnableLsd: typeof data['btEnableLsd'] === 'boolean' ? data['btEnableLsd'] as boolean : true,
      btUseSystemProxy: typeof data['btUseSystemProxy'] === 'boolean' ? data['btUseSystemProxy'] as boolean : false,
      btListenPort: normalizeBtListenPort(data['btListenPort']),
      btPrebufferMb: pick(data['btPrebufferMb'], BT_PREBUFFER_OPTIONS, 2),
      btStreamCacheLimitMb: pick(data['btStreamCacheLimitMb'], BT_CACHE_LIMIT_OPTIONS, 2048),
      seekStepSeconds: pick(data['seekStepSeconds'], SEEK_STEPS, DEFAULT_PREFERENCES.seekStepSeconds),
      longPressSpeed: pick(data['longPressSpeed'], LONG_PRESS_SPEEDS, 2.0),
      networkBufferMb: pick(data['networkBufferMb'], NETWORK_BUFFER_OPTIONS, NETWORK_BUFFER_DEFAULT_MB) as NetworkBufferOption,
      autoLoadSubtitles: typeof data['autoLoadSubtitles'] === 'boolean' ? data['autoLoadSubtitles'] as boolean : true,
      subtitleCodepage: SUBTITLE_CODEPAGES.includes(subtitleCodepage) ? subtitleCodepage : 'auto',
      subtitleScalePercent: inRange(data['subtitleScalePercent'], 50, 200, DEFAULT_PREFERENCES.subtitleScalePercent),
      subtitleDelayMs: inRange(data['subtitleDelayMs'], -60000, 60000, DEFAULT_PREFERENCES.subtitleDelayMs),
      subtitleFontSize: inRange(data['subtitleFontSize'], SUBTITLE_FONT_SIZE_MIN, SUBTITLE_FONT_SIZE_MAX, SUBTITLE_FONT_SIZE_DEFAULT),
      subtitleBold: typeof data['subtitleBold'] === 'boolean' ? data['subtitleBold'] as boolean : false,
      subtitleAssOverride: typeof data['subtitleAssOverride'] === 'boolean' ? data['subtitleAssOverride'] as boolean : false,
      subtitleColor: typeof data['subtitleColor'] === 'string' && SUBTITLE_COLORS.includes(data['subtitleColor'] as string)
        ? data['subtitleColor'] as string : '#FFFFFF',
      subtitleBorderSize: inRange(data['subtitleBorderSize'], 0, 6, 2),
      subtitleBorderColor: typeof data['subtitleBorderColor'] === 'string' && SUBTITLE_BORDER_COLORS.includes(data['subtitleBorderColor'] as string)
        ? data['subtitleBorderColor'] as string : '#000000',
      subtitleShadowOffset: inRange(data['subtitleShadowOffset'], 0, 6, 1),
      subtitleFontName: typeof data['subtitleFontName'] === 'string' && (data['subtitleFontName'] as string).length <= 128
        ? data['subtitleFontName'] as string : '',
      subtitleCustomFontFile: typeof data['subtitleCustomFontFile'] === 'string' && (data['subtitleCustomFontFile'] as string).length <= 128
        ? data['subtitleCustomFontFile'] as string : '',
      gesturesEnabled: typeof data['gesturesEnabled'] === 'boolean' ? data['gesturesEnabled'] as boolean : DEFAULT_PREFERENCES.gesturesEnabled,
      immersiveMaterialEnabled: typeof data['immersiveMaterialEnabled'] === 'boolean'
        ? data['immersiveMaterialEnabled'] as boolean : DEFAULT_PREFERENCES.immersiveMaterialEnabled,
      immersiveMaterialLevel: typeof data['immersiveMaterialLevel'] === 'string' &&
        MATERIAL_LEVELS.indexOf(data['immersiveMaterialLevel'] as MaterialLevelOption) >= 0
        ? data['immersiveMaterialLevel'] as MaterialLevelOption : DEFAULT_PREFERENCES.immersiveMaterialLevel,
      autoCheckUpdate: typeof data['autoCheckUpdate'] === 'boolean'
        ? data['autoCheckUpdate'] as boolean : DEFAULT_PREFERENCES.autoCheckUpdate,
      ignoredUpdateTag: typeof data['ignoredUpdateTag'] === 'string' ? data['ignoredUpdateTag'] as string : ''
    };
    const folders: Array<SavedLocalFolder> = Array.isArray(data['localFolders'])
      ? cloneSavedLocalFolders((data['localFolders'] as Array<Object>).filter(isLocalFolderShape) as Array<SavedLocalFolder>)
      : [];
    const servers: Array<SavedServer> = Array.isArray(data['servers'])
      ? cloneServers((data['servers'] as Array<Object>).filter(isServerShape) as Array<SavedServer>)
      : [];
    const rawBrowse: Object = data['lastBrowse'];
    const folderTracks: Array<FolderTrackEntry> | undefined = decodeFolderTracks(data['folderTracks']);
    const introOutros: Array<IntroOutroEntry> | undefined = decodeIntroOutros(data['introOutros']);
    const result: AppPreferences = {
      ...settings,
      ...(typeof data['btDefaultDownloadDirUri'] === 'string' ? { btDefaultDownloadDirUri: data['btDefaultDownloadDirUri'] as string } : {}),
      ...(Array.isArray(data['localFolders']) ? { localFolders: folders } : {}),
      ...(Array.isArray(data['servers']) ? { servers } : {}),
      ...(folderTracks !== undefined ? { folderTracks } : {}),
      ...(introOutros !== undefined ? { introOutros } : {}),
      ...(isBrowseShape(rawBrowse) ? { lastBrowse: cloneBrowse(rawBrowse as BrowseLocation) } : {})
    };
    return isValidPreferences(result)
      ? { status: 'valid', settings: result }
      : { status: 'invalid', settings: DEFAULT_PREFERENCES };
  } catch (_) {
    return { status: 'invalid', settings: DEFAULT_PREFERENCES };
  }
}

function pick(value: Object | undefined, allowed: ReadonlyArray<number>, fallback: number): number {
  return typeof value === 'number' && allowed.indexOf(value) >= 0 ? value : fallback;
}

function inRange(value: Object | undefined, min: number, max: number, fallback: number): number {
  return typeof value === 'number' && Number.isInteger(value) && value >= min && value <= max ? value : fallback;
}

function decodeHttpsBase(value: Object | undefined, fallback: string): string {
  return typeof value === 'string' ? (normalizeHttpsBase(value) ?? fallback) : fallback;
}

function cloneBrowse(b: BrowseLocation): BrowseLocation {
  return { kind: b.kind, rootId: b.rootId, path: b.path };
}

function isLocalFolderShape(item: Object): boolean {
  if (item === null || typeof item !== 'object' || Array.isArray(item)) return false;
  const folder: Record<string, Object> = item as Record<string, Object>;
  return hasOnlyKeys(folder, ['uri', 'title', 'status']) &&
    typeof folder['uri'] === 'string' && (folder['uri'] as string).length > 0 &&
    typeof folder['title'] === 'string' && (folder['title'] as string).length > 0 &&
    isSavedLocalFolderStatus(folder['status']);
}

function isServerShape(item: Object): boolean {
  // Unknown keys (e.g. a password) drop the entry.
  return item !== null && typeof item === 'object' && !Array.isArray(item) &&
    hasOnlyKeys(item as Record<string, Object>, SAVED_SERVER_KEYS) && isValidSavedServer(item as SavedServer);
}

function isBrowseShape(value: Object): boolean {
  if (value === null || typeof value !== 'object' || Array.isArray(value)) return false;
  const b: Record<string, Object> = value as Record<string, Object>;
  return hasOnlyKeys(b, ['kind', 'rootId', 'path']) && (b['kind'] === 'local' || b['kind'] === 'server') &&
    typeof b['rootId'] === 'string' && (b['rootId'] as string).length > 0 && typeof b['path'] === 'string';
}

export interface PreferencesPatch {
  readonly defaultEngine?: DefaultEngine;
  readonly decodeMode?: DecodeMode;
  readonly mpvGpuBackend?: MpvGpuBackend;
  readonly anime4kPreset?: Anime4kPreset;
  readonly interpolationMode?: InterpolationMode;
  readonly debandMode?: DebandMode;
  readonly sdrToHdrMode?: SdrToHdrMode;
  readonly toneMappingMode?: ToneMappingMode;
  readonly deinterlaceMode?: DeinterlaceMode;
  readonly enhanceSessionOnly?: boolean;
  readonly showStatsOverlay?: boolean;
  readonly volumeBoostPercent?: number;
  readonly nightMode?: boolean;
  readonly audioEffectPreset?: AudioEffectPreset;
  readonly audioChannelMode?: AudioChannelMode;
  readonly audioPitchCorrection?: boolean;
  readonly screenshotIncludeSubtitles?: boolean;
  readonly rememberPlaybackPosition?: boolean;
  readonly audioLanguagePriority?: Array<AudioLanguagePreference>;
  readonly subtitleLanguagePriority?: Array<SubtitleLanguagePreference>;
  readonly homeLayout?: HomeLayout;
  readonly sortField?: HomeSortField;
  readonly sortAscending?: boolean;
  readonly localFolders?: Array<SavedLocalFolder>;
  readonly lastBrowse?: BrowseLocation;
  readonly servers?: Array<SavedServer>;
  readonly folderTracks?: Array<FolderTrackEntry>;
  /** Per-folder intro/outro lengths keyed by folderKey() hash. */
  readonly introOutros?: Array<IntroOutroEntry>;
  readonly autoPlayNext?: boolean;
  readonly backgroundPlayback?: boolean;
  readonly posterWallEnabled?: boolean;
  readonly posterLanguage?: PosterLanguage;
  readonly posterDetailBackdrop?: PosterDetailBackdropMode;
  readonly tmdbApiBaseUrl?: string;
  readonly tmdbImageBaseUrl?: string;
  readonly mikanBaseUrl?: string;
  readonly dmhyBaseUrl?: string;
  readonly btTrackerListUrl?: string;
  readonly btDefaultDownloadDirUri?: string;
  readonly btMaxConcurrentDownloads?: number;
  readonly btUploadLimitKbps?: number;
  readonly btDownloadLimitKbps?: number;
  readonly btEnableDht?: boolean;
  readonly btEnableLsd?: boolean;
  readonly btUseSystemProxy?: boolean;
  readonly btListenPort?: number;
  readonly btPrebufferMb?: number;
  readonly btStreamCacheLimitMb?: number;
  readonly defaultSpeed?: number;
  readonly seekStepSeconds?: number;
  readonly longPressSpeed?: number;
  readonly networkBufferMb?: NetworkBufferOption;
  readonly autoLoadSubtitles?: boolean;
  readonly subtitleCodepage?: SubtitleCodepage;
  readonly subtitleScalePercent?: number;
  readonly subtitleDelayMs?: number;
  readonly subtitleFontSize?: number;
  readonly subtitleBold?: boolean;
  readonly subtitleAssOverride?: boolean;
  readonly subtitleColor?: string;
  readonly subtitleBorderSize?: number;
  readonly subtitleBorderColor?: string;
  readonly subtitleShadowOffset?: number;
  readonly subtitleFontName?: string;
  readonly subtitleCustomFontFile?: string;
  readonly gesturesEnabled?: boolean;
  readonly immersiveMaterialEnabled?: boolean;
  readonly immersiveMaterialLevel?: MaterialLevelOption;
  readonly autoCheckUpdate?: boolean;
  readonly ignoredUpdateTag?: string;
}

// ArkTS has no object spread. A patch cannot clear an optional field to undefined (acceptable for now).
export function withPreferences(s: AppPreferences, patch: PreferencesPatch): AppPreferences {
  return {
    schemaVersion: s.schemaVersion,
    defaultEngine: patch.defaultEngine !== undefined ? patch.defaultEngine : s.defaultEngine,
    decodeMode: patch.decodeMode ?? s.decodeMode,
    mpvGpuBackend: patch.mpvGpuBackend ?? s.mpvGpuBackend,
    anime4kPreset: patch.anime4kPreset ?? s.anime4kPreset,
    interpolationMode: patch.interpolationMode ?? s.interpolationMode,
    debandMode: patch.debandMode ?? s.debandMode,
    sdrToHdrMode: patch.sdrToHdrMode ?? s.sdrToHdrMode,
    toneMappingMode: patch.toneMappingMode ?? s.toneMappingMode,
    deinterlaceMode: patch.deinterlaceMode ?? s.deinterlaceMode,
    enhanceSessionOnly: patch.enhanceSessionOnly !== undefined ? patch.enhanceSessionOnly : s.enhanceSessionOnly,
    showStatsOverlay: patch.showStatsOverlay !== undefined ? patch.showStatsOverlay : s.showStatsOverlay,
    volumeBoostPercent: patch.volumeBoostPercent ?? s.volumeBoostPercent,
    nightMode: patch.nightMode !== undefined ? patch.nightMode : s.nightMode,
    audioEffectPreset: patch.audioEffectPreset ?? s.audioEffectPreset,
    audioChannelMode: patch.audioChannelMode ?? s.audioChannelMode,
    audioPitchCorrection: patch.audioPitchCorrection !== undefined ? patch.audioPitchCorrection : s.audioPitchCorrection,
    screenshotIncludeSubtitles: patch.screenshotIncludeSubtitles !== undefined ? patch.screenshotIncludeSubtitles : s.screenshotIncludeSubtitles,
    rememberPlaybackPosition: patch.rememberPlaybackPosition !== undefined ? patch.rememberPlaybackPosition : s.rememberPlaybackPosition,
    audioLanguagePriority: patch.audioLanguagePriority ?? s.audioLanguagePriority,
    subtitleLanguagePriority: patch.subtitleLanguagePriority ?? s.subtitleLanguagePriority,
    homeLayout: patch.homeLayout !== undefined ? patch.homeLayout : s.homeLayout,
    sortField: patch.sortField !== undefined ? patch.sortField : s.sortField,
    sortAscending: patch.sortAscending !== undefined ? patch.sortAscending : s.sortAscending,
    localFolders: patch.localFolders !== undefined ? patch.localFolders : s.localFolders,
    lastBrowse: patch.lastBrowse !== undefined ? patch.lastBrowse : s.lastBrowse,
    servers: patch.servers !== undefined ? patch.servers : s.servers,
    folderTracks: patch.folderTracks !== undefined ? patch.folderTracks : s.folderTracks,
    introOutros: patch.introOutros !== undefined ? patch.introOutros : s.introOutros,
    autoPlayNext: patch.autoPlayNext !== undefined ? patch.autoPlayNext : s.autoPlayNext,
    backgroundPlayback: patch.backgroundPlayback ?? s.backgroundPlayback,
    posterWallEnabled: patch.posterWallEnabled ?? s.posterWallEnabled,
    posterLanguage: patch.posterLanguage ?? s.posterLanguage,
    posterDetailBackdrop: patch.posterDetailBackdrop ?? s.posterDetailBackdrop,
    tmdbApiBaseUrl: patch.tmdbApiBaseUrl ?? s.tmdbApiBaseUrl,
    tmdbImageBaseUrl: patch.tmdbImageBaseUrl ?? s.tmdbImageBaseUrl,
    mikanBaseUrl: patch.mikanBaseUrl ?? s.mikanBaseUrl,
    dmhyBaseUrl: patch.dmhyBaseUrl ?? s.dmhyBaseUrl,
    btTrackerListUrl: patch.btTrackerListUrl ?? s.btTrackerListUrl,
    btDefaultDownloadDirUri: patch.btDefaultDownloadDirUri ?? s.btDefaultDownloadDirUri,
    btMaxConcurrentDownloads: patch.btMaxConcurrentDownloads ?? s.btMaxConcurrentDownloads,
    btUploadLimitKbps: patch.btUploadLimitKbps ?? s.btUploadLimitKbps,
    btDownloadLimitKbps: patch.btDownloadLimitKbps ?? s.btDownloadLimitKbps,
    btEnableDht: patch.btEnableDht ?? s.btEnableDht,
    btEnableLsd: patch.btEnableLsd ?? s.btEnableLsd,
    btUseSystemProxy: patch.btUseSystemProxy ?? s.btUseSystemProxy,
    btListenPort: patch.btListenPort ?? s.btListenPort,
    btPrebufferMb: patch.btPrebufferMb ?? s.btPrebufferMb,
    btStreamCacheLimitMb: patch.btStreamCacheLimitMb ?? s.btStreamCacheLimitMb,
    defaultSpeed: patch.defaultSpeed !== undefined ? patch.defaultSpeed : s.defaultSpeed,
    seekStepSeconds: patch.seekStepSeconds !== undefined ? patch.seekStepSeconds : s.seekStepSeconds,
    longPressSpeed: patch.longPressSpeed !== undefined ? patch.longPressSpeed : s.longPressSpeed,
    networkBufferMb: patch.networkBufferMb !== undefined ? patch.networkBufferMb : s.networkBufferMb,
    autoLoadSubtitles: patch.autoLoadSubtitles !== undefined ? patch.autoLoadSubtitles : s.autoLoadSubtitles,
    subtitleCodepage: patch.subtitleCodepage ?? s.subtitleCodepage,
    subtitleScalePercent: patch.subtitleScalePercent !== undefined ? patch.subtitleScalePercent : s.subtitleScalePercent,
    subtitleDelayMs: patch.subtitleDelayMs !== undefined ? patch.subtitleDelayMs : s.subtitleDelayMs,
    subtitleFontSize: patch.subtitleFontSize !== undefined ? patch.subtitleFontSize : s.subtitleFontSize,
    subtitleBold: patch.subtitleBold !== undefined ? patch.subtitleBold : s.subtitleBold,
    subtitleAssOverride: patch.subtitleAssOverride !== undefined ? patch.subtitleAssOverride : s.subtitleAssOverride,
    subtitleColor: patch.subtitleColor !== undefined ? patch.subtitleColor : s.subtitleColor,
    subtitleBorderSize: patch.subtitleBorderSize !== undefined ? patch.subtitleBorderSize : s.subtitleBorderSize,
    subtitleBorderColor: patch.subtitleBorderColor !== undefined ? patch.subtitleBorderColor : s.subtitleBorderColor,
    subtitleShadowOffset: patch.subtitleShadowOffset !== undefined ? patch.subtitleShadowOffset : s.subtitleShadowOffset,
    subtitleFontName: patch.subtitleFontName !== undefined ? patch.subtitleFontName : s.subtitleFontName,
    subtitleCustomFontFile: patch.subtitleCustomFontFile !== undefined ? patch.subtitleCustomFontFile : s.subtitleCustomFontFile,
    gesturesEnabled: patch.gesturesEnabled !== undefined ? patch.gesturesEnabled : s.gesturesEnabled,
    immersiveMaterialEnabled: patch.immersiveMaterialEnabled !== undefined ? patch.immersiveMaterialEnabled : s.immersiveMaterialEnabled,
    immersiveMaterialLevel: patch.immersiveMaterialLevel !== undefined ? patch.immersiveMaterialLevel : s.immersiveMaterialLevel,
    autoCheckUpdate: patch.autoCheckUpdate !== undefined ? patch.autoCheckUpdate : s.autoCheckUpdate,
    ignoredUpdateTag: patch.ignoredUpdateTag !== undefined ? patch.ignoredUpdateTag : s.ignoredUpdateTag
  };
}
