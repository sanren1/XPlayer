import { parseAnitomy } from './AnitomyParser.ts';
import { parseBtQualityTags, withBtQualitySeeders } from './BtQualityModel.ts';
import type { BtQualityTags } from './BtQualityModel.ts';
import { sanitizeBtTrackerUrl } from './TrackerListModel.ts';

export type BtSiteId = string;
export type BtSiteFilter = 'all' | BtSiteId;

export interface BtResourceItem {
  readonly id: string;
  readonly site: BtSiteId;
  readonly sourceName?: string;
  readonly infoHash?: string;
  readonly title: string;
  readonly subgroup?: string;
  readonly resolution?: string;
  readonly episodeLabel?: string;
  readonly sizeBytes?: number;
  readonly seeders?: number;
  readonly pubDateMs?: number;
  readonly magnetUrl?: string;
  readonly torrentUrl?: string;
  readonly detailUrl?: string;
  readonly fileIdx?: number;
  readonly exactMatch?: boolean;
  readonly qualityTags?: BtQualityTags;
}

export interface BtResourceOffer {
  readonly sourceId: string;
  readonly sourceName: string;
  readonly magnetUrl?: string;
  readonly torrentUrl?: string;
  readonly sizeBytes?: number;
  readonly seeders?: number;
  readonly pubDateMs?: number;
  readonly fileIdx?: number;
}

export interface BtMergedResourceItem {
  readonly key: string;
  readonly infoHash?: string;
  readonly title: string;
  readonly subgroup?: string;
  readonly resolution?: string;
  readonly episodeLabel?: string;
  readonly sizeBytes?: number;
  readonly seeders?: number;
  readonly pubDateMs?: number;
  readonly fileIdx?: number;
  readonly exactMatch?: boolean;
  readonly qualityTags?: BtQualityTags;
  readonly offers: Array<BtResourceOffer>;
}

export interface BtResourceLocation {
  readonly url: string;
  readonly torrent: boolean;
}

export function btResourceLocations(offers: ReadonlyArray<BtResourceOffer>): Array<BtResourceLocation> {
  const locations: Array<BtResourceLocation> = [];
  const seen: Set<string> = new Set();
  for (const torrent of [true, false]) {
    for (const offer of offers) {
      const url: string | undefined = torrent ? offer.torrentUrl : offer.magnetUrl;
      if (url === undefined || seen.has(url)) continue;
      seen.add(url);
      locations.push({ url, torrent });
    }
  }
  return locations;
}

export const MAX_BT_RSS_BYTES: number = 4 * 1024 * 1024;

interface RssItem {
  title: string;
  link: string;
  pubDate: string;
  torrentPubDate: string;
  author: string;
  contentLength: string;
  enclosureUrl: string;
  enclosureLength: string;
  torrentMagnet: string;
  torrentHash: string;
  seeders: string;
  torznabSize: string;
  torznabMagnet: string;
  torznabHash: string;
}

export function decodeXmlEntities(raw: string): string {
  return raw.replace(/&(amp|lt|gt|quot|apos|#x[0-9a-fA-F]+|#\d+);/g, (entity: string, name: string): string => {
    if (name === 'amp') return '&';
    if (name === 'lt') return '<';
    if (name === 'gt') return '>';
    if (name === 'quot') return '"';
    if (name === 'apos') return "'";
    const code: number = name.startsWith('#x') ? Number.parseInt(name.slice(2), 16) : Number(name.slice(1));
    return (code === 9 || code === 10 || code === 13 || code >= 32) &&
      (code < 0xd800 || code >= 0xe000) && code <= 0x10ffff ? String.fromCodePoint(code) : entity;
  });
}

function emptyItem(): RssItem {
  return {
    title: '', link: '', pubDate: '', torrentPubDate: '', author: '', contentLength: '', enclosureUrl: '',
    enclosureLength: '', torrentMagnet: '', torrentHash: '', seeders: '', torznabSize: '', torznabMagnet: '', torznabHash: ''
  };
}

