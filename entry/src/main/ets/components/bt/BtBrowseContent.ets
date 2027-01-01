import { UIUtils } from '@kit.ArkUI';
import { TouchFeedback } from '../TouchFeedback';
import { common } from '@kit.AbilityKit';
import type { MediaItem } from '../../media/MediaItem';
import torrentNapi from 'libxplayer_torrent.so';
import type { TorrentFileInfo, TorrentMetadata } from 'libxplayer_torrent.so';
import { SavedLocalFolder } from '../../data/LocalFolderModel';
import { AppPreferences, DEFAULT_PREFERENCES, MaterialLevelOption } from '../../data/PreferencesModel';
import { formatSize } from '../../data/MediaInfoModel';
import { notifyPlaybackHistoryChanged } from '../../data/PlaybackHistory';
import { loadTmdbKey, peekTmdbKey } from '../../data/TmdbKey';
import {
  clearWatchMark,
  ensureWatchMarksLoaded,
  peekWatchMark,
  peekWatchMarksByCategory,
  setWatchMark
} from '../../data/WatchMarkStore';
import {
  AggregateTab,
  DiscoveryWorkItem,
  OwnedBadgeKind,
  OwnedMediaMatch,
  bangumiEntryToWorkItem,
  tmdbItemToWorkItem
} from '../../media/AggregateDiscoveryModel';
import {
  OwnedLibrarySnapshot,
  buildOwnedSnapshot,
  searchOwnedFiles
} from '../../media/AggregateLibraryMatcher';
import { fetchBangumiCalendar, fetchBangumiPoster, searchBangumiAnime } from '../../media/BangumiClient';
import { BangumiCalendarDay, BangumiCalendarEntry } from '../../media/BangumiModel';
import { BtDownloadManager } from '../../media/BtDownloadManager';
import { isSearchOnlyGenericJsonRule } from '../../media/BtJsonSourceClient';
import {
  BtMergedResourceItem,
  BtResourceItem,
  BtResourceLocation,
  BtResourceOffer,
  BtSiteId,
  btResourceLocations,
  mergeCrossSiteItems
} from '../../media/BtRssModel';
import { BtEndpoints, BtSearchResult, BtSourceService } from '../../media/BtSourceService';
import { BtSourceCategory, BtSourceRule } from '../../media/BtSubscriptionModel';
import { VodSourceService, VodWebSearchResult, VodWebSourceMatchGroup } from '../../media/VodSourceService';
import { BtSourceInput, BtStreamPlayback, BtStreamSession, formatBtErrorMessage, trimBtStreamCache } from '../../media/BtStreamSession';
import { matchBtSelectedFiles, sanitizeTorrentFileName } from '../../media/BtStreamModel';
import { displayNameFromUri, LocalFolderRepository, PickedLocalFolder } from '../../media/LocalFolderRepository';
import { CopyTransferView, EMPTY_COPY_TRANSFER, transferActiveCount } from '../../media/TransferCenterModel';
import { MikanClient } from '../../media/MikanClient';
import { TmdbClient, TmdbEndpoints } from '../../media/TmdbClient';
import {
  DEFAULT_TMDB_API_BASE,
  DEFAULT_TMDB_IMAGE_BASE,
  DiscoveryGenreOption,
  TMDB_MOVIE_GENRE_OPTIONS,
  TMDB_TV_GENRE_OPTIONS,
  TmdbDiscoverSortBy,
  TmdbDiscoveryItem
} from '../../media/TmdbModel';
import { DEFAULT_DMHY_BASE_URL, DEFAULT_MIKAN_BASE_URL, DEFAULT_TRACKER_LIST_URL } from '../../media/TrackerListModel';
import { TrackerListService } from '../../media/TrackerListService';
import { WATCH_MARK_STORAGE_VERSION_KEY, WatchMarkStatus } from '../../media/WatchMarkModel';
import { Tokens } from '../../theme/Tokens';
import { Motion } from '../../theme/Motion';
import { EdgeFades } from '../EdgeFades';
import { EmptyState } from '../EmptyState';
import { canUseMaterial, GlassSurface, immersiveMenuMaterial, ImmersivePressSurface, TouchLightButton } from '../GlassSurface';
import { InteractiveSegmentBar, SegmentBarItem } from '../common/InteractiveSegmentBar';
import { LocalTargetSheet } from '../home/LocalTargetSheet';
import { BtAddLinkDialog, BtManualAction, BtManualSource } from './BtAddLinkDialog';
import { BtBufferDialog } from './BtBufferDialog';
import { BtFilePickerDialog, BtPickMode } from './BtFilePickerDialog';
import { BtDownloadContent } from './BtDownloadContent';
import { DiscoveryPosterCard } from './DiscoveryPosterCard';
import { openAggregateDetail, playOwnedMediaMatch } from './AggregateDetailBridge';
import { BtHomeSection } from '../../data/HomePageModel';

type BtSortMode = 'latest' | 'size' | 'seeders';
type DiscoveryStatusFilter = 'all' | 'owned' | 'want' | 'watched';
type DiscoverySortMode = 'default' | 'rating';
type TvBoardMode = 'all' | 'trending' | 'on_the_air';
type MovieBoardMode = 'all' | 'trending' | 'now_playing';

type BtSourceFilterState = 'ready' | 'need_keyword' | 'failed' | 'empty';

interface BtSourceFilterOption {
  readonly id: BtSiteId;
  readonly name: string;
  readonly count: number;
  readonly state: BtSourceFilterState;
}

interface BtResolutionFilterOption {
  readonly key: string;
  readonly label: string;
  readonly count: number;
}

interface VodWebFallbackHit {
  readonly key: string;
  readonly sourceId: string;
  readonly sourceName: string;
  readonly title: string;
  readonly detailUrl: string;
  readonly category: BtSourceCategory;
}

interface DiscoveryStatusOption {
  readonly key: DiscoveryStatusFilter;
  readonly label: string;
}

interface AnimeRatingOption {
  readonly value: number;
  readonly label: string;
  readonly shortLabel: string;
}

interface DiscoveryTabCacheEntry {
  rawDiscoveryItems: Array<TmdbDiscoveryItem>;
  discoveryItems: Array<DiscoveryWorkItem>;
  discoveryPage: number;
  discoveryHasMore: boolean;
  lastLoadedGenreId: number;
  lastLoadedSortMode: DiscoverySortMode;
  boardKey: string;
}

interface DiscoveryWorkRow {
  readonly work: DiscoveryWorkItem;
  watchStatus: WatchMarkStatus | undefined;
}

class DiscoveryWorkDataSource implements IDataSource {
  private rows: Array<DiscoveryWorkRow> = [];
  private readonly indexByKey: Map<string, number> = new Map<string, number>();
  private readonly listeners: Set<DataChangeListener> = new Set<DataChangeListener>();

  totalCount(): number { return this.rows.length; }
  getData(index: number): DiscoveryWorkRow { return this.rows[index]; }
  registerDataChangeListener(listener: DataChangeListener): void { this.listeners.add(listener); }
  unregisterDataChangeListener(listener: DataChangeListener): void { this.listeners.delete(listener); }

  setItems(items: ReadonlyArray<DiscoveryWorkItem>, watchStatusOf: (key: string) => WatchMarkStatus | undefined): void {
    const prevLen: number = this.rows.length;
    if (prevLen === items.length) {
      let changedCount: number = 0;
      let lastChangedIdx: number = -1;
      let structuralChange: boolean = false;
      for (let i: number = 0; i < items.length; i++) {
        const prev: DiscoveryWorkRow = this.rows[i];
        const nextWork: DiscoveryWorkItem = items[i];
        if (prev.work.key !== nextWork.key) {
          structuralChange = true;
          break;
        }
        const nextStatus: WatchMarkStatus | undefined = watchStatusOf(nextWork.key);
        if (prev.work !== nextWork || prev.watchStatus !== nextStatus) {
          changedCount += 1;
          lastChangedIdx = i;
        }
      }
      if (!structuralChange && changedCount === 0) return;
      if (!structuralChange && changedCount === 1 && lastChangedIdx >= 0) {
        const w: DiscoveryWorkItem = items[lastChangedIdx];
        this.rows[lastChangedIdx] = { work: w, watchStatus: watchStatusOf(w.key) };
        this.notifyDataChange(lastChangedIdx);
        return;
      }
    } else if (prevLen > 0 && items.length > prevLen) {
      let prefixMatches: boolean = true;
      for (let i: number = 0; i < prevLen; i++) {
        const prev: DiscoveryWorkRow = this.rows[i];
        const nextWork: DiscoveryWorkItem = items[i];
        if (prev.work.key !== nextWork.key || prev.work !== nextWork ||
          prev.watchStatus !== watchStatusOf(nextWork.key)) {
          prefixMatches = false;
          break;
        }
      }
      if (prefixMatches) {
        for (let i: number = prevLen; i < items.length; i++) {
          const w: DiscoveryWorkItem = items[i];
          this.rows.push({ work: w, watchStatus: watchStatusOf(w.key) });
          this.indexByKey.set(w.key, i);
          this.notifyDataAdd(i);
        }
        return;
      }
    }
    const nextRows: Array<DiscoveryWorkRow> = new Array<DiscoveryWorkRow>(items.length);
    this.indexByKey.clear();
    for (let i: number = 0; i < items.length; i++) {
      const w: DiscoveryWorkItem = items[i];
      nextRows[i] = { work: w, watchStatus: watchStatusOf(w.key) };
      this.indexByKey.set(w.key, i);
    }
    this.rows = nextRows;
    this.notifyDataReload();
  }

  refreshWatchMarks(watchStatusOf: (key: string) => WatchMarkStatus | undefined): void {
    for (let i: number = 0; i < this.rows.length; i++) {
      const row: DiscoveryWorkRow = this.rows[i];
      const nextStatus: WatchMarkStatus | undefined = watchStatusOf(row.work.key);
      if (row.watchStatus !== nextStatus) {
        this.rows[i] = { work: row.work, watchStatus: nextStatus };
        this.notifyDataChange(i);
      }
    }
  }

  notifyWatchMarkForKey(key: string, nextStatus: WatchMarkStatus | undefined): void {
    const idx: number | undefined = this.indexByKey.get(key);
    if (idx === undefined) return;
    const row: DiscoveryWorkRow = this.rows[idx];
    if (row.watchStatus === nextStatus) return;
    this.rows[idx] = { work: row.work, watchStatus: nextStatus };
    this.notifyDataChange(idx);
  }

  private notifyDataReload(): void {
    this.listeners.forEach((listener: DataChangeListener): void => {
      listener.onDataReloaded();
    });
  }

  private notifyDataAdd(index: number): void {
    this.listeners.forEach((listener: DataChangeListener): void => {
      listener.onDataAdd(index);
    });
  }

  private notifyDataChange(index: number): void {
    this.listeners.forEach((listener: DataChangeListener): void => {
      listener.onDataChange(index);
    });
  }
}

function tabOrder(tab: AggregateTab): number {
  if (tab === 'anime') return 0;
  if (tab === 'tv') return 1;
  if (tab === 'movie') return 2;
  return 3;
}

const HEADER_VP: number = 52;
const SUB_BAR_TOP_SNAP_VP: number = 36;
const SUB_BAR_HIDE_MIN_OFFSET_VP: number = 72;
const SUB_BAR_HIDE_DELTA_VP: number = 56;
const SUB_BAR_SHOW_DELTA_VP: number = 40;
const ACTION_PILL_HEIGHT: number = 44;
const TARGET_GENRE_BATCH: number = 12;
const MAX_EXTRA_GENRE_PAGES: number = 5;
const MAX_POSTER_PATH_CACHE: number = 600;
const DEFERRED_LOADING_MS: number = 180;
const DMHY_BADGE_BG: string = '#26F59E0B';
const DMHY_BADGE_TEXT: string = '#D97706';
const AGGREGATE_TAB_ITEMS: Array<SegmentBarItem> = [
  { key: 'anime', label: '动漫' },
  { key: 'tv', label: '剧集' },
  { key: 'movie', label: '电影' },
  { key: 'other', label: '其他' }
];
const WEEKDAY_IDS: Array<number> = [1, 2, 3, 4, 5, 6, 7];
const DISCOVERY_STATUS_OPTIONS: Array<DiscoveryStatusOption> = [
  { key: 'all', label: '全部' },
  { key: 'owned', label: '已有' },
  { key: 'want', label: '想看' },
  { key: 'watched', label: '看过' }
];
const ANIME_RATING_OPTIONS: Array<AnimeRatingOption> = [
  { value: 0, label: '全部', shortLabel: '全部' },
  { value: 7.5, label: '7.5 分以上', shortLabel: '7.5+' },
  { value: 8, label: '8.0 分以上', shortLabel: '8.0+' }
];

function resolutionRank(raw: string): number {
  const lower: string = raw.trim().toLowerCase();
  if (lower === '2160p' || lower === '4k') return 0;
  if (lower === '1080p') return 1;
  if (lower === '720p') return 2;
  if (lower === '576p') return 3;
  if (lower === '480p') return 4;
  return 5;
}
const TV_BOARD_ITEMS: Array<SegmentBarItem> = [
  { key: 'all', label: '全部' },
  { key: 'trending', label: '热播' },
  { key: 'on_the_air', label: '近期更新' }
];
const MOVIE_BOARD_ITEMS: Array<SegmentBarItem> = [
  { key: 'all', label: '全部' },
  { key: 'trending', label: '本周热门' },
  { key: 'now_playing', label: '近期新片' }
];

function parseAggregateTab(key: string): AggregateTab {
  if (key === 'tv') return 'tv';
  if (key === 'movie') return 'movie';
  if (key === 'other') return 'other';
  return 'anime';
}

function parseTvBoardMode(key: string): TvBoardMode {
  if (key === 'trending') return 'trending';
  if (key === 'on_the_air') return 'on_the_air';
  return 'all';
}

function parseMovieBoardMode(key: string): MovieBoardMode {
  if (key === 'trending') return 'trending';
  if (key === 'now_playing') return 'now_playing';
  return 'all';
}

function mergeDiscoveryItems(
  primary: ReadonlyArray<TmdbDiscoveryItem>,
  secondary: ReadonlyArray<TmdbDiscoveryItem>
): Array<TmdbDiscoveryItem> {
  const seen: Set<number> = new Set<number>();
  const merged: Array<TmdbDiscoveryItem> = [];
  for (let i: number = 0; i < primary.length; i++) {
    const item: TmdbDiscoveryItem = primary[i];
    if (!seen.has(item.id)) {
      seen.add(item.id);
      merged.push(item);
    }
  }
  for (let i: number = 0; i < secondary.length; i++) {
    const item: TmdbDiscoveryItem = secondary[i];
    if (!seen.has(item.id)) {
      seen.add(item.id);
      merged.push(item);
    }
  }
  return merged;
}

function interleaveDiscoveryItems(
  primary: ReadonlyArray<TmdbDiscoveryItem>,
  secondary: ReadonlyArray<TmdbDiscoveryItem>
): Array<TmdbDiscoveryItem> {
  const seen: Set<number> = new Set<number>();
  const merged: Array<TmdbDiscoveryItem> = [];
  const maxLen: number = Math.max(primary.length, secondary.length);
  for (let i: number = 0; i < maxLen; i++) {
    if (i < primary.length) {
      const a: TmdbDiscoveryItem = primary[i];
      if (!seen.has(a.id)) {
        seen.add(a.id);
        merged.push(a);
      }
    }
    if (i < secondary.length) {
      const b: TmdbDiscoveryItem = secondary[i];
      if (!seen.has(b.id)) {
        seen.add(b.id);
        merged.push(b);
      }
    }
  }
  return merged;
}

function weekdayShortLabel(day: number): string {
  if (day === 1) return '一';
  if (day === 2) return '二';
  if (day === 3) return '三';
  if (day === 4) return '四';
  if (day === 5) return '五';
  if (day === 6) return '六';
  return '日';
}

function weekdayFullLabel(day: number): string {
  if (day === 1) return '周一';
  if (day === 2) return '周二';
  if (day === 3) return '周三';
  if (day === 4) return '周四';
  if (day === 5) return '周五';
  if (day === 6) return '周六';
  return '周日';
}

function todayWeekdayId(): number {
  const day: number = new Date().getDay();
  return day === 0 ? 7 : day;
}

function formatRelativeDate(ms: number): string {
  const diff: number = Date.now() - ms;
  if (diff >= 0 && diff < 60 * 1000) return '刚刚';
  if (diff >= 0 && diff < 60 * 60 * 1000) return `${Math.floor(diff / 60000)} 分钟前`;
  if (diff >= 0 && diff < 24 * 60 * 60 * 1000) return `${Math.floor(diff / 3600000)} 小时前`;
  if (diff >= 0 && diff < 48 * 60 * 60 * 1000) return '昨天';
  const d: Date = new Date(ms);
  return `${d.getMonth() + 1}-${String(d.getDate()).padStart(2, '0')}`;
}

@Component
struct BtFilterChip {
  @Prop label: string = '';
  @Prop active: boolean = false;
  @Prop muted: boolean = false;
  onTap: () => void = () => {};

  build() {
    Button(this.label, { type: ButtonType.Capsule }).height(34)
      .padding({ left: 13, right: 13 })
      .attributeModifier(new TouchFeedback(this.getUIContext()))
      .fontSize(Tokens.fontCaption)
      .fontWeight(this.active ? FontWeight.Medium : FontWeight.Normal)
      .fontColor(this.active ? Color.White : (this.muted ? Tokens.textSecondary : Tokens.text))
      .backgroundColor(this.active ? Tokens.accentFill : (this.muted ? '#0C808080' : '#14808080'))
      .opacity(this.muted ? 0.68 : 1)
      .margin({ right: Tokens.space2, bottom: Tokens.space2 })
      .accessibilitySelected(this.active)
      .onClick((): void => { this.onTap(); })
  }
}

