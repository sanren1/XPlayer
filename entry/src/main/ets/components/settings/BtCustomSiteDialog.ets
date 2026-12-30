import { TouchFeedback } from '../TouchFeedback';
import { normalizeStremioAddonUrl } from '../../media/BtStremioModel';
import {
  BT_JSON_ADAPTERS, BT_SOURCE_CATEGORIES, BtJsonAdapterKind, BtJsonMapping, BtSourceCategory, BtSourceRule,
  CustomBtSiteOptions, CustomRssSiteUrls, buildRssSearchUrl, normalizeBtSourceCategories,
  normalizeCustomRssSiteUrl
} from '../../media/BtSubscriptionModel';
import { BtSubscriptionService } from '../../media/BtSubscriptionService';
import { normalizeMacCmsApiUrl } from '../../media/MacCmsModel';
import { WebSelectorRuleConfig, normalizeWebSelectorRule, serializeWebSelectorRule } from '../../media/WebSelectorModel';
import { Tokens } from '../../theme/Tokens';
import { GroupCard, RowDivider } from '../GroupCard';
import { SheetDialog } from '../SheetDialog';

function btCategoryLabel(category: BtSourceCategory): string {
  if (category === 'anime') return '动漫';
  if (category === 'tv') return '剧集';
  if (category === 'movie') return '电影';
  return '其他';
}

function btAdapterLabel(adapter: BtJsonAdapterKind): string {
  if (adapter === 'generic') return '通用';
  if (adapter === 'yts') return 'YTS';
  if (adapter === 'eztv') return 'EZTV';
  if (adapter === 'apibay') return 'APIBay (TPB)';
  return 'Knaben';
}

@CustomDialog
export struct BtCustomSiteDialog {
  controller: CustomDialogController = new CustomDialogController({ builder: undefined });
  cacheDir: string = '';
  editing: BtSourceRule | undefined = undefined;
  onSaved: () => void = () => {};
  onDelete: () => void = () => {};
  @State private nameInput: string = '';
  @State private urlInput: string = '';
  @State private webRuleJsonInput: string = '';
  @State private factoryId: 'rss' | 'json' | 'stremio' | 'web-selector' | 'maccms' = 'rss';
  @State private jsonAdapter: BtJsonAdapterKind = 'knaben';
  private jsonMapping: BtJsonMapping | undefined = undefined;
  private cachedWebRule: WebSelectorRuleConfig | undefined = undefined;
  @State private selectedCategories: Array<BtSourceCategory> = ['other'];
  @State private saving: boolean = false;
  @State private message: string = '';
  private alive: boolean = false;

  aboutToAppear(): void {
    this.alive = true;
    if (this.editing !== undefined) {
      this.nameInput = this.editing.name;
      this.urlInput = this.editing.searchUrl;
      this.factoryId = this.editing.factoryId === 'json'
        ? 'json'
        : this.editing.factoryId === 'stremio'
          ? 'stremio'
          : this.editing.factoryId === 'maccms'
            ? 'maccms'
            : this.editing.factoryId === 'web-selector' ? 'web-selector' : 'rss';
      if (this.editing.webRule !== undefined) {
        this.webRuleJsonInput = serializeWebSelectorRule(this.editing.webRule);
        this.cachedWebRule = this.editing.webRule;
      }
      this.jsonAdapter = this.editing.jsonAdapter ?? 'knaben';
      this.jsonMapping = this.editing.jsonMapping;
      const cats: Array<BtSourceCategory> = normalizeBtSourceCategories(this.editing.categories);
      this.selectedCategories = cats.length > 0 ? cats : ['other'];
    }
  }

  aboutToDisappear(): void { this.alive = false; }

  private refreshCachedWebRule(rawText: string): void {
    const trimmed: string = rawText.trim();
    if (trimmed.length === 0) {
      this.cachedWebRule = undefined;
      return;
    }
    try {
      const raw: Object | null = JSON.parse(trimmed) as Object | null;
      this.cachedWebRule = normalizeWebSelectorRule(raw);
    } catch (_) {
      this.cachedWebRule = undefined;
    }
  }

  private parsedWebRule(): WebSelectorRuleConfig | undefined {
    return this.cachedWebRule;
  }

