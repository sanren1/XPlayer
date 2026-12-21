import { TouchFeedback } from '../TouchFeedback';
import { common } from '@kit.AbilityKit';
import type { MediaItem } from '../../media/MediaItem';
import torrentNapi from 'libxplayer_torrent.so';
import type { TorrentFileInfo, TorrentMetadata } from 'libxplayer_torrent.so';
import { SavedLocalFolder } from '../../data/LocalFolderModel';
import { AppPreferences, DEFAULT_PREFERENCES } from '../../data/PreferencesModel';
import { formatSize } from '../../data/MediaInfoModel';
import { BtDownloadManager } from '../../media/BtDownloadManager';
import { BtMergedResourceItem, BtResourceItem, BtResourceLocation, BtResourceOffer, BtSiteId,
  btResourceLocations, collectSubgroups, mergeCrossSiteItems } from '../../media/BtRssModel';
import { BtAnimeGroup, groupBtItemsByAnime } from '../../media/BtAnimeGroupModel';
import { BtEndpoints, BtSearchResult, BtSourceService } from '../../media/BtSourceService';
import { BtSourceRule } from '../../media/BtSubscriptionModel';
import { BtSourceInput, BtStreamPlayback, BtStreamSession, formatBtErrorMessage, trimBtStreamCache } from '../../media/BtStreamSession';
import { matchBtSelectedFiles, sanitizeTorrentFileName } from '../../media/BtStreamModel';
import { displayNameFromUri, LocalFolderRepository, PickedLocalFolder } from '../../media/LocalFolderRepository';
import { CopyTransferView, EMPTY_COPY_TRANSFER, transferActiveCount } from '../../media/TransferCenterModel';
import { MikanClient } from '../../media/MikanClient';
import { DEFAULT_DMHY_BASE_URL, DEFAULT_MIKAN_BASE_URL, DEFAULT_TRACKER_LIST_URL } from '../../media/TrackerListModel';
import { TrackerListService } from '../../media/TrackerListService';
import { Tokens } from '../../theme/Tokens';
import { Motion } from '../../theme/Motion';
import { EdgeFades } from '../EdgeFades';
import { EmptyState } from '../EmptyState';
import { GlassSurface, ImmersivePressSurface, TouchLightButton } from '../GlassSurface';
import { SymbolButton } from '../SymbolButton';
import { LocalTargetSheet } from '../home/LocalTargetSheet';
import { BtAddLinkDialog, BtManualAction, BtManualSource } from './BtAddLinkDialog';
import { BtBufferDialog } from './BtBufferDialog';
import { BtFilePickerDialog, BtPickMode } from './BtFilePickerDialog';
import { BtDownloadContent } from './BtDownloadContent';
import { BtHomeSection } from '../../data/HomePageModel';

