import { common } from '@kit.AbilityKit';
import { KeyCode } from '@kit.InputKit';
import { Motion } from '../theme/Motion';
import { Tokens } from '../theme/Tokens';
import { EdgeFades } from '../components/EdgeFades';
import { publishMaterialPreferences } from '../components/GlassSurface';
import { DockedContent } from '../components/home/DockedContent';
import { FloatingSidebar } from '../components/home/FloatingSidebar';
import { FolderContent, VideoTileInfo } from '../components/home/FolderContent';
import { MediaServerBrowseContent } from '../components/home/MediaServerBrowseContent';
import { FolderCounter, MediaInfoLoader } from '../components/home/MediaInfoLoader';
import { NarrowHome, narrowBarClearance } from '../components/home/NarrowHome';
import { removeDeletedHistory, homeFolderEntries, HomeFolderEntries, infoFacts, patchTile, SidebarEntriesCache, initialWidthVp, initialHeightVp, rootTitle, focusEntry, pickLocalFolder, loadHomeHistory, loadMediaServerHistory, HomeHistory, removeContinueItem, clearContinueItems, checkAutoAppUpdate, initLibraryIndex, effectiveServerRoot, loadEffectiveServerRoot, peekCachedPoster, cachedServerOpen, persistServerOpen, CachedOpen, FolderPermissionStatus, verifyFolderPermissions, createServerStatusMonitor, ServerStatusTracker } from '../components/home/HomeEntries';
import { confirmRemoveServer, removeServerCredential, ServerSheet, ServerSheetMode } from '../components/home/ServerSheet';
import { PlayerRouteParams, pushPlayer, localRoute, localPlaylistRoute, pushNetworkPlaylist, pushBtPlayback, localContinueRoute, openRemoteContinue } from '../components/home/HomePlayback';
import { FileInfoDialog } from '../components/home/FileInfoDialog';
import { buildPosterDetailPayload, openMediaServerDetail, openPosterDetail } from '../components/home/PosterDetailBridge';
import { MediaFacts } from '../data/MediaInfoModel';
import { SettingsPanel } from '../components/settings/SettingsPanel';
import { BtHomeContent } from '../components/bt/BtBrowseContent';
import { openVodContinueAggregateDetail } from '../components/bt/AggregateDetailBridge';
import { BtContinueDialogHost } from '../components/bt/BtContinueDialogHost';
import { applyBtNetworkPreferences, BtStreamPlayback, stopBtPlayerPlayback } from '../media/BtStreamSession';
import { DocumentViewPickerAdapter } from '../media/DocumentPickerAdapter';
import { FolderPathListing, LocalFolderRepository, PickedLocalFolder } from '../media/LocalFolderRepository';
import { buildFolderView, descendServerView, ServerDescendResult, defaultAscending, FolderView, VideoEntry } from '../media/FolderBrowseModel';
import { NOT_WEBDAV_MESSAGE, ServerBrowser, ServerOpenResult, testServer } from '../media/ServerBrowser';
import { NetworkCopyQueue } from '../media/NetworkCopyQueue';
import { MediaServerBrowser } from '../media/MediaServerBrowser';
import { MediaServerItem } from '../media/MediaServerCore';
import { MediaItem } from '../media/MediaItem';
import { PosterGroup } from '../media/PosterAggregateModel';
import { DEFAULT_TMDB_API_BASE, DEFAULT_TMDB_IMAGE_BASE, PosterMatch } from '../media/TmdbModel';
import { PlayerEngineId } from '../player/PlayerEngine';
import { PreferencesLoadResult, PreferencesStore } from '../data/Preferences';
import { AppPreferences, BrowseLocation, DEFAULT_PREFERENCES, HomeLayout, PreferencesPatch, withPreferences } from '../data/PreferencesModel';
import { NetworkProgressStore } from '../data/NetworkProgressStore';
import type { EpisodeProgress } from '../media/TmdbDetailModel';
import { currentPlaybackHistoryRevision, PlaybackHistorySaveResult, PlaybackHistoryStore } from '../data/PlaybackHistory';
import { PlaybackHistoryRecord } from '../data/PlaybackHistoryModel';
import type { UnifiedContinueItem } from '../data/UnifiedContinueModel';
import { SavedLocalFolder } from '../data/LocalFolderModel';
import { getServerProtocol, isMediaServerProtocol, SavedServer } from '../data/ServerModel';
import { PosterLayoutCache, PosterLayoutSnapshot } from '../data/PosterLayoutCache';
import { parentLocation, playlistFor, PlaylistSlice, resolveStartLocation } from '../data/HomeNavigationModel';
import { baseName, BtHomeSection, EMPTY_MEMORY, forget, mergeFolder, memoryOf, NarrowMemory, NarrowTab, pruneMemory, relativeServerView, remember, sameLocation,
  tabForLocation, toServerAbsolute, unwatchedRecord, upsertServer, watchedRecord, withFolderStatus } from '../data/HomePageModel';
import { EMPTY_POSTER_TITLE_LOOKUP, PosterContinueTitleLookup, resolveContinuePosterTitle } from '../data/ContinueTitleModel';

type ContentStatus = 'loading' | 'ready' | 'permission-required' | 'error';
const SETTINGS_ENTRY_ID: string = 'home-settings-entry';
const EMPTY_VIEW: FolderView = { folders: [], videos: [], exists: true };

