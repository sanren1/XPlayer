import { getServerProtocol, SavedServer } from '../data/ServerModel';
import { recordDiagnostic } from '../diagnostics/DiagnosticLog';
import type { DiagnosticProtocol } from '../diagnostics/DiagnosticLogModel';
import { MediaServerClient } from './MediaServerClient';
import type { MediaServerProgressPayload } from './MediaServerCore';
import type { MediaServerSyncContext } from './MediaServerPlaybackLease';

const HEARTBEAT_INTERVAL_MS: number = 15000;
const DEBOUNCE_DELAY_MS: number = 2000;

interface PendingProgressReport {
  readonly ctx: MediaServerSyncContext;
  readonly sessionKey: string;
  readonly positionMs: number;
  readonly paused: boolean;
}

function diagnosticProtocol(server: SavedServer): DiagnosticProtocol {
  return getServerProtocol(server) === 'emby' ? 'emby' : 'jellyfin';
}

function sessionKeyOf(ctx: MediaServerSyncContext): string {
  return `${ctx.server.id}|${ctx.itemId}|${ctx.mediaSourceId}|${ctx.playSessionId}`;
}

function clampPositionMs(positionMs: number): number {
  return Number.isFinite(positionMs) && positionMs > 0 ? Math.floor(positionMs) : 0;
}

function buildPayload(ctx: MediaServerSyncContext, positionMs: number, isPaused: boolean): MediaServerProgressPayload {
  return {
    itemId: ctx.itemId,
    mediaSourceId: ctx.mediaSourceId,
    playSessionId: ctx.playSessionId,
    playMethod: ctx.playMethod,
    positionMs: clampPositionMs(positionMs),
    isPaused,
    canSeek: true
  };
}

/** Non-blocking bidirectional progress reporter for Jellyfin/Emby sessions. */
export class MediaServerProgressSync {
  private readonly client: MediaServerClient;
  private enabled: boolean = true;
  private started: boolean = false;
  private activeSessionKey: string = '';
  private activeCtx: MediaServerSyncContext | undefined = undefined;
  private lastReportAtMs: number = 0;
  private debounceTimerId: number | undefined = undefined;
  private pendingReport: PendingProgressReport | undefined = undefined;

  constructor(client?: MediaServerClient) {
    this.client = client ?? new MediaServerClient();
  }

  setEnabled(enabled: boolean): void {
    this.enabled = enabled;
    if (!enabled) {
      this.cancelDebounce();
    }
  }

  onPlaying(ctx: MediaServerSyncContext, positionMs: number): void {
    if (!this.enabled) return;
    const key: string = sessionKeyOf(ctx);
    if (this.started && this.activeSessionKey === key) return;
    this.cancelDebounce();
    this.started = true;
    this.activeSessionKey = key;
    this.activeCtx = ctx;
    this.lastReportAtMs = Date.now();
    const payload: MediaServerProgressPayload = buildPayload(ctx, positionMs, false);
    this.fireAndForget(ctx.server, (): Promise<void> => this.client.reportPlaying(ctx.server, ctx.token, payload));
  }

  onProgress(ctx: MediaServerSyncContext, positionMs: number, paused: boolean, immediate: boolean = false): void {
    if (!this.enabled) return;
    const key: string = sessionKeyOf(ctx);
    if (!this.started || this.activeSessionKey !== key) {
      if (!paused) {
        this.onPlaying(ctx, positionMs);
      }
      return;
    }
    this.activeCtx = ctx;
    if (immediate) {
      this.cancelDebounce();
      this.pendingReport = {
        ctx,
        sessionKey: key,
        positionMs: clampPositionMs(positionMs),
        paused
      };
      this.debounceTimerId = setTimeout((): void => {
        this.debounceTimerId = undefined;
        const pending: PendingProgressReport | undefined = this.pendingReport;
        this.pendingReport = undefined;
        if (!this.enabled || !this.started || pending === undefined || pending.sessionKey !== this.activeSessionKey) {
          return;
        }
        this.lastReportAtMs = Date.now();
        const payload: MediaServerProgressPayload = buildPayload(pending.ctx, pending.positionMs, pending.paused);
        this.fireAndForget(pending.ctx.server, (): Promise<void> =>
          this.client.reportProgress(pending.ctx.server, pending.ctx.token, payload));
      }, DEBOUNCE_DELAY_MS);
      return;
    }

    if (this.debounceTimerId !== undefined) return;
    const now: number = Date.now();
    if (now - this.lastReportAtMs < HEARTBEAT_INTERVAL_MS) return;
    this.lastReportAtMs = now;
    const payload: MediaServerProgressPayload = buildPayload(ctx, positionMs, paused);
    this.fireAndForget(ctx.server, (): Promise<void> => this.client.reportProgress(ctx.server, ctx.token, payload));
  }

  onStopped(ctx: MediaServerSyncContext | undefined, positionMs: number): void {
    this.cancelDebounce();
    const targetCtx: MediaServerSyncContext | undefined = ctx ?? this.activeCtx;
    const shouldReport: boolean = this.enabled && this.started && targetCtx !== undefined;
    this.started = false;
    this.activeSessionKey = '';
    this.activeCtx = undefined;
    this.lastReportAtMs = 0;
    if (!shouldReport || targetCtx === undefined) return;
    const payload: MediaServerProgressPayload = buildPayload(targetCtx, positionMs, true);
    this.fireAndForget(targetCtx.server, (): Promise<void> =>
      this.client.reportStopped(targetCtx.server, targetCtx.token, payload));
  }

  async markPlayed(ctx: MediaServerSyncContext): Promise<boolean> {
    if (!this.enabled) return false;
    try {
      await this.client.setPlayed(ctx.server, ctx.token, ctx.itemId, true);
      return true;
    } catch (_) {
      recordDiagnostic({
        level: 'warn',
        category: 'network',
        eventCode: 'NETWORK_ERROR',
        protocol: diagnosticProtocol(ctx.server),
        state: 'error'
      });
      return false;
    }
  }

  reset(): void {
    this.cancelDebounce();
    this.started = false;
    this.activeSessionKey = '';
    this.activeCtx = undefined;
    this.lastReportAtMs = 0;
  }

  private cancelDebounce(): void {
    if (this.debounceTimerId !== undefined) {
      clearTimeout(this.debounceTimerId);
      this.debounceTimerId = undefined;
    }
    this.pendingReport = undefined;
  }

  private fireAndForget(server: SavedServer, task: () => Promise<void>): void {
    void task().catch((): void => {
      recordDiagnostic({
        level: 'warn',
        category: 'network',
        eventCode: 'NETWORK_ERROR',
        protocol: diagnosticProtocol(server),
        state: 'error'
      });
    });
  }
}
