import { bundleManager } from '@kit.AbilityKit';
import { LengthMetrics } from '@kit.ArkUI';
import { Tokens } from '../../../theme/Tokens';
import { ControlledSwitchRow, ListRow, settingsGroupHeader } from '../rows/NativeSettingsRows';

@Component
export struct AboutSettingsPage {
  @Prop subsection: string = '';
  @Prop topClearance: number = 72;
  @Prop bottomClearance: number = 20;
  @Prop autoCheckUpdate: boolean = true;
  @Prop updateChecking: boolean = false;
  @Prop updateStatusText: string = '';
  @State private versionName: string = '1.2.2';
  onSection: (section: string) => void = () => {};
  onCheckUpdate: () => void = () => {};
  onAutoCheckUpdateChange: (enabled: boolean) => void = () => {};
  onOpenHomepage: () => void = () => {};

  aboutToAppear(): void {
    if (this.subsection === '') void this.loadVersion();
  }

  private async loadVersion(): Promise<void> {
    try {
      const info: bundleManager.BundleInfo =
        await bundleManager.getBundleInfoForSelf(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
      if (info.versionName !== '') this.versionName = info.versionName;
    } catch (_) {
      this.versionName = '1.2.2';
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

        settingsGroupHeader('数据与致谢')
        ListItemGroup() {
          ListItem() {
            ListRow({
              title: 'XIU2/TrackersListCollection',
              detail: '默认 BT Tracker 列表来源 · github.com/XIU2/TrackersListCollection',
              trailing: 'GPL-3.0',
              interactive: false
            })
          }
          ListItem() {
            ListRow({
              title: 'XPlayer-Sources',
              detail: 'XPlayer 规范化 RSS 订阅源清单 · github.com/sanren1/XPlayer-Sources',
              trailing: 'MIT',
              interactive: false
            })
          }
        }.divider({ strokeWidth: 1, color: Tokens.separator, startMargin: 16, endMargin: 16 })
        .borderRadius(20).backgroundColor(Tokens.card).clip(true)
      } else {
        settingsGroupHeader('关于')
        ListItemGroup() {
          ListItem() { ListRow({ title: '版本', trailing: this.versionName, interactive: false }) }
          ListItem() {
            ListRow({
              title: '检查更新',
              trailing: this.updateChecking ? '检查中…' : this.updateStatusText,
              action: true,
              isEnabled: !this.updateChecking,
              onTap: (): void => this.onCheckUpdate()
            })
          }
          ListItem() {
            ControlledSwitchRow({
              title: '自动检查更新',
              detail: '启动时自动检查 GitHub 新版本',
              on: this.autoCheckUpdate,
              onToggle: (value: boolean): void => this.onAutoCheckUpdateChange(value)
            })
          }
          ListItem() { ListRow({ title: '开源主页', trailing: 'GitHub', chevron: true, onTap: (): void => this.onOpenHomepage() }) }
          ListItem() { ListRow({ title: '许可证', trailing: 'GPL-3.0', interactive: false }) }
          ListItem() { ListRow({ title: '开源组件与致谢', chevron: true, onTap: (): void => this.onSection('licenses') }) }
        }.divider({ strokeWidth: 1, color: Tokens.separator, startMargin: 16, endMargin: 16 })
        .borderRadius(20).backgroundColor(Tokens.card).clip(true)
      }
    }.width('100%').height('100%').padding({ left: 16, right: 16 }).contentStartOffset(this.topClearance).contentEndOffset(this.bottomClearance).scrollBar(BarState.Off).fadingEdge(true, { fadingEdgeLength: LengthMetrics.vp(24) })
  }
}
