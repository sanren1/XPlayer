import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const read = (p) => readFileSync(new URL('../' + p, import.meta.url), 'utf8');

// 1. WindowSystemControls manages dark immersive surface bars with ref counting and player guard.
{
  const ctl = read('entry/src/main/ets/player/WindowSystemControls.ets');
  assert.match(ctl, /export function enterDarkSurfaceBars\(\): void/);
  assert.match(ctl, /export function leaveDarkSurfaceBars\(\): void/);
  assert.match(ctl, /private darkSurfaceDepth: number = 0;/);
  assert.match(ctl, /private inPlayer: boolean = false;/);
  assert.match(ctl, /const OP_SET_DARK_SURFACE_BARS: number = 8;/);
  assert.match(ctl, /enterDarkSurfaceBars\(\): void\s*\{[\s\S]*?this\.darkSurfaceDepth \+= 1;[\s\S]*?!this\.inPlayer[\s\S]*?this\.applyDarkSurfaceBars\(\)/);
  assert.match(ctl, /leaveDarkSurfaceBars\(\): void\s*\{[\s\S]*?Math\.max\(0, this\.darkSurfaceDepth - 1\)[\s\S]*?this\.darkSurfaceDepth === 0 && !this\.inPlayer[\s\S]*?this\.applyHomeWindowState\(\)/);
  assert.match(ctl, /if \(this\.darkSurfaceDepth > 0\)\s*\{\s*await this\.targetWindow\.setWindowSystemBarProperties\(HOME_SYSTEM_BAR_PROPERTIES_DARK\);/);
  assert.match(ctl, /this\.onHome = this\.darkSurfaceDepth === 0;/);
  assert.match(ctl, /setFullscreen\(enabled: boolean\): Promise<SystemControlResult>\s*\{\s*this\.inPlayer = enabled;/);
  assert.match(ctl, /restore\(\): Promise<SystemControlResult>\s*\{\s*this\.setKeepScreenOn\(false\);\s*this\.inPlayer = false;/);
  assert.match(ctl, /applyDarkSurfaceBars\(\)[\s\S]*?HOME_SYSTEM_BAR_PROPERTIES_DARK/);
}

// 2. GlassSurface skips bare HdsTabs for darkGlass: true and applies explicit DARK_GLASS_TINT immersive material.
{
  const glass = read('entry/src/main/ets/components/GlassSurface.ets');
  const touch = glass.slice(
    glass.indexOf('export struct TouchLightButton'),
    glass.indexOf('export struct DialogCloseButton')
  );
  assert.match(
    touch,
    /if \(canUseMaterial\(this\.materialEnabled, this\.materialLevel\) && this\.darkGlass\)\s*\{\s*Button\(\{ type: ButtonType\.Capsule, stateEffect: true \}\)[\s\S]*?\.backgroundColor\(DARK_GLASS_TINT\)[\s\S]*?\.border\(\{ width: 0\.8, color: '#38FFFFFF' \}\)[\s\S]*?\.systemMaterial\(immersiveMaterial\(/
  );
  assert.match(
    glass,
    /else if \(this\.activeMaterial\(\) !== undefined && this\.translucent && this\.interactive && !this\.darkGlass\)/
  );
}

// 3. InteractiveSegmentBar routes darkGlass bars through GlassSurface with higher-contrast slider/labels.
{
  const seg = read('entry/src/main/ets/components/common/InteractiveSegmentBar.ets');
  assert.match(
    seg,
    /private useNativeBar\(\): boolean\s*\{\s*return canUseMaterial\(this\.materialEnabled, this\.materialLevel\) && this\.translucent && !this\.darkGlass;\s*\}/
  );
  assert.match(seg, /const DARK_SLIDER_BG: string = '#664F8CFF';/);
  assert.match(seg, /const DARK_TEXT_SECONDARY: string = '#D0D8E6';/);
  assert.match(seg, /return this\.darkGlass \? Color\.White : Tokens\.accent;/);
}

// 4. Both detail pages acquire/release dark surface bars idempotently and improve dark-surface contrast.
{
  const agg = read('entry/src/main/ets/pages/AggregateDetailPage.ets');
  assert.match(agg, /import \{ enterDarkSurfaceBars, leaveDarkSurfaceBars \} from '\.\.\/player\/WindowSystemControls';/);
  assert.match(agg, /private darkBarsActive: boolean = false;/);
  assert.match(agg, /private acquireDarkBars\(\): void[\s\S]*?enterDarkSurfaceBars\(\)/);
  assert.match(agg, /private releaseDarkBars\(\): void[\s\S]*?leaveDarkSurfaceBars\(\)/);
  assert.match(agg, /onPageShow\(\): void\s*\{\s*this\.acquireDarkBars\(\);/);
  assert.match(agg, /onPageHide\(\): void\s*\{[\s\S]*?this\.releaseDarkBars\(\);/);
  assert.match(agg, /aboutToDisappear\(\): void\s*\{[\s\S]*?this\.releaseDarkBars\(\);/);
  assert.match(agg, /const HERO_CHIP_BG: string = '#7A10141C';/);
  assert.match(agg, /const DETAIL_ACCENT_SOFT: string = '#524F8CFF';/);
  const aggToggle = agg.slice(
    agg.indexOf("Button(this.overviewExpanded ? '收起' : '展开')"),
    agg.indexOf('.onClick(', agg.indexOf("Button(this.overviewExpanded ? '收起' : '展开')"))
  );
  assert.match(aggToggle, /\.fontColor\(Tokens\.accentOnDark\)/);
  assert.doesNotMatch(aggToggle, /Tokens\.accentFill/);
  assert.equal((agg.match(/exclamationmark_triangle_fill'\)\)\.fontSize\(13\)\.fontColor\(\['#FF9298'\]\)/g) ?? []).length, 2);
  // Only the light SheetDialog failure banner may keep Tokens.danger.
  assert.equal((agg.match(/exclamationmark_triangle_fill'\)\)\.fontSize\(13\)\.fontColor\(\[Tokens\.danger\]\)/g) ?? []).length, 1);
  assert.doesNotMatch(agg, /\.border\(/);
}

{
  const poster = read('entry/src/main/ets/pages/PosterDetailPage.ets');
  assert.match(poster, /import \{ enterDarkSurfaceBars, leaveDarkSurfaceBars \} from '\.\.\/player\/WindowSystemControls';/);
  assert.match(poster, /private darkBarsActive: boolean = false;/);
  assert.match(poster, /private acquireDarkBars\(\): void[\s\S]*?enterDarkSurfaceBars\(\)/);
  assert.match(poster, /private releaseDarkBars\(\): void[\s\S]*?leaveDarkSurfaceBars\(\)/);
  assert.match(poster, /onPageShow\(\): void\s*\{\s*this\.acquireDarkBars\(\);/);
  assert.match(poster, /onPageHide\(\): void\s*\{\s*this\.releaseDarkBars\(\);/);
  assert.match(poster, /aboutToDisappear\(\): void\s*\{[\s\S]*?this\.releaseDarkBars\(\);/);
  assert.match(poster, /const DETAIL_CHIP_BG: string = '#6E10141C';/);
  const posterToggle = poster.slice(
    poster.indexOf("Button(this.overviewExpanded ? '收起' : '展开')"),
    poster.indexOf('.onClick(', poster.indexOf("Button(this.overviewExpanded ? '收起' : '展开')"))
  );
  assert.match(posterToggle, /\.fontColor\(Tokens\.accentOnDark\)/);
  assert.doesNotMatch(posterToggle, /Tokens\.accentFill/);
  assert.doesNotMatch(poster, /\.border\(/);
}

console.log('verify-detail-light-mode OK');
