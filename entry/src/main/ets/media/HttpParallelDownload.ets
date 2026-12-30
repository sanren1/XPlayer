import http from '@ohos.net.http';
import { fileIo as fs } from '@kit.CoreFileKit';
import { BusinessError } from '@kit.BasicServicesKit';

export const HTTP_PARALLEL_MIN_BYTES: number = 16 * 1024 * 1024;
const RANGE_CHUNK_BYTES: number = 2 * 1024 * 1024;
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
  readonly completedChunks?: ReadonlySet<number>;
  readonly onChunkCompleted?: (chunkIndex: number, chunkBytes: number) => void;
  readonly onRangeFallbackReset?: () => void;
}

interface SegmentResult {
  readonly status: number;
  readonly bytesWritten: number;
  readonly didReset?: boolean;
}

interface ParsedContentRange {
  readonly start: number;
  readonly end: number;
  readonly total?: number;
}

function parseContentRangeHeader(value: Object | undefined): ParsedContentRange | undefined {
  if (typeof value !== 'string') {
    return undefined;
  }
  const match: RegExpExecArray | null = /^bytes\s+(\d+)-(\d+)\/(\d+|\*)$/i.exec(value.trim());
  if (match === null) {
    return undefined;
  }
  const startPos: number = Number(match[1]);
  const endPos: number = Number(match[2]);
  if (!Number.isSafeInteger(startPos) || !Number.isSafeInteger(endPos) || startPos < 0 || endPos < startPos) {
    return undefined;
  }
  if (match[3] === '*') {
    return { start: startPos, end: endPos };
  }
  const totalVal: number = Number(match[3]);
  return Number.isSafeInteger(totalVal) && totalVal >= 0
    ? { start: startPos, end: endPos, total: totalVal }
    : undefined;
}

function parseHeaderStatus(value: Object | undefined): number | undefined {
  if (typeof value === 'number' && Number.isInteger(value) && value >= 100 && value <= 599) {
    return value;
  }
  if (typeof value === 'string') {
    const parsed: number = Number(value.trim());
    if (Number.isInteger(parsed) && parsed >= 100 && parsed <= 599) {
      return parsed;
    }
  }
  return undefined;
}

