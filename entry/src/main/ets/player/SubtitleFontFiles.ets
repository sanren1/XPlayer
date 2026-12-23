import { fileIo } from '@kit.CoreFileKit';

const FONT_EXTENSION_RE: RegExp = /\.(ttf|otf|ttc)$/i;
const MAX_FONT_FILE_NAME_LENGTH: number = 120;
const SFNT_TAG_TTCF: number = 0x74746366; // 'ttcf'
const SFNT_TAG_NAME: number = 0x6E616D65; // 'name'
const MAX_NAME_TABLE_BYTES: number = 1024 * 1024;
const HEADER_READ_BYTES: number = 4096;

export interface ImportedSubtitleFont {
  readonly fileName: string;
  readonly familyName: string;
}

interface FontNameTableSpan {
  readonly offset: number;
  readonly length: number;
}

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

function isSupportedSfntVersion(version: number): boolean {
  return version === 0x00010000 || version === 0x4F54544F || version === 0x74727565 || version === 0x74797031;
}

function findNameTableInView(view: DataView, byteLength: number): FontNameTableSpan | undefined {
  if (byteLength < 12) return undefined;
  const firstTag: number = view.getUint32(0, false);
  let sfntOffset: number = 0;
  if (firstTag === SFNT_TAG_TTCF) {
    if (byteLength < 16) return undefined;
    const numFonts: number = view.getUint32(8, false);
    if (numFonts < 1) return undefined;
    sfntOffset = view.getUint32(12, false);
  }
  if (sfntOffset < 0 || sfntOffset + 12 > byteLength) return undefined;
  const sfntVersion: number = view.getUint32(sfntOffset, false);
  if (!isSupportedSfntVersion(sfntVersion)) return undefined;
  const numTables: number = view.getUint16(sfntOffset + 4, false);
  const dirStart: number = sfntOffset + 12;
  for (let i: number = 0; i < numTables; i++) {
    const recOffset: number = dirStart + i * 16;
    if (recOffset + 16 > byteLength) return undefined;
    const tag: number = view.getUint32(recOffset, false);
    if (tag === SFNT_TAG_NAME) {
      const tableOffset: number = view.getUint32(recOffset + 8, false);
      const tableLength: number = view.getUint32(recOffset + 12, false);
      if (tableLength < 6 || tableLength > MAX_NAME_TABLE_BYTES) return undefined;
      return { offset: tableOffset, length: tableLength };
    }
  }
  return undefined;
}

function decodeUtf16Be(view: DataView, start: number, length: number): string {
  if (length <= 0 || (length % 2) !== 0) return '';
  let result: string = '';
  for (let i: number = 0; i < length; i += 2) {
    const codeUnit: number = view.getUint16(start + i, false);
    if (codeUnit === 0) continue;
    result += String.fromCharCode(codeUnit);
  }
  return result.trim();
}

function decodeMacAscii(view: DataView, start: number, length: number): string {
  if (length <= 0) return '';
  let result: string = '';
  for (let i: number = 0; i < length; i++) {
    const byte: number = view.getUint8(start + i);
    if (byte === 0) continue;
    if (byte > 0x7F) return '';
    result += String.fromCharCode(byte);
  }
  return result.trim();
}

function scoreNameRecord(platformID: number, languageID: number, nameID: number): number {
  const idScore: number = nameID === 16 ? 100 : (nameID === 1 ? 50 : 0);
  if (idScore === 0) return -1;
  let platScore: number = 0;
  if (platformID === 3) {
    platScore = languageID === 0x0409 ? 30 : 20;
  } else if (platformID === 0) {
    platScore = 25;
  } else if (platformID === 1) {
    platScore = languageID === 0 ? 15 : 10;
  } else {
    return -1;
  }
  return idScore + platScore;
}

