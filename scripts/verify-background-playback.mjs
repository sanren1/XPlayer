import { readSettingsSource } from './settings-source.mjs';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { decodePreferences, DEFAULT_PREFERENCES, encodePreferences, withPreferences } from '../entry/src/main/ets/data/PreferencesModel.ts';
import { supportsBackgroundPlayback } from '../entry/src/main/ets/player/PlayerUiModel.ts';

const read = (path) => readFileSync(new URL(`../entry/src/main/${path}`, import.meta.url), 'utf8');

assert.equal(DEFAULT_PREFERENCES.backgroundPlayback, false);
const old = JSON.parse(encodePreferences(DEFAULT_PREFERENCES));
delete old.backgroundPlayback;
assert.equal(decodePreferences(JSON.stringify(old)).settings.backgroundPlayback, false);
const enabled = withPreferences(DEFAULT_PREFERENCES, { backgroundPlayback: true });
assert.equal(decodePreferences(encodePreferences(enabled)).settings.backgroundPlayback, true);
assert.equal(withPreferences(enabled, { autoPlayNext: true }).backgroundPlayback, true);
assert.equal(supportsBackgroundPlayback('avplayer'), true);
assert.equal(supportsBackgroundPlayback('mpv'), true);
assert.equal(supportsBackgroundPlayback('other'), false);

const adapter = read('ets/player/PlayerAvSessionAdapter.ets');
const ability = read('ets/entryability/EntryAbility.ets');
const page = read('ets/pages/PlayerPage.ets');
const settings = readSettingsSource();
assert.match(ability, /onBackground\(\): void \{\s*setPlayerAbilityBackground\(true\)/);
assert.match(ability, /onForeground\(\): void \{\s*setPlayerAbilityBackground\(false\)/);
assert.match(page, /backgroundPlayback === true && supportsBackgroundPlayback\(/);
assert.match(page, /this\.autoNext = this\.pageShown && !isPlayerAbilityBackground\(\)/);
assert.doesNotMatch(page.match(/onPageHide\(\): void \{[\s\S]*?\n  \}/)?.[0] ?? '', /(?:controller\.pause|avSessionAdapter\.release|setPlayerAbilityBackground)/);
assert.match(adapter, /if \(!this\.backgroundAllowed && !this\.backgroundModeEnabled && this\.backgroundTaskId === undefined\) return/);
assert.match(adapter, /setBackgroundPlayMode\([\s\S]*?ENABLE_BACKGROUND_PLAY/);
assert.match(adapter, /abilityBackground && this\.backgroundPlaying/);
assert.match(adapter, /backgroundTaskId = \(await backgroundTaskManager\.startBackgroundRunning\(context, \['audioPlayback'\], this\.backgroundReopen\)\)\.continuousTaskId/);
assert.match(adapter, /stopBackgroundRunning\(context, taskId\)/);
assert.match(adapter, /async release\(\): Promise<void>[\s\S]*?await this\.stopBackgroundTask\(\)/);
assert.match(settings, /SwitchRow\(\{ title: '后台继续播放', on: this\.backgroundPlayback,\s*isEnabled: supportsBackgroundPlayback\(ENGINES\[this\.engineIndex\]\) \}\)/);
assert.doesNotMatch(settings, /仅 AVPlayer 支持/);
assert.match(read('module.json5'), /"backgroundModes": \["dataTransfer", "audioPlayback"\]/);

console.log('Background playback contracts passed.');
