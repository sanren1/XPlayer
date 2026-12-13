import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { resumePositionOf, shouldSavePosition } from '../entry/src/main/ets/data/HomePageModel.ts';
import { noticeDue } from '../entry/src/main/ets/data/IntroOutroModel.ts';

const rd = (p) => readFileSync(`entry/src/main/ets/${p}`, 'utf8');

// P2: first playing writes a record at any position; later positions need 10 s
assert.equal(shouldSavePosition(0, false), true);
assert.equal(shouldSavePosition(500, false), true);
assert.equal(shouldSavePosition(9999, true), false);
assert.equal(shouldSavePosition(10000, true), true);
// P2: under 10 s never resumes
assert.equal(resumePositionOf(0), undefined);
assert.equal(resumePositionOf(9999), undefined);
assert.equal(resumePositionOf(undefined), undefined);
assert.equal(resumePositionOf(10000), 10000);

const page = rd('pages/PlayerPage.ets');
assert.match(page, /shouldSavePosition\(state\.positionMs, this\.currentVideoHistory !== undefined\)/);
assert.match(page, /resumePositionOf\(record\.positionMs\)/, 'network resume has the 10 s gate');
assert.match(rd('components/home/HomePlayback.ets'), /resumePositionOf\(r\.positionMs\)/, 'local resume has the 10 s gate');

// P1: notice shows on the first playing event of its own generation, once
assert.equal(noticeDue(undefined, 3, true), false);
assert.equal(noticeDue(3, 3, false), false);
assert.equal(noticeDue(3, 4, true), false);
assert.equal(noticeDue(3, 3, true), true);
assert.doesNotMatch(page, /await this\.controller\.open\(media, engineId, intro \?\? resumeMs\);\s*if \(intro !== undefined\) this\.showTransientOsd/);
assert.match(page, /noticeDue\(this\.pendingNoticeGeneration, state\.generation, state\.phase === 'playing'\)/);
assert.match(page, /this\.showTopNotice\('已跳过片头'/);
assert.match(page, /private showTopNotice\(text: string[\s\S]*?clearTimeout\(this\.noticeClearTimer\)[\s\S]*?this\.noticeClearTimer = setTimeout/);
const overlay = rd('components/player/PlayerOverlay.ets');
assert.match(overlay, /@Prop notice: string/);
assert.match(overlay, /if \(this\.notice !== '' && !this\.ended\) \{[\s\S]*?PlayerHudSurface\([\s\S]*?Text\(this\.notice\)/);
assert.match(overlay, /struct PlayerHudSurface[\s\S]*?\.systemMaterial\(this\.material\(\)\)/);
console.log('verify-v05-polish: ok');
