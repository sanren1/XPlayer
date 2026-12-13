import { readFileSync, readdirSync } from 'node:fs';
const dir = new URL('../entry/src/main/ets/components/settings/', import.meta.url);
export function readSettingsSource() {
  const pages = readdirSync(new URL('pages/', dir)).filter((name) => name.endsWith('.ets'));
  return ['SettingsPanel.ets', 'SettingsContent.ets', ...pages.map((name) => 'pages/' + name)]
    .map((name) => readFileSync(new URL(name, dir), 'utf8')).join('\n');
}
