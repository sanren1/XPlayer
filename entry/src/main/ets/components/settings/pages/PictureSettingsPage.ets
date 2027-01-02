import { LengthMetrics } from '@kit.ArkUI';
import { Tokens } from '../../../theme/Tokens';
import {
  ListRow,
  mpvEngineNotice,
  SelectRow,
  SettingsChoice,
  SwitchRow,
  settingsGroupHeader
} from '../rows/NativeSettingsRows';
import { VOLUME_BOOST_OPTIONS } from '../../../data/PreferencesModel';

const ANIME4K_LABELS: string[] = ['关闭', 'Anime4K 快速', 'Anime4K 高清', 'Anime4K 柔和'];
const DEBAND_LABELS: string[] = ['关闭', '轻度', '强力'];
const SDR_TO_HDR_LABELS: string[] = ['关闭', '低', '中', '高'];
const TONE_MAPPING_LABELS: string[] = ['自动', 'Spline', 'BT.2446a', 'BT.2390', 'Reinhard'];
const DEINTERLACE_LABELS: string[] = ['自动', '开启', '关闭'];
const BOOST_LABELS: string[] = VOLUME_BOOST_OPTIONS.map((p: number): string => p === 100 ? '100%（关闭）' : `${p}%`);
const AUDIO_EFFECT_LABELS: string[] = ['原声', '人声', '影院', '低音'];
const AUDIO_CHANNEL_LABELS: string[] = ['自动', '立体声'];
const AUDIO_LANG_LABELS: string[] = ['不自动选', '中文', '日语', '英语'];
const AUDIO_FALLBACK_LABELS: string[] = ['不设置', '中文', '日语', '英语'];

@Component
export struct PictureSettingsPage {
  @Prop isAvPlayer: boolean = false;
  @Link anime4kIndex: number;
  @Link interpolationOn: boolean;
  @Link debandIndex: number;
  @Link sdrToHdrIndex: number;
  @Link toneMappingIndex: number;
  @Link deinterlaceIndex: number;
  @Link enhanceSessionOnly: boolean;
  @Link showStatsOverlay: boolean;
  @Link boostIndex: number;
  @Link nightMode: boolean;
  @Link audioEffectIndex: number;
  @Link audioChannelIndex: number;
  @Link audioPitchCorrection: boolean;
  @Link audioLang0: number;
  @Link audioLang1: number;
  @Link audioLang2: number;
  @Prop subsection: string = '';
  @Prop topClearance: number = 72;
  @Prop bottomClearance: number = 20;
  onChoice: (choice: SettingsChoice) => void = () => {};
  onSection: (section: string) => void = () => {};
  onSwitchToMpv: () => void = () => {};

  private audioPrioritySummary(): string {
    const picked: Array<string> = [this.audioLang0, this.audioLang1, this.audioLang2]
      .filter((i: number, index: number, all: number[]): boolean => i > 0 && all.indexOf(i) === index)
      .map((i: number): string => AUDIO_LANG_LABELS[i] ?? '');
    return picked.length > 0 ? picked.join(' > ') : '不自动选';
  }

