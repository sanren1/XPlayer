import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const root = new URL('../', import.meta.url);
const read = (path) => readFileSync(new URL(path, root), 'utf8');
const page = read('entry/src/main/ets/pages/PlayerPage.ets');
const picker = read('entry/src/main/ets/media/DocumentPickerAdapter.ets');

assert.match(page, /DocumentViewPickerAdapter/);
assert.match(page, /private historyReselecting: boolean = false/);
const reselect = page.match(/private async reselectHistoryMedia\(\): Promise<void> \{[\s\S]*?\n  \}/)?.[0];
assert.ok(reselect);
assert.match(reselect, /this\.historyRouteError/);
assert.match(reselect, /await this\.videoPicker\.pickOneVideo/);
assert.match(reselect, /if \(uri === undefined \|\| this\.teardownCompleted \|\| this\.leavingPlayback\) return/);
assert.match(reselect, /this\.(?:controller\.open|openWithIntro)\(media, this\.routeEngineId, this\.routeResumePositionMs\)/);
assert.match(read('entry/src/main/ets/components/player/PlayerErrorCard.ets'), /重新选择视频并恢复进度/);
const openWhenReady = page.match(/private openWhenReady\(\): void \{[\s\S]*?\n  \}/)?.[0];
assert.ok(openWhenReady);
assert.doesNotMatch(openWhenReady, /DocumentViewPicker|pickOneVideo/);
assert.match(picker, /class DocumentViewPickerAdapter/);

process.stdout.write('P6-C expired-history explicit reselect and no-auto-picker checks passed.\n');
