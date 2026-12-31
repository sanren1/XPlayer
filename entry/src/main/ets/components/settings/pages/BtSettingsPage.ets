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
  DEFAULT_BT_LISTEN_PORT,
  PreferencesPatch
} from '../../../data/PreferencesModel';
import { displayNameFromUri, LocalFolderRepository } from '../../../media/LocalFolderRepository';
import { trimBtStreamCache } from '../../../media/BtStreamSession';
import {
  BT_SOURCE_CATEGORIES, BtSourceCategory, BtSourceRule, BtSubscriptionRecord,
  CUSTOM_SITE_SUBSCRIPTION_ID, DEFAULT_XPLAYER_SUBSCRIPTION_URL, effectiveBtSourceCategories,
  isLocalSubscriptionUrl, isStremioHttpCapableRule, isSubscriptionEnabled
} from '../../../media/BtSubscriptionModel';
import { BtSubscriptionService, SubscriptionRefreshAllResult } from '../../../media/BtSubscriptionService';
import { SourceProbeResult, SourceProbeService } from '../../../media/SourceProbeService';
import { TrackerListService, TrackerRefreshResult } from '../../../media/TrackerListService';
import { FALLBACK_TRACKERS, TrackerListSource } from '../../../media/TrackerListModel';
import { Tokens } from '../../../theme/Tokens';
import { immersiveMenuMaterial } from '../../GlassSurface';
import { GroupCard } from '../../GroupCard';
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
const CONCURRENCY_LABELS: Array<string> = ['1', '2', '3', '4', '5'];
const UPLOAD_LABELS: Array<string> = ['不限速', '512 KB/s', '1 MB/s', '2 MB/s'];
const DOWNLOAD_LABELS: Array<string> = ['不限速', '5 MB/s', '10 MB/s', '20 MB/s'];
const PREBUFFER_LABELS: Array<string> = ['1 MB', '2 MB', '4 MB'];
const SOURCE_CATEGORY_FILTERS: Array<string> = ['all', 'anime', 'tv', 'movie', 'other'];
const GENERIC_RULE_DESCRIPTIONS: ReadonlyArray<string> = [
  '苹果CMS 在线源',
  '自定义苹果CMS 在线源',
  'Kazumi 兼容网页规则',
  '自定义网页规则源',
  '自定义 RSS 站点',
  '自定义 Stremio 插件源',
  '自定义 JSON 站点'
];

interface SourceRuleGroup {
  readonly id: string;
  readonly title: string;
  readonly isCustom: boolean;
  readonly subscriptionEnabled: boolean;
  readonly rules: Array<BtSourceRule>;
  readonly enabledCount: number;
  readonly totalCount: number;
  readonly supportedRuleIds: Array<string>;
}

function probeTextColor(detailCode: string): string | Resource {
  if (detailCode === 'ok') return '#2E9B5F';
  if (detailCode === 'empty' || detailCode === 'http-confirm') return '#C97A10';
  return Tokens.danger;
}

