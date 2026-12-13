/** Pure track/subtitle contracts and state transitions; no playback APIs. */

import { recordDiagnostic } from '../diagnostics/DiagnosticLogModel.ts';
import type { AudioLanguagePreference, SubtitleLanguagePreference } from '../data/PreferencesModel.ts';

export type TrackKind = 'audio' | 'subtitle';
export type TrackSource = 'embedded' | 'external';
export type TrackCapability = 'available' | 'unavailable' | 'unknown' | 'preview-only';
export type TrackFact = { readonly status: 'known'; readonly value: string } |
  { readonly status: 'unknown' };

export interface TrackDescriptor {
  readonly id: string;
  readonly kind: TrackKind;
  readonly displayLabel: string;
  /** Original file name of an external track; displayLabel is the formatted label. */
  readonly fileName?: string;
  readonly language: TrackFact;
  readonly codec: TrackFact;
  readonly profile: TrackFact;
  readonly isDefault: boolean;
  readonly isForced: boolean;
  readonly isSelected: boolean;
  readonly source: TrackSource;
  readonly capability: TrackCapability;
}

const CHINESE: RegExp = /(^|[^a-z0-9])(zh|chi|zho)(?![a-z0-9])|中文|chinese/i;
const CHINESE_AUDIO: RegExp = /(^|[^a-z0-9])(zh|chi|zho|cmn|yue)(?![a-z0-9])|中文|国语|國語|普通话|普通話|粤语|粵語|汉语|漢語|chinese|mandarin|cantonese/i;
const JAPANESE: RegExp = /(^|[^a-z0-9])(ja|jpn)(?![a-z0-9])|日|japanese/i;
const ENGLISH: RegExp = /(^|[^a-z0-9])(en|eng)(?![a-z0-9])|英|english/i;
// Bound short codes so format names and arbitrary words cannot match them by substring.
const SIMPLIFIED: RegExp = /(^|[^a-z0-9])(zh[-_](hans|cn)|chs|sc|gb)(?![a-z0-9])|简体|簡體|简中|簡中|简日|簡日|简英|簡英|simplified/i;
const TRADITIONAL: RegExp = /(^|[^a-z0-9])(zh[-_](hant|tw|hk)|cht|tc|big5)(?![a-z0-9])|繁体|繁體|繁中|繁日|繁英|traditional/i;

function preferredTrack(tracks: ReadonlyArray<TrackDescriptor>, kind: TrackKind,
  pattern: RegExp, exclude?: RegExp): string | undefined {
  let first: string | undefined = undefined;
  for (const track of tracks) {
    if (track.kind !== kind || (kind === 'subtitle' && track.source !== 'embedded')) continue;
    const facts: string = (track.language.status === 'known' ? track.language.value : '') + ' ' + track.displayLabel;
    if (!pattern.test(facts) || exclude?.test(facts) === true) continue;
    if (track.isDefault) return track.id;
    if (first === undefined) first = track.id;
  }
  return first;
}

/** First level that matches wins; empty ('default') slots are skipped and a repeated language only counts once. */
export function pickPreferredAudioTrack(tracks: ReadonlyArray<TrackDescriptor>,
  priority: ReadonlyArray<AudioLanguagePreference> | undefined): string | undefined {
  for (const pref of priority ?? []) {
    if (pref === 'default') continue;
    const id: string | undefined = preferredTrack(tracks, 'audio', pref === 'zh' ? CHINESE_AUDIO : pref === 'ja' ? JAPANESE : ENGLISH);
    if (id !== undefined) return id;
  }
  return undefined;
}

/** Like audio, but 'off' as the first remaining level turns subtitles off (null) and ends the search. */
export function pickPreferredSubtitleTrack(tracks: ReadonlyArray<TrackDescriptor>,
  priority: ReadonlyArray<SubtitleLanguagePreference> | undefined): string | null | undefined {
  for (const pref of priority ?? []) {
    if (pref === 'default') continue;
    if (pref === 'off') return null;
    const simplified: boolean = pref === 'zh-hans';
    const id: string | undefined = pref === 'en' ? preferredTrack(tracks, 'subtitle', ENGLISH) :
      pref === 'ja' ? preferredTrack(tracks, 'subtitle', JAPANESE) :
      preferredTrack(tracks, 'subtitle', simplified ? SIMPLIFIED : TRADITIONAL) ??
        preferredTrack(tracks, 'subtitle', CHINESE, simplified ? TRADITIONAL : SIMPLIFIED);
    if (id !== undefined) return id;
  }
  return undefined;
}

