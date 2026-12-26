import type { TorrentFileInfo } from '../../cpp/types/libxplayer_torrent/index.d.ts';

export const BT_STREAM_CACHE_LIMIT_BYTES: number = 2 * 1024 * 1024 * 1024;

export function normalizeBtMagnet(value: string): string | undefined {
  const trimmed: string = value.trim();
  if (trimmed.length > 4096 || !/^magnet:\?/i.test(trimmed) || /[\u0000-\u001f\u007f]/.test(trimmed) ||
    !/(?:^|[?&])xt=urn:(?:btih:(?:[0-9a-f]{40}|[a-z2-7]{32})|btmh:1220[0-9a-f]{64})(?:&|$)/i.test(trimmed)) return undefined;
  const encoded: string = trimmed.replace(/([?&]dn=)([^&]*)/gi,
    (_match: string, key: string, name: string): string => key + name.replace(/ /g, '%20'));
  return /\s/.test(encoded) ? undefined : encoded;
}

export function formatBtErrorMessage(error: Error | string | undefined): string {
  const code: string | undefined = typeof error === 'string' ? error : error?.message;
  switch (code) {
    case 'BT_TIMEOUT': return '连接节点超时';
    case 'BT_HTTP_TIMEOUT': return '网络请求超时';
    case 'BT_DIRECT_NETWORK': return '无法直连网络，请检查网络或 VPN 分流设置';
    case 'BT_NO_PEERS': return '暂未找到可用做种节点，可尝试切换其他高做种源';
    case 'BT_BUFFER_STALLED': return '节点传输较慢，首段尚未就绪，可点重试继续缓冲';
    case 'BT_INVALID_URL': return '资源链接无效';
    case 'BT_TORRENT_FAILED':
    case 'BT_HTTP_FAILED': return '种子下载失败';
    case 'BT_INVALID_SOURCE':
    case 'BT_ADD_FAILED': return '无法打开种子';
    case 'BT_METADATA_MISSING': return '种子文件列表尚未获取';
    case 'BT_DOWNLOAD_FAILED': return 'BT 下载未完成';
    case 'BT_HISTORY_FAILED': return '文件已处理，但观看记录更新失败';
    case 'BT_FILE_CHANGED': return '文件已变化，已跳过。请核对文件或仅移除记录';
    case 'BT_FILE_UNVERIFIED': return '旧任务缺少文件身份，请在任务菜单中核对本地文件';
    case 'BT_NO_SPACE': return '目标目录空间不足，请释放空间或选择其他目录';
    case 'BT_INVALID_FILE': return '无法打开所选视频';
    case 'BT_READ_FAILED': return '无法读取视频数据';
    case 'FOLDER_PERMISSION_FAILED': return '请通过“其他目录”重新授权文件夹';
    case 'FOLDER_WRITE_BLOCKED': return '系统拒绝写入，请稍后重试或选择其他目录';
    case 'BT_COPY_OPEN_FAILED': return '无法创建临时文件，请检查目录和剩余空间';
    case 'BT_COPY_READ_FAILED': return '无法读取下载缓存';
    case 'BT_COPY_WRITE_FAILED': return '无法写入所选目录';
    case 'BT_COPY_RENAME_FAILED': return '无法安全保存到所选目录';
    case 'BT_COPY_CLEANUP_FAILED': return '文件已保存，临时文件清理失败';
    case 'BT_SOURCE_ACTIVE': return '该资源正在播放';
    case 'BT_CANCELLED': return '操作已取消';
    default: return 'BT 操作失败，请重试';
  }
}

export interface BtCacheDirectory {
  readonly name: string;
  readonly sizeBytes: number;
  readonly accessMs: number;
}

export function sanitizeTorrentFileName(rawPath: string): string {
  const pieces: Array<string> = rawPath.split(/[\\/]/);
  const name: string = pieces[pieces.length - 1].trim();
  return name.length === 0 || /^\.+$/.test(name) || /[\u0000-\u001f\u007f]/.test(name) ? '' : name;
}

export function matchBtSelectedFiles(selection: ReadonlyArray<TorrentFileInfo>,
  files: ReadonlyArray<TorrentFileInfo>): Array<TorrentFileInfo> {
  const matched: Array<TorrentFileInfo> = [];
  for (const selected of selection) {
    const file: TorrentFileInfo | undefined = files.find((entry: TorrentFileInfo): boolean =>
      entry.isVideo && entry.path === selected.path && entry.size === selected.size);
    if (file === undefined) throw new Error('BT_INVALID_FILE');
    matched.push(file);
  }
  return matched;
}

function torrentPathParts(path: string): Array<string> {
  const parts: Array<string> = path.split(/[\\/]/);
  return /^[a-z]:/i.test(path) || parts.some((part: string): boolean =>
    part.length === 0 || part === '.' || part === '..' || /[\u0000-\u001f\u007f]/.test(part)) ? [] : parts;
}

export function findMatchingSubtitleFiles(files: ReadonlyArray<TorrentFileInfo>, videoIndex: number): Array<TorrentFileInfo> {
  const video: TorrentFileInfo | undefined = files.find((file: TorrentFileInfo): boolean => file.index === videoIndex);
  const parts: Array<string> = video === undefined ? [] : torrentPathParts(video.path);
  const name: string | undefined = parts.pop();
  if (name === undefined || !name.includes('.')) return [];
  const stem: string = name.slice(0, name.lastIndexOf('.')).toLowerCase();
  return files.filter((file: TorrentFileInfo): boolean => {
    const candidate: Array<string> = torrentPathParts(file.path);
    const basename: string = candidate.pop()?.toLowerCase() ?? '';
    if (candidate.length < parts.length || parts.some((part: string, i: number): boolean => candidate[i] !== part)) {
      return false;
    }
    const suffix: RegExpMatchArray | null = /\.(ass|srt|vtt)$/i.exec(basename);
    if (suffix === null) return false;
    const subtitleStem: string = basename.slice(0, suffix.index);
    return subtitleStem === stem || subtitleStem.startsWith(stem + '.');
  });
}

export function planBtCacheEviction(dirs: ReadonlyArray<BtCacheDirectory>, limitBytes: number,
  activeInfoHash?: string | ReadonlyArray<string>): Array<string> {
  const active: ReadonlyArray<string> = typeof activeInfoHash === 'string' ? [activeInfoHash] : activeInfoHash ?? [];
  let total: number = dirs.reduce((sum: number, dir: BtCacheDirectory): number => sum + dir.sizeBytes, 0);
  const candidates: Array<BtCacheDirectory> = dirs
    .filter((dir: BtCacheDirectory): boolean => !active.includes(dir.name))
    .sort((a: BtCacheDirectory, b: BtCacheDirectory): number =>
      Number(b.sizeBytes > limitBytes) - Number(a.sizeBytes > limitBytes) ||
      a.accessMs - b.accessMs || a.name.localeCompare(b.name));
  const evicted: Array<string> = [];
  for (const dir of candidates) {
    if (total <= limitBytes) break;
    evicted.push(dir.name);
    total -= dir.sizeBytes;
  }
  return evicted;
}
