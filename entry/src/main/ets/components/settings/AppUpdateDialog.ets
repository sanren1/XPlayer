import { ComponentContent, UIContext } from '@kit.ArkUI';
import { formatReleaseNotesSummary, ReleaseInfo } from '../../data/AppUpdateModel';
import { Tokens } from '../../theme/Tokens';
import { GroupCard } from '../GroupCard';
import { SheetDialog } from '../SheetDialog';

export interface AppUpdateDialogParams {
  readonly currentVersion: string;
  readonly release: ReleaseInfo;
  readonly allowIgnore: boolean;
  readonly onOpenRelease: () => void;
  readonly onIgnore: () => void;
}

class UpdateDialogHolder {
  params: AppUpdateDialogParams;
  close: () => void;

  constructor(params: AppUpdateDialogParams, close: () => void) {
    this.params = params;
    this.close = close;
  }
}

@Builder
function appUpdateDialogBuilder(holder: UpdateDialogHolder) {
  SheetDialog({
    title: `发现新版本 ${holder.params.release.tagName}`,
    secondaryLabel: holder.params.allowIgnore ? '忽略此版本' : '',
    primaryLabel: '前往下载',
    onSecondary: (): void => {
      holder.close();
      holder.params.onIgnore();
    },
    onPrimary: (): void => {
      holder.close();
      holder.params.onOpenRelease();
    },
    onClose: (): void => holder.close()
  }) {
    Column({ space: Tokens.space3 }) {
      Text(`当前版本 ${holder.params.currentVersion} → 最新版本 ${holder.params.release.version}`)
        .fontSize(Tokens.fontCaption)
        .fontWeight(FontWeight.Medium)
        .fontColor(Tokens.accent)
        .width('100%')
        .padding({ left: Tokens.space2, right: Tokens.space2 })
      GroupCard() {
        Column({ space: Tokens.space2 }) {
          Text(formatReleaseNotesSummary(holder.params.release.body))
            .fontSize(Tokens.fontCaption)
            .fontColor(Tokens.textSecondary)
            .lineHeight(20)
            .width('100%')
        }.width('100%').padding(Tokens.space3)
      }
    }.width('100%')
  }
}

export function showAppUpdateDialog(ui: UIContext, params: AppUpdateDialogParams): void {
  let contentNode: ComponentContent<UpdateDialogHolder> | undefined = undefined;
  const close = (): void => {
    if (contentNode === undefined) return;
    const node: ComponentContent<UpdateDialogHolder> = contentNode;
    contentNode = undefined;
    void ui.getPromptAction().closeCustomDialog(node).catch((): void => {});
  };
  const holder: UpdateDialogHolder = new UpdateDialogHolder(params, close);
  contentNode = new ComponentContent<UpdateDialogHolder>(ui, wrapBuilder(appUpdateDialogBuilder), holder);
  void ui.getPromptAction().openCustomDialog(contentNode, {
    alignment: DialogAlignment.Center,
    autoCancel: true,
    maskColor: Tokens.scrim,
    onWillDismiss: (action: DismissDialogAction): void => {
      if (action.reason === DismissReason.PRESS_BACK || action.reason === DismissReason.TOUCH_OUTSIDE) {
        close();
      }
    }
  }).catch((): void => {});
}
