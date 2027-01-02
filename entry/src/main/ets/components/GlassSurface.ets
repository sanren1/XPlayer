import uiMaterial from '@ohos.arkui.uiMaterial';
import { hdsMaterial, HdsTabs, HdsTabsFloatingStyle } from '@kit.UIDesignKit';
import { TouchFeedback } from './TouchFeedback';
import { Motion } from '../theme/Motion';
import { Tokens } from '../theme/Tokens';
import type { MaterialLevelOption } from '../data/PreferencesModel';

const BAR_INSET: number = 16;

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

function mapGlassBlurStyle(level: MaterialLevelOption): BlurStyle {
  if (level === 'exquisite') return BlurStyle.COMPONENT_THICK;
  if (level === 'gentle') return BlurStyle.COMPONENT_THIN;
  return BlurStyle.COMPONENT_REGULAR;
}

export function publishMaterialPreferences(enabled: boolean, level: MaterialLevelOption): void {
  AppStorage.setOrCreate('xp_material_enabled', enabled);
  AppStorage.setOrCreate('xp_material_level', level);
}

export function mapImmersiveStyle(level: MaterialLevelOption, fallback: uiMaterial.ImmersiveStyle): uiMaterial.ImmersiveStyle {
  if (level === 'exquisite') return fallback === uiMaterial.ImmersiveStyle.THIN
    ? uiMaterial.ImmersiveStyle.REGULAR : uiMaterial.ImmersiveStyle.THICK;
  if (level === 'gentle') return uiMaterial.ImmersiveStyle.THIN;
  return fallback;
}

export function canUseMaterial(enabled: boolean, level: MaterialLevelOption): boolean {
  return enabled && level !== 'smooth' && uiMaterial.isImmersiveMaterialSupported() &&
    uiMaterial.getGlobalMaterialLevel() !== uiMaterial.MaterialLevel.SMOOTH;
}

function currentLevel(): MaterialLevelOption {
  return AppStorage.get<MaterialLevelOption>('xp_material_level') ?? 'adaptive';
}

const materialCache: Map<string, uiMaterial.ImmersiveMaterial> = new Map<string, uiMaterial.ImmersiveMaterial>();

function colorKey(color: ResourceColor | undefined): string {
  if (color === undefined) return 'none';
  if (typeof color === 'string' || typeof color === 'number') return String(color);
  const res: Resource = color as Resource;
  const params: string = res.params !== undefined ? res.params.join(',') : '';
  return `res:${res.id}:${params}`;
}

function cachedImmersiveMaterial(
  key: string,
  options: uiMaterial.ImmersiveOptions
): uiMaterial.ImmersiveMaterial {
  const existing: uiMaterial.ImmersiveMaterial | undefined = materialCache.get(key);
  if (existing !== undefined) return existing;
  const created: uiMaterial.ImmersiveMaterial = new uiMaterial.ImmersiveMaterial(options);
  materialCache.set(key, created);
  return created;
}

export function immersiveMaterial(
  style: uiMaterial.ImmersiveStyle,
  materialColor?: ResourceColor,
  level: MaterialLevelOption = currentLevel(),
  receiveLight: boolean = false
): SystemUiMaterial | undefined {
  if (!canUseMaterial(true, level)) return undefined;
  const key: string = `static:${style}:${colorKey(materialColor)}:${receiveLight ? 'lit' : 'plain'}`;
  const options: uiMaterial.ImmersiveOptions = {
    style: style,
    applyShadow: true
  };
  if (materialColor !== undefined) options.materialColor = materialColor;
  if (receiveLight) options.lightEffect = {};
  return cachedImmersiveMaterial(key, options);
}

export function immersiveMenuMaterial(
  enabled: boolean = true,
  level: MaterialLevelOption = currentLevel()
): SystemUiMaterial | undefined {
  if (!enabled) return undefined;
  return immersiveMaterial(mapImmersiveStyle(level, uiMaterial.ImmersiveStyle.THICK), undefined, level);
}

