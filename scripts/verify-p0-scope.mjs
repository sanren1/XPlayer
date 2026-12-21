import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';

const read = (path) => readFileSync(new URL(path, import.meta.url), 'utf8');
const localProfile = existsSync(new URL('../build-profile.json5', import.meta.url));
const buildProfile = JSON.parse(read(localProfile ? '../build-profile.json5' : '../build-profile.example.json5'));
const entryBuildProfile = JSON.parse(read('../entry/build-profile.json5'));
const moduleProfile = JSON.parse(read('../entry/src/main/module.json5'));
const packageProfile = JSON.parse(read('../entry/oh-package.json5'));
const rootPackageProfile = JSON.parse(read('../oh-package.json5'));
const hvigorConfig = JSON.parse(read('../hvigor/hvigor-config.json5'));
const source = read('../entry/src/main/ets/media/OpenedMediaSource.ets');
const diagnostics = read('../entry/src/main/ets/diagnostics/PlaybackDiagnostics.ets');

const product = buildProfile.app.products.find((item) => item.name === 'default');
if (product.signingConfig !== undefined) {
  assert.ok(buildProfile.app.signingConfigs.some(config => config.name === product.signingConfig));
}
// Raised from 6.1.1(24) on 2026-09-22: the test device now runs API 26, and the user
// authorised the project's baseline to move with it. See plan.md 42.18.
assert.equal(product.compatibleSdkVersion, '26.0.0');
assert.equal(product.targetSdkVersion, '26.0.0');
assert.equal(product.compileSdkVersion, '26.0.0');
assert.equal(rootPackageProfile.modelVersion, '26.0.0');
assert.equal(rootPackageProfile.devDependencies['@ohos/hvigor-ohos-plugin'], '6.26.4');
assert.equal(hvigorConfig.modelVersion, '26.0.0');
assert.deepEqual(hvigorConfig.dependencies, {});
assert.equal(entryBuildProfile.apiType, 'stageMode');
assert.deepEqual(moduleProfile.module.deviceTypes, ['tablet', 'phone']);
assert.equal(packageProfile.dependencies['@mpv-ohos/mpv-arkts'], '1.0.0');
assert.equal(packageProfile.version, '1.0.0');
assert.deepEqual(moduleProfile.module.requestPermissions.map((item) => item.name),
  ['ohos.permission.INTERNET', 'ohos.permission.GET_NETWORK_INFO', 'ohos.permission.FILE_ACCESS_PERSIST', 'ohos.permission.KEEP_BACKGROUND_RUNNING', 'ohos.permission.VIBRATE']);
assert.doesNotMatch(JSON.stringify(moduleProfile), /WRITE_IMAGEVIDEO/);
assert.match(source, /fileIo\.openSync\(uri, fileIo\.OpenMode\.READ_ONLY\)/);
assert.match(source, /fileIo\.statSync\(file\.fd\)\.size/);
assert.match(source, /if \(closed\) return/);
assert.match(source, /slice:\/\/\$\{source\.offset\}-\+\$\{source\.length\}@\$\{fdUri\}/);
// pages/Index.ets, the never-routed P0 validation harness, was deleted in UI rebuild plan 1; its picker/FD/MPV
// open, timeline gesture and HDR log assertions went with it. The live player is covered by the P3/P4/T6/V4 checks.
assert.match(diagnostics, /videoProfile: string/);
assert.match(diagnostics, /videoBitDepth: string/);
assert.match(diagnostics, /videoPrimaries: string/);
assert.match(diagnostics, /videoTransfer: string/);
assert.match(diagnostics, /videoMatrix: string/);
assert.match(diagnostics, /dolbyVisionProfile: string/);
assert.match(diagnostics, /audioProfile: string/);
assert.match(diagnostics, /audioChannelLayout: string/);
assert.match(diagnostics, /audioSampleRate: string/);
assert.match(diagnostics, /displayHdrFormats/);
assert.match(diagnostics, /displayColorSpaces/);
assert.match(diagnostics, /activeSurfaceSignal: string/);
assert.match(diagnostics, /metadata\.hdrType/);
assert.match(diagnostics, /metadata\.tracks/);
assert.doesNotMatch(diagnostics, /metadata\.(title|artist|album|location|customInfo)/);
assert.doesNotMatch(diagnostics, /setWindowColorSpace\s*\(/);

const tokenPatternText = diagnostics.match(/const SAFE_TECHNICAL_TOKEN: RegExp = (\/[^\n]+\/);/)?.[1];
const fileSuffixPatternText = diagnostics.match(/const MEDIA_FILE_SUFFIX: RegExp = (\/[^\n]+\/i);/)?.[1];
assert.ok(tokenPatternText, 'diagnostic token allowlist must remain explicit');
assert.ok(fileSuffixPatternText, 'known media filename suffixes must remain explicitly rejected');
const tokenPattern = new RegExp(tokenPatternText.slice(1, tokenPatternText.lastIndexOf('/')));
const mediaSuffixPattern = new RegExp(fileSuffixPatternText.slice(1, fileSuffixPatternText.lastIndexOf('/')), 'i');
for (const safeValue of ['h264', 'hevc', 'pq', 'bt.2020', '5.1(side)', 'ohcodec']) {
  assert.match(safeValue, tokenPattern);
  assert.doesNotMatch(safeValue, mediaSuffixPattern);
}
for (const unsafeValue of [
  'file:///storage/emulated/0/private/movie.mkv',
  'fd://314159',
  'F:\\private\\movie.mkv',
  '/storage/emulated/0/movie.mp4',
  'Movie Night.mkv',
  'https://example.invalid/test.mp4'
]) {
  assert.doesNotMatch(unsafeValue, tokenPattern, `unsafe diagnostic value accepted: ${unsafeValue}`);
  if (/\.(?:mp4|mkv|webm|mov|m4v|ts|ass|ssa|srt|vtt)$/i.test(unsafeValue)) {
    assert.match(unsafeValue, mediaSuffixPattern, `media filename suffix was not caught: ${unsafeValue}`);
  }
}

process.stdout.write('P0 scope/FD/API 26 build-tool and HDR/Dolby diagnostic privacy checks passed.\n');
