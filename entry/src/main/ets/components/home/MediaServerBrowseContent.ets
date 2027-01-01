import { fileUri } from '@kit.CoreFileKit';
import { SymbolGlyphModifier } from '@kit.ArkUI';
import { MaterialLevelOption } from '../../data/PreferencesModel';
import { SavedServer } from '../../data/ServerModel';
import { MediaLibraryIndex, MediaServerViewStackItem, MediaServerViewState } from '../../data/MediaLibraryIndex';
import { MediaServerItem, MediaServerLibrary } from '../../media/MediaServerCore';
import {
  MediaServerBrowser,
  MediaServerListItemsResult,
  MediaServerOpenResult,
  MediaServerSortOption,
  MediaServerStackLevel,
  defaultMediaServerSortAscending,
  isMediaServerAuthError
} from '../../media/MediaServerBrowser';
import { Motion } from '../../theme/Motion';
import { Tokens } from '../../theme/Tokens';
import { EmptyState } from '../EmptyState';
import { GlassSurface, immersiveMenuMaterial, TouchLightButton } from '../GlassSurface';
import { TouchFeedback } from '../TouchFeedback';
import { HeaderTitleBar } from './HeaderTitleBar';
import { initialWidthVp } from './HomeEntries';

const HEADER_VP: number = 52;
const SEARCH_VP: number = 220;
const PAGE_SIZE: number = 60;
const SEARCH_DEBOUNCE_MS: number = 300;
const SKELETON_COUNT: number = 8;

type BrowseStatus = 'loading' | 'ready' | 'needs-password' | 'error';

const DEFAULT_SERVER: SavedServer = {
  id: '',
  name: '',
  protocol: 'jellyfin',
  scheme: 'https',
  host: '',
  path: '/',
  username: '',
  authType: 'basic'
};

interface SortChoice {
  readonly key: MediaServerSortOption;
  readonly label: string;
}

const SORT_CHOICES: ReadonlyArray<SortChoice> = [
  { key: 'name', label: '名称' },
  { key: 'dateAdded', label: '最近添加' },
  { key: 'premiereDate', label: '上映日期' },
  { key: 'rating', label: '评分' }
];

function mediaServerItemBadge(item: MediaServerItem): string | undefined {
  if (item.type === 'BoxSet') return '合集';
  if (item.type === 'Folder') return '文件夹';
  if (item.type === 'Series') {
    if (item.userData.played) return '已看完';
    const unplayed: number | undefined = item.userData.unplayedItemCount;
    if (unplayed !== undefined && unplayed > 0) return `未看 ${unplayed} 集`;
    return undefined;
  }
  if (item.userData.played) return '已看完';
  return undefined;
}

function mediaServerItemProgressRatio(item: MediaServerItem): number {
  if (item.type === 'Series' || item.type === 'BoxSet' || item.type === 'Folder') return 0;
  if (item.userData.played || item.userData.playbackPositionMs <= 0) return 0;
  if (item.runTimeMs > 0) {
    return Math.min(1, Math.max(0.04, item.userData.playbackPositionMs / item.runTimeMs));
  }
  return 0.05;
}

function sameMediaServerItem(a: MediaServerItem, b: MediaServerItem): boolean {
  return a === b || (
    a.id === b.id &&
    a.name === b.name &&
    a.originalTitle === b.originalTitle &&
    a.tmdbId === b.tmdbId &&
    a.type === b.type &&
    a.overview === b.overview &&
    a.productionYear === b.productionYear &&
    a.communityRating === b.communityRating &&
    a.runTimeMs === b.runTimeMs &&
    a.primaryImageTag === b.primaryImageTag &&
    a.backdropImageTag === b.backdropImageTag &&
    a.seriesId === b.seriesId &&
    a.seriesName === b.seriesName &&
    a.seasonId === b.seasonId &&
    a.parentIndexNumber === b.parentIndexNumber &&
    a.indexNumber === b.indexNumber &&
    a.userData.played === b.userData.played &&
    a.userData.playbackPositionMs === b.userData.playbackPositionMs &&
    a.userData.unplayedItemCount === b.userData.unplayedItemCount &&
    a.userData.lastPlayedAtMs === b.userData.lastPlayedAtMs
  );
}

@Observed
export class MediaServerRow {
  readonly id: string;
  item: MediaServerItem;

  constructor(item: MediaServerItem) {
    this.id = item.id;
    this.item = item;
  }
}

export class MediaServerItemsDataSource implements IDataSource {
  private rows: Array<MediaServerRow> = [];
  private listeners: Array<DataChangeListener> = [];

  totalCount(): number {
    return this.rows.length;
  }

  getData(index: number): MediaServerRow {
    return this.rows[index];
  }

  registerDataChangeListener(listener: DataChangeListener): void {
    if (this.listeners.indexOf(listener) < 0) {
      this.listeners.push(listener);
    }
  }

  unregisterDataChangeListener(listener: DataChangeListener): void {
    const pos: number = this.listeners.indexOf(listener);
    if (pos >= 0) {
      this.listeners.splice(pos, 1);
    }
  }

  reset(items: ReadonlyArray<MediaServerItem>): void {
    let sameIds: boolean = items.length === this.rows.length;
    if (sameIds) {
      for (let i: number = 0; i < items.length; i++) {
        if (this.rows[i].id !== items[i].id) {
          sameIds = false;
          break;
        }
      }
    }
    if (sameIds) {
      for (let i: number = 0; i < items.length; i++) {
        if (!sameMediaServerItem(this.rows[i].item, items[i])) {
          this.rows[i].item = items[i];
        }
      }
      return;
    }
    const existing: Map<string, MediaServerRow> = new Map<string, MediaServerRow>();
    for (const row of this.rows) {
      existing.set(row.id, row);
    }
    const nextRows: Array<MediaServerRow> = [];
    for (const item of items) {
      const reused: MediaServerRow | undefined = existing.get(item.id);
      if (reused !== undefined) {
        if (!sameMediaServerItem(reused.item, item)) {
          reused.item = item;
        }
        nextRows.push(reused);
      } else {
        nextRows.push(new MediaServerRow(item));
      }
    }
    this.rows = nextRows;
    this.listeners.forEach((listener: DataChangeListener): void => {
      listener.onDataReloaded();
    });
  }

