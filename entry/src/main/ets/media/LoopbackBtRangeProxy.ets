import torrentNapi from 'libxplayer_torrent.so';
import type { ReadOnlyNetworkRange } from './ReadOnlyNetworkSource';
import { LoopbackWebDavRangeProxy } from './LoopbackWebDavRangeProxy';

const BT_RANGE_TIMEOUT_MS: number = 25_000;
const BT_PROXY_BUFFER_BYTES: number = 12 * 1024 * 1024;
const BT_PROXY_CHUNK_BYTES: number = 1024 * 1024;

export class LoopbackBtRangeProxy {
  private readonly server: LoopbackWebDavRangeProxy = new LoopbackWebDavRangeProxy();

  start(taskId: string, fileIndex: number, size: number): Promise<string> {
    return this.server.startFile({
      size,
      readAt: (range: ReadOnlyNetworkRange): Promise<ArrayBuffer> =>
        torrentNapi.readFileRange(taskId, fileIndex, range.offset, range.length, BT_RANGE_TIMEOUT_MS),
      close: (): Promise<void> => Promise.resolve()
    }, { btStream: true, bufferBytes: BT_PROXY_BUFFER_BYTES, chunkBytes: BT_PROXY_CHUNK_BYTES });
  }

  close(): Promise<void> {
    return this.server.close();
  }
}
