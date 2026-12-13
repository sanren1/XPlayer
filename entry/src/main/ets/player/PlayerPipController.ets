import { common } from '@kit.AbilityKit';
import PiPWindow from '@ohos.PiPWindow';

export interface PipControlHandlers {
  onPlay: () => void;
  onPause: () => void;
  onRestore: () => void;
  /** Resolves when the app has left the foreground (rejects on failure). */
  onBackground: (preferMinimize: boolean) => Promise<void>;
  onStateChanged: (active: boolean) => void;
}

const AUTO_START_TIMEOUT_MS: number = 1500;
// Paused video needs a moment to present a frame; otherwise the window animates from black.
const FRAME_WAIT_MS: number = 160;

export class PlayerPipController {
  private controller: PiPWindow.PiPController | undefined = undefined;
  private handlers: PipControlHandlers | undefined = undefined;
  private transition: Promise<void> = Promise.resolve();
  private generation: number = 0;
  private active: boolean = false;
  private stopping: boolean = false;
  private stopSignal: ((stopped: boolean) => void) | undefined = undefined;
  private sentPlaying: boolean | undefined = undefined;
  private sentWidth: number = 0;
  private sentHeight: number = 0;
  private backgrounded: boolean = false;
  private preparing: boolean = false;
  private prepared: PiPWindow.PiPController | undefined = undefined;
  private preparedComponent: XComponentController | undefined = undefined;
  private startedSignal: (() => void) | undefined = undefined;
  private activeGeneration: number = -1;

  isAvailable(): boolean {
    try { return PiPWindow.isPiPEnabled(); } catch (_) { return false; }
  }

  /** Creates the controller ahead of the click; PiP cannot be created once the app is in the background. */
  prepare(context: common.UIAbilityContext, componentController: XComponentController, widthPx: number,
    heightPx: number, handlers: PipControlHandlers): Promise<void> {
    if (this.preparing || this.controller !== undefined || (this.prepared !== undefined && this.preparedComponent === componentController)) {
      return Promise.resolve();
    }
    this.preparing = true;
    const result: Promise<void> = this.transition.then(async (): Promise<void> => {
      if (this.controller !== undefined || !this.isAvailable()) return;
      this.dropPrepared();
      try {
        const created: PiPWindow.PiPController = await this.create(context, componentController, widthPx, heightPx, handlers);
        if (this.controller !== undefined) return;
        this.prepared = created;
        this.preparedComponent = componentController;
      } catch (_) { /* start() creates one on demand. */ }
    }).finally((): void => { this.preparing = false; });
    this.transition = result;
    return result;
  }

  private async create(context: common.UIAbilityContext, componentController: XComponentController, widthPx: number,
    heightPx: number, handlers: PipControlHandlers): Promise<PiPWindow.PiPController> {
    const controller: PiPWindow.PiPController = await PiPWindow.create({
      context,
      componentController,
      templateType: PiPWindow.PiPTemplateType.VIDEO_PLAY,
      contentWidth: widthPx > 0 ? widthPx : 1280,
      contentHeight: heightPx > 0 ? heightPx : 720
    });
    controller.on('stateChange', (state: PiPWindow.PiPState): void => {
      if (this.controller !== controller) return;
      if (state === PiPWindow.PiPState.STOPPED) this.detach(controller);
      else if (state === PiPWindow.PiPState.ERROR) void this.stop();
      else if (state === PiPWindow.PiPState.STARTED && this.activeGeneration === this.generation) this.notifyStarted();
      else if (state === PiPWindow.PiPState.ABOUT_TO_RESTORE) handlers.onRestore();
    });
    controller.on('controlPanelActionEvent', (event: PiPWindow.PiPActionEventType, status?: number): void => {
      if (this.controller !== controller || this.stopping || !this.active || event !== 'playbackStateChanged') return;
      if (status === PiPWindow.PiPControlStatus.PLAY) handlers.onPlay();
      else if (status === PiPWindow.PiPControlStatus.PAUSE) handlers.onPause();
    });
    return controller;
  }

  private dropPrepared(): void {
    const old: PiPWindow.PiPController | undefined = this.prepared;
    this.prepared = undefined;
    this.preparedComponent = undefined;
    if (old === undefined) return;
    try { old.off('stateChange'); } catch (_) { /* Never started. */ }
    try { old.off('controlPanelActionEvent'); } catch (_) { /* Never started. */ }
  }

  start(context: common.UIAbilityContext, componentController: XComponentController, widthPx: number,
    heightPx: number, handlers: PipControlHandlers): Promise<boolean> {
    const generation: number = ++this.generation;
    const result: Promise<boolean> = this.transition.then(async (): Promise<boolean> => {
      if (generation !== this.generation || !this.isAvailable() || !(await this.stopCurrent()) ||
        generation !== this.generation) return false;
      let candidate: PiPWindow.PiPController | undefined = undefined;
      try {
        if (this.prepared !== undefined && this.preparedComponent === componentController) {
          candidate = this.prepared;
          this.prepared = undefined;
          this.preparedComponent = undefined;
          try { candidate.updateContentSize(widthPx > 0 ? widthPx : 1280, heightPx > 0 ? heightPx : 720); } catch (_) { /* Keep the prepared size. */ }
        } else {
          this.dropPrepared();
          candidate = await this.create(context, componentController, widthPx, heightPx, handlers);
        }
        if (generation !== this.generation) return false;
        const controller: PiPWindow.PiPController = candidate;
        this.controller = controller;
        this.handlers = handlers;
        this.backgrounded = false;
        this.activeGeneration = generation;
        // Plan 1: the system starts the window itself as the app leaves the foreground (reason autoStart).
        if (await this.startViaAutoStart(controller, handlers) && generation === this.generation && this.controller === controller) return true;
        if (generation !== this.generation || this.controller !== controller) return false;
        // Plan 2: start while still in the foreground, then leave once STARTED.
        await this.waitForFrame();
        if (generation !== this.generation || this.controller !== controller) return false;
        await controller.startPiP();
        if (generation !== this.generation || this.controller !== controller) return false;
        this.notifyStarted();
        return true;
      } catch (_) {
        if (candidate !== undefined && this.controller === candidate) {
          if (!(await this.stopCurrent()) && !this.active) this.detach(candidate);
        }
        return false;
      }
    });
    this.transition = result.then((): void => {});
    return result;
  }

