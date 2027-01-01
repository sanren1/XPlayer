import { TouchFeedback } from '../TouchFeedback';
import { VideoTile } from './VideoTile';
import { Motion } from '../../theme/Motion';
import { Tokens } from '../../theme/Tokens';
import { ListRow } from '../ListRow';
import { EdgeFades } from '../EdgeFades';
import { EmptyState } from '../EmptyState';
import { FolderTile } from './FolderTile';
import { MaterialLevelOption } from '../../data/PreferencesModel';
import { NarrowTab, folderTileSummary } from '../../data/HomePageModel';
import { SidebarEntry } from './FloatingSidebar';
import { canUseMaterial, immersiveMenuMaterial, initialWidthVp } from './HomeEntries';
import { SymbolGlyphModifier } from '@kit.ArkUI';
import { hdsMaterial, HdsTabs, HdsTabsFloatingStyle } from '@kit.UIDesignKit';

const TAB_BAR_VP: number = 56; // system bar height, kept for the list clearance
// Space a scrolling list must leave at its end so the floating tab bar never hides the last row.
export function narrowBarClearance(bottomInset: number): number {
  return bottomInset + TAB_BAR_VP + Tokens.space3 + Tokens.space2;
}
const TABS: Array<NarrowTab> = ['continue', 'local', 'network', 'bt', 'settings'];

// Home for windows narrower than the dock breakpoint.
@Component
export struct NarrowHome {
  @Prop openingContinueId: string = '';
  @Prop selectionActive: boolean = false;
  @Prop tab: NarrowTab = 'continue';
  @Prop @Watch('indexEntries') continueItems: Array<SidebarEntry> = [];
  @Prop @Watch('indexEntries') folders: Array<SidebarEntry> = [];
  @Prop @Watch('indexEntries') servers: Array<SidebarEntry> = [];
  @Prop selectedRootId: string = '';
  @Prop browsing: boolean = false; // the current tab is inside a root, not on its list
  @Prop topInset: number = 0;
  @Prop bottomInset: number = 0;
  @BuilderParam browser: () => void = this.noContent;
  @State private containerWidth: number = initialWidthVp();
  @StorageLink('xp_material_enabled') private materialEnabled: boolean = true;
  @StorageLink('xp_material_level') private materialLevel: MaterialLevelOption = 'adaptive';
  onTabChange: (tab: NarrowTab) => void = (tab: NarrowTab) => {};
  onTabInteraction: () => void = () => {};
  @State private entries: Map<string, SidebarEntry> = new Map<string, SidebarEntry>();
  onOpenFile: () => void = () => {};
  onRemoveContinue: (id: string) => void = () => {};
  onOpenContinue: (id: string) => void = (id: string) => {};
  onSelectFolder: (id: string) => void = (id: string) => {};
  onAddFolder: () => void = () => {};
  onSelectServer: (id: string) => void = (id: string) => {};
  onAddServer: () => void = () => {};
  onEditServer: (id: string) => void = (id: string) => {};
  onDeleteServer: (id: string) => void = (id: string) => {};
  onRemoveFolder: (id: string) => void = (id: string) => {};
  onBackToList: () => void = () => {};

  aboutToAppear(): void {
    this.indexEntries();
  }

  indexEntries(): void {
    const entries: Map<string, SidebarEntry> = new Map<string, SidebarEntry>();
    this.continueItems.concat(this.folders, this.servers).forEach((item: SidebarEntry) => { entries.set(item.id, item); });
    this.entries = entries;
  }

  private current(item: SidebarEntry): SidebarEntry {
    return this.entries.get(item.id) ?? item;
  }

  @Builder
  private noContent() {}

  @Builder
  private removeMenu(id: string) {
    Menu() {
      MenuItem({ content: '移除文件夹' }).onClick(() => this.onRemoveFolder(id))
    }
  }

