import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const read = (path) => readFileSync(new URL(path, import.meta.url), 'utf8');
const repository = read('../entry/src/main/ets/media/LocalFolderRepository.ets');
const player = read('../entry/src/main/ets/pages/PlayerPage.ets');

assert.match(repository, /const uri: string = fileUri\.getUriFromPath\(mediaPath\);[\s\S]*?id: uri,[\s\S]*?uri,/);
assert.doesNotMatch(repository, /id:\s*`folder-\$\{index\}`|createMd|digestSync/);

// Scan freshness and stable URI media ids on the home moved to verify-home-invariants.mjs (UI rebuild plan 1).
assert.match(player, /mediaId: state\.media\.id/);

process.stdout.write('Local folder stable URI IDs and playback history checks passed.\n');