  append(more: ReadonlyArray<MediaServerItem>): void {
    if (more.length === 0) return;
    const start: number = this.rows.length;
    for (const entry of more) {
      this.rows.push(new MediaServerRow(entry));
    }
    this.listeners.forEach((listener: DataChangeListener): void => {
      for (let i: number = 0; i < more.length; i++) {
        listener.onDataAdd(start + i);
      }
    });
  }

  keyOf(row: MediaServerRow): string {
    return row.id;
  }
}

@Component
struct MediaServerPosterCard {
  @ObjectLink @Watch('onRowChanged') row: MediaServerRow;
  browser: MediaServerBrowser = new MediaServerBrowser();
  serverId: string = '';
  onTap: (item: MediaServerItem, posterFile?: string) => void = () => {};
  @State private imagePath: string = '';
  @State private pressed: boolean = false;
  private requested: boolean = false;
  private alive: boolean = true;
  private isVisible: boolean = false;
  private loadedTag: string = '';

  aboutToAppear(): void {
    this.alive = true;
    this.loadedTag = this.row.item.primaryImageTag ?? '';
    const hit: string | undefined = this.browser.peekImagePath(this.row.item.id, 'Primary', 500, this.row.item.primaryImageTag, this.serverId);
    if (hit !== undefined) this.imagePath = hit;
  }

  aboutToDisappear(): void {
    this.alive = false;
  }

  private onRowChanged(): void {
    const nextTag: string = this.row.item.primaryImageTag ?? '';
    if (nextTag === this.loadedTag) return;
    this.loadedTag = nextTag;
    this.requested = false;
    const hit: string | undefined = this.browser.peekImagePath(this.row.item.id, 'Primary', 500, this.row.item.primaryImageTag, this.serverId);
    this.imagePath = hit ?? '';
    if (hit === undefined && nextTag.length > 0 && this.isVisible) {
      this.requestImage();
    }
  }

  private requestImage(): void {
    const tag: string | undefined = this.row.item.primaryImageTag;
    if (this.requested || this.imagePath.length > 0 || tag === undefined || tag.length === 0) return;
    if (!this.browser.ownsServer(this.serverId)) return;
    this.requested = true;
    const serverId: string = this.serverId;
    const itemId: string = this.row.item.id;
    const requestedTag: string = tag;
    void this.browser.resolveImage(itemId, 'Primary', 500, requestedTag).then((path: string | undefined): void => {
      if (!this.alive || this.serverId !== serverId || this.row.item.id !== itemId || this.loadedTag !== requestedTag || path === undefined) return;
      this.imagePath = path;
    });
  }

  build() {
    Column({ space: Tokens.space2 }) {
      Stack({ alignContent: Alignment.BottomStart }) {
        if (this.imagePath.length > 0) {
          Image(fileUri.getUriFromPath(this.imagePath))
            .sourceSize({ width: 500, height: 750 })
            .draggable(false)
            .interpolation(ImageInterpolation.High)
            .width('100%')
            .height('100%')
            .objectFit(ImageFit.Cover)
            .borderRadius(Tokens.radiusM)
            .clip(true)
        } else {
          Column() {
            SymbolGlyph(this.row.item.type === 'Folder' || this.row.item.type === 'BoxSet'
              ? $r('sys.symbol.folder_fill')
              : $r('sys.symbol.video_fill'))
              .fontSize(this.row.item.type === 'Folder' || this.row.item.type === 'BoxSet' ? 42 : 32)
              .fontColor([this.row.item.type === 'Folder' || this.row.item.type === 'BoxSet' ? Tokens.accent : Tokens.textSecondary])
          }
          .width('100%')
          .height('100%')
          .justifyContent(FlexAlign.Center)
          .alignItems(HorizontalAlign.Center)
        }

        if (this.row.item.userData.played) {
          Row() {
            SymbolGlyph($r('sys.symbol.checkmark_circle_fill'))
              .fontSize(20)
              .fontColor([Tokens.accentOnDark])
          }
          .width('100%')
          .height('100%')
          .justifyContent(FlexAlign.End)
          .alignItems(VerticalAlign.Top)
          .padding(Tokens.space2)
          .hitTestBehavior(HitTestMode.None)
        }

        if (mediaServerItemBadge(this.row.item) !== undefined && !this.row.item.userData.played) {
          Text(mediaServerItemBadge(this.row.item) as string)
            .fontSize(Tokens.fontCaption)
            .fontColor(Color.White)
            .padding({ left: Tokens.space2, right: Tokens.space2, top: Tokens.space1, bottom: Tokens.space1 })
            .backgroundColor(Tokens.scrim)
            .borderRadius(Tokens.radiusS)
            .margin(Tokens.space2)
            .hitTestBehavior(HitTestMode.None)
        }

        if (mediaServerItemProgressRatio(this.row.item) > 0) {
          Stack({ alignContent: Alignment.Start }) {
            Row().width('100%').height(3).backgroundColor('#4DFFFFFF')
            Row()
              .width(`${Math.round(mediaServerItemProgressRatio(this.row.item) * 100)}%`)
              .height(3)
              .backgroundColor(Tokens.accentOnDark)
          }
          .width('100%')
          .height(3)
          .hitTestBehavior(HitTestMode.None)
        }
      }
      .width('100%')
      .aspectRatio(2 / 3)
      .backgroundColor(Tokens.surface)
      .borderRadius(Tokens.radiusM)
      .clip(true)

      Text(this.row.item.name)
        .fontSize(Tokens.fontBody)
        .fontColor(Tokens.text)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .scale({ x: this.pressed ? 0.97 : 1, y: this.pressed ? 0.97 : 1 })
    .animation({ curve: Motion.springQuick })
    .onTouch((event: TouchEvent): void => {
      if (event.type === TouchType.Down) this.pressed = true;
      else if (event.type === TouchType.Up || event.type === TouchType.Cancel) this.pressed = false;
    })
    .onVisibleAreaChange([0.01], (visible: boolean): void => {
      this.isVisible = visible;
      if (visible) this.requestImage();
    })
    .focusable(true)
    .hoverEffect(HoverEffect.Highlight)
    .onClick((): void => this.onTap(this.row.item, this.imagePath.length > 0 ? this.imagePath : undefined))
  }
}

@Component
struct MediaServerLibraryCard {
  lib: MediaServerLibrary = { id: '', name: '', collectionType: '' };
  browser: MediaServerBrowser = new MediaServerBrowser();
  serverId: string = '';
  onTap: (lib: MediaServerLibrary) => void = () => {};
  @State private imagePath: string = '';
  @State private pressed: boolean = false;
  private requested: boolean = false;
  private alive: boolean = true;

