import type {
  TrackDescriptor,
  TrackFact,
  TrackKind
} from './TrackSubtitleModel.ts';
import { subtitleLanguages } from '../media/LocalSubtitleDiscovery.ts';
import type { SubtitleLanguage } from '../media/LocalSubtitleDiscovery.ts';
import { formatAudioCodecBadge } from './PlayerUiModel.ts';

export interface MpvTrackLike {
  readonly id: string;
  readonly codec?: string;
  readonly lang?: string;
  readonly title?: string;
  readonly isUri?: boolean;
}

export interface MpvTrackMapping {
  readonly descriptor: TrackDescriptor;
  readonly rawId: string;
}

const UNKNOWN_FACT: TrackFact = { status: 'unknown' };

/** Stable within the public mpv track identity; never derived from list position. */
export function mpvOpaqueTrackId(kind: TrackKind, rawId: string): string {
  return `mpv:${kind}:${rawId}`;
}

function fact(value: string | undefined): TrackFact {
  return value !== undefined && value.length > 0 ? { status: 'known', value } : UNKNOWN_FACT;
}

export interface TrackLabelInput {
  readonly id?: string;
  readonly title?: string;
  readonly lang?: string;
  readonly codec?: string;
  readonly external?: boolean;
  readonly forced?: boolean;
  /** Video file name, used to strip the shared prefix of an external file name. */
  readonly videoName?: string;
}

const LANGUAGE_NAMES: Record<string, string> = {
  'zh-hans': '简体中文', 'zh-hant': '繁体中文', zh: '中文', ja: '日语', en: '英语', ko: '韩语'
};
const LANGUAGE_SHORT: Record<string, string> = { 'zh-hans': '简', 'zh-hant': '繁', zh: '中', ja: '日', en: '英' };
const LANGUAGE_CODES: Record<string, string> = {
  chi: 'zh', zho: 'zh', zh: 'zh', 'zh-hans': 'zh-hans', chs: 'zh-hans', sc: 'zh-hans', 'zh-cn': 'zh-hans', 'zh-sg': 'zh-hans',
  'zh-hant': 'zh-hant', cht: 'zh-hant', tc: 'zh-hant', 'zh-tw': 'zh-hant', 'zh-hk': 'zh-hant',
  jpn: 'ja', ja: 'ja', jp: 'ja', eng: 'en', en: 'en', kor: 'ko', ko: 'ko'
};
const SUBTITLE_FORMATS: Record<string, string> = {
  subrip: 'SRT', srt: 'SRT', ass: 'ASS', ssa: 'ASS', webvtt: 'VTT', vtt: 'VTT', hdmv_pgs_subtitle: 'PGS', pgs: 'PGS', sup: 'PGS',
  dvd_subtitle: 'VobSub', vobsub: 'VobSub', idx: 'VobSub', sub: 'VobSub', mov_text: 'TX3G'
};
const TRACK_FILE_EXT: RegExp = /\.(srt|ass|ssa|vtt|sup|idx|sub|mka|ac3|eac3|dts|flac|m4a|aac|mp3)$/i;
const GENERIC_TITLE: RegExp = /^(track|subtitles?|audio|stream|sub|音轨|字幕)?\s*[-_]?\s*\d*$/i;

/** A track title that is really a sidecar file name (what sub-add / audio-add were given). */
export function isSidecarTitle(title: string | undefined): boolean {
  return title !== undefined && TRACK_FILE_EXT.test(title);
}

function languageName(found: ReadonlyArray<SubtitleLanguage>): string {
  if (found.length === 1) return LANGUAGE_NAMES[found[0]];
  return found.map((l: SubtitleLanguage): string => LANGUAGE_SHORT[l]).join('') + (found.length === 2 ? '双语' : '多语');
}

function isLanguageToken(token: string): boolean {
  return subtitleLanguages(token).length > 0 || LANGUAGE_CODES[token.toLowerCase()] !== undefined;
}

