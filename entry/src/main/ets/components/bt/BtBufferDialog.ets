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
  secondaryLabel: string = '';
  start: () => Promise<BtStreamPlayback> = () => Promise.reject(new Error('BT_TASK_MISSING'));
  status: () => TorrentStatus | undefined = () => undefined;
  onPlay: (playback: BtStreamPlayback) => void = () => {};
  onCancel: () => void = () => {};
  onSecondary: () => void = () => {};
  @State private detail: string = '正在连接节点…';
  @State private failed: boolean = false;
  private alive: boolean = false;
  private timer: number = -1;
  private startedAtMs: number = 0;

  aboutToAppear(): void {
    this.alive = true;
    this.beginBuffering();
  }

  private beginBuffering(): void {
    this.failed = false;
    this.startedAtMs = Date.now();
    this.detail = '正在连接节点…';
    clearInterval(this.timer);
    this.timer = setInterval((): void => {
      if (!this.alive) return;
      const elapsedSec: number = Math.max(0, Math.floor((Date.now() - this.startedAtMs) / 1000));
      const status: TorrentStatus | undefined = this.status();
      if (status === undefined) {
        this.detail = elapsedSec > 5 ? `正在连接节点… (${elapsedSec}s)` : '正在连接节点…';
        return;
      }
      if (status.state === 'checking') {
        const pct: number = Math.min(99, Math.max(0, Math.floor(status.progress * 100)));
        this.detail = pct > 0 ? `正在校验本地缓存 ${pct}%…` : '正在校验本地缓存…';
        return;
      }
      const peerHint: string = elapsedSec >= 15 && status.numPeers === 0 ? ' · 节点较少，可切换高做种源' : '';
      if (status.state === 'metadata') {
        this.detail = `正在获取种子信息 · ${status.numPeers} 个节点${peerHint}`;
        return;
      }
      const rateText: string = formatSize(status.downloadRate) + '/s';
      if (this.prebufferTargetBytes > 0 && status.downloadedBytes >= this.prebufferTargetBytes) {
        this.detail = `校验关键分片… · ${rateText} · ${status.numPeers} 节点${peerHint}`;
      } else {
        const pct: number = this.prebufferTargetBytes > 0
          ? Math.min(99, Math.floor((status.downloadedBytes / this.prebufferTargetBytes) * 100))
          : Math.floor(status.progress * 100);
        this.detail = `缓冲首段 ${pct}% · ${rateText} · ${status.numPeers} 节点${peerHint}`;
      }
    }, 500);
    void this.openStream();
  }

  aboutToDisappear(): void {
    this.alive = false;
    clearInterval(this.timer);
    this.timer = -1;
  }

  private async openStream(): Promise<void> {
    try {
      const playback: BtStreamPlayback = await this.start();
      if (!this.alive) {
        await playback.stop();
        return;
      }
      clearInterval(this.timer);
      this.timer = -1;
      this.controller.close();
      this.onPlay(playback);
    } catch (error) {
      if (!this.alive) return;
      clearInterval(this.timer);
      this.timer = -1;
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
      title: this.failed ? '无法播放' : '正在缓冲', panelMotion: true,
      secondaryLabel: this.failed ? this.secondaryLabel : '',
      onSecondary: (): void => { if (this.failed) { this.controller.close(); this.onSecondary(); } },
      primaryLabel: this.failed ? '重试' : '',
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
