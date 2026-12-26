import { TouchFeedback } from '../TouchFeedback';
import type { MaterialLevelOption } from '../../data/PreferencesModel';
import { Tokens } from '../../theme/Tokens';
import { BtHomeSection } from '../../data/HomePageModel';
import { GlassSurface, immersiveMenuMaterial } from '../GlassSurface';
import { ListRow } from '../ListRow';
import { SymbolButton } from '../SymbolButton';

export interface SidebarEntry {
  id: string;
  title: string;
  detail?: string;
  badge?: string;
  count?: number;
  thumbPath?: string;
  progress?: number;
  needsReauth?: boolean;
  removable?: boolean;
}

@Component
export struct FloatingSidebar {
  @Prop openingContinueId: string = '';
  @Prop continueItems: Array<SidebarEntry> = [];
  @Prop folders: Array<SidebarEntry> = [];
  @Prop servers: Array<SidebarEntry> = [];
  @Prop selectedRootId: string = '';
  @Prop btSection: BtHomeSection | undefined = undefined;
  @StorageProp('btActiveDownloads') private activeDownloads: number = 0;
  onBtSection: (section: BtHomeSection) => void = () => {};
  @StorageLink('xp_material_level') private materialLevel: MaterialLevelOption = 'adaptive';
  @StorageLink('xp_material_enabled') private materialEnabled: boolean = true;
  @State private showAllContinue: boolean = false;
  onRemoveContinue: (id: string) => void = () => {};
  onClearContinue: () => void = () => {};
  onOpenFile: () => void = () => {};
  onOpenContinue: (id: string) => void = (id: string) => {};
  onSelectFolder: (id: string) => void = (id: string) => {};
  onAddFolder: () => void = () => {};
  onSelectServer: (id: string) => void = (id: string) => {};
  onAddServer: () => void = () => {};
  onEditServer: (id: string) => void = (id: string) => {};
  onDeleteServer: (id: string) => void = (id: string) => {};
  onRemoveFolder: (id: string) => void = (id: string) => {};
  onOpenSettings: () => void = () => {};
  onCollapse: () => void = () => {};

  private confirmClearContinue(): void {
    this.getUIContext().showAlertDialog({
      title: '清除全部播放记录？',
      message: '将移除所有继续观看记录。',
      primaryButton: { value: '取消', action: (): void => {} },
      secondaryButton: {
        value: '清除',
        fontColor: Tokens.danger,
        action: (): void => {
          this.showAllContinue = false;
          this.onClearContinue();
        }
      }
    });
  }

  @Builder
  private sectionTitle(text: string) {
    Text(text)
      .fontSize(Tokens.fontCaption)
      .fontColor(Tokens.textSecondary)
      .padding({ left: Tokens.space4, top: Tokens.space3, bottom: Tokens.space1 })
      .width('100%')
  }

  @Builder
  private removeHistory(id: string) {
    Menu() { MenuItem({ content: '移除播放记录' }).onClick(() => this.onRemoveContinue(id)) }
  }

  @Builder
  private continueRow(item: SidebarEntry) {
    Row() {
      ListRow({
        symbol: $r('sys.symbol.clock_fill'),
        title: item.title,
        detail: this.openingContinueId === item.id ? '准备中 · 再点取消' : item.detail, badge: item.badge ?? '', thumbPath: item.thumbPath, progress: item.progress ?? 0, thumbWidth: 48,
        selected: false,
        onTap: () => this.onOpenContinue(item.id)
      })
      .layoutWeight(1)
      if (this.openingContinueId === item.id) {
        LoadingProgress()
          .width(16)
          .height(16)
          .color(Tokens.accent)
          .margin({ right: Tokens.space3 })
          .hitTestBehavior(HitTestMode.None)
      }
    }
    .width('100%')
    .alignItems(VerticalAlign.Center)
  }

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
  private folderSwipeActions(id: string) {
    Button('移除', { role: ButtonRole.ERROR })
      .attributeModifier(new TouchFeedback(this.getUIContext()))
      .constraintSize({ minHeight: Tokens.touchMin }).borderRadius(Tokens.radiusM)
      .onClick(() => this.onRemoveFolder(id))
  }

