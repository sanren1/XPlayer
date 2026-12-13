import { fileIo as fs } from '@kit.CoreFileKit';
import { FolderView } from '../media/FolderBrowseModel';
import { decodeScan, encodeScan } from './ScanCacheModel';

const MAX_FILES: number = 100;

/** Ten-minute scan results of one server directory, in app-private cache storage only. File names are hashes. */
export class ScanCache {
  private readonly dir: string;

  constructor(cacheDir: string) {
    this.dir = `${cacheDir}/scan`;
  }

  async load(key: string): Promise<Map<string, FolderView> | undefined> {
    const path: string = `${this.dir}/${key}.json`;
    try {
      if (!(await fs.access(path))) return undefined;
      const views: Map<string, FolderView> | undefined = decodeScan(await fs.readText(path), Date.now());
      if (views === undefined) await fs.unlink(path);
      return views;
    } catch (_) {
      return undefined;
    }
  }

  async save(key: string, views: ReadonlyMap<string, FolderView>): Promise<void> {
    const target: string = `${this.dir}/${key}.json`;
    const part: string = `${target}.part`;
    try {
      if (!(await fs.access(this.dir))) await fs.mkdir(this.dir);
      const file: fs.File = await fs.open(part, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
      try {
        await fs.write(file.fd, encodeScan(views, Date.now()));
      } finally {
        await fs.close(file);
      }
      await fs.rename(part, target);
      const names: Array<string> = await fs.listFile(this.dir);
      if (names.length > MAX_FILES) {
        for (const name of names) if (`${this.dir}/${name}` !== target) await fs.unlink(`${this.dir}/${name}`);
      }
    } catch (_) {
      try {
        await fs.unlink(part);
      } catch (_) {
        // best-effort cleanup
      }
    }
  }
}
