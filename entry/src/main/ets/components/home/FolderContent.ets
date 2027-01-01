import { TouchFeedback } from '../TouchFeedback';
import { KeyCode } from '@kit.InputKit';
import { LengthMetrics, SymbolGlyphModifier, UIUtils } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { LocalFolderRepository } from '../../media/LocalFolderRepository';
import { SavedLocalFolder } from '../../data/LocalFolderModel';
import { ServerBrowser } from '../../media/ServerBrowser';
import { COPY_STAGE_PERMISSION, NetworkCopyManager, recordCopyFailure } from '../../media/NetworkCopyManager';
import { NetworkCopyQueue } from '../../media/NetworkCopyQueue';
import { displayNameFromUri } from '../../media/LocalFolderRepository';
import { getServerProtocol } from '../../data/ServerModel';
import { Motion } from '../../theme/Motion';
import { Tokens } from '../../theme/Tokens';
import { EmptyState } from '../EmptyState';
import { ListRow } from '../ListRow';
import { ChildFolderSnapshotEntry, defaultAscending, FolderView, FolderEntry, VideoEntry } from '../../media/FolderBrowseModel';
import { breadcrumb, Crumb } from '../../data/HomeNavigationModel';
import { matchesQuery } from '../../data/HomePageModel';
import { VideoTile } from './VideoTile';
import { FolderTile } from './FolderTile';
import { LocalTargetSheet } from './LocalTargetSheet';
import { GlassSurface, immersiveMenuMaterial, TouchLightButton } from '../GlassSurface';
import { HeaderTitleBar } from './HeaderTitleBar';
import { initialWidthVp } from './HomeEntries';
import { PosterFailureCapsule, PosterSession } from './PosterWall';
import { RematchDialog } from './RematchDialog';
import { isTmdbKeyLoaded, loadTmdbKey, peekTmdbKey } from '../../data/TmdbKey';
import { DescendantDirsResult, MediaLibraryIndex } from '../../data/MediaLibraryIndex';
import {
  childViewsFingerprint,
  folderViewFingerprint,
  isFreshTimestamp,
  normalizeDirPath,
  SERVER_DIR_FRESH_TTL_MS
} from '../../data/MediaLibraryIndexModel';
import { folderHasVideos, mergeGroupsByTmdbId, PosterGroup } from '../../media/PosterAggregateModel';
import { DEFAULT_TMDB_API_BASE, DEFAULT_TMDB_IMAGE_BASE, matchKey, ParsedTitle, posterLayoutAvailable, PosterMatch, shownLayout, TmdbCandidate } from '../../media/TmdbModel';
import { EpisodeProgress, pickPrimaryEpisode, PrimaryPlayAction } from '../../media/TmdbDetailModel';
import { toServerAbsolute } from '../../data/HomePageModel';
import { NetworkProgressRecord } from '../../data/NetworkProgressModel';
import { NetworkProgressStore } from '../../data/NetworkProgressStore';
import { PosterWallDataSource, PosterWallView } from './PosterWallView';
import { PosterLayoutCache, PosterLayoutSnapshot } from '../../data/PosterLayoutCache';
import { HomeLayout, MaterialLevelOption } from '../../data/PreferencesModel';

const TITLE_VP: number = 20;
const LINE_VP: number = 24;
const HEADER_VP: number = Tokens.space2 + TITLE_VP + LINE_VP; // 52: 8 top padding, title, second line
const SEARCH_VP: number = 220;
const TWO_ACTIONS_VP: number = 2 * HEADER_VP + Tokens.space2;
const THREE_ACTIONS_VP: number = TWO_ACTIONS_VP + Tokens.space2 + HEADER_VP;
const CRUMB_PAD: number = 8;
const CHEVRON_VP: number = 12;
const CRUMB_FADE_VP: number = 24;
const SKELETON_COUNT: number = 8;
const SCAN_BATCH_THROTTLE_MS: number = 800;
const PERSIST_SNAPSHOT_DEBOUNCE_MS: number = 400;
const EMPTY_VIDEO_TILE_INFO: VideoTileInfo = { relativePath: '', subtitle: '', completed: false };

export interface VideoTileInfo {
  relativePath: string;
  subtitle: string;
  badge?: string;
  audioBadge?: string;
  progress?: number;
  completed: boolean;
  lastPlayedAtMs?: number;
  durationText?: string;
  thumbPath?: string;
}

@Observed
class VideoRowState {
  info: VideoTileInfo = EMPTY_VIDEO_TILE_INFO;
  selecting: boolean = false;
  selected: boolean = false;
  opening: boolean = false;
}

class FolderEntryDataSource implements IDataSource {
  private items: Array<FolderEntry> = [];
  private readonly listeners: Set<DataChangeListener> = new Set<DataChangeListener>();

  totalCount(): number { return this.items.length; }
  getData(index: number): FolderEntry { return this.items[index]; }
  registerDataChangeListener(listener: DataChangeListener): void { this.listeners.add(listener); }
  unregisterDataChangeListener(listener: DataChangeListener): void { this.listeners.delete(listener); }

  setData(next: Array<FolderEntry>): void {
    if (next.length === this.items.length && next.every((item: FolderEntry, i: number): boolean => item === this.items[i])) {
      return;
    }
    this.items = next;
    this.listeners.forEach((listener: DataChangeListener): void => listener.onDataReloaded());
  }
}

class VideoEntryDataSource implements IDataSource {
  private items: Array<VideoEntry> = [];
  private readonly states: Map<string, VideoRowState> = new Map<string, VideoRowState>();
  private readonly listeners: Set<DataChangeListener> = new Set<DataChangeListener>();

  totalCount(): number { return this.items.length; }
  getData(index: number): VideoEntry { return this.items[index]; }
  registerDataChangeListener(listener: DataChangeListener): void { this.listeners.add(listener); }
  unregisterDataChangeListener(listener: DataChangeListener): void { this.listeners.delete(listener); }

  stateOf(
    path: string,
    tileIndex: ReadonlyMap<string, VideoTileInfo>,
    selecting: boolean,
    selectedPaths: ReadonlyArray<string>,
    openingVideoKey: string
  ): VideoRowState {
    let state: VideoRowState | undefined = this.states.get(path);
    if (state === undefined) {
      state = new VideoRowState();
      state.info = tileIndex.get(path) ?? EMPTY_VIDEO_TILE_INFO;
      state.selecting = selecting;
      state.selected = selecting && selectedPaths.includes(path);
      state.opening = openingVideoKey === path;
      this.states.set(path, state);
    }
    return state;
  }

  setData(
    next: Array<VideoEntry>,
    tileIndex: ReadonlyMap<string, VideoTileInfo>,
    selecting: boolean,
    selectedPaths: ReadonlyArray<string>,
    openingVideoKey: string
  ): void {
    const same: boolean = next.length === this.items.length &&
      next.every((item: VideoEntry, i: number): boolean => item === this.items[i]);
    this.items = next;
    const keep: Set<string> = new Set<string>();
    for (const item of next) keep.add(item.relativePath);
    const stale: Array<string> = [];
    this.states.forEach((_state: VideoRowState, path: string): void => {
      if (!keep.has(path)) stale.push(path);
    });
    for (const path of stale) this.states.delete(path);
    const selectedSet: Set<string> = selecting && selectedPaths.length > 0 ? new Set<string>(selectedPaths) : new Set<string>();
    for (const item of next) {
      const path: string = item.relativePath;
      let state: VideoRowState | undefined = this.states.get(path);
      if (state === undefined) {
        state = new VideoRowState();
        this.states.set(path, state);
      }
      const info: VideoTileInfo = tileIndex.get(path) ?? EMPTY_VIDEO_TILE_INFO;
      if (state.info !== info) state.info = info;
      if (state.selecting !== selecting) state.selecting = selecting;
      const selected: boolean = selectedSet.has(path);
      if (state.selected !== selected) state.selected = selected;
      const opening: boolean = openingVideoKey === path;
      if (state.opening !== opening) state.opening = opening;
    }
    if (!same) {
      this.listeners.forEach((listener: DataChangeListener): void => listener.onDataReloaded());
    }
  }

  updateStates(
    tileIndex: ReadonlyMap<string, VideoTileInfo>,
    selecting: boolean,
    selectedPaths: ReadonlyArray<string>,
    openingVideoKey: string
  ): void {
    const selectedSet: Set<string> = selecting && selectedPaths.length > 0 ? new Set<string>(selectedPaths) : new Set<string>();
    this.states.forEach((state: VideoRowState, path: string): void => {
      const info: VideoTileInfo = tileIndex.get(path) ?? EMPTY_VIDEO_TILE_INFO;
      if (state.info !== info) state.info = info;
      if (state.selecting !== selecting) state.selecting = selecting;
      const selected: boolean = selectedSet.has(path);
      if (state.selected !== selected) state.selected = selected;
      const opening: boolean = openingVideoKey === path;
      if (state.opening !== opening) state.opening = opening;
    });
  }
}

@Component
export struct FolderContent {
  @Prop title: string = '';
  @Prop topInset: number = 0;
  @Prop bottomInset: number = 0;
  @Prop showBack: boolean = false; // narrow browse: a round back button left of the title capsule
  @Prop showSidebarButton: boolean = false; // docked collapsed: a round glass sidebar toggle left of the title capsule
  @State barHeight: number = 0;
  private crumbScroller: Scroller = new Scroller();
  private readonly bodyScroller: Scroller = new Scroller();
  private readonly scrollOffsets: Map<string, number> = new Map<string, number>();
  @State private posterCount: number = 0;
  @State private posterScope: string = '';
  @State private keyPending: boolean = true;
  private keyRequest: number = 0;
  onLocalPoster: (snapshot: PosterLayoutSnapshot) => void = () => {};
  private selectionRevision: number = 0;
  private scopePaths: Array<string> = [];
  @State private selectionMode: boolean = false;
  @State private selectedPaths: Array<string> = [];
  @Prop @Watch('viewChanged') view: FolderView = { folders: [], videos: [], exists: true };
  @Prop @Watch('refreshPosterGroups') localChildViews: Map<string, FolderView> = new Map<string, FolderView>();
  @State private scannedChildViews: Map<string, FolderView> = new Map<string, FolderView>();
  private childScanToken: number = 0;
  private childrenReady: boolean = true;
  private forceChildScan: boolean = false;
  private lastRawViewRef: FolderView | undefined = undefined;
  private lastChildrenRef: ReadonlyMap<string, FolderView> | undefined = undefined;
  private lastViewFingerprint: string = '';
  private lastChildrenFingerprint: string = '';
  private lastPosterParams: string = '';
  private lastChildScanKey: string = '';
  private persistSnapshotTimer: number = -1;
  @Prop @Watch('pathChanged') path: string = '';
  @Prop @Watch('statusChanged') status: 'loading' | 'ready' | 'permission-required' | 'error' = 'loading';
  @Prop message: string = '';
  @Prop @Watch('onRefreshingChanged') refreshing: boolean = false;
  @State private pullRefreshing: boolean = false;
  @State private refreshSpin: number = 0;
  @Prop offlinePoster: boolean = false;
  @Prop @Watch('syncVideoRowStates') openingVideoKey: string = '';
  onRefresh: () => Promise<void> = async () => {};
  @Prop @Watch('layoutChanged') layout: HomeLayout = 'compact';
  @Prop @Watch('refreshKey') posterWallEnabled: boolean = false;
  @StorageLink('posterMatchRevision') @Watch('endpointsChanged') private posterMatchRevision: number = 0;
  @Prop @Watch('endpointsChanged') posterLanguage: string = 'zh-CN';
  @Prop @Watch('endpointsChanged') tmdbApiBaseUrl: string = DEFAULT_TMDB_API_BASE;
  @Prop @Watch('endpointsChanged') tmdbImageBaseUrl: string = DEFAULT_TMDB_IMAGE_BASE;
  @Prop @Watch('snapshotChanged') posterSnapshot: PosterLayoutSnapshot | undefined = undefined;
  @State private posterKey: string = '';
  private readonly posterRows: PosterWallDataSource = new PosterWallDataSource();
  private readonly folderDataSource: FolderEntryDataSource = new FolderEntryDataSource();
  private readonly videoDataSource: VideoEntryDataSource = new VideoEntryDataSource();
  private readonly childViewCache: Map<string, Map<string, FolderView>> = new Map<string, Map<string, FolderView>>();
  private scanFrame: number = -1;
  private pendingChildViews: Map<string, FolderView> | undefined;
  private cachedVideosRef: ReadonlyArray<VideoEntry> | undefined = undefined;
  private cachedVideosKey: string = '';
  private cachedVideosList: Array<VideoEntry> = [];
  private cachedFoldersRef: ReadonlyArray<FolderEntry> | undefined = undefined;
  private cachedFoldersChildrenRef: Map<string, FolderView> | undefined = undefined;
  private cachedFoldersKey: string = '';
  private cachedFoldersList: Array<FolderEntry> = [];
  @State private posterNetworkFailed: boolean = false;
  private session: PosterSession | undefined = undefined;
  private rematchDialog: CustomDialogController | undefined = undefined;
  private alive: boolean = true;
  @Prop isNetwork: boolean = false; // network folders have no watch-time order
  @Prop @Watch('refreshPosterGroups') sortField: 'name' | 'recent' | 'year' = 'name';
  @Prop @Watch('refreshPosterGroups') sortAscending: boolean = true;
  @Prop defaultEngine: 'avplayer' | 'mpv' = 'avplayer';
  @Prop @Watch('indexTiles') tiles: Array<VideoTileInfo> = [];
  @Prop @Watch('syncActiveSeasons') historyRevision: number = 0;
  localProgressOf: (relativePath: string) => EpisodeProgress | undefined = () => undefined;
  @State private contentAlpha: number = 1;
  @State private scrolled: boolean = false;
  @State private contentOffset: number = 0;
  private previousPath: string = '';
  private enterPending: boolean = false;
  @State private widthVp: number = initialWidthVp(); // first-frame guess; onAreaChange takes over
  @StorageLink('xp_material_level') private materialLevel: MaterialLevelOption = 'adaptive';
  @StorageLink('xp_material_enabled') private materialEnabled: boolean = true;
  @State private pulse: number = 1;
  private pulseTimer: number = -1;
  private searchFocused: boolean = false;
  private focusOnExpand: boolean = false;
  @State private searchExpanded: boolean = false;
  @State @Watch('queryChanged') query: string = '';
  @State private moreMenuShown: boolean = false;
  @State sortMenuShown: boolean = false;
  @State layoutMenuShown: boolean = false;
  private fellBack: boolean = false;
  @State private tileIndex: Map<string, VideoTileInfo> = new Map<string, VideoTileInfo>();
  @Prop @Watch('rootChanged') rootId: string = '';
  @Prop serverPrefix: string = '/';
  @Prop localTargets: Array<SavedLocalFolder> = [];
  @State private copyTargetOpen: boolean = false;
  @State private fileActionBusy: boolean = false;
  private copyTargetDialog: CustomDialogController | undefined;
  private sourcePath: string = '';
  private sourceName: string = '';
  private sourceDirectory: boolean = false;
  private readonly localRepository: LocalFolderRepository = new LocalFolderRepository();
  browser: ServerBrowser = new ServerBrowser();
  onSelectionChange: (active: boolean) => void = () => {};
  onDeleted: (path: string, directory: boolean) => Promise<void> = async () => {};
  onFilesChanged: (deleted: boolean) => void = () => {};
  onOpenFolder: (path: string) => void = () => {};
  onOpenDetail: (group: PosterGroup, match: PosterMatch | undefined, posterFile?: string) => void = () => {};
  onNavigate: (path: string) => void = () => {};
  onPlay: (relativePath: string) => void = () => {};
  onPlayWith: (relativePath: string, engine: 'avplayer' | 'mpv') => void = () => {};
  onToggleWatched: (relativePath: string, watched: boolean, batch: boolean) => Promise<void> = async () => {};
  onShowInfo: (relativePath: string) => void = () => {};
  onSortChange: (field: 'name' | 'recent' | 'year', ascending: boolean) => void = () => {};
  onLayoutChange: (layout: HomeLayout) => void = () => {};
  onReauthorize: () => void = () => {};
  onRootFallback: () => void = () => {};
  onRetry: () => void = () => {};
  onEditServer: () => void = () => {};
  onOpenSettings: () => void = () => {};
  onBack: () => void = () => {};
  onBackHandlerChanged: (handler: () => boolean, active: boolean) => void = () => {};
  private readonly syncedSeasonRevision: Map<string, number> = new Map<string, number>();

