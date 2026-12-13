/** Pure sibling media matching for local and network folders. */

import type { SubtitleLanguagePreference } from '../data/PreferencesModel.ts';

const SUBTITLE_SUFFIXES: ReadonlyArray<string> = ['.ass', '.ssa', '.srt', '.vtt', '.sup', '.idx'];
const SUBTITLE_FOLDERS: ReadonlyArray<string> = ['subs', 'subtitles', 'sub', '字幕'];
export const MAX_SIBLING_SUBTITLES: number = 4;
const AUDIO_SUFFIX: RegExp = /\.(?:mka|ac3|eac3|dts|flac|m4a|aac)$/i;

export interface SiblingAudioFile {
  readonly name: string;
  readonly location: string;
}

const NOISE_TOKENS: ReadonlyArray<string> = [
  '1080p', '2160p', '720p', '480p', '4k', 'uhd', 'hdr', 'hdr10', 'hlg', 'dv', 'dovi',
  'hevc', 'h265', 'x265', 'h264', 'x264', 'av1', 'vp9', '10bit', '8bit',
  'ma10p', 'hi10p', 'hi444pp',
  'bluray', 'bdrip', 'brrip', 'dvdrip', 'webrip', 'webdl', 'web', 'hdtv', 'remux', 'complete',
  'aac', 'flac', 'dts', 'ac3', 'eac3', 'truehd', 'atmos', 'ddp',
  'chs', 'cht', 'sc', 'tc', 'gb', 'big5', 'zh', 'cn', 'tw', 'hk', 'en', 'eng', 'jp', 'jpn', 'ja',
  'zh-hans', 'zh-hant', 'sub', 'subs', 'subtitle', 'v2', 'v3', 'final',
  'vol', 'volume'
];

export function isSubtitleFileName(name: string): boolean {
  const lower: string = name.toLowerCase();
  for (const suffix of SUBTITLE_SUFFIXES) {
    if (lower.endsWith(suffix)) return true;
  }
  return false;
}

function stripExtension(fileName: string): string {
  const dot: number = fileName.lastIndexOf('.');
  return dot > 0 ? fileName.slice(0, dot) : fileName;
}

function formatPriority(fileName: string): number {
  const lower: string = fileName.toLowerCase();
  if (lower.endsWith('.ass') || lower.endsWith('.ssa')) return 0;
  if (lower.endsWith('.srt')) return 1;
  if (lower.endsWith('.sup') || lower.endsWith('.idx')) return 3;
  return 2;
}

function baseName(name: string): string {
  return name.slice(name.lastIndexOf('/') + 1);
}

function folderOf(name: string): string {
  const slash: number = name.lastIndexOf('/');
  return slash < 0 ? '' : name.slice(0, slash);
}

/** Sub-folders of the video's directory that may hold its subtitles (one level, case-insensitive). */
export function subtitleFolderNames(videoFileName: string, dirNames: ReadonlyArray<string>): Array<string> {
  const stem: string = stripExtension(videoFileName).toLowerCase();
  return dirNames.filter((dir: string): boolean => {
    const lower: string = dir.toLowerCase();
    return SUBTITLE_FOLDERS.includes(lower) || (stem.length > 0 && lower === stem);
  });
}

/** The .sub that completes a VobSub .idx (same folder and stem, any case). */
export function pairedSubName(idxName: string, names: ReadonlyArray<string>): string | undefined {
  const want: string = stripExtension(idxName).toLowerCase() + '.sub';
  return names.find((name: string): boolean => name.toLowerCase() === want);
}

/** Last path segment of a document/file URI, percent-decoded. */
export function fileNameOfUri(uri: string): string {
  const tail: string = uri.split('?')[0].split('#')[0];
  const name: string = tail.slice(tail.lastIndexOf('/') + 1);
  try { return decodeURIComponent(name); } catch (_) { return name; }
}

