import { parsedIdentity } from '../../media/TmdbModel';
import { common } from '@kit.AbilityKit';
import { fileUri } from '@kit.CoreFileKit';
import { Tokens } from '../../theme/Tokens';
import { Motion } from '../../theme/Motion';
import { TouchLightButton } from '../GlassSurface';
import { PosterMatchStore } from '../../data/PosterMatchStore';
import { TmdbClient, TmdbEndpoints, TmdbMatchOutcome } from '../../media/TmdbClient';
import { findLocalBackdropName, findLocalPosterName, parseNfoIds } from '../../media/LocalArtworkResolver';
import { TmdbDetailInfo, TmdbSeasonData } from '../../media/TmdbDetailModel';
import { RatingLookupInput, RatingService } from '../../media/RatingService';
import { recordPosterMetric } from '../../media/PosterMetrics';
import { POSTER_QUEUE_CONCURRENCY, QueueResult, RequestQueue } from '../../media/PosterRequestQueue';
import {
  ParsedTitle, PosterMatch, PosterSource, StoredMatch, TmdbCandidate, isMissFresh, matchSource, matchTitle, needsTitle, parseMediaTitle, requiresExactPosterTitle, withTitle, withYear
} from '../../media/TmdbModel';

const PRELOAD_DEFER_MS: number = 500;

/**
 * Poster look-ups for one directory. A new session (and TmdbClient) per directory; entries are keyed by matchKey hashes only.
 * Episodes of one series share a single TMDB request because TmdbClient dedupes by parsed query.
 */
export class PosterSession {
  readonly scope: string;
  private client: TmdbClient;
  private readonly language: string;
  private readonly store: PosterMatchStore;
  private readonly onChange: (key: string) => void;
  private readonly onAllFailed?: () => void;
  private readonly loaded: Promise<Map<string, StoredMatch>>;
  private readonly loadedMisses: Promise<Map<string, number>>;
  private storedSnapshot: Map<string, StoredMatch> | undefined = undefined;
  private readonly yearFilling: Set<string> = new Set<string>();
  private readonly files: Map<string, string> = new Map<string, string>();
  private readonly preferredSeasons: Map<string, number> = new Map<string, number>();
  private readonly seasonFiles: Map<string, string> = new Map<string, string>();
  private readonly seasonAsked: Set<string> = new Set<string>();
  private readonly matches: Map<string, PosterMatch> = new Map<string, PosterMatch>();
  private readonly parsed: Map<string, ParsedTitle> = new Map<string, ParsedTitle>();
  private readonly asked: Set<string> = new Set<string>();
  private readonly apiQueue: RequestQueue = new RequestQueue(POSTER_QUEUE_CONCURRENCY); // TMDB search and detail
  private readonly imageQueue: RequestQueue = new RequestQueue(POSTER_QUEUE_CONCURRENCY); // poster downloads
  private readonly prefetchQueue: RequestQueue = new RequestQueue(1); // low-priority silent detail + rating prefetch
  private readonly ratingService: RatingService;
  private readonly prefetchedIds: Set<string> = new Set<string>();
  private readonly preloadTimers: Map<string, number> = new Map<string, number>();
  private pending: number = 0;
  private succeeded: number = 0;
  private failed: number = 0;
  private reportedAllFailed: boolean = false;
  private alive: boolean = true;

  constructor(scope: string, context: common.UIAbilityContext, apiKey: string, language: string,
    endpoints: TmdbEndpoints, onChange: (key: string) => void, onAllFailed?: () => void,
    onStoreLoaded?: () => void) {
    this.scope = scope;
    this.language = language;
    this.client = new TmdbClient(context.cacheDir, apiKey, language, endpoints);
    this.ratingService = new RatingService(context.cacheDir);
    this.store = new PosterMatchStore(context);
    this.loaded = this.store.load().then((map: Map<string, StoredMatch>): Map<string, StoredMatch> => {
      this.storedSnapshot = map;
      if (this.alive) onStoreLoaded?.();
      return map;
    });
    this.loadedMisses = this.store.loadMisses();
    this.onChange = onChange;
    this.onAllFailed = onAllFailed;
  }

  /** Leaving the directory: nothing queued may start, and the longest line of each queue is reported as numbers. */
  dispose(): void {
    this.alive = false;
    this.preloadTimers.forEach((timer: number): void => clearTimeout(timer));
    this.preloadTimers.clear();
    this.apiQueue.clear();
    this.imageQueue.clear();
    this.prefetchQueue.clear();
    if (this.apiQueue.peakWaiting + this.imageQueue.peakWaiting > 0) {
      recordPosterMetric('POSTER_QUEUE_PEAK', this.apiQueue.peakWaiting, this.imageQueue.peakWaiting);
    }
  }