@Entry
@Component
struct HomePage {
  @StorageLink('homeTopInsetVp') private homeTopInsetVp: number = 0;
  @StorageLink('homeBottomInsetVp') private homeBottomInsetVp: number = 0;
  @StorageLink('pendingOpenSection') @Watch('openPendingSection') private pendingOpenSection: string = '';
  @StorageProp('btDownloadCompletedRevision') @Watch('localTransfersChanged') private btDownloadCompletedRevision: number = 0;
  @State @Watch('countFolders') private settings: AppPreferences = DEFAULT_PREFERENCES;
  @State private counts: Map<string, number> = new Map<string, number>();
  @State private started: boolean = false; @State private refreshing: boolean = false;
  @State private offlinePoster: boolean = false; @State private openingVideoKey: string = ''; @State private historyRevision: number = 0; @State private serverStatusRev: number = 0;
  @State private location: BrowseLocation | undefined = undefined;
  @State private view: FolderView = EMPTY_VIEW;
  @State private childViews: Map<string, FolderView> = new Map<string, FolderView>();
  @State private tiles: Array<VideoTileInfo> = [];
  @State private status: ContentStatus = 'loading'; @State private message: string = '';
  @State private recent: Array<UnifiedContinueItem> = [];
  @State private windowWidth: number = initialWidthVp(); @State private windowHeight: number = initialHeightVp(); @State private collapsed: boolean = false;
  @State private narrowTab: NarrowTab = 'continue'; @State private btSection: BtHomeSection | undefined = undefined; private returnBtSection: BtHomeSection | undefined = undefined;
  @State private memory: NarrowMemory = EMPTY_MEMORY;
  @State private settingsVisible: boolean = false; @State private settingsSplit: boolean = false;
  @State private sheetVisible: boolean = false; @State private sheetMode: ServerSheetMode = 'add';
  @State private sheetServer: SavedServer | undefined = undefined;
  @State private infoPath: string = ''; @State private posterSnapshot: PosterLayoutSnapshot | undefined = undefined; @State private btContinueItem: UnifiedContinueItem | undefined = undefined;
  private localPoster: PosterLayoutSnapshot | undefined = undefined;
  private readonly settingsStack: NavPathStack = new NavPathStack();
  @State private selectionActive: boolean = false; @State private mediaServerRevision: number = 0;
  private folderBack: (() => boolean) | undefined = undefined; private sheetBack: (() => void) | undefined = undefined;
  private context: common.UIAbilityContext | undefined = undefined;
  private prefsStore: PreferencesStore | undefined = undefined; private historyStore: PlaybackHistoryStore | undefined = undefined;
  private prefsWritable: boolean = false; // A save built from defaults would erase folders and servers.
  private readonly folders: LocalFolderRepository = new LocalFolderRepository();
  private readonly browser: ServerBrowser = new ServerBrowser(); private readonly mediaServerBrowser: MediaServerBrowser = new MediaServerBrowser();
  private readonly serverMonitor: ServerStatusTracker = createServerStatusMonitor((): void => { this.serverStatusRev = this.serverMonitor.revision(); });
  private readonly picker: DocumentViewPickerAdapter = new DocumentViewPickerAdapter();
  private readonly counter: FolderCounter = new FolderCounter(this.folders, (c: Map<string, number>): void => { this.counts = c; });
  private readonly loader: MediaInfoLoader = new MediaInfoLoader((uri: string): void => {
    patchTile(this.tiles, this.view.videos, uri, (p: string): PlaybackHistoryRecord | undefined => this.localRecord(p), this.loader.facts, (p: string): string => this.mediaIdFor(p));
  }, (): void => { this.tiles = this.tiles.slice(); });
  private historyGen: number = 0; private narrowInteractionRevision: number = 0; private historyDirty: boolean = false; private lastHistoryRevision: number = 0; private readonly sidebarCache: SidebarEntriesCache = new SidebarEntriesCache();
  private historyById: Map<string, PlaybackHistoryRecord> = new Map<string, PlaybackHistoryRecord>(); private posterTitles: PosterContinueTitleLookup = EMPTY_POSTER_TITLE_LOOKUP;
  private token: number = 0; // drops results of a superseded open/list
  private rawView: FolderView = EMPTY_VIEW; private listedRootId: string = ''; // local root whose listing is cached
  private localBase: string = ''; private localPaths: Array<string> = [];
  private serverPrefix: string = '/'; // configured server.path; the page only sees paths relative to it
  private deferredStartupTimer: number = -1; private startupCountsReady: boolean = false;
  aboutToAppear(): void {
    const host: common.Context | undefined = this.getUIContext().getHostContext();
    if (host === undefined) return;
    this.context = host as common.UIAbilityContext;
    this.prefsStore = new PreferencesStore(this.context); this.historyStore = new PlaybackHistoryStore(this.context);
    this.loader.open(this.context.cacheDir); this.browser.progressStore = new NetworkProgressStore(this.context); this.mediaServerBrowser.setCacheDir(this.context.cacheDir); initLibraryIndex(this.context);
    void NetworkCopyQueue.get(this.context).ensureLoaded();
    void this.start();
  }
  onPageShow(): void {
    const stopped: Promise<void> = stopBtPlayerPlayback().catch((): void => {});
    if (this.returnBtSection !== undefined) { this.btSection = this.returnBtSection; this.returnBtSection = undefined; if (!this.docked()) this.narrowTab = 'bt'; }
    if (this.started) { const rev: number = currentPlaybackHistoryRevision(); if (this.historyDirty || rev !== this.lastHistoryRevision) { this.historyDirty = false; this.lastHistoryRevision = rev; void stopped.then((): Promise<void> => this.loadHistory()); } this.loadMediaInfo(); this.serverMonitor.refresh(this.savedServers()); }
  }
  aboutToDisappear(): void { this.token += 1; this.historyGen += 1; if (this.deferredStartupTimer !== -1) clearTimeout(this.deferredStartupTimer); this.deferredStartupTimer = -1; void this.browser.close(); this.mediaServerBrowser.close(); this.loader.reset(); this.serverMonitor.dispose(); }
  onBackPress(): boolean {
    if (this.closeTopLayer()) return true;
    if (this.btSection !== undefined) {
      this.btSection = this.btSection === 'bt-downloads' && !this.docked() ? 'bt-browse' : undefined;
      if (!this.docked() && this.btSection === undefined) this.changeTab('local');
      return true;
    }
    const at: BrowseLocation | undefined = this.docked() ? this.location : memoryOf(this.memory, this.narrowTab);
    const parent: BrowseLocation | undefined = at === undefined ? undefined : parentLocation(at);
    if (parent !== undefined) void this.open(parent);
    else if (!this.docked() && at !== undefined) this.memory = forget(this.memory, this.narrowTab);
    else return false;
    return true;
  }
  private changeTab(tab: NarrowTab): void {
    if (tab !== this.narrowTab) this.narrowInteractionRevision++;
    this.narrowTab = tab;
    this.settingsVisible = tab === 'settings';
    this.btSection = tab === 'bt' ? (this.btSection ?? 'bt-browse') : undefined;
    const last: BrowseLocation | undefined = memoryOf(this.memory, tab);
    if (last !== undefined && !sameLocation(last, this.location)) void this.open(last);
  }
  private closeTopLayer(): boolean {
    if (this.sheetVisible) this.sheetBack?.();
    else if (this.infoPath !== '') this.infoPath = '';
    else if (this.settingsVisible && this.tryPopSettings()) return true;
    else return this.folderBack?.() ?? false;
    return true;
  }
  private tryPopSettings(): boolean {
    if (this.settingsStack.size() > (this.settingsSplit ? 1 : 0)) { this.settingsStack.pop(true); return true; }
    if (!this.docked()) return false;
    this.settingsVisible = false; this.focusSettingsEntry();
    return true;
  }
  private async start(): Promise<void> {
    const store: PreferencesStore | undefined = this.prefsStore;
    if (store === undefined) return;
    const loaded: PreferencesLoadResult = await store.load();
    this.prefsWritable = loaded.status !== 'error';
    this.settings = loaded.settings; this.syncMaterial(); applyBtNetworkPreferences(this.context, this.settings);
    const start: BrowseLocation | undefined = this.startLocation();
    const token: number = this.token;
    if (token !== this.token) return;
    this.narrowTab = tabForLocation(start, this.continueList().length > 0); this.started = true;
    const rev: number = this.narrowInteractionRevision;
    void this.loadHistory().then((): void => { if (start === undefined && this.narrowInteractionRevision === rev && this.continueList().length > 0) this.narrowTab = 'continue'; });
    if (start !== undefined) void this.open(start);
    this.openPendingSection();
    this.deferredStartupTimer = setTimeout((): void => {
      this.deferredStartupTimer = -1; this.startupCountsReady = true;
      this.countFolders(); this.serverMonitor.refresh(this.savedServers());
      void checkAutoAppUpdate(this.getUIContext(), this.context, this.settings, (tag: string): void => this.update({ ignoredUpdateTag: tag }));
      void verifyFolderPermissions(this.folders, this.savedFolders().slice()).then((res: Array<FolderPermissionStatus>): void => { for (const r of res) this.setFolderStatus(r.uri, r.status); });
    }, 600);
  }
  private openPendingSection(): void { if (this.pendingOpenSection !== 'bt-downloads') return; this.pendingOpenSection = ''; this.settingsVisible = false; this.sheetVisible = false; this.btSection = 'bt-downloads'; if (!this.docked()) this.narrowTab = 'bt'; }
  private savedFolders(): Array<SavedLocalFolder> { return this.settings.localFolders ?? []; }
  private savedServers(): Array<SavedServer> { return this.settings.servers ?? []; }
  private startLocation(): BrowseLocation | undefined { return resolveStartLocation(this.settings.lastBrowse, this.savedFolders(), this.savedServers()); }
  private continueList(): Array<UnifiedContinueItem> { return this.settings.rememberPlaybackPosition ? this.recent : []; }
  private update(patch: PreferencesPatch): void {
    this.settings = withPreferences(this.settings, patch); applyBtNetworkPreferences(this.context, this.settings, patch);
    this.memory = pruneMemory(this.memory, this.savedFolders(), this.savedServers());
    if (this.prefsStore !== undefined && this.prefsWritable) {
      void this.prefsStore.update((current: AppPreferences): AppPreferences => withPreferences(current, patch), false);
    }
  }
  private applySettings(next: AppPreferences): void {
    const reloadHistory: boolean = !this.settings.rememberPlaybackPosition && next.rememberPlaybackPosition;
    const refreshLayout: boolean = next.homeLayout !== this.settings.homeLayout || next.posterWallEnabled !== this.settings.posterWallEnabled;
    this.localPoster = undefined; this.settings = next; this.syncMaterial(); applyBtNetworkPreferences(this.context, this.settings);
    if (this.prefsStore !== undefined && this.prefsWritable) void this.prefsStore.save(next);
    if (refreshLayout) this.refreshView(); if (reloadHistory) void this.loadHistory();
  }
  private syncMaterial(): void { publishMaterialPreferences(this.settings.immersiveMaterialEnabled ?? true, this.settings.immersiveMaterialLevel ?? 'adaptive'); }
  private thumbsCleared(): void { if (this.context === undefined) return; this.loader.invalidate(this.context.cacheDir); void this.loadHistory(); this.loadMediaInfo(); }
  private localTransfersChanged(): void { void this.loadHistory(); this.countFolders(); if (this.location?.kind === 'local' && (!this.settings.btDefaultDownloadDirUri || this.location.rootId === this.settings.btDefaultDownloadDirUri)) { this.listedRootId = ''; this.openPath(this.location.path, true); } }
  private async loadHistory(): Promise<void> {
    if (this.context === undefined || this.historyStore === undefined || this.browser.progressStore === undefined) return;
    this.lastHistoryRevision = currentPlaybackHistoryRevision(); const g: number = ++this.historyGen;
    const result: HomeHistory = await loadHomeHistory(this.context, this.historyStore, this.browser.progressStore, this.savedServers());
    if (g !== this.historyGen) return;
    this.recent = result.items; this.posterTitles = result.posterTitles;
    this.historyById = new Map<string, PlaybackHistoryRecord>(result.records.map((r: PlaybackHistoryRecord): [string, PlaybackHistoryRecord] => [r.mediaId, r]));
    this.historyRevision += 1; this.refreshView();
    void this.loader.withContinueThumbnails(result.records, (): boolean => g === this.historyGen, (): void => { this.recent = this.recent.slice(); });
    if (this.settings.rememberPlaybackPosition) void loadMediaServerHistory(this.context.cacheDir, this.savedServers(), result, (): boolean => g === this.historyGen, (items: Array<UnifiedContinueItem>): void => { this.recent = items; });
  }
  private setFolderStatus(uri: string, status: 'ready' | 'authorization-lost'): void { const next: Array<SavedLocalFolder> | undefined = withFolderStatus(this.savedFolders(), uri, status); if (next !== undefined) this.update({ localFolders: next }); }
  private docked(): boolean { return this.windowWidth >= Tokens.dockBreakpointVp && this.windowHeight <= this.windowWidth; } // portrait is narrow
  private ownsTopFade(): boolean { return this.btSection !== undefined ||
    (this.location !== undefined && (this.docked() || memoryOf(this.memory, this.narrowTab) !== undefined)); }
  private async open(rawLoc: BrowseLocation, forceRefresh: boolean = false, fromSidebar: boolean = false): Promise<void> {
    const token: number = ++this.token;
    let loc: BrowseLocation = effectiveServerRoot(rawLoc.kind === 'server' && rawLoc.path === '' ? { kind: rawLoc.kind, rootId: rawLoc.rootId, path: '/' } : rawLoc, fromSidebar, forceRefresh);
    if (loc.kind === 'server' && loc.path === '/' && fromSidebar && !forceRefresh) { loc = await loadEffectiveServerRoot(loc, fromSidebar, forceRefresh); if (token !== this.token) return; }
    const folder = loc.kind === 'local' ? this.savedFolders().find((f: SavedLocalFolder): boolean => f.uri === loc.rootId) : undefined;
    const authorized: boolean = loc.kind === 'server' || (folder !== undefined && folder.status !== 'authorization-lost');
    const sameRoot: boolean = authorized && loc.kind === 'local' && this.listedRootId === loc.rootId;
    const keepView: boolean = (forceRefresh || (fromSidebar && sameRoot)) && authorized && sameLocation(this.location, loc) && this.status === 'ready';
    const wantsPoster: boolean = this.settings.homeLayout === 'poster' && (this.settings.posterWallEnabled ?? false);
    const resume = keepView && fromSidebar && sameRoot ? this.localPoster : undefined;
    this.localPoster = undefined; this.offlinePoster = false;
    this.location = loc; this.memory = remember(this.memory, loc); this.infoPath = ''; this.loader.reset(); this.update({ lastBrowse: loc });
    const server: SavedServer | undefined = loc.kind === 'server' ? this.savedServers().find((s: SavedServer): boolean => s.id === loc.rootId) : undefined;
    if (server !== undefined && isMediaServerProtocol(getServerProtocol(server))) {
      if (this.mediaServerBrowser.activeServer()?.id !== server.id) this.mediaServerBrowser.close();
      this.posterSnapshot = undefined; this.rawView = EMPTY_VIEW; this.status = 'ready'; this.refreshView(); return;
    }
    if (server !== undefined) this.serverPrefix = server.path;
    if (server !== undefined && this.browser.ownsServer(server.id) && !forceRefresh) {
      const cached: FolderView | undefined = this.browser.peekCached(toServerAbsolute(server.path, loc.path));
      if (cached !== undefined) { this.posterSnapshot = peekCachedPoster('server', loc.rootId, loc.path, wantsPoster); this.rawView = relativeServerView(this.serverPrefix, cached); this.status = 'ready'; this.refreshView(); return; }
    }
    let co: CachedOpen | undefined = undefined;
    if (server !== undefined && !forceRefresh && this.context !== undefined) {
      co = await cachedServerOpen(loc.rootId, loc.path, wantsPoster, this.context.cacheDir);
      if (token !== this.token) return;
      if (co.dir !== undefined || co.snap !== undefined) { this.browser.select(server); this.posterSnapshot = co.snap; this.rawView = co.dir?.view ?? EMPTY_VIEW; this.status = 'ready'; this.refreshView(); if (co.fresh && co.dir !== undefined) return; }
    }
    const localSnap: PosterLayoutSnapshot | undefined = loc.kind === 'local' && authorized && !keepView ? peekCachedPoster('local', loc.rootId, loc.path, wantsPoster) : undefined;
    const hydrated: boolean = (co !== undefined && (co.dir !== undefined || co.snap !== undefined)) || localSnap !== undefined;
    if (sameRoot && !forceRefresh && !fromSidebar && loc.kind === 'local') { this.posterSnapshot = localSnap; this.rawView = buildFolderView(this.localPaths, loc.path); this.status = 'ready'; this.refreshView(); this.loadMediaInfo(); return; }
    if ((!keepView || fromSidebar) && !hydrated) this.posterSnapshot = undefined;
    if (fromSidebar && folder !== undefined && !hydrated) this.status = 'loading';
    if (!keepView && (!sameRoot || loc.kind === 'server')) { if (!hydrated) { this.status = 'loading'; this.rawView = EMPTY_VIEW; this.refreshView(); } }
    const cachedSnap: PosterLayoutSnapshot | undefined = localSnap ?? (!keepView && !hydrated && authorized && this.context !== undefined && wantsPoster
      ? await PosterLayoutCache.of(this.context.cacheDir).load(loc.kind, loc.rootId, loc.path) : undefined);
    const seed = resume ?? cachedSnap;
    const showSeed = seed !== undefined && (folder === undefined || await this.folders.hasActiveReadPermission(folder));
    if (token !== this.token) return;
    if (showSeed) { this.posterSnapshot = seed; this.status = 'ready'; if (!resume) { this.rawView = EMPTY_VIEW; this.refreshView(); } }
    if (loc.kind === 'local') await this.openLocal(loc, sameRoot && !forceRefresh && !fromSidebar, token, forceRefresh);
    else await this.openServer(loc, server, token, forceRefresh, fromSidebar, co);
  }