@Component
export struct BtBrowseContent {
  @StorageProp('homeTopInsetVp') private topInset: number = 0;
  @StorageProp('homeBottomInsetVp') private bottomInset: number = 0;
  @StorageProp('btSourcesRevision') @Watch('sourcesChanged') private sourcesRevision: number = 0;
  @StorageProp('btActiveDownloads') private activeDownloads: number = 0;
  @StorageProp('networkCopyTransfer') private copyTransfer: CopyTransferView = EMPTY_COPY_TRANSFER;
  @Prop mikanBaseUrl: string = DEFAULT_MIKAN_BASE_URL;
  @Prop dmhyBaseUrl: string = DEFAULT_DMHY_BASE_URL;
  @Prop trackerUrl: string = DEFAULT_TRACKER_LIST_URL;
  @Prop tmdbApiBaseUrl: string = DEFAULT_TMDB_API_BASE;
  @Prop tmdbImageBaseUrl: string = DEFAULT_TMDB_IMAGE_BASE;
  @Prop posterLanguage: string = 'zh-CN';
  @Prop folders: Array<SavedLocalFolder> = [];
  @Prop defaultDownloadDirUri: string = '';
  openManualOnAppear: boolean = false;
  @Prop rememberPosition: boolean = true;
  @Prop cacheLimitMb: number = 2048;
  @Prop prebufferMb: number = 2;
  @Prop tabBarInset: number = 0;
  @Prop showSidebarButton: boolean = false;
  @Prop narrow: boolean = false;
  settings: AppPreferences = DEFAULT_PREFERENCES;
  onShowSidebar: () => void = () => {};
  onDownloads: () => void = () => {};
  onOpenSettings: () => void = () => {};
  onPlay: (playback: BtStreamPlayback) => void = (playback: BtStreamPlayback): void => { void playback.stop(); };

  @State private activeTab: AggregateTab = 'anime';
  @State private keyword: string = '';
  @State private activeSearchTerm: string = '';
  @State private discoveryStatusFilter: DiscoveryStatusFilter = 'all';
  @State private selectedGenreId: number = 0;
  @State private animeMinRating: number = 0;
  @State private discoveryFilterOpen: boolean = false;
  @State private selectedWeekday: number = todayWeekdayId();
  @State private tvBoard: TvBoardMode = 'all';
  @State private movieBoard: MovieBoardMode = 'all';
  @State private hasTmdbKey: boolean = false;
  @State private calendarDays: Array<BangumiCalendarDay> = [];
  @State private discoveryItems: Array<DiscoveryWorkItem> = [];
  @State private ownedFileHits: Array<OwnedMediaMatch> = [];
  @State private webSearchHits: Array<VodWebFallbackHit> = [];
  @State private webSearchLoading: boolean = false;
  @State private webSearchProgressText: string = '';
  @State private webPendingHttpCount: number = 0;
  @State private discoveryLoading: boolean = false;
  @State private discoveryPage: number = 1;
  @State private discoveryLoadingMore: boolean = false;
  @State private discoveryHasMore: boolean = false;
  @Provide('ownedSnapshotVersion') private snapshotVersion: number = 0;
  @Provide('watchMarkVersion') private watchMarkVersion: number = 0;
  @StorageLink(WATCH_MARK_STORAGE_VERSION_KEY) @Watch('onGlobalWatchMarkChanged') private globalWatchMarkVersion: number = 0;
  @StorageLink('xp_material_enabled') private materialEnabled: boolean = true;
  @StorageLink('xp_material_level') private materialLevel: MaterialLevelOption = 'adaptive';
  @State private discoverySortMode: DiscoverySortMode = 'default';
  @State private subBarVisible: boolean = true;

  @State private selectedSites: Array<BtSiteId> = [];
  @State private selectedResolutions: Array<string> = [];
  @State private btOnlySeeded: boolean = false;
  @State private items: Array<BtResourceItem> = [];
  @State private sources: Array<BtSourceRule> = [];
  @State private sortMode: BtSortMode = 'latest';
  @State private filterOpen: boolean = false;
  @State private barHeight: number = 0;
  @State private contentAlpha: number = 1;
  @State private contentOffset: number = 0;
  @State private contentOffsetX: number = 0;
  @State private activeSlot: number = 0;
  @State private transitionDir: number = 1;
  @State private outgoingItems: Array<DiscoveryWorkItem> = [];
  @State private failures: Array<string> = [];
  @State private loading: boolean = false;
  @State private searchProgress: string = '';

  private readonly todayId: number = todayWeekdayId();
  private alive: boolean = false;
  private queryId: number = 0;
  private discoveryQueryId: number = 0;
  private lastScrollOffset: number = 0;
  private scrollAccumDelta: number = 0;
  private btListOriginOffset: number | undefined = undefined;
  private rawDiscoveryItems: Array<TmdbDiscoveryItem> = [];
  private readonly discoveryScrollers: Array<Scroller> = [new Scroller(), new Scroller()];
  private readonly discoveryDataSources: Array<DiscoveryWorkDataSource> = [
    new DiscoveryWorkDataSource(),
    new DiscoveryWorkDataSource()
  ];
  private discoveryGridWidthVp: number = 0;
  private discoveryWatchMarkVersion: number = 0;
  private readonly btListScroller: Scroller = new Scroller();
  private holdOutgoingInActiveSlot: boolean = false;
  private deferredLoadingTimer: number = -1;
  private readonly posterPathCache: Map<string, string> = new Map<string, string>();
  private ownedSnapshot: OwnedLibrarySnapshot | undefined = undefined;
  private tmdbClient: TmdbClient | undefined = undefined;
  private tmdbClientKey: string = '';
  private session: BtStreamSession | undefined;
  private source: BtSourceInput | undefined;
  private downloadTitle: string = '';
  private manualTorrent: ArrayBuffer | undefined;
  private metadata: TorrentMetadata | undefined;
  private locations: Array<BtResourceLocation> = [];
  private nextLocation: number = 0;
  private attemptId: number = 0;
  private indices: Array<number> = [];
  private keepRootFolder: boolean = true;
  private filesDialog: CustomDialogController | undefined;
  private addLinkDialog: CustomDialogController | undefined;
  private bufferDialog: CustomDialogController | undefined;
  private targetDialog: CustomDialogController | undefined;
  private initSessionTimer: number = -1;
  private lastLoadedGenreId: number = 0;
  private lastLoadedSortMode: DiscoverySortMode = 'default';
  private failedSiteIds: Set<BtSiteId> = new Set<BtSiteId>();
  private cachedMergedRef: Array<BtResourceItem> | undefined = undefined;
  private cachedMergedList: Array<BtMergedResourceItem> = [];
  private cachedFilteredRef: Array<BtResourceItem> | undefined = undefined;
  private cachedFilteredKey: string = '';
  private cachedFilteredList: Array<BtMergedResourceItem> = [];
  private cachedDiscoveryRef: Array<DiscoveryWorkItem> | undefined = undefined;
  private cachedDiscoveryKey: string = '';
  private cachedDiscoveryList: Array<DiscoveryWorkItem> = [];
  private cachedSourcesRef: Array<BtResourceItem> | undefined = undefined;
  private cachedSourcesRulesRef: Array<BtSourceRule> | undefined = undefined;
  private cachedSourcesKey: string = '';
  private cachedSourcesList: Array<BtSourceFilterOption> = [];
  private cachedResRef: Array<BtResourceItem> | undefined = undefined;
  private cachedResSitesKey: string = '';
  private cachedResList: Array<BtResolutionFilterOption> = [];
  private readonly discoveryBoardCache: Map<string, DiscoveryTabCacheEntry> = new Map<string, DiscoveryTabCacheEntry>();
  private readonly localFolders: LocalFolderRepository = new LocalFolderRepository();

  aboutToAppear(): void {
    this.alive = true;
    this.discoveryWatchMarkVersion = this.globalWatchMarkVersion;
    this.barHeight = this.topInset + Tokens.space3 + (this.narrow ? HEADER_VP * 2 + Tokens.space2 : HEADER_VP) + 48;
    const cacheDir: string = this.context().cacheDir;
    void ensureWatchMarksLoaded(this.context()).then((v: number): void => {
      if (!this.alive) return;
      this.discoveryWatchMarkVersion = v;
      if (this.discoveryStatusFilter === 'want' || this.discoveryStatusFilter === 'watched') {
        this.syncActiveDiscoveryDataSource();
      } else {
        this.discoveryDataSources[this.activeSlot].refreshWatchMarks(
          (key: string): WatchMarkStatus | undefined => peekWatchMark(key)
        );
      }
    }).catch((): void => {});
    this.initSessionTimer = setTimeout((): void => {
      this.initSessionTimer = -1;
      if (!this.alive) return;
      try { torrentNapi.initSession(cacheDir); } catch (_) {}
    }, 150);
    void TrackerListService.forCache(cacheDir).getTrackers(this.trackerUrl).catch((): void => {});
    void trimBtStreamCache(cacheDir, this.cacheLimitMb * 1024 * 1024).catch((): void => {});
    void this.bootstrap();
    if (this.openManualOnAppear) this.openAddLink();
  }

  private async bootstrap(): Promise<void> {
    const key: string | undefined = peekTmdbKey() ?? await loadTmdbKey().catch((): undefined => undefined);
    if (!this.alive) return;
    this.applyTmdbKey(key);
    void this.refreshOwnedSnapshot();
    void this.loadActiveTab();
  }

  private applyTmdbKey(rawKey: string | undefined): void {
    const cleaned: string = rawKey !== undefined ? rawKey.trim() : '';
    this.hasTmdbKey = cleaned.length > 0;
    const signature: string = `${cleaned}|${this.posterLanguage}|${this.tmdbApiBaseUrl}|${this.tmdbImageBaseUrl}`;
    if (!this.hasTmdbKey) {
      this.tmdbClient = undefined;
      this.tmdbClientKey = '';
      return;
    }
    if (this.tmdbClientKey !== signature) {
      const endpoints: TmdbEndpoints = {
        apiBase: this.tmdbApiBaseUrl,
        imageBase: this.tmdbImageBaseUrl
      };
      this.tmdbClient = new TmdbClient(this.context().cacheDir, cleaned, this.posterLanguage, endpoints);
      this.tmdbClientKey = signature;
    }
  }

  private async refreshOwnedSnapshot(): Promise<void> {
    try {
      const snap: OwnedLibrarySnapshot = await buildOwnedSnapshot(this.context());
      if (!this.alive) return;
      this.ownedSnapshot = snap;
      this.snapshotVersion += 1;
    } catch (_) {
      // keep previous snapshot
    }
  }

  private sourcesChanged(): void {
    if (!this.alive) return;
    if (this.isBtMode()) {
      void this.query();
    }
  }

  aboutToDisappear(): void {
    this.alive = false;
    if (this.initSessionTimer >= 0) {
      clearTimeout(this.initSessionTimer);
      this.initSessionTimer = -1;
    }
    this.clearDeferredLoadingTimer();
    this.queryId += 1;
    this.discoveryQueryId += 1;
    this.filesDialog?.close();
    this.addLinkDialog?.close();
    this.bufferDialog?.close();
    this.targetDialog?.close();
    this.cancel();
  }

  private isBtMode(): boolean {
    if (this.activeTab === 'other') return true;
    if ((this.activeTab === 'tv' || this.activeTab === 'movie') && !this.hasTmdbKey) return true;
    return false;
  }

  private currentBtCategory(): BtSourceCategory {
    if (this.activeTab === 'tv') return 'tv';
    if (this.activeTab === 'movie') return 'movie';
    return 'other';
  }

  private resetSubBarScroll(): void {
    this.subBarVisible = true;
    this.lastScrollOffset = 0;
    this.scrollAccumDelta = 0;
    this.btListOriginOffset = undefined;
  }

  private handleScrollDelta(delta: number, rawOffset: number): void {
    if (!Number.isFinite(delta) || !Number.isFinite(rawOffset)) return;
    if (rawOffset <= SUB_BAR_TOP_SNAP_VP) {
      this.lastScrollOffset = Math.max(0, rawOffset);
      this.scrollAccumDelta = 0;
      if (!this.subBarVisible) this.subBarVisible = true;
      return;
    }
    this.lastScrollOffset = rawOffset;
    if (delta === 0) return;
    if ((delta > 0 && this.scrollAccumDelta < 0) || (delta < 0 && this.scrollAccumDelta > 0)) {
      this.scrollAccumDelta = 0;
    }
    this.scrollAccumDelta += delta;
    if (delta > 0 && rawOffset > SUB_BAR_HIDE_MIN_OFFSET_VP && this.scrollAccumDelta >= SUB_BAR_HIDE_DELTA_VP) {
      if (this.subBarVisible) this.subBarVisible = false;
      this.scrollAccumDelta = 0;
    } else if (delta < 0 && this.scrollAccumDelta <= -SUB_BAR_SHOW_DELTA_VP) {
      if (!this.subBarVisible) this.subBarVisible = true;
      this.scrollAccumDelta = 0;
    }
  }

  private onGlobalWatchMarkChanged(): void {
    this.discoveryWatchMarkVersion = this.globalWatchMarkVersion;
    if (this.discoveryStatusFilter === 'want' || this.discoveryStatusFilter === 'watched') {
      this.syncActiveDiscoveryDataSource();
    } else {
      this.discoveryDataSources[this.activeSlot].refreshWatchMarks(
        (key: string): WatchMarkStatus | undefined => peekWatchMark(key)
      );
    }
  }

  private async updateWorkWatchMark(work: DiscoveryWorkItem, status: WatchMarkStatus | undefined): Promise<void> {
    try {
      const nextVersion: number = status === undefined
        ? await clearWatchMark(this.context(), work.key)
        : await setWatchMark(this.context(), work, status);
      if (this.alive) {
        this.discoveryWatchMarkVersion = nextVersion;
        if (this.discoveryStatusFilter === 'want' || this.discoveryStatusFilter === 'watched') {
          this.syncActiveDiscoveryDataSource();
        } else {
          this.discoveryDataSources[this.activeSlot].notifyWatchMarkForKey(work.key, status);
        }
      }
    } catch (_) {
      if (this.alive) {
        this.getUIContext().getPromptAction().showToast({ message: '保存标记失败' });
      }
    }
  }

  private discoveryColumns(): number {
    const w: number = this.discoveryGridWidthVp;
    if (w > 0) {
      if (w < 720) return 3;
      if (w < 960) return 4;
      if (w < 1200) return 5;
      return 6;
    }
    return this.narrow ? 3 : 5;
  }

  private syncDiscoverySlotDataSource(slot: number): void {
    const items: Array<DiscoveryWorkItem> = this.slotItems(slot);
    this.discoveryDataSources[slot].setItems(
      items,
      (key: string): WatchMarkStatus | undefined => peekWatchMark(key)
    );
  }

  private syncActiveDiscoveryDataSource(): void {
    this.syncDiscoverySlotDataSource(this.activeSlot);
  }

  private isPagedDiscoveryBoard(): boolean {
    return !this.isBtMode() && this.activeSearchTerm.length === 0 && this.hasTmdbKey &&
      (this.activeTab === 'tv' || this.activeTab === 'movie');
  }

  private usesServerGenreFilter(): boolean {
    if (this.isBtMode() || this.activeSearchTerm.length > 0) return false;
    if (this.discoveryStatusFilter !== 'all' && this.discoveryStatusFilter !== 'owned') return false;
    if (this.activeTab === 'tv') return this.tvBoard === 'all';
    if (this.activeTab === 'movie') return this.movieBoard === 'all';
    return false;
  }

  private currentBoardKey(tab: AggregateTab): string {
    if (tab === 'anime') return `anime:${this.selectedWeekday}`;
    if (tab === 'tv') return `tv:${this.tvBoard}`;
    if (tab === 'movie') return `movie:${this.movieBoard}`;
    return 'other';
  }

  private clearDeferredLoadingTimer(): void {
    if (this.deferredLoadingTimer >= 0) {
      clearTimeout(this.deferredLoadingTimer);
      this.deferredLoadingTimer = -1;
    }
  }

  private cachePosterPath(cacheKey: string, filePath: string): void {
    if (this.posterPathCache.has(cacheKey)) {
      this.posterPathCache.delete(cacheKey);
    }
    this.posterPathCache.set(cacheKey, filePath);
    if (this.posterPathCache.size > MAX_POSTER_PATH_CACHE) {
      const oldest: IteratorResult<string> = this.posterPathCache.keys().next();
      if (!oldest.done) {
        this.posterPathCache.delete(oldest.value);
      }
    }
  }

  private peekPosterPath(cacheKey: string): string | undefined {
    return this.posterPathCache.get(cacheKey);
  }

  private tvBoardOrder(mode: TvBoardMode): number {
    if (mode === 'all') return 0;
    if (mode === 'trending') return 1;
    return 2;
  }

  private movieBoardOrder(mode: MovieBoardMode): number {
    if (mode === 'all') return 0;
    if (mode === 'trending') return 1;
    return 2;
  }

  private saveCurrentDiscoveryCache(): void {
    if (this.activeTab === 'other' || this.isBtMode()) return;
    if (this.activeSearchTerm.length > 0 || this.discoveryLoading || this.failures.length > 0) return;
    if (this.lastLoadedGenreId !== 0 || this.lastLoadedSortMode !== 'default') return;
    if (this.discoveryItems.length === 0) return;
    const key: string = this.currentBoardKey(this.activeTab);
    this.discoveryBoardCache.set(key, {
      rawDiscoveryItems: this.rawDiscoveryItems.slice(),
      discoveryItems: this.discoveryItems.slice(),
      discoveryPage: this.discoveryPage,
      discoveryHasMore: this.discoveryHasMore,
      lastLoadedGenreId: this.lastLoadedGenreId,
      lastLoadedSortMode: this.lastLoadedSortMode,
      boardKey: key
    });
  }

  private applyCachedBoard(cached: DiscoveryTabCacheEntry): void {
    this.rawDiscoveryItems = cached.rawDiscoveryItems.slice();
    this.discoveryItems = cached.discoveryItems.slice();
    this.discoveryPage = cached.discoveryPage;
    this.discoveryHasMore = cached.discoveryHasMore;
    this.lastLoadedGenreId = cached.lastLoadedGenreId;
    this.lastLoadedSortMode = cached.lastLoadedSortMode;
    this.discoveryLoading = false;
    this.discoveryLoadingMore = false;
    this.failures = [];
    this.syncActiveDiscoveryDataSource();
  }

  private scrollContentToTop(): void {
    try {
      this.discoveryScrollers[this.activeSlot].scrollTo({ xOffset: 0, yOffset: 0, animation: false });
    } catch (_) {}
    try {
      this.btListScroller.scrollToIndex(0, false);
    } catch (_) {}
  }

  private beginDiscoveryCrossFade(direction: number, frozenOutgoing?: Array<DiscoveryWorkItem>): void {
    this.transitionDir = direction >= 0 ? 1 : -1;
    const prevSlot: number = this.activeSlot;
    this.outgoingItems = frozenOutgoing !== undefined ? frozenOutgoing : this.displayedDiscoveryItems().slice();
    this.syncDiscoverySlotDataSource(prevSlot);
    const nextSlot: number = prevSlot === 0 ? 1 : 0;
    this.activeSlot = nextSlot;
    this.syncDiscoverySlotDataSource(nextSlot);
    try {
      this.discoveryScrollers[nextSlot].scrollTo({ xOffset: 0, yOffset: 0, animation: false });
    } catch (_) {}
    this.contentAlpha = 1;
    this.contentOffsetX = 0;
    this.contentOffset = 0;
  }

