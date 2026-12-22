import { fileIo } from '@kit.CoreFileKit';

const FONT_EXTENSION_RE: RegExp = /\.(ttf|otf|ttc)$/i;
const MAX_FONT_FILE_NAME_LENGTH: number = 120;

/** Returns the app-private subtitle fonts directory (`${filesDir}/fonts`). */
export function getSubtitleFontsDir(filesDir: string): string {
  const cleanFilesDir: string = filesDir.endsWith('/') ? filesDir.slice(0, -1) : filesDir;
  if (cleanFilesDir.length === 0) return '';
  return `${cleanFilesDir}/fonts`;
}

function extractRawFileName(sourceUri: string, displayName?: string): string {
  if (displayName !== undefined && displayName.trim().length > 0) {
    return displayName.trim();
  }
  const cleanUri: string = sourceUri.split('?')[0].split('#')[0];
  const lastSlash: number = Math.max(cleanUri.lastIndexOf('/'), cleanUri.lastIndexOf('\\'));
  const rawSegment: string = lastSlash >= 0 ? cleanUri.slice(lastSlash + 1) : cleanUri;
  try {
    return decodeURIComponent(rawSegment).trim();
  } catch (_) {
    return rawSegment.trim();
  }
}

function sanitizeFontFileName(rawName: string): string | undefined {
  const lastSlash: number = Math.max(rawName.lastIndexOf('/'), rawName.lastIndexOf('\\'));
  const baseName: string = (lastSlash >= 0 ? rawName.slice(lastSlash + 1) : rawName).trim();
  if (!FONT_EXTENSION_RE.test(baseName)) return undefined;
  const cleaned: string = baseName
    .replace(/[\\/:*?"<>|\u0000-\u001F]/g, '_')
    .replace(/\.\.+/g, '.')
    .trim();
  if (!FONT_EXTENSION_RE.test(cleaned)) return undefined;
  const dotIndex: number = cleaned.lastIndexOf('.');
  if (dotIndex <= 0) return undefined;
  const ext: string = cleaned.slice(dotIndex);
  const stem: string = cleaned.slice(0, dotIndex).replace(/^\.+/, '').trim();
  if (stem.length === 0) return undefined;
  const maxStemLen: number = MAX_FONT_FILE_NAME_LENGTH - ext.length;
  const finalStem: string = stem.length > maxStemLen ? stem.slice(0, maxStemLen) : stem;
  return `${finalStem}${ext}`;
}

function ensureFontsDir(fontsDir: string): boolean {
  try {
    if (!fileIo.accessSync(fontsDir)) {
      fileIo.mkdirSync(fontsDir, true);
    }
    return true;
  } catch (_) {
    try {
      fileIo.mkdirSync(fontsDir, true);
      return true;
    } catch (_) {
      try {
        return fileIo.accessSync(fontsDir);
      } catch (_) {
        return false;
      }
    }
  }
}

function removeOtherFontFiles(fontsDir: string, keepFileName: string): void {
  try {
    const entries: Array<string> = fileIo.listFileSync(fontsDir);
    for (const entry of entries) {
      if (entry === keepFileName || entry === '.' || entry === '..') continue;
      try {
        fileIo.unlinkSync(`${fontsDir}/${entry}`);
      } catch (_) {
        // Best-effort cleanup of stale imported fonts.
      }
    }
  } catch (_) {
    // Ignore listing errors.
  }
}

/**
 * Copies a user-selected `.ttf`/`.otf`/`.ttc` font into `${filesDir}/fonts`,
 * removes previously imported font files, and returns the saved file name.
 */
export function importSubtitleFont(filesDir: string, sourceUri: string, displayName?: string): string | undefined {
  const fontsDir: string = getSubtitleFontsDir(filesDir);
  if (fontsDir.length === 0 || sourceUri.length === 0) return undefined;
  const safeName: string | undefined = sanitizeFontFileName(extractRawFileName(sourceUri, displayName));
  if (safeName === undefined) return undefined;
  if (!ensureFontsDir(fontsDir)) return undefined;

  const dstPath: string = `${fontsDir}/${safeName}`;
  let srcFile: fileIo.File | undefined = undefined;
  let dstFile: fileIo.File | undefined = undefined;
  let copied: boolean = false;
  try {
    srcFile = fileIo.openSync(sourceUri, fileIo.OpenMode.READ_ONLY);
    dstFile = fileIo.openSync(dstPath, fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC | fileIo.OpenMode.WRITE_ONLY);
    fileIo.copyFileSync(srcFile.fd, dstFile.fd);
    copied = true;
  } catch (_) {
    copied = false;
  } finally {
    if (dstFile !== undefined) {
      try {
        fileIo.closeSync(dstFile);
      } catch (_) {
        // Best-effort close.
      }
    }
    if (srcFile !== undefined) {
      try {
        fileIo.closeSync(srcFile);
      } catch (_) {
        // Best-effort close.
      }
    }
  }

  if (!copied) {
    try {
      if (fileIo.accessSync(dstPath)) {
        fileIo.unlinkSync(dstPath);
      }
    } catch (_) {
      // Ignore cleanup errors for partial copy.
    }
    return undefined;
  }

  removeOtherFontFiles(fontsDir, safeName);
  return safeName;
}

/** Removes all imported font files from `${filesDir}/fonts`. */
export function clearSubtitleFonts(filesDir: string): void {
  const fontsDir: string = getSubtitleFontsDir(filesDir);
  if (fontsDir.length === 0) return;
  try {
    if (!fileIo.accessSync(fontsDir)) return;
    const entries: Array<string> = fileIo.listFileSync(fontsDir);
    for (const entry of entries) {
      if (entry === '.' || entry === '..') continue;
      try {
        fileIo.unlinkSync(`${fontsDir}/${entry}`);
      } catch (_) {
        // Best-effort cleanup.
      }
    }
  } catch (_) {
    // Directory may not exist or cannot be enumerated.
  }
}

/** Returns true if the given imported font file exists and is non-empty. */
export function hasImportedSubtitleFont(filesDir: string, fileName: string): boolean {
  const fontsDir: string = getSubtitleFontsDir(filesDir);
  if (fontsDir.length === 0 || fileName.length === 0) return false;
  if (fileName.indexOf('/') >= 0 || fileName.indexOf('\\') >= 0 || fileName === '.' || fileName === '..') {
    return false;
  }
  try {
    const fullPath: string = `${fontsDir}/${fileName}`;
    if (!fileIo.accessSync(fullPath)) return false;
    const stat: fileIo.Stat = fileIo.statSync(fullPath);
    return stat.size > 0;
  } catch (_) {
    return false;
  }
}
