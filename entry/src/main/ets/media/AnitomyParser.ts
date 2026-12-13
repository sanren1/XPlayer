/**
 * Pure anime/media filename tokenizer and element parser.
 * Ported from Anitomy (https://github.com/erengy/anitomy), licensed under MPL-2.0.
 * Zero I/O, zero logging, strict ArkTS typing.
 */

export function anitomyLanguageHint(text: string): string | undefined {
  if (/日[语語]/.test(text)) return 'ja';
  if (/粤[语語]/.test(text)) return 'cn';
  if (/[国國][语語]/.test(text)) return 'zh';
  if (/[韩韓][语語]/.test(text)) return 'ko';
  return undefined;
}

export interface AnitomyElements {
  readonly title: string;
  readonly releaseGroup?: string;
  readonly season?: number;
  readonly episode?: number;
  readonly episodeEnd?: number;
  readonly year?: number;
  readonly resolution?: string;
  readonly isSpecial: boolean;
  readonly isCreditBonus: boolean;
}

type SubTokenCategory =
  | 'unknown'
  | 'delimiter'
  | 'resolution'
  | 'keyword'
  | 'special'
  | 'credit_bonus'
  | 'year'
  | 'season'
  | 'episode';

interface SubToken {
  readonly text: string;
  readonly sepBefore: string;
  category: SubTokenCategory;
}

interface Segment {
  readonly raw: string;
  readonly enclosed: boolean;
  readonly openBracket: string;
  readonly subtokens: Array<SubToken>;
}

const KNOWN_EXTENSIONS: Set<string> = new Set<string>([
  'mkv', 'mp4', 'avi', 'mov', 'wmv', 'flv', 'webm', 'ts', 'm2ts', 'mts',
  'mpg', 'mpeg', 'm4v', 'rmvb', 'rm', 'vob', 'ogm', 'ogv', '3gp', '3g2',
  'divx', 'asf', 'f4v', 'iso', 'ass', 'ssa', 'srt', 'vtt', 'sup', 'idx',
  'sub', 'mka', 'flac', 'aac', 'ac3', 'eac3', 'dts', 'mp3', 'm4a', 'opus',
  'ogg', 'wav'
]);

const TECH_KEYWORDS: Set<string> = new Set<string>([
  'bdrip', 'bluray', 'blu-ray', 'webrip', 'web-dl', 'webdl', 'dvdrip', 'brrip',
  'hdtv', 'remux', 'bd',
  'hevc', 'x265', 'h265', 'h.265', 'x264', 'h264', 'h.264', 'av1',
  '10bit', '8bit', 'ma10p', 'hi10p', 'hi444pp',
  'flac', 'aac', 'ac3', 'eac3', 'dts', 'dts-hd', 'truehd', 'atmos', 'ddp', 'opus',
  'chs', 'cht', 'sc', 'tc', 'gb', 'big5', 'mkv', 'mp4',
  'complete', 'fin', 'end', 'v2', 'v3',
  'hdr', 'hdr10', 'dv', 'sdr', '2audio', '3audio',
  '简繁外挂', '简繁', '外挂', '全集', 'tv全集', 'dual-audio', 'multi-audio'
]);

