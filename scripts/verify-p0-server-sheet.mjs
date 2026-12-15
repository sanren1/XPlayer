import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { test } from 'node:test';
import { runInNewContext } from 'node:vm';
import { cleanServerHost, isValidSavedServer, parseRemoteServerAddress, parseServerPortInput } from '../entry/src/main/ets/data/ServerModel.ts';

const read = (path) => readFileSync(new URL(`../entry/src/main/ets/${path}`, import.meta.url), 'utf8');
const sheet = read('components/home/ServerSheet.ets').replaceAll('\r\n', '\n');
const home = read('pages/HomePage.ets');

// Execute the form's methods with only the Asset Store and connection boundaries substituted.
function newSheet(overrides = {}) {
  const methods = ['save', 'test', 'collect', 'collectSettings', 'currentScheme', 'smbPath',
    'pickDevice', 'deviceSelected', 'isDirty', 'formSnapshot', 'requestClose'];
  const source = methods.map((name) => {
    const result = sheet.match(new RegExp(`^  private (?:async )?${name}\\([^\\n]*\\{\\n[\\s\\S]*?^  \\}`, 'm'));
    assert.ok(result, `missing ServerSheet.${name}()`);
    return result[0];
  }).join('\n');
  const initial = { id: 'srv-1', name: 'NAS', protocol: 'webdav', scheme: 'https', host: 'old.local', port: 443,
    path: '/', username: 'reader', authType: 'basic', domain: 'OLD' };
  const server = { ...initial, host: 'new.local', port: 8080, scheme: 'http', domain: 'NEW' };
  let stored = 'existing-password';
  const removals = [];
  const saves = [];
  const tested = [];
  const alerts = [];
  let closed = 0;
  class CredentialVault {
    async load() { return stored; }
    async save(id, password) { saves.push(id); stored = password; return true; }
    async remove(id) {
      removals.push(id);
      if (overrides.removalFails) return false;
      stored = undefined;
      return true;
    }
  }
  const Sheet = runInNewContext(stripTypeScriptTypes(`class Sheet {\n${source}\n}\nSheet;`), {
    CredentialVault, cleanServerHost, isValidSavedServer, parseRemoteServerAddress, parseServerPortInput, Tokens: { danger: 'red' }
  });
  const form = Object.assign(new Sheet(), {
    mode: 'edit', initial, password: '', clearStoredPassword: false, busy: false, name: '', nameEditedByUser: false,
    collect: () => server, onSaved: (value) => saves.push(value), onClose: () => { closed++; },
    onTest: async (_server, password) => { tested.push(password); return 'ok'; },
    getUIContext: () => ({ showAlertDialog: (alert) => alerts.push(alert) })
  }, overrides);
  form.initialSnapshot = form.formSnapshot();
  return { form, server, removals, saves, tested, alerts, stored: () => stored, closed: () => closed };
}

test('adding a server rejects an incomplete credential pair before saving or testing', async () => {
  const { form, saves, tested } = newSheet({ mode: 'add', initial: undefined, protocolIndex: 2,
    name: 'NAS', host: 'nas.local', port: '', path: '', domain: '', username: 'reader' });
  delete form.collect;
  await form.save();
  await form.test();
  assert.deepEqual(saves, []);
  assert.deepEqual(tested, []);
  assert.equal(form.messageIsError, true);
  form.username = '';
  form.password = 'entered-password';
  assert.equal(form.collect(), undefined);
  form.password = '';
  assert.equal(form.collect()?.username, '');
  form.username = 'reader';
  form.password = 'entered-password';
  assert.equal(form.collect()?.username, 'reader');
});

test('saving an edited endpoint preserves the stored password when the field is blank', async () => {
  const { form, server, removals, saves, stored } = newSheet();
  await form.save();
  assert.deepEqual(removals, []);
  assert.deepEqual(saves, [server]);
  assert.equal(stored(), 'existing-password');
});

test('an explicit clear tests without the stored password and only removes it on save', async () => {
  const { form, server, removals, saves, tested, stored } = newSheet();
  await form.test();
  form.clearStoredPassword = true;
  await form.test();
  assert.deepEqual(tested, ['existing-password', '']);
  assert.equal(stored(), 'existing-password');
  await form.save();
  assert.deepEqual(removals, [server.id]);
  assert.deepEqual(saves, [server]);
  assert.equal(stored(), undefined);
});

test('a failed explicit clear keeps the form open and reports the failure', async () => {
  const { form, removals, saves, stored } = newSheet({ clearStoredPassword: true, removalFails: true });
  const { id } = form.initial;
  await form.save();
  assert.deepEqual(removals, [id]);
  assert.deepEqual(saves, []);
  assert.equal(stored(), 'existing-password');
  assert.equal(form.busy, false);
  assert.equal(form.messageIsError, true);
});

