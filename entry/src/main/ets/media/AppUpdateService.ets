import { bundleManager, common, Want } from '@kit.AbilityKit';
import { promptAction, UIContext } from '@kit.ArkUI';
import { http } from '@kit.NetworkKit';
import {
  GITHUB_LATEST_RELEASE_API,
  isNewerVersion,
  parseGitHubReleasePayload,
  ReleaseInfo,
  UpdateCheckResult
} from '../data/AppUpdateModel';
import type { AppPreferences } from '../data/PreferencesModel';
import { showAppUpdateDialog } from '../components/settings/AppUpdateDialog';

const FALLBACK_APP_VERSION: string = '1.1.1';
let autoCheckAttemptedInSession: boolean = false;

export async function getCurrentAppVersion(): Promise<string> {
  try {
    const info: bundleManager.BundleInfo =
      await bundleManager.getBundleInfoForSelf(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
    if (info.versionName !== '') return info.versionName;
  } catch (_) {
    // Fall back to manifest version when bundleManager is unavailable.
  }
  return FALLBACK_APP_VERSION;
}

export async function openExternalUrl(context: common.UIAbilityContext | undefined, url: string): Promise<boolean> {
  if (context === undefined) {
    promptAction.showToast({ message: '无法打开外部浏览器' });
    return false;
  }
  try {
    await context.openLink(url, { appLinkingOnly: false });
    return true;
  } catch (_) {
    try {
      const want: Want = {
        action: 'ohos.want.action.viewData',
        entities: ['entity.system.browsable'],
        uri: url
      };
      await context.startAbility(want);
      return true;
    } catch (_) {
      promptAction.showToast({ message: '未找到可用的浏览器应用' });
      return false;
    }
  }
}

export async function fetchLatestRelease(currentVersion?: string): Promise<UpdateCheckResult> {
  const version: string = currentVersion !== undefined && currentVersion.length > 0
    ? currentVersion : await getCurrentAppVersion();
  const req: http.HttpRequest = http.createHttp();
  try {
    const response: http.HttpResponse = await req.request(GITHUB_LATEST_RELEASE_API, {
      method: http.RequestMethod.GET,
      header: {
        'Accept': 'application/vnd.github+json',
        'User-Agent': `XPlayer-HarmonyOS/${version}`
      },
      connectTimeout: 8000,
      readTimeout: 10000,
      expectDataType: http.HttpDataType.STRING
    });
    if (response.responseCode === 403 || response.responseCode === 429) {
      return { status: 'error', currentVersion: version, message: 'GitHub 接口请求受限，请稍后重试' };
    }
    if (response.responseCode === 404) {
      return { status: 'up-to-date', currentVersion: version, message: `当前已是最新版本 (${version})` };
    }
    if (response.responseCode < 200 || response.responseCode >= 300) {
      return { status: 'error', currentVersion: version, message: `检查更新失败 (HTTP ${response.responseCode})` };
    }
    const raw: string = typeof response.result === 'string' ? response.result : String(response.result ?? '');
    const release: ReleaseInfo | undefined = parseGitHubReleasePayload(raw);
    if (release === undefined) {
      return { status: 'error', currentVersion: version, message: '解析版本信息失败' };
    }
    if (isNewerVersion(release.version, version)) {
      return { status: 'available', currentVersion: version, release };
    }
    return { status: 'up-to-date', currentVersion: version, release, message: `当前已是最新版本 (${version})` };
  } catch (_) {
    return { status: 'error', currentVersion: version, message: '检查更新失败，请检查网络连接' };
  } finally {
    req.destroy();
  }
}

export async function checkAutoAppUpdate(
  ui: UIContext,
  context: common.UIAbilityContext | undefined,
  settings: AppPreferences,
  onIgnoreTag: (tagName: string) => void
): Promise<void> {
  if (autoCheckAttemptedInSession) return;
  if (!(settings.autoCheckUpdate ?? true)) return;
  autoCheckAttemptedInSession = true;
  const result: UpdateCheckResult = await fetchLatestRelease();
  if (result.status !== 'available' || result.release === undefined) return;
  if ((settings.ignoredUpdateTag ?? '') === result.release.tagName) return;
  showAppUpdateDialog(ui, {
    currentVersion: result.currentVersion,
    release: result.release,
    allowIgnore: true,
    onOpenRelease: (): void => { void openExternalUrl(context, result.release!.htmlUrl); },
    onIgnore: (): void => { onIgnoreTag(result.release!.tagName); }
  });
}