  // autoStart is on only between the click and STARTED/timeout, so Home or app switching never opens PiP by itself.
  private async startViaAutoStart(controller: PiPWindow.PiPController, handlers: PipControlHandlers): Promise<boolean> {
    let enabled: boolean = false;
    try {
      if (!(await controller.getPiPSettingSwitch())) return false;
      const started: Promise<boolean> = new Promise<boolean>((resolve: (value: boolean) => void): void => {
        this.startedSignal = (): void => resolve(true);
        setTimeout((): void => resolve(false), AUTO_START_TIMEOUT_MS);
      });
      controller.setAutoStartEnabled(true);
      enabled = true;
      this.backgrounded = true;
      await handlers.onBackground(false);
      return await started;
    } catch (_) {
      this.backgrounded = false;
      return false;
    } finally {
      this.startedSignal = undefined;
      if (enabled) { try { controller.setAutoStartEnabled(false); } catch (_) { /* Window is gone. */ } }
    }
  }

  private waitForFrame(): Promise<void> {
    return new Promise<void>((resolve: () => void): void => { setTimeout(resolve, FRAME_WAIT_MS); });
  }

  // A prepared controller can still carry the previous video's ratio until STARTED.
  updateContentSize(width: number, height: number): void {
    if (!this.active || this.stopping || this.controller === undefined ||
      (this.sentWidth === width && this.sentHeight === height)) return;
    try {
      this.controller.updateContentSize(width, height);
      this.sentWidth = width;
      this.sentHeight = height;
    } catch (error) {
      console.warn(`PiP content size update failed: ${(error as Error).message}`);
    }
  }

  updatePlaybackState(playing: boolean): void {
    if (!this.active || this.sentPlaying === playing) return;
    try {
      this.controller?.updatePiPControlStatus(PiPWindow.PiPControlType.VIDEO_PLAY_PAUSE,
        playing ? PiPWindow.PiPControlStatus.PLAY : PiPWindow.PiPControlStatus.PAUSE);
      this.sentPlaying = playing;
    } catch (_) { /* The system may be restoring the original surface. */ }
  }

  hasWindow(): boolean {
    return this.controller !== undefined;
  }

  stop(teardown: boolean = false): Promise<boolean> {
    this.generation += 1;
    const result: Promise<boolean> = this.transition.then(async (): Promise<boolean> => {
      if (teardown) this.dropPrepared();
      const stopped: boolean = await this.stopCurrent();
      if (!stopped && teardown && this.controller !== undefined) this.detach(this.controller);
      return stopped;
    });
    this.transition = result.then((): void => {});
    return result;
  }

  private async stopCurrent(): Promise<boolean> {
    const controller: PiPWindow.PiPController | undefined = this.controller;
    if (controller === undefined) return true;
    this.stopping = true;
    const stopped: Promise<boolean> = new Promise<boolean>((resolve: (value: boolean) => void): void => {
      this.stopSignal = resolve;
    });
    const timeout: number = setTimeout((): void => { this.stopSignal?.(false); }, 4000);
    try {
      // The request can resolve before the system returns the surface.
      const notify = this.stopSignal;
      void controller.stopPiP().catch((): void => { notify?.(this.controller !== controller); });
      return await stopped;
    } catch (_) {
      return this.controller !== controller;
    } finally {
      clearTimeout(timeout);
      this.stopSignal = undefined;
      this.stopping = false;
    }
  }

  private notifyStarted(): void {
    if (this.active) return;
    this.active = true;
    this.startedSignal?.();
    this.moveToBackground(this.handlers);
    this.handlers?.onStateChanged(true);
  }

  // The system does not background the app on a manual start; do it once, after STARTED.
  private moveToBackground(handlers: PipControlHandlers | undefined): void {
    if (this.backgrounded) return;
    this.backgrounded = true;
    void handlers?.onBackground(true).catch((): void => {});
  }

  private detach(controller: PiPWindow.PiPController): void {
    const handlers: PipControlHandlers | undefined = this.handlers;
    this.controller = undefined;
    this.handlers = undefined;
    this.active = false;
    this.sentPlaying = undefined;
    this.sentWidth = 0;
    this.sentHeight = 0;
    this.backgrounded = false;
    try { controller.off('stateChange'); } catch (_) { /* Already detached. */ }
    try { controller.off('controlPanelActionEvent'); } catch (_) { /* Already detached. */ }
    this.stopSignal?.(true);
    handlers?.onStateChanged(false);
  }
}