  @Builder
  private serverMenu(id: string) {
    Menu() {
      MenuItem({ content: '编辑服务器' }).onClick(() => this.onEditServer(id))
      MenuItem({ content: '删除服务器' }).contentFontColor(Tokens.danger).onClick(() => this.onDeleteServer(id))
    }
  }

  @Builder
  private itemMenu(kind: NarrowTab, id: string) {
    Menu() {
      if (kind === 'continue') {
        MenuItem({ content: '移除播放记录' }).onClick(() => this.onRemoveContinue(id))
      } else if (kind === 'local') {
        MenuItem({ content: '移除文件夹' }).onClick(() => this.onRemoveFolder(id))
      } else {
        MenuItem({ content: '编辑服务器' }).onClick(() => this.onEditServer(id))
        MenuItem({ content: '删除服务器' }).contentFontColor(Tokens.danger).onClick(() => this.onDeleteServer(id))
      }
    }
  }

  @Builder
  private cardMenuButton(kind: NarrowTab, id: string) {
    Stack({ alignContent: Alignment.Center }) {
      Stack({ alignContent: Alignment.Center }) {
        SymbolGlyph($r('sys.symbol.dot_grid_1x2')).fontSize(16).fontColor([Color.White])
      }
      .width(32).height(32).borderRadius(16)
      .backgroundColor('#80000000')
    }
    .width(Tokens.touchMin).height(Tokens.touchMin)
    .accessibilityText('更多操作')
    .bindMenu(this.itemMenu(kind, id), { systemMaterial: immersiveMenuMaterial(this.materialEnabled, this.materialLevel) })
  }

  private hdsLevel(): hdsMaterial.MaterialLevel {
    if (this.materialLevel === 'smooth') return hdsMaterial.MaterialLevel.SMOOTH;
    if (this.materialLevel === 'gentle') return hdsMaterial.MaterialLevel.GENTLE;
    if (this.materialLevel === 'exquisite') return hdsMaterial.MaterialLevel.EXQUISITE;
    return hdsMaterial.MaterialLevel.ADAPTIVE;
  }

  // System floating tab bar: requires barOverlap(true) + vertical(false) + BarPosition.End per HarmonyOS HdsTabs docs.
  private floating(): HdsTabsFloatingStyle {
    const sideMargin: number = this.containerWidth > 460
      ? Math.max(Tokens.space4, Math.round((this.containerWidth - 400) / 2))
      : Tokens.space4;
    return {
      barSideMargin: sideMargin,
      barBottomMargin: this.bottomInset + Tokens.space3,
      gradientMask: { maskColor: Tokens.bg },
      systemMaterialEffect: canUseMaterial(this.materialEnabled, this.materialLevel)
        ? { materialType: hdsMaterial.MaterialType.IMMERSIVE, materialLevel: this.hdsLevel() }
        : undefined
    };
  }

  private tabStyle(title: string, symbol: Resource): BottomTabBarStyle {
    return new BottomTabBarStyle({ normal: new SymbolGlyphModifier(symbol) }, title);
  }

  @Builder
  private browseView() {
    Column() {
      this.browser() // its header capsule carries the 返回列表 chevron
    }
    .width('100%').height('100%')
  }