const NOT_EPISODE_NUMBERS: Set<number> = new Set<number>([264, 265, 480, 576, 720, 1080, 2160]);
const CJK_DIGITS: string = '一二三四五六七八九十';
const CJK_UNIT_RE: RegExp = /^[天年月日人米岁]/;
const RESOLUTION_DIM_RE: RegExp = /^\d{3,4}[xX×]\d{3,4}$/;
const RESOLUTION_TAG_RE: RegExp = /^(?:2160p|1080p|1080i|720p|576p|480p|4k|uhd)$/i;
const AUDIO_CHANNEL_RE: RegExp = /^(?:aac|ac3|eac3|ddp|dts|flac|opus)\d\.\d$/i;
const CJK_BONUS_RE: RegExp = /映像特典|特典映像|実写パート|ノンテロップ|予告|番宣/;
const ALWAYS_BONUS_RE: RegExp = /^(?:ncop|nced|creditless)(?:[-_]?\d{1,3}[a-z]?)?$/i;
const CONTEXT_BONUS_RE: RegExp = /^(?:op|ed|pv|cm|menu)(?:[-_]?\d{1,3}[a-z]?)?$/i;
const IV_BONUS_RE: RegExp = /^iv[-_]?\d{1,3}[a-z]?$/i;
const SPECIAL_TAG_RE: RegExp = /^(?:ova|oad|sp|special)(?:[-_]?\d{1,3}[a-z]?)?$/i;
const YEAR_RE: RegExp = /^(?:19|20)\d{2}$/;
const SE_RE: RegExp = /^s(\d{1,2})[-_.]?e(\d{1,3})(?:[-~]e?(\d{1,3}))?(?:v\d+|end|fin|完)?$/i;
const EP_EXPLICIT_RE: RegExp = /^(?:ep?|episode)[-_.]?(\d{1,3})(?:[-~](\d{1,3}))?(?:v\d+|end|fin|完)?$/i;
const CJK_EP_RE: RegExp = /^第(\d{1,3})[集话話回期]$/;
const CJK_SEASON_RE: RegExp = /^第([一二三四五六七八九十\d]{1,3})季$/;
const SEASON_ONLY_RE: RegExp = /^s(\d{1,2})$/i;
const HASH_EP_RE: RegExp = /^#(\d{1,3})(?:v\d+)?$/i;
const HALF_EP_RE: RegExp = /^(\d{2,3})\.5$/;
const EP_RANGE_RE: RegExp = /^(\d{1,3})[-~～](\d{1,3})(?:v\d+|tv|全集|end|fin|完)*$/i;
const EP_SUFFIX_RE: RegExp = /^(\d{1,3})(?:v\d+|end|fin|完)+$/i;
const BARE_NUM_RE: RegExp = /^(\d{1,3})$/;
const CRC32_RE: RegExp = /^[0-9a-f]{8}$/i;

function stripExtension(filename: string, isFolder: boolean): string {
  if (isFolder) return filename;
  const dot: number = filename.lastIndexOf('.');
  if (dot <= 0) return filename;
  const ext: string = filename.slice(dot + 1).toLowerCase();
  return KNOWN_EXTENSIONS.has(ext) ? filename.slice(0, dot) : filename;
}

function closingBracketFor(ch: string): string {
  if (ch === '[') return ']';
  if (ch === '(') return ')';
  if (ch === '【') return '】';
  if (ch === '（') return '）';
  if (ch === '「') return '」';
  if (ch === '『') return '』';
  return '';
}

function parseCjkNumber(raw: string): number | undefined {
  if (/^\d+$/.test(raw)) return Number(raw);
  const ten: number = raw.indexOf('十');
  if (ten < 0) {
    if (raw.length === 1) {
      const idx: number = CJK_DIGITS.indexOf(raw);
      return idx >= 0 ? idx + 1 : undefined;
    }
    return undefined;
  }
  const tens: number = ten === 0 ? 1 : CJK_DIGITS.indexOf(raw[0]) + 1;
  const ones: number = raw.length > ten + 1 ? CJK_DIGITS.indexOf(raw[ten + 1]) + 1 : 0;
  return tens * 10 + ones;
}

function splitSubTokens(raw: string): Array<SubToken> {
  // Separate CJK prefix from attached SxxExx (e.g. 进击的巨人S01E01).
  const normalized: string = raw.replace(/([一-鿿])(s\d{1,2}e\d{1,3})/gi, '$1 $2');
  const hasSpaces: boolean = /\s/.test(normalized);
  const out: Array<SubToken> = [];
  let i: number = 0;
  const len: number = normalized.length;

  while (i < len) {
    const sepStart: number = i;
    while (i < len && isSeparatorChar(normalized, i, hasSpaces)) {
      i++;
    }
    const sepBefore: string = normalized.slice(sepStart, i);
    if (i >= len) break;

    const tokStart: number = i;
    while (i < len && !isSeparatorChar(normalized, i, hasSpaces)) {
      i++;
    }
    const text: string = normalized.slice(tokStart, i);
    if (text.length === 0) continue;

    const category: SubTokenCategory = text === '-' || text === '–' || text === '—' ? 'delimiter' : 'unknown';
    out.push({ text, sepBefore, category });
  }
  return out;
}

