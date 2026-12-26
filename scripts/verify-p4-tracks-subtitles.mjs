import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { readFileSync } from 'node:fs';
import {
  pickPreferredAudioTrack,
  pickPreferredSubtitleTrack,
  PreviewTrackSubtitleCommandPort,
  SUBTITLE_DELAY_MAX_MS,
  SUBTITLE_DELAY_MIN_MS,
  SUBTITLE_SCALE_MAX_PERCENT,
  SUBTITLE_SCALE_MIN_PERCENT,
  TrackSubtitlePresenter
} from '../entry/src/main/ets/player/TrackSubtitleModel.ts';

const read = (path) => readFileSync(new URL(path, import.meta.url), 'utf8');
const sha256 = (content) => createHash('sha256').update(content).digest('hex').toUpperCase();
const player = read('../entry/src/main/ets/pages/PlayerPage.ets');
const model = read('../entry/src/main/ets/player/TrackSubtitleModel.ts');
const picker = read('../entry/src/main/ets/media/DocumentViewSubtitlePicker.ets');
const route = JSON.parse(read('../entry/src/main/resources/base/profile/main_pages.json'));
const ability = read('../entry/src/main/ets/entryability/EntryAbility.ets');
const moduleProfile = JSON.parse(read('../entry/src/main/module.json5'));
const modulePackage = JSON.parse(read('../entry/oh-package.json5'));
const rootPackage = JSON.parse(read('../oh-package.json5'));
const docs = read('../docs/design/p4-tracks-subtitles.md');
const plan = read('../docs/requirements.md');

const unknown = { status: 'unknown' };
const track = (id, kind, selected, capability = 'available') => ({
  id, kind, displayLabel: `轨道 ${id}`, language: unknown, codec: unknown, profile: unknown,
  isDefault: false, isForced: false, isSelected: selected, source: 'embedded', capability
});
const audio = [track('av-a', 'audio', true), track('av-b', 'audio', false)];
const subtitles = [track('sub-a', 'subtitle', true)];

const namedTrack = (kind, id, language, displayLabel, flags = {}) => ({
  ...track(id, kind, false), language: language ? { status: 'known', value: language } : unknown, displayLabel, ...flags
});
const languages = [
  namedTrack('audio', 'mandarin', 'ZHO', '主音轨'),
  namedTrack('audio', 'japanese', 'ja-JP', '音轨'),
  namedTrack('audio', 'english', '', 'English'),
  namedTrack('audio', 'cantonese', '', '粤语', { isDefault: true })
];
assert.equal(pickPreferredAudioTrack(languages, undefined), undefined);
assert.equal(pickPreferredAudioTrack(languages, ['default']), undefined);
assert.equal(pickPreferredAudioTrack(languages, ['zh']), 'cantonese');
assert.equal(pickPreferredAudioTrack(languages, ['ja']), 'japanese');
assert.equal(pickPreferredAudioTrack(languages, ['en']), 'english');
assert.equal(pickPreferredAudioTrack([namedTrack('subtitle', 'fr', 'en', '英语')], ['en']), undefined);
assert.equal(pickPreferredAudioTrack([namedTrack('audio', 'fr', 'french', 'Français')], ['en']), undefined);

const chinese = namedTrack('subtitle', 'generic', 'CHI', '中文', { isDefault: true });
const hans = namedTrack('subtitle', 'hans', '', '简日 ASS');
const hant = namedTrack('subtitle', 'hant', 'zh-HK', '传统');
const embeddedEnglish = namedTrack('subtitle', 'en', '', '英语');
const externalHans = namedTrack('subtitle', 'external', 'zh-CN', '简体', { source: 'external', isDefault: true });
const zhTraditionalLabel = namedTrack('subtitle', 'traditional-label', '', '繁體中文');
const zhSimplifiedLabel = namedTrack('subtitle', 'simplified-label', '', '簡體中文');
assert.equal(pickPreferredSubtitleTrack([zhTraditionalLabel], ['zh-hans']), undefined);
assert.equal(pickPreferredSubtitleTrack([zhSimplifiedLabel], ['zh-hant']), undefined);
assert.equal(pickPreferredSubtitleTrack([chinese, zhTraditionalLabel], ['zh-hant']), 'traditional-label');
assert.equal(pickPreferredSubtitleTrack([chinese, zhSimplifiedLabel], ['zh-hans']), 'simplified-label');
assert.equal(pickPreferredAudioTrack([namedTrack('audio', 'yue', '', '粵語')], ['zh']), 'yue');
const subs = [chinese, externalHans, hans, hant, embeddedEnglish];
assert.equal(pickPreferredSubtitleTrack(subs, ['default']), undefined);
assert.equal(pickPreferredSubtitleTrack(subs, ['off']), null);
assert.equal(pickPreferredSubtitleTrack(subs, ['zh-hans']), 'hans');
assert.equal(pickPreferredSubtitleTrack(subs, ['zh-hant']), 'hant');
assert.equal(pickPreferredSubtitleTrack(subs, ['en']), 'en');
assert.equal(pickPreferredSubtitleTrack([chinese, hant], ['zh-hans']), 'generic');
assert.equal(pickPreferredSubtitleTrack([chinese, hans], ['zh-hant']), 'generic');
assert.equal(pickPreferredSubtitleTrack([hant, externalHans], ['zh-hans']), undefined);
assert.equal(pickPreferredSubtitleTrack([namedTrack('subtitle', 'unknown', '', 'ASS [Dolby Atmos]')], ['zh-hans']), undefined);

