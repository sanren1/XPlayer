import { Tokens } from '../../theme/Tokens';
import { normalizeHttpsBase } from '../../media/TmdbModel';
import { GroupCard, RowDivider } from '../GroupCard';
import { ListRow } from '../ListRow';
import { SheetDialog } from '../SheetDialog';

export interface TmdbUrlPreset {
  readonly label: string;
  readonly url: string;
}

@CustomDialog
export struct TmdbUrlDialog {
  controller: CustomDialogController = new CustomDialogController({ builder: undefined });
  title: string = '';
  presets: ReadonlyArray<TmdbUrlPreset> = [];
  initialUrl: string = '';
  onSave: (url: string) => void = () => {};
  @State private text: string = '';
  @State private custom: boolean = false;

  aboutToAppear(): void {
    this.text = this.initialUrl;
    const initial: string | undefined = normalizeHttpsBase(this.initialUrl);
    this.custom = this.presets.length === 0 || !this.presets.some((p: TmdbUrlPreset): boolean => p.url === initial);
  }

  private normalizedUrl(): string | undefined {
    return normalizeHttpsBase(this.text);
  }

  private isPreset(url: string): boolean {
    return !this.custom && this.normalizedUrl() === url;
  }

  build() {
    SheetDialog({
      title: this.title,
      primaryLabel: '保存',
      primaryEnabled: this.normalizedUrl() !== undefined,
      onClose: (): void => this.controller?.close(),
      onPrimary: (): void => {
        const normalized: string | undefined = this.normalizedUrl();
        if (normalized === undefined) return;
        this.onSave(normalized);
        this.controller?.close();
      }
    }) {
      Column({ space: Tokens.space2 }) {
        GroupCard() {
          ForEach(this.presets.slice(), (preset: TmdbUrlPreset) => {
            ListRow({
              title: preset.label,
              detail: preset.url,
              selected: this.isPreset(preset.url),
              checked: this.isPreset(preset.url),
              onTap: (): void => { this.custom = false; this.text = preset.url; }
            })
            RowDivider()
          }, (preset: TmdbUrlPreset) => preset.url)
          ListRow({
            title: '自定义',
            selected: this.custom,
            checked: this.custom,
            onTap: (): void => { this.custom = true; }
          })
          if (this.custom) {
            RowDivider()
            TextInput({ placeholder: 'https://...', text: this.text })
              .type(InputType.URL)
              .maxLength(200)
              .height(Tokens.touchMin)
              .fontColor(Tokens.text)
              .placeholderColor(Tokens.textSecondary)
              .padding({ left: Tokens.space4, right: Tokens.space4 })
              .backgroundColor(Color.Transparent)
              .onChange((value: string) => { this.text = value; })
          }
        }
        if (this.normalizedUrl() === undefined) {
          Text('仅支持 https:// 地址').fontSize(Tokens.fontCaption).fontColor(Tokens.danger).padding({ left: Tokens.space4 })
        }
      }.width('100%').alignItems(HorizontalAlign.Start)
    }
  }
}
