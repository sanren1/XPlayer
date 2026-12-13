import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const read = (p) => readFileSync(new URL(`../${p}`, import.meta.url), 'utf8');
const folder = read('entry/src/main/ets/components/home/FolderContent.ets');
const wall = read('entry/src/main/ets/components/home/PosterWall.ets');
const dialog = read('entry/src/main/ets/components/home/RematchDialog.ets');

// The controller is a component member, not a temporary created inside the menu callback.
assert.match(folder, /\n  private rematchDialog: CustomDialogController \| undefined = undefined;/);
assert.doesNotMatch(folder, /new CustomDialogController\(\{[^]*?\}\)\.open\(\)/, 'no temporary controller opened in place');
assert.match(folder, /this\.rematchDialog = new CustomDialogController\(/);
// open waits until the long-press menu has closed.
assert.match(folder, /setTimeout\(\(\): void => \{[^]*?this\.rematchDialog\?\.open\(\);[^]*?\}, 0\);/);
// Callbacks only touch the page while it is alive and still on the same session; failures are caught.
assert.match(folder, /private rematchAlive\(session: PosterSession\): boolean \{\s*return this\.alive && this\.session === session;/);
assert.match(folder, /session\.applyCandidate\(key, candidate\)\.catch\(/); // candidates flow, see verify-rematch-candidates
assert.match(folder, /session\.unmatch\(key\)\.then\([^\n]*toast\('已改为普通卡片'\)[^\n]*\.catch\(/);
assert.match(wall, /async applyCandidate\(/);

// The dialog uses the shared sheet shell and no stock buttons.
assert.match(dialog, /import \{ SheetDialog \} from '\.\.\/SheetDialog'/);
assert.match(dialog, /SheetDialog\(\{[^]*?title: '重新匹配'/);
assert.match(dialog, /primaryLabel: '搜索'/);
assert.match(dialog, /Button\('不显示海报'\)[^]*?Tokens\.danger/);
assert.doesNotMatch(dialog, /Button\('取消'\)|Button\('搜索'\)/);
console.log('rematch dialog checks passed');
