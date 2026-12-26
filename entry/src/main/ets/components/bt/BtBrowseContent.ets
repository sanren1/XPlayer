import { UIUtils } from '@kit.ArkUI';
import { TouchFeedback } from '../TouchFeedback';
import { common } from '@kit.AbilityKit';
import type { MediaItem } from '../../media/MediaItem';
import torrentNapi from 'libxplayer_torrent.so';
import type { TorrentFileInfo, TorrentMetadata } from 'libxplayer_torrent.so';
import { SavedLocalFolder } from '../../data/LocalFolderModel';
import { AppPreferences, DEFAULT_PREFERENCES } from '../../data/PreferencesModel';
import { formatSize } from '../../data/MediaInfoModel';
import { loadTmdbKey, peekTmdbKey } from '../../data/TmdbKey';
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
import {
  BtMergedResourceItem,
  BtResourceItem,
  BtResourceLocation,
  BtResourceOffer,
  BtSiteId,
  btResourceLocations,
  collectSubgroups,
  mergeCrossSiteItems
} from '../../media/BtRssModel';
import { BtEndpoints, BtSearchResult, BtSourceService } from '../../media/BtSourceService';
import { BtSourceCategory, BtSourceRule } from '../../media/BtSubscriptionModel';
import { BtSourceInput, BtStreamPlayback, BtStreamSession, formatBtErrorMessage, trimBtStreamCache } from '../../media/BtStreamSession';
import { matchBtSelectedFiles, sanitizeTorrentFileName } from '../../media/BtStreamModel';
import { displayNameFromUri, LocalFolderRepository, PickedLocalFolder } from '../../media/LocalFolderRepository';
import { CopyTransferView, EMPTY_COPY_TRANSFER, transferActiveCount } from '../../media/TransferCenterModel';
import { MikanClient } from '../../media/MikanClient';
import { TmdbClient, TmdbEndpoints } from '../../media/TmdbClient';
import { DEFAULT_TMDB_API_BASE, DEFAULT_TMDB_IMAGE_BASE, TmdbDiscoveryItem } from '../../media/TmdbModel';
import { DEFAULT_DMHY_BASE_URL, DEFAULT_MIKAN_BASE_URL, DEFAULT_TRACKER_LIST_URL } from '../../media/TrackerListModel';
import { TrackerListService } from '../../media/TrackerListService';
import { Tokens } from '../../theme/Tokens';
import { Motion } from '../../theme/Motion';
import { EdgeFades } from '../EdgeFades';
import { EmptyState } from '../EmptyState';
import { GlassSurface, ImmersivePressSurface, TouchLightButton } from '../GlassSurface';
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
type OwnedFilterMode = 'all' | 'owned';
type TvBoardMode = 'all' | 'trending' | 'on_the_air';
type MovieBoardMode = 'all' | 'trending' | 'now_playing';

