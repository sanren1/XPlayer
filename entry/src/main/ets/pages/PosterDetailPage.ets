import { TouchFeedback } from '../components/TouchFeedback';
import type { MaterialLevelOption } from '../data/PreferencesModel';
import { LengthMetrics } from '@kit.ArkUI';
import { RematchDialog } from '../components/home/RematchDialog';
import { LocalTargetSheet } from '../components/home/LocalTargetSheet';
import { MsEpisodeCardView } from '../components/home/MsEpisodeCardView';
import { initialWidthVp } from '../components/home/HomeEntries';
import { displayNameFromUri, LocalFolderRepository } from '../media/LocalFolderRepository';
import { NetworkCopyItem, NetworkCopyManager } from '../media/NetworkCopyManager';
import { NetworkCopyQueue } from '../media/NetworkCopyQueue';
import { SavedLocalFolder } from '../data/LocalFolderModel';
import { getServerProtocol } from '../data/ServerModel';
import { CopyTransferView, EMPTY_COPY_TRANSFER } from '../media/TransferCenterModel';
import { ServerBrowser } from '../media/ServerBrowser';
import { CopyTransferCapsule } from '../components/home/CopyTransferStatus';
import { toServerAbsolute } from '../data/HomePageModel';
import { PosterMatchStore } from '../data/PosterMatchStore';
import { ParsedTitle, PosterMatch, PosterSource, TmdbCandidate, matchSource, withTitle } from '../media/TmdbModel';
import { MediaRatings, RatingEntry, buildRatingEntries } from '../media/RatingModel';
import { RatingLookupInput, RatingService } from '../media/RatingService';
import { DialogCloseButton, immersiveMenuMaterial, TouchLightButton } from '../components/GlassSurface';
import { common } from '@kit.AbilityKit';
import { fileUri } from '@kit.CoreFileKit';
import { Motion } from '../theme/Motion';
import { Tokens } from '../theme/Tokens';
import { PosterEpisode, PosterGroup, PosterSeason } from '../media/PosterAggregateModel';
import { VideoEntry } from '../media/FolderBrowseModel';
import {
  EPISODE_PAGE_SIZE, episodePageStarts, episodePageLabel,
  EpisodeProgress,
  PrimaryPlayAction,
  TmdbDetailInfo,
  TmdbEpisodeInfo,
  TmdbSeasonData,
  episodePlaybackTitle,
  episodeQueueFor,
  episodeStillFor,
  formatFileSize,
  formatRating,
  pickPrimaryEpisode,
  playbackEpisodeCode,
  pickSeasonArt,
  SeasonArtPick
} from '../media/TmdbDetailModel';
import { TmdbClient } from '../media/TmdbClient';
import { loadTmdbKey } from '../data/TmdbKey';
import { formatPlaybackTime } from '../player/PlayerControlsModel';
import { enterDarkSurfaceBars, leaveDarkSurfaceBars } from '../player/WindowSystemControls';
import {
  MEDIA_SERVER_QUALITY_PRESETS,
  MediaServerItem,
  MediaServerMediaSource,
  MediaServerQuality,
  MediaServerQualityPreset,
  getMediaServerQualityPreset,
  pickMediaServerPrimaryEpisodeIndex,
  selectDirectPlaySource
} from '../media/MediaServerCore';
import { isMediaServerAuthError } from '../media/MediaServerBrowser';
import {
  DetailFileFacts,
  MediaServerDetailAdapter,
  PosterDetailPayload,
  getPosterDetailPayload,
  releasePosterDetailPayload
} from '../components/home/PosterDetailBridge';

const DETAIL_BG: string = '#0B0F17';
const DETAIL_SURFACE: string = '#151B26';
const DETAIL_CARD_BG: string = '#1AFFFFFF';
const DETAIL_TEXT: string = '#F3F5F9';
const DETAIL_TEXT_SECONDARY: string = '#A3AEC2';
const DETAIL_CHIP_BG: string = '#6E10141C';
const DETAIL_PROGRESS_TRACK: string = '#4DFFFFFF';
const SHEET_CARD_HEIGHT: number = 88;
const EPISODE_CARD_WIDTH: number = 220;
const OVERVIEW_LINE_HEIGHT_VP: number = 22;
const OVERVIEW_TOGGLE_HEIGHT_VP: number = 28;
const OVERVIEW_TOGGLE_MARGIN_TOP_VP: number = 2;
const OVERVIEW_GAP_VP: number = 12;

const shownAmbiguities: Set<string> = new Set<string>();

class PosterEpisodeDataSource implements IDataSource {
  private items: Array<PosterEpisode> = [];
  private readonly listeners: Set<DataChangeListener> = new Set<DataChangeListener>();

  totalCount(): number { return this.items.length; }
  getData(index: number): PosterEpisode { return this.items[index]; }
  registerDataChangeListener(listener: DataChangeListener): void { this.listeners.add(listener); }
  unregisterDataChangeListener(listener: DataChangeListener): void { this.listeners.delete(listener); }

  setItems(next: ReadonlyArray<PosterEpisode>): void {
    if (this.items.length === next.length) {
      let same: boolean = true;
      for (let i: number = 0; i < next.length; i++) {
        if (this.items[i].video.relativePath !== next[i].video.relativePath || this.items[i] !== next[i]) {
          same = false;
          break;
        }
      }
      if (same) return;
    }
    this.items = next.slice();
    this.listeners.forEach((listener: DataChangeListener): void => {
      listener.onDataReloaded();
    });
  }
}

class TheatricalMovieDataSource implements IDataSource {
  private items: Array<PosterGroup> = [];
  private readonly listeners: Set<DataChangeListener> = new Set<DataChangeListener>();

  totalCount(): number { return this.items.length; }
  getData(index: number): PosterGroup { return this.items[index]; }
  registerDataChangeListener(listener: DataChangeListener): void { this.listeners.add(listener); }
  unregisterDataChangeListener(listener: DataChangeListener): void { this.listeners.delete(listener); }

  setItems(next: ReadonlyArray<PosterGroup>): void {
    if (this.items.length === next.length) {
      let same: boolean = true;
      for (let i: number = 0; i < next.length; i++) {
        if (this.items[i].id !== next[i].id || this.items[i] !== next[i]) {
          same = false;
          break;
        }
      }
      if (same) return;
    }
    this.items = next.slice();
    this.listeners.forEach((listener: DataChangeListener): void => {
      listener.onDataReloaded();
    });
  }
}

class MsEpisodeDataSource implements IDataSource {
  private items: Array<MediaServerItem> = [];
  private readonly indexById: Map<string, number> = new Map<string, number>();
  private readonly listeners: Set<DataChangeListener> = new Set<DataChangeListener>();

  totalCount(): number { return this.items.length; }
  getData(index: number): MediaServerItem { return this.items[index]; }
  registerDataChangeListener(listener: DataChangeListener): void { this.listeners.add(listener); }
  unregisterDataChangeListener(listener: DataChangeListener): void { this.listeners.delete(listener); }

  setItems(next: ReadonlyArray<MediaServerItem>): void {
    this.items = next.slice();
    this.indexById.clear();
    for (let i: number = 0; i < this.items.length; i++) {
      this.indexById.set(this.items[i].id, i);
    }
    this.notifyReload();
  }

  notifyItemById(id: string): void {
    const idx: number | undefined = this.indexById.get(id);
    if (idx === undefined) return;
    this.listeners.forEach((listener: DataChangeListener): void => {
      listener.onDataChange(idx);
    });
  }

  notifyReload(): void {
    this.listeners.forEach((listener: DataChangeListener): void => {
      listener.onDataReloaded();
    });
  }
}

@Component
struct LocalCardPressFrame {
  @Prop itemKey: string = '';
  @Prop cardWidth: number = EPISODE_CARD_WIDTH;
  @Prop isOpening: boolean = false;
  @Prop a11ySelected: boolean = false;
  @State private pressedKey: string = '';
  onAreaReady: () => void = () => {};
  onTap: () => void = () => {};
  @Builder private emptyContent() {}
  @BuilderParam content: () => void = this.emptyContent;

  build() {
    Column({ space: Tokens.space2 }) {
      this.content()
    }
    .width(this.cardWidth)
    .alignItems(HorizontalAlign.Start)
    .accessibilitySelected(this.a11ySelected)
    .onAreaChange((): void => { this.onAreaReady(); })
    .opacity(this.isOpening ? 0.55 : 1)
    .scale({ x: this.pressedKey === this.itemKey ? 0.96 : 1, y: this.pressedKey === this.itemKey ? 0.96 : 1 })
    .animation({ duration: 120, curve: Curve.EaseOut })
    .onTouch((event: TouchEvent): void => {
      if (event.type === TouchType.Down) {
        this.pressedKey = this.itemKey;
      } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
        this.pressedKey = '';
      }
    })
    .onClick((): void => { this.onTap(); })
  }
}

@Entry
@Component
struct PosterDetailPage {
  private rematchDialog: CustomDialogController | undefined;
  private token: string = '';
  private payload: PosterDetailPayload | undefined = undefined;
  private client: TmdbClient | undefined = undefined;
  private ratingService: RatingService | undefined = undefined;
  private ratingSeq: number = 0;
  private alive: boolean = true;
  private readonly seasonEpisodes: Map<number, Map<number, TmdbEpisodeInfo>> = new Map<number, Map<number, TmdbEpisodeInfo>>();
  private readonly stillFiles: Map<string, string> = new Map<string, string>();
  private readonly requestedSeasons: Set<number> = new Set<number>();
  private readonly seasonArts: Map<number, TmdbSeasonData> = new Map<number, TmdbSeasonData>();
  private readonly settledSeasons: Set<number> = new Set<number>(); // season request finished, with or without data
  private artSeq: number = 0;
  private wallPoster: string | undefined = undefined;
  private entrySeasonIndex: number = 0;
  private readonly requestedStills: Set<string> = new Set<string>();
  private readonly requestedTheatricalMovies: Set<string> = new Set<string>();
  private readonly theatricalDetails: Map<string, TmdbDetailInfo> = new Map<string, TmdbDetailInfo>();
  private readonly theatricalThumbs: Map<string, string> = new Map<string, string>();

  @StorageLink('homeTopInsetVp') private topInsetVp: number = 0;
  @StorageLink('homeBottomInsetVp') private bottomInsetVp: number = 0;
  @StorageProp('networkCopyTransfer') private copyTransfer: CopyTransferView = EMPTY_COPY_TRANSFER;
  @StorageLink('xp_material_level') private materialLevel: MaterialLevelOption = 'adaptive';
  @StorageLink('xp_material_enabled') private immersiveMaterialEnabled: boolean = true;
  @State private hasPayload: boolean = false;
  @State private detail: TmdbDetailInfo | undefined = undefined;
  @State private ratings: MediaRatings | undefined = undefined;
  // replaceable background source (R4 swaps it per season); changes cross-fade
  @State private backdropFile: string | undefined = undefined;
  @State private posterFile: string | undefined = undefined;
  @State private backdropBlurred: boolean = false;
  @State private pageHeightVp: number = 0;
  @State private openingVideoKey: string = '';
  @State private heroWidthVp: number = initialWidthVp();
  @State private heroPosterHeightVp: number = 0;
  @State private heroHeaderHeightVp: number = 0;
  @State private overviewExpanded: boolean = false;
  @State private overviewWidth: number = 0;
  @State private selectedSeasonIndex: number = 0;
  @State private seasonMenuOpen: boolean = false;
  @State private sheetSeason: number = 0;
  @State private sheetStart: number = 0;
  private readonly sheetScroller: Scroller = new Scroller();
  private sheetFocus: number = 0;
  @State private allEpisodesOpen: boolean = false;
  @State private locatedEpisodePath: string = '';
  @State private progressVersion: number = 0;
  @State private seasonDataVersion: number = 0;
  @State private stillVersion: number = 0;
  @State private theatricalVersion: number = 0;
  @State private selectMode: boolean = false;
  @State private selectVersion: number = 0;
  @State private selectedCount: number = 0;
  @State private copyTargetOpen: boolean = false;
  @State private copyBusy: boolean = false;
  @State private msItem: MediaServerItem | undefined = undefined;
  @State private msSeasons: Array<MediaServerItem> = [];
  @State private msEpisodes: Array<MediaServerItem> = [];
  @State private msSelectedSeasonIndex: number = 0;
  @State private msEpisodesLoading: boolean = false;
  @State private msEpisodeThumbsVersion: number = 0;
  @State private msActionBusy: boolean = false;
  @State private msQuality: MediaServerQuality = 'original';
  private readonly msEpisodeThumbs: Map<string, string> = new Map<string, string>();
  private readonly msRequestedThumbs: Set<string> = new Set<string>();
  private msSeq: number = 0;
  private msEpisodesSeq: number = 0;
  private readonly episodeDataSource: PosterEpisodeDataSource = new PosterEpisodeDataSource();
  private readonly theatricalDataSource: TheatricalMovieDataSource = new TheatricalMovieDataSource();
  private readonly msEpisodeDataSource: MsEpisodeDataSource = new MsEpisodeDataSource();
  private readonly selectedVideos: Map<string, VideoEntry> = new Map<string, VideoEntry>();
  private readonly selectedMsItems: Map<string, MediaServerItem> = new Map<string, MediaServerItem>();
  private copyTargetDialog: CustomDialogController | undefined;
  private pendingCopyVideos: Array<VideoEntry> = [];
  private pendingCopyMsItems: Array<MediaServerItem> = [];
  private readonly localRepository: LocalFolderRepository = new LocalFolderRepository();
  private touchFeedback?: TouchFeedback;
  private heroMeasureTimer: number = -1;
  private pendingHeroPosterHeightVp: number = -1;
  private pendingHeroHeaderHeightVp: number = -1;
  private pendingOverviewWidth: number = -1;

  private scheduleHeroMeasureCommit(): void {
    if (this.heroMeasureTimer >= 0) return;
    this.heroMeasureTimer = setTimeout((): void => {
      this.heroMeasureTimer = -1;
      if (!this.alive) return;
      if (this.pendingHeroPosterHeightVp > 0 && Math.abs(this.pendingHeroPosterHeightVp - this.heroPosterHeightVp) >= 1) {
        this.heroPosterHeightVp = this.pendingHeroPosterHeightVp;
      }
      if (this.pendingHeroHeaderHeightVp > 0 && Math.abs(this.pendingHeroHeaderHeightVp - this.heroHeaderHeightVp) >= 1) {
        this.heroHeaderHeightVp = this.pendingHeroHeaderHeightVp;
      }
      if (this.pendingOverviewWidth > 0 && Math.abs(this.pendingOverviewWidth - this.overviewWidth) >= 1) {
        this.overviewWidth = this.pendingOverviewWidth;
      }
      this.pendingHeroPosterHeightVp = -1;
      this.pendingHeroHeaderHeightVp = -1;
      this.pendingOverviewWidth = -1;
    }, 0);
  }

  aboutToAppear(): void {
    this.alive = true;
    this.touchFeedback = new TouchFeedback(this.getUIContext());
    const rawParams: Object | undefined = this.getUIContext().getRouter().getParams();
    if (rawParams !== undefined && rawParams !== null && typeof rawParams === 'object') {
      const record: Record<string, Object> = rawParams as Record<string, Object>;
      const rawToken: Object | undefined = record['token'];
      if (typeof rawToken === 'string') {
        this.token = rawToken;
      }
    }
    const found: PosterDetailPayload | undefined = this.token.length > 0 ? getPosterDetailPayload(this.token) : undefined;
    if (found === undefined) {
      this.hasPayload = false;
      return;
    }
    this.payload = found;
    this.posterFile = found.posterFile;
    this.hasPayload = true;
    const narrow: boolean = this.narrow();
    const posterW: number = found.group.kind === 'movie' ? 140 : (narrow ? 132 : 168);
    this.heroPosterHeightVp = Math.round(posterW * 1.5);
    this.overviewWidth = narrow
      ? Math.max(200, this.heroWidthVp - 32)
      : Math.min(920, Math.max(200, this.heroWidthVp - posterW - 64));

    if (found.mediaServer !== undefined) {
      this.msItem = found.mediaServer.rootItem;
      this.syncDetailFromMediaServer(found.mediaServer.rootItem);
      void this.loadMediaServerData(found.mediaServer, true);
      return;
    }

    if (found.group.kind === 'tv' && found.group.seasons.length > 0) {
      const primary: PrimaryPlayAction | undefined = pickPrimaryEpisode(
        found.group.seasons,
        (path: string): EpisodeProgress | undefined => found.progressOf(path)
      );
      if (primary !== undefined && primary.seasonIndex >= 0 && primary.seasonIndex < found.group.seasons.length) {
        this.selectedSeasonIndex = primary.seasonIndex;
        this.pendingEpisodePath = found.group.seasons[primary.seasonIndex].episodes[primary.episodeIndex].video.relativePath;
        this.locatedEpisodePath = this.pendingEpisodePath;
      } else {
        this.selectedSeasonIndex = 0;
      }
      this.syncTvStripDataSources(found.group);
    } else if (found.group.kind === 'tv' && this.hasTheatricalMovies(found.group)) {
      this.syncTvStripDataSources(found.group);
    }

    this.wallPoster = found.posterFile;
    this.entrySeasonIndex = this.selectedSeasonIndex;
    if (found.match !== undefined) {
      if (found.match.ambiguous === true && found.match.ambiguitySeen !== true && !shownAmbiguities.has(found.group.matchKey)) {
        shownAmbiguities.add(found.group.matchKey);
        this.getUIContext().getPromptAction().showToast({ message: '可能匹配到同名作品' });
        const host: common.Context | undefined = this.getUIContext().getHostContext();
        if (host !== undefined) void new PosterMatchStore(host as common.UIAbilityContext)
          .markAmbiguitySeen(found.group.matchKey, found.match);
      }
      void this.loadTmdbData(found, found.match);
    } else if (found.group.kind === 'tv' && found.group.seasons.length === 0 && this.hasTheatricalMovies(found.group)) {
      void this.ensureTheatricalMoviesLoaded(found.group);
    }
  }