  private async openLocal(loc: BrowseLocation, cached: boolean, token: number, forceRefresh: boolean): Promise<void> {
    if (!cached) {
      const folder: SavedLocalFolder | undefined = this.savedFolders().find((f: SavedLocalFolder): boolean => f.uri === loc.rootId);
      if (folder === undefined) return this.reresolve();
      const listing: FolderPathListing = await this.folders.listVideoPaths(folder);
      if (token !== this.token) return;
      if (listing.status === 'permission-required') {
        this.localPoster = undefined; this.posterSnapshot = undefined; this.listedRootId = '';
        this.setFolderStatus(folder.uri, 'authorization-lost'); this.status = 'permission-required'; return;
      }
      if (listing.status === 'error') { this.showError(listing.message); return; }
      this.setFolderStatus(folder.uri, 'ready'); this.localBase = listing.basePath; this.localPaths = listing.relativePaths; this.listedRootId = loc.rootId;
    }
    this.rawView = buildFolderView(this.localPaths, loc.path); if (!cached || !this.rawView.folders.length && !this.rawView.videos.length) this.posterSnapshot = undefined;
    if (forceRefresh && !this.rawView.exists) this.rawView = EMPTY_VIEW;
    this.status = 'ready'; this.refreshView(); this.loadMediaInfo();
  }