  @Builder
  private list(kind: NarrowTab) {
    Stack({ alignContent: Alignment.Top }) {
      Column() {
        Row() {
          Text(kind === 'continue' ? '继续观看' : kind === 'local' ? '本地' : '网络')
            .fontSize(28).fontWeight(FontWeight.Bold).fontColor(Tokens.text).layoutWeight(1)
          if (kind === 'local') {
            Button('打开文件').height(Tokens.touchMin).fontColor(Tokens.accent).backgroundColor(Color.Transparent)
              .attributeModifier(new TouchFeedback(this.getUIContext()))
              .onClick(() => this.onOpenFile())
          }
        }.padding({ left: Tokens.space4, right: Tokens.space4, top: this.topInset + Tokens.space2, bottom: Tokens.space2 })
        if (kind === 'continue' && this.continueItems.length > 0) {
          Scroll() {
            GridRow({ columns: this.containerWidth >= 480 ? 3 : 2, gutter: Tokens.space3 }) {
              ForEach(this.continueItems, (item: SidebarEntry) => {
                GridCol() {
                  if (this.current(item).removable !== false) {
                    Stack({ alignContent: Alignment.TopEnd }) {
                      VideoTile({ title: this.current(item).title, subtitle: this.openingContinueId === item.id ? '准备中 · 再点取消' : this.current(item).detail ?? '',
                        badge: this.current(item).badge ?? '', thumbPath: this.current(item).thumbPath, progress: this.current(item).progress ?? 0,
                        showProgressBar: true, opening: this.openingContinueId === item.id, onTap: () => this.onOpenContinue(item.id) })
                        .bindContextMenuByResponseType(this.removeHistory(item.id), ResponseType.LongPress, { preview: MenuPreviewMode.NONE, systemMaterial: immersiveMenuMaterial(this.materialEnabled, this.materialLevel) })
                        .bindContextMenuByResponseType(this.removeHistory(item.id), ResponseType.RightClick, { systemMaterial: immersiveMenuMaterial(this.materialEnabled, this.materialLevel) })
                      this.cardMenuButton('continue', item.id)
                    }
                  } else {
                    VideoTile({ title: this.current(item).title, subtitle: this.openingContinueId === item.id ? '准备中 · 再点取消' : this.current(item).detail ?? '',
                      badge: this.current(item).badge ?? '', thumbPath: this.current(item).thumbPath, progress: this.current(item).progress ?? 0,
                      showProgressBar: true, opening: this.openingContinueId === item.id, onTap: () => this.onOpenContinue(item.id) })
                  }
                }
              }, (item: SidebarEntry) => item.id)
            }.padding({ left: Tokens.space3, right: Tokens.space3, bottom: narrowBarClearance(this.bottomInset) })
          }.layoutWeight(1).width('100%').align(Alignment.Top)
        } else if (kind === 'continue') {
          Column() {
            EmptyState({ symbol: $r('sys.symbol.clock_fill'), title: '没有可继续观看的视频' })
          }
          .width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
          .padding({ bottom: narrowBarClearance(this.bottomInset) })
        } else {
          this.cards(kind)
        }
      }.width('100%').height('100%').backgroundColor(Tokens.bg)
      EdgeFades({ topInset: this.topInset, bottomInset: 0, showTop: true, showBottom: false })
    }
    .width('100%').height('100%')
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP])
  }

  // Saved folders / servers as the same cards the directory grid uses; the add row sits below them.
  @Builder
  private cards(kind: NarrowTab) {
    Scroll() {
      Column({ space: Tokens.space3 }) {
        GridRow({
          columns: 60,
          gutter: { x: Tokens.space3, y: Tokens.space3 },
          breakpoints: { value: ['480vp', '720vp', '960vp', '1200vp'], reference: BreakpointsReference.ComponentSize }
        }) {
          ForEach(kind === 'local' ? this.folders : this.servers, (item: SidebarEntry) => {
            GridCol({ span: { xs: 30, sm: 30, md: 20, lg: 15, xl: 15 } }) {
              Stack({ alignContent: Alignment.TopEnd }) {
                if (kind === 'local') {
                  FolderTile({
                    name: this.current(item).title,
                    symbol: $r('sys.symbol.folder_fill'),
                    summary: this.current(item).needsReauth === true ? '需要重新授权' : folderTileSummary(-1, this.current(item).count ?? 0),
                    onTap: () => { this.onSelectFolder(item.id); }
                  })
                    .bindContextMenuByResponseType(this.removeMenu(item.id), ResponseType.LongPress, { preview: MenuPreviewMode.NONE, systemMaterial: immersiveMenuMaterial(this.materialEnabled, this.materialLevel) })
                    .bindContextMenuByResponseType(this.removeMenu(item.id), ResponseType.RightClick, { systemMaterial: immersiveMenuMaterial(this.materialEnabled, this.materialLevel) })
                  this.cardMenuButton('local', item.id)
                } else {
                  FolderTile({
                    name: this.current(item).title,
                    symbol: $r('sys.symbol.externaldrive_fill'),
                    summary: this.current(item).detail ?? '',
                    status: this.current(item).status,
                    onTap: () => { this.onSelectServer(item.id); }
                  })
                    .bindContextMenuByResponseType(this.serverMenu(item.id), ResponseType.LongPress, { preview: MenuPreviewMode.NONE, systemMaterial: immersiveMenuMaterial(this.materialEnabled, this.materialLevel) })
                    .bindContextMenuByResponseType(this.serverMenu(item.id), ResponseType.RightClick, { systemMaterial: immersiveMenuMaterial(this.materialEnabled, this.materialLevel) })
                  this.cardMenuButton('network', item.id)
                }
              }
            }
          }, (item: SidebarEntry) => item.id)
        }.padding({ left: Tokens.space1, right: Tokens.space1 })
        ListRow({ symbol: $r('sys.symbol.plus'), title: kind === 'local' ? '添加文件夹' : '添加服务器', selected: false,
          onTap: () => { if (kind === 'local') this.onAddFolder(); else this.onAddServer(); } })
      }
      .padding({ left: Tokens.space2, right: Tokens.space2, top: Tokens.space2, bottom: narrowBarClearance(this.bottomInset) })
    }.layoutWeight(1).width('100%').scrollBar(BarState.Off).align(Alignment.Top)
  }

  @Builder
  private removeHistory(id: string) {
    Menu() { MenuItem({ content: '移除播放记录' }).onClick(() => this.onRemoveContinue(id)) }
  }

  build() {
    this.pages()
  }

  @Builder
  private pages() {
    Stack({ alignContent: Alignment.TopStart }) {
      HdsTabs({ index: TABS.indexOf(this.tab) }) {
        TabContent() {
          this.list('continue')
        }
        .tabBar(this.tabStyle('继续观看', $r('sys.symbol.clock_fill')))
        TabContent() {
          if (this.browsing && this.tab === 'local') { this.browseView() }
          else { this.list('local') }
        }
        .tabBar(this.tabStyle('本地', $r('sys.symbol.folder_fill')))
        TabContent() {
          if (this.browsing && this.tab === 'network') { this.browseView() }
          else { this.list('network') }
        }
        .tabBar(this.tabStyle('网络', $r('sys.symbol.externaldrive_fill')))
        TabContent() {
          if (this.tab === 'bt') { this.browseView() }
        }
        .tabBar(this.tabStyle('聚合', $r('sys.symbol.compass_circle_fill')))
        // HomePage keeps the settings Navigation mounted across dock and tab layouts.
        TabContent() {}
        .tabBar(this.tabStyle('设置', $r('sys.symbol.gearshape_fill')))
      }
      .onContentWillChange((): boolean => !this.selectionActive)
      .barOverlap(true)
      .vertical(false)
      .barPosition(BarPosition.End)
      .barFloatingStyle(this.floating())
      .scrollable(false)
      .animationDuration(Motion.fadeNormal)
      .backgroundColor(Tokens.bg)
      .onAreaChange((_oldVal: Area, newVal: Area): void => {
        this.containerWidth = Number(newVal.width);
      })
      .onChange((index: number) => {
        const next: NarrowTab | undefined = TABS[index];
        if (next !== undefined && next !== this.tab) this.onTabChange(next);
      })
      // Tapping the tab you are on goes back to its list.
      .onTabBarClick((index: number) => {
        if (this.selectionActive) return;
        this.onTabInteraction();
        if (TABS[index] === this.tab && (this.browsing || this.tab === 'bt' || this.tab === 'settings')) this.onBackToList();
      })
    }.width('100%').height('100%')
  }
}