  aboutToAppear(): void {
    this.alive = true;
    const hit: string | undefined = this.browser.peekImagePath(this.lib.id, 'Primary', 600, this.lib.primaryImageTag, this.serverId);
    if (hit !== undefined) this.imagePath = hit;
  }

  aboutToDisappear(): void {
    this.alive = false;
  }

  private requestImage(): void {
    const tag: string | undefined = this.lib.primaryImageTag;
    if (this.requested || this.imagePath.length > 0 || tag === undefined || tag.length === 0) return;
    if (!this.browser.ownsServer(this.serverId)) return;
    this.requested = true;
    const serverId: string = this.serverId;
    void this.browser.resolveImage(this.lib.id, 'Primary', 600, tag).then((path: string | undefined): void => {
      if (!this.alive || this.serverId !== serverId || path === undefined) return;
      this.imagePath = path;
    });
  }

  build() {
    Column({ space: Tokens.space2 }) {
      Stack({ alignContent: Alignment.Center }) {
        if (this.imagePath.length > 0) {
          Image(fileUri.getUriFromPath(this.imagePath))
            .sourceSize({ width: 600, height: 338 })
            .draggable(false)
            .interpolation(ImageInterpolation.High)
            .width('100%')
            .height('100%')
            .objectFit(ImageFit.Cover)
        } else {
          SymbolGlyph(this.lib.collectionType === 'folders' ? $r('sys.symbol.folder_fill') : $r('sys.symbol.video_fill'))
            .fontSize(36)
            .fontColor([Tokens.accent])
        }
      }
      .width('100%')
      .aspectRatio(16 / 9)
      .backgroundColor(Tokens.surface)
      .borderRadius(Tokens.radiusM)
      .clip(true)

      Text(this.lib.name)
        .fontSize(Tokens.fontBody)
        .fontWeight(FontWeight.Medium)
        .fontColor(Tokens.text)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .scale({ x: this.pressed ? 0.97 : 1, y: this.pressed ? 0.97 : 1 })
    .animation({ curve: Motion.springQuick })
    .onTouch((event: TouchEvent): void => {
      if (event.type === TouchType.Down) this.pressed = true;
      else if (event.type === TouchType.Up || event.type === TouchType.Cancel) this.pressed = false;
    })
    .onVisibleAreaChange([0.01], (visible: boolean): void => {
      if (visible) this.requestImage();
    })
    .focusable(true)
    .hoverEffect(HoverEffect.Highlight)
    .onClick((): void => this.onTap(this.lib))
  }
}

@Component
export struct MediaServerBrowseContent {
  @Prop @Watch('onServerPropChanged') server: SavedServer = DEFAULT_SERVER;
  @Prop @Watch('onReloadRevisionChanged') reloadRevision: number = 0;
  browser: MediaServerBrowser = new MediaServerBrowser();
  @Prop topInset: number = 0;
  @Prop bottomInset: number = 0;
  @Prop showBack: boolean = false;
  @Prop showSidebarButton: boolean = false;
  @Prop defaultEngine: 'avplayer' | 'mpv' = 'avplayer';
  @Prop rememberPlaybackPosition: boolean = true;
  onBack: () => void = () => {};
  onShowSidebar: () => void = () => {};
  onEditServer: () => void = () => {};
  onNeedsReauth: () => void = () => {};
  onOpenDetail: (item: MediaServerItem, posterFile?: string) => void = () => {};
  onBackHandlerChanged: (handler: () => boolean, active: boolean) => void = () => {};

  @StorageLink('xp_material_level') private materialLevel: MaterialLevelOption = 'adaptive';
  @StorageLink('xp_material_enabled') private materialEnabled: boolean = true;

  @State private status: BrowseStatus = 'loading';
  @State private errorMessage: string = '';
  @State private libraries: Array<MediaServerLibrary> = [];
  @State private stack: Array<MediaServerStackLevel> = [];
  @State private items: Array<MediaServerItem> = [];
  @State private totalCount: number = 0;
  @State private loadingItems: boolean = false;
  @State private loadingMore: boolean = false;
  @State private refreshing: boolean = false;
  @State private sortOption: MediaServerSortOption = 'name';
  @State private sortAscending: boolean = true;
  @State private query: string = '';
  @State private searchExpanded: boolean = false;
  @State private sortMenuShown: boolean = false;
  @State private moreMenuShown: boolean = false;
  @State private widthVp: number = initialWidthVp();
  @State private barHeight: number = 0;
  @State private pressedId: string = '';
  @State private pulse: number = 1;

