import { connection, socket } from '@kit.NetworkKit';
import type { SavedServer } from '../data/ServerModel';
import {
  isIpv4Address,
  orderProbeAddresses,
  ProbeAddress,
  resolveServerProbePort,
  SERVER_PROBE_TIMEOUT_MS,
  ServerStatusTracker
} from './ServerStatusModel';

function unwrapHost(rawHost: string): string {
  const host: string = rawHost.trim();
  if (host.startsWith('[') && host.endsWith(']') && host.length > 2) {
    return host.substring(1, host.length - 1);
  }
  return host;
}

function raceTimeout<T>(promise: Promise<T>, timeoutMs: number): Promise<T | undefined> {
  if (timeoutMs <= 0) return Promise.resolve(undefined);
  return new Promise<T | undefined>((resolve): void => {
    let settled: boolean = false;
    const timer: number = setTimeout((): void => {
      if (!settled) {
        settled = true;
        resolve(undefined);
      }
    }, timeoutMs);
    promise.then(
      (value: T): void => {
        if (!settled) {
          settled = true;
          clearTimeout(timer);
          resolve(value);
        }
      },
      (): void => {
        if (!settled) {
          settled = true;
          clearTimeout(timer);
          resolve(undefined);
        }
      }
    );
  });
}

async function resolveProbeTargets(host: string, deadlineMs: number): Promise<Array<ProbeAddress>> {
  if (host.length === 0) return [];
  if (isIpv4Address(host)) return [{ address: host, family: 1 }];
  const remainingMs: number = deadlineMs - Date.now();
  if (remainingMs <= 0) return [];
  const raw: connection.NetAddress[] | undefined = await raceTimeout(connection.getAddressesByName(host), remainingMs);
  if (raw === undefined || raw.length === 0) return [];
  const candidates: Array<ProbeAddress> = [];
  for (let i: number = 0; i < raw.length; i++) {
    const family: number | undefined = raw[i].family;
    if (family === 1 || family === 2) {
      candidates.push({ address: raw[i].address, family });
    }
  }
  return orderProbeAddresses(candidates);
}

async function releaseTcpSocket(
  tcp: socket.TCPSocket,
  connecting: Promise<void> | undefined,
  onClose: () => void,
  onError: (error: Error) => void
): Promise<void> {
  // A connect still in progress may create its native descriptor after a premature close.
  try { await connecting; } catch (_) { }
  try { tcp.off('close', onClose); } catch (_) { }
  try { tcp.off('error', onError); } catch (_) { }
  try { await tcp.close(); } catch (_) { }
}

async function probeTcpTarget(target: ProbeAddress, port: number, timeoutMs: number): Promise<boolean> {
  if (timeoutMs <= 0) return false;
  const tcp: socket.TCPSocket = socket.constructTCPSocketInstance();
  const onClose: () => void = (): void => {};
  const onError: (_error: Error) => void = (_error: Error): void => {};
  let connecting: Promise<void> | undefined = undefined;
  let timedOut: boolean = false;
  try {
    tcp.on('close', onClose);
    tcp.on('error', onError);
    connecting = tcp.connect({
      address: { address: target.address, family: target.family, port },
      timeout: timeoutMs
    });
    let timer: number | undefined = undefined;
    const outcome: boolean = await new Promise<boolean>((resolve): void => {
      let settled: boolean = false;
      timer = setTimeout((): void => {
        if (!settled) {
          settled = true;
          timedOut = true;
          resolve(false);
        }
      }, timeoutMs);
      connecting?.then(
        (): void => {
          if (!settled) {
            settled = true;
            if (timer !== undefined) clearTimeout(timer);
            resolve(true);
          }
        },
        (): void => {
          if (!settled) {
            settled = true;
            if (timer !== undefined) clearTimeout(timer);
            resolve(false);
          }
        }
      );
    });
    return outcome;
  } catch (_) {
    return false;
  } finally {
    const cleanup: Promise<void> = releaseTcpSocket(tcp, connecting, onClose, onError);
    if (!timedOut) await cleanup;
  }
}

export async function probeServerTcp(server: SavedServer): Promise<boolean> {
  const host: string = unwrapHost(server.host);
  if (host.length === 0) return false;
  const port: number = resolveServerProbePort(server);
  const deadlineMs: number = Date.now() + SERVER_PROBE_TIMEOUT_MS;
  const targets: Array<ProbeAddress> = await resolveProbeTargets(host, deadlineMs);
  for (let i: number = 0; i < targets.length; i++) {
    const remainingMs: number = deadlineMs - Date.now();
    if (remainingMs <= 0) return false;
    if (await probeTcpTarget(targets[i], port, remainingMs)) return true;
  }
  return false;
}

export function createServerStatusMonitor(onChange: () => void): ServerStatusTracker {
  return new ServerStatusTracker(probeServerTcp, onChange);
}