  private readonly closeLayer: () => boolean = (): boolean => {
    if (this.navigationOnly()) return false;
    if (this.copyTargetOpen) this.closeCopyTarget();
    else if (this.selectionMode) { if (!this.fileActionBusy) this.exitSelection(); }
    else if (this.isCompactTools() && this.searchExpanded) this.closeSearch();
    else return false;
    return true;
  };

  private exitSelection(): void {
    if (!this.selectionMode) return;
    this.selectionRevision++;
    this.onSelectionChange(false);
    this.scopePaths = [];
    this.selectionMode = false;
    this.selectedPaths = [];
    this.syncBodyDataSources();
  }

  private toggleSelected(path: string): void {
    if (this.fileActionBusy) return;
    if (this.selectedPaths.includes(path)) {
      this.selectedPaths = this.selectedPaths.filter((p: string): boolean => p !== path);
    } else {
      this.selectedPaths = this.selectedPaths.concat([path]);
    }
    this.syncVideoRowStates();
  }

  private beginSelection(path: string): void {
    if (this.refreshing || this.openingVideoKey !== '' || this.fileActionBusy) return;
    this.scopePaths = this.shownVideos().map((v: VideoEntry): string => v.relativePath);
    if (!this.scopePaths.includes(path)) return;
    this.selectedPaths = [path];
    this.selectionMode = true;
    this.syncBodyDataSources();
    this.onSelectionChange(true);
  }

  private batch(watched?: boolean): void {
    if (this.refreshing || !this.selectionMode || !this.selectedPaths.length || this.transferBlocksFileAction()) return;
    const targets: Array<string> = this.selectedPaths.slice();
    const revision: number = this.selectionRevision;
    const root: string = this.rootId, path: string = this.path, prefix: string = this.serverPrefix;
    const network: boolean = this.isNetwork;
    const current = (): boolean => this.alive && this.selectionMode && revision === this.selectionRevision &&
      this.rootId === root && this.path === path && this.isNetwork === network &&
      (!network || (prefix === this.serverPrefix && this.browser.ownsServer(root)));
    const run = async (): Promise<void> => {
      if (!current() || this.transferBlocksFileAction()) return;
      this.fileActionBusy = true;
      const failed: Array<string> = [];
      try {
        for (let index: number = 0; index < targets.length; index++) {
          const target: string = targets[index];
          if (!current()) return;
          try {
            if (watched === undefined) {
              if (NetworkCopyManager.hasActive()) { failed.push(target); continue; }
              await this.deleteTarget(target, false);
              if (!current()) return;
              await this.onDeleted(target, false);
            } else await this.onToggleWatched(target, watched, true);
          } catch (error) {
            if (!current()) return;
            if (!network && (error as Error).message === 'FOLDER_PERMISSION_FAILED') {
              for (let i: number = index; i < targets.length; i++) failed.push(targets[i]);
              this.getUIContext().showAlertDialog({ title: '需要写入授权', message: '删除已停止，请重新选择此文件夹以授予写入权限。',
                primaryButton: { value: '取消', action: () => {} },
                secondaryButton: { value: '重新授权', action: () => { if (current()) this.onReauthorize(); } } });
              break;
            }
            failed.push(target);
          }
        }
        if (!current()) return;
        if (watched === undefined && failed.length > 0) {
          const deleted: Set<string> = new Set(targets);
          for (const item of failed) deleted.delete(item);
          this.scopePaths = this.scopePaths.filter((p: string): boolean => !deleted.has(p));
        }
        if (failed.length > 0) {
          this.selectedPaths = failed;
          this.syncVideoRowStates();
          this.toast(`成功 ${targets.length - failed.length} 项，未完成 ${failed.length} 项，已保留供重试`);
        } else this.exitSelection();
        if (failed.length !== targets.length) {
          this.childViewCache.clear();
          this.lastChildScanKey = '';
          this.onFilesChanged(watched === undefined);
        }
      } finally { this.fileActionBusy = false; }
    };
    if (watched !== undefined) { void run(); return; }
    this.getUIContext().showAlertDialog({
      title: `永久删除所选 ${targets.length} 项？`,
      message: (network ? '将从服务器永久删除，无法恢复。' : '将从本地永久删除，无法恢复。') +
        '\n' + this.title + '\n' + targets.join('\n'),
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: { value: '删除', fontColor: Tokens.danger, action: () => { void run(); } }
    });
  }

  private scrollKey(path: string = this.path): string { return `${this.rootId}:${path}`; }

  private saveScrollOffset(path: string): void {
    try { this.scrollOffsets.set(this.scrollKey(path), this.bodyScroller.currentOffset().yOffset); } catch (_) {}
  }

  private restoreScrollOffset(): void {
    const y: number = this.scrollOffsets.get(this.scrollKey()) ?? 0;
    try { this.bodyScroller.scrollTo({ xOffset: 0, yOffset: y, animation: false }); } catch (_) {}
  }

  // Only handle events bubbling from this folder, outside text editing and modal UI.
  private folderShortcut(event: KeyEvent): boolean {
    if (event.type !== KeyType.Down || this.searchFocused || this.navigationOnly() || this.copyTargetOpen ||
      this.fileActionBusy || this.moreMenuShown || this.sortMenuShown || this.layoutMenuShown ||
      !event.getModifierKeyState?.(['Ctrl']) || event.getModifierKeyState?.(['Shift']) ||
      event.getModifierKeyState?.(['Alt'])) return false;
    if (event.keyCode === KeyCode.KEYCODE_A && this.selectionMode) {
      this.selectedPaths = this.scopePaths.slice();
      this.syncVideoRowStates();
      return true;
    }
    if (event.keyCode !== KeyCode.KEYCODE_F || this.selectionMode) return false;
    if (this.isCompactTools() && !this.searchExpanded) {
      this.focusOnExpand = true;
      this.openSearch();
    } else {
      this.getUIContext().getFocusController().requestFocus('folder-search');
    }
    return true;
  }

  private openSearch(): void {
    this.getUIContext().animateTo({ curve: Motion.springList }, () => { this.searchExpanded = true; });
  }

  private closeSearch(): void {
    this.getUIContext().animateTo({ curve: Motion.springList }, () => { this.searchExpanded = false; });
    this.query = '';
  }
  onShowSidebar: () => void = () => {};

  aboutToAppear(): void {
    this.alive = true;
    this.onBackHandlerChanged(this.closeLayer, true);
    this.barHeight = this.topInset + Tokens.space3 + HEADER_VP;
    this.posterRows.setGroupTransform((groups: ReadonlyArray<PosterGroup>): Array<PosterGroup> =>
      this.transformPosterGroups(groups));
    this.posterRows.setOnGroupsApplied((): void => {
      this.persistPosterSnapshot();
      if (this.effectiveSort() === 'year') this.triggerYearBackfill();
    });
    if (this.posterWallEnabled) {
      // Synchronous key peek: a remount must not flash the compact list while the vault resolves.
      this.posterKey = peekTmdbKey() ?? '';
      this.keyPending = !isTmdbKeyLoaded();
    }
    this.refreshKey();
    this.previousPath = this.path;
    this.indexTiles();
    this.checkFallback();
    this.snapshotChanged();
    this.refreshChildViews();
    this.syncBodyDataSources();
  }

  aboutToDisappear(): void {
    if (this.persistSnapshotTimer >= 0) this.persistPosterSnapshot();
    this.clearPersistSnapshotTimer();
    this.exitSelection();
    this.onBackHandlerChanged(this.closeLayer, false);
    this.alive = false;
    clearTimeout(this.pulseTimer);
    this.pulseTimer = -1;
    this.childScanToken += 1;
    this.lastChildScanKey = '';
    clearTimeout(this.scanFrame);
    this.scanFrame = -1;
    this.syncedSeasonRevision.clear();
    this.pendingChildViews = undefined;
    this.posterRows.cancelFrame();
    this.dropPosterSession();
    this.closeCopyTarget();
  }

  private closeCopyTarget(): void {
    this.copyTargetOpen = false;
    this.copyTargetDialog?.close();
  }

  private transferBlocksFileAction(): boolean {
    if (!this.fileActionBusy && !NetworkCopyManager.hasActive()) return false;
    this.toast('已有传输任务进行中');
    return true;
  }

  private toast(message: string): void {
    try { this.getUIContext().getPromptAction().showToast({ message }); } catch (error) { /* view already gone: the notification reports the result */ }
  }

  private remotePath(path: string): string {
    return this.serverPrefix.replace(/\/+$/, '') + '/' + path.replace(/^\/+/, '');
  }

  private confirmDelete(path: string, name: string, directory: boolean): void {
    if (this.transferBlocksFileAction()) return;
    const rootId: string = this.rootId;
    const currentPath: string = this.path;
    const network: boolean = this.isNetwork;
    this.getUIContext().showAlertDialog({
      title: '永久删除 ' + name + '？',
      message: network ? '将从服务器永久删除此项目及全部内容，无法恢复。' : '将永久删除此项目及全部内容，无法恢复。',
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: { value: '删除', fontColor: Tokens.danger, action: () => {
        if (rootId === this.rootId && currentPath === this.path && network === this.isNetwork) void this.removeEntry(path, directory);
      } }
    });
  }

  private async deleteTarget(path: string, directory: boolean): Promise<void> {
    if (this.isNetwork) {
      if (!this.browser.ownsServer(this.rootId)) throw new Error('NETWORK_SESSION_CLOSED');
      await this.browser.deleteEntry(this.remotePath(path), directory);
    } else {
      await this.localRepository.deleteLocalEntry(this.rootId, path, directory,
        (this.getUIContext().getHostContext() as common.UIAbilityContext).cacheDir);
    }
  }

