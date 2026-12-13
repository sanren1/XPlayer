import { fileIo as fs } from '@kit.CoreFileKit';
import { media } from '@kit.MediaKit';
import { image } from '@kit.ImageKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { recordDiagnostic } from '../diagnostics/DiagnosticLog';
import { MediaFacts, cacheKey, continueFrameKey, continueFrameTimeUs, hasDolbyVisionTag, thumbFrameTimeUs } from '../data/MediaInfoModel';

const THUMB_WIDTH: number = 640;
const THUMB_HEIGHT: number = 360;
const JPEG_QUALITY: number = 85;
const PROBE_TIMEOUT_MS: number = 10000;

function report(error: Object): void {
  recordDiagnostic({ level: 'warn', category: 'fd', eventCode: 'MEDIA_PROBE_FAILED', state: 'error', platformCode: (error as BusinessError).code });
}

async function writeFileAsync(path: string, data: ArrayBuffer | string): Promise<void> {
  const f: fs.File = await fs.open(path, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
  try {
    await fs.write(f.fd, data);
  } finally {
    try {
      await fs.close(f);
    } catch (_) {
      // best effort
    }
  }
}

function withTimeout<T>(work: Promise<T>, ms: number, onLateResult?: (value: T) => void): Promise<T> {
  return new Promise<T>((resolve: (v: T) => void, reject: (e: Error) => void): void => {
    let timedOut: boolean = false;
    const timer: number = setTimeout((): void => {
      timedOut = true;
      reject(new Error('MEDIA_PROBE_TIMEOUT'));
    }, ms);
    work.then((value: T): void => {
      clearTimeout(timer);
      if (timedOut) {
        onLateResult?.(value);
        return;
      }
      resolve(value);
    }, (error: Object): void => {
      clearTimeout(timer);
      reject(error instanceof Error ? error : new Error('MEDIA_PROBE_FAILED'));
    });
  });
}

/** Decodes one scaled frame at `atUs` into `jpgPath`; the caller owns `fd` and must keep it open. */
async function writeFrameJpeg(fd: number, length: number, atUs: number, jpgPath: string): Promise<void> {
  let generator: media.AVImageGenerator | undefined = undefined;
  let pixels: image.PixelMap | undefined = undefined;
  try {
    generator = await media.createAVImageGenerator();
    generator.fdSrc = { fd, offset: 0, length };
    pixels = await withTimeout(
      generator.fetchFrameByTime(atUs, media.AVImageQueryOptions.AV_IMAGE_QUERY_CLOSEST_SYNC,
        { width: THUMB_WIDTH, height: THUMB_HEIGHT }),
      PROBE_TIMEOUT_MS, (latePixels: image.PixelMap): void => {
        void latePixels.release().catch((error: Object): void => report(error));
      }
    );
    const packer: image.ImagePacker = image.createImagePacker();
    let jpeg: ArrayBuffer;
    try {
      jpeg = await packer.packToData(pixels, { format: 'image/jpeg', quality: JPEG_QUALITY });
    } finally {
      await packer.release();
    }
    await writeFileAsync(jpgPath, jpeg);
  } finally {
    if (generator !== undefined) {
      try { await generator.release(); } catch (_) { /* best effort */ }
    }
    if (pixels !== undefined) {
      try { await pixels.release(); } catch (_) { /* best effort */ }
    }
  }
}

// In-flight captures by frame key, so a reader on the home page waits for the frame instead of missing it.
const pendingFrames: Map<string, Promise<string | undefined>> = new Map<string, Promise<string | undefined>>();

/** Frame files of one key are named `<key>-<seconds>.jpg`; the seconds make a new frame a new image URI. */
async function listFrames(dir: string, key: string): Promise<Array<string>> {
  if (!(await fs.access(dir))) return [];
  return (await fs.listFile(dir)).filter((name: string): boolean => name.startsWith(`${key}-`));
}

/** Deletes the continue-watching frame of `mediaId`, or all of them without it; silent, only touches our cache. */
export async function removeContinueFrames(cacheDir: string, mediaId?: string): Promise<void> {
  try {
    const dir: string = `${cacheDir}/continue`;
    if (mediaId === undefined) {
      if (await fs.access(dir)) await fs.rmdir(dir);
      return;
    }
    for (const name of await listFrames(dir, continueFrameKey(mediaId))) await fs.unlink(`${dir}/${name}`);
  } catch (_) {
    // already gone
  }
}

/** Deletes every cached thumbnail and its facts file; silent, only touches our cache. */
export async function clearThumbnailCache(cacheDir: string): Promise<void> {
  try {
    const dir: string = `${cacheDir}/thumbs`;
    if (await fs.access(dir)) await fs.rmdir(dir);
  } catch (_) {
    // already gone
  }
}

/** Reads duration / HDR Vivid and a small cached thumbnail through read-only fds; never copies the video. */
export class MediaInfoProbe {
  private readonly dir: string;
  private readonly continueDir: string;
  private dirReady: boolean = false;
  private dirEntries: Set<string> | undefined = undefined;
  private dirScanPromise: Promise<Set<string>> | undefined = undefined;

  constructor(cacheDir: string) {
    this.dir = `${cacheDir}/thumbs`;
    this.continueDir = `${cacheDir}/continue`;
  }

  private async ensureDir(): Promise<void> {
    if (this.dirReady) return;
    try {
      if (!(await fs.access(this.dir))) await fs.mkdir(this.dir);
      this.dirReady = true;
    } catch (_) {
      // directory may already exist from a concurrent call
      this.dirReady = true;
    }
  }

  private async loadDirEntries(): Promise<Set<string>> {
    if (this.dirEntries !== undefined) return this.dirEntries;
    if (this.dirScanPromise !== undefined) return this.dirScanPromise;
    this.dirScanPromise = (async (): Promise<Set<string>> => {
      const entries: Set<string> = new Set<string>();
      try {
        if (await fs.access(this.dir)) {
          this.dirReady = true;
          const names: Array<string> = await fs.listFile(this.dir);
          for (const name of names) entries.add(name);
        }
      } catch (_) {
        // empty cache dir or unavailable; misses will fall through to probe
      }
      this.dirEntries = entries;
      this.dirScanPromise = undefined;
      return entries;
    })();
    return this.dirScanPromise;
  }

  /** Async cache lookup (stat + in-memory index + json read); never decodes a frame and re-probes if jpg was purged. */
  async cached(uri: string): Promise<MediaFacts | undefined> {
    let file: fs.File | undefined = undefined;
    try {
      const entries: Set<string> = await this.loadDirEntries();
      if (entries.size === 0) return undefined;
      file = await fs.open(uri, fs.OpenMode.READ_ONLY);
      const st: fs.Stat = await fs.stat(file.fd);
      const key: string = cacheKey(uri, st.mtime, st.size);
      const jsonName: string = `${key}.json`;
      const jpgName: string = `${key}.jpg`;
      if (!entries.has(jsonName) || !entries.has(jpgName)) return undefined;
      const base: string = `${this.dir}/${key}`;
      if (!(await fs.access(`${base}.jpg`))) {
        entries.delete(jpgName);
        return undefined;
      }
      const saved: MediaFacts = JSON.parse(await fs.readText(`${base}.json`)) as MediaFacts;
      return { durationMs: saved.durationMs, sizeBytes: saved.sizeBytes, hdrVivid: saved.hdrVivid, colorTag: saved.colorTag, thumbPath: `${base}.jpg` };
    } catch (_) {
      return undefined;
    } finally {
      if (file !== undefined) {
        try {
          await fs.close(file);
        } catch (_) {
          // read-only fd; nothing to recover
        }
      }
    }
  }

  /** Path of the saved continue-watching frame for `mediaId`; waits for a capture still in flight. */
  async continueFrame(mediaId: string): Promise<string | undefined> {
    try {
      const key: string = continueFrameKey(mediaId);
      const inFlight: Promise<string | undefined> | undefined = pendingFrames.get(key);
      if (inFlight !== undefined) await inFlight;
      const names: Array<string> = await listFrames(this.continueDir, key);
      return names.length > 0 ? `${this.continueDir}/${names[names.length - 1]}` : undefined;
    } catch (_) {
      return undefined;
    }
  }

  /** Writes the frame at `positionMs` to cacheDir/continue/<key>-<seconds>.jpg and drops older frames of that key. */
  captureFrameAt(uri: string, positionMs: number, key: string): Promise<string | undefined> {
    const work: Promise<string | undefined> = this.writeContinueFrame(uri, positionMs, key);
    pendingFrames.set(key, work);
    return work.finally((): void => {
      if (pendingFrames.get(key) === work) pendingFrames.delete(key);
    });
  }

  private async writeContinueFrame(uri: string, positionMs: number, key: string): Promise<string | undefined> {
    let file: fs.File | undefined = undefined;
    try {
      file = await fs.open(uri, fs.OpenMode.READ_ONLY);
      const st: fs.Stat = await fs.stat(file.fd);
      if (st.size <= 0) return undefined;
      try {
        if (!(await fs.access(this.continueDir))) await fs.mkdir(this.continueDir);
      } catch (_) {
        // may already exist
      }
      const name: string = `${key}-${Math.floor(positionMs / 1000)}.jpg`;
      await writeFrameJpeg(file.fd, st.size, continueFrameTimeUs(positionMs), `${this.continueDir}/${name}`);
      try {
        for (const old of await listFrames(this.continueDir, key)) {
          if (old !== name) await fs.unlink(`${this.continueDir}/${old}`);
        }
      } catch (_) {
        // stale frame left behind; the next capture cleans it
      }
      return `${this.continueDir}/${name}`;
    } catch (error) {
      report(error as Object);
      return undefined;
    } finally {
      if (file !== undefined) {
        try { fs.closeSync(file); } catch (_) { /* best effort */ }
      }
    }
  }

  async probe(uri: string): Promise<MediaFacts | undefined> {
    let metaFile: fs.File | undefined = undefined;
    let frameFile: fs.File | undefined = undefined;
    let extractor: media.AVMetadataExtractor | undefined = undefined;
    try {
      metaFile = await fs.open(uri, fs.OpenMode.READ_ONLY);
      const st: fs.Stat = await fs.stat(metaFile.fd);
      if (st.size <= 0) return undefined;
      const key: string = cacheKey(uri, st.mtime, st.size);
      const base: string = `${this.dir}/${key}`;
      await this.ensureDir();

      extractor = await media.createAVMetadataExtractor();
      extractor.fdSrc = { fd: metaFile.fd, offset: 0, length: st.size };
      const meta: media.AVMetadata = await withTimeout(extractor.fetchMetadata(), PROBE_TIMEOUT_MS);
      const parsed: number = Number(meta.duration);
      const durationMs: number | undefined = Number.isFinite(parsed) && parsed > 0 ? parsed : undefined;
      const hdrVivid: boolean = meta.hdrType === media.HdrType.AV_HDR_TYPE_VIVID;

      // Release extractor and its fd before allocating the frame generator.
      try { await extractor.release(); } catch (_) { /* best effort */ }
      extractor = undefined;
      try { fs.closeSync(metaFile); } catch (_) { /* best effort */ }
      metaFile = undefined;

      // second fd: a handle must not be shared between extractor and generator
      frameFile = await fs.open(uri, fs.OpenMode.READ_ONLY);
      await writeFrameJpeg(frameFile.fd, st.size, thumbFrameTimeUs(durationMs), `${base}.jpg`);
      const facts: MediaFacts = { durationMs, sizeBytes: st.size, hdrVivid,
        colorTag: hasDolbyVisionTag(meta.mimeType ?? '') ? 'Dolby Vision' : hdrVivid ? 'HDR Vivid' : undefined };
      await writeFileAsync(`${base}.json`, JSON.stringify(facts));
      if (this.dirEntries !== undefined) {
        this.dirEntries.add(`${key}.jpg`);
        this.dirEntries.add(`${key}.json`);
      }
      return { durationMs, sizeBytes: st.size, hdrVivid, colorTag: facts.colorTag, thumbPath: `${base}.jpg` };
    } catch (error) {
      report(error as Object);
      return undefined;
    } finally {
      if (extractor !== undefined) {
        try { await extractor.release(); } catch (_) { /* best effort */ }
      }
      for (const f of [metaFile, frameFile]) {
        if (f !== undefined) {
          try { fs.closeSync(f); } catch (_) { /* best effort */ }
        }
      }
    }
  }
}