  @Builder
  private serverSwipeActions(id: string) {
    Button('编辑')
      .attributeModifier(new TouchFeedback(this.getUIContext()))
      .constraintSize({ minHeight: Tokens.touchMin }).borderRadius(Tokens.radiusM)
      .onClick(() => this.onEditServer(id))
  }

  build() {
    Column() {
    GlassSurface({ radius: Tokens.radiusXL, fillHeight: true }) {
      Column() {
        Row() {
          Text('XPlayer')
            .fontSize(Tokens.fontHeadline)
            .fontColor(Tokens.text)
            .fontWeight(FontWeight.Bold)
            .layoutWeight(1)
          SymbolButton({ symbol: $r('sys.symbol.chevron_left'), a11yLabel: '收起侧栏', onTap: () => this.onCollapse() })
        }
        .width('100%')
        .padding({ left: Tokens.space4, right: Tokens.space2, top: Tokens.space2 })

        List() {
          if (this.continueItems.length > 0) {
            ListItem() {
              Row() {
                Text('继续观看')
                  .fontSize(Tokens.fontCaption)
                  .fontColor(Tokens.textSecondary)
                  .layoutWeight(1)
                if (this.continueItems.length > 3) {
                  Text(this.showAllContinue ? '收起' : '展开全部')
                    .fontSize(Tokens.fontCaption)
                    .fontColor(Tokens.accent)
                    .padding({ left: Tokens.space2, right: Tokens.space1, top: 4, bottom: 4 })
                    .attributeModifier(new TouchFeedback(this.getUIContext()))
                    .onClick(() => { this.showAllContinue = !this.showAllContinue; })
                }
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)
              .padding({ left: Tokens.space3, right: Tokens.space3, top: Tokens.space3, bottom: Tokens.space1 })
            }
            ForEach(this.showAllContinue ? this.continueItems : this.continueItems.slice(0, 3), (item: SidebarEntry) => {
              if (item.removable !== false) {
                ListItem() {
                  this.continueRow(item)
                }
                .bindContextMenuByResponseType(this.removeHistory(item.id), ResponseType.LongPress, { preview: MenuPreviewMode.NONE, systemMaterial: immersiveMenuMaterial(this.materialEnabled, this.materialLevel) })
                .bindContextMenuByResponseType(this.removeHistory(item.id), ResponseType.RightClick, { systemMaterial: immersiveMenuMaterial(this.materialEnabled, this.materialLevel) })
              } else {
                ListItem() {
                  this.continueRow(item)
                }
              }
            }, (item: SidebarEntry) =>
              `${item.id}|${item.title}|${item.detail ?? ''}|${item.badge ?? ''}|${item.thumbPath ?? ''}|${Math.round((item.progress ?? 0) * 100)}|${item.removable !== false}|${this.openingContinueId === item.id ? 1 : 0}`)
            if ((this.showAllContinue || this.continueItems.length <= 3) &&
              this.continueItems.some((item: SidebarEntry): boolean => item.removable !== false)) {
              ListItem() {
                Row() {
                  Text('清除全部播放记录')
                    .fontSize(Tokens.fontCaption)
                    .fontColor(Tokens.danger)
                }
                .width('100%')
                .height(34)
                .justifyContent(FlexAlign.Center)
                .alignItems(VerticalAlign.Center)
                .borderRadius(Tokens.radiusM)
                .attributeModifier(new TouchFeedback(this.getUIContext()))
                .onClick((): void => this.confirmClearContinue())
              }
            }
          }

          ListItem() {
            this.sectionTitle('本地文件夹')
          }
          ForEach(this.folders, (item: SidebarEntry) => {
            ListItem() {
              ListRow({
                symbol: $r('sys.symbol.folder_fill'),
                title: item.title,
                detail: item.needsReauth === true ? '需要重新授权' : undefined,
                selected: item.id === this.selectedRootId,
                onTap: () => this.onSelectFolder(item.id)
              })
            }
            .swipeAction({ end: { builder: () => { this.folderSwipeActions(item.id); } } })
            .bindContextMenuByResponseType(this.removeMenu(item.id), ResponseType.LongPress, { preview: MenuPreviewMode.NONE, systemMaterial: immersiveMenuMaterial(this.materialEnabled, this.materialLevel) })
            .bindContextMenuByResponseType(this.removeMenu(item.id), ResponseType.RightClick, { systemMaterial: immersiveMenuMaterial(this.materialEnabled, this.materialLevel) })
          }, (item: SidebarEntry) => `${item.id}|${item.title}|${item.needsReauth}`)
          ListItem() {
            ListRow({
              symbol: $r('sys.symbol.plus'),
              title: '添加文件夹',
              selected: false,
              onTap: () => this.onAddFolder()
            })
          }

          ListItem() {
            ListRow({ symbol: $r('sys.symbol.play_round_rectangle_fill'), title: '打开文件', selected: false, onTap: () => this.onOpenFile() })
          }
          ListItem() {
            this.sectionTitle('网络')
          }
          ForEach(this.servers, (item: SidebarEntry) => {
            ListItem() {
              ListRow({
                symbol: $r('sys.symbol.externaldrive_fill'),
                title: item.title,
                detail: item.detail,
                selected: item.id === this.selectedRootId,
                onTap: () => this.onSelectServer(item.id)
              })
            }
            .swipeAction({ end: { builder: () => { this.serverSwipeActions(item.id); } } })
            .bindContextMenuByResponseType(this.serverMenu(item.id), ResponseType.LongPress, { preview: MenuPreviewMode.NONE, systemMaterial: immersiveMenuMaterial(this.materialEnabled, this.materialLevel) })
            .bindContextMenuByResponseType(this.serverMenu(item.id), ResponseType.RightClick, { systemMaterial: immersiveMenuMaterial(this.materialEnabled, this.materialLevel) })
          }, (item: SidebarEntry) => `${item.id}|${item.title}|${item.detail ?? ''}`)
          ListItem() {
            ListRow({
              symbol: $r('sys.symbol.plus'),
              title: '添加服务器',
              selected: false,
              onTap: () => this.onAddServer()
            })
          }
          ListItem() { this.sectionTitle('在线资源') }
          ListItem() {
            ListRow({ symbol: $r('sys.symbol.compass_circle_fill'), title: '聚合', selected: this.btSection === 'bt-browse',
              onTap: (): void => this.onBtSection('bt-browse') })
          }
          ListItem() {
            ListRow({ symbol: $r('sys.symbol.arrow_down_to_line_circle_fill'), title: '下载管理', selected: this.btSection === 'bt-downloads',
              trailing: this.activeDownloads > 0 ? String(this.activeDownloads) : undefined,
              onTap: (): void => this.onBtSection('bt-downloads') })
          }
        }
        .layoutWeight(1)
        .scrollBar(BarState.Off)
        .fadingEdge(true)
        .padding({ left: Tokens.space2, right: Tokens.space2 })

        Column() {
          ListRow({
            symbol: $r('sys.symbol.gearshape_fill'),
            title: '设置',
            selected: false,
            onTap: () => this.onOpenSettings()
          })
        }
        .id('home-settings-entry') // HomePage returns focus here when the settings panel closes
        .width('100%')
        .padding({ left: Tokens.space2, right: Tokens.space2, bottom: Tokens.space2 })
      }
      .width('100%')
      .height('100%')
      .backgroundColor(Tokens.glassTint)
    }
    }
    .width(Tokens.sidebarWidth)
    .height('100%')
    .borderRadius(Tokens.radiusXL)
    .shadow({ radius: 34, color: Tokens.sidebarShadow, offsetX: 0, offsetY: 12 })
    .transition(TransitionEffect.move(TransitionEdge.START).animation({ duration: 220, curve: Curve.EaseOut })
      .combine(TransitionEffect.OPACITY.animation({ duration: 180, curve: Curve.EaseOut })))
  }
}
