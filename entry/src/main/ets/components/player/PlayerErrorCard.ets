import { TouchFeedback } from '../TouchFeedback';
import { LengthMetrics } from '@kit.ArkUI';
import { pasteboard } from '@kit.BasicServicesKit';
import { Motion } from '../../theme/Motion';
import { Tokens } from '../../theme/Tokens';
import { GlassSurface, ImmersivePressSurface } from '../GlassSurface';

@Component
export struct PlayerErrorCard {
  @Prop summary: string = '';
  @Prop canRetry: boolean = false;
  @Prop canRetryWithMpv: boolean = false;
  @Prop canRetryWithAvPlayer: boolean = false;
  @Prop canTryTranscode: boolean = false;
  @Prop canFallbackOriginal: boolean = false;
  @Prop technicalDetail: string = '';
  @Prop historyRouteError: boolean = false;
  @Prop historyReselecting: boolean = false;
  @Prop hasResume: boolean = false;
  @State private detailExpanded: boolean = false;
  onRetry: () => void = () => {};
  onRetryMpv: () => void = () => {};
  onRetryAvPlayer: () => void = () => {};
  onTryTranscode: () => void = () => {};
  onFallbackOriginal: () => void = () => {};
  onReselectHistory: () => void = () => {};
  onBack: () => void = () => {};

  private async copyDetail(): Promise<void> {
    if (this.technicalDetail.length === 0) return;
    try {
      const data: pasteboard.PasteData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, this.technicalDetail);
      data.getProperty().shareOption = pasteboard.ShareOption.LOCALDEVICE;
      await pasteboard.getSystemPasteboard().setData(data);
      this.getUIContext().getPromptAction().showToast({ message: '已复制诊断信息' });
    } catch (_) {}
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column() {
        GlassSurface({ radius: Tokens.radiusXL, darkGlass: true }) {
          Column({ space: Tokens.space3 }) {
            Text('播放遇到问题')
              .fontSize(Tokens.fontHeadline)
              .fontWeight(FontWeight.Medium)
              .fontColor(Color.White)
              .width('100%')
            Text(this.summary)
              .fontSize(Tokens.fontBody)
              .fontColor('#CCFFFFFF')
              .width('100%')
            if (this.technicalDetail.length > 0) {
              Column({ space: Tokens.space2 }) {
                Row({ space: Tokens.space2 }) {
                  Text(this.detailExpanded ? '收起技术详情' : '技术详情')
                    .fontSize(Tokens.fontCaption).fontColor(Tokens.accent)
                    .attributeModifier(new TouchFeedback(this.getUIContext()))
                    .onClick((): void => { this.detailExpanded = !this.detailExpanded; })
                  if (this.detailExpanded) {
                    Text('复制').fontSize(Tokens.fontCaption).fontColor('#CCFFFFFF')
                      .attributeModifier(new TouchFeedback(this.getUIContext()))
                      .onClick((): void => { void this.copyDetail(); })
                  }
                }.width('100%')
                if (this.detailExpanded) {
                  Text(this.technicalDetail).fontSize(Tokens.fontCaption).fontColor('#99FFFFFF').width('100%')
                }
              }.width('100%')
            }
            Flex({
              wrap: FlexWrap.Wrap,
              justifyContent: FlexAlign.End,
              space: { main: LengthMetrics.vp(Tokens.space3), cross: LengthMetrics.vp(Tokens.space2) }
            }) {
              if (this.canRetryWithMpv) {
                ImmersivePressSurface({
                  bgColor: Tokens.accentFill,
                  radius: Tokens.touchMin / 2,
                  a11yLabel: '用 MPV 重试',
                  onTap: (): void => this.onRetryMpv()
                }) {
                  Text('用 MPV 重试').fontSize(Tokens.fontBody).fontWeight(FontWeight.Medium).fontColor(Color.White)
                    .padding({ left: Tokens.space5, right: Tokens.space5 })
                }
              }
              if (this.canRetryWithAvPlayer) {
                ImmersivePressSurface({
                  bgColor: Tokens.accentFill,
                  radius: Tokens.touchMin / 2,
                  a11yLabel: '用 AVPlayer 重试',
                  onTap: (): void => this.onRetryAvPlayer()
                }) {
                  Text('用 AVPlayer 重试').fontSize(Tokens.fontBody).fontWeight(FontWeight.Medium).fontColor(Color.White)
                    .padding({ left: Tokens.space5, right: Tokens.space5 })
                }
              }
              if (this.canTryTranscode) {
                ImmersivePressSurface({
                  bgColor: '#33FFFFFF',
                  radius: Tokens.touchMin / 2,
                  a11yLabel: '服务端转码（720p）',
                  onTap: (): void => this.onTryTranscode()
                }) {
                  Text('服务端转码（720p）').fontSize(Tokens.fontBody).fontWeight(FontWeight.Medium).fontColor(Color.White)
                    .padding({ left: Tokens.space5, right: Tokens.space5 })
                }
              }
              if (this.canFallbackOriginal) {
                ImmersivePressSurface({
                  bgColor: Tokens.accentFill,
                  radius: Tokens.touchMin / 2,
                  a11yLabel: '切回原画',
                  onTap: (): void => this.onFallbackOriginal()
                }) {
                  Text('切回原画').fontSize(Tokens.fontBody).fontWeight(FontWeight.Medium).fontColor(Color.White)
                    .padding({ left: Tokens.space5, right: Tokens.space5 })
                }
              }
              if (this.canRetry) {
                ImmersivePressSurface({
                  bgColor: this.canRetryWithMpv ? '#33FFFFFF' : Tokens.accentFill,
                  radius: Tokens.touchMin / 2,
                  a11yLabel: '重试',
                  onTap: (): void => this.onRetry()
                }) {
                  Text('重试').fontSize(Tokens.fontBody).fontWeight(FontWeight.Medium).fontColor(Color.White)
                    .padding({ left: Tokens.space5, right: Tokens.space5 })
                }
              }
              if (this.historyRouteError) {
                ImmersivePressSurface({
                  bgColor: Tokens.accentFill,
                  radius: Tokens.touchMin / 2,
                  isEnabled: !this.historyReselecting,
                  a11yLabel: this.hasResume ? '重新选择视频并恢复进度' : '重新选择视频',
                  onTap: (): void => this.onReselectHistory()
                }) {
                  Text(this.hasResume ? '重新选择视频并恢复进度' : '重新选择视频')
                    .fontSize(Tokens.fontBody).fontWeight(FontWeight.Medium).fontColor(Color.White)
                    .padding({ left: Tokens.space5, right: Tokens.space5 })
                }
              }
              ImmersivePressSurface({
                bgColor: '#33FFFFFF',
                radius: Tokens.touchMin / 2,
                a11yLabel: '返回',
                onTap: (): void => this.onBack()
              }) {
                Text('返回').fontSize(Tokens.fontBody).fontColor(Color.White)
                  .padding({ left: Tokens.space5, right: Tokens.space5 })
              }
            }
            .width('100%')
            .padding({ top: Tokens.space2 })
          }
          .width('100%')
          .padding(Tokens.space5)
        }
      }
      .width('100%')
      .constraintSize({ maxWidth: 460 })
      .padding(Tokens.space4)
      .transition(TransitionEffect.OPACITY.animation({ duration: Motion.fadeNormal, curve: Curve.EaseOut })
        .combine(TransitionEffect.scale({ x: 0.94, y: 0.94 }).animation({ curve: Motion.springPanel })))
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#99080B10')
    .transition(TransitionEffect.OPACITY.animation({ duration: Motion.fadeNormal, curve: Curve.EaseOut }))
  }
}