  private discoverySlotTransition(): TransitionEffect {
    const enter: TransitionEffect = TransitionEffect.OPACITY
      .animation({ duration: 240, curve: Curve.FastOutSlowIn })
      .combine(TransitionEffect.translate({ x: this.transitionDir * 16 })
        .animation({ duration: 240, curve: Curve.FastOutSlowIn }));
    const exit: TransitionEffect = TransitionEffect.OPACITY
      .animation({ duration: 190, curve: Curve.EaseOut })
      .combine(TransitionEffect.translate({ x: -this.transitionDir * 12 })
        .animation({ duration: 190, curve: Curve.EaseOut }));
    return TransitionEffect.asymmetric(enter, exit);
  }

  private slotItems(slot: number): Array<DiscoveryWorkItem> {
    if (slot !== this.activeSlot || this.holdOutgoingInActiveSlot) {
      return this.outgoingItems;
    }
    return this.displayedDiscoveryItems();
  }

  private switchTab(tab: AggregateTab): void {
    if (tab === this.activeTab) return;
    const prevTab: AggregateTab = this.activeTab;
    const wasBtMode: boolean = this.isBtMode();
    const direction: number = tabOrder(tab) > tabOrder(prevTab) ? 1 : -1;
    const prevItems: Array<DiscoveryWorkItem> = !wasBtMode ? this.displayedDiscoveryItems().slice() : [];
    this.saveCurrentDiscoveryCache();
    this.clearDeferredLoadingTimer();
    this.holdOutgoingInActiveSlot = false;
    this.discoveryQueryId += 1;
    this.queryId += 1;
    this.activeTab = tab;
    this.discoveryStatusFilter = 'all';
    this.selectedGenreId = 0;
    this.discoverySortMode = 'default';
    this.animeMinRating = 0;
    this.discoveryFilterOpen = false;
    this.lastLoadedGenreId = 0;
    this.lastLoadedSortMode = 'default';
    this.ownedFileHits = [];
    this.webSearchHits = [];
    this.webSearchLoading = false;
    this.webSearchProgressText = '';
    this.webPendingHttpCount = 0;
    this.filterOpen = false;
    this.selectedSites = [];
    this.selectedResolutions = [];
    this.btOnlySeeded = false;
    this.sortMode = 'latest';
    this.failures = [];
    this.activeSearchTerm = this.keyword.trim();
    this.resetSubBarScroll();

    const nextIsBtMode: boolean = this.isBtMode();
    const cached: DiscoveryTabCacheEntry | undefined = this.activeSearchTerm.length === 0 && !nextIsBtMode
      ? this.discoveryBoardCache.get(this.currentBoardKey(tab))
      : undefined;
    if (cached !== undefined) {
      this.applyCachedBoard(cached);
      if (!wasBtMode) {
        this.beginDiscoveryCrossFade(direction, prevItems);
      } else {
        this.transitionDir = direction >= 0 ? 1 : -1;
        this.contentAlpha = 1;
        this.contentOffsetX = 0;
        this.contentOffset = 0;
        this.scrollContentToTop();
      }
      return;
    }

    if (!nextIsBtMode) {
      if (!wasBtMode && prevItems.length > 0) {
        this.outgoingItems = prevItems;
        this.holdOutgoingInActiveSlot = true;
        this.syncActiveDiscoveryDataSource();
        this.discoveryLoading = false;
        this.discoveryLoadingMore = false;
        this.transitionDir = direction >= 0 ? 1 : -1;
        this.contentAlpha = 1;
        this.contentOffsetX = 0;
        this.contentOffset = 0;
        void this.loadActiveTab(direction, prevItems);
        return;
      }
      this.rawDiscoveryItems = [];
      this.discoveryItems = [];
      this.syncActiveDiscoveryDataSource();
      this.discoveryPage = 1;
      this.discoveryHasMore = false;
      this.discoveryLoading = true;
      this.discoveryLoadingMore = false;
      this.transitionDir = direction >= 0 ? 1 : -1;
      this.contentAlpha = 1;
      this.contentOffsetX = 0;
      this.contentOffset = 0;
      this.scrollContentToTop();
      void this.loadActiveTab();
      return;
    }

    this.transitionDir = direction >= 0 ? 1 : -1;
    this.contentAlpha = 1;
    this.contentOffsetX = 0;
    this.contentOffset = 0;
    this.scrollContentToTop();
    void this.loadActiveTab();
  }

  private async loadActiveTab(pendingCrossFadeDir?: number, frozenOutgoing?: Array<DiscoveryWorkItem>): Promise<void> {
    const expectedTab: AggregateTab = this.activeTab;
    const expectedQueryId: number = this.discoveryQueryId;
    if (this.activeTab === 'tv' || this.activeTab === 'movie') {
      const key: string | undefined = peekTmdbKey() ?? await loadTmdbKey().catch((): undefined => undefined);
      if (!this.alive || this.activeTab !== expectedTab || this.discoveryQueryId !== expectedQueryId) return;
      this.applyTmdbKey(key);
    }
    if (this.isBtMode()) {
      this.clearDeferredLoadingTimer();
      this.holdOutgoingInActiveSlot = false;
      await this.query();
      return;
    }
    await this.loadDiscovery(pendingCrossFadeDir, frozenOutgoing);
  }

  private handleSearchInput(value: string): void {
    this.keyword = value;
    if (value.trim().length === 0 && this.activeSearchTerm.length > 0) {
      this.activeSearchTerm = '';
      this.ownedFileHits = [];
      this.webSearchHits = [];
      this.webSearchLoading = false;
      this.webSearchProgressText = '';
      this.webPendingHttpCount = 0;
      this.resetSubBarScroll();
      void this.loadActiveTab();
    }
  }

  private submitSearch(): void {
    this.activeSearchTerm = this.keyword.trim();
    this.resetSubBarScroll();
    void this.loadActiveTab();
  }

  private async loadDiscovery(pendingCrossFadeDir?: number, frozenOutgoing?: Array<DiscoveryWorkItem>): Promise<void> {
    const id: number = ++this.discoveryQueryId;
    this.clearDeferredLoadingTimer();
    const hasPendingCrossFade: boolean = pendingCrossFadeDir !== undefined;
    const crossFadeDir: number = pendingCrossFadeDir ?? 1;
    const prevItems: Array<DiscoveryWorkItem> = hasPendingCrossFade
      ? (frozenOutgoing !== undefined ? frozenOutgoing : this.displayedDiscoveryItems().slice())
      : [];
    if (hasPendingCrossFade && prevItems.length > 0) {
      this.outgoingItems = prevItems;
      this.holdOutgoingInActiveSlot = true;
      this.syncActiveDiscoveryDataSource();
      this.discoveryLoading = false;
      this.deferredLoadingTimer = setTimeout((): void => {
        this.deferredLoadingTimer = -1;
        if (!this.alive || this.discoveryQueryId !== id) return;
        this.discoveryLoading = true;
      }, DEFERRED_LOADING_MS);
    } else {
      this.holdOutgoingInActiveSlot = false;
      this.discoveryLoading = true;
    }
    this.discoveryLoadingMore = false;
    this.failures = [];
    const term: string = this.activeSearchTerm;
    const cacheDir: string = this.context().cacheDir;
    try {
      if (this.activeTab === 'anime') {
        if (term.length > 0) {
          const entries: Array<BangumiCalendarEntry> = await searchBangumiAnime(term);
          if (!this.alive || this.discoveryQueryId !== id) return;
          this.clearDeferredLoadingTimer();
          this.rawDiscoveryItems = [];
          this.discoveryPage = 1;
          this.discoveryHasMore = false;
          this.discoveryItems = entries.map((entry: BangumiCalendarEntry): DiscoveryWorkItem => bangumiEntryToWorkItem(entry));
          this.discoveryLoading = false;
          this.holdOutgoingInActiveSlot = false;
          if (hasPendingCrossFade) {
            this.beginDiscoveryCrossFade(crossFadeDir, prevItems);
          } else {
            this.syncActiveDiscoveryDataSource();
          }
        } else {
          if (this.calendarDays.length === 0) {
            const days: Array<BangumiCalendarDay> = await fetchBangumiCalendar(cacheDir);
            if (!this.alive || this.discoveryQueryId !== id) return;
            this.calendarDays = days;
          }
          this.clearDeferredLoadingTimer();
          this.rawDiscoveryItems = [];
          this.discoveryPage = 1;
          this.discoveryHasMore = false;
          this.applyAnimeWeekday(this.selectedWeekday);
          this.discoveryLoading = false;
          this.holdOutgoingInActiveSlot = false;
          if (hasPendingCrossFade) {
            this.beginDiscoveryCrossFade(crossFadeDir, prevItems);
          } else {
            this.syncActiveDiscoveryDataSource();
          }
        }
        return;
      }

      const client: TmdbClient | undefined = this.tmdbClient;
      if (client === undefined) {
        this.clearDeferredLoadingTimer();
        this.rawDiscoveryItems = [];
        this.discoveryPage = 1;
        this.discoveryHasMore = false;
        this.discoveryItems = [];
        this.discoveryLoading = false;
        this.holdOutgoingInActiveSlot = false;
        if (hasPendingCrossFade) {
          this.beginDiscoveryCrossFade(crossFadeDir, prevItems);
        } else {
          this.syncActiveDiscoveryDataSource();
        }
        return;
      }
      let rows: Array<TmdbDiscoveryItem> = [];
      let hasMore: boolean = false;
      const requestGenreId: number = this.selectedGenreId > 0 ? this.selectedGenreId : 0;
      const requestSortMode: DiscoverySortMode = this.discoverySortMode;
      const apiSortBy: TmdbDiscoverSortBy = requestSortMode === 'rating' ? 'vote_average.desc' : 'popularity.desc';
      if (this.activeTab === 'tv') {
        if (term.length > 0) {
          rows = await client.searchMedia('tv', term);
        } else if (this.tvBoard === 'all') {
          if (requestGenreId > 0 || requestSortMode === 'rating') {
            rows = await client.discoverPopular(
              'tv',
              cacheDir,
              1,
              requestGenreId > 0 ? requestGenreId : undefined,
              apiSortBy
            );
            hasMore = rows.length > 0;
          } else {
            const lists: Array<Array<TmdbDiscoveryItem>> = await Promise.all([
              client.discoverPopular('tv', cacheDir, 1),
              client.topRated('tv', cacheDir, 1)
            ]);
            rows = interleaveDiscoveryItems(lists[0], lists[1]);
            hasMore = lists[0].length > 0;
          }
        } else {
          rows = this.tvBoard === 'trending'
            ? await client.trending('tv', cacheDir, 1)
            : await client.onTheAir(cacheDir, 1);
          hasMore = rows.length > 0;
        }
      } else if (this.activeTab === 'movie') {
        if (term.length > 0) {
          rows = await client.searchMedia('movie', term);
        } else if (this.movieBoard === 'all') {
          if (requestGenreId > 0 || requestSortMode === 'rating') {
            rows = await client.discoverPopular(
              'movie',
              cacheDir,
              1,
              requestGenreId > 0 ? requestGenreId : undefined,
              apiSortBy
            );
            hasMore = rows.length > 0;
          } else {
            const lists: Array<Array<TmdbDiscoveryItem>> = await Promise.all([
              client.discoverPopular('movie', cacheDir, 1),
              client.topRated('movie', cacheDir, 1)
            ]);
            rows = interleaveDiscoveryItems(lists[0], lists[1]);
            hasMore = lists[0].length > 0;
          }
        } else {
          rows = this.movieBoard === 'trending'
            ? await client.trending('movie', cacheDir, 1)
            : await client.nowPlaying(cacheDir, 1);
          hasMore = rows.length > 0;
        }
      }
      if (!this.alive || this.discoveryQueryId !== id) return;
      this.clearDeferredLoadingTimer();
      const onAllBoard: boolean = term.length === 0 &&
        ((this.activeTab === 'tv' && this.tvBoard === 'all') ||
          (this.activeTab === 'movie' && this.movieBoard === 'all'));
      this.discoveryPage = 1;
      this.lastLoadedGenreId = onAllBoard ? requestGenreId : 0;
      this.lastLoadedSortMode = onAllBoard ? requestSortMode : 'default';
      this.rawDiscoveryItems = rows;
      this.discoveryItems = rows.map((row: TmdbDiscoveryItem): DiscoveryWorkItem => tmdbItemToWorkItem(row));
      this.discoveryHasMore = hasMore;
      this.discoveryLoading = false;
      this.holdOutgoingInActiveSlot = false;
      if (hasPendingCrossFade) {
        this.beginDiscoveryCrossFade(crossFadeDir, prevItems);
      } else {
        this.syncActiveDiscoveryDataSource();
      }
    } catch (_) {
      if (this.alive && this.discoveryQueryId === id) {
        this.clearDeferredLoadingTimer();
        this.rawDiscoveryItems = [];
        this.discoveryPage = 1;
        this.discoveryItems = [];
        this.discoveryHasMore = false;
        this.failures = [this.activeTab === 'anime' ? 'Bangumi' : 'TMDB'];
        this.discoveryLoading = false;
        this.holdOutgoingInActiveSlot = false;
        if (hasPendingCrossFade) {
          this.beginDiscoveryCrossFade(crossFadeDir, prevItems);
        } else {
          this.syncActiveDiscoveryDataSource();
        }
      }
    } finally {
      if (this.alive && this.discoveryQueryId === id) {
        this.clearDeferredLoadingTimer();
        this.discoveryLoading = false;
        this.holdOutgoingInActiveSlot = false;
        if (this.needsNonAllGenreTopUp()) {
          void this.loadMoreDiscovery();
        }
      }
    }
  }

  private isGenreFilteredDiscovery(): boolean {
    return this.selectedGenreId > 0 && (this.activeTab === 'tv' || this.activeTab === 'movie');
  }

  private needsNonAllGenreTopUp(): boolean {
    if (!this.isPagedDiscoveryBoard() || this.usesServerGenreFilter()) return false;
    if (!this.isGenreFilteredDiscovery()) return false;
    if (this.discoveryStatusFilter !== 'all') return false;
    if (!this.discoveryHasMore || this.discoveryLoading || this.discoveryLoadingMore) return false;
    return this.displayedDiscoveryItems().length < TARGET_GENRE_BATCH;
  }

  private async fetchDiscoveryPage(client: TmdbClient, cacheDir: string, page: number): Promise<Array<TmdbDiscoveryItem>> {
    const nextPage: number = page;
    const apiSortBy: TmdbDiscoverSortBy = this.discoverySortMode === 'rating' ? 'vote_average.desc' : 'popularity.desc';
    if (this.activeTab === 'tv') {
      if (this.tvBoard === 'all') {
        return client.discoverPopular(
          'tv',
          cacheDir,
          nextPage,
          this.selectedGenreId > 0 ? this.selectedGenreId : undefined,
          apiSortBy
        );
      }
      if (this.tvBoard === 'trending') {
        return client.trending('tv', cacheDir, nextPage);
      }
      return client.onTheAir(cacheDir, nextPage);
    }
    if (this.movieBoard === 'all') {
      return client.discoverPopular(
        'movie',
        cacheDir,
        nextPage,
        this.selectedGenreId > 0 ? this.selectedGenreId : undefined,
        apiSortBy
      );
    }
    if (this.movieBoard === 'trending') {
      return client.trending('movie', cacheDir, nextPage);
    }
    return client.nowPlaying(cacheDir, nextPage);
  }

  private async loadMoreDiscovery(): Promise<void> {
    if (this.discoveryLoading || this.discoveryLoadingMore || !this.discoveryHasMore) return;
    if (!this.isPagedDiscoveryBoard()) return;
    const client: TmdbClient | undefined = this.tmdbClient;
    if (client === undefined) return;
    const id: number = this.discoveryQueryId;
    const cacheDir: string = this.context().cacheDir;
    const genreFiltered: boolean = this.isGenreFilteredDiscovery();
    const maxPages: number = genreFiltered ? MAX_EXTRA_GENRE_PAGES : 1;
    const prevVisibleCount: number = this.displayedDiscoveryItems().length;
    this.discoveryLoadingMore = true;
    try {
      for (let step: number = 0; step < maxPages; step++) {
        const nextPage: number = this.discoveryPage + 1;
        const more: Array<TmdbDiscoveryItem> = await this.fetchDiscoveryPage(client, cacheDir, nextPage);
        if (!this.alive || this.discoveryQueryId !== id) return;
        if (more.length === 0) {
          this.discoveryHasMore = false;
          return;
        }
        const prevRawCount: number = this.rawDiscoveryItems.length;
        const merged: Array<TmdbDiscoveryItem> = mergeDiscoveryItems(this.rawDiscoveryItems, more);
        this.rawDiscoveryItems = merged;
        this.discoveryItems = merged.map((row: TmdbDiscoveryItem): DiscoveryWorkItem => tmdbItemToWorkItem(row));
        this.discoveryPage = nextPage;
        this.syncActiveDiscoveryDataSource();
        if (merged.length === prevRawCount) {
          this.discoveryHasMore = false;
          return;
        }
        if (!genreFiltered) {
          return;
        }
        const visibleCount: number = this.displayedDiscoveryItems().length;
        if (visibleCount - prevVisibleCount >= TARGET_GENRE_BATCH) {
          return;
        }
      }
    } catch (_) {
      if (this.alive && this.discoveryQueryId === id) {
        this.getUIContext().getPromptAction().showToast({ message: '加载失败，请重试' });
      }
    } finally {
      if (this.alive && this.discoveryQueryId === id) {
        this.discoveryLoadingMore = false;
      }
    }
  }

  private applyAnimeWeekday(weekday: number): void {
    this.selectedWeekday = weekday;
    const found: BangumiCalendarDay | undefined = this.calendarDays.find(
      (day: BangumiCalendarDay): boolean => day.weekday === weekday
    );
    this.discoveryItems = found !== undefined
      ? found.items.map((entry: BangumiCalendarEntry): DiscoveryWorkItem => bangumiEntryToWorkItem(entry))
      : [];
  }

  private badgeFor(work: DiscoveryWorkItem): OwnedBadgeKind {
    if (this.ownedSnapshot === undefined || this.snapshotVersion < 0) return 'none';
    return this.ownedSnapshot.badgeForWork(work);
  }

