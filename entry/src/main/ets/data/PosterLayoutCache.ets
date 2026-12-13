import { fileIo as fs } from '@kit.CoreFileKit';
import {
  PosterLayoutSnapshot,
  decodePosterLayoutSnapshot,
  decodeRootManifest,
  encodePosterLayoutSnapshot,
  encodeRootManifest,
  posterLayoutScopeHash
} from './PosterLayoutCacheModel';

export type { PosterLayoutSnapshot };

const MANIFEST_FILE: string = '_roots.json';
const SAVE_DEBOUNCE_MS: number = 600;

/**
 * Folder- and server-associated persistent poster layout cache under `${cacheDir}/poster-layouts`.
 * Snapshot filenames are deterministic hashes; `_roots.json` indexes `rootId -> hashed filenames` for clean purging.
 */
export class PosterLayoutCache {
  private static readonly instances: Map<string, PosterLayoutCache> = new Map<string, PosterLayoutCache>();
  private readonly dir: string;
  private readonly timers: Map<string, number> = new Map<string, number>();
  private readonly pending: Map<string, PosterLayoutSnapshot> = new Map<string, PosterLayoutSnapshot>();
  private manifestTail: Promise<void> = Promise.resolve();

  private constructor(cacheDir: string) {
    this.dir = `${cacheDir}/poster-layouts`;
  }

  static of(cacheDir: string): PosterLayoutCache {
    let instance: PosterLayoutCache | undefined = PosterLayoutCache.instances.get(cacheDir);
    if (instance === undefined) {
      instance = new PosterLayoutCache(cacheDir);
      PosterLayoutCache.instances.set(cacheDir, instance);
    }
    return instance;
  }

  async load(kind: 'local' | 'server', rootId: string, path: string): Promise<PosterLayoutSnapshot | undefined> {
    const hash: string = posterLayoutScopeHash(kind, rootId, path);
    let snapshot: PosterLayoutSnapshot | undefined = this.pending.get(hash);
    if (snapshot === undefined) {
      const target: string = `${this.dir}/${hash}.json`;
      try {
        if (!(await fs.access(target))) return undefined;
        snapshot = decodePosterLayoutSnapshot(await fs.readText(target));
        if (snapshot === undefined) {
          await fs.unlink(target).catch((): void => {});
          return undefined;
        }
      } catch (_) {
        return undefined;
      }
    }
    const validPosters: Record<string, string> = {};
    const posterKeys: Array<string> = Object.keys(snapshot.posters);
    if (posterKeys.length > 0) {
      const dirEntriesCache: Map<string, Set<string>> = new Map<string, Set<string>>();
      for (const key of posterKeys) {
        const imagePath: string = snapshot.posters[key];
        if (imagePath.length === 0) continue;
        const slash: number = imagePath.lastIndexOf('/');
        if (slash <= 0) continue;
        const parentDir: string = imagePath.slice(0, slash);
        const fileName: string = imagePath.slice(slash + 1);
        let listing: Set<string> | undefined = dirEntriesCache.get(parentDir);
        if (listing === undefined) {
          listing = new Set<string>();
          try {
            const names: Array<string> = await fs.listFile(parentDir);
            for (const name of names) listing.add(name);
          } catch (_) {
            // directory absent
          }
          dirEntriesCache.set(parentDir, listing);
        }
        if (listing.has(fileName)) validPosters[key] = imagePath;
      }
    }
    return {
      version: snapshot.version,
      scopeKey: snapshot.scopeKey,
      kind: snapshot.kind,
      rootId: snapshot.rootId,
      path: snapshot.path,
      updatedAt: snapshot.updatedAt,
      groups: snapshot.groups,
      posters: validPosters,
      titles: snapshot.titles
    };
  }

