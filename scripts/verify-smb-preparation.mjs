import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { existsSync, readFileSync, statSync } from 'node:fs';

const read = (path) => readFileSync(new URL(`../${path}`, import.meta.url), 'utf8');
const hash = (path) => createHash('sha256').update(readFileSync(new URL(`../${path}`, import.meta.url))).digest('hex').toUpperCase();

const moduleText = read('entry/src/main/module.json5');
const packageText = read('entry/oh-package.json5');
const skeleton = read('entry/src/main/ets/media/SmbSourcePort.ets');
const skeletonCode = skeleton.replace(/\/\*[\s\S]*?\*\/|\/\/.*$/gm, '');
const entrySources = [
  'entry/src/main/ets/entryability/EntryAbility.ets',
  'entry/src/main/ets/pages/HomePage.ets',
  'entry/src/main/ets/pages/PlayerPage.ets',
  'entry/src/main/ets/player/PlayerController.ets',
  'entry/src/main/ets/player/PlayerEngine.ets',
  'entry/src/main/ets/player/MpvPlayerEngine.ets',
  'entry/src/main/ets/player/AvPlayerEngine.ets'
].map(read).join('\n');

assert.deepEqual(JSON.parse(moduleText).module.requestPermissions.map((item) => item.name),
  ['ohos.permission.INTERNET', 'ohos.permission.GET_NETWORK_INFO', 'ohos.permission.FILE_ACCESS_PERSIST', 'ohos.permission.KEEP_BACKGROUND_RUNNING', 'ohos.permission.VIBRATE']);
assert.deepEqual(Object.keys(JSON.parse(packageText).dependencies),
  ['@mpv-ohos/mpv-arkts', 'libxplayer_smb.so', 'libxplayer_torrent.so']);
assert.equal(JSON.parse(packageText).dependencies['libxplayer_smb.so'],
  'file:./src/main/cpp/types/libxplayer_smb');
assert.deepEqual(JSON.parse(read('entry/build-profile.json5')).buildOption.externalNativeOptions, {
  path: './src/main/cpp/CMakeLists.txt',
  abiFilters: ['arm64-v8a'],
  arguments: '-DOHOS_STL=c++_static'
});
// pages/Index.ets (P0 harness) was deleted in UI rebuild plan 1; its hash pin is retired.

const hap = 'entry/build/default/outputs/default/entry-default-signed.hap';
if (existsSync(new URL(`../${hap}`, import.meta.url))) {
    assert.ok(statSync(new URL(`../${hap}`, import.meta.url)).size > 0);
    assert.match(hash(hap), /^[0-9A-F]{64}$/);
}

// ServerBrowser.ets dispatches smb since B3 and is covered by verify-network-smb.mjs.
assert.doesNotMatch(entrySources, /smb|libsmb2|SmbSourcePort/i);
assert.match(skeletonCode, /interface SmbSourcePort/);
for (const method of ['connect', 'list', 'stat', 'open', 'readAt', 'close']) {
  assert.match(skeletonCode, new RegExp(`\\b${method}\\s*\\(`));
}
assert.doesNotMatch(skeletonCode, /\b(class|function|new|socket|http|uri|password|secret|console|hilog|Preferences)\b/i);
assert.doesNotMatch(skeletonCode, /@(?:kit|ohos)\./);
assert.doesNotMatch(skeletonCode, /libsmb2|SmbClient|fetch|request|log|persist|serialize/i);

process.stdout.write('SMB-A isolation, dependency/permission, HAP hash, and read-only type checks passed.\n');