class RecordingPort {
  constructor(result = { status: 'applied' }) { this.result = result; this.calls = []; }
  async selectAudioTrack(context, id) { this.calls.push(['audio', context, id]); return this.result; }
  async setSubtitleTrack(context, id) { this.calls.push(['subtitle', context, id]); return this.result; }
  async requestAddExternalSubtitle(context, uri) { this.calls.push(['external', context, uri]); return this.result; }
  async setSubtitleDelay(context, value) { this.calls.push(['delay', context, value]); return this.result; }
  async setSubtitleScale(context, value) { this.calls.push(['scale', context, value]); return this.result; }
}

async function started(presenter, sessionId = 'session-a', engineId = 'engine-a') {
  presenter.beginMediaSession(sessionId, engineId);
  const context = presenter.getCommandContext();
  assert.ok(context);
  assert.equal(presenter.applyDiscoveredTracks(context, audio, subtitles), true);
  return context;
}

// A single stable ID can be selected; subtitle null means explicitly off.
const preview = new TrackSubtitlePresenter(new PreviewTrackSubtitleCommandPort());
const previewContext = await started(preview);
await preview.selectAudioTrack('av-b');
assert.equal(preview.getSnapshot().selectedAudioTrackId, 'av-b');
assert.equal(preview.getSnapshot().audio.tracks.filter((item) => item.isSelected).length, 1);
assert.equal(preview.getSnapshot().audioSelectionStatus, 'preview-only');
await preview.selectSubtitleTrack(null);
assert.equal(preview.getSnapshot().selectedSubtitleTrackId, null);
assert.equal(preview.getSnapshot().subtitles.tracks.filter((item) => item.isSelected).length, 0);
assert.equal(preview.getSnapshot().subtitleSelectionStatus, 'preview-only');
assert.equal(previewContext.sessionId, 'session-a');

// Inconsistent discoveries are rejected instead of silently choosing a list position.
const inconsistent = new TrackSubtitlePresenter(new PreviewTrackSubtitleCommandPort());
inconsistent.beginMediaSession('bad-selection', 'engine-a');
const inconsistentContext = inconsistent.getCommandContext();
assert.ok(inconsistentContext);
assert.equal(inconsistent.applyDiscoveredTracks(inconsistentContext,
  [track('many-a', 'audio', true), track('many-b', 'audio', true)], []), false);
assert.equal(inconsistent.getSnapshot().audio.status, 'error');
assert.equal(inconsistent.getSnapshot().selectedAudioTrackId, undefined);

