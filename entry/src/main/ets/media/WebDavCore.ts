import type {
  NetworkCredentialSession,
  ReadOnlyNetworkEndpoint,
  ReadOnlyNetworkEntry,
  ReadOnlyNetworkRange
} from './ReadOnlyNetworkSource';

export class WebDavCoreError extends Error {
  readonly code: 'INVALID_ENDPOINT' | 'INVALID_CREDENTIALS' | 'UNSUPPORTED_RESPONSE' |
    'RANGE_MISMATCH' | 'PROTOCOL_ERROR' | 'TRANSPORT_FAILED' | 'NOT_WEBDAV';
  readonly operation: string;

  constructor(code: 'INVALID_ENDPOINT' | 'INVALID_CREDENTIALS' | 'UNSUPPORTED_RESPONSE' |
    'RANGE_MISMATCH' | 'PROTOCOL_ERROR' | 'TRANSPORT_FAILED' | 'NOT_WEBDAV', operation: string) {
    super(`NETWORK_${code}`);
    this.code = code;
    this.operation = operation;
  }
}

export interface WebDavEndpoint extends ReadOnlyNetworkEndpoint {
  readonly scheme: 'http' | 'https';
}

export interface WebDavRequest {
  readonly method: 'PROPFIND' | 'GET' | 'DELETE';
  readonly path: string;
  readonly headers: Readonly<Record<string, string>>;
}

export interface WebDavHttpResponse {
  readonly status: number;
  readonly headers: Readonly<Record<string, string>>;
  readonly body: ArrayBuffer;
}

export interface WebDavXmlResponse {
  readonly status: number;
  readonly body: string;
}

