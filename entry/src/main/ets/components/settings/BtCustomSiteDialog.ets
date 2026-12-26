import { TouchFeedback } from '../TouchFeedback';
import { normalizeStremioAddonUrl } from '../../media/BtStremioModel';
import {
  BT_JSON_ADAPTERS, BT_SOURCE_CATEGORIES, BtJsonAdapterKind, BtJsonMapping, BtSourceCategory, BtSourceRule,
  CustomBtSiteOptions, CustomRssSiteUrls, buildRssSearchUrl, normalizeBtSourceCategories,
  normalizeCustomRssSiteUrl
} from '../../media/BtSubscriptionModel';
import { BtSubscriptionService } from '../../media/BtSubscriptionService';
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
  @State private factoryId: 'rss' | 'json' | 'stremio' = 'rss';
  @State private jsonAdapter: BtJsonAdapterKind = 'knaben';
  private jsonMapping: BtJsonMapping | undefined = undefined;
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
        : this.editing.factoryId === 'stremio' ? 'stremio' : 'rss';
      this.jsonAdapter = this.editing.jsonAdapter ?? 'knaben';
      this.jsonMapping = this.editing.jsonMapping;
      const cats: Array<BtSourceCategory> = normalizeBtSourceCategories(this.editing.categories);
      this.selectedCategories = cats.length > 0 ? cats : ['other'];
    }
  }

  aboutToDisappear(): void { this.alive = false; }

  private normalized(): CustomRssSiteUrls | undefined {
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
      const options: CustomBtSiteOptions = {
        factoryId: this.factoryId,
        jsonAdapter: this.factoryId === 'json' ? this.jsonAdapter : undefined,
        jsonMapping: this.factoryId === 'json' ? this.jsonMapping : undefined,
        categories: this.selectedCategories.slice()
      };
      const service: BtSubscriptionService = BtSubscriptionService.forCache(this.cacheDir);
      if (this.editing !== undefined) {
        await service.updateCustomSite(this.editing.id, this.nameInput, this.urlInput, options);
      } else {
        await service.addCustomSite(this.nameInput, this.urlInput, options);
      }
      this.onSaved();
      if (this.alive) this.controller.close();
    } catch (error) {
      if (this.alive) {
        const code: string = (error as Error).message;
        this.message = code === 'BT_SITE_EXISTS' ? '此站点已添加' : '请输入有效的 HTTPS 地址';
      }
    } finally {
      if (this.alive) this.saving = false;
    }
  }

  @Builder private protocolCapsule(label: string, kind: 'rss' | 'json' | 'stremio') {
    Button(label, { type: ButtonType.Capsule, stateEffect: false })
      .attributeModifier(new TouchFeedback(this.getUIContext()))
      .height(34)
      .layoutWeight(1)
      .fontSize(Tokens.fontCaption)
      .fontWeight(this.factoryId === kind ? FontWeight.Medium : FontWeight.Normal)
      .fontColor(this.factoryId === kind ? Color.White : Tokens.textSecondary)
      .backgroundColor(this.factoryId === kind ? Tokens.accentFill : Tokens.card)
      .enabled(!this.saving)
      .onClick((): void => {
        this.factoryId = kind;
        if (this.editing === undefined && kind === 'stremio') {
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
      Row({ space: Tokens.space2 }) {
        this.protocolCapsule('RSS / Torznab', 'rss')
        this.protocolCapsule('Stremio 插件', 'stremio')
        if (this.editing?.factoryId === 'json') {
          this.protocolCapsule('JSON', 'json')
        }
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
        TextInput({ placeholder: this.urlPlaceholder(), text: this.urlInput })
          .type(InputType.URL).maxLength(500).height(Tokens.touchMin)
          .fontColor(Tokens.text).fontSize(Tokens.fontBody).backgroundColor(Color.Transparent)
          .accessibilityText('站点 HTTPS 地址')
          .enabled(!this.saving).onChange((value: string): void => { this.urlInput = value; this.message = ''; })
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
      } else if ((this.factoryId === 'rss' || this.factoryId === 'stremio') && this.normalized() !== undefined &&
        this.normalized()!.searchUrl !== this.urlInput.trim()) {
        Text('将保存为：' + this.normalized()!.searchUrl).width('100%').padding(Tokens.space2)
          .fontSize(Tokens.fontCaption).fontColor(Tokens.accent)
      } else {
        Text(this.factoryId === 'stremio'
          ? '输入 Stremio 插件 HTTPS 地址或 manifest.json 链接'
          : this.factoryId === 'json'
            ? (this.jsonAdapter === 'generic'
              ? '保留已有声明式 JSON 映射配置，仅接受 HTTPS 地址'
              : '支持内置 YTS / EZTV / APIBay / Knaben 适配器，仅接受 HTTPS 地址')
            : '支持标准 HTTPS RSS / Torznab 模板（{keyword}）；Nyaa 可直接粘贴首页')
          .width('100%').padding(Tokens.space2)
          .fontSize(Tokens.fontCaption).fontColor(Tokens.textSecondary)
      }
      if (this.editing !== undefined) {
        Button('删除站点', { type: ButtonType.Capsule })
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
