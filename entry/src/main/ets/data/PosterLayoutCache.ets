import { MediaLibraryIndex } from './MediaLibraryIndex';
import { PosterLayoutSnapshot } from './PosterLayoutCacheModel';

export type { PosterLayoutSnapshot };

/**
 * Facade over MediaLibraryIndex for persistent poster layout snapshots.
 * Keeps existing PosterLayoutCache.of(cacheDir) callers working while routing
 * reads/writes through the unified L1 LRU + SQLite media library index.
 */
export class PosterLayoutCache {
  private static readonly instances: Map<string, PosterLayoutCache> = new Map<string, PosterLayoutCache>();
  private readonly cacheDir: string;

  private constructor(cacheDir: string) {
    this.cacheDir = cacheDir;
  }

  static of(cacheDir: string): PosterLayoutCache {
    let instance: PosterLayoutCache | undefined = PosterLayoutCache.instances.get(cacheDir);
    if (instance === undefined) {
      instance = new PosterLayoutCache(cacheDir);
      PosterLayoutCache.instances.set(cacheDir, instance);
    }
    return instance;
  }

  peek(kind: 'local' | 'server', rootId: string, path: string): PosterLayoutSnapshot | undefined {
    return MediaLibraryIndex.shared().peekPosterLayout(kind, rootId, path);
  }

  async load(kind: 'local' | 'server', rootId: string, path: string): Promise<PosterLayoutSnapshot | undefined> {
    return await MediaLibraryIndex.shared().loadPosterLayout(kind, rootId, path, this.cacheDir);
  }

  async save(snapshot: PosterLayoutSnapshot, childrenReady: boolean = true): Promise<void> {
    await MediaLibraryIndex.shared().savePosterLayout(snapshot, childrenReady);
  }

  async clearRoot(rootId: string): Promise<void> {
    await MediaLibraryIndex.shared().clearRoot(rootId);
  }

  async clear(): Promise<void> {
    await MediaLibraryIndex.shared().clearPosterLayouts();
  }
}