export type TrackListStatus = 'loading' | 'available' | 'empty' | 'error' | 'unavailable' | 'permission-required';

export interface TrackListState {
  readonly status: TrackListStatus;
  readonly tracks: ReadonlyArray<TrackDescriptor>;
  readonly message: string;
}

export type TrackSelectionStatus = 'unknown' | 'reported' | 'applied' | 'preview-only';
export type TrackCommandStatus = 'idle' | 'pending' | 'applied' | 'preview-only' | 'error';
export type ExternalSubtitleStatus = 'idle' | 'picker-open' | 'permission-required' |
  'command-accepted' | 'unavailable' | 'error';

export interface TrackSubtitleSnapshot {
  readonly sessionId: string | undefined;
  readonly generation: number;
  readonly engineId: string | undefined;
  readonly audio: TrackListState;
  readonly subtitles: TrackListState;
  /** undefined means not discovered; null means subtitles are explicitly off. */
  readonly selectedAudioTrackId: string | undefined;
  readonly audioSelectionStatus: TrackSelectionStatus;
  readonly selectedSubtitleTrackId: string | null | undefined;
  readonly subtitleSelectionStatus: TrackSelectionStatus;
  readonly subtitleDelayMs: number;
  readonly subtitleScalePercent: number;
  readonly commandStatus: TrackCommandStatus;
  readonly commandMessage: string;
  readonly externalSubtitleStatus: ExternalSubtitleStatus;
  readonly externalSubtitleMessage: string;
  readonly subtitleRenderStatus: 'unknown' | 'waiting-device-test';
  readonly developmentPreview: boolean;
}

export interface TrackSubtitleCommandContext {
  readonly sessionId: string;
  readonly generation: number;
  readonly engineId: string | undefined;
}

export type TrackSubtitleCommandResult =
  | { readonly status: 'applied' }
  | { readonly status: 'preview-only' }
  | { readonly status: 'failed' };

/** Engine-neutral command port. IDs are opaque stable IDs, never list indexes. */
export interface TrackSubtitleCommandPort {
  selectAudioTrack(context: TrackSubtitleCommandContext, trackId: string): Promise<TrackSubtitleCommandResult>;
  setSubtitleTrack(context: TrackSubtitleCommandContext, trackId: string | null): Promise<TrackSubtitleCommandResult>;
  requestAddExternalSubtitle(context: TrackSubtitleCommandContext, temporaryUri: string, fileName?: string): Promise<TrackSubtitleCommandResult>;
  setSubtitleDelay(context: TrackSubtitleCommandContext, delayMs: number): Promise<TrackSubtitleCommandResult>;
  setSubtitleScale(context: TrackSubtitleCommandContext, scalePercent: number): Promise<TrackSubtitleCommandResult>;
}

/** The picker forwards its URI only to the supplied callback and then drops it. */
export type SubtitlePickerOutcome = 'cancelled' | 'forwarded' | 'unavailable' | 'error';

export interface TemporarySubtitlePicker {
  pickAndForward(context: object, forward: (temporaryUri: string, fileName: string) => Promise<void>): Promise<SubtitlePickerOutcome>;
}

export const SUBTITLE_DELAY_MIN_MS: number = -5000;
export const SUBTITLE_DELAY_MAX_MS: number = 5000;
export const SUBTITLE_DELAY_STEP_MS: number = 250;
export const SUBTITLE_SCALE_MIN_PERCENT: number = 75;
export const SUBTITLE_SCALE_MAX_PERCENT: number = 150;
export const SUBTITLE_SCALE_STEP_PERCENT: number = 5;

function emptyTrackList(status: TrackListStatus, message: string): TrackListState {
  return { status, tracks: [], message };
}

