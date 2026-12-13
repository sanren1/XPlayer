import { Tokens } from '../../theme/Tokens';
import { authOf } from '../../media/TmdbModel';
import { loadTmdbKey } from '../../data/TmdbKey';
import { GroupCard } from '../GroupCard';
import { SheetDialog } from '../SheetDialog';

@CustomDialog
export struct TmdbKeyDialog {
  controller: CustomDialogController = new CustomDialogController({ builder: undefined });
  @State private text: string = '';
  @State private invalid: boolean = false;
  @State private hasKey: boolean = false;
  @State private confirmingClear: boolean = false;
  onSave: (key: string) => void = () => {};
  onClear: () => void = () => {};

  aboutToAppear(): void {
    void loadTmdbKey().then((key: string | undefined): void => { this.hasKey = key !== undefined; });
  }

  build() {
    if (this.confirmingClear) {
      SheetDialog({
        title: '清除 API Key？',
        primaryLabel: '清除',
        primaryTone: 'danger',
        onClose: (): void => { this.confirmingClear = false; },
        onPrimary: (): void => { this.controller?.close(); this.onClear(); }
      })
    } else {
      this.keyForm()
    }
  }

  @Builder
  private keyForm() {
    SheetDialog({
      title: 'API Key',
      primaryLabel: '保存',
      primaryEnabled: this.text.trim().length > 0,
      onClose: (): void => this.controller?.close(),
      onPrimary: (): void => {
        if (authOf(this.text) === undefined) { this.invalid = true; return; }
        this.onSave(this.text.trim());
        this.controller?.close();
      }
    }) {
      Column({ space: Tokens.space2 }) {
        GroupCard() {
          TextInput({ placeholder: this.hasKey ? '已设置，粘贴新 Key 可覆盖' : '粘贴 API Key 或读取访问令牌', text: this.text })
            .type(InputType.Password)
            .showPasswordIcon(true)
            .maxLength(400)
            .height(Tokens.touchMin)
            .backgroundColor(Color.Transparent)
            .fontColor(Tokens.text)
            .placeholderColor(Tokens.textSecondary)
            .onChange((value: string) => { this.text = value; this.invalid = false; })
        }
        if (this.invalid) {
          Text('需要 32 位 API Key 或 v4 读取令牌').fontSize(Tokens.fontCaption).fontColor(Tokens.danger).padding({ left: Tokens.space4 })
        }
        if (this.hasKey) {
          Text('清除').fontSize(Tokens.fontBody).fontColor(Tokens.danger)
            .height(Tokens.touchMin).padding({ left: Tokens.space4, right: Tokens.space4 })
            .onClick(() => { this.confirmingClear = true; })
        }
      }.width('100%').alignItems(HorizontalAlign.Start)
    }
  }
}