  /** The card scrolled out of view: requests that have not started are taken off the queues (a running one finishes). */
  cancelQueued(key: string): void {
    this.apiQueue.cancel(key);
    this.imageQueue.cancel(key);
    this.prefetchQueue.cancel(key);
    const timer: number | undefined = this.preloadTimers.get(key);
    if (timer !== undefined) {
      clearTimeout(timer);
      this.preloadTimers.delete(key);
    }
  }

  fileOf(key: string): string | undefined {
    const season: number | undefined = this.preferredSeasons.get(key);
    if (season !== undefined) {
      const seasonFile: string | undefined = this.seasonFiles.get(`${key}|${season}`);
      if (seasonFile !== undefined) return seasonFile;
    }
    return this.files.get(key);
  }

  setPreferredSeason(key: string, season: number | undefined): void {
    if (!this.alive) return;
    if (season === undefined) {
      if (this.preferredSeasons.delete(key)) this.onChange(key);
      return;
    }
    const prev: number | undefined = this.preferredSeasons.get(key);
    this.preferredSeasons.set(key, season);
    const sk: string = `${key}|${season}`;
    if (this.seasonFiles.has(sk)) {
      if (prev !== season) this.onChange(key);
      return;
    }
    const match: PosterMatch | undefined = this.matches.get(key);
    if (match !== undefined && match.kind === 'tv' && matchSource(match) === 'tmdb') {
      void this.loadSeasonPoster(key, match, season);
    } else if (prev !== season) {
      this.onChange(key);
    }
  }

  private clearSeasonArt(key: string): void {
    const prefix: string = `${key}|`;
    Array.from(this.seasonFiles.keys()).forEach((k: string): void => {
      if (k.startsWith(prefix)) this.seasonFiles.delete(k);
    });
    Array.from(this.seasonAsked).forEach((k: string): void => {
      if (k.startsWith(prefix)) this.seasonAsked.delete(k);
    });
  }

  private async loadSeasonPoster(key: string, match: PosterMatch, season: number): Promise<void> {
    if (!this.alive || match.kind !== 'tv' || matchSource(match) !== 'tmdb') return;
    const sk: string = `${key}|${season}`;
    if (this.seasonAsked.has(sk)) return;
    this.seasonAsked.add(sk);
    const data: TmdbSeasonData | undefined = await this.client.seasonData(match.id, season);
    if (!this.alive || this.matches.get(key)?.id !== match.id) return;
    if (data?.posterPath === undefined) return;
    const file: string | undefined = await this.client.image(data.posterPath, 'w500');
    if (!this.alive || file === undefined || this.matches.get(key)?.id !== match.id) return;
    this.seasonFiles.set(sk, file);
    if (this.preferredSeasons.get(key) === season) this.onChange(key);
  }

  matchOf(key: string): PosterMatch | undefined {
    return this.matches.get(key);
  }

  /** TMDB's title in the current language, for matched cards; undefined until known. */
  titleOf(key: string): string | undefined {
    return matchTitle(this.matches.get(key), this.language);
  }

  /** TMDB release / first-air year for matched cards; undefined until known. */
  yearOf(key: string): number | undefined {
    const live: PosterMatch | undefined = this.matches.get(key);
    if (live?.year !== undefined) return live.year;
    const saved: StoredMatch | undefined = this.storedSnapshot?.get(key);
    return saved !== undefined && saved !== 'none' ? saved.year : undefined;
  }

  /** What a rematch dialog starts from. */
  parsedOfKey(key: string, fallback: ParsedTitle): ParsedTitle {
    return this.parsed.get(key) ?? fallback;
  }

  /** What a rematch dialog starts from. */
  parsedOf(key: string, name: string, isFolder: boolean): ParsedTitle {
    return this.parsedOfKey(key, parseMediaTitle(name, isFolder));
  }

  async lookup(key: string, name: string, isFolder: boolean): Promise<void> {
    await this.lookupParsed(key, parseMediaTitle(name, isFolder));
  }

