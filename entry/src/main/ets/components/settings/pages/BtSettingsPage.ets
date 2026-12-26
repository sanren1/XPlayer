import { LengthMetrics } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { TouchFeedback } from '../../TouchFeedback';
import type { MaterialLevelOption } from '../../../data/PreferencesModel';
import {
  BT_CACHE_LIMIT_OPTIONS as LIMITS_MB,
  BT_CONCURRENCY_OPTIONS as CONCURRENCY,
  BT_DOWNLOAD_LIMIT_OPTIONS as DOWNLOAD_LIMITS,
  BT_PREBUFFER_OPTIONS as PREBUFFER_MB,
  BT_UPLOAD_LIMIT_OPTIONS as UPLOAD_LIMITS,
  PreferencesPatch
} from '../../../data/PreferencesModel';
import { displayNameFromUri, LocalFolderRepository } from '../../../media/LocalFolderRepository';
import { trimBtStreamCache } from '../../../media/BtStreamSession';
import {
  BT_SOURCE_CATEGORIES, BtSourceCategory, BtSourceRule, BtSubscriptionRecord,
  DEFAULT_XPLAYER_SUBSCRIPTION_URL, effectiveBtSourceCategories
} from '../../../media/BtSubscriptionModel';
import { BtSubscriptionService } from '../../../media/BtSubscriptionService';
import { TrackerListService, TrackerRefreshResult } from '../../../media/TrackerListService';
import { FALLBACK_TRACKERS, TrackerListSource } from '../../../media/TrackerListModel';
import { Tokens } from '../../../theme/Tokens';
import { immersiveMenuMaterial } from '../../GlassSurface';
import { SheetDialog } from '../../SheetDialog';
import { BtCustomSiteDialog } from '../BtCustomSiteDialog';
import { BtSubscriptionDialog } from '../BtSubscriptionDialog';
import { BtTrackerDialog } from '../BtTrackerDialog';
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

@Component
struct TrackerSourceRow {
  @Prop name: string = '';
  @Prop url: string = '';
  @Prop on: boolean = true;
  @Prop isEnabled: boolean = true;
  onTap: () => void = () => {};
  onToggle: (value: boolean) => void = () => {};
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

  build() {
    Row({ space: 8 }) {
      Button({ type: ButtonType.Normal, stateEffect: false }) {
        Column({ space: 3 }) {
          Text(this.name)
            .fontSize(Tokens.fontBody)
            .fontColor(Tokens.text)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.url)
            .fontSize(Tokens.fontCaption)
            .fontColor(Tokens.textSecondary)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .padding({ top: 8, bottom: 8 })
      }
      .attributeModifier(this.ensureTouchFeedback())
      .layoutWeight(1)
      .height('auto')
      .padding(0)
      .backgroundColor(Color.Transparent)
      .accessibilityText(this.name + ' ' + this.url)
      .enabled(this.isEnabled)
      .onClick((): void => this.onTap())
      Toggle({ type: ToggleType.Switch, isOn: this.on })
        .selectedColor(Tokens.accentFill)
        .accessibilityText(this.name)
        .enabled(this.isEnabled)
        .onChange((value: boolean): void => {
          if (value !== this.on) this.onToggle(value);
        })
    }
    .width('100%')
    .constraintSize({ minHeight: 56 })
    .padding({ left: 16, right: 16 })
    .opacity(this.isEnabled ? 1 : 0.45)
  }
}

const LIMIT_LABELS: Array<string> = ['512 MB', '1 GB', '2 GB', '4 GB'];
const CONCURRENCY_LABELS: Array<string> = ['1', '2', '3'];
const UPLOAD_LABELS: Array<string> = ['不限速', '512 KB/s', '1 MB/s', '2 MB/s'];
const DOWNLOAD_LABELS: Array<string> = ['不限速', '5 MB/s', '10 MB/s', '20 MB/s'];
const PREBUFFER_LABELS: Array<string> = ['1 MB', '2 MB', '4 MB'];
const SOURCE_CATEGORY_FILTERS: Array<string> = ['all', 'anime', 'tv', 'movie', 'other'];

