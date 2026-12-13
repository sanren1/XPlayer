// NetBIOS name service (UDP 137) pure parts: Node Status request builder and bounded reply parser. No I/O, nothing logged.

export const NBNS_PORT = 137;
const NBNS_MAX_BYTES = 1024;

export interface NbnsReply {
  name?: string; // first unique workstation/file-server name; printable ASCII only
}

// 50 bytes: header, wildcard name "*" (first-level encoded), type NBSTAT 0x21, class IN.
export function buildNodeStatusRequest(txId: number): Uint8Array {
  const b = new Uint8Array(50);
  b[0] = (txId >> 8) & 0xff;
  b[1] = txId & 0xff;
  b[5] = 1; // QDCOUNT
  b[12] = 0x20;
  b[13] = 0x43; // 'C'
  b[14] = 0x4b; // 'K' => '*'
  for (let i = 15; i < 45; i++) b[i] = 0x41; // 15 x 0x00 => 'AA'
  b[46] = 0x00;
  b[47] = 0x21;
  b[49] = 0x01;
  return b;
}

// Returns undefined unless the datagram is a well-formed NBSTAT response; name is absent when no usable one is present.
export function parseNodeStatusReply(data: Uint8Array): NbnsReply | undefined {
  const b = data.length > NBNS_MAX_BYTES ? data.subarray(0, NBNS_MAX_BYTES) : data;
  if (b.length < 12 || (b[2] & 0x80) === 0 || ((b[3] & 0x0f) !== 0) || ((b[6] << 8) | b[7]) < 1) return undefined;
  let p = 12;
  for (;;) { // answer name: labels or a compression pointer
    if (p >= b.length) return undefined;
    const l = b[p];
    if ((l & 0xc0) === 0xc0) { p += 2; break; }
    if (l > 63) return undefined;
    p += 1 + l;
    if (l === 0) break;
  }
  if (p + 11 > b.length) return undefined;
  if (((b[p] << 8) | b[p + 1]) !== 0x21) return undefined;
  p += 10; // type, class, ttl, rdlength
  const count = b[p++];
  for (let i = 0; i < count && p + 18 <= b.length; i++, p += 18) {
    const suffix = b[p + 15];
    const flags = (b[p + 16] << 8) | b[p + 17];
    if ((flags & 0x8000) !== 0 || (suffix !== 0x00 && suffix !== 0x20)) continue;
    let name = '';
    for (let j = 0; j < 15; j++) name += String.fromCharCode(b[p + j]);
    name = name.replace(/ +$/, '');
    return /^[\x21-\x7e]+$/.test(name) ? { name } : {};
  }
  return {};
}

// A weak entry still named by its bare IP is worth one NBSTAT lookup; named or unknown (mDNS) hosts are not.
export function needsNameLookup(entryName: string | undefined, host: string): boolean {
  return entryName === host;
}

// Priority for hosts found by WS-Discovery/NetBIOS only (mDNS always wins): a real name beats the bare IP; first name wins.
export function weakEntryAction(existingName: string | undefined, host: string, name: string): 'add' | 'upgrade' | 'skip' {
  if (existingName === undefined) return 'add';
  return existingName === host && name !== host ? 'upgrade' : 'skip';
}
