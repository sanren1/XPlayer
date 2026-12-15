import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';

const source = readFileSync(new URL('../entry/src/main/ets/components/TouchFeedback.ets', import.meta.url), 'utf8');
const prefs = new Map();
const TouchType = { Down: 0, Move: 1, Up: 2, Cancel: 3 };
const Feedback = runInNewContext(stripTypeScriptTypes(source.slice(source.indexOf('export class'))
  .replace('export class TouchFeedback', '(class TouchFeedback') + ')'), {
  AttributeUpdater: class {}, AppStorage: prefs, TouchType, Motion: { springQuick: 'spring' }
});
let springs = 0;
const ui = { animateTo: (_, update) => { springs++; update(); } };
const target = {
  onTouch(handler) { this.touch = handler; },
  scale(value) { this.transform = value; },
  radialGradient(value) { this.light = value; }
};
new Feedback(ui, false).initializeModifier(target);
assert.equal(target.touch, undefined);
const feedback = new Feedback(ui);
feedback.attribute = target;
feedback.initializeModifier(target);
const send = (type, x = 20, id = 1) => target.touch({
  type, target: { area: { width: 160, height: 48 } },
  touches: type === TouchType.Up && id === 1 ? [] : [{ id: 1 }],
  changedTouches: type === TouchType.Cancel ? [] : [{ id, x, y: 18 }]
});
prefs.set('xp_material_enabled', false);
send(TouchType.Down);
assert.equal(target.transform, undefined);
prefs.set('xp_material_enabled', true);
prefs.set('xp_material_level', 'smooth');
send(TouchType.Down);
assert.equal(target.light, undefined);
prefs.set('xp_material_level', 'adaptive');
for (const end of [TouchType.Up, TouchType.Cancel]) {
  springs = 0;
  send(TouchType.Down);
  assert.ok(target.transform.x < 1);
  for (let x = 21; x <= 84; x++) send(TouchType.Move, x);
  assert.equal(springs, 1);
  assert.equal(target.light.center[0], 84);
  assert.equal(target.transform.centerX, 84);
  send(TouchType.Up, 40, 2);
  assert.ok(target.light);
  send(end);
  assert.equal(springs, 2);
  send(TouchType.Move);
  assert.equal(target.light, undefined);
  assert.equal(target.transform.x, 1);
  assert.equal(target.transform.y, 1);
}
for (const changedTouches of [[], [{ id: 2 }, { id: 1 }]]) {
  send(TouchType.Down);
  target.touch({ type: TouchType.Up, changedTouches, touches: changedTouches.length ? [{ id: 3 }] : [] });
  assert.equal(target.light, undefined);
  assert.equal(target.transform.x, 1);
}
// Rapid repeated tap after a swallowed Up/Cancel resets stale pointer cleanly; multi-touch second finger is ignored.
send(TouchType.Down, 20, 1);
assert.equal(target.light.center[0], 20);
target.touch({
  type: TouchType.Down,
  target: { area: { width: 160, height: 48 } },
  touches: [{ id: 1 }, { id: 2 }],
  changedTouches: [{ id: 2, x: 110, y: 18 }]
});
assert.equal(target.light.center[0], 20);
target.touch({
  type: TouchType.Down,
  target: { area: { width: 160, height: 48 } },
  touches: [{ id: 3 }],
  changedTouches: [{ id: 3, x: 100, y: 18 }]
});
assert.equal(target.light.center[0], 100);
assert.ok(target.transform.x < 1);
target.touch({
  type: TouchType.Up,
  target: { area: { width: 160, height: 48 } },
  touches: [],
  changedTouches: [{ id: 3, x: 100, y: 18 }]
});
assert.equal(target.light, undefined);
assert.equal(target.transform.x, 1);
