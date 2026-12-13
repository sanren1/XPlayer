import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const read = (p) => readFileSync(new URL('../' + p, import.meta.url), 'utf8');
const tokens = read('entry/src/main/ets/theme/Tokens.ets');
assert.match(tokens, /dockBreakpointVp[^=\n]*= 840/);
const glass = read('entry/src/main/ets/components/GlassSurface.ets');
for (const s of ['isImmersiveMaterialSupported()', 'MaterialLevel.SMOOTH', '.systemMaterial(', 'ImmersivePressSurface', 'radialGradient']) assert.ok(glass.includes(s), s);
assert.ok(glass.split('.border(').length - 1 <= 3, 'hairlines only on material, dialog and translucent surfaces');
assert.match(glass, /if \(this\.dialogPanel\)[\s\S]*?\.border\(\{ width: 1, color: \$r\(\x27app\.color\.xp_glass_edge\x27\)/);
assert.match(glass, /\.border\(this\.darkGlass \?[^\n]*\n\s*\(this\.translucent \? \{ width: 1, color: \$r\('app\.color\.xp_glass_edge'\) \} : undefined\)\)/,
  'only dark glass, translucent surfaces and frosted dialogs have a glass rim');
assert.match(glass, /return this\.materialEnabled \? Tokens\.glass : \$r\('app\.color\.xp_surface'\)/, 'opaque surface as fallback, frosted glass when enabled');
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