  private matchesDiscoveryTerm(work: DiscoveryWorkItem, lowerTerm: string): boolean {
    if (lowerTerm.length === 0) return true;
    if (work.title.toLowerCase().includes(lowerTerm)) return true;
    if (work.originalTitle !== undefined && work.originalTitle.toLowerCase().includes(lowerTerm)) return true;
    return false;
  }

  private hasSecondaryDiscoveryFilter(): boolean {
    if (this.activeTab === 'tv' || this.activeTab === 'movie') {
      return this.selectedGenreId > 0 || this.discoverySortMode === 'rating';
    }
    if (this.activeTab === 'anime') return this.animeMinRating > 0;
    return false;
  }

  private currentGenreOptions(): Array<DiscoveryGenreOption> {
    if (this.activeTab === 'movie') return TMDB_MOVIE_GENRE_OPTIONS.slice();
    if (this.activeTab === 'tv') return TMDB_TV_GENRE_OPTIONS.slice();
    return [];
  }

  private discoveryGenreLabel(genreId: number): string {
    const options: ReadonlyArray<DiscoveryGenreOption> = this.currentGenreOptions();
    for (let i: number = 0; i < options.length; i++) {
      if (options[i].id === genreId) return options[i].label;
    }
    return '题材';
  }

  private animeRatingShortLabel(value: number): string {
    for (let i: number = 0; i < ANIME_RATING_OPTIONS.length; i++) {
      if (ANIME_RATING_OPTIONS[i].value === value) return ANIME_RATING_OPTIONS[i].shortLabel;
    }
    return '评分';
  }

  private discoveryFilterCount(): number {
    let count: number = 0;
    if (this.discoveryStatusFilter !== 'all') count += 1;
    if ((this.activeTab === 'tv' || this.activeTab === 'movie') && this.selectedGenreId > 0) count += 1;
    if ((this.activeTab === 'tv' || this.activeTab === 'movie') && this.discoverySortMode === 'rating') count += 1;
    if (this.activeTab === 'anime' && this.animeMinRating > 0) count += 1;
    return count;
  }

  private hasDiscoveryFilters(): boolean {
    return this.discoveryFilterCount() > 0;
  }

  private discoveryFilterButtonLabel(): string {
    const count: number = this.discoveryFilterCount();
    if (count === 0) return '筛选';
    if (count > 1) return `筛选 · ${count}`;
    if (this.discoveryStatusFilter === 'owned') return '已有';
    if (this.discoveryStatusFilter === 'want') return '想看';
    if (this.discoveryStatusFilter === 'watched') return '看过';
    if ((this.activeTab === 'tv' || this.activeTab === 'movie') && this.selectedGenreId > 0) {
      return this.discoveryGenreLabel(this.selectedGenreId);
    }
    if ((this.activeTab === 'tv' || this.activeTab === 'movie') && this.discoverySortMode === 'rating') {
      return '按评分';
    }
    if (this.activeTab === 'anime' && this.animeMinRating > 0) {
      return this.animeRatingShortLabel(this.animeMinRating);
    }
    return '筛选';
  }

  private discoveryEmptyTitle(): string {
    if (this.discoveryStatusFilter === 'want') {
      return this.hasSecondaryDiscoveryFilter() ? '当前筛选下没有想看的作品' : '还没有标记想看的作品';
    }
    if (this.discoveryStatusFilter === 'watched') {
      return this.hasSecondaryDiscoveryFilter() ? '当前筛选下没有看过的作品' : '还没有标记看过的作品';
    }
    if (this.hasDiscoveryFilters()) {
      return this.discoveryStatusFilter === 'owned' && !this.hasSecondaryDiscoveryFilter()
        ? '当前列表暂无已有作品'
        : '当前筛选下没有匹配作品';
    }
    return '暂无内容';
  }

  private selectDiscoveryStatus(status: DiscoveryStatusFilter): void {
    if (this.discoveryStatusFilter === status) return;
    const prevStatus: DiscoveryStatusFilter = this.discoveryStatusFilter;
    this.discoveryStatusFilter = status;
    this.discoveryFilterOpen = false;
    const returningFromWatchlist: boolean = (prevStatus === 'want' || prevStatus === 'watched') &&
      (status === 'all' || status === 'owned');
    if (returningFromWatchlist && this.usesServerGenreFilter() &&
      (this.selectedGenreId !== this.lastLoadedGenreId || this.discoverySortMode !== this.lastLoadedSortMode)) {
      this.resetSubBarScroll();
      this.syncActiveDiscoveryDataSource();
      this.changeFilter((): void => {
        void this.loadDiscovery();
      });
    } else {
      this.syncActiveDiscoveryDataSource();
      this.changeFilter((): void => {});
    }
  }

  private selectGenreFilter(genreId: number): void {
    if (this.selectedGenreId === genreId) return;
    const shouldReloadServer: boolean = this.usesServerGenreFilter();
    this.selectedGenreId = genreId;
    this.discoveryFilterOpen = false;
    if (shouldReloadServer) {
      this.resetSubBarScroll();
      this.syncActiveDiscoveryDataSource();
      this.changeFilter((): void => {
        void this.loadDiscovery();
      });
    } else {
      this.syncActiveDiscoveryDataSource();
      this.changeFilter((): void => {});
      if (this.needsNonAllGenreTopUp()) {
        void this.loadMoreDiscovery();
      }
    }
  }

  private selectDiscoverySort(mode: DiscoverySortMode): void {
    if (this.discoverySortMode === mode) return;
    const shouldReloadServer: boolean = this.usesServerGenreFilter();
    this.discoverySortMode = mode;
    this.discoveryFilterOpen = false;
    if (shouldReloadServer) {
      this.resetSubBarScroll();
      this.syncActiveDiscoveryDataSource();
      this.changeFilter((): void => {
        void this.loadDiscovery();
      });
    } else {
      this.syncActiveDiscoveryDataSource();
      this.changeFilter((): void => {});
    }
  }

  private selectAnimeRating(minRating: number): void {
    if (this.animeMinRating === minRating) return;
    this.animeMinRating = minRating;
    this.discoveryFilterOpen = false;
    this.syncActiveDiscoveryDataSource();
    this.changeFilter((): void => {});
  }

  private resetDiscoveryFilters(): void {
    const inAllBoard: boolean = this.activeSearchTerm.length === 0 &&
      ((this.activeTab === 'tv' && this.tvBoard === 'all') ||
        (this.activeTab === 'movie' && this.movieBoard === 'all'));
    const shouldReloadServer: boolean =
      (this.usesServerGenreFilter() && (this.selectedGenreId > 0 || this.discoverySortMode !== 'default')) ||
      ((this.discoveryStatusFilter === 'want' || this.discoveryStatusFilter === 'watched') &&
        inAllBoard &&
        (this.lastLoadedGenreId !== 0 || this.lastLoadedSortMode !== 'default'));
    this.discoveryStatusFilter = 'all';
    this.selectedGenreId = 0;
    this.discoverySortMode = 'default';
    this.animeMinRating = 0;
    this.discoveryFilterOpen = false;
    if (shouldReloadServer) {
      this.resetSubBarScroll();
      this.syncActiveDiscoveryDataSource();
      this.changeFilter((): void => {
        void this.loadDiscovery();
      });
    } else {
      this.syncActiveDiscoveryDataSource();
      this.changeFilter((): void => {});
    }
  }

  private displayedDiscoveryItems(): Array<DiscoveryWorkItem> {
    const watchVersion: number = this.discoveryWatchMarkVersion;
    if (this.discoveryStatusFilter === 'want' || this.discoveryStatusFilter === 'watched') {
      if (this.activeTab === 'other') return [];
      const lowerTerm: string = this.activeSearchTerm.trim().toLowerCase();
      const cacheKey: string = `wl|${this.activeTab}|${this.discoveryStatusFilter}|${watchVersion}|${lowerTerm}|${this.selectedGenreId}|${this.animeMinRating}|${this.discoverySortMode}`;
      if (this.cachedDiscoveryRef === undefined && this.cachedDiscoveryKey === cacheKey) {
        return this.cachedDiscoveryList;
      }
      const marks: Array<DiscoveryWorkItem> = peekWatchMarksByCategory(this.activeTab, this.discoveryStatusFilter);
      const filtered: Array<DiscoveryWorkItem> = marks.filter((work: DiscoveryWorkItem): boolean => {
        if (!this.matchesDiscoveryTerm(work, lowerTerm)) return false;
        if ((this.activeTab === 'tv' || this.activeTab === 'movie') && this.selectedGenreId > 0) {
          return work.genreIds !== undefined && work.genreIds.includes(this.selectedGenreId);
        }
        if (this.activeTab === 'anime' && this.animeMinRating > 0) {
          return (work.rating ?? 0) >= this.animeMinRating;
        }
        return true;
      });
      const result: Array<DiscoveryWorkItem> =
        (this.activeTab === 'tv' || this.activeTab === 'movie') && this.discoverySortMode === 'rating'
          ? filtered.slice().sort((a: DiscoveryWorkItem, b: DiscoveryWorkItem): number =>
              (b.rating ?? -1) - (a.rating ?? -1))
          : filtered;
      this.cachedDiscoveryRef = undefined;
      this.cachedDiscoveryKey = cacheKey;
      this.cachedDiscoveryList = result;
      return result;
    }
    const rawDiscovery: Array<DiscoveryWorkItem> = UIUtils.getTarget(this.discoveryItems);
    const serverSortedRating: boolean = this.usesServerGenreFilter() && this.discoverySortMode === 'rating' &&
      this.lastLoadedSortMode === 'rating';
    const sortByRatingClient: boolean = (this.activeTab === 'tv' || this.activeTab === 'movie') &&
      this.discoverySortMode === 'rating' && !serverSortedRating;
    const noFilter: boolean = this.discoveryStatusFilter === 'all' && this.selectedGenreId === 0 &&
      this.animeMinRating === 0 && !sortByRatingClient;
    const key: string = `${this.activeTab}|${this.discoveryStatusFilter}|${this.selectedGenreId}|${this.animeMinRating}|${this.discoverySortMode}|${this.lastLoadedSortMode}|${this.snapshotVersion}|${this.lastLoadedGenreId}|${this.usesServerGenreFilter() ? '1' : '0'}`;
    if (this.cachedDiscoveryRef === rawDiscovery && this.cachedDiscoveryKey === key) {
      return noFilter ? this.discoveryItems : this.cachedDiscoveryList;
    }
    const serverFilteredGenre: boolean = this.usesServerGenreFilter() && this.selectedGenreId > 0 &&
      this.lastLoadedGenreId === this.selectedGenreId;
    const base: Array<DiscoveryWorkItem> = noFilter
      ? rawDiscovery
      : rawDiscovery.filter((work: DiscoveryWorkItem): boolean => {
          if (this.discoveryStatusFilter === 'owned' && this.badgeFor(work) === 'none') {
            return false;
          }
          if (this.activeTab === 'anime' && this.animeMinRating > 0) {
            if ((work.rating ?? 0) < this.animeMinRating) return false;
          }
          if ((this.activeTab === 'tv' || this.activeTab === 'movie') && this.selectedGenreId > 0) {
            if (serverFilteredGenre) {
              if (work.genreIds !== undefined && !work.genreIds.includes(this.selectedGenreId)) return false;
            } else {
              if (work.genreIds === undefined || !work.genreIds.includes(this.selectedGenreId)) return false;
            }
          }
          return true;
        });
    const result: Array<DiscoveryWorkItem> = sortByRatingClient
      ? base.slice().sort((a: DiscoveryWorkItem, b: DiscoveryWorkItem): number =>
          (b.rating ?? -1) - (a.rating ?? -1))
      : base;
    this.cachedDiscoveryRef = rawDiscovery;
    this.cachedDiscoveryKey = key;
    this.cachedDiscoveryList = result;
    return noFilter ? this.discoveryItems : result;
  }

  private async resolvePoster(path: string): Promise<string | undefined> {
    if (this.tmdbClient === undefined) return undefined;
    const filePath: string | undefined = await this.tmdbClient.poster(path);
    if (filePath !== undefined && filePath.length > 0) {
      this.cachePosterPath(`tmdb:${path}`, filePath);
    }
    return filePath;
  }

  private async resolveRemotePoster(url: string): Promise<string | undefined> {
    const filePath: string | undefined = await fetchBangumiPoster(url, this.context().cacheDir);
    if (filePath !== undefined && filePath.length > 0) {
      this.cachePosterPath(`remote:${url}`, filePath);
    }
    return filePath;
  }

  private openWorkDetail(work: DiscoveryWorkItem): void {
    openAggregateDetail(this.getUIContext(), {
      work,
      snapshot: this.ownedSnapshot,
      settings: this.settings,
      onPlayBt: this.onPlay
    });
  }

  private async query(): Promise<void> {
    const id: number = ++this.queryId;
    this.loading = true;
    this.items = [];
    this.failures = [];
    this.failedSiteIds = new Set<BtSiteId>();
    this.ownedFileHits = [];
    this.webSearchHits = [];
    this.webSearchLoading = false;
    this.webSearchProgressText = '';
    this.webPendingHttpCount = 0;
    const term: string = this.keyword.trim();
    const category: BtSourceCategory = this.currentBtCategory();
    this.searchProgress = term === '' ? '正在获取资源…' : '正在搜索资源…';
    if (category === 'other' && term.length > 0) {
      void searchOwnedFiles(this.context(), term, this.ownedSnapshot).then((hits: Array<OwnedMediaMatch>): void => {
        if (this.alive && this.queryId === id) this.ownedFileHits = hits;
      }).catch((): void => {});
    }
    if (term.length > 0) {
      this.webSearchLoading = true;
      const progressiveHits: Array<VodWebFallbackHit> = [];
      const seenKeys: Set<string> = new Set<string>();
      const appendGroupHits = (group: VodWebSourceMatchGroup): void => {
        const limit: number = Math.min(group.candidates.length, 6);
        for (let j: number = 0; j < limit; j++) {
          const cand = group.candidates[j];
          const key: string = `${group.rule.id}|${cand.detailUrl}`;
          if (seenKeys.has(key)) continue;
          seenKeys.add(key);
          progressiveHits.push({
            key,
            sourceId: group.rule.id,
            sourceName: group.rule.name,
            title: cand.title,
            detailUrl: cand.detailUrl,
            category
          });
        }
      };
      void VodSourceService.searchWebWorks(
        term,
        category,
        this.context().cacheDir,
        undefined,
        undefined,
        VodSourceService.getSessionAllowedHttpRuleIds(),
        false,
        (group: VodWebSourceMatchGroup): void => {
          if (!this.alive || this.queryId !== id) return;
          appendGroupHits(group);
          this.webSearchHits = progressiveHits.slice();
        },
        (): boolean => !this.alive || this.queryId !== id,
        (completed: number, total: number): void => {
          if (!this.alive || this.queryId !== id) return;
          this.webSearchProgressText = total > 0 ? `${completed}/${total}` : '';
        }
      )
        .then((webResult: VodWebSearchResult): void => {
          if (!this.alive || this.queryId !== id) return;
          for (let i: number = 0; i < webResult.groups.length; i++) {
            appendGroupHits(webResult.groups[i]);
          }
          this.webSearchHits = progressiveHits.slice();
          this.webPendingHttpCount = webResult.pendingHttpRules.length;
        })
        .catch((): void => {})
        .finally((): void => {
          if (this.alive && this.queryId === id) {
            this.webSearchLoading = false;
            this.webSearchProgressText = '';
          }
        });
    }
    const endpoints: BtEndpoints = { mikanBaseUrl: this.mikanBaseUrl, dmhyBaseUrl: this.dmhyBaseUrl };
    try {
      const result: BtSearchResult = await BtSourceService.queryByCategory(
        this.keyword,
        category,
        'all',
        endpoints,
        this.context().cacheDir,
        (batch: BtSearchResult, completed: number, total: number): boolean => {
          if (!this.alive || this.queryId !== id) return false;
          this.showSearchBatch(batch);
          this.searchProgress = `已查询 ${completed} / ${total} 个数据源`;
          return true;
        }
      );
      if (!this.alive || this.queryId !== id) return;
      this.showSearchBatch(result);
      const validSourceIds: Set<BtSiteId> = new Set<BtSiteId>(
        this.availableBtSources()
          .filter((opt: BtSourceFilterOption): boolean => opt.state === 'ready')
          .map((opt: BtSourceFilterOption): BtSiteId => opt.id)
      );
      this.selectedSites = this.selectedSites.filter((siteId: BtSiteId): boolean => validSourceIds.has(siteId));
      this.pruneIncompatibleBtFilters();
    } catch (_) {
      if (this.alive && this.queryId === id) this.failures = ['数据源'];
    } finally {
      if (this.alive && this.queryId === id) this.loading = false;
    }
  }

  private showSearchBatch(result: BtSearchResult): void {
    this.items = result.items;
    this.sources = result.sources;
    this.failedSiteIds = new Set<BtSiteId>(result.failedSites);
    this.failures = result.failedSites.map((site: BtSiteId): string =>
      result.sources.find((rule: BtSourceRule): boolean => rule.id === site)?.name ?? '数据源');
  }

  private context(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext;
  }

  private cancel(): void {
    this.attemptId += 1;
    const session: BtStreamSession | undefined = this.session;
    this.session = undefined;
    this.downloadTitle = '';
    this.manualTorrent = undefined;
    this.source = undefined;
    this.metadata = undefined;
    this.locations = [];
    this.nextLocation = 0;
    this.indices = [];
    this.targetDialog?.close();
    if (session !== undefined) void session.stop();
  }

  private checkAttempt(id: number): void {
    if (!this.alive || id !== this.attemptId) throw new Error('BT_CANCELLED');
  }

  private async prepare(id: number, mode: BtPickMode): Promise<TorrentMetadata> {
    let failure: Error = new Error('BT_TORRENT_FAILED');
    while (this.nextLocation < this.locations.length || (this.nextLocation === 0 && this.manualTorrent !== undefined)) {
      this.checkAttempt(id);
      const bytes: ArrayBuffer | undefined = this.manualTorrent;
      const location: BtResourceLocation | undefined = this.locations[this.nextLocation++];
      const session: BtStreamSession = new BtStreamSession(this.context(), this.cacheLimitMb * 1024 * 1024, mode === 'download');
      this.session = session;
      try {
        const source: BtSourceInput = bytes !== undefined || location === undefined ? { torrentBytes: bytes } : location.torrent
          ? { torrentBytes: await MikanClient.downloadTorrent(location.url) } : { magnet: location.url };
        this.checkAttempt(id);
        const metadata: TorrentMetadata = await session.prepare(source, this.trackerUrl);
        this.checkAttempt(id);
        this.source = source;
        this.metadata = metadata;
        return metadata;
      } catch (error) {
        failure = error as Error;
        await session.stop();
        this.checkAttempt(id);
        this.session = undefined;
        if (failure.message === 'BT_DIRECT_NETWORK') throw failure;
      }
    }
    throw failure;
  }

