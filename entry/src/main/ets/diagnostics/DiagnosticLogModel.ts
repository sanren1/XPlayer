/**
 * Pure, process-local diagnostic event model. No platform logger, persistence,
 * media identity, failure object, or arbitrary key/value payload belongs here.
 */

export const DIAGNOSTIC_BUFFER_CAPACITY: number = 128;

export type DiagnosticLevel = 'debug' | 'info' | 'warn' | 'error';
export type DiagnosticCategory =
  | 'app' | 'page' | 'picker' | 'surface' | 'controller' | 'engine'
  | 'fd' | 'track' | 'subtitle' | 'network' | 'window';
export type DiagnosticEventCode =
  | 'APP_START' | 'APP_STAGE_CREATE' | 'APP_STAGE_DESTROY'
  | 'PAGE_APPEAR' | 'PAGE_SHOW' | 'PAGE_HIDE' | 'PAGE_DISAPPEAR'
  | 'BACKGROUND_PLAYBACK_START' | 'BACKGROUND_PLAYBACK_STOP'
  | 'POSTER_AGGREGATION' | 'POSTER_AGG_WORKER' | 'POSTER_BATCH_APPLY' | 'POSTER_QUEUE_PEAK'
  | 'PICKER_REQUEST' | 'PICKER_RESULT' | 'PICKER_CANCEL' | 'PICKER_ERROR'
  | 'SURFACE_CREATE' | 'SURFACE_CHANGE' | 'SURFACE_DESTROY'
  | 'CONTROLLER_COMMAND' | 'CONTROLLER_STATE' | 'CONTROLLER_GENERATION' | 'CONTROLLER_ERROR'
  | 'CONTROLS_AUTO_HIDE' | 'HAPTIC_UNAVAILABLE' | 'WINDOW_INSETS_UPDATE' | 'WINDOW_STATUS' | 'WINDOW_ERROR'
  | 'ENGINE_OPEN' | 'ENGINE_READY' | 'ENGINE_EVENT' | 'ENGINE_ERROR' | 'ENGINE_RELEASE'
  | 'FD_OPEN' | 'FD_HANDOFF' | 'FD_CLOSE' | 'FD_ERROR'
  | 'TRACK_COMMAND' | 'TRACK_RESULT' | 'SUBTITLE_COMMAND' | 'SUBTITLE_RESULT'
  | 'NETWORK_REQUEST' | 'NETWORK_RESULT' | 'NETWORK_CLOSE' | 'NETWORK_ERROR' | 'NETWORK_PROXY' | 'CREDENTIAL_UNAVAILABLE' | 'MEDIA_PROBE_FAILED';
export type DiagnosticEngine = 'avplayer' | 'mpv';
export type DiagnosticProtocol = 'local' | 'webdav' | 'ftp' | 'smb' | 'jellyfin' | 'emby' | 'bt';
export type DiagnosticMeasurement = 'px' | 'vp';
export type DiagnosticReason = 'initial' | 'avoid-area-change' | 'home-state' | 'player-state' |
  'mpv-ready' | 'mpv-open-submitted' | 'mpv-start-file' | 'mpv-end-file-not-ready' |
  'mpv-end-file-no-surface' | 'mpv-end-file-open-unsubmitted' | 'mpv-end-file-after-open' |
  'smb-auth-failed' | 'smb-unreachable' | 'smb-share-not-found' | 'smb-not-found' | 'smb-other' |
  'disc-ws-bind' | 'disc-ws-member' | 'disc-ws-send' | 'disc-ws-recv' | 'disc-mdns-found' | 'disc-mdns-resolve' |
  'disc-nb-bind' | 'disc-nb-send' | 'disc-nb-recv' | 'disc-summary' | 'display-fps' |
  'timeout' | 'dns' | 'tls' | 'http' | 'vod-sniff' | 'vod-sniff-mute';
export type DiagnosticState =
  | 'idle' | 'opening' | 'ready' | 'playing' | 'paused' | 'buffering'
  | 'stopped' | 'ended' | 'error' | 'released' | 'pending' | 'success' | 'cancelled';

