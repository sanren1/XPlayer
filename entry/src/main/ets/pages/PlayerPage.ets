import { TouchFeedback } from '../components/TouchFeedback';
import router from '@ohos.router';
import { Motion } from '../theme/Motion';
import { common } from '@kit.AbilityKit';
import { audio, AVVolumePanel } from '@kit.AudioKit';
import { deviceInfo, settings } from '@kit.BasicServicesKit';
import { window } from '@kit.ArkUI';
import { fileIo, fileUri, picker } from '@kit.CoreFileKit';
import { Player } from '@mpv-ohos/mpv-arkts';
import { MediaItem } from '../media/MediaItem';
import { BtBufferProgressSnapshot, BtStreamPlayback, BtStreamSession, btPlayerPlayback, noteBtPlayerPosition, stopBtPlayerPlayback } from '../media/BtStreamSession';
import { readActiveAvBufferedMs } from '../player/AvPlayerEngine';
import {
  clearPendingMpvInitialStartPosition,
  readActiveMpvBufferedMs,
  readActiveMpvCacheSpeed,
  setPendingMpvInitialStartPosition
} from '../player/MpvPlayerEngine';
import {
  AutoHideBlockers,
  autoNextState,
  clampSeekPosition,
  ControlsAutoHideMachine,
  formatPlaybackTime,
  SeekCommitCoordinator,
  shouldRevealControlsForError,
  stepPlaylistIndex,
  TimeoutDriver
} from '../player/PlayerControlsModel';
import {
  ControllerPlayerPresenter,
  createEmptyPlayerControlsSnapshot,
  isClockOnlySnapshotDiff,
  PlayerControlsSnapshot,
  PlayerDisplayOrientation,
  SystemControlLevels,
  SystemControls
} from '../player/PlayerControlsPresenter';
import { systemControlsForPage } from '../player/WindowSystemControls';
import { PlayerEngineId } from '../player/PlayerEngine';
import { PlayerController } from '../player/PlayerController';
import { isPlayerAbilityBackground, PlayerAvSessionAdapter } from '../player/PlayerAvSessionAdapter';
import { PipControlHandlers, PlayerPipController } from '../player/PlayerPipController';
import { createLocalPlayerController } from '../player/PlayerRuntime';
import { WebDavPlaybackLeaseRegistry } from '../media/WebDavPlaybackLease';
import { MediaServerPlaybackLeaseRegistry, MediaServerSyncContext } from '../media/MediaServerPlaybackLease';
import { VodPlaybackLeaseRegistry } from '../media/VodPlaybackLease';
import type { VodActiveSniffRequest, VodActiveSniffResult } from '../media/VodPlaybackLease';
import { VodProgressMeta, VodStreamCandidate } from '../media/VodModel';
import { ArkWebVideoSniffer, VodSniffRequest, VodSniffResult } from '../components/vod/ArkWebVideoSniffer';
import { VodProgressStore } from '../data/VodProgressStore';
import { MediaServerProgressSync } from '../media/MediaServerProgressSync';
import { MediaServerQuality, getMediaServerQualityPreset } from '../media/MediaServerCore';
import {
  pickPreferredAudioTrack,
  pickPreferredSubtitleTrack,
  TrackDescriptor,
  TrackSubtitleCommandContext,
  TrackSubtitleCommandPort,
  TrackSubtitlePresenter,
  TrackSubtitleSnapshot
} from '../player/TrackSubtitleModel';
import { MpvTrackSnapshot, MpvTrackSubtitlePort } from '../player/MpvTrackSubtitlePort';
import { Anime4kShaderFiles } from '../player/Anime4kShaderFiles';
import { getSubtitleFontsDir } from '../player/SubtitleFontFiles';
import { prepareMpvConfigDir } from '../player/MpvConfigFiles';
import { sampleSystemPerf } from '../player/SystemPerfMonitor';
import { anime4kLabel } from '../player/Anime4kShaderManager';
import { PlayerState } from '../player/PlayerState';
import {
  abLoopRange,
  activeChapterIndex,
  canSeekByGesture,
  ChapterSnapResult,
  CLOSED_MENU,
  decodeLabel,
  doubleTapPlaybackFeedback,
  formatAudioBadge,
  formatColorGamutTag,
  formatPlayerInfoLine,
  isHdrVideoSource,
  aspectLabel,
  errorSummary,
  MpvRenderStats,
  PlaybackTapFeedback,
  PlayerErrorKind,
  openMenuSubPage,
  PlayerChapter,
  PlayerMenuRoot,
  PlayerMenuState,
  PlayerMenuSubPage,
  SLEEP_END_OF_EPISODE,
  snapSeekToChapter,
  stepBackMenu,
  supportsBackgroundPlayback,
  SystemPerfStats,
  TapZone,
  toggleMenuRoot,
  VideoAspectMode,
  fittedSurface,
  videoScaleForMode,
  pipContentSize,
  snapZoomScale,
  clampFreePan,
  zoomAnchorPan,
  DEFAULT_MPV_PLAYBACK_AUDIO,
  DEFAULT_MPV_VIDEO_COLOR,
  MpvPlaybackAudio,
  MpvVideoColor,
  VideoMirrorMode,
  VideoRotateDeg,
  boostedSliderValue
} from '../player/PlayerUiModel';
import { DocumentViewSubtitlePicker } from '../media/DocumentViewSubtitlePicker';
import {
  OnlineSubtitleItem,
  OnlineSubtitleLangFilter,
  buildDefaultOnlineSubtitleQuery,
  buildOnlineSubtitleQuerySuggestions,
  subtitleLangCodeForOnline
} from '../media/OnlineSubtitleModel';
import { OnlineSubtitleSearchResult, OnlineSubtitleService } from '../media/OnlineSubtitleService';
import { PlaybackSubtitleHint, getPlaybackSubtitleHint } from '../media/PlaybackSubtitleHints';
import { SubtitleLanguagePreference } from '../data/PreferencesModel';
import { fileNameOfUri, SiblingAudioFile } from '../media/LocalSubtitleDiscovery';
import { DocumentViewPickerAdapter } from '../media/DocumentPickerAdapter';
import { findSiblingSubtitleUris } from '../media/LocalFolderRepository';
import { notifyPlaybackHistoryChanged, PlaybackHistoryStore } from '../data/PlaybackHistory';
import { NetworkProgressStore } from '../data/NetworkProgressStore';
import { isUnfinishedProgress } from '../data/ContinueWatchingModel';
import { PlaybackCheckpointGate, PlaybackHistoryRecord, VideoPlaybackPreferences } from '../data/PlaybackHistoryModel';
import { resumePositionOf, shouldSavePosition, worthRemembering } from '../data/HomePageModel';
import { continueFrameKey, formatSize } from '../data/MediaInfoModel';
import { MediaInfoProbe } from '../media/MediaInfoProbe';
import { PreferencesLoadResult, PreferencesStore } from '../data/Preferences';
import { FolderTrackEntry, TrackChoice, choiceOf, parentFolderKey, pickTrack } from '../data/FolderTrackModel';
import { saveFolderChoice } from '../data/FolderTracks';
import { IntroOutroEntry, IntroOutroStep, introOutroOf, introOutroStep, introSkipTarget, noticeDue } from '../data/IntroOutroModel';
import { saveIntroOutro } from '../data/IntroOutros';
import { isVideoWatchCompleted } from '../data/WatchCompletionModel';
import {
  syncLocalCompletedToWatchMark,
  syncMediaServerCompletedToWatchMark,
  syncNetworkCompletedToWatchMark
} from '../data/WatchMarkSync';
import {
  AppPreferences,
  Anime4kPreset,
  AudioChannelMode,
  AudioEffectPreset,
  DebandMode,
  SdrToHdrMode,
  DecodeMode,
  DEFAULT_PREFERENCES,
  DeinterlaceMode,
  InterpolationMode,
  MpvGpuBackend,
  mpvGpuContextValue,
  NETWORK_BUFFER_DEFAULT_MB,
  SUBTITLE_FONT_SIZE_DEFAULT,
  ToneMappingMode,
  withPreferences
} from '../data/PreferencesModel';
import { beginDiagnosticSession, currentDiagnosticCorrelationId, recordDiagnostic } from '../diagnostics/DiagnosticLog';
import { PlaybackClockState, PlayerOverlay } from '../components/player/PlayerOverlay';
import { PlayerErrorCard } from '../components/player/PlayerErrorCard';
import { vibrator } from '@kit.SensorServiceKit';
import { PlayerGestureLayer } from '../components/player/PlayerGestureLayer';
import { GlassSurface, publishMaterialPreferences } from '../components/GlassSurface';
import { PlayerKeyAction, resolvePlayerKeyAction } from '../player/PlayerKeymapModel';
import { EXTENDED_PLAYBACK_SPEEDS } from '../player/PlayerUiModel';

const PLAYER_CANVAS: ResourceColor = '#080B10';
const CONTROL_HIDE_DELAY_MS: number = 3500;
const ORIENTATION_OPTIONS: ReadonlyArray<PlayerDisplayOrientation> = ['automatic', 'landscape', 'portrait'];
const ASPECT_OPTIONS: ReadonlyArray<VideoAspectMode> = ['fit', 'fill', 'wide'];
const LIVE_SEEK_THROTTLE_MS: number = 180;
const LIVE_SEEK_MIN_DELTA_MS: number = 400;

interface PlayerRoute {
  readonly media: MediaItem;
  readonly engineId: PlayerEngineId;
  readonly resumePositionMs?: number;
  readonly rememberPlaybackPosition: boolean;
  readonly historyEntry: boolean;
  readonly playlist?: ReadonlyArray<MediaItem>;
  readonly playlistIndex?: number;
  readonly folderKey?: string;
}

class AvSurfaceController extends XComponentController {
  private readonly onCreated: (surfaceId: string) => void;
  private readonly onDestroyed: (surfaceId: string) => void;

  constructor(onCreated: (surfaceId: string) => void, onDestroyed: (surfaceId: string) => void) {
    super();
    this.onCreated = onCreated;
    this.onDestroyed = onDestroyed;
  }

  override onSurfaceCreated(surfaceId: string): void {
    this.onCreated(surfaceId);
  }

  override onSurfaceDestroyed(surfaceId: string): void {
    this.onDestroyed(surfaceId);
  }
}

@Entry
@Component
struct PlayerPage {
  private injectedSystemControls: SystemControls = systemControlsForPage();
  @StorageLink('homeTopInsetVp') private playerTopInsetVp: number = 0;
  @StorageLink('homeBottomInsetVp') private playerBottomInsetVp: number = 0;
  @StorageLink('homeLeftInsetVp') private playerLeftInsetVp: number = 0;
  @StorageLink('homeRightInsetVp') private playerRightInsetVp: number = 0;
  @State private presentation: PlayerControlsSnapshot = createEmptyPlayerControlsSnapshot();
  @State private infoLine: string = '';
  @State private colorTag: string = '';
  @State private audioBadge: string = '';
  @State private chapters: Array<PlayerChapter> = [];
  private chapterGeneration: number = -1;
  private visualGeneration: number = -1;
  private autoOrientedForMedia: boolean = false;
  private userChangedOrientation: boolean = false;
  private enhancementsGeneration: number = -1;
  @State private decodeText: string = '';
  @State private decodeMode: DecodeMode = 'auto';
  @State private mpvGpuBackend: MpvGpuBackend = 'opengl';
  @State private mediaServerQuality: MediaServerQuality | undefined = undefined;
  @State private vodAlternatives: Array<VodStreamCandidate> = [];
  @State private vodActiveCandidateId: string = '';
  @State private vodAutoRetrying: boolean = false;
  @State private vodAutoRetryText: string = '';
  private vodAutoTriedIds: Set<string> = new Set<string>();
  private vodAutoRetrySeq: number = 0;
  @State private activeSniffRequest: VodSniffRequest | undefined = undefined;
  private sniffResolve: ((res: VodActiveSniffResult) => void) | undefined = undefined;
  private sniffReject: ((err: Error) => void) | undefined = undefined;
  private readonly vodSnifferHandler = (request: VodActiveSniffRequest): Promise<VodActiveSniffResult> =>
    this.runPlayerSniff(request);
  @State private anime4kPreset: Anime4kPreset = 'off';
  @State private interpolationMode: InterpolationMode = 'off';
  @State private debandMode: DebandMode = 'off';
  @State private sdrToHdrMode: SdrToHdrMode = 'off';
  @State private sourceIsHdr: boolean = false;
  @State private toneMappingMode: ToneMappingMode = 'auto';
  @State private deinterlaceMode: DeinterlaceMode = 'auto';
  @State private videoColor: MpvVideoColor = DEFAULT_MPV_VIDEO_COLOR;
  @State private videoRotate: VideoRotateDeg = 0;
  @State private videoMirror: VideoMirrorMode = 'none';
  @State private screenshotIncludeSubtitles: boolean = false;
  @State private showStatsOverlay: boolean = false;
  @State private renderStats: MpvRenderStats | undefined = undefined;
  @State private systemPerf: SystemPerfStats | undefined = undefined;
  private perfSampling: boolean = false;
  @State private subtitleFontSize: number = SUBTITLE_FONT_SIZE_DEFAULT;
  @State private subtitlePos: number = 100;
  @State private subtitleAssOverride: boolean = false;
  @State private secondarySubtitleTrackId: string | null = null;
  @State private onlineSubQuery: string = '';
  @State private onlineSubLangFilter: OnlineSubtitleLangFilter = 'all';
  @State private onlineSubItems: Array<OnlineSubtitleItem> = [];
  @State private onlineSubLoading: boolean = false;
  @State private onlineSubError: string = '';
  @State private onlineSubLoadingId: string = '';
  @State private onlineSubAppliedIds: Array<string> = [];
  @State private onlineSubSuggestions: Array<string> = [];
  private onlineSubTrackByItemId: Map<string, string> = new Map<string, string>();
  private onlineSubSearchedOnce: boolean = false;
  private onlineSubSearchSeq: number = 0;
  private onlineSubSessionKey: string = '';
  private autoSubtitleGeneration: number = -1;
  private networkSubtitleGeneration: number = -1;
  private shaderFiles: Anime4kShaderFiles | undefined = undefined;
  private statsTimerId: number | undefined = undefined;
  private onlineBufferTimerId: number | undefined = undefined;
  private lastBufferPollingPhase: string = '';
  private lastObservedControllerPhase: string = '';
  @State private aspectMode: VideoAspectMode = 'fit';
  @State private audioDelayMs: number = 0;
  @State private mpvAudio: MpvPlaybackAudio = DEFAULT_MPV_PLAYBACK_AUDIO;
  @State private videoScale: number = 1;
  @State private surfaceWidth: number = 0;
  @State private surfaceHeight: number = 0;
  @State private zoomScale: number = 1;
  @State private panX: number = 0;
  @State private panY: number = 0;
  @State private freeRotateDeg: number = 0;
  @State private abLoopA: number = -1;
  @State private abLoopB: number = -1;
  @State private repeatOne: boolean = false;
  @State private sleepMinutes: number = 0;
  private sleepTimerId: number | undefined = undefined;
  @State private menuState: PlayerMenuState = CLOSED_MENU;
  @State private routeError: string = '';
  @State private historyRouteError: boolean = false;
  @State private historyReselecting: boolean = false;
  @State private playlistBusy: boolean = false;
  @State private mpvSurfaceReady: boolean = false;
  @State private mpvSurfaceEpoch: number = 0;
  @State private openingBoot: boolean = false;
  @State private btReconnecting: boolean = false;
  private btStallSinceMs: number = 0;
  private btLastRefreshPeersMs: number = 0;
  private btLastAutoReconnectMs: number = 0;
  private btAutoReconnectCount: number = 0;
  private btLastObservedPosMs: number = -1;
  private btBufferPollInFlight: boolean = false;
  @State private seekLoading: boolean = false;
  private seekLoadingDelayTimer: number = -1;
  private seekLoadingSafetyTimer: number = -1;
  private pendingSeekTargetMs: number = -1;
  private seekCommitFinished: boolean = false;
  private bufferedMs: number = 0;
  @State private playbackClock: PlaybackClockState = new PlaybackClockState();
  private lastGestureTransformMs: number = 0;
  private lastColorUpdateMs: number = 0;
  private pendingColorUpdate: MpvVideoColor | undefined = undefined;
  private colorFlushTimer: number = -1;
  private sdrToHdrRedrawTimer: number = -1;
  @State private bufferSpeedText: string = '';
  private gestureOsdTimer: number = -1;
  @State private osdText: string = '';
  @State private osdMeterKind: '' | 'brightness' | 'volume' = '';
  @State private osdMeterPercent: number = 0;
  @State private osdMeterMax: number = 100;
  @State private systemVolumeLevel: number = -1;
  @State private liveSystemVolumePercent: number | undefined = undefined;
  private systemVolumeMin: number = 0;
  private systemVolumeMax: number = 15;
  private streamVolumeListener: ((event: audio.StreamVolumeEvent) => void) | undefined = undefined;
  @State private playbackTapFeedback: PlaybackTapFeedback = '';
  private lastDoubleTapAt: number = 0;
  private lastDoubleTapZone: TapZone | '' = '';
  private doubleTapAccumSec: number = 0;
  private seekStartPosMs: number = 0;
  private playbackTapPending: boolean = false;
  @State private ended: boolean = false;
  @State private autoNext: boolean = false;
  @State private gesturesEnabled: boolean = true;
  @State private trackSnapshot: TrackSubtitleSnapshot = new TrackSubtitlePresenter(new MpvTrackSubtitlePort()).getSnapshot();

  @State private avSurfaceMounted: boolean = false;
  private readonly avSurfaceController: XComponentController = new AvSurfaceController(
    (surfaceId: string): void => this.onAvSurfaceLoad(surfaceId),
    (surfaceId: string): void => this.onAvSurfaceDestroy(surfaceId)
  );
  private avSurfaceId: string = '';
  private avSurfaceWaiter: ((ready: boolean) => void) | undefined = undefined;
  private mpvSurfaceController: Player | undefined = undefined;
  private readonly pipController: PlayerPipController = new PlayerPipController();
  @State private pipSupported: boolean = false;
  @State private pipActive: boolean = false;
  // True from the PiP request until it ends: the surface is shown unscaled so the small window keeps the video ratio.
  @State private pipLayout: boolean = false;
  private pipRequested: boolean = false;
  private pageShown: boolean = true;
  @State private engineSwitchPending: boolean = false;
  @State private retryInFlight: boolean = false;
  private leavingPlayback: boolean = false;
  private readonly avSessionAdapter: PlayerAvSessionAdapter = new PlayerAvSessionAdapter();
  private readonly trackCommandPort: MpvTrackSubtitlePort = new MpvTrackSubtitlePort();
  private readonly trackPresenter: TrackSubtitlePresenter = new TrackSubtitlePresenter(this.trackCommandPort as TrackSubtitleCommandPort);
  private readonly subtitlePicker: DocumentViewSubtitlePicker = new DocumentViewSubtitlePicker();
  private readonly videoPicker: DocumentViewPickerAdapter = new DocumentViewPickerAdapter();
  private readonly controller: PlayerController = createLocalPlayerController(
    (): string => this.avSurfaceId,
    (player: Player | undefined): void => {
      this.mpvSurfaceController = player;
      if (player !== undefined) {
        this.mpvSurfaceEpoch += 1;
      }
      this.mpvSurfaceReady = player !== undefined;
      this.trackCommandPort.attachPlayer(player);
    },
    (): void => this.trackCommandPort.releaseExternalAudio(),
    (): 'ohos' | 'ohosvk' => {
      this.trackCommandPort.setGpuBackend(this.prefs.mpvGpuBackend);
      return mpvGpuContextValue(this.prefs.mpvGpuBackend);
    },
    (): boolean => isPlayerAbilityBackground() && this.prefs.backgroundPlayback === true && !this.pipRequested,
    (gpuContext: 'ohos' | 'ohosvk'): string | undefined => {
      const hostContext: common.Context | undefined = this.getUIContext().getHostContext();
      if (hostContext === undefined) return undefined;
      return prepareMpvConfigDir((hostContext as common.UIAbilityContext).cacheDir, gpuContext);
    }
  );
  private readonly presenter: ControllerPlayerPresenter = new ControllerPlayerPresenter(this.controller, this.injectedSystemControls);
  @State private routePlaylist: Array<MediaItem> = [];
  @State private routePlaylistIndex: number = -1;
  private routeMedia: MediaItem | undefined = undefined;
  private routeFolderKey: string | undefined = undefined;
  private routeEngineId: PlayerEngineId | undefined = undefined;
  private routeResumePositionMs: number | undefined = undefined;
  private routeHasResume: boolean = false;
  private historyOpenPending: boolean = false;
  private rememberPlaybackPosition: boolean = true;
  private btStream: boolean = false;
  private openStarted: boolean = false;
  private readonly seekCoordinator: SeekCommitCoordinator = new SeekCommitCoordinator();
  private readonly checkpointGate: PlaybackCheckpointGate = new PlaybackCheckpointGate(10000);
  private historyStore: PlaybackHistoryStore | undefined = undefined;
  private pendingNoticeGeneration: number | undefined = undefined;
  private pendingResumeNoticeMs: number | undefined = undefined;
  @State private notice: string = '';
  @State private noticeActionLabel: string = '';
  private noticeAction: (() => void) | undefined = undefined;
  private networkProgressStore: NetworkProgressStore | undefined = undefined;
  private lastNetworkProgressAt: number = 0;
  private lastVodProgressAt: number = 0;
  private readonly mediaServerSync: MediaServerProgressSync = new MediaServerProgressSync();
  private lastMediaServerPhase: string = '';
  private lastMediaServerGeneration: number = -1;
  private currentVideoHistory: PlaybackHistoryRecord | undefined = undefined;
  private currentVideoPrefs: VideoPlaybackPreferences | undefined = undefined;
  private appliedPrefsGeneration: number = -1;
  private preferencesLoaded: Promise<void> = Promise.resolve();
  private prefs: AppPreferences = DEFAULT_PREFERENCES;
  @State private introOutro: IntroOutroEntry | undefined = undefined;
  private lastPersistedFingerprint: string = '';
  private autoHideMachine: ControlsAutoHideMachine | undefined = undefined;
  private lockAutoHideTimer: number | undefined = undefined;
  private lastAutoHideBlockerKey: string = '';
  private lastSystemBarsVisible: boolean | undefined = undefined;
  private unsubscribePresenter: (() => void) | undefined = undefined;
  private unsubscribeTrackPresenter: (() => void) | undefined = undefined;
  private unsubscribeController: (() => void) | undefined = undefined;
  private trackSessionKey: string = '';
  private pageActive: boolean = false;
  private subtitlePickerInFlight: boolean = false;
  private teardownPending: boolean = false;
  private teardownCompleted: boolean = false;
  private completedGeneration: number | undefined = undefined;
  private syncedCompletedGeneration: number = -1;
  private mediaServerMarkedPlayedGeneration: number = -1;
  private introHandled: number | undefined = undefined;
  private speedBeforeLongPress: number | undefined = undefined;
  private hapticUnavailable: boolean = false;
  private osdClearTimer: number | undefined = undefined;
  private noticeClearTimer: number | undefined = undefined;
  private lastLiveSeekAtMs: number = 0;
  private lastLiveSeekPosMs: number = -1;
  private liveSeekInFlight: boolean = false;
  private lastLiveSeekAt: number = 0;
  private lastLiveSeekMs: number = -1;
  private lastMetaKey: string = '';
  private lastPipKey: string = '';
  private wasPlayingBeforeSeek: boolean = false;
  private resumeAfterSliderDrag: boolean = false;
  private lastSeekBarInteractAt: number = 0;
  @State private sliderDragging: boolean = false;
  @State private snappedChapterIndex: number = -1;
  @State private canvasWidthVp: number = 0;
  @State private canvasHeightVp: number = 0;

