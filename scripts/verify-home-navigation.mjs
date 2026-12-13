import assert from 'node:assert/strict';
const m = await import('../entry/src/main/ets/data/HomeNavigationModel.ts');
const folders = [{ uri: 'f1', title: 'A' }, { uri: 'f2', title: 'B', status: 'authorization-lost' }];
const servers = [{ id: 's1', name: 'S' }];
const loc = (kind, rootId, path) => ({ kind, rootId, path });

// keeps_valid_last (including authorization-lost folder and a server)
assert.deepEqual(m.resolveStartLocation(loc('local', 'f2', 'x'), folders, servers), loc('local', 'f2', 'x'));
assert.deepEqual(m.resolveStartLocation(loc('server', 's1', '/a'), folders, servers), loc('server', 's1', '/a'));
// falls_back_when_folder_removed
assert.deepEqual(m.resolveStartLocation(loc('local', 'gone', 'x'), folders, servers), loc('local', 'f1', ''));
assert.deepEqual(m.resolveStartLocation(undefined, folders, servers), loc('local', 'f1', ''));
// server removed
assert.deepEqual(m.resolveStartLocation(loc('server', 'gone', '/a'), folders, servers), loc('local', 'f1', ''));
// falls_back_to_server
assert.deepEqual(m.resolveStartLocation(loc('local', 'gone', ''), [], servers), loc('server', 's1', '/'));
// empty_when_nothing
assert.equal(m.resolveStartLocation(loc('local', 'gone', ''), [], []), undefined);

assert.deepEqual(m.breadcrumb('/S2/x'), [{ name: 'S2', path: '/S2' }, { name: 'x', path: '/S2/x' }]);
assert.deepEqual(m.breadcrumb('a/b'), [{ name: 'a', path: 'a' }, { name: 'b', path: 'a/b' }]);
assert.deepEqual(m.breadcrumb(''), []);
assert.deepEqual(m.breadcrumb('/'), []);
assert.equal(m.parentPath('/S2/x'), '/S2');
assert.equal(m.parentPath('/S2'), '');
assert.equal(m.parentPath('a/b'), 'a');
assert.equal(m.parentPath('a'), '');

const vids = [{ name: 'a', relativePath: 'a' }, { name: 'b', relativePath: 'b' }];
const s = m.playlistFor(vids, 1);
assert.equal(s.index, 1);
assert.deepEqual(s.items, vids);
assert.equal(m.parentPath('/S2/'), '');
assert.equal(m.parentPath('/S2/x/'), '/S2');
assert.equal(m.parentPath('a//b'), 'a');
assert.equal(m.parentPath('/'), '');
assert.equal(m.parentPath(''), '');
assert.equal(m.parentLocation(loc('local', 'f1', '')), undefined);
assert.equal(m.parentLocation(loc('server', 's1', '/')), undefined);
assert.equal(m.parentLocation(loc('server', 's1', '')), undefined);
assert.deepEqual(m.parentLocation(loc('server', 's1', '/S2')), loc('server', 's1', '/'));
assert.deepEqual(m.parentLocation(loc('server', 's1', '/S2/x')), loc('server', 's1', '/S2'));
assert.deepEqual(m.parentLocation(loc('local', 'f1', '/S2')), loc('local', 'f1', ''));
assert.deepEqual(m.parentLocation(loc('local', 'f1', 'a/b')), loc('local', 'f1', 'a'));
assert.deepEqual(m.playlistFor([], 3), { items: [], index: -1 });
assert.equal(m.playlistFor(vids, NaN).index, 0);
assert.equal(m.playlistFor(vids, -2).index, 0);
assert.equal(m.playlistFor(vids, 9).index, 1);
// server_last_with_no_servers_falls_back_to_folder
assert.deepEqual(m.resolveStartLocation(loc('server', 's1', '/a'), folders, []), loc('local', 'f1', ''));
// breadcrumb_decodes_names_only
assert.deepEqual(m.breadcrumb('/%E8%A7%86%E9%A2%91/a'), [{ name: '视频', path: '/%E8%A7%86%E9%A2%91' }, { name: 'a', path: '/%E8%A7%86%E9%A2%91/a' }]);
// Resume the selected episode in detail-page order, excluding unrelated files.
const { buildFolderView } = await import('../entry/src/main/ets/media/FolderBrowseModel.ts');
const resumeView = buildFolderView(['/Show.S01E10.mkv', '/Other.mkv', '/Show.S01E02.mkv'], '');
for (const kind of ['local', 'server']) {
  const queue = m.continueQueue(loc(kind, 'root', '/'), resumeView, '/Show.S01E10.mkv');
  assert.deepEqual(queue.items.map(v => v.name), ['Show.S01E02.mkv', 'Show.S01E10.mkv']);
  assert.equal(queue.index, 1);
  assert.match(queue.titles[queue.index], /S01E10/);
  assert.equal(m.continueQueue(loc(kind, 'root', '/'), resumeView, '/Other.mkv'), undefined);
}
console.log('OK verify-home-navigation');
