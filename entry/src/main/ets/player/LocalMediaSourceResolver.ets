import { MediaItem } from '../media/MediaItem';
import {
  closeOpenedMediaSource,
  OpenedMediaSource as PickerOpenedMediaSource,
  openPickedMediaSource
} from '../media/OpenedMediaSource';
import { OpenedMediaSource } from '../media/OpenedMediaSourceContract';
import { WebDavPlaybackLeaseRegistry } from '../media/WebDavPlaybackLease';
import { MediaServerPlaybackLeaseRegistry } from '../media/MediaServerPlaybackLease';
import { VodPlaybackLeaseRegistry } from '../media/VodPlaybackLease';
import { btPlayerPlayback } from '../media/BtStreamSession';
import { PlayerEngineId, PlayerSourceResolver } from './PlayerEngine';
import { recordDiagnostic } from '../diagnostics/DiagnosticLog';

interface SourceLeaseRecord {
  readonly source: OpenedMediaSource;
  readonly opened: PickerOpenedMediaSource;
}

/** Resolves a fresh picker FD for every engine session and retains close duty. */
export class LocalMediaSourceResolver implements PlayerSourceResolver {
  private leases: SourceLeaseRecord[] = [];

  async resolve(media: MediaItem, _engineId: PlayerEngineId): Promise<OpenedMediaSource> {
    if (WebDavPlaybackLeaseRegistry.isLeaseUri(media.uri)) {
      return WebDavPlaybackLeaseRegistry.resolve(media);
    }
    if (MediaServerPlaybackLeaseRegistry.isLeaseUri(media.uri)) {
      return MediaServerPlaybackLeaseRegistry.resolve(media);
    }
    if (VodPlaybackLeaseRegistry.isLeaseUri(media.uri)) {
      return VodPlaybackLeaseRegistry.resolve(media);
    }
    if (btPlayerPlayback(media.uri) !== undefined) return { media, closeFd: false };
    const opened: PickerOpenedMediaSource = openPickedMediaSource(media.uri);
    const source: OpenedMediaSource = {
      media,
      fd: opened.fd,
      offset: opened.offset,
      length: opened.length,
      closeFd: false
    };
    this.leases.push({ source, opened });
    recordDiagnostic({ level: 'debug', category: 'fd', eventCode: 'FD_HANDOFF', protocol: 'local' });
    return source;
  }

  async release(source: OpenedMediaSource): Promise<void> {
    if (await WebDavPlaybackLeaseRegistry.releaseSource(source)) return;
    if (await MediaServerPlaybackLeaseRegistry.releaseSource(source)) return;
    if (VodPlaybackLeaseRegistry.releaseSource(source)) return;
    const index: number = this.leases.findIndex((record: SourceLeaseRecord): boolean => record.source === source);
    if (index < 0) return;
    const record: SourceLeaseRecord = this.leases[index];
    this.leases.splice(index, 1);
    closeOpenedMediaSource(record.opened);
    recordDiagnostic({ level: 'debug', category: 'fd', eventCode: 'FD_CLOSE', protocol: 'local' });
  }
}
