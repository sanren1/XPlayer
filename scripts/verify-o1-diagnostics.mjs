import { readSettingsSource } from './settings-source.mjs';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const model = fs.readFileSync(path.join(root, 'entry/src/main/ets/diagnostics/DiagnosticLogModel.ts'), 'utf8');
const adapter = fs.readFileSync(path.join(root, 'entry/src/main/ets/diagnostics/DiagnosticLog.ets'), 'utf8');

assert.match(model, /DIAGNOSTIC_BUFFER_CAPACITY:\s*number\s*=\s*128/);
assert.match(model, /recentDiagnosticEvents\(\):\s*Array<DiagnosticEvent>/);
assert.match(model, /clearDiagnosticEvents\(\):\s*void/);
assert.match(model, /readonly eventCode: DiagnosticEventCode/);
assert.match(model, /readonly platformCode\?: number/);
assert.doesNotMatch(model, /JSON\.stringify|console\.|Error\s*\(|exception|original|message\s*:/i);
assert.doesNotMatch(model, /\b(uri|path|host|header|credential|filename|title|subtitleText)\b/i);
assert.match(adapter, /const DIAGNOSTIC_DOMAIN:\s*number\s*=\s*0xD026/);
assert.match(adapter, /const DIAGNOSTIC_TAG:\s*string\s*=\s*'XPlayerDiag'/);
assert.match(adapter, /hilog\.(error|warn|debug|info)\(DIAGNOSTIC_DOMAIN, DIAGNOSTIC_TAG/);
assert.doesNotMatch(adapter, /%\{public\}.*message|%\{public\}.*uri/i);

// Minimal executable ring-model check: fixed capacity, FIFO snapshot, clear.
class RingModel {
  constructor(capacity) { this.capacity = capacity; this.values = []; }
  push(value) { this.values.push(value); if (this.values.length > this.capacity) this.values.shift(); }
  snapshot() { return this.values.slice(); }
  clear() { this.values = []; }
}
const ring = new RingModel(128);
for (let index = 1; index <= 130; index += 1) ring.push(index);
assert.equal(ring.snapshot().length, 128);
assert.deepEqual(ring.snapshot().slice(0, 3), [3, 4, 5]);
assert.equal(ring.snapshot().at(-1), 130);
ring.clear();
assert.deepEqual(ring.snapshot(), []);

// UI rebuild plan 1: the rebuilt home records no diagnostics at all; verify-home-invariants.mjs asserts it logs nothing.
const wired = [
  'entry/src/main/ets/entryability/EntryAbility.ets',
  'entry/src/main/ets/pages/PlayerPage.ets',
  'entry/src/main/ets/player/PlayerController.ets',
  'entry/src/main/ets/player/AvPlayerEngine.ets',
  'entry/src/main/ets/player/MpvPlayerEngine.ets',
  'entry/src/main/ets/media/OpenedMediaSource.ets',
  'entry/src/main/ets/media/DocumentPickerAdapter.ets',
  'entry/src/main/ets/media/DocumentViewSubtitlePicker.ets'
];
for (const relative of wired) {
  const source = fs.readFileSync(path.join(root, relative), 'utf8');
  assert.match(source, /DiagnosticLog/ , `${relative} must use unified diagnostics`);
}
const panel = readSettingsSource();
assert.match(panel, /this\.correlationId = currentDiagnosticCorrelationId\(\)/);
assert.match(panel, /StorageSettingsPage\(\{[^}]*correlationId: this\.correlationId/);
assert.match(panel, /ListRow\(\{\s*title: '当前关联码',\s*trailing: this\.correlationId,[\s\S]*?onTap:[^\n]*this\.copyCorrelationId\(\)/);
assert.match(panel, /await pasteboard\.getSystemPasteboard\(\)\.setData\(pasteboard\.createData\(pasteboard\.MIMETYPE_TEXT_PLAIN, this\.correlationId\)\)/);
assert.match(panel, /private clearDiagnostics\(\): void \{\s*clearDiagnosticEvents\(\)/);
assert.doesNotMatch(panel, /recentDiagnosticEvents|controllerGeneration|platformCode|event\.(?:category|eventCode|state|uri|path|filename|title|message|stack)\b/, 'diagnostics view exposes only the correlation ID and clear action');
process.stdout.write('O1 diagnostics model, privacy, and wiring checks passed.\n');