function sourceCategoryLabel(category: string): string {
  if (category === 'anime') return '动漫';
  if (category === 'tv') return '剧集';
  if (category === 'movie') return '电影';
  if (category === 'other') return '其他';
  return '全部';
}

@CustomDialog
struct BtRuleCategoryDialog {
  controller: CustomDialogController = new CustomDialogController({ builder: undefined });
  title: string = '';
  initial: Array<BtSourceCategory> = ['other'];
  onSave: (categories: Array<BtSourceCategory>) => void = () => {};
  @State private selected: Array<BtSourceCategory> = ['other'];

  aboutToAppear(): void {
    this.selected = this.initial.length > 0 ? this.initial.slice() : ['other'];
  }

  private toggle(category: BtSourceCategory): void {
    if (this.selected.includes(category)) {
      if (this.selected.length <= 1) return;
      this.selected = this.selected.filter((item: BtSourceCategory): boolean => item !== category);
    } else {
      this.selected = this.selected.concat([category]);
    }
  }

  build() {
    SheetDialog({
      title: this.title,
      panelMotion: true,
      primaryLabel: '保存',
      onClose: (): void => this.controller.close(),
      onPrimary: (): void => {
        const result: Array<BtSourceCategory> = this.selected.length > 0 ? this.selected.slice() : ['other'];
        this.controller.close();
        this.onSave(result);
      }
    }) {
      Column({ space: Tokens.space2 }) {
        ForEach(Array.from(BT_SOURCE_CATEGORIES), (category: BtSourceCategory) => {
          Button({ type: ButtonType.Normal, stateEffect: false }) {
            Row({ space: 12 }) {
              Text(sourceCategoryLabel(category))
                .fontSize(Tokens.fontBody)
                .fontColor(Tokens.text)
                .layoutWeight(1)
              if (this.selected.includes(category)) {
                SymbolGlyph($r('sys.symbol.checkmark_circle_fill'))
                  .fontSize(20)
                  .fontColor([Tokens.accent])
              }
            }
            .width('100%')
            .height(Tokens.touchMin)
            .padding({ left: 16, right: 16 })
          }
          .attributeModifier(new TouchFeedback(this.getUIContext()))
          .width('100%')
          .padding(0)
          .borderRadius(Tokens.radiusM)
          .backgroundColor(this.selected.includes(category) ? Tokens.accentSoft : Tokens.card)
          .onClick((): void => this.toggle(category))
        }, (category: BtSourceCategory): string => category + ':' + (this.selected.includes(category) ? '1' : '0'))
      }
      .width('100%')
    }
  }
}

@Component
struct BtSourceRuleRow {
  @Prop name: string = '';
  @Prop detail: string = '';
  @Prop factoryId: string = 'rss';
  @Prop categories: Array<BtSourceCategory> = ['other'];
  @Prop on: boolean = true;
  @Prop isEnabled: boolean = true;
  @Prop canEditCategory: boolean = true;
  onEditCategories: () => void = () => {};
  onToggle: (value: boolean) => void = () => {};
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