function initialSnapshot(): TrackSubtitleSnapshot {
  return {
    sessionId: undefined,
    generation: 0,
    engineId: undefined,
    audio: emptyTrackList('loading', '等待轨道会话。'),
    subtitles: emptyTrackList('loading', '等待轨道会话。'),
    selectedAudioTrackId: undefined,
    audioSelectionStatus: 'unknown',
    selectedSubtitleTrackId: undefined,
    subtitleSelectionStatus: 'unknown',
    subtitleDelayMs: 0,
    subtitleScalePercent: 100,
    commandStatus: 'idle',
    commandMessage: '',
    externalSubtitleStatus: 'idle',
    externalSubtitleMessage: '尚未选择外挂字幕。',
    subtitleRenderStatus: 'unknown',
    developmentPreview: false
  };
}

function selectedTrackId(tracks: ReadonlyArray<TrackDescriptor>): string | undefined {
  const selected: TrackDescriptor[] = tracks.filter((track: TrackDescriptor): boolean => track.isSelected);
  return selected.length === 1 ? selected[0].id : undefined;
}

function validTrackList(tracks: ReadonlyArray<TrackDescriptor>, kind: TrackKind): boolean {
  const ids: Set<string> = new Set<string>();
  let selectedCount: number = 0;
  for (const track of tracks) {
    if (track.id.length === 0 || track.kind !== kind || track.displayLabel.length === 0 || ids.has(track.id)) return false;
    ids.add(track.id);
    if (track.isSelected) selectedCount += 1;
  }
  return selectedCount <= 1;
}

function cloneTrack(track: TrackDescriptor): TrackDescriptor {
  return {
    id: track.id,
    kind: track.kind,
    displayLabel: track.displayLabel,
    fileName: track.fileName,
    language: track.language,
    codec: track.codec,
    profile: track.profile,
    isDefault: track.isDefault,
    isForced: track.isForced,
    isSelected: track.isSelected,
    source: track.source,
    capability: track.capability
  };
}

/**
 * Presenter owns only ephemeral view state. It does not discover media,
 * construct an engine, store a picker URI, or infer capability from a suffix.
 */
export class TrackSubtitlePresenter {
  private readonly commandPort: TrackSubtitleCommandPort;
  private snapshot: TrackSubtitleSnapshot = initialSnapshot();
  private subscribers: Array<(snapshot: TrackSubtitleSnapshot) => void> = [];

  constructor(commandPort: TrackSubtitleCommandPort) {
    this.commandPort = commandPort;
  }

  getSnapshot(): TrackSubtitleSnapshot {
    return this.snapshot;
  }

  subscribe(listener: (snapshot: TrackSubtitleSnapshot) => void): () => void {
    this.subscribers.push(listener);
    listener(this.snapshot);
    return (): void => {
      const index: number = this.subscribers.indexOf(listener);
      if (index >= 0) this.subscribers.splice(index, 1);
    };
  }

  dispose(): void {
    this.subscribers = [];
  }

  /** New media always clears every old track, selection, delay, and style. */
  beginMediaSession(sessionId: string, engineId: string | undefined, developmentPreview: boolean = false): number {
    const generation: number = this.snapshot.generation + 1;
    this.publish({
      sessionId,
      generation,
      engineId,
      audio: emptyTrackList('loading', '正在等待当前媒体的音轨发现。'),
      subtitles: emptyTrackList('loading', '正在等待当前媒体的字幕轨发现。'),
      selectedAudioTrackId: undefined,
      audioSelectionStatus: 'unknown',
      selectedSubtitleTrackId: undefined,
      subtitleSelectionStatus: 'unknown',
      subtitleDelayMs: 0,
      subtitleScalePercent: 100,
      commandStatus: 'idle',
      commandMessage: '',
      externalSubtitleStatus: 'idle',
      externalSubtitleMessage: '尚未选择外挂字幕。',
      subtitleRenderStatus: 'unknown',
      developmentPreview
    });
    recordDiagnostic({ level: 'debug', category: 'track', eventCode: 'TRACK_RESULT',
      engine: engineId === 'mpv' ? 'mpv' : engineId === 'avplayer' ? 'avplayer' : undefined,
      controllerGeneration: generation, state: 'ready' });
    return generation;
  }

