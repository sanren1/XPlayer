import { LengthMetrics } from '@kit.ArkUI';
import { TouchFeedback } from '../../TouchFeedback';
import type { MaterialLevelOption } from '../../../data/PreferencesModel';
import { common } from '@kit.AbilityKit';
import { displayNameFromUri, LocalFolderRepository } from '../../../media/LocalFolderRepository';
import {
  BT_CACHE_LIMIT_OPTIONS as LIMITS_MB,
  BT_CONCURRENCY_OPTIONS as CONCURRENCY,
  BT_DOWNLOAD_LIMIT_OPTIONS as DOWNLOAD_LIMITS,
  BT_PREBUFFER_OPTIONS as PREBUFFER_MB,
  BT_UPLOAD_LIMIT_OPTIONS as UPLOAD_LIMITS,
  PreferencesPatch
} from '../../../data/PreferencesModel';
import { formatSize } from '../../../data/MediaInfoModel';
import { btStreamCacheBytes, trimBtStreamCache } from '../../../media/BtStreamSession';
import { BtSourceRule, BtSubscriptionRecord } from '../../../media/BtSubscriptionModel';
import { BtSubscriptionService } from '../../../media/BtSubscriptionService';
import { TrackerListService, TrackerRefreshResult } from '../../../media/TrackerListService';
import {
  DEFAULT_DMHY_BASE_URL, DEFAULT_MIKAN_BASE_URL, DEFAULT_TRACKER_LIST_URL, FALLBACK_TRACKERS,
  sanitizeBtBaseUrl, sanitizeBtTrackerUrl
} from '../../../media/TrackerListModel';
import { Tokens } from '../../../theme/Tokens';
import { immersiveMenuMaterial } from '../../GlassSurface';
import { GroupCard } from '../../GroupCard';
import { SheetDialog } from '../../SheetDialog';
import { BtCustomSiteDialog } from '../BtCustomSiteDialog';
import { BtSubscriptionDialog } from '../BtSubscriptionDialog';
import { ControlledSwitchRow as SwitchRow, ListRow, SettingsChoice, settingsGroupHeader } from '../rows/NativeSettingsRows';

@Component
struct ControlledSelectRow {
  @Prop title: string = '';
  @Prop isEnabled: boolean = true;
  options: Array<string> = [];
  @Prop selectedIndex: number = 0;
  onSelect: (index: number) => void = () => {};
  @State private menuOpen: boolean = false;
  @StorageLink('xp_material_level') private materialLevel: MaterialLevelOption = 'adaptive';
  @StorageLink('xp_material_enabled') private materialEnabled: boolean = true;
  private touchFeedback: TouchFeedback | undefined = undefined;

  aboutToAppear(): void {
    this.touchFeedback = new TouchFeedback(this.getUIContext());
  }

  private ensureTouchFeedback(): TouchFeedback {
    if (this.touchFeedback === undefined) {
      this.touchFeedback = new TouchFeedback(this.getUIContext());
    }
    return this.touchFeedback;
  }

  @Builder private menu() {
    Menu() {
      ForEach(this.options, (label: string, index: number) => {
        MenuItem({ content: label }).selected(index === this.selectedIndex).selectIcon(true)
          .onClick((): void => { this.onSelect(index); this.menuOpen = false; })
      }, (label: string, index: number): string => index + ':' + label + ':' + (index === this.selectedIndex ? '1' : '0'))
    }
  }

  build() {
    Button({ type: ButtonType.Normal, stateEffect: false }) {
      Row({ space: 8 }) {
        Text(this.title).fontSize(Tokens.fontBody).fontColor(Tokens.text).layoutWeight(1)
        Row({ space: 6 }) {
          Text(this.options[this.selectedIndex] ?? '')
            .fontSize(Tokens.fontBody).fontColor(Tokens.textSecondary).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          SymbolGlyph($r('sys.symbol.chevron_down')).fontSize(14).fontColor([Tokens.textSecondary])
        }
        .alignItems(VerticalAlign.Center).constraintSize({ maxWidth: '50%' })
        .bindMenu(this.menuOpen, this.menu, {
          placement: Placement.BottomRight,
          systemMaterial: immersiveMenuMaterial(this.materialEnabled, this.materialLevel),
          onDisappear: (): void => { this.menuOpen = false; }
        })
      }
      .width('100%').constraintSize({ minHeight: 56 }).padding({ left: 16, right: 16, top: 8, bottom: 8 })
    }
    .attributeModifier(this.ensureTouchFeedback())
    .width('100%').height('auto').padding(0)
    .backgroundColor(Color.Transparent)
    .accessibilityText(this.title + ' ' + (this.options[this.selectedIndex] ?? ''))
    .enabled(this.isEnabled)
    .onClick((): void => { this.menuOpen = true; })
  }
}

