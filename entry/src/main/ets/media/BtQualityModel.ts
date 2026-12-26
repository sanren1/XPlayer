export type BtHdrTag = 'DV+HDR' | 'DV' | 'HDR10+' | 'HDR10' | 'HDR' | 'HLG';
export type BtAudioTag = 'Atmos' | 'TrueHD' | 'DTS-HD' | 'DTS' | 'DDP' | 'FLAC';
export type BtVideoSourceTag = 'Remux' | 'BluRay' | 'WEB-DL' | 'WEBRip' | 'HDTV';
export type BtCodecTag = 'HEVC' | 'AV1' | 'AVC';

export interface BtQualityTags {
  readonly hdr?: BtHdrTag;
  readonly audio?: BtAudioTag;
  readonly source?: BtVideoSourceTag;
  readonly codec?: BtCodecTag;
  readonly releaseGroup?: string;
  readonly hasChineseSub?: boolean;
  readonly qualityScore: number;
}

export type BtSortMode = 'recommended' | 'seeders' | 'size' | 'newest';
export type BtTagFilter = 'all' | '4k' | 'hdr_dolby' | 'remux';

export interface BtRelevanceContext {
  readonly keyword?: string;
  readonly year?: number;
  readonly expectedTitles?: ReadonlyArray<string>;
  readonly category?: string;
}

export interface BtTagFilterItem {
  readonly resolution?: string;
  readonly title: string;
  readonly qualityTags?: BtQualityTags;
}

export interface BtQualityBaselineItem extends BtTagFilterItem {
  readonly exactMatch?: boolean;
}

export interface BtSortableItem {
  readonly pubDateMs?: number;
  readonly seeders?: number;
  readonly sizeBytes?: number;
  readonly qualityTags?: BtQualityTags;
  readonly resolution?: string;
  readonly title: string;
}

export interface BtRelevanceItem {
  readonly title: string;
  readonly resolution?: string;
  readonly exactMatch?: boolean;
}

const RELEASE_GROUP_BLOCKLIST: Set<string> = new Set<string>([
  'x265', 'x264', 'h265', 'h264', 'h.265', 'h.264', 'hevc', 'avc', 'av1', '10bit', '10-bit', '8bit',
  'hdr', 'hdr10', 'hdr10plus', 'dv', 'dovi', 'hlg', 'vision', 'dolby', 'imax',
  'atmos', 'truehd', 'dts', 'dtshd', 'ma', 'ddp', 'dd+', 'ddp5.1', 'eac3', 'ac3', 'aac', 'aac2.0', 'flac',
  '5.1', '7.1', '2.0',
  'remux', 'bluray', 'bdrip', 'bdmv', 'bdr', 'webdl', 'webrip', 'web', 'dl', 'rip', 'hdtv',
  'uhd', 'fhd', 'hd', 'sd', '2160p', '1080p', '720p', '576p', '540p', '480p', '4k', '3d',
  'repack', 'proper', 'remastered', 'extended', 'unrated', 'internal', 'limited', 'retail', 'complete',
  'multi', 'dual', 'sub', 'subs', 'subbed', 'dub', 'dubbed', 'eng', 'chi', 'chs', 'cht', 'jpn', 'kor', 'sc', 'tc',
  'mkv', 'mp4', 'avi', 'iso', 'm2ts', 'ts', 'eztv', 'eztvx.to'
]);

const RELEVANCE_STOPWORDS: Set<string> = new Set<string>([
  'the', 'and', 'of', 'a', 'an', 'in', 'on', 'to', 'for', 'at', 'by', 'or', 'is', 'it', 'as',
  'part', 'vol', 'volume', 'movie', 'film', 'season', 'episode', 'series', 'complete', 'collection'
]);

