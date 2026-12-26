import { util } from '@kit.ArkTS';
import { fileIo as fs } from '@kit.CoreFileKit';
import { http } from '@kit.NetworkKit';
import { fetchBtHttp } from './BtHttp';
import { sanitizeBtTrackerUrl } from './TrackerListModel';
import {
  MAX_ONLINE_SUBTITLE_BYTES,
  MAX_ONLINE_SUBTITLE_JSON_BYTES,
  OnlineSubtitleItem,
  OnlineSubtitleSearchContext,
  buildOpenSubtitlesV3Url,
  buildXunleiSubtitleUrl,
  looksLikeHtmlErrorPage,
  parseOpenSubtitlesV3,
  parseXunleiSubtitles,
  rankOnlineSubtitles
} from './OnlineSubtitleModel';

export const ONLINE_SUB_DIR: string = 'online-subs';
export const ONLINE_SUB_CACHE_LIMIT_BYTES: number = 50 * 1024 * 1024;

const SEARCH_TIMEOUT_MS: number = 10000;
const DOWNLOAD_TIMEOUT_MS: number = 12000;

export interface OnlineSubtitleSearchResult {
  readonly items: Array<OnlineSubtitleItem>;
  readonly failedSources: Array<string>;
}

interface CacheFileEntry {
  readonly path: string;
  readonly size: number;
  readonly mtime: number;
}

function stableUrlHash(url: string): string {
  let h1: number = 0x811c9dc5;
  let h2: number = 0x01000193;
  for (let i: number = 0; i < url.length; i++) {
    const ch: number = url.charCodeAt(i);
    h1 ^= ch;
    h1 = Math.imul(h1, 0x01000193);
    h2 ^= ch ^ (i & 0xff);
    h2 = Math.imul(h2, 0x85ebca6b);
  }
  return `${(h1 >>> 0).toString(16).padStart(8, '0')}${(h2 >>> 0).toString(16).padStart(8, '0')}`;
}

function decodeSubtitleBytesToUtf8(bytes: Uint8Array): string {
  if (bytes.byteLength >= 3 && bytes[0] === 0xef && bytes[1] === 0xbb && bytes[2] === 0xbf) {
    return util.TextDecoder.create('utf-8', { fatal: false, ignoreBOM: true }).decodeToString(bytes);
  }
  if (bytes.byteLength >= 2 && bytes[0] === 0xff && bytes[1] === 0xfe) {
    return util.TextDecoder.create('utf-16le', { fatal: false, ignoreBOM: true }).decodeToString(bytes);
  }
  if (bytes.byteLength >= 2 && bytes[0] === 0xfe && bytes[1] === 0xff) {
    return util.TextDecoder.create('utf-16be', { fatal: false, ignoreBOM: true }).decodeToString(bytes);
  }
  try {
    return util.TextDecoder.create('utf-8', { fatal: true, ignoreBOM: true }).decodeToString(bytes);
  } catch (_) {
    return util.TextDecoder.create('gb18030', { fatal: false, ignoreBOM: true }).decodeToString(bytes);
  }
}

async function ensureDir(dir: string): Promise<void> {
  try {
    if (!(await fs.access(dir))) {
      await fs.mkdir(dir);
    }
  } catch (_) {
    try {
      await fs.mkdir(dir);
    } catch (_) {
      // Directory may have been created concurrently.
    }
  }
}

async function trimCacheDir(dir: string, limitBytes: number): Promise<void> {
  try {
    if (!(await fs.access(dir))) return;
    const names: Array<string> = await fs.listFile(dir);
    const entries: Array<CacheFileEntry> = [];
    let total: number = 0;
    for (let i: number = 0; i < names.length; i++) {
      const name: string = names[i];
      const fullPath: string = `${dir}/${name}`;
      try {
        const stat: fs.Stat = await fs.stat(fullPath);
        if (!stat.isFile()) continue;
        if (name.endsWith('.part')) {
          try { await fs.unlink(fullPath); } catch (_) {}
          continue;
        }
        entries.push({ path: fullPath, size: stat.size, mtime: stat.mtime });
        total += stat.size;
      } catch (_) {
        // Ignore vanished entries.
      }
    }
    if (total <= limitBytes) return;
    entries.sort((a: CacheFileEntry, b: CacheFileEntry): number => a.mtime - b.mtime);
    for (let i: number = 0; i < entries.length && total > limitBytes; i++) {
      try {
        await fs.unlink(entries[i].path);
        total -= entries[i].size;
      } catch (_) {
        // Best-effort eviction.
      }
    }
  } catch (_) {
    // Best-effort eviction.
  }
}

