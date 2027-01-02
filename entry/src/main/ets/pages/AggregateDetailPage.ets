import { UIUtils } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { fileIo as fs, fileUri } from '@kit.CoreFileKit';
import torrentNapi from 'libxplayer_torrent.so';
import type { TorrentFileInfo, TorrentMetadata } from 'libxplayer_torrent.so';
import { TouchFeedback } from '../components/TouchFeedback';
import { ImmersivePressSurface, immersiveMenuMaterial, TouchLightButton } from '../components/GlassSurface';
import { InteractiveSegmentBar, SegmentBarItem } from '../components/common/InteractiveSegmentBar';
import { SheetDialog } from '../components/SheetDialog';
import { LocalTargetSheet } from '../components/home/LocalTargetSheet';
import { BtBufferDialog } from '../components/bt/BtBufferDialog';
import { BtFilePickerDialog, BtPickMode } from '../components/bt/BtFilePickerDialog';
import {
  AggregateDetailPayload,
  AggregateDetailRouteParams,
  getAggregateDetailPayload,
  playOwnedEpisodeFile,
  releaseAggregateDetailPayload
} from '../components/bt/AggregateDetailBridge';
import { PlayerRouteParams, pushBtPlayback, pushPlayer } from '../components/home/HomePlayback';
import { DEFAULT_PREFERENCES, AppPreferences } from '../data/PreferencesModel';
import { isUnfinishedProgress } from '../data/ContinueWatchingModel';
import { SavedLocalFolder } from '../data/LocalFolderModel';
import { formatSize } from '../data/MediaInfoModel';
import { notifyPlaybackHistoryChanged } from '../data/PlaybackHistory';
import { loadTmdbKey, peekTmdbKey } from '../data/TmdbKey';
import { VodProgressRecord } from '../data/UnifiedContinueModel';
import { VodProgressStore } from '../data/VodProgressStore';
import { ensureWatchMarksLoaded, peekWatchMark, peekWatchMarkRecord, toggleWatchMark } from '../data/WatchMarkStore';
import {
  AggregateEpisodeCardModel,
  AggregateMetaEpisode,
  BtGroupedSection,
  DiscoveryWorkItem,
  OwnedEpisodeFile,
  OwnedMediaMatch,
  OwnedSourceKind,
  buildBtSearchKeywords,
  buildEpisodeCards,
  groupBtItemsByMode,
  pickDefaultBtSearchKeyword
} from '../media/AggregateDiscoveryModel';
import { OwnedLibrarySnapshot, loadOwnedEpisodeFiles, matchWorkDetailed } from '../media/AggregateLibraryMatcher';
import { AnitomyElements, parseAnitomy } from '../media/AnitomyParser';
import {
  fetchBangumiEpisodes,
  fetchBangumiPoster,
  fetchBangumiSubjectDetail,
  lookupCachedBangumiCalendarEntry,
  searchBangumiBridge
} from '../media/BangumiClient';
import {
  BangumiCalendarEntry,
  BangumiEpisodeItem,
  BangumiSubjectDetail,
  BangumiSubjectResult
} from '../media/BangumiModel';
import { BtDownloadManager } from '../media/BtDownloadManager';
import {
  BtSortMode,
  BtTagFilter,
  filterBtQualityBaseline,
  formatBtQualityTagChips,
  matchesBtTagFilter,
  sortBtMergedItems
} from '../media/BtQualityModel';
import {
  BtMergedResourceItem,
  BtResourceItem,
  BtResourceLocation,
  BtResourceOffer,
  btResourceLocations,
  mergeCrossSiteItems
} from '../media/BtRssModel';
import { BtEndpoints, BtSearchContext, BtSearchResult, BtSourceService, StremioVodQueryResult } from '../media/BtSourceService';
import { BtSourceRule } from '../media/BtSubscriptionModel';
import { BtSubscriptionService } from '../media/BtSubscriptionService';
import {
  OnlineEpisodeCardModel,
  OnlineEpisodeSourceOption,
  OnlineMetaEpisodeRef,
  VodEpisodeEntry,
  VodPlayRoute,
  VodStreamCandidate,
  VodWorkCandidate,
  buildOnlineEpisodeCards,
  classifySniffedMediaUrl,
  groupOnlineMovieSources,
  isPrivateOrLoopbackHost,
  sanitizeVodHeaders,
  sanitizeVodStreamUrl
} from '../media/VodModel';
import {
  VodActiveSniffResult,
  VodLeaseEpisode,
  VodLeaseHandle,
  VodPlaybackLeaseRegistry
} from '../media/VodPlaybackLease';
import {
  VodSourceService,
  VodWebSearchResult,
  VodWebSourceMatchGroup,
  isOnlineRuleHttpPlaintext,
  isWebRuleHttpPlaintext,
  withDefaultReferer
} from '../media/VodSourceService';
import { ArkWebVideoSniffer, VodSniffRequest, VodSniffResult } from '../components/vod/ArkWebVideoSniffer';
import { BtSourceInput, BtStreamPlayback, BtStreamSession, formatBtErrorMessage } from '../media/BtStreamSession';
import { matchBtSelectedFiles, sanitizeTorrentFileName } from '../media/BtStreamModel';
import { displayNameFromUri, LocalFolderRepository, PickedLocalFolder } from '../media/LocalFolderRepository';
import { MikanClient } from '../media/MikanClient';
import { setPlaybackSubtitleHint } from '../media/PlaybackSubtitleHints';
import { MediaRatings, RatingEntry, buildRatingEntries } from '../media/RatingModel';
import { RatingLookupInput, RatingService } from '../media/RatingService';
import { TmdbClient, TmdbEndpoints } from '../media/TmdbClient';
import { TmdbDetailInfo, TmdbEpisodeInfo } from '../media/TmdbDetailModel';
import {
  DEFAULT_TMDB_API_BASE,
  DEFAULT_TMDB_IMAGE_BASE,
  DiscoveryGenreOption,
  PosterMatch,
  PosterSource,
  TMDB_MOVIE_GENRE_OPTIONS,
  TMDB_TV_GENRE_OPTIONS,
  TmdbKind,
  matchSource
} from '../media/TmdbModel';
import { DEFAULT_DMHY_BASE_URL, DEFAULT_MIKAN_BASE_URL, DEFAULT_TRACKER_LIST_URL } from '../media/TrackerListModel';
import { WATCH_MARK_STORAGE_VERSION_KEY, WatchMarkRecord, WatchMarkStatus } from '../media/WatchMarkModel';
import { enterDarkSurfaceBars, leaveDarkSurfaceBars } from '../player/WindowSystemControls';
import { Motion } from '../theme/Motion';
import { Tokens } from '../theme/Tokens';

const DETAIL_BG: string = '#0B0F17';
const DETAIL_CARD_BG: string = 'rgba(255,255,255,0.08)';
const DETAIL_ACCENT_SOFT: string = '#524F8CFF';
const HERO_TEXT: string = '#F3F5F9';
const HERO_TEXT_SECONDARY: string = '#A3AEC2';
const HERO_CHIP_BG: string = '#7A10141C';
const ACTION_PILL_HEIGHT: number = 36;
const OVERVIEW_LINE_HEIGHT_VP: number = 22;
const OVERVIEW_TOGGLE_HEIGHT_VP: number = 28;
const OVERVIEW_TOGGLE_MARGIN_TOP_VP: number = 2;
const OVERVIEW_GAP_VP: number = 12;
const DMHY_BADGE_BG: string = '#26F59E0B';
const DMHY_BADGE_TEXT: string = '#D97706';
const DMHY_BADGE_DARK_TEXT: string = '#FBBF24';
interface BtOptionItem {
  readonly key: string;
  readonly label: string;
}
interface BtSortOptionItem {
  readonly key: BtSortMode;
  readonly shortLabel: string;
  readonly menuLabel: string;
}
const BT_TAG_FILTER_OPTIONS: Array<BtOptionItem> = [
  { key: 'all', label: '全部' },
  { key: '4k', label: '4K' },
  { key: 'hdr_dolby', label: 'HDR·杜比' },
  { key: 'remux', label: 'Remux' }
];
const BT_SORT_OPTIONS: Array<BtSortOptionItem> = [
  { key: 'recommended', shortLabel: '推荐', menuLabel: '推荐' },
  { key: 'seeders', shortLabel: '做种', menuLabel: '做种最多' },
  { key: 'size', shortLabel: '体积', menuLabel: '体积优先' },
  { key: 'newest', shortLabel: '最新', menuLabel: '最新发布' }
];
const IMDB_ID_RE: RegExp = /^tt\d{5,12}$/i;
const NON_LATIN_TITLE_RE: RegExp = /[\u4e00-\u9fff\u3040-\u30ff\uac00-\ud7af]/;
const HAS_LATIN_RE: RegExp = /[A-Za-z]/;
const MAX_SEASON_TABS: number = 30;

function parseTagFilter(key: string): BtTagFilter {
  if (key === '4k' || key === 'hdr_dolby' || key === 'remux') return key;
  return 'all';
}

function sortShortLabel(mode: BtSortMode): string {
  for (let i: number = 0; i < BT_SORT_OPTIONS.length; i++) {
    if (BT_SORT_OPTIONS[i].key === mode) return BT_SORT_OPTIONS[i].shortLabel;
  }
  return '推荐';
}

function defaultBtSortMode(category: string): BtSortMode {
  return category === 'movie' || category === 'tv' ? 'recommended' : 'newest';
}

function isValidImdbId(raw: string): boolean {
  return IMDB_ID_RE.test(raw.trim());
}

function mergeEpisodeBtItems(
  existing: ReadonlyArray<BtMergedResourceItem>,
  incoming: ReadonlyArray<BtResourceItem>
): Array<BtMergedResourceItem> {
  const combined: Array<BtResourceItem> = incoming.slice();
  for (let i: number = 0; i < existing.length; i++) {
    const item: BtMergedResourceItem = existing[i];
    if (item.offers.length === 0) {
      combined.push({
        id: item.infoHash ?? item.key,
        site: 'unknown',
        sourceName: '未知来源',
        infoHash: item.infoHash,
        title: item.title,
        subgroup: item.subgroup,
        resolution: item.resolution,
        episodeLabel: item.episodeLabel,
        sizeBytes: item.sizeBytes,
        seeders: item.seeders,
        pubDateMs: item.pubDateMs,
        fileIdx: item.fileIdx,
        exactMatch: item.exactMatch,
        qualityTags: item.qualityTags
      });
      continue;
    }
    for (let j: number = 0; j < item.offers.length; j++) {
      const offer: BtResourceOffer = item.offers[j];
      combined.push({
        id: item.infoHash ?? item.key,
        site: offer.sourceId,
        sourceName: offer.sourceName,
        infoHash: item.infoHash,
        title: item.title,
        subgroup: item.subgroup,
        resolution: item.resolution,
        episodeLabel: item.episodeLabel,
        sizeBytes: offer.sizeBytes ?? item.sizeBytes,
        seeders: offer.seeders ?? item.seeders,
        pubDateMs: offer.pubDateMs ?? item.pubDateMs,
        magnetUrl: offer.magnetUrl,
        torrentUrl: offer.torrentUrl,
        fileIdx: offer.fileIdx ?? item.fileIdx,
        exactMatch: item.exactMatch,
        qualityTags: item.qualityTags
      });
    }
  }
  return mergeCrossSiteItems(combined);
}

function ownedSourceKindLabel(kind: OwnedSourceKind): string {
  if (kind === 'local') return '本地';
  if (kind === 'jellyfin') return 'Jellyfin';
  if (kind === 'emby') return 'Emby';
  if (kind === 'smb') return 'SMB';
  if (kind === 'webdav') return 'WebDAV';
  return 'FTP';
}

function categoryLabel(category: string): string {
  if (category === 'anime') return '动漫';
  if (category === 'tv') return '剧集';
  return '电影';
}

function formatBtCompactMeta(item: BtMergedResourceItem): string {
  const parts: Array<string> = [];
  if (item.resolution !== undefined && item.resolution.trim().length > 0) parts.push(item.resolution.trim());
  if (item.sizeBytes !== undefined && item.sizeBytes > 0) parts.push(formatSize(item.sizeBytes));
  if (item.seeders !== undefined && item.seeders >= 0) parts.push(`${item.seeders} 做种`);
  return parts.join(' · ');
}

const HIGHLIGHT_QUALITY_CHIPS: Set<string> = new Set<string>([
  'DV+HDR', 'DV', 'HDR10+', 'HDR10', 'HDR', 'HLG', 'Remux', 'Atmos', 'TrueHD', 'DTS-HD'
]);

function isHighlightQualityChip(chip: string): boolean {
  return HIGHLIGHT_QUALITY_CHIPS.has(chip);
}

function hasSeededAndDeadMix(items: ReadonlyArray<BtMergedResourceItem>): boolean {
  let hasSeeded: boolean = false;
  let hasDead: boolean = false;
  for (let i: number = 0; i < items.length; i++) {
    const seeders: number | undefined = items[i].seeders;
    if (seeders !== undefined && seeders > 0) hasSeeded = true;
    else if (seeders === 0) hasDead = true;
    if (hasSeeded && hasDead) return true;
  }
  return false;
}

function countMatchingTagItems(
  items: ReadonlyArray<BtMergedResourceItem>,
  key: string,
  onlySeeded: boolean
): number {
  const filter: BtTagFilter = parseTagFilter(key);
  if (filter === 'all') return 0;
  let count: number = 0;
  for (let i: number = 0; i < items.length; i++) {
    const item: BtMergedResourceItem = items[i];
    if (onlySeeded && !(item.seeders !== undefined && item.seeders > 0)) continue;
    if (matchesBtTagFilter(item, filter)) count += 1;
  }
  return count;
}

function formatTagChipLabel(
  opt: BtOptionItem,
  items: ReadonlyArray<BtMergedResourceItem>,
  onlySeeded: boolean
): string {
  if (opt.key === 'all') return opt.label;
  const count: number = countMatchingTagItems(items, opt.key, onlySeeded);
  return count > 0 ? `${opt.label} ${count}` : opt.label;
}

function uniqueOfferBadges(offers: ReadonlyArray<BtResourceOffer>): Array<BtResourceOffer> {
  const seen: Set<string> = new Set<string>();
  return offers.filter((offer: BtResourceOffer): boolean => {
    const key: string = `${offer.sourceId}|${offer.sourceName}`;
    if (seen.has(key)) return false;
    seen.add(key);
    return true;
  });
}

@CustomDialog
struct KeywordPickerDialog {
  controller: CustomDialogController = new CustomDialogController({ builder: undefined });
  keywords: Array<string> = [];
  activeKeyword: string = '';
  onSelect: (keyword: string) => void = () => {};

  @State private customKeyword: string = '';

  aboutToAppear(): void {
    this.customKeyword = this.activeKeyword;
  }

  private submit(): void {
    const cleaned: string = this.customKeyword.trim();
    if (cleaned.length === 0) return;
    this.controller.close();
    this.onSelect(cleaned);
  }

  @Builder private dialogBody() {
    Column({ space: Tokens.space3 }) {
      if (this.keywords.length > 0) {
        Flex({ wrap: FlexWrap.Wrap }) {
          ForEach(this.keywords, (kw: string) => {
            Button({ type: ButtonType.Capsule }) {
              Text(kw)
                .fontSize(Tokens.fontCaption)
                .fontWeight(this.activeKeyword === kw ? FontWeight.Bold : FontWeight.Normal)
                .fontColor(this.activeKeyword === kw ? Tokens.accent : Tokens.text)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
              .height(34)
              .constraintSize({ maxWidth: '100%' })
              .padding({ left: 12, right: 12, top: 0, bottom: 0 })
              .backgroundColor(this.activeKeyword === kw ? Tokens.accentSoft : Tokens.card)
              .margin({ right: Tokens.space2, bottom: Tokens.space2 })
              .accessibilitySelected(this.activeKeyword === kw)
              .onClick((): void => {
                this.controller.close();
                this.onSelect(kw);
              })
          }, (kw: string): string => `${kw}:${this.activeKeyword === kw ? '1' : '0'}`)
        }.width('100%')
      }
      Row({ space: Tokens.space2 }) {
        TextInput({ placeholder: '输入自定义关键词', text: this.customKeyword })
          .layoutWeight(1)
          .height(40)
          .backgroundColor(Tokens.card)
          .borderRadius(Tokens.radiusM)
          .fontSize(Tokens.fontBody)
          .fontColor(Tokens.text)
          .placeholderColor(Tokens.textSecondary)
          .enterKeyType(EnterKeyType.Search)
          .onChange((v: string): void => { this.customKeyword = v; })
          .onSubmit((): void => this.submit())
        Button('搜索', { type: ButtonType.Capsule })
          .height(40)
          .padding({ left: 14, right: 14 })
          .fontSize(Tokens.fontCaption)
          .fontColor(Color.White)
          .backgroundColor(Tokens.accentFill)
          .onClick((): void => this.submit())
      }.width('100%')
    }.width('100%')
  }

  build() {
    SheetDialog({
      title: '换关键词',
      panelMotion: true,
      onClose: (): void => this.controller.close()
    }) {
      this.dialogBody()
    }
  }
}

@Observed
class BtMergedCardRow {
  readonly key: string;
  item: BtMergedResourceItem;
  qualityChips: Array<string>;
  compactMeta: string;
  offerBadges: Array<BtResourceOffer>;
  zeroSeeders: boolean;

  constructor(item: BtMergedResourceItem) {
    this.key = item.key;
    this.item = item;
    this.qualityChips = formatBtQualityTagChips(item.qualityTags);
    this.compactMeta = formatBtCompactMeta(item);
    this.offerBadges = uniqueOfferBadges(item.offers);
    this.zeroSeeders = item.seeders === 0;
  }

  updateFrom(next: BtMergedResourceItem): boolean {
    const prev: BtMergedResourceItem = this.item;
    if (prev === next) return false;
    const nextMeta: string = formatBtCompactMeta(next);
    const nextBadges: Array<BtResourceOffer> = uniqueOfferBadges(next.offers);
    const nextChips: Array<string> = formatBtQualityTagChips(next.qualityTags);
    const nextZero: boolean = next.seeders === 0;
    const changed: boolean =
      prev.title !== next.title ||
      prev.fileIdx !== next.fileIdx ||
      prev.offers.length !== next.offers.length ||
      this.compactMeta !== nextMeta ||
      this.zeroSeeders !== nextZero ||
      this.qualityChips.join('\u0001') !== nextChips.join('\u0001') ||
      this.offerBadges.map((o: BtResourceOffer): string => `${o.sourceId}|${o.sourceName}`).join('\u0001') !==
        nextBadges.map((o: BtResourceOffer): string => `${o.sourceId}|${o.sourceName}`).join('\u0001');
    this.item = next;
    if (!changed) return false;
    this.qualityChips = nextChips;
    this.compactMeta = nextMeta;
    this.offerBadges = nextBadges;
    this.zeroSeeders = nextZero;
    return true;
  }
}

class BtMergedItemDataSource implements IDataSource {
  private rows: Array<BtMergedCardRow> = [];
  private readonly rowByKey: Map<string, BtMergedCardRow> = new Map<string, BtMergedCardRow>();
  private readonly listeners: Set<DataChangeListener> = new Set<DataChangeListener>();

  totalCount(): number { return this.rows.length; }
  getData(index: number): BtMergedCardRow { return this.rows[index]; }
  registerDataChangeListener(listener: DataChangeListener): void { this.listeners.add(listener); }
  unregisterDataChangeListener(listener: DataChangeListener): void { this.listeners.delete(listener); }

  setItems(items: ReadonlyArray<BtMergedResourceItem>): void {
    const sameOrder: boolean = this.rows.length === items.length &&
      items.every((it: BtMergedResourceItem, idx: number): boolean => this.rows[idx].key === it.key);
    if (sameOrder) {
      for (let i: number = 0; i < items.length; i++) {
        this.rows[i].updateFrom(items[i]);
      }
      return;
    }
    const nextRows: Array<BtMergedCardRow> = new Array<BtMergedCardRow>(items.length);
    const nextMap: Map<string, BtMergedCardRow> = new Map<string, BtMergedCardRow>();
    for (let i: number = 0; i < items.length; i++) {
      const it: BtMergedResourceItem = items[i];
      const existing: BtMergedCardRow | undefined = this.rowByKey.get(it.key);
      if (existing !== undefined) {
        existing.updateFrom(it);
        nextRows[i] = existing;
        nextMap.set(it.key, existing);
      } else {
        const created: BtMergedCardRow = new BtMergedCardRow(it);
        nextRows[i] = created;
        nextMap.set(it.key, created);
      }
    }
    this.rows = nextRows;
    this.rowByKey.clear();
    nextMap.forEach((row: BtMergedCardRow, k: string): void => {
      this.rowByKey.set(k, row);
    });
    this.listeners.forEach((listener: DataChangeListener): void => {
      listener.onDataReloaded();
    });
  }
}

class BtGroupedSectionDataSource implements IDataSource {
  private sections: Array<BtGroupedSection<BtMergedResourceItem>> = [];
  private readonly listeners: Set<DataChangeListener> = new Set<DataChangeListener>();

  totalCount(): number { return this.sections.length; }
  getData(index: number): BtGroupedSection<BtMergedResourceItem> { return this.sections[index]; }
  registerDataChangeListener(listener: DataChangeListener): void { this.listeners.add(listener); }
  unregisterDataChangeListener(listener: DataChangeListener): void { this.listeners.delete(listener); }

  setSections(next: ReadonlyArray<BtGroupedSection<BtMergedResourceItem>>): void {
    this.sections = next.slice();
    this.listeners.forEach((listener: DataChangeListener): void => {
      listener.onDataReloaded();
    });
  }
}

@CustomDialog
struct EpisodeSourcesSheet {
  controller: CustomDialogController = new CustomDialogController({ builder: undefined });
  sheetTitle: string = '';
  category: string = 'anime';
  ownedFiles: Array<OwnedEpisodeFile> = [];
  btItems: Array<BtMergedResourceItem> = [];
  btLoading: boolean = false;
  btProgress: string = '';
  failures: Array<string> = [];
  activeKeyword: string = '';
  initialSortMode: BtSortMode = 'recommended';
  loadEpisodeStremio: ((forceRefresh?: boolean) => Promise<BtSearchResult>) | undefined = undefined;
  onStremioLoaded: (items: Array<BtResourceItem>) => void = () => {};
  onOpenKeywordDialog: () => void = () => {};
  onRetryBt: () => void = () => {};
  onPlayOwned: (file: OwnedEpisodeFile) => void = () => {};
  onPickBt: (item: BtMergedResourceItem, mode: BtPickMode) => void = () => {};

  @State private tagFilter: BtTagFilter = 'all';
  @State private onlySeeded: boolean = false;
  @State private sortMode: BtSortMode = 'recommended';
  @State private groupBySubgroup: boolean = false;
  @State private displayBtItems: Array<BtMergedResourceItem> = [];
  @State private filteredBtCount: number = 0;
  @State private stremioLoading: boolean = false;
  @State private stremioFailures: Array<string> = [];
  private alive: boolean = false;
  private readonly btItemDataSource: BtMergedItemDataSource = new BtMergedItemDataSource();
  private readonly btSectionDataSource: BtGroupedSectionDataSource = new BtGroupedSectionDataSource();
  private cachedFilteredRef: Array<BtMergedResourceItem> | undefined = undefined;
  private cachedFilteredKey: string = '';
  private cachedFilteredList: Array<BtMergedResourceItem> = [];
  private cachedSectionsRef: Array<BtMergedResourceItem> | undefined = undefined;
  private cachedSectionsList: Array<BtGroupedSection<BtMergedResourceItem>> = [];
  private cachedTagCountRef: Array<BtMergedResourceItem> | undefined = undefined;
  private cachedTagCountSeeded: boolean = false;
  private cachedTagCounts: Map<string, number> = new Map<string, number>();

  aboutToAppear(): void {
    this.alive = true;
    this.sortMode = this.initialSortMode;
    this.displayBtItems = this.btItems.slice();
    this.syncBtDataSources();
    if (this.loadEpisodeStremio !== undefined) {
      void this.fetchStremioEpisode(false);
    }
  }

  aboutToDisappear(): void {
    this.alive = false;
  }

  private isAnime(): boolean {
    return this.category === 'anime';
  }

  private async fetchStremioEpisode(forceRefresh: boolean = false): Promise<void> {
    if (this.loadEpisodeStremio === undefined) return;
    this.stremioLoading = true;
    this.stremioFailures = [];
    try {
      const res: BtSearchResult = await this.loadEpisodeStremio(forceRefresh);
      if (!this.alive) return;
      this.stremioFailures = res.failedSites.map((site: string): string =>
        res.sources.find((rule: BtSourceRule): boolean => rule.id === site)?.name ?? '精准源');
      if (res.items.length > 0) {
        const merged: Array<BtMergedResourceItem> = mergeEpisodeBtItems(this.displayBtItems, res.items);
        this.displayBtItems = filterBtQualityBaseline(merged, this.category);
        this.syncBtDataSources();
        this.onStremioLoaded(res.items);
      }
    } catch (_) {
      if (this.alive) this.stremioFailures = ['精准源'];
    } finally {
      if (this.alive) this.stremioLoading = false;
    }
  }

  private combinedFailures(): Array<string> {
    const out: Array<string> = [];
    const seen: Set<string> = new Set<string>();
    const add = (name: string): void => {
      if (name.length === 0 || seen.has(name)) return;
      seen.add(name);
      out.push(name);
    };
    for (let i: number = 0; i < this.failures.length; i++) add(this.failures[i]);
    for (let i: number = 0; i < this.stremioFailures.length; i++) add(this.stremioFailures[i]);
    return out;
  }

  private filteredSortedItems(): Array<BtMergedResourceItem> {
    const rawItems: Array<BtMergedResourceItem> = UIUtils.getTarget(this.displayBtItems);
    const key: string = `${this.tagFilter}|${this.onlySeeded ? '1' : '0'}|${this.sortMode}`;
    if (this.cachedFilteredRef === rawItems && this.cachedFilteredKey === key) {
      return this.cachedFilteredList;
    }
    const filtered: Array<BtMergedResourceItem> = rawItems.filter(
      (item: BtMergedResourceItem): boolean =>
        matchesBtTagFilter(item, this.tagFilter) &&
        (!this.onlySeeded || (item.seeders !== undefined && item.seeders > 0))
    );
    const sorted: Array<BtMergedResourceItem> = sortBtMergedItems(filtered, this.sortMode);
    this.cachedFilteredRef = rawItems;
    this.cachedFilteredKey = key;
    this.cachedFilteredList = sorted;
    return sorted;
  }

  private tagCount(key: string): number {
    if (key === 'all') return 0;
    const rawItems: Array<BtMergedResourceItem> = UIUtils.getTarget(this.displayBtItems);
    if (this.cachedTagCountRef !== rawItems || this.cachedTagCountSeeded !== this.onlySeeded) {
      this.cachedTagCountRef = rawItems;
      this.cachedTagCountSeeded = this.onlySeeded;
      this.cachedTagCounts = new Map<string, number>();
    }
    const hit: number | undefined = this.cachedTagCounts.get(key);
    if (hit !== undefined) return hit;
    const count: number = countMatchingTagItems(rawItems, key, this.onlySeeded);
    this.cachedTagCounts.set(key, count);
    return count;
  }

  private tagChipLabel(opt: BtOptionItem): string {
    if (opt.key === 'all') return opt.label;
    const count: number = this.tagCount(opt.key);
    return count > 0 ? `${opt.label} ${count}` : opt.label;
  }

  private hasActiveFilter(): boolean {
    return this.displayBtItems.length > 0 && (this.tagFilter !== 'all' || this.onlySeeded);
  }

  private clearFilters(): void {
    this.tagFilter = 'all';
    this.onlySeeded = false;
    this.syncBtDataSources();
  }

  private subgroupSections(items?: Array<BtMergedResourceItem>): Array<BtGroupedSection<BtMergedResourceItem>> {
    const src: Array<BtMergedResourceItem> = items ?? this.filteredSortedItems();
    if (this.cachedSectionsRef === src) {
      return this.cachedSectionsList;
    }
    const grouped: Array<BtGroupedSection<BtMergedResourceItem>> = groupBtItemsByMode(src, 'subgroup');
    this.cachedSectionsRef = src;
    this.cachedSectionsList = grouped;
    return grouped;
  }

  private syncBtDataSources(): void {
    const filtered: Array<BtMergedResourceItem> = this.filteredSortedItems();
    this.filteredBtCount = filtered.length;
    if (this.isAnime() && this.groupBySubgroup) {
      this.btSectionDataSource.setSections(this.subgroupSections(filtered));
    } else {
      this.btItemDataSource.setItems(filtered);
    }
  }

  @Builder private sortMenu() {
    Menu() {
      ForEach(BT_SORT_OPTIONS, (opt: BtSortOptionItem) => {
        MenuItem({ content: opt.menuLabel })
          .selected(this.sortMode === opt.key)
          .selectIcon(true)
          .onClick((): void => {
            this.sortMode = opt.key;
            this.syncBtDataSources();
          })
      }, (opt: BtSortOptionItem): string => opt.key)
    }
  }

  @Builder private filterBar() {
    Scroll() {
      Row({ space: Tokens.space1 }) {
        ForEach(BT_TAG_FILTER_OPTIONS, (opt: BtOptionItem) => {
          Button(this.tagChipLabel(opt), { type: ButtonType.Capsule, stateEffect: false })
            .height(28)
            .padding({ left: 10, right: 10 })
            .fontSize(Tokens.fontCaption)
            .fontWeight(this.tagFilter === opt.key ? FontWeight.Medium : FontWeight.Normal)
            .fontColor(this.tagFilter === opt.key ? Color.White : Tokens.textSecondary)
            .backgroundColor(this.tagFilter === opt.key ? Tokens.accentFill : Tokens.card)
            .onClick((): void => {
              this.tagFilter = parseTagFilter(opt.key);
              this.syncBtDataSources();
            })
        }, (opt: BtOptionItem): string => `ef:${opt.key}:${this.tagFilter === opt.key ? '1' : '0'}:${this.onlySeeded ? '1' : '0'}:${this.tagCount(opt.key)}`)
        if (hasSeededAndDeadMix(this.displayBtItems)) {
          Button('仅看有种', { type: ButtonType.Capsule, stateEffect: false })
            .height(28)
            .padding({ left: 10, right: 10 })
            .fontSize(Tokens.fontCaption)
            .fontWeight(this.onlySeeded ? FontWeight.Medium : FontWeight.Normal)
            .fontColor(this.onlySeeded ? Tokens.accent : Tokens.textSecondary)
            .backgroundColor(this.onlySeeded ? Tokens.accentSoft : Tokens.card)
            .onClick((): void => {
              this.onlySeeded = !this.onlySeeded;
              this.syncBtDataSources();
            })
        }
        if (this.isAnime()) {
          Button('按字幕组', { type: ButtonType.Capsule, stateEffect: false })
            .height(28)
            .padding({ left: 10, right: 10 })
            .fontSize(Tokens.fontCaption)
            .fontWeight(this.groupBySubgroup ? FontWeight.Medium : FontWeight.Normal)
            .fontColor(this.groupBySubgroup ? Tokens.accent : Tokens.textSecondary)
            .backgroundColor(this.groupBySubgroup ? Tokens.accentSoft : Tokens.card)
            .onClick((): void => {
              this.groupBySubgroup = !this.groupBySubgroup;
              this.syncBtDataSources();
            })
        }
      }
    }
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
    .align(Alignment.Start)
    .width('100%')
  }

