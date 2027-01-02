import { window } from '@kit.ArkUI';
import { audio } from '@kit.AudioKit';
import { BusinessError } from '@kit.BasicServicesKit';
import {
  PlayerDisplayOrientation,
  SystemControlLevels,
  SystemControlResult,
  SystemControls,
  UnavailableSystemControls
} from './PlayerControlsPresenter';
import { recordDiagnostic } from '../diagnostics/DiagnosticLog';

const HOME_STATUS_BAR_COLOR: string = '#00000000';
const HOME_NAVIGATION_BAR_COLOR: string = '#00000000';
const HOME_SYSTEM_BAR_CONTENT_COLOR: string = '#FF1F2937';
const HOME_SYSTEM_BAR_CONTENT_COLOR_DARK: string = '#FFE5E5E5';
const HOME_SYSTEM_BAR_PROPERTIES: window.SystemBarProperties = {
  statusBarColor: HOME_STATUS_BAR_COLOR,
  navigationBarColor: HOME_NAVIGATION_BAR_COLOR,
  statusBarContentColor: HOME_SYSTEM_BAR_CONTENT_COLOR,
  navigationBarContentColor: HOME_SYSTEM_BAR_CONTENT_COLOR
};
// Same bars with light content, for the dark colour mode.
const HOME_SYSTEM_BAR_PROPERTIES_DARK: window.SystemBarProperties = {
  statusBarColor: HOME_STATUS_BAR_COLOR,
  navigationBarColor: HOME_NAVIGATION_BAR_COLOR,
  statusBarContentColor: HOME_SYSTEM_BAR_CONTENT_COLOR_DARK,
  navigationBarContentColor: HOME_SYSTEM_BAR_CONTENT_COLOR_DARK
};

/**
 * Player-page system bar properties. The player canvas is dark video, so the bar
 * content has to be light. Home sets a dark content colour and it was being left
 * in place on the player page, which rendered the clock and notification icons as
 * dark shapes on black -- visible in
 * validation-artifacts/v43-20260919/v432_player_hidden.jpeg. This matters even
 * though the bars are meant to be hidden: hiding only takes effect while the
 * window is in FULL_SCREEN (1) or MAXIMIZE (2) status, and in freeform MAXIMIZE
 * the status bar is displayed by design, so a transparent bar colour alone is not
 * enough for legibility.
 */
const PLAYER_STATUS_BAR_COLOR: string = '#00000000';
const PLAYER_NAVIGATION_BAR_COLOR: string = '#00000000';
const PLAYER_SYSTEM_BAR_CONTENT_COLOR: string = '#FFE5E5E5';
const PLAYER_SYSTEM_BAR_PROPERTIES: window.SystemBarProperties = {
  statusBarColor: PLAYER_STATUS_BAR_COLOR,
  navigationBarColor: PLAYER_NAVIGATION_BAR_COLOR,
  statusBarContentColor: PLAYER_SYSTEM_BAR_CONTENT_COLOR,
  navigationBarContentColor: PLAYER_SYSTEM_BAR_CONTENT_COLOR
};

/**
 * Upper bound on a single window operation. See enqueue() for why this is bounded.
 */
const WINDOW_OPERATION_TIMEOUT_MS: number = 1500;

// Operation ids, recorded when an operation times out so the log names the culprit.
const OP_SET_BRIGHTNESS: number = 1;
const OP_SET_ORIENTATION: number = 2;
const OP_HOME_WINDOW_STATE: number = 3;
const OP_SET_FULLSCREEN: number = 4;
const OP_SET_SYSTEM_BARS: number = 5;
const OP_RESTORE: number = 6;
const OP_SET_VOLUME: number = 7;
const OP_SET_DARK_SURFACE_BARS: number = 8;


interface WindowStateBeforePlayer {
  readonly brightness: number;
  readonly orientation: window.Orientation;
}

let installedControls: WindowSystemControls | undefined = undefined;

/**
 * Publishes the main-window adapter for the pages to use.
 *
 * This is deliberately a module-level accessor rather than an AppStorage entry. A
 * WindowSystemControls placed in a storage is copied, and the copy keeps the methods
 * (they live on the prototype) while losing the live internals: on device the page's
 * copy had an `operationTail` that was not a thenable, so the first enqueue() from a
 * page threw before it could schedule anything. Every window request issued from the
 * player page then failed silently -- the bars never followed the controls, and the
 * serialised queue never advanced again. The ability's own calls kept working, which
 * is what made it look like only the player page was affected.
 *
 * There is exactly one main window per ability, so a module-level accessor is both
 * simpler and correct. Pages still see only the SystemControls interface.
 */
