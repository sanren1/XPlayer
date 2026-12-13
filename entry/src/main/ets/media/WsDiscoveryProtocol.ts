// WS-Discovery (SOAP-over-UDP) pure parts: probe builder, ProbeMatches parser, dedupe merge. No I/O, nothing logged.

export const WSD_GROUP = '239.255.255.250';
export const WSD_PORT = 3702;
export const WSD_MAX_BYTES = 65536;

export interface WsHost {
  host: string;
  port: number;
}

export function buildProbe(messageId: string): string {
  return '<?xml version="1.0" encoding="utf-8"?>' +
    '<soap:Envelope xmlns:soap="http://www.w3.org/2003/05/soap-envelope"' +
    ' xmlns:wsa="http://schemas.xmlsoap.org/ws/2004/08/addressing"' +
    ' xmlns:wsd="http://schemas.xmlsoap.org/ws/2005/04/discovery"' +
    ' xmlns:wsdp="http://schemas.xmlsoap.org/ws/2006/02/devprof">' +
    '<soap:Header>' +
    '<wsa:To>urn:schemas-xmlsoap-org:ws:2005:04:discovery</wsa:To>' +
    '<wsa:Action>http://schemas.xmlsoap.org/ws/2005/04/discovery/Probe</wsa:Action>' +
    `<wsa:MessageID>urn:uuid:${messageId}</wsa:MessageID>` +
    '</soap:Header><soap:Body><wsd:Probe><wsd:Types>wsdp:Device</wsd:Types></wsd:Probe></soap:Body></soap:Envelope>';
}

export function newMessageId(random: () => number = Math.random): string {
  const h = (n: number): string => {
    let s = '';
    for (let i = 0; i < n; i++) s += Math.floor(random() * 16).toString(16);
    return s;
  };
  return `${h(8)}-${h(4)}-4${h(3)}-${'89ab'[Math.floor(random() * 4)]}${h(3)}-${h(12)}`;
}

function isIpv4(s: string): boolean {
  const m = /^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$/.exec(s);
  if (m === null) return false;
  for (let i = 1; i <= 4; i++) if (Number(m[i]) > 255) return false;
  return true;
}

// Returns the responder's IPv4 or undefined when the datagram is not a ProbeMatches.
// sender is the UDP source address; XAddrs (http://IP:port/...) is the fallback when sender is not IPv4.
export function parseProbeMatches(text: string, sender: string): string | undefined {
  const t: string = text.length > WSD_MAX_BYTES ? text.substring(0, WSD_MAX_BYTES) : text;
  if (t.indexOf('ProbeMatches') < 0 || t.indexOf('ProbeMatch') < 0) return undefined;
  if (isIpv4(sender)) return sender;
  const m = /<(?:[A-Za-z0-9]+:)?XAddrs>[^<]{0,2048}?https?:\/\/(\d{1,3}(?:\.\d{1,3}){3})[:/\s<]/.exec(t);
  return m !== null && isIpv4(m[1]) ? m[1] : undefined;
}

// Keeps the first entry per host; `preferred` (mDNS, has a name) wins over `extra`.
export function mergeByHost<T extends { host: string }>(preferred: T[], extra: T[]): T[] {
  const seen = new Set<string>();
  const out: T[] = [];
  for (const d of preferred.concat(extra)) {
    if (seen.has(d.host)) continue;
    seen.add(d.host);
    out.push(d);
  }
  return out;
}
