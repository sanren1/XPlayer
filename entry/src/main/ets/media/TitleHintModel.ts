import { anitomyLanguageHint, parseAnitomy } from './AnitomyParser.ts';
import type { AnitomyElements } from './AnitomyParser.ts';

export interface TitleHints {
  readonly year?: number;
  readonly country?: string;
  readonly languageHint?: string;
  readonly variant?: string;
  readonly isAnime?: boolean;
  readonly localSeasons?: number;
  readonly localEpisodes?: number;
}

const COUNTRY: RegExp = /[\[(]\s*(US|UK|GB|JP|KR|CN|TW|HK)\s*[\])]|(?:[. _-])(US|UK|GB|JP|KR|CN|TW|HK)(?=$|[. _()\[\]-])|美版|英版|日版|韩版|港版|台版/i;
const VARIANT: RegExp = /\b(?:brotherhood|fa|remake|reboot)\b|重制|重製|新版|旧版|舊版|真人版|动画版|動畫版|剧场版|劇場版|第[一二三四五六七八九十\d]+部/i;

function countryOf(text: string): string | undefined {
  const match: RegExpMatchArray | null = text.match(COUNTRY);
  if (match === null) return undefined;
  const tag: string = (match[1] ?? match[2] ?? match[0]).toUpperCase();
  if (tag === 'UK' || tag === '英版') return 'GB';
  if (tag === '美版') return 'US';
  if (tag === '日版') return 'JP';
  if (tag === '韩版') return 'KR';
  if (tag === '港版') return 'HK';
  if (tag === '台版') return 'TW';
  return tag;
}

export function titleHints(name: string, ancestors: ReadonlyArray<string>, isFolder: boolean = false): TitleHints {
  let year: number | undefined;
  let country: string | undefined;
  let variant: string | undefined;
  let languageHint: string | undefined;
  let isAnime: boolean | undefined;
  for (let i: number = ancestors.length - 1; i >= -1; i--) {
    const item: string = i >= 0 ? ancestors[i] : name;
    const elements: AnitomyElements = parseAnitomy(item, i >= 0 || isFolder);
    year = year ?? elements.year;
    languageHint = languageHint ?? anitomyLanguageHint(item);
    if (/\[[^\]]*-raws\]/i.test(item) || (ancestors.length > 0 && elements.releaseGroup !== undefined)) isAnime = true;
    country = country ?? countryOf(item);
    variant = variant ?? variantOf(item) ?? romanTitleVariant(elements.title);
  }
  return { year, country, variant, languageHint, isAnime };
}

const ROMAN_SUFFIX: RegExp = /(?:^|[ ._-])(i{1,3}|iv|v(?:i{1,3})?|ix|x)$/i;

export function romanTitleVariant(title: string): string | undefined {
  const suffix: string | undefined = title.trim().match(ROMAN_SUFFIX)?.[1];
  return suffix === undefined ? undefined : `roman:${suffix.toLowerCase()}`;
}

function variantOf(text: string): string | undefined {
  const tag: string | undefined = text.match(VARIANT)?.[0].toLowerCase();
  return tag === 'fa' ? 'brotherhood' : tag;
}

export function withoutTitleHints(text: string): string {
  // Keep explicit theatrical markers in the query used by the existing movie attachment logic.
  return text.replace(ROMAN_SUFFIX, '').replace(COUNTRY, ' ').replace(VARIANT, (tag: string): string =>
    /剧场版|劇場版/.test(tag) ? tag : ' ').trim();
}

export function seriesIdentityKey(query: string, year: number | undefined, hints?: TitleHints, qualifiedRoot?: string): string {
  const base: string = year === undefined ? query : `${query}|${year}`;
  const edition: string = hints?.country === undefined && hints?.variant === undefined
    ? base : `${base}|country=${hints?.country ?? ''}|variant=${hints?.variant ?? ''}`;
  return qualifiedRoot === undefined ? edition : `${edition}|root=${qualifiedRoot}`;
}
