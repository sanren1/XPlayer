import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';
import {
  ANIME4K_PRESETS,
  DEFAULT_PREFERENCES,
  decodePreferences,
  encodePreferences,
  withPreferences
} from '../entry/src/main/ets/data/PreferencesModel.ts';
import {
  ANIME4K_SHADER_FILES,
  anime4kLabel,
  anime4kShadersForPreset
} from '../entry/src/main/ets/player/Anime4kShaderManager.ts';
import { snapSeekToChapter } from '../entry/src/main/ets/player/PlayerUiModel.ts';

const read = (rel) => readFileSync(new URL(`../${rel}`, import.meta.url), 'utf8');

// 1. Third-party notices & Anime4K v4.0.1 //!HOOK MAIN shader assets (no extra/ArtCNN/CAS)
const notices = read('THIRD_PARTY_NOTICES.md');
assert.match(notices, /Anime4K v4\.0\.1 GLSL Shaders/);
assert.match(notices, /Anime4K_Restore_CNN_Soft_M\.glsl/);
assert.doesNotMatch(notices, /Anime4K_Upscale_Denoise_CNN_x2_M\.glsl/);
assert.match(notices, /8 `\.glsl` shader files/);
assert.doesNotMatch(notices, /ArtCNN_C4F16\.glsl|CAS\.glsl/);
assert.equal(existsSync(new URL('../entry/src/main/resources/rawfile/shaders/extra', import.meta.url)), false, 'shaders/extra removed');
assert.equal(existsSync(new URL('../entry/src/main/resources/rawfile/shaders/anime4k/Anime4K_Upscale_Denoise_CNN_x2_M.glsl', import.meta.url)), false, 'Anime4K denoise shader removed');

for (const name of ['Anime4K_Restore_CNN_Soft_M.glsl']) {
  const path = `entry/src/main/resources/rawfile/shaders/anime4k/${name}`;
  assert.ok(existsSync(new URL(`../${path}`, import.meta.url)), `${path} exists`);
  const content = read(path);
  assert.doesNotMatch(content, /<!DOCTYPE|<html/i, `${name} is not HTML`);
  assert.match(content, /MIT License/i, `${name} contains MIT header`);
  assert.match(content, /Permission is hereby granted, free of charge/i, `${name} contains MIT permission notice`);
  assert.match(content, /Copyright \(c\)/i, `${name} contains copyright notice`);
  assert.doesNotMatch(content, /\/\/!COMPUTE\b/, `${name} must be pure fragment shader without //!COMPUTE`);
  assert.doesNotMatch(content, /^\/\/!HOOK\s+LUMA\b/m, `${name} must not use //!HOOK LUMA`);
  assert.match(content, /^\/\/!HOOK\s+MAIN$/m, `${name} must use //!HOOK MAIN`);
}

// 2. PreferencesModel: 4-tier ANIME4K_PRESETS, legacy migration & subtitleFontName / subtitleCustomFontFile
assert.deepEqual(ANIME4K_PRESETS, ['off', 'fast', 'quality', 'soft']);
assert.equal(DEFAULT_PREFERENCES.anime4kPreset, 'off');
assert.equal(DEFAULT_PREFERENCES.subtitleFontName, '');
assert.equal(DEFAULT_PREFERENCES.subtitleCustomFontFile, '');

for (const preset of ANIME4K_PRESETS) {
  const patched = withPreferences(DEFAULT_PREFERENCES, { anime4kPreset: preset });
  assert.equal(patched.anime4kPreset, preset);
  const encoded = encodePreferences(patched);
  assert.ok(encoded, `encode accepts preset ${preset}`);
  const decoded = decodePreferences(encoded);
  assert.equal(decoded.status, 'valid');
  assert.equal(decoded.settings.anime4kPreset, preset);
}

// Legacy preset migration
const legacyArtcnn = decodePreferences(JSON.stringify({ ...DEFAULT_PREFERENCES, anime4kPreset: 'artcnn' }));
assert.equal(legacyArtcnn.status, 'valid');
assert.equal(legacyArtcnn.settings.anime4kPreset, 'soft');
const legacyCas = decodePreferences(JSON.stringify({ ...DEFAULT_PREFERENCES, anime4kPreset: 'cas' }));
assert.equal(legacyCas.status, 'valid');
assert.equal(legacyCas.settings.anime4kPreset, 'off');
const legacyDenoise = decodePreferences(JSON.stringify({ ...DEFAULT_PREFERENCES, anime4kPreset: 'denoise' }));
assert.equal(legacyDenoise.status, 'valid');
assert.equal(legacyDenoise.settings.anime4kPreset, 'off');