  async lookupParsed(key: string, parsed: ParsedTitle): Promise<void> {
    if (this.asked.has(key)) return;
    this.asked.add(key);
    const stored: Map<string, StoredMatch> = await this.loaded;
    const misses: Map<string, number> = await this.loadedMisses;
    this.parsed.set(key, parsed);
    let found: StoredMatch | undefined = stored.get(key);
    if (found !== undefined && found !== 'none' && requiresExactPosterTitle(parsed.query) && found.titleChecked !== true) {
      found = undefined;
    }
    if (found === undefined) {
      const missedAt: number | undefined = misses.get(key);
      if (missedAt !== undefined && isMissFresh(missedAt, Date.now())) return; // searched in the last 24 h, found nothing
      this.pending += 1;
      let queued: QueueResult<TmdbMatchOutcome>;
      try {
        queued = await this.apiQueue.run(key, (): Promise<TmdbMatchOutcome> => this.client.matchWithStatus(parsed));
      } finally {
        this.pending -= 1;
      }
      if (queued.cancelled || queued.value === undefined) {
        this.asked.delete(key); // asked again when the card is next visible
        return;
      }
      const outcome: TmdbMatchOutcome = queued.value;
      if (!this.alive) return;
      if (outcome.networkFailed) {
        this.failed += 1;
        if (this.failed > 0 && this.pending === 0 && !this.reportedAllFailed) {
          this.reportedAllFailed = true;
          this.onAllFailed?.();
        }
        return;
      }
      this.succeeded += 1;
      found = outcome.match;
      if (found === undefined) {
        misses.set(key, Date.now());
        void this.store.setMiss(key);
        return;
      }
      if (requiresExactPosterTitle(parsed.query)) {
        found = {
          id: found.id,
          kind: found.kind,
          source: found.source,
          posterPath: found.posterPath,
          externalPosterUrl: found.externalPosterUrl,
          titleChecked: true,
          titles: found.titles,
          year: found.year,
          ambiguous: found.ambiguous,
          ambiguitySeen: found.ambiguitySeen
        };
      }
      stored.set(key, found);
      void this.store.set(key, found);
    } else if (found !== 'none') {
      this.succeeded += 1;
    }
    await this.show(key, found);
    if (found !== 'none' && matchSource(found) === 'tmdb' &&
      (needsTitle(found, this.language) || found.year === undefined)) {
      await this.fillTitle(key, found);
    }
  }

  /** One look-up by TMDB id for a record without a title in the current language (old record, or language switched). */
  private async fillTitle(key: string, match: PosterMatch): Promise<void> {
    if (this.yearFilling.has(key)) return;
    this.yearFilling.add(key);
    try {
      const queued: QueueResult<TmdbDetailInfo | undefined> = await this.apiQueue.run(key, (): Promise<TmdbDetailInfo | undefined> => this.client.detail(match.kind, match.id));
      const info: TmdbDetailInfo | undefined = queued.value;
      if (info === undefined || !this.alive) return;
      const withT: PosterMatch = withTitle(match, this.language, info.title);
      const next: PosterMatch = withT.year === undefined ? withYear(withT, info.year) : withT;
      const stored: Map<string, StoredMatch> = await this.loaded;
      if (next === match || stored.get(key) !== match) return; // nothing new, or rematched meanwhile
      stored.set(key, next);
      this.storedSnapshot = stored;
      void this.store.set(key, next);
      if (this.matches.has(key)) this.matches.set(key, next);
      if (this.alive) this.onChange(key);
    } finally {
      this.yearFilling.delete(key);
    }
  }

  /** Backfills missing release years for cached TMDB records (including off-screen cards) via apiQueue. */
  ensureYears(keys: ReadonlyArray<string>): void {
    if (!this.alive || keys.length === 0) return;
    void this.loaded.then((stored: Map<string, StoredMatch>): void => {
      if (!this.alive) return;
      for (const key of keys) {
        if (this.yearFilling.has(key)) continue;
        const candidate: StoredMatch | undefined = this.matches.get(key) ?? stored.get(key);
        if (candidate === undefined || candidate === 'none') continue;
        if (matchSource(candidate) !== 'tmdb' || candidate.year !== undefined) continue;
        void this.fillTitle(key, candidate);
      }
    });
  }

  /** Candidates for the rematch dialog; nothing is stored until the user picks one. */
  candidates(query: string, year: number | undefined): Promise<Array<TmdbCandidate>> {
    return this.client.candidates(query, year);
  }

  thumb(imagePath: string): Promise<string | undefined> {
    return this.client.image(imagePath, 'w154');
  }

  /** Stores the picked candidate (with its title in the current language) for `key` and every entry of this directory read as the same title. */
  async applyCandidate(key: string, candidate: TmdbCandidate): Promise<void> {
    if (!this.alive) return;
    const base: PosterMatch = candidate.year === undefined
      ? { id: candidate.id, kind: candidate.kind, posterPath: candidate.posterPath, titleChecked: true }
      : { id: candidate.id, kind: candidate.kind, posterPath: candidate.posterPath, year: candidate.year, titleChecked: true };
    const match: PosterMatch = withTitle(base, this.language, candidate.title);
    await this.apply(key, match);
  }

