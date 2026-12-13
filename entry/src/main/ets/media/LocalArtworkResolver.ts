export interface NfoExternalIds {
  readonly tmdbId?: number;
  readonly imdbId?: string;
}

const POSTER_NAMES: ReadonlyArray<string> = [
  'poster.jpg', 'poster.jpeg', 'poster.png', 'poster.webp',
  'cover.jpg', 'cover.jpeg', 'cover.png', 'folder.jpg', 'folder.png'
];

const BACKDROP_NAMES: ReadonlyArray<string> = [
  'fanart.jpg', 'fanart.jpeg', 'fanart.png',
  'backdrop.jpg', 'backdrop.jpeg', 'backdrop.png'
];

export function findLocalPosterName(fileNames: ReadonlyArray<string>): string | undefined {
  const lowerMap: Map<string, string> = new Map<string, string>();
  for (const name of fileNames) lowerMap.set(name.toLowerCase(), name);
  for (const candidate of POSTER_NAMES) {
    const found: string | undefined = lowerMap.get(candidate);
    if (found !== undefined) return found;
  }
  return undefined;
}

export function findLocalBackdropName(fileNames: ReadonlyArray<string>): string | undefined {
  const lowerMap: Map<string, string> = new Map<string, string>();
  for (const name of fileNames) lowerMap.set(name.toLowerCase(), name);
  for (const candidate of BACKDROP_NAMES) {
    const found: string | undefined = lowerMap.get(candidate);
    if (found !== undefined) return found;
  }
  return undefined;
}

export function parseNfoIds(xml: string): NfoExternalIds {
  const tmdbMatch: RegExpMatchArray | null =
    xml.match(/<uniqueid[^>]*type=["']tmdb["'][^>]*>\s*(\d+)\s*<\/uniqueid>/i) ??
    xml.match(/<tmdbid>\s*(\d+)\s*<\/tmdbid>/i);
  const imdbMatch: RegExpMatchArray | null =
    xml.match(/<uniqueid[^>]*type=["']imdb["'][^>]*>\s*(tt\d+)\s*<\/uniqueid>/i) ??
    xml.match(/<imdbid>\s*(tt\d+)\s*<\/imdbid>/i) ??
    xml.match(/<id>\s*(tt\d+)\s*<\/id>/i);
  const tmdbRaw: number = tmdbMatch !== null ? Number(tmdbMatch[1]) : NaN;
  return {
    tmdbId: Number.isInteger(tmdbRaw) && tmdbRaw > 0 ? tmdbRaw : undefined,
    imdbId: imdbMatch !== null ? imdbMatch[1].toLowerCase() : undefined
  };
}