@Component
export struct ImmersivePressSurface {
  @Prop bgColor: ResourceColor = Color.Transparent;
  @Prop radius: number = Tokens.radiusM;
  @Prop fillWidth: boolean = false;
  @Prop fixedWidth: number | undefined = undefined;
  @Prop fixedHeight: number | undefined = undefined;
  @Prop minWidth: number = Tokens.touchMin;
  @Prop minHeight: number = Tokens.touchMin;
  @Prop selected: boolean = false;
  @Prop isEnabled: boolean = true;
  @Prop a11yLabel: string = '';
  onTap: () => void = () => {};

  @Builder
  private emptyContent() {
  }

  @BuilderParam content: () => void = this.emptyContent;
  private touchFeedback: TouchFeedback | undefined = undefined;

  aboutToAppear(): void {
    this.touchFeedback = new TouchFeedback(this.getUIContext());
  }

  private ensureTouchFeedback(): TouchFeedback {
    if (this.touchFeedback === undefined) {
      this.touchFeedback = new TouchFeedback(this.getUIContext());
    }
    return this.touchFeedback;
  }

  build() {
    Button({ type: ButtonType.Normal }) {
      Stack({ alignContent: Alignment.Center }) {
        this.content()
      }
      .width(this.fillWidth ? '100%' : undefined)
      .height(this.fixedHeight !== undefined ? '100%' : undefined)
    }
    .width(this.fixedWidth !== undefined ? this.fixedWidth : (this.fillWidth ? '100%' : undefined))
    .height(this.fixedHeight)
    .constraintSize({ minWidth: this.minWidth, minHeight: this.minHeight })
    .borderRadius(this.radius)
    .padding(0)
    .backgroundColor(this.bgColor)
    .attributeModifier(this.ensureTouchFeedback())
    .enabled(this.isEnabled)
    .accessibilitySelected(this.selected)
    .accessibilityText(this.a11yLabel)
    .onClick((): void => this.onTap())
  }
}

export const DARK_GLASS_TINT: string = '#6E10141C';

@Component
export struct TouchLightButton {
  @Prop fixedWidth: number | undefined = undefined;
  @Prop fixedHeight: number = 52;
  @Prop horizontalPadding: number = 0;
  @Prop darkGlass: boolean = false;
  @Prop isEnabled: boolean = true;
  @Prop interactive: boolean = true;
  @Prop a11yLabel: string = '';
  @StorageLink('xp_material_enabled') private materialEnabled: boolean = true;
  @StorageLink('xp_material_level') private materialLevel: MaterialLevelOption = 'adaptive';
  @State private measuredWidth: number = 0;
  onTap: () => void = () => {};

  @Builder private emptyContent() {}
  @BuilderParam content: () => void = this.emptyContent;

  private floatingStyle(): HdsTabsFloatingStyle {
    return hdsFloatingStyle(this.materialLevel);
  }

  private resolvedWidth(): number | undefined {
    return this.fixedWidth !== undefined
      ? this.fixedWidth
      : (this.measuredWidth > 0 ? Math.ceil(this.measuredWidth) : this.fixedHeight);
  }

  @Builder private tabLabel() {
    Stack({ alignContent: Alignment.Center }) {
      this.content()
    }
    .width('100%')
    .height('100%')
    .padding(0)
    .accessibilityText(this.a11yLabel)
  }

  @Builder private nativeBar(widthVp: number) {
    HdsTabs({ index: 0 }) {
      TabContent().tabBar(this.tabLabel())
    }
    .vertical(false).barOverlap(true).barPosition(BarPosition.End)
    .barWidth(widthVp).barHeight(this.fixedHeight)
    .barFloatingStyle(this.floatingStyle())
    .scrollable(false)
    .width(widthVp + 2 * BAR_INSET).height(this.fixedHeight + 2 * BAR_INSET)
    .responseRegion({ x: BAR_INSET, y: BAR_INSET, width: widthVp, height: this.fixedHeight })
    .clip(false)
    .enabled(this.isEnabled)
    .hitTestBehavior(this.interactive ? HitTestMode.Default : HitTestMode.None)
    .accessibilityText(this.a11yLabel)
    .onTabBarClick((): void => { if (this.isEnabled && this.interactive) this.onTap(); })
  }

