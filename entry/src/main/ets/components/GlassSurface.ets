import uiMaterial from '@ohos.arkui.uiMaterial';
import { hdsEffect } from '@kit.UIDesignKit';
import { Motion } from '../theme/Motion';
import { Tokens } from '../theme/Tokens';
import type { MaterialLevelOption } from '../data/PreferencesModel';

export function publishMaterialPreferences(enabled: boolean, level: MaterialLevelOption): void {
  AppStorage.setOrCreate('xp_material_enabled', enabled);
  AppStorage.setOrCreate('xp_material_level', level);
}

function mapImmersiveStyle(level: MaterialLevelOption, fallback: uiMaterial.ImmersiveStyle): uiMaterial.ImmersiveStyle {
  if (level === 'exquisite') return fallback === uiMaterial.ImmersiveStyle.THIN
    ? uiMaterial.ImmersiveStyle.REGULAR : uiMaterial.ImmersiveStyle.ULTRA_THICK;
  if (level === 'gentle') return uiMaterial.ImmersiveStyle.THIN;
  if (level === 'smooth') return uiMaterial.ImmersiveStyle.THIN;
  return fallback;
}

function mapBlurStyle(level: MaterialLevelOption): BlurStyle {
  if (level === 'exquisite') return BlurStyle.COMPONENT_ULTRA_THICK;
  if (level === 'gentle') return BlurStyle.COMPONENT_REGULAR;
  if (level === 'smooth') return BlurStyle.COMPONENT_THIN;
  return BlurStyle.COMPONENT_THICK;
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

export function isNativeInteractiveSupported(enabled: boolean = true): boolean {
  return enabled && uiMaterial.isImmersiveMaterialSupported();
}

export function immersiveMaterial(
  style: uiMaterial.ImmersiveStyle,
  materialColor?: ResourceColor
): SystemUiMaterial | undefined {
  if (!uiMaterial.isImmersiveMaterialSupported() ||
    uiMaterial.getGlobalMaterialLevel() === uiMaterial.MaterialLevel.SMOOTH) return undefined;
  const key: string = `static:${style}:${colorKey(materialColor)}`;
  const options: uiMaterial.ImmersiveOptions = materialColor !== undefined
    ? { style: style, materialColor: materialColor }
    : { style: style };
  return cachedImmersiveMaterial(key, options);
}

export function immersiveMenuMaterial(enabled: boolean = true): SystemUiMaterial | undefined {
  if (!enabled) return undefined;
  return immersiveMaterial(uiMaterial.ImmersiveStyle.THICK);
}

export function interactiveImmersiveMaterial(
  style: uiMaterial.ImmersiveStyle = uiMaterial.ImmersiveStyle.THIN,
  lightColor?: ResourceColor,
  enabled: boolean = true,
  materialColor?: ResourceColor
): SystemUiMaterial | undefined {
  if (!enabled || !uiMaterial.isImmersiveMaterialSupported()) return undefined;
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

let cachedPointLightOn: VisualEffect | undefined = undefined;
let cachedPointLightOff: VisualEffect | undefined = undefined;

export function interactivePointLight(pressed: boolean, enabled: boolean = true): VisualEffect | undefined {
  if (!enabled) return undefined;
  if (pressed) {
    if (cachedPointLightOn === undefined) {
      cachedPointLightOn = new hdsEffect.HdsEffectBuilder()
        .pointLight({
          sourceType: hdsEffect.PointLightSourceType.BRIGHT,
          illuminatedType: hdsEffect.PointLightIlluminatedType.BORDER_CONTENT
        })
        .buildEffect();
    }
    return cachedPointLightOn;
  }
  if (cachedPointLightOff === undefined) {
    cachedPointLightOff = new hdsEffect.HdsEffectBuilder()
      .pointLight({
        sourceType: hdsEffect.PointLightSourceType.NONE,
        illuminatedType: hdsEffect.PointLightIlluminatedType.NONE
      })
      .buildEffect();
  }
  return cachedPointLightOff;
}

/**
 * Interactive tactile surface with true finger-following radial focal glow + directional
 * elastic deformation (tracks Down & Move across the button area, plus HDS pointLight border).
 */
@Component
export struct ImmersivePressSurface {
  @Prop bgColor: ResourceColor = Color.Transparent;
  @Prop radius: number = Tokens.radiusM;
  @Prop fillWidth: boolean = false;
  @Prop fixedWidth: number | undefined = undefined;
  @Prop fixedHeight: number | undefined = undefined;
  @Prop minWidth: number = Tokens.touchMin;
  @Prop minHeight: number = Tokens.touchMin;
  @Prop isEnabled: boolean = true;
  @Prop a11yLabel: string = '';
  @Prop glowColor: ResourceColor = $r('app.color.xp_press_glow');
  @Prop glowMidColor: ResourceColor = $r('app.color.xp_press_glow_mid');
  @StorageLink('xp_material_enabled') private materialEnabled: boolean = true;
  onTap: () => void = () => {};

  @State private pressed: boolean = false;
  @State private touchX: number = 0;
  @State private touchY: number = 0;
  @State private boxW: number = 48;
  @State private boxH: number = 48;

  @Builder
  private emptyContent() {
  }

  @BuilderParam content: () => void = this.emptyContent;

  private normX(): number {
    if (this.boxW <= 1) return 0;
    return Math.max(-1, Math.min(1, (this.touchX - this.boxW / 2) / (this.boxW / 2)));
  }

  private normY(): number {
    if (this.boxH <= 1) return 0;
    return Math.max(-1, Math.min(1, (this.touchY - this.boxH / 2) / (this.boxH / 2)));
  }

  private shiftX(): number {
    return this.pressed && this.materialEnabled ? this.normX() * 4.5 : 0;
  }

  private shiftY(): number {
    return this.pressed && this.materialEnabled ? this.normY() * 4.5 : 0;
  }

  private scaleX(): number {
    if (!this.pressed) return 1;
    if (!this.materialEnabled) return 0.96;
    // Slight elastic stretch along the dragged axis, subtle compression on the perpendicular axis.
    const ax: number = Math.abs(this.normX());
    const ay: number = Math.abs(this.normY());
    return 0.96 + ax * 0.06 - ay * 0.025;
  }

  private scaleY(): number {
    if (!this.pressed) return 1;
    if (!this.materialEnabled) return 0.96;
    const ax: number = Math.abs(this.normX());
    const ay: number = Math.abs(this.normY());
    return 0.96 + ay * 0.06 - ax * 0.025;
  }

  private glowRadius(): number {
    const edgeBoost: number = Math.min(1, Math.hypot(this.normX(), this.normY()));
    return Math.max(38, Math.max(this.boxW, this.boxH) * (0.78 + edgeBoost * 0.28));
  }

  private updateTouch(event: TouchEvent): void {
    if (!this.isEnabled) return;
    if (event.type === TouchType.Down || event.type === TouchType.Move) {
      if (event.touches.length > 0) {
        this.touchX = event.touches[0].x;
        this.touchY = event.touches[0].y;
      }
      this.pressed = true;
    } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
      this.pressed = false;
    }
  }

  @Builder
  private glowOverlay() {
    if (this.materialEnabled) {
      Column()
        .width('100%')
        .height('100%')
        .borderRadius(this.radius)
        .radialGradient({
          center: [this.touchX, this.touchY],
          radius: this.glowRadius(),
          colors: [
            [this.glowColor, 0.0],
            [this.glowMidColor, 0.45],
            ['#00FFFFFF', 1.0]
          ]
        })
        .opacity(this.pressed ? 1 : 0)
        .animation({ duration: this.pressed ? 80 : 220, curve: Curve.EaseOut })
        .hitTestBehavior(HitTestMode.None)
    }
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      this.content()
    }
    .width(this.fixedWidth !== undefined ? this.fixedWidth : (this.fillWidth ? '100%' : undefined))
    .height(this.fixedHeight)
    .constraintSize({ minWidth: this.minWidth, minHeight: this.minHeight })
    .borderRadius(this.radius)
    .clip(true)
    .backgroundColor(this.bgColor)
    .overlay(this.glowOverlay())
    .visualEffect(interactivePointLight(this.pressed, this.materialEnabled))
    .translate({ x: this.shiftX(), y: this.shiftY() })
    .scale({ x: this.scaleX(), y: this.scaleY() })
    .animation({ curve: Motion.springQuick })
    .opacity(this.isEnabled ? 1 : 0.4)
    .enabled(this.isEnabled)
    .accessibilityText(this.a11yLabel)
    .onAreaChange((_old: Area, next: Area): void => {
      const w: number = Number(next.width);
      const h: number = Number(next.height);
      if (w > 0) this.boxW = w;
      if (h > 0) this.boxH = h;
    })
    .onTouch((event: TouchEvent): void => this.updateTouch(event))
    .onClick((): void => {
      if (this.isEnabled) this.onTap();
    })
  }
}