  private async removeEntry(path: string, directory: boolean): Promise<void> {
    if (this.transferBlocksFileAction()) return;
    const rootId: string = this.rootId;
    const network: boolean = this.isNetwork;
    this.fileActionBusy = true;
    try {
      await this.deleteTarget(path, directory);
      if (rootId === this.rootId) {
        this.childViewCache.clear();
        this.lastChildScanKey = '';
        await this.onDeleted(path, directory);
        if (this.alive && rootId === this.rootId) this.onFilesChanged(true);
      }
    } catch (error) {
      if (!network && (error as Error).message === 'FOLDER_PERMISSION_FAILED') {
        this.getUIContext().showAlertDialog({ title: '需要写入授权', message: '请重新选择此文件夹以授予写入权限。',
          primaryButton: { value: '取消', action: () => {} }, secondaryButton: { value: '重新授权', action: () => this.onReauthorize() } });
      } else {
        this.getUIContext().getPromptAction().showToast({ message: '删除未完成，请刷新后确认剩余文件' });
        if (rootId === this.rootId) this.onRetry();
      }
    } finally { this.fileActionBusy = false; }
  }

  private chooseCopy(path: string, name: string, directory: boolean): void {
    if (this.fileActionBusy) {
      this.toast('已有传输任务进行中');
      return;
    }
    this.sourcePath = this.remotePath(path);
    this.sourceName = name;
    this.sourceDirectory = directory;
    this.copyTargetOpen = true;
    this.copyTargetDialog = new CustomDialogController({
      builder: LocalTargetSheet({ folders: this.localTargets,
        onClose: () => { this.copyTargetOpen = false; }, onSelect: (uri?: string) => { void this.copyTo(uri); } }),
      customStyle: true, alignment: DialogAlignment.Center,
      onWillDismiss: (action: DismissDialogAction): void => { this.copyTargetOpen = false; action.dismiss(); }
    });
    this.copyTargetDialog.open();
  }

  private async copyTo(uri?: string): Promise<void> {
    this.copyTargetOpen = false;
    const rootId: string = this.rootId;
    const path: string = this.sourcePath, name: string = this.sourceName, directory: boolean = this.sourceDirectory;
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.fileActionBusy = true;
    try {
      let targetUri: string | undefined;
      let targetFolderName: string = '';
      let destination: string | undefined;
      try {
        if (uri === undefined) {
          const picked = await this.localRepository.pickWritableFolder(ctx);
          targetUri = picked?.uri;
          targetFolderName = picked?.title ?? '';
          destination = picked?.path;
        } else {
          destination = await this.localRepository.writablePath(uri);
          targetUri = uri;
          targetFolderName = this.localTargets.find((entry: SavedLocalFolder): boolean => entry.uri === uri)?.title ??
            displayNameFromUri(uri);
        }
      }
      catch (error) { recordCopyFailure(COPY_STAGE_PERMISSION, error as Object); throw error as Error; }
      if (destination === undefined || targetUri === undefined || !this.alive || rootId !== this.rootId || !this.browser.ownsServer(rootId)) return;
      const activeServer = this.browser.activeServer();
      if (activeServer !== undefined) {
        const hadActive: boolean = NetworkCopyManager.hasActive();
        await NetworkCopyQueue.get(ctx).enqueueNetworkEntry(
          activeServer.id,
          getServerProtocol(activeServer),
          path,
          name,
          directory,
          targetUri,
          targetFolderName
        );
        this.toast(hadActive ? '已加入复制队列' : '已开始复制');
        return;
      }
      const target: string = destination;
      this.toast('已开始复制');
      await NetworkCopyManager.runTracked(ctx, name, (task: NetworkCopyManager): Promise<void> =>
        this.browser.copyEntry(path, name, directory, target, task));
      this.toast('复制完成');
    } catch (error) {
      const message: string = (error as Error).message;
      if (message === 'FOLDER_PERMISSION_FAILED' && uri !== undefined && this.alive) {
        this.getUIContext().showAlertDialog({ title: '需要写入授权', message: '请重新选择此文件夹以授予写入权限。',
          primaryButton: { value: '取消', action: () => {} }, secondaryButton: { value: '重新授权', action: () => { void this.copyTo(); } } });
      } else {
        this.toast(message === 'FOLDER_WRITE_BLOCKED' || message === 'FOLDER_PERMISSION_FAILED' ?
          '系统拒绝写入，请稍后重试或选择其他目录' : message === 'NETWORK_COPY_BUSY' ? '已有传输任务进行中' :
          message === 'NETWORK_COPY_CANCELLED' ? '已取消' : '复制未完成');
      }
    } finally {
      this.fileActionBusy = false;
    }
  }

  pathChanged(): void {
    this.saveScrollOffset(this.previousPath);
    this.scrolled = false;
    this.exitSelection();
    this.closeCopyTarget();
    this.posterNetworkFailed = false;
    this.posterScope = '';
    this.lastRawViewRef = undefined;
    this.lastChildrenRef = undefined;
    this.lastViewFingerprint = '';
    this.lastChildrenFingerprint = '';
    this.lastPosterParams = '';
    this.dropPosterSession();
    const nextDepth: number = breadcrumb(this.path).length;
    const prevDepth: number = breadcrumb(this.previousPath).length;
    this.contentOffset = nextDepth >= prevDepth ? 10 : -10;
    this.previousPath = this.path;
    this.contentAlpha = 0.35;
    this.enterPending = true;
    if (this.status !== 'loading') this.playEnter(); // local listings are synchronous; network ones wait for statusChanged
    this.searchExpanded = false;
    this.query = '';
    this.fellBack = false;
    this.checkFallback();
    const viewDir: string | undefined = UIUtils.getTarget(this.view).dirPath;
    if (this.isNetwork || viewDir === undefined || viewDir === this.path) {
      this.refreshChildViews();
    }
    this.syncBodyDataSources();
  }

  statusChanged(): void {
    this.checkFallback();
    if (this.status === 'ready' && this.enterPending) this.playEnter();
    if (this.status !== 'ready') this.scrolled = false;
    if (this.navigationOnly()) this.exitSelection();
    this.refreshChildViews();
  }

  private playEnter(): void {
    this.enterPending = false;
    this.restoreScrollOffset();
    this.getUIContext().animateTo({ curve: Motion.springList }, () => { this.contentOffset = 0; this.contentAlpha = 1; });
  }

  rootChanged(): void {
    this.scrolled = false;
    this.exitSelection();
    this.posterScope = '';
    this.lastRawViewRef = undefined;
    this.lastChildrenRef = undefined;
    this.lastViewFingerprint = '';
    this.lastChildrenFingerprint = '';
    this.lastPosterParams = '';
    this.dropPosterSession();
    this.posterNetworkFailed = false;
    this.contentAlpha = 0;
    this.getUIContext().animateTo({ duration: Motion.fadeNormal, curve: Curve.EaseOut }, () => { this.contentAlpha = 1; });
    const viewDir: string | undefined = UIUtils.getTarget(this.view).dirPath;
    if (this.isNetwork || viewDir === undefined || viewDir === this.path) {
      this.refreshChildViews();
    }
    this.syncBodyDataSources();
  }

  layoutChanged(): void {
    this.scrolled = false;
    if (this.layoutNow() !== 'poster') this.posterNetworkFailed = false;
    this.contentAlpha = 0;
    this.getUIContext().animateTo({ duration: 180, curve: Curve.EaseOut }, () => { this.contentAlpha = 1; });
    this.refreshChildViews();
    this.syncBodyDataSources();
  }

  queryChanged(): void {
    this.syncBodyDataSources();
    this.refreshPosterGroups();
  }

  private syncBodyDataSources(): void {
    this.folderDataSource.setData(this.shownFolders());
    this.videoDataSource.setData(
      this.shownVideos(),
      this.tileIndex,
      this.selectionMode,
      this.selectedPaths,
      this.openingVideoKey
    );
  }

  private syncVideoRowStates(): void {
    this.videoDataSource.updateStates(this.tileIndex, this.selectionMode, this.selectedPaths, this.openingVideoKey);
  }

  private videoStateOf(relativePath: string): VideoRowState {
    return this.videoDataSource.stateOf(
      relativePath,
      this.tileIndex,
      this.selectionMode,
      this.selectedPaths,
      this.openingVideoKey
    );
  }

  viewChanged(): void {
    if (this.selectionMode && !this.fileActionBusy) {
      this.scopePaths = this.shownVideos().map((v: VideoEntry): string => v.relativePath);
      const available: Set<string> = new Set(this.scopePaths);
      this.selectedPaths = this.selectedPaths.filter((p: string): boolean => available.has(p));
      if (!this.scopePaths.length) this.exitSelection();
    }
    this.checkFallback();
    this.refreshChildViews();
    this.syncBodyDataSources();
  }

  endpointsChanged(): void {
    this.dropPosterSession();
    this.posterNetworkFailed = false;
    this.posterRows.clearPosters();
    this.posterRows.retryVisible((g: PosterGroup): void => this.requestGroupPoster(g));
  }

  // Controller ruling R1: a missing folder sends the page back to the root, once.
  checkFallback(): void {
    if (this.status === 'ready' && !this.view.exists) {
      if (!this.fellBack) {
        this.fellBack = true;
        this.onRootFallback();
      }
    } else {
      this.fellBack = false;
    }
  }

  private shownVideos(): Array<VideoEntry> {
    const rawVideos: ReadonlyArray<VideoEntry> = UIUtils.getTarget(this.view.videos);
    const key: string = this.selectionMode
      ? `sel|${this.scopePaths.join('\u0001')}`
      : `q|${this.query}`;
    if (this.cachedVideosRef === rawVideos && this.cachedVideosKey === key) {
      return this.cachedVideosList;
    }
    const scope: Set<string> | undefined = this.selectionMode ? new Set(this.scopePaths) : undefined;
    const result: Array<VideoEntry> = rawVideos.filter((v: VideoEntry): boolean =>
      scope !== undefined ? scope.has(v.relativePath) : matchesQuery(v.name, this.query));
    this.cachedVideosRef = rawVideos;
    this.cachedVideosKey = key;
    this.cachedVideosList = result;
    return result;
  }

  private shownFolders(): Array<FolderEntry> {
    if (this.selectionMode) return [];
    const rawFolders: ReadonlyArray<FolderEntry> = UIUtils.getTarget(this.view.folders);
    const childrenRef: Map<string, FolderView> = UIUtils.getTarget(this.scannedChildViews);
    const key: string = `${this.isNetwork ? '1' : '0'}|${this.query}`;
    if (this.cachedFoldersRef === rawFolders &&
      this.cachedFoldersChildrenRef === childrenRef &&
      this.cachedFoldersKey === key) {
      return this.cachedFoldersList;
    }
    const result: Array<FolderEntry> = rawFolders.filter((f: FolderEntry): boolean =>
      matchesQuery(f.name, this.query) && (!this.isNetwork || folderHasVideos(f.path, this.scannedChildViews) !== false));
    this.cachedFoldersRef = rawFolders;
    this.cachedFoldersChildrenRef = childrenRef;
    this.cachedFoldersKey = key;
    this.cachedFoldersList = result;
    return result;
  }

  private folderVideoCount(folder: FolderEntry): number {
    return this.isNetwork && folderHasVideos(folder.path, this.scannedChildViews) === false ? 0 : folder.videoCount;
  }

  indexTiles(): void {
    const m: Map<string, VideoTileInfo> = new Map<string, VideoTileInfo>();
    this.tiles.forEach((t: VideoTileInfo): void => { m.set(t.relativePath, t); });
    this.tileIndex = m;
    this.videoDataSource.updateStates(m, this.selectionMode, this.selectedPaths, this.openingVideoKey);
    this.posterRows.setTiles(m);
    this.syncActiveSeasons();
  }

  syncActiveSeasons(): void {
    const session: PosterSession | undefined = this.session;
    if (session === undefined || this.layoutNow() !== 'poster') return;
    this.posterRows.forEachGroup((g: PosterGroup): void => {
      if (g.kind === 'tv' && g.seasons.length > 1) {
        void this.syncGroupSeason(session, g);
      }
    });
  }