function parseNameTable(view: DataView, tableStart: number, tableLength: number): string | undefined {
  const byteLength: number = view.byteLength;
  if (tableStart < 0 || tableLength < 6 || tableStart + 6 > byteLength) return undefined;
  const tableEnd: number = Math.min(byteLength, tableStart + tableLength);
  const count: number = view.getUint16(tableStart + 2, false);
  const stringOffset: number = view.getUint16(tableStart + 4, false);
  const storageBase: number = tableStart + stringOffset;
  if (storageBase > tableEnd) return undefined;

  let bestName: string | undefined = undefined;
  let bestScore: number = -1;
  for (let i: number = 0; i < count; i++) {
    const recPos: number = tableStart + 6 + i * 12;
    if (recPos + 12 > tableEnd) break;
    const platformID: number = view.getUint16(recPos, false);
    const languageID: number = view.getUint16(recPos + 4, false);
    const nameID: number = view.getUint16(recPos + 6, false);
    const strLen: number = view.getUint16(recPos + 8, false);
    const strRelOffset: number = view.getUint16(recPos + 10, false);
    const score: number = scoreNameRecord(platformID, languageID, nameID);
    if (score <= bestScore || strLen <= 0) continue;
    const strStart: number = storageBase + strRelOffset;
    if (strStart + strLen > tableEnd) continue;
    const decoded: string = (platformID === 3 || platformID === 0)
      ? decodeUtf16Be(view, strStart, strLen)
      : decodeMacAscii(view, strStart, strLen);
    if (decoded.length > 0) {
      bestName = decoded;
      bestScore = score;
    }
  }
  return bestName;
}

/**
 * Parses the OpenType/TrueType `name` table (`.ttf`/`.otf`/`.ttc` first face)
 * from an in-memory buffer, preferring nameID 16 over nameID 1.
 */
export function extractFontFamilyNameFromBuffer(buffer: ArrayBuffer): string | undefined {
  try {
    const view: DataView = new DataView(buffer);
    const span: FontNameTableSpan | undefined = findNameTableInView(view, buffer.byteLength);
    if (span === undefined) return undefined;
    return parseNameTable(view, span.offset, span.length);
  } catch (_) {
    return undefined;
  }
}

/**
 * Reads the OpenType/TrueType `name` table from a font file path without
 * loading the entire font into memory. Returns undefined on any format error.
 */
export function extractFontFamilyName(filePath: string): string | undefined {
  if (filePath.length === 0) return undefined;
  let file: fileIo.File | undefined = undefined;
  try {
    const stat: fileIo.Stat = fileIo.statSync(filePath);
    if (stat.size < 12) return undefined;
    file = fileIo.openSync(filePath, fileIo.OpenMode.READ_ONLY);
    const headerLen: number = Math.min(stat.size, HEADER_READ_BYTES);
    const headerBuf: ArrayBuffer = new ArrayBuffer(headerLen);
    const headerRead: number = fileIo.readSync(file.fd, headerBuf, { offset: 0, length: headerLen });
    if (headerRead < 12) return undefined;
    const headerView: DataView = new DataView(headerBuf, 0, headerRead);
    const span: FontNameTableSpan | undefined = findNameTableInView(headerView, headerRead);
    if (span === undefined) return undefined;
    if (span.offset + span.length > stat.size) return undefined;
    if (span.offset + span.length <= headerRead) {
      return parseNameTable(headerView, span.offset, span.length);
    }
    const nameBuf: ArrayBuffer = new ArrayBuffer(span.length);
    const nameRead: number = fileIo.readSync(file.fd, nameBuf, { offset: span.offset, length: span.length });
    if (nameRead < 6) return undefined;
    return parseNameTable(new DataView(nameBuf, 0, nameRead), 0, nameRead);
  } catch (_) {
    return undefined;
  } finally {
    if (file !== undefined) {
      try {
        fileIo.closeSync(file);
      } catch (_) {
        // Best-effort close.
      }
    }
  }
}

/**
 * Atomically copies a user-selected `.ttf`/`.otf`/`.ttc` font into `${filesDir}/fonts`
 * via a `.part` file + rename while preserving previously imported font files
 * (overwriting only if the same safe file name already exists), and returns
 * both the saved file name and the parsed family name (falling back to stem).
 */
