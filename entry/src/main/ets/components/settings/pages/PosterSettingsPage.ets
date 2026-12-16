import { LengthMetrics } from '@kit.ArkUI';
import { DEFAULT_TMDB_API_BASE, DEFAULT_TMDB_IMAGE_BASE } from '../../../media/TmdbModel';
import { Tokens } from '../../../theme/Tokens';
import { ListRow, SelectRow, SettingsChoice, SwitchRow, settingsGroupHeader } from '../rows/NativeSettingsRows';

const POSTER_LANG_LABELS: string[] = ['中文优先', '英文'];
const POSTER_BACKDROP_LABELS: string[] = ['剧照优先', '海报背景'];

@Component
export struct PosterSettingsPage {
  @Link posterWall: boolean;
  @Link posterLangIndex: number;
  @Link posterBackdropIndex: number;
  @Prop tmdbApiBaseUrl: string = DEFAULT_TMDB_API_BASE;
  @Prop tmdbImageBaseUrl: string = DEFAULT_TMDB_IMAGE_BASE;
  @Prop tmdbKeySet: boolean = false;
  @Prop tmdbTestStatus: string = '';
  @Prop topClearance: number = 72;
  @Prop bottomClearance: number = 20;
  onChoice: (choice: SettingsChoice) => void = () => {};
  displayHost: (url: string) => string = (url: string): string => url;
  openKeyDialog: () => void = () => {};
  openApiUrlDialog: () => void = () => {};
  openImageUrlDialog: () => void = () => {};
  testTmdbConnection: () => void = () => {};

  build() {
    List({ space: 0 }) {
      settingsGroupHeader('显示')
      ListItemGroup() {
        ListItem() { SwitchRow({ title: '启用海报墙', on: this.posterWall }) }
        if (this.posterWall) {
          ListItem() { SelectRow({ title: '海报语言', options: POSTER_LANG_LABELS, selectedIndex: this.posterLangIndex, onChoice: this.onChoice }) }
          ListItem() { SelectRow({ title: '详情页背景', options: POSTER_BACKDROP_LABELS, selectedIndex: this.posterBackdropIndex, onChoice: this.onChoice }) }
        }
      }.divider({ strokeWidth: 1, color: Tokens.separator, startMargin: 16, endMargin: 16 })
      .borderRadius(20).backgroundColor(Tokens.card).clip(true)
      ListItem() {
        Text('本地目录与 WebDAV / SMB / FTP 开启海报墙后需配置 TMDB 凭据；Jellyfin / Emby 媒体服务器直接复用服务器自带海报，无需额外配置。')
          .fontSize(Tokens.fontCaption)
          .fontColor(Tokens.textSecondary)
          .width('100%')
          .padding({ left: 16, right: 16, top: 10 })
      }
      if (this.posterWall) {
        settingsGroupHeader('TMDB 连接')
        ListItemGroup() {
          ListItem() { ListRow({ title: 'API Key', trailing: this.tmdbKeySet ? '已设置' : '未设置', chevron: true, onTap: (): void => { this.openKeyDialog(); } }) }
          ListItem() { ListRow({ title: 'API 地址', trailing: this.displayHost(this.tmdbApiBaseUrl), chevron: true, onTap: (): void => { this.openApiUrlDialog(); } }) }
          ListItem() { ListRow({ title: '图片地址', trailing: this.displayHost(this.tmdbImageBaseUrl), chevron: true, onTap: (): void => { this.openImageUrlDialog(); } }) }
          ListItem() { ListRow({ title: '测试连接', trailing: this.tmdbTestStatus === '' ? '点击测试' : this.tmdbTestStatus, action: true, onTap: (): void => { void this.testTmdbConnection(); } }) }
        }.divider({ strokeWidth: 1, color: Tokens.separator, startMargin: 16, endMargin: 16 })
        .borderRadius(20).backgroundColor(Tokens.card).clip(true)
        ListItem() {
          Column({ space: 6 }) {
            if (!this.tmdbKeySet) {
              Text('尚未配置凭据：点上方「API Key」可查看免费申请步骤并一键复制申请网址。')
                .fontSize(Tokens.fontCaption)
                .fontColor(Tokens.accent)
            }
            Text('识别与评分会把解析出的剧名或公开编号发送给 TMDB、IMDb、Bangumi、AniList 和 Wikidata。')
              .fontSize(Tokens.fontCaption)
              .fontColor(Tokens.textSecondary)
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .padding({ left: 16, right: 16, top: 10 })
        }
      }
    }.width('100%').height('100%').padding({ left: 16, right: 16 }).contentStartOffset(this.topClearance).contentEndOffset(this.bottomClearance).scrollBar(BarState.Off).fadingEdge(true, { fadingEdgeLength: LengthMetrics.vp(24) })
  }
}
