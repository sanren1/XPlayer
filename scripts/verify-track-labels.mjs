// Track label formatting: 语言 · 标题 · 格式 · 外挂/强制.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { formatTrackLabel, mapMpvTracks } from '../entry/src/main/ets/player/MpvTrackSubtitleModel.ts';
import { fileNameOfUri } from '../entry/src/main/ets/media/LocalSubtitleDiscovery.ts';

const read = (p) => readFileSync(new URL(p, import.meta.url), 'utf8');
const sub = (o) => formatTrackLabel('subtitle', o);
const aud = (o) => formatTrackLabel('audio', o);
const V = 'Show.S01E01.mkv';

// language codes
assert.equal(sub({ lang: 'chi', codec: 'subrip' }), '中文 · SRT');
assert.equal(sub({ lang: 'zho', codec: 'ass' }), '中文 · ASS');
assert.equal(sub({ lang: 'zh', codec: 'ass' }), '中文 · ASS');
for (const l of ['zh-Hans', 'chs', 'sc', 'zh-CN']) assert.equal(sub({ lang: l, codec: 'ass' }), '简体中文 · ASS', l);
for (const l of ['zh-Hant', 'cht', 'tc', 'zh-TW', 'zh-HK']) assert.equal(sub({ lang: l, codec: 'ass' }), '繁体中文 · ASS', l);
assert.equal(sub({ lang: 'jpn', codec: 'ass' }), '日语 · ASS');
assert.equal(sub({ lang: 'ja', codec: 'ass' }), '日语 · ASS');
assert.equal(sub({ lang: 'eng', codec: 'subrip' }), '英语 · SRT');
assert.equal(sub({ lang: 'en', codec: 'webvtt' }), '英语 · VTT');
assert.equal(sub({ lang: 'kor', codec: 'subrip' }), '韩语 · SRT');
assert.equal(sub({ lang: 'ko', codec: 'subrip' }), '韩语 · SRT');
assert.equal(sub({ lang: 'fre', codec: 'subrip' }), 'FRE · SRT');

// formats
const fmt = { subrip: 'SRT', srt: 'SRT', ass: 'ASS', ssa: 'ASS', webvtt: 'VTT', hdmv_pgs_subtitle: 'PGS', pgs: 'PGS', sup: 'PGS',
  dvd_subtitle: 'VobSub', vobsub: 'VobSub', idx: 'VobSub', mov_text: 'TX3G' };
for (const [c, n] of Object.entries(fmt)) assert.equal(sub({ lang: 'eng', codec: c }), `英语 · ${n}`, c);

// embedded titles
assert.equal(sub({ lang: 'chi', title: '简体中文', codec: 'ass' }), '简体中文 · ASS', 'title repeating the language is dropped');
assert.equal(sub({ lang: 'eng', title: 'English', codec: 'subrip' }), '英语 · SRT');
assert.equal(sub({ lang: 'eng', title: 'Commentary', codec: 'subrip' }), '英语 · Commentary · SRT');
for (const t of ['', '3', 'Track 3', 'Subtitle 2', 'subtitle2', 'Audio 1', '字幕 1', '音轨2']) {
  assert.equal(sub({ lang: 'jpn', title: t, codec: 'ass' }), '日语 · ASS', `generic title "${t}"`);
}
assert.equal(sub({ lang: 'chi', codec: 'subrip', forced: true }), '中文 · SRT · 强制');
assert.equal(sub({ title: '简体中文', codec: 'ass' }), '简体中文 · ASS', 'language from the title when no code');

// external subtitles
assert.equal(sub({ title: 'Show.S01E01.chs.ass', videoName: V, external: true, codec: 'ass' }), '简体中文 · ASS · 外挂');
assert.equal(sub({ title: 'Show.S01E01.chs.ass', videoName: V, external: true }), '简体中文 · ASS · 外挂', 'format from extension');
assert.equal(sub({ title: '[Group] Show 01 [简日].ass', videoName: V, external: true, codec: 'ass' }), '简日双语 · Group · ASS · 外挂');
assert.equal(sub({ title: 'Show.S01E01.zh-Hant.srt', videoName: V, external: true, codec: 'subrip' }), '繁体中文 · SRT · 外挂');
assert.equal(sub({ title: 'Show.S01E01.eng.forced.srt', videoName: V, external: true, codec: 'subrip' }), '英语 · SRT · 外挂 · 强制');
assert.equal(sub({ title: 'Show.S01E01.中英.ass', videoName: V, external: true }), '中英双语 · ASS · 外挂');
assert.equal(sub({ title: 'Show.S01E01.ass', videoName: V, external: true }), 'ASS · 外挂', 'no language, nothing left');
assert.equal(sub({ title: 'Show.S01E01.Director.ass', videoName: V, external: true }), 'Director · ASS · 外挂');
assert.equal(sub({ title: 'Show.S01E01.chs.ass', external: true }), '简体中文 · ASS · 外挂', 'without video name');

// audio
assert.equal(aud({ lang: 'jpn', codec: 'eac3' }), '日语 · Dolby Digital+');
assert.equal(aud({ lang: 'chi', title: '国语', codec: 'aac' }), '中文 · 国语 · AAC');
assert.equal(aud({ lang: 'eng', title: 'Surround 5.1', codec: 'truehd' }), '英语 · Surround 5.1 · TrueHD');
assert.equal(aud({ title: 'Show.S01E01.jpn.mka', videoName: V, external: true }), '日语 · MKA · 外挂');
assert.equal(aud({ title: 'Show.S01E01.mka', videoName: V, external: true }), 'MKA · 外挂');

// fallback
assert.equal(formatTrackLabel('subtitle', { id: '2' }), '字幕 2');
assert.equal(formatTrackLabel('audio', { id: '3', title: 'Track 3' }), '音轨 3');

// mapping uses it
const m = mapMpvTracks('subtitle', [{ id: '1', lang: 'chi', title: 'Subtitle 1', codec: 'subrip' }, { id: '2' }], '1', V);
assert.deepEqual(m.map((x) => x.descriptor.displayLabel), ['中文 · SRT', '字幕 2']);
const ext = mapMpvTracks('subtitle', [{ id: '3', title: 'Show.S01E01.chs.ass', codec: 'ass' }], '', V)[0].descriptor;
assert.equal(ext.displayLabel, '简体中文 · ASS · 外挂');

assert.equal(fileNameOfUri('file://docs/storage/Users/currentUser/Download/%5BG%5D%20a.srt'), '[G] a.srt');
assert.equal(fileNameOfUri('file://media/a/b.ass'), 'b.ass');

// wiring
const port = read('../entry/src/main/ets/player/MpvTrackSubtitlePort.ets');
assert.doesNotMatch(port, /'sub-add',[^\]]*'auto'\]/, 'every sub-add carries title and language');
assert.match(port, /loadExternalSubtitleTrack\(fdUri, /);
const lease = read('../entry/src/main/ets/media/WebDavPlaybackLease.ets');
assert.match(lease, /name: /);
console.log('verify-track-labels OK');
