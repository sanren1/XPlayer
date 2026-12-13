import assert from 'node:assert/strict';

const { buildFolderView, sortVideos, directVideoCount, directFolderCount } =
  await import('../entry/src/main/ets/media/FolderBrowseModel.ts');

const v = (name) => ({ name, relativePath: `/${name}` });
const none = () => undefined;

// natural_episode_order
const eps = sortVideos([v('第 10 话.mkv'), v('第 2 话.mkv'), v('第 1 话.mkv')], 'name', true, none);
assert.deepEqual(eps.map((e) => e.name), ['第 1 话.mkv', '第 2 话.mkv', '第 10 话.mkv']);

const paths = ['/a.mp4', '/S1/e1.mkv', '/S1/e2.mkv', '/S2/x/y.mp4'];

// root_view
const root = buildFolderView(paths, '');
assert.equal(root.exists, true);
assert.deepEqual(root.folders.map((f) => f.name), ['S1', 'S2']);
assert.equal(root.folders[0].videoCount, 2);
assert.equal(root.folders[0].path, '/S1');
assert.equal(root.folders[1].videoCount, 0);
assert.equal(root.folders[0].folderCount, 0);
assert.equal(root.folders[1].folderCount, 1);
assert.equal(directFolderCount(['/S2/x/1.mp4', '/S2/x/z/2.mp4', '/S2/y/3.mp4', '/S20/z/4.mp4'], '/S2/'), 2);
assert.deepEqual(root.videos.map((e) => e.name), ['a.mp4']);
assert.equal(root.videos[0].relativePath, '/a.mp4');

// nested_view
const nested = buildFolderView(paths, '/S2');
assert.equal(nested.exists, true);
assert.deepEqual(nested.folders.map((f) => f.name), ['x']);
assert.equal(nested.folders[0].path, '/S2/x');
assert.equal(nested.folders[0].videoCount, 1);
assert.deepEqual(nested.videos, []);

// missing_path
const gone = buildFolderView(paths, '/gone');
assert.equal(gone.exists, false);
assert.deepEqual(gone.folders, []);
assert.deepEqual(gone.videos, []);

// folders sorted naturally
const seasons = buildFolderView(['/S10/a.mp4', '/S2/a.mp4'], '');
assert.deepEqual(seasons.folders.map((f) => f.name), ['S2', 'S10']);

assert.equal(directVideoCount(paths, '/S1'), 2);
assert.equal(directVideoCount(paths, ''), 1);

// recent_sort
const times = { '/a': 5, '/b': 9 };
const recent = sortVideos([{ name: 'a', relativePath: '/a' }, { name: 'c', relativePath: '/c' }, { name: 'b', relativePath: '/b' }],
  'recent', false, (p) => times[p]);
assert.deepEqual(recent.map((e) => e.name), ['b', 'a', 'c']);

// edge cases
assert.deepEqual(buildFolderView(paths, '/S1/'), buildFolderView(paths, '/S1'));
assert.deepEqual(buildFolderView(['/S1/a.mp4', '/S10/b.mp4'], '/S1').videos.map((e) => e.name), ['a.mp4']);
assert.equal(buildFolderView(paths, '/a.mp4').exists, false);
const asc = sortVideos([{ name: 'c', relativePath: '/c' }, { name: 'a', relativePath: '/a' }, { name: 'b', relativePath: '/b' }],
  'recent', true, (p) => times[p]);
assert.deepEqual(asc.map((e) => e.name), ['a', 'b', 'c']);
const tie = sortVideos([{ name: 'z', relativePath: '/z' }, { name: 'y', relativePath: '/y' }], 'recent', false, none);
assert.deepEqual(tie.map((e) => e.name), ['y', 'z']);

console.log('folder browse OK');

// recent_defaults_newest_first
{
  const { defaultAscending } = await import('../entry/src/main/ets/media/FolderBrowseModel.ts');
  assert.equal(defaultAscending('name'), true);
  assert.equal(defaultAscending('recent'), false);
  const t = { '/a': 1, '/b': 3, '/c': 2 };
  const recent = sortVideos([v('a'), v('b'), v('c')], 'recent', defaultAscending('recent'), (p) => t[p]);
  assert.deepEqual(recent.map((e) => e.name), ['b', 'c', 'a']);
}