  build() {
    Row({ space: 8 }) {
      Column({ space: 4 }) {
        Row({ space: 6 }) {
          Text(this.name)
            .fontSize(Tokens.fontBody)
            .fontColor(Tokens.text)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .constraintSize({ maxWidth: '68%' })
          if (this.factoryId === 'stremio') {
            Text('Stremio')
              .fontSize(10)
              .fontColor(Tokens.accent)
              .padding({ left: 6, right: 6, top: 2, bottom: 2 })
              .borderRadius(6)
              .backgroundColor(Tokens.accentSoft)
          } else if (this.factoryId === 'json') {
            Text('JSON')
              .fontSize(10)
              .fontColor(Tokens.accent)
              .padding({ left: 6, right: 6, top: 2, bottom: 2 })
              .borderRadius(6)
              .backgroundColor(Tokens.accentSoft)
          }
        }
        .alignItems(VerticalAlign.Center)
        Row({ space: 4 }) {
          ForEach(this.categories, (category: BtSourceCategory) => {
            Text(sourceCategoryLabel(category))
              .fontSize(10)
              .fontColor(Tokens.textSecondary)
              .padding({ left: 6, right: 6, top: 1, bottom: 1 })
              .borderRadius(6)
              .backgroundColor(Tokens.surface)
          }, (category: BtSourceCategory): string => category)
        }
        if (this.detail.length > 0) {
          Text(this.detail)
            .fontSize(Tokens.fontCaption)
            .fontColor(Tokens.textSecondary)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      .padding({ top: 10, bottom: 10 })

      Button('分类', { type: ButtonType.Capsule, stateEffect: false })
        .attributeModifier(this.ensureTouchFeedback())
        .height(30)
        .padding({ left: 10, right: 10 })
        .fontSize(Tokens.fontCaption)
        .fontColor(Tokens.accent)
        .backgroundColor(Tokens.accentSoft)
        .enabled(this.canEditCategory)
        .onClick((): void => this.onEditCategories())

      Toggle({ type: ToggleType.Switch, isOn: this.on })
        .selectedColor(Tokens.accentFill)
        .accessibilityText(this.name)
        .enabled(this.isEnabled)
        .onChange((value: boolean): void => {
          if (value !== this.on) this.onToggle(value);
        })
    }
    .width('100%')
    .constraintSize({ minHeight: 60 })
    .padding({ left: 16, right: 16 })
    .opacity(this.isEnabled ? 1 : 0.65)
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
    SheetDialog({
      title: this.title,
      panelMotion: true,
      primaryLabel: this.primaryLabel,
      primaryTone: 'danger',
      onClose: (): void => this.controller.close(),
      onPrimary: (): void => {
        this.controller.close();
        this.onConfirm();
      }
    }) {
      Text(this.message).fontSize(Tokens.fontBody).fontColor(Tokens.textSecondary).padding(Tokens.space2)
    }
  }
}

@Component
export struct BtSettingsPage {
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
  @Prop subsection: string = '';
  @Prop topClearance: number = 72;
  @Prop bottomClearance: number = 20;
  onPatch: (patch: PreferencesPatch) => void = () => {};
  onChoice: (choice: SettingsChoice) => void = () => {};
  onSection: (section: string) => void = () => {};
  @State private trackerCount: number = 0;
  @State private refreshing: boolean = false;
  @State private subscriptions: Array<BtSubscriptionRecord> = [];
  @State private customSites: Array<BtSourceRule> = [];
  @State private rules: Array<BtSourceRule> = [];
  @State private selectedCategory: string = 'all';
  @State private webSourceCount: number = 0;
  @State private trackerSources: Array<TrackerListSource> = [];
  @State private updatingSources: boolean = false;
  @State private updatingTrackers: boolean = false;
  @State private pickingDefaultDir: boolean = false;
  private readonly localFolders: LocalFolderRepository = new LocalFolderRepository();
  private alive: boolean = false;
  private confirmationDialog: CustomDialogController | undefined;
  private subscriptionDialog: CustomDialogController | undefined;
  private customSiteDialog: CustomDialogController | undefined;
  private categoryDialog: CustomDialogController | undefined;
  private trackerDialog: CustomDialogController | undefined;

  aboutToAppear(): void {
    this.alive = true;
    void this.readTrackers();
    void this.readSources();
  }

  aboutToDisappear(): void {
    this.alive = false;
    this.confirmationDialog?.close();
    this.subscriptionDialog?.close();
    this.customSiteDialog?.close();
    this.categoryDialog?.close();
    this.trackerDialog?.close();
  }

  private cacheDir(): string {
    return (this.getUIContext().getHostContext() as common.UIAbilityContext).cacheDir;
  }

  private sourceService(): BtSubscriptionService {
    return BtSubscriptionService.forCache(this.cacheDir());
  }

  private trackerService(): TrackerListService {
    return TrackerListService.forCache(this.cacheDir());
  }

  private enabledRssCount(): number {
    return this.rules.filter((rule: BtSourceRule): boolean => rule.supported && rule.enabled).length;
  }

  private hasDefaultSubscription(): boolean {
    return this.subscriptions.some((record: BtSubscriptionRecord): boolean =>
      record.url === DEFAULT_XPLAYER_SUBSCRIPTION_URL);
  }

  private async readSources(): Promise<void> {
    try {
      const subscriptions: Array<BtSubscriptionRecord> = await this.sourceService().listSubscriptions();
      const customSites: Array<BtSourceRule> = await this.sourceService().listCustomSites();
      const rules: Array<BtSourceRule> = await this.sourceService().listRules();
      if (!this.alive) return;
      this.subscriptions = subscriptions;
      this.customSites = customSites;
      this.rules = rules.filter((rule: BtSourceRule): boolean =>
        rule.factoryId === 'rss' || rule.factoryId === 'json' || rule.factoryId === 'stremio');
      this.webSourceCount = rules.filter((rule: BtSourceRule): boolean => rule.factoryId === 'web-selector').length;
    } catch (_) {
      if (this.alive) this.getUIContext().getPromptAction().showToast({ message: '无法读取数据源设置' });
    }
  }

  private async readTrackers(): Promise<void> {
    try {
      const service: TrackerListService = this.trackerService();
      const sources: Array<TrackerListSource> = await service.listSources(this.tracker);
      const count: number = await service.cachedCount();
      if (!this.alive) return;
      this.trackerSources = sources;
      if (count > 0) {
        this.trackerCount = count;
      } else {
        this.trackerCount = FALLBACK_TRACKERS.length;
        void this.refreshTrackers(true);
      }
    } catch (_) {
      if (this.alive) this.getUIContext().getPromptAction().showToast({ message: '无法读取 Tracker 列表' });
    }
  }

  private async refreshTrackers(silent: boolean = false): Promise<void> {
    if (this.refreshing) return;
    this.refreshing = true;
    try {
      const res: TrackerRefreshResult = await this.trackerService().refreshAllTrackers(this.tracker);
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

  private async updateSources(action: () => Promise<void>, successToast?: string, errorToast?: string): Promise<void> {
    if (this.updatingSources) return;
    this.updatingSources = true;
    try {
      await action();
      if (this.alive && successToast !== undefined) {
        this.getUIContext().getPromptAction().showToast({ message: successToast });
      }
    } catch (_) {
      if (this.alive) {
        this.getUIContext().getPromptAction().showToast({ message: errorToast ?? '无法更新数据源，请重试' });
      }
    } finally {
      if (this.alive) {
        await this.readSources();
        this.updatingSources = false;
      }
    }
  }

  private async updateTrackers(action: () => Promise<void>): Promise<void> {
    if (this.updatingTrackers) return;
    this.updatingTrackers = true;
    try {
      await action();
      const sources: Array<TrackerListSource> = await this.trackerService().listSources(this.tracker);
      if (!this.alive) return;
      this.trackerSources = sources;
    } catch (_) {
      if (this.alive) this.getUIContext().getPromptAction().showToast({ message: '无法更新 Tracker 列表，请重试' });
    } finally {
      if (this.alive) {
        this.updatingTrackers = false;
        void this.refreshTrackers(true);
      }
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

  private async trimCache(limit: number): Promise<void> {
    try {
      await trimBtStreamCache(this.cacheDir(), limit);
    } catch (_) {
      // Ignore cache trim errors when updating limit.
    }
  }

  private addSubscription(): void {
    this.subscriptionDialog = new CustomDialogController({
      builder: BtSubscriptionDialog({
        cacheDir: this.cacheDir(),
        onAdded: (): void => { void this.readSources(); }
      }),
      customStyle: true,
      alignment: this.narrow ? DialogAlignment.Bottom : DialogAlignment.Center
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
      customStyle: true,
      alignment: this.narrow ? DialogAlignment.Bottom : DialogAlignment.Center
    });
    this.subscriptionDialog.open();
  }

  private restoreDefaultSubscription(): void {
    void this.updateSources(
      (): Promise<void> => this.sourceService().restoreDefaultSubscription(),
      '已恢复 XPlayer 官方订阅源',
      '无法恢复官方订阅源，请检查网络'
    );
  }

  private filteredRules(): Array<BtSourceRule> {
    if (this.selectedCategory === 'all') return this.rules;
    const cat: BtSourceCategory = this.selectedCategory as BtSourceCategory;
    return this.rules.filter((rule: BtSourceRule): boolean =>
      effectiveBtSourceCategories(rule).includes(cat));
  }

  private editRuleCategories(rule: BtSourceRule): void {
    this.categoryDialog = new CustomDialogController({
      builder: BtRuleCategoryDialog({
        title: rule.name,
        initial: effectiveBtSourceCategories(rule),
        onSave: (categories: Array<BtSourceCategory>): void => {
          void this.updateSources((): Promise<void> => this.sourceService().setRuleCategories(rule.id, categories));
        }
      }),
      customStyle: true,
      alignment: this.narrow ? DialogAlignment.Bottom : DialogAlignment.Center
    });
    this.categoryDialog.open();
  }

  private addCustomSite(): void {
    this.customSiteDialog = new CustomDialogController({
      builder: BtCustomSiteDialog({
        cacheDir: this.cacheDir(),
        onSaved: (): void => { void this.readSources(); }
      }),
      customStyle: true,
      alignment: this.narrow ? DialogAlignment.Bottom : DialogAlignment.Center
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
      customStyle: true,
      alignment: this.narrow ? DialogAlignment.Bottom : DialogAlignment.Center
    });
    this.customSiteDialog.open();
  }

  private addTrackerSource(): void {
    this.trackerDialog = new CustomDialogController({
      builder: BtTrackerDialog({
        cacheDir: this.cacheDir(),
        onSaved: (): void => {
          void this.readTrackers();
          void this.refreshTrackers(true);
        }
      }),
      customStyle: true,
      alignment: this.narrow ? DialogAlignment.Bottom : DialogAlignment.Center
    });
    this.trackerDialog.open();
  }

  private manageTrackerSource(source: TrackerListSource): void {
    this.trackerDialog = new CustomDialogController({
      builder: BtTrackerDialog({
        cacheDir: this.cacheDir(),
        editing: source,
        onSaved: (): void => {
          void this.readTrackers();
          void this.refreshTrackers(true);
        },
        onDelete: (): void => this.confirmRemoveTrackerSource(source)
      }),
      customStyle: true,
      alignment: this.narrow ? DialogAlignment.Bottom : DialogAlignment.Center
    });
    this.trackerDialog.open();
  }

  private confirmRemoveCustomSite(site: BtSourceRule): void {
    this.openConfirmation('删除自定义数据源？', site.name, '删除', (): void => {
      void this.updateSources((): Promise<void> => this.sourceService().removeCustomSite(site.id));
    });
  }

  private confirmRemoveSubscription(subscription: BtSubscriptionRecord): void {
    this.openConfirmation('删除订阅源？', subscription.name, '删除', (): void => {
      void this.updateSources((): Promise<void> => this.sourceService().removeSubscription(subscription.id));
    });
  }

  private confirmRemoveTrackerSource(source: TrackerListSource): void {
    this.openConfirmation('删除 Tracker 列表？', source.name, '删除', (): void => {
      void this.updateTrackers((): Promise<void> => this.trackerService().removeSource(source.id));
    });
  }

  private openConfirmation(title: string, message: string, primaryLabel: string, onConfirm: () => void): void {
    this.confirmationDialog = new CustomDialogController({
      builder: BtConfirmDialog({ title, message, primaryLabel, onConfirm }),
      customStyle: true,
      alignment: this.narrow ? DialogAlignment.Bottom : DialogAlignment.Center
    });
    this.confirmationDialog.open();
  }

  @Builder private footerCaption(text: string) {
    ListItem() {
      Text(text)
        .fontSize(Tokens.fontCaption)
        .fontColor(Tokens.textSecondary)
        .width('100%')
        .padding({ left: 16, right: 16, top: 10, bottom: 4 })
    }
  }

  @Builder private mainContent() {
    settingsGroupHeader('资源与 Tracker')
    ListItemGroup() {
      ListItem() {
        ListRow({
          title: '订阅源管理',
          trailing: `${this.subscriptions.length} 个订阅`,
          chevron: true,
          onTap: (): void => this.onSection('bt-subscriptions')
        })
      }
      ListItem() {
        ListRow({
          title: '数据源管理',
          trailing: `已启用 ${this.enabledRssCount()}/${this.rules.length}`,
          chevron: true,
          onTap: (): void => this.onSection('bt-rules')
        })
      }
      ListItem() {
        ListRow({
          title: 'Tracker 列表',
          trailing: `已加载 ${this.trackerCount} 条`,
          chevron: true,
          onTap: (): void => this.onSection('bt-trackers')
        })
      }
    }
    .divider({ strokeWidth: 1, color: Tokens.separator, startMargin: 16, endMargin: 16 })
    .borderRadius(Tokens.radiusL).backgroundColor(Tokens.card).clip(true)

    settingsGroupHeader('下载与网络')
    ListItemGroup() {
      ListItem() {
        ListRow({
          title: '默认下载目录',
          detail: this.defaultDownloadDirUri === '' ? '每次询问' : displayNameFromUri(this.defaultDownloadDirUri),
          chevron: true,
          isEnabled: !this.pickingDefaultDir,
          onTap: (): void => { void this.pickDefaultDownloadDir(); }
        })
      }
      ListItem() {
        ControlledSelectRow({
          title: '最大同时下载数',
          options: CONCURRENCY_LABELS,
          selectedIndex: Math.max(0, CONCURRENCY.indexOf(this.maxConcurrent)),
          onSelect: (index: number): void => this.onPatch({ btMaxConcurrentDownloads: CONCURRENCY[index] })
        })
      }
      ListItem() {
        ControlledSelectRow({
          title: '上传限速',
          options: UPLOAD_LABELS,
          selectedIndex: Math.max(0, UPLOAD_LIMITS.indexOf(this.uploadLimit)),
          onSelect: (index: number): void => this.onPatch({ btUploadLimitKbps: UPLOAD_LIMITS[index] })
        })
      }
      ListItem() {
        ControlledSelectRow({
          title: '下载限速',
          options: DOWNLOAD_LABELS,
          selectedIndex: Math.max(0, DOWNLOAD_LIMITS.indexOf(this.downloadLimit)),
          onSelect: (index: number): void => this.onPatch({ btDownloadLimitKbps: DOWNLOAD_LIMITS[index] })
        })
      }
      ListItem() {
        SwitchRow({
          title: '允许 BT 传输使用系统代理',
          detail: '资源站始终跟随系统代理。关闭后 BT 直连，节点可见真实出口 IP，可能消耗移动流量。切换时会重连节点。',
          on: this.useSystemProxy,
          onToggle: (value: boolean): void => this.onPatch({ btUseSystemProxy: value })
        })
      }
      ListItem() {
        SwitchRow({
          title: '启用 DHT 网络',
          on: this.enableDht,
          onToggle: (value: boolean): void => this.onPatch({ btEnableDht: value })
        })
      }
      ListItem() {
        SwitchRow({
          title: '启用局域网发现 LSD',
          on: this.enableLsd,
          onToggle: (value: boolean): void => this.onPatch({ btEnableLsd: value })
        })
      }
    }
    .divider({ strokeWidth: 1, color: Tokens.separator, startMargin: 16, endMargin: 16 })
    .borderRadius(Tokens.radiusL).backgroundColor(Tokens.card).clip(true)

    settingsGroupHeader('在线播放缓冲')
    ListItemGroup() {
      ListItem() {
        ControlledSelectRow({
          title: '开播预缓冲大小',
          options: PREBUFFER_LABELS,
          selectedIndex: Math.max(0, PREBUFFER_MB.indexOf(this.prebufferMb)),
          onSelect: (index: number): void => this.onPatch({ btPrebufferMb: PREBUFFER_MB[index] })
        })
      }
      ListItem() {
        ControlledSelectRow({
          title: '在线缓冲上限',
          options: LIMIT_LABELS,
          selectedIndex: Math.max(0, LIMITS_MB.indexOf(this.cacheLimitMb)),
          onSelect: (index: number): void => {
            const limit: number = LIMITS_MB[index];
            this.onPatch({ btStreamCacheLimitMb: limit });
            void this.trimCache(limit * 1024 * 1024);
          }
        })
      }
    }
    .divider({ strokeWidth: 1, color: Tokens.separator, startMargin: 16, endMargin: 16 })
    .borderRadius(Tokens.radiusL).backgroundColor(Tokens.card).clip(true)
    this.footerCaption('如需清理在线缓冲，请前往「存储与数据」。')
  }

  @Builder private subscriptionsContent() {
    settingsGroupHeader('订阅源')
    ListItemGroup() {
      ListItem() {
        ListRow({
          title: '添加订阅源',
          chevron: true,
          isEnabled: !this.updatingSources,
          onTap: (): void => this.addSubscription()
        })
      }
      ForEach(this.subscriptions, (subscription: BtSubscriptionRecord) => {
        ListItem() {
          ListRow({
            title: subscription.name,
            detail: subscription.rssCount + ' 个可用 RSS 源',
            chevron: true,
            isEnabled: !this.updatingSources,
            onTap: (): void => this.manageSubscription(subscription)
          })
        }
      }, (subscription: BtSubscriptionRecord): string => subscription.id + ':' + subscription.updatedMs)
      if (!this.hasDefaultSubscription()) {
        ListItem() {
          ListRow({
            title: '恢复 XPlayer 官方订阅源',
            action: true,
            isEnabled: !this.updatingSources,
            onTap: (): void => this.restoreDefaultSubscription()
          })
        }
      }
    }
    .divider({ strokeWidth: 1, color: Tokens.separator, startMargin: 16, endMargin: 16 })
    .borderRadius(Tokens.radiusL).backgroundColor(Tokens.card).clip(true)
    this.footerCaption('支持 XPlayer Sources v1 规范 JSON 及兼容的 Animeko RSS 订阅链接。官方规范与默认订阅源托管于 https://github.com/sanren1/XPlayer-Sources，可按需移除或恢复。')
  }

  @Builder private rulesContent() {
    ListItem() {
      Scroll() {
        Row({ space: Tokens.space2 }) {
          ForEach(SOURCE_CATEGORY_FILTERS, (cat: string) => {
            Button(sourceCategoryLabel(cat), { type: ButtonType.Capsule, stateEffect: false })
              .attributeModifier(new TouchFeedback(this.getUIContext()))
              .height(34)
              .padding({ left: 14, right: 14 })
              .fontSize(Tokens.fontCaption)
              .fontWeight(this.selectedCategory === cat ? FontWeight.Medium : FontWeight.Normal)
              .fontColor(this.selectedCategory === cat ? Color.White : Tokens.textSecondary)
              .backgroundColor(this.selectedCategory === cat ? Tokens.accentFill : Tokens.card)
              .onClick((): void => { this.selectedCategory = cat; })
          }, (cat: string): string => cat + ':' + (this.selectedCategory === cat ? '1' : '0'))
        }
        .padding({ top: 4, bottom: 4 })
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .width('100%')
    }

    settingsGroupHeader('自定义数据源')
    ListItemGroup() {
      ListItem() {
        ListRow({
          title: '手动添加数据源',
          chevron: true,
          isEnabled: !this.updatingSources,
          onTap: (): void => this.addCustomSite()
        })
      }
      ForEach(this.customSites, (site: BtSourceRule) => {
        ListItem() {
          ListRow({
            title: site.name,
            detail: site.searchUrl,
            chevron: true,
            isEnabled: !this.updatingSources,
            onTap: (): void => this.editCustomSite(site)
          })
        }
      }, (site: BtSourceRule): string =>
        site.id + ':' + site.name + ':' + site.searchUrl + ':' + site.factoryId + ':' + (site.categories ?? []).join(','))
    }
    .divider({ strokeWidth: 1, color: Tokens.separator, startMargin: 16, endMargin: 16 })
    .borderRadius(Tokens.radiusL).backgroundColor(Tokens.card).clip(true)

    settingsGroupHeader('全部数据源')
    ListItemGroup() {
      if (this.rules.length === 0) {
        ListItem() {
          Text('暂无可用数据源，请返回「订阅源管理」添加规范订阅源，或在上方手动添加数据源。')
            .fontSize(Tokens.fontCaption)
            .fontColor(Tokens.textSecondary)
            .width('100%')
            .padding({ left: 16, right: 16, top: 14, bottom: 14 })
        }
      } else if (this.filteredRules().length === 0) {
        ListItem() {
          Text('当前分类下暂无数据源')
            .fontSize(Tokens.fontCaption)
            .fontColor(Tokens.textSecondary)
            .width('100%')
            .padding({ left: 16, right: 16, top: 14, bottom: 14 })
        }
      } else {
        ForEach(this.filteredRules(), (rule: BtSourceRule) => {
          ListItem() {
            BtSourceRuleRow({
              name: rule.name,
              factoryId: rule.factoryId,
              categories: effectiveBtSourceCategories(rule),
              on: rule.enabled,
              isEnabled: rule.supported && !this.updatingSources,
              canEditCategory: !this.updatingSources,
              detail: !rule.supported
                ? (rule.factoryId === 'stremio'
                  ? '需要合法 HTTPS 插件地址'
                  : rule.factoryId === 'json' ? '需要合法 HTTPS 地址与适配器' : '需要 HTTPS RSS 地址')
                : rule.nsfw ? '成人内容' : rule.description,
              onEditCategories: (): void => this.editRuleCategories(rule),
              onToggle: (enabled: boolean): void => {
                void this.updateSources((): Promise<void> => this.sourceService().setRuleEnabled(rule.id, enabled));
              }
            })
          }
        }, (rule: BtSourceRule): string =>
          rule.id + ':' + rule.enabled + ':' + effectiveBtSourceCategories(rule).join(','))
      }
      if (this.webSourceCount > 0) {
        ListItem() {
          ListRow({ title: '网页直链源暂未启用', trailing: this.webSourceCount + ' 个', interactive: false })
        }
      }
    }
    .divider({ strokeWidth: 1, color: Tokens.separator, startMargin: 16, endMargin: 16 })
    .borderRadius(Tokens.radiusL).backgroundColor(Tokens.card).clip(true)
  }

  @Builder private trackersContent() {
    settingsGroupHeader('Tracker 列表源')
    ListItemGroup() {
      ListItem() {
        ListRow({
          title: '添加 Tracker 列表',
          chevron: true,
          isEnabled: !this.updatingTrackers,
          onTap: (): void => this.addTrackerSource()
        })
      }
      ListItem() {
        ListRow({
          title: '立即刷新',
          trailing: this.refreshing ? '刷新中' : '已加载 ' + this.trackerCount + ' 条',
          action: true,
          isEnabled: !this.refreshing && !this.updatingTrackers,
          onTap: (): void => { void this.refreshTrackers(false); }
        })
      }
    }
    .divider({ strokeWidth: 1, color: Tokens.separator, startMargin: 16, endMargin: 16 })
    .borderRadius(Tokens.radiusL).backgroundColor(Tokens.card).clip(true)

    settingsGroupHeader('已配置列表')
    ListItemGroup() {
      ForEach(this.trackerSources, (source: TrackerListSource) => {
        ListItem() {
          TrackerSourceRow({
            name: source.name,
            url: source.url,
            on: source.enabled,
            isEnabled: !this.updatingTrackers,
            onTap: (): void => this.manageTrackerSource(source),
            onToggle: (enabled: boolean): void => {
              void this.updateTrackers((): Promise<void> => this.trackerService().setSourceEnabled(source.id, enabled));
            }
          })
        }
      }, (source: TrackerListSource): string => source.id + ':' + source.name + ':' + source.url + ':' + (source.enabled ? '1' : '0'))
    }
    .divider({ strokeWidth: 1, color: Tokens.separator, startMargin: 16, endMargin: 16 })
    .borderRadius(Tokens.radiusL).backgroundColor(Tokens.card).clip(true)
    this.footerCaption('默认 Tracker 列表来源于 XIU2/TrackersListCollection（github.com/XIU2/TrackersListCollection），多个已启用列表将在刷新时自动合并去重。')
  }

  build() {
    List() {
      if (this.subsection === 'bt-subscriptions') {
        this.subscriptionsContent()
      } else if (this.subsection === 'bt-rules') {
        this.rulesContent()
      } else if (this.subsection === 'bt-trackers') {
        this.trackersContent()
      } else {
        this.mainContent()
      }
    }
    .width('100%')
    .height('100%')
    .padding({ left: 16, right: 16 })
    .contentStartOffset(this.topClearance)
    .contentEndOffset(this.bottomClearance)
    .scrollBar(BarState.Off)
    .fadingEdge(true, { fadingEdgeLength: LengthMetrics.vp(24) })
  }
}