// sharpen removed from PreferencesModel
assert.equal('sharpenMode' in DEFAULT_PREFERENCES, false);

const fontPatched = withPreferences(DEFAULT_PREFERENCES, {
  subtitleFontName: 'LXGW WenKai',
  subtitleCustomFontFile: 'LXGWWenKai-Regular.ttf'
});
assert.equal(fontPatched.subtitleFontName, 'LXGW WenKai');
assert.equal(fontPatched.subtitleCustomFontFile, 'LXGWWenKai-Regular.ttf');
const fontEncoded = encodePreferences(fontPatched);
assert.ok(fontEncoded);
const fontDecoded = decodePreferences(fontEncoded);
assert.equal(fontDecoded.status, 'valid');
assert.equal(fontDecoded.settings.subtitleFontName, 'LXGW WenKai');
assert.equal(fontDecoded.settings.subtitleCustomFontFile, 'LXGWWenKai-Regular.ttf');

// Unrelated patch keeps font fields intact
const fontKept = withPreferences(fontPatched, { autoPlayNext: true });
assert.equal(fontKept.subtitleFontName, 'LXGW WenKai');
assert.equal(fontKept.subtitleCustomFontFile, 'LXGWWenKai-Regular.ttf');

// Max-length validation (<= 128 chars allowed, > 128 rejected on encode and reset to '' on decode)
const max128 = 'a'.repeat(128);
const over129 = 'a'.repeat(129);
for (const key of ['subtitleFontName', 'subtitleCustomFontFile']) {
  const okEnc = encodePreferences({ ...DEFAULT_PREFERENCES, [key]: max128 });
  assert.ok(okEnc, `encode accepts 128-char ${key}`);
  assert.equal(decodePreferences(okEnc).settings[key], max128);
  assert.equal(encodePreferences({ ...DEFAULT_PREFERENCES, [key]: over129 }), undefined, `encode rejects 129-char ${key}`);
  const raw = JSON.parse(fontEncoded);
  raw[key] = over129;
  const tol = decodePreferences(JSON.stringify(raw));
  assert.equal(tol.status, 'valid', `tolerant decode survives oversized ${key}`);
  assert.equal(tol.settings[key], '', `oversized ${key} falls back to empty string`);
  raw[key] = 12345;
  assert.equal(decodePreferences(JSON.stringify(raw)).settings[key], '', `non-string ${key} falls back to empty string`);
}

// 3. Anime4kShaderManager: 4-tier shader path mapping & Chinese labels
assert.equal(ANIME4K_SHADER_FILES.length, 8);
assert.ok(ANIME4K_SHADER_FILES.includes('Anime4K_Restore_CNN_Soft_M.glsl'));
assert.equal(ANIME4K_SHADER_FILES.includes('Anime4K_Upscale_Denoise_CNN_x2_M.glsl'), false);
assert.deepEqual(anime4kShadersForPreset('off'), []);
assert.equal(anime4kShadersForPreset('fast').length, 3);
assert.equal(anime4kShadersForPreset('quality').length, 6);
assert.deepEqual(anime4kShadersForPreset('soft'), [
  'Anime4K_Clamp_Highlights.glsl',
  'Anime4K_Restore_CNN_Soft_M.glsl',
  'Anime4K_Upscale_CNN_x2_M.glsl',
  'Anime4K_AutoDownscalePre_x2.glsl',
  'Anime4K_AutoDownscalePre_x4.glsl',
  'Anime4K_Upscale_CNN_x2_S.glsl'
]);
assert.equal(anime4kLabel('off'), '关闭');
assert.equal(anime4kLabel('fast'), 'Anime4K 快速');
assert.equal(anime4kLabel('quality'), 'Anime4K 高清');
assert.equal(anime4kLabel('soft'), 'Anime4K 柔和');

