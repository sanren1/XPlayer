import { KeyCode } from '@kit.InputKit';
import { AppPreferences, PreferencesPatch } from '../../data/PreferencesModel';
import { Motion } from '../../theme/Motion';
import { Tokens } from '../../theme/Tokens';
import { GlassSurface } from '../GlassSurface';
import { EdgeFades } from '../EdgeFades';
import { SettingsContent } from './SettingsContent';
import { GeneralSettingsPage } from './pages/GeneralSettingsPage';
import { ListRow, SettingsChoice } from './rows/NativeSettingsRows';

const TITLE_HEIGHT: number = 72; // both columns share one title row so baselines line up
const CATEGORY_TITLES: string[] = ['外观与通用', '播放与控制', '画质与声音', '字幕', '海报墙', 'BT 与下载', '存储与关于'];

interface SettingsRoute {
  readonly category: number;
  readonly subsection: string;
  readonly title: string;
  readonly choice?: SettingsChoice;
}

@Component
export struct SettingsPanel {
  @Link @Watch('visibleChanged') visible: boolean;
  @Link settings: AppPreferences;
  onChange: (next: AppPreferences) => void = () => {};
  onBtChange: (patch: PreferencesPatch) => void = () => {};
  onClosed: () => void = () => {};
  onHistoryCleared: () => void = () => {};
  onThumbsCleared: () => void = () => {};
  onBack: () => boolean = () => false;
  @Prop @Watch('visibleChanged') embedded: boolean = false;
  @Prop topInset: number = 0;
  @Prop bottomInset: number = 0;
  @Prop safeBottomInset: number = 0;
  @Prop windowWidth: number = 0; // vp; lets split be decided before the first frame
  @Prop windowHeight: number = 0;

  stack: NavPathStack = new NavPathStack();
  @Link split: boolean;
  @State private category: number = 0;
  @State private subpageOpen: boolean = false;

  private syncDepth(): void {
    this.subpageOpen = this.stack.size() > 0;
  }

  private subpageBottomClearance(): number {
    return this.embedded ? this.safeBottomInset + Tokens.fadeEdge : 20;
  }

  visibleChanged(): void {
    if (!this.visible) { this.stack.clear(false); this.subpageOpen = false; return; }
    this.setSplit(this.fitsSplit());
    this.syncDepth();
  }

  private fitsSplit(): boolean {
    return !this.embedded && this.windowWidth * 0.82 >= 620 && this.windowWidth >= this.windowHeight; // panel is 82% of the window
  }

  private resize(width: number, height: number): void {
    const next: boolean = !this.embedded && width >= 620 && width >= height;
    this.setSplit(next);
  }

  private setSplit(split: boolean): void {
    this.split = split;
    if (this.split && this.stack.size() === 0) this.select(this.category, false);
  }

  private select(category: number, animated: boolean = !this.split): void {
    this.category = category;
    if (this.split) this.stack.clear(false);
    const route: SettingsRoute = { category, subsection: '', title: CATEGORY_TITLES[category] };
    this.stack.pushPath({ name: 'category', param: route }, animated);
    this.syncDepth();
  }

  private openSubsection(category: number, subsection: string): void {
    const title: string = subsection === 'audio' ? '首选音轨' : subsection === 'subtitles' ? '首选字幕' :
      subsection === 'subtitle-style' ? '字幕样式' : '开源组件';
    const route: SettingsRoute = { category, subsection, title };
    this.stack.pushPath({ name: 'subsection', param: route });
    this.syncDepth();
  }

  private openChoice(category: number, choice: SettingsChoice): void {
    const route: SettingsRoute = { category, subsection: '', title: choice.title, choice };
    this.stack.pushPath({ name: 'choice', param: route });
    this.syncDepth();
  }

  private close(): void {
    this.visible = false;
    this.onClosed();
  }

