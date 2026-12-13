import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { mapMpvTracks, mpvOpaqueTrackId } from '../entry/src/main/ets/player/MpvTrackSubtitleModel.ts';

const read = (path) => readFileSync(new URL(path, import.meta.url), 'utf8');
const page = read('../entry/src/main/ets/pages/PlayerPage.ets');
const port = read('../entry/src/main/ets/player/MpvTrackSubtitlePort.ets');
const model = read('../entry/src/main/ets/player/MpvTrackSubtitleModel.ts');
const trackModel = read('../entry/src/main/ets/player/TrackSubtitleModel.ts');

const rawAudio = [
  { id: '2', title: '中文', lang: 'chi', codec: 'aac' },
  { id: '1', title: 'English', lang: 'eng', codec: 'aac' },
  { id: 'external', title: '外部', isUri: true }
];
const first = mapMpvTracks('audio', rawAudio, '1');
const reordered = mapMpvTracks('audio', [rawAudio[1], rawAudio[0]], '1');
assert.equal(mpvOpaqueTrackId('audio', '1'), 'mpv:audio:1');
assert.deepEqual(first.map((item) => item.descriptor.id), ['mpv:audio:2', 'mpv:audio:1']);
assert.deepEqual(reordered.map((item) => item.descriptor.id), ['mpv:audio:1', 'mpv:audio:2']);
assert.equal(first.find((item) => item.rawId === '1').descriptor.isSelected, true);
assert.equal(first.some((item) => item.rawId === 'external'), false);
assert.equal(first[0].descriptor.source, 'embedded');
assert.equal(first[0].descriptor.capability, 'available');

assert.match(port, /player\.state\.tracks/);
assert.match(port, /player\.state\.track/);
assert.match(port, /stream\.tracks\.listen/);
assert.match(port, /stream\.track\.listen/);
assert.match(port, /setAudioTrack\(track\)/);
assert.match(port, /setSubtitleTrack\(track\)/);
assert.match(port, /disableSubtitleTrack\(\)/);
assert.match(port, /audioById\.get\(trackId\)/);
assert.match(port, /subtitleById\.get\(trackId\)/);
assert.doesNotMatch(port, /tracks\.(?:audio|subs)\[\s*(?:index|i)\s*\]/);
assert.doesNotMatch(page, /loadExternalSubtitleTrack|setProperty\(/);

const overlay = read('../entry/src/main/ets/components/player/PlayerOverlay.ets');
const menus = read('../entry/src/main/ets/components/player/PlayerAnchorMenus.ets');
assert.match(page, /TrackSubtitlePresenter/);
assert.match(page, /MpvTrackSubtitlePort/);
assert.match(page, /beginMediaSession\(`player-track-/);
assert.match(page, /AVPlayer 暂不支持切换音轨/);
assert.match(page, /AVPlayer 暂不支持切换字幕/);
assert.match(page, /attachPlayer\(player\)/);
assert.match(page, /trackPresenter\.applyDiscoveredTracks/);
assert.match(page, /trackPresenter\.onEngineChanged|beginMediaSession/);
assert.match(page, /trackPresenter\.dispose\(\)/);
assert.match(page, /trackCommandPort\.setListener\(undefined\)/);
assert.match(overlay, /player-audio-panel-open/);
assert.match(overlay, /player-subtitle-panel-open/);
assert.match(page, /private consumeInPageBack\(\): boolean \{[\s\S]*stepBackMenu[\s\S]*presentation\.fullscreen/);
assert.match(page, /onBackPress\(\): boolean \{\s*if \(this\.consumeInPageBack\(\)\) return true;\s*if \(this\.leavingPlayback\) return true;\s*if \(!this\.pipRequested && !this\.pipController\.hasWindow\(\)(?: && !this\.isNetworkMedia\(\))?\) return false;\s*void this\.leavePlayback\(\);/);
assert.match(page, /build\(\) \{\s*Stack\(\) \{\s*this\.playerCanvas\(\)/);
assert.match(overlay, /\.bindPopup\(!compactBottomBar\(this\.widthVp\) && this\.activeMenuRoot === 'subtitle', \{[\s\S]*?builder: this\.subtitlePopupBuilder/);
assert.equal((page.match(/this\.playerCanvas\(\)/g) || []).length, 1,
  'the video canvas must be mounted exactly once');
assert.doesNotMatch(page, /else \{\s*this\.playerCanvas\(\)/);
// Separate branches for pause_fill vs play_fill so SymbolGlyph never freezes on device.
assert.match(overlay, /if \(this\.isPlaying\(\)\) \{\s*SymbolGlyph\(\$r\('sys\.symbol\.pause_fill'\)\)/);
assert.match(overlay, /\} else \{\s*SymbolGlyph\(\$r\('sys\.symbol\.play_fill'\)\)/);
assert.doesNotMatch(page, /播放器控制预览|开发预览状态演示|不会开始真实播放/);
assert.match(menus, /关闭字幕/);
assert.match(port, /disableSubtitleTrack/);
assert.doesNotMatch(page, /this\.controller\.(?:setAudioTrack|setSubtitleTrack|disableSubtitleTrack)/);
assert.doesNotMatch(page, /new DocumentViewPicker\(/);

assert.match(trackModel, /generation/);
assert.match(trackModel, /sessionId/);
process.stdout.write('T6 P4-A formal PlayerPage wiring, MPV opaque track mapping, subtitle-off, AVPlayer unavailable, and teardown checks passed.\n');