export function installWindowSystemControls(controls: WindowSystemControls): void {
  installedControls = controls;
}

/** Keeps the screen on while a server-to-local transfer is running; no-op if no window adapter is installed. */
export function setTransferKeepScreenOn(enabled: boolean): void {
  if (installedControls !== undefined) installedControls.setTransferKeepScreenOn(enabled);
}

/** Switches system bars to light-on-dark while an always-dark immersive page is visible. */
export function enterDarkSurfaceBars(): void {
  if (installedControls !== undefined) installedControls.enterDarkSurfaceBars();
}

/** Releases one dark-surface bar claim and restores Home bar colours when none remain and PlayerPage is inactive. */
export function leaveDarkSurfaceBars(): void {
  if (installedControls !== undefined) installedControls.leaveDarkSurfaceBars();
}

/** The installed adapter, or an explicit unavailable stub when there is none. */
export function systemControlsForPage(): SystemControls {
  return installedControls !== undefined ? installedControls : new UnavailableSystemControls();
}

/**
 * Main-window adapter for the formal PlayerPage. It owns only public Window
 * APIs and keeps the pre-player state so leaving the page is reversible.
 */
export class WindowSystemControls implements SystemControls {
  private readonly targetWindow: window.Window;
  private readonly initialState: WindowStateBeforePlayer;
  private readonly avoidAreaChangeListener: Callback<window.AvoidAreaOptions>;
  private homeInsetsTracking: boolean = false;
  private currentLayoutFullScreen: boolean;
  /**
   * Last requested system-bar visibility. The Home shell always shows both bars, so
   * the session starts from visible. Kept so repeated requests from the control
   * layer's own show/hide cycle do not each issue window calls.
   */
  private systemBarsVisible: boolean = true;
  private operationTail: Promise<void> = Promise.resolve();
  private homeDark: boolean = false;
  // False while the player or a dark immersive detail page owns the bar colours, so a colour-mode change leaves them alone.
  private onHome: boolean = true;
  private darkSurfaceDepth: number = 0;
  private inPlayer: boolean = false;

  constructor(targetWindow: window.Window) {
    this.targetWindow = targetWindow;
    this.avoidAreaChangeListener = (_options: window.AvoidAreaOptions): void => {
      this.publishHomeInsets('avoid-area-change');
    };
    const properties: window.WindowProperties = targetWindow.getWindowProperties();
    this.initialState = {
      brightness: properties.brightness,
      orientation: targetWindow.getPreferredOrientation()
    };
    this.currentLayoutFullScreen = properties.isLayoutFullScreen;
  }

  startHomeInsetsTracking(): void {
    if (this.homeInsetsTracking) return;
    this.homeInsetsTracking = true;
    try {
      this.targetWindow.on('avoidAreaChange', this.avoidAreaChangeListener);
      this.publishHomeInsets('initial');
    } catch (error) {
      this.homeInsetsTracking = false;
      this.recordFailure(error as Object);
    }
  }

  stopHomeInsetsTracking(): void {
    if (!this.homeInsetsTracking) return;
    try {
      this.targetWindow.off('avoidAreaChange', this.avoidAreaChangeListener);
    } catch (error) {
      this.recordFailure(error as Object);
    }
    this.homeInsetsTracking = false;
  }

  async readCurrentLevels(): Promise<SystemControlLevels> {
    let brightnessPercent: number | undefined = undefined;
    try {
      const brightness: number = this.targetWindow.getWindowProperties().brightness;
      if (brightness >= 0 && brightness <= 1) brightnessPercent = Math.round(brightness * 100);
    } catch (error) {
      this.recordFailure(error as Object);
    }

    let volumePercent: number | undefined = undefined;
    try {
      const volumeManager: audio.AudioVolumeManager = audio.getAudioManager().getVolumeManager();
      try {
        const appVolume: number = await volumeManager.getAppVolumePercentage();
        if (appVolume >= 0 && appVolume <= 100) return { brightnessPercent, volumePercent: appVolume };
      } catch (_) {
        // Use the media stream volume when app volume is unavailable.
      }
      const usage: audio.StreamUsage = audio.StreamUsage.STREAM_USAGE_MUSIC;
      const current: number = volumeManager.getVolumeByStream(usage);
      const maximum: number = volumeManager.getMaxVolumeByStream(usage);
      if (maximum > 0) volumePercent = Math.round((current / maximum) * 100);
    } catch (_) {
      recordDiagnostic({ level: 'warn', category: 'window', eventCode: 'WINDOW_ERROR', state: 'error',
        reasonCode: 'player-state' });
    }
    return { brightnessPercent, volumePercent };
  }