// 4. MpvPlayerEngine: local vs network hr-seek auto routing
const mpvEngine = read('entry/src/main/ets/player/MpvPlayerEngine.ets');
assert.match(mpvEngine, /const isLocalSource: boolean = this\.source\.fd !== undefined \|\| !\/\^https\?:\\\/\\\/\/i\.test\(uri\);/);
assert.match(mpvEngine, /this\.setMpvProperty\('hr-seek', isLocalSource \? 'yes' : 'no'\);/);

// 5. MpvTrackSubtitlePort: no CPU vf mirror, native zoom/pan/panscan, sub-seek, sub-fonts-dir/sub-font
const port = read('entry/src/main/ets/player/MpvTrackSubtitlePort.ets');
assert.doesNotMatch(port, /buildVideoFilterChain|'vf'|hflip|vflip/, 'CPU vf mirror removed');
for (const prop of ['panscan', 'video-zoom', 'video-pan-x', 'video-pan-y', 'sub-fonts-dir', 'sub-font']) {
  assert.ok(port.includes(`'${prop}'`), `MpvTrackSubtitlePort uses ${prop}`);
}
assert.doesNotMatch(port, /sharpen|Sharpen|SHARPEN/, 'sharpen removed from MpvTrackSubtitlePort');
assert.match(port, /setVideoAspectMode\(mode: VideoAspectMode\): void/);
assert.match(port, /setVideoZoomPan\(zoomScale: number, panXNorm: number, panYNorm: number\): void/);
assert.match(port, /Math\.log2\(this\.pendingZoomScale\)/);
assert.match(port, /resetVideoZoomPan\(\): void/);
assert.match(port, /seekSubtitleLine\(delta: -1 \| 1\): boolean[\s\S]*?command\(\['sub-seek', String\(delta\)\]\)/);
assert.match(port, /setSubtitleFontsDir\(dir: string\): void/);
assert.match(port, /reapplyEnhancements\(\): void[\s\S]*?this\.applySubtitleStyle\(this\.subtitleStylePrefs\)/);
assert.match(port, /setSubtitlePos\(pos: number\): boolean[\s\S]*?Math\.min\(150,[\s\S]*?sub-use-margins[\s\S]*?sub-ass-force-margins/);
assert.match(port, /applyPendingSubtitleOptions\(\): void[\s\S]*?sub-use-margins[\s\S]*?sub-ass-force-margins[\s\S]*?sub-pos/);
assert.match(port, /applySubtitleStyle\(prefs: AppPreferences\): void[\s\S]*?'sub-codepage'[\s\S]*?'sub-fonts-dir'[\s\S]*?'sub-font'/);

// 6. PlayerPage: GPU composition mirror/zoom/pan for both AVPlayer & MPV, native panscan aspect mode, font import/reset
const page = read('entry/src/main/ets/pages/PlayerPage.ets');
assert.match(page, /private mirrorScaleX\(\): number \{\s*return this\.videoMirror === 'horizontal' \? -1 : 1;\s*\}/);
assert.match(page, /private mirrorScaleY\(\): number \{\s*return this\.videoMirror === 'vertical' \? -1 : 1;\s*\}/);
assert.doesNotMatch(page, /syncMpvZoomPan\(/, 'per-frame MPV N-API zoom/pan sync removed for 120Hz GPU composition');
assert.match(page, /private syncMpvViewportTransform\(\): void[\s\S]*?setTemporaryViewportReset\(true\)[\s\S]*?setVideoAspectMode\(this\.aspectMode\)/);
assert.match(page, /XComponent\(\{ id: 'player-avplayer-surface'[\s\S]*?\.scale\(\{ x: this\.pipLayout \? 1 : this\.videoScale \* this\.zoomScale \* this\.mirrorScaleX\(\), y: this\.pipLayout \? 1 : this\.videoScale \* this\.zoomScale \* this\.mirrorScaleY\(\) \}\)[\s\S]*?\.translate\(\{ x: this\.pipLayout \? 0 : this\.panX, y: this\.pipLayout \? 0 : this\.panY \}\)/);
assert.match(page, /XComponent\(\{ id: `player-mpv-surface-\$\{epoch\}`[\s\S]*?\.scale\(\{ x: this\.pipLayout \? 1 : this\.zoomScale \* this\.mirrorScaleX\(\), y: this\.pipLayout \? 1 : this\.zoomScale \* this\.mirrorScaleY\(\) \}\)[\s\S]*?\.translate\(\{ x: this\.pipLayout \? 0 : this\.panX, y: this\.pipLayout \? 0 : this\.panY \}\)/);
assert.match(page, /import \{ getSubtitleFontsDir \} from '\.\.\/player\/SubtitleFontFiles';/);
assert.doesNotMatch(page, /pickSubtitleFont|resetSubtitleFont/);
assert.doesNotMatch(page, /sharpen|Sharpen|SHARPEN|画面锐化/, 'sharpen removed from PlayerPage');
assert.match(page, /@State private sliderDragging: boolean = false;/);
assert.match(page, /seekBarActive: this\.sliderDragging,/);
assert.match(page, /@State private snappedChapterIndex: number = -1;/);
assert.match(page, /Math\.max\(0, trackWidthVp - 16\)/);
assert.match(page, /snappedChapterIndex: this\.snappedChapterIndex,/);

// 7. SubtitleFontFiles: import, cleanup, existence check
const fontFiles = read('entry/src/main/ets/player/SubtitleFontFiles.ets');
assert.match(fontFiles, /export function getSubtitleFontsDir\(filesDir: string\): string/);
assert.match(fontFiles, /export function importSubtitleFontWithFamily\(\s*filesDir: string,\s*sourceUri: string,\s*displayName\?: string\s*\): ImportedSubtitleFont \| undefined/);
assert.match(fontFiles, /export function extractFontFamilyName\(filePath: string\): string \| undefined/);
assert.match(fontFiles, /export function importSubtitleFont\(filesDir: string, sourceUri: string, displayName\?: string\): string \| undefined/);
assert.match(fontFiles, /export function clearSubtitleFonts\(filesDir: string\): void/);
assert.match(fontFiles, /export function hasImportedSubtitleFont\(filesDir: string, fileName: string\): boolean/);
assert.match(fontFiles, /FONT_EXTENSION_RE: RegExp = \/\\\.\(ttf\|otf\|ttc\)\$\/i/);
assert.match(fontFiles, /export async function listImportedSubtitleFonts\(filesDir: string\): Promise<Array<ImportedSubtitleFont>>/);

// 8. PlayerAnchorMenus: 4-tier quality/upscale (2x2 grid), more-tools subtitle prev/next line, subtitle-style font import/reset
const menus = read('entry/src/main/ets/components/player/PlayerAnchorMenus.ets');
assert.match(menus, /Text\('画质超分'\)/);
assert.doesNotMatch(menus, /sharpen|Sharpen|SHARPEN|画面锐化/, 'sharpen removed from PlayerAnchorMenus');
assert.match(menus, /ANIME4K_PRESETS\.slice\(0, 2\)/);
assert.match(menus, /ANIME4K_PRESETS\.slice\(2, 4\)/);
assert.doesNotMatch(menus, /ANIME4K_PRESETS\.slice\(4\)/);
assert.doesNotMatch(menus, /导入字体|SUBTITLE_CODEPAGE_ROW1/);
assert.match(menus, /Slider\(\{ value: this\.subtitlePos, min: 50, max: 150, step: 2 \}\)/);
assert.match(menus, /Button\('上一句'\)[\s\S]*?onSeekSubtitleLine\(-1\)/);
assert.match(menus, /Button\('下一句'\)[\s\S]*?onSeekSubtitleLine\(1\)/);

// 9. PictureSettingsPage, SettingsContent & SubtitlesSettingsPage
const picSettings = read('entry/src/main/ets/components/settings/pages/PictureSettingsPage.ets');
assert.match(picSettings, /const ANIME4K_LABELS: string\[\] = \['关闭', 'Anime4K 快速', 'Anime4K 高清', 'Anime4K 柔和'\];/);
assert.match(picSettings, /title: '画质超分', options: ANIME4K_LABELS/);
assert.doesNotMatch(picSettings, /sharpen|Sharpen|SHARPEN|画面锐化/, 'sharpen removed from PictureSettingsPage');

const settingsContent = read('entry/src/main/ets/components/settings/SettingsContent.ets');
assert.match(settingsContent, /importSubtitleFontWithFamily/);
assert.match(settingsContent, /clearSubtitleFonts/);

const subSettings = read('entry/src/main/ets/components/settings/pages/SubtitlesSettingsPage.ets');
assert.match(subSettings, /fontPickerMenu/);
assert.match(subSettings, /bindMenu/);
assert.match(subSettings, /系统默认/);
assert.match(subSettings, /导入新字体/);
assert.match(subSettings, /onSelectFont/);
assert.match(subSettings, /SelectRow\(\{ title: '字幕编码'/);

// 10. snapSeekToChapter hysteresis unit tests (enter / hold / exit)
{
  const durationMs = 100000;
  const trackWidthVp = 100; // 1 vp = 1000 ms
  const chapters = [
    { index: 0, title: 'Intro', timeMs: 0 },
    { index: 1, title: 'Main', timeMs: 50000 },
    { index: 2, title: 'Outro', timeMs: 90000 }
  ];
  // Outside enter threshold (10 vp = 10000 ms): no snap
  const outsideEnter = snapSeekToChapter(39000, durationMs, chapters, trackWidthVp, 10, -1, 16);
  assert.equal(outsideEnter.timeMs, 39000);
  assert.equal(outsideEnter.snappedChapter, undefined);
  // Enter snap within 10 vp (dist = 10000 ms)
  const enterSnap = snapSeekToChapter(40000, durationMs, chapters, trackWidthVp, 10, -1, 16);
  assert.equal(enterSnap.timeMs, 50000);
  assert.equal(enterSnap.snappedChapter?.index, 1);
  // Hold snap between enter (10 vp) and exit (16 vp) when already snapped to index 1
  const holdSnap = snapSeekToChapter(64000, durationMs, chapters, trackWidthVp, 10, 1, 16);
  assert.equal(holdSnap.timeMs, 50000);
  assert.equal(holdSnap.snappedChapter?.index, 1);
  // Exit threshold boundary (dist = 16000 ms): still holds
  const holdBoundary = snapSeekToChapter(66000, durationMs, chapters, trackWidthVp, 10, 1, 16);
  assert.equal(holdBoundary.timeMs, 50000);
  assert.equal(holdBoundary.snappedChapter?.index, 1);
  // Beyond exit threshold (dist = 17000 ms): releases snap
  const exitSnap = snapSeekToChapter(67000, durationMs, chapters, trackWidthVp, 10, 1, 16);
  assert.equal(exitSnap.timeMs, 67000);
  assert.equal(exitSnap.snappedChapter, undefined);
  // Backward-compatible 5-arg call still works
  const compatSnap = snapSeekToChapter(45000, durationMs, chapters, trackWidthVp, 10);
  assert.equal(compatSnap.timeMs, 50000);
  assert.equal(compatSnap.snappedChapter?.index, 1);
}

// 11. P0/P1 regression guards: MPV activeFileInMpv & stream guards, seek cancel, touch tracking, parallel rotate gesture, clampFreePan
assert.match(mpvEngine, /private activeFileInMpv: boolean = false;/);
assert.match(mpvEngine, /this\.awaitingNewStartFile = this\.activeFileInMpv;/);
assert.match(mpvEngine, /stream\.playing\.listen\([\s\S]*?if \(this\.released \|\| !this\.fileLoaded \|\| playing !== this\.playIntent\) return;/);
assert.match(mpvEngine, /stream\.duration\.listen\([\s\S]*?if \(this\.released \|\| !this\.mediaOpenRequested \|\| this\.awaitingNewStartFile\) return;/);
assert.match(page, /private cancelActiveSeek\(\): void \{[\s\S]*?this\.seekCoordinator\.cancel\(\);[\s\S]*?this\.presenter\.cancelSeekPreview\(\);/);
assert.match(page, /private syncForegroundMpvState\(state: PlayerState\): void \{[\s\S]*?this\.trackCommandPort\.reapplyEnhancements\(\);/);
const overlay = read('entry/src/main/ets/components/player/PlayerOverlay.ets');
assert.match(overlay, /private activeTouchId: number \| undefined = undefined;/);
assert.match(overlay, /onSliderCancel: \(\) => void = \(\) => \{\};/);
const gestureLayer = read('entry/src/main/ets/components/player/PlayerGestureLayer.ets');
assert.match(gestureLayer, /GestureGroup\(GestureMode\.Parallel,[\s\S]*?PinchGesture\([\s\S]*?RotationGesture\(/);
const uiModel = read('entry/src/main/ets/player/PlayerUiModel.ts');
assert.match(uiModel, /export function clampFreePan\(offset: number, canvasSize: number, scale: number\): number/);

console.log('verify-mpv-batch3 OK');
