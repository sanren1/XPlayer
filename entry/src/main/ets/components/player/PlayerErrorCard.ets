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
  @Prop canSwitchVodRoute: boolean = false;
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
  onSwitchVodRoute: () => void = () => {};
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

  private primaryAction(): string {
    if (this.historyRouteError) return 'history';
    if (this.canRetryWithMpv) return 'mpv';
    if (this.canSwitchVodRoute) return 'vod-route';
    if (this.canFallbackOriginal) return 'fallback-original';
    if (this.canRetryWithAvPlayer) return 'avplayer';
    if (this.canRetry) return 'retry';
    return '';
  }

  private actionBgColor(action: string): ResourceColor {
    return this.primaryAction() === action ? Tokens.accentFill : '#29FFFFFF';
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column() {
        GlassSurface({ radius: Tokens.radiusXL, darkGlass: true }) {
          Column({ space: Tokens.space3 }) {
            Row({ space: Tokens.space2 }) {
              SymbolGlyph($r('sys.symbol.exclamationmark_triangle_fill'))
                .fontSize(20)
                .fontColor(['#FBBF24'])
              Text('播放遇到问题')
                .fontSize(Tokens.fontHeadline)
                .fontWeight(FontWeight.Medium)
                .fontColor(Color.White)
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)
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
                  Text(this.technicalDetail)
                    .fontSize(Tokens.fontCaption)
                    .fontColor('#99FFFFFF')
                    .width('100%')
                    .padding(10)
                    .backgroundColor('#14FFFFFF')
                    .borderRadius(Tokens.radiusM)
                }
              }.width('100%')
            }
            Flex({
              wrap: FlexWrap.Wrap,
              justifyContent: FlexAlign.End,
              space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) }
            }) {
              if (this.historyRouteError) {
                ImmersivePressSurface({
                  bgColor: this.actionBgColor('history'),
                  fixedHeight: 40,
                  minHeight: 40,
                  radius: 20,
                  isEnabled: !this.historyReselecting,
                  a11yLabel: this.hasResume ? '重新选择视频并恢复进度' : '重新选择视频',
                  onTap: (): void => this.onReselectHistory()
                }) {
                  Text(this.hasResume ? '重新选择视频并恢复进度' : '重新选择视频')
                    .fontSize(Tokens.fontBody).fontWeight(FontWeight.Medium).fontColor(Color.White)
                    .padding({ left: 14, right: 14 })
                }
              }
              if (this.canSwitchVodRoute) {
                ImmersivePressSurface({
                  bgColor: this.actionBgColor('vod-route'),
                  fixedHeight: 40,
                  minHeight: 40,
                  radius: 20,
                  a11yLabel: '切换下一线路',
                  onTap: (): void => this.onSwitchVodRoute()
                }) {
                  Text('切换下一线路').fontSize(Tokens.fontBody).fontWeight(FontWeight.Medium).fontColor(Color.White)
                    .padding({ left: 14, right: 14 })
                }
              }
              if (this.canRetryWithMpv) {
                ImmersivePressSurface({
                  bgColor: this.actionBgColor('mpv'),
                  fixedHeight: 40,
                  minHeight: 40,
                  radius: 20,
                  a11yLabel: '用 MPV 重试',
                  onTap: (): void => this.onRetryMpv()
                }) {
                  Text('用 MPV 重试').fontSize(Tokens.fontBody).fontWeight(FontWeight.Medium).fontColor(Color.White)
                    .padding({ left: 14, right: 14 })
                }
              }
              if (this.canFallbackOriginal) {
                ImmersivePressSurface({
                  bgColor: this.actionBgColor('fallback-original'),
                  fixedHeight: 40,
                  minHeight: 40,
                  radius: 20,
                  a11yLabel: '切回原画',
                  onTap: (): void => this.onFallbackOriginal()
                }) {
                  Text('切回原画').fontSize(Tokens.fontBody).fontWeight(FontWeight.Medium).fontColor(Color.White)
                    .padding({ left: 14, right: 14 })
                }
              }
              if (this.canRetryWithAvPlayer) {
                ImmersivePressSurface({
                  bgColor: this.actionBgColor('avplayer'),
                  fixedHeight: 40,
                  minHeight: 40,
                  radius: 20,
                  a11yLabel: '用 AVPlayer 重试',
                  onTap: (): void => this.onRetryAvPlayer()
                }) {
                  Text('用 AVPlayer 重试').fontSize(Tokens.fontBody).fontWeight(FontWeight.Medium).fontColor(Color.White)
                    .padding({ left: 14, right: 14 })
                }
              }
              if (this.canTryTranscode) {
                ImmersivePressSurface({
                  bgColor: '#29FFFFFF',
                  fixedHeight: 40,
                  minHeight: 40,
                  radius: 20,
                  a11yLabel: '服务端转码（720p）',
                  onTap: (): void => this.onTryTranscode()
                }) {
                  Text('服务端转码（720p）').fontSize(Tokens.fontBody).fontWeight(FontWeight.Medium).fontColor(Color.White)
                    .padding({ left: 14, right: 14 })
                }
              }
              if (this.canRetry) {
                ImmersivePressSurface({
                  bgColor: this.actionBgColor('retry'),
                  fixedHeight: 40,
                  minHeight: 40,
                  radius: 20,
                  a11yLabel: '重试',
                  onTap: (): void => this.onRetry()
                }) {
                  Text('重试').fontSize(Tokens.fontBody).fontWeight(FontWeight.Medium).fontColor(Color.White)
                    .padding({ left: 14, right: 14 })
                }
              }
              ImmersivePressSurface({
                bgColor: '#1AFFFFFF',
                fixedHeight: 40,
                minHeight: 40,
                radius: 20,
                a11yLabel: '返回',
                onTap: (): void => this.onBack()
              }) {
                Text('返回').fontSize(Tokens.fontBody).fontColor('#D9FFFFFF')
                  .padding({ left: 14, right: 14 })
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
      .constraintSize({ maxWidth: 436 })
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
