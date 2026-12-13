import { fileIo } from '@kit.CoreFileKit';
import { recordDiagnostic } from '../diagnostics/DiagnosticLog';

/** One picker URI opened for one engine session. The receiver owns closeFd. */
export interface OpenedMediaSource {
  uri: string;
  fd: number;
  offset: number;
  length: number;
  closeFd: (() => void) | undefined;
}

export function openPickedMediaSource(uri: string): OpenedMediaSource {
  const file: fileIo.File = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
  try {
    const size: number = fileIo.statSync(file.fd).size;
    recordDiagnostic({ level: 'debug', category: 'fd', eventCode: 'FD_OPEN', protocol: 'local', quantity: size });
    let closed: boolean = false;
    return {
      uri,
      fd: file.fd,
      offset: 0,
      length: size,
      closeFd: (): void => {
        if (closed) return;
        closed = true;
        fileIo.closeSync(file);
        recordDiagnostic({ level: 'debug', category: 'fd', eventCode: 'FD_CLOSE', protocol: 'local' });
      }
    };
  } catch (error) {
    fileIo.closeSync(file);
    recordDiagnostic({ level: 'warn', category: 'fd', eventCode: 'FD_ERROR', protocol: 'local' });
    throw new Error(String(error));
  }
}

export function toMpvFdUri(source: OpenedMediaSource): string {
  const fdUri: string = `fd://${source.fd}`;
  if (source.length > 0) {
    return `slice://${source.offset}-+${source.length}@${fdUri}`;
  }
  if (source.offset > 0) {
    return `slice://${source.offset}@${fdUri}`;
  }
  return fdUri;
}

export function closeOpenedMediaSource(source?: OpenedMediaSource): void {
  if (source?.closeFd === undefined) return;
  const close: () => void = source.closeFd;
  source.closeFd = undefined;
  close();
}
