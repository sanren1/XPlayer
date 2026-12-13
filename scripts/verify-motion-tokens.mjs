import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
const read = (file) => readFileSync(new URL('../entry/src/main/ets/' + file, import.meta.url), 'utf8');
const motion = read('theme/Motion.ts');
assert.match(motion, /springQuick = curves.springMotion\(0.32, 0.86\)/);
assert.match(motion, /springPanel = curves.springMotion\(0.42, 0.88\)/);
assert.match(motion, /springList = curves.springMotion\(0.38, 0.90\)/);
for (const file of ['home/FolderTile', 'home/VideoTile', 'ListRow', 'player/PlayerOverlay']) {
  assert.match(read('components/' + file + '.ets'), /Motion.springQuick/);
}
for (const name of ['ServerSheet', 'FileInfoDialog']) {
  assert.match(read('components/home/' + name + '.ets'), /Motion.springPanel/);
}
assert.match(read('components/home/LocalTargetSheet.ets'), /panelMotion: true/);
assert.match(read('pages/PlayerPage.ets'), /PageTransitionEnter\(\{ duration: Motion.fadeNormal/);
{
  const fc = read('components/home/FolderContent.ets');
  assert.match(fc, /Motion\.springPanel/, 'FolderContent title capsule springs');
  assert.match(fc, /Motion\.fadeNormal/, 'FolderContent loading placeholder and root switch use fadeNormal');
}
