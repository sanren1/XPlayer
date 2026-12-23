import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const read = (relative) => fs.readFileSync(path.join(root, relative), 'utf8');
const home = read('entry/src/main/ets/pages/HomePage.ets');
const player = read('entry/src/main/ets/pages/PlayerPage.ets');
const errorCard = read('entry/src/main/ets/components/player/PlayerErrorCard.ets');
const matrix = read('docs/design/ui-reference-matrix.md');
const routes = JSON.parse(read('entry/src/main/resources/base/profile/main_pages.json'));

// UI rebuild plan 3 retired legacy HomeTheme.ets (replaced by theme/Tokens.ets).
assert.deepEqual(routes.src, ['pages/HomePage', 'pages/PlayerPage', 'pages/PosterDetailPage', 'pages/AggregateDetailPage']);
// UI rebuild plan 1 replaced the old shell (首页/设置 text tabs, 本地/网络 glyph tabs, settings/network overlays,
// SMB 尚未启用, 当前关联码). Cleartext-HTTP confirmation now lives in ServerSheet (verify-home-ui.mjs);
// the no-fake-media and single-route rules stay here.
assert.doesNotMatch(home, /Button\('打开视频'\)/);
assert.doesNotMatch(home, /开发预览|preview:\/\/development/);
assert.doesNotMatch(home, /FloatingHomeNavigation|pushUrl\(\{ url: 'pages\/(Settings|Network)Page/);
assert.match(player, /private playerCanvas\(\)/);
assert.match(player, /XComponent\(/);
assert.match(player, /subtitlePickerInFlight/);
assert.match(errorCard, /Text\('用 MPV 重试'\)|Button\('用 MPV 重试'/);
assert.match(matrix, /NextPlayer/);
assert.match(matrix, /SweetVideo/);
assert.match(matrix, /JellyFin_HarmonyOS/);
assert.match(matrix, /FinVideo/);
assert.match(matrix, /ui-reference-user-home-2026-09-19\.png/);

process.stdout.write('V4 light visual, overlay navigation, boundary and reference checks passed.\n');