  private pick(item: BtMergedResourceItem, mode: BtPickMode): void {
    this.cancel();
    this.downloadTitle = item.title;
    this.locations = btResourceLocations(item.offers);
    this.openFiles(mode);
  }

  private openAddLink(): void {
    this.addLinkDialog = new CustomDialogController({
      builder: BtAddLinkDialog({
        onSubmit: (source: BtManualSource, action: BtManualAction): void => {
          this.cancel();
          this.manualTorrent = source.torrentBytes;
          if (source.torrentBytes === undefined && source.url !== undefined) {
            this.locations = [{ url: source.url, torrent: source.torrent }];
          }
          this.openFiles(action === 'stream' ? 'play' : 'download');
        }
      }),
      customStyle: true, alignment: DialogAlignment.Center
    });
    this.addLinkDialog.open();
  }

  private openFiles(mode: BtPickMode): void {
    const id: number = this.attemptId;
    this.filesDialog = new CustomDialogController({
      builder: BtFilePickerDialog({
        mode, defaultDirName: this.defaultDownloadDirUri ? displayNameFromUri(this.defaultDownloadDirUri) : '',
        taskTitle: this.downloadTitle,
        load: (): Promise<TorrentMetadata> => {
          this.nextLocation = 0;
          return this.prepare(id, mode);
        },
        peerCount: (): number => this.session?.status()?.numPeers ?? 0,
        onPickPlay: (index: number, title: string): void => this.buffer(id, index, title),
        onPickDownload: (indices: Array<number>, useDefault: boolean, keepRootFolder?: boolean): void => {
          if (!this.alive || this.attemptId !== id) return;
          this.indices = indices;
          this.keepRootFolder = keepRootFolder !== false;
          const session: BtStreamSession | undefined = this.session;
          this.session = undefined;
          void session?.stop();
          void this.selectDownloadTarget(id, useDefault);
        },
        onCancel: (): void => this.cancel()
      }),
      customStyle: true, alignment: DialogAlignment.Center, autoCancel: false,
      onWillDismiss: (action: DismissDialogAction): void => { this.cancel(); action.dismiss(); }
    });
    this.filesDialog.open();
  }

  private async startSelected(id: number, file: TorrentFileInfo): Promise<BtStreamPlayback> {
    this.checkAttempt(id);
    let metadata: TorrentMetadata | undefined = this.session === undefined ? undefined : this.metadata;
    if (this.session === undefined) this.nextLocation = 0;
    for (;;) {
      if (metadata === undefined) metadata = await this.prepare(id, 'play');
      const session: BtStreamSession | undefined = this.session;
      if (session === undefined) throw new Error('BT_TASK_MISSING');
      try {
        const index: number = matchBtSelectedFiles([file], metadata.files)[0].index;
        return await session.start(index, this.rememberPosition, this.prebufferMb);
      } catch (error) {
        const failure: Error = error as Error;
        const code: string = typeof error === 'string' ? error : failure.message;
        if (code === 'BT_CANCELLED' || !this.alive || id !== this.attemptId) {
          await session.stop();
          if (this.session === session) this.session = undefined;
          throw failure;
        }
        if (this.nextLocation >= this.locations.length) {
          throw failure;
        }
        await session.stop();
        this.checkAttempt(id);
        this.session = undefined;
        metadata = undefined;
      }
    }
  }

  private buffer(id: number, index: number, title: string): void {
    if (!this.alive || this.attemptId !== id) return;
    const file: TorrentFileInfo | undefined = this.metadata?.files.find((entry: TorrentFileInfo): boolean => entry.index === index);
    if (file === undefined) return;
    this.bufferDialog = new CustomDialogController({
      builder: BtBufferDialog({
        title, prebufferTargetBytes: this.prebufferMb * 1024 * 1024, start: (): Promise<BtStreamPlayback> => this.startSelected(id, file),
        status: () => this.session?.status(), onCancel: (): void => this.cancel(),
        onPlay: (playback: BtStreamPlayback): void => {
          if (!this.alive || this.attemptId !== id) {
            void playback.stop();
            return;
          }
          this.session = undefined;
          notifyPlaybackHistoryChanged();
          this.onPlay(playback);
        }
      }),
      customStyle: true, alignment: DialogAlignment.Center, autoCancel: false,
      onWillDismiss: (action: DismissDialogAction): void => { this.cancel(); action.dismiss(); }
    });
    this.bufferDialog.open();
  }

  private async selectDownloadTarget(id: number, useDefault: boolean): Promise<void> {
    const defaultUri: string = this.defaultDownloadDirUri;
    if (!this.alive || this.attemptId !== id) return;
    if (useDefault && defaultUri !== '') {
      await this.download(defaultUri);
      return;
    }
    this.targetDialog = new CustomDialogController({
      builder: LocalTargetSheet({
        title: '选择保存位置',
        folders: this.folders,
        onClose: (): void => this.cancel(),
        onSelect: (uri?: string): void => { void this.download(uri); }
      }),
      customStyle: true,
      alignment: DialogAlignment.Center,
      onWillDismiss: (action: DismissDialogAction): void => { this.cancel(); action.dismiss(); }
    });
    this.targetDialog.open();
  }

  private async download(selectedUri?: string): Promise<void> {
    const source: BtSourceInput | undefined = this.source;
    const fileIndices: Array<number> = this.indices;
    if (source === undefined || fileIndices.length === 0) return;
    const context: common.UIAbilityContext = this.context();
    const attempt = this.attemptId;
    let folder: PickedLocalFolder | undefined;
    try {
      if (selectedUri === undefined) {
        folder = await this.localFolders.pickWritableFolder(context);
      } else {
        await this.localFolders.writablePath(selectedUri);
        folder = { uri: selectedUri, title: this.folders.find((entry: SavedLocalFolder): boolean =>
          entry.uri === selectedUri)?.title ?? displayNameFromUri(selectedUri) };
      }
    } catch (error) {
      if (this.alive && this.attemptId === attempt) {
        const message = (error as Error).message === 'FOLDER_PERMISSION_FAILED' ?
          '目录不可写，请重新选择并授权' : '无法访问所选目录，请重新选择';
        this.getUIContext().getPromptAction().showToast({ message });
        void this.selectDownloadTarget(attempt, false);
      }
      return;
    }
    if (!(this.alive && this.attemptId === attempt)) return;
    if (folder === undefined) {
      void this.selectDownloadTarget(attempt, false);
      return;
    }
    const selected = new Set<number>(fileIndices);
    const selectedFiles: Array<TorrentFileInfo> = this.metadata?.files.filter(
      (file: TorrentFileInfo): boolean => selected.has(file.index)) ?? [];
    const infoHash: string | undefined = this.metadata?.infoHash;
    const keepRootFolder: boolean = this.keepRootFolder;
    const alternatives: Array<BtResourceLocation> = this.locations.slice(this.nextLocation);
    const title: string = this.downloadTitle || this.metadata?.name.trim() ||
      (selectedFiles[0] !== undefined ? sanitizeTorrentFileName(selectedFiles[0].path) : '') || 'BT 下载任务';
    this.cancel();
    try {
      await BtDownloadManager.get(context).enqueue({
        magnet: source.magnet, torrentBytes: source.torrentBytes, title, fileIndices,
        alternativeLocations: alternatives, selectedFiles, infoHash,
        targetDirUri: folder.uri, targetFolderName: folder.title, trackerUrl: this.trackerUrl, keepRootFolder
      });
      if (this.alive) this.getUIContext().getPromptAction().showToast({ message: '已加入下载队列' });
    } catch (error) {
      if (this.alive) this.getUIContext().getPromptAction().showToast({ message: formatBtErrorMessage(error as Error) });
    }
  }

  private toggleFilterValue(list: Array<string>, value: string): Array<string> {
    return list.includes(value) ? list.filter((entry: string): boolean => entry !== value) : list.concat([value]);
  }

  private mergedBtItems(): Array<BtMergedResourceItem> {
    const rawItems: Array<BtResourceItem> = UIUtils.getTarget(this.items);
    if (this.cachedMergedRef === rawItems) {
      return this.cachedMergedList;
    }
    const sortedRaw: Array<BtResourceItem> = rawItems.slice().sort(
      (a: BtResourceItem, b: BtResourceItem): number => (b.pubDateMs ?? 0) - (a.pubDateMs ?? 0)
    );
    const merged: Array<BtMergedResourceItem> = mergeCrossSiteItems(sortedRaw);
    this.cachedMergedRef = rawItems;
    this.cachedMergedList = merged;
    return merged;
  }

  private btSourceOptionLabel(opt: BtSourceFilterOption): string {
    if (opt.state === 'ready') return `${opt.name} (${opt.count})`;
    if (opt.state === 'failed') return `${opt.name} (失败)`;
    if (opt.state === 'need_keyword') return `${opt.name} (需搜索)`;
    return `${opt.name} (0)`;
  }

  private availableBtSources(): Array<BtSourceFilterOption> {
    const rawItems: Array<BtResourceItem> = UIUtils.getTarget(this.items);
    const rawSources: Array<BtSourceRule> = UIUtils.getTarget(this.sources);
    const isEmptyKeyword: boolean = this.keyword.trim().length === 0;
    const failedKey: string = Array.from(this.failedSiteIds).sort().join('\u0001');
    const cacheKey: string = `${isEmptyKeyword ? '1' : '0'}|${failedKey}`;
    if (this.cachedSourcesRef === rawItems && this.cachedSourcesRulesRef === rawSources &&
      this.cachedSourcesKey === cacheKey) {
      return this.cachedSourcesList;
    }
    const merged: Array<BtMergedResourceItem> = this.mergedBtItems();
    const counts: Map<BtSiteId, number> = new Map<BtSiteId, number>();
    const names: Map<BtSiteId, string> = new Map<BtSiteId, string>();
    for (let i: number = 0; i < this.sources.length; i++) {
      names.set(this.sources[i].id, this.sources[i].name);
    }
    for (let i: number = 0; i < merged.length; i++) {
      const offers: Array<BtResourceOffer> = merged[i].offers;
      const seenInItem: Set<BtSiteId> = new Set<BtSiteId>();
      for (let j: number = 0; j < offers.length; j++) {
        const offer: BtResourceOffer = offers[j];
        if (seenInItem.has(offer.sourceId)) continue;
        seenInItem.add(offer.sourceId);
        counts.set(offer.sourceId, (counts.get(offer.sourceId) ?? 0) + 1);
        if (!names.has(offer.sourceId)) {
          names.set(offer.sourceId, offer.sourceName);
        }
      }
    }
    const ready: Array<BtSourceFilterOption> = [];
    const others: Array<BtSourceFilterOption> = [];
    for (let i: number = 0; i < this.sources.length; i++) {
      const rule: BtSourceRule = this.sources[i];
      const count: number = counts.get(rule.id) ?? 0;
      counts.delete(rule.id);
      let state: BtSourceFilterState = 'empty';
      if (count > 0) {
        state = 'ready';
      } else if (this.failedSiteIds.has(rule.id)) {
        state = 'failed';
      } else if (isEmptyKeyword && isSearchOnlyGenericJsonRule(rule)) {
        state = 'need_keyword';
      }
      const opt: BtSourceFilterOption = { id: rule.id, name: rule.name, count, state };
      if (state === 'ready') ready.push(opt);
      else others.push(opt);
    }
    counts.forEach((count: number, id: BtSiteId): void => {
      if (count > 0) {
        ready.push({ id, name: names.get(id) ?? id, count, state: 'ready' });
      }
    });
    const result: Array<BtSourceFilterOption> = ready.concat(others);
    this.cachedSourcesRef = rawItems;
    this.cachedSourcesRulesRef = rawSources;
    this.cachedSourcesKey = cacheKey;
    this.cachedSourcesList = result;
    return result;
  }

  private siteFilteredBtItems(): Array<BtMergedResourceItem> {
    const merged: Array<BtMergedResourceItem> = this.mergedBtItems();
    if (this.selectedSites.length === 0) return merged;
    return merged.filter((item: BtMergedResourceItem): boolean =>
      item.offers.some((offer: BtResourceOffer): boolean => this.selectedSites.includes(offer.sourceId)));
  }

  private availableBtResolutions(): Array<BtResolutionFilterOption> {
    const rawItems: Array<BtResourceItem> = UIUtils.getTarget(this.items);
    const sitesKey: string = this.selectedSites.join('\u0001');
    if (this.cachedResRef === rawItems && this.cachedResSitesKey === sitesKey) {
      return this.cachedResList;
    }
    const subset: Array<BtMergedResourceItem> = this.siteFilteredBtItems();
    const counts: Map<string, number> = new Map<string, number>();
    for (let i: number = 0; i < subset.length; i++) {
      const res: string | undefined = subset[i].resolution;
      if (res === undefined) continue;
      const trimmed: string = res.trim();
      if (trimmed.length === 0) continue;
      counts.set(trimmed, (counts.get(trimmed) ?? 0) + 1);
    }
    const out: Array<BtResolutionFilterOption> = [];
    counts.forEach((count: number, key: string): void => {
      if (count > 0) {
        out.push({ key, label: key, count });
      }
    });
    out.sort((a: BtResolutionFilterOption, b: BtResolutionFilterOption): number => {
      const rankDiff: number = resolutionRank(a.key) - resolutionRank(b.key);
      if (rankDiff !== 0) return rankDiff;
      return a.label.localeCompare(b.label);
    });
    this.cachedResRef = rawItems;
    this.cachedResSitesKey = sitesKey;
    this.cachedResList = out;
    return out;
  }

  private hasBtSeededMix(): boolean {
    const subset: Array<BtMergedResourceItem> = this.siteFilteredBtItems();
    let hasSeeded: boolean = false;
    let hasUnseeded: boolean = false;
    for (let i: number = 0; i < subset.length; i++) {
      const seeders: number | undefined = subset[i].seeders;
      if (seeders !== undefined && seeders > 0) hasSeeded = true;
      else hasUnseeded = true;
      if (hasSeeded && hasUnseeded) return true;
    }
    return false;
  }

  private pruneIncompatibleBtFilters(): void {
    const validResolutions: Set<string> = new Set<string>(
      this.availableBtResolutions().map((opt: BtResolutionFilterOption): string => opt.key)
    );
    this.selectedResolutions = this.selectedResolutions.filter((res: string): boolean => validResolutions.has(res));
    if (!this.hasBtSeededMix()) {
      this.btOnlySeeded = false;
    }
  }

  private filteredItems(): Array<BtMergedResourceItem> {
    const rawItems: Array<BtResourceItem> = UIUtils.getTarget(this.items);
    const key: string = `${this.selectedSites.join('\u0001')}|${this.selectedResolutions.join('\u0001')}|${this.btOnlySeeded ? '1' : '0'}|${this.sortMode}`;
    if (this.cachedFilteredRef === rawItems && this.cachedFilteredKey === key) {
      return this.cachedFilteredList;
    }
    const items: Array<BtMergedResourceItem> = this.siteFilteredBtItems().filter(
      (item: BtMergedResourceItem): boolean =>
        (this.selectedResolutions.length === 0 ||
          (item.resolution !== undefined && this.selectedResolutions.includes(item.resolution.trim()))) &&
        (!this.btOnlySeeded || (item.seeders ?? 0) > 0)
    );
    if (this.sortMode === 'size') {
      items.sort((a: BtMergedResourceItem, b: BtMergedResourceItem): number => (b.sizeBytes ?? 0) - (a.sizeBytes ?? 0));
    } else if (this.sortMode === 'seeders') {
      items.sort((a: BtMergedResourceItem, b: BtMergedResourceItem): number => (b.seeders ?? -1) - (a.seeders ?? -1));
    }
    this.cachedFilteredRef = rawItems;
    this.cachedFilteredKey = key;
    this.cachedFilteredList = items;
    return items;
  }

  private metaDetail(item: BtMergedResourceItem): string {
    const parts: Array<string> = [];
    if (item.subgroup !== undefined) parts.push(item.subgroup);
    if (item.resolution !== undefined) parts.push(item.resolution);
    if (item.episodeLabel !== undefined) parts.push('第 ' + item.episodeLabel + ' 集');
    if (item.sizeBytes !== undefined) parts.push(formatSize(item.sizeBytes));
    if (item.seeders !== undefined) parts.push(`${item.seeders} 做种`);
    if (item.pubDateMs !== undefined) parts.push(formatRelativeDate(item.pubDateMs));
    return parts.join(' · ');
  }

  private hasFilters(): boolean {
    return this.selectedSites.length > 0 || this.selectedResolutions.length > 0 ||
      this.btOnlySeeded || this.sortMode !== 'latest';
  }

  private resetFilters(): void {
    this.selectedSites = [];
    this.selectedResolutions = [];
    this.btOnlySeeded = false;
    this.sortMode = 'latest';
  }

  private btFilterCount(): number {
    let count: number = this.selectedSites.length + this.selectedResolutions.length;
    if (this.btOnlySeeded) count += 1;
    if (this.sortMode !== 'latest') count += 1;
    return count;
  }

  private btFilterButtonLabel(): string {
    const count: number = this.btFilterCount();
    return count > 0 ? `筛选 · ${count}` : '筛选';
  }

  private searchPlaceholder(): string {
    if (this.activeTab === 'anime') return '搜索动漫作品';
    if (this.activeTab === 'tv') return this.hasTmdbKey ? '搜索剧集' : '搜索剧集 BT 资源';
    if (this.activeTab === 'movie') return this.hasTmdbKey ? '搜索电影' : '搜索电影 BT 资源';
    return '搜索资源或已有文件';
  }

  private changeFilter(change: () => void): void {
    change();
    this.contentAlpha = 0.78;
    this.contentOffsetX = 0;
    this.contentOffset = 6;
    this.getUIContext().animateTo({ duration: Motion.fadeFast, curve: Curve.EaseOut }, (): void => { this.contentAlpha = 1; });
    this.getUIContext().animateTo({ curve: Motion.springList }, (): void => { this.contentOffset = 0; });
  }

  @Builder private filterLabel(label: string) {
    Text(label)
      .fontSize(12)
      .fontWeight(FontWeight.Medium)
      .fontColor(Tokens.textSecondary)
      .width('100%')
      .margin({ top: 4 })
  }