  @Builder
  private panelTitle(title: string) {
    Text(title).fontSize(24).fontWeight(FontWeight.Medium).fontColor(Tokens.text)
      .padding({ left: 16, right: this.embedded ? 0 : 56 }).height(TITLE_HEIGHT).width('100%').maxLines(1)
  }

  @Builder
  private categoryItem(index: number, title: string, symbol: Resource) {
    ListItem() {
      Row({ space: 12 }) {
        Stack() {
          SymbolGlyph(symbol).fontSize(18).fontColor([Tokens.accent])
        }.width(28).height(28).borderRadius(8).backgroundColor(Tokens.accentSoft)
        Text(title).fontSize(Tokens.fontBody).fontColor(Tokens.text).layoutWeight(1)
      }.width('100%').height(56).padding({ left: 16, right: 16 }).borderRadius(12)
        .backgroundColor(this.split && this.category === index ? Tokens.accentSoft : Color.Transparent)
        .onClick((): void => this.select(index))
    }
  }

  @Builder
  private choices(choice: SettingsChoice) {
    List() {
      ListItemGroup() {
        ForEach(choice.options, (title: string, index: number) => {
          ListItem() {
            Row({ space: 12 }) {
              Text(title).fontSize(Tokens.fontBody).fontColor(Tokens.text).layoutWeight(1)
              if (index === choice.selected) {
                SymbolGlyph($r('sys.symbol.checkmark_circle_fill')).fontSize(18).fontColor([Tokens.accent])
              }
            }.width('100%').height(56).padding({ left: 16, right: 16 })
              .accessibilitySelected(index === choice.selected)
              .onClick((): void => { choice.onSelect(index); this.stack.pop(); this.syncDepth(); })
          }
        }, (title: string): string => title)
      }
      .divider({ strokeWidth: 1, color: Tokens.separator, startMargin: 16, endMargin: 16 })
      .borderRadius(20).backgroundColor(Tokens.card).clip(true)
    }.padding({ left: 16, right: 16, top: 8 }).contentEndOffset(this.subpageBottomClearance()).width('100%').height('100%').scrollBar(BarState.Off)
  }

  @Builder
  private destination(name: string, route: SettingsRoute) {
    NavDestination() {
      Stack({ alignContent: Alignment.Bottom }) {
        if (name === 'choice' && route.choice !== undefined) {
          this.choices(route.choice)
        } else if (route.category === 0) {
          GeneralSettingsPage({ settings: this.settings, bottomClearance: this.subpageBottomClearance(), onChange: this.onChange })
        } else {
          SettingsContent({
            visible: this.visible, settings: this.settings, category: route.category, subsection: route.subsection, narrow: this.embedded,
            bottomClearance: this.subpageBottomClearance(),
            onBtChange: this.onBtChange,
            onChange: this.onChange, onHistoryCleared: this.onHistoryCleared, onThumbsCleared: this.onThumbsCleared,
            onChoice: (choice: SettingsChoice): void => this.openChoice(route.category, choice),
            onSection: (section: string): void => this.openSubsection(route.category, section)
          })
        }
        if (this.embedded) {
          EdgeFades({ topInset: 0, bottomInset: this.safeBottomInset, showTop: false, showBottom: true })
        }
      }.width('100%').height('100%')
    }
    .backgroundColor(this.embedded ? Tokens.bg : Tokens.panel)
    .title({ builder: this.panelTitle.bind(this, route.title), height: TITLE_HEIGHT })
    .onShown((): void => { this.syncDepth(); })
    .onDisAppear((): void => { this.syncDepth(); })
    .onBackPressed((): boolean => this.onBack())
    .hideBackButton(name === 'category' && this.split)
    .systemTransition(name === 'category' && this.split ? NavigationSystemTransitionType.NONE : NavigationSystemTransitionType.DEFAULT)
  }