  build() {
    if (canUseMaterial(this.materialEnabled, this.materialLevel) && this.darkGlass) {
      Button({ type: ButtonType.Capsule, stateEffect: true }) {
        this.content()
      }
      .width(this.fixedWidth)
      .height(this.fixedHeight)
      .constraintSize({ minWidth: this.fixedWidth ?? this.fixedHeight })
      .padding(this.horizontalPadding > 0 ? { left: this.horizontalPadding, right: this.horizontalPadding, top: 0, bottom: 0 } : 0)
      .backgroundColor(DARK_GLASS_TINT)
      .border({ width: 0.8, color: '#38FFFFFF' })
      .systemMaterial(immersiveMaterial(
        mapImmersiveStyle(this.materialLevel, uiMaterial.ImmersiveStyle.REGULAR),
        DARK_GLASS_TINT,
        this.materialLevel,
        true
      ))
      .enabled(this.isEnabled)
      .hitTestBehavior(this.interactive ? HitTestMode.Default : HitTestMode.None)
      .accessibilityText(this.a11yLabel)
      .onClick((): void => { if (this.interactive) this.onTap(); })
    } else if (canUseMaterial(this.materialEnabled, this.materialLevel)) {
      // Only the bar owns layout and input. The inset lets the native press animation extend beyond it.
      Stack({ alignContent: Alignment.TopStart }) {
        if (this.fixedWidth === undefined) {
          Scroll() {
            Row() {
              this.content()
            }
            .padding({ left: this.horizontalPadding, right: this.horizontalPadding })
            .constraintSize({ minWidth: this.fixedHeight })
            .onAreaChange((_old: Area, area: Area): void => {
              const nextW: number = Math.ceil(Number(area.width));
              if (nextW > 0 && nextW !== Math.ceil(this.measuredWidth)) {
                this.measuredWidth = nextW;
              }
            })
          }
          .scrollable(ScrollDirection.Horizontal)
          .scrollBar(BarState.Off)
          .width(1)
          .height(this.fixedHeight)
          .position({ x: 0, y: 0 })
          .visibility(Visibility.Hidden)
          .focusable(false)
          .hitTestBehavior(HitTestMode.None)
          .accessibilityLevel('no-hide-descendants')
        }
        if (this.fixedWidth !== undefined || this.measuredWidth > 0) {
          ForEach([`${Math.ceil(this.fixedWidth ?? this.measuredWidth)}x${this.fixedHeight}:${this.materialLevel}:${this.darkGlass ? 1 : 0}`],
            (_key: string): void => {
              Column() {
                WithTheme({ colorMode: this.darkGlass ? ThemeColorMode.DARK : ThemeColorMode.SYSTEM }) {
                  this.nativeBar(Math.ceil(this.fixedWidth ?? this.measuredWidth))
                }
              }
              .width(Math.ceil(this.fixedWidth ?? this.measuredWidth) + 2 * BAR_INSET)
              .height(this.fixedHeight + 2 * BAR_INSET)
              .position({ x: -BAR_INSET, y: -BAR_INSET })
              .clip(false)
            }, (key: string): string => key)
        }
      }
      .width(this.resolvedWidth()).height(this.fixedHeight)
      .hitTestBehavior(this.interactive ? HitTestMode.Default : HitTestMode.None)
      .clip(false)
    } else {
      Button({ type: ButtonType.Capsule }) {
        this.content()
      }
      .width(this.fixedWidth).height(this.fixedHeight)
      .padding(this.horizontalPadding > 0 ? { left: this.horizontalPadding, right: this.horizontalPadding, top: 0, bottom: 0 } : 0)
      .backgroundColor(this.darkGlass ? '#141A24' : Tokens.surface)
      .enabled(this.isEnabled)
      .hitTestBehavior(this.interactive ? HitTestMode.Default : HitTestMode.None)
      .accessibilityText(this.a11yLabel)
      .onClick((): void => { if (this.interactive) this.onTap(); })
    }
  }
}

