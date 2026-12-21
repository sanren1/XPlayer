import { common, wantAgent, WantAgent } from '@kit.AbilityKit';
import { notificationManager } from '@kit.NotificationKit';
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { commonEventManager } from '@kit.BasicServicesKit';
import { formatSize } from '../data/MediaInfoModel';
import type { NetworkCopyProgress } from './NetworkCopyManager';
import { formatEta, RateMeter } from './CopyRate';

const NOTIFICATION_ID: number = 7001;
const CANCEL_EVENT: string = 'dev.xplayer.ohos.COPY_CANCEL'; // app-internal: only the notification's WantAgent publishes it
const BT_NOTIFICATION_ID: number = 7002;
const BT_CANCEL_EVENT: string = 'dev.xplayer.ohos.BT_CANCEL';
const UPDATE_INTERVAL_MS: number = 500;
const CONTINUOUS_UPDATE_INTERVAL_MS: number = 1000;
const RESULT_LIFETIME_MS: number = 5000;

// System progress notification for a server-to-local copy; names are shown to the user only, never logged.
export class CopyNotifier {
  private readonly context: common.UIAbilityContext;
  private readonly onCancel: () => void;
  private readonly notificationId: number;
  private readonly cancelEvent: string;
  private readonly title: string;
  private subscriber: commonEventManager.CommonEventSubscriber | undefined = undefined;
  private action: WantAgent | undefined = undefined;
  private reopenAgent: WantAgent | undefined = undefined;
  private lastUpdate: number = 0;
  private lastContinuousUpdate: number = 0;
  private resultTimer: number = -1;
  private meter: RateMeter = new RateMeter();
  private taskId: number | undefined = undefined;
  private continuousNotificationId: number | undefined = undefined;
  private continuousSlotType: notificationManager.SlotType | undefined = undefined;
  private continuousContentType: notificationManager.ContentType | undefined = undefined;
  private activeName: string = '';

  constructor(context: common.UIAbilityContext, onCancel: () => void, bt: boolean = false) {
    this.context = context;
    this.onCancel = onCancel;
    this.notificationId = bt ? BT_NOTIFICATION_ID : NOTIFICATION_ID;
    this.cancelEvent = bt ? BT_CANCEL_EVENT : CANCEL_EVENT;
    this.title = bt ? 'BT 下载' : '复制到本地';
  }

  /** Asks the system for notification permission (no manifest permission); false when refused or unavailable. */
  async start(name: string): Promise<boolean> {
    this.clearResultTimer();
    this.activeName = name;
    this.meter = new RateMeter();
    try {
      await notificationManager.requestEnableNotification(this.context);
      this.action = await wantAgent.getWantAgent({
        wants: [{ action: this.cancelEvent }],
        operationType: wantAgent.OperationType.SEND_COMMON_EVENT,
        requestCode: this.notificationId === BT_NOTIFICATION_ID ? 2 : 0,
        wantAgentFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
      });
      this.subscriber = await commonEventManager.createSubscriber({ events: [this.cancelEvent], publisherBundleName: 'dev.xplayer.ohos' });
      await commonEventManager.subscribeToEvent(this.subscriber, () => { this.onCancel(); });
      await this.publish(name, 0, 0, '', '');
      return true;
    } catch (error) {
      this.release();
      return false;
    }
  }

  /** Keeps the copy running after the app leaves the foreground or screen locks (DATA_TRANSFER continuous task). */
  async keepAlive(): Promise<boolean> {
    try {
      const reopen: WantAgent = await wantAgent.getWantAgent({
        wants: [{ bundleName: 'dev.xplayer.ohos', abilityName: 'EntryAbility' }],
        operationType: wantAgent.OperationType.START_ABILITY,
        requestCode: 1,
        wantAgentFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
      });
      const info: backgroundTaskManager.ContinuousTaskNotification =
        await backgroundTaskManager.startBackgroundRunning(this.context, ['dataTransfer'], reopen);
      this.reopenAgent = reopen;
      this.taskId = info.continuousTaskId;
      this.continuousNotificationId = info.notificationId;
      this.continuousSlotType = info.slotType;
      this.continuousContentType = info.contentType;
      this.lastContinuousUpdate = Date.now();
      void this.publishContinuousProgress(this.activeName || this.title, 0, 0, '', '').catch((): void => {});
    } catch (error) { /* copy still runs while the app is in the foreground */ }
    return this.taskId !== undefined;
  }