  private darkBarsActive: boolean = false;
  private firstShow: boolean = true;
  private readonly episodeScroller: Scroller = new Scroller();
  private pendingEpisodePath: string = '';
  private returnFromPlayback: boolean = false;

  private acquireDarkBars(): void {
    if (!this.darkBarsActive) {
      this.darkBarsActive = true;
      enterDarkSurfaceBars();
    }
  }

  private releaseDarkBars(): void {
    if (this.darkBarsActive) {
      this.darkBarsActive = false;
      leaveDarkSurfaceBars();
    }
  }

  private scrollToEpisode(index: number): void {
    this.pendingEpisodePath = '';
    this.episodeScroller.scrollTo({ xOffset: index * (EPISODE_CARD_WIDTH + Tokens.space4), yOffset: 0, animation: false });
  }

  private locateEpisode(seasonIndex: number, index: number): void {
    const ep: PosterEpisode | undefined = this.payload?.group.seasons[seasonIndex]?.episodes[index];
    if (ep === undefined) return;
    this.allEpisodesOpen = false;
    if (seasonIndex === this.selectedSeasonIndex) {
      this.scrollToEpisode(index);
    } else {
      this.selectSeason(seasonIndex);
      this.pendingEpisodePath = ep.video.relativePath;
    }
    this.locatedEpisodePath = ep.video.relativePath;
  }

  onPageShow(): void {
    this.acquireDarkBars();
    if (this.firstShow) {
      this.firstShow = false;
      return;
    }
    const p: PosterDetailPayload | undefined = this.payload;
    if (p === undefined) return;
    if (p.mediaServer !== undefined) {
      void this.refreshMediaServerProgress(p.mediaServer);
      return;
    }
    void p.refreshProgress().then((): void => {
      if (this.alive) {
        this.progressVersion += 1;
        if (this.returnFromPlayback) {
          this.returnFromPlayback = false;
          const primary: PrimaryPlayAction | undefined = this.primaryTvAction(p.group);
          if (primary !== undefined) this.locateEpisode(primary.seasonIndex, primary.episodeIndex);
        }
        void this.refreshArt();
      }
    }).catch((): void => {
      // keep existing progress snapshot on refresh failure
    });
  }

  onBackPress(): boolean {
    if (this.copyTargetOpen) {
      this.copyTargetOpen = false;
      this.copyTargetDialog?.close();
      return true;
    }
    if (this.selectMode) {
      this.exitSelectMode();
      return true;
    }
    return false;
  }

  onPageHide(): void {
    this.releaseDarkBars();
  }

  aboutToDisappear(): void {
    this.alive = false;
    this.releaseDarkBars();
    if (this.heroMeasureTimer >= 0) {
      clearTimeout(this.heroMeasureTimer);
      this.heroMeasureTimer = -1;
    }
    this.rematchDialog?.close();
    this.copyTargetDialog?.close();
    if (this.token.length > 0) {
      releasePosterDetailPayload(this.token);
    }
  }

  private isMediaServer(): boolean {
    return this.payload?.mediaServer !== undefined;
  }

  private currentCopyOwnerKey(): string | undefined {
    const p: PosterDetailPayload | undefined = this.payload;
    if (p === undefined || !p.isNetwork) return undefined;
    if (p.mediaServer !== undefined) {
      return `ms:${p.mediaServer.server.id}:${p.mediaServer.rootItem.id}`;
    }
    return `net:${p.browser?.activeServer()?.id ?? ''}:${p.serverPrefix ?? ''}:${p.group.id}`;
  }

  private canCopyToLocal(): boolean {
    if (this.payload === undefined) return false;
    if (this.isMediaServer()) return this.payload.mediaServer?.onCopyItems !== undefined;
    return this.payload.isNetwork && this.payload.browser !== undefined;
  }

  private syncDetailFromMediaServer(item: MediaServerItem): void {
    this.detail = {
      id: 0,
      kind: item.type === 'Series' ? 'tv' : 'movie',
      title: item.name,
      year: item.productionYear,
      genres: item.genres,
      voteAverage: item.communityRating,
      overview: item.overview ?? ''
    };
  }

  private handleMediaServerError(adapter: MediaServerDetailAdapter, error: Object): void {
    if (isMediaServerAuthError(error)) {
      adapter.onNeedsReauth();
      if (this.alive) {
        this.getUIContext().getRouter().back();
      }
    }
  }

  private async loadMediaServerArtwork(adapter: MediaServerDetailAdapter, item: MediaServerItem): Promise<void> {
    const seq: number = ++this.artSeq;
    const posterTask: Promise<string | undefined> | undefined =
      this.posterFile !== undefined ? Promise.resolve(this.posterFile) :
      item.primaryImageTag !== undefined ? adapter.resolveImage(item.id, 'Primary', 500, item.primaryImageTag) : undefined;
    const reusePoster: boolean = this.isPosterBackdrop();
    const backdropTask: Promise<string | undefined> | undefined =
      !reusePoster && item.backdropImageTag !== undefined
        ? adapter.resolveImage(item.id, 'Backdrop', 1280, item.backdropImageTag)
        : undefined;
    const poster: string | undefined = posterTask !== undefined ? await posterTask : undefined;
    const backdrop: string | undefined = reusePoster
      ? poster
      : (backdropTask !== undefined ? await backdropTask : poster);
    if (!this.alive || seq !== this.artSeq) return;
    if (poster !== undefined) this.posterFile = poster;
    if (backdrop !== undefined) {
      this.backdropFile = backdrop;
      this.backdropBlurred = reusePoster || item.backdropImageTag === undefined;
    }
  }

  private pickInitialMediaServerSeason(seasons: ReadonlyArray<MediaServerItem>): number {
    if (seasons.length === 0) return 0;
    for (let i: number = 0; i < seasons.length; i++) {
      const s: MediaServerItem = seasons[i];
      if ((s.indexNumber ?? 1) === 0) continue;
      if (!s.userData.played && (s.userData.unplayedItemCount === undefined || s.userData.unplayedItemCount > 0)) {
        return i;
      }
    }
    for (let i: number = 0; i < seasons.length; i++) {
      if ((seasons[i].indexNumber ?? 1) !== 0) return i;
    }
    return 0;
  }

  private async loadMediaServerData(adapter: MediaServerDetailAdapter, initial: boolean): Promise<void> {
    const seq: number = ++this.msSeq;
    try {
      const item: MediaServerItem = await adapter.loadDetail();
      if (!this.alive || seq !== this.msSeq) return;
      this.msItem = item;
      this.syncDetailFromMediaServer(item);
      void this.loadMediaServerArtwork(adapter, item);
      if (item.type === 'Series') {
        const seasons: ReadonlyArray<MediaServerItem> = await adapter.loadSeasons();
        if (!this.alive || seq !== this.msSeq) return;
        this.msSeasons = seasons.slice();
        if (seasons.length > 0) {
          const idx: number = initial
            ? this.pickInitialMediaServerSeason(seasons)
            : Math.min(this.msSelectedSeasonIndex, seasons.length - 1);
          this.msSelectedSeasonIndex = idx;
          await this.loadMediaServerSeasonEpisodes(adapter, seasons[idx], initial || this.returnFromPlayback);
        }
      }
    } catch (error) {
      if (!this.alive || seq !== this.msSeq) return;
      this.handleMediaServerError(adapter, error as Object);
    }
  }

  private async refreshMediaServerProgress(adapter: MediaServerDetailAdapter): Promise<void> {
    const seq: number = ++this.msSeq;
    const wasPlayback: boolean = this.returnFromPlayback;
    this.returnFromPlayback = false;
    try {
      const item: MediaServerItem = await adapter.loadDetail();
      if (!this.alive || seq !== this.msSeq) return;
      this.msItem = item;
      this.syncDetailFromMediaServer(item);
      if (item.type === 'Series' && this.msSeasons.length > 0) {
        const seasons: ReadonlyArray<MediaServerItem> = await adapter.loadSeasons();
        if (!this.alive || seq !== this.msSeq) return;
        this.msSeasons = seasons.slice();
        const idx: number = Math.min(this.msSelectedSeasonIndex, Math.max(0, seasons.length - 1));
        this.msSelectedSeasonIndex = idx;
        if (seasons[idx] !== undefined) {
          await this.loadMediaServerSeasonEpisodes(adapter, seasons[idx], wasPlayback);
        }
      }
    } catch (error) {
      if (this.alive && seq === this.msSeq) this.handleMediaServerError(adapter, error as Object);
    }
  }

  private async loadMediaServerSeasonEpisodes(
    adapter: MediaServerDetailAdapter,
    season: MediaServerItem,
    locatePrimary: boolean
  ): Promise<void> {
    const epSeq: number = ++this.msEpisodesSeq;
    this.msEpisodesLoading = true;
    try {
      const episodes: ReadonlyArray<MediaServerItem> = await adapter.loadEpisodes(season.id);
      if (!this.alive || epSeq !== this.msEpisodesSeq) return;
      this.msEpisodes = episodes.slice();
      this.msEpisodeDataSource.setItems(this.msEpisodes);
      if (locatePrimary && episodes.length > 0) {
        const primaryIdx: number = pickMediaServerPrimaryEpisodeIndex(episodes);
        if (primaryIdx >= 0) {
          this.pendingEpisodePath = episodes[primaryIdx].id;
          this.locatedEpisodePath = episodes[primaryIdx].id;
        }
      }
      for (const ep of episodes) {
        this.requestMsEpisodeThumb(adapter, ep);
      }
    } catch (error) {
      if (this.alive && epSeq === this.msEpisodesSeq) this.handleMediaServerError(adapter, error as Object);
    } finally {
      if (this.alive && epSeq === this.msEpisodesSeq) this.msEpisodesLoading = false;
    }
  }

  private requestMsEpisodeThumb(adapter: MediaServerDetailAdapter, ep: MediaServerItem): void {
    if (ep.primaryImageTag === undefined || this.msRequestedThumbs.has(ep.id)) return;
    this.msRequestedThumbs.add(ep.id);
    void adapter.resolveImage(ep.id, 'Primary', 440, ep.primaryImageTag).then((path: string | undefined): void => {
      if (!this.alive || path === undefined) return;
      this.msEpisodeThumbs.set(ep.id, path);
      this.msEpisodeThumbsVersion += 1;
      this.msEpisodeDataSource.notifyItemById(ep.id);
    });
  }

  private msEpisodeThumbPath(ep: MediaServerItem): string | undefined {
    return this.msEpisodeThumbsVersion >= 0 ? this.msEpisodeThumbs.get(ep.id) : undefined;
  }

  private msSeasonLabel(season: MediaServerItem): string {
    if (season.name.trim().length > 0) return season.name.trim();
    if (season.indexNumber === 0) return '特别篇';
    if (season.indexNumber !== undefined) return `第 ${season.indexNumber} 季`;
    return '剧集';
  }

  private msEpisodeCode(ep: MediaServerItem): string {
    if (ep.parentIndexNumber !== undefined && ep.indexNumber !== undefined) {
      const s: string = String(ep.parentIndexNumber).padStart(2, '0');
      const e: string = String(ep.indexNumber).padStart(2, '0');
      return `S${s}E${e}`;
    }
    if (ep.indexNumber !== undefined) return `第 ${ep.indexNumber} 集`;
    return '剧集';
  }

  private msPrimaryButtonLabel(): string {
    const item: MediaServerItem | undefined = this.msItem;
    if (item === undefined) return '播放';
    if (item.type === 'Series') {
      if (this.msEpisodes.length === 0) return this.msEpisodesLoading ? '加载中…' : '播放';
      const idx: number = pickMediaServerPrimaryEpisodeIndex(this.msEpisodes);
      const ep: MediaServerItem | undefined = idx >= 0 ? this.msEpisodes[idx] : undefined;
      if (ep === undefined) return '播放';
      const resume: boolean = !ep.userData.played && ep.userData.playbackPositionMs > 0;
      return `${resume ? '继续播放' : '播放'} ${this.msEpisodeCode(ep)}`;
    }
    return !item.userData.played && item.userData.playbackPositionMs > 0 ? '继续播放' : '播放';
  }

  private msProgressRatio(item: MediaServerItem): number {
    if (item.userData.played) return 1;
    if (item.userData.playbackPositionMs <= 0) return 0;
    if (item.runTimeMs > 0) {
      return Math.min(1, Math.max(0.03, item.userData.playbackPositionMs / item.runTimeMs));
    }
    return 0.05;
  }

  private msProgressText(item: MediaServerItem): string | undefined {
    if (item.userData.played) return '已看完';
    if (item.userData.playbackPositionMs <= 0) return undefined;
    if (item.runTimeMs > 0) {
      return `已看 ${formatPlaybackTime(item.userData.playbackPositionMs)} / ${formatPlaybackTime(item.runTimeMs)}`;
    }
    return `已看 ${formatPlaybackTime(item.userData.playbackPositionMs)}`;
  }

  private msSelectSeason(index: number): void {
    const adapter: MediaServerDetailAdapter | undefined = this.payload?.mediaServer;
    if (adapter === undefined || index < 0 || index >= this.msSeasons.length) return;
    this.seasonMenuOpen = false;
    if (index !== this.msSelectedSeasonIndex) {
      this.msSelectedSeasonIndex = index;
      this.scrollToEpisode(0);
      this.locatedEpisodePath = '';
      void this.loadMediaServerSeasonEpisodes(adapter, this.msSeasons[index], true);
    }
  }

  private async playMediaServerItems(
    items: ReadonlyArray<MediaServerItem>,
    index: number,
    engineOverride?: 'avplayer' | 'mpv'
  ): Promise<void> {
    const payload: PosterDetailPayload | undefined = this.payload;
    const adapter: MediaServerDetailAdapter | undefined = payload?.mediaServer;
    if (payload === undefined || adapter === undefined || this.openingVideoKey !== '') return;
    const target: MediaServerItem | undefined = items[index];
    if (target === undefined) return;
    const engine: 'avplayer' | 'mpv' = engineOverride ?? payload.defaultEngine ?? 'avplayer';
    const remember: boolean = payload.rememberPlaybackPosition ?? true;
    const resumeMs: number | undefined =
      remember && !target.userData.played && target.userData.playbackPositionMs > 0
        ? target.userData.playbackPositionMs
        : undefined;
    this.openingVideoKey = target.id;
    this.msEpisodeDataSource.notifyItemById(target.id);
    this.returnFromPlayback = true;
    try {
      await adapter.onPlayItems(items, index, engine, resumeMs, this.msQuality);
    } catch (error) {
      this.returnFromPlayback = false;
      if (this.alive) {
        if (isMediaServerAuthError(error as Object)) {
          this.handleMediaServerError(adapter, error as Object);
        } else {
          this.toast('播放失败，请稍后重试');
        }
      }
    } finally {
      if (this.alive) {
        this.openingVideoKey = '';
        this.msEpisodeDataSource.notifyItemById(target.id);
      }
    }
  }

  private async toggleMediaServerPlayed(itemId: string, played: boolean): Promise<void> {
    const adapter: MediaServerDetailAdapter | undefined = this.payload?.mediaServer;
    if (adapter === undefined || this.msActionBusy) return;
    this.msActionBusy = true;
    try {
      await adapter.onTogglePlayed(itemId, played);
      if (this.alive) {
        await this.refreshMediaServerProgress(adapter);
      }
    } catch (error) {
      if (this.alive) {
        if (isMediaServerAuthError(error as Object)) {
          this.handleMediaServerError(adapter, error as Object);
        } else {
          this.toast('操作失败，请重试');
        }
      }
    } finally {
      if (this.alive) this.msActionBusy = false;
    }
  }

  private msResolutionLabel(source: MediaServerMediaSource): string | undefined {
    const w: number | undefined = source.video?.width;
    const h: number | undefined = source.video?.height;
    if (w === undefined || h === undefined) return undefined;
    if (w >= 3800 || h >= 2100) return '4K';
    if (w >= 1900 || h >= 1060) return '1080p';
    if (w >= 1260 || h >= 700) return '720p';
    return `${w}×${h}`;
  }

