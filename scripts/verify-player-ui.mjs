import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const ui = await import('../entry/src/main/ets/player/PlayerUiModel.ts');

assert.equal(ui.formatScreenRefreshRate(60, 120), '60/120Hz');
assert.equal(ui.formatScreenRefreshRate(144, 144), '144Hz');
assert.equal(ui.formatScreenRefreshRate(0, 0), '--');
assert.deepEqual(ui.toggleMenuRoot(ui.CLOSED_MENU, 'enhance'), { root: 'enhance', subPage: 'none' });

const sessionModel = await import('../entry/src/main/ets/player/AvSessionModel.ts');
for (const [phase, state] of Object.entries({
  idle: 'initial', opening: 'prepare', ready: 'prepare', playing: 'play', paused: 'pause',
  buffering: 'buffering', ended: 'stop', stopped: 'stop', released: 'stop', error: 'error'
})) assert.equal(sessionModel.mapPhaseToAvSessionState(phase), state);
const privateId = 'webdav-lease://lease-33/2';
const opaqueId = sessionModel.sanitizeAvSessionAssetId(privateId);
assert.match(opaqueId, /^xp-[0-9a-f]{8}$/);
assert.equal(sessionModel.sanitizeAvSessionAssetId(privateId), opaqueId);
assert.notEqual(sessionModel.sanitizeAvSessionAssetId(privateId + '2'), opaqueId);
assert.equal(sessionModel.safeAvSessionTitle('Pilot.mkv'), 'Pilot.mkv');
assert.equal(sessionModel.safeAvSessionTitle('http://user@host/private.mkv'), 'XPlayer');
assert.equal(sessionModel.safeAvSessionTitle('C:\\private\\Pilot.mkv'), 'XPlayer');