  private async syncGroupSeason(session: PosterSession, g: PosterGroup): Promise<void> {
    if (g.kind !== 'tv' || g.seasons.length <= 1) return;
    const rev: number = this.historyRevision;
    if (this.syncedSeasonRevision.get(g.matchKey) === rev) return;
    if (!this.isNetwork) {
      let hasProgress: boolean = false;
      for (const season of g.seasons) {
        for (const ep of season.episodes) {
          const p: EpisodeProgress | undefined = this.localProgressOf(ep.video.relativePath);
          if (p !== undefined && (p.completed || p.positionMs > 0)) {
            hasProgress = true;
            break;
          }
        }
        if (hasProgress) break;
      }
      this.syncedSeasonRevision.set(g.matchKey, rev);
      if (!hasProgress) {
        session.setPreferredSeason(g.matchKey, undefined);
        return;
      }
      const primary: PrimaryPlayAction | undefined = pickPrimaryEpisode(
        g.seasons,
        (relativePath: string): EpisodeProgress | undefined => this.localProgressOf(relativePath)
      );
      session.setPreferredSeason(g.matchKey, primary?.season);
      return;
    }
    const store: NetworkProgressStore | undefined = this.browser.progressStore;
    if (store === undefined) return;
    const rootId: string = this.rootId;
    const prefix: string = this.serverPrefix;
    const allRecords: ReadonlyArray<NetworkProgressRecord> = await store.loadAll();
    if (!this.alive || this.session !== session || this.rootId !== rootId) return;
    if (allRecords.length === 0) {
      this.syncedSeasonRevision.set(g.matchKey, rev);
      session.setPreferredSeason(g.matchKey, undefined);
      return;
    }
    const recordByKey: Map<string, NetworkProgressRecord> = new Map<string, NetworkProgressRecord>();
    for (const rec of allRecords) recordByKey.set(rec.key, rec);
    const relPaths: Array<string> = [];
    for (const season of g.seasons) {
      for (const ep of season.episodes) relPaths.push(ep.video.relativePath);
    }
    const progressMap: Map<string, EpisodeProgress> = new Map<string, EpisodeProgress>();
    let hasProgress: boolean = false;
    await Promise.all(relPaths.map(async (relPath: string): Promise<void> => {
      const remotePath: string = toServerAbsolute(prefix, relPath);
      const key: string = await store.key(rootId, remotePath);
      const loaded: NetworkProgressRecord | undefined = recordByKey.get(key);
      if (loaded !== undefined && (loaded.completed || loaded.positionMs > 0)) {
        hasProgress = true;
        progressMap.set(relPath, {
          positionMs: loaded.positionMs,
          durationMs: loaded.durationMs,
          completed: loaded.completed,
          updatedAtMs: loaded.updatedAt
        });
      }
    }));
    if (!this.alive || this.session !== session || this.rootId !== rootId) return;
    this.syncedSeasonRevision.set(g.matchKey, rev);
    if (!hasProgress) {
      session.setPreferredSeason(g.matchKey, undefined);
      return;
    }
    const primary: PrimaryPlayAction | undefined = pickPrimaryEpisode(
      g.seasons,
      (relativePath: string): EpisodeProgress | undefined => progressMap.get(relativePath)
    );
    session.setPreferredSeason(g.matchKey, primary?.season);
  }

  private infoOf(relativePath: string): VideoTileInfo {
    const found: VideoTileInfo | undefined = this.tileIndex.get(relativePath);
    return found ?? EMPTY_VIDEO_TILE_INFO;
  }

  private effectiveSort(): 'name' | 'recent' | 'year' {
    if (this.sortField === 'year') return this.layoutNow() === 'poster' ? 'year' : 'name';
    return this.isNetwork ? 'name' : this.sortField;
  }

  private effectiveAscending(): boolean {
    if (this.sortField === 'year' && this.layoutNow() !== 'poster') return defaultAscending('name');
    return this.isNetwork && this.sortField === 'recent' ? defaultAscending('name') : this.sortAscending;
  }

  private checkIcon(on: boolean): SymbolGlyphModifier | undefined {
    return on ? new SymbolGlyphModifier($r('sys.symbol.checkmark')) : undefined;
  }

  private sortItem(field: 'name' | 'recent' | 'year', text: string): MenuElement {
    const on: boolean = this.effectiveSort() === field;
    return {
      value: on ? `${text}（${this.effectiveAscending() ? '升序' : '降序'}）` : text,
      symbolIcon: this.checkIcon(on),
      action: (): void => this.onSortChange(field, on ? !this.effectiveAscending() : defaultAscending(field))
    };
  }

  private sortItems(): Array<MenuElement> {
    const items: Array<MenuElement> = [this.sortItem('name', '名称')];
    if (!this.isNetwork) items.push(this.sortItem('recent', '最近观看'));
    if (this.layoutNow() === 'poster') items.push(this.sortItem('year', '发布年份'));
    return items;
  }

  // The key is only looked up while the feature is on, so with it off the vault is never touched.
  refreshKey(): void {
    const request: number = ++this.keyRequest;
    if (!this.posterWallEnabled) {
      this.keyPending = false;
      const hadKey: boolean = this.posterKey !== '';
      this.posterKey = '';
      this.posterNetworkFailed = false;
      if (hadKey) this.endpointsChanged();
      this.refreshChildViews();
      return;
    }
    void loadTmdbKey().then((key: string | undefined): void => {
      if (!this.alive) return;
      if (request !== this.keyRequest) return;
      const initial: boolean = this.keyPending;
      this.keyPending = false;
      const nextKey: string = key ?? '';
      const changed: boolean = nextKey !== this.posterKey;
      this.posterKey = nextKey;
      if (initial) {
        // First key resolution must not erase a restored wall or its localized sort keys.
        this.posterRows.retryVisible((g: PosterGroup): void => this.requestGroupPoster(g));
      } else if (changed) this.endpointsChanged();
      this.refreshChildViews();
    });
  }

  private unwrapFolderView(view: FolderView): FolderView {
    const raw: FolderView = UIUtils.getTarget(view);
    const folders: ReadonlyArray<FolderEntry> = UIUtils.getTarget(raw.folders).map((f: FolderEntry): FolderEntry => UIUtils.getTarget(f));
    const videos: ReadonlyArray<VideoEntry> = UIUtils.getTarget(raw.videos).map((v: VideoEntry): VideoEntry => {
      const rv: VideoEntry = UIUtils.getTarget(v);
      return rv.subtitlePaths === undefined ? rv : {
        name: rv.name,
        relativePath: rv.relativePath,
        size: rv.size,
        subtitlePaths: UIUtils.getTarget(rv.subtitlePaths).slice(),
        networkProgress: rv.networkProgress === undefined ? undefined : UIUtils.getTarget(rv.networkProgress)
      };
    });
    return { folders, videos, exists: raw.exists };
  }

  private activeChildViews(): Map<string, FolderView> {
    // Rebuild from plain snapshot entries so ArkUI V1 @Prop Map deep-copy/proxy bugs never drop local subfolders.
    if (!this.isNetwork) {
      const entries: ReadonlyArray<ChildFolderSnapshotEntry> | undefined = UIUtils.getTarget(this.view).localChildEntries;
      if (entries !== undefined) {
        const result: Map<string, FolderView> = new Map<string, FolderView>();
        for (const entry of UIUtils.getTarget(entries)) {
          const rawEntry: ChildFolderSnapshotEntry = UIUtils.getTarget(entry);
          result.set(rawEntry.path, this.unwrapFolderView(rawEntry.view));
        }
        return result;
      }
    }
    // The worker cannot clone ArkUI's observation proxies, so it gets the underlying objects.
    return UIUtils.getTarget(this.isNetwork ? this.scannedChildViews : this.localChildViews);
  }

  private childScanKey(): string {
    return `${this.rootId}|${this.path}|${this.view.folders.map((f: FolderEntry): string => f.path).join('|')}`;
  }

  snapshotChanged(): void {
    const snap: PosterLayoutSnapshot | undefined = this.posterSnapshot;
    if (snap === undefined) return;
    const scope: string = `${this.rootId}|${this.path}`;
    if (snap.scopeKey !== scope || snap.kind !== (this.isNetwork ? 'server' : 'local')) return;
    this.posterRows.hydrateFromSnapshot(scope, snap);
  }

  private showingCachedPoster(): boolean {
    return this.posterSnapshot !== undefined &&
      this.posterSnapshot.scopeKey === `${this.rootId}|${this.path}` &&
      this.view.videos.length === 0 && this.view.folders.length === 0 &&
      this.layout === 'poster' && this.posterWallEnabled;
  }

  private clearPersistSnapshotTimer(): void {
    clearTimeout(this.persistSnapshotTimer);
    this.persistSnapshotTimer = -1;
  }

  private schedulePersistPosterSnapshot(): void {
    this.clearPersistSnapshotTimer();
    if (!this.alive) return;
    this.persistSnapshotTimer = setTimeout((): void => {
      this.persistSnapshotTimer = -1;
      this.persistPosterSnapshot();
    }, PERSIST_SNAPSHOT_DEBOUNCE_MS);
  }

  private persistPosterSnapshot(): void {
    this.clearPersistSnapshotTimer();
    if (!this.alive || this.layoutNow() !== 'poster' || this.status !== 'ready' ||
      this.query.trim() !== '' || this.rootId === '') return;
    if (this.posterScope !== `${this.isNetwork ? 'server' : 'local'}|${this.rootId}|${this.path}`) return;
    // Degraded-snapshot guard: never persist a wall built before the subfolder scan landed.
    if (this.isNetwork && !this.childrenReady && this.view.folders.length > 0) return;
    const raw: FolderView = UIUtils.getTarget(this.view);
    if (!this.isNetwork && raw.dirPath !== undefined && raw.dirPath !== this.path) return;
    if (!this.isNetwork && raw.folders.length > 0 && this.activeChildViews().size === 0) return;
    const host: common.Context | undefined = this.getUIContext().getHostContext();
    if (host === undefined) return;
    const snapshot: PosterLayoutSnapshot | undefined = this.posterRows.exportSnapshot(
      this.isNetwork ? 'server' : 'local', this.rootId, this.path);
    if (snapshot !== undefined) {
      if (!this.isNetwork) this.onLocalPoster(snapshot);
      void PosterLayoutCache.of((host as common.UIAbilityContext).cacheDir).save(snapshot, this.childrenReady);
    }
  }

  private posterGroupMatchesQuery(group: PosterGroup, query: string): boolean {
    const localized: string = this.posterRows.titleOf(group.matchKey) ?? '';
    if (localized !== '' && matchesQuery(localized, query)) return true;
    if (matchesQuery(group.title, query)) return true;
    if (matchesQuery(group.parsed.query, query)) return true;
    if (group.folder !== undefined && matchesQuery(group.folder.name, query)) return true;
    if (group.video !== undefined && matchesQuery(group.video.name, query)) return true;
    for (const season of group.seasons) {
      for (const ep of season.episodes) {
        if (matchesQuery(ep.video.name, query)) return true;
      }
    }
    return false;
  }

  private posterGroupOrderKey(group: PosterGroup): string {
    return (this.posterRows.titleOf(group.matchKey) ?? group.title).toLowerCase();
  }

  private posterGroupRecentScore(group: PosterGroup): number {
    const year: number = group.parsed.year ?? 0;
    if (group.video !== undefined) {
      const info: VideoTileInfo | undefined = this.tileIndex.get(group.video.relativePath);
      return info?.lastPlayedAtMs ?? year;
    }
    let best: number = year;
    for (const season of group.seasons) {
      for (const ep of season.episodes) {
        const info: VideoTileInfo | undefined = this.tileIndex.get(ep.video.relativePath);
        const score: number = info?.lastPlayedAtMs ?? year;
        if (score > best) best = score;
      }
    }
    return best;
  }

  private posterGroupYear(group: PosterGroup): number | undefined {
    return this.session?.yearOf(group.matchKey) ?? group.parsed.year;
  }

  private transformPosterGroups(groups: ReadonlyArray<PosterGroup>): Array<PosterGroup> {
    const merged: Array<PosterGroup> = mergeGroupsByTmdbId(groups,
      (key: string): PosterMatch | undefined => this.session?.matchOf(key));
    this.posterRows.recordMergedGroups(merged);
    const q: string = this.query.trim();
    const filtered: Array<PosterGroup> = q === ''
      ? merged
      : merged.filter((g: PosterGroup): boolean => this.posterGroupMatchesQuery(g, q));
    this.posterScope = `${this.isNetwork ? 'server' : 'local'}|${this.rootId}|${this.path}`;
    this.posterCount = filtered.length;
    const effSort: 'name' | 'recent' | 'year' = this.effectiveSort();
    const dir: number = this.effectiveAscending() ? 1 : -1;
    const byRecent: boolean = effSort === 'recent';
    const byYear: boolean = effSort === 'year';
    return filtered.slice().sort((a: PosterGroup, b: PosterGroup): number => {
      if (byYear) {
        const ya: number | undefined = this.posterGroupYear(a);
        const yb: number | undefined = this.posterGroupYear(b);
        if (ya !== yb) {
          if (ya === undefined) return 1;
          if (yb === undefined) return -1;
          return (ya - yb) * dir;
        }
        return this.posterGroupOrderKey(a).localeCompare(this.posterGroupOrderKey(b));
      }
      if (byRecent) {
        const diff: number = this.posterGroupRecentScore(a) - this.posterGroupRecentScore(b);
        if (diff !== 0) return diff * dir;
      }
      return this.posterGroupOrderKey(a).localeCompare(this.posterGroupOrderKey(b)) * dir;
    });
  }

  refreshPosterGroups(): void {
    if (this.showingCachedPoster()) {
      this.snapshotChanged();
      return;
    }
    if (this.layoutNow() !== 'poster' || this.status !== 'ready') return;
    const raw: FolderView = UIUtils.getTarget(this.view);
    if (!this.isNetwork && raw.dirPath !== undefined && raw.dirPath !== this.path) return;
    if (this.isNetwork && !this.childrenReady && raw.folders.length > 0 && this.snapshotDisplayed()) {
      // Keep the cached wall on screen instead of collapsing folders to icons while the scan runs.
      if (this.posterScope !== `server|${this.rootId}|${this.path}`) this.snapshotChanged();
      return;
    }
    const params: string = this.posterParams();
    if (!this.isNetwork && raw === this.lastRawViewRef && params === this.lastPosterParams) {
      return;
    }
    const children: Map<string, FolderView> = this.activeChildViews();
    if (this.isNetwork && raw === this.lastRawViewRef && children === this.lastChildrenRef && params === this.lastPosterParams) {
      return;
    }
    const viewFp: string = folderViewFingerprint(raw);
    const childFp: string = childViewsFingerprint(children);
    if (viewFp === this.lastViewFingerprint && childFp === this.lastChildrenFingerprint &&
      params === this.lastPosterParams) {
      this.lastRawViewRef = raw;
      this.lastChildrenRef = children;
      return; // e.g. playback-progress-only refresh: nothing the wall depends on changed
    }
    this.lastRawViewRef = raw;
    this.lastChildrenRef = children;
    this.lastViewFingerprint = viewFp;
    this.lastChildrenFingerprint = childFp;
    this.lastPosterParams = params;
    this.posterRows.update(this.isNetwork ? 'server' : 'local', this.rootId, this.path,
      this.unwrapFolderView(raw), children, this.query.trim() !== '');
    if (this.effectiveSort() === 'year') this.triggerYearBackfill();
  }

