import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const read = (p) => readFileSync(new URL(`../entry/src/main/ets/${p}`, import.meta.url), 'utf8');

const port = read('player/MpvTrackSubtitlePort.ets');
assert.match(port, /setSubtitlePos\(pos:\s*number\)/);
assert.match(port, /setProperty\('sub-pos'/);
assert.match(port, /setSubtitleAssOverride\(/);
assert.match(port, /setProperty\('sub-ass-override'/);
assert.match(port, /setSubtitleCodepage\(/);
assert.match(port, /setProperty\('sub-codepage'/);

const menus = read('components/player/PlayerAnchorMenus.ets');
assert.match(menus, /-500ms[\s\S]*?\+500ms/);
assert.match(menus, /字幕位置/);
assert.match(menus, /覆盖 ASS 样式/);
assert.match(read('components/settings/pages/SubtitlesSettingsPage.ets'), /GB18030/);
assert.match(menus, /PlayerAudioMenu[\s\S]*?音频夜间模式/);

const page = read('pages/PlayerPage.ets');
assert.match(page, /WebDavPlaybackLeaseRegistry\.progressIdentity\(route\.media\.uri\)/, 'WebDAV derives a serverId-based folderKey for intro/outro');

const info = read('components/home/FileInfoDialog.ets');
assert.match(info, /GroupCard/);
assert.match(info, /分辨率/);
assert.match(info, /dialogTransition\(true, this\.compactPanel\)/);
assert.match(read('components/SheetDialog.ets'), /panel \? Motion\.springPanel : Motion\.springQuick/);

console.log('P2-2 player depth: subtitle delay steps/pos/ASS override/codepage, unified audio menu, WebDAV intro/outro key & rich FileInfoDialog passed.');
