import assert from 'node:assert/strict';
import { decodeNetworkProgress, upsertNetworkProgress, NETWORK_PROGRESS_LIMIT } from '../entry/src/main/ets/data/NetworkProgressModel.ts';

const first = { key: 'a'.repeat(64), positionMs: 10, durationMs: 100, completed: false, updatedAt: 1 };
assert.deepEqual(decodeNetworkProgress(JSON.stringify([first])), [first]);
assert.equal(upsertNetworkProgress([first], { ...first, positionMs: 20 })[0].positionMs, 20);
assert.throws(() => decodeNetworkProgress(JSON.stringify([{ ...first, path: '/private/video.mkv' }])), /NETWORK_PROGRESS_INVALID/);
assert.throws(() => decodeNetworkProgress(JSON.stringify([{ ...first, key: '/host/path' }])), /NETWORK_PROGRESS_INVALID/);
assert.equal(upsertNetworkProgress(Array.from({ length: NETWORK_PROGRESS_LIMIT }, (_v, i) => ({ ...first, key: i.toString(16).padStart(64, '0') })), first).length,
  NETWORK_PROGRESS_LIMIT);
console.log('Network progress opaque-key, validation and LRU bound checks passed.');
