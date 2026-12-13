import { PlayerController } from './PlayerController';
import { AvSurfaceIdProvider, DefaultPlayerEngineFactory } from './DefaultPlayerEngineFactory';
import { LocalMediaSourceResolver } from './LocalMediaSourceResolver';
import { MpvSurfaceControllerSink } from './MpvPlayerEngine';

/**
 * P1 runtime composition root. It is intentionally not imported by EntryAbility
 * or any formal page until T6 establishes the end-to-end UI boundary.
 */
export function createLocalPlayerController(surfaceIdProvider?: AvSurfaceIdProvider,
  mpvSurfaceControllerSink?: MpvSurfaceControllerSink, onMpvRelease?: () => void): PlayerController {
  return new PlayerController(
    new DefaultPlayerEngineFactory(surfaceIdProvider, mpvSurfaceControllerSink, onMpvRelease),
    new LocalMediaSourceResolver()
  );
}