  build() {
    if (this.visible) {
      Stack() {
        if (!this.embedded) {
          Column().width('100%').height('100%').backgroundColor(Tokens.scrimModal).onClick((): void => this.close())
            .transition(TransitionEffect.OPACITY.animation({ duration: Motion.fadeFast }))
        }
        Column() {
          // Opaque on purpose: a large, text-dense panel must not show the home page through it; immersive material is for light overlays (toast, menus).
          GlassSurface({ radius: this.embedded ? 0 : Tokens.radiusXL, fillHeight: true, flat: true, opaquePanel: true }) {
            Stack({ alignContent: Alignment.TopEnd }) {
              Navigation(this.stack) {
                List({ space: 2 }) {
                  this.categoryItem(0, '外观与通用', $r('sys.symbol.gearshape_fill'))
                  this.categoryItem(1, '播放与控制', $r('sys.symbol.play_circle_fill'))
                  this.categoryItem(2, '画质与声音', $r('sys.symbol.wand_and_stars_fill'))
                  this.categoryItem(3, '字幕', $r('sys.symbol.text_dot_rectangle_fill'))
                  this.categoryItem(4, '海报墙', $r('sys.symbol.picture_fill'))
                  this.categoryItem(5, 'BT 与下载', $r('sys.symbol.arrow_down_to_line_circle_fill'))
                  this.categoryItem(6, '存储与关于', $r('sys.symbol.externaldrive_fill'))
                }.width('100%').height('100%').padding({ left: 8, right: 8, top: 8 })
              }
              .backgroundColor(Color.Transparent)
              .title({ builder: this.panelTitle.bind(this, '设置'), height: TITLE_HEIGHT })
              .navBarWidth(216)
              .mode(this.split ? NavigationMode.Split : NavigationMode.Stack)
              .navDestination(this.destination)
              .onNavBarStateChange((isVisible: boolean): void => {
                if (!this.split) this.subpageOpen = !isVisible && this.stack.size() > 0;
              })
              .width('100%').height('100%')
              if (this.split) {
                Divider().vertical(true).color(Tokens.separator).height('100%').position({ x: 216, y: 0 })
              }
              if (!this.embedded) {
                Button({ type: ButtonType.Circle }) {
                  SymbolGlyph($r('sys.symbol.xmark_circle_fill')).fontSize(24).fontColor([Tokens.textSecondary])
                }.width(44).height(44).margin({ right: 12, top: (TITLE_HEIGHT - 44) / 2 }).backgroundColor(Color.Transparent)
                  .accessibilityText('关闭设置').onClick((): void => this.close())
              }
            }.width('100%').height('100%').backgroundColor(this.embedded ? Tokens.bg : Tokens.panel).borderRadius(this.embedded ? 0 : Tokens.radiusXL).clip(true)
          }
        }
        .width(this.embedded ? '100%' : '82%').height(this.embedded ? '100%' : '82%')
        .borderRadius(this.embedded ? 0 : Tokens.radiusXL)
        .shadow(this.embedded ? undefined : { radius: 56, color: '#66000000', offsetY: 18 })
        .transition(this.embedded ? TransitionEffect.IDENTITY : TransitionEffect.OPACITY.combine(TransitionEffect.scale({ x: 0.96, y: 0.96 }))
          .animation({ curve: Motion.springPanel }))
        .onAreaChange((_old: Area, area: Area): void => this.resize(Number(area.width), Number(area.height)))
        .focusable(true).defaultFocus(true)
        .onKeyEvent((event: KeyEvent): void => {
          if (event.type !== KeyType.Down || event.keyCode !== KeyCode.KEYCODE_ESCAPE) return;
          if (this.onBack()) event.stopPropagation();
        })
      }
      .width('100%').height(this.embedded ? `calc(100% - ${this.topInset + (this.subpageOpen ? 0 : this.bottomInset)}vp)` : '100%')
      .position({ x: 0, y: this.embedded ? this.topInset : 0 })
    }
  }
}