type BtEndpoint = 'mikan' | 'dmhy' | 'tracker';
const LIMIT_LABELS: Array<string> = ['512 MB', '1 GB', '2 GB', '4 GB'];
const CONCURRENCY_LABELS: Array<string> = ['1', '2', '3'];
const UPLOAD_LABELS: Array<string> = ['不限速', '512 KB/s', '1 MB/s', '2 MB/s'];
const DOWNLOAD_LABELS: Array<string> = ['不限速', '5 MB/s', '10 MB/s', '20 MB/s'];
const PREBUFFER_LABELS: Array<string> = ['1 MB', '2 MB', '4 MB'];

@CustomDialog
struct BtUrlDialog {
  controller: CustomDialogController = new CustomDialogController({ builder: undefined });
  title: string = '';
  current: string = '';
  defaultUrl: string = '';
  tracker: boolean = false;
  onSave: (url: string) => void = () => {};
  @State private input: string = '';

  aboutToAppear(): void {
    this.input = this.current;
  }

  private normalized(): string {
    return this.tracker ? sanitizeBtTrackerUrl(this.input, '') : sanitizeBtBaseUrl(this.input, '');
  }

  build() {
    SheetDialog({ title: this.title, panelMotion: true, primaryLabel: '保存', primaryEnabled: this.normalized().length > 0,
      onClose: (): void => this.controller.close(), onPrimary: (): void => {
        const url: string = this.normalized();
        if (url.length === 0) return;
        this.controller.close();
        this.onSave(url);
      }
    }) {
      GroupCard() {
        TextInput({ placeholder: 'https://', text: this.input }).type(InputType.URL).fontColor(Tokens.text)
          .fontSize(Tokens.fontBody).backgroundColor(Color.Transparent).height(Tokens.touchMin)
          .accessibilityText(this.title).maxLength(500).onChange((value: string): void => { this.input = value; })
      }
      if (this.normalized().length === 0) {
        Text('请输入有效的 HTTPS 地址').fontSize(Tokens.fontCaption).fontColor(Tokens.danger).padding(Tokens.space2)
      }
      Button('恢复默认', { type: ButtonType.Capsule, stateEffect: false })
        .attributeModifier(new TouchFeedback(this.getUIContext()))
        .backgroundColor(Tokens.accentSoft).fontColor(Tokens.accent).height(Tokens.touchMin)
        .margin({ top: Tokens.space2 })
        .onClick((): void => { this.input = this.defaultUrl; })
    }
  }
}

@CustomDialog
struct BtConfirmDialog {
  controller: CustomDialogController = new CustomDialogController({ builder: undefined });
  title: string = '';
  message: string = '';
  primaryLabel: string = '';
  onConfirm: () => void = () => {};

  build() {
    SheetDialog({ title: this.title, panelMotion: true, primaryLabel: this.primaryLabel, primaryTone: 'danger',
      onClose: (): void => this.controller.close(),
      onPrimary: (): void => { this.controller.close(); this.onConfirm(); }
    }) {
      Text(this.message).fontSize(Tokens.fontBody).fontColor(Tokens.textSecondary).padding(Tokens.space2)
    }
  }
}

