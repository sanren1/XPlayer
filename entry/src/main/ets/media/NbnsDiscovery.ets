import { socket } from '@kit.NetworkKit';
import { buildNodeStatusRequest, NBNS_PORT, parseNodeStatusReply } from './NbnsProtocol';
import { discoveryCode, recordDiscovery } from './DiscoveryDiag';

const RETRY_MS = 500;

// NetBIOS Node Status (UDP 137) name lookup: one unicast NBSTAT per host that WS-Discovery found without a name (Windows ignores multicast-style probes).
// One socket per session. INTERNET only; addresses and names are never logged, only counts.
export class NbnsDiscovery {
  private sock?: socket.UDPSocket;
  private ready?: Promise<void>;
  private timers: number[] = [];
  private generation: number = 0;
  private asked: Set<string> = new Set<string>();
  private answered: Set<string> = new Set<string>();
  private sent: number = 0;
  private sendFail: number = 0;
  private sendCode?: number;
  private replied: number = 0;
  private named: number = 0;
  private active: boolean = false;

  // Calls onName(ipv4, name) when a looked-up host answers with a printable name.
  start(onName: (host: string, name: string) => void): void {
    this.stop();
    const generation: number = ++this.generation;
    this.asked.clear();
    this.answered.clear();
    this.sent = 0;
    this.sendFail = 0;
    this.sendCode = undefined;
    this.replied = 0;
    this.named = 0;
    this.active = true;
    const sock: socket.UDPSocket = socket.constructUDPSocketInstance();
    this.sock = sock;
    sock.on('message', (msg: socket.SocketMessageInfo): void => {
      const host: string = msg.remoteInfo.address;
      if (generation !== this.generation || msg.remoteInfo.family !== 'IPv4' || !this.asked.has(host) || this.answered.has(host)) return;
      const reply = parseNodeStatusReply(new Uint8Array(msg.message));
      if (reply === undefined) return;
      this.answered.add(host);
      this.replied++;
      if (reply.name === undefined) return;
      this.named++;
      onName(host, reply.name);
    });
    this.ready = sock.bind({ address: '0.0.0.0', family: 1, port: 0 }).then((): void => {
      recordDiscovery('disc-nb-bind', true);
    }).catch((e: Object): void => {
      if (generation !== this.generation) return;
      recordDiscovery('disc-nb-bind', false, discoveryCode(e));
      this.stop();
    });
  }

  // Asks `host` once for its name, retrying after RETRY_MS if it has not answered.
  lookup(host: string): void {
    const sock: socket.UDPSocket | undefined = this.sock;
    const ready: Promise<void> | undefined = this.ready;
    if (sock === undefined || ready === undefined || this.asked.has(host)) return;
    this.asked.add(host);
    const generation: number = this.generation;
    ready.then((): void => {
      if (generation !== this.generation) return;
      this.send(sock, host, 0x5850);
      this.timers.push(setTimeout((): void => {
        if (generation === this.generation && !this.answered.has(host)) this.send(sock, host, 0x5851);
      }, RETRY_MS));
    });
  }

  private send(sock: socket.UDPSocket, address: string, txId: number): void {
    this.sent++;
    sock.send({ data: buildNodeStatusRequest(txId).buffer as ArrayBuffer, address: { address, family: 1, port: NBNS_PORT } })
      .catch((e: Object): void => { this.sendFail++; this.sendCode = discoveryCode(e); });
  }

  stop(): void {
    this.generation++;
    for (const t of this.timers) clearTimeout(t);
    this.timers = [];
    const sock: socket.UDPSocket | undefined = this.sock;
    this.sock = undefined;
    this.ready = undefined;
    if (sock === undefined) return;
    if (this.active) {
      // send: quantity = requests sent, secondary = failed; recv: quantity = replied, secondary = named
      recordDiscovery('disc-nb-send', this.sendFail === 0, this.sendCode, this.sent, this.sendFail);
      recordDiscovery('disc-nb-recv', true, undefined, this.replied, this.named);
    }
    this.active = false;
    try {
      sock.off('message');
    } catch (e) {
      recordDiscovery('disc-nb-recv', false, discoveryCode(e as Object));
    }
    sock.close().catch((e: Object): void => { recordDiscovery('disc-nb-recv', false, discoveryCode(e)); });
  }
}
