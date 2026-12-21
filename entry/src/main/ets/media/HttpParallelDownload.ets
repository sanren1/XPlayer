import http from '@ohos.net.http';
import { fileIo as fs } from '@kit.CoreFileKit';
import { BusinessError } from '@kit.BasicServicesKit';

export const HTTP_PARALLEL_MIN_BYTES: number = 16 * 1024 * 1024;
const RANGE_CHUNK_BYTES: number = 8 * 1024 * 1024;
const WRITE_BUFFER_BYTES: number = 1024 * 1024;
const DEFAULT_CONCURRENCY: number = 4;

export interface HttpParallelDownloadParams {
  readonly url: string;
  readonly fd: number;
  readonly expectedSize: number;
  readonly createOptions: (rangeHeader?: string) => http.HttpRequestOptions;
  readonly onProgress?: (deltaBytes: number) => void;
  readonly isCancelled?: () => boolean;
  readonly onStatusError: (status: number) => Error;
  readonly onTransportError: (code: number) => Error;
  readonly onStatusSuccess?: (status: number) => void;
  readonly concurrency?: number;
}

interface SegmentResult {
  readonly status: number;
  readonly bytesWritten: number;
}

/**
 * Downloads an HTTP resource into an already-open local fd using parallel Range requests.
 * Probes the first 8 MB segment first: if the server replies 200 (ignoring Range),
 * the full stream is written directly from offset 0 without issuing extra requests.
 */
