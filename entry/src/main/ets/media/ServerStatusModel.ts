import { defaultServerPort, getServerProtocol } from '../data/ServerModel.ts';
import type { SavedServer } from '../data/ServerModel.ts';

export type ServerReachability = 'unknown' | 'checking' | 'online' | 'offline';

export interface ProbeAddress {
  readonly address: string;
  readonly family: number;
}

export type ServerProbeFn = (server: SavedServer) => Promise<boolean>;

export interface ServerStatusTrackerOptions {
  readonly concurrency?: number;
  readonly throttleMs?: number;
  readonly nowFn?: () => number;
}

export const SERVER_PROBE_TIMEOUT_MS: number = 2500;
export const SERVER_PROBE_CONCURRENCY: number = 3;
export const SERVER_PROBE_THROTTLE_MS: number = 30000;

interface QueuedProbe {
  readonly server: SavedServer;
  readonly runGen: number;
  readonly itemGen: number;
}

export function resolveServerProbePort(server: SavedServer): number {
  if (server.port !== undefined && Number.isInteger(server.port) && server.port >= 1 && server.port <= 65535) {
    return server.port;
  }
  return defaultServerPort(server.scheme, getServerProtocol(server));
}

export function isIpv4Address(host: string): boolean {
  const parts: Array<string> = host.split('.');
  if (parts.length !== 4) return false;
  for (let i: number = 0; i < parts.length; i++) {
    const octet: string = parts[i];
    if (!/^(?:0|[1-9]\d{0,2})$/.test(octet)) return false;
    if (Number(octet) > 255) return false;
  }
  return true;
}

export function orderProbeAddresses(addresses: ReadonlyArray<ProbeAddress>): Array<ProbeAddress> {
  const ipv4: Array<ProbeAddress> = [];
  const ipv6: Array<ProbeAddress> = [];
  const seen: Set<string> = new Set<string>();
  for (let i: number = 0; i < addresses.length; i++) {
    const entry: ProbeAddress = addresses[i];
    if (entry.family !== 1 && entry.family !== 2) continue;
    if (typeof entry.address !== 'string' || entry.address.length === 0) continue;
    const key: string = `${entry.family}:${entry.address}`;
    if (seen.has(key)) continue;
    seen.add(key);
    if (entry.family === 1) ipv4.push({ address: entry.address, family: 1 });
    else ipv6.push({ address: entry.address, family: 2 });
  }
  return ipv4.concat(ipv6);
}

export function serverReachabilityLabel(status: ServerReachability | undefined): string {
  if (status === 'online') return '在线';
  if (status === 'offline') return '离线';
  if (status === 'checking') return '检测中';
  return '';
}

export class ServerStatusTracker {
  private readonly probeFn: ServerProbeFn;
  private readonly onChange: () => void;
  private readonly concurrency: number;
  private readonly throttleMs: number;
  private readonly nowFn: () => number;
  private readonly statuses: Map<string, ServerReachability> = new Map<string, ServerReachability>();
  private readonly itemGen: Map<string, number> = new Map<string, number>();
  private readonly queue: Array<QueuedProbe> = [];
  private version: number = 0;
  private generation: number = 0;
  private inFlight: number = 0;
  private lastRefreshAt: number | undefined = undefined;
  private disposed: boolean = false;

  constructor(probeFn: ServerProbeFn, onChange: () => void, options?: ServerStatusTrackerOptions) {
    this.probeFn = probeFn;
    this.onChange = onChange;
    const rawConcurrency: number = options?.concurrency ?? SERVER_PROBE_CONCURRENCY;
    this.concurrency = rawConcurrency >= 1 ? Math.floor(rawConcurrency) : 1;
    const rawThrottle: number = options?.throttleMs ?? SERVER_PROBE_THROTTLE_MS;
    this.throttleMs = rawThrottle >= 0 ? rawThrottle : 0;
    this.nowFn = options?.nowFn ?? ((): number => Date.now());
  }

  snapshot(): ReadonlyMap<string, ServerReachability> {
    return new Map<string, ServerReachability>(this.statuses);
  }