  /** A new engine invalidates all prior IDs until that engine rediscovers tracks. */
  onEngineChanged(engineId: string): number {
    const sessionId: string = this.snapshot.sessionId ?? `track-session-${this.snapshot.generation + 1}`;
    const generation: number = this.snapshot.generation + 1;
    this.publish({
      sessionId,
      generation,
      engineId,
      audio: emptyTrackList('loading', '引擎已改变，等待重新发现音轨。'),
      subtitles: emptyTrackList('loading', '引擎已改变，等待重新发现字幕轨。'),
      selectedAudioTrackId: undefined,
      audioSelectionStatus: 'unknown',
      selectedSubtitleTrackId: undefined,
      subtitleSelectionStatus: 'unknown',
      subtitleDelayMs: 0,
      subtitleScalePercent: 100,
      commandStatus: 'idle',
      commandMessage: '',
      externalSubtitleStatus: 'idle',
      externalSubtitleMessage: '引擎切换后需重新选择外挂字幕。',
      subtitleRenderStatus: 'unknown',
      developmentPreview: this.snapshot.developmentPreview
    });
    return generation;
  }

  getCommandContext(): TrackSubtitleCommandContext | undefined {
    if (this.snapshot.sessionId === undefined) return undefined;
    return {
      sessionId: this.snapshot.sessionId,
      generation: this.snapshot.generation,
      engineId: this.snapshot.engineId
    };
  }

  /** Apply discovery only for the exact session/generation that requested it. */
  applyDiscoveredTracks(context: TrackSubtitleCommandContext, audioTracks: ReadonlyArray<TrackDescriptor>,
    subtitleTracks: ReadonlyArray<TrackDescriptor>): boolean {
    if (!this.isCurrent(context)) return false;
    if (!validTrackList(audioTracks, 'audio') || !validTrackList(subtitleTracks, 'subtitle')) {
      this.publish({
        audio: emptyTrackList('error', '轨道数据含重复 ID 或多个已选项目，已停止应用此批数据。'),
        subtitles: emptyTrackList('error', '轨道数据含重复 ID 或多个已选项目，已停止应用此批数据。'),
        selectedAudioTrackId: undefined,
        audioSelectionStatus: 'unknown',
        selectedSubtitleTrackId: undefined,
        subtitleSelectionStatus: 'unknown'
      });
      return false;
    }

    const audio: TrackDescriptor[] = audioTracks.map((track: TrackDescriptor): TrackDescriptor => cloneTrack(track));
    const subtitles: TrackDescriptor[] = subtitleTracks.map((track: TrackDescriptor): TrackDescriptor => cloneTrack(track));
    const audioId: string | undefined = selectedTrackId(audio);
    const subtitleId: string | undefined = selectedTrackId(subtitles);
    this.publish({
      audio: audio.length > 0 ? { status: 'available', tracks: audio, message: '轨道信息由当前数据源报告。' } :
        emptyTrackList('empty', '当前会话没有已发现音轨。'),
      subtitles: subtitles.length > 0 ? { status: 'available', tracks: subtitles, message: '轨道信息由当前数据源报告。' } :
        emptyTrackList('empty', '当前会话没有已发现字幕轨。'),
      selectedAudioTrackId: audioId,
      audioSelectionStatus: audioId === undefined ? 'unknown' : 'reported',
      selectedSubtitleTrackId: subtitleId === undefined ? null : subtitleId,
      subtitleSelectionStatus: 'reported',
      commandStatus: this.snapshot.commandStatus === 'pending' ? 'pending' : 'idle',
      commandMessage: this.snapshot.commandStatus === 'pending' ? this.snapshot.commandMessage : '',
      developmentPreview: false
    });
    return true;
  }

  setTrackListStatus(kind: TrackKind, status: TrackListStatus, message: string,
    context: TrackSubtitleCommandContext): boolean {
    if (!this.isCurrent(context)) return false;
    const list: TrackListState = emptyTrackList(status, message);
    if (kind === 'audio') {
      this.publish({ audio: list, selectedAudioTrackId: undefined, audioSelectionStatus: 'unknown' });
    } else {
      this.publish({ subtitles: list, selectedSubtitleTrackId: undefined, subtitleSelectionStatus: 'unknown' });
    }
    return true;
  }

