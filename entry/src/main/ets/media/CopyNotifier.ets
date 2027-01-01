import { common, wantAgent, WantAgent } from '@kit.AbilityKit';
import { notificationManager } from '@kit.NotificationKit';
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { commonEventManager } from '@kit.BasicServicesKit';
import type { NetworkCopyProgress } from './NetworkCopyManager';
import { RateMeter } from './CopyRate';
import {
  TransferNotificationView,
  TransferSourceKind,
  TransferSourceSnapshot,
  formatTransferNotification,
  formatTransferResultText
} from './TransferNotificationModel';

const NOTIFICATION_ID: number = 7001;
const BT_NOTIFICATION_ID: number = 7002;
const CANCEL_EVENT: string = 'dev.xplayer.ohos.COPY_CANCEL'; // app-internal: only the notification's WantAgent publishes it
const NOTIFY_INTERVAL_MS: number = 1000;
const RESULT_LIFETIME_MS: number = 5000;

/**
 * Single process-wide coordinator for transfer notifications and the single DATA_TRANSFER continuous task.
 * Names are shown to the user only, never logged or recorded to diagnostics.
 */
class TransferNotificationCoordinator {
  private static instance: TransferNotificationCoordinator | undefined = undefined;
  private readonly context: common.UIAbilityContext;
  private readonly sources: Map<TransferSourceKind, TransferSourceSnapshot> = new Map();
  private readonly cancelHandlers: Map<TransferSourceKind, () => void> = new Map();
  private readonly activeSources: Set<TransferSourceKind> = new Set();
  private readonly lastResults: Map<TransferSourceKind, string> = new Map();
  private subscriber: commonEventManager.CommonEventSubscriber | undefined = undefined;
  private action: WantAgent | undefined = undefined;
  private reopenAgent: WantAgent | undefined = undefined;
  private notificationReady: boolean = false;
  private normalProgressActive: boolean = false;
  private cleanedLegacyBtId: boolean = false;
  private lastPublishAt: number = 0;
  private lastFingerprint: string = '';
  private resultTimer: number = -1;
  private taskId: number | undefined = undefined;
  private continuousNotificationId: number | undefined = undefined;
  private continuousSlotType: notificationManager.SlotType | undefined = undefined;
  private continuousContentType: notificationManager.ContentType | undefined = undefined;
  private lifecycleTail: Promise<void> = Promise.resolve();

  private constructor(context: common.UIAbilityContext) {
    this.context = context;
  }

  static get(context: common.UIAbilityContext): TransferNotificationCoordinator {
    if (TransferNotificationCoordinator.instance === undefined) {
      TransferNotificationCoordinator.instance = new TransferNotificationCoordinator(context);
    }
    return TransferNotificationCoordinator.instance;
  }

  registerCancel(kind: TransferSourceKind, handler: () => void): void {
    this.cancelHandlers.set(kind, handler);
  }

  start(kind: TransferSourceKind, name: string): Promise<boolean> {
    let ok: boolean = false;
    const op: Promise<void> = this.lifecycleTail.then(async (): Promise<void> => {
      ok = await this.startInternal(kind, name);
    });
    this.lifecycleTail = op.catch((): void => {});
    return op.then((): boolean => ok);
  }

  keepAlive(kind: TransferSourceKind): Promise<boolean> {
    let ok: boolean = false;
    const op: Promise<void> = this.lifecycleTail.then(async (): Promise<void> => {
      ok = await this.keepAliveInternal(kind);
    });
    this.lifecycleTail = op.catch((): void => {});
    return op.then((): boolean => ok);
  }

  updateSnapshot(snapshot: TransferSourceSnapshot, force: boolean = false): void {
    if (snapshot.runningCount <= 0 && snapshot.queuedCount <= 0) {
      this.sources.delete(snapshot.kind);
    } else {
      this.sources.set(snapshot.kind, snapshot);
    }
    this.flushView(force);
  }

  finish(kind: TransferSourceKind, text: string, hasPendingNext: boolean = false): Promise<void> {
    const op: Promise<void> = this.lifecycleTail.then(async (): Promise<void> => {
      await this.finishInternal(kind, text, hasPendingNext);
    });
    this.lifecycleTail = op.catch((): void => {});
    return op;
  }

  private async startInternal(kind: TransferSourceKind, name: string): Promise<boolean> {
    this.clearResultTimer();
    if (!this.cleanedLegacyBtId) {
      this.cleanedLegacyBtId = true;
      notificationManager.cancel(BT_NOTIFICATION_ID).catch((): void => {});
    }
    this.activeSources.add(kind);
    this.lastResults.delete(kind);
    if (!this.sources.has(kind)) {
      this.sources.set(kind, {
        kind,
        runningCount: 1,
        queuedCount: 0,
        title: name,
        phase: 'preparing',
        bytes: 0,
        total: 0,
        rateBps: 0
      });
    }
    if (!this.notificationReady) {
      try {
        await notificationManager.requestEnableNotification(this.context);
        this.action = await wantAgent.getWantAgent({
          wants: [{ action: CANCEL_EVENT }],
          operationType: wantAgent.OperationType.SEND_COMMON_EVENT,
          requestCode: 0,
          wantAgentFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
        });
        this.subscriber = await commonEventManager.createSubscriber({
          events: [CANCEL_EVENT],
          publisherBundleName: 'dev.xplayer.ohos'
        });
        await commonEventManager.subscribeToEvent(this.subscriber, (): void => {
          this.handleCancelEvent();
        });
        await this.ensureReopenAgent();
        this.notificationReady = true;
      } catch (error) {
        this.release();
        return false;
      }
    }
    this.flushView(true);
    return true;
  }

