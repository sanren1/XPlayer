import assert from 'node:assert/strict';

const m = await import('../entry/src/main/ets/data/MediaInfoModel.ts');
const h = await import('../entry/src/main/ets/data/HomePageModel.ts');

const k = m.cacheKey('a', 1, 2);
assert.equal(k, m.cacheKey('a', 1, 2));
assert.notEqual(k, '30afe60f42d822d5');
assert.equal(m.resolveColorTag({ hdrVivid: true, colorTag: 'HLG' }), 'HLG');
assert.equal(m.resolveColorTag({ hdrVivid: true }), 'HDR Vivid');
assert.equal(m.resolveColorTag(undefined), '');
assert.equal(m.resolveColorTag({ hdrVivid: false }), '');
assert.match(k, /^[0-9a-f]{16}$/);
assert.notEqual(k, m.cacheKey('b', 1, 2));
assert.notEqual(k, m.cacheKey('a', 3, 2));
assert.notEqual(k, m.cacheKey('a', 1, 3));

assert.equal(m.formatSize(512), '512 B');
assert.equal(m.formatSize(1536), '1.5 KB');
assert.equal(m.formatSize(734003200), '700 MB');
assert.equal(m.formatSize(1073741824), '1 GB');
assert.equal(m.formatSize(0), '0 B');
assert.equal(m.formatSize(1023), '1023 B');
assert.equal(m.formatSize(1048575), '1 MB');
assert.equal(m.formatDuration(65000), '1:05');
assert.equal(m.formatDuration(3725000), '1:02:05');
assert.equal(m.thumbFrameTimeUs(undefined), 0);
assert.equal(m.thumbFrameTimeUs(0), 0);
assert.equal(m.thumbFrameTimeUs(-100), 0);
assert.equal(m.thumbFrameTimeUs(120000), 30000000); // 1/4 of 120s = 30s in us
assert.equal(m.thumbFrameTimeUs(3600000), 900000000); // 1/4 of 1h = 15m in us

assert.equal(h.tileCaption('a.mkv', false, undefined, { hdrVivid: true, sizeBytes: 734003200 }), 'MKV · HDR Vivid · 700 MB');
assert.equal(h.tileCaption('a.mp4', false, 662000, { hdrVivid: false, sizeBytes: 1 }), 'MP4 · 1 B · 看到 11:02');
assert.equal(h.tileCaption('a.mp4', true, 0, { hdrVivid: false, sizeBytes: 1 }), 'MP4 · 1 B · 已看完');

assert.equal(h.tileCaption('a.mkv', false, undefined), 'MKV');
assert.equal(h.tileCaption('a.mkv', false, 0, { hdrVivid: false, sizeBytes: 1536 }), 'MKV · 1.5 KB');
assert.equal(h.tileCaption('a.mkv', false, undefined, { hdrVivid: true }), 'MKV · HDR Vivid');

const q = new m.ProbeQueue();
assert.equal(q.push('x'), true);
assert.equal(q.push('x'), false);
q.markFailed('y');
assert.equal(q.push('y'), false);
q.reset();
assert.equal(q.next(), undefined);
assert.equal(q.push('y'), false);
assert.equal(q.push('x'), true);
assert.equal(q.next(), 'x');
q.markDone('x');
assert.equal(q.push('x'), false);

// ProbeScheduler: a stale run finishing must hand its slot to the new folder
const sc = new m.ProbeScheduler();
sc.begin(1);
['a1', 'a2', 'a3'].forEach((k) => sc.push(k));
assert.deepEqual(sc.take(2), ['a1', 'a2']);
assert.deepEqual(sc.take(2), []);
sc.begin(2); // folder B; A's two probes still in flight
['b1', 'b2', 'b3'].forEach((k) => sc.push(k));
assert.deepEqual(sc.take(2), [], 'both slots are still busy with stale runs');
assert.equal(sc.finish('a1', 1, true), false, 'stale result is dropped');
assert.deepEqual(sc.take(2), ['b1'], 'freed slot goes to folder B');
assert.equal(sc.finish('a2', 1, true), false);
assert.deepEqual(sc.take(2), ['b2']);
assert.equal(sc.finish('b1', 2, true), true);
assert.deepEqual(sc.take(2), ['b3']);
sc.reset();
assert.equal(sc.finish('b2', 2, true), false, 'after reset nothing is current');
console.log('verify-media-info ok');