const DARK_GLASS_TINT: string = '#6E10141C';

@Component
export struct GlassSurface {
  radius: number = Tokens.radiusL;
  fillHeight: boolean = false;
  fitWidth: boolean = false; // wrap the content instead of filling the parent
  translucent: boolean = false; // header capsules: real blur, light tint, hairline edge
  darkGlass: boolean = false; // always-dark player floating menus: high-contrast frosted dark glass
  inPopup: boolean = false; // inside bindPopup: the popup window itself owns cross-window blur & fill
  flat: boolean = false; // full-page use: no drop shadow
  opaquePanel: boolean = false; // modal panels (settings / server sheet): solid surface, no background bleed
  opaqueFallback: boolean = false;
  dialogPanel: boolean = false;
  interactive: boolean = false;
  style: uiMaterial.ImmersiveStyle = uiMaterial.ImmersiveStyle.THICK;
  @StorageLink('xp_material_enabled') private materialEnabled: boolean = true;
  @StorageLink('xp_material_level') private materialLevel: MaterialLevelOption = 'adaptive';

  private activeMaterial(): SystemUiMaterial | undefined {
    // Dialog windows can render the immersive tint without blurring the page behind it.
    if (!this.materialEnabled || this.dialogPanel || this.opaquePanel || this.inPopup) return undefined;
    if (this.materialLevel === 'smooth') return undefined;
    if (this.darkGlass) {
      return immersiveMaterial(
        mapImmersiveStyle(this.materialLevel, uiMaterial.ImmersiveStyle.REGULAR),
        DARK_GLASS_TINT
      );
    }
    const baseStyle: uiMaterial.ImmersiveStyle = this.translucent
      ? uiMaterial.ImmersiveStyle.THIN
      : this.style;
    const style: uiMaterial.ImmersiveStyle = mapImmersiveStyle(this.materialLevel, baseStyle);
    const tint: ResourceColor = $r('app.color.xp_glass_tint');
    if (this.interactive && uiMaterial.isImmersiveMaterialSupported()) {
      return interactiveImmersiveMaterial(style, undefined, true, tint);
    }
    return immersiveMaterial(style, tint);
  }

