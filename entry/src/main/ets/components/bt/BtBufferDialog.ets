import type { TorrentStatus } from 'libxplayer_torrent.so';
import { formatSize } from '../../data/MediaInfoModel';
import type { BtStreamPlayback } from '../../media/BtStreamSession';
import { formatBtErrorMessage } from '../../media/BtStreamModel';
import { Tokens } from '../../theme/Tokens';
import { GroupCard, RowDivider } from '../GroupCard';
import { SheetDialog } from '../SheetDialog';

@CustomDialog
export struct BtBufferDialog {
  controller: CustomDialogController = new CustomDialogController({ builder: undefined });
  title: string = '';
  prebufferTargetBytes: number = 2 * 1024 * 1024;
  start: () => Promise<BtStreamPlayback> = () => Promise.reject(new Error('BT_TASK_MISSING'));
  status: () => TorrentStatus | undefined = () => undefined;
  onPlay: (playback: BtStreamPlayback) => void = () => {};
  onCancel: () => void = () => {};
  @State private detail: string = '正在缓冲';
  @State private failed: boolean = false;
  private alive: boolean = false;
  private timer: number = -1;

  aboutToAppear(): void {
    this.alive = true;
    this.beginBuffering();
  }

  private beginBuffering(): void {
    this.failed = false;
    this.detail = '正在缓冲';
    clearInterval(this.timer);
    this.timer = setInterval((): void => {
      if (!this.alive) return;
      const status: TorrentStatus | undefined = this.status();
      if (status !== undefined) {
        const pct: number = this.prebufferTargetBytes > 0
          ? Math.min(99, Math.floor((status.downloadedBytes / this.prebufferTargetBytes) * 100))
          : Math.floor(status.progress * 100);
        this.detail = '缓冲中 ' + pct + '% · ' +
          formatSize(status.downloadRate) + '/s · ' + status.numPeers + ' 个节点';
      }
    }, 500);
    void this.openStream();
  }

  aboutToDisappear(): void {
    this.alive = false;
    clearInterval(this.timer);
  }

  private async openStream(): Promise<void> {
    try {
      const playback: BtStreamPlayback = await this.start();
      if (!this.alive) {
        await playback.stop();
        return;
      }
      this.controller.close();
      this.onPlay(playback);
    } catch (error) {
      if (!this.alive) return;
      clearInterval(this.timer);
      this.failed = true;
      this.detail = formatBtErrorMessage(error as Error);
    }
  }

  private cancel(): void {
    this.controller.close();
    this.onCancel();
  }

  build() {
    SheetDialog({
      title: this.failed ? '无法播放' : '正在缓冲', panelMotion: true, primaryLabel: this.failed ? '重试' : '',
      onClose: (): void => this.cancel(), onPrimary: (): void => { if (this.failed) this.beginBuffering(); else this.cancel(); }
    }) {
      GroupCard() {
        if (this.title.length > 0) {
          Text(this.title)
            .width('100%')
            .fontColor(Tokens.text)
            .fontSize(Tokens.fontBody)
            .fontWeight(FontWeight.Medium)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .padding({ left: Tokens.space4, right: Tokens.space4, top: Tokens.space3, bottom: Tokens.space3 })
          RowDivider()
        }
        Row({ space: Tokens.space3 }) {
          if (!this.failed) LoadingProgress().width(24).height(24).color(Tokens.accent)
          Text(this.detail)
            .layoutWeight(1)
            .fontColor(this.failed ? Tokens.danger : Tokens.textSecondary)
            .fontSize(Tokens.fontBody)
        }.width('100%').padding(Tokens.space4)
      }
    }
  }
}
