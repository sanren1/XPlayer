import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { asset } from '@kit.AssetStoreKit';
import { BusinessError } from '@kit.BasicServicesKit';
import cryptoFramework from '@ohos.security.cryptoFramework';
import util from '@ohos.util';
import { NetworkProgressRecord, decodeNetworkProgress, upsertNetworkProgress } from './NetworkProgressModel';
import { baseName, worthRemembering } from './HomePageModel';
import { isUnfinishedProgress } from './ContinueWatchingModel';
import { recordDiagnostic } from '../diagnostics/DiagnosticLog';
import type { ServerProtocol } from './ServerModel';
import type { NetworkProgressEntry } from './UnifiedContinueModel';

const STORE_NAME: string = 'xplayer-network-progress';
const STORE_KEY: string = 'records';

let writeTail: Promise<void> = Promise.resolve();
const savedLocators: Map<string, ServerProtocol> = new Map<string, ServerProtocol>();
const pendingEvictions: Set<string> = new Set<string>();

export interface NetworkResumeLocator {
  readonly serverId: string;
  readonly sourceKind: ServerProtocol;
  readonly path: string;
}

function locatorAlias(key: string): asset.AssetMap {
  const attrs: asset.AssetMap = new Map();
  attrs.set(asset.Tag.ALIAS, new util.TextEncoder().encode(`xplayer.resume.${key}`));
  return attrs;
}

function reportProgressError(error: Error): void {
  recordDiagnostic({ level: 'warn', category: 'network', eventCode: 'NETWORK_ERROR', state: 'error',
    platformCode: (error as BusinessError).code });
}

export class NetworkProgressStore {
  private readonly context: common.UIAbilityContext;

  constructor(context: common.UIAbilityContext) { this.context = context; }

  async key(serverId: string, normalizedRemotePath: string): Promise<string> {
    const md: cryptoFramework.Md = cryptoFramework.createMd('SHA256');
    const bytes: Uint8Array = new util.TextEncoder().encode(`${serverId}\0${normalizedRemotePath}`);
    await md.update({ data: bytes });
    return Array.from((await md.digest()).data).map((byte: number): string => byte.toString(16).padStart(2, '0')).join('');
  }

  async load(key: string): Promise<NetworkProgressRecord | undefined> {
    return (await this.loadAll()).find((item: NetworkProgressRecord): boolean => item.key === key);
  }

  async loadAll(): Promise<ReadonlyArray<NetworkProgressRecord>> {
    await writeTail;
    const store: preferences.Preferences = await preferences.getPreferences(this.context, STORE_NAME);
    const raw: preferences.ValueType = await store.get(STORE_KEY, '');
    return decodeNetworkProgress(raw as string);
  }

  async loadContinueEntries(): Promise<Array<NetworkProgressEntry>> {
    const records: ReadonlyArray<NetworkProgressRecord> = await this.loadAll();
    const candidates: Array<NetworkProgressRecord> = records.filter((record: NetworkProgressRecord): boolean =>
      worthRemembering(record.positionMs, false) && isUnfinishedProgress(record.positionMs, record.durationMs, record.completed));
    const entries: Array<NetworkProgressEntry | undefined> = await Promise.all(candidates.map(async (record: NetworkProgressRecord): Promise<NetworkProgressEntry | undefined> => {
      const locator: NetworkResumeLocator | undefined = await this.readLocator(record.key).catch((error: Error): undefined => {
        reportProgressError(error);
        return undefined;
      });
      if (locator === undefined) return undefined;
      return { key: record.key, positionMs: record.positionMs, durationMs: record.durationMs, completed: record.completed,
        updatedAt: record.updatedAt, serverId: locator.serverId, sourceKind: locator.sourceKind, title: baseName(locator.path) };
    }));
    return entries.filter((entry: NetworkProgressEntry | undefined): boolean => entry !== undefined) as Array<NetworkProgressEntry>;
  }

  async readLocator(key: string): Promise<NetworkResumeLocator | undefined> {
    const query: asset.AssetMap = locatorAlias(key);
    query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
    try {
      const result: Array<asset.AssetMap> = await asset.query(query);
      const secret: asset.Value | undefined = result[0]?.get(asset.Tag.SECRET);
      if (!(secret instanceof Uint8Array)) return undefined;
      return JSON.parse(new util.TextDecoder('utf-8').decodeToString(secret)) as NetworkResumeLocator;
    } catch (error) {
      if ((error as BusinessError).code !== asset.ErrorCode.NOT_FOUND) throw error as Error;
      return undefined;
    }
  }

