import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';

const src = readFileSync(new URL('../entry/src/main/ets/data/CredentialVault.ets', import.meta.url), 'utf8');
assert.match(src, /from '@kit\.AssetStoreKit'/);
for (const token of ['Tag.SECRET', 'Tag.ALIAS', 'DUPLICATED', 'DEVICE_FIRST_UNLOCKED', 'ReturnType.ALL', 'NOT_FOUND']) {
  assert.ok(src.includes(token), `missing ${token}`);
}
assert.doesNotMatch(src, /console\.|hilog/);
// every recordDiagnostic argument object must stay free of secret material
const calls = [...src.matchAll(/recordDiagnostic\(([\s\S]*?)\);/g)].map((m) => m[1]);
assert.ok(calls.length > 0, 'no recordDiagnostic call');
for (const c of calls) assert.doesNotMatch(c, /password|secret|alias/i);

let failure;
const diagnostics = [];
const CredentialVault = runInNewContext(stripTypeScriptTypes(src.replace(/^import\s[^;]+;$/gm, '')
  .replace(/^export class /m, 'class ') + '\nCredentialVault;'), {
  asset: {
    Tag: { ALIAS: 'alias' }, ErrorCode: { NOT_FOUND: 1 },
    async remove() { if (failure !== undefined) throw { code: failure }; }
  },
  util: { TextEncoder: class { encodeInto(value) { return new TextEncoder().encode(value); } } },
  credentialAlias: (id) => id,
  recordDiagnostic: (event) => diagnostics.push(event)
});
const vault = new CredentialVault();
assert.equal(await vault.remove('test'), true, 'removed credential reports success');
failure = 1;
assert.equal(await vault.remove('test'), true, 'an absent credential already satisfies clear');
failure = 2;
assert.equal(await vault.remove('test'), false, 'a failed removal must not report success');
assert.equal(diagnostics.length, 1);
console.log('OK credential vault source checks');
