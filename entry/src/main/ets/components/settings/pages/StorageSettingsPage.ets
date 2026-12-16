import { LengthMetrics, promptAction } from '@kit.ArkUI';
import pasteboard from '@ohos.pasteboard';
import { Tokens } from '../../../theme/Tokens';
import { ListRow, settingsGroupHeader } from '../rows/NativeSettingsRows';

@Component
export struct StorageSettingsPage {
  @Prop thumbCacheText: string = '';
  @Prop posterCacheText: string = '';
  @Prop btCacheText: string = '';
  @Prop correlationId: string = '';
  @Prop topClearance: number = 72;
  @Prop bottomClearance: number = 20;
  confirmClearThumbnails: () => void = () => {};
  confirmClearPosters: () => void = () => {};
  confirmClearBtCache: () => void = () => {};
  confirmClearAllCaches: () => void = () => {};
  confirmClearHistory: () => void = () => {};
  confirmClearFolderMemory: () => void = () => {};
  confirmClearPosterMatches: () => void = () => {};
  confirmClearDiagnostics: () => void = () => {};
  confirmResetDefaults: () => void = () => {};

  private async copyCorrelationId(): Promise<void> {
    try {
      await pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, this.correlationId));
      promptAction.showToast({ message: '已复制关联码' });
    } catch (_) {
      promptAction.showToast({ message: '复制失败，请重试' });
    }
  }

  build() {
    List({ space: 0 }) {
      settingsGroupHeader('可再生缓存')
      ListItemGroup() {
        ListItem() { ListRow({ title: '缩略图缓存', trailing: this.thumbCacheText, action: true, onTap: () => this.confirmClearThumbnails() }) }
        ListItem() { ListRow({ title: '海报与媒体库索引缓存', trailing: this.posterCacheText, action: true, onTap: () => this.confirmClearPosters() }) }
        ListItem() { ListRow({ title: 'BT 在线缓冲', trailing: this.btCacheText, action: true, onTap: () => this.confirmClearBtCache() }) }
        ListItem() {
          ListRow({
            title: '清理全部缓存',
            detail: '清理缩略图、海报索引与 BT 缓冲，保留播放记录与个人匹配',
            action: true,
            onTap: () => this.confirmClearAllCaches()
          })
        }
      }.divider({ strokeWidth: 1, color: Tokens.separator, startMargin: 16, endMargin: 16 })
      .borderRadius(20).backgroundColor(Tokens.card).clip(true)

      settingsGroupHeader('个人数据')
      ListItemGroup() {
        ListItem() { ListRow({ title: '清除播放记录', detail: '清空本地与网络续播历史', action: true, danger: true, onTap: () => this.confirmClearHistory() }) }
        ListItem() { ListRow({ title: '清除文件夹记忆', detail: '重置各文件夹记住的音轨、字幕与片头片尾设置', action: true, danger: true, onTap: () => this.confirmClearFolderMemory() }) }
        ListItem() { ListRow({ title: '清除手动海报匹配', detail: '重置手动重新匹配过的影视识别结果', action: true, danger: true, onTap: () => this.confirmClearPosterMatches() }) }
      }.divider({ strokeWidth: 1, color: Tokens.separator, startMargin: 16, endMargin: 16 })
      .borderRadius(20).backgroundColor(Tokens.card).clip(true)

      settingsGroupHeader('诊断与恢复')
      ListItemGroup() {
        ListItem() {
          ListRow({
            title: '当前关联码',
            trailing: this.correlationId,
            action: true,
            isEnabled: this.correlationId !== '',
            onTap: (): void => { void this.copyCorrelationId(); }
          })
        }
        ListItem() { ListRow({ title: '清空诊断', action: true, onTap: () => this.confirmClearDiagnostics() }) }
        ListItem() { ListRow({ title: '恢复默认设置', action: true, danger: true, onTap: () => this.confirmResetDefaults() }) }
      }.divider({ strokeWidth: 1, color: Tokens.separator, startMargin: 16, endMargin: 16 })
      .borderRadius(20).backgroundColor(Tokens.card).clip(true)
    }.width('100%').height('100%').padding({ left: 16, right: 16 }).contentStartOffset(this.topClearance).contentEndOffset(this.bottomClearance).scrollBar(BarState.Off).fadingEdge(true, { fadingEdgeLength: LengthMetrics.vp(24) })
  }
}
