import { util } from '@kit.ArkTS';
import { fileIo as fs } from '@kit.CoreFileKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { common } from '@kit.AbilityKit';
import type { SavedServer } from '../data/ServerModel';
import { cleanupCopyJob } from './CopyCleanup';
import { MediaServerClient } from './MediaServerClient';
import {
  MediaServerItem,
  MediaServerMediaSource,
  MediaServerPlaybackInfo,
  MediaServerSubtitleStream,
  buildDownloadUrl,
  buildExternalSubtitleUrl,
  buildMediaServerBaseUrl,
  sanitizeDownloadFileName,
  selectDirectPlaySource
} from './MediaServerCore';
import { NetworkCopyManager, recordCopyFailure } from './NetworkCopyManager';

const SUBTITLE_MAX_BYTES: number = 5 * 1024 * 1024;
const SUPPORTED_SUBTITLE_FORMAT: RegExp = /^(srt|ass|ssa|vtt|sup)$/;
const STAGE_PLAN: number = 1;
const STAGE_OPEN_DST: number = 4;
const STAGE_READ: number = 5;
const STAGE_RENAME: number = 7;

interface PlannedDownloadItem {
  readonly item: MediaServerItem;
  readonly source: MediaServerMediaSource | undefined;
  readonly fileName: string;
  readonly expectedSize: number;
}

function makeTempPartPath(destinationDirPath: string): string {
  const token: string = util.generateRandomUUID().replace(/-/g, '').slice(0, 8);
  return `${destinationDirPath}/.${token}.xplayer.part`;
}

function splitFileStem(fileName: string): string {
  const dotIdx: number = fileName.lastIndexOf('.');
  return dotIdx > 0 ? fileName.slice(0, dotIdx) : fileName;
}

function sanitizeSubtitleLangTag(language: string | undefined): string {
  if (language === undefined) return '';
  const cleaned: string = language.trim().toLowerCase().replace(/[^a-z0-9_-]/g, '');
  return cleaned.length > 0 && cleaned !== 'und' ? cleaned : '';
}

function buildSubtitleFileName(
  videoFileName: string,
  stream: MediaServerSubtitleStream,
  ordinal: number
): string {
  const stem: string = splitFileStem(videoFileName);
  const format: string = stream.format.trim().toLowerCase();
  const lang: string = sanitizeSubtitleLangTag(stream.language);
  const tagParts: Array<string> = [];
  if (lang.length > 0) {
    tagParts.push(lang);
  }
  if (ordinal > 0 || tagParts.length === 0) {
    tagParts.push(`sub${stream.index}`);
  }
  return `${stem}.${tagParts.join('.')}.${format}`;
}

export async function downloadExternalSubtitlesBestEffort(
  server: SavedServer,
  token: string,
  baseUrl: string,
  item: MediaServerItem,
  source: MediaServerMediaSource | undefined,
  videoFileName: string,
  destinationDirPath: string,
  client: MediaServerClient,
  task: NetworkCopyManager
): Promise<void> {
  if (source === undefined || source.subtitleStreams.length === 0) return;
  let ordinal: number = 0;
  for (let i: number = 0; i < source.subtitleStreams.length; i++) {
    if (task.isStopped()) return;
    const stream: MediaServerSubtitleStream = source.subtitleStreams[i];
    if (!stream.isExternal) continue;
    const format: string = stream.format.trim().toLowerCase();
    if (!SUPPORTED_SUBTITLE_FORMAT.test(format)) continue;

    const subName: string = buildSubtitleFileName(videoFileName, stream, ordinal);
    ordinal += 1;
    const targetPath: string = `${destinationDirPath}/${subName}`;
    try {
      if (await fs.access(targetPath)) {
        continue;
      }
      const subUrl: string = buildExternalSubtitleUrl(baseUrl, item.id, source.id, stream);
      const bytes: ArrayBuffer = await client.downloadBinary(server, token, subUrl, SUBTITLE_MAX_BYTES);
      if (bytes.byteLength <= 0 || bytes.byteLength > SUBTITLE_MAX_BYTES || task.isStopped()) {
        continue;
      }
      const tempPath: string = makeTempPartPath(destinationDirPath);
      let tempCreated: boolean = false;
      try {
        const output: fs.File = await fs.open(tempPath, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY);
        tempCreated = true;
        try {
          for (let offset: number = 0; offset < bytes.byteLength;) {
            const slice: ArrayBuffer = offset === 0 ? bytes : bytes.slice(offset);
            const written: number = await fs.write(output.fd, slice);
            if (written <= 0) {
              throw new Error('SUBTITLE_WRITE_FAILED');
            }
            offset += written;
          }
        } finally {
          await fs.close(output);
        }
        if (task.isStopped() || await fs.access(targetPath)) {
          continue;
        }
        await fs.rename(tempPath, targetPath);
        tempCreated = false;
      } finally {
        if (tempCreated) {
          await fs.unlink(tempPath).catch((): void => undefined);
        }
      }
    } catch (_) {
      // Best-effort external subtitle download must never fail the video copy.
    }
  }
}

/**
 * Streams one or more Jellyfin/Emby items (original quality) plus external subtitles into a local folder,
 * reusing NetworkCopyManager.runTracked for background keep-alive, system notification, rate, and cancel UI.
 */