const TECH_TOKEN_SET: Set<string> = new Set<string>([
  '2160p', '1080p', '720p', '480p', '4k', 'uhd', 'fhd', 'hd', 'hdr', 'hdr10', 'dv', 'dovi', 'hlg',
  'bluray', 'bdrip', 'brrip', 'remux', 'web', 'dl', 'webdl', 'webrip', 'hdtv', 'dvdrip',
  'hevc', 'avc', 'av1', 'x265', 'x264', 'h265', 'h264', '10bit', '8bit',
  'atmos', 'truehd', 'dts', 'dtshd', 'ddp', 'ddp5', 'eac3', 'ac3', 'aac', 'flac', 'mp3',
  'repack', 'proper', 'extended', 'unrated', 'imax', 'multi', 'dual', 'sub', 'subs',
  'chs', 'cht', 'chi', 'eng', 'jpn', 'kor', 'fre', 'spa', 'ger', 'ita', 'rus',
  'mkv', 'mp4', 'avi', 'mov', 'wmv', 'iso', 'yts', 'rarbg', 'amzn', 'nf', 'dsnp', 'hmax', 'atvp'
]);

const DV_RE: RegExp = /(?:^|[^a-z0-9])(?:dv|dovi|dolby[ ._-]?vision)(?:[^a-z0-9]|$)/i;
const HDR10_PLUS_RE: RegExp = /(?:^|[^a-z0-9])hdr10(?:\+|[ ._-]?plus)(?:[^a-z0-9]|$)/i;
const HDR10_RE: RegExp = /(?:^|[^a-z0-9])hdr10(?:[^a-z0-9]|$)/i;
const HDR_RE: RegExp = /(?:^|[^a-z0-9])hdr(?:10\+|10|p)?(?:[^a-z0-9]|$)/i;
const HLG_RE: RegExp = /(?:^|[^a-z0-9])hlg(?:[^a-z0-9]|$)/i;

const ATMOS_RE: RegExp = /(?:^|[^a-z0-9])atmos(?:[^a-z0-9]|$)/i;
const TRUEHD_RE: RegExp = /(?:^|[^a-z0-9])true[ ._-]?hd(?:[^a-z0-9]|$)/i;
const DTS_HD_RE: RegExp = /(?:^|[^a-z0-9])dts[ ._-]?hd(?:[ ._-]?ma)?(?:[^a-z0-9]|$)/i;
const DTS_RE: RegExp = /(?:^|[^a-z0-9])dts(?:[ ._-]?x)?(?:[^a-z0-9]|$)/i;
const DDP_RE: RegExp = /(?:^|[^a-z0-9])(?:ddp|dd\+|e[ ._-]?ac[ ._-]?3|eac3)(?:[ ._-]?[0-9][ ._-][0-9])?(?:[^a-z0-9]|$)/i;
const FLAC_RE: RegExp = /(?:^|[^a-z0-9])flac(?:[^a-z0-9]|$)/i;

const REMUX_RE: RegExp = /(?:^|[^a-z0-9])remux(?:[^a-z0-9]|$)/i;
const BLURAY_RE: RegExp = /(?:^|[^a-z0-9])(?:blu[ ._-]?ray|bdrip|bdmv|bdr)(?:[^a-z0-9]|$)/i;
const WEBDL_RE: RegExp = /(?:^|[^a-z0-9])(?:web[ ._-]?dl|webdl)(?:[^a-z0-9]|$)/i;
const WEBRIP_RE: RegExp = /(?:^|[^a-z0-9])(?:web[ ._-]?rip|webrip)(?:[^a-z0-9]|$)/i;
const HDTV_RE: RegExp = /(?:^|[^a-z0-9])hdtv(?:[^a-z0-9]|$)/i;

const HEVC_RE: RegExp = /(?:^|[^a-z0-9])(?:hevc|x265|h[ ._-]?265)(?:[^a-z0-9]|$)/i;
const AV1_RE: RegExp = /(?:^|[^a-z0-9])av1(?:[^a-z0-9]|$)/i;
const AVC_RE: RegExp = /(?:^|[^a-z0-9])(?:avc|x264|h[ ._-]?264)(?:[^a-z0-9]|$)/i;

