import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';

const root = new URL('../', import.meta.url);
const read = (path) => readFileSync(new URL(path, root), 'utf8');
const item = read('entry/src/main/ets/media/MediaItem.ets');
const source = read('entry/src/main/ets/media/OpenedMediaSourceContract.ets');
const state = read('entry/src/main/ets/player/PlayerState.ets');
const engine = read('entry/src/main/ets/player/PlayerEngine.ets');
const controller = read('entry/src/main/ets/player/PlayerController.ets');
const avEngine = read('entry/src/main/ets/player/AvPlayerEngine.ets');
const mpvEngine = read('entry/src/main/ets/player/MpvPlayerEngine.ets');
const runtime = read('entry/src/main/ets/player/PlayerRuntime.ets');
const resolver = read('entry/src/main/ets/player/LocalMediaSourceResolver.ets');
const factory = read('entry/src/main/ets/player/DefaultPlayerEngineFactory.ets');
const facts = read('entry/src/main/ets/player/EngineFacts.ets');
const mediaDiagnostics = read('entry/src/main/ets/diagnostics/PlaybackDiagnostics.ets');
const ability = read('entry/src/main/ets/entryability/EntryAbility.ets');

for (const path of [
  'entry/src/main/ets/media/MediaItem.ets',
  'entry/src/main/ets/media/OpenedMediaSourceContract.ets',
  'entry/src/main/ets/player/PlayerState.ets',
  'entry/src/main/ets/player/PlayerEngine.ets',
  'entry/src/main/ets/player/PlayerController.ets',
  'entry/src/main/ets/player/AvPlayerEngine.ets',
  'entry/src/main/ets/player/MpvPlayerEngine.ets',
  'entry/src/main/ets/player/PlayerRuntime.ets',
  'entry/src/main/ets/player/LocalMediaSourceResolver.ets',
  'entry/src/main/ets/player/DefaultPlayerEngineFactory.ets',
  'entry/src/main/ets/player/EngineFacts.ets'
]) {
  assert.ok(existsSync(new URL(path, root)), `missing architecture contract file: ${path}`);
}

assert.match(item, /readonly id: string/);
assert.match(item, /readonly uri: string/);
assert.match(item, /durationMs\?: number/);
assert.match(source, /readonly media: MediaItem/);
assert.match(source, /readonly fd\?: number/);
assert.match(source, /readonly offset\?: number/);
assert.match(source, /readonly length\?: number/);
assert.match(source, /readonly closeFd: boolean/);
assert.match(source, /readonly close\?: \(\) => void/);
assert.match(source, /Byte offset/);
assert.match(source, /Byte length/);

for (const contractField of [
  'videoCodec', 'videoWidthPx', 'videoHeightPx', 'videoFrameRateHundredths', 'videoBitrateBps',
  'videoProfile', 'videoBitDepth', 'hdrType', 'dolbyVisionProfile',
  'audioCodec', 'audioProfile', 'audioChannelLayout', 'audioSampleRateHz'
]) assert.match(state, new RegExp(`${contractField}: KnownOrUnknown`));
for (const outputField of [
  'videoDecoder', 'hardwareDecodeEnabled', 'videoOutputTransfer', 'videoMappingMode',
  'audioOutputFormat', 'audioPassthrough', 'atmosObjectRendering'
]) assert.match(state, new RegExp(`${outputField}: KnownOrUnknown`));
assert.match(state, /videoBitDepth: 'unknown'/);
assert.match(state, /dolbyVisionProfile: 'unknown'/);
assert.match(state, /hardwareDecodeEnabled: 'unknown'/);
assert.match(state, /atmosObjectRendering: 'unknown'/);
for (const field of ['width', 'height', 'frame_rate', 'bitrate']) {
  assert.match(mediaDiagnostics, new RegExp(`videoTrack\\['${field}'\\]`));
}
assert.match(mediaDiagnostics, /videoFrameRateHundredths/);
assert.match(mediaDiagnostics, /videoBitrateBps/);
assert.match(facts, /videoFrameRateHundredths: positiveNumber/);
assert.match(facts, /videoBitrateBps: positiveNumber/);
assert.match(state, /readonly phase: PlayerPhase/);
assert.match(state, /readonly generation: number/);
assert.match(state, /recoveryAction\?: 'use-mpv-retry'/);

