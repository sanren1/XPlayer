import { PlaybackHistoryRecord } from '../../data/PlaybackHistoryModel';
import { MediaFacts, ProbeScheduler } from '../../data/MediaInfoModel';
import { SavedLocalFolder } from '../../data/LocalFolderModel';
import { directVideoCount } from '../../media/FolderBrowseModel';
import { FolderPathListing, LocalFolderRepository } from '../../media/LocalFolderRepository';
import { MediaInfoProbe } from '../../media/MediaInfoProbe';

const MAX_PROBES: number = 2;
const CACHE_BATCH: number = 8;
const MAX_FACTS_CACHE: number = 500;
const MAX_CONTINUE_THUMBS: number = 12;

/** Fills `facts` for the videos of the current folder: cache first, then at most MAX_PROBES probes at a time. */
export class MediaInfoLoader {
  readonly facts: Map<string, MediaFacts> = new Map<string, MediaFacts>();
  /** Continue-watching frame (at the saved position) per uri; preferred over the folder thumbnail. */
  readonly frames: Map<string, string> = new Map<string, string>();
  private readonly onUpdate: (uri: string) => void;
  private readonly onBatchFlush: (() => void) | undefined;
  private readonly sched: ProbeScheduler = new ProbeScheduler();
  private probe: MediaInfoProbe | undefined = undefined;
  private gen: number = 0;
  private flushScheduled: boolean = false;

  constructor(onUpdate: (uri: string) => void, onBatchFlush?: () => void) {
    this.onUpdate = onUpdate;
    this.onBatchFlush = onBatchFlush;
  }

  private scheduleFlush(): void {
    if (this.onBatchFlush === undefined || this.flushScheduled) return;
    this.flushScheduled = true;
    const myGen: number = this.gen;
    void Promise.resolve().then((): void => {
      this.flushScheduled = false;
      if (myGen === this.gen) this.onBatchFlush?.();
    });
  }

  private putFact(uri: string, facts: MediaFacts): void {
    this.facts.delete(uri);
    this.facts.set(uri, facts);
    if (this.facts.size > MAX_FACTS_CACHE) {
      const oldest: string | undefined = this.facts.keys().next().value;
      if (oldest !== undefined) this.facts.delete(oldest);
    }
  }

  open(cacheDir: string): void {
    this.probe = new MediaInfoProbe(cacheDir);
  }

  /** `uris` in display order; results for a superseded `token` are dropped. */
  async start(uris: ReadonlyArray<string>, token: number): Promise<void> {
    const probe: MediaInfoProbe | undefined = this.probe;
    this.sched.begin(token);
    if (probe === undefined) return;
    const todo: Array<string> = uris.filter((u: string): boolean => !this.facts.has(u));
    for (let i: number = 0; i < todo.length; i += CACHE_BATCH) {
      if (token !== this.sched.currentToken()) return;
      const slice: Array<string> = todo.slice(i, i + CACHE_BATCH);
      const hits: Array<MediaFacts | undefined> = await Promise.all(
        slice.map((u: string): Promise<MediaFacts | undefined> => probe.cached(u)));
      if (token !== this.sched.currentToken()) return;
      for (let j: number = 0; j < slice.length; j++) {
        const hit: MediaFacts | undefined = hits[j];
        if (hit !== undefined) this.done(slice[j], hit);
      }
    }
    for (const uri of todo) {
      if (!this.facts.has(uri)) this.sched.push(uri);
    }
    this.pump(probe);
  }

  async withContinueThumbnails(records: ReadonlyArray<PlaybackHistoryRecord>, isCurrent: () => boolean,
    onUpdate: () => void): Promise<void> {
    const probe: MediaInfoProbe | undefined = this.probe;
    if (probe === undefined) return;
    const active: Array<PlaybackHistoryRecord> = records.filter((r: PlaybackHistoryRecord): boolean => !r.completed).slice(0, MAX_CONTINUE_THUMBS);
    let flushQueued: boolean = false;
    let dirty: boolean = false;
    const flush = (): void => {
      if (!dirty) return;
      dirty = false;
      if (isCurrent()) onUpdate();
    };
    const scheduleUpdate = (): void => {
      dirty = true;
      if (flushQueued) return;
      flushQueued = true;
      void Promise.resolve().then((): void => {
        flushQueued = false;
        flush();
      });
    };
    try {
      await Promise.all(active.map(async (record: PlaybackHistoryRecord): Promise<void> => {
        const uri: string = record.uri;
        const frame: string | undefined = await probe.continueFrame(record.mediaId);
        if (!isCurrent()) return;
        if (frame !== undefined) this.frames.set(uri, frame);
        else this.frames.delete(uri);
        if (this.facts.has(uri)) {
          scheduleUpdate();
          return;
        }
        const facts: MediaFacts | undefined = await probe.cached(uri);
        if (!isCurrent()) return;
        if (facts !== undefined) this.putFact(uri, facts);
        scheduleUpdate();
      }));
    } finally {
      flush();
    }
  }

  reset(): void {
    this.gen += 1;
    this.flushScheduled = false;
    this.sched.reset();
  }

  /** The thumbnail files are gone: forget what points at them and start from an empty cache index. */
  invalidate(cacheDir: string): void {
    this.gen += 1;
    this.flushScheduled = false;
    this.sched.reset();
    this.facts.clear();
    this.frames.clear();
    this.open(cacheDir);
  }

  private done(uri: string, facts: MediaFacts): void {
    this.sched.markDone(uri);
    this.putFact(uri, facts);
    this.onUpdate(uri);
    this.scheduleFlush();
  }

  private pump(probe: MediaInfoProbe): void {
    if (this.probe !== probe) return;
    const token: number = this.sched.currentToken();
    const myGen: number = this.gen;
    for (const uri of this.sched.take(MAX_PROBES)) void this.run(probe, uri, token, myGen);
  }

  private async run(probe: MediaInfoProbe, uri: string, token: number, myGen: number): Promise<void> {
    const facts: MediaFacts | undefined = await probe.probe(uri);
    if (myGen === this.gen && this.sched.finish(uri, token, facts !== undefined) && facts !== undefined) {
      this.putFact(uri, facts);
      this.onUpdate(uri);
      this.scheduleFlush();
    }
    if (myGen === this.gen) this.pump(probe);
  }
}

/** Sidebar video counts: one listing per ready folder, in order; a folder that fails to list gets no count. */
export class FolderCounter {
  private readonly repo: LocalFolderRepository;
  private readonly onCounts: (counts: Map<string, number>) => void;
  private key: string = '';

  constructor(repo: LocalFolderRepository, onCounts: (counts: Map<string, number>) => void) {
    this.repo = repo;
    this.onCounts = onCounts;
  }

  /** No-op unless the set of ready folders changed. */
  async refresh(folders: ReadonlyArray<SavedLocalFolder>): Promise<void> {
    const ready: Array<SavedLocalFolder> = folders.filter((f: SavedLocalFolder): boolean => f.status !== 'authorization-lost');
    const key: string = ready.map((f: SavedLocalFolder): string => f.uri).join('|');
    if (key === this.key) return;
    this.key = key;
    const counts: Map<string, number> = new Map<string, number>();
    for (const folder of ready) {
      const listing: FolderPathListing = await this.repo.listVideoPaths(folder);
      if (key !== this.key) return;
      if (listing.status === 'available' || listing.status === 'empty') counts.set(folder.uri, directVideoCount(listing.relativePaths, ''));
    }
    this.onCounts(counts);
  }
}
