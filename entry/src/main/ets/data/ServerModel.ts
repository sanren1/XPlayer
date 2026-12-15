export type ServerProtocol = 'webdav' | 'ftp' | 'smb' | 'jellyfin' | 'emby';
type RemoteServerProtocol = 'ftp' | 'smb';

/** A saved server's password lives only in the Asset Store under credentialAlias(). */
export interface SavedServer {
  readonly id: string;
  readonly name: string;
  readonly protocol?: ServerProtocol;
  readonly scheme: 'http' | 'https' | RemoteServerProtocol;
  readonly host: string;
  readonly port?: number;
  readonly path: string;
  readonly username: string;
  readonly authType: 'basic' | 'digest';
  readonly share?: string;
  readonly domain?: string;
  readonly serverUserId?: string;
  readonly serverDeviceId?: string;
  readonly apiPrefix?: string;
}

export interface ServerAddress {
  readonly scheme: 'http' | 'https' | RemoteServerProtocol;
  readonly host: string;
  readonly port?: number;
  readonly path: string;
  readonly share?: string;
}

export const SAVED_SERVER_KEYS: ReadonlyArray<string> = [
  'id', 'name', 'protocol', 'scheme', 'host', 'port', 'path', 'username', 'authType',
  'share', 'domain', 'serverUserId', 'serverDeviceId', 'apiPrefix'
];

export function isMediaServerProtocol(protocol: ServerProtocol): boolean {
  return protocol === 'jellyfin' || protocol === 'emby';
}

export function getServerProtocol(server: SavedServer): ServerProtocol {
  return server.protocol === undefined ? 'webdav' : server.protocol;
}

export function serverProtocolLabel(server: SavedServer): string {
  const protocol: ServerProtocol = getServerProtocol(server);
  if (protocol === 'jellyfin') return 'Jellyfin';
  if (protocol === 'emby') return 'Emby';
  return protocol === 'smb' ? 'SMB' : protocol === 'ftp' ? 'FTP' : 'WebDAV';
}

function isValidServerPort(port: number | undefined): boolean {
  return port === undefined || (Number.isInteger(port) && port >= 1 && port <= 65535);
}

function isValidRemoteSegment(segment: string): boolean {
  return segment !== '.' && segment !== '..' && !/[/\\\u0000-\u001f\u007f]/.test(segment);
}