for (const method of ['open', 'play', 'pause', 'seek', 'setSpeed', 'stop', 'subscribe', 'release']) {
  assert.match(engine, new RegExp(`\\b${method}\\(`), `PlayerEngine must declare ${method}`);
}
assert.match(engine, /resolve\(media: MediaItem, engineId: PlayerEngineId\)/);
assert.match(engine, /Resolve a fresh source lease for every open and engine switch/);
assert.match(engine, /closeFd=false/);
assert.match(engine, /closeFd is true/);
assert.match(engine, /never selects a fallback after an error/);

// Controller owns a single ordered promise tail; rejection cannot poison later commands.
assert.match(controller, /this\.commandTail\.then\(operation, operation\)/);
assert.match(controller, /result\.then\(\(\): void => \{\}, \(\): void => \{\}\)/);

// Duplicate release returns one cached completion, so engine release is issued once.
assert.match(controller, /if \(this\.releasePromise !== undefined\) return this\.releasePromise/);
assert.match(controller, /this\.releasePromise = this\.enqueue/);
assert.match(controller, /await engine\.release\(\)/);

// Generation check precedes state normalization and publication for engine callbacks.
assert.match(controller, /if \(generation !== this\.state\.generation \|\| this\.state\.phase === 'error' \|\| this\.state\.phase === 'released'\) return/);
assert.match(controller, /const phase: PlayerPhase = update\.phase/);
assert.doesNotMatch(controller, /update\.phase === 'ended' \? 'stopped' : update\.phase/);