  private msCodecLabel(source: MediaServerMediaSource): string | undefined {
    const codec: string | undefined = source.video?.codec?.toUpperCase();
    if (codec === undefined) return undefined;
    const parts: Array<string> = [codec];
    const range: string | undefined = source.video?.videoRange;
    if (range !== undefined && range.toUpperCase() !== 'SDR') {
      parts.push(range.toUpperCase());
    }
    if (source.video?.bitDepth !== undefined && source.video.bitDepth >= 10) {
      parts.push(`${source.video.bitDepth}bit`);
    }
    return parts.join(' · ');
  }

  private isSelected(relativePath: string): boolean {
    return this.selectVersion >= 0 && this.selectedVideos.has(relativePath);
  }

  private toggleSelected(video: VideoEntry): void {
    if (this.selectedVideos.has(video.relativePath)) {
      this.selectedVideos.delete(video.relativePath);
    } else {
      this.selectedVideos.set(video.relativePath, video);
    }
    this.selectedCount = this.selectedVideos.size;
    this.selectVersion += 1;
  }

  private currentTabVideos(group: PosterGroup): Array<VideoEntry> {
    if (this.isTheatricalTabSelected(group)) {
      const list: Array<VideoEntry> = [];
      for (const movie of this.theatricalMovies(group)) {
        if (movie.video !== undefined) list.push(movie.video);
      }
      return list;
    }
    const season: PosterSeason | undefined = group.seasons[this.selectedSeasonIndex];
    if (season === undefined) return [];
    return season.episodes.map((ep: PosterEpisode): VideoEntry => ep.video);
  }

  private isAllCurrentTabSelected(group: PosterGroup): boolean {
    if (this.selectVersion < 0) return false;
    const list: Array<VideoEntry> = this.currentTabVideos(group);
    if (list.length === 0) return false;
    for (const v of list) {
      if (!this.selectedVideos.has(v.relativePath)) return false;
    }
    return true;
  }

  private toggleSelectAllCurrentTab(group: PosterGroup): void {
    const list: Array<VideoEntry> = this.currentTabVideos(group);
    if (this.isAllCurrentTabSelected(group)) {
      for (const v of list) this.selectedVideos.delete(v.relativePath);
    } else {
      for (const v of list) this.selectedVideos.set(v.relativePath, v);
    }
    this.selectedCount = this.selectedVideos.size;
    this.selectVersion += 1;
  }

  private enterSelectMode(): void {
    this.getUIContext().animateTo({ curve: Motion.springList }, (): void => {
      this.selectMode = true;
      if (this.msEpisodes.length > 0) this.msEpisodeDataSource.notifyReload();
    });
  }

  private exitSelectMode(): void {
    this.selectedVideos.clear();
    this.selectedMsItems.clear();
    this.selectedCount = 0;
    this.selectVersion += 1;
    this.getUIContext().animateTo({ curve: Motion.springList }, (): void => {
      this.selectMode = false;
      if (this.msEpisodes.length > 0) this.msEpisodeDataSource.notifyReload();
    });
  }

  private isMsItemSelected(itemId: string): boolean {
    return this.selectVersion >= 0 && this.selectedMsItems.has(itemId);
  }

  private toggleMsItemSelected(item: MediaServerItem): void {
    if (this.selectedMsItems.has(item.id)) {
      this.selectedMsItems.delete(item.id);
    } else {
      this.selectedMsItems.set(item.id, item);
    }
    this.selectedCount = this.selectedMsItems.size;
    this.selectVersion += 1;
    this.msEpisodeDataSource.notifyItemById(item.id);
  }

  private isAllMsEpisodesSelected(): boolean {
    if (this.selectVersion < 0 || this.msEpisodes.length === 0) return false;
    for (const ep of this.msEpisodes) {
      if (!this.selectedMsItems.has(ep.id)) return false;
    }
    return true;
  }

  private toggleSelectAllMsEpisodes(): void {
    if (this.isAllMsEpisodesSelected()) {
      for (const ep of this.msEpisodes) this.selectedMsItems.delete(ep.id);
    } else {
      for (const ep of this.msEpisodes) this.selectedMsItems.set(ep.id, ep);
    }
    this.selectedCount = this.selectedMsItems.size;
    this.selectVersion += 1;
    this.msEpisodeDataSource.notifyReload();
  }

  private openMsCopyTargetPicker(items: Array<MediaServerItem>): void {
    if (items.length === 0) return;
    if (this.copyBusy) { this.toast('正在准备复制任务'); return; }
    this.pendingCopyMsItems = items;
    this.copyTargetOpen = true;
    this.copyTargetDialog = new CustomDialogController({
      builder: LocalTargetSheet({
        folders: (this.payload?.localTargets ?? []).slice(),
        onClose: (): void => { this.copyTargetOpen = false; },
        onSelect: (uri?: string): void => { void this.copySelectedMsTo(uri); }
      }),
      customStyle: true, alignment: DialogAlignment.Center,
      onWillDismiss: (action: DismissDialogAction): void => { this.copyTargetOpen = false; action.dismiss(); }
    });
    this.copyTargetDialog.open();
  }

  private async copySelectedMsTo(uri?: string): Promise<void> {
    this.copyTargetOpen = false;
    if (this.copyBusy) { this.toast('正在准备复制任务'); return; }
    const adapter: MediaServerDetailAdapter | undefined = this.payload?.mediaServer;
    if (adapter === undefined || adapter.onCopyItems === undefined || this.pendingCopyMsItems.length === 0) return;
    const items: Array<MediaServerItem> = this.pendingCopyMsItems.slice();
    const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.copyBusy = true;
    try {
      let targetUri: string | undefined;
      let targetFolderName: string = '';
      let destination: string | undefined;
      let notPersisted: boolean = false;
      if (uri === undefined) {
        const picked = await this.localRepository.pickWritableFolder(ctx);
        targetUri = picked?.uri;
        targetFolderName = picked?.title ?? '';
        destination = picked?.path;
        notPersisted = picked !== undefined && picked.persisted === false;
      } else {
        destination = await this.localRepository.writablePath(uri);
        targetUri = uri;
        targetFolderName = (this.payload?.localTargets ?? []).find((entry: SavedLocalFolder): boolean => entry.uri === uri)?.title ??
          displayNameFromUri(uri);
      }
      if (destination === undefined || targetUri === undefined || !this.alive) return;
      if (this.selectMode) this.exitSelectMode();
      const title: string = items.length === 1 ? items[0].name : `正在复制 ${items.length} 个文件`;
      const hadActive: boolean = NetworkCopyManager.hasActive();
      await NetworkCopyQueue.get(ctx).enqueueMediaServerItems(
        adapter.server.id,
        getServerProtocol(adapter.server),
        items,
        title,
        targetUri,
        targetFolderName,
        this.currentCopyOwnerKey()
      );
      this.toast(hadActive
        ? (notPersisted ? '已加入复制队列，该目录重启后可能无法续传' : '已加入复制队列')
        : (notPersisted ? '已开始复制，该目录重启后可能无法续传' : '已开始复制'));
    } catch (error) {
      if (this.alive && isMediaServerAuthError(error as Object)) {
        this.handleMediaServerError(adapter, error as Object);
        return;
      }
      const message: string = (error as Error).message;
      if (message === 'FOLDER_PERMISSION_FAILED' && uri !== undefined && this.alive) {
        this.getUIContext().showAlertDialog({
          title: '需要写入授权',
          message: '请重新选择此文件夹以授予写入权限。',
          primaryButton: { value: '取消', action: (): void => {} },
          secondaryButton: { value: '重新授权', action: (): void => { void this.copySelectedMsTo(); } }
        });
      } else {
        this.toast(message === 'FOLDER_WRITE_BLOCKED' || message === 'FOLDER_PERMISSION_FAILED' ?
          '系统拒绝写入，请稍后重试或选择其他目录' : message === 'MEDIA_SERVER_FILE_EXISTS' ?
          '目标文件夹已存在同名文件' : message === 'NETWORK_COPY_BUSY' ? '已有传输任务进行中' :
          message === 'NETWORK_COPY_CANCELLED' ? '已取消' : '复制未完成');
      }
    } finally {
      this.copyBusy = false;
    }
  }

  private openCopyTargetPicker(videos: Array<VideoEntry>): void {
    if (videos.length === 0) return;
    if (this.copyBusy) { this.toast('正在准备复制任务'); return; }
    this.pendingCopyVideos = videos;
    this.copyTargetOpen = true;
    this.copyTargetDialog = new CustomDialogController({
      builder: LocalTargetSheet({
        folders: (this.payload?.localTargets ?? []).slice(),
        onClose: (): void => { this.copyTargetOpen = false; },
        onSelect: (uri?: string): void => { void this.copySelectedTo(uri); }
      }),
      customStyle: true, alignment: DialogAlignment.Center,
      onWillDismiss: (action: DismissDialogAction): void => { this.copyTargetOpen = false; action.dismiss(); }
    });
    this.copyTargetDialog.open();
  }

  private toast(message: string): void {
    try { this.getUIContext().getPromptAction().showToast({ message }); } catch (_) {}
  }

  private async copySelectedTo(uri?: string): Promise<void> {
    this.copyTargetOpen = false;
    if (this.copyBusy) { this.toast('正在准备复制任务'); return; }
    const payload: PosterDetailPayload | undefined = this.payload;
    if (payload === undefined || payload.browser === undefined || this.pendingCopyVideos.length === 0) return;
    const browser: ServerBrowser = payload.browser;
    const videos: Array<VideoEntry> = this.pendingCopyVideos.slice();
    const prefix: string = payload.serverPrefix ?? '/';
    const items: Array<NetworkCopyItem> = videos.map((v: VideoEntry): NetworkCopyItem => ({
      path: toServerAbsolute(prefix, v.relativePath),
      name: v.name,
      size: v.size
    }));
    const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.copyBusy = true;
    const title: string = items.length === 1 ? items[0].name : `正在复制 ${items.length} 个文件`;
    try {
      let targetUri: string | undefined;
      let targetFolderName: string = '';
      let destination: string | undefined;
      let notPersisted: boolean = false;
      if (uri === undefined) {
        const picked = await this.localRepository.pickWritableFolder(ctx);
        targetUri = picked?.uri;
        targetFolderName = picked?.title ?? '';
        destination = picked?.path;
        notPersisted = picked !== undefined && picked.persisted === false;
      } else {
        destination = await this.localRepository.writablePath(uri);
        targetUri = uri;
        targetFolderName = (this.payload?.localTargets ?? []).find((entry: SavedLocalFolder): boolean => entry.uri === uri)?.title ??
          displayNameFromUri(uri);
      }
      if (destination === undefined || targetUri === undefined || !this.alive) return;
      if (this.selectMode) this.exitSelectMode();
      const activeServer = browser.activeServer();
      if (activeServer !== undefined) {
        const hadActive: boolean = NetworkCopyManager.hasActive();
        await NetworkCopyQueue.get(ctx).enqueueNetworkItems(
          activeServer.id,
          getServerProtocol(activeServer),
          items,
          title,
          targetUri,
          targetFolderName,
          this.currentCopyOwnerKey()
        );
        this.toast(hadActive
          ? (notPersisted ? '已加入复制队列，该目录重启后可能无法续传' : '已加入复制队列')
          : (notPersisted ? '已开始复制，该目录重启后可能无法续传' : '已开始复制'));
        return;
      }
      const targetDestination: string = destination;
      await NetworkCopyManager.runTracked(ctx, title, (task: NetworkCopyManager): Promise<void> =>
        browser.copyItems(items, targetDestination, task), this.currentCopyOwnerKey());
      this.toast('复制完成');
    } catch (error) {
      const message: string = (error as Error).message;
      if (message === 'FOLDER_PERMISSION_FAILED' && uri !== undefined && this.alive) {
        this.getUIContext().showAlertDialog({
          title: '需要写入授权',
          message: '请重新选择此文件夹以授予写入权限。',
          primaryButton: { value: '取消', action: (): void => {} },
          secondaryButton: { value: '重新授权', action: (): void => { void this.copySelectedTo(); } }
        });
      } else {
        this.toast(message === 'FOLDER_WRITE_BLOCKED' || message === 'FOLDER_PERMISSION_FAILED' ?
          '系统拒绝写入，请稍后重试或选择其他目录' : message === 'NETWORK_COPY_BUSY' ? '已有传输任务进行中' :
          message === 'NETWORK_COPY_CANCELLED' ? '已取消' : '复制未完成');
      }
    } finally {
      this.copyBusy = false;
    }
  }

  private async ensureClient(): Promise<TmdbClient | undefined> {
    if (this.client !== undefined) return this.client;
    const payload: PosterDetailPayload | undefined = this.payload;
    if (payload === undefined) return undefined;
    const host: common.Context | undefined = this.getUIContext().getHostContext();
    if (host === undefined) return undefined;
    const key: string | undefined = await loadTmdbKey();
    if (!this.alive || key === undefined) return undefined;
    const context: common.UIAbilityContext = host as common.UIAbilityContext;
    const client: TmdbClient = new TmdbClient(context.cacheDir, key, payload.language, payload.endpoints);
    this.client = client;
    return client;
  }

  private async openRematch(): Promise<void> {
    const payload: PosterDetailPayload | undefined = this.payload;
    const client: TmdbClient | undefined = await this.ensureClient();
    if (!this.alive || payload === undefined) return;
    if (client === undefined) {
      this.getUIContext().getPromptAction().showToast({ message: '请先在设置中配置 TMDB API Key' });
      return;
    }
    const parsed: ParsedTitle = payload.group.parsed;
    this.rematchDialog = new CustomDialogController({
      builder: RematchDialog({
        query: parsed.query, year: parsed.year === undefined ? '' : `${parsed.year}`,
        search: (query: string, year: number | undefined): Promise<Array<TmdbCandidate>> => client.candidates(query, year),
        thumb: (path: string): Promise<string | undefined> => client.image(path, 'w154'),
        onPick: (candidate: TmdbCandidate): void => { void this.applyRematch(payload, candidate); },
        onNone: (): void => { void this.applyRematch(payload, undefined); }
      }), alignment: DialogAlignment.Center, customStyle: true
    });
    this.rematchDialog.open();
  }

  private async applyRematch(payload: PosterDetailPayload, candidate: TmdbCandidate | undefined): Promise<void> {
    const host: common.Context | undefined = this.getUIContext().getHostContext();
    if (host === undefined || !this.alive) return;
    const match: PosterMatch | undefined = candidate === undefined ? undefined : withTitle(
      { id: candidate.id, kind: candidate.kind, posterPath: candidate.posterPath, titleChecked: true }, payload.language, candidate.title);
    const store: PosterMatchStore = new PosterMatchStore(host as common.UIAbilityContext);
    await store.set(payload.group.matchKey, match ?? 'none');
    await store.clearMiss(payload.group.matchKey);
    AppStorage.setOrCreate('posterMatchRevision', (AppStorage.get<number>('posterMatchRevision') ?? 0) + 1);
    if (!this.alive) return;
    const oldMatch: PosterMatch | undefined = payload.match;
    payload.match = match;
    this.wallPoster = undefined;
    this.artSeq += 1;
    this.ratingSeq += 1;
    this.detail = undefined;
    this.ratings = undefined;
    this.backdropFile = undefined;
    this.posterFile = undefined;
    this.seasonEpisodes.clear();
    this.seasonArts.clear();
    this.requestedSeasons.clear();
    this.settledSeasons.clear();
    this.stillFiles.clear();
    this.requestedStills.clear();
    this.stillVersion += 1;
    this.seasonDataVersion += 1;
    const svc: RatingService | undefined = this.ensureRatingService();
    if (svc !== undefined && oldMatch !== undefined) {
      void svc.invalidate(this.ratingCacheKey(oldMatch));
    }
    if (match !== undefined) void this.loadTmdbData(payload, match);
    else {
      this.getUIContext().getPromptAction().showToast({ message: '已改为普通卡片' });
      this.getUIContext().getRouter().back();
    }
  }

  private ensureRatingService(): RatingService | undefined {
    if (this.ratingService !== undefined) return this.ratingService;
    const host: common.Context | undefined = this.getUIContext().getHostContext();
    if (host === undefined) return undefined;
    this.ratingService = new RatingService((host as common.UIAbilityContext).cacheDir);
    return this.ratingService;
  }

  private ratingCacheKey(match: PosterMatch): string {
    return `${matchSource(match)}_${match.kind}_${match.id}`;
  }