@Component
export struct DialogCloseButton {
  @Prop a11yLabel: string = '关闭';
  @Prop darkGlass: boolean = false;
  @Prop isEnabled: boolean = true;
  onClose: () => void = () => {};

  build() {
    TouchLightButton({
      fixedWidth: Tokens.touchMin, fixedHeight: Tokens.touchMin, darkGlass: this.darkGlass,
      a11yLabel: this.a11yLabel, isEnabled: this.isEnabled, onTap: (): void => this.onClose()
    }) {
      SymbolGlyph($r('sys.symbol.xmark')).fontSize(20).fontWeight(FontWeight.Bold)
        .fontColor([this.darkGlass ? Color.White : Tokens.text])
        .accessibilityLevel('no')
    }
  }
}

@Component
export struct GlassSurface {
  @Prop radius: number = Tokens.radiusL;
  fillHeight: boolean = false;
  @Prop fitWidth: boolean = false; // wrap the content instead of filling the parent
  translucent: boolean = false; // header capsules: real blur, light tint, hairline edge
  darkGlass: boolean = false; // always-dark player floating menus: high-contrast frosted dark glass
  inPopup: boolean = false; // inside bindPopup: the popup window itself owns cross-window blur & fill
  opaquePanel: boolean = false; // modal panels (settings / server sheet): solid surface, no background bleed
  dialogPanel: boolean = false;
  interactive: boolean = false;
  style: uiMaterial.ImmersiveStyle = uiMaterial.ImmersiveStyle.THICK;
  @StorageLink('xp_material_enabled') private materialEnabled: boolean = true;
  @StorageLink('xp_material_level') private materialLevel: MaterialLevelOption = 'adaptive';
  @State private capsuleWidth: number = 0;
  @State private capsuleHeight: number = 0;
  private touchFeedback: TouchFeedback | undefined = undefined;

  aboutToAppear(): void {
    this.touchFeedback = new TouchFeedback(this.getUIContext(), this.interactive);
  }

  private ensureTouchFeedback(): TouchFeedback {
    if (this.touchFeedback === undefined) {
      this.touchFeedback = new TouchFeedback(this.getUIContext(), this.interactive);
    }
    return this.touchFeedback;
  }

  private updateCapsuleSize(area: Area): void {
    const w: number = Math.ceil(Number(area.width));
    const h: number = Math.ceil(Number(area.height));
    if (!(w > 0 && h > 0)) return;
    if (Math.abs(w - this.capsuleWidth) <= 1 && Math.abs(h - this.capsuleHeight) <= 1) return;
    this.capsuleWidth = w;
    this.capsuleHeight = h;
  }

  @Builder private capsuleLabel(widthVp: number) {
    Column() {
      this.content()
    }
    .width(widthVp)
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
  }

  @Builder private nativeCapsule(widthVp: number, heightVp: number) {
    HdsTabs({ index: 0 }) {
      TabContent().tabBar(this.capsuleLabel(widthVp))
    }
    .vertical(false).barOverlap(true).barPosition(BarPosition.End)
    .barWidth(widthVp).barHeight(heightVp)
    .barFloatingStyle(hdsFloatingStyle(this.materialLevel))
    .scrollable(false)
    .width(widthVp + 2 * BAR_INSET).height(heightVp + 2 * BAR_INSET)
    .responseRegion({ x: BAR_INSET, y: BAR_INSET, width: widthVp, height: heightVp })
    .clip(false)
  }

  private activeMaterial(): SystemUiMaterial | undefined {
    // Dialog windows can render the immersive tint without blurring the page behind it.
    if (!this.materialEnabled || this.dialogPanel || this.opaquePanel || this.inPopup) return undefined;
    if (this.darkGlass) {
      return immersiveMaterial(
        mapImmersiveStyle(this.materialLevel, uiMaterial.ImmersiveStyle.REGULAR),
        DARK_GLASS_TINT, this.materialLevel, true
      );
    }
    const baseStyle: uiMaterial.ImmersiveStyle = this.translucent
      ? uiMaterial.ImmersiveStyle.REGULAR
      : this.style;
    const style: uiMaterial.ImmersiveStyle = mapImmersiveStyle(this.materialLevel, baseStyle);
    return immersiveMaterial(style, undefined, this.materialLevel, true);
  }