const HEADER_VP: number = 52;
const ACTION_PILL_HEIGHT: number = 44;
const DMHY_BADGE_BG: string = '#26F59E0B';
const DMHY_BADGE_TEXT: string = '#D97706';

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
  @Prop folders: Array<SavedLocalFolder> = [];
  @Prop defaultDownloadDirUri: string = '';
  openManualOnAppear: boolean = false;
  @Prop rememberPosition: boolean = true;
  @Prop cacheLimitMb: number = 2048;
  @Prop prebufferMb: number = 2;
  @Prop tabBarInset: number = 0;
  @Prop showSidebarButton: boolean = false;
  @Prop narrow: boolean = false;
  onShowSidebar: () => void = () => {};
  onDownloads: () => void = () => {};
  onPlay: (playback: BtStreamPlayback) => void = (playback: BtStreamPlayback): void => { void playback.stop(); };
  @State private keyword: string = '';
  @State private selectedSites: Array<BtSiteId> = [];
  @State private selectedResolutions: Array<string> = [];
  @State private selectedSubgroups: Array<string> = [];
  @State private items: Array<BtResourceItem> = [];
  @State private sources: Array<BtSourceRule> = [];
  @State private sizeFirst: boolean = false;
  @State private filterOpen: boolean = false;
  @State private barHeight: number = 0;
  @State private contentAlpha: number = 1;
  @State private contentOffset: number = 0;
  @State private failures: Array<string> = [];
  @State private loading: boolean = false;
  @State private searchProgress: string = '';
  private alive: boolean = false;
  private queryId: number = 0;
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
  private readonly localFolders: LocalFolderRepository = new LocalFolderRepository();

  aboutToAppear(): void {
    this.alive = true;
    this.barHeight = this.topInset + Tokens.space3 + HEADER_VP;
    const cacheDir: string = this.context().cacheDir;
    try { torrentNapi.initSession(cacheDir); } catch (_) {}
    void TrackerListService.forCache(cacheDir).getTrackers(this.trackerUrl).catch((): void => {});
    void trimBtStreamCache(cacheDir, this.cacheLimitMb * 1024 * 1024).catch((): void => {});
    void this.query();
    if (this.openManualOnAppear) this.openAddLink();
  }

  private sourcesChanged(): void {
    if (this.alive) void this.query();
  }

  aboutToDisappear(): void {
    this.alive = false;
    this.queryId += 1;
    this.filesDialog?.close();
    this.addLinkDialog?.close();
    this.bufferDialog?.close();
    this.targetDialog?.close();
    this.cancel();
  }

  private async query(): Promise<void> {
    const id: number = ++this.queryId;
    this.loading = true;
    this.items = [];
    this.failures = [];
    this.searchProgress = this.keyword.trim() === '' ? '正在获取资源…' : '正在搜索资源…';
    const endpoints: BtEndpoints = { mikanBaseUrl: this.mikanBaseUrl, dmhyBaseUrl: this.dmhyBaseUrl };
    try {
      const result: BtSearchResult = await BtSourceService.query(this.keyword, 'all', endpoints, this.context().cacheDir,
        (batch: BtSearchResult, completed: number, total: number): boolean => {
          if (!this.alive || this.queryId !== id) return false;
          this.showSearchBatch(batch);
          this.searchProgress = `已查询 ${completed} / ${total} 个数据源`;
          return true;
        });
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
        await session.stop();
        this.checkAttempt(id);
        this.session = undefined;
        if (this.nextLocation >= this.locations.length) throw error as Error;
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
    const raw: Array<BtResourceItem> = this.items.filter((item: BtResourceItem): boolean =>
      (this.selectedResolutions.length === 0 ||
        (item.resolution !== undefined && this.selectedResolutions.includes(item.resolution))) &&
      (this.selectedSubgroups.length === 0 ||
        (item.subgroup !== undefined && this.selectedSubgroups.includes(item.subgroup)))
    ).sort((a: BtResourceItem, b: BtResourceItem): number => (b.pubDateMs ?? 0) - (a.pubDateMs ?? 0));
    const items: Array<BtMergedResourceItem> = mergeCrossSiteItems(raw)
      .filter((item: BtMergedResourceItem): boolean => this.selectedSites.length === 0 ||
        item.offers.some((offer: BtResourceOffer): boolean => this.selectedSites.includes(offer.sourceId)));
    return this.sizeFirst ? items.sort((a: BtMergedResourceItem, b: BtMergedResourceItem): number =>
      (b.sizeBytes ?? 0) - (a.sizeBytes ?? 0)) : items;
  }

  private metaDetail(item: BtMergedResourceItem): string {
    const parts: Array<string> = [];
    if (item.subgroup !== undefined) parts.push(item.subgroup);
    if (item.resolution !== undefined) parts.push(item.resolution);
    if (item.episodeLabel !== undefined) parts.push('第 ' + item.episodeLabel + ' 集');
    if (item.sizeBytes !== undefined) parts.push(formatSize(item.sizeBytes));
    if (item.pubDateMs !== undefined) parts.push(formatRelativeDate(item.pubDateMs));
    return parts.join(' · ');
  }

  private hasFilters(): boolean {
    return this.selectedSites.length > 0 || this.selectedResolutions.length > 0 ||
      this.selectedSubgroups.length > 0 || this.sizeFirst;
  }

  private resetFilters(): void {
    this.selectedSites = [];
    this.selectedResolutions = [];
    this.selectedSubgroups = [];
    this.sizeFirst = false;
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
          Row({ space: Tokens.space2 }) {
            BtFilterChip({ label: '最新', active: !this.sizeFirst,
              onTap: (): void => { if (this.sizeFirst) this.changeFilter((): void => { this.sizeFirst = false; }); } })
            BtFilterChip({ label: '体积优先', active: this.sizeFirst,
              onTap: (): void => { if (!this.sizeFirst) this.changeFilter((): void => { this.sizeFirst = true; }); } })
          }.width('100%')
          Row({ space: Tokens.space2 }) {
            BtFilterChip({ label: '重置筛选', active: false,
              onTap: (): void => this.changeFilter((): void => this.resetFilters()) })
          }.width('100%')
        }.width('100%').padding(Tokens.space3)
      }.width('100%').align(Alignment.Top).constraintSize({ maxHeight: 460 })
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
          GlassSurface({ radius: HEADER_VP / 2, fillHeight: true, fitWidth: true, translucent: true, interactive: true }) {
            Row() {
              Text('BT 资源').fontSize(Tokens.fontTitle).fontColor(Tokens.text).fontWeight(FontWeight.Medium).maxLines(1)
            }.constraintSize({ minWidth: 108 }).height('100%').justifyContent(FlexAlign.Center).alignItems(VerticalAlign.Center)
              .padding({ left: Tokens.space4, right: Tokens.space4 })
          }
        }.height(HEADER_VP)
      }
      Row() {
        GlassSurface({ radius: HEADER_VP / 2, fillHeight: true, translucent: true, interactive: true }) {
          Row({ space: Tokens.space2 }) {
            SymbolGlyph($r('sys.symbol.magnifyingglass')).fontSize(19).fontWeight(FontWeight.Medium).fontColor([Tokens.textSecondary])
            TextInput({ placeholder: '搜索番剧或关键词', text: this.keyword })
              .layoutWeight(1).constraintSize({ minWidth: 0 }).height('100%').padding({ left: 0, right: 0 }).backgroundColor(Color.Transparent)
              .fontSize(Tokens.fontBody).fontColor(Tokens.text).placeholderColor(Tokens.textSecondary)
              .enterKeyType(EnterKeyType.Search).cancelButton({ style: CancelButtonStyle.INPUT })
              .maxLength(120).accessibilityText('搜索番剧或关键词')
              .onChange((value: string): void => { this.keyword = value; })
              .onSubmit((): void => { void this.query(); })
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
            Button('搜索', { type: ButtonType.Capsule }).height(38).fontSize(Tokens.fontCaption)
              .padding({ left: this.narrow ? 10 : 14, right: this.narrow ? 10 : 14 }).flexShrink(0)
              .fontColor(Color.White).backgroundColor(Tokens.accentFill).onClick((): void => { void this.query(); })
          }.width('100%').height('100%').alignItems(VerticalAlign.Center).padding({ left: Tokens.space3, right: Tokens.space1 })
        }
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
    }
    .width('100%').padding({ left: Tokens.space3, right: Tokens.space3, top: this.topInset + Tokens.space3 })
    .onAreaChange((_old: Area, area: Area): void => { this.barHeight = Number(area.height); })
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

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      Stack() {
          List({ space: Tokens.space2 }) {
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
          .opacity(this.contentAlpha).translate({ y: this.contentOffset })
          .transition(TransitionEffect.OPACITY.animation({ duration: Motion.fadeFast, curve: Curve.EaseOut })
            .combine(TransitionEffect.translate({ y: 12 }).animation({ curve: Motion.springList })))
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
            cacheLimitMb: this.settings.btStreamCacheLimitMb ?? 2048, rememberPosition: this.settings.rememberPlaybackPosition,
            prebufferMb: this.settings.btPrebufferMb ?? 2,
            narrow: this.narrow, showSidebarButton: this.showSidebar, tabBarInset: this.tabBarInset,
            onShowSidebar: this.onSidebar, onDownloads: (): void => this.onSection('bt-downloads'), onPlay: this.onPlay
          })
        }
        .width('100%').height('100%')
        .transition(TransitionEffect.OPACITY.animation({ duration: Motion.fadeFast, curve: Curve.EaseOut })
          .combine(TransitionEffect.translate({ y: 10 }).animation({ curve: Motion.springPanel })))
      }
    }.width('100%').height('100%')
  }
}
