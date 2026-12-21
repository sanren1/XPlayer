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

export function formatEta(remainingBytes: number, bytesPerSecond: number): string {
  if (!(remainingBytes > 0) || !(bytesPerSecond > 0)) return '';
  const seconds: number = Math.ceil(remainingBytes / bytesPerSecond);
  if (!Number.isFinite(seconds) || seconds <= 0 || seconds > 99 * 3600) return '';
  if (seconds < 60) return `剩余 ${seconds} 秒`;
  if (seconds < 3600) {
    const m: number = Math.floor(seconds / 60);
    const s: number = seconds % 60;
    return s > 0 ? `剩余 ${m} 分 ${s} 秒` : `剩余 ${m} 分`;
  }
  const h: number = Math.floor(seconds / 3600);
  const m: number = Math.floor((seconds % 3600) / 60);
  return m > 0 ? `剩余 ${h} 小时 ${m} 分` : `剩余 ${h} 小时`;
}

/** Feed byte counts as they arrive; samples closer than 500 ms are skipped. */
export class RateMeter {
  private samples: Array<RateSample> = [];
  private currentBps: number = 0;

  rateBps(now: number, bytes: number): number {
    const last: RateSample | undefined = this.samples[this.samples.length - 1];
    if (last === undefined || now - last.time >= 500) this.samples = addSample(this.samples, { time: now, bytes });
    this.currentBps = transferRate(this.samples, now);
    return this.currentBps;
  }

  lastBps(): number {
    return this.currentBps;
  }

  push(now: number, bytes: number): string {
    this.currentBps = this.rateBps(now, bytes);
    return formatRate(this.currentBps);
  }
}