// MediaInfoProbe source contract (not compiled here; the build covers types)
import fs from 'node:fs';
const probeSrc = fs.readFileSync(new URL('../entry/src/main/ets/media/MediaInfoProbe.ets', import.meta.url), 'utf8');
for (const needle of ['THUMB_WIDTH: number = 640', 'THUMB_HEIGHT: number = 360', 'JPEG_QUALITY: number = 85', 'createAVMetadataExtractor', 'createAVImageGenerator', 'fetchFrameByTime', 'createImagePacker', 'fs.OpenMode.READ_ONLY']) {
  assert.ok(probeSrc.includes(needle), `probe uses ${needle}`);
}
assert.ok(!probeSrc.includes('copyFile'), 'probe never copies the video');
const fin = probeSrc.slice(probeSrc.indexOf('async probe('));
assert.ok(fin.includes('fs.closeSync'), 'finally closes the fd');
// generator/pixels are released in the shared frame helper (probe + continue-frame capture)
const frameHelper = probeSrc.slice(probeSrc.indexOf('async function writeFrameJpeg'), probeSrc.indexOf('export async function removeContinueFrames'));
for (const [r, src] of [['generator', frameHelper], ['extractor', fin], ['pixels', frameHelper]]) assert.ok(new RegExp(`${r}\\.release\\(\\)`).test(src), `finally releases ${r}`);
for (const call of probeSrc.match(/recordDiagnostic\(\{[^}]*\}\)/g) ?? []) {
  assert.ok(!/uri|path|title/i.test(call), 'diagnostics carry no uri/path/title');
}
assert.ok(probeSrc.includes('MEDIA_PROBE_FAILED'));
assert.ok(probeSrc.includes('thumbFrameTimeUs('), 'probe extracts frame via thumbFrameTimeUs (~1/4 duration)');
assert.ok(probeSrc.includes('withTimeout('), 'probe guards metadata/frame extraction with timeout');
assert.match(probeSrc, /if \(timedOut\) \{\s*onLateResult\?\.\(value\)/);
assert.match(frameHelper, /PROBE_TIMEOUT_MS, \(latePixels: image\.PixelMap\)[\s\S]*?latePixels\.release\(\)/);
assert.ok(probeSrc.includes('loadDirEntries('), 'probe indexes thumbs directory to speed up cache lookups');

// Format badges and Atmos
for (const [t, c] of [['Dolby Vision', '#E5E7EB'], ['Dolby Atmos', '#E5E7EB'], ['HDR Vivid', '#F43F5E'], ['HDR10', '#60A5FA'],
  ['HDR10+', '#22D3EE'], ['HLG', '#34D399'], ['HDR', '#A78BFA'], ['HDR10 · BT.2020', '#60A5FA'], ['SDR', '#9CA3AF'], ['', '#9CA3AF']])
  assert.equal(m.badgeDotColor(t), c, t);
for (const n of ['Movie.2025.DDP5.1.Atmos.mkv', 'x.TrueHD.Atmos.7.1', 'ATMOS.mkv']) assert.equal(h.tileAudioBadge(n), 'Dolby Atmos', n);
for (const n of ['Atmosphere.mkv', 'atmospheric', 'a.mkv', '']) assert.equal(h.tileAudioBadge(n), '', n);
assert.equal(h.tileAudioBadge(undefined), '');
{
  const { readFileSync } = await import('node:fs');
  const rd = (f) => readFileSync(new URL('../entry/src/main/ets/' + f, import.meta.url), 'utf8');
  const badge = rd('components/FormatBadge.ets');
  assert.match(badge, /@Prop tag: string/);
  assert.match(badge, /#9E0A0C10/); assert.match(badge, /#38FFFFFF/);
  assert.match(rd('components/home/VideoTile.ets'), /FormatBadge\(\{ tag: this\.audioBadge \}\)/);
  assert.match(rd('components/player/PlayerOverlay.ets'), /FormatBadge\(\{ tag: this\.colorTag \}\)/);
  assert.match(rd('components/player/PlayerOverlay.ets'), /FormatBadge\(\{ tag: this\.audioBadge \}\)/);
  assert.match(rd('player/EngineFacts.ets'), /codec-profile/);
  for (const line of rd('player/EngineFacts.ets').split('\n').filter((l) => /atmos/i.test(l)))
    assert.ok(!/fileName|title|uri|path/i.test(line), 'player does not infer Atmos from names: ' + line);
}
console.log('badges/atmos OK');
