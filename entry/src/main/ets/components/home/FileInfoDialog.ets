import pasteboard from '@ohos.pasteboard';
import { Motion } from '../../theme/Motion';
import { Tokens } from '../../theme/Tokens';
import { DialogCloseButton, GlassSurface } from '../GlassSurface';
import { GroupCard, RowDivider } from '../GroupCard';
import { baseName, folderOf } from '../../data/HomePageModel';
import { MediaFacts, formatDuration, formatSize, resolveColorTag } from '../../data/MediaInfoModel';

// The displayed and copied path is relative to the authorized root.
@Component
export struct FileInfoDialog {
  @StorageProp('homeTopInsetVp') private topInset: number = 0;
  @StorageProp('homeBottomInsetVp') private bottomInset: number = 0;
  @State private compactPanel: boolean = false;
  @Prop path: string = '';
  @Prop facts: MediaFacts | undefined = undefined;
  onClose: () => void = () => {};

  private format(): string {
    const name: string = baseName(this.path);
    const dot: number = name.lastIndexOf('.');
    return dot > 0 && dot < name.length - 1 ? name.substring(dot + 1).toUpperCase() : '未知';
  }

  private resolutionText(): string {
    const w: number | undefined = this.facts?.width;
    const h: number | undefined = this.facts?.height;
    return w !== undefined && h !== undefined && w > 0 && h > 0 ? `${w} × ${h}` : '未知';
  }

  @Builder
  private infoRow(label: string, value: string) {
    Row({ space: Tokens.space2 }) {
      Text(label).fontSize(Tokens.fontBody).fontColor(Tokens.textSecondary).flexShrink(0)
      Text(value).fontSize(Tokens.fontBody).fontColor(Tokens.text).layoutWeight(1).textAlign(TextAlign.End)
        .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
    }.width('100%').padding({ left: Tokens.space3, right: Tokens.space3, top: Tokens.space2, bottom: Tokens.space2 })
  }

  private async copyPath(): Promise<void> {
    const prompt = this.getUIContext().getPromptAction();
    try {
      await pasteboard.getSystemPasteboard().setData(
        pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, this.path));
      prompt.showToast({ message: '已复制路径' });
    } catch (_) {
      prompt.showToast({ message: '无法复制路径' });
    }
  }

  build() {
    Stack() {
      Column().width('100%').height('100%').backgroundColor(Tokens.scrim).onClick(() => this.onClose())
        .transition(TransitionEffect.OPACITY.animation({ duration: Motion.fadeFast }))
      Column() {
        GlassSurface({ radius: Tokens.radiusXL, dialogPanel: true }) {
          Column({ space: Tokens.space3 }) {
            Row() {
              Text('文件信息').fontSize(Tokens.fontHeadline).fontColor(Tokens.text).fontWeight(FontWeight.Bold).layoutWeight(1)
              DialogCloseButton({ a11yLabel: '关闭文件信息', onClose: (): void => this.onClose() })
            }.width('100%').flexShrink(0)
            Scroll() {
              GroupCard() {
                this.infoRow('文件名', baseName(this.path))
                RowDivider()
                this.infoRow('所在文件夹', folderOf(this.path))
                RowDivider()
                this.infoRow('格式', this.format())
                RowDivider()
                this.infoRow('分辨率', this.resolutionText())
                RowDivider()
                this.infoRow('大小', this.facts?.sizeBytes === undefined ? '未知' : formatSize(this.facts.sizeBytes))
                RowDivider()
                this.infoRow('时长', this.facts?.durationMs === undefined ? '未知' : formatDuration(this.facts.durationMs))
                if (resolveColorTag(this.facts) !== '') {
                  RowDivider()
                  this.infoRow('动态范围 / 色域', resolveColorTag(this.facts))
                }
              }
            }.width('100%').scrollBar(BarState.Off).flexShrink(1)
            Row({ space: Tokens.space2 }) {
              Button('复制路径').height(Tokens.touchMin).backgroundColor(Tokens.card).fontColor(Tokens.text)
                .onClick(() => { void this.copyPath(); })
            }.width('100%').justifyContent(FlexAlign.End).flexShrink(0)
          }
          .alignItems(HorizontalAlign.Start)
          .padding(Tokens.space5)
        }
      }
      .width('80%')
      .constraintSize({ maxWidth: 420, maxHeight: '85%' })
        .transition(TransitionEffect.OPACITY.combine(this.compactPanel
          ? TransitionEffect.move(TransitionEdge.BOTTOM) : TransitionEffect.scale({ x: 0.94, y: 0.94 }))
          .animation({ curve: Motion.springPanel }))
    }
    .width('100%')
    .height('100%')
    .padding({ top: this.topInset + Tokens.space2, bottom: this.bottomInset + Tokens.space2 })
    .onAreaChange((_old: Area, area: Area) => { this.compactPanel = Number(area.width) < Number(area.height); })
  }
}