  private async ensureReopenAgent(): Promise<WantAgent | undefined> {
    if (this.reopenAgent !== undefined) return this.reopenAgent;
    try {
      this.reopenAgent = await wantAgent.getWantAgent({
        wants: [{
          bundleName: 'dev.xplayer.ohos',
          abilityName: 'EntryAbility',
          parameters: { openSection: 'bt-downloads' }
        }],
        operationType: wantAgent.OperationType.START_ABILITY,
        requestCode: 1,
        wantAgentFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
      });
    } catch (error) {
      this.reopenAgent = undefined;
    }
    return this.reopenAgent;
  }

  private async keepAliveInternal(kind: TransferSourceKind): Promise<boolean> {
    if (!this.activeSources.has(kind) && this.activeSources.size === 0) return false;
    if (this.taskId !== undefined) {
      this.flushView(true);
      return true;
    }
    try {
      const reopen: WantAgent | undefined = await this.ensureReopenAgent();
      if (reopen === undefined) return false;
      const info: backgroundTaskManager.ContinuousTaskNotification =
        await backgroundTaskManager.startBackgroundRunning(this.context, ['dataTransfer'], reopen);
      this.taskId = info.continuousTaskId;
      this.continuousNotificationId = info.notificationId;
      this.continuousSlotType = info.slotType;
      this.continuousContentType = info.contentType;
      // Remove any fallback normal progress notification once the system live view takes over.
      if (this.normalProgressActive) {
        this.normalProgressActive = false;
        notificationManager.cancel(NOTIFICATION_ID).catch((): void => {});
      }
      this.lastFingerprint = '';
      this.flushView(true);
    } catch (error) { /* transfer still runs while the app is in the foreground */ }
    return this.taskId !== undefined;
  }

  private async finishInternal(kind: TransferSourceKind, text: string, hasPendingNext: boolean): Promise<void> {
    if (hasPendingNext) {
      this.activeSources.add(kind);
      return;
    }
    this.activeSources.delete(kind);
    this.sources.delete(kind);
    if (text.trim().length > 0) {
      this.lastResults.set(kind, text);
    }
    if (this.activeSources.size > 0) {
      this.flushView(true);
      return;
    }
    const taskId: number | undefined = this.taskId;
    const resultWantAgent: WantAgent | undefined = this.reopenAgent;
    this.taskId = undefined;
    this.continuousNotificationId = undefined;
    this.continuousSlotType = undefined;
    this.continuousContentType = undefined;
    this.normalProgressActive = false;
    this.lastPublishAt = 0;
    this.lastFingerprint = '';
    const finalText: string = formatTransferResultText(this.lastResults.get('copy'), this.lastResults.get('bt'));
    this.lastResults.clear();
    if (taskId !== undefined) {
      try {
        await backgroundTaskManager.stopBackgroundRunning(this.context, taskId);
      } catch (error) { /* already stopped by the system */ }
    }
    if (!this.notificationReady) {
      this.reopenAgent = undefined;
      return;
    }
    this.release();
    try {
      await notificationManager.publish({
        id: NOTIFICATION_ID,
        wantAgent: resultWantAgent,
        content: {
          notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
          normal: { title: '传输任务', text: finalText }
        }
      });
      this.resultTimer = setTimeout((): void => {
        this.resultTimer = -1;
        notificationManager.cancel(NOTIFICATION_ID).catch((): void => {});
      }, RESULT_LIFETIME_MS);
    } catch (error) { /* notification gone or disabled: the in-app toast already reported the result */ }
  }

  private handleCancelEvent(): void {
    const view: TransferNotificationView | undefined = formatTransferNotification(Array.from(this.sources.values()));
    if (view !== undefined && view.canCancelCopy) {
      const handler: (() => void) | undefined = this.cancelHandlers.get('copy');
      if (handler !== undefined) handler();
    }
  }