function normalizeRemotePath(path: string): string | undefined {
  if (!path.startsWith('/') || /[\u0000-\u0020\u007f?#\\]/.test(path)) return undefined;
  const segments: Array<string> = path.split('/');
  try {
    for (let i: number = 0; i < segments.length; i++) {
      const decoded: string = decodeURIComponent(segments[i]);
      if (!isValidRemoteSegment(decoded)) return undefined;
      segments[i] = encodeURIComponent(decoded);
    }
  } catch (_) {
    return undefined;
  }
  return segments.join('/');
}

/** FTP stores an absolute path. SMB stores the decoded share and a path relative to its root. */
export function parseRemoteServerAddress(protocol: RemoteServerProtocol, value: string): ServerAddress | undefined {
  const match: RegExpMatchArray | null = value.match(
    /^(ftp|smb):\/\/([A-Za-z0-9](?:[A-Za-z0-9.-]*[A-Za-z0-9])?)(?::(\d{1,5}))?(\/[^?#]*)?$/i);
  if (match === null || match[1].toLowerCase() !== protocol) return undefined;
  const port: number | undefined = match[3] === undefined ? undefined : Number(match[3]);
  const path: string | undefined = normalizeRemotePath(match[4] ?? '/');
  if (!isValidServerPort(port) || path === undefined) return undefined;
  if (protocol === 'ftp' || path === '/') {
    return { scheme: protocol, host: match[2], port: port, path: path, share: undefined };
  }
  const separator: number = path.indexOf('/', 1);
  const encodedShare: string = separator < 0 ? path.substring(1) : path.substring(1, separator);
  if (encodedShare.length === 0) return undefined;
  return { scheme: protocol, host: match[2], port: port, path: separator < 0 ? '/' : path.substring(separator),
    share: decodeURIComponent(encodedShare) };
}

export function isValidSavedServer(s: SavedServer): boolean {
  if (typeof s.id !== 'string' || s.id.length === 0 || typeof s.name !== 'string' || s.name.length === 0 ||
    typeof s.host !== 'string' || s.host.length === 0 || !isValidServerPort(s.port) ||
    typeof s.path !== 'string' || typeof s.username !== 'string') return false;
  const protocol: ServerProtocol = getServerProtocol(s);
  if (protocol === 'webdav') {
    return (s.scheme === 'http' || s.scheme === 'https') && !/[@:/\s]/.test(s.host) &&
      (s.authType === 'basic' || s.authType === 'digest') && s.share === undefined && s.domain === undefined;
  }
  if (isMediaServerProtocol(protocol)) {
    const validPath: boolean = s.path.startsWith('/') && !/[\s\u0000-\u001f\u007f?#\\]/.test(s.path);
    const validUserId: boolean = s.serverUserId === undefined ||
      (typeof s.serverUserId === 'string' && s.serverUserId.length > 0 &&
        !/[\s\u0000-\u001f\u007f/\\?#]/.test(s.serverUserId));
    const validDeviceId: boolean = s.serverDeviceId === undefined ||
      (typeof s.serverDeviceId === 'string' && s.serverDeviceId.length > 0 &&
        !/[\s\u0000-\u001f\u007f"\\]/.test(s.serverDeviceId));
    const validApiPrefix: boolean = s.apiPrefix === undefined ||
      (typeof s.apiPrefix === 'string' &&
        (s.apiPrefix === '' || (s.apiPrefix.startsWith('/') && !/[\s\u0000-\u001f\u007f?#\\]/.test(s.apiPrefix))));
    return (s.scheme === 'http' || s.scheme === 'https') && !/[@:/\s]/.test(s.host) &&
      s.authType === 'basic' && s.share === undefined && s.domain === undefined &&
      !/[\r\n\0]/.test(s.username) && validPath && validUserId && validDeviceId && validApiPrefix;
  }
  if ((protocol !== 'ftp' && protocol !== 'smb') || s.scheme !== protocol || s.authType !== 'basic' ||
    !/^[A-Za-z0-9](?:[A-Za-z0-9.-]*[A-Za-z0-9])?$/.test(s.host) || /[\r\n\0]/.test(s.username) ||
    normalizeRemotePath(s.path) === undefined) return false;
  if (protocol === 'ftp') return s.share === undefined && s.domain === undefined;
  return (s.share === undefined ? s.path === '/' :
    typeof s.share === 'string' && s.share.length > 0 && isValidRemoteSegment(s.share)) &&
    (s.domain === undefined || (typeof s.domain === 'string' && !/[\r\n\0]/.test(s.domain)));
}

export function credentialAlias(serverId: string): string {
  return `xplayer.server.${serverId}`;
}

export interface ServerFormFields {
  host: string;
  port: string;
  path: string;
  share: string;
  domain: string;
  username: string;
  password: string;
  plainConfirmed: boolean;
}

/** Switching protocol clears everything except the name, which the caller keeps. */
export function clearedServerForm(): ServerFormFields {
  return { host: '', port: '', path: '', share: '', domain: '', username: '', password: '', plainConfirmed: false };
}

export function defaultServerPort(scheme: string, protocol?: ServerProtocol): number {
  if (protocol === 'jellyfin' || protocol === 'emby') {
    return scheme === 'https' ? 443 : 8096;
  }
  return scheme === 'https' ? 443 : scheme === 'ftp' ? 21 : scheme === 'smb' ? 445 : 80;
}

/** '' means "use the default" (undefined); null means invalid. */
export function parseServerPortInput(text: string): number | undefined | null {
  const t: string = text.trim();
  if (t.length === 0) return undefined;
  if (!/^\d{1,5}$/.test(t)) return null;
  const port: number = Number(t);
  return port >= 1 && port <= 65535 ? port : null;
}

/** Trimmed host, or undefined when it holds spaces, '/', '@' or '://'. */
export function cleanServerHost(text: string): string | undefined {
  const host: string = text.trim();
  return host.length === 0 || /[\s/\\@]/.test(host) || host.includes('://') ? undefined : host;
}

export interface PastedServerUrl {
  readonly scheme: string;
  readonly host: string;
  readonly port: string;
  readonly path: string;
  readonly share: string;
}

function safeDecode(s: string): string {
  try {
    return decodeURIComponent(s);
  } catch (_) {
    return s;
  }
}

/** A full URL pasted into the host box is split into its parts; anything else returns undefined. */
export function parsePastedServerUrl(text: string, protocol: ServerProtocol): PastedServerUrl | undefined {
  const m: RegExpMatchArray | null = text.trim().match(/^([A-Za-z][A-Za-z0-9+.-]*):\/\/([^/?#@\s]+)(\/[^?#\s]*)?(?:[?#].*)?$/);
  if (m === null) return undefined;
  const hp: RegExpMatchArray | null = m[2].match(/^(\[[0-9a-fA-F:.]+\]|[^:]+)(?::(\d{1,5}))?$/);
  if (hp === null) return undefined;
  let path: string = m[3] === undefined ? '' : m[3];
  let share: string = '';
  if (protocol === 'smb') {
    const parts: Array<string> = path.split('/').filter((s: string): boolean => s.length > 0);
    share = parts.length > 0 ? safeDecode(parts[0]) : '';
    path = parts.length > 1 ? `/${parts.slice(1).join('/')}` : '';
  } else if (path === '/') {
    path = '';
  }
  return { scheme: m[1].toLowerCase(), host: hp[1], port: hp[2] === undefined ? '' : hp[2], path: path, share: share };
}

export interface EndpointKey {
  readonly scheme: string;
  readonly host: string;
  readonly port: string;
}

/** The plaintext confirmation survives edits to anything except scheme, host and port. */
export function plainConfirmKept(prev: EndpointKey, next: EndpointKey): boolean {
  return prev.scheme === next.scheme && prev.host.trim() === next.host.trim() && prev.port.trim() === next.port.trim();
}

/** A saved plaintext server could only have been saved confirmed. */
export function initialPlainConfirmed(server: SavedServer | undefined): boolean {
  return server !== undefined && (server.scheme === 'http' || server.scheme === 'ftp');
}