  aboutToAppear(): void {
    beginDiagnosticSession();
    recordDiagnostic({ level: 'info', category: 'page', eventCode: 'PAGE_APPEAR' });
    this.pageActive = true;
    const route = this.readRoute();
    if (route === undefined) {
      this.routeError = '播放页面参数无效，请从首页选择视频和播放引擎。';
      return;
    }
    this.routeError = '';
    this.routeMedia = route.media;
    this.mediaServerQuality = MediaServerPlaybackLeaseRegistry.isLeaseUri(route.media.uri)
      ? MediaServerPlaybackLeaseRegistry.qualityOf(route.media.uri)
      : undefined;
    this.syncVodRouteState(route.media.uri);
    VodPlaybackLeaseRegistry.registerActiveSniffer(this.vodSnifferHandler);
    this.btStream = btPlayerPlayback(route.media.uri) !== undefined;
    const netId = WebDavPlaybackLeaseRegistry.progressIdentity(route.media.uri);
    const msServerId: string | undefined = MediaServerPlaybackLeaseRegistry.serverIdOf(route.media.uri);
    this.routeFolderKey = route.folderKey ?? (netId !== undefined
      ? `net:${netId.serverId}:${netId.path.substring(0, Math.max(0, netId.path.lastIndexOf('/')))}`
      : (msServerId !== undefined ? `ms:${msServerId}` : parentFolderKey(route.media.uri)));
    this.routeEngineId = route.engineId;
    this.avSurfaceMounted = route.engineId === 'avplayer';
    this.routeResumePositionMs = route.resumePositionMs;
    this.routePlaylist = route.playlist ? route.playlist.slice() : [];
    this.routePlaylistIndex = route.playlistIndex ?? -1;
    this.routeHasResume = route.resumePositionMs !== undefined;
    this.historyOpenPending = route.historyEntry || this.routeHasResume;
    if (this.btStream || this.isAnyNetworkLeaseUri(route.media.uri)) this.historyOpenPending = false;
    this.historyRouteError = false;
    this.rememberPlaybackPosition = route.rememberPlaybackPosition;
    this.mediaServerSync.setEnabled(this.rememberPlaybackPosition);
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext !== undefined) {
      const ctx: common.UIAbilityContext = hostContext as common.UIAbilityContext;
      this.historyStore = new PlaybackHistoryStore(ctx);
      this.pipSupported = this.pipController.isAvailable();
      void this.avSessionAdapter.start(ctx, {
        onPlay: () => this.setSystemPlayback(true),
        onPause: () => this.setSystemPlayback(false),
        onPlayNext: () => { void this.movePlaylist(1, true); },
        onPlayPrevious: () => { void this.movePlaylist(-1, true); },
        onSeek: (positionMs: number) => {
          if (!this.canUseSystemPlayback() || !Number.isFinite(positionMs) || positionMs < 0) return;
          this.notifyMediaServerSeek(positionMs);
          this.beginSeekLoading(positionMs);
          void this.presenter.commitSeek(positionMs).catch((): void => {}).finally((): void => {
            if (this.pendingSeekTargetMs !== positionMs) return;
            this.seekCommitFinished = true;
            if (!this.isNetworkMedia() && !this.seekLoading) {
              this.clearSeekLoading();
            }
          });
        },
        onAbilityBackgroundChange: (background: boolean): void => this.handleAbilityBackgroundChange(background)
      });
      this.shaderFiles = new Anime4kShaderFiles(ctx);
      this.trackCommandPort.setSubtitleFontsDir(getSubtitleFontsDir(ctx.filesDir));
      this.preferencesLoaded = new PreferencesStore(ctx).load().then((loaded: PreferencesLoadResult): void => {
        if (!this.pageActive) return;
        this.prefs = loaded.settings;
        const bufferMb: number = loaded.settings.networkBufferMb ?? NETWORK_BUFFER_DEFAULT_MB;
        WebDavPlaybackLeaseRegistry.setDefaultBufferMb(bufferMb);
        MediaServerPlaybackLeaseRegistry.setDefaultBufferMb(bufferMb);
        this.mediaServerSync.setEnabled(this.rememberPlaybackPosition && loaded.settings.rememberPlaybackPosition !== false);
        this.introOutro = this.routeFolderKey === undefined ? undefined : introOutroOf(loaded.settings.introOutros, this.routeFolderKey);
        this.gesturesEnabled = loaded.settings.gesturesEnabled ?? true;
        this.decodeMode = loaded.settings.decodeMode ?? 'auto';
        this.mpvGpuBackend = loaded.settings.mpvGpuBackend ?? 'opengl';
        this.trackCommandPort.setGpuBackend(this.mpvGpuBackend);
        this.anime4kPreset = loaded.settings.anime4kPreset ?? 'off';
        this.interpolationMode = loaded.settings.interpolationMode ?? 'off';
        this.debandMode = loaded.settings.debandMode ?? 'off';
        this.sdrToHdrMode = loaded.settings.sdrToHdrMode ?? 'off';
        this.toneMappingMode = loaded.settings.toneMappingMode ?? 'auto';
        this.deinterlaceMode = loaded.settings.deinterlaceMode ?? 'auto';
        this.screenshotIncludeSubtitles = loaded.settings.screenshotIncludeSubtitles ?? false;
        this.showStatsOverlay = loaded.settings.showStatsOverlay ?? false;
        this.subtitleFontSize = loaded.settings.subtitleFontSize ?? SUBTITLE_FONT_SIZE_DEFAULT;
        this.subtitleAssOverride = loaded.settings.subtitleAssOverride ?? false;
        this.trackCommandPort.setPreferredDecodeMode(this.decodeMode);
        this.trackCommandPort.applySubtitleStyle(loaded.settings);
        this.trackCommandPort.setInterpolation(this.interpolationMode);
        this.trackCommandPort.setDeband(this.debandMode);
        this.trackCommandPort.setSdrToHdr(this.sdrToHdrMode, this.sourceIsHdr);
        this.trackCommandPort.setToneMapping(this.toneMappingMode);
        this.trackCommandPort.setDeinterlace(this.deinterlaceMode);
        this.mpvAudio = this.trackCommandPort.resetPlaybackAudio(loaded.settings);
        void this.applyAnime4kPreset(this.anime4kPreset);
        if (this.mpvSurfaceReady) this.trackCommandPort.setDecodeMode(this.decodeMode);
        this.syncStatsPolling();
        publishMaterialPreferences(loaded.settings.immersiveMaterialEnabled ?? true,
          loaded.settings.immersiveMaterialLevel ?? 'adaptive');
      }).catch((): void => { this.openingBoot = false; });
    }
    this.presentation = this.presenter.getSnapshot();
    this.syncPlaybackClock(this.presentation);
    this.initSystemVolumeTracking();
    const initialBrightness: number | undefined = this.readSystemBrightnessPercent();
    const initialVolume: number | undefined = this.readSystemVolumePercent();
    if (initialBrightness !== undefined || initialVolume !== undefined) {
      this.presenter.syncInitialSystemLevels(initialBrightness, initialVolume);
    }
    void this.injectedSystemControls.readCurrentLevels?.().then((levels: SystemControlLevels): void => {
      if (this.pageActive) this.presenter.syncInitialSystemLevels(levels.brightnessPercent, levels.volumePercent);
    }).catch((): void => { this.openingBoot = false; });
    const timerDriver: TimeoutDriver = {
      schedule: (callback: () => void, delayMs: number): number => setTimeout(callback, delayMs),
      cancel: (handle: number): void => clearTimeout(handle)
    };
    this.autoHideMachine = new ControlsAutoHideMachine(timerDriver, (): void => {
      recordDiagnostic({ level: 'debug', category: 'page', eventCode: 'CONTROLS_AUTO_HIDE', state: 'success' });
      if (this.pageActive) this.presenter.setControlsVisible(false);
    });
    this.unsubscribePresenter = this.presenter.subscribe((snapshot: PlayerControlsSnapshot): void => {
      this.syncPlaybackClock(snapshot);
      const previous: PlayerControlsSnapshot = this.presentation;
      if (!isClockOnlySnapshotDiff(previous, snapshot)) {
        this.presentation = snapshot;
      }
      if (this.showStatsOverlay && (previous.phase !== snapshot.phase || previous.engineId !== snapshot.engineId)) {
        this.syncStatsPolling();
      }
      if (previous.phase !== snapshot.phase || previous.engineId !== snapshot.engineId) {
        this.syncOnlineBufferPolling();
      }
      this.syncSystemBars(snapshot.controlsVisible && !snapshot.locked);
      if (this.pageActive && shouldRevealControlsForError(snapshot.phase, snapshot.controlsVisible)) {
        this.presenter.setControlsVisible(true);
        this.lastAutoHideBlockerKey = '';
      }
      if (this.historyOpenPending && snapshot.phase === 'error') {
        this.historyOpenPending = false;
        this.historyRouteError = true;
      } else if (this.historyOpenPending &&
        (snapshot.phase === 'ready' || snapshot.phase === 'playing' || snapshot.phase === 'paused' || snapshot.phase === 'buffering')) {
        this.historyOpenPending = false;
        this.historyRouteError = false;
      }
      this.refreshAutoHide();
      if (snapshot.engineId !== undefined && snapshot.engineId !== this.routeEngineId) {
        this.routeEngineId = snapshot.engineId;
      }
    });
    void this.presenter.setFullscreen(true);
    this.unsubscribeTrackPresenter = this.trackPresenter.subscribe((snapshot: TrackSubtitleSnapshot): void => {
      if (this.pageActive) this.trackSnapshot = snapshot;
    });
    this.trackCommandPort.setListener((snapshot: MpvTrackSnapshot | undefined): void => {
      if (!this.pageActive || snapshot === undefined) return;
      const context: TrackSubtitleCommandContext | undefined = this.trackPresenter.getCommandContext();
      if (context !== undefined && context.engineId === 'mpv') {
        if (snapshot.hasDiscoveredTracks && this.trackPresenter.applyDiscoveredTracks(context,
          snapshot.audio.concat(snapshot.externalAudio), snapshot.subtitles)) {
          void this.restoreVideoPreferences(this.controller.getState(), snapshot);
        }
      }
    });
    this.trackCommandPort.setChapterListener(() => {
      const state: PlayerState = this.controller.getState();
      if (this.pageActive && state.engineId === 'mpv' && state.generation === this.chapterGeneration) {
        this.chapters = this.trackCommandPort.readChapters();
      }
    });
    this.unsubscribeController = this.controller.subscribe((state: PlayerState): void => {
      this.syncScreenAwake(state);
      if (state.generation !== this.visualGeneration) {
        this.visualGeneration = state.generation;
        this.stopOnlineBufferPolling();
        this.autoOrientedForMedia = false;
        this.zoomScale = 1;
        this.panX = 0;
        this.panY = 0;
        this.freeRotateDeg = 0;
        this.cancelActiveSeek();
        this.trackCommandPort.clearSessionExternalSubtitles();
        this.resetOnlineSubtitles();
        this.abLoopA = -1;
        this.abLoopB = -1;
        this.trackCommandPort.clearAbLoop();
        this.videoColor = DEFAULT_MPV_VIDEO_COLOR;
        this.videoRotate = 0;
        this.videoMirror = 'none';
        this.trackCommandPort.resetSessionVideoTransforms();
        if (this.routeMedia !== undefined) {
          WebDavPlaybackLeaseRegistry.clearCachedSubtitles(this.routeMedia.uri);
          MediaServerPlaybackLeaseRegistry.clearCachedSubtitles(this.routeMedia.uri);
        }
      }
      if (state.media !== undefined) {
        this.avSessionAdapter.updateMetadata(state.media.id, state.media.title, state.durationMs);
        this.avSessionAdapter.updatePlaybackState(state.phase, state.positionMs, state.playbackRate);
      }
      this.avSessionAdapter.updateBackgroundPlayback(this.allowsBackgroundPlayback(state), state.phase);
      this.pipController.updatePlaybackState(state.phase === 'playing' || state.phase === 'buffering');
      const pipKey: string = `${state.generation}|${state.engineId ?? ''}|${state.phase}|${state.mediaPlaybackInfo.videoWidthPx}x${state.mediaPlaybackInfo.videoHeightPx}`;
      if (pipKey !== this.lastPipKey) {
        this.lastPipKey = pipKey;
        this.preparePip(state);
      }
      const metaKey: string = `${state.generation}|${state.engineId ?? ''}|${state.mediaPlaybackInfo.videoWidthPx}x${state.mediaPlaybackInfo.videoHeightPx}|${state.mediaPlaybackInfo.videoCodec}|${state.mediaPlaybackInfo.audioCodec}|${state.mediaPlaybackInfo.videoFrameRateHundredths}|${state.mediaPlaybackInfo.videoBitrateBps}|${state.mediaPlaybackInfo.hdrType}|${state.mediaPlaybackInfo.videoPrimaries}|${state.mediaPlaybackInfo.videoTransfer}|${state.mediaPlaybackInfo.videoMatrix}|${state.mediaPlaybackInfo.dolbyVisionProfile}|${state.outputInfo.hardwareDecodeEnabled}|${state.outputInfo.videoOutputPrimaries}|${state.outputInfo.videoOutputTransfer}|${state.outputInfo.videoOutputMatrix}`;
      if (metaKey !== this.lastMetaKey) {
        this.lastMetaKey = metaKey;
        this.infoLine = formatPlayerInfoLine(state);
        this.colorTag = formatColorGamutTag(state);
        const hdrSource: boolean = isHdrVideoSource(state);
        if (hdrSource !== this.sourceIsHdr) {
          this.sourceIsHdr = hdrSource;
          this.trackCommandPort.setSourceIsHdr(hdrSource);
        }
        this.audioBadge = formatAudioBadge(state);
        this.decodeText = decodeLabel(state.outputInfo.hardwareDecodeEnabled);
        this.recomputeVideoScale(state);
        const vw: number | 'unknown' = state.mediaPlaybackInfo.videoWidthPx;
        const vh: number | 'unknown' = state.mediaPlaybackInfo.videoHeightPx;
        if (vw !== 'unknown' && vh !== 'unknown') {
          this.maybeAutoLandscape(vw, vh);
        }
      }
      this.syncTrackSession(state);
      if (this.btStream && state.positionMs > 0 && this.routeMedia !== undefined) {
        noteBtPlayerPosition(this.routeMedia.uri, state.positionMs, state.durationMs);
      }
      if (WebDavPlaybackLeaseRegistry.isLeaseUri(this.routeMedia?.uri ?? '')) void this.persistNetworkProgress(state).catch((): void => {});
      this.syncMediaServerProgress(state);
      const previousPhase: string = this.lastObservedControllerPhase;
      this.lastObservedControllerPhase = state.phase;
      if (previousPhase !== 'paused' && state.phase === 'paused' && VodPlaybackLeaseRegistry.isLeaseUri(this.routeMedia?.uri ?? '')) {
        this.lastVodProgressAt = Date.now();
        void this.persistVodProgress(state).catch((): void => {});
      } else if (state.phase === 'playing' && VodPlaybackLeaseRegistry.isLeaseUri(this.routeMedia?.uri ?? '') &&
        state.positionMs >= 5000 && Date.now() - this.lastVodProgressAt >= 15000) {
        this.lastVodProgressAt = Date.now();
        void this.persistVodProgress(state).catch((): void => {});
      }
      if (this.seekLoading || this.pendingSeekTargetMs >= 0) {
        if (state.phase === 'error' || state.phase === 'ended' || state.phase === 'stopped') {
          this.clearSeekLoading();
        } else if (previousPhase === 'buffering' && (state.phase === 'playing' || state.phase === 'paused')) {
          this.clearSeekLoading();
        } else if (this.seekLoading && this.seekCommitFinished && state.phase === 'playing' &&
          this.pendingSeekTargetMs >= 0 && state.positionMs > this.pendingSeekTargetMs + 150) {
          this.clearSeekLoading();
        }
      }
      this.syncOnlineBufferPolling();
      this.syncForegroundMpvState(state);
      if (state.phase === 'error') {
        this.cancelActiveSeek();
        if (state.error?.code !== 'VOD_CANDIDATE_SUPERSEDED' && state.error?.message !== 'VOD_CANDIDATE_SUPERSEDED') {
          this.scheduleVodSameSourceAutoRetry();
        }
      }
      if (state.phase === 'playing') this.completedGeneration = undefined; // replay: re-arm the next real ending
      if (state.phase !== 'ended' && this.completedGeneration !== state.generation) this.ended = false; // outro keeps its end screen
      this.applyIntroOutro(state);
      if (noticeDue(this.pendingNoticeGeneration, state.generation, state.phase === 'playing')) {
        this.pendingNoticeGeneration = undefined;
        this.showTopNotice('已跳过片头', '回到片头', (): void => {
          void this.controller.seek(0).catch((): void => {});
        }, 3500);
      } else if (this.pendingResumeNoticeMs !== undefined && state.phase === 'playing') {
        const resumedMs: number = this.pendingResumeNoticeMs;
        this.pendingResumeNoticeMs = undefined;
        this.showTopNotice(`已从 ${formatPlaybackTime(resumedMs)} 继续播放`, '从头播放', (): void => {
          void this.controller.seek(0).then((): Promise<void> => this.controller.play()).catch((): void => {});
        }, 3500);
      }
      if (state.phase === 'ended') this.handlePlaybackEnded(state);
      else if (state.phase === 'paused' || state.phase === 'error') void this.persistCurrentPlaybackHistory(true);
      else if (state.phase === 'playing') void this.persistCurrentPlaybackHistory(false);
    });
    this.openWhenReady();
  }

  private syncScreenAwake(state: PlayerState): void {
    this.injectedSystemControls.setKeepScreenOn?.(this.pageShown && !this.teardownCompleted &&
      (state.phase === 'playing' || state.phase === 'buffering'));
  }

  private syncForegroundMpvState(state: PlayerState): void {
    if (!this.pageActive || state.engineId !== 'mpv' || !this.canRestoreVideoPreferences(state)) return;
    if (state.generation !== this.chapterGeneration) {
      this.chapterGeneration = state.generation;
      this.chapters = this.trackCommandPort.readChapters();
    }
    if (state.generation !== this.enhancementsGeneration) {
      // MPV publishes ready after file-loaded; the port also observes FPS reported later.
      this.enhancementsGeneration = state.generation;
      const hdrSource: boolean = isHdrVideoSource(state);
      this.sourceIsHdr = hdrSource;
      this.trackCommandPort.setSourceIsHdr(hdrSource);
      this.syncMpvViewportTransform();
      this.trackCommandPort.reapplyEnhancements();
      this.trackCommandPort.refresh();
      if (state.media !== undefined && !this.btStream) void this.trackCommandPort.discoverExternalAudio(state.media).catch((): void => {});
    }
    if (state.generation !== this.autoSubtitleGeneration) {
      void this.loadAutoSiblingSubtitles(state);
    }
    if (state.generation !== this.networkSubtitleGeneration && this.isAnyNetworkLeaseUri(state.media?.uri)) {
      this.networkSubtitleGeneration = state.generation;
      void this.loadNetworkSubtitles(state);
    }
  }

  private beginSeekLoading(targetMs: number): void {
    this.clearSeekLoading();
    this.pendingSeekTargetMs = targetMs;
    this.seekCommitFinished = false;
    if (this.isNetworkMedia()) {
      this.seekLoading = true;
      if (this.onlineBufferTimerId === undefined) {
        this.syncOnlineBufferPolling();
      } else {
        this.refreshOnlineBufferProgress();
      }
    } else {
      this.seekLoadingDelayTimer = setTimeout((): void => {
        this.seekLoadingDelayTimer = -1;
        if (this.pageActive && !this.teardownCompleted && this.pendingSeekTargetMs >= 0) {
          this.seekLoading = true;
        }
      }, 120);
    }
    const safetyMs: number = this.isNetworkMedia() ? 15000 : 2500;
    this.seekLoadingSafetyTimer = setTimeout((): void => {
      this.seekLoadingSafetyTimer = -1;
      this.clearSeekLoading();
    }, safetyMs);
  }

  private clearSeekLoading(): void {
    if (this.seekLoadingDelayTimer !== -1) {
      clearTimeout(this.seekLoadingDelayTimer);
      this.seekLoadingDelayTimer = -1;
    }
    if (this.seekLoadingSafetyTimer !== -1) {
      clearTimeout(this.seekLoadingSafetyTimer);
      this.seekLoadingSafetyTimer = -1;
    }
    this.seekLoading = false;
    this.pendingSeekTargetMs = -1;
    this.seekCommitFinished = false;
  }

  private cancelActiveSeek(): void {
    this.clearSeekLoading();
    this.sliderDragging = false;
    this.resumeAfterSliderDrag = false;
    this.wasPlayingBeforeSeek = false;
    this.snappedChapterIndex = -1;
    this.lastLiveSeekAt = 0;
    this.lastLiveSeekMs = -1;
    this.osdText = '';
    this.seekCoordinator.cancel();
    this.presenter.cancelSeekPreview();
  }

  onPageShow(): void {
    this.pageShown = true;
    const state: PlayerState = this.controller.getState();
    this.syncScreenAwake(state);
    this.pageActive = true;
    this.teardownPending = false;
    this.syncTrackSession(state);
    this.syncForegroundMpvState(state);
    this.syncStatsPolling();
    this.syncOnlineBufferPolling();
    recordDiagnostic({ level: 'debug', category: 'page', eventCode: 'PAGE_SHOW',
      controllerGeneration: state.generation });
  }

  onPageHide(): void {
    this.pageShown = false;
    this.cancelActiveSniff();
    this.injectedSystemControls.setKeepScreenOn?.(false);
    this.finishAvSurfaceWait(false);
    this.autoNext = false;
    this.handleLongPressEnd();
    this.stopStatsPolling();
    this.stopOnlineBufferPolling();
    this.resetBtStallState(true);
    this.clearSeekLoading();
    this.clearOsdTimer();
    this.cancelActiveSeek();
    if (!this.subtitlePickerInFlight && !this.pipRequested) {
      void this.persistCurrentPlaybackHistory(true);
      if (WebDavPlaybackLeaseRegistry.isLeaseUri(this.routeMedia?.uri ?? '')) {
        void this.persistNetworkProgress(this.controller.getState(), true).catch((): void => {});
      }
      if (VodPlaybackLeaseRegistry.isLeaseUri(this.routeMedia?.uri ?? '')) {
        void this.persistVodProgress(this.controller.getState()).catch((): void => {});
      }
      this.syncMediaServerProgressOnHide(this.controller.getState());
      this.pageActive = false;
    }
    recordDiagnostic({ level: 'debug', category: 'page', eventCode: 'PAGE_HIDE',
      controllerGeneration: this.controller.getState().generation });
  }

  aboutToDisappear(): void {
    recordDiagnostic({ level: 'info', category: 'page', eventCode: 'PAGE_DISAPPEAR',
      controllerGeneration: this.controller.getState().generation });
    this.clearSdrToHdrRedrawTimer();
    if (this.subtitlePickerInFlight) {
      this.teardownPending = true;
      return;
    }
    this.stopSystemVolumeTracking();
    this.teardownPlayer();
  }

  private handleKeyEvent(event: KeyEvent): void {
    if (event.type !== KeyType.Down) return;
    const action: PlayerKeyAction | undefined = resolvePlayerKeyAction(event.keyCode, false);
    if (action === undefined) return;
    event.stopPropagation();
    if (this.presentation.locked) {
      if (action === 'escape') { this.showControls(); this.showTransientOsd('屏幕已锁定'); }
      return;
    }
    if (action === 'escape') {
      if (!this.consumeInPageBack()) void this.leavePlayback();
      return;
    }
    if (action === 'toggle-play') { void this.toggleFromDoubleTap(); return; }
    const stepMs: number = (this.prefs.seekStepSeconds ?? 10) * 1000;
    if (action === 'seek-back' || action === 'seek-forward') {
      if (!canSeekByGesture(this.presentation.durationMs)) return;
      this.ended = false;
      const deltaMs: number = action === 'seek-back' ? -stepMs : stepMs;
      this.notifyMediaServerSeek(clampSeekPosition(this.playbackClock.positionMs + deltaMs, this.playbackClock.durationMs));
      void this.presenter.skipBy(deltaMs);
      this.showTransientOsd(action === 'seek-back' ? `后退 ${Math.round(stepMs / 1000)} 秒` : `前进 ${Math.round(stepMs / 1000)} 秒`);
      return;
    }
    if (action === 'volume-up' || action === 'volume-down') {
      const maxVol: number = this.presentation.engineId === 'mpv' ? this.mpvAudio.boostPercent : 100;
      const cur: number = boostedSliderValue(this.liveSystemVolumePercent ?? this.presentation.volumePercent,
        this.presentation.engineId === 'mpv' ? this.mpvAudio.gainPercent : 100) ?? 50;
      const next: number = Math.max(0, Math.min(maxVol, cur + (action === 'volume-up' ? 5 : -5)));
      this.setVolumeFromUi(next);
      this.showTransientOsd(`音量 ${next}%`);
      return;
    }
    if (action === 'speed-up' || action === 'speed-down') {
      const rates: ReadonlyArray<number> = EXTENDED_PLAYBACK_SPEEDS;
      const idx: number = rates.findIndex((r: number): boolean => Math.abs(r - this.presentation.playbackRate) < 0.02);
      const nextIdx: number = Math.max(0, Math.min(rates.length - 1, (idx >= 0 ? idx : 2) + (action === 'speed-up' ? 1 : -1)));
      const nextRate: number = rates[nextIdx];
      void this.presenter.setPlaybackRate(nextRate);
      this.showTransientOsd(`${nextRate}×`);
      return;
    }
    if (action === 'screenshot') { void this.saveScreenshot(); return; }
    if (action === 'cycle-aspect') {
      const i: number = ASPECT_OPTIONS.indexOf(this.aspectMode);
      const nextMode: VideoAspectMode = ASPECT_OPTIONS[(i + 1) % ASPECT_OPTIONS.length];
      this.setAspectMode(nextMode);
      return;
    }
    if (action === 'cycle-subtitle' && this.trackSnapshot.subtitles.tracks.length > 0) {
      const tracks: ReadonlyArray<TrackDescriptor> = this.trackSnapshot.subtitles.tracks;
      const curIdx: number = tracks.findIndex((t: TrackDescriptor): boolean => t.id === this.trackSnapshot.selectedSubtitleTrackId);
      const nextTrack: TrackDescriptor = tracks[(curIdx + 1) % tracks.length];
      void this.trackPresenter.selectSubtitleTrack(nextTrack.id);
      this.showTransientOsd(`字幕：${nextTrack.displayLabel}`);
      return;
    }
    if (action === 'cycle-audio' && this.trackSnapshot.audio.tracks.length > 0) {
      const tracks: ReadonlyArray<TrackDescriptor> = this.trackSnapshot.audio.tracks;
      const curIdx: number = tracks.findIndex((t: TrackDescriptor): boolean => t.id === this.trackSnapshot.selectedAudioTrackId);
      const nextTrack: TrackDescriptor = tracks[(curIdx + 1) % tracks.length];
      void this.trackPresenter.selectAudioTrack(nextTrack.id);
      this.showTransientOsd(`音轨：${nextTrack.displayLabel}`);
    }
  }

  onBackPress(): boolean {
    if (this.consumeInPageBack()) return true;
    if (this.leavingPlayback) return true;
    if (!this.pipRequested && !this.pipController.hasWindow() && !this.isNetworkMedia()) return false;
    void this.leavePlayback();
    return true;
  }

  private consumeInPageBack(): boolean {
    if (this.presentation.locked) {
      this.showControls();
      this.getUIContext().getPromptAction().showToast({ message: '屏幕已锁定' });
      return true;
    }
    const step = stepBackMenu(this.menuState);
    if (step.consumed) {
      this.menuState = step.next;
      this.refreshAutoHide(true);
      return true;
    }
    if (this.presentation.fullscreen && !this.pipRequested) {
      void this.presenter.setFullscreen(false);
    }
    return false;
  }

  private teardownPlayer(): void {
    if (this.teardownCompleted) return;
    this.teardownCompleted = true;
    this.resetVodAutoRetry();
    this.cancelActiveSniff();
    VodPlaybackLeaseRegistry.unregisterActiveSniffer(this.vodSnifferHandler);
    this.injectedSystemControls.setKeepScreenOn?.(false);
    if (this.btStream && this.routeMedia !== undefined) {
      notifyPlaybackHistoryChanged();
      const btState: PlayerState = this.controller.getState();
      const btDone: boolean = isVideoWatchCompleted(
        btState.positionMs,
        btState.durationMs,
        btState.phase === 'ended',
        this.introOutro?.outroMs,
        this.chapters
      );
      void stopBtPlayerPlayback(this.routeMedia.uri, btDone ? 0 : undefined).catch((): void => {});
    }
    this.pageActive = false;
    this.finishAvSurfaceWait(false);
    this.handleLongPressEnd();
    this.trackCommandPort.cancelExternalAudioLoad();
    void this.avSessionAdapter.release();
    this.clearOsdTimer();
    clearTimeout(this.gestureOsdTimer);
    if (this.colorFlushTimer !== -1) {
      clearTimeout(this.colorFlushTimer);
      this.colorFlushTimer = -1;
    }
    this.clearSdrToHdrRedrawTimer();
    this.clearLockAutoHide();
    this.clearSleepTimer();
    if (this.noticeClearTimer !== undefined) {
      clearTimeout(this.noticeClearTimer);
      this.noticeClearTimer = undefined;
    }
    this.stopStatsPolling();
    this.stopOnlineBufferPolling();
    this.resetBtStallState(true);
    this.clearSeekLoading();
    this.captureContinueFrame();
    void this.persistCurrentPlaybackHistory(true);
    if (WebDavPlaybackLeaseRegistry.isLeaseUri(this.routeMedia?.uri ?? '')) {
      void this.persistNetworkProgress(this.controller.getState(), true).catch((): void => {});
    }
    if (VodPlaybackLeaseRegistry.isLeaseUri(this.routeMedia?.uri ?? '')) {
      void this.persistVodProgress(this.controller.getState()).catch((): void => {});
    }
    this.stopMediaServerSync(this.controller.getState());
    // Synchronously detach UI observers and pause playback immediately so no stale state leaks.
    void this.controller.pause().catch((): void => {});
    void this.presenter.restoreSystemControls();
    this.autoHideMachine?.dispose();
    this.autoHideMachine = undefined;
    this.lastAutoHideBlockerKey = '';
    if (this.unsubscribePresenter !== undefined) this.unsubscribePresenter();
    this.unsubscribePresenter = undefined;
    if (this.unsubscribeTrackPresenter !== undefined) this.unsubscribeTrackPresenter();
    this.unsubscribeTrackPresenter = undefined;
    if (this.unsubscribeController !== undefined) this.unsubscribeController();
    this.unsubscribeController = undefined;
    this.trackCommandPort.setListener(undefined);
    this.trackCommandPort.setChapterListener(undefined);
    this.trackCommandPort.setCommandContext(undefined);
    this.trackCommandPort.attachPlayer(undefined);
    this.trackSessionKey = '';
    this.menuState = CLOSED_MENU;
    this.trackPresenter.dispose();
    this.presenter.dispose();
    this.mpvSurfaceController = undefined;
    this.mpvSurfaceReady = false;
    this.avSurfaceId = '';
    this.avSurfaceMounted = false;
    this.openStarted = false;
    this.seekCoordinator.cancel();
    this.sliderDragging = false;
    this.resumeAfterSliderDrag = false;
    this.snappedChapterIndex = -1;
    void this.pipController.stop(true).finally((): void => {
      void this.controller.release().catch((): void => {}).finally((): void => {
        this.trackCommandPort.release();
        void this.releaseNetworkLease();
      });
    });
  }

  private canUseSystemPlayback(): boolean {
    const state: PlayerState = this.controller.getState();
    return !this.teardownCompleted && !this.teardownPending && !this.playlistBusy && !this.engineSwitchPending && !this.leavingPlayback &&
      (this.canRestoreVideoPreferences(state) || state.phase === 'ended');
  }

  private setSystemPlayback(playing: boolean): void {
    if (!this.canUseSystemPlayback()) return;
    const phase = this.controller.getState().phase;
    if (playing && phase !== 'playing') {
      this.ended = false;
      const start: Promise<void> = phase === 'ended' ? this.controller.seek(0).then(() => this.controller.play()) : this.controller.play();
      void start.catch((): void => {});
    }
    if (!playing && (phase === 'playing' || phase === 'buffering')) void this.controller.pause().catch((): void => {});
  }

  private pipHandlers(host: common.UIAbilityContext): PipControlHandlers {
    return {
      onPlay: () => this.setSystemPlayback(true),
      onPause: () => this.setSystemPlayback(false),
      onRestore: () => {
        if (!this.teardownCompleted) this.pipActive = false;
      },
      onBackground: async (preferMinimize: boolean): Promise<void> => {
        if (preferMinimize) {
          try {
            await (await window.getLastWindow(host)).minimize();
            return;
          } catch (_) { /* 801 or no window: use the ability API. */ }
        }
        await host.moveAbilityToBackground();
      },
      onStateChanged: (active: boolean) => {
        if (this.teardownCompleted) return;
        this.pipRequested = active;
        this.pipActive = active;
        this.pipLayout = active;
        const phase = this.controller.getState().phase;
        this.avSessionAdapter.updateBackgroundPlayback(this.allowsBackgroundPlayback(this.controller.getState()), phase);
        if (active) {
          this.freeRotateDeg = 0;
          if (this.currentEngineId() === 'mpv') this.trackCommandPort.setTemporaryViewportReset(true);
          this.preparePip(this.controller.getState());
          this.presenter.setControlsVisible(false);
          this.pipController.updatePlaybackState(phase === 'playing' || phase === 'buffering');
        } else {
          if (this.currentEngineId() === 'mpv') this.trackCommandPort.setTemporaryViewportReset(false);
          if (this.pageShown) {
            this.showControls();
          } else if (!this.subtitlePickerInFlight) {
            void this.persistCurrentPlaybackHistory(true);
            this.pageActive = false;
          }
        }
      }
    };
  }

  // Created while the page is visible: PiP cannot be created or started from the background.
  private preparePip(state: PlayerState): void {
    if (!this.pageActive || !this.pipSupported || !this.canRestoreVideoPreferences(state)) return;
    const info = state.mediaPlaybackInfo;
    if (info.videoWidthPx === 'unknown' || info.videoHeightPx === 'unknown') return;
    if (this.pipRequested) {
      if (this.pipActive) this.pipController.updateContentSize(info.videoWidthPx, info.videoHeightPx);
      return;
    }
    const host: common.Context | undefined = this.getUIContext().getHostContext();
    const component: XComponentController | undefined = state.engineId === 'mpv' ? this.mpvSurfaceController : this.avSurfaceController;
    if (host === undefined || component === undefined || (state.engineId === 'avplayer' && this.avSurfaceId === '')) return;
    const size = pipContentSize(state.mediaPlaybackInfo.videoWidthPx, state.mediaPlaybackInfo.videoHeightPx);
    void this.pipController.prepare(host as common.UIAbilityContext, component, size.width, size.height,
      this.pipHandlers(host as common.UIAbilityContext));
  }

  private async startPip(): Promise<void> {
    if (!this.pageActive || this.pipRequested || !this.canUseSystemPlayback()) return;
    const host: common.Context | undefined = this.getUIContext().getHostContext();
    const component: XComponentController | undefined =
      this.currentEngineId() === 'mpv' ? this.mpvSurfaceController : this.avSurfaceController;
    if (!this.pipSupported || host === undefined || component === undefined ||
      (this.currentEngineId() === 'avplayer' && this.avSurfaceId === '')) {
      this.showTransientOsd('当前模式暂不支持画中画');
      return;
    }
    const state: PlayerState = this.controller.getState();
    const size = pipContentSize(state.mediaPlaybackInfo.videoWidthPx, state.mediaPlaybackInfo.videoHeightPx);
    this.menuState = CLOSED_MENU;
    this.pipRequested = true;
    this.pipLayout = true;
    this.freeRotateDeg = 0;
    if (this.currentEngineId() === 'mpv') this.trackCommandPort.setTemporaryViewportReset(true);
    this.avSessionAdapter.updateBackgroundPlayback(this.allowsBackgroundPlayback(state), state.phase);
    const started: boolean = await this.pipController.start(host as common.UIAbilityContext, component,
      size.width, size.height, this.pipHandlers(host as common.UIAbilityContext));
    if (!started && !this.teardownCompleted && !this.engineSwitchPending && !this.playlistBusy && !this.leavingPlayback) {
      this.pipRequested = this.pipController.hasWindow();
      this.pipLayout = this.pipRequested;
      if (!this.pipLayout && this.currentEngineId() === 'mpv') this.trackCommandPort.setTemporaryViewportReset(false);
      const current: PlayerState = this.controller.getState();
      this.avSessionAdapter.updateBackgroundPlayback(this.allowsBackgroundPlayback(current), current.phase);
      if (this.pipRequested) return;
      if (this.pageShown) this.showTransientOsd('当前模式暂不支持画中画');
      else if (!this.subtitlePickerInFlight) this.pageActive = false;
    }
  }

  private async switchPlaybackEngine(id: PlayerEngineId, retry: boolean = false): Promise<void> {
    if (!this.pageActive || this.teardownCompleted || this.engineSwitchPending || this.leavingPlayback || this.playlistBusy || this.retryInFlight) return;
    this.cancelActiveSniff();
    this.engineSwitchPending = true;
    this.autoNext = false;
    this.menuState = CLOSED_MENU;
    this.resetVodAutoRetry();
    try {
      if (!(await this.pipController.stop())) {
        if (this.pageActive) this.showTransientOsd('画中画未关闭');
        return;
      }
      this.pipRequested = false;
      if (!this.pageActive || !this.pageShown || this.teardownCompleted || this.leavingPlayback) return;
      if (id === 'avplayer' && (!(await this.waitForAvSurface()) || this.avSurfaceId === '')) {
        if (this.pageActive) this.showTransientOsd('切换 AVPlayer 超时，请重试');
        return;
      }
      if (!this.pageActive || !this.pageShown || this.teardownCompleted || this.leavingPlayback) return;
      this.handleLongPressEnd();
      const previous: PlayerState = this.controller.getState();
      if (retry) await this.presenter.retryWithMpv();
      else await this.presenter.switchEngineTo(id);
      const state: PlayerState = this.controller.getState();
      if (this.pageActive && this.pageShown && state.generation !== previous.generation && state.engineId === id &&
        (state.phase === 'playing' || state.phase === 'paused' || state.phase === 'buffering')) {
        this.showTopNotice(id === 'mpv' ? '已切至 MPV' : '已切至 AVPlayer');
      }
    } catch (_) {
      // The controller publishes the engine failure.
    } finally {
      this.engineSwitchPending = false;
    }
  }

  private async selectMpvGpuBackend(backend: MpvGpuBackend): Promise<void> {
    if (backend === this.mpvGpuBackend) {
      this.menuState = CLOSED_MENU;
      this.refreshAutoHide(true);
      return;
    }
    this.mpvGpuBackend = backend;
    const nextPrefs: AppPreferences = withPreferences(this.prefs, { mpvGpuBackend: backend });
    this.prefs = nextPrefs;
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext !== undefined) {
      void new PreferencesStore(hostContext as common.UIAbilityContext).save(nextPrefs);
    }
    this.trackCommandPort.setGpuBackend(backend);
    const state: PlayerState = this.controller.getState();
    if (state.engineId === 'mpv' && state.media !== undefined &&
      state.phase !== 'idle' && state.phase !== 'error' && state.phase !== 'ended') {
      if (!this.pageActive || this.teardownCompleted || this.engineSwitchPending || this.leavingPlayback || this.playlistBusy || this.retryInFlight) {
        this.menuState = CLOSED_MENU;
        this.refreshAutoHide(true);
        return;
      }
      this.cancelActiveSniff();
      this.engineSwitchPending = true;
      this.autoNext = false;
      this.menuState = CLOSED_MENU;
      try {
        if (!(await this.pipController.stop())) {
          if (this.pageActive) this.showTransientOsd('画中画未关闭');
          return;
        }
        this.pipRequested = false;
        if (!this.pageActive || !this.pageShown || this.teardownCompleted || this.leavingPlayback) return;
        this.handleLongPressEnd();
        await this.presenter.reloadEngine();
        const after: PlayerState = this.controller.getState();
        if (this.pageActive && this.pageShown && after.generation !== state.generation && after.engineId === 'mpv') {
          this.showTopNotice(backend === 'vulkan' ? '已切至 Vulkan 渲染后端' : '已切至 OpenGL 渲染后端');
        }
      } catch (_) {
        // The controller publishes the engine failure.
      } finally {
        this.engineSwitchPending = false;
      }
    } else {
      this.menuState = CLOSED_MENU;
      this.showTransientOsd(backend === 'vulkan' ? '已设为 Vulkan（切至 MPV 后生效）' : '已设为 OpenGL（切至 MPV 后生效）');
      this.refreshAutoHide(true);
    }
  }

  private async switchMediaServerQuality(quality: MediaServerQuality): Promise<void> {
    if (!this.pageActive || this.teardownCompleted || this.engineSwitchPending || this.leavingPlayback ||
      this.playlistBusy || this.retryInFlight || this.routeMedia === undefined || this.routeEngineId === undefined) return;
    if (!MediaServerPlaybackLeaseRegistry.isLeaseUri(this.routeMedia.uri)) return;
    const current: MediaServerQuality = this.mediaServerQuality ?? MediaServerPlaybackLeaseRegistry.qualityOf(this.routeMedia.uri);
    if (current === quality && !this.hasPlaybackError()) {
      this.menuState = CLOSED_MENU;
      this.refreshAutoHide(true);
      return;
    }
    this.engineSwitchPending = true;
    this.autoNext = false;
    this.menuState = CLOSED_MENU;
    this.routeError = '';
    this.ended = false;
    try {
      if (!(await this.pipController.stop())) {
        if (this.pageActive) this.showTransientOsd('画中画未关闭');
        return;
      }
      this.pipRequested = false;
      if (!this.pageActive || !this.pageShown || this.teardownCompleted || this.leavingPlayback) return;
      this.handleLongPressEnd();
      const state: PlayerState = this.controller.getState();
      const resumePos: number | undefined = state.positionMs > 0 ? state.positionMs : this.routeResumePositionMs;
      const wasPaused: boolean = state.phase === 'paused';
      const sessionRate: number = this.presentation.playbackRate;
      this.stopMediaServerSync(state);
      this.mediaServerSync.reset();
      this.lastMediaServerPhase = '';
      this.lastMediaServerGeneration = -1;
      MediaServerPlaybackLeaseRegistry.setQuality(this.routeMedia.uri, quality);
      this.mediaServerQuality = quality;
      await this.controller.open(this.routeMedia, this.routeEngineId, resumePos);
      if (!this.pageActive || this.teardownCompleted || this.leavingPlayback) return;
      if (Math.abs(sessionRate - 1) > 0.01) {
        void this.presenter.setPlaybackRate(sessionRate);
      }
      const nextState: PlayerState = this.controller.getState();
      if (!wasPaused && nextState.phase === 'ready') {
        await this.controller.play().catch((): void => {});
      }
      if (this.pageActive && this.pageShown && this.controller.getState().phase !== 'error') {
        this.showTopNotice(`已切至${getMediaServerQualityPreset(quality).shortLabel}`);
      }
    } catch (_) {
      // Controller publishes error state.
    } finally {
      this.engineSwitchPending = false;
      this.refreshAutoHide(true);
    }
  }

  private syncVodRouteState(uri: string | undefined): void {
    this.resetVodAutoRetry();
    if (uri !== undefined && VodPlaybackLeaseRegistry.isLeaseUri(uri)) {
      this.vodAlternatives = VodPlaybackLeaseRegistry.alternativesOf(uri).slice();
      this.vodActiveCandidateId = VodPlaybackLeaseRegistry.activeCandidateOf(uri)?.id ?? '';
    } else {
      this.vodAlternatives = [];
      this.vodActiveCandidateId = '';
    }
  }

  private resetVodAutoRetry(): void {
    this.vodAutoRetrySeq += 1;
    this.vodAutoTriedIds.clear();
    this.vodAutoRetrying = false;
    this.vodAutoRetryText = '';
  }

  private scheduleVodSameSourceAutoRetry(): boolean {
    const uri: string | undefined = this.routeMedia?.uri;
    if (uri === undefined || !VodPlaybackLeaseRegistry.isLeaseUri(uri)) return false;
    if (!this.pageActive || this.leavingPlayback || this.teardownCompleted || this.vodAutoRetrying ||
      this.engineSwitchPending || this.playlistBusy || this.retryInFlight || this.routeEngineId === undefined) {
      return false;
    }
    const active: VodStreamCandidate | undefined = VodPlaybackLeaseRegistry.activeCandidateOf(uri);
    if (active === undefined) return false;
    this.vodAutoTriedIds.add(active.id);
    const all: ReadonlyArray<VodStreamCandidate> = VodPlaybackLeaseRegistry.alternativesOf(uri);
    const sameSource: Array<VodStreamCandidate> = all.filter(
      (cand: VodStreamCandidate): boolean => cand.sourceId === active.sourceId
    );
    const hasUntried: boolean = sameSource.some(
      (cand: VodStreamCandidate): boolean => !this.vodAutoTriedIds.has(cand.id)
    );
    if (!hasUntried) return false;
    const seq: number = ++this.vodAutoRetrySeq;
    this.vodAutoRetrying = true;
    const triedCount: number = sameSource.filter(
      (cand: VodStreamCandidate): boolean => this.vodAutoTriedIds.has(cand.id)
    ).length;
    const nextStep: number = Math.min(sameSource.length, triedCount + 1);
    const retryText: string = `正在尝试线路 ${nextStep}/${sameSource.length}…`;
    this.vodAutoRetryText = retryText;
    setTimeout((): void => {
      if (seq !== this.vodAutoRetrySeq || !this.pageActive || this.teardownCompleted || this.leavingPlayback) return;
      void this.runVodSameSourceAutoRetry(uri, active.sourceId, seq);
    }, 0);
    return true;
  }

  private async runVodSameSourceAutoRetry(uri: string, sourceId: string, seq: number): Promise<void> {
    if (seq !== this.vodAutoRetrySeq || !this.pageActive || this.teardownCompleted || this.leavingPlayback ||
      this.routeMedia?.uri !== uri || this.routeEngineId === undefined) {
      if (seq === this.vodAutoRetrySeq) {
        this.vodAutoRetrying = false;
        this.vodAutoRetryText = '';
      }
      return;
    }
    const resumePos: number | undefined = this.controller.getState().positionMs > 0
      ? this.controller.getState().positionMs
      : this.routeResumePositionMs;
    const sessionRate: number = this.presentation.playbackRate;
    let succeeded: boolean = false;
    let succeededLabel: string = '';
    try {
      while (seq === this.vodAutoRetrySeq && this.pageActive && !this.teardownCompleted &&
        !this.leavingPlayback && this.routeMedia?.uri === uri) {
        const all: ReadonlyArray<VodStreamCandidate> = VodPlaybackLeaseRegistry.alternativesOf(uri);
        const sameSource: Array<VodStreamCandidate> = all.filter(
          (cand: VodStreamCandidate): boolean => cand.sourceId === sourceId
        );
        const nextCand: VodStreamCandidate | undefined = sameSource.find(
          (cand: VodStreamCandidate): boolean => !this.vodAutoTriedIds.has(cand.id)
        );
        if (nextCand === undefined) break;
        this.vodAutoTriedIds.add(nextCand.id);
        const triedCount: number = sameSource.filter(
          (cand: VodStreamCandidate): boolean => this.vodAutoTriedIds.has(cand.id)
        ).length;
        this.vodAutoRetryText = `正在尝试线路 ${triedCount}/${sameSource.length}…`;
        if (!VodPlaybackLeaseRegistry.setActiveCandidate(uri, nextCand.id)) continue;
        this.vodActiveCandidateId = nextCand.id;
        try {
          await this.controller.open(this.routeMedia as MediaItem, this.routeEngineId as PlayerEngineId, resumePos);
          if (seq !== this.vodAutoRetrySeq || !this.pageActive || this.teardownCompleted ||
            this.leavingPlayback || this.routeMedia?.uri !== uri) {
            return;
          }
          const nextState: PlayerState = this.controller.getState();
          if (nextState.phase !== 'error') {
            if (Math.abs(sessionRate - 1) > 0.01) {
              void this.presenter.setPlaybackRate(sessionRate);
            }
            if (nextState.phase === 'ready') {
              await this.controller.play().catch((): void => {});
            }
            succeeded = true;
            succeededLabel = nextCand.routeLabel;
            break;
          }
        } catch (err) {
          const msg: string = err instanceof Error ? err.message : '';
          if (msg === 'VOD_SNIFF_CANCELLED' || msg === 'VOD_CANDIDATE_SUPERSEDED' ||
            seq !== this.vodAutoRetrySeq || !this.pageActive || this.teardownCompleted || this.leavingPlayback) {
            return;
          }
        }
      }
    } finally {
      if (seq === this.vodAutoRetrySeq) {
        this.vodAutoRetrying = false;
        this.vodAutoRetryText = '';
        if (succeeded) {
          if (this.pageActive && this.pageShown) {
            this.showTopNotice(succeededLabel.length > 0 ? `已切换至 ${succeededLabel}` : '已切换至备用线路');
          }
        } else {
          if (this.pageActive && shouldRevealControlsForError(this.presentation.phase, this.presentation.controlsVisible)) {
            this.presenter.setControlsVisible(true);
          }
          this.refreshAutoHide(true);
        }
      }
    }
  }

  private async switchVodCandidate(candidateId: string): Promise<void> {
    if (!this.pageActive || this.teardownCompleted || this.engineSwitchPending || this.leavingPlayback ||
      this.playlistBusy || this.retryInFlight || this.routeMedia === undefined || this.routeEngineId === undefined) return;
    if (!VodPlaybackLeaseRegistry.isLeaseUri(this.routeMedia.uri)) return;
    if (this.vodActiveCandidateId === candidateId && !this.hasPlaybackError()) {
      this.menuState = CLOSED_MENU;
      this.refreshAutoHide(true);
      return;
    }
    const target: VodStreamCandidate | undefined = this.vodAlternatives.find(
      (item: VodStreamCandidate): boolean => item.id === candidateId
    );
    if (target === undefined) return;
    this.cancelActiveSniff();
    this.resetVodAutoRetry();
    this.engineSwitchPending = true;
    this.autoNext = false;
    this.menuState = CLOSED_MENU;
    this.routeError = '';
    this.ended = false;
    try {
      if (!(await this.pipController.stop())) {
        if (this.pageActive) this.showTransientOsd('画中画未关闭');
        return;
      }
      this.pipRequested = false;
      if (!this.pageActive || !this.pageShown || this.teardownCompleted || this.leavingPlayback) return;
      this.handleLongPressEnd();
      const state: PlayerState = this.controller.getState();
      const resumePos: number | undefined = state.positionMs > 0 ? state.positionMs : this.routeResumePositionMs;
      const wasPaused: boolean = state.phase === 'paused';
      const sessionRate: number = this.presentation.playbackRate;
      if (!VodPlaybackLeaseRegistry.setActiveCandidate(this.routeMedia.uri, candidateId)) return;
      this.vodActiveCandidateId = candidateId;
      await this.controller.open(this.routeMedia, this.routeEngineId, resumePos);
      if (!this.pageActive || this.teardownCompleted || this.leavingPlayback) return;
      if (Math.abs(sessionRate - 1) > 0.01) {
        void this.presenter.setPlaybackRate(sessionRate);
      }
      const nextState: PlayerState = this.controller.getState();
      if (!wasPaused && nextState.phase === 'ready') {
        await this.controller.play().catch((): void => {});
      }
      if (this.pageActive && this.pageShown && this.controller.getState().phase !== 'error') {
        this.showTopNotice(`已切换至 ${target.routeLabel}`);
      }
    } catch (err) {
      const msg: string = err instanceof Error ? err.message : '';
      if (msg === 'VOD_CANDIDATE_SUPERSEDED' || msg === 'VOD_SNIFF_CANCELLED') return;
      // Controller publishes error state.
    } finally {
      this.engineSwitchPending = false;
      this.refreshAutoHide(true);
    }
  }

  private runPlayerSniff(request: VodActiveSniffRequest): Promise<VodActiveSniffResult> {
    this.cancelActiveSniff();
    const req: VodSniffRequest = {
      id: request.id,
      pageUrl: request.pageUrl,
      userAgent: request.userAgent,
      referer: request.referer,
      allowHttp: request.allowHttp,
      allowPrivateHost: request.allowPrivateHost,
      timeoutMs: request.timeoutMs,
      useLegacyParser: request.useLegacyParser
    };
    return new Promise<VodActiveSniffResult>((
      resolve: (res: VodActiveSniffResult) => void,
      reject: (err: Error) => void
    ): void => {
      this.sniffResolve = resolve;
      this.sniffReject = reject;
      this.activeSniffRequest = req;
    });
  }

  private cancelActiveSniff(): void {
    const reject: ((err: Error) => void) | undefined = this.sniffReject;
    this.sniffResolve = undefined;
    this.sniffReject = undefined;
    this.activeSniffRequest = undefined;
    if (reject !== undefined) {
      reject(new Error('VOD_SNIFF_CANCELLED'));
    }
  }

  private handlePlayerSniffResolved(requestId: string, result: VodSniffResult): void {
    if (this.activeSniffRequest?.id !== requestId) return;
    const resolve: ((res: VodActiveSniffResult) => void) | undefined = this.sniffResolve;
    this.sniffResolve = undefined;
    this.sniffReject = undefined;
    this.activeSniffRequest = undefined;
    if (resolve !== undefined) {
      resolve({
        streamUrl: result.streamUrl,
        headers: result.headers,
        format: result.format
      });
    }
  }

  private handlePlayerSniffError(requestId: string, code: string): void {
    if (this.activeSniffRequest?.id !== requestId) return;
    const reject: ((err: Error) => void) | undefined = this.sniffReject;
    this.sniffResolve = undefined;
    this.sniffReject = undefined;
    this.activeSniffRequest = undefined;
    if (reject !== undefined) {
      reject(new Error(code));
    }
  }

  private switchNextVodCandidate(): void {
    const uri: string | undefined = this.routeMedia?.uri;
    if (uri === undefined || !VodPlaybackLeaseRegistry.isLeaseUri(uri)) return;
    const next: VodStreamCandidate | undefined = VodPlaybackLeaseRegistry.nextAlternativeOf(uri);
    if (next !== undefined) { void this.switchVodCandidate(next.id); }
  }

  private async persistVodProgress(state: PlayerState, completed: boolean = false): Promise<void> {
    if (!this.prefs.rememberPlaybackPosition) return;
    const uri: string | undefined = this.routeMedia?.uri;
    if (uri === undefined || !VodPlaybackLeaseRegistry.isLeaseUri(uri)) return;
    if (state.media === undefined || state.media.id !== this.routeMedia?.id) return;
    const meta: VodProgressMeta | undefined = VodPlaybackLeaseRegistry.progressMetaOf(uri);
    if (meta === undefined) return;
    const hostContext: common.UIAbilityContext | undefined = this.getUIContext().getHostContext() as common.UIAbilityContext | undefined;
    if (hostContext === undefined) return;
    const store: VodProgressStore = new VodProgressStore(hostContext);
    const durationMs: number = state.durationMs ?? 0;
    if (completed ||
      isVideoWatchCompleted(state.positionMs, durationMs, false, this.introOutro?.outroMs, this.chapters) ||
      (durationMs > 0 && state.positionMs >= durationMs - 3000)) {
      await store.remove(meta.workKey, meta.episodeLabel, meta.seasonNumber);
      notifyPlaybackHistoryChanged();
      return;
    }
    if (state.positionMs < 5000) return;
    await store.write({
      workKey: meta.workKey,
      sourceId: meta.sourceId,
      sourceName: meta.sourceName,
      sourceKind: meta.sourceKind,
      title: meta.title,
      episodeLabel: meta.episodeLabel,
      seasonNumber: meta.seasonNumber,
      episodeNumber: meta.episodeNumber,
      imdbId: meta.imdbId,
      mediaCategory: meta.mediaCategory,
      thumbPath: meta.thumbPath,
      posterUrl: meta.posterUrl,
      tmdbPosterPath: meta.tmdbPosterPath,
      positionMs: state.positionMs,
      durationMs,
      updatedAtMs: Date.now()
    });
    notifyPlaybackHistoryChanged();
  }

  private async leavePlayback(): Promise<void> {
    if (this.leavingPlayback || this.teardownCompleted) return;
    this.leavingPlayback = true;
    this.resetVodAutoRetry();
    this.cancelActiveSniff();
    try {
      if ((this.pipRequested || this.pipController.hasWindow()) && !(await this.pipController.stop())) {
        if (this.pageActive) this.showTransientOsd('画中画未关闭');
        return;
      }
      this.pipRequested = false;
      if (this.teardownCompleted) return;
      const leaveState: PlayerState = this.controller.getState();
      void this.persistCurrentPlaybackHistory(true);
      if (WebDavPlaybackLeaseRegistry.isLeaseUri(this.routeMedia?.uri ?? '')) {
        void this.persistNetworkProgress(leaveState, true).catch((): void => {});
      }
      if (VodPlaybackLeaseRegistry.isLeaseUri(this.routeMedia?.uri ?? '')) {
        void this.persistVodProgress(leaveState).catch((): void => {});
      }
      this.stopMediaServerSync(leaveState);
      if (this.btStream && this.routeMedia !== undefined) {
        notifyPlaybackHistoryChanged();
        const btDone: boolean = isVideoWatchCompleted(
          leaveState.positionMs,
          leaveState.durationMs,
          leaveState.phase === 'ended',
          this.introOutro?.outroMs,
          this.chapters
        );
        void stopBtPlayerPlayback(this.routeMedia.uri, btDone ? 0 : undefined).catch((): void => {});
      }
      void router.back();
    } finally {
      this.leavingPlayback = false;
    }
  }

  private async releaseNetworkLease(): Promise<void> {
    const media: MediaItem | undefined = this.routeMedia;
    if (media === undefined) return;
    const leaseId: string | undefined = WebDavPlaybackLeaseRegistry.leaseIdOf(media.uri);
    if (leaseId !== undefined) await WebDavPlaybackLeaseRegistry.close(leaseId);
    const mediaServerLeaseId: string | undefined = MediaServerPlaybackLeaseRegistry.leaseIdOf(media.uri);
    if (mediaServerLeaseId !== undefined) await MediaServerPlaybackLeaseRegistry.close(mediaServerLeaseId);
    const vodLeaseId: string | undefined = VodPlaybackLeaseRegistry.leaseIdOf(media.uri);
    if (vodLeaseId !== undefined) await VodPlaybackLeaseRegistry.close(vodLeaseId);
  }

  private applyIntroOutro(state: PlayerState): void {
    const step: IntroOutroStep = introOutroStep(this.introHandled, state.generation, state.phase === 'playing', state.positionMs,
      state.durationMs, true, introOutroOf(this.prefs.introOutros, this.routeFolderKey ?? ''));
    this.introHandled = step.handled;
    if (step.outro) { void this.controller.pause().catch((): void => {}); this.handlePlaybackEnded(state); } // natural-end path: next-episode countdown applies
  }

  /** The intro skip rides on the open position: a seek after the first playing event is lost on MPV. Resume wins. */
  private async openWithIntro(media: MediaItem, engineId: PlayerEngineId, resumeMs: number | undefined): Promise<void> {
    const intro: number | undefined = introSkipTarget(0, (resumeMs ?? 0) > 0, this.introOutro);
    const targetMs: number | undefined = intro ?? resumeMs;
    const passInitialStart: boolean = engineId === 'mpv' && targetMs !== undefined && targetMs > 0 &&
      (this.isAnyNetworkLeaseUri(media.uri) || /^https?:\/\//i.test(media.uri));
    if (passInitialStart && targetMs !== undefined) {
      setPendingMpvInitialStartPosition(media.uri, targetMs);
    }
    try {
      await this.controller.open(media, engineId, intro ?? resumeMs);
    } finally {
      if (passInitialStart) {
        clearPendingMpvInitialStartPosition(media.uri);
      }
    }
    if (intro !== undefined) this.pendingNoticeGeneration = this.controller.getState().generation;
  }

  private allowsBackgroundPlayback(state: PlayerState): boolean {
    return this.prefs.backgroundPlayback === true && supportsBackgroundPlayback(state.engineId) && !this.pipRequested;
  }

  private handleAbilityBackgroundChange(background: boolean): void {
    if (this.teardownCompleted) return;
    if (background) {
      this.cancelActiveSniff();
      const state: PlayerState = this.controller.getState();
      if (state.engineId === 'mpv' && this.allowsBackgroundPlayback(state)) {
        this.controller.setBackgroundAudioOnly(true);
      }
    } else {
      this.controller.setBackgroundAudioOnly(false);
    }
  }

  private handlePlaybackEnded(state: PlayerState): void {
    if ((!this.pageActive && !(isPlayerAbilityBackground() && this.allowsBackgroundPlayback(state))) ||
      this.completedGeneration === state.generation) return;
    this.completedGeneration = state.generation;
    void this.persistCurrentPlaybackHistory(true, true, state);
    if (WebDavPlaybackLeaseRegistry.isLeaseUri(state.media?.uri ?? '')) {
      void this.persistNetworkProgress(state, true, true).catch((): void => {});
    }
    if (VodPlaybackLeaseRegistry.isLeaseUri(this.routeMedia?.uri ?? '')) {
      void this.persistVodProgress(state, true).catch((): void => {});
    }
    this.stopMediaServerSync(state, state.durationMs ?? state.positionMs);
    if (this.btStream && state.media !== undefined) {
      notifyPlaybackHistoryChanged();
      void stopBtPlayerPlayback(state.media.uri, 0).catch((): void => {});
    }
    if (this.repeatOne && !this.btStream && this.pageActive && !this.teardownCompleted) {
      this.ended = false;
      this.autoNext = false;
      this.completedGeneration = undefined;
      void this.controller.seek(0).then((): Promise<void> => this.controller.play()).catch((): void => {});
      return;
    }
    if (this.sleepMinutes === SLEEP_END_OF_EPISODE) {
      this.sleepMinutes = 0;
      this.autoNext = false;
      this.ended = true;
      this.showControls();
      this.showTransientOsd('定时关闭：本集已播完');
      return;
    }
    this.autoNext = this.pageShown && !isPlayerAbilityBackground() &&
      autoNextState(this.prefs.autoPlayNext === true, this.playlistTarget(1) !== undefined) === 'countdown';
    this.ended = true;
    this.showControls();
  }

  private async loadCurrentVideoHistory(media: MediaItem): Promise<void> {
    this.currentVideoHistory = undefined;
    this.currentVideoPrefs = undefined;
    if (!this.rememberPlaybackPosition || WebDavPlaybackLeaseRegistry.isLeaseUri(media.uri)) return;
    if (MediaServerPlaybackLeaseRegistry.isLeaseUri(media.uri) || VodPlaybackLeaseRegistry.isLeaseUri(media.uri)) return;
    const loaded = await this.historyStore?.load();
    this.currentVideoHistory = loaded?.records?.find((record: PlaybackHistoryRecord): boolean => record.mediaId === media.id);
    this.currentVideoPrefs = this.currentVideoHistory?.preferences;
  }

  private persistCurrentPlaybackHistory(force: boolean, completed: boolean = false, stateOverride?: PlayerState,
    preferencesChanged: boolean = false): Promise<void> {
    if (!this.rememberPlaybackPosition) return Promise.resolve();
    const store: PlaybackHistoryStore | undefined = this.historyStore;
    const state: PlayerState = stateOverride ?? this.controller.getState();
    if (store === undefined || state.media === undefined || state.engineId === undefined) return Promise.resolve();
    if (WebDavPlaybackLeaseRegistry.isLeaseUri(state.media.uri) || MediaServerPlaybackLeaseRegistry.isLeaseUri(state.media.uri) || VodPlaybackLeaseRegistry.isLeaseUri(state.media.uri) || state.media.id !== this.routeMedia?.id) return Promise.resolve();
    const autoCompleted: boolean = isVideoWatchCompleted(
      state.positionMs,
      state.durationMs,
      completed,
      this.introOutro?.outroMs,
      this.chapters
    );
    if (autoCompleted) {
      completed = true;
    }
    const canSavePosition: boolean = completed ||
      (this.completedGeneration !== state.generation && shouldSavePosition(state.positionMs, this.currentVideoHistory !== undefined));
    if (!canSavePosition && !preferencesChanged) return Promise.resolve();
    const previous: PlaybackHistoryRecord | undefined = this.currentVideoHistory;
    const rawDurationMs: number | undefined = canSavePosition ? state.durationMs : (previous?.durationMs ?? state.durationMs);
    const safeDurationMs: number | undefined = rawDurationMs !== undefined && Number.isFinite(rawDurationMs) && rawDurationMs > 0
      ? Math.round(rawDurationMs)
      : undefined;
    const positionMs: number = canSavePosition
      ? (completed && state.durationMs !== undefined ? state.durationMs : state.positionMs)
      : (previous?.positionMs ?? 0);
    const clampedBaseMs: number = Number.isFinite(positionMs) ? Math.max(0, Math.round(positionMs)) : 0;
    const safePositionMs: number = safeDurationMs !== undefined ? Math.min(clampedBaseMs, safeDurationMs) : clampedBaseMs;
    const record: PlaybackHistoryRecord = {
      mediaId: state.media.id, uri: state.media.uri, title: state.media.title, positionMs: safePositionMs,
      durationMs: safeDurationMs,
      completed: canSavePosition ? completed : (previous?.completed ?? false),
      lastPlayedAtMs: Date.now(), preferences: this.currentVideoPrefs
    };
    const completedTransition: boolean = record.completed && previous?.completed !== true;
    if (!force && !completedTransition && !this.checkpointGate.shouldCheckpoint(record)) return Promise.resolve();
    const prefs: VideoPlaybackPreferences | undefined = record.preferences;
    const fingerprint: string = `${record.mediaId}:${record.positionMs}:${record.durationMs ?? 'unknown'}:${record.completed}` +
      `:${prefs?.audioTrackId}:${prefs?.subtitleTrackId}:${prefs?.subtitleDelayMs}:${prefs?.subtitleScalePercent}:${prefs?.audioDelayMs}`;
    if (fingerprint === this.lastPersistedFingerprint) return Promise.resolve();
    this.lastPersistedFingerprint = fingerprint;
    this.checkpointGate.mark(record);
    this.currentVideoHistory = record;
    notifyPlaybackHistoryChanged();
    const shouldSyncWatchMark: boolean = record.completed && this.syncedCompletedGeneration !== state.generation;
    const syncGeneration: number = state.generation;
    const syncUri: string = state.media.uri;
    const hostForSync: common.Context | undefined = shouldSyncWatchMark ? this.getUIContext().getHostContext() : undefined;
    return store.save(record).then((result): void => {
      if (result.status === 'error' && fingerprint === this.lastPersistedFingerprint) {
        this.lastPersistedFingerprint = '';
        this.checkpointGate.reset();
        return;
      }
      if (result.status === 'saved' && shouldSyncWatchMark && hostForSync !== undefined &&
        this.syncedCompletedGeneration !== syncGeneration) {
        this.syncedCompletedGeneration = syncGeneration;
        void syncLocalCompletedToWatchMark(hostForSync as common.UIAbilityContext, syncUri).catch((): void => {});
      }
    });
  }

  /** Saves the frame at the current position for the continue-watching tile; local files only, never awaited. */
  private captureContinueFrame(): void {
    const state: PlayerState = this.controller.getState();
    const host: common.Context | undefined = this.getUIContext().getHostContext();
    if (!this.rememberPlaybackPosition || host === undefined || state.media === undefined || state.engineId === undefined) return;
    if (this.isAnyNetworkLeaseUri(state.media.uri) || state.media.id !== this.routeMedia?.id) return;
    if (this.ended || this.completedGeneration === state.generation || !worthRemembering(state.positionMs, false)) return;
    void new MediaInfoProbe((host as common.UIAbilityContext).cacheDir)
      .captureFrameAt(state.media.uri, state.positionMs, continueFrameKey(state.media.id)).catch((): void => {});
  }

  private syncTrackSession(state: PlayerState): void {
    if (!this.pageActive || state.media === undefined || state.engineId === undefined) return;
    const key: string = `${state.generation}:${state.media.id}:${state.engineId}`;
    if (key === this.trackSessionKey) return;
    this.trackSessionKey = key;
    this.chapters = [];
    this.chapterGeneration = -1;
    if (this.menuState.subPage === 'more-chapters') this.menuState = CLOSED_MENU;
    this.trackPresenter.beginMediaSession(`player-track-${state.generation}-${state.media.id}`, state.engineId);
    const commandContext: TrackSubtitleCommandContext | undefined = this.trackPresenter.getCommandContext();
    this.trackCommandPort.setCommandContext(commandContext);
    if (state.engineId === 'avplayer') {
      if (commandContext !== undefined) {
        this.trackPresenter.setTrackListStatus('audio', 'unavailable', 'AVPlayer 暂不支持切换音轨。', commandContext);
        this.trackPresenter.setTrackListStatus('subtitle', 'unavailable', 'AVPlayer 暂不支持切换字幕。', commandContext);
      }
    }
  }

  private seekToChapter(index: number): void {
    const state: PlayerState = this.controller.getState();
    if (!this.pageActive || this.playlistBusy || state.engineId !== 'mpv' ||
      state.generation !== this.chapterGeneration || state.phase === 'error') return;
    const chapter: PlayerChapter | undefined = this.chapters.find((item: PlayerChapter): boolean => item.index === index);
    if (chapter === undefined) return;
    this.menuState = CLOSED_MENU;
    this.ended = false;
    this.notifyMediaServerSeek(chapter.timeMs);
    this.beginSeekLoading(chapter.timeMs);
    void this.presenter.commitSeek(chapter.timeMs).then((): void => {
      if (this.pageActive && state.generation === this.controller.getState().generation && !this.playlistBusy) {
        this.showTransientOsd(chapter.title);
      }
    }).catch((): void => { this.openingBoot = false; }).finally((): void => {
      if (this.pendingSeekTargetMs !== chapter.timeMs) return;
      this.seekCommitFinished = true;
      if (!this.isNetworkMedia() && !this.seekLoading) {
        this.clearSeekLoading();
      }
    });
    this.refreshAutoHide(true);
  }

  private canRestoreVideoPreferences(state: PlayerState): boolean {
    return state.phase === 'ready' || state.phase === 'playing' || state.phase === 'paused' || state.phase === 'buffering';
  }

  private async restoreVideoPreferences(state: PlayerState, tracks: MpvTrackSnapshot): Promise<void> {
    if (state.generation === this.appliedPrefsGeneration || !this.canRestoreVideoPreferences(state)) return;
    this.appliedPrefsGeneration = state.generation;
    // Per-video choice > per-folder choice > global language preference > media default.
    const saved: VideoPlaybackPreferences | undefined = this.currentVideoPrefs;
    const folder: FolderTrackEntry | undefined = this.prefs.folderTracks?.find((e: FolderTrackEntry): boolean => e.key === this.routeFolderKey);
    const audioTarget: string | null | undefined = pickTrack(tracks.audio, saved?.audioTrackId, folder?.audio,
      pickPreferredAudioTrack(tracks.audio, this.prefs.audioLanguagePriority));
    if (typeof audioTarget === 'string' && audioTarget !== this.trackSnapshot.selectedAudioTrackId) {
      await this.trackPresenter.selectAudioTrack(audioTarget);
    }
    if (!this.pageActive || this.controller.getState().generation !== state.generation) return;
    const subtitle: string | null | undefined = saved?.subtitleTrackId;
    const subtitleTarget: string | null | undefined = pickTrack(tracks.subtitles, subtitle, folder?.subtitle,
      pickPreferredSubtitleTrack(tracks.subtitles, this.prefs.subtitleLanguagePriority));
    const selectedSubtitle: string | null | undefined = this.trackSnapshot.selectedSubtitleTrackId;
    if (subtitleTarget === null ? (subtitle === null || typeof selectedSubtitle === 'string') :
      (subtitleTarget !== undefined && subtitleTarget !== selectedSubtitle)) {
      await this.trackPresenter.selectSubtitleTrack(subtitleTarget);
    }
    if (!this.pageActive || this.controller.getState().generation !== state.generation) return;
    const delay: number = saved?.subtitleDelayMs ?? this.prefs.subtitleDelayMs ?? 0;
    if (delay !== this.trackSnapshot.subtitleDelayMs) {
      await this.trackPresenter.adjustSubtitleDelay(delay - this.trackSnapshot.subtitleDelayMs);
    }
    if (!this.pageActive || this.controller.getState().generation !== state.generation) return;
    const scale: number = saved?.subtitleScalePercent ?? this.prefs.subtitleScalePercent ?? 100;
    if (scale !== this.trackSnapshot.subtitleScalePercent) {
      await this.trackPresenter.adjustSubtitleScale(scale - this.trackSnapshot.subtitleScalePercent);
    }
    this.audioDelayMs = saved?.audioDelayMs ?? 0;
    this.trackCommandPort.setAudioDelayMs(this.audioDelayMs);
  }

  private async changeVideoPreference(patch: VideoPlaybackPreferences, apply: () => Promise<void>): Promise<void> {
    const state: PlayerState = this.controller.getState();
    if (this.trackPresenter.getSnapshot().commandStatus === 'pending') return;
    await apply();
    if (this.trackPresenter.getSnapshot().commandStatus === 'applied' && this.controller.getState().generation === state.generation) this.rememberFolderChoice(patch);
    if (this.trackPresenter.getSnapshot().commandStatus !== 'applied' || this.controller.getState().generation !== state.generation ||
      !this.rememberPlaybackPosition || state.media === undefined || state.media.id !== this.routeMedia?.id ||
      this.isAnyNetworkLeaseUri(state.media.uri)) return;
    this.currentVideoPrefs = {
      audioTrackId: patch.audioTrackId ?? this.currentVideoPrefs?.audioTrackId,
      subtitleTrackId: patch.subtitleTrackId !== undefined ? patch.subtitleTrackId : this.currentVideoPrefs?.subtitleTrackId,
      subtitleDelayMs: patch.subtitleDelayMs ?? this.currentVideoPrefs?.subtitleDelayMs,
      subtitleScalePercent: patch.subtitleScalePercent ?? this.currentVideoPrefs?.subtitleScalePercent,
      audioDelayMs: patch.audioDelayMs ?? this.currentVideoPrefs?.audioDelayMs
    };
    await this.persistCurrentPlaybackHistory(true, false, undefined, true);
  }

  private rememberFolderChoice(patch: VideoPlaybackPreferences): void {
    const ctx: common.UIAbilityContext | undefined = this.getUIContext().getHostContext() as common.UIAbilityContext | undefined;
    const sub: string | null | undefined = patch.subtitleTrackId;
    if (ctx === undefined || this.routeFolderKey === undefined || (patch.audioTrackId === undefined && sub === undefined)) return;
    const track: TrackDescriptor | undefined = this.trackSnapshot.audio.tracks.concat(this.trackSnapshot.subtitles.tracks)
      .find((t: TrackDescriptor): boolean => t.id === patch.audioTrackId || t.id === sub);
    const choice: TrackChoice | null | undefined = sub === null ? null : track === undefined ? undefined : choiceOf(track, this.routeMedia?.title);
    if (choice === undefined) return;
    void saveFolderChoice(ctx, this.routeFolderKey, patch.audioTrackId !== undefined ? 'audio' : 'subtitle', choice)
      .then((next: AppPreferences | undefined): void => { if (next !== undefined) this.prefs = next; }).catch((): void => {});
  }

  private async persistAudioDelayPreference(): Promise<void> {
    const state: PlayerState = this.controller.getState();
    if (!this.rememberPlaybackPosition || state.media === undefined || state.media.id !== this.routeMedia?.id ||
      this.isAnyNetworkLeaseUri(state.media.uri)) return;
    this.currentVideoPrefs = {
      audioTrackId: this.currentVideoPrefs?.audioTrackId,
      subtitleTrackId: this.currentVideoPrefs?.subtitleTrackId,
      subtitleDelayMs: this.currentVideoPrefs?.subtitleDelayMs,
      subtitleScalePercent: this.currentVideoPrefs?.subtitleScalePercent,
      audioDelayMs: this.audioDelayMs
    };
    await this.persistCurrentPlaybackHistory(true, false, undefined, true);
  }

  private async persistNetworkProgress(state: PlayerState, force: boolean = false, forceEnded: boolean = false): Promise<void> {
    if (!this.prefs.rememberPlaybackPosition) return;
    const durationMs: number | undefined = state.durationMs;
    if (state.media === undefined || state.media.id !== this.routeMedia?.id || durationMs === undefined || durationMs <= 0) return;
    const ended: boolean = forceEnded || state.phase === 'ended';
    if (!ended && state.phase !== 'playing' && state.phase !== 'paused') return;
    const completed: boolean = isVideoWatchCompleted(
      state.positionMs,
      durationMs,
      ended,
      this.introOutro?.outroMs,
      this.chapters
    );
    const now: number = Date.now();
    const completedTransition: boolean = completed && this.syncedCompletedGeneration !== state.generation;
    if (!force && !ended && !completedTransition && now - this.lastNetworkProgressAt < 10000) return;
    this.lastNetworkProgressAt = now;
    const identity = WebDavPlaybackLeaseRegistry.progressIdentity(state.media.uri);
    const host: common.Context | undefined = this.getUIContext().getHostContext();
    if (identity === undefined || host === undefined) return;
    if (this.networkProgressStore === undefined) this.networkProgressStore = new NetworkProgressStore(host as common.UIAbilityContext);
    await this.networkProgressStore.save(identity, state.positionMs, durationMs, completed, now);
    notifyPlaybackHistoryChanged();
    if (completed && this.syncedCompletedGeneration !== state.generation) {
      this.syncedCompletedGeneration = state.generation;
      void syncNetworkCompletedToWatchMark(host as common.UIAbilityContext, identity.serverId, identity.path).catch((): void => {});
    }
  }

  private readRoute(): PlayerRoute | undefined {
    const params: Object = router.getParams();
    const route: Record<string, Object> = params as Record<string, Object>;
    if (!this.hasOnlyKeys(route, ['media', 'engineId', 'resumePositionMs', 'rememberPlaybackPosition',
      'historyEntry', 'playlist', 'playlistIndex', 'folderKey'])) return undefined;
    const rawMedia: Object | undefined = route['media'];
    const engineId: Object | undefined = route['engineId'];
    if (rawMedia === undefined || (engineId !== 'avplayer' && engineId !== 'mpv')) return undefined;
    const media: Record<string, Object> = rawMedia as Record<string, Object>;
    if (!this.hasOnlyKeys(media, ['id', 'uri', 'title', 'durationMs', 'displayTitle'])) return undefined;
    const id: Object | undefined = media['id'];
    const uri: Object | undefined = media['uri'];
    const title: Object | undefined = media['title'];
    const duration: Object | undefined = media['durationMs'];
    const displayTitle: Object | undefined = media['displayTitle'];
    if (typeof id !== 'string' || id.length === 0 || typeof uri !== 'string' || uri.length === 0 ||
      uri.startsWith('preview://') || typeof title !== 'string' || title.length === 0) return undefined;
    if (duration !== undefined && (typeof duration !== 'number' || !Number.isFinite(duration) || duration < 0)) return undefined;
    if (displayTitle !== undefined && (typeof displayTitle !== 'string' || displayTitle.trim().length === 0)) return undefined;
    const resumeValue: Object | undefined = route['resumePositionMs'];
    if (resumeValue !== undefined && (typeof resumeValue !== 'number' || !Number.isFinite(resumeValue) ||
      resumeValue < 0 || (duration !== undefined && resumeValue > duration))) return undefined;
    const rememberValue: Object | undefined = route['rememberPlaybackPosition'];
    if (rememberValue !== undefined && typeof rememberValue !== 'boolean') return undefined;
    const historyEntryValue: Object | undefined = route['historyEntry'];
    if (historyEntryValue !== undefined && typeof historyEntryValue !== 'boolean') return undefined;
    const folderKeyValue: Object | undefined = route['folderKey'];
    if (folderKeyValue !== undefined && typeof folderKeyValue !== 'string') return undefined;
    const normalizedMedia: MediaItem = { id, uri, title, durationMs: duration as number | undefined,
      displayTitle: displayTitle as string | undefined };
    const leaseId: string | undefined = WebDavPlaybackLeaseRegistry.leaseIdOf(uri);
    const mediaServerLeaseId: string | undefined = MediaServerPlaybackLeaseRegistry.leaseIdOf(uri);
    const vodLeaseId: string | undefined = VodPlaybackLeaseRegistry.leaseIdOf(uri);
    const rawPlaylist: Object | undefined = route['playlist'];
    const rawPlaylistIndex: Object | undefined = route['playlistIndex'];
    let playlist: Array<MediaItem> | undefined = undefined;
    let playlistIndex: number | undefined = undefined;
    if (rawPlaylist !== undefined || rawPlaylistIndex !== undefined) {
      if (!Array.isArray(rawPlaylist) || typeof rawPlaylistIndex !== 'number' ||
        !Number.isInteger(rawPlaylistIndex) || rawPlaylistIndex < 0 || rawPlaylistIndex >= rawPlaylist.length) return undefined;
      const ids: Set<string> = new Set<string>();
      playlist = [];
      for (const rawEntry of rawPlaylist as Array<Object>) {
        if (rawEntry === null || typeof rawEntry !== 'object') return undefined;
        const entry: Record<string, Object> = rawEntry as Record<string, Object>;
        if (!this.hasOnlyKeys(entry, ['id', 'uri', 'title', 'durationMs', 'displayTitle'])) return undefined;
        const eId: Object | undefined = entry['id'];
        const eUri: Object | undefined = entry['uri'];
        const eTitle: Object | undefined = entry['title'];
        const eDur: Object | undefined = entry['durationMs'];
        const eDisplayTitle: Object | undefined = entry['displayTitle'];
        if (typeof eId !== 'string' || eId.length === 0 || ids.has(eId) || typeof eUri !== 'string' ||
          eUri.length === 0 || eUri.startsWith('preview://') || typeof eTitle !== 'string' || eTitle.length === 0 ||
          (eDur !== undefined && (typeof eDur !== 'number' || !Number.isFinite(eDur) || eDur < 0))) return undefined;
        if (WebDavPlaybackLeaseRegistry.leaseIdOf(eUri) !== leaseId) return undefined;
        if (MediaServerPlaybackLeaseRegistry.leaseIdOf(eUri) !== mediaServerLeaseId) return undefined;
        if (VodPlaybackLeaseRegistry.leaseIdOf(eUri) !== vodLeaseId) return undefined;
        if (eDisplayTitle !== undefined && (typeof eDisplayTitle !== 'string' || eDisplayTitle.trim().length === 0)) return undefined;
        ids.add(eId);
        playlist.push({ id: eId, uri: eUri, title: eTitle, durationMs: eDur as number | undefined,
          displayTitle: eDisplayTitle as string | undefined });
      }
      if (playlist.length === 0 || playlist[rawPlaylistIndex].id !== normalizedMedia.id) return undefined;
      playlistIndex = rawPlaylistIndex;
    }
    return {
      media: normalizedMedia, engineId: engineId as PlayerEngineId,
      resumePositionMs: resumeValue as number | undefined,
      rememberPlaybackPosition: rememberValue === undefined ? true : rememberValue as boolean,
      historyEntry: historyEntryValue === true, playlist, playlistIndex, folderKey: folderKeyValue as string | undefined
    };
  }

  private hasOnlyKeys(value: Record<string, Object>, allowed: ReadonlyArray<string>): boolean {
    for (const key of Object.keys(value)) {
      if (allowed.indexOf(key) < 0) return false;
    }
    return true;
  }

  private async networkResume(media: MediaItem): Promise<number | undefined> {
    if (!this.prefs.rememberPlaybackPosition) return undefined;
    const host: common.Context | undefined = this.getUIContext().getHostContext();
    if (host === undefined) return undefined;
    if (VodPlaybackLeaseRegistry.isLeaseUri(media.uri)) {
      const meta: VodProgressMeta | undefined = VodPlaybackLeaseRegistry.progressMetaOf(media.uri);
      if (meta === undefined) return undefined;
      try {
        const saved = await new VodProgressStore(host as common.UIAbilityContext)
          .readEntry(meta.workKey, meta.episodeLabel, meta.seasonNumber);
        if (saved !== undefined && saved.positionMs >= 10000 &&
          isUnfinishedProgress(saved.positionMs, saved.durationMs, false)) {
          return saved.positionMs;
        }
        return undefined;
      } catch (_) {
        return undefined;
      }
    }
    const identity = WebDavPlaybackLeaseRegistry.progressIdentity(media.uri);
    if (identity === undefined) return undefined;
    try {
      const store: NetworkProgressStore = new NetworkProgressStore(host as common.UIAbilityContext);
      const record = await store.load(await store.key(identity.serverId, identity.path));
      return record?.completed === false ? resumePositionOf(record.positionMs) : undefined;
    } catch (_) {
      return undefined;
    }
  }

  private openWhenReady(): void {
    if (!this.pageActive || this.openStarted || this.routeMedia === undefined || this.routeEngineId === undefined) return;
    if (this.routeEngineId === 'avplayer' && this.avSurfaceId.length === 0) return;
    this.openStarted = true;
    this.openingBoot = true;
    let resumeMs: number | undefined = this.routeResumePositionMs;
    const media: MediaItem = this.routeMedia;
    const engineId: PlayerEngineId = this.routeEngineId;
    const networkResumePromise: Promise<number | undefined> = resumeMs !== undefined
      ? Promise.resolve(resumeMs)
      : this.preferencesLoaded.then((): Promise<number | undefined> => this.networkResume(media));
    void Promise.all([
      this.loadCurrentVideoHistory(media),
      this.preferencesLoaded,
      networkResumePromise
    ]).then(async (ready: [void, void, number | undefined]): Promise<void> => {
      if (!this.pageActive) return;
      resumeMs = resumeMs ?? ready[2];
      if (this.btStream && resumeMs !== undefined && resumeMs > 0) {
        this.beginSeekLoading(resumeMs);
      }
      await this.openWithIntro(media, engineId, resumeMs);
      this.openingBoot = false;
      if (!this.pageActive) return;
      const defaultSpeed: number = this.prefs.defaultSpeed ?? 1;
      if (Math.abs(defaultSpeed - 1) > 0.01) void this.presenter.setPlaybackRate(defaultSpeed);
      if (this.controller.getState().phase === 'ready') {
        await this.controller.play().catch((): void => {});
      }
      if (this.btStream && this.seekLoading && this.pendingSeekTargetMs >= 0) {
        this.seekCommitFinished = true;
        const postOpen: PlayerState = this.controller.getState();
        if (postOpen.phase === 'playing' && postOpen.positionMs >= Math.max(0, this.pendingSeekTargetMs - 5000)) {
          this.clearSeekLoading();
        }
      }
      if (resumeMs !== undefined && resumeMs > 0) {
        this.pendingResumeNoticeMs = resumeMs;
        const resumeTargetMs: number = resumeMs;
        const generation: number = this.controller.getState().generation;
        setTimeout((): void => {
          if (!this.pageActive || this.routeMedia?.id !== media.id || this.controller.getState().generation !== generation) return;
          const st: PlayerState = this.controller.getState();
          if (this.btStream) {
            if (st.phase !== 'playing' || this.seekLoading) return;
            if (st.positionMs < 5000 && resumeTargetMs >= 10000) {
              void this.controller.seek(resumeTargetMs).catch((): void => {});
            }
            return;
          }
          const pos: number = st.positionMs;
          if (pos < Math.max(0, resumeTargetMs - 3000)) {
            void this.controller.seek(resumeTargetMs).catch((): void => {});
          }
        }, this.btStream ? 2500 : 250);
      }
    }).catch((): void => {
      this.openingBoot = false;
      if (this.btStream) this.clearSeekLoading();
    });
  }

  private playlistTarget(delta: number): number | undefined {
    const phase = this.presentation.phase;
    if (this.playlistBusy || phase === 'idle' || phase === 'opening' || phase === 'released') return undefined;
    return stepPlaylistIndex(this.routePlaylistIndex, delta, this.routePlaylist.length);
  }

  private async movePlaylist(delta: number, fromSession: boolean = false): Promise<void> {
    const index: number | undefined = this.playlistTarget(delta);
    if (index !== undefined) await this.selectPlaylistIndex(index, fromSession);
  }

  private async selectPlaylistIndex(index: number, fromSession: boolean = false): Promise<void> {
    if ((!this.pageActive && !fromSession) || this.teardownCompleted || this.teardownPending || this.routeEngineId === undefined || this.engineSwitchPending || this.leavingPlayback || this.retryInFlight || !Number.isInteger(index) ||
      index === this.routePlaylistIndex || this.playlistTarget(index - this.routePlaylistIndex) !== index) return;
    const media: MediaItem = this.routePlaylist[index];
    this.playlistBusy = true;
    this.menuState = CLOSED_MENU;
    this.refreshAutoHide(true);
    try {
      if (!(await this.pipController.stop())) {
        if (this.pageActive) this.showTransientOsd('画中画未关闭');
        return;
      }
      this.pipRequested = false;
      if ((!this.pageActive && !fromSession) || this.teardownCompleted || this.leavingPlayback) return;
      this.captureContinueFrame();
      await this.persistCurrentPlaybackHistory(true);
      if (WebDavPlaybackLeaseRegistry.isLeaseUri(this.routeMedia?.uri ?? '')) {
        await this.persistNetworkProgress(this.controller.getState(), true).catch((): void => {});
      }
      if (VodPlaybackLeaseRegistry.isLeaseUri(this.routeMedia?.uri ?? '')) {
        await this.persistVodProgress(this.controller.getState()).catch((): void => {});
      }
      this.stopMediaServerSync(this.controller.getState());
      this.stopOnlineBufferPolling();
      this.resetBtStallState(true);
      this.resetOnlineSubtitles();
      this.mediaServerSync.reset();
      this.lastMediaServerPhase = '';
      this.lastMediaServerGeneration = -1;
      if (this.routeMedia !== undefined) {
        MediaServerPlaybackLeaseRegistry.clearCachedSubtitles(this.routeMedia.uri);
      }
      if ((!this.pageActive && !fromSession) || this.teardownCompleted || this.leavingPlayback) return;
      this.routePlaylistIndex = index;
      this.routeMedia = media;
      this.syncVodRouteState(media.uri);
      this.routeResumePositionMs = undefined;
      this.routeHasResume = false;
      this.historyOpenPending = false;
      this.historyRouteError = false;
      this.completedGeneration = undefined;
      this.autoNext = false;
      this.ended = false;
      this.lastPersistedFingerprint = '';
      this.checkpointGate.reset();
      await this.loadCurrentVideoHistory(media);
      if ((!this.pageActive && !fromSession) || this.teardownCompleted || this.leavingPlayback) return;
      const networkTarget: number | undefined = await this.networkResume(media);
      const localTarget: number | undefined = !this.isAnyNetworkLeaseUri(media.uri) && this.rememberPlaybackPosition &&
        this.currentVideoHistory?.completed !== true
        ? resumePositionOf(this.currentVideoHistory?.positionMs) : undefined;
      const target: number | undefined = networkTarget ?? localTarget;
      if (this.teardownCompleted || this.leavingPlayback) return;
      const sessionRate: number = this.presentation.playbackRate;
      this.zoomScale = 1;
      this.panX = 0;
      this.panY = 0;
      this.freeRotateDeg = 0;
      this.trackCommandPort.resetVideoZoomPan();
      this.audioDelayMs = 0;
      this.trackCommandPort.setAudioDelayMs(0);
      this.mpvAudio = this.trackCommandPort.resetPlaybackAudio(this.prefs);
      await this.openWithIntro(media, this.routeEngineId, target);
      if (target !== undefined && target > 0) this.pendingResumeNoticeMs = target;
      if (Math.abs(sessionRate - 1) > 0.01) {
        void this.presenter.setPlaybackRate(sessionRate);
      } else if (this.prefs.defaultSpeed !== undefined && this.prefs.defaultSpeed !== 1) {
        void this.presenter.setPlaybackRate(this.prefs.defaultSpeed);
      }
      const nextPhase: string = this.controller.getState().phase;
      if (!this.teardownCompleted && (this.pageActive || fromSession) &&
        (nextPhase === 'ready' || nextPhase === 'paused' || nextPhase === 'buffering')) {
        void this.controller.play().catch((): void => {});
      }
    } catch (err) {
      const msg: string = err instanceof Error ? err.message : '';
      if (msg === 'VOD_CANDIDATE_SUPERSEDED' || msg === 'VOD_SNIFF_CANCELLED') return;
      // Controller publishes error state.
    } finally {
      this.playlistBusy = false;
    }
  }

  private waitForAvSurface(): Promise<boolean> {
    if (this.avSurfaceId !== '') return Promise.resolve(true);
    // Keep the AV surface mounted after its first use so a later switch can reuse the live ID.
    return new Promise<boolean>((resolve: (ready: boolean) => void): void => {
      const timer: number = setTimeout((): void => {
        if (this.avSurfaceWaiter === wrapped) this.finishAvSurfaceWait(false);
      }, 3000);
      const wrapped = (ready: boolean): void => { clearTimeout(timer); resolve(ready); };
      this.avSurfaceWaiter = wrapped;
      this.avSurfaceMounted = true;
    });
  }

  private finishAvSurfaceWait(ready: boolean): void {
    const waiter: ((ready: boolean) => void) | undefined = this.avSurfaceWaiter;
    this.avSurfaceWaiter = undefined;
    waiter?.(ready);
  }

  private onAvSurfaceLoad(surfaceId: string): void {
    if (this.teardownCompleted || surfaceId === '') return;
    const previous: string = this.avSurfaceId;
    this.avSurfaceId = surfaceId;
    recordDiagnostic({ level: 'debug', category: 'surface',
      eventCode: previous.length === 0 ? 'SURFACE_CREATE' : 'SURFACE_CHANGE',
      engine: 'avplayer', controllerGeneration: this.controller.getState().generation });
    this.finishAvSurfaceWait(true);
    this.openWhenReady();
  }

  private onAvSurfaceDestroy(surfaceId: string): void {
    if (this.avSurfaceId !== surfaceId) return;
    this.avSurfaceId = '';
    this.finishAvSurfaceWait(false);
    recordDiagnostic({ level: 'debug', category: 'surface', eventCode: 'SURFACE_DESTROY',
      engine: 'avplayer', controllerGeneration: this.controller.getState().generation });
  }

  private currentEngineId(): PlayerEngineId | undefined {
    return this.presentation.engineId ?? this.routeEngineId;
  }

  private hasPlaybackError(): boolean {
    if (this.btReconnecting || this.vodAutoRetrying) return false;
    if (this.presentation.phase === 'error') {
      const err = this.controller.getState().error;
      if (err?.code === 'VOD_CANDIDATE_SUPERSEDED' || err?.message === 'VOD_CANDIDATE_SUPERSEDED') {
        return false;
      }
    }
    return this.routeError.length > 0 || this.historyRouteError || this.presentation.phase === 'error';
  }

  private isAnyNetworkLeaseUri(uri: string | undefined): boolean {
    if (uri === undefined) return false;
    return WebDavPlaybackLeaseRegistry.isLeaseUri(uri) || MediaServerPlaybackLeaseRegistry.isLeaseUri(uri) || VodPlaybackLeaseRegistry.isLeaseUri(uri);
  }

  private isNetworkMedia(): boolean {
    return this.btStream || this.isAnyNetworkLeaseUri(this.routeMedia?.uri);
  }

  private syncMediaServerProgress(state: PlayerState): void {
    const uri: string | undefined = this.routeMedia?.uri;
    if (uri === undefined || !MediaServerPlaybackLeaseRegistry.isLeaseUri(uri)) return;
    if (state.media === undefined || state.media.id !== this.routeMedia?.id) return;
    const ctx: MediaServerSyncContext | undefined = MediaServerPlaybackLeaseRegistry.syncContextOf(uri);
    if (ctx === undefined) return;
    const phaseChanged: boolean = state.phase !== this.lastMediaServerPhase || state.generation !== this.lastMediaServerGeneration;
    const prevPhase: string = this.lastMediaServerPhase;
    this.lastMediaServerPhase = state.phase;
    this.lastMediaServerGeneration = state.generation;
    if (state.phase === 'playing') {
      this.mediaServerSync.onPlaying(ctx, state.positionMs);
      if (phaseChanged && prevPhase === 'paused') {
        this.mediaServerSync.onProgress(ctx, state.positionMs, false, true);
      } else {
        this.mediaServerSync.onProgress(ctx, state.positionMs, false, false);
      }
      this.maybeMarkMediaServerPlayed(state, ctx, state.positionMs, false);
    } else if (state.phase === 'paused' && phaseChanged) {
      this.mediaServerSync.onProgress(ctx, state.positionMs, true, true);
      this.maybeMarkMediaServerPlayed(state, ctx, state.positionMs, false);
    } else if (state.phase === 'ended') {
      this.maybeMarkMediaServerPlayed(state, ctx, state.positionMs, true);
    }
  }

  private maybeMarkMediaServerPlayed(
    state: PlayerState,
    ctx: MediaServerSyncContext,
    positionMs: number,
    ended: boolean
  ): void {
    if (!this.prefs.rememberPlaybackPosition) return;
    if (this.mediaServerMarkedPlayedGeneration === state.generation) return;
    if (!isVideoWatchCompleted(positionMs, state.durationMs, ended, this.introOutro?.outroMs, this.chapters)) return;
    this.mediaServerMarkedPlayedGeneration = state.generation;
    const host: common.Context | undefined = this.getUIContext().getHostContext();
    void this.mediaServerSync.markPlayed(ctx).then((ok: boolean): void => {
      if (ok && host !== undefined && ctx.watchWork !== undefined) {
        void syncMediaServerCompletedToWatchMark(
          host as common.UIAbilityContext,
          ctx.server,
          ctx.token,
          ctx.watchWork
        ).catch((): void => {});
      }
    });
  }

  private syncMediaServerProgressOnHide(state: PlayerState): void {
    const uri: string | undefined = this.routeMedia?.uri;
    if (uri === undefined || !MediaServerPlaybackLeaseRegistry.isLeaseUri(uri)) return;
    if (state.phase !== 'playing' && state.phase !== 'paused') return;
    const ctx: MediaServerSyncContext | undefined = MediaServerPlaybackLeaseRegistry.syncContextOf(uri);
    if (ctx === undefined) return;
    this.mediaServerSync.onProgress(ctx, state.positionMs, state.phase !== 'playing', true);
    this.maybeMarkMediaServerPlayed(state, ctx, state.positionMs, false);
    notifyPlaybackHistoryChanged();
  }

  private notifyMediaServerSeek(targetMs: number): void {
    const uri: string | undefined = this.routeMedia?.uri;
    if (uri === undefined || !MediaServerPlaybackLeaseRegistry.isLeaseUri(uri)) return;
    const ctx: MediaServerSyncContext | undefined = MediaServerPlaybackLeaseRegistry.syncContextOf(uri);
    if (ctx === undefined) return;
    this.mediaServerSync.onProgress(ctx, targetMs, this.controller.getState().phase === 'paused', true);
  }

  private stopMediaServerSync(state: PlayerState, positionOverrideMs?: number): void {
    const uri: string | undefined = this.routeMedia?.uri;
    if (uri === undefined || !MediaServerPlaybackLeaseRegistry.isLeaseUri(uri)) return;
    const ctx: MediaServerSyncContext | undefined = MediaServerPlaybackLeaseRegistry.syncContextOf(uri);
    const posMs: number = positionOverrideMs !== undefined ? positionOverrideMs : state.positionMs;
    this.mediaServerSync.onStopped(ctx, posMs);
    if (ctx !== undefined) {
      this.maybeMarkMediaServerPlayed(state, ctx, posMs, positionOverrideMs !== undefined || state.phase === 'ended');
    }
    notifyPlaybackHistoryChanged();
  }

  private errorKind(): PlayerErrorKind {
    if (this.historyRouteError) return 'other';
    if (this.presentation.canRetryWithMpv) return 'use-mpv';
    if (this.isNetworkMedia()) return 'network';
    return 'other';
  }

  private playbackErrorSummary(): string {
    if (this.routeError.length > 0) return this.routeError;
    if (this.routeMedia !== undefined &&
      MediaServerPlaybackLeaseRegistry.lastErrorOf(this.routeMedia.uri) === 'MEDIA_SERVER_TRANSCODE_UNAVAILABLE') {
      return '服务端转码不可用，可切回原画播放';
    }
    return errorSummary(this.errorKind());
  }

  private async reselectHistoryMedia(): Promise<void> {
    if (!this.historyRouteError || this.historyReselecting || this.routeMedia === undefined || this.routeEngineId === undefined) return;
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) return;
    this.historyReselecting = true;
    try {
      const uri: string | undefined = await this.videoPicker.pickOneVideo(hostContext as common.UIAbilityContext);
      if (uri === undefined || this.teardownCompleted || this.leavingPlayback) return;
      if (!(await this.pipController.stop())) {
        if (this.pageActive) this.showTransientOsd('画中画未关闭');
        return;
      }
      this.pipRequested = false;
      if (this.teardownCompleted || this.leavingPlayback) return;
      const prev: MediaItem = this.routeMedia;
      const media: MediaItem = prev.durationMs === undefined ? { id: prev.id, uri, title: prev.title }
        : { id: prev.id, uri, title: prev.title, durationMs: prev.durationMs };
      this.routeMedia = media;
      this.historyRouteError = false;
      this.historyOpenPending = true;
      this.openStarted = true;
      await this.openWithIntro(media, this.routeEngineId, this.routeResumePositionMs);
      if (!this.teardownCompleted && this.pageActive && this.controller.getState().phase === 'ready') {
        void this.controller.play().catch((): void => {});
      }
    } catch (_) {
      // Controller retains error state.
    } finally {
      this.historyReselecting = false;
    }
  }

  private mpvSubtitleCommandsEnabled(): boolean {
    return this.currentEngineId() === 'mpv' && this.mpvSurfaceReady &&
      this.trackSnapshot.commandStatus !== 'pending' && this.trackSnapshot.externalSubtitleStatus !== 'picker-open';
  }

  private requestExternalSubtitle(): void {
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined || !this.mpvSubtitleCommandsEnabled()) return;
    const wasPlaying: boolean = this.controller.getState().phase === 'playing';
    if (wasPlaying) void this.controller.pause().catch((): void => {});
    this.subtitlePickerInFlight = true;
    void this.trackPresenter.requestAddExternalSubtitle(this.subtitlePicker, hostContext).finally((): void => {
      this.subtitlePickerInFlight = false;
      if (this.teardownPending) {
        this.teardownPending = false;
        this.stopSystemVolumeTracking();
    this.teardownPlayer();
      } else if (wasPlaying && this.pageActive && !this.teardownCompleted) {
        void this.controller.play().catch((): void => {});
      }
    });
  }

  private resetOnlineSubtitles(): void {
    this.onlineSubSearchSeq += 1;
    this.onlineSubQuery = '';
    this.onlineSubLangFilter = 'all';
    this.onlineSubItems = [];
    this.onlineSubLoading = false;
    this.onlineSubError = '';
    this.onlineSubLoadingId = '';
    this.onlineSubAppliedIds = [];
    this.onlineSubSuggestions = [];
    this.onlineSubTrackByItemId.clear();
    this.onlineSubSearchedOnce = false;
    this.onlineSubSessionKey = '';
  }

  private openOnlineSubtitleSearch(): void {
    if (!this.mpvSubtitleCommandsEnabled()) return;
    const state: PlayerState = this.controller.getState();
    const media: MediaItem | undefined = state.media ?? this.routeMedia;
    const sessionKey: string = media !== undefined ? `${state.generation}:${media.id}` : '';
    if (sessionKey !== this.onlineSubSessionKey) {
      this.resetOnlineSubtitles();
      this.onlineSubSessionKey = sessionKey;
    }
    this.getUIContext().animateTo({ curve: Motion.springPanel }, (): void => {
      this.menuState = openMenuSubPage(this.menuState, 'subtitle-online');
    });
    this.refreshAutoHide(true);
    const hint: PlaybackSubtitleHint | undefined = media !== undefined ? getPlaybackSubtitleHint(media.uri) : undefined;
    const hintTitle: string | undefined = hint?.englishTitle ?? hint?.title;
    this.onlineSubSuggestions = media !== undefined
      ? buildOnlineSubtitleQuerySuggestions(media.title, media.displayTitle, hintTitle)
      : [];
    const shouldAutoSearch: boolean = !this.onlineSubSearchedOnce || (this.onlineSubError.length > 0 && this.onlineSubItems.length === 0);
    if (!shouldAutoSearch || this.onlineSubLoading) return;
    if (this.onlineSubQuery.trim().length === 0 && media !== undefined) {
      this.onlineSubQuery = buildDefaultOnlineSubtitleQuery(media.title, media.displayTitle, hintTitle);
    }
    if (this.onlineSubQuery.trim().length > 0 || (hint?.imdbId?.trim().length ?? 0) > 0) {
      void this.runOnlineSubtitleSearch(this.onlineSubQuery);
    } else {
      this.onlineSubError = '请输入搜索关键词';
    }
  }

  private async runOnlineSubtitleSearch(rawQuery: string): Promise<void> {
    const query: string = rawQuery.trim();
    const state: PlayerState = this.controller.getState();
    const media: MediaItem | undefined = state.media ?? this.routeMedia;
    const hint: PlaybackSubtitleHint | undefined = media !== undefined ? getPlaybackSubtitleHint(media.uri) : undefined;
    if (query.length === 0 && (hint?.imdbId?.trim().length ?? 0) === 0) {
      this.onlineSubError = '请输入搜索关键词';
      return;
    }
    const seq: number = ++this.onlineSubSearchSeq;
    this.onlineSubQuery = rawQuery;
    this.onlineSubLoading = true;
    this.onlineSubError = '';
    this.onlineSubSearchedOnce = true;
    try {
      const result: OnlineSubtitleSearchResult = await OnlineSubtitleService.search(query, {
        videoTitle: media?.title,
        durationMs: state.durationMs ?? media?.durationMs,
        imdbId: hint?.imdbId,
        season: hint?.season,
        episode: hint?.episode,
        preferredLanguages: this.prefs.subtitleLanguagePriority
      });
      if (!this.pageActive || seq !== this.onlineSubSearchSeq) return;
      this.onlineSubItems = result.items;
      if (result.items.length === 0 && result.failedSources.length > 0) {
        this.onlineSubError = `搜索失败：${result.failedSources.join('、')}`;
      } else if (result.failedSources.length > 0) {
        this.onlineSubError = `部分源不可用：${result.failedSources.join('、')}`;
      } else {
        this.onlineSubError = '';
      }
    } catch (_) {
      if (!this.pageActive || seq !== this.onlineSubSearchSeq) return;
      this.onlineSubError = '搜索失败，请检查网络后重试';
    } finally {
      if (seq === this.onlineSubSearchSeq) {
        this.onlineSubLoading = false;
      }
    }
  }

  private async applyOnlineSubtitle(item: OnlineSubtitleItem): Promise<void> {
    if (!this.mpvSubtitleCommandsEnabled() || this.onlineSubLoadingId.length > 0) return;
    if (this.onlineSubAppliedIds.indexOf(item.id) >= 0) {
      this.removeOnlineSubtitle(item.id);
      return;
    }
    const host: common.Context | undefined = this.getUIContext().getHostContext();
    if (host === undefined) return;
    const generation: number = this.controller.getState().generation;
    this.onlineSubLoadingId = item.id;
    try {
      const path: string = await OnlineSubtitleService.downloadToCache(item, (host as common.UIAbilityContext).cacheDir);
      if (!this.pageActive || this.teardownCompleted || this.controller.getState().generation !== generation) return;
      const trackId: string | undefined = this.trackCommandPort.addLocalSubtitleTrack(path, item.title, subtitleLangCodeForOnline(item.langGroup));
      if (trackId !== undefined) {
        if (trackId.length > 0) {
          this.onlineSubTrackByItemId.set(item.id, trackId);
        }
        if (this.onlineSubAppliedIds.indexOf(item.id) < 0) {
          this.onlineSubAppliedIds = this.onlineSubAppliedIds.concat([item.id]);
        }
        this.showTransientOsd('已加载字幕');
      } else {
        this.showTransientOsd('字幕加载失败');
      }
    } catch (_) {
      if (this.pageActive && !this.teardownCompleted) {
        this.showTransientOsd('字幕下载失败');
      }
    } finally {
      if (this.onlineSubLoadingId === item.id) {
        this.onlineSubLoadingId = '';
      }
    }
  }

  private countUnusedOnlineSubtitles(): number {
    const primaryId: string | null | undefined = this.trackSnapshot?.selectedSubtitleTrackId;
    const secondaryId: string | null = this.secondarySubtitleTrackId;
    let count: number = 0;
    for (let i: number = 0; i < this.onlineSubAppliedIds.length; i++) {
      const trackId: string | undefined = this.onlineSubTrackByItemId.get(this.onlineSubAppliedIds[i]);
      if (trackId !== undefined && trackId.length > 0 && trackId !== primaryId && trackId !== secondaryId) {
        count += 1;
      }
    }
    return count;
  }

  private syncRemovedSubtitleState(removedTrackIds: ReadonlyArray<string>): void {
    if (removedTrackIds.length === 0) return;
    if (this.secondarySubtitleTrackId !== null && removedTrackIds.indexOf(this.secondarySubtitleTrackId) >= 0) {
      this.secondarySubtitleTrackId = null;
    }
    const removedItemIds: Array<string> = [];
    this.onlineSubTrackByItemId.forEach((trackId: string, itemId: string): void => {
      if (removedTrackIds.indexOf(trackId) >= 0) {
        removedItemIds.push(itemId);
      }
    });
    for (let i: number = 0; i < removedItemIds.length; i++) {
      this.onlineSubTrackByItemId.delete(removedItemIds[i]);
    }
    if (removedItemIds.length > 0) {
      this.onlineSubAppliedIds = this.onlineSubAppliedIds.filter((id: string): boolean => removedItemIds.indexOf(id) < 0);
    }
  }

  private removeOnlineSubtitle(itemId: string): void {
    const trackId: string | undefined = this.onlineSubTrackByItemId.get(itemId);
    if (trackId !== undefined && trackId.length > 0) {
      this.trackCommandPort.removeExternalSubtitleTrack(trackId);
      if (this.secondarySubtitleTrackId === trackId) {
        this.secondarySubtitleTrackId = null;
      }
    }
    this.onlineSubTrackByItemId.delete(itemId);
    this.onlineSubAppliedIds = this.onlineSubAppliedIds.filter((id: string): boolean => id !== itemId);
    this.showTransientOsd('已移除字幕');
  }

  private pruneUnusedOnlineSubtitles(): void {
    const primaryId: string | null | undefined = this.trackSnapshot?.selectedSubtitleTrackId;
    const secondaryId: string | null = this.secondarySubtitleTrackId;
    const unusedItemIds: Array<string> = [];
    const unusedTrackIds: Array<string> = [];
    for (let i: number = 0; i < this.onlineSubAppliedIds.length; i++) {
      const itemId: string = this.onlineSubAppliedIds[i];
      const trackId: string | undefined = this.onlineSubTrackByItemId.get(itemId);
      if (trackId !== undefined && trackId.length > 0 && trackId !== primaryId && trackId !== secondaryId) {
        unusedItemIds.push(itemId);
        unusedTrackIds.push(trackId);
      }
    }
    if (unusedTrackIds.length === 0) return;
    this.trackCommandPort.removeExternalSubtitleTracks(unusedTrackIds);
    for (let i: number = 0; i < unusedItemIds.length; i++) {
      this.onlineSubTrackByItemId.delete(unusedItemIds[i]);
    }
    this.onlineSubAppliedIds = this.onlineSubAppliedIds.filter((id: string): boolean => unusedItemIds.indexOf(id) < 0);
    this.showTransientOsd(`已清理 ${unusedItemIds.length} 条未用字幕`);
  }

  private clearOnlineSubtitles(): void {
    const trackIds: Array<string> = [];
    this.onlineSubTrackByItemId.forEach((trackId: string): void => {
      if (trackId.length > 0) trackIds.push(trackId);
    });
    if (trackIds.length > 0) {
      this.trackCommandPort.removeExternalSubtitleTracks(trackIds);
    }
    if (this.secondarySubtitleTrackId !== null && trackIds.indexOf(this.secondarySubtitleTrackId) >= 0) {
      this.secondarySubtitleTrackId = null;
    }
    this.onlineSubTrackByItemId.clear();
    this.onlineSubAppliedIds = [];
    this.showTransientOsd('已清空在线字幕');
  }

  private removeExternalSubtitleTrack(trackId: string): void {
    this.trackCommandPort.removeExternalSubtitleTrack(trackId);
    this.syncRemovedSubtitleState([trackId]);
    this.showTransientOsd('已移除外挂字幕');
  }

  private clearAllExternalSubtitles(): void {
    const extIds: Array<string> = this.trackSnapshot.subtitles.tracks
      .filter((t: TrackDescriptor): boolean => t.source === 'external')
      .map((t: TrackDescriptor): string => t.id);
    this.trackCommandPort.removeAllExternalSubtitleTracks();
    this.syncRemovedSubtitleState(extIds);
    this.onlineSubTrackByItemId.clear();
    this.onlineSubAppliedIds = [];
    this.showTransientOsd('已清空外挂字幕');
  }

  private blockers(): AutoHideBlockers {
    return {
      playing: this.presentation.phase === 'playing',
      seeking: this.presentation.isSeeking,
      menuOpen: this.menuState.root !== 'none',
      error: this.hasPlaybackError(),
      accessibilityFocused: false,
      locked: this.presentation.locked
    };
  }

  private clearLockAutoHide(): void {
    if (this.lockAutoHideTimer !== undefined) {
      clearTimeout(this.lockAutoHideTimer);
      this.lockAutoHideTimer = undefined;
    }
  }

  private resetBtStallState(resetCount: boolean = true): void {
    this.btStallSinceMs = 0;
    this.btLastObservedPosMs = -1;
    if (resetCount) {
      this.btAutoReconnectCount = 0;
    }
  }

  private async autoReconnectBtPlayback(btPlayback: BtStreamPlayback, positionMs?: number,
    durationMs?: number): Promise<void> {
    if (!this.btStream || this.btReconnecting || this.retryInFlight || this.teardownCompleted ||
      !this.pageActive || this.leavingPlayback || this.routeMedia === undefined || this.routeEngineId === undefined) {
      return;
    }
    if (btPlayback.reconnect === undefined) return;
    this.btReconnecting = true;
    this.bufferSpeedText = '正在自动重连节点…';
    try {
      await btPlayback.reconnect(positionMs, durationMs);
      if (this.teardownCompleted || !this.pageActive || this.leavingPlayback ||
        this.routeMedia === undefined || this.routeEngineId === undefined) {
        return;
      }
      if (btPlayerPlayback(this.routeMedia.uri) !== btPlayback) return;
      const targetMs: number | undefined = positionMs !== undefined && positionMs > 0 ? positionMs : undefined;
      await this.openWithIntro(this.routeMedia, this.routeEngineId, targetMs);
      if (!this.teardownCompleted && this.pageActive && this.controller.getState().phase === 'ready') {
        await this.controller.play().catch((): void => {});
      }
    } catch (_) {
      // Preserve current state; subsequent stall checks or manual retry can recover.
    } finally {
      this.btReconnecting = false;
    }
  }

  private async retryCurrentPlayback(): Promise<void> {
    if (this.routeMedia === undefined || this.routeEngineId === undefined || this.teardownCompleted || this.leavingPlayback ||
      this.engineSwitchPending || this.playlistBusy || this.retryInFlight) return;
    this.cancelActiveSniff();
    this.retryInFlight = true;
    this.resetBtStallState(true);
    this.resetVodAutoRetry();
    this.routeError = '';
    this.ended = false;
    const state: PlayerState = this.controller.getState();
    const resumePos: number | undefined = state.positionMs > 0 ? state.positionMs : this.routeResumePositionMs;
    try {
      if (this.btStream) {
        const btPlayback: BtStreamPlayback | undefined = btPlayerPlayback(this.routeMedia.uri);
        if (btPlayback === undefined) {
          this.getUIContext().getPromptAction().showToast({ message: 'BT 会话已结束，请重新打开片源' });
          void this.leavePlayback();
          return;
        }
        if (btPlayback.reconnect !== undefined) {
          this.btReconnecting = true;
          this.bufferSpeedText = '正在重新连接节点…';
          let reconnectTimerActive: boolean = true;
          let reconnectStatusInFlight: boolean = false;
          const reconnectTimer: number = setInterval((): void => {
            if (!reconnectTimerActive || reconnectStatusInFlight || this.teardownCompleted || !this.pageActive) return;
            reconnectStatusInFlight = true;
            void BtStreamSession.activeStatusAsync().then((st): void => {
              if (reconnectTimerActive && st !== undefined && this.btReconnecting && !this.teardownCompleted && this.pageActive) {
                this.bufferSpeedText = `重连节点 · ${formatSize(st.downloadRate)}/s · ${st.numPeers} 节点`;
              }
            }).catch((): void => {}).finally((): void => {
              reconnectStatusInFlight = false;
            });
          }, 500);
          try {
            await btPlayback.reconnect(resumePos, state.durationMs);
          } finally {
            reconnectTimerActive = false;
            clearInterval(reconnectTimer);
          }
          if (this.teardownCompleted || !this.pageActive) {
            this.btReconnecting = false;
            return;
          }
        }
      }
      if (state.error?.operation === 'seek') {
        await this.controller.open(this.routeMedia, this.routeEngineId, state.positionMs);
      } else {
        await this.openWithIntro(this.routeMedia, this.routeEngineId, resumePos);
      }
      if (!this.teardownCompleted && this.pageActive && this.controller.getState().phase === 'ready') {
        await this.controller.play();
      }
    } catch (err) {
      const msg: string = err instanceof Error ? err.message : '';
      if (msg === 'VOD_CANDIDATE_SUPERSEDED' || msg === 'VOD_SNIFF_CANCELLED') return;
      // Controller publishes error state.
    } finally {
      this.btReconnecting = false;
      this.retryInFlight = false;
    }
  }

  private refreshAutoHide(force: boolean = false): void {
    const b: AutoHideBlockers = this.blockers();
    const key: string = `${b.playing}|${b.seeking}|${b.menuOpen}|${b.error}|${b.accessibilityFocused}|${b.locked}`;
    if (!force && key === this.lastAutoHideBlockerKey) return;
    this.lastAutoHideBlockerKey = key;
    this.clearLockAutoHide();
    if (this.presentation.controlsVisible) {
      if (b.locked && !b.error) {
        this.autoHideMachine?.cancel();
        this.lockAutoHideTimer = setTimeout((): void => {
          this.lockAutoHideTimer = undefined;
          if (this.pageActive && this.presentation.locked && this.presentation.controlsVisible) {
            this.presenter.setControlsVisible(false);
          }
        }, 3000);
      } else {
        this.autoHideMachine?.showAndSchedule(b, CONTROL_HIDE_DELAY_MS);
      }
    } else {
      this.autoHideMachine?.cancel();
    }
  }

  private syncSystemBars(visible: boolean): void {
    if (this.lastSystemBarsVisible === visible) return;
    this.lastSystemBarsVisible = visible;
    void this.injectedSystemControls.setSystemBarsVisible(visible);
  }

  private showControls(): void {
    this.presenter.setControlsVisible(true);
    this.refreshAutoHide(true);
  }

  private handleCanvasTap(): void {
    const now: number = Date.now();
    if (!this.presentation.locked && this.menuState.root === 'none' &&
      this.lastDoubleTapZone !== '' && now - this.lastDoubleTapAt <= 1200 &&
      (this.lastDoubleTapZone === 'left' || this.lastDoubleTapZone === 'right')) {
      this.handleDoubleTap(this.lastDoubleTapZone);
      return;
    }
    if (this.menuState.root !== 'none') {
      this.menuState = CLOSED_MENU;
      this.refreshAutoHide(true);
      return;
    }
    if (this.presentation.controlsVisible && Date.now() - this.lastSeekBarInteractAt < 350) {
      this.refreshAutoHide(true);
      return;
    }
    if (!this.presentation.controlsVisible) {
      this.showControls();
      if (this.presentation.locked) this.showTransientOsd('屏幕已锁定');
    } else {
      this.presenter.setControlsVisible(false);
      this.autoHideMachine?.cancel();
    }
  }

  private async gestureFeedback(): Promise<void> {
    if (this.hapticUnavailable || !canIUse('SystemCapability.Sensors.MiscDevice')) return;
    try {
      await vibrator.startVibration({ type: 'time', duration: 10 }, { usage: 'touch' });
    } catch (_) {
      this.hapticUnavailable = true;
      recordDiagnostic({ level: 'warn', category: 'page', eventCode: 'HAPTIC_UNAVAILABLE' });
    }
  }

  private handleDoubleTap(zone: TapZone): void {
    if (this.menuState.root !== 'none') {
      this.menuState = CLOSED_MENU;
      this.refreshAutoHide(true);
      return;
    }
    const stepMs: number = (this.prefs.seekStepSeconds ?? 10) * 1000;
    if (zone === 'center') {
      void this.toggleFromDoubleTap();
      return;
    }
    if (!canSeekByGesture(this.presentation.durationMs)) return;
    const now: number = Date.now();
    const stepSec: number = Math.round(stepMs / 1000);
    if (this.lastDoubleTapZone === zone && now - this.lastDoubleTapAt <= 1200) {
      this.doubleTapAccumSec += stepSec;
    } else {
      this.doubleTapAccumSec = stepSec;
      this.lastDoubleTapZone = zone;
    }
    this.lastDoubleTapAt = now;
    const delta: number = zone === 'left' ? -stepMs : stepMs;
    this.ended = false;
    void this.presenter.skipBy(delta);
    this.notifyMediaServerSeek(clampSeekPosition(this.presentation.positionMs + delta, this.presentation.durationMs));
    this.showTransientOsd(zone === 'left' ? `后退 ${this.doubleTapAccumSec} 秒` : `前进 ${this.doubleTapAccumSec} 秒`);
  }

  private async toggleFromDoubleTap(): Promise<void> {
    if (this.playbackTapPending) return;
    const previous: PlayerState = this.controller.getState();
    this.ended = false;
    this.playbackTapPending = true;
    try {
      await this.presenter.togglePlayback();
      const state: PlayerState = this.controller.getState();
      if (!this.pageActive || !this.pageShown || this.presentation.locked || state.generation !== previous.generation) return;
      const feedback: PlaybackTapFeedback = doubleTapPlaybackFeedback(previous.phase, state.phase);
      if (feedback !== '') this.showTransientOsd('', feedback);
    } catch (_) {
      // The controller publishes playback errors for the existing error UI.
    } finally {
      this.playbackTapPending = false;
    }
  }

  private handleLongPressStart(): void {
    if (this.speedBeforeLongPress !== undefined || this.presentation.phase !== 'playing') return;
    void this.gestureFeedback();
    this.speedBeforeLongPress = this.presentation.playbackRate;
    const preferred: number = this.prefs.longPressSpeed ?? 2;
    const speed: number = this.speedBeforeLongPress >= preferred
      ? Math.min(3, Math.max(preferred + 0.5, this.speedBeforeLongPress + 0.5))
      : preferred;
    void this.presenter.setPlaybackRate(speed);
    this.osdMeterKind = '';
    this.osdText = `${speed.toFixed(1)}× 倍速播放中`;
  }

  private handleLongPressEnd(): void {
    if (this.speedBeforeLongPress === undefined) return;
    const prev: number = this.speedBeforeLongPress;
    this.speedBeforeLongPress = undefined;
    void this.presenter.setPlaybackRate(prev);
    this.osdText = '';
  }

  private clearOsdTimer(): void {
    if (this.osdClearTimer !== undefined) {
      clearTimeout(this.osdClearTimer);
      this.osdClearTimer = undefined;
    }
    this.playbackTapFeedback = '';
    this.osdMeterKind = '';
  }

  private showTransientOsd(text: string, feedback: PlaybackTapFeedback = ''): void {
    this.clearOsdTimer();
    this.osdText = text;
    this.playbackTapFeedback = feedback;
    this.osdClearTimer = setTimeout((): void => {
      this.osdText = '';
      this.playbackTapFeedback = '';
      this.osdClearTimer = undefined;
    }, feedback === '' ? 900 : 800);
  }

  private showTopNotice(text: string, actionLabel: string = '', action?: () => void, durationMs: number = 2000): void {
    if (this.noticeClearTimer !== undefined) clearTimeout(this.noticeClearTimer);
    this.notice = text;
    this.noticeActionLabel = actionLabel;
    this.noticeAction = action;
    this.noticeClearTimer = setTimeout((): void => {
      this.notice = '';
      this.noticeActionLabel = '';
      this.noticeAction = undefined;
      this.noticeClearTimer = undefined;
    }, durationMs);
  }

  private clearSleepTimer(): void {
    if (this.sleepTimerId !== undefined) {
      clearTimeout(this.sleepTimerId);
      this.sleepTimerId = undefined;
    }
  }

  private setSleepMinutes(minutes: number): void {
    this.clearSleepTimer();
    this.sleepMinutes = minutes;
    if (minutes === 0) {
      this.showTransientOsd('已关闭定时');
      return;
    }
    if (minutes === SLEEP_END_OF_EPISODE) {
      this.showTransientOsd('播完本集后暂停');
      return;
    }
    this.showTransientOsd(`${minutes} 分钟后暂停播放`);
    this.sleepTimerId = setTimeout((): void => {
      this.sleepTimerId = undefined;
      this.sleepMinutes = 0;
      if (this.pageActive && !this.teardownCompleted) {
        void this.controller.pause().catch((): void => {});
        this.showTransientOsd('定时关闭已暂停播放');
      }
    }, minutes * 60 * 1000);
  }

  private selectVolumeBoost(percent: number): void {
    this.mpvAudio = this.trackCommandPort.setVolumeBoost(percent);
    const nextPrefs: AppPreferences = withPreferences(this.prefs, { volumeBoostPercent: percent });
    this.prefs = nextPrefs;
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext !== undefined) {
      void new PreferencesStore(hostContext as common.UIAbilityContext).save(nextPrefs);
    }
  }

  private toggleNightMode(on: boolean): void {
    this.mpvAudio = this.trackCommandPort.setNightMode(on);
    const nextPrefs: AppPreferences = withPreferences(this.prefs, { nightMode: on });
    this.prefs = nextPrefs;
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext !== undefined) {
      void new PreferencesStore(hostContext as common.UIAbilityContext).save(nextPrefs);
    }
  }

  private selectAudioEffectPreset(preset: AudioEffectPreset): void {
    this.mpvAudio = this.trackCommandPort.setAudioEffectPreset(preset);
    const nextPrefs: AppPreferences = withPreferences(this.prefs, { audioEffectPreset: preset });
    this.prefs = nextPrefs;
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext !== undefined) {
      void new PreferencesStore(hostContext as common.UIAbilityContext).save(nextPrefs);
    }
    this.refreshAutoHide(true);
  }

  private selectAudioChannelMode(mode: AudioChannelMode): void {
    this.mpvAudio = this.trackCommandPort.setAudioChannelMode(mode);
    const nextPrefs: AppPreferences = withPreferences(this.prefs, { audioChannelMode: mode });
    this.prefs = nextPrefs;
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext !== undefined) {
      void new PreferencesStore(hostContext as common.UIAbilityContext).save(nextPrefs);
    }
    this.refreshAutoHide(true);
  }

  private selectDeband(mode: DebandMode): void {
    this.debandMode = mode;
    this.trackCommandPort.setDeband(mode);
    const sessionOnly: boolean = this.prefs.enhanceSessionOnly ?? true;
    if (!sessionOnly) {
      const nextPrefs: AppPreferences = withPreferences(this.prefs, { debandMode: mode });
      this.prefs = nextPrefs;
      const hostContext = this.getUIContext().getHostContext();
      if (hostContext !== undefined) void new PreferencesStore(hostContext as common.UIAbilityContext).save(nextPrefs);
    }
    const label: string = mode === 'high' ? '强力' : (mode === 'low' ? '轻度' : '关闭');
    this.showTransientOsd(sessionOnly ? `去色带：${label}（仅本次播放）` : `去色带：${label}`);
    this.refreshAutoHide(true);
  }

  private clearSdrToHdrRedrawTimer(): void {
    if (this.sdrToHdrRedrawTimer !== -1) {
      clearTimeout(this.sdrToHdrRedrawTimer);
      this.sdrToHdrRedrawTimer = -1;
    }
  }

  private selectSdrToHdr(mode: SdrToHdrMode): void {
    this.clearSdrToHdrRedrawTimer();
    this.sdrToHdrMode = mode;
    this.trackCommandPort.setSdrToHdr(mode, this.sourceIsHdr);
    const sessionOnly: boolean = this.prefs.enhanceSessionOnly ?? true;
    if (!sessionOnly) {
      const nextPrefs: AppPreferences = withPreferences(this.prefs, { sdrToHdrMode: mode });
      this.prefs = nextPrefs;
      const hostContext = this.getUIContext().getHostContext();
      if (hostContext !== undefined) void new PreferencesStore(hostContext as common.UIAbilityContext).save(nextPrefs);
    }
    const label: string = mode === 'high' ? '高' : (mode === 'medium' ? '中' : (mode === 'low' ? '低' : '关闭'));
    if (mode !== 'off' && this.sourceIsHdr) {
      this.showTransientOsd(`SDR 转 HDR：${label}（当前为 HDR 片源，自动旁路）`);
    } else {
      this.showTransientOsd(sessionOnly ? `SDR 转 HDR：${label}（仅本次播放）` : `SDR 转 HDR：${label}`);
    }
    this.refreshAutoHide(true);
    if (this.controller.getState().phase === 'paused') {
      this.sdrToHdrRedrawTimer = setTimeout((): void => {
        this.sdrToHdrRedrawTimer = -1;
        if (this.pageActive && !this.teardownCompleted && this.controller.getState().phase === 'paused') {
          this.trackCommandPort.refreshPausedSdrToHdrFrame();
        }
      }, 60);
    }
  }

  private selectToneMapping(mode: ToneMappingMode): void {
    this.toneMappingMode = mode;
    this.trackCommandPort.setToneMapping(mode);
    const nextPrefs: AppPreferences = withPreferences(this.prefs, { toneMappingMode: mode });
    this.prefs = nextPrefs;
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext !== undefined) void new PreferencesStore(hostContext as common.UIAbilityContext).save(nextPrefs);
    this.refreshAutoHide(true);
  }

  private selectDeinterlace(mode: DeinterlaceMode): void {
    this.deinterlaceMode = mode;
    this.trackCommandPort.setDeinterlace(mode);
    const nextPrefs: AppPreferences = withPreferences(this.prefs, { deinterlaceMode: mode });
    this.prefs = nextPrefs;
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext !== undefined) void new PreferencesStore(hostContext as common.UIAbilityContext).save(nextPrefs);
    this.refreshAutoHide(true);
  }

  private syncPlaybackClock(snapshot: PlayerControlsSnapshot): void {
    if (this.playbackClock.positionMs !== snapshot.positionMs) this.playbackClock.positionMs = snapshot.positionMs;
    if (this.playbackClock.durationMs !== snapshot.durationMs) this.playbackClock.durationMs = snapshot.durationMs;
    const previewMs: number = snapshot.previewPositionMs ?? -1;
    if (this.playbackClock.previewPositionMs !== previewMs) this.playbackClock.previewPositionMs = previewMs;
    if (this.playbackClock.isSeeking !== snapshot.isSeeking) this.playbackClock.isSeeking = snapshot.isSeeking;
  }

  private updateVideoColor(color: MpvVideoColor): void {
    const next: MpvVideoColor = {
      brightness: color.brightness,
      contrast: color.contrast,
      saturation: color.saturation,
      gamma: color.gamma
    };
    const now: number = Date.now();
    if (now - this.lastColorUpdateMs >= 16) {
      this.lastColorUpdateMs = now;
      this.pendingColorUpdate = undefined;
      if (this.colorFlushTimer !== -1) {
        clearTimeout(this.colorFlushTimer);
        this.colorFlushTimer = -1;
      }
      this.videoColor = next;
      this.trackCommandPort.setVideoColor(next);
      return;
    }
    this.pendingColorUpdate = next;
    if (this.colorFlushTimer === -1) {
      this.colorFlushTimer = setTimeout((): void => {
        this.colorFlushTimer = -1;
        const queued: MpvVideoColor | undefined = this.pendingColorUpdate;
        this.pendingColorUpdate = undefined;
        if (queued !== undefined && this.pageActive) {
          this.lastColorUpdateMs = Date.now();
          this.videoColor = queued;
          this.trackCommandPort.setVideoColor(queued);
        }
      }, 16);
    }
  }

  private resetVideoColor(): void {
    if (this.colorFlushTimer !== -1) {
      clearTimeout(this.colorFlushTimer);
      this.colorFlushTimer = -1;
    }
    this.clearSdrToHdrRedrawTimer();
    this.pendingColorUpdate = undefined;
    this.lastColorUpdateMs = 0;
    this.videoColor = this.trackCommandPort.resetVideoColor();
    this.showTransientOsd('色彩已重置');
    this.refreshAutoHide(true);
  }

  private rotateVideo(): void {
    const next: VideoRotateDeg = this.videoRotate === 0 ? 90 : (this.videoRotate === 90 ? 180 : (this.videoRotate === 180 ? 270 : 0));
    this.videoRotate = next;
    this.trackCommandPort.setVideoRotate(next);
    this.showTransientOsd(`旋转 ${next}°`);
    this.refreshAutoHide(true);
  }

  private selectVideoMirror(mode: VideoMirrorMode): void {
    this.videoMirror = mode;
    this.refreshAutoHide(true);
  }

  private mirrorScaleX(): number {
    return this.videoMirror === 'horizontal' ? -1 : 1;
  }

  private mirrorScaleY(): number {
    return this.videoMirror === 'vertical' ? -1 : 1;
  }

  private syncMpvViewportTransform(): void {
    if (this.currentEngineId() !== 'mpv') return;
    if (this.pipLayout) {
      this.trackCommandPort.setTemporaryViewportReset(true);
      return;
    }
    this.trackCommandPort.setVideoAspectMode(this.aspectMode);
  }

  private seekSubtitleLine(delta: -1 | 1): void {
    if (!this.trackCommandPort.seekSubtitleLine(delta)) {
      this.showTransientOsd('字幕按句跳转不可用');
    }
  }

  private toggleScreenshotIncludeSubtitles(enabled: boolean): void {
    this.screenshotIncludeSubtitles = enabled;
    const nextPrefs: AppPreferences = withPreferences(this.prefs, { screenshotIncludeSubtitles: enabled });
    this.prefs = nextPrefs;
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext !== undefined) void new PreferencesStore(hostContext as common.UIAbilityContext).save(nextPrefs);
    this.refreshAutoHide(true);
  }

  private selectDecodeMode(mode: DecodeMode): void {
    this.menuState = CLOSED_MENU;
    this.decodeMode = mode;
    const applied: boolean = this.trackCommandPort.setDecodeMode(mode);
    const nextPrefs: AppPreferences = withPreferences(this.prefs, { decodeMode: mode });
    this.prefs = nextPrefs;
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext !== undefined) {
      void new PreferencesStore(hostContext as common.UIAbilityContext).save(nextPrefs);
    }
    const label: string = mode === 'sw' ? '软件解码' : mode === 'hw' ? '强制硬解' : '自动硬解';
    const mpvActive: boolean = this.currentEngineId() === 'mpv' && this.controller.getState().phase !== 'idle';
    this.showTransientOsd(mpvActive && !applied ? '切换解码方式失败' : `已切换为${label}`);
    this.refreshAutoHide(true);
  }

  private selectSecondarySubtitle(trackId: string | null): void {
    if (!this.mpvSubtitleCommandsEnabled()) return;
    if (this.trackCommandPort.setSecondarySubtitleTrack(trackId)) {
      this.secondarySubtitleTrackId = trackId;
      this.showTransientOsd(trackId === null ? '副字幕已关闭' : '副字幕已开启');
      this.refreshAutoHide(true);
    }
  }

  private adjustSubtitleFontSize(fontSize: number): void {
    if (!this.mpvSubtitleCommandsEnabled()) return;
    this.subtitleFontSize = fontSize;
    this.trackCommandPort.setSubtitleFontSize(fontSize);
    const nextPrefs: AppPreferences = withPreferences(this.prefs, { subtitleFontSize: fontSize });
    this.prefs = nextPrefs;
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext !== undefined) {
      void new PreferencesStore(hostContext as common.UIAbilityContext).save(nextPrefs);
    }
    this.refreshAutoHide(true);
  }

  private sidecarPriority(): Array<SubtitleLanguagePreference> | undefined {
    const folder = this.prefs.folderTracks?.find((entry: FolderTrackEntry): boolean => entry.key === this.routeFolderKey);
    if (this.currentVideoPrefs?.subtitleTrackId === null || folder?.subtitle === null || this.subtitlePickerInFlight) return undefined;
    return this.prefs.subtitleLanguagePriority;
  }

  private async loadAutoSiblingSubtitles(state: PlayerState): Promise<void> {
    this.autoSubtitleGeneration = state.generation;
    this.secondarySubtitleTrackId = null;
    if (this.prefs.autoLoadSubtitles === false) return;
    const media: MediaItem | undefined = state.media;
    if (media === undefined || this.isAnyNetworkLeaseUri(media.uri)) return;
    const playback: BtStreamPlayback | undefined = btPlayerPlayback(media.uri);
    if (playback !== undefined) {
      this.trackCommandPort.loadAutoSubtitles(playback.subtitleFiles.map((path: string): SiblingAudioFile => {
        const uri: string = fileUri.getUriFromPath(path);
        return { name: fileNameOfUri(uri), location: uri };
      }), this.sidecarPriority());
      return;
    }
    const uris: Array<string> = await findSiblingSubtitleUris(media.uri, this.prefs.subtitleLanguagePriority);
    if (!this.pageActive || this.controller.getState().generation !== state.generation || uris.length === 0) return;
    this.trackCommandPort.loadAutoSubtitles(uris.map((uri: string): SiblingAudioFile => ({ name: fileNameOfUri(uri), location: uri })), this.sidecarPriority());
  }

  private async loadNetworkSubtitles(state: PlayerState): Promise<void> {
    if (state.media === undefined || this.routeMedia === undefined) return;
    this.trackCommandPort.loadAutoSubtitles([]);
    const uri: string = this.routeMedia.uri;
    const isMediaServer: boolean = MediaServerPlaybackLeaseRegistry.isLeaseUri(uri);
    if (isMediaServer) {
      MediaServerPlaybackLeaseRegistry.clearCachedSubtitles(uri);
    } else {
      WebDavPlaybackLeaseRegistry.clearCachedSubtitles(uri);
    }
    if (this.prefs.autoLoadSubtitles === false) return;
    const host: common.Context | undefined = this.getUIContext().getHostContext();
    if (host === undefined) return;
    const cacheDir: string = (host as common.UIAbilityContext).cacheDir;
    const files: ReadonlyArray<SiblingAudioFile> = isMediaServer
      ? await MediaServerPlaybackLeaseRegistry.cacheSubtitles(uri, cacheDir).catch((): ReadonlyArray<SiblingAudioFile> => [])
      : await WebDavPlaybackLeaseRegistry.cacheSubtitles(uri, cacheDir).catch((): ReadonlyArray<SiblingAudioFile> => []);
    if (!this.pageActive || this.controller.getState().generation !== state.generation) {
      return;
    }
    this.trackCommandPort.loadAutoSubtitles(files, this.sidecarPriority());
  }

  private async applyAnime4kPreset(preset: Anime4kPreset): Promise<void> {
    if (preset === 'off') {
      this.trackCommandPort.setGlslShaders([]);
      return;
    }
    const files: Anime4kShaderFiles | undefined = this.shaderFiles;
    if (files === undefined) return;
    try {
      const shaderPaths: Array<string> = await files.resolveShaderPaths(preset);
      if (!this.pageActive || this.anime4kPreset !== preset) return;
      this.trackCommandPort.setGlslShaders(shaderPaths);
      if (this.showStatsOverlay && this.pageShown) this.renderStats = this.trackCommandPort.readRenderStats();
    } catch (_) {
      // Ignore extraction failure; playback continues unaffected.
    }
  }

  private selectAnime4k(preset: Anime4kPreset): void {
    this.anime4kPreset = preset;
    void this.applyAnime4kPreset(preset);
    const sessionOnly: boolean = this.prefs.enhanceSessionOnly ?? true;
    if (!sessionOnly) {
      const nextPrefs: AppPreferences = withPreferences(this.prefs, { anime4kPreset: preset });
      this.prefs = nextPrefs;
      const hostContext = this.getUIContext().getHostContext();
      if (hostContext !== undefined) void new PreferencesStore(hostContext as common.UIAbilityContext).save(nextPrefs);
    }
    this.showTransientOsd(sessionOnly ? `Anime4K：${anime4kLabel(preset)}（仅本次播放）` : `Anime4K：${anime4kLabel(preset)}`);
    this.refreshAutoHide(true);
  }

  private readSystemBrightnessPercent(): number | undefined {
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) return undefined;
    try {
      const raw: string = settings.getValueSync(hostContext as common.UIAbilityContext,
        settings.display.SCREEN_BRIGHTNESS_STATUS, '');
      const value: number = Number(raw);
      if (Number.isFinite(value) && value >= 0) {
        return Math.max(0, Math.min(100, Math.round((Math.min(255, value) / 255) * 100)));
      }
    } catch (_) {
      // Fall back to window brightness when settingsdata is unavailable.
    }
    return undefined;
  }

  private readSystemVolumePercent(): number | undefined {
    try {
      const volumeManager: audio.AudioVolumeManager = audio.getAudioManager().getVolumeManager();
      const usage: audio.StreamUsage = audio.StreamUsage.STREAM_USAGE_MUSIC;
      const min: number = volumeManager.getMinVolumeByStream(usage);
      const max: number = volumeManager.getMaxVolumeByStream(usage);
      const current: number = volumeManager.getVolumeByStream(usage);
      if (max > min) {
        this.systemVolumeMin = min;
        this.systemVolumeMax = max;
        const pct: number = Math.max(0, Math.min(100, Math.round(((current - min) / (max - min)) * 100)));
        this.liveSystemVolumePercent = pct;
        return pct;
      }
    } catch (_) {
      // Fall back to presenter volume when audio manager is unavailable.
    }
    return undefined;
  }

  private initSystemVolumeTracking(): void {
    try {
      const volumeManager: audio.AudioVolumeManager = audio.getAudioManager().getVolumeManager();
      const usage: audio.StreamUsage = audio.StreamUsage.STREAM_USAGE_MUSIC;
      const min: number = volumeManager.getMinVolumeByStream(usage);
      const max: number = volumeManager.getMaxVolumeByStream(usage);
      if (max > min) {
        this.systemVolumeMin = min;
        this.systemVolumeMax = max;
      }
      this.streamVolumeListener = (event: audio.StreamVolumeEvent): void => {
        if (!this.pageActive || this.systemVolumeMax <= this.systemVolumeMin) return;
        const pct: number = Math.max(0, Math.min(100,
          Math.round(((event.volume - this.systemVolumeMin) / (this.systemVolumeMax - this.systemVolumeMin)) * 100)));
        this.liveSystemVolumePercent = pct;
      };
      volumeManager.on('streamVolumeChange', usage, this.streamVolumeListener);
    } catch (_) {
      // Stream volume tracking is best-effort.
    }
  }

  private stopSystemVolumeTracking(): void {
    if (this.streamVolumeListener === undefined) return;
    try {
      const volumeManager: audio.AudioVolumeManager = audio.getAudioManager().getVolumeManager();
      volumeManager.off('streamVolumeChange', this.streamVolumeListener);
    } catch (_) {
      // Ignore cleanup errors.
    }
    this.streamVolumeListener = undefined;
  }

  private setVolumeFromUi(percent: number): void {
    const boundedSys: number = Math.max(0, Math.min(100, Math.round(percent)));
    this.liveSystemVolumePercent = boundedSys;
    if (this.systemVolumeMax > this.systemVolumeMin) {
      const level: number = Math.round(
        this.systemVolumeMin + (boundedSys / 100) * (this.systemVolumeMax - this.systemVolumeMin)
      );
      this.systemVolumeLevel = Math.max(this.systemVolumeMin, Math.min(this.systemVolumeMax, level));
    }
    if (this.presentation.engineId === 'mpv') {
      this.mpvAudio = this.trackCommandPort.setVolumeGain(percent);
    }
    void this.presenter.setVolume(percent);
  }

  private selectInterpolation(mode: InterpolationMode): void {
    this.interpolationMode = mode;
    this.trackCommandPort.setInterpolation(mode);
    const sessionOnly: boolean = this.prefs.enhanceSessionOnly ?? true;
    if (!sessionOnly) {
      const nextPrefs: AppPreferences = withPreferences(this.prefs, { interpolationMode: mode });
      this.prefs = nextPrefs;
      const hostContext = this.getUIContext().getHostContext();
      if (hostContext !== undefined) void new PreferencesStore(hostContext as common.UIAbilityContext).save(nextPrefs);
    }
    this.showTransientOsd(sessionOnly ? `补帧：${mode === 'on' ? '开' : '关'}（仅本次播放）` : `补帧：${mode === 'on' ? '开' : '关'}`);
    this.refreshAutoHide(true);
  }

  private toggleStatsOverlay(enabled: boolean): void {
    this.showStatsOverlay = enabled;
    this.syncStatsPolling();
    const nextPrefs: AppPreferences = withPreferences(this.prefs, { showStatsOverlay: enabled });
    this.prefs = nextPrefs;
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext !== undefined) void new PreferencesStore(hostContext as common.UIAbilityContext).save(nextPrefs);
    this.refreshAutoHide(true);
  }

  private syncOnlineBufferPolling(): void {
    const state: PlayerState = this.controller.getState();
    const activePhase: boolean = state.phase === 'opening' || state.phase === 'playing' || state.phase === 'paused' || state.phase === 'buffering';
    if (!this.isNetworkMedia() || !this.pageActive || !this.pageShown || !activePhase) {
      this.stopOnlineBufferPolling();
      return;
    }
    const phaseChanged: boolean = state.phase !== this.lastBufferPollingPhase;
    this.lastBufferPollingPhase = state.phase;
    if (this.onlineBufferTimerId !== undefined) {
      if (phaseChanged) {
        this.refreshOnlineBufferProgress();
      }
      return;
    }
    this.refreshOnlineBufferProgress();
    this.onlineBufferTimerId = setInterval((): void => {
      const current: PlayerState = this.controller.getState();
      const stillActive: boolean = current.phase === 'opening' || current.phase === 'playing' || current.phase === 'paused' || current.phase === 'buffering';
      if (!this.isNetworkMedia() || !this.pageActive || !this.pageShown || !stillActive) {
        this.stopOnlineBufferPolling();
        return;
      }
      this.refreshOnlineBufferProgress();
    }, 1000);
  }

  private refreshOnlineBufferProgress(): void {
    const state: PlayerState = this.controller.getState();
    const pos: number = state.positionMs;
    const dur: number = state.durationMs ?? 0;
    const engineId: PlayerEngineId | undefined = state.engineId ?? this.currentEngineId();
    const engineBufferedMs: number = engineId === 'mpv'
      ? readActiveMpvBufferedMs(pos, dur)
      : (engineId === 'avplayer' ? readActiveAvBufferedMs(pos, dur) : 0);
    const loadingNow: boolean = state.phase === 'opening' || state.phase === 'buffering' || this.seekLoading;
    let nextBuffered: number = engineBufferedMs;
    if (this.btStream) {
      if (this.btBufferPollInFlight) return;
      this.btBufferPollInFlight = true;
      void this.refreshBtBufferProgress(pos, dur).finally((): void => {
        this.btBufferPollInFlight = false;
      });
      return;
    } else if (this.isNetworkMedia()) {
      if (loadingNow) {
        const speedBytes: number = engineId === 'mpv' ? readActiveMpvCacheSpeed() : 0;
        if (speedBytes > 0) {
          this.bufferSpeedText = formatSize(speedBytes) + '/s';
        } else if (nextBuffered > pos) {
          this.bufferSpeedText = `已缓冲 ${Math.max(1, Math.round((nextBuffered - pos) / 1000))}s`;
        } else {
          this.bufferSpeedText = '';
        }
      } else if (this.bufferSpeedText.length > 0) {
        this.bufferSpeedText = '';
      }
    } else if (this.bufferSpeedText.length > 0) {
      this.bufferSpeedText = '';
    }
    this.applyBufferedMs(pos, dur, nextBuffered);
  }

  private applyBufferedMs(pos: number, dur: number, nextBuffered: number): void {
    if (dur > 0 && nextBuffered > pos) {
      const clamped: number = Math.min(dur, nextBuffered);
      if (Math.abs(clamped - this.bufferedMs) >= 400 || clamped < this.bufferedMs) {
        this.bufferedMs = clamped;
        this.playbackClock.bufferedMs = clamped;
      }
    } else if (this.bufferedMs !== 0) {
      this.bufferedMs = 0;
      this.playbackClock.bufferedMs = 0;
    }
  }

  private async refreshBtBufferProgress(initialPos: number, initialDur: number): Promise<void> {
    const btProgress: BtBufferProgressSnapshot | undefined =
      await BtStreamSession.activeBufferProgressAsync(initialPos, initialDur).catch((): undefined => undefined);
    if (this.teardownCompleted || !this.pageActive || !this.pageShown || !this.btStream) return;
    const state: PlayerState = this.controller.getState();
    const pos: number = state.positionMs;
    const dur: number = state.durationMs ?? 0;
    const engineId: PlayerEngineId | undefined = state.engineId ?? this.currentEngineId();
    const engineBufferedMs: number = engineId === 'mpv'
      ? readActiveMpvBufferedMs(pos, dur)
      : (engineId === 'avplayer' ? readActiveAvBufferedMs(pos, dur) : 0);
    const loadingNow: boolean = state.phase === 'opening' || state.phase === 'buffering' || this.seekLoading;
    const btBufferedMs: number = btProgress?.bufferedMs ?? 0;
    const nextBuffered: number = Math.max(engineBufferedMs, btBufferedMs);
    if (!this.btReconnecting) {
      if (loadingNow && btProgress !== undefined) {
        this.bufferSpeedText = formatSize(btProgress.downloadRate) + '/s · ' + btProgress.numPeers + ' 节点';
      } else if ((state.phase === 'playing' || state.phase === 'paused') && btProgress !== undefined) {
        if (dur > 0 && nextBuffered >= dur) {
          this.bufferSpeedText = '已全部缓存';
        } else if (btProgress.downloadRate > 0 || btProgress.numPeers > 0) {
          this.bufferSpeedText = '缓存 ' + formatSize(btProgress.downloadRate) + '/s · ' + btProgress.numPeers + ' 节点';
        } else {
          this.bufferSpeedText = '';
        }
      } else if (this.bufferSpeedText.length > 0) {
        this.bufferSpeedText = '';
      }
    }
    const btPlayback: BtStreamPlayback | undefined = this.routeMedia !== undefined
      ? btPlayerPlayback(this.routeMedia.uri)
      : undefined;
    const inLoadingOrBuffer: boolean = this.openingBoot || this.seekLoading || state.phase === 'buffering';
    const nowMs: number = Date.now();
    if (btPlayback !== undefined && !this.btReconnecting && !this.hasPlaybackError() && btProgress !== undefined) {
      const posAdvanced: boolean = this.btLastObservedPosMs >= 0 && pos > this.btLastObservedPosMs + 250;
      if (!inLoadingOrBuffer) {
        if (posAdvanced || btProgress.downloadRate >= 32 * 1024) {
          this.resetBtStallState(true);
        } else {
          this.btStallSinceMs = 0;
        }
        this.btLastObservedPosMs = pos;
      } else {
        const stalledNow: boolean = (btProgress.numPeers === 0 || btProgress.downloadRate < 8 * 1024) && !posAdvanced;
        if (!stalledNow) {
          this.btStallSinceMs = 0;
          if (posAdvanced) {
            this.btAutoReconnectCount = 0;
          }
        } else {
          if (this.btStallSinceMs === 0) {
            this.btStallSinceMs = nowMs;
          }
          const stalledMs: number = nowMs - this.btStallSinceMs;
          if (stalledMs >= 6000 && nowMs - this.btLastRefreshPeersMs >= 8000 &&
            btPlayback.refreshPeers !== undefined) {
            this.btLastRefreshPeersMs = nowMs;
            btPlayback.refreshPeers();
          }
          if (stalledMs >= 18000 &&
            (btProgress.numPeers === 0 || btProgress.downloadRate < 1024) &&
            this.btAutoReconnectCount < 2 &&
            nowMs - this.btLastAutoReconnectMs >= 25000 &&
            btPlayback.reconnect !== undefined) {
            this.btAutoReconnectCount += 1;
            this.btLastAutoReconnectMs = nowMs;
            this.btStallSinceMs = 0;
            const targetPos: number | undefined = pos > 0 ? pos : this.routeResumePositionMs;
            void this.autoReconnectBtPlayback(btPlayback, targetPos, dur > 0 ? dur : undefined);
          }
        }
        this.btLastObservedPosMs = pos;
      }
    } else if (!inLoadingOrBuffer) {
      this.btStallSinceMs = 0;
      this.btLastObservedPosMs = pos;
    }
    this.applyBufferedMs(pos, dur, nextBuffered);
  }

  private stopOnlineBufferPolling(): void {
    this.lastBufferPollingPhase = '';
    if (this.onlineBufferTimerId !== undefined) {
      clearInterval(this.onlineBufferTimerId);
      this.onlineBufferTimerId = undefined;
    }
    if (this.bufferedMs !== 0) {
      this.bufferedMs = 0;
      this.playbackClock.bufferedMs = 0;
    }
    if (this.bufferSpeedText.length > 0) {
      this.bufferSpeedText = '';
    }
  }

  private syncStatsPolling(): void {
    this.stopStatsPolling();
    if (!this.showStatsOverlay || !this.pageActive || !this.pageShown) return;
    const phase = this.presentation.phase;
    if (phase !== 'playing' && phase !== 'paused' && phase !== 'buffering') {
      this.renderStats = undefined;
      return;
    }
    if (this.presentation.engineId !== 'mpv') {
      this.renderStats = undefined;
      void this.refreshSystemPerf();
      return;
    }
    this.renderStats = this.trackCommandPort.readRenderStats();
    void this.refreshSystemPerf();
    if (phase === 'paused') return;
    this.statsTimerId = setInterval((): void => {
      if (!this.pageActive || !this.showStatsOverlay) {
        this.stopStatsPolling();
        return;
      }
      this.renderStats = this.trackCommandPort.readRenderStats();
      void this.refreshSystemPerf();
    }, 1000);
  }

  private async refreshSystemPerf(): Promise<void> {
    if (this.perfSampling) return;
    this.perfSampling = true;
    try {
      const perf: SystemPerfStats = await sampleSystemPerf();
      if (this.showStatsOverlay && this.pageActive && this.pageShown) {
        this.systemPerf = perf;
      }
    } catch (_) {
      // Ignore sampling errors when system perf APIs are unavailable.
    } finally {
      this.perfSampling = false;
    }
  }

  private stopStatsPolling(): void {
    if (this.statsTimerId !== undefined) {
      clearInterval(this.statsTimerId);
      this.statsTimerId = undefined;
    }
    this.systemPerf = undefined;
  }

  private seekPreviewText(targetMs: number, offsetMs: number, skipChapterTitle: boolean = false): string {
    const chapter: number = skipChapterTitle ? -1 : activeChapterIndex(this.chapters, targetMs);
    const title: string = chapter >= 0
      ? (this.chapters.find((item: PlayerChapter): boolean => item.index === chapter)?.title ?? '')
      : '';
    const time: string = formatPlaybackTime(targetMs) + ' / ' + formatPlaybackTime(this.presentation.durationMs);
    return time + '  ' + (offsetMs < 0 ? '−' : '+') + formatPlaybackTime(Math.abs(offsetMs)) + (title ? '\n' + title : '');
  }

  private handleTimelineSliderChange(value: number, mode: SliderChangeMode, trackWidthVp: number = 0): void {
    this.lastSeekBarInteractAt = Date.now();
    const duration: number = this.presentation.durationMs;
    const current: number = this.presentation.positionMs;
    const effectiveTrackWidthVp: number = Math.max(0, trackWidthVp - 16);
    const snapped: ChapterSnapResult = snapSeekToChapter(
      clampSeekPosition(value, duration),
      duration,
      this.chapters,
      effectiveTrackWidthVp,
      12,
      this.snappedChapterIndex,
      24
    );
    if (mode === SliderChangeMode.Begin) {
      this.ended = false;
      if (!this.sliderDragging) {
        const wasPlaying: boolean = this.controller.getState().phase === 'playing';
        this.resumeAfterSliderDrag = wasPlaying;
        if (wasPlaying) {
          void this.controller.pause().catch((): void => {});
        }
        this.sliderDragging = true;
      }
      this.lastLiveSeekAt = 0;
      this.lastLiveSeekMs = -1;
      const prevSnapped: number = this.snappedChapterIndex;
      const nextSnapped: number = snapped.snappedChapter !== undefined ? snapped.snappedChapter.index : -1;
      this.snappedChapterIndex = nextSnapped;
      if (nextSnapped >= 0 && nextSnapped !== prevSnapped) {
        void this.gestureFeedback();
      }
      this.seekCoordinator.begin(current);
      this.presenter.beginSeekPreview();
      this.presenter.updateSeekPreview(snapped.timeMs);
      if (snapped.snappedChapter !== undefined) {
        this.osdText = `${this.seekPreviewText(snapped.timeMs, snapped.timeMs - current, true)} · ${snapped.snappedChapter.title}`;
      }
      this.refreshAutoHide(true);
    } else if (mode === SliderChangeMode.Moving) {
      const prevSnapped: number = this.snappedChapterIndex;
      const nextSnapped: number = snapped.snappedChapter !== undefined ? snapped.snappedChapter.index : -1;
      this.snappedChapterIndex = nextSnapped;
      if (nextSnapped >= 0 && nextSnapped !== prevSnapped) {
        void this.gestureFeedback();
      }
      const target: number = this.seekCoordinator.preview(snapped.timeMs, duration, current);
      this.presenter.updateSeekPreview(target);
      if (!this.isNetworkMedia() && this.presentation.engineId === 'mpv' && !this.liveSeekInFlight && duration > 0) {
        const now: number = Date.now();
        if (now - this.lastLiveSeekAt >= 120 && (this.lastLiveSeekMs < 0 || Math.abs(target - this.lastLiveSeekMs) >= 200)) {
          this.lastLiveSeekAt = now;
          this.lastLiveSeekMs = target;
          this.liveSeekInFlight = true;
          void this.controller.seek(target).catch((): void => {}).finally((): void => {
            this.liveSeekInFlight = false;
          });
        }
      }
      this.osdText = snapped.snappedChapter !== undefined
        ? `${this.seekPreviewText(target, target - current, true)} · ${snapped.snappedChapter.title}`
        : this.seekPreviewText(target, target - current);
    } else {
      const shouldResume: boolean = this.resumeAfterSliderDrag;
      this.resumeAfterSliderDrag = false;
      this.sliderDragging = false;
      this.snappedChapterIndex = -1;
      this.lastLiveSeekAt = 0;
      this.lastLiveSeekMs = -1;
      this.osdText = '';
      const target: number | undefined = this.seekCoordinator.complete(snapped.timeMs, duration, current);
      if (target !== undefined) {
        this.notifyMediaServerSeek(target);
        this.beginSeekLoading(target);
        void this.presenter.commitSeek(target).then((): void => {
          if (shouldResume && !this.teardownCompleted && !this.ended) {
            void this.controller.play().then((): void => { this.refreshAutoHide(true); }).catch((): void => {});
          }
        }).catch((): void => {
          if (shouldResume && !this.teardownCompleted && !this.ended) {
            void this.controller.play().then((): void => { this.refreshAutoHide(true); }).catch((): void => {});
          }
        }).finally((): void => {
          if (this.pendingSeekTargetMs !== target) return;
          this.seekCommitFinished = true;
          if (!this.isNetworkMedia() && !this.seekLoading) {
            this.clearSeekLoading();
          }
        });
        if (mode === SliderChangeMode.Click && snapped.snappedChapter !== undefined) {
          this.showTransientOsd(snapped.snappedChapter.title);
        }
      } else {
        this.presenter.cancelSeekPreview();
        if (shouldResume && !this.teardownCompleted && !this.ended) {
          void this.controller.play().then((): void => { this.refreshAutoHide(true); }).catch((): void => {});
        }
      }
      this.refreshAutoHide(true);
    }
  }

  private handleTimelineSliderCancel(): void {
    this.lastSeekBarInteractAt = Date.now();
    const shouldResume: boolean = this.resumeAfterSliderDrag;
    this.cancelActiveSeek();
    if (shouldResume && !this.teardownCompleted && !this.ended) {
      void this.controller.play().catch((): void => {});
    }
    this.refreshAutoHide(true);
  }

  private maybeAutoLandscape(width: number, height: number): void {
    if (deviceInfo.deviceType !== 'phone') return;
    if (this.userChangedOrientation || this.autoOrientedForMedia) return;
    if (this.presentation.orientation !== 'automatic') return;
    if (width <= 0 || height <= 0) return;
    this.autoOrientedForMedia = true;
    if (width > height) {
      void this.presenter.setOrientation('landscape');
    }
  }

  private cycleOrientation(): void {
    this.userChangedOrientation = true;
    const current: number = ORIENTATION_OPTIONS.indexOf(this.presentation.orientation);
    const next: PlayerDisplayOrientation = ORIENTATION_OPTIONS[(current + 1) % ORIENTATION_OPTIONS.length];
    void this.presenter.setOrientation(next);
    const label: string = next === 'landscape' ? '横屏' : (next === 'portrait' ? '竖屏' : '自动');
    this.showTransientOsd(`画面方向：${label}`);
    this.refreshAutoHide(true);
  }

  private setAspectMode(mode: VideoAspectMode): void {
    this.aspectMode = mode;
    this.recomputeVideoScale(this.controller.getState());
    if (this.currentEngineId() === 'mpv' && !this.pipLayout) {
      this.trackCommandPort.setVideoAspectMode(mode);
    }
    this.showTransientOsd(`画面比例：${aspectLabel(mode)}`);
    this.refreshAutoHide(true);
  }

  private cycleAspectMode(): void {
    const idx: number = ASPECT_OPTIONS.indexOf(this.aspectMode);
    this.setAspectMode(ASPECT_OPTIONS[(idx + 1) % ASPECT_OPTIONS.length]);
  }

  private recomputeVideoScale(state: PlayerState): void {
    const size = fittedSurface(state.mediaPlaybackInfo.videoWidthPx, state.mediaPlaybackInfo.videoHeightPx,
      this.canvasWidthVp, this.canvasHeightVp);
    this.surfaceWidth = size.width;
    this.surfaceHeight = size.height;
    this.videoScale = videoScaleForMode(this.aspectMode,
      state.mediaPlaybackInfo.videoWidthPx, state.mediaPlaybackInfo.videoHeightPx,
      this.canvasWidthVp, this.canvasHeightVp);
  }

  // Live pinch step: scale is already clamped, no snapping until release.
  private setZoom(scale: number, centerX: number, centerY: number): void {
    const now: number = Date.now();
    if (now - this.lastGestureTransformMs < 16 && Math.abs(scale - this.zoomScale) < 0.08) return;
    this.lastGestureTransformMs = now;
    const from: number = this.zoomScale;
    this.panX = clampFreePan(zoomAnchorPan(this.panX, centerX, this.canvasWidthVp / 2, from, scale), this.canvasWidthVp, scale);
    this.panY = clampFreePan(zoomAnchorPan(this.panY, centerY, this.canvasHeightVp / 2, from, scale), this.canvasHeightVp, scale);
    this.zoomScale = scale;
  }

  private settleZoom(target: number): void {
    this.lastGestureTransformMs = 0;
    const resetPan: boolean = target === 1 && Math.abs(this.freeRotateDeg) < 0.5;
    this.getUIContext().animateTo({ curve: Motion.springQuick }, (): void => {
      this.zoomScale = target;
      this.panX = resetPan ? 0 : clampFreePan(this.panX, this.canvasWidthVp, target);
      this.panY = resetPan ? 0 : clampFreePan(this.panY, this.canvasHeightVp, target);
    });
  }

  private panVideo(x: number, y: number): void {
    const now: number = Date.now();
    if (now - this.lastGestureTransformMs < 16 && Math.abs(x) < 6 && Math.abs(y) < 6) return;
    this.lastGestureTransformMs = now;
    this.panX = clampFreePan(this.panX + x, this.canvasWidthVp, this.zoomScale);
    this.panY = clampFreePan(this.panY + y, this.canvasHeightVp, this.zoomScale);
  }

  private normalizeFreeAngle(deg: number): number {
    let a: number = deg % 360;
    if (a > 180) a -= 360;
    if (a <= -180) a += 360;
    return a === 0 ? 0 : a;
  }

  private rotateFree(angleDeltaDeg: number): void {
    if (!Number.isFinite(angleDeltaDeg)) return;
    const now: number = Date.now();
    if (now - this.lastGestureTransformMs < 16 && Math.abs(angleDeltaDeg) < 2) return;
    this.lastGestureTransformMs = now;
    this.freeRotateDeg = this.normalizeFreeAngle(this.freeRotateDeg + angleDeltaDeg);
  }

  private settleFreeRotate(): void {
    const snaps: ReadonlyArray<number> = [0, 90, -90, 180];
    let target: number = this.freeRotateDeg;
    for (const snap of snaps) {
      const diff: number = Math.abs(this.normalizeFreeAngle(this.freeRotateDeg - snap));
      if (diff <= 5) {
        target = snap;
        break;
      }
    }
    if (target !== this.freeRotateDeg) {
      void this.gestureFeedback();
      this.getUIContext().animateTo({ curve: Motion.springQuick }, (): void => {
        this.freeRotateDeg = target;
      });
    }
  }

  private resetZoom(): void {
    this.getUIContext().animateTo({ curve: Motion.springQuick }, (): void => {
      this.zoomScale = 1;
      this.panX = 0;
      this.panY = 0;
      this.freeRotateDeg = 0;
    });
    if (this.currentEngineId() === 'mpv' && !this.pipLayout) {
      this.trackCommandPort.resetVideoZoomPan();
    }
  }

  private async saveScreenshot(): Promise<void> {
    if (this.subtitlePickerInFlight || this.teardownCompleted) return;
    const host: common.Context | undefined = this.getUIContext().getHostContext();
    if (host === undefined || this.presentation.engineId !== 'mpv') {
      this.showTransientOsd('截图仅支持 MPV 引擎');
      return;
    }
    const tempPath: string = `${(host as common.UIAbilityContext).cacheDir}/player-shot.png`;
    const wasPlaying: boolean = this.controller.getState().phase === 'playing';
    if (wasPlaying) void this.controller.pause().catch((): void => {});
    this.subtitlePickerInFlight = true;
    try {
      if (!this.trackCommandPort.captureScreenshot(tempPath, this.screenshotIncludeSubtitles)) throw new Error('SCREENSHOT_FAILED');
      const rawTitle: string = (this.routeMedia?.title ?? 'XPlayer').replace(/[\\/:*?"<>|]/g, '_').slice(0, 40);
      const timeTag: string = formatPlaybackTime(this.playbackClock.positionMs).replace(/:/g, '-');
      const options: picker.DocumentSaveOptions = new picker.DocumentSaveOptions();
      options.newFileNames = [`${rawTitle}_${timeTag}.png`];
      options.fileSuffixChoices = ['PNG Image|.png'];
      const pickerView: picker.DocumentViewPicker = new picker.DocumentViewPicker(host as common.UIAbilityContext);
      const uris: Array<string> = await pickerView.save(options);
      if (uris.length > 0) {
        let srcFile: fileIo.File | undefined = undefined;
        let dstFile: fileIo.File | undefined = undefined;
        try {
          srcFile = await fileIo.open(tempPath, fileIo.OpenMode.READ_ONLY);
          dstFile = await fileIo.open(uris[0], fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
          await fileIo.copyFile(srcFile.fd, dstFile.fd);
          this.showTransientOsd('截图已保存');
        } finally {
          if (dstFile !== undefined) {
            try { await fileIo.close(dstFile); } catch (_) {}
          }
          if (srcFile !== undefined) {
            try { await fileIo.close(srcFile); } catch (_) {}
          }
        }
      }
    } catch (_) {
      this.showTransientOsd('截图保存失败');
    } finally {
      this.subtitlePickerInFlight = false;
      try { await fileIo.unlink(tempPath); } catch (_) {}
      if (this.teardownPending) {
        this.teardownPending = false;
        this.stopSystemVolumeTracking();
    this.teardownPlayer();
      } else if (wasPlaying && this.pageActive && !this.teardownCompleted) {
        void this.controller.play().catch((): void => {});
      }
    }
  }

  pageTransition(): void {
    PageTransitionEnter({ duration: Motion.fadeNormal, curve: Curve.EaseOut }).opacity(0)
    PageTransitionExit({ duration: Motion.fadeFast, curve: Curve.EaseIn }).opacity(0)
  }

  @Builder
  private playerCanvas() {
    Stack() {
      if (this.avSurfaceMounted) {
        XComponent({ id: 'player-avplayer-surface', type: XComponentType.SURFACE, controller: this.avSurfaceController })
          .width(this.surfaceWidth || '100%').height(this.surfaceHeight || '100%')
          .scale({ x: this.pipLayout ? 1 : this.videoScale * this.zoomScale * this.mirrorScaleX(), y: this.pipLayout ? 1 : this.videoScale * this.zoomScale * this.mirrorScaleY() })
          .translate({ x: this.pipLayout ? 0 : this.panX, y: this.pipLayout ? 0 : this.panY })
          .rotate({ angle: this.pipLayout ? 0 : this.freeRotateDeg })
          .opacity(this.currentEngineId() === 'avplayer' ? 1 : 0)
      }
      if (this.currentEngineId() === 'mpv' && this.mpvSurfaceReady && this.mpvSurfaceController !== undefined) {
        ForEach([this.mpvSurfaceEpoch], (epoch: number) => {
          XComponent({ id: `player-mpv-surface-${epoch}`,
            type: XComponentType.SURFACE, controller: this.mpvSurfaceController })
            .width(this.pipLayout ? (this.surfaceWidth || '100%') : '100%')
            .height(this.pipLayout ? (this.surfaceHeight || '100%') : '100%')
            .scale({ x: this.pipLayout ? 1 : this.zoomScale * this.mirrorScaleX(), y: this.pipLayout ? 1 : this.zoomScale * this.mirrorScaleY() })
            .translate({ x: this.pipLayout ? 0 : this.panX, y: this.pipLayout ? 0 : this.panY })
            .rotate({ angle: this.pipLayout ? 0 : this.freeRotateDeg })
        }, (epoch: number): string => `mpv-surface-${epoch}`)
      }
    }
    .width('100%').height('100%').backgroundColor(PLAYER_CANVAS).clip(true)
    .onAreaChange((_oldVal: Area, newVal: Area): void => {
      const w: number = Number(newVal.width);
      const h: number = Number(newVal.height);
      if (!Number.isFinite(w) || !Number.isFinite(h)) return;
      if (w === this.canvasWidthVp && h === this.canvasHeightVp) return;
      setTimeout((): void => {
        if (this.teardownCompleted) return;
        if (w === this.canvasWidthVp && h === this.canvasHeightVp) return;
        this.canvasWidthVp = w;
        this.canvasHeightVp = h;
        this.recomputeVideoScale(this.controller.getState());
      }, 0);
    })
    .expandSafeArea([SafeAreaType.SYSTEM, SafeAreaType.CUTOUT],
      [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM, SafeAreaEdge.START, SafeAreaEdge.END])
  }

  build() {
    Stack() {
      this.playerCanvas()

      AVVolumePanel({
        volumeLevel: this.systemVolumeLevel,
        volumeParameter: { position: { x: -1, y: -1 } }
      })

      PlayerGestureLayer({
        locked: this.presentation.locked,
        gesturesEnabled: this.gesturesEnabled,
        durationMs: this.presentation.durationMs,
        positionMs: this.presentation.positionMs,
        brightnessPercent: this.presentation.brightnessPercent,
        volumePercent: boostedSliderValue(this.liveSystemVolumePercent ?? this.presentation.volumePercent,
          this.presentation.engineId === 'mpv' ? this.mpvAudio.gainPercent : 100),
        volumeMaxPercent: this.presentation.engineId === 'mpv' ? this.mpvAudio.boostPercent : 100,
        zoomScale: this.zoomScale,
        topInsetVp: this.playerTopInsetVp,
        bottomInsetVp: this.playerBottomInsetVp,
        leftInsetVp: this.playerLeftInsetVp,
        rightInsetVp: this.playerRightInsetVp,
        seekBarActive: this.sliderDragging,
        bottomGuardVp: this.presentation.controlsVisible ? Math.max(148, this.playerBottomInsetVp + 136) : 0,
        onZoom: (scale: number, cx: number, cy: number) => this.setZoom(scale, cx, cy),
        onZoomEnd: () => {
          const target: number = snapZoomScale(this.zoomScale);
          if (target !== this.zoomScale) void this.gestureFeedback();
          this.settleZoom(target);
        },
        onPan: (x: number, y: number) => this.panVideo(x, y),
        onRotate: (angleDeltaDeg: number) => this.rotateFree(angleDeltaDeg),
        onRotateEnd: () => this.settleFreeRotate(),
        onSingleTap: () => this.handleCanvasTap(),
        onDoubleTap: (zone: TapZone) => this.handleDoubleTap(zone),
        onLongPressStart: () => this.handleLongPressStart(),
        onLongPressEnd: () => this.handleLongPressEnd(),
        onSeekStart: () => {
          this.clearOsdTimer();
          this.seekStartPosMs = this.presentation.positionMs;
          this.wasPlayingBeforeSeek = this.controller.getState().phase === 'playing';
          if (this.wasPlayingBeforeSeek) void this.controller.pause().catch((): void => {});
          this.lastLiveSeekAtMs = 0;
          this.lastLiveSeekPosMs = this.presentation.positionMs;
          this.presenter.beginSeekPreview();
        },
        onSeekPreview: (targetMs: number, offsetMs: number) => {
          this.presenter.updateSeekPreview(targetMs);
          this.osdText = this.seekPreviewText(targetMs, offsetMs);
          const now: number = Date.now();
          if (!this.isNetworkMedia() && !this.liveSeekInFlight && now - this.lastLiveSeekAtMs >= LIVE_SEEK_THROTTLE_MS &&
            Math.abs(targetMs - this.lastLiveSeekPosMs) >= LIVE_SEEK_MIN_DELTA_MS) {
            this.lastLiveSeekAtMs = now;
            this.lastLiveSeekPosMs = targetMs;
            this.liveSeekInFlight = true;
            void this.controller.seek(targetMs).catch((): void => {}).finally((): void => {
              this.liveSeekInFlight = false;
            });
          }
        },
        onSeekCommit: (targetMs: number) => {
          this.lastLiveSeekPosMs = targetMs;
          this.ended = false;
          const resumePlay: boolean = this.wasPlayingBeforeSeek;
          this.wasPlayingBeforeSeek = false;
          this.notifyMediaServerSeek(targetMs);
          this.beginSeekLoading(targetMs);
          void this.presenter.commitSeek(targetMs).finally((): void => {
            if (this.pendingSeekTargetMs === targetMs) {
              this.seekCommitFinished = true;
              if (!this.isNetworkMedia() && !this.seekLoading) {
                this.clearSeekLoading();
              }
            }
            if (resumePlay && this.pageActive) void this.controller.play().catch((): void => {});
          });
          this.osdText = '';
        },
        onSeekCancel: () => {
          this.sliderDragging = false;
          this.resumeAfterSliderDrag = false;
          this.snappedChapterIndex = -1;
          this.presenter.cancelSeekPreview();
          if (!this.isNetworkMedia() && this.lastLiveSeekPosMs !== this.seekStartPosMs) {
            void this.controller.seek(this.seekStartPosMs).catch((): void => {});
          }
          this.osdText = '';
        },
        onBrightnessPreview: (pct: number) => {
          this.clearOsdTimer();
          void this.presenter.setBrightness(pct);
          this.osdMeterKind = 'brightness';
          this.osdMeterPercent = pct;
          this.osdMeterMax = 100;
          this.osdText = `亮度 ${pct}%`;
        },
        onVolumePreview: (pct: number) => {
          this.clearOsdTimer();
          this.setVolumeFromUi(pct);
          this.osdMeterKind = 'volume';
          this.osdMeterPercent = pct;
          this.osdMeterMax = this.presentation.engineId === 'mpv' ? this.mpvAudio.boostPercent : 100;
          this.osdText = `音量 ${pct}%`;
        },
        onGestureEnd: () => {
          if (this.wasPlayingBeforeSeek) {
            this.wasPlayingBeforeSeek = false;
            if (this.pageActive) void this.controller.play().catch((): void => {});
          }
          clearTimeout(this.gestureOsdTimer);
          this.gestureOsdTimer = setTimeout((): void => {
            if (!this.pageActive) return;
            this.osdMeterKind = '';
            this.osdText = '';
          }, 600);
        }
      })

      PlayerOverlay({
        snapshot: this.presentation,
        clock: this.playbackClock,
        openingBoot: this.openingBoot || this.btReconnecting || this.seekLoading || this.playlistBusy || this.engineSwitchPending || this.retryInFlight || this.activeSniffRequest !== undefined,
        bufferSpeedText: this.bufferSpeedText,
        infoLine: this.infoLine,
        colorTag: this.colorTag,
        audioBadge: this.audioBadge,
        chapters: this.chapters,
        snappedChapterIndex: this.snappedChapterIndex,
        onSelectChapter: (index: number) => this.seekToChapter(index),
        introOutro: this.introOutro,
        notice: this.notice,
        noticeActionLabel: this.noticeActionLabel,
        onNoticeAction: () => {
          const fn = this.noticeAction;
          this.notice = '';
          this.noticeActionLabel = '';
          this.noticeAction = undefined;
          fn?.();
        },
        onIntroOutro: (kind: 'intro' | 'outro', clear: boolean) => {
          const key: string | undefined = this.routeFolderKey;
          void saveIntroOutro(this.getUIContext().getHostContext() as common.UIAbilityContext | undefined, key, kind, clear,
            this.controller.getState().positionMs, this.controller.getState().durationMs).then((next: AppPreferences | undefined): void => {
              if (next !== undefined && this.pageActive && key !== undefined) {
                this.prefs = next;
                this.introOutro = introOutroOf(next.introOutros, key);
              }
            }).catch((): void => { this.openingBoot = false; });
        },
        decodeText: this.decodeText,
        decodeMode: this.decodeMode,
        mpvGpuBackend: this.mpvGpuBackend,
        mediaServerQuality: this.mediaServerQuality,
        vodAlternatives: this.vodAlternatives,
        vodActiveCandidateId: this.vodActiveCandidateId,
        anime4kPreset: this.anime4kPreset,
        debandMode: this.debandMode,
        sdrToHdrMode: this.sdrToHdrMode,
        sourceIsHdr: this.sourceIsHdr,
        toneMappingMode: this.toneMappingMode,
        deinterlaceMode: this.deinterlaceMode,
        videoColor: this.videoColor,
        videoRotate: this.videoRotate,
        videoMirror: this.videoMirror,
        screenshotIncludeSubtitles: this.screenshotIncludeSubtitles,
        interpolationMode: this.interpolationMode,
        showStatsOverlay: this.showStatsOverlay,
        renderStats: this.renderStats,
        systemPerf: this.systemPerf,
        subtitleFontSize: this.subtitleFontSize,
        subtitlePos: this.subtitlePos,
        subtitleAssOverride: this.subtitleAssOverride,
        secondarySubtitleTrackId: this.secondarySubtitleTrackId,
        onlineSubQuery: this.onlineSubQuery,
        onlineSubLangFilter: this.onlineSubLangFilter,
        onlineSubItems: this.onlineSubItems,
        onlineSubLoading: this.onlineSubLoading,
        onlineSubError: this.onlineSubError,
        onlineSubLoadingId: this.onlineSubLoadingId,
        onlineSubAppliedIds: this.onlineSubAppliedIds,
        onlineSubSuggestions: this.onlineSubSuggestions,
        onlineSubUnusedCount: this.countUnusedOnlineSubtitles(),
        aspectMode: this.aspectMode,
        activeMenuRoot: this.menuState.root,
        menuSubPage: this.menuState.subPage,
        trackSnapshot: this.trackSnapshot,
        mpvCommandsEnabled: this.mpvSubtitleCommandsEnabled(),
        audioDelayMs: this.audioDelayMs,
        mpvAudio: this.mpvAudio,
        onSelectBoost: (p: number) => { this.selectVolumeBoost(p); },
        onToggleNight: (on: boolean) => { this.toggleNightMode(on); },
        onSelectAudioEffectPreset: (preset: AudioEffectPreset) => { this.selectAudioEffectPreset(preset); },
        onSelectAudioChannelMode: (mode: AudioChannelMode) => { this.selectAudioChannelMode(mode); },
        mpvToolsEnabled: this.presentation.engineId === 'mpv',
        abLoopA: this.abLoopA,
        abLoopB: this.abLoopB,
        repeatOne: this.repeatOne,
        canRepeatOne: !this.btStream,
        sleepMinutes: this.sleepMinutes,
        onToggleRepeatOne: (on: boolean) => {
          this.repeatOne = on;
          this.showTransientOsd(on ? '已开启单集循环' : '已关闭单集循环');
        },
        onSelectSleepMinutes: (mins: number) => { this.setSleepMinutes(mins); },
        zoomScale: this.zoomScale,
        freeRotateDeg: this.freeRotateDeg,
        liveSystemVolumePercent: this.liveSystemVolumePercent,
        canPrev: this.playlistTarget(-1) !== undefined,
        canNext: this.playlistTarget(1) !== undefined,
        playlist: this.routePlaylist,
        playlistIndex: this.routePlaylistIndex,
        topInsetVp: this.playerTopInsetVp,
        bottomInsetVp: this.playerBottomInsetVp,
        leftInsetVp: this.playerLeftInsetVp,
        rightInsetVp: this.playerRightInsetVp,
        viewportWidthVp: this.canvasWidthVp,
        viewportHeightVp: this.canvasHeightVp,
        osdText: this.osdText,
        osdMeterKind: this.osdMeterKind,
        osdMeterPercent: this.osdMeterPercent,
        osdMeterMax: this.osdMeterMax,
        speedBoost: this.speedBeforeLongPress !== undefined,
        playbackTapFeedback: this.playbackTapFeedback,
        phase: this.presentation.phase,
        correlationId: currentDiagnosticCorrelationId(),
        onBack: () => { if (!this.consumeInPageBack()) void this.leavePlayback(); },
        pipSupported: this.pipSupported,
        onStartPip: () => { void this.startPip(); },
        ended: this.ended,
        autoNext: this.autoNext,
        onCancelAutoNext: () => { this.autoNext = false; },
        onReplay: () => { this.ended = false;
          if (this.btStream) { void this.leavePlayback(); return; }
          void this.controller.seek(0).then((): Promise<void> => this.controller.play()).catch((): void => {}); this.refreshAutoHide(true);
        },
        onTogglePlay: () => { this.ended = false;
          if (this.btStream && btPlayerPlayback(this.routeMedia?.uri ?? '') === undefined) { void this.leavePlayback(); return; }
          void this.presenter.togglePlayback(); this.refreshAutoHide(true);
        },
        onPrev: () => { void this.movePlaylist(-1); },
        onNext: () => { void this.movePlaylist(1); },
        onSelectPlaylistIndex: (index: number) => { void this.selectPlaylistIndex(index); },
        onSliderChange: (v: number, m: SliderChangeMode, w?: number) => this.handleTimelineSliderChange(v, m, w ?? 0),
        onSliderCancel: () => this.handleTimelineSliderCancel(),
        onToggleMenu: (root: PlayerMenuRoot) => {
          this.menuState = toggleMenuRoot(this.menuState, root);
          this.showControls();
        },
        onSelectEngine: (id: 'avplayer' | 'mpv') => { void this.switchPlaybackEngine(id); },
        onSelectDecodeMode: (mode: DecodeMode) => { this.selectDecodeMode(mode); },
        onSelectMpvGpuBackend: (backend: MpvGpuBackend): void => { void this.selectMpvGpuBackend(backend); },
        onSelectMediaServerQuality: (quality: MediaServerQuality) => { void this.switchMediaServerQuality(quality); },
        onSelectVodCandidate: (candidateId: string) => { void this.switchVodCandidate(candidateId); },
        onSelectAnime4k: (preset: Anime4kPreset) => { this.selectAnime4k(preset); },
        onSelectDeband: (mode: DebandMode) => { this.selectDeband(mode); },
        onSelectSdrToHdr: (mode: SdrToHdrMode): void => { this.selectSdrToHdr(mode); },
        onSelectToneMapping: (mode: ToneMappingMode) => { this.selectToneMapping(mode); },
        onSelectDeinterlace: (mode: DeinterlaceMode) => { this.selectDeinterlace(mode); },
        onUpdateVideoColor: (color: MpvVideoColor) => { this.updateVideoColor(color); },
        onResetVideoColor: () => { this.resetVideoColor(); },
        onRotateVideo: () => { this.rotateVideo(); },
        onSelectVideoMirror: (mode: VideoMirrorMode) => { this.selectVideoMirror(mode); },
        onToggleScreenshotIncludeSubtitles: (enabled: boolean) => { this.toggleScreenshotIncludeSubtitles(enabled); },
        onSelectInterpolation: (mode: InterpolationMode) => { this.selectInterpolation(mode); },
        onToggleStatsOverlay: (enabled: boolean) => { this.toggleStatsOverlay(enabled); },
        onCloseMenu: () => {
          this.menuState = CLOSED_MENU;
          this.refreshAutoHide(true);
        },
        onOpenSubPage: (sub: PlayerMenuSubPage) => {
          this.getUIContext().animateTo({ curve: Motion.springPanel }, (): void => {
            this.menuState = openMenuSubPage(this.menuState, sub);
          });
          this.refreshAutoHide(true);
        },
        onStepBackMenu: () => {
          const step = stepBackMenu(this.menuState);
          this.getUIContext().animateTo({ curve: Motion.springPanel }, (): void => {
            this.menuState = step.next;
          });
          this.refreshAutoHide(true);
        },
        onCycleAspectMode: () => this.cycleAspectMode(),
        onToggleLock: () => {
          this.menuState = CLOSED_MENU;
          void this.gestureFeedback();
          this.presenter.setLocked(!this.presentation.locked);
          this.refreshAutoHide(true);
        },
        onSelectAudio: (id: string) => {
          if (this.trackSnapshot.audio.tracks.some((track: TrackDescriptor): boolean => track.id === id && track.source === 'embedded')) {
            void this.changeVideoPreference({ audioTrackId: id }, () => this.trackPresenter.selectAudioTrack(id));
          } else {
            void this.trackPresenter.selectAudioTrack(id);
          }
        },
        onSetAudioDelay: (ms: number) => {
          this.audioDelayMs = Math.max(-5000, Math.min(5000, Math.round(ms / 50) * 50));
          this.trackCommandPort.setAudioDelayMs(this.audioDelayMs);
          void this.persistAudioDelayPreference();
        },
        onSetAbA: () => {
          this.abLoopA = this.presentation.positionMs;
          this.abLoopB = -1;
          this.trackCommandPort.clearAbLoop();
          this.trackCommandPort.setAbLoopA(this.abLoopA);
          this.showTransientOsd('已设置 A 点');
        },
        onSetAbB: () => {
          if (this.abLoopA < 0) { this.showTransientOsd('请先设置 A 点'); return; }
          if (this.presentation.positionMs <= this.abLoopA + 200) {
            this.showTransientOsd('B 点需晚于 A 点');
            return;
          }
          const range = abLoopRange(this.abLoopA, this.presentation.positionMs);
          if (range === undefined) { this.showTransientOsd('请先设置 A 点'); return; }
          this.abLoopA = range.aMs;
          this.abLoopB = range.bMs;
          this.trackCommandPort.setAbLoopA(this.abLoopA);
          this.trackCommandPort.setAbLoopB(this.abLoopB);
          this.showTransientOsd('已设置 B 点');
        },
        onFrameStep: (forward: boolean) => {
          if (!this.trackCommandPort.frameStep(forward)) this.showTransientOsd('逐帧控制不可用');
        },
        onSeekSubtitleLine: (delta: -1 | 1) => { this.seekSubtitleLine(delta); },
        onCaptureScreenshot: () => { void this.saveScreenshot(); },
        onClearAb: () => {
          this.abLoopA = -1;
          this.abLoopB = -1;
          this.trackCommandPort.clearAbLoop();
          this.showTransientOsd('已清除 A-B 循环');
        },
        onResetZoom: () => this.resetZoom(),
        onSelectSubtitle: (id: string) => {
          if (this.trackSnapshot.subtitles.tracks.some((track: TrackDescriptor): boolean => track.id === id && track.source === 'embedded')) {
            void this.changeVideoPreference({ subtitleTrackId: id }, () => this.trackPresenter.selectSubtitleTrack(id));
          } else {
            void this.trackPresenter.selectSubtitleTrack(id);
          }
        },
        onDisableSubtitle: () => {
          void this.changeVideoPreference({ subtitleTrackId: null }, () => this.trackPresenter.selectSubtitleTrack(null));
        },
        onSelectSecondarySubtitle: (id: string | null) => this.selectSecondarySubtitle(id),
        onPickExternalSubtitle: () => this.requestExternalSubtitle(),
        onOpenOnlineSubSearch: () => this.openOnlineSubtitleSearch(),
        onUpdateOnlineSubQuery: (q: string) => { this.onlineSubQuery = q; },
        onSubmitOnlineSubSearch: () => { void this.runOnlineSubtitleSearch(this.onlineSubQuery); },
        onSelectOnlineSubLangFilter: (f: OnlineSubtitleLangFilter) => { this.onlineSubLangFilter = f; },
        onPickOnlineSub: (item: OnlineSubtitleItem) => { void this.applyOnlineSubtitle(item); },
        onPruneUnusedOnlineSubs: (): void => this.pruneUnusedOnlineSubtitles(),
        onClearOnlineSubs: (): void => this.clearOnlineSubtitles(),
        onRemoveExternalSubtitle: (trackId: string): void => this.removeExternalSubtitleTrack(trackId),
        onClearExternalSubtitles: (): void => this.clearAllExternalSubtitles(),
        onAdjustSubtitleDelay: (ms: number) => {
          void this.changeVideoPreference({ subtitleDelayMs: ms }, () => ms === 0
            ? this.trackPresenter.resetSubtitleDelay() : this.trackPresenter.adjustSubtitleDelay(ms - this.trackSnapshot.subtitleDelayMs));
        },
        onAdjustSubtitleScale: (pct: number) => {
          void this.changeVideoPreference({ subtitleScalePercent: pct },
            () => this.trackPresenter.adjustSubtitleScale(pct - this.trackSnapshot.subtitleScalePercent));
        },
        onAdjustSubtitleFontSize: (size: number) => this.adjustSubtitleFontSize(size),
        onAdjustSubtitlePos: (pos: number) => {
          this.subtitlePos = pos;
          this.trackCommandPort.setSubtitlePos(pos);
        },
        onToggleSubtitleAssOverride: (on: boolean) => {
          this.subtitleAssOverride = on;
          this.trackCommandPort.setSubtitleAssOverride(on ? 'force' : 'no');
          const nextPrefs: AppPreferences = withPreferences(this.prefs, { subtitleAssOverride: on });
          this.prefs = nextPrefs;
          const hostContext = this.getUIContext().getHostContext();
          if (hostContext !== undefined) {
            void new PreferencesStore(hostContext as common.UIAbilityContext).save(nextPrefs);
          }
          this.refreshAutoHide(true);
        },
        onSelectRate: (rate: number) => {
          void this.presenter.setPlaybackRate(rate);
          this.menuState = CLOSED_MENU;
          this.refreshAutoHide(true);
        },
        onSetBrightness: (pct: number) => { void this.presenter.setBrightness(pct); },
        onSetVolume: (pct: number) => { this.setVolumeFromUi(pct); },
        onSetOrientation: (o: PlayerDisplayOrientation) => {
          this.userChangedOrientation = true;
          void this.presenter.setOrientation(o);
          const label: string = o === 'landscape' ? '横屏' : (o === 'portrait' ? '竖屏' : '自动');
          this.showTransientOsd(`画面方向：${label}`);
        },
        onSetAspectMode: (m: VideoAspectMode) => this.setAspectMode(m)
      })

      if (this.pipActive) {
        Column({ space: 16 }) {
          Text('正在画中画播放')
            .fontSize(18)
            .fontWeight(FontWeight.Medium)
            .fontColor(Color.White)
          Button('返回全屏播放')
            .height(44)
            .padding({ left: 24, right: 24 })
            .backgroundColor('#2F7BF5')
            .fontColor(Color.White)
            .stateEffect(false)
            .attributeModifier(new TouchFeedback(this.getUIContext()))
            .onClick(() => { void this.pipController.stop(); })
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
        .backgroundColor('#EE0A0D14')
        .transition(TransitionEffect.OPACITY.animation({ duration: Motion.fadeFast, curve: Curve.EaseOut }))
      }

      if (!this.presentation.locked && this.hasPlaybackError()) {
        PlayerErrorCard({
          summary: this.playbackErrorSummary(),
          canRetry: !this.historyRouteError && this.routeMedia !== undefined,
          canRetryWithMpv: this.presentation.canRetryWithMpv,
          canRetryWithAvPlayer: !this.historyRouteError && this.routeMedia !== undefined && this.presentation.engineId === 'mpv',
          canTryTranscode: !this.historyRouteError && this.routeMedia !== undefined && this.mediaServerQuality === 'original',
          canFallbackOriginal: !this.historyRouteError && this.routeMedia !== undefined &&
            this.mediaServerQuality !== undefined && this.mediaServerQuality !== 'original',
          canSwitchVodRoute: !this.historyRouteError && this.routeMedia !== undefined && this.vodAlternatives.length >= 2,
          technicalDetail: `引擎：${this.presentation.engineId} · 关联码：${currentDiagnosticCorrelationId()}`,
          historyRouteError: this.historyRouteError,
          historyReselecting: this.historyReselecting,
          hasResume: this.routeHasResume,
          onRetry: () => { void this.retryCurrentPlayback(); },
          onRetryMpv: () => { void this.switchPlaybackEngine('mpv', true); },
          onRetryAvPlayer: () => { void this.switchPlaybackEngine('avplayer', false); },
          onTryTranscode: () => { void this.switchMediaServerQuality('720p'); },
          onFallbackOriginal: () => { void this.switchMediaServerQuality('original'); },
          onSwitchVodRoute: () => { this.switchNextVodCandidate(); },
          onReselectHistory: () => { void this.reselectHistoryMedia(); },
          onBack: () => { void this.leavePlayback(); }
        })
      }

      if (this.activeSniffRequest !== undefined) {
        Column() {
          Column() {
            GlassSurface({ darkGlass: true, fitWidth: true, radius: 22 }) {
              Row({ space: 12 }) {
                LoadingProgress().width(18).height(18).color(Color.White)
                Text('正在解析播放地址…').fontSize(14).fontColor(Color.White)
                Button('取消', { type: ButtonType.Capsule })
                  .height(28)
                  .padding({ left: 12, right: 12 })
                  .fontSize(13)
                  .fontColor(Color.White)
                  .backgroundColor('rgba(255,255,255,0.22)')
                  .onClick((): void => {
                    this.resetVodAutoRetry();
                    this.cancelActiveSniff();
                  })
              }
              .padding({ left: 16, right: 10, top: 8, bottom: 8 })
            }
          }
          .hitTestBehavior(HitTestMode.Block)
        }
        .width('100%')
        .alignItems(HorizontalAlign.Center)
        .position({ bottom: this.playerBottomInsetVp + (this.presentation.controlsVisible ? 148 : 48) })
        .hitTestBehavior(HitTestMode.None)
      }

      if (this.vodAutoRetrying && this.activeSniffRequest === undefined) {
        Column() {
          Column() {
            GlassSurface({ darkGlass: true, fitWidth: true, radius: 22 }) {
              Row({ space: 10 }) {
                LoadingProgress().width(18).height(18).color(Color.White)
                Text(this.vodAutoRetryText.length > 0 ? this.vodAutoRetryText : '正在切换备用线路…')
                  .fontSize(14)
                  .fontColor(Color.White)
              }
              .padding({ left: 16, right: 16, top: 8, bottom: 8 })
            }
          }
          .hitTestBehavior(HitTestMode.Block)
        }
        .width('100%')
        .alignItems(HorizontalAlign.Center)
        .position({ bottom: this.playerBottomInsetVp + (this.presentation.controlsVisible ? 148 : 48) })
        .hitTestBehavior(HitTestMode.None)
      }

      ArkWebVideoSniffer({
        request: this.activeSniffRequest,
        onResolved: (reqId: string, res: VodSniffResult): void => {
          this.handlePlayerSniffResolved(reqId, res);
        },
        onError: (reqId: string, code: string): void => {
          this.handlePlayerSniffError(reqId, code);
        }
      })
    }
    .width('100%').height('100%').backgroundColor(PLAYER_CANVAS)
    .focusable(true).defaultFocus(true)
    .onKeyEvent((event: KeyEvent): void => this.handleKeyEvent(event))
  }
}
