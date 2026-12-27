import { UIUtils } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { fileUri } from '@kit.CoreFileKit';
import torrentNapi from 'libxplayer_torrent.so';
import type { TorrentFileInfo, TorrentMetadata } from 'libxplayer_torrent.so';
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
import { pushBtPlayback } from '../components/home/HomePlayback';
import { DEFAULT_PREFERENCES, AppPreferences } from '../data/PreferencesModel';
import { SavedLocalFolder } from '../data/LocalFolderModel';
import { formatSize } from '../data/MediaInfoModel';
import { loadTmdbKey, peekTmdbKey } from '../data/TmdbKey';
import { ensureWatchMarksLoaded, peekWatchMark, toggleWatchMark } from '../data/WatchMarkStore';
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
import { fetchBangumiEpisodes, fetchBangumiPoster, fetchBangumiSubjectDetail } from '../media/BangumiClient';
import { BangumiEpisodeItem, BangumiSubjectDetail } from '../media/BangumiModel';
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
import { BtEndpoints, BtSearchContext, BtSearchResult, BtSourceService } from '../media/BtSourceService';
import { BtSourceRule } from '../media/BtSubscriptionModel';
import { BtSourceInput, BtStreamPlayback, BtStreamSession, formatBtErrorMessage } from '../media/BtStreamSession';
import { matchBtSelectedFiles, sanitizeTorrentFileName } from '../media/BtStreamModel';
import { displayNameFromUri, LocalFolderRepository, PickedLocalFolder } from '../media/LocalFolderRepository';
import { MikanClient } from '../media/MikanClient';
import { setPlaybackSubtitleHint } from '../media/PlaybackSubtitleHints';
import { TmdbClient, TmdbEndpoints } from '../media/TmdbClient';
import { TmdbDetailInfo, TmdbEpisodeInfo } from '../media/TmdbDetailModel';
import { DEFAULT_TMDB_API_BASE, DEFAULT_TMDB_IMAGE_BASE } from '../media/TmdbModel';
import { DEFAULT_DMHY_BASE_URL, DEFAULT_MIKAN_BASE_URL, DEFAULT_TRACKER_LIST_URL } from '../media/TrackerListModel';
import { WATCH_MARK_STORAGE_VERSION_KEY, WatchMarkStatus } from '../media/WatchMarkModel';
import { Tokens } from '../theme/Tokens';

