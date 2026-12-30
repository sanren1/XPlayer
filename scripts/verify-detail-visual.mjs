import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const page = readFileSync(new URL('../entry/src/main/ets/pages/PosterDetailPage.ets', import.meta.url), 'utf8');

// poster image: 2:3, rounded, from the already-cached TMDB poster path
assert.ok(page.includes('posterPath'), 'detail must read posterPath');
assert.ok(page.includes('aspectRatio(2 / 3)'), 'poster must be 2:3');
assert.match(page, /private posterImage\(/);
assert.ok(page.includes('posterFile'), 'poster file state');
// bigger title (wide >= 32, narrow 24-28)
assert.match(page, /Text\(this\.displayTitle\(group\)\)[\s\S]*?\.fontSize\((?:this\.narrow\(\)\s*\?\s*2[4-8]\s*:\s*)?(3[2-9]|4\d)\)/, 'title font size >= 32');
// meta as capsule chips
assert.match(page, /private metaChip\(/);
assert.match(page, /FlexWrap\.Wrap/, 'chips row wraps');
// overview: dynamic lines aligned to poster bottom, click to expand
assert.match(page, /\.maxLines\(this\.overviewExpanded \? 999 : this\.overviewCollapsedLines\(/);
assert.match(page, /heroPosterHeightVp/);
assert.match(page, /heroHeaderHeightVp/);
assert.match(page, /maxWidth: 920/);
assert.match(page, /this\.overviewExpanded = !this\.overviewExpanded/);
const heroText = page.slice(page.indexOf('private heroText('), page.indexOf('private heroSection('));
assert.ok(heroText.indexOf('this.triggerPrimaryPlay()') >= 0 &&
  heroText.lastIndexOf('this.triggerPrimaryPlay()') < heroText.indexOf('Text(this.detail.overview)'));
const episodes = page.slice(page.indexOf('private allEpisodesSheet('), page.indexOf('private tvSeasonSection('));
assert.match(episodes, /GridRow\([\s\S]*?onClick[\s\S]*?this\.allEpisodesOpen = false;\s*this\.playEpisode\(ep\)/);
// episode card: completed checkmark, in-progress bar, press scale
assert.ok(page.includes('sys.symbol.checkmark_circle_fill'), 'completed episodes show checkmark_circle_fill');
assert.match(page, /private isCompleted\(/);
assert.match(page, /\.scale\(\{ x: [^}]*pressedKey[^}]*\}\)/, 'episode card press scale');
assert.match(page, /onTouch\(/);
// season highlight
assert.match(page, /seasonDropdownMenu[\s\S]*?\.selected\(index === this\.selectedSeasonIndex\)/);
// narrow layout: width < height or < 600
assert.match(page, /private narrow\(\)[\s\S]*?600/);
assert.match(page, /pageHeightVp/);
assert.match(page, /if \(this\.narrow\(\)\) \{[\s\S]*?Column[\s\S]*?\} else \{[\s\S]*?Row/, 'narrow uses Column, wide uses Row');
// replaceable background source with cross-fade
assert.match(page, /backdropFile/);
assert.match(page, /TransitionEffect\.OPACITY\.animation/);
assert.match(page, /ForEach\(\[this\.backdropFile as string\]/, 'background keyed by source so changes cross-fade');
// Both controls own their touch feedback and use the dark detail palette.
assert.match(page, /TouchLightButton\(\{\s*fixedWidth: Tokens.touchMin, fixedHeight: Tokens.touchMin, darkGlass: true,\s*a11yLabel: '返回'[\s\S]*?SymbolGlyph\(\$r\('sys\.symbol\.chevron_left'\)\)/);
assert.match(page, /TouchLightButton\(\{\s*fixedHeight: Tokens.touchMin, horizontalPadding: Tokens.space3, darkGlass: true,\s*a11yLabel: '重新匹配'.*this\.openRematch\(\)/);
assert.match(page, /expandSafeArea\(\[SafeAreaType\.SYSTEM\], \[SafeAreaEdge\.TOP, SafeAreaEdge\.BOTTOM\]\)/);
const transition = page.slice(page.indexOf('  pageTransition()'));
assert.equal((transition.match(/PageTransition(?:Enter|Exit)\(.*\)\.opacity\(0\);/g) ?? []).length, 2);
assert.doesNotMatch(transition, /\.scale\(/, 'only the shared poster should resize');