  private async openServer(loc: BrowseLocation, server: SavedServer | undefined, token: number, forceRefresh: boolean = false, fromSidebar: boolean = false, co?: CachedOpen): Promise<void> {
    if (server === undefined) return this.reresolve();
    try {
      const result: ServerOpenResult = await this.browser.open(server, toServerAbsolute(server.path, loc.path));
      if (token !== this.token) return;
      if (result !== 'ok') {
        this.serverFail(result === 'needs-password' ? '需要输入此服务器的密码' : result === 'not-webdav' ? NOT_WEBDAV_MESSAGE : '无法连接服务器，请检查网络或服务器设置');
        if (result === 'needs-password') this.showSheet(server.username.length === 0 ? 'edit' : 'password', server);
        return;
      }
      this.browser.subtitleLanguagePriority = this.settings.subtitleLanguagePriority;
      const view: FolderView = await this.browser.list(toServerAbsolute(server.path, loc.path), undefined, forceRefresh);
      if (token !== this.token) return;
      if (forceRefresh && !view.exists) { this.serverFail('无法读取此文件夹，请检查网络'); return; }
      const finalView: ServerDescendResult = await descendServerView(loc.path, relativeServerView(server.path, view),
        fromSidebar && loc.path === '/', async (path: string): Promise<FolderView> =>
          relativeServerView(server.path, await this.browser.list(toServerAbsolute(server.path, path))),
        (): boolean => token === this.token);
      if (token !== this.token) return;
      if (fromSidebar) {
        const destination: BrowseLocation = { kind: loc.kind, rootId: loc.rootId, path: finalView.path };
        this.location = destination; this.memory = remember(this.memory, destination);
      }
      this.posterSnapshot = finalView.path === loc.path ? co?.snap : peekCachedPoster('server', loc.rootId, finalView.path, this.settings.homeLayout === 'poster' && (this.settings.posterWallEnabled ?? false));
      this.rawView = finalView.view; this.status = 'ready';
      persistServerOpen(loc.rootId, finalView.path, finalView.view, finalView.path === loc.path ? co?.dir : undefined, fromSidebar && loc.path === '/' && finalView.path !== '/' ? finalView.path : undefined);
    } catch (_) {
      if (token === this.token) this.serverFail('无法读取此文件夹，请检查网络');
    }
    this.refreshView();
  }
  private serverFail(message: string): void {
    if (this.posterSnapshot !== undefined) { this.offlinePoster = true; return; } this.message = message; this.status = 'error';
  }
  private showError(message: string): void { this.listedRootId = ''; this.message = message; this.status = 'error'; }