  /** Normal notification throttled to 500 ms; DATA_TRANSFER live-view throttled to 1000 ms to avoid system rate limits. */
  update(progress: NetworkCopyProgress): void {
    const now: number = Date.now();
    if (now - this.lastUpdate < UPDATE_INTERVAL_MS) return;
    if (this.action === undefined && this.continuousNotificationId === undefined) return;
    this.lastUpdate = now;
    const rate: string = this.meter.push(now, progress.bytes);
    const eta: string = progress.total > progress.bytes ? formatEta(progress.total - progress.bytes, this.meter.lastBps()) : '';
    if (this.action !== undefined) {
      void this.publish(progress.name, progress.bytes, progress.total, rate, eta).catch((): void => {});
    }
    if (this.continuousNotificationId !== undefined && now - this.lastContinuousUpdate >= CONTINUOUS_UPDATE_INTERVAL_MS) {
      this.lastContinuousUpdate = now;
      void this.publishContinuousProgress(progress.name, progress.bytes, progress.total, rate, eta).catch((): void => {});
    }
  }

  /** Replaces the progress notification with a result line, removed after about 5 s. */
  async finish(text: string): Promise<void> {
    const taskId: number | undefined = this.taskId;
    this.taskId = undefined;
    this.reopenAgent = undefined;
    this.lastContinuousUpdate = 0;
    this.continuousNotificationId = undefined;
    this.continuousSlotType = undefined;
    this.continuousContentType = undefined;
    if (taskId !== undefined) {
      try { await backgroundTaskManager.stopBackgroundRunning(this.context, taskId); } catch (error) { /* already stopped by the system */ }
    }
    if (this.action === undefined) return;
    this.release();
    try {
      await notificationManager.publish({
        id: this.notificationId,
        content: { notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
          normal: { title: this.title, text } }
      });
      this.resultTimer = setTimeout((): void => {
        this.resultTimer = -1;
        notificationManager.cancel(this.notificationId).catch((): void => {});
      }, RESULT_LIFETIME_MS);
    } catch (error) { /* notification gone or disabled: the in-app toast already reported the result */ }
  }

  private async publish(name: string, bytes: number, total: number, rate: string, eta: string): Promise<void> {
    const percent: number = total > 0 ? Math.min(99, Math.floor(bytes / total * 100)) : 0;
    await notificationManager.publish({
      id: this.notificationId,
      isOngoing: true,
      isAlertOnce: true,
      content: { notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
        normal: { title: name, text: percent + '% · ' + formatSize(bytes) + ' / ' + formatSize(total) +
          (rate === '' ? '' : ' · ' + rate) + (eta === '' ? '' : ' · ' + eta) } },
      actionButtons: this.action === undefined ? [] : [{ title: '取消', wantAgent: this.action }]
    });
  }

  private async publishContinuousProgress(name: string, bytes: number, total: number, rate: string, eta: string): Promise<void> {
    const id: number | undefined = this.continuousNotificationId;
    if (id === undefined) return;
    const percent: number = total > 0 ? Math.min(99, Math.floor(bytes / total * 100)) : 0;
    const detail: string = total > 0
      ? percent + '% · ' + formatSize(bytes) + ' / ' + formatSize(total) +
        (rate === '' ? '' : ' · ' + rate) + (eta === '' ? '' : ' · ' + eta)
      : '正在复制…';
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
          title: name,
          text: detail,
          capsule: { title: this.notificationId === BT_NOTIFICATION_ID ? '下载中' : '复制中' },
          progress: { maxValue: 100, currentValue: percent, isPercentage: true }
        }
      }
    });
  }

  private release(): void {
    const subscriber: commonEventManager.CommonEventSubscriber | undefined = this.subscriber;
    this.subscriber = undefined;
    this.action = undefined;
    if (subscriber !== undefined) commonEventManager.unsubscribe(subscriber, (): void => {});
  }

  private clearResultTimer(): void {
    if (this.resultTimer !== -1) { clearTimeout(this.resultTimer); this.resultTimer = -1; }
    notificationManager.cancel(this.notificationId).catch((): void => {});
  }
}