  build() {
    List({ space: 0 }) {
      if (this.isAvPlayer) {
        mpvEngineNotice(this.getUIContext(), () => this.onSwitchToMpv())
      }
      if (this.subsection === 'audio') {
        settingsGroupHeader('首选音轨（MPV）')
        ListItemGroup() {
          ListItem() { SelectRow({ title: '第一优先', options: AUDIO_LANG_LABELS, selectedIndex: this.audioLang0, isEnabled: !this.isAvPlayer, onChoice: this.onChoice }) }
          ListItem() { SelectRow({ title: '第二优先', options: AUDIO_FALLBACK_LABELS, selectedIndex: this.audioLang1, isEnabled: !this.isAvPlayer && this.audioLang0 > 0,
            excludedIndices: [this.audioLang0].filter((index: number): boolean => index > 0), onChoice: this.onChoice }) }
          ListItem() { SelectRow({ title: '第三优先', options: AUDIO_FALLBACK_LABELS, selectedIndex: this.audioLang2, isEnabled: !this.isAvPlayer && this.audioLang0 > 0,
            excludedIndices: [this.audioLang0, this.audioLang1].filter((index: number): boolean => index > 0), onChoice: this.onChoice }) }
        }.divider({ strokeWidth: 1, color: Tokens.separator, startMargin: 16, endMargin: 16 })
        .borderRadius(20).backgroundColor(Tokens.card).clip(true)
      } else {
        settingsGroupHeader('画质增强（MPV）')
        ListItemGroup() {
          ListItem() { SelectRow({ title: '画质超分', options: ANIME4K_LABELS, selectedIndex: this.anime4kIndex, isEnabled: !this.isAvPlayer, onChoice: this.onChoice }) }
          ListItem() { SelectRow({ title: '去色带', options: DEBAND_LABELS, selectedIndex: this.debandIndex, isEnabled: !this.isAvPlayer, onChoice: this.onChoice }) }
          ListItem() { SelectRow({ title: 'SDR 转 HDR', options: SDR_TO_HDR_LABELS, selectedIndex: this.sdrToHdrIndex, isEnabled: !this.isAvPlayer, onChoice: this.onChoice }) }
          ListItem() { SelectRow({ title: 'HDR 色调映射', options: TONE_MAPPING_LABELS, selectedIndex: this.toneMappingIndex, isEnabled: !this.isAvPlayer, onChoice: this.onChoice }) }
          ListItem() { SelectRow({ title: '去交错', options: DEINTERLACE_LABELS, selectedIndex: this.deinterlaceIndex, isEnabled: !this.isAvPlayer, onChoice: this.onChoice }) }
          ListItem() { SwitchRow({ title: '补帧', on: this.interpolationOn, isEnabled: !this.isAvPlayer }) }
          ListItem() { SwitchRow({ title: '显示渲染性能浮层', on: this.showStatsOverlay, isEnabled: !this.isAvPlayer }) }
          ListItem() { SwitchRow({ title: '播放页调节仅对当前生效', detail: '关闭时播放页切换同步更新全局默认', on: this.enhanceSessionOnly, isEnabled: !this.isAvPlayer }) }
        }.divider({ strokeWidth: 1, color: Tokens.separator, startMargin: 16, endMargin: 16 })
        .borderRadius(20).backgroundColor(Tokens.card).clip(true)

        settingsGroupHeader('声音（MPV）')
        ListItemGroup() {
          ListItem() { ListRow({ title: '首选音轨', trailing: this.audioPrioritySummary(), chevron: true, isEnabled: !this.isAvPlayer, onTap: (): void => this.onSection('audio') }) }
          ListItem() { SwitchRow({ title: '音频夜间模式', detail: '平衡人声与大动态音量', on: this.nightMode, isEnabled: !this.isAvPlayer }) }
          ListItem() { SelectRow({ title: '音效模式', options: AUDIO_EFFECT_LABELS, selectedIndex: this.audioEffectIndex, isEnabled: !this.isAvPlayer, onChoice: this.onChoice }) }
          ListItem() { SelectRow({ title: '声道输出', options: AUDIO_CHANNEL_LABELS, selectedIndex: this.audioChannelIndex, isEnabled: !this.isAvPlayer, onChoice: this.onChoice }) }
          ListItem() { SwitchRow({ title: '倍速保持音调', on: this.audioPitchCorrection, isEnabled: !this.isAvPlayer }) }
          ListItem() { SelectRow({ title: '音量增强', options: BOOST_LABELS, selectedIndex: this.boostIndex, isEnabled: !this.isAvPlayer, onChoice: this.onChoice }) }
        }.divider({ strokeWidth: 1, color: Tokens.separator, startMargin: 16, endMargin: 16 })
        .borderRadius(20).backgroundColor(Tokens.card).clip(true)
      }
    }.width('100%').height('100%').padding({ left: 16, right: 16 }).contentStartOffset(this.topClearance).contentEndOffset(this.bottomClearance).scrollBar(BarState.Off).fadingEdge(true, { fadingEdgeLength: LengthMetrics.vp(24) })
  }
}
