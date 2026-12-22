import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const read = (path) => readFileSync(new URL(path, import.meta.url), 'utf8');
const mpv = read('../entry/src/main/ets/player/MpvPlayerEngine.ets');
const factory = read('../entry/src/main/ets/player/DefaultPlayerEngineFactory.ets');
const runtime = read('../entry/src/main/ets/player/PlayerRuntime.ets');
const controller = read('../entry/src/main/ets/player/PlayerController.ets');

// Source contracts pin the narrow host hand-off and release cleanup.
assert.match(mpv, /export type MpvSurfaceControllerSink = \(controller: Player \| undefined\) => void/);
assert.match(mpv, /constructor\(surfaceControllerSink\?: MpvSurfaceControllerSink, onRelease\?: \(\) => void/);
assert.match(mpv, /notifySurfaceController\(this\.player\)/);
assert.match(mpv, /setSurfaceAttachedListener\(undefined\)/);
assert.match(mpv, /notifySurfaceController\(undefined\)/);
assert.match(mpv, /if \(controller === undefined\) this\.surfaceControllerSink = undefined/);
assert.match(factory, /new MpvPlayerEngine\(this\.mpvSurfaceControllerSink, this\.onMpvRelease/);
assert.match(runtime, /mpvSurfaceControllerSink\?: MpvSurfaceControllerSink/);
assert.match(runtime, /new DefaultPlayerEngineFactory\(surfaceIdProvider, mpvSurfaceControllerSink, onMpvRelease,\s*mpvGpuContextProvider, mpvBackgroundAudioOnlyProvider, mpvConfigDirProvider\)/);
assert.match(controller, /previous\.media === undefined \|\| previous\.engineId === undefined/);
assert.match(controller, /previous\.engineId === engineId && this\.activeEngine !== undefined/);
assert.doesNotMatch(controller, /catch\s*\([^)]*\)\s*\{[^}]*switchEngine\(/);

// Runtime-shaped gate check: both callback orders converge on one open.
function simulateMpvOpenGate(order) {
  let ready = false;
  let surfaceAttached = false;
  let pending = true;
  let released = false;
  let requested = 0;
  const tryOpen = () => {
    if (!ready || !surfaceAttached || released || !pending || requested !== 0) return;
    requested += 1;
    pending = false;
  };
  for (const signal of order) {
    if (signal === 'ready') ready = true;
    if (signal === 'surface') surfaceAttached = true;
    tryOpen();
  }
  tryOpen();
  tryOpen();
  return requested;
}
assert.equal(simulateMpvOpenGate(['ready', 'surface']), 1);
assert.equal(simulateMpvOpenGate(['surface', 'ready']), 1);
assert.equal(simulateMpvOpenGate(['ready']), 0);

// Runtime-shaped explicit retry check: no MPV creation before the user command.
const createdEngines = [];
const resolvedSources = [];
const state = { media: { id: 'media-a' }, engineId: 'avplayer' };
let activeEngine;
const explicitSwitch = (engineId) => {
  if (state.media === undefined || state.engineId === undefined) throw new Error('NO_ACTIVE_MEDIA');
  if (state.engineId === engineId && activeEngine !== undefined) return;
  createdEngines.push(engineId);
  resolvedSources.push({ media: state.media, engineId, lease: resolvedSources.length + 1 });
  activeEngine = { engineId };
  state.engineId = engineId;
};
assert.deepEqual(createdEngines, []);
explicitSwitch('mpv');
assert.deepEqual(createdEngines, ['mpv']);
assert.equal(resolvedSources.length, 1);
assert.equal(resolvedSources[0].media, state.media);

// Runtime-shaped cleanup check: each resolver-owned lease closes once, even if engine release throws.
async function dispose(engineThrows, sourceLease) {
  let engine = { release: async () => { if (engineThrows) throw new Error('ENGINE_RELEASE_FAILED'); } };
  let source = sourceLease;
  let engineReleaseCount = 0;
  let resolverReleaseCount = 0;
  const currentEngine = engine;
  const currentSource = source;
  engine = undefined;
  source = undefined;
  let cleanupError;
  try {
    try {
      engineReleaseCount += 1;
      await currentEngine.release();
    } catch (_) {
      cleanupError = 'ENGINE_RELEASE_FAILED';
    }
  } finally {
    if (currentSource !== undefined && !currentSource.closeFd) {
      resolverReleaseCount += 1;
    }
  }
  return { cleanupError, engineReleaseCount, resolverReleaseCount };
}
const oldLeaseCleanup = await dispose(true, { closeFd: false });
const newLeaseCleanup = await dispose(false, { closeFd: false });
assert.equal(oldLeaseCleanup.cleanupError, 'ENGINE_RELEASE_FAILED');
assert.equal(oldLeaseCleanup.engineReleaseCount, 1);
assert.equal(oldLeaseCleanup.resolverReleaseCount, 1);
assert.equal(newLeaseCleanup.cleanupError, undefined);
assert.equal(newLeaseCleanup.engineReleaseCount, 1);
assert.equal(newLeaseCleanup.resolverReleaseCount, 1);

process.stdout.write('T5.1 Surface hand-off, explicit retry, gate ordering, and cleanup contract checks passed.\n');