  revision(): number {
    return this.version;
  }

  refresh(servers: ReadonlyArray<SavedServer>, force: boolean = false): void {
    if (this.disposed) return;
    if (servers.length === 0) return;
    const now: number = this.nowFn();
    if (!force && this.lastRefreshAt !== undefined && now - this.lastRefreshAt < this.throttleMs) {
      return;
    }
    this.lastRefreshAt = now;
    this.generation += 1;
    const runGen: number = this.generation;
    this.queue.length = 0;

    const seenIds: Set<string> = new Set<string>();
    let changed: boolean = false;
    for (let i: number = 0; i < servers.length; i++) {
      const server: SavedServer = servers[i];
      if (server.id.length === 0 || seenIds.has(server.id)) continue;
      seenIds.add(server.id);
      const current: ServerReachability | undefined = this.statuses.get(server.id);
      if (current === undefined || current === 'unknown') {
        this.statuses.set(server.id, 'checking');
        changed = true;
      }
      this.queue.push({
        server,
        runGen,
        itemGen: this.itemGen.get(server.id) ?? 0
      });
    }
    if (changed) this.notifyChange();
    this.pump();
  }

  probeOne(server: SavedServer): void {
    if (this.disposed || server.id.length === 0) return;
    const nextItemGen: number = (this.itemGen.get(server.id) ?? 0) + 1;
    this.itemGen.set(server.id, nextItemGen);
    this.removeFromQueue(server.id);
    if (this.statuses.get(server.id) !== 'checking') {
      this.statuses.set(server.id, 'checking');
      this.notifyChange();
    }
    this.queue.unshift({
      server,
      runGen: this.generation,
      itemGen: nextItemGen
    });
    this.pump();
  }

  mark(serverId: string, status: ServerReachability): void {
    if (this.disposed || serverId.length === 0) return;
    this.itemGen.set(serverId, (this.itemGen.get(serverId) ?? 0) + 1);
    this.removeFromQueue(serverId);
    if (status === 'unknown') {
      if (this.statuses.delete(serverId)) this.notifyChange();
      return;
    }
    if (this.statuses.get(serverId) !== status) {
      this.statuses.set(serverId, status);
      this.notifyChange();
    }
  }

  remove(serverId: string): void {
    if (serverId.length === 0) return;
    this.itemGen.set(serverId, (this.itemGen.get(serverId) ?? 0) + 1);
    this.removeFromQueue(serverId);
    if (this.statuses.delete(serverId)) this.notifyChange();
  }

  dispose(): void {
    this.disposed = true;
    this.generation += 1;
    this.queue.length = 0;
    this.itemGen.clear();
  }

  private removeFromQueue(serverId: string): void {
    for (let i: number = this.queue.length - 1; i >= 0; i--) {
      if (this.queue[i].server.id === serverId) this.queue.splice(i, 1);
    }
  }

  private pump(): void {
    while (!this.disposed && this.inFlight < this.concurrency && this.queue.length > 0) {
      const task: QueuedProbe | undefined = this.queue.shift();
      if (task === undefined) break;
      if (task.runGen !== this.generation || (this.itemGen.get(task.server.id) ?? 0) !== task.itemGen) {
        continue;
      }
      this.inFlight += 1;
      void this.runTask(task);
    }
  }

  private async runTask(task: QueuedProbe): Promise<void> {
    let online: boolean = false;
    try {
      online = await this.probeFn(task.server);
    } catch (_) {
      online = false;
    } finally {
      this.inFlight -= 1;
    }
    if (!this.disposed && task.runGen === this.generation && (this.itemGen.get(task.server.id) ?? 0) === task.itemGen) {
      const next: ServerReachability = online ? 'online' : 'offline';
      if (this.statuses.get(task.server.id) !== next) {
        this.statuses.set(task.server.id, next);
        this.notifyChange();
      }
    }
    this.pump();
  }

  private notifyChange(): void {
    this.version += 1;
    if (!this.disposed) this.onChange();
  }
}