  private async loadSeriesRatings(
    payload: PosterDetailPayload,
    match: PosterMatch,
    info: TmdbDetailInfo | undefined
  ): Promise<void> {
    const svc: RatingService | undefined = this.ensureRatingService();
    if (svc === undefined) return;
    const seq: number = ++this.ratingSeq;
    const titles: Array<string> = [];
    if (info?.originalTitle !== undefined && info.originalTitle.length > 0) titles.push(info.originalTitle);
    if (info?.title !== undefined && info.title.length > 0 && titles.indexOf(info.title) < 0) titles.push(info.title);
    const matchLangTitle: string | undefined = match.titles?.[payload.language];
    if (matchLangTitle !== undefined && matchLangTitle.length > 0 && titles.indexOf(matchLangTitle) < 0) titles.push(matchLangTitle);
    if (payload.group.parsed.query.length > 0 && titles.indexOf(payload.group.parsed.query) < 0) {
      titles.push(payload.group.parsed.query);
    }
    const src: PosterSource = matchSource(match);
    const input: RatingLookupInput = {
      cacheKey: this.ratingCacheKey(match),
      kind: match.kind,
      source: src,
      id: match.id,
      titles,
      year: info?.year ?? payload.group.parsed.year,
      imdbId: info?.imdbId,
      isAnimation: info?.isAnimation ?? payload.group.parsed.hints?.isAnime,
      originCountries: info?.originCountries
    };
    const res: MediaRatings | undefined = await svc.loadRatings(input);
    if (!this.alive || seq !== this.ratingSeq || this.payload?.match !== match) return;
    if (res !== undefined) {
      this.ratings = res;
      const activeSeason: number | undefined = this.currentSeasonNumber();
      if (activeSeason !== undefined && res.imdbId !== undefined) {
        void this.loadSeasonImdbRating(match, activeSeason);
      }
    }
  }

  private async loadSeasonImdbRating(match: PosterMatch | undefined, seasonNumber: number): Promise<void> {
    if (match === undefined || match.kind !== 'tv') return;
    const imdbId: string | undefined = this.ratings?.imdbId ?? this.detail?.imdbId;
    if (imdbId === undefined) return;
    const svc: RatingService | undefined = this.ensureRatingService();
    if (svc === undefined) return;
    const seq: number = this.ratingSeq;
    const updated: MediaRatings | undefined = await svc.loadImdbSeasonRating(this.ratingCacheKey(match), imdbId, seasonNumber);
    if (!this.alive || seq !== this.ratingSeq || this.payload?.match !== match || updated === undefined) return;
    this.ratings = updated;
  }

  private async loadTmdbData(payload: PosterDetailPayload, match: PosterMatch): Promise<void> {
    const client: TmdbClient | undefined = await this.ensureClient();
    if (!this.alive || client === undefined) return;

    if (matchSource(match) !== 'tmdb') {
      const file: string | undefined = this.wallPoster ?? await client.posterForMatch(match);
      if (this.alive && this.payload?.match === match && file !== undefined) {
        this.posterFile = file;
        if (payload.backdropMode === 'poster') {
          this.backdropFile = file;
          this.backdropBlurred = true;
        }
      }
      void this.loadSeriesRatings(payload, match, undefined);
      return;
    }

    void this.fetchDetailAndBackdrop(client, match);

    if (payload.group.kind === 'tv' && match.kind === 'tv') {
      if (this.isTheatricalTabSelected(payload.group)) {
        void this.ensureTheatricalMoviesLoaded(payload.group);
        return;
      }
      const currentSeason: PosterSeason | undefined = payload.group.seasons[this.selectedSeasonIndex];
      if (currentSeason !== undefined) {
        void this.ensureSeasonLoaded(currentSeason.season);
      }
    }
  }

  private async fetchDetailAndBackdrop(client: TmdbClient, match: PosterMatch): Promise<void> {
    const info: TmdbDetailInfo | undefined = await client.detail(match.kind, match.id);
    if (!this.alive || info === undefined || this.payload?.match !== match) return;
    this.detail = info;
    void this.refreshArt();
    if (this.payload !== undefined) {
      void this.loadSeriesRatings(this.payload, match, info);
    }
  }

  private isPosterBackdrop(): boolean {
    return this.payload?.backdropMode === 'poster';
  }

  private hasTheatricalMovies(group: PosterGroup): boolean {
    return (group.movies?.length ?? 0) > 0;
  }

  private theatricalMovies(group: PosterGroup): ReadonlyArray<PosterGroup> {
    return group.movies ?? [];
  }

  private isTheatricalTabSelected(group: PosterGroup): boolean {
    return this.hasTheatricalMovies(group) && this.selectedSeasonIndex === group.seasons.length;
  }

  private theatricalLabel(group: PosterGroup): string {
    return `剧场版 · 共 ${this.theatricalMovies(group).length} 部`;
  }

  private selectedTabLabel(group: PosterGroup): string {
    if (this.isTheatricalTabSelected(group)) {
      return this.theatricalLabel(group);
    }
    const season: PosterSeason | undefined = group.seasons[this.selectedSeasonIndex];
    return season !== undefined ? this.seasonLabel(season) : '';
  }

  private currentSeasonNumber(): number | undefined {
    const p: PosterDetailPayload | undefined = this.payload;
    if (p === undefined || p.group.kind !== 'tv' || p.match?.kind !== 'tv') return undefined;
    if (this.isTheatricalTabSelected(p.group)) return undefined;
    return p.group.seasons[this.selectedSeasonIndex]?.season;
  }

  private async applyArtPick(client: TmdbClient, pick: SeasonArtPick, backdropMode: 'still' | 'poster'): Promise<void> {
    const seq: number = ++this.artSeq;
    // The wall uses the series poster, even when progress opens a later season.
    const pinned: string | undefined = this.selectedSeasonIndex === this.entrySeasonIndex ? this.wallPoster : undefined;
    const posterTask = pinned !== undefined || pick.posterPath === undefined ? undefined : client.image(pick.posterPath, 'w500');
    const reusePoster: boolean = backdropMode === 'poster' && (pinned !== undefined || pick.posterPath !== undefined);
    const backdropTask = reusePoster || pick.backdropPath === undefined ? undefined :
      client.image(pick.backdropPath, pick.backdropBlurred ? 'w780' : 'w1280');
    const poster: string | undefined = pinned ?? (posterTask === undefined ? undefined : await posterTask) ?? this.wallPoster;
    const backdrop: string | undefined = reusePoster ? poster : (backdropTask === undefined ? undefined : await backdropTask);
    if (!this.alive || seq !== this.artSeq) return;
    if (poster !== undefined) this.posterFile = poster;
    if (backdrop !== undefined) {
      this.backdropFile = backdrop;
      this.backdropBlurred = reusePoster || pick.backdropBlurred;
    }
  }

  /** Poster and background for the selected season or theatrical movie; waits for that season's request so the show art does not flash first. */
  private async refreshArt(): Promise<void> {
    const client: TmdbClient | undefined = this.client;
    const payload: PosterDetailPayload | undefined = this.payload;
    if (client === undefined || payload === undefined) return;
    const backdropMode: 'still' | 'poster' = payload.backdropMode;

    if (payload.group.kind === 'tv' && this.isTheatricalTabSelected(payload.group)) {
      const firstMovie: PosterGroup | undefined = this.theatricalMovies(payload.group)[0];
      const movieDetail: TmdbDetailInfo | undefined = firstMovie !== undefined ? this.theatricalDetails.get(firstMovie.id) : undefined;
      if (movieDetail !== undefined) {
        const moviePick: SeasonArtPick = pickSeasonArt(movieDetail, undefined, backdropMode);
        await this.applyArtPick(client, moviePick, backdropMode);
        return;
      }
    }

    const info: TmdbDetailInfo | undefined = this.detail;
    if (info === undefined) return;
    const season: number | undefined = this.currentSeasonNumber();
    if (season !== undefined && !this.settledSeasons.has(season)) return;
    const data: TmdbSeasonData | undefined = season === undefined ? undefined : this.seasonArts.get(season);
    const primary: PrimaryPlayAction | undefined =
      season !== undefined ? this.primaryTvAction(payload.group) : undefined;
    const activeEpisode: number | undefined =
      primary !== undefined && primary.season === season ? primary.episode : undefined;
    const hasActiveProgress: boolean =
      primary !== undefined && primary.season === season && (primary.resume || primary.episode > 1);
    const pick: SeasonArtPick = pickSeasonArt(info, data === undefined ? undefined : {
      posterPath: data.posterPath,
      backdropPath: data.backdropPath,
      activeStillPath: hasActiveProgress && activeEpisode !== undefined ? data.episodes.get(activeEpisode)?.stillPath : undefined,
      stillPath: episodeStillFor(data.episodes, activeEpisode)
    }, backdropMode);
    await this.applyArtPick(client, pick, backdropMode);
  }

  private async ensureTheatricalMoviesLoaded(group: PosterGroup): Promise<void> {
    const movies: ReadonlyArray<PosterGroup> = this.theatricalMovies(group);
    if (movies.length === 0) return;
    const client: TmdbClient | undefined = await this.ensureClient();
    if (!this.alive || client === undefined) return;
    for (let i: number = 0; i < movies.length; i++) {
      const movie: PosterGroup = movies[i];
      if (this.requestedTheatricalMovies.has(movie.id)) continue;
      this.requestedTheatricalMovies.add(movie.id);
      void this.loadOneTheatricalMovie(client, movie, i === 0);
    }
  }

  private async loadOneTheatricalMovie(client: TmdbClient, movie: PosterGroup, isFirst: boolean): Promise<void> {
    const matched: PosterMatch | undefined = await client.match(movie.parsed);
    if (!this.alive || matched === undefined) return;
    if (matchSource(matched) !== 'tmdb') {
      const thumb: string | undefined = await client.posterForMatch(matched);
      if (this.alive && thumb !== undefined) {
        this.theatricalThumbs.set(movie.id, thumb);
      }
      if (!this.alive) return;
      this.theatricalVersion += 1;
      return;
    }
    const detail: TmdbDetailInfo | undefined = await client.detail(matched.kind, matched.id);
    if (!this.alive) return;
    if (detail !== undefined) {
      this.theatricalDetails.set(movie.id, detail);
    }
    const cardImagePath: string | undefined = detail?.posterPath ?? matched.posterPath ?? detail?.backdropPath;
    if (cardImagePath !== undefined) {
      const thumb: string | undefined = await client.image(cardImagePath, 'w342');
      if (this.alive && thumb !== undefined) {
        this.theatricalThumbs.set(movie.id, thumb);
      }
    }
    if (!this.alive) return;
    this.theatricalVersion += 1;
    if (isFirst) {
      void this.refreshArt();
    }
  }

  private async ensureSeasonLoaded(seasonNumber: number): Promise<void> {
    const payload: PosterDetailPayload | undefined = this.payload;
    const client: TmdbClient | undefined = this.client;
    if (payload === undefined || client === undefined) return;
    const match: PosterMatch | undefined = payload.match;
    if (match === undefined || match.kind !== 'tv' || matchSource(match) !== 'tmdb') return;
    if (this.requestedSeasons.has(seasonNumber)) return;
    this.requestedSeasons.add(seasonNumber);

    const data: TmdbSeasonData | undefined = await client.seasonData(match.id, seasonNumber);
    if (!this.alive || payload.match !== match) return;
    this.settledSeasons.add(seasonNumber);
    if (data === undefined) {
      void this.refreshArt();
      return;
    }
    const epMap: Map<number, TmdbEpisodeInfo> = data.episodes;
    this.seasonArts.set(seasonNumber, data);
    this.seasonEpisodes.set(seasonNumber, epMap);
    this.seasonDataVersion += 1;
    void this.refreshArt();

    const localSeason: PosterSeason | undefined = payload.group.seasons.find(
      (s: PosterSeason): boolean => s.season === seasonNumber
    );
    if (localSeason === undefined) return;
    for (const ep of localSeason.episodes) {
      const tmdbEp: TmdbEpisodeInfo | undefined = epMap.get(ep.episode);
      if (tmdbEp !== undefined && tmdbEp.stillPath !== undefined) {
        void this.downloadStill(client, seasonNumber, ep.episode, tmdbEp.stillPath);
      }
    }
  }

  private async downloadStill(client: TmdbClient, seasonNumber: number, episodeNumber: number, stillPath: string): Promise<void> {
    const stillKey: string = `${seasonNumber}:${episodeNumber}`;
    if (this.requestedStills.has(stillKey)) return;
    this.requestedStills.add(stillKey);

    const match: PosterMatch | undefined = this.payload?.match;
    const file: string | undefined = await client.image(stillPath, 'w300');
    if (!this.alive || file === undefined || this.payload?.match !== match) return;
    this.stillFiles.set(stillKey, file);
    this.stillVersion += 1;
  }

  private displayTitle(group: PosterGroup): string {
    if (this.detail !== undefined && this.detail.title.length > 0) {
      return this.detail.title;
    }
    return group.title;
  }

  private metaLine(group: PosterGroup): string {
    const parts: Array<string> = [];
    const year: number | undefined = this.detail?.year ?? group.parsed.year;
    if (year !== undefined) {
      parts.push(String(year));
    }
    if (this.detail !== undefined && this.detail.genres.length > 0) {
      parts.push(this.detail.genres.slice(0, 3).join(' / '));
    }
    return parts.join(' · ');
  }

  private ratingText(): string | undefined {
    return formatRating(this.detail?.voteAverage);
  }

  private ratingEntries(): Array<RatingEntry> {
    if (this.isMediaServer()) {
      const score: number | undefined = this.msItem?.communityRating;
      const display: string | undefined = formatRating(score);
      if (score !== undefined && display !== undefined) {
        return [{ source: 'tmdb', label: '评分', score: score, display: display, color: '#F5C518' }];
      }
      return [];
    }
    const seasonNum: number | undefined = this.currentSeasonNumber();
    const seasonVote: number | undefined = this.seasonDataVersion >= 0 && seasonNum !== undefined
      ? this.seasonArts.get(seasonNum)?.voteAverage
      : undefined;
    return buildRatingEntries(this.detail?.voteAverage, seasonVote, this.ratings, seasonNum);
  }

  private primaryTvAction(group: PosterGroup): PrimaryPlayAction | undefined {
    if (this.progressVersion < 0 || this.payload === undefined) return undefined;
    const p: PosterDetailPayload = this.payload;
    return pickPrimaryEpisode(group.seasons, (path: string): EpisodeProgress | undefined => p.progressOf(path));
  }

  private moviePlayLabel(video: VideoEntry): string {
    if (this.progressVersion < 0 || this.payload === undefined) return '播放';
    const progress: EpisodeProgress | undefined = this.payload.progressOf(video.relativePath);
    return progress !== undefined && !progress.completed && progress.positionMs > 0 ? '继续播放' : '播放';
  }

  private progressRatioOf(relativePath: string): number {
    if (this.progressVersion < 0 || this.payload === undefined) return 0;
    const progress: EpisodeProgress | undefined = this.payload.progressOf(relativePath);
    if (progress === undefined) return 0;
    if (progress.completed) return 1;
    if (progress.positionMs <= 0) return 0;
    if (progress.durationMs !== undefined && progress.durationMs > 0) {
      const ratio: number = progress.positionMs / progress.durationMs;
      return Math.min(1, Math.max(0.03, ratio));
    }
    return 0.05;
  }

  private isCompleted(relativePath: string): boolean {
    if (this.progressVersion < 0 || this.payload === undefined) return false;
    return this.payload.progressOf(relativePath)?.completed === true;
  }

  private narrow(): boolean {
    return this.heroWidthVp < 600 || this.heroWidthVp < this.pageHeightVp;
  }

  private episodeImagePath(ep: PosterEpisode): string | undefined {
    if (this.stillVersion < 0 || this.payload === undefined) return undefined;
    const stillKey: string = `${ep.season}:${ep.episode}`;
    const stillFile: string | undefined = this.stillFiles.get(stillKey);
    if (stillFile !== undefined) return stillFile;
    return this.payload.thumbOf(ep.video.relativePath);
  }

  private episodeTitle(ep: PosterEpisode): string {
    return this.episodeName(ep) ?? ep.video.name;
  }

  private episodeName(ep: PosterEpisode): string | undefined {
    if (this.seasonDataVersion < 0 || ep.episodeKnown === false) return undefined;
    if (ep.seasonKnown === false && this.detail?.numberOfSeasons !== 1) return undefined;
    return this.seasonEpisodes.get(ep.season)?.get(ep.episode)?.name || undefined;
  }

  private seasonLabel(season: PosterSeason): string {
    const name: string = season.season === 0 ? '特别篇' :
      season.episodes.every((ep: PosterEpisode): boolean => ep.seasonKnown === false) ? '未分季' : `第 ${season.season} 季`;
    return `${name} · 共 ${season.episodes.length} 集`;
  }

  private syncTvStripDataSources(group: PosterGroup): void {
    if (this.isTheatricalTabSelected(group)) {
      this.theatricalDataSource.setItems(this.theatricalMovies(group));
      return;
    }
    const season: PosterSeason | undefined = group.seasons[this.selectedSeasonIndex];
    if (season !== undefined) {
      this.episodeDataSource.setItems(season.episodes);
    } else {
      this.episodeDataSource.setItems([]);
    }
  }

