import { socket } from '@kit.NetworkKit';
import { util } from '@kit.ArkTS';
import { discoveryCode, recordDiscovery } from './DiscoveryDiag';
import { buildProbe, newMessageId, parseProbeMatches, WSD_GROUP, WSD_MAX_BYTES, WSD_PORT } from './WsDiscoveryProtocol';

const PROBE_COUNT = 3;
const PROBE_GAP_MS = 400;

// WS-Discovery Probe to 239.255.255.250:3702 so Windows PCs (no mDNS) show up. INTERNET only; diagnostics carry counts and codes only.
export class WsDiscovery {
  private sock?: socket.MulticastSocket;
  private timers: number[] = [];
  private generation: number = 0;
  private datagrams: number = 0;
  private matches: number = 0;
  private active: boolean = false;

  // Calls onFound(ipv4) once per responder. Setup failure just ends quietly; the caller's timeout owns completion.
  start(onFound: (host: string) => void): void {
    this.stop();
    const generation: number = ++this.generation;
    this.datagrams = 0;
    this.matches = 0;
    this.active = true;
    const sock: socket.MulticastSocket = socket.constructMulticastSocketInstance();
    this.sock = sock;
    const group: socket.NetAddress = { address: WSD_GROUP, family: 1, port: WSD_PORT };
    const seen: Set<string> = new Set<string>();
    sock.on('message', (msg: socket.SocketMessageInfo): void => {
      if (generation !== this.generation) return;
      this.datagrams++;
      if (msg.remoteInfo.family !== 'IPv4') return;
      const bytes: Uint8Array = new Uint8Array(msg.message, 0, Math.min(msg.message.byteLength, WSD_MAX_BYTES));
      let text: string = '';
      try {
        text = new util.TextDecoder('utf-8').decode(bytes);
      } catch (e) {
        recordDiscovery('disc-ws-recv', false, discoveryCode(e as Object));
        return;
      }
      const host: string | undefined = parseProbeMatches(text, msg.remoteInfo.address);
      if (host === undefined || seen.has(host)) return;
      seen.add(host);
      this.matches++;
      onFound(host);
    });
    sock.bind({ address: '0.0.0.0', family: 1, port: 0 }).then((): Promise<void> => {
      recordDiscovery('disc-ws-bind', true);
      // Sending to a group needs no membership and ProbeMatches come back unicast, so a join failure (seen: 2301022) is not fatal.
      return sock.addMembership(group).then((): void => { recordDiscovery('disc-ws-member', true); })
        .catch((e: Object): void => { recordDiscovery('disc-ws-member', false, discoveryCode(e)); });
    }).then((): void => {
      if (generation !== this.generation) return;
      for (let i = 0; i < PROBE_COUNT; i++) {
        this.timers.push(setTimeout((): void => {
          if (generation !== this.generation) return;
          sock.send({ data: buildProbe(newMessageId()), address: group })
            .then((): void => { recordDiscovery('disc-ws-send', true); })
            .catch((e: Object): void => { recordDiscovery('disc-ws-send', false, discoveryCode(e)); });
        }, i * PROBE_GAP_MS));
      }
    }).catch((e: Object): void => {
      if (generation !== this.generation) return;
      recordDiscovery('disc-ws-bind', false, discoveryCode(e));
      this.stop();
    });
  }

  stop(): void {
    this.generation++;
    for (const t of this.timers) clearTimeout(t);
    this.timers = [];
    const sock: socket.MulticastSocket | undefined = this.sock;
    this.sock = undefined;
    if (sock === undefined) return;
    if (this.active) recordDiscovery('disc-ws-recv', true, undefined, this.datagrams, this.matches);
    this.active = false;
    try {
      sock.off('message');
    } catch (e) {
      recordDiscovery('disc-ws-recv', false, discoveryCode(e as Object));
    }
    sock.close().catch((e: Object): void => { recordDiscovery('disc-ws-recv', false, discoveryCode(e)); });
  }
}
