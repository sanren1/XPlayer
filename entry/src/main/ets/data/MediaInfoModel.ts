/** Pure media-info helpers (thumbnails, duration, size, HDR Vivid marker); Node-testable. */

export type MediaColorTag = 'HDR Vivid' | 'HDR10' | 'HLG' | 'Dolby Vision' | 'SDR';

export interface MediaFacts {
  readonly durationMs?: number;
  readonly sizeBytes?: number;
  readonly width?: number;
  readonly height?: number;
  readonly hdrVivid: boolean;
  readonly colorTag?: MediaColorTag;
  readonly thumbPath?: string;
}

export function resolveColorTag(facts: MediaFacts | undefined): string {
  return facts?.colorTag ?? (facts?.hdrVivid ? 'HDR Vivid' : '');
}

/** Status-dot colour for a format badge tag (text-only badge, no logos). */
export function badgeDotColor(tag: string): string {
  switch (tag.split(' · ')[0]) { // player tags read "range · gamut"
    case 'Dolby Vision': case 'Dolby Atmos': return '#E5E7EB';
    case 'HDR Vivid': return '#F43F5E';
    case 'HDR10': return '#60A5FA';
    case 'HDR10+': return '#22D3EE';
    case 'HLG': return '#34D399';
    case 'HDR': return '#A78BFA';
    default: return '#9CA3AF';
  }
}

/** Accept explicit Dolby Vision format markers from media metadata. */
export function hasDolbyVisionTag(value: string): boolean {
  return /\b(?:dolby[ -]?vision|dovi|dvhe|dvh1)\b/i.test(value);
}

export const THUMB_FRAME_RATIO: number = 0.25;

/** Target frame position in microseconds (~1/4 of duration) to avoid intro/blank frames. */
export function thumbFrameTimeUs(durationMs: number | undefined): number {
  if (durationMs === undefined || !Number.isFinite(durationMs) || durationMs <= 0) return 0;
  return Math.round(durationMs * THUMB_FRAME_RATIO * 1000);
}

/** Stable 16-hex file name for a video's cache entries: two seeded 32-bit FNV-1a rounds over `v4|uri|mtime|size`. */
export function cacheKey(uri: string, mtimeMs: number, sizeBytes: number): string {
  const text: string = `v4|${uri}|${mtimeMs}|${sizeBytes}`;
  let out: string = '';
  for (const seed of [0x811c9dc5, 0x2f1b3a47]) {
    let h: number = seed;
    for (let i = 0; i < text.length; i++) {
      h ^= text.charCodeAt(i);
      h = Math.imul(h, 0x01000193);
    }
    out += (h >>> 0).toString(16).padStart(8, '0');
  }
  return out;
}

export function formatSize(bytes: number): string {
  if (bytes < 1024) return `${bytes} B`;
  const units: Array<string> = ['KB', 'MB', 'GB'];
  let v: number = bytes / 1024;
  let u: number = 0;
  // round first so 1048575 steps up to "1 MB" instead of "1024 KB"
  while (Math.round(v * 10) / 10 >= 1024 && u < units.length - 1) {
    v /= 1024;
    u++;
  }
  return `${v.toFixed(1).replace(/\.0$/, '')} ${units[u]}`;
}

export function formatDuration(ms: number): string {
  const total: number = Math.floor(ms / 1000);
  const h: number = Math.floor(total / 3600);
  const m: number = Math.floor(total / 60) % 60;
  const s: string = (total % 60).toString().padStart(2, '0');
  return h > 0 ? `${h}:${m.toString().padStart(2, '0')}:${s}` : `${m}:${s}`;
}

/** Work list for background probing; a key is queued at most once and never again after done/failed. */
export class ProbeQueue {
  private pending: Array<string> = [];
  private finished: Set<string> = new Set<string>();

  push(key: string): boolean {
    if (this.finished.has(key) || this.pending.includes(key)) return false;
    this.pending.push(key);
    return true;
  }

  next(): string | undefined {
    return this.pending.shift();
  }

  markDone(key: string): void {
    this.finished.add(key);
  }

  markFailed(key: string): void {
    this.finished.add(key);
  }

  /** New folder: drop pending work, keep done/failed. */
  reset(): void {
    this.pending = [];
  }
}

/** Concurrency bookkeeping for the probe driver: token, running count and who starts next. Pure, so it is testable. */
export class ProbeScheduler {
  private readonly queue: ProbeQueue = new ProbeQueue();
  private token: number = -1;
  private active: number = 0;

  /** Start a folder: drop pending work and make every earlier result stale. */
  begin(token: number): void {
    this.queue.reset();
    this.token = token;
  }

  reset(): void {
    this.begin(-1);
  }

  currentToken(): number {
    return this.token;
  }

  push(key: string): boolean {
    return this.queue.push(key);
  }

  /** Keys to start now so that at most `max` run at once (stale runs still count). */
  take(max: number): Array<string> {
    const out: Array<string> = [];
    while (this.active < max) {
      const key: string | undefined = this.queue.next();
      if (key === undefined) break;
      this.active += 1;
      out.push(key);
    }
    return out;
  }

  /** A run ended; returns true when it still belongs to the current folder. */
  finish(key: string, token: number, ok: boolean): boolean {
    this.active -= 1;
    if (token !== this.token) return false;
    if (ok) this.queue.markDone(key);
    else this.queue.markFailed(key);
    return true;
  }

  markDone(key: string): void {
    this.queue.markDone(key);
  }
}

/** Opaque 16-hex file name for a media id's continue-watching frame; never contains the id. */
export function continueFrameKey(mediaId: string): string {
  return cacheKey(`continue|${mediaId}`, 0, 0);
}

export function continueFrameTimeUs(positionMs: number): number {
  return Number.isFinite(positionMs) && positionMs > 0 ? Math.round(positionMs * 1000) : 0;
}