  setVolume(percent: number): Promise<SystemControlResult> {
    const bounded: number = Math.max(0, Math.min(100, Math.round(percent)));
    return this.enqueue(OP_SET_VOLUME, async (): Promise<SystemControlResult> => {
      try {
        const volManager: audio.AudioVolumeManager = audio.getAudioManager().getVolumeManager();
        await volManager.setAppVolumePercentage(bounded);
        return {
          available: true,
          status: `应用音量已设置为 ${bounded}%（无需特权权限）。`
        };
      } catch (_) {
        return { available: false, status: '应用音量设置失败：设备不支持或系统拒绝。' };
      }
    });
  }

  setBrightness(percent: number): Promise<SystemControlResult> {
    const bounded: number = Math.max(0, Math.min(100, percent));
    return this.enqueue(OP_SET_BRIGHTNESS, async (): Promise<SystemControlResult> => {
      try {
        await this.targetWindow.setWindowBrightness(bounded / 100);
        return {
          available: true,
          status: `窗口亮度已设置为 ${bounded}%；0% 为窗口最低亮度，离页恢复进入页面前的亮度。`
        };
      } catch (_) {
        return { available: false, status: '窗口亮度设置失败：系统拒绝或设备不支持。' };
      }
    });
  }

  setOrientation(orientation: PlayerDisplayOrientation): Promise<SystemControlResult> {
    const mapped: window.Orientation = this.mapOrientation(orientation);
    return this.enqueue(OP_SET_ORIENTATION, async (): Promise<SystemControlResult> => {
      try {
        await new Promise<void>((resolve, reject): void => {
          this.targetWindow.setPreferredOrientation(mapped, (error?: BusinessError): void => {
            if (error === undefined || error === null || error.code === 0) resolve();
            else reject(error);
          });
        });
        return {
          available: true,
          status: `窗口方向已设置为 ${this.orientationStatus(orientation)}；离页恢复首页的自动旋转。`
        };
      } catch (_) {
        return { available: false, status: '窗口方向设置失败：系统拒绝或设备不支持。' };
      }
    });
  }

  /** Apply the Home shell state after the main page has been loaded. */
  setHomeColorMode(dark: boolean): void {
    this.homeDark = dark;
    if (this.onHome) void this.applyHomeWindowState();
  }

  enterDarkSurfaceBars(): void {
    this.darkSurfaceDepth += 1;
    if (!this.inPlayer) {
      this.onHome = false;
      void this.applyDarkSurfaceBars();
    }
  }

  leaveDarkSurfaceBars(): void {
    this.darkSurfaceDepth = Math.max(0, this.darkSurfaceDepth - 1);
    if (this.darkSurfaceDepth === 0 && !this.inPlayer) {
      void this.applyHomeWindowState();
    }
  }

  private applyDarkSurfaceBars(): Promise<SystemControlResult> {
    return this.enqueue(OP_SET_DARK_SURFACE_BARS, async (): Promise<SystemControlResult> => {
      try {
        if (this.inPlayer || this.darkSurfaceDepth <= 0) {
          return { available: true, status: '深色沉浸页系统栏状态已跳过。' };
        }
        await this.targetWindow.setWindowSystemBarProperties(HOME_SYSTEM_BAR_PROPERTIES_DARK);
        this.onHome = false;
        return { available: true, status: '已切换为深色沉浸页浅色系统栏文字。' };
      } catch (error) {
        this.recordFailure(error as Object);
        return { available: false, status: '深色沉浸页系统栏设置失败。' };
      }
    });
  }

  applyHomeWindowState(): Promise<SystemControlResult> {
    return this.enqueue(OP_HOME_WINDOW_STATE, async (): Promise<SystemControlResult> => {
      try {
        await this.applyHomeWindowStateInternal();
        return {
          available: true,
          status: '首页已启用沉浸布局；status/navigation 透明显示。'
        };
      } catch (error) {
        this.recordFailure(error as Object);
        return {
          available: false,
          status: '首页沉浸布局设置失败：系统拒绝或设备不支持。'
        };
      }
    });
  }

