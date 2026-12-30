import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { picker } from '@kit.CoreFileKit';
import fileShare from '@ohos.fileshare';
import fileUri from '@ohos.file.fileuri';
import fs from '@ohos.file.fs';
import { cacheKey } from '../data/MediaInfoModel';
import { localDeletePath } from './LocalDeleteModel';
import { MediaItem } from './MediaItem';
import { findMatchingSubtitleNames, MAX_SIBLING_SUBTITLES, siblingAudioFiles, SiblingAudioFile, subtitleFolderNames } from './LocalSubtitleDiscovery';
import { SavedLocalFolder } from '../data/LocalFolderModel';
import type { SubtitleLanguagePreference } from '../data/PreferencesModel';
import { recordDiagnostic } from '../diagnostics/DiagnosticLog';

export type LocalFolderScanStatus = 'loading' | 'available' | 'empty' | 'permission-required' | 'error';

export interface LocalFolderScanResult {
  readonly status: LocalFolderScanStatus;
  readonly items: Array<MediaItem>;
  readonly message: string;
}

export interface FolderPathListing {
  readonly status: LocalFolderScanStatus;
  readonly basePath: string;
  readonly relativePaths: Array<string>;
  readonly message: string;
}

export interface PickedLocalFolder {
  readonly uri: string;
  readonly title: string;
}

export interface WritableFolder extends PickedLocalFolder {
  readonly path: string;
  readonly persisted?: boolean;
}

/** Single canonical video suffix list: folder scan, file picker and network browse all use it. */
export const VIDEO_SUFFIXES: Array<string> = [
  '.mp4', '.mkv', '.webm', '.mov', '.m4v', '.avi', '.ts', '.m2ts', '.flv', '.wmv', '.mpeg', '.mpg', '.3gp',
  '.mts', '.m2t', '.vob', '.ogv', '.f4v', '.rmvb', '.asf'
];
const UNSUPPORTED_DOCUMENT_URI_CODE: number = 10031;
const DOCUMENT_URI_PREFIX: string = 'file://docs/';

export function displayNameFromUri(uri: string): string {
  const slash: number = uri.lastIndexOf('/');
  const candidate: string = slash >= 0 ? uri.slice(slash + 1) : uri;
  if (candidate.length === 0) return '已授权目录';
  try {
    const decoded: string = decodeURIComponent(candidate);
    return decoded.length > 0 ? decoded : '已授权目录';
  } catch (_) {
    return candidate;
  }
}

function validPickerPath(path: string): boolean {
  return path.length > 1 && path.startsWith('/') && path.indexOf('\u0000') < 0 &&
    !path.split('/').some((segment: string): boolean => segment === '..');
}

