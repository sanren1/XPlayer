import { mdns } from '@kit.NetworkKit';
import type { common } from '@kit.AbilityKit';
import { WsDiscovery } from './WsDiscovery';
import { NbnsDiscovery } from './NbnsDiscovery';
import { needsNameLookup, weakEntryAction } from './NbnsProtocol';
import { discoveryCode, recordDiscovery } from './DiscoveryDiag';

export interface SmbDevice {
  name: string;
  host: string;
  port: number;
}

const DISCOVERY_MS = 15000;

// LAN SMB discovery: mDNS _smb._tcp plus WS-Discovery and NetBIOS (Windows). No extra permission; only counts and codes are logged.
export class SmbDiscovery {
  private service?: mdns.DiscoveryService;
  private ws: WsDiscovery = new WsDiscovery();
  private nb: NbnsDiscovery = new NbnsDiscovery();
  private weakNames: Map<string, string> = new Map<string, string>(); // host -> name, WS/NetBIOS-only entries
  private mdnsHosts: Set<string> = new Set<string>();
  private running: boolean = false;
  private mdnsFound: number = 0;
  private mdnsResolved: number = 0;
  private total: number = 0;
  private timer: number = -1;
  private generation: number = 0;
  private foundHandler?: (info: mdns.LocalServiceInfo) => void;
  private lostHandler?: (info: mdns.LocalServiceInfo) => void;

  start(context: common.Context, onFound: (device: SmbDevice) => void, onLost: (name: string) => void,
    onDone: () => void): void {
    this.stop();
    const generation: number = ++this.generation;
    this.weakNames.clear();
    this.mdnsHosts.clear();
    this.mdnsFound = 0;
    this.mdnsResolved = 0;
    this.total = 0;
    this.running = true;
    try {
      const service: mdns.DiscoveryService = mdns.createDiscoveryService(context, '_smb._tcp');
      this.foundHandler = (info: mdns.LocalServiceInfo): void => {
        if (generation === this.generation) this.mdnsFound++;
        mdns.resolveLocalService(context, info).then((resolved: mdns.LocalServiceInfo): void => {
          if (generation !== this.generation) return;
          this.mdnsResolved++;
          const address: string | undefined = resolved.host === undefined ? undefined : resolved.host.address;
          const host: string = address !== undefined && address.length > 0 && address.indexOf(':') < 0 ? address :
            resolved.serviceName;
          if (!/^[A-Za-z0-9][A-Za-z0-9.-]*$/.test(host)) return;
          // mDNS entry has a name: it replaces a WS-only entry for the same host.
          const weakName: string | undefined = this.weakNames.get(host);
          if (weakName !== undefined) {
            this.weakNames.delete(host);
            onLost(weakName);
          } else if (!this.mdnsHosts.has(host)) {
            this.total++;
          }
          this.mdnsHosts.add(host);
          onFound({ name: resolved.serviceName, host: host, port: resolved.port === undefined || resolved.port <= 0 ? 445 : resolved.port });
        }).catch((e: Object): void => {
          if (generation === this.generation) recordDiscovery('disc-mdns-resolve', false, discoveryCode(e));
        });
      };
      this.lostHandler = (info: mdns.LocalServiceInfo): void => {
        if (generation === this.generation) onLost(info.serviceName);
      };
      service.on('serviceFound', this.foundHandler);
      service.on('serviceLost', this.lostHandler);
      service.startSearchingMDNS();
      this.service = service;
      // Priority: mDNS name, then NetBIOS name (looked up for unnamed WS hosts), then bare IP.
      const addWeak = (host: string, name: string): void => {
        if (generation !== this.generation || this.mdnsHosts.has(host)) return;
        const existing: string | undefined = this.weakNames.get(host);
        if (weakEntryAction(existing, host, name) === 'skip') return;
        if (existing !== undefined) onLost(existing);
        else this.total++;
        this.weakNames.set(host, name);
        onFound({ name: name, host: host, port: 445 });
      };
      this.nb.start((host: string, name: string): void => { addWeak(host, name); });
      this.ws.start((host: string): void => {
        addWeak(host, host);
        if (needsNameLookup(this.weakNames.get(host), host)) this.nb.lookup(host);
      });
      this.timer = setTimeout((): void => {
        this.stop();
        onDone();
      }, DISCOVERY_MS);
    } catch (e) {
      recordDiscovery('disc-mdns-found', false, discoveryCode(e as Object));
      this.stop();
      onDone();
    }
  }

  stop(): void {
    this.generation++;
    this.ws.stop();
    this.nb.stop();
    if (this.running) {
      this.running = false;
      recordDiscovery('disc-mdns-found', true, undefined, this.mdnsFound, this.mdnsResolved);
      recordDiscovery('disc-summary', true, undefined, this.total, this.weakNames.size);
    }
    if (this.timer >= 0) {
      clearTimeout(this.timer);
      this.timer = -1;
    }
    const service: mdns.DiscoveryService | undefined = this.service;
    this.service = undefined;
    if (service === undefined) return;
    try {
      if (this.foundHandler !== undefined) service.off('serviceFound', this.foundHandler);
      if (this.lostHandler !== undefined) service.off('serviceLost', this.lostHandler);
      service.stopSearchingMDNS();
    } catch (e) {
      recordDiscovery('disc-mdns-found', false, discoveryCode(e as Object));
    }
  }
}
