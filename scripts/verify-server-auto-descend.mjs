import assert from 'node:assert/strict';
import { autoDescendTarget, descendServerView } from '../entry/src/main/ets/media/FolderBrowseModel.ts';
const listing = (path, names, videos = []) => ({
  exists: true, videos, folders: names.map((name) => ({ name, path: path + '/' + name, videoCount: -1 }))
});
const root = listing('', ['.hidden', '@eaDir', 'Subs', 'Share']);
assert.equal(autoDescendTarget(root, 0), '/Share');
assert.equal(autoDescendTarget(listing('', ['Share'], [{}]), 0), undefined);
assert.equal(autoDescendTarget(listing('', ['One', 'Two']), 0), undefined);
assert.equal(autoDescendTarget(root, 3), undefined);
assert.equal((await descendServerView('/', root, false, () => { throw Error('breadcrumb did a list'); }, () => true)).path, '/');
let calls = 0;
const result = await descendServerView('/', root, true, async (path) => {
  calls++;
  return listing(path, ['Next']);
}, () => true);
assert.equal(calls, 3);
assert.equal(result.path, '/Share/Next/Next');
assert.equal((await descendServerView('/', root, true, async () => { throw Error('list'); }, () => true)).view, root);
