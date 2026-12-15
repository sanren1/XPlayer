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
  assert.match(read('components/home/' + name + '.ets'), /dialogTransition\(true, this\.compactPanel\)/);
}
assert.match(read('components/SheetDialog.ets'), /TransitionEffect\.asymmetric\([\s\S]*?Motion\.springPanel[\s\S]*?combine\(exit\)\.animation\(\{ duration: Motion\.fadeFast/);
assert.match(read('components/SheetDialog.ets'), /TransitionEffect\.scale\(\{ x: 0\.96, y: 0\.96 \}\)[\s\S]*?Motion\.springPanel/);
assert.match(read('components/home/LocalTargetSheet.ets'), /panelMotion: true/);
assert.match(read('pages/PlayerPage.ets'), /PageTransitionEnter\(\{ duration: Motion.fadeNormal/);
{
  const fc = read('components/home/FolderContent.ets');
  const htb = read('components/home/HeaderTitleBar.ets');
  assert.match(htb, /Motion\.springQuick/, 'HeaderTitleBar title capsule and leading buttons spring');
  assert.match(fc, /Motion\.fadeNormal/, 'FolderContent loading placeholder and root switch use fadeNormal');
}