  @Builder private sheetQualityChips(chips: Array<string>) {
    if (chips.length > 0) {
      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(chips, (chip: string, index: number) => {
          Text(chip)
            .fontSize(10)
            .fontWeight(FontWeight.Medium)
            .fontColor(isHighlightQualityChip(chip) ? Tokens.accent : Tokens.textSecondary)
            .backgroundColor(isHighlightQualityChip(chip) ? Tokens.accentSoft : Tokens.surface)
            .padding({ left: 6, right: 6, top: 1, bottom: 1 })
            .margin({ right: Tokens.space1, bottom: 2 })
            .borderRadius(6)
            .maxLines(1)
        }, (chip: string, index: number): string => `${chip}:${index}`)
      }.width('100%')
    }
  }

  @Builder private btItemRow(item: BtMergedResourceItem) {
    Column({ space: 6 }) {
      Text(item.title)
        .fontSize(Tokens.fontBody)
        .fontColor(Tokens.text)
        .fontWeight(FontWeight.Medium)
        .lineHeight(19)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
      this.sheetQualityChips(formatBtQualityTagChips(item.qualityTags))
      Row({ space: Tokens.space2 }) {
        Column({ space: 2 }) {
          if (formatBtCompactMeta(item).length > 0) {
            Text(formatBtCompactMeta(item))
              .fontSize(Tokens.fontCaption)
              .fontColor(Tokens.textSecondary)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          Flex({ wrap: FlexWrap.Wrap }) {
            ForEach(uniqueOfferBadges(item.offers), (offer: BtResourceOffer) => {
              Text(offer.sourceName)
                .fontSize(11)
                .fontWeight(FontWeight.Medium)
                .fontColor(offer.sourceId === 'dmhy' ? DMHY_BADGE_TEXT : Tokens.accent)
                .backgroundColor(offer.sourceId === 'dmhy' ? DMHY_BADGE_BG : Tokens.accentSoft)
                .padding({ left: 6, right: 6, top: 1, bottom: 1 })
                .margin({ right: Tokens.space1, top: 2 })
                .borderRadius(6)
                .maxLines(1)
            }, (offer: BtResourceOffer): string => `${offer.sourceId}|${offer.sourceName}`)
          }
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        Row({ space: Tokens.space1 }) {
          ImmersivePressSurface({
            bgColor: Tokens.accentFill,
            radius: ACTION_PILL_HEIGHT / 2,
            fixedHeight: ACTION_PILL_HEIGHT,
            minWidth: 56,
            minHeight: ACTION_PILL_HEIGHT,
            a11yLabel: '播放',
            onTap: (): void => {
              this.controller.close();
              this.onPickBt(item, 'play');
            }
          }) {
            Row({ space: 3 }) {
              SymbolGlyph($r('sys.symbol.play_fill')).fontSize(12).fontColor([Color.White])
              Text('播放').fontSize(Tokens.fontCaption).fontWeight(FontWeight.Medium).fontColor(Color.White)
            }.padding({ left: 10, right: 10 })
          }
          ImmersivePressSurface({
            bgColor: Tokens.accentSoft,
            radius: ACTION_PILL_HEIGHT / 2,
            fixedHeight: ACTION_PILL_HEIGHT,
            minWidth: 56,
            minHeight: ACTION_PILL_HEIGHT,
            a11yLabel: '下载',
            onTap: (): void => {
              this.controller.close();
              this.onPickBt(item, 'download');
            }
          }) {
            Row({ space: 3 }) {
              SymbolGlyph($r('sys.symbol.arrow_down_to_line')).fontSize(12).fontWeight(FontWeight.Bold).fontColor([Tokens.accent])
              Text('下载').fontSize(Tokens.fontCaption).fontWeight(FontWeight.Medium).fontColor(Tokens.accent)
            }.padding({ left: 10, right: 10 })
          }
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .padding(Tokens.space3)
    .backgroundColor(Tokens.card)
    .borderRadius(Tokens.radiusM)
    .alignItems(HorizontalAlign.Start)
    .opacity(item.seeders === 0 ? 0.68 : 1)
  }

  @Builder private sheetBody() {
    Column({ space: Tokens.space3 }) {
      Row({ space: Tokens.space2 }) {
        Text(this.activeKeyword)
          .fontSize(Tokens.fontCaption)
          .fontColor(Tokens.textSecondary)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
        Button('换关键词', { type: ButtonType.Capsule })
          .height(30)
          .padding({ left: 10, right: 10, top: 0, bottom: 0 })
          .fontSize(Tokens.fontCaption)
          .fontColor(Tokens.text)
          .backgroundColor(Tokens.card)
          .onClick((): void => {
            this.controller.close();
            this.onOpenKeywordDialog();
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      if (this.ownedFiles.length > 0) {
        Column({ space: Tokens.space2 }) {
          Text('已有资源')
            .fontSize(Tokens.fontCaption)
            .fontWeight(FontWeight.Medium)
            .fontColor(Tokens.textSecondary)
            .width('100%')
          ForEach(this.ownedFiles, (file: OwnedEpisodeFile) => {
            Row({ space: Tokens.space2 }) {
              Column({ space: 2 }) {
                Text(file.title)
                  .fontSize(Tokens.fontBody)
                  .fontColor(Tokens.text)
                  .fontWeight(FontWeight.Medium)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                Row({ space: Tokens.space1 }) {
                  Text(ownedSourceKindLabel(file.sourceKind))
                    .fontSize(11)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(Tokens.accent)
                    .backgroundColor(Tokens.accentSoft)
                    .padding({ left: 6, right: 6, top: 1, bottom: 1 })
                    .borderRadius(6)
                  Text(file.sourceName)
                    .fontSize(Tokens.fontCaption)
                    .fontColor(Tokens.textSecondary)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .layoutWeight(1)
                }.width('100%')
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Start)

              ImmersivePressSurface({
                bgColor: Tokens.accentFill,
                radius: ACTION_PILL_HEIGHT / 2,
                fixedHeight: ACTION_PILL_HEIGHT,
                minWidth: 58,
                minHeight: ACTION_PILL_HEIGHT,
                a11yLabel: '播放已有资源',
                onTap: (): void => {
                  this.controller.close();
                  this.onPlayOwned(file);
                }
              }) {
                Row({ space: 3 }) {
                  SymbolGlyph($r('sys.symbol.play_fill')).fontSize(12).fontColor([Color.White])
                  Text('播放')
                    .fontSize(Tokens.fontCaption).fontWeight(FontWeight.Medium).fontColor(Color.White)
                }.padding({ left: 12, right: 12 })
              }
            }
            .width('100%')
            .padding(Tokens.space3)
            .backgroundColor(Tokens.card)
            .borderRadius(Tokens.radiusM)
            .alignItems(VerticalAlign.Center)
          }, (file: OwnedEpisodeFile): string => file.id)
        }.width('100%')
      }

      Column({ space: Tokens.space2 }) {
        Row({ space: Tokens.space2 }) {
          Text(this.displayBtItems.length > 0 ? `BT 资源 · ${this.filteredBtCount}` : 'BT 资源')
            .fontSize(Tokens.fontCaption)
            .fontWeight(FontWeight.Medium)
            .fontColor(Tokens.textSecondary)
          Blank()
          Button({ type: ButtonType.Capsule, stateEffect: false }) {
            Row({ space: 3 }) {
              Text(sortShortLabel(this.sortMode))
                .fontSize(Tokens.fontCaption)
                .fontWeight(FontWeight.Medium)
                .fontColor(Tokens.text)
              SymbolGlyph($r('sys.symbol.chevron_down'))
                .fontSize(12)
                .fontColor([Tokens.textSecondary])
            }
            .padding({ left: 10, right: 8 })
          }
          .height(28)
          .backgroundColor(Tokens.card)
          .accessibilityText('排序')
          .bindMenu(this.sortMenu(), { systemMaterial: immersiveMenuMaterial() })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        this.filterBar()

        if (this.btLoading || this.stremioLoading) {
          Row({ space: Tokens.space2 }) {
            LoadingProgress().width(18).height(18).color(Tokens.accent)
            Text(this.btLoading ? this.btProgress : '正在查询单集精准源…')
              .fontSize(Tokens.fontCaption).fontColor(Tokens.textSecondary)
          }.width('100%').padding({ top: 4, bottom: 4 })
        }

        if (this.combinedFailures().length > 0 && !this.btLoading && !this.stremioLoading) {
          Row({ space: Tokens.space2 }) {
            SymbolGlyph($r('sys.symbol.exclamationmark_triangle_fill')).fontSize(13).fontColor([Tokens.danger])
            Text(`${this.combinedFailures().join('、')}暂时无法连接`)
              .fontSize(Tokens.fontCaption)
              .fontColor(Tokens.textSecondary)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
            Button('重试', { type: ButtonType.Capsule })
              .height(30)
              .fontSize(Tokens.fontCaption)
              .fontColor(Tokens.accentFill)
              .backgroundColor(Color.Transparent)
              .onClick((): void => {
                if (this.failures.length > 0) {
                  this.controller.close();
                  this.onRetryBt();
                } else if (this.stremioFailures.length > 0) {
                  void this.fetchStremioEpisode(true);
                }
              })
          }
          .width('100%')
          .padding({ left: Tokens.space3, right: Tokens.space2, top: 4, bottom: 4 })
          .backgroundColor(Tokens.card)
          .borderRadius(Tokens.radiusS)
        }

        if (this.filteredBtCount > 0) {
          if (this.isAnime() && this.groupBySubgroup) {
            List({ space: Tokens.space2 }) {
              LazyForEach(this.btSectionDataSource, (section: BtGroupedSection<BtMergedResourceItem>) => {
                ListItem() {
                  EpisodeBtSubgroupSection({
                    label: section.label,
                    items: section.items,
                    onPlay: (item: BtMergedResourceItem): void => {
                      this.controller.close();
                      this.onPickBt(item, 'play');
                    },
                    onDownload: (item: BtMergedResourceItem): void => {
                      this.controller.close();
                      this.onPickBt(item, 'download');
                    }
                  })
                }
              }, (section: BtGroupedSection<BtMergedResourceItem>): string => section.key)
            }
            .width('100%')
            .constraintSize({ maxHeight: 460 })
            .cachedCount(4)
            .scrollBar(BarState.Off)
            .edgeEffect(EdgeEffect.None)
            .nestedScroll({ scrollForward: NestedScrollMode.PARENT_FIRST, scrollBackward: NestedScrollMode.SELF_FIRST })
          } else {
            List({ space: Tokens.space2 }) {
              LazyForEach(this.btItemDataSource, (row: BtMergedCardRow) => {
                ListItem() {
                  ObservedEpisodeBtItemRow({
                    row: row,
                    onPlay: (item: BtMergedResourceItem): void => {
                      this.controller.close();
                      this.onPickBt(item, 'play');
                    },
                    onDownload: (item: BtMergedResourceItem): void => {
                      this.controller.close();
                      this.onPickBt(item, 'download');
                    }
                  })
                }
              }, (row: BtMergedCardRow): string => row.key)
            }
            .width('100%')
            .constraintSize({ maxHeight: 460 })
            .cachedCount(4)
            .scrollBar(BarState.Off)
            .edgeEffect(EdgeEffect.None)
            .nestedScroll({ scrollForward: NestedScrollMode.PARENT_FIRST, scrollBackward: NestedScrollMode.SELF_FIRST })
          }
        } else if (!this.btLoading && !this.stremioLoading) {
          if (this.hasActiveFilter()) {
            Column({ space: Tokens.space2 }) {
              Text('当前筛选下无匹配资源')
                .fontSize(Tokens.fontCaption)
                .fontColor(Tokens.textSecondary)
              Button('清空筛选', { type: ButtonType.Capsule })
                .height(30)
                .padding({ left: 14, right: 14 })
                .fontSize(Tokens.fontCaption)
                .fontWeight(FontWeight.Medium)
                .fontColor(Tokens.accent)
                .backgroundColor(Tokens.accentSoft)
                .onClick((): void => this.clearFilters())
            }
            .width('100%')
            .alignItems(HorizontalAlign.Center)
            .padding({ top: Tokens.space4, bottom: Tokens.space4 })
          } else {
            Text(this.displayBtItems.length > 0 ? '当前筛选下无匹配资源' : '暂无匹配 BT 资源，可尝试切换关键词')
              .fontSize(Tokens.fontCaption)
              .fontColor(Tokens.textSecondary)
              .width('100%')
              .textAlign(TextAlign.Center)
              .padding({ top: Tokens.space4, bottom: Tokens.space4 })
          }
        }
      }.width('100%')
    }.width('100%')
  }

  build() {
    SheetDialog({
      title: this.sheetTitle,
      panelMotion: true,
      compact: true,
      maxPanelWidth: 560,
      onClose: (): void => this.controller.close()
    }) {
      this.sheetBody()
    }
  }
}

const STREMIO_OPTION_ID: string = '__stremio__';

interface SniffAttemptWinner {
  readonly candidate: VodStreamCandidate;
  readonly sniffed: VodSniffResult;
  readonly failedCandidateIds: ReadonlySet<string>;
}

interface LocatedRouteEpisode {
  readonly route: VodPlayRoute;
  readonly epIndex: number;
}

function formatSniffFailureReason(code: string): string {
  if (code === 'VOD_SNIFF_TIMEOUT') return '解析超时';
  if (code === 'VOD_HTTP_CONFIRM_REQUIRED') return '需允许 HTTP 连接';
  if (code === 'VOD_STREMIO_EMPTY') return '暂未找到直链';
  if (code === 'VOD_STREMIO_ERROR') return '查询失败';
  return '解析失败';
}

function appendUniqueStreamCandidates(
  target: Array<VodStreamCandidate>,
  seen: Set<string>,
  items: ReadonlyArray<VodStreamCandidate>
): void {
  for (let i: number = 0; i < items.length; i++) {
    const cand: VodStreamCandidate = items[i];
    const rawKey: string = (cand.pageUrl !== undefined && cand.pageUrl.trim().length > 0)
      ? cand.pageUrl.trim()
      : (cand.streamUrl !== undefined ? cand.streamUrl.trim() : '');
    const key: string = rawKey.length > 0 ? rawKey : `id:${cand.id}`;
    if (seen.has(key)) continue;
    seen.add(key);
    target.push(cand);
  }
}

interface OnlineSourceBadgeMeta {
  readonly resolution: string;
  readonly hasDirectStream: boolean;
}

function inspectOnlineSourceBadges(option: OnlineEpisodeSourceOption): OnlineSourceBadgeMeta {
  let resolution: string = '';
  let hasDirectStream: boolean = false;
  for (let i: number = 0; i < option.candidates.length; i++) {
    const cand: VodStreamCandidate = option.candidates[i];
    if (resolution.length === 0 && cand.resolution !== undefined && cand.resolution.trim().length > 0) {
      resolution = cand.resolution.trim();
    }
    if (!hasDirectStream && cand.streamUrl !== undefined && cand.streamUrl.trim().length > 0) {
      hasDirectStream = true;
    }
    if (resolution.length > 0 && hasDirectStream) break;
  }
  return { resolution, hasDirectStream };
}

@CustomDialog
struct OnlineEpisodeSourcesSheet {
  controller: CustomDialogController = new CustomDialogController({ builder: undefined });
  sheetTitle: string = '';
  workTitle: string = '';
  sources: Array<OnlineEpisodeSourceOption> = [];
  initialLoading: boolean = false;
  initialProgressText: string = '';
  registerUpdater: ((
    updater: (sources: Array<OnlineEpisodeSourceOption>, loading: boolean, progressText: string) => void
  ) => void) | undefined = undefined;
  onResolveSource: (
    option: OnlineEpisodeSourceOption,
    onProgress: (text: string) => void,
    onBeforeNavigate: () => void
  ) => Promise<string | undefined> = async () => 'VOD_SNIFF_FAILED';
  onCancelActive: () => void = () => {};
  onDismissed: () => void = () => {};

  @State private displaySources: Array<OnlineEpisodeSourceOption> = [];
  @State private sheetLoading: boolean = false;
  @State private sheetProgressText: string = '';
  @State private resolvingSourceId: string = '';
  @State private resolvingText: string = '解析中…';
  @State private failedReasons: Record<string, string> = {};
  @State private failedVersion: number = 0;
  private alive: boolean = false;
  private attemptSeq: number = 0;
  private succeeded: boolean = false;

  aboutToAppear(): void {
    this.alive = true;
    this.displaySources = this.sources.slice();
    this.sheetLoading = this.initialLoading;
    this.sheetProgressText = this.initialProgressText;
    if (this.registerUpdater !== undefined) {
      this.registerUpdater((sources: Array<OnlineEpisodeSourceOption>, loading: boolean, progressText: string): void => {
        if (!this.alive) return;
        this.displaySources = sources.slice();
        this.sheetLoading = loading;
        this.sheetProgressText = progressText;
      });
    }
  }

  aboutToDisappear(): void {
    this.alive = false;
    this.attemptSeq += 1;
    this.onDismissed();
    if (!this.succeeded) {
      this.onCancelActive();
    }
  }

  private setSourceFailure(sourceId: string, reason: string | undefined): void {
    const next: Record<string, string> = {};
    const keys: Array<string> = Object.keys(this.failedReasons);
    for (let i: number = 0; i < keys.length; i++) {
      const k: string = keys[i];
      if (k === sourceId) continue;
      next[k] = this.failedReasons[k];
    }
    if (reason !== undefined && reason.length > 0) {
      next[sourceId] = reason;
    }
    this.failedReasons = next;
    this.failedVersion += 1;
  }

  private failedReasonOf(sourceId: string): string | undefined {
    return this.failedReasons[sourceId];
  }

  private shouldShowWorkTitle(opt: OnlineEpisodeSourceOption): boolean {
    const sub: string = opt.workTitle.trim();
    if (sub.length === 0) return false;
    const main: string = this.workTitle.trim();
    if (main.length === 0) return true;
    return sub.toLowerCase() !== main.toLowerCase();
  }

  private async startSource(opt: OnlineEpisodeSourceOption): Promise<void> {
    if (this.resolvingSourceId === opt.sourceId) return;
    const seq: number = ++this.attemptSeq;
    this.onCancelActive();
    this.setSourceFailure(opt.sourceId, undefined);
    this.resolvingSourceId = opt.sourceId;
    this.resolvingText = opt.candidates.length > 1 ? `解析中 1/${opt.candidates.length}` : '解析中…';
    const failCode: string | undefined = await this.onResolveSource(
      opt,
      (text: string): void => {
        if (this.alive && this.attemptSeq === seq) {
          this.resolvingText = text;
        }
      },
      (): void => {
        if (this.alive && this.attemptSeq === seq) {
          this.succeeded = true;
          this.controller.close();
        }
      }
    );
    if (!this.alive || this.attemptSeq !== seq) return;
    if (this.succeeded) return;
    this.resolvingSourceId = '';
    this.resolvingText = '解析中…';
    if (failCode !== undefined && failCode !== 'VOD_SNIFF_CANCELLED') {
      this.setSourceFailure(opt.sourceId, formatSniffFailureReason(failCode));
    }
  }

  @Builder private sourceRow(opt: OnlineEpisodeSourceOption) {
    Row({ space: Tokens.space3 }) {
      Column({ space: 4 }) {
        Row({ space: Tokens.space1 }) {
          Text(opt.sourceName)
            .fontSize(Tokens.fontBody)
            .fontWeight(FontWeight.Medium)
            .fontColor(Tokens.text)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .flexShrink(1)
          if (opt.sourceKind === 'stremio-http') {
            Text('Stremio')
              .fontSize(11)
              .fontWeight(FontWeight.Medium)
              .fontColor(Tokens.accent)
              .backgroundColor(Tokens.accentSoft)
              .padding({ left: 6, right: 6, top: 1, bottom: 1 })
              .borderRadius(6)
              .maxLines(1)
              .flexShrink(0)
          } else {
            if (inspectOnlineSourceBadges(opt).resolution.length > 0) {
              Text(inspectOnlineSourceBadges(opt).resolution)
                .fontSize(11)
                .fontWeight(FontWeight.Medium)
                .fontColor(Tokens.accent)
                .backgroundColor(Tokens.accentSoft)
                .padding({ left: 6, right: 6, top: 1, bottom: 1 })
                .borderRadius(6)
                .maxLines(1)
                .flexShrink(0)
            }
            if (inspectOnlineSourceBadges(opt).hasDirectStream) {
              Text('直链')
                .fontSize(11)
                .fontColor(Tokens.textSecondary)
                .backgroundColor(Tokens.surface)
                .padding({ left: 6, right: 6, top: 1, bottom: 1 })
                .borderRadius(6)
                .maxLines(1)
                .flexShrink(0)
            }
            if (opt.candidates.length > 1) {
              Text(`${opt.candidates.length} 线路`)
                .fontSize(11)
                .fontColor(Tokens.textSecondary)
                .backgroundColor(Tokens.surface)
                .padding({ left: 6, right: 6, top: 1, bottom: 1 })
                .borderRadius(6)
                .maxLines(1)
                .flexShrink(0)
            }
          }
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        if (this.shouldShowWorkTitle(opt)) {
          Text(opt.workTitle)
            .fontSize(Tokens.fontCaption)
            .fontColor(Tokens.textSecondary)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }

        if (this.resolvingSourceId !== opt.sourceId && this.failedReasonOf(opt.sourceId) !== undefined) {
          Row({ space: 4 }) {
            SymbolGlyph($r('sys.symbol.exclamationmark_triangle_fill'))
              .fontSize(12)
              .fontColor([Tokens.danger])
            Text(this.failedReasonOf(opt.sourceId) as string)
              .fontSize(Tokens.fontCaption)
              .fontColor(Tokens.danger)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }.width('100%').alignItems(VerticalAlign.Center)
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      ImmersivePressSurface({
        bgColor: this.failedReasonOf(opt.sourceId) !== undefined && this.resolvingSourceId !== opt.sourceId
          ? Tokens.accentSoft
          : Tokens.accentFill,
        radius: 18,
        fixedHeight: 36,
        minWidth: 68,
        minHeight: 36,
        a11yLabel: this.failedReasonOf(opt.sourceId) !== undefined ? '重试' : '播放',
        onTap: (): void => {
          void this.startSource(opt);
        }
      }) {
        Row({ space: 4 }) {
          if (this.resolvingSourceId === opt.sourceId) {
            LoadingProgress().width(12).height(12).color(Color.White)
            Text(this.resolvingText)
              .fontSize(Tokens.fontCaption)
              .fontWeight(FontWeight.Medium)
              .fontColor(Color.White)
          } else if (this.failedReasonOf(opt.sourceId) !== undefined) {
            Text('重试')
              .fontSize(Tokens.fontCaption)
              .fontWeight(FontWeight.Medium)
              .fontColor(Tokens.accent)
          } else {
            SymbolGlyph($r('sys.symbol.play_fill')).fontSize(12).fontColor([Color.White])
            Text('播放')
              .fontSize(Tokens.fontCaption)
              .fontWeight(FontWeight.Medium)
              .fontColor(Color.White)
          }
        }.padding({ left: 12, right: 12 })
      }
    }
    .width('100%')
    .padding({ left: 16, right: 12, top: 12, bottom: 12 })
    .backgroundColor(Tokens.card)
    .borderRadius(Tokens.radiusL)
    .alignItems(VerticalAlign.Center)
    .onClick((): void => {
      void this.startSource(opt);
    })
  }

  @Builder private sheetBody() {
    Column({ space: Tokens.space2 }) {
      if (this.sheetLoading) {
        Row({ space: Tokens.space2 }) {
          LoadingProgress().width(14).height(14).color(Tokens.accent)
          Text(this.sheetProgressText.length > 0 ? `加载中 ${this.sheetProgressText}` : '正在加载更多在线源…')
            .fontSize(Tokens.fontCaption)
            .fontColor(Tokens.textSecondary)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .width('100%')
        .padding({ left: Tokens.space1, right: Tokens.space1, bottom: 2 })
        .alignItems(VerticalAlign.Center)
      }
      if (this.displaySources.length > 0) {
        ForEach(this.displaySources, (opt: OnlineEpisodeSourceOption) => {
          OnlineEpisodeSourceRow({
            sourceName: opt.sourceName,
            sourceKind: opt.sourceKind,
            candidateCount: opt.candidates.length,
            resolution: inspectOnlineSourceBadges(opt).resolution,
            hasDirectStream: inspectOnlineSourceBadges(opt).hasDirectStream,
            workTitle: opt.workTitle,
            showWorkTitle: this.shouldShowWorkTitle(opt),
            isResolving: this.resolvingSourceId === opt.sourceId,
            resolvingText: this.resolvingText,
            failedReason: this.failedVersion >= 0 ? (this.failedReasonOf(opt.sourceId) ?? '') : '',
            onTap: (): void => { void this.startSource(opt); }
          })
        }, (opt: OnlineEpisodeSourceOption): string =>
          `${opt.sourceId}:${opt.candidates.length}:${inspectOnlineSourceBadges(opt).resolution}:${inspectOnlineSourceBadges(opt).hasDirectStream ? '1' : '0'}`)
      } else if (!this.sheetLoading) {
        Text('当前分集暂无可用在线源')
          .fontSize(Tokens.fontCaption)
          .fontColor(Tokens.textSecondary)
          .width('100%')
          .textAlign(TextAlign.Center)
          .padding({ top: Tokens.space4, bottom: Tokens.space4 })
      }
    }.width('100%')
  }

  build() {
    SheetDialog({
      title: this.sheetTitle,
      panelMotion: true,
      compact: true,
      maxPanelWidth: 480,
      onClose: (): void => {
        if (!this.succeeded) {
          this.onCancelActive();
        }
        this.controller.close();
      }
    }) {
      this.sheetBody()
    }
  }
}

@Entry
@Component
struct AggregateDetailPage {
  @StorageLink('homeTopInsetVp') private topInsetVp: number = 0;
  @StorageLink('homeBottomInsetVp') private bottomInsetVp: number = 0;
  @StorageLink(WATCH_MARK_STORAGE_VERSION_KEY) @Watch('syncWatchStatus') private watchMarkVersion: number = 0;
  @State private hasPayload: boolean = false;
  @State private pageWidthVp: number = 840;
  @State private work: DiscoveryWorkItem = { key: '', category: 'anime', title: '' };
  @State private watchStatus: WatchMarkStatus | undefined = undefined;
  @State private overviewText: string = '';
  @State private overviewExpanded: boolean = false;
  @State private overviewWidth: number = 0;
  @State private heroPosterHeightVp: number = 0;
  @State private heroHeaderHeightVp: number = 0;
  @State private ratings: MediaRatings | undefined = undefined;
  @State private resolvedTmdbVote: number | undefined = undefined;
  @State private resolvedGenres: Array<string> = [];
  @State private resolvedYear: number | undefined = undefined;
  @State private posterFile: string = '';

  @State private ownedEpisodeFiles: Array<OwnedEpisodeFile> = [];
  @State private openingFileId: string = '';

  @State private metaEpisodes: Array<AggregateMetaEpisode> = [];
  @State private metaLoading: boolean = false;
  @State private availableSeasons: Array<number> = [];
  @State private selectedSeason: number = 1;

  @State private keywords: Array<string> = [];
  @State private activeKeyword: string = '';

  @State private items: Array<BtResourceItem> = [];
  @State private mergedBtItems: Array<BtMergedResourceItem> = [];
  @State private sources: Array<BtSourceRule> = [];
  @State private failures: Array<string> = [];
  @State private btLoading: boolean = false;
  @State private btProgress: string = '';
  @State private btTagFilter: BtTagFilter = 'all';
  @State private onlySeeded: boolean = false;
  @State private btSortMode: BtSortMode = 'recommended';
  @State private resolvedImdbId: string = '';
  @State private hasOnlineVodSources: boolean = false;
  @State private hasStremioSources: boolean = false;
  @State private detailMode: 'online' | 'bt' = 'bt';
  @State private vodMovieStreams: Array<VodStreamCandidate> = [];
  @State private vodMovieLoading: boolean = false;
  @State private vodMovieFailures: Array<string> = [];
  @State private vodOpeningEpisodeKey: string = '';
  @State private vodOpeningMovie: boolean = false;
  @State private openingMovieSourceId: string = '';
  @State private openingMovieProgressText: string = '';
  @State private webGroups: Array<VodWebSourceMatchGroup> = [];
  @State private webPendingHttpRules: Array<BtSourceRule> = [];
  @State private webFailedSites: Array<string> = [];
  @State private webSucceededCount: number = 0;
  @State private webSearchLoading: boolean = false;
  @State private webSearchProgressText: string = '';
  @State private webRoutes: Array<VodPlayRoute> = [];
  @State private webRoutesLoading: boolean = false;
  @State private onlineEpisodeCards: Array<OnlineEpisodeCardModel> = [];
  @State private onlineMovieSources: Array<OnlineEpisodeSourceOption> = [];
  @State private onlineSheetOpen: boolean = false;
  @State private activeSniffRequest: VodSniffRequest | undefined = undefined;

  @State private episodeCards: Array<AggregateEpisodeCardModel<BtMergedResourceItem>> = [];

  private token: string = '';
  private payload: AggregateDetailPayload | undefined = undefined;
  private settings: AppPreferences = DEFAULT_PREFERENCES;
  private tmdbClient: TmdbClient | undefined = undefined;
  private ratingService: RatingService | undefined = undefined;
  private ratingSeq: number = 0;
  private activeRatingCacheKey: string = '';
  private tmdbMatchDetailFetched: Set<string> = new Set<string>();
  private alive: boolean = false;
  private queryId: number = 0;
  private metaQueryId: number = 0;
  private resolvedOriginalTitle: string | undefined = undefined;
  private resolvedEnglishTitle: string = '';
  private userSelectedKeyword: boolean = false;
  private imdbRefetchDone: boolean = false;
  private vodMovieLoadedImdbId: string = '';
  private webSearchLoadedKey: string = '';
  private allowedHttpRuleIds: Set<string> = VodSourceService.getSessionAllowedHttpRuleIds();
  private webCandidateIndexBySource: Map<string, number> = new Map<string, number>();
  private webRoutesBySource: Map<string, Array<VodPlayRoute>> = new Map<string, Array<VodPlayRoute>>();
  private hasWebSources: boolean = false;
  private webQuerySeq: number = 0;
  private movieVodQuerySeq: number = 0;
  private sniffSeq: number = 0;
  private sniffResolve: ((res: VodSniffResult) => void) | undefined = undefined;
  private sniffReject: ((err: Error) => void) | undefined = undefined;
  private episodeStremioCache: Map<string, Array<BtResourceItem>> = new Map<string, Array<BtResourceItem>>();
  private session: BtStreamSession | undefined = undefined;
  private source: BtSourceInput | undefined = undefined;
  private downloadTitle: string = '';
  private metadata: TorrentMetadata | undefined = undefined;
  private locations: Array<BtResourceLocation> = [];
  private nextLocation: number = 0;
  private attemptId: number = 0;
  private indices: Array<number> = [];
  private keepRootFolder: boolean = true;
  private pendingEpisodeHint: number | undefined = undefined;
  private episodeSheetDialog: CustomDialogController | undefined = undefined;
  private onlineEpisodeSheetDialog: CustomDialogController | undefined = undefined;
  private onlineSheetSeq: number = 0;
  private activeOnlineSheetCardKey: string = '';
  private onlineSheetUpdater: ((
    sources: Array<OnlineEpisodeSourceOption>,
    loading: boolean,
    progressText: string
  ) => void) | undefined = undefined;
  private keywordDialog: CustomDialogController | undefined = undefined;
  private movieAttemptSeq: number = 0;
  private filesDialog: CustomDialogController | undefined = undefined;
  private bufferDialog: CustomDialogController | undefined = undefined;
  private targetDialog: CustomDialogController | undefined = undefined;
  private initSessionTimer: number = -1;
  private staggerInitTimer: number = -1;
  private heroMeasureTimer: number = -1;
  private pendingHeroPosterHeightVp: number = -1;
  private pendingHeroHeaderHeightVp: number = -1;
  private pendingOverviewWidth: number = -1;
  private touchFeedback?: TouchFeedback;
  private batchFlushTimer: number = -1;
  private pendingBatchResult: BtSearchResult | undefined = undefined;
  private pendingBatchDone: boolean = false;
  @State private movieFilteredBtCount: number = 0;
  private readonly movieBtDataSource: BtMergedItemDataSource = new BtMergedItemDataSource();
  private cachedMovieRef: Array<BtMergedResourceItem> | undefined = undefined;
  private cachedMovieKey: string = '';
  private cachedMovieList: Array<BtMergedResourceItem> = [];
  private cachedTagCountRef: Array<BtMergedResourceItem> | undefined = undefined;
  private cachedTagCountSeeded: boolean = false;
  private cachedTagCounts: Map<string, number> = new Map<string, number>();
  private darkBarsActive: boolean = false;
  private readonly localFolders: LocalFolderRepository = new LocalFolderRepository();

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
      const w: number = this.pendingOverviewWidth;
      if (w > 0 && Math.abs(w - this.overviewWidth) >= 1) {
        this.overviewWidth = w;
      }
      this.pendingHeroPosterHeightVp = -1;
      this.pendingHeroHeaderHeightVp = -1;
      this.pendingOverviewWidth = -1;
    }, 0);
  }

  aboutToAppear(): void {
    this.alive = true;
    this.allowedHttpRuleIds = VodSourceService.getSessionAllowedHttpRuleIds();
    this.touchFeedback = new TouchFeedback(this.getUIContext());
    const narrow: boolean = this.isNarrow();
    const posterW: number = narrow ? 108 : 160;
    this.heroPosterHeightVp = Math.round(posterW * 1.5);
    this.overviewWidth = narrow
      ? Math.max(200, this.pageWidthVp - 32)
      : Math.min(920, Math.max(200, this.pageWidthVp - posterW - 64));
    const rawParams: Object = this.getUIContext().getRouter().getParams() as Object;
    const params: AggregateDetailRouteParams | undefined = rawParams as AggregateDetailRouteParams | undefined;
    if (params === undefined || typeof params.token !== 'string') return;
    const loaded: AggregateDetailPayload | undefined = getAggregateDetailPayload(params.token);
    if (loaded === undefined) return;
    this.token = params.token;
    this.payload = loaded;
    this.settings = loaded.settings;
    this.work = loaded.work;
    this.overviewText = loaded.work.overview ?? '';
    this.resolvedImdbId = loaded.work.imdbId !== undefined && isValidImdbId(loaded.work.imdbId)
      ? loaded.work.imdbId.trim() : '';
    this.resolvedYear = loaded.work.year;
    this.resolvedOriginalTitle = loaded.work.originalTitle;
    if (loaded.initialSeason !== undefined && loaded.initialSeason > 0) {
      this.selectedSeason = loaded.initialSeason;
    }
    this.btSortMode = defaultBtSortMode(loaded.work.category);
    this.watchStatus = peekWatchMark(loaded.work.key);
    this.hasPayload = true;
    void ensureWatchMarksLoaded(this.context()).then((_v: number): void => {
      if (this.alive) this.syncWatchStatus();
    }).catch((): void => {});

    const cacheDir: string = this.context().cacheDir;
    this.initSessionTimer = setTimeout((): void => {
      this.initSessionTimer = -1;
      if (!this.alive) return;
      try { torrentNapi.initSession(cacheDir); } catch (_) {}
    }, 150);

    const builtKeywords: Array<string> = buildBtSearchKeywords(loaded.work);
    this.keywords = builtKeywords;
    this.activeKeyword = pickDefaultBtSearchKeyword(loaded.work, builtKeywords);
    if (loaded.initialDetailMode === 'online') {
      this.detailMode = 'online';
    }

    void this.resolvePosterIfNeeded(loaded.work, loaded.initialPosterFile);
    void this.loadOwnedSources(loaded.work, loaded.snapshot);
    void this.loadMetadataAndEpisodes(loaded.work);
    this.staggerInitTimer = setTimeout((): void => {
      this.staggerInitTimer = -1;
      if (!this.alive) return;
      void this.queryBt();
      void this.checkOnlineVodSources();
      if (loaded.initialDetailMode === 'online') {
        void this.loadOnlineWebSources();
      }
    }, 160);
  }

  onPageShow(): void {
    this.acquireDarkBars();
  }

  onPageHide(): void {
    this.cancelActiveSniff();
    this.releaseDarkBars();
  }

  aboutToDisappear(): void {
    this.alive = false;
    this.releaseDarkBars();
    if (this.initSessionTimer >= 0) {
      clearTimeout(this.initSessionTimer);
      this.initSessionTimer = -1;
    }
    if (this.staggerInitTimer >= 0) {
      clearTimeout(this.staggerInitTimer);
      this.staggerInitTimer = -1;
    }
    if (this.heroMeasureTimer >= 0) {
      clearTimeout(this.heroMeasureTimer);
      this.heroMeasureTimer = -1;
    }
    this.clearPendingBatch();
    this.queryId += 1;
    this.metaQueryId += 1;
    this.episodeSheetDialog?.close();
    this.onlineEpisodeSheetDialog?.close();
    this.onlineSheetOpen = false;
    this.activeOnlineSheetCardKey = '';
    this.onlineSheetUpdater = undefined;
    this.keywordDialog?.close();
    this.filesDialog?.close();
    this.bufferDialog?.close();
    this.targetDialog?.close();
    this.cancelActiveSniff();
    this.cancelBt();
    if (this.token.length > 0) {
      releaseAggregateDetailPayload(this.token);
      this.token = '';
    }
  }

  private context(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext;
  }

  private syncWatchStatus(): void {
    if (this.watchMarkVersion < 0 || this.work.key.length === 0) return;
    this.watchStatus = peekWatchMark(this.work.key);
  }

  private async handleToggleWatchMark(target: WatchMarkStatus): Promise<void> {
    if (this.work.key.length === 0) return;
    try {
      const next: WatchMarkStatus | undefined = await toggleWatchMark(this.context(), this.work, target);
      if (this.alive) this.watchStatus = next;
    } catch (_) {
      if (this.alive) {
        this.getUIContext().getPromptAction().showToast({ message: '保存标记失败' });
      }
    }
  }

  private isNarrow(): boolean {
    return this.pageWidthVp < Tokens.breakpointMedium;
  }

  private collectExpectedTitles(): Array<string> {
    const out: Array<string> = [];
    const seen: Set<string> = new Set<string>();
    const add = (raw: string | undefined): void => {
      if (raw === undefined) return;
      const cleaned: string = raw.trim();
      if (cleaned.length === 0) return;
      const lower: string = cleaned.toLowerCase();
      if (seen.has(lower)) return;
      seen.add(lower);
      out.push(cleaned);
    };
    add(this.work.title);
    add(this.resolvedOriginalTitle);
    add(this.work.originalTitle);
    add(this.resolvedEnglishTitle);
    if (this.work.aliases !== undefined) {
      for (let i: number = 0; i < this.work.aliases.length; i++) {
        add(this.work.aliases[i]);
      }
    }
    return out;
  }

  private ensureRatingService(): RatingService | undefined {
    if (this.ratingService !== undefined) return this.ratingService;
    try {
      this.ratingService = new RatingService(this.context().cacheDir);
    } catch (_) {
      return undefined;
    }
    return this.ratingService;
  }

  private ratingCacheKey(info?: TmdbDetailInfo, match?: PosterMatch): string {
    if (info !== undefined && info.id > 0) return `tmdb_${info.kind}_${info.id}`;
    if (match !== undefined && match.id > 0) return `${matchSource(match)}_${match.kind}_${match.id}`;
    if (this.work.tmdbId !== undefined && this.work.tmdbId > 0) {
      const kind: TmdbKind = this.work.category === 'movie' ? 'movie' : 'tv';
      return `tmdb_${kind}_${this.work.tmdbId}`;
    }
    if (this.work.bangumiId !== undefined && this.work.bangumiId > 0) {
      return `bgm_${this.work.bangumiId}`;
    }
    return `agg_${this.work.key}`;
  }

  private async loadAggregateRatings(info?: TmdbDetailInfo, match?: PosterMatch): Promise<void> {
    const svc: RatingService | undefined = this.ensureRatingService();
    if (svc === undefined) return;
    const seq: number = ++this.ratingSeq;
    const cacheKey: string = this.ratingCacheKey(info, match);
    this.activeRatingCacheKey = cacheKey;
    const kind: TmdbKind = info !== undefined
      ? info.kind
      : (match !== undefined ? match.kind : (this.work.category === 'movie' ? 'movie' : 'tv'));
    const source: PosterSource = info !== undefined
      ? 'tmdb'
      : (match !== undefined
        ? matchSource(match)
        : (this.work.tmdbId !== undefined
          ? 'tmdb'
          : (this.work.bangumiId !== undefined
            ? 'bangumi'
            : (this.work.category === 'anime' ? 'bangumi' : 'tmdb'))));
    const id: number = info !== undefined && info.id > 0
      ? info.id
      : (match !== undefined && match.id > 0
        ? match.id
        : (this.work.tmdbId ?? this.work.bangumiId ?? 0));
    const titles: Array<string> = [];
    const addTitle = (raw: string | undefined): void => {
      if (raw === undefined) return;
      const t: string = raw.trim();
      if (t.length > 0 && titles.indexOf(t) < 0) titles.push(t);
    };
    addTitle(info?.originalTitle);
    addTitle(info?.title);
    addTitle(this.resolvedOriginalTitle);
    addTitle(this.work.originalTitle);
    addTitle(this.work.title);
    addTitle(this.resolvedEnglishTitle);
    const imdbId: string | undefined = info?.imdbId ?? (isValidImdbId(this.resolvedImdbId) ? this.resolvedImdbId : undefined);
    const isAnimation: boolean = info?.isAnimation === true || this.work.category === 'anime';
    const input: RatingLookupInput = {
      cacheKey,
      kind,
      source,
      id,
      titles,
      year: info?.year ?? this.resolvedYear ?? this.work.year,
      imdbId,
      isAnimation,
      originCountries: info?.originCountries
    };
    const res: MediaRatings | undefined = await svc.loadRatings(input).catch((): undefined => undefined);
    if (!this.alive || seq !== this.ratingSeq) return;
    if (res !== undefined) {
      this.ratings = res;
      if (this.resolvedImdbId.length === 0 && res.imdbId !== undefined && isValidImdbId(res.imdbId)) {
        this.resolvedImdbId = res.imdbId.trim();
        this.rebuildOnlineModels();
      }
      if ((this.work.category === 'tv' || this.work.category === 'anime') &&
        (res.imdbId !== undefined || isValidImdbId(this.resolvedImdbId))) {
        void this.loadSeasonImdbRating(this.selectedSeason);
      }
    }
  }

  private async loadSeasonImdbRating(seasonNumber: number): Promise<void> {
    if (this.work.category !== 'tv' && this.work.category !== 'anime') return;
    const imdbId: string | undefined = this.ratings?.imdbId ?? (isValidImdbId(this.resolvedImdbId) ? this.resolvedImdbId : undefined);
    if (imdbId === undefined) return;
    const svc: RatingService | undefined = this.ensureRatingService();
    if (svc === undefined) return;
    const cacheKey: string = this.activeRatingCacheKey.length > 0 ? this.activeRatingCacheKey : this.ratingCacheKey();
    const seq: number = this.ratingSeq;
    const updated: MediaRatings | undefined = await svc.loadImdbSeasonRating(cacheKey, imdbId, seasonNumber)
      .catch((): undefined => undefined);
    if (!this.alive || seq !== this.ratingSeq || updated === undefined) return;
    this.ratings = updated;
  }

  private ratingEntries(): Array<RatingEntry> {
    const tmdbScore: number | undefined = this.resolvedTmdbVote !== undefined
      ? this.resolvedTmdbVote
      : (this.work.tmdbId !== undefined ? this.work.rating : undefined);
    let mergedRatings: MediaRatings | undefined = this.ratings;
    if ((mergedRatings === undefined || mergedRatings.bangumi === undefined) &&
      this.work.bangumiId !== undefined && this.work.rating !== undefined && this.work.rating > 0) {
      mergedRatings = {
        imdbId: mergedRatings?.imdbId,
        imdb: mergedRatings?.imdb,
        imdbSeasons: mergedRatings?.imdbSeasons,
        bangumiId: mergedRatings?.bangumiId ?? this.work.bangumiId,
        bangumi: this.work.rating,
        anilistId: mergedRatings?.anilistId,
        anilist: mergedRatings?.anilist
      };
    }
    const activeSeason: number | undefined = this.work.category === 'tv' && this.availableSeasons.length > 0
      ? this.selectedSeason
      : undefined;
    return buildRatingEntries(tmdbScore, undefined, mergedRatings, activeSeason);
  }

  private heroYearText(): string {
    const year: number | undefined = this.resolvedYear ?? this.work.year;
    return year !== undefined ? String(year) : '';
  }

  private heroGenreText(): string {
    if (this.resolvedGenres.length > 0) {
      return this.resolvedGenres.slice(0, 3).join(' / ');
    }
    const ids: ReadonlyArray<number> | undefined = this.work.genreIds;
    if (ids !== undefined && ids.length > 0) {
      const options: ReadonlyArray<DiscoveryGenreOption> =
        this.work.category === 'movie' ? TMDB_MOVIE_GENRE_OPTIONS : TMDB_TV_GENRE_OPTIONS;
      const mapped: Array<string> = [];
      for (let i: number = 0; i < ids.length && mapped.length < 3; i++) {
        const hit: DiscoveryGenreOption | undefined = options.find(
          (opt: DiscoveryGenreOption): boolean => opt.id === ids[i]
        );
        if (hit !== undefined && mapped.indexOf(hit.label) < 0) {
          mapped.push(hit.label);
        }
      }
      if (mapped.length > 0) return mapped.join(' / ');
    }
    return this.payload?.vodCategory === 'other' ? '其他' : categoryLabel(this.work.category);
  }

  private measureOverviewHeightVp(text: string): number {
    if (this.overviewWidth <= 0) return 0;
    const context = this.getUIContext();
    const size = context.getMeasureUtils().measureTextSize({
      textContent: text, fontSize: Tokens.fontBody, lineHeight: OVERVIEW_LINE_HEIGHT_VP, constraintWidth: this.overviewWidth
    });
    return context.px2vp(Number(size.height));
  }

  private overviewCollapsedLines(text: string): number {
    if (this.isNarrow()) return 3;
    const posterH: number = this.heroPosterHeightVp > 0 ? this.heroPosterHeightVp : 240;
    const headerH: number = this.heroHeaderHeightVp > 0 ? this.heroHeaderHeightVp : 96;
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

  private overviewOverflows(text: string): boolean {
    if (this.overviewWidth <= 0) return false;
    const maxLines: number = this.overviewCollapsedLines(text);
    return this.measureOverviewHeightVp(text) > maxLines * OVERVIEW_LINE_HEIGHT_VP + 0.5;
  }

  private applyResolvedTmdbDetail(detail: TmdbDetailInfo, reqId: number): boolean {
    if (!this.alive || this.metaQueryId !== reqId) return false;
    if (this.overviewText.length === 0 && detail.overview.trim().length > 0) {
      this.overviewText = detail.overview.trim();
    }
    if (this.resolvedGenres.length === 0 && detail.genres.length > 0) {
      this.resolvedGenres = detail.genres.slice();
    }
    if (detail.voteAverage !== undefined && detail.voteAverage > 0) {
      this.resolvedTmdbVote = detail.voteAverage;
    }
    if (this.resolvedYear === undefined && detail.year !== undefined) {
      this.resolvedYear = detail.year;
    }
    if ((this.resolvedOriginalTitle === undefined || this.resolvedOriginalTitle.trim().length === 0) &&
      detail.originalTitle !== undefined && detail.originalTitle.trim().length > 0) {
      this.resolvedOriginalTitle = detail.originalTitle.trim();
    }
    const posterPath: string | undefined = (detail.posterPath !== undefined && detail.posterPath.length > 0)
      ? detail.posterPath
      : (detail.backdropPath !== undefined && detail.backdropPath.length > 0 ? detail.backdropPath : undefined);
    if (this.posterFile.length === 0 && posterPath !== undefined) {
      void this.fetchTmdbPosterIfMissing(posterPath);
    }
    const nextRating: number | undefined = (this.work.rating === undefined && detail.voteAverage !== undefined && detail.voteAverage > 0)
      ? detail.voteAverage : undefined;
    const nextPosterPath: string | undefined = (this.work.tmdbPosterPath === undefined && detail.posterPath !== undefined && detail.posterPath.length > 0)
      ? detail.posterPath : undefined;
    if (nextRating !== undefined || nextPosterPath !== undefined) {
      this.work = {
        key: this.work.key,
        category: this.work.category,
        title: this.work.title,
        originalTitle: this.work.originalTitle,
        aliases: this.work.aliases,
        year: this.work.year,
        posterUrl: this.work.posterUrl,
        tmdbPosterPath: nextPosterPath ?? this.work.tmdbPosterPath,
        rating: nextRating ?? this.work.rating,
        overview: this.overviewText.length > 0 ? this.overviewText : this.work.overview,
        tmdbId: this.work.tmdbId,
        imdbId: this.work.imdbId,
        bangumiId: this.work.bangumiId,
        weekday: this.work.weekday,
        genreIds: this.work.genreIds
      };
    }
    if (this.resolvedImdbId.length === 0 && detail.imdbId !== undefined && isValidImdbId(detail.imdbId)) {
      this.resolvedImdbId = detail.imdbId.trim();
      this.rebuildOnlineModels();
      if (this.detailMode === 'online' && this.work.category === 'movie') {
        void this.loadMovieVodStreams();
      }
      if (!this.imdbRefetchDone) {
        this.imdbRefetchDone = true;
        return true;
      }
    }
    return false;
  }

  private async enrichFromTmdbMatch(client: TmdbClient, match: PosterMatch): Promise<void> {
    if (!this.alive) return;
    if (matchSource(match) !== 'tmdb') {
      if (this.ratingSeq === 0) {
        void this.loadAggregateRatings(undefined, match);
      }
      return;
    }
    const key: string = `${match.kind}_${match.id}`;
    if (this.tmdbMatchDetailFetched.has(key)) return;
    this.tmdbMatchDetailFetched.add(key);
    const needsDetail: boolean = this.overviewText.length === 0 ||
      this.resolvedGenres.length === 0 ||
      this.resolvedTmdbVote === undefined;
    if (!needsDetail) {
      if (this.ratingSeq === 0) {
        void this.loadAggregateRatings(undefined, match);
      }
      return;
    }
    const detail: TmdbDetailInfo | undefined = await client.detail(match.kind, match.id)
      .catch((): undefined => undefined);
    if (!this.alive) return;
    if (detail !== undefined) {
      this.applyResolvedTmdbDetail(detail, this.metaQueryId);
      void this.loadAggregateRatings(detail, match);
    } else if (this.ratingSeq === 0) {
      void this.loadAggregateRatings(undefined, match);
    }
  }

  private applyEnglishTitle(rawTitle: string, category: string): boolean {
    const enTitle: string = rawTitle.trim();
    if (enTitle.length === 0 || !HAS_LATIN_RE.test(enTitle)) return false;
    this.resolvedEnglishTitle = enTitle;
    const year: number | undefined = this.resolvedYear ?? this.work.year;
    const hasYear: boolean = category === 'movie' && year !== undefined && Number.isInteger(year) && year >= 1880 && year <= 2200;
    const prefixed: Array<string> = [];
    const seen: Set<string> = new Set<string>();
    const addKw = (kw: string): void => {
      const cleaned: string = kw.trim();
      if (cleaned.length === 0) return;
      const lower: string = cleaned.toLowerCase();
      if (seen.has(lower)) return;
      seen.add(lower);
      prefixed.push(cleaned);
    };
    if (hasYear) {
      addKw(`${enTitle} ${year}`);
    }
    addKw(enTitle);
    for (let i: number = 0; i < this.keywords.length; i++) {
      addKw(this.keywords[i]);
    }
    this.keywords = prefixed;
    if (!this.userSelectedKeyword && !HAS_LATIN_RE.test(this.activeKeyword)) {
      const defaultKw: string = hasYear ? `${enTitle} ${year}` : enTitle;
      if (defaultKw !== this.activeKeyword) {
        this.activeKeyword = defaultKw;
        return true;
      }
    }
    return false;
  }

  private async ensureTmdbClient(): Promise<TmdbClient | undefined> {
    if (this.tmdbClient !== undefined) return this.tmdbClient;
    const key: string | undefined = peekTmdbKey() ?? await loadTmdbKey().catch((): undefined => undefined);
    if (!this.alive || key === undefined || key.trim().length === 0) return undefined;
    const endpoints: TmdbEndpoints = {
      apiBase: this.settings.tmdbApiBaseUrl ?? DEFAULT_TMDB_API_BASE,
      imageBase: this.settings.tmdbImageBaseUrl ?? DEFAULT_TMDB_IMAGE_BASE
    };
    this.tmdbClient = new TmdbClient(this.context().cacheDir, key, this.settings.posterLanguage ?? 'zh-CN', endpoints);
    return this.tmdbClient;
  }

  private async fetchTmdbPosterIfMissing(imagePath: string): Promise<void> {
    if (this.posterFile.length > 0 || imagePath.length === 0) return;
    const client: TmdbClient | undefined = await this.ensureTmdbClient();
    if (client === undefined || !this.alive || this.posterFile.length > 0) return;
    const path: string | undefined = await client.poster(imagePath).catch((): undefined => undefined);
    if (this.alive && path !== undefined && path.length > 0 && this.posterFile.length === 0) {
      this.posterFile = path;
    }
  }

  private isSafeCachedPosterPath(raw: string | undefined): boolean {
    if (raw === undefined) return false;
    const trimmed: string = raw.trim();
    if (trimmed.length === 0 || trimmed.length > 512) return false;
    if (/[\u0000-\u001F\u007F]/.test(trimmed) || trimmed.includes('..') || trimmed.includes('\\')) return false;
    const normCache: string = this.context().cacheDir.replace(/\/+$/, '');
    return normCache.length > 0 && trimmed.startsWith(`${normCache}/`);
  }

  private enrichWorkPosterMeta(
    posterUrl?: string,
    tmdbPosterPath?: string,
    rating?: number,
    year?: number
  ): void {
    const nextPosterUrl: string | undefined = (this.work.posterUrl === undefined || this.work.posterUrl.length === 0) &&
      posterUrl !== undefined && posterUrl.length > 0 ? posterUrl : undefined;
    const nextTmdbPosterPath: string | undefined = (this.work.tmdbPosterPath === undefined || this.work.tmdbPosterPath.length === 0) &&
      tmdbPosterPath !== undefined && tmdbPosterPath.length > 0 ? tmdbPosterPath : undefined;
    const nextRating: number | undefined = this.work.rating === undefined && rating !== undefined && rating > 0
      ? rating : undefined;
    const nextYear: number | undefined = this.work.year === undefined && year !== undefined &&
      Number.isInteger(year) && year >= 1880 && year <= 2200 ? year : undefined;
    if (nextYear !== undefined && this.resolvedYear === undefined) {
      this.resolvedYear = nextYear;
    }
    if (nextPosterUrl === undefined && nextTmdbPosterPath === undefined &&
      nextRating === undefined && nextYear === undefined) {
      return;
    }
    this.work = {
      key: this.work.key,
      category: this.work.category,
      title: this.work.title,
      originalTitle: this.work.originalTitle,
      aliases: this.work.aliases,
      year: nextYear ?? this.work.year,
      posterUrl: nextPosterUrl ?? this.work.posterUrl,
      tmdbPosterPath: nextTmdbPosterPath ?? this.work.tmdbPosterPath,
      rating: nextRating ?? this.work.rating,
      overview: this.overviewText.length > 0 ? this.overviewText : this.work.overview,
      tmdbId: this.work.tmdbId,
      imdbId: this.work.imdbId,
      bangumiId: this.work.bangumiId,
      weekday: this.work.weekday,
      genreIds: this.work.genreIds
    };
  }

  private async loadBangumiPosterIfMissing(posterUrl: string): Promise<boolean> {
    if (!this.alive || this.posterFile.length > 0 || posterUrl.length === 0) return this.posterFile.length > 0;
    const path: string | undefined = await fetchBangumiPoster(posterUrl, this.context().cacheDir)
      .catch((): undefined => undefined);
    if (this.alive && path !== undefined && path.length > 0 && this.posterFile.length === 0) {
      this.posterFile = path;
      return true;
    }
    return this.posterFile.length > 0;
  }

  private async resolvePosterIfNeeded(work: DiscoveryWorkItem, initialPosterFile?: string): Promise<void> {
    if (this.posterFile.length > 0) return;
    const cacheDir: string = this.context().cacheDir;

    if (this.isSafeCachedPosterPath(initialPosterFile)) {
      const candidate: string = (initialPosterFile as string).trim();
      try {
        if (await fs.access(candidate)) {
          if (this.alive && this.posterFile.length === 0) {
            this.posterFile = candidate;
            return;
          }
        }
      } catch (_) {
        // cached file missing or evicted; continue fallback chain
      }
    }

    if (!this.alive || this.posterFile.length > 0) return;

    if (work.posterUrl !== undefined && work.posterUrl.length > 0) {
      await this.loadBangumiPosterIfMissing(work.posterUrl);
      if (this.posterFile.length > 0) return;
    }
    if (work.tmdbPosterPath !== undefined && work.tmdbPosterPath.length > 0) {
      await this.fetchTmdbPosterIfMissing(work.tmdbPosterPath);
      if (this.posterFile.length > 0) return;
    }

    if (!this.alive || this.posterFile.length > 0) return;

    await ensureWatchMarksLoaded(this.context()).catch((): number => 0);
    if (!this.alive || this.posterFile.length > 0) return;
    const watchRecord: WatchMarkRecord | undefined = peekWatchMarkRecord(work.key);
    if (watchRecord !== undefined) {
      this.enrichWorkPosterMeta(watchRecord.posterUrl, watchRecord.tmdbPosterPath, watchRecord.rating, watchRecord.year);
      if (watchRecord.posterUrl !== undefined && watchRecord.posterUrl.length > 0) {
        await this.loadBangumiPosterIfMissing(watchRecord.posterUrl);
        if (this.posterFile.length > 0) return;
      }
      if (watchRecord.tmdbPosterPath !== undefined && watchRecord.tmdbPosterPath.length > 0) {
        await this.fetchTmdbPosterIfMissing(watchRecord.tmdbPosterPath);
        if (this.posterFile.length > 0) return;
      }
    }

    if (!this.alive || this.posterFile.length > 0) return;

    if (work.category === 'anime') {
      const cachedEntry: BangumiCalendarEntry | undefined = await lookupCachedBangumiCalendarEntry(
        cacheDir,
        work.bangumiId,
        work.title
      ).catch((): undefined => undefined);
      if (!this.alive || this.posterFile.length > 0) return;
      if (cachedEntry !== undefined) {
        const parsedYear: number | undefined = /^\d{4}/.test(cachedEntry.airDate)
          ? Number(cachedEntry.airDate.slice(0, 4))
          : undefined;
        this.enrichWorkPosterMeta(cachedEntry.posterUrl, undefined, cachedEntry.rating, parsedYear);
        if (cachedEntry.posterUrl !== undefined && cachedEntry.posterUrl.length > 0) {
          await this.loadBangumiPosterIfMissing(cachedEntry.posterUrl);
          if (this.posterFile.length > 0) return;
        }
      }
    }

    const queryTitle: string = work.title.trim();
    if (!this.alive || this.posterFile.length > 0 || queryTitle.length === 0) return;

    if (work.category === 'anime') {
      const hit: BangumiSubjectResult | undefined = await searchBangumiBridge(queryTitle, this.resolvedYear ?? work.year)
        .catch((): undefined => undefined);
      if (!this.alive || this.posterFile.length > 0) return;
      if (hit !== undefined && hit.posterUrl !== undefined && hit.posterUrl.length > 0) {
        this.enrichWorkPosterMeta(hit.posterUrl, undefined, hit.score, hit.year);
        await this.loadBangumiPosterIfMissing(hit.posterUrl);
        if (this.posterFile.length > 0) return;
      }
    }

    if (!this.alive || this.posterFile.length > 0) return;
    const client: TmdbClient | undefined = await this.ensureTmdbClient();
    if (client === undefined || !this.alive || this.posterFile.length > 0) return;
    const match: PosterMatch | undefined = await client.match({
      query: queryTitle,
      year: this.resolvedYear ?? work.year,
      isEpisode: work.category !== 'movie',
      hints: work.category === 'anime' ? { isAnime: true } : undefined
    }).catch((): undefined => undefined);
    if (match === undefined || !this.alive) return;
    if (this.posterFile.length === 0) {
      const path: string | undefined = await client.posterForMatch(match).catch((): undefined => undefined);
      if (this.alive && path !== undefined && path.length > 0 && this.posterFile.length === 0) {
        this.posterFile = path;
        if ((match.source === undefined || match.source === 'tmdb') && match.posterPath.startsWith('/')) {
          this.enrichWorkPosterMeta(undefined, match.posterPath, undefined, match.year);
        } else if (match.externalPosterUrl !== undefined && match.externalPosterUrl.length > 0) {
          this.enrichWorkPosterMeta(match.externalPosterUrl, undefined, undefined, match.year);
        }
      }
    }
    void this.enrichFromTmdbMatch(client, match);
  }

  private async loadOwnedSources(work: DiscoveryWorkItem, snapshot: OwnedLibrarySnapshot | undefined): Promise<void> {
    try {
      const merged: Array<OwnedMediaMatch> = await matchWorkDetailed(this.context(), work, snapshot);
      if (!this.alive) return;
      if (merged.length > 0) {
        const files: Array<OwnedEpisodeFile> = await loadOwnedEpisodeFiles(this.context(), merged);
        if (!this.alive) return;
        this.ownedEpisodeFiles = files;
        this.rebuildEpisodeCards();
      }
    } catch (_) {
      // keep existing episode cards
    }
  }

  private async loadMetadataAndEpisodes(work: DiscoveryWorkItem): Promise<void> {
    if (work.category === 'anime' && work.bangumiId !== undefined) {
      const reqId: number = ++this.metaQueryId;
      this.metaLoading = true;
      void this.loadAnimeDetail(work);
      void this.loadAggregateRatings();
      try {
        const eps: Array<BangumiEpisodeItem> = await fetchBangumiEpisodes(work.bangumiId);
        if (!this.alive || this.metaQueryId !== reqId) return;
        const mapped: Array<AggregateMetaEpisode> = [];
        for (let i: number = 0; i < eps.length; i++) {
          const ep: BangumiEpisodeItem = eps[i];
          const num: number = ep.ep > 0 && Number.isInteger(ep.ep)
            ? ep.ep
            : (ep.sort > 0 && Number.isInteger(ep.sort) ? ep.sort : i + 1);
          const title: string = ep.nameCn.length > 0 ? ep.nameCn : ep.name;
          mapped.push({
            episodeNumber: num,
            title,
            airDate: ep.airDate.length > 0 ? ep.airDate : undefined
          });
        }
        this.metaEpisodes = mapped;
        this.rebuildEpisodeCards();
      } catch (_) {
        // leave metaEpisodes empty; BT items still form cards
      } finally {
        if (this.alive && this.metaQueryId === reqId) this.metaLoading = false;
      }
      return;
    }

    if (work.category === 'movie' && work.tmdbId !== undefined) {
      const reqId: number = ++this.metaQueryId;
      this.metaLoading = true;
      try {
        const client: TmdbClient | undefined = await this.ensureTmdbClient();
        if (client === undefined || !this.alive || this.metaQueryId !== reqId) {
          if (this.alive && this.ratingSeq === 0) void this.loadAggregateRatings();
          return;
        }
        const detail: TmdbDetailInfo | undefined = await client.detail('movie', work.tmdbId);
        if (!this.alive || this.metaQueryId !== reqId) return;
        let needRefetch: boolean = false;
        if (detail !== undefined) {
          needRefetch = this.applyResolvedTmdbDetail(detail, reqId);
          void this.loadAggregateRatings(detail);
        } else if (this.ratingSeq === 0) {
          void this.loadAggregateRatings();
        }
        const baseTitle: string = (this.resolvedOriginalTitle ?? work.originalTitle ?? work.title).trim();
        if (NON_LATIN_TITLE_RE.test(baseTitle)) {
          const enTitle: string | undefined = await client.englishTitle('movie', work.tmdbId)
            .catch((): undefined => undefined);
          if (!this.alive || this.metaQueryId !== reqId) return;
          if (enTitle !== undefined && this.applyEnglishTitle(enTitle, 'movie')) {
            needRefetch = true;
          }
        }
        if (needRefetch) {
          void this.queryBt();
        }
      } catch (_) {
        if (this.alive && this.ratingSeq === 0) void this.loadAggregateRatings();
      } finally {
        if (this.alive && this.metaQueryId === reqId) this.metaLoading = false;
      }
      return;
    }

    if ((work.category === 'tv' || work.category === 'anime') && work.tmdbId !== undefined) {
      const reqId: number = ++this.metaQueryId;
      this.metaLoading = true;
      try {
        const client: TmdbClient | undefined = await this.ensureTmdbClient();
        if (client === undefined || !this.alive || this.metaQueryId !== reqId) {
          if (this.alive && this.ratingSeq === 0) void this.loadAggregateRatings();
          return;
        }
        const detail: TmdbDetailInfo | undefined = await client.detail('tv', work.tmdbId);
        if (!this.alive || this.metaQueryId !== reqId) return;
        let needRefetch: boolean = false;
        if (detail !== undefined) {
          needRefetch = this.applyResolvedTmdbDetail(detail, reqId);
          void this.loadAggregateRatings(detail);
          const totalSeasons: number = detail.numberOfSeasons !== undefined && detail.numberOfSeasons > 0
            ? Math.min(detail.numberOfSeasons, MAX_SEASON_TABS)
            : 1;
          const seasons: Array<number> = [];
          for (let s: number = 1; s <= totalSeasons; s++) seasons.push(s);
          this.availableSeasons = seasons;
          if (!seasons.includes(this.selectedSeason)) this.selectedSeason = seasons[0];
        } else {
          this.availableSeasons = [1];
          this.selectedSeason = 1;
          if (this.ratingSeq === 0) void this.loadAggregateRatings();
        }
        const baseTitle: string = (this.resolvedOriginalTitle ?? work.originalTitle ?? work.title).trim();
        if (NON_LATIN_TITLE_RE.test(baseTitle)) {
          const enTitle: string | undefined = await client.englishTitle('tv', work.tmdbId)
            .catch((): undefined => undefined);
          if (!this.alive || this.metaQueryId !== reqId) return;
          if (enTitle !== undefined && this.applyEnglishTitle(enTitle, 'tv')) {
            needRefetch = true;
          }
        }
        if (needRefetch) {
          void this.queryBt();
        }
        await this.loadTmdbSeasonEpisodes(client, work.tmdbId, this.selectedSeason, reqId);
      } catch (_) {
        if (this.alive && this.ratingSeq === 0) void this.loadAggregateRatings();
      } finally {
        if (this.alive && this.metaQueryId === reqId) this.metaLoading = false;
      }
      return;
    }

    // No tmdbId or bangumiId: try TMDB match for overview/genres/rating, and load multi-source ratings.
    void this.enrichMissingMetaWithoutIds(work);
  }

  private async enrichMissingMetaWithoutIds(work: DiscoveryWorkItem): Promise<void> {
    const queryTitle: string = work.title.trim();
    if (queryTitle.length > 0 && (this.overviewText.length === 0 || this.resolvedGenres.length === 0 || this.resolvedTmdbVote === undefined)) {
      const client: TmdbClient | undefined = await this.ensureTmdbClient();
      if (client !== undefined && this.alive) {
        const match: PosterMatch | undefined = await client.match({
          query: queryTitle,
          year: this.resolvedYear ?? work.year,
          isEpisode: work.category !== 'movie',
          hints: work.category === 'anime' ? { isAnime: true } : undefined
        }).catch((): undefined => undefined);
        if (match !== undefined && this.alive) {
          await this.enrichFromTmdbMatch(client, match);
          return;
        }
      }
    }
    if (this.alive && this.ratingSeq === 0) {
      void this.loadAggregateRatings();
    }
  }

  private async loadTmdbSeasonEpisodes(
    client: TmdbClient,
    tvId: number,
    seasonNum: number,
    reqId: number
  ): Promise<void> {
    const epMap: Map<number, TmdbEpisodeInfo> | undefined = await client.season(tvId, seasonNum);
    if (!this.alive || this.metaQueryId !== reqId) return;
    if (epMap === undefined) {
      this.metaEpisodes = [];
      this.rebuildEpisodeCards();
      return;
    }
    const list: Array<TmdbEpisodeInfo> = Array.from(epMap.values())
      .filter((ep: TmdbEpisodeInfo): boolean => ep.episodeNumber > 0)
      .sort((a: TmdbEpisodeInfo, b: TmdbEpisodeInfo): number => a.episodeNumber - b.episodeNumber);
    const mapped: Array<AggregateMetaEpisode> = list.map((ep: TmdbEpisodeInfo): AggregateMetaEpisode => ({
      episodeNumber: ep.episodeNumber,
      title: ep.name,
      seasonNumber: seasonNum
    }));
    this.metaEpisodes = mapped;
    this.rebuildEpisodeCards();
  }

  private async switchSeason(seasonNum: number): Promise<void> {
    if (seasonNum === this.selectedSeason || this.work.tmdbId === undefined) return;
    this.selectedSeason = seasonNum;
    this.rebuildEpisodeCards();
    if (isValidImdbId(this.resolvedImdbId) || this.ratings?.imdbId !== undefined) {
      void this.loadSeasonImdbRating(seasonNum);
    }
    if (this.detailMode === 'online' && this.hasWebSources) {
      void this.loadOnlineWebSources(false);
    }
    const reqId: number = ++this.metaQueryId;
    this.metaLoading = true;
    try {
      const client: TmdbClient | undefined = await this.ensureTmdbClient();
      if (client === undefined || !this.alive || this.metaQueryId !== reqId) return;
      await this.loadTmdbSeasonEpisodes(client, this.work.tmdbId, seasonNum, reqId);
    } catch (_) {
      // keep existing cards
    } finally {
      if (this.alive && this.metaQueryId === reqId) this.metaLoading = false;
    }
  }

  private async loadAnimeDetail(work: DiscoveryWorkItem): Promise<void> {
    if (work.bangumiId === undefined) return;
    try {
      let detail: BangumiSubjectDetail | undefined = await fetchBangumiSubjectDetail(work.bangumiId);
      if (!this.alive) return;
      if (detail === undefined || detail.summary.trim().length === 0) {
        const queryTitle: string = work.title.trim();
        if (queryTitle.length > 0) {
          const hit: BangumiSubjectResult | undefined = await searchBangumiBridge(queryTitle, this.resolvedYear ?? work.year)
            .catch((): undefined => undefined);
          if (!this.alive) return;
          if (hit !== undefined && hit.id > 0 && hit.id !== work.bangumiId) {
            const bridgeDetail: BangumiSubjectDetail | undefined = await fetchBangumiSubjectDetail(hit.id)
              .catch((): undefined => undefined);
            if (!this.alive) return;
            if (bridgeDetail !== undefined && (detail === undefined || bridgeDetail.summary.trim().length > 0)) {
              detail = bridgeDetail;
            }
          }
        }
      }
      if (detail === undefined) return;
      if (this.overviewText.length === 0 && detail.summary.trim().length > 0) {
        this.overviewText = detail.summary.trim();
      }
      if (this.posterFile.length === 0 && detail.posterUrl !== undefined && detail.posterUrl.length > 0) {
        void fetchBangumiPoster(detail.posterUrl, this.context().cacheDir)
          .then((path: string | undefined): void => {
            if (this.alive && path !== undefined && path.length > 0 && this.posterFile.length === 0) {
              this.posterFile = path;
            }
          })
          .catch((): void => {});
      }
      const hasNewPosterUrl: boolean = this.work.posterUrl === undefined &&
        detail.posterUrl !== undefined && detail.posterUrl.length > 0;
      const hasNewRating: boolean = this.work.rating === undefined &&
        detail.rating !== undefined && detail.rating > 0;
      if (detail.aliases.length > 0 || hasNewPosterUrl || hasNewRating) {
        const enriched: DiscoveryWorkItem = {
          key: this.work.key,
          category: this.work.category,
          title: this.work.title,
          originalTitle: this.work.originalTitle,
          aliases: detail.aliases.length > 0 ? detail.aliases : this.work.aliases,
          year: this.work.year,
          posterUrl: this.work.posterUrl ?? detail.posterUrl,
          tmdbPosterPath: this.work.tmdbPosterPath,
          rating: this.work.rating ?? detail.rating,
          overview: this.overviewText.length > 0 ? this.overviewText : this.work.overview,
          tmdbId: this.work.tmdbId,
          imdbId: this.work.imdbId,
          bangumiId: this.work.bangumiId,
          weekday: this.work.weekday,
          genreIds: this.work.genreIds
        };
        this.work = enriched;
        if (detail.aliases.length > 0) {
          this.keywords = buildBtSearchKeywords(enriched);
        }
      }
    } catch (_) {
      // best-effort enrichment
    }
  }

  private filteredOwnedForActiveSeason(): Array<OwnedEpisodeFile> {
    if (this.work.category === 'tv' && this.availableSeasons.length > 1) {
      return this.ownedEpisodeFiles.filter((file: OwnedEpisodeFile): boolean =>
        file.seasonNumber === undefined || file.seasonNumber === this.selectedSeason);
    }
    return this.ownedEpisodeFiles;
  }

  private episodeStremioKey(season: number, episode: number): string {
    return `${season}:${episode}`;
  }

  private mergeCachedStremioForSeason(season: number): Array<BtMergedResourceItem> {
    const extra: Array<BtResourceItem> = [];
    const prefix: string = `${season}:`;
    this.episodeStremioCache.forEach((items: Array<BtResourceItem>, key: string): void => {
      if (key.startsWith(prefix)) {
        for (let i: number = 0; i < items.length; i++) {
          extra.push(items[i]);
        }
      }
    });
    if (extra.length === 0) return this.mergedBtItems;
    const merged: Array<BtMergedResourceItem> = mergeEpisodeBtItems(this.mergedBtItems, extra);
    return filterBtQualityBaseline(merged, this.work.category);
  }

  private rebuildOnlineModels(): void {
    const metaRefs: Array<OnlineMetaEpisodeRef> = [];
    for (let i: number = 0; i < this.metaEpisodes.length; i++) {
      const m: AggregateMetaEpisode = this.metaEpisodes[i];
      if (m.episodeNumber > 0 && Number.isInteger(m.episodeNumber)) {
        metaRefs.push({ episodeNumber: m.episodeNumber, title: m.title });
      }
    }
    const stremioOption: OnlineEpisodeSourceOption | undefined =
      this.hasStremioSources && isValidImdbId(this.resolvedImdbId)
        ? {
            sourceId: STREMIO_OPTION_ID,
            sourceName: 'Stremio',
            sourceKind: 'stremio-http',
            workTitle: '在线直链',
            candidates: []
          }
        : undefined;
    this.onlineEpisodeCards = buildOnlineEpisodeCards(metaRefs, this.webRoutes, stremioOption);
    this.onlineMovieSources = groupOnlineMovieSources(this.webRoutes);
    this.pushOnlineSheetUpdate();
  }

  private findOnlineEpisodeCard(cardKey: string): OnlineEpisodeCardModel | undefined {
    for (let i: number = 0; i < this.onlineEpisodeCards.length; i++) {
      if (this.onlineEpisodeCards[i].key === cardKey) {
        return this.onlineEpisodeCards[i];
      }
    }
    return undefined;
  }

  private pushOnlineSheetUpdate(): void {
    if (!this.onlineSheetOpen || this.onlineSheetUpdater === undefined || this.activeOnlineSheetCardKey.length === 0) {
      return;
    }
    const latest: OnlineEpisodeCardModel | undefined = this.findOnlineEpisodeCard(this.activeOnlineSheetCardKey);
    if (latest === undefined) return;
    const loading: boolean = this.webSearchLoading || this.webRoutesLoading;
    this.onlineSheetUpdater(latest.sources.slice(), loading, this.webSearchProgressText);
  }

  private rebuildEpisodeCards(): void {
    if (this.work.category === 'movie') return;
    const activeSeason: number | undefined = this.work.category === 'tv' ? this.selectedSeason : undefined;
    const mergedWithSeasonStremio: Array<BtMergedResourceItem> = this.mergeCachedStremioForSeason(this.selectedSeason);
    this.episodeCards = buildEpisodeCards(
      this.metaEpisodes,
      this.filteredOwnedForActiveSeason(),
      mergedWithSeasonStremio,
      activeSeason
    );
    this.rebuildOnlineModels();
  }

  private clearPendingBatch(): void {
    if (this.batchFlushTimer >= 0) {
      clearTimeout(this.batchFlushTimer);
      this.batchFlushTimer = -1;
    }
    this.pendingBatchResult = undefined;
    this.pendingBatchDone = false;
  }

  private async queryBt(): Promise<void> {
    const id: number = ++this.queryId;
    this.clearPendingBatch();
    this.btLoading = true;
    this.items = [];
    this.mergedBtItems = [];
    this.syncMovieBtDataSource();
    this.failures = [];
    this.btProgress = '正在检索资源…';
    this.rebuildEpisodeCards();
    const endpoints: BtEndpoints = {
      mikanBaseUrl: this.settings.mikanBaseUrl ?? DEFAULT_MIKAN_BASE_URL,
      dmhyBaseUrl: this.settings.dmhyBaseUrl ?? DEFAULT_DMHY_BASE_URL
    };
    const expectedTitles: Array<string> = this.collectExpectedTitles();
    const searchContext: BtSearchContext = {
      category: this.work.category,
      imdbId: isValidImdbId(this.resolvedImdbId) ? this.resolvedImdbId : undefined,
      year: this.resolvedYear ?? this.work.year,
      expectedTitles: expectedTitles.length > 0 ? expectedTitles : undefined
    };
    try {
      const result: BtSearchResult = await BtSourceService.queryByCategory(
        this.activeKeyword,
        this.work.category,
        'all',
        endpoints,
        this.context().cacheDir,
        (batch: BtSearchResult, completed: number, total: number): boolean => {
          if (!this.alive || this.queryId !== id) return false;
          this.showBatch(batch, false);
          this.btProgress = `已查询 ${completed} / ${total} 个数据源`;
          return true;
        },
        searchContext
      );
      if (!this.alive || this.queryId !== id) return;
      this.showBatch(result, true);
    } catch (_) {
      if (this.alive && this.queryId === id) this.failures = ['数据源'];
    } finally {
      if (this.alive && this.queryId === id) this.btLoading = false;
    }
  }

  private applyBatch(result: BtSearchResult): void {
    this.items = result.items;
    this.sources = result.sources;
    this.mergedBtItems = mergeCrossSiteItems(result.items);
    this.syncMovieBtDataSource();
    this.failures = result.failedSites.map((site: string): string =>
      result.sources.find((rule: BtSourceRule): boolean => rule.id === site)?.name ?? '数据源');
    this.rebuildEpisodeCards();
  }

  private showBatch(result: BtSearchResult, done: boolean = true): void {
    if (done) {
      this.clearPendingBatch();
      this.applyBatch(result);
      return;
    }
    this.pendingBatchResult = result;
    this.pendingBatchDone = false;
    if (this.batchFlushTimer >= 0) return;
    this.batchFlushTimer = setTimeout((): void => {
      this.batchFlushTimer = -1;
      const pending: BtSearchResult | undefined = this.pendingBatchResult;
      this.pendingBatchResult = undefined;
      this.pendingBatchDone = false;
      if (!this.alive || pending === undefined) return;
      this.applyBatch(pending);
    }, 150);
  }

  private selectKeyword(word: string): void {
    const cleaned: string = word.trim();
    if (cleaned.length === 0) return;
    this.userSelectedKeyword = true;
    if (!this.keywords.includes(cleaned)) {
      this.keywords = this.keywords.concat([cleaned]);
    }
    const sameKeyword: boolean = cleaned === this.activeKeyword;
    this.activeKeyword = cleaned;
    if (!sameKeyword) {
      this.webCandidateIndexBySource.clear();
      this.webRoutesBySource.clear();
      this.webGroups = [];
      this.webRoutes = [];
      this.webFailedSites = [];
      this.webSucceededCount = 0;
      this.rebuildOnlineModels();
    }
    this.webSearchLoadedKey = '';
    if (!sameKeyword || this.btLoading || this.failures.length > 0) {
      void this.queryBt();
    }
    if (this.detailMode === 'online') {
      void this.loadOnlineWebSources(true);
    }
  }

  private openKeywordDialog(): void {
    this.keywordDialog?.close();
    this.keywordDialog = new CustomDialogController({
      builder: KeywordPickerDialog({
        keywords: this.keywords,
        activeKeyword: this.activeKeyword,
        onSelect: (kw: string): void => this.selectKeyword(kw)
      }),
      customStyle: true,
      alignment: DialogAlignment.Center
    });
    this.keywordDialog.open();
  }

  private openEpisodeSheet(card: AggregateEpisodeCardModel<BtMergedResourceItem>): void {
    this.episodeSheetDialog?.close();
    const sheetTitle: string = card.title.length > 0 ? `${card.label} · ${card.title}` : card.label;
    const canQueryStremio: boolean = card.episodeNumber !== undefined &&
      card.episodeNumber > 0 &&
      isValidImdbId(this.resolvedImdbId);
    const imdbIdSnapshot: string = this.resolvedImdbId;
    const seasonSnapshot: number = this.selectedSeason;
    const episodeSnapshot: number = card.episodeNumber ?? 0;
    const cacheDirSnapshot: string = this.context().cacheDir;
    const stremioLoader: ((forceRefresh?: boolean) => Promise<BtSearchResult>) | undefined = canQueryStremio
      ? (forceRefresh?: boolean): Promise<BtSearchResult> => BtSourceService.queryStremioEpisode(
          imdbIdSnapshot,
          seasonSnapshot,
          episodeSnapshot,
          cacheDirSnapshot,
          forceRefresh === true
        )
      : undefined;
    this.episodeSheetDialog = new CustomDialogController({
      builder: EpisodeSourcesSheet({
        sheetTitle,
        category: this.work.category,
        ownedFiles: card.ownedFiles,
        btItems: card.btItems,
        btLoading: this.btLoading,
        btProgress: this.btProgress,
        failures: this.failures,
        activeKeyword: this.activeKeyword,
        initialSortMode: this.btSortMode,
        loadEpisodeStremio: stremioLoader,
        onStremioLoaded: (loadedItems: Array<BtResourceItem>): void => {
          if (!this.alive || !canQueryStremio) return;
          this.episodeStremioCache.set(this.episodeStremioKey(seasonSnapshot, episodeSnapshot), loadedItems.slice());
          this.rebuildEpisodeCards();
        },
        onOpenKeywordDialog: (): void => this.openKeywordDialog(),
        onRetryBt: (): void => { void this.queryBt(); },
        onPlayOwned: (file: OwnedEpisodeFile): void => { void this.handlePlayOwnedFile(file); },
        onPickBt: (item: BtMergedResourceItem, mode: BtPickMode): void => this.pickBt(item, mode, episodeSnapshot > 0 ? episodeSnapshot : undefined)
      }),
      customStyle: true,
      alignment: DialogAlignment.Bottom,
      offset: { dx: 0, dy: -(this.bottomInsetVp + 12) }
    });
    this.episodeSheetDialog.open();
  }

  private cancelBt(): void {
    this.attemptId += 1;
    const session: BtStreamSession | undefined = this.session;
    this.session = undefined;
    this.downloadTitle = '';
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
    const cacheLimitBytes: number = (this.settings.btStreamCacheLimitMb ?? 2048) * 1024 * 1024;
    const trackerUrl: string = this.settings.btTrackerListUrl ?? DEFAULT_TRACKER_LIST_URL;
    while (this.nextLocation < this.locations.length) {
      this.checkAttempt(id);
      const location: BtResourceLocation = this.locations[this.nextLocation++];
      const session: BtStreamSession = new BtStreamSession(this.context(), cacheLimitBytes, mode === 'download');
      this.session = session;
      try {
        const source: BtSourceInput = location.torrent
          ? { torrentBytes: await MikanClient.downloadTorrent(location.url) }
          : { magnet: location.url };
        this.checkAttempt(id);
        const metadata: TorrentMetadata = await session.prepare(source, trackerUrl);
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

  private pickBt(item: BtMergedResourceItem, mode: BtPickMode, episodeHint?: number): void {
    this.cancelBt();
    this.pendingEpisodeHint = episodeHint;
    this.downloadTitle = item.title;
    this.locations = btResourceLocations(item.offers);
    this.openFiles(mode, item.fileIdx);
  }

  private registerPlaybackSubtitleHint(playback: BtStreamPlayback): void {
    const isSeries: boolean = this.work.category === 'tv' || this.work.category === 'anime';
    const parsed: AnitomyElements = parseAnitomy(playback.title);
    const season: number | undefined = isSeries
      ? (parsed.season ?? (this.selectedSeason > 0 ? this.selectedSeason : undefined))
      : undefined;
    const episode: number | undefined = isSeries
      ? (parsed.episode ?? (this.pendingEpisodeHint !== undefined && this.pendingEpisodeHint > 0 ? this.pendingEpisodeHint : undefined))
      : undefined;
    setPlaybackSubtitleHint(playback.streamUrl, {
      imdbId: isValidImdbId(this.resolvedImdbId) ? this.resolvedImdbId : undefined,
      tmdbId: this.work.tmdbId,
      season,
      episode,
      year: this.resolvedYear ?? this.work.year,
      englishTitle: this.resolvedEnglishTitle.length > 0 ? this.resolvedEnglishTitle : undefined,
      title: this.work.title
    });
  }

  private openFiles(mode: BtPickMode, preferredFileIndex?: number): void {
    const id: number = this.attemptId;
    const defaultDirUri: string = this.settings.btDefaultDownloadDirUri ?? '';
    this.filesDialog = new CustomDialogController({
      builder: BtFilePickerDialog({
        mode,
        preferredFileIndex,
        defaultDirName: defaultDirUri.length > 0 ? displayNameFromUri(defaultDirUri) : '',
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
        onCancel: (): void => this.cancelBt()
      }),
      customStyle: true,
      alignment: DialogAlignment.Center,
      autoCancel: false,
      onWillDismiss: (action: DismissDialogAction): void => { this.cancelBt(); action.dismiss(); }
    });
    this.filesDialog.open();
  }

  private async startSelected(id: number, file: TorrentFileInfo): Promise<BtStreamPlayback> {
    this.checkAttempt(id);
    let metadata: TorrentMetadata | undefined = this.session === undefined ? undefined : this.metadata;
    if (this.session === undefined) this.nextLocation = 0;
    const prebufferMb: number = this.settings.btPrebufferMb ?? 2;
    for (;;) {
      if (metadata === undefined) metadata = await this.prepare(id, 'play');
      const session: BtStreamSession | undefined = this.session;
      if (session === undefined) throw new Error('BT_TASK_MISSING');
      try {
        const index: number = matchBtSelectedFiles([file], metadata.files)[0].index;
        return await session.start(index, this.settings.rememberPlaybackPosition, prebufferMb);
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
    const prebufferMb: number = this.settings.btPrebufferMb ?? 2;
    this.bufferDialog = new CustomDialogController({
      builder: BtBufferDialog({
        title,
        prebufferTargetBytes: prebufferMb * 1024 * 1024,
        start: (): Promise<BtStreamPlayback> => this.startSelected(id, file),
        status: () => this.session?.status(),
        onCancel: (): void => this.cancelBt(),
        onPlay: (playback: BtStreamPlayback): void => {
          if (!this.alive || this.attemptId !== id) {
            void playback.stop();
            return;
          }
          this.session = undefined;
          this.registerPlaybackSubtitleHint(playback);
          if (this.payload?.onPlayBt !== undefined) {
            this.payload.onPlayBt(playback);
          } else {
            notifyPlaybackHistoryChanged();
            void pushBtPlayback(this.getUIContext(), playback, this.settings.defaultEngine);
          }
        }
      }),
      customStyle: true,
      alignment: DialogAlignment.Center,
      autoCancel: false,
      onWillDismiss: (action: DismissDialogAction): void => { this.cancelBt(); action.dismiss(); }
    });
    this.bufferDialog.open();
  }

  private async selectDownloadTarget(id: number, useDefault: boolean): Promise<void> {
    const defaultUri: string = this.settings.btDefaultDownloadDirUri ?? '';
    if (!this.alive || this.attemptId !== id) return;
    if (useDefault && defaultUri !== '') {
      await this.download(defaultUri);
      return;
    }
    this.targetDialog = new CustomDialogController({
      builder: LocalTargetSheet({
        title: '选择保存位置',
        folders: this.settings.localFolders ?? [],
        onClose: (): void => this.cancelBt(),
        onSelect: (uri?: string): void => { void this.download(uri); }
      }),
      customStyle: true,
      alignment: DialogAlignment.Center,
      onWillDismiss: (action: DismissDialogAction): void => { this.cancelBt(); action.dismiss(); }
    });
    this.targetDialog.open();
  }

  private async download(selectedUri?: string): Promise<void> {
    const source: BtSourceInput | undefined = this.source;
    const fileIndices: Array<number> = this.indices;
    if (source === undefined || fileIndices.length === 0) return;
    const context: common.UIAbilityContext = this.context();
    const attempt: number = this.attemptId;
    const folders: Array<SavedLocalFolder> = this.settings.localFolders ?? [];
    let folder: PickedLocalFolder | undefined;
    try {
      if (selectedUri === undefined) {
        folder = await this.localFolders.pickWritableFolder(context);
      } else {
        await this.localFolders.writablePath(selectedUri);
        folder = {
          uri: selectedUri,
          title: folders.find((entry: SavedLocalFolder): boolean => entry.uri === selectedUri)?.title ?? displayNameFromUri(selectedUri)
        };
      }
    } catch (error) {
      if (this.alive && this.attemptId === attempt) {
        const message: string = (error as Error).message === 'FOLDER_PERMISSION_FAILED'
          ? '目录不可写，请重新选择并授权'
          : '无法访问所选目录，请重新选择';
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
    const selected: Set<number> = new Set<number>(fileIndices);
    const selectedFiles: Array<TorrentFileInfo> = this.metadata?.files.filter(
      (file: TorrentFileInfo): boolean => selected.has(file.index)
    ) ?? [];
    const infoHash: string | undefined = this.metadata?.infoHash;
    const keepRootFolder: boolean = this.keepRootFolder;
    const alternatives: Array<BtResourceLocation> = this.locations.slice(this.nextLocation);
    const title: string = this.downloadTitle || this.metadata?.name.trim() ||
      (selectedFiles[0] !== undefined ? sanitizeTorrentFileName(selectedFiles[0].path) : '') || 'BT 下载任务';
    this.cancelBt();
    try {
      await BtDownloadManager.get(context).enqueue({
        magnet: source.magnet,
        torrentBytes: source.torrentBytes,
        title,
        fileIndices,
        alternativeLocations: alternatives,
        selectedFiles,
        infoHash,
        targetDirUri: folder.uri,
        targetFolderName: folder.title,
        trackerUrl: this.settings.btTrackerListUrl ?? DEFAULT_TRACKER_LIST_URL,
        keepRootFolder
      });
      if (this.alive) this.getUIContext().getPromptAction().showToast({ message: '已加入下载队列' });
    } catch (error) {
      if (this.alive) this.getUIContext().getPromptAction().showToast({ message: formatBtErrorMessage(error as Error) });
    }
  }

  private async handlePlayOwnedFile(file: OwnedEpisodeFile): Promise<void> {
    if (this.openingFileId.length > 0) return;
    this.openingFileId = file.id;
    try {
      await playOwnedEpisodeFile(this.getUIContext(), file, this.context());
    } finally {
      if (this.alive) this.openingFileId = '';
    }
  }

  private posterImageSource(): string | undefined {
    if (this.posterFile.length > 0) return fileUri.getUriFromPath(this.posterFile);
    return undefined;
  }

  private seasonBarItems(): Array<SegmentBarItem> {
    return this.availableSeasons.map((season: number): SegmentBarItem => ({
      key: `${season}`,
      label: `第 ${season} 季`
    }));
  }

  private movieFilteredSortedItems(): Array<BtMergedResourceItem> {
    const rawItems: Array<BtMergedResourceItem> = UIUtils.getTarget(this.mergedBtItems);
    const key: string = `${this.btTagFilter}|${this.onlySeeded ? '1' : '0'}|${this.btSortMode}`;
    if (this.cachedMovieRef === rawItems && this.cachedMovieKey === key) {
      return this.cachedMovieList;
    }
    const filtered: Array<BtMergedResourceItem> = rawItems.filter(
      (item: BtMergedResourceItem): boolean =>
        matchesBtTagFilter(item, this.btTagFilter) &&
        (!this.onlySeeded || (item.seeders !== undefined && item.seeders > 0))
    );
    const sorted: Array<BtMergedResourceItem> = sortBtMergedItems(filtered, this.btSortMode);
    this.cachedMovieRef = rawItems;
    this.cachedMovieKey = key;
    this.cachedMovieList = sorted;
    return sorted;
  }

  private movieTagCount(key: string): number {
    if (key === 'all') return 0;
    const rawItems: Array<BtMergedResourceItem> = UIUtils.getTarget(this.mergedBtItems);
    if (this.cachedTagCountRef !== rawItems || this.cachedTagCountSeeded !== this.onlySeeded) {
      this.cachedTagCountRef = rawItems;
      this.cachedTagCountSeeded = this.onlySeeded;
      this.cachedTagCounts = new Map<string, number>();
    }
    const hit: number | undefined = this.cachedTagCounts.get(key);
    if (hit !== undefined) return hit;
    const count: number = countMatchingTagItems(rawItems, key, this.onlySeeded);
    this.cachedTagCounts.set(key, count);
    return count;
  }

  private movieTagChipLabel(opt: BtOptionItem): string {
    if (opt.key === 'all') return opt.label;
    const count: number = this.movieTagCount(opt.key);
    return count > 0 ? `${opt.label} ${count}` : opt.label;
  }

  private hasMovieActiveFilter(): boolean {
    return this.mergedBtItems.length > 0 && (this.btTagFilter !== 'all' || this.onlySeeded);
  }

  private syncMovieBtDataSource(): void {
    if (this.work.category !== 'movie') return;
    const filtered: Array<BtMergedResourceItem> = this.movieFilteredSortedItems();
    this.movieFilteredBtCount = filtered.length;
    this.movieBtDataSource.setItems(filtered);
  }

  private clearMovieFilters(): void {
    this.btTagFilter = 'all';
    this.onlySeeded = false;
    this.syncMovieBtDataSource();
  }

  @Builder private movieSortMenu() {
    Menu() {
      ForEach(BT_SORT_OPTIONS, (opt: BtSortOptionItem) => {
        MenuItem({ content: opt.menuLabel })
          .selected(this.btSortMode === opt.key)
          .selectIcon(true)
          .onClick((): void => {
            this.btSortMode = opt.key;
            this.syncMovieBtDataSource();
          })
      }, (opt: BtSortOptionItem): string => opt.key)
    }
  }

  @Builder
  private detailBackdrop() {
    Stack({ alignContent: Alignment.TopStart }) {
      if (this.posterFile.length > 0) {
        ForEach([this.posterFile], (file: string) => {
          Image(fileUri.getUriFromPath(file))
            .sourceSize({ width: 320, height: 180 })
            .draggable(false)
            .interpolation(ImageInterpolation.High)
            .width('100%')
            .height('100%')
            .objectFit(ImageFit.Cover)
            .scale({ x: 1.12, y: 1.12 })
            .blur(48)
            .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
        }, (file: string): string => file)

        if (!this.isNarrow()) {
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
          colors: this.posterFile.length === 0 ? [['#1E2738', 0], [DETAIL_BG, 0.55], [DETAIL_BG, 1]]
            : [['#8C0B0F17', 0], [!this.isNarrow() ? '#260B0F17' : '#8C0B0F17', 0.24],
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

  @Builder
  private darkEmptyState(symbol: Resource, title: string, actionLabel: string, onAction: () => void) {
    Column({ space: Tokens.space4 }) {
      SymbolGlyph(symbol).fontSize(48).fontColor([HERO_TEXT_SECONDARY])
      Text(title)
        .fontSize(Tokens.fontTitle)
        .fontColor(HERO_TEXT)
        .textAlign(TextAlign.Center)
      if (actionLabel !== '') {
        ImmersivePressSurface({
          bgColor: DETAIL_ACCENT_SOFT,
          radius: Tokens.touchMin / 2,
          a11yLabel: actionLabel,
          onTap: onAction
        }) {
          Text(actionLabel)
            .fontSize(Tokens.fontBody)
            .fontWeight(FontWeight.Medium)
            .fontColor(Tokens.accentOnDark)
            .padding({ left: Tokens.space5, right: Tokens.space5 })
        }
      }
    }
    .width('100%')
    .padding({ left: Tokens.space6, right: Tokens.space6 })
    .alignItems(HorizontalAlign.Center)
    .justifyContent(FlexAlign.Center)
  }

  @Builder
  private heroMetaChip(label: string) {
    Text(label)
      .fontSize(Tokens.fontCaption)
      .fontWeight(FontWeight.Medium)
      .fontColor(HERO_TEXT)
      .maxLines(1)
      .padding({ left: Tokens.space3, right: Tokens.space3, top: 4, bottom: 4 })
      .backgroundColor(HERO_CHIP_BG)
      .borderRadius(Tokens.radiusL)
      .margin({ right: Tokens.space2, bottom: Tokens.space2 })
  }

  @Builder
  private heroMetaRow() {
    Flex({ wrap: FlexWrap.Wrap }) {
      if (this.heroYearText().length > 0) {
        this.heroMetaChip(this.heroYearText())
      }
      if (this.heroGenreText().length > 0) {
        this.heroMetaChip(this.heroGenreText())
      }
      ForEach(this.ratingEntries(), (entry: RatingEntry) => {
        Row({ space: Tokens.space1 }) {
          SymbolGlyph($r('sys.symbol.star_fill'))
            .fontSize(14)
            .fontColor([entry.color])
          Text(`${entry.label} ${entry.display}`)
            .fontSize(Tokens.fontCaption)
            .fontWeight(FontWeight.Medium)
            .fontColor(HERO_TEXT)
        }
        .padding({ left: Tokens.space3, right: Tokens.space3, top: 4, bottom: 4 })
        .backgroundColor(HERO_CHIP_BG)
        .borderRadius(Tokens.radiusL)
        .margin({ right: Tokens.space2, bottom: Tokens.space2 })
      }, (entry: RatingEntry): string => `${entry.source}:${entry.display}`)
    }
    .width('100%')
  }

  @Builder
  private heroPoster() {
    Stack({ alignContent: Alignment.Center }) {
      if (this.posterImageSource() !== undefined) {
        Image(this.posterImageSource() as string)
          .sourceSize({ width: 500, height: 750 })
          .draggable(false)
          .interpolation(ImageInterpolation.High)
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Cover)
          .borderRadius(Tokens.radiusM)
          .clip(true)
      } else {
        SymbolGlyph($r('sys.symbol.video_fill')).fontSize(32).fontColor([HERO_TEXT_SECONDARY])
      }
    }
    .width(this.isNarrow() ? 108 : 160)
    .aspectRatio(2 / 3)
    .backgroundColor('#1A2232')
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

  @Builder
  private heroOverview() {
    if (this.overviewText.length > 0) {
      Column({ space: 0 }) {
        Text(this.overviewText)
          .fontSize(Tokens.fontBody)
          .fontColor(HERO_TEXT_SECONDARY)
          .lineHeight(OVERVIEW_LINE_HEIGHT_VP)
          .maxLines(this.overviewExpanded ? 999 : this.overviewCollapsedLines(this.overviewText))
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
        if (this.overviewExpanded || this.overviewOverflows(this.overviewText)) {
          Button(this.overviewExpanded ? '收起' : '展开')
            .attributeModifier(this.touchFeedback)
            .height(OVERVIEW_TOGGLE_HEIGHT_VP)
            .padding({ left: 0, right: Tokens.space3, top: 2, bottom: 2 })
            .margin({ top: OVERVIEW_TOGGLE_MARGIN_TOP_VP })
            .fontSize(Tokens.fontCaption)
            .fontColor(Tokens.accentOnDark)
            .backgroundColor(Color.Transparent)
            .onClick((): void => {
              this.getUIContext().animateTo({ curve: Motion.springList }, (): void => {
                this.overviewExpanded = !this.overviewExpanded;
              });
            })
        }
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
  }

  @Builder private heroSection() {
    Column({ space: Tokens.space3 }) {
      Row({ space: Tokens.space2 }) {
        TouchLightButton({
          fixedWidth: Tokens.touchMin,
          fixedHeight: Tokens.touchMin,
          darkGlass: true,
          a11yLabel: '返回',
          onTap: (): void => { this.getUIContext().getRouter().back(); }
        }) {
          SymbolGlyph($r('sys.symbol.chevron_left')).fontSize(22).fontWeight(FontWeight.Bold).fontColor([HERO_TEXT])
        }
        Blank()
        Button({ type: ButtonType.Capsule, stateEffect: true }) {
          Row({ space: Tokens.space1 }) {
            SymbolGlyph($r('sys.symbol.star_fill'))
              .fontSize(14)
              .fontColor([this.watchStatus === 'want' ? Tokens.accentOnDark : HERO_TEXT])
            Text('想看')
              .fontSize(Tokens.fontCaption)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.watchStatus === 'want' ? Tokens.accentOnDark : HERO_TEXT)
              .maxLines(1)
          }
          .padding({ left: Tokens.space3, right: Tokens.space3 })
        }
        .height(ACTION_PILL_HEIGHT)
        .backgroundColor(this.watchStatus === 'want' ? DETAIL_ACCENT_SOFT : HERO_CHIP_BG)
        .accessibilitySelected(this.watchStatus === 'want')
        .accessibilityText(this.watchStatus === 'want' ? '取消想看' : '标记想看')
        .onClick((): void => { void this.handleToggleWatchMark('want'); })

        Button({ type: ButtonType.Capsule, stateEffect: true }) {
          Row({ space: Tokens.space1 }) {
            SymbolGlyph($r('sys.symbol.checkmark_circle_fill'))
              .fontSize(14)
              .fontColor([this.watchStatus === 'watched' ? Tokens.accentOnDark : HERO_TEXT])
            Text('看过')
              .fontSize(Tokens.fontCaption)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.watchStatus === 'watched' ? Tokens.accentOnDark : HERO_TEXT)
              .maxLines(1)
          }
          .padding({ left: Tokens.space3, right: Tokens.space3 })
        }
        .height(ACTION_PILL_HEIGHT)
        .backgroundColor(this.watchStatus === 'watched' ? DETAIL_ACCENT_SOFT : HERO_CHIP_BG)
        .accessibilitySelected(this.watchStatus === 'watched')
        .accessibilityText(this.watchStatus === 'watched' ? '取消看过' : '标记看过')
        .onClick((): void => { void this.handleToggleWatchMark('watched'); })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      if (this.isNarrow()) {
        Column({ space: Tokens.space3 }) {
          Row({ space: Tokens.space4 }) {
            this.heroPoster()
            Column({ space: Tokens.space2 }) {
              Text(this.work.title)
                .fontSize(24)
                .fontWeight(FontWeight.Bold)
                .fontColor(HERO_TEXT)
                .maxLines(3)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              if (this.work.originalTitle !== undefined && this.work.originalTitle !== this.work.title) {
                Text(this.work.originalTitle)
                  .fontSize(Tokens.fontBody)
                  .fontColor(HERO_TEXT_SECONDARY)
                  .maxLines(2)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }
              this.heroMetaRow()
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)
          }
          .width('100%')
          .alignItems(VerticalAlign.Bottom)

          this.heroOverview()
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      } else {
        Row({ space: Tokens.space5 }) {
          this.heroPoster()
          Column({ space: Tokens.space2 }) {
            Column({ space: Tokens.space2 }) {
              Text(this.work.title)
                .fontSize(30)
                .fontWeight(FontWeight.Bold)
                .fontColor(HERO_TEXT)
                .maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width('100%')
              if (this.work.originalTitle !== undefined && this.work.originalTitle !== this.work.title) {
                Text(this.work.originalTitle)
                  .fontSize(Tokens.fontBody)
                  .fontColor(HERO_TEXT_SECONDARY)
                  .maxLines(2)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .width('100%')
              }
              this.heroMetaRow()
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
            this.heroOverview()
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)
        }
        .width('100%')
        .alignItems(VerticalAlign.Top)
      }
    }
    .width('100%')
    .padding({
      left: Tokens.space4,
      right: Tokens.space4,
      top: this.topInsetVp + Tokens.space2,
      bottom: Tokens.space5
    })
  }

  @Builder private movieOwnedBar() {
    if (this.ownedEpisodeFiles.length > 0) {
      Column({ space: Tokens.space2 }) {
        ForEach(this.ownedEpisodeFiles, (file: OwnedEpisodeFile) => {
          Row({ space: Tokens.space2 }) {
            SymbolGlyph(file.sourceKind === 'local' ? $r('sys.symbol.folder_fill') : $r('sys.symbol.video_fill'))
              .fontSize(18)
              .fontColor([Tokens.accentOnDark])
              .flexShrink(0)
            Text(ownedSourceKindLabel(file.sourceKind))
              .fontSize(11)
              .fontWeight(FontWeight.Medium)
              .fontColor(Tokens.accentOnDark)
              .backgroundColor(DETAIL_ACCENT_SOFT)
              .padding({ left: 6, right: 6, top: 2, bottom: 2 })
              .borderRadius(6)
              .flexShrink(0)
            Text(file.title)
              .fontSize(Tokens.fontBody)
              .fontWeight(FontWeight.Medium)
              .fontColor(HERO_TEXT)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
            ImmersivePressSurface({
              bgColor: Tokens.accentFill,
              radius: ACTION_PILL_HEIGHT / 2,
              fixedHeight: ACTION_PILL_HEIGHT,
              minWidth: 58,
              minHeight: ACTION_PILL_HEIGHT,
              a11yLabel: '播放正片',
              onTap: (): void => { void this.handlePlayOwnedFile(file); }
            }) {
              Row({ space: 3 }) {
                SymbolGlyph($r('sys.symbol.play_fill')).fontSize(12).fontColor([Color.White])
                Text(this.openingFileId === file.id ? '打开中' : '播放')
                  .fontSize(Tokens.fontCaption).fontWeight(FontWeight.Medium).fontColor(Color.White)
              }.padding({ left: 12, right: 12 })
            }
          }
          .width('100%')
          .padding({ left: Tokens.space3, right: Tokens.space2, top: 8, bottom: 8 })
          .backgroundColor(DETAIL_CARD_BG)
          .borderRadius(Tokens.radiusM)
          .alignItems(VerticalAlign.Center)
        }, (file: OwnedEpisodeFile): string => file.id)
      }.width('100%')
    }
  }

  @Builder private episodeCard(card: AggregateEpisodeCardModel<BtMergedResourceItem>) {
    Column({ space: Tokens.space1 }) {
      Text(card.label)
        .fontSize(Tokens.fontBody)
        .fontWeight(FontWeight.Bold)
        .fontColor(HERO_TEXT)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')

      if (card.title.length > 0) {
        Text(card.title)
          .fontSize(Tokens.fontCaption)
          .fontColor(HERO_TEXT_SECONDARY)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
      }

      Blank()

      Row({ space: 4 }) {
        if (card.ownedFiles.length > 0) {
          Text('已有')
            .fontSize(11)
            .fontWeight(FontWeight.Medium)
            .fontColor(Tokens.accentOnDark)
            .backgroundColor(DETAIL_ACCENT_SOFT)
            .padding({ left: 6, right: 6, top: 2, bottom: 2 })
            .borderRadius(6)
            .maxLines(1)
            .flexShrink(0)
        }
        if (card.btItems.length > 0) {
          Text(`${card.btItems.length} 个源`)
            .fontSize(11)
            .fontColor(HERO_TEXT_SECONDARY)
            .backgroundColor(HERO_CHIP_BG)
            .padding({ left: 6, right: 6, top: 2, bottom: 2 })
            .borderRadius(6)
            .maxLines(1)
            .flexShrink(0)
        }
        if (card.ownedFiles.length === 0 && card.btItems.length === 0) {
          Text('暂无')
            .fontSize(11)
            .fontColor(HERO_TEXT_SECONDARY)
            .maxLines(1)
        }
      }.width('100%').alignItems(VerticalAlign.Center)
    }
    .width(148)
    .height(88)
    .padding(Tokens.space3)
    .backgroundColor(DETAIL_CARD_BG)
    .borderRadius(Tokens.radiusM)
    .alignItems(HorizontalAlign.Start)
    .focusable(true)
    .hoverEffect(HoverEffect.Highlight)
    .onClick((): void => this.openEpisodeSheet(card))
  }

  @Builder private episodesSection() {
    Column({ space: Tokens.space3 }) {
      Row({ space: Tokens.space2 }) {
        Text('剧集')
          .fontSize(Tokens.fontTitle)
          .fontWeight(FontWeight.Bold)
          .fontColor(HERO_TEXT)
        if (this.metaLoading || this.btLoading) {
          LoadingProgress().width(16).height(16).color(Tokens.accentOnDark)
        }
        Blank()
        Button('换关键词', { type: ButtonType.Capsule })
          .height(32)
          .padding({ left: 12, right: 12, top: 0, bottom: 0 })
          .fontSize(Tokens.fontCaption)
          .fontColor(HERO_TEXT)
          .backgroundColor(HERO_CHIP_BG)
          .onClick((): void => this.openKeywordDialog())
      }
      .width('100%')
      .padding({ left: Tokens.space4, right: Tokens.space4 })
      .alignItems(VerticalAlign.Center)

      if (this.work.category === 'tv' && this.availableSeasons.length > 1) {
        Scroll() {
          InteractiveSegmentBar({
            items: this.seasonBarItems(),
            selectedKey: `${this.selectedSeason}`,
            fitWidth: true,
            darkGlass: true,
            translucent: true,
            itemHeight: 32,
            itemPaddingH: 12,
            fontSize: Tokens.fontCaption,
            onSelect: (key: string): void => {
              const season: number = Number(key);
              if (Number.isInteger(season) && season > 0) {
                void this.switchSeason(season);
              }
            }
          })
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .width('100%')
        .padding({ left: Tokens.space4, right: Tokens.space4 })
      }

      if (this.failures.length > 0 && !this.btLoading) {
        Row() {
          Row({ space: Tokens.space2 }) {
            SymbolGlyph($r('sys.symbol.exclamationmark_triangle_fill')).fontSize(13).fontColor(['#FF9298'])
            Text(`${this.failures.join('、')}暂时无法连接`)
              .fontSize(Tokens.fontCaption)
              .fontColor(HERO_TEXT_SECONDARY)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
            Button('重试', { type: ButtonType.Capsule })
              .height(30)
              .fontSize(Tokens.fontCaption)
              .fontColor(Tokens.accentOnDark)
              .backgroundColor(Color.Transparent)
              .onClick((): void => { void this.queryBt(); })
          }
          .width('100%')
          .padding({ left: Tokens.space3, right: Tokens.space2, top: 4, bottom: 4 })
          .backgroundColor(DETAIL_CARD_BG)
          .borderRadius(Tokens.radiusS)
        }
        .width('100%')
        .padding({ left: Tokens.space4, right: Tokens.space4 })
      }

      if (this.episodeCards.length > 0) {
        List({ space: Tokens.space2 }) {
          ForEach(this.episodeCards, (card: AggregateEpisodeCardModel<BtMergedResourceItem>) => {
            ListItem() {
              AggregateEpisodeCardView({
                label: card.label,
                title: card.title,
                ownedCount: card.ownedFiles.length,
                btCount: card.btItems.length,
                onTap: (): void => this.openEpisodeSheet(card)
              })
            }
          }, (card: AggregateEpisodeCardModel<BtMergedResourceItem>): string => card.key)
        }
        .listDirection(Axis.Horizontal)
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
        .width('100%')
        .height(96)
        .contentStartOffset(Tokens.space4)
        .contentEndOffset(Tokens.space4)
      } else if (this.metaLoading || this.btLoading) {
        Row({ space: Tokens.space2 }) {
          LoadingProgress().width(20).height(20).color(Tokens.accentOnDark)
          Text(this.btLoading ? this.btProgress : '正在加载剧集…')
            .fontSize(Tokens.fontCaption)
            .fontColor(HERO_TEXT_SECONDARY)
        }
        .width('100%')
        .padding({ left: Tokens.space4, right: Tokens.space4, top: Tokens.space3, bottom: Tokens.space3 })
      } else {
        Column() {
          this.darkEmptyState(
            $r('sys.symbol.compass_circle_fill'),
            this.sources.length === 0 ? '该分类暂无启用数据源' : '暂无剧集或 BT 资源',
            this.sources.length > 0 ? '重试' : '',
            (): void => { void this.queryBt(); }
          )
        }
        .width('100%')
        .padding({ left: Tokens.space4, right: Tokens.space4 })
        .constraintSize({ minHeight: 160 })
        .justifyContent(FlexAlign.Center)
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding({
      top: Tokens.space4,
      bottom: this.bottomInsetVp + Tokens.space6
    })
  }

  @Builder private movieQualityChips(chips: Array<string>) {
    if (chips.length > 0) {
      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(chips, (chip: string, index: number) => {
          Text(chip)
            .fontSize(10)
            .fontWeight(FontWeight.Medium)
            .fontColor(isHighlightQualityChip(chip) ? Tokens.accentOnDark : HERO_TEXT)
            .backgroundColor(isHighlightQualityChip(chip) ? DETAIL_ACCENT_SOFT : HERO_CHIP_BG)
            .padding({ left: 6, right: 6, top: 2, bottom: 2 })
            .margin({ right: Tokens.space1, bottom: 2 })
            .borderRadius(6)
            .maxLines(1)
        }, (chip: string, index: number): string => `${chip}:${index}`)
      }.width('100%')
    }
  }

  @Builder private movieBtCard(item: BtMergedResourceItem) {
    Column({ space: Tokens.space2 }) {
      Text(item.title)
        .fontSize(Tokens.fontBody)
        .fontColor(HERO_TEXT)
        .fontWeight(FontWeight.Medium)
        .lineHeight(20)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
      this.movieQualityChips(formatBtQualityTagChips(item.qualityTags))
      Row({ space: Tokens.space2 }) {
        Column({ space: 2 }) {
          if (formatBtCompactMeta(item).length > 0) {
            Text(formatBtCompactMeta(item))
              .fontSize(Tokens.fontCaption)
              .fontColor(HERO_TEXT_SECONDARY)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          Flex({ wrap: FlexWrap.Wrap }) {
            ForEach(uniqueOfferBadges(item.offers), (offer: BtResourceOffer) => {
              Text(offer.sourceName)
                .fontSize(11)
                .fontWeight(FontWeight.Medium)
                .fontColor(offer.sourceId === 'dmhy' ? DMHY_BADGE_DARK_TEXT : Tokens.accentOnDark)
                .backgroundColor(offer.sourceId === 'dmhy' ? DMHY_BADGE_BG : DETAIL_ACCENT_SOFT)
                .padding({ left: 6, right: 6, top: 1, bottom: 1 })
                .margin({ right: Tokens.space1, top: 2 })
                .borderRadius(6)
                .maxLines(1)
            }, (offer: BtResourceOffer): string => `${offer.sourceId}|${offer.sourceName}`)
          }
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        Row({ space: Tokens.space1 }) {
          ImmersivePressSurface({
            bgColor: Tokens.accentFill,
            radius: ACTION_PILL_HEIGHT / 2,
            fixedHeight: ACTION_PILL_HEIGHT,
            minWidth: 58,
            minHeight: ACTION_PILL_HEIGHT,
            a11yLabel: '播放',
            onTap: (): void => this.pickBt(item, 'play')
          }) {
            Row({ space: 3 }) {
              SymbolGlyph($r('sys.symbol.play_fill')).fontSize(12).fontColor([Color.White])
              Text('播放').fontColor(Color.White).fontSize(Tokens.fontCaption).fontWeight(FontWeight.Medium)
            }.padding({ left: 12, right: 12 })
          }
          ImmersivePressSurface({
            bgColor: DETAIL_ACCENT_SOFT,
            radius: ACTION_PILL_HEIGHT / 2,
            fixedHeight: ACTION_PILL_HEIGHT,
            minWidth: 58,
            minHeight: ACTION_PILL_HEIGHT,
            a11yLabel: '下载',
            onTap: (): void => this.pickBt(item, 'download')
          }) {
            Row({ space: 3 }) {
              SymbolGlyph($r('sys.symbol.arrow_down_to_line')).fontSize(12).fontWeight(FontWeight.Bold).fontColor([Tokens.accentOnDark])
              Text('下载').fontColor(Tokens.accentOnDark).fontSize(Tokens.fontCaption).fontWeight(FontWeight.Medium)
            }.padding({ left: 12, right: 12 })
          }
        }
      }.width('100%').alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .padding(Tokens.space3)
    .backgroundColor(DETAIL_CARD_BG)
    .borderRadius(Tokens.radiusL)
    .alignItems(HorizontalAlign.Start)
    .opacity(item.seeders === 0 ? 0.68 : 1)
  }

  @Builder private movieBtSection() {
    Column({ space: Tokens.space3 }) {
      this.movieOwnedBar()

      Row({ space: Tokens.space2 }) {
        Text(this.mergedBtItems.length > 0 ? `BT 资源 · ${this.movieFilteredBtCount}` : 'BT 资源')
          .fontSize(Tokens.fontTitle)
          .fontWeight(FontWeight.Bold)
          .fontColor(HERO_TEXT)
        if (this.btLoading) {
          LoadingProgress().width(16).height(16).color(Tokens.accentOnDark)
        }
        Blank()
        Button({ type: ButtonType.Capsule, stateEffect: false }) {
          Row({ space: 3 }) {
            Text(sortShortLabel(this.btSortMode))
              .fontSize(Tokens.fontCaption)
              .fontWeight(FontWeight.Medium)
              .fontColor(HERO_TEXT)
            SymbolGlyph($r('sys.symbol.chevron_down'))
              .fontSize(12)
              .fontColor([HERO_TEXT_SECONDARY])
          }
          .padding({ left: 10, right: 8 })
        }
        .height(30)
        .backgroundColor(HERO_CHIP_BG)
        .accessibilityText('排序')
        .bindMenu(this.movieSortMenu(), { systemMaterial: immersiveMenuMaterial() })
        Button('换关键词', { type: ButtonType.Capsule })
          .height(30)
          .padding({ left: 12, right: 12, top: 0, bottom: 0 })
          .fontSize(Tokens.fontCaption)
          .fontColor(HERO_TEXT)
          .backgroundColor(HERO_CHIP_BG)
          .onClick((): void => this.openKeywordDialog())
      }.width('100%').alignItems(VerticalAlign.Center)

      Scroll() {
        Row({ space: Tokens.space1 }) {
          ForEach(BT_TAG_FILTER_OPTIONS, (opt: BtOptionItem) => {
            Button(this.movieTagChipLabel(opt), { type: ButtonType.Capsule, stateEffect: false })
              .height(30)
              .padding({ left: 11, right: 11 })
              .fontSize(Tokens.fontCaption)
              .fontWeight(this.btTagFilter === opt.key ? FontWeight.Medium : FontWeight.Normal)
              .fontColor(this.btTagFilter === opt.key ? Color.White : HERO_TEXT_SECONDARY)
              .backgroundColor(this.btTagFilter === opt.key ? Tokens.accentFill : DETAIL_CARD_BG)
              .onClick((): void => {
                this.btTagFilter = parseTagFilter(opt.key);
                this.syncMovieBtDataSource();
              })
          }, (opt: BtOptionItem): string => `mf:${opt.key}:${this.btTagFilter === opt.key ? '1' : '0'}:${this.onlySeeded ? '1' : '0'}:${this.movieTagCount(opt.key)}`)
          if (hasSeededAndDeadMix(this.mergedBtItems)) {
            Button('仅看有种', { type: ButtonType.Capsule, stateEffect: false })
              .height(30)
              .padding({ left: 11, right: 11 })
              .fontSize(Tokens.fontCaption)
              .fontWeight(this.onlySeeded ? FontWeight.Medium : FontWeight.Normal)
              .fontColor(this.onlySeeded ? Tokens.accentOnDark : HERO_TEXT_SECONDARY)
              .backgroundColor(this.onlySeeded ? DETAIL_ACCENT_SOFT : DETAIL_CARD_BG)
              .onClick((): void => {
                this.onlySeeded = !this.onlySeeded;
                this.syncMovieBtDataSource();
              })
          }
        }
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .align(Alignment.Start)
      .width('100%')

      if (this.failures.length > 0 && !this.btLoading) {
        Row({ space: Tokens.space2 }) {
          SymbolGlyph($r('sys.symbol.exclamationmark_triangle_fill')).fontSize(13).fontColor(['#FF9298'])
          Text(`${this.failures.join('、')}暂时无法连接`)
            .fontSize(Tokens.fontCaption).fontColor(HERO_TEXT_SECONDARY).maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
          Button('重试', { type: ButtonType.Capsule })
            .height(30).fontSize(Tokens.fontCaption).fontColor(Tokens.accentOnDark).backgroundColor(Color.Transparent)
            .onClick((): void => { void this.queryBt(); })
        }
        .width('100%')
        .padding({ left: Tokens.space3, right: Tokens.space2, top: 4, bottom: 4 })
        .backgroundColor(DETAIL_CARD_BG)
        .borderRadius(Tokens.radiusS)
      }

      if (this.movieFilteredBtCount > 0) {
        List({ space: Tokens.space2 }) {
          LazyForEach(this.movieBtDataSource, (row: BtMergedCardRow) => {
            ListItem() {
              MovieBtItemCard({
                row: row,
                onPlay: (item: BtMergedResourceItem): void => this.pickBt(item, 'play'),
                onDownload: (item: BtMergedResourceItem): void => this.pickBt(item, 'download')
              })
            }
          }, (row: BtMergedCardRow): string => row.key)
        }
        .width('100%')
        .constraintSize({ maxHeight: 620 })
        .cachedCount(4)
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.None)
        .nestedScroll({ scrollForward: NestedScrollMode.PARENT_FIRST, scrollBackward: NestedScrollMode.SELF_FIRST })
      } else if (this.btLoading) {
        Row({ space: Tokens.space2 }) {
          LoadingProgress().width(20).height(20).color(Tokens.accentOnDark)
          Text(this.btProgress).fontSize(Tokens.fontCaption).fontColor(HERO_TEXT_SECONDARY)
        }.width('100%').padding({ top: Tokens.space2, bottom: Tokens.space2 })
      } else {
        Column() {
          this.darkEmptyState(
            $r('sys.symbol.compass_circle_fill'),
            this.sources.length === 0
              ? '该分类暂无启用数据源'
              : (this.mergedBtItems.length > 0 ? '当前筛选下无匹配资源' : '没有匹配资源'),
            this.hasMovieActiveFilter() ? '清空筛选' : (this.sources.length > 0 ? '重试' : ''),
            (): void => {
              if (this.hasMovieActiveFilter()) {
                this.clearMovieFilters();
              } else {
                void this.queryBt();
              }
            }
          )
        }.width('100%').constraintSize({ minHeight: 160 }).justifyContent(FlexAlign.Center)
      }
    }
    .width('100%')
    .padding({
      left: Tokens.space4,
      right: Tokens.space4,
      top: Tokens.space4,
      bottom: this.bottomInsetVp + Tokens.space6
    })
  }

  private async checkOnlineVodSources(): Promise<void> {
    try {
      const cacheDir: string = this.context().cacheDir;
      const service: BtSubscriptionService = BtSubscriptionService.forCache(cacheDir);
      const stremioRules: Array<BtSourceRule> = await service.activeVodStremioRules(this.work.category);
      const hasWeb: boolean = await service.hasEnabledOnlineVodSources(this.work.category) ||
        (this.payload?.vodCategory === 'other' && await service.hasEnabledOnlineVodSources('other'));
      const hasAny: boolean = stremioRules.length > 0 || hasWeb;
      if (!this.alive) return;
      this.hasStremioSources = stremioRules.length > 0;
      this.hasWebSources = hasWeb;
      this.hasOnlineVodSources = hasAny;
      this.rebuildOnlineModels();
      if (this.detailMode === 'online' && this.work.category === 'movie' &&
        this.hasStremioSources && this.vodMovieStreams.length === 0 && !this.vodMovieLoading) {
        void this.loadMovieVodStreams();
      }
    } catch (_) {
      if (this.alive) {
        this.hasStremioSources = false;
        this.hasWebSources = false;
        this.hasOnlineVodSources = false;
      }
    }
  }

  private switchDetailMode(mode: 'online' | 'bt'): void {
    if (this.detailMode === mode) return;
    const prevMode: 'online' | 'bt' = this.detailMode;
    this.detailMode = mode;
    if (prevMode === 'online' && mode === 'bt') {
      this.cancelActiveSniff();
      this.movieAttemptSeq += 1;
      this.openingMovieSourceId = '';
      this.openingMovieProgressText = '';
    }
    if (mode === 'online') {
      if (this.work.category === 'movie' && this.hasStremioSources) {
        void this.loadMovieVodStreams();
      }
      void this.loadOnlineWebSources();
    }
  }

  private webRuleById(sourceId: string): BtSourceRule | undefined {
    for (let i: number = 0; i < this.webGroups.length; i++) {
      if (this.webGroups[i].rule.id === sourceId) return this.webGroups[i].rule;
    }
    return undefined;
  }

  private selectedWebCandidate(group: VodWebSourceMatchGroup): VodWorkCandidate | undefined {
    if (group.candidates.length === 0) return undefined;
    const rawIdx: number = this.webCandidateIndexBySource.get(group.rule.id) ?? 0;
    const idx: number = rawIdx >= 0 && rawIdx < group.candidates.length ? rawIdx : 0;
    return group.candidates[idx];
  }

  private syncWebRoutesList(): void {
    const merged: Array<VodPlayRoute> = [];
    for (let i: number = 0; i < this.webGroups.length; i++) {
      const srcRoutes: Array<VodPlayRoute> | undefined = this.webRoutesBySource.get(this.webGroups[i].rule.id);
      if (srcRoutes !== undefined) {
        for (let j: number = 0; j < srcRoutes.length; j++) {
          merged.push(srcRoutes[j]);
        }
      }
    }
    this.webRoutes = merged;
    this.rebuildOnlineModels();
  }

  private extractRuleOrigin(rule: BtSourceRule): string {
    const raw: string = (rule.webRule?.referer ?? rule.webRule?.baseUrl ?? rule.searchUrl).trim();
    const match: RegExpExecArray | null = /^(https?:\/\/[^/?#]+)/i.exec(raw);
    return match !== null ? match[1] : '';
  }

  private orderWebGroupsForTarget(groups: ReadonlyArray<VodWebSourceMatchGroup>): Array<VodWebSourceMatchGroup> {
    let orderedGroups: Array<VodWebSourceMatchGroup> = groups.slice();
    const targetSourceId: string = (this.payload?.initialWebSourceId ?? '').trim();
    const targetDetailUrl: string = (this.payload?.initialWebDetailUrl ?? '').trim();
    if (targetSourceId.length > 0) {
      const targetIdx: number = orderedGroups.findIndex(
        (g: VodWebSourceMatchGroup): boolean => g.rule.id === targetSourceId
      );
      if (targetIdx >= 0) {
        const targetGroup: VodWebSourceMatchGroup = orderedGroups[targetIdx];
        if (targetDetailUrl.length > 0) {
          const candIdx: number = targetGroup.candidates.findIndex(
            (c: VodWorkCandidate): boolean => c.detailUrl.trim() === targetDetailUrl
          );
          if (candIdx >= 0) {
            this.webCandidateIndexBySource.set(targetSourceId, candIdx);
          }
        }
        if (targetIdx > 0) {
          orderedGroups = [targetGroup].concat(
            orderedGroups.slice(0, targetIdx),
            orderedGroups.slice(targetIdx + 1)
          );
        }
      }
    }
    return orderedGroups;
  }

  private async loadOnlineWebSources(forceRefresh: boolean = false): Promise<void> {
    const keyword: string = (this.userSelectedKeyword && this.activeKeyword.trim().length > 0)
      ? this.activeKeyword.trim()
      : (this.work.title.trim().length > 0 ? this.work.title.trim() : this.activeKeyword.trim());
    if (keyword.length === 0) return;
    const vodCategory = this.payload?.vodCategory ?? this.work.category;
    const seasonHint: number | undefined = this.work.category === 'tv' && vodCategory !== 'other'
      ? this.selectedSeason : undefined;
    const queryKey: string = `${keyword}|${vodCategory}|${seasonHint ?? 0}|${this.allowedHttpRuleIds.size}`;
    if (!forceRefresh && this.webSearchLoadedKey === queryKey &&
      (this.webGroups.length > 0 || this.webPendingHttpRules.length > 0 || this.webSucceededCount > 0)) {
      return;
    }
    const seq: number = ++this.webQuerySeq;
    this.webSearchLoading = true;
    this.webSearchProgressText = '';
    this.webFailedSites = [];
    this.webSucceededCount = 0;
    this.webRoutesBySource.clear();
    const progressiveGroups: Array<VodWebSourceMatchGroup> = [];
    const seenSourceIds: Set<string> = new Set<string>();
    const progressiveRouteTasks: Map<string, Promise<void>> = new Map<string, Promise<void>>();
    try {
      const result: VodWebSearchResult = await VodSourceService.searchWebWorks(
        keyword,
        vodCategory,
        this.context().cacheDir,
        this.collectExpectedTitles(),
        seasonHint,
        this.allowedHttpRuleIds,
        forceRefresh,
        (group: VodWebSourceMatchGroup): void => {
          if (!this.alive || this.webQuerySeq !== seq) return;
          if (seenSourceIds.has(group.rule.id)) return;
          seenSourceIds.add(group.rule.id);
          progressiveGroups.push(group);
          this.webGroups = this.orderWebGroupsForTarget(progressiveGroups);
          this.webSucceededCount = progressiveGroups.length;
          const candidate: VodWorkCandidate | undefined = this.selectedWebCandidate(group);
          if (candidate !== undefined) {
            const allowHttp: boolean = this.allowedHttpRuleIds.has(group.rule.id);
            const routeForceRefresh: boolean = group.rule.factoryId === 'maccms' ? false : forceRefresh;
            const task: Promise<void> = VodSourceService.loadWebWorkRoutes(
              group.rule,
              candidate,
              allowHttp,
              routeForceRefresh
            )
              .then((routes: Array<VodPlayRoute>): void => {
                if (!this.alive || this.webQuerySeq !== seq) return;
                this.webRoutesBySource.set(group.rule.id, routes);
                this.syncWebRoutesList();
              })
              .catch((): void => {
                if (!this.alive || this.webQuerySeq !== seq) return;
                this.webRoutesBySource.set(group.rule.id, []);
                this.syncWebRoutesList();
              });
            progressiveRouteTasks.set(group.rule.id, task);
          }
        },
        (): boolean => !this.alive || this.webQuerySeq !== seq,
        (completed: number, total: number): void => {
          if (!this.alive || this.webQuerySeq !== seq) return;
          this.webSearchProgressText = total > 0 ? `${completed}/${total}` : '';
          this.pushOnlineSheetUpdate();
        }
      );
      if (!this.alive || this.webQuerySeq !== seq) return;
      const orderedGroups: Array<VodWebSourceMatchGroup> = this.orderWebGroupsForTarget(result.groups);
      this.webGroups = orderedGroups;
      this.webFailedSites = result.failedSites;
      this.webSucceededCount = result.succeededCount;
      this.webPendingHttpRules = result.pendingHttpRules;
      this.webSearchLoadedKey = queryKey;
      await this.loadRoutesForGroups(orderedGroups, seq, forceRefresh, progressiveRouteTasks);
    } catch (_) {
      if (this.alive && this.webQuerySeq === seq) {
        this.webFailedSites = ['在线源'];
      }
    } finally {
      if (this.alive && this.webQuerySeq === seq) {
        this.webSearchLoading = false;
        this.webSearchProgressText = '';
        this.pushOnlineSheetUpdate();
      }
    }
  }

  private async loadRoutesForGroups(
    groups: ReadonlyArray<VodWebSourceMatchGroup>,
    seq: number,
    forceRefresh: boolean = false,
    existingTasks?: ReadonlyMap<string, Promise<void>>
  ): Promise<void> {
    if (groups.length === 0) {
      this.webRoutesBySource.clear();
      this.syncWebRoutesList();
      return;
    }
    this.webRoutesLoading = true;
    try {
      const tasks: Array<Promise<void>> = [];
      for (let i: number = 0; i < groups.length; i++) {
        const group: VodWebSourceMatchGroup = groups[i];
        const existing: Promise<void> | undefined = existingTasks?.get(group.rule.id);
        if (existing !== undefined) {
          tasks.push(existing);
          continue;
        }
        const candidate: VodWorkCandidate | undefined = this.selectedWebCandidate(group);
        if (candidate === undefined) continue;
        const allowHttp: boolean = this.allowedHttpRuleIds.has(group.rule.id);
        const routeForceRefresh: boolean = group.rule.factoryId === 'maccms' ? false : forceRefresh;
        tasks.push(
          VodSourceService.loadWebWorkRoutes(group.rule, candidate, allowHttp, routeForceRefresh)
            .then((routes: Array<VodPlayRoute>): void => {
              if (!this.alive || this.webQuerySeq !== seq) return;
              this.webRoutesBySource.set(group.rule.id, routes);
              this.syncWebRoutesList();
            })
            .catch((): void => {
              if (!this.alive || this.webQuerySeq !== seq) return;
              this.webRoutesBySource.set(group.rule.id, []);
              this.syncWebRoutesList();
            })
        );
      }
      await Promise.all(tasks);
      if (!this.alive || this.webQuerySeq !== seq) return;
      this.syncWebRoutesList();
    } finally {
      if (this.alive && this.webQuerySeq === seq) {
        this.webRoutesLoading = false;
        this.pushOnlineSheetUpdate();
      }
    }
  }

  private confirmPlainHttpRule(rule: BtSourceRule, forcePrompt: boolean = false): Promise<boolean> {
    if (this.allowedHttpRuleIds.has(rule.id)) {
      return Promise.resolve(true);
    }
    if (!forcePrompt && !isWebRuleHttpPlaintext(rule)) {
      return Promise.resolve(true);
    }
    return new Promise<boolean>((resolve: (ok: boolean) => void): void => {
      let settled: boolean = false;
      const done = (ok: boolean): void => {
        if (settled) return;
        settled = true;
        resolve(ok);
      };
      this.getUIContext().showAlertDialog({
        title: 'HTTP 明文连接确认',
        message: `数据源「${rule.name}」使用未加密的 HTTP 连接，是否允许本次会话访问？`,
        primaryButton: {
          value: '取消',
          action: (): void => done(false)
        },
        secondaryButton: {
          value: '允许',
          fontColor: Tokens.accent,
          action: (): void => {
            this.allowedHttpRuleIds.add(rule.id);
            VodSourceService.allowSessionHttpRuleId(rule.id);
            done(true);
          }
        },
        cancel: (): void => done(false)
      });
    });
  }

  private async activateAllPendingHttpRules(): Promise<void> {
    const pending: Array<BtSourceRule> = this.webPendingHttpRules.slice();
    if (pending.length === 0) return;
    const total: number = pending.length;
    const message: string = total === 1
      ? `数据源「${pending[0].name}」使用未加密的 HTTP 连接，是否允许本次运行期间访问？`
      : `${pending.slice(0, 4).map((r: BtSourceRule): string => r.name).join('、')}等 ${total} 个数据源使用未加密的 HTTP 连接，是否允许本次运行期间访问？`;
    const confirmed: boolean = await new Promise<boolean>((resolve: (ok: boolean) => void): void => {
      let settled: boolean = false;
      const done = (ok: boolean): void => {
        if (settled) return;
        settled = true;
        resolve(ok);
      };
      this.getUIContext().showAlertDialog({
        title: 'HTTP 明文连接确认',
        message,
        primaryButton: {
          value: '取消',
          action: (): void => done(false)
        },
        secondaryButton: {
          value: total === 1 ? '允许' : '全部允许',
          fontColor: Tokens.accent,
          action: (): void => done(true)
        },
        cancel: (): void => done(false)
      });
    });
    if (!confirmed || !this.alive) return;
    const ids: Array<string> = [];
    for (let i: number = 0; i < pending.length; i++) {
      const id: string = pending[i].id;
      this.allowedHttpRuleIds.add(id);
      ids.push(id);
    }
    VodSourceService.allowSessionHttpRuleIds(ids);
    this.webPendingHttpRules = [];
    const keyword: string = (this.userSelectedKeyword && this.activeKeyword.trim().length > 0)
      ? this.activeKeyword.trim()
      : (this.work.title.trim().length > 0 ? this.work.title.trim() : this.activeKeyword.trim());
    if (keyword.length === 0) return;
    const vodCategory = this.payload?.vodCategory ?? this.work.category;
    const seasonHint: number | undefined = this.work.category === 'tv' && vodCategory !== 'other'
      ? this.selectedSeason : undefined;
    this.webSearchLoadedKey = `${keyword}|${vodCategory}|${seasonHint ?? 0}|${this.allowedHttpRuleIds.size}`;
    const baseSeq: number = this.webQuerySeq;
    const progressiveRouteTasks: Array<Promise<void>> = [];
    this.webSearchLoading = true;
    this.webSearchProgressText = '';
    try {
      const result: VodWebSearchResult = await VodSourceService.searchSpecificOnlineRules(
        pending,
        keyword,
        this.collectExpectedTitles(),
        seasonHint,
        this.allowedHttpRuleIds,
        false,
        (group: VodWebSourceMatchGroup): void => {
          if (!this.alive || this.webQuerySeq !== baseSeq) return;
          const mergedGroups: Array<VodWebSourceMatchGroup> = this.webGroups.slice();
          const existingIdx: number = mergedGroups.findIndex(
            (g: VodWebSourceMatchGroup): boolean => g.rule.id === group.rule.id
          );
          if (existingIdx >= 0) {
            mergedGroups[existingIdx] = group;
          } else {
            mergedGroups.push(group);
            this.webSucceededCount += 1;
          }
          this.webGroups = this.orderWebGroupsForTarget(mergedGroups);
          const candidate: VodWorkCandidate | undefined = this.selectedWebCandidate(group);
          if (candidate !== undefined) {
            const task: Promise<void> = VodSourceService.loadWebWorkRoutes(
              group.rule,
              candidate,
              true,
              false
            )
              .then((routes: Array<VodPlayRoute>): void => {
                if (!this.alive || this.webQuerySeq !== baseSeq) return;
                this.webRoutesBySource.set(group.rule.id, routes);
                this.syncWebRoutesList();
              })
              .catch((): void => {
                if (!this.alive || this.webQuerySeq !== baseSeq) return;
                this.webRoutesBySource.set(group.rule.id, []);
                this.syncWebRoutesList();
              });
            progressiveRouteTasks.push(task);
          }
        },
        (): boolean => !this.alive || this.webQuerySeq !== baseSeq,
        (completed: number, total: number): void => {
          if (!this.alive || this.webQuerySeq !== baseSeq) return;
          this.webSearchProgressText = total > 0 ? `${completed}/${total}` : '';
          this.pushOnlineSheetUpdate();
        }
      );
      if (!this.alive || this.webQuerySeq !== baseSeq) return;
      if (result.failedSites.length > 0) {
        const nextFailed: Array<string> = this.webFailedSites.slice();
        const seenFailed: Set<string> = new Set<string>(nextFailed);
        for (let i: number = 0; i < result.failedSites.length; i++) {
          const name: string = result.failedSites[i];
          if (!seenFailed.has(name)) {
            seenFailed.add(name);
            nextFailed.push(name);
          }
        }
        this.webFailedSites = nextFailed;
      }
      if (progressiveRouteTasks.length > 0) {
        await Promise.all(progressiveRouteTasks);
      }
    } catch (_) {
      if (this.alive && this.webQuerySeq === baseSeq) {
        if (!this.webFailedSites.includes('HTTP 在线源')) {
          this.webFailedSites = this.webFailedSites.concat(['HTTP 在线源']);
        }
      }
    } finally {
      if (this.alive && this.webQuerySeq === baseSeq) {
        this.webSearchLoading = false;
        this.webSearchProgressText = '';
        this.pushOnlineSheetUpdate();
      }
    }
  }

  private startSniff(
    pageUrl: string,
    rule: BtSourceRule,
    allowHttp: boolean,
    timeoutMs: number = 15000,
    useLegacyParser?: boolean
  ): Promise<VodSniffResult> {
    this.cancelActiveSniff();
    const id: string = `sniff-${++this.sniffSeq}`;
    const allowPrivateHost: boolean = allowHttp && isPrivateOrLoopbackHost(pageUrl);
    const req: VodSniffRequest = {
      id,
      pageUrl,
      userAgent: rule.webRule?.userAgent,
      referer: rule.webRule?.referer ?? rule.webRule?.baseUrl,
      allowHttp,
      allowPrivateHost,
      timeoutMs,
      useLegacyParser
    };
    return new Promise<VodSniffResult>((resolve: (res: VodSniffResult) => void, reject: (err: Error) => void): void => {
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

  private handleSniffResolved(requestId: string, result: VodSniffResult): void {
    if (this.activeSniffRequest?.id !== requestId) return;
    const resolve: ((res: VodSniffResult) => void) | undefined = this.sniffResolve;
    this.sniffResolve = undefined;
    this.sniffReject = undefined;
    this.activeSniffRequest = undefined;
    if (resolve !== undefined) {
      resolve(result);
    }
  }

  private handleSniffError(requestId: string, code: string): void {
    if (this.activeSniffRequest?.id !== requestId) return;
    const reject: ((err: Error) => void) | undefined = this.sniffReject;
    this.sniffResolve = undefined;
    this.sniffReject = undefined;
    this.activeSniffRequest = undefined;
    if (reject !== undefined) {
      reject(new Error(code));
    }
  }

  private async resolveCandidatesWithRetry(
    candidates: ReadonlyArray<VodStreamCandidate>,
    rule: BtSourceRule,
    onProgress: (text: string) => void
  ): Promise<SniffAttemptWinner> {
    const total: number = candidates.length;
    if (total === 0) {
      throw new Error('VOD_SNIFF_FAILED');
    }
    const perAttemptTimeoutMs: number = total > 1 ? 10000 : 12000;
    const failedCandidateIds: Set<string> = new Set<string>();
    let lastCode: string = 'VOD_SNIFF_FAILED';
    for (let i: number = 0; i < total; i++) {
      const cand: VodStreamCandidate = candidates[i];
      const directStreamUrl: string = (cand.streamUrl ?? '').trim();
      const pageUrl: string = (cand.pageUrl ?? '').trim();
      if (directStreamUrl.length === 0 && pageUrl.length === 0) {
        failedCandidateIds.add(cand.id);
        continue;
      }
      if (directStreamUrl.length > 0) {
        onProgress(total > 1 ? `准备直链 ${i + 1}/${total}` : '准备播放…');
        const needDirectHttp: boolean =
          isOnlineRuleHttpPlaintext(rule) || directStreamUrl.toLowerCase().startsWith('http://');
        let allowDirectHttp: boolean = this.allowedHttpRuleIds.has(rule.id);
        if (needDirectHttp && !allowDirectHttp) {
          const confirmed: boolean = await this.confirmPlainHttpRule(rule, true);
          if (!confirmed || !this.alive) {
            throw new Error('VOD_HTTP_CONFIRM_REQUIRED');
          }
          allowDirectHttp = true;
        }
        const allowDirectPrivate: boolean = allowDirectHttp && isPrivateOrLoopbackHost(directStreamUrl);
        const safeDirectUrl: string | undefined = sanitizeVodStreamUrl(
          directStreamUrl,
          allowDirectHttp,
          allowDirectPrivate
        );
        if (safeDirectUrl !== undefined) {
          const ruleOrigin: string = this.extractRuleOrigin(rule);
          const directHeaders: Record<string, string> | undefined = ruleOrigin.length > 0
            ? withDefaultReferer(cand.headers, ruleOrigin)
            : sanitizeVodHeaders(cand.headers);
          const format: 'hls' | 'mp4' | 'other' = cand.format ?? classifySniffedMediaUrl(safeDirectUrl) ?? 'other';
          return {
            candidate: cand,
            sniffed: {
              streamUrl: safeDirectUrl,
              headers: directHeaders,
              format
            },
            failedCandidateIds
          };
        }
        if (pageUrl.length === 0) {
          failedCandidateIds.add(cand.id);
          lastCode = 'VOD_STREAM_UNAVAILABLE';
          continue;
        }
      }
      onProgress(total > 1 ? `解析中 ${i + 1}/${total}` : '解析中…');

      const needHttp: boolean = isWebRuleHttpPlaintext(rule) || pageUrl.toLowerCase().startsWith('http://');
      let allowHttp: boolean = this.allowedHttpRuleIds.has(rule.id);
      if (needHttp && !allowHttp) {
        const confirmed: boolean = await this.confirmPlainHttpRule(rule, true);
        if (!confirmed || !this.alive) {
          throw new Error('VOD_HTTP_CONFIRM_REQUIRED');
        }
        allowHttp = true;
      }

      try {
        const sniffed: VodSniffResult = await this.startSniff(
          pageUrl,
          rule,
          allowHttp,
          perAttemptTimeoutMs,
          cand.useLegacyParser
        );
        return { candidate: cand, sniffed, failedCandidateIds };
      } catch (err) {
        const code: string = err instanceof Error ? err.message : 'VOD_SNIFF_FAILED';
        if (code === 'VOD_SNIFF_CANCELLED') {
          throw new Error('VOD_SNIFF_CANCELLED');
        }
        if (code === 'VOD_HTTP_CONFIRM_REQUIRED' && !allowHttp) {
          const confirmed: boolean = await this.confirmPlainHttpRule(rule, true);
          if (!confirmed || !this.alive) {
            throw new Error('VOD_HTTP_CONFIRM_REQUIRED');
          }
          allowHttp = true;
          try {
            const retryRes: VodSniffResult = await this.startSniff(
              pageUrl,
              rule,
              true,
              perAttemptTimeoutMs,
              cand.useLegacyParser
            );
            return { candidate: cand, sniffed: retryRes, failedCandidateIds };
          } catch (retryErr) {
            const retryCode: string = retryErr instanceof Error ? retryErr.message : 'VOD_SNIFF_FAILED';
            if (retryCode === 'VOD_SNIFF_CANCELLED') {
              throw new Error('VOD_SNIFF_CANCELLED');
            }
            failedCandidateIds.add(cand.id);
            lastCode = retryCode;
            continue;
          }
        }
        failedCandidateIds.add(cand.id);
        lastCode = code;
      }
    }
    throw new Error(lastCode);
  }

  private collectEpisodeCandidatesBySource(
    sourceId: string,
    targetEpisode: VodEpisodeEntry
  ): Array<VodStreamCandidate> {
    const out: Array<VodStreamCandidate> = [];
    const seen: Set<string> = new Set<string>();
    const targetNum: number | undefined = targetEpisode.episodeNumber;
    const targetLabel: string = targetEpisode.label.trim().toLowerCase();
    for (let i: number = 0; i < this.webRoutes.length; i++) {
      const route: VodPlayRoute = this.webRoutes[i];
      if (route.sourceId !== sourceId) continue;
      for (let j: number = 0; j < route.episodes.length; j++) {
        const ep: VodEpisodeEntry = route.episodes[j];
        const numMatch: boolean = targetNum !== undefined && targetNum > 0 &&
          ep.episodeNumber !== undefined && ep.episodeNumber === targetNum;
        const labelMatch: boolean = ep.label.trim().toLowerCase() === targetLabel;
        if (numMatch || labelMatch) {
          appendUniqueStreamCandidates(out, seen, ep.streams);
        }
      }
    }
    return out;
  }

  private isCandidateAllowedByHttpPolicy(candidate: VodStreamCandidate): boolean {
    const rawUrl: string = (candidate.pageUrl ?? candidate.streamUrl ?? '').trim().toLowerCase();
    if (!rawUrl.startsWith('http://')) return true;
    return this.allowedHttpRuleIds.has(candidate.sourceId);
  }

  private collectWebEpisodeAlternatives(
    selectedRoute: VodPlayRoute,
    episode: VodEpisodeEntry,
    primaryCandidate: VodStreamCandidate,
    excludedCandidateIds?: ReadonlySet<string>
  ): Array<VodStreamCandidate> {
    const alts: Array<VodStreamCandidate> = [];
    const seen: Set<string> = new Set<string>();
    appendUniqueStreamCandidates(alts, seen, [primaryCandidate]);
    const sameSource: Array<VodStreamCandidate> = this.collectEpisodeCandidatesBySource(selectedRoute.sourceId, episode);
    const filteredSameSource: Array<VodStreamCandidate> =
      excludedCandidateIds !== undefined && excludedCandidateIds.size > 0
        ? sameSource.filter((c: VodStreamCandidate): boolean => !excludedCandidateIds.has(c.id))
        : sameSource;
    appendUniqueStreamCandidates(alts, seen, filteredSameSource);
    const targetNum: number | undefined = episode.episodeNumber;
    const targetLabel: string = episode.label.trim().toLowerCase();
    for (let i: number = 0; i < this.webRoutes.length; i++) {
      const otherRoute: VodPlayRoute = this.webRoutes[i];
      if (otherRoute.sourceId === selectedRoute.sourceId) continue;
      const matchEp: VodEpisodeEntry | undefined = otherRoute.episodes.find((ep: VodEpisodeEntry): boolean => {
        if (targetNum !== undefined && ep.episodeNumber !== undefined && ep.episodeNumber === targetNum) return true;
        return ep.label.trim().toLowerCase() === targetLabel;
      });
      if (matchEp !== undefined && matchEp.streams.length > 0) {
        const otherCand: VodStreamCandidate = matchEp.streams[0];
        if (this.isCandidateAllowedByHttpPolicy(otherCand)) {
          appendUniqueStreamCandidates(alts, seen, [otherCand]);
        }
      }
    }
    return alts;
  }

  private findRouteAndEpIndexForCandidate(
    sourceId: string,
    candidate: VodStreamCandidate
  ): LocatedRouteEpisode | undefined {
    const targetPage: string = (candidate.pageUrl ?? '').trim();
    const targetStream: string = (candidate.streamUrl ?? '').trim();
    for (let i: number = 0; i < this.webRoutes.length; i++) {
      const route: VodPlayRoute = this.webRoutes[i];
      if (route.sourceId !== sourceId) continue;
      for (let j: number = 0; j < route.episodes.length; j++) {
        const ep: VodEpisodeEntry = route.episodes[j];
        for (let k: number = 0; k < ep.streams.length; k++) {
          const st: VodStreamCandidate = ep.streams[k];
          if (st.id === candidate.id ||
            (targetPage.length > 0 && (st.pageUrl ?? '').trim() === targetPage) ||
            (targetStream.length > 0 && (st.streamUrl ?? '').trim() === targetStream)) {
            return { route, epIndex: j };
          }
        }
      }
    }
    return undefined;
  }

  private createLazySniffResolver(
    defaultRule: BtSourceRule,
    nextLazyId: () => string
  ): (candidate: VodStreamCandidate) => Promise<VodStreamCandidate> {
    return async (candidate: VodStreamCandidate): Promise<VodStreamCandidate> => {
      const targetRule: BtSourceRule = this.webRuleById(candidate.sourceId) ?? defaultRule;
      const targetAllowHttp: boolean = this.allowedHttpRuleIds.has(targetRule.id);
      const directUrl: string = (candidate.streamUrl ?? '').trim();
      if (directUrl.length > 0) {
        const directAllowPrivate: boolean = targetAllowHttp && isPrivateOrLoopbackHost(directUrl);
        const safeDirectUrl: string | undefined = sanitizeVodStreamUrl(directUrl, targetAllowHttp, directAllowPrivate);
        if (safeDirectUrl !== undefined) {
          const ruleOrigin: string = this.extractRuleOrigin(targetRule);
          const directHeaders: Record<string, string> | undefined = ruleOrigin.length > 0
            ? withDefaultReferer(candidate.headers, ruleOrigin)
            : sanitizeVodHeaders(candidate.headers);
          return {
            id: candidate.id,
            sourceId: candidate.sourceId,
            sourceName: candidate.sourceName,
            sourceKind: candidate.sourceKind,
            routeLabel: candidate.routeLabel,
            title: candidate.title,
            streamUrl: safeDirectUrl,
            pageUrl: candidate.pageUrl,
            headers: directHeaders,
            episodeNumber: candidate.episodeNumber,
            seasonNumber: candidate.seasonNumber,
            format: candidate.format ?? classifySniffedMediaUrl(safeDirectUrl) ?? 'other',
            useLegacyParser: candidate.useLegacyParser
          };
        }
      }
      const targetUrl: string = (candidate.pageUrl ?? '').trim();
      if (targetUrl.length === 0) {
        throw new Error('VOD_STREAM_UNAVAILABLE');
      }
      const targetAllowPrivate: boolean = targetAllowHttp && isPrivateOrLoopbackHost(targetUrl);
      const lazyRes: VodActiveSniffResult = await VodPlaybackLeaseRegistry.sniffWithActiveSniffer({
        id: nextLazyId(),
        pageUrl: targetUrl,
        userAgent: targetRule.webRule?.userAgent,
        referer: targetRule.webRule?.referer ?? targetRule.webRule?.baseUrl ?? this.extractRuleOrigin(targetRule),
        allowHttp: targetAllowHttp,
        allowPrivateHost: targetAllowPrivate,
        timeoutMs: 12000,
        useLegacyParser: candidate.useLegacyParser
      });
      return {
        id: candidate.id,
        sourceId: candidate.sourceId,
        sourceName: candidate.sourceName,
        sourceKind: candidate.sourceKind,
        routeLabel: candidate.routeLabel,
        title: candidate.title,
        streamUrl: lazyRes.streamUrl,
        pageUrl: candidate.pageUrl,
        headers: sanitizeVodHeaders(lazyRes.headers ?? candidate.headers),
        episodeNumber: candidate.episodeNumber,
        seasonNumber: candidate.seasonNumber,
        format: lazyRes.format,
        useLegacyParser: candidate.useLegacyParser
      };
    };
  }

  private async createAndPushWebVodLease(
    leaseEpisodes: Array<VodLeaseEpisode>,
    initialIndex: number,
    rule: BtSourceRule,
    activeEpLabel: string,
    seasonNum: number | undefined,
    episodeNumber: number | undefined,
    isStillActive: () => boolean,
    onBeforeNavigate?: () => void
  ): Promise<void> {
    let resumePositionMs: number | undefined = undefined;
    if (this.settings.rememberPlaybackPosition) {
      try {
        const saved: VodProgressRecord | undefined = await new VodProgressStore(this.context())
          .readEntry(this.work.key, activeEpLabel, seasonNum);
        if (!isStillActive()) return;
        if (saved !== undefined && saved.positionMs >= 10000 &&
          isUnfinishedProgress(saved.positionMs, saved.durationMs, false)) {
          resumePositionMs = saved.positionMs;
        }
      } catch (_) {
        // Resume lookup is best-effort.
      }
    }

    const mediaCategory: 'anime' | 'tv' | 'movie' | 'other' =
      this.work.category === 'anime' || this.work.category === 'tv' || this.work.category === 'movie'
        ? this.work.category
        : 'other';
    const lease: VodLeaseHandle = VodPlaybackLeaseRegistry.create(
      leaseEpisodes,
      initialIndex,
      {
        workKey: this.work.key,
        sourceId: rule.id,
        sourceName: rule.name,
        sourceKind: rule.factoryId === 'maccms' ? 'maccms' : 'web-selector',
        title: this.work.title,
        episodeLabel: activeEpLabel,
        seasonNumber: seasonNum,
        episodeNumber,
        imdbId: this.resolvedImdbId.length > 0 ? this.resolvedImdbId : undefined,
        mediaCategory,
        thumbPath: this.posterFile.length > 0 ? this.posterFile : undefined,
        posterUrl: this.work.posterUrl,
        tmdbPosterPath: this.work.tmdbPosterPath
      }
    );
    const routeParams: PlayerRouteParams = {
      media: lease.playlist[lease.initialIndex],
      engineId: this.settings.defaultEngine,
      rememberPlaybackPosition: false,
      historyEntry: false,
      resumePositionMs,
      playlist: lease.playlist.length > 1 ? lease.playlist : undefined,
      playlistIndex: lease.playlist.length > 1 ? lease.initialIndex : undefined
    };
    if (onBeforeNavigate !== undefined) {
      onBeforeNavigate();
    }
    notifyPlaybackHistoryChanged();
    await pushPlayer(this.getUIContext(), routeParams, lease.leaseId);
  }

  private async launchWebRoutePlayback(
    route: VodPlayRoute,
    epIndex: number,
    winner: SniffAttemptWinner,
    onBeforeNavigate?: () => void
  ): Promise<void> {
    const episode: VodEpisodeEntry | undefined = route.episodes[epIndex];
    if (episode === undefined) return;
    const rule: BtSourceRule | undefined = this.webRuleById(route.sourceId);
    if (rule === undefined) return;

    const baseCandidate: VodStreamCandidate = winner.candidate;
    const pageUrl: string = baseCandidate.streamUrl ?? baseCandidate.pageUrl ?? episode.pageUrl ?? '';
    const allowHttp: boolean = this.allowedHttpRuleIds.has(rule.id);
    const mergedHeaders: Record<string, string> | undefined = sanitizeVodHeaders(
      winner.sniffed.headers ?? baseCandidate.headers
    );
    const resolvedPrimary: VodStreamCandidate = {
      id: baseCandidate.id,
      sourceId: baseCandidate.sourceId,
      sourceName: baseCandidate.sourceName,
      sourceKind: baseCandidate.sourceKind,
      routeLabel: baseCandidate.routeLabel,
      title: baseCandidate.title,
      streamUrl: winner.sniffed.streamUrl,
      pageUrl: baseCandidate.pageUrl,
      headers: mergedHeaders,
      episodeNumber: baseCandidate.episodeNumber,
      seasonNumber: baseCandidate.seasonNumber,
      format: winner.sniffed.format,
      useLegacyParser: baseCandidate.useLegacyParser
    };

    const seasonNum: number | undefined = this.work.category === 'tv' ? this.selectedSeason : undefined;
    const ruleAllowPrivate: boolean = allowHttp && isPrivateOrLoopbackHost(pageUrl);
    let lazySeq: number = 0;
    const nextLazyId = (): string => `lazy-${Date.now()}-${++lazySeq}`;
    const leaseEpisodes: Array<VodLeaseEpisode> = [];
    for (let i: number = 0; i < route.episodes.length; i++) {
      const ep: VodEpisodeEntry = route.episodes[i];
      const epStream: VodStreamCandidate = i === epIndex ? resolvedPrimary : ep.streams[0];
      const epLabel: string = ep.label.trim();
      const epTitle: string = epLabel.length > 0 ? `${this.work.title} · ${epLabel}` : this.work.title;
      const alternatives: Array<VodStreamCandidate> = this.collectWebEpisodeAlternatives(
        route,
        ep,
        epStream,
        i === epIndex ? winner.failedCandidateIds : undefined
      );
      leaseEpisodes.push({
        title: epTitle,
        episodeLabel: epLabel,
        seasonNumber: seasonNum,
        episodeNumber: ep.episodeNumber,
        alternatives,
        initialCandidateId: epStream.id,
        allowHttp,
        allowPrivateHost: ruleAllowPrivate,
        allowHttpForCandidate: (c: VodStreamCandidate): boolean => this.allowedHttpRuleIds.has(c.sourceId),
        allowPrivateHostForCandidate: (c: VodStreamCandidate): boolean =>
          this.allowedHttpRuleIds.has(c.sourceId) && isPrivateOrLoopbackHost(c.pageUrl ?? c.streamUrl ?? ''),
        resolveStream: this.createLazySniffResolver(rule, nextLazyId)
      });
    }

    await this.createAndPushWebVodLease(
      leaseEpisodes,
      epIndex,
      rule,
      episode.label.trim(),
      seasonNum,
      episode.episodeNumber,
      (): boolean => this.alive,
      onBeforeNavigate
    );
  }

  private async openOnlineEpisodeSourceOption(
    card: OnlineEpisodeCardModel,
    option: OnlineEpisodeSourceOption,
    onProgress: (text: string) => void,
    onBeforeNavigate: () => void
  ): Promise<string | undefined> {
    if (option.sourceKind === 'stremio-http') {
      const imdbId: string = this.resolvedImdbId.trim();
      const epNum: number | undefined = card.episodeNumber;
      const seasonNum: number = this.selectedSeason;
      if (imdbId.length === 0 || epNum === undefined || epNum <= 0) {
        return 'VOD_STREMIO_EMPTY';
      }
      onProgress('查询中…');
      try {
        const result: StremioVodQueryResult = await BtSourceService.queryStremioEpisodeStreams(
          imdbId,
          seasonNum,
          epNum,
          this.context().cacheDir
        );
        if (!this.alive) return 'VOD_SNIFF_CANCELLED';
        if (result.streams.length === 0) {
          return 'VOD_STREMIO_EMPTY';
        }
        const epLabel: string = card.label.trim().length > 0 ? card.label.trim() : `第 ${epNum} 集`;
        await this.playVodStreams(result.streams, result.streams[0], epLabel, seasonNum, epNum, onBeforeNavigate);
        return undefined;
      } catch (_) {
        return 'VOD_STREMIO_ERROR';
      }
    }

    const rule: BtSourceRule | undefined = this.webRuleById(option.sourceId);
    if (rule === undefined || option.candidates.length === 0) {
      return 'VOD_SNIFF_FAILED';
    }
    try {
      const winner: SniffAttemptWinner = await this.resolveCandidatesWithRetry(option.candidates, rule, onProgress);
      if (!this.alive) return 'VOD_SNIFF_CANCELLED';
      const located = this.findRouteAndEpIndexForCandidate(option.sourceId, winner.candidate);
      if (located === undefined) {
        return 'VOD_SNIFF_FAILED';
      }
      await this.launchWebRoutePlayback(located.route, located.epIndex, winner, onBeforeNavigate);
      return undefined;
    } catch (err) {
      const code: string = err instanceof Error ? err.message : 'VOD_SNIFF_FAILED';
      return code;
    }
  }

  private async openOnlineMovieSource(option: OnlineEpisodeSourceOption): Promise<void> {
    const rule: BtSourceRule | undefined = this.webRuleById(option.sourceId);
    if (rule === undefined || option.candidates.length === 0) return;
    const seq: number = ++this.movieAttemptSeq;
    this.cancelActiveSniff();
    this.openingMovieSourceId = option.sourceId;
    this.openingMovieProgressText = option.candidates.length > 1
      ? `解析中 1/${option.candidates.length}`
      : '解析中…';
    try {
      const winner: SniffAttemptWinner = await this.resolveCandidatesWithRetry(
        option.candidates,
        rule,
        (text: string): void => {
          if (this.alive && this.movieAttemptSeq === seq) {
            this.openingMovieProgressText = text;
          }
        }
      );
      if (!this.alive || this.movieAttemptSeq !== seq) return;
      const baseCandidate: VodStreamCandidate = winner.candidate;
      const pageUrl: string = baseCandidate.streamUrl ?? baseCandidate.pageUrl ?? '';
      const allowHttp: boolean = this.allowedHttpRuleIds.has(rule.id);
      const ruleAllowPrivate: boolean = allowHttp && isPrivateOrLoopbackHost(pageUrl);
      const resolvedPrimary: VodStreamCandidate = {
        id: baseCandidate.id,
        sourceId: baseCandidate.sourceId,
        sourceName: baseCandidate.sourceName,
        sourceKind: baseCandidate.sourceKind,
        routeLabel: baseCandidate.routeLabel,
        title: baseCandidate.title,
        streamUrl: winner.sniffed.streamUrl,
        pageUrl: baseCandidate.pageUrl,
        headers: sanitizeVodHeaders(winner.sniffed.headers ?? baseCandidate.headers),
        episodeNumber: baseCandidate.episodeNumber,
        seasonNumber: baseCandidate.seasonNumber,
        format: winner.sniffed.format,
        useLegacyParser: baseCandidate.useLegacyParser
      };
      const allMovieAlts: Array<VodStreamCandidate> = [];
      const seen: Set<string> = new Set<string>();
      appendUniqueStreamCandidates(allMovieAlts, seen, [resolvedPrimary]);
      appendUniqueStreamCandidates(
        allMovieAlts,
        seen,
        option.candidates.filter((c: VodStreamCandidate): boolean => !winner.failedCandidateIds.has(c.id))
      );
      for (let i: number = 0; i < this.onlineMovieSources.length; i++) {
        const other: OnlineEpisodeSourceOption = this.onlineMovieSources[i];
        if (other.sourceId === option.sourceId) continue;
        if (other.candidates.length > 0 && this.isCandidateAllowedByHttpPolicy(other.candidates[0])) {
          appendUniqueStreamCandidates(allMovieAlts, seen, [other.candidates[0]]);
        }
      }
      let lazySeq: number = 0;
      const leaseEpisodes: Array<VodLeaseEpisode> = [{
        title: this.work.title,
        episodeLabel: '',
        alternatives: allMovieAlts,
        initialCandidateId: resolvedPrimary.id,
        allowHttp,
        allowPrivateHost: ruleAllowPrivate,
        allowHttpForCandidate: (c: VodStreamCandidate): boolean => this.allowedHttpRuleIds.has(c.sourceId),
        allowPrivateHostForCandidate: (c: VodStreamCandidate): boolean =>
          this.allowedHttpRuleIds.has(c.sourceId) && isPrivateOrLoopbackHost(c.pageUrl ?? c.streamUrl ?? ''),
        resolveStream: this.createLazySniffResolver(
          rule,
          (): string => `lazy-m-${Date.now()}-${++lazySeq}`
        )
      }];
      await this.createAndPushWebVodLease(
        leaseEpisodes,
        0,
        rule,
        '',
        undefined,
        undefined,
        (): boolean => this.alive && this.movieAttemptSeq === seq
      );
    } catch (err) {
      const code: string = err instanceof Error ? err.message : '';
      if (this.alive && this.movieAttemptSeq === seq && code !== 'VOD_SNIFF_CANCELLED') {
        this.getUIContext().getPromptAction().showToast({
          message: code === 'VOD_SNIFF_TIMEOUT' ? '解析播放地址超时，请切换其他源重试' : '解析播放地址失败，请重试'
        });
      }
    } finally {
      if (this.alive && this.movieAttemptSeq === seq) {
        this.openingMovieSourceId = '';
        this.openingMovieProgressText = '';
      }
    }
  }

  private openOnlineEpisodeSheet(card: OnlineEpisodeCardModel): void {
    this.onlineEpisodeSheetDialog?.close();
    const latestCard: OnlineEpisodeCardModel = this.findOnlineEpisodeCard(card.key) ?? card;
    const sheetCardKey: string = latestCard.key;
    const sheetSeq: number = ++this.onlineSheetSeq;
    const sheetTitle: string = latestCard.title.length > 0 ? `${latestCard.label} · ${latestCard.title}` : latestCard.label;
    this.onlineSheetOpen = true;
    this.activeOnlineSheetCardKey = sheetCardKey;
    this.onlineSheetUpdater = undefined;
    this.onlineEpisodeSheetDialog = new CustomDialogController({
      builder: OnlineEpisodeSourcesSheet({
        sheetTitle,
        workTitle: this.work.title,
        sources: latestCard.sources.slice(),
        initialLoading: this.webSearchLoading || this.webRoutesLoading,
        initialProgressText: this.webSearchProgressText,
        registerUpdater: (
          updater: (sources: Array<OnlineEpisodeSourceOption>, loading: boolean, progressText: string) => void
        ): void => {
          if (this.onlineSheetSeq === sheetSeq) {
            this.onlineSheetUpdater = updater;
          }
        },
        onResolveSource: (
          opt: OnlineEpisodeSourceOption,
          onProgress: (text: string) => void,
          onBeforeNavigate: () => void
        ): Promise<string | undefined> =>
          this.openOnlineEpisodeSourceOption(
            this.findOnlineEpisodeCard(sheetCardKey) ?? latestCard,
            opt,
            onProgress,
            onBeforeNavigate
          ),
        onCancelActive: (): void => {
          this.cancelActiveSniff();
        },
        onDismissed: (): void => {
          if (this.onlineSheetSeq === sheetSeq) {
            this.onlineSheetOpen = false;
            this.activeOnlineSheetCardKey = '';
            this.onlineSheetUpdater = undefined;
          }
        }
      }),
      customStyle: true,
      alignment: DialogAlignment.Bottom,
      offset: { dx: 0, dy: -(this.bottomInsetVp + 12) },
      onWillDismiss: (action: DismissDialogAction): void => {
        if (this.onlineSheetSeq === sheetSeq) {
          this.onlineSheetOpen = false;
          this.activeOnlineSheetCardKey = '';
          this.onlineSheetUpdater = undefined;
        }
        this.cancelActiveSniff();
        action.dismiss();
      }
    });
    this.onlineEpisodeSheetDialog.open();
  }

  @Builder private onlineHttpCapsules() {
    if (this.webPendingHttpRules.length > 0) {
      Row({ space: Tokens.space2 }) {
        Button(
          this.webPendingHttpRules.length === 1
            ? `允许 ${this.webPendingHttpRules[0].name} (HTTP)`
            : `允许 ${this.webPendingHttpRules.length} 个 HTTP 源`,
          { type: ButtonType.Capsule, stateEffect: false }
        )
          .height(30)
          .padding({ left: 12, right: 12 })
          .fontSize(Tokens.fontCaption)
          .fontColor('#FBBF24')
          .backgroundColor('#26F59E0B')
          .onClick((): void => {
            void this.activateAllPendingHttpRules();
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
    }
  }

  private async loadMovieVodStreams(forceRefresh: boolean = false): Promise<void> {
    const imdbId: string = this.resolvedImdbId.trim();
    if (imdbId.length === 0) return;
    if (!forceRefresh && this.vodMovieLoadedImdbId === imdbId && this.vodMovieStreams.length > 0) return;
    const seq: number = ++this.movieVodQuerySeq;
    this.vodMovieLoading = true;
    this.vodMovieFailures = [];
    try {
      const result: StremioVodQueryResult = await BtSourceService.queryStremioMovieStreams(
        imdbId,
        this.context().cacheDir,
        forceRefresh
      );
      if (!this.alive || this.movieVodQuerySeq !== seq) return;
      this.vodMovieStreams = result.streams;
      this.vodMovieFailures = result.failedSites;
      this.vodMovieLoadedImdbId = imdbId;
    } catch (_) {
      if (this.alive && this.movieVodQuerySeq === seq) this.vodMovieFailures = ['在线源'];
    } finally {
      if (this.alive && this.movieVodQuerySeq === seq) this.vodMovieLoading = false;
    }
  }

  private async openOnlineMovie(candidate: VodStreamCandidate): Promise<void> {
    if (this.vodOpeningMovie) return;
    this.vodOpeningMovie = true;
    try {
      await this.playVodStreams(this.vodMovieStreams, candidate, '');
    } finally {
      if (this.alive) this.vodOpeningMovie = false;
    }
  }

  private async playVodStreams(
    streams: ReadonlyArray<VodStreamCandidate>,
    selected: VodStreamCandidate,
    episodeLabel: string,
    seasonNumber?: number,
    episodeNumber?: number,
    onBeforeNavigate?: () => void
  ): Promise<void> {
    if (streams.length === 0) return;
    let resumePositionMs: number | undefined = undefined;
    if (this.settings.rememberPlaybackPosition) {
      try {
        const saved: VodProgressRecord | undefined = await new VodProgressStore(this.context())
          .readEntry(this.work.key, episodeLabel, seasonNumber);
        if (!this.alive) return;
        if (saved !== undefined && saved.positionMs >= 10000 &&
          isUnfinishedProgress(saved.positionMs, saved.durationMs, false)) {
          resumePositionMs = saved.positionMs;
        }
      } catch (_) {
        // Resume lookup is best-effort.
      }
    }
    const playTitle: string = episodeLabel.length > 0
      ? `${this.work.title} · ${episodeLabel}`
      : this.work.title;
    const mediaCategory: 'anime' | 'tv' | 'movie' | 'other' =
      this.work.category === 'anime' || this.work.category === 'tv' || this.work.category === 'movie'
        ? this.work.category
        : 'other';
    const lease: VodLeaseHandle = VodPlaybackLeaseRegistry.create(
      [{
        title: playTitle,
        episodeLabel,
        seasonNumber,
        episodeNumber,
        alternatives: streams,
        initialCandidateId: selected.id
      }],
      0,
      {
        workKey: this.work.key,
        sourceId: selected.sourceId,
        sourceName: selected.sourceName,
        sourceKind: selected.sourceKind,
        title: this.work.title,
        episodeLabel,
        seasonNumber,
        episodeNumber,
        imdbId: this.resolvedImdbId.length > 0 ? this.resolvedImdbId : undefined,
        mediaCategory,
        thumbPath: this.posterFile.length > 0 ? this.posterFile : undefined,
        posterUrl: this.work.posterUrl,
        tmdbPosterPath: this.work.tmdbPosterPath
      }
    );
    const route: PlayerRouteParams = {
      media: lease.playlist[0],
      engineId: this.settings.defaultEngine,
      rememberPlaybackPosition: false,
      historyEntry: false,
      resumePositionMs
    };
    if (onBeforeNavigate !== undefined) {
      onBeforeNavigate();
    }
    notifyPlaybackHistoryChanged();
    await pushPlayer(this.getUIContext(), route, lease.leaseId);
  }

  @Builder private movieOnlineSourceCard(option: OnlineEpisodeSourceOption) {
    Row({ space: Tokens.space3 }) {
      Column({ space: 4 }) {
        Row({ space: Tokens.space1 }) {
          Text(option.sourceName)
            .fontSize(Tokens.fontBody)
            .fontWeight(FontWeight.Bold)
            .fontColor(HERO_TEXT)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          if (option.candidates.length > 1) {
            Text(`${option.candidates.length} 条线路`)
              .fontSize(11)
              .fontColor(HERO_TEXT_SECONDARY)
              .backgroundColor(HERO_CHIP_BG)
              .padding({ left: 6, right: 6, top: 2, bottom: 2 })
              .borderRadius(6)
              .maxLines(1)
          }
        }
        if (option.workTitle.length > 0) {
          Text(option.workTitle)
            .fontSize(Tokens.fontCaption)
            .fontColor(HERO_TEXT_SECONDARY)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      ImmersivePressSurface({
        bgColor: Tokens.accentFill,
        radius: ACTION_PILL_HEIGHT / 2,
        fixedHeight: ACTION_PILL_HEIGHT,
        minWidth: 68,
        minHeight: ACTION_PILL_HEIGHT,
        a11yLabel: '播放',
        onTap: (): void => {
          void this.openOnlineMovieSource(option);
        }
      }) {
        Row({ space: 4 }) {
          if (this.openingMovieSourceId === option.sourceId) {
            LoadingProgress().width(12).height(12).color(Color.White)
            Text(this.openingMovieProgressText)
              .fontSize(Tokens.fontCaption)
              .fontWeight(FontWeight.Medium)
              .fontColor(Color.White)
          } else {
            SymbolGlyph($r('sys.symbol.play_fill')).fontSize(12).fontColor([Color.White])
            Text('播放')
              .fontSize(Tokens.fontCaption)
              .fontWeight(FontWeight.Medium)
              .fontColor(Color.White)
          }
        }.padding({ left: 12, right: 12 })
      }
    }
    .width('100%')
    .padding(Tokens.space3)
    .backgroundColor(DETAIL_CARD_BG)
    .borderRadius(Tokens.radiusM)
    .alignItems(VerticalAlign.Center)
  }

  @Builder private movieOnlineSection() {
    Column({ space: Tokens.space3 }) {
      this.movieOwnedBar()

      this.onlineHttpCapsules()

      Row({ space: Tokens.space2 }) {
        Text(
          (this.onlineMovieSources.length + this.vodMovieStreams.length) > 0
            ? `在线播放 · ${this.onlineMovieSources.length + this.vodMovieStreams.length}`
            : '在线播放'
        )
          .fontSize(Tokens.fontTitle)
          .fontWeight(FontWeight.Bold)
          .fontColor(HERO_TEXT)
        if (this.vodMovieLoading || this.webSearchLoading || this.webRoutesLoading) {
          LoadingProgress().width(16).height(16).color(Tokens.accentOnDark)
          if (this.webSearchProgressText.length > 0) {
            Text(this.webSearchProgressText)
              .fontSize(Tokens.fontCaption)
              .fontColor(HERO_TEXT_SECONDARY)
          }
        }
        Blank()
        Button('换关键词', { type: ButtonType.Capsule })
          .height(30)
          .padding({ left: 12, right: 12, top: 0, bottom: 0 })
          .fontSize(Tokens.fontCaption)
          .fontColor(HERO_TEXT)
          .backgroundColor(HERO_CHIP_BG)
          .onClick((): void => { this.openKeywordDialog(); })
        Button('刷新', { type: ButtonType.Capsule })
          .height(30)
          .padding({ left: 12, right: 12 })
          .fontSize(Tokens.fontCaption)
          .fontColor(HERO_TEXT)
          .backgroundColor(HERO_CHIP_BG)
          .onClick((): void => {
            if (this.hasStremioSources) void this.loadMovieVodStreams(true);
            void this.loadOnlineWebSources(true);
          })
      }.width('100%').alignItems(VerticalAlign.Center)

      if (this.onlineMovieSources.length > 0 || this.vodMovieStreams.length > 0) {
        Column({ space: Tokens.space2 }) {
          ForEach(this.onlineMovieSources, (option: OnlineEpisodeSourceOption) => {
            MovieOnlineSourceRow({
              sourceName: option.sourceName,
              candidateCount: option.candidates.length,
              resolution: inspectOnlineSourceBadges(option).resolution,
              hasDirectStream: inspectOnlineSourceBadges(option).hasDirectStream,
              workTitle: option.workTitle,
              isOpening: this.openingMovieSourceId === option.sourceId,
              openingText: this.openingMovieProgressText,
              onTap: (): void => { void this.openOnlineMovieSource(option); }
            })
          }, (option: OnlineEpisodeSourceOption): string => `mweb:${option.sourceId}:${option.candidates.length}:${option.workTitle}`)

          ForEach(this.vodMovieStreams, (candidate: VodStreamCandidate) => {
            Row({ space: Tokens.space3 }) {
              Column({ space: 4 }) {
                Row({ space: Tokens.space1 }) {
                  if (candidate.resolution !== undefined && candidate.resolution.length > 0) {
                    Text(candidate.resolution)
                      .fontSize(11)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(Tokens.accentOnDark)
                      .backgroundColor(DETAIL_ACCENT_SOFT)
                      .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                      .borderRadius(6)
                  }
                  Text(candidate.sourceName)
                    .fontSize(11)
                    .fontColor(HERO_TEXT_SECONDARY)
                    .backgroundColor(HERO_CHIP_BG)
                    .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                    .borderRadius(6)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
                Text(candidate.title)
                  .fontSize(Tokens.fontBody)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(HERO_TEXT)
                  .maxLines(2)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .width('100%')
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)

              ImmersivePressSurface({
                bgColor: Tokens.accentFill,
                radius: ACTION_PILL_HEIGHT / 2,
                fixedHeight: ACTION_PILL_HEIGHT,
                minWidth: 64,
                minHeight: ACTION_PILL_HEIGHT,
                a11yLabel: '播放',
                onTap: (): void => {
                  void this.openOnlineMovie(candidate);
                }
              }) {
                Row({ space: 4 }) {
                  SymbolGlyph($r('sys.symbol.play_fill')).fontSize(12).fontColor([Color.White])
                  Text('播放').fontSize(Tokens.fontCaption).fontWeight(FontWeight.Medium).fontColor(Color.White)
                }.padding({ left: 12, right: 12 })
              }
            }
            .width('100%')
            .padding(Tokens.space3)
            .backgroundColor(DETAIL_CARD_BG)
            .borderRadius(Tokens.radiusM)
            .alignItems(VerticalAlign.Center)
          }, (candidate: VodStreamCandidate): string => candidate.id)
        }.width('100%')
      } else if (this.vodMovieLoading || this.webSearchLoading || this.webRoutesLoading) {
        Row({ space: Tokens.space2 }) {
          LoadingProgress().width(20).height(20).color(Tokens.accentOnDark)
          Text('正在解析在线直链…').fontSize(Tokens.fontCaption).fontColor(HERO_TEXT_SECONDARY)
        }.width('100%').constraintSize({ minHeight: 120 }).justifyContent(FlexAlign.Center)
      } else {
        Column() {
          this.darkEmptyState(
            $r('sys.symbol.play_circle_fill'),
            this.webPendingHttpRules.length > 0 && !this.hasStremioSources
              ? '请点击上方 HTTP 源胶囊确认连接'
              : (this.webGroups.length > 0 && this.webRoutes.length === 0
                ? '已搜到条目但暂无可用分集'
                : (this.webSucceededCount > 0
                  ? '未找到匹配条目，可换关键词重试'
                  : (this.resolvedImdbId.length === 0 && this.hasStremioSources
                    ? '暂未匹配到 IMDb ID，可切换 BT 获取资源'
                    : (this.vodMovieFailures.length > 0 || this.webFailedSites.length > 0 ? '在线源暂时无法连接' : '暂无可用的在线播放源')))),
            this.webSucceededCount > 0 && !(this.webGroups.length > 0 && this.webRoutes.length === 0)
              ? '换关键词'
              : (this.vodMovieFailures.length > 0 || this.webFailedSites.length > 0 ? '重试' : '重新解析'),
            (): void => {
              if (this.webSucceededCount > 0 && !(this.webGroups.length > 0 && this.webRoutes.length === 0)) {
                this.openKeywordDialog();
              } else {
                if (this.hasStremioSources) void this.loadMovieVodStreams(true);
                void this.loadOnlineWebSources(true);
              }
            }
          )
        }.width('100%').constraintSize({ minHeight: 160 }).justifyContent(FlexAlign.Center)
      }
    }
    .width('100%')
    .padding({
      left: Tokens.space4,
      right: Tokens.space4,
      top: Tokens.space4,
      bottom: this.bottomInsetVp + Tokens.space6
    })
  }

  @Builder private onlineEpisodeCard(card: OnlineEpisodeCardModel) {
    Column({ space: Tokens.space1 }) {
      Text(card.label)
        .fontSize(Tokens.fontBody)
        .fontWeight(FontWeight.Bold)
        .fontColor(HERO_TEXT)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')

      if (card.title.length > 0) {
        Text(card.title)
          .fontSize(Tokens.fontCaption)
          .fontColor(HERO_TEXT_SECONDARY)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
      }

      Blank()

      Row({ space: 4 }) {
        if (card.sources.length > 0) {
          Text(`${card.sources.length} 个源`)
            .fontSize(11)
            .fontWeight(FontWeight.Medium)
            .fontColor(Tokens.accentOnDark)
            .backgroundColor(DETAIL_ACCENT_SOFT)
            .padding({ left: 6, right: 6, top: 2, bottom: 2 })
            .borderRadius(6)
            .maxLines(1)
            .flexShrink(0)
        } else {
          Text('暂无')
            .fontSize(11)
            .fontColor(HERO_TEXT_SECONDARY)
            .maxLines(1)
        }
      }.width('100%').alignItems(VerticalAlign.Center)
    }
    .width(148)
    .height(88)
    .padding(Tokens.space3)
    .backgroundColor(DETAIL_CARD_BG)
    .borderRadius(Tokens.radiusM)
    .alignItems(HorizontalAlign.Start)
    .focusable(true)
    .hoverEffect(HoverEffect.Highlight)
    .onClick((): void => { this.openOnlineEpisodeSheet(this.findOnlineEpisodeCard(card.key) ?? card); })
  }

  @Builder private episodesOnlineSection() {
    Column({ space: Tokens.space3 }) {
      Row({ space: Tokens.space2 }) {
        Text('在线选集')
          .fontSize(Tokens.fontTitle)
          .fontWeight(FontWeight.Bold)
          .fontColor(HERO_TEXT)
        if (this.metaLoading || this.webSearchLoading || this.webRoutesLoading) {
          LoadingProgress().width(16).height(16).color(Tokens.accentOnDark)
          if (this.webSearchProgressText.length > 0) {
            Text(this.webSearchProgressText)
              .fontSize(Tokens.fontCaption)
              .fontColor(HERO_TEXT_SECONDARY)
          }
        }
        Blank()
        Button('换关键词', { type: ButtonType.Capsule })
          .height(30)
          .padding({ left: 12, right: 12, top: 0, bottom: 0 })
          .fontSize(Tokens.fontCaption)
          .fontColor(HERO_TEXT)
          .backgroundColor(HERO_CHIP_BG)
          .onClick((): void => { this.openKeywordDialog(); })
        Button('刷新', { type: ButtonType.Capsule })
          .height(30)
          .padding({ left: 12, right: 12 })
          .fontSize(Tokens.fontCaption)
          .fontColor(HERO_TEXT)
          .backgroundColor(HERO_CHIP_BG)
          .onClick((): void => { void this.loadOnlineWebSources(true); })
      }
      .width('100%')
      .padding({ left: Tokens.space4, right: Tokens.space4 })
      .alignItems(VerticalAlign.Center)

      if (this.webPendingHttpRules.length > 0) {
        Column() {
          this.onlineHttpCapsules()
        }
        .width('100%')
        .padding({ left: Tokens.space4, right: Tokens.space4 })
      }

      if (this.work.category === 'tv' && this.availableSeasons.length > 1) {
        Scroll() {
          InteractiveSegmentBar({
            items: this.seasonBarItems(),
            selectedKey: `${this.selectedSeason}`,
            fitWidth: true,
            darkGlass: true,
            translucent: true,
            itemHeight: 32,
            itemPaddingH: 12,
            fontSize: Tokens.fontCaption,
            onSelect: (key: string): void => {
              const season: number = Number(key);
              if (Number.isInteger(season) && season > 0) {
                void this.switchSeason(season);
              }
            }
          })
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .width('100%')
        .padding({ left: Tokens.space4, right: Tokens.space4 })
      }

      if (this.onlineEpisodeCards.length > 0) {
        List({ space: Tokens.space2 }) {
          ForEach(this.onlineEpisodeCards, (card: OnlineEpisodeCardModel) => {
            ListItem() {
              OnlineEpisodeCardView({
                label: card.label,
                title: card.title,
                sourceCount: card.sources.length,
                onTap: (): void => { this.openOnlineEpisodeSheet(this.findOnlineEpisodeCard(card.key) ?? card); }
              })
            }
          }, (card: OnlineEpisodeCardModel): string => `online:${card.key}:${card.sources.length}:${card.title}`)
        }
        .listDirection(Axis.Horizontal)
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
        .width('100%')
        .height(96)
        .contentStartOffset(Tokens.space4)
        .contentEndOffset(Tokens.space4)
      } else if (this.metaLoading || this.webSearchLoading || this.webRoutesLoading) {
        Row({ space: Tokens.space2 }) {
          LoadingProgress().width(20).height(20).color(Tokens.accentOnDark)
          Text('正在加载在线选集…').fontSize(Tokens.fontCaption).fontColor(HERO_TEXT_SECONDARY)
        }.width('100%').constraintSize({ minHeight: 96 }).justifyContent(FlexAlign.Center)
      } else {
        Column() {
          this.darkEmptyState(
            $r('sys.symbol.play_circle_fill'),
            this.webPendingHttpRules.length > 0 && !this.hasStremioSources
              ? '请点击上方 HTTP 源胶囊确认连接'
              : (this.webGroups.length > 0 && this.webRoutes.length === 0
                ? '已搜到条目但暂无可用分集'
                : (this.webSucceededCount > 0
                  ? '未找到匹配条目，可换关键词重试'
                  : (this.webFailedSites.length > 0 ? '在线源暂时无法连接' : '暂无可在线解析的分集列表'))),
            this.webGroups.length > 0 && this.webRoutes.length === 0
              ? '重试'
              : (this.webSucceededCount > 0
                ? '换关键词'
                : (this.webFailedSites.length > 0 ? '重试' : '切换 BT')),
            (): void => {
              if (this.webGroups.length > 0 && this.webRoutes.length === 0) {
                void this.loadOnlineWebSources(true);
              } else if (this.webSucceededCount > 0) {
                this.openKeywordDialog();
              } else if (this.webFailedSites.length > 0) {
                void this.loadOnlineWebSources(true);
              } else {
                this.switchDetailMode('bt');
              }
            }
          )
        }.width('100%').constraintSize({ minHeight: 160 }).justifyContent(FlexAlign.Center)
      }
    }
    .width('100%')
    .padding({ top: Tokens.space4, bottom: this.bottomInsetVp + Tokens.space6 })
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      this.detailBackdrop()
      if (!this.hasPayload) {
        Column() {
          this.darkEmptyState(
            $r('sys.symbol.exclamationmark_triangle_fill'),
            '作品信息已失效',
            '返回',
            (): void => { this.getUIContext().getRouter().back(); }
          )
        }.width('100%').height('100%').justifyContent(FlexAlign.Center)
      } else {
        Scroll() {
          Column() {
            this.heroSection()
            if (this.hasOnlineVodSources) {
              Row() {
                InteractiveSegmentBar({
                  items: [{ key: 'online', label: '在线' }, { key: 'bt', label: 'BT' }],
                  selectedKey: this.detailMode,
                  fitWidth: true,
                  darkGlass: true,
                  translucent: true,
                  itemHeight: 32,
                  itemPaddingH: 18,
                  fontSize: Tokens.fontCaption,
                  onSelect: (key: string): void => {
                    this.switchDetailMode(key === 'online' ? 'online' : 'bt');
                  }
                })
              }
              .width('100%')
              .padding({ left: Tokens.space4, right: Tokens.space4, top: Tokens.space3 })
            }
            if (this.hasOnlineVodSources && this.detailMode === 'online') {
              if (this.work.category === 'movie') {
                this.movieOnlineSection()
              } else {
                this.episodesOnlineSection()
              }
            } else if (this.work.category === 'movie') {
              this.movieBtSection()
            } else {
              this.episodesSection()
            }
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }
        .width('100%')
        .height('100%')
        .scrollBar(BarState.Off)
        .align(Alignment.Top)
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
      }

      if (this.activeSniffRequest !== undefined && !this.onlineSheetOpen) {
        Column() {
          Row({ space: Tokens.space2 }) {
            LoadingProgress().width(18).height(18).color(Color.White)
            Text('正在解析播放地址…').fontSize(Tokens.fontCaption).fontColor(Color.White)
            Button('取消', { type: ButtonType.Capsule })
              .height(28)
              .padding({ left: 12, right: 12 })
              .fontSize(Tokens.fontCaption)
              .fontColor(Color.White)
              .backgroundColor('rgba(255,255,255,0.22)')
              .onClick((): void => { this.cancelActiveSniff(); })
          }
          .padding({ left: 16, right: 10, top: 8, bottom: 8 })
          .backgroundColor('#E0182030')
          .borderRadius(22)
        }
        .width('100%')
        .alignItems(HorizontalAlign.Center)
        .position({ bottom: this.bottomInsetVp + 24 })
        .hitTestBehavior(HitTestMode.Transparent)
      }

      ArkWebVideoSniffer({
        request: this.activeSniffRequest,
        onResolved: (reqId: string, res: VodSniffResult): void => {
          this.handleSniffResolved(reqId, res);
        },
        onError: (reqId: string, code: string): void => {
          this.handleSniffError(reqId, code);
        }
      })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(DETAIL_BG)
    .onAreaChange((_old: Area, area: Area): void => {
      const w: number = Number(area.width);
      if (Number.isFinite(w) && w > 0) this.pageWidthVp = w;
    })
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }
}

@Component
struct ObservedEpisodeBtItemRow {
  @ObjectLink row: BtMergedCardRow;
  onPlay: (item: BtMergedResourceItem) => void = () => {};
  onDownload: (item: BtMergedResourceItem) => void = () => {};

  build() {
    EpisodeBtItemRow({
      title: this.row.item.title,
      qualityChips: this.row.qualityChips,
      compactMeta: this.row.compactMeta,
      offerBadges: this.row.offerBadges,
      zeroSeeders: this.row.zeroSeeders,
      onPlay: (): void => this.onPlay(this.row.item),
      onDownload: (): void => this.onDownload(this.row.item)
    })
  }
}

@Component
struct MovieBtItemCard {
  @ObjectLink row: BtMergedCardRow;
  onPlay: (item: BtMergedResourceItem) => void = () => {};
  onDownload: (item: BtMergedResourceItem) => void = () => {};

  build() {
    Column({ space: Tokens.space2 }) {
      Text(this.row.item.title)
        .fontSize(Tokens.fontBody)
        .fontColor(HERO_TEXT)
        .fontWeight(FontWeight.Medium)
        .lineHeight(20)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
      if (this.row.qualityChips.length > 0) {
        Flex({ wrap: FlexWrap.Wrap }) {
          ForEach(this.row.qualityChips, (chip: string, index: number) => {
            Text(chip)
              .fontSize(10)
              .fontWeight(FontWeight.Medium)
              .fontColor(isHighlightQualityChip(chip) ? Tokens.accentOnDark : HERO_TEXT)
              .backgroundColor(isHighlightQualityChip(chip) ? DETAIL_ACCENT_SOFT : HERO_CHIP_BG)
              .padding({ left: 6, right: 6, top: 2, bottom: 2 })
              .margin({ right: Tokens.space1, bottom: 2 })
              .borderRadius(6)
              .maxLines(1)
          }, (chip: string, index: number): string => `${chip}:${index}`)
        }.width('100%')
      }
      Row({ space: Tokens.space2 }) {
        Column({ space: 2 }) {
          if (this.row.compactMeta.length > 0) {
            Text(this.row.compactMeta)
              .fontSize(Tokens.fontCaption)
              .fontColor(HERO_TEXT_SECONDARY)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          Flex({ wrap: FlexWrap.Wrap }) {
            ForEach(this.row.offerBadges, (offer: BtResourceOffer) => {
              Text(offer.sourceName)
                .fontSize(11)
                .fontWeight(FontWeight.Medium)
                .fontColor(offer.sourceId === 'dmhy' ? DMHY_BADGE_DARK_TEXT : Tokens.accentOnDark)
                .backgroundColor(offer.sourceId === 'dmhy' ? DMHY_BADGE_BG : DETAIL_ACCENT_SOFT)
                .padding({ left: 6, right: 6, top: 1, bottom: 1 })
                .margin({ right: Tokens.space1, top: 2 })
                .borderRadius(6)
                .maxLines(1)
            }, (offer: BtResourceOffer): string => `${offer.sourceId}|${offer.sourceName}`)
          }
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        Row({ space: Tokens.space1 }) {
          ImmersivePressSurface({
            bgColor: Tokens.accentFill,
            radius: ACTION_PILL_HEIGHT / 2,
            fixedHeight: ACTION_PILL_HEIGHT,
            minWidth: 58,
            minHeight: ACTION_PILL_HEIGHT,
            a11yLabel: '播放',
            onTap: (): void => this.onPlay(this.row.item)
          }) {
            Row({ space: 3 }) {
              SymbolGlyph($r('sys.symbol.play_fill')).fontSize(12).fontColor([Color.White])
              Text('播放').fontColor(Color.White).fontSize(Tokens.fontCaption).fontWeight(FontWeight.Medium)
            }.padding({ left: 12, right: 12 })
          }
          ImmersivePressSurface({
            bgColor: DETAIL_ACCENT_SOFT,
            radius: ACTION_PILL_HEIGHT / 2,
            fixedHeight: ACTION_PILL_HEIGHT,
            minWidth: 58,
            minHeight: ACTION_PILL_HEIGHT,
            a11yLabel: '下载',
            onTap: (): void => this.onDownload(this.row.item)
          }) {
            Row({ space: 3 }) {
              SymbolGlyph($r('sys.symbol.arrow_down_to_line')).fontSize(12).fontWeight(FontWeight.Bold).fontColor([Tokens.accentOnDark])
              Text('下载').fontColor(Tokens.accentOnDark).fontSize(Tokens.fontCaption).fontWeight(FontWeight.Medium)
            }.padding({ left: 12, right: 12 })
          }
        }
      }.width('100%').alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .padding(Tokens.space3)
    .backgroundColor(DETAIL_CARD_BG)
    .borderRadius(Tokens.radiusL)
    .alignItems(HorizontalAlign.Start)
    .opacity(this.row.zeroSeeders ? 0.68 : 1)
  }
}

@Component
struct EpisodeBtItemRow {
  @Prop title: string = '';
  @Prop qualityChips: Array<string> = [];
  @Prop compactMeta: string = '';
  @Prop offerBadges: Array<BtResourceOffer> = [];
  @Prop zeroSeeders: boolean = false;
  onPlay: () => void = () => {};
  onDownload: () => void = () => {};

  build() {
    Column({ space: 6 }) {
      Text(this.title)
        .fontSize(Tokens.fontBody)
        .fontColor(Tokens.text)
        .fontWeight(FontWeight.Medium)
        .lineHeight(19)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
      if (this.qualityChips.length > 0) {
        Flex({ wrap: FlexWrap.Wrap }) {
          ForEach(this.qualityChips, (chip: string) => {
            Text(chip)
              .fontSize(11)
              .fontColor(Tokens.textSecondary)
              .backgroundColor(Tokens.surface)
              .padding({ left: 6, right: 6, top: 1, bottom: 1 })
              .margin({ right: Tokens.space1, top: 2 })
              .borderRadius(6)
              .maxLines(1)
          }, (chip: string): string => chip)
        }
      }
      Row({ space: Tokens.space2 }) {
        Column({ space: 2 }) {
          if (this.compactMeta.length > 0) {
            Text(this.compactMeta)
              .fontSize(Tokens.fontCaption)
              .fontColor(Tokens.textSecondary)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          Flex({ wrap: FlexWrap.Wrap }) {
            ForEach(this.offerBadges, (offer: BtResourceOffer) => {
              Text(offer.sourceName)
                .fontSize(11)
                .fontWeight(FontWeight.Medium)
                .fontColor(offer.sourceId === 'dmhy' ? DMHY_BADGE_TEXT : Tokens.accent)
                .backgroundColor(offer.sourceId === 'dmhy' ? DMHY_BADGE_BG : Tokens.accentSoft)
                .padding({ left: 6, right: 6, top: 1, bottom: 1 })
                .margin({ right: Tokens.space1, top: 2 })
                .borderRadius(6)
                .maxLines(1)
            }, (offer: BtResourceOffer): string => `${offer.sourceId}|${offer.sourceName}`)
          }
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        Row({ space: Tokens.space1 }) {
          ImmersivePressSurface({
            bgColor: Tokens.accentFill,
            radius: ACTION_PILL_HEIGHT / 2,
            fixedHeight: ACTION_PILL_HEIGHT,
            minWidth: 56,
            minHeight: ACTION_PILL_HEIGHT,
            a11yLabel: '播放',
            onTap: (): void => this.onPlay()
          }) {
            Row({ space: 3 }) {
              SymbolGlyph($r('sys.symbol.play_fill')).fontSize(12).fontColor([Color.White])
              Text('播放').fontSize(Tokens.fontCaption).fontWeight(FontWeight.Medium).fontColor(Color.White)
            }.padding({ left: 10, right: 10 })
          }
          ImmersivePressSurface({
            bgColor: Tokens.accentSoft,
            radius: ACTION_PILL_HEIGHT / 2,
            fixedHeight: ACTION_PILL_HEIGHT,
            minWidth: 56,
            minHeight: ACTION_PILL_HEIGHT,
            a11yLabel: '下载',
            onTap: (): void => this.onDownload()
          }) {
            Row({ space: 3 }) {
              SymbolGlyph($r('sys.symbol.arrow_down_to_line')).fontSize(12).fontWeight(FontWeight.Bold).fontColor([Tokens.accent])
              Text('下载').fontSize(Tokens.fontCaption).fontWeight(FontWeight.Medium).fontColor(Tokens.accent)
            }.padding({ left: 10, right: 10 })
          }
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .padding(Tokens.space3)
    .backgroundColor(Tokens.card)
    .borderRadius(Tokens.radiusM)
    .alignItems(HorizontalAlign.Start)
    .opacity(this.zeroSeeders ? 0.68 : 1)
  }
}

@Component
struct EpisodeBtSubgroupSection {
  @Prop label: string = '';
  @Prop items: Array<BtMergedResourceItem> = [];
  onPlay: (item: BtMergedResourceItem) => void = () => {};
  onDownload: (item: BtMergedResourceItem) => void = () => {};

  build() {
    Column({ space: Tokens.space2 }) {
      Row({ space: Tokens.space1 }) {
        Text(this.label)
          .fontSize(Tokens.fontCaption)
          .fontWeight(FontWeight.Bold)
          .fontColor(Tokens.text)
        Text(`${this.items.length}`)
          .fontSize(11)
          .fontColor(Tokens.textSecondary)
      }
      .width('100%')
      .padding({ left: 2, top: 4 })
      ForEach(this.items, (item: BtMergedResourceItem) => {
        EpisodeBtItemRow({
          title: item.title,
          qualityChips: formatBtQualityTagChips(item.qualityTags),
          compactMeta: formatBtCompactMeta(item),
          offerBadges: uniqueOfferBadges(item.offers),
          zeroSeeders: item.seeders === 0,
          onPlay: (): void => this.onPlay(item),
          onDownload: (): void => this.onDownload(item)
        })
      }, (item: BtMergedResourceItem): string => item.key)
    }.width('100%')
  }
}

@Component
struct OnlineEpisodeSourceRow {
  @Prop sourceName: string = '';
  @Prop sourceKind: string = '';
  @Prop candidateCount: number = 0;
  @Prop resolution: string = '';
  @Prop hasDirectStream: boolean = false;
  @Prop workTitle: string = '';
  @Prop showWorkTitle: boolean = false;
  @Prop isResolving: boolean = false;
  @Prop resolvingText: string = '';
  @Prop failedReason: string = '';
  onTap: () => void = () => {};

  build() {
    Row({ space: Tokens.space3 }) {
      Column({ space: 4 }) {
        Row({ space: Tokens.space1 }) {
          Text(this.sourceName)
            .fontSize(Tokens.fontBody)
            .fontWeight(FontWeight.Medium)
            .fontColor(Tokens.text)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .flexShrink(1)
          if (this.sourceKind === 'stremio-http') {
            Text('Stremio')
              .fontSize(11)
              .fontWeight(FontWeight.Medium)
              .fontColor(Tokens.accent)
              .backgroundColor(Tokens.accentSoft)
              .padding({ left: 6, right: 6, top: 1, bottom: 1 })
              .borderRadius(6)
              .maxLines(1)
              .flexShrink(0)
          } else {
            if (this.resolution.length > 0) {
              Text(this.resolution)
                .fontSize(11)
                .fontWeight(FontWeight.Medium)
                .fontColor(Tokens.accent)
                .backgroundColor(Tokens.accentSoft)
                .padding({ left: 6, right: 6, top: 1, bottom: 1 })
                .borderRadius(6)
                .maxLines(1)
                .flexShrink(0)
            }
            if (this.hasDirectStream) {
              Text('直链')
                .fontSize(11)
                .fontColor(Tokens.textSecondary)
                .backgroundColor(Tokens.surface)
                .padding({ left: 6, right: 6, top: 1, bottom: 1 })
                .borderRadius(6)
                .maxLines(1)
                .flexShrink(0)
            }
            if (this.candidateCount > 1) {
              Text(`${this.candidateCount} 线路`)
                .fontSize(11)
                .fontColor(Tokens.textSecondary)
                .backgroundColor(Tokens.surface)
                .padding({ left: 6, right: 6, top: 1, bottom: 1 })
                .borderRadius(6)
                .maxLines(1)
                .flexShrink(0)
            }
          }
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        if (this.showWorkTitle) {
          Text(this.workTitle)
            .fontSize(Tokens.fontCaption)
            .fontColor(Tokens.textSecondary)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }

        if (!this.isResolving && this.failedReason.length > 0) {
          Row({ space: 4 }) {
            SymbolGlyph($r('sys.symbol.exclamationmark_triangle_fill'))
              .fontSize(12)
              .fontColor([Tokens.danger])
            Text(this.failedReason)
              .fontSize(Tokens.fontCaption)
              .fontColor(Tokens.danger)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }.width('100%').alignItems(VerticalAlign.Center)
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      ImmersivePressSurface({
        bgColor: this.failedReason.length > 0 && !this.isResolving
          ? Tokens.accentSoft
          : Tokens.accentFill,
        radius: 18,
        fixedHeight: 36,
        minWidth: 68,
        minHeight: 36,
        a11yLabel: this.failedReason.length > 0 ? '重试' : '播放',
        onTap: (): void => this.onTap()
      }) {
        Row({ space: 4 }) {
          if (this.isResolving) {
            LoadingProgress().width(12).height(12).color(Color.White)
            Text(this.resolvingText)
              .fontSize(Tokens.fontCaption)
              .fontWeight(FontWeight.Medium)
              .fontColor(Color.White)
          } else if (this.failedReason.length > 0) {
            Text('重试')
              .fontSize(Tokens.fontCaption)
              .fontWeight(FontWeight.Medium)
              .fontColor(Tokens.accent)
          } else {
            SymbolGlyph($r('sys.symbol.play_fill')).fontSize(12).fontColor([Color.White])
            Text('播放')
              .fontSize(Tokens.fontCaption)
              .fontWeight(FontWeight.Medium)
              .fontColor(Color.White)
          }
        }.padding({ left: 12, right: 12 })
      }
    }
    .width('100%')
    .padding({ left: 16, right: 12, top: 12, bottom: 12 })
    .backgroundColor(Tokens.card)
    .borderRadius(Tokens.radiusL)
    .alignItems(VerticalAlign.Center)
    .onClick((): void => this.onTap())
  }
}

@Component
struct MovieOnlineSourceRow {
  @Prop sourceName: string = '';
  @Prop candidateCount: number = 0;
  @Prop resolution: string = '';
  @Prop hasDirectStream: boolean = false;
  @Prop workTitle: string = '';
  @Prop isOpening: boolean = false;
  @Prop openingText: string = '';
  onTap: () => void = () => {};

  build() {
    Row({ space: Tokens.space3 }) {
      Column({ space: 4 }) {
        Row({ space: Tokens.space1 }) {
          Text(this.sourceName)
            .fontSize(Tokens.fontBody)
            .fontWeight(FontWeight.Bold)
            .fontColor(HERO_TEXT)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .flexShrink(1)
          if (this.resolution.length > 0) {
            Text(this.resolution)
              .fontSize(11)
              .fontWeight(FontWeight.Medium)
              .fontColor(Tokens.accentOnDark)
              .backgroundColor(DETAIL_ACCENT_SOFT)
              .padding({ left: 6, right: 6, top: 2, bottom: 2 })
              .borderRadius(6)
              .maxLines(1)
              .flexShrink(0)
          }
          if (this.hasDirectStream) {
            Text('直链')
              .fontSize(11)
              .fontColor(HERO_TEXT_SECONDARY)
              .backgroundColor(HERO_CHIP_BG)
              .padding({ left: 6, right: 6, top: 2, bottom: 2 })
              .borderRadius(6)
              .maxLines(1)
              .flexShrink(0)
          }
          if (this.candidateCount > 1) {
            Text(`${this.candidateCount} 条线路`)
              .fontSize(11)
              .fontColor(HERO_TEXT_SECONDARY)
              .backgroundColor(HERO_CHIP_BG)
              .padding({ left: 6, right: 6, top: 2, bottom: 2 })
              .borderRadius(6)
              .maxLines(1)
              .flexShrink(0)
          }
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
        if (this.workTitle.length > 0) {
          Text(this.workTitle)
            .fontSize(Tokens.fontCaption)
            .fontColor(HERO_TEXT_SECONDARY)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      ImmersivePressSurface({
        bgColor: Tokens.accentFill,
        radius: ACTION_PILL_HEIGHT / 2,
        fixedHeight: ACTION_PILL_HEIGHT,
        minWidth: 68,
        minHeight: ACTION_PILL_HEIGHT,
        a11yLabel: '播放',
        onTap: (): void => this.onTap()
      }) {
        Row({ space: 4 }) {
          if (this.isOpening) {
            LoadingProgress().width(12).height(12).color(Color.White)
            Text(this.openingText)
              .fontSize(Tokens.fontCaption)
              .fontWeight(FontWeight.Medium)
              .fontColor(Color.White)
          } else {
            SymbolGlyph($r('sys.symbol.play_fill')).fontSize(12).fontColor([Color.White])
            Text('播放')
              .fontSize(Tokens.fontCaption)
              .fontWeight(FontWeight.Medium)
              .fontColor(Color.White)
          }
        }.padding({ left: 12, right: 12 })
      }
    }
    .width('100%')
    .padding(Tokens.space3)
    .backgroundColor(DETAIL_CARD_BG)
    .borderRadius(Tokens.radiusM)
    .alignItems(VerticalAlign.Center)
  }
}

@Component
struct AggregateEpisodeCardView {
  @Prop label: string = '';
  @Prop title: string = '';
  @Prop ownedCount: number = 0;
  @Prop btCount: number = 0;
  onTap: () => void = () => {};

  build() {
    Column({ space: Tokens.space1 }) {
      Text(this.label)
        .fontSize(Tokens.fontBody)
        .fontWeight(FontWeight.Bold)
        .fontColor(HERO_TEXT)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')

      if (this.title.length > 0) {
        Text(this.title)
          .fontSize(Tokens.fontCaption)
          .fontColor(HERO_TEXT_SECONDARY)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
      }

      Blank()

      Row({ space: 4 }) {
        if (this.ownedCount > 0) {
          Text('已有')
            .fontSize(11)
            .fontWeight(FontWeight.Medium)
            .fontColor(Tokens.accentOnDark)
            .backgroundColor(DETAIL_ACCENT_SOFT)
            .padding({ left: 6, right: 6, top: 2, bottom: 2 })
            .borderRadius(6)
            .maxLines(1)
            .flexShrink(0)
        }
        if (this.btCount > 0) {
          Text(`${this.btCount} 个源`)
            .fontSize(11)
            .fontColor(HERO_TEXT_SECONDARY)
            .backgroundColor(HERO_CHIP_BG)
            .padding({ left: 6, right: 6, top: 2, bottom: 2 })
            .borderRadius(6)
            .maxLines(1)
            .flexShrink(0)
        }
        if (this.ownedCount === 0 && this.btCount === 0) {
          Text('暂无')
            .fontSize(11)
            .fontColor(HERO_TEXT_SECONDARY)
            .maxLines(1)
        }
      }.width('100%').alignItems(VerticalAlign.Center)
    }
    .width(148)
    .height(88)
    .padding(Tokens.space3)
    .backgroundColor(DETAIL_CARD_BG)
    .borderRadius(Tokens.radiusM)
    .alignItems(HorizontalAlign.Start)
    .focusable(true)
    .hoverEffect(HoverEffect.Highlight)
    .onClick((): void => this.onTap())
  }
}

@Component
struct OnlineEpisodeCardView {
  @Prop label: string = '';
  @Prop title: string = '';
  @Prop sourceCount: number = 0;
  onTap: () => void = () => {};

  build() {
    Column({ space: Tokens.space1 }) {
      Text(this.label)
        .fontSize(Tokens.fontBody)
        .fontWeight(FontWeight.Bold)
        .fontColor(HERO_TEXT)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')

      if (this.title.length > 0) {
        Text(this.title)
          .fontSize(Tokens.fontCaption)
          .fontColor(HERO_TEXT_SECONDARY)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
      }

      Blank()

      Row({ space: 4 }) {
        if (this.sourceCount > 0) {
          Text(`${this.sourceCount} 个源`)
            .fontSize(11)
            .fontWeight(FontWeight.Medium)
            .fontColor(Tokens.accentOnDark)
            .backgroundColor(DETAIL_ACCENT_SOFT)
            .padding({ left: 6, right: 6, top: 2, bottom: 2 })
            .borderRadius(6)
            .maxLines(1)
            .flexShrink(0)
        } else {
          Text('暂无')
            .fontSize(11)
            .fontColor(HERO_TEXT_SECONDARY)
            .maxLines(1)
        }
      }.width('100%').alignItems(VerticalAlign.Center)
    }
    .width(148)
    .height(88)
    .padding(Tokens.space3)
    .backgroundColor(DETAIL_CARD_BG)
    .borderRadius(Tokens.radiusM)
    .alignItems(HorizontalAlign.Start)
    .focusable(true)
    .hoverEffect(HoverEffect.Highlight)
    .onClick((): void => this.onTap())
  }
}
