import { hdsMaterial, HdsTabs, HdsTabsFloatingStyle } from '@kit.UIDesignKit';
import { Tokens } from '../../theme/Tokens';
import { canUseMaterial, GlassSurface } from '../GlassSurface';
import type { MaterialLevelOption } from '../../data/PreferencesModel';

export interface SegmentBarItem {
  readonly key: string;
  readonly label: string;
  readonly dot?: boolean;
}

const BAR_INSET: number = 16;
const BAR_PAD: number = 3;
const SLIDER_PAD_H: number = 4;
const SLIDER_PAD_V: number = 4;
const MIN_SLOT_WIDTH: number = 44;
const SLIDER_ANIM_MS: number = 240;
const DARK_SLIDER_BG: string = '#664F8CFF';
const DARK_TEXT_SECONDARY: string = '#D0D8E6';

const floatingStyleCache: Map<MaterialLevelOption, HdsTabsFloatingStyle> = new Map<MaterialLevelOption, HdsTabsFloatingStyle>();

function hdsFloatingStyle(materialLevel: MaterialLevelOption): HdsTabsFloatingStyle {
  const cached: HdsTabsFloatingStyle | undefined = floatingStyleCache.get(materialLevel);
  if (cached !== undefined) return cached;
  const level: hdsMaterial.MaterialLevel = materialLevel === 'gentle' ? hdsMaterial.MaterialLevel.GENTLE :
    materialLevel === 'exquisite' ? hdsMaterial.MaterialLevel.EXQUISITE : hdsMaterial.MaterialLevel.ADAPTIVE;
  const created: HdsTabsFloatingStyle = {
    barSideMargin: BAR_INSET,
    barBottomMargin: BAR_INSET,
    gradientMask: { maskColor: Color.Transparent },
    systemMaterialEffect: { materialType: hdsMaterial.MaterialType.IMMERSIVE, materialLevel: level }
  };
  floatingStyleCache.set(materialLevel, created);
  return created;
}

@Component
export struct InteractiveSegmentBar {
  @Prop @Watch('onLayoutChanged') items: Array<SegmentBarItem> = [];
  @Prop @Watch('onSelectedKeyChanged') selectedKey: string = '';
  @Prop @Watch('onLayoutChanged') fitWidth: boolean = true;
  @Prop itemHeight: number = 34;
  @Prop @Watch('onLayoutChanged') itemPaddingH: number = 12;
  @Prop @Watch('onLayoutChanged') fontSize: number = Tokens.fontCaption;
  @Prop darkGlass: boolean = false;
  @Prop translucent: boolean = true;
  onSelect: (key: string) => void = () => {};

  @StorageLink('xp_material_enabled') private materialEnabled: boolean = true;
  @StorageLink('xp_material_level') private materialLevel: MaterialLevelOption = 'adaptive';
  @State private fitBarWidth: number = 0;
  @State private measuredBarWidth: number = 0;
  @State private activeIndex: number = 0;
  @State private sliderReady: boolean = false;

  aboutToAppear(): void {
    this.activeIndex = Math.max(0, this.selectedIndex());
    this.recomputeFitWidth();
  }

  private onLayoutChanged(): void {
    this.recomputeFitWidth();
    if (this.activeIndex >= this.items.length) {
      this.activeIndex = Math.max(0, this.selectedIndex());
    }
  }

  private onSelectedKeyChanged(): void {
    const nextIdx: number = this.selectedIndex();
    if (nextIdx >= 0 && nextIdx !== this.activeIndex) {
      this.animateActiveIndex(nextIdx);
    }
  }

  private animateActiveIndex(nextIdx: number): void {
    if (nextIdx < 0 || nextIdx >= this.items.length || nextIdx === this.activeIndex) {
      return;
    }
    if (this.sliderReady) {
      this.getUIContext().animateTo({ duration: SLIDER_ANIM_MS, curve: Curve.FastOutSlowIn }, (): void => {
        this.activeIndex = nextIdx;
      });
    } else {
      this.activeIndex = nextIdx;
    }
  }

  private recomputeFitWidth(): void {
    const count: number = this.items.length;
    if (!this.fitWidth || count <= 0) {
      if (this.fitBarWidth !== 0) {
        this.fitBarWidth = 0;
      }
      return;
    }
    const uiContext = this.getUIContext();
    const measureUtils = uiContext.getMeasureUtils();
    let maxSlotWidth: number = MIN_SLOT_WIDTH;
    for (let i: number = 0; i < count; i++) {
      const textPx: number = measureUtils.measureText({
        textContent: this.items[i].label,
        fontSize: this.fontSize,
        fontWeight: FontWeight.Bold
      });
      const textVp: number = uiContext.px2vp(textPx);
      const slotW: number = Math.max(MIN_SLOT_WIDTH, Math.ceil(textVp + this.itemPaddingH * 2));
      if (slotW > maxSlotWidth) {
        maxSlotWidth = slotW;
      }
    }
    const nextWidth: number = maxSlotWidth * count + SLIDER_PAD_H * 2;
    if (Math.abs(nextWidth - this.fitBarWidth) > 0.5) {
      this.fitBarWidth = nextWidth;
    }
  }