export function importSubtitleFontWithFamily(
  filesDir: string,
  sourceUri: string,
  displayName?: string
): ImportedSubtitleFont | undefined {
  const fontsDir: string = getSubtitleFontsDir(filesDir);
  if (fontsDir.length === 0 || sourceUri.length === 0) return undefined;
  const safeName: string | undefined = sanitizeFontFileName(extractRawFileName(sourceUri, displayName));
  if (safeName === undefined) return undefined;
  if (!ensureFontsDir(fontsDir)) return undefined;

  const dstPath: string = `${fontsDir}/${safeName}`;
  const partPath: string = `${dstPath}.part`;
  let srcFile: fileIo.File | undefined = undefined;
  let dstFile: fileIo.File | undefined = undefined;
  let copied: boolean = false;
  try {
    srcFile = fileIo.openSync(sourceUri, fileIo.OpenMode.READ_ONLY);
    dstFile = fileIo.openSync(partPath, fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC | fileIo.OpenMode.WRITE_ONLY);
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
      if (fileIo.accessSync(partPath)) {
        fileIo.unlinkSync(partPath);
      }
    } catch (_) {
      // Ignore cleanup errors for partial copy.
    }
    return undefined;
  }

  try {
    fileIo.renameSync(partPath, dstPath);
  } catch (_) {
    try {
      if (fileIo.accessSync(partPath)) {
        fileIo.unlinkSync(partPath);
      }
    } catch (_) {
      // Ignore cleanup errors for failed rename.
    }
    return undefined;
  }

  const fallbackName: string = safeName.replace(FONT_EXTENSION_RE, '').trim() || safeName;
  const familyName: string = extractFontFamilyName(dstPath) ?? fallbackName;
  return { fileName: safeName, familyName };
}

/**
 * Copies a user-selected `.ttf`/`.otf`/`.ttc` font into `${filesDir}/fonts`
 * while preserving previously imported font files, and returns the saved file name.
 */
export function importSubtitleFont(filesDir: string, sourceUri: string, displayName?: string): string | undefined {
  return importSubtitleFontWithFamily(filesDir, sourceUri, displayName)?.fileName;
}

/**
 * Lists all imported `.ttf`/`.otf`/`.ttc` font files inside `${filesDir}/fonts`
 * (ignoring `.part` temporary files), returning their parsed family names sorted by name.
 */
export async function listImportedSubtitleFonts(filesDir: string): Promise<Array<ImportedSubtitleFont>> {
  const fontsDir: string = getSubtitleFontsDir(filesDir);
  if (fontsDir.length === 0) return [];
  const results: Array<ImportedSubtitleFont> = [];
  try {
    if (!await fileIo.access(fontsDir)) return results;
    const entries: Array<string> = await fileIo.listFile(fontsDir);
    for (const entry of entries) {
      if (entry === '.' || entry === '..' || entry.endsWith('.part') || !FONT_EXTENSION_RE.test(entry)) {
        continue;
      }
      const fullPath: string = `${fontsDir}/${entry}`;
      try {
        const stat: fileIo.Stat = await fileIo.stat(fullPath);
        if (!stat.isFile() || stat.size <= 0) continue;
        const fallbackName: string = entry.replace(FONT_EXTENSION_RE, '').trim() || entry;
        const familyName: string = extractFontFamilyName(fullPath) ?? fallbackName;
        results.push({ fileName: entry, familyName });
      } catch (_) {
        // Ignore unreadable or vanished entries.
      }
    }
  } catch (_) {
    return [];
  }
  results.sort((a: ImportedSubtitleFont, b: ImportedSubtitleFont): number => {
    const cmp: number = a.familyName.localeCompare(b.familyName);
    return cmp !== 0 ? cmp : a.fileName.localeCompare(b.fileName);
  });
  return results;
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
