import { readSettingsSource } from './settings-source.mjs';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const rd = (p) => readFileSync(new URL('../entry/src/main/ets/' + p, import.meta.url), 'utf8');
const shell = rd('components/SheetDialog.ets');
const glass = rd('components/GlassSurface.ets');
const listRow = rd('components/ListRow.ets');
const key = rd('components/settings/TmdbKeyDialog.ets');
const url = rd('components/settings/TmdbUrlDialog.ets');
const anchorMenus = rd('components/player/PlayerAnchorMenus.ets');

assert.match(shell, /@Component\s+export struct SheetDialog/);
assert.match(shell, /@BuilderParam content/);
for (const dialog of [shell, rd('components/home/FileInfoDialog.ets')]) {
  assert.match(dialog, /GlassSurface\(\{[^}]*dialogPanel: true/);
}
const surface = glass.slice(glass.indexOf('export struct GlassSurface'));
const material = surface.slice(surface.indexOf('private activeMaterial('), surface.indexOf('private resolvedBg('));
assert.match(material, /this\.dialogPanel[^\n]*return undefined/);
assert.match(surface, /this\.dialogPanel && canUseMaterial\(this\.materialEnabled, this\.materialLevel\)/);
assert.match(surface, /if \(this\.dialogPanel\)[\s\S]*?backgroundColor\(this\.dialogFrosted\(\) \? Tokens\.dialogTint : Tokens\.panel\)\s*\.backgroundBlurStyle\(this\.dialogFrosted\(\) \? mapGlassBlurStyle\(this\.materialLevel\) : BlurStyle\.NONE\)\s*\.border\(this\.dialogFrosted\(\) \? \{ width: 0\.8, color: \$r\('app\.color\.xp_glass_edge'\) \} : undefined\)\s*\.borderRadius\(this\.radius\)\s*\.clip\(true\)/);
assert.doesNotMatch(surface.slice(surface.lastIndexOf('} else {')), /backgroundBlurStyle|backgroundEffect/, 'no blur on fallback surfaces');
assert.match(glass, /export struct DialogCloseButton[\s\S]*?TouchLightButton\([\s\S]*?sys\.symbol\.xmark'/);
for (const src of [shell, rd('components/home/ServerSheet.ets'), rd('components/settings/SettingsPanel.ets'),
  rd('components/home/FileInfoDialog.ets'), rd('pages/PosterDetailPage.ets')]) {
  assert.match(src, /DialogCloseButton\(\{/);
}
assert.match(shell, /primaryTone: 'accent' \| 'danger' = 'accent'/);
assert.match(shell, /backgroundColor\(this\.primaryTone === 'danger' \? Tokens\.dangerFill : Tokens\.accentFill/);
assert.match(shell, /Flex\(\{ direction: FlexDirection\.Column/);
assert.match(shell, /\.padding\(Tokens\.space4\)\.width\('100%'\)\.height\('auto'\)/,
  'short confirmations wrap their contents');
assert.match(shell, /Scroll\(\) \{[\s\S]*?this\.content\(\)[\s\S]*?\.flexShrink\(1\)\s+if \(this\.primaryLabel/,
  'the body scrolls while the primary action stays visible');
assert.match(shell, /width\('100%'\)/);
for (const [name, src] of [['key', key], ['url', url]]) {
  assert.match(src, /SheetDialog\(/, name + ' dialog must use SheetDialog');
  assert.match(src, /GroupCard\(/, name + ' dialog must use GroupCard');
  assert.doesNotMatch(src, /Button\('取消'\)/, name + ' dialog must not use the system cancel button');
  assert.doesNotMatch(src, /sys\.symbol\.[a-z_0-9]+(?<!_fill)'/, name + ' dialog icons must be *_fill');
}
assert.match(key, /InputType\.Password/);
assert.match(key, /authOf\(/);
assert.match(key, /'清除'[\s\S]*?(?:Color\.Red|Tokens\.danger)|(?:Color\.Red|Tokens\.danger)[\s\S]*?'清除'/);
assert.match(key, /if \(this\.confirmingClear\) \{[\s\S]*?primaryTone: 'danger'[\s\S]*?onPrimary:[^\n]*this\.onClear\(\)/);
assert.match(key, /\.onClick\(\(\) => \{ this\.confirmingClear = true; \}\)/);
assert.equal((key.match(/this\.onClear\(\)/g) ?? []).length, 1, 'the key is cleared only by the confirmation action');
assert.match(url, /normalizeHttpsBase\(/);
assert.match(url, /InputType\.URL/);
assert.match(url, /checked:\s*this\.isPreset\(/);
assert.match(url, /checked:\s*this\.custom/);
assert.doesNotMatch(url, /checkmark_circle_fill/, 'TmdbUrlDialog must not render a dangling sibling checkmark outside ListRow');
assert.match(url, /自定义/);

assert.match(listRow, /@Prop checked: boolean = false;/);
assert.match(listRow, /if \(this\.selecting \|\| this\.checked\) \{\s*SymbolGlyph\(this\.checked \? \$r\('sys\.symbol\.checkmark_circle_fill'\) : \$r\('sys\.symbol\.circle'\)\)/);

assert.match(shell, /from '\.\.\/theme\/Motion'/);
assert.match(shell, /Motion\.fadeFast/);
assert.match(shell, /Motion\.springQuick/);

assert.match(anchorMenus, /from '\.\.\/\.\.\/theme\/Motion'/);
assert.match(anchorMenus, /Motion\.springPanel/);
assert.match(anchorMenus, /Motion\.springQuick/);

// Crash fix: @CustomDialog controller must be a member (injected), never a temporary chained open().
import { readdirSync, statSync } from 'node:fs';
const walk = (d) => readdirSync(d).flatMap((n) => { const p = d + '/' + n; return statSync(p).isDirectory() ? walk(p) : [p]; });
for (const f of walk(new URL('../entry/src/main/ets', import.meta.url).pathname.replace(/^\/([A-Za-z]:)/, '$1')).filter((p) => /\.ets$/.test(p))) {
  const s = readFileSync(f, 'utf8');
  assert.doesNotMatch(s, /new CustomDialogController\(\{[^]*?\}\)\s*\.open\(/, f + ' must not chain open() on a temporary controller');
}
const panel = readSettingsSource();
assert.match(panel, /ConfirmSettingsAction[\s\S]*?primaryLabel: this\.primaryLabel, primaryTone: 'danger'/);
assert.match(panel, /openConfirmation\('恢复默认设置？'[^\n]*}, '恢复',\s+'保留[^']*API Key[^']*'/);
assert.match(panel, /openConfirmation\('恢复默认字幕样式？'[^\n]*}, '恢复'\)/);
assert.match(panel, /openConfirmation\('清除缩略图缓存？'[^\n]*this\.clearThumbnails\(\)/);
assert.match(panel, /openConfirmation\('清空诊断？'[^\n]*}, '清空'\)/);
assert.match(panel, /private apiUrlDialog: CustomDialogController \| undefined/);
assert.match(panel, /private imageUrlDialog: CustomDialogController \| undefined/);
assert.match(panel, /this\.apiUrlDialog = new CustomDialogController\(/);
assert.match(panel, /this\.apiUrlDialog\.open\(\)/);
assert.match(panel, /this\.imageUrlDialog = new CustomDialogController\(/);
assert.match(panel, /this\.imageUrlDialog\.open\(\)/);
assert.match(shell, /maxPanelWidth:\s*number\s*=\s*460/);
assert.match(shell, /\.constraintSize\(\{\s*maxWidth:\s*this\.maxPanelWidth,\s*maxHeight:\s*'80%'\s*\}\)/);
assert.match(shell, /width\('92%'\)/);
assert.doesNotMatch(panel + rd('components/home/FolderContent.ets'), /customStyle: true,\s*width: \d+/, 'panel limits its own width');
for (const [n, s] of [['key', key], ['url', url], ['rematch', rd('components/home/RematchDialog.ets')]]) {
  assert.doesNotMatch(s, /this\.controller\.close\(\)/, n + ' must use controller?.close()');
}