  private posterParams(): string {
    return `${this.isNetwork ? 'server' : 'local'}|${this.rootId}|${this.path}|${this.sortField}|` +
      `${this.sortAscending}|${this.query.trim()}|${this.childrenReady}|${this.posterKey !== ''}`;
  }

  private shouldSkipL2Reaggregate(storedUpdatedAt: number, forced: boolean, views: Map<string, FolderView>): boolean {
    if (forced || !this.isNetwork || this.layoutNow() !== 'poster' || this.query.trim() !== '') return false;
    const snap: PosterLayoutSnapshot | undefined = this.posterSnapshot;
    if (snap === undefined || !this.snapshotDisplayed() || snap.groups.length === 0) return false;
    if (this.posterScope !== `server|${this.rootId}|${this.path}`) return false;
    if (storedUpdatedAt > snap.updatedAt) return false;
    const raw: FolderView = UIUtils.getTarget(this.view);
    this.lastRawViewRef = raw;
    this.lastChildrenRef = views;
    this.lastViewFingerprint = folderViewFingerprint(raw);
    this.lastChildrenFingerprint = childViewsFingerprint(views);
    this.lastPosterParams = this.posterParams();
    return true;
  }

  private snapshotDisplayed(): boolean {
    return this.posterSnapshot !== undefined && this.posterSnapshot.scopeKey === `${this.rootId}|${this.path}` &&
      this.posterSnapshot.kind === 'server';
  }

  private normalizedChildFingerprint(children: ReadonlyMap<string, FolderView>): string {
    const norm: Map<string, FolderView> = new Map<string, FolderView>();
    children.forEach((v: FolderView, k: string): void => { norm.set(normalizeDirPath('server', k), v); });
    return childViewsFingerprint(norm);
  }

  private coversFolders(children: ReadonlyMap<string, FolderView>): boolean {
    for (const f of this.view.folders) {
      if (!children.has(normalizeDirPath('server', f.path)) && !children.has(f.path)) return false;
    }
    return true;
  }

  /** Cached descendants are keyed by normalized path; expose the visible folders under their raw path too. */
  private withRawKeys(children: ReadonlyMap<string, FolderView>): Map<string, FolderView> {
    const out: Map<string, FolderView> = new Map<string, FolderView>(children);
    for (const f of this.view.folders) {
      const v: FolderView | undefined = children.get(normalizeDirPath('server', f.path));
      if (v !== undefined && !out.has(f.path)) out.set(f.path, v);
    }
    return out;
  }

  private applyChildViewsNow(views: Map<string, FolderView>): void {
    clearTimeout(this.scanFrame);
    this.scanFrame = -1;
    this.pendingChildViews = undefined;
    this.scannedChildViews = views;
    this.syncBodyDataSources();
    this.refreshPosterGroups();
  }

  private refreshChildViews(): void {
    if (!this.isNetwork || this.status !== 'ready') {
      this.childScanToken += 1;
      this.lastChildScanKey = '';
      this.childrenReady = true;
      this.scannedChildViews = new Map<string, FolderView>();
      this.syncBodyDataSources();
      this.refreshPosterGroups();
      return;
    }
    const scanKey: string = this.childScanKey();
    if (scanKey === this.lastChildScanKey && !this.forceChildScan) {
      this.refreshPosterGroups();
      return;
    }
    const forced: boolean = this.forceChildScan;
    this.forceChildScan = false;
    this.lastChildScanKey = scanKey;
    const token: number = ++this.childScanToken;
    clearTimeout(this.scanFrame);
    this.scanFrame = -1;
    this.pendingChildViews = undefined;
    if (forced) this.childViewCache.delete(scanKey);
    if (this.view.folders.length === 0) {
      this.childrenReady = true;
      this.scannedChildViews = new Map<string, FolderView>();
      this.syncBodyDataSources();
      this.refreshPosterGroups();
      return;
    }
    let seed: Map<string, FolderView> | undefined = this.childViewCache.get(scanKey);
    let seedFresh: boolean = seed !== undefined;
    if (seed === undefined) {
      // L1 peek: 0ms, no throttle. A fresh, complete hit skips the live listing entirely.
      const peeked: DescendantDirsResult | undefined =
        MediaLibraryIndex.shared().peekDescendantDirectories('server', this.rootId, this.path);
      if (peeked !== undefined && this.coversFolders(peeked.children)) {
        seed = this.withRawKeys(peeked.children);
        seedFresh = !forced && isFreshTimestamp(peeked.updatedAt, SERVER_DIR_FRESH_TTL_MS);
      }
    }
    this.childrenReady = seed !== undefined;
    this.scannedChildViews = seed ?? new Map<string, FolderView>();
    this.syncBodyDataSources();
    this.refreshPosterGroups();
    if (seed !== undefined && seedFresh) return;
    const onBatch = (result: Map<string, FolderView>): void => {
      if (token !== this.childScanToken) return;
      this.pendingChildViews = result;
      if (this.scanFrame >= 0) return;
      this.scanFrame = setTimeout((): void => {
        this.scanFrame = -1;
        if (token !== this.childScanToken || this.pendingChildViews === undefined) return;
        const views: Map<string, FolderView> = this.pendingChildViews;
        this.pendingChildViews = undefined;
        this.scannedChildViews = views;
        this.syncBodyDataSources();
        this.refreshPosterGroups();
      }, SCAN_BATCH_THROTTLE_MS);
    };
    void this.scanChildren(scanKey, token, onBatch, seed, forced);
  }

  /** Cached descendants (L1/L2) are shown at once; the live scan then refreshes them silently and persists only real changes. */
  private async scanChildren(scanKey: string, token: number, onBatch: (result: Map<string, FolderView>) => void,
    initialSeed: Map<string, FolderView> | undefined, forced: boolean): Promise<void> {
    const folders: ReadonlyArray<FolderEntry> = this.view.folders;
    const index: MediaLibraryIndex = MediaLibraryIndex.shared();
    let seedFp: string = initialSeed !== undefined ? this.normalizedChildFingerprint(initialSeed) : '';
    let silent: boolean = initialSeed !== undefined;
    if (initialSeed === undefined) {
      const stored: DescendantDirsResult | undefined =
        await index.loadDescendantDirectories('server', this.rootId, this.path);
      if (token !== this.childScanToken) return;
      if (stored !== undefined && this.coversFolders(stored.children)) {
        const views: Map<string, FolderView> = this.withRawKeys(stored.children);
        silent = true;
        seedFp = this.normalizedChildFingerprint(stored.children);
        this.childViewCache.set(scanKey, views);
        this.childrenReady = true;
        if (this.shouldSkipL2Reaggregate(stored.updatedAt, forced, views)) {
          this.scannedChildViews = views;
          this.syncBodyDataSources();
        } else {
          this.applyChildViewsNow(views); // zero throttle on cached data
        }
        if (!forced && isFreshTimestamp(stored.updatedAt, SERVER_DIR_FRESH_TTL_MS)) return;
      }
    }
    const result: Map<string, FolderView> = await this.browser.listChildrenOneLevel(
      this.serverPrefix, folders, (): boolean => token === this.childScanToken, silent ? ((): void => {}) : onBatch);
    if (token !== this.childScanToken) return;
    this.childViewCache.set(scanKey, result);
    const nextFp: string = this.normalizedChildFingerprint(result);
    const wasReady: boolean = this.childrenReady;
    this.childrenReady = true;
    if (nextFp !== seedFp || !wasReady) {
      this.applyChildViewsNow(result);
      void index.saveDescendantDirectories('server', this.rootId, this.path, result);
    }
  }

  /** Leaving a directory or server: look-ups that have not started never will, and a grouping in flight is dropped. */
  private dropPosterSession(): void {
    this.clearPersistSnapshotTimer();
    this.syncedSeasonRevision.clear();
    this.posterRows.cancelAggregation();
    this.session?.dispose();
    this.session = undefined;
  }

  private wantsPoster(): boolean {
    return this.layoutNow() === 'poster' || this.showingCachedPoster() ||
      (this.keyPending && this.layout === 'poster' && this.posterWallEnabled);
  }

  private awaitingPoster(): boolean {
    return this.wantsPoster() && this.posterScope !== `${this.isNetwork ? 'server' : 'local'}|${this.rootId}|${this.path}` &&
      (this.view.videos.length > 0 || this.view.folders.length > 0);
  }

  private posterAvailable(): boolean {
    return posterLayoutAvailable(this.posterWallEnabled, this.posterKey !== '');
  }

  private layoutNow(): HomeLayout {
    return shownLayout(this.layout, this.posterAvailable());
  }

  private entryKey(path: string): string {
    return matchKey(this.isNetwork ? 'server' : 'local', this.rootId, path);
  }

  private ensurePosterSession(): PosterSession | undefined {
    if (this.layoutNow() !== 'poster') return undefined;
    const scope: string = `${this.rootId}|${this.path}|${this.posterLanguage}|${this.tmdbApiBaseUrl}|${this.tmdbImageBaseUrl}`;
    if (this.session === undefined || this.session.scope !== scope) {
      this.session?.dispose();
      this.posterNetworkFailed = false;
      this.session = new PosterSession(
        scope,
        this.getUIContext().getHostContext() as common.UIAbilityContext,
        this.posterKey,
        this.posterLanguage,
        { apiBase: this.tmdbApiBaseUrl, imageBase: this.tmdbImageBaseUrl },
        (key: string): void => {
          this.posterNetworkFailed = false;
          this.posterRows.setArtwork(key, this.session?.fileOf(key), this.session?.titleOf(key));
          if (this.posterRows.hasMergeCandidate((k: string): PosterMatch | undefined => this.session?.matchOf(k))) {
            this.posterRows.reapplyGroups();
          } else if (this.effectiveSort() === 'year') {
            this.posterRows.scheduleReapplyGroups();
          }
          this.schedulePersistPosterSnapshot();
        },
        (): void => { this.posterNetworkFailed = true; },
        (): void => {
          if (this.effectiveSort() === 'year') {
            this.posterRows.scheduleReapplyGroups();
            this.triggerYearBackfill();
          }
        }
      );
    }
    return this.session;
  }

  private triggerYearBackfill(): void {
    if (this.effectiveSort() !== 'year' || this.layoutNow() !== 'poster') return;
    const session: PosterSession | undefined = this.ensurePosterSession();
    if (session === undefined) return;
    const keys: Array<string> = [];
    this.posterRows.forEachGroup((g: PosterGroup): void => {
      if (g.kind === 'tv' || g.kind === 'movie') keys.push(g.matchKey);
    });
    if (keys.length > 0) session.ensureYears(keys);
  }

  private requestGroupPoster(g: PosterGroup): void {
    if (this.layoutNow() !== 'poster') return;
    if (g.kind !== 'tv' && g.kind !== 'movie') return;
    const session: PosterSession | undefined = this.ensurePosterSession();
    if (session !== undefined) {
      if (g.kind === 'tv' && g.seasons.length > 1) {
        void this.syncGroupSeason(session, g);
      }
      void session.lookupParsed(g.matchKey, g.parsed);
    }
  }

  private openRematchFor(key: string, parsed: ParsedTitle, session: PosterSession): void {
    // Re-created per open so the builder sees this query/year; opened after the long-press menu has closed.
    this.rematchDialog = new CustomDialogController({
      builder: RematchDialog({
        query: parsed.query, year: parsed.year === undefined ? '' : `${parsed.year}`,
        search: (query: string, year: number | undefined): Promise<Array<TmdbCandidate>> => session.candidates(query, year),
        thumb: (imagePath: string): Promise<string | undefined> => session.thumb(imagePath),
        onPick: (candidate: TmdbCandidate): void => {
          if (this.rematchAlive(session)) session.applyCandidate(key, candidate).catch((): void => {});
        },
        onNone: (): void => { session.unmatch(key).then((): void => { if (this.rematchAlive(session)) this.toast('已改为普通卡片'); }).catch((): void => {}); }
      }),
      alignment: DialogAlignment.Center,
      customStyle: true
    });
    setTimeout((): void => {
      if (this.rematchAlive(session)) this.rematchDialog?.open();
    }, 0);
  }

  private rematchAlive(session: PosterSession): boolean {
    return this.alive && this.session === session;
  }

  private openRematch(path: string, name: string, directory: boolean): void {
    const session: PosterSession | undefined = this.ensurePosterSession();
    if (session === undefined) return;
    const key: string = this.entryKey(path);
    this.openRematchFor(key, session.parsedOf(key, name, directory), session);
  }

