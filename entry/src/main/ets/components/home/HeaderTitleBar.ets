import { Motion } from '../../theme/Motion';
import { Tokens } from '../../theme/Tokens';
import { GlassSurface, TouchLightButton } from '../GlassSurface';

export const HEADER_BAR_HEIGHT_VP: number = 52;
const TITLE_LINE_VP: number = 20;
const SECOND_LINE_VP: number = 24;
const MIN_CAPSULE_WIDTH_VP: number = 108;
const TEXT_SLIDE_OFFSET_VP: number = 8;

@Component
export struct HeaderTitleBar {
  @Prop depth: number = 0;
  @Prop @Watch('onHeaderChanged') title: string = '';
  @Prop @Watch('onHeaderChanged') pathKey: string = '';
  @Prop subtitle: string = '';
  @Prop measureSubtitle: string = '';
  @Prop showSecondLine: boolean = true;
  @Prop useCustomSecondLine: boolean = false;
  @Prop showBack: boolean = false;
  @Prop showSidebarButton: boolean = false;
  @Prop titleClickable: boolean = false;
  onBack: () => void = () => {};
  onShowSidebar: () => void = () => {};
  onTitleTap: () => void = () => {};

  @State private targetCapsuleWidth: number = 0;
  @State private compactPadding: boolean = false;
  @State private textOpacity: number = 1;
  @State private textOffsetX: number = 0;

  private availableWidth: number = 0;
  private measuredWidth: number = 0;
  private prevDepth: number = 0;
  private prevPathKey: string = '';
  private prevTitle: string = '';
  private textAnimRevision: number = 0;
  private initialized: boolean = false;
  private alive: boolean = true;
  private pendingHeaderChange: boolean = false;

  @Builder
  private emptySecondLine() {
  }

  @BuilderParam secondLine: () => void = this.emptySecondLine;

  aboutToAppear(): void {
    this.alive = true;
    this.prevDepth = this.depth;
    this.prevPathKey = this.pathKey;
    this.prevTitle = this.title;
    this.initialized = true;
  }

  aboutToDisappear(): void {
    this.alive = false;
  }

  private onHeaderChanged(): void {
    if (!this.initialized) {
      this.prevDepth = this.depth;
      this.prevPathKey = this.pathKey;
      this.prevTitle = this.title;
      return;
    }
    if (this.pendingHeaderChange) {
      return;
    }
    this.pendingHeaderChange = true;
    void Promise.resolve().then((): void => {
      this.pendingHeaderChange = false;
      if (!this.alive) return;
      if (this.pathKey === this.prevPathKey && this.title === this.prevTitle) {
        this.prevDepth = this.depth;
        return;
      }
      const startOffset: number = this.depth >= this.prevDepth ? TEXT_SLIDE_OFFSET_VP : -TEXT_SLIDE_OFFSET_VP;
      this.prevDepth = this.depth;
      this.prevPathKey = this.pathKey;
      this.prevTitle = this.title;
      const rev: number = ++this.textAnimRevision;
      this.textOpacity = 0.2;
      this.textOffsetX = startOffset;
      this.getUIContext().animateTo({ curve: Motion.springQuick }, (): void => {
        if (!this.alive || rev !== this.textAnimRevision) return;
        this.textOpacity = 1;
        this.textOffsetX = 0;
      });
    });
  }

  private updateAvailableWidth(width: number): void {
    if (!(width > 0) || Math.abs(width - this.availableWidth) <= 0.5) return;
    this.availableWidth = width;
    this.compactPadding = width > 0 && width < 156;
    this.recomputeCapsuleWidth();
  }

  private updateMeasuredWidth(width: number): void {
    if (!(width > 0) || Math.abs(width - this.measuredWidth) <= 0.5) return;
    this.measuredWidth = width;
    this.recomputeCapsuleWidth();
  }

  private recomputeCapsuleWidth(): void {
    if (this.measuredWidth <= 0) {
      if (this.availableWidth <= 0) return;
      const fallback: number = Math.ceil(Math.min(Math.max(MIN_CAPSULE_WIDTH_VP, this.availableWidth), this.availableWidth));
      if (fallback > 0 && Math.abs(fallback - this.targetCapsuleWidth) > 1) {
        this.targetCapsuleWidth = fallback;
      }
      return;
    }
    const desired: number = Math.max(MIN_CAPSULE_WIDTH_VP, this.measuredWidth);
    const clamped: number = this.availableWidth > 0 ? Math.min(desired, this.availableWidth) : desired;
    const rounded: number = Math.ceil(clamped);
    if (Math.abs(rounded - this.targetCapsuleWidth) <= 1) return;
    this.targetCapsuleWidth = rounded;
  }

  @Builder
  private measureCapsuleContent() {
    Row() {
      Column() {
        Text(this.title)
          .fontSize(Tokens.fontTitle)
          .fontWeight(FontWeight.Medium)
          .maxLines(1)
          .height(TITLE_LINE_VP)
        if (this.showSecondLine) {
          if (this.useCustomSecondLine) {
            if (this.measureSubtitle.length > 0) {
              Text(this.measureSubtitle)
                .fontSize(Tokens.fontCaption)
                .maxLines(1)
                .height(SECOND_LINE_VP)
            }
          } else if (this.subtitle.length > 0) {
            Text(this.subtitle)
              .fontSize(Tokens.fontCaption)
              .maxLines(1)
              .height(SECOND_LINE_VP)
          }
        }
      }
      .constraintSize({ minWidth: MIN_CAPSULE_WIDTH_VP })
      .alignItems(HorizontalAlign.Start)
      .padding({
        left: this.compactPadding ? Tokens.space3 : Tokens.space4,
        right: this.compactPadding ? Tokens.space3 : Tokens.space4
      })
    }
    .height(HEADER_BAR_HEIGHT_VP)
    .alignItems(VerticalAlign.Center)
    .opacity(0)
    .hitTestBehavior(HitTestMode.None)
    .accessibilityLevel('no-hide-descendants')
    .position({ x: 0, y: 0 })
    .onAreaChange((_old: Area, area: Area): void => {
      this.updateMeasuredWidth(Number(area.width));
    })
  }

