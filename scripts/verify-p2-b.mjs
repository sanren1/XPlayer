import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const read = (path) => readFileSync(new URL(path, import.meta.url), 'utf8');
const repository = read('../entry/src/main/ets/media/HomeMediaRepository.ets');
const home = read('../entry/src/main/ets/pages/HomePage.ets');
const ability = read('../entry/src/main/ets/entryability/EntryAbility.ets');
const content = read('../entry/src/main/ets/components/home/FolderContent.ets');
const moduleProfile = JSON.parse(read('../entry/src/main/module.json5'));
const packageProfile = JSON.parse(read('../entry/oh-package.json5'));

// READ_IMAGEVIDEO is system_basic on the API 24/26 SDK and must not be requested by this normal app.
assert.doesNotMatch(`${repository}\n${home}\n${ability}\n${JSON.stringify(moduleProfile)}`,
  /READ_IMAGEVIDEO|PhotoAccessHelper|requestPermissionsFromUser|system-videos/);
assert.deepEqual(moduleProfile.module.requestPermissions.map((item) => item.name),
  ['ohos.permission.INTERNET', 'ohos.permission.GET_NETWORK_INFO', 'ohos.permission.FILE_ACCESS_PERSIST', 'ohos.permission.KEEP_BACKGROUND_RUNNING', 'ohos.permission.VIBRATE']);
assert.doesNotMatch(JSON.stringify(moduleProfile) + JSON.stringify(packageProfile),
  /WRITE_IMAGEVIDEO|READ_MEDIA|WRITE_MEDIA/);

// API 24 local access remains user-initiated through the system picker.
assert.match(repository, /export type MediaSourceId = 'recent' \| 'this-selection'/);
assert.match(repository, /addPickedVideo\(uri: string\)/);
assert.match(repository, /title: `已选择的视频 \$\{this\.nextPickedId\}`/);
assert.match(home, /DocumentViewPickerAdapter/);
assert.match(home, /pickOneVideo\(/);
// UI rebuild plan 1: the old '选择视频' state card and the HomeMediaRepository-backed home are gone (the
// repository file itself is still checked above). Single files are still picked only through the system picker.
assert.doesNotMatch(repository, /preferences|copyFile|fileIo\.|hilog\.|console\./i);
assert.deepEqual(Object.keys(packageProfile.dependencies).sort(), ['@mpv-ohos/mpv-arkts', 'libxplayer_smb.so', 'libxplayer_torrent.so']);
// pages/Index.ets (P0 harness, never routed) was deleted in UI rebuild plan 1, so its hash pin is retired.

// The alternative engine is an explicit per-item menu choice in the rebuilt folder view.
assert.match(content, /用 AVPlayer 播放/);
assert.match(content, /用 MPV 播放/);
assert.doesNotMatch(home, /auto.*(play|fallback)|switchEngine\(/i);

process.stdout.write('P2-B normal-app permission boundary, Picker-only local access, privacy, and explicit engine-route checks passed.\n');
