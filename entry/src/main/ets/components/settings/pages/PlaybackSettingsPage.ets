import { LengthMetrics } from '@kit.ArkUI';
import { Tokens } from '../../../theme/Tokens';
import { SelectRow, SettingsChoice, SwitchRow, settingsGroupHeader } from '../rows/NativeSettingsRows';
import { LONG_PRESS_SPEEDS } from '../../../data/PreferencesModel';
import { supportsBackgroundPlayback, formatSpeed, PLAYBACK_SPEEDS } from '../../../player/PlayerUiModel';
import type { DefaultEngine } from '../../../data/PreferencesModel';

const ENGINES: DefaultEngine[] = ['avplayer', 'mpv'];
const DECODE_MODE_LABELS: string[] = ['自动硬解', '强制硬解', '软件解码'];
const GPU_BACKEND_LABELS: string[] = ['OpenGL（默认）', 'Vulkan（实验）'];
const SPEED_LABELS: string[] = PLAYBACK_SPEEDS.map((r: number): string => formatSpeed(r));
const SEEK_STEP_LABELS: string[] = ['5 秒', '10 秒', '15 秒', '30 秒'];
const LONG_PRESS_LABELS: string[] = LONG_PRESS_SPEEDS.map((r: number): string => formatSpeed(r));
const NETWORK_BUFFER_LABELS: string[] = ['关闭', '16 MB', '32 MB', '64 MB'];

@Component
export struct PlaybackSettingsPage {
  @Link engineIndex: number;
  @Link decodeModeIndex: number;
  @Link mpvGpuBackendIndex: number;
  @Link remember: boolean;
  @Link autoPlayNext: boolean;
  @Link backgroundPlayback: boolean;
  @Link speedIndex: number;
  @Link seekStepIndex: number;
  @Link longPressIndex: number;
  @Link networkBufferIndex: number;
  @Link gesturesEnabled: boolean;
  @Prop topClearance: number = 72;
  @Prop bottomClearance: number = 20;
  onChoice: (choice: SettingsChoice) => void = () => {};

  build() {
    List({ space: 0 }) {
      settingsGroupHeader('引擎与播放')
      ListItemGroup() {
        ListItem() { SelectRow({ title: '默认播放引擎', options: ['AVPlayer', 'MPV'], selectedIndex: this.engineIndex, onChoice: this.onChoice }) }
        ListItem() { SelectRow({ title: 'MPV 解码方式', isEnabled: this.engineIndex === 1, options: DECODE_MODE_LABELS, selectedIndex: this.decodeModeIndex, onChoice: this.onChoice }) }
        ListItem() { SelectRow({ title: 'MPV 渲染后端', isEnabled: this.engineIndex === 1, options: GPU_BACKEND_LABELS, selectedIndex: this.mpvGpuBackendIndex, onChoice: this.onChoice }) }
        ListItem() { SelectRow({ title: '默认倍速', options: SPEED_LABELS, selectedIndex: this.speedIndex, onChoice: this.onChoice }) }
        ListItem() { SwitchRow({ title: '保存观看记录', on: this.remember }) }
        ListItem() { SwitchRow({ title: '播完自动下一集', on: this.autoPlayNext }) }
        ListItem() {
          SwitchRow({ title: '后台继续播放', on: this.backgroundPlayback,
            isEnabled: supportsBackgroundPlayback(ENGINES[this.engineIndex]) })
        }
        ListItem() { SelectRow({ title: '网络预读缓存', options: NETWORK_BUFFER_LABELS, selectedIndex: this.networkBufferIndex, onChoice: this.onChoice }) }
      }.divider({ strokeWidth: 1, color: Tokens.separator, startMargin: 16, endMargin: 16 })
      .borderRadius(20).backgroundColor(Tokens.card).clip(true)
      ListItem() {
        Text('AVPlayer 与 MPV 均支持后台继续播放；MPV 支持 ASS 字幕、多音轨、超分与补帧。')
          .fontSize(Tokens.fontCaption).fontColor(Tokens.textSecondary)
          .padding({ left: 16, right: 16, top: 8, bottom: 4 })
      }

      settingsGroupHeader('手势控制')
      ListItemGroup() {
        ListItem() { SwitchRow({ title: '启用手势控制', on: this.gesturesEnabled }) }
        if (this.gesturesEnabled) {
          ListItem() { SelectRow({ title: '双击快进 / 快退步长', options: SEEK_STEP_LABELS, selectedIndex: this.seekStepIndex, onChoice: this.onChoice }) }
          ListItem() { SelectRow({ title: '长按倍速', options: LONG_PRESS_LABELS, selectedIndex: this.longPressIndex, onChoice: this.onChoice }) }
        }
      }.divider({ strokeWidth: 1, color: Tokens.separator, startMargin: 16, endMargin: 16 })
      .borderRadius(20).backgroundColor(Tokens.card).clip(true)
      if (this.gesturesEnabled) {
        ListItem() {
          Text('双击中间播放或暂停，双击左侧后退、右侧快进。横滑调整进度，在左侧上下滑调亮度，右侧调音量。')
            .fontSize(Tokens.fontCaption).fontColor(Tokens.textSecondary)
            .padding({ left: 16, right: 16, top: 8, bottom: 4 })
        }
      }
    }.width('100%').height('100%').padding({ left: 16, right: 16 }).contentStartOffset(this.topClearance).contentEndOffset(this.bottomClearance).scrollBar(BarState.Off).fadingEdge(true, { fadingEdgeLength: LengthMetrics.vp(24) })
  }
}
