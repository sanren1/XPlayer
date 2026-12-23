import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';
import * as siblingDiscovery from '../entry/src/main/ets/media/LocalSubtitleDiscovery.ts';

const video = 'Series.S02E03.1080p.mkv';
const sidecars = ['aac', 'ac3', 'dts', 'eac3', 'flac', 'm4a', 'MKA'].map((ext) => `Series.S02E03.1080p.${ext}`);
const alternate = 'Series.S02E03.en.flac';
const differentEpisode = 'Series.S02E04.flac';
const differentSeason = 'Series.S01E03.flac';
const wrongExtension = 'Series.S02E03.1080p.mp3';
const wrongBasename = 'Unrelated.flac';
assert.equal(typeof siblingDiscovery.siblingAudioFiles, 'function', 'sibling audio discovery is available');
assert.deepEqual(siblingDiscovery.siblingAudioFiles(video,
  [differentSeason, alternate, ...sidecars, wrongExtension, differentEpisode, wrongBasename]), [...sidecars, alternate]);
assert.deepEqual(siblingDiscovery.siblingAudioFiles('Movie.mkv', ['Movie.en.MKA', 'Movie.ac3', 'Elsewhere.dts']),
  ['Movie.ac3', 'Movie.en.MKA']);
assert.deepEqual(siblingDiscovery.findMatchingSubtitleNames('Movie.mkv', ['Movie.ass', 'Movie.MKA']), ['Movie.ass']);

const read = (path) => readFileSync(new URL(`../entry/src/main/ets/${path}`, import.meta.url), 'utf8');
const audioPath = '../entry/src/main/ets/player/MpvExternalAudio.ets';
assert.ok(existsSync(new URL(audioPath, import.meta.url)), 'external audio resources have a session owner');
const audio = read('player/MpvExternalAudio.ets');
const port = read('player/MpvTrackSubtitlePort.ets');
const engine = read('player/MpvPlayerEngine.ets');
const lease = read('media/WebDavPlaybackLease.ets');
const page = read('pages/PlayerPage.ets');
assert.match(audio, /fileIo\.openSync\([^\n]+fileIo\.OpenMode\.READ_ONLY/);
assert.match(audio, /fileIo\.closeSync\(/);
assert.match(audio, /\['async', 'audio-add', [^,]+, 'auto', title\]/, 'the loopback request must run while ArkTS remains responsive');
assert.match(audio, /setProperty\('aid',/, 'select the audio explicitly after audio-add auto');
assert.match(audio, /WebDavPlaybackLeaseRegistry\.close\(audioLeaseId\)/, 'the close callback owns the child lease');
assert.match(lease, /openSession\(this\.session\.endpoint, credentials\)/, 'the child lease owns a separate session');
assert.match(port, /release\(\): void \{[\s\S]*?this\.externalAudio\.release\(\)/);
assert.match(port, /setCommandContext\([^\n]+\{[\s\S]*?this\.externalAudio\.cancel\(\)/);
assert.match(engine, /async release\(\): Promise<void> \{[\s\S]*?this\.player\.destroy\(\)[\s\S]*?this\.onRelease\?\.\(\)/,
  'switching media or engines releases loaded audio after native MPV stops reading the fd');
assert.match(page, /teardownPlayer\(\): void \{[\s\S]*?this\.trackCommandPort\.cancelExternalAudioLoad\(\)/);
assert.match(page, /private syncForegroundMpvState\(state: PlayerState\): void \{[\s\S]*?state\.engineId !== 'mpv'[\s\S]*?state\.generation !== this\.enhancementsGeneration[\s\S]*?this\.trackCommandPort\.discoverExternalAudio\(/);
console.log('External audio filename matching, MPV gating and resource ownership checks passed.');