function addText(item: RssItem, stack: Array<string>, text: string): void {
  if (stack.length === 4) {
    switch (stack[3]) {
      case 'title': item.title += text; break;
      case 'link': item.link += text; break;
      case 'pubDate': item.pubDate += text; break;
      case 'author': item.author += text; break;
      case 'magnetURI': item.torrentMagnet += text; break;
      case 'infoHash':
      case 'nyaa:infoHash':
      case 'torrent:infoHash':
      case 'torrent:info_hash': item.torrentHash += text; break;
      default: break;
    }
  } else if (stack.length === 5 && stack[3] === 'torrent') {
    if (stack[4] === 'contentLength') item.contentLength += text;
    if (stack[4] === 'pubDate') item.torrentPubDate += text;
    if (stack[4] === 'magnetURI') item.torrentMagnet += text;
    if (stack[4] === 'infoHash') item.torrentHash += text;
  }
}

function attribute(attrs: string, name: string): string {
  const pattern: RegExp = new RegExp('\\s' + name + '\\s*=\\s*(?:"([^"]*)"|\'([^\']*)\')');
  const match: RegExpMatchArray | null = pattern.exec(attrs);
  return match === null ? '' : decodeXmlEntities(match[1] ?? match[2]);
}

function parseFeed(xml: string): Array<RssItem> {
  if (xml.length === 0 || xml.length > MAX_BT_RSS_BYTES) return [];
  const token: RegExp = /<!\[CDATA\[([\s\S]*?)\]\]>|<!--[\s\S]*?-->|<\?xml(?:-stylesheet)?\s[\s\S]*?\?>|<\/([a-zA-Z_][\w:.-]*)\s*>|<([a-zA-Z_][\w:.-]*)((?:\s+[a-zA-Z_][\w:.-]*\s*=\s*(?:"[^"<]*"|'[^'<]*'))*\s*)(\/?)>|([^<]+)/gy;
  const items: Array<RssItem> = [];
  const stack: Array<string> = [];
  let current: RssItem | undefined;
  let rootSeen: boolean = false;
  let channelSeen: boolean = false;
  while (token.lastIndex < xml.length) {
    const hit: RegExpExecArray | null = token.exec(xml);
    if (hit === null) return [];
    if (hit[1] !== undefined || hit[6] !== undefined) {
      const text: string = hit[1] ?? decodeXmlEntities(hit[6]);
      if (stack.length === 0 && (hit[1] !== undefined || text.trim().length > 0)) return [];
      if (current !== undefined) addText(current, stack, text);
    } else if (hit[2] !== undefined) {
      if (stack.pop() !== hit[2]) return [];
      if (current !== undefined && stack.length === 2 && hit[2] === 'item') {
        items.push(current);
        current = undefined;
      }
    } else if (hit[3] !== undefined) {
      const name: string = hit[3];
      const selfClosing: boolean = hit[5] === '/';
      if (stack.length === 0) {
        if (rootSeen || name !== 'rss' || selfClosing) return [];
        rootSeen = true;
      } else if (stack.length === 1 && name === 'channel') {
        channelSeen = true;
      } else if (stack.length === 2 && stack[1] === 'channel' && name === 'item' && !selfClosing) {
        current = emptyItem();
      } else if (current !== undefined && stack.length === 3 && name === 'enclosure' && current.enclosureUrl === '') {
        current.enclosureUrl = attribute(hit[4], 'url');
        current.enclosureLength = attribute(hit[4], 'length');
      } else if (current !== undefined && stack.length === 3 && (name === 'torznab:attr' || name === 'newznab:attr')) {
        const attrName: string = attribute(hit[4], 'name').trim().toLowerCase();
        const attrValue: string = attribute(hit[4], 'value').trim();
        if (attrValue.length > 0) {
          if (attrName === 'size' && current.torznabSize === '') current.torznabSize = attrValue;
          else if (attrName === 'seeders' && current.seeders === '') current.seeders = attrValue;
          else if (attrName === 'magneturl' && current.torznabMagnet === '') current.torznabMagnet = attrValue;
          else if (attrName === 'infohash' && current.torznabHash === '') current.torznabHash = attrValue;
        }
      }
      if (!selfClosing) stack.push(name);
    }
  }
  return rootSeen && channelSeen && stack.length === 0 ? items : [];
}

function httpsLink(raw: string, baseUrl: string): string | undefined {
  const value: string = raw.trim();
  const input: string = value.startsWith('/') && !value.startsWith('//')
    ? (baseUrl.match(/^https:\/\/[^/?#]+/)?.[0] ?? '') + value : value;
  const url: string = sanitizeBtTrackerUrl(input, '');
  return url.length > 0 ? url : undefined;
}

export function magnetHash(url: string): string | undefined {
  const match: RegExpMatchArray | null = /^magnet:\?xt=urn:btih:([a-f0-9]{40}|[a-z2-7]{32})(?:&[^\s<>"\\]*)?$/i.exec(url);
  if (match === null) return undefined;
  const hash: string = match[1];
  if (hash.length === 40) return hash.toLowerCase();
  const alphabet: string = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
  let bits: number = 0;
  let value: number = 0;
  let result: string = '';
  for (const ch of hash.toUpperCase()) {
    value = (value << 5) | alphabet.indexOf(ch);
    bits += 5;
    if (bits >= 8) {
      bits -= 8;
      result += ((value >>> bits) & 255).toString(16).padStart(2, '0');
    }
  }
  return result;
}

function parseItems(xml: string, baseUrl: string, site: BtSiteId, sourceName?: string): Array<BtResourceItem> {
  const items: Array<BtResourceItem> = [];
  const seen: Set<string> = new Set();
  for (const raw of parseFeed(xml)) {
    const title: string = raw.title.trim();
    if (title.length === 0) continue;
    const enclosure: string = raw.enclosureUrl.trim();
    const sourceLink: string = /\.torrent(?:\?|$)/i.test(enclosure) ? enclosure : raw.link.trim();
    const torrentUrl: string | undefined = site !== 'dmhy' && /\.torrent(?:\?|$)/i.test(sourceLink)
      ? httpsLink(sourceLink, baseUrl) : undefined;
    const match: RegExpMatchArray | null | undefined = torrentUrl?.match(/\/([a-f0-9]{40})\.torrent(?:\?|$)/i);
    const explicitHash: string = (raw.torrentHash.trim() || raw.torznabHash.trim()).toLowerCase();
    const candidates: Array<string> = [enclosure, raw.torrentMagnet.trim(), raw.torznabMagnet.trim(), raw.link.trim()];
    const magnet: string | undefined = candidates.find((value: string): boolean => magnetHash(value) !== undefined);
    const hash: string | undefined = (magnet === undefined ? undefined : magnetHash(magnet)) ??
      match?.[1]?.toLowerCase() ?? (/^[a-f0-9]{40}$/.test(explicitHash) ? explicitHash : undefined);
    const id: string | undefined = hash ?? torrentUrl;
    if (id === undefined || seen.has(id)) continue;
    seen.add(id);
    const parsed = parseAnitomy(title);
    const itemDate: number = Date.parse(raw.pubDate);
    const date: number = !Number.isFinite(itemDate) ? Date.parse(raw.torrentPubDate) : itemDate;
    const size: number = Number(raw.enclosureLength || raw.contentLength || raw.torznabSize);
    const parsedSeeders: number = raw.seeders.length > 0 ? Number(raw.seeders) : Number.NaN;
    const seeders: number | undefined = Number.isSafeInteger(parsedSeeders) && parsedSeeders >= 0 ? parsedSeeders : undefined;
    const part: number | undefined = parsed.episode;
    const last: number | undefined = parsed.episodeEnd;
    const resolution: string | undefined = parsed.resolution?.toLowerCase();
    const qualityTags: BtQualityTags = parseBtQualityTags(title, resolution, seeders);
    items.push({
      id, site, sourceName, infoHash: hash, title, subgroup: parsed.releaseGroup ?? (raw.author.trim() || undefined),
      resolution,
      episodeLabel: part === undefined ? undefined : last === undefined ? String(part) : part + '–' + last,
      sizeBytes: Number.isSafeInteger(size) && size > 0 ? size : undefined,
      seeders,
      pubDateMs: Number.isFinite(date) ? date : undefined,
      magnetUrl: magnet ?? (hash === undefined ? undefined : 'magnet:?xt=urn:btih:' + hash),
      torrentUrl, detailUrl: httpsLink(raw.link, baseUrl),
      qualityTags
    });
  }
  return items;
}

export function parseMikanRss(xml: string, baseUrl: string): Array<BtResourceItem> {
  return parseItems(xml, baseUrl, 'mikan');
}

export function parseDmhyRss(xml: string, baseUrl: string): Array<BtResourceItem> {
  return parseItems(xml, baseUrl, 'dmhy');
}

export function parseGenericBtRss(xml: string, url: string, sourceId: string, name: string): Array<BtResourceItem> {
  return parseItems(xml, url, sourceId, name);
}

function normalizeResourceText(value: string | undefined): string {
  return (value ?? '').normalize('NFKC').toLowerCase().trim().replace(/\s+/g, ' ');
}

function maxOptionalCount(current: number | undefined, candidate: number | undefined): number | undefined {
  if (candidate === undefined) return current;
  if (current === undefined) return candidate;
  return candidate > current ? candidate : current;
}

function validFileIdx(value: number | undefined): number | undefined {
  return typeof value === 'number' && Number.isSafeInteger(value) && value >= 0 ? value : undefined;
}

export function mergeCrossSiteItems(items: ReadonlyArray<BtResourceItem>): Array<BtMergedResourceItem> {
  const merged: Map<string, BtMergedResourceItem> = new Map();
  for (const item of items) {
    const explicitHash: string = (item.infoHash ?? item.id).toLowerCase();
    const infoHash: string | undefined = /^[a-f0-9]{40}$/.test(explicitHash) ? explicitHash :
      (item.magnetUrl === undefined ? undefined : magnetHash(item.magnetUrl));
    const key: string = infoHash ?? JSON.stringify([
      normalizeResourceText(item.title), normalizeResourceText(item.subgroup),
      normalizeResourceText(item.episodeLabel), normalizeResourceText(item.resolution)
    ]);
    const itemFileIdx: number | undefined = validFileIdx(item.fileIdx);
    const itemExactMatch: boolean | undefined = item.exactMatch === true ? true : undefined;
    const itemQualityTags: BtQualityTags = item.qualityTags ?? parseBtQualityTags(item.title, item.resolution, item.seeders);
    let group: BtMergedResourceItem | undefined = merged.get(key);
    if (group === undefined) {
      group = {
        key, infoHash, title: item.title, subgroup: item.subgroup, resolution: item.resolution,
        episodeLabel: item.episodeLabel, sizeBytes: item.sizeBytes, seeders: item.seeders,
        pubDateMs: item.pubDateMs, fileIdx: itemFileIdx, exactMatch: itemExactMatch,
        qualityTags: itemQualityTags, offers: []
      };
      merged.set(key, group);
    } else if (infoHash !== undefined) {
      const sizeBytes: number | undefined = group.sizeBytes ?? item.sizeBytes;
      const pubDateMs: number | undefined = group.pubDateMs ?? item.pubDateMs;
      const seeders: number | undefined = maxOptionalCount(group.seeders, item.seeders);
      const fileIdx: number | undefined = group.fileIdx ?? itemFileIdx;
      const exactMatch: boolean | undefined = (group.exactMatch === true || itemExactMatch === true) ? true : undefined;
      const baseTags: BtQualityTags = group.qualityTags ?? itemQualityTags;
      const qualityTags: BtQualityTags = seeders !== group.seeders
        ? withBtQualitySeeders(baseTags, group.title, group.resolution, seeders)
        : baseTags;
      if (sizeBytes !== group.sizeBytes || pubDateMs !== group.pubDateMs || seeders !== group.seeders ||
        fileIdx !== group.fileIdx || exactMatch !== group.exactMatch || qualityTags !== group.qualityTags) {
        group = {
          key: group.key,
          infoHash: group.infoHash,
          title: group.title,
          subgroup: group.subgroup,
          resolution: group.resolution,
          episodeLabel: group.episodeLabel,
          sizeBytes,
          seeders,
          pubDateMs,
          fileIdx,
          exactMatch,
          qualityTags,
          offers: group.offers
        };
        merged.set(key, group);
      }
    } else {
      const seeders: number | undefined = maxOptionalCount(group.seeders, item.seeders);
      const fileIdx: number | undefined = group.fileIdx ?? itemFileIdx;
      const exactMatch: boolean | undefined = (group.exactMatch === true || itemExactMatch === true) ? true : undefined;
      const baseTags: BtQualityTags = group.qualityTags ?? itemQualityTags;
      const qualityTags: BtQualityTags = seeders !== group.seeders
        ? withBtQualitySeeders(baseTags, group.title, group.resolution, seeders)
        : baseTags;
      if (seeders !== group.seeders || fileIdx !== group.fileIdx ||
        exactMatch !== group.exactMatch || qualityTags !== group.qualityTags) {
        group = {
          key: group.key,
          infoHash: group.infoHash,
          title: group.title,
          subgroup: group.subgroup,
          resolution: group.resolution,
          episodeLabel: group.episodeLabel,
          sizeBytes: group.sizeBytes,
          seeders,
          pubDateMs: group.pubDateMs,
          fileIdx,
          exactMatch,
          qualityTags,
          offers: group.offers
        };
        merged.set(key, group);
      }
    }
    if (!group.offers.some((offer: BtResourceOffer): boolean =>
      offer.sourceId === item.site && offer.magnetUrl === item.magnetUrl && offer.torrentUrl === item.torrentUrl)) {
      const sourceName: string = item.sourceName ?? (item.site === 'mikan' ? '蜜柑' : item.site === 'dmhy' ? '动漫花园' : item.site);
      group.offers.push({
        sourceId: item.site, sourceName, magnetUrl: item.magnetUrl, torrentUrl: item.torrentUrl,
        sizeBytes: item.sizeBytes, seeders: item.seeders, pubDateMs: item.pubDateMs, fileIdx: itemFileIdx
      });
    }
  }
  const groups: Array<BtMergedResourceItem> = Array.from(merged.values());
  for (let i: number = 0; i < groups.length; i++) {
    const group: BtMergedResourceItem = groups[i];
    group.offers.sort((a: BtResourceOffer, b: BtResourceOffer): number =>
      Number(b.torrentUrl !== undefined) - Number(a.torrentUrl !== undefined));
    const primaryFileIdx: number | undefined = validFileIdx(group.offers[0]?.fileIdx);
    if (primaryFileIdx !== undefined && primaryFileIdx !== group.fileIdx) {
      groups[i] = {
        key: group.key,
        infoHash: group.infoHash,
        title: group.title,
        subgroup: group.subgroup,
        resolution: group.resolution,
        episodeLabel: group.episodeLabel,
        sizeBytes: group.sizeBytes,
        seeders: group.seeders,
        pubDateMs: group.pubDateMs,
        fileIdx: primaryFileIdx,
        exactMatch: group.exactMatch,
        qualityTags: group.qualityTags,
        offers: group.offers
      };
    }
  }
  return groups;
}

export function filterBtItems(items: ReadonlyArray<BtResourceItem>, site: BtSiteFilter,
  resolution: string, subgroup: string): Array<BtResourceItem> {
  return items.filter((item: BtResourceItem): boolean =>
    (site === 'all' || item.site === site) && (resolution.length === 0 || item.resolution === resolution) &&
    (subgroup.length === 0 || item.subgroup === subgroup))
    .sort((a: BtResourceItem, b: BtResourceItem): number => (b.pubDateMs ?? 0) - (a.pubDateMs ?? 0));
}

export function collectSubgroups(items: ReadonlyArray<BtResourceItem>, limit: number = 60): Array<string> {
  const groups: Set<string> = new Set();
  for (const item of items) {
    if (groups.size >= limit) break;
    if (item.subgroup !== undefined) groups.add(item.subgroup);
  }
  return Array.from(groups).sort((a: string, b: string): number => a.localeCompare(b));
}
