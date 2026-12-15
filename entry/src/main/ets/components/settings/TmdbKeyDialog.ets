import { TouchFeedback } from '../TouchFeedback';
import { promptAction } from '@kit.ArkUI';
import pasteboard from '@ohos.pasteboard';
import { Tokens } from '../../theme/Tokens';
import { authOf } from '../../media/TmdbModel';
import { loadTmdbKey } from '../../data/TmdbKey';
import { GroupCard } from '../GroupCard';
import { SheetDialog } from '../SheetDialog';

const TMDB_API_GUIDE_HOST: string = 'www.themoviedb.org/settings/api';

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

  private async copyGuideUrl(): Promise<void> {
    try {
      const data: pasteboard.PasteData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, TMDB_API_GUIDE_HOST);
      await pasteboard.getSystemPasteboard().setData(data);
      promptAction.showToast({ message: `已复制 ${TMDB_API_GUIDE_HOST}` });
    } catch (_) {
      promptAction.showToast({ message: '复制失败，请手动访问 themoviedb.org' });
    }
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
        GroupCard() {
          Column({ space: Tokens.space2 }) {
            Text('如何免费获取 TMDB API Key')
              .fontSize(Tokens.fontCaption).fontWeight(FontWeight.Medium).fontColor(Tokens.text)
            Text(`1. 浏览器打开 ${TMDB_API_GUIDE_HOST} 并登录或注册免费账号`)
              .fontSize(Tokens.fontCaption).fontColor(Tokens.textSecondary)
            Text('2. 申请个人开发者（Developer）API，复制 32 位 API 密钥或 v4 读取访问令牌')
              .fontSize(Tokens.fontCaption).fontColor(Tokens.textSecondary)
            Text('3. 粘贴到上方输入框保存，再点击「测试连接」验证；凭据仅加密保存在本机')
              .fontSize(Tokens.fontCaption).fontColor(Tokens.textSecondary)
            Button('复制申请网址', { type: ButtonType.Capsule })
              .attributeModifier(new TouchFeedback(this.getUIContext()))
              .height(34)
              .fontSize(Tokens.fontCaption)
              .fontColor(Tokens.accent)
              .backgroundColor(Tokens.accentSoft)
              .margin({ top: Tokens.space1 })
              .onClick((): void => { void this.copyGuideUrl(); })
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .padding({ left: Tokens.space4, right: Tokens.space4, top: Tokens.space3, bottom: Tokens.space3 })
        }
        if (this.hasKey) {
          Text('清除').fontSize(Tokens.fontBody).fontColor(Tokens.danger)
            .height(Tokens.touchMin).padding({ left: Tokens.space4, right: Tokens.space4 })
            .attributeModifier(new TouchFeedback(this.getUIContext()))
            .onClick(() => { this.confirmingClear = true; })
        }
      }.width('100%').alignItems(HorizontalAlign.Start)
    }
  }
}