  private reresolve(): void {
    this.listedRootId = ''; const start: BrowseLocation | undefined = this.docked() ? this.startLocation() : undefined; // narrow shows the tab's list instead
    if (start === undefined) {
      this.token += 1; this.loader.reset(); this.location = undefined;
    } else void this.open(start);
  }
  private openPath(path: string, forceRefresh: boolean = false): void {
    const loc: BrowseLocation | undefined = this.location;
    if (loc !== undefined) void this.open({ kind: loc.kind, rootId: loc.rootId, path: loc.kind === 'server' && path === '' ? '/' : path }, forceRefresh);
  }
  private async refreshCurrentLocation(): Promise<void> {
    const loc: BrowseLocation | undefined = this.location;
    if (loc === undefined || this.refreshing || !this.isBrowsing(loc)) return;
    const token: number = this.token, revision: number = this.narrowInteractionRevision;
    this.refreshing = true;
    try {
      if (loc.kind === 'server' && this.browser.ownsServer(loc.rootId) && (this.status === 'error' || this.offlinePoster)) {
        await this.browser.close();
        if (token !== this.token || revision !== this.narrowInteractionRevision || !this.isBrowsing(loc)) return;
      }
      await this.open(loc, true);
    } finally {
      this.refreshing = false;
    }
  }
  private isBrowsing(loc: BrowseLocation): boolean { return sameLocation(loc, this.location) && (this.docked() || sameLocation(loc, memoryOf(this.memory, this.narrowTab))); }
  private goRoot(): void { const loc: BrowseLocation | undefined = this.location; if (loc === undefined) return; const root: string = loc.kind === 'server' ? '/' : ''; if ((this.status === 'loading' && loc.path === root) || (loc.kind === 'server' && this.status === 'error')) return; void this.open({ kind: loc.kind, rootId: loc.rootId, path: root }); }
  private selectRoot(kind: 'local' | 'server', id: string, fromSidebar: boolean = false): void {
    this.btSection = undefined;
    this.narrowTab = kind === 'local' ? 'local' : 'network';
    if (!this.docked()) this.settingsVisible = false;
    if (kind === 'local' && this.listedRootId !== id) this.listedRootId = '';
    void this.open({ kind: kind, rootId: id, path: kind === 'server' ? '/' : '' }, false, fromSidebar);
  }
  private recordFor(mediaId: string): PlaybackHistoryRecord | undefined { return this.historyById.get(mediaId); }
  private mediaIdFor(relativePath: string): string { return this.folders.uriFor(this.localBase, relativePath); }
  private localRecord(relativePath: string): PlaybackHistoryRecord | undefined { return this.location?.kind === 'local' ? this.recordFor(this.mediaIdFor(relativePath)) : undefined; }
  private localProgressOf(p: string): EpisodeProgress | undefined { const r = this.localRecord(p); return r === undefined ? undefined : { positionMs: r.positionMs, durationMs: r.durationMs, completed: r.completed, updatedAtMs: r.lastPlayedAtMs }; }
  private refreshView(): void {
    const entries: HomeFolderEntries = homeFolderEntries(this.rawView, this.location, this.localPaths, this.settings,
      (p: string): PlaybackHistoryRecord | undefined => this.localRecord(p), this.loader.facts, (p: string): string => this.mediaIdFor(p));
    this.view = entries.view; this.childViews = entries.childViews; this.tiles = entries.tiles;
  }
  private countFolders(): void { if (!this.started || !this.startupCountsReady) return; void this.counter.refresh(this.savedFolders(), this.listedRootId || undefined, this.listedRootId ? this.localPaths : undefined); }
  private loadMediaInfo(): void {
    if (this.status !== 'ready' || this.location?.kind !== 'local') return; // loading, unauthorised, failed and network views are not probed
    void this.loader.start(this.view.videos.map((v: VideoEntry): string => this.mediaIdFor(v.relativePath)), this.token);
  }
  private push(route: PlayerRouteParams, leaseId?: string): void { this.loader.reset(); this.historyDirty = true; // probes pause while the player runs; onPageShow restarts them
    void pushPlayer(this.getUIContext(), route, leaseId);
  }
  private routeFor(media: MediaItem, engine: PlayerEngineId, historyEntry: boolean): PlayerRouteParams {
    return localRoute(media, engine, historyEntry, this.settings.rememberPlaybackPosition, this.recordFor(media.id));
  }
  private play(relativePath: string, engine: PlayerEngineId): void {
    const loc: BrowseLocation | undefined = this.location;
    if (loc === undefined) return;
    const index: number = this.view.videos.findIndex((v: VideoEntry): boolean => v.relativePath === relativePath);
    if (index < 0) {
      if (loc.kind === 'server') {
        const single: PlaylistSlice = { items: [{ name: baseName(relativePath), relativePath }], index: 0 };
        void this.playNetwork(loc, single, engine);
        return;
      }
      const uri: string = this.mediaIdFor(relativePath);
      this.push(this.routeFor({ id: uri, uri, title: baseName(relativePath) }, engine, false));
      return;
    }
    const slice: PlaylistSlice = playlistFor(this.view.videos, index);
    if (loc.kind === 'server') { void this.playNetwork(loc, slice, engine); return; }
    this.push(localPlaylistRoute(slice, engine, this.settings.rememberPlaybackPosition, (id: string): PlaybackHistoryRecord | undefined => this.recordFor(id),
      (p: string): string => this.mediaIdFor(p)));
  }

