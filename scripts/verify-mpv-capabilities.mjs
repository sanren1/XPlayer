import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import {
  AUDIO_CHANNEL_MODES,
  AUDIO_EFFECT_PRESETS,
  DEBAND_MODES,
  SDR_TO_HDR_MODES,
  DEFAULT_PREFERENCES,
  DEINTERLACE_MODES,
  TONE_MAPPING_MODES,
  decodePreferences,
  encodePreferences,
  resolveSdrToHdrProfile,
  withPreferences
} from '../entry/src/main/ets/data/PreferencesModel.ts';
import {
  CLOSED_MENU,
  DEFAULT_MPV_PLAYBACK_AUDIO,
  DEFAULT_MPV_VIDEO_COLOR,
  isDefaultMpvVideoColor,
  isHdrVideoSource,
  openMenuSubPage,
  stepBackMenu,
  toggleMenuRoot
} from '../entry/src/main/ets/player/PlayerUiModel.ts';

const read = (path) => readFileSync(new URL(path, import.meta.url), 'utf8');

// 1. PreferencesModel defaults, constants, withPreferences, round-trip & tolerant decode
assert.deepEqual(DEBAND_MODES, ['off', 'low', 'high']);
assert.deepEqual(SDR_TO_HDR_MODES, ['off', 'low', 'medium', 'high']);
assert.equal(resolveSdrToHdrProfile('off'), undefined);
const sdrLow = resolveSdrToHdrProfile('low');
const sdrMed = resolveSdrToHdrProfile('medium');
const sdrHigh = resolveSdrToHdrProfile('high');
assert.ok(sdrLow && sdrMed && sdrHigh);
assert.deepEqual(
  [sdrLow.targetPeakNits, sdrMed.targetPeakNits, sdrHigh.targetPeakNits],
  [550, 800, 1100]
);
assert.deepEqual(
  [sdrLow.contrastRecovery, sdrMed.contrastRecovery, sdrHigh.contrastRecovery],
  [0.25, 0.4, 0.55]
);
assert.deepEqual(
  [sdrLow.gammaOffset, sdrMed.gammaOffset, sdrHigh.gammaOffset],
  [0, 0, 0]
);
assert.deepEqual(
  [sdrLow.contrastOffset, sdrMed.contrastOffset, sdrHigh.contrastOffset],
  [3, 5, 7]
);
assert.deepEqual(
  [sdrLow.saturationOffset, sdrMed.saturationOffset, sdrHigh.saturationOffset],
  [3, 6, 9]
);
assert.deepEqual(TONE_MAPPING_MODES, ['auto', 'spline', 'bt.2446a', 'bt.2390', 'reinhard']);
assert.deepEqual(DEINTERLACE_MODES, ['auto', 'yes', 'no']);
assert.deepEqual(AUDIO_EFFECT_PRESETS, ['off', 'vocal', 'cinema', 'bass']);
assert.deepEqual(AUDIO_CHANNEL_MODES, ['auto', 'stereo']);

assert.equal(DEFAULT_PREFERENCES.debandMode, 'off');
assert.equal(DEFAULT_PREFERENCES.sdrToHdrMode, 'off');
assert.equal(DEFAULT_PREFERENCES.toneMappingMode, 'auto');
assert.equal(DEFAULT_PREFERENCES.deinterlaceMode, 'auto');
assert.equal(DEFAULT_PREFERENCES.audioEffectPreset, 'off');
assert.equal(DEFAULT_PREFERENCES.audioChannelMode, 'auto');
assert.equal(DEFAULT_PREFERENCES.audioPitchCorrection, true);
assert.equal(DEFAULT_PREFERENCES.screenshotIncludeSubtitles, false);

const patched = withPreferences(DEFAULT_PREFERENCES, {
  debandMode: 'high',
  sdrToHdrMode: 'medium',
  toneMappingMode: 'spline',
  deinterlaceMode: 'yes',
  audioEffectPreset: 'vocal',
  audioChannelMode: 'stereo',
  audioPitchCorrection: false,
  screenshotIncludeSubtitles: true
});
assert.equal(patched.debandMode, 'high');
assert.equal(patched.sdrToHdrMode, 'medium');
assert.equal(patched.toneMappingMode, 'spline');
assert.equal(patched.deinterlaceMode, 'yes');
assert.equal(patched.audioEffectPreset, 'vocal');
assert.equal(patched.audioChannelMode, 'stereo');
assert.equal(patched.audioPitchCorrection, false);
assert.equal(patched.screenshotIncludeSubtitles, true);
// unrelated patch preserves false values
const kept = withPreferences(patched, { autoPlayNext: true });
assert.equal(kept.audioPitchCorrection, false);
assert.equal(kept.screenshotIncludeSubtitles, true);
assert.equal(kept.debandMode, 'high');
assert.equal(kept.sdrToHdrMode, 'medium');