@Component
export struct BtSettingsPage {
  @Prop mikan: string = '';
  @Prop dmhy: string = '';
  @Prop tracker: string = '';
  @Prop defaultDownloadDirUri: string = '';
  @Prop cacheLimitMb: number = 2048;
  @Prop maxConcurrent: number = 2;
  @Prop uploadLimit: number = 512;
  @Prop downloadLimit: number = 0;
  @Prop enableDht: boolean = true;
  @Prop enableLsd: boolean = true;
  @Prop useSystemProxy: boolean = false;
  @Prop prebufferMb: number = 2;
  @Prop narrow: boolean = false;
  @Prop topClearance: number = 72;
  @Prop bottomClearance: number = 20;
  onPatch: (patch: PreferencesPatch) => void = () => {};
  onChoice: (choice: SettingsChoice) => void = () => {};
  @State private cacheText: string = '';
  @State private trackerCount: number = 0;
  @State private refreshing: boolean = false;
  @State private subscriptions: Array<BtSubscriptionRecord> = [];
  @State private customSites: Array<BtSourceRule> = [];
  @State private rules: Array<BtSourceRule> = [];
  @State private webSourceCount: number = 0;
  @State private updatingSources: boolean = false;
  @State private pickingDefaultDir: boolean = false;
  private readonly localFolders: LocalFolderRepository = new LocalFolderRepository();
  private alive: boolean = false;
  private urlDialog: CustomDialogController | undefined;
  private confirmationDialog: CustomDialogController | undefined;
  private subscriptionDialog: CustomDialogController | undefined;
  private customSiteDialog: CustomDialogController | undefined;

  aboutToAppear(): void {
    this.alive = true;
    void this.readStats();
    void this.readSources();
  }

  aboutToDisappear(): void {
    this.alive = false;
    this.urlDialog?.close();
    this.confirmationDialog?.close();
    this.subscriptionDialog?.close();
    this.customSiteDialog?.close();
  }

  private cacheDir(): string {
    return (this.getUIContext().getHostContext() as common.UIAbilityContext).cacheDir;
  }

  private sourceService(): BtSubscriptionService {
    return BtSubscriptionService.forCache(this.cacheDir());
  }

  private async readSources(): Promise<void> {
    try {
      const subscriptions: Array<BtSubscriptionRecord> = await this.sourceService().listSubscriptions();
      const customSites: Array<BtSourceRule> = await this.sourceService().listCustomSites();
      const rules: Array<BtSourceRule> = await this.sourceService().listRules();
      if (!this.alive) return;
      this.subscriptions = subscriptions;
      this.customSites = customSites;
      this.rules = rules.filter((rule: BtSourceRule): boolean => rule.factoryId === 'rss');
      this.webSourceCount = rules.filter((rule: BtSourceRule): boolean => rule.factoryId === 'web-selector').length;
    } catch (_) {
      if (this.alive) this.getUIContext().getPromptAction().showToast({ message: '无法读取数据源设置' });
    }
  }

  private addSubscription(): void {
    this.subscriptionDialog = new CustomDialogController({
      builder: BtSubscriptionDialog({ cacheDir: this.cacheDir(), onAdded: (): void => { void this.readSources(); } }),
      customStyle: true, alignment: this.narrow ? DialogAlignment.Bottom : DialogAlignment.Center
    });
    this.subscriptionDialog.open();
  }

  private manageSubscription(subscription: BtSubscriptionRecord): void {
    this.subscriptionDialog = new CustomDialogController({
      builder: BtSubscriptionDialog({
        cacheDir: this.cacheDir(),
        editing: subscription,
        onAdded: (): void => { void this.readSources(); },
        onDelete: (): void => this.confirmRemoveSubscription(subscription)
      }),
      customStyle: true, alignment: this.narrow ? DialogAlignment.Bottom : DialogAlignment.Center
    });
    this.subscriptionDialog.open();
  }

  private async updateSources(action: () => Promise<void>): Promise<void> {
    if (this.updatingSources) return;
    this.updatingSources = true;
    try {
      await action();
    } catch (_) {
      if (this.alive) this.getUIContext().getPromptAction().showToast({ message: '无法更新数据源，请重试' });
    } finally {
      if (this.alive) {
        await this.readSources();
        this.updatingSources = false;
      }
    }
  }

  private async readStats(): Promise<void> {
    const dir: string = this.cacheDir();
    const size: number = await btStreamCacheBytes(dir).catch((): number => -1);
    const service: TrackerListService = TrackerListService.forCache(dir);
    const count: number = await service.cachedCount();
    if (!this.alive) return;
    this.cacheText = size >= 0 ? formatSize(size) : '未知';
    if (count > 0) {
      this.trackerCount = count;
    } else {
      this.trackerCount = FALLBACK_TRACKERS.length;
      void this.refresh(true);
    }
  }