  setFullscreen(enabled: boolean): Promise<SystemControlResult> {
    this.inPlayer = enabled;
    return this.enqueue(OP_SET_FULLSCREEN, async (): Promise<SystemControlResult> => {
      try {
        if (enabled) {
          await this.targetWindow.setWindowLayoutFullScreen(true);
          this.currentLayoutFullScreen = true;
          this.targetWindow.setImmersiveModeEnabledState(true);
          // Bar visibility is owned by the control layer on the player page (see
          // setSystemBarsVisible): the bars follow the controls, so entering
          // full-screen no longer hides them on its own. Only the layout and the
          // content colour are set here.
          await this.targetWindow.setWindowSystemBarProperties(PLAYER_SYSTEM_BAR_PROPERTIES);
          this.onHome = false;
          this.recordWindowStatus('player-state');
          return { available: true, status: '已请求播放器沉浸布局；系统栏显隐跟随控制层。' };
        }
        await this.applyHomeWindowStateInternal();
        return { available: true, status: '已退出播放器全屏并恢复首页沉浸布局。' };
      } catch (error) {
        this.recordFailure(error as Object);
        this.inPlayer = false;
        let recovered: boolean = false;
        try {
          await this.applyHomeWindowStateInternal();
          recovered = true;
        } catch (recoveryError) {
          this.recordFailure(recoveryError as Object);
        }
        return {
          available: false,
          status: recovered
            ? '全屏设置失败：已恢复首页沉浸布局。'
            : '全屏设置失败：窗口状态未确认，将在离页时再次恢复首页布局。'
        };
      }
    });
  }

  /**
   * Shows or hides the status and navigation bars to follow the player's control
   * layer. This is separate from setFullscreen() on purpose: the window stays in
   * full-screen layout either way, so the video canvas keeps the whole window and
   * hiding the bars never resizes or re-creates the surface.
   */
  setSystemBarsVisible(visible: boolean): Promise<SystemControlResult> {
    if (visible === this.systemBarsVisible) {
      const unchanged: SystemControlResult = {
        available: true,
        status: visible ? '系统栏已随控制层显示。' : '系统栏已随控制层隐藏。'
      };
      return Promise.resolve(unchanged);
    }
    return this.enqueue(OP_SET_SYSTEM_BARS, async (): Promise<SystemControlResult> => {
      try {
        await this.setSpecificSystemBars(visible, visible, visible);
        await this.targetWindow.setWindowSystemBarEnable(visible ? ['status', 'navigation'] : []);
        if (visible) {
          // Applied only when showing: the player's light content colour must be in
          // place before the bars become visible over the dark canvas.
          await this.targetWindow.setWindowSystemBarProperties(PLAYER_SYSTEM_BAR_PROPERTIES);
          this.onHome = false;
        }
        this.systemBarsVisible = visible;
        this.recordWindowStatus('player-state');
        this.publishHomeInsets('avoid-area-change');
        return {
          available: true,
          status: visible ? '系统栏已随控制层显示。' : '系统栏已随控制层隐藏。'
        };
      } catch (error) {
        this.recordFailure(error as Object);
        return { available: false, status: '系统栏显隐设置失败：系统拒绝或设备不支持。' };
      }
    });
  }

  private playerKeepScreenOn: boolean = false;
  private transferKeepScreenOn: boolean = false;
  private appliedKeepScreenOn: boolean = false;

  setKeepScreenOn(enabled: boolean): void {
    this.playerKeepScreenOn = enabled;
    this.syncKeepScreenOn();
  }

  setTransferKeepScreenOn(enabled: boolean): void {
    this.transferKeepScreenOn = enabled;
    this.syncKeepScreenOn();
  }

  private syncKeepScreenOn(): void {
    const desired: boolean = this.playerKeepScreenOn || this.transferKeepScreenOn;
    if (this.appliedKeepScreenOn === desired) return;
    this.appliedKeepScreenOn = desired;
    this.targetWindow.setWindowKeepScreenOn(desired).catch((): void => {
      if (this.appliedKeepScreenOn === desired) this.appliedKeepScreenOn = !desired;
      recordDiagnostic({ level: 'warn', category: 'window', eventCode: 'WINDOW_ERROR', state: 'error',
        reasonCode: 'player-state' });
    });
  }