  private normalized(): CustomRssSiteUrls | undefined {
    if (this.factoryId === 'web-selector') {
      const rule: WebSelectorRuleConfig | undefined = this.parsedWebRule();
      return rule !== undefined ? { searchUrl: rule.searchUrl, latestUrl: rule.baseUrl } : undefined;
    }
    if (this.factoryId === 'maccms') {
      const url: string | undefined = normalizeMacCmsApiUrl(this.urlInput);
      return url !== undefined ? { searchUrl: url, latestUrl: url } : undefined;
    }
    if (this.factoryId === 'stremio') {
      const url: string | undefined = normalizeStremioAddonUrl(this.urlInput);
      return url !== undefined ? { searchUrl: url, latestUrl: url } : undefined;
    }
    if (this.factoryId === 'json') {
      const trimmed: string = this.urlInput.trim();
      const latest: string | undefined = buildRssSearchUrl(trimmed, '');
      return latest !== undefined ? { searchUrl: trimmed, latestUrl: latest } : undefined;
    }
    return normalizeCustomRssSiteUrl(this.urlInput);
  }

  private toggleCategory(category: BtSourceCategory): void {
    if (this.selectedCategories.includes(category)) {
      if (this.selectedCategories.length <= 1) return;
      this.selectedCategories = this.selectedCategories.filter((item: BtSourceCategory): boolean => item !== category);
    } else {
      this.selectedCategories = this.selectedCategories.concat([category]);
    }
  }

  private urlPlaceholder(): string {
    if (this.factoryId === 'maccms') {
      return 'https://.../api.php/provide/vod';
    }
    if (this.factoryId === 'stremio') {
      return 'https://torrentio.strem.fun/manifest.json';
    }
    if (this.factoryId === 'json') {
      if (this.jsonAdapter === 'generic') return 'https://example.com/api/search?q={keyword}';
      if (this.jsonAdapter === 'yts') return 'https://yts.bz/api/v2/list_movies.json?query_term={keyword}';
      if (this.jsonAdapter === 'eztv') return 'https://eztvx.to/api/get-torrents?limit=50';
      if (this.jsonAdapter === 'apibay') return 'https://apibay.org/q.php?q={keyword}&cat=200';
      return 'https://api.knaben.org/v1';
    }
    return 'https://example.com/?page=rss&q={keyword}';
  }

  private async save(): Promise<void> {
    if (this.normalized() === undefined || this.saving) return;
    this.saving = true;
    this.message = '';
    try {
      const webRule: WebSelectorRuleConfig | undefined = this.factoryId === 'web-selector'
        ? this.parsedWebRule() : undefined;
      const options: CustomBtSiteOptions = {
        factoryId: this.factoryId,
        jsonAdapter: this.factoryId === 'json' ? this.jsonAdapter : undefined,
        jsonMapping: this.factoryId === 'json' ? this.jsonMapping : undefined,
        webRule,
        categories: this.selectedCategories.slice()
      };
      const service: BtSubscriptionService = BtSubscriptionService.forCache(this.cacheDir);
      const effectiveUrl: string = webRule !== undefined ? webRule.searchUrl : this.urlInput;
      if (this.editing !== undefined) {
        await service.updateCustomSite(this.editing.id, this.nameInput, effectiveUrl, options);
      } else {
        await service.addCustomSite(this.nameInput, effectiveUrl, options);
      }
      this.onSaved();
      if (this.alive) this.controller.close();
    } catch (error) {
      if (this.alive) {
        const code: string = (error as Error).message;
        this.message = code === 'BT_SITE_EXISTS' ? '此站点已添加' :
          this.factoryId === 'web-selector' ? '网页规则 JSON 无效，请检查必填字段' : '请输入有效的 HTTPS 地址';
      }
    } finally {
      if (this.alive) this.saving = false;
    }
  }

