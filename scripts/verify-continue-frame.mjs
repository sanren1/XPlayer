import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const rd = (p) => readFileSync(new URL(`../entry/src/main/ets/${p}`, import.meta.url), 'utf8').replaceAll('\r\n', '\n');
const m = await import('../entry/src/main/ets/data/MediaInfoModel.ts');

// opaque key + time conversion
const id = 'file://media/Movies/My Show/ep1.mkv';
assert.match(m.continueFrameKey(id), /^[0-9a-f]{16}$/);
assert.equal(m.continueFrameKey(id), m.continueFrameKey(id));
assert.notEqual(m.continueFrameKey(id), m.continueFrameKey(id + '2'));
assert.ok(!m.continueFrameKey(id).includes('ep1'));
assert.equal(m.continueFrameTimeUs(90500), 90500000);
assert.equal(m.continueFrameTimeUs(-5), 0);
assert.equal(m.continueFrameTimeUs(Number.NaN), 0);

// MediaInfoProbe: shared frame helper, captureFrameAt, removal
const probe = rd('media/MediaInfoProbe.ets');
assert.ok(/ captureFrameAt\(uri: string, positionMs: number, key: string\): Promise<string \| undefined>/.test(probe));
assert.ok(/continueFrameTimeUs\(positionMs\)/.test(probe), 'frame time from positionMs');
assert.equal(probe.match(/fetchFrameByTime\(/g).length, 1, 'single fetchFrameByTime shared by probe and capture');
assert.ok(probe.includes('/continue'), 'writes under cacheDir/continue');
assert.ok(/const pendingFrames: Map<string, Promise<string \| undefined>>/.test(probe), 'pending captures tracked');
assert.ok(/pendingFrames\.set\(key, work\)/.test(probe) && /pendingFrames\.delete\(key\)/.test(probe));
assert.ok(/if \(inFlight !== undefined\) await inFlight;/.test(probe), 'continueFrame awaits the in-flight capture');
assert.ok(/`\$\{key\}-\$\{Math\.floor\(positionMs \/ 1000\)\}\.jpg`/.test(probe), 'file name carries position seconds');
assert.ok(/startsWith\(`\$\{key\}-`\)/.test(probe), 'frames matched by key prefix');
assert.ok(/if \(old !== name\) await fs\.unlink/.test(probe), 'older frames of the key removed after a new write');
assert.ok(/for \(const name of await listFrames\(dir, continueFrameKey\(mediaId\)\)\) await fs\.unlink/.test(probe), 'removal by prefix');
assert.ok(/export async function removeContinueFrames\(cacheDir: string, mediaId\?: string\)/.test(probe));
assert.ok(!/recordDiagnostic\([^)]*(uri|path)/.test(probe.replace(/platformCode/g, '')), 'no path in diagnostics');

// Loader: prefers the saved frame, keeps folder thumbnail otherwise
const loader = rd('components/home/MediaInfoLoader.ets');
assert.ok(/readonly frames: Map<string, string>/.test(loader));
assert.ok(/probe\.continueFrame\(record\.mediaId\)/.test(loader));
const entries = rd('components/home/HomeEntries.ets');
assert.match(entries, /const uri: string \| undefined = item\.localUri;[\s\S]*?thumbPath: uri === undefined \? undefined : frames\.get\(uri\) \?\? facts\.get\(uri\)\?\.thumbPath/, 'local frame first, then the ordinary thumbnail');
const home = rd('pages/HomePage.ets');
assert.equal((home.match(/this\.loader\.frames/g) ?? []).length, 2);
assert.ok(home.split('\n').length < 640);

// PlayerPage: local only, fire-and-forget with catch, on teardown and episode switch
const page = rd('pages/PlayerPage.ets');
const fn = page.match(/private captureContinueFrame\(\): void \{[\s\S]*?\n  \}\n/);
assert.ok(fn, 'captureContinueFrame exists');
assert.ok(
  fn[0].includes('WebDavPlaybackLeaseRegistry.isLeaseUri') ||
    (fn[0].includes('this.isAnyNetworkLeaseUri(') && /isAnyNetworkLeaseUri\([\s\S]*?WebDavPlaybackLeaseRegistry\.isLeaseUri/.test(page)),
  'skips network lease uris'
);
assert.ok(/\.catch\(\(\): void => \{\}\)/.test(fn[0]) && !/await /.test(fn[0]), 'fire-and-forget');
assert.equal((page.match(/this\.captureContinueFrame\(\)/g) ?? []).length, 2, 'teardown + episode switch');
assert.ok(!/await this\.captureContinueFrame/.test(page));

// history deletion removes the frame silently
const hist = rd('data/PlaybackHistory.ets');
assert.ok(hist.includes('removeContinueFrames(this.context.cacheDir, mediaId)') && hist.includes('removeContinueFrames(this.context.cacheDir)'));
console.log('verify-continue-frame ok');