  private openGroupRematch(g: PosterGroup): void {
    const session: PosterSession | undefined = this.ensurePosterSession();
    if (session === undefined) return;
    this.openRematchFor(g.matchKey, session.parsedOfKey(g.matchKey, g.parsed), session);
  }

  private unmatchGroup(g: PosterGroup): void {
    const session: PosterSession | undefined = this.ensurePosterSession();
    if (session === undefined) return;
    void session.unmatch(g.matchKey).then((): void => { if (this.rematchAlive(session)) this.toast('已改为普通卡片'); });
  }

  private layoutItem(mode: HomeLayout, text: string): MenuElement {
    return { value: text, symbolIcon: this.checkIcon(this.layoutNow() === mode), action: (): void => this.onLayoutChange(mode) };
  }

  private layoutItems(): Array<MenuElement> {
    const items: Array<MenuElement> = [this.layoutItem('compact', '小卡片网格'), this.layoutItem('grid', '大卡片网格'), this.layoutItem('list', '列表视图')];
    if (this.posterAvailable()) items.push(this.layoutItem('poster', '海报墙'));
    else items.push({ value: '海报墙（去设置开启）', action: (): void => this.onOpenSettings() });
    return items;
  }

  @Builder
  private videoMenu(relativePath: string, name: string) {
    if (this.selectionMode) {
      Menu() {
        MenuItem({ content: this.selectedPaths.includes(relativePath) ? '取消选择' : '选择' })
          .onClick(() => this.toggleSelected(relativePath))
      }
    } else {
      Menu() {
        if (this.defaultEngine !== 'avplayer') {
          MenuItem({ content: '用 AVPlayer 播放' }).onClick(() => this.onPlayWith(relativePath, 'avplayer'))
        }
        if (this.defaultEngine !== 'mpv') {
          MenuItem({ content: '用 MPV 播放' }).onClick(() => this.onPlayWith(relativePath, 'mpv'))
        }
        if (this.infoOf(relativePath).completed) {
          MenuItem({ content: '标记为未看' }).onClick(() => this.onToggleWatched(relativePath, false, false).catch((): void => this.toast('标记失败')))
        } else {
          MenuItem({ content: '标记为已看完' }).onClick(() => this.onToggleWatched(relativePath, true, false).catch((): void => this.toast('标记失败')))
        }
        if (this.layoutNow() === 'poster') MenuItem({ content: '重新匹配' }).onClick(() => this.openRematch(relativePath, name, false))
        if (this.layoutNow() !== 'poster' && !this.showingCachedPoster()) MenuItem({ content: '多选' }).onClick(() => this.beginSelection(relativePath))
        this.fileActions(relativePath, name, false)
        MenuItem({ content: '文件信息' }).onClick(() => this.onShowInfo(relativePath))
      }
    }
  }

  @Builder
  private fileActions(path: string, name: string, directory: boolean) {
    if (this.isNetwork) MenuItem({ content: '复制到本地' }).onClick(() => this.chooseCopy(path, name, directory))
    MenuItem({ content: '删除' }).contentFontColor(Tokens.danger).onClick(() => this.confirmDelete(path, name, directory))
  }

  @Builder
  private folderMenu(path: string, name: string) {
    Menu() {
      if (this.layoutNow() === 'poster') MenuItem({ content: '重新匹配' }).onClick(() => this.openRematch(path, name, true))
      this.fileActions(path, name, true)
    }
  }

  @Builder
  private groupMenu(g: PosterGroup) {
    Menu() {
      MenuItem({ content: '重新匹配' }).onClick(() => this.openGroupRematch(g))
      MenuItem({ content: '不显示海报' }).onClick(() => this.unmatchGroup(g))
      if (g.deletableTarget !== undefined) {
        this.fileActions(g.deletableTarget.path, g.deletableTarget.name, g.deletableTarget.directory)
      }
    }
  }

  @Builder
  private posterMenu(g: PosterGroup) {
    if (g.kind === 'tv' || g.kind === 'movie') {
      this.groupMenu(g)
    } else if (g.folder !== undefined) {
      this.folderMenu(g.folder.path, g.folder.name)
    } else if (g.video !== undefined) {
      this.videoMenu(g.video.relativePath, g.video.name)
    }
  }

  private rootSubtitle(): string {
    if (this.status === 'loading' || this.awaitingPoster()) return '加载中…';
    return this.wantsPoster() ? `${this.posterCount} 组` : `${this.shownVideos().length} 个视频`;
  }

  private crumbMeasureText(): string {
    const crumbs: Array<Crumb> = breadcrumb(this.path);
    if (crumbs.length === 0) return '';
    const parts: Array<string> = ['根目录'];
    for (const c of crumbs) {
      parts.push(c.name);
    }
    return parts.join('  ›  ');
  }

  @Builder
  private headerButton(symbol: Resource, label: string, action: () => void) {
    TouchLightButton({ fixedWidth: HEADER_VP, fixedHeight: HEADER_VP, a11yLabel: label, onTap: action }) {
      SymbolGlyph(symbol).fontSize(22).fontWeight(FontWeight.Bold).fontColor([Tokens.text])
    }
  }

  private onRefreshingChanged(): void {
    if (this.refreshing) this.forceChildScan = true;
    if (!this.refreshing) this.pullRefreshing = false;
  }

  private triggerButtonRefresh(): void {
    this.getUIContext().animateTo({ duration: 420, curve: Curve.EaseInOut }, () => { this.refreshSpin += 360; });
    void this.onRefresh();
  }

  private navigationOnly(): boolean {
    return this.status === 'permission-required' || this.status === 'error';
  }

  private isCompactTools(): boolean {
    // Two outer insets, two gaps and room for the title before showing the inline search.
    const leading: number = (this.showBack ? HEADER_VP + Tokens.space3 : 0) +
      (this.showSidebarButton ? HEADER_VP + Tokens.space3 : 0);
    const actions: number = this.isNetwork ? TWO_ACTIONS_VP : THREE_ACTIONS_VP;
    return this.widthVp < leading + 4 * Tokens.space3 + 2 * HEADER_VP + SEARCH_VP + actions;
  }

  private compactItems(): Array<MenuElement> {
    return [...this.sortItems(), ...this.layoutItems(), { value: '刷新', action: (): void => { void this.onRefresh(); } }];
  }

  @Builder
  private compactMoreMenu() {
    Menu() {
      if (!this.isNetwork || this.layoutNow() === 'poster') {
        MenuItemGroup({ header: '排序' }) {
          MenuItem({
            content: this.effectiveSort() === 'name'
              ? `名称（${this.effectiveAscending() ? '升序' : '降序'}）`
              : '名称',
            symbolEndIcon: this.effectiveSort() === 'name'
              ? new SymbolGlyphModifier($r('sys.symbol.checkmark')).fontSize(16).fontColor([Tokens.accent])
              : undefined
          })
            .contentFontColor(this.effectiveSort() === 'name' ? Tokens.accent : Tokens.text)
            .onClick((): void => {
              this.moreMenuShown = false;
              this.onSortChange('name', this.effectiveSort() === 'name' ? !this.effectiveAscending() : defaultAscending('name'));
            })
          if (!this.isNetwork) {
            MenuItem({
              content: this.effectiveSort() === 'recent'
                ? `最近观看（${this.effectiveAscending() ? '升序' : '降序'}）`
                : '最近观看',
              symbolEndIcon: this.effectiveSort() === 'recent'
                ? new SymbolGlyphModifier($r('sys.symbol.checkmark')).fontSize(16).fontColor([Tokens.accent])
                : undefined
            })
              .contentFontColor(this.effectiveSort() === 'recent' ? Tokens.accent : Tokens.text)
              .onClick((): void => {
                this.moreMenuShown = false;
                this.onSortChange('recent', this.effectiveSort() === 'recent' ? !this.effectiveAscending() : defaultAscending('recent'));
              })
          }
          if (this.layoutNow() === 'poster') {
            MenuItem({
              content: this.effectiveSort() === 'year'
                ? `发布年份（${this.effectiveAscending() ? '升序' : '降序'}）`
                : '发布年份',
              symbolEndIcon: this.effectiveSort() === 'year'
                ? new SymbolGlyphModifier($r('sys.symbol.checkmark')).fontSize(16).fontColor([Tokens.accent])
                : undefined
            })
              .contentFontColor(this.effectiveSort() === 'year' ? Tokens.accent : Tokens.text)
              .onClick((): void => {
                this.moreMenuShown = false;
                this.onSortChange('year', this.effectiveSort() === 'year' ? !this.effectiveAscending() : defaultAscending('year'));
              })
          }
        }
      }
      MenuItemGroup({ header: '布局' }) {
        MenuItem({
          content: '小卡片网格',
          symbolEndIcon: this.layoutNow() === 'compact'
            ? new SymbolGlyphModifier($r('sys.symbol.checkmark')).fontSize(16).fontColor([Tokens.accent])
            : undefined
        })
          .contentFontColor(this.layoutNow() === 'compact' ? Tokens.accent : Tokens.text)
          .onClick((): void => { this.moreMenuShown = false; this.onLayoutChange('compact'); })
        MenuItem({
          content: '大卡片网格',
          symbolEndIcon: this.layoutNow() === 'grid'
            ? new SymbolGlyphModifier($r('sys.symbol.checkmark')).fontSize(16).fontColor([Tokens.accent])
            : undefined
        })
          .contentFontColor(this.layoutNow() === 'grid' ? Tokens.accent : Tokens.text)
          .onClick((): void => { this.moreMenuShown = false; this.onLayoutChange('grid'); })
        MenuItem({
          content: '列表视图',
          symbolEndIcon: this.layoutNow() === 'list'
            ? new SymbolGlyphModifier($r('sys.symbol.checkmark')).fontSize(16).fontColor([Tokens.accent])
            : undefined
        })
          .contentFontColor(this.layoutNow() === 'list' ? Tokens.accent : Tokens.text)
          .onClick((): void => { this.moreMenuShown = false; this.onLayoutChange('list'); })
        if (this.posterAvailable()) {
          MenuItem({
            content: '海报墙',
            symbolEndIcon: this.layoutNow() === 'poster'
              ? new SymbolGlyphModifier($r('sys.symbol.checkmark')).fontSize(16).fontColor([Tokens.accent])
              : undefined
          })
            .contentFontColor(this.layoutNow() === 'poster' ? Tokens.accent : Tokens.text)
            .onClick((): void => { this.moreMenuShown = false; this.onLayoutChange('poster'); })
        } else {
          MenuItem({ content: '海报墙（去设置开启）' })
            .onClick((): void => { this.moreMenuShown = false; this.onOpenSettings(); })
        }
      }
      MenuItemGroup() {
        MenuItem({ content: '刷新' })
          .onClick((): void => { this.moreMenuShown = false; void this.onRefresh(); })
      }
    }
  }

  @Builder
  private searchCapsule() {
    Row({ space: Tokens.space2 }) {
      SymbolGlyph($r('sys.symbol.magnifyingglass')).fontSize(19).fontWeight(FontWeight.Medium).fontColor([Tokens.textSecondary])
      TextInput({ placeholder: this.layoutNow() === 'poster' ? '搜索作品和剧集' : '搜索当前目录', text: this.query })
        .height('100%')
        .layoutWeight(1)
        .backgroundColor(Color.Transparent)
        .padding({ left: 0, right: 0 })
        .id('folder-search')
        .onFocus(() => { this.searchFocused = true; })
        .onBlur(() => { this.searchFocused = false; })
        .cancelButton({ style: CancelButtonStyle.INPUT })
        .onChange((value: string) => { this.query = value; })
    }
    .width('100%').height('100%').alignItems(VerticalAlign.Center)
    .padding({ left: Tokens.space3, right: Tokens.space2 })
  }

  @Builder
  private toolsCapsule() {
    Row({ space: Tokens.space2 }) {
      if (this.isCompactTools()) {
        this.headerButton($r('sys.symbol.magnifyingglass'), '搜索视频', () => this.openSearch())
        Column() {
          this.headerButton($r('sys.symbol.dot_grid_1x2'), '更多', () => {
            this.refreshKey();
            this.moreMenuShown = true;
          })
        }
        .bindMenu(this.moreMenuShown, this.compactMoreMenu, {
          systemMaterial: immersiveMenuMaterial(this.materialEnabled, this.materialLevel),
          onDisappear: () => { this.moreMenuShown = false; }
        })
      } else {
        TouchLightButton({
          fixedWidth: HEADER_VP, fixedHeight: HEADER_VP, a11yLabel: '刷新',
          onTap: (): void => this.triggerButtonRefresh()
        }) {
          SymbolGlyph($r('sys.symbol.arrow_clockwise')).fontSize(22).fontWeight(FontWeight.Bold).fontColor([Tokens.text])
            .rotate({ angle: this.refreshSpin })
        }
        if (!this.isNetwork || this.layoutNow() === 'poster') {
          Column() {
            this.headerButton($r('sys.symbol.sort'), '排序', () => { this.sortMenuShown = !this.sortMenuShown; })
          }
          .bindMenu(this.sortMenuShown, this.sortItems(), {
            title: '排序',
            systemMaterial: immersiveMenuMaterial(this.materialEnabled, this.materialLevel),
            onDisappear: () => { this.sortMenuShown = false; }
          })
        }
        Column() {
          this.headerButton(this.layoutNow() === 'list' ? $r('sys.symbol.list_bullet') : $r('sys.symbol.square_grid_2x2'),
            '切换布局', () => { this.refreshKey(); this.layoutMenuShown = !this.layoutMenuShown; })
        }
        .bindMenu(this.layoutMenuShown, this.layoutItems(), {
          title: '布局',
          systemMaterial: immersiveMenuMaterial(this.materialEnabled, this.materialLevel),
          onDisappear: () => { this.layoutMenuShown = false; }
        })
      }
    }
    .width(this.isCompactTools() || (this.isNetwork && this.layoutNow() !== 'poster') ? TWO_ACTIONS_VP : THREE_ACTIONS_VP)
    .height(HEADER_VP).flexShrink(0)
  }

