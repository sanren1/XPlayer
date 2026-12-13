import { bundleManager } from '@kit.AbilityKit';
import { promptAction } from '@kit.ArkUI';
import pasteboard from '@ohos.pasteboard';
import { Tokens } from '../../../theme/Tokens';
import { ListRow, settingsGroupHeader } from '../rows/NativeSettingsRows';

@Component
export struct StorageSettingsPage {
  @Prop posterCacheText: string = '';
  @Prop btCacheText: string = '';
  @Prop correlationId: string = '';
  @Prop subsection: string = '';
  @Prop bottomClearance: number = 20;
  @State private versionName: string = '1.0.1';
  onSection: (section: string) => void = () => {};
  confirmClearHistory: () => void = () => {};
  confirmClearPosters: () => void = () => {};
  confirmClearBtCache: () => void = () => {};
  confirmClearFolderMemory: () => void = () => {};
  confirmClearThumbnails: () => void = () => {};
  confirmClearDiagnostics: () => void = () => {};
  confirmResetDefaults: () => void = () => {};

  aboutToAppear(): void {
    if (this.subsection === '') void this.loadVersion();
  }

  private async loadVersion(): Promise<void> {
    try {
      const info: bundleManager.BundleInfo =
        await bundleManager.getBundleInfoForSelf(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
      if (info.versionName !== '') this.versionName = info.versionName;
    } catch (_) {
      this.versionName = '1.0.1';
    }
  }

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
      if (this.subsection === 'licenses') {
        settingsGroupHeader('开源组件')
        ListItemGroup() {
          ListItem() { ListRow({ title: '@mpv-ohos/mpv-arkts', trailing: 'MIT', interactive: false }) }
          ListItem() { ListRow({ title: 'mpv / FFmpeg / libplacebo', detail: 'LGPL-3.0+ / LGPL-2.1+', interactive: false }) }
          ListItem() { ListRow({ title: 'libsmb2', trailing: 'LGPL-2.1', interactive: false }) }
          ListItem() { ListRow({ title: 'libtorrent', trailing: 'BSD-3-Clause', interactive: false }) }
        }.divider({ strokeWidth: 1, color: Tokens.separator, startMargin: 16, endMargin: 16 })
        .borderRadius(20).backgroundColor(Tokens.card).clip(true)
      } else {
        settingsGroupHeader('数据与缓存')
        ListItemGroup() {
          ListItem() { ListRow({ title: '清除播放记录', action: true, danger: true, onTap: () => this.confirmClearHistory() }) }
          ListItem() { ListRow({ title: '清除缩略图缓存', action: true, onTap: () => this.confirmClearThumbnails() }) }
          ListItem() { ListRow({ title: '清除海报缓存', trailing: this.posterCacheText, action: true, onTap: () => this.confirmClearPosters() }) }
          ListItem() { ListRow({ title: '清除 BT 在线缓冲', trailing: this.btCacheText, action: true, onTap: () => this.confirmClearBtCache() }) }
          ListItem() { ListRow({ title: '清除文件夹记忆', action: true, danger: true, onTap: () => this.confirmClearFolderMemory() }) }
        }.divider({ strokeWidth: 1, color: Tokens.separator, startMargin: 16, endMargin: 16 })
        .borderRadius(20).backgroundColor(Tokens.card).clip(true)

        settingsGroupHeader('诊断与恢复')
        ListItemGroup() {
          ListItem() { ListRow({ title: '当前关联码', trailing: this.correlationId, action: true, isEnabled: this.correlationId !== '',
            onTap: (): void => { void this.copyCorrelationId(); } }) }
          ListItem() { ListRow({ title: '清空诊断', action: true, onTap: () => this.confirmClearDiagnostics() }) }
          ListItem() { ListRow({ title: '恢复默认设置', action: true, danger: true, onTap: () => this.confirmResetDefaults() }) }
        }.divider({ strokeWidth: 1, color: Tokens.separator, startMargin: 16, endMargin: 16 })
        .borderRadius(20).backgroundColor(Tokens.card).clip(true)

        settingsGroupHeader('关于')
        ListItemGroup() {
          ListItem() { ListRow({ title: '版本', trailing: this.versionName, interactive: false }) }
          ListItem() { ListRow({ title: '许可证', trailing: 'GPL-3.0', interactive: false }) }
          ListItem() { ListRow({ title: '开源组件', chevron: true, onTap: (): void => this.onSection('licenses') }) }
        }.divider({ strokeWidth: 1, color: Tokens.separator, startMargin: 16, endMargin: 16 })
        .borderRadius(20).backgroundColor(Tokens.card).clip(true)
      }
    }.width('100%').height('100%').padding({ left: 16, right: 16 }).contentEndOffset(this.bottomClearance).scrollBar(BarState.Off)
  }
}
