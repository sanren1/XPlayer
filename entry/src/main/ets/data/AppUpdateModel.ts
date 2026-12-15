export const GITHUB_REPO_URL: string = 'https://github.com/sanren1/XPlayer';
export const GITHUB_RELEASES_URL: string = 'https://github.com/sanren1/XPlayer/releases';
export const GITHUB_LATEST_RELEASE_API: string = 'https://api.github.com/repos/sanren1/XPlayer/releases/latest';

export interface ReleaseInfo {
  readonly tagName: string;
  readonly version: string;
  readonly title: string;
  readonly body: string;
  readonly htmlUrl: string;
  readonly publishedAt: string;
  readonly assetName: string;
  readonly assetDownloadUrl: string;
}

export interface UpdateCheckResult {
  readonly status: 'available' | 'up-to-date' | 'error';
  readonly currentVersion: string;
  readonly release?: ReleaseInfo;
  readonly message?: string;
}

interface ParsedSemver {
  readonly major: number;
  readonly minor: number;
  readonly patch: number;
  readonly prerelease: string;
}

export function normalizeVersion(raw: string): string {
  return raw.trim().replace(/^[vV]+/, '');
}

function parseSemver(raw: string): ParsedSemver | undefined {
  const normalized: string = normalizeVersion(raw);
  const match: RegExpMatchArray | null = /^(\d+)(?:\.(\d+))?(?:\.(\d+))?(?:-([0-9A-Za-z.-]+))?/.exec(normalized);
  if (match === null) return undefined;
  return {
    major: Number(match[1] ?? '0'),
    minor: Number(match[2] ?? '0'),
    patch: Number(match[3] ?? '0'),
    prerelease: match[4] ?? ''
  };
}

/** Returns > 0 when a > b, < 0 when a < b, 0 when equal or unparseable. */
export function compareSemver(a: string, b: string): number {
  const pa: ParsedSemver | undefined = parseSemver(a);
  const pb: ParsedSemver | undefined = parseSemver(b);
  if (pa === undefined || pb === undefined) return 0;
  if (pa.major !== pb.major) return pa.major > pb.major ? 1 : -1;
  if (pa.minor !== pb.minor) return pa.minor > pb.minor ? 1 : -1;
  if (pa.patch !== pb.patch) return pa.patch > pb.patch ? 1 : -1;
  if (pa.prerelease === pb.prerelease) return 0;
  if (pa.prerelease.length === 0) return 1;
  if (pb.prerelease.length === 0) return -1;
  return pa.prerelease > pb.prerelease ? 1 : -1;
}

export function isNewerVersion(remote: string, current: string): boolean {
  return compareSemver(remote, current) > 0;
}

function isSafeGithubUrl(url: string): boolean {
  return /^https:\/\/github\.com\/sanren1\/XPlayer(?:\/|$)/i.test(url.trim());
}

export function parseGitHubReleasePayload(rawJson: string): ReleaseInfo | undefined {
  if (rawJson.trim().length === 0) return undefined;
  try {
    const parsed: Object = JSON.parse(rawJson) as Object;
    if (parsed === null || typeof parsed !== 'object' || Array.isArray(parsed)) return undefined;
    const data: Record<string, Object> = parsed as Record<string, Object>;
    if (data['draft'] === true || data['prerelease'] === true) return undefined;
    const tagName: string = typeof data['tag_name'] === 'string' ? (data['tag_name'] as string).trim() : '';
    const version: string = normalizeVersion(tagName);
    if (tagName.length === 0 || parseSemver(version) === undefined) return undefined;
    const rawHtmlUrl: string = typeof data['html_url'] === 'string' ? (data['html_url'] as string).trim() : '';
    const htmlUrl: string = isSafeGithubUrl(rawHtmlUrl) ? rawHtmlUrl : GITHUB_RELEASES_URL;
    const rawTitle: string = typeof data['name'] === 'string' ? (data['name'] as string).trim() : '';
    const title: string = rawTitle.length > 0 ? rawTitle : `XPlayer ${version}`;
    const body: string = typeof data['body'] === 'string' ? (data['body'] as string).trim() : '';
    const publishedAt: string = typeof data['published_at'] === 'string' ? (data['published_at'] as string).trim() : '';
    let assetName: string = '';
    let assetDownloadUrl: string = '';
    const assetsObj: Object | undefined = data['assets'];
    if (Array.isArray(assetsObj)) {
      for (const item of assetsObj as Array<Object>) {
        if (item === null || typeof item !== 'object' || Array.isArray(item)) continue;
        const asset: Record<string, Object> = item as Record<string, Object>;
        const name: string = typeof asset['name'] === 'string' ? (asset['name'] as string).trim() : '';
        const dl: string = typeof asset['browser_download_url'] === 'string'
          ? (asset['browser_download_url'] as string).trim() : '';
        if (name.toLowerCase().endsWith('.hap') && isSafeGithubUrl(dl)) {
          assetName = name;
          assetDownloadUrl = dl;
          break;
        }
      }
    }
    return { tagName, version, title, body, htmlUrl, publishedAt, assetName, assetDownloadUrl };
  } catch (_) {
    return undefined;
  }
}

export function formatReleaseNotesSummary(body: string, maxLines: number = 14): string {
  const cleaned: Array<string> = [];
  for (const rawLine of body.split(/\r?\n/)) {
    const line: string = rawLine.trim();
    if (line.length === 0) continue;
    if (/^#{1,3}\s*安装包说明/.test(line)) break;
    const stripped: string = line
      .replace(/^#{1,6}\s+/, '')
      .replace(/\*\*([^*]+)\*\*/g, '$1')
      .replace(/`([^`]+)`/g, '$1');
    if (stripped.length > 0) cleaned.push(stripped);
    if (cleaned.length >= maxLines) break;
  }
  return cleaned.length > 0 ? cleaned.join('\n') : '前往 GitHub Releases 查看完整更新日志并下载安装包。';
}
