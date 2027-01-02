import { SettingsChoice } from './rows/NativeSettingsRows';
import { SheetDialog } from '../SheetDialog';
import { PlaybackSettingsPage } from './pages/PlaybackSettingsPage';
import { PictureSettingsPage } from './pages/PictureSettingsPage';
import { SubtitlesSettingsPage } from './pages/SubtitlesSettingsPage';
import { PosterSettingsPage } from './pages/PosterSettingsPage';
import { StorageSettingsPage } from './pages/StorageSettingsPage';
import { AboutSettingsPage } from './pages/AboutSettingsPage';
import { BtSettingsPage } from './pages/BtSettingsPage';
import { DEFAULT_TRACKER_LIST_URL } from '../../media/TrackerListModel';
import { common } from '@kit.AbilityKit';
import { fileIo as fs, picker } from '@kit.CoreFileKit';
import { promptAction } from '@kit.ArkUI';
import { notifyPlaybackHistoryChanged, PlaybackHistoryStore } from '../../data/PlaybackHistory';
import { BtProgressStore } from '../../data/BtProgressStore';
import { NetworkProgressStore } from '../../data/NetworkProgressStore';
import { VodProgressStore } from '../../data/VodProgressStore';
import { PreferencesStore } from '../../data/Preferences';
import type { PlaybackHistorySaveResult } from '../../data/PlaybackHistory';
import { Tokens } from '../../theme/Tokens';
import { clearThumbnailCache } from '../../media/MediaInfoProbe';
import { btStreamCacheBytes, trimBtStreamCache } from '../../media/BtStreamSession';
import { PosterCache } from '../../data/PosterCache';
import { MediaServerImageCache } from '../../media/MediaServerImageCache';
import { clearRatingsCache } from '../../data/RatingCache';
import { PosterLayoutCache } from '../../data/PosterLayoutCache';
import { MediaLibraryIndex } from '../../data/MediaLibraryIndex';
import { PosterMatchStore } from '../../data/PosterMatchStore';
import { TmdbDetailCache } from '../../data/TmdbDetailCache';
import { clearTmdbKey, loadTmdbKey, saveTmdbKey } from '../../data/TmdbKey';
import { TmdbClient } from '../../media/TmdbClient';
import { DEFAULT_TMDB_API_BASE, DEFAULT_TMDB_IMAGE_BASE, FALLBACK_TMDB_API_BASE, TmdbTestResult, formatCacheSize } from '../../media/TmdbModel';
import { TmdbKeyDialog } from './TmdbKeyDialog';
import { TmdbUrlDialog, TmdbUrlPreset } from './TmdbUrlDialog';
import { showAppUpdateDialog } from './AppUpdateDialog';
import { GITHUB_REPO_URL, UpdateCheckResult } from '../../data/AppUpdateModel';
import { fetchLatestRelease, openExternalUrl } from '../../media/AppUpdateService';
import { clearDiagnosticEvents, currentDiagnosticCorrelationId } from '../../diagnostics/DiagnosticLog';
import {
  ANIME4K_PRESETS,
  AUDIO_CHANNEL_MODES,
  AUDIO_EFFECT_PRESETS,
  AUDIO_LANGUAGES,
  DEBAND_MODES,
  SDR_TO_HDR_MODES,
  DEFAULT_PREFERENCES,
  DEINTERLACE_MODES,
  POSTER_DETAIL_BACKDROPS,
  POSTER_LANGUAGES,
  DECODE_MODES,
  MPV_GPU_BACKENDS,
  LONG_PRESS_SPEEDS,
  NETWORK_BUFFER_DEFAULT_MB,
  NETWORK_BUFFER_OPTIONS,
  SUBTITLE_CODEPAGES,
  SUBTITLE_FONT_SIZE_DEFAULT,
  SUBTITLE_LANGUAGES,
  TONE_MAPPING_MODES,
  VOLUME_BOOST_OPTIONS,
  withPreferences
} from '../../data/PreferencesModel';
import { PLAYBACK_SPEEDS } from '../../player/PlayerUiModel';
import { clearSubtitleFonts, importSubtitleFontWithFamily } from '../../player/SubtitleFontFiles';
import type {
  Anime4kPreset,
  AppPreferences,
  AudioChannelMode,
  AudioEffectPreset,
  AudioLanguagePreference,
  DebandMode,
  SdrToHdrMode,
  DecodeMode,
  DefaultEngine,
  DeinterlaceMode,
  MpvGpuBackend,
  NetworkBufferOption,
  PreferencesPatch,
  SubtitleCodepage,
  SubtitleLanguagePreference,
  ToneMappingMode
} from '../../data/PreferencesModel';

const ENGINES: DefaultEngine[] = ['avplayer', 'mpv'];
const SEEK_STEPS: number[] = [5, 10, 15, 30];
const TMDB_API_PRESETS: ReadonlyArray<TmdbUrlPreset> = [
  { label: '官方默认', url: DEFAULT_TMDB_API_BASE },
  { label: '官方备选', url: FALLBACK_TMDB_API_BASE }
];
const TMDB_IMAGE_PRESETS: ReadonlyArray<TmdbUrlPreset> = [
  { label: '官方默认', url: DEFAULT_TMDB_IMAGE_BASE }
];

function levelIndex(list: ReadonlyArray<string> | undefined, level: number, all: ReadonlyArray<string>): number {
  const i: number = all.indexOf(list?.[level] ?? 'default');
  return i >= 0 ? i : 0;
}

function trimmedPriority(list: ReadonlyArray<string>): string {
  return list.join(',').replace(/(,default)+$/, '').replace(/^default$/, '');
}

/** Trailing empty slots do not count as a change. */
function samePriority(a: ReadonlyArray<string> | undefined, b: ReadonlyArray<string>): boolean {
  return trimmedPriority(a ?? []) === trimmedPriority(b);
}

@CustomDialog
struct ConfirmSettingsAction {
  controller: CustomDialogController = new CustomDialogController({ builder: undefined });
  title: string = '';
  primaryLabel: string = '清除';
  message: string = '';
  onConfirm: () => void = () => {};

  build() {
    SheetDialog({ title: this.title, primaryLabel: this.primaryLabel, primaryTone: 'danger',
      onPrimary: (): void => { this.controller.close(); this.onConfirm(); },
      onClose: (): void => this.controller.close()
    }) {
      if (this.message.length > 0) {
        Text(this.message).fontSize(Tokens.fontBody).fontColor(Tokens.textSecondary)
          .width('100%').padding({ left: Tokens.space2, right: Tokens.space2 })
      }
    }
  }
}

