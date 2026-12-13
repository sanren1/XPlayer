import { taskpool } from '@kit.ArkTS';
import { FolderView } from './FolderBrowseModel';
import { aggregatePosterWall, PosterGroup } from './PosterAggregateModel';
import { recordPosterMetric } from './PosterMetrics';

/** Below this many entries the worker round trip costs more than the grouping. */
const SYNC_LIMIT: number = 30;
/** One scan batch above this many entries: groupings are spaced out so the UI thread is not flooded with results. */
const BATCH_THRESHOLD: number = 500;
const MIN_LARGE_GAP_MS: number = 250;

export interface AggregateJob {
  readonly kind: 'local' | 'server';
  readonly root: string;
  readonly path: string;
  readonly view: FolderView;
  readonly children: ReadonlyMap<string, FolderView>;
}

interface AggregateOutput {
  readonly groups: Array<PosterGroup>;
  readonly ms: number;
}

/** Runs in a worker: arguments and result are plain data (no Map, no class instances). */
@Concurrent
function aggregateInWorker(kind: 'local' | 'server', root: string, path: string, view: FolderView,
  childPaths: Array<string>, childViews: Array<FolderView>): AggregateOutput {
  const start: number = Date.now();
  const children: Map<string, FolderView> = new Map<string, FolderView>();
  for (let i: number = 0; i < childPaths.length; i++) children.set(childPaths[i], childViews[i]);
  const groups: Array<PosterGroup> = aggregatePosterWall(kind, root, path, view, children);
  return { groups, ms: Date.now() - start };
}

function entryCount(job: AggregateJob): number {
  let total: number = job.view.folders.length + job.view.videos.length;
  job.children.forEach((v: FolderView): void => { total += v.folders.length + v.videos.length; });
  return total;
}

/** Poster-wall grouping off the UI thread. One job runs at a time; a newer request replaces a waiting one. */
export class PosterAggregator {
  private token: number = 0;
  private running: boolean = false;
  private waiting: AggregateJob | undefined = undefined;
  private done: (groups: Array<PosterGroup>) => void = () => {};
  private lastStart: number = 0;
  private timer: number = -1;

  submit(job: AggregateJob, done: (groups: Array<PosterGroup>) => void): void {
    this.token += 1; // an older result still in flight is dropped
    this.waiting = job;
    this.done = done;
    this.pump();
  }

  cancel(): void {
    this.token += 1;
    this.waiting = undefined;
    clearTimeout(this.timer);
    this.timer = -1;
  }

  private pump(): void {
    const job: AggregateJob | undefined = this.waiting;
    if (job === undefined || this.running || this.timer >= 0) return;
    const size: number = entryCount(job);
    if (size < SYNC_LIMIT) {
      this.waiting = undefined;
      const start: number = Date.now();
      const groups: Array<PosterGroup> = aggregatePosterWall(job.kind, job.root, job.path, job.view, job.children);
      recordPosterMetric('POSTER_AGGREGATION', Date.now() - start, groups.length);
      this.done(groups);
      return;
    }
    const wait: number = size > BATCH_THRESHOLD ? this.lastStart + MIN_LARGE_GAP_MS - Date.now() : 0;
    if (wait > 0) {
      this.timer = setTimeout((): void => {
        this.timer = -1;
        this.pump();
      }, wait);
      return;
    }
    this.waiting = undefined;
    this.lastStart = Date.now();
    this.running = true;
    const mine: number = this.token;
    const done: (groups: Array<PosterGroup>) => void = this.done;
    const childPaths: Array<string> = [];
    const childViews: Array<FolderView> = [];
    job.children.forEach((v: FolderView, p: string): void => { childPaths.push(p); childViews.push(v); });
    const run: Promise<Object> = taskpool.execute(
      new taskpool.Task(aggregateInWorker, job.kind, job.root, job.path, job.view, childPaths, childViews));
    run.then((result: Object): void => {
      const out: AggregateOutput = result as AggregateOutput;
      if (mine === this.token) {
        recordPosterMetric('POSTER_AGG_WORKER', out.ms, out.groups.length);
        done(out.groups);
      }
    }).catch((_: Object): void => {
      if (mine !== this.token) return;
      // shortcut: a failed worker falls back to the UI thread, whatever the size; upgrade if the worker proves unreliable.
      done(aggregatePosterWall(job.kind, job.root, job.path, job.view, job.children));
    }).finally((): void => {
      this.running = false;
      this.pump();
    });
  }
}
