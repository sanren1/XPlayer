import { common } from '@kit.AbilityKit';
import type { TorrentStatus } from 'libxplayer_torrent.so';
import { AppPreferences, DEFAULT_PREFERENCES } from '../../data/PreferencesModel';
import { btContinueMagnet, UnifiedContinueItem } from '../../data/UnifiedContinueModel';
import { BtStreamPlayback, BtStreamSession } from '../../media/BtStreamSession';
import { DEFAULT_TRACKER_LIST_URL } from '../../media/TrackerListModel';
import { pushBtPlayback } from '../home/HomePlayback';
import { BtBufferDialog } from './BtBufferDialog';

@Component
export struct BtContinueDialogHost {
  @Require item: UnifiedContinueItem | undefined = undefined;
  @Require hostContext: common.UIAbilityContext | undefined = undefined;
  settings: AppPreferences = DEFAULT_PREFERENCES;
  onBeforePush: () => void = () => {};
  onRemove: () => void = () => {};
  onDone: () => void = () => {};
  private dialog: CustomDialogController | undefined = undefined;
  private session: BtStreamSession | undefined = undefined;
  private prepared: boolean = false;
  private alive: boolean = false;
  private finished: boolean = false;

  aboutToAppear(): void {
    this.alive = true;
    const item: UnifiedContinueItem | undefined = this.item;
    this.dialog = new CustomDialogController({
      builder: BtBufferDialog({
        title: item?.title ?? '',
        prebufferTargetBytes: (this.settings.btPrebufferMb ?? 2) * 1024 * 1024,
        secondaryLabel: '移除记录',
        status: (): TorrentStatus | undefined => this.session?.status(),
        start: (): Promise<BtStreamPlayback> => this.startResume(),
        onPlay: (playback: BtStreamPlayback): void => {
          if (!this.alive || this.finished) {
            void playback.stop().catch((): void => {});
            return;
          }
          this.finished = true;
          this.session = undefined;
          this.prepared = false;
          this.dialog = undefined;
          this.onBeforePush();
          void pushBtPlayback(this.getUIContext(), playback, this.settings.defaultEngine, this.item?.positionMs ?? 0);
          this.onDone();
        },
        onCancel: (): void => this.cancel(),
        onSecondary: (): void => {
          if (this.finished) return;
          this.finished = true;
          const session: BtStreamSession | undefined = this.session;
          this.session = undefined;
          this.prepared = false;
          this.dialog = undefined;
          if (session !== undefined) void session.stop().catch((): void => {});
          this.onRemove();
          this.onDone();
        }
      }),
      customStyle: true,
      alignment: DialogAlignment.Center,
      autoCancel: false,
      onWillDismiss: (action: DismissDialogAction): void => {
        this.cancel();
        action.dismiss();
      }
    });
    this.dialog.open();
  }

  aboutToDisappear(): void {
    this.alive = false;
    if (!this.finished) {
      this.finished = true;
      const dialog: CustomDialogController | undefined = this.dialog;
      const session: BtStreamSession | undefined = this.session;
      this.dialog = undefined;
      this.session = undefined;
      this.prepared = false;
      dialog?.close();
      if (session !== undefined) void session.stop().catch((): void => {});
    }
  }

  private async startResume(): Promise<BtStreamPlayback> {
    const item: UnifiedContinueItem | undefined = this.item;
    const hostContext: common.UIAbilityContext | undefined = this.hostContext;
    const magnet: string | undefined = btContinueMagnet(item?.btInfoHash ?? '', item?.btTrackers);
    if (hostContext === undefined || item === undefined || magnet === undefined || item.btFileIndex === undefined) {
      throw new Error('BT_INVALID_FILE');
    }
    let session: BtStreamSession | undefined = this.session;
    if (session === undefined || !this.prepared) {
      session = new BtStreamSession(hostContext, (this.settings.btStreamCacheLimitMb ?? 2048) * 1024 * 1024);
      this.session = session;
      this.prepared = false;
      try {
        await session.prepare({ magnet }, this.settings.btTrackerListUrl ?? DEFAULT_TRACKER_LIST_URL);
      } catch (error) {
        if (this.session === session) {
          this.session = undefined;
          this.prepared = false;
        }
        await session.stop().catch((): void => {});
        throw error as Error;
      }
      if (!this.alive || this.session !== session) {
        await session.stop().catch((): void => {});
        throw new Error('BT_CANCELLED');
      }
      this.prepared = true;
    }
    const playback: BtStreamPlayback = await session.start(
      item.btFileIndex,
      this.settings.rememberPlaybackPosition,
      this.settings.btPrebufferMb ?? 2,
      item.positionMs > 0 && item.durationMs > 0
        ? { positionMs: item.positionMs, durationMs: item.durationMs }
        : undefined
    );
    if (!this.alive || this.session !== session) {
      await playback.stop().catch((): void => {});
      throw new Error('BT_CANCELLED');
    }
    return playback;
  }

  private cancel(): void {
    if (this.finished) return;
    this.finished = true;
    const dialog: CustomDialogController | undefined = this.dialog;
    const session: BtStreamSession | undefined = this.session;
    this.dialog = undefined;
    this.session = undefined;
    this.prepared = false;
    dialog?.close();
    if (session !== undefined) void session.stop().catch((): void => {});
    this.onDone();
  }

  build() {
    Column().width(0).height(0)
  }
}