  private readonly itemsSource: MediaServerItemsDataSource = new MediaServerItemsDataSource();
  private readonly gridScroller: Scroller = new Scroller();
  private alive: boolean = true;
  private lastServerId: string = '';
  private sessionSeq: number = 0;
  private listSeq: number = 0;
  private restored: boolean = false;
  private pendingScrollOffset: number = 0;
  private pulseTimer: number = -1;

  private readonly handleBack: () => boolean = (): boolean => {
    if (this.isCompactTools() && this.searchExpanded) {
      this.closeSearch();
      return true;
    }
    if (this.stack.length > 0) {
      this.popLevel();
      return true;
    }
    return false;
  };

  aboutToAppear(): void {
    this.alive = true;
    this.barHeight = this.topInset + Tokens.space3 + HEADER_VP;
    this.onBackHandlerChanged(this.handleBack, true);
    this.lastServerId = this.server.id;
    this.restored = this.restoreViewState(this.server.id);
    void this.openServerSession(false);
  }

  aboutToDisappear(): void {
    this.saveViewState(this.lastServerId);
    this.alive = false;
    this.clearPulseTimer();
    this.clearSearchTimer();
    this.onBackHandlerChanged(this.handleBack, false);
  }

  private clearPulseTimer(): void {
    if (this.pulseTimer >= 0) {
      clearTimeout(this.pulseTimer);
      this.pulseTimer = -1;
    }
  }

  private schedulePulse(target: number): void {
    this.clearPulseTimer();
    this.pulseTimer = setTimeout((): void => {
      this.pulseTimer = -1;
      if (!this.alive || this.pulse === target) return;
      this.pulse = target;
    }, 0);
  }

  private onServerPropChanged(): void {
    if (this.server.id === this.lastServerId) return;
    this.saveViewState(this.lastServerId);
    this.lastServerId = this.server.id;
    this.resetBrowseState();
    this.restored = this.restoreViewState(this.server.id);
    void this.openServerSession(false);
  }

  private saveViewState(serverId: string): void {
    if (serverId.length === 0 || this.status !== 'ready') return;
    let scroll: number = this.pendingScrollOffset;
    if (this.stack.length > 0) {
      try {
        scroll = this.gridScroller.currentOffset().yOffset;
      } catch (_) {
        // Scroller not attached yet.
      }
    } else {
      scroll = 0;
    }
    const state: MediaServerViewState = {
      stack: this.stack.map((level: MediaServerStackLevel): MediaServerViewStackItem => ({
        kind: level.kind, id: level.id, title: level.title, collectionType: level.collectionType
      })),
      sortOption: this.sortOption,
      ascending: this.sortAscending,
      query: this.query,
      libraries: this.libraries.slice(),
      items: this.items.slice(),
      totalCount: this.totalCount,
      scrollOffset: scroll
    };
    MediaLibraryIndex.shared().saveMediaServerViewState(serverId, state);
  }

  private restoreViewState(serverId: string): boolean {
    if (serverId.length === 0) return false;
    const state: MediaServerViewState | undefined = MediaLibraryIndex.shared().getMediaServerViewState(serverId);
    if (state === undefined || (state.libraries.length === 0 && state.stack.length === 0)) return false;
    this.stack = state.stack.map((level: MediaServerViewStackItem): MediaServerStackLevel => ({
      kind: level.kind, id: level.id, title: level.title, collectionType: level.collectionType
    }));
    this.sortOption = state.sortOption;
    this.sortAscending = state.ascending;
    this.query = state.query;
    this.libraries = state.libraries.slice();
    this.setItems(state.items);
    this.totalCount = state.totalCount;
    this.status = 'ready';
    this.pendingScrollOffset = state.scrollOffset > 0 && state.stack.length > 0 ? state.scrollOffset : 0;
    return true;
  }

  private onReloadRevisionChanged(): void {
    if (!this.alive || this.server.id.length === 0) return;
    void this.openServerSession(true);
  }

  private resetBrowseState(): void {
    this.clearSearchTimer();
    this.stack = [];
    this.libraries = [];
    this.setItems([]);
    this.totalCount = 0;
    this.query = '';
    this.searchExpanded = false;
    this.loadingItems = false;
    this.loadingMore = false;
    this.pendingScrollOffset = 0;
  }

  private setItems(next: ReadonlyArray<MediaServerItem>): void {
    this.items = next.slice();
    this.itemsSource.reset(next);
  }

  private clearSearchTimer(): void {
    this.browser.cancelSearch();
  }

  private async openServerSession(forceReopen: boolean): Promise<void> {
    if (this.server.id.length === 0) return;
    const seq: number = ++this.sessionSeq;
    const serverId: string = this.server.id;
    const silent: boolean = this.restored && !forceReopen;
    this.restored = false;
    if (forceReopen) {
      this.browser.invalidateServer(serverId);
    }
    if (!forceReopen && this.browser.ownsServer(serverId)) {
      if (!silent) this.status = 'loading';
      try {
        const libs: ReadonlyArray<MediaServerLibrary> = await this.browser.listLibraries(false);
        if (!this.alive || seq !== this.sessionSeq) return;
        this.libraries = libs.slice();
        this.status = 'ready';
        if (this.stack.length > 0) {
          void this.loadCurrentLevel(!silent, false, silent);
        }
        return;
      } catch (error) {
        if (!this.alive || seq !== this.sessionSeq) return;
        if (isMediaServerAuthError(error as Object)) {
          this.handleNeedsReauth();
          return;
        }
      }
    }

    if (!silent) this.status = 'loading';
    this.errorMessage = '';
    const result: MediaServerOpenResult = await this.browser.open(this.server);
    if (!this.alive || seq !== this.sessionSeq) return;
    if (result === 'needs-password') {
      this.handleNeedsReauth();
      return;
    }
    if (result !== 'ok') {
      this.status = 'error';
      this.errorMessage = '无法连接服务器，请检查网络或服务器设置';
      return;
    }
    try {
      const libs: ReadonlyArray<MediaServerLibrary> = await this.browser.listLibraries(false);
      if (!this.alive || seq !== this.sessionSeq) return;
      this.libraries = libs.slice();
      this.status = 'ready';
      if (this.stack.length > 0) {
        void this.loadCurrentLevel(!silent, false, silent);
      }
    } catch (error) {
      if (!this.alive || seq !== this.sessionSeq) return;
      if (isMediaServerAuthError(error as Object)) {
        this.handleNeedsReauth();
      } else {
        this.status = 'error';
        this.errorMessage = '无法读取媒体库，请稍后重试';
      }
    }
  }

