/**
 * Release identity consistency.
 *
 * The application version is written down in several places: the manifest, the
 * root package descriptor, the in-app About panel fallback and the README.
 * About should read the running application's version from the bundle manager,
 * and its fallback should still agree with the rest of the release metadata.
 *
 * entry/oh-package.json5 is deliberately excluded: a module package carries its
 * own version, which is not the application release version.
 */
import assert from 'node:assert/strict';
import { readFileSync, readdirSync, statSync } from 'node:fs';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';

const read = (path) => readFileSync(new URL(`../${path}`, import.meta.url), 'utf8');

const app = JSON.parse(read('AppScope/app.json5')).app;
const rootPackage = JSON.parse(read('oh-package.json5'));
const about = read('entry/src/main/ets/components/settings/pages/StorageSettingsPage.ets');
const readme = read('README.md');

// --- bundleName: reverse-DNS shape, and no leftover of the original typo ---
assert.match(app.bundleName, /^[a-z][a-z0-9]*(\.[a-z0-9][a-z0-9-]*)+$/);
assert.equal(app.bundleName, 'dev.xplayer.ohos');
assert.equal(app.vendor, 'XPlayer');
assert.equal(app.label, '$string:app_name');

// --- versionName: one value across manifest, package and UI ---
const version = app.versionName;
assert.match(version, /^\d+\.\d+\.\d+(?:-[a-z0-9.]+)?$/);
assert.equal(rootPackage.version, version, 'root oh-package.json5 version drifted from the manifest');
const escaped = version.replace(/\./g, '\\.');
assert.match(about, /aboutToAppear\(\): void \{\s*if \(this\.subsection === ''\) void this\.loadVersion\(\)/);
assert.match(about, /await bundleManager\.getBundleInfoForSelf\(bundleManager\.BundleFlag\.GET_BUNDLE_INFO_DEFAULT\);\s*if \(info\.versionName !== ''\) this\.versionName = info\.versionName/);
assert.match(about, /ListRow\(\{ title: '版本', trailing: this\.versionName(?:, interactive: false)? \}\)/,
  'the About row renders the version read from the running app');
assert.match(about, new RegExp(`@State private versionName: string = '${escaped}'`),
  'the initial in-app fallback agrees with the manifest');
assert.match(about, new RegExp(`catch \\(_\\) \\{\\s*this\\.versionName = '${escaped}'`),
  'the in-app fallback after a read failure agrees with the manifest');
assert.ok(readme.includes(version), 'README must mention the manifest version');

// --- user-visible names must not retain the scaffolding wording ---
const appStrings = JSON.parse(read('AppScope/resources/base/element/string.json')).string;
const appName = appStrings.find((entry) => entry.name === 'app_name');
assert.ok(appName, 'app_name must be declared');
assert.equal(appName.value, 'XPlayer');
assert.doesNotMatch(appName.value, /P0|本地播放器/);

const moduleStrings = JSON.parse(read('entry/src/main/resources/base/element/string.json')).string;
for (const name of ['module_desc', 'EntryAbility_desc']) {
  const entry = moduleStrings.find((item) => item.name === name);
  assert.ok(entry, `${name} must be declared`);
  assert.doesNotMatch(entry.value, /P0|harness|可行性/i, `${name} still carries scaffolding wording`);
}

// --- the superseded identifier must not survive on a live surface ---
// Only entry/src and AppScope are scanned. docs/, plan.md and the captured
// validation artifacts legitimately record the old identifier as history, and
// build-profile.json5 still names the signing material generated under it.
const LIVE_ROOTS = ['entry/src', 'AppScope'];
const stale = [];
function walk(dir) {
  for (const name of readdirSync(dir)) {
    const full = join(dir, name);
    if (statSync(full).isDirectory()) {
      walk(full);
      continue;
    }
    if (/\.(jpeg|jpg|png|hap|p7b|p12|cer|so|app|zip)$/i.test(name)) continue;
    if (/xpalyer/i.test(readFileSync(full, 'utf8'))) stale.push(full);
  }
}
const root = fileURLToPath(new URL('..', import.meta.url));
for (const live of LIVE_ROOTS) walk(join(root, live));
assert.deepEqual(stale, [], `superseded identifier "xpalyer" survives in: ${stale.join(', ')}`);

process.stdout.write('Release identity, version and user-visible name checks passed.\n');