  private flushView(force: boolean): void {
    const view: TransferNotificationView | undefined = formatTransferNotification(Array.from(this.sources.values()));
    if (view === undefined) return;
    if (this.continuousNotificationId === undefined && !this.notificationReady) return;
    const now: number = Date.now();
    const useLiveView: boolean = this.continuousNotificationId !== undefined;
    const fingerprint: string = `${useLiveView ? 'L' : 'N'}|${view.title}|${view.capsule}|${view.percent}|${view.detail}|${view.canCancelCopy ? '1' : '0'}`;
    if (!force) {
      if (now - this.lastPublishAt < NOTIFY_INTERVAL_MS) return;
      if (fingerprint === this.lastFingerprint) return;
    } else if (fingerprint === this.lastFingerprint && this.lastPublishAt > 0) {
      return;
    }
    this.lastPublishAt = now;
    this.lastFingerprint = fingerprint;
    if (useLiveView) {
      if (this.normalProgressActive) {
        this.normalProgressActive = false;
        notificationManager.cancel(NOTIFICATION_ID).catch((): void => {});
      }
      void this.publishContinuousProgress(view).catch((): void => {});
    } else {
      this.normalProgressActive = true;
      void this.publishNormal(view).catch((): void => {});
    }
  }

  private async publishNormal(view: TransferNotificationView): Promise<void> {
    await notificationManager.publish({
      id: NOTIFICATION_ID,
      isOngoing: true,
      isAlertOnce: true,
      wantAgent: this.reopenAgent,
      content: {
        notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
        normal: { title: view.title, text: view.detail }
      },
      actionButtons: view.canCancelCopy && this.action !== undefined
        ? [{ title: '取消', wantAgent: this.action }]
        : []
    });
  }

  private async publishContinuousProgress(view: TransferNotificationView): Promise<void> {
    const id: number | undefined = this.continuousNotificationId;
    if (id === undefined) return;
    await notificationManager.publish({
      id,
      notificationSlotType: this.continuousSlotType ?? notificationManager.SlotType.LIVE_VIEW,
      isOngoing: true,
      isAlertOnce: true,
      wantAgent: this.reopenAgent,
      content: {
        notificationContentType: this.continuousContentType ?? notificationManager.ContentType.NOTIFICATION_CONTENT_SYSTEM_LIVE_VIEW,
        systemLiveView: {
          typeCode: 8,
          title: view.title,
          text: view.detail,
          capsule: { title: view.capsule },
          progress: { maxValue: 100, currentValue: view.percent, isPercentage: true }
        }
      }
    });
  }

  private release(): void {
    const subscriber: commonEventManager.CommonEventSubscriber | undefined = this.subscriber;
    this.subscriber = undefined;
    this.action = undefined;
    this.reopenAgent = undefined;
    this.notificationReady = false;
    if (subscriber !== undefined) commonEventManager.unsubscribe(subscriber, (): void => {});
  }

  private clearResultTimer(): void {
    if (this.resultTimer !== -1) {
      clearTimeout(this.resultTimer);
      this.resultTimer = -1;
    }
    if (this.activeSources.size === 0) {
      notificationManager.cancel(NOTIFICATION_ID).catch((): void => {});
    }
  }
}

// Compatibility facade delegating to the single process-wide TransferNotificationCoordinator.
export class CopyNotifier {
  private readonly kind: TransferSourceKind;
  private readonly coordinator: TransferNotificationCoordinator;
  private meter: RateMeter = new RateMeter();

  constructor(context: common.UIAbilityContext, onCancel: () => void, bt: boolean = false) {
    this.kind = bt ? 'bt' : 'copy';
    this.coordinator = TransferNotificationCoordinator.get(context);
    this.coordinator.registerCancel(this.kind, onCancel);
  }

  /** Asks the system for notification permission (no manifest permission); false when refused or unavailable. */
  async start(name: string): Promise<boolean> {
    this.meter = new RateMeter();
    return this.coordinator.start(this.kind, name);
  }

  /** Keeps transfers running after the app leaves the foreground or screen locks (DATA_TRANSFER continuous task). */
  async keepAlive(): Promise<boolean> {
    return this.coordinator.keepAlive(this.kind);
  }

  /** Reports a full snapshot for this transfer source to the unified coordinator (1000 ms throttled). */
  updateSnapshot(snapshot: TransferSourceSnapshot, force: boolean = false): void {
    this.coordinator.updateSnapshot(snapshot, force);
  }

  /** Compatibility updater using this instance's own RateMeter (prefer updateSnapshot when rate is already tracked). */
  update(progress: NetworkCopyProgress): void {
    const rateBps: number = this.meter.rateBps(Date.now(), progress.bytes);
    const totalCount: number = progress.count > 0 ? progress.count : 1;
    this.coordinator.updateSnapshot({
      kind: this.kind,
      runningCount: this.kind === 'bt' ? totalCount : 1,
      queuedCount: 0,
      title: progress.name,
      phase: progress.total > 0 ? (this.kind === 'bt' ? 'downloading' : 'copying') : 'preparing',
      bytes: progress.bytes,
      total: progress.total,
      rateBps,
      index: progress.index,
      count: progress.count
    });
  }

  /** Releases this source; stops continuous task and posts result only when all sources have ended. */
  async finish(text: string, hasPendingNext: boolean = false): Promise<void> {
    await this.coordinator.finish(this.kind, text, hasPendingNext);
  }
}
