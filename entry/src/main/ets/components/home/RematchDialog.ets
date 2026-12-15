import { TouchFeedback } from '../TouchFeedback';
import { fileUri } from '@kit.CoreFileKit';
import { TmdbCandidate } from '../../media/TmdbModel';
import { Tokens } from '../../theme/Tokens';
import { GroupCard, RowDivider } from '../GroupCard';
import { SheetDialog } from '../SheetDialog';

@Component
struct CandidateRow {
  candidate: TmdbCandidate = { id: 0, kind: 'tv', title: '', posterPath: '/' };
  thumb: (imagePath: string) => Promise<string | undefined> = (): Promise<string | undefined> => Promise.resolve(undefined);
  onPick: () => void = () => {};
  @State private file: string | undefined = undefined;
  private gone: boolean = false;

  aboutToAppear(): void {
    this.thumb(this.candidate.posterPath).then((path: string | undefined): void => {
      if (!this.gone) this.file = path;
    }).catch((): void => {});
  }

  aboutToDisappear(): void {
    this.gone = true;
  }

  build() {
    Row({ space: Tokens.space3 }) {
      if (this.file !== undefined) {
        Image(fileUri.getUriFromPath(this.file)).sourceSize({ width: 154, height: 231 })
          .width(40).height(60).objectFit(ImageFit.Cover).borderRadius(Tokens.radiusS).draggable(false)
      } else {
        Column().width(40).height(60).borderRadius(Tokens.radiusS).backgroundColor(Tokens.accentSoft)
      }
      Column({ space: Tokens.space1 }) {
        Text(this.candidate.title).fontSize(Tokens.fontBody).fontColor(Tokens.text).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(`${this.candidate.year ?? ''} ${this.candidate.kind === 'tv' ? '剧集' : '电影'}`.trim())
          .fontSize(Tokens.fontCaption).fontColor(Tokens.textSecondary)
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
    }
    .width('100%').constraintSize({ minHeight: Tokens.touchMin }).padding({ left: Tokens.space4, right: Tokens.space4, top: Tokens.space2, bottom: Tokens.space2 })
    .attributeModifier(new TouchFeedback(this.getUIContext()))
    .onClick(() => this.onPick())
  }
}

@CustomDialog
export struct RematchDialog {
  controller: CustomDialogController = new CustomDialogController({ builder: undefined });
  query: string = '';
  year: string = '';
  @State private text: string = '';
  @State private yearText: string = '';
  @State private loading: boolean = false;
  @State private searchFailed: boolean = false;
  @State private results: Array<TmdbCandidate> | undefined = undefined;
  private closed: boolean = false;
  private searchId: number = 0;
  search: (query: string, year: number | undefined) => Promise<Array<TmdbCandidate>> =
    (): Promise<Array<TmdbCandidate>> => Promise.resolve([]);
  thumb: (imagePath: string) => Promise<string | undefined> = (): Promise<string | undefined> => Promise.resolve(undefined);
  onPick: (candidate: TmdbCandidate) => void = () => {};
  onNone: () => void = () => {};

  aboutToAppear(): void {
    this.text = this.query;
    this.yearText = this.year;
    if (this.text.trim().length > 0) this.runSearch();
  }

  aboutToDisappear(): void {
    this.closed = true; // a search that finishes later must not touch this dialog
  }

  private runSearch(): void {
    if (this.text.trim().length === 0) return;
    const year: number = Number(this.yearText);
    const id: number = ++this.searchId;
    this.loading = true;
    this.searchFailed = false;
    this.results = undefined;
    this.search(this.text.trim(), this.yearText.length === 4 && Number.isInteger(year) ? year : undefined).then((found: Array<TmdbCandidate>): void => {
      if (this.closed || id !== this.searchId) return;
      this.results = found;
      this.loading = false;
    }).catch((): void => {
      if (this.closed || id !== this.searchId) return;
      this.searchFailed = true;
      this.results = undefined;
      this.loading = false;
    });
  }

  build() {
    SheetDialog({
      title: '重新匹配',
      primaryLabel: '搜索',
      primaryEnabled: this.text.trim().length > 0 && !this.loading,
      onClose: (): void => this.controller?.close(),
      onPrimary: (): void => this.runSearch()
    }) {
      Column({ space: Tokens.space2 }) {
        GroupCard() {
          TextInput({ placeholder: '片名或剧名', text: this.text })
            .attributeModifier(new TouchFeedback(this.getUIContext()))
            .maxLength(100)
            .height(Tokens.touchMin)
            .fontColor(Tokens.text)
            .placeholderColor(Tokens.textSecondary)
            .backgroundColor(Color.Transparent)
            .enterKeyType(EnterKeyType.Search)
            .onChange((value: string) => { this.text = value; })
            .onSubmit(() => { if (!this.loading) this.runSearch(); })
          RowDivider()
          TextInput({ placeholder: '年份', text: this.yearText })
            .attributeModifier(new TouchFeedback(this.getUIContext()))
            .type(InputType.Number)
            .maxLength(4)
            .height(Tokens.touchMin)
            .fontColor(Tokens.text)
            .placeholderColor(Tokens.textSecondary)
            .backgroundColor(Color.Transparent)
            .enterKeyType(EnterKeyType.Search)
            .onChange((value: string) => { this.yearText = value; })
            .onSubmit(() => { if (!this.loading) this.runSearch(); })
        }
        if (this.loading) {
          LoadingProgress().width(32).height(32).color(Tokens.accent).margin({ top: Tokens.space2, bottom: Tokens.space2 }).alignSelf(ItemAlign.Center)
        } else if (this.searchFailed) {
          Row({ space: Tokens.space2 }) {
            Text('搜索失败，请检查网络或配置').fontSize(Tokens.fontBody).fontColor(Tokens.danger).layoutWeight(1)
            Button('重试').height(Tokens.touchMin).fontSize(Tokens.fontBody).fontColor(Tokens.accent)
              .attributeModifier(new TouchFeedback(this.getUIContext()))
              .backgroundColor(Tokens.accentSoft).onClick(() => this.runSearch())
          }.width('100%').padding({ left: Tokens.space4, right: Tokens.space2 })
        } else if (this.results !== undefined && this.results.length === 0) {
          Text('没有找到').fontSize(Tokens.fontBody).fontColor(Tokens.textSecondary)
            .height(Tokens.touchMin).padding({ left: Tokens.space4 })
        } else if (this.results !== undefined) {
          Scroll() {
            Column() {
              ForEach(this.results, (item: TmdbCandidate, index: number) => {
                if (index > 0) RowDivider()
                CandidateRow({
                  candidate: item,
                  thumb: this.thumb,
                  onPick: (): void => {
                    if (this.closed) return;
                    this.onPick(item);
                    this.controller?.close();
                  }
                })
              }, (item: TmdbCandidate): string => `${item.kind}|${item.id}`)
            }.width('100%')
          }.constraintSize({ maxHeight: 360 }).width('100%').scrollBar(BarState.Off)
        }
        Button('不显示海报')
          .attributeModifier(new TouchFeedback(this.getUIContext()))
          .width('100%').height(Tokens.touchMin)
          .fontSize(Tokens.fontBody).fontColor(Tokens.danger)
          .backgroundColor(Color.Transparent)
          .onClick(() => { this.onNone(); this.controller?.close(); })
      }.width('100%').alignItems(HorizontalAlign.Start)
    }
  }
}