export interface DiagnosticEvent {
  readonly timestampMs: number;
  readonly level: DiagnosticLevel;
  readonly category: DiagnosticCategory;
  readonly eventCode: DiagnosticEventCode;
  readonly correlationId: string;
  readonly sessionId: string;
  readonly controllerGeneration?: number;
  readonly engine?: DiagnosticEngine;
  readonly protocol?: DiagnosticProtocol;
  readonly state?: DiagnosticState;
  readonly platformCode?: number;
  readonly quantity?: number;
  readonly secondaryQuantity?: number;
  readonly measurement?: DiagnosticMeasurement;
  readonly reasonCode?: DiagnosticReason;
}

/** The input intentionally has no free-form payload or map. */
export interface DiagnosticEventInput {
  readonly level: DiagnosticLevel;
  readonly category: DiagnosticCategory;
  readonly eventCode: DiagnosticEventCode;
  readonly controllerGeneration?: number;
  readonly engine?: DiagnosticEngine;
  readonly protocol?: DiagnosticProtocol;
  readonly state?: DiagnosticState;
  readonly platformCode?: number;
  readonly quantity?: number;
  readonly secondaryQuantity?: number;
  readonly measurement?: DiagnosticMeasurement;
  readonly reasonCode?: DiagnosticReason;
}

export type DiagnosticWriter = (event: DiagnosticEvent) => void;

let ring: Array<DiagnosticEvent | undefined> = new Array<DiagnosticEvent | undefined>(DIAGNOSTIC_BUFFER_CAPACITY);
let nextIndex: number = 0;
let eventCount: number = 0;
let idCounter: number = 0;
let sessionId: string = '';
let correlationId: string = '';
let writer: DiagnosticWriter | undefined = undefined;

function nextId(prefix: string): string {
  idCounter += 1;
  return `${prefix}${idCounter.toString(36)}`;
}

function ensureIds(): void {
  if (sessionId.length === 0) sessionId = nextId('s');
  if (correlationId.length === 0) correlationId = nextId('c');
}

function safeNumber(value: number | undefined): number | undefined {
  return value !== undefined && Number.isFinite(value) && Number.isSafeInteger(value) ? value : undefined;
}

export function beginDiagnosticSession(): void {
  sessionId = nextId('s');
  correlationId = nextId('c');
}

export function beginDiagnosticCorrelation(): void {
  ensureIds();
  correlationId = nextId('c');
}

export function currentDiagnosticCorrelationId(): string {
  ensureIds();
  return correlationId;
}

export function recordDiagnostic(input: DiagnosticEventInput): void {
  ensureIds();
  const event: DiagnosticEvent = {
    timestampMs: Date.now(),
    level: input.level,
    category: input.category,
    eventCode: input.eventCode,
    correlationId,
    sessionId,
    controllerGeneration: safeNumber(input.controllerGeneration),
    engine: input.engine,
    protocol: input.protocol,
    state: input.state,
    platformCode: safeNumber(input.platformCode),
    quantity: safeNumber(input.quantity),
    secondaryQuantity: safeNumber(input.secondaryQuantity),
    measurement: input.measurement,
    reasonCode: input.reasonCode
  };
  ring[nextIndex] = event;
  nextIndex = (nextIndex + 1) % DIAGNOSTIC_BUFFER_CAPACITY;
  eventCount = Math.min(eventCount + 1, DIAGNOSTIC_BUFFER_CAPACITY);
  const currentWriter: DiagnosticWriter | undefined = writer;
  if (currentWriter !== undefined) {
    try {
      currentWriter(event);
    } catch (_) {
      // Diagnostics must never alter playback or picker behavior.
    }
  }
}

export function recentDiagnosticEvents(): Array<DiagnosticEvent> {
  const events: Array<DiagnosticEvent> = [];
  const firstIndex: number = (nextIndex - eventCount + DIAGNOSTIC_BUFFER_CAPACITY) % DIAGNOSTIC_BUFFER_CAPACITY;
  for (let offset: number = 0; offset < eventCount; offset += 1) {
    const event: DiagnosticEvent | undefined = ring[(firstIndex + offset) % DIAGNOSTIC_BUFFER_CAPACITY];
    if (event !== undefined) events.push(event);
  }
  return events;
}

export function clearDiagnosticEvents(): void {
  ring = new Array<DiagnosticEvent | undefined>(DIAGNOSTIC_BUFFER_CAPACITY);
  nextIndex = 0;
  eventCount = 0;
}

export function setDiagnosticWriter(nextWriter: DiagnosticWriter | undefined): void {
  writer = nextWriter;
}
