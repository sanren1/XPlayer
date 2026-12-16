import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { test } from 'node:test';
import { runInNewContext } from 'node:vm';
import {
  decodePreferences, DEFAULT_PREFERENCES, encodePreferences, isValidPreferences,
  SUBTITLE_BORDER_COLORS, SUBTITLE_COLORS
} from '../entry/src/main/ets/data/PreferencesModel.ts';

const read = (path) => readFileSync(new URL(`../entry/src/main/ets/components/${path}`, import.meta.url), 'utf8');
const settings = read('settings/SettingsContent.ets');
const method = (source, name) => {
  const start = source.indexOf(`${name}(`);
  assert.notEqual(start, -1, name);
  return source.slice(start, source.indexOf('\n  }', start));
};

test('settings updates avoid TMDB reads and reset connection status only on URL changes', () => {
  const sync = method(settings, '  syncFromSettings');
  assert.doesNotMatch(sync, /refreshPosterCacheSize\(|refreshKey\(/);
  assert.match(sync, /if \([^)]*apiBaseUrl[^)]*\|\|[^)]*imageBaseUrl[^)]*\) \{[^}]*resetTmdbTestStatus\(\)/);
  const open = method(settings, '  openCategory');
  assert.match(open, /if \(this\.category === 6\) \{[\s\S]*?refreshPosterCacheSize\(\)/);
  assert.match(open, /if \(this\.category === 4\) void this\.refreshKey\(\)/);
  assert.match(method(settings, '  private async clearPosters'), /refreshPosterCacheSize\(\)/);
  assert.match(method(settings, '  emit'), /this\.onChange\(withPreferences[\s\S]*\blongPressSpeed,/);
});

test('clearing folder memory persists through the store queue and notifies settings owners', () => {
  const clear = method(settings, '  private async clearFolderMemory');
  assert.match(clear, /await new PreferencesStore[\s\S]*\.clearFolderMemory\(\)[\s\S]*this\.onChange\(withPreferences\(this\.settings, \{ folderTracks: \[\], introOutros: \[\] \}\)\)/);
  assert.doesNotMatch(clear, /this\.settings\s*=/);
});

test('all subtitle swatches have distinct, localized accessibility names', () => {
  const source = read('ColorRow.ets').split('\n@Component')[0].replace(/^import [^\n]+\n/gm, '');
  const describeColor = runInNewContext(`${stripTypeScriptTypes(source)}\ncolorNameForA11y`);
  const palette = [...SUBTITLE_COLORS, ...SUBTITLE_BORDER_COLORS];
  assert.equal(palette.length, 8);
  assert.deepEqual(palette.map(describeColor), ['白色', '黄色', '天蓝色', '浅绿色', '粉色', '黑色', '深蓝灰色', '白色']);
});

test('audio and subtitle fallback controls disable unreachable choices', () => {
  const picture = read('settings/pages/PictureSettingsPage.ets');
  const subtitles = read('settings/pages/SubtitlesSettingsPage.ets');
  for (const [page, prefix] of [[picture, 'audioLang'], [subtitles, 'subLang']]) {
    for (const [priority, index] of [['第二', 1], ['第三', 2]]) {
      const row = page.match(new RegExp(`title: '${priority}优先'[^}]+`))?.[0] ?? '';
      assert.match(row, new RegExp(`selectedIndex: this\\.${prefix}${index}, isEnabled: !this\\.isAvPlayer && this\\.${prefix}0 > 0`));
      assert.match(row, new RegExp(`excludedIndices: \\[this\\.${prefix}0${index === 2 ? `, this\\.${prefix}1` : ''}\\]`));
    }
  }
  assert.match(subtitles, /if \(this\.subLang1 !== SUBTITLES_OFF\) \{\s*ListItem\(\) \{ SelectRow\(\{ title: '第三优先'/);
});

test('the AVPlayer notice appears above a dimmed subtitle preview', () => {
  const page = read('settings/pages/SubtitlesSettingsPage.ets');
  const style = method(page, '  private stylePage');
  assert.match(style, /if \(this\.isAvPlayer\) \{[^}]*mpvEngineNoticeContent\([\s\S]*this\.subtitlePreview\(\)[\s\S]*\.opacity\(this\.isAvPlayer \? 0\.45 : 1\)/);
  assert.doesNotMatch(page, /scrollBar\((?!BarState\.Off)/);
});

test('BT subscription and tracker removal require confirmation and official subscription can be restored', () => {
  const page = read('settings/pages/BtSettingsPage.ets');
  const dialog = read('settings/BtSubscriptionDialog.ets');
  const trackerDialog = read('settings/BtTrackerDialog.ets');
  assert.match(page, /onDelete:\s*\(\): void => this\.confirmRemoveSubscription\(subscription\)/);
  assert.match(dialog, /Button\('删除订阅源'[\s\S]*?this\.onDelete\(\)/);
  assert.match(method(page, '  private confirmRemoveSubscription'), /this\.openConfirmation\([\s\S]*?删除[\s\S]*?removeSubscription\(subscription\.id\)/);
  assert.match(page, /onDelete:\s*\(\): void => this\.confirmRemoveTrackerSource\(source\)/);
  assert.match(trackerDialog, /Button\('删除 Tracker 列表'[\s\S]*?this\.onDelete\(\)/);
  assert.match(method(page, '  private confirmRemoveTrackerSource'), /this\.openConfirmation\([\s\S]*?删除[\s\S]*?removeSource\(source\.id\)/);
  assert.match(page, /primaryTone: 'danger'[\s\S]*?onPrimary:[\s\S]*?this\.onConfirm\(\)/);
  assert.match(method(page, '  private restoreDefaultSubscription'), /restoreDefaultSubscription\(\)/);
  assert.match(page, /title: '恢复 XPlayer 官方订阅源'/);
});

test('all eleven BT fields validate at the preferences write boundary', () => {
  const cases = [
    ['mikanBaseUrl', 'http://example.com', 'https://example.com/mikan'],
    ['dmhyBaseUrl', 'https://user:pass@example.com', 'https://example.com/dmhy'],
    ['btTrackerListUrl', 'https://example.com/all.txt#fragment', 'https://example.com/all.txt?list=all'],
    ['btMaxConcurrentDownloads', 4, 3],
    ['btUploadLimitKbps', -1, 0],
    ['btDownloadLimitKbps', 0.5, 10240],
    ['btEnableDht', 'true', false],
    ['btEnableLsd', 1, false],
    ['btUseSystemProxy', null, true],
    ['btPrebufferMb', 5, 4],
    ['btStreamCacheLimitMb', 256, 4096]
  ];
  for (const [field, invalid, valid] of cases) {
    const preferences = { ...DEFAULT_PREFERENCES, [field]: invalid };
    assert.equal(isValidPreferences(preferences), false, field);
    assert.equal(encodePreferences(preferences), undefined, field);
    assert.equal(decodePreferences(JSON.stringify(preferences)).settings[field], DEFAULT_PREFERENCES[field], field);
    assert.equal(isValidPreferences({ ...preferences, [field]: valid }), true, field);
    assert.equal(isValidPreferences({ ...preferences, [field]: undefined }), true, field);
  }
});