/**
 * Downloads an HTTP resource into an already-open local fd using parallel Range requests.
 * Probes the first 2 MB segment first: if the server replies 200 (ignoring Range),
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

  const downloadSegment = async (start: number, end: number, allowFullResponse: boolean,
    isResumeProbe: boolean = false, hasPriorProgress: boolean = false): Promise<SegmentResult> => {
    const task: http.HttpRequest = http.createHttp();
    activeTasks.add(task);
    const expectedLength: number = end - start + 1;
    let segmentEnqueued: number = 0;
    let segmentWritten: number = 0;
    let writeOffset: number = start;
    let writeQueue: Promise<void> = Promise.resolve();
    let segmentWriteError: Error | undefined = undefined;
    let ignoredRange: boolean = false;
    let suppressWrites: boolean = false;
    let didReset: boolean = false;
    let mergeBuffer: Uint8Array = new Uint8Array(WRITE_BUFFER_BYTES);
    let mergeLength: number = 0;
    const watchHeaders: boolean = isResumeProbe || !allowFullResponse || hasPriorProgress;

    const onHeadersReceive = (header: Object): void => {
      if (ignoredRange || aborted || segmentWriteError !== undefined) {
        return;
      }
      if (header !== null && typeof header === 'object') {
        const record: Record<string, Object> = header as Record<string, Object>;
        const keys: Array<string> = Object.keys(record);
        if (keys.length > 0) {
          let hasContentRange: boolean = false;
          let contentRangeValue: Object | undefined = undefined;
          let hasBodyHeader: boolean = false;
          let hasLocation: boolean = false;
          let headerStatus: number | undefined = undefined;
          for (let i: number = 0; i < keys.length; i++) {
            const lower: string = keys[i].toLowerCase();
            if (lower === 'content-range') {
              contentRangeValue = record[keys[i]];
              hasContentRange = parseContentRangeHeader(contentRangeValue) !== undefined;
            } else if (lower === 'location') {
              hasLocation = true;
            } else if (lower === 'content-length' || lower === 'content-type') {
              hasBodyHeader = true;
            } else if (lower === ':status' || lower === 'status') {
              headerStatus = parseHeaderStatus(record[keys[i]]);
            }
          }
          if (hasLocation) {
            return;
          }
          if (headerStatus !== undefined && headerStatus !== 200 && headerStatus !== 206) {
            suppressWrites = true;
            return;
          }
          const isFull200Candidate: boolean = headerStatus === 200 || (headerStatus === undefined && hasBodyHeader);
          if (!allowFullResponse) {
            const parsedRange: ParsedContentRange | undefined = hasContentRange
              ? parseContentRangeHeader(contentRangeValue)
              : undefined;
            const mismatchedRange: boolean = parsedRange !== undefined &&
              (parsedRange.start !== start || parsedRange.end !== end);
            if ((isFull200Candidate && !hasContentRange) || mismatchedRange) {
              ignoredRange = true;
              suppressWrites = true;
              try { task.destroy(); } catch (_) {}
              if (!isResumeProbe) {
                abortAll(params.onStatusError(200), false);
              }
            }
          } else if (hasPriorProgress && !didReset && isFull200Candidate && !hasContentRange) {
            // Server ignored Range with existing progress: truncate and reset BEFORE first byte is written.
            didReset = true;
            writeQueue = writeQueue.then(async (): Promise<void> => {
              if (aborted || segmentWriteError !== undefined) {
                return;
              }
              await fs.truncate(params.fd, 0);
              writtenTotal = 0;
              if (params.onRangeFallbackReset !== undefined) {
                params.onRangeFallbackReset();
              }
            }).catch((err: Object): void => {
              const mapped: Error = err instanceof Error ? err : new Error('NETWORK_WRITE_FAILED');
              if (segmentWriteError === undefined) {
                segmentWriteError = mapped;
              }
              abortAll(mapped, false);
            });
          }
        }
      }
    };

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
      if (ignoredRange || suppressWrites || aborted || segmentWriteError !== undefined || mergeLength <= 0) {
        return;
      }
      const tail: ArrayBuffer = mergeBuffer.buffer.slice(0, mergeLength) as ArrayBuffer;
      const tailLength: number = mergeLength;
      mergeLength = 0;
      enqueueWrite(tail, tailLength);
    };

    const onDataReceive = (chunk: ArrayBuffer): void => {
      if (ignoredRange || suppressWrites || aborted || segmentWriteError !== undefined) {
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
      if (watchHeaders) {
        task.on('headersReceive', onHeadersReceive);
      }
      task.on('dataReceive', onDataReceive);
      const responseCode: number = Number(await task.requestInStream(params.url, requestOptions));
      if (ignoredRange) {
        await writeQueue.catch((): void => {});
        if (segmentWriteError !== undefined) {
          throw segmentWriteError as Error;
        }
        return { status: 200, bytesWritten: 0, didReset };
      }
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
      return { status: responseCode, bytesWritten: segmentWritten, didReset };
    } catch (error) {
      await writeQueue.catch((): void => {});
      if (ignoredRange) {
        if (!isResumeProbe && firstError !== undefined) {
          throw firstError as Error;
        }
        return { status: 200, bytesWritten: 0, didReset };
      }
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
      if (watchHeaders) {
        try {
          task.off('headersReceive', onHeadersReceive);
        } catch (_) {}
      }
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

  const chunkCount: number = Math.ceil(totalSize / RANGE_CHUNK_BYTES);
  const completedSet: ReadonlySet<number> | undefined = params.completedChunks;
  let pendingChunks: Array<number> = [];
  let preCompletedBytes: number = 0;
  for (let i: number = 0; i < chunkCount; i++) {
    if (completedSet !== undefined && completedSet.has(i)) {
      const start: number = i * RANGE_CHUNK_BYTES;
      preCompletedBytes += Math.min(RANGE_CHUNK_BYTES, totalSize - start);
    } else {
      pendingChunks.push(i);
    }
  }
  if (pendingChunks.length === 0) {
    if (params.onStatusSuccess !== undefined) {
      params.onStatusSuccess(206);
    }
    return preCompletedBytes;
  }
  writtenTotal = preCompletedBytes;

  const hasExistingProgress: boolean = completedSet !== undefined && completedSet.size > 0;
  let probeChunkIndex: number = pendingChunks.shift()!;
  let probeStart: number = probeChunkIndex * RANGE_CHUNK_BYTES;
  let probeEnd: number = Math.min(probeStart + RANGE_CHUNK_BYTES, totalSize) - 1;
  let firstResult: SegmentResult = await downloadSegment(
    probeChunkIndex * RANGE_CHUNK_BYTES,
    probeEnd,
    probeChunkIndex === 0,
    probeChunkIndex > 0,
    hasExistingProgress || probeChunkIndex > 0
  );

  if (cancelled || params.isCancelled?.() === true) {
    throw new Error('NETWORK_CANCELLED');
  }
  if (firstError !== undefined) {
    const pendingError: Error = firstError as Error;
    throw pendingError;
  }
  if (firstResult.status === 200) {
    if (probeChunkIndex > 0) {
      // Server ignored Range while resuming mid-file: truncate without swallowing failure, reset progress, then stream from offset 0.
      await fs.truncate(params.fd, 0);
      if (params.onRangeFallbackReset !== undefined) {
        params.onRangeFallbackReset();
      }
      writtenTotal = 0;
      const fullEnd: number = Math.min(RANGE_CHUNK_BYTES, totalSize) - 1;
      const fullResult: SegmentResult = await downloadSegment(0, fullEnd, true, false, false);
      if (cancelled || params.isCancelled?.() === true) {
        throw new Error('NETWORK_CANCELLED');
      }
      if (firstError !== undefined) {
        const resetErr: Error = firstError as Error;
        throw resetErr;
      }
      if (fullResult.status === 200) {
        if (params.onStatusSuccess !== undefined) {
          params.onStatusSuccess(200);
        }
        return writtenTotal;
      }
      if (fullResult.status !== 206) {
        throw params.onStatusError(fullResult.status);
      }
      if (fullResult.bytesWritten !== fullEnd + 1) {
        throw params.onTransportError(-1);
      }
      if (params.onChunkCompleted !== undefined) {
        params.onChunkCompleted(0, fullResult.bytesWritten);
      }
      pendingChunks = [];
      for (let i: number = 1; i < chunkCount; i++) {
        pendingChunks.push(i);
      }
    } else {
      if (hasExistingProgress && firstResult.didReset !== true && params.onRangeFallbackReset !== undefined) {
        params.onRangeFallbackReset();
        writtenTotal = firstResult.bytesWritten;
      }
      if (params.onStatusSuccess !== undefined) {
        params.onStatusSuccess(200);
      }
      return writtenTotal;
    }
  } else {
    if (firstResult.status !== 206) {
      throw params.onStatusError(firstResult.status);
    }
    if (firstResult.bytesWritten !== probeEnd - probeStart + 1) {
      throw params.onTransportError(-1);
    }
    if (params.onChunkCompleted !== undefined) {
      params.onChunkCompleted(probeChunkIndex, firstResult.bytesWritten);
    }
  }

  if (pendingChunks.length === 0) {
    if (params.onStatusSuccess !== undefined) {
      params.onStatusSuccess(206);
    }
    return writtenTotal;
  }

  let nextQueueIndex: number = 0;
  const runWorker = async (): Promise<void> => {
    while (!aborted) {
      if (params.isCancelled?.() === true) {
        abortAll(undefined, true);
        return;
      }
      if (nextQueueIndex >= pendingChunks.length) {
        return;
      }
      const chunkIndex: number = pendingChunks[nextQueueIndex++];
      const start: number = chunkIndex * RANGE_CHUNK_BYTES;
      const end: number = Math.min(start + RANGE_CHUNK_BYTES, totalSize) - 1;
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
        if (params.onChunkCompleted !== undefined) {
          params.onChunkCompleted(chunkIndex, res.bytesWritten);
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

  const workerCount: number = Math.min(concurrency, pendingChunks.length);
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