function probeBgColor(detailCode: string): string {
  if (detailCode === 'ok') return '#1F2E9B5F';
  if (detailCode === 'empty' || detailCode === 'http-confirm') return '#1FE08A1E';
  return '#1FBE283F';
}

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
  @Prop isCustom: boolean = false;
  @Prop probing: boolean = false;
  @Prop probeLabel: string = '';
  @Prop probeDetailCode: string = '';
  onEdit: () => void = () => {};
  onProbe: () => void = () => {};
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

  @Builder private ruleInfoContent() {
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
        } else if (this.factoryId === 'web-selector') {
          Text('在线')
            .fontSize(10)
            .fontColor(Tokens.accent)
            .padding({ left: 6, right: 6, top: 2, bottom: 2 })
            .borderRadius(6)
            .backgroundColor(Tokens.accentSoft)
        } else if (this.factoryId === 'maccms') {
          Text('苹果CMS')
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
        if (this.isCustom) {
          SymbolGlyph($r('sys.symbol.chevron_right'))
            .fontSize(12)
            .fontColor([Tokens.textSecondary])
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
        if (this.probeLabel.length > 0) {
          Text(this.probeLabel)
            .fontSize(10)
            .fontColor(probeTextColor(this.probeDetailCode))
            .padding({ left: 6, right: 6, top: 1, bottom: 1 })
            .borderRadius(6)
            .backgroundColor(probeBgColor(this.probeDetailCode))
            .maxLines(1)
        }
      }
      if (this.detail.length > 0) {
        Text(this.detail)
          .fontSize(Tokens.fontCaption)
          .fontColor(Tokens.textSecondary)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding({ top: 10, bottom: 10 })
  }

  build() {
    Row({ space: 8 }) {
      if (this.isCustom) {
        Button({ type: ButtonType.Normal, stateEffect: false }) {
          this.ruleInfoContent()
        }
        .attributeModifier(this.ensureTouchFeedback())
        .layoutWeight(1)
        .height('auto')
        .padding(0)
        .backgroundColor(Color.Transparent)
        .accessibilityText('编辑 ' + this.name)
        .enabled(this.canEditCategory)
        .onClick((): void => this.onEdit())
      } else {
        Column() {
          this.ruleInfoContent()
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
      }

      if (this.probing) {
        Stack() {
          LoadingProgress().width(16).height(16).color(Tokens.accent)
        }.width(46).height(30)
      } else {
        Button('测试', { type: ButtonType.Capsule, stateEffect: false })
          .attributeModifier(this.ensureTouchFeedback())
          .height(30)
          .padding({ left: 10, right: 10 })
          .fontSize(Tokens.fontCaption)
          .fontColor(Tokens.accent)
          .backgroundColor(Tokens.accentSoft)
          .accessibilityText('测试 ' + this.name)
          .enabled(this.isEnabled)
          .onClick((): void => this.onProbe())
      }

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
          if (this.isEnabled && value !== this.on) this.onToggle(value);
        })
    }
    .width('100%')
    .constraintSize({ minHeight: 60 })
    .padding({ left: 16, right: 16 })
    .opacity(this.isEnabled ? 1 : 0.55)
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

@CustomDialog
struct BtListenPortDialog {
  controller: CustomDialogController = new CustomDialogController({ builder: undefined });
  initialPort: number = DEFAULT_BT_LISTEN_PORT;
  onConfirm: (port: number) => void = () => {};
  @State private portInput: string = String(DEFAULT_BT_LISTEN_PORT);

  aboutToAppear(): void {
    this.portInput = String(this.initialPort);
  }

  private parsedPort(): number | undefined {
    const trimmed: string = this.portInput.trim();
    if (!/^\d+$/.test(trimmed)) return undefined;
    const value: number = Number(trimmed);
    if (!Number.isInteger(value)) return undefined;
    return value === 0 || (value >= 1024 && value <= 65535) ? value : undefined;
  }

  build() {
    SheetDialog({
      title: '监听端口',
      panelMotion: true,
      primaryLabel: '保存',
      primaryEnabled: this.parsedPort() !== undefined,
      onClose: (): void => this.controller.close(),
      onPrimary: (): void => {
        const port: number | undefined = this.parsedPort();
        if (port === undefined) return;
        this.controller.close();
        this.onConfirm(port);
      }
    }) {
      Column({ space: Tokens.space3 }) {
        GroupCard() {
          TextInput({ placeholder: '1024–65535，0 为随机', text: this.portInput })
            .type(InputType.Number)
            .maxLength(5)
            .height(Tokens.touchMin)
            .fontColor(Tokens.text)
            .fontSize(Tokens.fontBody)
            .backgroundColor(Color.Transparent)
            .accessibilityText('BT 监听端口')
            .onChange((value: string): void => {
              this.portInput = value;
            })
        }
        Row({ space: Tokens.space2 }) {
          Button('默认 51413', { type: ButtonType.Capsule, stateEffect: false })
            .attributeModifier(new TouchFeedback(this.getUIContext()))
            .height(34)
            .padding({ left: 14, right: 14 })
            .fontSize(Tokens.fontCaption)
            .fontColor(Tokens.accent)
            .backgroundColor(Tokens.accentSoft)
            .onClick((): void => {
              this.portInput = String(DEFAULT_BT_LISTEN_PORT);
            })
          Button('随机端口', { type: ButtonType.Capsule, stateEffect: false })
            .attributeModifier(new TouchFeedback(this.getUIContext()))
            .height(34)
            .padding({ left: 14, right: 14 })
            .fontSize(Tokens.fontCaption)
            .fontColor(Tokens.accent)
            .backgroundColor(Tokens.accentSoft)
            .onClick((): void => {
              this.portInput = '0';
            })
        }
        .width('100%')
        if (this.parsedPort() === undefined) {
          Text('请输入 1024–65535，或填 0 使用随机端口')
            .width('100%')
            .padding({ left: Tokens.space1, right: Tokens.space1 })
            .fontSize(Tokens.fontCaption)
            .fontColor(Tokens.danger)
        }
      }
      .width('100%')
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
  @Prop listenPort: number = DEFAULT_BT_LISTEN_PORT;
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
  @State private rules: Array<BtSourceRule> = [];
  @State private selectedCategory: string = 'all';
  @State private ruleTab: 'online' | 'bt' = 'online';
  @State private ruleSearchQuery: string = '';
  @State private enabledOnlyFilter: boolean = false;
  @State private collapsedGroupIds: Array<string> = [];
  @State private probeResults: Record<string, SourceProbeResult> = {};
  @State private probingIds: Array<string> = [];
  @State private batchProbing: boolean = false;
  @State private probeDone: number = 0;
  @State private probeTotal: number = 0;
  @State private webSourceCount: number = 0;
  @State private trackerSources: Array<TrackerListSource> = [];
  @State private updatingSources: boolean = false;
  @State private refreshingSubId: string = '';
  @State private refreshingAllSubs: boolean = false;
  @State private updatingTrackers: boolean = false;
  @State private pickingDefaultDir: boolean = false;
  private readonly localFolders: LocalFolderRepository = new LocalFolderRepository();
  private readonly initializedDisabledCollapse: Set<string> = new Set<string>();
  private alive: boolean = false;
  private probeRunToken: number = 0;
  private confirmationDialog: CustomDialogController | undefined;
  private subscriptionDialog: CustomDialogController | undefined;
  private customSiteDialog: CustomDialogController | undefined;
  private categoryDialog: CustomDialogController | undefined;
  private trackerDialog: CustomDialogController | undefined;
  private listenPortDialog: CustomDialogController | undefined;

  aboutToAppear(): void {
    this.alive = true;
    void this.readTrackers();
    void this.readSources();
  }

  aboutToDisappear(): void {
    this.alive = false;
    this.stopBatchProbe();
    this.confirmationDialog?.close();
    this.subscriptionDialog?.close();
    this.customSiteDialog?.close();
    this.categoryDialog?.close();
    this.trackerDialog?.close();
    this.listenPortDialog?.close();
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

  private disabledSubIds(): Set<string> {
    const disabled: Set<string> = new Set<string>();
    for (const sub of this.subscriptions) {
      if (!isSubscriptionEnabled(sub)) disabled.add(sub.id);
    }
    return disabled;
  }

  private remoteSubscriptionCount(): number {
    return this.subscriptions.filter((sub: BtSubscriptionRecord): boolean => !isLocalSubscriptionUrl(sub.url)).length;
  }

  private hasRemoteSubscriptions(): boolean {
    return this.remoteSubscriptionCount() > 0;
  }

  private enabledRssCount(): number {
    const disabled: Set<string> = this.disabledSubIds();
    return this.rules.filter((rule: BtSourceRule): boolean =>
      rule.supported && rule.enabled && !disabled.has(rule.subscriptionId)).length;
  }

  private subscriptionCountLabel(subscription: BtSubscriptionRecord): string {
    const disabled: boolean = !isSubscriptionEnabled(subscription);
    let countsText: string = '';
    if (subscription.onlineCount === undefined && subscription.btCount === undefined) {
      countsText = `${subscription.rssCount} 个可用源`;
    } else {
      const online: number = subscription.onlineCount ?? 0;
      const bt: number = subscription.btCount ?? 0;
      if (online > 0 && bt > 0) {
        countsText = `在线 ${online} · BT ${bt}`;
      } else if (online > 0) {
        countsText = `在线 ${online}`;
      } else if (bt > 0) {
        countsText = `BT ${bt}`;
      } else {
        countsText = `${subscription.rssCount} 个可用源`;
      }
    }
    return disabled ? `已停用 · ${countsText}` : countsText;
  }

  private hasDefaultSubscription(): boolean {
    return this.subscriptions.some((record: BtSubscriptionRecord): boolean =>
      record.url === DEFAULT_XPLAYER_SUBSCRIPTION_URL);
  }

  private async readSources(): Promise<void> {
    try {
      const subscriptions: Array<BtSubscriptionRecord> = await this.sourceService().listSubscriptions();
      const rules: Array<BtSourceRule> = await this.sourceService().listRules();
      if (!this.alive) return;
      this.subscriptions = subscriptions;
      this.rules = rules.filter((rule: BtSourceRule): boolean =>
        rule.factoryId === 'rss' || rule.factoryId === 'json' || rule.factoryId === 'stremio' ||
        rule.factoryId === 'maccms' || (rule.factoryId === 'web-selector' && rule.supported));
      this.webSourceCount = rules.filter((rule: BtSourceRule): boolean =>
        rule.factoryId === 'web-selector' && !rule.supported).length;
      const nextCollapsed: Array<string> = this.collapsedGroupIds.slice();
      let collapseChanged: boolean = false;
      for (const sub of subscriptions) {
        if (!isSubscriptionEnabled(sub) && !this.initializedDisabledCollapse.has(sub.id)) {
          this.initializedDisabledCollapse.add(sub.id);
          if (!nextCollapsed.includes(sub.id)) {
            nextCollapsed.push(sub.id);
            collapseChanged = true;
          }
        } else if (isSubscriptionEnabled(sub) && this.initializedDisabledCollapse.has(sub.id)) {
          this.initializedDisabledCollapse.delete(sub.id);
        }
      }
      if (collapseChanged) this.collapsedGroupIds = nextCollapsed;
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

  private async refreshSingleSubscription(subscription: BtSubscriptionRecord): Promise<void> {
    if (this.updatingSources || this.refreshingAllSubs || this.refreshingSubId.length > 0 || isLocalSubscriptionUrl(subscription.url)) return;
    this.refreshingSubId = subscription.id;
    try {
      const service: BtSubscriptionService = this.sourceService();
      await service.refreshSubscription(subscription.id);
      const notice: string = service.consumeLastNotice();
      if (this.alive) {
        await this.readSources();
        this.getUIContext().getPromptAction().showToast({
          message: notice.length > 0 ? `已刷新 · ${notice}` : '已刷新订阅源'
        });
      }
    } catch (_) {
      if (this.alive) {
        this.getUIContext().getPromptAction().showToast({ message: '无法刷新订阅，请检查地址和网络' });
      }
    } finally {
      if (this.alive) this.refreshingSubId = '';
    }
  }

  private async refreshAllRemoteSubscriptions(): Promise<void> {
    if (this.updatingSources || this.refreshingAllSubs || this.refreshingSubId.length > 0 || !this.hasRemoteSubscriptions()) return;
    this.refreshingAllSubs = true;
    try {
      const result: SubscriptionRefreshAllResult = await this.sourceService().refreshAllSubscriptions();
      if (!this.alive) return;
      await this.readSources();
      if (result.total === 0) {
        this.getUIContext().getPromptAction().showToast({ message: '暂无可刷新的远程订阅' });
      } else if (result.failed === 0) {
        this.getUIContext().getPromptAction().showToast({ message: `已刷新 ${result.succeeded} 个订阅源` });
      } else {
        this.getUIContext().getPromptAction().showToast({ message: `已刷新 ${result.succeeded}/${result.total}，失败 ${result.failed}` });
      }
    } catch (_) {
      if (this.alive) {
        this.getUIContext().getPromptAction().showToast({ message: '刷新全部订阅失败，请重试' });
      }
    } finally {
      if (this.alive) this.refreshingAllSubs = false;
    }
  }

  private toggleSubscriptionEnabled(subscriptionId: string, enabled: boolean): void {
    if (enabled) {
      this.initializedDisabledCollapse.delete(subscriptionId);
      if (this.collapsedGroupIds.includes(subscriptionId)) {
        this.collapsedGroupIds = this.collapsedGroupIds.filter((id: string): boolean => id !== subscriptionId);
      }
    } else {
      this.initializedDisabledCollapse.add(subscriptionId);
      if (!this.collapsedGroupIds.includes(subscriptionId)) {
        this.collapsedGroupIds = this.collapsedGroupIds.concat([subscriptionId]);
      }
    }
    void this.updateSources((): Promise<void> => this.sourceService().setSubscriptionEnabled(subscriptionId, enabled));
  }

  private tabRules(): Array<BtSourceRule> {
    if (this.ruleTab === 'online') {
      return this.rules.filter((rule: BtSourceRule): boolean =>
        rule.supported && (rule.factoryId === 'web-selector' || isStremioHttpCapableRule(rule) || rule.factoryId === 'maccms'));
    }
    return this.rules.filter((rule: BtSourceRule): boolean =>
      rule.supported && (rule.factoryId === 'rss' || rule.factoryId === 'json' || rule.factoryId === 'stremio'));
  }

  private filteredRules(): Array<BtSourceRule> {
    const disabled: Set<string> = this.disabledSubIds();
    const query: string = this.ruleSearchQuery.trim().toLowerCase();
    const catFilter: boolean = this.selectedCategory !== 'all';
    const cat: BtSourceCategory = this.selectedCategory as BtSourceCategory;
    return this.tabRules().filter((rule: BtSourceRule): boolean => {
      if (catFilter && !effectiveBtSourceCategories(rule).includes(cat)) return false;
      if (this.enabledOnlyFilter && (!rule.enabled || disabled.has(rule.subscriptionId))) return false;
      if (query.length > 0) {
        const hay: string = (rule.name + ' ' + (rule.description ?? '')).toLowerCase();
        if (!hay.includes(query)) return false;
      }
      return true;
    });
  }

  private ruleDetailText(rule: BtSourceRule): string {
    if (!rule.supported) {
      return rule.factoryId === 'stremio'
        ? '需要合法 HTTPS 插件地址'
        : rule.factoryId === 'json' ? '需要合法 HTTPS 地址与适配器' : '需要 HTTPS RSS 地址';
    }
    if (rule.nsfw) return '成人内容';
    const desc: string = (rule.description ?? '').trim();
    if (desc.length === 0 || GENERIC_RULE_DESCRIPTIONS.includes(desc)) return '';
    return desc;
  }

  private isRuleGroupCollapsed(groupId: string): boolean {
    return this.collapsedGroupIds.includes(groupId);
  }

  private toggleRuleGroupCollapsed(groupId: string): void {
    if (this.collapsedGroupIds.includes(groupId)) {
      this.collapsedGroupIds = this.collapsedGroupIds.filter((id: string): boolean => id !== groupId);
    } else {
      this.collapsedGroupIds = this.collapsedGroupIds.concat([groupId]);
    }
  }

  private groupedFilteredRules(): Array<SourceRuleGroup> {
    const filtered: Array<BtSourceRule> = this.filteredRules();
    const buckets: Map<string, Array<BtSourceRule>> = new Map<string, Array<BtSourceRule>>();
    for (const rule of filtered) {
      const key: string = rule.subscriptionId === CUSTOM_SITE_SUBSCRIPTION_ID
        ? CUSTOM_SITE_SUBSCRIPTION_ID : rule.subscriptionId;
      const list: Array<BtSourceRule> | undefined = buckets.get(key);
      if (list !== undefined) {
        list.push(rule);
      } else {
        buckets.set(key, [rule]);
      }
    }
    const groups: Array<SourceRuleGroup> = [];
    const customList: Array<BtSourceRule> | undefined = buckets.get(CUSTOM_SITE_SUBSCRIPTION_ID);
    if (customList !== undefined && customList.length > 0) {
      const supportedIds: Array<string> = customList.filter((r: BtSourceRule): boolean => r.supported).map((r: BtSourceRule): string => r.id);
      const enabledCount: number = customList.filter((r: BtSourceRule): boolean => r.supported && r.enabled).length;
      groups.push({
        id: CUSTOM_SITE_SUBSCRIPTION_ID,
        title: '自定义数据源',
        isCustom: true,
        subscriptionEnabled: true,
        rules: customList,
        enabledCount,
        totalCount: customList.length,
        supportedRuleIds: supportedIds
      });
      buckets.delete(CUSTOM_SITE_SUBSCRIPTION_ID);
    }
    for (const sub of this.subscriptions) {
      const list: Array<BtSourceRule> | undefined = buckets.get(sub.id);
      if (list === undefined || list.length === 0) continue;
      const subEnabled: boolean = isSubscriptionEnabled(sub);
      const supportedIds: Array<string> = list.filter((r: BtSourceRule): boolean => r.supported).map((r: BtSourceRule): string => r.id);
      const enabledCount: number = subEnabled ? list.filter((r: BtSourceRule): boolean => r.supported && r.enabled).length : 0;
      groups.push({
        id: sub.id,
        title: sub.name,
        isCustom: false,
        subscriptionEnabled: subEnabled,
        rules: list,
        enabledCount,
        totalCount: list.length,
        supportedRuleIds: supportedIds
      });
      buckets.delete(sub.id);
    }
    buckets.forEach((list: Array<BtSourceRule>, key: string): void => {
      if (list.length === 0) return;
      const supportedIds: Array<string> = list.filter((r: BtSourceRule): boolean => r.supported).map((r: BtSourceRule): string => r.id);
      const enabledCount: number = list.filter((r: BtSourceRule): boolean => r.supported && r.enabled).length;
      groups.push({
        id: key,
        title: '其他订阅',
        isCustom: false,
        subscriptionEnabled: true,
        rules: list,
        enabledCount,
        totalCount: list.length,
        supportedRuleIds: supportedIds
      });
    });
    return groups;
  }

  private groupKey(group: SourceRuleGroup): string {
    const collapsed: boolean = this.isRuleGroupCollapsed(group.id);
    const ruleSig: string = collapsed ? '' : group.rules.map((r: BtSourceRule): string => {
      const res: SourceProbeResult | undefined = this.probeResults[r.id];
      return `${r.id}:${r.name}:${r.enabled ? 1 : 0}:${this.isProbing(r.id) ? 1 : 0}:${res?.detailCode ?? ''}:${res?.statusLabel ?? ''}:${effectiveBtSourceCategories(r).join('.')}`;
    }).join('|');
    return `${group.id}:${group.title}:${group.subscriptionEnabled ? 1 : 0}:${group.enabledCount}/${group.totalCount}:${collapsed ? 1 : 0}:${ruleSig}`;
  }

  private isProbing(ruleId: string): boolean {
    return this.probingIds.includes(ruleId);
  }

  private setProbeResult(result: SourceProbeResult): void {
    const next: Record<string, SourceProbeResult> = {};
    const keys: Array<string> = Object.keys(this.probeResults);
    for (let i: number = 0; i < keys.length; i++) {
      const k: string = keys[i];
      next[k] = this.probeResults[k];
    }
    next[result.ruleId] = result;
    this.probeResults = next;
  }

  private setProbing(ruleId: string, active: boolean): void {
    if (active) {
      if (!this.probingIds.includes(ruleId)) {
        this.probingIds = this.probingIds.concat([ruleId]);
      }
    } else if (this.probingIds.includes(ruleId)) {
      this.probingIds = this.probingIds.filter((id: string): boolean => id !== ruleId);
    }
  }

  private failedTabRules(): Array<BtSourceRule> {
    const disabled: Set<string> = this.disabledSubIds();
    return this.filteredRules().filter((rule: BtSourceRule): boolean => {
      const res: SourceProbeResult | undefined = this.probeResults[rule.id];
      return rule.enabled && !disabled.has(rule.subscriptionId) &&
        res !== undefined && !res.ok && res.detailCode !== 'http-confirm';
    });
  }

  private stopBatchProbe(): void {
    this.probeRunToken += 1;
    this.batchProbing = false;
    this.probingIds = [];
    SourceProbeService.cancelActiveProbes();
  }

  private switchRuleTab(tab: 'online' | 'bt'): void {
    if (this.ruleTab === tab) return;
    if (this.batchProbing) {
      this.stopBatchProbe();
    }
    this.ruleTab = tab;
  }

  private async probeSingleRule(rule: BtSourceRule): Promise<void> {
    if (this.isProbing(rule.id)) return;
    const token: number = this.probeRunToken;
    this.setProbing(rule.id, true);
    try {
      const result: SourceProbeResult = await SourceProbeService.probeRule(rule, false);
      if (!this.alive || this.probeRunToken !== token) return;
      this.setProbeResult(result);
    } finally {
      if (this.alive && this.probeRunToken === token) {
        this.setProbing(rule.id, false);
      }
    }
  }

  private async probeCurrentTab(): Promise<void> {
    if (this.batchProbing) {
      this.stopBatchProbe();
      return;
    }
    const disabled: Set<string> = this.disabledSubIds();
    const targets: Array<BtSourceRule> = this.filteredRules().filter((rule: BtSourceRule): boolean =>
      rule.enabled && !disabled.has(rule.subscriptionId));
    if (targets.length === 0) {
      this.getUIContext().getPromptAction().showToast({ message: '当前分类暂无已启用源' });
      return;
    }
    this.probeRunToken += 1;
    const token: number = this.probeRunToken;
    this.batchProbing = true;
    this.probeDone = 0;
    this.probeTotal = targets.length;
    this.probingIds = targets.map((rule: BtSourceRule): string => rule.id);
    try {
      await SourceProbeService.probeRules(
        targets,
        (result: SourceProbeResult): void => {
          if (!this.alive || this.probeRunToken !== token) return;
          this.setProbeResult(result);
          this.setProbing(result.ruleId, false);
          this.probeDone += 1;
        },
        (): boolean => !this.alive || this.probeRunToken !== token,
        4
      );
    } finally {
      if (this.alive && this.probeRunToken === token) {
        this.batchProbing = false;
        this.probingIds = [];
      }
    }
  }

  private disableFailedTabRules(): void {
    const failed: Array<BtSourceRule> = this.failedTabRules();
    if (failed.length === 0) return;
    const ids: Array<string> = failed.map((rule: BtSourceRule): string => rule.id);
    void this.updateSources(
      (): Promise<void> => this.sourceService().setRulesEnabled(ids, false),
      `已停用 ${ids.length} 个失败源`
    );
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

  private openListenPortDialog(): void {
    this.listenPortDialog = new CustomDialogController({
      builder: BtListenPortDialog({
        initialPort: this.listenPort,
        onConfirm: (port: number): void => {
          this.onPatch({ btListenPort: port });
        }
      }),
      customStyle: true,
      alignment: this.narrow ? DialogAlignment.Bottom : DialogAlignment.Center
    });
    this.listenPortDialog.open();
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
          detail: '资源站始终跟随系统代理；关闭后 BT 直连。',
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
      ListItem() {
        ListRow({
          title: '监听端口',
          detail: this.listenPort === 0 ? '随机' : String(this.listenPort),
          chevron: true,
          onTap: (): void => this.openListenPortDialog()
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
          isEnabled: !this.updatingSources && !this.refreshingAllSubs,
          onTap: (): void => this.addSubscription()
        })
      }
      if (this.hasRemoteSubscriptions()) {
        ListItem() {
          ListRow({
            title: '刷新全部订阅',
            trailing: this.refreshingAllSubs ? '刷新中' : `${this.remoteSubscriptionCount()} 个远程订阅`,
            action: true,
            isEnabled: !this.updatingSources && !this.refreshingAllSubs && this.refreshingSubId.length === 0,
            onTap: (): void => { void this.refreshAllRemoteSubscriptions(); }
          })
        }
      }
      ForEach(this.subscriptions, (subscription: BtSubscriptionRecord) => {
        ListItem() {
          Row({ space: 8 }) {
            Button({ type: ButtonType.Normal, stateEffect: false }) {
              Column({ space: 3 }) {
                Text(subscription.name)
                  .fontSize(Tokens.fontBody)
                  .fontColor(Tokens.text)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                Text(this.subscriptionCountLabel(subscription))
                  .fontSize(Tokens.fontCaption)
                  .fontColor(Tokens.textSecondary)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }
              .width('100%')
              .alignItems(HorizontalAlign.Start)
              .padding({ top: 10, bottom: 10 })
              .opacity(isSubscriptionEnabled(subscription) ? 1 : 0.48)
            }
            .layoutWeight(1)
            .height('auto')
            .padding(0)
            .backgroundColor(Color.Transparent)
            .accessibilityText(subscription.name + ' ' + this.subscriptionCountLabel(subscription))
            .enabled(!this.updatingSources && !this.refreshingAllSubs && this.refreshingSubId.length === 0)
            .onClick((): void => this.manageSubscription(subscription))

            if (!isLocalSubscriptionUrl(subscription.url)) {
              if (this.refreshingSubId === subscription.id) {
                Stack() {
                  LoadingProgress().width(16).height(16).color(Tokens.accent)
                }.width(46).height(30)
              } else {
                Button('刷新', { type: ButtonType.Capsule, stateEffect: false })
                  .attributeModifier(new TouchFeedback(this.getUIContext()))
                  .height(30)
                  .padding({ left: 10, right: 10 })
                  .fontSize(Tokens.fontCaption)
                  .fontColor(Tokens.accent)
                  .backgroundColor(Tokens.accentSoft)
                  .accessibilityText('刷新 ' + subscription.name)
                  .enabled(!this.updatingSources && !this.refreshingAllSubs && this.refreshingSubId.length === 0)
                  .onClick((): void => { void this.refreshSingleSubscription(subscription); })
              }
            }

            Toggle({ type: ToggleType.Switch, isOn: isSubscriptionEnabled(subscription) })
              .selectedColor(Tokens.accentFill)
              .accessibilityText(subscription.name)
              .enabled(!this.updatingSources && !this.refreshingAllSubs)
              .onChange((value: boolean): void => {
                if (value !== isSubscriptionEnabled(subscription)) {
                  this.toggleSubscriptionEnabled(subscription.id, value);
                }
              })
          }
          .width('100%')
          .constraintSize({ minHeight: 58 })
          .padding({ left: 16, right: 16 })
          .alignItems(VerticalAlign.Center)
        }
      }, (subscription: BtSubscriptionRecord): string =>
        subscription.id + ':' + subscription.name + ':' + subscription.updatedMs + ':' +
        (subscription.onlineCount ?? -1) + ':' + (subscription.btCount ?? -1) + ':' +
        (isSubscriptionEnabled(subscription) ? '1' : '0') + ':' +
        (this.refreshingSubId === subscription.id ? '1' : '0'))
      if (!this.hasDefaultSubscription()) {
        ListItem() {
          ListRow({
            title: '恢复 XPlayer 官方订阅源',
            action: true,
            isEnabled: !this.updatingSources && !this.refreshingAllSubs,
            onTap: (): void => this.restoreDefaultSubscription()
          })
        }
      }
    }
    .divider({ strokeWidth: 1, color: Tokens.separator, startMargin: 16, endMargin: 16 })
    .borderRadius(Tokens.radiusL).backgroundColor(Tokens.card).clip(true)
    this.footerCaption('支持 XPlayer Sources v1、苹果CMS / TVBox JSON、Kazumi 规则及 Animeko RSS 订阅。')
  }

  @Builder private ruleTabSegment() {
    Row({ space: 2 }) {
      Button('在线源', { type: ButtonType.Capsule, stateEffect: false })
        .height(32)
        .padding({ left: 14, right: 14 })
        .fontSize(Tokens.fontCaption)
        .fontWeight(this.ruleTab === 'online' ? FontWeight.Medium : FontWeight.Normal)
        .fontColor(this.ruleTab === 'online' ? Color.White : Tokens.textSecondary)
        .backgroundColor(this.ruleTab === 'online' ? Tokens.accentFill : Color.Transparent)
        .onClick((): void => this.switchRuleTab('online'))
      Button('BT 源', { type: ButtonType.Capsule, stateEffect: false })
        .height(32)
        .padding({ left: 14, right: 14 })
        .fontSize(Tokens.fontCaption)
        .fontWeight(this.ruleTab === 'bt' ? FontWeight.Medium : FontWeight.Normal)
        .fontColor(this.ruleTab === 'bt' ? Color.White : Tokens.textSecondary)
        .backgroundColor(this.ruleTab === 'bt' ? Tokens.accentFill : Color.Transparent)
        .onClick((): void => this.switchRuleTab('bt'))
    }
    .padding(3)
    .borderRadius(19)
    .backgroundColor(Tokens.card)
  }

  @Builder private ruleProbeActions() {
    Row({ space: Tokens.space2 }) {
      if (this.batchProbing) {
        Text(`测试中 ${this.probeDone}/${this.probeTotal}`)
          .fontSize(Tokens.fontCaption)
          .fontColor(Tokens.textSecondary)
          .maxLines(1)
      }
      if (!this.batchProbing && this.failedTabRules().length > 0) {
        Button('停用失败源', { type: ButtonType.Capsule, stateEffect: false })
          .height(32)
          .padding({ left: 12, right: 12 })
          .fontSize(Tokens.fontCaption)
          .fontColor(Tokens.danger)
          .backgroundColor('#1FBE283F')
          .enabled(!this.updatingSources)
          .onClick((): void => this.disableFailedTabRules())
      }
      Button(this.batchProbing ? '停止' : '测试当前页', { type: ButtonType.Capsule, stateEffect: false })
        .height(32)
        .padding({ left: 12, right: 12 })
        .fontSize(Tokens.fontCaption)
        .fontColor(this.batchProbing ? Tokens.danger : Tokens.accent)
        .backgroundColor(this.batchProbing ? '#1FBE283F' : Tokens.accentSoft)
        .enabled(this.batchProbing || this.filteredRules().length > 0)
        .onClick((): void => { void this.probeCurrentTab(); })
    }
    .alignItems(VerticalAlign.Center)
  }

  @Builder private ruleGroupCardHeader(group: SourceRuleGroup) {
    Row({ space: 8 }) {
      Button({ type: ButtonType.Normal, stateEffect: false }) {
        Row({ space: 6 }) {
          Text(group.title)
            .fontSize(Tokens.fontBody)
            .fontWeight(FontWeight.Medium)
            .fontColor(Tokens.text)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .opacity(group.subscriptionEnabled ? 1 : 0.5)
          Text(`· ${group.enabledCount}/${group.totalCount}`)
            .fontSize(Tokens.fontCaption)
            .fontColor(Tokens.textSecondary)
            .maxLines(1)
            .opacity(group.subscriptionEnabled ? 1 : 0.6)
          if (!group.subscriptionEnabled) {
            Text('已停用')
              .fontSize(10)
              .fontColor(Tokens.textSecondary)
              .padding({ left: 6, right: 6, top: 2, bottom: 2 })
              .borderRadius(6)
              .backgroundColor(Tokens.surface)
          }
          Blank()
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
      }
      .layoutWeight(1)
      .height(44)
      .padding(0)
      .backgroundColor(Color.Transparent)
      .accessibilityText(group.title + (this.isRuleGroupCollapsed(group.id) ? ' 展开' : ' 折叠'))
      .onClick((): void => this.toggleRuleGroupCollapsed(group.id))

      if (!group.subscriptionEnabled) {
        Button('启用', { type: ButtonType.Capsule, stateEffect: false })
          .height(26)
          .padding({ left: 10, right: 10 })
          .fontSize(11)
          .fontColor(Tokens.accent)
          .backgroundColor(Tokens.accentSoft)
          .enabled(!this.updatingSources)
          .onClick((): void => this.toggleSubscriptionEnabled(group.id, true))
      } else if (!this.isRuleGroupCollapsed(group.id) && group.rules.length >= 3 && group.supportedRuleIds.length > 0) {
        Button(group.enabledCount === group.supportedRuleIds.length ? '全停' : '全启',
          { type: ButtonType.Capsule, stateEffect: false })
          .height(26)
          .padding({ left: 10, right: 10 })
          .fontSize(11)
          .fontColor(Tokens.accent)
          .backgroundColor(Tokens.accentSoft)
          .enabled(!this.updatingSources)
          .onClick((): void => {
            const enableAll: boolean = group.enabledCount !== group.supportedRuleIds.length;
            void this.updateSources((): Promise<void> =>
              this.sourceService().setRulesEnabled(group.supportedRuleIds, enableAll));
          })
      }

      Button({ type: ButtonType.Circle, stateEffect: false }) {
        SymbolGlyph($r(this.isRuleGroupCollapsed(group.id) ? 'sys.symbol.chevron_down' : 'sys.symbol.chevron_up'))
          .fontSize(14)
          .fontColor([Tokens.textSecondary])
      }
      .width(28)
      .height(28)
      .padding(0)
      .backgroundColor(Color.Transparent)
      .accessibilityText(this.isRuleGroupCollapsed(group.id) ? '展开分组' : '折叠分组')
      .onClick((): void => this.toggleRuleGroupCollapsed(group.id))
    }
    .width('100%')
    .height(48)
    .padding({ left: 16, right: 12 })
    .alignItems(VerticalAlign.Center)
  }

  @Builder private rulesContent() {
    ListItem() {
      if (this.narrow) {
        Column({ space: Tokens.space2 }) {
          Row() {
            this.ruleTabSegment()
          }
          .width('100%')
          .justifyContent(FlexAlign.Start)
          Row() {
            this.ruleProbeActions()
          }
          .width('100%')
          .justifyContent(FlexAlign.End)
        }
        .width('100%')
        .padding({ top: 4, bottom: 4 })
      } else {
        Row({ space: Tokens.space2 }) {
          this.ruleTabSegment()
          Blank()
          this.ruleProbeActions()
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
        .padding({ top: 4, bottom: 4 })
      }
    }

    ListItem() {
      Row({ space: 8 }) {
        SymbolGlyph($r('sys.symbol.magnifyingglass'))
          .fontSize(16)
          .fontColor([Tokens.textSecondary])
        TextInput({ placeholder: '搜索数据源', text: this.ruleSearchQuery })
          .layoutWeight(1)
          .height(36)
          .padding({ left: 0, right: 0 })
          .fontSize(Tokens.fontBody)
          .fontColor(Tokens.text)
          .placeholderColor(Tokens.textSecondary)
          .backgroundColor(Color.Transparent)
          .onChange((value: string): void => { this.ruleSearchQuery = value; })
        if (this.ruleSearchQuery.length > 0) {
          Button({ type: ButtonType.Circle, stateEffect: false }) {
            SymbolGlyph($r('sys.symbol.xmark_circle_fill'))
              .fontSize(16)
              .fontColor([Tokens.textSecondary])
          }
          .width(26)
          .height(26)
          .padding(0)
          .backgroundColor(Color.Transparent)
          .accessibilityText('清空搜索')
          .onClick((): void => { this.ruleSearchQuery = ''; })
        }
      }
      .width('100%')
      .height(40)
      .padding({ left: 12, right: 10 })
      .margin({ top: 4, bottom: 2 })
      .borderRadius(Tokens.radiusM)
      .backgroundColor(Tokens.card)
      .alignItems(VerticalAlign.Center)
    }

    ListItem() {
      Scroll() {
        Row({ space: Tokens.space2 }) {
          ForEach(SOURCE_CATEGORY_FILTERS, (cat: string) => {
            Button(sourceCategoryLabel(cat), { type: ButtonType.Capsule, stateEffect: false })
              .attributeModifier(new TouchFeedback(this.getUIContext()))
              .height(32)
              .padding({ left: 14, right: 14 })
              .fontSize(Tokens.fontCaption)
              .fontWeight(this.selectedCategory === cat ? FontWeight.Medium : FontWeight.Normal)
              .fontColor(this.selectedCategory === cat ? Color.White : Tokens.textSecondary)
              .backgroundColor(this.selectedCategory === cat ? Tokens.accentFill : Tokens.card)
              .onClick((): void => { this.selectedCategory = cat; })
          }, (cat: string): string => cat + ':' + (this.selectedCategory === cat ? '1' : '0'))
          Button('仅看已启用', { type: ButtonType.Capsule, stateEffect: false })
            .attributeModifier(new TouchFeedback(this.getUIContext()))
            .height(32)
            .padding({ left: 14, right: 14 })
            .fontSize(Tokens.fontCaption)
            .fontWeight(this.enabledOnlyFilter ? FontWeight.Medium : FontWeight.Normal)
            .fontColor(this.enabledOnlyFilter ? Color.White : Tokens.textSecondary)
            .backgroundColor(this.enabledOnlyFilter ? Tokens.accentFill : Tokens.card)
            .onClick((): void => { this.enabledOnlyFilter = !this.enabledOnlyFilter; })
        }
        .padding({ top: 4, bottom: 6 })
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .width('100%')
    }

    ListItemGroup() {
      ListItem() {
        ListRow({
          title: '手动添加数据源',
          chevron: true,
          isEnabled: !this.updatingSources,
          onTap: (): void => this.addCustomSite()
        })
      }
    }
    .borderRadius(Tokens.radiusL).backgroundColor(Tokens.card).clip(true)

    if (this.rules.length === 0) {
      ListItem() {
        Column() {
          Text('暂无可用数据源，请返回「订阅源管理」添加规范订阅源，或在上方手动添加数据源。')
            .fontSize(Tokens.fontCaption)
            .fontColor(Tokens.textSecondary)
            .width('100%')
            .padding({ left: 16, right: 16, top: 14, bottom: 14 })
        }
        .width('100%')
        .margin({ top: 12 })
        .borderRadius(Tokens.radiusL)
        .backgroundColor(Tokens.card)
      }
    } else if (this.groupedFilteredRules().length === 0) {
      ListItem() {
        Column() {
          Text('当前筛选条件下暂无数据源')
            .fontSize(Tokens.fontCaption)
            .fontColor(Tokens.textSecondary)
            .width('100%')
            .padding({ left: 16, right: 16, top: 14, bottom: 14 })
        }
        .width('100%')
        .margin({ top: 12 })
        .borderRadius(Tokens.radiusL)
        .backgroundColor(Tokens.card)
      }
    } else {
      ForEach(this.groupedFilteredRules(), (group: SourceRuleGroup) => {
        ListItemGroup() {
          ListItem() {
            this.ruleGroupCardHeader(group)
          }
          if (!this.isRuleGroupCollapsed(group.id)) {
            ForEach(group.rules, (rule: BtSourceRule) => {
              ListItem() {
                BtSourceRuleRow({
                  name: rule.name,
                  factoryId: rule.factoryId,
                  categories: effectiveBtSourceCategories(rule),
                  on: group.subscriptionEnabled && rule.enabled,
                  isEnabled: rule.supported && group.subscriptionEnabled && !this.updatingSources,
                  canEditCategory: !this.updatingSources,
                  isCustom: group.isCustom,
                  probing: this.isProbing(rule.id),
                  probeLabel: this.probeResults[rule.id]?.statusLabel ?? '',
                  probeDetailCode: this.probeResults[rule.id]?.detailCode ?? '',
                  detail: this.ruleDetailText(rule),
                  onEdit: (): void => this.editCustomSite(rule),
                  onProbe: (): void => { void this.probeSingleRule(rule); },
                  onEditCategories: (): void => this.editRuleCategories(rule),
                  onToggle: (enabled: boolean): void => {
                    void this.updateSources((): Promise<void> => this.sourceService().setRuleEnabled(rule.id, enabled));
                  }
                })
              }
            }, (rule: BtSourceRule): string =>
              rule.id + ':' + rule.name + ':' + (rule.description ?? '') + ':' +
              (group.subscriptionEnabled ? '1' : '0') + ':' + rule.enabled + ':' +
              effectiveBtSourceCategories(rule).join(',') + ':' +
              (this.isProbing(rule.id) ? '1' : '0') + ':' +
              (this.probeResults[rule.id]?.statusLabel ?? '') + ':' +
              (this.probeResults[rule.id]?.detailCode ?? ''))
          }
        }
        .divider({ strokeWidth: 1, color: Tokens.separator, startMargin: 16, endMargin: 16 })
        .margin({ top: 12 })
        .borderRadius(Tokens.radiusL).backgroundColor(Tokens.card).clip(true)
      }, (group: SourceRuleGroup): string => this.groupKey(group))
    }

    if (this.ruleTab === 'online' && this.webSourceCount > 0) {
      ListItemGroup() {
        ListItem() {
          ListRow({ title: '网页直链源暂未启用', trailing: this.webSourceCount + ' 个', interactive: false })
        }
      }
      .margin({ top: 12 })
      .borderRadius(Tokens.radiusL).backgroundColor(Tokens.card).clip(true)
    }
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
    this.footerCaption('默认列表来自 XIU2/TrackersListCollection，多列表自动合并去重。')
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
