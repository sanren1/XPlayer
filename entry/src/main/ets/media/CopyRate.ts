/** Pure transfer-rate helpers for the copy notification (Node-testable). */

export interface RateSample {
  readonly time: number; // ms
  readonly bytes: number;
}

export const RATE_WINDOW_MS: number = 3000;
export const RATE_MIN_SPAN_MS: number = 1000;

/** Keeps only samples inside the last window (the new one included). */
export function addSample(samples: Array<RateSample>, sample: RateSample): Array<RateSample> {
  return samples.filter((item: RateSample): boolean => sample.time - item.time <= RATE_WINDOW_MS).concat([sample]);
}

/** Bytes per second over the window; 0 (unknown) while the samples span less than one second. */
export function transferRate(samples: Array<RateSample>, now: number): number {
  const recent: Array<RateSample> = samples.filter((item: RateSample): boolean => now - item.time <= RATE_WINDOW_MS);
  if (recent.length < 2) return 0;
  const span: number = recent[recent.length - 1].time - recent[0].time;
  if (span < RATE_MIN_SPAN_MS) return 0;
  return Math.max(0, (recent[recent.length - 1].bytes - recent[0].bytes) * 1000 / span);
}

export function formatRate(bytesPerSecond: number): string {
  if (!(bytesPerSecond > 0)) return '';
  const mb: number = bytesPerSecond / (1024 * 1024);
  return mb >= 1 ? mb.toFixed(1) + ' MB/s' : Math.round(bytesPerSecond / 1024) + ' KB/s';
}

/** Feed byte counts as they arrive; samples closer than 500 ms are skipped. */
export class RateMeter {
  private samples: Array<RateSample> = [];

  push(now: number, bytes: number): string {
    const last: RateSample | undefined = this.samples[this.samples.length - 1];
    if (last === undefined || now - last.time >= 500) this.samples = addSample(this.samples, { time: now, bytes });
    return formatRate(transferRate(this.samples, now));
  }
}