// Delay/scale stay within explicit bounds; a rejected command keeps the old value.
const failedNumericPort = new RecordingPort({ status: 'failed' });
const numeric = new TrackSubtitlePresenter(failedNumericPort);
await started(numeric);
await numeric.adjustSubtitleDelay(500);
assert.equal(numeric.getSnapshot().subtitleDelayMs, 0, 'failed delay command keeps the current value');
assert.equal(numeric.getSnapshot().commandStatus, 'error');
const acceptedNumeric = new TrackSubtitlePresenter(new PreviewTrackSubtitleCommandPort());
await started(acceptedNumeric);
await acceptedNumeric.adjustSubtitleDelay(50000);
assert.equal(acceptedNumeric.getSnapshot().subtitleDelayMs, SUBTITLE_DELAY_MAX_MS);
await acceptedNumeric.adjustSubtitleDelay(-50000);
assert.equal(acceptedNumeric.getSnapshot().subtitleDelayMs, SUBTITLE_DELAY_MIN_MS);
await acceptedNumeric.resetSubtitleDelay();
assert.equal(acceptedNumeric.getSnapshot().subtitleDelayMs, 0);
await acceptedNumeric.adjustSubtitleScale(500);
assert.equal(acceptedNumeric.getSnapshot().subtitleScalePercent, SUBTITLE_SCALE_MAX_PERCENT);
await acceptedNumeric.adjustSubtitleScale(-500);
assert.equal(acceptedNumeric.getSnapshot().subtitleScalePercent, SUBTITLE_SCALE_MIN_PERCENT);

// Stale discovery and a delayed command result cannot overwrite a new media session.
let resolveAudio;
class DelayedPort extends RecordingPort {
  async selectAudioTrack(context, id) {
    this.calls.push(['audio', context, id]);
    return new Promise((resolve) => { resolveAudio = resolve; });
  }
}
const delayedPort = new DelayedPort();
const delayed = new TrackSubtitlePresenter(delayedPort);
const oldContext = await started(delayed);
const oldCommand = delayed.selectAudioTrack('av-b');
assert.equal(delayed.applyDiscoveredTracks(oldContext, audio, subtitles), true);
assert.equal(delayed.getSnapshot().commandStatus, 'pending', 'track list refresh does not interrupt a pending selection');
delayed.beginMediaSession('session-b', 'engine-a');
const newContext = delayed.getCommandContext();
assert.ok(newContext);
assert.deepEqual(delayed.getSnapshot().audio.tracks, []);
assert.equal(delayed.getSnapshot().selectedAudioTrackId, undefined);
const staleDiscovery = delayed.applyDiscoveredTracks(oldContext, audio, subtitles);
assert.equal(staleDiscovery, false);
resolveAudio({ status: 'applied' });
await oldCommand;
assert.equal(delayed.getSnapshot().sessionId, 'session-b');
assert.equal(delayed.getSnapshot().selectedAudioTrackId, undefined);
assert.equal(delayed.applyDiscoveredTracks(oldContext, audio, subtitles), false);

// Engine change clears tracks/settings and waits for fresh ID-based discovery.
const switchPort = new RecordingPort({ status: 'applied' });
const switching = new TrackSubtitlePresenter(switchPort);
await started(switching, 'session-switch', 'engine-old');
await switching.selectAudioTrack('av-b');
await switching.adjustSubtitleDelay(250);
const callCountBeforeSwitch = switchPort.calls.length;
const generationBeforeSwitch = switching.getSnapshot().generation;
switching.onEngineChanged('engine-new');
const waiting = switching.getSnapshot();
assert.equal(waiting.generation, generationBeforeSwitch + 1);
assert.equal(waiting.engineId, 'engine-new');
assert.equal(waiting.audio.status, 'loading');
assert.equal(waiting.audio.tracks.length, 0);
assert.equal(waiting.subtitles.tracks.length, 0);
assert.equal(waiting.selectedAudioTrackId, undefined);
assert.equal(waiting.selectedSubtitleTrackId, undefined);
assert.equal(waiting.subtitleDelayMs, 0);
assert.equal(switchPort.calls.length, callCountBeforeSwitch, 'engine change itself does not issue a playback switch');
const freshEngineContext = switching.getCommandContext();
assert.ok(freshEngineContext);
assert.equal(switching.applyDiscoveredTracks(freshEngineContext,
  [track('engine-new-selected', 'audio', true), track('engine-new-second', 'audio', false)], []), true);
assert.equal(switching.getSnapshot().selectedAudioTrackId, 'engine-new-selected',
  'selection follows the newly reported stable ID, never the old list index');

// Pending picker authorization forwards a temporary URI to the command port only.
class FakePicker {
  async pickAndForward(context, forward) {
    assert.equal(context, 'ui-context');
    await forward('temporary-picker-uri://ephemeral');
    return 'forwarded';
  }
}
const externalPort = new RecordingPort({ status: 'preview-only' });
const external = new TrackSubtitlePresenter(externalPort);
await started(external, 'external-session', undefined);
await external.requestAddExternalSubtitle(new FakePicker(), 'ui-context');
assert.equal(externalPort.calls.filter((call) => call[0] === 'external').length, 1);
assert.equal(external.getSnapshot().externalSubtitleStatus, 'permission-required');
assert.match(external.getSnapshot().externalSubtitleMessage, /URI.*未保存/);
assert.equal(JSON.stringify(external.getSnapshot()).includes('temporary-picker-uri'), false);
assert.equal(JSON.stringify(external.getSnapshot()).includes('temporary-picker-uri://ephemeral'), false);

