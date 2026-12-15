import { TouchFeedback } from '../TouchFeedback';
import { Motion } from '../../theme/Motion';
import { Tokens } from '../../theme/Tokens';
import { SymbolButton } from '../SymbolButton';
import { EmptyState } from '../EmptyState';

// Docked layout body: the show-sidebar button when collapsed, the open folder, or the empty state.
@Component
export struct DockedContent {
  @Prop collapsed: boolean = false;
  @Prop topInset: number = 0;
  @Prop started: boolean = false;
  @Prop hasLocation: boolean = false;
  @BuilderParam folder: () => void = this.noContent;
  onShowSidebar: () => void = () => {};
  onAddFolder: () => void = () => {};
  onAddServer: () => void = () => {};
  onOpenFile: () => void = () => {};

  @Builder
  noContent() {}

  build() {
    Column() {
      if (this.collapsed && !this.hasLocation) {
        Row() {
          SymbolButton({ symbol: $r('sys.symbol.line_3_horizontal'), label: '显示侧栏', selected: false,
            onTap: () => { this.onShowSidebar(); } })
        }
        .width('100%')
        .padding({ left: Tokens.space3, top: this.topInset + Tokens.space2 })
        .transition(TransitionEffect.OPACITY.animation({ duration: Motion.fadeFast, curve: Curve.EaseOut })
          .combine(TransitionEffect.scale({ x: 0.9, y: 0.9 }).animation({ curve: Motion.springPanel })))
      }
      if (this.hasLocation) {
        Column() {
          this.folder()
        }
        .layoutWeight(1)
      } else if (this.started) {
        Column() {
          EmptyState({ symbol: $r('sys.symbol.folder_fill'), title: '添加一个视频文件夹开始使用', actionLabel: '添加文件夹',
            secondaryLabel: '添加服务器', onAction: () => { this.onAddFolder(); },
            onSecondary: () => { this.onAddServer(); } })
          if (this.collapsed) {
            Button('或打开单个文件', { type: ButtonType.Normal }).height(Tokens.touchMin).margin({ top: Tokens.space2 })
              .attributeModifier(new TouchFeedback(this.getUIContext()))
              .fontSize(Tokens.fontBody).fontColor(Tokens.accent).backgroundColor(Color.Transparent)
              .onClick(() => { this.onOpenFile(); })
          }
        }
        .layoutWeight(1).justifyContent(FlexAlign.Center)
      } else {
        Column() {
          LoadingProgress().width(28).height(28).color(Tokens.textSecondary).accessibilityText('正在加载')
        }
        .width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
      }
    }
    .width('100%').height('100%')
    .padding({ left: this.collapsed ? 0 : Tokens.sidebarWidth + 2 * Tokens.sidebarInset })
    .animation({ curve: Motion.springPanel })
  }
}