  async unmatch(key: string): Promise<void> {
    await this.apply(key, 'none');
  }

  private async apply(key: string, value: StoredMatch): Promise<void> {
    const matches: Map<string, StoredMatch> = await this.loaded;
    const old: ParsedTitle | undefined = this.parsed.get(key);
    const keys: Array<string> = [key];
    this.parsed.forEach((p: ParsedTitle, k: string): void => {
      if (k !== key && old !== undefined && parsedIdentity(p) === parsedIdentity(old)) keys.push(k);
    });
    for (const k of keys) {
      matches.set(k, value);
      void this.store.set(k, value);
      (await this.loadedMisses).delete(k);
      void this.store.clearMiss(k);
      this.asked.add(k);
      this.clearSeasonArt(k);
      await this.show(k, value);
    }
  }

  private async show(key: string, value: StoredMatch): Promise<void> {
    if (value === 'none') {
      this.files.delete(key);
      this.matches.delete(key);
      this.clearSeasonArt(key);
    } else {
      this.matches.set(key, value);
      if (matchTitle(value, this.language) !== undefined && this.alive) this.onChange(key); // the title does not wait for the poster
      const queued: QueueResult<string | undefined> = await this.imageQueue.run(key, (): Promise<string | undefined> => this.client.posterForMatch(value));
      if (queued.cancelled) {
        this.asked.delete(key); // the match is stored, so the next visit only repeats the download
        return;
      }
      const file: string | undefined = queued.value;
      if (file === undefined || !this.alive) return;
      this.files.set(key, file);
      const prefSeason: number | undefined = this.preferredSeasons.get(key);
      if (prefSeason !== undefined && value.kind === 'tv' && matchSource(value) === 'tmdb') {
        void this.loadSeasonPoster(key, value, prefSeason);
      }
      this.schedulePreload(key, value);
    }
    if (this.alive) this.onChange(key);
  }

  /** Silently warms 7-day detail, backdrop, and multi-source rating caches at concurrency 1 so detail pages open instantly. */
  private schedulePreload(key: string, match: PosterMatch): void {
    if (!this.alive) return;
    const src: PosterSource = matchSource(match);
    const cacheKey: string = `${src}_${match.kind}_${match.id}`;
    if (this.prefetchedIds.has(cacheKey) || this.preloadTimers.has(key)) return;
    const timer: number = setTimeout((): void => {
      this.preloadTimers.delete(key);
      if (!this.alive) return;
      void this.runPreload(key, match, src, cacheKey);
    }, PRELOAD_DEFER_MS);
    this.preloadTimers.set(key, timer);
  }

  private async runPreload(key: string, match: PosterMatch, src: PosterSource, cacheKey: string): Promise<void> {
    if (!this.alive || this.prefetchedIds.has(cacheKey)) return;
    this.prefetchedIds.add(cacheKey);
    const parsed: ParsedTitle | undefined = this.parsed.get(key);
    const res: QueueResult<void> = await this.prefetchQueue.run(key, async (): Promise<void> => {
      if (!this.alive) return;
      let info: TmdbDetailInfo | undefined = undefined;
      if (src === 'tmdb') {
        info = await this.client.detail(match.kind, match.id);
        if (!this.alive) return;
        if (info?.year !== undefined && match.year === undefined) {
          const stored: Map<string, StoredMatch> = await this.loaded;
          const cur: StoredMatch | undefined = stored.get(key);
          if (cur !== undefined && cur !== 'none' && cur.id === match.id && cur.kind === match.kind && cur.year === undefined) {
            const updated: PosterMatch = withYear(cur, info.year);
            stored.set(key, updated);
            void this.store.set(key, updated);
            this.matches.set(key, updated);
            if (this.alive) this.onChange(key);
          }
        }
        if (info?.backdropPath !== undefined) {
          await this.client.image(info.backdropPath, 'w1280');
          if (!this.alive) return;
        }
      }
      const titles: Array<string> = [];
      if (info?.originalTitle !== undefined && info.originalTitle.length > 0) titles.push(info.originalTitle);
      if (info?.title !== undefined && info.title.length > 0 && titles.indexOf(info.title) < 0) titles.push(info.title);
      const langTitle: string | undefined = match.titles?.[this.language];
      if (langTitle !== undefined && langTitle.length > 0 && titles.indexOf(langTitle) < 0) titles.push(langTitle);
      if (parsed !== undefined && parsed.query.length > 0 && titles.indexOf(parsed.query) < 0) titles.push(parsed.query);
      const input: RatingLookupInput = {
        cacheKey,
        kind: match.kind,
        source: src,
        id: match.id,
        titles,
        year: info?.year ?? parsed?.year,
        imdbId: info?.imdbId,
        isAnimation: info?.isAnimation ?? parsed?.hints?.isAnime,
        originCountries: info?.originCountries
      };
      await this.ratingService.loadRatings(input);
    });
    if (res.cancelled) {
      this.prefetchedIds.delete(cacheKey);
    }
  }
}

