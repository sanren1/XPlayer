import { fileIo as fs } from '@kit.CoreFileKit';
import { CachedImage, POSTER_CACHE_LIMIT, decodeAccess, encodeAccess, isCacheImage, planEviction } from '../media/TmdbModel';

const INDEX_FILE: string = '_access.json';
const FLUSH_MS: number = 10000;
const EVICT_MS: number = 5000;

/**
 * Poster image folder: least-recently-used eviction past POSTER_CACHE_LIMIT. Access times live in memory and reach
 * disk in throttled batches (`_access.json` inside the folder, so clearing the folder clears it too). File names only.
 */
export class PosterCache {
  private static readonly caches: Map<string, PosterCache> = new Map<string, PosterCache>();
  private readonly dir: string;
  private readonly times: Map<string, number> = new Map<string, number>();
  private loaded: Promise<void> | undefined = undefined;
  private cachedFiles: Set<string> | undefined = undefined;
  private cachedFilesLoading: Promise<Set<string>> | undefined = undefined;
  private fileSetGeneration: number = 0;
  private flushTimer: number = -1;
  private evictTimer: number = -1;

  private constructor(dir: string) {
    this.dir = dir;
  }

  static of(dir: string): PosterCache {
    let cache: PosterCache | undefined = PosterCache.caches.get(dir);
    if (cache === undefined) {
      cache = new PosterCache(dir);
      PosterCache.caches.set(dir, cache);
    }
    return cache;
  }

  /** Records a use. Memory only; never touches the disk. */
  touch(name: string): void {
    this.times.set(name, Date.now());
    this.scheduleFlush();
  }

  /** Evicts a few seconds after the last download, so a burst of downloads scans the folder once. */
  scheduleEvict(): void {
    this.invalidateCachedFiles();
    if (this.evictTimer >= 0) return;
    this.evictTimer = setTimeout((): void => {
      this.evictTimer = -1;
      void this.evict();
    }, EVICT_MS);
  }

  /** Lazily caches the directory filename set so layout loads avoid repeated fs.listFile scans. */
  async getCachedFileSet(): Promise<Set<string>> {
    if (this.cachedFiles !== undefined) {
      return this.cachedFiles;
    }
    if (this.cachedFilesLoading !== undefined) {
      return await this.cachedFilesLoading;
    }
    const gen: number = this.fileSetGeneration;
    const loader: Promise<Set<string>> = this.readDirectoryFileSet(gen);
    this.cachedFilesLoading = loader;
    return await loader;
  }

  async hasCachedFile(fileName: string): Promise<boolean> {
    const files: Set<string> = await this.getCachedFileSet();
    return files.has(fileName);
  }

  markCachedFile(fileName: string): void {
    if (this.cachedFiles !== undefined) {
      this.cachedFiles.add(fileName);
    }
  }

  invalidateCachedFiles(): void {
    this.fileSetGeneration += 1;
    this.cachedFiles = undefined;
    this.cachedFilesLoading = undefined;
  }

  private async readDirectoryFileSet(gen: number): Promise<Set<string>> {
    const files: Set<string> = new Set<string>();
    try {
      if (await fs.access(this.dir)) {
        const names: Array<string> = await fs.listFile(this.dir);
        for (const name of names) {
          files.add(name);
        }
      }
    } catch (_) {
      // directory absent or unreadable
    }
    if (this.fileSetGeneration === gen) {
      this.cachedFiles = files;
      this.cachedFilesLoading = undefined;
    }
    return files;
  }

  /** Bytes used by cached images, or undefined when a complete total cannot be read. */
  async usage(): Promise<number | undefined> {
    try {
      if (!(await fs.access(this.dir))) return 0;
      let total: number = 0;
      for (const name of await fs.listFile(this.dir)) {
        if (isCacheImage(name)) total += (await fs.stat(`${this.dir}/${name}`)).size;
      }
      return total;
    } catch (_) {
      return undefined;
    }
  }

  /** Removes the whole folder (images and index). */
  async clear(): Promise<void> {
    clearTimeout(this.flushTimer);
    clearTimeout(this.evictTimer);
    this.flushTimer = -1;
    this.evictTimer = -1;
    this.times.clear();
    this.loaded = undefined;
    this.invalidateCachedFiles();
    try {
      if (await fs.access(this.dir)) await fs.rmdir(this.dir);
    } catch (_) {
      // best effort: leftovers are re-downloaded or overwritten
    }
  }

  private scheduleFlush(): void {
    if (this.flushTimer >= 0) return;
    this.flushTimer = setTimeout((): void => {
      this.flushTimer = -1;
      void this.flush();
    }, FLUSH_MS);
  }

  private load(): Promise<void> {
    if (this.loaded === undefined) {
      this.loaded = (async (): Promise<void> => {
        try {
          const path: string = `${this.dir}/${INDEX_FILE}`;
          if (!(await fs.access(path))) return;
          decodeAccess(await fs.readText(path)).forEach((at: number, name: string): void => {
            if (!this.times.has(name)) this.times.set(name, at);
          });
        } catch (_) {
          // no index yet: modification times stand in
        }
      })();
    }
    return this.loaded;
  }

  private async flush(): Promise<void> {
    await this.load();
    const part: string = `${this.dir}/${INDEX_FILE}.part`;
    try {
      if (!(await fs.access(this.dir))) return;
      const file: fs.File = await fs.open(part, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
      try {
        await fs.write(file.fd, encodeAccess(this.times));
      } finally {
        await fs.close(file);
      }
      await fs.rename(part, `${this.dir}/${INDEX_FILE}`);
    } catch (_) {
      try {
        await fs.unlink(part);
      } catch (_) {
        // best effort
      }
    }
  }

  private async scan(): Promise<Array<CachedImage>> {
    const files: Array<CachedImage> = [];
    try {
      if (!(await fs.access(this.dir))) return files;
      await this.load();
      for (const name of await fs.listFile(this.dir)) {
        if (!isCacheImage(name)) continue;
        try {
          const stat: fs.Stat = await fs.stat(`${this.dir}/${name}`);
          files.push({ name, size: stat.size, accessMs: this.times.get(name) ?? stat.mtime * 1000 });
        } catch (_) {
          // vanished while scanning
        }
      }
    } catch (_) {
      // folder unreadable: nothing to report
    }
    return files;
  }

  private async evict(): Promise<void> {
    const doomed: Array<string> = planEviction(await this.scan(), POSTER_CACHE_LIMIT);
    for (const name of doomed) {
      try {
        await fs.unlink(`${this.dir}/${name}`);
      } catch (_) {
        // already gone
      }
      this.times.delete(name);
      if (this.cachedFiles !== undefined) {
        this.cachedFiles.delete(name);
      }
    }
    if (doomed.length > 0) this.scheduleFlush();
  }
}