/** `语言 · 标题 · 格式 · 外挂 · 强制`; every part is optional, an empty result falls back to `字幕 N` / `音轨 N`. */
export function formatTrackLabel(kind: TrackKind, input: TrackLabelInput): string {
  const external: boolean = input.external === true;
  let title: string = (input.title ?? '').trim();
  let ext: string = '';
  let forced: boolean = input.forced === true;
  let extra: string = '';
  if (external) {
    const m: RegExpMatchArray | null = title.match(TRACK_FILE_EXT);
    if (m !== null) { ext = m[1].toLowerCase(); title = title.slice(0, title.length - m[0].length); }
    const video: string = (input.videoName ?? '').replace(/\.[^.]*$/, '').toLowerCase();
    const prefixed: boolean = video.length > 0 && title.toLowerCase().startsWith(video);
    const rest: string = prefixed ? title.slice(video.length) : title;
    const brackets: string[] = (rest.match(/\[[^\]]+\]/g) ?? []).map((g: string): string => g.slice(1, -1).trim())
      .filter((g: string): boolean => g.length > 0 && !isLanguageToken(g));
    if (brackets.length > 0) extra = brackets[0];
    else if (prefixed) {
      const kept: string[] = [];
      for (const token of rest.split(/[._\s[\]()]+/)) {
        if (/^forced$/i.test(token)) forced = true;
        else if (token.length > 0 && !isLanguageToken(token) && !/^(subs?|subtitles?|default)$/i.test(token)) kept.push(token);
      }
      extra = kept.join(' ');
    }
    title = rest;
  } else if (title.length === 0 || GENERIC_TITLE.test(title)) {
    title = '';
  } else if (title.split(/[\s,()[\]/]+/).filter((t: string): boolean => t.length > 0).every(isLanguageToken)) {
    extra = '';
  } else {
    extra = title;
  }

  const detected: SubtitleLanguage[] = title.length > 0 ? subtitleLanguages(title) : [];
  const code: string = (input.lang ?? '').trim();
  let language: string = '';
  if (detected.length > 0) language = languageName(detected);
  else if (code.length > 0) {
    const mapped: string | undefined = LANGUAGE_CODES[code.toLowerCase()];
    language = mapped !== undefined ? LANGUAGE_NAMES[mapped] : code.toUpperCase();
  }

  const codec: string = (input.codec ?? '').trim().toLowerCase();
  let format: string = '';
  if (kind === 'subtitle') format = SUBTITLE_FORMATS[codec] ?? SUBTITLE_FORMATS[ext] ?? codec.toUpperCase();
  else format = formatAudioCodecBadge(codec) || (codec.length > 0 ? codec.toUpperCase() : ext.toUpperCase());

  const parts: string[] = [language, extra, format].filter((p: string): boolean => p.length > 0);
  if (parts.length === 0) return `${kind === 'audio' ? '音轨' : '字幕'} ${input.id ?? ''}`.trim();
  if (external) parts.push('外挂');
  if (forced) parts.push('强制');
  return parts.join(' · ');
}

export function mapMpvTracks(kind: TrackKind, tracks: ReadonlyArray<MpvTrackLike>, selectedRawId: string,
  videoName?: string, externalRawIds?: ReadonlySet<string>): MpvTrackMapping[] {
  const result: MpvTrackMapping[] = [];
  for (const track of tracks) {
    if (track.id.length === 0 || track.isUri === true) continue;
    const id: string = mpvOpaqueTrackId(kind, track.id);
    const isUserExternal: boolean = kind === 'subtitle' &&
      externalRawIds !== undefined && externalRawIds.has(track.id);
    result.push({
      rawId: track.id,
      descriptor: {
        id,
        kind,
        displayLabel: formatTrackLabel(kind, { id: track.id, title: track.title, lang: track.lang, codec: track.codec,
          external: isUserExternal || isSidecarTitle(track.title), videoName }),
        language: fact(track.lang),
        codec: fact(track.codec),
        profile: UNKNOWN_FACT,
        isDefault: false,
        isForced: false,
        isSelected: track.id === selectedRawId,
        source: isUserExternal ? 'external' : 'embedded',
        capability: 'available'
      }
    });
  }
  return result;
}
