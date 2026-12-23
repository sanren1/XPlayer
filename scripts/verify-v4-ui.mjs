import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const read = (path) => readFileSync(new URL(`../${path}`, import.meta.url), 'utf8');
const home = read('entry/src/main/ets/pages/HomePage.ets');
const homeEntries = read('entry/src/main/ets/components/home/HomeEntries.ets');
const playback = read('entry/src/main/ets/components/home/HomePlayback.ets');
const repository = read('entry/src/main/ets/media/HomeMediaRepository.ets');
const manifest = JSON.parse(read('entry/src/main/resources/base/profile/main_pages.json'));
const prefs = read('entry/src/main/ets/data/PreferencesModel.ts');

assert.deepEqual(manifest.src, ['pages/HomePage', 'pages/PlayerPage', 'pages/PosterDetailPage', 'pages/AggregateDetailPage']);
// UI rebuild plan 1 replaced the V4 shell: text tabs, 本地/网络 segmented capsule, settings/network
// overlays, swipe folder list, sort/layout cycle, card overflow menu and their exact geometry are gone
// (the new sidebar/folder view/settings panel are checked by verify-home-ui.mjs). Behaviour that still
// matters is re-pointed: back handling, Esc closes the top layer, focus returns to the settings entry,
// the card plays with the default engine, and finished items never resume.
assert.match(home, /onBackPress\(\): boolean/);
assert.match(home, /event\.keyCode === KeyCode\.KEYCODE_ESCAPE\) this\.closeTopLayer\(\)/);
assert.match(home, /onClosed: \(\) => this\.focusSettingsEntry\(\)/);
assert.match(home, /focusEntry\(this\.getUIContext\(\), SETTINGS_ENTRY_ID\)/);
assert.match(homeEntries, /requestFocus\(id\)/);
assert.match(home, /onPlay: \(p: string\) => this\.play\(p, this\.settings\.defaultEngine\)/);
assert.match(playback, /!r\.completed && remember\) route\.resumePositionMs = r\.positionMs/);
assert.doesNotMatch(home, /FloatingHomeNavigation|pushUrl\(\{ url: 'pages\/(Settings|Network)Page/);
assert.doesNotMatch(home, /Button\('打开视频'\)/);
assert.doesNotMatch(repository, /PREVIEW_ITEMS|RecentPreviewMediaSource|preview:\/\/development|开发预览短片/);
// The recent source is still backed by real history only: it reports 'empty' with no
// records and 'available' with them, and it never fabricates preview items.
assert.match(repository, /status: this\.records\.length > 0 \? 'available' : 'empty'/);
assert.match(prefs, /HomeLayout/);
assert.match(prefs, /HomeSortField/);
assert.match(prefs, /homeLayout/);
assert.match(prefs, /sortField/);
assert.match(prefs, /sortAscending/);
process.stdout.write('V4 shell, local source, overlay, layout/sort and no-fake-media checks passed.\n');