  private async playNetwork(loc: BrowseLocation, slice: PlaylistSlice, engine: PlayerEngineId): Promise<void> {
    if (!this.beginNetworkOpening(slice.items[slice.index].relativePath)) return;
    const token: number = this.token;
    try { await pushNetworkPlaylist(this.getUIContext(), this.browser, this.serverPrefix, loc, slice, engine, (): boolean => token === this.token && this.isBrowsing(loc), (): void => { this.historyDirty = true; this.loader.reset(); }); }
    finally { this.openingVideoKey = ''; }
  }
  private beginNetworkOpening(path: string): boolean { if (this.openingVideoKey !== '') return false; this.openingVideoKey = path; return true; }
  private continueRevision: number = 0;
  private openContinue(id: string): void {
    if (this.openingVideoKey === id) { if (this.btContinueItem?.id !== id) { this.continueRevision++; this.openingVideoKey = ''; } return; }
    const item: UnifiedContinueItem | undefined = this.continueList().find((row: UnifiedContinueItem): boolean => row.id === id);
    if (item === undefined || this.context === undefined || this.browser.progressStore === undefined || !this.beginNetworkOpening(id)) return;
    const token: number = this.token, revision: number = this.narrowInteractionRevision;
    const request: number = ++this.continueRevision;
    const active = (): boolean => token === this.token && revision === this.narrowInteractionRevision && request === this.continueRevision;
    const done = (): void => { if (request === this.continueRevision) this.openingVideoKey = ''; };
    const workTitle: string | undefined = resolveContinuePosterTitle(this.posterTitles, item)?.workTitle;
    if (item.localUri !== undefined) void localContinueRoute(this.context, this.folders, this.settings, { id, uri: item.localUri, title: item.title },
      this.recordFor(id), this.localBase, this.localPaths, workTitle).then((route: PlayerRouteParams): void => { if (active()) this.push(route); }).finally(done);
    else if (item.sourceKind === 'bt') this.btContinueItem = item;
    else void openRemoteContinue(this.getUIContext(), this.context, item, this.settings, this.browser.progressStore,
      active, (): void => { this.historyDirty = true; this.loader.reset(); }, (): void => this.removeContinue(id), (): void => this.openContinue(id),
      (vodItem: UnifiedContinueItem): void => { this.historyDirty = true; openVodContinueAggregateDetail(this.getUIContext(), vodItem, this.settings); }, workTitle).finally(done);
  }
  private removeContinue(id: string): void {
    const item: UnifiedContinueItem | undefined = this.recent.find((row: UnifiedContinueItem): boolean => row.id === id);
    if (item === undefined || this.context === undefined || this.historyStore === undefined || this.browser.progressStore === undefined) return;
    void removeContinueItem(item, this.context, this.historyStore, this.browser.progressStore).then(() => this.loadHistory()).catch((): void => this.getUIContext().getPromptAction().showToast({ message: '无法移除播放记录，请重试' }));
  }
  private clearContinue(): void {
    if (this.recent.length > 0 && this.context !== undefined && this.historyStore !== undefined && this.browser.progressStore !== undefined) void clearContinueItems(this.recent.slice(), this.context, this.historyStore, this.browser.progressStore).then(() => this.loadHistory()).catch((): void => this.getUIContext().getPromptAction().showToast({ message: '无法清除播放记录，请重试' }));
  }
  private openPosterDetailPage(group: PosterGroup, match: PosterMatch | undefined, posterFile?: string): void {
    const loc: BrowseLocation | undefined = this.location; if (loc === undefined) return;
    const token: number = this.token;
    openPosterDetail(this.getUIContext(), buildPosterDetailPayload({
      group, match, posterFile, settings: this.settings, browseVideos: this.view.videos, backdropMode: this.settings.posterDetailBackdrop ?? 'still',
      playback: { ui: this.getUIContext(), location: loc, engine: this.settings.defaultEngine, rememberPlaybackPosition: this.settings.rememberPlaybackPosition,
        browser: this.browser, serverPrefix: this.serverPrefix, recordFor: (id: string): PlaybackHistoryRecord | undefined => this.recordFor(id),
        mediaIdFor: (p: string): string => this.mediaIdFor(p), isCurrent: (): boolean => token === this.token && (loc.kind === 'local' || this.browser.ownsServer(loc.rootId)),
        onBeforePush: (): void => { this.historyDirty = true; this.loader.reset(); }, beginNetworkOpening: (path: string): boolean => this.beginNetworkOpening(path),
        endNetworkOpening: (): void => { this.openingVideoKey = ''; } },
      fileFactsOf: (p: string): MediaFacts | undefined => this.loader.facts.get(this.mediaIdFor(p)),
      refreshLocalHistory: (): Promise<void> => this.loadHistory(), localTargets: this.savedFolders(),
      onToggleWatched: (p: string, watched: boolean): Promise<void> => this.toggleWatched(p, watched).catch((): void => this.getUIContext().getPromptAction().showToast({ message: '标记失败' }))
    }));
  }
  private async openSingleFile(): Promise<void> {
    if (this.context === undefined) return;
    const uri: string | undefined = await this.picker.pickOneVideo(this.context).catch((): undefined => undefined);
    if (uri !== undefined) this.push(this.routeFor({ id: uri, uri: uri, title: baseName(uri) }, this.settings.defaultEngine, this.recordFor(uri) !== undefined));
  }
  private async toggleWatched(relativePath: string, watched: boolean, batch: boolean = false): Promise<void> {
    if (this.location?.kind === 'server') {
      const store: NetworkProgressStore | undefined = this.browser.progressStore;
      if (store === undefined) throw new Error('PROGRESS_UNAVAILABLE');
      const server: SavedServer | undefined = this.savedServers().find((s: SavedServer): boolean => s.id === this.location?.rootId);
      if (server === undefined) throw new Error('SERVER_UNAVAILABLE');
      const remotePath: string = toServerAbsolute(this.serverPrefix, relativePath);
      const key: string = await store.key(server.id, remotePath);
      const dur: number = (await store.load(key))?.durationMs ?? 0;
      await store.save({ serverId: server.id, sourceKind: server.protocol ?? 'webdav', path: remotePath }, watched ? dur : 0, dur, watched, Date.now());
      this.historyRevision += 1; if (!batch) { await this.loadHistory(); this.openPath(this.location.path); }
      return;
    }
    if (this.historyStore === undefined || this.location?.kind !== 'local') return;
    const uri: string = this.mediaIdFor(relativePath); const previous: PlaybackHistoryRecord | undefined = this.recordFor(uri);
    const record: PlaybackHistoryRecord | undefined = watched ? watchedRecord(previous, uri, baseName(relativePath), Date.now()) : unwatchedRecord(previous);
    const result: PlaybackHistorySaveResult = record === undefined ? await this.historyStore.remove(uri) : await this.historyStore.save(record);
    if (result.status !== 'saved') throw new Error('HISTORY_WRITE_FAILED');
    if (!batch) await this.loadHistory();
  }
  private async addFolder(reauthorizeUri?: string): Promise<void> {
    if (this.context === undefined) return;
    const picked: PickedLocalFolder | undefined = await pickLocalFolder(this.folders, this.context);
    if (picked === undefined) return;
    this.update({ localFolders: mergeFolder(this.savedFolders(), { uri: picked.uri, title: picked.title, status: 'ready' }, reauthorizeUri) });
    this.selectRoot('local', picked.uri);
  }
  private async removeFolder(uri: string): Promise<void> {
    const folder: SavedLocalFolder | undefined = this.savedFolders().find((f: SavedLocalFolder): boolean => f.uri === uri);
    if (folder === undefined) return;
    this.update({ localFolders: this.savedFolders().filter((f: SavedLocalFolder): boolean => f.uri !== uri) });
    if (this.location !== undefined && this.location.rootId === uri) this.reresolve();
    if (this.context !== undefined) void PosterLayoutCache.of(this.context.cacheDir).clearRoot(uri);
    await this.folders.revokeReadPermission(folder).catch((): void => {});
  }
  private showSheet(mode: ServerSheetMode, server: SavedServer | undefined): void { this.sheetMode = mode; this.sheetServer = server; this.sheetVisible = true; }
  private activeMediaServer(): SavedServer | undefined {
    if (this.location?.kind !== 'server') return undefined;
    const server: SavedServer | undefined = this.savedServers().find((s: SavedServer): boolean => s.id === this.location?.rootId);
    return server !== undefined && isMediaServerProtocol(getServerProtocol(server)) ? server : undefined;
  }
  private openMediaServerDetailPage(item: MediaServerItem, posterFile?: string): void {
    const server: SavedServer | undefined = this.activeMediaServer();
    if (server === undefined) return; this.historyDirty = true;
    openMediaServerDetail({ ui: this.getUIContext(), server, browser: this.mediaServerBrowser, item, posterFile,
      backdropMode: this.settings.posterDetailBackdrop ?? 'still', defaultEngine: this.settings.defaultEngine,
      rememberPlaybackPosition: this.settings.rememberPlaybackPosition, bufferMb: this.settings.networkBufferMb,
      localTargets: this.savedFolders(), onNeedsReauth: (): void => this.showSheet('password', server) });
  }
  private serverSaved(server: SavedServer): void {
    const reopen: boolean = this.sheetMode !== 'edit' || (this.location !== undefined && this.location.rootId === server.id);
    this.sheetVisible = false;
    this.browser.invalidateServer(server.id); if (this.browser.ownsServer(server.id)) void this.browser.close();
    if (isMediaServerProtocol(getServerProtocol(server)) || this.mediaServerBrowser.activeServer()?.id === server.id) { this.mediaServerBrowser.invalidateServer(server.id); this.mediaServerBrowser.close(); }
    this.update({ servers: upsertServer(this.savedServers(), server) }); this.serverMonitor.probeOne(server);
    if (isMediaServerProtocol(getServerProtocol(server))) { if (reopen) this.mediaServerRevision += 1; void this.loadHistory(); }
    if (reopen) this.selectRoot('server', server.id);
  }
  private confirmDeleteServer(id: string): void { confirmRemoveServer(this.getUIContext(), (): void => { void removeServerCredential(id).then(() => this.serverDeleted(id)); }); }
  private serverDeleted(id: string): void {
    const deleted: SavedServer | undefined = this.savedServers().find((s: SavedServer): boolean => s.id === id);
    this.sheetVisible = false;
    this.browser.invalidateServer(id); if (this.browser.ownsServer(id)) void this.browser.close();
    if (deleted === undefined || isMediaServerProtocol(getServerProtocol(deleted)) || this.mediaServerBrowser.activeServer()?.id === id) { this.mediaServerBrowser.invalidateServer(id); this.mediaServerBrowser.close(); }
    this.update({ servers: this.savedServers().filter((s: SavedServer): boolean => s.id !== id) }); this.serverMonitor.remove(id);
    if (deleted !== undefined && isMediaServerProtocol(getServerProtocol(deleted))) void this.loadHistory();
    if (this.location !== undefined && this.location.rootId === id) this.reresolve();
    if (this.context !== undefined) void PosterLayoutCache.of(this.context.cacheDir).clearRoot(id);
  }
  private focusSettingsEntry(): void { focusEntry(this.getUIContext(), SETTINGS_ENTRY_ID); }
  @Builder
  private folderContent(topInset: number, bottomInset: number, narrow: boolean) {
    if (this.btSection !== undefined) {
      BtHomeContent({ section: this.btSection, settings: this.settings, narrow, showSidebar: !narrow && this.collapsed,
        tabBarInset: narrow ? narrowBarClearance(0) : 0, onSidebar: (): void => this.setSidebarCollapsed(false),
        onSection: (section: BtHomeSection): void => { this.btSection = section; },
        onPlay: (playback: BtStreamPlayback): void => { this.returnBtSection = this.btSection; this.historyDirty = true; this.loader.reset(); void pushBtPlayback(this.getUIContext(), playback, this.settings.defaultEngine); },
        onPlayLocal: (uri: string, title: string, playlist: ReadonlyArray<MediaItem>): void => { this.returnBtSection = this.btSection;
          this.push(localRoute({ id: uri, uri, title }, this.settings.defaultEngine, false, this.settings.rememberPlaybackPosition, this.recordFor(uri), playlist)); },
        onDefaultDir: (uri: string): void => this.update({ btDefaultDownloadDirUri: uri }),
        onOpenSettings: (): void => { this.settingsVisible = true; } })
    } else if (this.activeMediaServer() !== undefined) {
      MediaServerBrowseContent({
        server: this.activeMediaServer() as SavedServer, browser: this.mediaServerBrowser, reloadRevision: this.mediaServerRevision,
        topInset, bottomInset, showBack: narrow, showSidebarButton: !narrow && this.collapsed,
        defaultEngine: this.settings.defaultEngine, rememberPlaybackPosition: this.settings.rememberPlaybackPosition,
        onBack: () => { this.onBackPress(); }, onShowSidebar: () => { this.setSidebarCollapsed(false); },
        onEditServer: () => this.showSheet('edit', this.activeMediaServer()),
        onNeedsReauth: () => this.showSheet('password', this.activeMediaServer()),
        onOpenDetail: (item: MediaServerItem, posterFile?: string) => this.openMediaServerDetailPage(item, posterFile),
        onBackHandlerChanged: (handler: () => boolean, active: boolean): void => { if (active || this.folderBack === handler) this.folderBack = active ? handler : undefined; }
      })
    } else if (this.location !== undefined) {
      FolderContent({
        title: rootTitle(this.location, this.savedFolders(), this.savedServers()), topInset, bottomInset,
        showBack: narrow || parentLocation(this.location) !== undefined, showSidebarButton: !narrow && this.collapsed,
        view: this.view, localChildViews: this.childViews, path: this.location.path, status: this.status, message: this.message,
        layout: this.settings.homeLayout ?? 'compact', posterWallEnabled: this.settings.posterWallEnabled ?? false, posterLanguage: this.settings.posterLanguage ?? 'zh-CN',
        tmdbApiBaseUrl: this.settings.tmdbApiBaseUrl ?? DEFAULT_TMDB_API_BASE, tmdbImageBaseUrl: this.settings.tmdbImageBaseUrl ?? DEFAULT_TMDB_IMAGE_BASE, posterSnapshot: this.posterSnapshot,
        sortField: this.settings.sortField === 'recent' || this.settings.sortField === 'year' ? this.settings.sortField : 'name', sortAscending: this.settings.sortAscending ?? defaultAscending(this.settings.sortField === 'recent' || this.settings.sortField === 'year' ? this.settings.sortField : 'name'),
        defaultEngine: this.settings.defaultEngine, isNetwork: this.location?.kind === 'server',
        tiles: this.tiles, historyRevision: this.historyRevision, localProgressOf: (p: string): EpisodeProgress | undefined => this.localProgressOf(p),
        rootId: this.location.rootId, serverPrefix: this.serverPrefix, localTargets: this.savedFolders(), browser: this.browser,
        onLocalPoster: (snap: PosterLayoutSnapshot): void => { this.localPoster = snap; }, refreshing: this.refreshing, offlinePoster: this.offlinePoster, openingVideoKey: this.openingVideoKey,
        onRefresh: (): Promise<void> => this.refreshCurrentLocation(), onSelectionChange: (active: boolean) => { this.selectionActive = active; },
        onDeleted: (p: string, directory: boolean) => removeDeletedHistory(this.localPaths, p, directory, (v: string): string => this.mediaIdFor(v), this.historyStore, this.location?.kind === 'local'),
        onFilesChanged: (deleted: boolean) => { void this.loadHistory(); if (deleted || this.location?.kind === 'server') { this.listedRootId = ''; void this.refreshCurrentLocation(); } },
        onOpenFolder: (path: string) => this.openPath(path), onOpenDetail: (group: PosterGroup, match: PosterMatch | undefined, posterFile?: string) => this.openPosterDetailPage(group, match, posterFile),
        onNavigate: (path: string) => this.openPath(path), onPlay: (p: string) => this.play(p, this.settings.defaultEngine), onPlayWith: (p: string, engine: 'avplayer' | 'mpv') => this.play(p, engine),
        onToggleWatched: (p: string, watched: boolean, batch: boolean) => this.toggleWatched(p, watched, batch), onShowInfo: (p: string) => { this.infoPath = p; },
        onSortChange: (field: 'name' | 'recent' | 'year', ascending: boolean) => { this.update({ sortField: field, sortAscending: ascending }); this.refreshView(); },
        onLayoutChange: (layout: HomeLayout) => { this.update({ homeLayout: layout }); this.refreshView(); },
        onReauthorize: () => { void this.addFolder(this.location?.kind === 'local' ? this.location.rootId : undefined); },
        onRootFallback: () => this.goRoot(), onRetry: () => { void this.refreshCurrentLocation(); },
        onEditServer: () => this.showSheet('edit', this.savedServers().find((s: SavedServer): boolean => s.id === this.location?.rootId)),
        onOpenSettings: () => { this.settingsVisible = true; }, onBack: () => { this.onBackPress(); }, onShowSidebar: () => { this.setSidebarCollapsed(false); },
        onBackHandlerChanged: (handler: () => boolean, active: boolean): void => { if (active || this.folderBack === handler) this.folderBack = active ? handler : undefined; }
      })
    }
  }

