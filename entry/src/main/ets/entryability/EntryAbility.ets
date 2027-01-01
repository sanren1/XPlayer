import { AbilityConstant, Configuration, ConfigurationConstant, UIAbility, Want } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { WindowSystemControls, installWindowSystemControls } from '../player/WindowSystemControls';
import { beginDiagnosticSession, recordDiagnostic } from '../diagnostics/DiagnosticLog';
import { setPlayerAbilityBackground } from '../player/PlayerAvSessionAdapter';
import { cleanBtDownloadCache } from '../media/BtDownloadManager';
import torrentNapi from 'libxplayer_torrent.so';

export default class EntryAbility extends UIAbility {
  private windowSystemControls: WindowSystemControls | undefined = undefined;

  private applyPendingOpenSection(want: Want | undefined): void {
    const section: Object | undefined = want?.parameters?.['openSection'];
    if (section === 'bt-downloads') {
      AppStorage.setOrCreate('pendingOpenSection', 'bt-downloads');
    }
  }

  onCreate(want: Want, _launchParam: AbilityConstant.LaunchParam): void {
    this.applyPendingOpenSection(want);
  }

  onNewWant(want: Want, _launchParam: AbilityConstant.LaunchParam): void {
    this.applyPendingOpenSection(want);
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    void cleanBtDownloadCache(this.context.cacheDir);
    beginDiagnosticSession();
    recordDiagnostic({ level: 'info', category: 'app', eventCode: 'APP_STAGE_CREATE' });
    // Window state is published through AppStorage rather than through a LocalStorage
    // handed to loadContent. A LocalStorage passed that way does become the
    // stage-shared instance -- on device UIContext.getSharedLocalStorage() returned
    // exactly the values written here -- but the pages' @LocalStorageLink bindings
    // did not attach to it: at the same instant the page resolved homeTopInsetVp to 0
    // while the shared instance held 39. The ArkTS compiler flags the same thing with
    // "'@Entry' should have a parameter, like '@Entry (storage)'". AppStorage is a
    // process-wide singleton keyed by name, so the ability and the pages cannot end up
    // holding different instances.
    AppStorage.setOrCreate('homeTopInsetVp', 0);
    AppStorage.setOrCreate('homeBottomInsetVp', 0);
    const controls: WindowSystemControls = new WindowSystemControls(windowStage.getMainWindowSync());
    this.windowSystemControls = controls;
    // The adapter is handed over through a module-level accessor, not a storage: see
    // installWindowSystemControls for why a stored instance does not survive.
    installWindowSystemControls(controls);
    controls.setHomeColorMode(this.context.config.colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK);
    controls.startHomeInsetsTracking();
    windowStage.loadContent('pages/HomePage').then(
      (): void => { void controls.applyHomeWindowState(); },
      (): void => { void controls.applyHomeWindowState(); }
    );
  }

  onConfigurationUpdate(config: Configuration): void {
    this.windowSystemControls?.setHomeColorMode(config.colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK);
  }

  onBackground(): void {
    setPlayerAbilityBackground(true);
  }

  onForeground(): void {
    setPlayerAbilityBackground(false);
    try {
      torrentNapi.refreshNetwork();
    } catch (_) {
      // Safe no-op when torrent engine is not initialized.
    }
  }

  onWindowStageDestroy(): void {
    this.windowSystemControls?.stopHomeInsetsTracking();
    this.windowSystemControls = undefined;
    recordDiagnostic({ level: 'info', category: 'app', eventCode: 'APP_STAGE_DESTROY' });
  }
}