test('a staged clear invokes the same discard confirmation as a typed change', () => {
  const { form, alerts, closed } = newSheet();
  form.clearStoredPassword = true;
  form.requestClose(true);
  assert.equal(closed(), 0);
  assert.equal(alerts.length, 1);
  alerts[0].primaryButton.action();
  assert.equal(closed(), 0);
  alerts[0].secondaryButton.action();
  assert.equal(closed(), 1);
});

test('successive SMB picks follow the device name until the user edits it', () => {
  const { form } = newSheet();
  form.pickDevice({ name: 'First', host: 'first.local', port: 445 });
  form.pickDevice({ name: 'Second', host: 'second.local', port: 1445 });
  assert.equal(form.name, 'Second');
  assert.equal(form.host, 'second.local');
  assert.equal(form.port, '1445');
  form.nameEditedByUser = true;
  form.name = 'My server';
  form.pickDevice({ name: 'Third', host: 'third.local', port: 445 });
  assert.equal(form.name, 'My server');
  assert.equal(form.host, 'third.local');
  assert.equal(form.port, '');
});

test('SMB devices sharing an endpoint highlight only the row that was picked', () => {
  const { form } = newSheet();
  const first = { name: 'First', host: 'nas.local', port: 445 };
  const second = { ...first, name: 'Second' };
  form.pickDevice(second);
  assert.equal(form.deviceSelected(second), true);
  assert.equal(form.deviceSelected(first), false);
  form.port = '1445';
  assert.equal(form.deviceSelected(second), false);
});

test('the close button, scrim and system Back all dispatch to the guarded sheet close', () => {
  assert.ok(/DialogCloseButton\(\{ isEnabled: !this\.busy, onClose: \(\): void => this\.requestClose\(true\)/.test(sheet),
    'close button must dispatch to requestClose');
  assert.ok(/backgroundColor\(Tokens\.scrim\)\.onClick\(\(\) => this\.requestClose\(true\)\)/.test(sheet),
    'scrim must dispatch to requestClose');
  assert.ok(/onBackPress\(\): boolean \{\s*if \(this\.closeTopLayer\(\)\) return true;/.test(home),
    'the page must consume Back if the sheet is visible');
  assert.ok(/if \(this\.sheetVisible\) this\.sheetBack\?\.\(\);/.test(home), 'Back must call the active sheet');
  assert.ok(/ServerSheet\(\{[\s\S]*?onBackHandlerChanged: \(handler\) => \{ this\.sheetBack = handler; \}/.test(home),
    'the page must receive and store the sheet handler');
  assert.ok(/readonly closeFromBack[^\n]*=> this\.requestClose\(true\)/.test(sheet), 'the handler must call requestClose');
  assert.ok(/aboutToAppear\(\): void \{[\s\S]*?this\.onBackHandlerChanged\(this\.closeFromBack\)/.test(sheet),
    'the sheet must register its handler on appearance');
  assert.ok(/aboutToDisappear\(\): void \{[\s\S]*?this\.onBackHandlerChanged\(undefined\)/.test(sheet),
    'the sheet must unregister its handler on disappearance');
});

test('feedback is fixed above the scrolling form', () => {
  const scrollStart = sheet.indexOf('Scroll() {');
  const scrollEnd = sheet.indexOf('.fadingEdge(', scrollStart);
  assert.ok(scrollStart > 0 && scrollEnd > scrollStart, 'form Scroll must exist');
  assert.ok(!sheet.slice(scrollStart, scrollEnd).includes('Text(this.message)'), 'feedback must not scroll inside the form');
  assert.ok(sheet.slice(0, scrollStart).includes('Text(this.message)'), 'feedback must sit in the fixed header above the scrolling form');
});

test('SMB discovery supports stopping and identifies the selected row', () => {
  assert.ok(/'停止'\s*:\s*'重新搜索'[\s\S]*?\.onClick\([\s\S]*?this\.discovery\.stop\(\)/.test(sheet),
    'stop must call the discovery service');
  assert.ok(/\.backgroundColor\(this\.deviceSelected\(device\)[^\n]*\n\s*\.accessibilitySelected\(this\.deviceSelected\(device\)\)/.test(sheet),
    'the active device must be highlighted visually and for accessibility');
  assert.ok(/label: '名称'[^\n]*[\s\S]{0,160}this\.nameEditedByUser = true/.test(sheet), 'typing must own the device name');
});
