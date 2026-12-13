/** Bounded request queue for poster look-ups. Keys are matchKey hashes; nothing here is ever logged. */

export const POSTER_QUEUE_CONCURRENCY: number = 4;
/** Entries beyond this are dropped oldest-first: they were queued for cards that have long scrolled away. */
export const POSTER_QUEUE_MAX_WAITING: number = 48;

export interface QueueResult<T> {
  readonly cancelled: boolean;
  readonly value: T | undefined;
}

interface Waiting {
  readonly key: string;
  readonly start: () => void;
  readonly drop: () => void;
}

export class RequestQueue {
  private readonly max: number;
  private active: number = 0;
  private waiting: Array<Waiting> = [];
  private peak: number = 0;

  constructor(max: number) {
    this.max = max;
  }

  get waitingCount(): number {
    return this.waiting.length;
  }

  /** Longest waiting line seen so far. */
  get peakWaiting(): number {
    return this.peak;
  }

  /** Resolves `cancelled` when the task was taken off the line before it started. A running task is never cancelled. */
  run<T>(key: string, task: () => Promise<T>): Promise<QueueResult<T>> {
    return new Promise<QueueResult<T>>((resolve: (r: QueueResult<T>) => void, reject: (e: Object) => void): void => {
      this.waiting.push({
        key,
        start: (): void => {
          this.active += 1;
          task().then((value: T): void => resolve({ cancelled: false, value }), (e: Object): void => reject(e))
            .finally((): void => {
              this.active -= 1;
              this.pump();
            });
        },
        drop: (): void => resolve({ cancelled: true, value: undefined })
      });
      this.peak = Math.max(this.peak, this.waiting.length);
      if (this.waiting.length > POSTER_QUEUE_MAX_WAITING) this.waiting.shift()?.drop();
      this.pump();
    });
  }

  /** Takes every not-yet-started task of `key` off the line. */
  cancel(key: string): void {
    const gone: Array<Waiting> = this.waiting.filter((w: Waiting): boolean => w.key === key);
    if (gone.length === 0) return;
    this.waiting = this.waiting.filter((w: Waiting): boolean => w.key !== key);
    gone.forEach((w: Waiting): void => w.drop());
  }

  clear(): void {
    const gone: Array<Waiting> = this.waiting;
    this.waiting = [];
    gone.forEach((w: Waiting): void => w.drop());
  }

  private pump(): void {
    while (this.active < this.max) {
      const next: Waiting | undefined = this.waiting.shift();
      if (next === undefined) return;
      next.start();
    }
  }
}
