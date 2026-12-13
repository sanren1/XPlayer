import { badgeDotColor } from '../data/MediaInfoModel';
import { Tokens } from '../theme/Tokens';

/** Text-only glass capsule with a coloured status dot (no logos, no certification claim). */
@Component
export struct FormatBadge {
  @Prop tag: string = '';
  @Prop onLight: boolean = false;

  build() {
    Row() {
      Circle({ width: 6, height: 6 }).fill(badgeDotColor(this.tag))
      Text(this.tag)
        .fontSize(11)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.onLight ? Tokens.text : Color.White)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .margin({ left: 5 })
    }
    .padding({ left: 7, right: 7, top: 4, bottom: 4 })
    .borderRadius(5)
    .backgroundColor(this.onLight ? Tokens.accentSoft : '#9E0A0C10')
    .borderWidth(this.onLight ? 0 : 0.5)
    .borderColor(this.onLight ? Color.Transparent : '#38FFFFFF')
  }
}