  private selectSeason(index: number): void {
    const p: PosterDetailPayload | undefined = this.payload;
    if (p === undefined) return;
    const maxIndex: number = this.hasTheatricalMovies(p.group) ? p.group.seasons.length : p.group.seasons.length - 1;
    if (index < 0 || index > maxIndex) return;
    if (index !== this.selectedSeasonIndex) {
      this.artSeq += 1;
      if (this.wallPoster !== undefined) {
        this.posterFile = this.wallPoster;
        if (p.backdropMode === 'poster') this.backdropFile = this.wallPoster;
      }
      this.scrollToEpisode(0);
      this.locatedEpisodePath = '';
    }
    this.selectedSeasonIndex = index;
    this.syncTvStripDataSources(p.group);
    this.seasonMenuOpen = false;
    if (this.isTheatricalTabSelected(p.group)) {
      void this.ensureTheatricalMoviesLoaded(p.group);
      void this.refreshArt();
      return;
    }
    const target: PosterSeason = p.group.seasons[index];
    void this.ensureSeasonLoaded(target.season);
    void this.loadSeasonImdbRating(p.match, target.season);
    void this.refreshArt();
  }

  private theatricalImagePath(movie: PosterGroup): string | undefined {
    if (this.theatricalVersion < 0 || this.payload === undefined) return undefined;
    const thumb: string | undefined = this.theatricalThumbs.get(movie.id);
    if (thumb !== undefined) return thumb;
    return movie.video !== undefined ? this.payload.thumbOf(movie.video.relativePath) : undefined;
  }

  private theatricalTitle(movie: PosterGroup): string {
    if (this.theatricalVersion < 0) return movie.title;
    const info: TmdbDetailInfo | undefined = this.theatricalDetails.get(movie.id);
    return info !== undefined && info.title.length > 0 ? info.title : movie.title;
  }

  private theatricalSubtitle(movie: PosterGroup): string {
    if (this.theatricalVersion < 0) return '剧场版';
    const year: number | undefined = this.theatricalDetails.get(movie.id)?.year ?? movie.parsed.year;
    return year !== undefined ? `剧场版 · ${year}` : '剧场版';
  }

  private triggerPrimaryPlay(): void {
    const p: PosterDetailPayload | undefined = this.payload;
    if (p === undefined) return;
    if (p.mediaServer !== undefined) {
      const item: MediaServerItem | undefined = this.msItem;
      if (item === undefined) return;
      if (item.type === 'Series') {
        const idx: number = pickMediaServerPrimaryEpisodeIndex(this.msEpisodes);
        if (idx >= 0) {
          void this.playMediaServerItems(this.msEpisodes, idx);
        }
        return;
      }
      void this.playMediaServerItems([item], 0);
      return;
    }
    if (p.group.kind === 'tv') {
      const action: PrimaryPlayAction | undefined = this.primaryTvAction(p.group);
      if (action === undefined) return;
      const season: PosterSeason | undefined = p.group.seasons[action.seasonIndex];
      if (season === undefined) return;
      this.playEpisode(season.episodes[action.episodeIndex]);
      return;
    }
    if (p.group.video !== undefined) {
      this.playMovie(p.group.video);
    }
  }

  private playEpisode(ep: PosterEpisode, engine?: 'avplayer' | 'mpv'): void {
    const payload: PosterDetailPayload | undefined = this.payload;
    if (payload === undefined || this.openingVideoKey !== '') return;
    const episodes: Array<PosterEpisode> = episodeQueueFor(payload.group.seasons, ep);
    const index: number = episodes.findIndex((candidate: PosterEpisode): boolean => candidate.video.relativePath === ep.video.relativePath);
    if (index < 0) return;
    const work: string = this.displayTitle(payload.group);
    const titles: Array<string> = episodes.map((candidate: PosterEpisode): string =>
      episodePlaybackTitle(work, candidate, this.episodeName(candidate)));
    this.returnFromPlayback = true;
    void this.playDetail(ep.video, (active: () => boolean): Promise<void> => engine !== undefined && payload.onPlaySeasonWith !== undefined
      ? payload.onPlaySeasonWith(episodes, index, engine, active, titles)
      : payload.onPlaySeason(episodes, index, active, titles));
  }

  private playMovie(video: VideoEntry, title?: string, engine?: 'avplayer' | 'mpv'): void {
    const payload: PosterDetailPayload | undefined = this.payload;
    if (payload !== undefined) {
      const label: string = title?.trim() || this.displayTitle(payload.group).trim() || video.name;
      void this.playDetail(video, (active: () => boolean): Promise<void> => engine !== undefined && payload.onPlayMovieWith !== undefined
        ? payload.onPlayMovieWith(video, engine, active, label) : payload.onPlayMovie(video, active, label));
    }
  }

  private async playDetail(video: VideoEntry, play: (active: () => boolean) => Promise<void>): Promise<void> {
    if (this.openingVideoKey !== '') return;
    if (this.payload?.isNetwork === true) this.openingVideoKey = video.relativePath;
    try {
      await play((): boolean => this.alive);
    } finally {
      if (this.alive) this.openingVideoKey = '';
    }
  }

  private primaryIsOpening(group: PosterGroup): boolean {
    if (this.openingVideoKey === '') return false;
    if (group.kind !== 'tv') return this.openingVideoKey === group.video?.relativePath;
    const action: PrimaryPlayAction | undefined = this.primaryTvAction(group);
    return action !== undefined &&
      this.openingVideoKey === group.seasons[action.seasonIndex]?.episodes[action.episodeIndex]?.video.relativePath;
  }

  @Builder
  private seasonDropdownMenu() {
    Menu() {
      if (this.payload !== undefined) {
        ForEach(this.payload.group.seasons.slice(), (season: PosterSeason, index: number) => {
          MenuItem({ content: this.seasonLabel(season) })
            .selected(index === this.selectedSeasonIndex)
            .selectIcon(true)
            .onClick((): void => {
              this.selectSeason(index);
            })
        }, (season: PosterSeason): string => `season-${season.season}`)
        if (this.hasTheatricalMovies(this.payload.group)) {
          MenuItem({ content: this.theatricalLabel(this.payload.group) })
            .selected(this.selectedSeasonIndex === this.payload.group.seasons.length)
            .selectIcon(true)
            .onClick((): void => {
              if (this.payload !== undefined) {
                this.selectSeason(this.payload.group.seasons.length);
              }
            })
        }
      }
    }
  }

  @Builder
  private theatricalMovieCard(movie: PosterGroup) {
    ListItem() {
      LocalCardPressFrame({
        itemKey: movie.id,
        cardWidth: 144,
        isOpening: this.openingVideoKey !== '' && this.openingVideoKey === movie.video?.relativePath,
        onTap: (): void => {
          if (this.payload !== undefined && movie.video !== undefined) {
            if (this.selectMode) {
              this.toggleSelected(movie.video);
            } else {
              this.playMovie(movie.video, this.theatricalTitle(movie));
            }
          }
        }
      }) {
        Stack({ alignContent: Alignment.BottomStart }) {
          if (this.theatricalImagePath(movie) !== undefined) {
            Image(fileUri.getUriFromPath(this.theatricalImagePath(movie) as string))
              .sourceSize({ width: 342, height: 513 })
              .draggable(false)
              .interpolation(ImageInterpolation.High)
              .width('100%')
              .height('100%')
              .objectFit(ImageFit.Cover)
          } else {
            Column() {
              SymbolGlyph($r('sys.symbol.video_fill'))
                .fontSize(28)
                .fontColor([DETAIL_TEXT_SECONDARY])
            }
            .width('100%')
            .height('100%')
            .justifyContent(FlexAlign.Center)
            .alignItems(HorizontalAlign.Center)
          }

          if (this.selectMode && movie.video !== undefined) {
            Column()
              .width('100%')
              .height('100%')
              .backgroundColor(this.isSelected(movie.video.relativePath) ? '#4D2563EB' : '#26000000')
            Row() {
              SymbolGlyph(this.isSelected(movie.video.relativePath)
                ? $r('sys.symbol.checkmark_circle_fill')
                : $r('sys.symbol.circle'))
                .fontSize(24)
                .fontColor([this.isSelected(movie.video.relativePath) ? Tokens.accentOnDark : '#CCFFFFFF'])
            }
            .width('100%')
            .height('100%')
            .justifyContent(FlexAlign.End)
            .alignItems(VerticalAlign.Top)
            .padding(Tokens.space2)
          } else if (movie.video !== undefined && this.isCompleted(movie.video.relativePath)) {
            Row() {
              SymbolGlyph($r('sys.symbol.checkmark_circle_fill'))
                .fontSize(22)
                .fontColor([Tokens.accentOnDark])
            }
            .width('100%')
            .height('100%')
            .justifyContent(FlexAlign.Start)
            .alignItems(VerticalAlign.Top)
            .padding(Tokens.space2)
          } else if (movie.video !== undefined && this.progressRatioOf(movie.video.relativePath) > 0) {
            Stack({ alignContent: Alignment.Start }) {
              Row()
                .width('100%')
                .height(3)
                .backgroundColor(DETAIL_PROGRESS_TRACK)
              Row()
                .width(`${Math.round(this.progressRatioOf(movie.video.relativePath) * 100)}%`)
                .height(3)
                .backgroundColor(Tokens.accentOnDark)
            }
            .width('100%')
            .height(3)
          }
          if (!this.selectMode && movie.video !== undefined) {
            this.cardMoreTrigger(movie.video, (engine: 'avplayer' | 'mpv'): void => {
              if (movie.video !== undefined) this.playMovie(movie.video, this.theatricalTitle(movie), engine);
            })
          }
        }
        .width(144)
        .aspectRatio(2 / 3)
        .backgroundColor(DETAIL_SURFACE)
        .borderRadius(Tokens.radiusM)
        .clip(true)

        Text(this.theatricalSubtitle(movie))
          .fontSize(Tokens.fontCaption)
          .fontWeight(FontWeight.Medium)
          .fontColor(DETAIL_TEXT_SECONDARY)
          .maxLines(1)
          .width(144)

        Text(this.theatricalTitle(movie))
          .fontSize(Tokens.fontBody)
          .fontColor(DETAIL_TEXT)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width(144)
      }
    }
  }

  private async toggleDetailWatched(relativePath: string, watched: boolean): Promise<void> {
    const payload: PosterDetailPayload | undefined = this.payload;
    if (payload?.onToggleWatched === undefined) return;
    await payload.onToggleWatched(relativePath, watched);
    await payload.refreshProgress();
    if (this.alive) this.progressVersion += 1;
  }

  @Builder
  private detailVideoMenu(video: VideoEntry, playWith: (engine: 'avplayer' | 'mpv') => void) {
    Menu() {
      MenuItem({ content: '用 AVPlayer 播放' }).onClick(() => playWith('avplayer'))
      MenuItem({ content: '用 MPV 播放' }).onClick(() => playWith('mpv'))
      if (this.payload?.onToggleWatched !== undefined) {
        if (this.isCompleted(video.relativePath)) {
          MenuItem({ content: '标记为未看' }).onClick(() => { void this.toggleDetailWatched(video.relativePath, false); })
        } else {
          MenuItem({ content: '标记为已看完' }).onClick(() => { void this.toggleDetailWatched(video.relativePath, true); })
        }
      }
    }
  }

  @Builder
  private cardMoreTrigger(video: VideoEntry, playWith: (engine: 'avplayer' | 'mpv') => void) {
    Stack({ alignContent: Alignment.Center }) {
      Stack({ alignContent: Alignment.Center }) {
        SymbolGlyph($r('sys.symbol.dot_grid_1x2')).fontSize(15).fontColor([Color.White])
      }
      .width(30).height(30).borderRadius(15)
      .backgroundColor('#80000000')
    }
    .width(Tokens.touchMin).height(Tokens.touchMin)
    .position({ right: 0, top: 0 })
    .accessibilityText('更多操作')
    .attributeModifier(this.touchFeedback)
    .bindMenu(this.detailVideoMenu(video, playWith), { systemMaterial: immersiveMenuMaterial(this.immersiveMaterialEnabled, this.materialLevel) })
  }

  @Builder
  private episodeCard(ep: PosterEpisode, index: number) {
    ListItem() {
      LocalCardPressFrame({
        itemKey: ep.video.relativePath,
        cardWidth: EPISODE_CARD_WIDTH,
        isOpening: this.openingVideoKey === ep.video.relativePath,
        a11ySelected: this.locatedEpisodePath === ep.video.relativePath,
        onAreaReady: (): void => {
          if (this.pendingEpisodePath === ep.video.relativePath) this.scrollToEpisode(index);
        },
        onTap: (): void => {
          if (this.payload !== undefined) {
            if (this.selectMode) {
              this.toggleSelected(ep.video);
            } else {
              this.playEpisode(ep);
            }
          }
        }
      }) {
        Stack({ alignContent: Alignment.BottomStart }) {
          if (this.episodeImagePath(ep) !== undefined) {
            Image(fileUri.getUriFromPath(this.episodeImagePath(ep) as string))
              .sourceSize({ width: 440, height: 248 })
              .draggable(false)
              .interpolation(ImageInterpolation.High)
              .width('100%')
              .height('100%')
              .objectFit(ImageFit.Cover)
          } else {
            Column() {
              SymbolGlyph($r('sys.symbol.video_fill'))
                .fontSize(28)
                .fontColor([DETAIL_TEXT_SECONDARY])
            }
            .width('100%')
            .height('100%')
            .justifyContent(FlexAlign.Center)
            .alignItems(HorizontalAlign.Center)
          }

          if (this.selectMode) {
            Column()
              .width('100%')
              .height('100%')
              .backgroundColor(this.isSelected(ep.video.relativePath) ? '#4D2563EB' : '#26000000')
            Row() {
              SymbolGlyph(this.isSelected(ep.video.relativePath)
                ? $r('sys.symbol.checkmark_circle_fill')
                : $r('sys.symbol.circle'))
                .fontSize(24)
                .fontColor([this.isSelected(ep.video.relativePath) ? Tokens.accentOnDark : '#CCFFFFFF'])
            }
            .width('100%')
            .height('100%')
            .justifyContent(FlexAlign.End)
            .alignItems(VerticalAlign.Top)
            .padding(Tokens.space2)
          } else if (this.isCompleted(ep.video.relativePath)) {
            Row() {
              SymbolGlyph($r('sys.symbol.checkmark_circle_fill'))
                .fontSize(22)
                .fontColor([Tokens.accentOnDark])
            }
            .width('100%')
            .height('100%')
            .justifyContent(FlexAlign.Start)
            .alignItems(VerticalAlign.Top)
            .padding(Tokens.space2)
          } else if (this.progressRatioOf(ep.video.relativePath) > 0) {
            Stack({ alignContent: Alignment.Start }) {
              Row()
                .width('100%')
                .height(3)
                .backgroundColor(DETAIL_PROGRESS_TRACK)
              Row()
                .width(`${Math.round(this.progressRatioOf(ep.video.relativePath) * 100)}%`)
                .height(3)
                .backgroundColor(Tokens.accentOnDark)
            }
            .width('100%')
            .height(3)
          }
          if (!this.selectMode && (this.movieDurationMs(ep.video) ?? 0) > 0) {
            Row() {
              Text(formatPlaybackTime(this.movieDurationMs(ep.video) ?? 0))
                .fontSize(11)
                .fontWeight(FontWeight.Medium)
                .fontColor(Color.White)
                .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                .borderRadius(6)
                .backgroundColor('#AA000000')
            }
            .width('100%')
            .justifyContent(FlexAlign.End)
            .padding({ right: Tokens.space2, bottom: this.progressRatioOf(ep.video.relativePath) > 0 ? 7 : Tokens.space2 })
            .hitTestBehavior(HitTestMode.None)
          }
          if (!this.selectMode) {
            this.cardMoreTrigger(ep.video, (engine: 'avplayer' | 'mpv'): void => {
              this.playEpisode(ep, engine);
            })
          }
        }
        .width(EPISODE_CARD_WIDTH)
        .aspectRatio(16 / 9)
        .backgroundColor(DETAIL_SURFACE)
        .borderRadius(Tokens.radiusM)
        .clip(true)

        Text(playbackEpisodeCode(ep))
          .fontSize(Tokens.fontCaption)
          .fontWeight(FontWeight.Medium)
          .fontColor(DETAIL_TEXT_SECONDARY)
          .maxLines(1)
          .width(EPISODE_CARD_WIDTH)

        Text(this.episodeTitle(ep))
          .fontSize(Tokens.fontBody)
          .fontColor(this.locatedEpisodePath === ep.video.relativePath ? Tokens.accentOnDark : DETAIL_TEXT)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width(EPISODE_CARD_WIDTH)
      }
    }
  }

  private wideHero(): boolean {
    return this.heroWidthVp >= 720;
  }

  private heroHeight(): number {
    if (this.backdropFile === undefined) return 288;
    return this.wideHero() ? 376 : 328;
  }