function decodedDocumentPath(uri: string): string | undefined {
  if (!uri.startsWith(DOCUMENT_URI_PREFIX) || /[?#]/.test(uri)) return undefined;
  try {
    const path: string = decodeURIComponent('/' + uri.slice(DOCUMENT_URI_PREFIX.length));
    return validPickerPath(path) ? path : undefined;
  } catch (_) {
    return undefined;
  }
}

function enumerablePathFromPickerUri(uri: string): string | undefined {
  const path: string | undefined = decodedDocumentPath(uri);
  return path?.startsWith('/storage/Users/') ? path : undefined;
}

export function resolvePickerPath(uri: string): string | undefined {
  if (decodedDocumentPath(uri) === undefined) return undefined;
  try {
    const path: string = new fileUri.FileUri(uri).path;
    if (path.length > 0) return validPickerPath(path) ? path : undefined;
  } catch (_) {
    // Older document providers can still expose an enumerable picker URI.
  }
  return enumerablePathFromPickerUri(uri);
}

function platformCodeFrom(error: Object): number | undefined {
  const code: number = (error as BusinessError).code;
  return Number.isSafeInteger(code) ? code : undefined;
}

function recordFolderError(platformCode: number | undefined): void {
  recordDiagnostic({ level: 'warn', category: 'picker', eventCode: 'PICKER_ERROR', state: 'error', platformCode });
}

function joinPath(basePath: string, relativePath: string): string {
  const relative: string = relativePath.startsWith('/') ? relativePath : `/${relativePath}`;
  return `${basePath}${relative}`;
}

function fileTitle(relativePath: string): string {
  const slash: number = relativePath.lastIndexOf('/');
  const title: string = slash >= 0 ? relativePath.slice(slash + 1) : relativePath;
  return title.length > 0 ? title : '未命名视频';
}

export function hasSupportedVideoSuffix(name: string): boolean {
  const lowerName: string = name.toLowerCase();
  for (const suffix of VIDEO_SUFFIXES) {
    if (lowerName.endsWith(suffix)) return true;
  }
  return false;
}

function policyFor(uri: string): fileShare.PolicyInfo {
  return { uri, operationMode: fileShare.OperationMode.READ_MODE | fileShare.OperationMode.WRITE_MODE };
}

/** API 26 folder boundary: picker, read-only persistent ACL, and real recursive scan. */
export class LocalFolderRepository {
  private async selectFolderUri(context: common.UIAbilityContext): Promise<string | undefined> {
    const options: picker.DocumentSelectOptions = new picker.DocumentSelectOptions();
    options.selectMode = picker.DocumentSelectMode.FOLDER;
    options.maxSelectNumber = 1;
    const documentPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(context);
    const uris: Array<string> = await documentPicker.select(options);
    return uris.length === 0 || uris[0].length === 0 ? undefined : uris[0];
  }

  async pickFolder(context: common.UIAbilityContext): Promise<PickedLocalFolder | undefined> {
    const uri: string | undefined = await this.selectFolderUri(context);
    if (uri === undefined) return undefined;
    try {
      await fileShare.persistPermission([policyFor(uri)]);
      await fileShare.activatePermission([policyFor(uri)]);
    } catch (error) {
      recordFolderError(platformCodeFrom(error as Object));
      throw new Error('FOLDER_PERMISSION_FAILED');
    }
    return { uri, title: displayNameFromUri(uri) };
  }

  async pickWritableFolder(context: common.UIAbilityContext): Promise<WritableFolder | undefined> {
    const uri: string | undefined = await this.selectFolderUri(context);
    if (uri === undefined) return undefined;
    if (resolvePickerPath(uri) === undefined) throw new Error('FOLDER_PERMISSION_FAILED');
    let persisted: boolean = false;
    try {
      await fileShare.persistPermission([policyFor(uri)]);
      persisted = true;
    } catch (error) {
      recordFolderError(platformCodeFrom(error as Object));
    }
    const path: string = await this.writablePath(uri);
    return { uri, title: displayNameFromUri(uri), path, persisted };
  }

  async hasActiveReadPermission(folder: SavedLocalFolder): Promise<boolean> {
    try {
      const policy: fileShare.PolicyInfo = { uri: folder.uri, operationMode: fileShare.OperationMode.READ_MODE };
      const result: Array<boolean> = await fileShare.checkPersistentPermission([policy]);
      if (result.length === 0 || !result[0]) return false;
      await fileShare.activatePermission([policy]);
      return true;
    } catch (error) {
      recordFolderError(platformCodeFrom(error as Object));
      return false;
    }
  }

  async revokeReadPermission(folder: SavedLocalFolder): Promise<void> {
    try {
      await fileShare.revokePermission([policyFor(folder.uri)]);
    } catch (error) {
      recordFolderError(platformCodeFrom(error as Object));
      throw new Error('FOLDER_REVOKE_FAILED');
    }
  }

  async writablePath(uri: string): Promise<string> {
    const path: string | undefined = resolvePickerPath(uri);
    if (path === undefined) throw new Error('FOLDER_PERMISSION_FAILED');
    try { await fileShare.activatePermission([policyFor(uri)]); }
    catch (error) { recordFolderError(platformCodeFrom(error as Object)); }
    // Fast path: POSIX write check avoids touching the directory when supported.
    try {
      if (await fs.access(path, fs.AccessModeType.WRITE)) return path;
    } catch (error) {
      recordFolderError(platformCodeFrom(error as Object));
    }
    // Picker-granted HMDFS/FUSE paths can report false/EACCES on fs.access(W_OK) even when writable.
    if (await this.probeWritable(path)) return path;
    throw new Error('FOLDER_PERMISSION_FAILED');
  }

  private async probeWritable(path: string): Promise<boolean> {
    if (typeof fs.open !== 'function') return false;
    const base: string = path.replace(/\/+$/, '');
    const probe: string = `${base}/.xplayer_write_probe_${Date.now()}_${Math.floor(Math.random() * 1000000)}`;
    let opened: fs.File | undefined = undefined;
    try {
      opened = await fs.open(probe, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
      return true;
    } catch (error) {
      recordFolderError(platformCodeFrom(error as Object));
      return false;
    } finally {
      if (opened !== undefined) {
        try { await fs.close(opened); } catch (_) {}
        try { await fs.unlink(probe); } catch (_) {}
      }
    }
  }

  async deleteLocalEntry(uri: string, relativePath: string, isDirectory: boolean, cacheDir: string): Promise<void> {
    const basePath: string | undefined = enumerablePathFromPickerUri(uri);
    if (basePath === undefined) throw new Error('FOLDER_PERMISSION_FAILED');
    try { await fileShare.activatePermission([policyFor(uri)]); }
    catch (_) { throw new Error('FOLDER_PERMISSION_FAILED'); }
    const target: string | undefined = localDeletePath(basePath.replace(/\/+$/, ''), relativePath.replace(/^\//, ''));
    if (target === undefined) throw new Error('LOCAL_DELETE_INVALID');
    try {
      let parent: string = target.slice(0, target.lastIndexOf('/'));
      while (parent.startsWith(basePath)) {
        if ((await fs.lstat(parent)).isSymbolicLink()) throw new Error('LOCAL_DELETE_INVALID');
        if (parent === basePath) break;
        parent = parent.slice(0, parent.lastIndexOf('/'));
      }
      const stat: fs.Stat = await fs.lstat(target);
      if (isDirectory !== stat.isDirectory() || stat.isSymbolicLink()) throw new Error('LOCAL_DELETE_INVALID');
      const thumbnailKeys: Array<string> = [];
      const videos: Array<string> = isDirectory ? (await fs.listFile(target, { recursion: true }))
        .filter((child: string): boolean => hasSupportedVideoSuffix(child))
        .map((child: string): string => joinPath(target, child)) : [target];
      for (const path of videos) {
        const item: fs.Stat | undefined = await fs.lstat(path).catch((): undefined => undefined);
        if (item?.isFile()) thumbnailKeys.push(cacheKey(fileUri.getUriFromPath(path), item.mtime, item.size));
      }
      if (isDirectory) await fs.rmdir(target);
      else await fs.unlink(target);
      for (const key of thumbnailKeys) {
        await fs.unlink(cacheDir + '/thumbs/' + key + '.jpg').catch((): void => {});
        await fs.unlink(cacheDir + '/thumbs/' + key + '.json').catch((): void => {});
      }
    } catch (error) {
      if (platformCodeFrom(error as Object) === 13900012) throw new Error('FOLDER_PERMISSION_FAILED');
      throw new Error('LOCAL_DELETE_FAILED');
    }
  }

  uriFor(basePath: string, relativePath: string): string {
    const mediaPath: string = joinPath(basePath, relativePath);
    const uri: string = fileUri.getUriFromPath(mediaPath);
    return uri;
  }

  async scan(folder: SavedLocalFolder): Promise<LocalFolderScanResult> {
    const listing: FolderPathListing = await this.listVideoPaths(folder);
    if (listing.status !== 'available') {
      return { status: listing.status, items: [], message: listing.message };
    }
    try {
      const items: Array<MediaItem> = listing.relativePaths.map((relativePath: string): MediaItem => {
        const uri: string = this.uriFor(listing.basePath, relativePath);
        return { id: uri, uri, title: fileTitle(relativePath) };
      });
      return { status: 'available', items, message: '' };
    } catch (error) {
      recordFolderError(platformCodeFrom(error as Object));
      return { status: 'error', items: [], message: '目录读取失败；授权可能已失效，请重新授权。' };
    }
  }

  async listVideoPaths(folder: SavedLocalFolder): Promise<FolderPathListing> {
    if (!(await this.hasActiveReadPermission(folder))) {
      return { status: 'permission-required', basePath: '', relativePaths: [], message: '目录授权已失效，请重新授权后继续。' };
    }
    try {
      const basePath: string | undefined = enumerablePathFromPickerUri(folder.uri);
      if (basePath === undefined) {
        recordFolderError(UNSUPPORTED_DOCUMENT_URI_CODE);
        return { status: 'error', basePath: '', relativePaths: [], message: '目录读取失败；当前目录 URI 不受支持，请重新授权。' };
      }
      // No filter.suffix: its case sensitivity is undocumented; hasSupportedVideoSuffix below is case-insensitive.
      const listed: Array<string> = await fs.listFile(basePath, { recursion: true });
      const relativePaths: Array<string> = listed
        .filter((relativePath: string): boolean => hasSupportedVideoSuffix(relativePath))
        .map((relativePath: string): string => relativePath.startsWith('/') ? relativePath : `/${relativePath}`);
      return {
        status: relativePaths.length > 0 ? 'available' : 'empty',
        basePath,
        relativePaths,
        message: relativePaths.length > 0 ? '' : '已授权目录中没有找到支持的视频文件。'
      };
    } catch (error) {
      recordFolderError(platformCodeFrom(error as Object));
      return { status: 'error', basePath: '', relativePaths: [], message: '目录读取失败；授权可能已失效，请重新授权。' };
    }
  }
}

/** Finds matching subtitle URIs beside the video and in its subtitle sub-folders (one level down). */
export async function findSiblingSubtitleUris(
  videoUri: string,
  priority: ReadonlyArray<SubtitleLanguagePreference> = []
): Promise<Array<string>> {
  const videoPath: string | undefined = enumerablePathFromPickerUri(videoUri);
  if (videoPath === undefined) return [];
  const slash: number = videoPath.lastIndexOf('/');
  if (slash <= 0 || slash >= videoPath.length - 1) return [];
  const parentDir: string = videoPath.slice(0, slash);
  const videoName: string = videoPath.slice(slash + 1);
  try {
    const entries: Array<string> = await fs.listFile(parentDir, { recursion: false });
    const names: Array<string> = entries.slice();
    for (const dir of subtitleFolderNames(videoName, entries)) {
      if (!(await fs.stat(joinPath(parentDir, dir)).then((stat: fs.Stat): boolean => stat.isDirectory(), (): boolean => false))) continue;
      const inner: Array<string> = await fs.listFile(joinPath(parentDir, dir), { recursion: false }).catch((): Array<string> => []);
      for (const name of inner) names.push(`${dir}/${name}`);
    }
    // The .sub of a VobSub pair stays next to its .idx; only the .idx is handed to mpv.
    return findMatchingSubtitleNames(videoName, names, priority, MAX_SIBLING_SUBTITLES, {
      folderName: parentDir.slice(parentDir.lastIndexOf('/') + 1),
      onlyVideo: entries.filter((name: string): boolean => hasSupportedVideoSuffix(name)).length === 1
    }).map((name: string): string => fileUri.getUriFromPath(joinPath(parentDir, name)));
  } catch (_) {
    return [];
  }
}

export async function findSiblingAudioUris(videoUri: string): Promise<Array<SiblingAudioFile>> {
  const candidates: Array<SiblingAudioFile> = await findLocalSiblings(videoUri, siblingAudioFiles);
  const files: Array<SiblingAudioFile> = [];
  for (const candidate of candidates) {
    if (await fs.stat(candidate.location).then((stat: fs.Stat): boolean => stat.isFile(), (): boolean => false)) {
      files.push(candidate);
    }
  }
  return files;
}

async function findLocalSiblings(videoUri: string,
  match: (name: string, entries: ReadonlyArray<string>) => Array<string>): Promise<Array<SiblingAudioFile>> {
  const videoPath: string | undefined = enumerablePathFromPickerUri(videoUri);
  if (videoPath === undefined) return [];
  const slash: number = videoPath.lastIndexOf('/');
  if (slash <= 0 || slash >= videoPath.length - 1) return [];
  const parentDir: string = videoPath.slice(0, slash);
  const videoName: string = videoPath.slice(slash + 1);
  try {
    const entries: Array<string> = await fs.listFile(parentDir, { recursion: false });
    return match(videoName, entries).map((name: string): SiblingAudioFile =>
      ({ name, location: fileUri.getUriFromPath(joinPath(parentDir, name)) }));
  } catch (_) {
    return [];
  }
}
