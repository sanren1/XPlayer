import { fileIo } from '@kit.CoreFileKit';
import { Player } from '@mpv-ohos/mpv-arkts';
import { recordDiagnostic } from '../diagnostics/DiagnosticLog';
import { findSiblingAudioUris } from '../media/LocalFolderRepository';
import { SiblingAudioFile } from '../media/LocalSubtitleDiscovery';
import { MediaItem } from '../media/MediaItem';
import { WebDavPlaybackLeaseRegistry } from '../media/WebDavPlaybackLease';
import { formatTrackLabel } from './MpvTrackSubtitleModel';
import { TrackDescriptor } from './TrackSubtitleModel';

interface LoadedAudio {
  readonly rawIds: ReadonlyArray<string>;
  readonly close: () => void;
}

/** Owns the audio sidecars of one native MPV player. */
export class MpvExternalAudio {
  private revision: number = 0;
  private videoUri: string = '';
  private videoName: string = '';
  private candidates: Map<string, SiblingAudioFile> = new Map<string, SiblingAudioFile>();
  private loaded: Map<string, LoadedAudio> = new Map<string, LoadedAudio>();
  private pendingClose: (() => void) | undefined = undefined;
  private finishWaiting: (() => void) | undefined = undefined;
  private pending: boolean = false;

  async discover(media: MediaItem): Promise<void> {
    const revision: number = this.revision;
    const files: Array<SiblingAudioFile> = await (WebDavPlaybackLeaseRegistry.isLeaseUri(media.uri)
      ? WebDavPlaybackLeaseRegistry.listAudioSiblings(media) : findSiblingAudioUris(media.uri));
    if (revision !== this.revision) return;
    this.videoUri = media.uri;
    this.videoName = media.title;
    files.forEach((file: SiblingAudioFile, index: number): void => {
      this.candidates.set(`external-audio:${index}`, file);
    });
  }

  has(trackId: string): boolean { return this.candidates.has(trackId); }

  descriptors(selectedRawId: string): Array<TrackDescriptor> {
    const tracks: Array<TrackDescriptor> = [];
    this.candidates.forEach((file: SiblingAudioFile, id: string): void => {
      tracks.push({ id, kind: 'audio', displayLabel: formatTrackLabel('audio', { id, title: file.name, external: true, videoName: this.videoName }),
        fileName: file.name, language: { status: 'unknown' },
        codec: { status: 'unknown' }, profile: { status: 'unknown' }, isDefault: false, isForced: false,
        isSelected: this.loaded.get(id)?.rawIds.includes(selectedRawId) ?? false, source: 'external', capability: 'available' });
    });
    return tracks;
  }

  async select(player: Player, trackId: string): Promise<boolean> {
    const candidate: SiblingAudioFile | undefined = this.candidates.get(trackId);
    if (candidate === undefined || this.pending) return false;
    const revision: number = this.revision;
    this.pending = true;
    let close: (() => void) | undefined;
    try {
      let loaded: LoadedAudio | undefined = this.loaded.get(trackId);
      if (loaded === undefined) {
        let rawIds: Array<string>;
        if (WebDavPlaybackLeaseRegistry.isLeaseUri(this.videoUri)) {
          const audioLeaseId: string = await WebDavPlaybackLeaseRegistry.leaseAudio(this.videoUri, candidate.location);
          close = (): void => { void WebDavPlaybackLeaseRegistry.close(audioLeaseId).catch((): void => {}); };
          if (revision !== this.revision) return false;
          this.pendingClose = close;
          const opened = await WebDavPlaybackLeaseRegistry.resolve({ id: trackId, title: candidate.name,
            uri: WebDavPlaybackLeaseRegistry.itemUri(audioLeaseId) });
          if (revision !== this.revision) return false;
          rawIds = await this.addNetworkTrack(player, opened.media.uri, candidate.name);
        } else {
          const file: fileIo.File = fileIo.openSync(candidate.location, fileIo.OpenMode.READ_ONLY);
          close = (): void => { fileIo.closeSync(file); };
          const url: string = `fd://${file.fd}`;
          player.native.command(['audio-add', url, 'auto', candidate.name]);
          rawIds = this.externalRawIds(player, url);
        }
        if (revision !== this.revision || rawIds.length === 0) return false;
        loaded = { rawIds, close };
        this.loaded.set(trackId, loaded);
        close = undefined;
      }
      player.native.setProperty('aid', Number(loaded.rawIds[0]));
      return true;
    } catch (_) {
      return false;
    } finally {
      if (revision === this.revision) {
        this.pending = false;
        this.pendingClose = undefined;
      }
      if (close !== undefined) this.closeSource(close);
    }
  }

  tracksChanged(): void { this.finishWaiting?.(); }

  cancel(): void {
    this.revision++;
    this.candidates.clear();
    this.pending = false;
    this.pendingClose?.();
    this.pendingClose = undefined;
    this.finishWaiting?.();
  }

  release(): void {
    this.cancel();
    for (const source of this.loaded.values()) this.closeSource(source.close);
    this.loaded.clear();
  }

  private closeSource(close: () => void): void {
    try { close(); } catch (_) {
      recordDiagnostic({ level: 'warn', category: 'fd', eventCode: 'FD_ERROR', protocol: 'local' });
    }
  }

  private addNetworkTrack(player: Player, url: string, title: string): Promise<Array<string>> {
    // A blocking command would wait on the ArkTS event loop serving the loopback proxy.
    player.native.command(['async', 'audio-add', url, 'auto', title]);
    const revision: number = this.revision;
    return new Promise<Array<string>>((resolve: (ids: Array<string>) => void): void => {
      const timeout: number = setTimeout((): void => finish([]), 15000);
      const finish = (ids: Array<string>): void => {
        clearTimeout(timeout);
        this.finishWaiting = undefined;
        resolve(ids);
      };
      this.finishWaiting = (): void => {
        if (this.revision !== revision) { finish([]); return; }
        const ids: Array<string> = this.externalRawIds(player, url);
        if (ids.length > 0) finish(ids);
      };
      this.finishWaiting();
    });
  }

  externalRawIds(player: Player, url?: string): Array<string> {
    const result: Array<string> = [];
    const count: number = player.native.getProperty('track-list/count');
    for (let index: number = 0; index < count; index++) {
      const track: string = `track-list/${index}`;
      if (player.native.getPropertyString(`${track}/type`) !== 'audio') continue;
      if (player.native.getPropertyBool(`${track}/external`) &&
        (url === undefined || player.native.getPropertyString(`${track}/external-filename`) === url)) {
        result.push(`${player.native.getProperty(`${track}/id`)}`);
      }
    }
    return result;
  }
}