  @Builder
  private narrow() {
    NarrowHome({ tab: this.narrowTab, selectionActive: this.selectionActive, openingContinueId: this.openingVideoKey,
      continueItems: this.sidebarCache.continueItems(this.continueList(), this.loader.facts, this.loader.frames, this.posterTitles),
      folders: this.sidebarCache.folders(this.savedFolders(), this.counts), servers: this.sidebarCache.servers(this.savedServers(), this.serverMonitor.snapshot(), this.serverStatusRev),
      selectedRootId: this.location === undefined ? '' : this.location.rootId, browsing: memoryOf(this.memory, this.narrowTab) !== undefined,
      topInset: this.homeTopInsetVp, bottomInset: this.homeBottomInsetVp,
      browser: (): void => { this.folderContent(this.homeTopInsetVp, narrowBarClearance(this.homeBottomInsetVp), true); },
      onOpenFile: () => { void this.openSingleFile(); }, onRemoveContinue: (id: string) => this.removeContinue(id),
      onTabChange: (tab: NarrowTab) => this.changeTab(tab), onOpenContinue: (id: string) => this.openContinue(id), onTabInteraction: () => { this.narrowInteractionRevision++; },
      onSelectFolder: (id: string) => this.selectRoot('local', id), onAddFolder: () => { void this.addFolder(); },
      onSelectServer: (id: string) => this.selectRoot('server', id, true), onAddServer: () => this.showSheet('add', undefined),
      onEditServer: (id: string) => this.showSheet('edit', this.savedServers().find((s: SavedServer): boolean => s.id === id)),
      onDeleteServer: (id: string) => this.confirmDeleteServer(id), onRemoveFolder: (id: string) => { void this.removeFolder(id); },
      onBackToList: () => { if (this.narrowTab === 'settings') this.settingsStack.clear(); else if (this.narrowTab === 'bt') this.btSection = 'bt-browse'; else this.memory = forget(this.memory, this.narrowTab); } })
  }