export async function downloadHttpParallelToFd(params: HttpParallelDownloadParams): Promise<number> {
  if (params.isCancelled?.() === true) {
    throw new Error('NETWORK_CANCELLED');
  }
  const totalSize: number = Math.floor(params.expectedSize);
  const concurrency: number = params.concurrency !== undefined && Number.isFinite(params.concurrency) && params.concurrency > 0
    ? Math.floor(params.concurrency)
    : DEFAULT_CONCURRENCY;

  const activeTasks: Set<http.HttpRequest> = new Set<http.HttpRequest>();
  let aborted: boolean = false;
  let cancelled: boolean = false;
  let firstError: Error | undefined = undefined;
  let writtenTotal: number = 0;

  const abortAll = (err?: Error, isCancel: boolean = false): void => {
    if (isCancel) {
      cancelled = true;
    }
    if (err !== undefined && firstError === undefined) {
      firstError = err;
    }
    aborted = true;
    activeTasks.forEach((task: http.HttpRequest): void => {
      try {
        task.destroy();
      } catch (_) {
        // Ignore teardown errors while aborting sibling requests.
      }
    });
  };

  const downloadSegment = async (start: number, end: number, allowFullResponse: boolean): Promise<SegmentResult> => {
    const task: http.HttpRequest = http.createHttp();
    activeTasks.add(task);
    const expectedLength: number = end - start + 1;
    let segmentEnqueued: number = 0;
    let segmentWritten: number = 0;
    let writeOffset: number = start;
    let writeQueue: Promise<void> = Promise.resolve();
    let segmentWriteError: Error | undefined = undefined;
    let mergeBuffer: Uint8Array = new Uint8Array(WRITE_BUFFER_BYTES);
    let mergeLength: number = 0;

    const enqueueWrite = (data: ArrayBuffer, length: number): void => {
      if (length <= 0) {
        return;
      }
      const targetOffset: number = writeOffset;
      writeOffset += length;
      writeQueue = writeQueue.then(async (): Promise<void> => {
        if (aborted || segmentWriteError !== undefined) {
          return;
        }
        if (params.isCancelled?.() === true) {
          abortAll(undefined, true);
          return;
        }
        for (let pos: number = 0; pos < length;) {
          const slice: ArrayBuffer = pos === 0 ? data : data.slice(pos);
          const n: number = await fs.write(params.fd, slice, { offset: targetOffset + pos });
          if (n <= 0) {
            throw new Error('NETWORK_WRITE_FAILED');
          }
          pos += n;
        }
        segmentWritten += length;
        writtenTotal += length;
        if (params.onProgress !== undefined) {
          params.onProgress(length);
        }
      }).catch((err: Object): void => {
        const mapped: Error = err instanceof Error ? err : new Error('NETWORK_WRITE_FAILED');
        if (segmentWriteError === undefined) {
          segmentWriteError = mapped;
        }
        abortAll(mapped, false);
      });
    };

    const flushPending = (): void => {
      if (aborted || segmentWriteError !== undefined || mergeLength <= 0) {
        return;
      }
      const tail: ArrayBuffer = mergeBuffer.buffer.slice(0, mergeLength) as ArrayBuffer;
      const tailLength: number = mergeLength;
      mergeLength = 0;
      enqueueWrite(tail, tailLength);
    };

    const onDataReceive = (chunk: ArrayBuffer): void => {
      if (aborted || segmentWriteError !== undefined) {
        return;
      }
      if (params.isCancelled?.() === true) {
        abortAll(undefined, true);
        return;
      }
      if (chunk.byteLength === 0) {
        return;
      }
      if (!allowFullResponse && segmentEnqueued + chunk.byteLength > expectedLength) {
        abortAll(params.onTransportError(-1), false);
        return;
      }
      segmentEnqueued += chunk.byteLength;
      if (mergeLength === 0 && chunk.byteLength >= WRITE_BUFFER_BYTES) {
        enqueueWrite(chunk, chunk.byteLength);
        return;
      }
      const src: Uint8Array = new Uint8Array(chunk);
      let srcOffset: number = 0;
      while (srcOffset < src.byteLength) {
        const space: number = WRITE_BUFFER_BYTES - mergeLength;
        const take: number = Math.min(space, src.byteLength - srcOffset);
        mergeBuffer.set(src.subarray(srcOffset, srcOffset + take), mergeLength);
        mergeLength += take;
        srcOffset += take;
        if (mergeLength === WRITE_BUFFER_BYTES) {
          const fullBuffer: ArrayBuffer = mergeBuffer.buffer as ArrayBuffer;
          mergeBuffer = new Uint8Array(WRITE_BUFFER_BYTES);
          mergeLength = 0;
          enqueueWrite(fullBuffer, WRITE_BUFFER_BYTES);
        }
      }
    };

    try {
      const requestOptions: http.HttpRequestOptions = params.createOptions(`bytes=${start}-${end}`);
      requestOptions.readTimeout = 0;
      task.on('dataReceive', onDataReceive);
      const responseCode: number = Number(await task.requestInStream(params.url, requestOptions));
      const shouldFlush: boolean = responseCode === 206 || (allowFullResponse && responseCode === 200);
      if (shouldFlush) {
        flushPending();
      }
      await writeQueue;
      if (cancelled || params.isCancelled?.() === true) {
        abortAll(undefined, true);
        throw new Error('NETWORK_CANCELLED');
      }
      if (segmentWriteError !== undefined) {
        const pendingErr: Error = segmentWriteError as Error;
        abortAll(pendingErr, false);
        throw pendingErr;
      }
      if (aborted && firstError !== undefined) {
        const pendingError: Error = firstError as Error;
        throw pendingError;
      }
      return { status: responseCode, bytesWritten: segmentWritten };
    } catch (error) {
      await writeQueue.catch((): void => {});
      if (cancelled || params.isCancelled?.() === true ||
        (error instanceof Error && error.message === 'NETWORK_CANCELLED')) {
        abortAll(undefined, true);
        throw new Error('NETWORK_CANCELLED');
      }
      if (segmentWriteError !== undefined) {
        const pendingErr: Error = segmentWriteError as Error;
        abortAll(pendingErr, false);
        throw pendingErr;
      }
      if (aborted && firstError !== undefined) {
        const pendingError: Error = firstError as Error;
        throw pendingError;
      }
      const code: number = Number((error as BusinessError).code);
      const mapped: Error = params.onTransportError(Number.isFinite(code) ? code : -1);
      abortAll(mapped, false);
      throw mapped;
    } finally {
      try {
        task.off('dataReceive', onDataReceive);
      } catch (_) {}
      activeTasks.delete(task);
      try {
        task.destroy();
      } catch (_) {
        // The request has already completed; do not replace the error surface.
      }
    }
  };

  const firstEnd: number = Math.min(RANGE_CHUNK_BYTES, totalSize) - 1;
  const firstResult: SegmentResult = await downloadSegment(0, firstEnd, true);

  if (cancelled || params.isCancelled?.() === true) {
    throw new Error('NETWORK_CANCELLED');
  }
  if (firstError !== undefined) {
    const pendingError: Error = firstError as Error;
    throw pendingError;
  }
  if (firstResult.status === 200) {
    if (params.onStatusSuccess !== undefined) {
      params.onStatusSuccess(200);
    }
    return writtenTotal;
  }
  if (firstResult.status !== 206) {
    throw params.onStatusError(firstResult.status);
  }
  if (firstResult.bytesWritten !== firstEnd + 1) {
    throw params.onTransportError(-1);
  }

  let nextOffset: number = firstEnd + 1;
  if (nextOffset >= totalSize) {
    if (params.onStatusSuccess !== undefined) {
      params.onStatusSuccess(206);
    }
    return writtenTotal;
  }

  const runWorker = async (): Promise<void> => {
    while (!aborted) {
      if (params.isCancelled?.() === true) {
        abortAll(undefined, true);
        return;
      }
      if (nextOffset >= totalSize) {
        return;
      }
      const start: number = nextOffset;
      const end: number = Math.min(start + RANGE_CHUNK_BYTES, totalSize) - 1;
      nextOffset = end + 1;
      try {
        const res: SegmentResult = await downloadSegment(start, end, false);
        if (aborted) {
          return;
        }
        if (res.status !== 206) {
          abortAll(params.onStatusError(res.status), false);
          return;
        }
        if (res.bytesWritten !== end - start + 1) {
          abortAll(params.onTransportError(-1), false);
          return;
        }
      } catch (err) {
        if (!aborted) {
          const mapped: Error = err instanceof Error ? err : params.onTransportError(-1);
          abortAll(mapped, mapped.message === 'NETWORK_CANCELLED');
        }
        return;
      }
    }
  };

  const remainingChunks: number = Math.ceil((totalSize - nextOffset) / RANGE_CHUNK_BYTES);
  const workerCount: number = Math.min(concurrency, remainingChunks);
  const workers: Array<Promise<void>> = [];
  for (let i: number = 0; i < workerCount; i++) {
    workers.push(runWorker());
  }
  await Promise.all(workers);

  if (cancelled || params.isCancelled?.() === true) {
    throw new Error('NETWORK_CANCELLED');
  }
  if (firstError !== undefined) {
    const pendingError: Error = firstError as Error;
    throw pendingError;
  }
  if (params.onStatusSuccess !== undefined) {
    params.onStatusSuccess(206);
  }
  return writtenTotal;
}