  restore(): Promise<SystemControlResult> {
    this.setKeepScreenOn(false);
    this.inPlayer = false;
    return this.enqueue(OP_RESTORE, async (): Promise<SystemControlResult> => {
      try {
        await this.targetWindow.setWindowBrightness(this.initialState.brightness);
        await this.applyHomeWindowStateInternal();
        await new Promise<void>((resolve, reject): void => {
          this.targetWindow.setPreferredOrientation(window.Orientation.AUTO_ROTATION_RESTRICTED, (error?: BusinessError): void => {
            if (error === undefined || error === null || error.code === 0) resolve();
            else reject(error);
          });
        });
        return { available: true, status: '已退出播放器并恢复首页沉浸布局；status/navigation 透明显示。' };
      } catch (error) {
        this.recordFailure(error as Object);
        return { available: false, status: '窗口状态恢复失败：未能完成首页沉浸布局或方向恢复。' };
      }
    });
  }

  private async applyHomeWindowStateInternal(): Promise<void> {
    await this.targetWindow.setWindowLayoutFullScreen(true);
    this.currentLayoutFullScreen = true;
    this.targetWindow.setImmersiveModeEnabledState(true);
    await this.setSpecificSystemBars(true, true, true);
    // Keep the aggregate call for devices whose status/navigation policy still
    // follows the legacy API. The individual calls are required for 2-in-1.
    await this.targetWindow.setWindowSystemBarEnable(['status', 'navigation']);
    if (this.darkSurfaceDepth > 0) {
      await this.targetWindow.setWindowSystemBarProperties(HOME_SYSTEM_BAR_PROPERTIES_DARK);
    } else {
      await this.targetWindow.setWindowSystemBarProperties(this.homeDark ? HOME_SYSTEM_BAR_PROPERTIES_DARK : HOME_SYSTEM_BAR_PROPERTIES);
    }
    this.onHome = this.darkSurfaceDepth === 0;
    // The Home shell always shows both bars; leaving the player must restore that
    // state so the control layer's next show/hide cycle starts from a known value.
    this.systemBarsVisible = true;
    this.recordWindowStatus('home-state');
    this.publishHomeInsets('home-state');
  }

  /**
   * Records the observed window status. `setWindowSystemBarEnable([])` and
   * `setSpecificSystemBarEnabled` only take effect in FULL_SCREEN (1) or MAXIMIZE
   * (2) status, and in freeform MAXIMIZE the status bar is displayed by design.
   * The numeric status is recorded so a device run can settle whether the bars can
   * be hidden at all, instead of inferring it from a screenshot. It is stored in
   * `platformCode`, which is the diagnostic field for a numeric platform value.
   */
  private recordWindowStatus(reasonCode: 'home-state' | 'player-state'): void {
    try {
      const status: window.WindowStatusType = this.targetWindow.getWindowStatus();
      recordDiagnostic({
        level: 'debug',
        category: 'window',
        eventCode: 'WINDOW_STATUS',
        state: 'success',
        platformCode: status,
        reasonCode
      });
    } catch (error) {
      this.recordFailure(error as Object);
    }
  }

  private async setSpecificSystemBars(status: boolean, navigation: boolean,
    navigationIndicator: boolean): Promise<void> {
    await this.targetWindow.setSpecificSystemBarEnabled('status', status);
    await this.targetWindow.setSpecificSystemBarEnabled('navigation', navigation);
    await this.targetWindow.setSpecificSystemBarEnabled('navigationIndicator', navigationIndicator);
  }

