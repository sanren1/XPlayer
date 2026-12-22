import { AvPlayerEngine } from './AvPlayerEngine';
import { MpvPlayerEngine, MpvSurfaceControllerSink } from './MpvPlayerEngine';
import { PlayerEngine, PlayerEngineFactory, PlayerEngineId } from './PlayerEngine';
import { WebDavPlaybackLeaseRegistry } from '../media/WebDavPlaybackLease';

export type AvSurfaceIdProvider = () => string;
export type MpvGpuContextProvider = () => 'ohos' | 'ohosvk';
export type MpvBackgroundAudioOnlyProvider = () => boolean;
export type MpvConfigDirProvider = (gpuContext: 'ohos' | 'ohosvk') => string | undefined;

/** Creates only the explicitly requested engine; there is no fallback path. */
export class DefaultPlayerEngineFactory implements PlayerEngineFactory {
  private readonly avSurfaceIdProvider: AvSurfaceIdProvider | undefined;
  private readonly mpvSurfaceControllerSink: MpvSurfaceControllerSink | undefined;
  private readonly onMpvRelease: (() => void) | undefined;
  private readonly mpvGpuContextProvider: MpvGpuContextProvider | undefined;
  private readonly mpvBackgroundAudioOnlyProvider: MpvBackgroundAudioOnlyProvider | undefined;
  private readonly mpvConfigDirProvider: MpvConfigDirProvider | undefined;

  constructor(avSurfaceIdProvider?: AvSurfaceIdProvider, mpvSurfaceControllerSink?: MpvSurfaceControllerSink,
    onMpvRelease?: () => void, mpvGpuContextProvider?: MpvGpuContextProvider,
    mpvBackgroundAudioOnlyProvider?: MpvBackgroundAudioOnlyProvider,
    mpvConfigDirProvider?: MpvConfigDirProvider) {
    this.avSurfaceIdProvider = avSurfaceIdProvider;
    this.mpvSurfaceControllerSink = mpvSurfaceControllerSink;
    this.onMpvRelease = onMpvRelease;
    this.mpvGpuContextProvider = mpvGpuContextProvider;
    this.mpvBackgroundAudioOnlyProvider = mpvBackgroundAudioOnlyProvider;
    this.mpvConfigDirProvider = mpvConfigDirProvider;
  }

  create(engineId: PlayerEngineId): PlayerEngine {
    if (engineId === 'avplayer') {
      const surfaceId: string = this.avSurfaceIdProvider === undefined ? '' : this.avSurfaceIdProvider();
      return new AvPlayerEngine(surfaceId);
    }
    if (engineId === 'mpv') {
      const gpuContext: 'ohos' | 'ohosvk' =
        this.mpvGpuContextProvider === undefined ? 'ohos' : this.mpvGpuContextProvider();
      const startInBackgroundAudioOnly: boolean =
        this.mpvBackgroundAudioOnlyProvider === undefined ? false : this.mpvBackgroundAudioOnlyProvider();
      const configDir: string | undefined =
        this.mpvConfigDirProvider === undefined ? undefined : this.mpvConfigDirProvider(gpuContext);
      return new MpvPlayerEngine(this.mpvSurfaceControllerSink, this.onMpvRelease,
        WebDavPlaybackLeaseRegistry.getDefaultBufferMb(), gpuContext, startInBackgroundAudioOnly, configDir);
    }
    throw new Error(`Unsupported player engine: ${engineId}`);
  }
}