  private handleNeedsReauth(): void {
    this.status = 'needs-password';
    this.errorMessage = '登录已失效，请重新登录';
    this.onNeedsReauth();
  }

  private currentLevel(): MediaServerStackLevel | undefined {
    return this.stack.length > 0 ? this.stack[this.stack.length - 1] : undefined;
  }

  private enterLibrary(lib: MediaServerLibrary): void {
    this.clearSearchTimer();
    this.query = '';
    this.searchExpanded = false;
    this.stack = [{
      kind: 'library',
      id: lib.id,
      title: lib.name,
      collectionType: lib.collectionType
    }];
    void this.loadCurrentLevel(true);
  }

  private enterContainer(item: MediaServerItem): void {
    this.clearSearchTimer();
    this.query = '';
    this.searchExpanded = false;
    const next: Array<MediaServerStackLevel> = this.stack.slice();
    next.push({
      kind: 'container',
      id: item.id,
      title: item.name
    });
    this.stack = next;
    void this.loadCurrentLevel(true);
  }

  private popLevel(): void {
    this.clearSearchTimer();
    this.query = '';
    this.searchExpanded = false;
    if (this.stack.length <= 1) {
      this.stack = [];
      this.setItems([]);
      this.totalCount = 0;
      this.loadingItems = false;
      this.loadingMore = false;
      this.saveViewState(this.server.id);
      return;
    }
    this.stack = this.stack.slice(0, this.stack.length - 1);
    void this.loadCurrentLevel(true);
  }

  private jumpToRoot(): void {
    if (this.stack.length === 0) return;
    this.clearSearchTimer();
    this.query = '';
    this.searchExpanded = false;
    this.stack = [];
    this.setItems([]);
    this.totalCount = 0;
    this.loadingItems = false;
    this.loadingMore = false;
    this.saveViewState(this.server.id);
  }

  private async loadCurrentLevel(reset: boolean, force: boolean = false, keepVisible: boolean = false): Promise<void> {
    const level: MediaServerStackLevel | undefined = this.currentLevel();
    if (level === undefined) return;
    const seq: number = ++this.listSeq;
    const replaceAll: boolean = reset || keepVisible;
    if (keepVisible) {
      this.loadingMore = false;
    } else if (reset) {
      this.loadingItems = true;
      this.loadingMore = false;
      this.setItems([]);
      this.totalCount = 0;
    }
    const startIndex: number = replaceAll ? 0 : this.items.length;
    const trimmedQuery: string = this.query.trim();
    const isTypedLibrary: boolean =
      level.kind === 'library' && (level.collectionType === 'movies' || level.collectionType === 'tvshows');
    try {
      const page: MediaServerListItemsResult = await this.browser.listItems(level.id, {
        startIndex: startIndex,
        limit: PAGE_SIZE,
        searchTerm: trimmedQuery.length > 0 ? trimmedQuery : undefined,
        sort: this.sortOption,
        ascending: this.sortAscending,
        recursive: trimmedQuery.length > 0 ? true : (isTypedLibrary ? false : undefined),
        onRevalidated: (fresh: MediaServerListItemsResult): void => {
          if (!this.alive || seq !== this.listSeq || !replaceAll) return;
          this.setItems(fresh.items);
          this.totalCount = fresh.totalCount;
        }
      }, force);
      if (!this.alive || seq !== this.listSeq) return;
      if (replaceAll) {
        this.setItems(page.items);
        this.totalCount = page.totalCount;
      } else if (page.items.length === 0) {
        this.totalCount = this.items.length;
      } else {
        const merged: Array<MediaServerItem> = this.items.slice();
        const fresh: Array<MediaServerItem> = [];
        const existingIds: Set<string> = new Set<string>(merged.map((it: MediaServerItem): string => it.id));
        for (const entry of page.items) {
          if (!existingIds.has(entry.id)) {
            merged.push(entry);
            fresh.push(entry);
            existingIds.add(entry.id);
          }
        }
        this.items = merged;
        this.itemsSource.append(fresh);
        this.totalCount = page.totalCount;
      }
      this.status = 'ready';
    } catch (error) {
      if (!this.alive || seq !== this.listSeq) return;
      if (isMediaServerAuthError(error as Object)) {
        this.handleNeedsReauth();
      } else if (reset) {
        this.status = 'error';
        this.errorMessage = '无法加载内容，请检查网络';
      }
    } finally {
      if (this.alive && seq === this.listSeq) {
        this.loadingItems = false;
        this.loadingMore = false;
        this.saveViewState(this.server.id);
      }
    }
  }

  private loadMoreIfNeeded(): void {
    if (this.loadingItems || this.loadingMore || this.status !== 'ready') return;
    if (this.stack.length === 0 || this.items.length >= this.totalCount) return;
    this.loadingMore = true;
    void this.loadCurrentLevel(false);
  }