// A switch passes only the media and requested target into the common open path;
// that path resolves a new source after disposing the previous session.
assert.match(controller, /await this\.openResolvedMedia\(previous\.media, engineId, resume\)/);
assert.match(controller, /await this\.disposeCurrentSession\(\);[\s\S]*?const engine: PlayerEngine = this\.engineFactory\.create\(engineId\);[\s\S]*?const source: OpenedMediaSource = await this\.sourceResolver\.resolve\(media, engineId\)/);
// Resume after a switch: only 'paused' stays paused; error/ready/opening/playing/buffering all play.
assert.match(controller, /if \(resume\.phase === 'paused'\) await engine\.pause\(\);\s*else await engine\.play\(\);/);
assert.match(controller, /resume === undefined \? 'ready' : \(resume\.phase === 'paused' \? 'paused' : 'playing'\)/);
assert.doesNotMatch(controller, /sourceResolver\.resolve\([^\n]*activeSource/);

// Failure is surfaced as error state and rejection; there is no automatic engine retry.
assert.match(controller, /this\.publishFailure\(operation, code, this\.state\.engineId\)/);
assert.match(controller, /throw new Error\(resume === undefined \? 'Player open failed' : 'Player engine switch failed'\)/);
assert.match(controller, /private normalizeEngineError\(error: PlayerError \| undefined\): PlayerError/);
assert.match(controller, /use-mpv-retry/);
assert.match(controller, /系统播放器无法播放此文件，可选择“使用 MPV 重试”/);
assert.doesNotMatch(controller, /catch\s*\([^)]*\)\s*\{[^}]*switchEngine\(/);
assert.doesNotMatch(controller, /engineFactory\.create\(['"](?:avplayer|mpv)['"]\)/);

// P1 remains isolated from the formal page entry. (The P0 validation page, pages/Index.ets, was deleted in
// UI rebuild plan 1; the home's player-layer isolation is asserted in verify-home-invariants.mjs.)
assert.match(ability, /WindowSystemControls/);
assert.doesNotMatch(ability, /PlayerController|PlayerEngineFactory|PlayerRuntime|PlayerPage/);

// T5 concrete adapters are composed only through the existing injection boundary.
assert.match(avEngine, /implements PlayerEngine/);
assert.match(avEngine, /@kit\.MediaKit/);
assert.match(avEngine, /fdSrc/);
assert.match(avEngine, /AVPLAYER_USE_MPV_RETRY/);
assert.match(avEngine, /recoveryAction: 'use-mpv-retry'/);
assert.match(facts, /hdr-vivid/);
assert.match(mpvEngine, /implements PlayerEngine/);
assert.match(mpvEngine, /vo: 'gpu-next'/);
assert.match(mpvEngine, /gpuContext: 'ohos' \| 'ohosvk' = 'ohos'/);
assert.match(mpvEngine, /new PlayerConfig\(\{[\s\S]*?gpuContext: this\.gpuContext,/);
assert.match(mpvEngine, /hwdec: true/);
assert.match(facts, /property\(player, 'hwdec-current'\)/);
assert.match(mpvEngine, /MPV_EVENT_FILE_LOADED/);
assert.match(mpvEngine, /private mpvReady: boolean = false/);
assert.match(mpvEngine, /hasNativeSurfaceAttached\(\)/);
assert.match(mpvEngine, /private tryOpen\(\): void/);
assert.match(mpvEngine, /!this\.mpvReady[\s\S]*?hasNativeSurfaceAttached\(\)/);
assert.match(mpvEngine, /onReady:[\s\S]*?this\.mpvReady = true;[\s\S]*?this\.tryOpen\(\)/);
assert.match(mpvEngine, /setSurfaceAttachedListener[\s\S]*?this\.tryOpen\(\)/);
assert.match(mpvEngine, /this\.pendingOpenResolve = resolve;[\s\S]*?this\.tryOpen\(\)/);
assert.match(mpvEngine, /export type MpvSurfaceControllerSink/);
assert.match(mpvEngine, /notifySurfaceController\(this\.player\)/);
assert.match(mpvEngine, /setSurfaceAttachedListener\(undefined\)/);
assert.match(mpvEngine, /notifySurfaceController\(undefined\)/);
assert.doesNotMatch(mpvEngine, /@ohos\.native|libmpv_wrapper|old native/i);
assert.match(facts, /audio-out-params\/channels/);
assert.doesNotMatch(facts, /audio-out-params\/channel-layout/);
assert.match(controller, /this\.activeEngine = undefined;[\s\S]*?this\.activeSource = undefined/);
assert.match(controller, /try \{[\s\S]*?await engine\.release\(\)[\s\S]*?finally \{[\s\S]*?sourceResolver\.release\(source\)/);
assert.match(controller, /ENGINE_RELEASE_FAILED/);
assert.match(controller, /SOURCE_RELEASE_FAILED/);
assert.match(factory, /engineId === 'avplayer'/);
assert.match(factory, /engineId === 'mpv'/);
assert.match(factory, /new MpvPlayerEngine\(this\.mpvSurfaceControllerSink, this\.onMpvRelease/);
assert.doesNotMatch(factory, /switchEngine\(/);
assert.match(resolver, /openPickedMediaSource\(media\.uri\)/);
assert.match(resolver, /closeFd: false/);
assert.match(runtime, /new PlayerController/);
assert.match(runtime, /mpvSurfaceControllerSink\?: MpvSurfaceControllerSink/);
assert.match(facts, /hdrType: facts\.hdrType === 'hdr-vivid' \? 'hdr-vivid' : 'unknown'/);
assert.match(facts, /videoMappingMode: 'unknown'/);
assert.match(facts, /atmosObjectRendering: 'unknown'/);

// Regression guard: the mpv phase must not stall on 'ready' while the picture is
// already moving. mpv's `pause` property and `stream.playing` only report changes,
// so after a fresh load neither is guaranteed to fire again; the engine has to
// derive the phase from its own play intent plus mpv's pull-based state.
assert.match(mpvEngine, /private playIntent: boolean = true;/);
assert.match(mpvEngine, /private fileLoaded: boolean = false;/);
assert.match(mpvEngine, /MPV_EVENT_PLAYBACK_RESTART/);
assert.match(mpvEngine, /private syncPlaybackPhase\(\): void \{/);
assert.match(mpvEngine, /const state = this\.player\.state;/);
assert.match(mpvEngine, /state\.playing \? 'playing' : 'paused'/);
assert.match(mpvEngine, /this\.fileLoaded = true;/);
assert.match(mpvEngine, /stream\.playing\.listen\(\(playing: boolean\): void => \{[\s\S]{0,80}?if \(this\.released \|\| !this\.fileLoaded/);
assert.match(mpvEngine, /this\.playIntent = true;[\s\S]{0,60}?phase: 'playing'/);
assert.match(mpvEngine, /this\.playIntent = false;[\s\S]{0,60}?phase: 'paused'/);
assert.doesNotMatch(mpvEngine, /stream\.playing\.listen\(\(playing: boolean\): void => \{\s*if \(!this\.released\) this\.publish/);
// The controller must not downgrade a phase the engine already reported live.
assert.match(controller, /const livePhase: boolean = enginePhase === 'playing' \|\| enginePhase === 'buffering';/);
assert.match(controller, /const phase: PlayerPhase = livePhase \? enginePhase : requestedPhase;/);
assert.doesNotMatch(controller, /const phase: PlayerPhase = resume !== undefined/);

// Regression guard: an mpv *log line* must never fail the session. mpv-arkts
// mirrors every level=="error" log line into `stream.error`, so it carries
// recoverable peripheral failures (an external subtitle mpv could not open, a
// demuxer warning) alongside real ones. Failing on it tore down healthy playback
// and surfaced as the page text "playback engine-event failed". Load failure is
// detected from MPV_EVENT_END_FILE instead.
assert.doesNotMatch(mpvEngine, /MPV_STREAM_ERROR/);
assert.doesNotMatch(mpvEngine,
  /stream\.error\.listen\(\([^)]*\): void => \{\s*if \(!this\.released\) this\.fail\(/);
assert.match(mpvEngine,
  /stream\.error\.listen\(\(_message: string\): void => \{/);
// Assert on the listener body rather than a fixed character window, so the guard
// survives comment/state growth inside the handler.
const mpvErrorListener = mpvEngine.match(
  /stream\.error\.listen\(\(_message: string\): void => \{([\s\S]*?)\n    \}\);/);
assert.ok(mpvErrorListener, 'the engine must still observe mpv error logs');
assert.doesNotMatch(mpvErrorListener[1], /\.fail\(/,
  'an mpv error-level log line must never fail the session');
assert.match(mpvErrorListener[1], /eventCode: 'ENGINE_ERROR'/);
assert.match(mpvErrorListener[1], /lastMpvErrorPhase/,
  'mpv error logging must stay bounded so it cannot evict the diagnostic ring');
// The open-failure signal must still exist now that the log line is not fatal.
assert.match(mpvEngine, /id === MpvEvent\.MPV_EVENT_END_FILE\) \{/);
assert.match(mpvEngine,
  /MPV_EVENT_END_FILE\) \{[\s\S]{0,1200}?if \(this\.pendingOpenReject !== undefined && this\.mediaOpenRequested\) \{\s*this\.fail\('MPV_OPEN_FAILED', 'open'\);/);
// A premature end-file is recorded but must stay non-fatal until a device run
// shows the position/duration discriminator has no false hits.
assert.match(mpvEngine, /const END_OF_FILE_TOLERANCE_MS: number = 1500;/);
assert.match(mpvEngine, /private isPrematureEndOfFile\(\): boolean \{/);
assert.match(mpvEngine, /if \(this\.player\.state\.eof\) return false;/);
assert.match(mpvEngine, /positionMs \+ END_OF_FILE_TOLERANCE_MS < durationMs/);
assert.doesNotMatch(mpvEngine, /this\.fail\('MPV_END_FILE'/);

process.stdout.write('P1/T5 model, ownership, serialization, generation, dual-engine and no-fallback contract checks passed.\n');