  async save(snapshot: PosterLayoutSnapshot): Promise<void> {
    const hash: string = posterLayoutScopeHash(snapshot.kind, snapshot.rootId, snapshot.path);
    this.pending.set(hash, snapshot);
    const existing: number | undefined = this.timers.get(hash);
    if (existing !== undefined) clearTimeout(existing);
    const timer: number = setTimeout((): void => {
      this.timers.delete(hash);
      const latest: PosterLayoutSnapshot | undefined = this.pending.get(hash);
      this.pending.delete(hash);
      if (latest !== undefined) void this.writeSnapshot(hash, latest);
    }, SAVE_DEBOUNCE_MS);
    this.timers.set(hash, timer);
  }

  async clearRoot(rootId: string): Promise<void> {
    const cancelHashes: Array<string> = [];
    this.pending.forEach((snap: PosterLayoutSnapshot, hash: string): void => {
      if (snap.rootId === rootId) cancelHashes.push(hash);
    });
    for (const hash of cancelHashes) {
      const timer: number | undefined = this.timers.get(hash);
      if (timer !== undefined) clearTimeout(timer);
      this.timers.delete(hash);
      this.pending.delete(hash);
    }
    await this.enqueueManifest(async (): Promise<void> => {
      const manifest: Record<string, Array<string>> = await this.readManifest();
      const files: Array<string> | undefined = manifest[rootId];
      if (files === undefined) return;
      for (const fileName of files) {
        try {
          await fs.unlink(`${this.dir}/${fileName}`);
        } catch (_) {
          // already removed
        }
      }
      const next: Record<string, Array<string>> = {};
      for (const id of Object.keys(manifest)) {
        if (id !== rootId) next[id] = manifest[id];
      }
      await this.writeManifest(next);
    });
  }

  async clear(): Promise<void> {
    this.timers.forEach((timer: number): void => { clearTimeout(timer); });
    this.timers.clear();
    this.pending.clear();
    await this.enqueueManifest(async (): Promise<void> => {
      try {
        if (await fs.access(this.dir)) await fs.rmdir(this.dir);
      } catch (_) {
        // best effort
      }
    });
  }

  private async writeSnapshot(hash: string, snapshot: PosterLayoutSnapshot): Promise<void> {
    const fileName: string = `${hash}.json`;
    const target: string = `${this.dir}/${fileName}`;
    try {
      await this.writeAtomic(target, encodePosterLayoutSnapshot(snapshot));
      await this.enqueueManifest(async (): Promise<void> => {
        const manifest: Record<string, Array<string>> = await this.readManifest();
        const list: Array<string> = manifest[snapshot.rootId] !== undefined ? manifest[snapshot.rootId].slice() : [];
        if (!list.includes(fileName)) {
          list.push(fileName);
          manifest[snapshot.rootId] = list;
          await this.writeManifest(manifest);
        }
      });
    } catch (_) {
      // best effort: cache write failure never breaks browsing
    }
  }

  private enqueueManifest(task: () => Promise<void>): Promise<void> {
    const next: Promise<void> = this.manifestTail.then(task, task);
    this.manifestTail = next.catch((): void => {});
    return next;
  }

  private async readManifest(): Promise<Record<string, Array<string>>> {
    const path: string = `${this.dir}/${MANIFEST_FILE}`;
    try {
      if (!(await fs.access(path))) return {};
      return decodeRootManifest(await fs.readText(path));
    } catch (_) {
      return {};
    }
  }

  private async writeManifest(manifest: Record<string, Array<string>>): Promise<void> {
    await this.writeAtomic(`${this.dir}/${MANIFEST_FILE}`, encodeRootManifest(manifest));
  }

  private async writeAtomic(target: string, content: string): Promise<void> {
    const part: string = `${target}.part`;
    try {
      if (!(await fs.access(this.dir))) await fs.mkdir(this.dir);
      const file: fs.File = await fs.open(part, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
      try {
        await fs.write(file.fd, content);
      } finally {
        await fs.close(file);
      }
      await fs.rename(part, target);
    } catch (error) {
      try {
        await fs.unlink(part);
      } catch (_) {
        // best effort cleanup
      }
      throw error as Error;
    }
  }
}
