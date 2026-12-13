import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const rd = (f) => readFileSync(new URL('../entry/src/main/ets/' + f, import.meta.url), 'utf8');

const m = await import('../entry/src/main/ets/data/HomePageModel.ts');

assert.deepEqual(m.continueCaption('Example.Show.S02E03.1080p.mkv', 35000, 100000),
  { title: 'Example Show', detail: '第2季第3集 · 剩余 1:05' });
assert.deepEqual(m.continueCaption('电影.2024.1080p.mkv', 35000, 0), { title: '电影', detail: '已看 0:35' });
assert.equal(m.continueCaption('Movie.12.mkv', 35000, 100000).detail, '剩余 1:05');
assert.equal(m.formatTime(65000), '1:05');
assert.equal(m.formatTime(3725000), '1:02:05');
assert.equal(m.baseName('/a/b/%E8%A7%86%E9%A2%91.mp4'), '视频.mp4');
assert.equal(m.baseName('/a/'), '未命名视频');
assert.equal(m.folderOf('/a/b/c.mp4'), '/a/b');
assert.equal(m.folderOf('/c.mp4'), '/');
assert.equal(m.toServerRelative('/dav', '/dav/Movies'), '/Movies');
assert.equal(m.toServerRelative('/dav', '/dav/Movies/'), '/Movies');
assert.equal(m.toServerRelative('/dav', '/dav'), '/');
assert.equal(m.toServerRelative('/dav/', '/dav/'), '/');
assert.equal(m.toServerRelative('/dav', '/other/x'), undefined, 'outside the prefix');
assert.equal(m.toServerRelative('/dav', '/davx/y'), undefined, 'sibling with the same leading text');
assert.equal(m.toServerRelative('/', '/Movies/e1.mkv'), '/Movies/e1.mkv', 'root prefix is a no-op');
assert.equal(m.toServerRelative('/remote.php/dav/files/u', '/remote.php/dav/files/u/A/b.mp4'), '/A/b.mp4');
assert.equal(m.toServerAbsolute('/dav', '/Movies'), '/dav/Movies');
assert.equal(m.toServerAbsolute('/dav', '/'), '/dav');
assert.equal(m.toServerAbsolute('/dav/', ''), '/dav');
assert.equal(m.toServerAbsolute('/', '/Movies'), '/Movies');
assert.equal(m.toServerAbsolute('/', '/'), '/');
assert.equal(m.toServerAbsolute('/remote.php/dav/files/u', '/A/b.mp4'), '/remote.php/dav/files/u/A/b.mp4');
for (const p of ['/', '/Movies', '/Movies/e1.mkv'])
  assert.equal(m.toServerRelative('/dav', m.toServerAbsolute('/dav', p)), p, 'round trip');
assert.deepEqual(m.relativeServerView('/dav', {
  folders: [{ name: 'Movies', path: '/dav/Movies', videoCount: 0 }, { name: 'x', path: '/elsewhere', videoCount: 0 }],
  videos: [{ name: 'a.mp4', relativePath: '/dav/a.mp4' }, { name: 'self', relativePath: '/dav' }],
  exists: true
}), { folders: [{ name: 'Movies', path: '/Movies', videoCount: 0 }], videos: [{ name: 'a.mp4', relativePath: '/a.mp4' }], exists: true });

const a = { uri: 'a', title: 'A', status: 'ready' };
const b = { uri: 'b', title: 'B', status: 'authorization-lost' };
const c = { uri: 'c', title: 'C', status: 'ready' };
assert.deepEqual(m.mergeFolder([a, b], c, undefined), [a, b, c], 'add appends');
assert.deepEqual(m.mergeFolder([a, b], c, 'b'), [a, c], 'reauthorize replaces in place');
assert.deepEqual(m.mergeFolder([a, b], { ...a, title: 'A2' }, undefined), [{ ...a, title: 'A2' }, b], 'same uri never duplicates');
assert.deepEqual(m.mergeFolder([a, c, b], c, 'b'), [a, c], 'reauth to an existing uri keeps one entry');

assert.equal(m.withFolderStatus([a, b], 'a', 'ready'), undefined, 'no change -> undefined');
assert.deepEqual(m.withFolderStatus([a, b], 'b', 'ready'), [a, { uri: 'b', title: 'B', status: 'ready' }]);