  pageTransition() { PageTransitionEnter({ duration: Motion.fadeFast, curve: Curve.EaseOut }).opacity(1); PageTransitionExit({ duration: Motion.fadeFast, curve: Curve.EaseIn }).opacity(1); }
  private setSidebarCollapsed(value: boolean): void { this.getUIContext().animateTo({ curve: Motion.springPanel }, () => { this.collapsed = value; }); }
  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      if (this.docked()) {
        DockedContent({ collapsed: this.collapsed, topInset: this.homeTopInsetVp, started: this.started,
          hasLocation: this.location !== undefined || this.btSection !== undefined,
          folder: (): void => { this.folderContent(this.homeTopInsetVp, this.homeBottomInsetVp, false); },
          onShowSidebar: () => { this.setSidebarCollapsed(false); }, onAddFolder: () => { void this.addFolder(); }, onAddServer: () => this.showSheet('add', undefined), onOpenFile: () => { void this.openSingleFile(); } })
      } else if (this.started) { this.narrow() }
      else { Column() { LoadingProgress().width(28).height(28).color(Tokens.textSecondary).accessibilityText('正在加载') }.width('100%').height('100%').justifyContent(FlexAlign.Center) }
      EdgeFades({ topInset: this.homeTopInsetVp, bottomInset: this.homeBottomInsetVp, showTop: !this.ownsTopFade(), showBottom: this.docked() })
      if (this.started && this.docked() && !this.collapsed) {
        Column() {
          FloatingSidebar({
            openingContinueId: this.openingVideoKey, continueItems: this.sidebarCache.continueItems(this.continueList(), this.loader.facts, this.loader.frames, this.posterTitles),
            folders: this.sidebarCache.folders(this.savedFolders(), this.counts), servers: this.sidebarCache.servers(this.savedServers(), this.serverMonitor.snapshot(), this.serverStatusRev),
            selectedRootId: this.btSection !== undefined || this.location === undefined ? '' : this.location.rootId,
            btSection: this.btSection,
            onBtSection: (section: BtHomeSection): void => { this.btSection = section; this.settingsVisible = false; this.loader.reset(); },
            onOpenContinue: (id: string) => this.openContinue(id), onRemoveContinue: (id: string) => this.removeContinue(id), onClearContinue: () => this.clearContinue(),
            onSelectFolder: (id: string) => this.selectRoot('local', id, this.btSection !== undefined), onAddFolder: () => { void this.addFolder(); }, onOpenFile: () => { void this.openSingleFile(); },
            onSelectServer: (id: string) => this.selectRoot('server', id, true), onAddServer: () => this.showSheet('add', undefined),
            onEditServer: (id: string) => this.showSheet('edit', this.savedServers().find((s: SavedServer): boolean => s.id === id)),
            onDeleteServer: (id: string) => this.confirmDeleteServer(id), onRemoveFolder: (id: string) => { void this.removeFolder(id); }, onOpenSettings: () => { this.settingsVisible = true; }, onCollapse: () => { this.setSidebarCollapsed(true); }
          })
        }
        .enabled(!this.selectionActive).height('100%').padding({ left: Tokens.sidebarInset, top: this.homeTopInsetVp + Tokens.sidebarInset, bottom: this.homeBottomInsetVp + Tokens.sidebarInset })
        .transition(TransitionEffect.move(TransitionEdge.START).animation({ curve: Motion.springPanel }).combine(TransitionEffect.OPACITY.animation({ duration: Motion.fadeFast, curve: Curve.EaseOut })))
      }
      SettingsPanel({ visible: $settingsVisible, settings: $settings, stack: this.settingsStack, split: $settingsSplit, embedded: !this.docked(),
        topInset: this.homeTopInsetVp, bottomInset: narrowBarClearance(this.homeBottomInsetVp), safeBottomInset: this.homeBottomInsetVp,
        windowWidth: this.windowWidth, windowHeight: this.windowHeight, onBack: () => this.closeTopLayer(), onChange: (next: AppPreferences) => this.applySettings(next),
        onBtChange: (patch: PreferencesPatch): void => this.update(patch), onClosed: () => this.focusSettingsEntry(), onHistoryCleared: () => { void this.loadHistory(); }, onThumbsCleared: () => this.thumbsCleared() })
      if (this.infoPath !== '') { FileInfoDialog({ path: this.infoPath, facts: infoFacts(this.view.videos, this.infoPath, this.location?.kind === 'local', this.loader.facts, (p: string): string => this.mediaIdFor(p)), onClose: () => { this.infoPath = ''; } }) }
      if (this.sheetVisible) { ServerSheet({ mode: this.sheetMode, initial: this.sheetServer, onSaved: (server: SavedServer) => this.serverSaved(server), onDeleted: (id: string) => this.serverDeleted(id), onTest: testServer, onClose: () => { this.sheetVisible = false; }, onBackHandlerChanged: (handler) => { this.sheetBack = handler; } }) }
      if (this.btContinueItem !== undefined && this.context !== undefined) {
        BtContinueDialogHost({ item: this.btContinueItem, hostContext: this.context, settings: this.settings,
          onBeforePush: (): void => { this.historyDirty = true; this.loader.reset(); }, onDone: (): void => { this.btContinueItem = undefined; this.openingVideoKey = ''; },
          onRemove: (): void => { const target = this.btContinueItem; if (target !== undefined) this.removeContinue(target.id); } })
      }
    }
    .width('100%').height('100%').backgroundColor(Tokens.bg)
    .opacity(this.started ? 1 : 0).scale({ x: this.started ? 1 : 0.985, y: this.started ? 1 : 0.985 })
    .animation({ duration: Motion.fadeNormal, curve: Curve.EaseOut })
    .onAreaChange((_old: Area, area: Area) => {
      const wasDocked: boolean = this.docked();
      this.windowWidth = Number(area.width); this.windowHeight = Number(area.height);
      if (wasDocked === this.docked()) return;
      if (wasDocked && this.started) this.narrowTab = this.settingsVisible ? 'settings' :
        this.btSection !== undefined ? 'bt' : tabForLocation(this.location, this.continueList().length > 0);
      else if (this.started && this.location === undefined) {
        const start: BrowseLocation | undefined = this.startLocation();
        if (start !== undefined) void this.open(start);
      }
    })
    .onKeyEvent((event: KeyEvent) => { if (event.type === KeyType.Down && event.keyCode === KeyCode.KEYCODE_ESCAPE) this.closeTopLayer(); })
  }
}