  private darkGlassVibrant(): boolean {
    return this.darkGlass && !this.inPopup && this.materialEnabled && this.materialLevel !== 'smooth';
  }

  private dialogFrosted(): boolean {
    return this.dialogPanel && this.materialEnabled && this.materialLevel !== 'smooth';
  }

  private resolvedBg(): ResourceColor {
    if (this.inPopup) return Color.Transparent;
    if (this.opaquePanel || this.opaqueFallback) return $r('app.color.xp_surface');
    if (this.darkGlass) return this.darkGlassVibrant() ? Color.Transparent : '#E6141A24';
    if (this.translucent) return this.materialEnabled ? $r('app.color.xp_glass_tint') : $r('app.color.xp_surface');
    return this.materialEnabled ? Tokens.glass : $r('app.color.xp_surface');
  }

  private resolvedBlur(): BlurStyle | undefined {
    if (!this.materialEnabled || this.opaquePanel || this.opaqueFallback || this.materialLevel === 'smooth') return undefined;
    if (this.darkGlass) return undefined;
    return mapBlurStyle(this.materialLevel);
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
      .shadow({ radius: 28, color: '#260F172A', offsetY: 10 })
    } else if (this.activeMaterial() !== undefined) {
      Column() {
        this.content()
      }
      .width(this.fitWidth ? undefined : '100%')
      .height(this.fillHeight ? '100%' : undefined)
      .backgroundColor(this.darkGlass ? DARK_GLASS_TINT : $r('app.color.xp_glass_tint'))
      .border(this.darkGlass ? { width: 0.8, color: '#38FFFFFF' } :
        { width: 1, color: $r('app.color.xp_glass_edge') })
      .borderRadius(this.radius)
      .shadow(this.flat ? undefined : { radius: 24, color: '#260F172A', offsetY: 8 })
      .systemMaterial(this.activeMaterial())
    } else {
      Column() {
        this.content()
      }
      .width(this.fitWidth ? undefined : '100%')
      .height(this.fillHeight ? '100%' : undefined)
      .backgroundColor(this.resolvedBg())
      .backgroundEffect(this.darkGlassVibrant()
        ? { radius: 36, saturation: 1.25, brightness: 0.66, color: '#7810141C' }
        : undefined)
      .backgroundBlurStyle(this.resolvedBlur())
      .border(this.darkGlass ? { width: 0.8, color: '#38FFFFFF' } :
        (this.translucent ? { width: 1, color: $r('app.color.xp_glass_edge') } : undefined))
      .borderRadius(this.radius)
      .shadow(this.flat || this.inPopup ? undefined : this.opaquePanel
        ? { radius: 44, color: '#330B1220', offsetY: 16 }
        : (this.darkGlass ? { radius: 36, color: '#55000000', offsetY: 14 } : { radius: 28, color: '#260F172A', offsetY: 10 }))
    }
  }
}
