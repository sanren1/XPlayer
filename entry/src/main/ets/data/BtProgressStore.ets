import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import torrentNapi from 'libxplayer_torrent.so';
import type { BtProgressEntry } from './UnifiedContinueModel';

const STORE: string = 'xplayer-bt-progress';
const RECORDS: string = 'records';
const LIMIT: number = 200;
let writeTail: Promise<void> = Promise.resolve();

export class BtProgressStore {
  private readonly context: common.UIAbilityContext;

  constructor(context: common.UIAbilityContext) {
    this.context = context;
  }

  async readEntry(infoHash: string, fileIndex: number): Promise<BtProgressEntry | undefined> {
    await writeTail;
    const storage: preferences.Preferences = await preferences.getPreferences(this.context, STORE);
    return (await this.records(storage)).find((item: BtProgressEntry): boolean =>
      item.infoHash === infoHash && item.fileIndex === fileIndex);
  }

  async read(infoHash: string, fileIndex: number): Promise<number> {
    await writeTail;
    const storage: preferences.Preferences = await preferences.getPreferences(this.context, STORE);
    const record: BtProgressEntry | undefined = (await this.records(storage)).find((item: BtProgressEntry): boolean =>
      item.infoHash === infoHash && item.fileIndex === fileIndex);
    if (record !== undefined) return record.positionMs;
    const position: preferences.ValueType = await storage.get(this.key(infoHash, fileIndex), 0);
    return typeof position === 'number' && Number.isFinite(position) && position > 0 ? position : 0;
  }

  async loadAll(): Promise<Array<BtProgressEntry>> {
    await writeTail;
    const storage: preferences.Preferences = await preferences.getPreferences(this.context, STORE);
    const list: Array<BtProgressEntry> = await this.records(storage);
    if (list.length > 0) {
      try {
        torrentNapi.initSession(this.context.cacheDir);
      } catch (_) {
        // Silent DHT warmup is best-effort when direct network is unavailable.
      }
    }
    return list;
  }

  write(entry: BtProgressEntry): Promise<void> {
    return this.update(entry.infoHash, entry.fileIndex, entry);
  }

  remove(infoHash: string, fileIndex: number): Promise<void> {
    return this.update(infoHash, fileIndex);
  }

  clear(): Promise<void> {
    const pending: Promise<void> = writeTail.then(async (): Promise<void> => {
      const storage: preferences.Preferences = await preferences.getPreferences(this.context, STORE);
      await storage.clear();
      await storage.flush();
    });
    writeTail = pending.catch((): void => {});
    return pending;
  }

  private update(infoHash: string, fileIndex: number, entry?: BtProgressEntry): Promise<void> {
    const pending: Promise<void> = writeTail.then(async (): Promise<void> => {
      const storage: preferences.Preferences = await preferences.getPreferences(this.context, STORE);
      const current: Array<BtProgressEntry> = await this.records(storage);
      const next: Array<BtProgressEntry> = current.filter((item: BtProgressEntry): boolean =>
        item.infoHash !== infoHash || item.fileIndex !== fileIndex);
      if (entry !== undefined && entry.positionMs > 0) next.unshift(entry);
      await storage.delete(this.key(infoHash, fileIndex));
      await storage.put(RECORDS, JSON.stringify(next.slice(0, LIMIT)));
      await storage.flush();
    });
    writeTail = pending.catch((): void => {});
    return pending;
  }

  private async records(storage: preferences.Preferences): Promise<Array<BtProgressEntry>> {
    return JSON.parse(await storage.get(RECORDS, '[]') as string) as Array<BtProgressEntry>;
  }

  private key(infoHash: string, fileIndex: number): string {
    return infoHash + ':' + fileIndex;
  }
}
