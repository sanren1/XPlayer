import torrentNapi from 'libxplayer_torrent.so';
import type { ReadOnlyNetworkRange } from './ReadOnlyNetworkSource';
import { LoopbackWebDavRangeProxy } from './LoopbackWebDavRangeProxy';

const BT_RANGE_TIMEOUT_MS: number = 15_000;

export class LoopbackBtRangeProxy {
  private readonly server: LoopbackWebDavRangeProxy = new LoopbackWebDavRangeProxy();

  start(taskId: string, fileIndex: number, size: number): Promise<string> {
    return this.server.startFile({
      size,
      readAt: (range: ReadOnlyNetworkRange): Promise<ArrayBuffer> =>
        torrentNapi.readFileRange(taskId, fileIndex, range.offset, range.length, BT_RANGE_TIMEOUT_MS),
      close: (): Promise<void> => Promise.resolve()
    }, { btStream: true });
  }

  close(): Promise<void> {
    return this.server.close();
  }
}
