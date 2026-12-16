import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const read = (path) => readFileSync(new URL(`../entry/src/main/ets/${path}`, import.meta.url), 'utf8');

const panel = read('components/settings/SettingsPanel.ets');
assert.match(panel, /CATEGORY_TITLES:\s*string\[\]\s*=\s*\['外观与通用',\s*'播放与控制',\s*'画质与声音',\s*'字幕',\s*'海报墙',\s*'BT 与下载',\s*'存储与数据',\s*'关于'\]/, '存储与数据 and 关于 must be the final categories');

const general = read('components/settings/pages/GeneralSettingsPage.ets');
assert.match(general, /默认视图|默认布局/);
assert.match(general, /默认排序/);

const playback = read('components/settings/pages/PlaybackSettingsPage.ets');
assert.match(playback, /AVPlayer[\s\S]*后台继续播放[\s\S]*MPV/);

const picture = read('components/settings/pages/PictureSettingsPage.ets');
assert.match(picture, /显示渲染性能浮层/);
assert.match(picture, /音频夜间模式/);
assert.match(picture, /平衡人声与大动态音量/);

const storage = read('components/settings/pages/StorageSettingsPage.ets');
assert.doesNotMatch(storage, /显示渲染性能浮层/);
assert.match(storage, /BT 在线缓冲/);
assert.match(storage, /清理全部缓存/);

const about = read('components/settings/pages/AboutSettingsPage.ets');
assert.match(about, /libsmb2/);
assert.match(about, /interactive:\s*false/);

const rows = read('components/settings/rows/NativeSettingsRows.ets');
assert.match(rows, /@Prop interactive:\s*boolean\s*=\s*true/);
assert.match(rows, /SliderRow[\s\S]*?@Prop isEnabled:\s*boolean\s*=\s*true/);

const content = read('components/settings/SettingsContent.ets');
assert.match(content, /保留文件夹、服务器、文件夹记忆、BT 订阅和 API Key/);

console.log('P1-5 settings IA: terminal storage/about, enriched general, dual-engine hint, stats in picture, audio night mode, unified cache & non-interactive read-only rows passed.');