const s1 = { id: '1', name: 'one' };
const s2 = { id: '2', name: 'two' };
assert.deepEqual(m.upsertServer([s1], s2), [s1, s2]);
assert.deepEqual(m.upsertServer([s1, s2], { id: '1', name: 'uno' }), [{ id: '1', name: 'uno' }, s2]);

const rec = (id, pos, done) => ({ mediaId: id, uri: id, title: id, positionMs: pos, completed: done, lastPlayedAtMs: 1 });
const hist = [rec('a', 0, false), rec('b', 60000, false), rec('c', 1, true), rec('d', 20000, false), rec('e', 30000, false), rec('f', 40000, false)];
assert.deepEqual(m.continueRecords(hist, true).map((r) => r.mediaId), ['b', 'd', 'e', 'f']);
assert.deepEqual(m.continueRecords(hist, false), []);
assert.equal(m.worthRemembering(9999, false), false); assert.equal(m.worthRemembering(10000, false), true); assert.equal(m.worthRemembering(0, true), true);
assert.equal(m.shortTitle('short.mkv', 24), 'short');
assert.equal(m.episodeTag('[DBD-Raws][大剑][03][1080P][BDRip][HEVC-10bit][FLAC].mkv'), '03');
assert.equal(m.episodeTag('Cyberpunk.Edgerunners.S01E03.1080p.NF.WEB-DL.DDP5.1.Atmos.H.264.mkv'), 'S01E03');
assert.equal(m.episodeTag('Obsession.2025.2160p.MA.WEB-DL.DDP5.1.Atmos.DV.HDR.H.265-BYNDR.mkv'), undefined);
assert.equal(m.episodeTag('[Lilith-Raws] Tengen Toppa Gurren Lagann - 01 [Baha][WEB-DL][1080p][AVC AAC][CHT][MP4].mp4'), '01');
assert.equal(m.episodeTag('Atonement.2007.BluRay.1080p.DTS.x264.mkv'), undefined);
assert.equal(m.episodeTag('Long Title - 03'), '03');
assert.equal(m.episodeTag('Se7en.1995.mkv'), undefined);
assert.equal(m.episodeTag('Mile.22.2018.mkv'), undefined);
assert.equal(m.episodeTag('鬼灭之刃 第12集.mp4'), '第12集');
assert.equal(m.episodeTag('cyberpunk.s01e03.mkv'), 'S01E03');
assert.ok(!rd('data/HomePageModel.ts').includes('(?<=') && !rd('data/HomePageModel.ts').includes('(?<!'), 'no lookbehind in HomePageModel');
const cut = m.shortTitle('[DBD-Raws][大剑][03][1080P][BDRip][HEVC-10bit][FLAC].mkv', 24);
assert.equal(cut.length, 24); assert.ok(cut.startsWith('[DBD-Raws]') && cut.endsWith('… 03'));
assert.ok(m.shortTitle('Atonement.2007.BluRay.1080p.DTS.x264-GROUP.mkv', 24).endsWith('…'));
assert.match(rd('components/EmptyState.ets'), /if \(this\.actionLabel !== ''\) \{\s*(?:Text|Button|ImmersivePressSurface)/, 'no empty action pill');
assert.ok(rd('pages/PlayerPage.ets').includes('worthRemembering('), 'player skips sub-10s history');

assert.equal(m.watchedRecord({ ...rec('1', 5, false), durationMs: 10 }, '1', 't', 9).positionMs, 10, 'watched -> end');
assert.equal(m.watchedRecord({ ...rec('1', 5, false), durationMs: 10 }, '1', 't', 9).completed, true);
assert.equal(m.watchedRecord(undefined, 'u', 't', 9).durationMs, undefined);
assert.equal(m.watchedRecord(undefined, 'u', 't', 9).positionMs, 0);
assert.deepEqual(m.watchedRecord({ ...rec('1', 5, false), preferences: { subtitleTrackId: null } }, '1', 't', 9).preferences,
  { subtitleTrackId: null }, 'marking a video watched preserves remembered tracks');
const watchedWithPrefs = { ...rec('1', 5000, true), preferences: { subtitleTrackId: null } };
assert.deepEqual(m.unwatchedRecord(watchedWithPrefs), { ...watchedWithPrefs, positionMs: 0, completed: false });
assert.equal(m.unwatchedRecord(rec('1', 5000, true)), undefined);

// display_decoding_keeps_raw_on_malformed
assert.equal(m.displayText('/%E8%A7%86%E9%A2%91/a'), '/视频/a');
assert.equal(m.displayText('/100%/a'), '/100%/a');
assert.equal(m.folderOf('/%E8%A7%86%E9%A2%91/a.mp4'), '/视频');
// unknown_count_survives_relative_view
assert.equal(m.relativeServerView('/dav', { folders: [{ name: 'x', path: '/dav/x', videoCount: -1 }], videos: [], exists: true }).folders[0].videoCount, -1);

// folder summaries distinguish known empty folders from unqueried network listings
assert.equal(m.folderTileSummary(-1, -1), '文件夹');
assert.equal(m.folderTileSummary(0, 0), '空文件夹');
assert.equal(m.folderTileSummary(0, 2), '2 个视频');
assert.equal(m.folderTileSummary(2, 0), '2 个文件夹');
assert.equal(m.folderTileSummary(2, 3), '2 个文件夹 · 3 个视频');

// tile_caption_joins_known_parts
assert.equal(m.tileCaption('a.mkv', false, 662000), 'MKV · 看到 11:02');
assert.equal(m.tileCaption('a.mp4', true, 5000), 'MP4 · 已看完');
assert.equal(m.tileCaption('a.ts', false, undefined), 'TS');
assert.equal(m.tileCaption('a.mkv', false, 662000, { hdrVivid: false, colorTag: 'Dolby Vision', sizeBytes: 1536 }),
  'MKV · Dolby Vision · 1.5 KB · 看到 11:02');
assert.equal(m.tileCaption('noext', false, 0), '');
assert.equal(m.tileCaption('.hidden', false, 0), '');

// narrow_tab_follows_location
assert.equal(m.tabForLocation({ kind: 'local', rootId: 'a', path: '' }, false), 'local');
assert.equal(m.tabForLocation({ kind: 'server', rootId: 'a', path: '/' }, false), 'network');
assert.equal(m.tabForLocation(undefined, false), 'local'); assert.equal(m.tabForLocation(undefined, true), 'continue');
assert.equal(m.sameLocation({ kind: 'local', rootId: 'a', path: 'x' }, { kind: 'local', rootId: 'a', path: 'x' }), true);
assert.equal(m.sameLocation({ kind: 'local', rootId: 'a', path: 'x' }, { kind: 'local', rootId: 'a', path: 'y' }), false);
assert.equal(m.sameLocation({ kind: 'local', rootId: 'a', path: '' }, { kind: 'server', rootId: 'a', path: '' }), false);
assert.equal(m.sameLocation(undefined, { kind: 'local', rootId: 'a', path: '' }), false);

// narrow_memory_per_tab
const L = { kind: 'local', rootId: 'a', path: 'x' }, S = { kind: 'server', rootId: 's', path: '/' };
let mem = m.remember(m.remember(m.EMPTY_MEMORY, L), S);
assert.deepEqual([m.memoryOf(mem, 'local'), m.memoryOf(mem, 'network'), m.memoryOf(mem, 'bt'), m.memoryOf(mem, 'settings')],
  [L, S, undefined, undefined]);
assert.deepEqual(m.memoryOf(m.forget(mem, 'local'), 'local'), undefined);
assert.deepEqual(m.memoryOf(m.forget(mem, 'local'), 'network'), S);
const pruned = m.pruneMemory(mem, [{ uri: 'a', title: 'A' }], []);
assert.deepEqual([pruned.local, pruned.server], [L, undefined]);

console.log('verify-home-page-model OK');

assert.equal(m.matchesQuery('Season 1', ' season '), true); assert.equal(m.matchesQuery('abc', 'x'), false); assert.equal(m.matchesQuery('abc', ''), true);
assert.equal(m.tileA11y('E01', '24:00', 0.5, false), 'E01，时长 24:00，已看 50%');
assert.equal(m.tileA11y('E01', undefined, undefined, true), 'E01，已看完');