  private dialogFrosted(): boolean {
    return this.dialogPanel && canUseMaterial(this.materialEnabled, this.materialLevel);
  }

  private resolvedBg(): ResourceColor {
    if (this.inPopup) return Color.Transparent;
    return this.darkGlass ? '#141A24' : $r('app.color.xp_surface');
  }

  @Builder
  private emptyContent() {
  }

  @BuilderParam content: () => void = this.emptyContent;

  build() {
    if (this.dialogPanel) {
      Column() {
        this.content()
      }
      .width(this.fitWidth ? undefined : '100%')
      .height(this.fillHeight ? '100%' : undefined)
      .backgroundColor(this.dialogFrosted() ? Tokens.dialogTint : Tokens.panel)
      .backgroundBlurStyle(this.dialogFrosted() ? mapGlassBlurStyle(this.materialLevel) : BlurStyle.NONE)
      .border(this.dialogFrosted() ? { width: 0.8, color: $r('app.color.xp_glass_edge') } : undefined)
      .borderRadius(this.radius)
      .clip(true)
    } else if (this.activeMaterial() !== undefined && this.translucent && this.interactive && !this.darkGlass) {
      Stack({ alignContent: Alignment.TopStart }) {
        if (this.fitWidth) {
          Column() {
            this.content()
          }
          .height(this.fillHeight ? '100%' : undefined)
          .visibility(Visibility.Hidden)
          .accessibilityLevel('no-hide-descendants')
          .onAreaChange((_old: Area, area: Area): void => { this.updateCapsuleSize(area); })
        }
        if (this.capsuleWidth > 0 && this.capsuleHeight > 0) {
          ForEach([`${this.capsuleWidth}x${this.capsuleHeight}:${this.materialLevel}:${this.darkGlass ? 1 : 0}`],
            (_key: string): void => {
              Column() {
                WithTheme({ colorMode: this.darkGlass ? ThemeColorMode.DARK : ThemeColorMode.SYSTEM }) {
                  this.nativeCapsule(this.capsuleWidth, this.capsuleHeight)
                }
              }
              .width(this.capsuleWidth + 2 * BAR_INSET)
              .height(this.capsuleHeight + 2 * BAR_INSET)
              .position({ x: -BAR_INSET, y: -BAR_INSET })
              .clip(false)
            }, (key: string): string => key)
        }
      }
      .width(this.fitWidth ? undefined : '100%')
      .height(this.fillHeight ? '100%' : (this.capsuleHeight > 0 ? this.capsuleHeight : undefined))
      .constraintSize(this.fitWidth ? { maxWidth: '100%' } : (this.fillHeight ? undefined : { minHeight: this.radius * 2 }))
      .clip(false)
      .onAreaChange((_old: Area, area: Area): void => {
        if (!this.fitWidth) this.updateCapsuleSize(area);
      })
    } else if (this.activeMaterial() !== undefined) {
      Column() {
        this.content()
      }
      .width(this.fitWidth ? undefined : '100%')
      .height(this.fillHeight ? '100%' : undefined)
      .backgroundColor(this.darkGlass ? DARK_GLASS_TINT : Color.Transparent)
      .border(this.darkGlass
        ? { width: 0.8, color: '#38FFFFFF' }
        : { width: 0.8, color: $r('app.color.xp_glass_edge') })
      .borderRadius(this.radius)
      .clip(true)
      .systemMaterial(this.activeMaterial())
      .attributeModifier(this.ensureTouchFeedback())
    } else {
      Column() {
        this.content()
      }
      .width(this.fitWidth ? undefined : '100%')
      .height(this.fillHeight ? '100%' : undefined)
      .backgroundColor(this.resolvedBg())
      .borderRadius(this.radius)
    }
  }
}