function isSeparatorChar(text: string, idx: number, hasSpaces: boolean): boolean {
  const ch: string = text[idx];
  if (ch === ' ' || ch === '\t' || ch === '_' || ch === '+' || ch === '|' || ch === ',' || ch === '/' || ch === '&') {
    return true;
  }
  if (ch === '.') {
    // Keep H.264 / H.265 intact.
    if (idx > 0 && (text[idx - 1] === 'h' || text[idx - 1] === 'H') &&
      /^26[45](?![0-9])/.test(text.slice(idx + 1))) {
      return false;
    }
    // Keep half-episode 01.5 intact.
    if (idx >= 2 && /\d{2,3}$/.test(text.slice(0, idx)) && /^5(?![0-9])/.test(text.slice(idx + 1))) {
      return false;
    }
    // Keep audio channel counts like 5.1 / 2.0 / 7.1 intact.
    if (idx > 0 && /[257]$/.test(text.slice(0, idx)) && /^[01](?![0-9])/.test(text.slice(idx + 1))) {
      return false;
    }
    // When segment has spaces (e.g. "1.11：序"), keep decimal numbers intact.
    if (hasSpaces && idx > 0 && /\d/.test(text[idx - 1]) && idx + 1 < text.length && /\d/.test(text[idx + 1])) {
      return false;
    }
    return true;
  }
  return false;
}

function tokenizeSegments(stem: string): Array<Segment> {
  const segments: Array<Segment> = [];
  let i: number = 0;
  const len: number = stem.length;

  while (i < len) {
    const close: string = closingBracketFor(stem[i]);
    if (close.length > 0) {
      const open: string = stem[i];
      const end: number = stem.indexOf(close, i + 1);
      if (end > i) {
        const inner: string = stem.slice(i + 1, end);
        segments.push({
          raw: inner,
          enclosed: true,
          openBracket: open,
          subtokens: splitSubTokens(inner)
        });
        i = end + 1;
        continue;
      }
    }
    // An unmatched opening bracket is literal text and still consumes a character.
    const start: number = i++;
    while (i < len && closingBracketFor(stem[i]).length === 0) {
      i++;
    }
    const raw: string = stem.slice(start, i);
    const subtokens: Array<SubToken> = splitSubTokens(raw);
    if (subtokens.length > 0) {
      segments.push({
        raw,
        enclosed: false,
        openBracket: '',
        subtokens
      });
    }
  }
  return segments;
}

function isKeywordOrResolutionPart(part: string): boolean {
  const lower: string = part.toLowerCase();
  return TECH_KEYWORDS.has(lower) || RESOLUTION_TAG_RE.test(part) || RESOLUTION_DIM_RE.test(part) || AUDIO_CHANNEL_RE.test(part);
}

function isPrecededBySeparator(seg: Segment, subIdx: number): boolean {
  const tok: SubToken = seg.subtokens[subIdx];
  if (tok.sepBefore.includes('_') || tok.sepBefore.includes('-')) return true;
  if (subIdx > 0 && seg.subtokens[subIdx - 1].category === 'delimiter') return true;
  return false;
}

function extractTitleFromUnknowns(subtokens: ReadonlyArray<SubToken>): string {
  const parts: Array<string> = [];
  for (const tok of subtokens) {
    if (tok.category === 'unknown') {
      parts.push(tok.text);
    } else if (tok.category === 'delimiter' && parts.length > 0) {
      parts.push(tok.text);
    } else if (tok.category !== 'delimiter') {
      break;
    }
  }
  while (parts.length > 0 && (parts[parts.length - 1] === '-' || parts[parts.length - 1] === '–' || parts[parts.length - 1] === '—')) {
    parts.pop();
  }
  return parts.join(' ').trim();
}