  // Keep crumb hit areas within the path row so they cannot cover the title; pin 根目录 on the left.
  @Builder
  private crumbs() {
    Row() {
      Text('根目录').fontSize(Tokens.fontCaption).fontColor(Tokens.accent).height(LINE_VP)
        .padding({ right: CRUMB_PAD })
        .flexShrink(0)
        .onClick(() => this.onNavigate(''))
      Scroll(this.crumbScroller) {
        Row() {
          ForEach(breadcrumb(this.path), (c: Crumb, i: number) => {
            SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(CHEVRON_VP).fontColor([Tokens.textSecondary])
              .margin({ right: Tokens.space1 })
            Text(c.name).fontSize(Tokens.fontCaption).maxLines(1).height(LINE_VP)
              .fontColor(i === breadcrumb(this.path).length - 1 ? Tokens.textSecondary : Tokens.accent)
              .padding({ right: CRUMB_PAD })
              .enabled(i !== breadcrumb(this.path).length - 1)
              .onClick(() => this.onNavigate(c.path))
          }, (c: Crumb, _index: number) => c.path)
        }
        .height(LINE_VP).alignItems(VerticalAlign.Center)
        .onAppear(() => { this.crumbScroller.scrollEdge(Edge.Start); })
      }
      .layoutWeight(1)
      .constraintSize({ minWidth: 0 })
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .fadingEdge(true, { fadingEdgeLength: LengthMetrics.vp(CRUMB_FADE_VP) })
      .height(LINE_VP)
    }
    .width('100%')
    .height(LINE_VP)
    .alignItems(VerticalAlign.Center)
  }

  private bodyGridColumns(): number {
    const width: number = Math.max(0, this.widthVp - 2 * Tokens.space4);
    if (this.layoutNow() === 'compact') {
      if (width < 480) return 2;
      if (width < 720) return 3;
      if (width < 960) return 4;
      return width < 1200 ? 5 : 6;
    }
    if (width < 720) return 2;
    return width < 960 ? 3 : 4;
  }

  @Builder
  private body() {
    if (this.query.trim() !== '' && this.shownVideos().length === 0 && this.shownFolders().length === 0) {
      Column() {
        EmptyState({ symbol: $r('sys.symbol.video_fill'), title: '没有匹配的视频',
          actionLabel: '清除搜索', onAction: () => this.closeSearch() })
      }
      .width('100%')
      .height('100%')
      .constraintSize({ minHeight: '100%' })
      .justifyContent(FlexAlign.Center)
      .padding({ left: Tokens.space4, right: Tokens.space4, top: this.barHeight + Tokens.space3, bottom: this.bottomInset + Tokens.space6 + (this.selectionMode ? Tokens.touchMin : 0) })
      .opacity(this.contentAlpha)
      .translate({ x: this.contentOffset })
      .transition(TransitionEffect.OPACITY.animation({ duration: Motion.fadeNormal }))
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
    } else if (this.layoutNow() !== 'list') {
      Grid(this.bodyScroller) {
        LazyForEach(this.folderDataSource, (f: FolderEntry) => {
          GridItem() {
            FolderTile({ name: f.name, folderCount: f.folderCount ?? -1, videoCount: this.folderVideoCount(f), onTap: () => this.onOpenFolder(f.path) })
              .bindContextMenuByResponseType(this.folderMenu(f.path, f.name), ResponseType.LongPress, { preview: MenuPreviewMode.NONE, systemMaterial: immersiveMenuMaterial(this.materialEnabled, this.materialLevel) })
              .bindContextMenuByResponseType(this.folderMenu(f.path, f.name), ResponseType.RightClick, { systemMaterial: immersiveMenuMaterial(this.materialEnabled, this.materialLevel) })
          }
          .width('100%')
          .transition(TransitionEffect.OPACITY)
        }, (f: FolderEntry) => f.path)
        LazyForEach(this.videoDataSource, (v: VideoEntry) => {
          GridItem() {
            this.renderVideoGridTile(v, this.videoStateOf(v.relativePath))
          }
          .width('100%')
        }, (v: VideoEntry) => this.entryKey(v.relativePath))
      }
      .columnsTemplate('1fr '.repeat(this.bodyGridColumns()).trim())
      .columnsGap(Tokens.space3)
      .rowsGap(Tokens.space3)
      .cachedCount(2, true)
      .clipContent(ContentClipMode.BOUNDARY)
      .padding({ left: Tokens.space4, right: Tokens.space4, top: this.barHeight + Tokens.space3, bottom: this.bottomInset + Tokens.space6 + (this.selectionMode ? Tokens.touchMin : 0) })
      .width('100%')
      .height('100%')
      .scrollBar(BarState.Off)
      .onDidScroll(() => { this.scrolled = this.bodyScroller.currentOffset().yOffset > 0; })
      .opacity(this.contentAlpha)
      .translate({ x: this.contentOffset })
      .transition(TransitionEffect.OPACITY.animation({ duration: Motion.fadeNormal }))
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
    } else {
      List({ scroller: this.bodyScroller, space: Tokens.space3 }) {
        LazyForEach(this.folderDataSource, (f: FolderEntry) => {
          ListItem() {
            ListRow({ symbol: $r('sys.symbol.folder_fill'), title: f.name, trailing: this.folderVideoCount(f) >= 0 ? `${this.folderVideoCount(f)}` : undefined,
              selected: false, onTap: () => this.onOpenFolder(f.path) })
              .bindContextMenuByResponseType(this.folderMenu(f.path, f.name), ResponseType.LongPress, { preview: MenuPreviewMode.NONE, systemMaterial: immersiveMenuMaterial(this.materialEnabled, this.materialLevel) })
              .bindContextMenuByResponseType(this.folderMenu(f.path, f.name), ResponseType.RightClick, { systemMaterial: immersiveMenuMaterial(this.materialEnabled, this.materialLevel) })
          }
          .width('100%')
          .transition(TransitionEffect.OPACITY)
        }, (f: FolderEntry) => f.path)
        LazyForEach(this.videoDataSource, (v: VideoEntry) => {
          ListItem() {
            this.renderVideoListRow(v, this.videoStateOf(v.relativePath))
          }
          .width('100%')
        }, (v: VideoEntry) => this.entryKey(v.relativePath))
      }
      .cachedCount(4)
      .clipContent(ContentClipMode.BOUNDARY)
      .padding({ left: Tokens.space4, right: Tokens.space4, top: this.barHeight + Tokens.space3, bottom: this.bottomInset + Tokens.space6 + (this.selectionMode ? Tokens.touchMin : 0) })
      .width('100%')
      .height('100%')
      .scrollBar(BarState.Off)
      .onDidScroll(() => { this.scrolled = this.bodyScroller.currentOffset().yOffset > 0; })
      .opacity(this.contentAlpha)
      .translate({ x: this.contentOffset })
      .transition(TransitionEffect.OPACITY.animation({ duration: Motion.fadeNormal }))
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
    }
  }

  @Builder
  private renderVideoGridTile(v: VideoEntry, state: VideoRowState) {
    Column() {
      VideoGridTileBody({
        name: v.name,
        state: state,
        onTap: () => { if (this.selectionMode) this.toggleSelected(v.relativePath); else this.onPlay(v.relativePath); },
        menu: (): void => { this.videoMenu(v.relativePath, v.name); }
      })
    }
    .width('100%')
    .bindContextMenuByResponseType(this.videoMenu(v.relativePath, v.name), ResponseType.LongPress, { preview: MenuPreviewMode.NONE, systemMaterial: immersiveMenuMaterial(this.materialEnabled, this.materialLevel) })
    .bindContextMenuByResponseType(this.videoMenu(v.relativePath, v.name), ResponseType.RightClick, { systemMaterial: immersiveMenuMaterial(this.materialEnabled, this.materialLevel) })
  }

  @Builder
  private openingSpinner() {
    LoadingProgress().width(24).height(24).color(Tokens.accent).accessibilityText('正在打开')
  }

  @Builder
  private videoMoreButton(v: VideoEntry) {
    Button({ type: ButtonType.Circle }) {
      SymbolGlyph($r('sys.symbol.more')).fontSize(20).fontColor([Tokens.textSecondary])
    }
    .attributeModifier(new TouchFeedback(this.getUIContext()))
    .width(Tokens.touchMin).height(Tokens.touchMin).padding(0).backgroundColor(Color.Transparent)
    .accessibilityText('更多操作')
    .bindMenu(this.videoMenu(v.relativePath, v.name), { systemMaterial: immersiveMenuMaterial(this.materialEnabled, this.materialLevel) })
  }

  @Builder
  private renderVideoListRow(v: VideoEntry, state: VideoRowState) {
    Column() {
      VideoListRowBody({
        name: v.name,
        state: state,
        onTap: () => { if (this.selectionMode) this.toggleSelected(v.relativePath); else this.onPlay(v.relativePath); },
        spinner: (): void => { this.openingSpinner(); },
        more: (): void => { this.videoMoreButton(v); }
      })
    }
    .width('100%')
    .bindContextMenuByResponseType(this.videoMenu(v.relativePath, v.name), ResponseType.LongPress, { preview: MenuPreviewMode.NONE, systemMaterial: immersiveMenuMaterial(this.materialEnabled, this.materialLevel) })
    .bindContextMenuByResponseType(this.videoMenu(v.relativePath, v.name), ResponseType.RightClick, { systemMaterial: immersiveMenuMaterial(this.materialEnabled, this.materialLevel) })
  }

  private setPulseDeferred(target: number): void {
    clearTimeout(this.pulseTimer);
    this.pulseTimer = -1;
    if (!this.alive) return;
    this.pulseTimer = setTimeout((): void => {
      this.pulseTimer = -1;
      if (this.alive && this.pulse !== target) this.pulse = target;
    }, 0);
  }

  // Placeholder cards with the shape of the current layout; they breathe while the listing loads.
  @Builder
  private skeleton() {
    Scroll() {
      Column({ space: Tokens.space3 }) {
        if (this.layoutNow() !== 'list') {
          GridRow({ columns: 60, gutter: { x: Tokens.space3, y: Tokens.space3 },
            breakpoints: { value: ['480vp', '720vp', '960vp', '1200vp'], reference: BreakpointsReference.ComponentSize } }) {
            ForEach(this.skeletonItems(), (i: number) => {
              GridCol({ span: this.layoutNow() === 'compact'
                ? { xs: 30, sm: 20, md: 15, lg: 12, xl: 10 }
                : { xs: 30, sm: 30, md: 20, lg: 15, xl: 15 } }) {
                Column({ space: Tokens.space2 }) {
                  Column().width('100%').aspectRatio(this.layoutNow() === 'poster' ? 2 / 3 : 16 / 9).borderRadius(Tokens.radiusL).backgroundColor(Tokens.surface)
                  Column().width('70%').height(14).borderRadius(7).backgroundColor(Tokens.surface)
                }.alignItems(HorizontalAlign.Start)
              }
            }, (i: number) => `${i}`)
          }
        } else {
          ForEach(this.skeletonItems(), (i: number) => {
            Row({ space: Tokens.space3 }) {
              Column().width(72).aspectRatio(16 / 9).borderRadius(Tokens.radiusM).backgroundColor(Tokens.surface)
              Column().layoutWeight(1).height(14).borderRadius(7).backgroundColor(Tokens.surface)
            }.width('100%').padding(Tokens.space2)
          }, (i: number) => `${i}`)
        }
      }
      .width('100%')
      .padding({ left: Tokens.space4, right: Tokens.space4, top: this.barHeight + Tokens.space3, bottom: this.bottomInset + Tokens.space6 })
      .opacity(this.pulse)
      .animation({ duration: Motion.fadeNormal * 4, curve: Curve.EaseInOut, iterations: -1, playMode: PlayMode.Alternate })
      .onAppear(() => { this.setPulseDeferred(0.45); })
      .onDisAppear(() => { this.setPulseDeferred(1); })
    }
    .width('100%').height('100%').enableScrollInteraction(false).scrollBar(BarState.Off)
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }

  private skeletonItems(): Array<number> {
    const items: Array<number> = [];
    for (let i = 0; i < SKELETON_COUNT; i++) items.push(i);
    return items;
  }