  private publishHomeInsets(reasonCode: 'initial' | 'avoid-area-change' | 'home-state'): void {
    try {
      const systemArea: window.AvoidArea = this.targetWindow.getWindowAvoidAreaIgnoringVisibility(
        window.AvoidAreaType.TYPE_SYSTEM);
      const navigationArea: window.AvoidArea = this.targetWindow.getWindowAvoidAreaIgnoringVisibility(
        window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR);
      const cutoutArea: window.AvoidArea = this.targetWindow.getWindowAvoidAreaIgnoringVisibility(
        window.AvoidAreaType.TYPE_CUTOUT);
      const uiContext = this.targetWindow.getUIContext();
      const topInsetPx: number = Math.max(0, systemArea.topRect.height, cutoutArea.topRect.height);
      const bottomInsetPx: number = Math.max(systemArea.bottomRect.height, navigationArea.bottomRect.height, cutoutArea.bottomRect.height);
      const leftInsetPx: number = Math.max(0, systemArea.leftRect.width, cutoutArea.leftRect.width);
      const rightInsetPx: number = Math.max(0, systemArea.rightRect.width, cutoutArea.rightRect.width);
      const topInsetVp: number = Math.max(0, uiContext.px2vp(topInsetPx));
      const bottomInsetVp: number = Math.max(0, uiContext.px2vp(bottomInsetPx));
      const leftInsetVp: number = Math.max(0, uiContext.px2vp(leftInsetPx));
      const rightInsetVp: number = Math.max(0, uiContext.px2vp(rightInsetPx));
      // EntryAbility pre-creates these keys before loading HomePage. setOrCreate is
      // used so a window event that arrives before the ability's first write still
      // publishes the real value instead of silently doing nothing.
      AppStorage.setOrCreate('homeTopInsetVp', topInsetVp);
      AppStorage.setOrCreate('homeBottomInsetVp', bottomInsetVp);
      AppStorage.setOrCreate('homeLeftInsetVp', leftInsetVp);
      AppStorage.setOrCreate('homeRightInsetVp', rightInsetVp);
      recordDiagnostic({
        level: 'debug',
        category: 'window',
        eventCode: 'WINDOW_INSETS_UPDATE',
        state: 'success',
        quantity: topInsetPx,
        secondaryQuantity: bottomInsetPx,
        measurement: 'px',
        reasonCode
      });
      recordDiagnostic({
        level: 'debug',
        category: 'window',
        eventCode: 'WINDOW_INSETS_UPDATE',
        state: 'success',
        quantity: Math.round(topInsetVp),
        secondaryQuantity: Math.round(bottomInsetVp),
        measurement: 'vp',
        reasonCode
      });
    } catch (error) {
      this.recordFailure(error as Object);
    }
  }

  private recordFailure(error: Object): void {
    const platformCode: number = (error as BusinessError).code;
    recordDiagnostic({
      level: 'warn',
      category: 'window',
      eventCode: 'WINDOW_ERROR',
      state: 'error',
      platformCode: Number.isSafeInteger(platformCode) ? platformCode : undefined
    });
  }

  private mapOrientation(orientation: PlayerDisplayOrientation): window.Orientation {
    if (orientation === 'landscape') return window.Orientation.AUTO_ROTATION_LANDSCAPE;
    if (orientation === 'portrait') return window.Orientation.PORTRAIT;
    return window.Orientation.AUTO_ROTATION_RESTRICTED;
  }

  private orientationStatus(orientation: PlayerDisplayOrientation): string {
    if (orientation === 'landscape') return '横屏';
    if (orientation === 'portrait') return '竖屏';
    return '自动';
  }

  /**
   * Bounded wait for one window operation. At least one call in the player's
   * enter-full-screen sequence can stay pending forever on this device: the operation
   * never settled, so the serialised queue behind it never ran again and every later
   * window request -- hiding the bars, brightness, orientation, restore -- was
   * silently dropped. Bounding the wait keeps one bad call from wedging the rest, and
   * the timeout is recorded so the failure is visible instead of only absent.
   */
  private enqueue(operationId: number, action: () => Promise<SystemControlResult>): Promise<SystemControlResult> {
    const operation: Promise<SystemControlResult> = this.operationTail.then(action, action);
    const bounded: Promise<SystemControlResult> = new Promise<SystemControlResult>(
      (resolve: (value: SystemControlResult) => void): void => {
        let settled: boolean = false;
        const timer: number = setTimeout((): void => {
          if (settled) return;
          settled = true;
          recordDiagnostic({
            level: 'warn',
            category: 'window',
            eventCode: 'WINDOW_ERROR',
            state: 'error',
            quantity: operationId,
            reasonCode: 'player-state'
          });
          resolve({ available: false, status: '窗口操作超时：系统未在预期时间内返回，已跳过以免阻塞后续操作。' });
        }, WINDOW_OPERATION_TIMEOUT_MS);
        operation.then((result: SystemControlResult): void => {
          if (settled) return;
          settled = true;
          clearTimeout(timer);
          resolve(result);
        }, (): void => {
          if (settled) return;
          settled = true;
          clearTimeout(timer);
          resolve({ available: false, status: '窗口操作失败。' });
        });
      });
    this.operationTail = bounded.then((): void => undefined, (): void => undefined);
    return bounded;
  }
}
