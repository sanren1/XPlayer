import { AvPlayerEngine } from './AvPlayerEngine';
import { MpvPlayerEngine, MpvSurfaceControllerSink } from './MpvPlayerEngine';
import { PlayerEngine, PlayerEngineFactory, PlayerEngineId } from './PlayerEngine';
import { WebDavPlaybackLeaseRegistry } from '../media/WebDavPlaybackLease';

export type AvSurfaceIdProvider = () => string;

/** Creates only the explicitly requested engine; there is no fallback path. */
export class DefaultPlayerEngineFactory implements PlayerEngineFactory {
  private readonly avSurfaceIdProvider: AvSurfaceIdProvider | undefined;
  private readonly mpvSurfaceControllerSink: MpvSurfaceControllerSink | undefined;
  private readonly onMpvRelease: (() => void) | undefined;

  constructor(avSurfaceIdProvider?: AvSurfaceIdProvider, mpvSurfaceControllerSink?: MpvSurfaceControllerSink,
    onMpvRelease?: () => void) {
    this.avSurfaceIdProvider = avSurfaceIdProvider;
    this.mpvSurfaceControllerSink = mpvSurfaceControllerSink;
    this.onMpvRelease = onMpvRelease;
  }

  create(engineId: PlayerEngineId): PlayerEngine {
    if (engineId === 'avplayer') {
      const surfaceId: string = this.avSurfaceIdProvider === undefined ? '' : this.avSurfaceIdProvider();
      return new AvPlayerEngine(surfaceId);
    }
    if (engineId === 'mpv') {
      return new MpvPlayerEngine(this.mpvSurfaceControllerSink, this.onMpvRelease,
        WebDavPlaybackLeaseRegistry.getDefaultBufferMb());
    }
    throw new Error(`Unsupported player engine: ${engineId}`);
  }
}