  @Builder private protocolCapsule(label: string, kind: 'rss' | 'json' | 'stremio' | 'web-selector' | 'maccms') {
    Button({ type: ButtonType.Capsule, stateEffect: false }) {
      Text(label)
        .fontSize(Tokens.fontCaption)
        .fontWeight(this.factoryId === kind ? FontWeight.Medium : FontWeight.Normal)
        .fontColor(this.factoryId === kind ? Color.White : Tokens.textSecondary)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
      .attributeModifier(new TouchFeedback(this.getUIContext()))
      .height(34)
      .layoutWeight(1)
      .padding({ left: 6, right: 6 })
      .backgroundColor(this.factoryId === kind ? Tokens.accentFill : Tokens.card)
      .enabled(!this.saving)
      .onClick((): void => {
        this.factoryId = kind;
        if (this.editing === undefined && (kind === 'web-selector' || kind === 'maccms')) {
          this.selectedCategories = ['anime', 'tv', 'movie'];
        } else if (this.editing === undefined && kind === 'stremio') {
          this.selectedCategories = ['movie', 'tv'];
        }
        this.message = '';
      })
  }

  @Builder private adapterCapsule(adapter: BtJsonAdapterKind) {
    Button(btAdapterLabel(adapter), { type: ButtonType.Capsule, stateEffect: false })
      .attributeModifier(new TouchFeedback(this.getUIContext()))
      .height(32)
      .layoutWeight(1)
      .padding({ left: 6, right: 6 })
      .fontSize(Tokens.fontCaption)
      .fontWeight(this.jsonAdapter === adapter ? FontWeight.Medium : FontWeight.Normal)
      .fontColor(this.jsonAdapter === adapter ? Color.White : Tokens.textSecondary)
      .backgroundColor(this.jsonAdapter === adapter ? Tokens.accentFill : Tokens.card)
      .enabled(!this.saving)
      .onClick((): void => {
        this.jsonAdapter = adapter;
        this.message = '';
      })
  }

  @Builder private categoryCapsule(category: BtSourceCategory) {
    Button(btCategoryLabel(category), { type: ButtonType.Capsule, stateEffect: false })
      .attributeModifier(new TouchFeedback(this.getUIContext()))
      .height(32)
      .layoutWeight(1)
      .padding({ left: 6, right: 6 })
      .fontSize(Tokens.fontCaption)
      .fontWeight(this.selectedCategories.includes(category) ? FontWeight.Medium : FontWeight.Normal)
      .fontColor(this.selectedCategories.includes(category) ? Color.White : Tokens.textSecondary)
      .backgroundColor(this.selectedCategories.includes(category) ? Tokens.accentFill : Tokens.card)
      .enabled(!this.saving)
      .onClick((): void => { this.toggleCategory(category); })
  }

  build() {
    SheetDialog({
      title: this.editing !== undefined ? '编辑自定义站点' : '手动添加站点',
      panelMotion: true,
      primaryLabel: this.editing !== undefined ? '保存' : '添加',
      primaryEnabled: !this.saving && this.normalized() !== undefined,
      onPrimary: (): void => { void this.save(); },
      onClose: (): void => this.controller.close()
    }) {
      Column({ space: Tokens.space2 }) {
        Row({ space: Tokens.space2 }) {
          this.protocolCapsule('苹果CMS', 'maccms')
          this.protocolCapsule('网页规则', 'web-selector')
        }
        .width('100%')
        Row({ space: Tokens.space2 }) {
          this.protocolCapsule('RSS / Torznab', 'rss')
          this.protocolCapsule('Stremio 插件', 'stremio')
          if (this.editing?.factoryId === 'json') {
            this.protocolCapsule('JSON', 'json')
          }
        }
        .width('100%')
      }
      .width('100%')
      .margin({ bottom: Tokens.space2 })

      if (this.factoryId === 'json' && this.jsonAdapter !== 'generic') {
        Row({ space: Tokens.space2 }) {
          ForEach(Array.from(BT_JSON_ADAPTERS).filter((a: BtJsonAdapterKind): boolean => a !== 'generic'), (adapter: BtJsonAdapterKind) => {
            this.adapterCapsule(adapter)
          }, (adapter: BtJsonAdapterKind): string => adapter + ':' + (this.jsonAdapter === adapter ? '1' : '0'))
        }
        .width('100%')
        .margin({ bottom: Tokens.space2 })
      }

      GroupCard() {
        TextInput({ placeholder: '站点名称（留空自动取域名）', text: this.nameInput })
          .maxLength(80).height(Tokens.touchMin)
          .fontColor(Tokens.text).fontSize(Tokens.fontBody).backgroundColor(Color.Transparent)
          .accessibilityText('站点名称')
          .enabled(!this.saving).onChange((value: string): void => { this.nameInput = value; this.message = ''; })
        RowDivider()
        if (this.factoryId === 'web-selector') {
          TextArea({
            placeholder: '粘贴单条 Kazumi 规则 JSON（含 baseURL、searchURL、searchList、searchName、searchResult、chapterRoads、chapterResult）',
            text: this.webRuleJsonInput
          })
            .height(140)
            .fontSize(Tokens.fontCaption)
            .fontColor(Tokens.text)
            .backgroundColor(Color.Transparent)
            .accessibilityText('网页规则 JSON')
            .enabled(!this.saving)
            .onChange((value: string): void => {
              this.webRuleJsonInput = value;
              this.refreshCachedWebRule(value);
              this.message = '';
            })
        } else {
          TextInput({ placeholder: this.urlPlaceholder(), text: this.urlInput })
            .type(InputType.URL).maxLength(500).height(Tokens.touchMin)
            .fontColor(Tokens.text).fontSize(Tokens.fontBody).backgroundColor(Color.Transparent)
            .accessibilityText('站点 HTTPS 地址')
            .enabled(!this.saving).onChange((value: string): void => { this.urlInput = value; this.message = ''; })
        }
      }

      Row({ space: Tokens.space2 }) {
        ForEach(Array.from(BT_SOURCE_CATEGORIES), (category: BtSourceCategory) => {
          this.categoryCapsule(category)
        }, (category: BtSourceCategory): string => category + ':' + (this.selectedCategories.includes(category) ? '1' : '0'))
      }
      .width('100%')
      .margin({ top: Tokens.space2 })

      if (this.message.length > 0) {
        Text(this.message).width('100%').padding(Tokens.space2)
          .fontSize(Tokens.fontCaption).fontColor(Tokens.danger)
      } else if (this.factoryId === 'web-selector' && this.normalized() !== undefined) {
        Text(((this.normalized()?.latestUrl ?? '').toLowerCase().startsWith('http://')
          ? '规则校验通过（HTTP 明文，请求前需确认）：'
          : '规则校验通过：') + (this.normalized()?.latestUrl ?? ''))
          .width('100%').padding(Tokens.space2)
          .fontSize(Tokens.fontCaption).fontColor(Tokens.accent)
      } else if (this.factoryId === 'maccms' && this.normalized() !== undefined) {
        Text(((this.normalized()?.searchUrl ?? '').toLowerCase().startsWith('http://')
          ? '接口校验通过（HTTP 明文，请求前需确认）：'
          : '接口校验通过：') + (this.normalized()?.searchUrl ?? ''))
          .width('100%').padding(Tokens.space2)
          .fontSize(Tokens.fontCaption).fontColor(Tokens.accent)
      } else if ((this.factoryId === 'rss' || this.factoryId === 'stremio') && this.normalized() !== undefined &&
        this.normalized()!.searchUrl !== this.urlInput.trim()) {
        Text('将保存为：' + this.normalized()!.searchUrl).width('100%').padding(Tokens.space2)
          .fontSize(Tokens.fontCaption).fontColor(Tokens.accent)
      } else {
        Text(this.factoryId === 'web-selector'
          ? '粘贴 Kazumi 单条规则 JSON'
          : this.factoryId === 'maccms'
            ? '苹果CMS V10 JSON 接口地址（provide/vod）'
            : this.factoryId === 'stremio'
              ? 'HTTPS 插件地址或 manifest.json'
              : this.factoryId === 'json'
                ? (this.jsonAdapter === 'generic' ? '保留已有 JSON 映射，仅 HTTPS' : '内置适配器，仅支持 HTTPS')
                : 'HTTPS RSS / Torznab 模板（{keyword}）')
          .width('100%').padding(Tokens.space2)
          .fontSize(Tokens.fontCaption).fontColor(Tokens.textSecondary)
      }
      if (this.editing !== undefined) {
        Button('删除站点', { type: ButtonType.Capsule, stateEffect: false })
          .attributeModifier(new TouchFeedback(this.getUIContext()))
          .width('100%').height(Tokens.touchMin).margin({ top: Tokens.space2 })
          .backgroundColor(Tokens.card).fontColor(Tokens.danger)
          .enabled(!this.saving)
          .onClick((): void => {
            this.controller.close();
            this.onDelete();
          })
      }
    }
  }
}