  async selectAudioTrack(trackId: string): Promise<void> {
    recordDiagnostic({ level: 'debug', category: 'track', eventCode: 'TRACK_COMMAND', state: 'pending' });
    if (this.snapshot.commandStatus === 'pending') return;
    const track: TrackDescriptor | undefined = this.snapshot.audio.tracks.find((item: TrackDescriptor): boolean => item.id === trackId);
    if (track === undefined || !this.canCommand(track.capability)) {
      this.publishCommandUnavailable('该音轨当前不可操作；保留现有选择。');
      return;
    }
    const context: TrackSubtitleCommandContext | undefined = this.getCommandContext();
    if (context === undefined) {
      this.publishCommandUnavailable('轨道会话尚未建立；保留现有选择。');
      return;
    }
    await this.execute(context, (): Promise<TrackSubtitleCommandResult> =>
      this.commandPort.selectAudioTrack(context, track.id), (status: 'applied' | 'preview-only'): void => {
      const tracks: TrackDescriptor[] = this.snapshot.audio.tracks.map((item: TrackDescriptor): TrackDescriptor => ({
        ...item,
        isSelected: item.id === track.id
      }));
      this.publish({
        audio: { status: 'available', tracks, message: this.snapshot.audio.message },
        selectedAudioTrackId: track.id,
        audioSelectionStatus: status,
        commandMessage: this.receiptMessage(status)
      });
    });
  }

  async selectSubtitleTrack(trackId: string | null): Promise<void> {
    recordDiagnostic({ level: 'debug', category: 'subtitle', eventCode: 'SUBTITLE_COMMAND', state: 'pending' });
    if (this.snapshot.commandStatus === 'pending') return;
    const track: TrackDescriptor | undefined = trackId === null ? undefined :
      this.snapshot.subtitles.tracks.find((item: TrackDescriptor): boolean => item.id === trackId);
    if (trackId !== null && (track === undefined || !this.canCommand(track.capability))) {
      this.publishCommandUnavailable('该字幕轨当前不可操作；保留现有选择。');
      return;
    }
    const context: TrackSubtitleCommandContext | undefined = this.getCommandContext();
    if (context === undefined) {
      this.publishCommandUnavailable('轨道会话尚未建立；保留现有选择。');
      return;
    }
    await this.execute(context, (): Promise<TrackSubtitleCommandResult> =>
      this.commandPort.setSubtitleTrack(context, trackId),
      (status: 'applied' | 'preview-only'): void => {
        const tracks: TrackDescriptor[] = this.snapshot.subtitles.tracks.map((item: TrackDescriptor): TrackDescriptor => ({
          ...item,
          isSelected: item.id === trackId
        }));
        this.publish({
          subtitles: {
            status: tracks.length > 0 ? 'available' : this.snapshot.subtitles.status,
            tracks,
            message: this.snapshot.subtitles.message
          },
          selectedSubtitleTrackId: trackId,
          subtitleSelectionStatus: status,
          commandMessage: this.receiptMessage(status)
        });
      });
  }

  async adjustSubtitleDelay(deltaMs: number): Promise<void> {
    if (!Number.isFinite(deltaMs)) {
      this.publishCommandUnavailable('字幕延迟步进无效；保留当前值。');
      return;
    }
    const target: number = this.clampDelay(this.snapshot.subtitleDelayMs + deltaMs);
    await this.applyNumericCommand(
      target,
      this.commandPort.setSubtitleDelay.bind(this.commandPort),
      (value: number): void => this.publish({ subtitleDelayMs: value })
    );
  }

  async resetSubtitleDelay(): Promise<void> {
    await this.applyNumericCommand(
      0,
      this.commandPort.setSubtitleDelay.bind(this.commandPort),
      (value: number): void => this.publish({ subtitleDelayMs: value })
    );
  }

