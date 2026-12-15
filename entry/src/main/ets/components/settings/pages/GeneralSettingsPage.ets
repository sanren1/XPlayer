import { LengthMetrics } from '@kit.ArkUI';
import { AppPreferences, HomeLayout, HomeSortField, MaterialLevelOption, withPreferences } from '../../../data/PreferencesModel';
import { Tokens } from '../../../theme/Tokens';
import { SelectRow, SwitchRow, settingsGroupHeader } from '../rows/NativeSettingsRows';

const MATERIAL_LEVELS: MaterialLevelOption[] = ['adaptive', 'smooth', 'gentle', 'exquisite'];
const MATERIAL_LABELS: string[] = ['自适应', '流畅', '轻柔', '精美'];
const LAYOUT_MODES: HomeLayout[] = ['compact', 'grid', 'list'];
const LAYOUT_LABELS: string[] = ['小卡片网格', '大卡片网格', '列表视图'];
const SORT_FIELDS: HomeSortField[] = ['name', 'recent'];
const SORT_LABELS: string[] = ['名称', '最近观看'];

@Component
export struct GeneralSettingsPage {
  @Link @Watch('syncFromSettings') settings: AppPreferences;
  @Prop topClearance: number = 72;
  @Prop bottomClearance: number = 20;
  @State @Watch('apply') materialEnabled: boolean = true;
  @State @Watch('apply') materialLevelIndex: number = 0;
  @State @Watch('apply') layoutIndex: number = 0;
  @State @Watch('apply') sortIndex: number = 0;
  onChange: (next: AppPreferences) => void = () => {};
  private syncing: boolean = false;

  aboutToAppear(): void {
    this.syncFromSettings();
  }

  syncFromSettings(): void {
    this.syncing = true;
    this.materialEnabled = this.settings.immersiveMaterialEnabled ?? true;
    const index: number = MATERIAL_LEVELS.indexOf(this.settings.immersiveMaterialLevel ?? 'adaptive');
    this.materialLevelIndex = index >= 0 ? index : 0;
    const layoutIdx: number = LAYOUT_MODES.indexOf(this.settings.homeLayout === 'poster' ? 'compact' : (this.settings.homeLayout ?? 'compact'));
    this.layoutIndex = layoutIdx >= 0 ? layoutIdx : 0;
    this.sortIndex = this.settings.sortField === 'recent' ? 1 : 0;
    this.syncing = false;
  }

  apply(): void {
    if (this.syncing) return;
    this.onChange(withPreferences(this.settings, {
      immersiveMaterialEnabled: this.materialEnabled,
      immersiveMaterialLevel: MATERIAL_LEVELS[this.materialLevelIndex] ?? 'adaptive',
      homeLayout: this.settings.homeLayout === 'poster' && this.layoutIndex === 0 ? 'poster' : (LAYOUT_MODES[this.layoutIndex] ?? 'compact'),
      sortField: SORT_FIELDS[this.sortIndex] ?? 'name'
    }));
  }

  build() {
    List({ space: 0 }) {
      settingsGroupHeader('沉浸光感')
      ListItemGroup() {
        ListItem() { SwitchRow({ title: '开启沉浸光感', detail: '关闭可降低低配或省电场景的渲染开销', on: this.materialEnabled }) }
        if (this.materialEnabled) {
          ListItem() { SelectRow({ title: '沉浸光感等级', options: MATERIAL_LABELS, selectedIndex: this.materialLevelIndex }) }
        }
      }.divider({ strokeWidth: 1, color: Tokens.separator, startMargin: 16, endMargin: 16 })
      .borderRadius(20).backgroundColor(Tokens.card).clip(true)

      settingsGroupHeader('浏览与列表')
      ListItemGroup() {
        ListItem() { SelectRow({ title: '默认布局', options: LAYOUT_LABELS, selectedIndex: this.layoutIndex }) }
        ListItem() { SelectRow({ title: '默认排序', options: SORT_LABELS, selectedIndex: this.sortIndex }) }
      }.divider({ strokeWidth: 1, color: Tokens.separator, startMargin: 16, endMargin: 16 })
      .borderRadius(20).backgroundColor(Tokens.card).clip(true)
    }.width('100%').height('100%').padding({ left: 16, right: 16 }).contentStartOffset(this.topClearance).contentEndOffset(this.bottomClearance).scrollBar(BarState.Off).fadingEdge(true, { fadingEdgeLength: LengthMetrics.vp(24) })
  }
}