  private async refreshCurrent(): Promise<void> {
    if (this.refreshing) return;
    this.refreshing = true;
    try {
      if (this.status !== 'ready' || !this.browser.ownsServer(this.server.id)) {
        await this.openServerSession(true);
        return;
      }
      if (this.stack.length === 0) {
        const libs: ReadonlyArray<MediaServerLibrary> = await this.browser.listLibraries(true);
        if (this.alive) {
          this.libraries = libs.slice();
          this.status = 'ready';
          this.saveViewState(this.server.id);
        }
      } else {
        await this.loadCurrentLevel(true, true);
      }
    } catch (error) {
      if (this.alive) {
        if (isMediaServerAuthError(error as Object)) {
          this.handleNeedsReauth();
        } else {
          this.status = 'error';
          this.errorMessage = '刷新失败，请检查网络';
        }
      }
    } finally {
      if (this.alive) {
        this.refreshing = false;
      }
    }
  }

  private onQueryChanged(value: string): void {
    this.query = value;
    this.browser.scheduleSearch(SEARCH_DEBOUNCE_MS, (): void => {
      if (this.alive && this.stack.length > 0) {
        void this.loadCurrentLevel(true);
      }
    });
  }

  private openSearch(): void {
    this.getUIContext().animateTo({ curve: Motion.springList }, (): void => {
      this.searchExpanded = true;
    });
  }

  private closeSearch(): void {
    this.clearSearchTimer();
    const hadQuery: boolean = this.query.trim().length > 0;
    this.query = '';
    this.getUIContext().animateTo({ curve: Motion.springList }, (): void => {
      this.searchExpanded = false;
    });
    if (hadQuery && this.stack.length > 0) {
      void this.loadCurrentLevel(true);
    }
  }

  private selectSort(option: MediaServerSortOption): void {
    this.sortMenuShown = false;
    if (this.sortOption === option) {
      this.sortAscending = !this.sortAscending;
    } else {
      this.sortOption = option;
      this.sortAscending = defaultMediaServerSortAscending(option);
    }
    if (this.stack.length > 0) {
      void this.loadCurrentLevel(true);
    }
  }

  private isCompactTools(): boolean {
    const leading: number = (this.showBack || this.stack.length > 0 ? HEADER_VP + Tokens.space3 : 0) +
      (this.showSidebarButton ? HEADER_VP + Tokens.space3 : 0);
    const actions: number = 2 * HEADER_VP + Tokens.space2;
    return this.widthVp < Math.max(620, leading + 4 * Tokens.space3 + 140 + SEARCH_VP + actions);
  }

  private libraryColumns(): number {
    const width: number = this.widthVp - 2 * Tokens.space4;
    if (width < 520) return 2;
    if (width < 880) return 3;
    return 4;
  }

  private posterColumns(): number {
    const width: number = this.widthVp - 2 * Tokens.space4;
    if (width < 480) return 3;
    if (width < 720) return 4;
    return width < 960 ? 5 : 6;
  }

  private gridTemplate(columns: number): string {
    const parts: Array<string> = [];
    for (let i: number = 0; i < columns; i++) {
      parts.push('1fr');
    }
    return parts.join(' ');
  }

  private headerTitle(): string {
    const level: MediaServerStackLevel | undefined = this.currentLevel();
    return level !== undefined ? level.title : this.server.name;
  }

  private headerSubtitle(): string {
    if (this.stack.length === 0) {
      return this.libraries.length > 0 ? `${this.libraries.length} 个媒体库` : '媒体库';
    }
    if (this.stack.length === 1) {
      return this.server.name;
    }
    return this.stack[this.stack.length - 2].title;
  }

  private headerPathKey(): string {
    if (this.stack.length === 0) return this.server.id;
    return `${this.server.id}/${this.stack.map((level: MediaServerStackLevel): string => level.id).join('/')}`;
  }

  private handleItemTap(item: MediaServerItem, posterFile?: string): void {
    if (item.type === 'BoxSet' || item.type === 'Folder') {
      this.enterContainer(item);
      return;
    }
    this.onOpenDetail(item, posterFile);
  }

  private handleTopBack(): void {
    if (this.stack.length > 0) {
      this.popLevel();
      return;
    }
    this.onBack();
  }

  @Builder
  private headerButton(symbol: Resource, a11y: string, onTap: () => void) {
    TouchLightButton({
      fixedWidth: HEADER_VP,
      fixedHeight: HEADER_VP,
      a11yLabel: a11y,
      onTap: onTap
    }) {
      SymbolGlyph(symbol).fontSize(20).fontColor([Tokens.text])
    }
  }

  @Builder
  private sortMenu() {
    Menu() {
      ForEach(SORT_CHOICES.slice(), (choice: SortChoice) => {
        MenuItem({
          content: this.sortOption === choice.key
            ? `${choice.label}（${this.sortAscending ? '升序' : '降序'}）`
            : choice.label,
          symbolEndIcon: this.sortOption === choice.key
            ? new SymbolGlyphModifier($r('sys.symbol.checkmark')).fontSize(16).fontColor([Tokens.accent])
            : undefined
        })
          .contentFontColor(this.sortOption === choice.key ? Tokens.accent : Tokens.text)
          .onClick((): void => {
            this.selectSort(choice.key);
          })
      }, (choice: SortChoice): string => choice.key)
    }
  }

  @Builder
  private compactMoreMenu() {
    Menu() {
      MenuItemGroup({ header: '排序' }) {
        ForEach(SORT_CHOICES.slice(), (choice: SortChoice) => {
          MenuItem({
            content: this.sortOption === choice.key
              ? `${choice.label}（${this.sortAscending ? '升序' : '降序'}）`
              : choice.label,
            symbolEndIcon: this.sortOption === choice.key
              ? new SymbolGlyphModifier($r('sys.symbol.checkmark')).fontSize(16).fontColor([Tokens.accent])
              : undefined
          })
            .contentFontColor(this.sortOption === choice.key ? Tokens.accent : Tokens.text)
            .onClick((): void => {
              this.moreMenuShown = false;
              this.selectSort(choice.key);
            })
        }, (choice: SortChoice): string => choice.key)
      }
      MenuItemGroup() {
        MenuItem({ content: '刷新' })
          .onClick((): void => {
            this.moreMenuShown = false;
            void this.refreshCurrent();
          })
      }
    }
  }