@Component
export struct SettingsContent {
  @Link @Watch('openCategory') visible: boolean;
  @Link @Watch('syncFromSettings') settings: AppPreferences;
  onChange: (next: AppPreferences) => void = () => {};
  onBtChange: (patch: PreferencesPatch) => void = () => {};
  @Prop narrow: boolean = false;
  @Prop topClearance: number = 72;
  @Prop bottomClearance: number = 20;
  onHistoryCleared: () => void = () => {};
  onThumbsCleared: () => void = () => {};
  @Prop @Watch('openCategory') category: number = 1;
  @Prop subsection: string = '';
  onChoice: (choice: SettingsChoice) => void = () => {};
  onSection: (section: string) => void = () => {};
  @State correlationId: string = '';
  @State @Watch('emit') engineIndex: number = 0;
  @State @Watch('emit') decodeModeIndex: number = 0;
  @State @Watch('emit') mpvGpuBackendIndex: number = 0;
  @State @Watch('emit') anime4kIndex: number = 0;
  @State @Watch('emit') interpolationOn: boolean = false;
  @State @Watch('emit') debandIndex: number = 0;
  @State @Watch('emit') sdrToHdrIndex: number = 0;
  @State @Watch('emit') toneMappingIndex: number = 0;
  @State @Watch('emit') deinterlaceIndex: number = 0;
  @State @Watch('emit') enhanceSessionOnly: boolean = true;
  @State @Watch('emit') showStatsOverlay: boolean = false;
  @State @Watch('emit') boostIndex: number = 0;
  @State @Watch('emit') nightMode: boolean = false;
  @State @Watch('emit') audioEffectIndex: number = 0;
  @State @Watch('emit') audioChannelIndex: number = 0;
  @State @Watch('emit') audioPitchCorrection: boolean = true;
  @State @Watch('emit') screenshotIncludeSubtitles: boolean = false;
  @State @Watch('emit') remember: boolean = true;
  @State @Watch('emit') autoPlayNext: boolean = false;
  @State @Watch('emit') backgroundPlayback: boolean = false;
  @State @Watch('emit') speedIndex: number = 2;
  @State @Watch('emit') seekStepIndex: number = 1;
  @State @Watch('emit') longPressIndex: number = 1;
  @State @Watch('emit') networkBufferIndex: number = 1;
  @State @Watch('emit') autoLoadSubtitles: boolean = true;
  @State @Watch('emit') subCodepageIndex: number = 0;
  @State @Watch('emit') subFontSize: number = SUBTITLE_FONT_SIZE_DEFAULT;
  @State @Watch('emit') subBold: boolean = false;
  @State @Watch('emit') subAssOverride: boolean = false;
  @State @Watch('emit') subColor: string = '#FFFFFF';
  @State @Watch('emit') subBorderSize: number = 2;
  @State @Watch('emit') subBorderColor: string = '#000000';
  @State @Watch('emit') subShadowOffset: number = 1;
  @State @Watch('emit') subFontName: string = '';
  @State @Watch('emit') subCustomFontFile: string = '';
  @State @Watch('emitAudioPriority') audioLang0: number = 0;
  @State @Watch('emitAudioPriority') audioLang1: number = 0;
  @State @Watch('emitAudioPriority') audioLang2: number = 0;
  @State @Watch('emitSubtitlePriority') subLang0: number = 0;
  @State @Watch('emitSubtitlePriority') subLang1: number = 0;
  @State @Watch('emitSubtitlePriority') subLang2: number = 0;
  @State @Watch('emit') posterWall: boolean = false;
  @State @Watch('emit') posterLangIndex: number = 0;
  @State @Watch('emit') posterBackdropIndex: number = 0;
  @State @Watch('emit') tmdbApiBaseUrl: string = DEFAULT_TMDB_API_BASE;
  @State @Watch('emit') tmdbImageBaseUrl: string = DEFAULT_TMDB_IMAGE_BASE;
  @State tmdbKeySet: boolean = false;
  @State tmdbTestStatus: string = '';
  @State tmdbTesting: boolean = false;
  private tmdbTestSeq: number = 0;
  private tmdbKeySeq: number = 0;
  private thumbCacheSeq: number = 0;
  private posterCacheSeq: number = 0;
  @State private thumbCacheText: string = '';
  @State private posterCacheText: string = '';
  @State private btCacheText: string = '';
  @State private updateChecking: boolean = false;
  @State private updateStatusText: string = '';
  private updateCheckSeq: number = 0;
  @State @Watch('emit') gesturesEnabled: boolean = true;
  private syncing: boolean = false;

  private confirmDialog: CustomDialogController | undefined;
  private apiUrlDialog: CustomDialogController | undefined = undefined;
  private imageUrlDialog: CustomDialogController | undefined = undefined;
  private keyDialog: CustomDialogController = new CustomDialogController({
    builder: TmdbKeyDialog({
      onSave: (key: string): void => { void this.saveKey(key); },
      onClear: (): void => { void this.clearKey(); }
    }),
    alignment: DialogAlignment.Center,
    customStyle: true
  });

  aboutToAppear(): void {
    this.openCategory();
  }

  openCategory(): void {
    if (!this.visible) return;
    this.syncFromSettings();
    if (this.category === 6) {
      void this.refreshThumbCacheSize();
      void this.refreshPosterCacheSize();
      void this.refreshBtCacheSize();
    }
    if (this.category === 4) void this.refreshKey();
  }

  private async refreshKey(): Promise<void> {
    const seq: number = ++this.tmdbKeySeq;
    const keySet: boolean = (await loadTmdbKey()) !== undefined;
    if (seq === this.tmdbKeySeq) this.tmdbKeySet = keySet;
  }

  private resetTmdbTestStatus(): void {
    this.tmdbTestSeq += 1;
    this.tmdbTestStatus = '';
    this.tmdbTesting = false;
  }

