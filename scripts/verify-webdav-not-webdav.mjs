import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { parseWebDavAddress, parseWebDavMultiStatus } from '../entry/src/main/ets/media/WebDavCore.ts';

const read = (p) => readFileSync(new URL(`../entry/src/main/ets/${p}`, import.meta.url), 'utf8');
const endpoint = parseWebDavAddress('http://nas.local:5244/');
const sub = parseWebDavAddress('http://nas.local:5244/dav');
const code = (status, ep, path) => {
  try { parseWebDavMultiStatus({ status, body: '' }, ep, path); } catch (e) { return e.code; }
  return 'none';
};

// status -> category
for (const status of [405, 501]) assert.equal(code(status, endpoint, '/'), 'NOT_WEBDAV');
assert.equal(code(404, endpoint, '/'), 'NOT_WEBDAV');
assert.equal(code(404, sub, '/dav/'), 'NOT_WEBDAV');
assert.equal(code(404, sub, '/dav/gone'), 'UNSUPPORTED_RESPONSE'); // missing subfolder is not "wrong address"
assert.equal(code(401, endpoint, '/'), 'INVALID_CREDENTIALS');
assert.equal(code(500, endpoint, '/'), 'UNSUPPORTED_RESPONSE');

// user-facing mapping, no URL echo
const browser = read('media/ServerBrowser.ets');
const sheet = read('components/home/ServerSheet.ets');
const page = read('pages/HomePage.ets');
assert.match(browser, /NOT_WEBDAV_MESSAGE: string = '这不是 WebDAV 地址，OpenList\/AList 请在地址后加 \/dav'/);
assert.equal((browser.match(/notWebDav\(error\) \? 'not-webdav'/g) ?? []).length, 2); // testServer + connect
assert.match(sheet, /result === 'not-webdav' \? NOT_WEBDAV_MESSAGE/);
assert.match(page, /result === 'not-webdav' \? NOT_WEBDAV_MESSAGE/);

// one user action = one attempt: a failed network open is never re-opened by the fallback watcher
assert.match(page, /loc\.kind === 'server' && this\.status === 'error'\)\) return;/);
console.log('webdav not-webdav ok');