const RES_4K_RE: RegExp = /(?:^|[^a-z0-9])(?:2160p|4k|uhd)(?:[^a-z0-9]|$)/i;
const RES_1080_RE: RegExp = /(?:^|[^a-z0-9])(?:1080p|1080i|fhd)(?:[^a-z0-9]|$)/i;
const RES_720_RE: RegExp = /(?:^|[^a-z0-9])720p(?:[^a-z0-9]|$)/i;
const RES_480_RE: RegExp = /(?:^|[^a-z0-9])480p(?:[^a-z0-9]|$)/i;

const VIDEO_EXT_TAIL_RE: RegExp = /\.(?:mkv|mp4|avi|ts|m2ts|iso|wmv|mov)$/i;
const NON_VIDEO_NOISE_RE: RegExp = /\.(?:pdf|epub|mobi|exe|apk|zip|rar)(?:[^a-z0-9]|$)|(?:^|[^a-z0-9])(?:ebook|audiobook|soundtrack|ost|mp3|python|tutorial|pdf)(?:[^a-z0-9]|$)/i;
const VIDEO_INDICATOR_RE: RegExp = /(?:^|[^a-z0-9])(?:2160p|1080p|720p|bluray|blu[ ._-]?ray|remux|web[ ._-]?dl|webdl|web[ ._-]?rip|webrip|hdtv|s\d{2}e\d{2}|x265|x264|hevc|mkv|mp4)(?:[^a-z0-9]|$)/i;
const CAM_JUNK_RE: RegExp = /(?:^|[^a-z0-9])(?:cam|hdcam|camrip|hdts|telesync|tsrip|hdtc|telecine|tcrip|scr|dvdscr|r5)(?:[^a-z0-9]|$)/i;
const SD_LOW_QUALITY_RE: RegExp = /(?:^|[^a-z0-9])(?:576p|540p|480p|360p|sdtv|dvdrip|xvid|divx|x264[ ._-]?msd)(?:[^a-z0-9]|$)|-msd(?:[^a-z0-9]|$)/i;
const NON_LATIN_SCRIPT_RE: RegExp = /[\u4e00-\u9fff\u3040-\u30ff\uac00-\ud7af]/;
const SEQUEL_TOKEN_SET: Set<string> = new Set<string>([
  'two', 'three', 'four', 'five', 'six', 'seven', 'eight', 'nine', 'ten',
  'ii', 'iii', 'iv', 'vi', 'vii', 'viii', 'ix'
]);
const HIGH_SEASON_RE: RegExp = /(?<![a-z0-9])(?:s(?:0[2-9]|[1-9]\d)(?:[\s._-]*e\d{1,4})?(?![a-z0-9])|season[\s._-]*(?:[2-9]|[1-9]\d)(?![a-z0-9]))/i;
const MEDIA_TITLE_CUT_RE: RegExp = /(?:^|[\s._\-\[\(【（])(?:(?:19[2-9]\d|20[0-2]\d|203[0-5])(?![0-9a-z]|x\d{3,4}|×\d{3,4})|s\d{1,2}[\s._-]*e\d{1,3}(?![a-z0-9])|season[\s._-]*\d{1,2}(?![a-z0-9])|s\d{1,2}(?![a-z0-9])|(?:2160p|1080p|720p|bluray|blu[ ._-]?ray|web[ ._-]?dl|webdl|web[ ._-]?rip|webrip|remux|hdtv|hevc|x265|x264)(?![a-z0-9]))/i;

const CHINESE_SUB_CJK_RE: RegExp = /中字|简中|繁中|简体|繁体|双语|国语|中英|🇨🇳|🇹🇼|🇭🇰/;
const CHINESE_SUB_LATIN_RE: RegExp = /(?:^|[^a-z0-9])(?:chs|cht|zht|zhs|zh[ ._-]?(?:cn|tw|hk|hans|hant)|chi|chinese|mandarin|cantonese)(?:[^a-z0-9]|$)/i;

function detectHdr(text: string): BtHdrTag | undefined {
  const hasDv: boolean = DV_RE.test(text);
  const hasHdr10Plus: boolean = HDR10_PLUS_RE.test(text);
  const hasHdr10: boolean = HDR10_RE.test(text);
  const hasHdr: boolean = HDR_RE.test(text);
  const hasHlg: boolean = HLG_RE.test(text);
  if (hasDv && (hasHdr10Plus || hasHdr10 || hasHdr)) return 'DV+HDR';
  if (hasDv) return 'DV';
  if (hasHdr10Plus) return 'HDR10+';
  if (hasHdr10) return 'HDR10';
  if (hasHlg) return 'HLG';
  if (hasHdr) return 'HDR';
  return undefined;
}

function detectAudio(text: string): BtAudioTag | undefined {
  if (ATMOS_RE.test(text)) return 'Atmos';
  if (TRUEHD_RE.test(text)) return 'TrueHD';
  if (DTS_HD_RE.test(text)) return 'DTS-HD';
  if (FLAC_RE.test(text)) return 'FLAC';
  if (DDP_RE.test(text)) return 'DDP';
  if (DTS_RE.test(text)) return 'DTS';
  return undefined;
}

function detectSource(text: string): BtVideoSourceTag | undefined {
  if (REMUX_RE.test(text)) return 'Remux';
  if (BLURAY_RE.test(text)) return 'BluRay';
  if (WEBDL_RE.test(text)) return 'WEB-DL';
  if (WEBRIP_RE.test(text)) return 'WEBRip';
  if (HDTV_RE.test(text)) return 'HDTV';
  return undefined;
}

function detectCodec(text: string): BtCodecTag | undefined {
  if (HEVC_RE.test(text)) return 'HEVC';
  if (AV1_RE.test(text)) return 'AV1';
  if (AVC_RE.test(text)) return 'AVC';
  return undefined;
}

function isValidReleaseGroup(candidate: string): boolean {
  if (candidate.length < 2 || candidate.length > 20) return false;
  if (/^\d+$/.test(candidate)) return false;
  if (/^\d+\.\d+$/.test(candidate)) return false;
  if (/^[a-f0-9]{8}$/i.test(candidate)) return false;
  const lower: string = candidate.toLowerCase();
  if (RELEASE_GROUP_BLOCKLIST.has(lower)) return false;
  if (/^(?:s\d{1,2}e\d{1,3}|e\d{1,3}|ep?\d{1,3})$/i.test(candidate)) return false;
  return true;
}

function extractReleaseGroup(title: string): string | undefined {
  let cleaned: string = title.trim().replace(VIDEO_EXT_TAIL_RE, '').trim();
  while (true) {
    const bracketMatch: RegExpExecArray | null = /\s*\[([^\]]*)\]\s*$/.exec(cleaned);
    if (bracketMatch === null) break;
    const inner: string = bracketMatch[1].trim().replace(/[._-]+$/, '');
    if (/^[A-Za-z0-9][A-Za-z0-9._-]{1,19}$/.test(inner) && isValidReleaseGroup(inner)) {
      return inner;
    }
    cleaned = cleaned.slice(0, bracketMatch.index).trim().replace(VIDEO_EXT_TAIL_RE, '').trim();
  }
  const match: RegExpExecArray | null = /-([A-Za-z0-9][A-Za-z0-9._]{1,19})\s*$/.exec(cleaned);
  if (match !== null) {
    const candidate: string = match[1].replace(/[._]+$/, '');
    if (isValidReleaseGroup(candidate)) return candidate;
  }
  const leadingBracket: RegExpExecArray | null = /^\s*\[([A-Za-z0-9][A-Za-z0-9._-]{1,19})\]/.exec(cleaned);
  if (leadingBracket !== null) {
    const candidate: string = leadingBracket[1].replace(/[._-]+$/, '');
    if (isValidReleaseGroup(candidate)) return candidate;
  }
  return undefined;
}

function resolutionScore(text: string): number {
  if (RES_4K_RE.test(text)) return 40;
  if (RES_1080_RE.test(text)) return 24;
  if (RES_720_RE.test(text)) return 10;
  if (RES_480_RE.test(text)) return 2;
  return 0;
}

function hdrScore(hdr: BtHdrTag | undefined): number {
  if (hdr === 'DV+HDR') return 22;
  if (hdr === 'DV') return 18;
  if (hdr === 'HDR10+') return 16;
  if (hdr === 'HDR10') return 14;
  if (hdr === 'HDR') return 10;
  if (hdr === 'HLG') return 8;
  return 0;
}

function audioScore(audio: BtAudioTag | undefined, text: string): number {
  if (audio === 'Atmos') return TRUEHD_RE.test(text) ? 16 : 13;
  if (audio === 'TrueHD') return 12;
  if (audio === 'DTS-HD') return 11;
  if (audio === 'FLAC') return 8;
  if (audio === 'DDP') return 6;
  if (audio === 'DTS') return 5;
  return 0;
}

function sourceScore(source: BtVideoSourceTag | undefined): number {
  if (source === 'Remux') return 20;
  if (source === 'BluRay') return 14;
  if (source === 'WEB-DL') return 10;
  if (source === 'WEBRip') return 6;
  if (source === 'HDTV') return 3;
  return 0;
}

function codecScore(codec: BtCodecTag | undefined): number {
  if (codec === 'HEVC' || codec === 'AV1') return 4;
  if (codec === 'AVC') return 1;
  return 0;
}

export function computeBtQualityScore(tags: BtQualityTags, text: string, seeders?: number): number {
  const base: number = resolutionScore(text) + hdrScore(tags.hdr) + audioScore(tags.audio, text) +
    sourceScore(tags.source) + codecScore(tags.codec) + (tags.hasChineseSub === true ? 8 : 0);
  if (seeders !== undefined && Number.isFinite(seeders)) {
    if (seeders >= 10) return base + 120 + Math.round(Math.log10(seeders + 1) * 28);
    if (seeders >= 1) return base + 75 + seeders * 4;
    return base;
  }
  return base + 60;
}

export function parseBtQualityTags(title: string, extraHint?: string, seeders?: number): BtQualityTags {
  const combined: string = extraHint !== undefined && extraHint.trim().length > 0
    ? title + ' ' + extraHint
    : title;
  const hdr: BtHdrTag | undefined = detectHdr(combined);
  const audio: BtAudioTag | undefined = detectAudio(combined);
  const source: BtVideoSourceTag | undefined = detectSource(combined);
  const codec: BtCodecTag | undefined = detectCodec(combined);
  const releaseGroup: string | undefined = extractReleaseGroup(title);
  const hasChineseSub: boolean | undefined =
    CHINESE_SUB_CJK_RE.test(combined) || CHINESE_SUB_LATIN_RE.test(combined) ? true : undefined;
  const baseTags: BtQualityTags = {
    hdr,
    audio,
    source,
    codec,
    releaseGroup,
    hasChineseSub,
    qualityScore: 0
  };
  const qualityScore: number = computeBtQualityScore(baseTags, combined, seeders);
  return {
    hdr,
    audio,
    source,
    codec,
    releaseGroup,
    hasChineseSub,
    qualityScore
  };
}

export function withBtQualitySeeders(tags: BtQualityTags, title: string, resolution?: string, seeders?: number): BtQualityTags {
  const combined: string = resolution !== undefined && resolution.length > 0 ? title + ' ' + resolution : title;
  return {
    hdr: tags.hdr,
    audio: tags.audio,
    source: tags.source,
    codec: tags.codec,
    releaseGroup: tags.releaseGroup,
    hasChineseSub: tags.hasChineseSub,
    qualityScore: computeBtQualityScore(tags, combined, seeders)
  };
}

export function formatBtQualityTagChips(tags?: BtQualityTags): Array<string> {
  if (tags === undefined) return [];
  const chips: Array<string> = [];
  if (tags.hdr !== undefined) chips.push(tags.hdr);
  if (tags.audio !== undefined) chips.push(tags.audio);
  if (tags.source !== undefined) chips.push(tags.source);
  if (tags.hasChineseSub === true) chips.push('中字');
  if (tags.releaseGroup !== undefined) chips.push(tags.releaseGroup);
  return chips;
}

export function isObviousNonVideoItem(title: string): boolean {
  if (!NON_VIDEO_NOISE_RE.test(title)) return false;
  return !VIDEO_INDICATOR_RE.test(title);
}

export function isLowQualityCamJunk(title: string): boolean {
  return CAM_JUNK_RE.test(title.trim().replace(VIDEO_EXT_TAIL_RE, ''));
}

export function isSdLowQuality(title: string, resolution?: string): boolean {
  if (resolution !== undefined) {
    const res: string = resolution.trim().toLowerCase();
    if (res === '480p' || res === '360p' || res === 'sd') return true;
  }
  return SD_LOW_QUALITY_RE.test(title);
}

export function filterBtQualityBaseline<T extends BtQualityBaselineItem>(
  items: ReadonlyArray<T>,
  category?: string
): Array<T> {
  if (category !== 'movie' && category !== 'tv') return items.slice();
  const nonJunk: Array<T> = [];
  for (const item of items) {
    if (item.exactMatch !== true && isObviousNonVideoItem(item.title)) continue;
    if (isLowQualityCamJunk(item.title)) continue;
    nonJunk.push(item);
  }
  const hdItems: Array<T> = [];
  for (const item of nonJunk) {
    if (!isSdLowQuality(item.title, item.resolution)) hdItems.push(item);
  }
  return hdItems.length > 0 ? hdItems : nonJunk;
}

export function matchesBtTagFilter(item: BtTagFilterItem, filter: BtTagFilter): boolean {
  const mode: string = filter;
  if (mode === 'all') return true;
  const tags: BtQualityTags = item.qualityTags ?? parseBtQualityTags(item.title, item.resolution);
  if (mode === '4k') {
    const res: string = (item.resolution ?? '').toLowerCase();
    return res === '2160p' || res === '4k' || res === 'uhd' || RES_4K_RE.test(item.title);
  }
  if (mode === 'hdr_dolby') {
    return tags.hdr !== undefined || tags.audio === 'Atmos' || tags.audio === 'TrueHD';
  }
  if (mode === 'hdr') {
    return tags.hdr !== undefined;
  }
  if (mode === 'dolby') {
    return tags.hdr === 'DV+HDR' || tags.hdr === 'DV' || tags.audio === 'Atmos' || tags.audio === 'TrueHD';
  }
  if (mode === 'remux') {
    return tags.source === 'Remux';
  }
  return true;
}

function itemQualityScore(item: BtSortableItem): number {
  if (item.qualityTags !== undefined) return item.qualityTags.qualityScore;
  return parseBtQualityTags(item.title, item.resolution, item.seeders).qualityScore;
}

export function sortBtMergedItems<T extends BtSortableItem>(items: ReadonlyArray<T>, mode: BtSortMode): Array<T> {
  const out: Array<T> = items.slice();
  out.sort((a: T, b: T): number => {
    const scoreA: number = itemQualityScore(a);
    const scoreB: number = itemQualityScore(b);
    const seedA: number = a.seeders ?? -1;
    const seedB: number = b.seeders ?? -1;
    const sizeA: number = a.sizeBytes ?? -1;
    const sizeB: number = b.sizeBytes ?? -1;
    const dateA: number = a.pubDateMs ?? 0;
    const dateB: number = b.pubDateMs ?? 0;
    if (mode === 'seeders') {
      if (seedB !== seedA) return seedB - seedA;
      if (scoreB !== scoreA) return scoreB - scoreA;
      return dateB - dateA;
    }
    if (mode === 'size') {
      if (sizeB !== sizeA) return sizeB - sizeA;
      if (seedB !== seedA) return seedB - seedA;
      return dateB - dateA;
    }
    if (mode === 'newest') {
      if (dateB !== dateA) return dateB - dateA;
      if (seedB !== seedA) return seedB - seedA;
      return scoreB - scoreA;
    }
    if (scoreB !== scoreA) return scoreB - scoreA;
    if (seedB !== seedA) return seedB - seedA;
    return dateB - dateA;
  });
  return out;
}

function extractExplicitYears(title: string): Array<number> {
  const years: Array<number> = [];
  const pattern: RegExp = /(?:^|[^0-9a-z])(19[2-9]\d|20[0-2]\d|203[0-5])(?![0-9a-z]|x\d{3,4}|×\d{3,4})/gi;
  let match: RegExpExecArray | null = pattern.exec(title);
  while (match !== null) {
    const value: number = Number(match[1]);
    if (value >= 1920 && value <= 2035 && value !== 2160 && value !== 1080) {
      years.push(value);
    }
    match = pattern.exec(title);
  }
  return years;
}

function extractCoreLatinTokens(raw: string): Array<string> {
  const tokens: Array<string> = [];
  const seen: Set<string> = new Set<string>();
  const parts: Array<string> = raw.toLowerCase().split(/[^a-z0-9]+/);
  for (const part of parts) {
    if (part.length < 2) continue;
    if (!/[a-z]/.test(part)) continue;
    if (/^s\d{1,2}(?:e\d{1,3})?$/.test(part)) continue;
    if (/^(?:19\d\d|20\d\d)$/.test(part)) continue;
    if (RELEVANCE_STOPWORDS.has(part) || TECH_TOKEN_SET.has(part)) continue;
    if (!seen.has(part)) {
      seen.add(part);
      tokens.push(part);
    }
  }
  return tokens;
}

interface LatinRefSpec {
  readonly tokens: Array<string>;
  readonly hasSequelIndicator: boolean;
}

function hasSequelIndicator(raw: string, tokens: ReadonlyArray<string>): boolean {
  for (const token of tokens) {
    if (SEQUEL_TOKEN_SET.has(token)) return true;
  }
  const withoutYears: string = raw.replace(/(?:^|[^0-9])(?:19\d\d|20\d\d)(?:[^0-9]|$)/g, ' ')
    .replace(/(?:2160|1080|720|480|360)p/gi, ' ');
  return /\d/.test(withoutYears);
}

function normalizeNonLatinCompact(raw: string): string {
  return raw.toLowerCase().replace(/[^\u4e00-\u9fff\u3040-\u30ff\uac00-\ud7af]+/g, '');
}

function hasNonLatinScript(raw: string): boolean {
  return NON_LATIN_SCRIPT_RE.test(raw);
}

function matchesNonLatinRef(title: string, refNonLatinList: ReadonlyArray<string>): boolean {
  if (refNonLatinList.length === 0 || !hasNonLatinScript(title)) return false;
  const itemNonLatin: string = normalizeNonLatinCompact(title);
  if (itemNonLatin.length === 0) return false;
  for (const refNonLatin of refNonLatinList) {
    if (itemNonLatin.includes(refNonLatin)) return true;
  }
  return false;
}

/**
 * Truncates a torrent release title before the first year, season/episode marker, or technical tag
 * to isolate the core work title for relevance matching. Falls back to the trimmed original string if empty.
 */
export function extractMediaTitlePart(rawTitle: string): string {
  const trimmed: string = rawTitle.trim();
  if (trimmed.length === 0) return '';
  const leadingStripped: string = trimmed.replace(/^(?:\[[^\]]*\]\s*)+/, '').trim();
  const target: string = leadingStripped.length > 0 ? leadingStripped : trimmed;
  const match: RegExpExecArray | null = MEDIA_TITLE_CUT_RE.exec(target);
  if (match === null) return target;
  const head: string = target.slice(0, match.index).replace(/[\s._\-\[\(【（]+$/, '').trim();
  return head.length > 0 ? head : target;
}

export function filterBtItemsByRelevance<T extends BtRelevanceItem>(
  items: ReadonlyArray<T>,
  context?: BtRelevanceContext
): Array<T> {
  if (context === undefined) return items.slice();
  const hasExpectedYear: boolean = context.year !== undefined &&
    Number.isInteger(context.year) &&
    context.year >= 1920 &&
    context.year <= 2035;
  const checkYearStrict: boolean = hasExpectedYear &&
    (context.category === undefined || context.category === 'movie');
  const checkYearTv: boolean = hasExpectedYear && context.category === 'tv';
  const expectedYear: number = context.year ?? 0;

  const refRaw: Array<string> = [];
  if (context.expectedTitles !== undefined) {
    for (const title of context.expectedTitles) {
      if (title.trim().length > 0) refRaw.push(title);
    }
  }
  if (context.keyword !== undefined && context.keyword.trim().length > 0) {
    refRaw.push(context.keyword);
  }

  const refLatinSets: Array<LatinRefSpec> = [];
  const refNonLatinList: Array<string> = [];
  for (const ref of refRaw) {
    const latin: Array<string> = extractCoreLatinTokens(ref);
    if (latin.length > 0) {
      refLatinSets.push({ tokens: latin, hasSequelIndicator: hasSequelIndicator(ref, latin) });
    }
    const nonLatin: string = normalizeNonLatinCompact(ref);
    if (nonLatin.length >= 2) refNonLatinList.push(nonLatin);
  }

  const out: Array<T> = [];
  for (const item of items) {
    if (item.exactMatch === true) {
      out.push(item);
      continue;
    }
    let itemYearMatched: boolean = false;
    if (checkYearStrict || checkYearTv) {
      const years: Array<number> = extractExplicitYears(item.title);
      if (years.length > 0) {
        let matchedYear: boolean = false;
        let allBefore: boolean = true;
        let allAfter: boolean = true;
        for (const y of years) {
          if (Math.abs(y - expectedYear) <= 1) {
            matchedYear = true;
          }
          if (y >= expectedYear - 1) allBefore = false;
          if (y <= expectedYear + 1) allAfter = false;
        }
        if (checkYearStrict && !matchedYear) continue;
        if (checkYearTv) {
          if (allBefore) continue;
          if (allAfter && !HIGH_SEASON_RE.test(item.title)) continue;
        }
        itemYearMatched = matchedYear;
      }
    }
    if (refLatinSets.length === 0 && refNonLatinList.length > 0) {
      if (!matchesNonLatinRef(item.title, refNonLatinList)) continue;
      out.push(item);
      continue;
    }
    if (refLatinSets.length > 0) {
      const itemTitlePart: string = extractMediaTitlePart(item.title);
      const itemTitleTokens: Array<string> = extractCoreLatinTokens(itemTitlePart);
      if (itemTitleTokens.length === 0) {
        if (refNonLatinList.length > 0) {
          if (!matchesNonLatinRef(item.title, refNonLatinList)) continue;
          out.push(item);
          continue;
        }
        if (!hasNonLatinScript(item.title)) continue;
        out.push(item);
        continue;
      }
      if (matchesNonLatinRef(item.title, refNonLatinList)) {
        out.push(item);
        continue;
      }
      const itemTokenSet: Set<string> = new Set<string>(itemTitleTokens);
      let matchedRef: boolean = false;
      for (const spec of refLatinSets) {
        const refTokens: Array<string> = spec.tokens;
        if (refTokens.length === 1) {
          if (itemTokenSet.has(refTokens[0]) && itemTitleTokens.length === 1) {
            matchedRef = true;
            break;
          }
          continue;
        }
        let hits: number = 0;
        for (const token of refTokens) {
          if (itemTokenSet.has(token)) hits += 1;
        }
        const requiredHits: number = Math.min(2, refTokens.length);
        if (hits >= requiredHits) {
          matchedRef = true;
          break;
        }
        if (spec.hasSequelIndicator && itemYearMatched && itemTokenSet.has(refTokens[0])) {
          const refTokenSet: Set<string> = new Set<string>(refTokens);
          let hasUnrelatedExtra: boolean = false;
          for (const tok of itemTitleTokens) {
            if (!refTokenSet.has(tok)) {
              hasUnrelatedExtra = true;
              break;
            }
          }
          if (!hasUnrelatedExtra) {
            matchedRef = true;
            break;
          }
        }
      }
      if (!matchedRef) continue;
    }
    out.push(item);
  }
  return filterBtQualityBaseline(out, context.category);
}