export type SubtitleLanguage = 'zh-hans' | 'zh-hant' | 'zh' | 'ja' | 'en';

const HANS: RegExp = /(^|[^a-z0-9])(zh[-_](hans|cn)|chs|sc|gb|jpsc|scjp)(?![a-z0-9])|简|簡/;
const HANT: RegExp = /(^|[^a-z0-9])(zh[-_](hant|tw|hk)|cht|tc|big5|jptc|tcjp)(?![a-z0-9])|繁/;
const ZH: RegExp = /(^|[^a-z0-9])(zh|chi|zho)(?![a-z0-9])|中文|中字|中英|英中|中日|日中|chinese/;
const JA: RegExp = /(^|[^a-z0-9])(ja|jpn|jp|jpsc|jptc|scjp|tcjp)(?![a-z0-9])|日文|日语|日語|日本語|[简簡繁中英]日|日[中英]|japanese/;
const EN: RegExp = /(^|[^a-z0-9])(en|eng)(?![a-z0-9])|english|英文|英语|英語|[简簡繁中日]英|英[中日]/;

/** mpv language code for the first language a file name claims; empty when none. */
export function subtitleLangCode(fileName: string): string {
  const first: SubtitleLanguage | undefined = subtitleLanguages(fileName)[0];
  return first === undefined ? '' : first === 'zh-hans' ? 'zh-Hans' : first === 'zh-hant' ? 'zh-Hant' : first === 'zh' ? 'zho' : first === 'ja' ? 'jpn' : 'eng';
}

/** Languages a subtitle file name claims; a bilingual name claims both. */
export function subtitleLanguages(fileName: string): Array<SubtitleLanguage> {
  const lower: string = fileName.toLowerCase();
  const out: Array<SubtitleLanguage> = [];
  const hans: boolean = HANS.test(lower);
  const hant: boolean = HANT.test(lower);
  if (hans) out.push('zh-hans');
  if (hant) out.push('zh-hant');
  if (!hans && !hant && ZH.test(lower)) out.push('zh');
  if (JA.test(lower)) out.push('ja');
  if (EN.test(lower)) out.push('en');
  return out;
}

/** Ranked, de-duplicated languages; empty slots are skipped and 'off' ends the list. */
function rankedLanguages(priority: ReadonlyArray<SubtitleLanguagePreference>): Array<SubtitleLanguagePreference> {
  const out: Array<SubtitleLanguagePreference> = [];
  for (const pref of priority.slice(0, 3)) {
    if (pref === 'off') break;
    if (pref !== 'default' && !out.includes(pref)) out.push(pref);
  }
  return out;
}

const LANGUAGE_WEIGHTS: ReadonlyArray<number> = [8, 4, 2];

/** Sum over the ranked languages the file claims; a plain 中文 counts half for either Chinese variant. */
function languageBonus(fileName: string, ranked: ReadonlyArray<SubtitleLanguagePreference>): number {
  if (ranked.length === 0) return 0;
  const found: Array<SubtitleLanguage> = subtitleLanguages(fileName);
  let bonus: number = 0;
  for (let i: number = 0; i < ranked.length; i++) {
    const pref: SubtitleLanguagePreference = ranked[i];
    if (found.includes(pref as SubtitleLanguage)) bonus += LANGUAGE_WEIGHTS[i];
    else if (found.includes('zh') && (pref === 'zh-hans' || pref === 'zh-hant')) bonus += LANGUAGE_WEIGHTS[i] / 2;
  }
  return bonus;
}

// Candidates are already episode-matched. Preserve their order for equal language scores.
export function preferredSidecar(files: ReadonlyArray<SiblingAudioFile>,
  priority: ReadonlyArray<SubtitleLanguagePreference> = []): SiblingAudioFile | undefined {
  const ranked = rankedLanguages(priority);
  let best: SiblingAudioFile | undefined;
  let score: number = 0;
  for (const file of files) {
    const next: number = languageBonus(file.name, ranked);
    if (next > score) {
      best = file;
      score = next;
    }
  }
  return best;
}