  @Builder
  private visibleCapsuleContent() {
    Row() {
      Column() {
        Text(this.title)
          .fontSize(Tokens.fontTitle)
          .fontWeight(FontWeight.Medium)
          .fontColor(Tokens.text)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .height(TITLE_LINE_VP)
        if (this.showSecondLine) {
          if (this.useCustomSecondLine) {
            this.secondLine()
          } else if (this.subtitle.length > 0) {
            Text(this.subtitle)
              .fontSize(Tokens.fontCaption)
              .fontColor(Tokens.textSecondary)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .height(SECOND_LINE_VP)
          }
        }
      }
      .constraintSize({ minWidth: 0, maxWidth: '100%' })
      .alignItems(HorizontalAlign.Start)
      .padding({
        left: this.compactPadding ? Tokens.space3 : Tokens.space4,
        right: this.compactPadding ? Tokens.space3 : Tokens.space4
      })
      .opacity(this.textOpacity)
      .translate({ x: this.textOffsetX })
      .clip(true)
    }
    .constraintSize({ minWidth: 0, maxWidth: '100%' })
    .height('100%')
    .alignItems(VerticalAlign.Center)
    .onClick((): void => {
      if (this.titleClickable) this.onTitleTap();
    })
  }

  build() {
    Row() {
      Row() {
        TouchLightButton({
          fixedWidth: HEADER_BAR_HEIGHT_VP,
          fixedHeight: HEADER_BAR_HEIGHT_VP,
          a11yLabel: '返回',
          isEnabled: this.showBack,
          onTap: (): void => this.onBack()
        }) {
          SymbolGlyph($r('sys.symbol.chevron_left'))
            .fontSize(22)
            .fontWeight(FontWeight.Bold)
            .fontColor([Tokens.text])
        }
      }
      .width(this.showBack ? HEADER_BAR_HEIGHT_VP : 0)
      .height(HEADER_BAR_HEIGHT_VP)
      .margin({ right: this.showBack ? Tokens.space3 : 0 })
      .opacity(this.showBack ? 1 : 0)
      .scale(this.showBack ? { x: 1, y: 1 } : { x: 0.72, y: 0.72 })
      .clip(!this.showBack)
      .flexShrink(0)
      .hitTestBehavior(this.showBack ? HitTestMode.Default : HitTestMode.None)
      .accessibilityLevel(this.showBack ? 'auto' : 'no-hide-descendants')
      .animation({ curve: Motion.springQuick })

      Row() {
        TouchLightButton({
          fixedWidth: HEADER_BAR_HEIGHT_VP,
          fixedHeight: HEADER_BAR_HEIGHT_VP,
          a11yLabel: '显示侧栏',
          isEnabled: this.showSidebarButton,
          onTap: (): void => this.onShowSidebar()
        }) {
          SymbolGlyph($r('sys.symbol.line_3_horizontal'))
            .fontSize(22)
            .fontWeight(FontWeight.Bold)
            .fontColor([Tokens.text])
        }
      }
      .width(this.showSidebarButton ? HEADER_BAR_HEIGHT_VP : 0)
      .height(HEADER_BAR_HEIGHT_VP)
      .margin({ right: this.showSidebarButton ? Tokens.space3 : 0 })
      .opacity(this.showSidebarButton ? 1 : 0)
      .scale(this.showSidebarButton ? { x: 1, y: 1 } : { x: 0.72, y: 0.72 })
      .clip(!this.showSidebarButton)
      .flexShrink(0)
      .hitTestBehavior(this.showSidebarButton ? HitTestMode.Default : HitTestMode.None)
      .accessibilityLevel(this.showSidebarButton ? 'auto' : 'no-hide-descendants')
      .animation({ curve: Motion.springQuick })

      Row() {
        Stack({ alignContent: Alignment.Start }) {
          this.measureCapsuleContent()
          Row() {
            GlassSurface({
              radius: HEADER_BAR_HEIGHT_VP / 2,
              fillHeight: true,
              fitWidth: this.targetCapsuleWidth <= 0,
              translucent: true,
              interactive: true
            }) {
              this.visibleCapsuleContent()
            }
          }
          .width(this.targetCapsuleWidth > 0 ? this.targetCapsuleWidth : undefined)
          .height(HEADER_BAR_HEIGHT_VP)
          .animation({ curve: Motion.springQuick })
        }
        .width('100%')
        .height(HEADER_BAR_HEIGHT_VP)
        .clip(false)
      }
      .layoutWeight(1)
      .height(HEADER_BAR_HEIGHT_VP)
      .justifyContent(FlexAlign.Start)
      .onAreaChange((_old: Area, area: Area): void => {
        this.updateAvailableWidth(Number(area.width));
      })
    }
    .width('100%')
    .height(HEADER_BAR_HEIGHT_VP)
    .alignItems(VerticalAlign.Center)
  }
}
