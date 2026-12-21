import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const read = (relative) => fs.readFileSync(path.join(root, relative), 'utf8');
const home = read('entry/src/main/ets/pages/HomePage.ets');
const player = read('entry/src/main/ets/pages/PlayerPage.ets');
const menus = read('entry/src/main/ets/components/player/PlayerAnchorMenus.ets');

// UI rebuild plan 3 retired legacy HomeTheme.ets (replaced by theme/Tokens.ets).
// The ability publishes the insets after the page already exists, so the shell needs
// a binding that re-renders when they arrive. It has to be AppStorage.
assert.match(home, /@StorageLink\('homeTopInsetVp'\)/);
assert.match(home, /@StorageLink\('homeBottomInsetVp'\)/);
assert.doesNotMatch(home, /@LocalStorage(?:Prop|Link)\('homeTopInsetVp'\)/);
assert.doesNotMatch(home, /@LocalStorage(?:Prop|Link)\('homeBottomInsetVp'\)/);
assert.match(home, /\.padding\(\{[\s\S]*?top: this\.homeTopInsetVp \+/);
assert.match(home, /bottom: this\.homeBottomInsetVp/);
assert.doesNotMatch(home, /safeAreaPadding\(\{[\s\S]*?homeTopInsetVp/);
assert.match(player, /expandSafeArea\(\[SafeAreaType\.SYSTEM, SafeAreaType\.CUTOUT\]/);
assert.match(home, /onBackPress\(\): boolean/);

const canvasStart = player.indexOf('private playerCanvas()');
const canvasEnd = player.indexOf('build() {', canvasStart);
assert.ok(canvasStart >= 0 && canvasEnd > canvasStart);
assert.match(player.slice(canvasStart, canvasEnd), /XComponent\(/);
assert.match(player.slice(canvasStart, canvasEnd), /PLAYER_CANVAS/);
assert.match(player.slice(canvasStart, canvasEnd), /\.height\('100%'\)/);
assert.match(player, /build\(\)\s*\{\s*Stack\(\)\s*\{\s*this\.playerCanvas\(\)/);
assert.doesNotMatch(player.slice(player.indexOf('build() {')), /GridRow|GridCol|Scroll\(\)/);
assert.doesNotMatch(player, /Text\('播放器控制'\)/);
assert.doesNotMatch(player, /窗口亮度、方向和全屏已接入/);
assert.match(menus, /Scroll\(\)/);
assert.match(menus, /constraintSize\(\{ maxHeight: menuBodyMaxHeight\(MENU_LIST_MAX_HEIGHT_VP, this\.viewportHeightVp\) \}\)/);
assert.match(player, /@State private menuState: PlayerMenuState = CLOSED_MENU/);
assert.match(player, /void this\.presenter\.setFullscreen\(true\)/);
assert.doesNotMatch(home, /FloatingHomeNavigation|PREVIEW_ITEMS|preview:\/\/development/);

process.stdout.write('V4 responsive, safe-area, dynamic-text, theme-boundary and navigation checks passed.\n');