// All modeled list states have readable messages and do not retain old tracks.
const statePresenter = new TrackSubtitlePresenter(new PreviewTrackSubtitleCommandPort());
const stateContext = await started(statePresenter);
for (const status of ['loading', 'empty', 'error', 'unavailable', 'permission-required']) {
  assert.equal(statePresenter.setTrackListStatus('subtitle', status, `${status} 状态`, stateContext), true);
  assert.equal(statePresenter.getSnapshot().subtitles.status, status);
  assert.equal(statePresenter.getSnapshot().subtitles.tracks.length, 0);
}

// P4 remains a player-side capability. The standalone preview page was a
// development-preview artifact, which plan 5.1 forbids, and it is no longer a V4
// production route, so it has been deleted. Its UI contracts are re-pointed at the
// live player-side track panel rather than dropped, so the coverage survives.
assert.deepEqual(route.src, ['pages/HomePage', 'pages/PlayerPage', 'pages/PosterDetailPage', 'pages/AggregateDetailPage']);
assert.match(ability, /loadContent\('pages\/HomePage'\)/);
assert.doesNotMatch(`${model}\n${picker}`, /PlayerPage|PlayerController|PlayerEngine|AvPlayer|MpvLib|@kit\.MediaKit|PlayerConfig|XComponent|Surface/);
// UI rebuild plan 3 moved track/subtitle menus into components/player/PlayerAnchorMenus.ets
// and retired HomeTheme.ets. Track selection, subtitle-off, scrollable list and honest AVPlayer status stay asserted.
const menus = read('../entry/src/main/ets/components/player/PlayerAnchorMenus.ets');
assert.match(menus, /export struct PlayerSubtitleMenu/);
assert.match(menus, /export struct PlayerAudioMenu/);
assert.match(menus, /关闭字幕/);
assert.match(menus, /Scroll\(\)/);
assert.match(player, /AVPlayer 暂不支持切换音轨/);
assert.match(player, /AVPlayer 暂不支持切换字幕/);
assert.doesNotMatch(`${model}\n${picker}`, /new Player\(|PlayerSurface|PlayerPage/);

// The Picker acquires one temporary URI and immediately forwards it. It never reads, copies, logs or persists it.
assert.match(picker, /new picker\.DocumentViewPicker\(abilityContext\)/);
assert.match(picker, /documentPicker\.select\(options\)/);
assert.match(picker, /await forward\(temporaryUri, fileNameOfUri\(temporaryUri\)\)/);
assert.doesNotMatch(`${picker}\n${model.replace("import type { AudioLanguagePreference, SubtitleLanguagePreference } from '../data/PreferencesModel.ts';", '')}`, /fileIo\.|copyFile|persistPermission|Preferences|JSON\.stringify|console\.|hilog\.|localStorage|preferences\./i);
assert.doesNotMatch(model, /readonly (?:temporary)?Uri: string|private .*Uri|this\.[A-Za-z]*Uri\s*=/i);
assert.doesNotMatch(`${model}\n${picker}`, /lastIndexOf\(['"]\.[^'"]+|\.split\(['"]\.[^'"]+/,
  'file extensions are not inspected as capability evidence');
assert.match(model, /source: TrackSource/);
assert.match(model, /capability: TrackCapability/);
assert.match(model, /language: TrackFact/);
assert.match(model, /codec: TrackFact/);
assert.match(model, /profile: TrackFact/);
assert.match(model, /isDefault: boolean/);
assert.match(model, /isForced: boolean/);
assert.match(model, /isSelected: boolean/);
assert.match(model, /this\.snapshot\.generation === context\.generation/);
assert.match(model, /this\.snapshot\.sessionId === context\.sessionId/);
assert.doesNotMatch(model, /findIndex\(|tracks\s*\[\s*(?:index|i)\s*\]/i);
assert.match(menus, /仅 MPV 可用/, 'unverified subtitle capability must stay stated, not faked');

// No permission/dependency or P0/P1/P2/P3 source behavior changes.
assert.deepEqual(moduleProfile.module.requestPermissions.map((item) => item.name),
  ['ohos.permission.INTERNET', 'ohos.permission.GET_NETWORK_INFO', 'ohos.permission.FILE_ACCESS_PERSIST', 'ohos.permission.KEEP_BACKGROUND_RUNNING', 'ohos.permission.VIBRATE']);
assert.deepEqual(Object.keys(modulePackage.dependencies).sort(), ['@mpv-ohos/mpv-arkts', 'libxplayer_smb.so', 'libxplayer_torrent.so']);
assert.deepEqual(modulePackage.devDependencies, {});
assert.deepEqual(rootPackage.dependencies, {});
assert.deepEqual(Object.keys(rootPackage.devDependencies).sort(), ['@ohos/hvigor-ohos-plugin']);
assert.equal(rootPackage.devDependencies['@ohos/hvigor-ohos-plugin'], '6.26.4');
assert.match(docs, /待真机验收/);
assert.ok(/## P4：音轨和字幕[\s\S]*?真实 AVPlayer\/MPV 轨道发现[\s\S]*?待真机验收/.test(plan),
  'Plan.md distinguishes P4 code/build completion from real-device track discovery');

const protectedHashes = new Map([
  ['../entry/src/main/ets/diagnostics/PlaybackDiagnostics.ets', 'B5EBBFD37FF3E8184752745D0FFE55473B8EAAEA5D1B0AD7598800569A55B5A4'],
  ['../entry/src/main/ets/player/PlayerController.ets', '2EC9FDBCE08F926B1E6F490ADDA0E49F273A401F4884D9AF54129E7AFC9BBFB6'],
  ['../entry/src/main/ets/player/PlayerEngine.ets', '73CA64DEBDA8CA6D4ACB73862D5852B5E675C527A71904788F5F3A0B79E12C00'],
  ['../entry/src/main/ets/player/PlayerState.ets', '8969BC4599C2C587BBAD06E38FAB3BCBB717A6741C7B143A7B63DA6545314CEE'],
  ['../entry/src/main/ets/media/HomeMediaRepository.ets', 'AFF7A35FDD9170AAB8CB05582A77657138E4FA08CE16E11B59D04FAB23DE37A5'],
  ['../entry/src/main/ets/media/MediaItem.ets', 'E26F029DFAA064AF244D50CD5FBDF3F87BEC3CD8CDC82903B12D1F84192881D2'],
  ['../entry/src/main/ets/media/DocumentPickerAdapter.ets', '03136BA9AB7C54814C57C19002091C209CC33CDF33ECB4E359C7343EB02FEF76'],
  ['../entry/src/main/ets/media/OpenedMediaSource.ets', 'AC3F292591D738DABFF0840B3DCC6E786A3CCE618B730D06FD84773E83FFCA68'],
  ['../entry/src/main/ets/media/OpenedMediaSourceContract.ets', '99CAB798B2B92C52308AC5C78D080F40DF67B75D702CCE540F98B061A631B5BE'],
  ['../entry/src/main/ets/data/ContinueWatchingModel.ts', '64228CB38037423FD688C4995E649933156163BFD4FA78B74CF2F72D79A8C003'],
  ['../entry/src/main/ets/player/PlayerControlsModel.ts', 'FBE2A61385594EE1060B291F65DA2EDCC98B645D7AD48047687D479BCB2B02F7'],
  ['../entry/src/main/module.json5', '907C1BB1916BA72AC125DD1F4F85C2BED8B97ABF39F5B5D0F8A9FD13319476F0'],
  ['../entry/build-profile.json5', '4358DA2D681B0B8957856A5EE25C252FF96A382A1BCB1FCB688C402E2055B597'],
  ['../build-profile.example.json5', '00443DE569B172478CF9C5E00678EA221875070AA1E6393446334385C849CF74'],
  ['../oh-package.json5', '9C21CB8469812C4D5B1238E309E8996FC7F393CF52C19AFB1E558F6A83F719DE'],
  ['../entry/oh-package.json5', '44124D795F523B1B981B3543C541859F0E4048AB9FE9856229B2232058C6E228']
]);
for (const [path, expected] of protectedHashes) {
  assert.equal(sha256(read(path)), expected, `protected file changed: ${path}`);
}

process.stdout.write('P4 track/subtitle state, command, generation, Picker privacy, route and protection checks passed.\n');


