import uiMaterial from '@ohos.arkui.uiMaterial';
import { Motion } from '../theme/Motion';
import { Tokens } from '../theme/Tokens';
import type { MaterialLevelOption } from '../data/PreferencesModel';

const LIGHT_ACTIVE_KEY: string = 'xp_glass_light_active';
const LIGHT_GROUP_KEY: string = 'xp_glass_light_group';
const LIGHT_X_KEY: string = 'xp_glass_light_x';
const LIGHT_Y_KEY: string = 'xp_glass_light_y';
const LIGHT_REACH_VP: number = 180;
const UNSET_COORD: number = -9999;

function parseVp(value: Length | undefined): number {
  if (typeof value === 'number') return Number.isFinite(value) ? value : Number.NaN;
  if (typeof value === 'string') {
    const n: number = parseFloat(value);
    return Number.isFinite(n) ? n : Number.NaN;
  }
  return Number.NaN;
}

function publishGlassLight(active: boolean, group: string, gx: number, gy: number): void {
  if (!active || group === '' || !Number.isFinite(gx) || !Number.isFinite(gy) ||
    gx <= UNSET_COORD + 100 || gy <= UNSET_COORD + 100) {
    AppStorage.setOrCreate(LIGHT_ACTIVE_KEY, false);
    AppStorage.setOrCreate(LIGHT_GROUP_KEY, '');
    return;
  }
  AppStorage.setOrCreate(LIGHT_GROUP_KEY, group);
  AppStorage.setOrCreate(LIGHT_X_KEY, gx);
  AppStorage.setOrCreate(LIGHT_Y_KEY, gy);
  AppStorage.setOrCreate(LIGHT_ACTIVE_KEY, true);
}

function clamp(v: number, lo: number, hi: number): number {
  return Math.max(lo, Math.min(hi, v));
}