  private useNativeBar(): boolean {
    return canUseMaterial(this.materialEnabled, this.materialLevel) && this.translucent && !this.darkGlass;
  }

  private barHeight(): number {
    return this.itemHeight + BAR_PAD * 2;
  }

  private activeBarWidth(): number {
    return this.fitWidth ? this.fitBarWidth : this.measuredBarWidth;
  }

  private slotWidth(): number {
    const count: number = this.items.length;
    if (count <= 0) return 0;
    const innerW: number = Math.max(0, this.activeBarWidth() - SLIDER_PAD_H * 2);
    return innerW / count;
  }

  private pillHeight(): number {
    return Math.max(20, this.barHeight() - SLIDER_PAD_V * 2);
  }

  private sliderTranslateX(): number {
    return SLIDER_PAD_H + this.activeIndex * this.slotWidth();
  }

  private selectedIndex(): number {
    const count: number = this.items.length;
    if (count <= 0) return -1;
    for (let i: number = 0; i < count; i++) {
      if (this.items[i].key === this.selectedKey) {
        return i;
      }
    }
    return 0;
  }

  private itemTextColor(index: number): ResourceColor {
    if (this.activeIndex === index) {
      return this.darkGlass ? Color.White : Tokens.accent;
    }
    return this.darkGlass ? DARK_TEXT_SECONDARY : Tokens.textSecondary;
  }

  private itemsKey(): string {
    const parts: Array<string> = [];
    for (let i: number = 0; i < this.items.length; i++) {
      const item: SegmentBarItem = this.items[i];
      parts.push(`${i}:${item.key}:${item.label}:${item.dot === true ? '1' : '0'}`);
    }
    return parts.join('|');
  }

  private hdsKey(): string {
    return `${Math.round(this.activeBarWidth())}x${Math.round(this.barHeight())}:${this.materialLevel}:${this.darkGlass ? 1 : 0}:${this.itemHeight}:${this.fontSize}:${this.itemsKey()}`;
  }

  private selectIndex(index: number): void {
    if (index < 0 || index >= this.items.length) return;
    this.animateActiveIndex(index);
    const nextKey: string = this.items[index].key;
    if (nextKey !== this.selectedKey) {
      this.onSelect(nextKey);
    }
  }

  @Builder
  private emptyTabSlot(item: SegmentBarItem, index: number) {
    Row()
      .width('100%')
      .height('100%')
      .accessibilitySelected(this.activeIndex === index)
      .accessibilityText(item.label)
  }

  @Builder
  private nativeBar() {
    HdsTabs({ index: this.activeIndex }) {
      ForEach(this.items, (item: SegmentBarItem, index: number) => {
        TabContent().tabBar(this.emptyTabSlot(item, index))
      }, (item: SegmentBarItem, index: number): string =>
        `${index}:${item.key}:${item.label}:${item.dot === true ? '1' : '0'}`)
    }
    .vertical(false)
    .barOverlap(true)
    .barPosition(BarPosition.End)
    .barWidth(this.activeBarWidth())
    .barHeight(this.barHeight())
    .barFloatingStyle(hdsFloatingStyle(this.materialLevel))
    .scrollable(false)
    .animationDuration(SLIDER_ANIM_MS)
    .width(this.activeBarWidth() + 2 * BAR_INSET)
    .height(this.barHeight() + 2 * BAR_INSET)
    .responseRegion({ x: BAR_INSET, y: BAR_INSET, width: this.activeBarWidth(), height: this.barHeight() })
    .clip(false)
    .onChange((idx: number): void => {
      this.selectIndex(idx);
    })
  }

  @Builder
  private sliderLayer() {
    Row()
      .width(this.slotWidth())
      .height(this.pillHeight())
      .borderRadius(this.pillHeight() / 2)
      .backgroundColor(this.darkGlass ? DARK_SLIDER_BG : Tokens.accentSoft)
      .position({ x: 0, y: 0 })
      .translate({ x: this.sliderTranslateX(), y: SLIDER_PAD_V })
      .animation({ duration: this.sliderReady ? SLIDER_ANIM_MS : 0, curve: Curve.FastOutSlowIn })
      .hitTestBehavior(HitTestMode.None)
      .onAppear((): void => {
        this.sliderReady = true;
      })
  }

