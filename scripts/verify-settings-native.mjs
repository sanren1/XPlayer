import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';
import { SUBTITLE_LANGUAGES } from '../entry/src/main/ets/data/PreferencesModel.ts';
const root = new URL('../entry/src/main/ets/components/settings/', import.meta.url);
const panel = readFileSync(new URL('SettingsPanel.ets', root), 'utf8');
assert.ok(panel.split('\n').length < 300);
assert.match(panel, /Navigation\(/);
assert.match(panel, /NavigationMode.Split[\s\S]*NavigationMode.Stack/);

const titles = [...panel.matchAll(/this\.categoryItem\(\d+, '([^']+)', \$r\('sys\.symbol\.([^']+)'/g)];
assert.deepEqual(titles.map((match) => match[1]), ['外观与通用', '播放与控制', '画质与声音', '字幕', '海报墙', 'BT 与下载', '存储与数据', '关于']);
assert.match(panel, /import \{ GeneralSettingsPage \}[\s\S]*?GeneralSettingsPage\(\{/);
assert.ok(titles.every((match) => match[2].endsWith('_fill')));
assert.match(panel, /NavDestination\(\)[\s\S]*?title\(\{ builder: this\.panelTitle\.bind\(this, route\.title\)/);
const rows = readFileSync(new URL('rows/NativeSettingsRows.ets', root), 'utf8');
assert.match(rows, /options\.length <= 6\) this\.menuOpen = true;\s*else \{[\s\S]*?this\.onChoice/);
assert.match(rows, /ForEach\(this\.visibleIndices\(\)[\s\S]*?this\.selectedIndex = index/);
assert.match(rows, /selected: Math\.max\(0, visibleIndices\.indexOf\(this\.selectedIndex\)\)[\s\S]*?this\.selectedIndex = visibleIndices\[index\]/);
assert.equal((rows.match(/\.enabled\(this\.isEnabled\)/g) ?? []).length, 4);
assert.match(rows, /ToggleType\.Switch[\s\S]*?(?:height\(56\)|minHeight: 56)/);
assert.match(readFileSync(new URL('pages/PosterSettingsPage.ets', root), 'utf8'),
  /识别与评分会把解析出的剧名或公开编号发送给 TMDB、IMDb、Bangumi、AniList 和 Wikidata。/);
const content = readFileSync(new URL('SettingsContent.ets', root), 'utf8');
for (const [kind, prefix] of [['Audio', 'audioLang'], ['Subtitle', 'subLang']]) {
  for (const level of [0, 1, 2]) {
    assert.match(content, new RegExp(`@Watch\\('emit${kind}Priority'\\) ${prefix}${level}:`));
  }
}
const priorityMethods = content.slice(content.indexOf('  emitAudioPriority():'), content.indexOf('  emit():'));
const makePriorityEditor = runInNewContext(stripTypeScriptTypes(`(class {
${priorityMethods}
})`), { SUBTITLE_LANGUAGES });
const editor = new makePriorityEditor();
let committed;
editor.emit = () => { committed = [editor.audioLang0, editor.audioLang1, editor.audioLang2,
  editor.subLang0, editor.subLang1, editor.subLang2]; };
Object.assign(editor, { syncing: true, audioLang0: 3, audioLang1: 1, audioLang2: 3, subLang0: 1, subLang1: 1, subLang2: 2 });
editor.emitAudioPriority();
editor.emitSubtitlePriority();
assert.equal(committed, undefined, 'loading existing settings does not commit deduplication');
assert.equal(editor.audioLang2, 3);
assert.equal(editor.subLang1, 1);
editor.syncing = false;
editor.emitAudioPriority();
editor.emitSubtitlePriority();
assert.deepEqual(committed, [3, 1, 0, 1, 0, 2], 'choosing a duplicate higher priority clears and commits the lower slots');
Object.assign(editor, { audioLang0: 0, audioLang1: 2, audioLang2: 1, subLang0: 0, subLang1: 5, subLang2: 5 });
editor.emitAudioPriority();
editor.emitSubtitlePriority();
assert.deepEqual(committed, [0, 0, 0, 0, 0, 0], 'opting out of automatic selection clears lower priorities');
Object.assign(editor, { subLang0: 1, subLang1: 5, subLang2: 2 });
editor.emitSubtitlePriority();
assert.deepEqual(committed.slice(3), [1, 5, 0], 'closing subtitles at the second priority clears the third');
Object.assign(editor, { subLang0: 1, subLang1: 2, subLang2: 5 });
editor.emitSubtitlePriority();
assert.deepEqual(committed.slice(3), [1, 2, 5], 'closing subtitles remains a valid final fallback');
const emit = content.slice(content.indexOf('  emit():'), content.indexOf('  private clearDiagnostics()'));
for (const field of ['defaultEngine', 'decodeMode', 'anime4kPreset', 'interpolationMode', 'showStatsOverlay',
  'volumeBoostPercent', 'nightMode', 'rememberPlaybackPosition', 'autoPlayNext', 'backgroundPlayback',
  'defaultSpeed', 'seekStepSeconds', 'longPressSpeed', 'autoLoadSubtitles', 'subtitleFontSize',
  'subtitleBold', 'subtitleColor', 'subtitleBorderSize', 'subtitleBorderColor', 'subtitleShadowOffset',
  'audioLanguagePriority', 'subtitleLanguagePriority', 'posterWallEnabled', 'posterLanguage',
  'posterDetailBackdrop', 'tmdbApiBaseUrl', 'tmdbImageBaseUrl', 'gesturesEnabled']) {
  assert.match(emit, new RegExp(`\\b${field}\\b`));
}

// Visual shell: one glass surface, transparent Navigation/NavDestination, titles outside the cards.
const pageDir = new URL('pages/', root);
const general = readFileSync(new URL('GeneralSettingsPage.ets', pageDir), 'utf8');
assert.match(general, /withPreferences\(this\.settings, \{\s*immersiveMaterialEnabled:[\s\S]*?immersiveMaterialLevel:/);
assert.match(general, /if \(this\.materialEnabled\) \{\s*ListItem\(\) \{ SelectRow\(\{ title: '沉浸光感等级'/);
const subtitles = readFileSync(new URL('SubtitlesSettingsPage.ets', pageDir), 'utf8');
const stylePage = subtitles.slice(subtitles.indexOf('private stylePage()'), subtitles.indexOf('private subtitleSettings()'));
assert.match(stylePage, /Column\(\{ space: 0 \}\)[\s\S]*?this\.subtitlePreview\(\)[\s\S]*?List\(\{ space: 0 \}\)[\s\S]*?\.layoutWeight\(1\)/);
assert.match(subtitles, /if \(this\.subLang0 !== SUBTITLES_OFF\) \{[\s\S]*?title: '第二优先'[\s\S]*?title: '第三优先'/);
assert.match(panel, /Navigation\(this\.stack\)[\s\S]*?\.backgroundColor\(Color\.Transparent\)[\s\S]*?\.navBarWidth\(216\)/, 'Navigation is transparent');
assert.match(panel, /NavDestination\(\)[\s\S]*?\.backgroundColor\(this\.embedded \? Tokens\.bg : Tokens\.panel\)[\s\S]*?\.title\(\{ builder: this\.panelTitle\.bind\(this, route\.title\)/, 'NavDestination uses an opaque background matching embedded/popup mode so subpages never overlap');
assert.ok(!/#000(000)?['"]/i.test(panel), 'no #000 in SettingsPanel');
assert.match(panel, /Tokens\.scrimModal/, 'modal scrim token');
assert.match(panel, /if \(this\.split\) \{\s*Divider\(\)\.vertical\(true\)/, 'split column divider');
assert.ok(!rows.includes('arrowshape_right_fill'), 'no heavy arrow');
assert.match(rows, /sys\.symbol\.chevron_right/, 'light chevron');
assert.match(rows, /export function settingsGroupHeader[\s\S]*?ListItem\(\) \{\s*Text\(title\)/, 'group title is its own ListItem');
for (const f of ['General', 'Playback', 'Picture', 'Subtitles', 'Poster', 'Storage', 'About']) {
  const src = readFileSync(new URL(`${f}SettingsPage.ets`, pageDir), 'utf8');
  assert.ok(!/ListItemGroup\(\{\s*header/.test(src), `${f}: no header inside the carded ListItemGroup`);
  assert.ok(!/settingsGroupHeader\.bind|=>\s*settingsGroupHeader/.test(src), `${f}: global builder only called directly`);
  assert.match(src, /List\(\{ space: 0 \}\)/, `${f}: titles carry their own spacing`);
}

// Round 2: opaque panel, card above panel, aligned titles, action-row colours.
const read = (p) => readFileSync(new URL(p, new URL('../', import.meta.url)), 'utf8');
const tokens = read('entry/src/main/ets/theme/Tokens.ets');
const light = JSON.parse(read('entry/src/main/resources/base/element/color.json')).color;
const dark = JSON.parse(read('entry/src/main/resources/dark/element/color.json')).color;
const colorOf = (list, name) => list.find((c) => c.name === name)?.value;
assert.match(panel, /GlassSurface\(\{[^}]*opaquePanel: true/, 'settings panel is opaque');
assert.match(panel, /Stack\(\{ alignContent: Alignment.TopEnd \}\)[\s\S]*?\.backgroundColor\(this\.embedded \? Tokens\.bg : Tokens\.panel\)/, 'panel token fills the popup surface and bg token fills embedded full-page mode');
assert.match(panel, /Opaque on purpose: a large, text-dense panel/, 'panel explains why it is opaque');
assert.match(tokens, /static readonly panel: Resource = \$r\('app.color.xp_panel'\)/);
assert.match(tokens, /static readonly card: Resource = \$r\('app.color.xp_card'\)/);
for (const [name, list] of [['light', light], ['dark', dark]]) {
  assert.ok(colorOf(list, 'xp_panel') && colorOf(list, 'xp_card'), `${name}: panel and card colours exist`);
  assert.notEqual(colorOf(list, 'xp_panel'), colorOf(list, 'xp_card'), `${name}: card differs from panel`);
}
for (const f of ['General', 'Playback', 'Picture', 'Subtitles', 'Poster', 'Storage', 'About']) {
  const src = readFileSync(new URL(`${f}SettingsPage.ets`, pageDir), 'utf8');
  assert.ok(!src.includes('backgroundColor(Tokens.surface)'), `${f}: cards use Tokens.card`);
  assert.match(src, /borderRadius\(20\)\.backgroundColor\(Tokens\.card\)/, `${f}: card radius 20`);
}
assert.match(panel, /\.backgroundColor\(Tokens\.card\)/, 'choice list card');
assert.match(panel, /private panelTitle\(title: string\)[\s\S]*?fontSize\(24\)\.fontWeight\(FontWeight\.Medium\)/, 'one title builder, 24fp medium');
assert.equal((panel.match(/builder: this\.panelTitle\.bind/g) || []).length, 2, 'both columns use the same title builder');
assert.equal((panel.match(/height: TITLE_HEIGHT/g) || []).length, 2, 'same title height in both columns');
assert.ok(!/\.title\('设置'\)|\.title\(route\.title\)/.test(panel), 'no default-size titles');
assert.match(panel, /margin\(\{ right: \d+, top: \(TITLE_HEIGHT - Tokens\.touchMin\) \/ 2 \}\)/, 'close button centred on the title row');
const storage = readFileSync(new URL('StorageSettingsPage.ets', pageDir), 'utf8');
const about = readFileSync(new URL('AboutSettingsPage.ets', pageDir), 'utf8');
assert.match(about, /getBundleInfoForSelf\(bundleManager\.BundleFlag\.GET_BUNDLE_INFO_DEFAULT\)[\s\S]*?trailing: this\.versionName/);
assert.match(storage, /await pasteboard\.getSystemPasteboard\(\)\.setData\([^\n]*this\.correlationId\)\);\s*promptAction\.showToast\(\{ message: '已复制关联码'/);
const rowOf = (title) => storage.split(String.fromCharCode(10)).find((l) => l.includes(`ListRow({ title: '${title}'`)) ?? '';
for (const t of ['缩略图缓存', '海报与媒体库索引缓存', 'BT 在线缓冲']) {
  assert.ok(rowOf(t).includes('action: true') && !rowOf(t).includes('danger'), `${t}: accent`);
}
assert.match(storage, /title: '清理全部缓存'[\s\S]*?action: true[\s\S]*?confirmClearAllCaches\(\)/, '清理全部缓存: accent and confirmed');
for (const t of ['清除播放记录', '清除文件夹记忆', '清除手动海报匹配']) {
  assert.ok(rowOf(t).includes('danger: true') && /confirmClear/.test(rowOf(t)), `${t}: red and confirmed`);
}

// Open animation: split is decided before the first frame, the panel enters as one piece.
assert.match(panel, /windowWidth: number/, 'window size comes from the parent, not only onAreaChange');
assert.match(panel, /visibleChanged\(\): void \{[\s\S]*?this\.setSplit\(this\.fitsSplit\(\)\)/, 'split computed on open');
const setSplit = panel.match(/private setSplit\(split: boolean\): void \{([\s\S]*?)\n  \}/)[1];
assert.doesNotMatch(setSplit, /\.clear\(/, 'resizing preserves the existing path');
assert.match(setSplit, /if \(this\.split && this\.stack\.size\(\) === 0\) this\.select\(this\.category, false\)/, 'split root is seeded without animation only when the stack is empty');
assert.match(panel, /\.onBackPressed\(\(\): boolean => this\.onBack\(\)\)/, 'the native destination delegates back to HomePage');
assert.match(panel, /this\.stack\.pushPath\(\{ name: 'category', param: route \}, animated\)/, 'category push animation is a parameter');
assert.match(panel, /onClick\(\(\): void => this\.select\(index\)\)/, 'tapping a category keeps the Stack-mode push animation');
assert.match(panel, /this\.stack\.pushPath\(\{ name: 'subsection', param: route \}\)/, 'subpages still animate');
assert.match(panel, /this\.stack\.pushPath\(\{ name: 'choice', param: route \}\)/, 'choice pages still animate');
assert.match(panel, /systemTransition\(name === 'category' && this\.split \? NavigationSystemTransitionType\.NONE/, 'split category page has no system transition');
assert.match(panel, /this\.embedded \? TransitionEffect\.IDENTITY : dialogTransition\(true\)/, 'only floating settings use the panel transition');
assert.match(panel, /Tokens\.scrimModal\)[\s\S]*?\.transition\(TransitionEffect\.OPACITY/, 'scrim fades');
assert.match(readFileSync(new URL('../../pages/HomePage.ets', root), 'utf8'), /windowWidth: this\.windowWidth, windowHeight: this\.windowHeight/, 'HomePage passes the window size');