/** 2:3 poster card; falls back to the video thumbnail or the folder icon until (or unless) a poster arrives. */
@Component
export struct PosterTile {
  @Require @Prop groupId: string;
  @Prop title: string = '';
  @Prop posterFile: string | undefined = undefined;
  @Prop thumbPath: string | undefined = undefined;
  @Prop folder: boolean = false;
  @Prop episode: string | undefined = undefined;
  @State private tapping: boolean = false;
  onTap: () => void = () => {};
  onVisible: () => void = () => {};

  build() {
    Column({ space: Tokens.space2 }) {
      Stack({ alignContent: Alignment.BottomStart }) {
        if (this.posterFile !== undefined) {
          Image(fileUri.getUriFromPath(this.posterFile)).sourceSize({ width: 500, height: 750 })
            .draggable(false).interpolation(ImageInterpolation.High)
            .width('100%').height('100%').objectFit(ImageFit.Cover)
            // The shared image travels outside its parent Stack's clip during routing.
            .borderRadius(Tokens.radiusM).clip(true)
            .sharedTransition(`poster-${this.groupId}`, { duration: 360, curve: Curve.Friction })
        } else if (this.thumbPath !== undefined) {
          Image(fileUri.getUriFromPath(this.thumbPath)).sourceSize({ width: 640, height: 360 })
            .draggable(false).interpolation(ImageInterpolation.High)
            .width('100%').height('100%').objectFit(ImageFit.Cover)
        } else {
          Column() {
            SymbolGlyph(this.folder ? $r('sys.symbol.folder_fill') : $r('sys.symbol.video_fill'))
              .fontSize(this.folder ? 48 : 32).fontColor([this.folder ? Tokens.accent : Tokens.textSecondary])
          }.width('100%').height('100%').justifyContent(FlexAlign.Center)
        }
        if (this.episode !== undefined) {
          Text(this.episode)
            .fontSize(Tokens.fontCaption).fontColor(Color.White)
            .padding({ left: Tokens.space2, right: Tokens.space2, top: Tokens.space1, bottom: Tokens.space1 })
            .backgroundColor(Tokens.scrim).borderRadius(Tokens.radiusS)
            .margin(Tokens.space2).hitTestBehavior(HitTestMode.None)
        }
      }
      .width('100%')
      .aspectRatio(2 / 3)
      .backgroundColor(Tokens.surface)
      .borderRadius(Tokens.radiusM)
      .clip(true)
      Text(this.title)
        .fontSize(Tokens.fontBody).fontColor(Tokens.text)
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .accessibilityText(this.episode !== undefined ? `${this.title}，${this.episode}` : this.title)
    .scale({ x: this.tapping ? 0.97 : 1, y: this.tapping ? 0.97 : 1 })
    .animation({ curve: Motion.springQuick })
    .onTouch((e: TouchEvent): void => {
      if (e.type === TouchType.Down) this.tapping = true;
      else if (e.type === TouchType.Up || e.type === TouchType.Cancel) this.tapping = false;
    })
    .focusable(true)
    .hoverEffect(HoverEffect.Highlight)
    .onClick(() => this.onTap())
  }
}

/** Compact floating capsule shown once at the top of the poster wall when all TMDB requests fail. */
@Component
export struct PosterFailureCapsule {
  @Prop message: string = '无法连接 TMDB';
  onDismiss: () => void = () => {};

  build() {
    TouchLightButton({
      fixedHeight: Tokens.touchMin, horizontalPadding: Tokens.space3,
      a11yLabel: `${this.message}，关闭提示`, onTap: (): void => this.onDismiss()
    }) {
      Row({ space: Tokens.space2 }) {
        SymbolGlyph($r('sys.symbol.exclamationmark_circle')).fontSize(16).fontColor([Tokens.accent])
        Text(this.message).fontSize(Tokens.fontCaption).fontColor(Tokens.text)
        SymbolGlyph($r('sys.symbol.xmark')).fontSize(14).fontColor([Tokens.textSecondary])
      }
    }
  }
}