export async function copyMediaServerItemsToLocal(
  context: common.UIAbilityContext,
  server: SavedServer,
  token: string,
  items: ReadonlyArray<MediaServerItem>,
  destinationDirPath: string,
  client?: MediaServerClient,
  ownerKey?: string
): Promise<void> {
  if (items.length === 0) return;
  const effectiveClient: MediaServerClient = client ?? new MediaServerClient();
  const baseUrl: string = buildMediaServerBaseUrl(server);
  const displayName: string = items.length === 1 ? items[0].name : `正在复制 ${items.length} 个文件`;

  await NetworkCopyManager.runTracked(context, displayName, async (task: NetworkCopyManager): Promise<void> => {
    await task.awaitReady();
    const temporaries: Array<string> = [];
    const directories: Array<string> = [];
    let stage: number = STAGE_PLAN;
    try {
      const planned: Array<PlannedDownloadItem> = [];
      let totalBytes: number = 0;
      for (let i: number = 0; i < items.length; i++) {
        if (task.isCancelled()) throw new Error('NETWORK_COPY_CANCELLED');
        const item: MediaServerItem = items[i];
        const info: MediaServerPlaybackInfo = await effectiveClient.getPlaybackInfo(server, token, item.id, 'original');
        if (task.isCancelled()) throw new Error('NETWORK_COPY_CANCELLED');
        const source: MediaServerMediaSource | undefined = selectDirectPlaySource(info.mediaSources);
        const fileName: string = sanitizeDownloadFileName(item, source);
        const expectedSize: number = source !== undefined && Number.isFinite(source.size) && source.size > 0
          ? Math.floor(source.size)
          : 0;
        totalBytes += expectedSize;
        planned.push({ item, source, fileName, expectedSize });
      }

      let copiedBytes: number = 0;
      for (let i: number = 0; i < planned.length; i++) {
        if (task.isCancelled()) throw new Error('NETWORK_COPY_CANCELLED');
        const entry: PlannedDownloadItem = planned[i];
        const targetPath: string = `${destinationDirPath}/${entry.fileName}`;
        if (await fs.access(targetPath)) {
          if (planned.length === 1) {
            throw new Error('MEDIA_SERVER_FILE_EXISTS');
          }
          copiedBytes += entry.expectedSize;
          task.reportProgress({
            name: entry.fileName,
            index: i + 1,
            count: planned.length,
            bytes: copiedBytes,
            total: totalBytes
          });
          continue;
        }

        const tempPath: string = makeTempPartPath(destinationDirPath);
        temporaries.push(tempPath);
        stage = STAGE_OPEN_DST;
        const output: fs.File = await fs.open(tempPath, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY);
        try {
          task.reportProgress({
            name: entry.fileName,
            index: i + 1,
            count: planned.length,
            bytes: copiedBytes,
            total: totalBytes
          });
          stage = STAGE_READ;
          const downloadUrl: string = buildDownloadUrl(baseUrl, entry.item.id);
          try {
            await effectiveClient.downloadToFd(
              server,
              token,
              downloadUrl,
              output.fd,
              (deltaBytes: number): void => {
                copiedBytes += deltaBytes;
                task.reportProgress({
                  name: entry.fileName,
                  index: i + 1,
                  count: planned.length,
                  bytes: copiedBytes,
                  total: totalBytes
                });
              },
              (): boolean => task.isCancelled(),
              entry.expectedSize > 0 ? entry.expectedSize : undefined
            );
          } catch (downloadErr) {
            if (task.isCancelled() || (downloadErr instanceof Error && downloadErr.message === 'NETWORK_CANCELLED')) {
              throw new Error('NETWORK_COPY_CANCELLED');
            }
            throw downloadErr instanceof Error ? downloadErr : new Error('MEDIA_SERVER_DOWNLOAD_FAILED');
          }
        } finally {
          await fs.close(output);
        }

        if (task.isCancelled()) throw new Error('NETWORK_COPY_CANCELLED');
        if (await fs.access(targetPath)) {
          throw new Error('MEDIA_SERVER_FILE_EXISTS');
        }
        stage = STAGE_RENAME;
        await fs.rename(tempPath, targetPath);
        temporaries.pop();

        await downloadExternalSubtitlesBestEffort(
          server,
          token,
          baseUrl,
          entry.item,
          entry.source,
          entry.fileName,
          destinationDirPath,
          effectiveClient,
          task
        );
      }
    } catch (error) {
      await cleanupCopyJob(
        temporaries,
        directories,
        (p: string): Promise<boolean> => fs.access(p),
        (p: string): Promise<void> => fs.unlink(p),
        (p: string): Promise<string[]> => fs.listFile(p),
        (p: string): Promise<void> => fs.rmdir(p)
      );
      const message: string = error instanceof Error ? error.message : '';
      if (message !== 'NETWORK_COPY_CANCELLED' && message !== 'MEDIA_SERVER_FILE_EXISTS') {
        recordCopyFailure(stage, error as Object);
      }
      if (stage === STAGE_OPEN_DST && (error as BusinessError).code === 13900001) {
        throw new Error('FOLDER_WRITE_BLOCKED');
      }
      throw error instanceof Error ? error : new Error('MEDIA_SERVER_COPY_FAILED');
    }
  }, ownerKey);
}
