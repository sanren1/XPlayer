import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const read = (p) => readFileSync(new URL('../' + p, import.meta.url), 'utf8');
const tokens = read('entry/src/main/ets/theme/Tokens.ets');
assert.match(tokens, /dockBreakpointVp[^=\n]*= 840/);
const glass = read('entry/src/main/ets/components/GlassSurface.ets');
for (const s of ['isImmersiveMaterialSupported()', 'MaterialLevel.SMOOTH', '.systemMaterial(', 'ImmersivePressSurface', 'ButtonType.Normal']) assert.ok(glass.includes(s), s);
assert.match(glass, /enabled && level !== 'smooth' && uiMaterial\.isImmersiveMaterialSupported\(\) &&\s*uiMaterial\.getGlobalMaterialLevel\(\) !== uiMaterial\.MaterialLevel\.SMOOTH/);
assert.match(glass, /function immersiveMenuMaterial\([\s\S]*?if \(!enabled\) return undefined;\s*return immersiveMaterial\([^\n]+, undefined, level\)/);
assert.match(glass, /function immersiveMaterial\([\s\S]*?if \(!canUseMaterial\(true, level\)\) return undefined;/);
assert.doesNotMatch(glass, /pointLight|\.shadow\(|radialGradient|xp_glass_light_|\.onTouch\(/);
const touch = glass.slice(glass.indexOf('export struct TouchLightButton'), glass.indexOf('export struct DialogCloseButton'));
assert.match(touch, /HdsTabs\([\s\S]*?TabContent\(\)\.tabBar\(this\.tabLabel\(\)\)/);
assert.match(glass, /materialType: hdsMaterial\.MaterialType\.IMMERSIVE/);
assert.match(touch, /hdsFloatingStyle\(this\.materialLevel\)/);
assert.match(touch, /\.barOverlap\(true\)\.barPosition\(BarPosition\.End\)/);
assert.match(touch, /\.responseRegion\(\{ x: BAR_INSET, y: BAR_INSET, width: widthVp, height: this\.fixedHeight \}\)/);
assert.match(touch, /\.onTabBarClick\([\s\S]*?if \(this\.isEnabled && this\.interactive\) this\.onTap\(\)/);
assert.match(touch, /canUseMaterial\(this\.materialEnabled, this\.materialLevel\)[\s\S]*?else \{\s*Button\([\s\S]*?Tokens.surface/);
assert.equal((glass.match(/\.attributeModifier\(this\.ensureTouchFeedback\(\)\)/g) ?? []).length, 2);
assert.doesNotMatch(glass, /\.attributeModifier\(new TouchFeedback\(/);
assert.match(glass, /return this.darkGlass \? '#141A24' : \$r\('app.color.xp_surface'\)/);
assert.match(tokens, /glass.*xp_glass/, 'Tokens.glass');
const keys = ['xp_bg', 'xp_surface', 'xp_glass', 'xp_text', 'xp_text_secondary', 'xp_accent', 'xp_accent_soft', 'xp_scrim', 'xp_separator'];
function luminance(hex) {
  const [r, g, b] = hex.slice(1).match(/../g).map(channel => {
    const v = parseInt(channel, 16) / 255;
    return v <= 0.04045 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4;
  });
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}
for (const f of ['base', 'dark']) {
  const colors = JSON.parse(read(`entry/src/main/resources/${f}/element/color.json`)).color;
  const palette = Object.fromEntries(colors.map(c => [c.name, c.value]));
  for (const k of keys) assert.ok(palette[k], `${f} missing ${k}`);
  assert.match(palette.xp_dialog_tint, /^#[0-9A-F]{8}$/i);
  function checkContrast(fg, bg) {
    const a = luminance(fg), b = luminance(bg);
    assert.ok((Math.max(a, b) + 0.05) / (Math.min(a, b) + 0.05) >= 4.5, `${f} ${fg} on ${bg}`);
  }
  for (const bg of ['xp_bg', 'xp_surface', 'xp_card', 'xp_panel']) {
    for (const fg of ['xp_text', 'xp_text_secondary', 'xp_accent', 'xp_danger']) {
      checkContrast(palette[fg], palette[bg]);
    }
  }
  checkContrast(palette.xp_accent, palette.xp_accent_soft);
  checkContrast('#FFFFFF', palette.xp_accent_fill);
  checkContrast('#FFFFFF', palette.xp_danger_fill);
}
const comps = ['SymbolButton', 'ListRow', 'GroupCard', 'SwitchRow', 'SegmentRow', 'EmptyState'];
for (const c of comps) {
  const src = read(`entry/src/main/ets/components/${c}.ets`);
  assert.ok(src.includes(`export struct ${c}`), `${c} struct`);
  assert.ok(!src.includes('.border('), `${c} no border`);
  if (c === 'SymbolButton') assert.ok(src.includes('a11yLabel'), 'a11y text');
  if (c === 'SegmentRow') assert.match(src, /Text\(option\)[\s\S]*?minHeight: Tokens\.touchMin[\s\S]*?\.textAlign\(TextAlign\.Center\)/,
    'each segment has a 40vp touch target and centered label');
  if (c === 'SwitchRow') assert.ok(src.includes('ToggleType.Switch'), 'system switch');
}
assert.ok(/@Prop selected/.test(read('entry/src/main/ets/components/ListRow.ets')), 'ListRow @Prop selected');
assert.ok(read('entry/src/main/ets/components/GlassSurface.ets').includes('fillHeight'), 'GlassSurface fillHeight');
assert.match(tokens, /fadeEdge.*= 48/, 'Tokens.fadeEdge');
const fades = read('entry/src/main/ets/components/EdgeFades.ets');
for (const s of ['linearGradient', 'HitTestMode.Transparent', 'topInset', 'bottomInset']) assert.ok(fades.includes(s), `EdgeFades ${s}`);
assert.ok(fades.split('HitTestMode.Transparent').length - 1 >= 4, 'every EdgeFades layer is hit-transparent');
assert.ok(read('entry/src/main/ets/pages/HomePage.ets').includes('EdgeFades('), 'HomePage uses EdgeFades');
assert.ok(read('entry/src/main/ets/components/home/FolderContent.ets').includes('expandSafeArea'), 'content extends under system bars');
const scrim = JSON.parse(read('entry/src/main/resources/base/element/color.json')).color.find((c) => c.name === 'xp_scrim').value;
assert.ok(parseInt(scrim.slice(1, 3), 16) >= 0x66, 'scrim alpha >= 0x66');
console.log('verify-ui-foundation OK');
assert.match(fades, /height\(this\.topInset \+ Tokens\.space6\)[\s\S]*?\[Tokens\.bg, 0\.0\], \[Tokens\.bgClear, 1\.0\]/, 'EdgeFades top layer is a short gradient to clear');