const DETAIL_BG: string = '#0B0F17';
const DETAIL_CARD_BG: string = 'rgba(255,255,255,0.08)';
const DETAIL_ACCENT_SOFT: string = '#2E4F8CFF';
const HERO_TEXT: string = '#F3F5F9';
const HERO_TEXT_SECONDARY: string = '#A3AEC2';
const HERO_CHIP_BG: string = '#26FFFFFF';
const ACTION_PILL_HEIGHT: number = 36;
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
            Button(kw, { type: ButtonType.Capsule })
              .height(34)
              .padding({ left: 12, right: 12 })
              .fontSize(Tokens.fontCaption)
              .fontWeight(this.activeKeyword === kw ? FontWeight.Bold : FontWeight.Normal)
              .fontColor(this.activeKeyword === kw ? Tokens.accent : Tokens.text)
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
  @State private stremioLoading: boolean = false;
  @State private stremioFailures: Array<string> = [];
  private alive: boolean = false;
  private cachedFilteredRef: Array<BtMergedResourceItem> | undefined = undefined;
  private cachedFilteredKey: string = '';
  private cachedFilteredList: Array<BtMergedResourceItem> = [];
  private cachedTagCountRef: Array<BtMergedResourceItem> | undefined = undefined;
  private cachedTagCountSeeded: boolean = false;
  private cachedTagCounts: Map<string, number> = new Map<string, number>();

  aboutToAppear(): void {
    this.alive = true;
    this.sortMode = this.initialSortMode;
    this.displayBtItems = this.btItems.slice();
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
  }

  private subgroupSections(): Array<BtGroupedSection<BtMergedResourceItem>> {
    return groupBtItemsByMode(this.filteredSortedItems(), 'subgroup');
  }

  @Builder private sortMenu() {
    Menu() {
      ForEach(BT_SORT_OPTIONS, (opt: BtSortOptionItem) => {
        MenuItem({ content: opt.menuLabel })
          .selected(this.sortMode === opt.key)
          .selectIcon(true)
          .onClick((): void => {
            this.sortMode = opt.key;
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
            .onClick((): void => { this.tagFilter = parseTagFilter(opt.key); })
        }, (opt: BtOptionItem): string => `ef:${opt.key}:${this.tagFilter === opt.key ? '1' : '0'}:${this.onlySeeded ? '1' : '0'}:${this.tagCount(opt.key)}`)
        if (hasSeededAndDeadMix(this.displayBtItems)) {
          Button('仅看有种', { type: ButtonType.Capsule, stateEffect: false })
            .height(28)
            .padding({ left: 10, right: 10 })
            .fontSize(Tokens.fontCaption)
            .fontWeight(this.onlySeeded ? FontWeight.Medium : FontWeight.Normal)
            .fontColor(this.onlySeeded ? Tokens.accent : Tokens.textSecondary)
            .backgroundColor(this.onlySeeded ? Tokens.accentSoft : Tokens.card)
            .onClick((): void => { this.onlySeeded = !this.onlySeeded; })
        }
        if (this.isAnime()) {
          Button('按字幕组', { type: ButtonType.Capsule, stateEffect: false })
            .height(28)
            .padding({ left: 10, right: 10 })
            .fontSize(Tokens.fontCaption)
            .fontWeight(this.groupBySubgroup ? FontWeight.Medium : FontWeight.Normal)
            .fontColor(this.groupBySubgroup ? Tokens.accent : Tokens.textSecondary)
            .backgroundColor(this.groupBySubgroup ? Tokens.accentSoft : Tokens.card)
            .onClick((): void => { this.groupBySubgroup = !this.groupBySubgroup; })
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
              SymbolGlyph($r('sys.symbol.arrow_down_to_line_circle_fill')).fontSize(12).fontColor([Tokens.accent])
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
          .padding({ left: 10, right: 10 })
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
          Text(this.displayBtItems.length > 0 ? `BT 资源 · ${this.filteredSortedItems().length}` : 'BT 资源')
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

        if (this.filteredSortedItems().length > 0) {
          if (this.isAnime() && this.groupBySubgroup) {
            ForEach(this.subgroupSections(), (section: BtGroupedSection<BtMergedResourceItem>) => {
              Column({ space: Tokens.space2 }) {
                Row({ space: Tokens.space1 }) {
                  Text(section.label)
                    .fontSize(Tokens.fontCaption)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(Tokens.text)
                  Text(`${section.items.length}`)
                    .fontSize(11)
                    .fontColor(Tokens.textSecondary)
                }
                .width('100%')
                .padding({ left: 2, top: 4 })
                ForEach(section.items, (item: BtMergedResourceItem) => {
                  this.btItemRow(item)
                }, (item: BtMergedResourceItem): string => `${item.key}:${item.offers.length}:${item.fileIdx ?? -1}`)
              }.width('100%')
            }, (section: BtGroupedSection<BtMergedResourceItem>): string => `${section.key}:${section.items.length}`)
          } else {
            ForEach(this.filteredSortedItems(), (item: BtMergedResourceItem) => {
              this.btItemRow(item)
            }, (item: BtMergedResourceItem): string => `${item.key}:${item.offers.length}:${item.fileIdx ?? -1}`)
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
      maxPanelWidth: 560,
      onClose: (): void => this.controller.close()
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

  @State private episodeCards: Array<AggregateEpisodeCardModel<BtMergedResourceItem>> = [];

  private token: string = '';
  private payload: AggregateDetailPayload | undefined = undefined;
  private settings: AppPreferences = DEFAULT_PREFERENCES;
  private tmdbClient: TmdbClient | undefined = undefined;
  private alive: boolean = false;
  private queryId: number = 0;
  private metaQueryId: number = 0;
  private resolvedYear: number | undefined = undefined;
  private resolvedOriginalTitle: string | undefined = undefined;
  private resolvedEnglishTitle: string = '';
  private userSelectedKeyword: boolean = false;
  private imdbRefetchDone: boolean = false;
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
  private keywordDialog: CustomDialogController | undefined = undefined;
  private filesDialog: CustomDialogController | undefined = undefined;
  private bufferDialog: CustomDialogController | undefined = undefined;
  private targetDialog: CustomDialogController | undefined = undefined;
  private initSessionTimer: number = -1;
  private batchFlushTimer: number = -1;
  private pendingBatchResult: BtSearchResult | undefined = undefined;
  private pendingBatchDone: boolean = false;
  private cachedMovieRef: Array<BtMergedResourceItem> | undefined = undefined;
  private cachedMovieKey: string = '';
  private cachedMovieList: Array<BtMergedResourceItem> = [];
  private cachedTagCountRef: Array<BtMergedResourceItem> | undefined = undefined;
  private cachedTagCountSeeded: boolean = false;
  private cachedTagCounts: Map<string, number> = new Map<string, number>();
  private readonly localFolders: LocalFolderRepository = new LocalFolderRepository();

  aboutToAppear(): void {
    this.alive = true;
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

    void this.resolvePosterIfNeeded(loaded.work);
    void this.loadOwnedSources(loaded.work, loaded.snapshot);
    void this.loadMetadataAndEpisodes(loaded.work);
    void this.queryBt();
  }

  aboutToDisappear(): void {
    this.alive = false;
    if (this.initSessionTimer >= 0) {
      clearTimeout(this.initSessionTimer);
      this.initSessionTimer = -1;
    }
    this.clearPendingBatch();
    this.queryId += 1;
    this.metaQueryId += 1;
    this.episodeSheetDialog?.close();
    this.keywordDialog?.close();
    this.filesDialog?.close();
    this.bufferDialog?.close();
    this.targetDialog?.close();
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

  private applyResolvedTmdbDetail(detail: TmdbDetailInfo, reqId: number): boolean {
    if (!this.alive || this.metaQueryId !== reqId) return false;
    if (this.overviewText.length === 0 && detail.overview.length > 0) {
      this.overviewText = detail.overview;
    }
    if (this.resolvedYear === undefined && detail.year !== undefined) {
      this.resolvedYear = detail.year;
    }
    if ((this.resolvedOriginalTitle === undefined || this.resolvedOriginalTitle.trim().length === 0) &&
      detail.originalTitle !== undefined && detail.originalTitle.trim().length > 0) {
      this.resolvedOriginalTitle = detail.originalTitle.trim();
    }
    if (this.resolvedImdbId.length === 0 && detail.imdbId !== undefined && isValidImdbId(detail.imdbId)) {
      this.resolvedImdbId = detail.imdbId.trim();
      if (!this.imdbRefetchDone) {
        this.imdbRefetchDone = true;
        return true;
      }
    }
    return false;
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

  private async resolvePosterIfNeeded(work: DiscoveryWorkItem): Promise<void> {
    if (work.posterUrl !== undefined && work.posterUrl.length > 0) {
      const path: string | undefined = await fetchBangumiPoster(work.posterUrl, this.context().cacheDir)
        .catch((): undefined => undefined);
      if (this.alive && path !== undefined && path.length > 0) {
        this.posterFile = path;
      }
      return;
    }
    if (work.tmdbPosterPath === undefined || work.tmdbPosterPath.length === 0) return;
    const client: TmdbClient | undefined = await this.ensureTmdbClient();
    if (client === undefined || !this.alive) return;
    const path: string | undefined = await client.poster(work.tmdbPosterPath).catch((): undefined => undefined);
    if (this.alive && path !== undefined && path.length > 0) {
      this.posterFile = path;
    }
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
        if (client === undefined || !this.alive || this.metaQueryId !== reqId) return;
        const detail: TmdbDetailInfo | undefined = await client.detail('movie', work.tmdbId);
        if (!this.alive || this.metaQueryId !== reqId) return;
        let needRefetch: boolean = false;
        if (detail !== undefined) {
          needRefetch = this.applyResolvedTmdbDetail(detail, reqId);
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
        // Silent degradation when TMDB detail lookup fails.
      } finally {
        if (this.alive && this.metaQueryId === reqId) this.metaLoading = false;
      }
      return;
    }

    if (work.category === 'tv' && work.tmdbId !== undefined) {
      const reqId: number = ++this.metaQueryId;
      this.metaLoading = true;
      try {
        const client: TmdbClient | undefined = await this.ensureTmdbClient();
        if (client === undefined || !this.alive || this.metaQueryId !== reqId) return;
        const detail: TmdbDetailInfo | undefined = await client.detail('tv', work.tmdbId);
        if (!this.alive || this.metaQueryId !== reqId) return;
        let needRefetch: boolean = false;
        if (detail !== undefined) {
          needRefetch = this.applyResolvedTmdbDetail(detail, reqId);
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
        // leave metaEpisodes empty
      } finally {
        if (this.alive && this.metaQueryId === reqId) this.metaLoading = false;
      }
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
      const detail: BangumiSubjectDetail | undefined = await fetchBangumiSubjectDetail(work.bangumiId);
      if (!this.alive || detail === undefined) return;
      if (this.overviewText.length === 0 && detail.summary.trim().length > 0) {
        this.overviewText = detail.summary.trim();
      }
      if (detail.aliases.length > 0) {
        const enriched: DiscoveryWorkItem = {
          key: work.key,
          category: work.category,
          title: work.title,
          originalTitle: work.originalTitle,
          aliases: detail.aliases,
          year: work.year,
          posterUrl: work.posterUrl,
          tmdbPosterPath: work.tmdbPosterPath,
          rating: work.rating ?? detail.rating,
          overview: this.overviewText.length > 0 ? this.overviewText : work.overview,
          tmdbId: work.tmdbId,
          bangumiId: work.bangumiId,
          weekday: work.weekday
        };
        this.work = enriched;
        this.keywords = buildBtSearchKeywords(enriched);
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
    if (cleaned === this.activeKeyword && !this.btLoading && this.failures.length === 0) return;
    this.activeKeyword = cleaned;
    void this.queryBt();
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

  private clearMovieFilters(): void {
    this.btTagFilter = 'all';
    this.onlySeeded = false;
  }

  @Builder private movieSortMenu() {
    Menu() {
      ForEach(BT_SORT_OPTIONS, (opt: BtSortOptionItem) => {
        MenuItem({ content: opt.menuLabel })
          .selected(this.btSortMode === opt.key)
          .selectIcon(true)
          .onClick((): void => {
            this.btSortMode = opt.key;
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

      Row({ space: Tokens.space4 }) {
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
        .width(this.isNarrow() ? 104 : 132)
        .aspectRatio(2 / 3)
        .backgroundColor('#1A2232')
        .borderRadius(Tokens.radiusM)
        .clip(true)
        .flexShrink(0)

        Column({ space: Tokens.space2 }) {
          Text(this.work.title)
            .fontSize(this.isNarrow() ? 20 : 24)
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
          Flex({ wrap: FlexWrap.Wrap }) {
            Text(categoryLabel(this.work.category))
              .fontSize(Tokens.fontCaption).fontColor(HERO_TEXT).padding({ left: 8, right: 8, top: 3, bottom: 3 })
              .backgroundColor(HERO_CHIP_BG).borderRadius(Tokens.radiusS).margin({ right: Tokens.space2, bottom: Tokens.space1 })
            if (this.work.year !== undefined) {
              Text(`${this.work.year}`)
                .fontSize(Tokens.fontCaption).fontColor(HERO_TEXT).padding({ left: 8, right: 8, top: 3, bottom: 3 })
                .backgroundColor(HERO_CHIP_BG).borderRadius(Tokens.radiusS).margin({ right: Tokens.space2, bottom: Tokens.space1 })
            }
            if (this.work.rating !== undefined && this.work.rating > 0) {
              Text(`${this.work.rating.toFixed(1)} 分`)
                .fontSize(Tokens.fontCaption).fontColor('#FFD166').fontWeight(FontWeight.Medium)
                .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                .backgroundColor('#2EFFD166').borderRadius(Tokens.radiusS).margin({ right: Tokens.space2, bottom: Tokens.space1 })
            }
          }.width('100%')
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .alignItems(VerticalAlign.Bottom)

      if (this.overviewText.length > 0) {
        Text(this.overviewText)
          .fontSize(Tokens.fontBody)
          .fontColor(HERO_TEXT_SECONDARY)
          .lineHeight(21)
          .maxLines(this.overviewExpanded ? 40 : 3)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
          .onClick((): void => { this.overviewExpanded = !this.overviewExpanded; })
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
          .padding({ left: 12, right: 12 })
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
            SymbolGlyph($r('sys.symbol.exclamationmark_triangle_fill')).fontSize(13).fontColor([Tokens.danger])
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
              this.episodeCard(card)
            }
          }, (card: AggregateEpisodeCardModel<BtMergedResourceItem>): string =>
            `${card.key}:${card.ownedFiles.length}:${card.btItems.length}:${this.selectedSeason}`)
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
              SymbolGlyph($r('sys.symbol.arrow_down_to_line_circle_fill')).fontSize(12).fontColor([Tokens.accentOnDark])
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
        Text(this.mergedBtItems.length > 0 ? `BT 资源 · ${this.movieFilteredSortedItems().length}` : 'BT 资源')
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
          .padding({ left: 12, right: 12 })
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
              .onClick((): void => { this.btTagFilter = parseTagFilter(opt.key); })
          }, (opt: BtOptionItem): string => `mf:${opt.key}:${this.btTagFilter === opt.key ? '1' : '0'}:${this.onlySeeded ? '1' : '0'}:${this.movieTagCount(opt.key)}`)
          if (hasSeededAndDeadMix(this.mergedBtItems)) {
            Button('仅看有种', { type: ButtonType.Capsule, stateEffect: false })
              .height(30)
              .padding({ left: 11, right: 11 })
              .fontSize(Tokens.fontCaption)
              .fontWeight(this.onlySeeded ? FontWeight.Medium : FontWeight.Normal)
              .fontColor(this.onlySeeded ? Tokens.accentOnDark : HERO_TEXT_SECONDARY)
              .backgroundColor(this.onlySeeded ? DETAIL_ACCENT_SOFT : DETAIL_CARD_BG)
              .onClick((): void => { this.onlySeeded = !this.onlySeeded; })
          }
        }
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .align(Alignment.Start)
      .width('100%')

      if (this.failures.length > 0 && !this.btLoading) {
        Row({ space: Tokens.space2 }) {
          SymbolGlyph($r('sys.symbol.exclamationmark_triangle_fill')).fontSize(13).fontColor([Tokens.danger])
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

      if (this.movieFilteredSortedItems().length > 0) {
        ForEach(this.movieFilteredSortedItems(), (item: BtMergedResourceItem) => {
          this.movieBtCard(item)
        }, (item: BtMergedResourceItem): string => `${item.key}:${item.offers.length}:${item.fileIdx ?? -1}`)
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
            if (this.work.category === 'movie') {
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
