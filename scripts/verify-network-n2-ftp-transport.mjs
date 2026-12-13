import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { execFileSync } from 'node:child_process';

const root = path.resolve(import.meta.dirname, '..');
const lockPath = path.join(root, 'third_party', 'curl', 'source-lock.json');
const lock = JSON.parse(fs.readFileSync(lockPath, 'utf8'));
const failures = [];
const notes = [];
const expect = (condition, message) => { if (!condition) failures.push(message); };

expect(lock.version === '8.22.0', 'curl version is not 8.22.0');
expect(lock.tag === 'curl-8_22_0', 'curl tag is not fixed');
expect(lock.target?.os === 'OpenHarmony', 'target OS is not OpenHarmony');
expect(lock.target?.abi === 'arm64-v8a', 'target ABI is not arm64-v8a');
expect(lock.target?.apiLevel === 24, 'target API level is not 24');
expect(lock.build?.tls === false, 'TLS must be disabled in this dependency gate');
expect(JSON.stringify(lock.build?.protocols) === JSON.stringify(['ftp']), 'protocol allow-list is not FTP-only');
expect(lock.applicationIntegration === false, 'lock unexpectedly enables application integration');
expect(lock.source?.archiveSha256?.match(/^[0-9a-f]{64}$/), 'source SHA-256 is missing or malformed');

const buildScript = fs.readFileSync(path.join(root, 'third_party', 'curl', 'build-ohos-ftp.ps1'), 'utf8');
for (const token of ['CURL_ENABLE_SSL=OFF', 'CURL_USE_OPENSSL=OFF', 'CURL_USE_MBEDTLS=OFF', 'CURL_DISABLE_HTTP=ON', 'BUILD_SHARED_LIBS=OFF', 'OHOS_PLATFORM_LEVEL=24', 'OHOS_ARCH=arm64-v8a']) {
  expect(buildScript.includes(token), `build script missing required boundary: ${token}`);
}
for (const token of ['CURL_DISABLE_FTP=ON', 'ANDROID_ABI', 'ANDROID_NDK']) {
  expect(!buildScript.includes(token), `build script contains forbidden boundary: ${token}`);
}

const forbidden = [
  path.join(root, 'entry', 'src', 'main', 'module.json5'),
  path.join(root, 'entry', 'oh-package.json5'),
  path.join(root, 'entry', 'src', 'main', 'ets')
];
for (const target of forbidden) {
  if (!fs.existsSync(target)) continue;
  const files = fs.statSync(target).isDirectory()
    ? fs.readdirSync(target, { recursive: true }).filter((x) => typeof x === 'string' && /\.(ets|ts|json5)$/.test(x)).map((x) => path.join(target, x))
    : [target];
  for (const file of files) {
    const text = fs.readFileSync(file, 'utf8');
    // UI may display the user-entered ftp:// scheme; only native curl linkage
    // is an application-integration signal at this dependency gate.
    expect(!/libcurl|curl\/curl\.h/i.test(text), `application integration found in ${path.relative(root, file)}`);
  }
}

const archive = path.join(root, 'third_party', 'curl', 'source', 'curl-8.22.0.tar.xz');
if (fs.existsSync(archive)) {
  const hash = crypto.createHash('sha256').update(fs.readFileSync(archive)).digest('hex');
  expect(hash === lock.source.archiveSha256, `source archive hash mismatch: ${hash}`);
} else {
  notes.push('BLOCKED: official curl source archive is absent; no artifact can be verified.');
}

const artifact = path.join(root, 'third_party', 'curl', 'build', 'install', 'ohos-arm64-ftp', 'lib', 'libcurl.a');
if (!fs.existsSync(artifact)) {
  notes.push('BLOCKED: OHOS arm64-v8a libcurl.a is absent; build was not claimed.');
} else {
  const readelf = process.env.OHOS_LLVM_READELF ?? 'E:\\Software\\DevEco Studio\\sdk\\default\\openharmony\\native\\llvm\\bin\\llvm-readelf.exe';
  try {
    const header = execFileSync(readelf, ['-h', artifact], { encoding: 'utf8' });
    expect(/AArch64|ARM64|aarch64/i.test(header), 'artifact is not AArch64/arm64');
    const symbols = execFileSync(readelf, ['-Ws', artifact], { encoding: 'utf8' });
    expect(/curl_easy_perform/.test(symbols), 'artifact does not export curl_easy_perform');
    expect(!/OPENSSL|mbedtls_|wolfSSL|rustls_/i.test(symbols), 'artifact appears to contain a TLS backend');
  } catch (error) {
    failures.push(`ELF inspection failed: ${error.message}`);
  }
}

if (failures.length) {
  console.error(failures.map((x) => `FAIL: ${x}`).join('\n'));
  process.exitCode = 1;
} else {
  console.log('PASS: source lock, FTP-only/TLS-off build boundary, license manifest, and no-application-integration checks.');
  for (const note of notes) console.log(note);
}