  private async pickDefaultDownloadDir(): Promise<void> {
    if (this.pickingDefaultDir) return;
    this.pickingDefaultDir = true;
    try {
      const folder = await this.localFolders.pickWritableFolder(this.getUIContext().getHostContext() as common.UIAbilityContext);
      if (folder !== undefined && this.alive) {
        this.onPatch({ btDefaultDownloadDirUri: folder.uri });
        this.getUIContext().getPromptAction().showToast({ message: '已更新默认下载目录' });
      }
    } catch (_) {
      if (this.alive) this.getUIContext().getPromptAction().showToast({ message: '无法写入此目录，请重新选择' });
    } finally {
      if (this.alive) this.pickingDefaultDir = false;
    }
  }

  private async refresh(silent: boolean = false, url: string = this.tracker): Promise<void> {
    if (this.refreshing) return;
    this.refreshing = true;
    try {
      const res: TrackerRefreshResult = await TrackerListService.forCache(this.cacheDir()).refreshTrackersWithStatus(url);
      if (!this.alive) return;
      this.trackerCount = res.trackers.length;
      if (!silent) {
        this.getUIContext().getPromptAction().showToast({
          message: res.fromNetwork ? `已更新 ${res.trackers.length} 条 Tracker` : '网络暂不可达，已使用缓存/保底列表'
        });
      }
    } finally {
      if (this.alive) this.refreshing = false;
    }
  }

  private edit(key: BtEndpoint, title: string, current: string): void {
    this.urlDialog = new CustomDialogController({
      builder: BtUrlDialog({ title, current, tracker: key === 'tracker',
        defaultUrl: key === 'mikan' ? DEFAULT_MIKAN_BASE_URL : key === 'dmhy' ? DEFAULT_DMHY_BASE_URL : DEFAULT_TRACKER_LIST_URL,
        onSave: (url: string): void => {
          if (key === 'mikan') this.onPatch({ mikanBaseUrl: url });
          else if (key === 'dmhy') this.onPatch({ dmhyBaseUrl: url });
          else { this.onPatch({ btTrackerListUrl: url }); void this.refresh(true, url); }
        }
      }), customStyle: true, alignment: this.narrow ? DialogAlignment.Bottom : DialogAlignment.Center
    });
    this.urlDialog.open();
  }

  private chooseLimit(): void {
    this.onChoice({ title: '在线缓冲上限', options: LIMIT_LABELS, selected: LIMITS_MB.indexOf(this.cacheLimitMb),
      onSelect: (index: number): void => {
        const limit: number = LIMITS_MB[index];
        this.onPatch({ btStreamCacheLimitMb: limit });
        void this.clear(limit * 1024 * 1024);
      } });
  }

  private chooseNumber(title: string, values: ReadonlyArray<number>, labels: Array<string>, current: number,
    apply: (value: number) => void): void {
    this.onChoice({ title, options: labels, selected: values.indexOf(current),
      onSelect: (index: number): void => apply(values[index]) });
  }

  private confirmClear(): void {
    this.openConfirmation('清除在线缓冲？', '正在播放的缓冲会保留。', '清除', (): void => { void this.clear(0); });
  }

  private addCustomSite(): void {
    this.customSiteDialog = new CustomDialogController({
      builder: BtCustomSiteDialog({
        cacheDir: this.cacheDir(),
        onSaved: (): void => { void this.readSources(); }
      }),
      customStyle: true, alignment: this.narrow ? DialogAlignment.Bottom : DialogAlignment.Center
    });
    this.customSiteDialog.open();
  }

  private editCustomSite(site: BtSourceRule): void {
    this.customSiteDialog = new CustomDialogController({
      builder: BtCustomSiteDialog({
        cacheDir: this.cacheDir(),
        editing: site,
        onSaved: (): void => { void this.readSources(); },
        onDelete: (): void => this.confirmRemoveCustomSite(site)
      }),
      customStyle: true, alignment: this.narrow ? DialogAlignment.Bottom : DialogAlignment.Center
    });
    this.customSiteDialog.open();
  }

  private confirmRemoveCustomSite(site: BtSourceRule): void {
    this.openConfirmation('删除自定义站点？', site.name, '删除', (): void => {
      void this.updateSources((): Promise<void> => this.sourceService().removeCustomSite(site.id));
    });
  }