const avPage = readFileSync(new URL('../entry/src/main/ets/pages/PlayerPage.ets', import.meta.url), 'utf8');
assert.match(avPage, /private teardownPlayer\(\): void \{[\s\S]*?this\.avSessionAdapter\.release\(\)/);

assert.match(avPage, /private readonly pipController: PlayerPipController/);
assert.doesNotMatch(avPage, /minimizeWindow/);
assert.equal((avPage.match(/\.minimize\(/g) ?? []).length, 1, 'minimize only as the post-STARTED fallback');
assert.match(avPage, /if \(preferMinimize\) \{[\s\S]*?\.minimize\(\)/);
assert.match(avPage, /private teardownPlayer\(\): void \{[\s\S]*?this\.pipController\.stop\(true\)[\s\S]*?this\.controller\.release\(\)/);
assert.match(avPage, /private async switchPlaybackEngine[\s\S]*?await this\.pipController\.stop\(\)[\s\S]*?this\.presenter\.switchEngineTo/);
assert.match(avPage, /this\.mpvSurfaceController : this\.avSurfaceController/);
assert.match(avPage, /await this\.waitForAvSurface\(\)[\s\S]*?await this\.presenter\.switchEngineTo\(id\)/,
  'an explicit AVPlayer switch waits for the native surface before creating the engine');
assert.match(avPage, /override onSurfaceCreated\(surfaceId: string\)[\s\S]*?this\.onCreated\(surfaceId\)/);
assert.match(avPage, /private onAvSurfaceDestroy\(surfaceId: string\)[\s\S]*?this\.avSurfaceId = ''/);
assert.match(avPage, /private teardownPlayer\(\): void \{[\s\S]*?this\.finishAvSurfaceWait\(false\)/);
assert.match(avPage, /if \(this\.avSurfaceMounted\) \{\s*XComponent[\s\S]*?\s+\}\s+if \(this\.currentEngineId\(\) === 'mpv'/,
  'the initialized AV surface stays mounted across explicit switches');
assert.match(avPage, /state\.generation !== previous\.generation && state\.engineId === id[\s\S]*?this\.showTopNotice\(id === 'mpv' \? '已切至 MPV' : '已切至 AVPlayer'\)/);

// Menu state machine: toggle root, open subpage, two-step back
let menu = ui.CLOSED_MENU;
menu = ui.toggleMenuRoot(menu, 'subtitle');
assert.deepEqual(menu, { root: 'subtitle', subPage: 'none' });
menu = ui.openMenuSubPage(menu, 'subtitle-style');
assert.deepEqual(menu, { root: 'subtitle', subPage: 'subtitle-style' });
const back1 = ui.stepBackMenu(menu);
assert.equal(back1.consumed, true);
assert.deepEqual(back1.next, { root: 'subtitle', subPage: 'none' });
const back2 = ui.stepBackMenu(back1.next);
assert.equal(back2.consumed, true);
assert.deepEqual(back2.next, { root: 'none', subPage: 'none' });
const back3 = ui.stepBackMenu(back2.next);
assert.equal(back3.consumed, false);

// Switching roots resets subPage; tapping same root closes
menu = ui.openMenuSubPage(ui.toggleMenuRoot(ui.CLOSED_MENU, 'more'), 'more-info');
assert.deepEqual(ui.toggleMenuRoot(menu, 'audio'), { root: 'audio', subPage: 'none' });
assert.deepEqual(ui.toggleMenuRoot({ root: 'audio', subPage: 'none' }, 'audio'), ui.CLOSED_MENU);

// Info line: only known facts, never "unknown", includes bitrate/fps, never duplicates colorTag
const info = ui.formatPlayerInfoLine({
  engineId: 'mpv',
  mediaPlaybackInfo: {
    videoCodec: 'video-hevc',
    videoWidthPx: 3840,
    videoHeightPx: 2160,
    videoFrameRateHundredths: 6000,
    videoBitrateBps: 18500000,
    hdrType: 'hdr-vivid'
  },
  outputInfo: {
    hardwareDecodeEnabled: true,
    videoDecoder: 'ohcodec'
  }
});
assert.equal(info, 'MPV · 3840×2160 · 60 fps · HEVC · 18.5 Mbps · 硬解 ohcodec');
assert.equal(ui.formatBitrate(18500000), '18.5 Mbps');
assert.equal(ui.formatBitrate(850000), '850 kbps');
assert.equal(ui.formatBitrate('unknown'), '');
assert.equal(ui.formatMpvFps(47.952), '47.952 fps');
assert.equal(ui.formatMpvFps(48), '48 fps');
assert.equal(ui.formatMpvFps(0), '--');
assert.equal(ui.doubleTapPlaybackFeedback('playing', 'paused'), 'pause');
assert.equal(ui.doubleTapPlaybackFeedback('buffering', 'paused'), 'pause');
assert.equal(ui.doubleTapPlaybackFeedback('paused', 'playing'), 'play');
assert.equal(ui.doubleTapPlaybackFeedback('playing', 'playing'), '');
assert.equal(ui.doubleTapPlaybackFeedback('playing', 'error'), '');
assert.equal(ui.doubleTapPlaybackFeedback('buffering', 'playing'), '');
const minimalInfo = ui.formatPlayerInfoLine({
  engineId: 'avplayer',
  mediaPlaybackInfo: { videoCodec: 'unknown', videoWidthPx: 'unknown', videoHeightPx: 'unknown', hdrType: 'unknown' },
  outputInfo: { hardwareDecodeEnabled: 'unknown', videoDecoder: 'unknown' }
});
assert.equal(minimalInfo, 'AVPlayer');

// Color gamut / dynamic range tags
assert.equal(ui.formatColorGamutTag({
  engineId: 'mpv',
  mediaPlaybackInfo: { videoCodec: 'video-hevc', videoWidthPx: 3840, videoHeightPx: 2160, hdrType: 'unknown' },
  outputInfo: { hardwareDecodeEnabled: true, videoDecoder: 'ohcodec', videoOutputPrimaries: 'bt.2020', videoOutputTransfer: 'pq' }
}), 'HDR10 · BT.2020');
assert.equal(ui.formatColorGamutTag({
  engineId: 'mpv',
  mediaPlaybackInfo: { videoCodec: 'video-hevc', videoWidthPx: 3840, videoHeightPx: 2160, hdrType: 'unknown' },
  outputInfo: { hardwareDecodeEnabled: true, videoDecoder: 'ohcodec', videoOutputPrimaries: 'bt.2020', videoOutputTransfer: 'hlg' }
}), 'HLG · BT.2020');
assert.equal(ui.formatColorGamutTag({
  engineId: 'mpv',
  mediaPlaybackInfo: { videoCodec: 'video-avc', videoWidthPx: 1920, videoHeightPx: 1080, hdrType: 'unknown' },
  outputInfo: { hardwareDecodeEnabled: true, videoDecoder: 'ohcodec', videoOutputPrimaries: 'bt.709', videoOutputTransfer: 'bt.1886' }
}), 'SDR · BT.709');
assert.equal(ui.formatColorGamutTag({
  engineId: 'avplayer',
  mediaPlaybackInfo: { videoCodec: 'unknown', videoWidthPx: 'unknown', videoHeightPx: 'unknown', hdrType: 'unknown' },
  outputInfo: { hardwareDecodeEnabled: 'unknown', videoDecoder: 'unknown' }
}), '');

const dolby = (input, output = {}) => ({
  engineId: 'mpv', mediaPlaybackInfo: { ...minimalMedia, ...input },
  outputInfo: { hardwareDecodeEnabled: 'unknown', videoDecoder: 'unknown', ...output }
});
const minimalMedia = { videoCodec: 'hevc', videoWidthPx: 3840, videoHeightPx: 2160, hdrType: 'unknown' };
assert.equal(ui.formatColorGamutTag(dolby({ hdrType: 'dolby-vision' }, { videoOutputPrimaries: 'bt.2020', videoOutputTransfer: 'pq' })), 'Dolby Vision · BT.2020');
assert.equal(ui.formatColorGamutTag(dolby({}, { videoOutputMatrix: 'dolbyvision' })), 'Dolby Vision');
assert.equal(ui.formatColorGamutTag(dolby(
  { videoTransfer: 'pq', videoPrimaries: 'bt.2020' },
  { videoOutputTransfer: 'bt.1886', videoOutputPrimaries: 'bt.709' }
)), 'HDR10 · BT.2020');
assert.equal(ui.formatColorGamutTag(dolby(
  { videoTransfer: 'unknown', videoPrimaries: 'bt.2020' },
  { videoOutputTransfer: 'unknown' }
)), 'BT.2020');
assert.equal(ui.formatColorGamutTag(dolby({ videoMatrix: 'dolbyvision' })), 'Dolby Vision');
assert.match(readFileSync(new URL('../entry/src/main/ets/player/MpvTrackSubtitlePort.ets', import.meta.url), 'utf8'),
  /setDecodeMode\(mode: DecodeMode\): boolean \{[\s\S]*?relative\+keyframes/);
assert.match(avPage, /const metaKey: string =[^\n]*videoOutputTransfer[^\n]*;/);
assert.match(avPage, /const metaKey: string =[^\n]*videoTransfer[^\n]*;/);
assert.equal(ui.formatAudioBadge(dolby({ audioCodec: 'eac3', audioProfile: 'E-AC-3 JOC' })), 'Dolby Atmos');
assert.equal(ui.formatAudioBadge(dolby({ audioCodec: 'truehd' })), 'TrueHD');
assert.equal(ui.formatAudioBadge(dolby({ audioCodec: 'eac3' })), 'Dolby Digital+');
assert.equal(ui.formatAudioBadge(dolby({ audioCodec: 'aac' })), '');

const chapters = [
  { index: 0, title: '序幕', timeMs: 750 },
  { index: 2, title: '正片', timeMs: 5000 }
];
assert.equal(ui.activeChapterIndex(chapters, 0), -1);
assert.equal(ui.activeChapterIndex(chapters, 4999), 0);
assert.equal(ui.activeChapterIndex(chapters, 5000), 2);
assert.deepEqual(ui.stepBackMenu(ui.openMenuSubPage(ui.toggleMenuRoot(ui.CLOSED_MENU, 'more'), 'more-chapters')).next,
  { root: 'more', subPage: 'none' });

// Aspect ratio scale calculation
assert.deepEqual(ui.fittedSurface(1920, 1080, 2800, 1840), { width: 2800, height: 1575 });
assert.deepEqual(ui.fittedSurface(1080, 1920, 2800, 1840), { width: 1035, height: 1840 });
assert.deepEqual(ui.fittedSurface('unknown', 'unknown', 2800, 1840), { width: 2800, height: 1840 });
assert.equal(ui.videoScaleForMode('fit', 1920, 1080, 1400, 920), 1);
assert.ok(ui.videoScaleForMode('fill', 1920, 1080, 1400, 920) > 1.1);
assert.equal(ui.videoScaleForMode('wide', 1920, 1080, 1400, 920), 1.15);

// Gesture zones & edge guard
assert.equal(ui.classifyTapZone(100, 900), 'left');
assert.equal(ui.classifyTapZone(450, 900), 'center');
assert.equal(ui.classifyTapZone(800, 900), 'right');
assert.equal(ui.isSystemEdgeGuard(10, 300, 1200, 800), true);
assert.equal(ui.isSystemEdgeGuard(1190, 300, 1200, 800), true);
assert.equal(ui.isSystemEdgeGuard(600, 10, 1200, 800), true);
assert.equal(ui.isSystemEdgeGuard(600, 790, 1200, 800), true);
assert.equal(ui.isSystemEdgeGuard(600, 400, 1200, 800), false);

// Vertical slide & horizontal seek math
assert.equal(ui.verticalSlidePercent(50, -300, 1000), 100);
assert.equal(ui.verticalSlidePercent(50, 300, 1000), 0);
assert.equal(ui.verticalSlidePercent(40, -60, 1000), 50);
assert.equal(ui.horizontalSeekOffsetMs(500, 1000, 600000), 60000);
assert.equal(ui.horizontalSeekOffsetMs(-250, 1000, 40000), -10000);

console.log('verify-player-ui model ok');

const rd = (rel) => readFileSync(new URL(`../entry/src/main/ets/${rel}`, import.meta.url), 'utf8');
const errorCard = rd('components/player/PlayerErrorCard.ets');
for (const t of ['GlassSurface', '播放遇到问题', 'this.summary']) {
  assert.ok(errorCard.includes(t), `PlayerErrorCard must contain ${t}`);
}
assert.ok(!errorCard.includes('errorMessage'), 'PlayerErrorCard must not display raw errorMessage');

const overlay = rd('components/player/PlayerOverlay.ets');
for (const t of ['Tokens', 'linearGradient', 'bindPopup', 'enableArrow: false', 'sys.symbol.play_fill', 'sys.symbol.pause_fill', 'sys.symbol.lock_open', 'sys.symbol.lock_fill']) {
  assert.ok(overlay.includes(t), `PlayerOverlay must contain ${t}`);
}
assert.ok(!overlay.includes('HomeTheme') && !overlay.includes('PlayerPanelShell'), 'PlayerOverlay uses new Tokens/GlassSurface');

const menus = rd('components/player/PlayerAnchorMenus.ets');
for (const t of ['PlayerSubtitleMenu', 'PlayerAudioMenu', 'PlayerSpeedMenu', 'PlayerOrientationMenu', 'PlayerMoreMenu', 'GlassSurface', '选择外挂字幕文件', '字幕样式与延迟', '播放信息']) {
  assert.ok(menus.includes(t), `PlayerAnchorMenus must contain ${t}`);
}
assert.ok(!menus.includes('HomeTheme') && !menus.includes('PlayerPanelShell'), 'PlayerAnchorMenus uses new Tokens/GlassSurface');

const gesture = rd('components/player/PlayerGestureLayer.ets');
for (const t of ['isSystemEdgeGuard', 'classifyTapZone', 'verticalSlidePercent', 'horizontalSeekOffsetMs', 'LongPressGesture', '!this.locked && this.gesturesEnabled']) {
  assert.ok(gesture.includes(t), `PlayerGestureLayer must contain ${t}`);
}

const m = ui;
assert.deepEqual([...m.PLAYBACK_SPEEDS], [0.5, 0.75, 1, 1.25, 1.5, 2]);
assert.equal(m.formatSpeed(1), '1×'); assert.equal(m.formatSpeed(0.75), '0.75×'); assert.equal(m.formatSpeed(2), '2×');
assert.deepEqual(['fit', 'fill', 'wide'].map(m.aspectLabel), ['适应', '填充', '放大']);
assert.ok(m.showsLoading('opening') && m.showsLoading('buffering'));
for (const p of ['idle', 'ready', 'playing', 'paused', 'ended', 'error', 'released']) assert.equal(m.showsLoading(p), false, p);
assert.equal(m.canSeekByGesture(0), false); assert.equal(m.canSeekByGesture(NaN), false); assert.equal(m.canSeekByGesture(1), true);
assert.equal(m.compactBottomBar(599), true); assert.equal(m.compactBottomBar(600), false);
assert.equal(m.showsEnhanceButton(671, true), false);
assert.equal(m.showsEnhanceButton(672, true), true);
assert.equal(m.showsEnhanceButton(600, false), true);
assert.equal(m.errorSummary('use-mpv'), 'AVPlayer 无法播放这个视频');
assert.equal(m.errorSummary('network'), '网络连接中断');
assert.equal(m.errorSummary('other'), '无法播放这个视频');
const settingsSrc = rd('components/settings/SettingsPanel.ets'), pageSrc = rd('pages/PlayerPage.ets');
assert.ok(!/SPEED_OPTIONS\s*:/.test(menus) && !/const SPEEDS\s*:/.test(settingsSrc), 'speed table is shared');
assert.ok(!pageSrc.includes('裁剪填满') && !pageSrc.includes('适应屏幕'), 'OSD uses aspectLabel');
const card = rd('components/player/PlayerErrorCard.ets');
assert.ok(!card.includes('发生了什么') && !card.includes('下一步') && !card.includes('关联码'), 'card is one line + actions');
assert.ok(card.includes("'用 MPV 重试'") && !card.includes('使用 MPV 重试'), 'spec wording');
assert.ok(rd('components/player/PlayerAnchorMenus.ets').includes('关联码'), 'correlation id moved to playback info');
console.log('verify-player-ui components ok');

{
  const ov = rd('components/player/PlayerOverlay.ets');
  assert.match(ov, /else if \(\(showsLoading\(this\.phase\) \|\| this\.openingBoot\) && !this\.prioritizeHudActions\(\)\) \{\s*Stack\(\{ alignContent: Alignment\.Center \}\) \{\s*PlayerLoadingRing\(\)/, 'loading ring normally centered by layout');
  assert.match(ov, /struct PlayerLoadingRing[\s\S]*?animateTo\(\{[^}]*iterations: -1[^}]*\}[\s\S]*?Circle\([\s\S]*?\.strokeWidth\(3\)[\s\S]*?\.strokeLineCap\(LineCapStyle\.Round\)[\s\S]*?\.strokeDashArray\([\s\S]*?\.rotate\(\{ angle: this\.angle \}\)/, 'drawn arc rotated by a render-service animateTo');
  assert.ok(!ov.slice(ov.indexOf('struct PlayerLoadingRing'), ov.indexOf('export struct PlayerOverlay')).includes('LoadingProgress'), 'no LoadingProgress in the ring');
  assert.ok(!ov.includes('createAnimator') && !/onFrame\s*\(/.test(ov), 'no per-frame animator');
  assert.match(ov, /this\.playbackTapFeedback !== ''[\s\S]*?TransitionEffect\.OPACITY[\s\S]*?TransitionEffect\.scale[\s\S]*?HitTestMode\.None/);
  assert.match(ov, /new ReplaceSymbolEffect\(EffectScope\.WHOLE\), this\.trigger/, 'tap feedback uses the replace effect');
  assert.match(ov, /this\.morphed = false;[\s\S]*?setTimeout[\s\S]*?this\.morphed = true;[\s\S]*?this\.trigger\+\+/, 'from glyph first, then swap to the to glyph');
  assert.match(ov, /this\.morphed === \(this\.feedback === 'play'\) \? 'sys\.symbol\.play_fill' : 'sys\.symbol\.pause_fill'/, 'pause: play->pause, resume: pause->play');
  assert.ok(ov.includes('compactBottomBar('), 'narrow bar');
  for (const bad of ["'sys.symbol.line_3_horizontal'", "'sys.symbol.square_grid_2x2'", "'sys.symbol.fullscreen'", "'sys.symbol.lock_open'", "'sys.symbol.chevron_right'", "'sys.symbol.more'"])
    assert.ok(!ov.includes(bad), `overlay must not use ${bad}`);
  for (const good of ['backward_end_fill','forward_end_fill','text_dot_rectangle_fill','headphones_fill','list_bullet','ellipsis_circle','screen_rotation_2_fill','aspect_ratio','lock_open_fill'])
    assert.ok(ov.includes(`'sys.symbol.${good}'`), `overlay uses ${good}`);
  assert.ok(ov.includes("'画面方向'") && ov.includes("'画面比例'"), 'orientation/aspect stay in the bottom bar');
  // labels are passed through the iconAction builder, which sets accessibilityText once
  assert.ok((ov.match(/accessibilityText\(|this\.iconAction\(/g) ?? []).length >= 8, 'icon buttons keep labels');
  assert.ok(!ov.includes('CENTER_PLAY_VP'), 'no big centre play icon');
  assert.match(ov, /if \(!this\.ended && this\.osdText\.length > 0 && !this\.speedBoost && !this\.prioritizeHudActions\(\)\) \{\s*Row\(\) \{\s*PlayerHudSurface\([\s\S]*?Text\(this\.osdText\)/,
    'gesture OSD shares the HUD material and stays hidden on the end screen');
  assert.ok(/Row\(\{ space: Tokens\.space[56] \}\) \{[\s\S]{0,1800}?(?:Button|Text)\('重播'/.test(ov), 'end-screen buttons spaced');
}

// Task 3: More menu switch, no duplicate display page, check-mark selection
{
  const mn = rd('components/player/PlayerAnchorMenus.ets'), pres = rd('player/PlayerControlsPresenter.ets');
  assert.ok(mn.includes('struct PlayerEngineMenu') && !mn.includes("'切换到 MPV'") && !mn.includes('canSwitchToMpv'), 'engine menu replaces More entry');
  assert.ok(!rd('player/PlayerUiModel.ts').includes("'more-display'"), 'no duplicate display page in More');
  assert.ok(!mn.includes("'当前'") && mn.includes('sys.symbol.checkmark'), 'selection uses a check icon');
  assert.ok(/switchEngineTo\(engineId[\s\S]{0,500}switchEngine\(engineId\)/.test(pres) && !pres.includes('switchToMpv'), 'bidirectional explicit switch');
  assert.equal(ui.decodeLabel(true), '硬解'); assert.equal(ui.decodeLabel(false), '软解'); assert.equal(ui.decodeLabel('unknown'), '未知');
  const ov6 = rd('components/player/PlayerOverlay.ets');
  assert.ok(ov6.includes("'sys.symbol.square_stack_3d_fill'") && ov6.includes("'播放引擎'"), 'engine button');
  assert.ok(!/autoSwitch|fallbackToMpv/.test(pres), 'no automatic fallback');
  assert.ok(mn.includes('showCompactControls'), 'compact controls live in More');
  assert.match(mn, /if \(this\.showEnhanceAction\) \{\s*subPageEntry\('画质增强'/);
  assert.match(mn, /struct EnhanceOption \{[\s\S]*?@Prop selected: boolean[\s\S]*?accessibilitySelected\(this\.selected\)/);
  assert.match(mn, /Text\('补帧'\)[\s\S]*?isOn: this\.interpolationMode === 'on'[\s\S]*?onSelectInterpolation\(on \? 'on' : 'off'\)/);
  assert.match(mn, /else \{\s*Text\('画质增强仅 MPV 可用'\)[^\n]*\n\s*\}\s*Row\(\) \{\s*Text\('渲染性能浮层'\)/, 'AVPlayer can still turn off the performance overlay');
}

// Task 5: seek gesture guard and end screen
{
  const rd = (p) => readFileSync(new URL('../entry/src/main/ets/' + p, import.meta.url), 'utf8');
  const gl = rd('components/player/PlayerGestureLayer.ets'), page = rd('pages/PlayerPage.ets'), ov = rd('components/player/PlayerOverlay.ets');
  assert.match(page, /state\.generation === this\.appliedPrefsGeneration[\s\S]*?this\.appliedPrefsGeneration = state\.generation/);
  assert.match(page, /if \(snapshot\.hasDiscoveredTracks && this\.trackPresenter\.applyDiscoveredTracks\(/);
  assert.match(rd('player/MpvTrackSubtitlePort.ets'), /hasDiscoveredTracks: tracks\.video\.some\(/);
  const restore = page.slice(page.indexOf('private async restoreVideoPreferences('), page.indexOf('private async changeVideoPreference('));
  assert.match(restore, /pickTrack\(tracks\.audio, saved\?\.audioTrackId, folder\?\.audio,\s*pickPreferredAudioTrack\(tracks\.audio, this\.prefs\.audioLanguagePriority\)/);
  assert.match(restore, /pickTrack\(tracks\.subtitles, subtitle, folder\?\.subtitle,\s*pickPreferredSubtitleTrack\(tracks\.subtitles, this\.prefs\.subtitleLanguagePriority\)/);
  assert.equal((restore.match(/this\.controller\.getState\(\)\.generation !== state\.generation/g) ?? []).length, 3);
  assert.doesNotMatch(restore, /persistCurrentPlaybackHistory|changeVideoPreference/);
  assert.match(page, /trackCommandPort\.setListener\([\s\S]*?applyDiscoveredTracks[\s\S]*?restoreVideoPreferences/);
  const selectSubtitle = page.slice(page.indexOf('onSelectSubtitle:'), page.indexOf('onDisableSubtitle:'));
  assert.match(selectSubtitle, /source === 'embedded'[\s\S]*?changeVideoPreference\(\{ subtitleTrackId: id \}, \(\) => this\.trackPresenter\.selectSubtitleTrack\(id\)\);\s*\} else \{\s*void this\.trackPresenter\.selectSubtitleTrack\(id\);\s*\}/,
    'non-embedded subtitle commands reach the presenter directly without saving a preference');
  assert.match(page, /private playlistTarget\(delta: number\)[\s\S]*?phase === 'idle' \|\| phase === 'opening'[\s\S]*?stepPlaylistIndex/);
  assert.match(page, /private async movePlaylist\(delta: number, fromSession: boolean = false\)[\s\S]*?this\.playlistTarget\(delta\)[\s\S]*?this\.selectPlaylistIndex\(index, fromSession\)/);
  assert.match(page, /private async selectPlaylistIndex\(index: number, fromSession: boolean = false\)[\s\S]*?Number\.isInteger\(index\)[\s\S]*?this\.playlistTarget\(index - this\.routePlaylistIndex\)[\s\S]*?persistCurrentPlaybackHistory\(true\)/);
  assert.match(ov, /bindPopup\(!compactBottomBar\(this\.widthVp\) && this\.activeMenuRoot === 'playlist'/);
  assert.match(rd('player/PlayerUiModel.ts'), /export interface PlayerChapter/);
  assert.match(rd('player/MpvTrackSubtitlePort.ets'), /readChapters\(\)[\s\S]*?state\.chapters/);
  assert.match(rd('components/player/PlayerAnchorMenus.ets'), /this\.subPage === 'more-chapters'/);
  assert.match(page, /private seekToChapter[\s\S]*?commitSeek\(chapter\.timeMs\)\.then[\s\S]*?\.catch\(/);
  assert.match(rd('player/EngineFacts.ets'), /current-tracks\/audio\/codec-profile/);
  assert.match(rd('components/player/PlayerAnchorMenus.ets'), /private audioDetail\(track: TrackDescriptor\)[\s\S]*?selectedAudioTrackId[\s\S]*?this\.audioBadge/);
  const menus = rd('components/player/PlayerAnchorMenus.ets');
  assert.equal(ui.playlistEpisodeLabel('很长的作品名 · S02E04 · 支援者'), 'S02E04 · 支援者');
  assert.equal(ui.playlistEpisodeLabel('作品 · S03E01'), 'S03E01');
  assert.equal(ui.playlistEpisodeLabel('作品 · E03 · 圣都的黑暗'), 'E03 · 圣都的黑暗');
  assert.equal(ui.playlistEpisodeLabel('作品 · 特别篇 E01'), '特别篇 E01');
  assert.equal(ui.playlistEpisodeLabel('电影 · 2025'), undefined);
  assert.match(menus, /export struct PlayerPlaylistMenu[\s\S]*?Text\(playlistEpisodeLabel\(item\.displayTitle\) \?\? item\.displayTitle \?\? item\.title\)/);
  assert.match(menus, /List\(\{ initialIndex: Math\.max\(0, this\.currentIndex\) \}\)/);
  assert.match(page, /canPrev: this\.playlistTarget\(-1\) !== undefined,\s*canNext: this\.playlistTarget\(1\) !== undefined/);
  assert.match(page, /if \(resumeMs !== undefined && resumeMs > 0\)[\s\S]*?const generation: number = this\.controller\.getState\(\)\.generation;[\s\S]*?setTimeout\([\s\S]*?this\.controller\.getState\(\)\.generation !== generation/);
  const dragPreview = page.slice(page.indexOf('onSeekPreview:'), page.indexOf('onSeekCommit:'));
  assert.match(dragPreview, /updateSeekPreview\(targetMs\)[\s\S]*?this\.osdText =[\s\S]*?if \(!this\.isNetworkMedia\(\) &&[\s\S]*?this\.controller\.seek\(targetMs\)/);
  const dragCommit = page.slice(page.indexOf('onSeekCommit:'), page.indexOf('onBrightnessPreview:'));
  assert.equal((dragCommit.match(/this\.presenter\.commitSeek\(targetMs\)/g) ?? []).length, 1);
  assert.ok(gl.includes('canSeekByGesture('), 'gesture seek guarded');
  const ended = page.slice(page.indexOf('handlePlaybackEnded('), page.indexOf('handlePlaybackEnded(') + 700);
  assert.ok(!ended.includes('router.back()'), 'ending never pops the page');
  assert.ok(ov.includes("'重播'") && ov.includes('onReplay'), 'end screen');
  const replay = page.slice(page.indexOf('onReplay:'), page.indexOf('onReplay:') + 200);
  assert.ok(!replay.includes('completedGeneration'), 'replay must not reset completedGeneration before seek');
  assert.ok(page.includes("state.phase === 'playing') this.completedGeneration = undefined"), 'playing re-arms the end screen');
  assert.ok(ov.includes("this.phase !== 'ended' && this.snapshot?.previewOnly"), 'no MPV switch at end screen');
  assert.match(ov, /compactBottomBar\(width\) && this\.activeMenuRoot === 'orientation'\)\s*\{\s*this\.onCloseMenu\(\)/, 'compact crossing closes orphaned orientation popup');
  assert.match(ov, /usesBottomSheet\(\): boolean \{[\s\S]*?'speed'/, 'speed menu participates in compact bottom sheet');
  assert.match(ov, /if \(!showsEnhanceButton\(width, this\.pipSupported\) && this\.activeMenuRoot === 'enhance'\) \{\s*this\.onCloseMenu\(\)/);
  assert.match(ov, /showEnhanceAction: !showsEnhanceButton\(this\.widthVp, this\.pipSupported\)/);
  assert.match(ov, /wand_and_stars_fill[\s\S]*?bindPopup\(!compactBottomBar\(this\.widthVp\) && this\.activeMenuRoot === 'enhance'[\s\S]*?a11yLabel: '画中画'/);
  assert.match(ov, /@Builder\s+private morePopupBuilder\(\) \{\s*this\.moreMenu\(\)\s*\}/);
  assert.match(menus, /\} else if \(this\.subPage === 'more-enhance'\) \{[\s\S]{0,200}PlayerEnhanceMenu\(/);
  const mpvPort = readFileSync(new URL('../entry/src/main/ets/player/MpvTrackSubtitlePort.ets', import.meta.url), 'utf8');
  assert.match(mpvPort, /screen\.supportedRefreshRates/);
  assert.ok(!/container-fps'\, MpvFormat|updateInterpolationTarget|targetFps/.test(mpvPort), 'no tier target logic');
  assert.match(mpvPort, /DISPLAY_FPS_OVERRIDE: string = 'options\/display-fps-override'/);
  assert.match(mpvPort, /setProperty\(DISPLAY_FPS_OVERRIDE, hz\)/);
  assert.match(mpvPort, /const hz: number = this\.screenRefreshRates\(\)\.currentHz/);
  assert.match(mpvPort, /setProperty\(DISPLAY_FPS_OVERRIDE, 0\)/);
  assert.match(mpvPort, /display\.on\('change', this\.onDisplayChange\)/);
  assert.match(mpvPort, /display\.off\('change', this\.onDisplayChange\)/);
  assert.match(mpvPort, /attachPlayer[\s\S]*?setDisplayListener\(false\)[\s\S]*?release\(\): void \{[^}]*this\.setDisplayListener\(false\)/);
  assert.ok(!/DisplayFpsVote|libxplayer_display|fps-vote/.test(mpvPort + page), 'no refresh-rate voting');
  const mpvEngine = readFileSync(new URL('../entry/src/main/ets/player/MpvPlayerEngine.ets', import.meta.url), 'utf8');
  assert.match(mpvEngine, /logLevel: MpvLogLevel\.Error,/);
  assert.match(mpvPort, /estimatedDisplayFps: formatMpvFps\(this\.numProp\(player, 'estimated-display-fps'\)\)/);
  assert.match(mpvPort, /filterFps: formatMpvFps\(this\.numProp\(player, 'estimated-vf-fps'\)\)/);
  assert.match(mpvPort, /videoBitrate: formatBitrate\(this\.numProp\(player, 'video-bitrate'\)\) \|\| '--'/);
  assert.match(mpvPort, /audioBitrate: formatBitrate\(this\.numProp\(player, 'audio-bitrate'\)\) \|\| '--'/);
  assert.match(ov, /帧率  源 \$\{this\.renderStats\?\.sourceFps[\s\S]*?输出 \$\{this\.renderStats\?\.filterFps[\s\S]*?显示  屏 \$\{this\.renderStats\?\.displayFps/);
  assert.ok(!ov.includes('MPV 同步目标'));
  assert.match(ov, /估 \$\{this\.renderStats\?\.estimatedDisplayFps/);
  assert.match(page, /onPageShow\(\): void \{[^}]*this\.syncStatsPolling\(\)/);
  assert.match(page, /onPageHide\(\): void \{[^}]*this\.stopStatsPolling\(\)/);
  assert.match(page, /private async toggleFromDoubleTap\(\)[\s\S]*?await this\.presenter\.togglePlayback\(\)[\s\S]*?state\.generation !== previous\.generation[\s\S]*?doubleTapPlaybackFeedback\(previous\.phase, state\.phase\)/);
  assert.match(page, /state\.generation !== this\.enhancementsGeneration[\s\S]*?reapplyEnhancements\(\)/);
}

{
  const port = readFileSync(new URL('../entry/src/main/ets/player/MpvTrackSubtitlePort.ets', import.meta.url), 'utf8');
  // No native frame-rate limiter and no investigation diagnostics remain.
  assert.doesNotMatch(port, /override-display-fps|limitSurfaceRate|SurfaceRateLimiter/);
  assert.ok(!avPage.includes("setSurfaceFrameRate") && !avPage.includes("FrameNode") && !avPage.includes("mpvSurfaceId"));
  assert.doesNotMatch(avPage + port, /UI_HEARTBEAT|MPV_EVENT_COUNT|MPV_SYNC_|SURFACE_FRAME_RATE/);
}

{
  const mpvEngine = rd('player/MpvPlayerEngine.ets');
  for (const token of ['readActiveMpvBufferedMs', 'demuxer-cache-time', 'applyLoopbackBuffer']) {
    assert.ok(mpvEngine.includes(token), `MpvPlayerEngine must contain ${token}`);
  }
  const avEngine = rd('player/AvPlayerEngine.ets');
  for (const token of ['readActiveAvBufferedMs', 'BufferingInfoType.CACHED_DURATION']) {
    assert.ok(avEngine.includes(token), `AvPlayerEngine must contain ${token}`);
  }
  for (const token of ['syncOnlineBufferPolling', 'BtStreamSession.activeBufferProgress']) {
    assert.ok(avPage.includes(token), `PlayerPage must contain ${token}`);
  }
  const ov = rd('components/player/PlayerOverlay.ets');
  assert.match(ov, /\.backgroundColor\('#33FFFFFF'\)[\s\S]{0,260}\.backgroundColor\('#85D4E6FF'\)/,
    'progress bar track uses #33FFFFFF and buffered rail uses #85D4E6FF');
  assert.ok(mpvEngine.includes('stream-lavf-o') && mpvEngine.includes('reconnect=1'),
    'MpvPlayerEngine must configure stream-lavf-o reconnect=1 for network streams');
  assert.ok(ov.includes("(this.phase === 'playing' || this.phase === 'paused') && this.bufferSpeedText.length > 0"),
    'PlayerOverlay must render playing/paused buffer speed text');
}
console.log('verify-player-ui buffer bar ok');

// Side-by-side submenu & online subtitle menu assertions
assert.deepEqual(
  ui.stepBackMenu({ root: 'subtitle', subPage: 'subtitle-online' }),
  { next: { root: 'subtitle', subPage: 'subtitle-external' }, consumed: true }
);
assert.deepEqual(
  ui.stepBackMenu({ root: 'subtitle', subPage: 'subtitle-tracks' }),
  { next: { root: 'subtitle', subPage: 'none' }, consumed: true }
);
assert.deepEqual(
  ui.stepBackMenu({ root: 'audio', subPage: 'audio-tracks' }),
  { next: { root: 'audio', subPage: 'none' }, consumed: true }
);
for (const token of ['standaloneCard', 'sideMenuWidth', 'tracks.length > 3', "'subtitle-tracks'", "'audio-tracks'", '音轨列表', 'hasOverflowTracks', "'subtitle-online'", "'在线搜索字幕'",
  'sideSubCardTransition', 'sideSubContentTransition', 'secondaryTopOffset', 'handleSideEntryTap']) {
  assert.ok(menus.includes(token), `PlayerAnchorMenus must contain ${token}`);
}
for (const token of ['supportsSideSubmenu()', 'audioSupportsSideSubmenu()', 'Color.Transparent',
  'popupTransition(', 'targetSpace: 6', 'Circle().width(5).height(5)', '#5C0D121A',
  '加载中 · ${this.bufferSpeedText}']) {
  assert.ok(overlay.includes(token), `PlayerOverlay must contain ${token}`);
}
assert.ok(!overlay.includes('arrow_down_to_line_circle_fill'), 'PlayerOverlay must not contain arrow_down_to_line_circle_fill');
assert.ok(avPage.includes('if (this.btStream || this.isAnyNetworkLeaseUri(route.media.uri)) this.historyOpenPending = false;'),
  'PlayerPage must clear historyOpenPending for BT or network lease URIs');
const mpvEngineFinal = rd('player/MpvPlayerEngine.ets');
assert.ok(mpvEngineFinal.includes('isShortPositionEnd()') && mpvEngineFinal.includes('MPV_STREAM_INTERRUPTED'),
  'MpvPlayerEngine must guard short-position EOF with isShortPositionEnd() and MPV_STREAM_INTERRUPTED');
assert.match(mpvEngineFinal, /private isShortPositionEnd\(\): boolean \{[\s\S]*?if \(durationMs <= 0\) return isHttpStream;/,
  'MpvPlayerEngine isShortPositionEnd must treat unknown-duration HTTP/BT stream EOF as interrupted');
assert.ok(mpvEngineFinal.includes('lastSteadyPosMs') && mpvEngineFinal.includes('hasSteadyPos') && mpvEngineFinal.includes('lastStreamErrorAtMs'),
  'MpvPlayerEngine must track lastSteadyPosMs, hasSteadyPos, and lastStreamErrorAtMs for truncated stream detection');
console.log('verify-player-ui side-submenu & online-subtitle ok');

// Unified '恢复默认' reset action placement assertions
assert.match(menus, /@Builder\s+function menuResetAction\([\s\S]*?Text\('恢复默认'\)[\s\S]*?\.height\(20\)/,
  'PlayerAnchorMenus must define menuResetAction with 恢复默认 and fixed height(20)');
for (const [label, resetCall, valuePattern] of [
  ['字幕延迟', 'this.onAdjustDelay(0)', 'Text\\(`\\$\\{this\\.delayMs\\(\\)\\} ms`\\)'],
  ['音频延迟', 'this.onSetAudioDelay(0)', 'Text\\(`\\$\\{this\\.audioDelayMs\\} ms`\\)'],
  ['字体缩放', 'this.onAdjustScale(100)', 'Text\\(`\\$\\{this\\.trackSnapshot\\?\\.subtitleScalePercent \\?\\? 100\\}%`\\)'],
  ['字幕字号', 'this.onAdjustFontSize(SUBTITLE_FONT_SIZE_DEFAULT)', 'Text\\(`\\$\\{this\\.subtitleFontSize\\}`\\)'],
  ['字幕位置', 'this.onAdjustSubPos(100)', 'Text\\(`\\$\\{this\\.subtitlePos\\}%`\\)']
]) {
  assert.match(menus, new RegExp(`Text\\('${label}'\\)[\\s\\S]{0,260}?menuResetAction\\(\\(\\) => ${resetCall.replace(/[()]/g, '\\$&')}[\\s\\S]{0,180}?${valuePattern}[\\s\\S]{0,260}?\\.height\\(22\\)`),
    `${label} must place menuResetAction before its value and lock title row height(22)`);
}
assert.match(menus, /struct ColorSliderRow[\s\S]*?Text\(this\.label\)[\s\S]{0,200}?menuResetAction\(\(\) => this\.onValue\(0\)[\s\S]{0,180}?Text\(this\.value > 0[\s\S]{0,260}?\.height\(22\)/,
  'ColorSliderRow must place menuResetAction before its value and lock title row height(22)');
console.log('verify-player-ui menu reset actions ok');