  save(locator: NetworkResumeLocator, positionMs: number, durationMs: number, completed: boolean, updatedAt: number): Promise<void> {
    const pending: Promise<void> = writeTail.then(async (): Promise<void> => {
      const key: string = await this.key(locator.serverId, locator.path);
      await this.write({ key, positionMs, durationMs, completed, updatedAt }, locator);
    });
    writeTail = pending.catch(reportProgressError);
    return pending;
  }

  remove(key: string): Promise<void> {
    const pending: Promise<void> = writeTail.then(async (): Promise<void> => {
      const store: preferences.Preferences = await preferences.getPreferences(this.context, STORE_NAME);
      const raw: preferences.ValueType = await store.get(STORE_KEY, '');
      const records: ReadonlyArray<NetworkProgressRecord> = decodeNetworkProgress(raw as string);
      await this.removeLocator(key);
      await store.put(STORE_KEY, JSON.stringify(records.filter((item: NetworkProgressRecord): boolean => item.key !== key)));
      await store.flush();
    });
    writeTail = pending.catch((): void => {});
    return pending;
  }

  clear(): Promise<void> {
    const pending: Promise<void> = writeTail.then(async (): Promise<void> => {
      const store: preferences.Preferences = await preferences.getPreferences(this.context, STORE_NAME);
      const raw: preferences.ValueType = await store.get(STORE_KEY, '');
      for (const item of decodeNetworkProgress(raw as string)) await this.removeLocator(item.key);
      for (const key of pendingEvictions) await this.removeLocator(key);
      await store.clear();
      await store.flush();
    });
    writeTail = pending.catch((): void => {});
    return pending;
  }

  private async write(record: NetworkProgressRecord, locator: NetworkResumeLocator): Promise<void> {
    const store: preferences.Preferences = await preferences.getPreferences(this.context, STORE_NAME);
    const raw: preferences.ValueType = await store.get(STORE_KEY, '');
    const previous: ReadonlyArray<NetworkProgressRecord> = decodeNetworkProgress(raw as string);
    const records: ReadonlyArray<NetworkProgressRecord> = upsertNetworkProgress(previous, record);
    await store.put(STORE_KEY, JSON.stringify(records));
    await store.flush();
    const retained: Set<string> = new Set<string>(records.map((item: NetworkProgressRecord): string => item.key));
    for (const item of previous) if (!retained.has(item.key)) pendingEvictions.add(item.key);
    pendingEvictions.delete(record.key);
    for (const key of pendingEvictions) await this.removeLocator(key).catch(reportProgressError);
    await this.saveLocator(record, locator).catch(reportProgressError);
  }

  private async saveLocator(record: NetworkProgressRecord, locator: NetworkResumeLocator): Promise<void> {
    if (savedLocators.get(record.key) === locator.sourceKind || record.completed || !worthRemembering(record.positionMs, false)) return;
    // Preserve the hashed preferences contract. Only the Asset Store secret can contain the media path.
    const secret: Uint8Array = new util.TextEncoder().encode(JSON.stringify(locator));
    if (secret.length > 1024) return; // The ordinary hashed in-folder resume still works over the Asset Store limit.
    const attrs: asset.AssetMap = locatorAlias(record.key);
    attrs.set(asset.Tag.SECRET, secret);
    try {
      await asset.add(attrs);
    } catch (error) {
      if ((error as BusinessError).code !== asset.ErrorCode.DUPLICATED) throw error as Error;
      const update: asset.AssetMap = new Map();
      update.set(asset.Tag.SECRET, secret);
      await asset.update(locatorAlias(record.key), update);
    }
    savedLocators.set(record.key, locator.sourceKind);
  }

  private async removeLocator(key: string): Promise<void> {
    savedLocators.delete(key);
    try {
      await asset.remove(locatorAlias(key));
    } catch (error) {
      if ((error as BusinessError).code !== asset.ErrorCode.NOT_FOUND) throw error as Error;
    }
    pendingEvictions.delete(key);
  }
}
