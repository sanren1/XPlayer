import { fileIo as fs } from '@kit.CoreFileKit';
import cryptoFramework from '@ohos.security.cryptoFramework';
import util from '@ohos.util';
import { SavedServer } from '../data/ServerModel';
import { AsyncLimiter } from './TmdbModel';
import { buildImageUrl, buildMediaServerBaseUrl } from './MediaServerCore';
import { MediaServerClient } from './MediaServerClient';

export const MEDIA_SERVER_IMAGE_DIR: string = 'media-server-img';

const MAX_CONCURRENT_DOWNLOADS: number = 4;
const MAX_IMAGE_BYTES: number = 10 * 1024 * 1024;

async function sha256Hex(input: string): Promise<string> {
  const md: cryptoFramework.Md = cryptoFramework.createMd('SHA256');
  const bytes: Uint8Array = new util.TextEncoder().encode(input);
  await md.update({ data: bytes });
  const digest: cryptoFramework.DataBlob = await md.digest();
  return Array.from(digest.data)
    .map((byte: number): string => byte.toString(16).padStart(2, '0'))
    .join('');
}

/**
 * Local disk cache for Jellyfin/Emby artwork.
 * Cache filenames are SHA-256 hashes of opaque identifiers and never include hosts, URLs, or tokens.
 */
export class MediaServerImageCache {
  private readonly dir: string;
  private readonly client: MediaServerClient;
  private readonly limiter: AsyncLimiter = new AsyncLimiter(MAX_CONCURRENT_DOWNLOADS);
  private readonly inFlight: Map<string, Promise<string | undefined>> = new Map<string, Promise<string | undefined>>();

  private readonly peekPaths: Map<string, string> = new Map<string, string>();

  constructor(cacheDir: string, client?: MediaServerClient) {
    this.dir = `${cacheDir}/${MEDIA_SERVER_IMAGE_DIR}`;
    this.client = client ?? new MediaServerClient();
  }

  private static peekKey(serverId: string, itemId: string, kind: string, maxWidth: number, tag?: string): string {
    const safeWidth: number = Number.isFinite(maxWidth) && maxWidth > 0 ? Math.round(maxWidth) : 400;
    return `${serverId}|${itemId}|${kind}|${tag ?? ''}|${safeWidth}`;
  }

  /** Synchronous in-memory lookup of a previously resolved image path. */
  peek(
    serverId: string,
    itemId: string,
    kind: 'Primary' | 'Backdrop' | 'Thumb',
    maxWidth: number,
    tag?: string
  ): string | undefined {
    return this.peekPaths.get(MediaServerImageCache.peekKey(serverId, itemId, kind, maxWidth, tag));
  }

  clear(): void {
    this.peekPaths.clear();
  }

  async resolve(
    server: SavedServer,
    token: string,
    itemId: string,
    kind: 'Primary' | 'Backdrop' | 'Thumb',
    maxWidth: number,
    tag?: string
  ): Promise<string | undefined> {
    const safeWidth: number = Number.isFinite(maxWidth) && maxWidth > 0 ? Math.round(maxWidth) : 400;
    const keyInput: string = `${server.id}|${itemId}|${kind}|${tag ?? ''}|${safeWidth}`;
    let fileName: string;
    try {
      fileName = `${await sha256Hex(keyInput)}.img`;
    } catch (_) {
      return undefined;
    }

    const target: string = `${this.dir}/${fileName}`;
    const peekKey: string = MediaServerImageCache.peekKey(server.id, itemId, kind, safeWidth, tag);
    try {
      if (await fs.access(target)) {
        this.peekPaths.set(peekKey, target);
        return target;
      }
    } catch (_) {
      // Not cached yet.
    }

    const existing: Promise<string | undefined> | undefined = this.inFlight.get(fileName);
    if (existing !== undefined) {
      return existing;
    }

    const task: Promise<string | undefined> = this.limiter.run(async (): Promise<string | undefined> => {
      try {
        if (await fs.access(target)) {
          this.peekPaths.set(peekKey, target);
          return target;
        }
      } catch (_) {
        // Proceed to download.
      }

      const baseUrl: string = buildMediaServerBaseUrl(server);
      const url: string = buildImageUrl(baseUrl, itemId, kind, safeWidth, tag);
      let bytes: ArrayBuffer;
      try {
        bytes = await this.client.downloadBinary(server, token, url, MAX_IMAGE_BYTES);
      } catch (_) {
        return undefined;
      }
      if (bytes.byteLength <= 0) {
        return undefined;
      }

      const tmpPath: string = `${target}.tmp`;
      try {
        try {
          await fs.mkdir(this.dir);
        } catch (_) {
          // Directory already exists.
        }
        const file: fs.File = await fs.open(tmpPath, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
        try {
          await fs.write(file.fd, bytes);
        } finally {
          await fs.close(file);
        }
        await fs.rename(tmpPath, target);
        this.peekPaths.set(peekKey, target);
        return target;
      } catch (_) {
        try {
          await fs.unlink(tmpPath);
        } catch (_) {
          // Best-effort cleanup.
        }
        return undefined;
      }
    }).finally((): void => {
      this.inFlight.delete(fileName);
    });

    this.inFlight.set(fileName, task);
    return task;
  }

  static async clearAll(cacheDir: string): Promise<void> {
    const dir: string = `${cacheDir}/${MEDIA_SERVER_IMAGE_DIR}`;
    try {
      if (await fs.access(dir)) {
        await fs.rmdir(dir);
      }
    } catch (_) {
      // Best-effort cleanup.
    }
  }

  static async cacheBytes(cacheDir: string): Promise<number> {
    const dir: string = `${cacheDir}/${MEDIA_SERVER_IMAGE_DIR}`;
    try {
      if (!(await fs.access(dir))) {
        return 0;
      }
      let total: number = 0;
      const entries: Array<string> = await fs.listFile(dir);
      for (let i: number = 0; i < entries.length; i++) {
        try {
          const stat: fs.Stat = await fs.stat(`${dir}/${entries[i]}`);
          if (stat.isFile()) {
            total += stat.size;
          }
        } catch (_) {
          // Entry vanished while scanning.
        }
      }
      return total;
    } catch (_) {
      return 0;
    }
  }
}