export interface EpisodeKey {
  readonly season?: number;
  readonly episode: number;
}

// Release-name numbers that look like an episode between dots (H.264, 480/576/720p).
const NOT_EPISODES: ReadonlyArray<number> = [264, 265, 480, 576, 720];

/** Extracts season/episode numbers from common anime/TV naming conventions; 01.5 is episode 1.5. */
export interface LocatedEpisode extends EpisodeKey {
  readonly index: number;
}

export function extractEpisodeKey(name: string): EpisodeKey | undefined {
  const located: LocatedEpisode | undefined = locateEpisode(name);
  if (located === undefined) return undefined;
  return located.season === undefined ? { episode: located.episode } :
    { season: located.season, episode: located.episode };
}

export function locateEpisode(name: string): LocatedEpisode | undefined {
  const stem: string = stripExtension(name);
  const seMatch: RegExpExecArray | null = /(?<![a-z0-9])s(\d{1,2})\s*[-_.]?\s*e(\d{1,3})(?:v\d+|end|fin|完)?(?![a-z0-9])/i.exec(stem);
  if (seMatch !== null) {
    return { index: seMatch.index, season: Number(seMatch[1]), episode: Number(seMatch[2]) };
  }
  const epMatch: RegExpExecArray | null = /(?<![a-z0-9])(?:ep?|episode)\s*[-_.]?\s*(\d{1,3})(?:v\d+|end|fin|完)?(?![a-z0-9])/i.exec(stem);
  if (epMatch !== null) {
    return { index: epMatch.index, episode: Number(epMatch[1]) };
  }
  const cjkMatch: RegExpExecArray | null = /第\s*(\d{1,3})\s*[集话話回期]/.exec(stem);
  if (cjkMatch !== null) {
    return { index: cjkMatch.index, episode: Number(cjkMatch[1]) };
  }
  const halfMatch: RegExpExecArray | null = /(?:^|[\s\-_\[(#])(\d{2,3})\.5(?!\d)/.exec(stem);
  if (halfMatch !== null) {
    return { index: halfMatch.index, episode: Number(halfMatch[1]) + 0.5 };
  }
  const hashMatch: RegExpExecArray | null = /#\s*(\d{1,3})(?:v\d+)?(?!\d)/.exec(stem);
  if (hashMatch !== null) {
    return { index: hashMatch.index, episode: Number(hashMatch[1]) };
  }
  const stemWithoutResolution: string = stem.replace(/\b\d{3,4}[xX×]\d{3,4}\b/g, ' ');
  const hasReleaseYear: boolean = /(?<![0-9a-z])(?:19|20)\d{2}(?![0-9a-z])/.test(stemWithoutResolution);
  if (!hasReleaseYear) {
    const padded: string = ` ${stem} `;
    const bracketMatch: RegExpExecArray | null = /[\[\(【\s\-_](\d{2,3})(?:v\d+|end|fin|完)?[\]\)】\s\-_.]/i.exec(padded);
    if (bracketMatch !== null && (bracketMatch.index > 0 || /^\d{2,3}(?:v\d+|end|fin|完)?\s*$/i.test(stem))) {
      const afterBracket: string = padded.slice(bracketMatch.index + bracketMatch[0].length);
      const n: number = Number(bracketMatch[1]);
      if (n > 0 && n < 1900 && !/^\s*[天年月日人米岁]/.test(afterBracket)) {
        return { index: bracketMatch.index, episode: n };
      }
    }
    const dotMatch: RegExpExecArray | null = /\.(\d{2,3})(?:v\d+|end|fin|完)?(?=[.\s])/i.exec(padded);
    if (dotMatch !== null) {
      const afterDot: string = padded.slice(dotMatch.index + dotMatch[0].length);
      const n: number = Number(dotMatch[1]);
      if (n > 0 && NOT_EPISODES.indexOf(n) < 0 && !/^[.\s]*[天年月日人米岁]/.test(afterDot)) {
        return { index: dotMatch.index - 1, episode: n };
      }
    }
  }
  return undefined;
}

const CJK_DIGITS: string = '一二三四五六七八九十';

/** Season number from a bare season folder name: Season 2, S2, 第二季. */
export function seasonFromFolderName(name: string): number | undefined {
  const trimmed: string = name.trim();
  const latin: RegExpExecArray | null = /^(?:season\s*|s)(\d{1,2})$/i.exec(trimmed);
  if (latin !== null) return Number(latin[1]);
  const cjk: RegExpExecArray | null = /^第\s*([一二三四五六七八九十\d]{1,3})\s*季$/.exec(trimmed);
  if (cjk === null) return undefined;
  const raw: string = cjk[1];
  if (/^\d+$/.test(raw)) return Number(raw);
  const ten: number = raw.indexOf('十');
  if (ten < 0) return raw.length === 1 ? CJK_DIGITS.indexOf(raw) + 1 : undefined;
  const tens: number = ten === 0 ? 1 : CJK_DIGITS.indexOf(raw[0]) + 1;
  const ones: number = raw.length > ten + 1 ? CJK_DIGITS.indexOf(raw[ten + 1]) + 1 : 0;
  return tens * 10 + ones;
}

export function tokenizeTitle(name: string): Array<string> {
  const stem: string = stripExtension(name).toLowerCase()
    .replace(/\[[^\]]*\]/g, ' ')
    .replace(/【[^】]*】/g, ' ')
    .replace(/\([^)]*\)/g, ' ')
    .replace(/(?:^|[^a-z0-9])s\d{1,2}\s*[-_.]?\s*e\d{1,3}(?:v\d+)?(?![a-z0-9])/gi, ' ')
    .replace(/(?:^|[^a-z0-9])(?:ep?|episode)\s*[-_.]?\s*\d{1,3}(?:v\d+)?(?![a-z0-9])/gi, ' ')
    .replace(/第\s*\d{1,3}\s*[集话話回期]/g, ' ');
  const parts: Array<string> = stem.match(/[一-鿿][一-鿿0-9]*[一-鿿]|\d+[天年月日人米岁]|[a-z0-9]+/g) ?? [];
  const out: Array<string> = [];
  for (const part of parts) {
    if (part.length < 2) continue;
    if (/^\d{4}$/.test(part) || /^\d{1,3}$/.test(part)) continue;
    if (NOISE_TOKENS.includes(part)) continue;
    if (!out.includes(part)) out.push(part);
  }
  return out;
}

interface ScoredSibling {
  readonly name: string;
  readonly score: number;
}

export interface SubtitleMatchContext {
  /** Name of the video's own folder, used to infer the season (Season 2 / S2 / 第二季). */
  readonly folderName?: string;
  /** The folder holds exactly one video, so subtitles with unrelated names still belong to it. */
  readonly onlyVideo?: boolean;
}

function scoreSibling(
  videoStem: string,
  videoEp: EpisodeKey | undefined,
  videoTokens: ReadonlyArray<string>,
  subName: string,
  ranked: ReadonlyArray<SubtitleLanguagePreference>,
  fallback: boolean
): number {
  const subBase: string = baseName(subName);
  const subStem: string = stripExtension(subBase).toLowerCase();
  const bonus: number = languageBonus(subBase, ranked);
  // 120 keeps an exact-name match above any episode match even with the full language bonus.
  if (folderOf(subName).toLowerCase() === videoStem || subStem === videoStem || subStem.startsWith(`${videoStem}.`) ||
    subStem.startsWith(`${videoStem}_`) || subStem.startsWith(`${videoStem}-`)) {
    return 120 + bonus;
  }
  const subEp: EpisodeKey | undefined = extractEpisodeKey(subBase);
  if (videoEp !== undefined && subEp !== undefined) {
    if (videoEp.episode !== subEp.episode) return -1;
    if (videoEp.season !== undefined && subEp.season !== undefined && videoEp.season !== subEp.season) return -1;
  }
  const subTokens: Array<string> = tokenizeTitle(subBase);
  let shared: number = 0;
  for (const token of videoTokens) {
    if (subTokens.includes(token)) shared += 1;
  }
  const episodeMatched: boolean = videoEp !== undefined && subEp !== undefined && videoEp.episode === subEp.episode;
  if (episodeMatched) {
    return 65 + Math.min(25, shared * 10) + bonus;
  }
  if (videoEp === undefined && subEp === undefined && videoTokens.length > 0 && shared > 0) {
    const ratio: number = shared / Math.min(videoTokens.length, Math.max(1, subTokens.length));
    if (shared >= 2 || ratio >= 0.5) {
      return 40 + Math.round(ratio * 25) + bonus;
    }
  }
  return fallback ? 10 + bonus : -1;
}

/**
 * Matches sibling subtitle files (names may carry one sub-folder prefix "Subs/x.srt") using exact stem prefix,
 * episode number and normalized title keywords, rejecting conflicting episode numbers. Languages rank by the
 * three-level priority, first level heaviest. A VobSub .idx counts only when its .sub is present.
 */
export function findMatchingSubtitleNames(
  videoFileName: string,
  siblingNames: ReadonlyArray<string>,
  priority: ReadonlyArray<SubtitleLanguagePreference> = [],
  maxResults: number = MAX_SIBLING_SUBTITLES,
  context?: SubtitleMatchContext
): Array<string> {
  const supports = (name: string): boolean => isSubtitleFileName(name) &&
    (!name.toLowerCase().endsWith('.idx') || pairedSubName(name, siblingNames) !== undefined);
  return matchingSiblingNames(videoFileName, siblingNames, supports, formatPriority, rankedLanguages(priority), context)
    .slice(0, Math.max(0, maxResults));
}

export function siblingAudioFiles(videoName: string, names: ReadonlyArray<string>): Array<string> {
  return matchingSiblingNames(videoName, names, (name: string): boolean => AUDIO_SUFFIX.test(name), (): number => 0);
}

function matchingSiblingNames(videoFileName: string, siblingNames: ReadonlyArray<string>,
  supports: (name: string) => boolean, priority: (name: string) => number,
  ranked: ReadonlyArray<SubtitleLanguagePreference> = [], context?: SubtitleMatchContext): Array<string> {
  const videoStem: string = stripExtension(videoFileName).toLowerCase();
  if (videoStem.length === 0) return [];
  let videoEp: EpisodeKey | undefined = extractEpisodeKey(videoFileName);
  const folderSeason: number | undefined = seasonFromFolderName(context?.folderName ?? '');
  if (videoEp !== undefined && videoEp.season === undefined && folderSeason !== undefined) {
    videoEp = { season: folderSeason, episode: videoEp.episode };
  }
  const videoTokens: Array<string> = tokenizeTitle(videoFileName);
  const scored: Array<ScoredSibling> = [];
  for (const raw of siblingNames) {
    if (!supports(raw)) continue;
    const score: number = scoreSibling(videoStem, videoEp, videoTokens, raw, ranked, context?.onlyVideo === true);
    if (score >= 0) scored.push({ name: raw, score });
  }
  scored.sort((a: ScoredSibling, b: ScoredSibling): number => {
    if (b.score !== a.score) return b.score - a.score;
    const fmtDiff: number = priority(a.name) - priority(b.name);
    if (fmtDiff !== 0) return fmtDiff;
    return a.name.localeCompare(b.name);
  });
  return scored.map((item: ScoredSibling): string => item.name);
}