const encoded = encodePreferences(patched);
assert.ok(encoded);
const decoded = decodePreferences(encoded);
assert.equal(decoded.status, 'valid');
for (const [key, val] of [
  ['debandMode', 'high'],
  ['sdrToHdrMode', 'medium'],
  ['toneMappingMode', 'spline'],
  ['deinterlaceMode', 'yes'],
  ['audioEffectPreset', 'vocal'],
  ['audioChannelMode', 'stereo'],
  ['audioPitchCorrection', false],
  ['screenshotIncludeSubtitles', true]
]) {
  assert.equal(decoded.settings[key], val, `roundtrip ${key}`);
}

const rawValid = JSON.parse(encoded);
for (const [bad, key, fallback] of [
  [{ debandMode: 'extreme' }, 'debandMode', 'off'],
  [{ sdrToHdrMode: 'ultra' }, 'sdrToHdrMode', 'off'],
  [{ toneMappingMode: 'hable' }, 'toneMappingMode', 'auto'],
  [{ deinterlaceMode: 'maybe' }, 'deinterlaceMode', 'auto'],
  [{ audioEffectPreset: 'rock' }, 'audioEffectPreset', 'off'],
  [{ audioChannelMode: '5.1' }, 'audioChannelMode', 'auto'],
  [{ audioPitchCorrection: 'yes' }, 'audioPitchCorrection', true],
  [{ screenshotIncludeSubtitles: 1 }, 'screenshotIncludeSubtitles', false]
]) {
  assert.equal(encodePreferences({ ...DEFAULT_PREFERENCES, ...bad }), undefined, `strict encode rejects ${key}`);
  const tol = decodePreferences(JSON.stringify({ ...rawValid, ...bad }));
  assert.equal(tol.status, 'valid', `tolerant decode survives ${key}`);
  assert.equal(tol.settings[key], fallback, `fallback for ${key}`);
}

// 2. PlayerUiModel defaults & stepBackMenu hierarchy
assert.deepEqual(DEFAULT_MPV_VIDEO_COLOR, { brightness: 0, contrast: 0, saturation: 0, gamma: 0 });
assert.equal(isDefaultMpvVideoColor(DEFAULT_MPV_VIDEO_COLOR), true);
assert.equal(isDefaultMpvVideoColor({ ...DEFAULT_MPV_VIDEO_COLOR, brightness: 5 }), false);
assert.equal(isHdrVideoSource(undefined), false);
assert.equal(isHdrVideoSource({ mediaPlaybackInfo: { videoTransfer: 'bt.709' }, outputInfo: {} }), false);
assert.equal(isHdrVideoSource({ mediaPlaybackInfo: { videoTransfer: 'pq' }, outputInfo: {} }), true);
assert.equal(isHdrVideoSource({ mediaPlaybackInfo: { videoTransfer: 'hlg' }, outputInfo: {} }), true);
assert.equal(isHdrVideoSource({ mediaPlaybackInfo: { hdrType: 'dolby-vision' }, outputInfo: {} }), true);
assert.equal(isHdrVideoSource({ mediaPlaybackInfo: { hdrType: 'hdr-vivid' }, outputInfo: {} }), true);
assert.equal(isHdrVideoSource({ mediaPlaybackInfo: { videoTransfer: 'unknown' }, outputInfo: { videoOutputTransfer: 'smpte2084' } }), true);
assert.equal(DEFAULT_MPV_PLAYBACK_AUDIO.effectPreset, 'off');
assert.equal(DEFAULT_MPV_PLAYBACK_AUDIO.channelMode, 'auto');
assert.equal(DEFAULT_MPV_PLAYBACK_AUDIO.pitchCorrection, true);