  async adjustSubtitleScale(deltaPercent: number): Promise<void> {
    if (!Number.isFinite(deltaPercent)) {
      this.publishCommandUnavailable('字幕缩放步进无效；保留当前值。');
      return;
    }
    const target: number = this.clampScale(this.snapshot.subtitleScalePercent + deltaPercent);
    await this.applyNumericCommand(
      target,
      this.commandPort.setSubtitleScale.bind(this.commandPort),
      (value: number): void => this.publish({ subtitleScalePercent: value })
    );
  }

  async requestAddExternalSubtitle(picker: TemporarySubtitlePicker, context: object): Promise<void> {
    recordDiagnostic({ level: 'debug', category: 'subtitle', eventCode: 'SUBTITLE_COMMAND', state: 'pending' });
    if (this.snapshot.commandStatus === 'pending') return;
    const commandContext: TrackSubtitleCommandContext | undefined = this.getCommandContext();
    if (commandContext === undefined) {
      this.publish({ externalSubtitleStatus: 'unavailable', externalSubtitleMessage: '轨道会话尚未建立。' });
      return;
    }
    this.publish({
      externalSubtitleStatus: 'picker-open',
      externalSubtitleMessage: '等待系统选择器授权；不会读取、复制或保存所选字幕。',
      commandStatus: 'pending',
      commandMessage: '正在等待系统选择器。'
    });

    let outcome: SubtitlePickerOutcome = 'error';
    try {
      outcome = await picker.pickAndForward(context, async (temporaryUri: string, fileName: string): Promise<void> => {
        if (!this.isCurrent(commandContext)) return;
        await this.execute(commandContext, (): Promise<TrackSubtitleCommandResult> =>
          this.commandPort.requestAddExternalSubtitle(commandContext, temporaryUri, fileName),
          (status: 'applied' | 'preview-only'): void => {
            if (status === 'preview-only') {
              this.publish({
                externalSubtitleStatus: 'permission-required',
                externalSubtitleMessage: '开发预览：临时授权 URI 仅交给命令端口且未保存；可访问性、加载与渲染待真机验证。'
              });
            } else {
              this.publish({
                externalSubtitleStatus: 'command-accepted',
                externalSubtitleMessage: '命令端口已接收请求；URI 授权与字幕渲染仍待真机验证。'
              });
            }
          });
        if (this.isCurrent(commandContext) && this.snapshot.commandStatus === 'error') {
          this.publish({
            externalSubtitleStatus: 'error',
            externalSubtitleMessage: '外挂字幕命令失败；URI 未保存，既有选择保持不变。'
          });
        }
      });
    } catch (_) {
      outcome = 'error';
    }

    if (!this.isCurrent(commandContext)) return;
    recordDiagnostic({ level: outcome === 'error' ? 'warn' : 'debug', category: 'subtitle',
      eventCode: 'SUBTITLE_RESULT', state: outcome === 'forwarded' ? 'success' : outcome === 'cancelled' ? 'cancelled' : 'error',
      controllerGeneration: commandContext.generation });
    if (outcome === 'cancelled') {
      this.publish({
        externalSubtitleStatus: 'idle',
        externalSubtitleMessage: '选择已取消；没有添加字幕。',
        commandStatus: 'idle',
        commandMessage: ''
      });
    } else if (outcome === 'unavailable') {
      this.publish({
        externalSubtitleStatus: 'unavailable',
        externalSubtitleMessage: '系统文件选择器当前不可用。',
        commandStatus: 'idle',
        commandMessage: ''
      });
    } else if (outcome === 'error') {
      this.publish({
        externalSubtitleStatus: 'error',
        externalSubtitleMessage: '未能完成字幕选择或命令请求；没有保存所选 URI。',
        commandStatus: 'error',
        commandMessage: '外挂字幕请求失败；既有选择保持不变。'
      });
    }
  }

  markPickerUnavailable(): void {
    this.publish({ externalSubtitleStatus: 'unavailable', externalSubtitleMessage: '当前页面上下文不可用，无法打开系统选择器。' });
  }