  @Builder
  private slotContent(item: SegmentBarItem, index: number, passThrough: boolean) {
    Stack({ alignContent: Alignment.Center }) {
      Text(item.label)
        .fontSize(this.fontSize)
        .fontWeight(this.activeIndex === index ? FontWeight.Bold : FontWeight.Normal)
        .fontColor(this.itemTextColor(index))
        .maxLines(1)
        .hitTestBehavior(passThrough ? HitTestMode.None : HitTestMode.Default)
      if (item.dot === true) {
        Column() {
          Blank()
          Row()
            .width(4)
            .height(4)
            .borderRadius(2)
            .backgroundColor(this.darkGlass ? Tokens.accentOnDark : Tokens.accent)
            .hitTestBehavior(HitTestMode.None)
        }
        .width('100%')
        .height('100%')
        .padding({ bottom: 6 })
        .alignItems(HorizontalAlign.Center)
        .hitTestBehavior(HitTestMode.None)
      }
    }
    .width('100%')
    .height('100%')
    .hitTestBehavior(passThrough ? HitTestMode.None : HitTestMode.Default)
  }

  @Builder
  private nativeLabelLayer() {
    Row() {
      ForEach(this.items, (item: SegmentBarItem, index: number) => {
        Stack({ alignContent: Alignment.Center }) {
          this.slotContent(item, index, true)
        }
        .layoutWeight(1)
        .height('100%')
        .hitTestBehavior(HitTestMode.None)
      }, (item: SegmentBarItem, index: number): string =>
        `${index}:${item.key}:${item.label}:${item.dot === true ? '1' : '0'}`)
    }
    .width(this.activeBarWidth())
    .height(this.barHeight())
    .padding({ left: SLIDER_PAD_H, right: SLIDER_PAD_H })
    .alignItems(VerticalAlign.Center)
    .hitTestBehavior(HitTestMode.None)
  }

  @Builder
  private fallbackLabelLayer() {
    Row() {
      ForEach(this.items, (item: SegmentBarItem, index: number) => {
        Stack({ alignContent: Alignment.Center }) {
          this.slotContent(item, index, false)
        }
        .layoutWeight(1)
        .height('100%')
        .accessibilitySelected(this.activeIndex === index)
        .accessibilityText(item.label)
        .onClick((): void => {
          this.selectIndex(index);
        })
      }, (item: SegmentBarItem, index: number): string =>
        `${index}:${item.key}:${item.label}:${item.dot === true ? '1' : '0'}`)
    }
    .width(this.activeBarWidth())
    .height(this.barHeight())
    .padding({ left: SLIDER_PAD_H, right: SLIDER_PAD_H })
    .alignItems(VerticalAlign.Center)
  }

  build() {
    if (this.useNativeBar()) {
      Stack({ alignContent: Alignment.TopStart }) {
        if (this.items.length > 0 && this.activeBarWidth() > 0) {
          ForEach([this.hdsKey()],
            (_key: string): void => {
              Column() {
                WithTheme({ colorMode: this.darkGlass ? ThemeColorMode.DARK : ThemeColorMode.SYSTEM }) {
                  this.nativeBar()
                }
              }
              .width(this.activeBarWidth() + 2 * BAR_INSET)
              .height(this.barHeight() + 2 * BAR_INSET)
              .position({ x: -BAR_INSET, y: -BAR_INSET })
              .clip(false)
            }, (key: string): string => key)
          this.sliderLayer()
          this.nativeLabelLayer()
        }
      }
      .width(this.fitWidth ? (this.activeBarWidth() > 0 ? this.activeBarWidth() : undefined) : '100%')
      .height(this.barHeight())
      .clip(false)
      .onAreaChange((_old: Area, area: Area): void => {
        if (this.fitWidth) return;
        const w: number = Number(area.width);
        if (Number.isFinite(w) && w > 0 && Math.abs(w - this.measuredBarWidth) > 0.5) {
          this.measuredBarWidth = w;
        }
      })
    } else {
      GlassSurface({
        radius: Math.round(this.barHeight() / 2),
        fitWidth: this.fitWidth,
        translucent: this.translucent,
        interactive: false,
        darkGlass: this.darkGlass
      }) {
        Stack({ alignContent: Alignment.TopStart }) {
          if (this.items.length > 0 && this.activeBarWidth() > 0) {
            this.sliderLayer()
            this.fallbackLabelLayer()
          }
        }
        .width(this.fitWidth ? (this.activeBarWidth() > 0 ? this.activeBarWidth() : undefined) : '100%')
        .height(this.barHeight())
        .onAreaChange((_old: Area, area: Area): void => {
          if (this.fitWidth) return;
          const w: number = Number(area.width);
          if (Number.isFinite(w) && w > 0 && Math.abs(w - this.measuredBarWidth) > 0.5) {
            this.measuredBarWidth = w;
          }
        })
      }
    }
  }
}