  @Builder
  private searchCapsule() {
    Row({ space: Tokens.space2 }) {
      SymbolGlyph($r('sys.symbol.magnifyingglass')).fontSize(19).fontWeight(FontWeight.Medium).fontColor([Tokens.textSecondary])
      TextInput({ placeholder: '搜索媒体库', text: this.query })
        .height('100%')
        .layoutWeight(1)
        .backgroundColor(Color.Transparent)
        .padding({ left: 0, right: 0 })
        .cancelButton({ style: CancelButtonStyle.INPUT })
        .onChange((value: string): void => {
          this.onQueryChanged(value);
        })
    }
    .width('100%')
    .height('100%')
    .alignItems(VerticalAlign.Center)
    .padding({ left: Tokens.space3, right: Tokens.space2 })
  }

  @Builder
  private topBar() {
    Row({ space: Tokens.space3 }) {
      if (this.stack.length > 0 && this.isCompactTools() && this.searchExpanded) {
        Column() {
          GlassSurface({ radius: HEADER_VP / 2, fillHeight: true, translucent: true, interactive: true }) {
            Row({ space: Tokens.space2 }) {
              TextInput({ placeholder: '搜索媒体库', text: this.query })
                .layoutWeight(1)
                .defaultFocus(true)
                .height('100%')
                .backgroundColor(Color.Transparent)
                .padding({ left: 0, right: 0 })
                .cancelButton({ style: CancelButtonStyle.INPUT })
                .onChange((value: string): void => {
                  this.onQueryChanged(value);
                })
              Button('取消')
                .attributeModifier(new TouchFeedback(this.getUIContext()))
                .height(38)
                .backgroundColor(Color.Transparent)
                .fontColor(Tokens.accent)
                .onClick((): void => this.closeSearch())
            }
            .width('100%')
            .height('100%')
            .alignItems(VerticalAlign.Center)
            .padding({ left: Tokens.space3, right: Tokens.space2 })
          }
        }
        .width('100%')
        .height(HEADER_VP)
      } else {
        HeaderTitleBar({
          title: this.headerTitle(),
          pathKey: this.headerPathKey(),
          depth: this.stack.length,
          subtitle: this.headerSubtitle(),
          showSecondLine: true,
          showBack: this.showBack || this.stack.length > 0,
          showSidebarButton: this.showSidebarButton,
          titleClickable: this.stack.length > 0,
          onBack: (): void => this.handleTopBack(),
          onShowSidebar: (): void => this.onShowSidebar(),
          onTitleTap: (): void => this.jumpToRoot()
        })
          .layoutWeight(1)

        if (this.status === 'ready') {
          if (this.stack.length > 0 && !this.isCompactTools()) {
            Column() {
              GlassSurface({ radius: HEADER_VP / 2, fillHeight: true, translucent: true, interactive: true }) {
                this.searchCapsule()
              }
            }
            .width(SEARCH_VP)
            .flexShrink(0)
            .height(HEADER_VP)
          }
          Row({ space: Tokens.space2 }) {
            if (this.stack.length > 0 && this.isCompactTools()) {
              this.headerButton($r('sys.symbol.magnifyingglass'), '搜索', (): void => this.openSearch())
              Row() {
                this.headerButton($r('sys.symbol.dot_grid_1x2'), '更多', (): void => {
                  this.moreMenuShown = true;
                })
              }
              .width(HEADER_VP)
              .height(HEADER_VP)
              .bindMenu(this.moreMenuShown, this.compactMoreMenu, {
                placement: Placement.BottomRight,
                systemMaterial: immersiveMenuMaterial(this.materialEnabled, this.materialLevel),
                onDisappear: (): void => {
                  this.moreMenuShown = false;
                }
              })
            } else {
              if (this.stack.length > 0) {
                Row() {
                  this.headerButton($r('sys.symbol.sort'), '排序', (): void => {
                    this.sortMenuShown = true;
                  })
                }
                .width(HEADER_VP)
                .height(HEADER_VP)
                .bindMenu(this.sortMenuShown, this.sortMenu, {
                  placement: Placement.BottomRight,
                  systemMaterial: immersiveMenuMaterial(this.materialEnabled, this.materialLevel),
                  onDisappear: (): void => {
                    this.sortMenuShown = false;
                  }
                })
              }
              this.headerButton($r('sys.symbol.arrow_clockwise'), '刷新', (): void => {
                void this.refreshCurrent();
              })
            }
          }
          .flexShrink(0)
        }
      }
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
    .padding({ left: Tokens.space3, right: Tokens.space3, top: this.topInset + Tokens.space3 })
    .zIndex(2)
    .onAreaChange((_old: Area, area: Area): void => {
      this.barHeight = Number(area.height);
    })
  }

  private skeletonIndices(): Array<number> {
    const out: Array<number> = [];
    for (let i: number = 0; i < SKELETON_COUNT; i++) out.push(i);
    return out;
  }

  @Builder
  private skeletonView() {
    Grid() {
      ForEach(this.skeletonIndices(), (i: number) => {
        GridItem() {
          Column({ space: Tokens.space2 }) {
            Column()
              .width('100%')
              .aspectRatio(this.stack.length === 0 ? 16 / 9 : 2 / 3)
              .borderRadius(Tokens.radiusM)
              .backgroundColor(Tokens.surface)
            Column()
              .width('70%')
              .height(14)
              .borderRadius(7)
              .backgroundColor(Tokens.surface)
          }
          .alignItems(HorizontalAlign.Start)
        }
      }, (i: number): string => `${i}`)
    }
    .columnsTemplate(this.gridTemplate(this.stack.length === 0 ? this.libraryColumns() : this.posterColumns()))
    .columnsGap(Tokens.space3)
    .rowsGap(Tokens.space4)
    .padding({
      left: Tokens.space4,
      right: Tokens.space4,
      top: this.barHeight + Tokens.space3,
      bottom: this.bottomInset + Tokens.space6
    })
    .width('100%')
    .height('100%')
    .opacity(this.pulse)
    .animation({ duration: Motion.fadeNormal * 4, curve: Curve.EaseInOut, iterations: -1, playMode: PlayMode.Alternate })
    .onAppear((): void => { this.schedulePulse(0.45); })
    .onDisAppear((): void => { this.schedulePulse(1); })
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }

  @Builder
  private librariesBody() {
    if (this.libraries.length === 0) {
      Column() {
        EmptyState({
          symbol: $r('sys.symbol.folder_fill'),
          title: '暂无视频媒体库',
          actionLabel: '刷新',
          onAction: (): void => { void this.refreshCurrent(); }
        })
      }
      .width('100%')
      .height('100%')
      .justifyContent(FlexAlign.Center)
    } else {
      Grid() {
        ForEach(this.libraries.slice(), (lib: MediaServerLibrary) => {
          GridItem() {
            MediaServerLibraryCard({
              lib: lib,
              browser: this.browser,
              serverId: this.server.id,
              onTap: (l: MediaServerLibrary): void => this.enterLibrary(l)
            })
          }
        }, (lib: MediaServerLibrary): string => lib.id)
      }
      .columnsTemplate(this.gridTemplate(this.libraryColumns()))
      .columnsGap(Tokens.space4)
      .rowsGap(Tokens.space4)
      .padding({
        left: Tokens.space4,
        right: Tokens.space4,
        top: this.barHeight + Tokens.space3,
        bottom: this.bottomInset + Tokens.space6
      })
      .width('100%')
      .height('100%')
      .scrollBar(BarState.Off)
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
    }
  }

  @Builder
  private itemsBody() {
    if (this.loadingItems && this.items.length === 0) {
      this.skeletonView()
    } else if (this.items.length === 0) {
      Column() {
        EmptyState({
          symbol: this.query.trim().length > 0 ? $r('sys.symbol.magnifyingglass') : $r('sys.symbol.video_fill'),
          title: this.query.trim().length > 0 ? '没有匹配的内容' : '此分类暂无视频',
          actionLabel: this.query.trim().length > 0 ? '清除搜索' : '刷新',
          onAction: (): void => {
            if (this.query.trim().length > 0) {
              this.onQueryChanged('');
            } else {
              void this.refreshCurrent();
            }
          }
        })
      }
      .width('100%')
      .height('100%')
      .justifyContent(FlexAlign.Center)
    } else {
      Grid(this.gridScroller) {
        LazyForEach(this.itemsSource, (row: MediaServerRow) => {
          GridItem() {
            MediaServerPosterCard({
              row: row,
              browser: this.browser,
              serverId: this.server.id,
              onTap: (it: MediaServerItem, posterFile?: string): void => this.handleItemTap(it, posterFile)
            })
          }
        }, (row: MediaServerRow): string => `${this.server.id}|${this.itemsSource.keyOf(row)}`)

        if (this.loadingMore) {
          GridItem() {
            Row() {
              LoadingProgress().width(24).height(24).color(Tokens.textSecondary)
            }
            .width('100%')
            .height(Tokens.touchMin)
            .justifyContent(FlexAlign.Center)
          }
          .columnStart(0)
          .columnEnd(this.posterColumns() - 1)
        }
      }
      .columnsTemplate(this.gridTemplate(this.posterColumns()))
      .columnsGap(Tokens.space3)
      .rowsGap(Tokens.space4)
      .cachedCount(2, true)
      .padding({
        left: Tokens.space4,
        right: Tokens.space4,
        top: this.barHeight + Tokens.space3,
        bottom: this.bottomInset + Tokens.space6
      })
      .width('100%')
      .height('100%')
      .scrollBar(BarState.Off)
      .onAppear((): void => {
        if (this.pendingScrollOffset > 0) {
          const offset: number = this.pendingScrollOffset;
          this.pendingScrollOffset = 0;
          this.gridScroller.scrollTo({ xOffset: 0, yOffset: offset });
        }
      })
      .onReachEnd((): void => {
        this.loadMoreIfNeeded();
      })
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
    }
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      if (this.status === 'loading') {
        this.skeletonView()
      } else if (this.status === 'needs-password') {
        Column() {
          EmptyState({
            symbol: $r('sys.symbol.lock_fill'),
            title: this.errorMessage.length > 0 ? this.errorMessage : '登录已失效',
            actionLabel: '重新登录',
            secondaryLabel: '编辑服务器',
            onAction: (): void => this.onNeedsReauth(),
            onSecondary: (): void => this.onEditServer()
          })
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
      } else if (this.status === 'error') {
        Column() {
          EmptyState({
            symbol: $r('sys.symbol.exclamationmark_circle'),
            title: this.errorMessage.length > 0 ? this.errorMessage : '无法连接服务器',
            actionLabel: '重试',
            secondaryLabel: '编辑服务器',
            onAction: (): void => { void this.refreshCurrent(); },
            onSecondary: (): void => this.onEditServer()
          })
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
      } else if (this.stack.length === 0) {
        this.librariesBody()
      } else {
        this.itemsBody()
      }

      Column()
        .width('100%')
        .height(this.barHeight + 28)
        .linearGradient({ direction: GradientDirection.Bottom, colors: [[Tokens.bg, 0.0], [Tokens.bgClear, 1.0]] })
        .hitTestBehavior(HitTestMode.Transparent)
        .zIndex(1)

      this.topBar()
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Tokens.bg)
    .onAreaChange((_old: Area, area: Area): void => {
      const w: number = Number(area.width);
      if (w > 0) this.widthVp = w;
    })
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }
}