export function parseAnitomy(filename: string, isFolder: boolean = false): AnitomyElements {
  const stem: string = stripExtension(filename.trim(), isFolder);
  if (stem.length === 0) {
    return { title: '', isSpecial: false, isCreditBonus: false };
  }

  const segments: Array<Segment> = tokenizeSegments(stem);
  let resolution: string | undefined = undefined;
  let year: number | undefined = undefined;
  let season: number | undefined = undefined;
  let episode: number | undefined = undefined;
  let episodeEnd: number | undefined = undefined;
  let isSpecial: boolean = false;
  let isCreditBonus: boolean = false;
  let sceneGroup: string | undefined = undefined;

  // Pass 1: Resolution FIRST so 1920 in 1920X1080 is never mistaken for year 1920.
  for (const seg of segments) {
    for (const tok of seg.subtokens) {
      if (tok.category !== 'unknown') continue;
      if (RESOLUTION_DIM_RE.test(tok.text) || RESOLUTION_TAG_RE.test(tok.text)) {
        tok.category = 'resolution';
        if (resolution === undefined) resolution = tok.text;
      }
    }
  }

  // Pass 2: Credit-bonus & special markers.
  for (let sIdx: number = 0; sIdx < segments.length; sIdx++) {
    const seg: Segment = segments[sIdx];
    for (let tIdx: number = 0; tIdx < seg.subtokens.length; tIdx++) {
      const tok: SubToken = seg.subtokens[tIdx];
      if (tok.category !== 'unknown') continue;

      if (ALWAYS_BONUS_RE.test(tok.text) || CJK_BONUS_RE.test(tok.text)) {
        tok.category = 'credit_bonus';
        isCreditBonus = true;
        isSpecial = true;
        continue;
      }

      const sepPreceded: boolean = isPrecededBySeparator(seg, tIdx);
      if (IV_BONUS_RE.test(tok.text) && (seg.enclosed || sepPreceded)) {
        tok.category = 'credit_bonus';
        isCreditBonus = true;
        isSpecial = true;
        continue;
      }

      if (CONTEXT_BONUS_RE.test(tok.text)) {
        const atEndBeforeBracketOrEnd: boolean = tIdx === seg.subtokens.length - 1 && tIdx > 0 && sepPreceded;
        if (seg.enclosed || sepPreceded || atEndBeforeBracketOrEnd) {
          tok.category = 'credit_bonus';
          isCreditBonus = true;
          isSpecial = true;
          continue;
        }
      }

      if (SPECIAL_TAG_RE.test(tok.text) && (seg.enclosed || sepPreceded)) {
        tok.category = 'special';
        isSpecial = true;
      }
    }
  }

  // Pass 3: Video / Audio / Source / Language tech keywords & scene group suffix.
  for (let sIdx: number = 0; sIdx < segments.length; sIdx++) {
    const seg: Segment = segments[sIdx];
    for (let tIdx: number = 0; tIdx < seg.subtokens.length; tIdx++) {
      const tok: SubToken = seg.subtokens[tIdx];
      if (tok.category !== 'unknown') continue;
      const lower: string = tok.text.toLowerCase();

      if (TECH_KEYWORDS.has(lower) || AUDIO_CHANNEL_RE.test(tok.text)) {
        tok.category = 'keyword';
        continue;
      }

      if (seg.enclosed && CRC32_RE.test(tok.text)) {
        tok.category = 'keyword';
        continue;
      }

      if (tok.text.includes('-')) {
        const hyphenParts: Array<string> = tok.text.split('-');
        if (hyphenParts.length >= 2 && hyphenParts.every((p: string): boolean => isKeywordOrResolutionPart(p))) {
          tok.category = 'keyword';
          for (const p of hyphenParts) {
            if (resolution === undefined && (RESOLUTION_DIM_RE.test(p) || RESOLUTION_TAG_RE.test(p))) {
              resolution = p;
            }
          }
          continue;
        }
        // Scene release suffix like x265-GRP or x264-GRP at the tail of an unbracketed segment.
        if (!seg.enclosed && tIdx === seg.subtokens.length - 1 && hyphenParts.length === 2 &&
          isKeywordOrResolutionPart(hyphenParts[0]) && /^[a-z0-9]{2,16}$/i.test(hyphenParts[1])) {
          tok.category = 'keyword';
          if (sceneGroup === undefined) sceneGroup = hyphenParts[1];
        }
      }
    }
  }

  // Pass 4: Release Year (4-digit 19xx/20xx not part of resolution and not at index 0 of a bare title).
  const firstUnbracketedIdx: number = segments.findIndex((s: Segment): boolean => !s.enclosed);
  for (let sIdx: number = 0; sIdx < segments.length; sIdx++) {
    const seg: Segment = segments[sIdx];
    for (let tIdx: number = 0; tIdx < seg.subtokens.length; tIdx++) {
      const tok: SubToken = seg.subtokens[tIdx];
      if (tok.category !== 'unknown') continue;
      if (!YEAR_RE.test(tok.text)) continue;

      const isBareTitleStart: boolean = !seg.enclosed && sIdx === firstUnbracketedIdx && tIdx === 0 &&
        seg.subtokens.length > 1;
      if (isBareTitleStart) continue;

      tok.category = 'year';
      year = Number(tok.text);
    }
  }

  // Pass 5: Season / Episode / Episode Range.
  const totalNonDelimiterTokens: number = segments.reduce(
    (sum: number, seg: Segment): number => sum + seg.subtokens.filter((t: SubToken): boolean => t.category !== 'delimiter').length,
    0
  );

  // 5a: Explicit season/episode markers (SxxExx, EP01, 第12集, #05, 01.5, [01-26], 26END, Season 2, S01).
  for (let sIdx: number = 0; sIdx < segments.length; sIdx++) {
    const seg: Segment = segments[sIdx];
    for (let tIdx: number = 0; tIdx < seg.subtokens.length; tIdx++) {
      const tok: SubToken = seg.subtokens[tIdx];
      if (tok.category !== 'unknown') continue;

      const seMatch: RegExpExecArray | null = SE_RE.exec(tok.text);
      if (seMatch !== null) {
        tok.category = 'episode';
        if (season === undefined) season = Number(seMatch[1]);
        if (episode === undefined) episode = Number(seMatch[2]);
        if (seMatch[3] !== undefined && episodeEnd === undefined) episodeEnd = Number(seMatch[3]);
        continue;
      }

      const epMatch: RegExpExecArray | null = EP_EXPLICIT_RE.exec(tok.text);
      if (epMatch !== null) {
        tok.category = 'episode';
        if (episode === undefined) episode = Number(epMatch[1]);
        if (epMatch[2] !== undefined && episodeEnd === undefined) episodeEnd = Number(epMatch[2]);
        continue;
      }

      const cjkEpMatch: RegExpExecArray | null = CJK_EP_RE.exec(tok.text);
      if (cjkEpMatch !== null) {
        tok.category = 'episode';
        if (episode === undefined) episode = Number(cjkEpMatch[1]);
        continue;
      }

      const cjkSeasonMatch: RegExpExecArray | null = CJK_SEASON_RE.exec(tok.text);
      if (cjkSeasonMatch !== null) {
        const parsedSeason: number | undefined = parseCjkNumber(cjkSeasonMatch[1]);
        if (parsedSeason !== undefined) {
          tok.category = 'season';
          if (season === undefined) season = parsedSeason;
          continue;
        }
      }

      const seasonOnlyMatch: RegExpExecArray | null = SEASON_ONLY_RE.exec(tok.text);
      if (seasonOnlyMatch !== null) {
        tok.category = 'season';
        if (season === undefined) season = Number(seasonOnlyMatch[1]);
        continue;
      }

      if (tok.text.toLowerCase() === 'season' && tIdx + 1 < seg.subtokens.length &&
        /^\d{1,2}$/.test(seg.subtokens[tIdx + 1].text)) {
        tok.category = 'season';
        seg.subtokens[tIdx + 1].category = 'season';
        if (season === undefined) season = Number(seg.subtokens[tIdx + 1].text);
        continue;
      }

      const hashMatch: RegExpExecArray | null = HASH_EP_RE.exec(tok.text);
      if (hashMatch !== null) {
        tok.category = 'episode';
        if (episode === undefined) episode = Number(hashMatch[1]);
        continue;
      }

      const halfMatch: RegExpExecArray | null = HALF_EP_RE.exec(tok.text);
      if (halfMatch !== null) {
        tok.category = 'episode';
        if (episode === undefined) episode = Number(halfMatch[1]) + 0.5;
        continue;
      }

      const rangeMatch: RegExpExecArray | null = EP_RANGE_RE.exec(tok.text);
      if (rangeMatch !== null) {
        const startEp: number = Number(rangeMatch[1]);
        const endEp: number = Number(rangeMatch[2]);
        if (endEp > startEp && endEp < 1900) {
          tok.category = 'episode';
          if (episode === undefined) {
            episode = startEp;
            episodeEnd = endEp;
          }
          continue;
        }
      }

      const suffixMatch: RegExpExecArray | null = EP_SUFFIX_RE.exec(tok.text);
      if (suffixMatch !== null) {
        const epNum: number = Number(suffixMatch[1]);
        if (epNum > 0 && epNum < 1900) {
          tok.category = 'episode';
          if (episode === undefined) episode = epNum;
        }
      }
    }
  }

  // 5b: Standalone / bracketed bare episode numbers (when no episode found yet).
  if (episode === undefined) {
    for (let sIdx: number = 0; sIdx < segments.length; sIdx++) {
      const seg: Segment = segments[sIdx];
      for (let tIdx: number = 0; tIdx < seg.subtokens.length; tIdx++) {
        const tok: SubToken = seg.subtokens[tIdx];
        if (tok.category !== 'unknown') continue;
        const numMatch: RegExpExecArray | null = BARE_NUM_RE.exec(tok.text);
        if (numMatch === null) continue;

        const nextTok: SubToken | undefined = seg.subtokens[tIdx + 1];
        if (nextTok !== undefined && CJK_UNIT_RE.test(nextTok.text)) continue;

        const epNum: number = Number(numMatch[1]);
        if (epNum <= 0 || epNum >= 1900) continue;

        if (seg.enclosed) {
          // Skip leading parenthesized numbers like "(500) Days of Summer (2009)".
          if (sIdx === 0 && seg.openBracket === '(' && segments.length > 1) continue;
          if (seg.subtokens.length === 1 && !NOT_EPISODE_NUMBERS.has(epNum)) {
            tok.category = 'episode';
            episode = epNum;
            break;
          }
        } else {
          // Bare single-token filename like "01.mkv".
          if (totalNonDelimiterTokens === 1) {
            tok.category = 'episode';
            episode = epNum;
            break;
          }
          // Unbracketed number after title/delimiter (skip when a release year is present or at index 0).
          if (year !== undefined) continue;
          if (tIdx === 0) continue;
          if (NOT_EPISODE_NUMBERS.has(epNum)) continue;
          const prevTok: SubToken = seg.subtokens[tIdx - 1];
          const afterVolumeOrPart: boolean = /^(?:part|cour|vol|volume)$/i.test(prevTok.text);
          if (afterVolumeOrPart) continue;
          if (prevTok.category === 'delimiter' || tok.sepBefore.includes('.') || tok.sepBefore.includes('_') || tok.sepBefore.includes('-')) {
            tok.category = 'episode';
            episode = epNum;
            break;
          }
        }
      }
      if (episode !== undefined) break;
    }
  }

  // Pass 6: Extract release group and clean title.
  let title: string = '';
  let releaseGroup: string | undefined = undefined;

  for (let sIdx: number = 0; sIdx < segments.length; sIdx++) {
    const seg: Segment = segments[sIdx];
    if (seg.enclosed) continue;
    const candidate: string = extractTitleFromUnknowns(seg.subtokens);
    if (candidate.length > 0) {
      title = candidate;
      // Leading bracketed fansub group before the unbracketed title.
      if (sIdx > 0 && segments[0].enclosed && (segments[0].openBracket === '[' || segments[0].openBracket === '【')) {
        const hasUnknown: boolean = segments[0].subtokens.some((t: SubToken): boolean => t.category === 'unknown');
        if (hasUnknown) releaseGroup = segments[0].raw.trim();
      }
      break;
    }
  }

  // Fallback for all-bracketed anime releases: [Group][Title][01][1080p]...
  if (title.length === 0) {
    const bracketCandidates: Array<Segment> = [];
    for (const seg of segments) {
      if (!seg.enclosed) continue;
      const candidate: string = extractTitleFromUnknowns(seg.subtokens);
      if (candidate.length > 0) {
        bracketCandidates.push(seg);
      }
    }
    if (bracketCandidates.length >= 2) {
      releaseGroup = bracketCandidates[0].raw.trim();
      title = extractTitleFromUnknowns(bracketCandidates[1].subtokens);
    } else if (bracketCandidates.length === 1) {
      title = extractTitleFromUnknowns(bracketCandidates[0].subtokens);
    }
  }

  if (releaseGroup === undefined && sceneGroup !== undefined) {
    releaseGroup = sceneGroup;
  }

  return {
    title,
    releaseGroup,
    season,
    episode,
    episodeEnd,
    year,
    resolution,
    isSpecial,
    isCreditBonus
  };
}