function spillStrength(
  active: boolean, activeGroup: string, myGroup: string,
  lx: number, ly: number, gx: number, gy: number, w: number, h: number
): number {
  if (!active || myGroup === '' || activeGroup !== myGroup || w <= 0 || h <= 0) return 0;
  if (!Number.isFinite(lx) || !Number.isFinite(ly) || !Number.isFinite(gx) || !Number.isFinite(gy)) return 0;
  if (gx <= UNSET_COORD + 100 || gy <= UNSET_COORD + 100) return 0;
  const nx: number = clamp(lx, gx, gx + w);
  const ny: number = clamp(ly, gy, gy + h);
  const dist: number = Math.hypot(lx - nx, ly - ny);
  if (!(dist < LIGHT_REACH_VP)) return 0;
  return Math.pow(1 - dist / LIGHT_REACH_VP, 2.2);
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

export function interactiveImmersiveMaterial(
  style: uiMaterial.ImmersiveStyle = uiMaterial.ImmersiveStyle.THIN,
  lightColor?: ResourceColor,
  enabled: boolean = true,
  materialColor?: ResourceColor,
  level: MaterialLevelOption = currentLevel()
): SystemUiMaterial | undefined {
  if (!canUseMaterial(enabled, level)) return undefined;
  const key: string = `inter:${style}:${colorKey(lightColor)}:${colorKey(materialColor)}`;
  const options: uiMaterial.ImmersiveOptions = {
    style: style,
    interactive: true,
    lightEffect: lightColor !== undefined ? { color: lightColor } : {},
    applyShadow: true
  };
  if (materialColor !== undefined) options.materialColor = materialColor;
  return cachedImmersiveMaterial(key, options);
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

  build() {
    Button({ type: ButtonType.Normal }) {
      this.content()
    }
    .width(this.fixedWidth !== undefined ? this.fixedWidth : (this.fillWidth ? '100%' : undefined))
    .height(this.fixedHeight)
    .constraintSize({ minWidth: this.minWidth, minHeight: this.minHeight })
    .borderRadius(this.radius)
    .padding(0)
    .backgroundColor(this.bgColor)
    .enabled(this.isEnabled)
    .accessibilitySelected(this.selected)
    .accessibilityText(this.a11yLabel)
    .onClick((): void => this.onTap())
  }
}

export const DARK_GLASS_TINT: string = '#6E10141C';

// Standalone glass controls use native HarmonyOS blur glass + elastic deformation + cross-glass inner white light reflection.
@Component
export struct TouchLightButton {
  @Prop fixedWidth: number | undefined = undefined;
  @Prop fixedHeight: number = 52;
  @Prop horizontalPadding: number = 0;
  @Prop darkGlass: boolean = false;
  @Prop lightGroup: string = '';
  @Prop isEnabled: boolean = true;
  @Prop a11yLabel: string = '';
  @StorageLink('xp_material_enabled') private materialEnabled: boolean = true;
  @StorageLink('xp_material_level') private materialLevel: MaterialLevelOption = 'adaptive';
  @StorageProp(LIGHT_ACTIVE_KEY) private globalLightActive: boolean = false;
  @StorageProp(LIGHT_GROUP_KEY) private globalLightGroup: string = '';
  @StorageProp(LIGHT_X_KEY) private globalLightX: number = 0;
  @StorageProp(LIGHT_Y_KEY) private globalLightY: number = 0;
  @State private pressed: boolean = false;
  @State private localX: number = 0;
  @State private localY: number = 0;
  @State private globalX: number = UNSET_COORD;
  @State private globalY: number = UNSET_COORD;
  private buttonWidth: number = 0;
  onTap: () => void = () => {};

  @Builder private emptyContent() {}
  @BuilderParam content: () => void = this.emptyContent;

  private lightEnabled(): boolean {
    return this.materialEnabled && this.materialLevel !== 'smooth';
  }

  private trackTouch(event: TouchEvent): void {
    if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
      if (this.pressed) {
        if (this.lightGroup !== '') publishGlassLight(false, '', 0, 0);
        this.getUIContext().animateTo({ curve: Motion.springQuick }, (): void => { this.pressed = false; });
      }
      return;
    }
    if (event.type === TouchType.Down) this.pressed = this.isEnabled && this.lightEnabled();
    if (!this.pressed || (event.type !== TouchType.Down && event.type !== TouchType.Move)) return;
    const touch: TouchObject = event.touches[0];
    const tx: number = clamp(touch.x, 0, Math.max(this.fixedHeight, this.buttonWidth));
    const ty: number = clamp(touch.y, 0, this.fixedHeight);
    this.localX = tx;
    this.localY = ty;
    if (this.lightGroup !== '') {
      const wx: number = Number.isFinite(touch.windowX) ? touch.windowX : this.globalX + tx;
      const wy: number = Number.isFinite(touch.windowY) ? touch.windowY : this.globalY + ty;
      publishGlassLight(true, this.lightGroup, wx, wy);
    }
  }

  private axis(value: number, length: number): number {
    return this.pressed && length > 0 ? 2 * value / length - 1 : 0;
  }

  private litFactor(): number {
    if (!this.lightEnabled()) return 0;
    if (this.pressed) return 1;
    return spillStrength(this.globalLightActive, this.globalLightGroup, this.lightGroup,
      this.globalLightX, this.globalLightY, this.globalX, this.globalY, this.buttonWidth, this.fixedHeight);
  }

  private glowCenterX(): number {
    return this.pressed ? this.localX : this.globalLightX - this.globalX;
  }

  private glowCenterY(): number {
    return this.pressed ? this.localY : this.globalLightY - this.globalY;
  }

  private glowRadius(): number {
    return this.pressed ? Math.max(this.fixedHeight * 0.94, this.buttonWidth * 0.68) : 112;
  }

  private whiteAlpha(alpha: number): string {
    const a: number = Math.max(0, Math.min(255, Math.round(alpha * 255)));
    return '#' + a.toString(16).padStart(2, '0').toUpperCase() + 'FFFFFF';
  }

  private borderRimColor(): ResourceColor {
    return this.darkGlass ? '#38FFFFFF' : $r('app.color.xp_glass_edge');
  }

  private blurOptions(): BackgroundBlurStyleOptions | undefined {
    return this.darkGlass ? { colorMode: ThemeColorMode.DARK } : undefined;
  }

  build() {
    Button({ type: ButtonType.Capsule }) {
      Row() {
        this.content()
      }
      .width(this.fixedWidth !== undefined ? '100%' : undefined)
      .height('100%')
      .padding({ left: this.horizontalPadding, right: this.horizontalPadding })
      .justifyContent(FlexAlign.Center)
      .alignItems(VerticalAlign.Center)
      .radialGradient({
        center: [this.glowCenterX(), this.glowCenterY()],
        radius: this.glowRadius(),
        colors: [
          [this.litFactor() > 0.01 ? this.whiteAlpha((this.pressed ? 0.88 : 0.62) * this.litFactor()) : Color.Transparent, 0],
          [this.litFactor() > 0.01 ? this.whiteAlpha((this.pressed ? 0.42 : 0.24) * this.litFactor()) : Color.Transparent, 0.32],
          [this.litFactor() > 0.01 ? this.whiteAlpha((this.pressed ? 0.10 : 0.05) * this.litFactor()) : Color.Transparent, 0.66],
          [Color.Transparent, 1]
        ]
      })
    }
    .width(this.fixedWidth).height(this.fixedHeight)
    .padding(0)
    .backgroundColor(this.lightEnabled()
      ? (this.darkGlass ? DARK_GLASS_TINT : Color.Transparent)
      : (this.darkGlass ? '#141A24' : Tokens.surface))
    .backgroundBlurStyle(this.lightEnabled() ? mapGlassBlurStyle(this.materialLevel) : BlurStyle.NONE, this.blurOptions())
    .border(this.lightEnabled() ? { width: 0.8, color: this.borderRimColor() } : undefined)
    .borderRadius(this.fixedHeight / 2)
    .clip(true)
    .stateEffect(!this.lightEnabled())
    .translate({ x: 1.5 * this.axis(this.localX, this.buttonWidth), y: 1.5 * this.axis(this.localY, this.fixedHeight) })
    .scale({
      x: this.pressed ? 0.94 + 0.05 * Math.abs(this.axis(this.localX, this.buttonWidth)) : 1,
      y: this.pressed ? 0.94 + 0.05 * Math.abs(this.axis(this.localY, this.fixedHeight)) : 1
    })
    .enabled(this.isEnabled)
    .accessibilityText(this.a11yLabel)
    .onAreaChange((_old: Area, area: Area): void => {
      if (!this.pressed) {
        const w: number = parseVp(area.width);
        if (Number.isFinite(w) && w > 0) this.buttonWidth = w;
        const gx: number = parseVp(area.globalPosition.x);
        const gy: number = parseVp(area.globalPosition.y);
        if (Number.isFinite(gx) && Number.isFinite(gy)) {
          this.globalX = gx;
          this.globalY = gy;
        }
      }
    })
    .onTouch((event: TouchEvent): void => this.trackTouch(event))
    .onClick((): void => this.onTap())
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
  radius: number = Tokens.radiusL;
  fillHeight: boolean = false;
  fitWidth: boolean = false; // wrap the content instead of filling the parent
  translucent: boolean = false; // header capsules: real blur, light tint, hairline edge
  darkGlass: boolean = false; // always-dark player floating menus: high-contrast frosted dark glass
  inPopup: boolean = false; // inside bindPopup: the popup window itself owns cross-window blur & fill
  opaquePanel: boolean = false; // modal panels (settings / server sheet): solid surface, no background bleed
  dialogPanel: boolean = false;
  interactive: boolean = false;
  lightGroup: string = '';
  style: uiMaterial.ImmersiveStyle = uiMaterial.ImmersiveStyle.THICK;
  @StorageLink('xp_material_enabled') private materialEnabled: boolean = true;
  @StorageLink('xp_material_level') private materialLevel: MaterialLevelOption = 'adaptive';
  @StorageProp(LIGHT_ACTIVE_KEY) private globalLightActive: boolean = false;
  @StorageProp(LIGHT_GROUP_KEY) private globalLightGroup: string = '';
  @StorageProp(LIGHT_X_KEY) private globalLightX: number = 0;
  @StorageProp(LIGHT_Y_KEY) private globalLightY: number = 0;
  @State private globalX: number = UNSET_COORD;
  @State private globalY: number = UNSET_COORD;
  private boxW: number = 0;
  private boxH: number = 0;

  private glassSpill(): number {
    if (!this.materialEnabled || this.materialLevel === 'smooth' || this.opaquePanel || this.inPopup || this.dialogPanel) return 0;
    return spillStrength(this.globalLightActive, this.globalLightGroup, this.lightGroup,
      this.globalLightX, this.globalLightY, this.globalX, this.globalY, this.boxW, this.boxH);
  }

  private spillWhite(alpha: number): string {
    const a: number = Math.max(0, Math.min(255, Math.round(alpha * 255)));
    return '#' + a.toString(16).padStart(2, '0').toUpperCase() + 'FFFFFF';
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
    if (this.interactive) {
      return interactiveImmersiveMaterial(style, undefined, true, undefined, this.materialLevel);
    }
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
      .backdropBlur(this.dialogFrosted() ? 36 : 0)
      .border({ width: 1, color: $r('app.color.xp_glass_edge') })
      .borderRadius(this.radius)
    } else if (this.activeMaterial() !== undefined) {
      Column() {
        Column() {
          this.content()
        }
        .width(this.fitWidth ? undefined : '100%')
        .height(this.fillHeight ? '100%' : undefined)
        .radialGradient({
          center: [this.globalLightX - this.globalX, this.globalLightY - this.globalY],
          radius: 118,
          colors: [
            [this.glassSpill() > 0.01 ? this.spillWhite(0.56 * this.glassSpill()) : Color.Transparent, 0],
            [this.glassSpill() > 0.01 ? this.spillWhite(0.20 * this.glassSpill()) : Color.Transparent, 0.36],
            [Color.Transparent, 1]
          ]
        })
      }
      .width(this.fitWidth ? undefined : '100%')
      .height(this.fillHeight ? '100%' : undefined)
      .backgroundColor(this.darkGlass ? DARK_GLASS_TINT : Color.Transparent)
      .backgroundBlurStyle(mapGlassBlurStyle(this.materialLevel), this.darkGlass ? { colorMode: ThemeColorMode.DARK } : undefined)
      .border(this.darkGlass
        ? { width: 0.8, color: '#38FFFFFF' }
        : { width: 0.8, color: $r('app.color.xp_glass_edge') })
      .borderRadius(this.radius)
      .clip(true)
      .systemMaterial(this.activeMaterial())
      .onAreaChange((_old: Area, area: Area): void => {
        const gx: number = parseVp(area.globalPosition.x);
        const gy: number = parseVp(area.globalPosition.y);
        if (Number.isFinite(gx) && Number.isFinite(gy)) {
          this.globalX = gx;
          this.globalY = gy;
        }
        const w: number = parseVp(area.width);
        const h: number = parseVp(area.height);
        if (Number.isFinite(w) && w > 0) this.boxW = w;
        if (Number.isFinite(h) && h > 0) this.boxH = h;
      })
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
