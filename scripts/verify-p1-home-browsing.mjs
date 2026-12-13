import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const read = (path) => readFileSync(new URL(`../entry/src/main/ets/${path}`, import.meta.url), 'utf8');

const tokens = read('theme/Tokens.ets');
assert.match(tokens, /breakpointCompact:\s*number\s*=\s*480/);
assert.match(tokens, /breakpointMedium:\s*number\s*=\s*600/);
assert.match(tokens, /breakpointExpanded:\s*number\s*=\s*840/);
assert.match(tokens, /breakpointWide:\s*number\s*=\s*1200/);

const home = read('pages/HomePage.ets');
assert.ok(home.split('\n').length < 640, `HomePage.ets must stay under 640 lines (has ${home.split('\n').length})`);
assert.match(home, /if \(!keepView && \(!sameRoot \|\| loc\.kind === 'server'\)\) \{[\s\S]*?this\.status = 'loading';[\s\S]*?PosterLayoutCache\.of/, 'loading state is entered before awaiting PosterLayoutCache');
assert.match(home, /if \(kind === 'local' && this\.listedRootId !== id\) this\.listedRootId = ''/, 're-selecting active local root skips full rescan');

const docked = read('components/home/DockedContent.ets');
assert.match(docked, /onAddServer:\s*\(\)\s*=>\s*void/);
assert.match(docked, /添加服务器/);

const narrow = read('components/home/NarrowHome.ets');
assert.equal((narrow.match(/this\.browseView\(\)/g) ?? []).length, 3);
assert.ok(narrow.lastIndexOf('this.browseView()') < narrow.indexOf('.barOverlap(true)'),
  'local, network and BT browsers belong inside the floating tabs');
assert.ok(!narrow.includes('calc(100% -'), 'tab clearance must not crop the browser');

const entries = read('components/home/HomeEntries.ets');
assert.match(entries, /lastPlayedAtMs:\s*r\?\.lastPlayedAtMs/);

const folder = read('components/home/FolderContent.ets');
assert.match(folder, /lastPlayedAtMs\?\:\s*number/);
assert.match(folder, /private readonly bodyScroller:\s*Scroller\s*=\s*new Scroller\(\)/);
assert.match(folder, /scrollOffsets:\s*Map<string,\s*number>/);
assert.match(folder, /bodyScroller\.scrollTo\(/);
assert.match(folder, /posterGroupRecentScore[\s\S]*?lastPlayedAtMs/);
assert.match(folder, /if \(!this\.isNetwork\)[\s\S]*?this\.headerButton\(\$r\('sys\.symbol\.sort'\),\s*'排序'/);
assert.match(folder, /海报墙（去设置开启）/);
assert.match(folder, /selectionMode:\s*boolean\s*=\s*false/);
assert.match(folder, /selectedPaths:\s*Array<string>/);
assert.match(folder, /batchBar\(/);
assert.match(folder, /VideoTile\(\{[\s\S]*?sys\.symbol\.more/, 'grid/compact tiles expose a visible more-actions button');

console.log('P1-3 home browsing: breakpoints, atomic loading, tab keep-alive, scroll memory, recent sort, tile menu & batch actions passed.');
