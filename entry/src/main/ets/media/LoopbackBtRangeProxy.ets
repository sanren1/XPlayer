import torrentNapi, { TorrentStatus } from 'libxplayer_torrent.so';
import { recordDiagnostic } from '../diagnostics/DiagnosticLog';
import type { DiagnosticReason } from '../diagnostics/DiagnosticLogModel';
import type { ReadOnlyNetworkRange } from './ReadOnlyNetworkSource';
import { LoopbackWebDavRangeProxy } from './LoopbackWebDavRangeProxy';
import { inferVideoContentType } from './ReadOnlyRangeProxyCore';

const BT_RANGE_TIMEOUT_MS: number = 30_000;
const BT_PROXY_BUFFER_BYTES: number = 24 * 1024 * 1024;
const BT_PROXY_CHUNK_BYTES: number = 1024 * 1024;

export class LoopbackBtRangeProxy {
  private readonly server: LoopbackWebDavRangeProxy = new LoopbackWebDavRangeProxy();

  start(taskId: string, fileIndex: number, size: number, filePath?: string): Promise<string> {
    return this.server.startFile({
      size,
      readAt: async (range: ReadOnlyNetworkRange): Promise<ArrayBuffer> => {
        try {
          return await torrentNapi.readFileRange(taskId, fileIndex, range.offset, range.length, BT_RANGE_TIMEOUT_MS);
        } catch (err) {
          const st: TorrentStatus | undefined = await torrentNapi.getStatusAsync(taskId).catch((): undefined => undefined);
          const msg: string = err instanceof Error ? err.message : (typeof err === 'string' ? err : '');
          const isSuperseded: boolean = msg.includes('BT_RANGE_SUPERSEDED');
          const reasonCode: DiagnosticReason | undefined =
            (msg.includes('BT_NO_PEERS') || msg.includes('BT_BUFFER_STALLED') || msg.includes('BT_TIMEOUT'))
              ? 'timeout'
              : undefined;
          recordDiagnostic({
            level: isSuperseded ? 'debug' : 'warn',
            category: 'network',
            eventCode: 'NETWORK_ERROR',
            protocol: 'bt',
            state: 'error',
            platformCode: st?.listPeers ?? -1,
            quantity: st?.numPeers ?? -1,
            secondaryQuantity: st !== undefined ? Math.round(st.downloadRate / 1024) : -1,
            reasonCode
          });
          const safeCode: string = /^BT_[A-Z0-9_]+$/.test(msg) ? msg : 'BT_READ_FAILED';
          throw (err instanceof Error ? err : new Error(safeCode));
        }
      },
      close: (): Promise<void> => Promise.resolve()
    }, {
      btStream: true,
      bufferBytes: BT_PROXY_BUFFER_BYTES,
      chunkBytes: BT_PROXY_CHUNK_BYTES,
      contentType: inferVideoContentType(filePath)
    });
  }

  getLastReadOffset(): number {
    return this.server.getLastReadOffset();
  }

  resetCache(): void {
    this.server.resetCache();
  }

  close(): Promise<void> {
    return this.server.close();
  }
}
