import fs from 'node:fs';
import assert from 'node:assert';
const dir = 'entry/src/main/ets/';
const repo = fs.readFileSync(dir + 'media/LocalFolderRepository.ets', 'utf8');
const list = repo.match(/export const VIDEO_SUFFIXES: Array<string> = \[([^\]]*)\]/);
assert(list, 'VIDEO_SUFFIXES must be exported');
const suffixes = [...list[1].matchAll(/'(\.[a-z0-9]+)'/g)].map((m) => m[1]);
for (const e of ['.avi', '.m2ts', '.flv', '.wmv', '.mpg', '.3gp', '.mts', '.m2t', '.vob', '.ogv', '.f4v', '.rmvb', '.asf']) {
  assert(suffixes.includes(e), 'missing ' + e);
}
assert.strictEqual(new Set(suffixes).size, suffixes.length, 'duplicate suffix');
// case-insensitive: lowercase before endsWith, and no case-sensitive fs filter
assert(/lowerName = name\.toLowerCase\(\)/.test(repo) || /const lowerName: string = name\.toLowerCase\(\)/.test(repo));
assert(!/filter:\s*\{\s*suffix/.test(repo), 'fs.listFile suffix filter must stay removed');
const picker = fs.readFileSync(dir + 'media/DocumentPickerAdapter.ets', 'utf8');
assert(/VIDEO_SUFFIXES\.join\(','\)/.test(picker) && !/\.mkv/.test(picker), 'picker must reuse VIDEO_SUFFIXES');
const sub = fs.readFileSync(dir + 'media/DocumentViewSubtitlePicker.ets', 'utf8');
assert(!/\.sub['",]/.test(sub), '.sub must not be in subtitle picker');
console.log('format coverage ok');