  // Two floating glass capsules over the full-height list: content scrolls beneath them.
  @Builder
  private topBar() {
    Row({ space: Tokens.space3 }) {
      if (this.selectionMode) {
        Row({ space: Tokens.space1 }) {
          Button('完成').height(Tokens.touchMin).onClick(() => this.exitSelection())
            .attributeModifier(new TouchFeedback(this.getUIContext()))
          Text(this.fileActionBusy ? '处理中…' : `已选 ${this.selectedPaths.length} 项`)
            .layoutWeight(1).textAlign(TextAlign.Center).fontColor(Tokens.text)
          Button(this.selectedPaths.length === this.scopePaths.length ? '取消全选' : '全选')
            .attributeModifier(new TouchFeedback(this.getUIContext()))
            .height(Tokens.touchMin).onClick(() => {
              this.selectedPaths = this.selectedPaths.length === this.scopePaths.length ? [] : this.scopePaths.slice();
              this.syncVideoRowStates();
            })
        }.width('100%').height(HEADER_VP).backgroundColor(Tokens.bg).enabled(!this.fileActionBusy)
      } else if (!this.navigationOnly() && this.isCompactTools() && this.searchExpanded) {
        Column() {
          GlassSurface({ radius: HEADER_VP / 2, translucent: true, interactive: true }) {
            Row({ space: Tokens.space2 }) {
              TextInput({ placeholder: this.layoutNow() === 'poster' ? '搜索作品和剧集' : '搜索当前目录', text: this.query }).layoutWeight(1).defaultFocus(true)
                .height('100%').backgroundColor(Color.Transparent)
                .id('folder-search')
                .onFocus(() => { this.searchFocused = true; })
                .onBlur(() => { this.searchFocused = false; })
                .onAppear(() => {
                  if (!this.focusOnExpand) return;
                  this.focusOnExpand = false;
                  this.getUIContext().getFocusController().requestFocus('folder-search');
                })
                .cancelButton({ style: CancelButtonStyle.INPUT })
                .onChange((value: string) => { this.query = value; })
              Button('取消').height(38).onClick(() => this.closeSearch())
            }.width('100%').height('100%').alignItems(VerticalAlign.Center).padding({ left: Tokens.space3, right: Tokens.space2 })
          }
        }
        .width('100%')
        .transition(TransitionEffect.OPACITY.animation({ duration: Motion.fadeFast, curve: Curve.EaseOut })
          .combine(TransitionEffect.scale({ x: 0.96, y: 0.96 }).animation({ curve: Motion.springList })))
      } else {
        HeaderTitleBar({
          title: this.title,
          pathKey: `${this.rootId}:${this.path}`,
          depth: breadcrumb(this.path).length,
          subtitle: this.rootSubtitle(),
          measureSubtitle: this.crumbMeasureText(),
          showSecondLine: !this.navigationOnly(),
          useCustomSecondLine: !this.navigationOnly() && breadcrumb(this.path).length > 0,
          showBack: this.showBack,
          showSidebarButton: this.showSidebarButton,
          onBack: (): void => this.onBack(),
          onShowSidebar: (): void => this.onShowSidebar(),
          secondLine: (): void => { this.crumbs(); }
        })
          .layoutWeight(1)
        if (!this.navigationOnly()) {
          if (!this.isCompactTools()) {
            Column() { GlassSurface({ radius: HEADER_VP / 2, fillHeight: true, translucent: true, interactive: true }) { this.searchCapsule() } }
              .width(SEARCH_VP).flexShrink(0).height(HEADER_VP)
          }
          this.toolsCapsule()
        }
      }
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
    .padding({ left: Tokens.space3, right: Tokens.space3, top: this.topInset + Tokens.space3 })
    .zIndex(2)
    .onAreaChange((_old: Area, area: Area) => { this.barHeight = Number(area.height); })
  }

  @Builder
  private batchBar() {
    Row() {
      GlassSurface({ radius: Tokens.radiusL, fitWidth: true }) {
        Row({ space: Tokens.space2 }) {
          Button('标记已看').height(Tokens.touchMin).fontSize(Tokens.fontCaption).onClick(() => this.batch(true))
            .attributeModifier(new TouchFeedback(this.getUIContext()))
          Button('标记未看').height(Tokens.touchMin).fontSize(Tokens.fontCaption).onClick(() => this.batch(false))
            .attributeModifier(new TouchFeedback(this.getUIContext()))
          Button('删除').height(Tokens.touchMin).fontSize(Tokens.fontCaption)
            .attributeModifier(new TouchFeedback(this.getUIContext()))
            .fontColor(Tokens.danger).backgroundColor(Tokens.card).onClick(() => this.batch())
        }.padding({ left: Tokens.space2, right: Tokens.space2, top: Tokens.space1, bottom: Tokens.space1 })
      }
    }
    .enabled(!this.fileActionBusy && this.selectedPaths.length > 0)
    .width('100%').height('100%').justifyContent(FlexAlign.Center).alignItems(VerticalAlign.Bottom)
    .padding({ bottom: this.bottomInset + Tokens.space3 }).hitTestBehavior(HitTestMode.Transparent).zIndex(3)
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      if (this.status === 'permission-required') {
        Column() {
          EmptyState({ symbol: $r('sys.symbol.lock_fill'), title: '需要重新授权此文件夹', actionLabel: '重新授权',
            onAction: () => this.onReauthorize() })
        }.width('100%').height('100%').padding({ top: this.barHeight }).justifyContent(FlexAlign.Center)
      } else if (this.status === 'error') {
        Column() {
          if (this.isNetwork) {
            EmptyState({ symbol: $r('sys.symbol.info_circle_fill'), title: this.message,
              actionLabel: '重试', secondaryLabel: '编辑服务器',
              onAction: () => this.onRetry(), onSecondary: () => this.onEditServer() })
          } else {
            EmptyState({ symbol: $r('sys.symbol.info_circle_fill'), title: this.message, actionLabel: '回到根目录',
              onAction: () => this.onRootFallback() })
          }
        }.width('100%').height('100%').padding({ top: this.barHeight }).justifyContent(FlexAlign.Center)
      } else if (this.status === 'loading' || this.view.exists) {
        if (this.status === 'loading' || this.awaitingPoster()) {
          this.skeleton()
        } else {
          Refresh({ refreshing: $$this.pullRefreshing }) {
            if (this.view.videos.length === 0 && this.view.folders.length === 0 && !this.showingCachedPoster()) {
              Column({ space: Tokens.space3 }) {
                SymbolGlyph($r('sys.symbol.folder_fill')).fontSize(48).fontColor([Tokens.textSecondary])
                Text('此文件夹里没有视频').fontSize(Tokens.fontTitle).fontColor(Tokens.textSecondary)
              }.width('100%').height('100%').justifyContent(FlexAlign.Center)
            } else if (this.wantsPoster()) {
              PosterWallView({
                data: this.posterRows, widthVp: this.widthVp,
                topPadding: this.barHeight + Tokens.space3 + (this.offlinePoster ? Tokens.touchMin + Tokens.space2 : 0),
                bottomPadding: this.bottomInset + Tokens.space6, openingVideoKey: this.openingVideoKey,
                onVisible: (g: PosterGroup) => this.requestGroupPoster(g),
                onHidden: (g: PosterGroup) => this.session?.cancelQueued(g.matchKey),
                onDetail: (g: PosterGroup, file?: string) => this.onOpenDetail(g, this.session?.matchOf(g.matchKey), file),
                onScrolled: (value: boolean) => { this.scrolled = value; },
                onFolder: (path: string) => this.onOpenFolder(path),
                onPlay: (path: string) => this.onPlay(path),
                menu: this.posterMenu.bind(this)
              })
                .opacity(this.contentAlpha).translate({ x: this.contentOffset })
                .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
            } else {
              this.body()
            }
          }
          .width('100%').height('100%')
          .pullDownRatio(0.6).pullToRefresh(!this.selectionMode)
          .onRefreshing((): void => {
            if (this.selectionMode || this.refreshing) return;
            this.pullRefreshing = true;
            void Promise.resolve().then(() => this.alive ? this.onRefresh() : undefined).finally((): void => {
              if (this.alive && !this.refreshing) this.pullRefreshing = false;
            });
          })
        }
        if (this.offlinePoster && this.showingCachedPoster()) {
          Row() {
            GlassSurface({ radius: Tokens.radiusM, fitWidth: true }) {
              Row({ space: Tokens.space2 }) {
                Text('当前显示离线缓存').fontSize(Tokens.fontCaption).fontColor(Tokens.text)
                Button('重试').height(Tokens.touchMin).onClick(() => { void this.onRefresh(); })
                  .attributeModifier(new TouchFeedback(this.getUIContext()))
              }
              .padding({ left: Tokens.space3, right: Tokens.space2 })
            }
          }
          .width('100%').justifyContent(FlexAlign.Center)
          .padding({ top: this.barHeight + Tokens.space2 })
          .hitTestBehavior(HitTestMode.Transparent).zIndex(2)
        } else if (this.posterNetworkFailed && this.layoutNow() === 'poster') {
          Row() {
            PosterFailureCapsule({
              message: '无法连接 TMDB',
              onDismiss: () => { this.posterNetworkFailed = false; }
            })
          }
          .width('100%')
          .justifyContent(FlexAlign.Center)
          .padding({ top: this.barHeight + Tokens.space2 })
          .hitTestBehavior(HitTestMode.Transparent)
          .transition(TransitionEffect.OPACITY.animation({ duration: Motion.fadeFast, curve: Curve.EaseOut })
            .combine(TransitionEffect.translate({ y: -8 }).animation({ curve: Motion.springList })))
          .zIndex(2)
        }
      }
      if (this.topInset > 0 || this.scrolled) {
        Column().width('100%').height(this.scrolled ? this.barHeight + Tokens.space3 : this.topInset + Tokens.space6)
          .animation({ duration: Motion.fadeFast, curve: Curve.EaseOut }).zIndex(1).hitTestBehavior(HitTestMode.Transparent)
          .linearGradient({ direction: GradientDirection.Bottom, colors: [[Tokens.bg, 0.0], [Tokens.bgClear, 1.0]] })
      }
      this.topBar()
      if (this.selectionMode) this.batchBar()
    }
    .width('100%')
    .height('100%')
    .onKeyEvent((event: KeyEvent): boolean => this.folderShortcut(event))
    .onAreaChange((_old: Area, area: Area) => {
      const w: number = Number(area.width);
      if (w > 0) this.widthVp = w;
    })
  }
}

@Component
struct VideoGridTileBody {
  @Prop name: string = '';
  @ObjectLink state: VideoRowState;
  @StorageLink('xp_material_level') private materialLevel: MaterialLevelOption = 'adaptive';
  @StorageLink('xp_material_enabled') private materialEnabled: boolean = true;
  onTap: () => void = () => {};

  @Builder
  private emptyMenu() {
  }

  @BuilderParam menu: () => void = this.emptyMenu;

  @Builder
  private cardMenu() {
    this.menu()
  }

  build() {
    Stack({ alignContent: Alignment.TopEnd }) {
      VideoTile({
        title: this.name,
        subtitle: this.state.info.subtitle,
        badge: this.state.info.badge ?? '',
        audioBadge: this.state.info.audioBadge ?? '',
        durationText: this.state.info.durationText,
        thumbPath: this.state.info.thumbPath,
        progress: this.state.info.progress,
        completed: this.state.info.completed,
        showProgressBar: true,
        opening: this.state.opening,
        onTap: (): void => this.onTap()
      })
      if (this.state.selecting) {
        SymbolGlyph(this.state.selected
          ? $r('sys.symbol.checkmark_circle_fill') : $r('sys.symbol.circle'))
          .fontSize(22).hitTestBehavior(HitTestMode.None)
          .accessibilityText(this.state.selected ? '已选择' : '未选择')
          .backgroundColor(Tokens.textSecondary).borderRadius(12)
          .fontColor([this.state.selected ? Tokens.accent : Color.White])
          .margin({ top: Tokens.space1, right: Tokens.space1 })
      } else {
        Button({ type: ButtonType.Circle }) {
          SymbolGlyph($r('sys.symbol.more')).fontSize(16).fontColor([Color.White])
        }
        .attributeModifier(new TouchFeedback(this.getUIContext()))
        .width(Tokens.touchMin).height(Tokens.touchMin).padding(0).backgroundColor(Color.Transparent)
        .accessibilityText('更多操作')
        .bindMenu(this.cardMenu, { systemMaterial: immersiveMenuMaterial(this.materialEnabled, this.materialLevel) })
      }
    }
  }
}

@Component
struct VideoListRowBody {
  @Prop name: string = '';
  @ObjectLink state: VideoRowState;
  onTap: () => void = () => {};

  @Builder
  private emptySpinner() {
  }

  @BuilderParam spinner: () => void = this.emptySpinner;

  @Builder
  private emptyMore() {
  }

  @BuilderParam more: () => void = this.emptyMore;

  build() {
    Row() {
      ListRow({
        symbol: $r('sys.symbol.video_fill'),
        title: this.name,
        thumbPath: this.state.info.thumbPath,
        thumbWidth: 72,
        progress: this.state.info.progress ?? 0,
        badge: this.state.info.badge || this.state.info.audioBadge || '',
        detail: this.state.info.durationText ?? this.state.info.subtitle,
        trailing: this.state.info.completed ? '已看完' : undefined,
        selecting: this.state.selecting,
        checked: this.state.selected,
        selected: this.state.selected,
        onTap: (): void => this.onTap()
      })
        .layoutWeight(1)
      if (this.state.opening) {
        this.spinner()
      }
      if (!this.state.selecting) {
        this.more()
      }
    }.width('100%')
  }
}