  @Builder
  private detailBackdrop() {
    Stack({ alignContent: Alignment.TopStart }) {
      if (this.backdropFile !== undefined) {
        ForEach([this.backdropFile as string], (file: string) => {
          Image(fileUri.getUriFromPath(file))
            .sourceSize(this.backdropBlurred ? { width: 320, height: 180 } : { width: 1280, height: 720 })
            .draggable(false)
            .interpolation(ImageInterpolation.High)
            .width('100%')
            .height('100%')
            .objectFit(ImageFit.Cover)
            .scale({ x: this.backdropBlurred ? 1.12 : 1, y: this.backdropBlurred ? 1.12 : 1 })
            .blur(this.backdropBlurred ? (this.isPosterBackdrop() ? 48 : 22) : 0)
            .transition(TransitionEffect.OPACITY.animation({ duration: Motion.fadeNormal, curve: Curve.EaseOut }))
            .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
        }, (file: string): string => file)

        if (!this.narrow()) {
          Column()
            .width('100%')
            .height('100%')
            .linearGradient({
              direction: GradientDirection.Right,
              colors: [['#D90B0F17', 0], ['#8C0B0F17', 0.43], ['#000B0F17', 0.9]]
            })
            .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
        }
      }

      Column()
        .width('100%')
        .height('100%')
        .linearGradient({
          direction: GradientDirection.Bottom,
          colors: this.backdropFile === undefined ? [['#1E2738', 0], [DETAIL_BG, 0.55], [DETAIL_BG, 1]]
            : [['#8C0B0F17', 0], [!this.narrow() ? '#260B0F17' : '#8C0B0F17', 0.24],
              ['#AA0B0F17', 0.62], ['#F20B0F17', 1]]
        })
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
    }
    .width('100%')
    .height('100%')
    .clip(true)
    .renderGroup(true)
    .hitTestBehavior(HitTestMode.None)
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }

  private metaYear(group: PosterGroup): string {
    const year: number | undefined = this.detail?.year ?? group.parsed.year;
    return year === undefined ? '' : String(year);
  }

  private metaGenres(): string {
    if (this.detail === undefined || this.detail.genres.length === 0) return '';
    return this.detail.genres.slice(0, 3).join(' / ');
  }

  @Builder
  private metaChip(label: string) {
    Text(label)
      .fontSize(Tokens.fontCaption)
      .fontWeight(FontWeight.Medium)
      .fontColor(DETAIL_TEXT)
      .maxLines(1)
      .padding({ left: Tokens.space3, right: Tokens.space3, top: 4, bottom: 4 })
      .backgroundColor(DETAIL_CHIP_BG)
      .borderRadius(Tokens.radiusL)
      .margin({ right: Tokens.space2, bottom: Tokens.space2 })
  }