const moreColor = openMenuSubPage(toggleMenuRoot(CLOSED_MENU, 'more'), 'more-color');
assert.deepEqual(stepBackMenu(moreColor), {
  next: { root: 'more', subPage: 'more-picture' },
  consumed: true
});
assert.deepEqual(stepBackMenu(openMenuSubPage(toggleMenuRoot(CLOSED_MENU, 'more'), 'more-picture')), {
  next: { root: 'more', subPage: 'none' },
  consumed: true
});

// 3. MpvTrackSubtitlePort invariants
const port = read('../entry/src/main/ets/player/MpvTrackSubtitlePort.ets');
assert.match(port, /export function buildAudioFilterChain\(nightMode: boolean, effectPreset: AudioEffectPreset\): string/);
assert.doesNotMatch(port, /buildVideoFilterChain|'vf'|hflip|vflip/, 'CPU vf mirror removed in favor of GPU XComponent scale');
assert.equal((port.match(/'af'/g) ?? []).length, 1, 'single writer for af');
assert.match(port, /'af', buildAudioFilterChain\(this\.playbackAudio\.nightMode, this\.playbackAudio\.effectPreset\)/);
for (const prop of [
  'deband',
  'deband-iterations',
  'deband-threshold',
  'deband-range',
  'deband-grain',
  'inverse-tone-mapping',
  'hdr-contrast-recovery',
  'hdr-contrast-smoothness',
  'gamut-mapping-mode',
  'perceptual',
  'allow-delayed-peak-detect',
  'target-colorspace-hint',
  'target-peak',
  'tone-mapping',
  'deinterlace',
  'video-rotate',
  'brightness',
  'contrast',
  'saturation',
  'gamma',
  'audio-channels',
  'audio-normalize-downmix',
  'audio-pitch-correction'
]) {
  assert.ok(port.includes(`'${prop}'`), `MpvTrackSubtitlePort sets ${prop}`);
}
assert.ok(port.includes('resolveSdrToHdrProfile'), 'MpvTrackSubtitlePort uses resolveSdrToHdrProfile');
assert.ok(port.includes("'tone-mapping', 'spline'"), 'MpvTrackSubtitlePort uses spline inverse tone mapping');
assert.ok(port.includes('refreshPausedSdrToHdrFrame'), 'MpvTrackSubtitlePort refreshes paused frame after SDR-to-HDR change');
assert.match(port, /setSdrToHdr\(mode: SdrToHdrMode, sourceIsHdr\?: boolean\): boolean/);
assert.match(port, /captureScreenshot\(tempPath: string, includeSubtitles: boolean = false\): boolean/);
assert.match(port, /'screenshot-to-file', tempPath, includeSubtitles \? 'subtitles' : 'video'/);
assert.match(port, /for \(const option of \['hdr-compute-peak', 'audio-spdif'\]\) \{[\s\S]*?option === 'audio-spdif' \? '' : 'auto'/);
assert.doesNotMatch(port, /setProperty\('audio-channels', 'stereo'\)/);
assert.match(port, /resetSessionVideoTransforms\(\): void[\s\S]*?this\.videoRotate = 0;[\s\S]*?this\.videoColor = DEFAULT_MPV_VIDEO_COLOR;[\s\S]*?this\.pendingAspectMode = 'fit';[\s\S]*?this\.pendingZoomScale = 1;/);

// 4. PlayerAnchorMenus UI entries & AVPlayer isolation
const menus = read('../entry/src/main/ets/components/player/PlayerAnchorMenus.ets');
const enhanceBlock = menus.slice(menus.indexOf('export struct PlayerEnhanceMenu'));
const enhanceMpv = enhanceBlock.slice(enhanceBlock.indexOf('if (this.mpvActive) {'), enhanceBlock.indexOf('} else {', enhanceBlock.indexOf('if (this.mpvActive) {')));
assert.ok(enhanceMpv.includes("Text('去色带')") && enhanceMpv.includes('DEBAND_MODES'), 'deband in mpvActive');
assert.ok(enhanceMpv.includes("Text('SDR 转 HDR')") && enhanceMpv.includes('SDR_TO_HDR_MODES'), 'sdrToHdr in mpvActive');

const moreBlock = menus.slice(menus.indexOf('export struct PlayerMoreMenu'));
const morePicture = moreBlock.slice(moreBlock.indexOf("this.subPage === 'more-picture'"), moreBlock.indexOf("this.subPage === 'more-quality'"));
const pictureMpv = morePicture.slice(morePicture.indexOf('if (this.mpvToolsEnabled) {'));
for (const label of ['色调映射', '去交错', '旋转', '色彩调节', 'more-color']) {
  assert.ok(pictureMpv.includes(label), `more-picture gates ${label} behind mpvToolsEnabled`);
}
const pictureBeforeMpv = morePicture.slice(0, morePicture.indexOf('if (this.mpvToolsEnabled) {'));
assert.ok(pictureBeforeMpv.includes('镜像'), 'GPU composition mirror is available for both AVPlayer and MPV');
for (const label of ['色调映射', '去交错', '旋转', '色彩调节', 'more-color']) {
  assert.ok(!pictureBeforeMpv.includes(label), `${label} must not leak outside mpvToolsEnabled`);
}

const moreColorBlock = moreBlock.slice(moreBlock.indexOf("this.subPage === 'more-color'"), moreBlock.indexOf("this.subPage === 'more-picture'"));
for (const label of ['亮度', '对比度', '饱和度', '伽马', '恢复默认']) {
  assert.ok(moreColorBlock.includes(label), `more-color contains ${label}`);
}

const moreSound = moreBlock.slice(moreBlock.indexOf("this.subPage === 'more-sound'"), moreBlock.indexOf("this.subPage === 'more-color'"));
const soundMpv = moreSound.slice(moreSound.indexOf('if (this.mpvToolsEnabled) {'));
assert.ok(soundMpv.includes('音效模式') && soundMpv.includes('声道输出'), 'sound controls inside mpvToolsEnabled');

const moreTools = moreBlock.slice(moreBlock.indexOf("this.subPage === 'more-tools'"), moreBlock.indexOf("menuHeader('更多'"));
const toolsMpv = moreTools.slice(moreTools.indexOf('if (this.mpvToolsEnabled) {'));
assert.ok(toolsMpv.includes('截图含字幕') && toolsMpv.includes('onToggleScreenshotIncludeSubtitles'), 'screenshot subtitle toggle inside mpvToolsEnabled');

// 5. PictureSettingsPage entries & AVPlayer isolation
const picSettings = read('../entry/src/main/ets/components/settings/pages/PictureSettingsPage.ets');
for (const label of ['去色带', 'SDR 转 HDR', 'HDR 色调映射', '去交错', '音效模式', '声道输出', '倍速保持音调']) {
  const idx = picSettings.indexOf(`title: '${label}'`);
  assert.ok(idx >= 0, `PictureSettingsPage contains ${label}`);
  const lineEnd = picSettings.indexOf('\n', idx);
  assert.ok(picSettings.slice(idx, lineEnd).includes('isEnabled: !this.isAvPlayer'), `${label} disabled on AVPlayer`);
}

// 6. PlayerPage session reset & enhanceSessionOnly semantics
const page = read('../entry/src/main/ets/pages/PlayerPage.ets');
assert.match(page, /if \(state\.generation !== this\.visualGeneration\)[\s\S]*?this\.videoColor = DEFAULT_MPV_VIDEO_COLOR;[\s\S]*?this\.videoRotate = 0;[\s\S]*?this\.videoMirror = 'none';[\s\S]*?this\.trackCommandPort\.resetSessionVideoTransforms\(\);/);
assert.match(page, /private selectDeband\(mode: DebandMode\): void[\s\S]*?const sessionOnly: boolean = this\.prefs\.enhanceSessionOnly \?\? true;[\s\S]*?if \(!sessionOnly\) \{[\s\S]*?withPreferences\(this\.prefs, \{ debandMode: mode \}\)/);
assert.match(page, /private selectSdrToHdr\(mode: SdrToHdrMode\): void[\s\S]*?const sessionOnly: boolean = this\.prefs\.enhanceSessionOnly \?\? true;[\s\S]*?if \(!sessionOnly\) \{[\s\S]*?withPreferences\(this\.prefs, \{ sdrToHdrMode: mode \}\)/);
assert.match(page, /captureScreenshot\([^,]+,\s*this\.screenshotIncludeSubtitles\)/);

console.log('verify-mpv-capabilities OK');