const HEADER_VP: number = 52;
const ACTION_PILL_HEIGHT: number = 44;
const DMHY_BADGE_BG: string = '#26F59E0B';
const DMHY_BADGE_TEXT: string = '#D97706';
const AGGREGATE_TAB_ITEMS: Array<SegmentBarItem> = [
  { key: 'anime', label: '动漫' },
  { key: 'tv', label: '剧集' },
  { key: 'movie', label: '电影' },
  { key: 'other', label: '其他' }
];
const WEEKDAY_IDS: Array<number> = [1, 2, 3, 4, 5, 6, 7];
const OWNED_FILTER_ITEMS: Array<SegmentBarItem> = [
  { key: 'all', label: '全部' },
  { key: 'owned', label: '已有' }
];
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
  onTap: () => void = () => {};

  build() {
    Button(this.label, { type: ButtonType.Capsule }).height(Tokens.touchMin)
      .attributeModifier(new TouchFeedback(this.getUIContext()))
      .fontSize(Tokens.fontCaption)
      .fontColor(this.active ? Tokens.accent : Tokens.text)
      .backgroundColor(this.active ? Tokens.accentSoft : Tokens.card)
      .margin({ right: Tokens.space1, bottom: Tokens.space1 })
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
  @State private ownedFilter: OwnedFilterMode = 'all';
  @State private selectedWeekday: number = todayWeekdayId();
  @State private tvBoard: TvBoardMode = 'all';
  @State private movieBoard: MovieBoardMode = 'all';
  @State private hasTmdbKey: boolean = false;
  @State private calendarDays: Array<BangumiCalendarDay> = [];
  @State private discoveryItems: Array<DiscoveryWorkItem> = [];
  @State private ownedFileHits: Array<OwnedMediaMatch> = [];
  @State private discoveryLoading: boolean = false;
  @State private discoveryPage: number = 1;
  @State private discoveryLoadingMore: boolean = false;
  @State private discoveryHasMore: boolean = false;
  @Provide('ownedSnapshotVersion') private snapshotVersion: number = 0;
  @State private subBarVisible: boolean = true;

  @State private selectedSites: Array<BtSiteId> = [];
  @State private selectedResolutions: Array<string> = [];
  @State private selectedSubgroups: Array<string> = [];
  @State private items: Array<BtResourceItem> = [];
  @State private sources: Array<BtSourceRule> = [];
  @State private sortMode: BtSortMode = 'latest';
  @State private filterOpen: boolean = false;
  @State private barHeight: number = 0;
  @State private contentAlpha: number = 1;
  @State private contentOffset: number = 0;
  @State private failures: Array<string> = [];
  @State private loading: boolean = false;
  @State private searchProgress: string = '';

  private readonly todayId: number = todayWeekdayId();
  private alive: boolean = false;
  private queryId: number = 0;
  private discoveryQueryId: number = 0;
  private lastScrollOffset: number = 0;
  private scrollAccumDelta: number = 0;
  private rawDiscoveryItems: Array<TmdbDiscoveryItem> = [];
  private readonly discoveryScroller: Scroller = new Scroller();
  private readonly btListScroller: Scroller = new Scroller();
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
  private cachedFilteredRef: Array<BtResourceItem> | undefined = undefined;
  private cachedFilteredKey: string = '';
  private cachedFilteredList: Array<BtMergedResourceItem> = [];
  private cachedDiscoveryRef: Array<DiscoveryWorkItem> | undefined = undefined;
  private cachedDiscoveryKey: string = '';
  private cachedDiscoveryList: Array<DiscoveryWorkItem> = [];
  private readonly localFolders: LocalFolderRepository = new LocalFolderRepository();

  aboutToAppear(): void {
    this.alive = true;
    this.barHeight = this.topInset + Tokens.space3 + (this.narrow ? HEADER_VP * 2 + Tokens.space2 : HEADER_VP) + 48;
    const cacheDir: string = this.context().cacheDir;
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
  }

  private handleScrollDelta(delta: number, rawOffset: number): void {
    if (!Number.isFinite(delta) || !Number.isFinite(rawOffset)) return;
    if (rawOffset <= 16) {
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
    if (delta > 0 && rawOffset > 28 && this.scrollAccumDelta >= 18) {
      if (this.subBarVisible) this.subBarVisible = false;
      this.scrollAccumDelta = 0;
    } else if (delta < 0 && this.scrollAccumDelta <= -10) {
      if (!this.subBarVisible) this.subBarVisible = true;
      this.scrollAccumDelta = 0;
    }
  }

  private isPagedDiscoveryBoard(): boolean {
    return !this.isBtMode() && this.activeSearchTerm.length === 0 && this.hasTmdbKey &&
      (this.activeTab === 'tv' || this.activeTab === 'movie');
  }

  private switchTab(tab: AggregateTab): void {
    if (tab === this.activeTab) return;
    this.activeTab = tab;
    this.ownedFilter = 'all';
    this.ownedFileHits = [];
    this.filterOpen = false;
    this.selectedSites = [];
    this.selectedResolutions = [];
    this.selectedSubgroups = [];
    this.sortMode = 'latest';
    this.activeSearchTerm = this.keyword.trim();
    this.resetSubBarScroll();
    this.changeFilter((): void => {
      void this.loadActiveTab();
    });
  }

  private async loadActiveTab(): Promise<void> {
    if (this.activeTab === 'tv' || this.activeTab === 'movie') {
      const key: string | undefined = peekTmdbKey() ?? await loadTmdbKey().catch((): undefined => undefined);
      if (!this.alive) return;
      this.applyTmdbKey(key);
    }
    if (this.isBtMode()) {
      await this.query();
      return;
    }
    await this.loadDiscovery();
  }

  private handleSearchInput(value: string): void {
    this.keyword = value;
    if (value.trim().length === 0 && this.activeSearchTerm.length > 0) {
      this.activeSearchTerm = '';
      this.ownedFileHits = [];
      this.resetSubBarScroll();
      void this.loadActiveTab();
    }
  }

  private submitSearch(): void {
    this.activeSearchTerm = this.keyword.trim();
    this.resetSubBarScroll();
    void this.loadActiveTab();
  }

  private async loadDiscovery(): Promise<void> {
    const id: number = ++this.discoveryQueryId;
    this.discoveryLoading = true;
    this.discoveryLoadingMore = false;
    this.discoveryPage = 1;
    this.discoveryHasMore = false;
    this.rawDiscoveryItems = [];
    this.failures = [];
    const term: string = this.activeSearchTerm;
    const cacheDir: string = this.context().cacheDir;
    try {
      if (this.activeTab === 'anime') {
        if (term.length > 0) {
          const entries: Array<BangumiCalendarEntry> = await searchBangumiAnime(term);
          if (!this.alive || this.discoveryQueryId !== id) return;
          this.discoveryItems = entries.map((entry: BangumiCalendarEntry): DiscoveryWorkItem => bangumiEntryToWorkItem(entry));
        } else {
          if (this.calendarDays.length === 0) {
            const days: Array<BangumiCalendarDay> = await fetchBangumiCalendar(cacheDir);
            if (!this.alive || this.discoveryQueryId !== id) return;
            this.calendarDays = days;
          }
          this.applyAnimeWeekday(this.selectedWeekday);
        }
        return;
      }

      const client: TmdbClient | undefined = this.tmdbClient;
      if (client === undefined) {
        this.discoveryItems = [];
        return;
      }
      let rows: Array<TmdbDiscoveryItem> = [];
      let hasMore: boolean = false;
      if (this.activeTab === 'tv') {
        if (term.length > 0) {
          rows = await client.searchMedia('tv', term);
        } else if (this.tvBoard === 'all') {
          const lists: Array<Array<TmdbDiscoveryItem>> = await Promise.all([
            client.discoverPopular('tv', cacheDir, 1),
            client.topRated('tv', cacheDir, 1)
          ]);
          rows = interleaveDiscoveryItems(lists[0], lists[1]);
          hasMore = lists[0].length > 0;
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
          const lists: Array<Array<TmdbDiscoveryItem>> = await Promise.all([
            client.discoverPopular('movie', cacheDir, 1),
            client.topRated('movie', cacheDir, 1)
          ]);
          rows = interleaveDiscoveryItems(lists[0], lists[1]);
          hasMore = lists[0].length > 0;
        } else {
          rows = this.movieBoard === 'trending'
            ? await client.trending('movie', cacheDir, 1)
            : await client.nowPlaying(cacheDir, 1);
          hasMore = rows.length > 0;
        }
      }
      if (!this.alive || this.discoveryQueryId !== id) return;
      this.rawDiscoveryItems = rows;
      this.discoveryItems = rows.map((row: TmdbDiscoveryItem): DiscoveryWorkItem => tmdbItemToWorkItem(row));
      this.discoveryHasMore = hasMore;
    } catch (_) {
      if (this.alive && this.discoveryQueryId === id) {
        this.rawDiscoveryItems = [];
        this.discoveryItems = [];
        this.discoveryHasMore = false;
        this.failures = [this.activeTab === 'anime' ? 'Bangumi' : 'TMDB'];
      }
    } finally {
      if (this.alive && this.discoveryQueryId === id) {
        this.discoveryLoading = false;
      }
    }
  }

  private async loadMoreDiscovery(): Promise<void> {
    if (this.discoveryLoading || this.discoveryLoadingMore || !this.discoveryHasMore) return;
    if (!this.isPagedDiscoveryBoard()) return;
    const client: TmdbClient | undefined = this.tmdbClient;
    if (client === undefined) return;
    const id: number = this.discoveryQueryId;
    const cacheDir: string = this.context().cacheDir;
    const nextPage: number = this.discoveryPage + 1;
    this.discoveryLoadingMore = true;
    try {
      let more: Array<TmdbDiscoveryItem> = [];
      if (this.activeTab === 'tv') {
        if (this.tvBoard === 'all') {
          more = await client.discoverPopular('tv', cacheDir, nextPage);
        } else if (this.tvBoard === 'trending') {
          more = await client.trending('tv', cacheDir, nextPage);
        } else {
          more = await client.onTheAir(cacheDir, nextPage);
        }
      } else {
        if (this.movieBoard === 'all') {
          more = await client.discoverPopular('movie', cacheDir, nextPage);
        } else if (this.movieBoard === 'trending') {
          more = await client.trending('movie', cacheDir, nextPage);
        } else {
          more = await client.nowPlaying(cacheDir, nextPage);
        }
      }
      if (!this.alive || this.discoveryQueryId !== id) return;
      if (more.length === 0) {
        this.discoveryHasMore = false;
        return;
      }
      const prevCount: number = this.rawDiscoveryItems.length;
      const merged: Array<TmdbDiscoveryItem> = mergeDiscoveryItems(this.rawDiscoveryItems, more);
      this.rawDiscoveryItems = merged;
      this.discoveryItems = merged.map((row: TmdbDiscoveryItem): DiscoveryWorkItem => tmdbItemToWorkItem(row));
      this.discoveryPage = nextPage;
      if (merged.length === prevCount) {
        this.discoveryHasMore = false;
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

  private displayedDiscoveryItems(): Array<DiscoveryWorkItem> {
    const rawDiscovery: Array<DiscoveryWorkItem> = UIUtils.getTarget(this.discoveryItems);
    const key: string = `${this.ownedFilter}|${this.snapshotVersion}`;
    if (this.cachedDiscoveryRef === rawDiscovery && this.cachedDiscoveryKey === key) {
      return this.ownedFilter === 'all' ? this.discoveryItems : this.cachedDiscoveryList;
    }
    const result: Array<DiscoveryWorkItem> = this.ownedFilter === 'all'
      ? rawDiscovery
      : rawDiscovery.filter((work: DiscoveryWorkItem): boolean => this.badgeFor(work) !== 'none');
    this.cachedDiscoveryRef = rawDiscovery;
    this.cachedDiscoveryKey = key;
    this.cachedDiscoveryList = result;
    return this.ownedFilter === 'all' ? this.discoveryItems : result;
  }

  private async resolvePoster(path: string): Promise<string | undefined> {
    if (this.tmdbClient === undefined) return undefined;
    return this.tmdbClient.poster(path);
  }

  private async resolveRemotePoster(url: string): Promise<string | undefined> {
    return fetchBangumiPoster(url, this.context().cacheDir);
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
    this.ownedFileHits = [];
    const term: string = this.keyword.trim();
    const category: BtSourceCategory = this.currentBtCategory();
    this.searchProgress = term === '' ? '正在获取资源…' : '正在搜索资源…';
    if (category === 'other' && term.length > 0) {
      void searchOwnedFiles(this.context(), term, this.ownedSnapshot).then((hits: Array<OwnedMediaMatch>): void => {
        if (this.alive && this.queryId === id) this.ownedFileHits = hits;
      }).catch((): void => {});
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
      this.selectedSites = this.selectedSites.filter((siteId: BtSiteId): boolean =>
        this.sources.some((rule: BtSourceRule): boolean => rule.id === siteId));
      const availableSubgroups: Array<string> = collectSubgroups(this.items);
      this.selectedSubgroups = this.selectedSubgroups.filter((group: string): boolean => availableSubgroups.includes(group));
    } catch (_) {
      if (this.alive && this.queryId === id) this.failures = ['数据源'];
    } finally {
      if (this.alive && this.queryId === id) this.loading = false;
    }
  }

  private showSearchBatch(result: BtSearchResult): void {
    this.items = result.items;
    this.sources = result.sources;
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

  private filteredItems(): Array<BtMergedResourceItem> {
    const rawItems: Array<BtResourceItem> = UIUtils.getTarget(this.items);
    const key: string = `${this.selectedSites.join('\u0001')}|${this.selectedResolutions.join('\u0001')}|${this.selectedSubgroups.join('\u0001')}|${this.sortMode}`;
    if (this.cachedFilteredRef === rawItems && this.cachedFilteredKey === key) {
      return this.cachedFilteredList;
    }
    const raw: Array<BtResourceItem> = rawItems.filter((item: BtResourceItem): boolean =>
      (this.selectedResolutions.length === 0 ||
        (item.resolution !== undefined && this.selectedResolutions.includes(item.resolution))) &&
      (this.selectedSubgroups.length === 0 ||
        (item.subgroup !== undefined && this.selectedSubgroups.includes(item.subgroup)))
    ).sort((a: BtResourceItem, b: BtResourceItem): number => (b.pubDateMs ?? 0) - (a.pubDateMs ?? 0));
    const items: Array<BtMergedResourceItem> = mergeCrossSiteItems(raw)
      .filter((item: BtMergedResourceItem): boolean => this.selectedSites.length === 0 ||
        item.offers.some((offer: BtResourceOffer): boolean => this.selectedSites.includes(offer.sourceId)));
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
      this.selectedSubgroups.length > 0 || this.sortMode !== 'latest';
  }

  private resetFilters(): void {
    this.selectedSites = [];
    this.selectedResolutions = [];
    this.selectedSubgroups = [];
    this.sortMode = 'latest';
  }

  private searchPlaceholder(): string {
    if (this.activeTab === 'anime') return '搜索动漫作品';
    if (this.activeTab === 'tv') return this.hasTmdbKey ? '搜索剧集' : '搜索剧集 BT 资源';
    if (this.activeTab === 'movie') return this.hasTmdbKey ? '搜索电影' : '搜索电影 BT 资源';
    return '搜索资源或已有文件';
  }

  private changeFilter(change: () => void): void {
    change();
    this.contentAlpha = 0;
    this.contentOffset = 12;
    this.getUIContext().animateTo({ duration: Motion.fadeFast, curve: Curve.EaseOut }, (): void => { this.contentAlpha = 1; });
    this.getUIContext().animateTo({ curve: Motion.springList }, (): void => { this.contentOffset = 0; });
  }

  @Builder private filterLabel(label: string) {
    Text(label).fontSize(Tokens.fontCaption).fontColor(Tokens.textSecondary).width('100%')
  }

  @Builder private filterPopup() {
    GlassSurface({ radius: Tokens.radiusL, translucent: true }) {
      Scroll() {
        Column({ space: Tokens.space2 }) {
          this.filterLabel('数据源')
          Flex({ wrap: FlexWrap.Wrap }) {
            BtFilterChip({ label: '全部', active: this.selectedSites.length === 0,
              onTap: (): void => { if (this.selectedSites.length > 0) this.changeFilter((): void => { this.selectedSites = []; }); } })
            ForEach(this.sources, (rule: BtSourceRule) => {
              BtFilterChip({ label: rule.name, active: this.selectedSites.includes(rule.id),
                onTap: (): void => this.changeFilter((): void => { this.selectedSites = this.toggleFilterValue(this.selectedSites, rule.id); }) })
            }, (rule: BtSourceRule): string => rule.id + (this.selectedSites.includes(rule.id) ? ':1' : ':0'))
          }.width('100%')
          this.filterLabel('画质')
          Flex({ wrap: FlexWrap.Wrap }) {
            BtFilterChip({ label: '全部', active: this.selectedResolutions.length === 0,
              onTap: (): void => { if (this.selectedResolutions.length > 0) this.changeFilter((): void => { this.selectedResolutions = []; }); } })
            ForEach(['2160p', '1080p', '720p'], (resolution: string) => {
              BtFilterChip({ label: resolution, active: this.selectedResolutions.includes(resolution),
                onTap: (): void => this.changeFilter((): void => {
                  this.selectedResolutions = this.toggleFilterValue(this.selectedResolutions, resolution);
                }) })
            }, (resolution: string): string => resolution + (this.selectedResolutions.includes(resolution) ? ':1' : ':0'))
          }.width('100%')
          this.filterLabel('字幕组')
          Flex({ wrap: FlexWrap.Wrap }) {
            BtFilterChip({ label: '全部', active: this.selectedSubgroups.length === 0,
              onTap: (): void => { if (this.selectedSubgroups.length > 0) this.changeFilter((): void => { this.selectedSubgroups = []; }); } })
            ForEach(collectSubgroups(this.items), (group: string) => {
              BtFilterChip({ label: group, active: this.selectedSubgroups.includes(group),
                onTap: (): void => this.changeFilter((): void => {
                  this.selectedSubgroups = this.toggleFilterValue(this.selectedSubgroups, group);
                }) })
            }, (group: string): string => group + (this.selectedSubgroups.includes(group) ? ':1' : ':0'))
          }.width('100%')
          this.filterLabel('排序')
          Flex({ wrap: FlexWrap.Wrap }) {
            BtFilterChip({ label: '最新', active: this.sortMode === 'latest',
              onTap: (): void => { if (this.sortMode !== 'latest') this.changeFilter((): void => { this.sortMode = 'latest'; }); } })
            BtFilterChip({ label: '体积', active: this.sortMode === 'size',
              onTap: (): void => { if (this.sortMode !== 'size') this.changeFilter((): void => { this.sortMode = 'size'; }); } })
            BtFilterChip({ label: '做种数', active: this.sortMode === 'seeders',
              onTap: (): void => { if (this.sortMode !== 'seeders') this.changeFilter((): void => { this.sortMode = 'seeders'; }); } })
          }.width('100%')
          Row({ space: Tokens.space2 }) {
            BtFilterChip({ label: '重置筛选', active: false,
              onTap: (): void => this.changeFilter((): void => this.resetFilters()) })
          }.width('100%')
        }.width('100%').padding(Tokens.space3)
      }.width('100%').align(Alignment.Top).constraintSize({ maxHeight: 460 })
    }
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
        if (this.isBtMode()) {
          Button('筛选', { type: ButtonType.Capsule }).height(38).fontSize(Tokens.fontCaption)
            .padding({ left: this.narrow ? 10 : 14, right: this.narrow ? 10 : 14 }).flexShrink(0)
            .fontColor(this.hasFilters() ? Tokens.accent : Tokens.text)
            .backgroundColor(this.hasFilters() ? Tokens.accentSoft : Color.Transparent)
            .accessibilityText('高级筛选').onClick((): void => { this.filterOpen = !this.filterOpen; })
            .bindPopup(this.filterOpen, {
              builder: this.filterPopup, placement: Placement.BottomRight, width: this.narrow ? 300 : 360,
              enableArrow: false, autoCancel: true, popupColor: Color.Transparent,
              transition: TransitionEffect.OPACITY.animation({ duration: Motion.fadeFast, curve: Curve.EaseOut })
                .combine(TransitionEffect.translate({ y: -8 }).animation({ curve: Motion.springPanel })),
              onStateChange: (event: PopupStateChangeParam): void => { if (!event.isVisible) this.filterOpen = false; }
            })
        }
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
      .scale({ x: this.subBarVisible ? 1 : 0.96, y: this.subBarVisible ? 1 : 0.96 })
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
        onTap: (): void => { void playOwnedMediaMatch(this.getUIContext(), this.context(), match, this.settings); }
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

  @Builder private ownedToggle() {
    InteractiveSegmentBar({
      items: OWNED_FILTER_ITEMS,
      selectedKey: this.ownedFilter,
      fitWidth: true,
      itemHeight: 34,
      itemPaddingH: 12,
      fontSize: Tokens.fontCaption,
      onSelect: (key: string): void => {
        this.ownedFilter = key === 'owned' ? 'owned' : 'all';
      }
    })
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
          this.resetSubBarScroll();
          this.applyAnimeWeekday(day);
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
        if (this.tvBoard !== mode) {
          this.tvBoard = mode;
          this.resetSubBarScroll();
          void this.loadDiscovery();
        }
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
        if (this.movieBoard !== mode) {
          this.movieBoard = mode;
          this.resetSubBarScroll();
          void this.loadDiscovery();
        }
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
          this.ownedToggle()
        }.flexShrink(0)
      }.width('100%').alignItems(VerticalAlign.Center)
    } else if (this.activeTab === 'tv' && this.hasTmdbKey && this.activeSearchTerm.length === 0) {
      Row({ space: Tokens.space2 }) {
        this.tvBoardSegment()
        Blank()
        this.ownedToggle()
      }.width('100%').alignItems(VerticalAlign.Center)
    } else if (this.activeTab === 'movie' && this.hasTmdbKey && this.activeSearchTerm.length === 0) {
      Row({ space: Tokens.space2 }) {
        this.movieBoardSegment()
        Blank()
        this.ownedToggle()
      }.width('100%').alignItems(VerticalAlign.Center)
    } else if (!this.isBtMode() && this.activeSearchTerm.length > 0) {
      Row({ space: Tokens.space2 }) {
        GlassSurface({ radius: Tokens.radiusXL, fitWidth: true, translucent: true }) {
          Text(`「${this.activeSearchTerm}」`)
            .fontSize(Tokens.fontCaption).fontColor(Tokens.textSecondary).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            .padding({ left: Tokens.space3, right: Tokens.space3, top: 8, bottom: 8 })
            .constraintSize({ maxWidth: this.narrow ? 220 : 420 })
        }
        Blank()
        this.ownedToggle()
      }.width('100%').alignItems(VerticalAlign.Center)
    } else if (this.activeTab === 'other') {
      Row({ space: Tokens.space2 }) {
        Blank()
        GlassSurface({ radius: 20, fitWidth: true, translucent: true }) {
          Row({ space: Tokens.space1 }) {
            SymbolGlyph($r('sys.symbol.plus')).fontSize(14).fontColor([Tokens.accent])
            Text('添加磁力 / 种子')
              .fontSize(Tokens.fontCaption)
              .fontWeight(FontWeight.Medium)
              .fontColor(Tokens.accent)
              .maxLines(1)
          }
          .height(40)
          .padding({ left: 14, right: 14 })
          .alignItems(VerticalAlign.Center)
          .justifyContent(FlexAlign.Center)
          .onClick((): void => this.openAddLink())
          .accessibilityText('添加磁力或种子')
        }
      }.width('100%')
    } else if ((this.activeTab === 'tv' || this.activeTab === 'movie') && !this.hasTmdbKey) {
      GlassSurface({ radius: Tokens.radiusL, translucent: true }) {
        Row({ space: Tokens.space2 }) {
          SymbolGlyph($r('sys.symbol.video_fill')).fontSize(15).fontColor([Tokens.accent])
          Text(this.activeTab === 'tv' ? '配置 TMDB API Key 开启剧集海报墙' : '配置 TMDB API Key 开启电影海报墙')
            .fontSize(Tokens.fontCaption).fontColor(Tokens.textSecondary)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
          Button('去设置', { type: ButtonType.Capsule })
            .height(34).fontSize(Tokens.fontCaption).fontColor(Tokens.accent).backgroundColor(Tokens.accentSoft)
            .onClick((): void => this.onOpenSettings())
        }
        .width('100%')
        .padding({ left: Tokens.space3, right: Tokens.space2, top: Tokens.space2, bottom: Tokens.space2 })
        .alignItems(VerticalAlign.Center)
      }
    }
  }

  @Builder private discoveryBody() {
    Scroll(this.discoveryScroller) {
      Column({ space: Tokens.space2 }) {
        if (this.discoveryLoading) {
          Row({ space: Tokens.space2 }) {
            LoadingProgress().width(24).height(24).color(Tokens.accent)
            Text('正在加载…').fontSize(Tokens.fontBody).fontColor(Tokens.textSecondary)
          }.width('100%').height(Tokens.touchMin).padding({ left: Tokens.space2 })
        }
        if (this.failures.length > 0 && !this.discoveryLoading) {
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
        if (this.displayedDiscoveryItems().length > 0) {
          GridRow({
            columns: 60,
            gutter: { x: Tokens.space3, y: Tokens.space4 },
            breakpoints: { value: ['480vp', '720vp', '960vp', '1200vp'], reference: BreakpointsReference.ComponentSize }
          }) {
            ForEach(this.displayedDiscoveryItems(), (work: DiscoveryWorkItem) => {
              GridCol({ span: { xs: 20, sm: 20, md: 15, lg: 12, xl: 10 } }) {
                DiscoveryPosterCard({
                  title: work.title,
                  posterUrl: work.posterUrl,
                  tmdbPosterPath: work.tmdbPosterPath,
                  badge: this.badgeFor(work),
                  resolveBadge: (): OwnedBadgeKind => this.badgeFor(work),
                  rating: work.rating,
                  year: work.year,
                  resolvePoster: (path: string): Promise<string | undefined> => this.resolvePoster(path),
                  resolveRemotePoster: (url: string): Promise<string | undefined> => this.resolveRemotePoster(url),
                  onTap: (): void => this.openWorkDetail(work)
                })
              }
            }, (work: DiscoveryWorkItem): string => work.key)
          }.width('100%')
          if (this.isPagedDiscoveryBoard() && this.discoveryHasMore && this.ownedFilter === 'all') {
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
        } else if (!this.discoveryLoading) {
          Column() {
            EmptyState({
              symbol: $r('sys.symbol.compass_circle_fill'),
              title: this.ownedFilter === 'owned' ? '当前列表暂无已有作品' : '暂无内容',
              actionLabel: this.ownedFilter === 'owned' ? '查看全部' : '重试',
              onAction: (): void => {
                if (this.ownedFilter === 'owned') this.ownedFilter = 'all';
                else void this.loadDiscovery();
              }
            })
          }.width('100%').constraintSize({ minHeight: 240 }).justifyContent(FlexAlign.Center)
        }
      }
      .width('100%')
      .padding({
        left: Tokens.space4,
        right: Tokens.space4,
        top: this.barHeight + Tokens.space2,
        bottom: this.bottomInset + this.tabBarInset + Tokens.space4
      })
    }
    .width('100%').height('100%').scrollBar(BarState.Off).align(Alignment.Top)
    .onDidScroll((_xOffset: number, yOffset: number): void => {
      this.handleScrollDelta(yOffset, this.discoveryScroller.currentOffset().yOffset);
    })
    .opacity(this.contentAlpha).translate({ y: this.contentOffset })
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
        ListItem() {
          Text('BT 资源')
            .fontSize(Tokens.fontCaption).fontWeight(FontWeight.Medium).fontColor(Tokens.textSecondary)
            .padding({ left: Tokens.space1, top: Tokens.space2 })
        }
      }
      if (this.loading) {
        ListItem() {
          Row({ space: Tokens.space2 }) {
            LoadingProgress().width(24).height(24).color(Tokens.accent)
            Text(this.searchProgress).fontSize(Tokens.fontBody).fontColor(Tokens.textSecondary)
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
        ListItem() { this.card(item) }
      }, (item: BtMergedResourceItem): string => item.key + ':' + item.offers.length + ':' + this.queryId)
      if (!this.loading && this.filteredItems().length === 0) {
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
    }
    .width('100%').height('100%').scrollBar(BarState.Off)
    .contentStartOffset(this.barHeight + Tokens.space2)
    .padding({ left: Tokens.space4, right: Tokens.space4, bottom: this.bottomInset + this.tabBarInset + Tokens.space4 })
    .onDidScroll((scrollOffset: number): void => {
      this.handleScrollDelta(scrollOffset, this.btListScroller.currentOffset().yOffset);
    })
    .opacity(this.contentAlpha).translate({ y: this.contentOffset })
    .transition(TransitionEffect.OPACITY.animation({ duration: Motion.fadeFast, curve: Curve.EaseOut })
      .combine(TransitionEffect.translate({ y: 12 }).animation({ curve: Motion.springList })))
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      Stack() {
        if (this.isBtMode()) {
          this.btListBody()
        } else {
          this.discoveryBody()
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
          BtDownloadContent({ showBack: this.narrow, showSidebarButton: this.showSidebar, tabBarInset: this.tabBarInset,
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