export class OnlineSubtitleService {
  static async search(query: string, ctx: OnlineSubtitleSearchContext): Promise<OnlineSubtitleSearchResult> {
    const trimmedQuery: string = query.trim();
    const xunleiUrl: string | undefined = trimmedQuery.length > 0 ? buildXunleiSubtitleUrl(trimmedQuery) : undefined;
    const imdbId: string = ctx.imdbId?.trim() ?? '';
    const openSubUrl: string | undefined = imdbId.length > 0
      ? buildOpenSubtitlesV3Url(imdbId, ctx.season, ctx.episode)
      : undefined;

    const failedSources: Array<string> = [];
    const collected: Array<OnlineSubtitleItem> = [];
    const tasks: Array<Promise<void>> = [];

    if (xunleiUrl !== undefined) {
      tasks.push(
        fetchBtHttp(xunleiUrl, http.HttpDataType.STRING, MAX_ONLINE_SUBTITLE_JSON_BYTES, SEARCH_TIMEOUT_MS)
          .then((data: string | ArrayBuffer): void => {
            if (typeof data !== 'string') {
              failedSources.push('迅雷字幕');
              return;
            }
            const parsed: Array<OnlineSubtitleItem> = parseXunleiSubtitles(data, ctx);
            for (let i: number = 0; i < parsed.length; i++) collected.push(parsed[i]);
          })
          .catch((): void => {
            failedSources.push('迅雷字幕');
          })
      );
    }

    if (openSubUrl !== undefined) {
      tasks.push(
        fetchBtHttp(openSubUrl, http.HttpDataType.STRING, MAX_ONLINE_SUBTITLE_JSON_BYTES, SEARCH_TIMEOUT_MS)
          .then((data: string | ArrayBuffer): void => {
            if (typeof data !== 'string') {
              failedSources.push('OpenSubtitles');
              return;
            }
            const parsed: Array<OnlineSubtitleItem> = parseOpenSubtitlesV3(data, ctx);
            for (let i: number = 0; i < parsed.length; i++) collected.push(parsed[i]);
          })
          .catch((): void => {
            failedSources.push('OpenSubtitles');
          })
      );
    }

    await Promise.all(tasks);
    return {
      items: rankOnlineSubtitles(collected, ctx),
      failedSources
    };
  }

  static async downloadToCache(item: OnlineSubtitleItem, cacheDir: string): Promise<string> {
    const safeUrl: string = sanitizeBtTrackerUrl(item.downloadUrl, '');
    if (safeUrl.length === 0) throw new Error('SUBTITLE_INVALID_URL');

    const dir: string = `${cacheDir}/${ONLINE_SUB_DIR}`;
    await ensureDir(dir);
    const targetPath: string = `${dir}/${stableUrlHash(safeUrl)}.${item.format}`;

    try {
      if (await fs.access(targetPath)) {
        const stat: fs.Stat = await fs.stat(targetPath);
        if (stat.isFile() && stat.size > 0) {
          try { fs.utimes(targetPath, Date.now()); } catch (_) {}
          return targetPath;
        }
      }
    } catch (_) {
      // Cache miss; proceed to download.
    }

    const raw: string | ArrayBuffer = await fetchBtHttp(
      safeUrl,
      http.HttpDataType.ARRAY_BUFFER,
      MAX_ONLINE_SUBTITLE_BYTES,
      DOWNLOAD_TIMEOUT_MS
    );
    if (!(raw instanceof ArrayBuffer) || raw.byteLength === 0) {
      throw new Error('SUBTITLE_EMPTY');
    }
    if (raw.byteLength > MAX_ONLINE_SUBTITLE_BYTES) {
      throw new Error('SUBTITLE_TOO_LARGE');
    }

    const decoded: string = decodeSubtitleBytesToUtf8(new Uint8Array(raw));
    if (decoded.trim().length === 0) {
      throw new Error('SUBTITLE_EMPTY');
    }
    if (looksLikeHtmlErrorPage(decoded)) {
      throw new Error('SUBTITLE_INVALID_CONTENT');
    }

    const utf8Bytes: Uint8Array = new util.TextEncoder().encodeInto(decoded);
    const partPath: string = `${targetPath}.part`;
    let opened: fs.File | undefined = undefined;
    try {
      opened = await fs.open(partPath, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
      await fs.write(opened.fd, utf8Bytes.buffer.slice(utf8Bytes.byteOffset, utf8Bytes.byteOffset + utf8Bytes.byteLength));
      await fs.close(opened);
      opened = undefined;
      await fs.rename(partPath, targetPath);
    } catch (error) {
      if (opened !== undefined) {
        try { await fs.close(opened); } catch (_) {}
      }
      try { await fs.unlink(partPath); } catch (_) {}
      throw error as Error;
    }

    await trimCacheDir(dir, ONLINE_SUB_CACHE_LIMIT_BYTES);
    return targetPath;
  }

  static async cacheUsageBytes(cacheDir: string): Promise<number> {
    const dir: string = `${cacheDir}/${ONLINE_SUB_DIR}`;
    try {
      if (!(await fs.access(dir))) return 0;
      const names: Array<string> = await fs.listFile(dir);
      let total: number = 0;
      for (let i: number = 0; i < names.length; i++) {
        try {
          const stat: fs.Stat = await fs.stat(`${dir}/${names[i]}`);
          if (stat.isFile()) total += stat.size;
        } catch (_) {
          // Entry vanished while scanning.
        }
      }
      return total;
    } catch (_) {
      return 0;
    }
  }

  static async clearCache(cacheDir: string): Promise<void> {
    const dir: string = `${cacheDir}/${ONLINE_SUB_DIR}`;
    try {
      if (await fs.access(dir)) {
        await fs.rmdir(dir);
      }
    } catch (_) {
      // Best-effort cleanup.
    }
  }
}
