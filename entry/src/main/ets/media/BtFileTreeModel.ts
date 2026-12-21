export interface BtFileTreeInput {
  readonly index: number;
  readonly path: string;
  readonly size: number;
  readonly isVideo: boolean;
}

const SUB_OR_FONT_RE: RegExp = /\.(ass|ssa|srt|vtt|sup|idx|sub|ttf|otf|ttc)$/i;

export function isBtSubtitleOrFont(path: string): boolean {
  return SUB_OR_FONT_RE.test(path.trim());
}

export function splitBtRelativePath(path: string): Array<string> {
  const parts: Array<string> = path.split('/');
  if (/^[a-z]:/i.test(path) || parts.some((part: string): boolean =>
    part.length === 0 || part === '.' || part === '..' || /[\\\u0000-\u001f\u007f]/.test(part))) {
    throw new Error('BT_INVALID_FILE');
  }
  return parts;
}

export function btCommonRootFolder(paths: ReadonlyArray<string>, torrentFileCount: number = paths.length): string | undefined {
  if (torrentFileCount <= 1 || paths.length === 0) return undefined;
  let parts: Array<Array<string>>;
  try {
    parts = paths.map(splitBtRelativePath);
  } catch (_) {
    return undefined;
  }
  const root: string = parts[0][0];
  return parts.every((path: Array<string>): boolean => path.length > 1 && path[0] === root) ? root : undefined;
}

export function planBtSavePaths(
  paths: ReadonlyArray<string>,
  title: string,
  torrentFileCount: number = paths.length,
  keepRootFolder: boolean = true
): Array<string> {
  const parts: Array<Array<string>> = paths.map(splitBtRelativePath);
  if (parts.length === 0) return [];
  if (torrentFileCount === 1) return [parts[0][parts[0].length - 1]];
  if (parts.every((path: Array<string>): boolean => path.length > 1 && path[0] === parts[0][0])) {
    return keepRootFolder
      ? paths.slice()
      : parts.map((path: Array<string>): string => path.slice(1).join('/'));
  }
  const safeTitle: string = Array.from(title.replace(/[<>:"/\\|?*\u0000-\u001f\u007f]/g, '_'))
    .slice(0, 50).join('').replace(/^[. ]+|[. ]+$/g, '');
  return paths.map((path: string): string => (safeTitle || 'BT 下载') + '/' + path);
}

export function displayTorrentPath(path: string): string {
  const normalized: string = path.replace(/\\/g, '/').replace(/^\/+|\/+$/g, '');
  const parts: Array<string> = normalized.split('/').filter((p: string): boolean => p.length > 0 && p !== '.' && p !== '..');
  if (parts.length <= 1) return parts[0] ?? '';
  return parts.length >= 2 ? `${parts[parts.length - 2]}/${parts[parts.length - 1]}` : parts[0];
}

function parentDirOf(path: string): string {
  const normalized: string = path.replace(/\\/g, '/').replace(/^\/+|\/+$/g, '');
  const slash: number = normalized.lastIndexOf('/');
  return slash < 0 ? '' : normalized.substring(0, slash).toLowerCase();
}

export function expandSelectionWithCompanionSubs(
  allFiles: ReadonlyArray<BtFileTreeInput>,
  selectedVideoIndices: ReadonlyArray<number>
): Array<number> {
  const selectedSet: Set<number> = new Set<number>(selectedVideoIndices);
  const videoDirs: Set<string> = new Set<string>();
  for (const file of allFiles) {
    if (selectedSet.has(file.index)) videoDirs.add(parentDirOf(file.path));
  }
  const result: Array<number> = selectedVideoIndices.slice();
  for (const file of allFiles) {
    if (selectedSet.has(file.index) || file.size <= 0) continue;
    if (isBtSubtitleOrFont(file.path) && videoDirs.has(parentDirOf(file.path))) {
      selectedSet.add(file.index);
      result.push(file.index);
    }
  }
  return result;
}

export function totalSelectedBytes(
  files: ReadonlyArray<BtFileTreeInput>,
  selectedIndices: ReadonlyArray<number>
): number {
  const set: Set<number> = new Set<number>(selectedIndices);
  let total: number = 0;
  for (const file of files) {
    if (set.has(file.index) && file.size > 0) total += file.size;
  }
  return total;
}
