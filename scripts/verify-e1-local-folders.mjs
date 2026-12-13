import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { decodePreferences, encodePreferences } from '../entry/src/main/ets/data/PreferencesModel.ts';

const read = (path) => readFileSync(new URL(path, import.meta.url), 'utf8');
const moduleProfile = JSON.parse(read('../entry/src/main/module.json5'));
const home = read('../entry/src/main/ets/pages/HomePage.ets');
const sidebar = read('../entry/src/main/ets/components/home/FloatingSidebar.ets');
const content = read('../entry/src/main/ets/components/home/FolderContent.ets');
const repository = read('../entry/src/main/ets/media/LocalFolderRepository.ets');
const model = read('../entry/src/main/ets/data/LocalFolderModel.ts');
const preferences = read('../entry/src/main/ets/data/PreferencesModel.ts');

assert.deepEqual(moduleProfile.module.requestPermissions.map((item) => item.name),
  ['ohos.permission.INTERNET', 'ohos.permission.GET_NETWORK_INFO', 'ohos.permission.FILE_ACCESS_PERSIST', 'ohos.permission.KEEP_BACKGROUND_RUNNING', 'ohos.permission.VIBRATE']);
assert.match(repository, /DocumentSelectMode\.FOLDER/);
assert.match(repository, /persistPermission/);
assert.match(repository, /activatePermission/);
assert.match(repository, /checkPersistentPermission/);
assert.match(repository, /revokePermission/);
assert.match(repository, /OperationMode\.READ_MODE/);
assert.match(repository, /fs\.listFile/);
assert.match(repository, /fileUri\.getUriFromPath/);
assert.match(repository, /file:\/\/docs\//);
assert.match(repository, /storage\/Users\//);
assert.doesNotMatch(repository, /fs\.listFile\(folder\.uri/);
assert.match(repository, /OperationMode.READ_MODE \| fileShare.OperationMode.WRITE_MODE/);
assert.match(repository, /recordDiagnostic/);
assert.match(repository, /platformCode/);
assert.match(repository, /recursion:\s*true/);
assert.match(repository, /VIDEO_SUFFIXES/);
assert.doesNotMatch(repository, /CREATE_MODE|DELETE_MODE|RENAME_MODE/);
assert.doesNotMatch(`${moduleProfile}\n${repository}\n${home}`, /READ_IMAGEVIDEO|ACCESS_USER_FULL_DISK/);
// UI rebuild plan 1: add / reauthorize / remove moved from HomePage into the sidebar and folder view.
assert.match(sidebar, /添加文件夹/);
assert.match(content, /重新授权/);
assert.match(sidebar, /移除文件夹/);
assert.match(home, /revokeReadPermission\(folder\)/);
assert.match(home, /localFolders/);
assert.match(preferences, /localFolders/);
assert.match(model, /authorization-lost/);

const raw = encodePreferences({
  schemaVersion: 1,
  defaultEngine: 'avplayer',
  rememberPlaybackPosition: true,
  localFolders: [{ uri: 'file://opaque-folder', title: 'Movies', status: 'ready' }]
});
assert.ok(raw);
assert.deepEqual(decodePreferences(raw).settings.localFolders,
  [{ uri: 'file://opaque-folder', title: 'Movies', status: 'ready' }]);
assert.equal(encodePreferences({
  schemaVersion: 1,
  defaultEngine: 'avplayer',
  rememberPlaybackPosition: true,
  localFolders: [{ uri: '', title: 'Movies', status: 'ready' }]
}), undefined);

process.stdout.write('E1.1 local folder picker, read-only persistent ACL, scan, persistence, reauthorize and revoke checks passed.\n');