  private confirmRemoveSubscription(subscription: BtSubscriptionRecord): void {
    this.openConfirmation('删除订阅源？', subscription.name, '删除', (): void => {
      void this.updateSources((): Promise<void> => this.sourceService().removeSubscription(subscription.id));
    });
  }

  private openConfirmation(title: string, message: string, primaryLabel: string, onConfirm: () => void): void {
    this.confirmationDialog = new CustomDialogController({
      builder: BtConfirmDialog({ title, message, primaryLabel, onConfirm }),
      customStyle: true, alignment: this.narrow ? DialogAlignment.Bottom : DialogAlignment.Center
    });
    this.confirmationDialog.open();
  }

  private async clear(limit: number): Promise<void> {
    try {
      await trimBtStreamCache(this.cacheDir(), limit);
      if (this.alive) {
        const size: number = await btStreamCacheBytes(this.cacheDir());
        if (this.alive) this.cacheText = formatSize(size);
      }
    } catch (_) {
      if (this.alive) this.getUIContext().getPromptAction().showToast({ message: '无法清除在线缓冲' });
    }
  }

  build() {
    List() {
      settingsGroupHeader('订阅源管理')
      ListItemGroup() {
        ListItem() { ListRow({ title: '添加订阅源', chevron: true, isEnabled: !this.updatingSources,
          onTap: (): void => this.addSubscription() }) }
        ForEach(this.subscriptions, (subscription: BtSubscriptionRecord) => {
          ListItem() {
            ListRow({ title: subscription.name, detail: subscription.rssCount + ' 个可用 RSS 源', chevron: true,
              isEnabled: !this.updatingSources, onTap: (): void => this.manageSubscription(subscription) })
          }
        }, (subscription: BtSubscriptionRecord): string => subscription.id + ':' + subscription.updatedMs)
      }.divider({ strokeWidth: 1, color: Tokens.separator, startMargin: 16, endMargin: 16 })
        .borderRadius(Tokens.radiusL).backgroundColor(Tokens.card).clip(true)
      settingsGroupHeader('数据源管理')
      ListItemGroup() {
        ForEach(this.rules, (rule: BtSourceRule) => {
          ListItem() { SwitchRow({ title: rule.name, on: rule.enabled, isEnabled: rule.supported && !this.updatingSources,
            detail: !rule.supported ? '需要 HTTPS RSS 地址' : rule.nsfw ? '成人内容' : rule.description,
            onToggle: (enabled: boolean): void => {
              void this.updateSources((): Promise<void> => this.sourceService().setRuleEnabled(rule.id, enabled));
            } }) }
        }, (rule: BtSourceRule): string => rule.id + ':' + rule.enabled)
        if (this.webSourceCount > 0) {
          ListItem() { ListRow({ title: '网页直链源暂未启用', trailing: this.webSourceCount + ' 个', interactive: false }) }
        }
      }.divider({ strokeWidth: 1, color: Tokens.separator, startMargin: 16, endMargin: 16 })
        .borderRadius(Tokens.radiusL).backgroundColor(Tokens.card).clip(true)
      settingsGroupHeader('站点与 Tracker')
      ListItemGroup() {
        ListItem() { ListRow({ title: '蜜柑地址', detail: this.mikan, chevron: true,
          onTap: (): void => this.edit('mikan', '蜜柑地址', this.mikan) }) }
        ListItem() { ListRow({ title: '动漫花园地址', detail: this.dmhy, chevron: true,
          onTap: (): void => this.edit('dmhy', '动漫花园地址', this.dmhy) }) }
        ForEach(this.customSites, (site: BtSourceRule) => {
          ListItem() {
            ListRow({ title: site.name, detail: site.searchUrl, chevron: true, isEnabled: !this.updatingSources,
              onTap: (): void => this.editCustomSite(site) })
          }
        }, (site: BtSourceRule): string => site.id + ':' + site.name + ':' + site.searchUrl)
        ListItem() { ListRow({ title: '手动添加站点', chevron: true, isEnabled: !this.updatingSources,
          onTap: (): void => this.addCustomSite() }) }
        ListItem() { ListRow({ title: 'Tracker 列表地址', detail: this.tracker, chevron: true,
          onTap: (): void => this.edit('tracker', 'Tracker 列表地址', this.tracker) }) }
        ListItem() { ListRow({ title: '立即刷新', trailing: this.refreshing ? '刷新中' : '已加载 ' + this.trackerCount + ' 条',
          action: true, isEnabled: !this.refreshing, onTap: (): void => { void this.refresh(); } }) }
      }.divider({ strokeWidth: 1, color: Tokens.separator, startMargin: 16, endMargin: 16 })
        .borderRadius(Tokens.radiusL).backgroundColor(Tokens.card).clip(true)
      settingsGroupHeader('下载与网络')
      ListItemGroup() {
        ListItem() { ListRow({ title: '默认下载目录',
          detail: this.defaultDownloadDirUri === '' ? '每次询问' : displayNameFromUri(this.defaultDownloadDirUri),
          chevron: true, isEnabled: !this.pickingDefaultDir,
          onTap: (): void => { void this.pickDefaultDownloadDir(); } }) }
        ListItem() { ControlledSelectRow({ title: '最大同时下载数', options: CONCURRENCY_LABELS,
          selectedIndex: Math.max(0, CONCURRENCY.indexOf(this.maxConcurrent)),
          onSelect: (index: number): void => this.onPatch({ btMaxConcurrentDownloads: CONCURRENCY[index] }) }) }
        ListItem() { ControlledSelectRow({ title: '上传限速', options: UPLOAD_LABELS,
          selectedIndex: Math.max(0, UPLOAD_LIMITS.indexOf(this.uploadLimit)),
          onSelect: (index: number): void => this.onPatch({ btUploadLimitKbps: UPLOAD_LIMITS[index] }) }) }
        ListItem() { ControlledSelectRow({ title: '下载限速', options: DOWNLOAD_LABELS,
          selectedIndex: Math.max(0, DOWNLOAD_LIMITS.indexOf(this.downloadLimit)),
          onSelect: (index: number): void => this.onPatch({ btDownloadLimitKbps: DOWNLOAD_LIMITS[index] }) }) }
        ListItem() { SwitchRow({ title: '允许 BT 传输使用系统代理',
          detail: '资源站始终跟随系统代理。关闭后 BT 直连，节点可见真实出口 IP，可能消耗移动流量。切换时会重连节点。',
          on: this.useSystemProxy,
          onToggle: (value: boolean): void => this.onPatch({ btUseSystemProxy: value }) }) }
        ListItem() { SwitchRow({ title: '启用 DHT 网络', on: this.enableDht,
          onToggle: (value: boolean): void => this.onPatch({ btEnableDht: value }) }) }
        ListItem() { SwitchRow({ title: '启用局域网发现 LSD', on: this.enableLsd,
          onToggle: (value: boolean): void => this.onPatch({ btEnableLsd: value }) }) }
      }.divider({ strokeWidth: 1, color: Tokens.separator, startMargin: 16, endMargin: 16 })
        .borderRadius(Tokens.radiusL).backgroundColor(Tokens.card).clip(true)
      settingsGroupHeader('在线播放与缓存')
      ListItemGroup() {
        ListItem() { ControlledSelectRow({ title: '开播预缓冲大小', options: PREBUFFER_LABELS,
          selectedIndex: Math.max(0, PREBUFFER_MB.indexOf(this.prebufferMb)),
          onSelect: (index: number): void => this.onPatch({ btPrebufferMb: PREBUFFER_MB[index] }) }) }
        ListItem() { ControlledSelectRow({ title: '在线缓冲上限', options: LIMIT_LABELS,
          selectedIndex: Math.max(0, LIMITS_MB.indexOf(this.cacheLimitMb)),
          onSelect: (index: number): void => {
            const limit: number = LIMITS_MB[index];
            this.onPatch({ btStreamCacheLimitMb: limit });
            void this.clear(limit * 1024 * 1024);
          } }) }
        ListItem() { ListRow({ title: '清除在线缓冲', trailing: this.cacheText, action: true,
          onTap: (): void => this.confirmClear() }) }
      }.divider({ strokeWidth: 1, color: Tokens.separator, startMargin: 16, endMargin: 16 })
        .borderRadius(Tokens.radiusL).backgroundColor(Tokens.card).clip(true)
    }.width('100%').height('100%').padding({ left: 16, right: 16 }).contentStartOffset(this.topClearance).contentEndOffset(this.bottomClearance).scrollBar(BarState.Off).fadingEdge(true, { fadingEdgeLength: LengthMetrics.vp(24) })
  }
}
