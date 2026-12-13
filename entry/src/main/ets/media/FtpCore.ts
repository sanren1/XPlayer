import { ReadOnlyNetworkError } from './ReadOnlyNetworkSource.ts';
import type { ReadOnlyNetworkEntry } from './ReadOnlyNetworkSource.ts';

export const MAX_FTP_REPLY_BYTES: number = 65536;

export interface FtpReply {
  readonly code: number;
  readonly text: string;
}

/** FTP reply framing is ASCII. Keep other bytes opaque because only reply codes and numeric fields are used. */
export class FtpReplyReader {
  private pending: string = '';
  private multilineCode: number = 0;
  private replyBytes: number = 0;

  push(bytes: Uint8Array): void {
    if (this.replyBytes + this.pending.length + bytes.length > MAX_FTP_REPLY_BYTES) {
      throw new ReadOnlyNetworkError('UNSUPPORTED_RESPONSE', 'reply');
    }
    let chunk: string = '';
    for (const byte of bytes) chunk += String.fromCharCode(byte);
    this.pending += chunk;
  }

  take(): FtpReply | undefined {
    let end: number = this.pending.indexOf('\r\n');
    while (end >= 0) {
      const line: string = this.pending.slice(0, end);
      this.pending = this.pending.slice(end + 2);
      this.replyBytes += end + 2;
      const match: RegExpMatchArray | null = line.match(/^([1-5]\d{2})([ -])(.*)$/);
      if (this.multilineCode === 0) {
        if (match === null) throw new ReadOnlyNetworkError('UNSUPPORTED_RESPONSE', 'reply');
        this.multilineCode = Number(match[1]);
      }
      if (match !== null && Number(match[1]) === this.multilineCode && match[2] === ' ') {
        const reply: FtpReply = { code: this.multilineCode, text: match[3] };
        this.multilineCode = 0;
        this.replyBytes = 0;
        return reply;
      }
      end = this.pending.indexOf('\r\n');
    }
    return undefined;
  }
}

export function parseEpsvPort(text: string): number {
  const match: RegExpMatchArray | null = text.match(/\(([!-~])\1\1(\d{1,5})\1\)/);
  const port: number = match === null ? 0 : Number(match[2]);
  if (port < 1 || port > 65535) throw new ReadOnlyNetworkError('UNSUPPORTED_RESPONSE', 'EPSV');
  return port;
}

/** RFC 959 advertises an address, but only its port is used with the control peer. */
export function parsePasvPort(text: string): number {
  const match: RegExpMatchArray | null = text.match(/\((\d{1,3}(?:,\d{1,3}){5})\)/);
  if (match === null) throw new ReadOnlyNetworkError('UNSUPPORTED_RESPONSE', 'PASV');
  const fields: number[] = match[1].split(',').map((field: string): number => Number(field));
  const port: number = fields[4] * 256 + fields[5];
  if (fields.some((field: number): boolean => field > 255) || port === 0) {
    throw new ReadOnlyNetworkError('UNSUPPORTED_RESPONSE', 'PASV');
  }
  return port;
}

function validFtpName(name: string): boolean {
  return name.length > 0 && name !== '.' && name !== '..' && !/[\/\\\r\n\0]/.test(name);
}

function canonicalFtpPath(path: string): string {
  if (!path.startsWith('/') || /[?#\\\r\n\0]/.test(path)) {
    throw new ReadOnlyNetworkError('INVALID_ENDPOINT', 'path');
  }
  try {
    const segments: string[] = path.split('/').filter((segment: string): boolean => segment.length > 0)
      .map((segment: string): string => {
      const name: string = decodeURIComponent(segment);
      if (!validFtpName(name)) throw new ReadOnlyNetworkError('INVALID_ENDPOINT', 'path');
      return encodeURIComponent(name);
    });
    return '/' + segments.join('/');
  } catch (_) {
    throw new ReadOnlyNetworkError('INVALID_ENDPOINT', 'path');
  }
}

export function normalizeFtpPath(root: string, path: string): string {
  const base: string = canonicalFtpPath(root);
  const canonical: string = canonicalFtpPath(path);
  if (base !== '/' && canonical !== base && !canonical.startsWith(base + '/')) {
    throw new ReadOnlyNetworkError('INVALID_ENDPOINT', 'path');
  }
  return canonical;
}

export function validateFtpArgument(argument: string, credentials: boolean = false): void {
  if (/[\r\n\0]/.test(argument)) {
    throw new ReadOnlyNetworkError(credentials ? 'INVALID_CREDENTIALS' : 'INVALID_ENDPOINT', 'command');
  }
}

export function parseFtpSize(text: string): number | undefined {
  if (!/^\d+$/.test(text)) return undefined;
  const size: number = Number(text);
  return Number.isSafeInteger(size) ? size : undefined;
}

function mlsdTime(value: string): number | undefined {
  const match: RegExpMatchArray | null = value.match(/^(\d{4})(\d{2})(\d{2})(\d{2})(\d{2})(\d{2})(?:\.(\d+))?$/);
  if (match === null) return undefined;
  const millis: string = (match[7] ?? '').padEnd(3, '0').slice(0, 3);
  const iso: string = `${match[1]}-${match[2]}-${match[3]}T${match[4]}:${match[5]}:${match[6]}.${millis}Z`;
  const time: number = Date.parse(iso);
  if (!Number.isFinite(time) || new Date(time).toISOString() !== iso) return undefined;
  return time;
}

export function parseFtpListing(text: string, directory: string, machineReadable: boolean): ReadonlyArray<ReadOnlyNetworkEntry> {
  const entries: ReadOnlyNetworkEntry[] = [];
  const prefix: string = directory === '/' ? '' : directory;
  for (const line of text.split(/\r?\n/)) {
    if (line.length === 0 || (!machineReadable && /^total \d+$/.test(line))) continue;
    let name: string;
    let isDirectory: boolean;
    let size: number | undefined;
    let modifiedTimeMs: number | undefined;
    if (machineReadable) {
      const separator: number = line.indexOf(' ');
      // RFC 3659 also allows an absent facts field, which cannot identify a file type.
      if (separator <= 0) continue;
      name = line.slice(separator + 1);
      const facts: Map<string, string> = new Map<string, string>();
      for (const fact of line.slice(0, separator).split(';')) {
        const equals: number = fact.indexOf('=');
        if (equals > 0) facts.set(fact.slice(0, equals).toLowerCase(), fact.slice(equals + 1));
      }
      const type: string = (facts.get('type') ?? '').toLowerCase();
      if (type !== 'file' && type !== 'dir') continue;
      isDirectory = type === 'dir';
      size = isDirectory ? undefined : parseFtpSize(facts.get('size') ?? '');
      modifiedTimeMs = mlsdTime(facts.get('modify') ?? '');
    } else {
      const match: RegExpMatchArray | null = line.match(
        /^([bcdlps-])\S{9,10}\s+\d+\s+\S+\s+\S+\s+(\d+)\s+[A-Za-z]{3}\s+\d{1,2}\s+(?:\d{4}|\d{1,2}:\d{2}) (.*)$/);
      if (match === null) throw new ReadOnlyNetworkError('UNSUPPORTED_RESPONSE', 'LIST');
      if (match[1] !== 'd' && match[1] !== '-') continue;
      name = match[3];
      isDirectory = match[1] === 'd';
      size = isDirectory ? undefined : parseFtpSize(match[2]);
    }
    if (!validFtpName(name)) continue;
    entries.push({ path: prefix + '/' + encodeURIComponent(name), name, isDirectory, size, modifiedTimeMs });
  }
  return entries;
}