  private displayHost(url: string): string {
    return url.replace(/^https:\/\//i, '');
  }

  private async saveKey(key: string): Promise<void> {
    const changed: boolean = (await loadTmdbKey()) !== key;
    if (!changed || await saveTmdbKey(key)) {
      this.tmdbKeySeq += 1;
      this.tmdbKeySet = true;
      if (changed) this.resetTmdbTestStatus();
      promptAction.showToast({ message: '已保存' });
    } else promptAction.showToast({ message: '保存失败，请重试' });
  }

  private async clearKey(): Promise<void> {
    if (await clearTmdbKey()) {
      this.tmdbKeySeq += 1;
      this.tmdbKeySet = false;
      this.resetTmdbTestStatus();
      promptAction.showToast({ message: '已清除' });
    } else promptAction.showToast({ message: '清除失败，请重试' });
  }

  private openApiUrlDialog(): void {
    this.apiUrlDialog = new CustomDialogController({
      builder: TmdbUrlDialog({
        title: 'API 地址',
        presets: TMDB_API_PRESETS,
        initialUrl: this.tmdbApiBaseUrl,
        onSave: (url: string): void => {
          if (url === this.tmdbApiBaseUrl) return;
          this.tmdbApiBaseUrl = url;
          this.resetTmdbTestStatus();
        }
      }),
      alignment: DialogAlignment.Center,
      customStyle: true
    });
    this.apiUrlDialog.open();
  }

  private openImageUrlDialog(): void {
    this.imageUrlDialog = new CustomDialogController({
      builder: TmdbUrlDialog({
        title: '图片地址',
        presets: TMDB_IMAGE_PRESETS,
        initialUrl: this.tmdbImageBaseUrl,
        onSave: (url: string): void => {
          if (url === this.tmdbImageBaseUrl) return;
          this.tmdbImageBaseUrl = url;
          this.resetTmdbTestStatus();
        }
      }),
      alignment: DialogAlignment.Center,
      customStyle: true
    });
    this.imageUrlDialog.open();
  }

  private async testTmdbConnection(): Promise<void> {
    if (this.tmdbTesting) return;
    const host: common.Context | undefined = this.getUIContext().getHostContext();
    if (host === undefined) return;
    const seq: number = ++this.tmdbTestSeq;
    this.tmdbTesting = true;
    this.tmdbTestStatus = '测试中…';
    try {
      const key: string | undefined = await loadTmdbKey();
      if (seq !== this.tmdbTestSeq) return;
      if (key === undefined) {
        this.tmdbTestStatus = '未设置 API Key';
        return;
      }
      const lang: string = POSTER_LANGUAGES[this.posterLangIndex] ?? 'zh-CN';
      const client: TmdbClient = new TmdbClient((host as common.UIAbilityContext).cacheDir, key, lang, {
        apiBase: this.tmdbApiBaseUrl,
        imageBase: this.tmdbImageBaseUrl
      });
      const result: TmdbTestResult = await client.testConnection();
      if (seq !== this.tmdbTestSeq) return;
      this.tmdbTestStatus = result === 'ok' ? '可用' : result === 'invalid-key' ? 'Key 无效' : '无法连接';
    } catch (_) {
      if (seq === this.tmdbTestSeq) this.tmdbTestStatus = '无法连接';
    } finally {
      if (seq === this.tmdbTestSeq) this.tmdbTesting = false;
    }
  }

  private confirmClearPosters(): void {
    this.openConfirmation('清除海报缓存？', (): void => { void this.clearPosters(); }, '清除', '保留手动匹配。');
  }

  private async clearPosters(): Promise<void> {
    const host: common.Context | undefined = this.getUIContext().getHostContext();
    if (host === undefined) return;
    const context: common.UIAbilityContext = host as common.UIAbilityContext;
    await new TmdbDetailCache(context.cacheDir).clear();
    await clearRatingsCache(context.cacheDir);
    await MediaLibraryIndex.shared().clearPosterLayouts();
    await PosterLayoutCache.of(context.cacheDir).clear();
    await this.posterCache()?.clear();
    await MediaServerImageCache.clearAll(context.cacheDir);
    promptAction.showToast({ message: '已清除' });
    void this.refreshPosterCacheSize();
  }

  private confirmClearPosterMatches(): void {
    this.openConfirmation('清除所有手动海报匹配记录？', (): void => { void this.clearPosterMatches(); });
  }

  private async clearPosterMatches(): Promise<void> {
    const host: common.Context | undefined = this.getUIContext().getHostContext();
    if (host === undefined) return;
    const context: common.UIAbilityContext = host as common.UIAbilityContext;
    await new PosterMatchStore(context).clear();
    await PosterLayoutCache.of(context.cacheDir).clear();
    promptAction.showToast({ message: '已清除' });
  }

  private posterCache(): PosterCache | undefined {
    const host: common.Context | undefined = this.getUIContext().getHostContext();
    return host === undefined ? undefined : PosterCache.of((host as common.UIAbilityContext).cacheDir + '/posters');
  }

  /** Folder size is summed asynchronously (fs.stat per file), so opening settings never blocks the UI. */
  private async refreshPosterCacheSize(): Promise<void> {
    const host: common.Context | undefined = this.getUIContext().getHostContext();
    const cache: PosterCache | undefined = this.posterCache();
    if (host === undefined || cache === undefined) return;
    const context: common.UIAbilityContext = host as common.UIAbilityContext;
    const seq: number = ++this.posterCacheSeq;
    const bytes: number | undefined = await cache.usage();
    const mediaServerBytes: number = await MediaServerImageCache.cacheBytes(context.cacheDir);
    const totalBytes: number | undefined = bytes === undefined ? undefined : bytes + mediaServerBytes;
    if (seq === this.posterCacheSeq) this.posterCacheText = totalBytes === undefined ? '' : formatCacheSize(totalBytes);
  }

  private openConfirmation(title: string, onConfirm: () => void, primaryLabel: string = '清除', message: string = ''): void {
    this.confirmDialog = new CustomDialogController({
      builder: ConfirmSettingsAction({ title, primaryLabel, message, onConfirm }),
      alignment: DialogAlignment.Center, customStyle: true
    });
    this.confirmDialog.open();
  }

  private confirmClearHistory(): void {
    this.openConfirmation('清除所有播放记录？', (): void => { void this.clearHistory(); });
  }

  private async clearHistory(): Promise<void> {
    const host: common.Context | undefined = this.getUIContext().getHostContext();
    if (host === undefined) return;
    const context: common.UIAbilityContext = host as common.UIAbilityContext;
    const results: Array<boolean> = await Promise.all([
      new PlaybackHistoryStore(context).clear().then((result: PlaybackHistorySaveResult): boolean => result.status === 'saved'),
      new NetworkProgressStore(context).clear().then((): boolean => true, (): boolean => false),
      new BtProgressStore(context).clear().then((): boolean => true, (): boolean => false),
      new VodProgressStore(context).clear().then((): boolean => true, (): boolean => false)
    ]);
    notifyPlaybackHistoryChanged();
    this.onHistoryCleared();
    promptAction.showToast({ message: results.every((saved: boolean): boolean => saved) ? '已清除' : '部分记录清除失败，请重试' });
  }

  private confirmClearFolderMemory(): void {
    this.openConfirmation('清除文件夹记忆？', (): void => { void this.clearFolderMemory(); },
      '清除', '清除所有文件夹保存的音轨、字幕和片头片尾记忆。');
  }

  private async clearFolderMemory(): Promise<void> {
    const host: common.Context | undefined = this.getUIContext().getHostContext();
    if (host === undefined) return;
    const saved: AppPreferences | undefined = await new PreferencesStore(host as common.UIAbilityContext).clearFolderMemory();
    if (saved === undefined) {
      promptAction.showToast({ message: '清除失败，请重试' });
      return;
    }
    this.onChange(withPreferences(this.settings, { folderTracks: [], introOutros: [] }));
    promptAction.showToast({ message: '已清除' });
  }

  private async clearThumbnails(): Promise<void> {
    const host: common.Context | undefined = this.getUIContext().getHostContext();
    if (host === undefined) return;
    await clearThumbnailCache((host as common.UIAbilityContext).cacheDir);
    this.onThumbsCleared();
    void this.refreshThumbCacheSize();
    promptAction.showToast({ message: '已清除' });
  }

  private async refreshThumbCacheSize(): Promise<void> {
    const host: common.Context | undefined = this.getUIContext().getHostContext();
    if (host === undefined) return;
    const seq: number = ++this.thumbCacheSeq;
    const dir: string = `${(host as common.UIAbilityContext).cacheDir}/thumbs`;
    let total: number = 0;
    try {
      if (await fs.access(dir)) {
        const entries: Array<string> = await fs.listFile(dir);
        for (let i: number = 0; i < entries.length; i++) {
          try {
            const st: fs.Stat = await fs.stat(`${dir}/${entries[i]}`);
            if (st.isFile()) total += st.size;
          } catch (_) {
            // Entry vanished while scanning.
          }
        }
      }
      if (seq === this.thumbCacheSeq) this.thumbCacheText = formatCacheSize(total);
    } catch (_) {
      if (seq === this.thumbCacheSeq) this.thumbCacheText = '';
    }
  }

  private confirmClearAllCaches(): void {
    this.openConfirmation('清理全部缓存？', (): void => { void this.clearAllCaches(); }, '清理',
      '清理缩略图、海报索引与 BT 缓冲，保留播放记录与个人匹配。');
  }

  private async clearAllCaches(): Promise<void> {
    const host: common.Context | undefined = this.getUIContext().getHostContext();
    if (host === undefined) return;
    const context: common.UIAbilityContext = host as common.UIAbilityContext;
    await clearThumbnailCache(context.cacheDir);
    this.onThumbsCleared();
    await new TmdbDetailCache(context.cacheDir).clear();
    await clearRatingsCache(context.cacheDir);
    await MediaLibraryIndex.shared().clearPosterLayouts();
    await PosterLayoutCache.of(context.cacheDir).clear();
    await this.posterCache()?.clear();
    await MediaServerImageCache.clearAll(context.cacheDir);
    await trimBtStreamCache(context.cacheDir, 0);
    await Promise.all([
      this.refreshThumbCacheSize(),
      this.refreshPosterCacheSize(),
      this.refreshBtCacheSize()
    ]);
    promptAction.showToast({ message: '已清理全部缓存' });
  }

  syncFromSettings(): void {
    if (!this.visible) return;
    this.syncing = true;
    this.correlationId = currentDiagnosticCorrelationId();
    this.engineIndex = this.settings.defaultEngine === 'mpv' ? 1 : 0;
    const dmIdx: number = DECODE_MODES.indexOf(this.settings.decodeMode ?? 'auto');
    this.decodeModeIndex = dmIdx >= 0 ? dmIdx : 0;
    const gpuIdx: number = MPV_GPU_BACKENDS.indexOf(this.settings.mpvGpuBackend ?? 'opengl');
    this.mpvGpuBackendIndex = gpuIdx >= 0 ? gpuIdx : 0;
    const a4kIdx: number = ANIME4K_PRESETS.indexOf(this.settings.anime4kPreset ?? 'off');
    this.anime4kIndex = a4kIdx >= 0 ? a4kIdx : 0;
    this.interpolationOn = (this.settings.interpolationMode ?? 'off') === 'on';
    const dbIdx: number = DEBAND_MODES.indexOf(this.settings.debandMode ?? 'off');
    this.debandIndex = dbIdx >= 0 ? dbIdx : 0;
    const s2hIdx: number = SDR_TO_HDR_MODES.indexOf(this.settings.sdrToHdrMode ?? 'off');
    this.sdrToHdrIndex = s2hIdx >= 0 ? s2hIdx : 0;
    const tmIdx: number = TONE_MAPPING_MODES.indexOf(this.settings.toneMappingMode ?? 'auto');
    this.toneMappingIndex = tmIdx >= 0 ? tmIdx : 0;
    const diIdx: number = DEINTERLACE_MODES.indexOf(this.settings.deinterlaceMode ?? 'auto');
    this.deinterlaceIndex = diIdx >= 0 ? diIdx : 0;
    this.enhanceSessionOnly = this.settings.enhanceSessionOnly ?? true;
    this.showStatsOverlay = this.settings.showStatsOverlay ?? false;
    const bIdx: number = VOLUME_BOOST_OPTIONS.indexOf(this.settings.volumeBoostPercent ?? 100);
    this.boostIndex = bIdx >= 0 ? bIdx : 0;
    this.nightMode = this.settings.nightMode ?? false;
    const aeIdx: number = AUDIO_EFFECT_PRESETS.indexOf(this.settings.audioEffectPreset ?? 'off');
    this.audioEffectIndex = aeIdx >= 0 ? aeIdx : 0;
    const acIdx: number = AUDIO_CHANNEL_MODES.indexOf(this.settings.audioChannelMode ?? 'auto');
    this.audioChannelIndex = acIdx >= 0 ? acIdx : 0;
    this.audioPitchCorrection = this.settings.audioPitchCorrection ?? true;
    this.screenshotIncludeSubtitles = this.settings.screenshotIncludeSubtitles ?? false;
    this.remember = this.settings.rememberPlaybackPosition;
    this.autoPlayNext = this.settings.autoPlayNext ?? false;
    this.backgroundPlayback = this.settings.backgroundPlayback ?? false;
    const spIdx: number = PLAYBACK_SPEEDS.indexOf(this.settings.defaultSpeed ?? 1.0);
    this.speedIndex = spIdx >= 0 ? spIdx : PLAYBACK_SPEEDS.indexOf(1);
    const stIdx: number = SEEK_STEPS.indexOf(this.settings.seekStepSeconds ?? 10);
    this.seekStepIndex = stIdx >= 0 ? stIdx : 1;
    const lpIdx: number = LONG_PRESS_SPEEDS.indexOf(this.settings.longPressSpeed ?? 2);
    this.longPressIndex = lpIdx >= 0 ? lpIdx : 1;
    const nbIdx: number = NETWORK_BUFFER_OPTIONS.indexOf(this.settings.networkBufferMb ?? NETWORK_BUFFER_DEFAULT_MB);
    this.networkBufferIndex = nbIdx >= 0 ? nbIdx : 1;
    this.autoLoadSubtitles = this.settings.autoLoadSubtitles ?? true;
    const scpIdx: number = SUBTITLE_CODEPAGES.indexOf(this.settings.subtitleCodepage ?? 'auto');
    this.subCodepageIndex = scpIdx >= 0 ? scpIdx : 0;
    this.subFontSize = this.settings.subtitleFontSize ?? SUBTITLE_FONT_SIZE_DEFAULT;
    this.subBold = this.settings.subtitleBold ?? false;
    this.subAssOverride = this.settings.subtitleAssOverride ?? false;
    this.subColor = this.settings.subtitleColor ?? '#FFFFFF';
    this.subBorderSize = this.settings.subtitleBorderSize ?? 2;
    this.subBorderColor = this.settings.subtitleBorderColor ?? '#000000';
    this.subShadowOffset = this.settings.subtitleShadowOffset ?? 1;
    this.subFontName = this.settings.subtitleFontName ?? '';
    this.subCustomFontFile = this.settings.subtitleCustomFontFile ?? '';
    const audioPriority: ReadonlyArray<string> | undefined = this.settings.audioLanguagePriority;
    const subtitlePriority: ReadonlyArray<string> | undefined = this.settings.subtitleLanguagePriority;
    this.audioLang0 = levelIndex(audioPriority, 0, AUDIO_LANGUAGES);
    this.audioLang1 = levelIndex(audioPriority, 1, AUDIO_LANGUAGES);
    this.audioLang2 = levelIndex(audioPriority, 2, AUDIO_LANGUAGES);
    this.subLang0 = levelIndex(subtitlePriority, 0, SUBTITLE_LANGUAGES);
    this.subLang1 = levelIndex(subtitlePriority, 1, SUBTITLE_LANGUAGES);
    this.subLang2 = levelIndex(subtitlePriority, 2, SUBTITLE_LANGUAGES);
    this.posterWall = this.settings.posterWallEnabled ?? false;
    const posterLangIdx: number = POSTER_LANGUAGES.indexOf(this.settings.posterLanguage ?? 'zh-CN');
    this.posterLangIndex = posterLangIdx >= 0 ? posterLangIdx : 0;
    const pbIdx: number = POSTER_DETAIL_BACKDROPS.indexOf(this.settings.posterDetailBackdrop ?? 'still');
    this.posterBackdropIndex = pbIdx >= 0 ? pbIdx : 0;
    const apiBaseUrl: string = this.settings.tmdbApiBaseUrl ?? DEFAULT_TMDB_API_BASE;
    const imageBaseUrl: string = this.settings.tmdbImageBaseUrl ?? DEFAULT_TMDB_IMAGE_BASE;
    if (apiBaseUrl !== this.tmdbApiBaseUrl || imageBaseUrl !== this.tmdbImageBaseUrl) {
      this.tmdbApiBaseUrl = apiBaseUrl;
      this.tmdbImageBaseUrl = imageBaseUrl;
      this.resetTmdbTestStatus();
    }
    this.gesturesEnabled = this.settings.gesturesEnabled ?? true;
    this.syncing = false;
  }

  emitAudioPriority(): void {
    if (this.syncing) return;
    this.syncing = true;
    if (this.audioLang0 === 0 || this.audioLang1 === this.audioLang0) this.audioLang1 = 0;
    if (this.audioLang0 === 0 || this.audioLang2 === this.audioLang0 || this.audioLang2 === this.audioLang1) this.audioLang2 = 0;
    this.syncing = false;
    this.emit();
  }

  emitSubtitlePriority(): void {
    if (this.syncing) return;
    this.syncing = true;
    const off: number = SUBTITLE_LANGUAGES.indexOf('off');
    if (this.subLang0 === 0 || this.subLang0 === off) {
      this.subLang1 = 0;
      this.subLang2 = 0;
    } else {
      if (this.subLang1 === this.subLang0) this.subLang1 = 0;
      if (this.subLang1 === off || this.subLang2 === this.subLang0 || this.subLang2 === this.subLang1) this.subLang2 = 0;
    }
    this.syncing = false;
    this.emit();
  }

  emit(): void {
    if (this.syncing) return;
    const engine: DefaultEngine = ENGINES[this.engineIndex] ?? 'avplayer';
    const decodeMode: DecodeMode = DECODE_MODES[this.decodeModeIndex] ?? 'auto';
    const mpvGpuBackend: MpvGpuBackend = MPV_GPU_BACKENDS[this.mpvGpuBackendIndex] ?? 'opengl';
    const anime4kPreset: Anime4kPreset = ANIME4K_PRESETS[this.anime4kIndex] ?? 'off';
    const debandMode: DebandMode = DEBAND_MODES[this.debandIndex] ?? 'off';
    const sdrToHdrMode: SdrToHdrMode = SDR_TO_HDR_MODES[this.sdrToHdrIndex] ?? 'off';
    const toneMappingMode: ToneMappingMode = TONE_MAPPING_MODES[this.toneMappingIndex] ?? 'auto';
    const deinterlaceMode: DeinterlaceMode = DEINTERLACE_MODES[this.deinterlaceIndex] ?? 'auto';
    const audioEffectPreset: AudioEffectPreset = AUDIO_EFFECT_PRESETS[this.audioEffectIndex] ?? 'off';
    const audioChannelMode: AudioChannelMode = AUDIO_CHANNEL_MODES[this.audioChannelIndex] ?? 'auto';
    const defaultSpeed: number = PLAYBACK_SPEEDS[this.speedIndex] ?? 1.0;
    const longPressSpeed: number = LONG_PRESS_SPEEDS[this.longPressIndex] ?? 2;
    const networkBufferMb: NetworkBufferOption = NETWORK_BUFFER_OPTIONS[this.networkBufferIndex] ?? NETWORK_BUFFER_DEFAULT_MB;
    const subtitleCodepage: SubtitleCodepage = SUBTITLE_CODEPAGES[this.subCodepageIndex] ?? 'auto';
    const volumeBoostPercent: number = VOLUME_BOOST_OPTIONS[this.boostIndex] ?? 100;
    const seekStepSeconds: number = SEEK_STEPS[this.seekStepIndex] ?? 10;
    const audioLanguagePriority: AudioLanguagePreference[] =
      [AUDIO_LANGUAGES[this.audioLang0], AUDIO_LANGUAGES[this.audioLang1], AUDIO_LANGUAGES[this.audioLang2]];
    const subtitleLanguagePriority: SubtitleLanguagePreference[] =
      [SUBTITLE_LANGUAGES[this.subLang0], SUBTITLE_LANGUAGES[this.subLang1], SUBTITLE_LANGUAGES[this.subLang2]];
    if (engine === this.settings.defaultEngine &&
      decodeMode === (this.settings.decodeMode ?? 'auto') &&
      mpvGpuBackend === (this.settings.mpvGpuBackend ?? 'opengl') &&
      anime4kPreset === (this.settings.anime4kPreset ?? 'off') &&
      this.interpolationOn === ((this.settings.interpolationMode ?? 'off') === 'on') &&
      debandMode === (this.settings.debandMode ?? 'off') &&
      sdrToHdrMode === (this.settings.sdrToHdrMode ?? 'off') &&
      toneMappingMode === (this.settings.toneMappingMode ?? 'auto') &&
      deinterlaceMode === (this.settings.deinterlaceMode ?? 'auto') &&
      this.enhanceSessionOnly === (this.settings.enhanceSessionOnly ?? true) &&
      this.showStatsOverlay === (this.settings.showStatsOverlay ?? false) &&
      volumeBoostPercent === (this.settings.volumeBoostPercent ?? 100) &&
      this.nightMode === (this.settings.nightMode ?? false) &&
      audioEffectPreset === (this.settings.audioEffectPreset ?? 'off') &&
      audioChannelMode === (this.settings.audioChannelMode ?? 'auto') &&
      this.audioPitchCorrection === (this.settings.audioPitchCorrection ?? true) &&
      this.screenshotIncludeSubtitles === (this.settings.screenshotIncludeSubtitles ?? false) &&
      this.remember === this.settings.rememberPlaybackPosition &&
      this.autoPlayNext === (this.settings.autoPlayNext ?? false) &&
      this.backgroundPlayback === (this.settings.backgroundPlayback ?? false) &&
      defaultSpeed === (this.settings.defaultSpeed ?? 1.0) &&
      seekStepSeconds === (this.settings.seekStepSeconds ?? 10) &&
      longPressSpeed === (this.settings.longPressSpeed ?? 2) &&
      networkBufferMb === (this.settings.networkBufferMb ?? NETWORK_BUFFER_DEFAULT_MB) &&
      this.autoLoadSubtitles === (this.settings.autoLoadSubtitles ?? true) &&
      subtitleCodepage === (this.settings.subtitleCodepage ?? 'auto') &&
      this.subFontSize === (this.settings.subtitleFontSize ?? SUBTITLE_FONT_SIZE_DEFAULT) &&
      this.subBold === (this.settings.subtitleBold ?? false) &&
      this.subAssOverride === (this.settings.subtitleAssOverride ?? false) &&
      this.subColor === (this.settings.subtitleColor ?? '#FFFFFF') &&
      this.subBorderSize === (this.settings.subtitleBorderSize ?? 2) &&
      this.subBorderColor === (this.settings.subtitleBorderColor ?? '#000000') &&
      this.subShadowOffset === (this.settings.subtitleShadowOffset ?? 1) &&
      this.subFontName === (this.settings.subtitleFontName ?? '') &&
      this.subCustomFontFile === (this.settings.subtitleCustomFontFile ?? '') &&
      samePriority(this.settings.audioLanguagePriority, audioLanguagePriority) &&
      samePriority(this.settings.subtitleLanguagePriority, subtitleLanguagePriority) &&
      this.posterWall === (this.settings.posterWallEnabled ?? false) &&
      (POSTER_LANGUAGES[this.posterLangIndex] ?? 'zh-CN') === (this.settings.posterLanguage ?? 'zh-CN') &&
      (POSTER_DETAIL_BACKDROPS[this.posterBackdropIndex] ?? 'still') === (this.settings.posterDetailBackdrop ?? 'still') &&
      this.tmdbApiBaseUrl === (this.settings.tmdbApiBaseUrl ?? DEFAULT_TMDB_API_BASE) &&
      this.tmdbImageBaseUrl === (this.settings.tmdbImageBaseUrl ?? DEFAULT_TMDB_IMAGE_BASE) &&
      this.gesturesEnabled === (this.settings.gesturesEnabled ?? true)) return;
    this.onChange(withPreferences(this.settings, {
      defaultEngine: engine,
      decodeMode,
      mpvGpuBackend,
      anime4kPreset,
      interpolationMode: this.interpolationOn ? 'on' : 'off',
      debandMode,
      sdrToHdrMode,
      toneMappingMode,
      deinterlaceMode,
      enhanceSessionOnly: this.enhanceSessionOnly,
      showStatsOverlay: this.showStatsOverlay,
      volumeBoostPercent,
      nightMode: this.nightMode,
      audioEffectPreset,
      audioChannelMode,
      audioPitchCorrection: this.audioPitchCorrection,
      screenshotIncludeSubtitles: this.screenshotIncludeSubtitles,
      rememberPlaybackPosition: this.remember,
      autoPlayNext: this.autoPlayNext,
      backgroundPlayback: this.backgroundPlayback,
      defaultSpeed,
      seekStepSeconds,
      longPressSpeed,
      networkBufferMb,
      autoLoadSubtitles: this.autoLoadSubtitles,
      subtitleCodepage,
      subtitleFontSize: this.subFontSize,
      subtitleBold: this.subBold,
      subtitleAssOverride: this.subAssOverride,
      subtitleColor: this.subColor,
      subtitleBorderSize: this.subBorderSize,
      subtitleBorderColor: this.subBorderColor,
      subtitleShadowOffset: this.subShadowOffset,
      subtitleFontName: this.subFontName,
      subtitleCustomFontFile: this.subCustomFontFile,
      audioLanguagePriority,
      subtitleLanguagePriority,
      posterWallEnabled: this.posterWall,
      posterLanguage: POSTER_LANGUAGES[this.posterLangIndex] ?? 'zh-CN',
      posterDetailBackdrop: POSTER_DETAIL_BACKDROPS[this.posterBackdropIndex] ?? 'still',
      tmdbApiBaseUrl: this.tmdbApiBaseUrl,
      tmdbImageBaseUrl: this.tmdbImageBaseUrl,
      gesturesEnabled: this.gesturesEnabled
    }));
  }

  private clearDiagnostics(): void {
    clearDiagnosticEvents();
    promptAction.showToast({ message: '诊断已清空' });
  }

  private switchToMpv(): void {
    this.engineIndex = 1;
    promptAction.showToast({ message: '已切换默认引擎为 MPV' });
  }

  private resetSubtitleStyle(): void {
    this.subFontSize = SUBTITLE_FONT_SIZE_DEFAULT;
    this.subBold = false;
    this.subColor = '#FFFFFF';
    this.subBorderSize = 2;
    this.subBorderColor = '#000000';
    this.subShadowOffset = 1;
    promptAction.showToast({ message: '已恢复默认字幕样式' });
  }

  private async pickSubtitleFont(): Promise<void> {
    const host: common.Context | undefined = this.getUIContext().getHostContext();
    if (host === undefined) return;
    const ctx: common.UIAbilityContext = host as common.UIAbilityContext;
    try {
      const options: picker.DocumentSelectOptions = new picker.DocumentSelectOptions();
      options.maxSelectNumber = 1;
      options.fileSuffixFilters = ['字体文件|.ttf,.otf,.ttc'];
      const documentPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(ctx);
      const selectedUris: Array<string> = await documentPicker.select(options);
      if (selectedUris.length === 0 || selectedUris[0].length === 0) return;
      const imported = importSubtitleFontWithFamily(ctx.filesDir, selectedUris[0]);
      if (imported === undefined) {
        promptAction.showToast({ message: '字体导入失败' });
        return;
      }
      const savedFile: string = imported.fileName;
      const displayName: string = imported.familyName;
      this.syncing = true;
      this.subCustomFontFile = savedFile;
      this.subFontName = displayName;
      this.syncing = false;
      this.emit();
      promptAction.showToast({ message: `已设置字体：${displayName}` });
    } catch (_) {
      promptAction.showToast({ message: '字体导入失败' });
    }
  }

  private selectSubtitleFont(fileName: string, familyName: string): void {
    const nextFile: string = fileName.length === 0 ? '' : fileName;
    const nextName: string = fileName.length === 0 ? '' : familyName;
    if (this.subCustomFontFile === nextFile && this.subFontName === nextName) return;
    this.syncing = true;
    this.subCustomFontFile = nextFile;
    this.subFontName = nextName;
    this.syncing = false;
    this.emit();
  }

  private confirmResetDefaults(): void {
    this.openConfirmation('恢复默认设置？', (): void => { this.resetDefaults(); }, '恢复',
      '保留文件夹、服务器、文件夹记忆、BT 订阅和 API Key；重置界面布局与排序。');
  }

  private async refreshBtCacheSize(): Promise<void> {
    const host: common.Context | undefined = this.getUIContext().getHostContext();
    if (host === undefined) return;
    try {
      const bytes: number = await btStreamCacheBytes((host as common.UIAbilityContext).cacheDir);
      this.btCacheText = formatCacheSize(bytes);
    } catch (_) { this.btCacheText = ''; }
  }

  private async clearBtCache(): Promise<void> {
    const host: common.Context | undefined = this.getUIContext().getHostContext();
    if (host === undefined) return;
    await trimBtStreamCache((host as common.UIAbilityContext).cacheDir, 0);
    await this.refreshBtCacheSize();
    promptAction.showToast({ message: 'BT 在线缓冲已清除' });
  }

  private resetDefaults(): void {
    const host: common.Context | undefined = this.getUIContext().getHostContext();
    if (host !== undefined) {
      clearSubtitleFonts((host as common.UIAbilityContext).filesDir);
    }
    const next: AppPreferences = withPreferences(DEFAULT_PREFERENCES, {
      localFolders: this.settings.localFolders,
      servers: this.settings.servers,
      folderTracks: this.settings.folderTracks,
      introOutros: this.settings.introOutros
    });
    this.settings = next;
    this.onChange(next);
    promptAction.showToast({ message: '已恢复默认设置' });
  }

  private openHomepage(): void {
    const host: common.Context | undefined = this.getUIContext().getHostContext();
    void openExternalUrl(host !== undefined ? host as common.UIAbilityContext : undefined, GITHUB_REPO_URL);
  }

  private setAutoCheckUpdate(enabled: boolean): void {
    const next: AppPreferences = withPreferences(this.settings, { autoCheckUpdate: enabled });
    this.settings = next;
    this.onChange(next);
  }

  private async checkUpdateManually(): Promise<void> {
    if (this.updateChecking) return;
    const seq: number = ++this.updateCheckSeq;
    this.updateChecking = true;
    const result: UpdateCheckResult = await fetchLatestRelease();
    if (seq !== this.updateCheckSeq) return;
    this.updateChecking = false;
    if (result.status === 'available' && result.release !== undefined) {
      this.updateStatusText = `发现 ${result.release.tagName}`;
      const host: common.Context | undefined = this.getUIContext().getHostContext();
      const ctx: common.UIAbilityContext | undefined = host !== undefined ? host as common.UIAbilityContext : undefined;
      showAppUpdateDialog(this.getUIContext(), {
        currentVersion: result.currentVersion,
        release: result.release,
        allowIgnore: false,
        onOpenRelease: (): void => { void openExternalUrl(ctx, result.release!.htmlUrl); },
        onIgnore: (): void => {}
      });
      return;
    }
    if (result.status === 'up-to-date') {
      this.updateStatusText = '已是最新';
      promptAction.showToast({ message: result.message ?? `当前已是最新版本 (${result.currentVersion})` });
      return;
    }
    this.updateStatusText = '';
    promptAction.showToast({ message: result.message ?? '检查更新失败' });
  }

  build() {
    if (this.category === 1) {
      PlaybackSettingsPage({
        engineIndex: this.engineIndex,
        decodeModeIndex: this.decodeModeIndex,
        mpvGpuBackendIndex: this.mpvGpuBackendIndex,
        remember: this.remember,
        autoPlayNext: this.autoPlayNext,
        backgroundPlayback: this.backgroundPlayback,
        speedIndex: this.speedIndex,
        seekStepIndex: this.seekStepIndex,
        longPressIndex: this.longPressIndex,
        networkBufferIndex: this.networkBufferIndex,
        gesturesEnabled: this.gesturesEnabled,
        topClearance: this.topClearance,
        bottomClearance: this.bottomClearance,
        onChoice: this.onChoice
      })
    } else if (this.category === 2) {
      PictureSettingsPage({
        isAvPlayer: this.engineIndex === 0,
        anime4kIndex: this.anime4kIndex,
        interpolationOn: this.interpolationOn,
        debandIndex: this.debandIndex,
        sdrToHdrIndex: this.sdrToHdrIndex,
        toneMappingIndex: this.toneMappingIndex,
        deinterlaceIndex: this.deinterlaceIndex,
        enhanceSessionOnly: this.enhanceSessionOnly,
        showStatsOverlay: this.showStatsOverlay,
        boostIndex: this.boostIndex,
        nightMode: this.nightMode,
        audioEffectIndex: this.audioEffectIndex,
        audioChannelIndex: this.audioChannelIndex,
        audioPitchCorrection: this.audioPitchCorrection,
        audioLang0: this.audioLang0,
        audioLang1: this.audioLang1,
        audioLang2: this.audioLang2,
        subsection: this.subsection,
        topClearance: this.topClearance,
        bottomClearance: this.bottomClearance,
        onChoice: this.onChoice,
        onSection: this.onSection,
        onSwitchToMpv: (): void => { this.switchToMpv(); }
      })
    } else if (this.category === 3) {
      SubtitlesSettingsPage({
        isAvPlayer: this.engineIndex === 0,
        autoLoadSubtitles: this.autoLoadSubtitles,
        subCodepageIndex: this.subCodepageIndex,
        subFontSize: this.subFontSize,
        subBold: this.subBold,
        subAssOverride: this.subAssOverride,
        subColor: this.subColor,
        subBorderSize: this.subBorderSize,
        subBorderColor: this.subBorderColor,
        subShadowOffset: this.subShadowOffset,
        subFontName: this.subFontName,
        subCustomFontFile: this.subCustomFontFile,
        subLang0: this.subLang0,
        subLang1: this.subLang1,
        subLang2: this.subLang2,
        subsection: this.subsection,
        topClearance: this.topClearance,
        bottomClearance: this.bottomClearance,
        onChoice: this.onChoice,
        onSection: this.onSection,
        onPickFont: (): void => { void this.pickSubtitleFont(); },
        onSelectFont: (fileName: string, familyName: string): void => { this.selectSubtitleFont(fileName, familyName); },
        confirmResetStyle: (): void => {
          this.openConfirmation('恢复默认字幕样式？', (): void => { this.resetSubtitleStyle(); }, '恢复');
        },
        onSwitchToMpv: (): void => { this.switchToMpv(); }
      })
    } else if (this.category === 4) {
      PosterSettingsPage({
        posterWall: this.posterWall,
        posterLangIndex: this.posterLangIndex,
        posterBackdropIndex: this.posterBackdropIndex,
        tmdbApiBaseUrl: this.tmdbApiBaseUrl,
        tmdbImageBaseUrl: this.tmdbImageBaseUrl,
        tmdbKeySet: this.tmdbKeySet,
        tmdbTestStatus: this.tmdbTestStatus,
        topClearance: this.topClearance,
        bottomClearance: this.bottomClearance,
        onChoice: this.onChoice,
        displayHost: (url: string): string => this.displayHost(url),
        openKeyDialog: (): void => { this.keyDialog.open(); },
        openApiUrlDialog: (): void => { this.openApiUrlDialog(); },
        openImageUrlDialog: (): void => { this.openImageUrlDialog(); },
        testTmdbConnection: (): void => { void this.testTmdbConnection(); }
      })
    } else if (this.category === 5) {
      BtSettingsPage({
        tracker: this.settings.btTrackerListUrl ?? DEFAULT_TRACKER_LIST_URL,
        defaultDownloadDirUri: this.settings.btDefaultDownloadDirUri ?? '',
        cacheLimitMb: this.settings.btStreamCacheLimitMb ?? 2048,
        maxConcurrent: this.settings.btMaxConcurrentDownloads ?? 2,
        uploadLimit: this.settings.btUploadLimitKbps ?? 512,
        downloadLimit: this.settings.btDownloadLimitKbps ?? 0,
        enableDht: this.settings.btEnableDht ?? true, enableLsd: this.settings.btEnableLsd ?? true,
        useSystemProxy: this.settings.btUseSystemProxy ?? false,
        listenPort: this.settings.btListenPort ?? 51413,
        prebufferMb: this.settings.btPrebufferMb ?? 2,
        subsection: this.subsection,
        narrow: this.narrow, topClearance: this.topClearance, bottomClearance: this.bottomClearance,
        onPatch: this.onBtChange, onChoice: this.onChoice, onSection: this.onSection
      })
    } else if (this.category === 6) {
      StorageSettingsPage({
        thumbCacheText: this.thumbCacheText,
        posterCacheText: this.posterCacheText,
        btCacheText: this.btCacheText,
        correlationId: this.correlationId,
        topClearance: this.topClearance,
        bottomClearance: this.bottomClearance,
        confirmClearThumbnails: (): void => {
          this.openConfirmation('清除缩略图缓存？', (): void => { void this.clearThumbnails(); });
        },
        confirmClearPosters: (): void => { this.confirmClearPosters(); },
        confirmClearBtCache: (): void => {
          this.openConfirmation('清除 BT 在线缓冲？', (): void => { void this.clearBtCache(); });
        },
        confirmClearAllCaches: (): void => { this.confirmClearAllCaches(); },
        confirmClearHistory: (): void => { this.confirmClearHistory(); },
        confirmClearFolderMemory: (): void => { this.confirmClearFolderMemory(); },
        confirmClearPosterMatches: (): void => { this.confirmClearPosterMatches(); },
        confirmClearDiagnostics: (): void => {
          this.openConfirmation('清空诊断？', (): void => { this.clearDiagnostics(); }, '清空');
        },
        confirmResetDefaults: (): void => { this.confirmResetDefaults(); }
      })
    } else if (this.category === 7) {
      AboutSettingsPage({
        subsection: this.subsection,
        topClearance: this.topClearance,
        bottomClearance: this.bottomClearance,
        autoCheckUpdate: this.settings.autoCheckUpdate ?? true,
        updateChecking: this.updateChecking,
        updateStatusText: this.updateStatusText,
        onSection: this.onSection,
        onCheckUpdate: (): void => { void this.checkUpdateManually(); },
        onAutoCheckUpdateChange: (enabled: boolean): void => { this.setAutoCheckUpdate(enabled); },
        onOpenHomepage: (): void => { this.openHomepage(); }
      })
    }
  }
}