  private async applyNumericCommand(target: number,
    invoke: (context: TrackSubtitleCommandContext, value: number) => Promise<TrackSubtitleCommandResult>,
    commit: (value: number) => void): Promise<void> {
    const context: TrackSubtitleCommandContext | undefined = this.getCommandContext();
    if (context === undefined) {
      this.publishCommandUnavailable('轨道会话尚未建立；保留当前值。');
      return;
    }
    if (this.snapshot.commandStatus === 'pending') {
      return;
    }
    await this.execute(context, (): Promise<TrackSubtitleCommandResult> => invoke(context, target), (status: 'applied' | 'preview-only'): void => {
      commit(target);
      this.publish({ commandMessage: this.receiptMessage(status) });
    });
  }

  private async execute(context: TrackSubtitleCommandContext, operation: () => Promise<TrackSubtitleCommandResult>,
    onAccepted: (status: 'applied' | 'preview-only') => void): Promise<void> {
    this.publish({ commandStatus: 'pending', commandMessage: '正在请求命令端口。' });
    let result: TrackSubtitleCommandResult;
    try {
      result = await operation();
    } catch (_) {
      result = { status: 'failed' };
    }
    if (!this.isCurrent(context)) return;
    if (result.status === 'failed') {
      recordDiagnostic({ level: 'warn', category: 'track', eventCode: 'TRACK_RESULT', state: 'error',
        controllerGeneration: context.generation });
      this.publish({ commandStatus: 'error', commandMessage: '命令失败；当前轨道或数值保持不变。' });
      return;
    }
    recordDiagnostic({ level: 'debug', category: 'track', eventCode: 'TRACK_RESULT', state: 'success',
      controllerGeneration: context.generation });
    onAccepted(result.status);
    this.publish({ commandStatus: result.status });
  }

  private canCommand(capability: TrackCapability): boolean {
    return capability === 'available' || capability === 'preview-only';
  }

  private receiptMessage(status: 'applied' | 'preview-only'): string {
    return status === 'preview-only' ? '开发预览：仅更新面板状态，未调用真实播放器。' :
      '命令已发送；实际轨道与字幕效果仍待真机确认。';
  }

  private publishCommandUnavailable(message: string): void {
    this.publish({ commandStatus: 'error', commandMessage: message });
  }

  private clampDelay(value: number): number {
    return Math.max(SUBTITLE_DELAY_MIN_MS, Math.min(SUBTITLE_DELAY_MAX_MS, value));
  }

  private clampScale(value: number): number {
    return Math.max(SUBTITLE_SCALE_MIN_PERCENT, Math.min(SUBTITLE_SCALE_MAX_PERCENT, value));
  }

  private isCurrent(context: TrackSubtitleCommandContext): boolean {
    return this.snapshot.sessionId === context.sessionId && this.snapshot.generation === context.generation &&
      this.snapshot.engineId === context.engineId;
  }

  private publish(patch: Partial<TrackSubtitleSnapshot>): void {
    this.snapshot = { ...this.snapshot, ...patch };
    for (const listener of this.subscribers.slice()) {
      try {
        listener(this.snapshot);
      } catch (_) {
        // View observers cannot break command state transitions.
      }
    }
  }
}

/** No real engine calls: this port makes the preview boundary explicit. */
export class PreviewTrackSubtitleCommandPort implements TrackSubtitleCommandPort {
  async selectAudioTrack(_context: TrackSubtitleCommandContext, _trackId: string): Promise<TrackSubtitleCommandResult> {
    return { status: 'preview-only' };
  }

  async setSubtitleTrack(_context: TrackSubtitleCommandContext, _trackId: string | null): Promise<TrackSubtitleCommandResult> {
    return { status: 'preview-only' };
  }

  async requestAddExternalSubtitle(_context: TrackSubtitleCommandContext,
    _temporaryUri: string): Promise<TrackSubtitleCommandResult> {
    return { status: 'preview-only' };
  }

  async setSubtitleDelay(_context: TrackSubtitleCommandContext, _delayMs: number): Promise<TrackSubtitleCommandResult> {
    return { status: 'preview-only' };
  }

  async setSubtitleScale(_context: TrackSubtitleCommandContext,
    _scalePercent: number): Promise<TrackSubtitleCommandResult> {
    return { status: 'preview-only' };
  }
}
