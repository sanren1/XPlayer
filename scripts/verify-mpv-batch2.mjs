import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import {
  DEFAULT_PREFERENCES,
  MPV_GPU_BACKENDS,
  decodePreferences,
  encodePreferences,
  mpvGpuContextValue,
  withPreferences
} from '../entry/src/main/ets/data/PreferencesModel.ts';
import {
  formatSystemPerfCpuLine,
  formatSystemPerfMemLine,
  supportsBackgroundPlayback
} from '../entry/src/main/ets/player/PlayerUiModel.ts';

const read = (path) => readFileSync(new URL(`../entry/src/main/${path}`, import.meta.url), 'utf8');

// 1. PreferencesModel: mpvGpuBackend default, options, mapping, roundtrip, and tolerant decode.
assert.equal(DEFAULT_PREFERENCES.mpvGpuBackend, 'opengl');
assert.deepEqual(MPV_GPU_BACKENDS, ['opengl', 'vulkan']);
assert.equal(mpvGpuContextValue(undefined), 'ohos');
assert.equal(mpvGpuContextValue('opengl'), 'ohos');
assert.equal(mpvGpuContextValue('vulkan'), 'ohosvk');

const patchedVulkan = withPreferences(DEFAULT_PREFERENCES, { mpvGpuBackend: 'vulkan' });
assert.equal(patchedVulkan.mpvGpuBackend, 'vulkan');
assert.equal(withPreferences(patchedVulkan, { autoPlayNext: true }).mpvGpuBackend, 'vulkan');
const encodedVulkan = encodePreferences(patchedVulkan);
assert.ok(encodedVulkan);
const decodedVulkan = decodePreferences(encodedVulkan);
assert.equal(decodedVulkan.status, 'valid');
assert.equal(decodedVulkan.settings.mpvGpuBackend, 'vulkan');

const legacy = JSON.parse(encodePreferences(DEFAULT_PREFERENCES));
delete legacy.mpvGpuBackend;
assert.equal(decodePreferences(JSON.stringify(legacy)).settings.mpvGpuBackend, 'opengl');
const invalidBackend = decodePreferences(JSON.stringify({ ...legacy, mpvGpuBackend: 'metal' }));
assert.equal(invalidBackend.status, 'valid');
assert.equal(invalidBackend.settings.mpvGpuBackend, 'opengl');
assert.equal(encodePreferences({ ...DEFAULT_PREFERENCES, mpvGpuBackend: 'metal' }), undefined);

// 2. PlayerUiModel: supportsBackgroundPlayback covers both avplayer and mpv only.
assert.equal(supportsBackgroundPlayback('avplayer'), true);
assert.equal(supportsBackgroundPlayback('mpv'), true);
assert.equal(supportsBackgroundPlayback(undefined), false);
assert.equal(supportsBackgroundPlayback('other'), false);

