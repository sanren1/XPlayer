import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';

const read = (path) => readFileSync(new URL(`../entry/src/main/ets/${path}.ets`, import.meta.url), 'utf8');
const folder = read('components/home/FolderContent');
const detail = read('pages/PosterDetailPage');
const glass = read('components/GlassSurface');
const block = (source, start) => source.slice(source.indexOf(start)).split(/\r?\n  }/)[0];

test('folder navigation stays available over permission and connection errors', () => {
  assert.match(block(folder, '  build()'), /\n      }\r?\n      this\.topBar\(\)/);
  const bar = block(folder, 'private topBar(');
  assert.match(bar, /if \(!this\.navigationOnly\(\) && this\.isCompactTools\(\) && this\.searchExpanded\)/);
  assert.match(bar, /if \(!this\.navigationOnly\(\)\) \{[\s\S]*?this\.searchCapsule\(\)[\s\S]*?this\.toolsCapsule\(\)/);
  assert.match(block(folder, 'private navigationOnly('), /'permission-required'[\s\S]*?'error'/);
});

test('compact folder search exposes an accessible name', () => {
  assert.match(block(folder, 'private toolsCapsule('), /magnifyingglass'\), a11yLabel: '搜索视频'/);
});

test('back reaches directory navigation while a folder error hides overlays', () => {
  assert.match(block(folder, 'private readonly closeLayer'), /if \(this\.navigationOnly\(\)\) return false;/);
});

test('wide error views show a return button when the current directory has a parent', () => {
  const home = read('pages/HomePage');
  const content = block(home, 'private folderContent(');
  assert.match(content, /showBack: narrow \|\| \(\(this\.status === 'error' \|\| this\.status === 'permission-required'\) &&\s*parentLocation\(this\.location\) !== undefined\),/);
  assert.match(content, /onBack: \(\) => \{ this\.onBackPress\(\); \}/);
  assert.match(block(home, '  onBackPress()'), /if \(parent !== undefined\) void this\.open\(parent\);/);
});

test('pull refresh clears the spinner when the refresh callback settles without a state change', () => {
  assert.match(folder, /\.onRefreshing\(\(\): void => \{[\s\S]*?this\.onRefresh\(\)[\s\S]*?\.finally\([\s\S]*?this\.pullRefreshing = false/);
  assert.match(read('pages/HomePage'), /onRefresh: \(\): Promise<void> => this\.refreshCurrentLocation\(\)/);
});

test('folder breadcrumbs stay compact at LINE_VP so the subfolder title capsule stays aligned at HEADER_VP', () => {
  const crumbs = block(folder, 'private crumbs(');
  assert.match(crumbs, /Text\('根目录'\)[^\n]*\.height\(LINE_VP\)/);
  assert.match(crumbs, /Text\(c\.name\)[^\n]*\.height\(LINE_VP\)/);
  assert.match(crumbs, /\.scrollBar\(BarState\.Off\)[\s\S]*?\.height\(LINE_VP\)/);
});

test('watched theatrical and episode cards place the badge away from the top-right menu', () => {
  for (const card of ['private theatricalMovieCard(', 'private episodeCard(']) {
    assert.match(block(detail, card), /else if \([^\n]*this\.isCompleted\([^\n]*[\s\S]*?checkmark_circle_fill[\s\S]*?\.justifyContent\(FlexAlign\.Start\)/);
  }
  assert.match(block(detail, 'private cardMoreTrigger('), /\.position\(\{ right:[^\n]*top:/);
});

test('detail and narrow card menu buttons have 44vp targets', () => {
  for (const [source, member] of [[detail, 'private cardMoreTrigger('],
    [read('components/home/NarrowHome'), 'private cardMenuButton(']]) {
    assert.match(block(source, member), /\.width\(Tokens\.touchMin\)\.height\(Tokens\.touchMin\)[\s\S]*?\.bindMenu\(/);
  }
});

test('season selection resets the episode strip and follows the material preference', () => {
  assert.match(block(detail, 'private selectSeason('), /this\.scrollToEpisode\(0\)/);
  assert.match(block(detail, 'private scrollToEpisode('), /this\.episodeScroller\.scrollTo\(\{ xOffset: index \* \(EPISODE_CARD_WIDTH \+ Tokens\.space4\), yOffset: 0, animation: false \}\)/);
  assert.match(detail, /this\.seasonDropdownMenu, \{[\s\S]*?systemMaterial: immersiveMenuMaterial\(this\.immersiveMaterialEnabled\)/);
  assert.match(detail, /@StorageLink\('xp_material_enabled'\) private immersiveMaterialEnabled: boolean/);
});

test('detail back and rematch capsules stay above the scrolling content', () => {
  for (const side of ['left', 'right']) {
    assert.match(detail, new RegExp(`\\.position\\(\\{ ${side}: Tokens\\.space5, top: this\\.topInsetVp \\+ Tokens\\.space3 \\}\\)\\s*\\.zIndex\\(2\\)`));
  }
});

test('continue watching rows update for both thumbnail and progress changes', () => {
  const sidebar = read('components/home/FloatingSidebar');
  assert.match(sidebar, /ForEach\(this\.showAllContinue[^]*?\}, \(item: SidebarEntry\) =>[^`]*`[^`]*\$\{item\.thumbPath \?\? ''\}[^`]*\$\{Math\.round\(\(item\.progress \?\? 0\) \* 100\)\}/);
});

test('native dark glass pairs its dark tint with a dark-surface rim', () => {
  const material = block(glass, 'if (this.activeMaterial() !== undefined)');
  assert.match(material, /\.backgroundColor\(this\.darkGlass \? DARK_GLASS_TINT : \$r\('app\.color\.xp_glass_tint'\)\)/);
  assert.match(glass, /const DARK_GLASS_TINT: string = '#6E10141C'/);
  assert.match(material, /\.border\(this\.darkGlass \? \{ width: 0\.8, color: '#38FFFFFF' \} :/);
});

test('the poster failure capsule has a full-height dismiss target', () => {
  assert.match(block(read('components/home/PosterWall'), 'export struct PosterFailureCapsule'), /\.constraintSize\(\{ minHeight: Tokens\.touchMin \}\)[\s\S]*?\.onClick\(\(\) => this\.onDismiss\(\)\)/);
});
