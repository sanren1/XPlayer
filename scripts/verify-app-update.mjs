import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import {
  compareSemver,
  formatReleaseNotesSummary,
  GITHUB_LATEST_RELEASE_API,
  GITHUB_REPO_URL,
  isNewerVersion,
  normalizeVersion,
  parseGitHubReleasePayload
} from '../entry/src/main/ets/data/AppUpdateModel.ts';
import {
  DEFAULT_PREFERENCES,
  decodePreferences,
  encodePreferences,
  withPreferences
} from '../entry/src/main/ets/data/PreferencesModel.ts';

assert.equal(GITHUB_REPO_URL, 'https://github.com/sanren1/XPlayer');
assert.equal(GITHUB_LATEST_RELEASE_API, 'https://api.github.com/repos/sanren1/XPlayer/releases/latest');

assert.equal(normalizeVersion('v1.2.0'), '1.2.0');
assert.equal(normalizeVersion('V1.2.3-beta.1'), '1.2.3-beta.1');

assert.equal(compareSemver('1.2.0', '1.1.0'), 1);
assert.equal(compareSemver('v1.1.1', '1.1.0'), 1);
assert.equal(compareSemver('1.1.0', 'v1.1.0'), 0);
assert.equal(compareSemver('1.0.9', '1.1.0'), -1);
assert.equal(compareSemver('1.1.0', '1.1.0-beta.1'), 1);
assert.equal(isNewerVersion('v1.2.0', '1.1.0'), true);
assert.equal(isNewerVersion('v1.1.0', '1.1.0'), false);
assert.equal(isNewerVersion('v1.0.1', '1.1.0'), false);

const parsed = parseGitHubReleasePayload(JSON.stringify({
  tag_name: 'v1.2.0',
  name: 'XPlayer 1.2.0',
  draft: false,
  prerelease: false,
  html_url: 'https://github.com/sanren1/XPlayer/releases/tag/v1.2.0',
  published_at: '2026-12-20T00:00:00Z',
  body: '## XPlayer 1.2.0\n\n### 本次更新\n- **新增** 自动检查更新\n- 修复若干问题\n\n### 安装包说明\n- SHA-256: abc',
  assets: [
    { name: 'notes.txt', browser_download_url: 'https://github.com/sanren1/XPlayer/releases/download/v1.2.0/notes.txt' },
    { name: 'XPlayer-1.2.0-arm64-v8a-unsigned.hap', browser_download_url: 'https://github.com/sanren1/XPlayer/releases/download/v1.2.0/XPlayer-1.2.0-arm64-v8a-unsigned.hap' }
  ]
}));
assert.ok(parsed);
assert.equal(parsed.tagName, 'v1.2.0');
assert.equal(parsed.version, '1.2.0');
assert.equal(parsed.assetName, 'XPlayer-1.2.0-arm64-v8a-unsigned.hap');
assert.equal(parsed.htmlUrl, 'https://github.com/sanren1/XPlayer/releases/tag/v1.2.0');

const notes = formatReleaseNotesSummary(parsed.body);
assert.ok(notes.includes('新增 自动检查更新'));
assert.ok(!notes.includes('SHA-256'));

// Drafts and prereleases are ignored by stable auto/manual check.
assert.equal(parseGitHubReleasePayload(JSON.stringify({ tag_name: 'v1.3.0', draft: true })), undefined);
assert.equal(parseGitHubReleasePayload(JSON.stringify({ tag_name: 'v1.3.0-rc.1', prerelease: true })), undefined);

// Untrusted html_url falls back to the repository releases URL.
const untrusted = parseGitHubReleasePayload(JSON.stringify({
  tag_name: 'v1.2.0',
  html_url: 'https://evil.example/phish'
}));
assert.ok(untrusted);
assert.equal(untrusted.htmlUrl, 'https://github.com/sanren1/XPlayer/releases');

// Preferences round-trip for autoCheckUpdate and ignoredUpdateTag.
assert.equal(DEFAULT_PREFERENCES.autoCheckUpdate, true);
const patched = withPreferences(DEFAULT_PREFERENCES, { autoCheckUpdate: false, ignoredUpdateTag: 'v1.2.0' });
const encoded = encodePreferences(patched);
assert.ok(encoded);
const decoded = decodePreferences(encoded);
assert.equal(decoded.status, 'valid');
assert.equal(decoded.settings.autoCheckUpdate, false);
assert.equal(decoded.settings.ignoredUpdateTag, 'v1.2.0');

// UI wiring checks.
const about = readFileSync(new URL('../entry/src/main/ets/components/settings/pages/StorageSettingsPage.ets', import.meta.url), 'utf8');
assert.ok(about.includes("title: '检查更新'"), 'About section must expose manual update check');
assert.ok(about.includes("title: '自动检查更新'"), 'About section must expose auto update toggle');
assert.ok(about.includes("title: '开源主页'"), 'About section must expose GitHub homepage row');

process.stdout.write('App update model, preferences and About UI checks passed.\n');
