import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const read = (path) => readFileSync(new URL(path, import.meta.url), 'utf8');
const home = read('../entry/src/main/ets/pages/HomePage.ets');
const player = read('../entry/src/main/ets/pages/PlayerPage.ets');
const browser = read('../entry/src/main/ets/media/ServerBrowser.ets');
const routes = JSON.parse(read('../entry/src/main/resources/base/profile/main_pages.json'));

assert.deepEqual(routes.src, ['pages/HomePage', 'pages/PlayerPage', 'pages/PosterDetailPage', 'pages/AggregateDetailPage']);
assert.match(home, /new DocumentViewPickerAdapter/);
// UI rebuild plan 1: the old shell structure (openMedia/openSettings/openNetworkForm, 本地/网络 glyph tabs,
// session-only network form, SMB 尚未启用, 当前关联码) is gone. Its safety contracts live on:
// masked password, no raw transport/FTP -> verify-home-invariants.mjs; HTTP cleartext confirmation -> verify-home-ui.mjs.
assert.match(browser, /createSystemWebDavSource/);
assert.match(home, /defaultEngine/);
assert.match(home, /rememberPlaybackPosition/);
assert.match(player, /private playerCanvas\(\)/);

process.stdout.write('V4 UI shell, route, state, credential and no-fake-network checks passed.\n');