  @Builder
  private posterImage(group: PosterGroup) {
    Stack() {
      if (this.posterFile !== undefined) {
        Image(fileUri.getUriFromPath(this.posterFile))
          .sourceSize({ width: 500, height: 750 })
          .draggable(false)
          .interpolation(ImageInterpolation.High)
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Cover)
          .borderRadius(Tokens.radiusM).clip(true)
          .sharedTransition(`poster-${group.id}`, { duration: 360, curve: Curve.Friction })
      }
    }
    .width(group.kind === 'movie' ? 140 : (this.narrow() ? 132 : 168))
    .aspectRatio(2 / 3)
    .backgroundColor(DETAIL_SURFACE)
    .borderRadius(Tokens.radiusM)
    .clip(true)
    .flexShrink(0)
    .onAreaChange((_old: Area, area: Area): void => {
      const h: number = Number(area.height);
      if (Number.isFinite(h) && h > 0 && Math.abs(h - this.heroPosterHeightVp) >= 1) {
        this.pendingHeroPosterHeightVp = h;
        this.scheduleHeroMeasureCommit();
      }
    })
  }

  private measureOverviewHeightVp(text: string): number {
    if (this.overviewWidth <= 0) return 0;
    const context = this.getUIContext();
    const size = context.getMeasureUtils().measureTextSize({
      textContent: text, fontSize: Tokens.fontBody, lineHeight: OVERVIEW_LINE_HEIGHT_VP, constraintWidth: this.overviewWidth
    });
    return context.px2vp(Number(size.height));
  }

  private overviewCollapsedLines(text: string, group: PosterGroup): number {
    if (this.narrow()) return 3;
    const posterH: number = this.heroPosterHeightVp > 0
      ? this.heroPosterHeightVp
      : (group.kind === 'movie' ? 210 : 252);
    const headerH: number = this.heroHeaderHeightVp > 0 ? this.heroHeaderHeightVp : 156;
    const availableVp: number = posterH - headerH - OVERVIEW_GAP_VP;
    const fitLines: number = Math.max(2, Math.floor(availableVp / OVERVIEW_LINE_HEIGHT_VP));
    if (this.overviewWidth <= 0) {
      return fitLines;
    }
    if (this.measureOverviewHeightVp(text) <= fitLines * OVERVIEW_LINE_HEIGHT_VP + 0.5) {
      return fitLines;
    }
    return Math.max(2, Math.floor((availableVp - OVERVIEW_TOGGLE_HEIGHT_VP - OVERVIEW_TOGGLE_MARGIN_TOP_VP) / OVERVIEW_LINE_HEIGHT_VP));
  }

  private overviewOverflows(text: string, group: PosterGroup): boolean {
    if (this.overviewWidth <= 0) return false;
    const maxLines: number = this.overviewCollapsedLines(text, group);
    return this.measureOverviewHeightVp(text) > maxLines * OVERVIEW_LINE_HEIGHT_VP + 0.5;
  }

  @Builder
  private heroText(group: PosterGroup) {
      Column({ space: Tokens.space2 }) {
        Column({ space: Tokens.space2 }) {
          Text(this.displayTitle(group))
          .fontSize(this.narrow() ? 26 : 36)
          .fontWeight(FontWeight.Bold)
          .fontColor(DETAIL_TEXT)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')

        Flex({ wrap: FlexWrap.Wrap }) {
          if (this.metaYear(group).length > 0) {
            this.metaChip(this.metaYear(group))
          }
          if (this.metaGenres().length > 0) {
            this.metaChip(this.metaGenres())
          }
          ForEach(this.ratingEntries(), (entry: RatingEntry) => {
            Row({ space: Tokens.space1 }) {
              SymbolGlyph($r('sys.symbol.star_fill'))
                .fontSize(14)
                .fontColor([entry.color])
              Text(`${entry.label} ${entry.display}`)
                .fontSize(Tokens.fontCaption)
                .fontWeight(FontWeight.Medium)
                .fontColor(DETAIL_TEXT)
            }
            .padding({ left: Tokens.space3, right: Tokens.space3, top: 4, bottom: 4 })
            .backgroundColor(DETAIL_CHIP_BG)
            .borderRadius(Tokens.radiusL)
            .margin({ right: Tokens.space2, bottom: Tokens.space2 })
          }, (entry: RatingEntry): string => `${entry.source}:${entry.display}`)
        }
        .width('100%')

        if (this.isMediaServer() && this.msItem !== undefined) {
          Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(Tokens.space2), cross: LengthMetrics.vp(Tokens.space2) } }) {
            Button() {
              Row({ space: Tokens.space2 }) {
                if (this.msItem.type === 'Series' && this.msEpisodesLoading && this.msEpisodes.length === 0) {
                  LoadingProgress()
                    .width(16)
                    .height(16)
                    .color(Color.White)
                } else {
                  SymbolGlyph($r('sys.symbol.play_fill'))
                    .fontSize(16)
                    .fontColor([Color.White])
                }
                Text(this.msPrimaryButtonLabel())
                  .fontSize(Tokens.fontTitle)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(Color.White)
              }
              .padding({ left: Tokens.space5, right: Tokens.space5 })
            }
            .attributeModifier(this.touchFeedback)
            .height(Tokens.touchMin)
            .backgroundColor(Tokens.accentFill)
            .borderRadius(Tokens.radiusM)
            .enabled(!(this.msItem.type === 'Series' && this.msEpisodes.length === 0))
            .opacity(this.openingVideoKey !== '' ? 0.55 : 1)
            .onClick((): void => {
              this.triggerPrimaryPlay();
            })

            Button() {
              Row({ space: Tokens.space1 }) {
                if (this.msActionBusy) {
                  LoadingProgress()
                    .width(16)
                    .height(16)
                    .color(DETAIL_TEXT)
                } else {
                  SymbolGlyph(this.msItem.userData.played
                    ? $r('sys.symbol.checkmark_circle_fill')
                    : $r('sys.symbol.circle'))
                    .fontSize(16)
                    .fontColor([DETAIL_TEXT])
                }
                Text(this.msItem.userData.played ? '标记未看' : '标记已看')
                  .fontSize(Tokens.fontBody)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(DETAIL_TEXT)
              }
              .padding({ left: Tokens.space4, right: Tokens.space4 })
            }
            .attributeModifier(this.touchFeedback)
            .height(Tokens.touchMin)
            .backgroundColor(DETAIL_CHIP_BG)
            .borderRadius(Tokens.radiusM)
            .enabled(!this.msActionBusy)
            .onClick((): void => {
              if (this.msItem !== undefined) {
                void this.toggleMediaServerPlayed(this.msItem.id, !this.msItem.userData.played);
              }
            })

            Button() {
              Row({ space: Tokens.space1 }) {
                Text(`画质 · ${getMediaServerQualityPreset(this.msQuality).shortLabel}`)
                  .fontSize(Tokens.fontBody)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(DETAIL_TEXT)
                SymbolGlyph($r('sys.symbol.chevron_down'))
                  .fontSize(14)
                  .fontColor([DETAIL_TEXT_SECONDARY])
              }
              .padding({ left: Tokens.space4, right: Tokens.space3 })
            }
            .attributeModifier(this.touchFeedback)
            .height(Tokens.touchMin)
            .backgroundColor(DETAIL_CHIP_BG)
            .borderRadius(Tokens.radiusM)
            .accessibilityText('选择画质')
            .bindMenu(this.msQualityMenu(), { systemMaterial: immersiveMenuMaterial(this.immersiveMaterialEnabled, this.materialLevel) })

            if (this.msItem.type !== 'Series') {
              Button() {
                SymbolGlyph($r('sys.symbol.dot_grid_1x2'))
                  .fontSize(16)
                  .fontColor([DETAIL_TEXT])
              }
              .attributeModifier(this.touchFeedback)
              .width(Tokens.touchMin)
              .height(Tokens.touchMin)
              .padding(0)
              .backgroundColor(DETAIL_CHIP_BG)
              .borderRadius(Tokens.radiusM)
              .accessibilityText('更多播放选项')
              .bindMenu(this.msItemMenu(this.msItem, (engine: 'avplayer' | 'mpv'): void => {
                if (this.msItem !== undefined) {
                  void this.playMediaServerItems([this.msItem], 0, engine);
                }
              }), { systemMaterial: immersiveMenuMaterial(this.immersiveMaterialEnabled, this.materialLevel) })
            }
          }
          .width('100%')
          .margin({ bottom: Tokens.space2 })
        } else if (group.kind === 'tv' && this.primaryTvAction(group) !== undefined) {
          Button() {
            Row({ space: Tokens.space2 }) {
              SymbolGlyph($r('sys.symbol.play_fill'))
                .fontSize(16)
                .fontColor([Color.White])
              Text((this.primaryTvAction(group) as PrimaryPlayAction).label)
                .fontSize(Tokens.fontTitle)
                .fontWeight(FontWeight.Medium)
                .fontColor(Color.White)
            }
            .padding({ left: Tokens.space5, right: Tokens.space5 })
          }
          .attributeModifier(this.touchFeedback)
          .height(Tokens.touchMin)
          .backgroundColor(Tokens.accentFill)
          .borderRadius(Tokens.radiusM)
          .opacity(this.primaryIsOpening(group) ? 0.55 : 1)
          .margin({ bottom: Tokens.space2 })
          .onClick((): void => {
            this.triggerPrimaryPlay();
          })
        } else if (group.kind !== 'tv' && group.video !== undefined) {
          Button() {
            Row({ space: Tokens.space2 }) {
              SymbolGlyph($r('sys.symbol.play_fill'))
                .fontSize(16)
                .fontColor([Color.White])
              Text(this.moviePlayLabel(group.video))
                .fontSize(Tokens.fontTitle)
                .fontWeight(FontWeight.Medium)
                .fontColor(Color.White)
            }
            .padding({ left: Tokens.space5, right: Tokens.space5 })
          }
          .attributeModifier(this.touchFeedback)
          .height(Tokens.touchMin)
          .backgroundColor(Tokens.accentFill)
          .borderRadius(Tokens.radiusM)
          .opacity(this.primaryIsOpening(group) ? 0.55 : 1)
          .margin({ bottom: Tokens.space2 })
          .onClick((): void => {
            this.triggerPrimaryPlay();
          })
        }
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .onAreaChange((_old: Area, area: Area): void => {
          const h: number = Number(area.height);
          if (Number.isFinite(h) && h > 0 && Math.abs(h - this.heroHeaderHeightVp) >= 1) {
            this.pendingHeroHeaderHeightVp = h;
            this.scheduleHeroMeasureCommit();
          }
        })
        if (this.detail !== undefined && this.detail.overview.length > 0) {
          Column({ space: 0 }) {
            Text(this.detail.overview)
              .fontSize(Tokens.fontBody)
              .fontColor(DETAIL_TEXT_SECONDARY)
              .lineHeight(OVERVIEW_LINE_HEIGHT_VP)
              .maxLines(this.overviewExpanded ? 999 : this.overviewCollapsedLines(this.detail.overview, group))
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
              .constraintSize({ maxWidth: 920 })
              .margin({ top: Tokens.space1 })
              .onAreaChange((_old: Area, area: Area): void => {
                const w: number = Number(area.width);
                if (Number.isFinite(w) && w > 0 && Math.abs(w - this.overviewWidth) >= 1) {
                  this.pendingOverviewWidth = w;
                  this.scheduleHeroMeasureCommit();
                }
              })
            if (this.overviewExpanded || this.overviewOverflows(this.detail.overview, group)) {
              Button(this.overviewExpanded ? '收起' : '展开')
                .attributeModifier(this.touchFeedback)
                .height(OVERVIEW_TOGGLE_HEIGHT_VP)
                .padding({ left: 0, right: Tokens.space3, top: 2, bottom: 2 })
                .margin({ top: OVERVIEW_TOGGLE_MARGIN_TOP_VP })
                .fontSize(Tokens.fontCaption)
                .fontColor(Tokens.accentOnDark)
                .backgroundColor(Color.Transparent)
                .onClick((): void => {
                  this.getUIContext().animateTo({ curve: Motion.springList }, () => { this.overviewExpanded = !this.overviewExpanded; });
                })
            }
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }
      }
    .width('100%')
    .layoutWeight(this.narrow() ? 0 : 1)
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  private heroSection(group: PosterGroup) {
    Stack({ alignContent: Alignment.TopStart }) {
      if (this.narrow()) {
        Column({ space: Tokens.space4 }) {
          if (this.posterFile !== undefined) {
            this.posterImage(group)
          }
          this.heroText(group)
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .padding({ left: Tokens.space6, right: Tokens.space6, top: this.topInsetVp + 72, bottom: Tokens.space6 })
      } else {
        Row({ space: Tokens.space6 }) {
          if (this.posterFile !== undefined) {
            this.posterImage(group)
          }
          this.heroText(group)
        }
        .width('100%')
        .alignItems(VerticalAlign.Top)
        .padding({ left: Tokens.space6, right: Tokens.space6, top: this.topInsetVp + 96, bottom: Tokens.space6 })
      }

    }
    .width('100%')
    .constraintSize({ minHeight: this.heroHeight() })
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP])
  }

  private hasSeasonChoices(group: PosterGroup): boolean {
    return group.seasons.length + (this.hasTheatricalMovies(group) ? 1 : 0) > 1;
  }

  private showEpisodes(group: PosterGroup): void {
    const action = this.primaryTvAction(group);
    this.sheetSeason = action?.seasonIndex ?? 0;
    const index = action?.episodeIndex ?? 0;
    this.sheetStart = Math.floor(index / EPISODE_PAGE_SIZE) * EPISODE_PAGE_SIZE;
    this.sheetFocus = index - this.sheetStart;
    this.locatedEpisodePath = group.seasons[this.sheetSeason].episodes[index].video.relativePath;
    this.allEpisodesOpen = true;
  }

  private chooseEpisodePage(season: number, start: number): void {
    this.sheetSeason = season;
    this.sheetStart = start;
    this.sheetFocus = 0;
    this.sheetScroller.scrollEdge(Edge.Top);
  }

  @Builder
  private sheetSeasonMenu(group: PosterGroup) {
    Menu() {
      ForEach(group.seasons.slice(), (season: PosterSeason, index: number) => {
        MenuItem({ content: this.seasonLabel(season) }).selected(this.sheetSeason === index)
          .onClick((): void => this.chooseEpisodePage(index, 0))
      }, (season: PosterSeason): string => String(season.season))
    }
  }

  @Builder
  private sheetRangeMenu(season: PosterSeason) {
    Menu() {
      ForEach(episodePageStarts(season), (start: number) => {
        MenuItem({ content: episodePageLabel(season, start) }).selected(start === this.sheetStart)
          .onClick((): void => this.chooseEpisodePage(this.sheetSeason, start))
      }, (start: number): string => String(start))
    }
  }

  @Builder
  private allEpisodesSheet(group: PosterGroup) {
    Column({ space: Tokens.space3 }) {
      Row() {
        Text('全部剧集').fontSize(Tokens.fontTitle).fontWeight(FontWeight.Medium).fontColor(DETAIL_TEXT)
          .layoutWeight(1)
        DialogCloseButton({
          darkGlass: true, a11yLabel: '关闭全部剧集', onClose: (): void => { this.allEpisodesOpen = false; }
        })
      }.width('100%')
      Row({ space: Tokens.space2 }) {
        if (group.seasons.length > 1) {
          Button(this.seasonLabel(group.seasons[this.sheetSeason])).height(Tokens.touchMin)
            .attributeModifier(this.touchFeedback)
            .backgroundColor(DETAIL_CARD_BG).fontColor(DETAIL_TEXT).layoutWeight(1)
            .bindMenu(this.sheetSeasonMenu(group), { systemMaterial: immersiveMenuMaterial(this.immersiveMaterialEnabled, this.materialLevel) })
        } else {
          Text(this.seasonLabel(group.seasons[this.sheetSeason])).fontSize(Tokens.fontCaption)
            .fontColor(DETAIL_TEXT_SECONDARY).layoutWeight(1)
        }
        if (group.seasons[this.sheetSeason].episodes.length > EPISODE_PAGE_SIZE) {
          Button(episodePageLabel(group.seasons[this.sheetSeason], this.sheetStart)).height(Tokens.touchMin)
            .attributeModifier(this.touchFeedback)
            .backgroundColor(DETAIL_CARD_BG).fontColor(DETAIL_TEXT)
            .bindMenu(this.sheetRangeMenu(group.seasons[this.sheetSeason]), { systemMaterial: immersiveMenuMaterial(this.immersiveMaterialEnabled, this.materialLevel) })
        }
      }.width('100%')
      Scroll(this.sheetScroller) {
        GridRow({
          columns: { xs: 1, sm: 2, md: 3 },
          gutter: { x: Tokens.space2, y: Tokens.space2 },
          breakpoints: { value: ['320vp', '560vp'], reference: BreakpointsReference.ComponentSize }
        }) {
          ForEach(group.seasons[this.sheetSeason].episodes.slice(this.sheetStart, this.sheetStart + EPISODE_PAGE_SIZE), (ep: PosterEpisode) => {
            GridCol() {
              Button({ type: ButtonType.Normal }) {
                Column({ space: Tokens.space1 }) {
                  Row({ space: Tokens.space1 }) {
                    Text(playbackEpisodeCode(ep) || '播放')
                      .fontSize(Tokens.fontBody).fontWeight(FontWeight.Medium).fontColor(DETAIL_TEXT)
                    if (this.isCompleted(ep.video.relativePath)) {
                      SymbolGlyph($r('sys.symbol.checkmark_circle_fill')).fontSize(16).fontColor([DETAIL_TEXT])
                    }
                  }
                  Text(this.episodeTitle(ep)).fontSize(Tokens.fontCaption)
                    .fontColor(this.locatedEpisodePath === ep.video.relativePath ? DETAIL_TEXT : DETAIL_TEXT_SECONDARY)
                    .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
                  if (this.movieProgressLabel(ep.video) !== undefined) {
                    Text(this.movieProgressLabel(ep.video) as string).fontSize(Tokens.fontCaption).fontColor(DETAIL_TEXT)
                      .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                  }
                }.width('100%').alignItems(HorizontalAlign.Start)
              }
              .attributeModifier(this.touchFeedback)
              .width('100%').height(SHEET_CARD_HEIGHT).borderRadius(Tokens.radiusM)
              .padding({ left: Tokens.space3, right: Tokens.space3 })
              .backgroundColor(this.locatedEpisodePath === ep.video.relativePath ? Tokens.accentFill : DETAIL_CARD_BG)
              .accessibilitySelected(this.locatedEpisodePath === ep.video.relativePath)
              .accessibilityText('播放 ' + playbackEpisodeCode(ep) + ' ' + this.episodeTitle(ep) + ' ' + (this.movieProgressLabel(ep.video) ?? ''))
              .onClick((): void => {
                this.allEpisodesOpen = false;
                this.playEpisode(ep);
              })
            }
          }, (ep: PosterEpisode): string => ep.video.relativePath)
        }.width('100%')
        .onAreaChange((_old: Area, area: Area): void => {
          if (this.sheetFocus <= 0 || Number(area.height) <= 0) return;
          const columns = Number(area.width) < 320 ? 1 : Number(area.width) < 560 ? 2 : 3;
          this.sheetScroller.scrollTo({ xOffset: 0, yOffset: Math.floor(this.sheetFocus / columns) * (SHEET_CARD_HEIGHT + Tokens.space2), animation: false });
          this.sheetFocus = 0;
        })
      }.width('100%').layoutWeight(1).scrollBar(BarState.Auto).align(Alignment.Top)
    }
    .width('100%').height('100%').alignItems(HorizontalAlign.Start)
    .padding({ top: Tokens.space2, left: Tokens.space5, right: Tokens.space5, bottom: Tokens.space5 + this.bottomInsetVp })
  }

  @Builder
  private tvSeasonSection(group: PosterGroup) {
    if (group.seasons.length > 0 || this.hasTheatricalMovies(group)) {
      Column({ space: Tokens.space4 }) {
        Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.SpaceBetween, alignItems: ItemAlign.Center }) {
          Row({ space: Tokens.space2 }) {
            Text(this.selectedTabLabel(group))
              .fontSize(Tokens.fontTitle)
              .fontWeight(FontWeight.Medium)
              .fontColor(Tokens.accentOnDark)
            if (this.hasSeasonChoices(group)) {
              SymbolGlyph($r('sys.symbol.chevron_down'))
                .fontSize(14)
                .fontColor([DETAIL_TEXT_SECONDARY])
            }
          }
          .constraintSize({ minHeight: Tokens.touchMin })
          .padding({ left: Tokens.space3, right: Tokens.space3 })
          .backgroundColor(DETAIL_SURFACE)
          .borderRadius(Tokens.radiusM)
          .alignItems(VerticalAlign.Center)
          .attributeModifier(this.touchFeedback)
          .bindMenu(this.hasSeasonChoices(group) && this.seasonMenuOpen, this.seasonDropdownMenu, {
            placement: Placement.BottomLeft,
            systemMaterial: immersiveMenuMaterial(this.immersiveMaterialEnabled, this.materialLevel),
            onDisappear: (): void => {
              this.seasonMenuOpen = false;
            }
          })
          .onClick((): void => {
            if (this.hasSeasonChoices(group)) this.seasonMenuOpen = true;
          })

          if (!this.selectMode) {
            Row({ space: Tokens.space2 }) {
              if (group.seasons.length > 0) {
                Button('全部剧集')
                  .attributeModifier(this.touchFeedback)
                  .height(Tokens.touchMin).fontSize(Tokens.fontCaption).fontColor(DETAIL_TEXT)
                  .backgroundColor(DETAIL_SURFACE).borderRadius(Tokens.radiusM)
                  .onClick((): void => this.showEpisodes(group))
                  .bindSheet(this.allEpisodesOpen, this.allEpisodesSheet(group), {
                    height: '70%', width: Math.min(720, this.heroWidthVp), showClose: false,
                    preferType: this.narrow() ? SheetType.BOTTOM : SheetType.CENTER, backgroundColor: DETAIL_BG,
                    onDisappear: (): void => { this.allEpisodesOpen = false; }
                  })
              }

              if (this.canCopyToLocal()) {
                Button() {
                  Row({ space: Tokens.space1 }) {
                    if (this.copyBusy) {
                      LoadingProgress()
                        .width(16)
                        .height(16)
                        .color(DETAIL_TEXT)
                    } else {
                      SymbolGlyph($r('sys.symbol.arrow_down_to_line_circle_fill'))
                        .fontSize(16)
                        .fontColor([DETAIL_TEXT])
                    }
                    Text('选择复制')
                      .fontSize(Tokens.fontCaption)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(DETAIL_TEXT)
                  }
                  .padding({ left: Tokens.space3, right: Tokens.space3 })
                }
                .attributeModifier(this.touchFeedback)
                .height(Tokens.touchMin)
                .backgroundColor(DETAIL_SURFACE)
                .borderRadius(Tokens.radiusM)
                .enabled(!this.copyBusy)
                .onClick((): void => { this.enterSelectMode(); })
              }
            }
          } else if (this.canCopyToLocal()) {
            Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.End, space: { main: LengthMetrics.vp(Tokens.space2), cross: LengthMetrics.vp(Tokens.space2) } }) {
              Button(this.isAllCurrentTabSelected(group) ? '取消全选' : '全选本页')
                .attributeModifier(this.touchFeedback)
                .height(Tokens.touchMin)
                .fontSize(Tokens.fontCaption)
                .fontColor(DETAIL_TEXT)
                .backgroundColor(DETAIL_SURFACE)
                .borderRadius(Tokens.radiusM)
                .padding({ left: Tokens.space3, right: Tokens.space3 })
                .onClick((): void => { this.toggleSelectAllCurrentTab(group); })
              Button() {
                Row({ space: Tokens.space1 }) {
                  if (this.copyBusy) {
                    LoadingProgress()
                      .width(16)
                      .height(16)
                      .color(Color.White)
                  }
                  Text(this.selectedCount > 0 ? `复制到本地 (${this.selectedCount})` : '复制到本地')
                    .fontSize(Tokens.fontCaption)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(Color.White)
                }
              }
                .attributeModifier(this.touchFeedback)
                .height(Tokens.touchMin)
                .backgroundColor(this.selectedCount > 0 ? Tokens.accentFill : DETAIL_SURFACE)
                .borderRadius(Tokens.radiusM)
                .padding({ left: Tokens.space3, right: Tokens.space3 })
                .enabled(this.selectedCount > 0 && !this.copyBusy)
                .onClick((): void => {
                  this.openCopyTargetPicker(Array.from(this.selectedVideos.values()));
                })
              Button('取消')
                .attributeModifier(this.touchFeedback)
                .height(Tokens.touchMin)
                .fontSize(Tokens.fontCaption)
                .fontColor(DETAIL_TEXT_SECONDARY)
                .backgroundColor(DETAIL_SURFACE)
                .borderRadius(Tokens.radiusM)
                .padding({ left: Tokens.space3, right: Tokens.space3 })
                .onClick((): void => { this.exitSelectMode(); })
            }
            .width(this.narrow() ? '100%' : 'auto')
            .transition(TransitionEffect.OPACITY.animation({ duration: Motion.fadeFast, curve: Curve.EaseOut }))
          }
        }
        .width('100%')
        .padding({ left: Tokens.space6, right: Tokens.space6 })

        if (this.isTheatricalTabSelected(group)) {
          List({ scroller: this.episodeScroller, space: Tokens.space4 }) {
            LazyForEach(
              this.theatricalDataSource,
              (movie: PosterGroup) => {
                this.theatricalMovieCard(movie)
              },
              (movie: PosterGroup): string => movie.id
            )
          }
          .listDirection(Axis.Horizontal)
          .cachedCount(3)
          .contentStartOffset(Tokens.space6)
          .contentEndOffset(Tokens.space6)
          .padding({ bottom: Tokens.space6 })
          .scrollBar(BarState.Off)
          .width('100%')
          .height(320)
        } else if (group.seasons[this.selectedSeasonIndex] !== undefined) {
          List({ scroller: this.episodeScroller, space: Tokens.space4 }) {
            LazyForEach(
              this.episodeDataSource,
              (ep: PosterEpisode, index: number) => {
                this.episodeCard(ep, index)
              },
              (ep: PosterEpisode, _index: number): string => ep.video.relativePath
            )
          }
          .listDirection(Axis.Horizontal)
          .cachedCount(3)
          .contentStartOffset(Tokens.space6)
          .contentEndOffset(Tokens.space6)
          .padding({ bottom: Tokens.space6 })
          .scrollBar(BarState.Off)
          .width('100%')
          .height(212)
        }
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
  }

  @Builder
  private msQualityMenu() {
    Menu() {
      ForEach(MEDIA_SERVER_QUALITY_PRESETS.slice(), (preset: MediaServerQualityPreset) => {
        MenuItem({ content: preset.label })
          .selected(this.msQuality === preset.id)
          .selectIcon(true)
          .onClick((): void => {
            this.msQuality = preset.id;
          })
      }, (preset: MediaServerQualityPreset): string => preset.id)
    }
  }

  @Builder
  private msItemMenu(item: MediaServerItem, playWith: (engine: 'avplayer' | 'mpv') => void) {
    Menu() {
      MenuItem({ content: '用 AVPlayer 播放' }).onClick((): void => playWith('avplayer'))
      MenuItem({ content: '用 MPV 播放' }).onClick((): void => playWith('mpv'))
      if (this.canCopyToLocal()) {
        MenuItem({ content: '复制到本地' }).onClick((): void => {
          this.openMsCopyTargetPicker([item]);
        })
      }
      if (item.userData.played) {
        MenuItem({ content: '标记为未看' }).onClick((): void => {
          void this.toggleMediaServerPlayed(item.id, false);
        })
      } else {
        MenuItem({ content: '标记为已看完' }).onClick((): void => {
          void this.toggleMediaServerPlayed(item.id, true);
        })
      }
    }
  }

  @Builder
  private msSeasonDropdownMenu() {
    Menu() {
      ForEach(this.msSeasons.slice(), (season: MediaServerItem, index: number) => {
        MenuItem({ content: this.msSeasonLabel(season) })
          .selected(index === this.msSelectedSeasonIndex)
          .selectIcon(true)
          .onClick((): void => {
            this.msSelectSeason(index);
          })
      }, (season: MediaServerItem): string => season.id)
    }
  }

  @Builder
  private msSeasonSection() {
    if (this.msSeasons.length > 0 || this.msEpisodesLoading) {
      Column({ space: Tokens.space4 }) {
        if (this.msSeasons.length > 0) {
          Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.SpaceBetween, alignItems: ItemAlign.Center }) {
            Row({ space: Tokens.space2 }) {
              Text(this.msSeasonLabel(this.msSeasons[Math.min(this.msSelectedSeasonIndex, this.msSeasons.length - 1)]))
                .fontSize(Tokens.fontTitle)
                .fontWeight(FontWeight.Medium)
                .fontColor(Tokens.accentOnDark)
              if (this.msSeasons.length > 1) {
                SymbolGlyph($r('sys.symbol.chevron_down'))
                  .fontSize(14)
                  .fontColor([DETAIL_TEXT_SECONDARY])
              }
            }
            .constraintSize({ minHeight: Tokens.touchMin })
            .padding({ left: Tokens.space3, right: Tokens.space3 })
            .backgroundColor(DETAIL_SURFACE)
            .borderRadius(Tokens.radiusM)
            .alignItems(VerticalAlign.Center)
            .attributeModifier(this.touchFeedback)
            .bindMenu(this.msSeasons.length > 1 && this.seasonMenuOpen, this.msSeasonDropdownMenu, {
              placement: Placement.BottomLeft,
              systemMaterial: immersiveMenuMaterial(this.immersiveMaterialEnabled, this.materialLevel),
              onDisappear: (): void => {
                this.seasonMenuOpen = false;
              }
            })
            .onClick((): void => {
              if (this.msSeasons.length > 1) this.seasonMenuOpen = true;
            })

            if (!this.selectMode && this.canCopyToLocal() && this.msEpisodes.length > 0) {
              Button() {
                Row({ space: Tokens.space1 }) {
                  if (this.copyBusy) {
                    LoadingProgress()
                      .width(16)
                      .height(16)
                      .color(DETAIL_TEXT)
                  } else {
                    SymbolGlyph($r('sys.symbol.arrow_down_to_line_circle_fill'))
                      .fontSize(16)
                      .fontColor([DETAIL_TEXT])
                  }
                  Text('选择复制')
                    .fontSize(Tokens.fontCaption)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(DETAIL_TEXT)
                }
                .padding({ left: Tokens.space3, right: Tokens.space3 })
              }
              .attributeModifier(this.touchFeedback)
              .height(Tokens.touchMin)
              .backgroundColor(DETAIL_SURFACE)
              .borderRadius(Tokens.radiusM)
              .enabled(!this.copyBusy)
              .onClick((): void => { this.enterSelectMode(); })
            } else if (this.selectMode && this.canCopyToLocal()) {
              Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.End, space: { main: LengthMetrics.vp(Tokens.space2), cross: LengthMetrics.vp(Tokens.space2) } }) {
                Button(this.isAllMsEpisodesSelected() ? '取消全选' : '全选本页')
                  .attributeModifier(this.touchFeedback)
                  .height(Tokens.touchMin)
                  .fontSize(Tokens.fontCaption)
                  .fontColor(DETAIL_TEXT)
                  .backgroundColor(DETAIL_SURFACE)
                  .borderRadius(Tokens.radiusM)
                  .padding({ left: Tokens.space3, right: Tokens.space3 })
                  .onClick((): void => { this.toggleSelectAllMsEpisodes(); })
                Button() {
                  Row({ space: Tokens.space1 }) {
                    if (this.copyBusy) {
                      LoadingProgress()
                        .width(16)
                        .height(16)
                        .color(Color.White)
                    }
                    Text(this.selectedCount > 0 ? `复制到本地 (${this.selectedCount})` : '复制到本地')
                      .fontSize(Tokens.fontCaption)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(Color.White)
                  }
                }
                  .attributeModifier(this.touchFeedback)
                  .height(Tokens.touchMin)
                  .backgroundColor(this.selectedCount > 0 ? Tokens.accentFill : DETAIL_SURFACE)
                  .borderRadius(Tokens.radiusM)
                  .padding({ left: Tokens.space3, right: Tokens.space3 })
                  .enabled(this.selectedCount > 0 && !this.copyBusy)
                  .onClick((): void => {
                    this.openMsCopyTargetPicker(Array.from(this.selectedMsItems.values()));
                  })
                Button('取消')
                  .attributeModifier(this.touchFeedback)
                  .height(Tokens.touchMin)
                  .fontSize(Tokens.fontCaption)
                  .fontColor(DETAIL_TEXT_SECONDARY)
                  .backgroundColor(DETAIL_SURFACE)
                  .borderRadius(Tokens.radiusM)
                  .padding({ left: Tokens.space3, right: Tokens.space3 })
                  .onClick((): void => { this.exitSelectMode(); })
              }
              .width(this.narrow() ? '100%' : 'auto')
              .transition(TransitionEffect.OPACITY.animation({ duration: Motion.fadeFast, curve: Curve.EaseOut }))
            }
          }
          .width('100%')
          .padding({ left: Tokens.space6, right: Tokens.space6 })
        }

        if (this.msEpisodesLoading && this.msEpisodes.length === 0) {
          Row() {
            LoadingProgress().width(24).height(24).color(DETAIL_TEXT_SECONDARY)
          }
          .width('100%')
          .padding({ left: Tokens.space6, right: Tokens.space6, top: Tokens.space4, bottom: Tokens.space4 })
        } else if (this.msEpisodes.length > 0) {
          List({ scroller: this.episodeScroller, space: Tokens.space4 }) {
            LazyForEach(this.msEpisodeDataSource, (ep: MediaServerItem, index: number) => {
              ListItem() {
                MsEpisodeCardView({
                  epId: ep.id,
                  epName: ep.name,
                  episodeCode: this.msEpisodeCode(ep),
                  durationText: ep.runTimeMs > 0 ? formatPlaybackTime(ep.runTimeMs) : '',
                  played: ep.userData.played,
                  progressRatio: this.msProgressRatio(ep),
                  thumbPath: this.msEpisodeThumbPath(ep) ?? '',
                  selectMode: this.selectMode,
                  selected: this.isMsItemSelected(ep.id),
                  isLocated: this.locatedEpisodePath === ep.id,
                  isOpening: this.openingVideoKey === ep.id,
                  immersiveMaterialEnabled: this.immersiveMaterialEnabled,
                  materialLevel: this.materialLevel,
                  onAreaReady: (): void => {
                    if (this.pendingEpisodePath === ep.id) this.scrollToEpisode(index);
                  },
                  onTap: (): void => {
                    if (this.selectMode) {
                      this.toggleMsItemSelected(ep);
                    } else {
                      void this.playMediaServerItems(this.msEpisodes, index);
                    }
                  },
                  menuBuilder: (): void => {
                    this.msItemMenu(ep, (engine: 'avplayer' | 'mpv'): void => {
                      void this.playMediaServerItems(this.msEpisodes, index, engine);
                    });
                  }
                })
              }
            }, (ep: MediaServerItem): string =>
              `${ep.id}|${this.msEpisodeThumbPath(ep) ?? ''}|${this.selectMode ? 1 : 0}|${this.isMsItemSelected(ep.id) ? 1 : 0}|${this.locatedEpisodePath === ep.id ? 1 : 0}|${this.openingVideoKey === ep.id ? 1 : 0}|${ep.userData.played ? 1 : 0}|${Math.round(this.msProgressRatio(ep) * 100)}`)
          }
          .listDirection(Axis.Horizontal)
          .cachedCount(3)
          .contentStartOffset(Tokens.space6)
          .contentEndOffset(Tokens.space6)
          .padding({ bottom: Tokens.space6 })
          .scrollBar(BarState.Off)
          .width('100%')
          .height(212)
        }
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
  }

  @Builder
  private msMediaSpecsSection(item: MediaServerItem) {
    Column({ space: Tokens.space3 }) {
      Row({ space: Tokens.space2 }) {
        SymbolGlyph($r('sys.symbol.video_fill'))
          .fontSize(18)
          .fontColor([DETAIL_TEXT_SECONDARY])
        Text('媒体信息')
          .fontSize(Tokens.fontTitle)
          .fontWeight(FontWeight.Medium)
          .fontColor(DETAIL_TEXT)
        Blank()
        if (this.canCopyToLocal()) {
          Button() {
            Row({ space: Tokens.space1 }) {
              if (this.copyBusy) {
                LoadingProgress()
                  .width(16)
                  .height(16)
                  .color(DETAIL_TEXT)
              } else {
                SymbolGlyph($r('sys.symbol.arrow_down_to_line_circle_fill'))
                  .fontSize(16)
                  .fontColor([DETAIL_TEXT])
              }
              Text('复制到本地')
                .fontSize(Tokens.fontCaption)
                .fontWeight(FontWeight.Medium)
                .fontColor(DETAIL_TEXT)
            }
            .padding({ left: Tokens.space3, right: Tokens.space3 })
          }
          .attributeModifier(this.touchFeedback)
          .height(Tokens.touchMin)
          .backgroundColor(DETAIL_CHIP_BG)
          .borderRadius(Tokens.radiusM)
          .enabled(!this.copyBusy)
          .onClick((): void => { this.openMsCopyTargetPicker([item]); })
        }
      }
      .width('100%')
      .constraintSize({ maxWidth: 680 })
      .alignItems(VerticalAlign.Center)

      Column({ space: Tokens.space3 }) {
        this.msMediaSpecChips(item, selectDirectPlaySource(item.mediaSources))

        if (this.msProgressText(item) !== undefined) {
          Row({ space: Tokens.space3 }) {
            Stack({ alignContent: Alignment.Start }) {
              Row().width('100%').height(4).backgroundColor(DETAIL_PROGRESS_TRACK)
              Row()
                .width(`${Math.round(this.msProgressRatio(item) * 100)}%`)
                .height(4)
                .backgroundColor(Tokens.accentOnDark)
            }
            .layoutWeight(1)
            .height(4)
            .borderRadius(2)
            .clip(true)

            Text(this.msProgressText(item) as string)
              .fontSize(Tokens.fontCaption)
              .fontColor(DETAIL_TEXT_SECONDARY)
              .maxLines(1)
              .flexShrink(0)
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
        }
      }
      .width('100%')
      .constraintSize({ maxWidth: 680 })
      .padding(Tokens.space5)
      .backgroundColor(DETAIL_CARD_BG)
      .borderRadius(Tokens.radiusL)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .padding({ left: Tokens.space6, right: Tokens.space6 })
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  private msMediaSpecChips(item: MediaServerItem, src: MediaServerMediaSource | undefined) {
    Flex({ wrap: FlexWrap.Wrap }) {
      if (src !== undefined && this.msResolutionLabel(src) !== undefined) {
        this.metaChip(this.msResolutionLabel(src) as string)
      }
      if (src !== undefined && this.msCodecLabel(src) !== undefined) {
        this.metaChip(this.msCodecLabel(src) as string)
      }
      if (src?.container !== undefined && src.container.length > 0) {
        this.metaChip(src.container.toUpperCase())
      }
      if (src !== undefined && src.size > 0 && formatFileSize(src.size) !== undefined) {
        this.metaChip(`大小 ${formatFileSize(src.size) as string}`)
      }
      if (src !== undefined && src.audioStreams.length > 0) {
        this.metaChip(`${src.audioStreams.length} 音轨`)
      }
      if (src !== undefined && src.subtitleStreams.length > 0) {
        this.metaChip(`${src.subtitleStreams.length} 字幕`)
      }
      if (item.runTimeMs > 0) {
        this.metaChip(`时长 ${formatPlaybackTime(item.runTimeMs)}`)
      }
    }
    .width('100%')
  }

  private movieSizeText(video: VideoEntry): string | undefined {
    const facts: DetailFileFacts | undefined = this.payload?.fileFactsOf(video.relativePath);
    return formatFileSize(facts?.sizeBytes ?? video.size);
  }

  private movieDurationMs(video: VideoEntry): number | undefined {
    if (this.progressVersion < 0 || this.payload === undefined) return undefined;
    const facts: DetailFileFacts | undefined = this.payload.fileFactsOf(video.relativePath);
    const progress: EpisodeProgress | undefined = this.payload.progressOf(video.relativePath);
    const ms: number | undefined = facts?.durationMs ?? progress?.durationMs;
    return ms !== undefined && ms > 0 ? ms : undefined;
  }

  private movieDurationText(video: VideoEntry): string | undefined {
    const ms: number | undefined = this.movieDurationMs(video);
    return ms !== undefined ? formatPlaybackTime(ms) : undefined;
  }

  private movieProgressLabel(video: VideoEntry): string | undefined {
    if (this.progressVersion < 0 || this.payload === undefined) return undefined;
    const progress: EpisodeProgress | undefined = this.payload.progressOf(video.relativePath);
    if (progress === undefined) return undefined;
    if (progress.completed) return '已看完';
    if (progress.positionMs <= 0) return undefined;
    const totalMs: number | undefined = this.movieDurationMs(video);
    if (totalMs !== undefined && totalMs > 0) {
      return `已看 ${formatPlaybackTime(progress.positionMs)} / ${formatPlaybackTime(totalMs)}`;
    }
    return `已看 ${formatPlaybackTime(progress.positionMs)}`;
  }

  @Builder
  private movieFileInfoSection(video: VideoEntry) {
    Column({ space: Tokens.space3 }) {
      Row({ space: Tokens.space2 }) {
        SymbolGlyph($r('sys.symbol.video_fill'))
          .fontSize(18)
          .fontColor([DETAIL_TEXT_SECONDARY])
        Text('文件信息')
          .fontSize(Tokens.fontTitle)
          .fontWeight(FontWeight.Medium)
          .fontColor(DETAIL_TEXT)
        Blank()
        if (this.canCopyToLocal()) {
          Button() {
            Row({ space: Tokens.space1 }) {
              if (this.copyBusy) {
                LoadingProgress()
                  .width(16)
                  .height(16)
                  .color(DETAIL_TEXT)
              } else {
                SymbolGlyph($r('sys.symbol.arrow_down_to_line_circle_fill'))
                  .fontSize(16)
                  .fontColor([DETAIL_TEXT])
              }
              Text('复制到本地')
                .fontSize(Tokens.fontCaption)
                .fontWeight(FontWeight.Medium)
                .fontColor(DETAIL_TEXT)
            }
            .padding({ left: Tokens.space3, right: Tokens.space3 })
          }
          .attributeModifier(this.touchFeedback)
          .height(Tokens.touchMin)
          .backgroundColor(DETAIL_CHIP_BG)
          .borderRadius(Tokens.radiusM)
          .enabled(!this.copyBusy)
          .onClick((): void => { this.openCopyTargetPicker([video]); })
        }
      }
      .width('100%')
      .constraintSize({ maxWidth: 680 })
      .alignItems(VerticalAlign.Center)

      Column({ space: Tokens.space3 }) {
        Text(video.name)
          .fontSize(Tokens.fontBody)
          .fontWeight(FontWeight.Medium)
          .fontColor(DETAIL_TEXT)
          .lineHeight(20)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')

        if (this.movieSizeText(video) !== undefined || this.movieDurationText(video) !== undefined) {
          Flex({ wrap: FlexWrap.Wrap }) {
            if (this.movieSizeText(video) !== undefined) {
              this.metaChip(`大小 ${this.movieSizeText(video) as string}`)
            }
            if (this.movieDurationText(video) !== undefined) {
              this.metaChip(`时长 ${this.movieDurationText(video) as string}`)
            }
          }
          .width('100%')
        }

        if (this.movieProgressLabel(video) !== undefined) {
          Row({ space: Tokens.space3 }) {
            Stack({ alignContent: Alignment.Start }) {
              Row()
                .width('100%')
                .height(4)
                .backgroundColor(DETAIL_PROGRESS_TRACK)
              Row()
                .width(`${Math.round(this.progressRatioOf(video.relativePath) * 100)}%`)
                .height(4)
                .backgroundColor(Tokens.accentOnDark)
            }
            .layoutWeight(1)
            .height(4)
            .borderRadius(2)
            .clip(true)

            Text(this.movieProgressLabel(video) as string)
              .fontSize(Tokens.fontCaption)
              .fontColor(DETAIL_TEXT_SECONDARY)
              .maxLines(1)
              .flexShrink(0)
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
        }
      }
      .width('100%')
      .constraintSize({ maxWidth: 680 })
      .padding(Tokens.space5)
      .backgroundColor(DETAIL_CARD_BG)
      .borderRadius(Tokens.radiusL)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .padding({ left: Tokens.space6, right: Tokens.space6 })
    .alignItems(HorizontalAlign.Start)
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      this.detailBackdrop()
      if (this.hasPayload && this.payload !== undefined) {
        Scroll() {
          Column({ space: Tokens.space4 }) {
            this.heroSection(this.payload.group)
            if (this.isMediaServer() && this.msItem !== undefined) {
              if (this.msItem.type === 'Series') {
                this.msSeasonSection()
              } else {
                this.msMediaSpecsSection(this.msItem)
              }
            } else if (this.payload.group.kind === 'tv') {
              this.tvSeasonSection(this.payload.group)
            } else if (this.payload.group.kind === 'movie' && this.payload.group.video !== undefined) {
              this.movieFileInfoSection(this.payload.group.video)
            }
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .padding({ bottom: Tokens.space6 + this.bottomInsetVp })
          .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP])
        }
        .width('100%')
        .height('100%')
        .align(Alignment.TopStart)
        .scrollBar(BarState.Off)
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
        Column() {
          TouchLightButton({
            fixedWidth: Tokens.touchMin, fixedHeight: Tokens.touchMin, darkGlass: true,
            a11yLabel: '返回', onTap: (): void => { this.getUIContext().getRouter().back(); }
          }) {
            SymbolGlyph($r('sys.symbol.chevron_left')).fontSize(20).fontColor([DETAIL_TEXT])
          }
        }
        .position({ left: Tokens.space5, top: this.topInsetVp + Tokens.space3 })
        .zIndex(2)
        if (!this.isMediaServer()) {
          Column() {
            TouchLightButton({
              fixedHeight: Tokens.touchMin, horizontalPadding: Tokens.space3, darkGlass: true,
              a11yLabel: '重新匹配', onTap: (): void => { void this.openRematch(); }
            }) {
              Text('重新匹配').fontColor(DETAIL_TEXT).fontSize(Tokens.fontBody).maxLines(1)
            }
          }
          .position({ right: Tokens.space5, top: this.topInsetVp + Tokens.space3 })
          .zIndex(2)
        }
        if (this.payload.isNetwork && this.copyTransfer.active &&
          this.copyTransfer.ownerKey !== undefined &&
          this.copyTransfer.ownerKey === this.currentCopyOwnerKey()) {
          Row() {
            CopyTransferCapsule({ bottomInset: this.bottomInsetVp, darkGlass: true })
          }
          .width('100%')
          .justifyContent(FlexAlign.Center)
          .position({ left: 0, bottom: 0 })
          .hitTestBehavior(HitTestMode.Transparent)
          .zIndex(3)
        }
      } else {
        Column({ space: Tokens.space4 }) {
          Text('无法加载详情')
            .fontSize(Tokens.fontTitle)
            .fontColor(DETAIL_TEXT)
          Button('返回')
            .attributeModifier(this.touchFeedback)
            .height(Tokens.touchMin)
            .backgroundColor(Tokens.accentFill)
            .fontColor(Color.White)
            .onClick((): void => {
              this.getUIContext().getRouter().back();
            })
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(DETAIL_BG)
    .onAreaChange((_old: Area, area: Area): void => { this.heroWidthVp = Number(area.width); this.pageHeightVp = Number(area.height); })
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }

  pageTransition() {
    PageTransitionEnter({ duration: Motion.fadeNormal, curve: Curve.EaseOut }).opacity(0);
    PageTransitionExit({ duration: Motion.fadeFast, curve: Curve.EaseIn }).opacity(0);
  }
}