  @Builder private filterPopup() {
    GlassSurface({ radius: Tokens.radiusL, inPopup: true }) {
      Scroll() {
        Column({ space: Tokens.space2 }) {
          if (this.availableBtSources().length > 0) {
            this.filterLabel('数据源')
            Flex({ wrap: FlexWrap.Wrap }) {
              BtFilterChip({ label: '全部', active: this.selectedSites.length === 0,
                onTap: (): void => {
                  if (this.selectedSites.length > 0) {
                    this.changeFilter((): void => {
                      this.selectedSites = [];
                      this.pruneIncompatibleBtFilters();
                    });
                  }
                } })
              ForEach(this.availableBtSources(), (opt: BtSourceFilterOption) => {
                BtFilterChip({ label: this.btSourceOptionLabel(opt), active: this.selectedSites.includes(opt.id),
                  muted: opt.state !== 'ready',
                  onTap: (): void => {
                    if (opt.state === 'ready') {
                      this.changeFilter((): void => {
                        this.selectedSites = this.toggleFilterValue(this.selectedSites, opt.id);
                        this.pruneIncompatibleBtFilters();
                      });
                    } else if (opt.state === 'need_keyword') {
                      this.getUIContext().getPromptAction().showToast({ message: '输入关键词后即可搜索该数据源' });
                    } else if (opt.state === 'failed') {
                      this.getUIContext().getPromptAction().showToast({ message: '该数据源本次连接失败，可点击重试' });
                    } else {
                      this.getUIContext().getPromptAction().showToast({ message: '该数据源本次无匹配结果' });
                    }
                  } })
              }, (opt: BtSourceFilterOption): string => `${opt.id}:${opt.state}:${opt.count}:${this.selectedSites.includes(opt.id) ? '1' : '0'}`)
            }.width('100%')
          }
          if (this.availableBtResolutions().length > 0) {
            this.filterLabel('画质')
            Flex({ wrap: FlexWrap.Wrap }) {
              BtFilterChip({ label: '全部', active: this.selectedResolutions.length === 0,
                onTap: (): void => { if (this.selectedResolutions.length > 0) this.changeFilter((): void => { this.selectedResolutions = []; }); } })
              ForEach(this.availableBtResolutions(), (opt: BtResolutionFilterOption) => {
                BtFilterChip({ label: `${opt.label} (${opt.count})`, active: this.selectedResolutions.includes(opt.key),
                  onTap: (): void => this.changeFilter((): void => {
                    this.selectedResolutions = this.toggleFilterValue(this.selectedResolutions, opt.key);
                  }) })
              }, (opt: BtResolutionFilterOption): string => `${opt.key}:${opt.count}:${this.selectedResolutions.includes(opt.key) ? '1' : '0'}`)
            }.width('100%')
          }
          if (this.hasBtSeededMix()) {
            this.filterLabel('做种')
            Flex({ wrap: FlexWrap.Wrap }) {
              BtFilterChip({ label: '仅看有种', active: this.btOnlySeeded,
                onTap: (): void => this.changeFilter((): void => { this.btOnlySeeded = !this.btOnlySeeded; }) })
            }.width('100%')
          }
          this.filterLabel('排序')
          Flex({ wrap: FlexWrap.Wrap }) {
            BtFilterChip({ label: '最新', active: this.sortMode === 'latest',
              onTap: (): void => { if (this.sortMode !== 'latest') this.changeFilter((): void => { this.sortMode = 'latest'; }); } })
            BtFilterChip({ label: '体积', active: this.sortMode === 'size',
              onTap: (): void => { if (this.sortMode !== 'size') this.changeFilter((): void => { this.sortMode = 'size'; }); } })
            BtFilterChip({ label: '做种数', active: this.sortMode === 'seeders',
              onTap: (): void => { if (this.sortMode !== 'seeders') this.changeFilter((): void => { this.sortMode = 'seeders'; }); } })
          }.width('100%')
          Divider().color(Tokens.separator).margin({ top: 4, bottom: 2 })
          Row() {
            Button('重置筛选', { type: ButtonType.Capsule })
              .height(34)
              .padding({ left: 16, right: 16 })
              .fontSize(Tokens.fontCaption)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.hasFilters() ? Tokens.accent : Tokens.textSecondary)
              .backgroundColor(this.hasFilters() ? Tokens.accentSoft : '#0E808080')
              .enabled(this.hasFilters())
              .opacity(this.hasFilters() ? 1 : 0.72)
              .attributeModifier(new TouchFeedback(this.getUIContext()))
              .onClick((): void => this.changeFilter((): void => this.resetFilters()))
          }.width('100%').justifyContent(FlexAlign.End)
        }.width('100%').padding({ left: Tokens.space4, right: Tokens.space4, top: 14, bottom: 14 })
      }.width('100%').align(Alignment.Top).constraintSize({ maxHeight: 460 })
    }
  }

  @Builder private discoveryFilterPopup() {
    GlassSurface({ radius: Tokens.radiusL, inPopup: true }) {
      Scroll() {
        Column({ space: Tokens.space2 }) {
          this.filterLabel('状态')
          Flex({ wrap: FlexWrap.Wrap }) {
            ForEach(DISCOVERY_STATUS_OPTIONS, (opt: DiscoveryStatusOption) => {
              BtFilterChip({
                label: opt.label,
                active: this.discoveryStatusFilter === opt.key,
                onTap: (): void => this.selectDiscoveryStatus(opt.key)
              })
            }, (opt: DiscoveryStatusOption): string => `${opt.key}:${this.discoveryStatusFilter === opt.key ? '1' : '0'}`)
          }.width('100%')
          if (this.activeTab === 'movie' || this.activeTab === 'tv') {
            this.filterLabel('题材')
            Flex({ wrap: FlexWrap.Wrap }) {
              BtFilterChip({
                label: '全部',
                active: this.selectedGenreId === 0,
                onTap: (): void => this.selectGenreFilter(0)
              })
              ForEach(this.currentGenreOptions(), (genre: DiscoveryGenreOption) => {
                BtFilterChip({
                  label: genre.label,
                  active: this.selectedGenreId === genre.id,
                  onTap: (): void => this.selectGenreFilter(genre.id)
                })
              }, (genre: DiscoveryGenreOption): string => `${genre.id}:${this.selectedGenreId === genre.id ? '1' : '0'}`)
            }.width('100%')
            this.filterLabel('排序')
            Flex({ wrap: FlexWrap.Wrap }) {
              BtFilterChip({
                label: '默认',
                active: this.discoverySortMode === 'default',
                onTap: (): void => this.selectDiscoverySort('default')
              })
              BtFilterChip({
                label: '评分最高',
                active: this.discoverySortMode === 'rating',
                onTap: (): void => this.selectDiscoverySort('rating')
              })
            }.width('100%')
          } else if (this.activeTab === 'anime') {
            this.filterLabel('评分')
            Flex({ wrap: FlexWrap.Wrap }) {
              ForEach(ANIME_RATING_OPTIONS, (opt: AnimeRatingOption) => {
                BtFilterChip({
                  label: opt.label,
                  active: this.animeMinRating === opt.value,
                  onTap: (): void => this.selectAnimeRating(opt.value)
                })
              }, (opt: AnimeRatingOption): string => `${opt.value}:${this.animeMinRating === opt.value ? '1' : '0'}`)
            }.width('100%')
          }
          Divider().color(Tokens.separator).margin({ top: 4, bottom: 2 })
          Row() {
            Button('重置筛选', { type: ButtonType.Capsule })
              .height(34)
              .padding({ left: 16, right: 16 })
              .fontSize(Tokens.fontCaption)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.hasDiscoveryFilters() ? Tokens.accent : Tokens.textSecondary)
              .backgroundColor(this.hasDiscoveryFilters() ? Tokens.accentSoft : '#0E808080')
              .enabled(this.hasDiscoveryFilters())
              .opacity(this.hasDiscoveryFilters() ? 1 : 0.72)
              .attributeModifier(new TouchFeedback(this.getUIContext()))
              .onClick((): void => this.resetDiscoveryFilters())
          }.width('100%').justifyContent(FlexAlign.End)
        }.width('100%').padding({ left: Tokens.space4, right: Tokens.space4, top: 14, bottom: 14 })
      }.width('100%').align(Alignment.Top).constraintSize({ maxHeight: 460 })
    }
  }

  @Builder private btFilterButton() {
    Row() {
      TouchLightButton({
        fixedHeight: 40,
        horizontalPadding: 14,
        a11yLabel: '高级筛选',
        onTap: (): void => { this.filterOpen = !this.filterOpen; }
      }) {
        Row({ space: Tokens.space1 }) {
          Text(this.btFilterButtonLabel())
            .fontSize(Tokens.fontCaption)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.hasFilters() ? Tokens.accent : Tokens.text)
            .maxLines(1)
          SymbolGlyph($r('sys.symbol.chevron_down'))
            .fontSize(12)
            .fontColor([this.hasFilters() ? Tokens.accent : Tokens.textSecondary])
        }
        .alignItems(VerticalAlign.Center)
      }
    }
    .bindPopup(this.filterOpen, {
      builder: this.filterPopup,
      placement: Placement.BottomRight,
      width: this.narrow ? 300 : 360,
      radius: Tokens.radiusL,
      enableArrow: false,
      autoCancel: true,
      systemMaterial: immersiveMenuMaterial(this.materialEnabled, this.materialLevel),
      popupColor: canUseMaterial(this.materialEnabled, this.materialLevel) ? undefined : Tokens.surface,
      backgroundBlurStyle: canUseMaterial(this.materialEnabled, this.materialLevel) ? undefined : BlurStyle.NONE,
      transition: TransitionEffect.OPACITY.animation({ duration: Motion.fadeFast, curve: Curve.EaseOut })
        .combine(TransitionEffect.translate({ y: -8 }).animation({ curve: Motion.springPanel })),
      onStateChange: (event: PopupStateChangeParam): void => { if (!event.isVisible) this.filterOpen = false; }
    })
  }

  @Builder private discoveryFilterButton() {
    Row() {
      TouchLightButton({
        fixedHeight: 40,
        horizontalPadding: 14,
        a11yLabel: '筛选',
        onTap: (): void => { this.discoveryFilterOpen = !this.discoveryFilterOpen; }
      }) {
        Row({ space: Tokens.space1 }) {
          Text(this.discoveryFilterButtonLabel())
            .fontSize(Tokens.fontCaption)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.hasDiscoveryFilters() ? Tokens.accent : Tokens.text)
            .maxLines(1)
          SymbolGlyph($r('sys.symbol.chevron_down'))
            .fontSize(12)
            .fontColor([this.hasDiscoveryFilters() ? Tokens.accent : Tokens.textSecondary])
        }
        .alignItems(VerticalAlign.Center)
      }
    }
    .bindPopup(this.discoveryFilterOpen, {
      builder: this.discoveryFilterPopup,
      placement: Placement.BottomRight,
      width: this.narrow ? 300 : 340,
      radius: Tokens.radiusL,
      enableArrow: false,
      autoCancel: true,
      systemMaterial: immersiveMenuMaterial(this.materialEnabled, this.materialLevel),
      popupColor: canUseMaterial(this.materialEnabled, this.materialLevel) ? undefined : Tokens.surface,
      backgroundBlurStyle: canUseMaterial(this.materialEnabled, this.materialLevel) ? undefined : BlurStyle.NONE,
      transition: TransitionEffect.OPACITY.animation({ duration: Motion.fadeFast, curve: Curve.EaseOut })
        .combine(TransitionEffect.translate({ y: -8 }).animation({ curve: Motion.springPanel })),
      onStateChange: (event: PopupStateChangeParam): void => { if (!event.isVisible) this.discoveryFilterOpen = false; }
    })
  }

  @Builder private categorySegment() {
    InteractiveSegmentBar({
      items: AGGREGATE_TAB_ITEMS,
      selectedKey: this.activeTab,
      fitWidth: !this.narrow,
      itemHeight: HEADER_VP - 6,
      itemPaddingH: this.narrow ? 8 : 14,
      fontSize: Tokens.fontBody,
      onSelect: (key: string): void => this.switchTab(parseAggregateTab(key))
    })
  }

  @Builder private searchCapsule() {
    GlassSurface({ radius: HEADER_VP / 2, fillHeight: true, translucent: true, interactive: true }) {
      Row({ space: Tokens.space2 }) {
        SymbolGlyph($r('sys.symbol.magnifyingglass')).fontSize(19).fontWeight(FontWeight.Medium).fontColor([Tokens.textSecondary])
        TextInput({ placeholder: this.searchPlaceholder(), text: this.keyword })
          .layoutWeight(1).constraintSize({ minWidth: 0 }).height('100%').padding({ left: 0, right: 0 }).backgroundColor(Color.Transparent)
          .fontSize(Tokens.fontBody).fontColor(Tokens.text).placeholderColor(Tokens.textSecondary)
          .enterKeyType(EnterKeyType.Search).cancelButton({ style: CancelButtonStyle.INPUT })
          .maxLength(120).accessibilityText(this.searchPlaceholder())
          .onChange((value: string): void => this.handleSearchInput(value))
          .onSubmit((): void => this.submitSearch())
        Button('搜索', { type: ButtonType.Capsule }).height(38).fontSize(Tokens.fontCaption)
          .padding({ left: this.narrow ? 10 : 14, right: this.narrow ? 10 : 14 }).flexShrink(0)
          .fontColor(Color.White).backgroundColor(Tokens.accentFill).onClick((): void => this.submitSearch())
      }.width('100%').height('100%').alignItems(VerticalAlign.Center).padding({ left: Tokens.space3, right: Tokens.space1 })
    }
  }

  @Builder private header() {
    Column({ space: Tokens.space2 }) {
      Row({ space: Tokens.space2 }) {
        if (this.showSidebarButton) {
          Row() {
            TouchLightButton({
              fixedWidth: HEADER_VP, fixedHeight: HEADER_VP,
              a11yLabel: '显示侧栏',
              onTap: (): void => this.onShowSidebar()
            }) {
              SymbolGlyph($r('sys.symbol.line_3_horizontal'))
                .fontSize(22).fontWeight(FontWeight.Bold).fontColor([Tokens.text])
            }
          }.width(HEADER_VP).height(HEADER_VP).flexShrink(0)
            .transition(TransitionEffect.OPACITY.animation({ duration: Motion.fadeFast, curve: Curve.EaseOut })
              .combine(TransitionEffect.scale({ x: 0.85, y: 0.85 }).animation({ curve: Motion.springPanel })))
        }
        if (!this.narrow) {
          Row() {
            this.categorySegment()
          }.height(HEADER_VP).flexShrink(0)
        }
        Row() {
          this.searchCapsule()
        }.layoutWeight(1).constraintSize({ minWidth: 0 }).height(HEADER_VP)
        if (this.narrow) {
          Stack({ alignContent: Alignment.TopEnd }) {
            TouchLightButton({
              fixedWidth: HEADER_VP, fixedHeight: HEADER_VP,
              a11yLabel: '下载管理',
              onTap: (): void => this.onDownloads()
            }) {
              SymbolGlyph($r('sys.symbol.arrow_down_to_line'))
                .fontSize(22).fontWeight(FontWeight.Bold).fontColor([Tokens.text])
            }
            if (transferActiveCount(this.activeDownloads, this.copyTransfer) > 0) {
              Text(`${transferActiveCount(this.activeDownloads, this.copyTransfer)}`)
                .fontSize(10).fontWeight(FontWeight.Medium).fontColor(Color.White)
                .backgroundColor(Tokens.accentFill)
                .borderRadius(8)
                .constraintSize({ minWidth: 16, minHeight: 16 })
                .padding({ left: 4, right: 4 })
                .textAlign(TextAlign.Center)
                .margin({ top: 4, right: 4 })
                .hitTestBehavior(HitTestMode.None)
            }
          }.width(HEADER_VP).height(HEADER_VP).flexShrink(0).clip(false)
        }
      }.width('100%')
      if (this.narrow) {
        Row() {
          this.categorySegment()
        }.width('100%').height(HEADER_VP)
      }
      Column() {
        this.subControlRow()
      }
      .width('100%')
      .opacity(this.subBarVisible ? 1 : 0)
      .translate({ y: this.subBarVisible ? 0 : -16 })
      .animation({ duration: 260, curve: Curve.FastOutSlowIn })
      .hitTestBehavior(this.subBarVisible ? HitTestMode.Default : HitTestMode.None)
    }
    .width('100%').padding({ left: Tokens.space3, right: Tokens.space3, top: this.topInset + Tokens.space3 })
    .onAreaChange((_old: Area, area: Area): void => {
      const h: number = Number(area.height);
      if (Number.isFinite(h) && h > 0) this.barHeight = h;
    })
    .zIndex(2)
  }

  @Builder private actionButtons(item: BtMergedResourceItem) {
    Row({ space: Tokens.space2 }) {
      ImmersivePressSurface({
        bgColor: Tokens.accentFill,
        radius: ACTION_PILL_HEIGHT / 2,
        fixedHeight: ACTION_PILL_HEIGHT,
        a11yLabel: '播放',
        onTap: (): void => this.pick(item, 'play')
      }) {
        Row({ space: Tokens.space1 }) {
          SymbolGlyph($r('sys.symbol.play_fill')).fontSize(14).fontColor([Color.White])
          Text('播放').fontColor(Color.White).fontSize(Tokens.fontCaption).fontWeight(FontWeight.Medium)
        }.padding({ left: 14, right: 14 })
      }
      ImmersivePressSurface({
        bgColor: Tokens.accentSoft,
        radius: ACTION_PILL_HEIGHT / 2,
        fixedHeight: ACTION_PILL_HEIGHT,
        a11yLabel: '下载',
        onTap: (): void => this.pick(item, 'download')
      }) {
        Row({ space: Tokens.space1 }) {
          SymbolGlyph($r('sys.symbol.arrow_down_to_line_circle_fill')).fontSize(14).fontColor([Tokens.accent])
          Text('下载').fontColor(Tokens.accent).fontSize(Tokens.fontCaption).fontWeight(FontWeight.Medium)
        }.padding({ left: 14, right: 14 })
      }
    }
  }

  private badges(offers: ReadonlyArray<BtResourceOffer>): Array<BtResourceOffer> {
    const seen: Set<string> = new Set();
    return offers.filter((offer: BtResourceOffer): boolean => {
      if (seen.has(offer.sourceId)) return false;
      seen.add(offer.sourceId);
      return true;
    });
  }

  @Builder private cardMeta(item: BtMergedResourceItem) {
    Column({ space: Tokens.space1 }) {
      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(this.badges(item.offers), (offer: BtResourceOffer) => {
          Text(offer.sourceName).fontSize(Tokens.fontCaption).fontWeight(FontWeight.Medium)
            .fontColor(offer.sourceId === 'dmhy' ? DMHY_BADGE_TEXT : Tokens.accent)
            .backgroundColor(offer.sourceId === 'dmhy' ? DMHY_BADGE_BG : Tokens.accentSoft)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            .padding({ left: 8, right: 8, top: 2, bottom: 2 })
            .margin({ right: Tokens.space1, bottom: Tokens.space1 }).borderRadius(Tokens.radiusS)
        }, (offer: BtResourceOffer): string => offer.sourceId)
      }.width('100%')
      if (this.metaDetail(item).length > 0) {
        Text(this.metaDetail(item))
          .fontSize(Tokens.fontCaption)
          .fontColor(Tokens.textSecondary)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder private card(item: BtMergedResourceItem) {
    if (this.narrow) {
      Column({ space: Tokens.space2 }) {
        Text(item.title)
          .fontSize(Tokens.fontBody)
          .fontColor(Tokens.text)
          .fontWeight(FontWeight.Medium)
          .lineHeight(20)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        this.cardMeta(item)
        Row() {
          Blank()
          this.actionButtons(item)
        }.width('100%').margin({ top: 2 })
      }
      .width('100%')
      .padding({ left: Tokens.space4, right: Tokens.space4, top: 12, bottom: 12 })
      .alignItems(HorizontalAlign.Start)
      .backgroundColor(Tokens.card)
      .borderRadius(Tokens.radiusL)
    } else {
      Row({ space: Tokens.space4 }) {
        Column({ space: 6 }) {
          Text(item.title)
            .fontSize(Tokens.fontBody)
            .fontColor(Tokens.text)
            .fontWeight(FontWeight.Medium)
            .lineHeight(21)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          this.cardMeta(item)
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        this.actionButtons(item)
      }
      .width('100%')
      .padding({ left: Tokens.space4, right: Tokens.space4, top: 14, bottom: 14 })
      .alignItems(VerticalAlign.Center)
      .backgroundColor(Tokens.card)
      .borderRadius(Tokens.radiusL)
    }
  }

  private openWebFallbackHit(hit: VodWebFallbackHit): void {
    const workCategory: 'anime' | 'tv' | 'movie' =
      hit.category === 'movie' ? 'movie' : (hit.category === 'anime' ? 'anime' : 'tv');
    const work: DiscoveryWorkItem = {
      key: `web:${hit.key}`,
      category: workCategory,
      title: hit.title,
      aliases: [hit.title]
    };
    openAggregateDetail(this.getUIContext(), {
      work,
      snapshot: this.ownedSnapshot,
      settings: this.settings,
      onPlayBt: this.onPlay,
      vodCategory: hit.category,
      initialDetailMode: 'online',
      initialWebSourceId: hit.sourceId,
      initialWebDetailUrl: hit.detailUrl
    });
  }

  @Builder private webFallbackCard(hit: VodWebFallbackHit) {
    Row({ space: Tokens.space3 }) {
      SymbolGlyph($r('sys.symbol.play_circle_fill'))
        .fontSize(20).fontColor([Tokens.accent])
      Column({ space: 2 }) {
        Text(hit.title)
          .fontSize(Tokens.fontBody).fontColor(Tokens.text).fontWeight(FontWeight.Medium)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(hit.sourceName)
          .fontSize(Tokens.fontCaption).fontColor(Tokens.accent)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      ImmersivePressSurface({
        bgColor: Tokens.accentSoft,
        radius: ACTION_PILL_HEIGHT / 2,
        fixedHeight: 36,
        a11yLabel: '查看在线源',
        onTap: (): void => this.openWebFallbackHit(hit)
      }) {
        Row({ space: Tokens.space1 }) {
          SymbolGlyph($r('sys.symbol.play_fill')).fontSize(12).fontColor([Tokens.accent])
          Text('选线').fontColor(Tokens.accent).fontSize(Tokens.fontCaption).fontWeight(FontWeight.Medium)
        }.padding({ left: 12, right: 12 })
      }
    }
    .width('100%')
    .padding({ left: Tokens.space3, right: Tokens.space3, top: 10, bottom: 10 })
    .backgroundColor(Tokens.card)
    .borderRadius(Tokens.radiusL)
    .alignItems(VerticalAlign.Center)
    .onClick((): void => this.openWebFallbackHit(hit))
  }

  @Builder private ownedFileCard(match: OwnedMediaMatch) {
    Row({ space: Tokens.space3 }) {
      SymbolGlyph(match.sourceKind === 'local' ? $r('sys.symbol.folder_fill') : $r('sys.symbol.video_fill'))
        .fontSize(20).fontColor([Tokens.accent])
      Column({ space: 2 }) {
        Text(match.title)
          .fontSize(Tokens.fontBody).fontColor(Tokens.text).fontWeight(FontWeight.Medium)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(`${match.sourceName} · ${match.subtitle}`)
          .fontSize(Tokens.fontCaption).fontColor(Tokens.textSecondary)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      ImmersivePressSurface({
        bgColor: Tokens.accentFill,
        radius: ACTION_PILL_HEIGHT / 2,
        fixedHeight: 36,
        a11yLabel: '播放已有文件',
        onTap: (): void => { notifyPlaybackHistoryChanged(); void playOwnedMediaMatch(this.getUIContext(), this.context(), match, this.settings); }
      }) {
        Row({ space: Tokens.space1 }) {
          SymbolGlyph($r('sys.symbol.play_fill')).fontSize(12).fontColor([Color.White])
          Text('播放').fontColor(Color.White).fontSize(Tokens.fontCaption).fontWeight(FontWeight.Medium)
        }.padding({ left: 12, right: 12 })
      }
    }
    .width('100%')
    .padding({ left: Tokens.space3, right: Tokens.space3, top: 10, bottom: 10 })
    .backgroundColor(Tokens.card)
    .borderRadius(Tokens.radiusL)
    .alignItems(VerticalAlign.Center)
  }

  private weekdayItems(): Array<SegmentBarItem> {
    return WEEKDAY_IDS.map((day: number): SegmentBarItem => ({
      key: `${day}`,
      label: this.narrow ? weekdayShortLabel(day) : weekdayFullLabel(day),
      dot: this.todayId === day
    }));
  }

  @Builder private weekdaySegment() {
    InteractiveSegmentBar({
      items: this.weekdayItems(),
      selectedKey: `${this.selectedWeekday}`,
      fitWidth: false,
      itemHeight: 34,
      itemPaddingH: 4,
      fontSize: Tokens.fontCaption,
      onSelect: (key: string): void => {
        const day: number = Number(key);
        if (Number.isInteger(day) && day >= 1 && day <= 7) {
          const leavingWatchlist: boolean = this.discoveryStatusFilter === 'want' || this.discoveryStatusFilter === 'watched';
          if (day === this.selectedWeekday && !leavingWatchlist) return;
          const dir: number = day >= this.selectedWeekday ? 1 : -1;
          const prevItems: Array<DiscoveryWorkItem> = this.displayedDiscoveryItems().slice();
          this.resetSubBarScroll();
          if (this.discoveryStatusFilter === 'want' || this.discoveryStatusFilter === 'watched') {
            this.discoveryStatusFilter = 'all';
          }
          this.applyAnimeWeekday(day);
          this.beginDiscoveryCrossFade(dir, prevItems);
        }
      }
    })
  }

  @Builder private tvBoardSegment() {
    InteractiveSegmentBar({
      items: TV_BOARD_ITEMS,
      selectedKey: this.tvBoard,
      fitWidth: true,
      itemHeight: 34,
      itemPaddingH: 12,
      fontSize: Tokens.fontCaption,
      onSelect: (key: string): void => {
        const mode: TvBoardMode = parseTvBoardMode(key);
        const leavingWatchlist: boolean = this.discoveryStatusFilter === 'want' || this.discoveryStatusFilter === 'watched';
        const boardChanged: boolean = this.tvBoard !== mode;
        const needReload: boolean = boardChanged ||
          (leavingWatchlist && mode === 'all' &&
            (this.selectedGenreId !== this.lastLoadedGenreId || this.discoverySortMode !== this.lastLoadedSortMode));
        if (!boardChanged && !leavingWatchlist) return;
        const dir: number = boardChanged ? (this.tvBoardOrder(mode) > this.tvBoardOrder(this.tvBoard) ? 1 : -1) : 1;
        const prevItems: Array<DiscoveryWorkItem> = this.displayedDiscoveryItems().slice();
        if (boardChanged) {
          this.saveCurrentDiscoveryCache();
        }
        if (this.discoveryStatusFilter === 'want' || this.discoveryStatusFilter === 'watched') {
          this.discoveryStatusFilter = 'all';
        }
        this.resetSubBarScroll();
        if (!needReload) {
          this.beginDiscoveryCrossFade(dir, prevItems);
          return;
        }
        this.tvBoard = mode;
        const cacheKey: string = this.currentBoardKey('tv');
        const canUseCache: boolean = this.activeSearchTerm.length === 0 &&
          this.selectedGenreId === 0 &&
          this.discoverySortMode === 'default';
        const cached: DiscoveryTabCacheEntry | undefined = canUseCache
          ? this.discoveryBoardCache.get(cacheKey)
          : undefined;
        if (cached !== undefined) {
          this.discoveryQueryId += 1;
          this.clearDeferredLoadingTimer();
          this.holdOutgoingInActiveSlot = false;
          this.applyCachedBoard(cached);
          this.beginDiscoveryCrossFade(dir, prevItems);
          return;
        }
        void this.loadDiscovery(dir, prevItems);
      }
    })
  }

  @Builder private movieBoardSegment() {
    InteractiveSegmentBar({
      items: MOVIE_BOARD_ITEMS,
      selectedKey: this.movieBoard,
      fitWidth: true,
      itemHeight: 34,
      itemPaddingH: 12,
      fontSize: Tokens.fontCaption,
      onSelect: (key: string): void => {
        const mode: MovieBoardMode = parseMovieBoardMode(key);
        const leavingWatchlist: boolean = this.discoveryStatusFilter === 'want' || this.discoveryStatusFilter === 'watched';
        const boardChanged: boolean = this.movieBoard !== mode;
        const needReload: boolean = boardChanged ||
          (leavingWatchlist && mode === 'all' &&
            (this.selectedGenreId !== this.lastLoadedGenreId || this.discoverySortMode !== this.lastLoadedSortMode));
        if (!boardChanged && !leavingWatchlist) return;
        const dir: number = boardChanged ? (this.movieBoardOrder(mode) > this.movieBoardOrder(this.movieBoard) ? 1 : -1) : 1;
        const prevItems: Array<DiscoveryWorkItem> = this.displayedDiscoveryItems().slice();
        if (boardChanged) {
          this.saveCurrentDiscoveryCache();
        }
        if (this.discoveryStatusFilter === 'want' || this.discoveryStatusFilter === 'watched') {
          this.discoveryStatusFilter = 'all';
        }
        this.resetSubBarScroll();
        if (!needReload) {
          this.beginDiscoveryCrossFade(dir, prevItems);
          return;
        }
        this.movieBoard = mode;
        const cacheKey: string = this.currentBoardKey('movie');
        const canUseCache: boolean = this.activeSearchTerm.length === 0 &&
          this.selectedGenreId === 0 &&
          this.discoverySortMode === 'default';
        const cached: DiscoveryTabCacheEntry | undefined = canUseCache
          ? this.discoveryBoardCache.get(cacheKey)
          : undefined;
        if (cached !== undefined) {
          this.discoveryQueryId += 1;
          this.clearDeferredLoadingTimer();
          this.holdOutgoingInActiveSlot = false;
          this.applyCachedBoard(cached);
          this.beginDiscoveryCrossFade(dir, prevItems);
          return;
        }
        void this.loadDiscovery(dir, prevItems);
      }
    })
  }

  @Builder private subControlRow() {
    if (this.activeTab === 'anime' && this.activeSearchTerm.length === 0) {
      Row({ space: Tokens.space2 }) {
        Row() {
          this.weekdaySegment()
        }.layoutWeight(1).constraintSize({ minWidth: 0 })
        Row() {
          this.discoveryFilterButton()
        }.flexShrink(0)
      }.width('100%').alignItems(VerticalAlign.Center)
        .transition(TransitionEffect.OPACITY.animation({ duration: Motion.fadeFast, curve: Curve.EaseOut }))
    } else if (this.activeTab === 'tv' && this.hasTmdbKey && this.activeSearchTerm.length === 0) {
      Row({ space: Tokens.space2 }) {
        this.tvBoardSegment()
        Blank()
        this.discoveryFilterButton()
      }.width('100%').alignItems(VerticalAlign.Center)
        .transition(TransitionEffect.OPACITY.animation({ duration: Motion.fadeFast, curve: Curve.EaseOut }))
    } else if (this.activeTab === 'movie' && this.hasTmdbKey && this.activeSearchTerm.length === 0) {
      Row({ space: Tokens.space2 }) {
        this.movieBoardSegment()
        Blank()
        this.discoveryFilterButton()
      }.width('100%').alignItems(VerticalAlign.Center)
        .transition(TransitionEffect.OPACITY.animation({ duration: Motion.fadeFast, curve: Curve.EaseOut }))
    } else if (!this.isBtMode() && this.activeSearchTerm.length > 0) {
      Row({ space: Tokens.space2 }) {
        TouchLightButton({
          fixedHeight: 40,
          horizontalPadding: Tokens.space3,
          interactive: false,
          a11yLabel: `当前搜索关键词：${this.activeSearchTerm}`
        }) {
          Text(`「${this.activeSearchTerm}」`)
            .fontSize(Tokens.fontCaption)
            .fontWeight(FontWeight.Medium)
            .fontColor(Tokens.text)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .constraintSize({ maxWidth: this.narrow ? 220 : 420 })
        }
        Blank()
        this.discoveryFilterButton()
      }.width('100%').alignItems(VerticalAlign.Center)
        .transition(TransitionEffect.OPACITY.animation({ duration: Motion.fadeFast, curve: Curve.EaseOut }))
    } else if (this.activeTab === 'other') {
      Row({ space: Tokens.space2 }) {
        TouchLightButton({
          fixedHeight: 40,
          horizontalPadding: 14,
          a11yLabel: '添加磁力或种子',
          onTap: (): void => this.openAddLink()
        }) {
          Row({ space: Tokens.space1 }) {
            SymbolGlyph($r('sys.symbol.plus')).fontSize(14).fontColor([Tokens.accent])
            Text('添加磁力 / 种子')
              .fontSize(Tokens.fontCaption)
              .fontWeight(FontWeight.Medium)
              .fontColor(Tokens.accent)
              .maxLines(1)
          }
          .alignItems(VerticalAlign.Center)
        }
        Blank()
        this.btFilterButton()
      }.width('100%').alignItems(VerticalAlign.Center)
        .transition(TransitionEffect.OPACITY.animation({ duration: Motion.fadeFast, curve: Curve.EaseOut }))
    } else if ((this.activeTab === 'tv' || this.activeTab === 'movie') && !this.hasTmdbKey) {
      Row({ space: Tokens.space2 }) {
        Row() {
          GlassSurface({ radius: Tokens.radiusL, translucent: true }) {
            Row({ space: Tokens.space2 }) {
              SymbolGlyph($r('sys.symbol.video_fill')).fontSize(15).fontColor([Tokens.accent])
              Text(this.activeTab === 'tv' ? '配置 TMDB API Key 开启剧集海报墙' : '配置 TMDB API Key 开启电影海报墙')
                .fontSize(Tokens.fontCaption).fontColor(Tokens.textSecondary)
                .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
              Button('去设置', { type: ButtonType.Capsule })
                .height(30).fontSize(Tokens.fontCaption).fontColor(Tokens.accent).backgroundColor(Tokens.accentSoft)
                .onClick((): void => this.onOpenSettings())
            }
            .width('100%')
            .padding({ left: Tokens.space3, right: Tokens.space2, top: 4, bottom: 4 })
            .alignItems(VerticalAlign.Center)
          }
        }.layoutWeight(1).constraintSize({ minWidth: 0 })
        Row() {
          this.btFilterButton()
        }.flexShrink(0)
      }.width('100%').alignItems(VerticalAlign.Center)
        .transition(TransitionEffect.OPACITY.animation({ duration: Motion.fadeFast, curve: Curve.EaseOut }))
    }
  }

  @Builder private discoverySlotBody(slot: number) {
    Grid(this.discoveryScrollers[slot]) {
      if (slot === this.activeSlot && this.discoveryLoading) {
        GridItem() {
          Row({ space: Tokens.space2 }) {
            LoadingProgress().width(24).height(24).color(Tokens.accent)
            Text('正在加载…').fontSize(Tokens.fontBody).fontColor(Tokens.textSecondary)
          }.width('100%').height(Tokens.touchMin).padding({ left: Tokens.space2 })
        }
        .columnStart(0)
        .columnEnd(this.discoveryColumns() - 1)
      }
      if (slot === this.activeSlot && this.failures.length > 0 && !this.discoveryLoading) {
        GridItem() {
          Row({ space: Tokens.space2 }) {
            SymbolGlyph($r('sys.symbol.exclamationmark_triangle_fill')).fontSize(13).fontColor([Tokens.danger])
            Text(`${this.failures.join('、')}暂时无法连接`)
              .fontSize(Tokens.fontCaption).fontColor(Tokens.textSecondary).layoutWeight(1)
            Button('重试', { type: ButtonType.Capsule }).height(36).fontSize(Tokens.fontCaption)
              .fontColor(Tokens.accentFill).backgroundColor(Color.Transparent)
              .onClick((): void => { void this.loadDiscovery(); })
          }.width('100%').padding({ left: Tokens.space3, right: Tokens.space2, top: 6, bottom: 6 })
            .backgroundColor(Tokens.card).borderRadius(Tokens.radiusS).alignItems(VerticalAlign.Center)
        }
        .columnStart(0)
        .columnEnd(this.discoveryColumns() - 1)
      }
      if (this.slotItems(slot).length > 0) {
        LazyForEach(this.discoveryDataSources[slot], (row: DiscoveryWorkRow) => {
          GridItem() {
            DiscoveryPosterCard({
              work: row.work,
              title: row.work.title,
              posterUrl: row.work.posterUrl,
              tmdbPosterPath: row.work.tmdbPosterPath,
              badge: this.badgeFor(row.work),
              resolveBadge: (): OwnedBadgeKind => this.badgeFor(row.work),
              watchStatus: row.watchStatus,
              useWatchStatusProp: true,
              resolveWatchStatus: (key: string): WatchMarkStatus | undefined => peekWatchMark(key),
              onSetWatchStatus: (target: DiscoveryWorkItem, status: WatchMarkStatus | undefined): void => {
                void this.updateWorkWatchMark(target, status);
              },
              rating: row.work.rating,
              year: row.work.year,
              resolvePoster: (path: string): Promise<string | undefined> => this.resolvePoster(path),
              resolveRemotePoster: (url: string): Promise<string | undefined> => this.resolveRemotePoster(url),
              peekPosterPath: (cacheKey: string): string | undefined => this.peekPosterPath(cacheKey),
              onTap: (): void => this.openWorkDetail(row.work)
            })
          }
        }, (row: DiscoveryWorkRow): string => `${row.work.key}:${row.watchStatus ?? ''}`)
        if (slot === this.activeSlot && this.isPagedDiscoveryBoard() && this.discoveryHasMore && this.discoveryStatusFilter === 'all') {
          GridItem() {
            Row() {
              Button({ type: ButtonType.Capsule }) {
                Row({ space: Tokens.space2 }) {
                  if (this.discoveryLoadingMore) {
                    LoadingProgress().width(16).height(16).color(Tokens.accent)
                  }
                  Text(this.discoveryLoadingMore ? '加载中…' : '加载更多')
                    .fontSize(Tokens.fontCaption)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(Tokens.accent)
                }.padding({ left: Tokens.space4, right: Tokens.space4 })
              }
              .height(40)
              .backgroundColor(Tokens.accentSoft)
              .enabled(!this.discoveryLoadingMore)
              .onClick((): void => { void this.loadMoreDiscovery(); })
            }
            .width('100%')
            .justifyContent(FlexAlign.Center)
            .padding({ top: Tokens.space3, bottom: Tokens.space2 })
          }
          .columnStart(0)
          .columnEnd(this.discoveryColumns() - 1)
        }
      } else if (slot === this.activeSlot && !this.discoveryLoading) {
        GridItem() {
          Column() {
            EmptyState({
              symbol: $r('sys.symbol.compass_circle_fill'),
              title: this.discoveryEmptyTitle(),
              actionLabel: this.hasDiscoveryFilters() ? '重置筛选' : '重试',
              onAction: (): void => {
                if (this.hasDiscoveryFilters()) this.resetDiscoveryFilters();
                else void this.loadDiscovery();
              }
            })
          }.width('100%').constraintSize({ minHeight: 240 }).justifyContent(FlexAlign.Center)
        }
        .columnStart(0)
        .columnEnd(this.discoveryColumns() - 1)
      }
    }
    .columnsTemplate('1fr '.repeat(this.discoveryColumns()).trim())
    .columnsGap(Tokens.space3)
    .rowsGap(Tokens.space4)
    .cachedCount(2)
    .clipContent(ContentClipMode.BOUNDARY)
    .padding({
      left: Tokens.space4,
      right: Tokens.space4,
      top: this.barHeight + Tokens.space2,
      bottom: this.bottomInset + this.tabBarInset + Tokens.space4
    })
    .width('100%').height('100%').scrollBar(BarState.Off)
    .onAreaChange((_old: Area, area: Area): void => {
      const w: number = Number(area.width);
      if (Number.isFinite(w) && w > 0 && Math.abs(w - this.discoveryGridWidthVp) >= 1) {
        this.discoveryGridWidthVp = w;
      }
    })
    .onReachEnd((): void => {
      if (slot === this.activeSlot && this.isPagedDiscoveryBoard() &&
        this.discoveryHasMore && this.discoveryStatusFilter === 'all' &&
        !this.discoveryLoading && !this.discoveryLoadingMore) {
        void this.loadMoreDiscovery();
      }
    })
    .onDidScroll((_xOffset: number, yOffset: number): void => {
      if (slot === this.activeSlot) {
        this.handleScrollDelta(yOffset, this.discoveryScrollers[slot].currentOffset().yOffset);
      }
    })
    .hitTestBehavior(slot === this.activeSlot ? HitTestMode.Default : HitTestMode.None)
    .opacity(slot === this.activeSlot ? this.contentAlpha : 1)
    .translate({ x: slot === this.activeSlot ? this.contentOffsetX : 0, y: slot === this.activeSlot ? this.contentOffset : 0 })
    .transition(this.discoverySlotTransition())
  }

  @Builder private btListBody() {
    List({ space: Tokens.space2, scroller: this.btListScroller }) {
      if (this.activeTab === 'other' && this.ownedFileHits.length > 0) {
        ListItem() {
          Text('已有文件')
            .fontSize(Tokens.fontCaption).fontWeight(FontWeight.Medium).fontColor(Tokens.textSecondary)
            .padding({ left: Tokens.space1, top: Tokens.space1 })
        }
        ForEach(this.ownedFileHits, (match: OwnedMediaMatch) => {
          ListItem() { this.ownedFileCard(match) }
        }, (match: OwnedMediaMatch): string => match.id)
        if (this.webSearchHits.length === 0 && (this.loading || this.filteredItems().length > 0)) {
          ListItem() {
            Text('BT 资源')
              .fontSize(Tokens.fontCaption).fontWeight(FontWeight.Medium).fontColor(Tokens.textSecondary)
              .padding({ left: Tokens.space1, top: Tokens.space2 })
          }
        }
      }
      if (this.webSearchHits.length > 0) {
        ListItem() {
          Text(
            this.webSearchLoading && this.webSearchProgressText.length > 0
              ? `在线源结果 · 加载中 ${this.webSearchProgressText}`
              : '在线源结果'
          )
            .fontSize(Tokens.fontCaption).fontWeight(FontWeight.Medium).fontColor(Tokens.textSecondary)
            .padding({ left: Tokens.space1, top: Tokens.space1 })
        }
        ForEach(this.webSearchHits, (hit: VodWebFallbackHit) => {
          ListItem() { this.webFallbackCard(hit) }
        }, (hit: VodWebFallbackHit): string => hit.key)
        if (this.loading || this.filteredItems().length > 0) {
          ListItem() {
            Text('BT 资源')
              .fontSize(Tokens.fontCaption).fontWeight(FontWeight.Medium).fontColor(Tokens.textSecondary)
              .padding({ left: Tokens.space1, top: Tokens.space2 })
          }
        }
      }
      if (this.loading || (this.webSearchLoading && this.filteredItems().length === 0 && this.webSearchHits.length === 0)) {
        ListItem() {
          Row({ space: Tokens.space2 }) {
            LoadingProgress().width(24).height(24).color(Tokens.accent)
            Text(
              this.loading
                ? this.searchProgress
                : (this.webSearchProgressText.length > 0 ? `正在搜索在线源 ${this.webSearchProgressText}` : '正在搜索在线源…')
            )
              .fontSize(Tokens.fontBody).fontColor(Tokens.textSecondary)
          }.width('100%').height(Tokens.touchMin).padding({ left: Tokens.space3, right: Tokens.space3 })
        }
      }
      if (this.failures.length > 0) {
        ListItem() {
          Row({ space: Tokens.space2 }) {
            SymbolGlyph($r('sys.symbol.exclamationmark_triangle_fill')).fontSize(13).fontColor([Tokens.danger])
            Text(this.failures.join('、') + '暂时无法连接').fontSize(Tokens.fontCaption)
              .fontColor(Tokens.textSecondary).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
            if (!this.loading) {
              Button('重试', { type: ButtonType.Capsule }).height(Tokens.touchMin).fontSize(Tokens.fontCaption)
                .attributeModifier(new TouchFeedback(this.getUIContext()))
                .fontColor(Tokens.accentFill).backgroundColor(Color.Transparent)
                .onClick((): void => { void this.query(); })
            }
          }.width('100%').constraintSize({ minHeight: Tokens.touchMin })
            .padding({ left: Tokens.space3, right: Tokens.space2 })
            .backgroundColor(Tokens.card).borderRadius(Tokens.radiusS).alignItems(VerticalAlign.Center)
        }
      }
      ForEach(this.filteredItems(), (item: BtMergedResourceItem) => {
        ListItem() {
          BtSearchResultCard({
            title: item.title,
            offers: this.badges(item.offers),
            metaDetail: this.metaDetail(item),
            narrow: this.narrow,
            onPlay: (): void => this.pick(item, 'play'),
            onDownload: (): void => this.pick(item, 'download')
          })
        }
      }, (item: BtMergedResourceItem): string => item.key)
      if (!this.loading && this.filteredItems().length === 0 && !this.webSearchLoading && this.webSearchHits.length === 0) {
        ListItem() {
          Column() {
            EmptyState({
              symbol: $r('sys.symbol.compass_circle_fill'),
              title: this.failures.length === 0 ? '没有匹配资源' :
                this.failures.length >= this.sources.length ? '暂时无法获取资源' : '可用数据源中没有匹配资源',
              actionLabel: this.hasFilters() ? '重置筛选' : (this.failures.length > 0 ? '' : '重新加载'),
              onAction: (): void => {
                if (this.hasFilters()) this.changeFilter((): void => this.resetFilters());
                else void this.query();
              }
            })
          }.width('100%').constraintSize({ minHeight: 208 }).justifyContent(FlexAlign.Center)
        }
      }
      if (this.webPendingHttpCount > 0) {
        ListItem() {
          Row({ space: Tokens.space2 }) {
            SymbolGlyph($r('sys.symbol.info_circle_fill')).fontSize(14).fontColor([Tokens.textSecondary])
            Text(`有 ${this.webPendingHttpCount} 个 HTTP 明文在线源未启用，请在详情页确认连接`)
              .fontSize(Tokens.fontCaption).fontColor(Tokens.textSecondary)
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
          }.width('100%').padding({ left: Tokens.space3, right: Tokens.space3, top: 6, bottom: 6 })
        }
      }
    }
    .width('100%').height('100%').scrollBar(BarState.Off)
    .contentStartOffset(this.barHeight + Tokens.space2)
    .padding({ left: Tokens.space4, right: Tokens.space4, bottom: this.bottomInset + this.tabBarInset + Tokens.space4 })
    .onDidScroll((scrollOffset: number): void => {
      const rawY: number = this.btListScroller.currentOffset().yOffset;
      if (!Number.isFinite(rawY) || !Number.isFinite(scrollOffset)) return;
      if (this.btListOriginOffset === undefined) {
        if (rawY === 0 && scrollOffset === 0) return;
        const startY: number = rawY - scrollOffset;
        this.btListOriginOffset = startY < -8 ? -startY : (rawY < 0 ? -rawY : 0);
      }
      const normalizedY: number = Math.max(0, rawY + this.btListOriginOffset);
      this.handleScrollDelta(scrollOffset, normalizedY);
    })
    .opacity(this.contentAlpha).translate({ x: this.contentOffsetX, y: this.contentOffset })
    .transition(this.discoverySlotTransition())
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      Stack() {
        if (!this.isBtMode() && this.activeSlot === 0) {
          this.discoverySlotBody(0)
        }
        if (!this.isBtMode() && this.activeSlot === 1) {
          this.discoverySlotBody(1)
        }
        if (this.isBtMode()) {
          this.btListBody()
        }
        EdgeFades({ topInset: this.topInset, bottomInset: this.bottomInset + this.tabBarInset })
      }.width('100%').height('100%')
      this.header()
    }.width('100%').height('100%').backgroundColor(Tokens.bg)
  }
}

@Component
export struct BtHomeContent {
  @Prop section: BtHomeSection = 'bt-browse';
  @Prop settings: AppPreferences = DEFAULT_PREFERENCES;
  @Prop narrow: boolean = false;
  @Prop tabBarInset: number = 0;
  @Prop showSidebar: boolean = false;
  onSidebar: () => void = () => {};
  onSection: (section: BtHomeSection) => void = () => {};
  onPlay: (playback: BtStreamPlayback) => void = () => {};
  onPlayLocal: (uri: string, title: string, playlist: ReadonlyArray<MediaItem>) => void = () => {};
  onDefaultDir: (uri: string) => void = () => {};
  onOpenSettings: () => void = () => {};
  private openManual: boolean = false;

  private manualRequested(): boolean {
    const requested: boolean = this.openManual;
    this.openManual = false;
    return requested;
  }

  build() {
    Stack() {
      if (this.section === 'bt-downloads') {
        Column() {
          BtDownloadContent({ showBack: this.narrow, showSidebarButton: this.showSidebar, narrow: this.narrow, tabBarInset: this.tabBarInset,
            folders: this.settings.localFolders ?? [],
            defaultDownloadDirUri: this.settings.btDefaultDownloadDirUri ?? '',
            trackerUrl: this.settings.btTrackerListUrl ?? DEFAULT_TRACKER_LIST_URL,
            cacheLimitMb: this.settings.btStreamCacheLimitMb ?? 2048,
            rememberPosition: this.settings.rememberPlaybackPosition,
            prebufferMb: this.settings.btPrebufferMb ?? 2,
            onPlay: this.onPlay,
            onBack: (): void => this.onSection('bt-browse'), onShowSidebar: this.onSidebar, onPlayLocalFile: this.onPlayLocal })
        }
        .width('100%').height('100%')
        .transition(TransitionEffect.OPACITY.animation({ duration: Motion.fadeFast, curve: Curve.EaseOut })
          .combine(TransitionEffect.translate({ y: 10 }).animation({ curve: Motion.springPanel })))
      } else {
        Column() {
          BtBrowseContent({ folders: this.settings.localFolders ?? [],
            openManualOnAppear: this.manualRequested(), defaultDownloadDirUri: this.settings.btDefaultDownloadDirUri ?? '',
            mikanBaseUrl: this.settings.mikanBaseUrl ?? DEFAULT_MIKAN_BASE_URL,
            dmhyBaseUrl: this.settings.dmhyBaseUrl ?? DEFAULT_DMHY_BASE_URL,
            trackerUrl: this.settings.btTrackerListUrl ?? DEFAULT_TRACKER_LIST_URL,
            tmdbApiBaseUrl: this.settings.tmdbApiBaseUrl ?? DEFAULT_TMDB_API_BASE,
            tmdbImageBaseUrl: this.settings.tmdbImageBaseUrl ?? DEFAULT_TMDB_IMAGE_BASE,
            posterLanguage: this.settings.posterLanguage ?? 'zh-CN',
            settings: this.settings,
            cacheLimitMb: this.settings.btStreamCacheLimitMb ?? 2048, rememberPosition: this.settings.rememberPlaybackPosition,
            prebufferMb: this.settings.btPrebufferMb ?? 2,
            narrow: this.narrow, showSidebarButton: this.showSidebar, tabBarInset: this.tabBarInset,
            onShowSidebar: this.onSidebar, onDownloads: (): void => this.onSection('bt-downloads'),
            onOpenSettings: this.onOpenSettings, onPlay: this.onPlay
          })
        }
        .width('100%').height('100%')
        .transition(TransitionEffect.OPACITY.animation({ duration: Motion.fadeFast, curve: Curve.EaseOut })
          .combine(TransitionEffect.translate({ y: 10 }).animation({ curve: Motion.springPanel })))
      }
    }.width('100%').height('100%')
  }
}

@Component
struct BtSearchResultCard {
  @Prop title: string = '';
  @Prop offers: Array<BtResourceOffer> = [];
  @Prop metaDetail: string = '';
  @Prop narrow: boolean = false;
  onPlay: () => void = () => {};
  onDownload: () => void = () => {};

  @Builder private actions() {
    Row({ space: Tokens.space2 }) {
      ImmersivePressSurface({
        bgColor: Tokens.accentFill,
        radius: ACTION_PILL_HEIGHT / 2,
        fixedHeight: ACTION_PILL_HEIGHT,
        a11yLabel: '播放',
        onTap: (): void => this.onPlay()
      }) {
        Row({ space: Tokens.space1 }) {
          SymbolGlyph($r('sys.symbol.play_fill')).fontSize(14).fontColor([Color.White])
          Text('播放').fontColor(Color.White).fontSize(Tokens.fontCaption).fontWeight(FontWeight.Medium)
        }.padding({ left: 14, right: 14 })
      }
      ImmersivePressSurface({
        bgColor: Tokens.accentSoft,
        radius: ACTION_PILL_HEIGHT / 2,
        fixedHeight: ACTION_PILL_HEIGHT,
        a11yLabel: '下载',
        onTap: (): void => this.onDownload()
      }) {
        Row({ space: Tokens.space1 }) {
          SymbolGlyph($r('sys.symbol.arrow_down_to_line_circle_fill')).fontSize(14).fontColor([Tokens.accent])
          Text('下载').fontColor(Tokens.accent).fontSize(Tokens.fontCaption).fontWeight(FontWeight.Medium)
        }.padding({ left: 14, right: 14 })
      }
    }
  }

  @Builder private meta() {
    Column({ space: Tokens.space1 }) {
      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(this.offers, (offer: BtResourceOffer) => {
          Text(offer.sourceName).fontSize(Tokens.fontCaption).fontWeight(FontWeight.Medium)
            .fontColor(offer.sourceId === 'dmhy' ? DMHY_BADGE_TEXT : Tokens.accent)
            .backgroundColor(offer.sourceId === 'dmhy' ? DMHY_BADGE_BG : Tokens.accentSoft)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            .padding({ left: 8, right: 8, top: 2, bottom: 2 })
            .margin({ right: Tokens.space1, bottom: Tokens.space1 }).borderRadius(Tokens.radiusS)
        }, (offer: BtResourceOffer): string => offer.sourceId)
      }.width('100%')
      if (this.metaDetail.length > 0) {
        Text(this.metaDetail)
          .fontSize(Tokens.fontCaption)
          .fontColor(Tokens.textSecondary)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  build() {
    if (this.narrow) {
      Column({ space: Tokens.space2 }) {
        Text(this.title)
          .fontSize(Tokens.fontBody)
          .fontColor(Tokens.text)
          .fontWeight(FontWeight.Medium)
          .lineHeight(20)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        this.meta()
        Row() {
          Blank()
          this.actions()
        }.width('100%').margin({ top: 2 })
      }
      .width('100%')
      .padding({ left: Tokens.space4, right: Tokens.space4, top: 12, bottom: 12 })
      .alignItems(HorizontalAlign.Start)
      .backgroundColor(Tokens.card)
      .borderRadius(Tokens.radiusL)
    } else {
      Row({ space: Tokens.space4 }) {
        Column({ space: 6 }) {
          Text(this.title)
            .fontSize(Tokens.fontBody)
            .fontColor(Tokens.text)
            .fontWeight(FontWeight.Medium)
            .lineHeight(21)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          this.meta()
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        this.actions()
      }
      .width('100%')
      .padding({ left: Tokens.space4, right: Tokens.space4, top: 14, bottom: 14 })
      .alignItems(VerticalAlign.Center)
      .backgroundColor(Tokens.card)
      .borderRadius(Tokens.radiusL)
    }
  }
}
