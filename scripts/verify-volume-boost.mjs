import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { mpvVolumeGain, boostedSliderValue, verticalSlidePercent } from '../entry/src/main/ets/player/PlayerUiModel.ts';
import { encodePreferences, decodePreferences, DEFAULT_PREFERENCES, withPreferences } from '../entry/src/main/ets/data/PreferencesModel.ts';

// mapping: <=100 is app volume, above that app stays full and mpv gain takes the rest
assert.equal(mpvVolumeGain(40, 150), 100);
assert.equal(mpvVolumeGain(100, 150), 100);
assert.equal(mpvVolumeGain(130, 150), 130);
assert.equal(mpvVolumeGain(175, 150), 150);
assert.equal(mpvVolumeGain(150, 100), 100);
assert.equal(boostedSliderValue(60, 100), 60);
assert.equal(boostedSliderValue(100, 175), 175);
assert.equal(boostedSliderValue(undefined, 175), undefined);
assert.equal(verticalSlidePercent(100, -1000, 400, 200), 200);
assert.equal(verticalSlidePercent(100, -1000, 400), 100);

// preferences
assert.equal(DEFAULT_PREFERENCES.volumeBoostPercent, 100);
assert.equal(DEFAULT_PREFERENCES.nightMode, false);
const next = withPreferences(DEFAULT_PREFERENCES, { volumeBoostPercent: 150, nightMode: true });
const back = decodePreferences(encodePreferences(next)).settings;
assert.equal(back.volumeBoostPercent, 150);
assert.equal(back.nightMode, true);
assert.equal(withPreferences(next, { nightMode: false }).nightMode, false);
assert.equal(withPreferences(next, { autoPlayNext: true }).volumeBoostPercent, 150);
assert.equal(encodePreferences({ ...DEFAULT_PREFERENCES, volumeBoostPercent: 130 }), undefined);
assert.equal(decodePreferences(JSON.stringify({ ...JSON.parse(encodePreferences(DEFAULT_PREFERENCES)), volumeBoostPercent: 130 })).settings.volumeBoostPercent, 100);

// wiring: boost and night controls are MPV-only
const menus = readFileSync(new URL('../entry/src/main/ets/components/player/PlayerAnchorMenus.ets', import.meta.url), 'utf8');
assert.match(menus, /if \(this\.boostEnabled\) \{\s*subPageEntry\('声音'[^]*?'more-sound'/);
assert.match(menus, /this\.subPage === 'more-sound'[^]*?VOLUME_BOOST_OPTIONS[^]*?Text\('夜间模式'\)/);
const overlay = readFileSync(new URL('../entry/src/main/ets/components/player/PlayerOverlay.ets', import.meta.url), 'utf8');
assert.match(overlay, /boostEnabled: this\.mpvToolsEnabled/);
const page = readFileSync(new URL('../entry/src/main/ets/pages/PlayerPage.ets', import.meta.url), 'utf8');
assert.match(page, /mpvToolsEnabled: this\.presentation\.engineId === 'mpv'/);
assert.match(page, /resetPlaybackAudio\(this\.prefs\);\s*await this\.openWithIntro\(media, this\.routeEngineId, target\)/,
  'starting another playlist item restores the global audio defaults');
const port = readFileSync(new URL('../entry/src/main/ets/player/MpvTrackSubtitlePort.ets', import.meta.url), 'utf8');
assert.match(port, /export function buildAudioFilterChain\(nightMode: boolean, effectPreset: AudioEffectPreset\): string[\s\S]*?if \(nightMode\) parts\.push\('dynaudnorm'\);/);
assert.match(port, /'af', buildAudioFilterChain\(this\.playbackAudio\.nightMode, this\.playbackAudio\.effectPreset\)/);
assert.equal((port.match(/'af'/g) ?? []).length, 1); // nothing else owns the af chain
console.log('volume boost ok');