// 3. MpvPlayerEngine: gpuContext injection, configDir passthrough, vid switching, background-only open gate, surface restore.
const mpv = read('ets/player/MpvPlayerEngine.ets');
assert.match(mpv, /gpuContext: 'ohos' \| 'ohosvk' = 'ohos', initialBackgroundAudioOnly: boolean = false, configDir\?: string/);
assert.match(mpv, /new PlayerConfig\(\{[\s\S]*?configDir,[\s\S]*?gpuContext: this\.gpuContext,/);
assert.match(mpv, /if \(this\.backgroundAudioOnly\) \{\s*this\.markMpvReady\(\);\s*\}/);
assert.match(mpv, /private markMpvReady\(\): void \{\s*if \(this\.mpvReady \|\| this\.released\) return;\s*this\.mpvReady = true;[\s\S]*?if \(this\.backgroundAudioOnly\) this\.applyVideoTrackMode\(false\);/);
assert.match(mpv, /setBackgroundAudioOnly\(enabled: boolean\): void/);
assert.match(mpv, /if \(!this\.mpvReady\) \{\s*this\.markMpvReady\(\);\s*return;\s*\}/);
assert.match(mpv, /private applyVideoTrackMode\(enabled: boolean\): void \{\s*this\.setMpvProperty\('vid', enabled \? 'auto' : 'no'\);/);
assert.match(mpv, /private restoreVideoOutput\(\): void \{\s*this\.pendingRestoreVideo = false;[\s\S]*?this\.applyVideoTrackMode\(true\);/);
assert.match(mpv, /setSurfaceAttachedListener\(\(\): void => \{\s*if \(!this\.backgroundAudioOnly && this\.pendingRestoreVideo\) \{\s*this\.restoreVideoOutput\(\);\s*\}\s*this\.tryOpen\(\);/);
assert.match(mpv, /const surfaceReady: boolean = this\.player\.hasNativeSurfaceAttached\(\) \|\| this\.backgroundAudioOnly;\s*if \(!surfaceReady\) return;/);

// 4. PlayerPage & PlayerAvSessionAdapter: onAbilityBackgroundChange wiring and !this.pipRequested guard.
const adapter = read('ets/player/PlayerAvSessionAdapter.ets');
const page = read('ets/pages/PlayerPage.ets');
assert.match(adapter, /onAbilityBackgroundChange\?: \(background: boolean\) => void;/);
assert.match(adapter, /currentAdapter\?\.notifyAbilityBackgroundChange\(background\);/);
assert.match(adapter, /notifyAbilityBackgroundChange\(background: boolean\): void \{\s*if \(this\.released\) return;\s*this\.onAbilityBackgroundChange\?\.\(background\);/);
assert.match(page, /mpvGpuContextValue\(this\.prefs\.mpvGpuBackend\)/);
assert.match(page, /isPlayerAbilityBackground\(\) && this\.prefs\.backgroundPlayback === true && !this\.pipRequested/);
assert.match(page, /onAbilityBackgroundChange: \(background: boolean\): void => this\.handleAbilityBackgroundChange\(background\)/);
assert.match(page, /return this\.prefs\.backgroundPlayback === true && supportsBackgroundPlayback\(state\.engineId\) && !this\.pipRequested;/);
assert.match(page, /private handleAbilityBackgroundChange\(background: boolean\): void \{[\s\S]*?state\.engineId === 'mpv' && this\.allowsBackgroundPlayback\(state\)[\s\S]*?this\.controller\.setBackgroundAudioOnly\(true\);[\s\S]*?this\.controller\.setBackgroundAudioOnly\(false\);/);

// 5. PlaybackSettingsPage & PlayerOverlay: backend selector and stats overlay display.
const playbackSettings = read('ets/components/settings/pages/PlaybackSettingsPage.ets');
const overlay = read('ets/components/player/PlayerOverlay.ets');
assert.match(playbackSettings, /SelectRow\(\{ title: 'MPV 渲染后端', isEnabled: this\.engineIndex === 1, options: GPU_BACKEND_LABELS, selectedIndex: this\.mpvGpuBackendIndex, onChoice: this\.onChoice \}\)/);
assert.match(playbackSettings, /OpenGL（默认）[\s\S]*?Vulkan（实验）/);
assert.match(overlay, /this\.renderStats\?\.gpuBackend/);

// 6. DefaultPlayerEngineFactory & MpvTrackSubtitlePort: provider wiring and label.
const factory = read('ets/player/DefaultPlayerEngineFactory.ets');
const trackPort = read('ets/player/MpvTrackSubtitlePort.ets');
assert.match(factory, /this\.mpvGpuContextProvider === undefined \? 'ohos' : this\.mpvGpuContextProvider\(\)/);
assert.match(factory, /this\.mpvBackgroundAudioOnlyProvider === undefined \? false : this\.mpvBackgroundAudioOnlyProvider\(\)/);
assert.match(factory, /this\.mpvConfigDirProvider === undefined \? undefined : this\.mpvConfigDirProvider\(gpuContext\)/);
assert.match(trackPort, /setGpuBackend\(backend: MpvGpuBackend \| undefined\): void/);
assert.match(trackPort, /gpuBackend: this\.gpuBackendLabel/);

// 7. MpvConfigFiles: shader cache and Vulkan tuning options (guarded to ohosvk, overwritten via TRUNC).
const mpvConfig = read('ets/player/MpvConfigFiles.ets');
assert.match(mpvConfig, /'gpu-shader-cache=yes'/);
assert.match(mpvConfig, /`gpu-shader-cache-dir=\$\{shaderCacheDir\}`/);
assert.match(mpvConfig, /if \(gpuContext === 'ohosvk'\) \{[\s\S]*?'vulkan-async-compute=no'[\s\S]*?'vulkan-async-transfer=no'[\s\S]*?'swapchain-depth=3'[\s\S]*?'fbo-format=rgb10_a2'[\s\S]*?\}/);
assert.match(mpvConfig, /fileIo\.OpenMode\.TRUNC/);

// 8. SystemPerfMonitor: taskpool + @Concurrent + hidebug APIs with zero extra permissions.
const perfMonitor = read('ets/player/SystemPerfMonitor.ets');
assert.match(perfMonitor, /@Concurrent\s*function sampleCpuAndRss\(\)/);
assert.match(perfMonitor, /taskpool\.execute\(sampleCpuAndRss\)/);
assert.match(perfMonitor, /hidebug\.getCpuUsage\(\)/);
assert.match(perfMonitor, /hidebug\.getSystemCpuUsage\(\)/);
assert.match(perfMonitor, /hidebug\.getRssInfo\(\)/);
assert.match(perfMonitor, /hidebug\.getGraphicsMemory\(\)/);
const moduleJson = JSON.parse(read('module.json5'));
const permNames = (moduleJson.module.requestPermissions ?? []).map((p) => p.name);
assert.deepEqual(permNames, [
  'ohos.permission.INTERNET',
  'ohos.permission.GET_NETWORK_INFO',
  'ohos.permission.FILE_ACCESS_PERSIST',
  'ohos.permission.KEEP_BACKGROUND_RUNNING',
  'ohos.permission.VIBRATE'
]);

// 9. PlayerUiModel & PlayerOverlay: formatSystemPerfCpuLine / formatSystemPerfMemLine without fake GPU %.
assert.equal(formatSystemPerfCpuLine(undefined), 'CPU 应用 -- · 系统 --');
assert.equal(formatSystemPerfMemLine(undefined), '显存 -- · 内存 --');
assert.equal(
  formatSystemPerfCpuLine({ appCpuPercent: 24, systemCpuPercent: 38, gpuMemoryMb: 128, rssMemoryMb: 512 }),
  'CPU 应用 24% · 系统 38%'
);
assert.equal(
  formatSystemPerfMemLine({ appCpuPercent: 24, systemCpuPercent: 38, gpuMemoryMb: 128, rssMemoryMb: 512 }),
  '显存 128 MB · 内存 512 MB'
);
assert.equal(
  formatSystemPerfCpuLine({ appCpuPercent: -1, systemCpuPercent: -1, gpuMemoryMb: -1, rssMemoryMb: -1 }),
  'CPU 应用 -- · 系统 --'
);
assert.equal(
  formatSystemPerfMemLine({ appCpuPercent: -1, systemCpuPercent: -1, gpuMemoryMb: -1, rssMemoryMb: -1 }),
  '显存 -- · 内存 --'
);
assert.equal(
  formatSystemPerfCpuLine({ appCpuPercent: 12.6, systemCpuPercent: -1, gpuMemoryMb: -1, rssMemoryMb: 256.4 }),
  'CPU 应用 13% · 系统 --'
);
assert.equal(
  formatSystemPerfMemLine({ appCpuPercent: 12.6, systemCpuPercent: -1, gpuMemoryMb: -1, rssMemoryMb: 256.4 }),
  '显存 -- · 内存 256 MB'
);
assert.match(overlay, /if \(this\.systemPerf !== undefined\) \{\s*Row\(\{ space: 8 \}\)[\s\S]*?Text\(formatSystemPerfCpuLine\(this\.systemPerf\)\)[\s\S]*?Text\(formatSystemPerfMemLine\(this\.systemPerf\)\)[\s\S]*?\.border\(\{ width: \{ top: 0\.5 \}, color: '#29FFFFFF' \}\)/);
assert.doesNotMatch(overlay, /GPU\s*[^\n]*%|显存\s*[^\n]*%|gpuUsage|gpuPercent/i);

// 10. Player Engine menu GPU backend selector, in-place MPV engine reload, and seek bar click auto-hide guard.
const uiModel = read('ets/player/PlayerUiModel.ts');
const controller = read('ets/player/PlayerController.ets');
const presenter = read('ets/player/PlayerControlsPresenter.ets');
const menus = read('ets/components/player/PlayerAnchorMenus.ets');
assert.doesNotMatch(uiModel, /'more-gpu-backend'/);
assert.match(controller, /async reloadActiveEngine\(\): Promise<void>/);
assert.match(presenter, /reloadEngine\(\): Promise<void>/);
assert.match(page, /selectMpvGpuBackend/);
assert.match(page, /this\.presenter\.reloadEngine\(\)/);
const engineMenuBlock = menus.match(/export struct PlayerEngineMenu \{[\s\S]*?\nexport struct PlayerSpeedMenu/);
assert.ok(engineMenuBlock, 'PlayerEngineMenu block not found');
assert.match(engineMenuBlock[0], /'MPV 渲染后端'/);
assert.match(engineMenuBlock[0], /gpuBackendRow/);
assert.match(engineMenuBlock[0], /onSelectMpvGpuBackend/);
assert.doesNotMatch(menus, /'more-gpu-backend'/);
assert.match(page, /lastSeekBarInteractAt/);

console.log('MPV batch 2 contracts passed.');