export function parseWebDavAddress(value: string): WebDavEndpoint {
  if (value.length === 0 || /[\u0000-\u0020\u007f]/.test(value)) {
    throw new WebDavCoreError('INVALID_ENDPOINT', 'address');
  }
  const match: RegExpMatchArray | null = value.match(
    /^(https?):\/\/(\[[0-9a-f:.]+\]|[A-Za-z0-9](?:[A-Za-z0-9.-]*[A-Za-z0-9])?)(?::(\d{1,5}))?(\/[^?#]*)?$/i);
  if (match === null) throw new WebDavCoreError('INVALID_ENDPOINT', 'address');
  const endpoint: ReadOnlyNetworkEndpoint = {
    scheme: match[1].toLowerCase() as 'http' | 'https',
    host: match[2],
    port: match[3] === undefined ? undefined : Number(match[3]),
    path: match[4] === undefined ? '/' : match[4]
  };
  return validateWebDavEndpoint(endpoint);
}

/** Percent-encodes each segment once (already-encoded input is not double-encoded), so a typed Unicode path matches the server's hrefs. */
export function encodeEndpointPath(path: string): string {
  return path.split('/').map((segment: string): string => {
    let decoded: string = segment;
    try {
      decoded = decodeURIComponent(segment);
    } catch (_) {
      // keep the raw segment
    }
    return encodeURIComponent(decoded);
  }).join('/');
}

export function validateWebDavEndpoint(endpoint: ReadOnlyNetworkEndpoint): WebDavEndpoint {
  const validHost: boolean = /^\[[0-9a-f:.]+\]$/i.test(endpoint.host) ||
    /^[A-Za-z0-9](?:[A-Za-z0-9.-]*[A-Za-z0-9])?$/.test(endpoint.host);
  if ((endpoint.scheme !== 'http' && endpoint.scheme !== 'https') || !validHost ||
    endpoint.path.length === 0 || !endpoint.path.startsWith('/') || /[\u0000-\u0020\u007f?#\\]/.test(endpoint.path) ||
    /[\u0000-\u001f\u007f@?#\\]/.test(endpoint.host) ||
    (endpoint.port !== undefined && (!Number.isInteger(endpoint.port) || endpoint.port < 1 || endpoint.port > 65535))) {
    throw new WebDavCoreError('INVALID_ENDPOINT', 'endpoint');
  }
  return endpoint as WebDavEndpoint;
}

export function validateNetworkCredentials(credentials: NetworkCredentialSession): void {
  if (!credentials.hasValue()) throw new WebDavCoreError('INVALID_CREDENTIALS', 'credentials');
}

export function buildWebDavPropFindRequest(path: string): WebDavRequest {
  if (path.length === 0 || !path.startsWith('/') || /[\u0000-\u001f\u007f?#]/.test(path)) {
    throw new WebDavCoreError('INVALID_ENDPOINT', 'propfind');
  }
  return {
    method: 'PROPFIND',
    path,
    headers: { 'Depth': '1' }
  };
}

export function buildWebDavRangeRequest(path: string, range: ReadOnlyNetworkRange): WebDavRequest {
  if (path.length === 0 || !path.startsWith('/') || /[\u0000-\u001f\u007f?#]/.test(path) || !isValidRange(range)) {
    throw new WebDavCoreError('INVALID_ENDPOINT', 'range');
  }
  return {
    method: 'GET',
    path,
    headers: { 'Range': `bytes=${range.offset}-${range.offset + range.length - 1}` }
  };
}

export function normalizeWebDavPath(endpoint: WebDavEndpoint, path: string): string {
  return normalizeAndConfinePath(path, endpoint.path);
}

export function parseWebDavMultiStatus(response: WebDavXmlResponse, endpoint: WebDavEndpoint,
  requestPath: string = endpoint.path): ReadonlyArray<ReadOnlyNetworkEntry> {
  if (response.status === 401 || response.status === 403) throw new WebDavCoreError('INVALID_CREDENTIALS', 'propfind');
  // The address is a web page or app, not a WebDAV endpoint. 404 only counts on the configured root: a missing subfolder is just missing.
  if (response.status === 405 || response.status === 501 ||
    (response.status === 404 && requestPath.replace(/\/+$/, '') === endpoint.path.replace(/\/+$/, ''))) {
    throw new WebDavCoreError('NOT_WEBDAV', 'propfind');
  }
  if (response.status !== 207) throw new WebDavCoreError('UNSUPPORTED_RESPONSE', 'propfind');
  const blocks: RegExpMatchArray | null = response.body.match(/<(?:[A-Za-z_][\w.-]*:)?response\b[^>]*>[\s\S]*?<\/(?:[A-Za-z_][\w.-]*:)?response\s*>/gi);
  if (blocks === null) throw new WebDavCoreError('PROTOCOL_ERROR', 'propfind');
  const entries: ReadOnlyNetworkEntry[] = [];
  for (const block of blocks) {
    const href: string | undefined = textTag(block, 'href');
    if (href === undefined || href.length === 0) continue;
    const status: string | undefined = textTag(block, 'status');
    if (status !== undefined && !/\s2\d\d\s/.test(status)) continue;
    const encodedPath: string = resolveHref(href, endpoint, requestPath);
    const rawName: string | undefined = textTag(block, 'displayname');
    const lengthText: string | undefined = textTag(block, 'getcontentlength');
    const modifiedText: string | undefined = textTag(block, 'getlastmodified');
    const isDirectory: boolean = /<(?:[A-Za-z_][\w.-]*:)?collection\b[^>]*\/?\s*>/i.test(block);
    const size: number | undefined = isDirectory ? undefined : parseNonNegativeInteger(lengthText);
    const modifiedTimeMs: number | undefined = modifiedText === undefined ? undefined : Date.parse(modifiedText);
    entries.push({
      path: encodedPath,
      name: rawName === undefined || rawName.length === 0 ? lastPathName(encodedPath) : decodeUrlText(rawName),
      isDirectory,
      size,
      modifiedTimeMs: Number.isFinite(modifiedTimeMs) ? modifiedTimeMs : undefined
    });
  }
  return entries;
}

export function validateWebDavRangeResponse(response: WebDavHttpResponse, range: ReadOnlyNetworkRange,
  expectedSize?: number): ArrayBuffer {
  if (!isValidRange(range) || response.status !== 206) {
    throw new WebDavCoreError('RANGE_MISMATCH', 'readAt');
  }
  const contentRange: string | undefined = header(response.headers, 'content-range');
  const match: RegExpMatchArray | null = contentRange?.match(/^bytes\s+(\d+)-(\d+)\/(\d+|\*)$/i) ?? null;
  const expectedEnd: number = range.offset + range.length - 1;
  if (match === null || Number(match[1]) !== range.offset || Number(match[2]) !== expectedEnd ||
    (expectedSize !== undefined && match[3] !== '*' && Number(match[3]) !== expectedSize) ||
    response.body.byteLength !== range.length) {
    throw new WebDavCoreError('RANGE_MISMATCH', 'readAt');
  }
  return response.body;
}

function isValidRange(range: ReadOnlyNetworkRange): boolean {
  return Number.isSafeInteger(range.offset) && range.offset >= 0 &&
    Number.isSafeInteger(range.length) && range.length > 0;
}

function textTag(xml: string, name: string): string | undefined {
  const pattern: RegExp = new RegExp(`<(?:(?:[A-Za-z_][\\w.-]*):)?${name}\\b[^>]*>([\\s\\S]*?)<\\/(?:(?:[A-Za-z_][\\w.-]*):)?${name}\\s*>`, 'i');
  const match: RegExpMatchArray | null = xml.match(pattern);
  return match === null ? undefined : decodeXml(match[1].trim());
}

function resolveHref(href: string, endpoint: WebDavEndpoint, requestPath: string): string {
  const value: string = href.trim();
  if (value.length === 0 || /[\u0000-\u001f\u007f?#]/.test(value)) {
    throw new WebDavCoreError('PROTOCOL_ERROR', 'href');
  }
  if (value.indexOf('://') >= 0 || value.startsWith('//')) {
    const authorityStart: number = value.startsWith('//') ? 2 : value.indexOf('://') + 3;
    const authorityEnd: number = value.indexOf('/', authorityStart);
    const authority: string = authorityEnd < 0 ? value.slice(authorityStart) : value.slice(authorityStart, authorityEnd);
    if (authority.length === 0 || authority.indexOf('@') >= 0 || /[\u0000-\u001f\u007f?#]/.test(authority)) {
      throw new WebDavCoreError('PROTOCOL_ERROR', 'href');
    }
    const scheme: string = value.startsWith('//') ? endpoint.scheme : value.slice(0, value.indexOf('://')).toLowerCase();
    if (scheme !== endpoint.scheme) throw new WebDavCoreError('PROTOCOL_ERROR', 'href');
    if (!sameOrigin(authority, endpoint)) throw new WebDavCoreError('PROTOCOL_ERROR', 'href');
    const absolutePath: string = authorityEnd < 0 ? '/' : value.slice(authorityEnd);
    return normalizeAndConfinePath(absolutePath, endpoint.path);
  }
  if (value.startsWith('/')) return normalizeAndConfinePath(value, endpoint.path);
  const base: string = requestPath.endsWith('/') ? requestPath : `${requestPath}/`;
  return normalizeAndConfinePath(`${base}${value}`, endpoint.path);
}

function sameOrigin(authority: string, endpoint: WebDavEndpoint): boolean {
  const portIndex: number = authority.lastIndexOf(':');
  const host: string = portIndex > 0 && authority.indexOf(']') < portIndex ? authority.slice(0, portIndex) : authority;
  const portText: string | undefined = host === authority ? undefined : authority.slice(portIndex + 1);
  const actualPort: number = portText === undefined ? defaultPort(endpoint.scheme) : Number(portText);
  const expectedPort: number = endpoint.port ?? defaultPort(endpoint.scheme);
  return host.toLowerCase() === endpoint.host.toLowerCase() && Number.isInteger(actualPort) && actualPort === expectedPort;
}

function normalizeAndConfinePath(path: string, rootPath: string): string {
  const normalized: string = normalizePath(path);
  const root: string = normalizePath(rootPath);
  if (normalized !== root && !normalized.startsWith(`${root}/`)) {
    throw new WebDavCoreError('PROTOCOL_ERROR', 'href');
  }
  return normalized;
}

function normalizePath(path: string): string {
  if (!path.startsWith('/') || /[\u0000-\u001f\u007f?#]/.test(path)) {
    throw new WebDavCoreError('PROTOCOL_ERROR', 'href');
  }
  const segments: string[] = [];
  for (const segment of path.split('/')) {
    if (segment.length === 0 || segment === '.') continue;
    let decoded: string;
    try {
      decoded = decodeURIComponent(segment);
    } catch (_) {
      throw new WebDavCoreError('PROTOCOL_ERROR', 'href');
    }
    if (decoded === '..') {
      if (segments.length === 0) throw new WebDavCoreError('PROTOCOL_ERROR', 'href');
      segments.pop();
      continue;
    }
    if (decoded.indexOf('/') >= 0 || decoded.indexOf('\\') >= 0) {
      throw new WebDavCoreError('PROTOCOL_ERROR', 'href');
    }
    segments.push(segment);
  }
  return `/${segments.join('/')}`;
}

function defaultPort(scheme: 'http' | 'https'): number {
  return scheme === 'https' ? 443 : 80;
}

function lastPathName(path: string): string {
  const withoutQuery: string = path.split('?')[0].split('#')[0];
  const trimmed: string = withoutQuery.endsWith('/') ? withoutQuery.slice(0, -1) : withoutQuery;
  return decodeUrlText(trimmed.slice(trimmed.lastIndexOf('/') + 1));
}

function decodeUrlText(value: string): string {
  try {
    return decodeURIComponent(value);
  } catch (_) {
    throw new WebDavCoreError('PROTOCOL_ERROR', 'href');
  }
}

function decodeXml(value: string): string {
  return value.replace(/&#x([0-9a-f]+);/gi, (_: string, hex: string): string => String.fromCharCode(parseInt(hex, 16)))
    .replace(/&#(\d+);/g, (_: string, decimal: string): string => String.fromCharCode(parseInt(decimal, 10)))
    .replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&quot;/g, '"')
    .replace(/&apos;/g, "'").replace(/&amp;/g, '&');
}

function parseNonNegativeInteger(value: string | undefined): number | undefined {
  if (value === undefined || !/^\d+$/.test(value)) return undefined;
  const parsed: number = Number(value);
  return Number.isSafeInteger(parsed) ? parsed : undefined;
}

function header(headers: Readonly<Record<string, string>>, name: string): string | undefined {
  for (const key of Object.keys(headers)) if (key.toLowerCase() === name) return headers[key];
  return undefined;
}
